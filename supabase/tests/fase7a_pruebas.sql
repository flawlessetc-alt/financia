-- =====================================================================
-- FINANCIA · Pruebas de la entrega 7A (avisos y recordatorios)
--
-- CÓMO EJECUTAR: igual que fase1_pruebas.sql. Todo ocurre dentro de una
-- transacción que termina en ROLLBACK: NO deja datos.
-- Resultado esperado: última fila "TODAS LAS PRUEBAS PASARON".
--
-- Escenario (hoy = lunes 14 dic 2026): A y B en H1; X en H2.
--   De A: Renta 5,000 mensual desde el 15 dic; Sueldo 8,000 el 17 dic;
--   Gimnasio 400 el 10 dic (sin confirmar); meta "Viaje" para el 15 dic;
--   recordatorio propio "Revisar estado de cuenta" mensual desde el 14 nov;
--   tanda "Vecinos" de 500 mensual desde el 15 dic (Juan y A; A administra);
--   tarjeta con corte el 5 y pago 20 días después, compra de 1,200 el 3 dic.
--   Del ahorro común: "Pagar predial" mensual desde el 14 dic.
--   A propone a B un acuerdo: A le debe 1,000 en un pago el 15 dic.
-- Cifras escritas antes (anticipación por omisión: 1 día; propios: 0):
--   A recibe 7: Renta (15, 5,000), Gimnasio (10, vencido, 400), Viaje (15),
--     Predial (14), Revisar (14), aportación a la tanda (15, 500) y cobro a
--     Juan (15, 500). NO: Sueldo (17) ni tarjeta (25).
--   B recibe 2: Predial (común) y la propuesta de acuerdo.
--   Con 3 días de anticipación en programaciones, A recibe además el Sueldo.
--   B acepta: su aviso de propuesta se retira; A recibe el pago (15, 1,000).
--   A paga 400: B recibe "confirma si recibiste" (400); el de A queda en 600.
--   Celular de A: 9 avisos, 3 con fecha de hoy o antes →
--     "Tienes 9 avisos nuevos. 3 vencen hoy o ya vencieron."
--   El 24 dic: aviso de la tarjeta (vence el 25) por 1,200.
--   El 14 ene: Predial y Revisar se repiten para A; B apagó los propios.
-- =====================================================================

begin;

create or replace function private.today_mx()
returns date
language sql
stable
set search_path = ''
as $$
  select date '2026-12-14';
$$;

-- ---------------------------------------------------------------------
-- Auxiliares temporales (desaparecen con el ROLLBACK)
-- ---------------------------------------------------------------------
create function pg_temp.s(p_name text) returns uuid language sql stable as $$
  select current_setting('t.' || p_name)::uuid;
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
  select c.id from public.categories c where c.household_id = pg_temp.s('h1') and c.name = p_name;
$$;

-- Avisos vigentes (sin atender ni descartar) de una persona; opcionalmente de un tipo de origen.
create function pg_temp.live(p_member text, p_source text default null) returns integer language sql stable as $$
  select count(*)::integer from public.notifications n
  where n.member_id = pg_temp.s(p_member) and n.resolved_at is null and n.dismissed_at is null
    and (p_source is null or n.source_type = p_source);
$$;

-- Un aviso por origen y fecha.
create function pg_temp.notif(p_member text, p_source_id uuid, p_due date) returns public.notifications language sql stable as $$
  select * from public.notifications n
  where n.member_id = pg_temp.s(p_member) and n.source_id = p_source_id and n.due_date = p_due;
$$;

-- Libro completo: movimientos, asientos y suma de saldos.
create function pg_temp.ledger() returns text language sql stable as $$
  select concat_ws('/', (select count(*) from public.transactions), (select count(*) from public.transaction_entries),
                   (select coalesce(sum(b.balance), 0) from public.account_balances b),
                   (select count(*) from public.scheduled_occurrences));
$$;

create function pg_temp.check_all(p_id text) returns void language plpgsql as $$
declare v_bad text;
begin
  select string_agg(code || ':' || detail, ', ') into v_bad from private.check_ledger_invariants(pg_temp.s('h1'));
  if v_bad is not null then raise exception 'FALLA % INV libro: %', p_id, v_bad; end if;
end $$;

-- ---------------------------------------------------------------------
-- Catálogo de seguridad (como postgres)
-- ---------------------------------------------------------------------
do $$
declare
  v_bad text;
  t text;
