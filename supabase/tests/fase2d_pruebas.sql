-- =====================================================================
-- FINANCIA · Pruebas de la entrega 2D (conciliación, comprobantes,
-- historial por cuenta y exportación personal al salir)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos ni archivos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario: A y B en H1; X en H2.
--   DA (débito de A) saldo inicial 10,000 el 1 dic; DB (débito de B) 5,000.
--   Gastos de A con DA: e1 500 (5 dic), e2 300 (10 dic), e3 200 (12 dic).
--   Saldo de DA al 10 dic: 9,200. El banco dice 9,150 → ajuste −50.
--   TA (tarjeta de A) con 2,000 del último estado de cuenta; el banco dice
--   que debe 2,100 → ajuste de 100 más de deuda.
-- Los "archivos" se simulan con filas en storage.objects.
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

create function pg_temp.t(p_name text) returns text language sql stable as $$
  select current_setting('t.' || p_name);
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

create function pg_temp.rec(p_kind text, p_date date, p_amount numeric, p_account uuid, p_to uuid, p_category uuid)
returns uuid language sql as $$
  select (public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), p_kind, p_date, p_amount, p_account, p_to, p_category)
          -> 'result' ->> 'id')::uuid;
$$;

create function pg_temp.ver(p_tx uuid) returns integer language sql stable as $$
  select t.version from public.transactions t where t.id = p_tx;
$$;

-- Estado de conciliación (lo pide el usuario actual).
create function pg_temp.ov(p_account uuid) returns jsonb language sql as $$
  select public.account_reconciliation_overview(p_account);
$$;

-- "Sube" un archivo: fila en storage.objects (como postgres).
create function pg_temp.upload(p_household uuid, p_ext text, p_mime text, p_size integer) returns text language plpgsql as $$
declare v_path text := p_household::text || '/transactions/' || gen_random_uuid()::text || '.' || p_ext;
begin
  insert into storage.objects (bucket_id, name, metadata)
  values ('attachments', v_path, jsonb_build_object('size', p_size, 'mimetype', p_mime));
  return v_path;
end $$;

