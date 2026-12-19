-- =====================================================================
-- FINANCIA · Fase 4 · Entrega 4B
-- Calendario, faltantes y cierre de las tandas (PLAN_FASE_4 §4B, E.10,
-- D23, D42, D43, D45).
--
-- Reglas:
--   * Calendario calculado: en cada ronda cada participante aporta
--     turn_amount × sus turnos. Lo que ha aportado se aplica a las rondas
--     en orden (como los acuerdos de la 3B).
--   * Faltante (D42): lo que un participante no ha aportado de una ronda
--     cuya fecha ya pasó. Se ve en la tanda; nunca se compensa solo.
--   * Cubrir faltante (E.10, D45): acción explícita de quien administra.
--     Sale de su cuenta, la tanda registra la aportación del participante
--     y ese participante le queda debiendo a quien administra: de fuera,
--     en un saldo con esa persona; la otra persona del espacio, como saldo
--     entre ustedes. Movimiento 'tanda_cover'.
--   * Entrega con lo real (D42): una ronda puede entregarse en partes;
--     el total entregado de una ronda nunca pasa de la bolsa.
--   * Planeación (D23): las aportaciones de ustedes son compromiso en su
--     disponible. Lo que deben aportar otros ("por cobrar de la tanda") y
--     el turno por recibir solo se informan: no cuentan como disponible.
--   * Cierre: solo cuando todas las rondas se entregaron completas, la
--     caja está en cero y nadie le debe ni se le debe a la tanda. Si no,
--     la app dice qué falta. Una tanda cerrada ya no se mueve.
--   * Sin comisión para quien administra (D43).
--   * La exportación personal incluye las tandas donde la persona
--     administra o participa.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------

alter table public.transactions drop constraint transactions_type_check;
alter table public.transactions
  add constraint transactions_type_check check (type in (
    'income', 'expense', 'transfer', 'owner_contribution', 'owner_withdrawal',
    'member_support', 'card_payment', 'card_charge', 'loan_given', 'loan_received',
    'loan_payment', 'settlement', 'paid_on_behalf', 'tanda_contribution',
    'tanda_payout', 'custody_receipt', 'opening_balance', 'adjustment',
    'refund', 'forgiveness', 'tanda_cover'));

alter table public.transactions drop constraint transactions_tanda_check;
alter table public.transactions
  add constraint transactions_tanda_check check (
    (type in ('custody_receipt', 'tanda_contribution', 'tanda_payout', 'tanda_cover')) = (tanda_id is not null)
    and (tanda_id is null) = (tanda_member_id is null)
    and (type = 'tanda_payout') = (tanda_turn_id is not null));

-- Una ronda puede entregarse en partes (D42): el tope es la bolsa.
drop index public.transactions_tanda_payout_uidx;
create index transactions_tanda_turn_idx on public.transactions (tanda_turn_id) where tanda_turn_id is not null;

-- Saldo de quien administra con un participante de fuera cuyos faltantes
-- cubrió ("Pedro te debe").
alter table public.tanda_members add column cover_account_id uuid;
alter table public.tanda_members
  add constraint tanda_members_cover_fk foreign key (household_id, cover_account_id)
    references public.accounts (household_id, id),
  add constraint tanda_members_cover_check check (cover_account_id is null or counterparty_id is not null);
comment on column public.tanda_members.cover_account_id is
  'Participante de fuera: saldo de quien administra con esa persona por los faltantes que le cubrió (E.10).';

-- ---------------------------------------------------------------------
-- 2. Calendario
-- ---------------------------------------------------------------------

-- Bolsa de cada ronda.
create function private.tanda_pot(p_turn_amount numeric, p_turns_count integer)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select (p_turn_amount * p_turns_count)::numeric(14, 2);
$$;

-- Lo entregado de un turno (puede ser en partes).
create function private.tanda_delivered(p_turn_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(x.amount), 0)::numeric(14, 2)
  from public.transactions x
  where x.tanda_turn_id = p_turn_id and x.status = 'posted';
