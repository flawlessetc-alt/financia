-- =====================================================================
-- FINANCIA · Pruebas de la entrega 4A (tandas que administran)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   DA (débito de A) 20,000 y DB (débito de B) 8,000 desde el 1 nov.
--   T1 "Tanda oficina" (Caso 6): A administra; Juan (de fuera), A y B
--   aportan 1,000 por ronda; se entregan 3,000. Ronda 1 → Juan, 2 → A,
--   3 → B. Mensual desde el 1 dic. El dinero se guarda en DA.
--     Op11 Juan aporta 1,000 (1 dic) · Op12 A aporta 1,000 de DA (1 dic)
--     Op13 B aporta 1,000 de DB (2 dic) · Op14 entrega a Juan 3,000 (3 dic)
--     Ronda 2: los tres aportan el 10 dic; entrega a A el 15 dic.
--   T2 "Tanda familia": A tiene dos turnos; intercambio de turnos.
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

-- Cuenta de saldo de la tanda T1 con un participante (por nombre).
create function pg_temp.tm(p_tanda uuid, p_name text) returns uuid language sql stable as $$
  select m.id from public.tanda_members m
  where m.tanda_id = p_tanda
    and coalesce((select o.display_name from public.economic_owners o where o.id = m.owner_id),
                 (select c.name from public.counterparties c where c.id = m.counterparty_id)) = p_name;
$$;

create function pg_temp.tma(p_tanda uuid, p_name text) returns uuid language sql stable as $$
  select m.balance_account_id from public.tanda_members m where m.id = pg_temp.tm(p_tanda, p_name);
$$;

-- Saldo de una de ustedes con la tanda (su cuenta "Saldo con <tanda>").
create function pg_temp.mine(p_owner uuid, p_fund uuid) returns uuid language sql stable as $$
  select a.id from public.accounts a where a.owner_id = p_owner and a.counterpart_owner_id = p_fund and a.kind = 'owner_balance';
$$;

-- Patrimonio del fondo: suma de todas sus cuentas.
create function pg_temp.fund_worth(p_fund uuid) returns numeric language sql stable as $$
  select coalesce(sum(pg_temp.bal(a.id)), 0) from public.accounts a where a.owner_id = p_fund;
$$;

create function pg_temp.tv(p_tanda uuid) returns integer language sql stable as $$
  select t.version from public.tandas t where t.id = p_tanda;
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
    and p.proname in ('tanda_rounds', 'balance_of', 'custody_at', 'custody_ok_from', 'lock_tanda', 'check_tanda_link',
                      'check_tanda_after', 'check_tanda_invariants', 'tanda_member_name', 'write_entries',
                      'can_edit_transaction')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('create_tanda', 'record_tanda_contribution', 'record_tanda_payout', 'swap_tanda_turns',
                      'tandas_overview', 'tanda_detail', 'reconcile_account', 'account_reconciliation_overview')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  if has_table_privilege('authenticated', 'public.tandas', 'insert')
     or has_table_privilege('authenticated', 'public.tanda_members', 'insert')
     or has_table_privilege('authenticated', 'public.tanda_turns', 'update') then
    raise exception 'FALLA SEC-04: escritura directa';
  end if;
  if (select count(*) from pg_trigger g where g.tgrelid in ('public.tandas'::regclass, 'public.tanda_members'::regclass,
        'public.tanda_turns'::regclass) and g.tgname in ('audit', 'broadcast')) <> 6 then
    raise exception 'FALLA SEC-05: faltan triggers de auditoría o tiempo real';
  end if;
  raise notice 'OK SEC-01..05 (4A)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba4a.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba4a.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba4a.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 4A') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('e', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba4a.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 4A') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 8000, '2026-11-01') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 20000, '2026-11-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 50000, 'Banco', '1234', '2026-11-01') -> 'result' ->> 'account_id'), true);

-- ---------------------------------------------------------------------
-- TND-01 Alta de la tanda (validaciones y lo que crea)
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('TND-01a un solo turno', 'invalid_input',
  format('select public.create_tanda(gen_random_uuid(), %L, ''T'', 1000, ''monthly'', ''2026-12-01'', %L, %L::jsonb)',
    pg_temp.s('h1'), pg_temp.s('da'), jsonb_build_array(jsonb_build_object('owner_id', pg_temp.s('oa')))));
select pg_temp.expect_fail('TND-01b guardar en la cuenta de B', 'forbidden',
  format('select public.create_tanda(gen_random_uuid(), %L, ''T'', 1000, ''monthly'', ''2026-12-01'', %L, %L::jsonb)',
    pg_temp.s('h1'), pg_temp.s('db'), jsonb_build_array(jsonb_build_object('owner_id', pg_temp.s('oa')), jsonb_build_object('name', 'Juan'))));
