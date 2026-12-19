-- =====================================================================
-- FINANCIA · Pruebas de la entrega 4C (participar en tandas ajenas)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = 16 dic 2026): A y B en H1; X en H2.
--   DA (débito de A) 20,000, EA (efectivo de A) 5,000 y DB (débito de B)
--   8,000 desde el 1 oct.
--   S1 "Tanda oficina" (organiza Rosa), de A: 1,000 por turno, mensual
--     desde el 1 oct, 5 turnos; el turno de A es la ronda 2 (1 nov).
--     A aporta rondas 1 y 2, recibe 5,000 el 1 nov (antes de terminar de
--     aportar: le debe 3,000 a la tanda), no aporta la ronda 3 a tiempo y
--     la paga el 16 dic. Cifras: DA 22,000 · saldo con la tanda −2,000.
--   S2 "Tanda familia" (organiza Rosa), de B: 500 por turno, semanal desde
--     el 1 nov, 4 turnos; B tiene las rondas 1 y 3 (aporta 1,000 por
--     ronda, recibe 2,000 por turno). En la ronda 3 le entregan 1,500
--     (D46): la tanda le debe 500; lo da por perdido; se cierra.
--     Cifras: DB 7,500 · saldo 0 · gasto 500 en "Intereses y comisiones".
--   S3 "Tanda vecinos" (organiza Lupe), de A: se llevaba como pago
--     programado (800 al mes desde el 16 nov, de EA). Pagos del 16 nov
--     (en periodo conciliado) y 16 dic. Al pasarla (D47) el del 16 dic se
--     vuelve aportación; el del 16 nov se queda como gasto.
--     Cifras: EA 3,400 sin cambio · saldo con la tanda +800.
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

create function pg_temp.sv(p_share uuid) returns integer language sql stable as $$
  select s.version from public.tanda_shares s where s.id = p_share;
$$;

create function pg_temp.round(v jsonb, p_round integer) returns jsonb language sql immutable as $$
  select v -> 'rounds' -> (p_round - 1);
$$;

create function pg_temp.check_all(p_id text) returns void language plpgsql as $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV libro: %', p_id, v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_tanda_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV-4: %', p_id, v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_tanda_share_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV-4 ajenas: %', p_id, v_bad; end if;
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
    and p.proname in ('tanda_share_paid', 'tanda_share_settled', 'tanda_share_schedule', 'tanda_share_close_issues',
                      'lock_tanda_share', 'check_tanda_share_link', 'check_tanda_share_after', 'check_tanda_share_invariants',
                      'tanda_share_occurrences', 'tanda_shares_export', 'tanda_share_summary', 'build_personal_export',
                      'build_personal_export_4b', 'write_entries', 'view_occurrences')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03f: auxiliares expuestos: %', v_bad; end if;

  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('create_tanda_share', 'record_tanda_share_contribution', 'record_tanda_share_payout',
                      'write_off_tanda_share', 'close_tanda_share', 'tanda_shares_overview', 'tanda_share_detail',
                      'cover_tanda_shortfall', 'close_tanda', 'planned_occurrences', 'availability')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;

  if has_table_privilege('authenticated', 'public.tanda_shares', 'insert')
     or has_table_privilege('authenticated', 'public.tanda_shares', 'update') then
    raise exception 'FALLA SEC-04: escritura directa';
  end if;
  if (select count(*) from pg_trigger g where g.tgrelid = 'public.tanda_shares'::regclass and g.tgname in ('audit', 'broadcast')) <> 2 then
    raise exception 'FALLA SEC-05: faltan triggers de auditoría o tiempo real';
  end if;
  raise notice 'OK SEC-01..05 (4C)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba4c.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba4c.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba4c.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 4C') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('g', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba4c.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 4C') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.cat', (select c.id::text from public.categories c where c.household_id = pg_temp.s('h1') and c.name = 'Entretenimiento'), true),
       set_config('t.fees', (select c.id::text from public.categories c where c.household_id = pg_temp.s('h1') and c.system_key = 'interest_fees'), true);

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
-- TND-20 Alta de S1 (validaciones y lo que crea)
-- ---------------------------------------------------------------------
select pg_temp.expect_fail('TND-20a por la otra persona', 'forbidden',
  format('select public.create_tanda_share(gen_random_uuid(), %L, %L, ''T'', null, ''Rosa'', 1000, ''monthly'', ''2026-10-01'', 5, ''{2}'')',
    pg_temp.s('h1'), pg_temp.s('ob')));
