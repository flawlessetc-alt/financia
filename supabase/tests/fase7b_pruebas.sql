-- =====================================================================
-- FINANCIA · Pruebas de la entrega 7B (cierre semanal)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = lunes 21 dic 2026): A y B en H1; X en H2.
-- CASO 10 — semana del lunes 14 al domingo 20 de dic, vista de A:
--   Planeado: sueldo 10,000 el 15; renta 4,000 el 15; Internet 600 el 18.
--   Real: sueldo recibido el 15 por 10,000; renta pagada el 16 por 4,000;
--   Internet sin confirmar; súper de 850 el 14 (visita), no planeado.
--   Fuera de la semana: 999 el domingo 13 y 777 el lunes 21.
--   Esperado: ingresos 10,000 y gastos 4,850; cubiertos 2 de 3 (sueldo y
--   renta); pendiente Internet 600; renta sin diferencia; 850 no planeados;
--   súper 850; el cierre no cambia ningún saldo.
-- B, misma semana: honorarios 5,000 el 18; comida fuera 1,200 el 19; un
--   gasto de 300 el 17 que se anula; aporta 1,000 al ahorro común el 17.
--   Esperado B: ingresos 5,000, gastos 1,200 (lo anulado y la aportación no
--   cuentan), aportó 1,000 al ahorro común.
--   "Juntos": ingresos 15,000, gastos 6,050, cubiertos 2 de 3, aportado 1,000.
--   Ahorro común: ingresos 0, gastos 0, aportado 1,000.
-- Semana que cruza mes y quincena (lunes 28 dic – domingo 3 ene), hoy = 4 ene:
--   A gasta 500 el 31, 700 el 2 y da un apoyo de 100 a B el 1.
--   Esperado: A gastos 1,300 (con "Apoyo dado"); B ingresos 100 ("Apoyo
--   recibido"); "Juntos" gastos 1,200 e ingresos 0 (el apoyo se cancela).
-- =====================================================================

begin;

create or replace function private.today_mx()
returns date
language sql
stable
set search_path = ''
as $$
  select date '2026-12-21';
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

create function pg_temp.pcat(p_name text) returns uuid language sql stable as $$
  select c.id from public.pantry_categories c where c.household_id = pg_temp.s('h1') and c.name = p_name;
$$;

create function pg_temp.ver(p_tx uuid) returns integer language sql stable as $$
  select t.version from public.transactions t where t.id = p_tx;
$$;

create function pg_temp.ledger() returns text language sql stable as $$
  select concat_ws('/', (select count(*) from public.transactions), (select count(*) from public.transaction_entries),
                   (select coalesce(sum(b.balance), 0) from public.account_balances b),
                   (select count(*) from public.scheduled_occurrences));
$$;

-- Un compromiso del cierre por título.
create function pg_temp.commit_item(p_review jsonb, p_title text) returns jsonb language sql stable as $$
  select e from jsonb_array_elements(p_review -> 'commitments' -> 'items') e where e ->> 'title' = p_title;
$$;

create function pg_temp.check_all(p_id text) returns void language plpgsql as $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV libro: %', p_id, v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_pantry_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV-6: %', p_id, v_bad; end if;
end $$;

-- ---------------------------------------------------------------------
-- Catálogo de seguridad (como postgres)
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  if not (select c.relrowsecurity from pg_class c where c.oid = 'public.financial_checkins'::regclass) then
    raise exception 'FALLA SEC-01: financial_checkins sin RLS';
  end if;
  if has_table_privilege('authenticated', 'public.financial_checkins', 'insert') or has_table_privilege('authenticated', 'public.financial_checkins', 'update')
     or has_table_privilege('authenticated', 'public.financial_checkins', 'delete') then
    raise exception 'FALLA SEC-04: escritura directa en financial_checkins';
  end if;
  if (select count(*) from pg_trigger g where g.tgrelid = 'public.financial_checkins'::regclass and g.tgname in ('audit', 'broadcast')) <> 2 then
    raise exception 'FALLA SEC-05: faltan triggers en financial_checkins';
  end if;
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%');
  if v_bad is not null then raise exception 'FALLA SEC-02: sin search_path: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03: ejecutables por anon: %', v_bad; end if;
  if has_function_privilege('authenticated', 'private.weekly_review_data(uuid, text, uuid, date)', 'execute')
     or has_function_privilege('authenticated', 'private.period_commitments(uuid, uuid[], date, date)', 'execute') then
    raise exception 'FALLA SEC-03f: auxiliar expuesto';
  end if;
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname in ('weekly_review', 'mark_week_reviewed', 'weekly_checkin', 'weekly_checkins')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;
  raise notice 'OK SEC-01..05 (7B)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba7b.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba7b.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba7b.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 7B') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('y', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba7b.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 7B') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hmb', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true);
