-- =====================================================================
-- FINANCIA · Pruebas de la entrega 6B (visitas al súper ligadas a su gasto)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   Cuentas de A: DA débito 10,000; EA efectivo 2,000; TA tarjeta (corte 5,
--   paga 20 días después). B: DB débito 5,000.
--   Despensa de A: Arroz (kg, inicial 1), Huevo (pieza). Lista de A: Huevo
--   30 pendiente y "Velas" (texto libre) ya tachado.
-- Caso 9: visita del 14 dic pagada con 600 de tarjeta y 250 en efectivo;
--   arroz 2 kg a 64.00, huevo 30 piezas a 96.00 y "Despensa varia" 1
--   paquete a 660.00 (suma 820.00). Esperado: gasto total 850 una sola vez,
--   el disponible baja 250, la tarjeta debe 600, el arroz sube 2 kg y la
--   diferencia es 30.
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

create function pg_temp.pcat(p_name text) returns uuid language sql stable as $$
  select c.id from public.pantry_categories c where c.household_id = pg_temp.s('h1') and c.name = p_name;
$$;

create function pg_temp.cat(p_name text) returns uuid language sql stable as $$
  select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.name = p_name;
$$;

create function pg_temp.stock(p_item uuid) returns numeric language sql stable as $$
  select coalesce(sum(m.quantity), 0) from public.pantry_movements m where m.item_id = p_item;
$$;

create function pg_temp.bal(p_account uuid) returns numeric language sql stable as $$
  select coalesce((select b.balance from public.account_balances b where b.account_id = p_account), 0);
$$;

create function pg_temp.ver(p_tx uuid) returns integer language sql stable as $$
  select t.version from public.transactions t where t.id = p_tx;
$$;

create function pg_temp.tv(p_trip uuid) returns integer language sql stable as $$
  select t.version from public.shopping_trips t where t.id = p_trip;
$$;

-- Libro completo: movimientos, asientos y suma de saldos.
create function pg_temp.ledger() returns text language sql stable as $$
  select concat_ws('/', (select count(*) from public.transactions), (select count(*) from public.transaction_entries),
                   (select coalesce(sum(b.balance), 0) from public.account_balances b));
$$;

-- Gastado en una categoría (movimientos registrados).
create function pg_temp.spent(p_cat uuid) returns numeric language sql stable as $$
  select coalesce(sum(t.amount), 0) from public.transactions t
  where t.category_id = p_cat and t.status = 'posted' and t.type = 'expense';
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
declare
  v_bad text;
  t text;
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
    and p.proname in ('follow_replaced_transaction', 'lock_shopping_trip', 'valid_trip_date', 'add_trip_lines',
                      'attach_list_entries', 'link_trip_transaction', 'trip_summary', 'check_pantry_invariants', 'pantry_export')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('create_shopping_trip', 'update_shopping_trip', 'add_shopping_trip_items', 'remove_shopping_trip_item',
                      'link_shopping_trip_expense', 'unlink_shopping_trip_expense', 'shopping_trips', 'shopping_trip_detail',
                      'linkable_trip_expenses', 'shopping_list', 'pantry_item_detail')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  foreach t in array array['shopping_trips', 'shopping_trip_items', 'shopping_trip_transactions'] loop
    if has_table_privilege('authenticated', 'public.' || t, 'insert') or has_table_privilege('authenticated', 'public.' || t, 'update')
       or has_table_privilege('authenticated', 'public.' || t, 'delete') then
      raise exception 'FALLA SEC-04: escritura directa en %', t;
    end if;
    if (select count(*) from pg_trigger g where g.tgrelid = ('public.' || t)::regclass and g.tgname in ('audit', 'broadcast')) <> 2 then
      raise exception 'FALLA SEC-05: faltan triggers en %', t;
    end if;
  end loop;
  raise notice 'OK SEC-01..05 (6B)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio, cuentas y despensa
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba6b.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba6b.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba6b.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 6B') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('w', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba6b.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 6B') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 10000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ea', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'cash', 'Efectivo A', 2000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 50000, 'Banco', '1234', '2026-09-01') -> 'result' ->> 'account_id'), true);
select set_config('t.arroz', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Arroz', pg_temp.pcat('Abarrotes'), 'kg', 1, 1) -> 'result' ->> 'id', true);
select set_config('t.huevo', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Huevo', pg_temp.pcat('Lácteos'), 'piece', 12) -> 'result' ->> 'id', true);
select set_config('t.viejo', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Viejo', pg_temp.pcat('Otros'), 'piece') -> 'result' ->> 'id', true);
select public.update_pantry_item(gen_random_uuid(), pg_temp.s('viejo'), 1, 'Viejo', pg_temp.pcat('Otros'), 'piece', null, null, true);
select set_config('t.lh', public.add_to_shopping_list(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('huevo'), null, 30) -> 'result' ->> 'id', true);
select set_config('t.lv', public.add_to_shopping_list(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), null, 'Velas') -> 'result' ->> 'id', true);
select public.update_shopping_list_item(gen_random_uuid(), pg_temp.s('lv'), 1, null, true);

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 5000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.txb', public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-14', 120, pg_temp.s('db'),
  null, pg_temp.cat('Súper y despensa'), 'Súper de B') -> 'result' ->> 'id', true);
