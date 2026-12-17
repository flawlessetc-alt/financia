-- =====================================================================
-- FINANCIA · Pruebas de la entrega 2A (cuentas y movimientos)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario: E.3 de la propuesta, ajustado a D3b (sin gastos repartidos)
-- y D22 (apoyo = gasto de quien da e ingreso de quien recibe).
--   A y B en H1, con el Ahorro común (C). Usuario X en otro espacio (H2).
--
--   Op0  saldos iniciales: DA 20,000 · EA 1,000 · TA 0 · DB 15,000 · PB debe 5,000 · CC 0
--   Op1  A: DA → EA 1,000 (transferencia)
--   Op2  A aporta 6,000 al ahorro común (DA → CC)
--   Op3  B aporta 6,000 al ahorro común (DB → CC)
--   Op4  Renta 8,000 desde el ahorro común (registra B)
--   Op5  A: súper 1,200 con su tarjeta (gasto propio, D3b)
--   Op6  A paga su tarjeta 1,200 desde DA
--   Op7  B: sueldo 11,800 en DB
--   Op8  B apoya a A con 600 (D22)
--   Op9  A paga con su tarjeta el préstamo bancario de B, 5,000
--   Op10 A le presta 3,000 a B
--   Op11 B le paga a A 1,000 de lo que le debe
--   Op12 A retira 500 del ahorro común a su efectivo
--
-- Saldos finales esperados:
--   A: DA 10,400 · EA 2,500 · TA −5,000 · saldo con B +7,000 → patrimonio 14,900
--   B: DB 22,200 · PB 0 · saldo con A −7,000                   → patrimonio 15,200
--   C: CC 3,500                                                → patrimonio  3,500
--   Total 33,600 = 31,000 inicial + 11,800 ingresos − 9,200 gastos
-- =====================================================================

begin;

-- Fecha fija: estas pruebas usan fechas de diciembre de 2026 y suponen que "hoy" es el
-- 16-dic-2026. Toda la base toma "hoy" de private.today_mx(); aquí se fija SOLO dentro de
-- esta transacción (el ROLLBACK final la devuelve a la normal). Así siguen pasando en 2027.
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

-- Ejecuta p_sql y exige que falle con el código esperado (o 42501 = permiso).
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

-- Captura como el usuario actual; devuelve el id del movimiento.
create function pg_temp.rec(p_kind text, p_date date, p_amount numeric, p_account uuid, p_to uuid, p_category uuid,
                            p_description text default null) returns uuid language sql as $$
  select (public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), p_kind, p_date, p_amount, p_account,
                                    p_to, p_category, p_description) -> 'result' ->> 'id')::uuid;
$$;

create function pg_temp.cat(p_name text) returns uuid language sql stable as $$
  select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.name = p_name and c.archived_at is null;
$$;

create function pg_temp.ver(p_tx uuid) returns integer language sql stable as $$
  select t.version from public.transactions t where t.id = p_tx;
$$;

-- ---------------------------------------------------------------------
-- Usuarios ficticios
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba2a.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba2a.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba2a.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

-- ---------------------------------------------------------------------
-- Catálogo (como postgres)
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  -- SEC-01: toda tabla de public tiene RLS
  select string_agg(c.relname, ', ') into v_bad
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;
  if v_bad is not null then raise exception 'FALLA SEC-01: tablas sin RLS: %', v_bad; end if;

  -- SEC-02: toda función SECURITY DEFINER tiene search_path fijo
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%');
  if v_bad is not null then raise exception 'FALLA SEC-02: sin search_path: %', v_bad; end if;

  -- SEC-03: ninguna función ejecutable por anon
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03: ejecutables por anon: %', v_bad; end if;

  -- SEC-03c: los auxiliares del libro no son ejecutables por authenticated
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private'
    and p.proname in ('write_entries', 'prepare_capture', 'apply_edit', 'apply_void', 'check_transaction',
                      'ensure_owner_balance_pair', 'seed_categories', 'can_act_for_owner', 'check_ledger_invariants')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03c: auxiliares expuestos: %', v_bad; end if;

  -- SEC-04: authenticated no puede escribir directo en las tablas del libro
  select string_agg(t, ', ') into v_bad
  from unnest(array['categories', 'counterparties', 'accounts', 'transactions', 'transaction_entries', 'correction_proposals']) t
  where has_table_privilege('authenticated', 'public.' || t, 'insert')
     or has_table_privilege('authenticated', 'public.' || t, 'update')
     or has_table_privilege('authenticated', 'public.' || t, 'delete');
  if v_bad is not null then raise exception 'FALLA SEC-04: escritura directa permitida en: %', v_bad; end if;

  -- Las vistas de saldos respetan RLS
  if exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
             where n.nspname = 'public' and c.relname in ('account_balances', 'owner_totals')
               and not coalesce(c.reloptions @> array['security_invoker=true'], false)) then
    raise exception 'FALLA SEC-05: vistas sin security_invoker';
  end if;
  raise notice 'OK SEC-01..05';
end $$;

-- ---------------------------------------------------------------------
-- A crea H1 e invita a B; X crea H2
-- ---------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 2A') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('b', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba2a.b@financia.test', current_setting('t.tok'));

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.x'), 'role', 'authenticated')::text, true);
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa') -> 'result' ->> 'household_id'), true);

