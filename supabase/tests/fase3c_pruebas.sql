-- =====================================================================
-- FINANCIA · Pruebas de la entrega 3C (MSI completo y cierre)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   DA (débito de A) 50,000 desde el 1 sep · TA: tarjeta de A, corte el 5,
--   pago 20 días después, seguida desde el 1 sep.
--   M1: pantalla de 6,000 a 6 MSI el 10 sep → mensualidades de 1,000 en
--   los cortes 5 oct, 5 nov, 5 dic, 5 ene, 5 feb y 5 mar. Hoy ya se
--   cortaron 3: faltan 3,000.
--   MSI-01..09: adelantar, liquidar, anular en orden, reestructurar,
--   devolver parcial y total, y anular la compra.
--   REF: devolución de una compra con débito (D38, D39).
--   PER: B le debe 3,000 a A por un acuerdo; paga 1,000 y A perdona el
--   resto (D40).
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

create function pg_temp.cat(p_name text) returns uuid language sql stable as $$
  select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.name = p_name and c.archived_at is null;
$$;

create function pg_temp.syscat(p_key text) returns uuid language sql stable as $$
  select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.system_key = p_key;
$$;

-- Neto de una categoría para un titular (gasto: positivo).
create function pg_temp.catsum(p_cat uuid, p_owner uuid) returns numeric language sql stable as $$
  select coalesce(sum(e.amount), 0) from public.transaction_entries e
  join public.transactions t on t.id = e.transaction_id
  where e.category_id = p_cat and e.owner_id = p_owner and t.status = 'posted';
$$;

create function pg_temp.ver(p_tx uuid) returns integer language sql stable as $$
  select t.version from public.transactions t where t.id = p_tx;
$$;

create function pg_temp.plv(p_plan uuid) returns integer language sql stable as $$
  select p.version from public.installment_plans p where p.id = p_plan;
$$;

create function pg_temp.agv(p_id uuid) returns integer language sql stable as $$
  select g.version from public.financial_agreements g where g.id = p_id;
$$;

-- Plan dentro del resumen de la tarjeta (lo pide el usuario actual).
create function pg_temp.pj(p_plan uuid) returns jsonb language sql as $$
  select e from jsonb_array_elements(public.card_overview(pg_temp.s('ta')) -> 'plans') e
  where (e ->> 'id')::uuid = p_plan;
$$;

-- Planes activos de la cadena de la compra M1.
create function pg_temp.active_plans() returns bigint language sql stable as $$
  select count(*) from public.installment_plans p
  where (p.id = pg_temp.s('p1') or p.origin_plan_id = pg_temp.s('p1')) and p.status = 'active';
$$;

create function pg_temp.active_plan() returns uuid language sql stable as $$
  select p.id from public.installment_plans p
  where (p.id = pg_temp.s('p1') or p.origin_plan_id = pg_temp.s('p1')) and p.status = 'active';
$$;

-- Un ciclo de la tarjeta TA (como postgres), "hoy" = 16 dic.
create function pg_temp.cy(p_cutoff date, p_col text) returns text language plpgsql as $$
declare r record;
begin
  select * into r from private.card_cycle_rows(pg_temp.s('ta'), p_cutoff + 62, date '2026-12-16') c where c.cutoff_date = p_cutoff;
  if not found then return 'sin ciclo'; end if;
  return to_jsonb(r) ->> p_col;
end $$;

create function pg_temp.cyn(p_cutoff date, p_col text) returns numeric language sql as $$
  select pg_temp.cy(p_cutoff, p_col)::numeric;
$$;

-- Acuerdo según quien lo consulta.
create function pg_temp.ag(p_id uuid) returns jsonb language sql as $$
  select public.agreement_detail(p_id);
$$;

create function pg_temp.check_all(p_id text) returns void language plpgsql as $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV libro: %', p_id, v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_card_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV-8: %', p_id, v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_agreement_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV-10: %', p_id, v_bad; end if;
end $$;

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
    and p.proname in ('plan_billed', 'plan_remaining', 'plan_start_date', 'change_installment_plan',
                      'check_plan_change_link', 'plan_change_on_void', 'agreement_summary', 'agreement_summary_3b',
                      'agreement_link_ok', 'agreements_export', 'write_entries', 'card_cycle_rows',
                      'cancel_plan_on_void', 'check_card_invariants')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('advance_installment_plan', 'restructure_installment_plan', 'record_refund', 'forgive_agreement')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  if has_table_privilege('authenticated', 'public.installment_plans', 'insert')
     or has_table_privilege('authenticated', 'public.installment_plans', 'update')
     or has_table_privilege('authenticated', 'public.transactions', 'insert') then
    raise exception 'FALLA SEC-04: escritura directa';
  end if;
  raise notice 'OK SEC-01..04 (3C)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba3c.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba3c.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba3c.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 3C') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('f', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba3c.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 3C') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 8000, '2026-09-01') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 50000, '2026-09-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 50000, 'Banco', '1234', '2026-09-01') -> 'result' ->> 'account_id'), true);

