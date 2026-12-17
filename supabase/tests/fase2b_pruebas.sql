-- =====================================================================
-- FINANCIA · Pruebas de la entrega 2B (planeación y disponible)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario: saldos finales de la 2A (E.3 ajustado) y planeación de F.2,
-- con "hoy" = 8 de enero de 2027 (parámetro p_as_of).
--   A: DA 10,400 · EA 2,500 (efectivo) · TA debe 5,000 · B le debe 7,000
--   B: DB 22,200 · le debe 7,000 a A
--   C (Ahorro común): CC 3,500 en una cuenta de ahorro (no disponible, D7)
-- Planeación:
--   Sueldo A 10,000 cada quincena desde el 15 de enero (15 y 31)
--   Sueldo B 12,000 una vez, 15 de enero
--   A: Internet 600 (10 ene, mensual) · Gimnasio 500 (14 ene, mensual)
--      · Tanda 1,000 (14 ene, mensual; en 2B es un pago programado genérico)
--   B: Tanda 1,000 (14 ene, mensual)
--   Ahorro común: Renta 8,000 el 5 de febrero (una vez)
--   Apartado de A: "Emergencias" 2,000 en DA
--
-- Diferencias con las cifras de F.2 (escritas antes de D3b, D7 y D25):
--   * A tiene 2,500 en efectivo (no 2,000) → Tienes 12,900.
--   * Tarjeta (2C): estado de cuenta del 5 de enero, 5,000 al 25 de enero.
--     Entra en DSP-05 y en "Juntos" (fin de mes), no en DSP-02 (antes del 15).
--   * En "Juntos" la cuenta común de ahorro no cuenta (D7) y el horizonte
--     es fin de mes (D4b).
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

-- Disponible de una vista con "hoy" fijo.
create function pg_temp.av(p_view text, p_owner uuid, p_as_of date default '2027-01-08') returns jsonb language sql as $$
  select public.availability(pg_temp.s('h1'), p_view, p_owner, p_as_of);
$$;

create function pg_temp.n(p_json jsonb, p_key text) returns numeric language sql immutable as $$
  select (p_json ->> p_key)::numeric;
$$;

-- Crea un programado como el usuario actual; devuelve su id.
create function pg_temp.item(p_purpose text, p_title text, p_owner uuid, p_amount numeric, p_recurrence text,
                             p_starts date, p_account uuid, p_to uuid, p_category uuid) returns uuid language sql as $$
  select (public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), p_purpose, p_title, p_owner, p_amount,
                                       p_recurrence, p_starts, null, false, p_account, p_to, p_category)
          -> 'result' ->> 'id')::uuid;
$$;

create function pg_temp.occ_status(p_item uuid, p_due date) returns text language sql stable as $$
  select r.status from public.planned_occurrences(pg_temp.s('h1'), p_due, p_due, '2027-01-08') r
  where r.item_id = p_item and r.due_date = p_due;
$$;

create function pg_temp.occ_pending(p_item uuid, p_due date) returns numeric language sql stable as $$
  select r.pending_amount from public.planned_occurrences(pg_temp.s('h1'), p_due, p_due, '2027-01-08') r
  where r.item_id = p_item and r.due_date = p_due;
$$;

