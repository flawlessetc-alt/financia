import { AlertTriangle, CalendarClock, Check, LineChart, Plus } from 'lucide-react'
import { useState } from 'react'
import { Link, Navigate, useNavigate, useParams, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented, SelectField } from '@/components/ui/select'
import { addDays, formatDay, formatFortnight, formatShortDay, fortnightStart, todayMx } from '@/lib/dates'
import { formatMoney, parseAmountInput } from '@/lib/money'
import { callRpc, useOperation } from '@/lib/rpc'
import { cn } from '@/lib/utils'
import { type CardCommitment, useCardCommitments } from './cards'
import { type Account, type Owner, usableAccounts } from './data'
import {
  type Occurrence,
  type Purpose,
  PURPOSE_LABEL,
  type Recurrence,
  RECURRENCE_LABEL,
  type ScheduledItem,
  STATUS_LABEL,
  usePlanned,
  useScheduledItems,
} from './planning'
import { accountLabel, Loading, ownerLabel, PageHeader, useLookups } from './ui'

const MONEY: Account['kind'][] = ['cash', 'checking', 'savings']
const MONEY_AND_CARD: Account['kind'][] = ['cash', 'checking', 'savings', 'credit_card']

type Lookups = ReturnType<typeof useLookups>

/** Un pago de deuda se ve y se paga desde su deuda (capital + intereses); el de un acuerdo, desde el acuerdo. */
function itemPath(item: { id: string; purpose: Purpose; to_account_id: string | null }): string {
  if (isAgreement(item.purpose)) return `/acuerdos/${item.id}`
  if (isTandaShare(item.purpose)) return `/tandas/ajenas/${item.id}`
  if (isTanda(item.purpose)) return `/tandas/${item.id}`
  return item.purpose === 'debt_payment' && item.to_account_id ? `/deudas/${item.to_account_id}` : `/planeacion/${item.id}`
}

function isAgreement(purpose: Purpose): boolean {
  return purpose === 'agreement_payment' || purpose === 'agreement_receivable'
}

/** Fechas calculadas de una tanda (4B): se registran desde la tanda. */
function isTanda(purpose: Purpose): boolean {
  return purpose === 'tanda_contribution' || purpose === 'tanda_collect' || purpose === 'tanda_turn' || isTandaShare(purpose)
}

/** Fechas de una tanda en la que participas (4C): se registran desde la tanda. */
function isTandaShare(purpose: Purpose): boolean {
  return purpose === 'tanda_share_contribution' || purpose === 'tanda_share_turn'
}

/** D27: cada persona maneja lo suyo; lo del ahorro común, cualquiera. */
function canManageOwner(owner: Owner | undefined, myOwnerId: string | undefined): boolean {
  return Boolean(owner) && (owner!.kind === 'shared' || owner!.id === myOwnerId)
}

function whoLabel(owner: Owner | undefined, myOwnerId: string | undefined): string {
  return owner?.kind === 'shared' ? 'Ahorro común' : ownerLabel(owner, myOwnerId)
}

/** Cuentas válidas para un programado según su tipo (la base lo vuelve a validar). */
function accountsFor(purpose: Purpose, ownerId: string, lookups: Lookups): Account[] {
  const kinds = purpose === 'expense' ? MONEY_AND_CARD : MONEY
  return usableAccounts(lookups.accounts).filter((a) => a.owner_id === ownerId && kinds.includes(a.kind))
}

function sharedAccounts(lookups: Lookups): Account[] {
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  return usableAccounts(lookups.accounts).filter((a) => a.owner_id === shared?.id && MONEY.includes(a.kind))
}

/** Rango del calendario: desde el inicio de esta quincena, unos 3 meses. */
function useCalendarRange() {
  const today = todayMx()
  const from = fortnightStart(today)
  return { today, from, to: addDays(from, 92) }
}

// ---------------------------------------------------------------------
// Planeación: calendario por quincena
// ---------------------------------------------------------------------

type OwnerFilter = 'all' | 'mine' | 'other' | 'shared'