-- M1: 6,000 a 6 MSI el 10 de septiembre
select set_config('t.m1', (public.record_installment_purchase(gen_random_uuid(), pg_temp.s('h1'), '2026-09-10', 6000,
  pg_temp.s('ta'), pg_temp.cat('Entretenimiento'), 6, 'Pantalla') -> 'result' ->> 'id'), true);
select set_config('t.p1', (select t.installment_plan_id::text from public.transactions t where t.id = pg_temp.s('m1')), true);

do $$
declare v jsonb := pg_temp.pj(pg_temp.s('p1'));
begin
  perform pg_temp.expect('MSI-00 ya cortadas', (v ->> 'billed_count')::numeric, 3);
  perform pg_temp.expect('MSI-00 faltan', (v ->> 'remaining_amount')::numeric, 3000);
  perform pg_temp.expect_text('MSI-00 desde cuándo se cambia', v ->> 'change_from', '2026-09-10');
  raise notice 'OK MSI-00';
end $$;

-- ---------------------------------------------------------------------
-- MSI-03 (validaciones antes del adelanto)
-- ---------------------------------------------------------------------
do $$
begin
  perform pg_temp.expect_fail('MSI-03a adelanto mayor a lo que falta', 'installment_exceeded',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, 1, %L, ''2026-12-16'', 3000.01, 1)', pg_temp.s('p1'), pg_temp.s('da')));
  perform pg_temp.expect_fail('MSI-03b adelanto parcial sin mensualidades', 'invalid_input',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, 1, %L, ''2026-12-16'', 1000)', pg_temp.s('p1'), pg_temp.s('da')));
  perform pg_temp.expect_fail('MSI-03c adelanto con fecha futura', 'invalid_input',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, 1, %L, ''2026-12-17'', 1000, 2)', pg_temp.s('p1'), pg_temp.s('da')));
  perform pg_temp.expect_fail('MSI-03d adelanto antes de la compra', 'invalid_input',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, 1, %L, ''2026-09-09'', 1000, 2)', pg_temp.s('p1'), pg_temp.s('da')));
  perform pg_temp.expect_fail('MSI-03e versión vieja', 'conflict',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, 7, %L, ''2026-12-16'', 1000, 2)', pg_temp.s('p1'), pg_temp.s('da')));
  perform pg_temp.expect_fail('MSI-03f adelanto desde la misma tarjeta', 'invalid_input',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, 1, %L, ''2026-12-16'', 1000, 2)', pg_temp.s('p1'), pg_temp.s('ta')));
  perform pg_temp.expect_fail('MSI-03g mensualidades de más', 'invalid_input',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, 1, %L, ''2026-12-16'', 1000, 61)', pg_temp.s('p1'), pg_temp.s('da')));
end $$;

-- ---------------------------------------------------------------------
-- MSI-01: adelanto de 1,000; el banco dice que quedan 2 mensualidades
-- ---------------------------------------------------------------------
select set_config('t.rqa1', gen_random_uuid()::text, true);
select set_config('t.r_a1', public.advance_installment_plan(pg_temp.s('rqa1'), pg_temp.s('p1'), 1, pg_temp.s('da'),
  '2026-12-16', 1000, 2)::text, true);
select set_config('t.s1', current_setting('t.r_a1')::jsonb -> 'result' ->> 'new_plan_id', true);
select set_config('t.adv1', current_setting('t.r_a1')::jsonb -> 'result' ->> 'transaction_id', true);

reset role;
do $$
declare
  p public.installment_plans;
  s public.installment_plans;
