-- =====================================================================
-- FINANCIA · Pruebas de la entrega 5C (escenarios guardados)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026), el mismo de fase5b_pruebas.sql para A:
--   DA 10,000; sueldo 6,000 cada quincena desde el 31 dic; renta 7,000 cada
--   5 desde el 5 ene; Tarjeta A con 1,000 que se pagan el 25 ene; colchón
--   de A 5,000. Compra futura G "Laptop" (de A) de 12,000.
--   S1 (A) "A meses": 12,000 el 20 dic con tarjeta, 6 MSI y crédito, de G.
--      Entonces: contado −3,000 · 6 MSI 9,000 (Caso 8).
--   S2 (A) "En febrero": 12,000 el 1 feb, solo contado, de G.
--      Contado: 20,000 el 31 ene − 12,000 = 8,000; el 5 feb, 1,000 → justo.
--   S3 (B) "Juntos": 5,000 el 10 ene, vista Juntos, sin meta.
--   S4 (A) "Sala": 3,000 el 10 ene, ahorro común, sin meta.
--   Después A recibe un ingreso de 5,000 hoy: S1 hoy, contado → 2,000
--   (+5,000 contra lo guardado) y 6 MSI → 14,000.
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

-- Alternativa por clave en un detalle o comparación.
create function pg_temp.alt(p jsonb, p_key text) returns jsonb language sql immutable as $$
  select a from jsonb_array_elements(p -> 'alternatives') a where a ->> 'key' = p_key;
$$;

create function pg_temp.ledger() returns text language sql stable as $$
  select concat_ws('/', (select count(*) from public.transactions), (select count(*) from public.transaction_entries),
                   (select count(*) from public.allocations), (select coalesce(sum(b.balance), 0) from public.account_balances b));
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
    and p.proname in ('scenario_can_manage', 'scenario_alt', 'scenario_summary', 'purchase_scenarios_export',
                      'build_personal_export', 'build_personal_export_5a')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('save_purchase_scenario', 'purchase_scenarios', 'purchase_scenario_detail',
                      'compare_purchase_scenarios', 'delete_purchase_scenario', 'simulate_purchase', 'projection')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname in ('purchase_scenarios', 'purchase_scenario_detail', 'compare_purchase_scenarios')
    and p.provolatile <> 's';
  if v_bad is not null then raise exception 'FALLA SEC-03h: no son de solo lectura: %', v_bad; end if;

  if has_table_privilege('authenticated', 'public.purchase_scenarios', 'insert')
     or has_table_privilege('authenticated', 'public.purchase_scenarios', 'update')
     or has_table_privilege('authenticated', 'public.purchase_scenarios', 'delete') then
    raise exception 'FALLA SEC-04: escritura directa';
  end if;
  if (select count(*) from pg_trigger g where g.tgrelid = 'public.purchase_scenarios'::regclass and g.tgname in ('audit', 'broadcast')) <> 2 then
    raise exception 'FALLA SEC-05: faltan triggers de auditoría o tiempo real';
  end if;
  raise notice 'OK SEC-01..05 (5C)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio, cuentas y planeación
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba5c.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba5c.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba5c.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 5C') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('p', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba5c.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 5C') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.oc', (select o.id::text from public.economic_owners o
                           where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true),
       set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hmb', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('b');
set local role authenticated;
select public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 5000, '2026-10-01');

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 10000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oc'), 'checking', 'Cuenta común', 3000, '2026-10-01');
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 50000, 'Banco', '1234', '2026-09-01') -> 'result' ->> 'account_id'), true);
select public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'income', 'Sueldo A', pg_temp.s('oa'), 6000,
  'semimonthly', '2026-12-31', null, false, pg_temp.s('da'), null, pg_temp.cat('Sueldo'));
select public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Renta', pg_temp.s('oa'), 7000,
  'monthly', '2027-01-05', null, false, pg_temp.s('da'), null, pg_temp.cat('Entretenimiento'));
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-10', 1000, pg_temp.s('ta'), null,
  pg_temp.cat('Entretenimiento'));
