-- =====================================================================
-- FINANCIA · Fase 3 · Entrega 3C
-- MSI completo y cierre (PLAN_FASE_3 §3C, D29, D30, D37–D40).
--
-- Reglas:
--   * Un plan MSI puede terminar antes de tiempo. El plan "se cierra"
--     (status 'closed') en la fecha del cambio: conserva las mensualidades
--     ya cortadas (cortes anteriores a esa fecha) y lo que faltaba pasa a
--     un plan nuevo enlazado (replaces_plan_id / origin_plan_id), con las
--     mensualidades que diga el banco (D37). Si ya no falta nada, no hay
--     plan nuevo: quedó liquidado.
--       - Adelanto (D37): un pago a la tarjeta MARCADO como adelanto del
--         plan (transactions.closes_plan_id). Lo que absorbe el plan no
--         cuenta como pago de los cortes (D29 sigue igual para los pagos
--         sin marcar). No puede pasar de lo que falta.
--       - Devolución (D38, D39): un movimiento nuevo 'refund' en su fecha
--         que regresa el importe a la tarjeta (o cuenta) de la compra y
--         BAJA el gasto de la misma categoría en el mes de la devolución.
--         No es ingreso. La compra original no se toca. Si la compra era a
--         meses, la devolución se descuenta de lo que faltaba; si devuelve
--         más de lo que faltaba, el resto queda como saldo a favor que se
--         aplica a los cortes como un pago.
--       - Reestructura: cerrar el plan y crear otro con lo que faltaba y
--         un número nuevo de mensualidades (sin movimiento de dinero).
--   * Anular el adelanto o la devolución regresa el plan como estaba, si
--     el plan nuevo no ha cambiado otra vez. Anular la compra cancela toda
--     la cadena (TC-13); no se puede si tiene devoluciones vigentes.
--   * Perdonar lo que falta de un acuerdo (D40, P11): movimiento
--     'forgiveness' entre los saldos de las dos personas. Es "Apoyo dado"
--     para quien perdona y "Apoyo recibido" para quien debía, como D22:
--     solo en vistas personales, no en "Juntos". El saldo entre ustedes
--     baja a cero por ese importe y el acuerdo queda cumplido ('forgiven').
--     Solo quien cobra perdona, y solo él o ella lo puede anular.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Planes MSI: estados y cadena
-- ---------------------------------------------------------------------

do $$
declare
  r record;
