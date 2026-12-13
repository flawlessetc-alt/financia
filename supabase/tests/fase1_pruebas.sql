-- =====================================================================
-- FINANCIA · Pruebas de la Fase 1 (seguridad, aislamiento, idempotencia,
-- membresías, salida, concurrencia)
--
-- CÓMO EJECUTAR: Supabase → SQL Editor → pegar este archivo completo → Run.
-- Todo ocurre dentro de una transacción que termina en ROLLBACK:
-- NO deja usuarios, espacios ni datos en el proyecto.
--
-- Resultado esperado: la última fila dice "TODAS LAS PRUEBAS PASARON".
-- Si algo falla, el editor muestra un error que empieza con "FALLA <ID>".
--
-- Usuarios ficticios: A y B (espacio H1), C (espacio H2), D (sin espacio,
-- otro correo), E (correo NO verificado).
-- =====================================================================

begin;

select set_config('t.a', gen_random_uuid()::text, true),
       set_config('t.b', gen_random_uuid()::text, true),
       set_config('t.c', gen_random_uuid()::text, true),
       set_config('t.d', gen_random_uuid()::text, true),
       set_config('t.e', gen_random_uuid()::text, true);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('00000000-0000-0000-0000-000000000000', current_setting('t.a')::uuid, 'authenticated', 'authenticated', 'prueba.a@financia.test', now(), '{}', '{"display_name":"Prueba A"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', current_setting('t.b')::uuid, 'authenticated', 'authenticated', 'prueba.b@financia.test', now(), '{}', '{"display_name":"Prueba B"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', current_setting('t.c')::uuid, 'authenticated', 'authenticated', 'prueba.c@financia.test', now(), '{}', '{"display_name":"Prueba C"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', current_setting('t.d')::uuid, 'authenticated', 'authenticated', 'prueba.d@financia.test', now(), '{}', '{"display_name":"Prueba D"}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', current_setting('t.e')::uuid, 'authenticated', 'authenticated', 'prueba.e@financia.test', null,  '{}', '{"display_name":"Prueba E"}', now(), now());

-- ---------------------------------------------------------------------
-- Catálogo (como postgres)
-- ---------------------------------------------------------------------
do $$
declare v_bad text;
begin
  -- SEC-01: toda tabla de public tiene RLS
  select string_agg(c.relname, ', ') into v_bad
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;
  if v_bad is not null then raise exception 'FALLA SEC-01: tablas sin RLS: %', v_bad; end if;

  -- SEC-02: toda función SECURITY DEFINER tiene search_path fijo
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%');
  if v_bad is not null then raise exception 'FALLA SEC-02: sin search_path: %', v_bad; end if;

  -- SEC-03: ninguna función ejecutable por anon
  select string_agg(p.proname, ', ') into v_bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'FALLA SEC-03: ejecutables por anon: %', v_bad; end if;

  -- SEC-03b: authenticated no puede ejecutar auxiliares internos
  if has_function_privilege('authenticated', 'private.idem_begin(uuid,text,jsonb,uuid)', 'execute')
     or has_function_privilege('authenticated', 'private.require_active_member(uuid)', 'execute') then
    raise exception 'FALLA SEC-03b: auxiliares internos expuestos';
  end if;

  -- Perfiles creados por trigger
  if (select count(*) from public.profiles where id in (current_setting('t.a')::uuid, current_setting('t.e')::uuid)) <> 2 then
    raise exception 'FALLA PERFIL: el trigger no creó los perfiles';
  end if;
  raise notice 'OK SEC-01..03, perfiles';
end $$;

-- ---------------------------------------------------------------------
-- A crea H1
-- ---------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.req_h1', gen_random_uuid()::text, true);
select set_config('t.h1', (public.create_household(current_setting('t.req_h1')::uuid, 'Casa de prueba') -> 'result' ->> 'household_id'), true);