begin
  select * into p from public.installment_plans x where x.id = pg_temp.s('p1');
  select * into s from public.installment_plans x where x.id = pg_temp.s('s1');
  perform pg_temp.expect_text('MSI-01 plan cerrado', p.status, 'closed');
  perform pg_temp.expect_text('MSI-01 por adelanto', p.close_reason, 'advance');
  perform pg_temp.expect('MSI-01 conserva 3 cortadas', p.billed_installments, 3);
  perform pg_temp.expect('MSI-01 absorbió', p.absorbed_amount, 1000);
  perform pg_temp.expect('MSI-01 plan nuevo: lo que falta', s.total_amount, 2000);
  perform pg_temp.expect('MSI-01 plan nuevo: 2 mensualidades', s.installments_count, 2);
  perform pg_temp.expect('MSI-01 mensualidad recalculada', s.installment_amount, 1000);
  perform pg_temp.expect_text('MSI-01 primer corte del plan nuevo', s.first_cutoff_date::text, '2027-01-05');
  perform pg_temp.expect_text('MSI-01 cadena', s.origin_plan_id::text, pg_temp.s('p1')::text);
  -- Las mensualidades ya cortadas se quedan; las nuevas siguen
  perform pg_temp.expect('MSI-01 corte 5 dic', pg_temp.cyn('2026-12-05', 'installments'), 1000);
  perform pg_temp.expect('MSI-01 corte 5 ene', pg_temp.cyn('2027-01-05', 'installments'), 1000);
  perform pg_temp.expect('MSI-01 corte 5 feb', pg_temp.cyn('2027-02-05', 'installments'), 1000);
  perform pg_temp.expect('MSI-01 corte 5 mar', pg_temp.cyn('2027-03-05', 'installments'), 0);
  -- El adelanto no paga cortes (D29/D37)
  perform pg_temp.expect('MSI-01 no paga el corte de oct', pg_temp.cyn('2026-10-05', 'payments_applied'), 0);
  perform pg_temp.expect('MSI-01 corte de dic sigue pendiente', pg_temp.cyn('2026-12-05', 'pending'), 1000);
  perform pg_temp.expect('MSI-01 tarjeta', pg_temp.bal(pg_temp.s('ta')), -5000);
  perform pg_temp.expect('MSI-01 débito', pg_temp.bal(pg_temp.s('da')), 49000);
  perform pg_temp.check_all('MSI-01');
  raise notice 'OK MSI-01';
end $$;

select pg_temp.as_user('a');
set local role authenticated;
do $$
declare
  vp jsonb := pg_temp.pj(pg_temp.s('p1'));
  vs jsonb := pg_temp.pj(pg_temp.s('s1'));
begin
  perform pg_temp.expect_text('MSI-01 resumen: cerrado', vp ->> 'status', 'closed');
  perform pg_temp.expect('MSI-01 resumen: cortadas', (vp ->> 'billed_count')::numeric, 3);
  perform pg_temp.expect('MSI-01 resumen: nada por pagar en el cerrado', (vp ->> 'remaining_amount')::numeric, 0);
  perform pg_temp.expect_text('MSI-01 resumen: movimiento que lo cerró', vp ->> 'closing_transaction_id', pg_temp.s('adv1')::text);
  perform pg_temp.expect('MSI-01 resumen: falta', (vs ->> 'remaining_amount')::numeric, 2000);
  perform pg_temp.expect('MSI-01 resumen: faltan 2', (vs ->> 'remaining_count')::numeric, 2);
  perform pg_temp.expect_text('MSI-01 resumen: lleva a la compra', vs ->> 'transaction_id', pg_temp.s('m1')::text);
  perform pg_temp.expect_text('MSI-01 resumen: desde cuándo', vs ->> 'change_from', '2026-12-16');
  -- MSI-02: idempotencia
  perform pg_temp.expect_text('MSI-02 reintento',
    public.advance_installment_plan(pg_temp.s('rqa1'), pg_temp.s('p1'), 1, pg_temp.s('da'), '2026-12-16', 1000, 2) ->> 'status', 'replayed');
  perform pg_temp.expect('MSI-02 sin duplicado', (select count(*) from public.transactions t where t.closes_plan_id is not null), 1);
  -- El plan cerrado ya no se cambia
  perform pg_temp.expect_fail('MSI-03h plan cerrado', 'installment_state',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, %s, %L, ''2026-12-16'', 100, 2)',
      pg_temp.s('p1'), pg_temp.plv(pg_temp.s('p1')), pg_temp.s('da')));
  perform pg_temp.expect_fail('MSI-03i plan nuevo: antes del cambio', 'invalid_input',
    format('select public.advance_installment_plan(gen_random_uuid(), %L, 1, %L, ''2026-12-15'', 100, 2)', pg_temp.s('s1'), pg_temp.s('da')));
  -- El adelanto solo cambia de descripción (D30)
  perform pg_temp.expect_fail('MSI-03j cambiar el importe del adelanto', 'plan_change_linked',
    format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-16'', 900, %L, %L, null)',
      pg_temp.s('adv1'), pg_temp.s('da'), pg_temp.s('ta')));
  perform public.update_transaction(gen_random_uuid(), pg_temp.s('adv1'), 1, '2026-12-16', 1000, pg_temp.s('da'),
    pg_temp.s('ta'), null, 'Adelanto pantalla');
  perform pg_temp.expect_fail('MSI-03k reemplazar el adelanto', 'plan_change_linked',
    format('select public.replace_transaction(gen_random_uuid(), %L, 2, ''2026-12-16'', 1000, %L, %L, null)',
      pg_temp.s('adv1'), pg_temp.s('da'), pg_temp.s('ta')));
  raise notice 'OK MSI-02, MSI-03';
end $$;

-- ---------------------------------------------------------------------
-- MSI-04: liquidar lo que falta (2,000)
-- ---------------------------------------------------------------------
select set_config('t.r_a2', public.advance_installment_plan(gen_random_uuid(), pg_temp.s('s1'), 1, pg_temp.s('da'),
  '2026-12-16', 2000)::text, true);