select pg_temp.expect_fail('TND-01c guardar en una tarjeta', 'invalid_account',
  format('select public.create_tanda(gen_random_uuid(), %L, ''T'', 1000, ''monthly'', ''2026-12-01'', %L, %L::jsonb)',
    pg_temp.s('h1'), pg_temp.s('ta'), jsonb_build_array(jsonb_build_object('owner_id', pg_temp.s('oa')), jsonb_build_object('name', 'Juan'))));
select pg_temp.expect_fail('TND-01d quincenal que no empieza un 15 o fin de mes', 'invalid_input',
  format('select public.create_tanda(gen_random_uuid(), %L, ''T'', 1000, ''semimonthly'', ''2026-12-10'', %L, %L::jsonb)',
    pg_temp.s('h1'), pg_temp.s('da'), jsonb_build_array(jsonb_build_object('owner_id', pg_temp.s('oa')), jsonb_build_object('name', 'Juan'))));
select pg_temp.expect_fail('TND-01e importe en cero', 'invalid_input',
  format('select public.create_tanda(gen_random_uuid(), %L, ''T'', 0, ''monthly'', ''2026-12-01'', %L, %L::jsonb)',
    pg_temp.s('h1'), pg_temp.s('da'), jsonb_build_array(jsonb_build_object('owner_id', pg_temp.s('oa')), jsonb_build_object('name', 'Juan'))));

select set_config('t.r_t1', public.create_tanda(gen_random_uuid(), pg_temp.s('h1'), 'Tanda oficina', 1000, 'monthly', '2026-12-01',
  pg_temp.s('da'), jsonb_build_array(jsonb_build_object('name', 'Juan'), jsonb_build_object('owner_id', pg_temp.s('oa')),
                                     jsonb_build_object('owner_id', pg_temp.s('ob'))))::text, true);
select set_config('t.t1', current_setting('t.r_t1')::jsonb -> 'result' ->> 'id', true),
       set_config('t.ct', current_setting('t.r_t1')::jsonb -> 'result' ->> 'custody_account_id', true),
       set_config('t.f1', current_setting('t.r_t1')::jsonb -> 'result' ->> 'fund_owner_id', true);

reset role;
select set_config('t.mj', pg_temp.tm(pg_temp.s('t1'), 'Juan')::text, true),
       set_config('t.ma', (select m.id::text from public.tanda_members m where m.tanda_id = pg_temp.s('t1') and m.owner_id = pg_temp.s('oa')), true),
       set_config('t.mb', (select m.id::text from public.tanda_members m where m.tanda_id = pg_temp.s('t1') and m.owner_id = pg_temp.s('ob')), true);
select set_config('t.stj', (select m.balance_account_id::text from public.tanda_members m where m.id = pg_temp.s('mj')), true),
       set_config('t.sta', (select m.balance_account_id::text from public.tanda_members m where m.id = pg_temp.s('ma')), true),
       set_config('t.stb', (select m.balance_account_id::text from public.tanda_members m where m.id = pg_temp.s('mb')), true),
       set_config('t.sat', pg_temp.mine(pg_temp.s('oa'), pg_temp.s('f1'))::text, true),
       set_config('t.sbt', pg_temp.mine(pg_temp.s('ob'), pg_temp.s('f1'))::text, true);
do $$
declare v jsonb := current_setting('t.r_t1')::jsonb -> 'result';
begin
  perform pg_temp.expect('TND-01 bolsa', (v ->> 'pot')::numeric, 3000);
  perform pg_temp.expect('TND-01 turnos', (v ->> 'turns_count')::numeric, 3);
  perform pg_temp.expect_text('TND-01 última ronda', v ->> 'last_round_on', '2027-02-01');
  perform pg_temp.expect_text('TND-01 fondo', (select o.kind || '/' || o.fund_ref_type || '/' || (o.fund_ref_id = pg_temp.s('t1'))::text
                                               from public.economic_owners o where o.id = pg_temp.s('f1')), 'fund/tanda/true');
  perform pg_temp.expect_text('TND-01 caja', (select a.kind || '/' || (a.held_in_account_id = pg_temp.s('da'))::text || '/' || (a.owner_id = pg_temp.s('f1'))::text
                                              from public.accounts a where a.id = pg_temp.s('ct')), 'custody_cash/true/true');
  perform pg_temp.expect('TND-01 participantes', (select count(*) from public.tanda_members m where m.tanda_id = pg_temp.s('t1')), 3);
  perform pg_temp.expect_text('TND-01 Juan es contraparte', (select a.kind from public.accounts a where a.id = pg_temp.s('stj')), 'external_balance');
  perform pg_temp.expect('TND-01 ronda 1 es de Juan',
    (select count(*) from public.tanda_turns u where u.tanda_id = pg_temp.s('t1') and u.round_no = 1 and u.tanda_member_id = pg_temp.s('mj')), 1);
  perform pg_temp.expect('TND-01 A sin saldo con la tanda aún', pg_temp.bal(pg_temp.s('sat')), 0);
  perform pg_temp.check_all('TND-01');
  raise notice 'OK TND-01';
