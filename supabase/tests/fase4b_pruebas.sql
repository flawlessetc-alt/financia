-- =====================================================================
-- FINANCIA · Pruebas de la entrega 4B (calendario, faltantes y cierre)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   DA (débito de A) 20,000, EA (efectivo de A) 5,000 y DB (débito de B)
--   8,000 desde el 1 oct.
--   T "Tanda oficina": A administra; 1,000 por turno, mensual desde el
--   1 nov; 4 turnos: 1 Juan (1 nov), 2 Pedro (1 dic), 3 A (1 ene),
--   4 B (1 feb). Bolsa 4,000. El dinero se guarda en DA.
--     Ronda 1: los cuatro aportan; se entregan 4,000 a Juan (3 nov).
--     Ronda 2: Juan y A aportan el 1 dic; Pedro y B no → faltantes.
--     A cubre a Pedro (E.10) y a B (D45) el 16 dic. Se entregan a Pedro
--     3,000 y luego 1,000 (entrega en partes).
--   Cifras finales esperadas (escritas antes de programar):
--     DA 16,000 · DB 7,000 · caja 0 · Tanda con Juan +2,000 · con Pedro
--     +2,000 · con A −2,000 · con B −2,000 · A con la tanda +2,000 ·
--     B con la tanda +2,000 · "Pedro te debe" +1,000 · B le debe a A
--     1,000 · patrimonio de la tanda 0.
--   T3 "Tanda corta": A administra, Luis y A, 500 por turno, 2 rondas;
--   todo se aporta y se entrega → se cierra.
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

create function pg_temp.tm(p_tanda uuid, p_name text) returns uuid language sql stable as $$
  select m.id from public.tanda_members m
  where m.tanda_id = p_tanda
    and coalesce((select o.display_name from public.economic_owners o where o.id = m.owner_id),
                 (select c.name from public.counterparties c where c.id = m.counterparty_id)) = p_name;
$$;

create function pg_temp.tmo(p_tanda uuid, p_owner uuid) returns uuid language sql stable as $$
  select m.id from public.tanda_members m where m.tanda_id = p_tanda and m.owner_id = p_owner;
$$;

create function pg_temp.tma(p_member uuid) returns uuid language sql stable as $$
  select m.balance_account_id from public.tanda_members m where m.id = p_member;
$$;

-- Saldo de un titular con otro (owner_balance).
create function pg_temp.pair(p_owner uuid, p_other uuid) returns uuid language sql stable as $$
  select a.id from public.accounts a where a.owner_id = p_owner and a.counterpart_owner_id = p_other and a.kind = 'owner_balance';
$$;

create function pg_temp.fund_worth(p_fund uuid) returns numeric language sql stable as $$
  select coalesce(sum(pg_temp.bal(a.id)), 0) from public.accounts a where a.owner_id = p_fund;
$$;

create function pg_temp.tv(p_tanda uuid) returns integer language sql stable as $$
  select t.version from public.tandas t where t.id = p_tanda;
$$;

-- Fila de un participante o de una ronda en el detalle.
create function pg_temp.mem(v jsonb, p_member uuid) returns jsonb language sql immutable as $$
  select e from jsonb_array_elements(v -> 'members') e where (e ->> 'id')::uuid = p_member;
$$;

create function pg_temp.cell(v jsonb, p_round integer, p_member uuid) returns jsonb language sql immutable as $$
  select c from jsonb_array_elements(v -> 'rounds' -> (p_round - 1) -> 'cells') c where (c ->> 'tanda_member_id')::uuid = p_member;
$$;

create function pg_temp.check_all(p_id text) returns void language plpgsql as $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV libro: %', p_id, v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_tanda_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV-4: %', p_id, v_bad; end if;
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
    and p.proname in ('tanda_pot', 'tanda_delivered', 'tanda_paid', 'tanda_schedule', 'tanda_close_issues',
                      'tanda_occurrences', 'tandas_export', 'build_personal_export', 'build_personal_export_3b',
                      'view_occurrences', 'check_tanda_link', 'check_tanda_after', 'check_tanda_invariants', 'write_entries')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('cover_tanda_shortfall', 'close_tanda', 'record_tanda_payout', 'tandas_overview', 'tanda_detail',
                      'planned_occurrences', 'availability', 'create_tanda', 'record_tanda_contribution')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  if has_table_privilege('authenticated', 'public.tanda_members', 'update') then
    raise exception 'FALLA SEC-04: escritura directa';
  end if;
  raise notice 'OK SEC-01..04 (4B)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba4b.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba4b.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba4b.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 4B') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('f', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba4b.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 4B') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hmb', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 8000, '2026-10-01') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 20000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ea', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'cash', 'Efectivo A', 5000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 50000, 'Banco', '1234', '2026-10-01') -> 'result' ->> 'account_id'), true);

