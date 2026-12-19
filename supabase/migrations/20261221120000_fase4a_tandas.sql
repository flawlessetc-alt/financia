-- =====================================================================
-- FINANCIA · Fase 4 · Entrega 4A
-- Tandas que administran (PLAN_FASE_4 §4A, Módulo 6, Caso 6, E.1, E.3
-- Op11–Op14, E.10, INV-4, DSP-09, D41–D44).
--
-- Reglas:
--   * Cada tanda es un titular propio (economic_owners.kind = 'fund'): el
--     dinero de la tanda NO es de quien administra aunque esté en su banco.
--     Se lleva en una cuenta de custodia ('custody_cash', "Caja de ...")
--     que dice en qué cuenta física está (held_in_account_id).
--   * Cada participante tiene un saldo con la tanda: de una persona de
--     fuera, 'external_balance' de la tanda; de una de ustedes, el par
--     'owner_balance' (tanda ↔ persona).
--   * Aportación de alguien de fuera ('custody_receipt'): caja + / saldo
--     de la tanda con esa persona −. Sin líneas de quien administra (Op11).
--   * Aportación de una de ustedes ('tanda_contribution'): sale de su
--     cuenta y la tanda le queda debiendo su turno (Op12, Op13).
--   * Entrega del turno ('tanda_payout'): sale de la caja hacia quien
--     recibe (Op14; o entra a la cuenta de una de ustedes).
--   * Uno o más turnos completos por participante (D44); sin comisión
--     (D43). El orden se fija al crear; se intercambian turnos que aún no
--     se entregan.
--   * Quien administra registra todo; la otra persona solo sus propias
--     aportaciones. Solo quien administra anula (o cada quien su propia
--     aportación). Los movimientos de una tanda no se editan: se anulan.
--   * La caja nunca queda en negativo. El fondo nunca tiene patrimonio
--     propio (INV-4).
--   * Conciliación bancaria: banco = saldo propio + cajas guardadas en la
--     cuenta. Lo conciliado de la cuenta física también fija su caja.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Cuentas de custodia
-- ---------------------------------------------------------------------

alter table public.accounts drop constraint accounts_kind_check;

alter table public.accounts
  add constraint accounts_kind_check check (kind in (
    'cash', 'checking', 'savings', 'credit_card', 'loan', 'owner_balance', 'external_balance', 'custody_cash'));

alter table public.accounts add column held_in_account_id uuid;
alter table public.accounts
  add constraint accounts_held_in_fk foreign key (household_id, held_in_account_id)
    references public.accounts (household_id, id),
  add constraint accounts_custody_check check ((kind = 'custody_cash') = (held_in_account_id is not null));
create index accounts_held_in_idx on public.accounts (held_in_account_id) where held_in_account_id is not null;
comment on column public.accounts.held_in_account_id is 'Caja de una tanda: cuenta física donde está guardado su dinero (B.6).';

-- ---------------------------------------------------------------------
-- 2. Tablas
-- ---------------------------------------------------------------------

create table public.tandas (
  id                 uuid primary key default gen_random_uuid(),
  household_id       uuid not null references public.households (id),
  name               text not null check (char_length(btrim(name)) between 1 and 60),
  admin_member_id    uuid not null,
  fund_owner_id      uuid not null unique,
  custody_account_id uuid not null unique,
  turn_amount        numeric(14, 2) not null check (turn_amount > 0),
  frequency          text not null check (frequency in ('weekly', 'biweekly', 'semimonthly', 'monthly')),
  first_round_on     date not null,
  turns_count        smallint not null check (turns_count between 2 and 60),
  status             text not null default 'active' check (status in ('active', 'closed')),
  notes              text check (notes is null or char_length(notes) <= 500),
  created_by         uuid not null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  version            integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, admin_member_id) references public.household_members (household_id, id),
  foreign key (household_id, fund_owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, custody_account_id) references public.accounts (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id)
);
create index tandas_household_idx on public.tandas (household_id, status);
comment on table public.tandas is 'Tanda que administra una persona del espacio (Módulo 6). Su dinero es de un titular propio (fondo) y está en su caja.';
comment on column public.tandas.turn_amount is 'Aportación por turno y por ronda. Cada ronda se entregan turn_amount × turns_count.';

create table public.tanda_members (
  id                 uuid primary key default gen_random_uuid(),
  household_id       uuid not null references public.households (id),
  tanda_id           uuid not null,
  owner_id           uuid,
  counterparty_id    uuid,
  balance_account_id uuid not null unique,
  created_at         timestamptz not null default now(),
  unique (household_id, id),
  unique (tanda_id, owner_id),
  unique (tanda_id, counterparty_id),
  foreign key (household_id, tanda_id) references public.tandas (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, counterparty_id) references public.counterparties (household_id, id),
  foreign key (household_id, balance_account_id) references public.accounts (household_id, id),
  check ((owner_id is null) <> (counterparty_id is null))
);
comment on table public.tanda_members is 'Participante de una tanda: una de ustedes (owner_id) o una persona de fuera (counterparty_id).';
comment on column public.tanda_members.balance_account_id is 'Saldo de la tanda con el participante: negativo = la tanda le debe; positivo = le debe a la tanda.';

create table public.tanda_turns (
  id              uuid primary key default gen_random_uuid(),
  household_id    uuid not null references public.households (id),
  tanda_id        uuid not null,
  round_no        smallint not null check (round_no >= 1),
  tanda_member_id uuid not null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  version         integer not null default 1,
  unique (household_id, id),
  unique (tanda_id, round_no),
  foreign key (household_id, tanda_id) references public.tandas (household_id, id),
  foreign key (household_id, tanda_member_id) references public.tanda_members (household_id, id)
);
comment on table public.tanda_turns is 'Orden de entrega: a quién le toca cada ronda. La fecha de cada ronda se calcula de la frecuencia.';

alter table public.transactions
  add column tanda_id uuid,
  add column tanda_member_id uuid,
  add column tanda_turn_id uuid;
alter table public.transactions
  add constraint transactions_tanda_fk foreign key (household_id, tanda_id) references public.tandas (household_id, id),
  add constraint transactions_tanda_member_fk foreign key (household_id, tanda_member_id) references public.tanda_members (household_id, id),
  add constraint transactions_tanda_turn_fk foreign key (household_id, tanda_turn_id) references public.tanda_turns (household_id, id),
  add constraint transactions_tanda_check check (
    (type in ('custody_receipt', 'tanda_contribution', 'tanda_payout')) = (tanda_id is not null)
    and (tanda_id is null) = (tanda_member_id is null)
    and (type = 'tanda_payout') = (tanda_turn_id is not null));