begin
  for r in
    select c.conname from pg_constraint c
    where c.conrelid = 'public.installment_plans'::regclass and c.contype = 'c'
      and (pg_get_constraintdef(c.oid) like '%status%'
           or pg_get_constraintdef(c.oid) like '%installments_count >= 2%')
  loop
    execute format('alter table public.installment_plans drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.installment_plans
  add column origin_plan_id      uuid,
  add column replaces_plan_id    uuid,
  add column closed_on           date,
  add column close_reason        text check (close_reason in ('advance', 'refund', 'restructure')),
  add column billed_installments smallint,
  add column absorbed_amount     numeric(14, 2) check (absorbed_amount is null or absorbed_amount >= 0);

alter table public.installment_plans
  add constraint installment_plans_status_check check (status in ('active', 'closed', 'cancelled')),
  add constraint installment_plans_cancelled_check check ((status = 'cancelled') = (cancelled_at is not null)),
  add constraint installment_plans_min_count_check check (is_existing or replaces_plan_id is not null or installments_count >= 2),
  add constraint installment_plans_closed_data_check check (
    (closed_on is null) = (close_reason is null)
    and (closed_on is null) = (billed_installments is null)
    and (closed_on is null) = (absorbed_amount is null)),
  add constraint installment_plans_closed_state_check check (status <> 'closed' or closed_on is not null),
  add constraint installment_plans_active_state_check check (status <> 'active' or closed_on is null),
  add constraint installment_plans_billed_check check (billed_installments is null or billed_installments between 0 and installments_count - 1),
  add constraint installment_plans_chain_check check ((origin_plan_id is null) = (replaces_plan_id is null)),
  add constraint installment_plans_origin_fk foreign key (household_id, origin_plan_id)
    references public.installment_plans (household_id, id),
  add constraint installment_plans_replaces_fk foreign key (household_id, replaces_plan_id)
    references public.installment_plans (household_id, id);

create index installment_plans_origin_idx on public.installment_plans (origin_plan_id) where origin_plan_id is not null;
create unique index installment_plans_replaces_uidx on public.installment_plans (replaces_plan_id)
  where replaces_plan_id is not null and status <> 'cancelled';

comment on column public.installment_plans.status is 'active: vigente · closed: terminó por adelanto, devolución o reestructura (ver close_reason) · cancelled: se anuló la compra o el cambio que lo creó.';
comment on column public.installment_plans.origin_plan_id is 'Plan de la compra original (el que tiene el movimiento de compra). Nulo en el plan original.';
comment on column public.installment_plans.replaces_plan_id is 'Plan que este reemplaza (cerrado por adelanto, devolución o reestructura).';
comment on column public.installment_plans.closed_on is 'Fecha del cambio: las mensualidades con corte anterior se quedan; lo demás pasa al plan nuevo.';
comment on column public.installment_plans.billed_installments is 'Mensualidades que este plan cerrado conserva (ya cortadas en la fecha del cambio).';
comment on column public.installment_plans.absorbed_amount is 'Parte del adelanto o devolución que bajó lo que faltaba del plan. No cuenta como pago de los cortes.';

-- ---------------------------------------------------------------------
-- 2. Movimientos: tipos nuevos y enlaces
-- ---------------------------------------------------------------------

do $$
declare
  v_name text;
begin
  select c.conname into v_name
  from pg_constraint c
  where c.conrelid = 'public.transactions'::regclass and c.contype = 'c'
    and pg_get_constraintdef(c.oid) like '%card_charge%';
  if v_name is null then
    raise exception 'No se encontró la restricción de tipos de transactions';
  end if;
  execute format('alter table public.transactions drop constraint %I', v_name);
end $$;

alter table public.transactions
  add constraint transactions_type_check check (type in (
    'income', 'expense', 'transfer', 'owner_contribution', 'owner_withdrawal',
    'member_support', 'card_payment', 'card_charge', 'loan_given', 'loan_received',
    'loan_payment', 'settlement', 'paid_on_behalf', 'tanda_contribution',
    'tanda_payout', 'custody_receipt', 'opening_balance', 'adjustment',
    'refund', 'forgiveness'));

alter table public.transactions
  add column closes_plan_id uuid,
  add column refund_of_transaction_id uuid;
alter table public.transactions
  add constraint transactions_closes_plan_fk foreign key (household_id, closes_plan_id)
    references public.installment_plans (household_id, id),
  add constraint transactions_refund_of_fk foreign key (household_id, refund_of_transaction_id)
    references public.transactions (household_id, id),
  add constraint transactions_refund_check check ((type = 'refund') = (refund_of_transaction_id is not null)),
  add constraint transactions_closes_plan_check check (closes_plan_id is null or type in ('card_payment', 'refund'));

create unique index transactions_closes_plan_uidx on public.transactions (closes_plan_id)
  where closes_plan_id is not null and status = 'posted';
create index transactions_refund_of_idx on public.transactions (refund_of_transaction_id)
  where refund_of_transaction_id is not null;

comment on column public.transactions.closes_plan_id is 'Adelanto (pago marcado) o devolución que cerró este plan MSI (D37, D38).';
comment on column public.transactions.refund_of_transaction_id is 'Compra que esta devolución regresa (D38). Baja el gasto de su categoría (D39).';

-- Líneas contables: se agregan devolución y perdón.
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

  when 'loan_given', 'paid_on_behalf', 'settlement' then
    -- Quien da el dinero aumenta lo que le deben (o baja lo que debe).
    v_pair := private.ensure_owner_balance_pair(t.household_id, a.owner_id, b.owner_id);
    insert into public.transaction_entries (household_id, transaction_id, account_id, category_id, owner_id, amount) values
      (t.household_id, t.id, a.id,      null, a.owner_id, -t.amount),
      (t.household_id, t.id, v_pair[1], null, a.owner_id,  t.amount),
      (t.household_id, t.id, v_pair[2], null, b.owner_id, -t.amount),
      (t.household_id, t.id, b.id,      null, b.owner_id,  t.amount);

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
-- 3. Auxiliares de planes
-- ---------------------------------------------------------------------

-- Mensualidades del plan con corte anterior a p_date (ya cortadas).
create function private.plan_billed(p_plan public.installment_plans, p_date date)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  with cl as (
    select c.idx, c.cutoff_date
    from private.card_cycle_list(p_plan.account_id, greatest(p_date, p_plan.first_cutoff_date)) c
  ),
  s as (
    select min(cl.idx) as i0 from cl where cl.cutoff_date >= p_plan.first_cutoff_date - 10
  )
  select least(count(*), p_plan.installments_count)::integer
  from cl, s
  where cl.idx between s.i0 and s.i0 + p_plan.installments_count - 1
    and cl.cutoff_date < p_date;
$$;

-- Lo que falta de un plan si ya se cortaron p_billed mensualidades.
create function private.plan_remaining(p_plan public.installment_plans, p_billed integer)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case when p_billed >= p_plan.installments_count then 0
              else p_plan.total_amount - p_plan.installment_amount * p_billed end::numeric(14, 2);
$$;

-- Fecha desde la que se puede cambiar un plan: la de su compra (o saldo
-- inicial) o la del cambio que lo creó.
create function private.plan_start_date(p_plan public.installment_plans)
returns date
language sql
stable
security definer
set search_path = ''
as $$
  select case when p_plan.replaces_plan_id is null
              then (select t.operation_date from public.transactions t where t.installment_plan_id = p_plan.id)
              else (select r.closed_on from public.installment_plans r where r.id = p_plan.replaces_plan_id) end;
$$;

-- Cierra un plan activo en p_date y crea el plan con lo que falta.
--   p_reason advance:     p_amount baja lo que falta; no puede pasarlo.
--   p_reason refund:      baja lo que falta hasta donde alcance; si ya no
--                         faltaba nada devuelve null (no cambia el plan).
--   p_reason restructure: p_amount = 0; solo cambia las mensualidades.
-- p_new_count: mensualidades del plan nuevo, como diga el banco (D37).
create function private.change_installment_plan(
  p_me public.household_members,
  p_plan_id uuid,
  p_expected_version integer,
  p_date date,
  p_amount numeric,
  p_reason text,
  p_new_count integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan public.installment_plans;
  v_billed integer;
  v_remaining numeric;
  v_absorbed numeric;
  v_left numeric;
  v_first date;
  v_new uuid;
begin
  select * into v_plan from public.installment_plans ip
  where ip.id = p_plan_id and ip.household_id = p_me.household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if p_expected_version is not null and v_plan.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_plan.version)::text);
  end if;
  if v_plan.status <> 'active' then perform private.fail('installment_state'); end if;
  perform private.lock_card(p_me, v_plan.account_id);
  if p_date is null or p_date > private.today_mx() or p_date < private.plan_start_date(v_plan) then
    perform private.fail('invalid_input', 'operation_date');
  end if;

  v_billed := private.plan_billed(v_plan, p_date);
  v_remaining := private.plan_remaining(v_plan, v_billed);
  if v_remaining <= 0 then
    if p_reason = 'refund' then return null; end if;
    perform private.fail('installment_state');
  end if;

  v_absorbed := case p_reason
    when 'advance' then p_amount
    when 'refund' then least(p_amount, v_remaining)
    else 0 end;
  if v_absorbed > v_remaining then perform private.fail('installment_exceeded'); end if;
  v_left := v_remaining - v_absorbed;

  if v_left > 0 then
    if p_new_count is null or p_new_count not between 1 and 60 or trunc(v_left / p_new_count, 2) <= 0 then
      perform private.fail('invalid_input', 'remaining_installments');
    end if;
    v_first := private.card_cycle_cutoff(v_plan.account_id, p_date);
    if v_first is null then perform private.fail('invalid_input', 'operation_date'); end if;
  end if;

  update public.installment_plans
  set status = 'closed', closed_on = p_date, close_reason = p_reason, billed_installments = v_billed,
      absorbed_amount = v_absorbed, version = version + 1
  where id = v_plan.id;

  if v_left > 0 then
    insert into public.installment_plans (household_id, account_id, description, total_amount, installments_count,
                                          first_cutoff_date, created_by, origin_plan_id, replaces_plan_id)
    values (v_plan.household_id, v_plan.account_id, v_plan.description, v_left, p_new_count, v_first, p_me.id,
            coalesce(v_plan.origin_plan_id, v_plan.id), v_plan.id)
    returning id into v_new;
  end if;

  return jsonb_build_object(
    'closed_plan_id', v_plan.id, 'new_plan_id', v_new, 'billed', v_billed,
    'remaining_before', v_remaining, 'absorbed', v_absorbed, 'remaining_after', v_left::numeric(14, 2),
    'liquidated', v_left = 0);
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Ciclos y resumen de tarjeta (con planes cerrados y adelantos)
-- ---------------------------------------------------------------------