do $$
declare v jsonb;
begin
  -- Titulares iniciales: persona A + fondo común
  if (select count(*) from public.economic_owners where household_id = current_setting('t.h1')::uuid) <> 2 then
    raise exception 'FALLA H1: se esperaban 2 titulares';
  end if;

  -- IDEM-01: reintento devuelve el mismo resultado sin crear otro espacio
  v := public.create_household(current_setting('t.req_h1')::uuid, 'Casa de prueba');
  if v ->> 'status' <> 'replayed' or v -> 'result' ->> 'household_id' <> current_setting('t.h1') then
    raise exception 'FALLA IDEM-01: %', v;
  end if;
  if (select count(*) from public.households) <> 1 then
    raise exception 'FALLA IDEM-01: se creó un segundo espacio';
  end if;
  raise notice 'OK IDEM-01';
end $$;

do $$ begin
  -- IDEM-04: misma clave con otro contenido
  perform public.create_household(current_setting('t.req_h1')::uuid, 'Otro nombre');
  raise exception 'FALLA IDEM-04: no hubo error';
exception when others then
  if sqlerrm <> 'IDEMPOTENCY_KEY_REUSED' then raise exception 'FALLA IDEM-04: %', sqlerrm; end if;
  raise notice 'OK IDEM-04';
end $$;

do $$ begin
  -- Un espacio activo por persona
  perform public.create_household(gen_random_uuid(), 'Segundo');
  raise exception 'FALLA UNO-POR-PERSONA: no hubo error';
exception when others then
  if sqlerrm <> 'already_member' then raise exception 'FALLA UNO-POR-PERSONA: %', sqlerrm; end if;
  raise notice 'OK un espacio por persona';
end $$;

do $$ begin
  -- SEC-12: A no puede cambiar su rol ni escribir directo en tablas
  update public.household_members set role = 'member' where user_id = current_setting('t.a')::uuid;
  raise exception 'FALLA SEC-12: UPDATE directo permitido';
exception when others then
  if sqlstate <> '42501' then raise exception 'FALLA SEC-12: %', sqlerrm; end if;
  raise notice 'OK SEC-12';
end $$;

-- ---------------------------------------------------------------------
-- Invitaciones
-- ---------------------------------------------------------------------
-- Invitación para E (correo no verificado)
select set_config('t.tok_e', 'tokenE_' || replace(gen_random_uuid()::text, '-', '') || 'xxxxxxxx', true);
select public.create_invitation(gen_random_uuid(), current_setting('t.h1')::uuid, 'prueba.e@financia.test', current_setting('t.tok_e'));

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.e'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$ begin
  -- SEC-15: correo no verificado
  perform public.accept_invitation(gen_random_uuid(), current_setting('t.tok_e'));
  raise exception 'FALLA SEC-15: no hubo error';
exception when others then
  if sqlerrm <> 'email_not_verified' then raise exception 'FALLA SEC-15: %', sqlerrm; end if;
  raise notice 'OK SEC-15';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

-- Nueva invitación para B (revoca la de E)
select set_config('t.tok_b1', 'tokenB1_' || replace(gen_random_uuid()::text, '-', '') || 'xxxxxxxx', true);
select set_config('t.req_inv_b1', gen_random_uuid()::text, true);
select public.create_invitation(current_setting('t.req_inv_b1')::uuid, current_setting('t.h1')::uuid, 'prueba.b@financia.test', current_setting('t.tok_b1'));

do $$
declare v jsonb;
begin
  -- Reintento de invitación: mismo resultado, una sola invitación pendiente
  v := public.create_invitation(current_setting('t.req_inv_b1')::uuid, current_setting('t.h1')::uuid, 'prueba.b@financia.test', current_setting('t.tok_b1'));
  if v ->> 'status' <> 'replayed' then raise exception 'FALLA IDEM-INV: %', v; end if;
  if (select count(*) from public.household_invitations where household_id = current_setting('t.h1')::uuid and status = 'pending') <> 1 then
    raise exception 'FALLA INV: debe haber exactamente 1 invitación pendiente';
  end if;
  raise notice 'OK invitación idempotente';
end $$;

do $$ begin
  -- El resumen del token no es legible desde la API
  perform token_hash from public.household_invitations limit 1;
  raise exception 'FALLA TOKEN: token_hash legible';
exception when others then
  if sqlstate <> '42501' then raise exception 'FALLA TOKEN: %', sqlerrm; end if;
  raise notice 'OK token_hash protegido';
end $$;