create function pg_temp.sha(p_seed text) returns text language sql immutable as $$
  select encode(extensions.digest(p_seed, 'sha256'), 'hex');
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
    and p.proname in ('account_balance_at', 'reconciled_until', 'is_reconciled', 'check_reconciled_lock',
                      'purge_expired_exports', 'build_personal_export', 'create_exit_export')
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03d: auxiliares expuestos: %', v_bad; end if;

  select string_agg(t, ', ') into v_bad
  from unnest(array['account_reconciliations', 'attachments', 'personal_exports']) t
  where has_table_privilege('authenticated', 'public.' || t, 'insert')
     or has_table_privilege('authenticated', 'public.' || t, 'update')
     or has_table_privilege('authenticated', 'public.' || t, 'delete');
  if v_bad is not null then raise exception 'FALLA SEC-04: escritura directa permitida en: %', v_bad; end if;

  if not exists (select 1 from storage.buckets b where b.id = 'attachments' and not b.public and b.file_size_limit = 5242880) then
    raise exception 'FALLA ATT-00: bucket privado de comprobantes';
  end if;
  if exists (select 1 from pg_policies p where p.schemaname = 'storage' and p.tablename = 'objects'
             and p.policyname like 'financia_%' and p.cmd in ('UPDATE', 'DELETE', 'ALL')) then
    raise exception 'FALLA ATT-00: políticas de cambio o borrado en Storage';
  end if;
  raise notice 'OK SEC-01..04 (2D) y bucket privado';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio y cuentas
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba2d.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba2d.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba2d.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 2D') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('e', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba2d.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 2D') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.oa', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o join public.household_members m on m.id = o.member_id
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.mb', (select m.id::text from public.household_members m
                           where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true);

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 10000, '2026-12-01') -> 'result' ->> 'account_id'), true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20, null, null, null, '2026-12-06', 2000) -> 'result' ->> 'account_id'), true);
select set_config('t.e1', pg_temp.rec('expense', '2026-12-05', 500, pg_temp.s('da'), null, pg_temp.cat('Súper y despensa'))::text, true);
select set_config('t.e2', pg_temp.rec('expense', '2026-12-10', 300, pg_temp.s('da'), null, pg_temp.cat('Súper y despensa'))::text, true);
select set_config('t.e3', pg_temp.rec('expense', '2026-12-12', 200, pg_temp.s('da'), null, pg_temp.cat('Súper y despensa'))::text, true);

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 5000, '2026-12-01') -> 'result' ->> 'account_id'), true);
select set_config('t.eb', pg_temp.rec('expense', '2026-12-11', 400, pg_temp.s('db'), null, pg_temp.cat('Súper y despensa'))::text, true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
-- A le presta 1,000 a B (D3b: B queda como titular de líneas)
select set_config('t.loan', pg_temp.rec('loan', '2026-12-13', 1000, pg_temp.s('da'), pg_temp.s('db'), null)::text, true);

-- ---------------------------------------------------------------------
-- Conciliación
-- ---------------------------------------------------------------------
do $$
declare v jsonb;
begin
  if (pg_temp.ov(pg_temp.s('da')) ->> 'reconciled_until') is not null then raise exception 'FALLA REC-00 sin conciliar'; end if;
  v := public.account_reconciliation_overview(pg_temp.s('da'), '2026-12-10');
  perform pg_temp.expect('REC-00 saldo de la app al 10 dic', (v ->> 'balance_at_date')::numeric, 9200);

  v := public.reconcile_account(gen_random_uuid(), pg_temp.s('da'), '2026-12-10', 9150, 'Estado de cuenta de diciembre');
  perform pg_temp.expect('REC-01 diferencia', (v -> 'result' ->> 'difference')::numeric, -50);
  perform set_config('t.rec1', v -> 'result' ->> 'reconciliation_id', true);
  perform set_config('t.adj1', v -> 'result' ->> 'adjustment_transaction_id', true);
  perform pg_temp.expect('REC-01 saldo DA', pg_temp.bal(pg_temp.s('da')), 7950);
  v := public.account_reconciliation_overview(pg_temp.s('da'), '2026-12-10');
  perform pg_temp.expect('REC-01 saldo al 10 dic = banco', (v ->> 'balance_at_date')::numeric, 9150);
  perform pg_temp.expect_text('REC-01 conciliada hasta', v ->> 'reconciled_until', '2026-12-10');
  perform pg_temp.expect('REC-01 sin cambios después', (v -> 'reconciliations' -> 0 ->> 'drift')::numeric, 0);
  raise notice 'OK REC-01 conciliación con ajuste';
end $$;

reset role;
do $$
declare v numeric;
begin
  -- El ajuste es de tipo adjustment, con importe con signo, y no cuenta como gasto.
  perform pg_temp.expect_text('REC-01 tipo', (select t.type from public.transactions t where t.id = pg_temp.s('adj1')), 'adjustment');
  perform pg_temp.expect('REC-01 importe con signo', (select t.amount from public.transactions t where t.id = pg_temp.s('adj1')), -50);
  select sum(e.amount) into v
  from public.transaction_entries e join public.transactions t on t.id = e.transaction_id
  join public.categories c on c.id = e.category_id
  where e.owner_id = pg_temp.s('oa') and t.status = 'posted' and c.kind = 'expense';
  perform pg_temp.expect('REC-01 gastos sin el ajuste', v, 1000);
  raise notice 'OK REC-01 ajuste fuera de gastos';
end $$;

select pg_temp.as_user('a');
set local role authenticated;
-- REC-02: lo conciliado no cambia de importe; la descripción sí
select pg_temp.expect_fail('REC-02 editar importe conciliado', 'reconciled',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-05'', 600, %L, null, %L, null, null)',
         pg_temp.s('e1'), pg_temp.s('da'), pg_temp.cat('Súper y despensa')));
select public.update_transaction(gen_random_uuid(), pg_temp.s('e1'), 1, '2026-12-05', 500, pg_temp.s('da'), null,
                                 pg_temp.cat('Súper y despensa'), 'Súper del 5', 'Ticket perdido');
-- REC-03: mover un movimiento posterior hacia lo conciliado tampoco
select pg_temp.expect_fail('REC-03 mover fecha a lo conciliado', 'reconciled',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-09'', 200, %L, null, %L, null, null)',
         pg_temp.s('e3'), pg_temp.s('da'), pg_temp.cat('Súper y despensa')));