begin
  foreach t in array array['financial_reminders', 'reminder_settings', 'notifications', 'push_subscriptions'] loop
    if not (select c.relrowsecurity from pg_class c where c.oid = ('public.' || t)::regclass) then
      raise exception 'FALLA SEC-01: % sin RLS', t;
    end if;
    if has_table_privilege('authenticated', 'public.' || t, 'insert') or has_table_privilege('authenticated', 'public.' || t, 'update')
       or has_table_privilege('authenticated', 'public.' || t, 'delete') then
      raise exception 'FALLA SEC-04: escritura directa en %', t;
    end if;
    if not exists (select 1 from pg_trigger g where g.tgrelid = ('public.' || t)::regclass and g.tgname = 'audit') then
      raise exception 'FALLA SEC-05: % sin auditoría', t;
    end if;
  end loop;
  if has_table_privilege('authenticated', 'public.push_subscriptions', 'select') then
    raise exception 'FALLA SEC-04b: la app puede leer las claves de los dispositivos';
  end if;
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%');
  if v_bad is not null then raise exception 'FALLA SEC-02: sin search_path: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03: ejecutables por anon: %', v_bad; end if;
  if has_function_privilege('authenticated', 'public.push_outbox()', 'execute')
     or has_function_privilege('authenticated', 'public.push_report(jsonb)', 'execute')
     or has_function_privilege('authenticated', 'private.generate_notifications(uuid, date)', 'execute')
     or has_function_privilege('authenticated', 'private.run_daily_notifications(date)', 'execute') then
    raise exception 'FALLA SEC-03f: función del servidor expuesta a la app';
  end if;
  if not has_function_privilege('service_role', 'public.push_outbox()', 'execute') then
    raise exception 'FALLA SEC-03h: el servidor no puede preparar envíos';
  end if;
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname in ('refresh_notifications', 'notifications_inbox', 'mark_notifications_read',
    'dismiss_notification', 'reminder_settings', 'update_reminder_setting', 'financial_reminders', 'create_financial_reminder',
    'update_financial_reminder', 'archive_financial_reminder', 'save_push_subscription', 'delete_push_subscription', 'push_devices')
    and not has_function_privilege('authenticated', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03g: funciones sin permiso: %', v_bad; end if;
  raise notice 'OK SEC-01..05 (7A)';
end $$;

-- ---------------------------------------------------------------------
-- Usuarios, espacio, cuentas y lo que genera avisos
-- ---------------------------------------------------------------------
select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.x', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('a'), 'authenticated', 'authenticated', 'prueba7a.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('b'), 'authenticated', 'authenticated', 'prueba7a.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', pg_temp.s('x'), 'authenticated', 'authenticated', 'prueba7a.x@financia.test', now(), '{}', '{"display_name":"Prueba X"}', now(), now());

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.h1', (public.create_household(gen_random_uuid(), 'Casa 7A') -> 'result' ->> 'household_id'), true);
select set_config('t.tok', repeat('z', 43), true);
select public.create_invitation(gen_random_uuid(), pg_temp.s('h1'), 'prueba7a.b@financia.test', current_setting('t.tok'));

reset role;
select pg_temp.as_user('b');
set local role authenticated;
select public.accept_invitation(gen_random_uuid(), current_setting('t.tok'));

reset role;
select pg_temp.as_user('x');
set local role authenticated;
select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Otra casa 7A') -> 'result' ->> 'household_id'), true);

reset role;
select set_config('t.hma', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('a') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hmb', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('b') and m.household_id = pg_temp.s('h1')), true),
       set_config('t.hmx', (select m.id::text from public.household_members m where m.user_id = pg_temp.s('x') and m.household_id = pg_temp.s('h2')), true);
select set_config('t.oa', (select o.id::text from public.economic_owners o where o.member_id = pg_temp.s('hma')), true),
       set_config('t.ob', (select o.id::text from public.economic_owners o where o.member_id = pg_temp.s('hmb')), true),
       set_config('t.os', (select o.id::text from public.economic_owners o where o.household_id = pg_temp.s('h1') and o.kind = 'shared'), true);

-- El aviso del cierre semanal (7B) se prueba en fase7b_pruebas.sql: aquí se apaga.
select pg_temp.as_user('b');
set local role authenticated;
select public.update_reminder_setting(gen_random_uuid(), pg_temp.s('h1'), 'weekly', false, 1, true);
select set_config('t.db', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('ob'), 'checking', 'Débito B', 5000, '2026-10-01') -> 'result' ->> 'account_id'), true);

reset role;
select pg_temp.as_user('a');
set local role authenticated;
select public.update_reminder_setting(gen_random_uuid(), pg_temp.s('h1'), 'weekly', false, 1, true);
select set_config('t.da', (public.create_account(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'checking', 'Débito A', 10000, '2026-10-01') -> 'result' ->> 'account_id'), true);
select set_config('t.renta', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Renta', pg_temp.s('oa'), 5000,
  'monthly', '2026-12-15', null, false, pg_temp.s('da'), null, pg_temp.cat('Súper y despensa')) -> 'result' ->> 'id', true);
select set_config('t.sueldo', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'income', 'Sueldo A', pg_temp.s('oa'), 8000,
  'once', '2026-12-17', null, false, pg_temp.s('da'), null, pg_temp.cat('Sueldo')) -> 'result' ->> 'id', true);