reset role;
-- Titulares de H1
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.oc', (select o.id::text from public.economic_owners o
                           where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true);

do $$ begin
  -- Categorías iniciales y nombre del ahorro común
  if (select count(*) from public.categories where household_id = pg_temp.s('h1') and system_key is not null) <> 7 then
    raise exception 'FALLA CAT-01: categorías de sistema';
  end if;
  if (select count(*) from public.categories where household_id = pg_temp.s('h1') and system_key is null) < 20 then
    raise exception 'FALLA CAT-01: categorías iniciales';
  end if;
  if (select display_name from public.economic_owners where id = pg_temp.s('oc')) <> 'Ahorro común' then
    raise exception 'FALLA CAT-02: nombre del ahorro común';
  end if;
  raise notice 'OK CAT-01, CAT-02';
end $$;

-- ---------------------------------------------------------------------
-- Op0: cuentas con saldo inicial
-- ---------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.req_da', gen_random_uuid()::text, true);
select set_config('t.da', (public.create_account(pg_temp.s('req_da'), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 20000, '2026-12-01')
                           -> 'result' ->> 'account_id'), true);
select set_config('t.ea', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'cash', 'Efectivo A', 1000, '2026-12-01')
                           -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, null, null, null, '2026-12-01')
                           -> 'result' ->> 'account_id'), true);
select set_config('t.cc', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oc'), 'savings', 'Cuenta común', 0, '2026-12-01')
                           -> 'result' ->> 'account_id'), true);

do $$
declare v jsonb;
begin
  -- IDEM-01: reintento de crear cuenta devuelve la misma
  v := public.create_account(pg_temp.s('req_da'), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 20000, '2026-12-01');
  if v ->> 'status' <> 'replayed' or v -> 'result' ->> 'account_id' <> current_setting('t.da') then
    raise exception 'FALLA IDEM-01 (cuenta): %', v;
  end if;
  if (select count(*) from public.accounts where household_id = pg_temp.s('h1') and name = 'Débito A') <> 1 then
    raise exception 'FALLA IDEM-01: cuenta duplicada';
  end if;
  -- IDEM-04: misma clave con otros datos
  perform pg_temp.expect_fail('IDEM-04', 'IDEMPOTENCY_KEY_REUSED',
    format('select public.create_account(%L, %L, %L, ''checking'', ''Débito A'', 99, ''2026-12-01'')',
           pg_temp.s('req_da'), pg_temp.s('h1'), pg_temp.s('oa')));
  -- D7: efectivo/débito cuentan como disponible; el ahorro no, por defecto
  if not (select is_liquid from public.accounts where id = pg_temp.s('da'))
     or (select is_liquid from public.accounts where id = pg_temp.s('cc')) then
    raise exception 'FALLA D7: is_liquid';
  end if;
  -- A no puede crear cuentas a nombre de B
  perform pg_temp.expect_fail('SEC-17', 'forbidden',
    format('select public.create_account(gen_random_uuid(), %L, %L, ''cash'', ''Ajena'', 0)', pg_temp.s('h1'), pg_temp.s('ob')));
  -- Nombre repetido del mismo titular
  perform pg_temp.expect_fail('ACC-01', 'duplicate_name',
    format('select public.create_account(gen_random_uuid(), %L, %L, ''cash'', ''efectivo a'', 0)', pg_temp.s('h1'), pg_temp.s('oa')));
  -- No se pueden crear cuentas de sistema
  perform pg_temp.expect_fail('ACC-02', 'invalid_input',
    format('select public.create_account(gen_random_uuid(), %L, %L, ''owner_balance'', ''x'', 0)', pg_temp.s('h1'), pg_temp.s('oa')));
  raise notice 'OK IDEM-01 (cuenta), D7, ACC-01, ACC-02';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 15000, '2026-12-01')
                           -> 'result' ->> 'account_id'), true);
-- Préstamo bancario: se captura "debes 5,000" → saldo −5,000
select set_config('t.pb', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'loan', 'Préstamo B', 5000, '2026-12-01')
                           -> 'result' ->> 'account_id'), true);

do $$ begin
  perform pg_temp.expect('Op0 DA', pg_temp.bal(pg_temp.s('da')), 20000);
  perform pg_temp.expect('Op0 EA', pg_temp.bal(pg_temp.s('ea')), 1000);
  perform pg_temp.expect('Op0 TA', pg_temp.bal(pg_temp.s('ta')), 0);
  perform pg_temp.expect('Op0 DB', pg_temp.bal(pg_temp.s('db')), 15000);
  perform pg_temp.expect('Op0 PB', pg_temp.bal(pg_temp.s('pb')), -5000);
  -- D1: B ve las cuentas de A con el mismo saldo
  if (select count(*) from public.accounts where household_id = pg_temp.s('h1')) <> 6 then
    raise exception 'FALLA D1: B no ve todas las cuentas';
  end if;
  -- El saldo inicial no es ingreso
  if exists (select 1 from public.transactions where household_id = pg_temp.s('h1') and type = 'income') then
    raise exception 'FALLA Op0: saldo inicial registrado como ingreso';
  end if;
  raise notice 'OK CONT-Op0';