create index transactions_tanda_idx on public.transactions (tanda_id) where tanda_id is not null;
create unique index transactions_tanda_payout_uidx on public.transactions (tanda_turn_id)
  where tanda_turn_id is not null and status = 'posted';
comment on column public.transactions.tanda_id is 'Movimiento de una tanda: aportación (de fuera o de una de ustedes) o entrega de un turno.';

-- ---------------------------------------------------------------------
-- 3. Auxiliares
-- ---------------------------------------------------------------------

-- Fechas de las rondas (1..turns_count), calculadas de la frecuencia.
create function private.tanda_rounds(p_frequency text, p_first date, p_count integer)
returns table (round_no integer, due_on date)
language sql
immutable
set search_path = ''
as $$
  select (row_number() over (order by d))::integer, d
  from private.item_due_dates(p_frequency, p_first, null,
                              (p_first + make_interval(months => p_count + 1))::date) d
  order by d
  limit p_count;
$$;

-- Saldo actual de una cuenta.
create function private.balance_of(p_account_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(e.amount), 0)::numeric(14, 2)
  from public.transaction_entries e
  join public.transactions t on t.id = e.transaction_id
  where e.account_id = p_account_id and t.status = 'posted';
$$;

-- Dinero de tandas guardado en una cuenta física a una fecha.
create function private.custody_at(p_account_id uuid, p_date date)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(private.account_balance_at(c.id, p_date)), 0)::numeric(14, 2)
  from public.accounts c
  where c.held_in_account_id = p_account_id and c.kind = 'custody_cash';
$$;

-- ¿La caja de la tanda queda sin negativos desde una fecha? (revisa cada
-- fecha con movimientos a partir de ahí).
create function private.custody_ok_from(p_account_id uuid, p_date date)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not exists (
    select 1
    from (select p_date as d
          union
          select t.operation_date from public.transaction_entries e
          join public.transactions t on t.id = e.transaction_id
          where e.account_id = p_account_id and t.status = 'posted' and t.operation_date > p_date) x
    where private.account_balance_at(p_account_id, x.d) < 0);
$$;

-- Bloquea una tanda activa y confirma que quien actúa la administra.
create function private.lock_tanda(p_me public.household_members, p_tanda_id uuid, p_admin_only boolean)
returns public.tandas
language plpgsql
security definer
set search_path = ''
as $$
declare
  t public.tandas;
begin
  select * into t from public.tandas x
  where x.id = p_tanda_id and x.household_id = p_me.household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if t.status <> 'active' then perform private.fail('tanda_state'); end if;
  if p_admin_only and t.admin_member_id <> p_me.id then perform private.fail('forbidden'); end if;
  return t;
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Reglas en movimientos
-- ---------------------------------------------------------------------

-- Un movimiento de tanda usa las cuentas de esa tanda y de ese
-- participante; el enlace no cambia. Ningún otro movimiento toca cuentas
-- de una tanda.
create function private.check_tanda_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  t public.tandas;
  m public.tanda_members;
  a public.accounts;
  b public.accounts;
  v_turn public.tanda_turns;
begin
  -- Las cuentas de una tanda solo se mueven con sus propios movimientos.
  if new.tanda_id is null and exists (
       select 1 from public.accounts x
       join public.economic_owners o on o.id = x.owner_id
       where x.id in (new.account_id, new.to_account_id) and o.kind = 'fund') then
    perform private.fail('invalid_account', 'system');
  end if;

  if tg_op = 'UPDATE' then
    if (new.tanda_id, new.tanda_member_id, new.tanda_turn_id) is distinct from (old.tanda_id, old.tanda_member_id, old.tanda_turn_id)
       or (old.tanda_id is not null
           and (new.amount, new.operation_date, new.account_id, new.to_account_id, new.type)
               is distinct from (old.amount, old.operation_date, old.account_id, old.to_account_id, old.type)) then
      perform private.fail('tanda_linked');
    end if;
    return new;
  end if;

  if new.replaces_transaction_id is not null and exists (
       select 1 from public.transactions o where o.id = new.replaces_transaction_id and o.tanda_id is not null) then
    perform private.fail('tanda_linked');
  end if;
  if new.tanda_id is null then
    return new;
  end if;

  select * into t from public.tandas x where x.id = new.tanda_id and x.household_id = new.household_id;
  if not found then perform private.fail('not_found'); end if;
  select * into m from public.tanda_members x where x.id = new.tanda_member_id and x.tanda_id = t.id;
  if not found then perform private.fail('not_found'); end if;
  select * into a from public.accounts x where x.id = new.account_id;
  select * into b from public.accounts x where x.id = new.to_account_id;

  if new.type = 'custody_receipt' then
    if m.counterparty_id is null or a.id <> t.custody_account_id or b.id is distinct from m.balance_account_id then
      perform private.fail('invalid_account', 'tanda');
    end if;
  elsif new.type = 'tanda_contribution' then
    if m.owner_id is null or b.id is distinct from t.custody_account_id or a.owner_id <> m.owner_id
       or a.kind not in ('cash', 'checking', 'savings') then
      perform private.fail('invalid_account', 'tanda');
    end if;
  elsif new.type = 'tanda_payout' then
    select * into v_turn from public.tanda_turns x where x.id = new.tanda_turn_id and x.tanda_id = t.id;
    if not found or v_turn.tanda_member_id <> m.id or a.id <> t.custody_account_id then
      perform private.fail('invalid_account', 'tanda');
    end if;
    if (m.counterparty_id is not null and b.id is distinct from m.balance_account_id)
       or (m.owner_id is not null and (b.owner_id is distinct from m.owner_id or b.kind not in ('cash', 'checking', 'savings'))) then
      perform private.fail('invalid_account', 'tanda');
    end if;
  end if;
  return new;
end;
$$;

-- Al anular un movimiento de tanda: solo quien administra, o cada quien
-- su propia aportación; la caja no puede quedar en negativo (al registrar,
-- lo revisa la función que registra).
create function private.check_tanda_after()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  t public.tandas;
  v_owner_member uuid;
begin
  select * into t from public.tandas x where x.id = new.tanda_id;
  if old.status = 'posted' and new.status = 'void' then
    select o.member_id into v_owner_member
    from public.tanda_members m join public.economic_owners o on o.id = m.owner_id
    where m.id = new.tanda_member_id;
    if new.voided_by is distinct from t.admin_member_id
       and not (new.type = 'tanda_contribution' and new.voided_by = v_owner_member) then
      perform private.fail('forbidden');
    end if;
  end if;
  if not private.custody_ok_from(t.custody_account_id, old.operation_date) then
    perform private.fail('tanda_custody_short');
  end if;
  return null;
end;
$$;

create trigger check_tanda_link
  before insert or update on public.transactions
  for each row execute function private.check_tanda_link();