select set_config('t.oa', (select o.id::text from public.economic_owners o where o.member_id = pg_temp.s('hma')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o where o.member_id = pg_temp.s('hmb')), true),
       set_config('t.os', (select o.id::text from public.economic_owners o where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true);

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 20000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.cs', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('os'), 'savings', 'Ahorro común', 0, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.sueldo', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'income', 'Sueldo', pg_temp.s('oa'), 10000,
  'once', '2026-12-15', null, false, pg_temp.s('da'), null, pg_temp.cat('Sueldo')) -> 'result' ->> 'id', true);
select set_config('t.renta', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Renta', pg_temp.s('oa'), 4000,
  'once', '2026-12-15', null, false, pg_temp.s('da'), null, pg_temp.cat('Vivienda')) -> 'result' ->> 'id', true);
select set_config('t.inet', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Internet', pg_temp.s('oa'), 600,
  'once', '2026-12-18', null, false, pg_temp.s('da'), null, pg_temp.cat('Teléfono e internet')) -> 'result' ->> 'id', true);
select public.confirm_occurrence(gen_random_uuid(), pg_temp.s('sueldo'), '2026-12-15', 0, 10000, '2026-12-15', pg_temp.s('da'), null, pg_temp.cat('Sueldo'));
select public.confirm_occurrence(gen_random_uuid(), pg_temp.s('renta'), '2026-12-15', 0, 4000, '2026-12-16', pg_temp.s('da'), null, pg_temp.cat('Vivienda'));
select set_config('t.leche', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Leche', pg_temp.pcat('Lácteos'), 'l') -> 'result' ->> 'id', true);
select public.create_shopping_trip(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), '2026-12-14', 'Súper', null,
  jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('leche'), 'quantity', 4, 'price', 112)),
  jsonb_build_array(jsonb_build_object('account_id', pg_temp.s('da'), 'amount', 850, 'category_id', pg_temp.cat('Súper y despensa'))));
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-13', 999, pg_temp.s('da'), null, pg_temp.cat('Otros gastos'), 'Semana anterior');
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-21', 777, pg_temp.s('da'), null, pg_temp.cat('Otros gastos'), 'Semana siguiente');
reset role;

select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 5000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'income', '2026-12-18', 5000, pg_temp.s('db'), null, pg_temp.cat('Honorarios'), 'Proyecto');
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-19', 1200, pg_temp.s('db'), null, pg_temp.cat('Comida fuera'), 'Cena');
select set_config('t.tx300', public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-17', 300, pg_temp.s('db'), null,
  pg_temp.cat('Ropa y calzado'), 'Se canceló') -> 'result' ->> 'id', true);
select public.void_transaction(gen_random_uuid(), pg_temp.s('tx300'), pg_temp.ver(pg_temp.s('tx300')), 'Error');
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'contribution', '2026-12-17', 1000, pg_temp.s('db'), pg_temp.s('cs'), null, 'Aportación');
reset role;

-- ---------------------------------------------------------------------
-- CIE-01 Caso 10 al centavo (vista de A) y el cierre no escribe
-- ---------------------------------------------------------------------
select set_config('t.ledger0', pg_temp.ledger(), true);
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.ra', public.weekly_review(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-14')::text, true);
reset role;