create or replace function private.card_cycle_rows(p_account_id uuid, p_until date, p_as_of date)
returns table (
  idx              integer,
  period_start     date,
  cutoff_date      date,
  due_date         date,
  statement_id     uuid,
  has_statement    boolean,
  statement_amount numeric,
  regular_charges  numeric,
  installments     numeric,
  payments_applied numeric,
  amount_due       numeric,
  pending          numeric,
  status           text,
  is_estimate      boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_cut date[];
  v_start date[];
  v_due date[];
  v_sid uuid[];
  v_nip numeric[];
  v_chg numeric[];
  v_msi numeric[];
  v_app numeric[];
  v_n integer;
  v_last integer := 0;
  v_i0 integer;
  v_left numeric;
  v_cap numeric;
  v_take numeric;
  i integer;
  k integer;
  pl record;
  p record;
begin
  select array_agg(c.cutoff_date order by c.idx), array_agg(c.period_start order by c.idx),
         array_agg(c.due_date order by c.idx), array_agg(c.statement_id order by c.idx),
         array_agg(c.no_interest_payment order by c.idx)
    into v_cut, v_start, v_due, v_sid, v_nip
  from private.card_cycle_list(p_account_id, greatest(p_until, p_as_of)) c;
  v_n := coalesce(cardinality(v_cut), 0);
  if v_n = 0 then
    return;
  end if;
  v_msi := array_fill(0::numeric, array[v_n]);
  v_app := array_fill(0::numeric, array[v_n]);

  -- Compras regulares: cargos vigentes sin plan MSI, por ciclo.
  select array_agg(coalesce(x.total, 0) order by g.i) into v_chg
  from generate_series(1, v_n) g(i)
  left join lateral (
    select -sum(e.amount) as total
    from public.transaction_entries e
    join public.transactions t on t.id = e.transaction_id
    where e.account_id = p_account_id and e.amount < 0 and t.status = 'posted'
      and t.installment_plan_id is null
      and t.operation_date between v_start[g.i] and v_cut[g.i]
  ) x on true;

  -- Mensualidades MSI en ciclos consecutivos: los planes activos todas;
  -- los cerrados solo las que ya se habían cortado (3C).
  for pl in
    select ip.first_cutoff_date, ip.installments_count, ip.installment_amount, ip.last_installment_amount,
           case when ip.status = 'closed' then ip.billed_installments else ip.installments_count end as n
    from public.installment_plans ip
    where ip.account_id = p_account_id and ip.status in ('active', 'closed')
  loop
    continue when pl.n = 0;
    v_i0 := null;
    for i in 1 .. v_n loop
      if v_cut[i] >= pl.first_cutoff_date - 10 then
        v_i0 := i;
        exit;
      end if;
    end loop;
    continue when v_i0 is null;
    for k in 0 .. pl.n - 1 loop
      exit when v_i0 + k > v_n;
      v_msi[v_i0 + k] := v_msi[v_i0 + k]
        + case when k = pl.installments_count - 1 then pl.last_installment_amount else pl.installment_amount end;
    end loop;
  end loop;

  -- Último ciclo con estado de cuenta: los anteriores quedan incluidos en él.
  for i in 1 .. v_n loop
    if v_sid[i] is not null then
      v_last := i;
    end if;
  end loop;

  -- Pagos (y saldos a favor), en orden de fecha. Lo que un adelanto o una
  -- devolución bajó de un plan MSI no se aplica a los cortes (D37, D38).
  for p in
    select t.operation_date as d,
           e.amount - coalesce((select ip.absorbed_amount from public.installment_plans ip
                                where ip.id = t.closes_plan_id and ip.status = 'closed'), 0) as amt
    from public.transaction_entries e
    join public.transactions t on t.id = e.transaction_id
    where e.account_id = p_account_id and e.amount > 0 and t.status = 'posted'
    order by t.operation_date, t.created_at, t.id
  loop
    continue when p.amt <= 0;
    -- Ya reflejado en el último estado de cuenta.
    continue when v_last > 0 and p.d <= v_cut[v_last];
    v_left := p.amt;
    for i in greatest(v_last, 1) .. v_n loop
      exit when v_left <= 0;
      -- Ciclos ya cerrados al pagar, y el ciclo donde cae el pago. Nada más (D29).
      exit when not (v_cut[i] < p.d or (v_start[i] <= p.d and p.d <= v_cut[i]));
      v_cap := greatest(case when v_sid[i] is not null then v_nip[i] else v_chg[i] + v_msi[i] end - v_app[i], 0);
      v_take := least(v_cap, v_left);
      v_app[i] := v_app[i] + v_take;
      v_left := v_left - v_take;
    end loop;
  end loop;

  for i in 1 .. v_n loop
    idx := i;
    period_start := v_start[i];
    cutoff_date := v_cut[i];
    due_date := v_due[i];
    statement_id := v_sid[i];
    has_statement := v_sid[i] is not null;
    statement_amount := v_nip[i];
    regular_charges := v_chg[i]::numeric(14, 2);
    installments := v_msi[i]::numeric(14, 2);
    payments_applied := v_app[i]::numeric(14, 2);
    is_estimate := v_sid[i] is null;
    if i < v_last then
      amount_due := 0;
      pending := 0;
      status := 'superseded';
    else
      amount_due := (case when v_sid[i] is not null then v_nip[i] else v_chg[i] + v_msi[i] end)::numeric(14, 2);
      pending := greatest(amount_due - v_app[i], 0)::numeric(14, 2);
      status := case
        when v_start[i] > p_as_of then 'future'
        when v_cut[i] >= p_as_of then 'open'
        when pending = 0 then 'paid'
        when v_due[i] < p_as_of then 'overdue'
        when v_sid[i] is not null then 'statement'
        else 'closed'
      end;
    end if;
    return next;
  end loop;
end;
$$;

create or replace function public.card_overview(p_account_id uuid, p_as_of date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_today date;
  v_acc public.accounts;
  d public.credit_card_details;
  v_balance numeric;
  v_until date;
  v_current integer;
  v_cycles jsonb;
  v_plans jsonb;
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_today := coalesce(p_as_of, private.today_mx());

  select * into v_acc from public.accounts a where a.id = p_account_id;
  select * into d from public.credit_card_details x where x.account_id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  select coalesce(b.balance, 0) into v_balance from public.account_balances b where b.account_id = p_account_id;

  -- Hasta donde lleguen las mensualidades activas (y al menos 2 meses).
  select greatest(v_today + 62, max((ip.first_cutoff_date + make_interval(months => ip.installments_count))::date))
    into v_until
  from public.installment_plans ip
  where ip.account_id = p_account_id and ip.status = 'active';
  v_until := coalesce(v_until, v_today + 62);

  select min(r.idx) into v_current
  from private.card_cycle_rows(p_account_id, v_until, v_today) r
  where r.cutoff_date >= v_today;

  -- Últimos 6 ciclos, el abierto y los futuros con algo que pagar.
  select coalesce(jsonb_agg(jsonb_build_object(
           'period_start', r.period_start, 'cutoff_date', r.cutoff_date, 'due_date', r.due_date,
           'statement_id', r.statement_id, 'has_statement', r.has_statement,
           'statement_amount', r.statement_amount, 'regular_charges', r.regular_charges,
           'installments', r.installments, 'payments_applied', r.payments_applied,
           'amount_due', r.amount_due, 'pending', r.pending, 'status', r.status,
           'is_estimate', r.is_estimate,
           'needs_statement', r.status in ('closed', 'overdue') and not r.has_statement)
         order by r.idx desc), '[]'::jsonb)
    into v_cycles
  from private.card_cycle_rows(p_account_id, v_until, v_today) r
  where r.idx >= coalesce(v_current, r.idx) - 6
    and (r.idx <= coalesce(v_current, r.idx) or r.amount_due > 0);

  -- MSI: mensualidades ya cortadas, restantes y siguiente corte. Un plan
  -- cerrado conserva solo las que ya se habían cortado.
  with cl as (
    select c.idx, c.cutoff_date from private.card_cycle_list(p_account_id, v_until) c
  ),
  plans as (
    select ip.*,
           case when ip.status = 'closed' then ip.billed_installments else ip.installments_count end as n,
           (select min(cl.idx) from cl where cl.cutoff_date >= ip.first_cutoff_date - 10) as i0
    from public.installment_plans ip
    where ip.account_id = p_account_id
  ),
  sched as (
    select pl.id,
           count(*) filter (where cl.cutoff_date < v_today) as billed,
           min(cl.cutoff_date) filter (where cl.cutoff_date >= v_today) as next_cutoff,
           max(cl.cutoff_date) as last_cutoff
    from plans pl
    join cl on cl.idx between pl.i0 and pl.i0 + pl.n - 1
    group by pl.id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', pl.id, 'description', pl.description, 'total_amount', pl.total_amount,
           'installments_count', pl.installments_count, 'installment_amount', pl.installment_amount,
           'last_installment_amount', pl.last_installment_amount, 'first_cutoff_date', pl.first_cutoff_date,
           'is_existing', pl.is_existing, 'status', pl.status, 'version', pl.version,
           'transaction_id', (select t.id from public.transactions t
                              where t.installment_plan_id = coalesce(pl.origin_plan_id, pl.id)),
           'origin_plan_id', pl.origin_plan_id,
           'replaces_plan_id', pl.replaces_plan_id,
           'closed_on', pl.closed_on,
           'close_reason', pl.close_reason,
           'closing_transaction_id', (select t.id from public.transactions t
                                      where t.closes_plan_id = pl.id and t.status = 'posted'),
           'change_from', case when pl.replaces_plan_id is null
                               then (select t.operation_date from public.transactions t where t.installment_plan_id = pl.id)
                               else (select r.closed_on from public.installment_plans r where r.id = pl.replaces_plan_id) end,
           'billed_count', case when pl.status = 'closed' then pl.billed_installments
                                else coalesce(least(s.billed, pl.installments_count), 0) end,
           'remaining_count', case when pl.status <> 'active' then 0
                                   else pl.installments_count - coalesce(least(s.billed, pl.installments_count), 0) end,
           'remaining_amount', case
             when pl.status <> 'active' then 0
             when coalesce(s.billed, 0) >= pl.installments_count then 0
             else pl.total_amount - pl.installment_amount * coalesce(s.billed, 0)
           end,
           'next_cutoff', case when pl.status = 'active' then s.next_cutoff end,
           'last_cutoff', s.last_cutoff)
         order by pl.status, s.next_cutoff nulls last, pl.created_at), '[]'::jsonb)
    into v_plans
  from plans pl
  left join sched s on s.id = pl.id;

  return jsonb_build_object(
    'account_id', v_acc.id,
    'name', v_acc.name,
    'owner_id', v_acc.owner_id,
    'as_of', v_today,
    'cutoff_day', d.cutoff_day,
    'due_rule', d.due_rule,
    'due_value', d.due_value,
    'credit_limit', d.credit_limit,
    'starts_on', d.starts_on,
    'version', d.version,
    'debt', greatest(-v_balance, 0)::numeric(14, 2),
    'balance', v_balance::numeric(14, 2),
    'unused_credit', case when d.credit_limit is null then null
                          else greatest(d.credit_limit + least(v_balance, 0), 0)::numeric(14, 2) end,
    'cycles', v_cycles,
    'plans', v_plans
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Reglas en movimientos
-- ---------------------------------------------------------------------

-- Anular la compra MSI cancela su plan y toda la cadena de planes que
-- salió de él (TC-13).
create or replace function private.cancel_plan_on_void()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.installment_plan_id is not null and old.status = 'posted' and new.status = 'void' then
    update public.installment_plans
    set status = 'cancelled', cancelled_at = now(), version = version + 1
    where (id = new.installment_plan_id or origin_plan_id = new.installment_plan_id) and status <> 'cancelled';
  end if;
  return null;
end;
$$;

-- Adelantos y devoluciones: enlaces fijos; su importe, fecha y cuentas no
-- se editan. Una compra con devoluciones no cambia de cuenta, tipo ni
-- categoría, ni baja de lo ya devuelto.
create function private.check_plan_change_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_buy public.transactions;
  v_plan public.installment_plans;
  v_refunded numeric;
begin
  if tg_op = 'INSERT' then
    if new.replaces_transaction_id is not null and exists (
         select 1 from public.transactions o
         where o.id = new.replaces_transaction_id
           and (o.closes_plan_id is not null or o.refund_of_transaction_id is not null)) then
      perform private.fail('plan_change_linked');
    end if;
    if new.refund_of_transaction_id is not null then
      select * into v_buy from public.transactions x
      where x.id = new.refund_of_transaction_id and x.household_id = new.household_id;
      if not found then perform private.fail('not_found'); end if;
      if v_buy.type <> 'expense' or v_buy.status <> 'posted' or v_buy.account_id <> new.account_id
         or v_buy.category_id is distinct from new.category_id or new.to_account_id is not null then
        perform private.fail('invalid_input', 'refund');
      end if;
    end if;
    if new.closes_plan_id is not null then
      select * into v_plan from public.installment_plans ip
      where ip.id = new.closes_plan_id and ip.household_id = new.household_id;
      if not found then perform private.fail('not_found'); end if;
      if (new.type = 'card_payment' and new.to_account_id <> v_plan.account_id)
         or (new.type = 'refund' and new.account_id <> v_plan.account_id) then
        perform private.fail('invalid_account', 'installment');
      end if;
    end if;
    return new;
  end if;

  if (old.closes_plan_id, old.refund_of_transaction_id) is distinct from (new.closes_plan_id, new.refund_of_transaction_id) then
    perform private.fail('plan_change_linked');
  end if;
  if (old.closes_plan_id is not null or old.refund_of_transaction_id is not null)
     and old.status = 'posted' and new.status = 'posted'
     and (new.amount, new.operation_date, new.account_id, new.to_account_id, new.type, new.category_id)
         is distinct from (old.amount, old.operation_date, old.account_id, old.to_account_id, old.type, old.category_id) then
    perform private.fail('plan_change_linked');
  end if;

  if old.type = 'expense' and old.status = 'posted' and new.status = 'posted' then
    select coalesce(sum(r.amount), 0) into v_refunded
    from public.transactions r
    where r.refund_of_transaction_id = old.id and r.status = 'posted';
    if v_refunded > 0 and ((new.account_id, new.type, new.category_id) is distinct from (old.account_id, old.type, old.category_id)
                           or new.amount < v_refunded) then
      perform private.fail('refund_linked');
    end if;
  end if;
  return new;
end;
$$;

-- Al anular:
--   * una compra con devoluciones vigentes: no se puede (primero se
--     anulan las devoluciones);
--   * un adelanto o devolución que cerró un plan: el plan vuelve como
--     estaba y se cancela el plan nuevo, si este no ha vuelto a cambiar;
--   * el perdón de un acuerdo: solo quien perdonó lo anula.
create function private.plan_change_on_void()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan public.installment_plans;
  v_next public.installment_plans;
begin
  if not (old.status = 'posted' and new.status = 'void') then
    return null;
  end if;

  if exists (select 1 from public.transactions r where r.refund_of_transaction_id = new.id and r.status = 'posted') then
    perform private.fail('refund_linked');
  end if;

  if new.type = 'forgiveness' and new.voided_by is distinct from (
       select o.member_id from public.financial_agreements g
       join public.economic_owners o on o.id = g.creditor_owner_id
       where g.id = new.agreement_id) then
    perform private.fail('forbidden');
  end if;

  if new.closes_plan_id is not null then
    select * into v_plan from public.installment_plans ip where ip.id = new.closes_plan_id for update;
    if v_plan.status = 'closed' then
      select * into v_next from public.installment_plans ip
      where ip.replaces_plan_id = v_plan.id and ip.status <> 'cancelled'
      for update;
      if found and v_next.status <> 'active' then
        perform private.fail('plan_change_order');
      end if;
      if found then
        update public.installment_plans
        set status = 'cancelled', cancelled_at = now(), version = version + 1
        where id = v_next.id;
      end if;
      update public.installment_plans
      set status = 'active', closed_on = null, close_reason = null, billed_installments = null,
          absorbed_amount = null, version = version + 1
      where id = v_plan.id;
    end if;
  end if;
  return null;
end;
$$;

create trigger check_plan_change_link
  before insert or update on public.transactions
  for each row execute function private.check_plan_change_link();

create trigger plan_change_on_void
  after update of status on public.transactions
  for each row execute function private.plan_change_on_void();

-- Revisión de tarjetas. INV-8 (2C) más la cadena de planes (3C):
--   8a plan original sin exactamente un movimiento enlazado, o plan nuevo con alguno
--   8b movimiento enlazado de otra tarjeta, tipo o importe que su plan
--   8c plan original vigente (activo o cerrado) con su compra anulada, o
--      cancelado con ella vigente; plan de la cadena vigente con la compra anulada
--   8d datos de tarjeta en una cuenta que no es tarjeta
--   8e estado de cuenta que no corresponde a ningún corte de la tarjeta
--   8f plan cerrado cuyo plan nuevo no lleva exactamente lo que faltaba
--   8g plan cerrado por adelanto o devolución sin su movimiento, o
--      movimiento que cierra un plan que sigue activo
--   8h devoluciones que pasan de la compra, de otra cuenta, o de una compra anulada
--   8i más de un plan activo en una cadena
create or replace function private.check_card_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-8a', ip.id::text from public.installment_plans ip
  where ip.household_id = p_household_id
    and (select count(*) from public.transactions t where t.installment_plan_id = ip.id)
        <> case when ip.origin_plan_id is null then 1 else 0 end
  union all
  select 'INV-8b', t.id::text from public.transactions t
  join public.installment_plans ip on ip.id = t.installment_plan_id
  where t.household_id = p_household_id
    and (t.account_id <> ip.account_id
         or not ((t.type = 'expense' and t.amount = ip.total_amount)
                 or (t.type = 'opening_balance' and t.amount = -ip.total_amount)))
  union all
  select 'INV-8c', ip.id::text from public.installment_plans ip
  join public.transactions t on t.installment_plan_id = coalesce(ip.origin_plan_id, ip.id)
  where ip.household_id = p_household_id
    and ((ip.origin_plan_id is null and (ip.status <> 'cancelled') <> (t.status = 'posted'))
         or (ip.origin_plan_id is not null and t.status = 'void' and ip.status <> 'cancelled'))
  union all
  select 'INV-8d', d.account_id::text from public.credit_card_details d
  join public.accounts a on a.id = d.account_id
  where d.household_id = p_household_id and a.kind <> 'credit_card'
  union all
  select 'INV-8e', s.id::text from public.card_statements s
  join public.credit_card_details d on d.account_id = s.account_id
  where s.household_id = p_household_id and private.card_slot(d.cutoff_day, s.cutoff_date) is null
  union all
  select 'INV-8f', ip.id::text from public.installment_plans ip
  where ip.household_id = p_household_id and ip.status = 'closed'
    and coalesce((select sum(n.total_amount) from public.installment_plans n
                  where n.replaces_plan_id = ip.id and n.status <> 'cancelled'), 0)
        <> ip.total_amount - ip.installment_amount * ip.billed_installments - ip.absorbed_amount
  union all
  select 'INV-8g', ip.id::text from public.installment_plans ip
  where ip.household_id = p_household_id and ip.status = 'closed'
    and (select count(*) from public.transactions t where t.closes_plan_id = ip.id and t.status = 'posted')
        <> case when ip.close_reason = 'restructure' then 0 else 1 end
  union all
  select 'INV-8g', t.id::text from public.transactions t
  join public.installment_plans ip on ip.id = t.closes_plan_id
  where t.household_id = p_household_id and t.status = 'posted' and ip.status = 'active'
  union all
  select 'INV-8h', b.id::text from public.transactions b
  where b.household_id = p_household_id
    and exists (select 1 from public.transactions r where r.refund_of_transaction_id = b.id and r.status = 'posted')
    and (b.status <> 'posted'
         or (select sum(r.amount) from public.transactions r where r.refund_of_transaction_id = b.id and r.status = 'posted') > b.amount
         or exists (select 1 from public.transactions r
                    where r.refund_of_transaction_id = b.id and r.status = 'posted' and r.account_id <> b.account_id))
  union all
  select 'INV-8i', coalesce(ip.origin_plan_id, ip.id)::text from public.installment_plans ip
  where ip.household_id = p_household_id and ip.status = 'active'
  group by coalesce(ip.origin_plan_id, ip.id)
  having count(*) > 1;
$$;

-- ---------------------------------------------------------------------
-- 6. Acuerdos: perdonar lo que falta (D40)
-- ---------------------------------------------------------------------

-- Un pago del acuerdo va de quien debe a quien cobra; el perdón, entre
-- los saldos de las dos personas.
create or replace function private.agreement_link_ok(p_agreement_id uuid, p_type text, p_account_id uuid, p_to_account_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.financial_agreements g
    join public.accounts a on a.id = p_account_id and a.owner_id = g.debtor_owner_id
    join public.accounts b on b.id = p_to_account_id and b.owner_id = g.creditor_owner_id
    where g.id = p_agreement_id
      and (p_type = 'settlement'
           or (p_type = 'forgiveness' and a.kind = 'owner_balance' and b.kind = 'owner_balance'
               and a.counterpart_owner_id = b.owner_id and b.counterpart_owner_id = a.owner_id)));
$$;

alter function private.agreement_summary(uuid, date, uuid) rename to agreement_summary_3b;

-- Resumen de un acuerdo (3B) más lo perdonado. paid: solo lo pagado (sin
-- lo perdonado). display_status 'forgiven': se cumplió porque quien cobra
-- perdonó lo que faltaba.
create function private.agreement_summary(p_agreement_id uuid, p_today date, p_member_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  s jsonb := private.agreement_summary_3b(p_agreement_id, p_today, p_member_id);
  v_forgiven numeric;
  v_creditor_member uuid;
begin
  select coalesce(sum(t.amount), 0) into v_forgiven
  from public.transactions t
  where t.agreement_id = p_agreement_id and t.type = 'forgiveness' and t.status = 'posted';
  select o.member_id into v_creditor_member
  from public.financial_agreements g join public.economic_owners o on o.id = g.creditor_owner_id
  where g.id = p_agreement_id;

  return s || jsonb_build_object(
    'paid', ((s ->> 'paid')::numeric - v_forgiven)::numeric(14, 2),
    'forgiven', v_forgiven::numeric(14, 2),
    'display_status', case when s ->> 'display_status' = 'fulfilled' and v_forgiven > 0 then 'forgiven'
                           else s ->> 'display_status' end,
    'can_forgive', p_member_id = v_creditor_member and s ->> 'status' = 'accepted'
                   and s -> 'pending' = 'null'::jsonb and (s ->> 'remaining')::numeric > 0);
end;
$$;

-- Exportación de acuerdos (3B) con el tipo de cada movimiento.
create or replace function private.agreements_export(p_member_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', g.id,
    'status', g.status,
    'debtor', od.display_name,
    'creditor', oc.display_name,
    'created_at', g.created_at,
    'terms', (select coalesce(jsonb_agg(private.agreement_terms_json(t) order by t.version_no), '[]'::jsonb)
              from public.agreement_terms t where t.agreement_id = g.id),
    'events', (select coalesce(jsonb_agg(jsonb_build_object(
                 'event_type', e.event_type, 'terms_id', e.terms_id, 'transaction_id', e.transaction_id,
                 'transaction_version', e.transaction_version, 'actor', ap.display_name, 'note', e.note,
                 'created_at', e.created_at) order by e.seq), '[]'::jsonb)
               from public.agreement_events e
               join public.household_members am on am.id = e.actor_member_id
               join public.profiles ap on ap.id = am.user_id
               where e.agreement_id = g.id),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object(
                   'transaction_id', t.id, 'type', t.type, 'operation_date', t.operation_date, 'amount', t.amount,
                   'status', t.status, 'confirmation', case when t.status = 'posted' then private.payment_confirmation(t) end)
                   order by t.operation_date, t.created_at), '[]'::jsonb)
                 from public.transactions t where t.agreement_id = g.id)
  ) order by g.created_at), '[]'::jsonb)
  from public.financial_agreements g
  join public.economic_owners od on od.id = g.debtor_owner_id
  join public.economic_owners oc on oc.id = g.creditor_owner_id
  where p_member_id in (od.member_id, oc.member_id);
