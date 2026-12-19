-- =====================================================================
-- FINANCIA · Fase 6C — Consumo, desperdicio e historial de la despensa
--
-- Consumo ("Usé…", "Se acabó") y desperdicio son movimientos de despensa:
-- no tocan dinero. El desperdicio solo se registra con confirmación
-- explícita (Módulo 9) y se puede anular. Su valor estimado es el último
-- precio anotado por unidad × la cantidad: solo informativo (D54).
--
-- Indicadores (por persona y periodo, calculados aquí): lo que más se
-- compra, lo más consumido y desperdiciado, el precio de un producto en el
-- tiempo y el súper por mes (de los gastos enlazados, sin contar dos veces).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tabla de desperdicio
-- ---------------------------------------------------------------------
create table public.waste_records (
  id              uuid primary key default gen_random_uuid(),
  household_id    uuid not null references public.households (id),
  owner_id        uuid not null,
  item_id         uuid not null,
  quantity        numeric(12, 3) not null check (quantity > 0),
  reason          text not null check (reason in ('expired', 'spoiled', 'other')),
  note            text check (note is null or char_length(note) <= 200),
  unit_price      numeric(14, 4) check (unit_price is null or unit_price >= 0),
  estimated_value numeric(14, 2) check (estimated_value is null or estimated_value >= 0),
  currency        char(3) not null default 'MXN' check (currency = 'MXN'),
  occurred_on     date not null,
  movement_id     uuid unique,
  created_by      uuid not null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  voided_at       timestamptz,
  voided_by       uuid,
  version         integer not null default 1,
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, item_id) references public.pantry_items (household_id, id),
  foreign key (household_id, movement_id) references public.pantry_movements (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  foreign key (household_id, voided_by) references public.household_members (household_id, id),
  check ((voided_at is null) = (movement_id is not null)),
  check ((voided_at is null) = (voided_by is null))
);
create index waste_records_owner_idx on public.waste_records (owner_id, occurred_on desc);
comment on table public.waste_records is 'Desperdicio confirmado (Módulo 9). El valor estimado es informativo (D54); anular quita su movimiento.';

create trigger audit after insert or update or delete on public.waste_records for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.waste_records for each row execute function private.broadcast_change();
create trigger set_updated_at before update on public.waste_records for each row execute function private.set_updated_at();
alter table public.waste_records enable row level security;
create policy waste_records_select on public.waste_records for select to authenticated using (private.is_active_member(household_id));
revoke all on public.waste_records from public, anon, authenticated;
grant select on public.waste_records to authenticated;

-- ---------------------------------------------------------------------
-- 2. Auxiliares
-- ---------------------------------------------------------------------

-- Último precio anotado por unidad de un producto (hasta una fecha).
create function private.last_unit_price(p_item_id uuid, p_as_of date default null)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select round(x.price / x.quantity, 4)
  from public.shopping_trip_items x join public.shopping_trips t on t.id = x.trip_id
  where x.item_id = p_item_id and x.price is not null and (p_as_of is null or t.trip_date <= p_as_of)
  order by t.trip_date desc, x.created_at desc
  limit 1;
$$;

-- Invariantes de la despensa, ahora con desperdicio.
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
         or m.occurred_on <> t.trip_date or i.owner_id <> t.owner_id)
  union all
  select 'INV-6g', 'desperdicio que no cuadra con su movimiento: ' || w.id
  from public.waste_records w
  left join public.pantry_movements m on m.id = w.movement_id
  join public.pantry_items i on i.id = w.item_id
  where w.household_id = p_household_id
    and (i.owner_id <> w.owner_id
         or (w.voided_at is null and (m.id is null or m.kind <> 'waste' or m.quantity <> -w.quantity or m.item_id <> w.item_id)))
  union all
  select 'INV-6h', 'movimiento de desperdicio sin registro confirmado: ' || m.id
  from public.pantry_movements m
  where m.household_id = p_household_id and m.kind = 'waste'
    and not exists (select 1 from public.waste_records w where w.movement_id = m.id);
$$;