$$;

-- Lo aportado por un participante (por sí mismo o cubierto).
create function private.tanda_paid(p_tanda_member_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(x.amount), 0)::numeric(14, 2)
  from public.transactions x
  where x.tanda_member_id = p_tanda_member_id and x.status = 'posted'
    and x.type in ('custody_receipt', 'tanda_contribution', 'tanda_cover');
$$;

-- Calendario de aportaciones: por ronda y participante, lo esperado, lo
-- aplicado (lo aportado se aplica a las rondas en orden) y lo pendiente.
create function private.tanda_schedule(p_tanda_id uuid)
returns table (
  round_no        integer,
  due_on          date,
  tanda_member_id uuid,
  owner_id        uuid,
  expected        numeric,
  applied         numeric,
  pending         numeric
)
language sql
stable
security definer
set search_path = ''
as $$
  with t as (
    select * from public.tandas x where x.id = p_tanda_id
  ),
  mem as (
    select m.id, m.owner_id,
           (select count(*) from public.tanda_turns u where u.tanda_member_id = m.id) as turns,
           private.tanda_paid(m.id) as paid
    from public.tanda_members m
    where m.tanda_id = p_tanda_id
  ),
  grid as (
    select r.round_no, r.due_on, mem.id, mem.owner_id, (t.turn_amount * mem.turns)::numeric(14, 2) as expected, mem.paid
    from t
    cross join lateral private.tanda_rounds(t.frequency, t.first_round_on, t.turns_count) r
    cross join mem
  )
  select g.round_no, g.due_on, g.id, g.owner_id, g.expected,
         least(greatest(g.paid - (g.round_no - 1) * g.expected, 0), g.expected)::numeric(14, 2),
         (g.expected - least(greatest(g.paid - (g.round_no - 1) * g.expected, 0), g.expected))::numeric(14, 2)
  from grid g;
$$;

-- Lo que falta para poder cerrar la tanda (vacío = se puede cerrar).
create function private.tanda_close_issues(p_tanda_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with t as (select * from public.tandas x where x.id = p_tanda_id)
  select coalesce(jsonb_agg(i.j order by i.ord, i.n), '[]'::jsonb)
  from (
    select 1 as ord, u.round_no as n,
           jsonb_build_object('code', 'round', 'round_no', u.round_no,
                              'missing', (private.tanda_pot(t.turn_amount, t.turns_count) - private.tanda_delivered(u.id))::numeric(14, 2)) as j
    from t join public.tanda_turns u on u.tanda_id = t.id
    where private.tanda_delivered(u.id) < private.tanda_pot(t.turn_amount, t.turns_count)
    union all
    select 2, 0, jsonb_build_object('code', 'custody', 'amount', private.balance_of(t.custody_account_id))
    from t where private.balance_of(t.custody_account_id) <> 0
    union all
    select 3, (select min(u.round_no) from public.tanda_turns u where u.tanda_member_id = m.id),
           jsonb_build_object('code', 'member', 'tanda_member_id', m.id, 'name', private.tanda_member_name(m),
                              'tanda_owes', (-private.balance_of(m.balance_account_id))::numeric(14, 2))
    from t join public.tanda_members m on m.tanda_id = t.id
    where private.balance_of(m.balance_account_id) <> 0
  ) i;
$$;

-- ---------------------------------------------------------------------
-- 3. Reglas en movimientos
-- ---------------------------------------------------------------------

-- Igual que en 4A más 'tanda_cover': a = cuenta de dinero de quien
-- administra, b = caja; el participante no es quien administra.
create or replace function private.check_tanda_link()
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
  v_a_member uuid;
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
  elsif new.type = 'tanda_cover' then
    select o.member_id into v_a_member from public.economic_owners o where o.id = a.owner_id;
    if b.id is distinct from t.custody_account_id or a.kind not in ('cash', 'checking', 'savings')
       or v_a_member is distinct from t.admin_member_id or m.owner_id is not distinct from a.owner_id
       or (m.counterparty_id is not null and m.cover_account_id is null) then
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

-- Igual que en 4A, y una tanda cerrada ya no se mueve.
create or replace function private.check_tanda_after()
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
  if t.status <> 'active' then perform private.fail('tanda_state'); end if;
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

-- Revisión de tandas. INV-4a..f como en 4A, más:
--   4g una ronda con más entregado que la bolsa
--   4h tanda cerrada que no quedó en cero
--   4i saldo por faltantes cubiertos que no es de quien administra con esa persona
create or replace function private.check_tanda_invariants(p_household_id uuid)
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
         or (m.owner_id is not null and (a.kind <> 'owner_balance' or a.counterpart_owner_id <> m.owner_id)))
  union all
  select 'INV-4g', u.id::text from public.tanda_turns u
  join public.tandas t on t.id = u.tanda_id
  where u.household_id = p_household_id and private.tanda_delivered(u.id) > private.tanda_pot(t.turn_amount, t.turns_count)
  union all
  select 'INV-4h', t.id::text from public.tandas t
  join public.economic_owners f on f.id = t.fund_owner_id
  where t.household_id = p_household_id
    and ((t.status = 'closed') <> (f.status = 'closed')
         or (t.status = 'closed' and jsonb_array_length(private.tanda_close_issues(t.id)) > 0))
  union all
  select 'INV-4i', m.id::text from public.tanda_members m
  join public.tandas t on t.id = m.tanda_id
  join public.accounts a on a.id = m.cover_account_id
  join public.economic_owners o on o.id = a.owner_id
  where m.household_id = p_household_id
    and (a.kind <> 'external_balance' or a.counterparty_id <> m.counterparty_id or o.member_id is distinct from t.admin_member_id);
