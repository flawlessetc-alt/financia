-- =====================================================================
-- FINANCIA · Fase 7A — Tarea diaria de avisos (pg_cron + pg_net)
--
-- Todos los días a las 8:00 de México (14:00 UTC todo el año: México no
-- cambia de horario desde 2022) la base genera los avisos del día y le pide
-- a la Edge Function "send-push" que los entregue al celular.
--
-- La dirección del proyecto y el secreto compartido se leen del Vault de
-- Supabase (financia_project_url, financia_push_cron_secret): no están en
-- el repositorio. Si faltan, la generación corre igual y solo no se envía.
-- =====================================================================

create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

select cron.schedule('financia-avisos-diarios', '0 14 * * *', $job$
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
