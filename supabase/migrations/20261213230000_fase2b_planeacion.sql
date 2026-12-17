-- =====================================================================
-- FINANCIA · Fase 2 · Entrega 2B · Planeación y disponible
--
-- Referencias: docs/PLAN_FASE_2.md (2B), docs/PROPUESTA_ARQUITECTURA_FINANCIA.md
-- (C.3 scheduled_items / allocations, C.6 INV-7, E.4, E.13, F.1, F.2) y
-- docs/DECISIONES.md (D4, D4b, D5, D7, D9, D23, D24, D25, D26, D27).
--
-- Reglas clave:
--   * Los ingresos y pagos programados NO generan líneas del libro: son
--     planeación. Solo al confirmarlos se crea un movimiento real.
--   * Las ocurrencias se calculan a partir de la regla de repetición (D24).
--     Solo se guarda una fila en scheduled_occurrences cuando una fecha
--     tiene algo propio: un importe distinto, se saltó o se confirmó.
--   * Lo confirmado de una ocurrencia = suma de sus movimientos vigentes.
--     No se guarda: si se anula el movimiento, la ocurrencia vuelve a
--     pendiente (E.13) e INV-7 se cumple por construcción.
--   * Disponible = Tienes − Apartado − Comprometido hasta el horizonte (F.1).
--     Horizonte: "Yo" → próximo ingreso, incluido ese día (D4); "Juntos" y
--     "Ahorro común" → fin de mes (D4b).
--   * Los importes "Por definir" no son compromiso (D23). Lo vencido sí.
--   * Toda escritura por RPC idempotente; identidad desde auth.uid().
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------

create table public.scheduled_items (
  id                 uuid primary key default gen_random_uuid(),
  household_id       uuid not null references public.households (id),
  purpose            text not null check (purpose in ('income', 'expense', 'contribution')),
  direction          text not null generated always as (case when purpose = 'income' then 'inflow' else 'outflow' end) stored,
  title              text not null check (char_length(btrim(title)) between 1 and 80),
  owner_id           uuid not null,
  expected_amount    numeric(14, 2) check (expected_amount is null or expected_amount > 0),
  amount_is_estimate boolean not null default false,
  account_id         uuid,
  to_account_id      uuid,
  category_id        uuid,
  recurrence         text not null check (recurrence in ('once', 'weekly', 'biweekly', 'semimonthly', 'monthly')),
  starts_on          date not null,
  ends_on            date,
  notes              text check (notes is null or char_length(notes) <= 500),
  archived_at        timestamptz,
  created_by         uuid not null,
  updated_by         uuid not null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  version            integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, account_id) references public.accounts (household_id, id),
  foreign key (household_id, to_account_id) references public.accounts (household_id, id),
  foreign key (household_id, category_id) references public.categories (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  foreign key (household_id, updated_by) references public.household_members (household_id, id),
  check (ends_on is null or ends_on >= starts_on),
  check (recurrence <> 'once' or ends_on is null),
  check ((purpose = 'contribution') = (to_account_id is not null)),
  check ((purpose = 'contribution') = (category_id is null))
);
create index scheduled_items_household_idx on public.scheduled_items (household_id, owner_id);
comment on table public.scheduled_items is 'Ingresos esperados y pagos programados con su regla de repetición (D24). No son movimientos.';
comment on column public.scheduled_items.expected_amount is 'Importe esperado. Nulo = "Por definir": no genera compromiso (D23).';
comment on column public.scheduled_items.purpose is 'Qué movimiento se crea al confirmar: ingreso, gasto o aportación al ahorro común (D26).';

create table public.scheduled_occurrences (
  id                uuid primary key default gen_random_uuid(),
  household_id      uuid not null references public.households (id),
  scheduled_item_id uuid not null,
  due_date          date not null,
  expected_amount   numeric(14, 2) check (expected_amount is null or expected_amount > 0),
  remainder_waived  boolean not null default false,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  version           integer not null default 1,
  unique (household_id, id),
  unique (scheduled_item_id, due_date),
  foreign key (household_id, scheduled_item_id) references public.scheduled_items (household_id, id)
);
comment on table public.scheduled_occurrences is 'Estado propio de una fecha de un programado: importe distinto, saltada o confirmada. Las demás fechas se calculan.';
comment on column public.scheduled_occurrences.expected_amount is 'Importe solo para esta fecha. Nulo = el del programado.';
comment on column public.scheduled_occurrences.remainder_waived is 'Ya no se espera el resto: saltada (sin nada confirmado) o cerrada con un pago parcial.';

alter table public.transactions add column scheduled_occurrence_id uuid;
alter table public.transactions
  add constraint transactions_scheduled_occurrence_fk
  foreign key (household_id, scheduled_occurrence_id) references public.scheduled_occurrences (household_id, id);
create index transactions_occurrence_idx on public.transactions (scheduled_occurrence_id) where scheduled_occurrence_id is not null;
comment on column public.transactions.scheduled_occurrence_id is 'Ocurrencia de un programado que este movimiento confirma.';