select public.update_transaction(gen_random_uuid(), pg_temp.s('e3'), 1, '2026-12-12', 250, pg_temp.s('da'), null,
                                 pg_temp.cat('Súper y despensa'), null, null);
-- REC-04: el ajuste de una conciliación vigente no se anula por fuera
select pg_temp.expect_fail('REC-04 anular ajuste', 'reconciled',
  format('select public.void_transaction(gen_random_uuid(), %L, 1, null)', pg_temp.s('adj1')));
select pg_temp.expect_fail('REC-04b editar ajuste', 'invalid_input',
  format('select public.update_transaction(gen_random_uuid(), %L, 1, ''2026-12-10'', 50, %L, null, null, null, null)',
         pg_temp.s('adj1'), pg_temp.s('da')));
-- REC-05: fechas no válidas
select pg_temp.expect_fail('REC-05 misma fecha', 'invalid_input',
  format('select public.reconcile_account(gen_random_uuid(), %L, ''2026-12-10'', 9150)', pg_temp.s('da')));
select pg_temp.expect_fail('REC-05b fecha anterior', 'invalid_input',
  format('select public.reconcile_account(gen_random_uuid(), %L, ''2026-12-09'', 9150)', pg_temp.s('da')));
select pg_temp.expect_fail('REC-05c fecha futura', 'invalid_input',
  format('select public.reconcile_account(gen_random_uuid(), %L, %L, 9150)', pg_temp.s('da'), date '2026-12-17'));
select pg_temp.expect_fail('REC-05d importe con 3 decimales', 'invalid_input',
  format('select public.reconcile_account(gen_random_uuid(), %L, ''2026-12-11'', 9150.123)', pg_temp.s('da')));

do $$
declare v jsonb; v2 jsonb; rq uuid := gen_random_uuid();
begin
  -- REC-06: anular y reemplazar lo conciliado (E.13)
  v := public.replace_transaction(rq, pg_temp.s('e2'), 1, '2026-12-10', 350, pg_temp.s('da'), null,
                                  pg_temp.cat('Súper y despensa'), 'Súper corregido', null, 'Eran 350');
  perform set_config('t.e2b', v -> 'result' ->> 'id', true);
  v2 := public.replace_transaction(rq, pg_temp.s('e2'), 1, '2026-12-10', 350, pg_temp.s('da'), null,
                                   pg_temp.cat('Súper y despensa'), 'Súper corregido', null, 'Eran 350');
  perform pg_temp.expect_text('REC-06 reintento', v2 ->> 'status', 'replayed');
  perform pg_temp.expect_text('REC-06 mismo reemplazo', v2 -> 'result' ->> 'id', v -> 'result' ->> 'id');
  perform pg_temp.expect_text('REC-06 original anulado',
    (select t.status from public.transactions t where t.id = pg_temp.s('e2')), 'void');
  perform pg_temp.expect_text('REC-06 enlace',
    (select t.replaces_transaction_id::text from public.transactions t where t.id = pg_temp.s('e2b')), pg_temp.t('e2'));
  -- El banco decía 9,150; ahora la app da 9,100 a esa fecha: cambio de −50
  perform pg_temp.expect('REC-06 cambio después de conciliar',
    (public.account_reconciliation_overview(pg_temp.s('da')) -> 'reconciliations' -> 0 ->> 'drift')::numeric, -50);
  raise notice 'OK REC-06 anular y reemplazar';
end $$;

-- REC-07: anular algo conciliado sí se permite (es la mitad de "anular y reemplazar")
select public.void_transaction(gen_random_uuid(), pg_temp.s('e1'), 2, 'Duplicado');
do $$
begin
  perform pg_temp.expect('REC-07 cambio después de conciliar',
    (public.account_reconciliation_overview(pg_temp.s('da')) -> 'reconciliations' -> 0 ->> 'drift')::numeric, 450);
  raise notice 'OK REC-07';
end $$;

