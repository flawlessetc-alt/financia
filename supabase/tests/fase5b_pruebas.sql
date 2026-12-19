-- =====================================================================
-- FINANCIA · Pruebas de la entrega 5B (proyección y simulador de compras)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   DA (débito de A) 10,000 · DB (débito de B) 5,000 · CC (común) 3,000.
--   A: sueldo 6,000 cada quincena (15 y fin de mes) desde el 31 dic;
--      renta 7,000 cada 5 desde el 5 ene; Tarjeta A (corte 5, paga 20
--      días después) con un gasto de 1,000 el 10 dic → pago 25 ene.
--   Colchón (D13): A 5,000 · B 1,000 · común 500 → "Juntos" 6,500.
--   Sin compra, A: 10,000 → 16,000 (31 dic) → 9,000 (5 ene, punto más
--   bajo) → 15,000 → 14,000 (25 ene) → 20,000 (31 ene) → 13,000 (5 feb)…
--   B: tanda ajena (500 al mes desde el 10 ene) y acuerdo: debe 2,000 a A
--   el 20 feb. Común: luz 800 cada 12.
--
-- CASO 8: compra de 12,000 el 20 dic, vista de A.
--   Contado:   −12,000 el 20 dic → punto más bajo −3,000 (5 ene): no conviene.
--              Quincenas al cierre: 4,000 · 3,000 · 8,000 · 7,000.
--   Tarjeta:   corte 5 ene, se paga el 25 ene → más bajo 1,000 (5 feb):
--              queda justo (debajo del colchón en 2 quincenas).
--   6 MSI:     2,000 el 25 de ene…jun → más bajo 9,000 (5 ene): se puede.
--              Quincenas: 16,000 · 15,000 · 18,000 · 17,000.
--   Crédito:   enganche 2,000; 10,000 a 12 meses, 36% anual (3% al mes):
--              pago 1,004.62; el último 1,004.63; intereses 2,055.45; costo
--              total 14,055.45. Quincenas: 14,000 · 13,000 · 16,995.38 ·
--              15,995.38. Más bajo 7,000 (5 ene): se puede.
--   Esperar:   aparta 3,000 por quincena desde el 20 dic: 4 quincenas,
--              compra el 1 feb; más bajo 1,000 (5 feb): queda justo.
--   7 MSI:     1,714.28 × 6 y la última 1,714.32 (mismo redondeo que un MSI).
-- =====================================================================

begin;

create or replace function private.today_mx()
returns date
language sql
stable
set search_path = ''
as $$
  select date '2026-12-16';
$$;

-- ---------------------------------------------------------------------
-- Auxiliares temporales (desaparecen con el ROLLBACK)
-- ---------------------------------------------------------------------
create function pg_temp.s(p_name text) returns uuid language sql stable as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.expect_fail(p_id text, p_code text, p_sql text) returns void language plpgsql as $$
begin
  execute p_sql;
  raise exception 'FALLA %: no hubo error', p_id;
exception when others then
  if sqlerrm like 'FALLA %' then raise; end if;
  if (p_code = '42501' and sqlstate <> '42501') or (p_code <> '42501' and sqlerrm <> p_code) then
    raise exception 'FALLA %: se esperaba "%" y llegó "%" (%)', p_id, p_code, sqlerrm, sqlstate;
  end if;
  raise notice 'OK %', p_id;
end $$;

create function pg_temp.expect(p_id text, p_actual numeric, p_expected numeric) returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then
    raise exception 'FALLA %: se esperaba % y el resultado fue %', p_id, p_expected, p_actual;
  end if;
end $$;

create function pg_temp.expect_text(p_id text, p_actual text, p_expected text) returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then
    raise exception 'FALLA %: se esperaba "%" y el resultado fue "%"', p_id, p_expected, p_actual;
  end if;
end $$;