do $$
declare
  r jsonb := current_setting('t.ra')::jsonb;
begin
  perform pg_temp.expect_text('CIE-01 semana', (r ->> 'week_start') || '..' || (r ->> 'week_end'), '2026-12-14..2026-12-20');
  perform pg_temp.expect('CIE-01 ingresos', (r ->> 'income')::numeric, 10000);
  perform pg_temp.expect('CIE-01 gastos', (r ->> 'expense')::numeric, 4850);
  perform pg_temp.expect('CIE-01 compromisos', (r -> 'commitments' ->> 'total')::int, 3);
  perform pg_temp.expect('CIE-01 cubiertos', (r -> 'commitments' ->> 'covered')::int, 2);
  perform pg_temp.expect('CIE-01 pendiente', (r -> 'commitments' ->> 'pending_amount')::numeric, 600);
  perform pg_temp.expect_text('CIE-01 Internet pendiente', pg_temp.commit_item(r, 'Internet') ->> 'status', 'pending');
  perform pg_temp.expect('CIE-01 renta sin diferencia', (pg_temp.commit_item(r, 'Renta') ->> 'difference')::numeric, 0);
  perform pg_temp.expect('CIE-01 sueldo sin diferencia', (pg_temp.commit_item(r, 'Sueldo') ->> 'difference')::numeric, 0);
  perform pg_temp.expect('CIE-01 no planeado', (r -> 'unplanned' ->> 'amount')::numeric, 850);
  perform pg_temp.expect_text('CIE-01 no planeado: súper', r -> 'unplanned' -> 'items' -> 0 ->> 'category', 'Súper y despensa');
  perform pg_temp.expect('CIE-01 súper de la semana', (r -> 'groceries' ->> 'amount')::numeric, 850);
  perform pg_temp.expect_text('CIE-01 gastos por categoría', (select string_agg((e ->> 'name') || ' ' || (e ->> 'amount'), ', ')
    from jsonb_array_elements(r -> 'expense_by_category') e), 'Vivienda 4000.00, Súper y despensa 850.00');
  perform pg_temp.expect('CIE-01 próximos 14 días: Internet vencido', (r -> 'next_14_days' ->> 'total')::numeric, 600);
  perform pg_temp.expect_text('CIE-01 vencido marcado', r -> 'next_14_days' -> 'items' -> 0 ->> 'overdue', 'true');
  perform pg_temp.expect_text('CIE-01 semana cerrada', r ->> 'is_closed', 'true');
  perform pg_temp.expect_text('CIE-01 el cierre no cambia ningún saldo', pg_temp.ledger(), current_setting('t.ledger0'));
  raise notice 'OK CIE-01 Caso 10';
end $$;

