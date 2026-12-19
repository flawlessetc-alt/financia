-- =====================================================================
-- FINANCIA · Fase 4 · Entrega 4C
-- Participar en tandas de otras personas (PLAN_FASE_4 §4C, D41, D23,
-- D46, D47).
--
-- Reglas:
--   * Tanda ajena: la organiza alguien de fuera (contraparte). Una de
--     ustedes participa con uno o más turnos. Su saldo con la tanda es una
--     cuenta 'external_balance' de esa persona con quien organiza
--     ("Tanda <nombre>"): positivo = la tanda te debe; negativo = le debes.
--   * Aportación ('tanda_share_contribution'): sale de tu cuenta y sube lo
--     que la tanda te debe. No es gasto.
--   * Turno recibido ('tanda_share_payout'): entra a tu cuenta y baja lo
--     que la tanda te debe. No es ingreso. Si lo recibes antes de terminar
--     de aportar, el saldo queda negativo: le debes a la tanda (aparece en
--     Deudas) y las aportaciones que faltan siguen como compromiso.
--   * Si te entregan menos (D46), la diferencia sigue como "la tanda te
--     debe". Solo si tú la das por perdida se registra como gasto
--     ('tanda_share_loss', categoría "Intereses y comisiones").
--   * Planeación (D23): tus aportaciones son compromiso; tu turno solo se
--     informa ("por cobrar") y no cuenta en el disponible hasta recibirlo.
--   * Pasar una tanda capturada como pago programado (D47): sus pagos ya
--     registrados como gasto se anulan y se registran como aportaciones
--     (misma fecha, cuenta e importe, enlazadas con
--     replaces_transaction_id); los de un periodo conciliado se quedan
--     como están. El pago programado se archiva.
--   * Solo la persona que participa registra; la otra la ve (D1).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------

create table public.tanda_shares (
  id                        uuid primary key default gen_random_uuid(),
  household_id              uuid not null references public.households (id),
  owner_id                  uuid not null,
  organizer_counterparty_id uuid not null,
  balance_account_id        uuid not null unique,
  name                      text not null check (char_length(btrim(name)) between 1 and 60),
  turn_amount               numeric(14, 2) not null check (turn_amount > 0),
  frequency                 text not null check (frequency in ('weekly', 'biweekly', 'semimonthly', 'monthly')),
  first_round_on            date not null,
  turns_count               smallint not null check (turns_count between 2 and 60),
  my_rounds                 smallint[] not null,
  status                    text not null default 'active' check (status in ('active', 'closed')),
  source_item_id            uuid,
  notes                     text check (notes is null or char_length(notes) <= 500),
  created_by                uuid not null,
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now(),
  version                   integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, organizer_counterparty_id) references public.counterparties (household_id, id),
  foreign key (household_id, balance_account_id) references public.accounts (household_id, id),
  foreign key (household_id, source_item_id) references public.scheduled_items (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  check (cardinality(my_rounds) between 1 and turns_count - 1)
);
create index tanda_shares_household_idx on public.tanda_shares (household_id, status);
comment on table public.tanda_shares is 'Participación de una de ustedes en una tanda que organiza otra persona (D41).';
comment on column public.tanda_shares.my_rounds is 'Rondas en que te toca recibir (uno o más turnos completos, D44).';
comment on column public.tanda_shares.balance_account_id is 'Saldo con la tanda: positivo = la tanda te debe; negativo = le debes.';

alter table public.transactions drop constraint transactions_type_check;
alter table public.transactions
  add constraint transactions_type_check check (type in (
    'income', 'expense', 'transfer', 'owner_contribution', 'owner_withdrawal',
    'member_support', 'card_payment', 'card_charge', 'loan_given', 'loan_received',
    'loan_payment', 'settlement', 'paid_on_behalf', 'tanda_contribution',
    'tanda_payout', 'custody_receipt', 'opening_balance', 'adjustment',
    'refund', 'forgiveness', 'tanda_cover',
    'tanda_share_contribution', 'tanda_share_payout', 'tanda_share_loss'));

alter table public.transactions add column tanda_share_id uuid;
alter table public.transactions
  add constraint transactions_tanda_share_fk foreign key (household_id, tanda_share_id)
    references public.tanda_shares (household_id, id),
  add constraint transactions_tanda_share_check check (
    (type in ('tanda_share_contribution', 'tanda_share_payout', 'tanda_share_loss')) = (tanda_share_id is not null));
create index transactions_tanda_share_idx on public.transactions (tanda_share_id) where tanda_share_id is not null;
comment on column public.transactions.tanda_share_id is 'Movimiento de una tanda ajena: aportación, turno recibido o lo que se dio por perdido.';

create trigger set_updated_at before update on public.tanda_shares for each row execute function private.set_updated_at();
create trigger audit after insert or update or delete on public.tanda_shares for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.tanda_shares for each row execute function private.broadcast_change();
alter table public.tanda_shares enable row level security;
create policy tanda_shares_select on public.tanda_shares
  for select to authenticated using (private.is_active_member(household_id));
revoke all on public.tanda_shares from public, anon, authenticated;
grant select on public.tanda_shares to authenticated;

-- ---------------------------------------------------------------------
-- 2. Calendario
-- ---------------------------------------------------------------------

create function private.tanda_share_paid(p_share_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(x.amount), 0)::numeric(14, 2)
  from public.transactions x
  where x.tanda_share_id = p_share_id and x.status = 'posted' and x.type = 'tanda_share_contribution';
$$;

-- Lo recibido de tus turnos más lo que diste por perdido (D46).
create function private.tanda_share_settled(p_share_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(x.amount), 0)::numeric(14, 2)
  from public.transactions x
  where x.tanda_share_id = p_share_id and x.status = 'posted' and x.type in ('tanda_share_payout', 'tanda_share_loss');