export function PlanningPage() {
  const lookups = useLookups()
  const { from, to } = useCalendarRange()
  const planned = usePlanned(from, to)
  const items = useScheduledItems()
  const cards = useCardCommitments(to)
  const [filter, setFilter] = useState<OwnerFilter>('all')

  if (lookups.loading || planned.isPending || items.isPending) return <Loading />
  if (planned.error) return <Notice tone="error">{planned.error.message}</Notice>

  const myOwnerId = lookups.myOwner?.id
  const other = lookups.owners.find((o) => o.kind === 'member' && o.id !== myOwnerId)
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  const matches = (ownerId: string) =>
    filter === 'all' ||
    (filter === 'mine' && ownerId === myOwnerId) ||
    (filter === 'other' && ownerId === other?.id) ||
    (filter === 'shared' && ownerId === shared?.id)

  const rows = planned.data.filter((o) => matches(o.owner_id))
  const overdue = rows.filter((o) => o.is_overdue)
  // Pagos de tarjeta (Fase 2C): uno por corte, calculado por la base.
  const cardRows = (cards.data ?? []).filter((c) => Number(c.pending) > 0 && matches(c.owner_id))
  const overdueCards = cardRows.filter((c) => c.status === 'overdue')
  const byStart = new Map<string, { start: string; items: Occurrence[]; cards: CardCommitment[] }>()
  const groupFor = (start: string) => {
    let group = byStart.get(start)
    if (!group) byStart.set(start, (group = { start, items: [], cards: [] }))
    return group
  }
  for (const o of rows.filter((r) => !r.is_overdue)) groupFor(o.fortnight_start).items.push(o)
  for (const c of cardRows.filter((r) => r.status !== 'overdue')) groupFor(fortnightStart(c.due_date)).cards.push(c)
  const groups = [...byStart.values()].sort((a, b) => a.start.localeCompare(b.start))
  const hasItems = (items.data ?? []).length > 0
  const activeItems = (items.data ?? []).filter((i) => !i.archived_at && matches(i.owner_id))
  const archivedItems = (items.data ?? []).filter((i) => i.archived_at && matches(i.owner_id))

  const filterOptions: { value: OwnerFilter; label: string }[] = [
    { value: 'all', label: 'Todo' },
    { value: 'mine', label: 'Lo mío' },
    ...(other ? [{ value: 'other' as const, label: other.display_name }] : []),
    { value: 'shared', label: 'Ahorro común' },
  ]

  return (
    <div className="space-y-6">
      <PageHeader
        title="Planeación"
        description="Lo que esperan recibir y pagar, por quincena."
        action={
          <Link to="/planeacion/nuevo">
            <Button size="sm"><Plus className="h-4 w-4" aria-hidden /> Nuevo</Button>
          </Link>
        }
      />
      <Segmented label="Mostrar" value={filter} onChange={setFilter} options={filterOptions} />
      <Link to="/planeacion/proyeccion" className="flex items-center gap-3 rounded-2xl border border-slate-200 bg-white px-4 py-3 hover:bg-slate-50">
        <LineChart className="h-5 w-5 text-brand-600" aria-hidden />
        <span className="flex-1">
          <span className="block font-medium">Proyección y ¿qué pasa si…?</span>
          <span className="block text-sm text-slate-500">Tu saldo quincena por quincena, 12 meses adelante.</span>
        </span>
      </Link>

      {!hasItems && (
        <Card className="space-y-3">
          <CalendarClock className="h-6 w-6 text-brand-600" aria-hidden />
          <CardTitle>Registra tus ingresos y pagos fijos</CardTitle>
          <CardText>
            Por ejemplo, tu sueldo cada quincena, la renta o el internet cada mes. Con eso FINANCIA calcula cuánto puedes usar hasta tu próximo ingreso.
          </CardText>
          <div className="flex flex-wrap gap-2">
            <Link to="/planeacion/nuevo?tipo=income"><Button>Mi ingreso</Button></Link>
            <Link to="/planeacion/nuevo?tipo=expense"><Button variant="outline">Un pago fijo</Button></Link>
          </div>
        </Card>
      )}
      {(hasItems || cardRows.length > 0) && (
        <>
          {(overdue.length > 0 || overdueCards.length > 0) && (
            <section className="space-y-2">
              <h2 className="flex items-center gap-2 px-1 text-lg font-semibold text-red-700">
                <AlertTriangle className="h-5 w-5" aria-hidden /> Vencidos sin confirmar
              </h2>
              <p className="px-1 text-sm text-slate-600">Siguen contando como comprometidos hasta que los confirmes o los saltes.</p>
              {overdue.length > 0 && <OccurrenceList items={overdue} lookups={lookups} />}
              {overdueCards.length > 0 && <CardCommitmentList items={overdueCards} lookups={lookups} />}
            </section>
          )}
          {groups.map((group) => (
            <section key={group.start} className="space-y-2">
              <h2 className="px-1 text-lg font-semibold first-letter:uppercase">{formatFortnight(group.start)}</h2>
              {group.items.length > 0 && <OccurrenceList items={group.items} lookups={lookups} />}
              {group.cards.length > 0 && <CardCommitmentList items={group.cards} lookups={lookups} />}
            </section>
          ))}
          {groups.length === 0 && overdue.length === 0 && overdueCards.length === 0 && (
            <Card><CardText>No hay nada programado en las próximas quincenas.</CardText></Card>
          )}

          {hasItems && (
            <section className="space-y-2">
              <h2 className="px-1 text-lg font-semibold">Programados</h2>
              <ItemList items={activeItems} lookups={lookups} />
              {archivedItems.length > 0 && (
                <details>
                  <summary className="cursor-pointer px-1 text-sm text-slate-600">Archivados ({archivedItems.length})</summary>
                  <div className="mt-2"><ItemList items={archivedItems} lookups={lookups} /></div>
                </details>
              )}
            </section>
          )}
        </>
      )}
    </div>
  )
}

