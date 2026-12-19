-- =====================================================================
-- FINANCIA · Fase 5 · Entrega 5A
-- Metas y compras futuras (PLAN_FASE_5 §5A, Módulo 8, D7, D13, D48–D50).
--
-- Reglas:
--   * Una meta no mueve dinero. Lo ahorrado (D49) = apartados activos
--     enlazados a ella + saldo de las cuentas de ahorro dedicadas a ella.
--   * Meta de una persona (titular de esa persona) o de las dos (titular
--     "Ahorro común", D48). En una meta de las dos cada quien aparta en
--     sus propias cuentas o en las del ahorro común; el dinero nunca cambia
--     de dueña. En una meta personal solo cuentan cuentas de esa persona.
--   * Una cuenta dedicada a una meta no puede tener apartados de metas
--     (su saldo ya cuenta completo): así nada se cuenta dos veces.
--   * Ritmo por quincena (D50): solo informativo; no resta del disponible.
--   * "Lo pienso 24 horas" (Módulo 8): opcional; solo marca la compra.
--   * "Ya lo compré": registra (o enlaza) el gasto, libera los apartados y
--     quita las cuentas dedicadas, en la misma operación.
--   * Cada quien maneja sus metas; las de las dos, cualquiera (D1, D27).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------

create table public.savings_goals (
  id                       uuid primary key default gen_random_uuid(),
  household_id             uuid not null references public.households (id),
  owner_id                 uuid not null,
  kind                     text not null check (kind in ('savings', 'purchase')),
  name                     text not null check (char_length(btrim(name)) between 1 and 60),
  description              text check (description is null or char_length(description) <= 500),
  target_amount            numeric(14, 2) not null check (target_amount > 0),
  target_date              date,
  priority                 text not null default 'medium' check (priority in ('high', 'medium', 'low')),
  status                   text not null default 'active'
                           check (status in ('active', 'paused', 'achieved', 'purchased', 'discarded')),
  payment_method           text check (payment_method in ('cash', 'card', 'msi', 'loan')),
  allows_financing         boolean not null default false,
  think_until              timestamptz,
  purchase_transaction_id  uuid,
  closed_at                timestamptz,
  created_by               uuid not null,
  updated_by               uuid not null,
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now(),
  version                  integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, purchase_transaction_id) references public.transactions (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  foreign key (household_id, updated_by) references public.household_members (household_id, id),
  check (kind = 'purchase' or (payment_method is null and not allows_financing and think_until is null)),
  check ((status = 'purchased') = (purchase_transaction_id is not null)),
  check ((status in ('achieved', 'purchased', 'discarded')) = (closed_at is not null))
);
create index savings_goals_household_idx on public.savings_goals (household_id, status);
create unique index savings_goals_purchase_tx_idx on public.savings_goals (purchase_transaction_id)
  where purchase_transaction_id is not null;
comment on table public.savings_goals is 'Metas de ahorro y compras futuras (Módulo 8). No mueven dinero.';
comment on column public.savings_goals.owner_id is 'Titular de una persona, o "Ahorro común" para una meta de las dos (D48).';
comment on column public.savings_goals.think_until is '"Lo pienso 24 horas": hasta cuándo se lo está pensando.';

create trigger set_updated_at before update on public.savings_goals for each row execute function private.set_updated_at();
create trigger audit after insert or update or delete on public.savings_goals for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.savings_goals for each row execute function private.broadcast_change();
alter table public.savings_goals enable row level security;
create policy savings_goals_select on public.savings_goals
  for select to authenticated using (private.is_active_member(household_id));
revoke all on public.savings_goals from public, anon, authenticated;
grant select on public.savings_goals to authenticated;

-- Apartados enlazados a una meta
alter table public.allocations add column savings_goal_id uuid;
alter table public.allocations
  add constraint allocations_goal_fk foreign key (household_id, savings_goal_id)
    references public.savings_goals (household_id, id),
  add constraint allocations_goal_purpose_check check (savings_goal_id is null or purpose = 'savings_goal');