create table public.allocations (
  id                  uuid primary key default gen_random_uuid(),
  household_id        uuid not null references public.households (id),
  account_id          uuid not null,
  title               text not null check (char_length(btrim(title)) between 1 and 60),
  purpose             text not null check (purpose in ('savings_goal', 'commitment', 'emergency', 'other')),
  amount              numeric(14, 2) not null check (amount > 0),
  counts_as_available boolean not null default false,
  released_at         timestamptz,
  released_by         uuid,
  created_by          uuid not null,
  updated_by          uuid not null,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  version             integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, account_id) references public.accounts (household_id, id),
  foreign key (household_id, released_by) references public.household_members (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  foreign key (household_id, updated_by) references public.household_members (household_id, id),
  check ((released_at is null) = (released_by is null))
);
create index allocations_account_idx on public.allocations (account_id) where released_at is null;
comment on table public.allocations is 'Apartados dentro de una cuenta. No mueven dinero: solo dejan de contar como disponible (D7).';
comment on column public.allocations.counts_as_available is 'D7: falso por defecto. Si es verdadero, el apartado no se resta del disponible.';

-- ---------------------------------------------------------------------
-- 2. Fechas: quincenas, fin de mes, hora de México
-- ---------------------------------------------------------------------

create function private.mx_date(p_ts timestamptz)
returns date
language sql
stable
set search_path = ''
as $$
  select (p_ts at time zone 'America/Mexico_City')::date;
$$;

create function private.month_end(p_date date)
returns date
language sql
immutable
set search_path = ''
as $$
  select (date_trunc('month', p_date::timestamp) + interval '1 month' - interval '1 day')::date;
$$;

-- Quincenas: 1–15 y 16–último día real del mes.
create function private.fortnight_start(p_date date)
returns date
language sql
immutable
set search_path = ''
as $$
  select case when extract(day from p_date) <= 15
              then date_trunc('month', p_date::timestamp)::date
              else (date_trunc('month', p_date::timestamp)::date + 15) end;
$$;

create function private.fortnight_end(p_date date)
returns date
language sql
immutable
set search_path = ''
as $$
  select case when extract(day from p_date) <= 15
              then (date_trunc('month', p_date::timestamp)::date + 14)
              else private.month_end(p_date) end;
$$;

-- Fechas de un programado entre su inicio y p_until (D24).
--   once         solo starts_on
--   weekly       cada 7 días desde starts_on
--   biweekly     cada 14 días desde starts_on
--   semimonthly  día 15 y último día de cada mes
--   monthly      el día de starts_on; si el mes no lo tiene, el último día
create function private.item_due_dates(p_recurrence text, p_starts_on date, p_ends_on date, p_until date)
returns setof date
language sql
immutable
set search_path = ''
as $$
  with bounds as (
    select least(p_until, coalesce(p_ends_on, p_until)) as last_day
  ),
  months as (
    select (date_trunc('month', p_starts_on::timestamp) + make_interval(months => g))::date as m
    from bounds,
         generate_series(0,
           (extract(year from bounds.last_day)::int * 12 + extract(month from bounds.last_day)::int)
         - (extract(year from p_starts_on)::int * 12 + extract(month from p_starts_on)::int)) as g
  ),
  candidates as (
    select p_starts_on as d
    where p_recurrence = 'once'
    union all
    select p_starts_on + k * (case when p_recurrence = 'weekly' then 7 else 14 end)
    from bounds,
         generate_series(0, (bounds.last_day - p_starts_on) / (case when p_recurrence = 'weekly' then 7 else 14 end)) as k
    where p_recurrence in ('weekly', 'biweekly')
    union all
    select x.d
    from months, lateral (values (months.m + 14), (private.month_end(months.m))) as x(d)
    where p_recurrence = 'semimonthly'
    union all
    select months.m + (least(extract(day from p_starts_on)::int, extract(day from private.month_end(months.m))::int) - 1)
    from months
    where p_recurrence = 'monthly'
  )
  select c.d
  from candidates c, bounds
  where c.d >= p_starts_on and c.d <= bounds.last_day
  order by c.d;
$$;

-- ---------------------------------------------------------------------
-- 3. Ocurrencias (calculadas + estado guardado)
-- ---------------------------------------------------------------------

