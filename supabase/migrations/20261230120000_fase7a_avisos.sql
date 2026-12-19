-- =====================================================================
-- FINANCIA · Fase 7A — Avisos y recordatorios
--
-- La base genera los avisos a partir de lo que ya existe (programaciones,
-- tarjetas, deudas, acuerdos, tandas y metas) y de los recordatorios
-- propios. Un aviso por persona, por cosa y por fecha (restricción única):
-- correr la generación dos veces el mismo día no duplica nada.
--
-- Cada persona recibe solo los avisos de lo suyo y de lo que es de las dos
-- (ahorro común, acuerdos). Avisar no registra dinero (D57): el aviso de
-- una programación lleva a su confirmación, que la persona decide.
--
-- Notificaciones del celular (D55): la base arma el texto (sin importes ni
-- nombres) y una Edge Function solo lo entrega. La tarea programada diaria
-- (pg_cron) va en una migración aparte, que se aplica con su autorización.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------

-- Recordatorios propios (texto libre, fecha y repetición opcional).
create table public.financial_reminders (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  owner_id     uuid not null,
  title        text not null check (char_length(btrim(title)) between 1 and 120),
  notes        text check (notes is null or char_length(notes) <= 300),
  starts_on    date not null,
  recurrence   text not null default 'once' check (recurrence in ('once', 'weekly', 'semimonthly', 'monthly')),
  ends_on      date,
  created_by   uuid not null,
  archived_at  timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  check (ends_on is null or ends_on >= starts_on),
  check (recurrence <> 'once' or ends_on is null)
);
create index financial_reminders_owner_idx on public.financial_reminders (owner_id) where archived_at is null;
comment on table public.financial_reminders is 'Recordatorios propios (7A). Avisan; no mueven dinero.';

-- Ajustes por persona y tipo de aviso. Sin fila = valores por omisión.
create table public.reminder_settings (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  member_id    uuid not null,
  kind         text not null check (kind in ('scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom')),
  enabled      boolean not null default true,
  days_before  integer not null default 1 check (days_before in (0, 1, 3)),
  push         boolean not null default true,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id),
  unique (member_id, kind),
  foreign key (household_id, member_id) references public.household_members (household_id, id)
);
comment on table public.reminder_settings is 'Qué avisos recibe cada persona, con cuánta anticipación y si llegan al celular (7A).';

-- Bandeja de avisos. Un aviso por persona, por cosa y por fecha.
create table public.notifications (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  member_id    uuid not null,
  kind         text not null check (kind in ('scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom')),
  source_type  text not null check (source_type in (
    'scheduled_item', 'card_payment', 'agreement_installment', 'agreement_proposal', 'agreement_payment',
    'tanda_contribution', 'tanda_collect', 'tanda_turn', 'tanda_share_contribution', 'tanda_share_turn',
    'goal_date', 'goal_wait', 'reminder')),
  source_id    uuid not null,
  due_date     date not null,
  title        text not null check (char_length(btrim(title)) between 1 and 160),
  amount       numeric(14, 2) check (amount is null or amount >= 0),
  currency     char(3) not null default 'MXN' check (currency = 'MXN'),
  link         text not null check (link like '/%' and char_length(link) <= 200),
  read_at      timestamptz,
  dismissed_at timestamptz,
  resolved_at  timestamptz,
  pushed_at    timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id),
  unique (member_id, source_type, source_id, due_date),
  foreign key (household_id, member_id) references public.household_members (household_id, id)
);
create index notifications_inbox_idx on public.notifications (member_id, due_date)
  where dismissed_at is null and resolved_at is null;
comment on table public.notifications is 'Avisos por persona (7A). Los genera la base; la persona solo los lee o descarta.';
comment on column public.notifications.resolved_at is 'Lo avisado ya se atendió (por ejemplo, el pago se confirmó): sale de la bandeja.';

-- Dispositivos suscritos a notificaciones (web push). Solo los lee el
-- servidor: la app no tiene permiso de lectura sobre las claves.
create table public.push_subscriptions (
  id              uuid primary key default gen_random_uuid(),
  household_id    uuid not null references public.households (id),
  member_id       uuid not null,
  endpoint        text not null unique check (endpoint like 'https://%' and char_length(endpoint) <= 1000),
  p256dh          text not null check (char_length(p256dh) between 20 and 200),
  auth_key        text not null check (char_length(auth_key) between 8 and 100),
  user_agent      text check (user_agent is null or char_length(user_agent) <= 200),
  failed_count    integer not null default 0 check (failed_count >= 0),
  last_success_at timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  version         integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, member_id) references public.household_members (household_id, id)
);
create index push_subscriptions_member_idx on public.push_subscriptions (member_id);
comment on table public.push_subscriptions is 'Dispositivos que reciben avisos (D55). Las claves no se auditan ni se exponen a la app.';

-- La auditoría la lee cualquiera de las dos personas: no guarda las claves
-- de los dispositivos (igual que no guarda el token de las invitaciones).
create or replace function private.audit_row()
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
    v_old := to_jsonb(old) - 'token_hash' - 'p256dh' - 'auth_key';
  end if;
  if tg_op in ('INSERT', 'UPDATE') then
    v_new := to_jsonb(new) - 'token_hash' - 'p256dh' - 'auth_key';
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

-- ¿Este integrante es la persona que consulta? (para RLS)
create function private.is_my_member(p_member_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.household_members m
                 where m.id = p_member_id and m.user_id = auth.uid() and m.status = 'active');
$$;

create trigger audit after insert or update or delete on public.financial_reminders for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.financial_reminders for each row execute function private.broadcast_change();
create trigger set_updated_at before update on public.financial_reminders for each row execute function private.set_updated_at();
alter table public.financial_reminders enable row level security;
create policy financial_reminders_select on public.financial_reminders for select to authenticated using (private.is_active_member(household_id));
revoke all on public.financial_reminders from public, anon, authenticated;
grant select on public.financial_reminders to authenticated;