end $$;

-- ---------------------------------------------------------------------
-- Caso 6 · Op11: Juan aporta 1,000 (sin líneas de A) + DSP-09
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.av0', (public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null) ->> 'real'), true);
select set_config('t.c1', public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t1'), pg_temp.s('mj'), '2026-12-01', 1000) -> 'result' ->> 'id', true);
do $$
declare
  v jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
  w jsonb := public.tandas_overview(pg_temp.s('h1'));
begin
  perform pg_temp.expect('DSP-09 el disponible de A no sube', (v ->> 'real')::numeric, current_setting('t.av0')::numeric);
  perform pg_temp.expect('DSP-09 De otros en Débito A', (select (e ->> 'amount')::numeric from jsonb_array_elements(w -> 'custody_by_account') e
                                                         where (e ->> 'account_id')::uuid = pg_temp.s('da')), 1000);
  raise notice 'OK DSP-09';
end $$;
reset role;
do $$
begin
  perform pg_temp.expect('Op11 caja', pg_temp.bal(pg_temp.s('ct')), 1000);
  perform pg_temp.expect('Op11 saldo con Juan', pg_temp.bal(pg_temp.s('stj')), -1000);
  perform pg_temp.expect('Op11 sin líneas de A', (select count(*) from public.transaction_entries e
                                                  where e.transaction_id = pg_temp.s('c1') and e.owner_id = pg_temp.s('oa')), 0);
  perform pg_temp.expect('Op11 Débito A igual', pg_temp.bal(pg_temp.s('da')), 20000);
  perform pg_temp.expect_text('Op11 tipo', (select t.type from public.transactions t where t.id = pg_temp.s('c1')), 'custody_receipt');
  perform pg_temp.check_all('Op11');
  raise notice 'OK Op11';
end $$;

-- ---------------------------------------------------------------------
-- Op12: A aporta 1,000 de DA · Op13: B aporta 1,000 de DB (lo registra B)
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.c2', public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t1'), pg_temp.s('ma'), '2026-12-01', 1000, pg_temp.s('da')) -> 'result' ->> 'id', true);
do $$
declare v jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
begin
  perform pg_temp.expect('Op12 lo aportado es por cobrar', (v ->> 'receivable')::numeric, 1000);
  perform pg_temp.expect('Op12 el disponible baja 1,000', (v ->> 'real')::numeric, current_setting('t.av0')::numeric - 1000);
end $$;
reset role;
do $$
begin
  perform pg_temp.expect('Op12 DA', pg_temp.bal(pg_temp.s('da')), 19000);
  perform pg_temp.expect('Op12 SAT', pg_temp.bal(pg_temp.s('sat')), 1000);
  perform pg_temp.expect('Op12 caja', pg_temp.bal(pg_temp.s('ct')), 2000);
  perform pg_temp.expect('Op12 STA', pg_temp.bal(pg_temp.s('sta')), -1000);
  perform pg_temp.expect('Op12 no es gasto', (select count(*) from public.transaction_entries e
                                              where e.transaction_id = pg_temp.s('c2') and e.category_id is not null), 0);
  perform pg_temp.check_all('Op12');
  raise notice 'OK Op12';
end $$;

select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('TND-04a B registra la aportación de Juan', 'forbidden',
  format('select public.record_tanda_contribution(gen_random_uuid(), %L, %L, ''2026-12-02'', 1000)', pg_temp.s('t1'), pg_temp.s('mj')));
select pg_temp.expect_fail('TND-04b B registra la aportación de A', 'forbidden',
  format('select public.record_tanda_contribution(gen_random_uuid(), %L, %L, ''2026-12-02'', 1000, %L)', pg_temp.s('t1'), pg_temp.s('ma'), pg_temp.s('da')));
