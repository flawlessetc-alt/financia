-- =====================================================================
-- FINANCIA · Cambiar el nombre de una persona de fuera (contacto)
--
-- Los participantes de una tanda que no son de este espacio (y los
-- acreedores o deudores de fuera) son contactos (`counterparties`). Esta
-- función cambia su nombre y, con él, el nombre de sus cuentas de saldo
-- ("Saldo con <nombre>") que aún tienen el nombre anterior. No mueve
-- dinero. Los movimientos ya registrados conservan su descripción.
-- =====================================================================

create function public.rename_counterparty(p_request_id uuid, p_counterparty_id uuid, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_household uuid;
  v_me public.household_members;
  v_replay jsonb;
  v_cp public.counterparties;
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform private.require_uid();
  select c.household_id into v_household from public.counterparties c where c.id = p_counterparty_id;
  if not found then perform private.fail('not_found'); end if;
  v_me := private.require_active_member(v_household);

  v_replay := private.idem_begin(p_request_id, 'rename_counterparty', jsonb_build_object(
    'counterparty_id', p_counterparty_id, 'name', v_name), v_household);
  if v_replay is not null then return v_replay; end if;

  select * into v_cp from public.counterparties c where c.id = p_counterparty_id for update;
  if v_cp.archived_at is not null then perform private.fail('not_found'); end if;
  if char_length(v_name) not between 1 and 80 then perform private.fail('invalid_input', 'name'); end if;
  if exists (select 1 from public.counterparties c where c.household_id = v_household and c.archived_at is null
             and c.id <> v_cp.id and lower(btrim(c.name)) = lower(v_name)) then
    perform private.fail('duplicate_name');
  end if;

  if v_name is distinct from v_cp.name then
    update public.counterparties set name = v_name, version = version + 1 where id = v_cp.id;
    update public.accounts a
    set name = left('Saldo con ' || v_name, 60), version = a.version + 1
    where a.household_id = v_household and a.counterparty_id = v_cp.id and a.kind = 'external_balance'
      and a.name = left('Saldo con ' || v_cp.name, 60);
  end if;

  return private.idem_finish(p_request_id, jsonb_build_object('id', v_cp.id, 'name', v_name,
    'version', v_cp.version + case when v_name is distinct from v_cp.name then 1 else 0 end));
end;
$$;

-- ---------------------------------------------------------------------
-- Permisos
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
  public.weekly_checkins(uuid),
  -- Fase 7C
  public.assistant_answer(uuid, text, jsonb),
  -- Nombre de contactos
  public.rename_counterparty(uuid, uuid, text)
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