end $$;

-- ---------------------------------------------------------------------
-- Op1–Op12
-- ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.op1', pg_temp.rec('transfer', '2026-12-02', 1000, pg_temp.s('da'), pg_temp.s('ea'), null)::text, true);
select set_config('t.req_op2', gen_random_uuid()::text, true);
select set_config('t.op2', (public.record_transaction(pg_temp.s('req_op2'), pg_temp.s('h1'), 'contribution', '2026-12-03', 6000,
                            pg_temp.s('da'), pg_temp.s('cc'), null) -> 'result' ->> 'id'), true);

do $$
declare v jsonb;
begin
  perform pg_temp.expect('Op1 DA', pg_temp.bal(pg_temp.s('da')), 13000);
  perform pg_temp.expect('Op1 EA', pg_temp.bal(pg_temp.s('ea')), 2000);
  if (select type from public.transactions where id = pg_temp.s('op1')) <> 'transfer' then
    raise exception 'FALLA Op1: tipo';
  end if;
  -- Op2: aportación = traspaso, no gasto
  if (select type from public.transactions where id = pg_temp.s('op2')) <> 'owner_contribution' then
    raise exception 'FALLA Op2: tipo';
  end if;
  if exists (select 1 from public.transaction_entries e join public.categories c on c.id = e.category_id
             where e.transaction_id = pg_temp.s('op2') and c.kind <> 'owner_transfer') then
    raise exception 'FALLA Op2: la aportación usa una categoría de gasto o ingreso';
  end if;
  -- IDEM-01: reintento de la captura
  v := public.record_transaction(pg_temp.s('req_op2'), pg_temp.s('h1'), 'contribution', '2026-12-03', 6000,
                                 pg_temp.s('da'), pg_temp.s('cc'), null);
  if v ->> 'status' <> 'replayed' or v -> 'result' ->> 'id' <> current_setting('t.op2') then
    raise exception 'FALLA IDEM-01 (movimiento): %', v;
  end if;
  perform pg_temp.expect('IDEM-01 DA sin duplicar', pg_temp.bal(pg_temp.s('da')), 13000);
  raise notice 'OK CONT-Op1, CONT-Op2, IDEM-01 (movimiento)';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.op3', pg_temp.rec('contribution', '2026-12-03', 6000, pg_temp.s('db'), pg_temp.s('cc'), null)::text, true);
-- Op4: cualquiera de las dos personas puede registrar gastos del ahorro común
select set_config('t.op4', pg_temp.rec('expense', '2026-12-05', 8000, pg_temp.s('cc'), null, pg_temp.cat('Vivienda'), 'Renta')::text, true);

do $$ begin
  perform pg_temp.expect('Op3 DB', pg_temp.bal(pg_temp.s('db')), 9000);
  perform pg_temp.expect('Op4 CC', pg_temp.bal(pg_temp.s('cc')), 4000);
  -- B no puede gastar desde una cuenta de A
  perform pg_temp.expect_fail('SEC-18', 'forbidden',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-05'', 10, %L, null, %L)',
           pg_temp.s('h1'), pg_temp.s('da'), pg_temp.cat('Hogar')));
  -- B no puede aportar al ahorro común con dinero de A
  perform pg_temp.expect_fail('SEC-19', 'forbidden',
    format('select public.record_transaction(gen_random_uuid(), %L, ''contribution'', ''2026-12-05'', 10, %L, %L, null)',
           pg_temp.s('h1'), pg_temp.s('da'), pg_temp.s('cc')));
  raise notice 'OK CONT-Op3, CONT-Op4';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.op5', pg_temp.rec('expense', '2026-12-06', 1200, pg_temp.s('ta'), null, pg_temp.cat('Súper y despensa'))::text, true);
select set_config('t.op6', pg_temp.rec('transfer', '2026-12-07', 1200, pg_temp.s('da'), pg_temp.s('ta'), null)::text, true);

do $$ begin
  perform pg_temp.expect('Op5 TA', pg_temp.bal(pg_temp.s('ta')), 0);
  perform pg_temp.expect('Op6 DA', pg_temp.bal(pg_temp.s('da')), 11800);
  -- Caso 3: el pago de tarjeta no es gasto
  if (select type from public.transactions where id = pg_temp.s('op6')) <> 'card_payment' then
    raise exception 'FALLA Op6: tipo';
  end if;
  if exists (select 1 from public.transaction_entries where transaction_id = pg_temp.s('op6') and category_id is not null) then
    raise exception 'FALLA Op6: el pago de tarjeta generó gasto';
  end if;
  -- D3b: el súper con tarjeta es gasto solo de A, sin deuda de B
  if exists (select 1 from public.transaction_entries where transaction_id = pg_temp.s('op5') and owner_id <> pg_temp.s('oa')) then
    raise exception 'FALLA D3b: el gasto tocó a otro titular';
  end if;
  raise notice 'OK CONT-Op5, CONT-Op6, D3b';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.op7', pg_temp.rec('income', '2026-12-08', 11800, pg_temp.s('db'), null, pg_temp.cat('Sueldo'))::text, true);
