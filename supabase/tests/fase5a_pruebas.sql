-- =====================================================================
-- FINANCIA · Pruebas de la entrega 5A (metas y compras futuras)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   DA (débito de A) 20,000 · AH (ahorro de A) 3,000 · DB (débito de B)
--   8,000 · CC (cuenta del ahorro común) 4,000, desde el 1 oct.
--   G1 "Emergencias" (de A): 10,000 para el 31 mar 2027. Aparta 2,000 en
--     DA y dedica AH (3,000): ahorrado 5,000, falta 5,000, 7 quincenas
--     (16-31 dic … 16-31 mar) → 714.29 por quincena (5,000 ÷ 7 hacia arriba).
--   G2 "Vacaciones" (de las dos): 6,000. A aparta 1,000 en DA, B 1,500 en
--     DB y A 500 en CC → 3,000 (A 1,000 · B 1,500 · común 500). Se
--     descarta liberando sus 3 apartados.
--   G3 "Laptop" (compra de A): 12,000, a meses. Lo piensa 24 horas. Aparta
--     1,500 en DA y la compra por 11,500 desde DA: el apartado se libera.
--     DA queda en 8,500.
--   G4 "Bici" (compra de A): enlaza un gasto ya capturado de 2,800. DA 5,700.
--   G6 "Lentes" (de A): 500; aparta 500 y la marca cumplida sin liberar.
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

create function pg_temp.bal(p_account uuid) returns numeric language sql stable as $$
  select coalesce((select b.balance from public.account_balances b where b.account_id = p_account), 0);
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

create function pg_temp.gv(p_goal uuid) returns integer language sql stable as $$
  select g.version from public.savings_goals g where g.id = p_goal;
$$;

create function pg_temp.av(p_al uuid) returns integer language sql stable as $$
  select a.version from public.allocations a where a.id = p_al;
$$;

create function pg_temp.check_all(p_id text) returns void language plpgsql as $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV libro: %', p_id, v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_goal_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV-5: %', p_id, v_bad; end if;
end $$;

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
    and p.proname in ('goal_accepts_owner', 'check_allocation_goal', 'goal_saved', 'goal_saved_by_owner',
                      'fortnights_until', 'check_goal_invariants', 'savings_goals_export', 'build_personal_export',
                      'build_personal_export_4c', 'validate_goal', 'lock_goal', 'goal_member',
                      'release_goal_savings', 'goal_summary')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('create_savings_goal', 'update_savings_goal', 'set_savings_goal_status', 'set_goal_thinking',
                      'allocate_to_goal', 'set_goal_account', 'purchase_savings_goal', 'goals_overview', 'goal_detail',
                      'create_allocation', 'update_allocation', 'release_allocation', 'tanda_share_detail')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  if has_table_privilege('authenticated', 'public.savings_goals', 'insert')
     or has_table_privilege('authenticated', 'public.savings_goals', 'update') then
    raise exception 'FALLA SEC-04: escritura directa';
  end if;
  if (select count(*) from pg_trigger g where g.tgrelid = 'public.savings_goals'::regclass and g.tgname in ('audit', 'broadcast')) <> 2 then
    raise exception 'FALLA SEC-05: faltan triggers de auditoría o tiempo real';
  end if;
  raise notice 'OK SEC-01..05 (5A)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba5a.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba5a.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba5a.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 5A') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('m', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba5a.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 5A') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.oc', (select o.id::text from public.economic_owners o
                           where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true),
       set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.cat', (select c.id::text from public.categories c where c.household_id = pg_temp.s('h1') and c.name = 'Entretenimiento'), true);

select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 8000, '2026-10-01') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 20000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ah', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'savings', 'Ahorro A', 3000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.cc', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oc'), 'checking', 'Cuenta común', 4000, '2026-10-01') -> 'result' ->> 'account_id'), true);

-- ---------------------------------------------------------------------
-- META-01 Alta y validaciones
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('META-01a para la otra persona', 'forbidden',
  format('select public.create_savings_goal(gen_random_uuid(), %L, %L, ''savings'', ''X'', 100)', pg_temp.s('h1'), pg_temp.s('ob')));
