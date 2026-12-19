-- =====================================================================
-- FINANCIA · Fase 7C (parte 1) — Pregúntale a FINANCIA: preguntas guiadas
--
-- Una sola función de lectura, public.assistant_answer, responde las
-- preguntas frecuentes del Módulo 10 con frases y cifras calculadas por la
-- base, usando las funciones que ya existen (disponible, simulador, deudas,
-- metas, ahorro común). No escribe nada, no usa IA y no envía datos fuera.
-- Cada respuesta trae sus cifras (figures) para que, si más adelante se
-- autoriza la IA (parte 2), se pueda comprobar que solo cita estas cifras.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Auxiliares de redacción
-- ---------------------------------------------------------------------

-- $1,234.50 (en negativo: -$1,234.50)
create function private.asst_money(p_amount numeric)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_amount < 0 then '-' else '' end
         || '$' || to_char(abs(coalesce(p_amount, 0)), 'FM999,999,999,990.00');
$$;

-- 18 de diciembre
create function private.asst_date(p_date date)
returns text
language sql
immutable
set search_path = ''
as $$
  select extract(day from p_date)::int || ' de '
         || (array['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto',
                   'septiembre', 'octubre', 'noviembre', 'diciembre'])[extract(month from p_date)::int];
$$;

create function private.asst_fig(p_label text, p_amount numeric)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object('label', p_label, 'amount', coalesce(p_amount, 0)::numeric(14, 2));
$$;

-- Cifras de dinero de un texto que NO aparecen entre las cifras calculadas.
-- Vacío = el texto solo cita cifras de la base. (Lo usará también la IA, 7C-2.)
create function private.asst_unbacked_amounts(p_text text, p_figures jsonb)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select coalesce(array_agg(m.txt order by m.ord), '{}')
  from regexp_matches(coalesce(p_text, ''), '\$\s?[0-9][0-9,]*(?:\.[0-9]{1,2})?', 'g') with ordinality as m0(arr, ord)
  cross join lateral (select m0.arr[1] as txt, m0.ord) m
  where not exists (
    select 1 from jsonb_array_elements(coalesce(p_figures, '[]'::jsonb)) f
    where abs((f ->> 'amount')::numeric) = replace(replace(replace(m.txt, '$', ''), ',', ''), ' ', '')::numeric);
$$;