create function pg_temp.as_user(p_user text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', current_setting('t.' || p_user), 'role', 'authenticated')::text, true);
end $$;

create function pg_temp.cat(p_name text) returns uuid language sql stable as $$
  select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.name = p_name;
$$;

-- Alternativa de una simulación por clave.
create function pg_temp.alt(p_sim jsonb, p_key text) returns jsonb language sql immutable as $$
  select a from jsonb_array_elements(p_sim -> 'alternatives') a where a ->> 'key' = p_key;
$$;

-- Cierre de la quincena n (desde 1).
create function pg_temp.fq(p jsonb, p_n integer) returns numeric language sql immutable as $$
  select ((p -> 'fortnights' -> (p_n - 1)) ->> 'closing')::numeric;
$$;

-- E.12: el final de cada quincena es igual al disponible proyectado.
create function pg_temp.check_equal(p_id text, p_view text, p_owner uuid) returns void language plpgsql as $$
declare
  p jsonb := public.projection(pg_temp.s('h1'), p_view, p_owner);
  f jsonb;
  v numeric;
begin
  if jsonb_array_length(p -> 'fortnights') <> 25 then
    raise exception 'FALLA % %: se esperaban 25 quincenas y hubo %', p_id, p_view, jsonb_array_length(p -> 'fortnights');
  end if;
  for f in select x from jsonb_array_elements(p -> 'fortnights') x loop
    v := (public.projected_balance(pg_temp.s('h1'), p_view, p_owner, (f ->> 'end_date')::date) ->> 'projected')::numeric;
    if v is distinct from (f ->> 'closing')::numeric then
      raise exception 'FALLA % %: quincena % proyección % disponible %', p_id, p_view, f ->> 'fortnight', f ->> 'closing', v;
    end if;
  end loop;
  raise notice 'OK % %', p_id, p_view;
end $$;

-- Conteo de todo lo que una escritura cambiaría (SIM-NW).
create function pg_temp.footprint() returns text language sql stable as $$
  select concat_ws('/',
    (select count(*) from public.audit_logs), (select count(*) from public.operation_requests),
    (select count(*) from public.transactions), (select count(*) from public.transaction_entries),
    (select count(*) from public.allocations), (select count(*) from public.scheduled_items),
    (select count(*) from public.installment_plans), (select count(*) from public.savings_goals),
    (select coalesce(sum(b.balance), 0) from public.account_balances b),
    (select coalesce(sum(o.safety_cushion), 0) || ':' || coalesce(sum(o.version), 0) from public.economic_owners o));
$$;

-- ---------------------------------------------------------------------
-- Catálogo de seguridad (como postgres)
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  select string_agg(c.relname, ', ') into v_bad
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;
  if v_bad is not null then raise exception 'FALLA SEC-01: tablas sin RLS: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%');
  if v_bad is not null then raise exception 'FALLA SEC-02: sin search_path: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03: ejecutables por anon: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private'
    and p.proname in ('view_cushion', 'projection_base', 'projection_run', 'projection_context',
                      'apply_scenario', 'sim_verdict', 'sim_card', 'sim_payments')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('set_safety_cushion', 'projection', 'what_if', 'simulate_purchase', 'projected_balance',
                      'availability', 'goal_detail', 'goals_overview')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  -- SIM-NW: las funciones de cálculo son de solo lectura.
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname in ('projection', 'what_if', 'simulate_purchase')
    and p.provolatile <> 's';
  if v_bad is not null then raise exception 'FALLA SIM-NW1: no son STABLE: %', v_bad; end if;
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname in ('projection', 'what_if', 'simulate_purchase')) <> 3 then
    raise exception 'FALLA SIM-NW1: faltan funciones';
  end if;

  if has_column_privilege('authenticated', 'public.economic_owners', 'safety_cushion', 'update') then
    raise exception 'FALLA SEC-04: escritura directa del colchón';
  end if;
  raise notice 'OK SEC-01..04 y SIM-NW1 (5B)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio, cuentas y planeación
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba5b.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba5b.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba5b.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 5B') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('n', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba5b.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 5B') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.oc', (select o.id::text from public.economic_owners o
                           where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true);

select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 5000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.tb', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'Tarjeta B', 10, 'days_after_cutoff', 20, 20000, 'Banco', '5678', '2026-09-01') -> 'result' ->> 'account_id'), true);
-- Tanda ajena de B (4C): 500 al mes desde el 10 ene, 4 turnos, B cobra el 4.
select public.create_tanda_share(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'Tanda trabajo', null, 'Rosa', 500, 'monthly',
  '2027-01-10', 4, '{4}');
-- Acuerdo (3B): B debe 2,000 a A el 20 feb.
select set_config('t.ag', public.propose_agreement(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa'),
  'Préstamo de A', 2000, 'single', null, null, '2027-02-20') -> 'result' ->> 'agreement_id', true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.respond_agreement(gen_random_uuid(), pg_temp.s('ag'), 1, true);
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 10000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.cc', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oc'), 'checking', 'Cuenta común', 3000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 50000, 'Banco', '1234', '2026-09-01') -> 'result' ->> 'account_id'), true);
select set_config('t.sueldo', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'income', 'Sueldo A', pg_temp.s('oa'), 6000,
  'semimonthly', '2026-12-31', null, false, pg_temp.s('da'), null, pg_temp.cat('Sueldo')) -> 'result' ->> 'id', true);