create trigger check_tanda_after
  after update of status on public.transactions
  for each row when (new.tanda_id is not null)
  execute function private.check_tanda_after();

-- Revisión de tandas (pruebas y restauración). INV-4:
--   4a el fondo tiene patrimonio (sus cuentas no suman 0)
--   4b caja en negativo
--   4c línea en una cuenta del fondo que no viene de un movimiento de esa tanda
--   4d caja guardada en una cuenta que no es de dinero de quien administra
--   4e turnos que no son exactamente 1..turns_count, o participante sin turno
--   4f participante cuyo saldo no es una cuenta del fondo con esa persona
create function private.check_tanda_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-4a', t.id::text from public.tandas t
  where t.household_id = p_household_id
    and (select coalesce(sum(private.balance_of(a.id)), 0) from public.accounts a where a.owner_id = t.fund_owner_id) <> 0
  union all
  select 'INV-4b', t.id::text from public.tandas t
  where t.household_id = p_household_id and private.balance_of(t.custody_account_id) < 0
  union all
  select 'INV-4c', e.id::text from public.transaction_entries e
  join public.accounts a on a.id = e.account_id
  join public.tandas t on t.fund_owner_id = a.owner_id
  join public.transactions x on x.id = e.transaction_id
  where e.household_id = p_household_id and x.tanda_id is distinct from t.id
  union all
  select 'INV-4d', t.id::text from public.tandas t
  join public.accounts c on c.id = t.custody_account_id
  left join public.accounts h on h.id = c.held_in_account_id
  left join public.economic_owners o on o.id = h.owner_id
  where t.household_id = p_household_id
    and (c.kind <> 'custody_cash' or c.owner_id <> t.fund_owner_id or h.kind not in ('cash', 'checking', 'savings')
         or o.member_id is distinct from t.admin_member_id)
  union all
  select 'INV-4e', t.id::text from public.tandas t
  where t.household_id = p_household_id
    and ((select count(*) from public.tanda_turns u where u.tanda_id = t.id) <> t.turns_count
         or exists (select 1 from public.tanda_turns u where u.tanda_id = t.id and u.round_no > t.turns_count)
         or exists (select 1 from public.tanda_members m where m.tanda_id = t.id
                    and not exists (select 1 from public.tanda_turns u where u.tanda_member_id = m.id)))
  union all
  select 'INV-4f', m.id::text from public.tanda_members m
  join public.tandas t on t.id = m.tanda_id
  join public.accounts a on a.id = m.balance_account_id
  where m.household_id = p_household_id
    and (a.owner_id <> t.fund_owner_id
         or (m.counterparty_id is not null and (a.kind <> 'external_balance' or a.counterparty_id <> m.counterparty_id))
         or (m.owner_id is not null and (a.kind <> 'owner_balance' or a.counterpart_owner_id <> m.owner_id)));
$$;

-- ---------------------------------------------------------------------
-- 5. Triggers de tablas
-- ---------------------------------------------------------------------

create trigger set_updated_at before update on public.tandas      for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.tanda_turns for each row execute function private.set_updated_at();
create trigger audit after insert or update or delete on public.tandas        for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.tanda_members for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.tanda_turns   for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.tandas        for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.tanda_members for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.tanda_turns   for each row execute function private.broadcast_change();

alter table public.tandas enable row level security;
alter table public.tanda_members enable row level security;
alter table public.tanda_turns enable row level security;
create policy tandas_select on public.tandas
  for select to authenticated using (private.is_active_member(household_id));
create policy tanda_members_select on public.tanda_members
  for select to authenticated using (private.is_active_member(household_id));
create policy tanda_turns_select on public.tanda_turns
  for select to authenticated using (private.is_active_member(household_id));
revoke all on public.tandas, public.tanda_members, public.tanda_turns from public, anon, authenticated;
grant select on public.tandas, public.tanda_members, public.tanda_turns to authenticated;

-- ---------------------------------------------------------------------
-- 6. Libro: líneas de los movimientos de tanda
-- ---------------------------------------------------------------------