-- D intenta aceptar la invitación de B
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.d'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$ begin
  -- SEC-13: correo distinto
  perform public.accept_invitation(gen_random_uuid(), current_setting('t.tok_b1'));
  raise exception 'FALLA SEC-13: no hubo error';
exception when others then
  if sqlerrm <> 'invitation_email_mismatch' then raise exception 'FALLA SEC-13: %', sqlerrm; end if;
  raise notice 'OK SEC-13';
end $$;

do $$ begin
  -- SEC-14 (revocado): el token de E fue revocado al invitar a B
  perform public.accept_invitation(gen_random_uuid(), current_setting('t.tok_e'));
  raise exception 'FALLA SEC-14a: no hubo error';
exception when others then
  if sqlerrm <> 'invalid_invitation' then raise exception 'FALLA SEC-14a: %', sqlerrm; end if;
  raise notice 'OK SEC-14 (revocado)';
end $$;

-- B acepta
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.req_acc_b', gen_random_uuid()::text, true);
select public.accept_invitation(current_setting('t.req_acc_b')::uuid, current_setting('t.tok_b1'));

do $$
declare v jsonb;
begin
  -- IDEM-06: aceptar dos veces con la misma solicitud
  v := public.accept_invitation(current_setting('t.req_acc_b')::uuid, current_setting('t.tok_b1'));
  if v ->> 'status' <> 'replayed' then raise exception 'FALLA IDEM-06: %', v; end if;

  if (select count(*) from public.household_members where household_id = current_setting('t.h1')::uuid and status = 'active') <> 2 then
    raise exception 'FALLA ACEPTAR: se esperaban 2 integrantes activos';
  end if;
  if (select count(*) from public.economic_owners where household_id = current_setting('t.h1')::uuid) <> 3 then
    raise exception 'FALLA ACEPTAR: se esperaban 3 titulares (A, B, común)';
  end if;
  -- B ve el nombre de A
  if (select count(*) from public.profiles where id = current_setting('t.a')::uuid) <> 1 then
    raise exception 'FALLA PERFILES: B no ve el perfil de A';
  end if;
  raise notice 'OK aceptación, IDEM-06';
end $$;

do $$ begin
  -- SEC-14 (reutilizado): mismo token, nueva solicitud
  perform public.accept_invitation(gen_random_uuid(), current_setting('t.tok_b1'));
  raise exception 'FALLA SEC-14b: no hubo error';
exception when others then
  if sqlerrm not in ('invalid_invitation', 'already_member') then raise exception 'FALLA SEC-14b: %', sqlerrm; end if;
  raise notice 'OK SEC-14 (reutilizado)';
end $$;

do $$ begin
  -- Las invitaciones solo las ve el admin
  if (select count(*) from public.household_invitations) <> 0 then
    raise exception 'FALLA INV-ADMIN: B (no admin) ve invitaciones';
  end if;
  -- B (no admin) no puede invitar
  perform public.create_invitation(gen_random_uuid(), current_setting('t.h1')::uuid, 'x@financia.test', repeat('a', 40));
  raise exception 'FALLA PERMISO-INVITAR: no hubo error';
exception when others then
  if sqlerrm like 'FALLA INV-ADMIN%' then raise; end if;
  if sqlerrm <> 'forbidden' then raise exception 'FALLA PERMISO-INVITAR: %', sqlerrm; end if;
  raise notice 'OK solo admin invita';
end $$;

-- ---------------------------------------------------------------------
-- SEC-16: cupo lleno (A intenta invitar a D)
-- ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$ begin
  perform public.create_invitation(gen_random_uuid(), current_setting('t.h1')::uuid, 'prueba.d@financia.test', repeat('b', 40));
  raise exception 'FALLA SEC-16: no hubo error';
exception when others then
  if sqlerrm <> 'household_full' then raise exception 'FALLA SEC-16: %', sqlerrm; end if;
  raise notice 'OK SEC-16';
end $$;

-- ---------------------------------------------------------------------
-- Prueba de sincronización y concurrencia
-- ---------------------------------------------------------------------
select set_config('t.probe', (public.create_sync_probe(gen_random_uuid(), current_setting('t.h1')::uuid, 'Hola desde A') -> 'result' ->> 'id'), true);

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.req_upd_b', gen_random_uuid()::text, true);

