-- =====================================================================
-- FINANCIA · Pruebas de la entrega 7C, parte 1 (preguntas guiadas)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = lunes 21 dic 2026): A y B en H1; X en H2 (sin nada).
--   A: Débito A con 20,000 (1 oct); súper 850 el 14 dic; aporta 500 al
--      ahorro común el 20 nov y retira 200 el 20 dic → Débito A 18,850.
--      Programado: sueldo 10,000 el 31 dic; renta 4,000 el 23 dic;
--      Internet 600 el 18 dic (sin confirmar); luz 450 el 5 ene.
--      Meta "Viaje" de 12,000 con 3,000 apartados de Débito A.
--      Deudas: "Préstamo auto" 30,000 al 12% con pagos de 2,500 desde el
--      10 ene; "Préstamo personal" 8,000 al 24% sin pagos programados.
--   B: Débito B con 5,000; aporta 1,000 al ahorro común el 17 dic → 4,000.
--      Deuda "Préstamo B" 2,000.
--   Ahorro común: 500 + 1,000 − 200 = 1,300.
-- Esperado (escrito antes de programar):
--   ASI-01 disponible A: 18,850 − 3,000 − (600 + 4,000) = 11,250 hasta el
--          31 dic (próximo ingreso); vencido 600.
--          "Juntos": 22,850 − 3,000 − 4,600 = 15,250 hasta fin de mes (la cuenta
--          de ahorro común no cuenta como disponible, D7/D25).
--   ASI-02 antes de la quincena (hasta el 31 dic): 4,600 en 2 pagos;
--          vencido 600 (Internet); la luz del 5 ene no entra.
--   ASI-03 comprar (B, sin pagos programados): 1,500 → saldo más bajo
--          2,500 el 21 dic; con colchón de 3,000 queda por debajo;
--          4,500 → −500, queda en negativo.
--   ASI-04 deudas de A: 2 por 38,000; primero el auto (pago el 10 ene por
--          2,500), luego el personal; sin recomendar. "Juntos": 3 por 40,000.
--   ASI-05 ahorrado: ahorro común 1,300; Viaje 3,000 de 12,000 (25%).
--   ASI-06 vencen esta semana (21–27 dic): renta 4,000; de antes 600.
--   ASI-07 aportado: A 500 y retiró 200 (este mes 0); B 1,000 (este mes 1,000).
--   ASI-08 corresponde: lo mismo y aclara que no hay regla de reparto (D3b).
--   ASI-09 cada cifra del texto está entre las cifras calculadas; una
--          inventada se detecta.
--   ASI-10 sin información suficiente (H2) y preguntar no escribe nada.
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

create function pg_temp.ledger() returns text language sql stable as $$
  select concat_ws('/', (select count(*) from public.transactions), (select count(*) from public.transaction_entries),
                   (select coalesce(sum(b.balance), 0) from public.account_balances b),
                   (select count(*) from public.scheduled_occurrences), (select count(*) from public.allocations),
                   (select count(*) from public.notifications), (select count(*) from public.audit_logs));
$$;

-- El texto completo de una respuesta, una línea por renglón.
create function pg_temp.txt(p_answer jsonb) returns text language sql immutable as $$
  select string_agg(l, E'\n' order by o) from jsonb_array_elements_text(p_answer -> 'lines') with ordinality x(l, o);
$$;

create function pg_temp.line(p_answer jsonb, p_n integer) returns text language sql immutable as $$
  select p_answer -> 'lines' ->> (p_n - 1);
$$;

create function pg_temp.fig(p_answer jsonb, p_label text) returns numeric language sql immutable as $$
  select (f ->> 'amount')::numeric from jsonb_array_elements(p_answer -> 'figures') f where f ->> 'label' = p_label;
$$;