-- Igual que en 3C, más:
--   custody_receipt    a = caja, b = saldo de la tanda con la persona de fuera
--                      caja + / saldo − (Op11).
--   tanda_contribution a = cuenta de la persona, b = caja (Op12, Op13):
--                      cuenta − / su saldo con la tanda + / caja + / saldo
--                      de la tanda con ella −.
--   tanda_payout       a = caja; b = saldo con la persona de fuera (Op14)
--                      o la cuenta de una de ustedes (con su par de saldos).
create or replace function private.write_entries(p_transaction_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  t public.transactions;
  a public.accounts;
  b public.accounts;
  v_cat uuid;
  v_cat2 uuid;
  v_pair uuid[];
begin
  select * into t from public.transactions x where x.id = p_transaction_id;
  delete from public.transaction_entries e where e.transaction_id = p_transaction_id;

  select * into a from public.accounts x where x.id = t.account_id;
  if t.to_account_id is not null then
    select * into b from public.accounts x where x.id = t.to_account_id;
  end if;

  case t.type
  when 'opening_balance' then
    v_cat := private.system_category(t.household_id, 'opening_balance');
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,  a.owner_id,  t.amount),
      (t.household_id, t.id, null, v_cat, a.owner_id, -t.amount);

  when 'income' then
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,          a.owner_id,  t.amount),
      (t.household_id, t.id, null, t.category_id, a.owner_id, -t.amount);

  when 'expense' then
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,          a.owner_id, -t.amount),
      (t.household_id, t.id, null, t.category_id, a.owner_id,  t.amount);

  when 'refund' then
    -- D38/D39: el dinero regresa a la cuenta de la compra y baja el gasto
    -- de su categoría. No es ingreso.
    if t.category_id is null then perform private.fail('invalid_category', 'required'); end if;
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,          a.owner_id,  t.amount),
      (t.household_id, t.id, null, t.category_id, a.owner_id, -t.amount);

  when 'transfer', 'card_payment', 'loan_payment' then
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null, a.owner_id, -t.amount),
      (t.household_id, t.id, b.id, null, b.owner_id,  t.amount);

  when 'owner_contribution', 'owner_withdrawal' then
    v_cat := private.system_category(t.household_id, case t.type when 'owner_contribution' then 'contribution' else 'withdrawal' end);
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,  a.owner_id, -t.amount),
      (t.household_id, t.id, null, v_cat, a.owner_id,  t.amount),
      (t.household_id, t.id, null, v_cat, b.owner_id, -t.amount),
      (t.household_id, t.id, b.id, null,  b.owner_id,  t.amount);

  when 'member_support' then
    -- D22: gasto de quien da, ingreso de quien recibe.
    v_cat  := private.system_category(t.household_id, 'support_given');
    v_cat2 := private.system_category(t.household_id, 'support_received');
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,   a.owner_id, -t.amount),
      (t.household_id, t.id, null, v_cat,  a.owner_id,  t.amount),
      (t.household_id, t.id, null, v_cat2, b.owner_id, -t.amount),
      (t.household_id, t.id, b.id, null,   b.owner_id,  t.amount);

  when 'loan_given', 'paid_on_behalf', 'settlement', 'tanda_contribution' then
    -- Quien da el dinero aumenta lo que le deben (o baja lo que debe).
    -- Aportación de una de ustedes: la tanda le queda debiendo (Op12/13).
    v_pair := private.ensure_owner_balance_pair(t.household_id, a.owner_id, b.owner_id);
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id,      null, a.owner_id, -t.amount),
      (t.household_id, t.id, v_pair[1], null, a.owner_id,  t.amount),
      (t.household_id, t.id, v_pair[2], null, b.owner_id, -t.amount),
      (t.household_id, t.id, b.id,      null, b.owner_id,  t.amount);

  when 'custody_receipt' then
    -- Op11: entra a la caja y baja lo que esa persona le debe a la tanda.
    -- Sin líneas de quien administra.
    if a.kind <> 'custody_cash' or b.kind <> 'external_balance' or b.owner_id <> a.owner_id then
      perform private.fail('invalid_account', 'tanda');
    end if;
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null, a.owner_id,  t.amount),
      (t.household_id, t.id, b.id, null, b.owner_id, -t.amount);

  when 'tanda_payout' then
    if a.kind <> 'custody_cash' then perform private.fail('invalid_account', 'tanda'); end if;
    if b.kind = 'external_balance' then
      -- Op14: sale de la caja hacia la persona de fuera.
      if b.owner_id <> a.owner_id then perform private.fail('invalid_account', 'tanda'); end if;
      insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
        (t.household_id, t.id, a.id, null, a.owner_id, -t.amount),
        (t.household_id, t.id, b.id, null, b.owner_id,  t.amount);
    else
      -- A una de ustedes: entra a su cuenta y la tanda ya no le debe.
      v_pair := private.ensure_owner_balance_pair(t.household_id, a.owner_id, b.owner_id);
      insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
        (t.household_id, t.id, a.id,      null, a.owner_id, -t.amount),
        (t.household_id, t.id, v_pair[1], null, a.owner_id,  t.amount),
        (t.household_id, t.id, v_pair[2], null, b.owner_id, -t.amount),
        (t.household_id, t.id, b.id,      null, b.owner_id,  t.amount);
    end if;

  when 'forgiveness' then
    -- D40: a = saldo de quien debía con quien cobra; b = saldo de quien
    -- cobra con quien debía. Apoyo dado para quien perdona, apoyo
    -- recibido para quien debía (como D22).
    if a.kind <> 'owner_balance' or b.kind <> 'owner_balance'
       or a.counterpart_owner_id <> b.owner_id or b.counterpart_owner_id <> a.owner_id then
      perform private.fail('invalid_account', 'forgiveness');
    end if;
    v_cat  := private.system_category(t.household_id, 'support_given');
    v_cat2 := private.system_category(t.household_id, 'support_received');
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,   a.owner_id,  t.amount),
      (t.household_id, t.id, null, v_cat2, a.owner_id, -t.amount),
      (t.household_id, t.id, null, v_cat,  b.owner_id,  t.amount),
      (t.household_id, t.id, b.id, null,   b.owner_id, -t.amount);

  else
    perform private.fail('invalid_input', 'type');
  end case;

  perform private.check_transaction(p_transaction_id);
end;
$$;

-- D2 + tandas: un movimiento de tanda lo anula quien administra, o cada
-- quien su propia aportación.
create or replace function private.can_edit_transaction(p_member_id uuid, p_tx public.transactions)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case when p_tx.tanda_id is not null then
           exists (select 1 from public.tandas t where t.id = p_tx.tanda_id and t.admin_member_id = p_member_id)
           or (p_tx.type = 'tanda_contribution' and exists (
                 select 1 from public.tanda_members m
                 join public.economic_owners o on o.id = m.owner_id
                 where m.id = p_tx.tanda_member_id and o.member_id = p_member_id))
         else
           p_tx.recorded_by = p_member_id
           or exists (
                select 1 from public.transaction_entries e
                join public.economic_owners o on o.id = e.owner_id
                where e.transaction_id = p_tx.id and o.kind = 'member' and o.member_id = p_member_id)
           or not exists (
                select 1 from public.transaction_entries e
                join public.economic_owners o on o.id = e.owner_id
                where e.transaction_id = p_tx.id and o.kind = 'member')
         end;
$$;

-- ---------------------------------------------------------------------
-- 7. Conciliación bancaria con custodia (2D)
-- ---------------------------------------------------------------------

-- El banco se compara con saldo propio + dinero de tandas guardado en la
-- cuenta. El ajuste solo cuadra la parte propia.
create or replace function public.reconcile_account(
  p_request_id uuid,
  p_account_id uuid,
  p_statement_date date,
  p_bank_balance numeric,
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
  v_acc public.accounts;
  v_until date;
  v_bank numeric;
  v_sys numeric;
  v_custody numeric;
  v_diff numeric;
  v_cat uuid;
  v_tx uuid;
  v_id uuid;
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'reconcile_account', jsonb_build_object(
    'account_id', p_account_id, 'statement_date', p_statement_date, 'bank_balance', p_bank_balance, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_acc from public.accounts a where a.id = p_account_id for update;
  if v_acc.kind not in ('cash', 'checking', 'savings', 'credit_card', 'loan') then
    perform private.fail('invalid_account', 'kind');
  end if;
  if not private.can_act_for_owner(v_household, v_me.id, v_acc.owner_id) then perform private.fail('forbidden'); end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;
  if p_statement_date is null or p_statement_date < date '2000-01-01' or p_statement_date > private.today_mx() then
    perform private.fail('invalid_input', 'statement_date');
  end if;
  if p_bank_balance is null or p_bank_balance <> round(p_bank_balance, 2) or abs(p_bank_balance) > 999999999999.99 then
    perform private.fail('invalid_input', 'amount');
  end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'text'); end if;

  v_until := private.reconciled_until(p_account_id);
  if v_until is not null and p_statement_date <= v_until then
    perform private.fail('invalid_input', 'before_last_reconciliation');
  end if;

  -- El banco se captura en lenguaje cotidiano (tarjeta: lo que debes).
  v_bank := private.natural_to_balance(v_acc.kind, p_bank_balance);
  v_sys := private.account_balance_at(p_account_id, p_statement_date);
  v_custody := private.custody_at(p_account_id, p_statement_date);
  v_diff := v_bank - v_sys - v_custody;

  if v_diff <> 0 then
    v_cat := private.system_category(v_household, 'adjustment');
    insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                     description, recorded_by, updated_by, request_id)
    values (v_household, 'adjustment', p_statement_date, v_diff, p_account_id, v_cat,
            'Ajuste por conciliación', v_me.id, v_me.id, gen_random_uuid())
    returning id into v_tx;
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (v_household, v_tx, p_account_id, null,  v_acc.owner_id,  v_diff),
      (v_household, v_tx, null,         v_cat, v_acc.owner_id, -v_diff);
    perform private.check_transaction(v_tx);
  end if;

  insert into public.account_reconciliations (household_id, account_id, statement_date, statement_balance,
                                              system_own_balance, system_custody_balance, difference,
                                              adjustment_transaction_id, notes, reconciled_by)
  values (v_household, p_account_id, p_statement_date, v_bank, v_sys, v_custody, v_diff, v_tx, v_notes, v_me.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'reconciliation_id', v_id, 'version', 1,
    'difference', private.natural_to_balance(v_acc.kind, v_diff),
    'custody', v_custody,
    'adjustment_transaction_id', v_tx));