select set_config('t.adv2', current_setting('t.r_a2')::jsonb -> 'result' ->> 'transaction_id', true);

reset role;
do $$
declare r jsonb := current_setting('t.r_a2')::jsonb -> 'result';
begin
  perform pg_temp.expect_text('MSI-04 liquidado', r ->> 'liquidated', 'true');
  perform pg_temp.expect_text('MSI-04 sin plan nuevo', r ->> 'new_plan_id', null);
  perform pg_temp.expect('MSI-04 sin planes activos', pg_temp.active_plans(), 0);
  perform pg_temp.expect('MSI-04 corte 5 ene sin mensualidad', pg_temp.cyn('2027-01-05', 'installments'), 0);
  perform pg_temp.expect('MSI-04 corte 5 dic se queda', pg_temp.cyn('2026-12-05', 'installments'), 1000);
  perform pg_temp.expect('MSI-04 tarjeta', pg_temp.bal(pg_temp.s('ta')), -3000);
  perform pg_temp.check_all('MSI-04');
  raise notice 'OK MSI-04';
end $$;

-- ---------------------------------------------------------------------
-- MSI-05: anular en orden regresa todo como estaba
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('MSI-05a anular primero el adelanto viejo', 'plan_change_order',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('adv1'), pg_temp.ver(pg_temp.s('adv1'))));
select public.void_transaction(gen_random_uuid(), pg_temp.s('adv2'), pg_temp.ver(pg_temp.s('adv2')), 'Prueba');

reset role;
do $$
begin
  perform pg_temp.expect_text('MSI-05 plan nuevo activo otra vez', (select p.status from public.installment_plans p where p.id = pg_temp.s('s1')), 'active');
  perform pg_temp.expect('MSI-05 corte 5 ene', pg_temp.cyn('2027-01-05', 'installments'), 1000);
  perform pg_temp.check_all('MSI-05a');
end $$;

select pg_temp.as_user('a');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('adv1'), pg_temp.ver(pg_temp.s('adv1')), 'Prueba');

reset role;
do $$
begin
  perform pg_temp.expect_text('MSI-05 plan nuevo cancelado', (select p.status from public.installment_plans p where p.id = pg_temp.s('s1')), 'cancelled');
  perform pg_temp.expect_text('MSI-05 plan original activo', (select p.status from public.installment_plans p where p.id = pg_temp.s('p1')), 'active');
  perform pg_temp.expect('MSI-05 sin datos de cierre', (select count(*) from public.installment_plans p where p.id = pg_temp.s('p1') and p.closed_on is null), 1);
  perform pg_temp.expect('MSI-05 corte 5 ene', pg_temp.cyn('2027-01-05', 'installments'), 1000);
  perform pg_temp.expect('MSI-05 corte 5 mar', pg_temp.cyn('2027-03-05', 'installments'), 1000);
  perform pg_temp.expect('MSI-05 tarjeta', pg_temp.bal(pg_temp.s('ta')), -6000);
  perform pg_temp.expect('MSI-05 débito', pg_temp.bal(pg_temp.s('da')), 50000);
  perform pg_temp.check_all('MSI-05');
  raise notice 'OK MSI-05';
end $$;

-- ---------------------------------------------------------------------
-- MSI-06: reestructura: lo que falta (3,000) a 6 mensualidades
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('MSI-06a reestructura sin mensualidades', 'invalid_input',
  format('select public.restructure_installment_plan(gen_random_uuid(), %L, %s, ''2026-12-16'', null)',
    pg_temp.s('p1'), pg_temp.plv(pg_temp.s('p1'))));
select set_config('t.s2', public.restructure_installment_plan(gen_random_uuid(), pg_temp.s('p1'), pg_temp.plv(pg_temp.s('p1')),
  '2026-12-16', 6) -> 'result' ->> 'new_plan_id', true);

reset role;
do $$
begin
  perform pg_temp.expect_text('MSI-06 por reestructura', (select p.close_reason from public.installment_plans p where p.id = pg_temp.s('p1')), 'restructure');
  perform pg_temp.expect('MSI-06 lo que falta', (select p.total_amount from public.installment_plans p where p.id = pg_temp.s('s2')), 3000);
  perform pg_temp.expect('MSI-06 corte 5 ene', pg_temp.cyn('2027-01-05', 'installments'), 500);
  perform pg_temp.expect('MSI-06 corte 5 jun', pg_temp.cyn('2027-06-05', 'installments'), 500);
  perform pg_temp.expect('MSI-06 corte 5 jul', pg_temp.cyn('2027-07-05', 'installments'), 0);
  perform pg_temp.expect('MSI-06 no mueve dinero', pg_temp.bal(pg_temp.s('ta')), -6000);
  perform pg_temp.check_all('MSI-06');
  raise notice 'OK MSI-06';