do $$
declare v jsonb;
begin
  -- REC-08: segunda conciliación sin diferencia (no crea ajuste)
  v := public.reconcile_account(gen_random_uuid(), pg_temp.s('da'), '2026-12-12', 9350);
  perform pg_temp.expect('REC-08 sin diferencia', (v -> 'result' ->> 'difference')::numeric, 0);
  if (v -> 'result' ->> 'adjustment_transaction_id') is not null then raise exception 'FALLA REC-08 ajuste innecesario'; end if;
  perform set_config('t.rec2', v -> 'result' ->> 'reconciliation_id', true);
  raise notice 'OK REC-08';
end $$;

-- REC-09: solo se deshace la más reciente (D33)
select pg_temp.expect_fail('REC-09 deshacer una anterior', 'invalid_input',
  format('select public.undo_reconciliation(gen_random_uuid(), %L, 1)', pg_temp.s('rec1')));
select public.undo_reconciliation(gen_random_uuid(), pg_temp.s('rec2'), 1);
select public.undo_reconciliation(gen_random_uuid(), pg_temp.s('rec1'), 1);
select pg_temp.expect_fail('REC-09b deshacer dos veces', 'invalid_input',
  format('select public.undo_reconciliation(gen_random_uuid(), %L, 2)', pg_temp.s('rec1')));
do $$
begin
  perform pg_temp.expect_text('REC-09 ajuste anulado',
    (select t.status from public.transactions t where t.id = pg_temp.s('adj1')), 'void');
  perform pg_temp.expect('REC-09 saldo DA', pg_temp.bal(pg_temp.s('da')), 8400);
  if (public.account_reconciliation_overview(pg_temp.s('da')) ->> 'reconciled_until') is not null then
    raise exception 'FALLA REC-09 sigue conciliada';
  end if;
  -- Ya se puede editar de nuevo
  perform public.update_transaction(gen_random_uuid(), pg_temp.s('e3'), 2, '2026-12-09', 250, pg_temp.s('da'), null,
                                    pg_temp.cat('Súper y despensa'), null, null);
  raise notice 'OK REC-09 deshacer';
end $$;

do $$
declare v jsonb;
begin
  -- REC-11: tarjeta (lo que debes): el banco dice 2,100, la app 2,000
  v := public.reconcile_account(gen_random_uuid(), pg_temp.s('ta'), '2026-12-15', 2100);
  perform pg_temp.expect('REC-11 diferencia (más deuda)', (v -> 'result' ->> 'difference')::numeric, 100);
  perform pg_temp.expect('REC-11 saldo TA', pg_temp.bal(pg_temp.s('ta')), -2100);
  v := public.account_reconciliation_overview(pg_temp.s('ta'), '2026-12-15');
  perform pg_temp.expect('REC-11 lo que debes a esa fecha', (v ->> 'balance_at_date')::numeric, 2100);
  perform pg_temp.expect('REC-11 banco', (v -> 'reconciliations' -> 0 ->> 'bank_balance')::numeric, 2100);
  raise notice 'OK REC-11 tarjeta';
end $$;

-- REC-10: permisos y aislamiento
reset role;
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('REC-10 B concilia la cuenta de A', 'forbidden',
  format('select public.reconcile_account(gen_random_uuid(), %L, ''2026-12-14'', 1)', pg_temp.s('da')));
select pg_temp.expect_fail('REC-10b B reemplaza un gasto de A', 'forbidden',
  format('select public.replace_transaction(gen_random_uuid(), %L, 3, ''2026-12-09'', 1, %L, null, %L)',
         pg_temp.s('e3'), pg_temp.s('da'), pg_temp.cat('Súper y despensa')));
reset role;
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('REC-10c X concilia en H1', 'not_found',
  format('select public.reconcile_account(gen_random_uuid(), %L, ''2026-12-14'', 1)', pg_temp.s('da')));
select pg_temp.expect_fail('REC-10d X ve el estado', 'not_found',
  format('select public.account_reconciliation_overview(%L)', pg_temp.s('da')));
select pg_temp.expect_fail('REC-10e X deshace', 'not_found',
  format('select public.undo_reconciliation(gen_random_uuid(), %L, 1)', pg_temp.s('rec1')));
select pg_temp.expect_fail('HIST-02 X pide el historial', 'not_found',
  format('select * from public.account_history(%L)', pg_temp.s('da')));