$$;

-- ---------------------------------------------------------------------
-- 4. Libro: faltante cubierto (E.10)
-- ---------------------------------------------------------------------

-- Igual que en 4A, más:
--   tanda_cover a = cuenta de quien administra, b = caja.
--     De fuera (E.10): cuenta − / saldo de quien administra con esa
--     persona + / caja + / saldo de la tanda con esa persona −.
--     La otra persona del espacio (D45): cuenta − / saldo de quien
--     administra con ella + / su saldo con quien administra − / su saldo
--     con la tanda + / saldo de la tanda con ella − / caja +.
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
-- 5. Planeación: aportaciones, por cobrar y turnos (D23)
-- ---------------------------------------------------------------------

-- Lo pendiente de las tandas activas para Planeación y el disponible:
--   'tanda_contribution' aportación de una de ustedes (compromiso)
--   'tanda_collect'      lo que deben aportar otros, para quien administra
--                        (informativo)
--   'tanda_turn'         el turno que le toca recibir a una de ustedes
--                        (informativo)
create function private.tanda_occurrences(p_household_id uuid, p_until date)
returns table (
  tanda_id        uuid,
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
  with tt as (
    select t.*, (select o.id from public.economic_owners o where o.member_id = t.admin_member_id) as admin_owner_id
    from public.tandas t
    where t.household_id = p_household_id and t.status = 'active'
  ),
  s as (
    select tt.id as tanda_id, tt.name, tt.admin_owner_id, x.*
    from tt cross join lateral private.tanda_schedule(tt.id) x
    where x.due_on <= p_until
  ),
  rows_ as (
    select s.tanda_id, s.due_on, 'outflow' as direction, 'tanda_contribution' as purpose,
           left('Tanda ' || s.name || ' · ronda ' || s.round_no, 120) as title, s.owner_id,
           s.expected, s.applied, s.pending
    from s where s.owner_id is not null
    union all
    select s.tanda_id, s.due_on, 'inflow', 'tanda_collect',
           left('Por cobrar · tanda ' || s.name || ' · ronda ' || s.round_no, 120), s.admin_owner_id,
           sum(s.expected), sum(s.applied), sum(s.pending)
    from s where s.owner_id is distinct from s.admin_owner_id
    group by s.tanda_id, s.name, s.round_no, s.due_on, s.admin_owner_id
    union all
    select tt.id, r.due_on, 'inflow', 'tanda_turn',
           left('Turno de la tanda ' || tt.name || ' · ronda ' || r.round_no, 120), m.owner_id,
           private.tanda_pot(tt.turn_amount, tt.turns_count),
           least(private.tanda_delivered(u.id), private.tanda_pot(tt.turn_amount, tt.turns_count)),
           greatest(private.tanda_pot(tt.turn_amount, tt.turns_count) - private.tanda_delivered(u.id), 0)
    from tt
    cross join lateral private.tanda_rounds(tt.frequency, tt.first_round_on, tt.turns_count) r
    join public.tanda_turns u on u.tanda_id = tt.id and u.round_no = r.round_no
    join public.tanda_members m on m.id = u.tanda_member_id
    where m.owner_id is not null and r.due_on <= p_until
  )
  select r.tanda_id, r.due_on, r.direction, r.purpose, r.title, r.owner_id,
         r.expected::numeric(14, 2), r.applied::numeric(14, 2), r.pending::numeric(14, 2),
         case when r.pending <= 0 then 'confirmed' when r.applied > 0 then 'partial' else 'pending' end
  from rows_ r;
$$;

-- Igual que en 3B más las aportaciones pendientes de tandas de las
-- personas de la vista (compromiso, D23). Lo por cobrar y los turnos no
-- entran: no son disponible.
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
    and y.status in ('pending', 'partial');
$$;

-- Igual que en 3B más las fechas de las tandas (aportación, por cobrar y
-- turno).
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
  ) z
  order by z.due_date, z.direction desc, z.title;