select set_config('t.b_item', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'Pan', pg_temp.pcat('Otros'), 'piece') -> 'result' ->> 'id', true);
reset role;

-- Antes de la visita (como postgres, para leer el libro completo).
select set_config('t.led0', pg_temp.ledger(), true),
       set_config('t.spent0', pg_temp.spent(pg_temp.cat('Súper y despensa'))::text, true);
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.av0', public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null) ->> 'available', true);

-- ---------------------------------------------------------------------
-- VIS-01 Validaciones al registrar una visita
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('VIS-01a fecha futura', 'invalid_input',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-17'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 1))));
select pg_temp.expect_fail('VIS-01b sin productos ni pagos', 'invalid_input',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('VIS-01c cantidad cero', 'invalid_input',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 0))));
select pg_temp.expect_fail('VIS-01d precio negativo', 'invalid_input',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 1, 'price', -1))));
select pg_temp.expect_fail('VIS-01e producto archivado', 'invalid_input',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('viejo'), 'quantity', 1))));
select pg_temp.expect_fail('VIS-01f el mismo producto dos veces', 'invalid_input',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 1),
                                                              jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 2))));
select pg_temp.expect_fail('VIS-01g producto de la otra persona', 'forbidden',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('b_item'), 'quantity', 1))));
select pg_temp.expect_fail('VIS-01h pago con cuenta de la otra persona', 'expense_not_eligible',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, ''[]'', %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('account_id', pg_temp.s('db'), 'amount', 10, 'category_id', pg_temp.cat('Súper y despensa')))));
select pg_temp.expect_fail('VIS-01i pago sin categoría de gasto (reglas de la Fase 2)', 'invalid_category',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, ''[]'', %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('account_id', pg_temp.s('da'), 'amount', 10))));
select pg_temp.expect_fail('VIS-01j producto nuevo con nombre repetido', 'duplicate_name',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('new_item',
           jsonb_build_object('name', 'arroz', 'category_id', pg_temp.pcat('Abarrotes'), 'unit', 'kg'), 'quantity', 1))));

-- ---------------------------------------------------------------------
-- VIS-02 / Caso 9: registrar visita y gasto en un paso
-- ---------------------------------------------------------------------
select set_config('t.rq1', gen_random_uuid()::text, true);
select set_config('t.r1', public.create_shopping_trip(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('oa'), '2026-12-14', 'Súper Centro', null,
  jsonb_build_array(
    jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 2, 'price', 64),
    jsonb_build_object('item_id', pg_temp.s('huevo'), 'quantity', 30, 'price', 96),
    jsonb_build_object('new_item', jsonb_build_object('name', 'Despensa varia', 'category_id', pg_temp.pcat('Abarrotes'), 'unit', 'package'),
                       'quantity', 1, 'price', 660)),
  jsonb_build_array(
    jsonb_build_object('account_id', pg_temp.s('ta'), 'amount', 600, 'category_id', pg_temp.cat('Súper y despensa')),
    jsonb_build_object('account_id', pg_temp.s('ea'), 'amount', 250, 'category_id', pg_temp.cat('Súper y despensa'))),
  array[pg_temp.s('lv')])::text, true);