end $$;

-- SEC: B no cambia los MSI de A; X no ve nada
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('SEC-75 B reestructura MSI de A', 'forbidden',
  format('select public.restructure_installment_plan(gen_random_uuid(), %L, 1, ''2026-12-16'', 3)', pg_temp.s('s2')));
select pg_temp.expect_fail('SEC-76 B devuelve compra de A', 'forbidden',
  format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-16'', 100, 6)', pg_temp.s('m1')));
reset role;
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-77 adelanto ajeno', 'not_found',
  format('select public.advance_installment_plan(gen_random_uuid(), %L, 1, %L, ''2026-12-16'', 100, 2)', pg_temp.s('s2'), pg_temp.s('da')));
select pg_temp.expect_fail('SEC-78 reestructura ajena', 'not_found',
  format('select public.restructure_installment_plan(gen_random_uuid(), %L, 1, ''2026-12-16'', 3)', pg_temp.s('s2')));
select pg_temp.expect_fail('SEC-79 devolución ajena', 'not_found',
  format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-16'', 100, 6)', pg_temp.s('m1')));
select pg_temp.expect_fail('SEC-80 escribir planes directo', '42501',
  format('update public.installment_plans set status = ''closed'' where id = %L', pg_temp.s('s2')));
do $$
begin
  perform pg_temp.expect('SEC-81 X no ve planes', (select count(*) from public.installment_plans), 0);
  raise notice 'OK SEC-81';
end $$;

-- ---------------------------------------------------------------------
-- MSI-07: devolución parcial de 1,200; el banco deja 6 mensualidades
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('MSI-07a devolución parcial sin mensualidades', 'invalid_input',
  format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-16'', 1200)', pg_temp.s('m1')));
select set_config('t.r_f1', public.record_refund(gen_random_uuid(), pg_temp.s('m1'), '2026-12-16', 1200, 6)::text, true);
select set_config('t.ref1', current_setting('t.r_f1')::jsonb -> 'result' ->> 'id', true);
select set_config('t.s3', current_setting('t.r_f1')::jsonb -> 'result' -> 'plan' ->> 'new_plan_id', true);

reset role;
do $$
begin
  perform pg_temp.expect_text('MSI-07 tipo', (select t.type from public.transactions t where t.id = pg_temp.s('ref1')), 'refund');
  perform pg_temp.expect_text('MSI-07 cierra el plan vigente', (select t.closes_plan_id::text from public.transactions t where t.id = pg_temp.s('ref1')), pg_temp.s('s2')::text);
  perform pg_temp.expect_text('MSI-07 por devolución', (select p.close_reason from public.installment_plans p where p.id = pg_temp.s('s2')), 'refund');
  perform pg_temp.expect('MSI-07 lo que queda', (select p.total_amount from public.installment_plans p where p.id = pg_temp.s('s3')), 1800);
  perform pg_temp.expect('MSI-07 corte 5 ene', pg_temp.cyn('2027-01-05', 'installments'), 300);
  perform pg_temp.expect('MSI-07 tarjeta', pg_temp.bal(pg_temp.s('ta')), -4800);
  -- D39: baja el gasto de la categoría; no es ingreso
  perform pg_temp.expect('MSI-07 gasto neto de la categoría', pg_temp.catsum(pg_temp.cat('Entretenimiento'), pg_temp.s('oa')), 4800);
  perform pg_temp.expect('MSI-07 la compra no cambia', (select t.amount from public.transactions t where t.id = pg_temp.s('m1')), 6000);
  -- Todo lo devuelto bajó el plan: no paga cortes
  perform pg_temp.expect('MSI-07 no paga cortes', pg_temp.cyn('2026-10-05', 'payments_applied'), 0);
  perform pg_temp.check_all('MSI-07');
  raise notice 'OK MSI-07';
end $$;

-- ---------------------------------------------------------------------
-- MSI-08: devolución del resto (4,800): cancela el plan; lo que pasa de
-- lo que faltaba (3,000) es saldo a favor que paga los cortes
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('MSI-08a devolver de más', 'refund_exceeded',
  format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-16'', 4800.01)', pg_temp.s('m1')));
select set_config('t.ref2', public.record_refund(gen_random_uuid(), pg_temp.s('m1'), '2026-12-16', 4800) -> 'result' ->> 'id', true);
select pg_temp.expect_fail('MSI-08b anular la compra con devoluciones', 'refund_linked',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('m1'), pg_temp.ver(pg_temp.s('m1'))));
select pg_temp.expect_fail('MSI-08c editar una devolución', 'invalid_input',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-16'', 4800, %L, null, %L)',
    pg_temp.s('ref2'), pg_temp.s('ta'), pg_temp.cat('Entretenimiento')));

