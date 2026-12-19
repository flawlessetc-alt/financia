import { ChevronLeft, ChevronRight } from 'lucide-react'
import { type FormEvent, type ReactNode, useState } from 'react'
import { Link, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented } from '@/components/ui/select'
import { addDays, formatShortDay } from '@/lib/dates'
import { formatMoney } from '@/lib/money'
import { cn } from '@/lib/utils'
import { useNotificationWrite as useWrite } from './notifications'
import { Loading, PageHeader, useLookups } from './ui'
import {
  type Checkin,
  type CommitmentStatus,
  isMonday,
  type ReviewView,
  useWeeklyCheckin,
  useWeeklyReview,
  type WeekCommitment,
  type WeeklyData,
} from './weekly'

// Cierre semanal (7B, D56): lunes a domingo. Describe lo que pasó; no
// califica. Todas las cifras vienen de la base.

type Choice = 'me' | 'other' | 'joint' | 'shared'

const STATUS_LABEL: Record<CommitmentStatus, string> = {
  confirmed: 'Cubierto',
  partial: 'Parcial',
  pending: 'Pendiente',
  skipped: 'Saltado',
}

function listNames(names: string[]): string {
  if (names.length <= 1) return names[0] ?? ''
  if (names.length === 2) return `${names[0]} y ${names[1]}`
  return `${names.slice(0, 2).join(', ')} y ${names.length - 2} más`
}

/** Resumen en palabras: describe, no califica. */
export function summaryText(d: WeeklyData): string {
  const pending = d.commitments.items.filter((c) => c.direction === 'outflow' && (c.status === 'pending' || c.status === 'partial'))
  let text = `Esta semana entraron ${formatMoney(d.income)} y salieron ${formatMoney(d.expense)}.`
  if (pending.length === 1) text += ` Quedó pendiente ${pending[0]!.title} (${formatMoney(pending[0]!.pending)}).`
  else if (pending.length > 1) text += ` Quedaron pendientes ${listNames(pending.map((p) => p.title))} (${formatMoney(d.commitments.pending_amount)}).`
  return text
}

function differenceText(c: WeekCommitment): string | null {
  if (c.difference === null) return null
  if (Number(c.difference) === 0) return 'Igual a lo planeado'
  const more = Number(c.difference) > 0
  const amount = formatMoney(Math.abs(Number(c.difference)))
  if (c.direction === 'inflow') return more ? `Llegaron ${amount} más de lo planeado` : `Llegaron ${amount} menos de lo planeado`
  return more ? `Costó ${amount} más de lo planeado` : `Costó ${amount} menos de lo planeado`
}

export function WeeklyReviewPage() {
  const lookups = useLookups()
  const [params, setParams] = useSearchParams()
  const myOwner = lookups.myOwner
  const other = lookups.owners.find((o) => o.kind === 'member' && o.id !== myOwner?.id)
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  const rawView = params.get('vista')
  const choice: Choice = rawView === 'other' && other ? 'other' : rawView === 'joint' ? 'joint' : rawView === 'shared' && shared ? 'shared' : 'me'
  const view: ReviewView = choice === 'joint' ? 'joint' : choice === 'shared' ? 'shared' : 'member'
  const ownerId = choice === 'me' ? (myOwner?.id ?? null) : choice === 'other' ? (other?.id ?? null) : null
  const semana = params.get('semana')
  const week = semana && isMonday(semana) ? semana : null
  const review = useWeeklyReview(view, ownerId, week, !lookups.loading && (view !== 'member' || Boolean(ownerId)))

  const setParam = (key: string, value: string | null) => {
    const next = new URLSearchParams(params)
    if (value) next.set(key, value)
    else next.delete(key)
    setParams(next, { replace: true })
  }

  if (lookups.loading || review.isPending) return <Loading />
  if (review.error) return <Notice tone="error">{review.error.message}</Notice>
  const r = review.data

  const options: { value: Choice; label: string }[] = [
    { value: 'me', label: 'Yo' },
    ...(other ? [{ value: 'other' as const, label: other.display_name }] : []),
    ...(other ? [{ value: 'joint' as const, label: 'Juntos' }] : []),
    ...(shared ? [{ value: 'shared' as const, label: 'Ahorro común' }] : []),
  ]
  const canGoNext = r.week_start < r.current_week_start

  return (
    <div className="space-y-6">
      <PageHeader title="Cierre semanal"
        description={`Del ${formatShortDay(r.week_start)} al ${formatShortDay(r.week_end)}${r.is_closed ? '' : ' (semana en curso)'}`} />
      {options.length > 1 && (
        <Segmented label="Vista" value={choice} options={options} onChange={(v) => setParam('vista', v === 'me' ? null : v)} />
      )}
      <div className="flex items-center justify-between gap-2">
        <Button size="sm" variant="ghost" onClick={() => setParam('semana', addDays(r.week_start, -7))}>
          <ChevronLeft className="h-4 w-4" aria-hidden /> Semana anterior
        </Button>
        <Button size="sm" variant="ghost" disabled={!canGoNext} onClick={() => setParam('semana', addDays(r.week_start, 7))}>
          Semana siguiente <ChevronRight className="h-4 w-4" aria-hidden />
        </Button>
      </div>

      <ReviewBody data={r} ownerName={(id) => lookups.owners.find((o) => o.id === id)?.display_name ?? ''} showToday />
      <ReviewedCard review={r} view={view} ownerId={ownerId} />
    </div>
  )
}

