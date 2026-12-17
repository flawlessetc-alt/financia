-- =====================================================================
-- FINANCIA · Pruebas de la entrega 3A (deudas con capital e intereses)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   DA (débito de A) 20,000 el 1 dic.
--   PA: préstamo de A con "Banco Uno": debe 50,000 al 1 dic; original 60,000;
--   tasa 24 % anual; pago mensual de 3,000 desde el 10 dic, con DA.
--   Interés sugerido: 50,000 × 24 % / 12 = 1,000.
--   Pago del 10 dic: 3,000 = 2,000 capital + 1,000 intereses
--     → PA debe 48,000; DA 17,000; gasto "Intereses y comisiones" 1,000.
--   EX: A le debe 5,000 a "Tío Pepe" (deuda externa, sin calendario).
--   PC: préstamo del fondo común de 10,000; cuenta común CC con 5,000.
-- =====================================================================

begin;

-- Fecha fija: "hoy" = 16-dic-2026 solo dentro de esta transacción.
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

create function pg_temp.cat(p_name text) returns uuid language sql stable as $$
  select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.name = p_name and c.archived_at is null;
$$;

create function pg_temp.as_user(p_user text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', current_setting('t.' || p_user), 'role', 'authenticated')::text, true);
end $$;

create function pg_temp.ver(p_tx uuid) returns integer language sql stable as $$
  select t.version from public.transactions t where t.id = p_tx;
$$;

-- Deuda dentro del resumen (lo pide el usuario actual).
create function pg_temp.debt(p_debt uuid) returns jsonb language sql as $$
  select d from jsonb_array_elements(public.debts_overview(pg_temp.s('h1')) -> 'debts') d
  where (d ->> 'id')::uuid = p_debt;
$$;

create function pg_temp.occ_ver(p_debt uuid, p_due date) returns integer language sql as $$
  select coalesce((select o.version from public.scheduled_occurrences o
                   join public.scheduled_items i on i.id = o.scheduled_item_id
                   join public.debts d on d.account_id = i.to_account_id
                   where d.id = p_debt and o.due_date = p_due and i.archived_at is null), 0);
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
    and p.proname in ('debt_link_ok', 'check_debt_link', 'occurrence_tx_ok', 'check_debt_invariants',
                      'validate_debt_fields', 'insert_debt_schedule')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03d: auxiliares expuestos: %', v_bad; end if;

  if has_table_privilege('authenticated', 'public.debts', 'insert')
     or has_table_privilege('authenticated', 'public.debts', 'update')
     or has_table_privilege('authenticated', 'public.debts', 'delete') then
    raise exception 'FALLA SEC-04: escritura directa en debts';
  end if;
  raise notice 'OK SEC-01..04 (3A)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba3a.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba3a.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba3a.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 3A') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('f', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba3a.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 3A') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.oc', (select o.id::text from public.economic_owners o
                           where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true);

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 20000, '2026-12-01') -> 'result' ->> 'account_id'), true);
select set_config('t.cc', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oc'), 'savings', 'Cuenta común', 5000, '2026-12-01') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 8000, '2026-12-01') -> 'result' ->> 'account_id'), true);

-- ---------------------------------------------------------------------
-- DEU-01: alta de un préstamo con calendario
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.rq1', gen_random_uuid()::text, true);
select set_config('t.r1', public.create_debt(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('oa'), 'loan', 'Préstamo auto', 50000,
  '2026-12-01', 'Banco Uno', 60000, 24, '2026-06-01', '2028-06-01', 3000, 'monthly', '2026-12-10', pg_temp.s('da'), null)::text, true);
select set_config('t.pa_debt', current_setting('t.r1')::jsonb -> 'result' ->> 'debt_id', true),
       set_config('t.pa', current_setting('t.r1')::jsonb -> 'result' ->> 'account_id', true);

do $$
declare v jsonb := pg_temp.debt(pg_temp.s('pa_debt'));
begin
  perform pg_temp.expect('DEU-01 saldo de la cuenta', pg_temp.bal(pg_temp.s('pa')), -50000);
  perform pg_temp.expect('DEU-01 debe', (v ->> 'owed')::numeric, 50000);
  perform pg_temp.expect_text('DEU-01 acreedor', v ->> 'creditor', 'Banco Uno');
  perform pg_temp.expect('DEU-01 original', (v ->> 'original_amount')::numeric, 60000);
  perform pg_temp.expect_text('DEU-01 atrasada (10 dic sin pagar)', v ->> 'status', 'overdue');
  perform pg_temp.expect('DEU-01 vencido', (v ->> 'overdue_amount')::numeric, 3000);
  perform pg_temp.expect_text('DEU-01 próximo pago', v -> 'next_payment' ->> 'due_date', '2026-12-10');
  perform pg_temp.expect('DEU-01 interés sugerido', (v ->> 'suggested_interest')::numeric, 1000);
  perform pg_temp.expect_text('DEU-01 calendario hasta el vencimiento', v -> 'schedule' ->> 'ends_on', '2028-06-01');
  perform pg_temp.expect('DEU-01 total que debes', (public.debts_overview(pg_temp.s('h1')) ->> 'total_owed')::numeric, 50000);
  -- Reintento: misma respuesta, una sola deuda
  perform pg_temp.expect_text('DEU-01 reintento',
    public.create_debt(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('oa'), 'loan', 'Préstamo auto', 50000,
      '2026-12-01', 'Banco Uno', 60000, 24, '2026-06-01', '2028-06-01', 3000, 'monthly', '2026-12-10', pg_temp.s('da'), null) ->> 'status',
    'replayed');
  perform pg_temp.expect('DEU-01 sin duplicado', (select count(*) from public.debts), 1);
  raise notice 'OK DEU-01';
end $$;

-- ---------------------------------------------------------------------
-- DEU-02: pago del 10 dic con capital e intereses (D35)
-- ---------------------------------------------------------------------
select set_config('t.rq2', gen_random_uuid()::text, true);
select set_config('t.p1', public.pay_debt(pg_temp.s('rq2'), pg_temp.s('pa_debt'), '2026-12-10', pg_temp.s('da'), 3000, 1000,
                                          '2026-12-10', 0, false, null)::text, true);
do $$
declare
  r jsonb := current_setting('t.p1')::jsonb -> 'result';
  v jsonb := pg_temp.debt(pg_temp.s('pa_debt'));
  v_cap public.transactions;
  v_int public.transactions;
begin
  select * into v_cap from public.transactions t where t.id = (r ->> 'capital_transaction_id')::uuid;
  select * into v_int from public.transactions t where t.id = (r ->> 'interest_transaction_id')::uuid;
  perform pg_temp.expect_text('DEU-02 tipo del capital', v_cap.type, 'loan_payment');
  perform pg_temp.expect('DEU-02 capital', v_cap.amount, 2000);
  perform pg_temp.expect_text('DEU-02 tipo de intereses', v_int.type, 'expense');
  perform pg_temp.expect('DEU-02 intereses', v_int.amount, 1000);
  if v_int.category_id <> (select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.system_key = 'interest_fees') then
    raise exception 'FALLA DEU-02 categoría de intereses';
  end if;
  if v_cap.debt_payment_group <> v_int.debt_payment_group then raise exception 'FALLA DEU-02 grupo'; end if;
  perform pg_temp.expect('DEU-02 deuda', pg_temp.bal(pg_temp.s('pa')), -48000);
  perform pg_temp.expect('DEU-02 débito', pg_temp.bal(pg_temp.s('da')), 17000);
  perform pg_temp.expect_text('DEU-02 fecha confirmada', r ->> 'status', 'confirmed');
  perform pg_temp.expect_text('DEU-02 al corriente', v ->> 'status', 'active');
  perform pg_temp.expect('DEU-02 capital pagado', (v ->> 'capital_paid')::numeric, 2000);
  perform pg_temp.expect('DEU-02 intereses pagados', (v ->> 'interest_paid')::numeric, 1000);
  perform pg_temp.expect('DEU-02 pagos', (v ->> 'payments_count')::numeric, 1);
  perform pg_temp.expect_text('DEU-02 siguiente', v -> 'next_payment' ->> 'due_date', '2027-01-10');
  perform pg_temp.expect('DEU-02 sugerido con el saldo nuevo', (v ->> 'suggested_interest')::numeric, 960);
  -- Lista de pagos
  perform pg_temp.expect('DEU-02 historial total', (select p.total from public.debt_payments(pg_temp.s('pa_debt')) p), 3000);
  perform pg_temp.expect_text('DEU-02 historial fecha del calendario',
    (select p.due_date::text from public.debt_payments(pg_temp.s('pa_debt')) p), '2026-12-10');
  -- IDEM: reintento sin duplicar
  perform pg_temp.expect_text('DEU-02 reintento',
    public.pay_debt(pg_temp.s('rq2'), pg_temp.s('pa_debt'), '2026-12-10', pg_temp.s('da'), 3000, 1000, '2026-12-10', 0, false, null) ->> 'status',
    'replayed');
  perform pg_temp.expect('DEU-02 sin duplicado', (select count(*) from public.transactions t where t.debt_id = pg_temp.s('pa_debt')), 2);
  raise notice 'OK DEU-02';
end $$;

-- ---------------------------------------------------------------------
-- DEU-03: el próximo pago es compromiso en la planeación
-- ---------------------------------------------------------------------
do $$
declare v jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2027-01-08');
begin
  perform pg_temp.expect('DEU-03 comprometido', (v ->> 'committed')::numeric, 3000);
  perform pg_temp.expect('DEU-03 deudas', (v ->> 'debts')::numeric, 48000);
  if not exists (select 1 from jsonb_array_elements(v -> 'items') i
                 where i ->> 'purpose' = 'debt_payment' and i ->> 'due_date' = '2027-01-10') then
    raise exception 'FALLA DEU-03 el pago no aparece en el disponible';
  end if;
  perform pg_temp.expect('DEU-03 en la planeación',
    (select count(*) from public.planned_occurrences(pg_temp.s('h1'), '2027-01-01', '2027-01-31', '2027-01-08') p
     where p.purpose = 'debt_payment' and p.pending_amount = 3000), 1);
  raise notice 'OK DEU-03';
end $$;

-- ---------------------------------------------------------------------
-- DEU-04: validaciones
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('DEU-04 intereses mayores al total', 'invalid_input',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 100, 150)', pg_temp.s('pa_debt'), pg_temp.s('da')));
select pg_temp.expect_fail('DEU-04 total cero', 'invalid_input',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 0)', pg_temp.s('pa_debt'), pg_temp.s('da')));
select pg_temp.expect_fail('DEU-04 tres decimales', 'invalid_input',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 10.001)', pg_temp.s('pa_debt'), pg_temp.s('da')));
select pg_temp.expect_fail('DEU-04 desde la cuenta de otra persona', 'invalid_account',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 100)', pg_temp.s('pa_debt'), pg_temp.s('db')));
select pg_temp.expect_fail('DEU-04 fecha ya confirmada', 'occurrence_closed',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 100, 0, ''2026-12-10'', %s)',
         pg_temp.s('pa_debt'), pg_temp.s('da'), pg_temp.occ_ver(pg_temp.s('pa_debt'), '2026-12-10')));