-- Todas las ocurrencias de programados activos hasta p_until, con su estado:
--   pending    nada confirmado
--   partial    confirmado menos de lo esperado; se sigue esperando el resto
--   confirmed  confirmado completo (o se dio por terminado el resto)
--   skipped    se saltó sin confirmar nada
-- pending_amount: lo que falta. "Por definir" (sin importe) → 0.
create function private.occurrence_rows(p_household_id uuid, p_until date)
returns table (
  item_id            uuid,
  due_date           date,
  occurrence_id      uuid,
  occurrence_version integer,
  expected_amount    numeric,
  confirmed_amount   numeric,
  status             text,
  pending_amount     numeric,
  is_waived          boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select y.item_id, y.due_date, y.occurrence_id, y.occurrence_version, y.expected, y.confirmed, y.status,
         (case when y.status in ('pending', 'partial') and y.expected is not null
               then greatest(y.expected - y.confirmed, 0) else 0 end)::numeric(14, 2),
         y.waived
  from (
    select x.*,
           case
             when x.waived and x.confirmed = 0 then 'skipped'
             when x.waived then 'confirmed'
             when x.confirmed > 0 and (x.expected is null or x.confirmed >= x.expected) then 'confirmed'
             when x.confirmed > 0 then 'partial'
             else 'pending'
           end as status
    from (
      select i.id as item_id,
             d.due_date,
             o.id as occurrence_id,
             coalesce(o.version, 0) as occurrence_version,
             coalesce(o.expected_amount, i.expected_amount) as expected,
             coalesce((select sum(t.amount) from public.transactions t
                       where t.scheduled_occurrence_id = o.id and t.status = 'posted'), 0)::numeric(14, 2) as confirmed,
             coalesce(o.remainder_waived, false) as waived
      from public.scheduled_items i
      cross join lateral private.item_due_dates(i.recurrence, i.starts_on, i.ends_on, p_until) as d(due_date)
      left join public.scheduled_occurrences o on o.scheduled_item_id = i.id and o.due_date = d.due_date
      where i.household_id = p_household_id and i.archived_at is null
    ) x
  ) y;
$$;

-- Titulares de una vista: 'member' (una persona), 'shared' (ahorro común) o
-- 'joint' (las personas activas y el ahorro común).
create function private.view_owners(p_household_id uuid, p_view text, p_owner_id uuid)
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_owners uuid[];
begin
  if p_view = 'member' then
    select array[o.id] into v_owners from public.economic_owners o
    where o.id = p_owner_id and o.household_id = p_household_id and o.kind = 'member';
  elsif p_view = 'shared' then
    select array[o.id] into v_owners from public.economic_owners o
    where o.household_id = p_household_id and o.kind = 'shared';
  elsif p_view = 'joint' then
    select array_agg(o.id) into v_owners from public.economic_owners o
    where o.household_id = p_household_id and o.kind in ('member', 'shared') and o.status = 'active';
  else
    perform private.fail('invalid_input', 'view');
  end if;
  if v_owners is null then
    perform private.fail('not_found');
  end if;
  return v_owners;
end;
$$;

-- Cuentas que cuentan como "Tienes" en una vista:
--   'shared' → todas las cuentas de dinero del ahorro común (D25)
--   demás    → solo las marcadas como disponibles (D7)
create function private.view_money_accounts(p_household_id uuid, p_view text, p_owners uuid[])
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select a.id from public.accounts a
  where a.household_id = p_household_id
    and a.owner_id = any (p_owners)
    and case when p_view = 'shared' then a.kind in ('cash', 'checking', 'savings') else a.is_liquid end;
$$;

-- Ocurrencias que cuentan en una vista (pendientes o parciales, de sus
-- titulares). Las aportaciones al ahorro común se excluyen cuando el ahorro
-- común es parte de la vista: el dinero se queda entre ustedes (D26).
create function private.view_occurrences(p_household_id uuid, p_owners uuid[], p_until date)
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
                         where o.id = any (p_owners) and o.kind = 'shared' and o.household_id = p_household_id));
$$;

-- ---------------------------------------------------------------------
-- 4. Cálculos de solo lectura (F.1)
-- ---------------------------------------------------------------------