function ItemList({ items, lookups }: { items: ScheduledItem[]; lookups: Lookups }) {
  if (items.length === 0) return <Card><CardText>No hay programados aquí.</CardText></Card>
  return (
    <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
      {items.map((item) => (
        <Link key={item.id} to={itemPath(item)} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-slate-50">
          <div className="min-w-0">
            <p className="truncate font-medium">{item.title}</p>
            <p className="truncate text-sm text-slate-500">
              {PURPOSE_LABEL[item.purpose]} · {whoLabel(lookups.ownerById.get(item.owner_id), lookups.myOwner?.id)} · {RECURRENCE_LABEL[item.recurrence].split(' (')[0]}
            </p>
          </div>
          <span className={cn('tabular-nums font-semibold', item.direction === 'inflow' && 'text-emerald-700')}>
            {item.expected_amount === null ? 'Por definir' : `${item.amount_is_estimate ? '~' : ''}${formatMoney(item.expected_amount)}`}
          </span>
        </Link>
      ))}
    </div>
  )
}

function CardCommitmentList({ items, lookups }: { items: CardCommitment[]; lookups: Lookups }) {
  return (
    <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
      {items.map((c) => (
        <Link key={`${c.account_id}:${c.cutoff_date}`} to={`/cuentas/${c.account_id}`} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-slate-50">
          <div className="min-w-0">
            <p className="truncate font-medium">Pago de tarjeta · {c.card_name}</p>
            <p className="text-sm text-slate-500">
              <span className="capitalize">{formatShortDay(c.due_date)}</span>
              {c.status === 'overdue' && <span className="ml-1 font-medium text-red-700">· vencido</span>}
              {' · '}corte {formatShortDay(c.cutoff_date)} · {whoLabel(lookups.ownerById.get(c.owner_id), lookups.myOwner?.id)}
              {c.is_estimate && ' · estimado'}
            </p>
          </div>
          <span className={cn('tabular-nums font-semibold', c.status === 'overdue' && 'text-red-700')}>
            {c.is_estimate ? '~' : ''}{formatMoney(c.pending)}
          </span>
        </Link>
      ))}
    </div>
  )
}

function OccurrenceList({ items, lookups }: { items: Occurrence[]; lookups: Lookups }) {
  return (
    <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
      {items.map((o) => <OccurrenceRow key={`${o.item_id}:${o.due_date}`} occurrence={o} lookups={lookups} />)}
    </div>
  )
}

// ---------------------------------------------------------------------
// Una fecha: confirmar, saltar, reabrir, poner importe
// ---------------------------------------------------------------------

function AmountText({ o }: { o: Occurrence }) {
  const inflow = o.direction === 'inflow'
  const tone = inflow ? 'text-emerald-700' : 'text-slate-900'
  if (o.status === 'skipped') return <span className="text-sm text-slate-500">Saltado</span>
  if (o.status === 'confirmed') {
    return (
      <span className="inline-flex items-center gap-1 tabular-nums text-slate-600">
        <Check className="h-4 w-4 text-emerald-600" aria-hidden />
        {formatMoney(o.confirmed_amount)}
      </span>
    )
  }
  if (o.expected_amount === null) return <span className="text-sm font-medium text-amber-700">Por definir</span>
  if (o.status === 'partial') {
    return (
      <span className="text-right">
        <span className={cn('block tabular-nums font-semibold', tone)}>Faltan {formatMoney(o.pending_amount)}</span>
        <span className="block text-xs text-slate-500">de {formatMoney(o.expected_amount)}</span>
      </span>
    )
  }
  return (
    <span className={cn('tabular-nums font-semibold', tone)}>
      {inflow ? '+' : ''}{o.amount_is_estimate ? '~' : ''}{formatMoney(o.pending_amount)}
    </span>
  )
}

type Panel = 'none' | 'confirm' | 'amount'