-- Exportación personal: la despensa completa, ahora con desperdicio.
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
      where o.member_id = p_member_id), '[]'::jsonb),
    'waste_records', coalesce((select jsonb_agg(jsonb_build_object(
        'occurred_on', w.occurred_on, 'item', i.name, 'quantity', w.quantity, 'unit', i.unit, 'reason', w.reason,
        'note', w.note, 'estimated_value', w.estimated_value, 'voided', w.voided_at is not null) order by w.occurred_on, w.created_at)
      from public.waste_records w join public.pantry_items i on i.id = w.item_id
      join public.economic_owners o on o.id = w.owner_id
      where o.member_id = p_member_id), '[]'::jsonb));
$$;

-- ---------------------------------------------------------------------
-- 3. RPC: consumo y desperdicio
-- ---------------------------------------------------------------------

-- "Usé…" (p_quantity) o "Se acabó" (p_all: deja la existencia en cero).
create function public.consume_pantry_item(p_request_id uuid, p_item_id uuid, p_quantity numeric default null,
                                           p_all boolean default false, p_note text default null)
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
  v_qty numeric;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform private.require_uid();
  select i.household_id into v_household from public.pantry_items i where i.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'consume_pantry_item', jsonb_build_object(
    'item_id', p_item_id, 'quantity', p_quantity, 'all', coalesce(p_all, false), 'note', v_note), v_household);
  if v_replay is not null then return v_replay; end if;

  v := private.lock_pantry_item(v_me, p_item_id);
  if v.archived_at is not null then perform private.fail('invalid_input', 'archived'); end if;
  if char_length(v_note) > 200 then perform private.fail('invalid_input', 'note'); end if;
  v_stock := private.pantry_stock(v.id);
  if coalesce(p_all, false) then
    if p_quantity is not null then perform private.fail('invalid_input', 'quantity'); end if;
    v_qty := v_stock;
  else
    if not private.valid_quantity(p_quantity) then perform private.fail('invalid_input', 'quantity'); end if;
    if p_quantity > v_stock then perform private.fail('stock_would_be_negative'); end if;
    v_qty := p_quantity;
  end if;

  if v_qty > 0 then
    insert into public.pantry_movements (household_id, item_id, kind, quantity, occurred_on, note, created_by)
    values (v.household_id, v.id, 'consumption', -v_qty, private.today_mx(),
            coalesce(v_note, case when coalesce(p_all, false) then 'Se acabó' end), v_me.id);
  end if;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v.id, 'consumed', v_qty::numeric(12, 3),
    'stock', (v_stock - v_qty)::numeric(12, 3)));
end;
$$;

-- "Se echó a perder": solo con p_confirmed = true (Módulo 9).
create function public.record_waste(p_request_id uuid, p_item_id uuid, p_quantity numeric, p_reason text,
                                    p_note text default null, p_confirmed boolean default false)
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
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_unit numeric;
  v_value numeric;
  v_mov uuid;
  v_id uuid;
begin
  perform private.require_uid();
  select i.household_id into v_household from public.pantry_items i where i.id = p_item_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'record_waste', jsonb_build_object(
    'item_id', p_item_id, 'quantity', p_quantity, 'reason', p_reason, 'note', v_note, 'confirmed', p_confirmed), v_household);
  if v_replay is not null then return v_replay; end if;

  v := private.lock_pantry_item(v_me, p_item_id);
  if not coalesce(p_confirmed, false) then perform private.fail('invalid_input', 'confirm'); end if;
  if v.archived_at is not null then perform private.fail('invalid_input', 'archived'); end if;
  if p_reason is null or p_reason not in ('expired', 'spoiled', 'other') then perform private.fail('invalid_input', 'reason'); end if;
  if char_length(v_note) > 200 then perform private.fail('invalid_input', 'note'); end if;
  if not private.valid_quantity(p_quantity) then perform private.fail('invalid_input', 'quantity'); end if;
  if p_quantity > private.pantry_stock(v.id) then perform private.fail('stock_would_be_negative'); end if;

  v_unit := private.last_unit_price(v.id);
  v_value := round(v_unit * p_quantity, 2);
  insert into public.pantry_movements (household_id, item_id, kind, quantity, occurred_on, note, created_by)
  values (v.household_id, v.id, 'waste', -p_quantity, private.today_mx(),
          left(case p_reason when 'expired' then 'Caducó' when 'spoiled' then 'Se echó a perder' else 'Otro' end
               || coalesce(' · ' || v_note, ''), 200), v_me.id)
  returning id into v_mov;
  insert into public.waste_records (household_id, owner_id, item_id, quantity, reason, note, unit_price, estimated_value,
                                    occurred_on, movement_id, created_by)
  values (v.household_id, v.owner_id, v.id, p_quantity, p_reason, v_note, v_unit, v_value,
          private.today_mx(), v_mov, v_me.id)
  returning id into v_id;
  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id, 'version', 1, 'estimated_value', v_value,
    'stock', private.pantry_stock(v.id)));
