-- =====================================================================
-- FINANCIA · Pruebas de la entrega 6A (inventario y lista de compras)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2. DA (débito de A)
-- 10,000 solo para comprobar que la despensa no toca el dinero.
--   Despensa de A: Arroz (kg, mínimo 1, inicial 2.5), Huevo (pieza, mínimo
--   12, inicial 6), Jabón (pieza, sin mínimo ni existencia).
--   "Tengo 1.25" de arroz → ajuste −1.250. Huevo queda debajo del mínimo:
--   sugerencia de 6 piezas.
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

create function pg_temp.iv(p_item uuid) returns integer language sql stable as $$
  select i.version from public.pantry_items i where i.id = p_item;
$$;

create function pg_temp.stock(p_item uuid) returns numeric language sql stable as $$
  select coalesce(sum(m.quantity), 0) from public.pantry_movements m where m.item_id = p_item;
$$;

create function pg_temp.ledger() returns text language sql stable as $$
  select concat_ws('/', (select count(*) from public.transactions), (select count(*) from public.transaction_entries),
                   (select count(*) from public.allocations), (select coalesce(sum(b.balance), 0) from public.account_balances b));
$$;

-- Elemento de la lista o de las sugerencias de un producto.
create function pg_temp.entry(p jsonb, p_key text, p_item uuid) returns jsonb language sql immutable as $$
  select e from jsonb_array_elements(p -> p_key) e where e ->> 'item_id' = p_item::text;
$$;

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
    and p.proname in ('seed_pantry_categories', 'seed_pantry_categories_trigger', 'pantry_stock', 'valid_quantity',
                      'require_own_pantry', 'lock_pantry_item', 'open_shopping_list', 'pantry_item_json',
                      'check_pantry_invariants', 'pantry_export', 'build_personal_export', 'build_personal_export_5c',
                      'validate_pantry_item')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('create_pantry_category', 'update_pantry_category', 'create_pantry_item', 'update_pantry_item',
                      'set_pantry_quantity', 'pantry_overview', 'pantry_item_detail', 'add_to_shopping_list',
                      'update_shopping_list_item', 'remove_shopping_list_item', 'shopping_list', 'purchase_scenarios')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  foreach t in array array['pantry_categories', 'pantry_items', 'pantry_movements', 'shopping_lists', 'shopping_list_items'] loop
    if has_table_privilege('authenticated', 'public.' || t, 'insert') or has_table_privilege('authenticated', 'public.' || t, 'update')
       or has_table_privilege('authenticated', 'public.' || t, 'delete') then
      raise exception 'FALLA SEC-04: escritura directa en %', t;
    end if;
    if (select count(*) from pg_trigger g where g.tgrelid = ('public.' || t)::regclass and g.tgname in ('audit', 'broadcast')) <> 2 then
      raise exception 'FALLA SEC-05: faltan triggers en %', t;
    end if;
  end loop;
  raise notice 'OK SEC-01..05 (6A)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuenta
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba6a.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba6a.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba6a.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 6A') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('q', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba6a.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 6A') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.oc', (select o.id::text from public.economic_owners o
                           where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true),
       set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.x2cat', (select c.id::text from public.pantry_categories c
                              where c.household_id = pg_temp.s('h2') and c.name = 'Otros'), true);

select pg_temp.as_user('a');
set local role authenticated;
select public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 10000, '2026-10-01');
reset role;
select set_config('t.led', pg_temp.ledger(), true);

-- ---------------------------------------------------------------------
-- DES-01 Categorías de productos
-- ---------------------------------------------------------------------
do $$
begin
  perform pg_temp.expect('DES-01 diez categorías iniciales', (select count(*) from public.pantry_categories c where c.household_id = pg_temp.s('h1')), 10);
  perform pg_temp.expect('DES-01 también en un espacio nuevo', (select count(*) from public.pantry_categories c where c.household_id = pg_temp.s('h2')), 10);
  raise notice 'OK DES-01 iniciales';
end $$;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.pan', public.create_pantry_category(gen_random_uuid(), pg_temp.s('h1'), 'Panadería') -> 'result' ->> 'id', true);
select pg_temp.expect_fail('DES-01a nombre repetido', 'duplicate_name',
  format('select public.create_pantry_category(gen_random_uuid(), %L, '' panadería '')', pg_temp.s('h1')));