select public.set_safety_cushion(gen_random_uuid(), pg_temp.s('oa'), 5000);
select set_config('t.g', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'purchase', 'Laptop', 12000) -> 'result' ->> 'id', true);

reset role;
select set_config('t.led', pg_temp.ledger(), true);

-- ---------------------------------------------------------------------
-- SCN-01 Guardar: la base calcula y guarda la foto; no toca el libro
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('SCN-01a sin nombre', 'invalid_input',
  format('select public.save_purchase_scenario(gen_random_uuid(), %L, ''  '', ''member'', %L, 100, ''2026-12-20'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SCN-01b opciones inválidas (2 MSI)', 'invalid_input',
  format('select public.save_purchase_scenario(gen_random_uuid(), %L, ''X'', ''member'', %L, 100, ''2026-12-20'', ''{"card_account_id":"%s","msi_months":2}'')',
         pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('ta')));
select pg_temp.expect_fail('SCN-01c fecha pasada', 'invalid_input',
  format('select public.save_purchase_scenario(gen_random_uuid(), %L, ''X'', ''member'', %L, 100, ''2026-12-15'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SCN-01d vista inválida', 'invalid_input',
  format('select public.save_purchase_scenario(gen_random_uuid(), %L, ''X'', ''todo'', null, 100, ''2026-12-20'')', pg_temp.s('h1')));
select pg_temp.expect_fail('SCN-05a guardar en la vista de la otra persona', 'forbidden',
  format('select public.save_purchase_scenario(gen_random_uuid(), %L, ''X'', ''member'', %L, 100, ''2026-12-20'')', pg_temp.s('h1'), pg_temp.s('ob')));

select set_config('t.rq1', gen_random_uuid()::text, true);
select set_config('t.s1', public.save_purchase_scenario(pg_temp.s('rq1'), pg_temp.s('h1'), 'A meses', 'member', pg_temp.s('oa'), 12000, '2026-12-20',
  jsonb_build_object('card_account_id', pg_temp.s('ta'), 'msi_months', 6, 'goal_id', pg_temp.s('g'),
    'loan', jsonb_build_object('down_payment', 2000, 'annual_rate', 36, 'payments', 12))) -> 'result' ->> 'id', true);
select pg_temp.expect_text('SCN-01 reintento', public.save_purchase_scenario(pg_temp.s('rq1'), pg_temp.s('h1'), 'A meses', 'member', pg_temp.s('oa'), 12000, '2026-12-20',
  jsonb_build_object('card_account_id', pg_temp.s('ta'), 'msi_months', 6, 'goal_id', pg_temp.s('g'),
    'loan', jsonb_build_object('down_payment', 2000, 'annual_rate', 36, 'payments', 12))) -> 'result' ->> 'id', pg_temp.s('s1')::text);
select set_config('t.s2', public.save_purchase_scenario(gen_random_uuid(), pg_temp.s('h1'), 'En febrero', 'member', pg_temp.s('oa'), 12000, '2027-02-01',
  jsonb_build_object('goal_id', pg_temp.s('g'))) -> 'result' ->> 'id', true);
select set_config('t.s4', public.save_purchase_scenario(gen_random_uuid(), pg_temp.s('h1'), 'Sala', 'shared', null, 3000, '2027-01-10') -> 'result' ->> 'id', true);
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.s3', public.save_purchase_scenario(gen_random_uuid(), pg_temp.s('h1'), 'Juntos', 'joint', null, 5000, '2027-01-10') -> 'result' ->> 'id', true);
reset role;
do $$
declare s public.purchase_scenarios;
begin
  select * into s from public.purchase_scenarios x where x.id = pg_temp.s('s1');
  perform pg_temp.expect('SCN-01 sin duplicado', (select count(*) from public.purchase_scenarios x where x.name = 'A meses'), 1);
  perform pg_temp.expect_text('SCN-01 enlazado a la compra', s.savings_goal_id::text, pg_temp.s('g')::text);
  perform pg_temp.expect_text('SCN-01 fecha de la simulación', s.simulated_on::text, '2026-12-16');
  perform pg_temp.expect('SCN-01 contado entonces', (pg_temp.alt(s.result, 'cash') ->> 'lowest')::numeric, -3000);
  perform pg_temp.expect('SCN-01 6 MSI entonces', (pg_temp.alt(s.result, 'msi') ->> 'lowest')::numeric, 9000);
  perform pg_temp.expect('SCN-01 crédito entonces', (pg_temp.alt(s.result, 'loan') ->> 'total_cost')::numeric, 14055.45);
  perform pg_temp.expect_text('SCN-01 ahorro común guarda su titular', (select x.owner_id::text from public.purchase_scenarios x where x.id = pg_temp.s('s4')), pg_temp.s('oc')::text);
  perform pg_temp.expect_text('SCN-01 juntos sin titular', (select x.owner_id::text from public.purchase_scenarios x where x.id = pg_temp.s('s3')), null);
  perform pg_temp.expect_text('SCN-01 el libro no cambia', pg_temp.ledger(), current_setting('t.led'));
  perform pg_temp.expect('SCN-01 auditado', (select count(*) from public.audit_logs l
    where l.table_name = 'purchase_scenarios' and l.action = 'insert'), 4);
  raise notice 'OK SCN-01';
end $$;

-- Lista: las dos personas ven todo; solo maneja quien puede.
select pg_temp.as_user('b');
set local role authenticated;
do $$
declare
  v jsonb := public.purchase_scenarios(pg_temp.s('h1'));
  g jsonb := public.purchase_scenarios(pg_temp.s('h1'), pg_temp.s('g'));
begin
  perform pg_temp.expect('SCN-01 B ve los cuatro', jsonb_array_length(v -> 'scenarios'), 4);
  perform pg_temp.expect('SCN-01 dos de la Laptop', jsonb_array_length(g -> 'scenarios'), 2);
  perform pg_temp.expect_text('SCN-05 B no maneja el de A', (select x ->> 'can_manage' from jsonb_array_elements(v -> 'scenarios') x
    where x ->> 'id' = pg_temp.s('s1')::text), 'false');
  perform pg_temp.expect_text('SCN-05 B maneja el del ahorro común', (select x ->> 'can_manage' from jsonb_array_elements(v -> 'scenarios') x
    where x ->> 'id' = pg_temp.s('s4')::text), 'true');
  perform pg_temp.expect_text('SCN-01 nombre de la meta', (select x ->> 'goal_name' from jsonb_array_elements(v -> 'scenarios') x
    where x ->> 'id' = pg_temp.s('s1')::text), 'Laptop');
  perform pg_temp.expect('SCN-01 veredictos de lo disponible', (select jsonb_array_length(x -> 'verdicts') from jsonb_array_elements(v -> 'scenarios') x
    where x ->> 'id' = pg_temp.s('s1')::text), 4);
  raise notice 'OK SCN-01 lista';
end $$;

-- ---------------------------------------------------------------------
-- SCN-02 Volver a un escenario: entonces contra hoy
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'income', '2026-12-16', 5000, pg_temp.s('da'), null, pg_temp.cat('Sueldo'));
do $$
declare d jsonb := public.purchase_scenario_detail(pg_temp.s('s1'));
begin
  perform pg_temp.expect('SCN-02 contado entonces', (pg_temp.alt(d, 'cash') -> 'then' ->> 'lowest')::numeric, -3000);
  perform pg_temp.expect('SCN-02 contado hoy', (pg_temp.alt(d, 'cash') -> 'now' ->> 'lowest')::numeric, 2000);
  perform pg_temp.expect('SCN-02 cambio', (pg_temp.alt(d, 'cash') ->> 'lowest_change')::numeric, 5000);
  perform pg_temp.expect_text('SCN-02 veredicto entonces', pg_temp.alt(d, 'cash') -> 'then' ->> 'verdict', 'not_now');
  perform pg_temp.expect_text('SCN-02 veredicto hoy', pg_temp.alt(d, 'cash') -> 'now' ->> 'verdict', 'tight');
  perform pg_temp.expect('SCN-02 6 MSI hoy', (pg_temp.alt(d, 'msi') -> 'now' ->> 'lowest')::numeric, 14000);
  perform pg_temp.expect('SCN-02 sin la compra hoy', (d -> 'now_base' ->> 'lowest')::numeric, 14000);
  perform pg_temp.expect('SCN-02 sin la compra entonces', (d -> 'then_base' ->> 'lowest')::numeric, 9000);
  perform pg_temp.expect_text('SCN-02 misma fecha de compra', d ->> 'date_moved', 'false');
  perform pg_temp.expect_text('SCN-02 sin opción de ahorro: sin cambio', pg_temp.alt(d, 'wait') ->> 'lowest_change', null);
  perform pg_temp.expect_text('SCN-02 lo guardado no cambia', (select (pg_temp.alt(x.result, 'cash') ->> 'lowest') from public.purchase_scenarios x
    where x.id = pg_temp.s('s1')), '-3000.00');
  raise notice 'OK SCN-02';
end $$;

-- ---------------------------------------------------------------------
-- SCN-03 Comparar dos escenarios de la misma compra
-- ---------------------------------------------------------------------
do $$
declare c jsonb := public.compare_purchase_scenarios(pg_temp.s('s1'), pg_temp.s('s2'));
begin
  perform pg_temp.expect('SCN-03 contado de S1', (pg_temp.alt(c, 'cash') -> 'a' ->> 'lowest')::numeric, -3000);
  perform pg_temp.expect('SCN-03 contado de S2', (pg_temp.alt(c, 'cash') -> 'b' ->> 'lowest')::numeric, 1000);
  perform pg_temp.expect('SCN-03 diferencia', (pg_temp.alt(c, 'cash') ->> 'lowest_diff')::numeric, 4000);
  perform pg_temp.expect('SCN-03 mismo costo', (pg_temp.alt(c, 'cash') ->> 'total_cost_diff')::numeric, 0);
  perform pg_temp.expect_text('SCN-03 veredicto de S2', pg_temp.alt(c, 'cash') -> 'b' ->> 'verdict', 'tight');
  perform pg_temp.expect_text('SCN-03 MSI solo en S1', pg_temp.alt(c, 'msi') ->> 'lowest_diff', null);
  perform pg_temp.expect_text('SCN-03 sin meta también se comparan',
    public.compare_purchase_scenarios(pg_temp.s('s3'), pg_temp.s('s4')) -> 'a' ->> 'name', 'Juntos');
  raise notice 'OK SCN-03';
end $$;
select pg_temp.expect_fail('SCN-03a compras distintas', 'scenario_mismatch',
  format('select public.compare_purchase_scenarios(%L, %L)', pg_temp.s('s1'), pg_temp.s('s3')));
select pg_temp.expect_fail('SCN-03b el mismo escenario', 'scenario_mismatch',
  format('select public.compare_purchase_scenarios(%L, %L)', pg_temp.s('s1'), pg_temp.s('s1')));

-- ---------------------------------------------------------------------
-- SCN-06 Exportación personal
-- ---------------------------------------------------------------------
reset role;
do $$
declare
  va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
  vb jsonb := (select x.data from private.build_personal_export(pg_temp.s('hmb')) x);
begin
  perform pg_temp.expect('SCN-06 A: sus dos, el común y el de Juntos', jsonb_array_length(va -> 'purchase_scenarios'), 4);
  perform pg_temp.expect('SCN-06 B: el suyo y el común', jsonb_array_length(vb -> 'purchase_scenarios'), 2);
  perform pg_temp.expect('SCN-06 sigue lo anterior', (case when va ? 'savings_goals' and va ? 'tanda_shares' then 1 else 0 end), 1);
  raise notice 'OK SCN-06';
end $$;

-- ---------------------------------------------------------------------
-- SCN-04 y SCN-05 Borrar y permisos
-- ---------------------------------------------------------------------
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('SCN-05b B no borra el de A', 'forbidden',
  format('select public.delete_purchase_scenario(gen_random_uuid(), %L)', pg_temp.s('s1')));
select public.delete_purchase_scenario(gen_random_uuid(), pg_temp.s('s4'));
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.rqd', gen_random_uuid()::text, true);
select public.delete_purchase_scenario(pg_temp.s('rqd'), pg_temp.s('s3'));
select pg_temp.expect_text('SCN-04 reintento', public.delete_purchase_scenario(pg_temp.s('rqd'), pg_temp.s('s3')) ->> 'status', 'replayed');
select pg_temp.expect_fail('SCN-04a borrar uno que no existe', 'not_found',
  format('select public.delete_purchase_scenario(gen_random_uuid(), %L)', gen_random_uuid()));
select pg_temp.expect_fail('SCN-04b ver uno borrado', 'not_found',
  format('select public.purchase_scenario_detail(%L)', pg_temp.s('s3')));
reset role;
do $$
begin
  perform pg_temp.expect('SCN-04 quedan dos', (select count(*) from public.purchase_scenarios), 2);
  perform pg_temp.expect('SCN-04 el borrado queda en auditoría', (select count(*) from public.audit_logs l
    where l.table_name = 'purchase_scenarios' and l.action = 'delete'), 2);
  raise notice 'OK SCN-04';
end $$;

select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SCN-05c lista de otro espacio', 'not_found',
  format('select public.purchase_scenarios(%L)', pg_temp.s('h1')));