select pg_temp.expect_fail('TND-20b todos los turnos son tuyos', 'invalid_input',
  format('select public.create_tanda_share(gen_random_uuid(), %L, %L, ''T'', null, ''Rosa'', 1000, ''monthly'', ''2026-10-01'', 2, ''{1,2}'')',
    pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('TND-20c ronda fuera de la tanda', 'invalid_input',
  format('select public.create_tanda_share(gen_random_uuid(), %L, %L, ''T'', null, ''Rosa'', 1000, ''monthly'', ''2026-10-01'', 5, ''{6}'')',
    pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('TND-20d ronda repetida', 'invalid_input',
  format('select public.create_tanda_share(gen_random_uuid(), %L, %L, ''T'', null, ''Rosa'', 1000, ''monthly'', ''2026-10-01'', 5, ''{2,2}'')',
    pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('TND-20e sin quien organiza', 'invalid_input',
  format('select public.create_tanda_share(gen_random_uuid(), %L, %L, ''T'', null, '' '', 1000, ''monthly'', ''2026-10-01'', 5, ''{2}'')',
    pg_temp.s('h1'), pg_temp.s('oa')));

select set_config('t.rq1', gen_random_uuid()::text, true);
select set_config('t.r_s1', public.create_tanda_share(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('oa'), 'Tanda oficina', null, 'Rosa',
  1000, 'monthly', '2026-10-01', 5, '{2}')::text, true);
select set_config('t.s1', current_setting('t.r_s1')::jsonb -> 'result' ->> 'id', true),
       set_config('t.sa', current_setting('t.r_s1')::jsonb -> 'result' ->> 'balance_account_id', true);
do $$
declare v jsonb := current_setting('t.r_s1')::jsonb -> 'result';
begin
  perform pg_temp.expect_text('IDEM-04 reintento', public.create_tanda_share(pg_temp.s('rq1'), pg_temp.s('h1'), pg_temp.s('oa'), 'Tanda oficina', null, 'Rosa',
    1000, 'monthly', '2026-10-01', 5, '{2}') -> 'result' ->> 'id', pg_temp.s('s1')::text);
  perform pg_temp.expect('TND-20 bolsa', (v ->> 'pot')::numeric, 5000);
  perform pg_temp.expect_text('TND-20 última ronda', v ->> 'last_round_on', '2027-02-01');
end $$;
reset role;
do $$
begin
  perform pg_temp.expect_text('TND-20 saldo con la tanda', (select a.kind || '/' || c.name || '/' || (a.owner_id = pg_temp.s('oa'))::text
                                                           from public.accounts a join public.counterparties c on c.id = a.counterparty_id
                                                           where a.id = pg_temp.s('sa')), 'external_balance/Rosa/true');
  perform pg_temp.expect('IDEM-04 sin duplicado', (select count(*) from public.tanda_shares s where s.household_id = pg_temp.s('h1')), 1);
  perform pg_temp.check_all('TND-20');
  raise notice 'OK TND-20 e IDEM-04';
end $$;

-- ---------------------------------------------------------------------
-- TND-21 Aportar antes del turno · TND-22 turno recibido antes de terminar
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('TND-21a desde una tarjeta', 'invalid_account',
  format('select public.record_tanda_share_contribution(gen_random_uuid(), %L, ''2026-10-01'', 1000, %L)', pg_temp.s('s1'), pg_temp.s('ta')));
select pg_temp.expect_fail('TND-21b desde la cuenta de B', 'invalid_account',
  format('select public.record_tanda_share_contribution(gen_random_uuid(), %L, ''2026-10-01'', 1000, %L)', pg_temp.s('s1'), pg_temp.s('db')));
select set_config('t.c1', public.record_tanda_share_contribution(gen_random_uuid(), pg_temp.s('s1'), '2026-10-01', 1000, pg_temp.s('da')) -> 'result' ->> 'id', true);
select public.record_tanda_share_contribution(gen_random_uuid(), pg_temp.s('s1'), '2026-11-01', 1000, pg_temp.s('da'));
reset role;
do $$
begin
  perform pg_temp.expect('TND-21 DA', pg_temp.bal(pg_temp.s('da')), 18000);
  perform pg_temp.expect('TND-21 la tanda te debe', pg_temp.bal(pg_temp.s('sa')), 2000);
  perform pg_temp.expect('TND-21 no es gasto', (select count(*) from public.transaction_entries e
                                                where e.transaction_id = pg_temp.s('c1') and e.category_id is not null), 0);
  perform pg_temp.check_all('TND-21');
  raise notice 'OK TND-21';
end $$;
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('TND-22a más que la bolsa', 'tanda_over_pot',
  format('select public.record_tanda_share_payout(gen_random_uuid(), %L, ''2026-11-01'', 5000.01, %L)', pg_temp.s('s1'), pg_temp.s('da')));
select set_config('t.p1', public.record_tanda_share_payout(gen_random_uuid(), pg_temp.s('s1'), '2026-11-01', 5000, pg_temp.s('da')) -> 'result' ->> 'id', true);
select pg_temp.expect_fail('TND-22b ya recibiste tu turno', 'tanda_turn_delivered',
  format('select public.record_tanda_share_payout(gen_random_uuid(), %L, ''2026-11-02'', 1, %L)', pg_temp.s('s1'), pg_temp.s('da')));
select pg_temp.expect_fail('TND-22c no se da por perdido lo que ya recibiste', 'tanda_write_off_limit',
  format('select public.write_off_tanda_share(gen_random_uuid(), %L, ''2026-12-16'', 1)', pg_temp.s('s1')));
do $$
declare
  v jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
  d jsonb := public.tanda_share_detail(pg_temp.s('s1'));
  p record;
begin
  perform pg_temp.expect('TND-22 tienes', (v ->> 'real')::numeric, 28000);
  perform pg_temp.expect('TND-22 le debes a la tanda', (v ->> 'payable')::numeric, 3000);
  perform pg_temp.expect('TND-22 no es ingreso', (select count(*) from public.transaction_entries e
                                                  where e.transaction_id = pg_temp.s('p1') and e.category_id is not null), 0);
  perform pg_temp.expect('TND-22 saldo en el detalle', (d ->> 'balance')::numeric, -3000);
  perform pg_temp.expect_text('TND-22 tu turno recibido', pg_temp.round(d, 2) ->> 'turn_pending', '0.00');
  -- TND-24 la aportación vencida es compromiso
  perform pg_temp.expect('TND-24 comprometido (ronda 3 vencida)', (v ->> 'committed')::numeric, 1000);
  perform pg_temp.expect('TND-24 vencido', (v ->> 'overdue')::numeric, 1000);
  perform pg_temp.expect('TND-24 puede usar', (v ->> 'available')::numeric, 27000);
  perform pg_temp.expect_text('TND-24 enlaza a la tanda',
    (select e ->> 'item_id' from jsonb_array_elements(v -> 'items') e where e ->> 'purpose' = 'tanda_share_contribution'), pg_temp.s('s1')::text);
  perform pg_temp.expect('TND-24 atrasado en el detalle', (d ->> 'overdue')::numeric, 1000);
  perform pg_temp.expect_text('TND-24 ronda 3 vencida', pg_temp.round(d, 3) ->> 'is_overdue', 'true');
  perform pg_temp.expect_text('TND-24 siguiente aportación', d -> 'next_contribution' ->> 'round_no', '3');

  select * into p from public.planned_occurrences(pg_temp.s('h1'), '2026-10-01', '2027-02-28') x
  where x.item_id = pg_temp.s('s1') and x.purpose = 'tanda_share_turn';
  perform pg_temp.expect_text('TND-25 turno recibido en Planeación', p.status, 'confirmed');
  perform pg_temp.expect('TND-25 aportaciones en Planeación',
    (select count(*) from public.planned_occurrences(pg_temp.s('h1'), '2026-10-01', '2027-02-28') x
     where x.item_id = pg_temp.s('s1') and x.purpose = 'tanda_share_contribution'), 5);
  raise notice 'OK TND-22, TND-24 y TND-25';
end $$;

select public.record_tanda_share_contribution(gen_random_uuid(), pg_temp.s('s1'), '2026-12-16', 1000, pg_temp.s('da'));
do $$
declare v jsonb := public.availability(pg_temp.s('h1'), 'member', pg_temp.s('oa'), null);
begin
  perform pg_temp.expect('TND-26 sin compromiso vencido', (v ->> 'committed')::numeric, 0);
  perform pg_temp.expect('TND-26 le debes 2,000', (v ->> 'payable')::numeric, 2000);
end $$;
reset role;
do $$
begin
  perform pg_temp.expect('TND-26 DA', pg_temp.bal(pg_temp.s('da')), 22000);
  perform pg_temp.expect('TND-26 saldo con la tanda', pg_temp.bal(pg_temp.s('sa')), -2000);
  perform pg_temp.check_all('TND-26');
  raise notice 'OK TND-26';
end $$;

-- Permisos: B ve, no registra
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('TND-27a B aporta a la tanda de A', 'forbidden',
  format('select public.record_tanda_share_contribution(gen_random_uuid(), %L, ''2026-12-16'', 1000, %L)', pg_temp.s('s1'), pg_temp.s('db')));
select pg_temp.expect_fail('TND-27b B anula una aportación de A', 'forbidden',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('c1'), pg_temp.ver(pg_temp.s('c1'))));
do $$
declare d jsonb := public.tanda_share_detail(pg_temp.s('s1'));
begin
  perform pg_temp.expect_text('TND-27 B la ve', d ->> 'is_mine', 'false');
  perform pg_temp.expect('TND-27 B no anula', (select count(*) from jsonb_array_elements(d -> 'movements') e where (e ->> 'can_void')::boolean), 0);
  raise notice 'OK TND-27';
end $$;
reset role;

-- Un movimiento de la tanda no se edita, y otros movimientos no tocan su saldo
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('TND-28a editar una aportación', 'invalid_input',
  format('select public.update_transaction(gen_random_uuid(), %L, %s, ''2026-10-01'', 999, %L, %L, null, null, null)',
    pg_temp.s('c1'), pg_temp.ver(pg_temp.s('c1')), pg_temp.s('da'), pg_temp.s('sa')));
select pg_temp.expect_fail('TND-28b transferencia al saldo con la tanda', 'invalid_account',
  format('select public.record_transaction(gen_random_uuid(), %L, ''transfer'', ''2026-12-16'', 10, %L, %L, null, null, null)',
    pg_temp.s('h1'), pg_temp.s('da'), pg_temp.s('sa')));
reset role;

-- ---------------------------------------------------------------------
-- S2 · D46 Te entregan menos; lo das por perdido; cierre
-- ---------------------------------------------------------------------
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.s2', public.create_tanda_share(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'Tanda familia', null, 'rosa',
  500, 'weekly', '2026-11-01', 4, '{3,1}') -> 'result' ->> 'id', true);
select public.record_tanda_share_contribution(gen_random_uuid(), pg_temp.s('s2'), '2026-11-01', 1000, pg_temp.s('db'));
select public.record_tanda_share_payout(gen_random_uuid(), pg_temp.s('s2'), '2026-11-01', 2000, pg_temp.s('db'));
select public.record_tanda_share_contribution(gen_random_uuid(), pg_temp.s('s2'), '2026-11-08', 1000, pg_temp.s('db'));
select public.record_tanda_share_contribution(gen_random_uuid(), pg_temp.s('s2'), '2026-11-15', 1000, pg_temp.s('db'));
select public.record_tanda_share_payout(gen_random_uuid(), pg_temp.s('s2'), '2026-11-15', 1500, pg_temp.s('db'));
select public.record_tanda_share_contribution(gen_random_uuid(), pg_temp.s('s2'), '2026-11-22', 1000, pg_temp.s('db'));
select pg_temp.expect_fail('D46a recibir más de lo que falta', 'tanda_over_pot',
  format('select public.record_tanda_share_payout(gen_random_uuid(), %L, ''2026-12-16'', 500.01, %L)', pg_temp.s('s2'), pg_temp.s('db')));
select pg_temp.expect_fail('D46b dar por perdido más de lo que falta', 'tanda_write_off_limit',
  format('select public.write_off_tanda_share(gen_random_uuid(), %L, ''2026-12-16'', 500.01)', pg_temp.s('s2')));
select pg_temp.expect_fail('CLS-20 cerrar con pendientes', 'tanda_not_settled',
  format('select public.close_tanda_share(gen_random_uuid(), %L, %s)', pg_temp.s('s2'), pg_temp.sv(pg_temp.s('s2'))));
do $$
declare d jsonb := public.tanda_share_detail(pg_temp.s('s2'));
begin
  perform pg_temp.expect_text('D46 rondas propias ordenadas', d ->> 'my_rounds', '[1, 3]');
  perform pg_temp.expect('D46 la tanda te debe 500', (d ->> 'balance')::numeric, 500);
  perform pg_temp.expect('D46 turno 2 pendiente', (pg_temp.round(d, 3) ->> 'turn_pending')::numeric, 500);
  perform pg_temp.expect('D46 se puede dar por perdido', (d ->> 'write_off_limit')::numeric, 500);
  perform pg_temp.expect_text('D46 sin gasto todavía', (select count(*)::text from public.transactions t
                                                        where t.tanda_share_id = pg_temp.s('s2') and t.type = 'tanda_share_loss'), '0');
  perform pg_temp.expect('CLS-20 falta el turno', (select (e ->> 'amount')::numeric from jsonb_array_elements(d -> 'close_issues') e where e ->> 'code' = 'turns'), 500);
  perform pg_temp.expect('CLS-20 falta el saldo', (select (e ->> 'amount')::numeric from jsonb_array_elements(d -> 'close_issues') e where e ->> 'code' = 'balance'), 500);
  raise notice 'OK D46 (antes de darlo por perdido)';
end $$;
select set_config('t.l2', public.write_off_tanda_share(gen_random_uuid(), pg_temp.s('s2'), '2026-12-16', 500) -> 'result' ->> 'id', true);
select public.close_tanda_share(gen_random_uuid(), pg_temp.s('s2'), pg_temp.sv(pg_temp.s('s2')));
select pg_temp.expect_fail('CLS-21 aportar a una participación cerrada', 'tanda_state',
  format('select public.record_tanda_share_contribution(gen_random_uuid(), %L, ''2026-12-16'', 1, %L)', pg_temp.s('s2'), pg_temp.s('db')));
select pg_temp.expect_fail('CLS-22 anular en una participación cerrada', 'tanda_state',
  format('select public.void_transaction(gen_random_uuid(), %L, %s, ''x'')', pg_temp.s('l2'), pg_temp.ver(pg_temp.s('l2'))));
reset role;
do $$
begin
  perform pg_temp.expect('D46 DB', pg_temp.bal(pg_temp.s('db')), 7500);
  perform pg_temp.expect('D46 saldo en cero', pg_temp.bal((select s.balance_account_id from public.tanda_shares s where s.id = pg_temp.s('s2'))), 0);
  perform pg_temp.expect('D46 gasto en Intereses y comisiones', (select e.amount from public.transaction_entries e
                                                                 where e.transaction_id = pg_temp.s('l2') and e.category_id = pg_temp.s('fees')), 500);
  perform pg_temp.expect_text('D46 el gasto es de B', (select e.owner_id::text from public.transaction_entries e
                                                       where e.transaction_id = pg_temp.s('l2') and e.category_id is not null), pg_temp.s('ob')::text);
  perform pg_temp.expect_text('TND-20 misma Rosa (sin duplicar contraparte)',
    (select count(*)::text from public.counterparties c where c.household_id = pg_temp.s('h1') and lower(c.name) = 'rosa'), '1');
  perform pg_temp.expect_text('CLS-21 cerrada', (select s.status from public.tanda_shares s where s.id = pg_temp.s('s2')), 'closed');
  perform pg_temp.check_all('D46');
  raise notice 'OK D46, CLS-20..22';
end $$;

-- ---------------------------------------------------------------------
-- S3 · D47 Pasar una tanda que se llevaba como pago programado
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.item', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Tanda vecinos', pg_temp.s('oa'), 800,
  'monthly', '2026-11-16', null, false, pg_temp.s('ea'), null, pg_temp.s('cat')) -> 'result' ->> 'id', true);
select set_config('t.g1', public.confirm_occurrence(gen_random_uuid(), pg_temp.s('item'), '2026-11-16', 0, 800, '2026-11-16', pg_temp.s('ea'), null, pg_temp.s('cat')) -> 'result' ->> 'transaction_id', true);
select set_config('t.g2', public.confirm_occurrence(gen_random_uuid(), pg_temp.s('item'), '2026-12-16', 0, 800, '2026-12-16', pg_temp.s('ea'), null, pg_temp.s('cat')) -> 'result' ->> 'transaction_id', true);
select public.reconcile_account(gen_random_uuid(), pg_temp.s('ea'), '2026-11-30', 4200);
select pg_temp.expect_fail('D47a pago programado inexistente', 'not_found',
  format('select public.create_tanda_share(gen_random_uuid(), %L, %L, ''T'', null, ''Lupe'', 800, ''monthly'', ''2026-11-16'', 4, ''{4}'', %L)',
    pg_temp.s('h1'), pg_temp.s('oa'), gen_random_uuid()));
select set_config('t.r_s3', public.create_tanda_share(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tanda vecinos', null, 'Lupe',
  800, 'monthly', '2026-11-16', 4, '{4}', pg_temp.s('item'))::text, true);
select set_config('t.s3', current_setting('t.r_s3')::jsonb -> 'result' ->> 'id', true),
       set_config('t.sa3', current_setting('t.r_s3')::jsonb -> 'result' ->> 'balance_account_id', true);
reset role;
do $$
declare v jsonb := current_setting('t.r_s3')::jsonb -> 'result';
begin
  perform pg_temp.expect('D47 reclasificados', (v ->> 'reclassified')::numeric, 1);
  perform pg_temp.expect('D47 se quedan (conciliado)', (v ->> 'kept')::numeric, 1);
  perform pg_temp.expect('D47 EA sin cambio', pg_temp.bal(pg_temp.s('ea')), 3400);
  perform pg_temp.expect('D47 la tanda te debe', pg_temp.bal(pg_temp.s('sa3')), 800);
  perform pg_temp.expect_text('D47 el de noviembre sigue como gasto', (select t.status || '/' || t.type from public.transactions t where t.id = pg_temp.s('g1')), 'posted/expense');
  perform pg_temp.expect_text('D47 el de diciembre se anuló', (select t.status from public.transactions t where t.id = pg_temp.s('g2')), 'void');
  perform pg_temp.expect_text('D47 la aportación lo reemplaza', (select t.type || '/' || t.operation_date::text || '/' || t.amount::text
                                                                 from public.transactions t where t.replaces_transaction_id = pg_temp.s('g2')),
    'tanda_share_contribution/2026-12-16/800.00');
  perform pg_temp.expect('D47 el gasto del mes baja', (select coalesce(sum(e.amount), 0) from public.transaction_entries e
                                                       join public.transactions t on t.id = e.transaction_id
                                                       where e.category_id = pg_temp.s('cat') and t.status = 'posted'), 800);
  perform pg_temp.expect_text('D47 pago programado archivado', (select (i.archived_at is not null)::text from public.scheduled_items i where i.id = pg_temp.s('item')), 'true');
  perform pg_temp.expect('D47 ya no compromete', (select count(*) from public.planned_occurrences(pg_temp.s('h1'), '2026-12-01', '2027-01-31') p
                                                  where p.item_id = pg_temp.s('item')), 0);
  perform pg_temp.check_all('D47');
  raise notice 'OK D47';
end $$;

-- ---------------------------------------------------------------------
-- Resumen, Deudas, exportación y aislamiento
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare
  v jsonb := public.tanda_shares_overview(pg_temp.s('h1'));
  s1 jsonb;
begin
  perform pg_temp.expect('LST-01 tres participaciones', jsonb_array_length(v -> 'shares'), 3);
  select e into s1 from jsonb_array_elements(v -> 'shares') e where (e ->> 'id')::uuid = pg_temp.s('s1');
  perform pg_temp.expect('LST-01 S1 le debes', (s1 ->> 'balance')::numeric, -2000);
  perform pg_temp.expect_text('LST-01 S1 quien organiza', s1 ->> 'organizer', 'Rosa');
  perform pg_temp.expect_text('LST-01 S1 es mía', s1 ->> 'is_mine', 'true');
  perform pg_temp.expect('LST-01 S1 aportado', (s1 ->> 'contributed')::numeric, 3000);
  perform pg_temp.expect('LST-01 S1 recibido', (s1 ->> 'received')::numeric, 5000);
  raise notice 'OK LST-01';
end $$;
reset role;
do $$
declare va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
begin
  perform pg_temp.expect('EXIT-20 A: sus dos tandas ajenas', jsonb_array_length(va -> 'tanda_shares'), 2);
  perform pg_temp.expect('EXIT-20 sigue lo anterior', (case when va ? 'tandas' and va ? 'agreements' then 1 else 0 end), 1);
  raise notice 'OK EXIT-20';
end $$;

select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-95 X ve una tanda ajena de H1', 'not_found',
  format('select public.tanda_share_detail(%L)', pg_temp.s('s1')));
select pg_temp.expect_fail('SEC-96 X aporta', 'not_found',
  format('select public.record_tanda_share_contribution(gen_random_uuid(), %L, ''2026-12-16'', 1, %L)', pg_temp.s('s1'), pg_temp.s('da')));
select pg_temp.expect_fail('SEC-97 X crea en H1', 'not_found',
  format('select public.create_tanda_share(gen_random_uuid(), %L, %L, ''T'', null, ''Rosa'', 1, ''monthly'', ''2026-10-01'', 2, ''{1}'')',
    pg_temp.s('h1'), pg_temp.s('oa')));
do $$
begin
  perform pg_temp.expect('SEC-98 X no ve filas', (select count(*) from public.tanda_shares), 0);
  raise notice 'OK SEC-98';
end $$;
reset role;

do $$
begin
  perform pg_temp.check_all('final');
  perform pg_temp.expect('Auditoría de tandas ajenas', (select count(*) from public.audit_logs l
                                                        where l.table_name = 'tanda_shares' and l.action = 'insert'
                                                          and l.household_id = pg_temp.s('h1')), 3);
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