-- El disponible es el mismo que en Inicio.
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect('CIE-01 disponible de hoy', (current_setting('t.ra')::jsonb ->> 'available')::numeric,
  (public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa')) ->> 'available')::numeric);
select pg_temp.expect_text('CIE-01 semana por omisión (hoy lunes: la anterior)',
  public.weekly_review(pg_temp.s('h1'), 'member', pg_temp.s('oa')) ->> 'week_start', '2026-12-14');
reset role;

-- ---------------------------------------------------------------------
-- CIE-02 Anulados y aportaciones no cuentan; CIE-03 las cuatro vistas
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare
  rb jsonb := public.weekly_review(pg_temp.s('h1'), 'member', pg_temp.s('ob'), '2026-12-14');
  rj jsonb := public.weekly_review(pg_temp.s('h1'), 'joint', null, '2026-12-14');
  rs jsonb := public.weekly_review(pg_temp.s('h1'), 'shared', null, '2026-12-14');
begin
  perform pg_temp.expect('CIE-02 B ingresos', (rb ->> 'income')::numeric, 5000);
  perform pg_temp.expect('CIE-02 B gastos (sin anulado ni aportación)', (rb ->> 'expense')::numeric, 1200);
  perform pg_temp.expect('CIE-02 B no planeado', (rb -> 'unplanned' ->> 'amount')::numeric, 1200);
  perform pg_temp.expect('CIE-02 B aportó al ahorro común', (rb -> 'shared_savings' ->> 'contributed')::numeric, 1000);
  perform pg_temp.expect('CIE-02 B sin compromisos', (rb -> 'commitments' ->> 'total')::int, 0);
  perform pg_temp.expect('CIE-03 Juntos ingresos', (rj ->> 'income')::numeric, 15000);
  perform pg_temp.expect('CIE-03 Juntos gastos', (rj ->> 'expense')::numeric, 6050);
  perform pg_temp.expect('CIE-03 Juntos cubiertos', (rj -> 'commitments' ->> 'covered')::int, 2);
  perform pg_temp.expect('CIE-03 Juntos aportado', (rj -> 'shared_savings' ->> 'contributed')::numeric, 1000);
  perform pg_temp.expect_text('CIE-03 Juntos: aportó B', rj -> 'shared_savings' -> 'by_owner' -> 0 ->> 'owner_id', pg_temp.s('ob')::text);
  perform pg_temp.expect('CIE-03 ahorro común: sin ingresos ni gastos', (rs ->> 'income')::numeric + (rs ->> 'expense')::numeric, 0);
  perform pg_temp.expect('CIE-03 ahorro común: aportado', (rs -> 'shared_savings' ->> 'contributed')::numeric, 1000);
  perform pg_temp.expect_text('CIE-03 A puede revisar Juntos', rj ->> 'can_review', 'true');
  perform pg_temp.expect_text('CIE-03 A no revisa la vista de B', rb ->> 'can_review', 'false');
  raise notice 'OK CIE-02/03 vistas';
end $$;
reset role;

-- ---------------------------------------------------------------------
-- CIE-04 Revisado: nota y foto de las cifras; permisos e idempotencia
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('CIE-04 semana que no empieza en lunes', 'invalid_input',
  format('select public.mark_week_reviewed(gen_random_uuid(), %L, ''member'', %L, ''2026-12-15'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('CIE-04 semana futura', 'invalid_input',
  format('select public.weekly_review(%L, ''member'', %L, ''2026-12-28'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('CIE-04 la vista de B no la revisa A', 'not_found',
  format('select public.mark_week_reviewed(gen_random_uuid(), %L, ''member'', %L, ''2026-12-14'')', pg_temp.s('h1'), pg_temp.s('ob')));
select pg_temp.expect_fail('CIE-04 nota muy larga', 'invalid_input',
  format('select public.mark_week_reviewed(gen_random_uuid(), %L, ''joint'', null, ''2026-12-14'', %L)', pg_temp.s('h1'), repeat('x', 501)));
select set_config('t.rq', gen_random_uuid()::text, true);
select set_config('t.ck', public.mark_week_reviewed(pg_temp.s('rq'), pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-14', 'Todo en orden')
  -> 'result' ->> 'id', true);
select pg_temp.expect_text('CIE-04 reintento', public.mark_week_reviewed(pg_temp.s('rq'), pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-14', 'Todo en orden')
  ->> 'status', 'replayed');
-- Algo cambia después de revisar: un gasto del 17 que se olvidó.
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-17', 150, pg_temp.s('da'), null, pg_temp.cat('Transporte'), 'Taxi');
select pg_temp.expect('CIE-04 el cierre de hoy ya lo incluye', (public.weekly_review(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-14') ->> 'expense')::numeric, 5000);
select pg_temp.expect('CIE-04 la foto guarda lo de ese momento', (public.weekly_checkin(pg_temp.s('ck')) -> 'snapshot' ->> 'expense')::numeric, 4850);
select pg_temp.expect_text('CIE-04 con su nota', public.weekly_checkin(pg_temp.s('ck')) ->> 'note', 'Todo en orden');
select pg_temp.expect_text('CIE-04 aparece en el cierre', (select e ->> 'member_name' || '|' || (e ->> 'mine')
  from jsonb_array_elements(public.weekly_review(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-14') -> 'checkins') e), 'Prueba A|true');
select public.mark_week_reviewed(gen_random_uuid(), pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-14', 'Faltaba el taxi');
select pg_temp.expect('CIE-04 volver a marcar actualiza la foto', (public.weekly_checkin(pg_temp.s('ck')) -> 'snapshot' ->> 'expense')::numeric, 5000);
select pg_temp.expect('CIE-04 una revisión por persona, vista y semana', (select count(*) from public.financial_checkins), 1);
reset role;

select pg_temp.as_user('b');
set local role authenticated;
select public.mark_week_reviewed(gen_random_uuid(), pg_temp.s('h1'), 'joint', null, '2026-12-14', null);
select pg_temp.expect('CIE-04 B ve la revisión de A', jsonb_array_length(public.weekly_checkins(pg_temp.s('h1'))), 2);
select pg_temp.expect_text('CIE-04 B no revisó la vista de A', (select string_agg(e ->> 'mine', ',')
  from jsonb_array_elements(public.weekly_review(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-14') -> 'checkins') e), 'false');
reset role;

-- ---------------------------------------------------------------------
-- CIE-05 Aviso del domingo 18:00 (bandeja de la 7A)
-- ---------------------------------------------------------------------
select pg_temp.expect_text('CIE-05 el sábado 19 la semana lista es la del 7 al 13', private.ready_review_sunday('2026-12-19')::text, '2026-12-13');
select private.generate_notifications(pg_temp.s('h1'), '2026-12-19');
select pg_temp.expect('CIE-05 aviso de la semana del 7 al 13 para las dos', (select count(*) from public.notifications n
  where n.household_id = pg_temp.s('h1') and n.source_type = 'weekly_review' and n.due_date = '2026-12-13'), 2);
select private.generate_notifications(pg_temp.s('h1'), '2026-12-21');
select pg_temp.expect('CIE-05 A ya revisó: no le llega', (select count(*) from public.notifications n
  where n.member_id = pg_temp.s('hma') and n.source_type = 'weekly_review' and n.due_date = '2026-12-20'), 0);
select pg_temp.expect('CIE-05 B revisó Juntos: su aviso ya no está vigente', (select count(*) from public.notifications n
  where n.member_id = pg_temp.s('hmb') and n.source_type = 'weekly_review' and n.due_date = '2026-12-20' and n.resolved_at is null), 0);

-- Semana siguiente: A no la ha revisado; B apaga el cierre semanal.
create or replace function private.today_mx() returns date language sql stable set search_path = '' as $$ select date '2026-12-28'; $$;
select pg_temp.as_user('b');
set local role authenticated;
select public.update_reminder_setting(gen_random_uuid(), pg_temp.s('h1'), 'weekly', false, 1, true);
reset role;
select private.generate_notifications(pg_temp.s('h1'), '2026-12-28');
select pg_temp.expect_text('CIE-05 A recibe el aviso del domingo 27', (select n.title || '|' || n.link from public.notifications n
  where n.member_id = pg_temp.s('hma') and n.source_type = 'weekly_review' and n.due_date = '2026-12-27'),
  'Tu cierre de la semana está listo|/cierre?semana=2026-12-21');
select pg_temp.expect('CIE-05 B lo apagó', (select count(*) from public.notifications n
  where n.member_id = pg_temp.s('hmb') and n.source_type = 'weekly_review' and n.due_date = '2026-12-27'), 0);
select pg_temp.expect('CIE-05 al apagarlo, sus avisos de cierre salen de la bandeja', (select count(*) from public.notifications n
  where n.member_id = pg_temp.s('hmb') and n.kind = 'weekly' and n.resolved_at is null and n.dismissed_at is null), 0);
select pg_temp.as_user('a');
set local role authenticated;
select public.mark_week_reviewed(gen_random_uuid(), pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-21', null);
reset role;
select pg_temp.expect_text('CIE-05 al revisar, el aviso sale de la bandeja', (select (n.resolved_at is not null)::text from public.notifications n
  where n.member_id = pg_temp.s('hma') and n.source_type = 'weekly_review' and n.due_date = '2026-12-27'), 'true');

-- ---------------------------------------------------------------------
-- CIE-06 Semana que cruza mes y quincena; apoyos entre ustedes
-- ---------------------------------------------------------------------
create or replace function private.today_mx() returns date language sql stable set search_path = '' as $$ select date '2027-01-04'; $$;
select pg_temp.as_user('a');
set local role authenticated;
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-31', 500, pg_temp.s('da'), null, pg_temp.cat('Otros gastos'), 'Fin de año');
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2027-01-02', 700, pg_temp.s('da'), null, pg_temp.cat('Otros gastos'), 'Año nuevo');
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'support', '2027-01-01', 100, pg_temp.s('da'), pg_temp.s('db'), null, 'Apoyo');
do $$
declare
  ra jsonb := public.weekly_review(pg_temp.s('h1'), 'member', pg_temp.s('oa'));
  rb jsonb := public.weekly_review(pg_temp.s('h1'), 'member', pg_temp.s('ob'), '2026-12-28');
  rj jsonb := public.weekly_review(pg_temp.s('h1'), 'joint', null, '2026-12-28');
begin
  perform pg_temp.expect_text('CIE-06 semana por omisión', ra ->> 'week_start', '2026-12-28');
  perform pg_temp.expect('CIE-06 A gastos (con apoyo dado)', (ra ->> 'expense')::numeric, 1300);
  perform pg_temp.expect('CIE-06 B ingresos (apoyo recibido)', (rb ->> 'income')::numeric, 100);
  perform pg_temp.expect('CIE-06 Juntos: el apoyo se cancela', (rj ->> 'expense')::numeric, 1200);
  perform pg_temp.expect('CIE-06 Juntos: sin ingresos', (rj ->> 'income')::numeric, 0);
  raise notice 'OK CIE-06 cruce de mes y quincena';
end $$;
reset role;

-- ---------------------------------------------------------------------
-- CIE-07 Aislamiento y sin escritura directa
-- ---------------------------------------------------------------------
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-160 cierre de otro espacio', 'not_found',
  format('select public.weekly_review(%L, ''joint'')', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-161 vista de una persona de otro espacio', 'not_found',
  format('select public.weekly_review(%L, ''member'', %L)', pg_temp.s('h2'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-162 marcar en otro espacio', 'not_found',
  format('select public.mark_week_reviewed(gen_random_uuid(), %L, ''joint'', null, ''2026-12-14'')', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-163 leer una revisión ajena', 'not_found',
  format('select public.weekly_checkin(%L)', pg_temp.s('ck')));
select pg_temp.expect_fail('SEC-164 escribir directo', '42501',
  format('insert into public.financial_checkins (household_id, member_id, view, week_start, snapshot) values (%L, %L, ''joint'', ''2026-12-14'', ''{}'')',
         pg_temp.s('h1'), pg_temp.s('hma')));
select pg_temp.expect('SEC-165 RLS: no ve revisiones ajenas', (select count(*) from public.financial_checkins), 0);
reset role;

-- ---------------------------------------------------------------------
-- CIE-08 Exportación, auditoría e invariantes (como postgres)
-- ---------------------------------------------------------------------
do $$
declare
  va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
begin
  perform pg_temp.expect('EXIT-35 revisiones de A', jsonb_array_length(va -> 'weekly_checkins'), 2);
  perform pg_temp.expect('EXIT-35 sigue lo anterior', (case when va ? 'reminders' and va ? 'pantry' then 1 else 0 end), 1);
  perform pg_temp.expect('CIE-08 auditado', (select count(*) from public.audit_logs l
    where l.table_name = 'financial_checkins' and l.household_id = pg_temp.s('h1')), 4);
  perform pg_temp.check_all('final');
  raise notice 'OK EXIT-35, auditoría e invariantes';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