select set_config('t.renta', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Renta', pg_temp.s('oa'), 7000,
  'monthly', '2027-01-05', null, false, pg_temp.s('da'), null, pg_temp.cat('Entretenimiento')) -> 'result' ->> 'id', true);
select public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Luz', pg_temp.s('oc'), 800,
  'monthly', '2027-01-12', null, false, pg_temp.s('cc'), null, pg_temp.cat('Entretenimiento'));
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-10', 1000, pg_temp.s('ta'), null,
  pg_temp.cat('Entretenimiento'));

-- ---------------------------------------------------------------------
-- SIM-12 Colchón de seguridad (D13)
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('SIM-12a el colchón de la otra persona', 'forbidden',
  format('select public.set_safety_cushion(gen_random_uuid(), %L, 100)', pg_temp.s('ob')));
select pg_temp.expect_fail('SIM-12b colchón negativo', 'invalid_input',
  format('select public.set_safety_cushion(gen_random_uuid(), %L, -1)', pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-12c colchón con milésimas', 'invalid_input',
  format('select public.set_safety_cushion(gen_random_uuid(), %L, 10.001)', pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-12d titular inexistente', 'not_found',
  format('select public.set_safety_cushion(gen_random_uuid(), %L, 10)', gen_random_uuid()));
select set_config('t.rqc', gen_random_uuid()::text, true);
select public.set_safety_cushion(pg_temp.s('rqc'), pg_temp.s('oa'), 5000);
select pg_temp.expect_text('SIM-12 reintento', public.set_safety_cushion(pg_temp.s('rqc'), pg_temp.s('oa'), 5000) ->> 'status', 'replayed');
select public.set_safety_cushion(gen_random_uuid(), pg_temp.s('oc'), 500);
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.set_safety_cushion(gen_random_uuid(), pg_temp.s('ob'), 1000);
reset role;
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-110 otro espacio no cambia el colchón', 'not_found',
  format('select public.set_safety_cushion(gen_random_uuid(), %L, 10)', pg_temp.s('oa')));
reset role;
do $$
begin
  perform pg_temp.expect('SIM-12 colchón de A', (select o.safety_cushion from public.economic_owners o where o.id = pg_temp.s('oa')), 5000);
  perform pg_temp.expect('SIM-12 auditado', (select count(*) from public.audit_logs l
    where l.table_name = 'economic_owners' and l.record_id = pg_temp.s('oa') and l.new_values ->> 'safety_cushion' = '5000.00'), 1);
  raise notice 'OK SIM-12';
end $$;

-- Huella antes de calcular nada (SIM-NW).
select set_config('t.fp', pg_temp.footprint(), true);

-- ---------------------------------------------------------------------
-- SIM-01 Escenario vacío = disponible proyectado en cada quincena (E.12)
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.check_equal('SIM-01', 'member', pg_temp.s('oa'));
select pg_temp.check_equal('SIM-01', 'member', pg_temp.s('ob'));
select pg_temp.check_equal('SIM-01', 'shared', null);
select pg_temp.check_equal('SIM-01', 'joint', null);

-- ---------------------------------------------------------------------
-- SIM-02..05 Proyección de A: quincenas, punto más bajo y colchón
-- ---------------------------------------------------------------------
do $$
declare
  p jsonb := public.projection(pg_temp.s('h1'), 'member', pg_temp.s('oa'));
  f2 jsonb := p -> 'fortnights' -> 1;
begin
  perform pg_temp.expect('SIM-02 inicio', (p ->> 'start')::numeric, 10000);
  perform pg_temp.expect('SIM-02 quincena 1', pg_temp.fq(p, 1), 16000);
  perform pg_temp.expect('SIM-02 quincena 2', pg_temp.fq(p, 2), 15000);
  perform pg_temp.expect('SIM-02 quincena 3', pg_temp.fq(p, 3), 20000);
  perform pg_temp.expect('SIM-02 quincena 4', pg_temp.fq(p, 4), 19000);
  perform pg_temp.expect_text('SIM-02 primera quincena empieza hoy', p -> 'fortnights' -> 0 ->> 'start_date', '2026-12-16');
  perform pg_temp.expect_text('SIM-02 última quincena', p -> 'fortnights' -> 24 ->> 'end_date', '2027-12-31');
  perform pg_temp.expect('SIM-03 ingresos de la quincena 2', (f2 ->> 'income')::numeric, 6000);
  perform pg_temp.expect('SIM-03 compromisos de la quincena 2', (f2 ->> 'commitments')::numeric, 7000);
  perform pg_temp.expect('SIM-03 compromisos con tarjeta (quincena 3)', ((p -> 'fortnights' -> 2) ->> 'commitments')::numeric, 1000);
  perform pg_temp.expect_text('SIM-03 pago de tarjeta', (select i ->> 'kind' from jsonb_array_elements(p -> 'fortnights' -> 2 -> 'items') i
    where (i ->> 'date')::date = '2027-01-25'), 'card_payment');
  perform pg_temp.expect('SIM-04 punto más bajo', (p ->> 'lowest')::numeric, 9000);
  perform pg_temp.expect_text('SIM-04 fecha', p ->> 'lowest_date', '2027-01-05');
  perform pg_temp.expect_text('SIM-04 quincena', p ->> 'lowest_fortnight', '2027-01-01');
  perform pg_temp.expect('SIM-04 más bajo de la quincena 1 (el saldo de hoy)', ((p -> 'fortnights' -> 0) ->> 'lowest')::numeric, 10000);
  perform pg_temp.expect('SIM-05 colchón', (p ->> 'cushion')::numeric, 5000);
  perform pg_temp.expect('SIM-05 sin quincenas debajo del colchón', (p ->> 'below_cushion')::numeric, 0);
  raise notice 'OK SIM-02..05';
end $$;

-- SIM-13 Vistas: colchón de "Juntos" = suma; común y B con lo suyo.
do $$
declare
  j jsonb := public.projection(pg_temp.s('h1'), 'joint', null);
  c jsonb := public.projection(pg_temp.s('h1'), 'shared', null, 3);
  b jsonb := public.projection(pg_temp.s('h1'), 'member', pg_temp.s('ob'));
  k text[];
begin
  perform pg_temp.expect('SIM-13 colchón juntos', (j ->> 'cushion')::numeric, 6500);
  perform pg_temp.expect('SIM-13 colchón común', (c ->> 'cushion')::numeric, 500);
  perform pg_temp.expect('SIM-13 inicio juntos', (j ->> 'start')::numeric, 18000);
  perform pg_temp.expect('SIM-13 común a 3 meses: 7 quincenas', jsonb_array_length(c -> 'fortnights'), 7);
  perform pg_temp.expect('SIM-13 común: luz en la quincena 2', pg_temp.fq(c, 2), 2200);
  -- SIM-14 tandas y acuerdos están en la proyección de B.
  select array_agg(distinct i ->> 'kind') into k
  from jsonb_array_elements(b -> 'fortnights') f, jsonb_array_elements(f -> 'items') i;
  if not ('tanda_share_contribution' = any (k) and 'agreement_payment' = any (k)) then
    raise exception 'FALLA SIM-14: faltan tandas o acuerdos: %', k;
  end if;
  perform pg_temp.expect('SIM-14 B paga el acuerdo el 20 feb', (select -(i ->> 'amount')::numeric
    from jsonb_array_elements(b -> 'fortnights') f, jsonb_array_elements(f -> 'items') i
    where i ->> 'kind' = 'agreement_payment'), 2000);
  raise notice 'OK SIM-13 y SIM-14';
end $$;

select pg_temp.expect_fail('SIM-13a meses fuera de rango', 'invalid_input',
  format('select public.projection(%L, ''member'', %L, 13)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-13b vista inválida', 'invalid_input',
  format('select public.projection(%L, ''todo'', null)', pg_temp.s('h1')));

-- ---------------------------------------------------------------------
-- SIM-06..08 ¿Qué pasa si…? (escenario que no se guarda)
-- ---------------------------------------------------------------------
do $$
declare
  w jsonb := public.what_if(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '{}'::jsonb);
begin
  perform pg_temp.expect('SIM-06 escenario vacío: mismo punto más bajo', (w -> 'with' ->> 'lowest')::numeric, 9000);
  perform pg_temp.expect('SIM-06 escenario vacío: mismo cierre', (w -> 'with' ->> 'closing')::numeric, (w -> 'without' ->> 'closing')::numeric);
  perform pg_temp.expect('SIM-06 sin diferencia', (w -> 'difference' ->> 'lowest')::numeric, 0);
  w := public.what_if(pg_temp.s('h1'), 'member', pg_temp.s('oa'), jsonb_build_object(
    'events', jsonb_build_array(jsonb_build_object('date', '2027-01-03', 'amount', 3000, 'direction', 'inflow', 'label', 'Aguinaldo')),
    'skip', jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('renta'), 'due_date', '2027-01-05'))));
  perform pg_temp.expect('SIM-07 quincena 2 con ingreso extra y sin renta', pg_temp.fq(w -> 'with', 2), 25000);
  perform pg_temp.expect('SIM-07 lo hipotético de la quincena 2', ((w -> 'with' -> 'fortnights' -> 1) ->> 'scenario')::numeric, 3000);
  perform pg_temp.expect('SIM-07 punto más bajo: el saldo de hoy', (w -> 'with' ->> 'lowest')::numeric, 10000);
  perform pg_temp.expect('SIM-07 diferencia', (w -> 'difference' ->> 'lowest')::numeric, 1000);
  perform pg_temp.expect('SIM-07 diferencia al cierre', (w -> 'difference' ->> 'closing')::numeric, 10000);
  perform pg_temp.expect('SIM-07 pago quitado', jsonb_array_length(w -> 'skipped'), 1);
  perform pg_temp.expect_text('SIM-07 veredicto', w ->> 'verdict', 'ok');
  w := public.what_if(pg_temp.s('h1'), 'member', pg_temp.s('oa'), jsonb_build_object(
    'events', jsonb_build_array(jsonb_build_object('date', '2027-01-04', 'amount', 6500, 'direction', 'outflow'))));
  perform pg_temp.expect('SIM-08 gasto hipotético: más bajo', (w -> 'with' ->> 'lowest')::numeric, 2500);
  perform pg_temp.expect_text('SIM-08 queda justo', w ->> 'verdict', 'tight');
  perform pg_temp.expect_text('SIM-08 etiqueta por omisión', w -> 'events' -> 0 ->> 'label', 'Gasto hipotético');
  raise notice 'OK SIM-06..08';