-- ---------------------------------------------------------------------
-- T3 "Tanda corta": todo se aporta, se entrega y se cierra (CLS)
-- ---------------------------------------------------------------------
select set_config('t.r_t3', public.create_tanda(gen_random_uuid(), pg_temp.s('h1'), 'Tanda corta', 500, 'monthly', '2026-11-01',
  pg_temp.s('ea'), jsonb_build_array(jsonb_build_object('name', 'Luis'), jsonb_build_object('owner_id', pg_temp.s('oa'))))::text, true);
select set_config('t.t3', current_setting('t.r_t3')::jsonb -> 'result' ->> 'id', true),
       set_config('t.f3', current_setting('t.r_t3')::jsonb -> 'result' ->> 'fund_owner_id', true);
reset role;
select set_config('t.m3l', pg_temp.tm(pg_temp.s('t3'), 'Luis')::text, true),
       set_config('t.m3a', pg_temp.tmo(pg_temp.s('t3'), pg_temp.s('oa'))::text, true);
select pg_temp.as_user('a');
set local role authenticated;
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t3'), pg_temp.s('m3l'), '2026-11-01', 500);
select set_config('t.c3a1', public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t3'), pg_temp.s('m3a'), '2026-11-01', 500, pg_temp.s('ea')) -> 'result' ->> 'id', true);
select public.record_tanda_payout(gen_random_uuid(), pg_temp.s('t3'), 1, '2026-11-02', 1000);
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t3'), pg_temp.s('m3l'), '2026-12-01', 500);

-- CLS-01 todavía no cuadra: dice qué falta
select pg_temp.expect_fail('CLS-01 cerrar con pendientes', 'tanda_not_settled',
  format('select public.close_tanda(gen_random_uuid(), %L, %s)', pg_temp.s('t3'), pg_temp.tv(pg_temp.s('t3'))));
do $$
declare v jsonb := public.tanda_detail(pg_temp.s('t3'));
begin
  perform pg_temp.expect_text('CLS-01 no se puede cerrar', v ->> 'can_close', 'false');
  perform pg_temp.expect('CLS-01 falta la ronda 2', (select (e ->> 'missing')::numeric from jsonb_array_elements(v -> 'close_issues') e
                                                     where e ->> 'code' = 'round' and (e ->> 'round_no')::int = 2), 1000);
  perform pg_temp.expect('CLS-01 hay dinero en la caja', (select (e ->> 'amount')::numeric from jsonb_array_elements(v -> 'close_issues') e
                                                           where e ->> 'code' = 'custody'), 500);
  perform pg_temp.expect('CLS-01 la tanda le debe a A', (select (e ->> 'tanda_owes')::numeric from jsonb_array_elements(v -> 'close_issues') e
                                                          where e ->> 'code' = 'member' and (e ->> 'tanda_member_id')::uuid = pg_temp.s('m3a')), 500);
  raise notice 'OK CLS-01';
end $$;

select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t3'), pg_temp.s('m3a'), '2026-12-01', 500, pg_temp.s('ea'));
select public.record_tanda_payout(gen_random_uuid(), pg_temp.s('t3'), 2, '2026-12-02', 1000, pg_temp.s('ea'));
select pg_temp.expect_fail('CLS-02 versión vieja', 'conflict',
  format('select public.close_tanda(gen_random_uuid(), %L, %s)', pg_temp.s('t3'), pg_temp.tv(pg_temp.s('t3')) - 1));
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('CLS-03 B no administra', 'forbidden',
  format('select public.close_tanda(gen_random_uuid(), %L, %s)', pg_temp.s('t3'), pg_temp.tv(pg_temp.s('t3'))));
reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb := public.tanda_detail(pg_temp.s('t3'));
begin
  perform pg_temp.expect_text('CLS-04 ya se puede cerrar', v ->> 'can_close', 'true');
  perform pg_temp.expect('CLS-04 sin pendientes', jsonb_array_length(v -> 'close_issues'), 0);
  perform pg_temp.expect_text('CLS-04 resumen: lista para cerrar',
    (select e ->> 'ready_to_close' from jsonb_array_elements(public.tandas_overview(pg_temp.s('h1')) -> 'tandas') e
     where (e ->> 'id')::uuid = pg_temp.s('t3')), 'true');
end $$;
select public.close_tanda(gen_random_uuid(), pg_temp.s('t3'), pg_temp.tv(pg_temp.s('t3')));
select pg_temp.expect_fail('CLS-05 aportar a una tanda cerrada', 'tanda_state',
  format('select public.record_tanda_contribution(gen_random_uuid(), %L, %L, ''2026-12-10'', 500)', pg_temp.s('t3'), pg_temp.s('m3l')));
select pg_temp.expect_fail('CLS-06 anular en una tanda cerrada', 'tanda_state',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('c3a1'), pg_temp.ver(pg_temp.s('c3a1'))));
select pg_temp.expect_fail('CLS-07 cerrar otra vez', 'tanda_state',
  format('select public.close_tanda(gen_random_uuid(), %L, %s)', pg_temp.s('t3'), pg_temp.tv(pg_temp.s('t3'))));
