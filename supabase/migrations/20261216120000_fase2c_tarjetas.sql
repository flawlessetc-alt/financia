-- =====================================================================
-- FINANCIA · Fase 2 · Entrega 2C · Tarjetas de crédito y MSI
--
-- Referencias: docs/PLAN_FASE_2.md (2C), docs/PROPUESTA_ARQUITECTURA_FINANCIA.md
-- (C.3 credit_card_details / card_cycles / installment_plans, C.6 INV-8,
-- E.13, F.1, G.1–G.4) y docs/DECISIONES.md (D5, D6, D8, D21, D23, D28–D30).
--
-- Reglas clave:
--   * Los ciclos de corte se CALCULAN a partir del día de corte, como las
--     fechas de los programados (2B). Solo se guarda una fila cuando se
--     captura un estado de cuenta (card_statements). Su fecha de corte real
--     puede diferir hasta 10 días de la teórica y la reemplaza.
--   * Un solo compromiso por ciclo (G.2):
--       con estado de cuenta  → pago para no generar intereses − pagos
--       sin estado de cuenta  → compras regulares + mensualidades MSI − pagos
--     "Compras regulares" = cargos a la tarjeta SIN plan MSI (INV-8).
--   * Pagos: primero al estado de cuenta más antiguo pendiente, luego a los
--     ciclos cerrados sin estado de cuenta y al ciclo donde cae el pago. Lo
--     que sobra no reduce mensualidades futuras (D29). Los pagos hechos antes
--     de un corte con estado de cuenta ya vienen reflejados en él.
--   * Lo que falta de un estado de cuenta queda vencido en su corte (D28)
--     hasta que se captura el siguiente estado de cuenta, que lo incluye.
--   * La compra a MSI es un gasto completo en su fecha (D6); sus
--     mensualidades empiezan en el corte del ciclo de la compra.
--     Anularla cancela el plan (TC-13). Importe, fecha y tarjeta no se
--     editan (D30).
--   * El crédito sin usar nunca es disponible (D5): solo se informa.
--   * Toda escritura por RPC idempotente; identidad desde auth.uid().
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------

create table public.credit_card_details (
  id           uuid primary key default gen_random_uuid(),
  account_id   uuid not null unique,
  household_id uuid not null references public.households (id),
  cutoff_day   smallint not null check (cutoff_day between 1 and 31),
  due_rule     text not null check (due_rule in ('days_after_cutoff', 'fixed_day')),
  due_value    smallint not null,
  credit_limit numeric(14, 2) check (credit_limit is null or credit_limit > 0),
  starts_on    date not null,
  created_by   uuid not null,
  updated_by   uuid not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, account_id),
  foreign key (household_id, account_id) references public.accounts (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  foreign key (household_id, updated_by) references public.household_members (household_id, id),
  check ((due_rule = 'days_after_cutoff' and due_value between 1 and 60)
      or (due_rule = 'fixed_day' and due_value between 1 and 31))
);
comment on table public.credit_card_details is 'Datos de corte de una tarjeta de crédito (G.1). Los ciclos se calculan a partir de cutoff_day.';
comment on column public.credit_card_details.due_rule is 'Fecha límite: días después del corte, o un día fijo (el primero después del corte).';
comment on column public.credit_card_details.credit_limit is 'Informativo: el crédito sin usar nunca cuenta como disponible (D5).';
comment on column public.credit_card_details.starts_on is 'Desde cuándo se siguen sus ciclos en la app.';

