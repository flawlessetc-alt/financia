-- =====================================================================
-- FINANCIA · Pruebas de "cambiar el nombre de una persona de fuera"
-- (migración 20270102120000_renombrar_contacto.sql)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario: A administra una tanda con Juan y Pedro (de fuera); B es la
-- otra persona del espacio; X está en otro espacio.
-- Esperado: "Juan" pasa a "Juan Pérez" en la tanda y su cuenta de saldo
-- pasa a "Saldo con Juan Pérez"; no se mueve dinero; no se permite un
-- nombre vacío ni repetido; X no puede cambiarlo; reintento sin duplicar.
-- =====================================================================

begin;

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

create function pg_temp.money() returns text language sql stable as $$
  select concat_ws('/', (select count(*) from public.transactions), (select count(*) from public.transaction_entries),
                   (select coalesce(sum(abs(b.balance)), 0) from public.account_balances b));
$$;

-- Catálogo de seguridad
do $$
begin
  if has_function_privilege('anon', 'public.rename_counterparty(uuid, uuid, text)', 'execute') then
    raise exception 'FALLA CON-SEC anon puede cambiar nombres';
  end if;
  if not has_function_privilege('authenticated', 'public.rename_counterparty(uuid, uuid, text)', 'execute') then
    raise exception 'FALLA CON-SEC sin permiso para authenticated';
  end if;
  if has_table_privilege('authenticated', 'public.counterparties', 'update') then
    raise exception 'FALLA CON-SEC escritura directa en counterparties';
  end if;
  raise notice 'OK CON-SEC';
end $$;

-- Usuarios, espacio, cuenta y tanda
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'pruebacon.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'pruebacon.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'pruebacon.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa contactos') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('w', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'pruebacon.b@financia.test', current_setting('t.tok'));
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));
reset role;
select pg_temp.as_user('x');
set local role authenticated;
select public.create_household(gen_random_uuid(), 'Otra casa contactos');
reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
  where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 5000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select public.create_tanda(gen_random_uuid(), pg_temp.s('h1'), 'Tanda vecinos', 1000, 'monthly', '2026-12-01', pg_temp.s('da'),
  jsonb_build_array(jsonb_build_object('owner_id', pg_temp.s('oa')), jsonb_build_object('name', 'Juan'), jsonb_build_object('name', 'Pedro')));
reset role;

select set_config('t.tanda', (select t.id::text from public.tandas t where t.household_id = pg_temp.s('h1')), true);
select set_config('t.juan', (select c.id::text from public.counterparties c where c.household_id = pg_temp.s('h1') and c.name = 'Juan'), true);

-- Juan aporta 1,000 para que haya dinero en la tanda.
select pg_temp.as_user('a');
set local role authenticated;
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('tanda'),
  (select m.id from public.tanda_members m where m.counterparty_id = pg_temp.s('juan')), '2026-12-01', 1000);
reset role;
select set_config('t.money0', pg_temp.money(), true);

-- ---------------------------------------------------------------------
-- CON-01 Cambiar el nombre
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.rq', gen_random_uuid()::text, true);
select pg_temp.expect_text('CON-01 cambia el nombre',
  public.rename_counterparty(pg_temp.s('rq'), pg_temp.s('juan'), '  Juan Pérez ') -> 'result' ->> 'name', 'Juan Pérez');
select pg_temp.expect_text('CON-01 reintento', public.rename_counterparty(pg_temp.s('rq'), pg_temp.s('juan'), '  Juan Pérez ') ->> 'status', 'replayed');
select pg_temp.expect_text('CON-01 la tanda muestra el nombre nuevo',
  (select string_agg(m ->> 'name', ',' order by m ->> 'name') from jsonb_array_elements(public.tanda_detail(pg_temp.s('tanda')) -> 'members') m
   where m ->> 'counterparty_id' is not null), 'Juan Pérez,Pedro');
select pg_temp.expect('CON-01 su cuenta de saldo cambia de nombre', (select count(*) from public.accounts a
  where a.counterparty_id = pg_temp.s('juan') and a.name = 'Saldo con Juan Pérez'), 1);
select pg_temp.expect('CON-01 no queda el nombre anterior', (select count(*) from public.accounts a
  where a.household_id = pg_temp.s('h1') and a.name = 'Saldo con Juan'), 0);
reset role;

-- B, la otra persona del espacio, también puede corregirlo.
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_text('CON-02 B corrige el nombre',
  public.rename_counterparty(gen_random_uuid(), pg_temp.s('juan'), 'Juan Pérez López') -> 'result' ->> 'name', 'Juan Pérez López');
select pg_temp.expect_fail('CON-03 nombre vacío', 'invalid_input',
  format('select public.rename_counterparty(gen_random_uuid(), %L, ''   '')', pg_temp.s('juan')));
select pg_temp.expect_fail('CON-03 nombre repetido (sin importar mayúsculas)', 'duplicate_name',
  format('select public.rename_counterparty(gen_random_uuid(), %L, ''pedro'')', pg_temp.s('juan')));
select pg_temp.expect_fail('CON-03 nombre muy largo', 'invalid_input',
  format('select public.rename_counterparty(gen_random_uuid(), %L, %L)', pg_temp.s('juan'), repeat('j', 81)));
reset role;

-- ---------------------------------------------------------------------
-- CON-04 Aislamiento y sin escritura directa
-- ---------------------------------------------------------------------
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('CON-04 otro espacio no puede', 'not_found',
  format('select public.rename_counterparty(gen_random_uuid(), %L, ''Hack'')', pg_temp.s('juan')));
select pg_temp.expect_fail('CON-04 escribir directo', '42501',
  format('update public.counterparties set name = ''Hack'' where id = %L', pg_temp.s('juan')));
reset role;

-- ---------------------------------------------------------------------
-- CON-05 No mueve dinero; queda en la auditoría
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  perform pg_temp.expect_text('CON-05 no mueve dinero', pg_temp.money(), current_setting('t.money0'));
  perform pg_temp.expect_text('CON-05 nombre final', (select c.name from public.counterparties c where c.id = pg_temp.s('juan')), 'Juan Pérez López');
  perform pg_temp.expect('CON-05 auditado', (select count(*) from public.audit_logs l
    where l.table_name = 'counterparties' and l.record_id = pg_temp.s('juan') and lower(l.action) = 'update'), 2);
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA CON-05 INV libro: %', v_bad; end if;
  raise notice 'OK CON-05';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