select set_config('t.gym', public.create_scheduled_item(gen_random_uuid(), pg_temp.s('h1'), 'expense', 'Gimnasio', pg_temp.s('oa'), 400,
  'once', '2026-12-10', null, false, pg_temp.s('da'), null, pg_temp.cat('Súper y despensa')) -> 'result' ->> 'id', true);
select set_config('t.viaje', public.create_savings_goal(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'savings', 'Viaje', 3000,
  '2026-12-15') -> 'result' ->> 'id', true);
select set_config('t.r_tanda', public.create_tanda(gen_random_uuid(), pg_temp.s('h1'), 'Vecinos', 500, 'monthly', '2026-12-15',
  pg_temp.s('da'), jsonb_build_array(jsonb_build_object('name', 'Juan'), jsonb_build_object('owner_id', pg_temp.s('oa'))))::text, true);
select set_config('t.tanda', current_setting('t.r_tanda')::jsonb -> 'result' ->> 'id', true);
select set_config('t.ta', (public.create_credit_card(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), 'Tarjeta A', 5, 'days_after_cutoff', 20,
  null, null, null, '2026-12-01') -> 'result' ->> 'account_id'), true);
select public.record_transaction(gen_random_uuid(), pg_temp.s('h1'), 'expense', '2026-12-03', 1200, pg_temp.s('ta'),
  null, pg_temp.cat('Súper y despensa'), 'Compra con tarjeta');
select set_config('t.r_rev', gen_random_uuid()::text, true);
select set_config('t.revisar', public.create_financial_reminder(pg_temp.s('r_rev'), pg_temp.s('h1'), pg_temp.s('oa'),
  'Revisar estado de cuenta', null, '2026-11-14', 'monthly') -> 'result' ->> 'id', true);
select set_config('t.predial', public.create_financial_reminder(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('os'),
  'Pagar predial', 'Antes de fin de mes', '2026-12-14', 'monthly') -> 'result' ->> 'id', true);
select set_config('t.g1', public.propose_agreement(gen_random_uuid(), pg_temp.s('h1'), pg_temp.s('oa'), pg_temp.s('ob'),
  'Préstamo del celular', 1000, 'single', null, null, '2026-12-15') -> 'result' ->> 'agreement_id', true);
reset role;

-- La propuesta se hizo "hoy" (la hora real del servidor no es la fecha fija de la prueba).
update public.agreement_terms set proposed_at = timestamptz '2026-12-14 10:00:00-06'
where id = (select g.pending_terms_id from public.financial_agreements g where g.id = pg_temp.s('g1'));

-- ---------------------------------------------------------------------
-- AVI-01 Cada tipo de aviso con su fecha y anticipación
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.req1', gen_random_uuid()::text, true);
select set_config('t.r1', public.refresh_notifications(pg_temp.s('req1'), pg_temp.s('h1'))::text, true);
reset role;

do $$
declare
  n public.notifications;
begin
  perform pg_temp.expect('AVI-01 A recibe 7', pg_temp.live('hma'), 7);
  perform pg_temp.expect('AVI-01 B recibe 2', pg_temp.live('hmb'), 2);
  -- Al dar de alta los recordatorios ya se generó lo de ese momento: falta solo la propuesta.
  perform pg_temp.expect('AVI-01 creados en la corrida', (current_setting('t.r1')::jsonb -> 'result' ->> 'created')::int, 1);

  n := pg_temp.notif('hma', pg_temp.s('renta'), '2026-12-15');
  perform pg_temp.expect_text('AVI-01a renta', n.kind || '|' || n.title || '|' || n.amount, 'scheduled|Pago: Renta|5000.00');
  perform pg_temp.expect_text('AVI-01a lleva a confirmar', n.link, '/planeacion/' || pg_temp.s('renta') || '?confirmar=2026-12-15');
  n := pg_temp.notif('hma', pg_temp.s('gym'), '2026-12-10');
  perform pg_temp.expect_text('AVI-01b vencido sin confirmar', n.title || '|' || n.amount, 'Pago: Gimnasio|400.00');
  perform pg_temp.expect('AVI-01c sueldo del 17 aún no', pg_temp.live('hma', 'scheduled_item'), 2);
  perform pg_temp.expect('AVI-01d tarjeta del 25 aún no', pg_temp.live('hma', 'card_payment'), 0);
  n := pg_temp.notif('hma', pg_temp.s('viaje'), '2026-12-15');
  perform pg_temp.expect_text('AVI-01e meta', n.kind || '|' || n.title || '|' || n.link, 'goal|Fecha de tu meta: Viaje|/metas/' || pg_temp.s('viaje'));
  perform pg_temp.expect('AVI-01f tanda: aportación', pg_temp.live('hma', 'tanda_contribution'), 1);
  perform pg_temp.expect('AVI-01f tanda: cobro a Juan', pg_temp.live('hma', 'tanda_collect'), 1);
  perform pg_temp.expect('AVI-01f tanda: aportación 500',
    (select n2.amount from public.notifications n2 where n2.member_id = pg_temp.s('hma') and n2.source_type = 'tanda_contribution'), 500);
  n := pg_temp.notif('hma', pg_temp.s('revisar'), '2026-12-14');
  perform pg_temp.expect_text('AVI-01g recordatorio propio', n.kind || '|' || n.title, 'custom|Revisar estado de cuenta');
  perform pg_temp.expect('AVI-01g el de noviembre ya no', (select count(*) from public.notifications x
    where x.source_id = pg_temp.s('revisar') and x.due_date = '2026-11-14'), 0);
  perform pg_temp.expect('AVI-01h propuesta para B', pg_temp.live('hmb', 'agreement_proposal'), 1);
  perform pg_temp.expect('AVI-01h la propuesta no es para A', pg_temp.live('hma', 'agreement_proposal'), 0);
  raise notice 'OK AVI-01 tipos, fechas y anticipación';
