-- =====================================================================
-- FINANCIA · Fase 7B — Cierre semanal
--
-- Semana de lunes a domingo (D56). El cierre lo calcula la base por vista
-- (tu dinero, la otra persona, "Juntos" y ahorro común): ingresos y gastos
-- de la semana, compromisos cubiertos y pendientes, diferencia con lo
-- planeado, lo no planeado, el disponible de hoy y lo que vence en 14 días,
-- el ahorro común, las metas y el súper. Describe; no califica.
--
-- Ingresos y gastos salen de las líneas de categoría del libro (partida
-- doble): los traspasos, pagos de tarjeta y aportaciones al ahorro común no
-- son gasto (D3a-bis); una devolución resta del gasto. En "Juntos" y en el
-- ahorro común no cuentan los apoyos entre ustedes (se cancelan entre sí).
--
-- Cada persona puede marcar un cierre como revisado con una nota; se
-- guarda una foto de las cifras de ese momento (como los escenarios, 5C).
-- El domingo a las 18:00 llega el aviso "Tu cierre de la semana está
-- listo" (bandeja de la 7A).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Revisiones de la semana
-- ---------------------------------------------------------------------
create table public.financial_checkins (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  member_id    uuid not null,
  view         text not null check (view in ('member', 'joint', 'shared')),
  owner_id     uuid,
  week_start   date not null check (extract(isodow from week_start) = 1),
  note         text check (note is null or char_length(note) <= 500),
  snapshot     jsonb not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, member_id) references public.household_members (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  check ((view = 'member') = (owner_id is not null))
);
create unique index financial_checkins_uidx
  on public.financial_checkins (member_id, view, coalesce(owner_id, '00000000-0000-0000-0000-000000000000'::uuid), week_start);
comment on table public.financial_checkins is 'Cierres semanales revisados (7B, D56): nota y foto de las cifras de ese momento. No mueven dinero.';

create trigger audit after insert or update or delete on public.financial_checkins for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.financial_checkins for each row execute function private.broadcast_change();
create trigger set_updated_at before update on public.financial_checkins for each row execute function private.set_updated_at();
alter table public.financial_checkins enable row level security;
create policy financial_checkins_select on public.financial_checkins for select to authenticated using (private.is_active_member(household_id));
revoke all on public.financial_checkins from public, anon, authenticated;
grant select on public.financial_checkins to authenticated;

-- ---------------------------------------------------------------------
-- 2. Auxiliares
-- ---------------------------------------------------------------------

-- Lunes de la semana de una fecha.
create function private.week_start_of(p_date date)
returns date
language sql
immutable
set search_path = ''
as $$
  select p_date - (extract(isodow from p_date)::integer - 1);
$$;

-- Lo programado con fecha en el periodo para los titulares de una vista,
-- con su estado de hoy: programaciones (también pagos de deuda), pagos de
-- acuerdos (de quien debe) y aportaciones a tandas propias y ajenas.
create function private.period_commitments(p_household_id uuid, p_owners uuid[], p_from date, p_to date)
returns table (
  kind            text,
  source_id       uuid,
  title           text,
  owner_id        uuid,
  due_date        date,
  direction       text,
  expected_amount numeric,
  confirmed_amount numeric,
  pending_amount  numeric,
  status          text
)
language sql
stable
security definer
set search_path = ''
as $$
  select 'scheduled', r.item_id, i.title, i.owner_id, r.due_date, i.direction,
         r.expected_amount, r.confirmed_amount, r.pending_amount, r.status
  from private.occurrence_rows(p_household_id, p_to) r
  join public.scheduled_items i on i.id = r.item_id
  where r.due_date between p_from and p_to
    and i.owner_id = any (p_owners)
    and not (i.purpose = 'contribution'
             and exists (select 1 from public.economic_owners o
                         where o.id = any (p_owners) and o.kind = 'shared' and o.household_id = p_household_id))
  union all
  select 'agreement', x.agreement_id, left('Pago a ' || oc.display_name || ' · ' || x.concept, 120), x.debtor_owner_id,
         x.due_date, 'outflow', x.expected_amount, x.confirmed_amount, x.pending_amount, x.status
  from private.agreement_installments(p_household_id, p_to) x
  join public.economic_owners oc on oc.id = x.creditor_owner_id
  where x.due_date between p_from and p_to
    and x.debtor_owner_id = any (p_owners) and not (x.creditor_owner_id = any (p_owners))
  union all
  select 'tanda', y.tanda_id, y.title, y.owner_id, y.due_date, y.direction,
         y.expected_amount, y.confirmed_amount, y.pending_amount, y.status
  from private.tanda_occurrences(p_household_id, p_to) y
  where y.purpose = 'tanda_contribution' and y.due_date between p_from and p_to and y.owner_id = any (p_owners)
  union all
  select 'tanda_share', z.share_id, z.title, z.owner_id, z.due_date, z.direction,
         z.expected_amount, z.confirmed_amount, z.pending_amount, z.status
  from private.tanda_share_occurrences(p_household_id, p_to) z
  where z.purpose = 'tanda_share_contribution' and z.due_date between p_from and p_to and z.owner_id = any (p_owners);
