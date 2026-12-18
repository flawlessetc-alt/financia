-- =====================================================================
-- FINANCIA · Pruebas de la entrega 3B (acuerdos entre ustedes)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   DA (débito de A) 20,000 · EA (efectivo de A) 1,000 · DB (débito de B) 8,000
--   PB: préstamo bancario de B, debe 5,000 · TA: tarjeta de A.
--   Caso 5 (3 dic): A liquida con su tarjeta el préstamo de B, 5,000
--     → TA debe 5,000 (deuda de A con el banco) · PB 0
--     → B le debe 5,000 a A (saldo entre ustedes). Dos obligaciones.
--   G1: acuerdo B → A por 5,000. Primero "Por definir"; luego cambia a
--   5 pagos de 1,000 cada mes desde el 20 dic.
--     Pagos de B: 600 + 400 (20 dic) · A registra 1,000 (20 ene) · 3,000.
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

create function pg_temp.as_user(p_user text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', current_setting('t.' || p_user), 'role', 'authenticated')::text, true);
end $$;

create function pg_temp.ver(p_tx uuid) returns integer language sql stable as $$
  select t.version from public.transactions t where t.id = p_tx;
$$;

create function pg_temp.agv(p_id uuid) returns integer language sql stable as $$
  select g.version from public.financial_agreements g where g.id = p_id;
$$;

-- Acuerdo dentro del resumen (lo pide el usuario actual).
create function pg_temp.ag(p_id uuid) returns jsonb language sql as $$
  select e from jsonb_array_elements(public.agreements_overview(pg_temp.s('h1')) -> 'agreements') e
  where (e ->> 'id')::uuid = p_id;
$$;

-- Saldo entre ustedes en el que p_debtor es quien debe.
create function pg_temp.pair(p_debtor text, p_field text) returns numeric language sql as $$
  select coalesce((select (e ->> p_field)::numeric
                   from jsonb_array_elements(public.agreements_overview(pg_temp.s('h1')) -> 'pairs') e
                   where e ->> 'debtor_owner_id' = pg_temp.s(p_debtor)::text), 0);
$$;

create function pg_temp.inst(p_id uuid, p_due date, p_field text) returns text language sql as $$
  select e ->> p_field from jsonb_array_elements(public.agreement_detail(p_id) -> 'installments') e
  where (e ->> 'due_date')::date = p_due;
$$;

create function pg_temp.conf(p_id uuid, p_tx uuid) returns text language sql as $$
  select e ->> 'confirmation' from jsonb_array_elements(public.agreement_detail(p_id) -> 'payments') e
  where (e ->> 'transaction_id')::uuid = p_tx;
$$;

-- Filas de acuerdos en Planeación (de todo el espacio).
create function pg_temp.plan_rows(p_id uuid, p_purpose text) returns bigint language sql as $$
  select count(*) from public.planned_occurrences(pg_temp.s('h1'), date '2026-12-01', date '2027-06-30') o
  where o.item_id = p_id and o.purpose = p_purpose;
$$;

create function pg_temp.availability(p_view text, p_owner text) returns jsonb language sql as $$
  select public.availability(pg_temp.s('h1'), p_view, case when p_owner is null then null else pg_temp.s(p_owner) end);
$$;

create function pg_temp.agreement_items(p_avail jsonb) returns bigint language sql as $$
  select count(*) from jsonb_array_elements(p_avail -> 'items') e where e ->> 'purpose' like 'agreement%';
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
    and p.proname in ('agreement_paid', 'agreement_link_ok', 'payment_confirmation', 'agreement_installments',
                      'validate_agreement_terms', 'lock_agreement', 'agreement_terms_json', 'agreement_summary',
                      'check_agreement_invariants', 'check_agreement_link', 'check_agreement_paid',
                      'agreements_export', 'build_personal_export', 'build_personal_export_2d')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03e: auxiliares expuestos: %', v_bad; end if;

  select string_agg(t, ', ') into v_bad
  from unnest(array['financial_agreements', 'agreement_terms', 'agreement_events']) t
  where has_table_privilege('authenticated', 'public.' || t, 'insert')
     or has_table_privilege('authenticated', 'public.' || t, 'update')
     or has_table_privilege('authenticated', 'public.' || t, 'delete');
  if v_bad is not null then raise exception 'FALLA SEC-04: escritura directa en %', v_bad; end if;

  select string_agg(t, ', ') into v_bad
  from unnest(array['financial_agreements', 'agreement_terms', 'agreement_events']) t
  where not exists (select 1 from pg_trigger g where g.tgrelid = ('public.' || t)::regclass and g.tgname = 'audit')
     or not exists (select 1 from pg_trigger g where g.tgrelid = ('public.' || t)::regclass and g.tgname = 'broadcast');
  if v_bad is not null then raise exception 'FALLA SEC-05: sin auditoría o aviso en tiempo real: %', v_bad; end if;
  raise notice 'OK SEC-01..05 (3B)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba3b.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba3b.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba3b.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 3B') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('e', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba3b.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 3B') -> 'result' ->> 'household_id'), true);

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
select set_config('t.ea', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'cash', 'Efectivo A', 1000, '2026-12-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 30000, 'Banco', '1234', '2026-12-06') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 8000, '2026-12-01') -> 'result' ->> 'account_id'), true);
select set_config('t.pb', (public.create_debt(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'loan', 'Préstamo B', 5000,
  '2026-12-01', 'Banco Dos') -> 'result' ->> 'account_id'), true);

-- ---------------------------------------------------------------------
-- Caso 5: A liquida con su tarjeta el préstamo bancario de B
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.c5', (public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'loan', '2026-12-03', 5000,
  pg_temp.s('ta'), pg_temp.s('pb'), null, 'Pagué el préstamo de B') -> 'result' ->> 'id'), true);