$$;

-- Detalle de un acuerdo (3B) con el tipo de cada movimiento.
create or replace function public.agreement_detail(p_agreement_id uuid, p_as_of date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_today date;
begin
  select g.household_id into v_household from public.financial_agreements g where g.id = p_agreement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_today := coalesce(p_as_of, private.today_mx());

  return private.agreement_summary(p_agreement_id, v_today, v_me.id) || jsonb_build_object(
    'versions', (select coalesce(jsonb_agg(private.agreement_terms_json(t) order by t.version_no desc), '[]'::jsonb)
                 from public.agreement_terms t where t.agreement_id = p_agreement_id),
    'events', (select coalesce(jsonb_agg(jsonb_build_object(
                 'id', e.id, 'event_type', e.event_type, 'terms_id', e.terms_id, 'version_no', t.version_no,
                 'change_kind', t.change_kind, 'transaction_id', e.transaction_id,
                 'actor_member_id', e.actor_member_id, 'note', e.note, 'created_at', e.created_at)
                 order by e.seq desc), '[]'::jsonb)
               from public.agreement_events e
               left join public.agreement_terms t on t.id = e.terms_id
               where e.agreement_id = p_agreement_id),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object(
                   'transaction_id', x.id, 'type', x.type, 'version', x.version, 'operation_date', x.operation_date,
                   'amount', x.amount, 'status', x.status, 'account_id', x.account_id, 'to_account_id', x.to_account_id,
                   'recorded_by', x.recorded_by, 'recorded_at', x.recorded_at,
                   'confirmation', case when x.status = 'posted' then private.payment_confirmation(x) end,
                   'confirmation_note', (select e.note from public.agreement_events e
                                         where e.transaction_id = x.id and e.transaction_version = x.version
                                         order by e.seq desc limit 1))
                   order by x.operation_date desc, x.created_at desc), '[]'::jsonb)
                 from public.transactions x where x.agreement_id = p_agreement_id),
    'installments', (select coalesce(jsonb_agg(jsonb_build_object(
                       'seq', i.seq, 'due_date', i.due_date, 'expected_amount', i.expected_amount,
                       'confirmed_amount', i.confirmed_amount, 'pending_amount', i.pending_amount,
                       'status', i.status, 'is_overdue', i.status in ('pending', 'partial') and i.due_date < v_today)
                       order by i.seq), '[]'::jsonb)
                     from private.agreement_installments(v_household, v_today + 3660, p_agreement_id) i
                     where i.seq <= 120));