end;
$$;

-- ---------------------------------------------------------------------
-- 6. Exportación personal con las tandas (sección L)
-- ---------------------------------------------------------------------

alter function private.build_personal_export(uuid) rename to build_personal_export_3b;

create function private.tandas_export(p_member_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', t.id,
    'name', t.name,
    'status', t.status,
    'administers', t.admin_member_id = p_member_id,
    'turn_amount', t.turn_amount,
    'frequency', t.frequency,
    'first_round_on', t.first_round_on,
    'turns_count', t.turns_count,
    'pot', private.tanda_pot(t.turn_amount, t.turns_count),
    'created_at', t.created_at,
    'participants', (select coalesce(jsonb_agg(jsonb_build_object(
                       'name', private.tanda_member_name(m),
                       'turns', (select count(*) from public.tanda_turns u where u.tanda_member_id = m.id),
                       'contributed', private.tanda_paid(m.id),
                       'tanda_owes', (-private.balance_of(m.balance_account_id))::numeric(14, 2))
                       order by (select min(u.round_no) from public.tanda_turns u where u.tanda_member_id = m.id)), '[]'::jsonb)
                     from public.tanda_members m where m.tanda_id = t.id),
    'rounds', (select coalesce(jsonb_agg(jsonb_build_object(
                 'round_no', r.round_no, 'due_on', r.due_on,
                 'recipient', private.tanda_member_name(m), 'delivered', private.tanda_delivered(u.id))
                 order by r.round_no), '[]'::jsonb)
               from private.tanda_rounds(t.frequency, t.first_round_on, t.turns_count) r
               join public.tanda_turns u on u.tanda_id = t.id and u.round_no = r.round_no
               join public.tanda_members m on m.id = u.tanda_member_id),
    'movements', (select coalesce(jsonb_agg(jsonb_build_object(
                    'transaction_id', x.id, 'type', x.type, 'operation_date', x.operation_date,
                    'amount', x.amount, 'status', x.status, 'participant', private.tanda_member_name(m),
                    'round_no', (select u.round_no from public.tanda_turns u where u.id = x.tanda_turn_id))
                    order by x.operation_date, x.created_at), '[]'::jsonb)
                  from public.transactions x
                  join public.tanda_members m on m.id = x.tanda_member_id
                  where x.tanda_id = t.id)
  ) order by t.created_at), '[]'::jsonb)
  from public.tandas t
  where t.admin_member_id = p_member_id
     or exists (select 1 from public.tanda_members m
                join public.economic_owners o on o.id = m.owner_id
                where m.tanda_id = t.id and o.member_id = p_member_id);