select set_config('t.trip1', current_setting('t.r1')::jsonb -> 'result' ->> 'id', true),
       set_config('t.tx600', current_setting('t.r1')::jsonb -> 'result' -> 'transaction_ids' ->> 0, true),
       set_config('t.tx250', current_setting('t.r1')::jsonb -> 'result' -> 'transaction_ids' ->> 1, true);

do $$
declare
  d jsonb := public.shopping_trip_detail(pg_temp.s('trip1'));
  l jsonb := public.shopping_list(pg_temp.s('h1'), pg_temp.s('oa'));
  v jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
  r jsonb;
begin
  perform pg_temp.expect('CASO 9 dos gastos enlazados', (d ->> 'expenses_count')::numeric, 2);
  perform pg_temp.expect('CASO 9 gasto total', (d ->> 'expenses_total')::numeric, 850);
  perform pg_temp.expect('CASO 9 anotado', (d ->> 'priced_total')::numeric, 820);
  perform pg_temp.expect('CASO 9 diferencia', (d ->> 'difference')::numeric, 30);
  perform pg_temp.expect_text('CASO 9 gasto válido', d ->> 'expense_status', 'ok');
  perform pg_temp.expect('CASO 9 tres productos', jsonb_array_length(d -> 'lines'), 3);
  perform pg_temp.expect('CASO 9 el arroz sube 2 kg', pg_temp.stock(pg_temp.s('arroz')), 3);
  perform pg_temp.expect('CASO 9 huevo', pg_temp.stock(pg_temp.s('huevo')), 30);
  perform pg_temp.expect('CASO 9 disponible baja 250', current_setting('t.av0')::numeric - (v ->> 'available')::numeric, 250);
  perform pg_temp.expect('CASO 9 tarjeta debe 600', pg_temp.bal(pg_temp.s('ta')), -600);
  perform pg_temp.expect('CASO 9 efectivo', pg_temp.bal(pg_temp.s('ea')), 1750);
  perform pg_temp.expect_text('VIS-02 gasto con fecha de la visita',
    (select string_agg(distinct t.operation_date::text, ',') from public.transactions t where t.id in (pg_temp.s('tx600'), pg_temp.s('tx250'))), '2026-12-14');
  perform pg_temp.expect_text('VIS-02 descripción', (select t.description from public.transactions t where t.id = pg_temp.s('tx600')), 'Súper · Súper Centro');
  perform pg_temp.expect('VIS-02 la lista ya no muestra lo comprado', jsonb_array_length(l -> 'entries'), 0);
  perform pg_temp.expect('VIS-02 huevo comprado en la visita', (select count(*) from public.shopping_list_items s
    where s.id in (pg_temp.s('lh'), pg_temp.s('lv')) and s.status = 'bought' and s.trip_id = pg_temp.s('trip1')), 2);
  perform pg_temp.expect('VIS-02 compras con fecha de la visita', (select count(*) from public.pantry_movements m
    join public.shopping_trip_items x on x.movement_id = m.id where x.trip_id = pg_temp.s('trip1') and m.kind = 'purchase' and m.occurred_on = '2026-12-14'), 3);
  select e into r from jsonb_array_elements(public.pantry_item_detail(pg_temp.s('arroz')) -> 'movements') e where e ->> 'kind' = 'purchase';
  perform pg_temp.expect_text('VIS-02 historial dice de qué visita', r ->> 'trip_id', pg_temp.s('trip1')::text);
  perform pg_temp.expect('VIS-02 historial con precio', (r ->> 'price')::numeric, 64);
  raise notice 'OK CASO 9 y VIS-02';