create trigger audit after insert or update or delete on public.reminder_settings for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.reminder_settings for each row execute function private.broadcast_change();
create trigger set_updated_at before update on public.reminder_settings for each row execute function private.set_updated_at();
alter table public.reminder_settings enable row level security;
create policy reminder_settings_select on public.reminder_settings for select to authenticated using (private.is_my_member(member_id));
revoke all on public.reminder_settings from public, anon, authenticated;
grant select on public.reminder_settings to authenticated;

create trigger audit after insert or update or delete on public.notifications for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.notifications for each row execute function private.broadcast_change();
create trigger set_updated_at before update on public.notifications for each row execute function private.set_updated_at();
alter table public.notifications enable row level security;
create policy notifications_select on public.notifications for select to authenticated using (private.is_my_member(member_id));
revoke all on public.notifications from public, anon, authenticated;
grant select on public.notifications to authenticated;

create trigger audit after insert or update or delete on public.push_subscriptions for each row execute function private.audit_row();
create trigger set_updated_at before update on public.push_subscriptions for each row execute function private.set_updated_at();
alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2. Auxiliares
-- ---------------------------------------------------------------------

-- Ajuste vigente de una persona para un tipo (o el valor por omisión:
-- encendido, 1 día antes —el mismo día en recordatorios propios— y al celular).
create function private.reminder_setting(p_member_id uuid, p_kind text)
returns table (enabled boolean, days_before integer, push boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(s.enabled, true),
         coalesce(s.days_before, case when p_kind = 'custom' then 0 else 1 end),
         coalesce(s.push, true)
  from (select 1) one
  left join public.reminder_settings s on s.member_id = p_member_id and s.kind = p_kind;
$$;

-- Quién recibe los avisos de un titular: la persona, o las dos si es el
-- ahorro común. Los fondos (tandas) no tienen persona.
create function private.owner_recipients(p_owner_id uuid)
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select m.id
  from public.economic_owners o
  join public.household_members m on m.household_id = o.household_id and m.status = 'active'
  where o.id = p_owner_id
    and (o.kind = 'shared' or (o.kind = 'member' and m.id = o.member_id));
$$;

-- Próximas fechas de un recordatorio propio hasta p_until.
create function private.reminder_dates(r public.financial_reminders, p_until date)
returns setof date
language sql
stable
set search_path = ''
as $$
  select d from private.item_due_dates(r.recurrence, r.starts_on, r.ends_on, p_until) d;
$$;

-- Todo lo que amerita aviso alrededor de p_date (30 días atrás, 3 adelante),
-- ya con su destinatario. lead: usa la anticipación de los ajustes.
-- grace: cuántos días después de la fecha aún se genera si faltaba.
create function private.notification_candidates(p_household_id uuid, p_date date)
returns table (
  member_id   uuid,
  kind        text,
  source_type text,
  source_id   uuid,
  due_date    date,
  title       text,
  amount      numeric,
  link        text,
  lead        boolean,
  grace       integer
)
language sql
stable
security definer
set search_path = ''
as $$
  with owners as (
    select array_agg(o.id) as ids from public.economic_owners o where o.household_id = p_household_id
  ),
  c as (
    -- Programaciones (ingresos, gastos, aportaciones y pagos de deuda).
    select i.owner_id, case when i.purpose = 'debt_payment' then 'debt' else 'scheduled' end as kind,
           'scheduled_item' as source_type, r.item_id as source_id, r.due_date,
           left(case i.purpose when 'income' then 'Ingreso esperado: ' when 'expense' then 'Pago: '
                               when 'contribution' then 'Aportación: ' else 'Pago de deuda: ' end || i.title, 160) as title,
           nullif(r.pending_amount, 0) as amount,
           case when i.purpose = 'debt_payment' and i.to_account_id is not null then '/deudas/' || i.to_account_id
                else '/planeacion/' || r.item_id || '?confirmar=' || r.due_date end as link,
           true as lead, 7 as grace
    from private.occurrence_rows(p_household_id, p_date + 3) r
    join public.scheduled_items i on i.id = r.item_id
    where r.status in ('pending', 'partial')
    union all
    -- Fecha límite de pago de las tarjetas.
    select k.owner_id, 'card', 'card_payment', k.account_id, k.due_date,
           left('Fecha límite de pago: ' || k.title, 160), k.pending,
           '/cuentas/' || k.account_id, true, 7
    from owners, private.view_card_commitments(p_household_id, owners.ids, p_date + 3, p_date) k
    union all
    -- Pagos de acuerdos (los avisa a quien debe).
    select x.debtor_owner_id, 'agreement', 'agreement_installment', x.agreement_id, x.due_date,
           left('Pago a ' || oc.display_name || ' · ' || x.concept, 160), x.pending_amount,
           '/acuerdos/' || x.agreement_id, true, 7
    from private.agreement_installments(p_household_id, p_date + 3) x
    join public.economic_owners oc on oc.id = x.creditor_owner_id
    where x.status in ('pending', 'partial')
    union all
    -- Aportaciones, cobros y turnos de tandas propias.
    select y.owner_id, 'tanda', y.purpose, y.tanda_id, y.due_date, left(y.title, 160), y.pending_amount,
           '/tandas/' || y.tanda_id, true, 7
    from private.tanda_occurrences(p_household_id, p_date + 3) y
    where y.status in ('pending', 'partial')
    union all
    -- Aportaciones y turnos de tandas ajenas.
    select z.owner_id, 'tanda', z.purpose, z.share_id, z.due_date, left(z.title, 160), z.pending_amount,
           '/tandas/ajenas/' || z.share_id, true, 7
    from private.tanda_share_occurrences(p_household_id, p_date + 3) z
    where z.status in ('pending', 'partial')
    union all
    -- Metas activas con fecha.
    select g.owner_id, 'goal', 'goal_date', g.id, g.target_date,
           left(case when g.kind = 'purchase' then 'Fecha de tu compra: ' else 'Fecha de tu meta: ' end || g.name, 160),
           null::numeric, '/metas/' || g.id, true, 7
    from public.savings_goals g
    where g.household_id = p_household_id and g.status = 'active' and g.target_date is not null
    union all
    -- Compras que pidieron esperar: ya terminó la espera.
    select g.owner_id, 'goal', 'goal_wait', g.id, (g.think_until at time zone 'America/Mexico_City')::date,
           left('Ya pasó el tiempo para pensarlo: ' || g.name, 160), null::numeric, '/metas/' || g.id, false, 30
    from public.savings_goals g
    where g.household_id = p_household_id and g.status = 'active' and g.think_until is not null
      and g.think_until <= now()
    union all
    -- Recordatorios propios.
    select f.owner_id, 'custom', 'reminder', f.id, d.d, f.title, null::numeric, '/avisos/recordatorios', true, 7
    from public.financial_reminders f
    cross join lateral private.reminder_dates(f, p_date + 3) d(d)
    where f.household_id = p_household_id and f.archived_at is null
  )
  select rcp.id, c.kind, c.source_type, c.source_id, c.due_date, c.title, c.amount::numeric(14, 2), c.link, c.lead, c.grace
  from c
  cross join lateral private.owner_recipients(c.owner_id) rcp(id)
  where c.due_date between p_date - 30 and p_date + 3
  union all
  -- Propuestas de acuerdo: le toca responder a la otra persona.
  select m.id, 'agreement', 'agreement_proposal', t.id, (t.proposed_at at time zone 'America/Mexico_City')::date,
         left('Te toca responder una propuesta: ' || t.concept, 160), null::numeric, '/acuerdos/' || g.id, false, 30
  from public.financial_agreements g
  join public.agreement_terms t on t.id = g.pending_terms_id
  join public.economic_owners o on o.id in (g.debtor_owner_id, g.creditor_owner_id) and o.kind = 'member'
  join public.household_members m on m.id = o.member_id and m.status = 'active'
  where g.household_id = p_household_id and m.id <> t.proposed_by
    and (t.proposed_at at time zone 'America/Mexico_City')::date between p_date - 30 and p_date
  union all
  -- Pagos de acuerdos por confirmar: le toca a quien cobra.
  select m.id, 'agreement', 'agreement_payment', x.id, x.operation_date,
         left('Confirma si recibiste un pago: ' || g.concept_now, 160), x.amount, '/acuerdos/' || g.id, false, 30
  from public.transactions x
  join lateral (select a.id, a.creditor_owner_id,
                       (select t.concept from public.agreement_terms t where t.id = coalesce(a.current_terms_id, a.pending_terms_id)) as concept_now
                from public.financial_agreements a where a.id = x.agreement_id) g on true
  join public.economic_owners o on o.id = g.creditor_owner_id and o.kind = 'member'
  join public.household_members m on m.id = o.member_id and m.status = 'active'
  where x.household_id = p_household_id and x.agreement_id is not null and x.status = 'posted'
    and private.payment_confirmation(x) = 'pending'
    and x.operation_date between p_date - 30 and p_date;
$$;

-- Genera los avisos del día de un espacio y retira los que ya se
-- atendieron. Se puede correr varias veces: no duplica (restricción única).
-- Si lo avisado cambió (por ejemplo, un pago parcial), actualiza el importe;
-- si volvió a quedar pendiente, el aviso regresa.
create function private.generate_notifications(p_household_id uuid, p_date date)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_created integer;
  v_resolved integer;
begin
  create temporary table if not exists pg_temp.notif_candidates on commit drop as
    select * from private.notification_candidates(p_household_id, p_date) limit 0;
  truncate pg_temp.notif_candidates;
  insert into pg_temp.notif_candidates select * from private.notification_candidates(p_household_id, p_date);

  with ins as (
    insert into public.notifications as n (household_id, member_id, kind, source_type, source_id, due_date, title, amount, link)
    select p_household_id, c.member_id, c.kind, c.source_type, c.source_id, c.due_date, c.title, c.amount, c.link
    from pg_temp.notif_candidates c
    cross join lateral private.reminder_setting(c.member_id, c.kind) s
    where s.enabled
      and p_date >= c.due_date - (case when c.lead then s.days_before else 0 end)
      and p_date <= c.due_date + c.grace
    on conflict (member_id, source_type, source_id, due_date) do update
      set resolved_at = null, title = excluded.title, amount = excluded.amount, version = n.version + 1
      where n.resolved_at is not null or (n.title, n.amount) is distinct from (excluded.title, excluded.amount)
    returning (xmax = 0) as inserted
  )
  select count(*) filter (where inserted) into v_created from ins;

  with upd as (
    update public.notifications n
    set resolved_at = now(), version = n.version + 1
    where n.household_id = p_household_id and n.resolved_at is null
      and n.due_date between p_date - 30 and p_date + 3
      and not exists (select 1 from pg_temp.notif_candidates c
                      where c.member_id = n.member_id and c.source_type = n.source_type
                        and c.source_id = n.source_id and c.due_date = n.due_date)
    returning 1
  )
  select count(*) into v_resolved from upd;

  return jsonb_build_object('created', v_created, 'resolved', v_resolved);
end;
$$;

-- Corrida diaria (tarea programada): todos los espacios con personas activas.
create function private.run_daily_notifications(p_date date default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_date date := coalesce(p_date, private.today_mx());
  h uuid;
  v_count integer := 0;
begin
  for h in select distinct m.household_id from public.household_members m where m.status = 'active' loop
    perform private.generate_notifications(h, v_date);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- Texto del celular: sin importes ni nombres (D55). Se ve en la pantalla
-- bloqueada; el detalle está dentro de la app.
create function private.push_text(p_total integer, p_due_now integer, p_due_tomorrow integer)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_total = 1 then 'Tienes 1 aviso nuevo' else 'Tienes ' || p_total || ' avisos nuevos' end
      || case
           when p_due_now = 1 then '. 1 vence hoy o ya venció.'
           when p_due_now > 1 then '. ' || p_due_now || ' vencen hoy o ya vencieron.'
           when p_due_tomorrow = 1 then '. 1 vence mañana.'
           when p_due_tomorrow > 1 then '. ' || p_due_tomorrow || ' vencen mañana.'
           else '.' end;
$$;

create function private.reminder_json(f public.financial_reminders, p_today date)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', f.id, 'version', f.version, 'owner_id', f.owner_id, 'title', f.title, 'notes', f.notes,
    'starts_on', f.starts_on, 'recurrence', f.recurrence, 'ends_on', f.ends_on,
    'archived', f.archived_at is not null,
    'next_date', (select min(d) from private.reminder_dates(f, p_today + 400) d where d >= p_today));
$$;

create function private.validate_reminder(p_title text, p_notes text, p_starts_on date, p_recurrence text, p_ends_on date)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_title is null or char_length(btrim(p_title)) not between 1 and 120 then perform private.fail('invalid_input', 'title'); end if;
  if p_notes is not null and char_length(p_notes) > 300 then perform private.fail('invalid_input', 'notes'); end if;
  if p_starts_on is null then perform private.fail('invalid_input', 'starts_on'); end if;
  if p_recurrence is null or p_recurrence not in ('once', 'weekly', 'semimonthly', 'monthly') then
    perform private.fail('invalid_input', 'recurrence');
  end if;
  if p_ends_on is not null and (p_recurrence = 'once' or p_ends_on < p_starts_on) then
    perform private.fail('invalid_input', 'ends_on');
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Bandeja de avisos
-- ---------------------------------------------------------------------

-- Genera lo que falte hoy (por si la tarea programada no corrió) y
-- devuelve el resultado. Se llama al abrir la app.
create function public.refresh_notifications(p_request_id uuid, p_household_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_replay jsonb;
begin
  perform private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'refresh_notifications',
    jsonb_build_object('household_id', p_household_id), p_household_id);
  if v_replay is not null then return v_replay; end if;
  return private.idem_finish(p_request_id, private.generate_notifications(p_household_id, private.today_mx()));
end;
$$;

-- Mis avisos vigentes (sin descartar ni atendidos), los vencidos primero.
create function public.notifications_inbox(p_household_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_today date := private.today_mx();
begin
  v_me := private.require_active_member(p_household_id);
  return jsonb_build_object(
    'today', v_today,
    'unread', (select count(*) from public.notifications n
               where n.member_id = v_me.id and n.dismissed_at is null and n.resolved_at is null and n.read_at is null),
    'items', coalesce((select jsonb_agg(jsonb_build_object(
        'id', n.id, 'version', n.version, 'kind', n.kind, 'source_type', n.source_type, 'source_id', n.source_id,
        'due_date', n.due_date, 'title', n.title, 'amount', n.amount, 'link', n.link,
        'read', n.read_at is not null, 'overdue', n.due_date < v_today, 'created_at', n.created_at)
        order by n.due_date, n.created_at)
      from public.notifications n
      where n.member_id = v_me.id and n.dismissed_at is null and n.resolved_at is null), '[]'::jsonb));
end;
$$;

-- Marca como leídos mis avisos (los indicados, o todos si p_ids es null).
create function public.mark_notifications_read(p_request_id uuid, p_household_id uuid, p_ids uuid[] default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_count integer;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'mark_notifications_read',
    jsonb_build_object('household_id', p_household_id, 'ids', p_ids), p_household_id);
  if v_replay is not null then return v_replay; end if;
  if p_ids is not null and exists (
       select 1 from unnest(p_ids) x(id)
       where not exists (select 1 from public.notifications n where n.id = x.id and n.member_id = v_me.id)) then
    perform private.fail('not_found');
  end if;
  with upd as (
    update public.notifications n set read_at = now(), version = n.version + 1
    where n.member_id = v_me.id and n.read_at is null and n.dismissed_at is null
      and (p_ids is null or n.id = any (p_ids))
    returning 1
  )
  select count(*) into v_count from upd;
  return private.idem_finish(p_request_id, jsonb_build_object('updated', v_count));
end;
$$;

-- Descarta un aviso mío (sale de la bandeja; no cambia lo avisado).
create function public.dismiss_notification(p_request_id uuid, p_notification_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  n public.notifications;
begin
  perform private.require_uid();
  select * into n from public.notifications x where x.id = p_notification_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(n.household_id);
  if n.member_id <> v_me.id then perform private.fail('not_found'); end if;
  v_replay := private.idem_begin(p_request_id, 'dismiss_notification',
    jsonb_build_object('notification_id', p_notification_id), n.household_id);
  if v_replay is not null then return v_replay; end if;
  update public.notifications set dismissed_at = coalesce(dismissed_at, now()), read_at = coalesce(read_at, now()),
         version = version + 1
  where id = n.id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', n.id));
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Ajustes
-- ---------------------------------------------------------------------
create function public.reminder_settings(p_household_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
begin
  v_me := private.require_active_member(p_household_id);
  return (select jsonb_agg(jsonb_build_object('kind', k.kind, 'enabled', s.enabled, 'days_before', s.days_before,
                                              'push', s.push) order by k.ord)
          from unnest(array['scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom']) with ordinality k(kind, ord)
          cross join lateral private.reminder_setting(v_me.id, k.kind) s);
end;
$$;

create function public.update_reminder_setting(
  p_request_id uuid, p_household_id uuid, p_kind text, p_enabled boolean, p_days_before integer, p_push boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'update_reminder_setting', jsonb_build_object(
    'household_id', p_household_id, 'kind', p_kind, 'enabled', p_enabled, 'days_before', p_days_before, 'push', p_push),
    p_household_id);
  if v_replay is not null then return v_replay; end if;
  if p_kind is null or p_kind not in ('scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom') then
    perform private.fail('invalid_input', 'kind');
  end if;
  if p_enabled is null or p_push is null then perform private.fail('invalid_input', 'enabled'); end if;
  if p_days_before is null or p_days_before not in (0, 1, 3) then perform private.fail('invalid_input', 'days_before'); end if;

  insert into public.reminder_settings as s (household_id, member_id, kind, enabled, days_before, push)
  values (p_household_id, v_me.id, p_kind, p_enabled, p_days_before, p_push)
  on conflict (member_id, kind) do update
    set enabled = excluded.enabled, days_before = excluded.days_before, push = excluded.push, version = s.version + 1
    where (s.enabled, s.days_before, s.push) is distinct from (excluded.enabled, excluded.days_before, excluded.push);

  perform private.generate_notifications(p_household_id, private.today_mx());
  return private.idem_finish(p_request_id, jsonb_build_object('kind', p_kind));
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Recordatorios propios
-- ---------------------------------------------------------------------
create function public.financial_reminders(p_household_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_today date := private.today_mx();
begin
  v_me := private.require_active_member(p_household_id);
  return coalesce((select jsonb_agg(private.reminder_json(f, v_today) ||
                                    jsonb_build_object('can_manage', private.can_act_for_owner(p_household_id, v_me.id, f.owner_id))
                                    order by f.archived_at nulls first, f.title)
                   from public.financial_reminders f
                   where f.household_id = p_household_id
                     and (f.archived_at is null or f.archived_at > now() - interval '30 days')), '[]'::jsonb);
end;
$$;

create function public.create_financial_reminder(
  p_request_id uuid, p_household_id uuid, p_owner_id uuid, p_title text, p_notes text,
  p_starts_on date, p_recurrence text default 'once', p_ends_on date default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_financial_reminder', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'title', p_title, 'notes', p_notes,
    'starts_on', p_starts_on, 'recurrence', p_recurrence, 'ends_on', p_ends_on), p_household_id);
  if v_replay is not null then return v_replay; end if;
  if not private.can_act_for_owner(p_household_id, v_me.id, p_owner_id) then perform private.fail('not_found'); end if;
  perform private.validate_reminder(p_title, p_notes, p_starts_on, p_recurrence, p_ends_on);

  insert into public.financial_reminders (household_id, owner_id, title, notes, starts_on, recurrence, ends_on, created_by)
  values (p_household_id, p_owner_id, btrim(p_title), nullif(btrim(p_notes), ''), p_starts_on, p_recurrence, p_ends_on, v_me.id)
  returning id into v_id;

  perform private.generate_notifications(p_household_id, private.today_mx());
  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

create function public.update_financial_reminder(
  p_request_id uuid, p_reminder_id uuid, p_expected_version integer, p_title text, p_notes text,
  p_starts_on date, p_recurrence text, p_ends_on date default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  f public.financial_reminders;
begin
  perform private.require_uid();
  select * into f from public.financial_reminders x where x.id = p_reminder_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(f.household_id);
  v_replay := private.idem_begin(p_request_id, 'update_financial_reminder', jsonb_build_object(
    'reminder_id', p_reminder_id, 'expected_version', p_expected_version, 'title', p_title, 'notes', p_notes,
    'starts_on', p_starts_on, 'recurrence', p_recurrence, 'ends_on', p_ends_on), f.household_id);
  if v_replay is not null then return v_replay; end if;
  select * into f from public.financial_reminders x where x.id = p_reminder_id for update;
  if not private.can_act_for_owner(f.household_id, v_me.id, f.owner_id) then perform private.fail('not_found'); end if;
  if f.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', f.version)::text);
  end if;
  if f.archived_at is not null then perform private.fail('invalid_input', 'archived'); end if;
  perform private.validate_reminder(p_title, p_notes, p_starts_on, p_recurrence, p_ends_on);

  update public.financial_reminders
  set title = btrim(p_title), notes = nullif(btrim(p_notes), ''), starts_on = p_starts_on,
      recurrence = p_recurrence, ends_on = p_ends_on, version = version + 1
  where id = f.id;

  perform private.generate_notifications(f.household_id, private.today_mx());
  return private.idem_finish(p_request_id, jsonb_build_object('id', f.id, 'version', f.version + 1));
end;
$$;

create function public.archive_financial_reminder(p_request_id uuid, p_reminder_id uuid, p_expected_version integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  f public.financial_reminders;
begin
  perform private.require_uid();
  select * into f from public.financial_reminders x where x.id = p_reminder_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(f.household_id);
  v_replay := private.idem_begin(p_request_id, 'archive_financial_reminder', jsonb_build_object(
    'reminder_id', p_reminder_id, 'expected_version', p_expected_version), f.household_id);
  if v_replay is not null then return v_replay; end if;
  select * into f from public.financial_reminders x where x.id = p_reminder_id for update;
  if not private.can_act_for_owner(f.household_id, v_me.id, f.owner_id) then perform private.fail('not_found'); end if;
  if f.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', f.version)::text);
  end if;
  if f.archived_at is not null then perform private.fail('invalid_input', 'archived'); end if;

  update public.financial_reminders set archived_at = now(), version = version + 1 where id = f.id;
  perform private.generate_notifications(f.household_id, private.today_mx());
  return private.idem_finish(p_request_id, jsonb_build_object('id', f.id, 'version', f.version + 1));
end;
$$;

-- ---------------------------------------------------------------------
-- 6. Dispositivos (web push)
-- ---------------------------------------------------------------------

-- Guarda (o actualiza) la suscripción de este dispositivo. Si el
-- dispositivo era de otra sesión, pasa a la persona que lo usa ahora.
create function public.save_push_subscription(
  p_request_id uuid, p_household_id uuid, p_endpoint text, p_p256dh text, p_auth text, p_user_agent text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'save_push_subscription', jsonb_build_object(
    'household_id', p_household_id, 'endpoint', p_endpoint), p_household_id);
  if v_replay is not null then return v_replay; end if;
  if p_endpoint is null or p_endpoint not like 'https://%' or char_length(p_endpoint) > 1000 then
    perform private.fail('invalid_input', 'endpoint');
  end if;
  if p_p256dh is null or char_length(p_p256dh) not between 20 and 200
     or p_auth is null or char_length(p_auth) not between 8 and 100 then
    perform private.fail('invalid_input', 'keys');
  end if;

  insert into public.push_subscriptions as s (household_id, member_id, endpoint, p256dh, auth_key, user_agent)
  values (p_household_id, v_me.id, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 200))
  on conflict (endpoint) do update
    set household_id = excluded.household_id, member_id = excluded.member_id, p256dh = excluded.p256dh,
        auth_key = excluded.auth_key, user_agent = excluded.user_agent, failed_count = 0, version = s.version + 1;
  return private.idem_finish(p_request_id, jsonb_build_object('saved', true));
end;
$$;

create function public.delete_push_subscription(p_request_id uuid, p_household_id uuid, p_endpoint text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_count integer;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'delete_push_subscription', jsonb_build_object(
    'household_id', p_household_id, 'endpoint', p_endpoint), p_household_id);
  if v_replay is not null then return v_replay; end if;
  with del as (
    delete from public.push_subscriptions s where s.endpoint = p_endpoint and s.member_id = v_me.id returning 1
  )
  select count(*) into v_count from del;
  return private.idem_finish(p_request_id, jsonb_build_object('deleted', v_count));
end;
$$;

-- Cuántos dispositivos tengo suscritos (sin claves) y si este lo está.
create function public.push_devices(p_household_id uuid, p_endpoint text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
begin
  v_me := private.require_active_member(p_household_id);
  return jsonb_build_object(
    'count', (select count(*) from public.push_subscriptions s where s.member_id = v_me.id),
    'this_device', p_endpoint is not null and exists (
      select 1 from public.push_subscriptions s where s.member_id = v_me.id and s.endpoint = p_endpoint));
end;
$$;

-- Solo el servidor (Edge Function con su clave de servicio): lo que hay que
-- enviar ahora. Un mensaje por dispositivo con el resumen de los avisos
-- nuevos de su persona; los marca como enviados.
create function public.push_outbox()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_today date := private.today_mx();
  v_out jsonb;
begin
  create temporary table if not exists pg_temp.push_batch on commit drop as
    select n.id, n.member_id, n.due_date from public.notifications n limit 0;
  truncate pg_temp.push_batch;
  insert into pg_temp.push_batch
  select n.id, n.member_id, n.due_date
  from public.notifications n
  cross join lateral private.reminder_setting(n.member_id, n.kind) s
  where n.pushed_at is null and n.resolved_at is null and n.dismissed_at is null and n.read_at is null
    and n.created_at > now() - interval '36 hours' and s.push
    and exists (select 1 from public.push_subscriptions p where p.member_id = n.member_id);

  select coalesce(jsonb_agg(jsonb_build_object(
           'endpoint', p.endpoint, 'p256dh', p.p256dh, 'auth', p.auth_key,
           'title', 'FINANCIA', 'body', private.push_text(b.total, b.due_now, b.due_tomorrow), 'url', '/avisos')), '[]'::jsonb)
    into v_out
  from (select x.member_id, count(*)::integer as total,
               count(*) filter (where x.due_date <= v_today)::integer as due_now,
               count(*) filter (where x.due_date = v_today + 1)::integer as due_tomorrow
        from pg_temp.push_batch x group by x.member_id) b
  join public.push_subscriptions p on p.member_id = b.member_id;

  update public.notifications n set pushed_at = now(), version = n.version + 1
  where n.id in (select x.id from pg_temp.push_batch x);
  return v_out;
end;
$$;

-- Solo el servidor: resultado de los envíos. Los dispositivos que ya no
-- existen (404/410) o que fallan 5 veces seguidas se borran.
create function public.push_report(p_results jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_deleted integer;
begin
  update public.push_subscriptions s
  set failed_count = case when (r ->> 'ok')::boolean then 0 else s.failed_count + 1 end,
      last_success_at = case when (r ->> 'ok')::boolean then now() else s.last_success_at end,
      version = s.version + 1
  from jsonb_array_elements(coalesce(p_results, '[]'::jsonb)) r
  where s.endpoint = r ->> 'endpoint';

  with del as (
    delete from public.push_subscriptions s
    where s.endpoint in (select r ->> 'endpoint' from jsonb_array_elements(coalesce(p_results, '[]'::jsonb)) r
                         where coalesce((r ->> 'gone')::boolean, false))
       or s.failed_count >= 5
    returning 1
  )
  select count(*) into v_deleted from del;
  return jsonb_build_object('deleted', v_deleted);
end;
$$;

-- ---------------------------------------------------------------------
-- 7. Salida del espacio: recordatorios y ajustes van en la exportación
-- ---------------------------------------------------------------------
alter function private.build_personal_export(uuid) rename to build_personal_export_6a;

create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language sql
stable
security definer
set search_path = ''
as $$
  select x.data || jsonb_build_object('reminders', jsonb_build_object(
    'financial_reminders', coalesce((select jsonb_agg(jsonb_build_object(
        'title', f.title, 'notes', f.notes, 'starts_on', f.starts_on, 'recurrence', f.recurrence,
        'ends_on', f.ends_on, 'archived', f.archived_at is not null) order by f.created_at)
      from public.financial_reminders f join public.economic_owners o on o.id = f.owner_id
      where o.member_id = p_member_id), '[]'::jsonb),
    'settings', coalesce((select jsonb_agg(jsonb_build_object(
        'kind', s.kind, 'enabled', s.enabled, 'days_before', s.days_before, 'push', s.push) order by s.kind)
      from public.reminder_settings s where s.member_id = p_member_id), '[]'::jsonb))), x.paths
  from private.build_personal_export_6a(p_member_id) x;
$$;

-- Al salir del espacio, sus dispositivos dejan de recibir avisos.
create function private.drop_push_on_leave()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status <> 'active' and old.status = 'active' then
    delete from public.push_subscriptions s where s.member_id = new.id;
  end if;
  return null;
end;
$$;
create trigger drop_push_on_leave after update of status on public.household_members
  for each row execute function private.drop_push_on_leave();

-- ---------------------------------------------------------------------
-- 8. Permisos
-- ---------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;

grant execute on function
  -- Fase 1
  public.create_household(uuid, text),
  public.create_invitation(uuid, uuid, text, text),
  public.revoke_invitation(uuid, uuid),
  public.accept_invitation(uuid, text),
  public.leave_household(uuid, uuid),
  public.remove_member(uuid, uuid, uuid),
  public.create_sync_probe(uuid, uuid, text),
  public.update_sync_probe(uuid, uuid, integer, text),
  public.get_operation_result(uuid),
  -- Fase 2A
  public.create_account(uuid, uuid, uuid, text, text, numeric, date, boolean, text, text, uuid),
  public.update_account(uuid, uuid, integer, text, boolean, text, text),
  public.set_account_archived(uuid, uuid, integer, boolean),
  public.create_category(uuid, uuid, text, text, text, text),
  public.update_category(uuid, uuid, integer, text, text, text, boolean),
  public.create_counterparty(uuid, uuid, text, text, text),
  public.record_transaction(uuid, uuid, text, date, numeric, uuid, uuid, uuid, text, text),
  public.update_transaction(uuid, uuid, integer, date, numeric, uuid, uuid, uuid, text, text),
  public.void_transaction(uuid, uuid, integer, text),
  public.propose_correction(uuid, uuid, text, date, numeric, uuid, uuid, uuid, text, text, text),
  public.resolve_correction(uuid, uuid, boolean, text),
  public.cancel_correction(uuid, uuid),
  public.shared_savings_history(uuid, integer),
  -- Fase 2B
  public.availability(uuid, text, uuid, date),
  public.projected_balance(uuid, text, uuid, date, date),
  public.planned_occurrences(uuid, date, date, date),
  public.create_scheduled_item(uuid, uuid, text, text, uuid, numeric, text, date, date, boolean, uuid, uuid, uuid, text),
  public.update_scheduled_item(uuid, uuid, integer, text, numeric, date, boolean, uuid, uuid, uuid, text),
  public.set_scheduled_item_archived(uuid, uuid, integer, boolean),
  public.confirm_occurrence(uuid, uuid, date, integer, numeric, date, uuid, uuid, uuid, text, boolean),
  public.update_occurrence(uuid, uuid, date, integer, text, numeric),
  public.create_allocation(uuid, uuid, uuid, text, text, numeric, boolean),
  public.update_allocation(uuid, uuid, integer, text, text, numeric, boolean),
  public.release_allocation(uuid, uuid, integer),
  -- Fase 2C
  public.card_commitments(uuid, date, date),
  public.card_overview(uuid, date),
  public.create_credit_card(uuid, uuid, uuid, text, integer, text, integer, numeric, text, text, date, numeric, date, date, numeric, jsonb),
  public.update_credit_card(uuid, uuid, integer, integer, text, integer, numeric),
  public.register_card_statement(uuid, uuid, date, integer, numeric, date, numeric, numeric, numeric),
  public.remove_card_statement(uuid, uuid, integer),
  public.record_installment_purchase(uuid, uuid, date, numeric, uuid, uuid, integer, text, text),
  public.add_existing_installment_plan(uuid, uuid, text, numeric, integer),
  -- Fase 2D
  public.reconcile_account(uuid, uuid, date, numeric, text),
  public.undo_reconciliation(uuid, uuid, integer),
  public.account_reconciliation_overview(uuid, date),
  public.replace_transaction(uuid, uuid, integer, date, numeric, uuid, uuid, uuid, text, text, text),
  public.account_history(uuid, integer),
  public.add_attachment(uuid, uuid, text, text, text),
  public.remove_attachment(uuid, uuid, integer),
  public.mark_export_downloaded(uuid, uuid),
  -- Fase 3A
  public.create_debt(uuid, uuid, uuid, text, text, numeric, date, text, numeric, numeric, date, date, numeric, text, date, uuid, text),
  public.save_debt(uuid, uuid, integer, text, numeric, numeric, date, date, text),
  public.create_debt_schedule(uuid, uuid, numeric, text, date, date, uuid),
  public.pay_debt(uuid, uuid, date, uuid, numeric, numeric, date, integer, boolean, text),
  public.void_debt_payment(uuid, uuid, text),
  public.debt_payments(uuid, integer),
  public.debts_overview(uuid, date),
  -- Fase 3B
  public.propose_agreement(uuid, uuid, uuid, uuid, text, numeric, text, numeric, text, date, text),
  public.respond_agreement(uuid, uuid, integer, boolean, text),
  public.propose_agreement_change(uuid, uuid, integer, text, numeric, text, numeric, text, date, text),
  public.propose_agreement_cancel(uuid, uuid, integer, text),
  public.withdraw_agreement_proposal(uuid, uuid, integer),
  public.pay_agreement(uuid, uuid, date, uuid, uuid, numeric, text),
  public.confirm_agreement_payment(uuid, uuid, integer, boolean, text),
  public.agreements_overview(uuid, date),
  public.agreement_detail(uuid, date),
  -- Fase 3C
  public.advance_installment_plan(uuid, uuid, integer, uuid, date, numeric, integer, text),
  public.restructure_installment_plan(uuid, uuid, integer, date, integer),
  public.record_refund(uuid, uuid, date, numeric, integer, text, text),
  public.forgive_agreement(uuid, uuid, integer, date, text),
  -- Fase 4A
  public.create_tanda(uuid, uuid, text, numeric, text, date, uuid, jsonb, text),
  public.record_tanda_contribution(uuid, uuid, uuid, date, numeric, uuid, text),
  public.record_tanda_payout(uuid, uuid, integer, date, numeric, uuid, text),
  public.swap_tanda_turns(uuid, uuid, integer, integer, integer),
  public.tandas_overview(uuid),
  public.tanda_detail(uuid),
  -- Fase 4B
  public.cover_tanda_shortfall(uuid, uuid, uuid, date, numeric, uuid, text),
  public.close_tanda(uuid, uuid, integer),
  -- Fase 4C
  public.create_tanda_share(uuid, uuid, uuid, text, uuid, text, numeric, text, date, integer, integer[], uuid, text),
  public.record_tanda_share_contribution(uuid, uuid, date, numeric, uuid, text),
  public.record_tanda_share_payout(uuid, uuid, date, numeric, uuid, text),
  public.write_off_tanda_share(uuid, uuid, date, numeric, text),
  public.close_tanda_share(uuid, uuid, integer),
  public.tanda_shares_overview(uuid),
  public.tanda_share_detail(uuid),
  -- Fase 5A
  public.create_savings_goal(uuid, uuid, uuid, text, text, numeric, date, text, text, boolean, text),
  public.update_savings_goal(uuid, uuid, integer, text, numeric, date, text, text, boolean, text),
  public.set_savings_goal_status(uuid, uuid, integer, text, boolean),
  public.set_goal_thinking(uuid, uuid, integer, boolean),
  public.allocate_to_goal(uuid, uuid, uuid, numeric),
  public.set_goal_account(uuid, uuid, uuid, boolean),
  public.purchase_savings_goal(uuid, uuid, integer, uuid, date, numeric, uuid, uuid, text),
  public.goals_overview(uuid),
  public.goal_detail(uuid),
  -- Fase 5B
  public.set_safety_cushion(uuid, uuid, numeric),
  public.projection(uuid, text, uuid, integer),
  public.what_if(uuid, text, uuid, jsonb, integer),
  public.simulate_purchase(uuid, text, uuid, numeric, date, jsonb),
  -- Fase 5C
  public.save_purchase_scenario(uuid, uuid, text, text, uuid, numeric, date, jsonb),
  public.purchase_scenarios(uuid, uuid),
  public.purchase_scenario_detail(uuid),
  public.compare_purchase_scenarios(uuid, uuid),
  public.delete_purchase_scenario(uuid, uuid),
  -- Fase 6A
  public.create_pantry_category(uuid, uuid, text),
  public.update_pantry_category(uuid, uuid, integer, text, boolean),
  public.create_pantry_item(uuid, uuid, uuid, text, uuid, text, numeric, numeric, text),
  public.update_pantry_item(uuid, uuid, integer, text, uuid, text, numeric, text, boolean),
  public.set_pantry_quantity(uuid, uuid, numeric, text),
  public.pantry_overview(uuid, uuid),
  public.pantry_item_detail(uuid),
  public.add_to_shopping_list(uuid, uuid, uuid, uuid, text, numeric),
  public.update_shopping_list_item(uuid, uuid, integer, numeric, boolean),
  public.remove_shopping_list_item(uuid, uuid),
  public.shopping_list(uuid, uuid),
  -- Fase 6B
  public.create_shopping_trip(uuid, uuid, uuid, date, text, text, jsonb, jsonb, uuid[]),
  public.update_shopping_trip(uuid, uuid, integer, date, text, text),
  public.add_shopping_trip_items(uuid, uuid, jsonb),
  public.remove_shopping_trip_item(uuid, uuid),
  public.link_shopping_trip_expense(uuid, uuid, uuid),
  public.unlink_shopping_trip_expense(uuid, uuid, uuid),
  public.shopping_trips(uuid, uuid, integer),
  public.shopping_trip_detail(uuid),
  public.linkable_trip_expenses(uuid),
  -- Fase 6C
  public.consume_pantry_item(uuid, uuid, numeric, boolean, text),
  public.record_waste(uuid, uuid, numeric, text, text, boolean),
  public.void_waste_record(uuid, uuid, integer),
  public.pantry_insights(uuid, uuid, date, date),
  -- Fase 7A
  public.refresh_notifications(uuid, uuid),
  public.notifications_inbox(uuid),
  public.mark_notifications_read(uuid, uuid, uuid[]),
  public.dismiss_notification(uuid, uuid),
  public.reminder_settings(uuid),
  public.update_reminder_setting(uuid, uuid, text, boolean, integer, boolean),
  public.financial_reminders(uuid),
  public.create_financial_reminder(uuid, uuid, uuid, text, text, date, text, date),
  public.update_financial_reminder(uuid, uuid, integer, text, text, date, text, date),
  public.archive_financial_reminder(uuid, uuid, integer),
  public.save_push_subscription(uuid, uuid, text, text, text, text),
  public.delete_push_subscription(uuid, uuid, text),
  public.push_devices(uuid, text)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text),
  private.attachment_household(text),
  private.can_read_exported_file(text),
  private.is_my_member(uuid)
  to authenticated;

-- Solo el servidor (clave de servicio de la Edge Function).
grant execute on function public.push_outbox(), public.push_report(jsonb) to service_role;
