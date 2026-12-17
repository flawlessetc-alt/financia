-- =====================================================================
-- FINANCIA · Pruebas de la entrega 2C (tarjetas de crédito y MSI)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (G.4): tarjeta TA de A, corte el día 5, fecha límite 20 días
-- después, límite de crédito 30,000, dada de alta el 6 de diciembre de 2026
-- sin saldo. "Hoy" se fija con p_as_of en cada comprobación.
--   20 dic  súper 1,200 con TA          28 dic  pago a TA 1,200
--   30 dic  A le presta 5,000 a B con TA (disposición)
--    7 ene  pantalla 6,000 a 6 MSI       20 ene  compra regular 800
--   20 ene  pago 2,000                   22 ene  pago 4,000
--   10 feb  pago 3,000 (más de lo que se debe por ciclo, D29)
-- Otras tarjetas: TA2 de A (corte 15, límite el día 5) para TC-09 y cortes
-- desplazados; TB de B con un MSI que ya existía (TC-10); TC31 (corte 31,
-- TC-12).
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

create function pg_temp.n(p_json jsonb, p_key text) returns numeric language sql immutable as $$
  select (p_json ->> p_key)::numeric;
$$;

create function pg_temp.as_user(p_user text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', current_setting('t.' || p_user), 'role', 'authenticated')::text, true);
end $$;

-- Movimiento como el usuario actual; devuelve su id.
create function pg_temp.rec(p_kind text, p_date date, p_amount numeric, p_account uuid, p_to uuid, p_category uuid)
returns uuid language sql as $$
  select (public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), p_kind, p_date, p_amount, p_account, p_to, p_category)
          -> 'result' ->> 'id')::uuid;
$$;

-- Un ciclo de una tarjeta (como postgres): columna pedida, "hoy" = p_as_of.
create function pg_temp.cy(p_account uuid, p_cutoff date, p_as_of date, p_col text) returns text language plpgsql as $$
declare r record;
begin
  select * into r from private.card_cycle_rows(p_account, p_cutoff + 62, p_as_of) c where c.cutoff_date = p_cutoff;
  if not found then return 'sin ciclo'; end if;
  return to_jsonb(r) ->> p_col;
end $$;

create function pg_temp.cyn(p_account uuid, p_cutoff date, p_as_of date, p_col text) returns numeric language sql as $$
  select pg_temp.cy(p_account, p_cutoff, p_as_of, p_col)::numeric;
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
    and p.proname in ('card_nominal_cutoff', 'card_slot', 'card_rule_due_date', 'card_cycle_list', 'card_cycle_cutoff',
                      'card_cycle_rows', 'view_card_commitments', 'check_installment_link', 'cancel_plan_on_void',
                      'check_card_invariants', 'valid_money', 'validate_card_rules', 'lock_card', 'card_opening')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03c: auxiliares expuestos: %', v_bad; end if;

  select string_agg(t, ', ') into v_bad
  from unnest(array['credit_card_details', 'card_statements', 'installment_plans', 'transactions']) t
  where has_table_privilege('authenticated', 'public.' || t, 'insert')
     or has_table_privilege('authenticated', 'public.' || t, 'update')
     or has_table_privilege('authenticated', 'public.' || t, 'delete');
  if v_bad is not null then raise exception 'FALLA SEC-04: escritura directa permitida en: %', v_bad; end if;
  raise notice 'OK SEC-01..04 (2C)';
end $$;

-- ---------------------------------------------------------------------
-- Fechas de corte (TC-12) y fecha límite — funciones puras
-- ---------------------------------------------------------------------
do $$
begin
  if private.card_nominal_cutoff(31, '2027-02-10') <> '2027-02-28' then raise exception 'FALLA TC-12 febrero'; end if;
  if private.card_nominal_cutoff(31, '2028-02-10') <> '2028-02-29' then raise exception 'FALLA TC-12 bisiesto'; end if;
  if private.card_nominal_cutoff(31, '2027-04-01') <> '2027-04-30' then raise exception 'FALLA TC-12 abril'; end if;
  if private.card_nominal_cutoff(5, '2027-01-31') <> '2027-01-05' then raise exception 'FALLA corte día 5'; end if;
  -- Corte real hasta 10 días distinto del teórico
  if private.card_slot(5, '2027-01-07') <> '2027-01-05' then raise exception 'FALLA slot +2'; end if;
  if private.card_slot(31, '2027-03-02') <> '2027-02-28' then raise exception 'FALLA slot cruzando mes'; end if;
  if private.card_slot(5, '2027-01-20') is not null then raise exception 'FALLA slot lejano'; end if;
  -- Fecha límite
  if private.card_rule_due_date('days_after_cutoff', 20, '2027-01-05') <> '2027-01-25' then raise exception 'FALLA due días'; end if;
  if private.card_rule_due_date('fixed_day', 25, '2027-01-05') <> '2027-01-25' then raise exception 'FALLA due fijo mismo mes'; end if;
  if private.card_rule_due_date('fixed_day', 5, '2027-01-15') <> '2027-02-05' then raise exception 'FALLA due fijo mes siguiente'; end if;
  if private.card_rule_due_date('fixed_day', 31, '2027-01-31') <> '2027-02-28' then raise exception 'FALLA due fijo 31'; end if;
  raise notice 'OK TC-12, cortes y fechas límite';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba2c.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba2c.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba2c.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 2C') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('d', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba2c.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 2C') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 50000, '2026-12-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 30000, 'Banco', '1234', '2026-12-06') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 20000, '2026-12-01') -> 'result' ->> 'account_id'), true);