$$;

create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language sql
stable
security definer
set search_path = ''
as $$
  select x.data || jsonb_build_object('tandas', private.tandas_export(p_member_id)), x.paths
  from private.build_personal_export_3b(p_member_id) x;
$$;

-- ---------------------------------------------------------------------
-- 7. RPC
-- ---------------------------------------------------------------------

-- Entrega del turno de una ronda con lo que realmente se entrega (D42).
-- Igual que en 4A, pero una ronda puede entregarse en partes: el total
-- entregado no pasa de la bolsa.
create or replace function public.record_tanda_payout(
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
  v_delivered numeric;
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
  v_delivered := private.tanda_delivered(u.id);
  if v_delivered >= private.tanda_pot(t.turn_amount, t.turns_count) then
    perform private.fail('tanda_turn_delivered');
  end if;
  select * into m from public.tanda_members x where x.id = u.tanda_member_id;
  if char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if v_delivered + p_amount > private.tanda_pot(t.turn_amount, t.turns_count) then perform private.fail('tanda_over_pot'); end if;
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
    'delivered', private.tanda_delivered(u.id),
    'custody', private.balance_of(t.custody_account_id)));
end;
$$;

-- Cubrir el faltante de un participante (E.10, D45). Solo quien
-- administra, con dinero de una de sus cuentas y hasta lo que ese
-- participante debe de rondas cuya fecha ya llegó. El participante le
-- queda debiendo a quien administra.
create function public.cover_tanda_shortfall(
  p_request_id uuid,
  p_tanda_id uuid,
  p_tanda_member_id uuid,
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
  t public.tandas;
  m public.tanda_members;
  v_my_owner uuid;
  v_acc public.accounts;
  v_cp public.counterparties;
  v_who text;
  v_due numeric;
  v_name text;
  v_cover uuid;
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_tx uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tandas x where x.id = p_tanda_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'cover_tanda_shortfall', jsonb_build_object(
    'tanda_id', p_tanda_id, 'tanda_member_id', p_tanda_member_id, 'operation_date', p_operation_date,
    'amount', p_amount, 'account_id', p_account_id, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  t := private.lock_tanda(v_me, p_tanda_id, true);
  select * into m from public.tanda_members x where x.id = p_tanda_member_id and x.tanda_id = t.id for update;
  if not found then perform private.fail('not_found'); end if;
  select o.id into v_my_owner from public.economic_owners o where o.member_id = v_me.id;
  -- Lo propio no se "cubre": se registra como aportación.
  if m.owner_id is not distinct from v_my_owner then perform private.fail('invalid_input', 'member'); end if;
  if char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'notes'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_operation_date is null or p_operation_date < date '2000-01-01' or p_operation_date > private.today_mx() then
    perform private.fail('invalid_input', 'operation_date');
  end if;

  -- Solo lo que falta de rondas cuya fecha ya llegó.
  select coalesce(sum(s.pending), 0) into v_due
  from private.tanda_schedule(t.id) s
  where s.tanda_member_id = m.id and s.due_on <= private.today_mx();
  if p_amount > v_due then perform private.fail('tanda_no_shortfall'); end if;

  select * into v_acc from public.accounts a where a.id = p_account_id and a.household_id = v_household;
  if not found then perform private.fail('not_found'); end if;
  if v_acc.owner_id <> v_my_owner or v_acc.kind not in ('cash', 'checking', 'savings') then
    perform private.fail('invalid_account', 'tanda');
  end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;

  if m.counterparty_id is not null then
    select * into v_cp from public.counterparties c where c.id = m.counterparty_id;
    v_who := v_cp.name;
    v_cover := m.cover_account_id;
    if v_cover is null then
      -- "Pedro te debe": saldo de quien administra con esa persona.
      v_name := left(v_cp.name || ' · tanda ' || t.name, 60);
      if exists (select 1 from public.accounts a
                 where a.household_id = v_household and a.owner_id = v_my_owner and a.archived_at is null
                   and lower(btrim(a.name)) = lower(v_name)) then
        v_name := left(v_cp.name || ' · tanda ' || t.name, 55) || ' (' || left(m.id::text, 3) || ')';
      end if;
      insert into public.accounts (household_id, name, kind, owner_id, counterparty_id, created_by)
      values (v_household, v_name, 'external_balance', v_my_owner, v_cp.id, v_me.id)
      returning id into v_cover;
      update public.tanda_members set cover_account_id = v_cover where id = m.id;
    end if;
  else
    select o.display_name into v_who from public.economic_owners o where o.id = m.owner_id;
  end if;

  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   description, notes, recorded_by, updated_by, request_id,
                                   tanda_id, tanda_member_id)
  values (v_household, 'tanda_cover', p_operation_date, p_amount, v_acc.id, t.custody_account_id,
          left('Faltante de ' || v_who || ' en ' || t.name || ' (lo pusiste tú)', 120), v_notes, v_me.id, v_me.id,
          p_request_id, t.id, m.id)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tx, 'version', 1, 'tanda_id', t.id,
    'custody', private.balance_of(t.custody_account_id),
    'cover_account_id', v_cover,
    'owes_you', case when v_cover is not null then private.balance_of(v_cover) end));