$$;

-- Líneas de categoría (ingreso o gasto) de los titulares en el periodo.
-- signed: ingreso en positivo y gasto en positivo (una devolución resta).
create function private.period_category_lines(p_household_id uuid, p_owners uuid[], p_view text, p_from date, p_to date)
returns table (
  transaction_id uuid,
  operation_date date,
  kind           text,
  category_id    uuid,
  category_name  text,
  owner_id       uuid,
  amount         numeric,
  planned        boolean,
  description    text
)
language sql
stable
security definer
set search_path = ''
as $$
  select t.id, t.operation_date, c.kind, c.id, c.name, e.owner_id,
         case when c.kind = 'income' then -e.amount else e.amount end,
         t.scheduled_occurrence_id is not null,
         t.description
  from public.transaction_entries e
  join public.transactions t on t.id = e.transaction_id
  join public.categories c on c.id = e.category_id
  where t.household_id = p_household_id and t.status = 'posted'
    and t.operation_date between p_from and p_to
    and e.owner_id = any (p_owners)
    and c.kind in ('income', 'expense')
    and not (p_view in ('joint', 'shared') and c.is_member_internal);
$$;

-- El cierre de una semana (sin comprobar permisos: lo hacen las funciones públicas).
create function private.weekly_review_data(p_household_id uuid, p_view text, p_owner_id uuid, p_week_start date)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owners uuid[] := private.view_owners(p_household_id, p_view, p_owner_id);
  v_from date := p_week_start;
  v_to date := p_week_start + 6;
  v_today date := private.today_mx();
  v_income numeric;
  v_expense numeric;
  v_available jsonb;