reset role;
do $$
begin
  perform pg_temp.expect('MSI-08 sin planes activos', pg_temp.active_plans(), 0);
  perform pg_temp.expect('MSI-08 absorbió solo lo que faltaba', (select p.absorbed_amount from public.installment_plans p where p.id = pg_temp.s('s3')), 1800);
  perform pg_temp.expect('MSI-08 tarjeta en cero', pg_temp.bal(pg_temp.s('ta')), 0);
  perform pg_temp.expect('MSI-08 categoría en cero', pg_temp.catsum(pg_temp.cat('Entretenimiento'), pg_temp.s('oa')), 0);
  perform pg_temp.expect('MSI-08 paga oct', pg_temp.cyn('2026-10-05', 'payments_applied'), 1000);
  perform pg_temp.expect('MSI-08 paga nov', pg_temp.cyn('2026-11-05', 'payments_applied'), 1000);
  perform pg_temp.expect_text('MSI-08 dic pagado', pg_temp.cy('2026-12-05', 'status'), 'paid');
  perform pg_temp.expect('MSI-08 nada en ene', pg_temp.cyn('2027-01-05', 'amount_due'), 0);
  perform pg_temp.check_all('MSI-08');
  raise notice 'OK MSI-08';
end $$;

-- ---------------------------------------------------------------------
-- MSI-09: anular las devoluciones y luego la compra (TC-13 con cadena)
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('ref2'), 1, 'Prueba');
reset role;
do $$
begin
  perform pg_temp.expect_text('MSI-09 vuelve el plan de 1,800', (select p.status from public.installment_plans p where p.id = pg_temp.s('s3')), 'active');
  perform pg_temp.expect('MSI-09 tarjeta', pg_temp.bal(pg_temp.s('ta')), -4800);
  perform pg_temp.check_all('MSI-09a');
end $$;
select pg_temp.as_user('a');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('ref1'), 1, 'Prueba');
reset role;
do $$
begin
  perform pg_temp.expect_text('MSI-09 se cancela el de 1,800', (select p.status from public.installment_plans p where p.id = pg_temp.s('s3')), 'cancelled');
  perform pg_temp.expect_text('MSI-09 vuelve el de la reestructura', pg_temp.active_plan()::text, pg_temp.s('s2')::text);
  perform pg_temp.expect('MSI-09 corte 5 ene', pg_temp.cyn('2027-01-05', 'installments'), 500);
  perform pg_temp.check_all('MSI-09b');
end $$;
select pg_temp.as_user('a');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('m1'), pg_temp.ver(pg_temp.s('m1')), 'Prueba');
reset role;
do $$
begin
  perform pg_temp.expect('MSI-09 toda la cadena cancelada',
    (select count(*) from public.installment_plans p
     where (p.id = pg_temp.s('p1') or p.origin_plan_id = pg_temp.s('p1')) and p.status <> 'cancelled'), 0);
  perform pg_temp.expect('MSI-09 sin mensualidades en oct', pg_temp.cyn('2026-10-05', 'installments'), 0);
  perform pg_temp.expect('MSI-09 sin mensualidades en ene', pg_temp.cyn('2027-01-05', 'installments'), 0);
  perform pg_temp.expect('MSI-09 tarjeta', pg_temp.bal(pg_temp.s('ta')), 0);
  perform pg_temp.check_all('MSI-09');
  raise notice 'OK MSI-09';
end $$;

-- ---------------------------------------------------------------------
-- REF: devolución de una compra con débito (D38, D39)
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.r1', (public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-10', 900,
  pg_temp.s('da'), null, pg_temp.cat('Súper y despensa')) -> 'result' ->> 'id'), true);
select set_config('t.r1ref', (public.record_refund(gen_random_uuid(), pg_temp.s('r1'), '2026-12-12', 300) -> 'result' ->> 'id'), true);
select set_config('t.inc', (public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'income', '2026-12-10', 100,
  pg_temp.s('da'), null, (select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.kind = 'income'
                          and c.system_key is null and not c.is_member_internal limit 1)) -> 'result' ->> 'id'), true);