reset role;
select set_config('t.sab', (select a.id::text from public.accounts a
                            where a.kind = 'owner_balance' and a.owner_id = pg_temp.s('oa') and a.counterpart_owner_id = pg_temp.s('ob')), true);
select pg_temp.as_user('a');
set local role authenticated;

do $$
begin
  perform pg_temp.expect('C5 tarjeta de A', pg_temp.bal(pg_temp.s('ta')), -5000);
  perform pg_temp.expect('C5 préstamo de B liquidado', pg_temp.bal(pg_temp.s('pb')), 0);
  perform pg_temp.expect('C5 B le debe a A', pg_temp.bal(pg_temp.s('sab')), 5000);
  -- Aviso: saldo entre ustedes sin acuerdo
  perform pg_temp.expect('C5 saldo sin acuerdo', pg_temp.pair('ob', 'uncovered'), 5000);
  perform pg_temp.expect('C5 sin acuerdos', jsonb_array_length(public.agreements_overview(pg_temp.s('h1')) -> 'agreements'), 0);
  raise notice 'OK Caso 5 (antes del acuerdo)';
end $$;

-- ---------------------------------------------------------------------
-- ACU-01: proponer un acuerdo "Por definir"
-- ---------------------------------------------------------------------
select set_config('t.rq1', gen_random_uuid()::text, true);
select set_config('t.r1', public.propose_agreement(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa'),
  'Pago del préstamo de B', 5000, 'tbd')::text, true);
select set_config('t.g1', current_setting('t.r1')::jsonb -> 'result' ->> 'agreement_id', true);

do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('ACU-01 propuesto', v ->> 'display_status', 'proposed');
  perform pg_temp.expect_text('ACU-01 quién debe', v ->> 'debtor_owner_id', pg_temp.s('ob')::text);
  perform pg_temp.expect('ACU-01 importe', (v -> 'pending' ->> 'amount')::numeric, 5000);
  perform pg_temp.expect_text('ACU-01 A no contesta su propia propuesta', v ->> 'my_action', null);
  perform pg_temp.expect('ACU-01 la propuesta ya explica el saldo', pg_temp.pair('ob', 'uncovered'), 0);
  perform pg_temp.expect_text('ACU-01 reintento',
    public.propose_agreement(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa'),
      'Pago del préstamo de B', 5000, 'tbd') ->> 'status', 'replayed');
  perform pg_temp.expect('ACU-01 sin duplicado', (select count(*) from public.financial_agreements), 1);
  perform pg_temp.expect('ACU-01 evento', (select count(*) from public.agreement_events e where e.event_type = 'proposed'), 1);
  raise notice 'OK ACU-01';
end $$;

-- Validaciones al proponer
select pg_temp.expect_fail('ACU-01b misma persona', 'invalid_input',
  format('select public.propose_agreement(gen_random_uuid(), %L, %L, %L, ''X'', 100, ''tbd'')', pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('oa')));
select pg_temp.expect_fail('ACU-01c ahorro común', 'invalid_input',
  format('select public.propose_agreement(gen_random_uuid(), %L, %L, %L, ''X'', 100, ''tbd'')', pg_temp.s('h1'), pg_temp.s('oc'), pg_temp.s('oa')));
