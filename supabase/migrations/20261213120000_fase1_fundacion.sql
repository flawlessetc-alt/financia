-- =====================================================================
-- FINANCIA · Fase 1 · Fundación
-- Espacios financieros, membresías, invitaciones, titulares económicos,
-- idempotencia, auditoría, sincronización en tiempo real y tabla de prueba.
--
-- Referencias: docs/PROPUESTA_ARQUITECTURA_FINANCIA.md (C, D, I, J, L)
-- Reglas clave:
--   * RLS en todas las tablas. Lectura solo para miembros ACTIVOS (D1, D14).
--   * El rol `authenticated` NO escribe directamente en ninguna tabla
--     (salvo su propio perfil): toda escritura pasa por funciones RPC.
--   * Toda RPC: identidad desde auth.uid(), membresía verificada en cada
--     llamada, idempotencia con operation_requests, auditoría automática.
--   * Funciones SECURITY DEFINER con search_path vacío y nombres calificados.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- 0. Privilegios por defecto: nada nuevo queda expuesto sin concederlo.
-- ---------------------------------------------------------------------
alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on functions from anon, authenticated;

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

-- ---------------------------------------------------------------------
-- 1. Funciones auxiliares básicas
-- ---------------------------------------------------------------------

-- Lanza un error con un código estable que la app traduce a lenguaje claro.
create function private.fail(p_code text, p_detail text default null)
returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = 'P0001', message = p_code, detail = coalesce(p_detail, '');
end;
$$;

-- Devuelve el usuario autenticado o falla.
create function private.require_uid()
returns uuid
language plpgsql
stable
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    perform private.fail('not_authenticated');
  end if;
  return v_uid;
end;
$$;

create function private.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- ---------------------------------------------------------------------
-- 2. Tablas
-- ---------------------------------------------------------------------

create table public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  display_name text not null check (char_length(btrim(display_name)) between 1 and 60),
  avatar_path  text check (avatar_path is null or char_length(avatar_path) <= 300),
  locale       text not null default 'es-MX' check (char_length(locale) <= 10),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
comment on table public.profiles is 'Datos visibles de cada persona. 1 a 1 con auth.users.';

create table public.households (
  id            uuid primary key default gen_random_uuid(),
  name          text not null check (char_length(btrim(name)) between 1 and 80),
  timezone      text not null default 'America/Mexico_City',
  base_currency char(3) not null default 'MXN' check (base_currency ~ '^[A-Z]{3}$'),
  max_members   smallint not null default 2 check (max_members between 1 and 10),
  created_by    uuid not null references public.profiles (id),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  version       integer not null default 1
);
comment on table public.households is 'Espacio financiero compartido.';

create table public.household_members (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  user_id      uuid not null references public.profiles (id),
  role         text not null check (role in ('admin', 'member')),
  status       text not null check (status in ('active', 'left', 'removed')),
  joined_at    timestamptz not null default now(),
  left_at      timestamptz,
  left_reason  text check (left_reason is null or char_length(left_reason) <= 200),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, user_id),
  unique (household_id, id),
  check ((status = 'active') = (left_at is null))
);
create index household_members_user_status_idx on public.household_members (user_id, status);
comment on table public.household_members is 'Membresía de una persona en un espacio. Nunca se borra; cambia de estado.';

create table public.household_invitations (
  id            uuid primary key default gen_random_uuid(),
  household_id  uuid not null references public.households (id),
  invited_email text not null check (
    invited_email = lower(invited_email)
    and char_length(invited_email) <= 254
    and invited_email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
  ),
  token_hash    text not null unique,
  invited_by    uuid not null,
  status        text not null default 'pending' check (status in ('pending', 'accepted', 'revoked', 'expired')),
  expires_at    timestamptz not null,
  accepted_by   uuid references public.profiles (id),
  accepted_at   timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  version       integer not null default 1,
  foreign key (household_id, invited_by) references public.household_members (household_id, id)
);
create index household_invitations_household_idx on public.household_invitations (household_id, status);
comment on column public.household_invitations.token_hash is 'SHA-256 del token. El token en texto plano nunca se guarda.';