do $$
begin
  perform pg_temp.expect('REC-10f X no ve conciliaciones', (select count(*) from public.account_reconciliations), 0);
end $$;

-- ---------------------------------------------------------------------
-- Historial por cuenta
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
begin
  if not exists (select 1 from public.account_history(pg_temp.s('da')) h where h.table_name = 'accounts' and h.action = 'insert') then
    raise exception 'FALLA HIST-01 alta de la cuenta';
  end if;
  perform pg_temp.expect('HIST-01 conciliaciones (2 altas, 2 deshechas)',
    (select count(*) from public.account_history(pg_temp.s('da')) h where h.table_name = 'account_reconciliations'), 4);
  if not exists (select 1 from public.account_history(pg_temp.s('da')) h
                 where h.table_name = 'transactions' and h.record_id = pg_temp.s('e3') and h.action = 'update') then
    raise exception 'FALLA HIST-01 edición de un movimiento';
  end if;
  if exists (select 1 from public.account_history(pg_temp.s('da')) h where h.record_id = pg_temp.s('eb')) then
    raise exception 'FALLA HIST-01 trae movimientos de otra cuenta';
  end if;
  perform pg_temp.expect('HIST-01 límite', (select count(*) from public.account_history(pg_temp.s('da'), 3)), 3);
  raise notice 'OK HIST-01';
end $$;

-- ---------------------------------------------------------------------
-- Comprobantes
-- ---------------------------------------------------------------------
reset role;
select set_config('t.p1', pg_temp.upload(pg_temp.s('h1'), 'jpg', 'image/jpeg', 120000), true),
       set_config('t.p2', pg_temp.upload(pg_temp.s('h1'), 'jpg', 'image/jpeg', 120000), true),
       set_config('t.p4', pg_temp.upload(pg_temp.s('h1'), 'pdf', 'text/plain', 1000), true),
       set_config('t.p5', pg_temp.upload(pg_temp.s('h1'), 'pdf', 'application/pdf', 6000000), true),
       set_config('t.pb', pg_temp.upload(pg_temp.s('h1'), 'png', 'image/png', 50000), true),
       set_config('t.pl', pg_temp.upload(pg_temp.s('h1'), 'pdf', 'application/pdf', 80000), true),
       set_config('t.px', pg_temp.upload(pg_temp.s('h2'), 'jpg', 'image/jpeg', 1000), true),
       set_config('t.rqa', gen_random_uuid()::text, true);

select pg_temp.as_user('a');
set local role authenticated;
do $$
declare v jsonb; v2 jsonb;
begin
  v := public.add_attachment(pg_temp.s('rqa'), pg_temp.s('e3'), pg_temp.t('p1'), 'ticket.jpg', pg_temp.sha('ticket'));
  perform set_config('t.att1', v -> 'result' ->> 'id', true);
  -- IDEM-08: el mismo envío y el mismo archivo otra vez → un solo comprobante
  v2 := public.add_attachment(pg_temp.s('rqa'), pg_temp.s('e3'), pg_temp.t('p1'), 'ticket.jpg', pg_temp.sha('ticket'));
  perform pg_temp.expect_text('IDEM-08 reintento', v2 ->> 'status', 'replayed');
  v2 := public.add_attachment(gen_random_uuid(), pg_temp.s('e3'), pg_temp.t('p2'), 'ticket (1).jpg', pg_temp.sha('ticket'));
  perform pg_temp.expect_text('IDEM-08 mismo contenido', v2 -> 'result' ->> 'id', v -> 'result' ->> 'id');
  perform pg_temp.expect_text('IDEM-08 marcado duplicado', v2 -> 'result' ->> 'duplicate', 'true');
  perform pg_temp.expect('IDEM-08 un solo registro',
    (select count(*) from public.attachments a where a.transaction_id = pg_temp.s('e3')), 1);
  perform pg_temp.expect('ATT-01 tamaño tomado de Storage',
    (select a.size_bytes from public.attachments a where a.id = pg_temp.s('att1')), 120000);
  -- Comprobante de A en el préstamo a B (B es titular de líneas: entra en su exportación)
  perform public.add_attachment(gen_random_uuid(), pg_temp.s('loan'), pg_temp.t('pl'), 'transferencia.pdf', pg_temp.sha('prestamo'));
  raise notice 'OK ATT-01 e IDEM-08';