$$;

-- Por ronda: tu aportación (esperada, aplicada en orden, pendiente) y, si
-- es una de tus rondas, tu turno (bolsa, recibido en orden, pendiente).
create function private.tanda_share_schedule(p_share_id uuid)
returns table (
  round_no      integer,
  due_on        date,
  expected      numeric,
  applied       numeric,
  pending       numeric,
  is_my_turn    boolean,
  turn_expected numeric,
  turn_settled  numeric,
  turn_pending  numeric
)
language sql
stable
security definer
set search_path = ''
as $$
  with s as (
    select * from public.tanda_shares x where x.id = p_share_id
  ),
  k as (
    select (s.turn_amount * cardinality(s.my_rounds))::numeric(14, 2) as per_round,
           (s.turn_amount * s.turns_count)::numeric(14, 2) as pot,
           private.tanda_share_paid(s.id) as paid,
           private.tanda_share_settled(s.id) as settled
    from s
  ),
  r as (
    select x.round_no, x.due_on from s cross join lateral private.tanda_rounds(s.frequency, s.first_round_on, s.turns_count) x
  ),
  mt as (
    select u.rn::integer as round_no, (row_number() over (order by u.rn))::integer as seq
    from s cross join lateral unnest(s.my_rounds) as u(rn)
  ),
  g as (
    select r.round_no, r.due_on, k.per_round, k.pot, mt.seq,
           least(greatest(k.paid - (r.round_no - 1) * k.per_round, 0), k.per_round) as applied,
           case when mt.seq is not null then least(greatest(k.settled - (mt.seq - 1) * k.pot, 0), k.pot) end as settled
    from r cross join k left join mt on mt.round_no = r.round_no
  )
  select g.round_no, g.due_on, g.per_round, g.applied::numeric(14, 2), (g.per_round - g.applied)::numeric(14, 2),
         g.seq is not null,
         case when g.seq is not null then g.pot end,
         g.settled::numeric(14, 2),
         case when g.seq is not null then (g.pot - g.settled)::numeric(14, 2) end
  from g;
$$;

-- Lo que falta para cerrar tu participación (vacío = se puede).
create function private.tanda_share_close_issues(p_share_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with s as (select * from public.tanda_shares x where x.id = p_share_id),
  t as (
    select coalesce(sum(c.pending), 0)::numeric(14, 2) as contributions,
           coalesce(sum(c.turn_pending) filter (where c.is_my_turn), 0)::numeric(14, 2) as turns
    from private.tanda_share_schedule(p_share_id) c
  )
  select coalesce(jsonb_agg(i.j order by i.ord), '[]'::jsonb)
  from (
    select 1 as ord, jsonb_build_object('code', 'contributions', 'amount', t.contributions) as j from t where t.contributions > 0
    union all
    select 2, jsonb_build_object('code', 'turns', 'amount', t.turns) from t where t.turns > 0
    union all
    select 3, jsonb_build_object('code', 'balance', 'amount', private.balance_of(s.balance_account_id))
    from s where private.balance_of(s.balance_account_id) <> 0
  ) i;
$$;

-- Bloquea una participación activa y confirma que es de quien actúa.
create function private.lock_tanda_share(p_me public.household_members, p_share_id uuid)
returns public.tanda_shares
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.tanda_shares;
begin
  select * into s from public.tanda_shares x
  where x.id = p_share_id and x.household_id = p_me.household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if s.status <> 'active' then perform private.fail('tanda_state'); end if;
  if not exists (select 1 from public.economic_owners o where o.id = s.owner_id and o.member_id = p_me.id) then
    perform private.fail('forbidden');
  end if;
  return s;
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Reglas en movimientos
-- ---------------------------------------------------------------------

-- El saldo con una tanda ajena solo se mueve con sus movimientos; el
-- enlace, el importe, la fecha y las cuentas no cambian (se anula y se
-- registra de nuevo).
create function private.check_tanda_share_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.tanda_shares;
  a public.accounts;
  b public.accounts;
begin
  if new.tanda_share_id is null then
    if exists (select 1 from public.tanda_shares x where x.balance_account_id in (new.account_id, new.to_account_id)) then
      perform private.fail('invalid_account', 'system');
    end if;
    if tg_op = 'UPDATE' and old.tanda_share_id is not null then perform private.fail('tanda_linked'); end if;
    if tg_op = 'INSERT' and new.replaces_transaction_id is not null and exists (
         select 1 from public.transactions o where o.id = new.replaces_transaction_id and o.tanda_share_id is not null) then
      perform private.fail('tanda_linked');
    end if;
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if new.tanda_share_id is distinct from old.tanda_share_id
       or (new.amount, new.operation_date, new.account_id, new.to_account_id, new.type, new.category_id)
          is distinct from (old.amount, old.operation_date, old.account_id, old.to_account_id, old.type, old.category_id) then
      perform private.fail('tanda_linked');
    end if;
    return new;
  end if;

  select * into s from public.tanda_shares x where x.id = new.tanda_share_id and x.household_id = new.household_id;
  if not found then perform private.fail('not_found'); end if;
  select * into a from public.accounts x where x.id = new.account_id;
  select * into b from public.accounts x where x.id = new.to_account_id;

  if new.type = 'tanda_share_contribution' then
    if b.id is distinct from s.balance_account_id or a.owner_id <> s.owner_id or a.kind not in ('cash', 'checking', 'savings') then
      perform private.fail('invalid_account', 'tanda');
    end if;
  elsif new.type = 'tanda_share_payout' then
    if a.id <> s.balance_account_id or b.owner_id is distinct from s.owner_id or b.kind not in ('cash', 'checking', 'savings') then
      perform private.fail('invalid_account', 'tanda');
    end if;
  elsif new.type = 'tanda_share_loss' then
    if a.id <> s.balance_account_id or new.to_account_id is not null
       or new.category_id is distinct from private.system_category(new.household_id, 'interest_fees') then
      perform private.fail('invalid_account', 'tanda');
    end if;
  end if;
  return new;
end;
$$;

-- Una participación cerrada ya no se mueve.
create function private.check_tanda_share_after()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.tanda_shares s where s.id = new.tanda_share_id and s.status <> 'active') then
    perform private.fail('tanda_state');
  end if;
  return null;