end $$;

-- Idempotencia: el reintento no captura otro gasto.
do $$
declare v jsonb;
begin
  v := public.create_shopping_trip(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('oa'), '2026-12-14', 'Súper Centro', null,
    jsonb_build_array(
      jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 2, 'price', 64),
      jsonb_build_object('item_id', pg_temp.s('huevo'), 'quantity', 30, 'price', 96),
      jsonb_build_object('new_item', jsonb_build_object('name', 'Despensa varia', 'category_id', pg_temp.pcat('Abarrotes'), 'unit', 'package'),
                         'quantity', 1, 'price', 660)),
    jsonb_build_array(
      jsonb_build_object('account_id', pg_temp.s('ta'), 'amount', 600, 'category_id', pg_temp.cat('Súper y despensa')),
      jsonb_build_object('account_id', pg_temp.s('ea'), 'amount', 250, 'category_id', pg_temp.cat('Súper y despensa'))),
    array[pg_temp.s('lv')]);
  perform pg_temp.expect_text('IDEM-6b reintento', v ->> 'status', 'replayed');
  perform pg_temp.expect_text('IDEM-6b misma visita', v -> 'result' ->> 'id', pg_temp.s('trip1')::text);
  perform pg_temp.expect('IDEM-6b una sola visita', (select count(*) from public.shopping_trips t where t.owner_id = pg_temp.s('oa')), 1);
  perform pg_temp.expect('IDEM-6b el arroz no sube dos veces', pg_temp.stock(pg_temp.s('arroz')), 3);
  raise notice 'OK IDEM-6b';
end $$;
reset role;

-- Prueba de cierre: el gasto cuenta una sola vez (como postgres).
do $$
begin
  perform pg_temp.expect('CIERRE gasto en la categoría una vez',
    pg_temp.spent(pg_temp.cat('Súper y despensa')) - current_setting('t.spent0')::numeric, 850);
  perform pg_temp.expect('CIERRE dos movimientos nuevos', split_part(pg_temp.ledger(), '/', 1)::numeric - split_part(current_setting('t.led0'), '/', 1)::numeric, 2);
  perform pg_temp.expect('CIERRE saldos bajan 850', split_part(pg_temp.ledger(), '/', 3)::numeric - split_part(current_setting('t.led0'), '/', 3)::numeric, -850);
  raise notice 'OK CIERRE registrar';
end $$;
do $$ begin perform pg_temp.check_all('VIS-02'); end $$;

-- ---------------------------------------------------------------------
-- VIS-03 Enlazar a un gasto que ya se capturó (el libro no cambia)
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.tx300', public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-15', 300, pg_temp.s('da'),
  null, pg_temp.cat('Súper y despensa'), 'Súper chico') -> 'result' ->> 'id', true);
select set_config('t.trip2', public.create_shopping_trip(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), '2026-12-15', null, null,
  jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 1))) -> 'result' ->> 'id', true);
reset role;
select set_config('t.led1', pg_temp.ledger(), true);
select pg_temp.as_user('a');
set local role authenticated;

do $$
declare
  e jsonb := public.linkable_trip_expenses(pg_temp.s('trip2'));
  d jsonb;
begin
  perform pg_temp.expect('VIS-03 solo gastos libres de A', jsonb_array_length(e), 1);
  perform pg_temp.expect_text('VIS-03 el más cercano', e -> 0 ->> 'transaction_id', pg_temp.s('tx300')::text);
  perform public.link_shopping_trip_expense(gen_random_uuid(), pg_temp.s('trip2'), pg_temp.s('tx300'));
  d := public.shopping_trip_detail(pg_temp.s('trip2'));
  perform pg_temp.expect('VIS-03 enlazado', (d ->> 'expenses_total')::numeric, 300);
  perform pg_temp.expect('VIS-07 sin precios no hay diferencia', (d ->> 'difference')::numeric, null);
  perform pg_temp.expect('VIS-07 un producto sin precio', (d ->> 'unpriced_lines')::numeric, 1);
  perform pg_temp.expect('VIS-03 ya no aparece para enlazar', jsonb_array_length(public.linkable_trip_expenses(pg_temp.s('trip2'))), 0);
  raise notice 'OK VIS-03';