export function OccurrenceRow({ occurrence: o, lookups, showOwner = true, startConfirming = false }: {
  occurrence: Occurrence
  lookups: Lookups
  showOwner?: boolean
  /** Viene de un aviso "hoy toca" (7A): abre la confirmación prellenada; nada se registra hasta que la persona confirma (D57). */
  startConfirming?: boolean
}) {
  const owner = lookups.ownerById.get(o.owner_id)
  const canManage = canManageOwner(owner, lookups.myOwner?.id)
  const open = o.status === 'pending' || o.status === 'partial'
  const [panel, setPanel] = useState<Panel>(startConfirming && open && canManage ? 'confirm' : 'none')
  const update = useOperation<Record<string, unknown>, { status: string }>('update_occurrence')

  const change = async (action: 'skip' | 'reopen') => {
    try {
      await update.mutateAsync({ p_item_id: o.item_id, p_due_date: o.due_date, p_expected_version: o.occurrence_version, p_action: action })
      toast.success(action === 'skip' ? (o.status === 'partial' ? 'Listo: ya no se espera el resto' : 'Saltado') : 'Se vuelve a esperar')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }

  return (
    <div className="px-4 py-3" data-testid={`fecha-${o.item_id}-${o.due_date}`}>
      <div className="flex items-center gap-3">
        <div className="min-w-0 flex-1">
          <Link to={itemPath({ id: o.item_id, purpose: o.purpose, to_account_id: o.to_account_id })} className="block truncate font-medium hover:underline">{o.title}</Link>
          <p className="truncate text-sm text-slate-500">
            <span className="capitalize">{formatShortDay(o.due_date)}</span>
            {showOwner && ` · ${whoLabel(owner, lookups.myOwner?.id)}`}
            {o.purpose === 'contribution' && ' · aportación'}
            {o.purpose === 'debt_payment' && ' · pago de deuda'}
            {o.purpose === 'agreement_payment' && ' · acuerdo entre ustedes'}
            {o.purpose === 'agreement_receivable' && ' · por cobrar (no cuenta en tu disponible)'}
            {o.purpose === 'tanda_contribution' && ' · aportación a la tanda'}
            {o.purpose === 'tanda_collect' && ' · lo que deben aportar otros (no es tuyo ni cuenta en tu disponible)'}
            {o.purpose === 'tanda_turn' && ' · te la entregan en tu turno (no cuenta en tu disponible)'}
            {o.purpose === 'tanda_share_contribution' && ' · aportación a la tanda'}
            {o.purpose === 'tanda_share_turn' && ' · por cobrar: no cuenta en tu disponible'}
            {o.is_overdue && <span className="ml-1 font-medium text-red-700">· vencido</span>}
            {o.status === 'partial' && <span className="ml-1">· {STATUS_LABEL.partial.toLowerCase()}</span>}
          </p>
        </div>
        <AmountText o={o} />
      </div>

      {canManage && panel === 'none' && open && o.purpose === 'debt_payment' && o.to_account_id && (
        <div className="mt-2 flex flex-wrap gap-2">
          <Link to={`/deudas/${o.to_account_id}?pagar=${o.due_date}`}><Button size="sm">Registrar pago</Button></Link>
          {o.expected_amount === null && <Button size="sm" variant="outline" onClick={() => setPanel('amount')}>Poner importe</Button>}
          <Button size="sm" variant="ghost" loading={update.isPending} onClick={() => change('skip')}>
            {o.status === 'partial' ? 'Ya no se espera el resto' : 'Saltar esta vez'}
          </Button>
        </div>
      )}
      {canManage && panel === 'none' && open && (o.purpose === 'tanda_contribution' || o.purpose === 'tanda_share_contribution') && (
        <div className="mt-2 flex flex-wrap gap-2">
          <Link to={itemPath({ id: o.item_id, purpose: o.purpose, to_account_id: null })}><Button size="sm">Ir a la tanda</Button></Link>
        </div>
      )}
      {canManage && panel === 'none' && open && o.purpose === 'agreement_payment' && (
        <div className="mt-2 flex flex-wrap gap-2">
          <Link to={`/acuerdos/${o.item_id}?pagar=1`}><Button size="sm">Registrar pago</Button></Link>
        </div>
      )}
      {canManage && panel === 'none' && (open || o.is_waived) && !(open && o.purpose === 'debt_payment') && !isAgreement(o.purpose) && !isTanda(o.purpose) && (
        <div className="mt-2 flex flex-wrap gap-2">
          {open && o.expected_amount !== null && (
            <Button size="sm" onClick={() => setPanel('confirm')}>{o.direction === 'inflow' ? 'Ya llegó' : 'Ya lo pagué'}</Button>
          )}
          {open && o.expected_amount === null && (
            <>
              <Button size="sm" onClick={() => setPanel('amount')}>Poner importe</Button>
              <Button size="sm" variant="outline" onClick={() => setPanel('confirm')}>{o.direction === 'inflow' ? 'Ya llegó' : 'Ya lo pagué'}</Button>
            </>
          )}
          {open && (
            <Button size="sm" variant="ghost" loading={update.isPending} onClick={() => change('skip')}>
              {o.status === 'partial' ? 'Ya no se espera el resto' : 'Saltar esta vez'}
            </Button>
          )}
          {o.is_waived && (
            <Button size="sm" variant="ghost" loading={update.isPending} onClick={() => change('reopen')}>Reabrir</Button>
          )}
        </div>
      )}
      {panel === 'confirm' && <ConfirmForm o={o} lookups={lookups} onDone={() => setPanel('none')} />}
      {panel === 'amount' && <SetAmountForm o={o} onDone={() => setPanel('none')} />}
    </div>
  )
}

function ConfirmForm({ o, lookups, onDone }: { o: Occurrence; lookups: Lookups; onDone: () => void }) {
  const confirm = useOperation<Record<string, unknown>, { transaction_id: string; transaction_version: number; status: string }>('confirm_occurrence')
  const fromOptions = accountsFor(o.purpose, o.owner_id, lookups)
  const toOptions = o.purpose === 'contribution' ? sharedAccounts(lookups) : []
  const categories = lookups.categories.filter(
    (c) => o.purpose !== 'contribution' && c.kind === o.purpose && !c.is_member_internal && !c.system_key && (!c.archived_at || c.id === o.category_id),
  )

  const [amount, setAmount] = useState(o.pending_amount ? String(o.pending_amount) : '')
  const [date, setDate] = useState(todayMx())
  const [accountId, setAccountId] = useState(fromOptions.some((a) => a.id === o.account_id) ? o.account_id! : (fromOptions[0]?.id ?? ''))
  const [toAccountId, setToAccountId] = useState(toOptions.some((a) => a.id === o.to_account_id) ? o.to_account_id! : (toOptions[0]?.id ?? ''))
  const [categoryId, setCategoryId] = useState(o.category_id ?? '')
  const [rest, setRest] = useState<'pending' | 'done'>('pending')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const normalized = parseAmountInput(amount)
    const next: Record<string, string> = {}
    if (!normalized) next.amount = 'Escribe una cantidad mayor a cero.'
    if (!accountId) next.account = 'No hay una cuenta válida.'
    if (o.purpose === 'contribution' && !toAccountId) next.to = 'No hay una cuenta del ahorro común.'
    if (o.purpose !== 'contribution' && !categoryId) next.category = 'Elige una categoría.'
    if (!date) next.date = 'Elige una fecha.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      const response = await confirm.mutateAsync({
        p_item_id: o.item_id,
        p_due_date: o.due_date,
        p_expected_version: o.occurrence_version,
        p_amount: normalized,
        p_operation_date: date,
        p_account_id: accountId,
        p_to_account_id: o.purpose === 'contribution' ? toAccountId : null,
        p_category_id: o.purpose === 'contribution' ? null : categoryId,
        p_complete: rest === 'done',
      })
      const created = response.result
      toast.success(created.status === 'partial' ? 'Registrado. Queda pendiente el resto.' : 'Registrado', {
        duration: 5000,
        action: {
          label: 'Deshacer',
          onClick: () => {
            callRpc('void_transaction', {
              p_request_id: crypto.randomUUID(),
              p_transaction_id: created.transaction_id,
              p_expected_version: created.transaction_version,
              p_reason: 'Deshacer',
            })
              .then(() => toast('Movimiento anulado; vuelve a estar pendiente'))
              .catch((error: Error) => toast.error(error.message))
          },
        },
      })
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  const label = (a: Account) => accountLabel(a, lookups.ownerById)

  return (
    <form onSubmit={onSubmit} className="mt-3 space-y-3 rounded-xl bg-slate-50 p-3" noValidate>
      {confirm.error && (
        <Notice tone="error">
          {confirm.error.code === 'conflict' ? 'La otra persona acaba de cambiar esta fecha. Revisa la lista actualizada.' : confirm.error.message}
        </Notice>
      )}
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Importe real" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount} />
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
      </div>
      <SelectField label={o.direction === 'inflow' ? '¿A qué cuenta llegó?' : '¿Con qué pagaste?'} value={accountId} onChange={(e) => setAccountId(e.target.value)} error={errors.account}>
        {fromOptions.length === 0 && <option value="">No hay cuentas disponibles</option>}
        {fromOptions.map((a) => <option key={a.id} value={a.id}>{label(a)}</option>)}
      </SelectField>
      {o.purpose === 'contribution' ? (
        <SelectField label="Cuenta del ahorro común" value={toAccountId} onChange={(e) => setToAccountId(e.target.value)} error={errors.to}>
          {toOptions.length === 0 && <option value="">No hay cuentas del ahorro común</option>}
          {toOptions.map((a) => <option key={a.id} value={a.id}>{label(a)}</option>)}
        </SelectField>
      ) : (
        <SelectField label="Categoría" value={categoryId} onChange={(e) => setCategoryId(e.target.value)} error={errors.category}>
          <option value="">Elige…</option>
          {categories.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
        </SelectField>
      )}
      {o.expected_amount !== null && (
        <fieldset className="space-y-1 text-sm">
          <legend className="font-medium text-slate-700">Si fue menos de lo esperado, el resto…</legend>
          <label className="flex items-center gap-2"><input type="radio" name={`rest-${o.item_id}-${o.due_date}`} checked={rest === 'pending'} onChange={() => setRest('pending')} /> Sigue pendiente</label>
          <label className="flex items-center gap-2"><input type="radio" name={`rest-${o.item_id}-${o.due_date}`} checked={rest === 'done'} onChange={() => setRest('done')} /> Ya no se espera</label>
        </fieldset>
      )}
      <div className="flex gap-2">
        <Button type="submit" size="sm" loading={confirm.isPending}>Registrar</Button>
        <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
      </div>
    </form>
  )
}