function Section({ title, children, label }: { title: string; children: ReactNode; label?: string }) {
  return (
    <Card className="space-y-3" aria-label={label ?? title}>
      <CardTitle>{title}</CardTitle>
      {children}
    </Card>
  )
}

function Row({ left, right, sub, className }: { left: ReactNode; right: ReactNode; sub?: ReactNode; className?: string }) {
  return (
    <li className={cn('flex items-start justify-between gap-3 py-2 text-sm', className)}>
      <div className="min-w-0">
        <p className="truncate">{left}</p>
        {sub && <p className="text-xs text-slate-500">{sub}</p>}
      </div>
      <span className="shrink-0 tabular-nums">{right}</span>
    </li>
  )
}

/** Las cifras de una semana (también para la foto guardada al revisar). */
export function ReviewBody({ data: d, ownerName, showToday }: { data: WeeklyData; ownerName: (id: string) => string; showToday: boolean }) {
  return (
    <div className="space-y-4">
      <Card className="space-y-2" aria-label="Resumen de la semana">
        <p className="text-base" data-testid="resumen">{summaryText(d)}</p>
        <div className="grid grid-cols-2 gap-3 pt-2">
          <div>
            <p className="text-xs text-slate-500">Entró</p>
            <p className="text-xl font-semibold tabular-nums text-emerald-700">{formatMoney(d.income)}</p>
          </div>
          <div>
            <p className="text-xs text-slate-500">Salió</p>
            <p className="text-xl font-semibold tabular-nums">{formatMoney(d.expense)}</p>
          </div>
        </div>
      </Card>

      {(d.expense_by_category.length > 0 || d.income_by_category.length > 0) && (
        <Section title="Por categoría">
          {d.expense_by_category.length > 0 && (
            <ul className="divide-y divide-slate-100" aria-label="Gastos por categoría">
              {d.expense_by_category.map((c) => (
                <Row key={c.category_id} left={c.name} right={formatMoney(c.amount)} sub={c.count === 1 ? '1 movimiento' : `${c.count} movimientos`} />
              ))}
            </ul>
          )}
          {d.income_by_category.length > 0 && (
            <ul className="divide-y divide-slate-100 border-t border-slate-100" aria-label="Ingresos por categoría">
              {d.income_by_category.map((c) => (
                <Row key={c.category_id} left={c.name} right={<span className="text-emerald-700">{formatMoney(c.amount)}</span>} />
              ))}
            </ul>
          )}
        </Section>
      )}

      <Section title="Lo programado">
        {d.commitments.total === 0 && d.commitments.skipped === 0 ? (
          <CardText>No había nada programado esta semana.</CardText>
        ) : (
          <>
            <CardText>Cubiertos {d.commitments.covered} de {d.commitments.total}.</CardText>
            <ul className="divide-y divide-slate-100">
              {d.commitments.items.map((c) => (
                <Row key={`${c.kind}-${c.source_id}-${c.due_date}`}
                  left={c.title}
                  sub={<>{formatShortDay(c.due_date)} · {STATUS_LABEL[c.status]}{differenceText(c) && <> · {differenceText(c)}</>}</>}
                  right={c.status === 'pending' || c.status === 'partial'
                    ? <span className="text-amber-700">{formatMoney(c.pending)}</span>
                    : formatMoney(c.confirmed)} />
              ))}
            </ul>
          </>
        )}
      </Section>

      {Number(d.unplanned.amount) > 0 && (
        <Section title="Lo que no estaba planeado">
          <CardText>{formatMoney(d.unplanned.amount)} en gastos que no venían de algo programado.</CardText>
          <ul className="divide-y divide-slate-100">
            {d.unplanned.items.slice(0, 5).map((u) => (
              <Row key={u.transaction_id} left={u.description || u.category} sub={`${formatShortDay(u.date)} · ${u.category}`} right={formatMoney(u.amount)} />
            ))}
          </ul>
        </Section>
      )}

      {showToday && (
        <Section title="Hoy">
          {d.available !== null && <CardText>Disponible: <span className="font-semibold">{formatMoney(d.available)}</span></CardText>}
          {d.next_14_days.items.length === 0 ? (
            <CardText>No vence nada en los próximos 14 días.</CardText>
          ) : (
            <>
              <CardText>En los próximos 14 días vencen {formatMoney(d.next_14_days.total)}:</CardText>
              <ul className="divide-y divide-slate-100">
                {d.next_14_days.items.map((n, i) => (
                  <Row key={`${n.title}-${n.due_date}-${i}`} left={n.title}
                    sub={<span className={cn(n.overdue && 'text-red-700')}>{n.overdue ? `Venció el ${formatShortDay(n.due_date)}` : formatShortDay(n.due_date)}</span>}
                    right={formatMoney(n.amount)} />
                ))}
              </ul>
            </>
          )}
        </Section>
      )}

      {(Number(d.shared_savings.contributed) > 0 || Number(d.shared_savings.withdrawn) > 0) && (
        <Section title="Ahorro común">
          <ul className="divide-y divide-slate-100">
            {d.shared_savings.by_owner.map((o) => (
              <Row key={o.owner_id} left={ownerName(o.owner_id)}
                right={<>{Number(o.contributed) > 0 && `Aportó ${formatMoney(o.contributed)}`}{Number(o.contributed) > 0 && Number(o.withdrawn) > 0 && ' · '}{Number(o.withdrawn) > 0 && `Retiró ${formatMoney(o.withdrawn)}`}</>} />
            ))}
          </ul>
        </Section>
      )}

      {d.goals.length > 0 && (
        <Section title="Metas">
          <ul className="divide-y divide-slate-100">
            {d.goals.map((g) => (
              <Row key={g.id} left={<Link to={`/metas/${g.id}`} className="hover:underline">{g.name}</Link>}
                sub={g.target_date ? `Para el ${formatShortDay(g.target_date)}` : undefined}
                right={g.target ? `${formatMoney(g.saved)} de ${formatMoney(g.target)}` : formatMoney(g.saved)} />
            ))}
          </ul>
        </Section>
      )}

      {Number(d.groceries.amount) > 0 && (
        <Section title="Súper de la semana">
          <CardText>{formatMoney(d.groceries.amount)} en {d.groceries.count === 1 ? '1 gasto' : `${d.groceries.count} gastos`} ligados a visitas al súper.</CardText>
        </Section>
      )}
    </div>
  )
}