end;
$$;

-- Cierre: solo quien administra y solo si todo cuadra. Si no, la app
-- muestra lo que falta (tanda_detail.close_issues).
create function public.close_tanda(p_request_id uuid, p_tanda_id uuid, p_expected_version integer)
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
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tandas x where x.id = p_tanda_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'close_tanda', jsonb_build_object(
    'tanda_id', p_tanda_id, 'expected_version', p_expected_version), v_household);
  if v_replay is not null then return v_replay; end if;

  t := private.lock_tanda(v_me, p_tanda_id, true);
  if p_expected_version is null or t.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', t.version)::text);
  end if;
  if jsonb_array_length(private.tanda_close_issues(t.id)) > 0 then
    perform private.fail('tanda_not_settled');
  end if;

  update public.tandas set status = 'closed', version = version + 1 where id = t.id;
  update public.economic_owners set status = 'closed' where id = t.fund_owner_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', t.id, 'version', t.version + 1, 'status', 'closed'));
end;
$$;

-- Lista de tandas. Igual que en 4A más el faltante de cada tanda y si
-- ya se puede cerrar.
create or replace function public.tandas_overview(p_household_id uuid)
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
               'turns_count', t.turns_count, 'pot', private.tanda_pot(t.turn_amount, t.turns_count),
               'custody', private.balance_of(t.custody_account_id),
               'held_in_account_id', c.held_in_account_id,
               'delivered_count', (select count(*) from public.tanda_turns u
                                   where u.tanda_id = t.id and private.tanda_delivered(u.id) > 0),
               'next_round', (select jsonb_build_object('round_no', r.round_no, 'due_on', r.due_on,
                                                        'recipient', private.tanda_member_name(m))
                              from private.tanda_rounds(t.frequency, t.first_round_on, t.turns_count) r
                              join public.tanda_turns u on u.tanda_id = t.id and u.round_no = r.round_no
                              join public.tanda_members m on m.id = u.tanda_member_id
                              where private.tanda_delivered(u.id) = 0
                              order by r.round_no limit 1),
               'my_member_id', (select m.id from public.tanda_members m
                                join public.economic_owners o on o.id = m.owner_id
                                where m.tanda_id = t.id and o.member_id = v_me.id),
               'shortfall', (select coalesce(sum(s.pending), 0)::numeric(14, 2)
                             from private.tanda_schedule(t.id) s where s.due_on < v_today),
               'ready_to_close', t.status = 'active' and jsonb_array_length(private.tanda_close_issues(t.id)) = 0)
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