create index allocations_goal_idx on public.allocations (savings_goal_id) where savings_goal_id is not null;

-- Cuentas de ahorro dedicadas a una meta (D49)
alter table public.accounts add column savings_goal_id uuid;
alter table public.accounts
  add constraint accounts_goal_fk foreign key (household_id, savings_goal_id)
    references public.savings_goals (household_id, id),
  add constraint accounts_goal_kind_check check (savings_goal_id is null or kind = 'savings');
create index accounts_goal_idx on public.accounts (savings_goal_id) where savings_goal_id is not null;

-- ---------------------------------------------------------------------
-- 2. Reglas
-- ---------------------------------------------------------------------

-- ¿Una cuenta de este titular puede ahorrar para la meta? (D48)
create function private.goal_accepts_owner(p_goal public.savings_goals, p_account_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_account_owner = p_goal.owner_id
      or exists (select 1 from public.economic_owners g
                 where g.id = p_goal.owner_id and g.kind = 'shared'
                   and exists (select 1 from public.economic_owners o
                               where o.id = p_account_owner and o.household_id = g.household_id
                                 and o.kind in ('member', 'shared')));
$$;

-- Apartados de meta: cuenta compatible, cuenta no dedicada, meta activa
-- al apartar o aumentar. Vale para cualquier camino (create/update).
create function private.check_allocation_goal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  g public.savings_goals;
  a public.accounts;
begin
  if new.savings_goal_id is null then return new; end if;
  if new.purpose <> 'savings_goal' then perform private.fail('invalid_input', 'purpose'); end if;
  if tg_op = 'UPDATE' and old.savings_goal_id is distinct from new.savings_goal_id then
    perform private.fail('invalid_input', 'savings_goal');
  end if;
  if new.released_at is not null then return new; end if;
  if tg_op = 'UPDATE' and new.amount <= old.amount and old.released_at is null then return new; end if;

  select * into g from public.savings_goals x where x.id = new.savings_goal_id and x.household_id = new.household_id;
  select * into a from public.accounts x where x.id = new.account_id;
  if g.status <> 'active' then perform private.fail('goal_state'); end if;
  if not private.goal_accepts_owner(g, a.owner_id) then perform private.fail('invalid_account', 'goal_owner'); end if;
  if a.savings_goal_id is not null then perform private.fail('account_dedicated'); end if;
  return new;
end;
$$;

create trigger check_allocation_goal
  before insert or update on public.allocations
  for each row execute function private.check_allocation_goal();

-- Lo ahorrado de una meta (D49).
create function private.goal_saved(p_goal_id uuid)
returns table (from_allocations numeric, from_accounts numeric)
language sql
stable
security definer
set search_path = ''
as $$
  select
    (select coalesce(sum(al.amount), 0)::numeric(14, 2) from public.allocations al
     where al.savings_goal_id = p_goal_id and al.released_at is null),
    (select coalesce(sum(private.balance_of(a.id)), 0)::numeric(14, 2) from public.accounts a
     where a.savings_goal_id = p_goal_id);
$$;

-- Ahorrado por titular (D48: cuánto lleva cada una).
create function private.goal_saved_by_owner(p_goal_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('owner_id', z.owner_id, 'amount', z.amount) order by z.owner_id), '[]'::jsonb)
  from (
    select y.owner_id, sum(y.amount)::numeric(14, 2) as amount
    from (
      select a.owner_id, al.amount from public.allocations al join public.accounts a on a.id = al.account_id
      where al.savings_goal_id = p_goal_id and al.released_at is null
      union all
      select a.owner_id, private.balance_of(a.id) from public.accounts a where a.savings_goal_id = p_goal_id
    ) y
    group by y.owner_id
  ) z;
$$;