-- Pagos pendientes (programados y tarjetas) de una vista con fecha hasta p_until.
create function private.asst_pending_outflows(p_household_id uuid, p_owners uuid[], p_until date, p_today date)
returns table (due_date date, title text, pending numeric, unknown_amount boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select o.due_date, o.title, coalesce(o.pending_amount, 0), o.expected_amount is null
  from private.view_occurrences(p_household_id, p_owners, p_until) o
  where o.direction = 'outflow' and o.status in ('pending', 'partial')
    and (o.pending_amount > 0 or o.expected_amount is null)
  union all
  select c.due_date, c.title, c.pending, false
  from private.view_card_commitments(p_household_id, p_owners, p_until, p_today) c
  where c.pending > 0;
$$;

-- ---------------------------------------------------------------------
-- 2. La función que responde
-- ---------------------------------------------------------------------

-- Preguntas: disponible, antes_quincena, comprar (params.amount),
-- deudas, ahorrado, vencen_semana, aportado, corresponde.
-- params.view: 'member' (tu dinero, por omisión) o 'joint' (Juntos).
create function public.assistant_answer(p_household_id uuid, p_question text, p_params jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_today date := private.today_mx();
  v_params jsonb := coalesce(p_params, '{}'::jsonb);
  v_view text;
  v_my_owner uuid;
  v_owner uuid;
  v_owners uuid[];
  v_you text;        -- Tienes / Tienen
  v_lines text[] := '{}';
  v_fig jsonb := '[]'::jsonb;
  v_link text;
  v_link_label text;
  v_insufficient boolean := false;
  v_sources text[] := '{}';
  r jsonb;
  v_alt jsonb;
  v_amount numeric;
  v_total numeric;
  v_overdue numeric;
  v_count integer;
  v_unknown integer;
  v_end date;
  v_ws date;
  v_line text;
  v_i integer;
  x record;
begin
  v_me := private.require_active_member(p_household_id);
  if jsonb_typeof(v_params) <> 'object' then
    perform private.fail('invalid_input', 'params');
  end if;
  v_view := coalesce(v_params ->> 'view', 'member');
  if v_view not in ('member', 'joint') then
    perform private.fail('invalid_input', 'view');
  end if;
  select o.id into v_my_owner from public.economic_owners o
  where o.household_id = p_household_id and o.member_id = v_me.id;
  v_owner := case when v_view = 'member' then v_my_owner end;
  v_owners := private.view_owners(p_household_id, v_view, v_owner);
  v_you := case when v_view = 'member' then 'Tienes' else 'Tienen' end;

  case p_question

  -- ¿Cuánto dinero tengo disponible?
  when 'disponible' then
    v_sources := array['availability'];
    v_link := '/';
    v_link_label := 'Ver en Inicio';
    if not exists (select 1 from private.view_money_accounts(p_household_id, v_view, v_owners)) then
      v_insufficient := true;
      v_lines := array['Aún no hay cuentas de dinero registradas, así que no hay información suficiente para calcularlo. Agrega una en Cuentas.'];
      v_link := '/cuentas';
      v_link_label := 'Ir a Cuentas';
    else
      r := public.availability(p_household_id, v_view, v_owner);
      v_lines := v_lines || (v_you || ' disponible ' || private.asst_money((r ->> 'available')::numeric)
        || ' hasta el ' || private.asst_date((r ->> 'horizon')::date)
        || case r ->> 'horizon_reason'
             when 'next_income' then ' (tu próximo ingreso).'
             when 'no_income' then ' (fin de quincena; no hay un ingreso programado).'
             else ' (fin de mes).' end);
      v_lines := v_lines || ('Es lo que hay en las cuentas (' || private.asst_money((r ->> 'real')::numeric)
        || ') menos lo apartado (' || private.asst_money((r ->> 'allocated')::numeric)
        || ') y lo comprometido hasta esa fecha (' || private.asst_money((r ->> 'committed')::numeric) || ').');
      v_fig := v_fig || private.asst_fig('Disponible', (r ->> 'available')::numeric)
                     || private.asst_fig('En cuentas', (r ->> 'real')::numeric)
                     || private.asst_fig('Apartado', (r ->> 'allocated')::numeric)
                     || private.asst_fig('Comprometido', (r ->> 'committed')::numeric);
      if (r ->> 'overdue')::numeric > 0 then
        v_lines := v_lines || ('De lo comprometido, ' || private.asst_money((r ->> 'overdue')::numeric) || ' ya venció.');
        v_fig := v_fig || private.asst_fig('Vencido', (r ->> 'overdue')::numeric);
      end if;
      if (r ->> 'unknown_amount_count')::int > 0 then
        v_lines := v_lines || ('Hay ' || (r ->> 'unknown_amount_count') || ' pago(s) sin importe definido que no se cuentan.');
      end if;
    end if;

  -- ¿Cuánto debo antes de la siguiente quincena?
  when 'antes_quincena' then
    v_sources := array['planned_occurrences', 'card_commitments'];
    v_link := '/planeacion';
    v_link_label := 'Ver Planeación';
    v_end := private.fortnight_end(v_today);
    select coalesce(sum(p.pending), 0), coalesce(sum(p.pending) filter (where p.due_date < v_today), 0),
           count(*) filter (where not p.unknown_amount), count(*) filter (where p.unknown_amount)
      into v_total, v_overdue, v_count, v_unknown
    from private.asst_pending_outflows(p_household_id, v_owners, v_end, v_today) p;
    v_fig := v_fig || private.asst_fig('Por pagar en la quincena', v_total);
    if v_count = 0 then
      v_lines := v_lines || ('No ' || lower(v_you) || ' pagos pendientes antes de que termine esta quincena (hasta el '
        || private.asst_date(v_end) || ').');
    else
      v_lines := v_lines || ('Antes de que termine esta quincena (hasta el ' || private.asst_date(v_end) || ') '
        || lower(v_you) || ' por pagar ' || private.asst_money(v_total) || ' en ' || v_count
        || case when v_count = 1 then ' pago.' else ' pagos.' end);
      if v_overdue > 0 then
        v_lines := v_lines || ('De eso, ' || private.asst_money(v_overdue) || ' ya venció.');
        v_fig := v_fig || private.asst_fig('Vencido', v_overdue);
      end if;
      v_i := 0;
      for x in select p.* from private.asst_pending_outflows(p_household_id, v_owners, v_end, v_today) p
               where not p.unknown_amount order by p.due_date, p.title loop
        v_i := v_i + 1;
        exit when v_i > 8;
        v_lines := v_lines || ('• ' || x.title || ': ' || private.asst_money(x.pending) || ' el ' || private.asst_date(x.due_date)
          || case when x.due_date < v_today then ' (vencido).' else '.' end);
        v_fig := v_fig || private.asst_fig(x.title, x.pending);
      end loop;
      if v_count > 8 then
        v_lines := v_lines || ('Y ' || (v_count - 8) || ' más en Planeación.');
      end if;
    end if;
    if v_unknown > 0 then
      v_lines := v_lines || ('Hay ' || v_unknown || ' pago(s) sin importe definido que no se cuentan.');
    end if;

  -- ¿Puedo comprar algo de $X?
  when 'comprar' then
    v_sources := array['simulate_purchase'];
    v_link := '/simulador';
    v_link_label := 'Abrir el simulador';
    if coalesce(v_params ->> 'amount', '') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or (v_params ->> 'amount')::numeric <= 0 then
      perform private.fail('invalid_input', 'amount');
    end if;
    v_amount := (v_params ->> 'amount')::numeric;
    if not exists (select 1 from private.view_money_accounts(p_household_id, v_view, v_owners)) then
      v_insufficient := true;
      v_lines := array['Aún no hay cuentas de dinero registradas, así que no hay información suficiente para simularlo. Agrega una en Cuentas.'];
      v_link := '/cuentas';
      v_link_label := 'Ir a Cuentas';
    else
      r := public.simulate_purchase(p_household_id, v_view, v_owner, v_amount, v_today, '{}'::jsonb);
      select a into v_alt from jsonb_array_elements(r -> 'alternatives') a where a ->> 'key' = 'cash';
      v_fig := v_fig || private.asst_fig('Compra', v_amount);
      if v_alt is null or not (v_alt ->> 'available')::boolean then
        v_insufficient := true;
        v_lines := array['No hay información suficiente para simular el pago de contado. Revísalo en el simulador.'];
      else
        v_lines := v_lines || ('Si compras algo de ' || private.asst_money(v_amount)
          || ' hoy y lo pagas de contado, tu saldo más bajo en los próximos 12 meses sería '
          || private.asst_money((v_alt ->> 'lowest')::numeric) || ', el ' || private.asst_date((v_alt ->> 'lowest_date')::date) || '.');
        v_fig := v_fig || private.asst_fig('Saldo más bajo', (v_alt ->> 'lowest')::numeric);
        v_lines := v_lines || (case v_alt ->> 'verdict'
          when 'not_now' then 'Con esa compra el saldo quedaría en negativo en algún momento.'
          when 'tight' then 'Quedarías por debajo de tu colchón de ' || private.asst_money((r ->> 'cushion')::numeric) || '.'
          else case when (r ->> 'cushion')::numeric > 0
                    then 'Te mantienes arriba de tu colchón de ' || private.asst_money((r ->> 'cushion')::numeric) || '.'
                    else 'El saldo no baja de cero.' end end);
        if (r ->> 'cushion')::numeric > 0 then
          v_fig := v_fig || private.asst_fig('Colchón', (r ->> 'cushion')::numeric);
        end if;
        if r -> 'base' ->> 'verdict' = 'not_now' then
          v_lines := v_lines || ('Aun sin la compra, el saldo ya baja a ' || private.asst_money((r -> 'base' ->> 'lowest')::numeric)
            || ' el ' || private.asst_date((r -> 'base' ->> 'lowest_date')::date) || '.');
          v_fig := v_fig || private.asst_fig('Saldo más bajo sin la compra', (r -> 'base' ->> 'lowest')::numeric);
        end if;
        v_lines := v_lines || 'Es una estimación con lo programado. En el simulador puedes comparar tarjeta, meses sin intereses, préstamo o esperar.'::text;
      end if;
    end if;

  -- ¿Qué deudas debería revisar primero?
  when 'deudas' then
    v_sources := array['debts_overview'];
    v_link := '/deudas';
    v_link_label := 'Ver Deudas';
    r := public.debts_overview(p_household_id);
    select count(*), coalesce(sum((d ->> 'owed')::numeric), 0) into v_count, v_total
    from jsonb_array_elements(r -> 'debts') d
    where (d ->> 'owner_id')::uuid = any (v_owners) and d ->> 'status' <> 'closed' and (d ->> 'owed')::numeric > 0;
    select coalesce(sum((c ->> 'owed')::numeric), 0) into v_amount
    from jsonb_array_elements(r -> 'cards') c
    where (c ->> 'owner_id')::uuid = any (v_owners) and (c ->> 'owed')::numeric > 0;
    if v_count = 0 and v_amount = 0 then
      v_lines := array['No ' || lower(v_you) || ' deudas registradas con saldo.'];
    else
      if v_count > 0 then
        v_lines := v_lines || (v_you || ' ' || v_count || case when v_count = 1 then ' deuda' else ' deudas' end
          || ' por ' || private.asst_money(v_total) || '. En orden de pagos vencidos, fecha del siguiente pago y tasa:');
        v_fig := v_fig || private.asst_fig('Total en deudas', v_total);
        v_i := 0;
        for x in
          select d from jsonb_array_elements(r -> 'debts') d
          where (d ->> 'owner_id')::uuid = any (v_owners) and d ->> 'status' <> 'closed' and (d ->> 'owed')::numeric > 0
          order by (coalesce((d ->> 'overdue_amount')::numeric, 0) > 0) desc,
                   (d -> 'next_payment' ->> 'due_date')::date nulls last,
                   (d ->> 'annual_rate')::numeric desc nulls last, d ->> 'name'
        loop
          v_i := v_i + 1;
          v_line := v_i || '. ' || (x.d ->> 'name') || ': debes ' || private.asst_money((x.d ->> 'owed')::numeric);
          v_fig := v_fig || private.asst_fig(x.d ->> 'name', (x.d ->> 'owed')::numeric);
          if coalesce((x.d ->> 'overdue_amount')::numeric, 0) > 0 then
            v_line := v_line || '; ' || private.asst_money((x.d ->> 'overdue_amount')::numeric) || ' vencido';
            v_fig := v_fig || private.asst_fig(x.d ->> 'name' || ' vencido', (x.d ->> 'overdue_amount')::numeric);
          end if;
          if x.d -> 'next_payment' ->> 'due_date' is not null then
            v_line := v_line || '; siguiente pago el ' || private.asst_date((x.d -> 'next_payment' ->> 'due_date')::date);
            if (x.d -> 'next_payment' ->> 'pending_amount') is not null then
              v_line := v_line || ' por ' || private.asst_money((x.d -> 'next_payment' ->> 'pending_amount')::numeric);
              v_fig := v_fig || private.asst_fig(x.d ->> 'name' || ' siguiente pago', (x.d -> 'next_payment' ->> 'pending_amount')::numeric);
            end if;
          end if;
          if (x.d ->> 'annual_rate') is not null then
            v_line := v_line || '; tasa anual ' || rtrim(rtrim(to_char((x.d ->> 'annual_rate')::numeric, 'FM990.99'), '0'), '.') || '%';
          end if;
          v_lines := v_lines || (v_line || '.');
        end loop;
      end if;
      if v_amount > 0 then
        v_lines := v_lines || ('En tarjetas de crédito ' || case when v_view = 'member' then 'debes ' else 'deben ' end
          || private.asst_money(v_amount) || '.');
        v_fig := v_fig || private.asst_fig('En tarjetas', v_amount);
      end if;
      v_lines := v_lines || 'Esto solo ordena la información; no es una recomendación de cuál pagar primero.'::text;
    end if;

  -- ¿Cuánto hemos ahorrado?
  when 'ahorrado' then
    v_sources := array['shared_savings', 'goals_overview'];
    v_link := '/ahorro-comun';
    v_link_label := 'Ver Ahorro común';
    select count(*), coalesce(sum(b.balance), 0) into v_count, v_total
    from public.accounts a
    join public.economic_owners o on o.id = a.owner_id
    join public.account_balances b on b.account_id = a.id
    where a.household_id = p_household_id and o.kind = 'shared' and a.kind in ('cash', 'checking', 'savings');
    r := public.goals_overview(p_household_id);
    select count(*) into v_i from jsonb_array_elements(r -> 'goals') g where g ->> 'status' in ('active', 'paused');
    if v_count = 0 and v_i = 0 then
      v_insufficient := true;
      v_lines := array['Aún no hay cuentas de ahorro común ni metas registradas, así que no hay información suficiente.'];
    else
      if v_count > 0 then
        v_lines := v_lines || ('En el ahorro común hay ' || private.asst_money(v_total) || '.');
        v_fig := v_fig || private.asst_fig('Ahorro común', v_total);
      end if;
      if v_i > 0 then
        v_lines := v_lines || 'En sus metas llevan:'::text;
        for x in select g from jsonb_array_elements(r -> 'goals') g where g ->> 'status' in ('active', 'paused')
                 order by g ->> 'name' loop
          v_lines := v_lines || ('• ' || (x.g ->> 'name') || ': ' || private.asst_money((x.g ->> 'saved')::numeric)
            || ' de ' || private.asst_money((x.g ->> 'target_amount')::numeric) || ' (' || (x.g ->> 'percent') || '%).');
          v_fig := v_fig || private.asst_fig(x.g ->> 'name', (x.g ->> 'saved')::numeric)
                         || private.asst_fig(x.g ->> 'name' || ' meta', (x.g ->> 'target_amount')::numeric);
        end loop;
        if v_count > 0 then
          v_lines := v_lines || 'Lo de una meta puede estar en las mismas cuentas del ahorro común, por eso no se suman.'::text;
        end if;
      else
        v_link := '/ahorro-comun';
      end if;
      if v_count = 0 then
        v_link := '/metas';
        v_link_label := 'Ver Metas';
      end if;
    end if;

  -- ¿Qué pagos vencen esta semana?
  when 'vencen_semana' then
    v_sources := array['planned_occurrences', 'card_commitments'];
    v_link := '/planeacion';
    v_link_label := 'Ver Planeación';
    v_ws := private.week_start_of(v_today);
    select coalesce(sum(p.pending) filter (where p.due_date >= v_ws), 0),
           coalesce(sum(p.pending) filter (where p.due_date < v_ws), 0),
           count(*) filter (where p.due_date >= v_ws and not p.unknown_amount),
           count(*) filter (where p.due_date >= v_ws and p.unknown_amount)
      into v_total, v_overdue, v_count, v_unknown
    from private.asst_pending_outflows(p_household_id, v_owners, v_ws + 6, v_today) p;
    if v_count = 0 then
      v_lines := v_lines || ('Esta semana (del ' || private.asst_date(v_ws) || ' al ' || private.asst_date(v_ws + 6)
        || ') no vence ningún pago.');
    else
      v_lines := v_lines || ('Esta semana (del ' || private.asst_date(v_ws) || ' al ' || private.asst_date(v_ws + 6) || ') '
        || case when v_count = 1 then 'vence 1 pago' else 'vencen ' || v_count || ' pagos' end
        || ' por ' || private.asst_money(v_total) || ':');
      v_fig := v_fig || private.asst_fig('Vence esta semana', v_total);
      for x in select p.* from private.asst_pending_outflows(p_household_id, v_owners, v_ws + 6, v_today) p
               where p.due_date >= v_ws and not p.unknown_amount order by p.due_date, p.title loop
        v_lines := v_lines || ('• ' || x.title || ': ' || private.asst_money(x.pending) || ' el ' || private.asst_date(x.due_date)
          || case when x.due_date < v_today then ' (ya pasó la fecha).' else '.' end);
        v_fig := v_fig || private.asst_fig(x.title, x.pending);
      end loop;
    end if;
    if v_unknown > 0 then
      v_lines := v_lines || ('Hay ' || v_unknown || ' pago(s) sin importe definido.');
    end if;
    if v_overdue > 0 then
      v_lines := v_lines || ('Además, de semanas anteriores hay ' || private.asst_money(v_overdue) || ' vencido sin confirmar.');
      v_fig := v_fig || private.asst_fig('Vencido de antes', v_overdue);
    end if;

  -- ¿Cuánto ha aportado cada persona? / ¿Cuánto corresponde aportar a cada persona?
  when 'aportado', 'corresponde' then
    v_sources := array['shared_savings_history'];
    v_link := '/ahorro-comun';
    v_link_label := 'Ver Ahorro común';
    v_count := 0;
    for x in
      select o.display_name,
             coalesce(sum(t.amount) filter (where t.type = 'owner_contribution' and fa.owner_id = o.id), 0)::numeric(14, 2) as contributed,
             coalesce(sum(t.amount) filter (where t.type = 'owner_withdrawal' and ta.owner_id = o.id), 0)::numeric(14, 2) as withdrawn,
             coalesce(sum(t.amount) filter (where t.type = 'owner_contribution' and fa.owner_id = o.id
                                              and t.operation_date >= date_trunc('month', v_today)::date), 0)::numeric(14, 2) as this_month
      from public.economic_owners o
      left join public.transactions t
        on t.household_id = p_household_id and t.status = 'posted' and t.type in ('owner_contribution', 'owner_withdrawal')
      left join public.accounts fa on fa.id = t.account_id
      left join public.accounts ta on ta.id = t.to_account_id
      where o.household_id = p_household_id and o.kind = 'member'
      group by o.id, o.display_name
      order by o.display_name
    loop
      if x.contributed > 0 or x.withdrawn > 0 then
        v_count := v_count + 1;
        v_lines := v_lines || (x.display_name || ' ha aportado ' || private.asst_money(x.contributed)
          || case when x.withdrawn > 0 then ' y retirado ' || private.asst_money(x.withdrawn) else '' end
          || ' (este mes: ' || private.asst_money(x.this_month) || ').');
        v_fig := v_fig || private.asst_fig(x.display_name || ' aportado', x.contributed)
                       || private.asst_fig(x.display_name || ' este mes', x.this_month);
        if x.withdrawn > 0 then
          v_fig := v_fig || private.asst_fig(x.display_name || ' retirado', x.withdrawn);
        end if;
      end if;
    end loop;
    if v_count = 0 then
      v_lines := array['Todavía nadie ha aportado al ahorro común.'];
    else
      v_lines := array['Al ahorro común, desde el inicio:'] || v_lines;
    end if;
    if p_question = 'corresponde' then
      v_lines := v_lines || 'No hay una regla definida para repartir cuánto le toca aportar a cada quien (es una decisión pendiente), así que no la calculo. Arriba está lo que ha aportado cada persona.'::text;
    end if;

  else
    perform private.fail('invalid_input', 'question');
  end case;

  return jsonb_build_object(
    'question', p_question,
    'view', v_view,
    'as_of', v_today,
    'lines', to_jsonb(v_lines),
    'figures', v_fig,
    'link', v_link,
    'link_label', v_link_label,
    'insufficient', v_insufficient,
    'sources', to_jsonb(v_sources));
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Permisos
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
  public.simulate_purchase(uuid, text, uuid, numeric, date, jsonb),
  -- Fase 5C
  public.save_purchase_scenario(uuid, uuid, text, text, uuid, numeric, date, jsonb),
  public.purchase_scenarios(uuid, uuid),
  public.purchase_scenario_detail(uuid),
  public.compare_purchase_scenarios(uuid, uuid),
  public.delete_purchase_scenario(uuid, uuid),
  -- Fase 6A
  public.create_pantry_category(uuid, uuid, text),
  public.update_pantry_category(uuid, uuid, integer, text, boolean),
  public.create_pantry_item(uuid, uuid, uuid, text, uuid, text, numeric, numeric, text),
  public.update_pantry_item(uuid, uuid, integer, text, uuid, text, numeric, text, boolean),
  public.set_pantry_quantity(uuid, uuid, numeric, text),
  public.pantry_overview(uuid, uuid),
  public.pantry_item_detail(uuid),
  public.add_to_shopping_list(uuid, uuid, uuid, uuid, text, numeric),
  public.update_shopping_list_item(uuid, uuid, integer, numeric, boolean),
  public.remove_shopping_list_item(uuid, uuid),
  public.shopping_list(uuid, uuid),
  -- Fase 6B
  public.create_shopping_trip(uuid, uuid, uuid, date, text, text, jsonb, jsonb, uuid[]),
  public.update_shopping_trip(uuid, uuid, integer, date, text, text),
  public.add_shopping_trip_items(uuid, uuid, jsonb),
  public.remove_shopping_trip_item(uuid, uuid),
  public.link_shopping_trip_expense(uuid, uuid, uuid),
  public.unlink_shopping_trip_expense(uuid, uuid, uuid),
  public.shopping_trips(uuid, uuid, integer),
  public.shopping_trip_detail(uuid),
  public.linkable_trip_expenses(uuid),
  -- Fase 6C
  public.consume_pantry_item(uuid, uuid, numeric, boolean, text),
  public.record_waste(uuid, uuid, numeric, text, text, boolean),
  public.void_waste_record(uuid, uuid, integer),
  public.pantry_insights(uuid, uuid, date, date),
  -- Fase 7A
  public.refresh_notifications(uuid, uuid),
  public.notifications_inbox(uuid),
  public.mark_notifications_read(uuid, uuid, uuid[]),
  public.dismiss_notification(uuid, uuid),
  public.reminder_settings(uuid),
  public.update_reminder_setting(uuid, uuid, text, boolean, integer, boolean),
  public.financial_reminders(uuid),
  public.create_financial_reminder(uuid, uuid, uuid, text, text, date, text, date),
  public.update_financial_reminder(uuid, uuid, integer, text, text, date, text, date),
  public.archive_financial_reminder(uuid, uuid, integer),
  public.save_push_subscription(uuid, uuid, text, text, text, text),
  public.delete_push_subscription(uuid, uuid, text),
  public.push_devices(uuid, text),
  -- Fase 7B
  public.weekly_review(uuid, text, uuid, date),
  public.mark_week_reviewed(uuid, uuid, text, uuid, date, text),
  public.weekly_checkin(uuid),
  public.weekly_checkins(uuid),
  -- Fase 7C
  public.assistant_answer(uuid, text, jsonb)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text),
  private.attachment_household(text),
  private.can_read_exported_file(text),
  private.is_my_member(uuid)
  to authenticated;

-- Solo el servidor (clave de servicio de la Edge Function).
grant execute on function public.push_outbox(), public.push_report(jsonb) to service_role;