end $$;

-- ---------------------------------------------------------------------
-- AVI-02 Lo tuyo no le llega a la otra persona; lo común, a las dos
-- ---------------------------------------------------------------------
do $$
begin
  perform pg_temp.expect('AVI-02 predial para A', (select count(*) from public.notifications n
    where n.source_id = pg_temp.s('predial') and n.member_id = pg_temp.s('hma')), 1);
  perform pg_temp.expect('AVI-02 predial para B', (select count(*) from public.notifications n
    where n.source_id = pg_temp.s('predial') and n.member_id = pg_temp.s('hmb')), 1);
  perform pg_temp.expect('AVI-02 nada de A le llega a B', (select count(*) from public.notifications n
    where n.member_id = pg_temp.s('hmb') and n.source_id in (pg_temp.s('renta'), pg_temp.s('gym'), pg_temp.s('viaje'),
      pg_temp.s('tanda'), pg_temp.s('revisar'))), 0);
  perform pg_temp.expect('AVI-02 nada en otro espacio', (select count(*) from public.notifications n
    where n.household_id = pg_temp.s('h2')), 0);
  raise notice 'OK AVI-02 destinatarios';
end $$;

-- RLS: cada quien ve solo su bandeja.
select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect('AVI-02 RLS: B solo ve los suyos', (select count(*) from public.notifications), 2);
select pg_temp.expect('AVI-02 bandeja de B', jsonb_array_length(public.notifications_inbox(pg_temp.s('h1')) -> 'items'), 2);
reset role;

-- ---------------------------------------------------------------------
-- AVI-03 No se duplica; idempotencia; avisar no escribe en el libro
-- ---------------------------------------------------------------------
select set_config('t.ledger0', pg_temp.ledger(), true);
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_text('AVI-03 reintento', public.refresh_notifications(pg_temp.s('req1'), pg_temp.s('h1')) ->> 'status', 'replayed');
select pg_temp.expect('AVI-03 segunda corrida: nada nuevo',
  (public.refresh_notifications(gen_random_uuid(), pg_temp.s('h1')) -> 'result' ->> 'created')::int, 0);
reset role;
select private.run_daily_notifications();
select private.run_daily_notifications();
do $$
begin
  perform pg_temp.expect('AVI-03 sigue habiendo 7 + 2', pg_temp.live('hma') + pg_temp.live('hmb'), 9);
  -- 7B: el cierre semanal (apagado arriba) tiene su propia prueba en fase7b.
  perform pg_temp.expect('AVI-03 un aviso por persona, cosa y fecha', (select count(*) from public.notifications where household_id = pg_temp.s('h1') and kind <> 'weekly'), 9);
  perform pg_temp.expect_text('AVI-10 avisar no cambia el libro ni las ocurrencias', pg_temp.ledger(), current_setting('t.ledger0'));
  raise notice 'OK AVI-03 sin duplicados, AVI-10 no escribe';
end $$;

-- ---------------------------------------------------------------------
-- AVI-04 Ajustes: anticipación y apagar un tipo
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('AVI-04 anticipación inválida', 'invalid_input',
  format('select public.update_reminder_setting(gen_random_uuid(), %L, ''scheduled'', true, 2, true)', pg_temp.s('h1')));
select pg_temp.expect_fail('AVI-04 tipo inválido', 'invalid_input',
  format('select public.update_reminder_setting(gen_random_uuid(), %L, ''otro'', true, 1, true)', pg_temp.s('h1')));
select public.update_reminder_setting(gen_random_uuid(), pg_temp.s('h1'), 'scheduled', true, 3, true);
select pg_temp.expect('AVI-04 ajuste guardado', (select (e ->> 'days_before')::int from jsonb_array_elements(public.reminder_settings(pg_temp.s('h1'))) e
  where e ->> 'kind' = 'scheduled'), 3);