end;
$$;

create trigger check_tanda_share_link
  before insert or update on public.transactions
  for each row execute function private.check_tanda_share_link();

create trigger check_tanda_share_after
  after update of status on public.transactions
  for each row when (new.tanda_share_id is not null)
  execute function private.check_tanda_share_after();

-- Revisión de tandas ajenas:
--   4j saldo con la tanda que no es external_balance de esa persona con quien organiza
--   4k línea en ese saldo que no viene de un movimiento de esa tanda
--   4l participación cerrada que no quedó en cero
--   4m rondas propias fuera de 1..turns_count o repetidas
create function private.check_tanda_share_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-4j', s.id::text from public.tanda_shares s
  join public.accounts a on a.id = s.balance_account_id
  join public.economic_owners o on o.id = s.owner_id
  where s.household_id = p_household_id
    and (a.kind <> 'external_balance' or a.owner_id <> s.owner_id or a.counterparty_id <> s.organizer_counterparty_id
         or o.kind <> 'member')
  union all
  select 'INV-4k', e.id::text from public.transaction_entries e
  join public.tanda_shares s on s.balance_account_id = e.account_id
  join public.transactions x on x.id = e.transaction_id
  where e.household_id = p_household_id and x.tanda_share_id is distinct from s.id
  union all
  select 'INV-4l', s.id::text from public.tanda_shares s
  where s.household_id = p_household_id and s.status = 'closed'
    and jsonb_array_length(private.tanda_share_close_issues(s.id)) > 0
  union all
  select 'INV-4m', s.id::text from public.tanda_shares s
  where s.household_id = p_household_id
    and (exists (select 1 from unnest(s.my_rounds) r where r < 1 or r > s.turns_count)
         or (select count(distinct r) from unnest(s.my_rounds) r) <> cardinality(s.my_rounds));
$$;

-- ---------------------------------------------------------------------
-- 4. Libro
-- ---------------------------------------------------------------------

-- Igual que en 4B, más:
--   tanda_share_contribution  a = tu cuenta, b = saldo con la tanda: a − / b +
--   tanda_share_payout        a = saldo con la tanda, b = tu cuenta: a − / b +
--   tanda_share_loss          a = saldo con la tanda: a − / gasto + (D46)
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
  c public.accounts;
  v_m public.tanda_members;
  v_cat uuid;
  v_cat2 uuid;
  v_pair uuid[];
  v_pair2 uuid[];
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

  when 'transfer', 'card_payment', 'loan_payment', 'tanda_share_contribution', 'tanda_share_payout' then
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

  when 'tanda_cover' then
    -- E.10 / D45: quien administra pone el dinero de un participante.
    if b.kind <> 'custody_cash' then perform private.fail('invalid_account', 'tanda'); end if;
    select * into v_m from public.tanda_members x where x.id = t.tanda_member_id;
    if v_m.counterparty_id is not null then
      select * into c from public.accounts x where x.id = v_m.cover_account_id;
      if c.id is null or c.kind <> 'external_balance' or c.owner_id <> a.owner_id or c.counterparty_id <> v_m.counterparty_id then
        perform private.fail('invalid_account', 'tanda');
      end if;
      insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
        (t.household_id, t.id, a.id,                 null, a.owner_id, -t.amount),
        (t.household_id, t.id, c.id,                 null, a.owner_id,  t.amount),
        (t.household_id, t.id, b.id,                 null, b.owner_id,  t.amount),
        (t.household_id, t.id, v_m.balance_account_id, null, b.owner_id, -t.amount);
    else
      v_pair  := private.ensure_owner_balance_pair(t.household_id, a.owner_id, v_m.owner_id);
      v_pair2 := private.ensure_owner_balance_pair(t.household_id, v_m.owner_id, b.owner_id);
      if v_pair2[2] <> v_m.balance_account_id then perform private.fail('invalid_account', 'tanda'); end if;
      insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
        (t.household_id, t.id, a.id,       null, a.owner_id,     -t.amount),
        (t.household_id, t.id, v_pair[1],  null, a.owner_id,      t.amount),
        (t.household_id, t.id, v_pair[2],  null, v_m.owner_id,   -t.amount),
        (t.household_id, t.id, v_pair2[1], null, v_m.owner_id,    t.amount),
        (t.household_id, t.id, v_pair2[2], null, b.owner_id,     -t.amount),
        (t.household_id, t.id, b.id,       null, b.owner_id,      t.amount);
    end if;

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

  when 'tanda_share_loss' then
    -- D46: lo que la tanda ajena ya no te va a entregar, como gasto.
    if a.kind <> 'external_balance' or t.category_id is null then perform private.fail('invalid_account', 'tanda'); end if;
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id, null,          a.owner_id, -t.amount),
      (t.household_id, t.id, null, t.category_id, a.owner_id,  t.amount);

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


-- ---------------------------------------------------------------------
-- 5. Planeación (D23)
-- ---------------------------------------------------------------------

