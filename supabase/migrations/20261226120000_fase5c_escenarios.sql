-- =====================================================================
-- FINANCIA · Entrega 5C: escenarios guardados y cierre de la Fase 5
--
--   * purchase_scenarios: foto de una simulación (datos y resultado) con su
--     fecha, enlazada opcionalmente a una compra futura. No toca el libro.
--   * Volver a un escenario: lo que decía entonces y lo que dice hoy.
--   * Comparar dos escenarios de la misma compra.
--   * Borrar un escenario (no es un registro financiero; queda en auditoría).
--   * Exportación personal con los escenarios.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tabla
-- ---------------------------------------------------------------------
create table public.purchase_scenarios (
  id               uuid primary key default gen_random_uuid(),
  household_id     uuid not null references public.households (id),
  name             text not null check (char_length(btrim(name)) between 1 and 80),
  view             text not null check (view in ('member', 'shared', 'joint')),
  owner_id         uuid,
  savings_goal_id  uuid,
  amount           numeric(14, 2) not null check (amount > 0),
  purchase_date    date not null,
  options          jsonb not null default '{}'::jsonb,
  result           jsonb not null,
  simulated_on     date not null,
  created_by       uuid not null,
  created_at       timestamptz not null default now(),
  unique (household_id, id),
  foreign key (household_id, owner_id) references public.economic_owners (household_id, id),
  foreign key (household_id, savings_goal_id) references public.savings_goals (household_id, id),
  foreign key (household_id, created_by) references public.household_members (household_id, id),
  check ((view = 'joint') = (owner_id is null))
);

comment on table public.purchase_scenarios is
  'Simulaciones de compra guardadas (5C): datos de entrada y resultado del día en que se guardaron. No son movimientos.';

create index purchase_scenarios_household_idx on public.purchase_scenarios (household_id, created_at desc);
create index purchase_scenarios_goal_idx on public.purchase_scenarios (savings_goal_id) where savings_goal_id is not null;

create trigger audit after insert or update or delete on public.purchase_scenarios for each row execute function private.audit_row();
create trigger broadcast after insert or update or delete on public.purchase_scenarios for each row execute function private.broadcast_change();
alter table public.purchase_scenarios enable row level security;
create policy purchase_scenarios_select on public.purchase_scenarios
  for select to authenticated using (private.is_active_member(household_id));
revoke all on public.purchase_scenarios from public, anon, authenticated;
grant select on public.purchase_scenarios to authenticated;

-- ---------------------------------------------------------------------
-- 2. Auxiliares
-- ---------------------------------------------------------------------

-- Guardar o borrar: "Juntos" y el ahorro común, cualquiera de ustedes; la
-- vista de una persona, solo esa persona.
create function private.scenario_can_manage(p_household_id uuid, p_member_id uuid, p_view text, p_owner_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case when p_view = 'joint' then true
              else private.can_act_for_owner(p_household_id, p_member_id, p_owner_id) end;
$$;

-- Resumen de una alternativa (para listas y comparaciones).
create function private.scenario_alt(p_result jsonb, p_key text)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'available', (a ->> 'available')::boolean, 'missing', a -> 'missing',
    'verdict', a -> 'verdict', 'lowest', a -> 'lowest', 'lowest_date', a -> 'lowest_date',
    'below_cushion', a -> 'below_cushion', 'upfront', a -> 'upfront', 'interest', a -> 'interest',
    'total_cost', a -> 'total_cost', 'max_per_fortnight', a -> 'max_per_fortnight',
    'purchase_date', a -> 'purchase_date', 'payments_count', a -> 'payments_count')
  from jsonb_array_elements(p_result -> 'alternatives') a
  where a ->> 'key' = p_key;
$$;

create function private.scenario_summary(s public.purchase_scenarios, p_me uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', s.id, 'name', s.name, 'view', s.view, 'owner_id', s.owner_id,
    'savings_goal_id', s.savings_goal_id,
    'goal_name', (select g.name from public.savings_goals g where g.id = s.savings_goal_id),
    'amount', s.amount, 'purchase_date', s.purchase_date, 'options', s.options,
    'simulated_on', s.simulated_on, 'created_at', s.created_at, 'created_by', s.created_by,
    'cushion', s.result -> 'cushion',
    'can_manage', private.scenario_can_manage(s.household_id, p_me, s.view, s.owner_id),
    'verdicts', (select coalesce(jsonb_agg(jsonb_build_object('key', a ->> 'key', 'verdict', a -> 'verdict') order by o), '[]'::jsonb)
                 from jsonb_array_elements(s.result -> 'alternatives') with ordinality as t(a, o)
                 where (a ->> 'available')::boolean));
$$;

