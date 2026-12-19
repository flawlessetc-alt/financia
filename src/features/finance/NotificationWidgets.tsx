import { Bell, BellRing, ChevronRight } from 'lucide-react'
import { Link } from 'react-router'
import { Card, CardTitle } from '@/components/ui/card'
import { addDays, formatShortDay } from '@/lib/dates'
import { cn } from '@/lib/utils'
import { type AppNotification, useInbox, useRefreshNotificationsOnOpen } from './notifications'

// Campana del encabezado y tarjeta de Inicio (7A). Archivo pequeño a
// propósito: se carga en todas las pantallas; las páginas de avisos van aparte.

/** Avisos que no tienen fecha de vencimiento propia: la fecha es desde cuándo están pendientes. */
export const SINCE_TYPES = new Set(['agreement_proposal', 'agreement_payment', 'goal_wait', 'weekly_review'])

export function dueText(n: AppNotification, today: string): string {
  if (SINCE_TYPES.has(n.source_type)) return n.due_date === today ? 'Desde hoy' : `Desde el ${formatShortDay(n.due_date)}`
  if (n.due_date === today) return 'Hoy'
  if (n.due_date === addDays(today, 1)) return 'Mañana'
  if (n.due_date < today) return `Venció el ${formatShortDay(n.due_date)}`
  return formatShortDay(n.due_date)
}

/** Campana del encabezado con los avisos sin leer. Al montarse, genera lo que falte de hoy. */
export function NotificationsBell() {
  useRefreshNotificationsOnOpen()
  const inbox = useInbox()
  const unread = inbox.data?.unread ?? 0
  return (
    <Link to="/avisos" className="relative inline-flex h-9 w-9 items-center justify-center rounded-full text-slate-600 hover:bg-slate-100"
      aria-label={unread > 0 ? `Avisos: ${unread} sin leer` : 'Avisos'}>
      {unread > 0 ? <BellRing className="h-5 w-5" aria-hidden /> : <Bell className="h-5 w-5" aria-hidden />}
      {unread > 0 && (
        <span className="absolute -right-0.5 -top-0.5 min-w-[1.1rem] rounded-full bg-red-600 px-1 text-center text-[11px] font-semibold leading-[1.1rem] text-white" aria-hidden>
          {unread > 9 ? '9+' : unread}
        </span>
      )}
    </Link>
  )
}

/** Tarjeta de Inicio: los avisos más próximos. */
export function InboxHomeCard() {
  const inbox = useInbox()
  if (!inbox.data || inbox.data.items.length === 0) return null
  const { items, today, unread } = inbox.data
  return (
    <Card className="space-y-3" aria-label="Avisos">
      <div className="flex items-center justify-between gap-2">
        <CardTitle className="flex items-center gap-2"><BellRing className="h-5 w-5 text-brand-600" aria-hidden /> Avisos</CardTitle>
        {unread > 0 && <span className="rounded-full bg-red-50 px-2 py-0.5 text-xs font-medium text-red-700">{unread} sin leer</span>}
      </div>
      <ul className="divide-y divide-slate-100">
        {items.slice(0, 3).map((n) => (
          <li key={n.id} className="flex items-center justify-between gap-3 py-2 text-sm">
            <span className={cn('min-w-0 truncate', !n.read && 'font-medium')}>{n.title}</span>
            <span className={cn('shrink-0 text-xs', n.overdue && !SINCE_TYPES.has(n.source_type) ? 'text-red-700' : 'text-slate-500')}>
              {dueText(n, today)}
            </span>
          </li>
        ))}
      </ul>
      <Link to="/avisos" className="inline-flex items-center gap-1 text-sm font-medium text-brand-700">
        Ver {items.length === 1 ? 'el aviso' : `los ${items.length} avisos`} <ChevronRight className="h-4 w-4" aria-hidden />
      </Link>
    </Card>
  )
}