select pg_temp.expect_fail('ACU-01d pago mayor que el total', 'invalid_input',
  format('select public.propose_agreement(gen_random_uuid(), %L, %L, %L, ''X'', 100, ''installments'', 200, ''monthly'', ''2027-01-01'')', pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa')));
select pg_temp.expect_fail('ACU-01e por definir con fecha', 'invalid_input',
  format('select public.propose_agreement(gen_random_uuid(), %L, %L, %L, ''X'', 100, ''tbd'', null, null, ''2027-01-01'')', pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa')));
select pg_temp.expect_fail('ACU-01f demasiados pagos', 'invalid_input',
  format('select public.propose_agreement(gen_random_uuid(), %L, %L, %L, ''X'', 1000, ''installments'', 1, ''weekly'', ''2027-01-01'')', pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa')));
select pg_temp.expect_fail('ACU-01g un pago sin fecha', 'invalid_input',
  format('select public.propose_agreement(gen_random_uuid(), %L, %L, %L, ''X'', 100, ''single'')', pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa')));
select pg_temp.expect_fail('ACU-01h sin concepto', 'invalid_input',
  format('select public.propose_agreement(gen_random_uuid(), %L, %L, %L, ''  '', 100, ''tbd'')', pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa')));

-- ---------------------------------------------------------------------
-- ACU-02: solo la otra persona acepta
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('ACU-02 quien propone no acepta', 'forbidden',
  format('select public.respond_agreement(gen_random_uuid(), %L, 1, true)', pg_temp.s('g1')));
select pg_temp.expect_fail('ACU-02 sin propuesta no se paga', 'agreement_state',
  format('select public.pay_agreement(gen_random_uuid(), %L, ''2026-12-16'', %L, %L, 100)', pg_temp.s('g1'), pg_temp.s('db'), pg_temp.s('da')));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$
begin
  perform pg_temp.expect_text('ACU-02 a B le toca contestar', pg_temp.ag(pg_temp.s('g1')) ->> 'my_action', 'respond');
  perform pg_temp.expect('ACU-02 aviso para B', (public.agreements_overview(pg_temp.s('h1')) ->> 'actions_for_me')::numeric, 1);
end $$;
select pg_temp.expect_fail('ACU-02 versión vieja', 'conflict',
  format('select public.respond_agreement(gen_random_uuid(), %L, 0, true)', pg_temp.s('g1')));
select public.respond_agreement(gen_random_uuid(), pg_temp.s('g1'), 1, true, 'De acuerdo');

do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('ACU-02 aceptado por definir', v ->> 'display_status', 'tbd');
  perform pg_temp.expect('ACU-02 versión', (v ->> 'version')::numeric, 2);
  perform pg_temp.expect_text('ACU-02 quién aceptó', v -> 'terms' ->> 'decided_by',
    (select m.id::text from public.household_members m where m.user_id = pg_temp.s('b')));
  perform pg_temp.expect('ACU-02 falta', (v ->> 'remaining')::numeric, 5000);
  perform pg_temp.expect_text('ACU-02 sin propuesta pendiente', v ->> 'pending', null);
  raise notice 'OK ACU-02';
end $$;

-- ---------------------------------------------------------------------
-- ACU-03: "Por definir" no genera compromisos (D23)
-- ---------------------------------------------------------------------
do $$
begin
  perform pg_temp.expect('ACU-03 sin fechas en Planeación', pg_temp.plan_rows(pg_temp.s('g1'), 'agreement_payment'), 0);
  perform pg_temp.expect('ACU-03 sin compromiso para B', (pg_temp.availability('member', 'ob') ->> 'committed')::numeric, 0);
  perform pg_temp.expect('ACU-03 B debe a A (no es disponible)', (pg_temp.availability('member', 'ob') ->> 'payable')::numeric, 5000);
  raise notice 'OK ACU-03';
end $$;

-- ---------------------------------------------------------------------
-- ACU-04: cambio con nueva aceptación (D15)
-- ---------------------------------------------------------------------
select public.propose_agreement_change(gen_random_uuid(), pg_temp.s('g1'), 2, 'Pago del préstamo de B', 5000,
  'installments', 1000, 'monthly', '2026-12-20', 'Cinco pagos');
select pg_temp.expect_fail('ACU-04 un cambio a la vez', 'agreement_pending',
  format('select public.propose_agreement_change(gen_random_uuid(), %L, 3, ''Otra'', 5000, ''tbd'')', pg_temp.s('g1')));
select pg_temp.expect_fail('ACU-04 B no acepta su propio cambio', 'forbidden',
  format('select public.respond_agreement(gen_random_uuid(), %L, 3, true)', pg_temp.s('g1')));
do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  -- Mientras no se acepta, vale la versión anterior
  perform pg_temp.expect_text('ACU-04 sigue por definir', v -> 'terms' ->> 'payment_mode', 'tbd');
  perform pg_temp.expect_text('ACU-04 propuesta en espera', v -> 'pending' ->> 'payment_mode', 'installments');
  perform pg_temp.expect('ACU-04 versión 2 propuesta', (v -> 'pending' ->> 'version_no')::numeric, 2);
  perform pg_temp.expect('ACU-04 todavía sin fechas', pg_temp.plan_rows(pg_temp.s('g1'), 'agreement_payment'), 0);
end $$;

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.respond_agreement(gen_random_uuid(), pg_temp.s('g1'), 3, true);

do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('ACU-04 aceptado', v ->> 'display_status', 'accepted');
  perform pg_temp.expect_text('ACU-04 condiciones nuevas', v -> 'terms' ->> 'payment_mode', 'installments');
  perform pg_temp.expect('ACU-04 versión vigente', (v -> 'terms' ->> 'version_no')::numeric, 2);
  perform pg_temp.expect_text('ACU-04 la anterior quedó reemplazada',
    (select t.status from public.agreement_terms t where t.agreement_id = pg_temp.s('g1') and t.version_no = 1), 'superseded');
  perform pg_temp.expect('ACU-04 cinco pagos', pg_temp.plan_rows(pg_temp.s('g1'), 'agreement_payment'), 5);
  perform pg_temp.expect('ACU-04 por cobrar de A', pg_temp.plan_rows(pg_temp.s('g1'), 'agreement_receivable'), 5);
  perform pg_temp.expect('ACU-04 último pago', (pg_temp.inst(pg_temp.s('g1'), '2027-04-20', 'expected_amount'))::numeric, 1000);
  perform pg_temp.expect_text('ACU-04 próximo pago', v -> 'next_installment' ->> 'due_date', '2026-12-20');
  perform pg_temp.expect('ACU-04 historial', (select count(*) from public.agreement_events e where e.agreement_id = pg_temp.s('g1')), 4);
  raise notice 'OK ACU-04';
end $$;

-- ---------------------------------------------------------------------
-- ACU-05: compromiso para quien paga; por cobrar no es disponible (D23)
-- ---------------------------------------------------------------------
do $$
declare
  vb jsonb := pg_temp.availability('member', 'ob');
  va jsonb := pg_temp.availability('member', 'oa');
  vj jsonb := pg_temp.availability('joint', null);
begin
  perform pg_temp.expect('ACU-05 B: compromiso del 20 dic', (vb ->> 'committed')::numeric, 1000);
  perform pg_temp.expect('ACU-05 B: aparece en el detalle', pg_temp.agreement_items(vb), 1);
  perform pg_temp.expect('ACU-05 A: no cuenta como ingreso', (va ->> 'expected_income')::numeric, 0);
  perform pg_temp.expect('ACU-05 A: no aparece en su disponible', pg_temp.agreement_items(va), 0);
  perform pg_temp.expect('ACU-05 Juntos: queda entre ustedes', pg_temp.agreement_items(vj), 0);
  perform pg_temp.expect('ACU-05 proyectado de B al 31 ene',
    (public.projected_balance(pg_temp.s('h1'), 'member', pg_temp.s('ob'), '2027-01-31') ->> 'outflows')::numeric, 2000);
  raise notice 'OK ACU-05';
end $$;

-- ---------------------------------------------------------------------
-- ACU-06: pago parcial registrado por quien paga (D34)
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.rqp1', gen_random_uuid()::text, true);
select set_config('t.p1', (public.pay_agreement(pg_temp.s('rqp1'), pg_temp.s('g1'), '2026-12-16', pg_temp.s('db'), pg_temp.s('da'), 600)
  -> 'result' ->> 'transaction_id'), true);

do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('ACU-06 es "Me devolvió"', (select t.type from public.transactions t where t.id = pg_temp.s('p1')), 'settlement');
  perform pg_temp.expect('ACU-06 cuenta desde ya', (v ->> 'paid')::numeric, 600);
  perform pg_temp.expect('ACU-06 falta', (v ->> 'remaining')::numeric, 4400);
  perform pg_temp.expect('ACU-06 saldo entre ustedes', pg_temp.bal(pg_temp.s('sab')), 4400);
  perform pg_temp.expect('ACU-06 DB', pg_temp.bal(pg_temp.s('db')), 7400);
  perform pg_temp.expect('ACU-06 DA', pg_temp.bal(pg_temp.s('da')), 20600);
  perform pg_temp.expect_text('ACU-06 falta confirmar', pg_temp.conf(pg_temp.s('g1'), pg_temp.s('p1')), 'pending');
  perform pg_temp.expect_text('ACU-06 fecha parcial', pg_temp.inst(pg_temp.s('g1'), '2026-12-20', 'status'), 'partial');
  perform pg_temp.expect('ACU-06 compromiso de B', (pg_temp.availability('member', 'ob') ->> 'committed')::numeric, 400);
  perform pg_temp.expect_text('ACU-06 reintento',
    public.pay_agreement(pg_temp.s('rqp1'), pg_temp.s('g1'), '2026-12-16', pg_temp.s('db'), pg_temp.s('da'), 600) ->> 'status', 'replayed');
  perform pg_temp.expect('ACU-06 sin duplicado', (pg_temp.ag(pg_temp.s('g1')) ->> 'paid')::numeric, 600);
  raise notice 'OK ACU-06';
end $$;

-- ---------------------------------------------------------------------
-- ACU-07: quien recibe confirma (D34)
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('ACU-07 quien pagó no confirma', 'forbidden',
  format('select public.confirm_agreement_payment(gen_random_uuid(), %L, 1, true)', pg_temp.s('p1')));

reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('ACU-07 a A le toca confirmar', v ->> 'my_action', 'confirm');
  perform pg_temp.expect('ACU-07 pagos por confirmar', (v ->> 'payments_to_confirm')::numeric, 1);
end $$;
select pg_temp.expect_fail('ACU-07 versión vieja', 'conflict',
  format('select public.confirm_agreement_payment(gen_random_uuid(), %L, 2, true)', pg_temp.s('p1')));
select public.confirm_agreement_payment(gen_random_uuid(), pg_temp.s('p1'), 1, true);
select pg_temp.expect_fail('ACU-07 ya confirmado', 'invalid_input',
  format('select public.confirm_agreement_payment(gen_random_uuid(), %L, 1, true)', pg_temp.s('p1')));
do $$
begin
  perform pg_temp.expect_text('ACU-07 confirmado', pg_temp.conf(pg_temp.s('g1'), pg_temp.s('p1')), 'confirmed');
  perform pg_temp.expect_text('ACU-07 sin pendientes', pg_temp.ag(pg_temp.s('g1')) ->> 'my_action', null);
  raise notice 'OK ACU-07';
end $$;

-- ---------------------------------------------------------------------
-- ACU-08: "no lo reconozco", corrección y pago registrado por quien recibe
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.p2', (public.pay_agreement(gen_random_uuid(), pg_temp.s('g1'), '2026-12-16', pg_temp.s('db'), pg_temp.s('da'), 400)
  -> 'result' ->> 'transaction_id'), true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.confirm_agreement_payment(gen_random_uuid(), pg_temp.s('p2'), 1, false, 'No me ha llegado');
do $$
begin
  perform pg_temp.expect_text('ACU-08 no reconocido', pg_temp.conf(pg_temp.s('g1'), pg_temp.s('p2')), 'disputed');
  perform pg_temp.expect('ACU-08 aviso', (pg_temp.ag(pg_temp.s('g1')) ->> 'payments_disputed')::numeric, 1);
  -- Mientras se aclara, el pago sigue contando (D34)
  perform pg_temp.expect('ACU-08 sigue contando', (pg_temp.ag(pg_temp.s('g1')) ->> 'paid')::numeric, 1000);
  perform pg_temp.expect_text('ACU-08 fecha del 20 dic cubierta', pg_temp.inst(pg_temp.s('g1'), '2026-12-20', 'status'), 'confirmed');
end $$;

-- B corrige (agrega la referencia): la nueva versión se vuelve a confirmar
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.update_transaction(gen_random_uuid(), pg_temp.s('p2'), 1, '2026-12-16', 400, pg_temp.s('db'), pg_temp.s('da'),
  null, 'Pago del acuerdo', 'SPEI 12345');
do $$
begin
  perform pg_temp.expect_text('ACU-08 por confirmar otra vez', pg_temp.conf(pg_temp.s('g1'), pg_temp.s('p2')), 'pending');
end $$;

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.confirm_agreement_payment(gen_random_uuid(), pg_temp.s('p2'), 2, true, 'Ya lo vi');
-- A registra un "Me devolvió" de 1,000: ya queda confirmado
select set_config('t.p3', (public.pay_agreement(gen_random_uuid(), pg_temp.s('g1'), '2026-12-16', pg_temp.s('db'), pg_temp.s('da'), 1000)
  -> 'result' ->> 'transaction_id'), true);
do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('ACU-08 confirmado tras corregir', pg_temp.conf(pg_temp.s('g1'), pg_temp.s('p2')), 'confirmed');
  perform pg_temp.expect_text('ACU-08 lo registró quien recibe', pg_temp.conf(pg_temp.s('g1'), pg_temp.s('p3')), 'confirmed');
  perform pg_temp.expect('ACU-08 pagado', (v ->> 'paid')::numeric, 2000);
  perform pg_temp.expect('ACU-08 falta', (v ->> 'remaining')::numeric, 3000);
  perform pg_temp.expect_text('ACU-08 fecha del 20 ene cubierta', pg_temp.inst(pg_temp.s('g1'), '2027-01-20', 'status'), 'confirmed');
  perform pg_temp.expect_text('ACU-08 próximo pago', v -> 'next_installment' ->> 'due_date', '2027-02-20');
  perform pg_temp.expect('ACU-08 sin pendientes por confirmar', (v ->> 'payments_to_confirm')::numeric, 0);
  raise notice 'OK ACU-08';
end $$;

-- ---------------------------------------------------------------------
-- ACU-09: lo pagado no pasa del importe del acuerdo
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('ACU-09 pago de más', 'agreement_exceeded',
  format('select public.pay_agreement(gen_random_uuid(), %L, ''2026-12-16'', %L, %L, 3500)', pg_temp.s('g1'), pg_temp.s('db'), pg_temp.s('da')));
select pg_temp.expect_fail('ACU-09 importe menor que lo pagado', 'agreement_exceeded',
  format('select public.propose_agreement_change(gen_random_uuid(), %L, %s, ''X'', 1500, ''tbd'')', pg_temp.s('g1'), pg_temp.agv(pg_temp.s('g1'))));
select pg_temp.expect_fail('ACU-09 editar de más', 'agreement_exceeded',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-16'', 4500, %L, %L)', pg_temp.s('p3'), pg_temp.s('db'), pg_temp.s('da')));

-- ---------------------------------------------------------------------
-- ACU-10: el enlace con el acuerdo se respeta al editar y reemplazar
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('ACU-10 al revés ya no es pago del acuerdo', 'agreement_linked',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-16'', 1000, %L, %L)', pg_temp.s('p3'), pg_temp.s('da'), pg_temp.s('db')));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$
declare r jsonb;
begin
  -- B se equivocó de cuenta: lo recibió el efectivo de A, no su débito
  r := public.replace_transaction(gen_random_uuid(), pg_temp.s('p1'), pg_temp.ver(pg_temp.s('p1')), '2026-12-16', 600,
    pg_temp.s('db'), pg_temp.s('ea'), null, null, null, 'Fue en efectivo');
  perform set_config('t.p1b', r -> 'result' ->> 'id', true);
  perform pg_temp.expect_text('ACU-10 el reemplazo sigue en el acuerdo',
    (select t.agreement_id::text from public.transactions t where t.id = pg_temp.s('p1b')), pg_temp.s('g1')::text);
  perform pg_temp.expect('ACU-10 lo pagado no cambia', (pg_temp.ag(pg_temp.s('g1')) ->> 'paid')::numeric, 2000);
  perform pg_temp.expect_text('ACU-10 el reemplazo se confirma de nuevo', pg_temp.conf(pg_temp.s('g1'), pg_temp.s('p1b')), 'pending');
  perform pg_temp.expect('ACU-10 efectivo de A', pg_temp.bal(pg_temp.s('ea')), 1600);
  raise notice 'OK ACU-10';
end $$;

-- ---------------------------------------------------------------------
-- ACU-11: cumplido al llegar a cero; anular lo reabre
-- ---------------------------------------------------------------------
select set_config('t.p4', (public.pay_agreement(gen_random_uuid(), pg_temp.s('g1'), '2026-12-16', pg_temp.s('db'), pg_temp.s('da'), 3000)
  -> 'result' ->> 'transaction_id'), true);
do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('ACU-11 cumplido', v ->> 'display_status', 'fulfilled');
  perform pg_temp.expect('ACU-11 falta', (v ->> 'remaining')::numeric, 0);
  perform pg_temp.expect_text('ACU-11 sin próximo pago', v ->> 'next_installment', null);
  perform pg_temp.expect('ACU-11 en paz', pg_temp.bal(pg_temp.s('sab')), 0);
  perform pg_temp.expect('ACU-11 sin saldo entre ustedes', jsonb_array_length(public.agreements_overview(pg_temp.s('h1')) -> 'pairs'), 0);
  perform pg_temp.expect('ACU-11 sin compromiso para B', (pg_temp.availability('member', 'ob') ->> 'committed')::numeric, 0);
  perform pg_temp.expect('ACU-11 fechas cubiertas',
    (select count(*) from public.planned_occurrences(pg_temp.s('h1'), date '2026-12-01', date '2027-06-30') o
     where o.item_id = pg_temp.s('g1') and o.status <> 'confirmed'), 0);
end $$;

select public.void_transaction(gen_random_uuid(), pg_temp.s('p4'), 1, 'No se hizo');
do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('ACU-11 reabierto', v ->> 'display_status', 'accepted');
  perform pg_temp.expect('ACU-11 falta otra vez', (v ->> 'remaining')::numeric, 3000);
  perform pg_temp.expect('ACU-11 saldo explicado', pg_temp.pair('ob', 'covered'), 3000);
  raise notice 'OK ACU-11';
end $$;

-- ---------------------------------------------------------------------
-- ACU-12: rechazo
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.g2', (public.propose_agreement(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('ob'),
  'Boletos del concierto', 2000, 'single', null, null, '2027-01-15') -> 'result' ->> 'agreement_id'), true);

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.respond_agreement(gen_random_uuid(), pg_temp.s('g2'), 1, false, 'Eran un regalo');
select pg_temp.expect_fail('ACU-12 ya contestado', 'agreement_state',
  format('select public.respond_agreement(gen_random_uuid(), %L, 2, true)', pg_temp.s('g2')));
select pg_temp.expect_fail('ACU-12 no se paga', 'agreement_state',
  format('select public.pay_agreement(gen_random_uuid(), %L, ''2026-12-16'', %L, %L, 100)', pg_temp.s('g2'), pg_temp.s('da'), pg_temp.s('db')));
do $$
begin
  perform pg_temp.expect_text('ACU-12 rechazado', pg_temp.ag(pg_temp.s('g2')) ->> 'display_status', 'rejected');
  perform pg_temp.expect('ACU-12 sin fechas', pg_temp.plan_rows(pg_temp.s('g2'), 'agreement_payment'), 0);
  perform pg_temp.expect_text('ACU-12 nota del rechazo',
    (select e.note from public.agreement_events e where e.agreement_id = pg_temp.s('g2') and e.event_type = 'rejected'), 'Eran un regalo');
  raise notice 'OK ACU-12';
end $$;

-- ---------------------------------------------------------------------
-- ACU-13: retirar una propuesta propia
-- ---------------------------------------------------------------------
select set_config('t.g3', (public.propose_agreement(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('ob'),
  'Despensa', 800, 'tbd') -> 'result' ->> 'agreement_id'), true);
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('ACU-13 solo quien propuso retira', 'forbidden',
  format('select public.withdraw_agreement_proposal(gen_random_uuid(), %L, 1)', pg_temp.s('g3')));
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.withdraw_agreement_proposal(gen_random_uuid(), pg_temp.s('g3'), 1);
do $$
begin
  perform pg_temp.expect_text('ACU-13 retirado', pg_temp.ag(pg_temp.s('g3')) ->> 'display_status', 'withdrawn');
  raise notice 'OK ACU-13';
end $$;

-- ---------------------------------------------------------------------
-- ACU-14: cancelar de común acuerdo
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.g4', (public.propose_agreement(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa'),
  'Mitad de la renta', 1200, 'single', null, null, '2027-02-01') -> 'result' ->> 'agreement_id'), true);
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.respond_agreement(gen_random_uuid(), pg_temp.s('g4'), 1, true);
select public.propose_agreement_cancel(gen_random_uuid(), pg_temp.s('g4'), 2, 'Ya no aplica');
select pg_temp.expect_fail('ACU-14 B no acepta su propia cancelación', 'forbidden',
  format('select public.respond_agreement(gen_random_uuid(), %L, 3, true)', pg_temp.s('g4')));
do $$
begin
  -- Mientras A no acepta, el acuerdo sigue vigente con su fecha
  perform pg_temp.expect_text('ACU-14 sigue vigente', pg_temp.ag(pg_temp.s('g4')) ->> 'display_status', 'accepted');
  perform pg_temp.expect('ACU-14 fecha todavía', pg_temp.plan_rows(pg_temp.s('g4'), 'agreement_payment'), 1);
end $$;
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.respond_agreement(gen_random_uuid(), pg_temp.s('g4'), 3, true);
select pg_temp.expect_fail('ACU-14 cancelado no se paga', 'agreement_state',
  format('select public.pay_agreement(gen_random_uuid(), %L, ''2026-12-16'', %L, %L, 100)', pg_temp.s('g4'), pg_temp.s('db'), pg_temp.s('da')));
select pg_temp.expect_fail('ACU-14 cancelado no cambia', 'agreement_state',
  format('select public.propose_agreement_change(gen_random_uuid(), %L, 4, ''X'', 1200, ''tbd'')', pg_temp.s('g4')));
do $$
begin
  perform pg_temp.expect_text('ACU-14 cancelado', pg_temp.ag(pg_temp.s('g4')) ->> 'display_status', 'cancelled');
  perform pg_temp.expect('ACU-14 sin fecha', pg_temp.plan_rows(pg_temp.s('g4'), 'agreement_payment'), 0);
  raise notice 'OK ACU-14';
end $$;

-- ---------------------------------------------------------------------
-- ACU-15: dos respuestas a la vez (concurrencia)
-- ---------------------------------------------------------------------
select set_config('t.g5', (public.propose_agreement(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa'),
  'Gasolina', 300, 'tbd') -> 'result' ->> 'agreement_id'), true);
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.respond_agreement(gen_random_uuid(), pg_temp.s('g5'), 1, true);
select pg_temp.expect_fail('ACU-15 la segunda respuesta llega tarde', 'conflict',
  format('select public.respond_agreement(gen_random_uuid(), %L, 1, false)', pg_temp.s('g5')));
do $$
begin
  perform pg_temp.expect_text('ACU-15 quedó la primera', pg_temp.ag(pg_temp.s('g5')) ->> 'display_status', 'tbd');
  raise notice 'OK ACU-15';
end $$;

-- ---------------------------------------------------------------------
-- ACU-16: aviso de saldo entre ustedes sin acuerdo
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'loan', '2026-12-16', 3000, pg_temp.s('da'), pg_temp.s('db'));
do $$
begin
  -- B debe 6,000: 3,000 que faltan de G1 y 3,000 de este préstamo. G5
  -- ("Gasolina", 300, por definir) también cuenta como explicado.
  perform pg_temp.expect('ACU-16 saldo real', pg_temp.bal(pg_temp.s('sab')), 6000);
  perform pg_temp.expect('ACU-16 saldo', pg_temp.pair('ob', 'balance'), 6000);
  perform pg_temp.expect('ACU-16 explicado', pg_temp.pair('ob', 'covered'), 3300);
  perform pg_temp.expect('ACU-16 sin acuerdo', pg_temp.pair('ob', 'uncovered'), 2700);
  -- Cancelados, rechazados y retirados no explican nada
  perform pg_temp.expect('ACU-16 historial completo', jsonb_array_length(public.agreements_overview(pg_temp.s('h1')) -> 'agreements'), 5);
  raise notice 'OK ACU-16';
end $$;

-- Detalle: versiones, historial y pagos
do $$
declare v jsonb := public.agreement_detail(pg_temp.s('g1'));
begin
  perform pg_temp.expect('DET versiones', jsonb_array_length(v -> 'versions'), 2);
  perform pg_temp.expect('DET pagos (incluye el anulado y el reemplazado)', jsonb_array_length(v -> 'payments'), 5);
  perform pg_temp.expect('DET historial', jsonb_array_length(v -> 'events'), 7);
  perform pg_temp.expect('DET fechas', jsonb_array_length(v -> 'installments'), 5);
  perform pg_temp.expect_text('DET nota del no reconocido',
    (select e ->> 'note' from jsonb_array_elements(v -> 'events') e where e ->> 'event_type' = 'payment_disputed'), 'No me ha llegado');
  raise notice 'OK detalle';
end $$;

-- ---------------------------------------------------------------------
-- SEC-66+: aislamiento entre espacios
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('x');
set local role authenticated;
do $$
begin
  perform pg_temp.expect('SEC-66 X no ve acuerdos', (select count(*) from public.financial_agreements), 0);
  perform pg_temp.expect('SEC-66 X no ve versiones', (select count(*) from public.agreement_terms), 0);
  perform pg_temp.expect('SEC-66 X no ve historial', (select count(*) from public.agreement_events), 0);
  raise notice 'OK SEC-66';
end $$;
select pg_temp.expect_fail('SEC-67 resumen ajeno', 'not_found',
  format('select public.agreements_overview(%L)', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-68 detalle ajeno', 'not_found',
  format('select public.agreement_detail(%L)', pg_temp.s('g1')));
select pg_temp.expect_fail('SEC-69 contestar ajeno', 'not_found',
  format('select public.respond_agreement(gen_random_uuid(), %L, 1, true)', pg_temp.s('g5')));
select pg_temp.expect_fail('SEC-70 pagar ajeno', 'not_found',
  format('select public.pay_agreement(gen_random_uuid(), %L, ''2026-12-16'', %L, %L, 100)', pg_temp.s('g1'), pg_temp.s('db'), pg_temp.s('da')));
select pg_temp.expect_fail('SEC-71 confirmar ajeno', 'not_found',
  format('select public.confirm_agreement_payment(gen_random_uuid(), %L, 1, true)', pg_temp.s('p1b')));
select pg_temp.expect_fail('SEC-72 proponer en otro espacio', 'not_found',
  format('select public.propose_agreement(gen_random_uuid(), %L, %L, %L, ''X'', 100, ''tbd'')', pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-73 cambio ajeno', 'not_found',
  format('select public.propose_agreement_change(gen_random_uuid(), %L, 1, ''X'', 100, ''tbd'')', pg_temp.s('g1')));
select pg_temp.expect_fail('SEC-74 escribir directo', '42501',
  format('insert into public.financial_agreements (household_id, debtor_owner_id, creditor_owner_id, created_by, pending_terms_id) values (%L, %L, %L, gen_random_uuid(), gen_random_uuid())',
    pg_temp.s('h2'), pg_temp.s('ob'), pg_temp.s('oa')));

-- ---------------------------------------------------------------------
-- EXIT-07: la exportación de quien sale incluye sus acuerdos (sección L)
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.leave_household(gen_random_uuid(), pg_temp.s('h1'));
do $$
begin
  perform pg_temp.expect('EXIT-07 acuerdos en la exportación',
    (select jsonb_array_length(x.data -> 'agreements') from public.personal_exports x), 5);
  perform pg_temp.expect('EXIT-07 con versiones e historial',
    (select jsonb_array_length(a -> 'events') from public.personal_exports x, jsonb_array_elements(x.data -> 'agreements') a
     where a ->> 'id' = pg_temp.s('g1')::text), 7);
  perform pg_temp.expect('EXIT-07 sin acceso a los acuerdos del espacio', (select count(*) from public.financial_agreements), 0);
  raise notice 'OK EXIT-07';
end $$;

-- A sigue viendo los acuerdos después de la salida de B
reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
begin
  perform pg_temp.expect('EXIT-07 A conserva el historial', jsonb_array_length(public.agreements_overview(pg_temp.s('h1')) -> 'agreements'), 5);
end $$;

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
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_agreement_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-10: %', v_bad; end if;
  if not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'financial_agreements')
     or not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'agreement_events') then
    raise exception 'FALLA AUD 3B';
  end if;
  raise notice 'OK invariantes y auditoría (3B)';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