end $$;

select pg_temp.expect_fail('ATT-02 archivo que no se subió', 'invalid_input',
  format('select public.add_attachment(gen_random_uuid(), %L, %L, ''x.jpg'', %L)',
         pg_temp.s('e3'), pg_temp.t('h1') || '/transactions/' || gen_random_uuid()::text || '.jpg', pg_temp.sha('nada')));
select pg_temp.expect_fail('ATT-03 tipo no permitido', 'invalid_input',
  format('select public.add_attachment(gen_random_uuid(), %L, %L, ''x.pdf'', %L)', pg_temp.s('e3'), pg_temp.t('p4'), pg_temp.sha('texto')));
select pg_temp.expect_fail('ATT-03b más de 5 MB', 'invalid_input',
  format('select public.add_attachment(gen_random_uuid(), %L, %L, ''x.pdf'', %L)', pg_temp.s('e3'), pg_temp.t('p5'), pg_temp.sha('grande')));
select pg_temp.expect_fail('ATT-04 ruta de otro espacio', 'invalid_input',
  format('select public.add_attachment(gen_random_uuid(), %L, %L, ''x.jpg'', %L)', pg_temp.s('e3'), pg_temp.t('px'), pg_temp.sha('ajeno')));
select pg_temp.expect_fail('ATT-04b sha256 inválido', 'invalid_input',
  format('select public.add_attachment(gen_random_uuid(), %L, %L, ''x.jpg'', ''abc'')', pg_temp.s('e3'), pg_temp.t('p2')));
select pg_temp.expect_fail('ATT-04c movimiento anulado', 'transaction_void',
  format('select public.add_attachment(gen_random_uuid(), %L, %L, ''x.jpg'', %L)', pg_temp.s('e1'), pg_temp.t('p2'), pg_temp.sha('otro')));

do $$
begin
  perform pg_temp.expect('ATT-06 A ve su archivo', (select count(*) from storage.objects o where o.name = pg_temp.t('p1')), 1);
end $$;

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('ATT-05 B adjunta a un gasto de A', 'forbidden',
  format('select public.add_attachment(gen_random_uuid(), %L, %L, ''x.jpg'', %L)', pg_temp.s('e3'), pg_temp.t('p2'), pg_temp.sha('b')));
select pg_temp.expect_fail('ATT-07 B retira el comprobante de A', 'forbidden',
  format('select public.remove_attachment(gen_random_uuid(), %L, 1)', pg_temp.s('att1')));
-- B adjunta a su propio gasto
select set_config('t.attb', public.add_attachment(gen_random_uuid(), pg_temp.s('eb'), pg_temp.t('pb'), 'super.png', pg_temp.sha('super b')) -> 'result' ->> 'id', true);

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('ATT-05b X adjunta en H1', 'not_found',
  format('select public.add_attachment(gen_random_uuid(), %L, %L, ''x.jpg'', %L)', pg_temp.s('e3'), pg_temp.t('p2'), pg_temp.sha('x')));
select pg_temp.expect_fail('ATT-06b X sube a la carpeta de H1', '42501',
  format('insert into storage.objects (bucket_id, name, metadata) values (''attachments'', %L, ''{}'')',
         pg_temp.t('h1') || '/transactions/' || gen_random_uuid()::text || '.jpg'));
do $$
begin
  perform pg_temp.expect('SEC-10 X no ve archivos de H1', (select count(*) from storage.objects o where o.name = pg_temp.t('p1')), 0);
  perform pg_temp.expect('SEC-10b X no ve comprobantes de H1', (select count(*) from public.attachments), 0);
  raise notice 'OK ATT-05, ATT-06 y SEC-10';
end $$;

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.remove_attachment(gen_random_uuid(), pg_temp.s('att1'), 1);
select pg_temp.expect_fail('ATT-07b retirar dos veces', 'invalid_input',
  format('select public.remove_attachment(gen_random_uuid(), %L, 2)', pg_temp.s('att1')));
select pg_temp.expect_fail('ATT-07c escribir directo', '42501',
  format('update public.attachments set removed_at = null where id = %L', pg_temp.s('att1')));
