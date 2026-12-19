-- =====================================================================
-- FINANCIA · Fase 7B — Aviso del cierre semanal (domingo 18:00)
--
-- El domingo a las 18:00 de México (lunes 00:00 UTC todo el año) la base
-- genera los avisos —entre ellos "Tu cierre de la semana está listo"— y
-- le pide a la Edge Function "send-push" que los entregue (igual que la
-- tarea diaria de la 7A). pg_cron y pg_net ya están activos (7A).
-- =====================================================================

select cron.schedule('financia-cierre-domingo', '0 0 * * 1', $job$
  select private.run_daily_notifications();
  select net.http_post(
    url := (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'financia_project_url') || '/functions/v1/send-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'financia_push_cron_secret')),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000)
  where exists (select 1 from vault.decrypted_secrets s where s.name = 'financia_project_url');
$job$);