select pg_temp.expect('AVI-04 por omisión: propios el mismo día', (select (e ->> 'days_before')::int from jsonb_array_elements(public.reminder_settings(pg_temp.s('h1'))) e
  where e ->> 'kind' = 'custom'), 0);
reset role;
select pg_temp.expect('AVI-04 con 3 días llega el sueldo del 17', pg_temp.live('hma', 'scheduled_item'), 3);
select pg_temp.expect_text('AVI-04 sueldo', (pg_temp.notif('hma', pg_temp.s('sueldo'), '2026-12-17')).title, 'Ingreso esperado: Sueldo A');

select pg_temp.as_user('b');
set local role authenticated;
select public.update_reminder_setting(gen_random_uuid(), pg_temp.s('h1'), 'custom', false, 0, true);
select pg_temp.expect('AVI-04 los ajustes son de cada quien (cierre semanal y propios)', (select count(*) from public.reminder_settings), 2);
reset role;

-- ---------------------------------------------------------------------
-- AVI-05 Acuerdos: propuesta, pago pendiente y confirmación
-- ---------------------------------------------------------------------
select pg_temp.as_user('b');
set local role authenticated;
select public.respond_agreement(gen_random_uuid(), pg_temp.s('g1'), 1, true);
select public.refresh_notifications(gen_random_uuid(), pg_temp.s('h1'));
reset role;
do $$
declare n public.notifications;
begin
  perform pg_temp.expect('AVI-05 propuesta atendida: sale de la bandeja de B', pg_temp.live('hmb', 'agreement_proposal'), 0);
  n := pg_temp.notif('hma', pg_temp.s('g1'), '2026-12-15');
  perform pg_temp.expect_text('AVI-05 A debe pagar', n.source_type || '|' || n.title || '|' || n.amount,
    'agreement_installment|Pago a Prueba B · Préstamo del celular|1000.00');
end $$;

select pg_temp.as_user('a');
set local role authenticated;
select set_config('t.p1', public.pay_agreement(gen_random_uuid(), pg_temp.s('g1'), '2026-12-14', pg_temp.s('da'), pg_temp.s('db'), 400)
  -> 'result' ->> 'transaction_id', true);
select public.refresh_notifications(gen_random_uuid(), pg_temp.s('h1'));
reset role;
do $$
declare n public.notifications;
begin
  n := pg_temp.notif('hmb', pg_temp.s('p1'), '2026-12-14');
  perform pg_temp.expect_text('AVI-05 B confirma si recibió', n.title || '|' || n.amount || '|' || n.link,
    'Confirma si recibiste un pago: Préstamo del celular|400.00|/acuerdos/' || pg_temp.s('g1'));
  perform pg_temp.expect('AVI-05 lo que falta del pago de A', (pg_temp.notif('hma', pg_temp.s('g1'), '2026-12-15')).amount, 600);
  perform pg_temp.expect('AVI-05 A no confirma su propio pago', pg_temp.live('hma', 'agreement_payment'), 0);
  raise notice 'OK AVI-05 acuerdos';
end $$;

-- ---------------------------------------------------------------------
-- AVI-06 Celular: un mensaje por dispositivo, sin importes ni nombres
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_fail('AVI-06 dispositivo inválido', 'invalid_input',
  format('select public.save_push_subscription(gen_random_uuid(), %L, ''http://inseguro'', %L, %L)', pg_temp.s('h1'), repeat('k', 87), repeat('a', 22)));
select public.save_push_subscription(gen_random_uuid(), pg_temp.s('h1'), 'https://push.example.test/dispositivo-a', repeat('k', 87), repeat('a', 22), 'Prueba');
select public.save_push_subscription(gen_random_uuid(), pg_temp.s('h1'), 'https://push.example.test/dispositivo-a', repeat('k', 87), repeat('a', 22), 'Prueba');
select pg_temp.expect('AVI-06 este dispositivo quedó suscrito',
  (public.push_devices(pg_temp.s('h1'), 'https://push.example.test/dispositivo-a') ->> 'count')::int, 1);
select pg_temp.expect_text('AVI-06 y lo reconoce',
  public.push_devices(pg_temp.s('h1'), 'https://push.example.test/dispositivo-a') ->> 'this_device', 'true');
select pg_temp.expect_fail('AVI-06 la app no prepara envíos', '42501', 'select public.push_outbox()');
select pg_temp.expect_fail('AVI-06 la app no lee las claves', '42501', 'select count(*) from public.push_subscriptions');
reset role;

do $$
declare
  v jsonb := public.push_outbox();
  m jsonb;