select set_config('t.op8', pg_temp.rec('support', '2026-12-09', 600, pg_temp.s('db'), pg_temp.s('da'), null)::text, true);

do $$ begin
  perform pg_temp.expect('Op7 DB', pg_temp.bal(pg_temp.s('db')), 20200);
  perform pg_temp.expect('Op8 DA', pg_temp.bal(pg_temp.s('da')), 12400);
  -- D22: gasto interno de B e ingreso interno de A
  if (select count(*) from public.transaction_entries e join public.categories c on c.id = e.category_id
      where e.transaction_id = pg_temp.s('op8')
        and ((c.system_key = 'support_given' and e.owner_id = pg_temp.s('ob') and e.amount = 600)
          or (c.system_key = 'support_received' and e.owner_id = pg_temp.s('oa') and e.amount = -600))) <> 2 then
    raise exception 'FALLA D22: líneas del apoyo';
  end if;
  -- Las categorías de apoyo no se pueden usar en un gasto o ingreso normal
  perform pg_temp.expect_fail('D22b', 'invalid_category',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-09'', 10, %L, null, %L)',
           pg_temp.s('h1'), pg_temp.s('db'), (select id from public.categories where household_id = pg_temp.s('h1') and system_key = 'support_given')));
  raise notice 'OK CONT-Op7, CONT-Op8 (D22)';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.op9', pg_temp.rec('loan', '2026-12-10', 5000, pg_temp.s('ta'), pg_temp.s('pb'), null)::text, true);
select set_config('t.op10', pg_temp.rec('loan', '2026-12-10', 3000, pg_temp.s('da'), pg_temp.s('db'), null)::text, true);
select set_config('t.sab', (select id::text from public.accounts where owner_id = pg_temp.s('oa') and counterpart_owner_id = pg_temp.s('ob')), true);
select set_config('t.sba', (select id::text from public.accounts where owner_id = pg_temp.s('ob') and counterpart_owner_id = pg_temp.s('oa')), true);

do $$ begin
  perform pg_temp.expect('Op9 TA', pg_temp.bal(pg_temp.s('ta')), -5000);
  perform pg_temp.expect('Op9 PB', pg_temp.bal(pg_temp.s('pb')), 0);
  if (select type from public.transactions where id = pg_temp.s('op9')) <> 'paid_on_behalf' then
    raise exception 'FALLA Op9: tipo';
  end if;
  perform pg_temp.expect('Op10 DA', pg_temp.bal(pg_temp.s('da')), 9400);
  perform pg_temp.expect('Op10 DB', pg_temp.bal(pg_temp.s('db')), 23200);
  perform pg_temp.expect('Op10 SAB', pg_temp.bal(pg_temp.s('sab')), 8000);
  perform pg_temp.expect('Op10 SBA', pg_temp.bal(pg_temp.s('sba')), -8000);
  -- Un préstamo no es ingreso ni gasto
  if exists (select 1 from public.transaction_entries where transaction_id in (pg_temp.s('op9'), pg_temp.s('op10')) and category_id is not null) then
    raise exception 'FALLA Op10: el préstamo generó ingreso o gasto';
  end if;
  raise notice 'OK CONT-Op9, CONT-Op10';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;
select set_config('t.op11', pg_temp.rec('repayment', '2026-12-11', 1000, pg_temp.s('db'), pg_temp.s('da'), null)::text, true);

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;
select set_config('t.op12', pg_temp.rec('withdrawal', '2026-12-12', 500, pg_temp.s('cc'), pg_temp.s('ea'), null)::text, true);

do $$ begin
  perform pg_temp.expect('Op11 SAB', pg_temp.bal(pg_temp.s('sab')), 7000);
  perform pg_temp.expect('Op12 CC', pg_temp.bal(pg_temp.s('cc')), 3500);
  raise notice 'OK CONT-Op11, CONT-Op12';
end $$;

-- ---------------------------------------------------------------------
-- Saldos finales, patrimonio e invariantes
-- ---------------------------------------------------------------------
do $$ begin
  perform pg_temp.expect('FIN DA', pg_temp.bal(pg_temp.s('da')), 10400);
  perform pg_temp.expect('FIN EA', pg_temp.bal(pg_temp.s('ea')), 2500);
  perform pg_temp.expect('FIN TA', pg_temp.bal(pg_temp.s('ta')), -5000);
  perform pg_temp.expect('FIN SAB', pg_temp.bal(pg_temp.s('sab')), 7000);
  perform pg_temp.expect('FIN DB', pg_temp.bal(pg_temp.s('db')), 22200);
  perform pg_temp.expect('FIN PB', pg_temp.bal(pg_temp.s('pb')), 0);
  perform pg_temp.expect('FIN SBA', pg_temp.bal(pg_temp.s('sba')), -7000);
  perform pg_temp.expect('FIN CC', pg_temp.bal(pg_temp.s('cc')), 3500);

  perform pg_temp.expect('Patrimonio A', (select net_worth from public.owner_totals where owner_id = pg_temp.s('oa')), 14900);
  perform pg_temp.expect('Patrimonio B', (select net_worth from public.owner_totals where owner_id = pg_temp.s('ob')), 15200);
  perform pg_temp.expect('Patrimonio C', (select net_worth from public.owner_totals where owner_id = pg_temp.s('oc')), 3500);
  perform pg_temp.expect('Total hogar', (select sum(net_worth) from public.owner_totals where household_id = pg_temp.s('h1')), 33600);

  -- Resumen por titular (owner_totals)
  perform pg_temp.expect('A líquido', (select liquid from public.owner_totals where owner_id = pg_temp.s('oa')), 12900);
  perform pg_temp.expect('A deudas', (select debts from public.owner_totals where owner_id = pg_temp.s('oa')), -5000);
  perform pg_temp.expect('A le deben', (select receivable from public.owner_totals where owner_id = pg_temp.s('oa')), 7000);
  perform pg_temp.expect('B debe', (select payable from public.owner_totals where owner_id = pg_temp.s('ob')), -7000);
  perform pg_temp.expect('C ahorro', (select savings from public.owner_totals where owner_id = pg_temp.s('oc')), 3500);
  raise notice 'OK saldos finales y patrimonio (escenario E.3 ajustado)';