-- Disponible de una vista. p_as_of: fecha de "hoy" (pruebas); por omisión,
-- hoy en México. Devuelve importes numéricos calculados aquí: la app solo
-- los muestra.
create function public.availability(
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
  v_income numeric;
  v_unknown integer;
  v_receivable numeric;
  v_payable numeric;
  v_debts numeric;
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
  select coalesce(jsonb_agg(jsonb_build_object(
           'item_id', o.item_id, 'due_date', o.due_date, 'direction', o.direction, 'purpose', o.purpose,
           'title', o.title, 'owner_id', o.owner_id, 'expected_amount', o.expected_amount,
           'confirmed_amount', o.confirmed_amount, 'pending_amount', o.pending_amount, 'status', o.status,
           'amount_is_estimate', o.amount_is_estimate, 'is_overdue', o.due_date < v_today)
         order by o.due_date, o.direction desc, o.title), '[]'::jsonb)
    into v_items
  from private.view_occurrences(p_household_id, v_owners, v_horizon) o;

  return jsonb_build_object(
    'view', p_view,
    'owner_ids', to_jsonb(v_owners),
    'as_of', v_today,
    'horizon', v_horizon,
    'horizon_reason', v_reason,
    'real', v_real::numeric(14, 2),
    'allocated', v_allocated::numeric(14, 2),
    'committed', v_committed::numeric(14, 2),
    'overdue', v_overdue::numeric(14, 2),
    'unknown_amount_count', v_unknown,
    'available', (v_real - v_allocated - v_committed)::numeric(14, 2),
    'expected_income', v_income::numeric(14, 2),
    'projected_at_horizon', (v_real - v_allocated + v_income - v_committed)::numeric(14, 2),
    'receivable', v_receivable::numeric(14, 2),
    'payable', v_payable::numeric(14, 2),
    'debts', v_debts::numeric(14, 2),
    'next_income', v_next,
    'items', v_items
  );
end;
$$;

-- Proyectado a una fecha (F.1, "Te quedarían"; siempre es estimado):
-- Tienes − Apartado + ingresos esperados ≤ fecha − compromisos ≤ fecha.
create function public.projected_balance(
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

  return jsonb_build_object(
    'date', p_date,
    'real', v_real::numeric(14, 2),
    'allocated', v_allocated::numeric(14, 2),
    'expected_income', v_in::numeric(14, 2),
    'outflows', v_out::numeric(14, 2),
    'projected', (v_real - v_allocated + v_in - v_out)::numeric(14, 2),
    'is_estimate', true
  );
end;
$$;

-- Calendario de la pantalla Planeación: ocurrencias entre dos fechas
-- (de todos los titulares del espacio, D1), más las vencidas sin confirmar.
create function public.planned_occurrences(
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
  select r.item_id, r.due_date, private.fortnight_start(r.due_date), r.occurrence_id, r.occurrence_version,
         i.title, i.purpose, i.direction, i.owner_id, i.account_id, i.to_account_id, i.category_id,
         i.amount_is_estimate, r.expected_amount, r.confirmed_amount, r.pending_amount, r.status,
         (r.status in ('pending', 'partial') and r.due_date < v_today), r.is_waived, i.version
  from private.occurrence_rows(p_household_id, p_to) r
  join public.scheduled_items i on i.id = r.item_id
  where r.due_date >= p_from
     or (r.status in ('pending', 'partial') and r.due_date < v_today)
  order by r.due_date, i.direction desc, i.title;
end;
$$;

-- Apartados por cuenta: total, saldo libre y aviso si exceden el saldo.
create view public.account_allocation_totals
with (security_invoker = true)
as
select a.id as account_id,
       a.household_id,
       b.balance,
       coalesce(sum(al.amount), 0)::numeric(14, 2) as allocated,
       (b.balance - coalesce(sum(al.amount), 0))::numeric(14, 2) as free,
       coalesce(sum(al.amount), 0) > b.balance as exceeds_balance
from public.accounts a
join public.account_balances b on b.account_id = a.id
left join public.allocations al on al.account_id = a.id and al.released_at is null
where a.kind in ('cash', 'checking', 'savings')
group by a.id, a.household_id, b.balance;
comment on view public.account_allocation_totals is 'Apartados activos por cuenta y saldo libre. exceeds_balance: aviso suave (C.3).';

-- ---------------------------------------------------------------------
-- 5. Validación de programados
-- ---------------------------------------------------------------------

-- Valida titular, cuentas y categoría de un programado.
-- p_prev: el programado antes de editar (permite conservar lo archivado).
create function private.validate_schedule_refs(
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

  if p_purpose = 'contribution' then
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

create function private.valid_amount(p_amount numeric)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_amount is not null and p_amount > 0 and p_amount = round(p_amount, 2) and p_amount <= 999999999999.99;
$$;

-- ---------------------------------------------------------------------
-- 6. Anular un movimiento enlazado a un programado lo regresa a pendiente
--    (E.13). Misma función de 2A más ese paso.
-- ---------------------------------------------------------------------
create or replace function private.apply_void(
  p_me public.household_members,
  p_transaction_id uuid,
  p_expected_version integer,
  p_reason text
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tx public.transactions;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  select * into v_tx from public.transactions t
  where t.id = p_transaction_id and t.household_id = p_me.household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if v_tx.status <> 'posted' then perform private.fail('transaction_void'); end if;
  if v_tx.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_tx.version)::text);
  end if;
  if not private.can_edit_transaction(p_me.id, v_tx) then
    perform private.fail('forbidden');
  end if;
  if char_length(v_reason) > 200 then perform private.fail('invalid_input', 'reason'); end if;

  update public.transactions
  set status = 'void', void_reason = v_reason, voided_by = p_me.id, voided_at = now(),
      updated_by = p_me.id, version = version + 1
  where id = p_transaction_id;

  -- Una propuesta pendiente sobre un movimiento anulado ya no aplica.
  update public.correction_proposals
  set status = 'cancelled', resolved_by = p_me.id, resolved_at = now(),
      resolution_note = 'Movimiento anulado', version = version + 1
  where transaction_id = p_transaction_id and status = 'pending';

  -- La ocurrencia que confirmaba vuelve a esperarse (pendiente o parcial).
  if v_tx.scheduled_occurrence_id is not null then
    update public.scheduled_occurrences
    set remainder_waived = false, version = version + 1
    where id = v_tx.scheduled_occurrence_id;
  end if;

  return v_tx.version + 1;
end;
$$;

-- Un movimiento enlazado a un programado debe ser del mismo tipo y de una
-- cuenta del mismo titular (también al editarlo después).
create function private.check_occurrence_link()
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
  if v_owner is distinct from v_item.owner_id
     or new.type <> (case v_item.purpose when 'income' then 'income' when 'expense' then 'expense'
                                         else 'owner_contribution' end) then
    perform private.fail('invalid_account', 'owner');
  end if;
  return new;
end;
$$;

-- Revisión de la planeación (pruebas y restauración de respaldos). INV-7:
--   7a movimiento enlazado de otro tipo, titular o espacio que su programado
--   7b fecha guardada que no pertenece a la serie de su programado
-- (Lo confirmado se calcula de los movimientos vigentes: no puede diferir.)
create function private.check_planning_invariants(p_household_id uuid)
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
         or t.type <> case i.purpose when 'income' then 'income' when 'expense' then 'expense'
                                     else 'owner_contribution' end)
  union all
  select 'INV-7b', o.id::text
  from public.scheduled_occurrences o
  join public.scheduled_items i on i.id = o.scheduled_item_id
  where o.household_id = p_household_id
    and not exists (select 1 from private.item_due_dates(i.recurrence, i.starts_on, i.ends_on, o.due_date) d
                    where d = o.due_date);
$$;

-- ---------------------------------------------------------------------
-- 7. Triggers
-- ---------------------------------------------------------------------

create trigger check_occurrence_link
  before insert or update of account_id, type, scheduled_occurrence_id on public.transactions
  for each row execute function private.check_occurrence_link();

create trigger set_updated_at before update on public.scheduled_items       for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.scheduled_occurrences for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.allocations           for each row execute function private.set_updated_at();

create trigger audit after insert or update or delete on public.scheduled_items       for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.scheduled_occurrences for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.allocations           for each row execute function private.audit_row();

create trigger broadcast after insert or update or delete on public.scheduled_items       for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.scheduled_occurrences for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.allocations           for each row execute function private.broadcast_change();

-- ---------------------------------------------------------------------
-- 8. RPC: programados
-- ---------------------------------------------------------------------

-- Crea un ingreso esperado o un pago programado (D24, D27).
--   purpose      income | expense | contribution (aportación al ahorro común)
--   p_expected_amount nulo = "Por definir" (D23)
create function public.create_scheduled_item(
  p_request_id uuid,
  p_household_id uuid,
  p_purpose text,
  p_title text,
  p_owner_id uuid,
  p_expected_amount numeric,
  p_recurrence text,
  p_starts_on date,
  p_ends_on date default null,
  p_amount_is_estimate boolean default false,
  p_account_id uuid default null,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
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
  v_title text := btrim(coalesce(p_title, ''));
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_today date := private.today_mx();
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_scheduled_item', jsonb_build_object(
    'household_id', p_household_id, 'purpose', p_purpose, 'title', v_title, 'owner_id', p_owner_id,
    'expected_amount', p_expected_amount, 'recurrence', p_recurrence, 'starts_on', p_starts_on,
    'ends_on', p_ends_on, 'amount_is_estimate', p_amount_is_estimate, 'account_id', p_account_id,
    'to_account_id', p_to_account_id, 'category_id', p_category_id, 'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if p_purpose is null or p_purpose not in ('income', 'expense', 'contribution') then
    perform private.fail('invalid_input', 'purpose');
  end if;
  if char_length(v_title) not between 1 and 80 then perform private.fail('invalid_input', 'title'); end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;
  if p_expected_amount is not null and not private.valid_amount(p_expected_amount) then
    perform private.fail('invalid_input', 'amount');
  end if;
  if p_recurrence is null or p_recurrence not in ('once', 'weekly', 'biweekly', 'semimonthly', 'monthly') then
    perform private.fail('invalid_input', 'recurrence');
  end if;
  -- Se permite empezar hasta un mes atrás (para no llenar de vencidos).
  if p_starts_on is null or p_starts_on < v_today - 31 or p_starts_on > v_today + 731 then
    perform private.fail('invalid_input', 'starts_on');
  end if;
  if p_ends_on is not null and (p_recurrence = 'once' or p_ends_on < p_starts_on) then
    perform private.fail('invalid_input', 'ends_on');
  end if;

  perform private.validate_schedule_refs(p_household_id, p_purpose, p_owner_id, p_account_id,
                                         p_to_account_id, p_category_id, null);
  if not private.can_act_for_owner(p_household_id, v_me.id, p_owner_id) then
    perform private.fail('forbidden');
  end if;

  insert into public.scheduled_items (household_id, purpose, title, owner_id, expected_amount, amount_is_estimate,
                                      account_id, to_account_id, category_id, recurrence, starts_on, ends_on,
                                      notes, created_by, updated_by)
  values (p_household_id, p_purpose, v_title, p_owner_id, p_expected_amount, coalesce(p_amount_is_estimate, false),
          p_account_id, p_to_account_id, p_category_id, p_recurrence, p_starts_on, p_ends_on,
          v_notes, v_me.id, v_me.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

-- Edita un programado. La repetición, el inicio, el tipo y el titular no
-- cambian (para eso se termina y se crea otro): así las fechas ya
-- confirmadas siguen siendo parte de la serie.
create function public.update_scheduled_item(
  p_request_id uuid,
  p_item_id uuid,
  p_expected_version integer,
  p_title text,
  p_expected_amount numeric,
  p_ends_on date default null,
  p_amount_is_estimate boolean default false,
  p_account_id uuid default null,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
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
  v_item public.scheduled_items;
  v_title text := btrim(coalesce(p_title, ''));
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_last_stored date;
begin
  perform private.require_uid();
  select i.household_id into v_household from public.scheduled_items i where i.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'update_scheduled_item', jsonb_build_object(
    'item_id', p_item_id, 'expected_version', p_expected_version, 'title', v_title,
    'expected_amount', p_expected_amount, 'ends_on', p_ends_on, 'amount_is_estimate', p_amount_is_estimate,
    'account_id', p_account_id, 'to_account_id', p_to_account_id, 'category_id', p_category_id,
    'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_item from public.scheduled_items i where i.id = p_item_id for update;
  if not private.can_act_for_owner(v_household, v_me.id, v_item.owner_id) then perform private.fail('forbidden'); end if;
  if v_item.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_item.version)::text);
  end if;
  if char_length(v_title) not between 1 and 80 then perform private.fail('invalid_input', 'title'); end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;
  if p_expected_amount is not null and not private.valid_amount(p_expected_amount) then
    perform private.fail('invalid_input', 'amount');
  end if;

  -- El fin no puede dejar fuera fechas que ya tienen algo guardado.
  select max(o.due_date) into v_last_stored from public.scheduled_occurrences o where o.scheduled_item_id = p_item_id;
  if p_ends_on is not null and (v_item.recurrence = 'once' or p_ends_on < v_item.starts_on
                                or (v_last_stored is not null and p_ends_on < v_last_stored)) then
    perform private.fail('invalid_input', 'ends_on');
  end if;

  perform private.validate_schedule_refs(v_household, v_item.purpose, v_item.owner_id, p_account_id,
                                         p_to_account_id, p_category_id, v_item);

  update public.scheduled_items
  set title = v_title, expected_amount = p_expected_amount, amount_is_estimate = coalesce(p_amount_is_estimate, false),
      ends_on = p_ends_on, account_id = p_account_id, to_account_id = p_to_account_id, category_id = p_category_id,
      notes = v_notes, updated_by = v_me.id, version = version + 1
  where id = p_item_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_item_id, 'version', v_item.version + 1));
end;
$$;

-- Archivar (deja de contar en la planeación) o reactivar un programado.
-- Los movimientos ya confirmados no cambian.
create function public.set_scheduled_item_archived(p_request_id uuid, p_item_id uuid, p_expected_version integer,
                                                   p_archived boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_item public.scheduled_items;
begin
  perform private.require_uid();
  select i.household_id into v_household from public.scheduled_items i where i.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'set_scheduled_item_archived', jsonb_build_object(
    'item_id', p_item_id, 'expected_version', p_expected_version, 'archived', p_archived), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_item from public.scheduled_items i where i.id = p_item_id for update;
  if not private.can_act_for_owner(v_household, v_me.id, v_item.owner_id) then perform private.fail('forbidden'); end if;
  if v_item.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_item.version)::text);
  end if;
  if p_archived is null then perform private.fail('invalid_input', 'archived'); end if;

  update public.scheduled_items
  set archived_at = case when p_archived then coalesce(archived_at, now()) else null end,
      updated_by = v_me.id, version = version + 1
  where id = p_item_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_item_id, 'version', v_item.version + 1));