begin
  create temporary table if not exists pg_temp.week_lines on commit drop as
    select * from private.period_category_lines(p_household_id, v_owners, p_view, v_from, v_to) limit 0;
  truncate pg_temp.week_lines;
  insert into pg_temp.week_lines select * from private.period_category_lines(p_household_id, v_owners, p_view, v_from, v_to);

  create temporary table if not exists pg_temp.week_commits on commit drop as
    select * from private.period_commitments(p_household_id, v_owners, v_from, v_to) limit 0;
  truncate pg_temp.week_commits;
  insert into pg_temp.week_commits select * from private.period_commitments(p_household_id, v_owners, v_from, v_to);

  select coalesce(sum(l.amount) filter (where l.kind = 'income'), 0)::numeric(14, 2),
         coalesce(sum(l.amount) filter (where l.kind = 'expense'), 0)::numeric(14, 2)
    into v_income, v_expense
  from pg_temp.week_lines l;

  v_available := public.availability(p_household_id, p_view, case when p_view = 'member' then p_owner_id end);

  return jsonb_build_object(
    'view', p_view,
    'owner_id', p_owner_id,
    'week_start', v_from,
    'week_end', v_to,
    'as_of', v_today,
    'is_closed', v_today > v_to,
    'income', v_income,
    'expense', v_expense,
    'net', (v_income - v_expense)::numeric(14, 2),
    'income_by_category', coalesce((select jsonb_agg(jsonb_build_object('category_id', x.category_id, 'name', x.name,
        'amount', x.amount, 'count', x.n) order by x.amount desc, x.name)
      from (select l.category_id, l.category_name as name, sum(l.amount)::numeric(14, 2) as amount, count(distinct l.transaction_id) as n
            from pg_temp.week_lines l where l.kind = 'income' group by l.category_id, l.category_name) x
      where x.amount <> 0), '[]'::jsonb),
    'expense_by_category', coalesce((select jsonb_agg(jsonb_build_object('category_id', x.category_id, 'name', x.name,
        'amount', x.amount, 'count', x.n) order by x.amount desc, x.name)
      from (select l.category_id, l.category_name as name, sum(l.amount)::numeric(14, 2) as amount, count(distinct l.transaction_id) as n
            from pg_temp.week_lines l where l.kind = 'expense' group by l.category_id, l.category_name) x
      where x.amount <> 0), '[]'::jsonb),
    'commitments', jsonb_build_object(
      'total', (select count(*) from pg_temp.week_commits c where c.status <> 'skipped'),
      'covered', (select count(*) from pg_temp.week_commits c where c.status = 'confirmed'),
      'skipped', (select count(*) from pg_temp.week_commits c where c.status = 'skipped'),
      'pending_amount', (select coalesce(sum(c.pending_amount), 0)::numeric(14, 2) from pg_temp.week_commits c
                         where c.status in ('pending', 'partial') and c.direction = 'outflow'),
      'items', coalesce((select jsonb_agg(jsonb_build_object(
          'kind', c.kind, 'source_id', c.source_id, 'title', c.title, 'owner_id', c.owner_id, 'due_date', c.due_date,
          'direction', c.direction, 'expected', c.expected_amount, 'confirmed', c.confirmed_amount,
          'pending', c.pending_amount, 'status', c.status,
          'difference', case when c.status = 'confirmed' and c.expected_amount is not null
                             then (c.confirmed_amount - c.expected_amount)::numeric(14, 2) end)
          order by c.due_date, c.title)
        from pg_temp.week_commits c), '[]'::jsonb)),
    'unplanned', jsonb_build_object(
      'amount', (select coalesce(sum(l.amount), 0)::numeric(14, 2) from pg_temp.week_lines l where l.kind = 'expense' and not l.planned),
      'items', coalesce((select jsonb_agg(jsonb_build_object('transaction_id', x.transaction_id, 'date', x.operation_date,
          'category', x.category_name, 'description', x.description, 'amount', x.amount) order by x.amount desc, x.operation_date)
        from (select l.transaction_id, l.operation_date, l.category_name, l.description, sum(l.amount)::numeric(14, 2) as amount
              from pg_temp.week_lines l where l.kind = 'expense' and not l.planned
              group by l.transaction_id, l.operation_date, l.category_name, l.description) x
        where x.amount > 0), '[]'::jsonb)),
    'available', (v_available ->> 'available')::numeric(14, 2),
    'next_14_days', (select jsonb_build_object(
        'total', coalesce(sum(n.amount), 0)::numeric(14, 2),
        'items', coalesce(jsonb_agg(jsonb_build_object('title', n.title, 'due_date', n.due_date, 'amount', n.amount,
                                                       'overdue', n.due_date < v_today) order by n.due_date, n.title), '[]'::jsonb))
      from (select o.title, o.due_date, o.pending_amount as amount
            from private.view_occurrences(p_household_id, v_owners, v_today + 14) o
            where o.direction = 'outflow' and o.pending_amount > 0
            union all
            select 'Pago de tarjeta: ' || k.title, k.due_date, k.pending
            from private.view_card_commitments(p_household_id, v_owners, v_today + 14, v_today) k) n),
    'shared_savings', (select jsonb_build_object(
        'contributed', coalesce(sum(t.amount) filter (where t.type = 'owner_contribution'), 0)::numeric(14, 2),
        'withdrawn', coalesce(sum(t.amount) filter (where t.type = 'owner_withdrawal'), 0)::numeric(14, 2),
        'by_owner', coalesce((select jsonb_agg(jsonb_build_object('owner_id', y.owner_id, 'contributed', y.contributed,
            'withdrawn', y.withdrawn) order by y.owner_id)
          from (select m.owner_id,
                       coalesce(sum(m.amount) filter (where m.type = 'owner_contribution'), 0)::numeric(14, 2) as contributed,
                       coalesce(sum(m.amount) filter (where m.type = 'owner_withdrawal'), 0)::numeric(14, 2) as withdrawn
                from (select case when t2.type = 'owner_contribution' then a.owner_id else b.owner_id end as owner_id, t2.type, t2.amount
                      from public.transactions t2
                      join public.accounts a on a.id = t2.account_id
                      join public.accounts b on b.id = t2.to_account_id
                      where t2.household_id = p_household_id and t2.status = 'posted'
                        and t2.type in ('owner_contribution', 'owner_withdrawal')
                        and t2.operation_date between v_from and v_to
                        and (a.owner_id = any (v_owners) or b.owner_id = any (v_owners))) m
                group by m.owner_id) y), '[]'::jsonb))
      from public.transactions t
      join public.accounts a on a.id = t.account_id
      join public.accounts b on b.id = t.to_account_id
      where t.household_id = p_household_id and t.status = 'posted'
        and t.type in ('owner_contribution', 'owner_withdrawal')
        and t.operation_date between v_from and v_to
        and (a.owner_id = any (v_owners) or b.owner_id = any (v_owners))),
    'goals', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'kind', g.kind, 'owner_id', g.owner_id,
        'saved', (gs.from_allocations + gs.from_accounts)::numeric(14, 2), 'target', g.target_amount, 'target_date', g.target_date)
        order by g.target_date nulls last, g.name)
      from public.savings_goals g
      cross join lateral private.goal_saved(g.id) gs
      where g.household_id = p_household_id and g.status = 'active' and g.owner_id = any (v_owners)), '[]'::jsonb),
    'groceries', (select jsonb_build_object('amount', coalesce(sum(t.amount), 0)::numeric(14, 2), 'count', count(*))
      from public.transactions t
      join public.accounts a on a.id = t.account_id
      where t.household_id = p_household_id and t.status = 'posted' and t.type = 'expense'
        and t.operation_date between v_from and v_to and a.owner_id = any (v_owners)
        and exists (select 1 from public.shopping_trip_transactions s where s.transaction_id = t.id)));