end;
$$;

create or replace function public.account_reconciliation_overview(p_account_id uuid, p_date date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_acc public.accounts;
  v_date date;
  v_until date;
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  perform private.require_active_member(v_household);
  select * into v_acc from public.accounts a where a.id = p_account_id;

  v_date := coalesce(p_date, private.today_mx());
  if v_date < date '2000-01-01' or v_date > private.today_mx() then
    perform private.fail('invalid_input', 'date');
  end if;
  v_until := private.reconciled_until(p_account_id);

  return jsonb_build_object(
    'account_id', v_acc.id,
    'kind', v_acc.kind,
    'date', v_date,
    'balance_at_date', private.natural_to_balance(v_acc.kind, private.account_balance_at(v_acc.id, v_date)),
    'custody_at_date', private.custody_at(v_acc.id, v_date),
    'reconciled_until', v_until,
    'reconciliations', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.id,
               'statement_date', r.statement_date,
               'bank_balance', private.natural_to_balance(v_acc.kind, r.statement_balance),
               'app_balance', private.natural_to_balance(v_acc.kind, r.system_own_balance + r.system_custody_balance),
               'custody', r.system_custody_balance,
               'difference', private.natural_to_balance(v_acc.kind, r.difference),
               'adjustment_transaction_id', r.adjustment_transaction_id,
               'status', r.status,
               'notes', r.notes,
               'reconciled_by', r.reconciled_by,
               'created_at', r.created_at,
               'undone_at', r.undone_at,
               'version', r.version,
               'is_latest', r.status = 'active' and r.statement_date = v_until,
               'drift', case when r.status = 'active' then
                          private.natural_to_balance(v_acc.kind,
                            private.account_balance_at(v_acc.id, r.statement_date)
                            + private.custody_at(v_acc.id, r.statement_date) - r.statement_balance)
                        end)
             order by r.statement_date desc, r.created_at desc)
      from public.account_reconciliations r where r.account_id = v_acc.id), '[]'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 8. RPC: tandas
-- ---------------------------------------------------------------------

-- Alta. p_turns: lista en orden de entrega (ronda 1, 2, ...). Cada
-- elemento es {"owner_id": ...} (una de ustedes), {"counterparty_id": ...}
-- o {"name": "..."} (persona de fuera; se usa la que tenga ese nombre o se
-- crea). Un mismo participante puede repetirse: un turno por aparición
-- (D44). Quien la crea la administra y el dinero se guarda en una de sus
-- cuentas.
create function public.create_tanda(
  p_request_id uuid,
  p_household_id uuid,
  p_name text,
  p_turn_amount numeric,
  p_frequency text,
  p_first_round_on date,
  p_held_in_account_id uuid,
  p_turns jsonb,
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
  v_name text := btrim(coalesce(p_name, ''));
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_held public.accounts;
  v_my_owner uuid;
  v_count integer;
  v_tanda uuid := gen_random_uuid();
  v_fund uuid;
  v_custody uuid;
  v_first date;
  v_last date;
  e jsonb;
  v_round integer := 0;
  v_owner public.economic_owners;
  v_cp public.counterparties;
  v_cp_name text;
  v_member uuid;
  v_acc uuid;
  v_pair uuid[];
begin
  perform private.require_uid();
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_tanda', jsonb_build_object(
    'household_id', p_household_id, 'name', v_name, 'turn_amount', p_turn_amount, 'frequency', p_frequency,
    'first_round_on', p_first_round_on, 'held_in_account_id', p_held_in_account_id, 'turns', p_turns,
    'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_turn_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_frequency is null or p_frequency not in ('weekly', 'biweekly', 'semimonthly', 'monthly') then
    perform private.fail('invalid_input', 'frequency');
  end if;
  if p_first_round_on is null or p_first_round_on < date '2000-01-01' or p_first_round_on > private.today_mx() + 366 then
    perform private.fail('invalid_input', 'first_round_on');
  end if;
  if p_turns is null or jsonb_typeof(p_turns) <> 'array' then perform private.fail('invalid_input', 'turns'); end if;
  v_count := jsonb_array_length(p_turns);
  if v_count not between 2 and 60 then perform private.fail('invalid_input', 'turns'); end if;
  -- Quincenal: la primera ronda es un día 15 o un fin de mes.
  select min(r.due_on), max(r.due_on) into v_first, v_last
  from private.tanda_rounds(p_frequency, p_first_round_on, v_count) r;
  if v_first is distinct from p_first_round_on
     or (select count(*) from private.tanda_rounds(p_frequency, p_first_round_on, v_count)) <> v_count then
    perform private.fail('invalid_input', 'first_round_on');
  end if;

  -- El dinero se guarda en una cuenta de dinero de quien administra.
  select o.id into v_my_owner from public.economic_owners o where o.member_id = v_me.id;
  select * into v_held from public.accounts a
  where a.id = p_held_in_account_id and a.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if v_held.owner_id <> v_my_owner then perform private.fail('forbidden'); end if;
  if v_held.kind not in ('cash', 'checking', 'savings') then perform private.fail('invalid_account', 'kind'); end if;
  if v_held.archived_at is not null then perform private.fail('account_archived'); end if;

  insert into public.economic_owners (household_id, kind, fund_ref_type, fund_ref_id, display_name)
  values (p_household_id, 'fund', 'tanda', v_tanda, v_name)
  returning id into v_fund;
  insert into public.accounts (household_id, name, kind, owner_id, held_in_account_id, created_by)
  values (p_household_id, left('Caja de ' || v_name, 60), 'custody_cash', v_fund, v_held.id, v_me.id)
  returning id into v_custody;
  insert into public.tandas (id, household_id, name, admin_member_id, fund_owner_id, custody_account_id, turn_amount,
                             frequency, first_round_on, turns_count, notes, created_by)
  values (v_tanda, p_household_id, v_name, v_me.id, v_fund, v_custody, p_turn_amount, p_frequency,
          p_first_round_on, v_count, v_notes, v_me.id);

  for e in select x from jsonb_array_elements(p_turns) x loop
    v_round := v_round + 1;
    v_member := null;
    if jsonb_typeof(e) <> 'object' then perform private.fail('invalid_input', 'turns'); end if;

    if e ? 'owner_id' then
      select * into v_owner from public.economic_owners o
      where o.id = (e ->> 'owner_id')::uuid and o.household_id = p_household_id;
      if not found then perform private.fail('not_found'); end if;
      if v_owner.kind <> 'member' or v_owner.status <> 'active' then perform private.fail('invalid_input', 'turns'); end if;
      select m.id into v_member from public.tanda_members m where m.tanda_id = v_tanda and m.owner_id = v_owner.id;
      if v_member is null then
        v_pair := private.ensure_owner_balance_pair(p_household_id, v_owner.id, v_fund);
        insert into public.tanda_members (household_id, tanda_id, owner_id, balance_account_id)
        values (p_household_id, v_tanda, v_owner.id, v_pair[2])
        returning id into v_member;
      end if;
    else
      if e ? 'counterparty_id' then
        select * into v_cp from public.counterparties c
        where c.id = (e ->> 'counterparty_id')::uuid and c.household_id = p_household_id;
        if not found then perform private.fail('not_found'); end if;
      else
        v_cp_name := btrim(coalesce(e ->> 'name', ''));
        if char_length(v_cp_name) not between 1 and 80 then perform private.fail('invalid_input', 'turns'); end if;
        select * into v_cp from public.counterparties c
        where c.household_id = p_household_id and c.archived_at is null and lower(btrim(c.name)) = lower(v_cp_name);
        if not found then
          insert into public.counterparties (household_id, name, kind)
          values (p_household_id, v_cp_name, 'person')
          returning * into v_cp;
        end if;
      end if;
      if v_cp.archived_at is not null then perform private.fail('invalid_input', 'turns'); end if;
      select m.id into v_member from public.tanda_members m where m.tanda_id = v_tanda and m.counterparty_id = v_cp.id;
      if v_member is null then
        insert into public.accounts (household_id, name, kind, owner_id, counterparty_id, created_by)
        values (p_household_id, left('Saldo con ' || v_cp.name, 60), 'external_balance', v_fund, v_cp.id, v_me.id)
        returning id into v_acc;
        insert into public.tanda_members (household_id, tanda_id, counterparty_id, balance_account_id)
        values (p_household_id, v_tanda, v_cp.id, v_acc)
        returning id into v_member;
      end if;
    end if;

    insert into public.tanda_turns (household_id, tanda_id, round_no, tanda_member_id)
    values (p_household_id, v_tanda, v_round, v_member);
  end loop;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tanda, 'version', 1, 'fund_owner_id', v_fund, 'custody_account_id', v_custody,
    'turns_count', v_count, 'last_round_on', v_last,
    'pot', (p_turn_amount * v_count)::numeric(14, 2)));