select pg_temp.expect_fail('TND-04c B aporta desde la cuenta de A', 'invalid_account',
  format('select public.record_tanda_contribution(gen_random_uuid(), %L, %L, ''2026-12-02'', 1000, %L)', pg_temp.s('t1'), pg_temp.s('mb'), pg_temp.s('da')));
select pg_temp.expect_fail('TND-04d B entrega un turno', 'forbidden',
  format('select public.record_tanda_payout(gen_random_uuid(), %L, 1, ''2026-12-03'', 3000)', pg_temp.s('t1')));
select pg_temp.expect_fail('TND-04e B intercambia turnos', 'forbidden',
  format('select public.swap_tanda_turns(gen_random_uuid(), %L, %s, 2, 3)', pg_temp.s('t1'), pg_temp.tv(pg_temp.s('t1'))));
select set_config('t.rq13', gen_random_uuid()::text, true);
select set_config('t.c3', public.record_tanda_contribution(pg_temp.s('rq13'), pg_temp.s('t1'), pg_temp.s('mb'), '2026-12-02', 1000, pg_temp.s('db')) -> 'result' ->> 'id', true);
-- Idempotencia: el reintento devuelve lo mismo y no duplica.
do $$
begin
  perform pg_temp.expect_text('IDEM-01 reintento', public.record_tanda_contribution(pg_temp.s('rq13'), pg_temp.s('t1'), pg_temp.s('mb'),
    '2026-12-02', 1000, pg_temp.s('db')) -> 'result' ->> 'id', pg_temp.s('c3')::text);
end $$;
select pg_temp.expect_fail('IDEM-02 mismo id con otros datos', 'IDEMPOTENCY_KEY_REUSED',
  format('select public.record_tanda_contribution(%L, %L, %L, ''2026-12-02'', 999, %L)', pg_temp.s('rq13'), pg_temp.s('t1'), pg_temp.s('mb'), pg_temp.s('db')));
reset role;
do $$
begin
  perform pg_temp.expect('Op13 DB', pg_temp.bal(pg_temp.s('db')), 7000);
  perform pg_temp.expect('Op13 SBT', pg_temp.bal(pg_temp.s('sbt')), 1000);
  perform pg_temp.expect('Op13 caja', pg_temp.bal(pg_temp.s('ct')), 3000);
  perform pg_temp.expect('Op13 STB', pg_temp.bal(pg_temp.s('stb')), -1000);
  perform pg_temp.expect('IDEM-01 sin duplicado', (select count(*) from public.transactions t where t.tanda_member_id = pg_temp.s('mb')), 1);
  perform pg_temp.check_all('Op13');
  raise notice 'OK Op13 e idempotencia';
end $$;

-- ---------------------------------------------------------------------
-- Op14: entrega a Juan 3,000 · finales del Caso 6
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.p1', public.record_tanda_payout(gen_random_uuid(), pg_temp.s('t1'), 1, '2026-12-03', 3000) -> 'result' ->> 'id', true);
select pg_temp.expect_fail('TND-06 ronda ya entregada', 'tanda_turn_delivered',
  format('select public.record_tanda_payout(gen_random_uuid(), %L, 1, ''2026-12-03'', 10)', pg_temp.s('t1')));
select pg_temp.expect_fail('TND-07 caja sin dinero', 'tanda_custody_short',
  format('select public.record_tanda_payout(gen_random_uuid(), %L, 2, ''2026-12-04'', 3000, %L)', pg_temp.s('t1'), pg_temp.s('da')));
select pg_temp.expect_fail('TND-07b entrega a A en cuenta de B', 'invalid_account',
  format('select public.record_tanda_payout(gen_random_uuid(), %L, 2, ''2026-12-04'', 10, %L)', pg_temp.s('t1'), pg_temp.s('db')));
select pg_temp.expect_fail('TND-07c entrega a una de ustedes sin cuenta', 'not_found',
  format('select public.record_tanda_payout(gen_random_uuid(), %L, 3, ''2026-12-04'', 10)', pg_temp.s('t1')));