end;
$$;

-- Bloquea el programado (serializa cambios a sus fechas) y devuelve la
-- ocurrencia guardada de esa fecha, validando que la fecha sea de la serie,
-- el permiso (D27) y la versión esperada (0 = aún no guardada).
create function private.lock_occurrence(
  p_me public.household_members,
  p_item_id uuid,
  p_due_date date,
  p_expected_version integer
)
returns public.scheduled_occurrences
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item public.scheduled_items;
  v_occ public.scheduled_occurrences;
begin
  select * into v_item from public.scheduled_items i
  where i.id = p_item_id and i.household_id = p_me.household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if v_item.archived_at is not null then perform private.fail('schedule_archived'); end if;
  if not private.can_act_for_owner(v_item.household_id, p_me.id, v_item.owner_id) then
    perform private.fail('forbidden');
  end if;
  if p_due_date is null or not exists (
    select 1 from private.item_due_dates(v_item.recurrence, v_item.starts_on, v_item.ends_on, p_due_date) d
    where d = p_due_date) then
    perform private.fail('not_found');
  end if;

  select * into v_occ from public.scheduled_occurrences o
  where o.scheduled_item_id = p_item_id and o.due_date = p_due_date
  for update;
  if coalesce(v_occ.version, 0) <> coalesce(p_expected_version, -1) then
    perform private.fail('conflict', jsonb_build_object('current_version', coalesce(v_occ.version, 0))::text);
  end if;
  return v_occ;