-- Quincenas desde la actual hasta la de la fecha objetivo (incluidas).
create function private.fortnights_until(p_today date, p_target date)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case when p_target is null or p_target < p_today then null
    else ((extract(year from p_target)::int * 12 + extract(month from p_target)::int)
          - (extract(year from p_today)::int * 12 + extract(month from p_today)::int)) * 2
         + (case when extract(day from p_target) > 15 then 1 else 0 end)
         - (case when extract(day from p_today) > 15 then 1 else 0 end)
         + 1
  end;
$$;

-- Revisión INV-5
create function private.check_goal_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  -- a) apartado de meta en cuenta que la meta no acepta
  select 'INV-5a', al.id::text from public.allocations al
  join public.savings_goals g on g.id = al.savings_goal_id
  join public.accounts a on a.id = al.account_id
  where al.household_id = p_household_id and al.released_at is null
    and not private.goal_accepts_owner(g, a.owner_id)
  union all
  -- b) cuenta dedicada que no es de ahorro, de otra casa o de un titular que la meta no acepta
  select 'INV-5b', a.id::text from public.accounts a
  join public.savings_goals g on g.id = a.savings_goal_id
  where a.household_id = p_household_id
    and (a.kind <> 'savings' or g.household_id <> a.household_id or not private.goal_accepts_owner(g, a.owner_id))
  union all
  -- c) apartado de meta dentro de una cuenta dedicada (se contaría dos veces)
  select 'INV-5c', al.id::text from public.allocations al
  join public.accounts a on a.id = al.account_id
  where al.household_id = p_household_id and al.released_at is null
    and al.savings_goal_id is not null and a.savings_goal_id is not null
  union all
  -- d) comprada: solo compras, con un gasto real
  select 'INV-5d', g.id::text from public.savings_goals g
  where g.household_id = p_household_id and g.status = 'purchased'
    and (g.kind <> 'purchase'
         or not exists (select 1 from public.transactions t where t.id = g.purchase_transaction_id and t.type = 'expense'));
$$;

-- ---------------------------------------------------------------------
-- 3. Exportación personal con las metas (sección L)
-- ---------------------------------------------------------------------

alter function private.build_personal_export(uuid) rename to build_personal_export_4c;

create function private.savings_goals_export(p_member_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', g.id, 'kind', g.kind, 'name', g.name, 'description', g.description,
    'shared', o.kind = 'shared', 'target_amount', g.target_amount, 'target_date', g.target_date,
    'priority', g.priority, 'status', g.status, 'payment_method', g.payment_method,
    'saved', (select s.from_allocations + s.from_accounts from private.goal_saved(g.id) s),
    'purchase_transaction_id', g.purchase_transaction_id, 'created_at', g.created_at
  ) order by g.created_at), '[]'::jsonb)
  from public.savings_goals g
  join public.economic_owners o on o.id = g.owner_id
  where o.member_id = p_member_id
     or (o.kind = 'shared' and exists (select 1 from public.household_members m
                                       where m.id = p_member_id and m.household_id = g.household_id));
$$;

create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language sql
stable
security definer
set search_path = ''
as $$
  select x.data || jsonb_build_object('savings_goals', private.savings_goals_export(p_member_id)), x.paths
  from private.build_personal_export_4c(p_member_id) x;
$$;

-- ---------------------------------------------------------------------
-- 4. RPC
-- ---------------------------------------------------------------------