create function pg_temp.as_user(p_user text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', current_setting('t.' || p_user), 'role', 'authenticated')::text, true);
end $$;

-- ---------------------------------------------------------------------
-- Fechas (D24, DSP-14) — funciones puras, como postgres
-- ---------------------------------------------------------------------
do $$
declare v date[];
begin
  -- Mensual en día 31: en meses cortos se usa el último día
  select array_agg(d) into v from private.item_due_dates('monthly', '2027-01-31', null, '2027-04-30') d;
  if v <> array['2027-01-31', '2027-02-28', '2027-03-31', '2027-04-30']::date[] then raise exception 'FALLA DATE-01: %', v; end if;
  -- Año bisiesto
  select array_agg(d) into v from private.item_due_dates('monthly', '2028-01-31', null, '2028-03-01') d;
  if v <> array['2028-01-31', '2028-02-29']::date[] then raise exception 'FALLA DATE-02: %', v; end if;
  -- Quincenal: 15 y último día
  select array_agg(d) into v from private.item_due_dates('semimonthly', '2027-02-01', null, '2027-02-28') d;
  if v <> array['2027-02-15', '2027-02-28']::date[] then raise exception 'FALLA DATE-03: %', v; end if;
  select array_agg(d) into v from private.item_due_dates('semimonthly', '2027-01-16', null, '2027-02-15') d;
  if v <> array['2027-01-31', '2027-02-15']::date[] then raise exception 'FALLA DATE-04: %', v; end if;
  select array_agg(d) into v from private.item_due_dates('semimonthly', '2028-02-01', null, '2028-02-29') d;
  if v <> array['2028-02-15', '2028-02-29']::date[] then raise exception 'FALLA DATE-05: %', v; end if;
  -- Semanal y cada 2 semanas, con y sin fecha de fin
  select array_agg(d) into v from private.item_due_dates('weekly', '2027-01-01', null, '2027-01-29') d;
  if cardinality(v) <> 5 or v[5] <> '2027-01-29' then raise exception 'FALLA DATE-06: %', v; end if;
  select array_agg(d) into v from private.item_due_dates('weekly', '2027-01-01', '2027-01-15', '2027-01-29') d;
  if cardinality(v) <> 3 then raise exception 'FALLA DATE-07: %', v; end if;
  select array_agg(d) into v from private.item_due_dates('biweekly', '2027-01-01', null, '2027-02-11') d;
  if v <> array['2027-01-01', '2027-01-15', '2027-01-29']::date[] then raise exception 'FALLA DATE-08: %', v; end if;
  -- Una sola vez
  select array_agg(d) into v from private.item_due_dates('once', '2027-01-10', null, '2027-01-09') d;
  if v is not null then raise exception 'FALLA DATE-09: %', v; end if;
  select array_agg(d) into v from private.item_due_dates('once', '2027-01-10', null, '2027-12-31') d;
  if v <> array['2027-01-10']::date[] then raise exception 'FALLA DATE-10: %', v; end if;
  -- Hasta antes del inicio: nada
  select array_agg(d) into v from private.item_due_dates('monthly', '2027-03-10', null, '2027-01-01') d;
  if v is not null then raise exception 'FALLA DATE-11: %', v; end if;

  -- DSP-14: quincenas y hora de México
  if private.mx_date('2027-01-16 05:30:00+00') <> '2027-01-15' then raise exception 'FALLA DSP-14 hora México'; end if;
  if private.fortnight_start(private.mx_date('2027-01-16 05:30:00+00')) <> '2027-01-01'
     or private.fortnight_end(private.mx_date('2027-01-16 05:30:00+00')) <> '2027-01-15' then
    raise exception 'FALLA DSP-14 15 de enero 23:30';
  end if;
  if private.fortnight_start('2027-02-28') <> '2027-02-16' or private.fortnight_end('2027-02-16') <> '2027-02-28' then
    raise exception 'FALLA DSP-14 febrero';
  end if;
  if private.fortnight_end('2028-02-29') <> '2028-02-29' or private.fortnight_start('2028-02-29') <> '2028-02-16' then
    raise exception 'FALLA DSP-14 bisiesto';
  end if;
  if private.fortnight_start('2026-12-31') <> '2026-12-16' or private.fortnight_end('2026-12-31') <> '2026-12-31'
     or private.month_end('2026-12-05') <> '2026-12-31' then
    raise exception 'FALLA DSP-14 31 de diciembre';
  end if;
  raise notice 'OK DATE-01..11, DSP-14';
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
    and p.proname in ('occurrence_rows', 'view_owners', 'view_occurrences', 'view_money_accounts', 'lock_occurrence',
                      'validate_schedule_refs', 'check_allocation_room', 'apply_void', 'check_planning_invariants',
                      'occurrence_status', 'item_due_dates')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03c: auxiliares expuestos: %', v_bad; end if;

  select string_agg(t, ', ') into v_bad
  from unnest(array['scheduled_items', 'scheduled_occurrences', 'allocations', 'transactions']) t
  where has_table_privilege('authenticated', 'public.' || t, 'insert')
     or has_table_privilege('authenticated', 'public.' || t, 'update')
     or has_table_privilege('authenticated', 'public.' || t, 'delete');
  if v_bad is not null then raise exception 'FALLA SEC-04: escritura directa permitida en: %', v_bad; end if;

  if not coalesce((select c.reloptions @> array['security_invoker=true'] from pg_class c
                   join pg_namespace n on n.oid = c.relnamespace
                   where n.nspname = 'public' and c.relname = 'account_allocation_totals'), false) then
    raise exception 'FALLA SEC-05: account_allocation_totals sin security_invoker';
  end if;
  raise notice 'OK SEC-01..05 (2B)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y saldos (estado final de la 2A)
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba2b.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba2b.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba2b.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 2B') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('c', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba2b.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 2B') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.oc', (select o.id::text from public.economic_owners o
                           where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true);

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 17400, '2026-12-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ea', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'cash', 'Efectivo A', 2500, '2026-12-01') -> 'result' ->> 'account_id'), true);
-- Tarjeta de A (2C): corte el 5, límite 20 días después, límite de crédito 30,000.
-- Al darla de alta debía 5,000 del corte del 5 de noviembre; después se
-- captura el estado de cuenta del 5 de enero (F.2): 5,000, fecha límite 25 de enero.
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, 30000, null, null, '2026-12-01', 5000) -> 'result' ->> 'account_id'), true);
select public.register_card_statement(gen_random_uuid(), pg_temp.s('ta'), '2027-01-05', 0, 5000, '2027-01-25');
select set_config('t.cc', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oc'), 'savings', 'Cuenta común', 3500, '2026-12-01') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 15200, '2026-12-01') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
-- A le presta 7,000 a B (B le debe 7,000 a A)
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'loan', '2026-12-10', 7000, pg_temp.s('da'), pg_temp.s('db'), null);

do $$
declare v jsonb;
begin
  perform pg_temp.expect('SETUP DA', pg_temp.bal(pg_temp.s('da')), 10400);
  perform pg_temp.expect('SETUP EA', pg_temp.bal(pg_temp.s('ea')), 2500);
  perform pg_temp.expect('SETUP TA', pg_temp.bal(pg_temp.s('ta')), -5000);
  perform pg_temp.expect('SETUP DB', pg_temp.bal(pg_temp.s('db')), 22200);
  perform pg_temp.expect('SETUP CC', pg_temp.bal(pg_temp.s('cc')), 3500);

  -- DSP-06 (antes): sin planeación, el saldo real ya es 12,900. Sin ingreso
  -- registrado, el horizonte es fin de quincena (F.1).
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('DSP-06 antes', pg_temp.n(v, 'real'), 12900);
  perform pg_temp.expect_text('HOR-01 sin ingreso', v ->> 'horizon_reason', 'no_income');
  perform pg_temp.expect_text('HOR-01 fecha', v ->> 'horizon', '2027-01-15');
  perform pg_temp.expect('HOR-01 disponible', pg_temp.n(v, 'available'), 12900);
  raise notice 'OK SETUP, DSP-06 (antes), HOR-01';
end $$;

-- ---------------------------------------------------------------------
-- Planeación de F.2
-- ---------------------------------------------------------------------
-- A: apartado y programados
select set_config('t.al_em', (public.create_allocation(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('da'), 'Emergencias', 'emergency', 2000)
                              -> 'result' ->> 'id'), true);
select set_config('t.req_sa', gen_random_uuid()::text, true);
select set_config('t.sa', (public.create_scheduled_item(pg_temp.s('req_sa'), pg_temp.s('h1'), 'income', 'Sueldo A', pg_temp.s('oa'), 10000,
                           'semimonthly', '2027-01-15', null, false, pg_temp.s('da'), null, pg_temp.cat('Sueldo')) -> 'result' ->> 'id'), true);