do $$
declare v jsonb;
begin
  -- B ve el mensaje de A
  if (select count(*) from public.sync_probes where id = current_setting('t.probe')::uuid) <> 1 then
    raise exception 'FALLA SYNC: B no ve el registro de A';
  end if;
  -- B edita la versión 1 → versión 2
  v := public.update_sync_probe(current_setting('t.req_upd_b')::uuid, current_setting('t.probe')::uuid, 1, 'Editado por B');
  if (v -> 'result' ->> 'version')::int <> 2 then raise exception 'FALLA CONC: %', v; end if;
  -- IDEM-05: reintento de la edición de B → resultado original, sin falso conflicto
  v := public.update_sync_probe(current_setting('t.req_upd_b')::uuid, current_setting('t.probe')::uuid, 1, 'Editado por B');
  if v ->> 'status' <> 'replayed' then raise exception 'FALLA IDEM-05: %', v; end if;
  raise notice 'OK SYNC, IDEM-05';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$ begin
  -- CONC-01: A intenta editar con la versión 1 (ya es 2)
  perform public.update_sync_probe(gen_random_uuid(), current_setting('t.probe')::uuid, 1, 'Editado por A');
  raise exception 'FALLA CONC-01: no hubo conflicto';
exception when others then
  if sqlerrm <> 'conflict' then raise exception 'FALLA CONC-01: %', sqlerrm; end if;
  raise notice 'OK CONC-01';
end $$;

do $$ begin
  -- El cambio de B sigue intacto y quedó auditado con su request_id
  if (select message from public.sync_probes where id = current_setting('t.probe')::uuid) <> 'Editado por B' then
    raise exception 'FALLA CONC-01: se perdió el cambio de B';
  end if;
  if not exists (select 1 from public.audit_logs where record_id = current_setting('t.probe')::uuid and action = 'update' and request_id = current_setting('t.req_upd_b')::uuid) then
    raise exception 'FALLA AUDIT: la edición no quedó auditada con su solicitud';
  end if;
  -- SEC-23: A no ve solicitudes de B
  if (select count(*) from public.operation_requests where actor_user_id <> current_setting('t.a')::uuid) <> 0 then
    raise exception 'FALLA SEC-23';
  end if;
  raise notice 'OK auditoría, SEC-23';
end $$;

do $$ begin
  -- SEC-20: nadie modifica la auditoría
  delete from public.audit_logs;
  raise exception 'FALLA SEC-20: DELETE permitido';
exception when others then
  if sqlstate <> '42501' then raise exception 'FALLA SEC-20: %', sqlerrm; end if;
  raise notice 'OK SEC-20';
end $$;

-- ---------------------------------------------------------------------
-- Aislamiento: C (espacio H2) contra H1
-- ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.c'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.h2', (public.create_household(gen_random_uuid(), 'Casa de C') -> 'result' ->> 'household_id'), true);

do $$
declare h1 uuid := current_setting('t.h1')::uuid;
begin
  -- SEC-05: C no ve nada de H1
  if (select count(*) from public.households where id = h1) <> 0
     or (select count(*) from public.household_members where household_id = h1) <> 0
     or (select count(*) from public.household_invitations where household_id = h1) <> 0
     or (select count(*) from public.economic_owners where household_id = h1) <> 0
     or (select count(*) from public.audit_logs where household_id = h1) <> 0
     or (select count(*) from public.sync_probes where household_id = h1) <> 0
     or (select count(*) from public.profiles where id in (current_setting('t.a')::uuid, current_setting('t.b')::uuid)) <> 0 then
    raise exception 'FALLA SEC-05: C ve datos de H1';
  end if;
  -- Realtime: C no está autorizado al canal de H1
  if private.is_active_member(private.topic_household_id('household:' || h1::text)) then
    raise exception 'FALLA SEC-09: C autorizado al canal de H1';
  end if;
  raise notice 'OK SEC-05, SEC-09';
end $$;

do $$ begin
  -- SEC-06: escritura directa en H1
  insert into public.sync_probes (household_id, message, created_by_member, updated_by_member, request_id)
  values (current_setting('t.h1')::uuid, 'intruso', gen_random_uuid(), gen_random_uuid(), gen_random_uuid());
  raise exception 'FALLA SEC-06: INSERT directo permitido';