do $$
declare v jsonb := public.tanda_detail(pg_temp.s('t3'));
begin
  perform pg_temp.expect_text('CLS-08 cerrada', v ->> 'status', 'closed');
  perform pg_temp.expect('CLS-08 ya no se anula nada', (select count(*) from jsonb_array_elements(v -> 'movements') e
                                                         where (e ->> 'can_void')::boolean), 0);
  perform pg_temp.expect('CLS-08 sin compromisos de una tanda cerrada',
    (select count(*) from public.planned_occurrences(pg_temp.s('h1'), '2026-11-01', '2027-01-31') p
     where p.item_id = pg_temp.s('t3')), 0);
end $$;
reset role;
do $$
begin
  perform pg_temp.expect_text('CLS-08 fondo cerrado', (select o.status from public.economic_owners o where o.id = pg_temp.s('f3')), 'closed');
  perform pg_temp.expect('CLS-08 EA sin cambio', pg_temp.bal(pg_temp.s('ea')), 5000);
  perform pg_temp.expect('CLS-08 patrimonio del fondo', pg_temp.fund_worth(pg_temp.s('f3')), 0);
  perform pg_temp.check_all('CLS');
  raise notice 'OK CLS-02..08';
end $$;

-- ---------------------------------------------------------------------
-- T "Tanda oficina": ronda 1 completa; ronda 2 con faltantes
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.r_t', public.create_tanda(gen_random_uuid(), pg_temp.s('h1'), 'Tanda oficina', 1000, 'monthly', '2026-11-01',
  pg_temp.s('da'), jsonb_build_array(jsonb_build_object('name', 'Juan'), jsonb_build_object('name', 'Pedro'),
                                     jsonb_build_object('owner_id', pg_temp.s('oa')), jsonb_build_object('owner_id', pg_temp.s('ob'))))::text, true);
select set_config('t.t', current_setting('t.r_t')::jsonb -> 'result' ->> 'id', true),
       set_config('t.ct', current_setting('t.r_t')::jsonb -> 'result' ->> 'custody_account_id', true),
       set_config('t.f', current_setting('t.r_t')::jsonb -> 'result' ->> 'fund_owner_id', true);
reset role;
select set_config('t.mj', pg_temp.tm(pg_temp.s('t'), 'Juan')::text, true),
       set_config('t.mp', pg_temp.tm(pg_temp.s('t'), 'Pedro')::text, true),
       set_config('t.ma', pg_temp.tmo(pg_temp.s('t'), pg_temp.s('oa'))::text, true),
       set_config('t.mb', pg_temp.tmo(pg_temp.s('t'), pg_temp.s('ob'))::text, true);

select pg_temp.as_user('a');
set local role authenticated;
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t'), pg_temp.s('mj'), '2026-11-01', 1000);
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t'), pg_temp.s('mp'), '2026-11-01', 1000);
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t'), pg_temp.s('ma'), '2026-11-01', 1000, pg_temp.s('da'));
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t'), pg_temp.s('mb'), '2026-11-02', 1000, pg_temp.s('db'));
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.record_tanda_payout(gen_random_uuid(), pg_temp.s('t'), 1, '2026-11-03', 4000);
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t'), pg_temp.s('mj'), '2026-12-01', 1000);
select public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t'), pg_temp.s('ma'), '2026-12-01', 1000, pg_temp.s('da'));