-- Detalle de una tanda. Igual que en 4A más:
--   rounds[]: lo esperado, recibido y entregado de cada ronda, su
--             faltante y cada participante (cells[]).
--   members[]: lo que debía haber aportado a hoy, su faltante, lo que
--             le cubrió quien administra y lo que le debe por eso.
--   reconciliation: esperado vs recibido vs entregado vs caja.
--   close_issues / can_close.
-- Faltante = lo pendiente de rondas cuya fecha ya pasó (D42).
create or replace function public.tanda_detail(p_tanda_id uuid)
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
  v_issues jsonb;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.tandas x where x.id = p_tanda_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  select * into t from public.tandas x where x.id = p_tanda_id;
  select c.held_in_account_id into v_held from public.accounts c where c.id = t.custody_account_id;
  v_issues := private.tanda_close_issues(t.id);

  return jsonb_build_object(
    'id', t.id, 'version', t.version, 'name', t.name, 'status', t.status, 'notes', t.notes,
    'admin_member_id', t.admin_member_id, 'is_admin', t.admin_member_id = v_me.id,
    'turn_amount', t.turn_amount, 'frequency', t.frequency, 'first_round_on', t.first_round_on,
    'turns_count', t.turns_count, 'pot', private.tanda_pot(t.turn_amount, t.turns_count),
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
               'is_admin', exists (select 1 from public.economic_owners o where o.id = m.owner_id and o.member_id = t.admin_member_id),
               'turns', (select count(*) from public.tanda_turns u where u.tanda_member_id = m.id),
               'per_round', (t.turn_amount * (select count(*) from public.tanda_turns u where u.tanda_member_id = m.id))::numeric(14, 2),
               'contributed', private.tanda_paid(m.id),
               'received', (select coalesce(sum(x.amount), 0)::numeric(14, 2) from public.transactions x
                            where x.tanda_member_id = m.id and x.status = 'posted' and x.type = 'tanda_payout'),
               'tanda_owes', (-private.balance_of(m.balance_account_id))::numeric(14, 2),
               'expected_to_date', (select coalesce(sum(s.expected), 0)::numeric(14, 2) from private.tanda_schedule(t.id) s
                                    where s.tanda_member_id = m.id and s.due_on <= v_today),
               'due_now', (select coalesce(sum(s.pending), 0)::numeric(14, 2) from private.tanda_schedule(t.id) s
                           where s.tanda_member_id = m.id and s.due_on <= v_today),
               'shortfall', (select coalesce(sum(s.pending), 0)::numeric(14, 2) from private.tanda_schedule(t.id) s
                             where s.tanda_member_id = m.id and s.due_on < v_today),
               'covered', (select coalesce(sum(x.amount), 0)::numeric(14, 2) from public.transactions x
                           where x.tanda_member_id = m.id and x.status = 'posted' and x.type = 'tanda_cover'),
               'owes_admin', case when m.cover_account_id is not null then private.balance_of(m.cover_account_id) end)
             order by (select min(u.round_no) from public.tanda_turns u where u.tanda_member_id = m.id))
      from public.tanda_members m where m.tanda_id = t.id), '[]'::jsonb),
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
               'round_no', r.round_no, 'due_on', r.due_on, 'turn_id', u.id,
               'tanda_member_id', u.tanda_member_id,
               'recipient', private.tanda_member_name(m),
               'expected', private.tanda_pot(t.turn_amount, t.turns_count),
               'received', (select coalesce(sum(s.applied), 0)::numeric(14, 2) from private.tanda_schedule(t.id) s
                            where s.round_no = r.round_no),
               'shortfall', case when r.due_on < v_today then
                              (select coalesce(sum(s.pending), 0)::numeric(14, 2) from private.tanda_schedule(t.id) s
                               where s.round_no = r.round_no) else 0 end,
               'delivered', private.tanda_delivered(u.id),
               'remaining', greatest(private.tanda_pot(t.turn_amount, t.turns_count) - private.tanda_delivered(u.id), 0)::numeric(14, 2),
               'status', case when private.tanda_delivered(u.id) >= private.tanda_pot(t.turn_amount, t.turns_count) then 'delivered'
                              when private.tanda_delivered(u.id) > 0 then 'partial' else 'pending' end,
               'payout', (select jsonb_build_object('transaction_id', x.id, 'amount', x.amount,
                                                    'operation_date', x.operation_date, 'version', x.version)
                          from public.transactions x where x.tanda_turn_id = u.id and x.status = 'posted'
                          order by x.operation_date, x.created_at limit 1),
               'payouts', (select coalesce(jsonb_agg(jsonb_build_object('transaction_id', x.id, 'amount', x.amount,
                                                                        'operation_date', x.operation_date)
                                                     order by x.operation_date, x.created_at), '[]'::jsonb)
                           from public.transactions x where x.tanda_turn_id = u.id and x.status = 'posted'),
               'cells', (select coalesce(jsonb_agg(jsonb_build_object(
                                 'tanda_member_id', s.tanda_member_id, 'expected', s.expected,
                                 'applied', s.applied, 'pending', s.pending,
                                 'is_shortfall', s.pending > 0 and r.due_on < v_today)
                               order by (select min(u2.round_no) from public.tanda_turns u2 where u2.tanda_member_id = s.tanda_member_id)), '[]'::jsonb)
                         from private.tanda_schedule(t.id) s where s.round_no = r.round_no))
             order by r.round_no)
      from private.tanda_rounds(t.frequency, t.first_round_on, t.turns_count) r
      join public.tanda_turns u on u.tanda_id = t.id and u.round_no = r.round_no
      join public.tanda_members m on m.id = u.tanda_member_id), '[]'::jsonb),
    'reconciliation', jsonb_build_object(
      'expected_to_date', (select coalesce(sum(s.expected), 0)::numeric(14, 2) from private.tanda_schedule(t.id) s where s.due_on <= v_today),
      'received', (select coalesce(sum(private.tanda_paid(m.id)), 0)::numeric(14, 2) from public.tanda_members m where m.tanda_id = t.id),
      'delivered', (select coalesce(sum(x.amount), 0)::numeric(14, 2) from public.transactions x
                    where x.tanda_id = t.id and x.status = 'posted' and x.type = 'tanda_payout'),
      'shortfall', (select coalesce(sum(s.pending), 0)::numeric(14, 2) from private.tanda_schedule(t.id) s where s.due_on < v_today),
      'custody', private.balance_of(t.custody_account_id),
      'custody_matches', private.balance_of(t.custody_account_id) =
        (select coalesce(sum(private.tanda_paid(m.id)), 0) from public.tanda_members m where m.tanda_id = t.id)
        - (select coalesce(sum(x.amount), 0) from public.transactions x
           where x.tanda_id = t.id and x.status = 'posted' and x.type = 'tanda_payout')),
    'close_issues', v_issues,
    'can_close', t.status = 'active' and t.admin_member_id = v_me.id and jsonb_array_length(v_issues) = 0,
    'movements', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x.id, 'type', x.type, 'operation_date', x.operation_date, 'amount', x.amount,
               'status', x.status, 'version', x.version, 'description', x.description,
               'tanda_member_id', x.tanda_member_id,
               'round_no', (select u.round_no from public.tanda_turns u where u.id = x.tanda_turn_id),
               'account_id', case when x.type in ('tanda_contribution', 'tanda_cover') then x.account_id
                                  when x.type = 'tanda_payout' and m.owner_id is not null then x.to_account_id end,
               'recorded_by', x.recorded_by, 'created_at', x.created_at,
               'can_void', x.status = 'posted' and t.status = 'active' and private.can_edit_transaction(v_me.id, x))
             order by x.operation_date desc, x.created_at desc)
      from public.transactions x
      join public.tanda_members m on m.id = x.tanda_member_id
      where x.tanda_id = t.id), '[]'::jsonb)
  );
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
  public.close_tanda(uuid, uuid, integer)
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