-- ASI-09: toda cifra del texto sale de las cifras calculadas.
create function pg_temp.cited(p_id text, p_answer jsonb) returns void language plpgsql as $$
declare v_bad text[];
begin
  -- El comprobador es privado: se usa como administrador y se vuelve al usuario.
  execute 'reset role';
  v_bad := private.asst_unbacked_amounts(pg_temp.txt(p_answer), p_answer -> 'figures');
  execute 'set local role authenticated';
  if cardinality(v_bad) > 0 then
    raise exception 'FALLA ASI-09 %: cifras sin respaldo %', p_id, v_bad;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Catálogo de seguridad (como postgres)
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%');
  if v_bad is not null then raise exception 'FALLA SEC-02: sin search_path: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03: ejecutables por anon: %', v_bad; end if;
  if has_function_privilege('authenticated', 'private.asst_pending_outflows(uuid, uuid[], date, date)', 'execute')
     or has_function_privilege('authenticated', 'private.asst_unbacked_amounts(text, jsonb)', 'execute') then
    raise exception 'FALLA SEC-03f: auxiliar expuesto';
  end if;
  if not has_function_privilege('authenticated', 'public.assistant_answer(uuid, text, jsonb)', 'execute') then
    raise exception 'FALLA SEC-03g: assistant_answer sin permiso';
  end if;
  raise notice 'OK SEC-02/03 (7C)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y datos
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba7c.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba7c.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba7c.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 7C') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('z', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba7c.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 7C') -> 'result' ->> 'household_id'), true);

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
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-14', 850, pg_temp.s('da'), null, pg_temp.cat('Súper y despensa'), 'Súper');
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'contribution', '2026-11-20', 500, pg_temp.s('da'), pg_temp.s('cs'), null, 'Aportación');
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'withdrawal', '2026-12-20', 200, pg_temp.s('cs'), pg_temp.s('da'), null, 'Retiro');
select public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'income', 'Sueldo', pg_temp.s('oa'), 10000,
  'once', '2026-12-31', null, false, pg_temp.s('da'), null, pg_temp.cat('Sueldo'));
select public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Renta', pg_temp.s('oa'), 4000,
  'once', '2026-12-23', null, false, pg_temp.s('da'), null, pg_temp.cat('Vivienda'));
select public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Internet', pg_temp.s('oa'), 600,
  'once', '2026-12-18', null, false, pg_temp.s('da'), null, pg_temp.cat('Teléfono e internet'));
select public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Luz', pg_temp.s('oa'), 450,
  'once', '2027-01-05', null, false, pg_temp.s('da'), null, pg_temp.cat('Vivienda'));
select set_config('t.viaje', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'savings', 'Viaje', 12000)
  -> 'result' ->> 'id', true);
select public.allocate_to_goal(gen_random_uuid(), pg_temp.s('viaje'), pg_temp.s('da'), 3000);
select public.create_debt(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'loan', 'Préstamo personal', 8000, null, 'Banco Uno',
  null, 24);
select public.create_debt(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'loan', 'Préstamo auto', 30000, null, 'Banco Dos',
  null, 12, null, null, 2500, 'monthly', '2027-01-10', pg_temp.s('da'));
reset role;

select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 5000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'contribution', '2026-12-17', 1000, pg_temp.s('db'), pg_temp.s('cs'), null, 'Aportación');
select public.create_debt(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'loan', 'Préstamo B', 2000);
reset role;

select set_config('t.ledger0', pg_temp.ledger(), true);

-- ---------------------------------------------------------------------
-- ASI-01 ¿Cuánto dinero tengo disponible?
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare
  r jsonb := public.assistant_answer(pg_temp.s('h1'), 'disponible');
  rj jsonb := public.assistant_answer(pg_temp.s('h1'), 'disponible', '{"view":"joint"}');