-- FAL-01 Faltantes visibles por participante y ronda (D42)
do $$
declare v jsonb := public.tanda_detail(pg_temp.s('t'));
begin
  perform pg_temp.expect('FAL-01 ronda 2 recibido', (v -> 'rounds' -> 1 ->> 'received')::numeric, 2000);
  perform pg_temp.expect('FAL-01 ronda 2 faltante', (v -> 'rounds' -> 1 ->> 'shortfall')::numeric, 2000);
  perform pg_temp.expect_text('FAL-01 Pedro en falta en la ronda 2', pg_temp.cell(v, 2, pg_temp.s('mp')) ->> 'is_shortfall', 'true');
  perform pg_temp.expect_text('FAL-01 Juan al corriente en la ronda 2', pg_temp.cell(v, 2, pg_temp.s('mj')) ->> 'is_shortfall', 'false');
  perform pg_temp.expect('FAL-01 faltante de Pedro', (pg_temp.mem(v, pg_temp.s('mp')) ->> 'shortfall')::numeric, 1000);
  perform pg_temp.expect('FAL-01 faltante de B', (pg_temp.mem(v, pg_temp.s('mb')) ->> 'shortfall')::numeric, 1000);
  perform pg_temp.expect('FAL-01 Juan sin faltante', (pg_temp.mem(v, pg_temp.s('mj')) ->> 'shortfall')::numeric, 0);
  perform pg_temp.expect('FAL-01 lo que debía haber aportado Juan', (pg_temp.mem(v, pg_temp.s('mj')) ->> 'expected_to_date')::numeric, 2000);
  perform pg_temp.expect('FAL-02 ronda 3 aún no vence', (v -> 'rounds' -> 2 ->> 'shortfall')::numeric, 0);
  perform pg_temp.expect_text('FAL-02 ronda 3 sin falta', pg_temp.cell(v, 3, pg_temp.s('mp')) ->> 'is_shortfall', 'false');
  perform pg_temp.expect('FAL-03 conciliación: esperado a hoy', (v -> 'reconciliation' ->> 'expected_to_date')::numeric, 8000);
  perform pg_temp.expect('FAL-03 conciliación: recibido', (v -> 'reconciliation' ->> 'received')::numeric, 6000);
  perform pg_temp.expect('FAL-03 conciliación: entregado', (v -> 'reconciliation' ->> 'delivered')::numeric, 4000);
  perform pg_temp.expect('FAL-03 conciliación: caja', (v -> 'reconciliation' ->> 'custody')::numeric, 2000);
  perform pg_temp.expect_text('FAL-03 la caja cuadra', v -> 'reconciliation' ->> 'custody_matches', 'true');
  perform pg_temp.expect('FAL-04 resumen: faltante', (select (e ->> 'shortfall')::numeric from jsonb_array_elements(public.tandas_overview(pg_temp.s('h1')) -> 'tandas') e
                                                      where (e ->> 'id')::uuid = pg_temp.s('t')), 2000);
  raise notice 'OK FAL-01..04';
end $$;

-- PLN Planeación y disponible (D23)
do $$
declare
  va jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
  p record;
begin
  perform pg_temp.expect('PLN-01 A: tienes', (va ->> 'real')::numeric, 23000);
  perform pg_temp.expect('PLN-01 A: su ronda 3 es en enero, no compromete hoy', (va ->> 'committed')::numeric, 0);
  perform pg_temp.expect('PLN-02 lo por cobrar de la tanda no es ingreso', (va ->> 'expected_income')::numeric, 0);
  perform pg_temp.expect('PLN-02 nada de tandas en el detalle de A',
    (select count(*) from jsonb_array_elements(va -> 'items') e where e ->> 'purpose' like 'tanda%'), 0);

  select * into p from public.planned_occurrences(pg_temp.s('h1'), '2026-12-01', '2027-02-28') x
  where x.item_id = pg_temp.s('t') and x.purpose = 'tanda_collect' and x.due_date = '2026-12-01';
  perform pg_temp.expect('PLN-03 por cobrar ronda 2: esperado', p.expected_amount, 3000);
  perform pg_temp.expect('PLN-03 por cobrar ronda 2: falta', p.pending_amount, 2000);
  perform pg_temp.expect_text('PLN-03 por cobrar es de A', p.owner_id::text, pg_temp.s('oa')::text);
  perform pg_temp.expect_text('PLN-03 vencido', p.is_overdue::text, 'true');

  select * into p from public.planned_occurrences(pg_temp.s('h1'), '2026-12-01', '2027-02-28') x
  where x.item_id = pg_temp.s('t') and x.purpose = 'tanda_contribution' and x.owner_id = pg_temp.s('ob') and x.due_date = '2026-12-01';
  perform pg_temp.expect('PLN-04 aportación de B ronda 2 pendiente', p.pending_amount, 1000);
  perform pg_temp.expect_text('PLN-04 aportación de B vencida', p.is_overdue::text, 'true');

  select * into p from public.planned_occurrences(pg_temp.s('h1'), '2026-12-01', '2027-02-28') x
  where x.item_id = pg_temp.s('t') and x.purpose = 'tanda_contribution' and x.owner_id = pg_temp.s('oa') and x.due_date = '2026-12-01';
  perform pg_temp.expect_text('PLN-04 aportación de A ronda 2 hecha', p.status, 'confirmed');

  select * into p from public.planned_occurrences(pg_temp.s('h1'), '2026-12-01', '2027-02-28') x
  where x.item_id = pg_temp.s('t') and x.purpose = 'tanda_turn' and x.owner_id = pg_temp.s('oa');
  perform pg_temp.expect('PLN-05 turno de A en enero', p.expected_amount, 4000);
  perform pg_temp.expect_text('PLN-05 turno de A fecha', p.due_date::text, '2027-01-01');
  perform pg_temp.expect('PLN-05 ni Juan ni Pedro tienen turno en Planeación',
    (select count(*) from public.planned_occurrences(pg_temp.s('h1'), '2026-11-01', '2027-02-28') x
     where x.item_id = pg_temp.s('t') and x.purpose = 'tanda_turn'), 2);
  raise notice 'OK PLN-01..05';