end;
$$;

-- ---------------------------------------------------------------------
-- 7. Ahorro común: las devoluciones bajan sus gastos (D39)
-- ---------------------------------------------------------------------

create or replace function public.shared_savings_history(p_household_id uuid, p_months integer default 12)
returns table (
  month_start     date,
  closing_balance numeric,
  contributions   jsonb,
  withdrawals     jsonb,
  income          numeric,
  expenses        numeric
)
language sql
stable
security invoker
set search_path = ''
as $$
  with months as (
    select (date_trunc('month', (now() at time zone 'America/Mexico_City'))::date - make_interval(months => g))::date as m
    from generate_series(0, greatest(1, least(coalesce(p_months, 12), 60)) - 1) as g
  ),
  shared_accounts as (
    select a.id from public.accounts a
    join public.economic_owners o on o.id = a.owner_id
    where a.household_id = p_household_id and o.kind = 'shared' and a.kind in ('cash', 'checking', 'savings')
  ),
  shared_entries as (
    select e.amount, t.operation_date
    from public.transaction_entries e
    join public.transactions t on t.id = e.transaction_id
    where e.household_id = p_household_id and t.status = 'posted'
      and e.account_id in (select id from shared_accounts)
  ),
  moves as (
    select t.type, t.amount, date_trunc('month', t.operation_date)::date as m,
           fa.owner_id as from_owner, ta.owner_id as to_owner, t.account_id
    from public.transactions t
    join public.accounts fa on fa.id = t.account_id
    left join public.accounts ta on ta.id = t.to_account_id
    where t.household_id = p_household_id and t.status = 'posted'
  )
  select
    m.m,
    coalesce((select sum(s.amount) from shared_entries s where s.operation_date < (m.m + interval '1 month')::date), 0)::numeric(14, 2),
    coalesce((select jsonb_object_agg(x.owner_id, x.total) from (
               select v.from_owner as owner_id, sum(v.amount)::numeric(14, 2) as total from moves v
               where v.m = m.m and v.type = 'owner_contribution' group by v.from_owner) x), '{}'::jsonb),
    coalesce((select jsonb_object_agg(x.owner_id, x.total) from (
               select v.to_owner as owner_id, sum(v.amount)::numeric(14, 2) as total from moves v
               where v.m = m.m and v.type = 'owner_withdrawal' group by v.to_owner) x), '{}'::jsonb),
    coalesce((select sum(v.amount) from moves v
              where v.m = m.m and v.type = 'income' and v.account_id in (select id from shared_accounts)), 0)::numeric(14, 2),
    coalesce((select sum(case when v.type = 'refund' then -v.amount else v.amount end) from moves v
              where v.m = m.m and v.type in ('expense', 'refund') and v.account_id in (select id from shared_accounts)), 0)::numeric(14, 2)
  from months m
  order by m.m;