do $$
begin
  perform pg_temp.expect('REF-01 débito', pg_temp.bal(pg_temp.s('da')), 50000 - 900 + 300 + 100);
  perform pg_temp.expect_fail('REF-02 antes de la compra', 'invalid_input',
    format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-09'', 100)', pg_temp.s('r1')));
  perform pg_temp.expect_fail('REF-03 fecha futura', 'invalid_input',
    format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-17'', 100)', pg_temp.s('r1')));
  perform pg_temp.expect_fail('REF-04 de más', 'refund_exceeded',
    format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-12'', 600.01)', pg_temp.s('r1')));
  perform pg_temp.expect_fail('REF-05 de un ingreso', 'invalid_input',
    format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-12'', 50)', pg_temp.s('inc')));
  perform pg_temp.expect_fail('REF-06 de una devolución', 'invalid_input',
    format('select public.record_refund(gen_random_uuid(), %L, ''2026-12-12'', 50)', pg_temp.s('r1ref')));
  perform pg_temp.expect_fail('REF-07 compra por debajo de lo devuelto', 'refund_linked',
    format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-10'', 200, %L, null, %L)',
      pg_temp.s('r1'), pg_temp.s('da'), pg_temp.cat('Súper y despensa')));
  perform pg_temp.expect_fail('REF-08 compra a otra categoría', 'refund_linked',
    format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-10'', 900, %L, null, %L)',
      pg_temp.s('r1'), pg_temp.s('da'), pg_temp.cat('Entretenimiento')));
  perform pg_temp.expect_fail('REF-09 reemplazar la devolución', 'invalid_input',
    format('select public.replace_transaction(gen_random_uuid(), %L, 1, ''2026-12-12'', 300, %L, null, %L)',
      pg_temp.s('r1ref'), pg_temp.s('da'), pg_temp.cat('Súper y despensa')));
  perform pg_temp.expect_fail('REF-10 anular la compra', 'refund_linked',
    format('select public.void_transaction(gen_random_uuid(), %L, 1, ''x'')', pg_temp.s('r1')));
  raise notice 'OK REF-01..10';
end $$;

reset role;
do $$
begin
  perform pg_temp.expect('REF-11 gasto neto', pg_temp.catsum(pg_temp.cat('Súper y despensa'), pg_temp.s('oa')), 600);
  perform pg_temp.expect_text('REF-11 sin plan', (select t.closes_plan_id::text from public.transactions t where t.id = pg_temp.s('r1ref')), null);
  perform pg_temp.check_all('REF');
  raise notice 'OK REF-11';
end $$;

select pg_temp.as_user('a');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('r1ref'), 1, 'Prueba');
select public.void_transaction(gen_random_uuid(), pg_temp.s('r1'), 1, 'Prueba');
do $$
begin
  perform pg_temp.expect('REF-12 anular en orden', pg_temp.bal(pg_temp.s('da')), 50100);
  raise notice 'OK REF-12';
end $$;

-- ---------------------------------------------------------------------
-- PER: perdonar lo que falta de un acuerdo (D40)
-- ---------------------------------------------------------------------
select set_config('t.loan', (public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'loan', '2026-12-01', 3000,
  pg_temp.s('da'), pg_temp.s('db'), null, 'Préstamo a B') -> 'result' ->> 'id'), true);
reset role;
select set_config('t.sab', (select a.id::text from public.accounts a
                            where a.kind = 'owner_balance' and a.owner_id = pg_temp.s('oa') and a.counterpart_owner_id = pg_temp.s('ob')), true);
select set_config('t.sba', (select a.id::text from public.accounts a
                            where a.kind = 'owner_balance' and a.owner_id = pg_temp.s('ob') and a.counterpart_owner_id = pg_temp.s('oa')), true);

select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.g1', (public.propose_agreement(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa'),
  'Préstamo de diciembre', 3000, 'single', null, null, '2026-12-30') -> 'result' ->> 'agreement_id'), true);
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.respond_agreement(gen_random_uuid(), pg_temp.s('g1'), pg_temp.agv(pg_temp.s('g1')), true);
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.pay_agreement(gen_random_uuid(), pg_temp.s('g1'), '2026-12-10', pg_temp.s('db'), pg_temp.s('da'), 1000);
select pg_temp.expect_fail('PER-01 quien debe no perdona', 'forbidden',
  format('select public.forgive_agreement(gen_random_uuid(), %L, %s)', pg_temp.s('g1'), pg_temp.agv(pg_temp.s('g1'))));
do $$
begin
  perform pg_temp.expect_text('PER-01 B no ve la opción', pg_temp.ag(pg_temp.s('g1')) ->> 'can_forgive', 'false');
end $$;

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-82 perdonar ajeno', 'not_found',
  format('select public.forgive_agreement(gen_random_uuid(), %L, 1)', pg_temp.s('g1')));

reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
begin
  perform pg_temp.expect_text('PER-02 A ve la opción', pg_temp.ag(pg_temp.s('g1')) ->> 'can_forgive', 'true');
  perform pg_temp.expect_fail('PER-02 versión vieja', 'conflict',
    format('select public.forgive_agreement(gen_random_uuid(), %L, 1)', pg_temp.s('g1')));
  perform pg_temp.expect_fail('PER-02 fecha futura', 'invalid_input',
    format('select public.forgive_agreement(gen_random_uuid(), %L, %s, ''2026-12-17'')', pg_temp.s('g1'), pg_temp.agv(pg_temp.s('g1'))));
end $$;
select set_config('t.rqf', gen_random_uuid()::text, true);
select set_config('t.fv', pg_temp.agv(pg_temp.s('g1'))::text, true);
select set_config('t.r_fg', public.forgive_agreement(pg_temp.s('rqf'), pg_temp.s('g1'), current_setting('t.fv')::integer)::text, true);
select set_config('t.fg1', current_setting('t.r_fg')::jsonb -> 'result' ->> 'transaction_id', true);