begin
  perform pg_temp.expect('AVI-06 un mensaje (solo A tiene dispositivo)', jsonb_array_length(v), 1);
  m := v -> 0;
  perform pg_temp.expect_text('AVI-06 texto', m ->> 'title' || ' · ' || (m ->> 'body'),
    'FINANCIA · Tienes 9 avisos nuevos. 3 vencen hoy o ya vencieron.');
  perform pg_temp.expect_text('AVI-06 abre la bandeja', m ->> 'url', '/avisos');
  if m::text ~ '\$|Renta|Gimnasio|Viaje|Predial|Prueba B|5000|1000' then
    raise exception 'FALLA AVI-06: el mensaje lleva importes o nombres: %', m;
  end if;
  perform pg_temp.expect('AVI-06 no se envía dos veces', jsonb_array_length(public.push_outbox()), 0);
  perform pg_temp.expect('AVI-06 B no tiene dispositivo: los suyos siguen sin enviar',
    (select count(*) from public.notifications n where n.member_id = pg_temp.s('hmb') and n.pushed_at is not null), 0);
  perform pg_temp.expect('AVI-06 las claves no van a la auditoría', (select count(*) from public.audit_logs l
    where l.table_name = 'push_subscriptions' and (l.new_values ? 'p256dh' or l.new_values ? 'auth_key'
      or l.old_values ? 'p256dh' or l.old_values ? 'auth_key')), 0);
  perform public.push_report(jsonb_build_array(jsonb_build_object('endpoint', 'https://push.example.test/dispositivo-a', 'ok', false, 'gone', true)));
  perform pg_temp.expect('AVI-06 dispositivo que ya no existe se borra', (select count(*) from public.push_subscriptions), 0);
  perform pg_temp.expect_text('AVI-06 texto de uno solo', private.push_text(1, 0, 1), 'Tienes 1 aviso nuevo. 1 vence mañana.');
  raise notice 'OK AVI-06 celular';
end $$;

-- ---------------------------------------------------------------------
-- AVI-07 Leer y descartar
-- ---------------------------------------------------------------------
select set_config('t.n_gym', (pg_temp.notif('hma', pg_temp.s('gym'), '2026-12-10')).id::text, true),
       set_config('t.n_viaje', (pg_temp.notif('hma', pg_temp.s('viaje'), '2026-12-15')).id::text, true);
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect('AVI-07 bandeja de A', (public.notifications_inbox(pg_temp.s('h1')) ->> 'unread')::int, 9);
select pg_temp.expect_text('AVI-07 vencidos primero', public.notifications_inbox(pg_temp.s('h1')) -> 'items' -> 0 ->> 'id', pg_temp.s('n_gym')::text);
select pg_temp.expect_text('AVI-07 marcado vencido', public.notifications_inbox(pg_temp.s('h1')) -> 'items' -> 0 ->> 'overdue', 'true');
select public.mark_notifications_read(gen_random_uuid(), pg_temp.s('h1'), array[pg_temp.s('n_gym')]);
select pg_temp.expect('AVI-07 leído', (public.notifications_inbox(pg_temp.s('h1')) ->> 'unread')::int, 8);
select public.dismiss_notification(gen_random_uuid(), pg_temp.s('n_viaje'));
select pg_temp.expect('AVI-07 descartado sale de la bandeja', jsonb_array_length(public.notifications_inbox(pg_temp.s('h1')) -> 'items'), 8);
select pg_temp.expect('AVI-07 y de los no leídos', (public.notifications_inbox(pg_temp.s('h1')) ->> 'unread')::int, 7);
select public.refresh_notifications(gen_random_uuid(), pg_temp.s('h1'));
select pg_temp.expect('AVI-07 descartado no vuelve', jsonb_array_length(public.notifications_inbox(pg_temp.s('h1')) -> 'items'), 8);
select public.mark_notifications_read(gen_random_uuid(), pg_temp.s('h1'));
select pg_temp.expect('AVI-07 todos leídos', (public.notifications_inbox(pg_temp.s('h1')) ->> 'unread')::int, 0);
reset role;

select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('AVI-07 B no descarta avisos de A', 'not_found',
  format('select public.dismiss_notification(gen_random_uuid(), %L)', pg_temp.s('n_gym')));
select pg_temp.expect_fail('AVI-07 B no marca avisos de A', 'not_found',
  format('select public.mark_notifications_read(gen_random_uuid(), %L, array[%L]::uuid[])', pg_temp.s('h1'), pg_temp.s('n_gym')));
reset role;

-- ---------------------------------------------------------------------
-- AVI-08 "Hoy toca": confirmar lo retira; avisar no registra nada
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select public.confirm_occurrence(gen_random_uuid(), pg_temp.s('renta'), '2026-12-15', 0, 5000, '2026-12-14', pg_temp.s('da'),
  null, pg_temp.cat('Súper y despensa'));
select pg_temp.expect('AVI-08 la confirmación la hizo la persona', (select count(*) from public.transactions t
  where t.household_id = pg_temp.s('h1') and t.type = 'expense' and t.amount = 5000), 1);