select set_config('t.inet', pg_temp.item('expense', 'Internet', pg_temp.s('oa'), 600, 'monthly', '2027-01-10', pg_temp.s('da'), null, pg_temp.cat('Teléfono e internet'))::text, true);
select set_config('t.gym', pg_temp.item('expense', 'Gimnasio', pg_temp.s('oa'), 500, 'monthly', '2027-01-14', pg_temp.s('da'), null, pg_temp.cat('Salud'))::text, true);
select set_config('t.tanda_a', pg_temp.item('expense', 'Tanda', pg_temp.s('oa'), 1000, 'monthly', '2027-01-14', pg_temp.s('ea'), null, pg_temp.cat('Otros gastos'))::text, true);

do $$
declare v jsonb;
begin
  -- IDEM: reintento de crear el programado devuelve el mismo
  v := public.create_scheduled_item(pg_temp.s('req_sa'), pg_temp.s('h1'), 'income', 'Sueldo A', pg_temp.s('oa'), 10000,
                                    'semimonthly', '2027-01-15', null, false, pg_temp.s('da'), null, pg_temp.cat('Sueldo'));
  if v ->> 'status' <> 'replayed' or v -> 'result' ->> 'id' <> current_setting('t.sa') then
    raise exception 'FALLA IDEM (programado): %', v;
  end if;
  if (select count(*) from public.scheduled_items where household_id = pg_temp.s('h1') and title = 'Sueldo A') <> 1 then
    raise exception 'FALLA IDEM: programado duplicado';
  end if;
  -- E.4: los programados no generan líneas del libro
  if exists (select 1 from public.transactions t where t.household_id = pg_temp.s('h1') and t.scheduled_occurrence_id is not null) then
    raise exception 'FALLA E.4: un programado creó movimientos';
  end if;
  raise notice 'OK IDEM (programado), E.4';
end $$;

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.sb', pg_temp.item('income', 'Sueldo B', pg_temp.s('ob'), 12000, 'once', '2027-01-15', pg_temp.s('db'), null, pg_temp.cat('Sueldo'))::text, true);
select set_config('t.tanda_b', pg_temp.item('expense', 'Tanda', pg_temp.s('ob'), 1000, 'monthly', '2027-01-14', pg_temp.s('db'), null, pg_temp.cat('Otros gastos'))::text, true);
-- D27: cualquiera de las dos personas maneja los programados del ahorro común
select set_config('t.renta', pg_temp.item('expense', 'Renta', pg_temp.s('oc'), 8000, 'once', '2027-02-05', pg_temp.s('cc'), null, pg_temp.cat('Vivienda'))::text, true);

do $$ begin
  -- D27: B no puede crear programados a nombre de A
  perform pg_temp.expect_fail('D27-01', 'forbidden',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''expense'', ''Ajeno'', %L, 100, ''once'', ''2027-01-20'', null, false, null, null, %L)',
           pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.cat('Hogar')));
  -- D27: B no puede cambiar ni archivar los de A
  perform pg_temp.expect_fail('D27-02', 'forbidden',
    format('select public.update_scheduled_item(gen_random_uuid(), %L, 1, ''x'', 1)', pg_temp.s('gym')));
  perform pg_temp.expect_fail('D27-03', 'forbidden',
    format('select public.set_scheduled_item_archived(gen_random_uuid(), %L, 1, true)', pg_temp.s('gym')));
  -- D27 / CONC: B no puede confirmar ni saltar los de A
  perform pg_temp.expect_fail('D27-04', 'forbidden',
    format('select public.confirm_occurrence(gen_random_uuid(), %L, ''2027-01-14'', 0, 500, ''2027-01-14'', %L)',
           pg_temp.s('gym'), pg_temp.s('db')));
  perform pg_temp.expect_fail('D27-05', 'forbidden',
    format('select public.update_occurrence(gen_random_uuid(), %L, ''2027-01-14'', 0, ''skip'')', pg_temp.s('gym')));
  -- B no puede apartar dinero en una cuenta de A
  perform pg_temp.expect_fail('ALLOC-SEC', 'forbidden',
    format('select public.create_allocation(gen_random_uuid(), %L, %L, ''x'', ''other'', 10)', pg_temp.s('h1'), pg_temp.s('da')));
  -- D1: B ve los programados de A
  if (select count(*) from public.scheduled_items where household_id = pg_temp.s('h1')) <> 7 then
    raise exception 'FALLA D1: B no ve todos los programados';
  end if;
  raise notice 'OK D27-01..05, ALLOC-SEC, D1';
end $$;

-- ---------------------------------------------------------------------
-- DSP: vista personal de A (hoy = 8 de enero)
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;