select pg_temp.expect_fail('DEU-04 fecha fuera del calendario', 'not_found',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 100, 0, ''2027-01-11'', 0)', pg_temp.s('pa_debt'), pg_temp.s('da')));
select pg_temp.expect_fail('DEU-04 versión sin fecha', 'invalid_input',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 100, 0, null, 0)', pg_temp.s('pa_debt'), pg_temp.s('da')));
select pg_temp.expect_fail('DEU-04 confirmar como programado normal', 'invalid_input',
  format('select public.confirm_occurrence(gen_random_uuid(), %L, ''2027-01-10'', 0, 3000, ''2026-12-15'', %L)',
         (select i.id from public.scheduled_items i where i.purpose = 'debt_payment' and i.to_account_id = pg_temp.s('pa')), pg_temp.s('da')));
select pg_temp.expect_fail('DEU-04 tipo de cuenta', 'invalid_input',
  format('select public.create_debt(gen_random_uuid(), %L, %L, ''checking'', ''x'', 100)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('DEU-04 calendario a medias', 'invalid_input',
  format('select public.create_debt(gen_random_uuid(), %L, %L, ''loan'', ''x'', 100, null, null, null, null, null, null, 50)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('DEU-04 vencimiento antes de contratar', 'invalid_input',
  format('select public.create_debt(gen_random_uuid(), %L, %L, ''loan'', ''x'', 100, null, null, null, null, ''2026-01-01'', ''2025-01-01'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('DEU-04 deuda externa sin acreedor', 'invalid_input',
  format('select public.create_debt(gen_random_uuid(), %L, %L, ''external_balance'', ''x'', 100)', pg_temp.s('h1'), pg_temp.s('oa')));

-- ---------------------------------------------------------------------
-- DEU-05: pago parcial y anulación del pago completo
-- ---------------------------------------------------------------------
select set_config('t.p2', public.pay_debt(gen_random_uuid(), pg_temp.s('pa_debt'), '2026-12-15', pg_temp.s('da'), 1500, 500,
                                          '2027-01-10', 0, false, 'Adelanto')::text, true);
do $$
declare r jsonb := current_setting('t.p2')::jsonb -> 'result';
begin
  perform pg_temp.expect_text('DEU-05 parcial', r ->> 'status', 'partial');
  perform pg_temp.expect('DEU-05 falta', (r ->> 'pending_amount')::numeric, 1500);
  perform pg_temp.expect('DEU-05 deuda', pg_temp.bal(pg_temp.s('pa')), -47000);
  perform pg_temp.expect('DEU-05 sigue vencido nada', (pg_temp.debt(pg_temp.s('pa_debt')) ->> 'overdue_count')::numeric, 0);
end $$;

select set_config('t.rqv', gen_random_uuid()::text, true);
do $$
declare r jsonb;
begin
  r := public.void_debt_payment(pg_temp.s('rqv'), (current_setting('t.p2')::jsonb -> 'result' ->> 'payment_group')::uuid, 'Error de captura');
  perform pg_temp.expect('DEU-05 anulados', (r -> 'result' ->> 'voided')::numeric, 2);
  perform pg_temp.expect('DEU-05 deuda de vuelta', pg_temp.bal(pg_temp.s('pa')), -48000);
  perform pg_temp.expect('DEU-05 débito de vuelta', pg_temp.bal(pg_temp.s('da')), 17000);
  perform pg_temp.expect_text('DEU-05 fecha pendiente otra vez', pg_temp.debt(pg_temp.s('pa_debt')) -> 'next_payment' ->> 'status', 'pending');
  perform pg_temp.expect('DEU-05 pendiente completo', (pg_temp.debt(pg_temp.s('pa_debt')) -> 'next_payment' ->> 'pending_amount')::numeric, 3000);
  perform pg_temp.expect_text('DEU-05 historial anulado',
    (select p.status from public.debt_payments(pg_temp.s('pa_debt')) p
     where p.payment_group = (current_setting('t.p2')::jsonb -> 'result' ->> 'payment_group')::uuid), 'void');
  perform pg_temp.expect_text('DEU-05 reintento',
    public.void_debt_payment(pg_temp.s('rqv'), (current_setting('t.p2')::jsonb -> 'result' ->> 'payment_group')::uuid, 'Error de captura') ->> 'status',
    'replayed');
  raise notice 'OK DEU-05';
end $$;
select pg_temp.expect_fail('DEU-05 anular otra vez', 'transaction_void',
  format('select public.void_debt_payment(gen_random_uuid(), %L)', current_setting('t.p2')::jsonb -> 'result' ->> 'payment_group'));

-- ---------------------------------------------------------------------
-- DEU-06: editar una parte del pago
-- ---------------------------------------------------------------------
select set_config('t.cap1', current_setting('t.p1')::jsonb -> 'result' ->> 'capital_transaction_id', true),
       set_config('t.int1', current_setting('t.p1')::jsonb -> 'result' ->> 'interest_transaction_id', true);
select pg_temp.expect_fail('DEU-06 intereses a otra categoría', 'debt_linked',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-10'', 1000, %L, null, %L)',
         pg_temp.s('int1'), pg_temp.s('da'), pg_temp.cat('Otros gastos')));
do $$
begin
  -- Corregir el desglose: capital 2,100 (el banco cobró 1,000 de intereses y 2,100 de capital)
  perform public.update_transaction(gen_random_uuid(), pg_temp.s('cap1'), 1, '2026-12-10', 2100, pg_temp.s('da'), pg_temp.s('pa'));
  perform pg_temp.expect('DEU-06 deuda con el capital corregido', pg_temp.bal(pg_temp.s('pa')), -47900);
  perform pg_temp.expect('DEU-06 capital pagado', (pg_temp.debt(pg_temp.s('pa_debt')) ->> 'capital_paid')::numeric, 2100);
  raise notice 'OK DEU-06';
end $$;

-- ---------------------------------------------------------------------
-- DEU-07: "Anular y reemplazar" (2D) conserva el enlace con la deuda
-- ---------------------------------------------------------------------
do $$
declare
  r jsonb;
  v_new public.transactions;
  v_old public.transactions;
begin
  select * into v_old from public.transactions t where t.id = pg_temp.s('cap1');
  r := public.replace_transaction(gen_random_uuid(), pg_temp.s('cap1'), v_old.version, '2026-12-10', 2000,
                                  pg_temp.s('da'), pg_temp.s('pa'), null, null, null, 'Corrección');
  select * into v_new from public.transactions t where t.id = (r -> 'result' ->> 'id')::uuid;
  perform set_config('t.cap2', v_new.id::text, true);
  if v_new.debt_id is distinct from v_old.debt_id or v_new.debt_payment_group is distinct from v_old.debt_payment_group
     or v_new.scheduled_occurrence_id is distinct from v_old.scheduled_occurrence_id then
    raise exception 'FALLA DEU-07 el reemplazo perdió el enlace';
  end if;
  perform pg_temp.expect('DEU-07 deuda', pg_temp.bal(pg_temp.s('pa')), -48000);
  perform pg_temp.expect('DEU-07 capital pagado', (pg_temp.debt(pg_temp.s('pa_debt')) ->> 'capital_paid')::numeric, 2000);
  perform pg_temp.expect('DEU-07 pago sigue contando', (pg_temp.debt(pg_temp.s('pa_debt')) ->> 'payments_count')::numeric, 1);
  perform pg_temp.expect('DEU-07 fecha sigue confirmada',
    (select count(*) from public.planned_occurrences(pg_temp.s('h1'), '2026-12-10', '2026-12-10', '2026-12-16') p
     where p.purpose = 'debt_payment' and p.status = 'confirmed'), 1);
  raise notice 'OK DEU-07';
end $$;

-- ---------------------------------------------------------------------
-- DEU-08: calendario editable con las funciones de la planeación
-- ---------------------------------------------------------------------
do $$
declare v_item public.scheduled_items;
begin
  select * into v_item from public.scheduled_items i where i.purpose = 'debt_payment' and i.to_account_id = pg_temp.s('pa');
  perform public.update_scheduled_item(gen_random_uuid(), v_item.id, v_item.version, v_item.title, 3200, v_item.ends_on,
                                       false, pg_temp.s('da'), pg_temp.s('pa'), null, null);
  perform pg_temp.expect('DEU-08 importe nuevo', (pg_temp.debt(pg_temp.s('pa_debt')) -> 'schedule' ->> 'expected_amount')::numeric, 3200);
  raise notice 'OK DEU-08';
end $$;
select pg_temp.expect_fail('DEU-08 cambiar de deuda', 'invalid_input',
  format('select public.update_scheduled_item(gen_random_uuid(), %L, 2, ''x'', 3200, null, false, %L, %L, null, null)',
         (select i.id from public.scheduled_items i where i.purpose = 'debt_payment' and i.to_account_id = pg_temp.s('pa')),
         pg_temp.s('da'), pg_temp.s('cc')));
select pg_temp.expect_fail('DEU-08 segundo calendario', 'invalid_input',
  format('select public.create_debt_schedule(gen_random_uuid(), %L, 100, ''monthly'', ''2026-12-20'')', pg_temp.s('pa_debt')));
select pg_temp.expect_fail('DEU-08 aportación desde el formulario normal', 'invalid_input',
  format('select public.create_scheduled_item(gen_random_uuid(), %L, ''debt_payment'', ''x'', %L, 100, ''monthly'', ''2026-12-20'', null, false, null, %L)',
         pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('pa')));

-- ---------------------------------------------------------------------
-- DEU-09: deuda con alguien fuera del espacio
-- ---------------------------------------------------------------------
select set_config('t.r9', public.create_debt(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'external_balance', 'Tío Pepe', 5000,
  '2026-12-01', 'Tío Pepe')::text, true);
select set_config('t.ex_debt', current_setting('t.r9')::jsonb -> 'result' ->> 'debt_id', true),
       set_config('t.ex', current_setting('t.r9')::jsonb -> 'result' ->> 'account_id', true);
do $$
declare
  r jsonb;
  v jsonb;
begin
  perform pg_temp.expect('DEU-09 saldo', pg_temp.bal(pg_temp.s('ex')), -5000);
  if not exists (select 1 from public.counterparties c join public.accounts a on a.counterparty_id = c.id
                 where a.id = pg_temp.s('ex') and c.name = 'Tío Pepe') then
    raise exception 'FALLA DEU-09 contraparte';
  end if;
  r := public.pay_debt(gen_random_uuid(), pg_temp.s('ex_debt'), '2026-12-14', pg_temp.s('da'), 1000);
  perform set_config('t.excap', r -> 'result' ->> 'capital_transaction_id', true);
  perform pg_temp.expect_text('DEU-09 tipo', (select t.type from public.transactions t where t.id = (r -> 'result' ->> 'capital_transaction_id')::uuid), 'transfer');
  if r -> 'result' ->> 'interest_transaction_id' is not null then raise exception 'FALLA DEU-09 intereses sin pedirlos'; end if;
  v := pg_temp.debt(pg_temp.s('ex_debt'));
  perform pg_temp.expect('DEU-09 debe', (v ->> 'owed')::numeric, 4000);
  perform pg_temp.expect_text('DEU-09 sin calendario', v ->> 'status', 'active');
  if v -> 'schedule' <> 'null'::jsonb then raise exception 'FALLA DEU-09 calendario inesperado'; end if;
  perform pg_temp.expect('DEU-09 lo que debes en el disponible',
    (public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa')) ->> 'payable')::numeric, 4000);
  -- Una segunda deuda con la misma persona reutiliza la contraparte
  perform public.create_debt(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'external_balance', 'Tío Pepe (2)', 300, '2026-12-01', 'tío pepe');
  perform pg_temp.expect('DEU-09 una contraparte', (select count(*) from public.counterparties c where c.household_id = pg_temp.s('h1')), 1);
  raise notice 'OK DEU-09';
end $$;

-- ---------------------------------------------------------------------
-- DEU-10: datos de deuda para un préstamo que ya existía
-- ---------------------------------------------------------------------
select set_config('t.pn', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'loan', 'Crédito nómina', 8000, '2026-12-01') -> 'result' ->> 'account_id'), true);
select set_config('t.pn_debt', public.save_debt(gen_random_uuid(), pg_temp.s('pn'), 0, 'Banco Dos', null, 30) -> 'result' ->> 'debt_id', true);
select pg_temp.expect_fail('DEU-06 pago del calendario a otra deuda', 'invalid_account',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-10'', 2000, %L, %L)',
         pg_temp.s('cap2'), pg_temp.s('da'), pg_temp.s('pn')));