begin
  perform pg_temp.expect_text('ASI-01 frase', pg_temp.line(r, 1), 'Tienes disponible $11,250.00 hasta el 31 de diciembre (tu próximo ingreso).');
  perform pg_temp.expect_text('ASI-01 desglose', pg_temp.line(r, 2),
    'Es lo que hay en las cuentas ($18,850.00) menos lo apartado ($3,000.00) y lo comprometido hasta esa fecha ($4,600.00).');
  perform pg_temp.expect_text('ASI-01 vencido', pg_temp.line(r, 3), 'De lo comprometido, $600.00 ya venció.');
  perform pg_temp.expect('ASI-01 igual que Inicio', pg_temp.fig(r, 'Disponible'),
    (public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa')) ->> 'available')::numeric);
  perform pg_temp.expect_text('ASI-01 enlace', r ->> 'link', '/');
  perform pg_temp.expect_text('ASI-01 Juntos', pg_temp.line(rj, 1), 'Tienen disponible $15,250.00 hasta el 31 de diciembre (fin de mes).');
  perform pg_temp.expect_text('ASI-01 hay información', (r ->> 'insufficient') || (rj ->> 'insufficient'), 'falsefalse');
  perform pg_temp.cited('disponible', r);
  perform pg_temp.cited('disponible juntos', rj);
  raise notice 'OK ASI-01 disponible';
end $$;

-- ---------------------------------------------------------------------
-- ASI-02 ¿Cuánto debo antes de la siguiente quincena?
-- ---------------------------------------------------------------------
do $$
declare r jsonb := public.assistant_answer(pg_temp.s('h1'), 'antes_quincena');
begin
  perform pg_temp.expect_text('ASI-02 respuesta', pg_temp.txt(r),
    'Antes de que termine esta quincena (hasta el 31 de diciembre) tienes por pagar $4,600.00 en 2 pagos.' || E'\n' ||
    'De eso, $600.00 ya venció.' || E'\n' ||
    '• Internet: $600.00 el 18 de diciembre (vencido).' || E'\n' ||
    '• Renta: $4,000.00 el 23 de diciembre.');
  perform pg_temp.expect('ASI-02 total', pg_temp.fig(r, 'Por pagar en la quincena'), 4600);
  perform pg_temp.cited('antes_quincena', r);
  raise notice 'OK ASI-02 antes de la quincena';
end $$;

-- ---------------------------------------------------------------------
-- ASI-04 ¿Qué deudas debería revisar primero?
-- ---------------------------------------------------------------------
do $$
declare
  r jsonb := public.assistant_answer(pg_temp.s('h1'), 'deudas');
  rj jsonb := public.assistant_answer(pg_temp.s('h1'), 'deudas', '{"view":"joint"}');
begin
  perform pg_temp.expect_text('ASI-04 respuesta', pg_temp.txt(r),
    'Tienes 2 deudas por $38,000.00. En orden de pagos vencidos, fecha del siguiente pago y tasa:' || E'\n' ||
    '1. Préstamo auto: debes $30,000.00; siguiente pago el 10 de enero por $2,500.00; tasa anual 12%.' || E'\n' ||
    '2. Préstamo personal: debes $8,000.00; tasa anual 24%.' || E'\n' ||
    'Esto solo ordena la información; no es una recomendación de cuál pagar primero.');
  perform pg_temp.expect_text('ASI-04 Juntos', pg_temp.line(rj, 1),
    'Tienen 3 deudas por $40,000.00. En orden de pagos vencidos, fecha del siguiente pago y tasa:');
  perform pg_temp.cited('deudas', r);
  perform pg_temp.cited('deudas juntos', rj);
  raise notice 'OK ASI-04 deudas';
end $$;

-- ---------------------------------------------------------------------
-- ASI-05 ¿Cuánto hemos ahorrado?  ASI-06 ¿Qué pagos vencen esta semana?
-- ---------------------------------------------------------------------
do $$
declare
  r jsonb := public.assistant_answer(pg_temp.s('h1'), 'ahorrado');
  rw jsonb := public.assistant_answer(pg_temp.s('h1'), 'vencen_semana');
begin
  perform pg_temp.expect_text('ASI-05 respuesta', pg_temp.txt(r),
    'En el ahorro común hay $1,300.00.' || E'\n' ||
    'En sus metas llevan:' || E'\n' ||
    '• Viaje: $3,000.00 de $12,000.00 (25%).' || E'\n' ||
    'Lo de una meta puede estar en las mismas cuentas del ahorro común, por eso no se suman.');
  perform pg_temp.expect_text('ASI-05 enlace', r ->> 'link', '/ahorro-comun');
  perform pg_temp.cited('ahorrado', r);
  perform pg_temp.expect_text('ASI-06 respuesta', pg_temp.txt(rw),
    'Esta semana (del 21 de diciembre al 27 de diciembre) vence 1 pago por $4,000.00:' || E'\n' ||
    '• Renta: $4,000.00 el 23 de diciembre.' || E'\n' ||
    'Además, de semanas anteriores hay $600.00 vencido sin confirmar.');
  perform pg_temp.cited('vencen_semana', rw);
  raise notice 'OK ASI-05 ahorrado, ASI-06 esta semana';
end $$;

-- ---------------------------------------------------------------------
-- ASI-07 ¿Cuánto ha aportado cada persona?  ASI-08 ¿Cuánto corresponde?
-- ---------------------------------------------------------------------
do $$
declare
  r jsonb := public.assistant_answer(pg_temp.s('h1'), 'aportado');
  rc jsonb := public.assistant_answer(pg_temp.s('h1'), 'corresponde');
begin
  perform pg_temp.expect_text('ASI-07 respuesta', pg_temp.txt(r),
    'Al ahorro común, desde el inicio:' || E'\n' ||
    'Prueba A ha aportado $500.00 y retirado $200.00 (este mes: $0.00).' || E'\n' ||
    'Prueba B ha aportado $1,000.00 (este mes: $1,000.00).');
  perform pg_temp.expect_text('ASI-08 mismas cifras y sin inventar reparto', pg_temp.txt(rc),
    pg_temp.txt(r) || E'\n' ||
    'No hay una regla definida para repartir cuánto le toca aportar a cada quien (es una decisión pendiente), así que no la calculo. Arriba está lo que ha aportado cada persona.');
  perform pg_temp.cited('aportado', r);
  perform pg_temp.cited('corresponde', rc);
  raise notice 'OK ASI-07 aportado, ASI-08 corresponde';
end $$;
reset role;

-- ---------------------------------------------------------------------
-- ASI-03 ¿Puedo comprar algo de $X? (B: sin pagos programados)
-- ---------------------------------------------------------------------
select pg_temp.as_user('b');
set local role authenticated;
do $$
declare r jsonb := public.assistant_answer(pg_temp.s('h1'), 'comprar', '{"amount":"1500"}');
begin
  perform pg_temp.expect_text('ASI-03 respuesta', pg_temp.txt(r),
    'Si compras algo de $1,500.00 hoy y lo pagas de contado, tu saldo más bajo en los próximos 12 meses sería $2,500.00, el 21 de diciembre.' || E'\n' ||
    'El saldo no baja de cero.' || E'\n' ||
    'Es una estimación con lo programado. En el simulador puedes comparar tarjeta, meses sin intereses, préstamo o esperar.');
  perform pg_temp.cited('comprar', r);
end $$;
select public.set_safety_cushion(gen_random_uuid(), pg_temp.s('ob'), 3000);
-- Fijar el colchón sí escribe: la comparación de "no escribe" parte de aquí.
reset role;
select set_config('t.ledger0', pg_temp.ledger(), true);
select pg_temp.as_user('b');
set local role authenticated;
do $$
declare
  r jsonb := public.assistant_answer(pg_temp.s('h1'), 'comprar', '{"amount":1500}');
  rn jsonb := public.assistant_answer(pg_temp.s('h1'), 'comprar', '{"amount":"4500.00"}');
begin
  perform pg_temp.expect_text('ASI-03 colchón', pg_temp.line(r, 2), 'Quedarías por debajo de tu colchón de $3,000.00.');
  perform pg_temp.expect('ASI-03 a −500', pg_temp.fig(rn, 'Saldo más bajo'), -500);
  perform pg_temp.expect_text('ASI-03 en negativo', pg_temp.line(rn, 2), 'Con esa compra el saldo quedaría en negativo en algún momento.');
  perform pg_temp.expect('ASI-03 igual que el simulador', pg_temp.fig(rn, 'Saldo más bajo'),
    (select (a ->> 'lowest')::numeric from jsonb_array_elements(public.simulate_purchase(pg_temp.s('h1'), 'member', pg_temp.s('ob'), 4500,
       '2026-12-21') -> 'alternatives') a where a ->> 'key' = 'cash'));
  perform pg_temp.cited('comprar colchón', r);
  perform pg_temp.cited('comprar negativo', rn);
  raise notice 'OK ASI-03 comprar';
end $$;
select pg_temp.expect_fail('ASI-03 sin importe', 'invalid_input',
  format('select public.assistant_answer(%L, ''comprar'')', pg_temp.s('h1')));
select pg_temp.expect_fail('ASI-03 importe no válido', 'invalid_input',
  format('select public.assistant_answer(%L, ''comprar'', ''{"amount":"-5"}'')', pg_temp.s('h1')));
select pg_temp.expect_fail('ASI-03 más de dos decimales', 'invalid_input',
  format('select public.assistant_answer(%L, ''comprar'', ''{"amount":"1.234"}'')', pg_temp.s('h1')));
select pg_temp.expect_fail('ASI pregunta desconocida', 'invalid_input',
  format('select public.assistant_answer(%L, ''registra un pago'')', pg_temp.s('h1')));
select pg_temp.expect_fail('ASI vista no válida', 'invalid_input',
  format('select public.assistant_answer(%L, ''disponible'', ''{"view":"shared"}'')', pg_temp.s('h1')));
select pg_temp.expect_fail('ASI parámetros no válidos', 'invalid_input',
  format('select public.assistant_answer(%L, ''disponible'', ''[]'')', pg_temp.s('h1')));
-- B ve sus propias deudas, no las de A.
select pg_temp.expect_text('ASI-04 B', pg_temp.line(public.assistant_answer(pg_temp.s('h1'), 'deudas'), 1),
  'Tienes 1 deuda por $2,000.00. En orden de pagos vencidos, fecha del siguiente pago y tasa:');
reset role;

-- ---------------------------------------------------------------------
-- ASI-09 Una cifra inventada se detecta
-- ---------------------------------------------------------------------
select pg_temp.expect_text('ASI-09 cifra inventada',
  array_to_string(private.asst_unbacked_amounts('Tienes $11,250.00 y además $99,999.00 extra.',
    '[{"label":"Disponible","amount":11250}]'::jsonb), ','), '$99,999.00');
select pg_temp.expect('ASI-09 sin cifras: nada que comprobar',
  cardinality(private.asst_unbacked_amounts('No tienes pagos esta semana.', '[]'::jsonb)), 0);

-- ---------------------------------------------------------------------
-- ASI-10 Sin información suficiente; aislamiento; no escribe
-- ---------------------------------------------------------------------
select pg_temp.as_user('x');
set local role authenticated;
do $$
declare
  rd jsonb := public.assistant_answer(pg_temp.s('h2'), 'disponible');
  rc jsonb := public.assistant_answer(pg_temp.s('h2'), 'comprar', '{"amount":"100"}');
  ra jsonb := public.assistant_answer(pg_temp.s('h2'), 'ahorrado');
begin
  perform pg_temp.expect_text('ASI-10 disponible sin cuentas', (rd ->> 'insufficient') || '|' || pg_temp.txt(rd),
    'true|Aún no hay cuentas de dinero registradas, así que no hay información suficiente para calcularlo. Agrega una en Cuentas.');
  perform pg_temp.expect_text('ASI-10 comprar sin cuentas', rc ->> 'insufficient', 'true');
  perform pg_temp.expect_text('ASI-10 ahorrado sin nada', ra ->> 'insufficient', 'true');
  perform pg_temp.expect_text('ASI-10 sin deudas', pg_temp.txt(public.assistant_answer(pg_temp.s('h2'), 'deudas')),
    'No tienes deudas registradas con saldo.');
  perform pg_temp.expect_text('ASI-10 sin aportaciones', pg_temp.txt(public.assistant_answer(pg_temp.s('h2'), 'aportado')),
    'Todavía nadie ha aportado al ahorro común.');
  perform pg_temp.expect_text('ASI-10 nada vence', pg_temp.txt(public.assistant_answer(pg_temp.s('h2'), 'vencen_semana')),
    'Esta semana (del 21 de diciembre al 27 de diciembre) no vence ningún pago.');
  raise notice 'OK ASI-10 sin información suficiente';
end $$;
select pg_temp.expect_fail('SEC-170 preguntar por otro espacio', 'not_found',
  format('select public.assistant_answer(%L, ''disponible'')', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-171 aportaciones de otro espacio', 'not_found',
  format('select public.assistant_answer(%L, ''aportado'')', pg_temp.s('h1')));
reset role;

do $$
begin
  perform pg_temp.expect_text('ASI-10 preguntar no escribe nada (libro, programación, apartados, avisos ni auditoría)',
    pg_temp.ledger(), current_setting('t.ledger0'));
  perform pg_temp.expect('ASI-10 invariantes', (select count(*) from private.check_ledger_invariants(pg_temp.s('h1'))), 0);
  raise notice 'OK ASI-10 no escribe';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