end;
$$;

-- Aportación de un participante. De fuera: entra a la caja (Op11). De una
-- de ustedes: sale de p_account_id, una cuenta de dinero de esa persona
-- (Op12/Op13). Quien administra registra cualquiera; la otra persona,
-- solo las suyas.
create function public.record_tanda_contribution(
  p_request_id uuid,
  p_tanda_id uuid,
  p_tanda_member_id uuid,
  p_operation_date date,
  p_amount numeric,
  p_account_id uuid default null,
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
  t public.tandas;
  m public.tanda_members;
  v_owner public.economic_owners;
  v_acc public.accounts;
  v_who text;
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_tx uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tandas x where x.id = p_tanda_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'record_tanda_contribution', jsonb_build_object(
    'tanda_id', p_tanda_id, 'tanda_member_id', p_tanda_member_id, 'operation_date', p_operation_date,
    'amount', p_amount, 'account_id', p_account_id, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  t := private.lock_tanda(v_me, p_tanda_id, false);
  select * into m from public.tanda_members x where x.id = p_tanda_member_id and x.tanda_id = t.id;
  if not found then perform private.fail('not_found'); end if;
  if char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_operation_date is null or p_operation_date < date '2000-01-01' or p_operation_date > private.today_mx() then
    perform private.fail('invalid_input', 'operation_date');
  end if;

  if m.counterparty_id is not null then
    if t.admin_member_id <> v_me.id then perform private.fail('forbidden'); end if;
    if p_account_id is not null then perform private.fail('invalid_input', 'account'); end if;
    select c.name into v_who from public.counterparties c where c.id = m.counterparty_id;
    insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                     description, notes, recorded_by, updated_by, request_id,
                                     tanda_id, tanda_member_id)
    values (v_household, 'custody_receipt', p_operation_date, p_amount, t.custody_account_id, m.balance_account_id,
            left('Aportación de ' || v_who || ' a ' || t.name, 120), v_notes, v_me.id, v_me.id, p_request_id,
            t.id, m.id)
    returning id into v_tx;
  else
    select * into v_owner from public.economic_owners o where o.id = m.owner_id;
    if t.admin_member_id <> v_me.id and v_owner.member_id is distinct from v_me.id then
      perform private.fail('forbidden');
    end if;
    select * into v_acc from public.accounts a where a.id = p_account_id and a.household_id = v_household;
    if not found then perform private.fail('not_found'); end if;
    if v_acc.owner_id <> m.owner_id or v_acc.kind not in ('cash', 'checking', 'savings') then
      perform private.fail('invalid_account', 'tanda');
    end if;
    if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;
    insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                     description, notes, recorded_by, updated_by, request_id,
                                     tanda_id, tanda_member_id)
    values (v_household, 'tanda_contribution', p_operation_date, p_amount, v_acc.id, t.custody_account_id,
            left('Aportación a ' || t.name, 120), v_notes, v_me.id, v_me.id, p_request_id, t.id, m.id)
    returning id into v_tx;
  end if;
  perform private.write_entries(v_tx);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tx, 'version', 1, 'tanda_id', t.id,
    'custody', private.balance_of(t.custody_account_id)));
end;
$$;