function SetAmountForm({ o, onDone }: { o: Occurrence; onDone: () => void }) {
  const update = useOperation<Record<string, unknown>, unknown>('update_occurrence')
  const [amount, setAmount] = useState('')
  const [error, setError] = useState<string>()
  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const normalized = parseAmountInput(amount)
    if (!normalized) return setError('Escribe una cantidad mayor a cero.')
    try {
      await update.mutateAsync({ p_item_id: o.item_id, p_due_date: o.due_date, p_expected_version: o.occurrence_version, p_action: 'set_amount', p_amount: normalized })
      toast.success('Importe guardado para esta fecha')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }
  return (
    <form onSubmit={onSubmit} className="mt-3 space-y-3 rounded-xl bg-slate-50 p-3" noValidate>
      {update.error && <Notice tone="error">{update.error.message}</Notice>}
      <Field label={`Importe para el ${formatDay(o.due_date)}`} inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={error} hint="Solo para esta fecha. Desde ahora cuenta como compromiso." />
      <div className="flex gap-2">
        <Button type="submit" size="sm" loading={update.isPending}>Guardar</Button>
        <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
      </div>
    </form>
  )
}

// ---------------------------------------------------------------------
// Alta y edición de programados
// ---------------------------------------------------------------------

export function NewScheduledItemPage() {
  const [params] = useSearchParams()
  const navigate = useNavigate()
  const tipo = params.get('tipo')
  const initial: Purpose = tipo === 'income' || tipo === 'contribution' ? tipo : 'expense'
  return (
    <div className="space-y-6">
      <PageHeader title="Nuevo programado" description="Un ingreso que esperas o un pago que tienes que hacer." />
      <Card>
        <ScheduledItemForm initialPurpose={initial} onDone={() => navigate('/planeacion', { replace: true })} />
      </Card>
    </div>
  )
}