function ReviewedCard({ review, view, ownerId }: { review: ReturnType<typeof useWeeklyReview>['data'] & object; view: ReviewView; ownerId: string | null }) {
  const mark = useWrite('mark_week_reviewed')
  const { householdId } = useMembership()
  const mine = review.checkins.find((c) => c.mine)
  const [note, setNote] = useState(mine?.note ?? '')
  const [showSnapshot, setShowSnapshot] = useState(false)

  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    try {
      await mark.write({ p_household_id: householdId, p_view: view, p_owner_id: ownerId, p_week_start: review.week_start,
        p_note: note.trim() || null })
      toast.success(mine ? 'Revisión actualizada' : 'Semana marcada como revisada')
    } catch {
      /* se muestra en el formulario */
    }
  }

  return (
    <Section title="Revisado" label="Revisión de la semana">
      {review.checkins.length === 0 ? (
        <CardText>Nadie ha marcado esta semana como revisada.</CardText>
      ) : (
        <ul className="divide-y divide-slate-100">
          {review.checkins.map((c) => <CheckinRow key={c.id} checkin={c} />)}
        </ul>
      )}
      {review.can_review && (
        <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Marcar como revisada">
          {mark.error && <Notice tone="error">{mark.error.message}</Notice>}
          <Field label="Nota (opcional)" value={note} maxLength={500} onChange={(e) => setNote(e.target.value)} />
          <p className="text-xs text-slate-500">Se guarda una foto de las cifras de este momento para verla igual más adelante.</p>
          <Button type="submit" variant={mine ? 'outline' : 'default'} loading={mark.pending}>
            {mine ? 'Actualizar revisión' : 'Marcar como revisada'}
          </Button>
        </form>
      )}
      {mine && (
        <div className="space-y-3">
          <Button size="sm" variant="ghost" onClick={() => setShowSnapshot(!showSnapshot)}>
            {showSnapshot ? 'Ocultar las cifras guardadas' : 'Ver las cifras de cuando la revisaste'}
          </Button>
          {showSnapshot && <SnapshotView id={mine.id} />}
        </div>
      )}
    </Section>
  )
}

function CheckinRow({ checkin: c }: { checkin: Checkin }) {
  const when = new Date(c.reviewed_at).toLocaleDateString('es-MX', { weekday: 'short', day: 'numeric', month: 'short', timeZone: 'America/Mexico_City' })
  return (
    <li className="py-2 text-sm" data-testid="revision">
      <p>{c.mine ? 'La revisaste' : <><span className="font-medium">{c.member_name}</span> la revisó</>} el {when}</p>
      {c.note && <p className="text-slate-600">“{c.note}”</p>}
    </li>
  )
}

function SnapshotView({ id }: { id: string }) {
  const lookups = useLookups()
  const checkin = useWeeklyCheckin(id)
  if (checkin.isPending) return <Loading />
  if (checkin.error) return <Notice tone="error">{checkin.error.message}</Notice>
  return (
    <div className="rounded-2xl border border-dashed border-slate-300 p-3" aria-label="Cifras guardadas">
      <ReviewBody data={checkin.data.snapshot} showToday={false}
        ownerName={(oid) => lookups.owners.find((o) => o.id === oid)?.display_name ?? ''} />
    </div>
  )
}