create table public.card_statements (
  id                      uuid primary key default gen_random_uuid(),
  household_id            uuid not null references public.households (id),
  account_id              uuid not null,
  cutoff_date             date not null,
  due_date                date not null,
  no_interest_payment     numeric(14, 2) not null check (no_interest_payment >= 0),
  minimum_payment         numeric(14, 2) check (minimum_payment is null or minimum_payment >= 0),
  statement_balance       numeric(14, 2),
  interest_transaction_id uuid,
  created_by              uuid not null,
  updated_by              uuid not null,
  created_at              timestamptz not null default now(),
  updated_at              timestamptz not null default now(),
  version                 integer not null default 1,
  unique (household_id, id),
  unique (account_id, cutoff_date),
  foreign key (household_id, account_id) references public.credit_card_details (household_id, account_id),
  foreign key (household_id, interest_transaction_id) references public.transactions (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  foreign key (household_id, updated_by) references public.household_members (household_id, id),
  check (due_date > cutoff_date and due_date <= cutoff_date + 60)
);
comment on table public.card_statements is 'Estado de cuenta de un ciclo (G.2): su cifra reemplaza la estimación del ciclo. Los ciclos sin estado de cuenta se calculan.';
comment on column public.card_statements.no_interest_payment is 'Pago para no generar intereses: el compromiso del ciclo.';
comment on column public.card_statements.interest_transaction_id is 'Gasto "Intereses y comisiones" registrado con este estado de cuenta (D8).';

create table public.installment_plans (
  id                      uuid primary key default gen_random_uuid(),
  household_id            uuid not null references public.households (id),
  account_id              uuid not null,
  description             text not null check (char_length(btrim(description)) between 1 and 120),
  total_amount            numeric(14, 2) not null check (total_amount > 0),
  installments_count      smallint not null check (installments_count between 1 and 60),
  installment_amount      numeric(14, 2) generated always as (trunc(total_amount / installments_count, 2)) stored,
  last_installment_amount numeric(14, 2) generated always as
                            (total_amount - trunc(total_amount / installments_count, 2) * (installments_count - 1)) stored,
  first_cutoff_date       date not null,
  is_existing             boolean not null default false,
  status                  text not null default 'active' check (status in ('active', 'cancelled')),
  cancelled_at            timestamptz,
  created_by              uuid not null,
  created_at              timestamptz not null default now(),
  updated_at              timestamptz not null default now(),
  version                 integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, account_id) references public.credit_card_details (household_id, account_id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  check ((status = 'cancelled') = (cancelled_at is not null)),
  check (is_existing or installments_count >= 2),
  check (trunc(total_amount / installments_count, 2) > 0)
);
create index installment_plans_account_idx on public.installment_plans (account_id) where status = 'active';
comment on table public.installment_plans is 'Compra a meses sin intereses (D6, D21). Las mensualidades se calculan por ciclo; la última absorbe el redondeo (TC-09).';
comment on column public.installment_plans.first_cutoff_date is 'Corte de la primera mensualidad (o de la primera restante, si ya existía).';
comment on column public.installment_plans.is_existing is 'MSI que ya existía al empezar a usar la app: installments_count = mensualidades restantes.';

alter table public.transactions add column installment_plan_id uuid;
alter table public.transactions
  add constraint transactions_installment_plan_fk
  foreign key (household_id, installment_plan_id) references public.installment_plans (household_id, id);
create unique index transactions_installment_plan_uidx on public.transactions (installment_plan_id) where installment_plan_id is not null;
comment on column public.transactions.installment_plan_id is 'Plan MSI de esta compra (o saldo inicial de un MSI que ya existía). No cuenta como compra regular del ciclo (INV-8).';

-- ---------------------------------------------------------------------
-- 2. Fechas de corte y ciclos
-- ---------------------------------------------------------------------

-- Corte teórico del mes de p_month: el día de corte, o el último día si el
-- mes no lo tiene (TC-12).
create function private.card_nominal_cutoff(p_day integer, p_month date)
returns date
language sql
immutable
set search_path = ''
as $$
  select date_trunc('month', p_month::timestamp)::date
       + (least(p_day, extract(day from private.month_end(p_month))::int) - 1);
$$;

-- Corte teórico al que pertenece una fecha de corte real (±10 días), o nulo.
create function private.card_slot(p_day integer, p_date date)
returns date
language sql
immutable
set search_path = ''
as $$
  select n from (
    select private.card_nominal_cutoff(p_day, (p_date + make_interval(months => k))::date) as n
    from generate_series(-1, 1) k
  ) x
  where abs(n - p_date) <= 10
  order by abs(n - p_date)
  limit 1;
$$;

-- Fecha límite según la regla de la tarjeta.
create function private.card_rule_due_date(p_rule text, p_value integer, p_cutoff date)
returns date
language sql
immutable
set search_path = ''
as $$
  select case
    when p_rule = 'days_after_cutoff' then p_cutoff + p_value
    when private.card_nominal_cutoff(p_value, p_cutoff) > p_cutoff then private.card_nominal_cutoff(p_value, p_cutoff)
    else private.card_nominal_cutoff(p_value, (p_cutoff + interval '1 month')::date)
  end;
$$;

-- Ciclos de una tarjeta desde el primero que se sigue hasta el que contiene
-- p_until. Cada ciclo va del corte anterior + 1 a su corte.
create function private.card_cycle_list(p_account_id uuid, p_until date)
returns table (
  idx                 integer,
  period_start        date,
  cutoff_date         date,
  due_date            date,
  statement_id        uuid,
  no_interest_payment numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  d public.credit_card_details;
  v_first date;
  v_from timestamp;
  v_to timestamp;
begin
  select * into d from public.credit_card_details x where x.account_id = p_account_id;
  if not found then
    return;
  end if;
  select least(d.starts_on, min(s.cutoff_date)) into v_first
  from public.card_statements s where s.account_id = p_account_id;
  v_first := coalesce(v_first, d.starts_on);
  v_from := date_trunc('month', v_first::timestamp) - interval '2 months';
  v_to := date_trunc('month', greatest(p_until, d.starts_on)::timestamp) + interval '2 months';

  return query
  with slots as (
    select g::date as m, private.card_nominal_cutoff(d.cutoff_day, g::date) as nominal
    from generate_series(v_from, v_to, interval '1 month') g
  ),
  actual as (
    select sl.m, st.id as sid, st.no_interest_payment as nip, st.due_date as st_due,
           coalesce(st.cutoff_date, sl.nominal) as cutoff
    from slots sl
    left join public.card_statements st
      on st.account_id = p_account_id and private.card_slot(d.cutoff_day, st.cutoff_date) = sl.nominal
  ),
  seq as (
    select a.*, lag(a.cutoff) over (order by a.m) as prev_cutoff from actual a
  ),
  bounds as (
    select (select min(s.m) from seq s
            where s.prev_cutoff is not null and (s.sid is not null or s.cutoff >= d.starts_on)) as first_m,
           (select min(s.m) from seq s where s.cutoff >= p_until) as last_m
  )
  select (row_number() over (order by s.m))::integer,
         s.prev_cutoff + 1,
         s.cutoff,
         coalesce(s.st_due, private.card_rule_due_date(d.due_rule, d.due_value, s.cutoff)),
         s.sid,
         s.nip
  from seq s, bounds b
  where s.m >= b.first_m and s.m <= greatest(b.last_m, b.first_m)
  order by s.m;
end;
$$;

-- Corte del ciclo que contiene una fecha (nulo si es anterior al primero).
create function private.card_cycle_cutoff(p_account_id uuid, p_date date)
returns date
language sql
stable
security definer
set search_path = ''
as $$
  select c.cutoff_date from private.card_cycle_list(p_account_id, p_date) c
  where c.period_start <= p_date and p_date <= c.cutoff_date;
$$;

-- Estado de cada ciclo hasta el que contiene p_until (G.2, D28, D29).
--   status: superseded (incluido en un estado de cuenta posterior) · future ·
--           open · paid · overdue · statement (con estado de cuenta, por
--           pagar) · closed (cerrado sin estado de cuenta, por pagar)
create function private.card_cycle_rows(p_account_id uuid, p_until date, p_as_of date)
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

  -- Mensualidades MSI de los planes activos, en ciclos consecutivos.
  for pl in
    select ip.first_cutoff_date, ip.installments_count, ip.installment_amount, ip.last_installment_amount
    from public.installment_plans ip
    where ip.account_id = p_account_id and ip.status = 'active'
  loop
    v_i0 := null;
    for i in 1 .. v_n loop
      if v_cut[i] >= pl.first_cutoff_date - 10 then
        v_i0 := i;
        exit;
      end if;
    end loop;
    continue when v_i0 is null;
    for k in 0 .. pl.installments_count - 1 loop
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

  -- Pagos (y saldos a favor), en orden de fecha.
  for p in
    select t.operation_date as d, e.amount as amt
    from public.transaction_entries e
    join public.transactions t on t.id = e.transaction_id
    where e.account_id = p_account_id and e.amount > 0 and t.status = 'posted'
    order by t.operation_date, t.created_at, t.id
  loop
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

-- Compromisos de tarjeta de los titulares de una vista con fecha límite
-- hasta p_until (incluye vencidos, D23/D28).
create function private.view_card_commitments(p_household_id uuid, p_owners uuid[], p_until date, p_as_of date)
returns table (
  account_id       uuid,
  title            text,
  owner_id         uuid,
  cutoff_date      date,
  due_date         date,
  amount_due       numeric,
  payments_applied numeric,
  pending          numeric,
  status           text,
  is_estimate      boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select a.id, a.name, a.owner_id, r.cutoff_date, r.due_date, r.amount_due, r.payments_applied, r.pending,
         r.status, r.is_estimate
  from public.accounts a
  join public.credit_card_details d on d.account_id = a.id
  cross join lateral private.card_cycle_rows(a.id, p_until, p_as_of) r
  where a.household_id = p_household_id and a.owner_id = any (p_owners)
    and r.pending > 0 and r.due_date <= p_until;
$$;

-- ---------------------------------------------------------------------
-- 3. Cálculos de solo lectura
-- ---------------------------------------------------------------------

-- Disponible (F.1): misma función de 2B más los compromisos de tarjeta
-- (G.2) y el crédito sin usar, que solo se informa (D5).
create or replace function public.availability(
  p_household_id uuid,
  p_view text,
  p_owner_id uuid default null,
  p_as_of date default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_today date;
  v_owners uuid[];
  v_horizon date;
  v_reason text;
  v_real numeric;
  v_allocated numeric;
  v_committed numeric;
  v_overdue numeric;
  v_card numeric;
  v_card_overdue numeric;
  v_income numeric;
  v_unknown integer;
  v_receivable numeric;
  v_payable numeric;
  v_debts numeric;
  v_unused numeric;
  v_next jsonb;
  v_items jsonb;
begin
  v_me := private.require_active_member(p_household_id);
  v_today := coalesce(p_as_of, private.today_mx());
  v_owners := private.view_owners(p_household_id, p_view, p_owner_id);

  -- Horizonte (D4, D4b)
  if p_view = 'member' then
    select min(o.due_date) into v_horizon
    from private.view_occurrences(p_household_id, v_owners, v_today + 366) o
    where o.direction = 'inflow' and o.due_date >= v_today;
    if v_horizon is null then
      v_horizon := private.fortnight_end(v_today);
      v_reason := 'no_income';
    else
      v_reason := 'next_income';
    end if;
  else
    v_horizon := private.month_end(v_today);
    v_reason := 'end_of_month';
  end if;

  -- Tienes
  select coalesce(sum(b.balance), 0) into v_real
  from public.account_balances b
  where b.account_id in (select private.view_money_accounts(p_household_id, p_view, v_owners));

  -- Apartado (solo los que no cuentan como disponibles, D7)
  select coalesce(sum(al.amount), 0) into v_allocated
  from public.allocations al
  where al.household_id = p_household_id and al.released_at is null and not al.counts_as_available
    and al.account_id in (select private.view_money_accounts(p_household_id, p_view, v_owners));

  -- Comprometido hasta el horizonte (incluye vencidos, D23)
  select coalesce(sum(o.pending_amount), 0),
         coalesce(sum(o.pending_amount) filter (where o.due_date < v_today), 0),
         count(*) filter (where o.expected_amount is null)
    into v_committed, v_overdue, v_unknown
  from private.view_occurrences(p_household_id, v_owners, v_horizon) o
  where o.direction = 'outflow';

  -- Tarjetas: un compromiso por ciclo (G.2); lo vencido sigue contando (D28)
  select coalesce(sum(c.pending), 0), coalesce(sum(c.pending) filter (where c.due_date < v_today), 0)
    into v_card, v_card_overdue
  from private.view_card_commitments(p_household_id, v_owners, v_horizon, v_today) c;
  v_committed := v_committed + v_card;
  v_overdue := v_overdue + v_card_overdue;

  -- Ingresos esperados hasta el horizonte
  select coalesce(sum(o.pending_amount), 0) into v_income
  from private.view_occurrences(p_household_id, v_owners, v_horizon) o
  where o.direction = 'inflow';

  -- Te deben / debes (no cuentan como disponible, D23) y deudas.
  -- Los saldos entre titulares de la misma vista no cuentan (son internos).
  select coalesce(sum(b.balance) filter (where b.balance > 0 and a.kind in ('owner_balance', 'external_balance')), 0),
         coalesce(-sum(b.balance) filter (where b.balance < 0 and a.kind in ('owner_balance', 'external_balance')), 0),
         coalesce(-sum(b.balance) filter (where b.balance < 0 and a.kind in ('credit_card', 'loan')), 0)
    into v_receivable, v_payable, v_debts
  from public.accounts a
  join public.account_balances b on b.account_id = a.id
  where a.household_id = p_household_id and a.owner_id = any (v_owners)
    and not (a.kind = 'owner_balance' and a.counterpart_owner_id = any (v_owners));

  -- Crédito sin usar (D5, DSP-08): límite − lo que se debe. Nunca es disponible.
  select sum(greatest(d.credit_limit + least(b.balance, 0), 0)) into v_unused
  from public.accounts a
  join public.credit_card_details d on d.account_id = a.id
  join public.account_balances b on b.account_id = a.id
  where a.household_id = p_household_id and a.owner_id = any (v_owners)
    and a.archived_at is null and d.credit_limit is not null;

  -- Próximo ingreso (vista personal)
  if v_reason = 'next_income' then
    select jsonb_build_object(
             'date', v_horizon,
             'amount', coalesce(sum(o.pending_amount), 0),
             'unknown_amount', bool_or(o.expected_amount is null),
             'titles', jsonb_agg(o.title order by o.title))
      into v_next
    from private.view_occurrences(p_household_id, v_owners, v_horizon) o
    where o.direction = 'inflow' and o.due_date = v_horizon;
  end if;

  -- Detalle: lo pendiente hasta el horizonte, en orden de fecha
  select coalesce(jsonb_agg(x.j order by x.due_date, x.direction desc, x.title), '[]'::jsonb)
    into v_items
  from (
    select o.due_date, o.direction, o.title,
           jsonb_build_object(
             'item_id', o.item_id, 'due_date', o.due_date, 'direction', o.direction, 'purpose', o.purpose,
             'title', o.title, 'owner_id', o.owner_id, 'expected_amount', o.expected_amount,
             'confirmed_amount', o.confirmed_amount, 'pending_amount', o.pending_amount, 'status', o.status,
             'amount_is_estimate', o.amount_is_estimate, 'is_overdue', o.due_date < v_today) as j
    from private.view_occurrences(p_household_id, v_owners, v_horizon) o
    union all
    select c.due_date, 'outflow', c.title,
           jsonb_build_object(
             'item_id', c.account_id, 'due_date', c.due_date, 'direction', 'outflow', 'purpose', 'card_payment',
             'title', c.title, 'owner_id', c.owner_id, 'expected_amount', c.amount_due,
             'confirmed_amount', c.payments_applied, 'pending_amount', c.pending, 'status', c.status,
             'amount_is_estimate', c.is_estimate, 'is_overdue', c.due_date < v_today, 'cutoff_date', c.cutoff_date)
    from private.view_card_commitments(p_household_id, v_owners, v_horizon, v_today) c
  ) x;

  return jsonb_build_object(
    'view', p_view,
    'owner_ids', to_jsonb(v_owners),
    'as_of', v_today,
    'horizon', v_horizon,
    'horizon_reason', v_reason,
    'real', v_real::numeric(14, 2),
    'allocated', v_allocated::numeric(14, 2),
    'committed', v_committed::numeric(14, 2),
    'card_committed', v_card::numeric(14, 2),
    'overdue', v_overdue::numeric(14, 2),
    'unknown_amount_count', v_unknown,
    'available', (v_real - v_allocated - v_committed)::numeric(14, 2),
    'expected_income', v_income::numeric(14, 2),
    'projected_at_horizon', (v_real - v_allocated + v_income - v_committed)::numeric(14, 2),
    'receivable', v_receivable::numeric(14, 2),
    'payable', v_payable::numeric(14, 2),
    'debts', v_debts::numeric(14, 2),
    'unused_credit', v_unused::numeric(14, 2),
    'next_income', v_next,
    'items', v_items
  );
end;
$$;

-- Proyectado a una fecha: misma función de 2B más los pagos de tarjeta.
create or replace function public.projected_balance(
  p_household_id uuid,
  p_view text,
  p_owner_id uuid,
  p_date date,
  p_as_of date default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_today date;
  v_owners uuid[];
  v_real numeric;
  v_allocated numeric;
  v_in numeric;
  v_out numeric;
  v_card numeric;
begin
  v_me := private.require_active_member(p_household_id);
  v_today := coalesce(p_as_of, private.today_mx());
  if p_date is null or p_date < v_today or p_date > v_today + 731 then
    perform private.fail('invalid_input', 'date');
  end if;
  v_owners := private.view_owners(p_household_id, p_view, p_owner_id);

  select coalesce(sum(b.balance), 0) into v_real
  from public.account_balances b
  where b.account_id in (select private.view_money_accounts(p_household_id, p_view, v_owners));

  select coalesce(sum(al.amount), 0) into v_allocated
  from public.allocations al
  where al.household_id = p_household_id and al.released_at is null and not al.counts_as_available
    and al.account_id in (select private.view_money_accounts(p_household_id, p_view, v_owners));

  select coalesce(sum(o.pending_amount) filter (where o.direction = 'inflow'), 0),
         coalesce(sum(o.pending_amount) filter (where o.direction = 'outflow'), 0)
    into v_in, v_out
  from private.view_occurrences(p_household_id, v_owners, p_date) o;

  select coalesce(sum(c.pending), 0) into v_card
  from private.view_card_commitments(p_household_id, v_owners, p_date, v_today) c;

  return jsonb_build_object(
    'date', p_date,
    'real', v_real::numeric(14, 2),
    'allocated', v_allocated::numeric(14, 2),
    'expected_income', v_in::numeric(14, 2),
    'outflows', (v_out + v_card)::numeric(14, 2),
    'card_payments', v_card::numeric(14, 2),
    'projected', (v_real - v_allocated + v_in - v_out - v_card)::numeric(14, 2),
    'is_estimate', true
  );
end;
$$;

-- Pagos de tarjeta de todo el espacio (D1) para Planeación e Inicio:
-- lo pendiente con fecha límite hasta p_until, más los cortes cerrados que
-- esperan su estado de cuenta.
create function public.card_commitments(p_household_id uuid, p_until date, p_as_of date default null)
returns table (
  account_id       uuid,
  card_name        text,
  owner_id         uuid,
  period_start     date,
  cutoff_date      date,
  due_date         date,
  amount_due       numeric,
  payments_applied numeric,
  pending          numeric,
  status           text,
  is_estimate      boolean,
  needs_statement  boolean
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
  if p_until is null or p_until < v_today - 31 or p_until > v_today + 731 then
    perform private.fail('invalid_input', 'date');
  end if;

  return query
  select a.id, a.name, a.owner_id, r.period_start, r.cutoff_date, r.due_date, r.amount_due, r.payments_applied,
         r.pending, r.status, r.is_estimate,
         (r.status in ('closed', 'overdue') and not r.has_statement)
  from public.accounts a
  join public.credit_card_details d on d.account_id = a.id
  cross join lateral private.card_cycle_rows(a.id, p_until, v_today) r
  where a.household_id = p_household_id and a.archived_at is null
    and ((r.pending > 0 and r.due_date <= p_until)
         or (r.status in ('closed', 'overdue') and not r.has_statement))
  order by r.due_date, a.name;
end;
$$;

-- Resumen de una tarjeta: datos, deuda, crédito sin usar, ciclos y MSI.
create function public.card_overview(p_account_id uuid, p_as_of date default null)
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

  -- MSI: mensualidades ya cortadas, restantes y siguiente corte.
  with cl as (
    select c.idx, c.cutoff_date from private.card_cycle_list(p_account_id, v_until) c
  ),
  plans as (
    select ip.*,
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
    join cl on cl.idx between pl.i0 and pl.i0 + pl.installments_count - 1
    group by pl.id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', pl.id, 'description', pl.description, 'total_amount', pl.total_amount,
           'installments_count', pl.installments_count, 'installment_amount', pl.installment_amount,
           'last_installment_amount', pl.last_installment_amount, 'first_cutoff_date', pl.first_cutoff_date,
           'is_existing', pl.is_existing, 'status', pl.status, 'version', pl.version,
           'transaction_id', (select t.id from public.transactions t where t.installment_plan_id = pl.id),
           'billed_count', coalesce(least(s.billed, pl.installments_count), 0),
           'remaining_count', pl.installments_count - coalesce(least(s.billed, pl.installments_count), 0),
           'remaining_amount', case
             when pl.status = 'cancelled' then 0
             when coalesce(s.billed, 0) >= pl.installments_count then 0
             else pl.total_amount - pl.installment_amount * coalesce(s.billed, 0)
           end,
           'next_cutoff', s.next_cutoff,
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
-- 4. Reglas de MSI en movimientos (INV-8, D30, TC-13)
-- ---------------------------------------------------------------------

-- Un movimiento enlazado a un plan MSI es la compra (gasto) o el saldo
-- inicial de un MSI que ya existía, en la tarjeta del plan. Su importe,
-- fecha y tarjeta no se editan (D30).
create function private.check_installment_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan public.installment_plans;
begin
  if tg_op = 'INSERT' then
    if new.installment_plan_id is null then
      return new;
    end if;
    select * into v_plan from public.installment_plans ip
    where ip.id = new.installment_plan_id and ip.household_id = new.household_id;
    if not found then perform private.fail('not_found'); end if;
    if v_plan.account_id <> new.account_id
       or not ((new.type = 'expense' and new.amount = v_plan.total_amount)
               or (new.type = 'opening_balance' and new.amount = -v_plan.total_amount)) then
      perform private.fail('invalid_account', 'installment');
    end if;
    return new;
  end if;

  if old.installment_plan_id is distinct from new.installment_plan_id then
    perform private.fail('installment_linked');
  end if;
  if new.installment_plan_id is not null and old.status = 'posted' and new.status = 'posted'
     and (new.amount, new.operation_date, new.account_id, new.to_account_id, new.type)
         is distinct from (old.amount, old.operation_date, old.account_id, old.to_account_id, old.type) then
    perform private.fail('installment_linked');
  end if;
  return new;
end;
$$;

-- Anular la compra MSI cancela el plan: desaparecen sus mensualidades (TC-13).
create function private.cancel_plan_on_void()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.installment_plan_id is not null and old.status = 'posted' and new.status = 'void' then
    update public.installment_plans
    set status = 'cancelled', cancelled_at = now(), version = version + 1
    where id = new.installment_plan_id and status = 'active';
  end if;
  return null;
end;
$$;

-- Revisión de tarjetas (pruebas y restauración de respaldos). INV-8:
--   8a plan sin exactamente un movimiento enlazado
--   8b movimiento enlazado de otra tarjeta, tipo o importe que su plan
--   8c plan activo con su movimiento anulado, o cancelado con él vigente
--   8d datos de tarjeta en una cuenta que no es tarjeta
--   8e estado de cuenta que no corresponde a ningún corte de la tarjeta
create function private.check_card_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-8a', ip.id::text from public.installment_plans ip
  where ip.household_id = p_household_id
    and (select count(*) from public.transactions t where t.installment_plan_id = ip.id) <> 1
  union all
  select 'INV-8b', t.id::text from public.transactions t
  join public.installment_plans ip on ip.id = t.installment_plan_id
  where t.household_id = p_household_id
    and (t.account_id <> ip.account_id
         or not ((t.type = 'expense' and t.amount = ip.total_amount)
                 or (t.type = 'opening_balance' and t.amount = -ip.total_amount)))
  union all
  select 'INV-8c', ip.id::text from public.installment_plans ip
  join public.transactions t on t.installment_plan_id = ip.id
  where ip.household_id = p_household_id and (ip.status = 'active') <> (t.status = 'posted')
  union all
  select 'INV-8d', d.account_id::text from public.credit_card_details d
  join public.accounts a on a.id = d.account_id
  where d.household_id = p_household_id and a.kind <> 'credit_card'
  union all
  select 'INV-8e', s.id::text from public.card_statements s
  join public.credit_card_details d on d.account_id = s.account_id
  where s.household_id = p_household_id and private.card_slot(d.cutoff_day, s.cutoff_date) is null;
$$;

-- ---------------------------------------------------------------------
-- 5. Triggers
-- ---------------------------------------------------------------------

create trigger check_installment_link
  before insert or update on public.transactions
  for each row execute function private.check_installment_link();

create trigger cancel_plan_on_void
  after update of status on public.transactions
  for each row execute function private.cancel_plan_on_void();

create trigger set_updated_at before update on public.credit_card_details for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.card_statements     for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.installment_plans   for each row execute function private.set_updated_at();

create trigger audit after insert or update or delete on public.credit_card_details for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.card_statements     for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.installment_plans   for each row execute function private.audit_row();

create trigger broadcast after insert or update or delete on public.credit_card_details for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.card_statements     for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.installment_plans   for each row execute function private.broadcast_change();

-- ---------------------------------------------------------------------
-- 6. Validación común
-- ---------------------------------------------------------------------

create function private.valid_money(p_amount numeric, p_allow_zero boolean)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_amount is not null and p_amount = round(p_amount, 2) and p_amount <= 999999999999.99
     and (p_amount > 0 or (p_allow_zero and p_amount = 0));
$$;

create function private.validate_card_rules(p_cutoff_day integer, p_due_rule text, p_due_value integer, p_credit_limit numeric)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_cutoff_day is null or p_cutoff_day not between 1 and 31 then
    perform private.fail('invalid_input', 'cutoff_day');
  end if;
  if p_due_rule is null or p_due_rule not in ('days_after_cutoff', 'fixed_day') or p_due_value is null
     or (p_due_rule = 'days_after_cutoff' and p_due_value not between 1 and 60)
     or (p_due_rule = 'fixed_day' and p_due_value not between 1 and 31) then
    perform private.fail('invalid_input', 'due_rule');
  end if;
  if p_credit_limit is not null and not private.valid_money(p_credit_limit, false) then
    perform private.fail('invalid_input', 'credit_limit');
  end if;
end;
$$;

-- Bloquea los datos de una tarjeta y comprueba que la persona puede actuar
-- por su titular (D2): la otra persona solo la ve.
create function private.lock_card(p_me public.household_members, p_account_id uuid)
returns public.credit_card_details
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_acc public.accounts;
  d public.credit_card_details;
begin
  select * into v_acc from public.accounts a
  where a.id = p_account_id and a.household_id = p_me.household_id;
  if not found then perform private.fail('not_found'); end if;
  select * into d from public.credit_card_details x where x.account_id = p_account_id for update;
  if not found then perform private.fail('invalid_account', 'not_card'); end if;
  if not private.can_act_for_owner(v_acc.household_id, p_me.id, v_acc.owner_id) then
    perform private.fail('forbidden');
  end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;
  return d;
end;
$$;

-- Saldo inicial (en lenguaje cotidiano: lo que debes) de una tarjeta.
create function private.card_opening(
  p_me public.household_members,
  p_account_id uuid,
  p_debt numeric,
  p_date date,
  p_description text,
  p_plan_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tx uuid;
begin
  perform private.prepare_capture(p_me, 'opening', -p_debt, p_date, p_account_id, null, null, null, true);
  insert into public.transactions (household_id, type, operation_date, amount, account_id, description,
                                   recorded_by, updated_by, request_id, installment_plan_id)
  values (p_me.household_id, 'opening_balance', p_date, -p_debt, p_account_id, left(p_description, 120),
          p_me.id, p_me.id, gen_random_uuid(), p_plan_id)
  returning id into v_tx;
  perform private.write_entries(v_tx);
  return v_tx;
end;
$$;

-- ---------------------------------------------------------------------
-- 7. RPC: tarjetas
-- ---------------------------------------------------------------------

-- Las tarjetas se crean con sus datos de corte (create_credit_card).
-- Misma función de 2A sin el tipo 'credit_card'.
create or replace function public.create_account(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_kind text,
  p_name text,
  p_opening_balance numeric default 0,
  p_opening_date date default null,
  p_is_liquid boolean default null,
  p_institution text default null,
  p_last4 text default null,
  p_counterparty_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_owner public.economic_owners;
  v_name text := btrim(coalesce(p_name, ''));
  v_institution text := nullif(btrim(coalesce(p_institution, '')), '');
  v_last4 text := nullif(btrim(coalesce(p_last4, '')), '');
  v_date date := coalesce(p_opening_date, private.today_mx());
  v_liquid boolean;
  v_account uuid;
  v_tx uuid;
  v_balance numeric;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_account', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'kind', p_kind, 'name', v_name,
    'opening_balance', p_opening_balance, 'opening_date', p_opening_date, 'is_liquid', p_is_liquid,
    'institution', v_institution, 'last4', v_last4, 'counterparty_id', p_counterparty_id), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if p_kind is null or p_kind not in ('cash', 'checking', 'savings', 'loan', 'external_balance') then
    perform private.fail('invalid_input', 'kind');
  end if;
  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if char_length(v_institution) > 60 then perform private.fail('invalid_input', 'institution'); end if;
  if v_last4 is not null and v_last4 !~ '^[0-9]{4}$' then perform private.fail('invalid_input', 'last4'); end if;

  select * into v_owner from public.economic_owners o where o.id = p_owner_id and o.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if v_owner.kind not in ('member', 'shared') or v_owner.status <> 'active' then
    perform private.fail('invalid_input', 'owner');
  end if;
  if not private.can_act_for_owner(p_household_id, v_me.id, v_owner.id) then
    perform private.fail('forbidden');
  end if;

  if p_kind = 'external_balance' then
    if p_counterparty_id is null or not exists (
      select 1 from public.counterparties c
      where c.id = p_counterparty_id and c.household_id = p_household_id and c.archived_at is null) then
      perform private.fail('invalid_input', 'counterparty_id');
    end if;
  elsif p_counterparty_id is not null then
    perform private.fail('invalid_input', 'counterparty_id');
  end if;

  if exists (
    select 1 from public.accounts a
    where a.household_id = p_household_id and a.owner_id = p_owner_id and a.archived_at is null
      and lower(btrim(a.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  v_liquid := case
    when p_kind in ('cash', 'checking') then true
    when p_kind = 'savings' then coalesce(p_is_liquid, false)
    else false
  end;

  insert into public.accounts (household_id, name, kind, owner_id, is_liquid, counterparty_id, institution, last4, created_by)
  values (p_household_id, v_name, p_kind, p_owner_id, v_liquid, p_counterparty_id, v_institution, v_last4, v_me.id)
  returning id into v_account;

  if coalesce(p_opening_balance, 0) <> 0 then
    v_balance := private.natural_to_balance(p_kind, p_opening_balance);
    perform private.prepare_capture(v_me, 'opening', v_balance, v_date, v_account, null, null, null, true);
    insert into public.transactions (household_id, type, operation_date, amount, account_id, description,
                                     recorded_by, updated_by, request_id)
    values (p_household_id, 'opening_balance', v_date, v_balance, v_account, 'Saldo inicial',
            v_me.id, v_me.id, p_request_id)
    returning id into v_tx;
    perform private.write_entries(v_tx);
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('account_id', v_account, 'opening_transaction_id', v_tx));
end;
$$;

-- Da de alta una tarjeta con su saldo al empezar, desglosado (G.1):
--   p_statement_amount   lo que falta pagar del último estado de cuenta
--                        (corte en p_statement_cutoff_date, por omisión el
--                        último corte hasta la fecha de alta)
--   p_current_purchases  compras del ciclo actual (sin MSI)
--   p_existing_plans     MSI vigentes: [{"description", "installment_amount",
--                        "remaining_installments"}] (TC-10)
create function public.create_credit_card(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_name text,
  p_cutoff_day integer,
  p_due_rule text,
  p_due_value integer,
  p_credit_limit numeric default null,
  p_institution text default null,
  p_last4 text default null,
  p_opening_date date default null,
  p_statement_amount numeric default 0,
  p_statement_cutoff_date date default null,
  p_statement_due_date date default null,
  p_current_purchases numeric default 0,
  p_existing_plans jsonb default '[]'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_owner public.economic_owners;
  v_name text := btrim(coalesce(p_name, ''));
  v_institution text := nullif(btrim(coalesce(p_institution, '')), '');
  v_last4 text := nullif(btrim(coalesce(p_last4, '')), '');
  v_date date := coalesce(p_opening_date, private.today_mx());
  v_stmt numeric := coalesce(p_statement_amount, 0);
  v_current numeric := coalesce(p_current_purchases, 0);
  v_plans jsonb := coalesce(p_existing_plans, '[]'::jsonb);
  v_cutoff date;
  v_due date;
  v_cur_date date;
  v_first_cutoff date;
  v_account uuid;
  v_plan uuid;
  v_elem jsonb;
  v_desc text;
  v_amount numeric;
  v_remaining integer;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_credit_card', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'name', v_name, 'cutoff_day', p_cutoff_day,
    'due_rule', p_due_rule, 'due_value', p_due_value, 'credit_limit', p_credit_limit,
    'institution', v_institution, 'last4', v_last4, 'opening_date', p_opening_date,
    'statement_amount', p_statement_amount, 'statement_cutoff_date', p_statement_cutoff_date,
    'statement_due_date', p_statement_due_date, 'current_purchases', p_current_purchases,
    'existing_plans', p_existing_plans), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if char_length(v_institution) > 60 then perform private.fail('invalid_input', 'institution'); end if;
  if v_last4 is not null and v_last4 !~ '^[0-9]{4}$' then perform private.fail('invalid_input', 'last4'); end if;
  perform private.validate_card_rules(p_cutoff_day, p_due_rule, p_due_value, p_credit_limit);
  if v_date < date '2000-01-01' or v_date > private.today_mx() + 31 then
    perform private.fail('invalid_input', 'opening_date');
  end if;
  if not private.valid_money(v_stmt, true) then perform private.fail('invalid_input', 'statement_amount'); end if;
  if not private.valid_money(v_current, true) then perform private.fail('invalid_input', 'current_purchases'); end if;
  if jsonb_typeof(v_plans) <> 'array' or jsonb_array_length(v_plans) > 20 then
    perform private.fail('invalid_input', 'existing_plans');
  end if;

  select * into v_owner from public.economic_owners o where o.id = p_owner_id and o.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if v_owner.kind not in ('member', 'shared') or v_owner.status <> 'active' then
    perform private.fail('invalid_input', 'owner');
  end if;
  if not private.can_act_for_owner(p_household_id, v_me.id, v_owner.id) then
    perform private.fail('forbidden');
  end if;
  if exists (
    select 1 from public.accounts a
    where a.household_id = p_household_id and a.owner_id = p_owner_id and a.archived_at is null
      and lower(btrim(a.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  insert into public.accounts (household_id, name, kind, owner_id, is_liquid, institution, last4, created_by)
  values (p_household_id, v_name, 'credit_card', p_owner_id, false, v_institution, v_last4, v_me.id)
  returning id into v_account;

  insert into public.credit_card_details (account_id, household_id, cutoff_day, due_rule, due_value, credit_limit,
                                          starts_on, created_by, updated_by)
  values (v_account, p_household_id, p_cutoff_day, p_due_rule, p_due_value, p_credit_limit, v_date, v_me.id, v_me.id);

  -- Último estado de cuenta pendiente de pago
  v_cur_date := v_date;
  if v_stmt > 0 then
    v_cutoff := coalesce(p_statement_cutoff_date,
      case when private.card_nominal_cutoff(p_cutoff_day, v_date) <= v_date
           then private.card_nominal_cutoff(p_cutoff_day, v_date)
           else private.card_nominal_cutoff(p_cutoff_day, (v_date - interval '1 month')::date) end);
    if v_cutoff > v_date or v_cutoff < v_date - 45 or private.card_slot(p_cutoff_day, v_cutoff) is null then
      perform private.fail('card_cutoff_mismatch');
    end if;
    v_due := coalesce(p_statement_due_date, private.card_rule_due_date(p_due_rule, p_due_value, v_cutoff));
    if v_due <= v_cutoff or v_due > v_cutoff + 60 then perform private.fail('invalid_input', 'statement_due_date'); end if;

    insert into public.card_statements (household_id, account_id, cutoff_date, due_date, no_interest_payment,
                                        created_by, updated_by)
    values (p_household_id, v_account, v_cutoff, v_due, v_stmt, v_me.id, v_me.id);
    perform private.card_opening(v_me, v_account, v_stmt, v_cutoff, 'Saldo del último corte', null);
    -- Lo que sigue va en el ciclo siguiente a ese corte.
    v_cur_date := greatest(v_date, v_cutoff + 1);
  elsif p_statement_cutoff_date is not null or p_statement_due_date is not null then
    perform private.fail('invalid_input', 'statement_amount');
  end if;

  if v_current > 0 then
    perform private.card_opening(v_me, v_account, v_current, v_cur_date, 'Compras del ciclo actual', null);
  end if;

  -- MSI que ya existían: la primera mensualidad restante cae en el ciclo actual.
  v_first_cutoff := private.card_cycle_cutoff(v_account, v_cur_date);
  for v_elem in select x from jsonb_array_elements(v_plans) x loop
    if jsonb_typeof(v_elem) <> 'object' then perform private.fail('invalid_input', 'existing_plans'); end if;
    v_desc := btrim(coalesce(v_elem ->> 'description', ''));
    if char_length(v_desc) not between 1 and 120
       or coalesce(v_elem ->> 'installment_amount', '') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
       or coalesce(v_elem ->> 'remaining_installments', '') !~ '^[0-9]{1,2}$' then
      perform private.fail('invalid_input', 'existing_plans');
    end if;
    v_amount := (v_elem ->> 'installment_amount')::numeric;
    v_remaining := (v_elem ->> 'remaining_installments')::integer;
    if v_amount <= 0 or v_remaining not between 1 and 60 then
      perform private.fail('invalid_input', 'existing_plans');
    end if;

    insert into public.installment_plans (household_id, account_id, description, total_amount, installments_count,
                                          first_cutoff_date, is_existing, created_by)
    values (p_household_id, v_account, v_desc, v_amount * v_remaining, v_remaining, v_first_cutoff, true, v_me.id)
    returning id into v_plan;
    perform private.card_opening(v_me, v_account, v_amount * v_remaining, v_cur_date, 'MSI: ' || v_desc, v_plan);
  end loop;

  return private.idem_finish(p_request_id, jsonb_build_object('account_id', v_account, 'version', 1));
end;
$$;

-- Cambia los datos de corte y el límite (nombre, banco y últimos 4 dígitos
-- se cambian con update_account).
create function public.update_credit_card(
  p_request_id uuid,
  p_account_id uuid,
  p_expected_version integer,
  p_cutoff_day integer,
  p_due_rule text,
  p_due_value integer,
  p_credit_limit numeric default null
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
  d public.credit_card_details;
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'update_credit_card', jsonb_build_object(
    'account_id', p_account_id, 'expected_version', p_expected_version, 'cutoff_day', p_cutoff_day,
    'due_rule', p_due_rule, 'due_value', p_due_value, 'credit_limit', p_credit_limit), v_household);
  if v_replay is not null then return v_replay; end if;

  d := private.lock_card(v_me, p_account_id);
  if d.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', d.version)::text);
  end if;
  perform private.validate_card_rules(p_cutoff_day, p_due_rule, p_due_value, p_credit_limit);
  -- Los estados de cuenta ya capturados deben seguir correspondiendo a un corte.
  if exists (select 1 from public.card_statements s
             where s.account_id = p_account_id and private.card_slot(p_cutoff_day, s.cutoff_date) is null) then
    perform private.fail('card_cutoff_mismatch');
  end if;

  update public.credit_card_details
  set cutoff_day = p_cutoff_day, due_rule = p_due_rule, due_value = p_due_value, credit_limit = p_credit_limit,
      updated_by = v_me.id, version = version + 1
  where account_id = p_account_id;

  return private.idem_finish(p_request_id, jsonb_build_object('account_id', p_account_id, 'version', d.version + 1));
end;
$$;

-- Captura (o corrige) el estado de cuenta de un corte (TC-02, TC-05).
-- p_expected_version: 0 si es nuevo; la versión actual si se corrige.
-- p_interest_amount: intereses y comisiones del estado de cuenta (D8); se
-- registran como gasto de la tarjeta en la fecha de corte.
create function public.register_card_statement(
  p_request_id uuid,
  p_account_id uuid,
  p_cutoff_date date,
  p_expected_version integer,
  p_no_interest_payment numeric,
  p_due_date date default null,
  p_minimum_payment numeric default null,
  p_statement_balance numeric default null,
  p_interest_amount numeric default null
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
  d public.credit_card_details;
  v_slot date;
  v_stmt public.card_statements;
  v_due date;
  v_old_tx public.transactions;
  v_interest uuid;
  v_interest_amount numeric := nullif(coalesce(p_interest_amount, 0), 0);
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'register_card_statement', jsonb_build_object(
    'account_id', p_account_id, 'cutoff_date', p_cutoff_date, 'expected_version', p_expected_version,
    'no_interest_payment', p_no_interest_payment, 'due_date', p_due_date, 'minimum_payment', p_minimum_payment,
    'statement_balance', p_statement_balance, 'interest_amount', p_interest_amount), v_household);
  if v_replay is not null then return v_replay; end if;

  d := private.lock_card(v_me, p_account_id);

  v_slot := private.card_slot(d.cutoff_day, p_cutoff_date);
  if p_cutoff_date is null or v_slot is null or p_cutoff_date < d.starts_on - 45
     or p_cutoff_date > private.today_mx() + 366 then
    perform private.fail('card_cutoff_mismatch');
  end if;
  if not private.valid_money(p_no_interest_payment, true) then
    perform private.fail('invalid_input', 'no_interest_payment');
  end if;
  if p_minimum_payment is not null and not private.valid_money(p_minimum_payment, true) then
    perform private.fail('invalid_input', 'minimum_payment');
  end if;
  if p_statement_balance is not null and (p_statement_balance <> round(p_statement_balance, 2)
                                          or abs(p_statement_balance) > 999999999999.99) then
    perform private.fail('invalid_input', 'statement_balance');
  end if;
  if v_interest_amount is not null and not private.valid_money(v_interest_amount, false) then
    perform private.fail('invalid_input', 'interest_amount');
  end if;
  v_due := coalesce(p_due_date, private.card_rule_due_date(d.due_rule, d.due_value, p_cutoff_date));
  if v_due <= p_cutoff_date or v_due > p_cutoff_date + 60 then
    perform private.fail('invalid_input', 'due_date');
  end if;

  -- ¿Ya hay estado de cuenta de ese corte?
  select * into v_stmt from public.card_statements s
  where s.account_id = p_account_id and private.card_slot(d.cutoff_day, s.cutoff_date) = v_slot
  for update;
  if coalesce(v_stmt.version, 0) <> coalesce(p_expected_version, -1) then
    perform private.fail('conflict', jsonb_build_object('current_version', coalesce(v_stmt.version, 0))::text);
  end if;

  -- Intereses y comisiones: se conserva el gasto si no cambia; si cambia,
  -- se anula el anterior y se registra uno nuevo.
  if v_stmt.interest_transaction_id is not null then
    select * into v_old_tx from public.transactions t where t.id = v_stmt.interest_transaction_id;
    if v_old_tx.status = 'posted' and v_interest_amount is not null
       and v_old_tx.amount = v_interest_amount and v_old_tx.operation_date = p_cutoff_date then
      v_interest := v_old_tx.id;
    elsif v_old_tx.status = 'posted' then
      perform private.apply_void(v_me, v_old_tx.id, v_old_tx.version, 'Estado de cuenta corregido');
    end if;
  end if;
  if v_interest is null and v_interest_amount is not null then
    perform private.prepare_capture(v_me, 'expense', v_interest_amount, p_cutoff_date, p_account_id, null,
                                    private.system_category(v_household, 'interest_fees'), null, true);
    insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                     description, recorded_by, updated_by, request_id)
    values (v_household, 'expense', p_cutoff_date, v_interest_amount, p_account_id,
            private.system_category(v_household, 'interest_fees'),
            'Intereses y comisiones · corte ' || to_char(p_cutoff_date, 'DD/MM/YYYY'),
            v_me.id, v_me.id, gen_random_uuid())
    returning id into v_interest;
    perform private.write_entries(v_interest);
  end if;

  if v_stmt.id is null then
    insert into public.card_statements (household_id, account_id, cutoff_date, due_date, no_interest_payment,
                                        minimum_payment, statement_balance, interest_transaction_id,
                                        created_by, updated_by)
    values (v_household, p_account_id, p_cutoff_date, v_due, p_no_interest_payment, p_minimum_payment,
            p_statement_balance, v_interest, v_me.id, v_me.id)
    returning * into v_stmt;
  else
    update public.card_statements
    set cutoff_date = p_cutoff_date, due_date = v_due, no_interest_payment = p_no_interest_payment,
        minimum_payment = p_minimum_payment, statement_balance = p_statement_balance,
        interest_transaction_id = v_interest, updated_by = v_me.id, version = version + 1
    where id = v_stmt.id
    returning * into v_stmt;
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'statement_id', v_stmt.id, 'version', v_stmt.version, 'interest_transaction_id', v_interest));
end;
$$;

-- Quita un estado de cuenta capturado por error: el ciclo vuelve a
-- estimarse y se anula su gasto de intereses.
create function public.remove_card_statement(p_request_id uuid, p_statement_id uuid, p_expected_version integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_stmt public.card_statements;
  v_tx public.transactions;
begin
  perform private.require_uid();
  select s.household_id into v_household from public.card_statements s where s.id = p_statement_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'remove_card_statement', jsonb_build_object(
    'statement_id', p_statement_id, 'expected_version', p_expected_version), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_stmt from public.card_statements s where s.id = p_statement_id;
  perform private.lock_card(v_me, v_stmt.account_id);
  select * into v_stmt from public.card_statements s where s.id = p_statement_id for update;
  if v_stmt.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_stmt.version)::text);
  end if;

  if v_stmt.interest_transaction_id is not null then
    select * into v_tx from public.transactions t where t.id = v_stmt.interest_transaction_id;
    if v_tx.status = 'posted' then
      perform private.apply_void(v_me, v_tx.id, v_tx.version, 'Estado de cuenta quitado');
    end if;
  end if;
  delete from public.card_statements where id = p_statement_id;

  return private.idem_finish(p_request_id, jsonb_build_object('statement_id', p_statement_id, 'removed', true));
end;
$$;

-- Compra a meses sin intereses (D6): gasto completo en la fecha de compra
-- y plan de p_months mensualidades desde el corte del ciclo de la compra.
create function public.record_installment_purchase(
  p_request_id uuid,
  p_household_id uuid,
  p_operation_date date,
  p_amount numeric,
  p_account_id uuid,
  p_category_id uuid,
  p_months integer,
  p_description text default null,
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
  d public.credit_card_details;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_first_cutoff date;
  v_plan uuid;
  v_tx uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'record_installment_purchase', jsonb_build_object(
    'household_id', p_household_id, 'operation_date', p_operation_date, 'amount', p_amount,
    'account_id', p_account_id, 'category_id', p_category_id, 'months', p_months,
    'description', v_desc, 'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if char_length(v_desc) > 120 or char_length(v_notes) > 1000 then perform private.fail('invalid_input', 'text'); end if;
  if p_months is null or p_months not between 2 and 48 then perform private.fail('invalid_input', 'months'); end if;

  perform private.prepare_capture(v_me, 'expense', p_amount, p_operation_date, p_account_id, null,
                                  p_category_id, null, true);
  d := private.lock_card(v_me, p_account_id);
  if p_operation_date < d.starts_on then perform private.fail('invalid_input', 'operation_date'); end if;
  if trunc(p_amount / p_months, 2) <= 0 then perform private.fail('invalid_input', 'amount'); end if;

  v_first_cutoff := private.card_cycle_cutoff(p_account_id, p_operation_date);
  if v_first_cutoff is null then perform private.fail('invalid_input', 'operation_date'); end if;

  insert into public.installment_plans (household_id, account_id, description, total_amount, installments_count,
                                        first_cutoff_date, created_by)
  values (p_household_id, p_account_id, coalesce(v_desc, 'Compra a ' || p_months || ' MSI'), p_amount, p_months,
          v_first_cutoff, v_me.id)
  returning id into v_plan;

  insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                   description, notes, recorded_by, updated_by, request_id, installment_plan_id)
  values (p_household_id, 'expense', p_operation_date, p_amount, p_account_id, p_category_id,
          v_desc, v_notes, v_me.id, v_me.id, p_request_id, v_plan)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', v_tx, 'type', 'expense', 'version', 1, 'installment_plan_id', v_plan));
end;
$$;

-- MSI que ya existía antes de usar la app, en una tarjeta ya dada de alta
-- (D21): agrega su saldo como saldo inicial ligado al plan; las
-- mensualidades restantes empiezan en el ciclo actual.
create function public.add_existing_installment_plan(
  p_request_id uuid,
  p_account_id uuid,
  p_description text,
  p_installment_amount numeric,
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
  v_desc text := btrim(coalesce(p_description, ''));
  v_today date := private.today_mx();
  v_plan uuid;
  v_tx uuid;
begin
  perform private.require_uid();
  select a.household_id into v_household from public.accounts a where a.id = p_account_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'add_existing_installment_plan', jsonb_build_object(
    'account_id', p_account_id, 'description', v_desc, 'installment_amount', p_installment_amount,
    'remaining_installments', p_remaining_installments), v_household);
  if v_replay is not null then return v_replay; end if;

  perform private.lock_card(v_me, p_account_id);
  if char_length(v_desc) not between 1 and 120 then perform private.fail('invalid_input', 'description'); end if;
  if not private.valid_money(p_installment_amount, false) then perform private.fail('invalid_input', 'amount'); end if;
  if p_remaining_installments is null or p_remaining_installments not between 1 and 60 then
    perform private.fail('invalid_input', 'remaining_installments');
  end if;
  if private.card_cycle_cutoff(p_account_id, v_today) is null then
    perform private.fail('invalid_input', 'starts_on');
  end if;

  insert into public.installment_plans (household_id, account_id, description, total_amount, installments_count,
                                        first_cutoff_date, is_existing, created_by)
  values (v_household, p_account_id, v_desc, p_installment_amount * p_remaining_installments, p_remaining_installments,
          private.card_cycle_cutoff(p_account_id, v_today), true, v_me.id)
  returning id into v_plan;
  v_tx := private.card_opening(v_me, p_account_id, p_installment_amount * p_remaining_installments, v_today,
                               'MSI: ' || v_desc, v_plan);

  return private.idem_finish(p_request_id, jsonb_build_object('installment_plan_id', v_plan, 'transaction_id', v_tx));
end;
$$;

-- ---------------------------------------------------------------------
-- 8. Row Level Security (D1: todo visible para integrantes activos)
-- ---------------------------------------------------------------------

alter table public.credit_card_details enable row level security;
alter table public.card_statements     enable row level security;
alter table public.installment_plans   enable row level security;

create policy credit_card_details_select on public.credit_card_details
  for select to authenticated using (private.is_active_member(household_id));
create policy card_statements_select on public.card_statements
  for select to authenticated using (private.is_active_member(household_id));
create policy installment_plans_select on public.installment_plans
  for select to authenticated using (private.is_active_member(household_id));

-- ---------------------------------------------------------------------
-- 9. Permisos explícitos
-- ---------------------------------------------------------------------

revoke all on public.credit_card_details, public.card_statements, public.installment_plans
  from public, anon, authenticated;
grant select on public.credit_card_details, public.card_statements, public.installment_plans to authenticated;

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
  public.add_existing_installment_plan(uuid, uuid, text, numeric, integer)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text)
  to authenticated;
