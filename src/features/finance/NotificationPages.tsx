import { useQueryClient } from '@tanstack/react-query'
import { ChevronRight } from 'lucide-react'
import { type FormEvent, useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { SelectField } from '@/components/ui/select'
import { formatShortDay, todayMx } from '@/lib/dates'
import { formatMoney } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { cn } from '@/lib/utils'
import {
  type AppNotification,
  currentSubscription,
  DAYS_BEFORE_LABEL,
  type FinancialReminder,
  KIND_LABEL,
  notificationKeys,
  pushState,
  type Recurrence,
  RECURRENCE_LABEL,
  type ReminderSetting,
  subscribeThisDevice,
  useFinancialReminders,
  useInbox,
  usePushDevices,
  useNotificationWrite as useWrite,
  useReminderSettings,
} from './notifications'
import { dueText, SINCE_TYPES } from './NotificationWidgets'
import { Loading, PageHeader, sortOwners, useLookups } from './ui'

// Avisos y recordatorios (7A): la base decide qué avisar y a quién; aquí se
// leen, se descartan y se ajustan. Avisar no registra dinero (D57).

export function NotificationsPage() {
  const inbox = useInbox()
  const markAll = useWrite('mark_notifications_read')
  const { householdId } = useMembership()

  if (inbox.isPending) return <Loading />
  if (inbox.error) return <Notice tone="error">{inbox.error.message}</Notice>
  const { items, today, unread } = inbox.data

  const onMarkAll = async () => {
    try {
      await markAll.write({ p_household_id: householdId, p_ids: null })
    } catch (error) {
      toast.error((error as Error).message)
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title="Avisos" description="Lo que vence pronto y lo que te toca atender. Avisar no registra nada: tú confirmas."
        action={<Link to="/avisos/ajustes"><Button size="sm" variant="ghost">Ajustes</Button></Link>} />
      {items.length === 0 ? (
        <Card className="space-y-2">
          <CardTitle>No tienes avisos</CardTitle>
          <CardText>Aquí aparecerán tus pagos, cobros y recordatorios cuando se acerque su fecha.</CardText>
        </Card>
      ) : (
        <>
          {unread > 0 && (
            <Button size="sm" variant="outline" loading={markAll.pending} onClick={() => void onMarkAll()}>Marcar todo como leído</Button>
          )}
          <ul className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {items.map((n) => <NotificationRow key={n.id} n={n} today={today} />)}
          </ul>
        </>
      )}
      <Link to="/avisos/recordatorios" className="flex items-center justify-between rounded-2xl border border-slate-200 bg-white px-4 py-3 text-sm font-medium">
        Mis recordatorios <ChevronRight className="h-4 w-4 text-slate-400" aria-hidden />
      </Link>
    </div>
  )
}

function NotificationRow({ n, today }: { n: AppNotification; today: string }) {
  const navigate = useNavigate()
  const read = useWrite('mark_notifications_read')
  const dismiss = useWrite('dismiss_notification')
  const { householdId } = useMembership()
  const overdue = n.overdue && !SINCE_TYPES.has(n.source_type)

  const open = async () => {
    if (!n.read) {
      try {
        await read.write({ p_household_id: householdId, p_ids: [n.id] })
      } catch {
        /* abrir importa más que marcarlo */
      }
    }
    navigate(n.link)
  }
  const onDismiss = async () => {
    try {
      await dismiss.write({ p_notification_id: n.id })
      toast.success('Aviso descartado')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }

  return (
    <li className="flex items-start gap-3 px-4 py-3" data-testid="aviso">
      <span className={cn('mt-1.5 h-2 w-2 shrink-0 rounded-full', n.read ? 'bg-transparent' : 'bg-brand-600')} aria-hidden />
      <div className="min-w-0 flex-1 space-y-0.5">
        <p className={cn('text-sm', !n.read && 'font-semibold')}>{n.title}</p>
        <p className="text-xs text-slate-500">
          <span className={cn(overdue && 'font-medium text-red-700')}>{dueText(n, today)}</span>
          {' · '}{KIND_LABEL[n.kind]}
          {n.amount !== null && <> · {formatMoney(n.amount)}</>}
          {!n.read && <span className="sr-only"> · sin leer</span>}
        </p>
      </div>
      <div className="flex shrink-0 gap-1">
        <Button size="sm" variant="outline" aria-label={`Ver ${n.title}`} onClick={() => void open()}>Ver</Button>
        <Button size="sm" variant="ghost" aria-label={`Descartar ${n.title}`} loading={dismiss.pending} onClick={() => void onDismiss()}>Descartar</Button>
      </div>
    </li>
  )
}

// ---------------------------------------------------------------------
// Ajustes
// ---------------------------------------------------------------------
export function NotificationSettingsPage() {
  const settings = useReminderSettings()
  if (settings.isPending) return <Loading />
  if (settings.error) return <Notice tone="error">{settings.error.message}</Notice>
  return (
    <div className="space-y-6">
      <PageHeader title="Ajustes de avisos" description="Son solo tuyos: la otra persona tiene los suyos."
        action={<Link to="/avisos"><Button size="sm" variant="ghost">Avisos</Button></Link>} />
      <PushCard />
      <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
        {settings.data.map((s) => <SettingRow key={s.kind} setting={s} />)}
      </div>
    </div>
  )
}

function SettingRow({ setting }: { setting: ReminderSetting }) {
  const update = useWrite('update_reminder_setting')
  const { householdId } = useMembership()
  const save = async (next: Partial<ReminderSetting>) => {
    const value = { ...setting, ...next }
    try {
      await update.write({ p_household_id: householdId, p_kind: setting.kind, p_enabled: value.enabled,
        p_days_before: value.days_before, p_push: value.push })
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  const label = KIND_LABEL[setting.kind]
  return (
    <div className="space-y-3 px-4 py-3" data-testid="ajuste">
      <label className="flex items-center justify-between gap-3">
        <span className="font-medium">{label}</span>
        <input type="checkbox" className="h-5 w-5 accent-brand-600" checked={setting.enabled} disabled={update.pending}
          aria-label={`Avisar: ${label}`} onChange={(e) => void save({ enabled: e.target.checked })} />
      </label>
      {setting.enabled && (
        <div className="grid gap-3 sm:grid-cols-2">
          {setting.kind === 'weekly' ? (
            <p className="self-end pb-2 text-sm text-slate-500">Llega el domingo a las 6 de la tarde.</p>
          ) : (
          <SelectField label={`Cuándo avisar: ${label}`} value={String(setting.days_before)} disabled={update.pending}
            onChange={(e) => void save({ days_before: Number(e.target.value) as 0 | 1 | 3 })}>
            {[0, 1, 3].map((d) => <option key={d} value={d}>{DAYS_BEFORE_LABEL[d]}</option>)}
          </SelectField>
          )}
          <label className="flex items-center gap-2 self-end pb-2 text-sm">
            <input type="checkbox" className="h-4 w-4 accent-brand-600" checked={setting.push} disabled={update.pending}
              aria-label={`Al celular: ${label}`} onChange={(e) => void save({ push: e.target.checked })} />
            También al celular
          </label>
        </div>
      )}
    </div>
  )
}

/** Activar las notificaciones de este dispositivo (D55). */
function PushCard() {
  const [endpoint, setEndpoint] = useState<string | null>(null)
  const [checked, setChecked] = useState(false)
  const devices = usePushDevices(endpoint)
  const save = useOperation<Record<string, unknown>, unknown>('save_push_subscription')
  const remove = useOperation<Record<string, unknown>, unknown>('delete_push_subscription')
  const queryClient = useQueryClient()
  const { householdId } = useMembership()
  const [busy, setBusy] = useState(false)
  const state = pushState()

  useEffect(() => {
    currentSubscription().then((s) => setEndpoint(s?.endpoint ?? null)).catch(() => null).finally(() => setChecked(true))
  }, [])

  const refresh = () => queryClient.invalidateQueries({ queryKey: notificationKeys.devices(householdId, null).slice(0, -1) })

  const onEnable = async () => {
    setBusy(true)
    try {
      const sub = await subscribeThisDevice()
      await save.mutateAsync({ p_household_id: householdId, p_endpoint: sub.endpoint, p_p256dh: sub.p256dh, p_auth: sub.auth,
        p_user_agent: navigator.userAgent.slice(0, 200) })
      setEndpoint(sub.endpoint)
      await refresh()
      toast.success('Listo: este dispositivo recibirá tus avisos')
    } catch (error) {
      toast.error((error as Error).message)
    } finally {
      setBusy(false)
    }
  }
  const onDisable = async () => {
    setBusy(true)
    try {
      const sub = await currentSubscription()
      if (sub) {
        await remove.mutateAsync({ p_household_id: householdId, p_endpoint: sub.endpoint })
        await sub.unsubscribe()
      }
      setEndpoint(null)
      await refresh()
      toast.success('Este dispositivo ya no recibirá avisos')
    } catch (error) {
      toast.error((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  const active = Boolean(devices.data?.this_device)
  return (
    <Card className="space-y-3" aria-label="Notificaciones del celular">
      <CardTitle>Notificaciones del celular</CardTitle>
      <CardText>
        Te llega un resumen sin importes ni nombres (por ejemplo, “Tienes 2 avisos nuevos”), porque se ve con la pantalla bloqueada.
        El detalle está aquí, en Avisos.
      </CardText>
      {state === 'ios-needs-install' && (
        <Notice>
          En iPhone, primero agrega FINANCIA a tu pantalla de inicio: en Safari toca Compartir → “Agregar a inicio”, y ábrela desde
          ese ícono. Necesitas iOS 16.4 o posterior. Mientras tanto, tus avisos siguen apareciendo aquí.
        </Notice>
      )}
      {state === 'unsupported' && <Notice>Este navegador no puede recibir notificaciones. Tus avisos siguen apareciendo aquí.</Notice>}
      {state === 'not-configured' && <Notice>Las notificaciones del celular aún no están activadas en FINANCIA. Tus avisos siguen apareciendo aquí.</Notice>}
      {state === 'denied' && (
        <Notice>Bloqueaste las notificaciones para FINANCIA. Para activarlas, cámbialo en los permisos del navegador o del celular.</Notice>
      )}
      {state === 'available' && checked && (
        active ? (
          <div className="flex flex-wrap items-center gap-3">
            <p className="text-sm text-emerald-700">Este dispositivo recibe tus avisos.</p>
            <Button size="sm" variant="ghost" loading={busy} onClick={() => void onDisable()}>Dejar de recibir aquí</Button>
          </div>
        ) : (
          <Button size="sm" loading={busy} onClick={() => void onEnable()}>Recibir avisos en este dispositivo</Button>
        )
      )}
      {devices.data && devices.data.count > 0 && (
        <p className="text-xs text-slate-500">
          {devices.data.count === 1 ? 'Tienes 1 dispositivo con avisos.' : `Tienes ${devices.data.count} dispositivos con avisos.`}
        </p>
      )}
    </Card>
  )
}

// ---------------------------------------------------------------------
// Recordatorios propios
// ---------------------------------------------------------------------
interface ReminderDraft {
  ownerId: string
  title: string
  notes: string
  startsOn: string
  recurrence: Recurrence
  endsOn: string
}

function validateDraft(d: ReminderDraft): Partial<Record<keyof ReminderDraft, string>> {
  const errors: Partial<Record<keyof ReminderDraft, string>> = {}
  if (!d.title.trim()) errors.title = 'Escribe qué te recordamos.'
  if (!d.startsOn) errors.startsOn = 'Elige la fecha.'
  if (d.endsOn && d.recurrence !== 'once' && d.endsOn < d.startsOn) errors.endsOn = 'Debe ser después de la primera fecha.'
  return errors
}

export function RemindersPage() {
  const lookups = useLookups()
  const reminders = useFinancialReminders()
  const create = useWrite('create_financial_reminder')
  const { householdId } = useMembership()
  const empty = (): ReminderDraft => ({ ownerId: lookups.myOwner?.id ?? '', title: '', notes: '', startsOn: todayMx(), recurrence: 'once', endsOn: '' })
  const [draft, setDraft] = useState<ReminderDraft | null>(null)
  const [errors, setErrors] = useState<Partial<Record<keyof ReminderDraft, string>>>({})

  if (lookups.loading || reminders.isPending) return <Loading />
  if (reminders.error) return <Notice tone="error">{reminders.error.message}</Notice>
  const owners = sortOwners(lookups.owners, lookups.myOwner?.id).filter((o) => o.id === lookups.myOwner?.id || o.kind === 'shared')
  const ownerName = (id: string) => (id === lookups.myOwner?.id ? 'Tuyo' : (lookups.owners.find((o) => o.id === id)?.display_name ?? ''))
  const active = reminders.data.filter((r) => !r.archived)
  const archived = reminders.data.filter((r) => r.archived)

  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    if (!draft) return
    const next = validateDraft(draft)
    setErrors(next)
    if (Object.keys(next).length) return
    try {
      await create.write({ p_household_id: householdId, p_owner_id: draft.ownerId, p_title: draft.title.trim(),
        p_notes: draft.notes.trim() || null, p_starts_on: draft.startsOn, p_recurrence: draft.recurrence,
        p_ends_on: draft.recurrence !== 'once' && draft.endsOn ? draft.endsOn : null })
      setDraft(null)
      toast.success('Recordatorio guardado')
    } catch {
      /* se muestra en el formulario */
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title="Mis recordatorios" description="Cosas que no son un pago programado, como “Llevar el coche a servicio”."
        action={<Link to="/avisos"><Button size="sm" variant="ghost">Avisos</Button></Link>} />
      {active.length === 0 && !draft && <Notice>Aún no tienes recordatorios.</Notice>}
      {active.length > 0 && (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {active.map((r) => <ReminderRow key={r.id} reminder={r} ownerName={ownerName(r.owner_id)} />)}
        </div>
      )}
      {draft ? (
        <Card>
          <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Nuevo recordatorio">
            {create.error && <Notice tone="error">{create.error.message}</Notice>}
            <ReminderFields draft={draft} setDraft={setDraft} errors={errors} owners={owners.map((o) => ({
              id: o.id, label: o.id === lookups.myOwner?.id ? 'Solo para mí' : `${o.display_name} (les llega a las dos personas)` }))} />
            <div className="flex gap-2">
              <Button type="submit" loading={create.pending}>Guardar recordatorio</Button>
              <Button type="button" variant="ghost" onClick={() => setDraft(null)}>Cancelar</Button>
            </div>
          </form>
        </Card>
      ) : (
        <Button variant="outline" onClick={() => { setErrors({}); setDraft(empty()) }}>Nuevo recordatorio</Button>
      )}
      {archived.length > 0 && (
        <section className="space-y-2">
          <h2 className="px-1 text-sm font-semibold text-slate-500">Archivados recientemente</h2>
          <ul className="space-y-1 px-1 text-sm text-slate-400">{archived.map((r) => <li key={r.id}>{r.title}</li>)}</ul>
        </section>
      )}
    </div>
  )
}

function ReminderFields({ draft, setDraft, errors, owners }: {
  draft: ReminderDraft
  setDraft: (d: ReminderDraft) => void
  errors: Partial<Record<keyof ReminderDraft, string>>
  owners?: { id: string; label: string }[]
}) {
  return (
    <>
      <Field label="Qué te recordamos" value={draft.title} maxLength={120} error={errors.title}
        onChange={(e) => setDraft({ ...draft, title: e.target.value })} />
      <Field label="Nota (opcional)" value={draft.notes} maxLength={300} onChange={(e) => setDraft({ ...draft, notes: e.target.value })} />
      {owners && owners.length > 1 && (
        <SelectField label="Para quién" value={draft.ownerId} onChange={(e) => setDraft({ ...draft, ownerId: e.target.value })}>
          {owners.map((o) => <option key={o.id} value={o.id}>{o.label}</option>)}
        </SelectField>
      )}
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Fecha" type="date" value={draft.startsOn} error={errors.startsOn}
          onChange={(e) => setDraft({ ...draft, startsOn: e.target.value })} />
        <SelectField label="Se repite" value={draft.recurrence}
          onChange={(e) => setDraft({ ...draft, recurrence: e.target.value as Recurrence, endsOn: e.target.value === 'once' ? '' : draft.endsOn })}>
          {(Object.keys(RECURRENCE_LABEL) as Recurrence[]).map((r) => <option key={r} value={r}>{RECURRENCE_LABEL[r]}</option>)}
        </SelectField>
      </div>
      {draft.recurrence !== 'once' && (
        <Field label="Hasta (opcional)" type="date" value={draft.endsOn} error={errors.endsOn}
          onChange={(e) => setDraft({ ...draft, endsOn: e.target.value })} />
      )}
    </>
  )
}

function ReminderRow({ reminder: r, ownerName }: { reminder: FinancialReminder; ownerName: string }) {
  const update = useWrite('update_financial_reminder')
  const archive = useWrite('archive_financial_reminder')
  const [draft, setDraft] = useState<ReminderDraft | null>(null)
  const [errors, setErrors] = useState<Partial<Record<keyof ReminderDraft, string>>>({})
  const [asking, setAsking] = useState(false)

  const onSave = async (event: FormEvent) => {
    event.preventDefault()
    if (!draft) return
    const next = validateDraft(draft)
    setErrors(next)
    if (Object.keys(next).length) return
    try {
      await update.write({ p_reminder_id: r.id, p_expected_version: r.version, p_title: draft.title.trim(),
        p_notes: draft.notes.trim() || null, p_starts_on: draft.startsOn, p_recurrence: draft.recurrence,
        p_ends_on: draft.recurrence !== 'once' && draft.endsOn ? draft.endsOn : null })
      setDraft(null)
      toast.success('Recordatorio actualizado')
    } catch {
      /* se muestra en el formulario */
    }
  }
  const onArchive = async () => {
    try {
      await archive.write({ p_reminder_id: r.id, p_expected_version: r.version })
      toast.success('Recordatorio archivado')
    } catch (error) {
      toast.error((error as Error).message)
    }
    setAsking(false)
  }

  if (draft) {
    return (
      <form onSubmit={onSave} className="space-y-3 px-4 py-3" noValidate aria-label={`Cambiar ${r.title}`}>
        {update.error && <Notice tone="error">{update.error.message}</Notice>}
        <ReminderFields draft={draft} setDraft={setDraft} errors={errors} />
        <div className="flex gap-2">
          <Button type="submit" size="sm" loading={update.pending}>Guardar</Button>
          <Button type="button" size="sm" variant="ghost" onClick={() => setDraft(null)}>Cancelar</Button>
        </div>
      </form>
    )
  }
  return (
    <div className="flex items-start gap-3 px-4 py-3" data-testid="recordatorio">
      <div className="min-w-0 flex-1">
        <p className="font-medium">{r.title}</p>
        <p className="text-xs text-slate-500">
          {RECURRENCE_LABEL[r.recurrence]}
          {r.next_date ? ` · próxima: ${formatShortDay(r.next_date)}` : ' · ya pasó'}
          {' · '}{ownerName}
        </p>
        {r.notes && <p className="text-xs text-slate-500">{r.notes}</p>}
      </div>
      {r.can_manage && !asking && (
        <div className="flex shrink-0 gap-1">
          <Button size="sm" variant="ghost" aria-label={`Cambiar ${r.title}`}
            onClick={() => setDraft({ ownerId: r.owner_id, title: r.title, notes: r.notes ?? '', startsOn: r.starts_on,
              recurrence: r.recurrence, endsOn: r.ends_on ?? '' })}>Cambiar</Button>
          <Button size="sm" variant="ghost" aria-label={`Archivar ${r.title}`} onClick={() => setAsking(true)}>Archivar</Button>
        </div>
      )}
      {asking && (
        <div className="flex shrink-0 gap-1">
          <Button size="sm" variant="outline" loading={archive.pending} aria-label={`Sí, archivar ${r.title}`} onClick={() => void onArchive()}>Sí, archivar</Button>
          <Button size="sm" variant="ghost" onClick={() => setAsking(false)}>No</Button>
        </div>
      )}
    </div>
  )
}
