-- =====================================================================
-- FINANCIA · Entrega 5B: motor de proyección y simulador de compras
--
-- Todo es de solo lectura salvo el colchón de seguridad (D13):
--   * economic_owners.safety_cushion y set_safety_cushion.
--   * projection: saldo por quincena (hoy → 12 meses) con el mismo cálculo
--     que projected_balance (E.12): el final de cada quincena es igual al
--     disponible proyectado a esa fecha.
--   * what_if: la misma proyección con un escenario hipotético que no se
--     guarda (compras, ingresos extra, quitar un pago).
--   * simulate_purchase: contado, tarjeta, MSI, crédito y esperar y ahorrar,
--     cada una con su punto más bajo, colchón, costo y veredicto.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Colchón de seguridad (D13): importe fijo por titular, 0 por omisión
-- ---------------------------------------------------------------------
alter table public.economic_owners
  add column safety_cushion numeric(14, 2) not null default 0 check (safety_cushion >= 0);

comment on column public.economic_owners.safety_cushion is
  'Colchón de seguridad (D13): saldo mínimo que se quiere conservar. La vista "Juntos" suma los de sus titulares.';

create function public.set_safety_cushion(p_request_id uuid, p_owner_id uuid, p_amount numeric)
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
  select o.household_id into v_household from public.economic_owners o
  where o.id = p_owner_id and o.kind in ('member', 'shared');
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'set_safety_cushion', jsonb_build_object(
    'owner_id', p_owner_id, 'amount', p_amount), v_household);
  if v_replay is not null then return v_replay; end if;

  if not private.can_act_for_owner(v_household, v_me.id, p_owner_id) then
    perform private.fail('forbidden');
  end if;
  if p_amount is null or p_amount < 0 or p_amount <> round(p_amount, 2) or p_amount > 999999999999.99 then
    perform private.fail('invalid_input', 'amount');
  end if;

  update public.economic_owners o
  set safety_cushion = p_amount, version = o.version + 1
  where o.id = p_owner_id;

  return private.idem_finish(p_request_id, jsonb_build_object('owner_id', p_owner_id, 'safety_cushion', p_amount));
end;
$$;

-- ---------------------------------------------------------------------
-- 2. Auxiliares de la proyección
-- ---------------------------------------------------------------------

create function private.view_cushion(p_household_id uuid, p_owners uuid[])
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(o.safety_cushion), 0)::numeric(14, 2) from public.economic_owners o
  where o.household_id = p_household_id and o.id = any (p_owners);
$$;