create table public.economic_owners (
  id            uuid primary key default gen_random_uuid(),
  household_id  uuid not null references public.households (id),
  kind          text not null check (kind in ('member', 'shared', 'fund')),
  member_id     uuid,
  fund_ref_type text check (fund_ref_type in ('tanda')),
  fund_ref_id   uuid,
  display_name  text not null check (char_length(btrim(display_name)) between 1 and 80),
  status        text not null default 'active' check (status in ('active', 'closed')),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  version       integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, member_id) references public.household_members (household_id, id),
  check (
       (kind = 'member' and member_id is not null and fund_ref_type is null and fund_ref_id is null)
    or (kind = 'shared' and member_id is null and fund_ref_type is null and fund_ref_id is null)
    or (kind = 'fund'   and member_id is null and fund_ref_type is not null and fund_ref_id is not null)
  )
);
create unique index economic_owners_member_uidx on public.economic_owners (member_id) where member_id is not null;
create unique index economic_owners_shared_uidx on public.economic_owners (household_id) where kind = 'shared';
comment on table public.economic_owners is 'Titulares económicos: cada persona, el fondo común y los fondos de terceros.';

create table public.operation_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id    uuid not null,
  operation     text not null,
  payload_hash  text not null,
  household_id  uuid references public.households (id),
  result        jsonb,
  created_at    timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
comment on table public.operation_requests is 'Registro de idempotencia: un reintento devuelve el resultado original.';

create table public.audit_logs (
  id              bigint generated always as identity primary key,
  household_id    uuid not null references public.households (id),
  table_name      text not null,
  record_id       uuid not null,
  action          text not null,
  actor_user_id   uuid,
  actor_member_id uuid,
  occurred_at     timestamptz not null default now(),
  old_values      jsonb,
  new_values      jsonb,
  request_id      uuid
);
create index audit_logs_household_time_idx on public.audit_logs (household_id, occurred_at desc);
create index audit_logs_record_idx on public.audit_logs (table_name, record_id);
comment on table public.audit_logs is 'Historial inalterable. Solo lo escriben triggers.';

create table public.sync_probes (
  id                uuid primary key default gen_random_uuid(),
  household_id      uuid not null references public.households (id),
  message           text not null check (char_length(btrim(message)) between 1 and 200),
  created_by_member uuid not null,
  updated_by_member uuid not null,
  request_id        uuid not null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  version           integer not null default 1,
  unique (household_id, request_id),
  foreign key (household_id, created_by_member) references public.household_members (household_id, id),
  foreign key (household_id, updated_by_member) references public.household_members (household_id, id)
);
create index sync_probes_household_idx on public.sync_probes (household_id, created_at desc);
comment on table public.sync_probes is 'Solo para la prueba obligatoria de dos usuarios (Fase 1). Sin datos financieros.';

-- ---------------------------------------------------------------------
-- 3. Auxiliares de autorización (usados por RLS)
-- ---------------------------------------------------------------------

create function private.is_active_member(p_household_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.household_members m
    where m.household_id = p_household_id
      and m.user_id = (select auth.uid())
      and m.status = 'active'
  );
$$;

create function private.is_active_admin(p_household_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.household_members m
    where m.household_id = p_household_id
      and m.user_id = (select auth.uid())
      and m.status = 'active'
      and m.role = 'admin'
  );
$$;

-- Verdadero si el usuario actual (activo en un espacio) comparte o compartió
-- ese espacio con p_user_id. Sirve para mostrar nombres en el historial.
create function private.shares_household_with(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.household_members me
    join public.household_members other on other.household_id = me.household_id
    where me.user_id = (select auth.uid())
      and me.status = 'active'
      and other.user_id = p_user_id
  );
$$;

-- 'household:<uuid>' → uuid; cualquier otro formato → null.
create function private.topic_household_id(p_topic text)
returns uuid
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_topic ~ '^household:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return substr(p_topic, 11)::uuid;
  end if;
  return null;
end;
$$;