end $$;

-- Historial del ahorro común (D3a)
do $$
declare r record;
begin
  select * into r from public.shared_savings_history(pg_temp.s('h1'), 60) h where h.month_start = date '2026-12-01';
  if r is null then raise exception 'FALLA HIST-01: sin fila de diciembre 2026'; end if;
  perform pg_temp.expect('HIST cierre', r.closing_balance, 3500);
  perform pg_temp.expect('HIST aporte A', (r.contributions ->> current_setting('t.oa'))::numeric, 6000);
  perform pg_temp.expect('HIST aporte B', (r.contributions ->> current_setting('t.ob'))::numeric, 6000);
  perform pg_temp.expect('HIST retiro A', (r.withdrawals ->> current_setting('t.oa'))::numeric, 500);
  perform pg_temp.expect('HIST gastos', r.expenses, 8000);
  perform pg_temp.expect('HIST ingresos', r.income, 0);
  raise notice 'OK HIST-01';
end $$;

reset role;
do $$ begin
  if exists (select 1 from private.check_ledger_invariants(pg_temp.s('h1'))) then
    raise exception 'FALLA INV: %', (select string_agg(code || ' ' || detail, '; ') from private.check_ledger_invariants(pg_temp.s('h1')));
  end if;
  raise notice 'OK INV-1, INV-2, INV-3, INV-5, INV-6';
end $$;

-- INV-1/2 a nivel de base: un movimiento descuadrado se rechaza aunque se
-- escriba directo (como postgres, saltando las RPC).
do $$
declare
  v_tx uuid;
  v_member uuid := (select id from public.household_members where user_id = pg_temp.s('a'));
begin
  begin
    insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id, recorded_by, updated_by, request_id)
    values (pg_temp.s('h1'), 'expense', '2026-12-12', 50, pg_temp.s('ea'), pg_temp.cat('Hogar'), v_member, v_member, gen_random_uuid())
    returning id into v_tx;
    insert into public.transaction_entries (household_id, transaction_id, account_id, owner_id, amount)
    values (pg_temp.s('h1'), v_tx, pg_temp.s('ea'), pg_temp.s('oa'), -50);
    set constraints all immediate;
    raise exception 'FALLA INV-DB: se aceptó un movimiento descuadrado';
  exception when others then
    if sqlerrm like 'FALLA %' then raise; end if;
    if sqlerrm <> 'ledger_unbalanced' then raise exception 'FALLA INV-DB: %', sqlerrm; end if;
  end;
  set constraints all deferred;

  -- Una línea de A no puede ir con el titular de B (INV-5)
  begin
    insert into public.transactions (household_id, type, operation_date, amount, account_id, to_account_id, recorded_by, updated_by, request_id)
    values (pg_temp.s('h1'), 'transfer', '2026-12-12', 50, pg_temp.s('ea'), pg_temp.s('da'), v_member, v_member, gen_random_uuid())
    returning id into v_tx;
    insert into public.transaction_entries (household_id, transaction_id, account_id, owner_id, amount) values
      (pg_temp.s('h1'), v_tx, pg_temp.s('ea'), pg_temp.s('ob'), -50),
      (pg_temp.s('h1'), v_tx, pg_temp.s('da'), pg_temp.s('ob'),  50);
    set constraints all immediate;
    raise exception 'FALLA INV-5: se aceptó una línea con otro titular';
  exception when others then
    if sqlerrm like 'FALLA %' then raise; end if;
    if sqlerrm <> 'ledger_unbalanced' then raise exception 'FALLA INV-5: %', sqlerrm; end if;
  end;
  set constraints all deferred;
  raise notice 'OK INV-DB (triggers diferidos)';
end $$;

