-- =====================================================================
-- FINANCIA · Pruebas de la entrega 6C (consumo, desperdicio e historial)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2. DA débito de A.
--   Visitas de A: 20 nov arroz 2 kg sin precio (gasto 500); 1 dic leche
--   6 l a 150 (gasto 300); 10 dic leche 4 l a 112 y pan 10 piezas a 50
--   (gastos 200 y 100; y uno de 80 que luego se anula). Un gasto de 999
--   sin visita no cuenta en el súper.
-- Cifras escritas antes:
--   Último precio: leche 28.0000 por litro, pan 5.0000 por pieza.
--   Consumo de leche: 2 + 3 + "se acabó" 5 = 10 l en 3 veces, valor 280.00.
--   Desperdicio: pan 3 (caducó) = 15.00; arroz 0.5 sin precio = sin valor;
--   pan 1 anulado = no cuenta. Total desperdiciado 15.00.
--   Frecuentes (90 días): leche 2 veces (10 l), pan 1 (10), arroz 1 (2 kg).
--   Súper por mes: nov 500 (1 gasto), dic 600 (3 gastos).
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

create function pg_temp.wv(p_id uuid) returns integer language sql stable as $$
  select w.version from public.waste_records w where w.id = p_id;
$$;

-- ---------------------------------------------------------------------
-- Catálogo de seguridad (como postgres)
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  if not (select c.relrowsecurity from pg_class c where c.oid = 'public.waste_records'::regclass) then
    raise exception 'FALLA SEC-01: waste_records sin RLS';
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
  if has_function_privilege('authenticated', 'private.last_unit_price(uuid, date)', 'execute') then
    raise exception 'FALLA SEC-03f: auxiliar expuesto';
  end if;
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname in ('consume_pantry_item', 'record_waste', 'void_waste_record', 'pantry_insights', 'pantry_item_detail')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;
  if has_table_privilege('authenticated', 'public.waste_records', 'insert') or has_table_privilege('authenticated', 'public.waste_records', 'update')
     or has_table_privilege('authenticated', 'public.waste_records', 'delete') then
    raise exception 'FALLA SEC-04: escritura directa en waste_records';
  end if;
  if (select count(*) from pg_trigger g where g.tgrelid = 'public.waste_records'::regclass and g.tgname in ('audit', 'broadcast')) <> 2 then
    raise exception 'FALLA SEC-05: faltan triggers en waste_records';
  end if;
  raise notice 'OK SEC-01..05 (6C)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio, cuenta, despensa y visitas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba6c.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba6c.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba6c.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 6C') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('z', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba6c.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 6C') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 10000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.leche', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Leche', pg_temp.pcat('Lácteos'), 'l') -> 'result' ->> 'id', true);
select set_config('t.pan', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Pan', pg_temp.pcat('Otros'), 'piece') -> 'result' ->> 'id', true);
select set_config('t.arroz', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Arroz', pg_temp.pcat('Abarrotes'), 'kg') -> 'result' ->> 'id', true);

select public.create_shopping_trip(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), '2026-11-20', null, null,
  jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('arroz'), 'quantity', 2)),
  jsonb_build_array(jsonb_build_object('account_id', pg_temp.s('da'), 'amount', 500, 'category_id', pg_temp.cat('Súper y despensa'))));
select public.create_shopping_trip(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), '2026-12-01', null, null,
  jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('leche'), 'quantity', 6, 'price', 150)),
  jsonb_build_array(jsonb_build_object('account_id', pg_temp.s('da'), 'amount', 300, 'category_id', pg_temp.cat('Súper y despensa'))));
select set_config('t.t2', public.create_shopping_trip(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), '2026-12-10', null, null,
  jsonb_build_array(jsonb_build_object('item_id', pg_temp.s('leche'), 'quantity', 4, 'price', 112),
                    jsonb_build_object('item_id', pg_temp.s('pan'), 'quantity', 10, 'price', 50)),
  jsonb_build_array(jsonb_build_object('account_id', pg_temp.s('da'), 'amount', 200, 'category_id', pg_temp.cat('Súper y despensa')),
                    jsonb_build_object('account_id', pg_temp.s('da'), 'amount', 100, 'category_id', pg_temp.cat('Súper y despensa')),
                    jsonb_build_object('account_id', pg_temp.s('da'), 'amount', 80, 'category_id', pg_temp.cat('Súper y despensa')))) -> 'result' ->> 'id', true);
select set_config('t.tx80', (select l.transaction_id::text from public.shopping_trip_transactions l join public.transactions t on t.id = l.transaction_id
                             where l.trip_id = pg_temp.s('t2') and t.amount = 80), true);
select public.void_transaction(gen_random_uuid(), pg_temp.s('tx80'), pg_temp.ver(pg_temp.s('tx80')), 'No era del súper');
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-12', 999, pg_temp.s('da'),
  null, pg_temp.cat('Súper y despensa'), 'Sin visita');