reset role;
do $$
begin
  perform pg_temp.expect('Caso 6 CT', pg_temp.bal(pg_temp.s('ct')), 0);
  perform pg_temp.expect('Caso 6 STA', pg_temp.bal(pg_temp.s('sta')), -1000);
  perform pg_temp.expect('Caso 6 STB', pg_temp.bal(pg_temp.s('stb')), -1000);
  perform pg_temp.expect('Caso 6 STJ', pg_temp.bal(pg_temp.s('stj')), 2000);
  perform pg_temp.expect('Caso 6 SAT', pg_temp.bal(pg_temp.s('sat')), 1000);
  perform pg_temp.expect('Caso 6 SBT', pg_temp.bal(pg_temp.s('sbt')), 1000);
  perform pg_temp.expect('Caso 6 patrimonio del fondo', pg_temp.fund_worth(pg_temp.s('f1')), 0);
  perform pg_temp.expect('Caso 6 DA', pg_temp.bal(pg_temp.s('da')), 19000);
  perform pg_temp.expect('Caso 6 DB', pg_temp.bal(pg_temp.s('db')), 7000);
  perform pg_temp.expect('Op14 sin líneas de A', (select count(*) from public.transaction_entries e
                                                  where e.transaction_id = pg_temp.s('p1') and e.owner_id = pg_temp.s('oa')), 0);
  perform pg_temp.check_all('Op14');
  raise notice 'OK Caso 6 (Op11–Op14)';
end $$;

-- ---------------------------------------------------------------------
-- Ronda 2: aportan los tres el 10 dic; entrega a A el 15 dic
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.c4', public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t1'), pg_temp.s('mj'), '2026-12-10', 1000) -> 'result' ->> 'id', true);
select set_config('t.c5', public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t1'), pg_temp.s('ma'), '2026-12-10', 1000, pg_temp.s('da')) -> 'result' ->> 'id', true);
-- Quien administra también registra la aportación de B (desde la cuenta de B).
select set_config('t.c6', public.record_tanda_contribution(gen_random_uuid(), pg_temp.s('t1'), pg_temp.s('mb'), '2026-12-10', 1000, pg_temp.s('db')) -> 'result' ->> 'id', true);
select set_config('t.p2', public.record_tanda_payout(gen_random_uuid(), pg_temp.s('t1'), 2, '2026-12-15', 3000, pg_temp.s('da')) -> 'result' ->> 'id', true);
reset role;
do $$
begin
  perform pg_temp.expect('TND-08 caja', pg_temp.bal(pg_temp.s('ct')), 0);
  perform pg_temp.expect('TND-08 DA', pg_temp.bal(pg_temp.s('da')), 21000);
  perform pg_temp.expect('TND-08 A ya recibió más de lo aportado', pg_temp.bal(pg_temp.s('sat')), -1000);
  perform pg_temp.expect('TND-08 la tanda con A', pg_temp.bal(pg_temp.s('sta')), 1000);
  perform pg_temp.expect('TND-08 B', pg_temp.bal(pg_temp.s('sbt')), 2000);
  perform pg_temp.expect('TND-08 patrimonio', pg_temp.fund_worth(pg_temp.s('f1')), 0);
  perform pg_temp.check_all('TND-08');
  raise notice 'OK TND-08 entrega a una de ustedes';
end $$;

-- ---------------------------------------------------------------------
-- TND-10 Anular: permisos y caja sin negativos
-- ---------------------------------------------------------------------
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('TND-10a B anula su aportación y la caja quedaría en negativo', 'tanda_custody_short',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('c6'), pg_temp.ver(pg_temp.s('c6'))));
select pg_temp.expect_fail('TND-10b B anula la entrega', 'forbidden',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('p2'), pg_temp.ver(pg_temp.s('p2'))));
select pg_temp.expect_fail('TND-10c B anula la aportación de Juan', 'forbidden',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('c4'), pg_temp.ver(pg_temp.s('c4'))));
select pg_temp.expect_fail('TND-11 no se edita', 'invalid_input',
  format('select public.update_transaction(gen_random_uuid(), %L, %s, ''2026-12-10'', 900, %L, %L, null)',
    pg_temp.s('c6'), pg_temp.ver(pg_temp.s('c6')), pg_temp.s('db'), pg_temp.s('ct')));
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('p2'), pg_temp.ver(pg_temp.s('p2')), 'Se entregó de menos');
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.void_transaction(gen_random_uuid(), pg_temp.s('c6'), pg_temp.ver(pg_temp.s('c6')), 'No aporté esta vez');
reset role;
select pg_temp.as_user('a');
set local role authenticated;
-- D42: la entrega se registra con lo que realmente se entrega.
select set_config('t.p2b', public.record_tanda_payout(gen_random_uuid(), pg_temp.s('t1'), 2, '2026-12-15', 2000, pg_temp.s('da')) -> 'result' ->> 'id', true);
reset role;
do $$
begin
  perform pg_temp.expect('TND-10 caja', pg_temp.bal(pg_temp.s('ct')), 0);
  perform pg_temp.expect('TND-10 STA', pg_temp.bal(pg_temp.s('sta')), 0);
  perform pg_temp.expect('TND-10 SAT', pg_temp.bal(pg_temp.s('sat')), 0);
  perform pg_temp.expect('TND-10 STB', pg_temp.bal(pg_temp.s('stb')), -1000);
  perform pg_temp.expect('TND-10 STJ', pg_temp.bal(pg_temp.s('stj')), 1000);
  perform pg_temp.expect('TND-10 DB vuelve', pg_temp.bal(pg_temp.s('db')), 7000);
  perform pg_temp.expect('TND-10 DA', pg_temp.bal(pg_temp.s('da')), 20000);
  perform pg_temp.expect('TND-10 patrimonio', pg_temp.fund_worth(pg_temp.s('f1')), 0);
  perform pg_temp.check_all('TND-10');
  raise notice 'OK TND-10..11';