-- ---------------------------------------------------------------------
-- Validaciones de captura
-- ---------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$
declare h text := current_setting('t.h1');
begin
  perform pg_temp.expect_fail('VAL-01 importe 0', 'invalid_input',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', 0, %L, null, %L)', h, pg_temp.s('ea'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-02 importe negativo', 'invalid_input',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', -5, %L, null, %L)', h, pg_temp.s('ea'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-03 tres decimales', 'invalid_input',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', 1.005, %L, null, %L)', h, pg_temp.s('ea'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-04 categoría de ingreso en gasto', 'invalid_category',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', 5, %L, null, %L)', h, pg_temp.s('ea'), pg_temp.cat('Sueldo')));
  perform pg_temp.expect_fail('VAL-05 transferencia entre titulares', 'invalid_account',
    format('select public.record_transaction(gen_random_uuid(), %L, ''transfer'', ''2026-12-12'', 5, %L, %L, null)', h, pg_temp.s('da'), pg_temp.s('db')));
  perform pg_temp.expect_fail('VAL-06 misma cuenta', 'invalid_input',
    format('select public.record_transaction(gen_random_uuid(), %L, ''transfer'', ''2026-12-12'', 5, %L, %L, null)', h, pg_temp.s('da'), pg_temp.s('da')));
  perform pg_temp.expect_fail('VAL-07 cuenta de sistema', 'invalid_account',
    format('select public.record_transaction(gen_random_uuid(), %L, ''transfer'', ''2026-12-12'', 5, %L, %L, null)', h, pg_temp.s('da'), pg_temp.s('sab')));
  perform pg_temp.expect_fail('VAL-08 ingreso a tarjeta', 'invalid_account',
    format('select public.record_transaction(gen_random_uuid(), %L, ''income'', ''2026-12-12'', 5, %L, null, %L)', h, pg_temp.s('ta'), pg_temp.cat('Sueldo')));
  perform pg_temp.expect_fail('VAL-09 gasto sin categoría', 'invalid_category',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', 5, %L, null, null)', h, pg_temp.s('ea')));
  perform pg_temp.expect_fail('VAL-10 préstamo a sí misma', 'invalid_account',
    format('select public.record_transaction(gen_random_uuid(), %L, ''loan'', ''2026-12-12'', 5, %L, %L, null)', h, pg_temp.s('da'), pg_temp.s('ea')));
  perform pg_temp.expect_fail('VAL-11 aportación al revés', 'invalid_account',
    format('select public.record_transaction(gen_random_uuid(), %L, ''contribution'', ''2026-12-12'', 5, %L, %L, null)', h, pg_temp.s('cc'), pg_temp.s('ea')));
  perform pg_temp.expect_fail('VAL-12 fecha lejana', 'invalid_input',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2099-01-01'', 5, %L, null, %L)', h, pg_temp.s('ea'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-13 saldo inicial por captura', 'invalid_input',
    format('select public.record_transaction(gen_random_uuid(), %L, ''opening'', ''2026-12-12'', 5, %L, null, null)', h, pg_temp.s('ea')));
  perform pg_temp.expect_fail('SEC-20 escritura directa', '42501',
    format('insert into public.accounts (household_id, name, kind, owner_id, created_by) values (%L, ''x'', ''cash'', %L, null)', h, pg_temp.s('oa')));
end $$;

-- ---------------------------------------------------------------------
-- Edición, conflicto, anulación (D10) y propuestas (D2)
-- ---------------------------------------------------------------------
select set_config('t.tx', pg_temp.rec('expense', '2026-12-12', 100, pg_temp.s('ea'), null, pg_temp.cat('Hogar'), 'Focos')::text, true);
select set_config('t.req_edit', gen_random_uuid()::text, true);

do $$
declare v jsonb;
begin
  perform pg_temp.expect('EDIT antes', pg_temp.bal(pg_temp.s('ea')), 2400);
  v := public.update_transaction(pg_temp.s('req_edit'), pg_temp.s('tx'), 1, '2026-12-12', 150, pg_temp.s('ea'), null, pg_temp.cat('Hogar'), 'Focos LED');
  if (v -> 'result' ->> 'version')::int <> 2 then raise exception 'FALLA EDIT-01: %', v; end if;
  perform pg_temp.expect('EDIT-01 saldo', pg_temp.bal(pg_temp.s('ea')), 2350);
  -- IDEM-05: reintento de la edición sin falso conflicto
  v := public.update_transaction(pg_temp.s('req_edit'), pg_temp.s('tx'), 1, '2026-12-12', 150, pg_temp.s('ea'), null, pg_temp.cat('Hogar'), 'Focos LED');
  if v ->> 'status' <> 'replayed' then raise exception 'FALLA IDEM-05: %', v; end if;
  -- CONC-01: edición con versión vieja → conflicto
  perform pg_temp.expect_fail('CONC-01', 'conflict',
    format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-12'', 175, %L, null, %L)',
           pg_temp.s('tx'), pg_temp.s('ea'), pg_temp.cat('Hogar')));
  -- La edición deja historial
  if (select count(*) from public.audit_logs where table_name = 'transactions' and record_id = pg_temp.s('tx') and action = 'update') < 1 then
    raise exception 'FALLA EDIT-02: sin historial';
  end if;
  -- Cambiar de cuenta en la edición también recalcula
  v := public.update_transaction(gen_random_uuid(), pg_temp.s('tx'), 2, '2026-12-12', 150, pg_temp.s('da'), null, pg_temp.cat('Hogar'), 'Focos LED');
  perform pg_temp.expect('EDIT-03 EA', pg_temp.bal(pg_temp.s('ea')), 2500);
  perform pg_temp.expect('EDIT-03 DA', pg_temp.bal(pg_temp.s('da')), 10250);
  v := public.update_transaction(gen_random_uuid(), pg_temp.s('tx'), 3, '2026-12-12', 150, pg_temp.s('ea'), null, pg_temp.cat('Hogar'), 'Focos LED');
  raise notice 'OK EDIT-01..03, IDEM-05, CONC-01';