-- ---------------------------------------------------------------------
-- Validaciones de alta
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
begin
  -- Las tarjetas se crean con sus datos de corte
  perform pg_temp.expect_fail('VAL-01 tarjeta sin datos de corte', 'invalid_input',
    format('select public.create_account(gen_random_uuid(), %L, %L, ''credit_card'', ''Otra'', 0)', pg_temp.s('h1'), pg_temp.s('oa')));
  perform pg_temp.expect_fail('VAL-02 día de corte 32', 'invalid_input',
    format('select public.create_credit_card(gen_random_uuid(), %L, %L, ''T'', 32, ''days_after_cutoff'', 20)', pg_temp.s('h1'), pg_temp.s('oa')));
  perform pg_temp.expect_fail('VAL-03 día fijo 0', 'invalid_input',
    format('select public.create_credit_card(gen_random_uuid(), %L, %L, ''T'', 5, ''fixed_day'', 0)', pg_temp.s('h1'), pg_temp.s('oa')));
  perform pg_temp.expect_fail('VAL-04 límite con centavos de más', 'invalid_input',
    format('select public.create_credit_card(gen_random_uuid(), %L, %L, ''T'', 5, ''days_after_cutoff'', 20, 100.001)', pg_temp.s('h1'), pg_temp.s('oa')));
  perform pg_temp.expect_fail('VAL-05 corte del estado de cuenta posterior al alta', 'card_cutoff_mismatch',
    format('select public.create_credit_card(gen_random_uuid(), %L, %L, ''T'', 5, ''days_after_cutoff'', 20, null, null, null, ''2026-12-06'', 100, ''2027-01-05'')', pg_temp.s('h1'), pg_temp.s('oa')));
  perform pg_temp.expect_fail('VAL-06 MSI vigente mal escrito', 'invalid_input',
    format('select public.create_credit_card(gen_random_uuid(), %L, %L, ''T'', 5, ''days_after_cutoff'', 20, null, null, null, null, 0, null, null, 0, ''[{"description":"x","installment_amount":"abc","remaining_installments":"2"}]'')', pg_temp.s('h1'), pg_temp.s('oa')));
  perform pg_temp.expect_fail('VAL-07 nombre repetido', 'duplicate_name',
    format('select public.create_credit_card(gen_random_uuid(), %L, %L, ''tarjeta a'', 5, ''days_after_cutoff'', 20)', pg_temp.s('h1'), pg_temp.s('oa')));
  -- D2: no se da de alta una tarjeta a nombre de la otra persona
  perform pg_temp.expect_fail('SEC-40 tarjeta de otra persona', 'forbidden',
    format('select public.create_credit_card(gen_random_uuid(), %L, %L, ''T'', 5, ''days_after_cutoff'', 20)', pg_temp.s('h1'), pg_temp.s('ob')));
end $$;

-- ---------------------------------------------------------------------
-- TC-01: ciclo 6 dic – 5 ene sin estado de cuenta
-- ---------------------------------------------------------------------
select pg_temp.rec('expense', '2026-12-20', 1200, pg_temp.s('ta'), null, pg_temp.cat('Súper y despensa'));
select pg_temp.rec('transfer', '2026-12-28', 1200, pg_temp.s('da'), pg_temp.s('ta'), null);
select pg_temp.rec('loan', '2026-12-30', 5000, pg_temp.s('ta'), pg_temp.s('db'), null);