do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect('PER-03 perdonó lo que faltaba', (current_setting('t.r_fg')::jsonb -> 'result' ->> 'forgiven')::numeric, 2000);
  perform pg_temp.expect_text('PER-03 perdonado', v ->> 'display_status', 'forgiven');
  perform pg_temp.expect('PER-03 nada pendiente', (v ->> 'remaining')::numeric, 0);
  perform pg_temp.expect('PER-03 lo perdonado', (v ->> 'forgiven')::numeric, 2000);
  perform pg_temp.expect('PER-03 lo pagado no incluye lo perdonado', (v ->> 'paid')::numeric, 1000);
  perform pg_temp.expect_text('PER-03 ya no se puede perdonar', v ->> 'can_forgive', 'false');
  perform pg_temp.expect('PER-03 aparece en los movimientos del acuerdo',
    (select count(*) from jsonb_array_elements(v -> 'payments') e where e ->> 'type' = 'forgiveness'), 1);
  perform pg_temp.expect_text('PER-03 reintento',
    public.forgive_agreement(pg_temp.s('rqf'), pg_temp.s('g1'), current_setting('t.fv')::integer) ->> 'status', 'replayed');
end $$;

reset role;
do $$
begin
  perform pg_temp.expect('PER-04 saldo entre ustedes en cero', pg_temp.bal(pg_temp.s('sab')), 0);
  perform pg_temp.expect('PER-04 espejo', pg_temp.bal(pg_temp.s('sba')), 0);
  -- D40 como D22: apoyo dado de quien perdona, apoyo recibido de quien debía
  perform pg_temp.expect('PER-04 apoyo dado de A', pg_temp.catsum(pg_temp.syscat('support_given'), pg_temp.s('oa')), 2000);
  perform pg_temp.expect('PER-04 apoyo recibido de B', pg_temp.catsum(pg_temp.syscat('support_received'), pg_temp.s('ob')), -2000);
  perform pg_temp.expect('PER-04 no mueve dinero', pg_temp.bal(pg_temp.s('da')), 50100 - 3000 + 1000);
  perform pg_temp.check_all('PER-04');
  raise notice 'OK PER-01..04';
end $$;

-- Solo quien perdonó lo anula
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('PER-05 quien debía no anula el perdón', 'forbidden',
  format('select public.void_transaction(gen_random_uuid(), %L, 1, ''x'')', pg_temp.s('fg1')));
select pg_temp.expect_fail('PER-05 no se edita', 'invalid_input',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-16'', 100, %L, %L, null)',
    pg_temp.s('fg1'), pg_temp.s('sba'), pg_temp.s('sab')));
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('fg1'), 1, 'Prueba');
do $$
declare v jsonb := pg_temp.ag(pg_temp.s('g1'));
begin
  perform pg_temp.expect_text('PER-06 vuelve a aceptado', v ->> 'display_status', 'accepted');
  perform pg_temp.expect('PER-06 vuelve lo pendiente', (v ->> 'remaining')::numeric, 2000);
  perform pg_temp.expect('PER-06 saldo entre ustedes', pg_temp.bal(pg_temp.s('sab')), 2000);
end $$;
select public.forgive_agreement(gen_random_uuid(), pg_temp.s('g1'), pg_temp.agv(pg_temp.s('g1')), '2026-12-15', 'Ya no me debes');

-- Un acuerdo propuesto no se perdona
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.g2', (public.propose_agreement(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), pg_temp.s('oa'),
  'Otra cosa', 500, 'tbd') -> 'result' ->> 'agreement_id'), true);
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('PER-07 acuerdo sin aceptar', 'agreement_state',
  format('select public.forgive_agreement(gen_random_uuid(), %L, %s)', pg_temp.s('g2'), pg_temp.agv(pg_temp.s('g2'))));

reset role;
do $$
begin
  perform pg_temp.expect('PER-08 saldo final', pg_temp.bal(pg_temp.s('sab')), 0);
  perform pg_temp.expect_text('PER-08 perdonado', (select private.agreement_summary(pg_temp.s('g1'), date '2026-12-16',
    (select m.id from public.household_members m where m.user_id = pg_temp.s('a'))) ->> 'display_status'), 'forgiven');
  raise notice 'OK PER-05..08';
end $$;

-- ---------------------------------------------------------------------
-- Invariantes y auditoría
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  perform pg_temp.check_all('FINAL');
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_planning_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-7: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_debt_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-9: %', v_bad; end if;
  if not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'installment_plans'
                 and l.action = 'update') then
    raise exception 'FALLA AUD 3C';
  end if;
  raise notice 'OK invariantes y auditoría (3C)';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