end $$;
reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$
declare vb jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('ob'), null);
begin
  perform pg_temp.expect('PLN-06 B: tienes', (vb ->> 'real')::numeric, 7000);
  perform pg_temp.expect('PLN-06 B: su aportación vencida es compromiso', (vb ->> 'committed')::numeric, 1000);
  perform pg_temp.expect('PLN-06 B: vencido', (vb ->> 'overdue')::numeric, 1000);
  perform pg_temp.expect('PLN-06 B: puede usar', (vb ->> 'available')::numeric, 6000);
  perform pg_temp.expect('PLN-06 B: la tanda le debe (no es disponible)', (vb ->> 'receivable')::numeric, 1000);
  perform pg_temp.expect_text('PLN-06 el pendiente enlaza a la tanda',
    (select e ->> 'item_id' from jsonb_array_elements(vb -> 'items') e where e ->> 'purpose' = 'tanda_contribution'), pg_temp.s('t')::text);
  raise notice 'OK PLN-06';
end $$;

-- COV Cubrir faltantes: validaciones
select pg_temp.expect_fail('COV-01 B no administra', 'forbidden',
  format('select public.cover_tanda_shortfall(gen_random_uuid(), %L, %L, ''2026-12-16'', 1000, %L)', pg_temp.s('t'), pg_temp.s('mp'), pg_temp.s('db')));
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('COV-02 cubrirse a sí misma', 'invalid_input',
  format('select public.cover_tanda_shortfall(gen_random_uuid(), %L, %L, ''2026-12-16'', 1000, %L)', pg_temp.s('t'), pg_temp.s('ma'), pg_temp.s('da')));
select pg_temp.expect_fail('COV-03 más de lo que falta', 'tanda_no_shortfall',
  format('select public.cover_tanda_shortfall(gen_random_uuid(), %L, %L, ''2026-12-16'', 1000.01, %L)', pg_temp.s('t'), pg_temp.s('mp'), pg_temp.s('da')));
select pg_temp.expect_fail('COV-04 Juan no debe nada', 'tanda_no_shortfall',
  format('select public.cover_tanda_shortfall(gen_random_uuid(), %L, %L, ''2026-12-16'', 1, %L)', pg_temp.s('t'), pg_temp.s('mj'), pg_temp.s('da')));
select pg_temp.expect_fail('COV-05 desde la cuenta de B', 'invalid_account',
  format('select public.cover_tanda_shortfall(gen_random_uuid(), %L, %L, ''2026-12-16'', 1000, %L)', pg_temp.s('t'), pg_temp.s('mp'), pg_temp.s('db')));
select pg_temp.expect_fail('COV-06 desde una tarjeta', 'invalid_account',
  format('select public.cover_tanda_shortfall(gen_random_uuid(), %L, %L, ''2026-12-16'', 1000, %L)', pg_temp.s('t'), pg_temp.s('mp'), pg_temp.s('ta')));
select pg_temp.expect_fail('COV-07 fecha futura', 'invalid_input',
  format('select public.cover_tanda_shortfall(gen_random_uuid(), %L, %L, ''2026-12-17'', 1000, %L)', pg_temp.s('t'), pg_temp.s('mp'), pg_temp.s('da')));

-- E.10: A cubre a Pedro 1,000 desde DA
select set_config('t.rqc', gen_random_uuid()::text, true);
select set_config('t.r_cp', public.cover_tanda_shortfall(pg_temp.s('rqc'), pg_temp.s('t'), pg_temp.s('mp'), '2026-12-16', 1000, pg_temp.s('da'))::text, true);
select set_config('t.cp', current_setting('t.r_cp')::jsonb -> 'result' ->> 'id', true),
       set_config('t.pa', current_setting('t.r_cp')::jsonb -> 'result' ->> 'cover_account_id', true);
do $$
declare
  v jsonb;
  va jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
