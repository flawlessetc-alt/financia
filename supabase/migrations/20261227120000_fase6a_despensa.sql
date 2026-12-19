-- =====================================================================
-- FINANCIA · Entrega 6A: inventario de despensa y lista de compras
--
--   * pantry_categories: categorías de productos por espacio (con valores
--     iniciales), como las categorías de gastos.
--   * pantry_items: productos de cada persona (D51) con unidad y mínimo (D52).
--   * pantry_movements: compra, consumo, ajuste y desperdicio. La existencia
--     es la suma de movimientos (nunca se guarda a mano) y no baja de cero.
--   * shopping_lists / shopping_list_items: una lista abierta por persona.
--   La despensa no mueve dinero: no toca el libro ni el disponible.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------
create table public.pantry_categories (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  name         text not null check (char_length(btrim(name)) between 1 and 60),
  archived_at  timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id)
);
create unique index pantry_categories_name_uidx on public.pantry_categories (household_id, lower(btrim(name))) where archived_at is null;
comment on table public.pantry_categories is 'Categorías de productos de la despensa (6A), compartidas por el espacio.';

create table public.pantry_items (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  owner_id     uuid not null,
  category_id  uuid not null,
  name         text not null check (char_length(btrim(name)) between 1 and 80),
  unit         text not null check (unit in ('piece', 'kg', 'g', 'l', 'ml', 'package')),
  min_quantity numeric(12, 3) check (min_quantity is null or min_quantity >= 0),
  notes        text check (notes is null or char_length(notes) <= 500),
  archived_at  timestamptz,
  created_by   uuid not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, category_id) references public.pantry_categories (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id)
);
create unique index pantry_items_name_uidx on public.pantry_items (owner_id, lower(btrim(name))) where archived_at is null;
create index pantry_items_owner_idx on public.pantry_items (household_id, owner_id);
comment on table public.pantry_items is 'Productos de la despensa de una persona (D51), con unidad y mínimo opcional (D52).';

create table public.pantry_movements (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  item_id      uuid not null,
  kind         text not null check (kind in ('purchase', 'consumption', 'adjustment', 'waste')),
  quantity     numeric(12, 3) not null check (quantity <> 0),
  occurred_on  date not null,
  note         text check (note is null or char_length(note) <= 200),
  created_by   uuid not null,
  created_at   timestamptz not null default clock_timestamp(),  -- orden real aun dentro de una operación
  unique (household_id, id),
  foreign key (household_id, item_id) references public.pantry_items (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  check ((kind = 'purchase' and quantity > 0) or (kind in ('consumption', 'waste') and quantity < 0) or kind = 'adjustment')
);
create index pantry_movements_item_idx on public.pantry_movements (item_id, occurred_on);
comment on table public.pantry_movements is 'Entradas y salidas de un producto: la existencia es su suma (6A). Con signo: + entra, − sale.';

create table public.shopping_lists (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  owner_id     uuid not null,
  status       text not null default 'open' check (status in ('open', 'closed')),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id)
);
create unique index shopping_lists_open_uidx on public.shopping_lists (owner_id) where status = 'open';
comment on table public.shopping_lists is 'Lista de compras de una persona; una abierta a la vez (6A).';

create table public.shopping_list_items (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  list_id      uuid not null,
  item_id      uuid,
  free_text    text check (free_text is null or char_length(btrim(free_text)) between 1 and 80),
  quantity     numeric(12, 3) check (quantity is null or quantity > 0),
  status       text not null default 'pending' check (status in ('pending', 'bought')),
  bought_at    timestamptz,
  created_by   uuid not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  version      integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, list_id) references public.shopping_lists (household_id, id),
  foreign key (household_id, item_id) references public.pantry_items (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  check ((item_id is null) <> (free_text is null)),
  check ((status = 'bought') = (bought_at is not null))
);
create unique index shopping_list_items_pending_uidx on public.shopping_list_items (list_id, item_id)
  where item_id is not null and status = 'pending';