$$;

-- ---------------------------------------------------------------------
-- 8. RPC
-- ---------------------------------------------------------------------

-- Adelantar mensualidades o liquidar un MSI (D37): un pago a la tarjeta
-- marcado como adelanto del plan. p_remaining_installments: las que dice
-- el banco que faltan (no se pide si el pago liquida el plan).
create function public.advance_installment_plan(
  p_request_id uuid,
  p_plan_id uuid,
  p_expected_version integer,
  p_from_account_id uuid,
  p_operation_date date,
  p_amount numeric,
  p_remaining_installments integer default null,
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
  v_plan public.installment_plans;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_type text;
  v_change jsonb;
  v_tx uuid;
begin
  perform private.require_uid();
  select ip.household_id into v_household from public.installment_plans ip where ip.id = p_plan_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'advance_installment_plan', jsonb_build_object(
    'plan_id', p_plan_id, 'expected_version', p_expected_version, 'from_account_id', p_from_account_id,
    'operation_date', p_operation_date, 'amount', p_amount, 'remaining_installments', p_remaining_installments,
    'description', v_desc), v_household);
  if v_replay is not null then return v_replay; end if;

  if char_length(v_desc) > 120 then perform private.fail('invalid_input', 'text'); end if;
  select * into v_plan from public.installment_plans ip where ip.id = p_plan_id;
  v_type := private.prepare_capture(v_me, 'transfer', p_amount, p_operation_date, p_from_account_id,
                                    v_plan.account_id, null, null, true);
  if v_type <> 'card_payment' then perform private.fail('invalid_account', 'kind'); end if;

  v_change := private.change_installment_plan(v_me, p_plan_id, p_expected_version, p_operation_date, p_amount,
                                              'advance', p_remaining_installments);

  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   description, recorded_by, updated_by, request_id, closes_plan_id)
  values (v_household, 'card_payment', p_operation_date, p_amount, p_from_account_id, v_plan.account_id,
          coalesce(v_desc, left('Adelanto MSI: ' || v_plan.description, 120)), v_me.id, v_me.id, p_request_id, p_plan_id)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  return private.idem_finish(p_request_id, v_change || jsonb_build_object('transaction_id', v_tx));