select pg_temp.expect_fail('META-01b fecha pasada', 'invalid_input',
  format('select public.create_savings_goal(gen_random_uuid(), %L, %L, ''savings'', ''X'', 100, ''2026-12-15'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('META-01c ahorro con forma de pago', 'invalid_input',
  format('select public.create_savings_goal(gen_random_uuid(), %L, %L, ''savings'', ''X'', 100, null, ''medium'', ''msi'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('META-01d importe en cero', 'invalid_input',
  format('select public.create_savings_goal(gen_random_uuid(), %L, %L, ''savings'', ''X'', 0)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('META-01e prioridad inválida', 'invalid_input',
  format('select public.create_savings_goal(gen_random_uuid(), %L, %L, ''savings'', ''X'', 100, null, ''urgente'')', pg_temp.s('h1'), pg_temp.s('oa')));

select set_config('t.rq1', gen_random_uuid()::text, true);
select set_config('t.g1', public.create_savings_goal(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('oa'), 'savings', 'Emergencias', 10000,
  '2027-03-31', 'high') -> 'result' ->> 'id', true);
select pg_temp.expect_text('IDEM-05 reintento', public.create_savings_goal(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('oa'), 'savings',
  'Emergencias', 10000, '2027-03-31', 'high') -> 'result' ->> 'id', pg_temp.s('g1')::text);
select set_config('t.g2', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oc'), 'savings', 'Vacaciones', 6000) -> 'result' ->> 'id', true);
select set_config('t.g3', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'purchase', 'Laptop', 12000,
  null, 'medium', 'msi', true, 'Para trabajar') -> 'result' ->> 'id', true);
select set_config('t.g4', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'purchase', 'Bici', 3000) -> 'result' ->> 'id', true);
select set_config('t.g5', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'purchase', 'Casco', 800) -> 'result' ->> 'id', true);
select set_config('t.g6', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'savings', 'Lentes', 500, null, 'low') -> 'result' ->> 'id', true);
reset role;
do $$
begin
  perform pg_temp.expect('IDEM-05 sin duplicado', (select count(*) from public.savings_goals g where g.name = 'Emergencias'), 1);
  perform pg_temp.expect_text('META-01 compra', (select g.payment_method || '/' || g.allows_financing::text from public.savings_goals g where g.id = pg_temp.s('g3')), 'msi/true');
  raise notice 'OK META-01 e IDEM-05';
end $$;

-- ---------------------------------------------------------------------
-- META-02 Apartar y dedicar una cuenta (D49); reglas de cuentas (D48)
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.al1', public.allocate_to_goal(gen_random_uuid(), pg_temp.s('g1'), pg_temp.s('da'), 2000) -> 'result' ->> 'id', true);
select public.set_goal_account(gen_random_uuid(), pg_temp.s('g1'), pg_temp.s('ah'), true);
select pg_temp.expect_fail('META-02a apartar en una cuenta dedicada', 'account_dedicated',
  format('select public.allocate_to_goal(gen_random_uuid(), %L, %L, 100)', pg_temp.s('g1'), pg_temp.s('ah')));
select pg_temp.expect_fail('META-02b dedicar una cuenta que no es de ahorro', 'invalid_account',
  format('select public.set_goal_account(gen_random_uuid(), %L, %L, true)', pg_temp.s('g2'), pg_temp.s('da')));
select pg_temp.expect_fail('META-02c dedicar una cuenta ya dedicada', 'account_dedicated',
  format('select public.set_goal_account(gen_random_uuid(), %L, %L, true)', pg_temp.s('g2'), pg_temp.s('ah')));
select pg_temp.expect_fail('META-02d apartar más que el saldo', 'allocation_exceeds_balance',
  format('select public.allocate_to_goal(gen_random_uuid(), %L, %L, 18000.01)', pg_temp.s('g1'), pg_temp.s('da')));
select pg_temp.expect_fail('META-02e meta personal con cuenta común', 'invalid_account',
  format('select public.allocate_to_goal(gen_random_uuid(), %L, %L, 100)', pg_temp.s('g1'), pg_temp.s('cc')));
select pg_temp.expect_fail('META-02f cambiar el propósito del apartado', 'invalid_input',
  format('select public.update_allocation(gen_random_uuid(), %L, %s, ''Emergencias'', ''other'', 2000)', pg_temp.s('al1'), pg_temp.av(pg_temp.s('al1'))));
do $$
declare
  d jsonb := public.goal_detail(pg_temp.s('g1'));
  v jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
begin
  perform pg_temp.expect('META-02 ahorrado', (d ->> 'saved')::numeric, 5000);
  perform pg_temp.expect('META-02 de apartados', (d ->> 'saved_allocations')::numeric, 2000);
  perform pg_temp.expect('META-02 de cuentas', (d ->> 'saved_accounts')::numeric, 3000);
  perform pg_temp.expect('META-02 falta', (d ->> 'remaining')::numeric, 5000);
  perform pg_temp.expect('META-02 porcentaje', (d ->> 'percent')::numeric, 50);
  perform pg_temp.expect('META-03 quincenas', (d ->> 'fortnights_left')::numeric, 7);
  perform pg_temp.expect('META-03 por quincena', (d ->> 'per_fortnight')::numeric, 714.29);
  perform pg_temp.expect_text('META-03 no está atrasada', d ->> 'is_late', 'false');
  perform pg_temp.expect('META-02 una cuenta dedicada', jsonb_array_length(d -> 'accounts'), 1);
  -- D50: el ritmo no es compromiso; lo apartado sí deja de estar disponible (D7)
  perform pg_temp.expect('D50 sin compromiso', (v ->> 'committed')::numeric, 0);
  perform pg_temp.expect('D7 apartado', (v ->> 'allocated')::numeric, 2000);
  raise notice 'OK META-02, META-03 y D50';
end $$;
reset role;

do $$ begin perform pg_temp.check_all('META-02'); end $$;

-- La otra persona: ve, no maneja lo de A
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('META-04a B aparta en la meta de A', 'invalid_account',
  format('select public.allocate_to_goal(gen_random_uuid(), %L, %L, 100)', pg_temp.s('g1'), pg_temp.s('db')));
select pg_temp.expect_fail('META-04b B aparta en la cuenta de A', 'forbidden',
  format('select public.allocate_to_goal(gen_random_uuid(), %L, %L, 100)', pg_temp.s('g2'), pg_temp.s('da')));
select pg_temp.expect_fail('META-04c B pausa la meta de A', 'forbidden',
  format('select public.set_savings_goal_status(gen_random_uuid(), %L, %s, ''paused'')', pg_temp.s('g1'), pg_temp.gv(pg_temp.s('g1'))));
select pg_temp.expect_fail('META-04d B se lo piensa por A', 'forbidden',
  format('select public.set_goal_thinking(gen_random_uuid(), %L, %s, true)', pg_temp.s('g3'), pg_temp.gv(pg_temp.s('g3'))));
do $$
declare d jsonb := public.goal_detail(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('META-04 B la ve sin manejarla', d ->> 'can_manage', 'false');
  perform pg_temp.expect('META-04 B no maneja el apartado', (select count(*) from jsonb_array_elements(d -> 'allocations') e where (e ->> 'can_manage')::boolean), 0);
end $$;

-- D48 meta de las dos: B aparta en lo suyo
select public.allocate_to_goal(gen_random_uuid(), pg_temp.s('g2'), pg_temp.s('db'), 1500);
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.allocate_to_goal(gen_random_uuid(), pg_temp.s('g2'), pg_temp.s('da'), 1000);
select public.allocate_to_goal(gen_random_uuid(), pg_temp.s('g2'), pg_temp.s('cc'), 500);
do $$
declare d jsonb := public.goal_detail(pg_temp.s('g2'));
begin
  perform pg_temp.expect('D48 ahorrado', (d ->> 'saved')::numeric, 3000);
  perform pg_temp.expect_text('D48 de las dos', d ->> 'is_shared', 'true');
  perform pg_temp.expect('D48 lleva A', (select (e ->> 'amount')::numeric from jsonb_array_elements(d -> 'by_owner') e where (e ->> 'owner_id')::uuid = pg_temp.s('oa')), 1000);
  perform pg_temp.expect('D48 lleva B', (select (e ->> 'amount')::numeric from jsonb_array_elements(d -> 'by_owner') e where (e ->> 'owner_id')::uuid = pg_temp.s('ob')), 1500);
  perform pg_temp.expect('D48 lleva el común', (select (e ->> 'amount')::numeric from jsonb_array_elements(d -> 'by_owner') e where (e ->> 'owner_id')::uuid = pg_temp.s('oc')), 500);
  perform pg_temp.expect_text('D48 sin fecha no hay ritmo', coalesce(d ->> 'per_fortnight', 'null'), 'null');
  raise notice 'OK META-04 y D48';
end $$;
reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$
begin
  perform pg_temp.expect_text('D48 B maneja la meta de las dos', public.goal_detail(pg_temp.s('g2')) ->> 'can_manage', 'true');
end $$;
reset role;

-- ---------------------------------------------------------------------
-- META-05 Estados: pausa, cumplida, descartada
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select public.set_savings_goal_status(gen_random_uuid(), pg_temp.s('g1'), pg_temp.gv(pg_temp.s('g1')), 'paused');
select pg_temp.expect_fail('META-05a apartar en una meta en pausa', 'goal_state',
  format('select public.allocate_to_goal(gen_random_uuid(), %L, %L, 100)', pg_temp.s('g1'), pg_temp.s('da')));
select pg_temp.expect_fail('META-05b aumentar un apartado en pausa', 'goal_state',
  format('select public.update_allocation(gen_random_uuid(), %L, %s, ''Emergencias'', ''savings_goal'', 2500)', pg_temp.s('al1'), pg_temp.av(pg_temp.s('al1'))));
select public.update_allocation(gen_random_uuid(), pg_temp.s('al1'), pg_temp.av(pg_temp.s('al1')), 'Emergencias', 'savings_goal', 1500);
select pg_temp.expect_fail('META-05c pausar dos veces', 'goal_state',
  format('select public.set_savings_goal_status(gen_random_uuid(), %L, %s, ''paused'')', pg_temp.s('g1'), pg_temp.gv(pg_temp.s('g1'))));
select pg_temp.expect_fail('META-05d cumplida sin llegar', 'goal_not_reached',
  format('select public.set_savings_goal_status(gen_random_uuid(), %L, %s, ''achieved'')', pg_temp.s('g1'), pg_temp.gv(pg_temp.s('g1'))));
select pg_temp.expect_fail('META-05e liberar al pausar', 'invalid_input',
  format('select public.set_savings_goal_status(gen_random_uuid(), %L, %s, ''active'', true)', pg_temp.s('g1'), pg_temp.gv(pg_temp.s('g1'))));
select pg_temp.expect_fail('META-05f versión vieja', 'conflict',
  format('select public.set_savings_goal_status(gen_random_uuid(), %L, 1, ''active'')', pg_temp.s('g1')));
select public.set_savings_goal_status(gen_random_uuid(), pg_temp.s('g1'), pg_temp.gv(pg_temp.s('g1')), 'active');

select public.allocate_to_goal(gen_random_uuid(), pg_temp.s('g6'), pg_temp.s('da'), 500);
select public.set_savings_goal_status(gen_random_uuid(), pg_temp.s('g6'), pg_temp.gv(pg_temp.s('g6')), 'achieved');
select set_config('t.r_g2', public.set_savings_goal_status(gen_random_uuid(), pg_temp.s('g2'), pg_temp.gv(pg_temp.s('g2')), 'discarded', true)::text, true);
select pg_temp.expect_fail('META-05g editar una meta descartada', 'goal_state',
  format('select public.update_savings_goal(gen_random_uuid(), %L, %s, ''V'', 100)', pg_temp.s('g2'), pg_temp.gv(pg_temp.s('g2'))));
do $$
declare
  d1 jsonb := public.goal_detail(pg_temp.s('g1'));
  d6 jsonb := public.goal_detail(pg_temp.s('g6'));
  d2 jsonb := public.goal_detail(pg_temp.s('g2'));
begin
  perform pg_temp.expect('META-05 bajar en pausa', (d1 ->> 'saved')::numeric, 4500);
  perform pg_temp.expect_text('META-05 cumplida', d6 ->> 'status' || '/' || (d6 ->> 'reached'), 'achieved/true');
  perform pg_temp.expect('META-05 cumplida sin liberar', (d6 ->> 'saved')::numeric, 500);
  perform pg_temp.expect('META-05 liberados al descartar', (current_setting('t.r_g2')::jsonb -> 'result' ->> 'released')::numeric, 3);
  perform pg_temp.expect('META-05 descartada en cero', (d2 ->> 'saved')::numeric, 0);
  perform pg_temp.expect('META-05 historial de apartados', jsonb_array_length(d2 -> 'allocations'), 3);
  perform pg_temp.expect_text('META-05 descartada', d2 ->> 'status', 'discarded');
  raise notice 'OK META-05';
end $$;

reset role;
do $$ begin perform pg_temp.check_all('META-05'); end $$;
select pg_temp.as_user('a');
set local role authenticated;

-- ---------------------------------------------------------------------
-- META-06 "Lo pienso 24 horas"
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('META-06a una meta de ahorro', 'goal_state',
  format('select public.set_goal_thinking(gen_random_uuid(), %L, %s, true)', pg_temp.s('g1'), pg_temp.gv(pg_temp.s('g1'))));
select public.set_goal_thinking(gen_random_uuid(), pg_temp.s('g3'), pg_temp.gv(pg_temp.s('g3')), true);
do $$
declare d jsonb := public.goal_detail(pg_temp.s('g3'));
begin
  perform pg_temp.expect_text('META-06 pensándolo', (d ->> 'thinking') || '/' || (d ->> 'think_done'), 'true/false');
end $$;
reset role;
update public.savings_goals set think_until = now() - interval '1 minute' where id = pg_temp.s('g3');
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb := public.goals_overview(pg_temp.s('h1'));
begin
  perform pg_temp.expect_text('META-06 ya pasaron 24 horas',
    (select (e ->> 'thinking') || '/' || (e ->> 'think_done') from jsonb_array_elements(v -> 'goals') e where (e ->> 'id')::uuid = pg_temp.s('g3')), 'false/true');
  raise notice 'OK META-06';
end $$;
select public.set_goal_thinking(gen_random_uuid(), pg_temp.s('g3'), pg_temp.gv(pg_temp.s('g3')), false);

-- ---------------------------------------------------------------------
-- META-07 "Ya lo compré": registrar el gasto · META-08 enlazar uno
-- ---------------------------------------------------------------------
select set_config('t.al3', public.allocate_to_goal(gen_random_uuid(), pg_temp.s('g3'), pg_temp.s('da'), 1500) -> 'result' ->> 'id', true);
select pg_temp.expect_fail('META-07a comprar una meta de ahorro', 'goal_state',
  format('select public.purchase_savings_goal(gen_random_uuid(), %L, %s, null, ''2026-12-16'', 100, %L, %L)',
    pg_temp.s('g1'), pg_temp.gv(pg_temp.s('g1')), pg_temp.s('da'), pg_temp.s('cat')));
select pg_temp.expect_fail('META-07b sin categoría', 'invalid_category',
  format('select public.purchase_savings_goal(gen_random_uuid(), %L, %s, null, ''2026-12-16'', 11500, %L)',
    pg_temp.s('g3'), pg_temp.gv(pg_temp.s('g3')), pg_temp.s('da')));
select set_config('t.rq7', gen_random_uuid()::text, true);
select set_config('t.v3', pg_temp.gv(pg_temp.s('g3'))::text, true);
select set_config('t.r_g3', public.purchase_savings_goal(pg_temp.s('rq7'), pg_temp.s('g3'), current_setting('t.v3')::integer, null,
  '2026-12-16', 11500, pg_temp.s('da'), pg_temp.s('cat'))::text, true);
select set_config('t.tx3', current_setting('t.r_g3')::jsonb -> 'result' ->> 'transaction_id', true);
select pg_temp.expect_text('IDEM-06 reintento de la compra', public.purchase_savings_goal(pg_temp.s('rq7'), pg_temp.s('g3'), current_setting('t.v3')::integer, null,
  '2026-12-16', 11500, pg_temp.s('da'), pg_temp.s('cat')) -> 'result' ->> 'transaction_id', pg_temp.s('tx3')::text);
select pg_temp.expect_fail('META-07c comprar dos veces', 'goal_state',
  format('select public.purchase_savings_goal(gen_random_uuid(), %L, %s, null, ''2026-12-16'', 100, %L, %L)',
    pg_temp.s('g3'), pg_temp.gv(pg_temp.s('g3')), pg_temp.s('da'), pg_temp.s('cat')));

select set_config('t.tx4', public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-15', 2800, pg_temp.s('da'),
  null, pg_temp.s('cat'), 'Bici') -> 'result' ->> 'id', true);
select public.purchase_savings_goal(gen_random_uuid(), pg_temp.s('g4'), pg_temp.gv(pg_temp.s('g4')), pg_temp.s('tx4'));
select pg_temp.expect_fail('META-08a el mismo gasto para otra compra', 'invalid_input',
  format('select public.purchase_savings_goal(gen_random_uuid(), %L, %s, %L)', pg_temp.s('g5'), pg_temp.gv(pg_temp.s('g5')), pg_temp.s('tx4')));
reset role;
do $$
declare
  d3 jsonb := public.goal_detail(pg_temp.s('g3'));
begin
  perform pg_temp.expect('META-07 DA', pg_temp.bal(pg_temp.s('da')), 5700);
  perform pg_temp.expect_text('META-07 gasto real', (select t.type || '/' || t.amount::text || '/' || t.description from public.transactions t
                                                     where t.id = pg_temp.s('tx3')), 'expense/11500.00/Laptop');
  perform pg_temp.expect('META-07 el gasto es de A', (select e.amount from public.transaction_entries e
                                                      where e.transaction_id = pg_temp.s('tx3') and e.category_id = pg_temp.s('cat') and e.owner_id = pg_temp.s('oa')), 11500);
  perform pg_temp.expect_text('META-07 apartado liberado', (select (a.released_at is not null)::text from public.allocations a where a.id = pg_temp.s('al3')), 'true');
  perform pg_temp.expect_text('META-07 comprada', (select g.status || '/' || (g.purchase_transaction_id = pg_temp.s('tx3'))::text from public.savings_goals g where g.id = pg_temp.s('g3')), 'purchased/true');
  perform pg_temp.expect('IDEM-06 sin doble gasto', (select count(*) from public.transactions t where t.description = 'Laptop'), 1);
  perform pg_temp.expect_text('META-08 enlazada', (select g.status || '/' || (g.purchase_transaction_id = pg_temp.s('tx4'))::text from public.savings_goals g where g.id = pg_temp.s('g4')), 'purchased/true');
  perform pg_temp.check_all('META-07');
  raise notice 'OK META-07, META-08 e IDEM-06';
end $$;
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
begin
  -- Quedan apartados: G1 1,500 + G6 500 (G2 se liberó, G3 al comprar)
  perform pg_temp.expect('META-07 apartado después de comprar', (v ->> 'allocated')::numeric, 2000);
  perform pg_temp.expect('META-07 tienes', (v ->> 'real')::numeric, 5700);
end $$;

-- Dejar de dedicar la cuenta
select public.set_goal_account(gen_random_uuid(), pg_temp.s('g1'), pg_temp.s('ah'), false);
do $$
begin
  perform pg_temp.expect('META-09 sin la cuenta', (public.goal_detail(pg_temp.s('g1')) ->> 'saved')::numeric, 1500);
  raise notice 'OK META-09';
end $$;

-- Lista
do $$
declare v jsonb := public.goals_overview(pg_temp.s('h1'));
begin
  perform pg_temp.expect('LST-05 seis metas', jsonb_array_length(v -> 'goals'), 6);
  perform pg_temp.expect_text('LST-05 primero la activa de prioridad alta', v -> 'goals' -> 0 ->> 'name', 'Emergencias');
  raise notice 'OK LST-05';
end $$;
reset role;

-- ---------------------------------------------------------------------
-- Exportación y aislamiento
-- ---------------------------------------------------------------------
do $$
declare va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
begin
  perform pg_temp.expect('EXIT-30 A: sus metas y la de las dos', jsonb_array_length(va -> 'savings_goals'), 6);
  perform pg_temp.expect('EXIT-30 sigue lo anterior', (case when va ? 'tanda_shares' and va ? 'tandas' then 1 else 0 end), 1);
  raise notice 'OK EXIT-30';
end $$;

select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-100 X ve una meta de H1', 'not_found',
  format('select public.goal_detail(%L)', pg_temp.s('g1')));
select pg_temp.expect_fail('SEC-101 X aparta', 'not_found',
  format('select public.allocate_to_goal(gen_random_uuid(), %L, %L, 1)', pg_temp.s('g1'), pg_temp.s('da')));
select pg_temp.expect_fail('SEC-102 X crea en H1', 'not_found',
  format('select public.create_savings_goal(gen_random_uuid(), %L, %L, ''savings'', ''X'', 1)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-103 X ve la lista de H1', 'not_found',
  format('select public.goals_overview(%L)', pg_temp.s('h1')));
do $$
begin
  perform pg_temp.expect('SEC-104 X no ve filas', (select count(*) from public.savings_goals), 0);
  raise notice 'OK SEC-100..104';
end $$;
reset role;

do $$
begin
  perform pg_temp.check_all('final');
  perform pg_temp.expect('Auditoría de metas', (select count(*) from public.audit_logs l
                                                where l.table_name = 'savings_goals' and l.action = 'insert'
                                                  and l.household_id = pg_temp.s('h1')), 6);
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
