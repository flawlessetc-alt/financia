-- =====================================================================
-- FINANCIA · Fase 6B — Visitas al súper ligadas a su gasto
--
-- Una visita (shopping_trips) es de una persona (D51), con fecha, tienda y
-- productos comprados. NO tiene importe contable propio (E.11): el dinero
-- está en el gasto o los gastos enlazados (D53: uno o varios gastos por
-- visita; cada gasto en una sola visita). Los precios de los productos son
-- opcionales e informativos (D54): solo se compara la suma con los gastos
-- y se muestra la diferencia.
--
-- Cada producto de la visita suma a la existencia con un movimiento de
-- compra y saca de la lista de compras lo que estaba en ella.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------
create table public.shopping_trips (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  owner_id     uuid not null,
  trip_date    date not null,
  store        text check (store is null or char_length(store) between 1 and 80),
  notes        text check (notes is null or char_length(notes) <= 500),
  created_by   uuid not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id)
);
create index shopping_trips_owner_idx on public.shopping_trips (owner_id, trip_date desc);
comment on table public.shopping_trips is 'Visita al súper de una persona. Sin importe propio: el dinero está en los gastos enlazados (E.11, D53).';

create table public.shopping_trip_items (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  trip_id      uuid not null,
  item_id      uuid not null,
  quantity     numeric(12, 3) not null check (quantity > 0),
  price        numeric(14, 2) check (price is null or price >= 0),
  currency     char(3) not null default 'MXN' check (currency = 'MXN'),
  movement_id  uuid not null unique,
  created_at   timestamptz not null default clock_timestamp(),
  unique (household_id, id),
  unique (trip_id, item_id),
  foreign key (household_id, trip_id) references public.shopping_trips (household_id, id),
  foreign key (household_id, item_id) references public.pantry_items (household_id, id),
  foreign key (household_id, movement_id) references public.pantry_movements (household_id, id)
);
comment on table public.shopping_trip_items is 'Producto comprado en una visita: cantidad, precio opcional (D54) y su movimiento de compra.';
comment on column public.shopping_trip_items.price is 'Lo que costó el renglón completo. Solo informativo (D54).';

create table public.shopping_trip_transactions (
  id             uuid primary key default gen_random_uuid(),
  household_id   uuid not null references public.households (id),
  trip_id        uuid not null,
  transaction_id uuid not null unique,
  linked_by      uuid not null,
  created_at     timestamptz not null default now(),
  unique (trip_id, transaction_id),
  foreign key (household_id, trip_id) references public.shopping_trips (household_id, id),
  foreign key (household_id, transaction_id) references public.transactions (household_id, id),
  foreign key (household_id, linked_by) references public.household_members (household_id, id)
);
comment on table public.shopping_trip_transactions is 'Gastos enlazados a una visita. Cada gasto en una sola visita (D53, INV-6b).';

-- Lo de la lista de compras que ya entró en una visita.
alter table public.shopping_list_items add column trip_id uuid;
alter table public.shopping_list_items
  add constraint shopping_list_items_trip_fk foreign key (household_id, trip_id) references public.shopping_trips (household_id, id),
  add constraint shopping_list_items_trip_bought check (trip_id is null or status = 'bought');
comment on column public.shopping_list_items.trip_id is 'Visita en la que se compró; ya no se muestra en la lista.';