comment on table public.shopping_list_items is 'Renglones de la lista de compras: un producto del inventario o texto libre.';

-- Triggers, RLS y permisos de lectura.
do $$
declare t text;
begin
  foreach t in array array['pantry_categories', 'pantry_items', 'pantry_movements', 'shopping_lists', 'shopping_list_items'] loop
    execute format('create trigger audit after insert or update or delete on public.%I for each row execute function private.audit_row()', t);
    execute format('create trigger broadcast after insert or update or delete on public.%I for each row execute function private.broadcast_change()', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (private.is_active_member(household_id))', t || '_select', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
  foreach t in array array['pantry_categories', 'pantry_items', 'shopping_lists', 'shopping_list_items'] loop
    execute format('create trigger set_updated_at before update on public.%I for each row execute function private.set_updated_at()', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2. Categorías iniciales (espacios nuevos y existentes)
-- ---------------------------------------------------------------------
create function private.seed_pantry_categories(p_household_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.pantry_categories (household_id, name)
  select p_household_id, x.name
  from (values ('Frutas y verduras'), ('Carnes'), ('Lácteos'), ('Abarrotes'), ('Bebidas'), ('Congelados'),
               ('Limpieza'), ('Higiene'), ('Mascotas'), ('Otros')) as x(name)
  where not exists (select 1 from public.pantry_categories c
                    where c.household_id = p_household_id and lower(btrim(c.name)) = lower(x.name) and c.archived_at is null);
$$;

create function private.seed_pantry_categories_trigger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.seed_pantry_categories(new.id);
  return null;
end;
$$;

create trigger seed_pantry_categories after insert on public.households
  for each row execute function private.seed_pantry_categories_trigger();

select private.seed_pantry_categories(h.id) from public.households h;

-- ---------------------------------------------------------------------
-- 3. Auxiliares
-- ---------------------------------------------------------------------

-- Existencia = suma de movimientos.
create function private.pantry_stock(p_item_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(m.quantity), 0)::numeric(12, 3) from public.pantry_movements m where m.item_id = p_item_id;
$$;

-- Cantidad válida: positiva, hasta 3 decimales.
create function private.valid_quantity(p_quantity numeric)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_quantity is not null and p_quantity > 0 and p_quantity = round(p_quantity, 3) and p_quantity <= 999999.999;
$$;

-- Solo la dueña o el dueño cambia su despensa (D51).
create function private.require_own_pantry(p_household_id uuid, p_member public.household_members, p_owner_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  o public.economic_owners;
begin
  select * into o from public.economic_owners x where x.id = p_owner_id and x.household_id = p_household_id;
  if not found then perform private.fail('not_found'); end if;
  if o.kind <> 'member' or o.member_id <> p_member.id then perform private.fail('forbidden'); end if;
end;
$$;

-- Un producto del espacio, bloqueado, de la persona que actúa.
create function private.lock_pantry_item(p_member public.household_members, p_item_id uuid)
returns public.pantry_items
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.pantry_items;
begin
  select * into v from public.pantry_items i where i.id = p_item_id and i.household_id = p_member.household_id for update;
  if not found then perform private.fail('not_found'); end if;
  perform private.require_own_pantry(p_member.household_id, p_member, v.owner_id);
  return v;
end;
$$;

-- Lista abierta de una persona (se crea la primera vez).
create function private.open_shopping_list(p_household_id uuid, p_owner_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select l.id into v_id from public.shopping_lists l where l.owner_id = p_owner_id and l.status = 'open';
  if v_id is null then
    insert into public.shopping_lists (household_id, owner_id) values (p_household_id, p_owner_id)
    on conflict do nothing
    returning id into v_id;
    if v_id is null then
      select l.id into v_id from public.shopping_lists l where l.owner_id = p_owner_id and l.status = 'open';
    end if;
  end if;
  return v_id;
end;
$$;

create function private.pantry_item_json(i public.pantry_items, p_stock numeric)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', i.id, 'version', i.version, 'owner_id', i.owner_id, 'category_id', i.category_id, 'name', i.name,
    'unit', i.unit, 'min_quantity', i.min_quantity, 'notes', i.notes, 'archived', i.archived_at is not null,
    'stock', p_stock,
    'below_min', i.archived_at is null and i.min_quantity is not null and p_stock < i.min_quantity,
    'on_list', exists (select 1 from public.shopping_list_items s join public.shopping_lists l on l.id = s.list_id
                       where s.item_id = i.id and s.status = 'pending' and l.status = 'open'));
$$;

-- INV-6a: existencias no negativas y movimientos coherentes.
create function private.check_pantry_invariants(p_household_id uuid)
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
  where s.household_id = p_household_id and i.owner_id <> l.owner_id;
$$;

-- Exportación personal con la despensa.
create function private.pantry_export(p_member_id uuid)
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
      where o.member_id = p_member_id and l.status = 'open'), '[]'::jsonb));
$$;

alter function private.build_personal_export(uuid) rename to build_personal_export_5c;

create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language sql
stable
security definer
set search_path = ''
as $$
  select x.data || jsonb_build_object('pantry', private.pantry_export(p_member_id)), x.paths
  from private.build_personal_export_5c(p_member_id) x;
$$;

-- ---------------------------------------------------------------------
-- 4. RPC: categorías
-- ---------------------------------------------------------------------
create function public.create_pantry_category(p_request_id uuid, p_household_id uuid, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_name text := btrim(coalesce(p_name, ''));
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_pantry_category', jsonb_build_object(
    'household_id', p_household_id, 'name', v_name), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if exists (select 1 from public.pantry_categories c where c.household_id = p_household_id
             and c.archived_at is null and lower(btrim(c.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;
  insert into public.pantry_categories (household_id, name) values (p_household_id, v_name) returning id into v_id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

create function public.update_pantry_category(p_request_id uuid, p_category_id uuid, p_expected_version integer,
                                              p_name text, p_archived boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_cat public.pantry_categories;
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform private.require_uid();
  select c.household_id into v_household from public.pantry_categories c where c.id = p_category_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'update_pantry_category', jsonb_build_object(
    'category_id', p_category_id, 'expected_version', p_expected_version, 'name', v_name, 'archived', p_archived), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_cat from public.pantry_categories c where c.id = p_category_id for update;
  if v_cat.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v_cat.version)::text);
  end if;
  if char_length(v_name) not between 1 and 60 then perform private.fail('invalid_input', 'name'); end if;
  if not coalesce(p_archived, false) and exists (
    select 1 from public.pantry_categories c where c.household_id = v_household and c.archived_at is null
      and c.id <> v_cat.id and lower(btrim(c.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;
  -- Archivar una categoría con productos activos dejaría productos sin categoría visible.
  if coalesce(p_archived, false) and exists (select 1 from public.pantry_items i
                                             where i.category_id = v_cat.id and i.archived_at is null) then
    perform private.fail('category_in_use');
  end if;

  update public.pantry_categories
  set name = v_name,
      archived_at = case when coalesce(p_archived, false) then coalesce(archived_at, now()) else null end,
      version = version + 1
  where id = p_category_id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', p_category_id, 'version', v_cat.version + 1));
end;
$$;

-- ---------------------------------------------------------------------
-- 5. RPC: productos y existencia
-- ---------------------------------------------------------------------

-- Valida los datos editables de un producto.
create function private.validate_pantry_item(p_household_id uuid, p_name text, p_category_id uuid, p_unit text,
                                             p_min_quantity numeric, p_notes text, p_current_category uuid default null)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 80 then perform private.fail('invalid_input', 'name'); end if;
  if p_unit is null or p_unit not in ('piece', 'kg', 'g', 'l', 'ml', 'package') then perform private.fail('invalid_input', 'unit'); end if;
  if p_min_quantity is not null and (p_min_quantity < 0 or p_min_quantity <> round(p_min_quantity, 3) or p_min_quantity > 999999.999) then
    perform private.fail('invalid_input', 'min_quantity');
  end if;
  if char_length(p_notes) > 500 then perform private.fail('invalid_input', 'notes'); end if;
  if not exists (select 1 from public.pantry_categories c
                 where c.id = p_category_id and c.household_id = p_household_id
                   and (c.archived_at is null or c.id = p_current_category)) then
    perform private.fail('invalid_input', 'category');
  end if;
end;
$$;

create function public.create_pantry_item(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_name text,
  p_category_id uuid,
  p_unit text,
  p_min_quantity numeric default null,
  p_initial_quantity numeric default null,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_name text := btrim(coalesce(p_name, ''));
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'create_pantry_item', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'name', v_name, 'category_id', p_category_id,
    'unit', p_unit, 'min_quantity', p_min_quantity, 'initial_quantity', p_initial_quantity, 'notes', v_notes), p_household_id);
  if v_replay is not null then return v_replay; end if;

  perform private.require_own_pantry(p_household_id, v_me, p_owner_id);
  perform private.validate_pantry_item(p_household_id, v_name, p_category_id, p_unit, p_min_quantity, v_notes);
  if p_initial_quantity is not null and p_initial_quantity <> 0 and not private.valid_quantity(p_initial_quantity) then
    perform private.fail('invalid_input', 'initial_quantity');
  end if;
  if exists (select 1 from public.pantry_items i where i.owner_id = p_owner_id and i.archived_at is null
             and lower(btrim(i.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  insert into public.pantry_items (household_id, owner_id, category_id, name, unit, min_quantity, notes, created_by)
  values (p_household_id, p_owner_id, p_category_id, v_name, p_unit, p_min_quantity, v_notes, v_me.id)
  returning id into v_id;
  if coalesce(p_initial_quantity, 0) > 0 then
    insert into public.pantry_movements (household_id, item_id, kind, quantity, occurred_on, note, created_by)
    values (p_household_id, v_id, 'adjustment', p_initial_quantity, private.today_mx(), 'Existencia inicial', v_me.id);
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1));
end;
$$;

create function public.update_pantry_item(
  p_request_id uuid,
  p_item_id uuid,
  p_expected_version integer,
  p_name text,
  p_category_id uuid,
  p_unit text,
  p_min_quantity numeric default null,
  p_notes text default null,
  p_archived boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v public.pantry_items;
  v_name text := btrim(coalesce(p_name, ''));
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
begin
  perform private.require_uid();
  select i.household_id into v_household from public.pantry_items i where i.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'update_pantry_item', jsonb_build_object(
    'item_id', p_item_id, 'expected_version', p_expected_version, 'name', v_name, 'category_id', p_category_id,
    'unit', p_unit, 'min_quantity', p_min_quantity, 'notes', v_notes, 'archived', p_archived), v_household);
  if v_replay is not null then return v_replay; end if;

  v := private.lock_pantry_item(v_me, p_item_id);
  if v.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', v.version)::text);
  end if;
  -- La categoría que ya tenía se acepta aunque esté archivada.
  perform private.validate_pantry_item(v_household, v_name, p_category_id, p_unit, p_min_quantity, v_notes, v.category_id);
  -- Cambiar la unidad cambiaría el sentido de las cantidades ya anotadas.
  if p_unit <> v.unit and exists (select 1 from public.pantry_movements m where m.item_id = v.id) then
    perform private.fail('invalid_input', 'unit');
  end if;
  if not coalesce(p_archived, false) and exists (
    select 1 from public.pantry_items i where i.owner_id = v.owner_id and i.archived_at is null and i.id <> v.id
      and lower(btrim(i.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  update public.pantry_items
  set name = v_name, category_id = p_category_id, unit = p_unit, min_quantity = p_min_quantity, notes = v_notes,
      archived_at = case when coalesce(p_archived, false) then coalesce(archived_at, now()) else null end,
      version = version + 1
  where id = v.id;
  -- Al archivar, sale de la lista abierta.
  if coalesce(p_archived, false) then
    delete from public.shopping_list_items s where s.item_id = v.id and s.status = 'pending';
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v.id, 'version', v.version + 1));
end;
$$;

-- "Tengo X": ajusta la existencia a una cantidad con un movimiento visible.
create function public.set_pantry_quantity(p_request_id uuid, p_item_id uuid, p_quantity numeric, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v public.pantry_items;
  v_stock numeric;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform private.require_uid();
  select i.household_id into v_household from public.pantry_items i where i.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'set_pantry_quantity', jsonb_build_object(
    'item_id', p_item_id, 'quantity', p_quantity, 'note', v_note), v_household);
  if v_replay is not null then return v_replay; end if;

  v := private.lock_pantry_item(v_me, p_item_id);
  if v.archived_at is not null then perform private.fail('invalid_input', 'archived'); end if;
  if p_quantity is null or (p_quantity <> 0 and not private.valid_quantity(p_quantity)) then
    perform private.fail('invalid_input', 'quantity');
  end if;
  if char_length(v_note) > 200 then perform private.fail('invalid_input', 'note'); end if;
  v_stock := private.pantry_stock(v.id);
  if p_quantity <> v_stock then
    insert into public.pantry_movements (household_id, item_id, kind, quantity, occurred_on, note, created_by)
    values (v_household, v.id, 'adjustment', p_quantity - v_stock, private.today_mx(), coalesce(v_note, 'Ajuste de existencia'), v_me.id);
  end if;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v.id, 'stock', p_quantity::numeric(12, 3),
    'adjusted', (p_quantity - v_stock)::numeric(12, 3)));
end;
$$;

create function public.pantry_overview(p_household_id uuid, p_owner_id uuid)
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
    'categories', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'version', c.version,
                                                                'archived', c.archived_at is not null) order by c.name), '[]'::jsonb)
                   from public.pantry_categories c where c.household_id = p_household_id),
    'items', (select coalesce(jsonb_agg(private.pantry_item_json(i, private.pantry_stock(i.id)) order by lower(i.name)), '[]'::jsonb)
              from public.pantry_items i where i.owner_id = o.id),
    'below_min_count', (select count(*) from public.pantry_items i
                        where i.owner_id = o.id and i.archived_at is null and i.min_quantity is not null
                          and private.pantry_stock(i.id) < i.min_quantity));