reset role;
select set_config('t.led', pg_temp.ledger(), true);

-- ---------------------------------------------------------------------
-- CON-01 Consumo ("Usé…") y CON-02 "Se acabó"
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb;
begin
  perform pg_temp.expect('CON-00 leche al inicio', pg_temp.stock(pg_temp.s('leche')), 10);
  v := public.consume_pantry_item(gen_random_uuid(), pg_temp.s('leche'), 2);
  perform pg_temp.expect('CON-01 usé 2', (v -> 'result' ->> 'stock')::numeric, 8);
  perform public.consume_pantry_item(gen_random_uuid(), pg_temp.s('leche'), 3);
  v := public.consume_pantry_item(gen_random_uuid(), pg_temp.s('leche'), null, true);
  perform pg_temp.expect('CON-02 se acabó: consumió lo que había', (v -> 'result' ->> 'consumed')::numeric, 5);
  perform pg_temp.expect('CON-02 queda en cero', pg_temp.stock(pg_temp.s('leche')), 0);
  v := public.consume_pantry_item(gen_random_uuid(), pg_temp.s('leche'), null, true);
  perform pg_temp.expect('CON-02 ya no había: sin movimiento', (v -> 'result' ->> 'consumed')::numeric, 0);
  perform pg_temp.expect('CON-02 tres consumos de leche', (select count(*) from public.pantry_movements m
    where m.item_id = pg_temp.s('leche') and m.kind = 'consumption'), 3);
  perform pg_temp.expect_text('CON-02 nota', (select m.note from public.pantry_movements m
    where m.item_id = pg_temp.s('leche') and m.kind = 'consumption' and m.quantity = -5), 'Se acabó');
  perform public.consume_pantry_item(gen_random_uuid(), pg_temp.s('pan'), 1);
  raise notice 'OK CON-01 y CON-02';
end $$;
select pg_temp.expect_fail('CON-01a usar más de lo que hay', 'stock_would_be_negative',
  format('select public.consume_pantry_item(gen_random_uuid(), %L, 3)', pg_temp.s('arroz')));
select pg_temp.expect_fail('CON-01b cantidad cero', 'invalid_input',
  format('select public.consume_pantry_item(gen_random_uuid(), %L, 0)', pg_temp.s('arroz')));
select pg_temp.expect_fail('CON-01c cuatro decimales', 'invalid_input',
  format('select public.consume_pantry_item(gen_random_uuid(), %L, 0.0001)', pg_temp.s('arroz')));

-- ---------------------------------------------------------------------
-- CON-03 Desperdicio solo con confirmación y su valor estimado
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('CON-03a sin confirmar no se registra', 'invalid_input',
  format('select public.record_waste(gen_random_uuid(), %L, 3, ''expired'')', pg_temp.s('pan')));
select pg_temp.expect_fail('CON-03b motivo inválido', 'invalid_input',
  format('select public.record_waste(gen_random_uuid(), %L, 3, ''lost'', null, true)', pg_temp.s('pan')));
select pg_temp.expect_fail('CON-03c más de lo que hay', 'stock_would_be_negative',
  format('select public.record_waste(gen_random_uuid(), %L, 30, ''expired'', null, true)', pg_temp.s('pan')));
select set_config('t.rqw', gen_random_uuid()::text, true);
do $$
declare v jsonb; v2 jsonb; d jsonb;
begin
  perform pg_temp.expect('CON-03 nada sin confirmar', (select count(*) from public.waste_records), 0);
  v := public.record_waste(pg_temp.s('rqw'), pg_temp.s('pan'), 3, 'expired', null, true);
  perform set_config('t.w1', v -> 'result' ->> 'id', true);
  perform pg_temp.expect('CON-03 valor estimado 3 × 5.00', (v -> 'result' ->> 'estimated_value')::numeric, 15);
  perform pg_temp.expect('CON-03 existencia del pan', pg_temp.stock(pg_temp.s('pan')), 6);
  v2 := public.record_waste(pg_temp.s('rqw'), pg_temp.s('pan'), 3, 'expired', null, true);
  perform pg_temp.expect_text('IDEM-6c reintento', v2 ->> 'status', 'replayed');
  perform pg_temp.expect('IDEM-6c un solo registro', (select count(*) from public.waste_records), 1);
  v := public.record_waste(gen_random_uuid(), pg_temp.s('arroz'), 0.5, 'spoiled', 'Con gorgojo', true);
  perform pg_temp.expect('CON-03 sin precio no hay valor', (v -> 'result' ->> 'estimated_value')::numeric, null);
  v := public.record_waste(gen_random_uuid(), pg_temp.s('pan'), 1, 'other', 'Se cayó', true);
  perform set_config('t.w3', v -> 'result' ->> 'id', true);
  perform pg_temp.expect('CON-03 otro desperdicio', pg_temp.stock(pg_temp.s('pan')), 5);
  v := public.void_waste_record(gen_random_uuid(), pg_temp.s('w3'), pg_temp.wv(pg_temp.s('w3')));
  perform pg_temp.expect('CON-04 anular devuelve la existencia', pg_temp.stock(pg_temp.s('pan')), 6);
  perform pg_temp.expect('CON-04 el registro queda anulado', (select count(*) from public.waste_records w
    where w.id = pg_temp.s('w3') and w.voided_at is not null and w.movement_id is null), 1);
  d := public.pantry_item_detail(pg_temp.s('pan'));
  perform pg_temp.expect('CON-04 el detalle muestra los dos registros', jsonb_array_length(d -> 'waste'), 2);
  perform pg_temp.expect('CON-04 último precio del pan', (d ->> 'last_unit_price')::numeric, 5);
  perform pg_temp.expect_text('CON-03 nota del movimiento', (select m.note from public.pantry_movements m
    where m.item_id = pg_temp.s('arroz') and m.kind = 'waste'), 'Se echó a perder · Con gorgojo');
  raise notice 'OK CON-03, CON-04 e IDEM-6c';