do $$
declare t text;
begin
  foreach t in array array['shopping_trips', 'shopping_trip_items', 'shopping_trip_transactions'] loop
    execute format('create trigger audit after insert or update or delete on public.%I for each row execute function private.audit_row()', t);
    execute format('create trigger broadcast after insert or update or delete on public.%I for each row execute function private.broadcast_change()', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (private.is_active_member(household_id))', t || '_select', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
create trigger set_updated_at before update on public.shopping_trips
  for each row execute function private.set_updated_at();

-- ---------------------------------------------------------------------
-- 2. Corregir un gasto reemplazándolo (2D) mueve su enlace al gasto nuevo,
--    si sigue siendo un gasto de la misma persona. Anularlo no lo mueve.
-- ---------------------------------------------------------------------
create function private.follow_replaced_transaction()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.shopping_trip_transactions l
  set transaction_id = new.id
  from public.shopping_trips t, public.accounts a
  where l.transaction_id = new.replaces_transaction_id
    and t.id = l.trip_id
    and a.id = new.account_id and a.owner_id = t.owner_id
    and new.type = 'expense' and new.status = 'posted';
  return null;
end;
$$;

create trigger follow_replaced_transaction after insert on public.transactions
  for each row when (new.replaces_transaction_id is not null)
  execute function private.follow_replaced_transaction();

-- ---------------------------------------------------------------------
-- 3. Auxiliares
-- ---------------------------------------------------------------------

-- Una visita del espacio, bloqueada, de la persona que actúa.
create function private.lock_shopping_trip(p_member public.household_members, p_trip_id uuid)
returns public.shopping_trips
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.shopping_trips;
begin
  select * into v from public.shopping_trips t where t.id = p_trip_id and t.household_id = p_member.household_id for update;
  if not found then perform private.fail('not_found'); end if;
  perform private.require_own_pantry(p_member.household_id, p_member, v.owner_id);
  return v;
end;
$$;

create function private.valid_trip_date(p_date date)
returns boolean
language sql
stable
set search_path = ''
as $$
  select p_date is not null and p_date >= date '2000-01-01' and p_date <= private.today_mx();
$$;

-- Agrega los productos a una visita: valida, crea productos nuevos si hace
-- falta, registra la compra y saca de la lista lo que estaba en ella.
-- p_lines: [{item_id | new_item: {name, category_id, unit}, quantity, price?}]
create function private.add_trip_lines(p_me public.household_members, p_trip public.shopping_trips, p_lines jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  l jsonb;
  v_item public.pantry_items;
  v_item_id uuid;
  v_new jsonb;
  v_name text;
  v_qty numeric;
  v_price numeric;
  v_mov uuid;
  v_list uuid;
  v_note text := left('Visita al súper' || coalesce(' · ' || p_trip.store, ''), 200);
  v_count integer := 0;
begin
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) > 100 then
    perform private.fail('invalid_input', 'lines');
  end if;
  for l in select x from jsonb_array_elements(p_lines) x loop
    if jsonb_typeof(l) <> 'object' then perform private.fail('invalid_input', 'lines'); end if;
    begin
      v_qty := (l ->> 'quantity')::numeric;
      v_price := (l ->> 'price')::numeric;
    exception when others then
      perform private.fail('invalid_input', 'quantity');
    end;
    if not private.valid_quantity(v_qty) then perform private.fail('invalid_input', 'quantity'); end if;
    if v_price is not null and (v_price < 0 or v_price <> round(v_price, 2) or v_price > 999999999999.99) then
      perform private.fail('invalid_input', 'price');
    end if;

    v_new := l -> 'new_item';
    if (l ? 'item_id' and l ->> 'item_id' is not null) = (v_new is not null and jsonb_typeof(v_new) = 'object') then
      perform private.fail('invalid_input', 'item');
    end if;
    if v_new is null or jsonb_typeof(v_new) <> 'object' then
      begin
        v_item_id := (l ->> 'item_id')::uuid;
      exception when others then
        perform private.fail('invalid_input', 'item');
      end;
      v_item := private.lock_pantry_item(p_me, v_item_id);
      if v_item.owner_id <> p_trip.owner_id or v_item.archived_at is not null then perform private.fail('invalid_input', 'item'); end if;
    else
      v_name := btrim(coalesce(v_new ->> 'name', ''));
      begin
        v_item_id := (v_new ->> 'category_id')::uuid;
      exception when others then
        perform private.fail('invalid_input', 'category');
      end;
      perform private.validate_pantry_item(p_trip.household_id, v_name, v_item_id, v_new ->> 'unit', null, null);
      if exists (select 1 from public.pantry_items i where i.owner_id = p_trip.owner_id and i.archived_at is null
                 and lower(btrim(i.name)) = lower(v_name)) then
        perform private.fail('duplicate_name');
      end if;
      insert into public.pantry_items (household_id, owner_id, category_id, name, unit, created_by)
      values (p_trip.household_id, p_trip.owner_id, v_item_id, v_name, v_new ->> 'unit', p_me.id)
      returning * into v_item;
    end if;
    if exists (select 1 from public.shopping_trip_items x where x.trip_id = p_trip.id and x.item_id = v_item.id) then
      perform private.fail('invalid_input', 'duplicate');
    end if;

    insert into public.pantry_movements (household_id, item_id, kind, quantity, occurred_on, note, created_by)
    values (p_trip.household_id, v_item.id, 'purchase', v_qty, p_trip.trip_date, v_note, p_me.id)
    returning id into v_mov;
    insert into public.shopping_trip_items (household_id, trip_id, item_id, quantity, price, movement_id)
    values (p_trip.household_id, p_trip.id, v_item.id, v_qty, v_price, v_mov);

    -- Lo que estaba en la lista (pendiente o ya tachado) queda comprado en esta visita.
    select l2.id into v_list from public.shopping_lists l2 where l2.owner_id = p_trip.owner_id and l2.status = 'open';
    update public.shopping_list_items s
    set status = 'bought', bought_at = coalesce(s.bought_at, now()), trip_id = p_trip.id, version = s.version + 1
    where s.list_id = v_list and s.item_id = v_item.id and s.trip_id is null;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- Renglones de texto libre de la lista que se tacharon y se llevan a la visita.
create function private.attach_list_entries(p_trip public.shopping_trips, p_entry_ids uuid[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  foreach v_id in array coalesce(p_entry_ids, '{}') loop
    update public.shopping_list_items s
    set status = 'bought', bought_at = coalesce(s.bought_at, now()), trip_id = p_trip.id, version = s.version + 1
    from public.shopping_lists l
    where s.id = v_id and l.id = s.list_id and l.owner_id = p_trip.owner_id and l.status = 'open' and s.trip_id is null;
    if not found then perform private.fail('invalid_input', 'list_entry'); end if;
  end loop;
end;
$$;

-- Un gasto que se puede enlazar a la visita: gasto registrado (no anulado)
-- de una cuenta de la misma persona, y en ninguna otra visita.
create function private.link_trip_transaction(p_me public.household_members, p_trip public.shopping_trips, p_transaction_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  t public.transactions;
begin
  select * into t from public.transactions x where x.id = p_transaction_id and x.household_id = p_trip.household_id for update;
  if not found then perform private.fail('not_found'); end if;
  if t.type <> 'expense' or t.status <> 'posted'
     or not exists (select 1 from public.accounts a where a.id = t.account_id and a.owner_id = p_trip.owner_id) then
    perform private.fail('expense_not_eligible');
  end if;
  if exists (select 1 from public.shopping_trip_transactions l where l.transaction_id = t.id) then
    perform private.fail('expense_in_trip');
  end if;
  insert into public.shopping_trip_transactions (household_id, trip_id, transaction_id, linked_by)
  values (p_trip.household_id, p_trip.id, t.id, p_me.id);
end;
$$;

-- Resumen de una visita: lo anotado contra lo gastado (D54, informativo).
create function private.trip_summary(p_trip public.shopping_trips)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with lines as (
    select count(*) as n, count(x.price) as priced, coalesce(sum(x.price), 0)::numeric(14, 2) as priced_total
    from public.shopping_trip_items x where x.trip_id = p_trip.id
  ), links as (
    select count(*) as n,
           count(*) filter (where t.status = 'void') as void_n,
           coalesce(sum(t.amount) filter (where t.status = 'posted'), 0)::numeric(14, 2) as expenses_total
    from public.shopping_trip_transactions l join public.transactions t on t.id = l.transaction_id
    where l.trip_id = p_trip.id
  )
  select jsonb_build_object(
    'id', p_trip.id, 'version', p_trip.version, 'owner_id', p_trip.owner_id, 'trip_date', p_trip.trip_date,
    'store', p_trip.store, 'notes', p_trip.notes,
    'lines_count', lines.n, 'priced_lines', lines.priced, 'unpriced_lines', lines.n - lines.priced,
    'priced_total', lines.priced_total,
    'expenses_count', links.n - links.void_n, 'void_expenses', links.void_n, 'expenses_total', links.expenses_total,
    'expense_status', case when links.n = 0 then 'none' when links.void_n > 0 then 'void' else 'ok' end,
    'difference', case when lines.priced > 0 and links.n - links.void_n > 0
                       then (links.expenses_total - lines.priced_total)::numeric(14, 2) end)
  from lines, links;
$$;

-- Invariantes de la despensa, ahora con visitas.
create or replace function private.check_pantry_invariants(p_household_id uuid)
returns table (code text, detail text)
language sql
stable
security definer
set search_path = ''
as $$
  select 'INV-6a', 'existencia negativa: ' || i.id
  from public.pantry_items i
  where i.household_id = p_household_id and private.pantry_stock(i.id) < 0
  union all
  select 'INV-6c', 'producto de un titular que no es persona: ' || i.id
  from public.pantry_items i join public.economic_owners o on o.id = i.owner_id
  where i.household_id = p_household_id and o.kind <> 'member'
  union all
  select 'INV-6d', 'renglón de lista con producto de otra persona: ' || s.id
  from public.shopping_list_items s
  join public.shopping_lists l on l.id = s.list_id
  join public.pantry_items i on i.id = s.item_id
  where s.household_id = p_household_id and i.owner_id <> l.owner_id
  union all
  select 'INV-6b', 'gasto en más de una visita: ' || l.transaction_id
  from public.shopping_trip_transactions l
  where l.household_id = p_household_id
  group by l.transaction_id having count(*) > 1
  union all
  select 'INV-6e', 'gasto enlazado que no es de la persona de la visita: ' || l.transaction_id
  from public.shopping_trip_transactions l
  join public.shopping_trips t on t.id = l.trip_id
  join public.transactions x on x.id = l.transaction_id
  join public.accounts a on a.id = x.account_id
  where l.household_id = p_household_id and (a.owner_id <> t.owner_id or x.type <> 'expense')
  union all
  select 'INV-6f', 'producto de la visita sin su compra: ' || x.id
  from public.shopping_trip_items x
  join public.shopping_trips t on t.id = x.trip_id
  left join public.pantry_movements m on m.id = x.movement_id
  join public.pantry_items i on i.id = x.item_id
  where x.household_id = p_household_id
    and (m.id is null or m.kind <> 'purchase' or m.quantity <> x.quantity or m.item_id <> x.item_id
         or m.occurred_on <> t.trip_date or i.owner_id <> t.owner_id);
$$;

-- Exportación personal: la despensa ahora incluye las visitas.
create or replace function private.pantry_export(p_member_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'items', coalesce((select jsonb_agg(jsonb_build_object(
        'id', i.id, 'name', i.name, 'unit', i.unit, 'min_quantity', i.min_quantity,
        'category', (select c.name from public.pantry_categories c where c.id = i.category_id),
        'stock', private.pantry_stock(i.id), 'archived', i.archived_at is not null,
        'movements', (select coalesce(jsonb_agg(jsonb_build_object('kind', m.kind, 'quantity', m.quantity,
                        'occurred_on', m.occurred_on, 'note', m.note) order by m.occurred_on, m.created_at), '[]'::jsonb)
                      from public.pantry_movements m where m.item_id = i.id)) order by i.name)
      from public.pantry_items i join public.economic_owners o on o.id = i.owner_id
      where o.member_id = p_member_id), '[]'::jsonb),
    'shopping_list', coalesce((select jsonb_agg(jsonb_build_object(
        'item_id', s.item_id, 'text', s.free_text, 'quantity', s.quantity, 'status', s.status) order by s.created_at)
      from public.shopping_list_items s join public.shopping_lists l on l.id = s.list_id
      join public.economic_owners o on o.id = l.owner_id
      where o.member_id = p_member_id and l.status = 'open' and s.trip_id is null), '[]'::jsonb),
    'shopping_trips', coalesce((select jsonb_agg(jsonb_build_object(
        'trip_date', t.trip_date, 'store', t.store, 'notes', t.notes,
        'lines', (select coalesce(jsonb_agg(jsonb_build_object('name', i.name, 'quantity', x.quantity, 'unit', i.unit,
                    'price', x.price) order by x.created_at), '[]'::jsonb)
                  from public.shopping_trip_items x join public.pantry_items i on i.id = x.item_id where x.trip_id = t.id),
        'expense_ids', (select coalesce(jsonb_agg(l.transaction_id order by l.created_at), '[]'::jsonb)
                        from public.shopping_trip_transactions l where l.trip_id = t.id)) order by t.trip_date, t.created_at)
      from public.shopping_trips t join public.economic_owners o on o.id = t.owner_id
      where o.member_id = p_member_id), '[]'::jsonb));
$$;

-- ---------------------------------------------------------------------
-- 4. RPC: visitas
-- ---------------------------------------------------------------------

-- Registra una visita con sus productos. Con p_payments, en la misma
-- operación captura el gasto o los gastos (reglas de la Fase 2) y los enlaza:
-- [{account_id, amount, category_id, description?}]
create function public.create_shopping_trip(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_trip_date date,
  p_store text default null,
  p_notes text default null,
  p_lines jsonb default '[]'::jsonb,
  p_payments jsonb default '[]'::jsonb,
  p_list_entry_ids uuid[] default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_store text := nullif(btrim(coalesce(p_store, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_trip public.shopping_trips;
  p jsonb;
  v_amount numeric;
  v_account uuid;
  v_category uuid;
  v_desc text;
  v_type text;
  v_tx uuid;
  v_txs uuid[] := '{}';
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_shopping_trip', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'trip_date', p_trip_date, 'store', v_store,
    'notes', v_notes, 'lines', p_lines, 'payments', p_payments, 'list_entry_ids', p_list_entry_ids), p_household_id);
  if v_replay is not null then return v_replay; end if;

  perform private.require_own_pantry(p_household_id, v_me, p_owner_id);
  if not private.valid_trip_date(p_trip_date) then perform private.fail('invalid_input', 'trip_date'); end if;
  if char_length(v_store) > 80 then perform private.fail('invalid_input', 'store'); end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;
  if p_payments is null or jsonb_typeof(p_payments) <> 'array' or jsonb_array_length(p_payments) > 5 then
    perform private.fail('invalid_input', 'payments');
  end if;
  if coalesce(jsonb_array_length(p_lines), 0) = 0 and jsonb_array_length(p_payments) = 0 then
    perform private.fail('invalid_input', 'lines');
  end if;

  insert into public.shopping_trips (household_id, owner_id, trip_date, store, notes, created_by)
  values (p_household_id, p_owner_id, p_trip_date, v_store, v_notes, v_me.id)
  returning * into v_trip;

  perform private.add_trip_lines(v_me, v_trip, coalesce(p_lines, '[]'::jsonb));
  perform private.attach_list_entries(v_trip, p_list_entry_ids);

  for p in select x from jsonb_array_elements(p_payments) x loop
    begin
      v_amount := (p ->> 'amount')::numeric;
      v_account := (p ->> 'account_id')::uuid;
      v_category := (p ->> 'category_id')::uuid;
    exception when others then
      perform private.fail('invalid_input', 'payments');
    end;
    v_desc := nullif(btrim(coalesce(p ->> 'description', '')), '');
    if char_length(v_desc) > 120 then perform private.fail('invalid_input', 'text'); end if;
    if not exists (select 1 from public.accounts a where a.id = v_account and a.household_id = p_household_id and a.owner_id = p_owner_id) then
      perform private.fail('expense_not_eligible');
    end if;
    v_type := private.prepare_capture(v_me, 'expense', v_amount, p_trip_date, v_account, null, v_category, null, true);
    insert into public.transactions (household_id, type, operation_date, amount, account_id, category_id,
                                     description, recorded_by, updated_by, request_id)
    values (p_household_id, v_type, p_trip_date, v_amount, v_account, v_category,
            coalesce(v_desc, left('Súper' || coalesce(' · ' || v_store, ''), 120)), v_me.id, v_me.id, gen_random_uuid())
    returning id into v_tx;
    perform private.write_entries(v_tx);
    perform private.link_trip_transaction(v_me, v_trip, v_tx);
    v_txs := v_txs || v_tx;
  end loop;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_trip.id, 'version', 1, 'transaction_ids', to_jsonb(v_txs)));
end;
$$;

-- Fecha, tienda y notas. Cambiar la fecha mueve la fecha de sus compras.
create function public.update_shopping_trip(p_request_id uuid, p_trip_id uuid, p_expected_version integer,
                                            p_trip_date date, p_store text default null, p_notes text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v public.shopping_trips;
  v_store text := nullif(btrim(coalesce(p_store, '')), '');
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
begin
  perform private.require_uid();
  select t.household_id into v_household from public.shopping_trips t where t.id = p_trip_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'update_shopping_trip', jsonb_build_object(
    'trip_id', p_trip_id, 'expected_version', p_expected_version, 'trip_date', p_trip_date,
    'store', v_store, 'notes', v_notes), v_household);
  if v_replay is not null then return v_replay; end if;

  v := private.lock_shopping_trip(v_me, p_trip_id);
  if v.version <> p_expected_version then perform private.fail('conflict'); end if;
  if not private.valid_trip_date(p_trip_date) then perform private.fail('invalid_input', 'trip_date'); end if;
  if char_length(v_store) > 80 then perform private.fail('invalid_input', 'store'); end if;
  if char_length(v_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;

  update public.shopping_trips set trip_date = p_trip_date, store = v_store, notes = v_notes, version = version + 1
  where id = v.id;
  if p_trip_date <> v.trip_date then
    update public.pantry_movements m set occurred_on = p_trip_date
    from public.shopping_trip_items x where x.trip_id = v.id and m.id = x.movement_id;
  end if;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v.id, 'version', v.version + 1));
end;
$$;

-- Agregar productos a una visita ya registrada.
create function public.add_shopping_trip_items(p_request_id uuid, p_trip_id uuid, p_lines jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v public.shopping_trips;
  v_n integer;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.shopping_trips t where t.id = p_trip_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'add_shopping_trip_items', jsonb_build_object(
    'trip_id', p_trip_id, 'lines', p_lines), v_household);
  if v_replay is not null then return v_replay; end if;

  v := private.lock_shopping_trip(v_me, p_trip_id);
  if coalesce(jsonb_array_length(p_lines), 0) = 0 then perform private.fail('invalid_input', 'lines'); end if;
  v_n := private.add_trip_lines(v_me, v, p_lines);
  update public.shopping_trips set version = version + 1 where id = v.id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v.id, 'version', v.version + 1, 'added', v_n));
end;
$$;

-- Quitar un producto mal anotado: se borra su compra (si la existencia no
-- queda en negativo). Queda en auditoría.
create function public.remove_shopping_trip_item(p_request_id uuid, p_line_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  x public.shopping_trip_items;
  v public.shopping_trips;
begin
  perform private.require_uid();
  select l.household_id into v_household from public.shopping_trip_items l where l.id = p_line_id;
  if not found then
    select r.household_id into v_household from public.operation_requests r
    where r.request_id = p_request_id and r.actor_user_id = auth.uid();
    if not found then perform private.fail('not_found'); end if;
  end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'remove_shopping_trip_item', jsonb_build_object('line_id', p_line_id), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into x from public.shopping_trip_items l where l.id = p_line_id and l.household_id = v_household;
  if not found then perform private.fail('not_found'); end if;
  v := private.lock_shopping_trip(v_me, x.trip_id);
  perform private.lock_pantry_item(v_me, x.item_id);
  if private.pantry_stock(x.item_id) - x.quantity < 0 then perform private.fail('stock_would_be_negative'); end if;

  delete from public.shopping_trip_items where id = x.id;
  delete from public.pantry_movements where id = x.movement_id;
  -- Lo que salió de la lista por este producto vuelve a quedar tachado, sin visita.
  update public.shopping_list_items s set trip_id = null, version = s.version + 1
  where s.trip_id = v.id and s.item_id = x.item_id;
  update public.shopping_trips set version = version + 1 where id = v.id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', x.id, 'trip_id', v.id, 'version', v.version + 1));
end;
$$;

-- Enlazar a un gasto que ya se capturó.
create function public.link_shopping_trip_expense(p_request_id uuid, p_trip_id uuid, p_transaction_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v public.shopping_trips;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.shopping_trips t where t.id = p_trip_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'link_shopping_trip_expense', jsonb_build_object(
    'trip_id', p_trip_id, 'transaction_id', p_transaction_id), v_household);
  if v_replay is not null then return v_replay; end if;

  v := private.lock_shopping_trip(v_me, p_trip_id);
  perform private.link_trip_transaction(v_me, v, p_transaction_id);
  update public.shopping_trips set version = version + 1 where id = v.id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v.id, 'version', v.version + 1));