-- Devuelve la membresía activa del usuario en el espacio o falla con not_found
-- (mismo error para "no existe" y "no tienes acceso": no se filtra información).
create function private.require_active_member(p_household_id uuid)
returns public.household_members
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_member public.household_members;
begin
  select * into v_member
  from public.household_members m
  where m.household_id = p_household_id and m.user_id = v_uid and m.status = 'active';
  if not found then
    perform private.fail('not_found');
  end if;
  return v_member;
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Idempotencia (propuesta I.4)
-- ---------------------------------------------------------------------

-- Registra la solicitud. Devuelve NULL si es nueva (continuar) o el resultado
-- guardado si es un reintento. Misma clave con otro contenido → error.
-- Corre dentro de la misma transacción que la operación: si la operación
-- falla, el registro se revierte y el reintento se ejecuta desde cero.
create function private.idem_begin(
  p_request_id uuid,
  p_operation text,
  p_payload jsonb,
  p_household_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_hash text;
  v_row public.operation_requests;
begin
  if p_request_id is null then
    perform private.fail('invalid_input', 'request_id');
  end if;

  v_hash := encode(extensions.digest(convert_to(coalesce(p_payload, '{}'::jsonb)::text, 'UTF8'), 'sha256'), 'hex');

  -- Identificador de solicitud disponible para la auditoría de esta transacción.
  perform set_config('financia.request_id', p_request_id::text, true);

  insert into public.operation_requests (actor_user_id, request_id, operation, payload_hash, household_id)
  values (v_uid, p_request_id, p_operation, v_hash, p_household_id)
  on conflict do nothing;

  if found then
    return null;
  end if;

  select * into v_row
  from public.operation_requests r
  where r.actor_user_id = v_uid and r.request_id = p_request_id;

  if v_row.operation <> p_operation or v_row.payload_hash <> v_hash then
    perform private.fail('IDEMPOTENCY_KEY_REUSED');
  end if;

  return jsonb_build_object('status', 'replayed', 'result', v_row.result);
end;
$$;

create function private.idem_finish(p_request_id uuid, p_result jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.operation_requests
  set result = p_result
  where actor_user_id = auth.uid() and request_id = p_request_id;
  return jsonb_build_object('status', 'created', 'result', p_result);
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Triggers: auditoría, tiempo real, límite de integrantes, perfiles
-- ---------------------------------------------------------------------

create function private.audit_row()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old jsonb;
  v_new jsonb;
  v_household uuid;
  v_record uuid;
  v_member uuid;
begin
  if tg_op in ('UPDATE', 'DELETE') then
    v_old := to_jsonb(old) - 'token_hash';
  end if;
  if tg_op in ('INSERT', 'UPDATE') then
    v_new := to_jsonb(new) - 'token_hash';
  end if;

  v_record := coalesce(v_new ->> 'id', v_old ->> 'id')::uuid;
  if tg_table_name = 'households' then
    v_household := v_record;
  else
    v_household := coalesce(v_new ->> 'household_id', v_old ->> 'household_id')::uuid;
  end if;

  select m.id into v_member
  from public.household_members m
  where m.household_id = v_household and m.user_id = auth.uid();

  insert into public.audit_logs (
    household_id, table_name, record_id, action,
    actor_user_id, actor_member_id, old_values, new_values, request_id
  ) values (
    v_household, tg_table_name, v_record, lower(tg_op),
    auth.uid(), v_member, v_old, v_new,
    nullif(current_setting('financia.request_id', true), '')::uuid
  );
  return null;
end;
$$;

-- Aviso pequeño (sin importes ni textos) al canal privado del espacio.
-- La app, al recibirlo, vuelve a consultar los datos con RLS.
create function private.broadcast_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row jsonb;
  v_household uuid;
begin
  if tg_op = 'DELETE' then
    v_row := to_jsonb(old);
  else
    v_row := to_jsonb(new);
  end if;

  if tg_table_name = 'households' then
    v_household := (v_row ->> 'id')::uuid;
  else
    v_household := (v_row ->> 'household_id')::uuid;
  end if;

  perform realtime.send(
    jsonb_build_object(
      'table', tg_table_name,
      'id', v_row ->> 'id',
      'op', lower(tg_op),
      'version', v_row -> 'version'
    ),
    'db_change',
    'household:' || v_household::text,
    true
  );
  return null;
end;
$$;

create function private.enforce_member_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_max smallint;
  v_count integer;
begin
  if new.status <> 'active' then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.status = 'active' then
    return new;
  end if;

  -- Bloquea el espacio para que dos aceptaciones simultáneas no superen el límite.
  select h.max_members into v_max from public.households h where h.id = new.household_id for update;

  select count(*) into v_count
  from public.household_members m
  where m.household_id = new.household_id and m.status = 'active' and m.id <> new.id;

  if v_count >= v_max then
    perform private.fail('household_full');
  end if;
  return new;
end;
$$;

create function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(
      nullif(btrim(left(new.raw_user_meta_data ->> 'display_name', 60)), ''),
      left(split_part(coalesce(new.email, 'persona'), '@', 1), 60)
    )
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

-- updated_at
create trigger set_updated_at before update on public.profiles              for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.households            for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.household_members     for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.household_invitations for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.economic_owners       for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.sync_probes           for each row execute function private.set_updated_at();

-- límite de integrantes
create trigger enforce_member_limit
  before insert or update of status on public.household_members
  for each row execute function private.enforce_member_limit();

-- auditoría
create trigger audit after insert or update or delete on public.households            for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.household_members     for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.household_invitations for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.economic_owners       for each row execute function private.audit_row();
create trigger audit after insert or update or delete on public.sync_probes           for each row execute function private.audit_row();

-- tiempo real
create trigger broadcast after insert or update or delete on public.households            for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.household_members     for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.household_invitations for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.economic_owners       for each row execute function private.broadcast_change();
create trigger broadcast after insert or update or delete on public.sync_probes           for each row execute function private.broadcast_change();

-- ---------------------------------------------------------------------
-- 6. Funciones RPC (API pública)
-- ---------------------------------------------------------------------

-- Crea un espacio; quien lo crea queda como admin. Crea los titulares
-- "persona" y "Fondo común".
create function public.create_household(p_request_id uuid, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_replay jsonb;
  v_household uuid;
  v_member uuid;
  v_display text;
begin
  v_replay := private.idem_begin(p_request_id, 'create_household', jsonb_build_object('name', v_name), null);
  if v_replay is not null then
    return v_replay;
  end if;

  if char_length(v_name) not between 1 and 80 then
    perform private.fail('invalid_input', 'name');
  end if;
  if exists (select 1 from public.household_members m where m.user_id = v_uid and m.status = 'active') then
    perform private.fail('already_member');
  end if;

  insert into public.households (name, created_by) values (v_name, v_uid) returning id into v_household;

  insert into public.household_members (household_id, user_id, role, status)
  values (v_household, v_uid, 'admin', 'active')
  returning id into v_member;

  select p.display_name into v_display from public.profiles p where p.id = v_uid;

  insert into public.economic_owners (household_id, kind, member_id, display_name)
  values (v_household, 'member', v_member, v_display);
  insert into public.economic_owners (household_id, kind, display_name)
  values (v_household, 'shared', 'Fondo común');

  update public.operation_requests set household_id = v_household
  where actor_user_id = v_uid and request_id = p_request_id;

  return private.idem_finish(p_request_id, jsonb_build_object('household_id', v_household, 'member_id', v_member));
end;
$$;

-- Invita por correo. El token lo genera el navegador (32+ caracteres
-- aleatorios); aquí solo se guarda su SHA-256. Revoca la invitación
-- pendiente anterior.
create function public.create_invitation(p_request_id uuid, p_household_id uuid, p_email text, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_token_hash text := encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
  v_replay jsonb;
  v_invitation uuid;
  v_expires timestamptz := now() + interval '7 days';
  v_active integer;
  v_max smallint;
begin
  v_me := private.require_active_member(p_household_id);
  if v_me.role <> 'admin' then
    perform private.fail('forbidden');
  end if;

  v_replay := private.idem_begin(
    p_request_id, 'create_invitation',
    jsonb_build_object('household_id', p_household_id, 'email', v_email, 'token_hash', v_token_hash),
    p_household_id
  );
  if v_replay is not null then
    return v_replay;
  end if;

  if char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    perform private.fail('invalid_input', 'email');
  end if;
  if p_token is null or char_length(p_token) not between 32 and 128 or p_token !~ '^[A-Za-z0-9_-]+$' then
    perform private.fail('invalid_input', 'token');
  end if;

  if exists (
    select 1 from public.household_members m
    join auth.users u on u.id = m.user_id
    where m.household_id = p_household_id and m.status = 'active' and lower(u.email) = v_email
  ) then
    perform private.fail('already_member');
  end if;

  select h.max_members into v_max from public.households h where h.id = p_household_id;
  select count(*) into v_active from public.household_members m where m.household_id = p_household_id and m.status = 'active';
  if v_active >= v_max then
    perform private.fail('household_full');
  end if;

  update public.household_invitations
  set status = 'revoked', version = version + 1
  where household_id = p_household_id and status = 'pending';

  insert into public.household_invitations (household_id, invited_email, token_hash, invited_by, expires_at)
  values (p_household_id, v_email, v_token_hash, v_me.id, v_expires)
  returning id into v_invitation;

  return private.idem_finish(p_request_id, jsonb_build_object('invitation_id', v_invitation, 'expires_at', v_expires));
end;
$$;

create function public.revoke_invitation(p_request_id uuid, p_invitation_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inv public.household_invitations;
  v_me public.household_members;
  v_replay jsonb;
begin
  perform private.require_uid();
  select * into v_inv from public.household_invitations i where i.id = p_invitation_id;
  if not found then
    perform private.fail('not_found');
  end if;
  v_me := private.require_active_member(v_inv.household_id);
  if v_me.role <> 'admin' then
    perform private.fail('forbidden');
  end if;

  v_replay := private.idem_begin(p_request_id, 'revoke_invitation', jsonb_build_object('invitation_id', p_invitation_id), v_inv.household_id);
  if v_replay is not null then
    return v_replay;
  end if;

  if v_inv.status <> 'pending' then
    perform private.fail('invalid_invitation');
  end if;

  update public.household_invitations set status = 'revoked', version = version + 1 where id = p_invitation_id;
  return private.idem_finish(p_request_id, jsonb_build_object('invitation_id', p_invitation_id));
end;
$$;

-- Acepta una invitación: token válido, vigente, no usado, correo verificado
-- igual al invitado, persona sin otro espacio activo, espacio con cupo.
create function public.accept_invitation(p_request_id uuid, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_token_hash text := encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
  v_replay jsonb;
  v_email text;
  v_confirmed timestamptz;
  v_inv public.household_invitations;
  v_existing public.household_members;
  v_member uuid;
  v_display text;
begin
  v_replay := private.idem_begin(p_request_id, 'accept_invitation', jsonb_build_object('token_hash', v_token_hash), null);
  if v_replay is not null then
    return v_replay;
  end if;

  select lower(u.email), u.email_confirmed_at into v_email, v_confirmed from auth.users u where u.id = v_uid;
  if v_confirmed is null then
    perform private.fail('email_not_verified');
  end if;

  select * into v_inv from public.household_invitations i where i.token_hash = v_token_hash for update;
  if not found or v_inv.status <> 'pending' or v_inv.expires_at <= now() then
    perform private.fail('invalid_invitation');
  end if;
  if v_inv.invited_email <> v_email then
    perform private.fail('invitation_email_mismatch');
  end if;
  if exists (select 1 from public.household_members m where m.user_id = v_uid and m.status = 'active') then
    perform private.fail('already_member');
  end if;

  select * into v_existing from public.household_members m
  where m.household_id = v_inv.household_id and m.user_id = v_uid;

  if found then
    -- Reingreso: vuelve como integrante nuevo con acceso al historial.
    update public.household_members
    set status = 'active', role = 'member', left_at = null, left_reason = null,
        joined_at = now(), version = version + 1
    where id = v_existing.id;
    v_member := v_existing.id;
  else
    insert into public.household_members (household_id, user_id, role, status)
    values (v_inv.household_id, v_uid, 'member', 'active')
    returning id into v_member;
  end if;

  select p.display_name into v_display from public.profiles p where p.id = v_uid;
  if exists (select 1 from public.economic_owners o where o.member_id = v_member) then
    update public.economic_owners set status = 'active', version = version + 1 where member_id = v_member;
  else
    insert into public.economic_owners (household_id, kind, member_id, display_name)
    values (v_inv.household_id, 'member', v_member, v_display);
  end if;

  update public.household_invitations
  set status = 'accepted', accepted_by = v_uid, accepted_at = now(), version = version + 1
  where id = v_inv.id;

  update public.operation_requests set household_id = v_inv.household_id
  where actor_user_id = v_uid and request_id = p_request_id;

  return private.idem_finish(p_request_id, jsonb_build_object('household_id', v_inv.household_id, 'member_id', v_member));
end;
$$;

-- Salida voluntaria (D14). Pierde el acceso de inmediato. Si era el único
-- admin y queda otra persona activa, esa persona pasa a ser admin.
create function public.leave_household(p_request_id uuid, p_household_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_uid uuid := private.require_uid();
  v_prev public.operation_requests;
begin
  -- Un reintento de una salida ya aplicada debe devolver su resultado aunque
  -- la persona ya no sea miembro activo.
  select * into v_prev from public.operation_requests r
  where r.actor_user_id = v_uid and r.request_id = p_request_id and r.operation = 'leave_household';
  if found then
    return private.idem_begin(p_request_id, 'leave_household', jsonb_build_object('household_id', p_household_id), p_household_id);
  end if;

  v_me := private.require_active_member(p_household_id);

  v_replay := private.idem_begin(p_request_id, 'leave_household', jsonb_build_object('household_id', p_household_id), p_household_id);
  if v_replay is not null then
    return v_replay;
  end if;

  update public.household_members
  set status = 'left', left_at = now(), left_reason = 'voluntary', version = version + 1
  where id = v_me.id;

  if v_me.role = 'admin' and not exists (
    select 1 from public.household_members m
    where m.household_id = p_household_id and m.status = 'active' and m.role = 'admin'
  ) then
    update public.household_members
    set role = 'admin', version = version + 1
    where id = (
      select m.id from public.household_members m
      where m.household_id = p_household_id and m.status = 'active'
      order by m.joined_at
      limit 1
    );
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('household_id', p_household_id, 'member_id', v_me.id));
end;
$$;

-- Quitar a otra persona (D14b): solo admin, nunca a sí mismo.
create function public.remove_member(p_request_id uuid, p_household_id uuid, p_member_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_target public.household_members;
  v_replay jsonb;
begin
  v_me := private.require_active_member(p_household_id);
  if v_me.role <> 'admin' then
    perform private.fail('forbidden');
  end if;

  v_replay := private.idem_begin(p_request_id, 'remove_member', jsonb_build_object('household_id', p_household_id, 'member_id', p_member_id), p_household_id);
  if v_replay is not null then
    return v_replay;
  end if;

  if p_member_id = v_me.id then
    perform private.fail('invalid_input', 'self');
  end if;

  select * into v_target from public.household_members m
  where m.id = p_member_id and m.household_id = p_household_id and m.status = 'active'
  for update;
  if not found then
    perform private.fail('not_found');
  end if;

  update public.household_members
  set status = 'removed', left_at = now(), left_reason = 'removed_by_admin', version = version + 1
  where id = p_member_id;

  return private.idem_finish(p_request_id, jsonb_build_object('household_id', p_household_id, 'member_id', p_member_id));
end;
$$;

-- Prueba de sincronización: crear un mensaje.
create function public.create_sync_probe(p_request_id uuid, p_household_id uuid, p_message text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_message text := btrim(coalesce(p_message, ''));
  v_replay jsonb;
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_sync_probe', jsonb_build_object('household_id', p_household_id, 'message', v_message), p_household_id);
  if v_replay is not null then
    return v_replay;
  end if;

  if char_length(v_message) not between 1 and 200 then
    perform private.fail('invalid_input', 'message');
  end if;

  insert into public.sync_probes (household_id, message, created_by_member, updated_by_member, request_id)
  values (p_household_id, v_message, v_me.id, v_me.id, p_request_id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

-- Prueba de concurrencia optimista: editar solo si la versión coincide.
create function public.update_sync_probe(p_request_id uuid, p_probe_id uuid, p_expected_version integer, p_message text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_probe public.sync_probes;
  v_message text := btrim(coalesce(p_message, ''));
  v_replay jsonb;
begin
  perform private.require_uid();
  select s.household_id into v_household from public.sync_probes s where s.id = p_probe_id;
  if not found then
    perform private.fail('not_found');
  end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(
    p_request_id, 'update_sync_probe',
    jsonb_build_object('id', p_probe_id, 'expected_version', p_expected_version, 'message', v_message),
    v_household
  );
  if v_replay is not null then
    return v_replay;
  end if;

  if char_length(v_message) not between 1 and 200 then
    perform private.fail('invalid_input', 'message');
  end if;

  select * into v_probe from public.sync_probes s where s.id = p_probe_id for update;
  if v_probe.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_probe.version, 'current_message', v_probe.message)::text);
  end if;

  update public.sync_probes
  set message = v_message, updated_by_member = v_me.id, version = version + 1
  where id = p_probe_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', p_probe_id, 'version', v_probe.version + 1));
end;
$$;

-- Consulta el resultado de una solicitud anterior del propio usuario
-- (para saber si una operación sin respuesta sí se aplicó).
create function public.get_operation_result(p_request_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select jsonb_build_object('status', 'replayed', 'result', r.result)
  from public.operation_requests r
  where r.actor_user_id = (select auth.uid()) and r.request_id = p_request_id;
$$;

-- ---------------------------------------------------------------------
-- 7. Row Level Security
-- ---------------------------------------------------------------------

alter table public.profiles              enable row level security;
alter table public.households            enable row level security;
alter table public.household_members     enable row level security;
alter table public.household_invitations enable row level security;
alter table public.economic_owners       enable row level security;
alter table public.operation_requests    enable row level security;
alter table public.audit_logs            enable row level security;
alter table public.sync_probes           enable row level security;

create policy profiles_select on public.profiles
  for select to authenticated
  using (id = (select auth.uid()) or private.shares_household_with(id));

create policy profiles_update_own on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

create policy households_select on public.households
  for select to authenticated
  using (private.is_active_member(id));

create policy household_members_select on public.household_members
  for select to authenticated
  using (private.is_active_member(household_id));

create policy household_invitations_select_admin on public.household_invitations
  for select to authenticated
  using (private.is_active_admin(household_id));

create policy economic_owners_select on public.economic_owners
  for select to authenticated
  using (private.is_active_member(household_id));

create policy operation_requests_select_own on public.operation_requests
  for select to authenticated
  using (actor_user_id = (select auth.uid()));

create policy audit_logs_select on public.audit_logs
  for select to authenticated
  using (private.is_active_member(household_id));

create policy sync_probes_select on public.sync_probes
  for select to authenticated
  using (private.is_active_member(household_id));

-- Realtime: solo miembros activos reciben avisos del canal household:<id>.
create policy household_members_receive_broadcasts on realtime.messages
  for select to authenticated
  using (
    realtime.messages.extension = 'broadcast'
    and private.is_active_member(private.topic_household_id((select realtime.topic())))
  );

-- ---------------------------------------------------------------------
-- 8. Permisos explícitos (lo que no se concede aquí, no se puede)
-- ---------------------------------------------------------------------

revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

grant select on public.profiles, public.households, public.household_members,
  public.economic_owners, public.operation_requests, public.audit_logs, public.sync_probes
  to authenticated;
grant update (display_name, avatar_path, locale) on public.profiles to authenticated;

-- Invitaciones: el resumen del token nunca se expone a la API.
grant select (id, household_id, invited_email, invited_by, status, expires_at,
  accepted_by, accepted_at, created_at, updated_at, version)
  on public.household_invitations to authenticated;

revoke execute on all functions in schema public from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;

grant execute on function
  public.create_household(uuid, text),
  public.create_invitation(uuid, uuid, text, text),
  public.revoke_invitation(uuid, uuid),
  public.accept_invitation(uuid, text),
  public.leave_household(uuid, uuid),
  public.remove_member(uuid, uuid, uuid),
  public.create_sync_probe(uuid, uuid, text),
  public.update_sync_probe(uuid, uuid, integer, text),
  public.get_operation_result(uuid)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text)
  to authenticated;