-- Valida los datos editables de una meta.
create function private.validate_goal(
  p_kind text, p_name text, p_description text, p_target_amount numeric, p_target_date date,
  p_priority text, p_payment_method text, p_allows_financing boolean, p_old_target_date date
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_kind is null or p_kind not in ('savings', 'purchase') then perform private.fail('invalid_input', 'kind'); end if;
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if char_length(p_description) > 500 then perform private.fail('invalid_input', 'description'); end if;
  if not private.valid_amount(p_target_amount) then perform private.fail('invalid_input', 'amount'); end if;
  if p_target_date is not null and p_target_date is distinct from p_old_target_date
     and (p_target_date < private.today_mx() or p_target_date > private.today_mx() + 3660) then
    perform private.fail('invalid_input', 'target_date');
  end if;
  if p_priority is null or p_priority not in ('high', 'medium', 'low') then perform private.fail('invalid_input', 'priority'); end if;
  if p_kind = 'savings' and (p_payment_method is not null or coalesce(p_allows_financing, false)) then
    perform private.fail('invalid_input', 'payment_method');
  end if;
  if p_payment_method is not null and p_payment_method not in ('cash', 'card', 'msi', 'loan') then
    perform private.fail('invalid_input', 'payment_method');
  end if;
end;
$$;

-- Carga una meta para cambiarla: existe en un espacio del que eres parte y
-- puedes actuar por su titular.
create function private.lock_goal(p_me public.household_members, p_goal_id uuid, p_expected_version integer)
returns public.savings_goals
language plpgsql
security definer
set search_path = ''
as $$
declare
  g public.savings_goals;
begin
  select * into g from public.savings_goals x where x.id = p_goal_id and x.household_id = p_me.household_id for update;
  if not found then perform private.fail('not_found'); end if;
  if not private.can_act_for_owner(g.household_id, p_me.id, g.owner_id) then perform private.fail('forbidden'); end if;
  if p_expected_version is not null and g.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', g.version)::text);
  end if;
  return g;
end;
$$;

-- Busca el espacio de una meta y exige ser parte de él.
create function private.goal_member(p_goal_id uuid)
returns public.household_members
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.savings_goals x where x.id = p_goal_id;
  if not found then perform private.fail('not_found'); end if;
  return private.require_active_member(v_household);
end;
$$;

-- Libera los apartados y quita las cuentas dedicadas de una meta.
create function private.release_goal_savings(p_me public.household_members, p_goal_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.allocations
  set released_at = now(), released_by = p_me.id, updated_by = p_me.id, version = version + 1
  where savings_goal_id = p_goal_id and released_at is null;
  get diagnostics v_count = row_count;
  update public.accounts set savings_goal_id = null, version = version + 1 where savings_goal_id = p_goal_id;
  return v_count;
end;
$$;

create function public.create_savings_goal(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_kind text,
  p_name text,
  p_target_amount numeric,
  p_target_date date default null,
  p_priority text default 'medium',
  p_payment_method text default null,
  p_allows_financing boolean default false,
  p_description text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_owner public.economic_owners;
  v_name text := btrim(coalesce(p_name, ''));
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_id uuid;
begin
  perform private.require_uid();
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_savings_goal', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'kind', p_kind, 'name', v_name,
    'target_amount', p_target_amount, 'target_date', p_target_date, 'priority', p_priority,
    'payment_method', p_payment_method, 'allows_financing', p_allows_financing, 'description', v_desc), p_household_id);
  if v_replay is not null then return v_replay; end if;

  select * into v_owner from public.economic_owners o where o.id = p_owner_id and o.household_id = p_household_id;
  if not found or v_owner.kind not in ('member', 'shared') then perform private.fail('not_found'); end if;
  if not private.can_act_for_owner(p_household_id, v_me.id, p_owner_id) then perform private.fail('forbidden'); end if;
  perform private.validate_goal(p_kind, v_name, v_desc, p_target_amount, p_target_date, p_priority,
                                p_payment_method, p_allows_financing, null);

  insert into public.savings_goals (household_id, owner_id, kind, name, description, target_amount, target_date,
                                    priority, payment_method, allows_financing, created_by, updated_by)
  values (p_household_id, p_owner_id, p_kind, v_name, v_desc, p_target_amount, p_target_date,
          p_priority, case when p_kind = 'purchase' then p_payment_method end,
          p_kind = 'purchase' and coalesce(p_allows_financing, false), v_me.id, v_me.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

-- El tipo y la dueña no cambian (lo ahorrado depende de ellos).
create function public.update_savings_goal(
  p_request_id uuid,
  p_goal_id uuid,
  p_expected_version integer,
  p_name text,
  p_target_amount numeric,
  p_target_date date default null,
  p_priority text default 'medium',
  p_payment_method text default null,
  p_allows_financing boolean default false,
  p_description text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  g public.savings_goals;
  v_name text := btrim(coalesce(p_name, ''));
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
begin
  v_me := private.goal_member(p_goal_id);
  v_replay := private.idem_begin(p_request_id, 'update_savings_goal', jsonb_build_object(
    'goal_id', p_goal_id, 'expected_version', p_expected_version, 'name', v_name, 'target_amount', p_target_amount,
    'target_date', p_target_date, 'priority', p_priority, 'payment_method', p_payment_method,
    'allows_financing', p_allows_financing, 'description', v_desc), v_me.household_id);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_goal(v_me, p_goal_id, p_expected_version);
  if g.status not in ('active', 'paused') then perform private.fail('goal_state'); end if;
  perform private.validate_goal(g.kind, v_name, v_desc, p_target_amount, p_target_date, p_priority,
                                p_payment_method, p_allows_financing, g.target_date);

  update public.savings_goals
  set name = v_name, description = v_desc, target_amount = p_target_amount, target_date = p_target_date,
      priority = p_priority, payment_method = case when g.kind = 'purchase' then p_payment_method end,
      allows_financing = g.kind = 'purchase' and coalesce(p_allows_financing, false),
      updated_by = v_me.id, version = version + 1
  where id = g.id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', g.id, 'version', g.version + 1));
end;
$$;

-- Pausar, reactivar, marcar cumplida o descartar. Al cerrarla (cumplida o
-- descartada) los apartados se liberan solo si se pide (nunca en silencio).
create function public.set_savings_goal_status(
  p_request_id uuid,
  p_goal_id uuid,
  p_expected_version integer,
  p_status text,
  p_release boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  g public.savings_goals;
  v_saved numeric;
  v_released integer := 0;
begin
  v_me := private.goal_member(p_goal_id);
  v_replay := private.idem_begin(p_request_id, 'set_savings_goal_status', jsonb_build_object(
    'goal_id', p_goal_id, 'expected_version', p_expected_version, 'status', p_status, 'release', p_release),
    v_me.household_id);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_goal(v_me, p_goal_id, p_expected_version);
  if p_status is null or p_status not in ('active', 'paused', 'achieved', 'discarded') then
    perform private.fail('invalid_input', 'status');
  end if;
  if g.status = 'purchased' or g.status = p_status then perform private.fail('goal_state'); end if;
  if p_status = 'paused' and g.status <> 'active' then perform private.fail('goal_state'); end if;
  if p_status = 'achieved' then
    select s.from_allocations + s.from_accounts into v_saved from private.goal_saved(g.id) s;
    if v_saved < g.target_amount then perform private.fail('goal_not_reached'); end if;
  end if;
  if coalesce(p_release, false) then
    if p_status not in ('achieved', 'discarded') then perform private.fail('invalid_input', 'release'); end if;
    v_released := private.release_goal_savings(v_me, g.id);
  end if;

  update public.savings_goals
  set status = p_status,
      closed_at = case when p_status in ('achieved', 'discarded') then now() end,
      think_until = null, updated_by = v_me.id, version = version + 1
  where id = g.id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', g.id, 'version', g.version + 1, 'released', v_released));
end;
$$;

-- "Lo pienso 24 horas" (true) o "ya lo decidí" (false). Solo compras activas.
create function public.set_goal_thinking(
  p_request_id uuid,
  p_goal_id uuid,
  p_expected_version integer,
  p_thinking boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  g public.savings_goals;
  v_until timestamptz;
begin
  v_me := private.goal_member(p_goal_id);
  v_replay := private.idem_begin(p_request_id, 'set_goal_thinking', jsonb_build_object(
    'goal_id', p_goal_id, 'expected_version', p_expected_version, 'thinking', p_thinking), v_me.household_id);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_goal(v_me, p_goal_id, p_expected_version);
  if g.kind <> 'purchase' or g.status <> 'active' then perform private.fail('goal_state'); end if;
  if p_thinking is null then perform private.fail('invalid_input', 'thinking'); end if;
  v_until := case when p_thinking then now() + interval '24 hours' end;

  update public.savings_goals set think_until = v_until, updated_by = v_me.id, version = version + 1 where id = g.id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', g.id, 'version', g.version + 1, 'think_until', v_until));
end;
$$;

-- Apartar para una meta: crea un apartado enlazado (mismas reglas de 2B).
create function public.allocate_to_goal(
  p_request_id uuid,
  p_goal_id uuid,
  p_account_id uuid,
  p_amount numeric
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  g public.savings_goals;
  a public.accounts;
  v_id uuid;
begin
  v_me := private.goal_member(p_goal_id);
  v_replay := private.idem_begin(p_request_id, 'allocate_to_goal', jsonb_build_object(
    'goal_id', p_goal_id, 'account_id', p_account_id, 'amount', p_amount), v_me.household_id);
  if v_replay is not null then return v_replay; end if;

  select * into g from public.savings_goals x where x.id = p_goal_id;
  select * into a from public.accounts x where x.id = p_account_id and x.household_id = g.household_id for update;
  if not found then perform private.fail('not_found'); end if;
  if a.kind not in ('cash', 'checking', 'savings') then perform private.fail('invalid_account', 'kind'); end if;
  if a.archived_at is not null then perform private.fail('account_archived'); end if;
  if not private.can_act_for_owner(g.household_id, v_me.id, a.owner_id) then perform private.fail('forbidden'); end if;
  if not private.valid_amount(p_amount) then perform private.fail('invalid_input', 'amount'); end if;
  perform private.check_allocation_room(a.id, null, p_amount);

  insert into public.allocations (household_id, account_id, title, purpose, amount, counts_as_available,
                                  created_by, updated_by, savings_goal_id)
  values (g.household_id, a.id, g.name, 'savings_goal', p_amount, false, v_me.id, v_me.id, g.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

-- Dedicar (o dejar de dedicar) una cuenta de ahorro completa a una meta (D49).
create function public.set_goal_account(
  p_request_id uuid,
  p_goal_id uuid,
  p_account_id uuid,
  p_dedicated boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  g public.savings_goals;
  a public.accounts;
begin
  v_me := private.goal_member(p_goal_id);
  v_replay := private.idem_begin(p_request_id, 'set_goal_account', jsonb_build_object(
    'goal_id', p_goal_id, 'account_id', p_account_id, 'dedicated', p_dedicated), v_me.household_id);
  if v_replay is not null then return v_replay; end if;

  select * into g from public.savings_goals x where x.id = p_goal_id for update;
  select * into a from public.accounts x where x.id = p_account_id and x.household_id = g.household_id for update;
  if not found then perform private.fail('not_found'); end if;
  if not private.can_act_for_owner(g.household_id, v_me.id, a.owner_id) then perform private.fail('forbidden'); end if;
  if p_dedicated is null then perform private.fail('invalid_input', 'dedicated'); end if;

  if p_dedicated then
    if g.status <> 'active' then perform private.fail('goal_state'); end if;
    if a.kind <> 'savings' then perform private.fail('invalid_account', 'kind'); end if;
    if a.archived_at is not null then perform private.fail('account_archived'); end if;
    if not private.goal_accepts_owner(g, a.owner_id) then perform private.fail('invalid_account', 'goal_owner'); end if;
    if a.savings_goal_id is not null then perform private.fail('account_dedicated'); end if;
    if exists (select 1 from public.allocations al
               where al.account_id = a.id and al.released_at is null and al.savings_goal_id is not null) then
      perform private.fail('account_dedicated', 'goal_allocations');
    end if;
    update public.accounts set savings_goal_id = g.id, version = version + 1 where id = a.id;
  else
    if a.savings_goal_id is distinct from g.id then perform private.fail('not_found'); end if;
    update public.accounts set savings_goal_id = null, version = version + 1 where id = a.id;
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('goal_id', g.id, 'account_id', a.id, 'dedicated', p_dedicated));
end;
$$;

-- "Ya lo compré": registra el gasto (o enlaza uno ya capturado), libera los
-- apartados y quita las cuentas dedicadas, todo junto.
create function public.purchase_savings_goal(
  p_request_id uuid,
  p_goal_id uuid,
  p_expected_version integer,
  p_transaction_id uuid default null,
  p_operation_date date default null,
  p_amount numeric default null,
  p_account_id uuid default null,
  p_category_id uuid default null,
  p_description text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  g public.savings_goals;
  t public.transactions;
  v_type text;
  v_tx uuid;
  v_desc text := nullif(btrim(coalesce(p_description, '')), '');
  v_released integer;
begin
  v_me := private.goal_member(p_goal_id);
  v_replay := private.idem_begin(p_request_id, 'purchase_savings_goal', jsonb_build_object(
    'goal_id', p_goal_id, 'expected_version', p_expected_version, 'transaction_id', p_transaction_id,
    'operation_date', p_operation_date, 'amount', p_amount, 'account_id', p_account_id,
    'category_id', p_category_id, 'description', v_desc), v_me.household_id);
  if v_replay is not null then return v_replay; end if;

  g := private.lock_goal(v_me, p_goal_id, p_expected_version);
  if g.kind <> 'purchase' or g.status not in ('active', 'paused', 'achieved') then perform private.fail('goal_state'); end if;

  if p_transaction_id is not null then
    select * into t from public.transactions x where x.id = p_transaction_id and x.household_id = g.household_id;
    if not found then perform private.fail('not_found'); end if;
    if t.type <> 'expense' or t.status <> 'posted' then perform private.fail('invalid_input', 'transaction'); end if;
    if exists (select 1 from public.savings_goals x where x.purchase_transaction_id = t.id) then
      perform private.fail('invalid_input', 'transaction');
    end if;
    if not private.can_edit_transaction(v_me.id, t) then perform private.fail('forbidden'); end if;
    v_tx := t.id;
  else
    if char_length(v_desc) > 120 then perform private.fail('invalid_input', 'text'); end if;
    v_type := private.prepare_capture(v_me, 'expense', p_amount, p_operation_date, p_account_id,
                                      null, p_category_id, null, true);
    insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                     description, recorded_by, updated_by, request_id)
    values (g.household_id, v_type, p_operation_date, p_amount, p_account_id, p_category_id,
            coalesce(v_desc, left(g.name, 120)), v_me.id, v_me.id, gen_random_uuid())
    returning id into v_tx;
    perform private.write_entries(v_tx);
  end if;

  v_released := private.release_goal_savings(v_me, g.id);
  update public.savings_goals
  set status = 'purchased', purchase_transaction_id = v_tx, closed_at = now(), think_until = null,
      updated_by = v_me.id, version = version + 1
  where id = g.id;

  return private.idem_finish(p_request_id, jsonb_build_object(
    'id', g.id, 'version', g.version + 1, 'transaction_id', v_tx, 'released', v_released));
end;
$$;

-- Resumen de una meta (lista y detalle). Todo lo calcula la base.
create function private.goal_summary(p_goal public.savings_goals, p_me uuid, p_today date)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with s as (select x.from_allocations, x.from_accounts, x.from_allocations + x.from_accounts as saved
             from private.goal_saved(p_goal.id) x),
       r as (select s.*, greatest(p_goal.target_amount - s.saved, 0)::numeric(14, 2) as remaining,
                    private.fortnights_until(p_today, p_goal.target_date) as n
             from s)
  select jsonb_build_object(
    'id', p_goal.id, 'version', p_goal.version, 'kind', p_goal.kind, 'name', p_goal.name,
    'description', p_goal.description, 'owner_id', p_goal.owner_id,
    'is_shared', (select o.kind = 'shared' from public.economic_owners o where o.id = p_goal.owner_id),
    'can_manage', private.can_act_for_owner(p_goal.household_id, p_me, p_goal.owner_id),
    'target_amount', p_goal.target_amount, 'target_date', p_goal.target_date, 'priority', p_goal.priority,
    'status', p_goal.status, 'payment_method', p_goal.payment_method, 'allows_financing', p_goal.allows_financing,
    'saved', r.saved::numeric(14, 2), 'saved_allocations', r.from_allocations, 'saved_accounts', r.from_accounts,
    'remaining', r.remaining,
    'percent', least(100, floor(r.saved * 100 / p_goal.target_amount))::integer,
    'reached', r.saved >= p_goal.target_amount,
    'fortnights_left', r.n,
    'per_fortnight', case when r.n is not null and r.remaining > 0 and p_goal.status = 'active'
                          then (ceil(r.remaining * 100 / r.n) / 100)::numeric(14, 2) end,
    'is_late', p_goal.target_date is not null and p_goal.target_date < p_today and r.remaining > 0
               and p_goal.status in ('active', 'paused'),
    'thinking', p_goal.think_until is not null and p_goal.think_until > now(),
    'think_until', p_goal.think_until,
    'think_done', p_goal.think_until is not null and p_goal.think_until <= now(),
    'by_owner', private.goal_saved_by_owner(p_goal.id),
    'purchase_transaction_id', p_goal.purchase_transaction_id,
    'closed_at', p_goal.closed_at, 'created_at', p_goal.created_at)
  from r;
$$;

create function public.goals_overview(p_household_id uuid)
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
  perform private.require_uid();
  v_me := private.require_active_member(p_household_id);
  return jsonb_build_object(
    'as_of', v_today,
    'goals', coalesce((select jsonb_agg(private.goal_summary(g, v_me.id, v_today)
                                        order by (g.status in ('active', 'paused')) desc,
                                                 case g.priority when 'high' then 1 when 'medium' then 2 else 3 end,
                                                 g.target_date nulls last, g.created_at)
                       from public.savings_goals g where g.household_id = p_household_id), '[]'::jsonb));
end;
$$;

create function public.goal_detail(p_goal_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  g public.savings_goals;
  v_today date := private.today_mx();
begin
  v_me := private.goal_member(p_goal_id);
  select * into g from public.savings_goals x where x.id = p_goal_id;
  return private.goal_summary(g, v_me.id, v_today) || jsonb_build_object(
    'as_of', v_today,
    'allocations', coalesce((select jsonb_agg(jsonb_build_object(
                      'id', al.id, 'account_id', al.account_id, 'amount', al.amount, 'version', al.version,
                      'released_at', al.released_at, 'created_at', al.created_at,
                      'can_manage', private.can_act_for_owner(g.household_id, v_me.id, a.owner_id))
                      order by al.released_at nulls first, al.created_at)
                    from public.allocations al join public.accounts a on a.id = al.account_id
                    where al.savings_goal_id = g.id), '[]'::jsonb),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object(
                   'account_id', a.id, 'balance', private.balance_of(a.id),
                   'can_manage', private.can_act_for_owner(g.household_id, v_me.id, a.owner_id))
                   order by a.name)
                 from public.accounts a where a.savings_goal_id = g.id), '[]'::jsonb));
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Seguridad: permisos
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
  public.goal_detail(uuid)
  to authenticated;

-- Auxiliares que evalúan las políticas RLS (se ejecutan como el usuario).
grant execute on function
  private.is_active_member(uuid),
  private.is_active_admin(uuid),
  private.shares_household_with(uuid),
  private.topic_household_id(text),
  private.attachment_household(text),
  private.can_read_exported_file(text)
  to authenticated;