end;
$$;

-- Reestructurar un MSI: lo que falta pasa a un plan nuevo con las
-- mensualidades que diga el banco. No mueve dinero.
create function public.restructure_installment_plan(
  p_request_id uuid,
  p_plan_id uuid,
  p_expected_version integer,
  p_operation_date date,
  p_remaining_installments integer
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
begin
  perform private.require_uid();
  select ip.household_id into v_household from public.installment_plans ip where ip.id = p_plan_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'restructure_installment_plan', jsonb_build_object(
    'plan_id', p_plan_id, 'expected_version', p_expected_version, 'operation_date', p_operation_date,
    'remaining_installments', p_remaining_installments), v_household);
  if v_replay is not null then return v_replay; end if;

  return private.idem_finish(p_request_id, private.change_installment_plan(
    v_me, p_plan_id, p_expected_version, p_operation_date, 0, 'restructure', p_remaining_installments));
end;
$$;

-- Devolución o cancelación de una compra (D38, D39). Si la compra es a
-- meses y aún faltan mensualidades, p_remaining_installments son las que
-- dice el banco que quedan (no se pide si la devolución cubre lo que falta).
create function public.record_refund(
  p_request_id uuid,
  p_transaction_id uuid,
  p_operation_date date,
  p_amount numeric,
  p_remaining_installments integer default null,
  p_description text default null,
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
  v_buy public.transactions;
  v_acc public.accounts;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_refunded numeric;
  v_active uuid;
  v_change jsonb;
  v_tx uuid;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.transactions t where t.id = p_transaction_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'record_refund', jsonb_build_object(
    'transaction_id', p_transaction_id, 'operation_date', p_operation_date, 'amount', p_amount,
    'remaining_installments', p_remaining_installments, 'description', v_desc, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_buy from public.transactions t where t.id = p_transaction_id for update;
  if v_buy.status <> 'posted' then perform private.fail('transaction_void'); end if;
  if v_buy.type <> 'expense' or v_buy.debt_id is not null then perform private.fail('invalid_input', 'refund'); end if;
  select * into v_acc from public.accounts a where a.id = v_buy.account_id;
  if not private.can_act_for_owner(v_household, v_me.id, v_acc.owner_id) then perform private.fail('forbidden'); end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;
  if char_length(v_desc) > 120 or char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'text'); end if;
  if not private.valid_money(p_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_operation_date is null or p_operation_date < v_buy.operation_date or p_operation_date > private.today_mx() then
    perform private.fail('invalid_input', 'operation_date');
  end if;

  select coalesce(sum(r.amount), 0) into v_refunded
  from public.transactions r where r.refund_of_transaction_id = v_buy.id and r.status = 'posted';
  if v_refunded + p_amount > v_buy.amount then perform private.fail('refund_exceeded'); end if;

  -- Compra a meses: la devolución baja lo que falta del plan vigente.
  if v_buy.installment_plan_id is not null then
    select ip.id into v_active from public.installment_plans ip
    where (ip.id = v_buy.installment_plan_id or ip.origin_plan_id = v_buy.installment_plan_id)
      and ip.status = 'active';
    if v_active is not null then
      v_change := private.change_installment_plan(v_me, v_active, null, p_operation_date, p_amount,
                                                  'refund', p_remaining_installments);
    end if;
  end if;

  insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                   description, notes, recorded_by, updated_by, request_id,
                                   refund_of_transaction_id, closes_plan_id)
  values (v_household, 'refund', p_operation_date, p_amount, v_buy.account_id, v_buy.category_id,
          coalesce(v_desc, left('Devolución: ' || coalesce(v_buy.description, 'compra'), 120)), v_notes,
          v_me.id, v_me.id, p_request_id, v_buy.id, case when v_change is not null then v_active end)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tx, 'type', 'refund', 'version', 1,
    'refunded', (v_refunded + p_amount)::numeric(14, 2),
    'plan', v_change));