end;
$$;

-- Estado actual de una ocurrencia.
create function private.occurrence_status(p_household_id uuid, p_item_id uuid, p_due_date date)
returns table (status text, pending_amount numeric, confirmed_amount numeric, occurrence_version integer)
language sql
stable
security definer
set search_path = ''
as $$
  select r.status, r.pending_amount, r.confirmed_amount, r.occurrence_version
  from private.occurrence_rows(p_household_id, p_due_date) r
  where r.item_id = p_item_id and r.due_date = p_due_date;
$$;

-- Confirma (total o parcialmente) una fecha de un programado: crea el
-- movimiento real y lo enlaza, en una sola operación (IDEM-07).
--   p_complete: si el importe es menor a lo esperado, true = ya no se
--   espera el resto; false = queda pendiente lo que falta (parcial).
create function public.confirm_occurrence(
  p_request_id uuid,
  p_item_id uuid,
  p_due_date date,
  p_expected_version integer,
  p_amount numeric,
  p_operation_date date,
  p_account_id uuid,
  p_to_account_id uuid default null,
  p_category_id uuid default null,
  p_description text default null,
  p_complete boolean default false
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
  v_item public.scheduled_items;
  v_occ public.scheduled_occurrences;
  v_status text;
  v_account_owner uuid;
  v_category uuid;
  v_to uuid;
  v_type text;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_tx uuid;
  v_result record;
begin
  perform private.require_uid();
  select i.household_id into v_household from public.scheduled_items i where i.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'confirm_occurrence', jsonb_build_object(
    'item_id', p_item_id, 'due_date', p_due_date, 'expected_version', p_expected_version, 'amount', p_amount,
    'operation_date', p_operation_date, 'account_id', p_account_id, 'to_account_id', p_to_account_id,
    'category_id', p_category_id, 'description', v_desc, 'complete', p_complete), v_household);
  if v_replay is not null then return v_replay; end if;

  v_occ := private.lock_occurrence(v_me, p_item_id, p_due_date, p_expected_version);
  select * into v_item from public.scheduled_items i where i.id = p_item_id;

  select s.status into v_status from private.occurrence_status(v_household, p_item_id, p_due_date) s;
  if v_status not in ('pending', 'partial') then perform private.fail('occurrence_closed'); end if;
  if char_length(v_desc) > 120 then perform private.fail('invalid_input', 'text'); end if;

  -- El dinero sale de (o llega a) una cuenta del titular del programado.
  select a.owner_id into v_account_owner from public.accounts a
  where a.id = p_account_id and a.household_id = v_household;
  if not found then perform private.fail('not_found'); end if;
  if v_account_owner <> v_item.owner_id then perform private.fail('invalid_account', 'owner'); end if;

  if v_item.purpose = 'contribution' then
    v_to := coalesce(p_to_account_id, v_item.to_account_id);
    v_category := null;
  else
    v_to := null;
    v_category := coalesce(p_category_id, v_item.category_id);
  end if;

  v_type := private.prepare_capture(v_me, v_item.purpose, p_amount, p_operation_date, p_account_id,
                                    v_to, v_category, null, true);

  -- Se guarda el importe esperado de esta fecha: si después cambia el
  -- programado, lo ya confirmado no se vuelve a abrir.
  if v_occ.id is null then
    insert into public.scheduled_occurrences (household_id, scheduled_item_id, due_date, expected_amount, remainder_waived)
    values (v_household, p_item_id, p_due_date, v_item.expected_amount, coalesce(p_complete, false))
    returning * into v_occ;
  else
    update public.scheduled_occurrences
    set expected_amount = coalesce(expected_amount, v_item.expected_amount),
        remainder_waived = coalesce(p_complete, false), version = version + 1
    where id = v_occ.id
    returning * into v_occ;
  end if;

  insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id,
                                   category_id, description, recorded_by, updated_by, request_id,
                                   scheduled_occurrence_id)
  values (v_household, v_type, p_operation_date, p_amount, p_account_id, v_to,
          v_category, coalesce(v_desc, v_item.title), v_me.id, v_me.id, p_request_id, v_occ.id)
  returning id into v_tx;
  perform private.write_entries(v_tx);

  select * into v_result from private.occurrence_status(v_household, p_item_id, p_due_date);
  return private.idem_finish(p_request_id, jsonb_build_object(
    'transaction_id', v_tx, 'transaction_version', 1, 'occurrence_id', v_occ.id,
    'occurrence_version', v_occ.version, 'status', v_result.status, 'pending_amount', v_result.pending_amount));