end $$;

-- ---------------------------------------------------------------------
-- TND-12 Detalle (lo pide B) y resumen
-- ---------------------------------------------------------------------
select pg_temp.as_user('b');
set local role authenticated;
do $$
declare
  v jsonb := public.tanda_detail(pg_temp.s('t1'));
  j jsonb;
  b jsonb;
begin
  select e into j from jsonb_array_elements(v -> 'members') e where (e ->> 'id')::uuid = pg_temp.s('mj');
  select e into b from jsonb_array_elements(v -> 'members') e where (e ->> 'id')::uuid = pg_temp.s('mb');
  perform pg_temp.expect_text('TND-12 B no administra', v ->> 'is_admin', 'false');
  perform pg_temp.expect('TND-12 caja', (v ->> 'custody')::numeric, 0);
  perform pg_temp.expect('TND-12 Juan aportó', (j ->> 'contributed')::numeric, 2000);
  perform pg_temp.expect('TND-12 Juan recibió', (j ->> 'received')::numeric, 3000);
  perform pg_temp.expect('TND-12 Juan le debe a la tanda', (j ->> 'tanda_owes')::numeric, -1000);
  perform pg_temp.expect('TND-12 a B le deben', (b ->> 'tanda_owes')::numeric, 1000);
  perform pg_temp.expect_text('TND-12 B soy yo', b ->> 'is_me', 'true');
  perform pg_temp.expect('TND-12 rondas', jsonb_array_length(v -> 'rounds'), 3);
  perform pg_temp.expect('TND-12 ronda 2 entregada con lo real', ((v -> 'rounds' -> 1 -> 'payout') ->> 'amount')::numeric, 2000);
  perform pg_temp.expect_text('TND-12 ronda 3 fecha', v -> 'rounds' -> 2 ->> 'due_on', '2027-02-01');
  perform pg_temp.expect_text('TND-12 ronda 3 sin entregar', v -> 'rounds' -> 2 ->> 'payout', null);
  perform pg_temp.expect('TND-12 B puede anular solo su aportación',
    (select count(*) from jsonb_array_elements(v -> 'movements') e where (e ->> 'can_void')::boolean), 1);
  perform pg_temp.expect('TND-12 movimientos', jsonb_array_length(v -> 'movements'), 9);
  v := public.tandas_overview(pg_temp.s('h1'));
  perform pg_temp.expect('TND-12 entregadas', (v -> 'tandas' -> 0 ->> 'delivered_count')::numeric, 2);
  perform pg_temp.expect('TND-12 sin dinero guardado', jsonb_array_length(v -> 'custody_by_account'), 0);
  perform pg_temp.expect_text('TND-12 siguiente ronda', v -> 'tandas' -> 0 -> 'next_round' ->> 'round_no', '3');
  raise notice 'OK TND-12';
end $$;

-- ---------------------------------------------------------------------
-- TND-02 / TND-09 Varios turnos e intercambio
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.t2', public.create_tanda(gen_random_uuid(), pg_temp.s('h1'), 'Tanda familia', 500, 'weekly', '2026-12-20',
  pg_temp.s('da'), jsonb_build_array(jsonb_build_object('owner_id', pg_temp.s('oa')), jsonb_build_object('owner_id', pg_temp.s('oa')),
                                     jsonb_build_object('name', 'Pedro'), jsonb_build_object('name', ' juan'),
                                     jsonb_build_object('owner_id', pg_temp.s('ob')))) -> 'result' ->> 'id', true);
do $$
declare
  v jsonb := public.tanda_detail(pg_temp.s('t2'));
  a jsonb;