do $$
declare v jsonb; p jsonb;
begin
  v := pg_temp.av('member', pg_temp.s('oa'));
  -- D4: horizonte = próximo ingreso de A, incluido ese día
  perform pg_temp.expect_text('D4 razón', v ->> 'horizon_reason', 'next_income');
  perform pg_temp.expect_text('D4 horizonte', v ->> 'horizon', '2027-01-15');
  perform pg_temp.expect('DSP-01 Tienes', pg_temp.n(v, 'real'), 12900);
  perform pg_temp.expect('DSP Apartado', pg_temp.n(v, 'allocated'), 2000);
  perform pg_temp.expect('DSP-02 Comprometido', pg_temp.n(v, 'committed'), 2100);
  perform pg_temp.expect('DSP-03 Disponible', pg_temp.n(v, 'available'), 8800);
  perform pg_temp.expect('DSP-04 Proyectado al ingreso', pg_temp.n(v, 'projected_at_horizon'), 18800);
  perform pg_temp.expect('DSP Ingreso esperado', pg_temp.n(v, 'expected_income'), 10000);
  perform pg_temp.expect('DSP Próximo ingreso', (v -> 'next_income' ->> 'amount')::numeric, 10000);
  -- DSP-06 (después): registrar ingresos esperados no cambia el saldo real
  perform pg_temp.expect('DSP-06 después', pg_temp.n(v, 'real'), 12900);
  -- DSP-07: lo que te deben no es disponible (D23-1)
  perform pg_temp.expect('DSP-07 Te deben', pg_temp.n(v, 'receivable'), 7000);
  -- Deudas informativas (tarjeta)
  perform pg_temp.expect('DSP Deudas', pg_temp.n(v, 'debts'), 5000);
  -- DSP-08: el crédito sin usar se informa, pero no es disponible (D5)
  perform pg_temp.expect('DSP-08 crédito sin usar', pg_temp.n(v, 'unused_credit'), 25000);
  perform pg_temp.expect('DSP-08 tarjeta fuera del horizonte', pg_temp.n(v, 'card_committed'), 0);
  perform pg_temp.expect('DSP Vencido', pg_temp.n(v, 'overdue'), 0);
  if jsonb_array_length(v -> 'items') <> 4 then raise exception 'FALLA DSP detalle: %', v -> 'items'; end if;

  -- Proyectado a fechas (siempre estimado)
  p := public.projected_balance(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2027-01-15', '2027-01-08');
  perform pg_temp.expect('DSP-04b proyectado 15 ene', pg_temp.n(p, 'projected'), 18800);
  -- DSP-05 (con tarjeta, 2C): el 25 de enero se pagan los 5,000 del estado de cuenta
  p := public.projected_balance(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2027-01-30', '2027-01-08');
  perform pg_temp.expect('DSP-05 proyectado 30 ene', pg_temp.n(p, 'projected'), 13800);
  p := public.projected_balance(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2027-01-31', '2027-01-08');
  perform pg_temp.expect('DSP-05b proyectado 31 ene', pg_temp.n(p, 'projected'), 23800);
  -- 14 feb: 2 ingresos (20,000), 2 meses de pagos (4,200) y la tarjeta (5,000)
  p := public.projected_balance(pg_temp.s('h1'), 'member', pg_temp.s('oa'), '2027-02-14', '2027-01-08');
  perform pg_temp.expect('DSP-05c proyectado 14 feb', pg_temp.n(p, 'projected'), 21700);
  perform pg_temp.expect_fail('PROJ-01 fecha pasada', 'invalid_input',
    format('select public.projected_balance(%L, ''member'', %L, ''2027-01-01'', ''2027-01-08'')', pg_temp.s('h1'), pg_temp.s('oa')));

  -- DSP-12: el 11 de enero Internet (10 ene) sigue comprometido, como vencido
  v := pg_temp.av('member', pg_temp.s('oa'), '2027-01-11');
  perform pg_temp.expect('DSP-12 Comprometido', pg_temp.n(v, 'committed'), 2100);
  perform pg_temp.expect('DSP-12 Vencido', pg_temp.n(v, 'overdue'), 600);
  perform pg_temp.expect('DSP-12 Disponible', pg_temp.n(v, 'available'), 8800);
  if not exists (select 1 from jsonb_array_elements(v -> 'items') e
                 where e ->> 'title' = 'Internet' and (e ->> 'is_overdue')::boolean) then
    raise exception 'FALLA DSP-12: Internet no aparece como vencido';
  end if;
  raise notice 'OK D4, DSP-01..07, DSP-12, proyectado';
end $$;

-- DSP-13: un pago el mismo día del ingreso sí entra al comprometido
select set_config('t.p300', pg_temp.item('expense', 'Pago del 15', pg_temp.s('oa'), 300, 'once', '2027-01-15', pg_temp.s('da'), null, pg_temp.cat('Hogar'))::text, true);
do $$
declare v jsonb;
begin
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('DSP-13 Comprometido', pg_temp.n(v, 'committed'), 2400);
  perform pg_temp.expect('DSP-13 Disponible', pg_temp.n(v, 'available'), 8500);
  -- Archivar: deja de contar
  perform public.set_scheduled_item_archived(gen_random_uuid(), pg_temp.s('p300'), 1, true);
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('ARCH-01 Disponible', pg_temp.n(v, 'available'), 8800);
  raise notice 'OK DSP-13, ARCH-01';
end $$;

-- D26: una aportación programada al ahorro común es compromiso personal,
-- pero no en "Juntos"
select set_config('t.apo', pg_temp.item('contribution', 'Aportación', pg_temp.s('oa'), 500, 'once', '2027-01-13', pg_temp.s('da'), pg_temp.s('cc'), null)::text, true);
do $$
declare v jsonb;
begin
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('D26 personal', pg_temp.n(v, 'committed'), 2600);
  v := pg_temp.av('joint', null);
  perform pg_temp.expect('D26 juntos', pg_temp.n(v, 'committed'), 8100);
  perform public.set_scheduled_item_archived(gen_random_uuid(), pg_temp.s('apo'), 1, true);
  raise notice 'OK D26';
end $$;

-- D23-3: un importe "Por definir" no es compromiso hasta tener cantidad
select set_config('t.luz', pg_temp.item('expense', 'Luz', pg_temp.s('oa'), null, 'once', '2027-01-12', pg_temp.s('da'), null, pg_temp.cat('Servicios'))::text, true);
do $$
declare v jsonb;
begin
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('D23-3 sin importe', pg_temp.n(v, 'committed'), 2100);
  perform pg_temp.expect('D23-3 aviso', pg_temp.n(v, 'unknown_amount_count'), 1);
  -- Se define el importe solo para esa fecha
  perform public.update_occurrence(gen_random_uuid(), pg_temp.s('luz'), '2027-01-12', 0, 'set_amount', 450);
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('D23-3 con importe', pg_temp.n(v, 'committed'), 2550);
  perform pg_temp.expect('D23-3 sin aviso', pg_temp.n(v, 'unknown_amount_count'), 0);
  -- Saltar: ya no se espera
  perform public.update_occurrence(gen_random_uuid(), pg_temp.s('luz'), '2027-01-12', 1, 'skip');
  perform pg_temp.expect_text('SKIP-01 estado', pg_temp.occ_status(pg_temp.s('luz'), '2027-01-12'), 'skipped');
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('SKIP-01 comprometido', pg_temp.n(v, 'committed'), 2100);
  -- Reabrir y volver a saltar
  perform public.update_occurrence(gen_random_uuid(), pg_temp.s('luz'), '2027-01-12', 2, 'reopen');
  perform pg_temp.expect_text('SKIP-02 reabierta', pg_temp.occ_status(pg_temp.s('luz'), '2027-01-12'), 'pending');
  perform public.update_occurrence(gen_random_uuid(), pg_temp.s('luz'), '2027-01-12', 3, 'skip');
  -- No se puede saltar dos veces
  perform pg_temp.expect_fail('SKIP-03', 'occurrence_closed',
    format('select public.update_occurrence(gen_random_uuid(), %L, ''2027-01-12'', 4, ''skip'')', pg_temp.s('luz')));
  -- Una fecha que no es de la serie no existe
  perform pg_temp.expect_fail('OCC-01', 'not_found',
    format('select public.update_occurrence(gen_random_uuid(), %L, ''2027-01-13'', 0, ''skip'')', pg_temp.s('luz')));
  raise notice 'OK D23-3, SKIP-01..03, OCC-01';
end $$;

-- ---------------------------------------------------------------------
-- DSP: vista de B, "Juntos" y "Ahorro común"
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('b');
set local role authenticated;

do $$
declare v jsonb; p jsonb;
begin
  -- DSP-10: lo que B le debe a A, sin fecha, no es compromiso
  v := pg_temp.av('member', pg_temp.s('ob'));
  perform pg_temp.expect_text('DSP-10 horizonte', v ->> 'horizon', '2027-01-15');
  perform pg_temp.expect('DSP-10 Tienes', pg_temp.n(v, 'real'), 22200);
  perform pg_temp.expect('DSP-10 Comprometido', pg_temp.n(v, 'committed'), 1000);
  perform pg_temp.expect('DSP-10 Disponible', pg_temp.n(v, 'available'), 21200);
  perform pg_temp.expect('DSP-10 Debes', pg_temp.n(v, 'payable'), 7000);

  -- DSP-11 "Juntos" hasta fin de mes (D4b), con la tarjeta de A (25 de enero). La cuenta común de ahorro no es
  -- disponible (D7). La deuda B→A es interna y no aparece.
  v := pg_temp.av('joint', null);
  perform pg_temp.expect_text('DSP-11 horizonte', v ->> 'horizon', '2027-01-31');
  perform pg_temp.expect_text('DSP-11 razón', v ->> 'horizon_reason', 'end_of_month');
  perform pg_temp.expect('DSP-11 Tienes', pg_temp.n(v, 'real'), 35100);
  perform pg_temp.expect('DSP-11 Apartado', pg_temp.n(v, 'allocated'), 2000);
  perform pg_temp.expect('DSP-11 Comprometido', pg_temp.n(v, 'committed'), 8100);
  perform pg_temp.expect('DSP-11 Disponible', pg_temp.n(v, 'available'), 25000);
  perform pg_temp.expect('DSP-11 Ingresos', pg_temp.n(v, 'expected_income'), 32000);
  perform pg_temp.expect('DSP-11 Te deben (interno)', pg_temp.n(v, 'receivable'), 0);
  perform pg_temp.expect('DSP-11 Debes (interno)', pg_temp.n(v, 'payable'), 0);

  -- D25: en "Ahorro común" cuentan todas sus cuentas (también la de ahorro)
  v := pg_temp.av('shared', null);
  perform pg_temp.expect_text('D25 horizonte', v ->> 'horizon', '2027-01-31');
  perform pg_temp.expect('D25 Tienes', pg_temp.n(v, 'real'), 3500);
  perform pg_temp.expect('D25 Comprometido (renta en febrero)', pg_temp.n(v, 'committed'), 0);
  perform pg_temp.expect('D25 Disponible', pg_temp.n(v, 'available'), 3500);
  p := public.projected_balance(pg_temp.s('h1'), 'shared', null, '2027-02-05', '2027-01-08');
  perform pg_temp.expect('D25 proyectado 5 feb', pg_temp.n(p, 'projected'), -4500);

  -- Vista de una persona que no es del espacio, o vista inválida
  perform pg_temp.expect_fail('VIEW-01', 'not_found',
    format('select public.availability(%L, ''member'', %L)', pg_temp.s('h1'), pg_temp.s('oc')));
  perform pg_temp.expect_fail('VIEW-02', 'invalid_input',
    format('select public.availability(%L, ''otra'', null)', pg_temp.s('h1')));
  raise notice 'OK DSP-10, DSP-11, D25, VIEW-01..02';
end $$;

-- ---------------------------------------------------------------------
-- Confirmar (INV-7, IDEM-07, parcial, CONC-02, anulación E.13)
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;

select set_config('t.req_inet', gen_random_uuid()::text, true);
select set_config('t.tx_inet', (public.confirm_occurrence(pg_temp.s('req_inet'), pg_temp.s('inet'), '2027-01-10', 0, 600, '2027-01-10', pg_temp.s('da'))
                                -> 'result' ->> 'transaction_id'), true);

do $$
declare v jsonb; r jsonb;
begin
  -- Se creó el movimiento real, enlazado, del tipo correcto
  perform pg_temp.expect('CONF-01 DA', pg_temp.bal(pg_temp.s('da')), 9800);
  if (select t.type from public.transactions t where t.id = pg_temp.s('tx_inet')) <> 'expense'
     or (select t.category_id from public.transactions t where t.id = pg_temp.s('tx_inet')) <> pg_temp.cat('Teléfono e internet')
     or (select t.description from public.transactions t where t.id = pg_temp.s('tx_inet')) <> 'Internet' then
    raise exception 'FALLA CONF-01: movimiento creado';
  end if;
  perform pg_temp.expect_text('CONF-01 estado', pg_temp.occ_status(pg_temp.s('inet'), '2027-01-10'), 'confirmed');

  -- Pagar un compromiso no cambia el disponible: baja lo que tienes y lo comprometido
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('CONF-02 Tienes', pg_temp.n(v, 'real'), 12300);
  perform pg_temp.expect('CONF-02 Comprometido', pg_temp.n(v, 'committed'), 1500);
  perform pg_temp.expect('CONF-02 Disponible', pg_temp.n(v, 'available'), 8800);

  -- IDEM-07: confirmar dos veces con la misma solicitud no duplica
  r := public.confirm_occurrence(pg_temp.s('req_inet'), pg_temp.s('inet'), '2027-01-10', 0, 600, '2027-01-10', pg_temp.s('da'));
  if r ->> 'status' <> 'replayed' or r -> 'result' ->> 'transaction_id' <> current_setting('t.tx_inet') then
    raise exception 'FALLA IDEM-07: %', r;
  end if;
  perform pg_temp.expect('IDEM-07 DA', pg_temp.bal(pg_temp.s('da')), 9800);
  if (select count(*) from public.transactions where scheduled_occurrence_id is not null and household_id = pg_temp.s('h1')) <> 1 then
    raise exception 'FALLA IDEM-07: movimiento duplicado';
  end if;
  -- Otro toque (otra solicitud) con la versión vieja: conflicto
  perform pg_temp.expect_fail('IDEM-07b', 'conflict',
    format('select public.confirm_occurrence(gen_random_uuid(), %L, ''2027-01-10'', 0, 600, ''2027-01-10'', %L)',
           pg_temp.s('inet'), pg_temp.s('da')));
  -- Con la versión actual: ya está confirmada
  perform pg_temp.expect_fail('IDEM-07c', 'occurrence_closed',
    format('select public.confirm_occurrence(gen_random_uuid(), %L, ''2027-01-10'', 1, 600, ''2027-01-10'', %L)',
           pg_temp.s('inet'), pg_temp.s('da')));
  -- La cuenta debe ser del titular del programado
  perform pg_temp.expect_fail('CONF-03', 'invalid_account',
    format('select public.confirm_occurrence(gen_random_uuid(), %L, ''2027-01-14'', 0, 500, ''2027-01-14'', %L)',
           pg_temp.s('gym'), pg_temp.s('cc')));
  -- Editar el movimiento enlazado hacia otra cuenta de otro titular: rechazado
  perform pg_temp.expect_fail('CONF-04', 'invalid_account',
    format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2027-01-10'', 600, %L, null, %L)',
           pg_temp.s('tx_inet'), pg_temp.s('cc'), pg_temp.cat('Teléfono e internet')));
  raise notice 'OK CONF-01..04, IDEM-07';
end $$;

-- Pago parcial del gimnasio: 300 de 500, el resto sigue pendiente
select set_config('t.tx_gym', (public.confirm_occurrence(gen_random_uuid(), pg_temp.s('gym'), '2027-01-14', 0, 300, '2027-01-14', pg_temp.s('da'))
                               -> 'result' ->> 'transaction_id'), true);
do $$
declare v jsonb;
begin
  perform pg_temp.expect_text('PART-01 estado', pg_temp.occ_status(pg_temp.s('gym'), '2027-01-14'), 'partial');
  perform pg_temp.expect('PART-01 pendiente', pg_temp.occ_pending(pg_temp.s('gym'), '2027-01-14'), 200);
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('PART-02 Comprometido', pg_temp.n(v, 'committed'), 1200);
  perform pg_temp.expect('PART-02 Disponible', pg_temp.n(v, 'available'), 8800);
  -- Saltar el resto: queda confirmada con lo pagado
  perform public.update_occurrence(gen_random_uuid(), pg_temp.s('gym'), '2027-01-14', 1, 'skip');
  perform pg_temp.expect_text('PART-03 estado', pg_temp.occ_status(pg_temp.s('gym'), '2027-01-14'), 'confirmed');
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('PART-03 Comprometido', pg_temp.n(v, 'committed'), 1000);
  -- E.13: anular el pago regresa la fecha a pendiente por el total
  perform public.void_transaction(gen_random_uuid(), pg_temp.s('tx_gym'), 1, 'prueba');
  perform pg_temp.expect_text('VOID-01 estado', pg_temp.occ_status(pg_temp.s('gym'), '2027-01-14'), 'pending');
  perform pg_temp.expect('VOID-01 pendiente', pg_temp.occ_pending(pg_temp.s('gym'), '2027-01-14'), 500);
  perform pg_temp.expect('VOID-01 DA', pg_temp.bal(pg_temp.s('da')), 9800);
  -- Confirmar más de lo esperado: confirmada
  perform public.confirm_occurrence(gen_random_uuid(), pg_temp.s('gym'), '2027-01-14', 3, 550, '2027-01-14', pg_temp.s('da'));
  perform pg_temp.expect_text('PART-04 estado', pg_temp.occ_status(pg_temp.s('gym'), '2027-01-14'), 'confirmed');
  perform pg_temp.expect('PART-04 pendiente', pg_temp.occ_pending(pg_temp.s('gym'), '2027-01-14'), 0);
  raise notice 'OK PART-01..04, VOID-01 (E.13)';
end $$;

-- CONC-02: las dos personas confirman la renta del ahorro común a la vez
select set_config('t.tx_renta', (public.confirm_occurrence(gen_random_uuid(), pg_temp.s('renta'), '2027-02-05', 0, 1000, '2027-02-01', pg_temp.s('cc'))
                                 -> 'result' ->> 'transaction_id'), true);
reset role;
select pg_temp.as_user('b');
set local role authenticated;
do $$ begin
  perform pg_temp.expect_text('CONC-02 parcial', pg_temp.occ_status(pg_temp.s('renta'), '2027-02-05'), 'partial');
  perform pg_temp.expect('CONC-02 CC', pg_temp.bal(pg_temp.s('cc')), 2500);
  -- B lo intenta con la versión que vio antes: conflicto, no se duplica
  perform pg_temp.expect_fail('CONC-02', 'conflict',
    format('select public.confirm_occurrence(gen_random_uuid(), %L, ''2027-02-05'', 0, 8000, ''2027-02-01'', %L)',
           pg_temp.s('renta'), pg_temp.s('cc')));
  perform pg_temp.expect('CONC-02 CC sin duplicar', pg_temp.bal(pg_temp.s('cc')), 2500);
  -- B completa el resto con la versión actual
  perform public.confirm_occurrence(gen_random_uuid(), pg_temp.s('renta'), '2027-02-05', 1, 7000, '2027-02-01', pg_temp.s('cc'));
  perform pg_temp.expect_text('CONC-02 completa', pg_temp.occ_status(pg_temp.s('renta'), '2027-02-05'), 'confirmed');
  -- D2: B puede anular el pago de A porque solo toca el ahorro común
  perform public.void_transaction(gen_random_uuid(), pg_temp.s('tx_renta'), 1, 'prueba');
  perform pg_temp.expect_text('VOID-02 estado', pg_temp.occ_status(pg_temp.s('renta'), '2027-02-05'), 'partial');
  perform pg_temp.expect('VOID-02 pendiente', pg_temp.occ_pending(pg_temp.s('renta'), '2027-02-05'), 1000);
  raise notice 'OK CONC-02, VOID-02';
end $$;

-- ---------------------------------------------------------------------
-- Apartados (D7, C.3)
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb; v_al uuid;
begin
  -- DA tiene 9,250 y ya hay 2,000 apartados: no caben 7,300 más
  perform pg_temp.expect('ALLOC DA', pg_temp.bal(pg_temp.s('da')), 9250);
  perform pg_temp.expect_fail('ALLOC-01', 'allocation_exceeds_balance',
    format('select public.create_allocation(gen_random_uuid(), %L, %L, ''Viaje'', ''savings_goal'', 7300)', pg_temp.s('h1'), pg_temp.s('da')));
  -- 7,250 sí caben exactos
  v_al := (public.create_allocation(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('da'), 'Viaje', 'savings_goal', 7250) -> 'result' ->> 'id')::uuid;
  if (select free from public.account_allocation_totals where account_id = pg_temp.s('da')) <> 0 then
    raise exception 'FALLA ALLOC-02: saldo libre';
  end if;
  -- Aumentar más allá del saldo: no; bajar: sí
  perform pg_temp.expect_fail('ALLOC-03', 'allocation_exceeds_balance',
    format('select public.update_allocation(gen_random_uuid(), %L, 1, ''Viaje'', ''savings_goal'', 7251)', v_al));
  perform public.update_allocation(gen_random_uuid(), v_al, 1, 'Viaje', 'savings_goal', 1000);
  -- Liberar: vuelve a contar como disponible
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('ALLOC-04 Apartado', pg_temp.n(v, 'allocated'), 3000);
  perform public.release_allocation(gen_random_uuid(), v_al, 2);
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('ALLOC-04 liberado', pg_temp.n(v, 'allocated'), 2000);
  perform pg_temp.expect_fail('ALLOC-05', 'allocation_released',
    format('select public.release_allocation(gen_random_uuid(), %L, 3)', v_al));
  -- D7: un apartado marcado "cuenta como disponible" no se resta
  perform public.create_allocation(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ea'), 'Para la semana', 'other', 500, true);
  v := pg_temp.av('member', pg_temp.s('oa'));
  perform pg_temp.expect('ALLOC-06 D7', pg_temp.n(v, 'allocated'), 2000);
  -- No se aparta en tarjetas
  perform pg_temp.expect_fail('ALLOC-07', 'invalid_account',
    format('select public.create_allocation(gen_random_uuid(), %L, %L, ''x'', ''other'', 10)', pg_temp.s('h1'), pg_temp.s('ta')));
  -- Un gasto posterior puede dejar el apartado arriba del saldo: aviso suave
  perform public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2027-01-09', 8000, pg_temp.s('da'), null, pg_temp.cat('Hogar'));
  if not (select exceeds_balance from public.account_allocation_totals where account_id = pg_temp.s('da')) then
    raise exception 'FALLA ALLOC-08: aviso de apartado mayor al saldo';
  end if;
  raise notice 'OK ALLOC-01..08';
end $$;

-- ---------------------------------------------------------------------
-- Validaciones
-- ---------------------------------------------------------------------
do $$ begin
  perform pg_temp.expect_fail('VAL-01 inicio viejo', 'invalid_input',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''expense'', ''x'', %L, 10, ''once'', %L, null, false, null, null, %L)',
           pg_temp.s('h1'), pg_temp.s('oa'), date '2026-11-06', pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-02 aportación del ahorro común', 'invalid_input',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''contribution'', ''x'', %L, 10, ''once'', ''2027-01-20'', null, false, null, %L, null)',
           pg_temp.s('h1'), pg_temp.s('oc'), pg_temp.s('cc')));
  perform pg_temp.expect_fail('VAL-03 categoría de ingreso en gasto', 'invalid_category',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''expense'', ''x'', %L, 10, ''once'', ''2027-01-20'', null, false, null, null, %L)',
           pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.cat('Sueldo')));
  perform pg_temp.expect_fail('VAL-04 cuenta de otro titular', 'invalid_account',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''expense'', ''x'', %L, 10, ''once'', ''2027-01-20'', null, false, %L, null, %L)',
           pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('db'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-05 importe con 3 decimales', 'invalid_input',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''expense'', ''x'', %L, 10.001, ''once'', ''2027-01-20'', null, false, null, null, %L)',
           pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-06 repetición inválida', 'invalid_input',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''expense'', ''x'', %L, 10, ''diario'', ''2027-01-20'', null, false, null, null, %L)',
           pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.cat('Hogar')));
  perform pg_temp.expect_fail('VAL-07 apoyo no es programable', 'invalid_category',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''expense'', ''x'', %L, 10, ''once'', ''2027-01-20'', null, false, null, null, %L)',
           pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.cat('Apoyo dado')));
  -- El fin no puede dejar fuera una fecha ya guardada (Internet 10 ene)
  perform pg_temp.expect_fail('VAL-08 fin antes de lo confirmado', 'invalid_input',
    format('select public.update_scheduled_item(gen_random_uuid(), %L, 1, ''Internet'', 600, ''2027-01-09'', false, %L, null, %L)',
           pg_temp.s('inet'), pg_temp.s('da'), pg_temp.cat('Teléfono e internet')));
  -- Conflicto de versión al editar
  perform public.update_scheduled_item(gen_random_uuid(), pg_temp.s('inet'), 1, 'Internet casa', 650, '2027-06-30', false,
                                       pg_temp.s('da'), null, pg_temp.cat('Teléfono e internet'));
  perform pg_temp.expect_fail('CONC-01 programado', 'conflict',
    format('select public.update_scheduled_item(gen_random_uuid(), %L, 1, ''Otro'', 600)', pg_temp.s('inet')));
  -- El cambio de importe aplica a las fechas pendientes, no a las confirmadas
  perform pg_temp.expect('EDIT-01 confirmada', (select r.confirmed_amount from public.planned_occurrences(pg_temp.s('h1'), '2027-01-10', '2027-01-10', '2027-01-08') r
                                              where r.item_id = pg_temp.s('inet')), 600);
  perform pg_temp.expect_text('EDIT-01 estado', pg_temp.occ_status(pg_temp.s('inet'), '2027-01-10'), 'confirmed');
  perform pg_temp.expect('EDIT-02 febrero', (select r.pending_amount from public.planned_occurrences(pg_temp.s('h1'), '2027-02-10', '2027-02-10', '2027-01-08') r
                                           where r.item_id = pg_temp.s('inet')), 650);
  -- Fin de la serie
  if exists (select 1 from public.planned_occurrences(pg_temp.s('h1'), '2027-07-01', '2027-12-31', '2027-01-08') r
             where r.item_id = pg_temp.s('inet') and r.due_date >= '2027-07-01') then
    raise exception 'FALLA EDIT-03: fechas después del fin';
  end if;
  -- Programado archivado: no se confirma
  perform pg_temp.expect_fail('ARCH-02', 'schedule_archived',
    format('select public.confirm_occurrence(gen_random_uuid(), %L, ''2027-01-15'', 0, 300, ''2027-01-15'', %L)',
           pg_temp.s('p300'), pg_temp.s('da')));
  -- Rango del calendario
  perform pg_temp.expect_fail('RANGE-01', 'invalid_input',
    format('select * from public.planned_occurrences(%L, ''2027-01-01'', ''2028-12-31'')', pg_temp.s('h1')));
  raise notice 'OK VAL-01..08, CONC-01, EDIT-01..03, ARCH-02, RANGE-01';