end;
$$;

-- Cambia una fecha sin crear movimiento:
--   skip        ya no se espera (o, si era parcial, ya no se espera el resto)
--   reopen      vuelve a esperarse
--   set_amount  importe solo para esta fecha (nulo = el del programado)
create function public.update_occurrence(
  p_request_id uuid,
  p_item_id uuid,
  p_due_date date,
  p_expected_version integer,
  p_action text,
  p_amount numeric default null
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
  v_occ public.scheduled_occurrences;
  v_status text;
  v_waived boolean;
  v_amount numeric;
  v_result record;
begin
  perform private.require_uid();
  select i.household_id into v_household from public.scheduled_items i where i.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'update_occurrence', jsonb_build_object(
    'item_id', p_item_id, 'due_date', p_due_date, 'expected_version', p_expected_version,
    'action', p_action, 'amount', p_amount), v_household);
  if v_replay is not null then return v_replay; end if;

  if p_action is null or p_action not in ('skip', 'reopen', 'set_amount') then
    perform private.fail('invalid_input', 'action');
  end if;

  v_occ := private.lock_occurrence(v_me, p_item_id, p_due_date, p_expected_version);
  select s.status into v_status from private.occurrence_status(v_household, p_item_id, p_due_date) s;
  v_waived := coalesce(v_occ.remainder_waived, false);
  -- Importe de esta fecha (se guarda para que no cambie con el programado).
  select coalesce(v_occ.expected_amount, i.expected_amount) into v_amount
  from public.scheduled_items i where i.id = p_item_id;

  if p_action = 'skip' then
    if v_status not in ('pending', 'partial') then perform private.fail('occurrence_closed'); end if;
    v_waived := true;
  elsif p_action = 'reopen' then
    if not v_waived then perform private.fail('invalid_input', 'action'); end if;
    v_waived := false;
  else
    if p_amount is not null and not private.valid_amount(p_amount) then
      perform private.fail('invalid_input', 'amount');
    end if;
    v_amount := p_amount;
  end if;

  if v_occ.id is null then
    insert into public.scheduled_occurrences (household_id, scheduled_item_id, due_date, expected_amount, remainder_waived)
    values (v_household, p_item_id, p_due_date, v_amount, v_waived)
    returning * into v_occ;
  else
    update public.scheduled_occurrences
    set expected_amount = v_amount, remainder_waived = v_waived, version = version + 1
    where id = v_occ.id
    returning * into v_occ;
  end if;

  select * into v_result from private.occurrence_status(v_household, p_item_id, p_due_date);
  return private.idem_finish(p_request_id, jsonb_build_object(
    'occurrence_id', v_occ.id, 'occurrence_version', v_occ.version,
    'status', v_result.status, 'pending_amount', v_result.pending_amount));
end;
$$;

-- ---------------------------------------------------------------------
-- 9. RPC: apartados
-- ---------------------------------------------------------------------

-- Regla (C.3): al apartar o aumentar, la suma de apartados activos de la
-- cuenta no puede pasar su saldo. Bajar o liberar siempre se permite.
create function private.check_allocation_room(p_account_id uuid, p_exclude uuid, p_new_amount numeric)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_balance numeric;
  v_others numeric;
begin
  select coalesce(b.balance, 0) into v_balance from public.account_balances b where b.account_id = p_account_id;
  select coalesce(sum(al.amount), 0) into v_others from public.allocations al
  where al.account_id = p_account_id and al.released_at is null and al.id is distinct from p_exclude;
  if v_others + p_new_amount > coalesce(v_balance, 0) then
    perform private.fail('allocation_exceeds_balance');
  end if;
end;
$$;