end $$;
select pg_temp.expect_fail('CON-04a anular dos veces', 'invalid_input',
  format('select public.void_waste_record(gen_random_uuid(), %L, %s)', pg_temp.s('w3'), pg_temp.wv(pg_temp.s('w3'))));
select pg_temp.expect_fail('CON-04b versión vieja', 'conflict',
  format('select public.void_waste_record(gen_random_uuid(), %L, 9)', pg_temp.s('w1')));

-- ---------------------------------------------------------------------
-- CON-05 Historial e indicadores (cifras escritas antes)
-- ---------------------------------------------------------------------
do $$
declare
  v jsonb := public.pantry_insights(pg_temp.s('h1'), pg_temp.s('oa'));
  d jsonb := public.pantry_item_detail(pg_temp.s('leche'));
  dec jsonb;
  nov jsonb;
begin
  perform pg_temp.expect_text('CON-05 periodo de 90 días', (v ->> 'from') || '..' || (v ->> 'to'), '2026-09-18..2026-12-16');
  perform pg_temp.expect_text('CON-05 frecuentes en orden',
    (select string_agg(e ->> 'name', ',' order by n) from jsonb_array_elements(v -> 'frequent') with ordinality x(e, n)), 'Leche,Pan,Arroz');
  perform pg_temp.expect('CON-05 leche comprada 2 veces', (v -> 'frequent' -> 0 ->> 'times')::numeric, 2);
  perform pg_temp.expect('CON-05 leche 10 l', (v -> 'frequent' -> 0 ->> 'quantity')::numeric, 10);
  perform pg_temp.expect_text('CON-05 más consumido', v -> 'consumed' -> 0 ->> 'name', 'Leche');
  perform pg_temp.expect('CON-05 leche consumida 3 veces', (v -> 'consumed' -> 0 ->> 'times')::numeric, 3);
  perform pg_temp.expect('CON-05 leche consumida 10 l', (v -> 'consumed' -> 0 ->> 'quantity')::numeric, 10);
  perform pg_temp.expect('CON-05 valor del consumo de leche', (v -> 'consumed' -> 0 ->> 'estimated_value')::numeric, 280);
  perform pg_temp.expect('CON-05 valor del consumo de pan', (v -> 'consumed' -> 1 ->> 'estimated_value')::numeric, 5);
  perform pg_temp.expect_text('CON-05 más desperdiciado', v -> 'wasted' -> 0 ->> 'name', 'Pan');
  perform pg_temp.expect('CON-05 pan desperdiciado 3 (sin el anulado)', (v -> 'wasted' -> 0 ->> 'quantity')::numeric, 3);
  perform pg_temp.expect('CON-05 valor desperdiciado', (v ->> 'wasted_total')::numeric, 15);
  perform pg_temp.expect('CON-05 desperdicio sin precio', (v ->> 'unpriced_waste')::numeric, 1);
  perform pg_temp.expect('CON-05 doce meses', jsonb_array_length(v -> 'monthly'), 12);
  select e into dec from jsonb_array_elements(v -> 'monthly') e where e ->> 'month' = '2026-12-01';
  select e into nov from jsonb_array_elements(v -> 'monthly') e where e ->> 'month' = '2026-11-01';
  perform pg_temp.expect('CON-06 súper de diciembre (sin anulado ni gasto sin visita)', (dec ->> 'total')::numeric, 600);
  perform pg_temp.expect('CON-06 tres gastos en diciembre', (dec ->> 'expenses')::numeric, 3);
  perform pg_temp.expect('CON-06 súper de noviembre', (nov ->> 'total')::numeric, 500);
  perform pg_temp.expect('CON-06 súper por mes = suma de gastos enlazados vigentes',
    (select sum((e ->> 'total')::numeric) from jsonb_array_elements(v -> 'monthly') e),
    (select sum(t.amount) from public.transactions t where t.status = 'posted'
       and t.id in (select l.transaction_id from public.shopping_trip_transactions l)));
  perform pg_temp.expect('CON-05 precios de la leche', jsonb_array_length(d -> 'prices'), 2);
  perform pg_temp.expect('CON-05 precio por litro más reciente', (d -> 'prices' -> 0 ->> 'unit_price')::numeric, 28);
  perform pg_temp.expect('CON-05 precio por litro anterior', (d -> 'prices' -> 1 ->> 'unit_price')::numeric, 25);
  v := public.pantry_insights(pg_temp.s('h1'), pg_temp.s('oa'), '2026-12-01', '2026-12-16');
  perform pg_temp.expect('CON-05 periodo de diciembre: sin el arroz de noviembre', jsonb_array_length(v -> 'frequent'), 2);
  raise notice 'OK CON-05 y CON-06';