end $$;

-- B intenta editar el gasto de A → no puede; propone
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$ begin
  perform pg_temp.expect_fail('D2-01 editar lo ajeno', 'forbidden',
    format('select public.update_transaction(gen_random_uuid(), %L, 4, ''2026-12-12'', 120, %L, null, %L)',
           pg_temp.s('tx'), pg_temp.s('ea'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('D2-02 anular lo ajeno', 'forbidden',
    format('select public.void_transaction(gen_random_uuid(), %L, 4)', pg_temp.s('tx')));
end $$;

select set_config('t.prop1', (public.propose_correction(gen_random_uuid(), pg_temp.s('tx'), 'edit', '2026-12-12', 120,
                              pg_temp.s('ea'), null, pg_temp.cat('Hogar'), 'Focos', null, 'Fueron 120') -> 'result' ->> 'id'), true);

do $$ begin
  perform pg_temp.expect_fail('D2-03 una propuesta a la vez', 'proposal_pending',
    format('select public.propose_correction(gen_random_uuid(), %L, ''void'')', pg_temp.s('tx')));
  perform pg_temp.expect_fail('D2-04 resolver la propia', 'forbidden',
    format('select public.resolve_correction(gen_random_uuid(), %L, true)', pg_temp.s('prop1')));
  perform pg_temp.expect('D2 sin cambio aún', pg_temp.bal(pg_temp.s('ea')), 2350);
  raise notice 'OK D2-01..04';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$
declare v jsonb;
begin
  v := public.resolve_correction(gen_random_uuid(), pg_temp.s('prop1'), true, 'Gracias');
  perform pg_temp.expect('D2-05 corrección aplicada', pg_temp.bal(pg_temp.s('ea')), 2380);
  if (select status from public.correction_proposals where id = pg_temp.s('prop1')) <> 'accepted' then
    raise exception 'FALLA D2-05: estado de la propuesta';
  end if;
  if (select amount from public.transactions where id = pg_temp.s('tx')) <> 120 then
    raise exception 'FALLA D2-05: importe';
  end if;
  raise notice 'OK D2-05';
end $$;

-- Propuesta sobre una versión que luego cambia → conflicto al aceptar
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;
select set_config('t.prop2', (public.propose_correction(gen_random_uuid(), pg_temp.s('tx'), 'void', p_message => 'Lo puse dos veces')
                              -> 'result' ->> 'id'), true);

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$
declare v jsonb;
begin
  v := public.update_transaction(gen_random_uuid(), pg_temp.s('tx'), pg_temp.ver(pg_temp.s('tx')), '2026-12-12', 120,
                                 pg_temp.s('ea'), null, pg_temp.cat('Hogar'), 'Focos (revisado)');
  perform pg_temp.expect_fail('D2-06 propuesta desactualizada', 'conflict',
    format('select public.resolve_correction(gen_random_uuid(), %L, true)', pg_temp.s('prop2')));
  v := public.resolve_correction(gen_random_uuid(), pg_temp.s('prop2'), false, 'Ya lo revisé');
  if (select status from public.correction_proposals where id = pg_temp.s('prop2')) <> 'rejected' then
    raise exception 'FALLA D2-07: rechazo';
  end if;
  -- Anular (también es el "Deshacer"): el saldo vuelve
  v := public.void_transaction(gen_random_uuid(), pg_temp.s('tx'), pg_temp.ver(pg_temp.s('tx')), 'Deshacer');
  perform pg_temp.expect('VOID-01 saldo', pg_temp.bal(pg_temp.s('ea')), 2500);
  perform pg_temp.expect_fail('VOID-02 editar anulado', 'transaction_void',
    format('select public.update_transaction(gen_random_uuid(), %L, %s, ''2026-12-12'', 1, %L, null, %L)',
           pg_temp.s('tx'), pg_temp.ver(pg_temp.s('tx')), pg_temp.s('ea'), pg_temp.cat('Hogar')));
  -- Nada se borra: el movimiento anulado sigue en el historial
  if (select count(*) from public.transactions where id = pg_temp.s('tx') and status = 'void') <> 1 then
    raise exception 'FALLA VOID-03: el movimiento desapareció';
  end if;
  raise notice 'OK D2-06, D2-07, VOID-01..03';
end $$;

-- Edición de un saldo inicial (en lenguaje cotidiano) y de un préstamo de dos personas
do $$
declare
  v jsonb;
  v_open uuid := (select id from public.transactions where account_id = pg_temp.s('ea') and type = 'opening_balance');
begin
  v := public.update_transaction(gen_random_uuid(), v_open, pg_temp.ver(v_open), '2026-12-01', 1100, pg_temp.s('ea'));
  perform pg_temp.expect('OPEN-01 EA', pg_temp.bal(pg_temp.s('ea')), 2600);
  v := public.update_transaction(gen_random_uuid(), v_open, pg_temp.ver(v_open), '2026-12-01', 1000, pg_temp.s('ea'));
  perform pg_temp.expect('OPEN-01 EA', pg_temp.bal(pg_temp.s('ea')), 2500);
  -- A participa en el pago de B (Op11) y puede corregirlo (D2: persona titular involucrada)
  v := public.update_transaction(gen_random_uuid(), pg_temp.s('op11'), pg_temp.ver(pg_temp.s('op11')), '2026-12-11', 1500,
                                 pg_temp.s('db'), pg_temp.s('da'));
  perform pg_temp.expect('OPEN-02 SAB', pg_temp.bal(pg_temp.s('sab')), 6500);
  v := public.update_transaction(gen_random_uuid(), pg_temp.s('op11'), pg_temp.ver(pg_temp.s('op11')), '2026-12-11', 1000,
                                 pg_temp.s('db'), pg_temp.s('da'));
  perform pg_temp.expect('OPEN-02 SAB', pg_temp.bal(pg_temp.s('sab')), 7000);
  raise notice 'OK OPEN-01, OPEN-02';
end $$;

-- ---------------------------------------------------------------------
-- Cuentas: archivar, categorías
-- ---------------------------------------------------------------------
select set_config('t.tmp', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'cash', 'Alcancía', 0)
                            -> 'result' ->> 'account_id'), true);

do $$
declare
  v jsonb;
  v_cat uuid;
begin
  perform pg_temp.expect_fail('ARCH-01 con saldo', 'account_not_empty',
    format('select public.set_account_archived(gen_random_uuid(), %L, 1, true)', pg_temp.s('ea')));
  v := public.set_account_archived(gen_random_uuid(), pg_temp.s('tmp'), 1, true);
  perform pg_temp.expect_fail('ARCH-02 capturar en archivada', 'account_archived',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', 5, %L, null, %L)',
           pg_temp.s('h1'), pg_temp.s('tmp'), pg_temp.cat('Hogar')));

  v := public.create_category(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Café');
  v_cat := (v -> 'result' ->> 'id')::uuid;
  perform pg_temp.expect_fail('CAT-03 repetida', 'duplicate_name',
    format('select public.create_category(gen_random_uuid(), %L, ''expense'', ''café'')', pg_temp.s('h1')));
  perform pg_temp.expect_fail('CAT-04 sistema intocable', 'forbidden',
    format('select public.update_category(gen_random_uuid(), %L, 1, ''Otro'')',
           (select id from public.categories where household_id = pg_temp.s('h1') and system_key = 'opening_balance')));
  v := public.update_category(gen_random_uuid(), v_cat, 1, 'Café', null, null, true);
  perform pg_temp.expect_fail('CAT-05 capturar con archivada', 'invalid_category',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', 5, %L, null, %L)',
           pg_temp.s('h1'), pg_temp.s('ea'), v_cat));
  raise notice 'OK ARCH-01, ARCH-02, CAT-03..05';