select pg_temp.expect_fail('ATT-07d conciliación directa', '42501',
  format('update public.account_reconciliations set status = ''active'' where id = %L', pg_temp.s('rec1')));

-- ---------------------------------------------------------------------
-- Salida de B y exportación personal (sección L)
-- ---------------------------------------------------------------------
reset role;
do $$
begin
  perform pg_temp.expect('EXIT-04 saldo DB antes', pg_temp.bal(pg_temp.s('db')), 5600);
end $$;

select set_config('t.rql', gen_random_uuid()::text, true);
select pg_temp.as_user('b');
set local role authenticated;
select public.leave_household(pg_temp.s('rql'), pg_temp.s('h1'));
do $$
begin
  -- EXIT-06: el reintento no crea otra salida ni otra exportación
  perform pg_temp.expect_text('EXIT-06 reintento',
    public.leave_household(pg_temp.s('rql'), pg_temp.s('h1')) ->> 'status', 'replayed');
  perform pg_temp.expect('EXIT-06 una exportación', (select count(*) from public.personal_exports), 1);

  -- EXIT-01: sin acceso inmediato a los datos del espacio
  perform pg_temp.expect('EXIT-01 movimientos', (select count(*) from public.transactions), 0);
  perform pg_temp.expect('EXIT-01 cuentas', (select count(*) from public.accounts), 0);
  perform pg_temp.expect('EXIT-01 auditoría', (select count(*) from public.audit_logs), 0);
  perform pg_temp.expect('EXIT-01 comprobantes', (select count(*) from public.attachments), 0);
  perform pg_temp.expect('EXIT-01 archivo de A', (select count(*) from storage.objects o where o.name = pg_temp.t('p1')), 0);

  -- EXIT-02: su exportación, con el contenido de L.3
  perform pg_temp.expect_text('EXIT-02 persona',
    (select x.data -> 'person' ->> 'display_name' from public.personal_exports x), 'Prueba B');
  perform pg_temp.expect_text('EXIT-02 motivo', (select x.reason from public.personal_exports x), 'voluntary');
  perform pg_temp.expect('EXIT-02 su gasto',
    (select count(*) from public.personal_exports x, jsonb_array_elements(x.data -> 'transactions') t
     where t ->> 'id' = pg_temp.t('eb')), 1);
  perform pg_temp.expect('EXIT-02 el préstamo de A',
    (select count(*) from public.personal_exports x, jsonb_array_elements(x.data -> 'transactions') t
     where t ->> 'id' = pg_temp.t('loan')), 1);
  perform pg_temp.expect('EXIT-02 sin gastos solo de A',
    (select count(*) from public.personal_exports x, jsonb_array_elements(x.data -> 'transactions') t
     where t ->> 'id' in (pg_temp.t('e3'), pg_temp.t('e2b'))), 0);
  perform pg_temp.expect('EXIT-02 saldo de DB al corte',
    (select (a ->> 'balance')::numeric from public.personal_exports x, jsonb_array_elements(x.data -> 'accounts') a
     where a ->> 'name' = 'Débito B'), 5600);
  perform pg_temp.expect('EXIT-02 le debe a A',
    (select (x.data -> 'totals' ->> 'payable')::numeric from public.personal_exports x), -1000);
  perform pg_temp.expect('EXIT-02 dos comprobantes',
    (select cardinality(x.attachment_paths) from public.personal_exports x), 2);

  -- D32: descarga solo los archivos de su exportación
  perform pg_temp.expect('EXIT-02 su archivo', (select count(*) from storage.objects o where o.name = pg_temp.t('pb')), 1);
  perform pg_temp.expect('EXIT-02 archivo del préstamo', (select count(*) from storage.objects o where o.name = pg_temp.t('pl')), 1);
  perform pg_temp.expect('EXIT-02 no los de A', (select count(*) from storage.objects o where o.name = pg_temp.t('p2')), 0);

  perform public.mark_export_downloaded(gen_random_uuid(), (select x.id from public.personal_exports x));
  if (select x.downloaded_at from public.personal_exports x) is null then raise exception 'FALLA EXIT-02 descarga marcada'; end if;
  raise notice 'OK EXIT-01, EXIT-02, EXIT-06';