begin
  perform pg_temp.expect_text('IDEM-03 reintento', public.cover_tanda_shortfall(pg_temp.s('rqc'), pg_temp.s('t'), pg_temp.s('mp'),
    '2026-12-16', 1000, pg_temp.s('da')) -> 'result' ->> 'id', pg_temp.s('cp')::text);
  perform pg_temp.expect('E.10 Pedro te debe (respuesta)', (current_setting('t.r_cp')::jsonb -> 'result' ->> 'owes_you')::numeric, 1000);
  perform pg_temp.expect('E.10 A: tienes baja 1,000', (va ->> 'real')::numeric, 22000);
  perform pg_temp.expect('E.10 A: te deben (A con la tanda 2,000 + Pedro 1,000)', (va ->> 'receivable')::numeric, 3000);
  v := public.tanda_detail(pg_temp.s('t'));
  perform pg_temp.expect('E.10 Pedro sin faltante', (pg_temp.mem(v, pg_temp.s('mp')) ->> 'shortfall')::numeric, 0);
  perform pg_temp.expect('E.10 Pedro cubierto', (pg_temp.mem(v, pg_temp.s('mp')) ->> 'covered')::numeric, 1000);
  perform pg_temp.expect('E.10 Pedro le debe a quien administra', (pg_temp.mem(v, pg_temp.s('mp')) ->> 'owes_admin')::numeric, 1000);
  perform pg_temp.expect_text('E.10 A puede anular la cobertura',
    (select e ->> 'can_void' from jsonb_array_elements(v -> 'movements') e where (e ->> 'id')::uuid = pg_temp.s('cp')), 'true');
end $$;
reset role;
do $$
begin
  perform pg_temp.expect('E.10 DA', pg_temp.bal(pg_temp.s('da')), 17000);
  perform pg_temp.expect('E.10 A: saldo con Pedro', pg_temp.bal(pg_temp.s('pa')), 1000);
  perform pg_temp.expect('E.10 caja', pg_temp.bal(pg_temp.s('ct')), 3000);
  perform pg_temp.expect('E.10 tanda con Pedro', pg_temp.bal(pg_temp.tma(pg_temp.s('mp'))), -2000);
  perform pg_temp.expect_text('E.10 tipo', (select t.type from public.transactions t where t.id = pg_temp.s('cp')), 'tanda_cover');
  perform pg_temp.expect('E.10 por titular: A', (select sum(e.amount) from public.transaction_entries e
                                                  where e.transaction_id = pg_temp.s('cp') and e.owner_id = pg_temp.s('oa')), 0);
  perform pg_temp.expect('E.10 por titular: tanda', (select sum(e.amount) from public.transaction_entries e
                                                      where e.transaction_id = pg_temp.s('cp') and e.owner_id = pg_temp.s('f')), 0);
  perform pg_temp.expect('E.10 cuatro líneas', (select count(*) from public.transaction_entries e where e.transaction_id = pg_temp.s('cp')), 4);
  perform pg_temp.expect('E.10 no es gasto', (select count(*) from public.transaction_entries e
                                              where e.transaction_id = pg_temp.s('cp') and e.category_id is not null), 0);
  perform pg_temp.expect_text('E.10 saldo con Pedro: contraparte', (select a.kind || '/' || c.name from public.accounts a
                                                                    join public.counterparties c on c.id = a.counterparty_id
                                                                    where a.id = pg_temp.s('pa')), 'external_balance/Pedro');
  perform pg_temp.expect('IDEM-03 sin duplicado', (select count(*) from public.transactions t where t.type = 'tanda_cover'), 1);
  perform pg_temp.check_all('E.10');
  raise notice 'OK E.10 (Pedro) e IDEM-03';
end $$;

-- D45: A cubre a B 1,000 desde DA
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.cb', public.cover_tanda_shortfall(gen_random_uuid(), pg_temp.s('t'), pg_temp.s('mb'), '2026-12-16', 1000, pg_temp.s('da')) -> 'result' ->> 'id', true);
reset role;
do $$
begin
  perform pg_temp.expect('D45 DA', pg_temp.bal(pg_temp.s('da')), 16000);
  perform pg_temp.expect('D45 DB sin cambio', pg_temp.bal(pg_temp.s('db')), 7000);
  perform pg_temp.expect('D45 caja', pg_temp.bal(pg_temp.s('ct')), 4000);
  perform pg_temp.expect('D45 B le debe a A', pg_temp.bal(pg_temp.pair(pg_temp.s('oa'), pg_temp.s('ob'))), 1000);
  perform pg_temp.expect('D45 espejo', pg_temp.bal(pg_temp.pair(pg_temp.s('ob'), pg_temp.s('oa'))), -1000);
  perform pg_temp.expect('D45 la tanda le debe a B', pg_temp.bal(pg_temp.pair(pg_temp.s('ob'), pg_temp.s('f'))), 2000);
  perform pg_temp.expect('D45 tanda con B', pg_temp.bal(pg_temp.tma(pg_temp.s('mb'))), -2000);
  perform pg_temp.expect('D45 seis líneas', (select count(*) from public.transaction_entries e where e.transaction_id = pg_temp.s('cb')), 6);
  perform pg_temp.check_all('D45');
  raise notice 'OK D45';