end $$;
select pg_temp.expect_fail('SIM-08a fecha pasada', 'invalid_input',
  format('select public.what_if(%L, ''member'', %L, ''{"events":[{"date":"2026-12-15","amount":1,"direction":"outflow"}]}'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-08b importe en cero', 'invalid_input',
  format('select public.what_if(%L, ''member'', %L, ''{"events":[{"date":"2027-01-15","amount":0,"direction":"outflow"}]}'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-08c dirección inválida', 'invalid_input',
  format('select public.what_if(%L, ''member'', %L, ''{"events":[{"date":"2027-01-15","amount":5,"direction":"x"}]}'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-08d quitar un pago que no está', 'invalid_input',
  format('select public.what_if(%L, ''member'', %L, ''{"skip":[{"item_id":"%s","due_date":"2027-01-06"}]}'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('renta')));
select pg_temp.expect_fail('SIM-08e escenario que no es objeto', 'invalid_input',
  format('select public.what_if(%L, ''member'', %L, ''[]'')', pg_temp.s('h1'), pg_temp.s('oa')));

-- ---------------------------------------------------------------------
-- SIM-09..11 y CASO 8: simulador de una compra de 12,000 el 20 dic
-- ---------------------------------------------------------------------
do $$
declare
  s jsonb := public.simulate_purchase(pg_temp.s('h1'), 'member', pg_temp.s('oa'), 12000, '2026-12-20', jsonb_build_object(
    'card_account_id', pg_temp.s('ta'), 'msi_months', 6,
    'loan', jsonb_build_object('down_payment', 2000, 'annual_rate', 36, 'payments', 12, 'frequency', 'monthly'),
    'save_per_fortnight', 3000));
  a jsonb;
begin
  perform pg_temp.expect('CASO 8 cinco alternativas', jsonb_array_length(s -> 'alternatives'), 5);
  perform pg_temp.expect_text('CASO 8 sin la compra se puede', s -> 'base' ->> 'verdict', 'ok');

  a := pg_temp.alt(s, 'cash');
  perform pg_temp.expect('CASO 8 contado: pago inicial', (a ->> 'upfront')::numeric, 12000);
  perform pg_temp.expect('CASO 8 contado: quincena 1', (a -> 'fortnights' -> 0 ->> 'closing')::numeric, 4000);
  perform pg_temp.expect('CASO 8 contado: quincena 2', (a -> 'fortnights' -> 1 ->> 'closing')::numeric, 3000);
  perform pg_temp.expect('CASO 8 contado: quincena 3', (a -> 'fortnights' -> 2 ->> 'closing')::numeric, 8000);
  perform pg_temp.expect('CASO 8 contado: quincena 4', (a -> 'fortnights' -> 3 ->> 'closing')::numeric, 7000);
  perform pg_temp.expect('CASO 8 contado: más bajo', (a ->> 'lowest')::numeric, -3000);
  perform pg_temp.expect_text('CASO 8 contado: fecha', a ->> 'lowest_date', '2027-01-05');
  perform pg_temp.expect('SIM-11 contado: quincenas debajo del colchón', (a ->> 'below_cushion')::numeric, 4);
  perform pg_temp.expect_text('SIM-10 contado: no conviene', a ->> 'verdict', 'not_now');
  perform pg_temp.expect_text('SIM-10 razón', a -> 'reasons' -> 0 ->> 'code', 'goes_negative');
  perform pg_temp.expect('CASO 8 contado: sin deuda', (a ->> 'new_debt')::numeric, 0);

  a := pg_temp.alt(s, 'card');
  perform pg_temp.expect_text('SIM-09 tarjeta: se paga en la fecha límite del corte', a ->> 'first_payment_date', '2027-01-25');
  perform pg_temp.expect_text('SIM-09 tarjeta: corte', a -> 'payments' -> 0 ->> 'cutoff_date', '2027-01-05');
  perform pg_temp.expect('SIM-09 tarjeta: sin pago inicial', (a ->> 'upfront')::numeric, 0);
  perform pg_temp.expect('SIM-09 tarjeta: compromiso en una quincena', (a ->> 'max_per_fortnight')::numeric, 12000);
  perform pg_temp.expect('SIM-09 tarjeta: más bajo', (a ->> 'lowest')::numeric, 1000);
  perform pg_temp.expect_text('SIM-09 tarjeta: fecha', a ->> 'lowest_date', '2027-02-05');
  perform pg_temp.expect('SIM-11 tarjeta: debajo del colchón', (a ->> 'below_cushion')::numeric, 2);
  perform pg_temp.expect_text('SIM-10 tarjeta: queda justo', a ->> 'verdict', 'tight');
  perform pg_temp.expect('SIM-09 tarjeta: deuda nueva', (a ->> 'new_debt')::numeric, 12000);

  a := pg_temp.alt(s, 'msi');
  perform pg_temp.expect('CASO 8 MSI: mensualidades', (a ->> 'payments_count')::numeric, 6);
  perform pg_temp.expect('CASO 8 MSI: mensualidad', (a -> 'payments' -> 0 ->> 'amount')::numeric, 2000);
  perform pg_temp.expect_text('CASO 8 MSI: primera', a ->> 'first_payment_date', '2027-01-25');
  perform pg_temp.expect_text('CASO 8 MSI: última', a ->> 'last_payment_date', '2027-06-25');
  perform pg_temp.expect('CASO 8 MSI: quincena 1', (a -> 'fortnights' -> 0 ->> 'closing')::numeric, 16000);
  perform pg_temp.expect('CASO 8 MSI: quincena 2', (a -> 'fortnights' -> 1 ->> 'closing')::numeric, 15000);
  perform pg_temp.expect('CASO 8 MSI: quincena 3', (a -> 'fortnights' -> 2 ->> 'closing')::numeric, 18000);
  perform pg_temp.expect('CASO 8 MSI: quincena 4', (a -> 'fortnights' -> 3 ->> 'closing')::numeric, 17000);
  perform pg_temp.expect('CASO 8 MSI: más bajo', (a ->> 'lowest')::numeric, 9000);
  perform pg_temp.expect('CASO 8 MSI: por quincena', (a ->> 'max_per_fortnight')::numeric, 2000);
  perform pg_temp.expect('CASO 8 MSI: sin intereses', (a ->> 'interest')::numeric, 0);
  perform pg_temp.expect_text('SIM-10 MSI: se puede', a ->> 'verdict', 'ok');

  a := pg_temp.alt(s, 'loan');
  perform pg_temp.expect('CASO 8 crédito: enganche', (a ->> 'upfront')::numeric, 2000);
  perform pg_temp.expect('CASO 8 crédito: pagos', (a ->> 'payments_count')::numeric, 13);
  perform pg_temp.expect('CASO 8 crédito: pago fijo', (a -> 'payments' -> 1 ->> 'amount')::numeric, 1004.62);
  perform pg_temp.expect('CASO 8 crédito: último pago', (a -> 'payments' -> 12 ->> 'amount')::numeric, 1004.63);
  perform pg_temp.expect('CASO 8 crédito: intereses', (a ->> 'interest')::numeric, 2055.45);
  perform pg_temp.expect('CASO 8 crédito: costo total', (a ->> 'total_cost')::numeric, 14055.45);
  perform pg_temp.expect('CASO 8 crédito: deuda nueva', (a ->> 'new_debt')::numeric, 10000);
  perform pg_temp.expect_text('CASO 8 crédito: primer pago', a -> 'payments' -> 1 ->> 'date', '2027-01-20');
  perform pg_temp.expect('CASO 8 crédito: quincena 1', (a -> 'fortnights' -> 0 ->> 'closing')::numeric, 14000);
  perform pg_temp.expect('CASO 8 crédito: quincena 2', (a -> 'fortnights' -> 1 ->> 'closing')::numeric, 13000);
  perform pg_temp.expect('CASO 8 crédito: quincena 3', (a -> 'fortnights' -> 2 ->> 'closing')::numeric, 16995.38);
  perform pg_temp.expect('CASO 8 crédito: quincena 4', (a -> 'fortnights' -> 3 ->> 'closing')::numeric, 15995.38);
  perform pg_temp.expect('CASO 8 crédito: más bajo', (a ->> 'lowest')::numeric, 7000);
  perform pg_temp.expect_text('SIM-10 crédito: se puede', a ->> 'verdict', 'ok');
  perform pg_temp.expect_text('SIM-10 crédito: razón intereses', (select r ->> 'code' from jsonb_array_elements(a -> 'reasons') r
    where r ->> 'code' = 'interest'), 'interest');

  a := pg_temp.alt(s, 'wait');
  perform pg_temp.expect('SIM-15 esperar: quincenas', (a ->> 'payments_count')::numeric, 4);
  perform pg_temp.expect_text('SIM-15 esperar: fecha de compra', a ->> 'purchase_date', '2027-02-01');
  perform pg_temp.expect('SIM-15 esperar: más bajo', (a ->> 'lowest')::numeric, 1000);
  perform pg_temp.expect_text('SIM-15 esperar: queda justo', a ->> 'verdict', 'tight');
  raise notice 'OK CASO 8, SIM-09..11 y SIM-15';
end $$;

-- MSI a 7: mismo redondeo que un MSI real; préstamo quincenal y sin tasa.
do $$
declare
  s jsonb := public.simulate_purchase(pg_temp.s('h1'), 'member', pg_temp.s('oa'), 12000, '2026-12-20', jsonb_build_object(
    'card_account_id', pg_temp.s('ta'), 'msi_months', 7,
    'loan', jsonb_build_object('annual_rate', 0, 'payments', 4, 'frequency', 'fortnightly')));
  a jsonb := pg_temp.alt(s, 'msi');
begin
  perform pg_temp.expect('SIM-09 7 MSI: mensualidad', (a -> 'payments' -> 0 ->> 'amount')::numeric, 1714.28);
  perform pg_temp.expect('SIM-09 7 MSI: última', (a -> 'payments' -> 6 ->> 'amount')::numeric, 1714.32);
  perform pg_temp.expect('SIM-09 7 MSI: total', (a ->> 'total_cost')::numeric, 12000);
  a := pg_temp.alt(s, 'loan');
  perform pg_temp.expect('SIM-09 crédito sin tasa: pago', (a -> 'payments' -> 0 ->> 'amount')::numeric, 3000);
  perform pg_temp.expect_text('SIM-09 crédito quincenal: cada 15 días', a -> 'payments' -> 1 ->> 'date', '2027-01-19');
  perform pg_temp.expect('SIM-09 crédito sin tasa: sin intereses', (a ->> 'interest')::numeric, 0);
  perform pg_temp.expect_text('SIM-09 sin opción de ahorro', pg_temp.alt(s, 'wait') ->> 'available', 'false');
  perform pg_temp.expect_text('SIM-09 qué falta', pg_temp.alt(s, 'wait') ->> 'missing', 'save_per_fortnight');
  raise notice 'OK SIM-09 redondeo';
end $$;

-- Validaciones del simulador.
select pg_temp.expect_fail('SIM-09a importe en cero', 'invalid_input',
  format('select public.simulate_purchase(%L, ''member'', %L, 0, ''2026-12-20'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-09b fecha pasada', 'invalid_input',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-15'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-09c fecha a más de 12 meses', 'invalid_input',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2027-12-17'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-09d MSI a 2 meses', 'invalid_input',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-20'', ''{"card_account_id":"%s","msi_months":2}'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('ta')));
select pg_temp.expect_fail('SIM-09e MSI sin tarjeta', 'invalid_input',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-20'', ''{"msi_months":6}'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-09f enganche mayor que la compra', 'invalid_input',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-20'', ''{"loan":{"down_payment":100,"annual_rate":10,"payments":3}}'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-09g crédito sin plazo', 'invalid_input',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-20'', ''{"loan":{"annual_rate":10}}'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-09h la tarjeta de B en la vista de A', 'invalid_account',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-20'', ''{"card_account_id":"%s"}'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('tb')));
select pg_temp.expect_fail('SIM-09i una cuenta que no es tarjeta', 'invalid_account',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-20'', ''{"card_account_id":"%s"}'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('da')));
select pg_temp.expect_fail('SIM-09j apartar en cero', 'invalid_input',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-20'', ''{"save_per_fortnight":0}'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SIM-09k meta de otro espacio', 'not_found',
  format('select public.simulate_purchase(%L, ''member'', %L, 100, ''2026-12-20'', ''{"goal_id":"%s"}'')', pg_temp.s('h1'), pg_temp.s('oa'), gen_random_uuid()));

-- SIM-NW: nada de lo anterior escribió (como postgres).
reset role;
do $$
begin
  perform pg_temp.expect_text('SIM-NW nada cambió', pg_temp.footprint(), current_setting('t.fp'));
  raise notice 'OK SIM-NW';
end $$;

-- ---------------------------------------------------------------------
-- SIM-15b Desde una meta de compra: lo ahorrado acorta la espera
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.g', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'purchase', 'Laptop', 12000) -> 'result' ->> 'id', true);
select public.allocate_to_goal(gen_random_uuid(), pg_temp.s('g'), pg_temp.s('da'), 3000);
do $$
declare
  s jsonb := public.simulate_purchase(pg_temp.s('h1'), 'member', pg_temp.s('oa'), 12000, '2026-12-20',
    jsonb_build_object('goal_id', pg_temp.s('g'), 'save_per_fortnight', 3000));
begin
  perform pg_temp.expect('SIM-15b ahorrado para la meta', (s ->> 'goal_saved')::numeric, 3000);
  perform pg_temp.expect('SIM-15b esperar: 3 quincenas', (pg_temp.alt(s, 'wait') ->> 'payments_count')::numeric, 3);
  perform pg_temp.expect_text('SIM-15b esperar: compra el 16 ene', pg_temp.alt(s, 'wait') ->> 'purchase_date', '2027-01-16');
  perform pg_temp.expect_text('SIM-15b contado: el ahorro solo se menciona',
    (select r ->> 'code' from jsonb_array_elements(pg_temp.alt(s, 'cash') -> 'reasons') r where r ->> 'code' = 'savings_not_used'),
    'savings_not_used');
  perform pg_temp.expect('SIM-15b inicio sin lo apartado', (public.projection(pg_temp.s('h1'), 'member', pg_temp.s('oa')) ->> 'start')::numeric, 7000);
  raise notice 'OK SIM-15b';
end $$;

-- ---------------------------------------------------------------------
-- SEC: aislamiento
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-111 proyección de otro espacio', 'not_found',
  format('select public.projection(%L, ''member'', %L)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-112 qué pasa si en otro espacio', 'not_found',
  format('select public.what_if(%L, ''joint'', null, ''{}'')', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-113 simulador en otro espacio', 'not_found',
  format('select public.simulate_purchase(%L, ''joint'', null, 100, ''2026-12-20'')', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-114 titular de otro espacio en mi vista', 'not_found',
  format('select public.projection(%L, ''member'', %L)', pg_temp.s('h2'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-115 auxiliar privado', '42501',
  'select private.projection_run(0, 0, ''[]'', ''2026-12-16'', ''2027-01-31'', false)');
reset role;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