select pg_temp.expect_fail('SCN-05d detalle de otro espacio', 'not_found',
  format('select public.purchase_scenario_detail(%L)', pg_temp.s('s1')));
select pg_temp.expect_fail('SCN-05e comparar en otro espacio', 'not_found',
  format('select public.compare_purchase_scenarios(%L, %L)', pg_temp.s('s1'), pg_temp.s('s2')));
select pg_temp.expect_fail('SCN-05f borrar en otro espacio', 'not_found',
  format('select public.delete_purchase_scenario(gen_random_uuid(), %L)', pg_temp.s('s1')));
select pg_temp.expect_fail('SCN-05g guardar en otro espacio', 'not_found',
  format('select public.save_purchase_scenario(gen_random_uuid(), %L, ''X'', ''joint'', null, 100, ''2026-12-20'')', pg_temp.s('h1')));
select pg_temp.expect_fail('SCN-05h escribir directo', '42501',
  format('delete from public.purchase_scenarios where id = %L', pg_temp.s('s1')));
reset role;

-- ---------------------------------------------------------------------
-- SCN-02b La fecha de compra ya pasó: hoy se simula comprando hoy
-- ---------------------------------------------------------------------
create or replace function private.today_mx()
returns date
language sql
stable
set search_path = ''
as $$
  select date '2026-12-21';
$$;
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare d jsonb := public.purchase_scenario_detail(pg_temp.s('s1'));
begin
  perform pg_temp.expect_text('SCN-02b fecha de hoy', d ->> 'now_date', '2026-12-21');
  perform pg_temp.expect_text('SCN-02b se avisa', d ->> 'date_moved', 'true');
  perform pg_temp.expect_text('SCN-02b sin error', d ->> 'now_error', null);
  raise notice 'OK SCN-02b';
end $$;
reset role;

-- INV-1..10: el libro sigue cuadrando.
do $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV libro: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_goal_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-5: %', v_bad; end if;
  raise notice 'OK INV';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