end $$;
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('D45 B no anula la cobertura', 'forbidden',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('cb'), pg_temp.ver(pg_temp.s('cb'))));
do $$
declare vb jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('ob'), null);
begin
  perform pg_temp.expect('D45 B: ya no hay compromiso de la ronda 2', (vb ->> 'committed')::numeric, 0);
  perform pg_temp.expect('D45 B: puede usar', (vb ->> 'available')::numeric, 7000);
  perform pg_temp.expect('D45 B: le debe a A', (vb ->> 'payable')::numeric, 1000);
  perform pg_temp.expect('D45 B: la tanda le debe', (vb ->> 'receivable')::numeric, 2000);
  raise notice 'OK D45 disponible de B';
end $$;

-- PAR Entrega en partes (D42)
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.record_tanda_payout(gen_random_uuid(), pg_temp.s('t'), 2, '2026-12-16', 3000);
do $$
declare v jsonb := public.tanda_detail(pg_temp.s('t'));
begin
  perform pg_temp.expect_text('PAR-01 ronda 2 en parte', v -> 'rounds' -> 1 ->> 'status', 'partial');
  perform pg_temp.expect('PAR-01 entregado', (v -> 'rounds' -> 1 ->> 'delivered')::numeric, 3000);
  perform pg_temp.expect('PAR-01 caja', (v ->> 'custody')::numeric, 1000);
  perform pg_temp.expect('PAR-01 entregadas (con algo)', (select (e ->> 'delivered_count')::numeric
                                                          from jsonb_array_elements(public.tandas_overview(pg_temp.s('h1')) -> 'tandas') e
                                                          where (e ->> 'id')::uuid = pg_temp.s('t')), 2);
end $$;
select pg_temp.expect_fail('PAR-02 más que la bolsa', 'tanda_over_pot',
  format('select public.record_tanda_payout(gen_random_uuid(), %L, 2, ''2026-12-16'', 1000.01)', pg_temp.s('t')));
select pg_temp.expect_fail('PAR-03 no se intercambia una ronda con entrega', 'tanda_turn_delivered',
  format('select public.swap_tanda_turns(gen_random_uuid(), %L, %s, 2, 3)', pg_temp.s('t'), pg_temp.tv(pg_temp.s('t'))));
select public.record_tanda_payout(gen_random_uuid(), pg_temp.s('t'), 2, '2026-12-16', 1000);
select pg_temp.expect_fail('PAR-04 ronda completa', 'tanda_turn_delivered',
  format('select public.record_tanda_payout(gen_random_uuid(), %L, 2, ''2026-12-16'', 1)', pg_temp.s('t')));
select pg_temp.expect_fail('VOID-01 anular la cobertura dejaría la caja en negativo', 'tanda_custody_short',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('cp'), pg_temp.ver(pg_temp.s('cp'))));
select pg_temp.expect_fail('CLS-09 todavía faltan rondas', 'tanda_not_settled',
  format('select public.close_tanda(gen_random_uuid(), %L, %s)', pg_temp.s('t'), pg_temp.tv(pg_temp.s('t'))));
do $$
declare v jsonb := public.tanda_detail(pg_temp.s('t'));
begin
  perform pg_temp.expect_text('PAR-05 ronda 2 entregada', v -> 'rounds' -> 1 ->> 'status', 'delivered');
  perform pg_temp.expect('PAR-05 dos entregas', jsonb_array_length(v -> 'rounds' -> 1 -> 'payouts'), 2);
  perform pg_temp.expect('REC-10 esperado a hoy', (v -> 'reconciliation' ->> 'expected_to_date')::numeric, 8000);
  perform pg_temp.expect('REC-10 recibido', (v -> 'reconciliation' ->> 'received')::numeric, 8000);
  perform pg_temp.expect('REC-10 entregado', (v -> 'reconciliation' ->> 'delivered')::numeric, 8000);
  perform pg_temp.expect('REC-10 caja', (v -> 'reconciliation' ->> 'custody')::numeric, 0);
  perform pg_temp.expect('REC-10 sin faltantes', (v -> 'reconciliation' ->> 'shortfall')::numeric, 0);
  perform pg_temp.expect_text('REC-10 cuadra', v -> 'reconciliation' ->> 'custody_matches', 'true');
  perform pg_temp.expect('REC-10 ronda 2 recibido', (v -> 'rounds' -> 1 ->> 'received')::numeric, 4000);
  raise notice 'OK PAR-01..05 y REC-10';