end;
$$;

create function public.pantry_item_detail(p_item_id uuid)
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
                    'created_at', m.created_at, 'balance', m.balance)
                    order by m.occurred_on desc, m.created_at desc, m.id desc), '[]'::jsonb)
                  from (select x.*, sum(x.quantity) over (order by x.occurred_on, x.created_at, x.id) as balance
                        from public.pantry_movements x where x.item_id = i.id) m));
end;
$$;

-- ---------------------------------------------------------------------
-- 6. RPC: lista de compras
-- ---------------------------------------------------------------------

-- Agrega un producto (o texto libre). Si el producto ya está pendiente, se
-- actualiza su cantidad en lugar de repetirlo.
create function public.add_to_shopping_list(
  p_request_id uuid,
  p_household_id uuid,
  p_owner_id uuid,
  p_item_id uuid default null,
  p_text text default null,
  p_quantity numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  v_replay jsonb;
  v_text text := nullif(btrim(coalesce(p_text, '')), '');
  v_list uuid;
  v_id uuid;
  v public.pantry_items;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'add_to_shopping_list', jsonb_build_object(
    'household_id', p_household_id, 'owner_id', p_owner_id, 'item_id', p_item_id, 'text', v_text,
    'quantity', p_quantity), p_household_id);
  if v_replay is not null then return v_replay; end if;

  perform private.require_own_pantry(p_household_id, v_me, p_owner_id);
  if (p_item_id is null) = (v_text is null) then perform private.fail('invalid_input', 'item'); end if;
  if char_length(v_text) > 80 then perform private.fail('invalid_input', 'text'); end if;
  if p_quantity is not null and not private.valid_quantity(p_quantity) then perform private.fail('invalid_input', 'quantity'); end if;
  if p_item_id is not null then
    v := private.lock_pantry_item(v_me, p_item_id);
    if v.owner_id <> p_owner_id or v.archived_at is not null then perform private.fail('invalid_input', 'item'); end if;
  end if;

  v_list := private.open_shopping_list(p_household_id, p_owner_id);
  if p_item_id is not null then
    select s.id into v_id from public.shopping_list_items s
    where s.list_id = v_list and s.item_id = p_item_id and s.status = 'pending' for update;
  end if;
  if v_id is not null then
    update public.shopping_list_items set quantity = coalesce(p_quantity, quantity), version = version + 1 where id = v_id;
  else
    insert into public.shopping_list_items (household_id, list_id, item_id, free_text, quantity, created_by)
    values (p_household_id, v_list, p_item_id, v_text, p_quantity, v_me.id)
    returning id into v_id;
  end if;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'list_id', v_list));