end $$;
select pg_temp.expect_fail('CON-05a periodo al revés', 'invalid_input',
  format('select public.pantry_insights(%L, %L, ''2026-12-16'', ''2026-12-01'')', pg_temp.s('h1'), pg_temp.s('oa')));
reset role;
do $$
begin
  perform pg_temp.expect_text('CON consumo y desperdicio no tocan el dinero', pg_temp.ledger(), current_setting('t.led'));
  perform pg_temp.check_all('CON');
end $$;

-- ---------------------------------------------------------------------
-- Permisos: la otra persona ve, no cambia; otro espacio no ve
-- ---------------------------------------------------------------------
select pg_temp.as_user('b');
set local role authenticated;
do $$
begin
  perform pg_temp.expect('CON-07 B ve el historial de A',
    jsonb_array_length(public.pantry_insights(pg_temp.s('h1'), pg_temp.s('oa')) -> 'frequent'), 3);
end $$;
select pg_temp.expect_fail('CON-07a B consume de A', 'forbidden',
  format('select public.consume_pantry_item(gen_random_uuid(), %L, 1)', pg_temp.s('pan')));
select pg_temp.expect_fail('CON-07b B registra desperdicio de A', 'forbidden',
  format('select public.record_waste(gen_random_uuid(), %L, 1, ''expired'', null, true)', pg_temp.s('pan')));
select pg_temp.expect_fail('CON-07c B anula un desperdicio de A', 'forbidden',
  format('select public.void_waste_record(gen_random_uuid(), %L, %s)', pg_temp.s('w1'), pg_temp.wv(pg_temp.s('w1'))));
reset role;

select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-140 historial de otro espacio', 'not_found',
  format('select public.pantry_insights(%L, %L)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-141 consumir en otro espacio', 'not_found',
  format('select public.consume_pantry_item(gen_random_uuid(), %L, 1)', pg_temp.s('pan')));
select pg_temp.expect_fail('SEC-142 desperdicio en otro espacio', 'not_found',
  format('select public.record_waste(gen_random_uuid(), %L, 1, ''expired'', null, true)', pg_temp.s('pan')));
select pg_temp.expect_fail('SEC-143 anular en otro espacio', 'not_found',
  format('select public.void_waste_record(gen_random_uuid(), %L, 1)', pg_temp.s('w1')));
select pg_temp.expect_fail('SEC-144 escribir directo', '42501',
  format('insert into public.waste_records (household_id, owner_id, item_id, quantity, reason, occurred_on, created_by) values (%L, %L, %L, 1, ''other'', ''2026-12-16'', %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('pan'), pg_temp.s('hma')));
select pg_temp.expect('SEC-145 RLS: no ve desperdicio ajeno', (select count(*) from public.waste_records), 0);
reset role;

-- ---------------------------------------------------------------------
-- Exportación, auditoría e invariantes (como postgres)
-- ---------------------------------------------------------------------
do $$
declare
  va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
begin
  perform pg_temp.expect('EXIT-33 desperdicio de A (con el anulado)', jsonb_array_length(va -> 'pantry' -> 'waste_records'), 3);
  perform pg_temp.expect('EXIT-33 sigue lo anterior', (case when va -> 'pantry' ? 'shopping_trips' and va -> 'pantry' ? 'items'
    and va -> 'pantry' ? 'shopping_list' then 1 else 0 end), 1);
  perform pg_temp.expect('CON auditado: desperdicio', (select count(*) from public.audit_logs l
    where l.table_name = 'waste_records' and l.household_id = pg_temp.s('h1')), 4);
  perform pg_temp.check_all('final');
  raise notice 'OK EXIT-33, auditoría e INV-6';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