-- Fechas de las tandas ajenas activas:
--   'tanda_share_contribution' tu aportación (compromiso)
--   'tanda_share_turn'         tu turno por recibir (informativo)
create function private.tanda_share_occurrences(p_household_id uuid, p_until date)
returns table (
  share_id        uuid,
  due_date        date,
  direction       text,
  purpose         text,
  title           text,
  owner_id        uuid,
  expected_amount numeric,
  confirmed_amount numeric,
  pending_amount  numeric,
  status          text
)
language sql
stable
security definer
set search_path = ''
as $$
  with x as (
    select s.id, s.name, s.owner_id, c.*
    from public.tanda_shares s
    cross join lateral private.tanda_share_schedule(s.id) c
    where s.household_id = p_household_id and s.status = 'active' and c.due_on <= p_until
  ),
  rows_ as (
    select x.id, x.due_on, 'outflow' as direction, 'tanda_share_contribution' as purpose,
           left('Tanda ' || x.name || ' · ronda ' || x.round_no, 120) as title, x.owner_id,
           x.expected, x.applied, x.pending
    from x
    union all
    select x.id, x.due_on, 'inflow', 'tanda_share_turn',
           left('Tu turno · tanda ' || x.name || ' · ronda ' || x.round_no, 120), x.owner_id,
           x.turn_expected, x.turn_settled, x.turn_pending
    from x where x.is_my_turn
  )
  select r.id, r.due_on, r.direction, r.purpose, r.title, r.owner_id,
         r.expected::numeric(14, 2), r.applied::numeric(14, 2), r.pending::numeric(14, 2),
         case when r.pending <= 0 then 'confirmed' when r.applied > 0 then 'partial' else 'pending' end
  from rows_ r;
$$;

-- Igual que en 4B más tus aportaciones a tandas ajenas (compromiso, D23).
create or replace function private.view_occurrences(p_household_id uuid, p_owners uuid[], p_until date)
returns table (
  item_id         uuid,
  due_date        date,
  direction       text,
  purpose         text,
  title           text,
  owner_id        uuid,
  expected_amount numeric,
  confirmed_amount numeric,
  pending_amount  numeric,
  status          text,
  amount_is_estimate boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select r.item_id, r.due_date, i.direction, i.purpose, i.title, i.owner_id,
         r.expected_amount, r.confirmed_amount, r.pending_amount, r.status, i.amount_is_estimate
  from private.occurrence_rows(p_household_id, p_until) r
  join public.scheduled_items i on i.id = r.item_id
  where i.owner_id = any (p_owners)
    and r.status in ('pending', 'partial')
    and not (i.purpose = 'contribution'
             and exists (select 1 from public.economic_owners o
                         where o.id = any (p_owners) and o.kind = 'shared' and o.household_id = p_household_id))
  union all
  select x.agreement_id, x.due_date, 'outflow', 'agreement_payment',
         left('Pago a ' || oc.display_name || ' · ' || x.concept, 120), x.debtor_owner_id,
         x.expected_amount, x.confirmed_amount, x.pending_amount, x.status, false
  from private.agreement_installments(p_household_id, p_until) x
  join public.economic_owners oc on oc.id = x.creditor_owner_id
  where x.debtor_owner_id = any (p_owners)
    and not (x.creditor_owner_id = any (p_owners))
    and x.status in ('pending', 'partial')
  union all
  select y.tanda_id, y.due_date, y.direction, y.purpose, y.title, y.owner_id,
         y.expected_amount, y.confirmed_amount, y.pending_amount, y.status, false
  from private.tanda_occurrences(p_household_id, p_until) y
  where y.purpose = 'tanda_contribution'
    and y.owner_id = any (p_owners)
    and y.status in ('pending', 'partial')
  union all
  select z.share_id, z.due_date, z.direction, z.purpose, z.title, z.owner_id,
         z.expected_amount, z.confirmed_amount, z.pending_amount, z.status, false
  from private.tanda_share_occurrences(p_household_id, p_until) z
  where z.purpose = 'tanda_share_contribution'
    and z.owner_id = any (p_owners)
    and z.status in ('pending', 'partial');
$$;


-- Igual que en 4B más las fechas de las tandas ajenas (aportación y turno).
create or replace function public.planned_occurrences(
  p_household_id uuid,
  p_from date,
  p_to date,
  p_as_of date default null
)
returns table (
  item_id            uuid,
  due_date           date,
  fortnight_start    date,
  occurrence_id      uuid,
  occurrence_version integer,
  title              text,
  purpose            text,
  direction          text,
  owner_id           uuid,
  account_id         uuid,
  to_account_id      uuid,
  category_id        uuid,
  amount_is_estimate boolean,
  expected_amount    numeric,
  confirmed_amount   numeric,
  pending_amount     numeric,
  status             text,
  is_overdue         boolean,
  is_waived          boolean,
  item_version       integer
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_me public.household_members;
  v_today date;
begin
  v_me := private.require_active_member(p_household_id);
  v_today := coalesce(p_as_of, private.today_mx());
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 400 then
    perform private.fail('invalid_input', 'range');
  end if;

  return query
  select z.* from (
    select r.item_id, r.due_date, private.fortnight_start(r.due_date), r.occurrence_id, r.occurrence_version,
           i.title, i.purpose, i.direction, i.owner_id, i.account_id, i.to_account_id, i.category_id,
           i.amount_is_estimate, r.expected_amount, r.confirmed_amount, r.pending_amount, r.status,
           (r.status in ('pending', 'partial') and r.due_date < v_today), r.is_waived, i.version
    from private.occurrence_rows(p_household_id, p_to) r
    join public.scheduled_items i on i.id = r.item_id
    where r.due_date >= p_from
       or (r.status in ('pending', 'partial') and r.due_date < v_today)
    union all
    select x.agreement_id, x.due_date, private.fortnight_start(x.due_date), null::uuid, 0,
           v.title, v.purpose, v.direction, v.owner_id, null::uuid, null::uuid, null::uuid,
           false, x.expected_amount, x.confirmed_amount, x.pending_amount, x.status,
           (x.status in ('pending', 'partial') and x.due_date < v_today), false, x.agreement_version
    from private.agreement_installments(p_household_id, p_to) x
    join public.economic_owners od on od.id = x.debtor_owner_id
    join public.economic_owners oc on oc.id = x.creditor_owner_id
    cross join lateral (values
      ('agreement_payment', 'outflow', x.debtor_owner_id, left('Pago a ' || oc.display_name || ' · ' || x.concept, 120)),
      ('agreement_receivable', 'inflow', x.creditor_owner_id, left('Cobro a ' || od.display_name || ' · ' || x.concept, 120))
    ) as v (purpose, direction, owner_id, title)
    where x.due_date >= p_from
       or (x.status in ('pending', 'partial') and x.due_date < v_today)
    union all
    select y.tanda_id, y.due_date, private.fortnight_start(y.due_date), null::uuid, 0,
           y.title, y.purpose, y.direction, y.owner_id, null::uuid, null::uuid, null::uuid,
           false, y.expected_amount, y.confirmed_amount, y.pending_amount, y.status,
           (y.status in ('pending', 'partial') and y.due_date < v_today), false,
           (select t.version from public.tandas t where t.id = y.tanda_id)
    from private.tanda_occurrences(p_household_id, p_to) y
    where y.due_date >= p_from
       or (y.status in ('pending', 'partial') and y.due_date < v_today)
    union all
    select w.share_id, w.due_date, private.fortnight_start(w.due_date), null::uuid, 0,
           w.title, w.purpose, w.direction, w.owner_id, null::uuid, null::uuid, null::uuid,
           false, w.expected_amount, w.confirmed_amount, w.pending_amount, w.status,
           (w.status in ('pending', 'partial') and w.due_date < v_today), false,
           (select s.version from public.tanda_shares s where s.id = w.share_id)
    from private.tanda_share_occurrences(p_household_id, p_to) w
    where w.due_date >= p_from
       or (w.status in ('pending', 'partial') and w.due_date < v_today)
  ) z
  order by z.due_date, z.direction desc, z.title;
end;
$$;


-- ---------------------------------------------------------------------
-- 6. Exportación personal con las tandas ajenas (sección L)
-- ---------------------------------------------------------------------

alter function private.build_personal_export(uuid) rename to build_personal_export_4b;

create function private.tanda_shares_export(p_member_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', s.id,
    'name', s.name,
    'status', s.status,
    'organizer', c.name,
    'turn_amount', s.turn_amount,
    'frequency', s.frequency,
    'first_round_on', s.first_round_on,
    'turns_count', s.turns_count,
    'my_rounds', to_jsonb(s.my_rounds),
    'balance', private.balance_of(s.balance_account_id),
    'created_at', s.created_at,
    'movements', (select coalesce(jsonb_agg(jsonb_build_object(
                    'transaction_id', x.id, 'type', x.type, 'operation_date', x.operation_date,
                    'amount', x.amount, 'status', x.status, 'replaces_transaction_id', x.replaces_transaction_id)
                    order by x.operation_date, x.created_at), '[]'::jsonb)
                  from public.transactions x where x.tanda_share_id = s.id)
  ) order by s.created_at), '[]'::jsonb)
  from public.tanda_shares s
  join public.economic_owners o on o.id = s.owner_id
  join public.counterparties c on c.id = s.organizer_counterparty_id
  where o.member_id = p_member_id;