-- Entrega del turno de una ronda, con lo que realmente se entrega (D42).
-- Solo quien administra. De fuera: sale de la caja hacia esa persona
-- (Op14). A una de ustedes: entra a p_to_account_id, una cuenta de dinero
-- de esa persona.
create function public.record_tanda_payout(
  p_request_id uuid,
  p_tanda_id uuid,
  p_round_no integer,
  p_operation_date date,
  p_amount numeric,
  p_to_account_id uuid default null,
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
  t public.tandas;
  u public.tanda_turns;
  m public.tanda_members;
  v_to public.accounts;
  v_to_id uuid;
  v_who text;
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_tx uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tandas x where x.id = p_tanda_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'record_tanda_payout', jsonb_build_object(
    'tanda_id', p_tanda_id, 'round_no', p_round_no, 'operation_date', p_operation_date,
    'amount', p_amount, 'to_account_id', p_to_account_id, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  t := private.lock_tanda(v_me, p_tanda_id, true);
  select * into u from public.tanda_turns x where x.tanda_id = t.id and x.round_no = p_round_no;
  if not found then perform private.fail('not_found'); end if;
  if exists (select 1 from public.transactions x where x.tanda_turn_id = u.id and x.status = 'posted') then
    perform private.fail('tanda_turn_delivered');
  end if;
  select * into m from public.tanda_members x where x.id = u.tanda_member_id;
  if char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_operation_date is null or p_operation_date < date '2000-01-01' or p_operation_date > private.today_mx() then
    perform private.fail('invalid_input', 'operation_date');
  end if;

  if m.counterparty_id is not null then
    if p_to_account_id is not null then perform private.fail('invalid_input', 'account'); end if;
    v_to_id := m.balance_account_id;
    select c.name into v_who from public.counterparties c where c.id = m.counterparty_id;
  else
    select * into v_to from public.accounts a where a.id = p_to_account_id and a.household_id = v_household;
    if not found then perform private.fail('not_found'); end if;
    if v_to.owner_id <> m.owner_id or v_to.kind not in ('cash', 'checking', 'savings') then
      perform private.fail('invalid_account', 'tanda');
    end if;
    if v_to.archived_at is not null then perform private.fail('account_archived'); end if;
    v_to_id := v_to.id;
    select o.display_name into v_who from public.economic_owners o where o.id = m.owner_id;
  end if;

  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   description, notes, recorded_by, updated_by, request_id,
                                   tanda_id, tanda_member_id, tanda_turn_id)
  values (v_household, 'tanda_payout', p_operation_date, p_amount, t.custody_account_id, v_to_id,
          left(t.name || ': turno ' || p_round_no || ' para ' || v_who, 120), v_notes, v_me.id, v_me.id,
          p_request_id, t.id, m.id, u.id)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  -- No se entrega dinero que la caja no tiene (en esa fecha y después).
  if not private.custody_ok_from(t.custody_account_id, p_operation_date) then
    perform private.fail('tanda_custody_short');
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tx, 'version', 1, 'tanda_id', t.id, 'round_no', p_round_no,
    'custody', private.balance_of(t.custody_account_id)));
end;
$$;

-- Intercambia los turnos de dos rondas que aún no se entregan. Solo quien
-- administra; queda en el historial.
create function public.swap_tanda_turns(
  p_request_id uuid,
  p_tanda_id uuid,
  p_expected_version integer,
  p_round_a integer,
  p_round_b integer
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
  t public.tandas;
  ua public.tanda_turns;
  ub public.tanda_turns;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tandas x where x.id = p_tanda_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'swap_tanda_turns', jsonb_build_object(
    'tanda_id', p_tanda_id, 'expected_version', p_expected_version, 'round_a', p_round_a, 'round_b', p_round_b),
    v_household);
  if v_replay is not null then return v_replay; end if;

  t := private.lock_tanda(v_me, p_tanda_id, true);
  if p_expected_version is null or t.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', t.version)::text);
  end if;
  select * into ua from public.tanda_turns x where x.tanda_id = t.id and x.round_no = p_round_a for update;
  if not found then perform private.fail('not_found'); end if;
  select * into ub from public.tanda_turns x where x.tanda_id = t.id and x.round_no = p_round_b for update;
  if not found then perform private.fail('not_found'); end if;
  if ua.id = ub.id or ua.tanda_member_id = ub.tanda_member_id then perform private.fail('invalid_input', 'rounds'); end if;
  if exists (select 1 from public.transactions x
             where x.tanda_turn_id in (ua.id, ub.id) and x.status = 'posted') then
    perform private.fail('tanda_turn_delivered');
  end if;

  update public.tanda_turns set tanda_member_id = ub.tanda_member_id, version = version + 1 where id = ua.id;
  update public.tanda_turns set tanda_member_id = ua.tanda_member_id, version = version + 1 where id = ub.id;
  update public.tandas set version = version + 1 where id = t.id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', t.id, 'version', t.version + 1));
end;
$$;

-- Nombre de un participante.
create function private.tanda_member_name(p_member public.tanda_members)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select o.display_name from public.economic_owners o where o.id = p_member.owner_id),
                  (select c.name from public.counterparties c where c.id = p_member.counterparty_id));
$$;

-- Lista de tandas del espacio y el dinero de tandas guardado en cada
-- cuenta ("De otros en tu cuenta", DSP-09).
create function public.tandas_overview(p_household_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_today date := private.today_mx();
begin
  perform private.require_uid();
  v_me := private.require_active_member(p_household_id);

  return jsonb_build_object(
    'as_of', v_today,
    'tandas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.id, 'version', t.version, 'name', t.name, 'status', t.status,
               'admin_member_id', t.admin_member_id, 'is_admin', t.admin_member_id = v_me.id,
               'turn_amount', t.turn_amount, 'frequency', t.frequency, 'first_round_on', t.first_round_on,
               'turns_count', t.turns_count, 'pot', (t.turn_amount * t.turns_count)::numeric(14, 2),
               'custody', private.balance_of(t.custody_account_id),
               'held_in_account_id', c.held_in_account_id,
               'delivered_count', (select count(*) from public.tanda_turns u
                                   where u.tanda_id = t.id and exists (
                                     select 1 from public.transactions x
                                     where x.tanda_turn_id = u.id and x.status = 'posted')),
               'next_round', (select jsonb_build_object('round_no', r.round_no, 'due_on', r.due_on,
                                                        'recipient', private.tanda_member_name(m))
                              from private.tanda_rounds(t.frequency, t.first_round_on, t.turns_count) r
                              join public.tanda_turns u on u.tanda_id = t.id and u.round_no = r.round_no
                              join public.tanda_members m on m.id = u.tanda_member_id
                              where not exists (select 1 from public.transactions x
                                                where x.tanda_turn_id = u.id and x.status = 'posted')
                              order by r.round_no limit 1),
               'my_member_id', (select m.id from public.tanda_members m
                                join public.economic_owners o on o.id = m.owner_id
                                where m.tanda_id = t.id and o.member_id = v_me.id))
             order by t.status, t.created_at desc)
      from public.tandas t
      join public.accounts c on c.id = t.custody_account_id
      where t.household_id = p_household_id), '[]'::jsonb),
    'custody_by_account', coalesce((
      select jsonb_agg(jsonb_build_object('account_id', x.held_in_account_id, 'amount', x.amount, 'tandas', x.names)
             order by x.held_in_account_id)
      from (
        select c.held_in_account_id, sum(private.balance_of(c.id))::numeric(14, 2) as amount,
               jsonb_agg(t.name order by t.name) as names
        from public.accounts c
        join public.tandas t on t.custody_account_id = c.id
        where c.household_id = p_household_id and c.kind = 'custody_cash'
          and private.balance_of(c.id) <> 0
        group by c.held_in_account_id
      ) x), '[]'::jsonb)
  );