begin
  select e into a from jsonb_array_elements(v -> 'members') e where (e ->> 'owner_id')::uuid = pg_temp.s('oa');
  perform pg_temp.expect('TND-02 participantes', jsonb_array_length(v -> 'members'), 4);
  perform pg_temp.expect('TND-02 A tiene dos turnos', (a ->> 'turns')::numeric, 2);
  perform pg_temp.expect('TND-02 A aporta 1,000 por ronda', (a ->> 'per_round')::numeric, 1000);
  perform pg_temp.expect('TND-02 bolsa', (v ->> 'pot')::numeric, 2500);
  perform pg_temp.expect_text('TND-02 semanal', v -> 'rounds' -> 4 ->> 'due_on', '2027-01-17');
  raise notice 'OK TND-02';
end $$;
reset role;
do $$
begin
  perform pg_temp.expect('TND-02 Juan no se duplica', (select count(*) from public.counterparties c
    where c.household_id = pg_temp.s('h1') and lower(c.name) = 'juan'), 1);
end $$;
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.t2v', pg_temp.tv(pg_temp.s('t2'))::text, true);
select public.swap_tanda_turns(gen_random_uuid(), pg_temp.s('t2'), current_setting('t.t2v')::integer, 1, 3);
select pg_temp.expect_fail('TND-09a versión vieja', 'conflict',
  format('select public.swap_tanda_turns(gen_random_uuid(), %L, %s, 1, 4)', pg_temp.s('t2'), current_setting('t.t2v')));
select pg_temp.expect_fail('TND-09b mismo participante', 'invalid_input',
  format('select public.swap_tanda_turns(gen_random_uuid(), %L, %s, 2, 3)', pg_temp.s('t2'), pg_temp.tv(pg_temp.s('t2'))));
select pg_temp.expect_fail('TND-09c ronda ya entregada', 'tanda_turn_delivered',
  format('select public.swap_tanda_turns(gen_random_uuid(), %L, %s, 2, 3)', pg_temp.s('t1'), pg_temp.tv(pg_temp.s('t1'))));
do $$
declare v jsonb := public.tanda_detail(pg_temp.s('t2'));
begin
  perform pg_temp.expect_text('TND-09 ronda 1 ahora es de Pedro', v -> 'rounds' -> 0 ->> 'recipient', 'Pedro');
  perform pg_temp.expect_text('TND-09 ronda 3 ahora es de A', v -> 'rounds' -> 2 ->> 'tanda_member_id',
    (select m.id::text from public.tanda_members m where m.tanda_id = pg_temp.s('t2') and m.owner_id = pg_temp.s('oa')));
  raise notice 'OK TND-09';
end $$;
reset role;
do $$
begin
  if not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'tanda_turns'
                 and l.action = 'update') then
    raise exception 'FALLA TND-09 historial del intercambio';
  end if;
  perform pg_temp.check_all('TND-09');
end $$;

-- ---------------------------------------------------------------------
-- Cuentas de la tanda: nadie las mueve por fuera
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('TND-05a préstamo a la caja', 'invalid_account',
  format('select public.record_transaction(gen_random_uuid(), %L, ''loan'', ''2026-12-16'', 100, %L, %L)', pg_temp.s('h1'), pg_temp.s('da'), pg_temp.s('ct')));
select pg_temp.expect_fail('TND-05b traspaso desde la caja', 'forbidden',
  format('select public.record_transaction(gen_random_uuid(), %L, ''transfer'', ''2026-12-16'', 100, %L, %L)', pg_temp.s('h1'), pg_temp.s('ct'), pg_temp.s('stj')));
select pg_temp.expect_fail('TND-05c conciliar la caja', 'invalid_account',
  format('select public.reconcile_account(gen_random_uuid(), %L, ''2026-12-16'', 0)', pg_temp.s('ct')));

-- ---------------------------------------------------------------------
-- Conciliación bancaria con custodia (2D)
--   DA propio al 2 dic: 19,000; caja al 2 dic: 3,000 → banco 22,000.
--   DA propio al 12 dic: 18,000; caja al 12 dic: 2,000 → banco 20,050:
--   ajuste de +50 (solo en lo propio).
-- ---------------------------------------------------------------------
select set_config('t.rc1', public.reconcile_account(gen_random_uuid(), pg_temp.s('da'), '2026-12-02', 22000)::text, true);
select set_config('t.rc2', public.reconcile_account(gen_random_uuid(), pg_temp.s('da'), '2026-12-12', 20050)::text, true);
do $$
declare
  r1 jsonb := current_setting('t.rc1')::jsonb -> 'result';
  r2 jsonb := current_setting('t.rc2')::jsonb -> 'result';
  v jsonb := public.account_reconciliation_overview(pg_temp.s('da'));