create function public.create_allocation(
  p_request_id uuid,
  p_household_id uuid,
  p_account_id uuid,
  p_title text,
  p_purpose text,
  p_amount numeric,
  p_counts_as_available boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_acc public.accounts;
  v_title text := btrim(coalesce(p_title, ''));
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_allocation', jsonb_build_object(
    'household_id', p_household_id, 'account_id', p_account_id, 'title', v_title, 'purpose', p_purpose,
    'amount', p_amount, 'counts_as_available', p_counts_as_available), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if char_length(v_title) not between 1 and 60 then perform private.fail('invalid_input', 'title'); end if;
  if p_purpose is null or p_purpose not in ('savings_goal', 'commitment', 'emergency', 'other') then
    perform private.fail('invalid_input', 'purpose');
  end if;
  if not private.valid_amount(p_amount) then perform private.fail('invalid_input', 'amount'); end if;

  select * into v_acc from public.accounts a
  where a.id = p_account_id and a.household_id = p_household_id
  for update;
  if not found then perform private.fail('not_found'); end if;
  if v_acc.kind not in ('cash', 'checking', 'savings') then perform private.fail('invalid_account', 'kind'); end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;
  if not private.can_act_for_owner(p_household_id, v_me.id, v_acc.owner_id) then perform private.fail('forbidden'); end if;

  perform private.check_allocation_room(p_account_id, null, p_amount);

  insert into public.allocations (household_id, account_id, title, purpose, amount, counts_as_available, created_by, updated_by)
  values (p_household_id, p_account_id, v_title, p_purpose, p_amount, coalesce(p_counts_as_available, false), v_me.id, v_me.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

create function public.update_allocation(
  p_request_id uuid,
  p_allocation_id uuid,
  p_expected_version integer,
  p_title text,
  p_purpose text,
  p_amount numeric,
  p_counts_as_available boolean default false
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
  v_al public.allocations;
  v_acc public.accounts;
  v_title text := btrim(coalesce(p_title, ''));
begin
  perform private.require_uid();
  select al.household_id into v_household from public.allocations al where al.id = p_allocation_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'update_allocation', jsonb_build_object(
    'allocation_id', p_allocation_id, 'expected_version', p_expected_version, 'title', v_title,
    'purpose', p_purpose, 'amount', p_amount, 'counts_as_available', p_counts_as_available), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_al from public.allocations al where al.id = p_allocation_id;
  select * into v_acc from public.accounts a where a.id = v_al.account_id for update;
  select * into v_al from public.allocations al where al.id = p_allocation_id for update;
  if not private.can_act_for_owner(v_household, v_me.id, v_acc.owner_id) then perform private.fail('forbidden'); end if;
  if v_al.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_al.version)::text);
  end if;
  if v_al.released_at is not null then perform private.fail('allocation_released'); end if;
  if char_length(v_title) not between 1 and 60 then perform private.fail('invalid_input', 'title'); end if;
  if p_purpose is null or p_purpose not in ('savings_goal', 'commitment', 'emergency', 'other') then
    perform private.fail('invalid_input', 'purpose');
  end if;
  if not private.valid_amount(p_amount) then perform private.fail('invalid_input', 'amount'); end if;

  if p_amount > v_al.amount then
    perform private.check_allocation_room(v_al.account_id, v_al.id, p_amount);
  end if;

  update public.allocations
  set title = v_title, purpose = p_purpose, amount = p_amount,
      counts_as_available = coalesce(p_counts_as_available, false), updated_by = v_me.id, version = version + 1
  where id = p_allocation_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_allocation_id, 'version', v_al.version + 1));
end;
$$;

-- Liberar un apartado: el dinero vuelve a contar como disponible.
create function public.release_allocation(p_request_id uuid, p_allocation_id uuid, p_expected_version integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_al public.allocations;
  v_owner uuid;
begin
  perform private.require_uid();
  select al.household_id into v_household from public.allocations al where al.id = p_allocation_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'release_allocation', jsonb_build_object(
    'allocation_id', p_allocation_id, 'expected_version', p_expected_version), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_al from public.allocations al where al.id = p_allocation_id for update;
  select a.owner_id into v_owner from public.accounts a where a.id = v_al.account_id;
  if not private.can_act_for_owner(v_household, v_me.id, v_owner) then perform private.fail('forbidden'); end if;
  if v_al.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_al.version)::text);
  end if;
  if v_al.released_at is not null then perform private.fail('allocation_released'); end if;

  update public.allocations
  set released_at = now(), released_by = v_me.id, updated_by = v_me.id, version = version + 1
  where id = p_allocation_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_allocation_id, 'version', v_al.version + 1));
end;
$$;

-- ---------------------------------------------------------------------
-- 10. Row Level Security (D1: todo visible para integrantes activos)
-- ---------------------------------------------------------------------

alter table public.scheduled_items       enable row level security;
alter table public.scheduled_occurrences enable row level security;
alter table public.allocations           enable row level security;

create policy scheduled_items_select on public.scheduled_items
  for select to authenticated using (private.is_active_member(household_id));
create policy scheduled_occurrences_select on public.scheduled_occurrences
  for select to authenticated using (private.is_active_member(household_id));
create policy allocations_select on public.allocations
  for select to authenticated using (private.is_active_member(household_id));

-- ---------------------------------------------------------------------
-- 11. Permisos explícitos
-- ---------------------------------------------------------------------

revoke all on public.scheduled_items, public.scheduled_occurrences, public.allocations,
  public.account_allocation_totals
  from public, anon, authenticated;

grant select on public.scheduled_items, public.scheduled_occurrences, public.allocations,
  public.account_allocation_totals
  to authenticated;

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
  public.release_allocation(uuid, uuid, integer)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text)
  to authenticated;