const RECURRENCES: Recurrence[] = ['monthly', 'semimonthly', 'biweekly', 'weekly', 'once']

function recurrenceHint(recurrence: Recurrence): string {
  switch (recurrence) {
    case 'monthly': return 'Se repite el mismo día cada mes. Si un mes no tiene ese día (ej. 31), se usa el último.'
    case 'semimonthly': return 'Se repite el día 15 y el último día de cada mes, a partir de esta fecha.'
    case 'biweekly': return 'Se repite cada 14 días a partir de esta fecha.'
    case 'weekly': return 'Se repite cada 7 días a partir de esta fecha.'
    default: return 'Solo esta fecha.'
  }
}

function ScheduledItemForm({ item, initialPurpose = 'expense', onDone }: { item?: ScheduledItem; initialPurpose?: Purpose; onDone: () => void }) {
  const { householdId } = useMembership()
  const lookups = useLookups()
  const myOwnerId = lookups.myOwner?.id ?? ''
  const shared = lookups.owners.find((o) => o.kind === 'shared')

  const [purpose, setPurpose] = useState<Purpose>(item?.purpose ?? initialPurpose)
  const [ownerId, setOwnerId] = useState(item?.owner_id ?? myOwnerId)
  const [title, setTitle] = useState(item?.title ?? '')
  const [amount, setAmount] = useState(item?.expected_amount != null ? String(item.expected_amount) : '')
  const [unknown, setUnknown] = useState(item ? item.expected_amount === null : false)
  const [estimate, setEstimate] = useState(item?.amount_is_estimate ?? false)
  const [recurrence, setRecurrence] = useState<Recurrence>(item?.recurrence ?? 'monthly')
  const [startsOn, setStartsOn] = useState(item?.starts_on ?? todayMx())
  const [endsOn, setEndsOn] = useState(item?.ends_on ?? '')
  const [accountId, setAccountId] = useState(item?.account_id ?? '')
  const [toAccountId, setToAccountId] = useState(item?.to_account_id ?? '')
  const [categoryId, setCategoryId] = useState(item?.category_id ?? '')
  const [notes, setNotes] = useState(item?.notes ?? '')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const create = useOperation<Record<string, unknown>, { id: string }>('create_scheduled_item')
  const update = useOperation<Record<string, unknown>, { id: string }>('update_scheduled_item')
  const operation = item ? update : create

  if (lookups.loading) return <Loading />

  // ownerId puede estar vacío si el formulario se abrió antes de cargar los datos.
  const effectiveOwner = purpose === 'contribution' ? myOwnerId : ownerId || myOwnerId
  const fromOptions = accountsFor(purpose, effectiveOwner, lookups)
  const keepCurrent = item?.account_id && !fromOptions.some((a) => a.id === item.account_id) ? lookups.accountById.get(item.account_id) : undefined
  const accountOptions = keepCurrent ? [...fromOptions, keepCurrent] : fromOptions
  const toOptions = sharedAccounts(lookups)
  const effectiveTo = toOptions.some((a) => a.id === toAccountId) ? toAccountId : (toOptions[0]?.id ?? '')
  const categories = lookups.categories.filter(
    (c) => purpose !== 'contribution' && c.kind === purpose && !c.is_member_internal && !c.system_key && (!c.archived_at || c.id === item?.category_id),
  )

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const normalized = unknown ? null : parseAmountInput(amount)
    if (!title.trim()) next.title = 'Escribe un nombre.'
    if (!unknown && !normalized) next.amount = 'Escribe una cantidad mayor a cero, o marca "Por definir".'
    if (purpose !== 'contribution' && !categoryId) next.category = 'Elige una categoría.'
    if (purpose === 'contribution' && !effectiveTo) next.to = 'Primero creen una cuenta del ahorro común.'
    if (!item && !startsOn) next.startsOn = 'Elige una fecha.'
    if (endsOn && endsOn < (item?.starts_on ?? startsOn)) next.endsOn = 'Debe ser igual o posterior a la primera fecha.'
    setErrors(next)
    if (Object.keys(next).length > 0) return

    const common = {
      p_title: title.trim(),
      p_expected_amount: normalized,
      p_ends_on: recurrence === 'once' || !endsOn ? null : endsOn,
      p_amount_is_estimate: !unknown && estimate,
      p_account_id: accountOptions.some((a) => a.id === accountId) ? accountId : null,
      p_to_account_id: purpose === 'contribution' ? effectiveTo : null,
      p_category_id: purpose === 'contribution' ? null : categoryId,
      p_notes: notes.trim() || null,
    }
    try {
      if (item) {
        await update.mutateAsync({ p_item_id: item.id, p_expected_version: item.version, ...common })
        toast.success('Cambios guardados')
      } else {
        await create.mutateAsync({
          p_household_id: householdId,
          p_purpose: purpose,
          p_owner_id: effectiveOwner,
          p_recurrence: recurrence,
          p_starts_on: startsOn,
          ...common,
        })
        toast.success('Programado guardado')
      }
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate>
      {operation.error && (
        <Notice tone="error">
          {operation.error.code === 'conflict' ? 'Alguien cambió este programado hace un momento. Vuelve a abrirlo.' : operation.error.message}
        </Notice>
      )}

      {!item && (
        <Segmented
          label="Tipo"
          value={purpose}
          onChange={(value) => { setPurpose(value); setCategoryId(''); setAccountId(''); setErrors({}) }}
          options={[
            { value: 'income', label: 'Ingreso' },
            { value: 'expense', label: 'Pago' },
            { value: 'contribution', label: 'Aportación al ahorro común' },
          ]}
        />
      )}
      {!item && purpose !== 'contribution' && shared && (
        <SelectField label="¿De quién es?" value={effectiveOwner} onChange={(e) => { setOwnerId(e.target.value); setAccountId('') }}>
          <option value={myOwnerId}>Mío</option>
          <option value={shared.id}>Ahorro común (de las dos personas)</option>
        </SelectField>
      )}
      {purpose === 'contribution' && !item && (
        <p className="text-sm text-slate-600">Cuenta como compromiso en tu vista personal; en "Juntos" no, porque el dinero se queda entre ustedes.</p>
      )}

      <Field label="Nombre" maxLength={80} placeholder={purpose === 'income' ? 'Ej. Sueldo' : purpose === 'expense' ? 'Ej. Internet, Renta' : 'Ej. Ahorro de la quincena'}
        value={title} onChange={(e) => setTitle(e.target.value)} error={errors.title} />

      <div className="space-y-2">
        <Field label="Importe" inputMode="decimal" placeholder="0.00" disabled={unknown} value={unknown ? '' : amount}
          onChange={(e) => setAmount(e.target.value)} error={errors.amount} />
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" className="h-5 w-5" checked={unknown} onChange={(e) => setUnknown(e.target.checked)} />
          Por definir (aún no sé cuánto será; no cuenta como compromiso)
        </label>
        {!unknown && (
          <label className="flex items-center gap-2 text-sm">
            <input type="checkbox" className="h-5 w-5" checked={estimate} onChange={(e) => setEstimate(e.target.checked)} />
            Es un importe aproximado
          </label>
        )}
      </div>

      {item ? (
        <p className="text-sm text-slate-600">
          {RECURRENCE_LABEL[item.recurrence]}, desde el {formatDay(item.starts_on)}. Para cambiar la repetición o la primera fecha, archiva este y crea uno nuevo.
        </p>
      ) : (
        <div className="grid gap-4 sm:grid-cols-2">
          <SelectField label="¿Se repite?" value={recurrence} onChange={(e) => setRecurrence(e.target.value as Recurrence)} hint={recurrenceHint(recurrence)}>
            {RECURRENCES.map((r) => <option key={r} value={r}>{RECURRENCE_LABEL[r]}</option>)}
          </SelectField>
          <Field label={recurrence === 'once' ? 'Fecha' : 'Primera fecha'} type="date" value={startsOn} onChange={(e) => setStartsOn(e.target.value)} error={errors.startsOn} />
        </div>
      )}
      {(item ? item.recurrence : recurrence) !== 'once' && (
        <Field label="¿Hasta cuándo? (opcional)" type="date" value={endsOn} onChange={(e) => setEndsOn(e.target.value)} error={errors.endsOn}
          hint="Déjalo vacío si no tiene fin." />
      )}

      {purpose !== 'contribution' && (
        <SelectField label="Categoría" value={categoryId} onChange={(e) => setCategoryId(e.target.value)} error={errors.category}>
          <option value="">Elige…</option>
          {categories.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
        </SelectField>
      )}
      <SelectField label={purpose === 'income' ? 'Cuenta donde llega (opcional)' : 'Cuenta con la que se paga (opcional)'} value={accountOptions.some((a) => a.id === accountId) ? accountId : ''}
        onChange={(e) => setAccountId(e.target.value)}>
        <option value="">Sin definir</option>
        {accountOptions.map((a) => <option key={a.id} value={a.id}>{accountLabel(a, lookups.ownerById)}</option>)}
      </SelectField>
      {purpose === 'contribution' && (
        <SelectField label="Cuenta del ahorro común" value={effectiveTo} onChange={(e) => setToAccountId(e.target.value)} error={errors.to}>
          {toOptions.length === 0 && <option value="">No hay cuentas del ahorro común</option>}
          {toOptions.map((a) => <option key={a.id} value={a.id}>{accountLabel(a, lookups.ownerById)}</option>)}
        </SelectField>
      )}
      <Field label="Notas (opcional)" maxLength={500} value={notes} onChange={(e) => setNotes(e.target.value)} />

      <div className="flex gap-2">
        <Button type="submit" className="flex-1" loading={operation.isPending}>{item ? 'Guardar cambios' : 'Guardar'}</Button>
        {item && <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>}
      </div>
    </form>
  )
}

// ---------------------------------------------------------------------
// Detalle de un programado
// ---------------------------------------------------------------------

export function ScheduledItemPage() {
  const { id = '' } = useParams()
  const [params] = useSearchParams()
  const lookups = useLookups()
  const items = useScheduledItems()
  const range = useCalendarRange()
  // Desde un aviso (?confirmar=fecha): si la fecha ya pasó, el calendario empieza ahí para mostrarla.
  const confirmDate = /^\d{4}-\d{2}-\d{2}$/.test(params.get('confirmar') ?? '') ? params.get('confirmar')! : null
  const from = confirmDate && confirmDate < range.from ? confirmDate : range.from
  const to = range.to
  const planned = usePlanned(from, to)
  const [editing, setEditing] = useState(false)
  const archive = useOperation<Record<string, unknown>, unknown>('set_scheduled_item_archived')

  if (lookups.loading || items.isPending) return <Loading />
  const item = items.data?.find((i) => i.id === id)
  if (!item) return <Notice tone="error">No encontramos este programado.</Notice>
  if (item.purpose === 'debt_payment' && item.to_account_id) return <Navigate to={`/deudas/${item.to_account_id}`} replace />

  const owner = lookups.ownerById.get(item.owner_id)
  const canManage = canManageOwner(owner, lookups.myOwner?.id)
  const dates = (planned.data ?? []).filter((o) => o.item_id === item.id)
  const account = item.account_id ? lookups.accountById.get(item.account_id) : undefined
  const category = item.category_id ? lookups.categoryById.get(item.category_id) : undefined

  const toggleArchive = async () => {
    try {
      await archive.mutateAsync({ p_item_id: item.id, p_expected_version: item.version, p_archived: !item.archived_at })
      toast.success(item.archived_at ? 'Programado reactivado' : 'Programado archivado: ya no cuenta en la planeación')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">{PURPOSE_LABEL[item.purpose]} · {whoLabel(owner, lookups.myOwner?.id)}</p>
        <h1 className="text-2xl font-semibold">{item.title}</h1>
        <p className={cn('mt-2 text-3xl font-bold tabular-nums', item.direction === 'inflow' && 'text-emerald-700')}>
          {item.expected_amount === null ? 'Por definir' : `${item.amount_is_estimate ? '~' : ''}${formatMoney(item.expected_amount)}`}
        </p>
        <p className="mt-1 text-sm text-slate-600">
          {RECURRENCE_LABEL[item.recurrence]} · desde el {formatDay(item.starts_on)}
          {item.ends_on && ` hasta el ${formatDay(item.ends_on)}`}
        </p>
        <p className="text-sm text-slate-600">
          {category && `${category.name} · `}{account ? accountLabel(account, lookups.ownerById) : 'Cuenta sin definir'}
        </p>
        {item.notes && <p className="mt-1 text-sm text-slate-600">{item.notes}</p>}
        {item.archived_at && <p className="mt-1 text-sm font-medium text-slate-500">Archivado: no cuenta en la planeación.</p>}
      </div>

      {canManage && !editing && (
        <div className="flex flex-wrap gap-2">
          {!item.archived_at && <Button variant="outline" size="sm" onClick={() => setEditing(true)}>Editar</Button>}
          <Button variant="ghost" size="sm" loading={archive.isPending} onClick={toggleArchive}>{item.archived_at ? 'Reactivar' : 'Archivar'}</Button>
        </div>
      )}
      {canManage && !editing && !item.archived_at && item.purpose === 'expense' && owner?.id === lookups.myOwner?.id && (
        <Card className="space-y-2">
          <CardText>¿Este pago es una tanda en la que participas? Pásalo a Tandas: tus aportaciones dejan de contar como gasto y ves cuánto te deben o debes.</CardText>
          <Link to={`/tandas/ajena/nueva?desde=${item.id}`}><Button size="sm" variant="outline">Pasar a Tandas</Button></Link>
        </Card>
      )}
      {!canManage && (
        <Notice>Solo {whoLabel(owner, undefined)} puede cambiar o confirmar este programado.</Notice>
      )}
      {canManage && editing && (
        <Card><ScheduledItemForm item={item} onDone={() => setEditing(false)} /></Card>
      )}

      {!item.archived_at && (
        <section className="space-y-2">
          <h2 className="text-lg font-semibold">Próximas fechas</h2>
          {planned.isPending ? (
            <Loading />
          ) : dates.length === 0 ? (
            <Card><CardText>No hay fechas en los próximos meses.</CardText></Card>
          ) : (
            <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
              {dates.map((o) => <OccurrenceRow key={o.due_date} occurrence={o} lookups={lookups} showOwner={false} startConfirming={o.due_date === confirmDate} />)}
            </div>
          )}
        </section>
      )}
    </div>
  )
}