select pg_temp.expect('AVI-08 retirado al refrescar', (public.refresh_notifications(gen_random_uuid(), pg_temp.s('h1')) -> 'result' ->> 'resolved')::int, 1);
select pg_temp.expect('AVI-08 ya no está en la bandeja', (select count(*) from jsonb_array_elements(public.notifications_inbox(pg_temp.s('h1')) -> 'items') e
  where e ->> 'source_id' = pg_temp.s('renta')::text), 0);
reset role;

-- ---------------------------------------------------------------------
-- AVI-09 Tarjeta y recordatorios que se repiten (otras fechas)
-- ---------------------------------------------------------------------
select private.generate_notifications(pg_temp.s('h1'), '2026-12-24');
select pg_temp.expect_text('AVI-09 tarjeta un día antes', (select n.title || '|' || n.amount || '|' || n.due_date || '|' || n.link
  from public.notifications n where n.member_id = pg_temp.s('hma') and n.source_type = 'card_payment'),
  'Fecha límite de pago: Tarjeta A|1200.00|2026-12-25|/cuentas/' || pg_temp.s('ta'));
select private.generate_notifications(pg_temp.s('h1'), '2027-01-14');
select pg_temp.expect('AVI-09 se repiten para A', (select count(*) from public.notifications n
  where n.member_id = pg_temp.s('hma') and n.source_type = 'reminder' and n.due_date = '2027-01-14'), 2);
select pg_temp.expect('AVI-09 B apagó los propios', (select count(*) from public.notifications n
  where n.member_id = pg_temp.s('hmb') and n.source_type = 'reminder' and n.due_date = '2027-01-14'), 0);
select pg_temp.expect('AVI-09 renta de enero (3 días antes)', (select count(*) from public.notifications n
  where n.member_id = pg_temp.s('hma') and n.source_id = pg_temp.s('renta') and n.due_date = '2027-01-15'), 1);

-- ---------------------------------------------------------------------
-- AVI-10 Recordatorios propios: alta, cambios, archivo y permisos
-- ---------------------------------------------------------------------
select pg_temp.as_user('a');
set local role authenticated;
select pg_temp.expect_text('AVI-10 reintento del alta', public.create_financial_reminder(pg_temp.s('r_rev'), pg_temp.s('h1'), pg_temp.s('oa'),
  'Revisar estado de cuenta', null, '2026-11-14', 'monthly') ->> 'status', 'replayed');