exception when others then
  if sqlstate <> '42501' then raise exception 'FALLA SEC-06: %', sqlerrm; end if;
  raise notice 'OK SEC-06';
end $$;

do $$ begin
  -- SEC-07: RPC sobre H1
  perform public.create_sync_probe(gen_random_uuid(), current_setting('t.h1')::uuid, 'intruso');
  raise exception 'FALLA SEC-07a: no hubo error';
exception when others then
  if sqlerrm <> 'not_found' then raise exception 'FALLA SEC-07a: %', sqlerrm; end if;
  raise notice 'OK SEC-07 (crear)';
end $$;

do $$ begin
  perform public.update_sync_probe(gen_random_uuid(), current_setting('t.probe')::uuid, 2, 'intruso');
  raise exception 'FALLA SEC-07b: no hubo error';
exception when others then
  if sqlerrm <> 'not_found' then raise exception 'FALLA SEC-07b: %', sqlerrm; end if;
  raise notice 'OK SEC-07 (editar)';
end $$;

do $$ begin
  perform public.remove_member(gen_random_uuid(), current_setting('t.h1')::uuid, (select gen_random_uuid()));
  raise exception 'FALLA SEC-07c: no hubo error';
exception when others then
  if sqlerrm <> 'not_found' then raise exception 'FALLA SEC-07c: %', sqlerrm; end if;
  raise notice 'OK SEC-07 (quitar)';
end $$;

-- ---------------------------------------------------------------------
-- SEC-11: anon no tiene acceso
-- ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;

do $$ begin
  perform 1 from public.households;
  raise exception 'FALLA SEC-11a: anon lee tablas';
exception when others then
  if sqlstate <> '42501' then raise exception 'FALLA SEC-11a: %', sqlerrm; end if;
  raise notice 'OK SEC-11 (tablas)';
end $$;

do $$ begin
  perform public.create_household(gen_random_uuid(), 'anon');
  raise exception 'FALLA SEC-11b: anon ejecuta RPC';
exception when others then
  if sqlstate <> '42501' then raise exception 'FALLA SEC-11b: %', sqlerrm; end if;
  raise notice 'OK SEC-11 (RPC)';
end $$;

-- ---------------------------------------------------------------------
-- Salida de un integrante (D14)
-- ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::text, true);
set local role authenticated;

select set_config('t.req_leave', gen_random_uuid()::text, true);
select public.leave_household(current_setting('t.req_leave')::uuid, current_setting('t.h1')::uuid);

do $$
declare v jsonb;
begin
  -- EXIT-01 / SEC-21: B pierde el acceso de inmediato
  if (select count(*) from public.households where id = current_setting('t.h1')::uuid) <> 0
     or (select count(*) from public.sync_probes where household_id = current_setting('t.h1')::uuid) <> 0
     or (select count(*) from public.audit_logs where household_id = current_setting('t.h1')::uuid) <> 0 then
    raise exception 'FALLA EXIT-01: B conserva acceso';
  end if;
  -- EXIT-06: reintento de la salida
  v := public.leave_household(current_setting('t.req_leave')::uuid, current_setting('t.h1')::uuid);
  if v ->> 'status' <> 'replayed' then raise exception 'FALLA EXIT-06: %', v; end if;
  raise notice 'OK EXIT-01, EXIT-06';
end $$;

reset role;
select set_config('request.jwt.claims', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::text, true);
set local role authenticated;

do $$ begin
  -- EXIT-03: A conserva el historial y ve el nombre de B
  if (select status from public.household_members where user_id = current_setting('t.b')::uuid) <> 'left' then
    raise exception 'FALLA EXIT-03: estado de B';
  end if;
  if (select count(*) from public.sync_probes where id = current_setting('t.probe')::uuid) <> 1 then
    raise exception 'FALLA EXIT-03: A perdió historial';
  end if;
  if (select count(*) from public.profiles where id = current_setting('t.b')::uuid) <> 1 then
    raise exception 'FALLA EXIT-03: A no ve el nombre de B';
  end if;
  raise notice 'OK EXIT-03';
end $$;

reset role;
select 'TODAS LAS PRUEBAS PASARON' as resultado;

rollback;