-- Punto de partida y movimientos esperados de una vista: exactamente lo que
-- suma projected_balance. Lo vencido se pone hoy.
create function private.projection_base(p_household_id uuid, p_view text, p_owners uuid[], p_today date, p_until date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_real numeric;
  v_allocated numeric;
  v_events jsonb;
begin
  select coalesce(sum(b.balance), 0) into v_real
  from public.account_balances b
  where b.account_id in (select private.view_money_accounts(p_household_id, p_view, p_owners));

  select coalesce(sum(al.amount), 0) into v_allocated
  from public.allocations al
  where al.household_id = p_household_id and al.released_at is null and not al.counts_as_available
    and al.account_id in (select private.view_money_accounts(p_household_id, p_view, p_owners));

  select coalesce(jsonb_agg(x.e order by x.d, x.ord, x.label), '[]'::jsonb) into v_events
  from (
    select greatest(o.due_date, p_today) as d, 1 as ord, o.title as label,
           jsonb_build_object(
             'date', greatest(o.due_date, p_today), 'due_date', o.due_date,
             'amount', (case when o.direction = 'inflow' then o.pending_amount else -o.pending_amount end)::numeric(14, 2),
             'kind', o.purpose, 'label', o.title, 'item_id', o.item_id, 'owner_id', o.owner_id,
             'source', 'scheduled', 'overdue', o.due_date < p_today, 'is_estimate', o.amount_is_estimate) as e
    from private.view_occurrences(p_household_id, p_owners, p_until) o
    where o.pending_amount <> 0 and o.direction in ('inflow', 'outflow')
    union all
    select greatest(c.due_date, p_today), 2, c.title,
           jsonb_build_object(
             'date', greatest(c.due_date, p_today), 'due_date', c.due_date,
             'amount', (-c.pending)::numeric(14, 2),
             'kind', 'card_payment', 'label', c.title, 'account_id', c.account_id, 'owner_id', c.owner_id,
             'source', 'card', 'overdue', c.due_date < p_today, 'is_estimate', c.is_estimate)
    from private.view_card_commitments(p_household_id, p_owners, p_until, p_today) c
  ) x;

  return jsonb_build_object(
    'real', v_real::numeric(14, 2),
    'allocated', v_allocated::numeric(14, 2),
    'start', (v_real - v_allocated)::numeric(14, 2),
    'events', v_events);
end;
$$;

-- Corre los movimientos (con importe con signo) quincena por quincena.
-- Saldo de un día = inicio + todo lo que cae hasta ese día. El punto más
-- bajo de una quincena es el menor entre su saldo inicial y el saldo al
-- final de cada día con movimientos.
create function private.projection_run(
  p_start numeric,
  p_cushion numeric,
  p_events jsonb,
  p_today date,
  p_until date,
  p_detail boolean
)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with ev as (
    select (e ->> 'date')::date as d, (e ->> 'amount')::numeric as amt,
           coalesce(e ->> 'source', '') = 'scenario' as is_scn, e as raw, ord
    from jsonb_array_elements(coalesce(p_events, '[]'::jsonb)) with ordinality as t(e, ord)
    where (e ->> 'date')::date <= p_until
  ),
  days as (
    select ev.d, sum(ev.amt) as net from ev group by ev.d
  ),
  run as (
    select days.d, p_start + sum(days.net) over (order by days.d) as bal from days
  ),
  fq as (
    select x.fs, private.fortnight_end(x.fs) as fe, greatest(x.fs, p_today) as from_d
    from (
      select m::date + o.off as fs
      from generate_series(date_trunc('month', p_today::timestamp), date_trunc('month', p_until::timestamp), interval '1 month') m,
           (values (0), (15)) as o(off)
    ) x
    where x.fs >= private.fortnight_start(p_today) and x.fs <= p_until
  ),
  fn as (
    select f.fs, f.fe, f.from_d,
           p_start + coalesce((select sum(e.amt) from ev e where e.d < f.from_d), 0) as opening,
           coalesce((select sum(e.amt) from ev e where e.d between f.from_d and f.fe and not e.is_scn and e.amt > 0), 0) as income,
           coalesce((select -sum(e.amt) from ev e where e.d between f.from_d and f.fe and not e.is_scn and e.amt < 0), 0) as commitments,
           coalesce((select sum(e.amt) from ev e where e.d between f.from_d and f.fe and e.is_scn), 0) as scenario,
           p_start + coalesce((select sum(e.amt) from ev e where e.d <= f.fe), 0) as closing,
           (select r.bal from run r where r.d between f.from_d and f.fe order by r.bal, r.d limit 1) as min_bal,
           (select r.d from run r where r.d between f.from_d and f.fe order by r.bal, r.d limit 1) as min_d,
           case when p_detail then
             (select coalesce(jsonb_agg(e.raw order by e.d, e.ord), '[]'::jsonb) from ev e where e.d between f.from_d and f.fe)
           end as items
    from fq f
  ),
  fl as (
    select fn.*,
           case when fn.min_bal is not null and fn.min_bal < fn.opening then fn.min_bal else fn.opening end as lowest,
           case when fn.min_bal is not null and fn.min_bal < fn.opening then fn.min_d else fn.from_d end as lowest_date
    from fn
  ),
  lo as (
    select fl.lowest, fl.lowest_date, fl.fs from fl order by fl.lowest, fl.lowest_date limit 1
  )
  select jsonb_build_object(
    'start', p_start::numeric(14, 2),
    'cushion', p_cushion::numeric(14, 2),
    'until', p_until,
    'lowest', (select lo.lowest::numeric(14, 2) from lo),
    'lowest_date', (select lo.lowest_date from lo),
    'lowest_fortnight', (select lo.fs from lo),
    'below_cushion', (select count(*) from fl where fl.lowest < p_cushion),
    'below_zero', (select count(*) from fl where fl.lowest < 0),
    'closing', (select fl.closing::numeric(14, 2) from fl order by fl.fs desc limit 1),
    'fortnights', (select coalesce(jsonb_agg(
        jsonb_build_object(
          'fortnight', fl.fs, 'start_date', fl.from_d, 'end_date', fl.fe,
          'opening', fl.opening::numeric(14, 2), 'income', fl.income::numeric(14, 2),
          'commitments', fl.commitments::numeric(14, 2), 'scenario', fl.scenario::numeric(14, 2),
          'closing', fl.closing::numeric(14, 2), 'lowest', fl.lowest::numeric(14, 2),
          'lowest_date', fl.lowest_date, 'below_cushion', fl.lowest < p_cushion)
        || case when p_detail then jsonb_build_object('items', fl.items) else '{}'::jsonb end
        order by fl.fs), '[]'::jsonb) from fl));
$$;

-- Valida la vista y arma la proyección base.
create function private.projection_context(p_household_id uuid, p_view text, p_owner_id uuid, p_months integer)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_today date := private.today_mx();
  v_owners uuid[];
  v_until date;
  v_base jsonb;
begin
  if p_months is null or p_months not between 1 and 12 then
    perform private.fail('invalid_input', 'months');
  end if;
  v_owners := private.view_owners(p_household_id, p_view, p_owner_id);
  v_until := private.fortnight_end((v_today + make_interval(months => p_months))::date);
  v_base := private.projection_base(p_household_id, p_view, v_owners, v_today, v_until);
  return v_base || jsonb_build_object(
    'view', p_view, 'owner_id', p_owner_id, 'owners', to_jsonb(v_owners),
    'today', v_today, 'until', v_until,
    'cushion', private.view_cushion(p_household_id, v_owners));
end;
$$;

-- Movimientos hipotéticos de un escenario (D: no se guardan).
--   {"events": [{"date", "amount", "direction": inflow|outflow, "label"}],
--    "skip":   [{"item_id", "due_date"}]}
create function private.apply_scenario(p_household_id uuid, p_ctx jsonb, p_scenario jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_today date := (p_ctx ->> 'today')::date;
  v_until date := (p_ctx ->> 'until')::date;
  v_events jsonb := p_ctx -> 'events';
  v_extra jsonb := '[]'::jsonb;
  v_skip jsonb := coalesce(p_scenario -> 'skip', '[]'::jsonb);
  e jsonb;
  v_date date;
  v_amount numeric;
  v_label text;
  v_matched integer;
begin
  if p_scenario is null or jsonb_typeof(p_scenario) <> 'object'
     or jsonb_typeof(coalesce(p_scenario -> 'events', '[]'::jsonb)) <> 'array'
     or jsonb_typeof(v_skip) <> 'array'
     or jsonb_array_length(coalesce(p_scenario -> 'events', '[]'::jsonb)) > 20
     or jsonb_array_length(v_skip) > 20 then
    perform private.fail('invalid_input', 'scenario');
  end if;

  for e in select x from jsonb_array_elements(coalesce(p_scenario -> 'events', '[]'::jsonb)) x loop
    begin
      v_date := (e ->> 'date')::date;
      v_amount := (e ->> 'amount')::numeric;
    exception when others then
      perform private.fail('invalid_input', 'scenario');
    end;
    v_label := nullif(btrim(coalesce(e ->> 'label', '')), '');
    if v_date is null or v_date < v_today or v_date > v_until then
      perform private.fail('invalid_input', 'date');
    end if;
    if v_amount is null or v_amount <= 0 or v_amount <> round(v_amount, 2) or v_amount > 999999999999.99 then
      perform private.fail('invalid_input', 'amount');
    end if;
    if coalesce(e ->> 'direction', '') not in ('inflow', 'outflow') or char_length(v_label) > 120 then
      perform private.fail('invalid_input', 'scenario');
    end if;
    v_extra := v_extra || jsonb_build_array(jsonb_build_object(
      'date', v_date, 'due_date', v_date,
      'amount', case when e ->> 'direction' = 'inflow' then v_amount else -v_amount end,
      'kind', case when e ->> 'direction' = 'inflow' then 'scenario_income' else 'scenario_expense' end,
      'label', coalesce(v_label, case when e ->> 'direction' = 'inflow' then 'Ingreso hipotético' else 'Gasto hipotético' end),
      'source', 'scenario'));
  end loop;

  -- Quitar un pago: cada uno debe ser una ocurrencia pendiente de la vista
  -- (programado, acuerdo o tanda).
  for e in select x from jsonb_array_elements(v_skip) x loop
    begin
      v_date := (e ->> 'due_date')::date;
      perform (e ->> 'item_id')::uuid;
    exception when others then
      perform private.fail('invalid_input', 'skip');
    end;
    select count(*) into v_matched from jsonb_array_elements(v_events) b
    where b ->> 'source' = 'scheduled' and b ->> 'item_id' = e ->> 'item_id' and (b ->> 'due_date')::date = v_date;
    if v_matched = 0 then
      perform private.fail('invalid_input', 'skip');
    end if;
  end loop;

  select coalesce(jsonb_agg(b order by o), '[]'::jsonb) into v_events
  from jsonb_array_elements(v_events) with ordinality as t(b, o)
  where not exists (
    select 1 from jsonb_array_elements(v_skip) s
    where b ->> 'source' = 'scheduled' and b ->> 'item_id' = s ->> 'item_id'
      and (b ->> 'due_date')::date = (s ->> 'due_date')::date);

  return jsonb_build_object('events', v_events || v_extra, 'extra', v_extra,
    'skipped', (select coalesce(jsonb_agg(b), '[]'::jsonb) from jsonb_array_elements(p_ctx -> 'events') b
                where exists (select 1 from jsonb_array_elements(v_skip) s
                              where b ->> 'source' = 'scheduled' and b ->> 'item_id' = s ->> 'item_id'
                                and (b ->> 'due_date')::date = (s ->> 'due_date')::date)));
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Proyección y "¿Qué pasa si…?" (solo lectura)
-- ---------------------------------------------------------------------

create function public.projection(p_household_id uuid, p_view text, p_owner_id uuid, p_months integer default 12)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx jsonb;
begin
  perform private.require_active_member(p_household_id);
  v_ctx := private.projection_context(p_household_id, p_view, p_owner_id, p_months);
  return jsonb_build_object(
    'view', p_view, 'owner_id', p_owner_id, 'today', v_ctx -> 'today',
    'real', v_ctx -> 'real', 'allocated', v_ctx -> 'allocated', 'is_estimate', true)
    || private.projection_run((v_ctx ->> 'start')::numeric, (v_ctx ->> 'cushion')::numeric, v_ctx -> 'events',
                              (v_ctx ->> 'today')::date, (v_ctx ->> 'until')::date, true);
end;
$$;

create function public.what_if(p_household_id uuid, p_view text, p_owner_id uuid, p_scenario jsonb, p_months integer default 12)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx jsonb;
  v_scn jsonb;
  v_base jsonb;
  v_with jsonb;
begin
  perform private.require_active_member(p_household_id);
  v_ctx := private.projection_context(p_household_id, p_view, p_owner_id, p_months);
  v_scn := private.apply_scenario(p_household_id, v_ctx, p_scenario);
  v_base := private.projection_run((v_ctx ->> 'start')::numeric, (v_ctx ->> 'cushion')::numeric, v_ctx -> 'events',
                                   (v_ctx ->> 'today')::date, (v_ctx ->> 'until')::date, false);
  v_with := private.projection_run((v_ctx ->> 'start')::numeric, (v_ctx ->> 'cushion')::numeric, v_scn -> 'events',
                                   (v_ctx ->> 'today')::date, (v_ctx ->> 'until')::date, true);
  return jsonb_build_object(
    'view', p_view, 'owner_id', p_owner_id, 'today', v_ctx -> 'today', 'is_estimate', true,
    'events', v_scn -> 'extra', 'skipped', v_scn -> 'skipped',
    'without', v_base, 'with', v_with,
    'difference', jsonb_build_object(
      'lowest', ((v_with ->> 'lowest')::numeric - (v_base ->> 'lowest')::numeric)::numeric(14, 2),
      'closing', ((v_with ->> 'closing')::numeric - (v_base ->> 'closing')::numeric)::numeric(14, 2)),
    'verdict', private.sim_verdict((v_with ->> 'lowest')::numeric, (v_ctx ->> 'cushion')::numeric));
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Simulador de compras
-- ---------------------------------------------------------------------

-- Veredicto (plan 5B): debajo de cero → no conviene; debajo del colchón →
-- se puede, pero queda justo; si no, se puede.
create function private.sim_verdict(p_lowest numeric, p_cushion numeric)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_lowest < 0 then 'not_now'
              when p_lowest < p_cushion then 'tight'
              else 'ok' end;
$$;

-- Tarjeta de la simulación: de crédito, del espacio, de un titular de la
-- vista y sin archivar.
create function private.sim_card(p_household_id uuid, p_owners uuid[], p_account_id uuid)
returns public.accounts
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_acc public.accounts;
begin
  select * into v_acc from public.accounts a where a.id = p_account_id and a.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if not exists (select 1 from public.credit_card_details d where d.account_id = p_account_id) then
    perform private.fail('invalid_account', 'not_card');
  end if;
  if not (v_acc.owner_id = any (p_owners)) then perform private.fail('invalid_account', 'owner'); end if;
  if v_acc.archived_at is not null then perform private.fail('account_archived'); end if;
  return v_acc;
end;
$$;

-- Pagos hipotéticos de cada alternativa: [{date, amount (positivo), label, kind}].
create function private.sim_payments(
  p_key text,
  p_amount numeric,
  p_date date,
  p_card public.accounts,
  p_months integer,
  p_loan jsonb,
  p_save numeric,
  p_saved numeric,
  p_today date
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_out jsonb := '[]'::jsonb;
  v_cut date;
  v_i0 integer;
  v_inst numeric;
  v_last numeric;
  r record;
  k integer;
  v_down numeric;
  v_rate numeric;
  v_n integer;
  v_freq text;
  v_i numeric;
  v_principal numeric;
  v_pay numeric;
  v_bal numeric;
  v_int numeric;
  v_this numeric;
  v_need numeric;
  v_d date;
begin
  if p_key = 'cash' then
    return jsonb_build_array(jsonb_build_object('date', p_date, 'amount', p_amount, 'label', 'Pago de contado', 'kind', 'purchase'));

  elsif p_key = 'card' then
    v_cut := private.card_cycle_cutoff(p_card.id, p_date);
    if v_cut is null then perform private.fail('invalid_input', 'date'); end if;
    select jsonb_build_array(jsonb_build_object('date', c.due_date, 'amount', p_amount,
             'label', 'Pago de ' || p_card.name, 'kind', 'card_payment', 'cutoff_date', c.cutoff_date))
      into v_out
    from private.card_cycle_list(p_card.id, p_date) c where c.cutoff_date = v_cut;
    return v_out;

  elsif p_key = 'msi' then
    -- Mismo redondeo que un MSI real: cada mensualidad se trunca al
    -- centavo y la última absorbe la diferencia; la primera cae en el corte
    -- del ciclo de la compra.
    v_cut := private.card_cycle_cutoff(p_card.id, p_date);
    if v_cut is null then perform private.fail('invalid_input', 'date'); end if;
    v_inst := trunc(p_amount / p_months, 2);
    v_last := p_amount - v_inst * (p_months - 1);
    if v_inst <= 0 then perform private.fail('invalid_input', 'amount'); end if;
    k := 0;
    for r in
      select c.cutoff_date, c.due_date from private.card_cycle_list(p_card.id, (p_date + make_interval(months => p_months + 2))::date) c
      where c.cutoff_date >= v_cut order by c.idx
    loop
      exit when k >= p_months;
      k := k + 1;
      v_out := v_out || jsonb_build_array(jsonb_build_object('date', r.due_date,
        'amount', case when k = p_months then v_last else v_inst end,
        'label', 'Mensualidad ' || k || ' de ' || p_months || ' (' || p_card.name || ')',
        'kind', 'msi_installment', 'cutoff_date', r.cutoff_date));
    end loop;
    return v_out;

  elsif p_key = 'loan' then
    v_down := coalesce((p_loan ->> 'down_payment')::numeric, 0);
    v_rate := (p_loan ->> 'annual_rate')::numeric;
    v_n := (p_loan ->> 'payments')::integer;
    v_freq := coalesce(p_loan ->> 'frequency', 'monthly');
    v_i := v_rate / 100 / case when v_freq = 'monthly' then 12 else 24 end;
    v_principal := p_amount - v_down;
    if v_down > 0 then
      v_out := jsonb_build_array(jsonb_build_object('date', p_date, 'amount', v_down, 'label', 'Enganche', 'kind', 'down_payment'));
    end if;
    -- Pago fijo: P·i / (1 − (1 + i)^−n), redondeado al centavo; el interés
    -- de cada periodo se redondea y el último pago liquida el saldo.
    if v_i = 0 then
      v_pay := round(v_principal / v_n, 2);
    else
      v_pay := round(v_principal * v_i / (1 - power(1 + v_i, -v_n)), 2);
    end if;
    v_bal := v_principal;
    for k in 1 .. v_n loop
      v_int := round(v_bal * v_i, 2);
      v_this := case when k = v_n then v_bal + v_int else v_pay end;
      v_bal := v_bal - (v_this - v_int);
      v_d := case when v_freq = 'monthly' then (p_date + make_interval(months => k))::date else p_date + 15 * k end;
      v_out := v_out || jsonb_build_array(jsonb_build_object('date', v_d, 'amount', v_this,
        'interest', v_int, 'label', 'Pago ' || k || ' de ' || v_n || ' del crédito', 'kind', 'loan_payment'));
    end loop;
    return v_out;

  elsif p_key = 'wait' then
    -- Apartar X por quincena desde la fecha elegida (luego, al inicio de cada
    -- quincena) hasta juntar lo que falta; ese día se compra con lo apartado.
    v_need := p_amount - least(p_saved, p_amount);
    v_d := greatest(p_date, p_today);
    while v_need > 0 loop
      v_this := least(p_save, v_need);
      v_out := v_out || jsonb_build_array(jsonb_build_object('date', v_d, 'amount', v_this,
        'label', 'Apartar para la compra', 'kind', 'set_aside'));
      v_need := v_need - v_this;
      v_d := private.fortnight_end(v_d) + 1;
      exit when jsonb_array_length(v_out) >= 240;
    end loop;
    return v_out;
  end if;
  perform private.fail('invalid_input', 'alternative');
end;
$$;

create function public.simulate_purchase(
  p_household_id uuid,
  p_view text,
  p_owner_id uuid,
  p_amount numeric,
  p_date date,
  p_options jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx jsonb;
  v_today date;
  v_until date;
  v_cushion numeric;
  v_owners uuid[];
  v_opt jsonb := coalesce(p_options, '{}'::jsonb);
  v_card public.accounts;
  v_msi_card public.accounts;
  v_months integer;
  v_loan jsonb;
  v_save numeric;
  v_goal public.savings_goals;
  v_saved numeric := 0;
  v_base jsonb;
  v_alts jsonb := '[]'::jsonb;
  v_key text;
  v_pay jsonb;
  v_events jsonb;
  v_run jsonb;
  v_reasons jsonb;
  v_avail boolean;
  v_missing text;
  v_total numeric;
  v_interest numeric;
  v_upfront numeric;
  v_debt numeric;
  v_beyond integer;
  v_max_fn numeric;
  v_purchase_date date;
  v_verdict text;
begin
  perform private.require_active_member(p_household_id);
  if jsonb_typeof(v_opt) <> 'object' then perform private.fail('invalid_input', 'options'); end if;
  v_ctx := private.projection_context(p_household_id, p_view, p_owner_id, 12);
  v_today := (v_ctx ->> 'today')::date;
  v_until := (v_ctx ->> 'until')::date;
  v_cushion := (v_ctx ->> 'cushion')::numeric;
  select array_agg(x::uuid) into v_owners from jsonb_array_elements_text(v_ctx -> 'owners') x;

  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) or p_amount > 999999999999.99 then
    perform private.fail('invalid_input', 'amount');
  end if;
  if p_date is null or p_date < v_today or p_date > (v_today + interval '12 months')::date then
    perform private.fail('invalid_input', 'date');
  end if;

  -- Opciones (todo se valida antes de calcular).
  begin
    if v_opt ? 'card_account_id' and v_opt ->> 'card_account_id' is not null then
      v_card := private.sim_card(p_household_id, v_owners, (v_opt ->> 'card_account_id')::uuid);
    end if;
    if v_opt ? 'msi_months' and v_opt ->> 'msi_months' is not null then
      v_months := (v_opt ->> 'msi_months')::integer;
      v_msi_card := case when v_opt ->> 'msi_account_id' is not null
                         then private.sim_card(p_household_id, v_owners, (v_opt ->> 'msi_account_id')::uuid)
                         else v_card end;
    end if;
    v_loan := v_opt -> 'loan';
    if v_loan is not null and jsonb_typeof(v_loan) = 'null' then v_loan := null; end if;
    v_save := (v_opt ->> 'save_per_fortnight')::numeric;
  exception
    when invalid_text_representation or numeric_value_out_of_range or invalid_parameter_value then
      perform private.fail('invalid_input', 'options');
  end;
  if v_months is not null and (v_months not between 3 and 24 or v_msi_card.id is null) then
    perform private.fail('invalid_input', 'msi_months');
  end if;
  if v_loan is not null then
    begin
      if jsonb_typeof(v_loan) <> 'object'
         or coalesce((v_loan ->> 'down_payment')::numeric, 0) < 0
         or coalesce((v_loan ->> 'down_payment')::numeric, 0) >= p_amount
         or coalesce((v_loan ->> 'down_payment')::numeric, 0) <> round(coalesce((v_loan ->> 'down_payment')::numeric, 0), 2)
         or (v_loan ->> 'annual_rate')::numeric is null
         or (v_loan ->> 'annual_rate')::numeric not between 0 and 300
         or (v_loan ->> 'payments')::integer is null
         or (v_loan ->> 'payments')::integer not between 1 and 120
         or coalesce(v_loan ->> 'frequency', 'monthly') not in ('monthly', 'fortnightly') then
        perform private.fail('invalid_input', 'loan');
      end if;
    exception
      when invalid_text_representation or numeric_value_out_of_range then
        perform private.fail('invalid_input', 'loan');
    end;
  end if;
  if v_save is not null and (v_save <= 0 or v_save <> round(v_save, 2) or v_save > 999999999999.99) then
    perform private.fail('invalid_input', 'save_per_fortnight');
  end if;
  if v_opt ->> 'goal_id' is not null then
    begin
      select * into v_goal from public.savings_goals g
      where g.id = (v_opt ->> 'goal_id')::uuid and g.household_id = p_household_id;
    exception when invalid_text_representation then
      perform private.fail('invalid_input', 'goal_id');
    end;
    if v_goal.id is null then perform private.fail('not_found'); end if;
    select s.from_allocations + s.from_accounts into v_saved from private.goal_saved(v_goal.id) s;
  end if;

  v_base := private.projection_run((v_ctx ->> 'start')::numeric, v_cushion, v_ctx -> 'events', v_today, v_until, false);

  foreach v_key in array array['cash', 'card', 'msi', 'loan', 'wait'] loop
    v_missing := case
      when v_key = 'card' and v_card.id is null then 'card_account_id'
      when v_key = 'msi' and v_months is null then 'msi_months'
      when v_key = 'loan' and v_loan is null then 'loan'
      when v_key = 'wait' and v_save is null then 'save_per_fortnight'
    end;
    v_avail := v_missing is null;
    if not v_avail then
      v_alts := v_alts || jsonb_build_array(jsonb_build_object('key', v_key, 'available', false, 'missing', v_missing));
      continue;
    end if;

    v_pay := private.sim_payments(v_key, p_amount, p_date,
                                  case when v_key = 'msi' then v_msi_card else v_card end,
                                  v_months, v_loan, v_save, v_saved, v_today);
    select coalesce(jsonb_agg(p || jsonb_build_object('amount', -(p ->> 'amount')::numeric, 'source', 'scenario',
                                                      'due_date', p ->> 'date')), '[]'::jsonb)
      into v_events
    from jsonb_array_elements(v_pay) p;
    v_run := private.projection_run((v_ctx ->> 'start')::numeric, v_cushion, (v_ctx -> 'events') || v_events,
                                    v_today, v_until, false);

    select coalesce(sum((p ->> 'amount')::numeric), 0),
           coalesce(sum((p ->> 'interest')::numeric), 0),
           coalesce(sum((p ->> 'amount')::numeric) filter (where (p ->> 'date')::date = p_date and v_key in ('cash', 'loan')), 0),
           count(*) filter (where (p ->> 'date')::date > v_until)
      into v_total, v_interest, v_upfront, v_beyond
    from jsonb_array_elements(v_pay) p;
    select coalesce(max(-(f ->> 'scenario')::numeric), 0) into v_max_fn
    from jsonb_array_elements(v_run -> 'fortnights') f;
    v_debt := case v_key when 'card' then p_amount when 'msi' then p_amount
                         when 'loan' then p_amount - coalesce((v_loan ->> 'down_payment')::numeric, 0) else 0 end;
    v_purchase_date := case when v_key = 'wait'
                            then coalesce((select max((p ->> 'date')::date) from jsonb_array_elements(v_pay) p), greatest(p_date, v_today))
                            else p_date end;
    v_verdict := private.sim_verdict((v_run ->> 'lowest')::numeric, v_cushion);

    v_reasons := '[]'::jsonb;
    if (v_run ->> 'lowest')::numeric < 0 then
      v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('code', 'goes_negative',
        'amount', v_run -> 'lowest', 'date', v_run -> 'lowest_date'));
    elsif (v_run ->> 'lowest')::numeric < v_cushion then
      v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('code', 'below_cushion',
        'amount', v_run -> 'lowest', 'date', v_run -> 'lowest_date', 'cushion', v_cushion,
        'fortnights', v_run -> 'below_cushion'));
    else
      v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('code', 'stays_above',
        'amount', v_run -> 'lowest', 'date', v_run -> 'lowest_date', 'cushion', v_cushion));
    end if;
    if (v_base ->> 'lowest')::numeric < 0 then
      v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('code', 'base_negative',
        'amount', v_base -> 'lowest', 'date', v_base -> 'lowest_date'));
    end if;
    if v_interest > 0 then
      v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('code', 'interest', 'amount', v_interest::numeric(14, 2)));
    end if;
    if v_beyond > 0 then
      v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('code', 'beyond_horizon', 'count', v_beyond));
    end if;
    if v_key = 'wait' then
      v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('code', 'wait_until',
        'date', v_purchase_date, 'fortnights', jsonb_array_length(v_pay), 'saved', v_saved::numeric(14, 2)));
    elsif v_saved > 0 then
      v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('code', 'savings_not_used', 'amount', v_saved::numeric(14, 2)));
    end if;

    v_alts := v_alts || jsonb_build_array(jsonb_build_object(
      'key', v_key, 'available', true,
      'account_id', case when v_key = 'card' then v_card.id when v_key = 'msi' then v_msi_card.id end,
      'purchase_date', v_purchase_date,
      'upfront', v_upfront::numeric(14, 2),
      'payments_count', jsonb_array_length(v_pay),
      'first_payment_date', (select min((p ->> 'date')::date) from jsonb_array_elements(v_pay) p),
      'last_payment_date', (select max((p ->> 'date')::date) from jsonb_array_elements(v_pay) p),
      'max_per_fortnight', v_max_fn::numeric(14, 2),
      'interest', v_interest::numeric(14, 2),
      'total_cost', (v_total)::numeric(14, 2),
      'new_debt', v_debt::numeric(14, 2),
      'lowest', v_run -> 'lowest', 'lowest_date', v_run -> 'lowest_date',
      'lowest_fortnight', v_run -> 'lowest_fortnight',
      'below_cushion', v_run -> 'below_cushion', 'closing', v_run -> 'closing',
      'verdict', v_verdict, 'reasons', v_reasons,
      'payments', v_pay,
      'fortnights', (select jsonb_agg(jsonb_build_object('fortnight', f -> 'fortnight', 'end_date', f -> 'end_date',
                                                         'closing', f -> 'closing', 'lowest', f -> 'lowest',
                                                         'scenario', f -> 'scenario', 'below_cushion', f -> 'below_cushion')
                                      order by f ->> 'fortnight')
                     from jsonb_array_elements(v_run -> 'fortnights') f)));
  end loop;

  return jsonb_build_object(
    'view', p_view, 'owner_id', p_owner_id, 'today', v_today, 'until', v_until,
    'amount', p_amount, 'date', p_date, 'cushion', v_cushion::numeric(14, 2),
    'goal_id', v_goal.id, 'goal_saved', v_saved::numeric(14, 2), 'is_estimate', true,
    'base', jsonb_build_object('lowest', v_base -> 'lowest', 'lowest_date', v_base -> 'lowest_date',
                               'below_cushion', v_base -> 'below_cushion', 'closing', v_base -> 'closing',
                               'verdict', private.sim_verdict((v_base ->> 'lowest')::numeric, v_cushion)),
    'alternatives', v_alts);
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Seguridad: permisos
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
  public.tanda_share_detail(uuid),
  -- Fase 5A
  public.create_savings_goal(uuid, uuid, uuid, text, text, numeric, date, text, text, boolean, text),
  public.update_savings_goal(uuid, uuid, integer, text, numeric, date, text, text, boolean, text),
  public.set_savings_goal_status(uuid, uuid, integer, text, boolean),
  public.set_goal_thinking(uuid, uuid, integer, boolean),
  public.allocate_to_goal(uuid, uuid, uuid, numeric),
  public.set_goal_account(uuid, uuid, uuid, boolean),
  public.purchase_savings_goal(uuid, uuid, integer, uuid, date, numeric, uuid, uuid, text),
  public.goals_overview(uuid),
  public.goal_detail(uuid),
  -- Fase 5B
  public.set_safety_cushion(uuid, uuid, numeric),
  public.projection(uuid, text, uuid, integer),
  public.what_if(uuid, text, uuid, jsonb, integer),
  public.simulate_purchase(uuid, text, uuid, numeric, date, jsonb)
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

