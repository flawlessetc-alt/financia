-- =====================================================================
-- FINANCIA · Fase 3 · Entrega 3A
-- Deudas con capital e intereses (Módulo 4, PLAN_FASE_3 §3A, D8, D35).
--
-- Reglas:
--   * Una deuda (tabla debts) son los datos de una cuenta de préstamo
--     ('loan') o de una deuda con alguien fuera del espacio
--     ('external_balance'): acreedor, importe original, tasa (informativa),
--     fechas y notas. El saldo NO se guarda: es el de la cuenta.
--   * Pagar una deuda crea hasta DOS movimientos enlazados por
--     debt_payment_group:
--       - capital:   traspaso de una cuenta propia a la deuda (baja la deuda)
--       - intereses: gasto "Intereses y comisiones" desde la misma cuenta
--     Así editar, anular, conciliar y reemplazar siguen funcionando igual.
--     El desglose se captura como lo dice el banco (D35); la base solo
--     sugiere el interés si la deuda tiene tasa.
--   * El calendario de pagos es un programado con propósito 'debt_payment'
--     (uno activo por deuda): aparece en Planeación y en el disponible como
--     compromiso. Se confirma con pay_debt (capital + intereses), no con
--     confirm_occurrence.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas y columnas
-- ---------------------------------------------------------------------