end $$;

-- ---------------------------------------------------------------------
-- Aislamiento: X (otro espacio) no ve ni toca nada de H1
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('x');
set local role authenticated;
do $$ begin
  perform pg_temp.expect_fail('SEC-26 disponible ajeno', 'not_found',
    format('select public.availability(%L, ''joint'', null)', pg_temp.s('h1')));
  perform pg_temp.expect_fail('SEC-27 calendario ajeno', 'not_found',
    format('select * from public.planned_occurrences(%L, ''2027-01-01'', ''2027-02-28'')', pg_temp.s('h1')));
  perform pg_temp.expect_fail('SEC-28 proyectado ajeno', 'not_found',
    format('select public.projected_balance(%L, ''shared'', null, ''2027-02-01'', ''2027-01-08'')', pg_temp.s('h1')));
  perform pg_temp.expect_fail('SEC-29 confirmar ajeno', 'not_found',
    format('select public.confirm_occurrence(gen_random_uuid(), %L, ''2027-01-14'', 0, 1000, ''2027-01-14'', %L)',
           pg_temp.s('tanda_b'), pg_temp.s('db')));
  perform pg_temp.expect_fail('SEC-30 editar ajeno', 'not_found',
    format('select public.update_scheduled_item(gen_random_uuid(), %L, 1, ''x'', 1)', pg_temp.s('tanda_b')));
  perform pg_temp.expect_fail('SEC-31 apartado ajeno', 'not_found',
    format('select public.release_allocation(gen_random_uuid(), %L, 1)', pg_temp.s('al_em')));
  perform pg_temp.expect_fail('SEC-32 crear en espacio ajeno', 'not_found',
    format('select public.create_scheduled_item(gen_random_uuid(), %L, ''expense'', ''x'', %L, 10, ''once'', ''2027-01-20'', null, false, null, null, %L)',
           pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.cat('Hogar')));
  if exists (select 1 from public.scheduled_items where household_id = pg_temp.s('h1'))
     or exists (select 1 from public.scheduled_occurrences where household_id = pg_temp.s('h1'))
     or exists (select 1 from public.allocations where household_id = pg_temp.s('h1'))
     or exists (select 1 from public.account_allocation_totals where household_id = pg_temp.s('h1')) then
    raise exception 'FALLA SEC-33: X ve datos de planeación de H1';
  end if;
  -- Escritura directa: sin permiso
  perform pg_temp.expect_fail('SEC-34', '42501',
    format('insert into public.allocations (household_id, account_id, title, purpose, amount, created_by, updated_by) values (%L, %L, ''x'', ''other'', 1, %L, %L)',
           pg_temp.s('h2'), pg_temp.s('da'), pg_temp.s('a'), pg_temp.s('a')));
  raise notice 'OK SEC-26..34';
end $$;

-- Sin sesión (anon) no se ejecuta nada
reset role;
select set_config('request.jwt.claims', '', true);
set local role anon;
do $$ begin
  perform pg_temp.expect_fail('SEC-35 anon', '42501',
    format('select public.availability(%L, ''joint'', null)', pg_temp.s('h1')));
  raise notice 'OK SEC-35';
end $$;

-- ---------------------------------------------------------------------
-- Invariantes finales (como postgres)
-- ---------------------------------------------------------------------
reset role;
do $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV libro: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_planning_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-7: %', v_bad; end if;
  -- Auditoría de la planeación
  if not exists (select 1 from public.audit_logs where household_id = pg_temp.s('h1') and table_name = 'scheduled_occurrences')
     or not exists (select 1 from public.audit_logs where household_id = pg_temp.s('h1') and table_name = 'allocations') then
    raise exception 'FALLA AUD: sin auditoría de planeación';
  end if;
  raise notice 'OK INV-1..7, AUD';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
