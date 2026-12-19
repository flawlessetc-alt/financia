import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useEffect, useRef } from 'react'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { useOperation } from '@/lib/rpc'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Avisos y recordatorios (7A, espejo de 20261230120000_fase7a_avisos.sql).
// La base decide qué avisar, a quién y cuándo; aquí solo se muestran.
// ---------------------------------------------------------------------

export type NotificationKind = 'scheduled' | 'card' | 'debt' | 'agreement' | 'tanda' | 'goal' | 'custom' | 'weekly'

export const KINDS: NotificationKind[] = ['scheduled', 'card', 'debt', 'agreement', 'tanda', 'goal', 'custom', 'weekly']

export const KIND_LABEL: Record<NotificationKind, string> = {
  scheduled: 'Pagos e ingresos programados',
  card: 'Fecha límite de tarjetas',
  debt: 'Pagos de deudas',
  agreement: 'Acuerdos',
  tanda: 'Tandas',
  goal: 'Metas y compras futuras',
  custom: 'Mis recordatorios',
  weekly: 'Cierre semanal',
}

export const DAYS_BEFORE_LABEL: Record<number, string> = { 0: 'El mismo día', 1: '1 día antes', 3: '3 días antes' }

export type Recurrence = 'once' | 'weekly' | 'semimonthly' | 'monthly'

export const RECURRENCE_LABEL: Record<Recurrence, string> = {
  once: 'Una sola vez',
  weekly: 'Cada semana',
  semimonthly: 'Cada quincena (15 y fin de mes)',
  monthly: 'Cada mes',
}

export interface AppNotification {
  id: string
  version: number
  kind: NotificationKind
  source_type: string
  source_id: string
  due_date: string
  title: string
  amount: number | null
  link: string
  read: boolean
  overdue: boolean
  created_at: string
}

export interface Inbox {
  today: string
  unread: number
  items: AppNotification[]
}

export interface ReminderSetting {
  kind: NotificationKind
  enabled: boolean
  days_before: 0 | 1 | 3
  push: boolean
}

export interface FinancialReminder {
  id: string
  version: number
  owner_id: string
  title: string
  notes: string | null
  starts_on: string
  recurrence: Recurrence
  ends_on: string | null
  archived: boolean
  next_date: string | null
  can_manage: boolean
}

export const notificationKeys = {
  inbox: (h: string) => [...householdKeys.all(h), 'notifications_inbox'] as const,
  settings: (h: string) => [...householdKeys.all(h), 'reminder_settings'] as const,
  reminders: (h: string) => [...householdKeys.all(h), 'financial_reminders'] as const,
  devices: (h: string, endpoint: string | null) => [...householdKeys.all(h), 'push_devices', endpoint] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

export function useInbox() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: notificationKeys.inbox(householdId),
    queryFn: () => run<Inbox>(supabase.rpc('notifications_inbox', { p_household_id: householdId })),
  })
}

export function useReminderSettings() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: notificationKeys.settings(householdId),
    queryFn: () => run<ReminderSetting[]>(supabase.rpc('reminder_settings', { p_household_id: householdId })),
  })
}

export function useFinancialReminders() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: notificationKeys.reminders(householdId),
    queryFn: () => run<FinancialReminder[]>(supabase.rpc('financial_reminders', { p_household_id: householdId })),
  })
}

/** Escribe por RPC (con número de solicitud) y refresca los datos del espacio. */
export function useNotificationWrite<TResult = Record<string, unknown>>(fn: string) {
  const op = useOperation<Record<string, unknown>, TResult>(fn)
  const queryClient = useQueryClient()
  const { householdId } = useMembership()
  const write = async (args: Record<string, unknown>) => {
    const response = await op.mutateAsync(args)
    await queryClient.invalidateQueries({ queryKey: householdKeys.all(householdId) })
    return response.result
  }
  return { write, pending: op.isPending, error: op.error, reset: op.reset }
}

const REFRESH_KEY = 'financia:avisos-generados'