end $$;

select pg_temp.expect_fail('VIS-04a un gasto en dos visitas', 'expense_in_trip',
  format('select public.link_shopping_trip_expense(gen_random_uuid(), %L, %L)', pg_temp.s('trip1'), pg_temp.s('tx300')));
select pg_temp.expect_fail('VIS-04b el gasto de la otra visita', 'expense_in_trip',
  format('select public.link_shopping_trip_expense(gen_random_uuid(), %L, %L)', pg_temp.s('trip2'), pg_temp.s('tx250')));
select pg_temp.expect_fail('VIS-05a gasto de la otra persona', 'expense_not_eligible',
  format('select public.link_shopping_trip_expense(gen_random_uuid(), %L, %L)', pg_temp.s('trip2'), pg_temp.s('txb')));
reset role;
do $$
begin
  perform pg_temp.expect_text('CIERRE enlazar no toca el libro', pg_temp.ledger(), current_setting('t.led1'));
end $$;
select pg_temp.as_user('a');
set local role authenticated;
select public.unlink_shopping_trip_expense(gen_random_uuid(), pg_temp.s('trip2'), pg_temp.s('tx300'));
select pg_temp.expect_fail('VIS-03b quitar un enlace que no existe', 'not_found',
  format('select public.unlink_shopping_trip_expense(gen_random_uuid(), %L, %L)', pg_temp.s('trip2'), pg_temp.s('tx300')));
select public.link_shopping_trip_expense(gen_random_uuid(), pg_temp.s('trip2'), pg_temp.s('tx300'));
reset role;
do $$
begin
  perform pg_temp.expect_text('CIERRE quitar y volver a enlazar no toca el libro', pg_temp.ledger(), current_setting('t.led1'));
  perform pg_temp.check_all('VIS-03');
  raise notice 'OK CIERRE enlazar';
end $$;

-- ---------------------------------------------------------------------
-- VIS-06 Corregir y anular el gasto enlazado
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.tx620', public.replace_transaction(gen_random_uuid(), pg_temp.s('tx600'), pg_temp.ver(pg_temp.s('tx600')), '2026-12-14', 620,
  pg_temp.s('ta'), null, pg_temp.cat('Súper y despensa'), 'Súper corregido', null, 'Eran 620') -> 'result' ->> 'id', true);
do $$
declare d jsonb := public.shopping_trip_detail(pg_temp.s('trip1'));
begin
  perform pg_temp.expect('VIS-06a el enlace sigue al reemplazo', (select count(*) from public.shopping_trip_transactions l
    where l.trip_id = pg_temp.s('trip1') and l.transaction_id = pg_temp.s('tx620')), 1);
  perform pg_temp.expect('VIS-06a total corregido', (d ->> 'expenses_total')::numeric, 870);
  perform pg_temp.expect('VIS-06a diferencia corregida', (d ->> 'difference')::numeric, 50);
  perform pg_temp.expect_text('VIS-06a sigue válido', d ->> 'expense_status', 'ok');
  raise notice 'OK VIS-06a';