end;
$$;

-- Semana por omisión: la que cierra hoy si es domingo; si no, la anterior.
create function private.default_review_week(p_today date)
returns date
language sql
immutable
set search_path = ''
as $$
  select case when extract(isodow from p_today) = 7 then private.week_start_of(p_today)
              else private.week_start_of(p_today) - 7 end;
$$;

create function private.validate_review_week(p_week_start date)
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_week_start is null or extract(isodow from p_week_start) <> 1 then
    perform private.fail('invalid_input', 'week_start');
  end if;
  if p_week_start > private.week_start_of(private.today_mx()) then
    perform private.fail('invalid_input', 'week_start');
  end if;
end;
$$;

create function private.checkin_json(c public.financial_checkins)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('id', c.id, 'version', c.version, 'member_id', c.member_id,
    'member_name', (select o.display_name from public.economic_owners o where o.member_id = c.member_id),
    'view', c.view, 'owner_id', c.owner_id, 'week_start', c.week_start, 'note', c.note,
    'reviewed_at', c.updated_at);
$$;

-- ---------------------------------------------------------------------
-- 3. Funciones públicas
-- ---------------------------------------------------------------------

-- El cierre de una semana en una vista, con quién lo revisó.
create function public.weekly_review(p_household_id uuid, p_view text, p_owner_id uuid default null, p_week_start date default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_week date;
  v_owner uuid := case when p_view = 'member' then p_owner_id end;
begin
  v_me := private.require_active_member(p_household_id);
  v_week := coalesce(p_week_start, private.default_review_week(private.today_mx()));
  perform private.validate_review_week(v_week);
  return private.weekly_review_data(p_household_id, p_view, v_owner, v_week) || jsonb_build_object(
    'current_week_start', private.week_start_of(private.today_mx()),
    'can_review', p_view in ('joint', 'shared')
                  or exists (select 1 from public.economic_owners o where o.id = v_owner and o.member_id = v_me.id),
    'checkins', coalesce((select jsonb_agg(private.checkin_json(c) || jsonb_build_object('mine', c.member_id = v_me.id)
                                           order by c.updated_at)
      from public.financial_checkins c
      where c.household_id = p_household_id and c.view = p_view and c.owner_id is not distinct from v_owner
        and c.week_start = v_week), '[]'::jsonb));
end;
$$;

-- Marca (o vuelve a marcar) el cierre como revisado: guarda la nota y la
-- foto de las cifras de este momento. Cada persona, su vista, "Juntos" y
-- el ahorro común.
create function public.mark_week_reviewed(
  p_request_id uuid, p_household_id uuid, p_view text, p_owner_id uuid, p_week_start date, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_owner uuid := case when p_view = 'member' then p_owner_id end;
  v_snapshot jsonb;
  c public.financial_checkins;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'mark_week_reviewed', jsonb_build_object(
    'household_id', p_household_id, 'view', p_view, 'owner_id', v_owner, 'week_start', p_week_start, 'note', p_note), p_household_id);
  if v_replay is not null then return v_replay; end if;
  if p_view is null or p_view not in ('member', 'joint', 'shared') then perform private.fail('invalid_input', 'view'); end if;
  if p_view = 'member' and not exists (select 1 from public.economic_owners o
                                       where o.id = v_owner and o.household_id = p_household_id and o.member_id = v_me.id) then
    perform private.fail('not_found');
  end if;
  perform private.validate_review_week(p_week_start);
  if p_note is not null and char_length(p_note) > 500 then perform private.fail('invalid_input', 'note'); end if;

  v_snapshot := private.weekly_review_data(p_household_id, p_view, v_owner, p_week_start);
  insert into public.financial_checkins as x (household_id, member_id, view, owner_id, week_start, note, snapshot)
  values (p_household_id, v_me.id, p_view, v_owner, p_week_start, nullif(btrim(p_note), ''), v_snapshot)
  on conflict (member_id, view, coalesce(owner_id, '00000000-0000-0000-0000-000000000000'::uuid), week_start) do update
    set note = excluded.note, snapshot = excluded.snapshot, version = x.version + 1
  returning * into c;

  -- El aviso del domingo ya quedó atendido.
  perform private.generate_notifications(p_household_id, private.today_mx());
  return private.idem_finish(p_request_id, jsonb_build_object('id', c.id, 'version', c.version));
end;
$$;

-- Una revisión guardada, con la foto de sus cifras.
create function public.weekly_checkin(p_checkin_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c public.financial_checkins;
begin
  perform private.require_uid();
  select * into c from public.financial_checkins x where x.id = p_checkin_id;
  if not found then perform private.fail('not_found'); end if;
  perform private.require_active_member(c.household_id);
  return private.checkin_json(c) || jsonb_build_object('snapshot', c.snapshot);
end;
$$;

-- Semanas revisadas (las últimas 26), para el historial.
create function public.weekly_checkins(p_household_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_active_member(p_household_id);
  return coalesce((select jsonb_agg(private.checkin_json(c) order by c.week_start desc, c.updated_at desc)
                   from public.financial_checkins c
                   where c.household_id = p_household_id
                     and c.week_start >= private.week_start_of(private.today_mx()) - 26 * 7), '[]'::jsonb);
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Aviso del domingo 18:00 en la bandeja (7A)
-- ---------------------------------------------------------------------
alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom', 'weekly'));
alter table public.notifications drop constraint notifications_source_type_check;
alter table public.notifications add constraint notifications_source_type_check check (source_type in (
  'scheduled_item', 'card_payment', 'agreement_installment', 'agreement_proposal', 'agreement_payment',
  'tanda_contribution', 'tanda_collect', 'tanda_turn', 'tanda_share_contribution', 'tanda_share_turn',
  'goal_date', 'goal_wait', 'reminder', 'weekly_review'));
alter table public.reminder_settings drop constraint reminder_settings_kind_check;
alter table public.reminder_settings add constraint reminder_settings_kind_check
  check (kind in ('scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom', 'weekly'));

-- Domingo de cierre más reciente que ya está listo para p_date: el mismo
-- domingo desde las 18:00 de México; antes, el de la semana anterior.
create function private.ready_review_sunday(p_date date)
returns date
language sql
stable
set search_path = ''
as $$
  select case
    when s < p_date or (now() at time zone 'America/Mexico_City') >= (s + time '18:00') then s
    else s - 7 end
  from (select p_date - (extract(isodow from p_date)::integer % 7) as s) x;
$$;

alter function private.notification_candidates(uuid, date) rename to notification_candidates_7a;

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
  select * from private.notification_candidates_7a(p_household_id, p_date)
  union all
  -- "Tu cierre de la semana está listo": hasta que la persona lo revisa o
  -- termina la semana siguiente.
  select m.id, 'weekly', 'weekly_review', m.id, s.sunday, 'Tu cierre de la semana está listo', null::numeric,
         '/cierre?semana=' || (s.sunday - 6), false, 6
  from public.household_members m
  cross join (select private.ready_review_sunday(p_date) as sunday) s
  where m.household_id = p_household_id and m.status = 'active'
    and s.sunday between p_date - 30 and p_date
    and not exists (select 1 from public.financial_checkins c
                    where c.member_id = m.id and c.week_start = s.sunday - 6);
$$;

-- Genera los avisos del día de un espacio y retira los que ya se
-- atendieron. Se puede correr varias veces: no duplica (restricción única).
-- Si lo avisado cambió (por ejemplo, un pago parcial), actualiza el importe;
-- si volvió a quedar pendiente, el aviso regresa. Si la persona apaga un
-- tipo de aviso, los de ese tipo salen de su bandeja (7B).
create or replace function private.generate_notifications(p_household_id uuid, p_date date)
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
      and (not exists (select 1 from pg_temp.notif_candidates c
                       where c.member_id = n.member_id and c.source_type = n.source_type
                         and c.source_id = n.source_id and c.due_date = n.due_date)
           -- 7B: si la persona apagó ese tipo de aviso, sale de su bandeja.
           or not (select s.enabled from private.reminder_setting(n.member_id, n.kind) s))
    returning 1
  )
  select count(*) into v_resolved from upd;

  return jsonb_build_object('created', v_created, 'resolved', v_resolved);
end;
$$;

create or replace function public.reminder_settings(p_household_id uuid)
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
          from unnest(array['scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom', 'weekly']) with ordinality k(kind, ord)
          cross join lateral private.reminder_setting(v_me.id, k.kind) s);
end;
$$;

create or replace function public.update_reminder_setting(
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
  if p_kind is null or p_kind not in ('scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom', 'weekly') then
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
-- 5. Salida del espacio: las revisiones propias van en la exportación
-- ---------------------------------------------------------------------
alter function private.build_personal_export(uuid) rename to build_personal_export_7a;

create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language sql
stable
security definer
set search_path = ''
as $$
  select x.data || jsonb_build_object('weekly_checkins', coalesce((select jsonb_agg(jsonb_build_object(
      'view', c.view, 'week_start', c.week_start, 'note', c.note, 'reviewed_at', c.updated_at, 'snapshot', c.snapshot)
      order by c.week_start, c.view)
    from public.financial_checkins c where c.member_id = p_member_id), '[]'::jsonb)), x.paths
  from private.build_personal_export_7a(p_member_id) x;
$$;

-- ---------------------------------------------------------------------
-- 6. Permisos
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
  public.push_devices(uuid, text),
  -- Fase 7B
  public.weekly_review(uuid, text, uuid, date),
  public.mark_week_reviewed(uuid, uuid, text, uuid, date, text),
  public.weekly_checkin(uuid),
  public.weekly_checkins(uuid)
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