end;
$$;

-- Quitar el enlace (el gasto no cambia).
create function public.unlink_shopping_trip_expense(p_request_id uuid, p_trip_id uuid, p_transaction_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v public.shopping_trips;
begin
  perform private.require_uid();
  select t.household_id into v_household from public.shopping_trips t where t.id = p_trip_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'unlink_shopping_trip_expense', jsonb_build_object(
    'trip_id', p_trip_id, 'transaction_id', p_transaction_id), v_household);
  if v_replay is not null then return v_replay; end if;

  v := private.lock_shopping_trip(v_me, p_trip_id);
  delete from public.shopping_trip_transactions l where l.trip_id = v.id and l.transaction_id = p_transaction_id;
  if not found then perform private.fail('not_found'); end if;
  update public.shopping_trips set version = version + 1 where id = v.id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v.id, 'version', v.version + 1));
end;
$$;

-- Lista de visitas de una persona (las dos personas las ven).
create function public.shopping_trips(p_household_id uuid, p_owner_id uuid, p_limit integer default 100)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  o public.economic_owners;
begin
  v_me := private.require_active_member(p_household_id);
  select * into o from public.economic_owners x where x.id = p_owner_id and x.household_id = p_household_id and x.kind = 'member';
  if not found then perform private.fail('not_found'); end if;
  return jsonb_build_object(
    'owner_id', o.id,
    'can_manage', o.member_id = v_me.id,
    'trips', (select coalesce(jsonb_agg(private.trip_summary(t) order by t.trip_date desc, t.created_at desc), '[]'::jsonb)
              from (select * from public.shopping_trips t where t.owner_id = o.id
                    order by t.trip_date desc, t.created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) t));