end $$;
select public.void_transaction(gen_random_uuid(), pg_temp.s('tx250'), pg_temp.ver(pg_temp.s('tx250')), 'Me equivoqué');
do $$
declare d jsonb := public.shopping_trip_detail(pg_temp.s('trip1'));
begin
  perform pg_temp.expect_text('VIS-06b sin gasto válido', d ->> 'expense_status', 'void');
  perform pg_temp.expect('VIS-06b cuenta lo vigente', (d ->> 'expenses_total')::numeric, 620);
  perform pg_temp.expect('VIS-06b la visita sigue', jsonb_array_length(d -> 'lines'), 3);
  perform pg_temp.expect('VIS-06b la existencia no cambia', pg_temp.stock(pg_temp.s('arroz')), 4);
  perform pg_temp.expect_text('VIS-06b se ve anulado', (select e ->> 'status' from jsonb_array_elements(d -> 'expenses') e
    where e ->> 'transaction_id' = pg_temp.s('tx250')::text), 'void');
  raise notice 'OK VIS-06b';
end $$;
select pg_temp.expect_fail('VIS-05b un gasto anulado no se enlaza', 'expense_not_eligible',
  format('select public.link_shopping_trip_expense(gen_random_uuid(), %L, %L)', pg_temp.s('trip2'), pg_temp.s('tx250')));
select public.unlink_shopping_trip_expense(gen_random_uuid(), pg_temp.s('trip1'), pg_temp.s('tx250'));
do $$
begin
  perform pg_temp.expect_text('VIS-06c al quitar el anulado vuelve a ser válido',
    public.shopping_trip_detail(pg_temp.s('trip1')) ->> 'expense_status', 'ok');
end $$;

-- ---------------------------------------------------------------------
-- VIS-08 Editar la visita y sus productos
-- ---------------------------------------------------------------------
select public.update_shopping_trip(gen_random_uuid(), pg_temp.s('trip1'), pg_temp.tv(pg_temp.s('trip1')), '2026-12-13', 'Súper Norte', 'Con cupón');
do $$
begin
  perform pg_temp.expect('VIS-08a las compras cambian de fecha', (select count(*) from public.pantry_movements m
    join public.shopping_trip_items x on x.movement_id = m.id where x.trip_id = pg_temp.s('trip1') and m.occurred_on = '2026-12-13'), 3);
  perform pg_temp.expect_text('VIS-08a el gasto conserva su fecha', (select t.operation_date::text from public.transactions t where t.id = pg_temp.s('tx620')), '2026-12-14');
end $$;
select pg_temp.expect_fail('VIS-08b versión vieja', 'conflict',
  format('select public.update_shopping_trip(gen_random_uuid(), %L, 1, ''2026-12-13'')', pg_temp.s('trip1')));
select public.add_shopping_trip_items(gen_random_uuid(), pg_temp.s('trip2'), jsonb_build_array(jsonb_build_object('new_item',
  jsonb_build_object('name', 'Jabón', 'category_id', pg_temp.pcat('Limpieza'), 'unit', 'piece'), 'quantity', 2, 'price', 35)));
do $$
declare d jsonb := public.shopping_trip_detail(pg_temp.s('trip2'));
begin
  perform pg_temp.expect('VIS-08c producto agregado', jsonb_array_length(d -> 'lines'), 2);
  perform pg_temp.expect('VIS-08c diferencia con un precio', (d ->> 'difference')::numeric, 265);
  perform pg_temp.expect('VIS-08c uno sin precio', (d ->> 'unpriced_lines')::numeric, 1);
end $$;
select set_config('t.line_arroz2', (select x.id::text from public.shopping_trip_items x where x.trip_id = pg_temp.s('trip2') and x.item_id = pg_temp.s('arroz')), true);
select public.remove_shopping_trip_item(gen_random_uuid(), pg_temp.s('line_arroz2'));
do $$
begin
  perform pg_temp.expect('VIS-08d quitar el producto quita su compra', pg_temp.stock(pg_temp.s('arroz')), 3);
end $$;
select public.set_pantry_quantity(gen_random_uuid(), pg_temp.s('huevo'), 10);
select pg_temp.expect_fail('VIS-08e no quedar en negativo', 'stock_would_be_negative',
  format('select public.remove_shopping_trip_item(gen_random_uuid(), %L)',
         (select x.id from public.shopping_trip_items x where x.trip_id = pg_temp.s('trip1') and x.item_id = pg_temp.s('huevo'))));