$$;

create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language sql
stable
security definer
set search_path = ''
as $$
  select x.data || jsonb_build_object('tanda_shares', private.tanda_shares_export(p_member_id)), x.paths
  from private.build_personal_export_4b(p_member_id) x;
$$;

-- ---------------------------------------------------------------------
-- 7. RPC
-- ---------------------------------------------------------------------

-- Alta de tu participación en una tanda ajena. p_organizer_counterparty_id
-- o p_organizer_name (se usa la persona con ese nombre o se crea).
-- p_my_rounds: las rondas en que te toca recibir. p_source_item_id: el
-- pago programado con que la llevabas (D47).
create function public.create_tanda_share(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_name text,
  p_organizer_counterparty_id uuid,
  p_organizer_name text,
  p_turn_amount numeric,
  p_frequency text,
  p_first_round_on date,
  p_turns_count integer,
  p_my_rounds integer[],
  p_source_item_id uuid default null,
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
  v_owner public.economic_owners;
  v_cp public.counterparties;
  v_cp_name text;
  v_rounds smallint[];
  v_first date;
  v_last date;
  v_item public.scheduled_items;
  v_acc_name text;
  v_acc uuid;
  v_share uuid := gen_random_uuid();
  x public.transactions;
  a public.accounts;
  v_new uuid;
  v_moved integer := 0;
  v_kept integer := 0;
begin
  perform private.require_uid();
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_tanda_share', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'name', v_name,
    'organizer_counterparty_id', p_organizer_counterparty_id, 'organizer_name', p_organizer_name,
    'turn_amount', p_turn_amount, 'frequency', p_frequency, 'first_round_on', p_first_round_on,
    'turns_count', p_turns_count, 'my_rounds', to_jsonb(p_my_rounds), 'source_item_id', p_source_item_id,
    'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  -- Cada quien registra su propia participación.
  select * into v_owner from public.economic_owners o where o.id = p_owner_id and o.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if v_owner.kind <> 'member' or v_owner.member_id is distinct from v_me.id then perform private.fail('forbidden'); end if;

  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_turn_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_frequency is null or p_frequency not in ('weekly', 'biweekly', 'semimonthly', 'monthly') then
    perform private.fail('invalid_input', 'frequency');
  end if;
  if p_turns_count is null or p_turns_count not between 2 and 60 then perform private.fail('invalid_input', 'turns'); end if;
  if p_first_round_on is null or p_first_round_on < date '2000-01-01' or p_first_round_on > private.today_mx() + 366 then
    perform private.fail('invalid_input', 'first_round_on');
  end if;
  select min(r.due_on), max(r.due_on) into v_first, v_last
  from private.tanda_rounds(p_frequency, p_first_round_on, p_turns_count) r;
  if v_first is distinct from p_first_round_on
     or (select count(*) from private.tanda_rounds(p_frequency, p_first_round_on, p_turns_count)) <> p_turns_count then
    perform private.fail('invalid_input', 'first_round_on');
  end if;
  if p_my_rounds is null or cardinality(p_my_rounds) not between 1 and p_turns_count - 1
     or exists (select 1 from unnest(p_my_rounds) r where r is null or r < 1 or r > p_turns_count)
     or (select count(distinct r) from unnest(p_my_rounds) r) <> cardinality(p_my_rounds) then
    perform private.fail('invalid_input', 'my_rounds');
  end if;
  select array_agg(r::smallint order by r) into v_rounds from unnest(p_my_rounds) r;

  -- Quien organiza
  if p_organizer_counterparty_id is not null then
    select * into v_cp from public.counterparties c
    where c.id = p_organizer_counterparty_id and c.household_id = p_household_id;
    if not found then perform private.fail('not_found'); end if;
  else
    v_cp_name := btrim(coalesce(p_organizer_name, ''));
    if char_length(v_cp_name) not between 1 and 80 then perform private.fail('invalid_input', 'organizer'); end if;
    select * into v_cp from public.counterparties c
    where c.household_id = p_household_id and c.archived_at is null and lower(btrim(c.name)) = lower(v_cp_name);
    if not found then
      insert into public.counterparties (household_id, name, kind)
      values (p_household_id, v_cp_name, 'person')
      returning * into v_cp;
    end if;
  end if;
  if v_cp.archived_at is not null then perform private.fail('invalid_input', 'organizer'); end if;

  -- Pago programado con que se llevaba (D47)
  if p_source_item_id is not null then
    select * into v_item from public.scheduled_items i
    where i.id = p_source_item_id and i.household_id = p_household_id and i.archived_at is null
    for update;
    if not found then perform private.fail('not_found'); end if;
    if v_item.owner_id <> p_owner_id or v_item.purpose <> 'expense' then
      perform private.fail('invalid_input', 'source_item');
    end if;
  end if;

  -- Tu saldo con la tanda
  v_acc_name := left('Tanda ' || v_name, 60);
  if exists (select 1 from public.accounts y where y.household_id = p_household_id and y.owner_id = p_owner_id
             and y.archived_at is null and lower(btrim(y.name)) = lower(v_acc_name)) then
    v_acc_name := left('Tanda ' || v_name, 52) || ' (' || left(v_share::text, 4) || ')';
  end if;
  insert into public.accounts (household_id, name, kind, owner_id, counterparty_id, created_by)
  values (p_household_id, v_acc_name, 'external_balance', p_owner_id, v_cp.id, v_me.id)
  returning id into v_acc;

  insert into public.tanda_shares (id, household_id, owner_id, organizer_counterparty_id, balance_account_id, name,
                                   turn_amount, frequency, first_round_on, turns_count, my_rounds, source_item_id,
                                   notes, created_by)
  values (v_share, p_household_id, p_owner_id, v_cp.id, v_acc, v_name, p_turn_amount, p_frequency, p_first_round_on,
          p_turns_count, v_rounds, p_source_item_id, v_notes, v_me.id);

  if p_source_item_id is not null then
    for x in
      select t.* from public.transactions t
      join public.scheduled_occurrences o on o.id = t.scheduled_occurrence_id
      where o.scheduled_item_id = v_item.id and t.status = 'posted' and t.type = 'expense'
      order by t.operation_date, t.created_at
    loop
      select * into a from public.accounts y where y.id = x.account_id;
      -- Lo conciliado no se toca; tampoco lo pagado con tarjeta u otra cuenta ajena.
      if a.owner_id <> p_owner_id or a.kind not in ('cash', 'checking', 'savings')
         or private.is_reconciled(x.account_id, x.operation_date) then
        v_kept := v_kept + 1;
        continue;
      end if;
      perform private.apply_void(v_me, x.id, x.version, left('Pasó a la tanda ' || v_name, 200));
      insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                       description, notes, replaces_transaction_id, recorded_by, updated_by,
                                       request_id, tanda_share_id)
      values (p_household_id, 'tanda_share_contribution', x.operation_date, x.amount, x.account_id, v_acc,
              left('Aportación a la tanda ' || v_name, 120), x.notes, x.id, v_me.id, v_me.id,
              gen_random_uuid(), v_share)
      returning id into v_new;
      perform private.write_entries(v_new);
      v_moved := v_moved + 1;
    end loop;
    update public.scheduled_items set archived_at = now(), version = version + 1 where id = v_item.id;
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_share, 'version', 1, 'balance_account_id', v_acc, 'organizer_counterparty_id', v_cp.id,
    'last_round_on', v_last, 'pot', (p_turn_amount * p_turns_count)::numeric(14, 2),
    'reclassified', v_moved, 'kept', v_kept));