-- Escenarios para la exportación personal: los que guardó la persona y los
-- de su vista, del ahorro común o de "Juntos".
create function private.purchase_scenarios_export(p_member_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', s.id, 'name', s.name, 'view', s.view, 'savings_goal_id', s.savings_goal_id,
    'amount', s.amount, 'purchase_date', s.purchase_date, 'options', s.options,
    'simulated_on', s.simulated_on, 'result', s.result, 'created_at', s.created_at
  ) order by s.created_at), '[]'::jsonb)
  from public.purchase_scenarios s
  join public.household_members m on m.id = p_member_id and m.household_id = s.household_id
  left join public.economic_owners o on o.id = s.owner_id
  where s.created_by = p_member_id or s.view = 'joint' or o.kind = 'shared' or o.member_id = p_member_id;
$$;

alter function private.build_personal_export(uuid) rename to build_personal_export_5a;

create function private.build_personal_export(p_member_id uuid)
returns table (data jsonb, paths text[])
language sql
stable
security definer
set search_path = ''
as $$
  select x.data || jsonb_build_object('purchase_scenarios', private.purchase_scenarios_export(p_member_id)), x.paths
  from private.build_personal_export_5a(p_member_id) x;
$$;

-- ---------------------------------------------------------------------
-- 3. RPC
-- ---------------------------------------------------------------------

-- Guarda la simulación que la base calcula en este momento (no se acepta
-- un resultado enviado por el cliente).
create function public.save_purchase_scenario(
  p_request_id uuid,
  p_household_id uuid,
  p_name text,
  p_view text,
  p_owner_id uuid,
  p_amount numeric,
  p_date date,
  p_options jsonb default '{}'::jsonb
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
  v_opt jsonb := coalesce(p_options, '{}'::jsonb);
  v_owner uuid;
  v_result jsonb;
  v_id uuid;
begin
  v_me := private.require_active_member(p_household_id);
  v_replay := private.idem_begin(p_request_id, 'save_purchase_scenario', jsonb_build_object(
    'household_id', p_household_id, 'name', v_name, 'view', p_view, 'owner_id', p_owner_id,
    'amount', p_amount, 'date', p_date, 'options', v_opt), p_household_id);
  if v_replay is not null then return v_replay; end if;

  if char_length(v_name) not between 1 and 80 then perform private.fail('invalid_input', 'name'); end if;
  if p_view not in ('member', 'shared', 'joint') then perform private.fail('invalid_input', 'view'); end if;
  -- Titular guardado: la persona, el ahorro común o ninguno ("Juntos").
  v_owner := case p_view
    when 'member' then (select o.id from public.economic_owners o
                        where o.id = p_owner_id and o.household_id = p_household_id and o.kind = 'member')
    when 'shared' then (select o.id from public.economic_owners o
                        where o.household_id = p_household_id and o.kind = 'shared')
  end;
  if p_view <> 'joint' and v_owner is null then perform private.fail('not_found'); end if;
  if not private.scenario_can_manage(p_household_id, v_me.id, p_view, v_owner) then
    perform private.fail('forbidden');
  end if;

  v_result := public.simulate_purchase(p_household_id, p_view, v_owner, p_amount, p_date, v_opt);

  insert into public.purchase_scenarios (household_id, name, view, owner_id, savings_goal_id, amount, purchase_date,
                                         options, result, simulated_on, created_by)
  values (p_household_id, v_name, p_view, v_owner, (v_result ->> 'goal_id')::uuid, p_amount, p_date,
          v_opt, v_result, (v_result ->> 'today')::date, v_me.id)
  returning id into v_id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_id));
end;
$$;

create function public.purchase_scenarios(p_household_id uuid, p_goal_id uuid default null)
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
    'as_of', private.today_mx(),
    'scenarios', (select coalesce(jsonb_agg(private.scenario_summary(s, v_me.id) order by s.created_at desc), '[]'::jsonb)
                  from public.purchase_scenarios s
                  where s.household_id = p_household_id
                    and (p_goal_id is null or s.savings_goal_id = p_goal_id)));
end;
$$;