reset role;
do $$
begin
  perform pg_temp.expect('TC-01 saldo TA', pg_temp.bal(pg_temp.s('ta')), -5000);
  perform pg_temp.expect_text('TC-01 primer ciclo', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-04', 'period_start'), '2026-12-06');
  perform pg_temp.expect('TC-01 compras regulares', pg_temp.cyn(pg_temp.s('ta'), '2027-01-05', '2027-01-04', 'regular_charges'), 6200);
  perform pg_temp.expect('TC-01 pagos aplicados', pg_temp.cyn(pg_temp.s('ta'), '2027-01-05', '2027-01-04', 'payments_applied'), 1200);
  perform pg_temp.expect('TC-01 estimado', pg_temp.cyn(pg_temp.s('ta'), '2027-01-05', '2027-01-04', 'pending'), 5000);
  perform pg_temp.expect_text('TC-01 es estimado', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-04', 'is_estimate'), 'true');
  perform pg_temp.expect_text('TC-01 vence', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-04', 'due_date'), '2027-01-25');
  perform pg_temp.expect_text('TC-01 abierto', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-04', 'status'), 'open');
  -- Después del corte, sin estado de cuenta: cerrado, pide capturarlo
  perform pg_temp.expect_text('TC-01 cerrado', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-08', 'status'), 'closed');
  raise notice 'OK TC-01';
end $$;

-- La app pide el estado de cuenta después del corte
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare r record;
begin
  select * into r from public.card_commitments(pg_temp.s('h1'), '2027-01-31', '2027-01-08') c where c.account_id = pg_temp.s('ta');
  if not found or not r.needs_statement or r.pending <> 5000 or r.cutoff_date <> '2027-01-05' then
    raise exception 'FALLA TC-01 aviso de estado de cuenta: %', to_jsonb(r);
  end if;
  raise notice 'OK aviso después del corte';
end $$;

-- ---------------------------------------------------------------------
-- TC-03: compra de 6,000 a 6 MSI el 7 de enero (ciclo 6 ene – 5 feb)
-- ---------------------------------------------------------------------
select set_config('t.msi', (public.record_installment_purchase(gen_random_uuid(), pg_temp.s('h1'), '2027-01-07', 6000,
                            pg_temp.s('ta'), pg_temp.cat('Entretenimiento'), 6, 'Pantalla') -> 'result' ->> 'id'), true);
select set_config('t.plan', (select t.installment_plan_id::text from public.transactions t where t.id = pg_temp.s('msi')), true);

-- TC-02: estado de cuenta del 5 de enero: 5,000 (fecha límite por regla, 25 ene)
select set_config('t.st1', (public.register_card_statement(gen_random_uuid(), pg_temp.s('ta'), '2027-01-05', 0, 5000)
                            -> 'result' ->> 'statement_id'), true);

reset role;
do $$
begin
  perform pg_temp.expect('TC-03 saldo TA (gasto completo, D6)', pg_temp.bal(pg_temp.s('ta')), -11000);
  perform pg_temp.expect('TC-03 regulares del ciclo', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-01-08', 'regular_charges'), 0);
  perform pg_temp.expect('TC-03 mensualidad', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-01-08', 'installments'), 1000);
  perform pg_temp.expect('TC-03 estimado 1,000 (no 6,000 ni 7,000)', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-01-08', 'pending'), 1000);

  perform pg_temp.expect('TC-02 compromiso del banco', pg_temp.cyn(pg_temp.s('ta'), '2027-01-05', '2027-01-08', 'pending'), 5000);
  perform pg_temp.expect_text('TC-02 ya no es estimado', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-08', 'is_estimate'), 'false');
  perform pg_temp.expect_text('TC-02 estado', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-08', 'status'), 'statement');
  perform pg_temp.expect_text('TC-02 vence', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-08', 'due_date'), '2027-01-25');
  raise notice 'OK TC-02, TC-03';
end $$;

-- TC-04: compra regular de 800 el 20 de enero
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.rec('expense', '2027-01-20', 800, pg_temp.s('ta'), null, pg_temp.cat('Comida fuera'));
-- TC-07: pago parcial de 2,000 el 20 de enero
select pg_temp.rec('transfer', '2027-01-20', 2000, pg_temp.s('da'), pg_temp.s('ta'), null);

reset role;
do $$
begin
  perform pg_temp.expect('TC-04 estimado 1,800', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-01-21', 'pending'), 1800);
  perform pg_temp.expect('TC-07 pendiente 3,000', pg_temp.cyn(pg_temp.s('ta'), '2027-01-05', '2027-01-21', 'pending'), 3000);
  perform pg_temp.expect('TC-07 no toca el ciclo abierto', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-01-21', 'payments_applied'), 0);
  -- D28: pasada la fecha límite, lo que falta queda vencido en su corte
  perform pg_temp.expect_text('D28 vencido', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-26', 'status'), 'overdue');
  perform pg_temp.expect('D28 sigue pendiente', pg_temp.cyn(pg_temp.s('ta'), '2027-01-05', '2027-01-26', 'pending'), 3000);
  perform pg_temp.expect('D28 no pasa al siguiente ciclo', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-01-26', 'pending'), 1800);
  raise notice 'OK TC-04, TC-07, D28 (ciclos)';
end $$;

-- Disponible (F.1): el pago vencido de tarjeta sigue comprometido (D23/D28)
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb; p jsonb; it jsonb;
begin
  -- Sin ingreso registrado: horizonte = fin de quincena (31 de enero)
  v := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2027-01-26');
  perform pg_temp.expect('D28 tarjeta comprometida', pg_temp.n(v, 'card_committed'), 3000);
  perform pg_temp.expect('D28 vencido', pg_temp.n(v, 'overdue'), 3000);
  perform pg_temp.expect('D28 Tienes', pg_temp.n(v, 'real'), 46800);
  perform pg_temp.expect('D28 Disponible', pg_temp.n(v, 'available'), 43800);
  -- DSP-08: crédito sin usar = 30,000 − 9,800; nunca es disponible (D5)
  perform pg_temp.expect('DSP-08 crédito sin usar', pg_temp.n(v, 'unused_credit'), 20200);
  perform pg_temp.expect('DSP-08 deuda', pg_temp.n(v, 'debts'), 9800);
  select x into it from jsonb_array_elements(v -> 'items') x where x ->> 'purpose' = 'card_payment';
  if it is null or (it ->> 'item_id')::uuid <> pg_temp.s('ta') or (it ->> 'is_overdue')::boolean is not true
     or (it ->> 'pending_amount')::numeric <> 3000 or it ->> 'cutoff_date' <> '2027-01-05' then
    raise exception 'FALLA D28 detalle: %', v -> 'items';
  end if;
  -- Proyectado al 25 de febrero: entra el ciclo del 5 de febrero (1,800)
  p := public.projected_balance(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2027-02-25', '2027-01-26');
  perform pg_temp.expect('DSP-05 tarjeta en el proyectado', pg_temp.n(p, 'card_payments'), 4800);
  perform pg_temp.expect('DSP-05 proyectado', pg_temp.n(p, 'projected'), 42000);
  -- "Juntos" también lo cuenta; la vista de B no
  v := public.availability(pg_temp.s('h1'), 'joint', null, '2027-01-26');
  perform pg_temp.expect('D28 juntos', pg_temp.n(v, 'card_committed'), 3000);
  v := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('ob'), '2027-01-26');
  perform pg_temp.expect('D28 vista de B', pg_temp.n(v, 'card_committed'), 0);
  raise notice 'OK D28 en el disponible, DSP-05, DSP-08';
end $$;

-- TC-08: pago de 4,000 el 22 de enero (6,000 en total sobre 5,000)
select pg_temp.rec('transfer', '2027-01-22', 4000, pg_temp.s('da'), pg_temp.s('ta'), null);

reset role;
do $$
begin
  perform pg_temp.expect('TC-08 estado de cuenta cubierto', pg_temp.cyn(pg_temp.s('ta'), '2027-01-05', '2027-01-26', 'pending'), 0);
  perform pg_temp.expect_text('TC-08 pagado', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-01-26', 'status'), 'paid');
  perform pg_temp.expect('TC-08 excedente al ciclo abierto', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-01-26', 'payments_applied'), 1000);
  perform pg_temp.expect('TC-08 ciclo abierto', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-01-26', 'pending'), 800);
  raise notice 'OK TC-08';
end $$;

-- TC-05: estado de cuenta del 5 de febrero con 1,800
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.st2', (public.register_card_statement(gen_random_uuid(), pg_temp.s('ta'), '2027-02-05', 0, 1800, '2027-02-25', 400, 4800)
                            -> 'result' ->> 'statement_id'), true);

reset role;
do $$
begin
  -- La cifra del banco reemplaza la estimación; los pagos anteriores al corte ya vienen en ella
  perform pg_temp.expect('TC-05 compromiso 1,800', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-02-08', 'pending'), 1800);
  perform pg_temp.expect('TC-05 mensualidad no se suma otra vez', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-02-08', 'amount_due'), 1800);
  perform pg_temp.expect_text('TC-05 corte anterior incluido', pg_temp.cy(pg_temp.s('ta'), '2027-01-05', '2027-02-08', 'status'), 'superseded');
  perform pg_temp.expect('TC-05 corte anterior sin pendiente', pg_temp.cyn(pg_temp.s('ta'), '2027-01-05', '2027-02-08', 'pending'), 0);
  raise notice 'OK TC-05';
end $$;

-- ---------------------------------------------------------------------
-- TC-06: ciclos de marzo a julio con la mensualidad; agosto sin compromiso
-- ---------------------------------------------------------------------
do $$
declare v_dates date[]; v_amounts numeric[];
begin
  select array_agg(r.cutoff_date order by r.cutoff_date), array_agg(r.pending order by r.cutoff_date)
    into v_dates, v_amounts
  from private.card_cycle_rows(pg_temp.s('ta'), '2027-08-31', '2027-02-08') r
  where r.cutoff_date between '2027-03-01' and '2027-09-30';
  if v_dates <> array['2027-03-05', '2027-04-05', '2027-05-05', '2027-06-05', '2027-07-05', '2027-08-05', '2027-09-05']::date[]
     or v_amounts <> array[1000, 1000, 1000, 1000, 1000, 0, 0]::numeric[] then
    raise exception 'FALLA TC-06: % %', v_dates, v_amounts;
  end if;
  perform pg_temp.expect_text('TC-06 julio futuro', pg_temp.cy(pg_temp.s('ta'), '2027-07-05', '2027-02-08', 'status'), 'future');
  raise notice 'OK TC-06';
end $$;

-- ---------------------------------------------------------------------
-- D29: pago de 3,000 el 10 de febrero: 1,800 al estado de cuenta, 1,000 al
-- ciclo abierto y 200 que no se aplican a mensualidades futuras
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.rec('transfer', '2027-02-10', 3000, pg_temp.s('da'), pg_temp.s('ta'), null);

reset role;
do $$
begin
  perform pg_temp.expect('D29 estado de cuenta pagado', pg_temp.cyn(pg_temp.s('ta'), '2027-02-05', '2027-02-11', 'pending'), 0);
  perform pg_temp.expect('D29 ciclo abierto pagado', pg_temp.cyn(pg_temp.s('ta'), '2027-03-05', '2027-02-11', 'pending'), 0);
  perform pg_temp.expect('D29 abril sigue con su mensualidad', pg_temp.cyn(pg_temp.s('ta'), '2027-04-05', '2027-02-11', 'pending'), 1000);
  perform pg_temp.expect('D29 saldo TA', pg_temp.bal(pg_temp.s('ta')), -2800);
  raise notice 'OK D29';
end $$;

-- ---------------------------------------------------------------------
-- D8: intereses del estado de cuenta (se registran, no se calculan)
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare r jsonb; v_tx uuid; t public.transactions;
begin
  -- Corregir el estado de cuenta del 5 de febrero con 150 de intereses
  r := public.register_card_statement(gen_random_uuid(), pg_temp.s('ta'), '2027-02-05', 1, 1800, '2027-02-25', 400, 4800, 150) -> 'result';
  v_tx := (r ->> 'interest_transaction_id')::uuid;
  select * into t from public.transactions x where x.id = v_tx;
  if t.type <> 'expense' or t.amount <> 150 or t.account_id <> pg_temp.s('ta') or t.operation_date <> '2027-02-05'
     or t.category_id <> (select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.system_key = 'interest_fees') then
    raise exception 'FALLA D8 gasto de intereses: %', to_jsonb(t);
  end if;
  perform pg_temp.expect('D8 versión', (r ->> 'version')::numeric, 2);
  perform pg_temp.expect('D8 saldo con intereses', pg_temp.bal(pg_temp.s('ta')), -2950);
  -- Sin cambios: se conserva el mismo gasto
  r := public.register_card_statement(gen_random_uuid(), pg_temp.s('ta'), '2027-02-05', 2, 1800, '2027-02-25', 400, 4800, 150) -> 'result';
  if (r ->> 'interest_transaction_id')::uuid <> v_tx then raise exception 'FALLA D8 se duplicó el gasto'; end if;
  -- Quitar los intereses: el gasto se anula
  r := public.register_card_statement(gen_random_uuid(), pg_temp.s('ta'), '2027-02-05', 3, 1800, '2027-02-25', 400, 4800, 0) -> 'result';
  if r ->> 'interest_transaction_id' is not null
     or (select x.status from public.transactions x where x.id = v_tx) <> 'void' then
    raise exception 'FALLA D8 anular intereses: %', r;
  end if;
  perform pg_temp.expect('D8 saldo sin intereses', pg_temp.bal(pg_temp.s('ta')), -2800);
  -- Versión vieja: conflicto
  perform pg_temp.expect_fail('CONC-10 estado de cuenta versión vieja', 'conflict',
    format('select public.register_card_statement(gen_random_uuid(), %L, ''2027-02-05'', 1, 1)', pg_temp.s('ta')));
  -- Nuevo con versión 0 cuando ya existe: conflicto
  perform pg_temp.expect_fail('CONC-11 duplicar estado de cuenta', 'conflict',
    format('select public.register_card_statement(gen_random_uuid(), %L, ''2027-02-06'', 0, 1)', pg_temp.s('ta')));
  -- Fecha que no corresponde a ningún corte
  perform pg_temp.expect_fail('VAL-10 corte inexistente', 'card_cutoff_mismatch',
    format('select public.register_card_statement(gen_random_uuid(), %L, ''2027-02-20'', 0, 1)', pg_temp.s('ta')));
  perform pg_temp.expect_fail('VAL-11 fecha límite antes del corte', 'invalid_input',
    format('select public.register_card_statement(gen_random_uuid(), %L, ''2027-03-05'', 0, 1, ''2027-03-01'')', pg_temp.s('ta')));
  raise notice 'OK D8, CONC-10/11, VAL-10/11';
end $$;

-- ---------------------------------------------------------------------
-- D30: la compra a MSI no cambia de importe, fecha ni tarjeta
-- ---------------------------------------------------------------------
do $$
begin
  perform pg_temp.expect_fail('D30-01 cambiar importe', 'installment_linked',
    format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2027-01-07'', 7000, %L, null, %L)',
           pg_temp.s('msi'), pg_temp.s('ta'), pg_temp.cat('Entretenimiento')));
  perform pg_temp.expect_fail('D30-02 cambiar fecha', 'installment_linked',
    format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2027-01-08'', 6000, %L, null, %L)',
           pg_temp.s('msi'), pg_temp.s('ta'), pg_temp.cat('Entretenimiento')));
  -- Categoría y descripción sí
  perform public.update_transaction(gen_random_uuid(), pg_temp.s('msi'), 1, '2027-01-07', 6000, pg_temp.s('ta'), null,
                                    pg_temp.cat('Hogar'), 'Pantalla de la sala');
  if (select t.category_id from public.transactions t where t.id = pg_temp.s('msi')) <> pg_temp.cat('Hogar') then
    raise exception 'FALLA D30-03 cambiar categoría';
  end if;
  raise notice 'OK D30';
end $$;

-- ---------------------------------------------------------------------
-- TC-09: MSI de 1,000 a 3 meses en TA2 (corte 15, fecha límite el día 5)
-- ---------------------------------------------------------------------
select set_config('t.ta2', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A2', 15, 'fixed_day', 5, null, null, null, '2026-12-20') -> 'result' ->> 'account_id'), true);
select set_config('t.msi2', (public.record_installment_purchase(gen_random_uuid(), pg_temp.s('h1'), '2027-01-10', 1000,
                             pg_temp.s('ta2'), pg_temp.cat('Hogar'), 3, 'Silla') -> 'result' ->> 'id'), true);

reset role;
do $$
declare v_amounts numeric[];
begin
  select array_agg(r.installments order by r.cutoff_date) into v_amounts
  from private.card_cycle_rows(pg_temp.s('ta2'), '2027-05-31', '2027-01-11') r
  where r.cutoff_date between '2027-01-01' and '2027-05-31';
  if v_amounts <> array[333.33, 333.33, 333.34, 0, 0]::numeric[] then
    raise exception 'FALLA TC-09: %', v_amounts;
  end if;
  perform pg_temp.expect_text('TC-09 fecha límite día fijo', pg_temp.cy(pg_temp.s('ta2'), '2027-01-15', '2027-01-11', 'due_date'), '2027-02-05');
  raise notice 'OK TC-09';
end $$;

-- Corte real distinto del teórico (+2 días): reemplaza al del 15 de febrero
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.st3', (public.register_card_statement(gen_random_uuid(), pg_temp.s('ta2'), '2027-02-17', 0, 333.33)
                            -> 'result' ->> 'statement_id'), true);
reset role;
do $$
begin
  perform pg_temp.expect_text('CUT-01 corte real', pg_temp.cy(pg_temp.s('ta2'), '2027-02-17', '2027-02-20', 'period_start'), '2027-01-16');
  perform pg_temp.expect_text('CUT-02 sin el teórico', pg_temp.cy(pg_temp.s('ta2'), '2027-02-15', '2027-02-20', 'status'), 'sin ciclo');
  perform pg_temp.expect_text('CUT-03 siguiente ciclo', pg_temp.cy(pg_temp.s('ta2'), '2027-03-15', '2027-02-20', 'period_start'), '2027-02-18');
  perform pg_temp.expect_text('CUT-04 fecha límite por regla', pg_temp.cy(pg_temp.s('ta2'), '2027-02-17', '2027-02-20', 'due_date'), '2027-03-05');
  raise notice 'OK cortes desplazados';
end $$;

-- Quitar un estado de cuenta: el ciclo vuelve a estimarse
select pg_temp.as_user('a');
set local role authenticated;
select public.remove_card_statement(gen_random_uuid(), pg_temp.s('st3'), 1);
reset role;
do $$
begin
  perform pg_temp.expect_text('REM-01 vuelve el corte teórico', pg_temp.cy(pg_temp.s('ta2'), '2027-02-15', '2027-02-20', 'is_estimate'), 'true');
  perform pg_temp.expect('REM-02 estimado', pg_temp.cyn(pg_temp.s('ta2'), '2027-02-15', '2027-02-20', 'pending'), 333.33);
  raise notice 'OK quitar estado de cuenta';
end $$;

-- ---------------------------------------------------------------------
-- TC-10: B da de alta su tarjeta con un MSI que ya existía (4 × 500)
-- ---------------------------------------------------------------------
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.tb', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'Tarjeta B', 20, 'days_after_cutoff', 20,
                           null, null, null, '2027-01-10', 900, null, null, 300,
                           '[{"description":"Refrigerador","installment_amount":"500","remaining_installments":"4"}]') -> 'result' ->> 'account_id'), true);

reset role;
do $$
declare v_inst numeric[]; v_reg numeric[];
begin
  -- 900 del corte del 20 de diciembre + 300 del ciclo actual + 2,000 de MSI
  perform pg_temp.expect('TC-10 saldo TB', pg_temp.bal(pg_temp.s('tb')), -3200);
  perform pg_temp.expect('TC-10 corte de diciembre', pg_temp.cyn(pg_temp.s('tb'), '2026-12-20', '2027-01-11', 'pending'), 900);
  select array_agg(r.installments order by r.cutoff_date), array_agg(r.regular_charges order by r.cutoff_date)
    into v_inst, v_reg
  from private.card_cycle_rows(pg_temp.s('tb'), '2027-05-31', '2027-01-11') r
  where r.cutoff_date between '2027-01-01' and '2027-05-31';
  if v_inst <> array[500, 500, 500, 500, 0]::numeric[] then raise exception 'FALLA TC-10 mensualidades: %', v_inst; end if;
  -- El saldo de esos MSI no aparece como compra regular
  if v_reg <> array[300, 0, 0, 0, 0]::numeric[] then raise exception 'FALLA TC-10 compras regulares: %', v_reg; end if;
  raise notice 'OK TC-10';
end $$;

-- Resumen de la tarjeta (lo ve también la otra persona, D1)
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb; pl jsonb;
begin
  v := public.card_overview(pg_temp.s('tb'), '2027-02-25');
  perform pg_temp.expect('OV-01 deuda', pg_temp.n(v, 'debt'), 3200);
  if v ->> 'unused_credit' is not null then raise exception 'FALLA OV-02 sin límite: %', v ->> 'unused_credit'; end if;
  pl := v -> 'plans' -> 0;
  perform pg_temp.expect('OV-03 mensualidades cortadas', (pl ->> 'billed_count')::numeric, 2);
  perform pg_temp.expect('OV-04 restantes', (pl ->> 'remaining_count')::numeric, 2);
  perform pg_temp.expect('OV-05 por pagar', (pl ->> 'remaining_amount')::numeric, 1000);
  perform pg_temp.expect_text('OV-06 siguiente corte', pl ->> 'next_cutoff', '2027-03-20');
  v := public.card_overview(pg_temp.s('ta'), '2027-02-11');
  perform pg_temp.expect('OV-07 crédito sin usar TA', pg_temp.n(v, 'unused_credit'), 27200);
  if jsonb_array_length(v -> 'cycles') < 3 then raise exception 'FALLA OV-08 ciclos: %', v -> 'cycles'; end if;
  raise notice 'OK resumen de tarjeta';
end $$;

-- ---------------------------------------------------------------------
-- Permisos (D2/D27) y aislamiento
-- ---------------------------------------------------------------------
do $$
begin
  -- A no captura el estado de cuenta ni compras en la tarjeta de B
  perform pg_temp.expect_fail('SEC-41 estado de cuenta ajeno', 'forbidden',
    format('select public.register_card_statement(gen_random_uuid(), %L, ''2027-01-20'', 0, 1)', pg_temp.s('tb')));
  perform pg_temp.expect_fail('SEC-42 MSI en tarjeta ajena', 'forbidden',
    format('select public.record_installment_purchase(gen_random_uuid(), %L, ''2027-01-15'', 600, %L, %L, 3)',
           pg_temp.s('h1'), pg_temp.s('tb'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('SEC-43 MSI existente en tarjeta ajena', 'forbidden',
    format('select public.add_existing_installment_plan(gen_random_uuid(), %L, ''x'', 100, 2)', pg_temp.s('tb')));
  perform pg_temp.expect_fail('SEC-44 cambiar datos de tarjeta ajena', 'forbidden',
    format('select public.update_credit_card(gen_random_uuid(), %L, 1, 10, ''days_after_cutoff'', 20)', pg_temp.s('tb')));
  -- MSI solo en tarjetas, de 2 a 48 meses
  perform pg_temp.expect_fail('VAL-12 MSI en débito', 'invalid_account',
    format('select public.record_installment_purchase(gen_random_uuid(), %L, ''2027-01-15'', 600, %L, %L, 3)',
           pg_temp.s('h1'), pg_temp.s('da'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-13 un solo mes', 'invalid_input',
    format('select public.record_installment_purchase(gen_random_uuid(), %L, ''2027-01-15'', 600, %L, %L, 1)',
           pg_temp.s('h1'), pg_temp.s('ta'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-14 compra antes del alta', 'invalid_input',
    format('select public.record_installment_purchase(gen_random_uuid(), %L, ''2026-12-01'', 600, %L, %L, 3)',
           pg_temp.s('h1'), pg_temp.s('ta'), pg_temp.cat('Hogar')));
end $$;

-- B no cambia la tarjeta de A, pero sí la ve
reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$
begin
  perform pg_temp.expect_fail('SEC-45 B quita estado de cuenta de A', 'forbidden',
    format('select public.remove_card_statement(gen_random_uuid(), %L, 4)', pg_temp.s('st2')));
  if (select count(*) from public.installment_plans p where p.account_id = pg_temp.s('ta')) <> 1 then
    raise exception 'FALLA SEC-46 B ve los MSI de A';
  end if;
  perform public.card_overview(pg_temp.s('ta'));
  raise notice 'OK SEC-45/46';
end $$;

-- Alguien de otro espacio no ve nada
reset role;
select pg_temp.as_user('x');
set local role authenticated;
do $$
begin
  perform pg_temp.expect_fail('SEC-47 resumen ajeno', 'not_found',
    format('select public.card_overview(%L)', pg_temp.s('ta')));
  perform pg_temp.expect_fail('SEC-48 compromisos ajenos', 'not_found',
    format('select * from public.card_commitments(%L, ''2026-12-16'')', pg_temp.s('h1')));
  perform pg_temp.expect_fail('SEC-49 estado de cuenta ajeno', 'not_found',
    format('select public.register_card_statement(gen_random_uuid(), %L, ''2027-03-05'', 0, 1)', pg_temp.s('ta')));
  if (select count(*) from public.credit_card_details) + (select count(*) from public.card_statements)
     + (select count(*) from public.installment_plans) <> 0 then
    raise exception 'FALLA SEC-50 RLS de tarjetas';
  end if;
  raise notice 'OK SEC-47..50';
end $$;

-- ---------------------------------------------------------------------
-- Idempotencia, MSI existente agregado después, TC-11 y TC-13
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v_req uuid := gen_random_uuid(); r1 jsonb; r2 jsonb; v_before integer;
begin
  select count(*) into v_before from public.installment_plans p where p.account_id = pg_temp.s('ta2');
  r1 := public.record_installment_purchase(v_req, pg_temp.s('h1'), '2027-01-12', 900, pg_temp.s('ta2'), pg_temp.cat('Hogar'), 3, 'Mesa');
  r2 := public.record_installment_purchase(v_req, pg_temp.s('h1'), '2027-01-12', 900, pg_temp.s('ta2'), pg_temp.cat('Hogar'), 3, 'Mesa');
  if r1 -> 'result' <> r2 -> 'result' or (select count(*) from public.installment_plans p where p.account_id = pg_temp.s('ta2')) <> v_before + 1 then
    raise exception 'FALLA IDEM-10 compra a MSI repetida';
  end if;
  -- La compra repetida se anula para no afectar lo demás
  perform public.void_transaction(gen_random_uuid(), (r1 -> 'result' ->> 'id')::uuid, 1);
  raise notice 'OK IDEM-10';
end $$;

-- MSI que ya existía, agregado a una tarjeta ya dada de alta: sube la deuda
do $$
declare r jsonb; v_before numeric;
begin
  v_before := pg_temp.bal(pg_temp.s('ta2'));
  r := public.add_existing_installment_plan(gen_random_uuid(), pg_temp.s('ta2'), 'Lavadora', 250, 2) -> 'result';
  perform pg_temp.expect('EXI-01 deuda', pg_temp.bal(pg_temp.s('ta2')), v_before - 500);
  if (select t.type from public.transactions t where t.id = (r ->> 'transaction_id')::uuid) <> 'opening_balance' then
    raise exception 'FALLA EXI-02 tipo';
  end if;
  -- Se cancela anulando su saldo inicial
  perform public.void_transaction(gen_random_uuid(), (r ->> 'transaction_id')::uuid, 1);
  if (select p.status from public.installment_plans p where p.id = (r ->> 'installment_plan_id')::uuid) <> 'cancelled' then
    raise exception 'FALLA EXI-03 cancelar MSI existente';
  end if;
  raise notice 'OK MSI existente agregado después';
end $$;

reset role;
do $$
declare v numeric;
begin
  -- TC-11: en diciembre y enero A gastó 1,200 + 6,000 + 800 + 1,000; los pagos a la tarjeta no son gasto
  select sum(e.amount) into v
  from public.transaction_entries e
  join public.transactions t on t.id = e.transaction_id
  join public.categories c on c.id = e.category_id
  where e.owner_id = pg_temp.s('oa') and t.status = 'posted' and c.kind = 'expense'
    and t.operation_date between '2026-12-01' and '2027-01-31';
  perform pg_temp.expect('TC-11 gasto del periodo', v, 9000);
end $$;

-- TC-13: anular la compra MSI cancela el plan y quita sus mensualidades
select pg_temp.as_user('a');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('msi'), 2);

reset role;
do $$
begin
  if (select p.status from public.installment_plans p where p.id = pg_temp.s('plan')) <> 'cancelled'
     or (select p.cancelled_at from public.installment_plans p where p.id = pg_temp.s('plan')) is null then
    raise exception 'FALLA TC-13 plan cancelado';
  end if;
  perform pg_temp.expect('TC-13 sin mensualidad en abril', pg_temp.cyn(pg_temp.s('ta'), '2027-04-05', '2027-02-11', 'installments'), 0);
  perform pg_temp.expect('TC-13 sin compromiso en abril', pg_temp.cyn(pg_temp.s('ta'), '2027-04-05', '2027-02-11', 'pending'), 0);
  perform pg_temp.expect('TC-13 saldo TA', pg_temp.bal(pg_temp.s('ta')), 3200);
  raise notice 'OK TC-13';
end $$;

-- ---------------------------------------------------------------------
-- Invariantes, escritura directa bloqueada y auditoría
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_card_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-8: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV libro: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_planning_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-7: %', v_bad; end if;

  if not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'card_statements')
     or not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'installment_plans')
     or not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'credit_card_details') then
    raise exception 'FALLA AUD tarjetas';
  end if;
  raise notice 'OK INV-8, invariantes y auditoría';
end $$;

select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('SEC-51 escribir estado de cuenta directo', '42501',
  format('insert into public.card_statements (household_id, account_id, cutoff_date, due_date, no_interest_payment, created_by, updated_by) values (%L, %L, ''2027-03-05'', ''2027-03-25'', 0, %L, %L)',
         pg_temp.s('h1'), pg_temp.s('ta'), gen_random_uuid(), gen_random_uuid()));
select pg_temp.expect_fail('SEC-52 cambiar plan directo', '42501',
  format('update public.installment_plans set status = ''active'' where id = %L', pg_temp.s('plan')));

reset role;
select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