end $$;

-- ---------------------------------------------------------------------
-- Aislamiento: X (otro espacio) no ve ni toca nada de H1
-- ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.x'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$ begin
  if (select count(*) from public.accounts where household_id = pg_temp.s('h1')) <> 0
     or (select count(*) from public.transactions where household_id = pg_temp.s('h1')) <> 0
     or (select count(*) from public.transaction_entries where household_id = pg_temp.s('h1')) <> 0
     or (select count(*) from public.categories where household_id = pg_temp.s('h1')) <> 0
     or (select count(*) from public.account_balances where household_id = pg_temp.s('h1')) <> 0
     or (select count(*) from public.owner_totals where household_id = pg_temp.s('h1')) <> 0
     or (select count(*) from public.correction_proposals where household_id = pg_temp.s('h1')) <> 0 then
    raise exception 'FALLA SEC-21: X ve datos de H1';
  end if;
  if (select count(*) from public.shared_savings_history(pg_temp.s('h1'), 1) h where h.closing_balance <> 0) <> 0 then
    raise exception 'FALLA SEC-22: X ve el historial del ahorro común de H1';
  end if;
  perform pg_temp.expect_fail('SEC-23 capturar en otro espacio', 'not_found',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', 5, %L, null, %L)',
           pg_temp.s('h1'), pg_temp.s('ea'), gen_random_uuid()));
  perform pg_temp.expect_fail('SEC-24 editar en otro espacio', 'not_found',
    format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-12'', 5, %L)', pg_temp.s('op5'), pg_temp.s('ea')));
  -- Desde su propio espacio, X no puede usar cuentas de H1
  perform pg_temp.expect_fail('SEC-25 cuenta de otro espacio', 'not_found',
    format('select public.record_transaction(gen_random_uuid(), %L, ''expense'', ''2026-12-12'', 5, %L, null, %L)',
           pg_temp.s('h2'), pg_temp.s('ea'),
           (select id from public.categories where household_id = pg_temp.s('h2') and name = 'Hogar')));
  raise notice 'OK SEC-21..25';
end $$;

reset role;
do $$ begin
  if exists (select 1 from private.check_ledger_invariants(pg_temp.s('h1'))) then
    raise exception 'FALLA INV final';
  end if;
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