begin
  perform pg_temp.expect('REC-01 cuadra con la caja', (r1 ->> 'difference')::numeric, 0);
  perform pg_temp.expect('REC-01 caja al 2 dic', (r1 ->> 'custody')::numeric, 3000);
  perform pg_temp.expect('REC-02 diferencia solo propia', (r2 ->> 'difference')::numeric, 50);
  perform pg_temp.expect('REC-02 caja al 12 dic', (r2 ->> 'custody')::numeric, 2000);
  perform pg_temp.expect('REC-02 la app suma la caja (antes del ajuste)', (v -> 'reconciliations' -> 0 ->> 'app_balance')::numeric, 20000);
  perform pg_temp.expect('REC-03 sin desvío', (v -> 'reconciliations' -> 0 ->> 'drift')::numeric, 0);
  perform pg_temp.expect('REC-03 sin desvío (1)', (v -> 'reconciliations' -> 1 ->> 'drift')::numeric, 0);
  perform pg_temp.expect('REC-04 caja hoy', (v ->> 'custody_at_date')::numeric, 0);
  raise notice 'OK REC-01..04';
end $$;
reset role;
do $$
begin
  perform pg_temp.expect('REC-02 ajuste en DA', pg_temp.bal(pg_temp.s('da')), 20050);
  perform pg_temp.expect('REC-02 la caja no cambia', pg_temp.bal(pg_temp.s('ct')), 0);
  perform pg_temp.check_all('REC');
end $$;

-- ---------------------------------------------------------------------
-- SEC-83+ Aislamiento
-- ---------------------------------------------------------------------
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-83 detalle ajeno', 'not_found',
  format('select public.tanda_detail(%L)', pg_temp.s('t1')));
select pg_temp.expect_fail('SEC-84 aportar a tanda ajena', 'not_found',
  format('select public.record_tanda_contribution(gen_random_uuid(), %L, %L, ''2026-12-16'', 100)', pg_temp.s('t1'), pg_temp.s('mj')));
select pg_temp.expect_fail('SEC-85 entregar en tanda ajena', 'not_found',
  format('select public.record_tanda_payout(gen_random_uuid(), %L, 3, ''2026-12-16'', 100)', pg_temp.s('t1')));
select pg_temp.expect_fail('SEC-86 resumen ajeno', 'not_found',
  format('select public.tandas_overview(%L)', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-87 crear tanda en espacio ajeno', 'not_found',
  format('select public.create_tanda(gen_random_uuid(), %L, ''T'', 100, ''monthly'', ''2026-12-01'', %L, %L::jsonb)',
    pg_temp.s('h1'), pg_temp.s('da'), jsonb_build_array(jsonb_build_object('name', 'a'), jsonb_build_object('name', 'b'))));
select pg_temp.expect_fail('SEC-88 escribir tandas directo', '42501',
  format('update public.tandas set turn_amount = 1 where id = %L', pg_temp.s('t1')));
do $$
begin
  perform pg_temp.expect('SEC-89 X no ve tandas', (select count(*) from public.tandas), 0);
  perform pg_temp.expect('SEC-89 X no ve participantes', (select count(*) from public.tanda_members), 0);
  perform pg_temp.expect('SEC-89 X no ve turnos', (select count(*) from public.tanda_turns), 0);
  raise notice 'OK SEC-83..89';
end $$;

-- Un participante de otra tanda no sirve en T1.
reset role;
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('SEC-90 participante de otra tanda', 'not_found',
  format('select public.record_tanda_contribution(gen_random_uuid(), %L, %L, ''2026-12-16'', 100)', pg_temp.s('t1'),
    (select m.id from public.tanda_members m where m.tanda_id = pg_temp.s('t2') and m.counterparty_id is not null limit 1)));

-- ---------------------------------------------------------------------
-- Invariantes, revisión de tandas y auditoría
-- ---------------------------------------------------------------------
reset role;
do $$
declare v_bad text;
begin
  perform pg_temp.check_all('FINAL');
  -- La revisión detecta un fondo con patrimonio (prueba de la propia revisión).
  update public.accounts set held_in_account_id = pg_temp.s('db') where id = pg_temp.s('ct');
  select string_agg(code, ',') into v_bad from private.check_tanda_invariants(pg_temp.s('h1'));
  perform pg_temp.expect_text('INV-4d detecta caja en cuenta ajena', v_bad, 'INV-4d');
  update public.accounts set held_in_account_id = pg_temp.s('da') where id = pg_temp.s('ct');
  if not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'tandas'
                 and l.action = 'insert') then
    raise exception 'FALLA AUD 4A';
  end if;
  raise notice 'OK invariantes y auditoría (4A)';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