end $$;
select pg_temp.expect_fail('EXIT-01b B pide historial', 'not_found',
  format('select * from public.account_history(%L)', pg_temp.s('db')));
select pg_temp.expect_fail('EXIT-01c B sube a H1', '42501',
  format('insert into storage.objects (bucket_id, name, metadata) values (''attachments'', %L, ''{}'')',
         pg_temp.t('h1') || '/transactions/' || gen_random_uuid()::text || '.jpg'));
select pg_temp.expect_fail('EXIT-01d B cambia su exportación', '42501',
  'update public.personal_exports set expires_at = now() + interval ''1 year''');

reset role;
select pg_temp.as_user('a');
set local role authenticated;
do $$
begin
  -- SEC-22: A no ve la exportación de B
  perform pg_temp.expect('SEC-22 A no ve la exportación de B', (select count(*) from public.personal_exports), 0);
  -- EXIT-03: el historial queda completo y B aparece como ex-integrante
  perform pg_temp.expect_text('EXIT-03 B salió',
    (select m.status from public.household_members m where m.id = pg_temp.s('mb')), 'left');
  perform pg_temp.expect_text('EXIT-03 nombre de B',
    (select p.display_name from public.profiles p where p.id = pg_temp.s('b')), 'Prueba B');
  if not exists (select 1 from public.audit_logs l where l.actor_member_id = pg_temp.s('mb')) then
    raise exception 'FALLA EXIT-03 auditoría de B';
  end if;
  perform pg_temp.expect('EXIT-03 movimientos de B', (select count(*) from public.transactions t where t.id = pg_temp.s('eb')), 1);
  perform pg_temp.expect('EXIT-03 A sigue viendo el archivo de B', (select count(*) from storage.objects o where o.name = pg_temp.t('pb')), 1);
  raise notice 'OK EXIT-03 y SEC-22';
end $$;

reset role;
do $$
declare v_bad text;
begin
  -- EXIT-04: los saldos no cambian solos y los invariantes siguen válidos
  perform pg_temp.expect('EXIT-04 saldo DB después', pg_temp.bal(pg_temp.s('db')), 5600);
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA EXIT-04 invariantes: %', v_bad; end if;

  -- EXIT-05: a los 90 días la exportación se vacía y los archivos dejan de abrirse
  update public.personal_exports set generated_at = now() - interval '91 days', expires_at = now() - interval '1 day'
  where member_id = pg_temp.s('mb');
  raise notice 'OK EXIT-04';
end $$;

select pg_temp.as_user('b');
set local role authenticated;
do $$
begin
  perform pg_temp.expect('EXIT-05 vencida se oculta', (select count(*) from public.personal_exports), 0);
  perform pg_temp.expect('EXIT-05 archivo ya no abre', (select count(*) from storage.objects o where o.name = pg_temp.t('pb')), 0);
end $$;

reset role;
do $$
begin
  perform pg_temp.expect('EXIT-05 vaciadas', private.purge_expired_exports(), 1);
end $$;

select pg_temp.as_user('b');
set local role authenticated;
do $$
begin
  perform pg_temp.expect('EXIT-05 registro marcado',
    (select count(*) from public.personal_exports x where x.purged_at is not null and x.data is null and x.attachment_paths = '{}'), 1);
  raise notice 'OK EXIT-05';
end $$;
select pg_temp.expect_fail('EXIT-05b descargar vencida', 'not_found',
  format('select public.mark_export_downloaded(gen_random_uuid(), %L)', (select x.id from public.personal_exports x)));

-- ---------------------------------------------------------------------
-- Invariantes y auditoría
-- ---------------------------------------------------------------------
reset role;
do $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV libro: %', v_bad; end if;
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_card_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA INV-8: %', v_bad; end if;
  if not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'account_reconciliations')
     or not exists (select 1 from public.audit_logs l where l.household_id = pg_temp.s('h1') and l.table_name = 'attachments') then
    raise exception 'FALLA AUD 2D';
  end if;
  if exists (select 1 from public.audit_logs l where l.table_name = 'personal_exports') then
    raise exception 'FALLA AUD exportación copiada en la auditoría';
  end if;
  raise notice 'OK invariantes y auditoría (2D)';
end $$;

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