select pg_temp.expect_fail('DES-01b sin nombre', 'invalid_input',
  format('select public.create_pantry_category(gen_random_uuid(), %L, '''')', pg_temp.s('h1')));

-- ---------------------------------------------------------------------
-- DES-02 Productos: alta y validaciones
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('DES-02a unidad inválida', 'invalid_input',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''X'', %L, ''litros'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.pcat('Abarrotes')));
select pg_temp.expect_fail('DES-02b mínimo negativo', 'invalid_input',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''X'', %L, ''kg'', -1)', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.pcat('Abarrotes')));
select pg_temp.expect_fail('DES-02c cantidad con más de 3 decimales', 'invalid_input',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''X'', %L, ''kg'', null, 0.0001)', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.pcat('Abarrotes')));
select pg_temp.expect_fail('DES-02d en la despensa de la otra persona (D51)', 'forbidden',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''X'', %L, ''kg'')', pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.pcat('Abarrotes')));
select pg_temp.expect_fail('DES-02e en el ahorro común (D51)', 'forbidden',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''X'', %L, ''kg'')', pg_temp.s('h1'), pg_temp.s('oc'), pg_temp.pcat('Abarrotes')));
select pg_temp.expect_fail('DES-02f categoría de otro espacio', 'invalid_input',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''X'', %L, ''kg'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('x2cat')));

select set_config('t.rqa', gen_random_uuid()::text, true);
select set_config('t.arroz', public.create_pantry_item(pg_temp.s('rqa'), pg_temp.s('h1'), pg_temp.s('oa'), 'Arroz', pg_temp.pcat('Abarrotes'), 'kg', 1, 2.5) -> 'result' ->> 'id', true);
select pg_temp.expect_text('IDEM-6a reintento', public.create_pantry_item(pg_temp.s('rqa'), pg_temp.s('h1'), pg_temp.s('oa'), 'Arroz',
  pg_temp.pcat('Abarrotes'), 'kg', 1, 2.5) -> 'result' ->> 'id', pg_temp.s('arroz')::text);
select set_config('t.huevo', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Huevo', pg_temp.pcat('Lácteos'), 'piece', 12, 6) -> 'result' ->> 'id', true);
select set_config('t.jabon', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Jabón', pg_temp.pcat('Limpieza'), 'piece') -> 'result' ->> 'id', true);
select pg_temp.expect_fail('DES-02g producto repetido', 'duplicate_name',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''arroz '', %L, ''kg'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.pcat('Abarrotes')));
reset role;
do $$
begin
  perform pg_temp.expect('DES-02 sin duplicado', (select count(*) from public.pantry_items i where i.name = 'Arroz'), 1);
  perform pg_temp.expect('DES-02 existencia inicial', pg_temp.stock(pg_temp.s('arroz')), 2.5);
  perform pg_temp.expect('DES-02 inicial como ajuste', (select count(*) from public.pantry_movements m
    where m.item_id = pg_temp.s('arroz') and m.kind = 'adjustment' and m.note = 'Existencia inicial'), 1);
  perform pg_temp.expect('DES-02 sin existencia, sin movimientos', (select count(*) from public.pantry_movements m where m.item_id = pg_temp.s('jabon')), 0);
  raise notice 'OK DES-02';
end $$;

-- ---------------------------------------------------------------------
-- DES-03 Existencia = suma de movimientos; "Tengo X"
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_text('DES-03 ajuste', public.set_pantry_quantity(gen_random_uuid(), pg_temp.s('arroz'), 1.25) -> 'result' ->> 'adjusted', '-1.250');
select public.set_pantry_quantity(gen_random_uuid(), pg_temp.s('arroz'), 1.25);
select pg_temp.expect_fail('DES-03a negativo', 'invalid_input',
  format('select public.set_pantry_quantity(gen_random_uuid(), %L, -1)', pg_temp.s('arroz')));
select public.set_pantry_quantity(gen_random_uuid(), pg_temp.s('jabon'), 0);
do $$
declare d jsonb := public.pantry_item_detail(pg_temp.s('arroz'));
begin
  perform pg_temp.expect('DES-03 existencia', (d ->> 'stock')::numeric, 1.25);
  perform pg_temp.expect('DES-03 la misma cantidad no agrega movimiento', jsonb_array_length(d -> 'movements'), 2);
  perform pg_temp.expect('DES-03 saldo del último movimiento', (d -> 'movements' -> 0 ->> 'balance')::numeric, 1.25);
  perform pg_temp.expect_text('DES-03 nota del ajuste', d -> 'movements' -> 0 ->> 'note', 'Ajuste de existencia');
  perform pg_temp.expect('DES-03 en cero sin movimiento', (select count(*) from public.pantry_movements m where m.item_id = pg_temp.s('jabon')), 0);
  raise notice 'OK DES-03';
end $$;

-- ---------------------------------------------------------------------
-- DES-04 "Hace falta"
-- ---------------------------------------------------------------------
do $$
declare o jsonb := public.pantry_overview(pg_temp.s('h1'), pg_temp.s('oa'));
begin
  perform pg_temp.expect('DES-04 productos', jsonb_array_length(o -> 'items'), 3);
  perform pg_temp.expect('DES-04 debajo del mínimo', (o ->> 'below_min_count')::numeric, 1);
  perform pg_temp.expect_text('DES-04 huevo hace falta', (select i ->> 'below_min' from jsonb_array_elements(o -> 'items') i
    where i ->> 'id' = pg_temp.s('huevo')::text), 'true');
  perform pg_temp.expect_text('DES-04 arroz no (1.25 ≥ 1)', (select i ->> 'below_min' from jsonb_array_elements(o -> 'items') i
    where i ->> 'id' = pg_temp.s('arroz')::text), 'false');
  perform pg_temp.expect_text('DES-04 jabón sin mínimo', (select i ->> 'below_min' from jsonb_array_elements(o -> 'items') i
    where i ->> 'id' = pg_temp.s('jabon')::text), 'false');
  perform pg_temp.expect_text('DES-04 lo maneja A', o ->> 'can_manage', 'true');
  perform pg_temp.expect('DES-04 once categorías', jsonb_array_length(o -> 'categories'), 11);
  raise notice 'OK DES-04';
end $$;

-- ---------------------------------------------------------------------
-- DES-05 Lista de compras
-- ---------------------------------------------------------------------
do $$
declare l jsonb := public.shopping_list(pg_temp.s('h1'), pg_temp.s('oa'));
begin
  perform pg_temp.expect('DES-05 sin lista todavía', jsonb_array_length(l -> 'entries'), 0);
  perform pg_temp.expect('DES-05 sugerencia del huevo', (pg_temp.entry(l, 'suggestions', pg_temp.s('huevo')) ->> 'missing')::numeric, 6);
  perform pg_temp.expect('DES-05 una sugerencia', jsonb_array_length(l -> 'suggestions'), 1);
  raise notice 'OK DES-05 sugerencias';
end $$;
select set_config('t.e1', public.add_to_shopping_list(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('huevo'), null, 12) -> 'result' ->> 'id', true);
select pg_temp.expect_text('DES-05 el mismo producto no se repite',
  public.add_to_shopping_list(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('huevo'), null, 24) -> 'result' ->> 'id', pg_temp.s('e1')::text);
select set_config('t.e2', public.add_to_shopping_list(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), null, 'Algo para la fiesta') -> 'result' ->> 'id', true);
select set_config('t.e3', public.add_to_shopping_list(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('jabon'), null, 2) -> 'result' ->> 'id', true);
select pg_temp.expect_fail('DES-05a producto y texto a la vez', 'invalid_input',
  format('select public.add_to_shopping_list(gen_random_uuid(), %L, %L, %L, ''x'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('arroz')));
select pg_temp.expect_fail('DES-05b sin producto ni texto', 'invalid_input',
  format('select public.add_to_shopping_list(gen_random_uuid(), %L, %L)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('DES-05c cantidad en cero', 'invalid_input',
  format('select public.add_to_shopping_list(gen_random_uuid(), %L, %L, %L, null, 0)', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('arroz')));
select public.update_shopping_list_item(gen_random_uuid(), pg_temp.s('e3'), 1, 2, true);
select pg_temp.expect_fail('DES-05d versión vieja', 'conflict',
  format('select public.update_shopping_list_item(gen_random_uuid(), %L, 1, 2, false)', pg_temp.s('e3')));
select set_config('t.rqr', gen_random_uuid()::text, true);
select public.remove_shopping_list_item(pg_temp.s('rqr'), pg_temp.s('e2'));
select pg_temp.expect_text('DES-05 quitar: reintento', public.remove_shopping_list_item(pg_temp.s('rqr'), pg_temp.s('e2')) ->> 'status', 'replayed');
do $$
declare l jsonb := public.shopping_list(pg_temp.s('h1'), pg_temp.s('oa'));
begin
  perform pg_temp.expect('DES-05 dos renglones', jsonb_array_length(l -> 'entries'), 2);
  perform pg_temp.expect('DES-05 cantidad actualizada', (pg_temp.entry(l, 'entries', pg_temp.s('huevo')) ->> 'quantity')::numeric, 24);
  perform pg_temp.expect_text('DES-05 jabón comprado', pg_temp.entry(l, 'entries', pg_temp.s('jabon')) ->> 'status', 'bought');
  perform pg_temp.expect('DES-05 en la lista ya no se sugiere', jsonb_array_length(l -> 'suggestions'), 0);
  perform pg_temp.expect('DES-05 una lista abierta', (select count(*) from public.shopping_lists x where x.owner_id = pg_temp.s('oa')), 1);
  raise notice 'OK DES-05';
end $$;

-- ---------------------------------------------------------------------
-- DES-06 Editar y archivar productos
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('DES-06a cambiar la unidad con movimientos', 'invalid_input',
  format('select public.update_pantry_item(gen_random_uuid(), %L, %s, ''Arroz'', %L, ''g'', 1)', pg_temp.s('arroz'), pg_temp.iv(pg_temp.s('arroz')), pg_temp.pcat('Abarrotes')));
select public.update_pantry_item(gen_random_uuid(), pg_temp.s('jabon'), pg_temp.iv(pg_temp.s('jabon')), 'Jabón de trastes', pg_temp.pcat('Limpieza'), 'l', 0.5);
select pg_temp.expect_fail('DES-06b versión vieja', 'conflict',
  format('select public.update_pantry_item(gen_random_uuid(), %L, 1, ''Jabón'', %L, ''l'')', pg_temp.s('jabon'), pg_temp.pcat('Limpieza')));
select public.update_pantry_item(gen_random_uuid(), pg_temp.s('huevo'), pg_temp.iv(pg_temp.s('huevo')), 'Huevo', pg_temp.pcat('Lácteos'), 'piece', 12, null, true);
select pg_temp.expect_fail('DES-06c ajustar un archivado', 'invalid_input',
  format('select public.set_pantry_quantity(gen_random_uuid(), %L, 3)', pg_temp.s('huevo')));
-- Un producto archivado deja libre su nombre.
select set_config('t.huevo2', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Huevo', pg_temp.pcat('Lácteos'), 'piece') -> 'result' ->> 'id', true);
do $$
declare l jsonb := public.shopping_list(pg_temp.s('h1'), pg_temp.s('oa'));
begin
  perform pg_temp.expect_text('DES-06 nombre nuevo', (select i.name from public.pantry_items i where i.id = pg_temp.s('jabon')), 'Jabón de trastes');
  perform pg_temp.expect_text('DES-06 unidad sin movimientos', (select i.unit from public.pantry_items i where i.id = pg_temp.s('jabon')), 'l');
  perform pg_temp.expect_text('DES-06 al archivar sale de la lista', pg_temp.entry(l, 'entries', pg_temp.s('huevo'))::text, null);
  perform pg_temp.expect('DES-06 el archivado conserva su existencia', (public.pantry_item_detail(pg_temp.s('huevo')) ->> 'stock')::numeric, 6);
  raise notice 'OK DES-06';
end $$;

-- ---------------------------------------------------------------------
-- DES-08 Archivar categorías
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('DES-08a categoría con productos', 'category_in_use',
  format('select public.update_pantry_category(gen_random_uuid(), %L, 1, ''Abarrotes'', true)', pg_temp.pcat('Abarrotes')));
select public.update_pantry_category(gen_random_uuid(), pg_temp.s('pan'), 1, 'Panadería', true);
select pg_temp.expect_fail('DES-08b producto en categoría archivada', 'invalid_input',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''Bolillo'', %L, ''piece'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('pan')));

-- ---------------------------------------------------------------------
-- DES-07 Permisos (D51) y aislamiento
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$
begin
  perform pg_temp.expect_text('DES-07 B ve la despensa de A', public.pantry_overview(pg_temp.s('h1'), pg_temp.s('oa')) ->> 'can_manage', 'false');
  perform pg_temp.expect('DES-07 B ve los productos', jsonb_array_length(public.pantry_overview(pg_temp.s('h1'), pg_temp.s('oa')) -> 'items'), 4);
  perform pg_temp.expect_text('DES-07 B ve la lista de A', public.shopping_list(pg_temp.s('h1'), pg_temp.s('oa')) ->> 'can_manage', 'false');
  raise notice 'OK DES-07 lectura';
end $$;
select pg_temp.expect_fail('DES-07a B ajusta un producto de A', 'forbidden',
  format('select public.set_pantry_quantity(gen_random_uuid(), %L, 5)', pg_temp.s('arroz')));
select pg_temp.expect_fail('DES-07b B edita un producto de A', 'forbidden',
  format('select public.update_pantry_item(gen_random_uuid(), %L, %s, ''Arroz'', %L, ''kg'')', pg_temp.s('arroz'), pg_temp.iv(pg_temp.s('arroz')), pg_temp.pcat('Abarrotes')));
select pg_temp.expect_fail('DES-07c B agrega a la lista de A', 'forbidden',
  format('select public.add_to_shopping_list(gen_random_uuid(), %L, %L, null, ''x'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('DES-07d B marca un renglón de A', 'forbidden',
  format('select public.update_shopping_list_item(gen_random_uuid(), %L, 2, 2, false)', pg_temp.s('e3')));
select pg_temp.expect_fail('DES-07e B quita un renglón de A', 'forbidden',
  format('select public.remove_shopping_list_item(gen_random_uuid(), %L)', pg_temp.s('e3')));
select set_config('t.b_item', public.create_pantry_item(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'Arroz', pg_temp.pcat('Abarrotes'), 'kg', null, 1) -> 'result' ->> 'id', true);
select pg_temp.expect_fail('DES-07f la lista de B no acepta productos de A', 'forbidden',
  format('select public.add_to_shopping_list(gen_random_uuid(), %L, %L, %L)', pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('arroz')));
select pg_temp.expect_fail('DES-07g la despensa del ahorro común no existe', 'not_found',
  format('select public.pantry_overview(%L, %L)', pg_temp.s('h1'), pg_temp.s('oc')));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-120 ver despensa de otro espacio', 'not_found',
  format('select public.pantry_overview(%L, %L)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-121 detalle de otro espacio', 'not_found',
  format('select public.pantry_item_detail(%L)', pg_temp.s('arroz')));
select pg_temp.expect_fail('SEC-122 ajustar en otro espacio', 'not_found',
  format('select public.set_pantry_quantity(gen_random_uuid(), %L, 1)', pg_temp.s('arroz')));
select pg_temp.expect_fail('SEC-123 lista de otro espacio', 'not_found',
  format('select public.shopping_list(%L, %L)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-124 categoría en otro espacio', 'not_found',
  format('select public.create_pantry_category(gen_random_uuid(), %L, ''X'')', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-125 titular de otro espacio en mi producto', 'not_found',
  format('select public.create_pantry_item(gen_random_uuid(), %L, %L, ''X'', %L, ''kg'')', pg_temp.s('h2'), pg_temp.s('oa'), pg_temp.s('x2cat')));
select pg_temp.expect_fail('SEC-126 escribir directo', '42501',
  format('insert into public.pantry_movements (household_id, item_id, kind, quantity, occurred_on, created_by) values (%L, %L, ''adjustment'', 1, ''2026-12-16'', %L)',
         pg_temp.s('h1'), pg_temp.s('arroz'), pg_temp.s('hma')));
reset role;

-- ---------------------------------------------------------------------
-- Exportación, libro intacto, auditoría e invariantes (como postgres)
-- ---------------------------------------------------------------------
do $$
declare
  v_bad text;
  va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
begin
  perform pg_temp.expect('EXIT-31 productos de A', jsonb_array_length(va -> 'pantry' -> 'items'), 4);
  perform pg_temp.expect('EXIT-31 lista de A (el huevo archivado salió)', jsonb_array_length(va -> 'pantry' -> 'shopping_list'), 1);
  perform pg_temp.expect('EXIT-31 sigue lo anterior', (case when va ? 'purchase_scenarios' and va ? 'savings_goals' then 1 else 0 end), 1);
  perform pg_temp.expect_text('DES la despensa no toca el dinero', pg_temp.ledger(), current_setting('t.led'));
  perform pg_temp.expect('DES auditado', (select count(*) from public.audit_logs l
    where l.table_name = 'pantry_movements' and l.household_id = pg_temp.s('h1')), 4);
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV libro: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_pantry_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-6: %', v_bad; end if;
  raise notice 'OK EXIT-31, libro e INV-6';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