end;
$$;

-- Anular un desperdicio registrado por error: su movimiento se quita y la
-- existencia vuelve a como estaba. El registro queda anulado (auditoría).
create function public.void_waste_record(p_request_id uuid, p_record_id uuid, p_expected_version integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  w public.waste_records;
  v_mov uuid;
begin
  perform private.require_uid();
  select r.household_id into v_household from public.waste_records r where r.id = p_record_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'void_waste_record', jsonb_build_object(
    'record_id', p_record_id, 'expected_version', p_expected_version), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into w from public.waste_records r where r.id = p_record_id for update;
  perform private.lock_pantry_item(v_me, w.item_id);
  if w.version <> p_expected_version then perform private.fail('conflict'); end if;
  if w.voided_at is not null then perform private.fail('invalid_input', 'voided'); end if;

  v_mov := w.movement_id;
  update public.waste_records set movement_id = null, voided_at = now(), voided_by = v_me.id, version = version + 1
  where id = w.id;
  delete from public.pantry_movements where id = v_mov;
  return private.idem_finish(p_request_id, jsonb_build_object('id', w.id, 'version', w.version + 1,
    'stock', private.pantry_stock(w.item_id)));
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Detalle del producto: precios en el tiempo y desperdicio
-- ---------------------------------------------------------------------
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
    'last_unit_price', private.last_unit_price(i.id),
    'movements', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', m.id, 'kind', m.kind, 'quantity', m.quantity, 'occurred_on', m.occurred_on, 'note', m.note,
                    'created_at', m.created_at, 'balance', m.balance, 'trip_id', m.trip_id, 'price', m.price,
                    'waste_record_id', m.waste_id, 'waste_version', m.waste_version, 'estimated_value', m.estimated_value)
                    order by m.occurred_on desc, m.created_at desc, m.id desc), '[]'::jsonb)
                  from (select x.*, sum(x.quantity) over (order by x.occurred_on, x.created_at, x.id) as balance,
                               ti.trip_id, ti.price, w.id as waste_id, w.version as waste_version, w.estimated_value
                        from public.pantry_movements x
                        left join public.shopping_trip_items ti on ti.movement_id = x.id
                        left join public.waste_records w on w.movement_id = x.id
                        where x.item_id = i.id) m),
    'prices', (select coalesce(jsonb_agg(jsonb_build_object(
                 'trip_id', t.id, 'trip_date', t.trip_date, 'store', t.store, 'quantity', x.quantity, 'price', x.price,
                 'unit_price', round(x.price / x.quantity, 4))
                 order by t.trip_date desc, x.created_at desc), '[]'::jsonb)
               from public.shopping_trip_items x join public.shopping_trips t on t.id = x.trip_id
               where x.item_id = i.id and x.price is not null),
    'waste', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', w.id, 'version', w.version, 'occurred_on', w.occurred_on, 'quantity', w.quantity, 'reason', w.reason,
                'note', w.note, 'estimated_value', w.estimated_value, 'voided', w.voided_at is not null)
                order by w.occurred_on desc, w.created_at desc), '[]'::jsonb)
              from public.waste_records w where w.item_id = i.id));
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Indicadores de la despensa (por persona y periodo)
-- ---------------------------------------------------------------------
create function public.pantry_insights(p_household_id uuid, p_owner_id uuid, p_from date default null, p_to date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.household_members;
  o public.economic_owners;
  v_to date := coalesce(p_to, private.today_mx());
  v_from date := coalesce(p_from, coalesce(p_to, private.today_mx()) - 89);
  v_first_month date;
begin
  v_me := private.require_active_member(p_household_id);
  select * into o from public.economic_owners x where x.id = p_owner_id and x.household_id = p_household_id and x.kind = 'member';
  if not found then perform private.fail('not_found'); end if;
  if v_from > v_to or v_to - v_from > 731 then perform private.fail('invalid_input', 'period'); end if;
  v_first_month := (date_trunc('month', v_to) - interval '11 months')::date;

  return jsonb_build_object(
    'owner_id', o.id,
    'from', v_from,
    'to', v_to,
    -- Lo que más veces se compra.
    'frequent', (select coalesce(jsonb_agg(jsonb_build_object('item_id', f.item_id, 'name', f.name, 'unit', f.unit,
                   'times', f.times, 'quantity', f.qty) order by f.times desc, f.qty desc, lower(f.name)), '[]'::jsonb)
                 from (select i.id as item_id, i.name, i.unit, count(*) as times, sum(m.quantity)::numeric(12, 3) as qty
                       from public.pantry_movements m join public.pantry_items i on i.id = m.item_id
                       where i.owner_id = o.id and m.kind = 'purchase' and m.occurred_on between v_from and v_to
                       group by i.id order by count(*) desc, sum(m.quantity) desc, lower(i.name) limit 10) f),
    -- Lo más consumido (cantidad y valor estimado con el último precio anotado).
    'consumed', (select coalesce(jsonb_agg(jsonb_build_object('item_id', c.item_id, 'name', c.name, 'unit', c.unit,
                   'times', c.times, 'quantity', c.qty, 'estimated_value', c.value)
                   order by c.times desc, c.value desc nulls last, lower(c.name)), '[]'::jsonb)
                 from (select i.id as item_id, i.name, i.unit, count(*) as times, (-sum(m.quantity))::numeric(12, 3) as qty,
                              round(-sum(m.quantity) * private.last_unit_price(i.id, v_to), 2) as value
                       from public.pantry_movements m join public.pantry_items i on i.id = m.item_id
                       where i.owner_id = o.id and m.kind = 'consumption' and m.occurred_on between v_from and v_to
                       group by i.id order by count(*) desc, lower(i.name) limit 10) c),
    -- Lo más desperdiciado (valor estimado guardado al registrarlo).
    'wasted', (select coalesce(jsonb_agg(jsonb_build_object('item_id', w.item_id, 'name', w.name, 'unit', w.unit,
                 'times', w.times, 'quantity', w.qty, 'estimated_value', w.value)
                 order by w.value desc nulls last, w.times desc, lower(w.name)), '[]'::jsonb)
               from (select i.id as item_id, i.name, i.unit, count(*) as times, sum(r.quantity)::numeric(12, 3) as qty,
                            sum(r.estimated_value)::numeric(14, 2) as value
                     from public.waste_records r join public.pantry_items i on i.id = r.item_id
                     where r.owner_id = o.id and r.voided_at is null and r.occurred_on between v_from and v_to
                     group by i.id order by sum(r.estimated_value) desc nulls last, count(*) desc limit 10) w),
    'wasted_total', (select coalesce(sum(r.estimated_value), 0)::numeric(14, 2) from public.waste_records r
                     where r.owner_id = o.id and r.voided_at is null and r.occurred_on between v_from and v_to),
    'unpriced_waste', (select count(*) from public.waste_records r
                       where r.owner_id = o.id and r.voided_at is null and r.estimated_value is null
                         and r.occurred_on between v_from and v_to),
    -- Súper por mes: gastos vigentes enlazados a visitas, cada uno una vez, por la fecha del gasto.
    'monthly', (select jsonb_agg(jsonb_build_object('month', g.month, 'total', coalesce(s.total, 0), 'expenses', coalesce(s.n, 0))
                  order by g.month)
                from (select generate_series(v_first_month, date_trunc('month', v_to)::date, interval '1 month')::date as month) g
                left join (select date_trunc('month', x.operation_date)::date as month,
                                  sum(x.amount)::numeric(14, 2) as total, count(*) as n
                           from public.transactions x
                           where x.status = 'posted'
                             and x.id in (select l.transaction_id from public.shopping_trip_transactions l
                                          join public.shopping_trips t on t.id = l.trip_id where t.owner_id = o.id)
                             and x.operation_date between v_first_month and v_to
                           group by 1) s on s.month = g.month));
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
  public.linkable_trip_expenses(uuid),
  -- Fase 6C
  public.consume_pantry_item(uuid, uuid, numeric, boolean, text),
  public.record_waste(uuid, uuid, numeric, text, text, boolean),
  public.void_waste_record(uuid, uuid, integer),
  public.pantry_insights(uuid, uuid, date, date)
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