/**
 * Al abrir la app, la base genera los avisos que falten de hoy (por si la
 * tarea diaria no corrió). Una vez por día y espacio en este dispositivo.
 */
export function useRefreshNotificationsOnOpen() {
  const { householdId } = useMembership()
  const queryClient = useQueryClient()
  const op = useOperation<{ p_household_id: string }, { created: number; resolved: number }>('refresh_notifications')
  const started = useRef(false)
  useEffect(() => {
    if (started.current || !householdId) return
    started.current = true
    const stamp = `${householdId}:${new Date().toDateString()}`
    try {
      if (localStorage.getItem(REFRESH_KEY) === stamp) return
    } catch {
      /* sin almacenamiento: se genera de todos modos */
    }
    op.mutateAsync({ p_household_id: householdId })
      .then((response) => {
        try {
          localStorage.setItem(REFRESH_KEY, stamp)
        } catch {
          /* no es crítico */
        }
        const r = response.result
        if (r && (r.created > 0 || r.resolved > 0)) {
          void queryClient.invalidateQueries({ queryKey: notificationKeys.inbox(householdId) })
        }
      })
      .catch(() => {
        /* la bandeja sigue funcionando con lo que ya hay */
      })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [householdId])
}

// ---------------------------------------------------------------------
// Notificaciones del celular (web push, D55)
// ---------------------------------------------------------------------

export const VAPID_PUBLIC_KEY = (import.meta.env.VITE_VAPID_PUBLIC_KEY as string | undefined) ?? ''

export type PushState = 'unsupported' | 'ios-needs-install' | 'not-configured' | 'denied' | 'available'

function isIos(): boolean {
  return /iphone|ipad|ipod/i.test(navigator.userAgent)
}

function isStandalone(): boolean {
  return window.matchMedia?.('(display-mode: standalone)').matches || (navigator as { standalone?: boolean }).standalone === true
}

/** ¿Se pueden pedir notificaciones en este dispositivo? */
export function pushState(): PushState {
  if (isIos() && !isStandalone()) return 'ios-needs-install'
  if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) return 'unsupported'
  if (!VAPID_PUBLIC_KEY) return 'not-configured'
  if (Notification.permission === 'denied') return 'denied'
  return 'available'
}

function base64UrlToBytes(value: string): Uint8Array<ArrayBuffer> {
  const padded = (value + '='.repeat((4 - (value.length % 4)) % 4)).replace(/-/g, '+').replace(/_/g, '/')
  const raw = atob(padded)
  const bytes = new Uint8Array(new ArrayBuffer(raw.length))
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i)
  return bytes
}

export async function currentSubscription(): Promise<PushSubscription | null> {
  if (!('serviceWorker' in navigator) || !('PushManager' in window)) return null
  const registration = await navigator.serviceWorker.getRegistration()
  return (await registration?.pushManager.getSubscription()) ?? null
}

/** Pide permiso y suscribe este dispositivo. Devuelve los datos para guardarlos en la base. */
export async function subscribeThisDevice(): Promise<{ endpoint: string; p256dh: string; auth: string }> {
  const permission = await Notification.requestPermission()
  if (permission !== 'granted') throw new Error('No diste permiso para las notificaciones.')
  const registration = await navigator.serviceWorker.ready
  const subscription =
    (await registration.pushManager.getSubscription()) ??
    (await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: base64UrlToBytes(VAPID_PUBLIC_KEY) }))
  const json = subscription.toJSON()
  if (!json.endpoint || !json.keys?.p256dh || !json.keys?.auth) throw new Error('El navegador no entregó la suscripción.')
  return { endpoint: json.endpoint, p256dh: json.keys.p256dh, auth: json.keys.auth }
}

export function usePushDevices(endpoint: string | null) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: notificationKeys.devices(householdId, endpoint),
    queryFn: () => run<{ count: number; this_device: boolean }>(
      supabase.rpc('push_devices', { p_household_id: householdId, p_endpoint: endpoint })),
  })
}