-- ---------------------------------------------------------------------
-- Permisos: la otra persona ve, no cambia; otro espacio no ve
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$
declare v jsonb := public.shopping_trips(pg_temp.s('h1'), pg_temp.s('oa'));
begin
  perform pg_temp.expect('VIS-09 B ve las visitas de A', jsonb_array_length(v -> 'trips'), 2);
  perform pg_temp.expect_text('VIS-09 sin poder cambiarlas', v ->> 'can_manage', 'false');
  perform pg_temp.expect_text('VIS-09 la más reciente primero', v -> 'trips' -> 0 ->> 'id', pg_temp.s('trip2')::text);
end $$;
select pg_temp.expect_fail('VIS-09a B registra una visita de A', 'forbidden',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 1))));
select pg_temp.expect_fail('VIS-09b B enlaza su gasto a la visita de A', 'forbidden',
  format('select public.link_shopping_trip_expense(gen_random_uuid(), %L, %L)', pg_temp.s('trip2'), pg_temp.s('txb')));
select pg_temp.expect_fail('VIS-09c B quita un enlace de A', 'forbidden',
  format('select public.unlink_shopping_trip_expense(gen_random_uuid(), %L, %L)', pg_temp.s('trip2'), pg_temp.s('tx300')));
select pg_temp.expect_fail('VIS-09d B edita la visita de A', 'forbidden',
  format('select public.update_shopping_trip(gen_random_uuid(), %L, %s, ''2026-12-13'')', pg_temp.s('trip1'), pg_temp.tv(pg_temp.s('trip1'))));
reset role;

select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-130 visitas de otro espacio', 'not_found',
  format('select public.shopping_trips(%L, %L)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-131 detalle de otro espacio', 'not_found',
  format('select public.shopping_trip_detail(%L)', pg_temp.s('trip1')));
select pg_temp.expect_fail('SEC-132 gastos para enlazar de otro espacio', 'not_found',
  format('select public.linkable_trip_expenses(%L)', pg_temp.s('trip1')));
select pg_temp.expect_fail('SEC-133 enlazar en otro espacio', 'not_found',
  format('select public.link_shopping_trip_expense(gen_random_uuid(), %L, %L)', pg_temp.s('trip1'), pg_temp.s('tx300')));
select pg_temp.expect_fail('SEC-134 registrar en otro espacio', 'not_found',
  format('select public.create_shopping_trip(gen_random_uuid(), %L, %L, ''2026-12-14'', null, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 1))));
select pg_temp.expect_fail('SEC-135 escribir directo', '42501',
  format('insert into public.shopping_trip_transactions (household_id, trip_id, transaction_id, linked_by) values (%L, %L, %L, %L)',
         pg_temp.s('h1'), pg_temp.s('trip1'), pg_temp.s('txb'), pg_temp.s('hma')));
select pg_temp.expect('SEC-136 RLS: no ve visitas ajenas', (select count(*) from public.shopping_trips), 0);
reset role;

-- ---------------------------------------------------------------------
-- Exportación, auditoría e invariantes (como postgres)
-- ---------------------------------------------------------------------
do $$
declare
  va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
begin
  perform pg_temp.expect('EXIT-32 visitas de A', jsonb_array_length(va -> 'pantry' -> 'shopping_trips'), 2);
  perform pg_temp.expect('EXIT-32 productos de la visita', jsonb_array_length(va -> 'pantry' -> 'shopping_trips' -> 0 -> 'lines'), 3);
  perform pg_temp.expect('EXIT-32 sigue la lista', (case when va -> 'pantry' ? 'shopping_list' then 1 else 0 end), 1);
  perform pg_temp.expect('VIS auditado: enlaces', (select count(*) from public.audit_logs l
    where l.table_name = 'shopping_trip_transactions' and l.household_id = pg_temp.s('h1')), 7);
  perform pg_temp.check_all('final');
  raise notice 'OK EXIT-32, auditoría e INV-6';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