end $$;

-- Cifras finales (escritas antes de programar)
reset role;
do $$
begin
  perform pg_temp.expect('FIN DA', pg_temp.bal(pg_temp.s('da')), 16000);
  perform pg_temp.expect('FIN DB', pg_temp.bal(pg_temp.s('db')), 7000);
  perform pg_temp.expect('FIN caja', pg_temp.bal(pg_temp.s('ct')), 0);
  perform pg_temp.expect('FIN tanda con Juan', pg_temp.bal(pg_temp.tma(pg_temp.s('mj'))), 2000);
  perform pg_temp.expect('FIN tanda con Pedro', pg_temp.bal(pg_temp.tma(pg_temp.s('mp'))), 2000);
  perform pg_temp.expect('FIN tanda con A', pg_temp.bal(pg_temp.tma(pg_temp.s('ma'))), -2000);
  perform pg_temp.expect('FIN tanda con B', pg_temp.bal(pg_temp.tma(pg_temp.s('mb'))), -2000);
  perform pg_temp.expect('FIN A con la tanda', pg_temp.bal(pg_temp.pair(pg_temp.s('oa'), pg_temp.s('f'))), 2000);
  perform pg_temp.expect('FIN B con la tanda', pg_temp.bal(pg_temp.pair(pg_temp.s('ob'), pg_temp.s('f'))), 2000);
  perform pg_temp.expect('FIN Pedro te debe', pg_temp.bal(pg_temp.s('pa')), 1000);
  perform pg_temp.expect('FIN B le debe a A', pg_temp.bal(pg_temp.pair(pg_temp.s('oa'), pg_temp.s('ob'))), 1000);
  perform pg_temp.expect('FIN patrimonio de la tanda', pg_temp.fund_worth(pg_temp.s('f')), 0);
  perform pg_temp.check_all('FIN');
  raise notice 'OK cifras finales';
end $$;

-- ---------------------------------------------------------------------
-- EXIT Exportación personal con tandas
-- ---------------------------------------------------------------------
do $$
declare
  vb jsonb := (select x.data from private.build_personal_export(pg_temp.s('hmb')) x);
  va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
  t jsonb;
begin
  perform pg_temp.expect('EXIT-10 B: solo la tanda donde participa', jsonb_array_length(vb -> 'tandas'), 1);
  t := vb -> 'tandas' -> 0;
  perform pg_temp.expect_text('EXIT-10 B: es la oficina', t ->> 'name', 'Tanda oficina');
  perform pg_temp.expect_text('EXIT-10 B: no la administra', t ->> 'administers', 'false');
  perform pg_temp.expect('EXIT-10 B: participantes', jsonb_array_length(t -> 'participants'), 4);
  perform pg_temp.expect('EXIT-10 B: movimientos', jsonb_array_length(t -> 'movements'), 11);
  perform pg_temp.expect('EXIT-10 B: ronda 2 entregada', (t -> 'rounds' -> 1 ->> 'delivered')::numeric, 4000);
  perform pg_temp.expect('EXIT-11 A: las dos tandas', jsonb_array_length(va -> 'tandas'), 2);
  perform pg_temp.expect('EXIT-11 sigue lo anterior', (case when va ? 'agreements' and va ? 'accounts' then 1 else 0 end), 1);
  raise notice 'OK EXIT-10..11';
end $$;

-- ---------------------------------------------------------------------
-- SEC Aislamiento
-- ---------------------------------------------------------------------
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-91 X cubre en una tanda ajena', 'not_found',
  format('select public.cover_tanda_shortfall(gen_random_uuid(), %L, %L, ''2026-12-16'', 1, %L)', pg_temp.s('t'), pg_temp.s('mp'), pg_temp.s('da')));
select pg_temp.expect_fail('SEC-92 X cierra una tanda ajena', 'not_found',
  format('select public.close_tanda(gen_random_uuid(), %L, 1)', pg_temp.s('t')));
select pg_temp.expect_fail('SEC-93 X ve la planeación de H1', 'not_found',
  format('select * from public.planned_occurrences(%L, ''2026-12-01'', ''2027-01-31'')', pg_temp.s('h1')));
do $$
begin
  perform pg_temp.expect('SEC-94 X no ve compromisos de tandas en su espacio',
    (select count(*) from public.planned_occurrences(pg_temp.s('h2'), '2026-11-01', '2027-02-28')), 0);
  raise notice 'OK SEC-94';
end $$;
reset role;

do $$
begin
  perform pg_temp.check_all('final');
  perform pg_temp.expect('Auditoría del cierre', (select count(*) from public.audit_logs l
                                                  where l.table_name = 'tandas' and l.record_id = pg_temp.s('t3') and l.action = 'update'), 1);
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
