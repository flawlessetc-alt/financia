// FINANCIA · Edge Function "send-push" (Fase 7A, D55)
//
// Entrega al celular los avisos que la base ya preparó. No decide nada: el
// texto (sin importes ni nombres) y a quién va lo arma public.push_outbox().
// Después informa qué dispositivos ya no existen (public.push_report).
//
// La llama la tarea diaria de la base (pg_cron + pg_net) con el encabezado
// x-cron-secret. Se publica sin verificación de JWT (--no-verify-jwt) y
// rechaza cualquier llamada sin ese secreto.
//
// Secretos (en Supabase, nunca en el repositorio):
//   PUSH_CRON_SECRET, VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT
// SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY los pone Supabase.

import { createClient } from 'npm:@supabase/supabase-js@2'
import webpush from 'npm:web-push@3.6.7'

interface Message {
  endpoint: string
  p256dh: string
  auth: string
  title: string
  body: string
  url: string
}

function env(name: string): string {
  const value = Deno.env.get(name)
  if (!value) throw new Error(`Falta el secreto ${name}`)
  return value
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })
}

/** Comparación en tiempo constante del secreto. */
function sameSecret(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a)
  const y = new TextEncoder().encode(b)
  if (x.length !== y.length) return false
  let diff = 0
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i]
  return diff === 0
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405)
  const expected = Deno.env.get('PUSH_CRON_SECRET') ?? ''
  if (!expected || !sameSecret(req.headers.get('x-cron-secret') ?? '', expected)) return json({ error: 'unauthorized' }, 401)

  try {
    webpush.setVapidDetails(env('VAPID_SUBJECT'), env('VAPID_PUBLIC_KEY'), env('VAPID_PRIVATE_KEY'))
    const db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } })

    const outbox = await db.rpc('push_outbox')
    if (outbox.error) return json({ error: outbox.error.message }, 500)
    const messages = (outbox.data ?? []) as Message[]

    const results = await Promise.all(
      messages.map(async (m) => {
        try {
          await webpush.sendNotification(
            { endpoint: m.endpoint, keys: { p256dh: m.p256dh, auth: m.auth } },
            JSON.stringify({ title: m.title, body: m.body, url: m.url }),
            { TTL: 12 * 60 * 60, urgency: 'normal' },
          )
          return { endpoint: m.endpoint, ok: true, gone: false }
        } catch (error) {
          const status = (error as { statusCode?: number }).statusCode
          return { endpoint: m.endpoint, ok: false, gone: status === 404 || status === 410 }
        }
      }),
    )

    if (results.length > 0) {
      const report = await db.rpc('push_report', { p_results: results })
      if (report.error) return json({ error: report.error.message }, 500)
    }
    return json({ sent: results.filter((r) => r.ok).length, failed: results.filter((r) => !r.ok).length })
  } catch (error) {
    return json({ error: (error as Error).message }, 500)
  }
})