create table public.debts (
  id              uuid primary key default gen_random_uuid(),
  household_id    uuid not null references public.households (id),
  account_id      uuid not null,
  creditor        text check (creditor is null or char_length(creditor) between 1 and 80),
  original_amount numeric(14, 2) check (original_amount is null or original_amount > 0),
  annual_rate     numeric(7, 4) check (annual_rate is null or (annual_rate >= 0 and annual_rate <= 999)),
  contracted_on   date,
  maturity_on     date,
  notes           text check (notes is null or char_length(notes) <= 500),
  created_by      uuid not null,
  updated_by      uuid not null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  version         integer not null default 1,
  unique (household_id, id),
  unique (account_id),
  foreign key (household_id, account_id) references public.accounts (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  foreign key (household_id, updated_by) references public.household_members (household_id, id),
  check (maturity_on is null or contracted_on is null or maturity_on >= contracted_on)
);
comment on table public.debts is 'Datos de una deuda (préstamo o deuda externa). El saldo es el de su cuenta; los pagos son movimientos con debt_id.';
comment on column public.debts.annual_rate is 'Tasa anual en porcentaje. Solo informativa: sugiere el interés de un pago (D35).';

alter table public.transactions add column debt_id uuid;
alter table public.transactions add column debt_payment_group uuid;
alter table public.transactions
  add constraint transactions_debt_fk foreign key (household_id, debt_id) references public.debts (household_id, id);
alter table public.transactions
  add constraint transactions_debt_group_check check ((debt_id is null) = (debt_payment_group is null));
create index transactions_debt_idx on public.transactions (debt_id) where debt_id is not null;
create index transactions_debt_group_idx on public.transactions (debt_payment_group) where debt_payment_group is not null;
comment on column public.transactions.debt_id is 'Deuda que paga este movimiento (capital o intereses).';
comment on column public.transactions.debt_payment_group is 'Agrupa el capital y los intereses de un mismo pago de deuda.';

-- Propósito nuevo de los programados: pago de deuda (va a la cuenta de la deuda).
do $$
declare
  r record;
begin
  for r in
    select c.conname from pg_constraint c
    where c.conrelid = 'public.scheduled_items'::regclass and c.contype = 'c'
      and pg_get_constraintdef(c.oid) like '%purpose%'
  loop
    execute format('alter table public.scheduled_items drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.scheduled_items
  add constraint scheduled_items_purpose_check
    check (purpose in ('income', 'expense', 'contribution', 'debt_payment')),
  add constraint scheduled_items_to_account_check
    check ((purpose in ('contribution', 'debt_payment')) = (to_account_id is not null)),
  add constraint scheduled_items_category_check
    check ((purpose in ('contribution', 'debt_payment')) = (category_id is null));
create unique index scheduled_items_debt_uidx on public.scheduled_items (to_account_id)
  where purpose = 'debt_payment' and archived_at is null;
comment on column public.scheduled_items.purpose is
  'Qué movimiento se crea al confirmar: ingreso, gasto, aportación al ahorro común (D26) o pago de deuda (3A).';

-- ---------------------------------------------------------------------
-- 2. Auxiliares
-- ---------------------------------------------------------------------

-- ¿Puede un movimiento de este tipo ser parte del pago de esta deuda?
create function private.debt_link_ok(p_debt_id uuid, p_type text, p_to_account_id uuid, p_category_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.debts d
    where d.id = p_debt_id
      and ((p_type in ('loan_payment', 'transfer') and p_to_account_id = d.account_id)
           or (p_type = 'expense' and p_category_id = (
                 select c.id from public.categories c
                 where c.household_id = d.household_id and c.system_key = 'interest_fees'))));
$$;

-- Valida el enlace con la deuda. Al reemplazar un movimiento (2D) que era
-- parte de un pago de deuda, el reemplazo hereda la deuda, el pago y la
-- fecha del calendario si sigue siendo compatible.
create function private.check_debt_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old public.transactions;
begin
  if tg_op = 'INSERT' and new.debt_id is null and new.replaces_transaction_id is not null then
    select * into v_old from public.transactions t where t.id = new.replaces_transaction_id;
    if v_old.debt_id is not null
       and private.debt_link_ok(v_old.debt_id, new.type, new.to_account_id, new.category_id) then
      new.debt_id := v_old.debt_id;
      new.debt_payment_group := v_old.debt_payment_group;
      if new.scheduled_occurrence_id is null and v_old.scheduled_occurrence_id is not null and exists (
        select 1 from public.scheduled_occurrences o
        join public.scheduled_items i on i.id = o.scheduled_item_id
        join public.debts d on d.account_id = i.to_account_id and d.id = v_old.debt_id
        join public.accounts a on a.id = new.account_id
        where o.id = v_old.scheduled_occurrence_id and i.purpose = 'debt_payment' and a.owner_id = i.owner_id) then
        new.scheduled_occurrence_id := v_old.scheduled_occurrence_id;
      end if;
    end if;
  end if;

  if new.debt_id is null then
    if new.debt_payment_group is not null then perform private.fail('debt_linked'); end if;
    return new;
  end if;
  if new.debt_payment_group is null
     or not exists (select 1 from public.debts d where d.id = new.debt_id and d.household_id = new.household_id)
     or not private.debt_link_ok(new.debt_id, new.type, new.to_account_id, new.category_id) then
    perform private.fail('debt_linked');
  end if;
  return new;
end;
$$;

-- Validación de referencias de un programado (misma de 2B más 'debt_payment').
create or replace function private.validate_schedule_refs(
  p_household_id uuid,
  p_purpose text,
  p_owner_id uuid,
  p_account_id uuid,
  p_to_account_id uuid,
  p_category_id uuid,
  p_prev public.scheduled_items
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  o public.economic_owners;
  a public.accounts;
  b public.accounts;
  c public.categories;
begin
  select * into o from public.economic_owners x where x.id = p_owner_id and x.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if o.kind not in ('member', 'shared') or o.status <> 'active' then perform private.fail('invalid_input', 'owner'); end if;
  if p_purpose = 'contribution' and o.kind <> 'member' then perform private.fail('invalid_input', 'owner'); end if;

  if p_account_id is not null then
    select * into a from public.accounts x where x.id = p_account_id and x.household_id = p_household_id;
    if not found then perform private.fail('not_found'); end if;
    if a.owner_id <> p_owner_id then perform private.fail('invalid_account', 'owner'); end if;
    if a.archived_at is not null and (p_prev.id is null or p_prev.account_id is distinct from a.id) then
      perform private.fail('account_archived');
    end if;
    if a.kind not in ('cash', 'checking', 'savings')
       and not (p_purpose = 'expense' and a.kind = 'credit_card') then
      perform private.fail('invalid_account', 'kind');
    end if;
  end if;

  if p_purpose = 'debt_payment' then
    -- La deuda no cambia: para otra deuda se crea otro calendario.
    if p_to_account_id is null or (p_prev.id is not null and p_to_account_id is distinct from p_prev.to_account_id) then
      perform private.fail('invalid_input', 'to_account_id');
    end if;
    select * into b from public.accounts x where x.id = p_to_account_id and x.household_id = p_household_id;
    if not found then perform private.fail('not_found'); end if;
    if b.kind not in ('loan', 'external_balance') or b.owner_id <> p_owner_id
       or not exists (select 1 from public.debts d where d.account_id = b.id) then
      perform private.fail('invalid_account', 'to_account');
    end if;
    if b.archived_at is not null and p_prev.id is null then perform private.fail('account_archived'); end if;
    if p_category_id is not null then perform private.fail('invalid_input', 'category_id'); end if;
  elsif p_purpose = 'contribution' then
    if p_to_account_id is null then perform private.fail('invalid_input', 'to_account_id'); end if;
    select * into b from public.accounts x where x.id = p_to_account_id and x.household_id = p_household_id;
    if not found then perform private.fail('not_found'); end if;
    if b.kind not in ('cash', 'checking', 'savings')
       or not exists (select 1 from public.economic_owners x where x.id = b.owner_id and x.kind = 'shared') then
      perform private.fail('invalid_account', 'to_account');
    end if;
    if b.archived_at is not null and (p_prev.id is null or p_prev.to_account_id is distinct from b.id) then
      perform private.fail('account_archived');
    end if;
    if p_category_id is not null then perform private.fail('invalid_input', 'category_id'); end if;
  else
    if p_to_account_id is not null then perform private.fail('invalid_input', 'to_account_id'); end if;
    if p_category_id is null then perform private.fail('invalid_category', 'required'); end if;
    select * into c from public.categories x where x.id = p_category_id and x.household_id = p_household_id;
    if not found then perform private.fail('not_found'); end if;
    if c.kind <> p_purpose or c.is_member_internal or c.system_key is not null then
      perform private.fail('invalid_category');
    end if;
    if c.archived_at is not null and (p_prev.id is null or p_prev.category_id is distinct from c.id) then
      perform private.fail('invalid_category', 'archived');
    end if;
  end if;
end;
$$;

-- ¿Es este movimiento compatible con el programado al que se enlaza?
create function private.occurrence_tx_ok(p_item public.scheduled_items, p_tx public.transactions)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case p_item.purpose
    when 'income' then p_tx.type = 'income'
    when 'expense' then p_tx.type = 'expense'
    when 'contribution' then p_tx.type = 'owner_contribution'
    when 'debt_payment' then
      (p_tx.type in ('loan_payment', 'transfer') and p_tx.to_account_id = p_item.to_account_id)
      or (p_tx.type = 'expense' and p_tx.debt_id is not null
          and exists (select 1 from public.debts d where d.id = p_tx.debt_id and d.account_id = p_item.to_account_id))
    else false
  end;
$$;

create or replace function private.check_occurrence_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item public.scheduled_items;
  v_owner uuid;
begin
  if new.scheduled_occurrence_id is null then
    return new;
  end if;
  select i.* into v_item
  from public.scheduled_occurrences o
  join public.scheduled_items i on i.id = o.scheduled_item_id
  where o.id = new.scheduled_occurrence_id and o.household_id = new.household_id;
  if not found then perform private.fail('not_found'); end if;

  select a.owner_id into v_owner from public.accounts a where a.id = new.account_id;
  if v_owner is distinct from v_item.owner_id or not private.occurrence_tx_ok(v_item, new) then
    perform private.fail('invalid_account', 'owner');
  end if;
  return new;
end;
$$;

create or replace function private.check_planning_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-7a', t.id::text
  from public.transactions t
  join public.scheduled_occurrences o on o.id = t.scheduled_occurrence_id
  join public.scheduled_items i on i.id = o.scheduled_item_id
  join public.accounts a on a.id = t.account_id
  where t.household_id = p_household_id
    and (o.household_id <> t.household_id
         or a.owner_id <> i.owner_id
         or not private.occurrence_tx_ok(i, t))
  union all
  select 'INV-7b', o.id::text
  from public.scheduled_occurrences o
  join public.scheduled_items i on i.id = o.scheduled_item_id
  where o.household_id = p_household_id
    and not exists (select 1 from private.item_due_dates(i.recurrence, i.starts_on, i.ends_on, o.due_date) d
                    where d = o.due_date);
$$;

-- Revisión de deudas (pruebas y restauración). INV-9:
--   9a movimiento enlazado a una deuda que ya no es compatible
--   9b un mismo pago con movimientos de deudas distintas
--   9c deuda sobre una cuenta que no es préstamo ni deuda externa
create function private.check_debt_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-9a', t.id::text
  from public.transactions t
  where t.household_id = p_household_id and t.debt_id is not null
    and not private.debt_link_ok(t.debt_id, t.type, t.to_account_id, t.category_id)
  union all
  select 'INV-9b', t.debt_payment_group::text
  from public.transactions t
  where t.household_id = p_household_id and t.debt_payment_group is not null
  group by t.debt_payment_group
  having count(distinct t.debt_id) > 1
  union all
  select 'INV-9c', d.id::text
  from public.debts d
  join public.accounts a on a.id = d.account_id
  where d.household_id = p_household_id and (a.kind not in ('loan', 'external_balance') or a.household_id <> d.household_id);
$$;

create function private.validate_debt_fields(
  p_creditor text,
  p_original_amount numeric,
  p_annual_rate numeric,
  p_contracted_on date,
  p_maturity_on date,
  p_notes text
)
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_creditor is not null and char_length(p_creditor) not between 1 and 80 then
    perform private.fail('invalid_input', 'creditor');
  end if;
  if p_original_amount is not null and not private.valid_money(p_original_amount, false) then
    perform private.fail('invalid_input', 'original_amount');
  end if;
  if p_annual_rate is not null and (p_annual_rate < 0 or p_annual_rate > 999 or p_annual_rate <> round(p_annual_rate, 4)) then
    perform private.fail('invalid_input', 'annual_rate');
  end if;
  if p_contracted_on is not null and p_contracted_on < date '1970-01-01' then
    perform private.fail('invalid_input', 'contracted_on');
  end if;
  if p_maturity_on is not null and (p_maturity_on > date '2100-12-31'
                                    or (p_contracted_on is not null and p_maturity_on < p_contracted_on)) then
    perform private.fail('invalid_input', 'maturity_on');
  end if;
  if p_notes is not null and char_length(p_notes) > 500 then
    perform private.fail('invalid_input', 'notes');
  end if;
end;
$$;

-- Crea el calendario de pagos de una deuda (programado 'debt_payment').
create function private.insert_debt_schedule(
  p_me public.household_members,
  p_debt public.debts,
  p_expected_amount numeric,
  p_recurrence text,
  p_starts_on date,
  p_ends_on date,
  p_account_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.accounts;
  v_today date := private.today_mx();
  v_id uuid;
begin
  select * into v_account from public.accounts a where a.id = p_debt.account_id;
  if v_account.archived_at is not null then perform private.fail('account_archived'); end if;
  if p_expected_amount is not null and not private.valid_amount(p_expected_amount) then
    perform private.fail('invalid_input', 'amount');
  end if;
  if p_recurrence is null or p_recurrence not in ('once', 'weekly', 'biweekly', 'semimonthly', 'monthly') then
    perform private.fail('invalid_input', 'recurrence');
  end if;
  if p_starts_on is null or p_starts_on < v_today - 31 or p_starts_on > v_today + 731 then
    perform private.fail('invalid_input', 'starts_on');
  end if;
  if p_ends_on is not null and (p_recurrence = 'once' or p_ends_on < p_starts_on) then
    perform private.fail('invalid_input', 'ends_on');
  end if;
  if exists (select 1 from public.scheduled_items i
             where i.to_account_id = p_debt.account_id and i.purpose = 'debt_payment' and i.archived_at is null) then
    perform private.fail('invalid_input', 'schedule_exists');
  end if;

  perform private.validate_schedule_refs(p_debt.household_id, 'debt_payment', v_account.owner_id, p_account_id,
                                         p_debt.account_id, null, null);
  if not private.can_act_for_owner(p_debt.household_id, p_me.id, v_account.owner_id) then
    perform private.fail('forbidden');
  end if;

  insert into public.scheduled_items (household_id, purpose, title, owner_id, expected_amount, account_id,
                                      to_account_id, recurrence, starts_on, ends_on, created_by, updated_by)
  values (p_debt.household_id, 'debt_payment', 'Pago de ' || v_account.name, v_account.owner_id, p_expected_amount,
          p_account_id, p_debt.account_id, p_recurrence, p_starts_on, p_ends_on, p_me.id, p_me.id)
  returning id into v_id;
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Triggers
-- ---------------------------------------------------------------------

create trigger debt_link
  before insert or update of debt_id, debt_payment_group, type, to_account_id, category_id on public.transactions
  for each row execute function private.check_debt_link();

create trigger set_updated_at before update on public.debts for each row execute function private.set_updated_at();
create trigger audit after insert or update or delete on public.debts for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.debts for each row execute function private.broadcast_change();

-- ---------------------------------------------------------------------
-- 4. RPC
-- ---------------------------------------------------------------------

-- Da de alta una deuda nueva: crea su cuenta (préstamo o deuda externa) con
-- lo que se debe hoy, sus datos y, si se indica, su calendario de pagos.
--   p_owed: lo que debes hoy, en positivo (0 = nada todavía).
--   p_creditor: banco o persona. En una deuda externa es obligatorio y se
--   usa (o se crea) la contraparte con ese nombre.
create function public.create_debt(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_kind text,
  p_name text,
  p_owed numeric,
  p_as_of date default null,
  p_creditor text default null,
  p_original_amount numeric default null,
  p_annual_rate numeric default null,
  p_contracted_on date default null,
  p_maturity_on date default null,
  p_payment_amount numeric default null,
  p_recurrence text default null,
  p_first_payment_on date default null,
  p_payment_account_id uuid default null,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_creditor text := nullif(btrim(coalesce(p_creditor, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_counterparty uuid;
  v_result jsonb;
  v_account uuid;
  v_debt public.debts;
  v_item uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_debt', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'kind', p_kind, 'name', p_name, 'owed', p_owed,
    'as_of', p_as_of, 'creditor', v_creditor, 'original_amount', p_original_amount, 'annual_rate', p_annual_rate,
    'contracted_on', p_contracted_on, 'maturity_on', p_maturity_on, 'payment_amount', p_payment_amount,
    'recurrence', p_recurrence, 'first_payment_on', p_first_payment_on,
    'payment_account_id', p_payment_account_id, 'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if p_kind is null or p_kind not in ('loan', 'external_balance') then perform private.fail('invalid_input', 'kind'); end if;
  if not private.valid_money(p_owed, true) then perform private.fail('invalid_input', 'owed'); end if;
  perform private.validate_debt_fields(v_creditor, p_original_amount, p_annual_rate, p_contracted_on, p_maturity_on, v_notes);
  if (p_recurrence is null) <> (p_first_payment_on is null)
     or (p_recurrence is null and (p_payment_amount is not null or p_payment_account_id is not null)) then
    perform private.fail('invalid_input', 'schedule');
  end if;

  -- Deuda con alguien fuera del espacio: su contraparte (se reutiliza por nombre).
  if p_kind = 'external_balance' then
    if v_creditor is null then perform private.fail('invalid_input', 'creditor'); end if;
    select c.id into v_counterparty from public.counterparties c
    where c.household_id = p_household_id and c.archived_at is null and lower(btrim(c.name)) = lower(v_creditor);
    if v_counterparty is null then
      v_result := public.create_counterparty(gen_random_uuid(), p_household_id, v_creditor, 'person', null);
      v_counterparty := (v_result -> 'result' ->> 'id')::uuid;
    end if;
  end if;

  -- La cuenta y lo que se debe hoy (create_account valida titular y permisos).
  v_result := public.create_account(gen_random_uuid(), p_household_id, p_owner_id, p_kind, p_name,
                                    case when p_kind = 'loan' then p_owed else -p_owed end,
                                    p_as_of, null,
                                    case when p_kind = 'loan' then left(v_creditor, 60) end, null, v_counterparty);
  v_account := (v_result -> 'result' ->> 'account_id')::uuid;
  perform set_config('financia.request_id', p_request_id::text, true);

  insert into public.debts (household_id, account_id, creditor, original_amount, annual_rate, contracted_on,
                            maturity_on, notes, created_by, updated_by)
  values (p_household_id, v_account, v_creditor, p_original_amount, p_annual_rate, p_contracted_on,
          p_maturity_on, v_notes, v_me.id, v_me.id)
  returning * into v_debt;

  if p_recurrence is not null then
    v_item := private.insert_debt_schedule(v_me, v_debt, p_payment_amount, p_recurrence, p_first_payment_on,
                                           case when p_recurrence <> 'once' and p_maturity_on >= p_first_payment_on
                                                then p_maturity_on end,
                                           p_payment_account_id);
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'debt_id', v_debt.id, 'account_id', v_account, 'version', 1, 'schedule_item_id', v_item,
    'opening_transaction_id', v_result -> 'result' -> 'opening_transaction_id'));
end;
$$;

-- Agrega (p_expected_version = 0) o corrige los datos de la deuda de una
-- cuenta de préstamo o deuda externa que ya existe.
create function public.save_debt(
  p_request_id uuid,
  p_account_id uuid,
  p_expected_version integer,
  p_creditor text default null,
  p_original_amount numeric default null,
  p_annual_rate numeric default null,
  p_contracted_on date default null,
  p_maturity_on date default null,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_account public.accounts;
  v_debt public.debts;
  v_creditor text := nullif(btrim(coalesce(p_creditor, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'save_debt', jsonb_build_object(
    'account_id', p_account_id, 'expected_version', p_expected_version, 'creditor', v_creditor,
    'original_amount', p_original_amount, 'annual_rate', p_annual_rate, 'contracted_on', p_contracted_on,
    'maturity_on', p_maturity_on, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_account from public.accounts a where a.id = p_account_id for update;
  if v_account.kind not in ('loan', 'external_balance') then perform private.fail('invalid_account', 'kind'); end if;
  if not private.can_act_for_owner(v_household, v_me.id, v_account.owner_id) then perform private.fail('forbidden'); end if;
  perform private.validate_debt_fields(v_creditor, p_original_amount, p_annual_rate, p_contracted_on, p_maturity_on, v_notes);

  select * into v_debt from public.debts d where d.account_id = p_account_id for update;
  if coalesce(v_debt.version, 0) <> coalesce(p_expected_version, -1) then
    if v_debt.id is not null and p_expected_version = 0 then perform private.fail('debt_exists'); end if;
    perform private.fail('conflict', jsonb_build_object('current_version', coalesce(v_debt.version, 0))::text);
  end if;

  if v_debt.id is null then
    insert into public.debts (household_id, account_id, creditor, original_amount, annual_rate, contracted_on,
                              maturity_on, notes, created_by, updated_by)
    values (v_household, p_account_id, v_creditor, p_original_amount, p_annual_rate, p_contracted_on,
            p_maturity_on, v_notes, v_me.id, v_me.id)
    returning * into v_debt;
  else
    update public.debts
    set creditor = v_creditor, original_amount = p_original_amount, annual_rate = p_annual_rate,
        contracted_on = p_contracted_on, maturity_on = p_maturity_on, notes = v_notes,
        updated_by = v_me.id, version = version + 1
    where id = v_debt.id
    returning * into v_debt;
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('debt_id', v_debt.id, 'version', v_debt.version));
end;
$$;

-- Crea el calendario de pagos de una deuda que no tiene uno activo. Para
-- cambiarlo se usa update_scheduled_item (importe, fin, cuenta) o se
-- archiva y se crea otro.
create function public.create_debt_schedule(
  p_request_id uuid,
  p_debt_id uuid,
  p_expected_amount numeric,
  p_recurrence text,
  p_starts_on date,
  p_ends_on date default null,
  p_account_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_debt public.debts;
  v_item uuid;
begin
  perform private.require_uid();
  select d.household_id into v_household from public.debts d where d.id = p_debt_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'create_debt_schedule', jsonb_build_object(
    'debt_id', p_debt_id, 'expected_amount', p_expected_amount, 'recurrence', p_recurrence,
    'starts_on', p_starts_on, 'ends_on', p_ends_on, 'account_id', p_account_id), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_debt from public.debts d where d.id = p_debt_id for update;
  v_item := private.insert_debt_schedule(v_me, v_debt, p_expected_amount, p_recurrence, p_starts_on, p_ends_on, p_account_id);

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_item, 'version', 1));
end;
$$;

-- Paga una deuda: capital (baja la deuda) + intereses y comisiones (gasto),
-- desde una cuenta propia, en una sola operación. Si se indica una fecha del
-- calendario (p_due_date + versión de la ocurrencia), el pago la confirma
-- (completa o parcial, igual que confirm_occurrence).
create function public.pay_debt(
  p_request_id uuid,
  p_debt_id uuid,
  p_operation_date date,
  p_account_id uuid,
  p_total numeric,
  p_interest numeric default 0,
  p_due_date date default null,
  p_occurrence_version integer default null,
  p_complete boolean default false,
  p_description text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_debt public.debts;
  v_debt_account public.accounts;
  v_interest numeric := coalesce(p_interest, 0);
  v_capital numeric;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_item public.scheduled_items;
  v_occ public.scheduled_occurrences;
  v_status text;
  v_group uuid := gen_random_uuid();
  v_type text;
  v_cap_tx uuid;
  v_int_tx uuid;
  v_out_status text;
  v_out_pending numeric;
begin
  perform private.require_uid();
  select d.household_id into v_household from public.debts d where d.id = p_debt_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'pay_debt', jsonb_build_object(
    'debt_id', p_debt_id, 'operation_date', p_operation_date, 'account_id', p_account_id, 'total', p_total,
    'interest', v_interest, 'due_date', p_due_date, 'occurrence_version', p_occurrence_version,
    'complete', p_complete, 'description', v_desc), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_debt from public.debts d where d.id = p_debt_id for update;
  select * into v_debt_account from public.accounts a where a.id = v_debt.account_id;
  if not private.valid_money(p_total, false) then perform private.fail('invalid_input', 'amount'); end if;
  if not private.valid_money(v_interest, true) or v_interest > p_total then
    perform private.fail('invalid_input', 'interest');
  end if;
  if char_length(v_desc) > 120 then perform private.fail('invalid_input', 'text'); end if;
  v_capital := p_total - v_interest;
  v_desc := coalesce(v_desc, left('Pago de ' || v_debt_account.name, 120));

  -- Fecha del calendario que confirma este pago.
  if p_due_date is not null then
    select * into v_item from public.scheduled_items i
    where i.to_account_id = v_debt.account_id and i.purpose = 'debt_payment' and i.archived_at is null;
    if not found then perform private.fail('not_found'); end if;
    v_occ := private.lock_occurrence(v_me, v_item.id, p_due_date, p_occurrence_version);
    select s.status into v_status from private.occurrence_status(v_household, v_item.id, p_due_date) s;
    if v_status not in ('pending', 'partial') then perform private.fail('occurrence_closed'); end if;
    if v_occ.id is null then
      insert into public.scheduled_occurrences (household_id, scheduled_item_id, due_date, expected_amount, remainder_waived)
      values (v_household, v_item.id, p_due_date, v_item.expected_amount, coalesce(p_complete, false))
      returning * into v_occ;
    else
      update public.scheduled_occurrences
      set expected_amount = coalesce(expected_amount, v_item.expected_amount),
          remainder_waived = coalesce(p_complete, false), version = version + 1
      where id = v_occ.id
      returning * into v_occ;
    end if;
  elsif p_occurrence_version is not null or coalesce(p_complete, false) then
    perform private.fail('invalid_input', 'due_date');
  end if;

  if v_capital > 0 then
    v_type := private.prepare_capture(v_me, 'transfer', v_capital, p_operation_date, p_account_id,
                                      v_debt.account_id, null, null, true);
    insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                     description, recorded_by, updated_by, request_id, scheduled_occurrence_id,
                                     debt_id, debt_payment_group)
    values (v_household, v_type, p_operation_date, v_capital, p_account_id, v_debt.account_id,
            v_desc, v_me.id, v_me.id, p_request_id, v_occ.id, v_debt.id, v_group)
    returning id into v_cap_tx;
    perform private.write_entries(v_cap_tx);
  end if;

  if v_interest > 0 then
    -- El dinero sale de una cuenta del mismo titular que la deuda.
    if not exists (select 1 from public.accounts a where a.id = p_account_id and a.owner_id = v_debt_account.owner_id) then
      perform private.fail('invalid_account', 'different_owner');
    end if;
    v_type := private.prepare_capture(v_me, 'expense', v_interest, p_operation_date, p_account_id, null,
                                      private.system_category(v_household, 'interest_fees'), null, true);
    insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                     description, recorded_by, updated_by, request_id, scheduled_occurrence_id,
                                     debt_id, debt_payment_group)
    values (v_household, v_type, p_operation_date, v_interest, p_account_id,
            private.system_category(v_household, 'interest_fees'),
            left('Intereses · ' || v_debt_account.name, 120), v_me.id, v_me.id, gen_random_uuid(), v_occ.id,
            v_debt.id, v_group)
    returning id into v_int_tx;
    perform private.write_entries(v_int_tx);
  end if;

  if v_occ.id is not null then
    select s.status, s.pending_amount into v_out_status, v_out_pending
    from private.occurrence_status(v_household, v_item.id, p_due_date) s;
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'payment_group', v_group, 'capital_transaction_id', v_cap_tx, 'interest_transaction_id', v_int_tx,
    'capital', v_capital, 'interest', v_interest,
    'occurrence_id', v_occ.id, 'occurrence_version', v_occ.version,
    'status', v_out_status, 'pending_amount', v_out_pending));
end;
$$;

-- Anula un pago de deuda completo (capital e intereses).
create function public.void_debt_payment(p_request_id uuid, p_payment_group uuid, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  r record;
  v_count integer := 0;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.transactions t where t.debt_payment_group = p_payment_group limit 1;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'void_debt_payment', jsonb_build_object(
    'payment_group', p_payment_group, 'reason', p_reason), v_household);
  if v_replay is not null then return v_replay; end if;

  for r in
    select t.id, t.version from public.transactions t
    where t.debt_payment_group = p_payment_group and t.household_id = v_household and t.status = 'posted'
    order by t.id
    for update
  loop
    perform private.apply_void(v_me, r.id, r.version, p_reason);
    v_count := v_count + 1;
  end loop;
  if v_count = 0 then perform private.fail('transaction_void'); end if;

  return private.idem_finish(p_request_id, jsonb_build_object('payment_group', p_payment_group, 'voided', v_count));
end;
$$;

-- Pagos de una deuda (cada pago = capital + intereses), del más reciente al
-- más antiguo.
create function public.debt_payments(p_debt_id uuid, p_limit integer default 50)
returns table (
  payment_group           uuid,
  operation_date          date,
  total                   numeric,
  capital                 numeric,
  interest                numeric,
  account_id              uuid,
  status                  text,
  recorded_by             uuid,
  recorded_at             timestamptz,
  capital_transaction_id  uuid,
  interest_transaction_id uuid,
  due_date                date
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_household uuid;
begin
  perform private.require_uid();
  select d.household_id into v_household from public.debts d where d.id = p_debt_id;
  if not found then perform private.fail('not_found'); end if;
  perform private.require_active_member(v_household);
  if p_limit is null or p_limit not between 1 and 500 then perform private.fail('invalid_input', 'limit'); end if;

  return query
  select t.debt_payment_group,
         min(t.operation_date),
         sum(t.amount)::numeric(14, 2),
         coalesce(sum(t.amount) filter (where t.type <> 'expense'), 0)::numeric(14, 2),
         coalesce(sum(t.amount) filter (where t.type = 'expense'), 0)::numeric(14, 2),
         min(t.account_id::text)::uuid,
         case when bool_and(t.status = 'void') then 'void'
              when bool_or(t.status = 'void') then 'partial_void'
              else 'posted' end,
         (array_agg(t.recorded_by order by t.recorded_at))[1],
         min(t.recorded_at),
         (array_agg(t.id) filter (where t.type <> 'expense'))[1],
         (array_agg(t.id) filter (where t.type = 'expense'))[1],
         min(o.due_date)
  from public.transactions t
  left join public.scheduled_occurrences o on o.id = t.scheduled_occurrence_id
  where t.debt_id = p_debt_id and t.household_id = v_household
  group by t.debt_payment_group
  order by min(t.operation_date) desc, min(t.recorded_at) desc
  limit p_limit;
end;
$$;

-- Resumen de deudas del espacio (pantalla Deudas). Importes en lenguaje
-- cotidiano: "owed" positivo = lo que se debe. Incluye las tarjetas
-- (solo su saldo: su detalle está en card_overview).
create function public.debts_overview(p_household_id uuid, p_as_of date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_today date;
  v_debts jsonb;
  v_cards jsonb;
  v_by_owner jsonb;
  v_total numeric;
begin
  perform private.require_active_member(p_household_id);
  v_today := coalesce(p_as_of, private.today_mx());

  with occ as (
    select r.* from private.occurrence_rows(p_household_id, v_today + 400) r
  ),
  d as (
    select dd.*, a.name, a.kind, a.owner_id, a.archived_at, a.institution, cp.name as counterparty_name,
           (-coalesce(b.balance, 0))::numeric(14, 2) as owed,
           i.id as item_id, i.version as item_version, i.expected_amount as item_amount, i.recurrence,
           i.starts_on, i.ends_on, i.account_id as item_account_id,
           p.capital_paid, p.interest_paid, p.payments_count, p.last_payment_on,
           od.overdue_count, od.overdue_amount
    from public.debts dd
    join public.accounts a on a.id = dd.account_id
    left join public.account_balances b on b.account_id = a.id
    left join public.counterparties cp on cp.id = a.counterparty_id
    left join public.scheduled_items i
      on i.to_account_id = a.id and i.purpose = 'debt_payment' and i.archived_at is null
    cross join lateral (
      select coalesce(sum(t.amount) filter (where t.type <> 'expense'), 0)::numeric(14, 2) as capital_paid,
             coalesce(sum(t.amount) filter (where t.type = 'expense'), 0)::numeric(14, 2) as interest_paid,
             count(distinct t.debt_payment_group)::integer as payments_count,
             max(t.operation_date) as last_payment_on
      from public.transactions t
      where t.debt_id = dd.id and t.status = 'posted'
    ) p
    cross join lateral (
      select count(*)::integer as overdue_count, coalesce(sum(o.pending_amount), 0)::numeric(14, 2) as overdue_amount
      from occ o
      where o.item_id = i.id and o.status in ('pending', 'partial') and o.due_date < v_today
    ) od
    where dd.household_id = p_household_id
  )
  select jsonb_agg(jsonb_build_object(
           'id', d.id, 'version', d.version, 'account_id', d.account_id, 'name', d.name, 'kind', d.kind,
           'owner_id', d.owner_id, 'archived', d.archived_at is not null,
           'creditor', coalesce(d.creditor, d.counterparty_name, d.institution),
           'original_amount', d.original_amount, 'annual_rate', d.annual_rate,
           'contracted_on', d.contracted_on, 'maturity_on', d.maturity_on, 'notes', d.notes,
           'owed', d.owed, 'capital_paid', d.capital_paid, 'interest_paid', d.interest_paid,
           'payments_count', d.payments_count, 'last_payment_on', d.last_payment_on,
           'overdue_count', d.overdue_count, 'overdue_amount', d.overdue_amount,
           'status', case when d.archived_at is not null then 'closed'
                          when d.owed <= 0 then 'paid'
                          when d.overdue_count > 0 then 'overdue'
                          else 'active' end,
           'suggested_interest',
             case when d.annual_rate is not null and d.owed > 0 then
               round(d.owed * d.annual_rate / 100
                     / case d.recurrence when 'weekly' then 52 when 'biweekly' then 26
                                         when 'semimonthly' then 24 else 12 end, 2)
             end,
           'schedule', case when d.item_id is null then null else jsonb_build_object(
             'item_id', d.item_id, 'version', d.item_version, 'expected_amount', d.item_amount,
             'recurrence', d.recurrence, 'starts_on', d.starts_on, 'ends_on', d.ends_on,
             'account_id', d.item_account_id) end,
           'next_payment', (
             select jsonb_build_object('due_date', o.due_date, 'expected_amount', o.expected_amount,
                                       'pending_amount', o.pending_amount, 'status', o.status,
                                       'occurrence_version', o.occurrence_version)
             from occ o
             where o.item_id = d.item_id and o.status in ('pending', 'partial')
             order by o.due_date limit 1)
         ) order by (d.archived_at is not null), (d.owed <= 0), d.name)
  into v_debts
  from d;

  select jsonb_agg(jsonb_build_object('account_id', a.id, 'name', a.name, 'owner_id', a.owner_id,
                                      'owed', (-coalesce(b.balance, 0))::numeric(14, 2)) order by a.name)
  into v_cards
  from public.accounts a
  left join public.account_balances b on b.account_id = a.id
  where a.household_id = p_household_id and a.kind = 'credit_card' and a.archived_at is null;

  -- Lo que debe cada titular (deudas vigentes y tarjetas con saldo).
  with owed as (
    select a.owner_id, (-coalesce(b.balance, 0))::numeric(14, 2) as owed
    from public.accounts a
    left join public.account_balances b on b.account_id = a.id
    where a.household_id = p_household_id and a.archived_at is null
      and (a.kind = 'credit_card' or exists (select 1 from public.debts d where d.account_id = a.id))
  )
  select jsonb_agg(jsonb_build_object('owner_id', x.owner_id, 'owed', x.owed) order by x.owner_id), sum(x.owed)
  into v_by_owner, v_total
  from (select o.owner_id, sum(o.owed)::numeric(14, 2) as owed from owed o where o.owed > 0 group by o.owner_id) x;

  return jsonb_build_object(
    'as_of', v_today,
    'total_owed', coalesce(v_total, 0),
    'by_owner', coalesce(v_by_owner, '[]'::jsonb),
    'debts', coalesce(v_debts, '[]'::jsonb),
    'cards', coalesce(v_cards, '[]'::jsonb));
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Seguridad: RLS y permisos
-- ---------------------------------------------------------------------

alter table public.debts enable row level security;
create policy debts_select on public.debts
  for select to authenticated using (private.is_active_member(household_id));

revoke all on public.debts from public, anon, authenticated;
grant select on public.debts to authenticated;

revoke execute on all functions in schema public from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;

grant execute on function
  -- Fase 1
  public.create_household(uuid, text),
  public.create_invitation(uuid, uuid, text, text),
  public.revoke_invitation(uuid, uuid),
  public.accept_invitation(uuid, text),
  public.leave_household(uuid, uuid),
  public.remove_member(uuid, uuid, uuid),
  public.create_sync_probe(uuid, uuid, text),
  public.update_sync_probe(uuid, uuid, integer, text),
  public.get_operation_result(uuid),
  -- Fase 2A
  public.create_account(uuid, uuid, uuid, text, text, numeric, date, boolean, text, text, uuid),
  public.update_account(uuid, uuid, integer, text, boolean, text, text),
  public.set_account_archived(uuid, uuid, integer, boolean),
  public.create_category(uuid, uuid, text, text, text, text),
  public.update_category(uuid, uuid, integer, text, text, text, boolean),
  public.create_counterparty(uuid, uuid, text, text, text),
  public.record_transaction(uuid, uuid, text, date, numeric, uuid, uuid, uuid, text, text),
  public.update_transaction(uuid, uuid, integer, date, numeric, uuid, uuid, uuid, text, text),
  public.void_transaction(uuid, uuid, integer, text),
  public.propose_correction(uuid, uuid, text, date, numeric, uuid, uuid, uuid, text, text, text),
  public.resolve_correction(uuid, uuid, boolean, text),
  public.cancel_correction(uuid, uuid),
  public.shared_savings_history(uuid, integer),
  -- Fase 2B
  public.availability(uuid, text, uuid, date),
  public.projected_balance(uuid, text, uuid, date, date),
  public.planned_occurrences(uuid, date, date, date),
  public.create_scheduled_item(uuid, uuid, text, text, uuid, numeric, text, date, date, boolean, uuid, uuid, uuid, text),
  public.update_scheduled_item(uuid, uuid, integer, text, numeric, date, boolean, uuid, uuid, uuid, text),
  public.set_scheduled_item_archived(uuid, uuid, integer, boolean),
  public.confirm_occurrence(uuid, uuid, date, integer, numeric, date, uuid, uuid, uuid, text, boolean),
  public.update_occurrence(uuid, uuid, date, integer, text, numeric),
  public.create_allocation(uuid, uuid, uuid, text, text, numeric, boolean),
  public.update_allocation(uuid, uuid, integer, text, text, numeric, boolean),
  public.release_allocation(uuid, uuid, integer),
  -- Fase 2C
  public.card_commitments(uuid, date, date),
  public.card_overview(uuid, date),
  public.create_credit_card(uuid, uuid, uuid, text, integer, text, integer, numeric, text, text, date, numeric, date, date, numeric, jsonb),
  public.update_credit_card(uuid, uuid, integer, integer, text, integer, numeric),
  public.register_card_statement(uuid, uuid, date, integer, numeric, date, numeric, numeric, numeric),
  public.remove_card_statement(uuid, uuid, integer),
  public.record_installment_purchase(uuid, uuid, date, numeric, uuid, uuid, integer, text, text),
  public.add_existing_installment_plan(uuid, uuid, text, numeric, integer),
  -- Fase 2D
  public.reconcile_account(uuid, uuid, date, numeric, text),
  public.undo_reconciliation(uuid, uuid, integer),
  public.account_reconciliation_overview(uuid, date),
  public.replace_transaction(uuid, uuid, integer, date, numeric, uuid, uuid, uuid, text, text, text),
  public.account_history(uuid, integer),
  public.add_attachment(uuid, uuid, text, text, text),
  public.remove_attachment(uuid, uuid, integer),
  public.mark_export_downloaded(uuid, uuid),
  -- Fase 3A
  public.create_debt(uuid, uuid, uuid, text, text, numeric, date, text, numeric, numeric, date, date, numeric, text, date, uuid, text),
  public.save_debt(uuid, uuid, integer, text, numeric, numeric, date, date, text),
  public.create_debt_schedule(uuid, uuid, numeric, text, date, date, uuid),
  public.pay_debt(uuid, uuid, date, uuid, numeric, numeric, date, integer, boolean, text),
  public.void_debt_payment(uuid, uuid, text),
  public.debt_payments(uuid, integer),
  public.debts_overview(uuid, date)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text),
  private.attachment_household(text),
  private.can_read_exported_file(text)
  to authenticated;