end;
$$;

create function public.shopping_trip_detail(p_trip_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  t public.shopping_trips;
begin
  perform private.require_uid();
  select * into t from public.shopping_trips x where x.id = p_trip_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(t.household_id);
  return private.trip_summary(t) || jsonb_build_object(
    'can_manage', exists (select 1 from public.economic_owners o where o.id = t.owner_id and o.member_id = v_me.id),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', x.id, 'item_id', x.item_id, 'name', i.name, 'unit', i.unit, 'quantity', x.quantity,
                'price', x.price, 'stock', private.pantry_stock(i.id)) order by x.created_at), '[]'::jsonb)
              from public.shopping_trip_items x join public.pantry_items i on i.id = x.item_id where x.trip_id = t.id),
    'expenses', (select coalesce(jsonb_agg(jsonb_build_object(
                   'transaction_id', x.id, 'operation_date', x.operation_date, 'amount', x.amount,
                   'account_id', x.account_id, 'category_id', x.category_id, 'description', x.description,
                   'status', x.status,
                   'replacement_id', (select r.id from public.transactions r where r.replaces_transaction_id = x.id
                                      and r.status = 'posted' limit 1))
                   order by x.operation_date, l.created_at), '[]'::jsonb)
                 from public.shopping_trip_transactions l join public.transactions x on x.id = l.transaction_id
                 where l.trip_id = t.id));