end;
$$;

-- Detalle de una tanda: participantes y sus saldos, rondas con fecha y a
-- quién le toca, movimientos. Saldo de un participante en lenguaje
-- cotidiano: positivo = la tanda le debe (aportó más de lo recibido).
create function public.tanda_detail(p_tanda_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  t public.tandas;
  v_held uuid;
  v_today date := private.today_mx();
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tandas x where x.id = p_tanda_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  select * into t from public.tandas x where x.id = p_tanda_id;
  select c.held_in_account_id into v_held from public.accounts c where c.id = t.custody_account_id;

  return jsonb_build_object(
    'id', t.id, 'version', t.version, 'name', t.name, 'status', t.status, 'notes', t.notes,
    'admin_member_id', t.admin_member_id, 'is_admin', t.admin_member_id = v_me.id,
    'turn_amount', t.turn_amount, 'frequency', t.frequency, 'first_round_on', t.first_round_on,
    'turns_count', t.turns_count, 'pot', (t.turn_amount * t.turns_count)::numeric(14, 2),
    'fund_owner_id', t.fund_owner_id, 'custody_account_id', t.custody_account_id,
    'held_in_account_id', v_held,
    'custody', private.balance_of(t.custody_account_id),
    'as_of', v_today,
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', m.id, 'name', private.tanda_member_name(m),
               'owner_id', m.owner_id, 'counterparty_id', m.counterparty_id,
               'member_id', (select o.member_id from public.economic_owners o where o.id = m.owner_id),
               'is_me', exists (select 1 from public.economic_owners o where o.id = m.owner_id and o.member_id = v_me.id),
               'turns', (select count(*) from public.tanda_turns u where u.tanda_member_id = m.id),
               'per_round', (t.turn_amount * (select count(*) from public.tanda_turns u where u.tanda_member_id = m.id))::numeric(14, 2),
               'contributed', (select coalesce(sum(x.amount), 0)::numeric(14, 2) from public.transactions x
                               where x.tanda_member_id = m.id and x.status = 'posted'
                                 and x.type in ('custody_receipt', 'tanda_contribution')),
               'received', (select coalesce(sum(x.amount), 0)::numeric(14, 2) from public.transactions x
                            where x.tanda_member_id = m.id and x.status = 'posted' and x.type = 'tanda_payout'),
               'tanda_owes', (-private.balance_of(m.balance_account_id))::numeric(14, 2))
             order by (select min(u.round_no) from public.tanda_turns u where u.tanda_member_id = m.id))
      from public.tanda_members m where m.tanda_id = t.id), '[]'::jsonb),
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
               'round_no', r.round_no, 'due_on', r.due_on, 'turn_id', u.id,
               'tanda_member_id', u.tanda_member_id,
               'recipient', private.tanda_member_name(m),
               'payout', (select jsonb_build_object('transaction_id', x.id, 'amount', x.amount,
                                                    'operation_date', x.operation_date, 'version', x.version)
                          from public.transactions x where x.tanda_turn_id = u.id and x.status = 'posted'))
             order by r.round_no)
      from private.tanda_rounds(t.frequency, t.first_round_on, t.turns_count) r
      join public.tanda_turns u on u.tanda_id = t.id and u.round_no = r.round_no
      join public.tanda_members m on m.id = u.tanda_member_id), '[]'::jsonb),
    'movements', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x.id, 'type', x.type, 'operation_date', x.operation_date, 'amount', x.amount,
               'status', x.status, 'version', x.version, 'description', x.description,
               'tanda_member_id', x.tanda_member_id,
               'round_no', (select u.round_no from public.tanda_turns u where u.id = x.tanda_turn_id),
               'account_id', case when x.type = 'tanda_contribution' then x.account_id
                                  when x.type = 'tanda_payout' and m.owner_id is not null then x.to_account_id end,
               'recorded_by', x.recorded_by, 'created_at', x.created_at,
               'can_void', x.status = 'posted' and private.can_edit_transaction(v_me.id, x))
             order by x.operation_date desc, x.created_at desc)
      from public.transactions x
      join public.tanda_members m on m.id = x.tanda_member_id
      where x.tanda_id = t.id), '[]'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 9. Seguridad: permisos
-- ---------------------------------------------------------------------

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
  public.debts_overview(uuid, date),
  -- Fase 3B
  public.propose_agreement(uuid, uuid, uuid, uuid, text, numeric, text, numeric, text, date, text),
  public.respond_agreement(uuid, uuid, integer, boolean, text),
  public.propose_agreement_change(uuid, uuid, integer, text, numeric, text, numeric, text, date, text),
  public.propose_agreement_cancel(uuid, uuid, integer, text),
  public.withdraw_agreement_proposal(uuid, uuid, integer),
  public.pay_agreement(uuid, uuid, date, uuid, uuid, numeric, text),
  public.confirm_agreement_payment(uuid, uuid, integer, boolean, text),
  public.agreements_overview(uuid, date),
  public.agreement_detail(uuid, date),
  -- Fase 3C
  public.advance_installment_plan(uuid, uuid, integer, uuid, date, numeric, integer, text),
  public.restructure_installment_plan(uuid, uuid, integer, date, integer),
  public.record_refund(uuid, uuid, date, numeric, integer, text, text),
  public.forgive_agreement(uuid, uuid, integer, date, text),
  -- Fase 4A
  public.create_tanda(uuid, uuid, text, numeric, text, date, uuid, jsonb, text),
  public.record_tanda_contribution(uuid, uuid, uuid, date, numeric, uuid, text),
  public.record_tanda_payout(uuid, uuid, integer, date, numeric, uuid, text),
  public.swap_tanda_turns(uuid, uuid, integer, integer, integer),
  public.tandas_overview(uuid),
  public.tanda_detail(uuid)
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