end;
$$;

-- Cambiar cantidad o marcar como comprado / pendiente.
create function public.update_shopping_list_item(p_request_id uuid, p_entry_id uuid, p_expected_version integer,
                                                 p_quantity numeric, p_bought boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  s public.shopping_list_items;
  v_owner uuid;
begin
  perform private.require_uid();
  select x.household_id into v_household from public.shopping_list_items x where x.id = p_entry_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'update_shopping_list_item', jsonb_build_object(
    'entry_id', p_entry_id, 'expected_version', p_expected_version, 'quantity', p_quantity, 'bought', p_bought), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into s from public.shopping_list_items x where x.id = p_entry_id for update;
  select l.owner_id into v_owner from public.shopping_lists l where l.id = s.list_id;
  perform private.require_own_pantry(v_household, v_me, v_owner);
  if s.version <> p_expected_version then
    perform private.fail('conflict', jsonb_build_object('current_version', s.version)::text);
  end if;
  if p_quantity is not null and not private.valid_quantity(p_quantity) then perform private.fail('invalid_input', 'quantity'); end if;
  -- Volver a pendiente un producto que ya está pendiente en otro renglón: no se duplica.
  if not coalesce(p_bought, false) and s.status = 'bought' and s.item_id is not null and exists (
    select 1 from public.shopping_list_items x where x.list_id = s.list_id and x.item_id = s.item_id
      and x.status = 'pending' and x.id <> s.id) then
    perform private.fail('invalid_input', 'duplicate');
  end if;

  update public.shopping_list_items
  set quantity = p_quantity,
      status = case when coalesce(p_bought, false) then 'bought' else 'pending' end,
      bought_at = case when coalesce(p_bought, false) then coalesce(bought_at, now()) else null end,
      version = version + 1
  where id = s.id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', s.id, 'version', s.version + 1));
end;
$$;

create function public.remove_shopping_list_item(p_request_id uuid, p_entry_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid;
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  s public.shopping_list_items;
  v_owner uuid;
begin
  v_uid := private.require_uid();
  select x.household_id into v_household from public.shopping_list_items x where x.id = p_entry_id;
  if not found then
    -- Ya quitado: un reintento devuelve la respuesta guardada.
    select r.household_id into v_household from public.operation_requests r
    where r.actor_user_id = v_uid and r.request_id = p_request_id;
    if v_household is null then perform private.fail('not_found'); end if;
  end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'remove_shopping_list_item', jsonb_build_object('entry_id', p_entry_id), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into s from public.shopping_list_items x where x.id = p_entry_id for update;
  if not found then perform private.fail('not_found'); end if;
  select l.owner_id into v_owner from public.shopping_lists l where l.id = s.list_id;
  perform private.require_own_pantry(v_household, v_me, v_owner);
  delete from public.shopping_list_items x where x.id = s.id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', s.id, 'removed', true));
end;
$$;

-- Lista abierta de una persona, con las sugerencias de "hace falta".
create function public.shopping_list(p_household_id uuid, p_owner_id uuid)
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
                where s.list_id = v_list),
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

-- ---------------------------------------------------------------------
-- 7. Seguridad: permisos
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
  public.shopping_list(uuid, uuid)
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