select pg_temp.expect('AVI-10 sin duplicar', (select count(*) from public.financial_reminders f where f.title = 'Revisar estado de cuenta'), 1);
select pg_temp.expect_fail('AVI-10 fin antes del inicio', 'invalid_input',
  format('select public.create_financial_reminder(gen_random_uuid(), %L, %L, ''X'', null, ''2026-12-20'', ''weekly'', ''2026-12-01'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('AVI-10 una sola vez no lleva fin', 'invalid_input',
  format('select public.create_financial_reminder(gen_random_uuid(), %L, %L, ''X'', null, ''2026-12-20'', ''once'', ''2026-12-30'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('AVI-10 título vacío', 'invalid_input',
  format('select public.create_financial_reminder(gen_random_uuid(), %L, %L, ''  '', null, ''2026-12-20'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('AVI-10 a nombre de B', 'not_found',
  format('select public.create_financial_reminder(gen_random_uuid(), %L, %L, ''X'', null, ''2026-12-20'')', pg_temp.s('h1'), pg_temp.s('ob')));
select pg_temp.expect_text('AVI-10 próxima fecha', (select e ->> 'next_date' from jsonb_array_elements(public.financial_reminders(pg_temp.s('h1'))) e
  where e ->> 'id' = pg_temp.s('revisar')::text), '2026-12-14');
select pg_temp.expect_fail('AVI-10 versión vieja', 'conflict',
  format('select public.update_financial_reminder(gen_random_uuid(), %L, 9, ''Y'', null, ''2026-12-20'', ''once'')', pg_temp.s('revisar')));
select public.update_financial_reminder(gen_random_uuid(), pg_temp.s('revisar'), 1, 'Revisar estados de cuenta', 'Tarjeta y débito', '2026-11-14', 'monthly');
reset role;

select pg_temp.as_user('b');
set local role authenticated;
select pg_temp.expect_fail('AVI-10 B no archiva lo de A', 'not_found',
  format('select public.archive_financial_reminder(gen_random_uuid(), %L, 2)', pg_temp.s('revisar')));
select pg_temp.expect_text('AVI-10 B ve que no puede', (select e ->> 'can_manage' from jsonb_array_elements(public.financial_reminders(pg_temp.s('h1'))) e
  where e ->> 'id' = pg_temp.s('revisar')::text), 'false');
reset role;

select pg_temp.as_user('a');
set local role authenticated;
select public.archive_financial_reminder(gen_random_uuid(), pg_temp.s('revisar'), 2);
reset role;
select pg_temp.expect_text('AVI-10 archivar retira su aviso de hoy',
  ((pg_temp.notif('hma', pg_temp.s('revisar'), '2026-12-14')).resolved_at is not null)::text, 'true');
select pg_temp.expect('AVI-10 el común sigue', (select count(*) from public.notifications n where n.member_id = pg_temp.s('hma')
  and n.source_type = 'reminder' and n.due_date = '2026-12-14' and n.resolved_at is null), 1);

-- ---------------------------------------------------------------------
-- SEC: aislamiento entre espacios y sin escritura directa
-- ---------------------------------------------------------------------
select pg_temp.as_user('x');
set local role authenticated;
select pg_temp.expect_fail('SEC-150 refrescar otro espacio', 'not_found',
  format('select public.refresh_notifications(gen_random_uuid(), %L)', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-151 bandeja de otro espacio', 'not_found',
  format('select public.notifications_inbox(%L)', pg_temp.s('h1')));
select pg_temp.expect_fail('SEC-152 descartar de otro espacio', 'not_found',
  format('select public.dismiss_notification(gen_random_uuid(), %L)', pg_temp.s('n_gym')));
select pg_temp.expect_fail('SEC-153 recordatorio en otro espacio', 'not_found',
  format('select public.create_financial_reminder(gen_random_uuid(), %L, %L, ''X'', null, ''2026-12-20'')', pg_temp.s('h1'), pg_temp.s('oa')));
select pg_temp.expect_fail('SEC-154 cambiar recordatorio de otro espacio', 'not_found',
  format('select public.update_financial_reminder(gen_random_uuid(), %L, 3, ''X'', null, ''2026-12-20'', ''once'')', pg_temp.s('predial')));
select pg_temp.expect_fail('SEC-155 dispositivo en otro espacio', 'not_found',
  format('select public.save_push_subscription(gen_random_uuid(), %L, ''https://push.example.test/x'', %L, %L)', pg_temp.s('h1'), repeat('k', 87), repeat('a', 22)));
select pg_temp.expect_fail('SEC-156 escribir avisos directo', '42501',
  format('insert into public.notifications (household_id, member_id, kind, source_type, source_id, due_date, title, link) values (%L, %L, ''custom'', ''reminder'', %L, ''2026-12-14'', ''X'', ''/'')',
         pg_temp.s('h1'), pg_temp.s('hma'), pg_temp.s('predial')));
select pg_temp.expect_fail('SEC-157 marcar leído directo', '42501', 'update public.notifications set read_at = now()');
select pg_temp.expect('SEC-158 RLS: no ve avisos ni recordatorios ajenos',
  (select count(*) from public.notifications where household_id = pg_temp.s('h1')) + (select count(*) from public.financial_reminders)
  + (select count(*) from public.reminder_settings where household_id = pg_temp.s('h1')), 0);
select pg_temp.expect('SEC-159 su bandeja no trae nada del otro espacio (solo su cierre semanal, 7B)',
  (select count(*) from jsonb_array_elements(public.notifications_inbox(pg_temp.s('h2')) -> 'items') i where i ->> 'kind' <> 'weekly'), 0);
reset role;

-- ---------------------------------------------------------------------
-- Exportación, auditoría, salida del espacio e invariantes (como postgres)
-- ---------------------------------------------------------------------
do $$
declare
  va jsonb := (select x.data from private.build_personal_export(pg_temp.s('hma')) x);
begin
  perform pg_temp.expect('EXIT-34 recordatorios propios de A (no los comunes)', jsonb_array_length(va -> 'reminders' -> 'financial_reminders'), 1);
  perform pg_temp.expect('EXIT-34 ajustes de A (cierre semanal y programaciones)', jsonb_array_length(va -> 'reminders' -> 'settings'), 2);
  perform pg_temp.expect('EXIT-34 sigue lo anterior', (case when va ? 'pantry' then 1 else 0 end), 1);
  perform pg_temp.expect('CON auditado: recordatorios', (select count(*) from public.audit_logs l
    where l.table_name = 'financial_reminders' and l.household_id = pg_temp.s('h1')), 4);
  perform pg_temp.expect('CON auditado: avisos', (case when (select count(*) from public.audit_logs l
    where l.table_name = 'notifications' and l.household_id = pg_temp.s('h1')) > 0 then 1 else 0 end), 1);
  perform pg_temp.check_all('final');
  raise notice 'OK EXIT-34, auditoría e invariantes';
end $$;

-- Al salir del espacio, sus dispositivos dejan de recibir avisos.
select pg_temp.as_user('b');
set local role authenticated;
select public.save_push_subscription(gen_random_uuid(), pg_temp.s('h1'), 'https://push.example.test/dispositivo-b', repeat('k', 87), repeat('b', 22));
reset role;
update public.household_members set status = 'left', left_at = now() where id = pg_temp.s('hmb');
select pg_temp.expect('AVI-07 salir borra sus dispositivos', (select count(*) from public.push_subscriptions), 0);

select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