select pg_temp.expect_fail('DEU-06 capital a otra deuda', 'debt_linked',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-14'', 1000, %L, %L)',
         pg_temp.s('excap'), pg_temp.s('da'), pg_temp.s('pn')));
select pg_temp.expect_fail('DEU-10 agregar dos veces', 'debt_exists',
  format('select public.save_debt(gen_random_uuid(), %L, 0, ''Banco Dos'')', pg_temp.s('pn')));
select pg_temp.expect_fail('DEU-10 versión vieja', 'conflict',
  format('select public.save_debt(gen_random_uuid(), %L, 5, ''Banco Dos'')', pg_temp.s('pn')));
select pg_temp.expect_fail('DEU-10 cuenta de débito', 'invalid_account',
  format('select public.save_debt(gen_random_uuid(), %L, 0)', pg_temp.s('da')));
do $$
declare v jsonb;
begin
  perform public.save_debt(gen_random_uuid(), pg_temp.s('pn'), 1, 'Banco Dos', 10000, 30, '2026-01-15', '2027-12-15', 'Descuento por nómina');
  perform public.create_debt_schedule(gen_random_uuid(), pg_temp.s('pn_debt'), null, 'biweekly', '2026-12-20');
  v := pg_temp.debt(pg_temp.s('pn_debt'));
  perform pg_temp.expect('DEU-10 versión', (v ->> 'version')::numeric, 2);
  perform pg_temp.expect('DEU-10 original', (v ->> 'original_amount')::numeric, 10000);
  if v -> 'schedule' ->> 'expected_amount' is not null then raise exception 'FALLA DEU-10 importe por definir'; end if;
  -- Interés sugerido catorcenal: 8,000 × 30 % / 26 = 92.31
  perform pg_temp.expect('DEU-10 sugerido', (v ->> 'suggested_interest')::numeric, 92.31);
  -- "Por definir" no compromete dinero (D23)
  perform pg_temp.expect('DEU-10 sin compromiso',
    (public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2026-12-16') ->> 'committed')::numeric, 0);
  raise notice 'OK DEU-10';
end $$;

-- ---------------------------------------------------------------------
-- DEU-11: deuda del fondo común (cualquiera de las dos la paga)
-- ---------------------------------------------------------------------
select set_config('t.pc_debt', public.create_debt(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oc'), 'loan', 'Préstamo casa', 10000, '2026-12-01', 'Banco Tres') -> 'result' ->> 'debt_id', true);
select set_config('t.pc', (select d.account_id::text from public.debts d where d.id = pg_temp.s('pc_debt')), true);
select public.pay_debt(gen_random_uuid(), pg_temp.s('pc_debt'), '2026-12-14', pg_temp.s('cc'), 500);

reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$
begin
  perform public.pay_debt(gen_random_uuid(), pg_temp.s('pc_debt'), '2026-12-15', pg_temp.s('cc'), 100);
  perform pg_temp.expect('DEU-11 deuda común', pg_temp.bal(pg_temp.s('pc')), -9400);
  perform pg_temp.expect('DEU-11 cuenta común', pg_temp.bal(pg_temp.s('cc')), 4400);
  raise notice 'OK DEU-11';
end $$;

-- ---------------------------------------------------------------------
-- SEC-53..: permisos y aislamiento
-- ---------------------------------------------------------------------
do $$
begin
  -- B ve las deudas del espacio (D1) pero no actúa por A
  perform pg_temp.expect('SEC-53 B ve las deudas', (select count(*) from public.debts), 5);
  perform pg_temp.expect('SEC-53 B ve el resumen', jsonb_array_length(public.debts_overview(pg_temp.s('h1')) -> 'debts'), 5);
  raise notice 'OK SEC-53';
end $$;
select pg_temp.expect_fail('SEC-54 B paga la deuda de A desde la cuenta de A', 'forbidden',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 100)', pg_temp.s('pa_debt'), pg_temp.s('da')));
select pg_temp.expect_fail('SEC-55 B cambia los datos de la deuda de A', 'forbidden',
  format('select public.save_debt(gen_random_uuid(), %L, 1, ''Otro'')', pg_temp.s('pa')));
select pg_temp.expect_fail('SEC-56 B anula un pago de A', 'forbidden',
  format('select public.void_debt_payment(gen_random_uuid(), %L)', current_setting('t.p1')::jsonb -> 'result' ->> 'payment_group'));
select pg_temp.expect_fail('SEC-57 B crea una deuda a nombre de A', 'forbidden',
  format('select public.create_debt(gen_random_uuid(), %L, %L, ''loan'', ''x'', 100)', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-58 escritura directa', '42501',
  format('update public.debts set creditor = ''x'' where id = %L', pg_temp.s('pa_debt')));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
do $$
begin
  perform pg_temp.expect('SEC-59 X no ve deudas ajenas', (select count(*) from public.debts), 0);
  raise notice 'OK SEC-59';
end $$;
select pg_temp.expect_fail('SEC-60 resumen ajeno', 'not_found',
  format('select public.debts_overview(%L)', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-61 pagos ajenos', 'not_found',
  format('select * from public.debt_payments(%L)', pg_temp.s('pa_debt')));
select pg_temp.expect_fail('SEC-62 pagar deuda ajena', 'not_found',
  format('select public.pay_debt(gen_random_uuid(), %L, ''2026-12-15'', %L, 100)', pg_temp.s('pa_debt'), pg_temp.s('da')));
select pg_temp.expect_fail('SEC-63 datos de deuda ajena', 'not_found',
  format('select public.save_debt(gen_random_uuid(), %L, 1)', pg_temp.s('pa')));
select pg_temp.expect_fail('SEC-64 anular pago ajeno', 'not_found',
  format('select public.void_debt_payment(gen_random_uuid(), %L)', current_setting('t.p1')::jsonb -> 'result' ->> 'payment_group'));
select pg_temp.expect_fail('SEC-65 calendario ajeno', 'not_found',
  format('select public.create_debt_schedule(gen_random_uuid(), %L, 100, ''monthly'', ''2026-12-20'')', pg_temp.s('pn_debt')));

-- ---------------------------------------------------------------------
-- Invariantes y auditoría
-- ---------------------------------------------------------------------
reset role;
do $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV libro: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_planning_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-7: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_debt_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-9: %', v_bad; end if;
  if not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'debts') then
    raise exception 'FALLA AUD 3A';
  end if;
  raise notice 'OK invariantes y auditoría (3A)';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