end;
$$;

-- Tu aportación: sale de tu cuenta; la tanda te lo debe.
create function public.record_tanda_share_contribution(
  p_request_id uuid,
  p_share_id uuid,
  p_operation_date date,
  p_amount numeric,
  p_account_id uuid,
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
  s public.tanda_shares;
  v_acc public.accounts;
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_tx uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tanda_shares x where x.id = p_share_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'record_tanda_share_contribution', jsonb_build_object(
    'share_id', p_share_id, 'operation_date', p_operation_date, 'amount', p_amount,
    'account_id', p_account_id, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  s := private.lock_tanda_share(v_me, p_share_id);
  if char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_operation_date is null or p_operation_date < date '2000-01-01' or p_operation_date > private.today_mx() then
    perform private.fail('invalid_input', 'operation_date');
  end if;
  select * into v_acc from public.accounts a where a.id = p_account_id and a.household_id = v_household;
  if not found then perform private.fail('not_found'); end if;
  if v_acc.owner_id <> s.owner_id or v_acc.kind not in ('cash', 'checking', 'savings') then
    perform private.fail('invalid_account', 'tanda');
  end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;

  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   description, notes, recorded_by, updated_by, request_id, tanda_share_id)
  values (v_household, 'tanda_share_contribution', p_operation_date, p_amount, v_acc.id, s.balance_account_id,
          left('Aportación a la tanda ' || s.name, 120), v_notes, v_me.id, v_me.id, p_request_id, s.id)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tx, 'version', 1, 'share_id', s.id, 'balance', private.balance_of(s.balance_account_id)));