end;
$$;

-- Gastos de la persona que todavía no están en ninguna visita, cerca de la
-- fecha de la visita (±45 días), los más cercanos primero.
create function public.linkable_trip_expenses(p_trip_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  t public.shopping_trips;
begin
  perform private.require_uid();
  select * into t from public.shopping_trips x where x.id = p_trip_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(t.household_id);
  return (select coalesce(jsonb_agg(jsonb_build_object(
            'transaction_id', x.id, 'operation_date', x.operation_date, 'amount', x.amount,
            'account_id', x.account_id, 'category_id', x.category_id, 'description', x.description)
            order by abs(x.operation_date - t.trip_date), x.operation_date desc, x.created_at desc), '[]'::jsonb)
          from (select x.* from public.transactions x join public.accounts a on a.id = x.account_id
                where x.household_id = t.household_id and x.type = 'expense' and x.status = 'posted'
                  and a.owner_id = t.owner_id
                  and x.operation_date between t.trip_date - 45 and t.trip_date + 45
                  and not exists (select 1 from public.shopping_trip_transactions l where l.transaction_id = x.id)
                order by abs(x.operation_date - t.trip_date), x.operation_date desc limit 30) x);
end;
$$;

-- ---------------------------------------------------------------------
-- 5. La lista de compras ya no muestra lo que entró en una visita, y el
--    historial del producto dice de qué visita vino cada compra.
-- ---------------------------------------------------------------------
create or replace function public.shopping_list(p_household_id uuid, p_owner_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  o public.economic_owners;
  v_list uuid;
begin
  v_me := private.require_active_member(p_household_id);
  select * into o from public.economic_owners x where x.id = p_owner_id and x.household_id = p_household_id and x.kind = 'member';
  if not found then perform private.fail('not_found'); end if;
  select l.id into v_list from public.shopping_lists l where l.owner_id = o.id and l.status = 'open';
  return jsonb_build_object(
    'owner_id', o.id,
    'list_id', v_list,
    'can_manage', o.member_id = v_me.id,
    'entries', (select coalesce(jsonb_agg(jsonb_build_object(
                  'id', s.id, 'version', s.version, 'item_id', s.item_id, 'text', s.free_text,
                  'name', coalesce(i.name, s.free_text), 'unit', i.unit, 'quantity', s.quantity,
                  'stock', case when i.id is not null then private.pantry_stock(i.id) end,
                  'category_id', i.category_id, 'status', s.status, 'bought_at', s.bought_at)
                  order by s.status desc, lower(coalesce(i.name, s.free_text))), '[]'::jsonb)
                from public.shopping_list_items s left join public.pantry_items i on i.id = s.item_id
                where s.list_id = v_list and s.trip_id is null),
    'suggestions', (select coalesce(jsonb_agg(jsonb_build_object(
                      'item_id', i.id, 'name', i.name, 'unit', i.unit, 'stock', private.pantry_stock(i.id),
                      'min_quantity', i.min_quantity,
                      'missing', (i.min_quantity - private.pantry_stock(i.id))::numeric(12, 3))
                      order by lower(i.name)), '[]'::jsonb)
                    from public.pantry_items i
                    where i.owner_id = o.id and i.archived_at is null and i.min_quantity is not null
                      and private.pantry_stock(i.id) < i.min_quantity
                      and not exists (select 1 from public.shopping_list_items s
                                      where s.list_id = v_list and s.item_id = i.id and s.status = 'pending')));
end;
$$;

create or replace function public.pantry_item_detail(p_item_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  i public.pantry_items;
begin
  perform private.require_uid();
  select * into i from public.pantry_items x where x.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(i.household_id);
  return private.pantry_item_json(i, private.pantry_stock(i.id)) || jsonb_build_object(
    'can_manage', exists (select 1 from public.economic_owners o where o.id = i.owner_id and o.member_id = v_me.id),
    'category_name', (select c.name from public.pantry_categories c where c.id = i.category_id),
    'movements', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', m.id, 'kind', m.kind, 'quantity', m.quantity, 'occurred_on', m.occurred_on, 'note', m.note,
                    'created_at', m.created_at, 'balance', m.balance, 'trip_id', m.trip_id, 'price', m.price)
                    order by m.occurred_on desc, m.created_at desc, m.id desc), '[]'::jsonb)
                  from (select x.*, sum(x.quantity) over (order by x.occurred_on, x.created_at, x.id) as balance,
                               ti.trip_id, ti.price
                        from public.pantry_movements x
                        left join public.shopping_trip_items ti on ti.movement_id = x.id
                        where x.item_id = i.id) m));
end;
$$;

-- ---------------------------------------------------------------------
-- 6. Seguridad: permisos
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
  public.linkable_trip_expenses(uuid)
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