-- Lo que decía entonces y lo que dice hoy, con los datos actuales. Si la
-- fecha de compra ya pasó, hoy se simula comprando hoy.
create function public.purchase_scenario_detail(p_scenario_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  s public.purchase_scenarios;
  v_me public.household_members;
  v_today date;
  v_date date;
  v_now jsonb;
  v_error text;
  v_alts jsonb;
begin
  perform private.require_uid();
  select * into s from public.purchase_scenarios x where x.id = p_scenario_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(s.household_id);
  v_today := private.today_mx();
  v_date := greatest(s.purchase_date, v_today);

  begin
    v_now := public.simulate_purchase(s.household_id, s.view, s.owner_id, s.amount, v_date, s.options);
  exception when others then
    v_error := sqlerrm;
  end;

  select coalesce(jsonb_agg(jsonb_build_object(
           'key', k.key,
           'then', private.scenario_alt(s.result, k.key),
           'now', case when v_now is not null then private.scenario_alt(v_now, k.key) end,
           'lowest_change', case when v_now is not null
                                  and (private.scenario_alt(s.result, k.key) ->> 'available')::boolean
                                  and (private.scenario_alt(v_now, k.key) ->> 'available')::boolean
             then ((private.scenario_alt(v_now, k.key) ->> 'lowest')::numeric
                   - (private.scenario_alt(s.result, k.key) ->> 'lowest')::numeric)::numeric(14, 2) end)
         order by k.o), '[]'::jsonb)
    into v_alts
  from unnest(array['cash', 'card', 'msi', 'loan', 'wait']) with ordinality as k(key, o);

  return private.scenario_summary(s, v_me.id) || jsonb_build_object(
    'as_of', v_today,
    'now_date', v_date,
    'date_moved', v_date <> s.purchase_date,
    'then_result', s.result,
    'now_result', v_now,
    'now_error', v_error,
    'then_base', s.result -> 'base',
    'now_base', v_now -> 'base',
    'alternatives', v_alts);
end;
$$;

-- Dos escenarios de la misma compra (misma meta, o los dos sin meta).
create function public.compare_purchase_scenarios(p_a uuid, p_b uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  a public.purchase_scenarios;
  b public.purchase_scenarios;
  v_me public.household_members;
begin
  perform private.require_uid();
  select * into a from public.purchase_scenarios x where x.id = p_a;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(a.household_id);
  select * into b from public.purchase_scenarios x where x.id = p_b and x.household_id = a.household_id;
  if not found then perform private.fail('not_found'); end if;
  if a.id = b.id or a.savings_goal_id is distinct from b.savings_goal_id then
    perform private.fail('scenario_mismatch');
  end if;

  return jsonb_build_object(
    'a', private.scenario_summary(a, v_me.id),
    'b', private.scenario_summary(b, v_me.id),
    'base', jsonb_build_object('a', a.result -> 'base', 'b', b.result -> 'base'),
    'alternatives', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'key', k.key,
               'a', private.scenario_alt(a.result, k.key),
               'b', private.scenario_alt(b.result, k.key),
               'lowest_diff', case when (private.scenario_alt(a.result, k.key) ->> 'available')::boolean
                                     and (private.scenario_alt(b.result, k.key) ->> 'available')::boolean
                 then ((private.scenario_alt(b.result, k.key) ->> 'lowest')::numeric
                       - (private.scenario_alt(a.result, k.key) ->> 'lowest')::numeric)::numeric(14, 2) end,
               'total_cost_diff', case when (private.scenario_alt(a.result, k.key) ->> 'available')::boolean
                                         and (private.scenario_alt(b.result, k.key) ->> 'available')::boolean
                 then ((private.scenario_alt(b.result, k.key) ->> 'total_cost')::numeric
                       - (private.scenario_alt(a.result, k.key) ->> 'total_cost')::numeric)::numeric(14, 2) end)
             order by k.o), '[]'::jsonb)
      from unnest(array['cash', 'card', 'msi', 'loan', 'wait']) with ordinality as k(key, o)));
end;
$$;

create function public.delete_purchase_scenario(p_request_id uuid, p_scenario_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.purchase_scenarios;
  v_me public.household_members;
  v_replay jsonb;
  v_household uuid;
  v_uid uuid;
begin
  v_uid := private.require_uid();
  select x.household_id into v_household from public.purchase_scenarios x where x.id = p_scenario_id;
  if not found then
    -- Ya borrado: un reintento devuelve la respuesta guardada.
    select r.household_id into v_household from public.operation_requests r
    where r.actor_user_id = v_uid and r.request_id = p_request_id;
    if v_household is null then perform private.fail('not_found'); end if;
  end if;
  v_me := private.require_active_member(v_household);
  v_replay := private.idem_begin(p_request_id, 'delete_purchase_scenario', jsonb_build_object('id', p_scenario_id), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into s from public.purchase_scenarios x where x.id = p_scenario_id for update;
  if not found then perform private.fail('not_found'); end if;
  if not private.scenario_can_manage(s.household_id, v_me.id, s.view, s.owner_id) then
    perform private.fail('forbidden');
  end if;
  delete from public.purchase_scenarios x where x.id = s.id;

  return private.idem_finish(p_request_id, jsonb_build_object('id', s.id, 'deleted', true));
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Seguridad: permisos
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
  public.delete_purchase_scenario(uuid, uuid)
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