end;
$$;

-- Perdonar lo que falta de un acuerdo (D40). Solo quien cobra.
create function public.forgive_agreement(
  p_request_id uuid,
  p_agreement_id uuid,
  p_expected_version integer,
  p_operation_date date default null,
  p_note text default null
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
  g public.financial_agreements;
  c public.agreement_terms;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_date date := coalesce(p_operation_date, private.today_mx());
  v_left numeric;
  v_pair uuid[];
  v_tx uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.financial_agreements x where x.id = p_agreement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'forgive_agreement', jsonb_build_object(
    'agreement_id', p_agreement_id, 'expected_version', p_expected_version, 'operation_date', v_date,
    'note', v_note), v_household);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_agreement(v_me, p_agreement_id, p_expected_version);
  if v_me.id is distinct from (select o.member_id from public.economic_owners o where o.id = g.creditor_owner_id) then
    perform private.fail('forbidden');
  end if;
  if g.status <> 'accepted' then perform private.fail('agreement_state'); end if;
  if g.pending_terms_id is not null then perform private.fail('agreement_pending'); end if;
  if char_length(v_note) > 1000 then perform private.fail('invalid_input', 'note'); end if;
  if v_date < date '2000-01-01' or v_date > private.today_mx() then
    perform private.fail('invalid_input', 'operation_date');
  end if;
  select * into c from public.agreement_terms t where t.id = g.current_terms_id;
  v_left := c.amount - private.agreement_paid(g.id);
  if v_left <= 0 then perform private.fail('agreement_state'); end if;

  v_pair := private.ensure_owner_balance_pair(v_household, g.debtor_owner_id, g.creditor_owner_id);
  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   description, notes, recorded_by, updated_by, request_id, agreement_id)
  values (v_household, 'forgiveness', v_date, v_left, v_pair[1], v_pair[2],
          left('Perdonó lo que faltaba: ' || c.concept, 120), v_note, v_me.id, v_me.id, p_request_id, g.id)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  update public.financial_agreements set version = version + 1 where id = g.id;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'transaction_id', v_tx, 'agreement_id', g.id, 'forgiven', v_left::numeric(14, 2)));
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
  public.forgive_agreement(uuid, uuid, integer, date, text)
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