end;
$$;

-- Tu turno recibido (con lo real): entra a tu cuenta; no es ingreso. Lo
-- recibido no pasa de la bolsa de tus turnos.
create function public.record_tanda_share_payout(
  p_request_id uuid,
  p_share_id uuid,
  p_operation_date date,
  p_amount numeric,
  p_account_id uuid,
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
  s public.tanda_shares;
  v_acc public.accounts;
  v_left numeric;
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_tx uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tanda_shares x where x.id = p_share_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'record_tanda_share_payout', jsonb_build_object(
    'share_id', p_share_id, 'operation_date', p_operation_date, 'amount', p_amount,
    'account_id', p_account_id, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  s := private.lock_tanda_share(v_me, p_share_id);
  if char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_operation_date is null or p_operation_date < date '2000-01-01' or p_operation_date > private.today_mx() then
    perform private.fail('invalid_input', 'operation_date');
  end if;
  v_left := s.turn_amount * s.turns_count * cardinality(s.my_rounds) - private.tanda_share_settled(s.id);
  if v_left <= 0 then perform private.fail('tanda_turn_delivered'); end if;
  if p_amount > v_left then perform private.fail('tanda_over_pot'); end if;
  select * into v_acc from public.accounts a where a.id = p_account_id and a.household_id = v_household;
  if not found then perform private.fail('not_found'); end if;
  if v_acc.owner_id <> s.owner_id or v_acc.kind not in ('cash', 'checking', 'savings') then
    perform private.fail('invalid_account', 'tanda');
  end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;

  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   description, notes, recorded_by, updated_by, request_id, tanda_share_id)
  values (v_household, 'tanda_share_payout', p_operation_date, p_amount, s.balance_account_id, v_acc.id,
          left('Tu turno de la tanda ' || s.name, 120), v_notes, v_me.id, v_me.id, p_request_id, s.id)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tx, 'version', 1, 'share_id', s.id, 'balance', private.balance_of(s.balance_account_id)));
end;
$$;

-- Dar por perdido lo que no te entregaron (D46): solo de turnos cuya fecha
-- ya llegó y hasta lo que la tanda te debe. Es gasto ("Intereses y
-- comisiones").
create function public.write_off_tanda_share(
  p_request_id uuid,
  p_share_id uuid,
  p_operation_date date,
  p_amount numeric,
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
  s public.tanda_shares;
  v_limit numeric;
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_tx uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tanda_shares x where x.id = p_share_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'write_off_tanda_share', jsonb_build_object(
    'share_id', p_share_id, 'operation_date', p_operation_date, 'amount', p_amount, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  s := private.lock_tanda_share(v_me, p_share_id);
  if char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_operation_date is null or p_operation_date < date '2000-01-01' or p_operation_date > private.today_mx() then
    perform private.fail('invalid_input', 'operation_date');
  end if;
  select least(private.balance_of(s.balance_account_id),
               coalesce(sum(c.turn_pending) filter (where c.is_my_turn and c.due_on <= private.today_mx()), 0))
    into v_limit
  from private.tanda_share_schedule(s.id) c;
  if p_amount > v_limit then perform private.fail('tanda_write_off_limit'); end if;

  insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                   description, notes, recorded_by, updated_by, request_id, tanda_share_id)
  values (v_household, 'tanda_share_loss', p_operation_date, p_amount, s.balance_account_id,
          private.system_category(v_household, 'interest_fees'),
          left('Lo que no te entregó la tanda ' || s.name, 120), v_notes, v_me.id, v_me.id, p_request_id, s.id)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tx, 'version', 1, 'share_id', s.id, 'balance', private.balance_of(s.balance_account_id)));
end;
$$;

-- Cerrar tu participación: solo si aportaste todo, recibiste (o diste por
-- perdido) todo y el saldo con la tanda está en cero.
create function public.close_tanda_share(p_request_id uuid, p_share_id uuid, p_expected_version integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  s public.tanda_shares;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tanda_shares x where x.id = p_share_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'close_tanda_share', jsonb_build_object(
    'share_id', p_share_id, 'expected_version', p_expected_version), v_household);
  if v_replay is not null then return v_replay; end if;

  s := private.lock_tanda_share(v_me, p_share_id);
  if p_expected_version is null or s.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', s.version)::text);
  end if;
  if jsonb_array_length(private.tanda_share_close_issues(s.id)) > 0 then
    perform private.fail('tanda_not_settled');
  end if;
  update public.tanda_shares set status = 'closed', version = version + 1 where id = s.id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', s.id, 'version', s.version + 1, 'status', 'closed'));
end;
$$;

-- Resumen de una participación (lista y detalle).
create function private.tanda_share_summary(p_share public.tanda_shares, p_me uuid, p_today date)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_share.id, 'version', p_share.version, 'name', p_share.name, 'status', p_share.status,
    'owner_id', p_share.owner_id,
    'is_mine', exists (select 1 from public.economic_owners o where o.id = p_share.owner_id and o.member_id = p_me),
    'organizer', (select c.name from public.counterparties c where c.id = p_share.organizer_counterparty_id),
    'turn_amount', p_share.turn_amount, 'frequency', p_share.frequency, 'first_round_on', p_share.first_round_on,
    'turns_count', p_share.turns_count, 'my_rounds', to_jsonb(p_share.my_rounds),
    'pot', (p_share.turn_amount * p_share.turns_count)::numeric(14, 2),
    'per_round', (p_share.turn_amount * cardinality(p_share.my_rounds))::numeric(14, 2),
    'balance_account_id', p_share.balance_account_id,
    'balance', private.balance_of(p_share.balance_account_id),
    'contributed', private.tanda_share_paid(p_share.id),
    'received', (select coalesce(sum(x.amount), 0)::numeric(14, 2) from public.transactions x
                 where x.tanda_share_id = p_share.id and x.status = 'posted' and x.type = 'tanda_share_payout'),
    'written_off', (select coalesce(sum(x.amount), 0)::numeric(14, 2) from public.transactions x
                    where x.tanda_share_id = p_share.id and x.status = 'posted' and x.type = 'tanda_share_loss'),
    'overdue', (select coalesce(sum(c.pending), 0)::numeric(14, 2) from private.tanda_share_schedule(p_share.id) c
                where c.due_on < p_today),
    'next_contribution', (select jsonb_build_object('round_no', c.round_no, 'due_on', c.due_on, 'pending', c.pending)
                          from private.tanda_share_schedule(p_share.id) c where c.pending > 0
                          order by c.round_no limit 1),
    'next_turn', (select jsonb_build_object('round_no', c.round_no, 'due_on', c.due_on, 'pending', c.turn_pending)
                  from private.tanda_share_schedule(p_share.id) c where c.is_my_turn and c.turn_pending > 0
                  order by c.round_no limit 1),
    'turns_left', (select coalesce(sum(c.turn_pending) filter (where c.is_my_turn), 0)::numeric(14, 2)
                   from private.tanda_share_schedule(p_share.id) c),
    'write_off_limit', greatest(least(private.balance_of(p_share.balance_account_id),
                         (select coalesce(sum(c.turn_pending) filter (where c.is_my_turn and c.due_on <= p_today), 0)
                          from private.tanda_share_schedule(p_share.id) c)), 0)::numeric(14, 2));
$$;

create function public.tanda_shares_overview(p_household_id uuid)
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
    'shares', coalesce((select jsonb_agg(private.tanda_share_summary(s, v_me.id, v_today) order by s.status, s.created_at desc)
                        from public.tanda_shares s where s.household_id = p_household_id), '[]'::jsonb));
end;
$$;

create function public.tanda_share_detail(p_share_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  s public.tanda_shares;
  v_today date := private.today_mx();
  v_issues jsonb;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tanda_shares x where x.id = p_share_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  select * into s from public.tanda_shares x where x.id = p_share_id;
  v_issues := private.tanda_share_close_issues(s.id);

  return private.tanda_share_summary(s, v_me.id, v_today) || jsonb_build_object(
    'as_of', v_today,
    'notes', s.notes,
    'rounds', coalesce((select jsonb_agg(jsonb_build_object(
                 'round_no', c.round_no, 'due_on', c.due_on, 'expected', c.expected, 'applied', c.applied,
                 'pending', c.pending, 'is_overdue', c.pending > 0 and c.due_on < v_today,
                 'is_my_turn', c.is_my_turn, 'turn_expected', c.turn_expected, 'turn_settled', c.turn_settled,
                 'turn_pending', c.turn_pending) order by c.round_no)
               from private.tanda_share_schedule(s.id) c), '[]'::jsonb),
    'movements', coalesce((select jsonb_agg(jsonb_build_object(
                    'id', x.id, 'type', x.type, 'operation_date', x.operation_date, 'amount', x.amount,
                    'status', x.status, 'version', x.version, 'description', x.description,
                    'account_id', case x.type when 'tanda_share_contribution' then x.account_id
                                              when 'tanda_share_payout' then x.to_account_id end,
                    'replaces_transaction_id', x.replaces_transaction_id,
                    'can_void', x.status = 'posted' and s.status = 'active'
                                and exists (select 1 from public.economic_owners o where o.id = s.owner_id and o.member_id = v_me.id))
                    order by x.operation_date desc, x.created_at desc)
                  from public.transactions x where x.tanda_share_id = s.id), '[]'::jsonb),
    'close_issues', v_issues,
    'can_close', s.status = 'active' and jsonb_array_length(v_issues) = 0
                 and exists (select 1 from public.economic_owners o where o.id = s.owner_id and o.member_id = v_me.id));
end;
$$;

-- ---------------------------------------------------------------------
-- 8. Seguridad: permisos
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
  public.tanda_detail(uuid),
  -- Fase 4B
  public.cover_tanda_shortfall(uuid, uuid, uuid, date, numeric, uuid, text),
  public.close_tanda(uuid, uuid, integer),
  -- Fase 4C
  public.create_tanda_share(uuid, uuid, uuid, text, uuid, text, numeric, text, date, integer, integer[], uuid, text),
  public.record_tanda_share_contribution(uuid, uuid, date, numeric, uuid, text),
  public.record_tanda_share_payout(uuid, uuid, date, numeric, uuid, text),
  public.write_off_tanda_share(uuid, uuid, date, numeric, text),
  public.close_tanda_share(uuid, uuid, integer),
  public.tanda_shares_overview(uuid),
  public.tanda_share_detail(uuid)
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

