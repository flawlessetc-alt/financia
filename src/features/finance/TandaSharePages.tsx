import { ChevronRight } from 'lucide-react'
import { useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { SelectField } from '@/components/ui/select'
import { formatDay, formatShortDay, todayMx } from '@/lib/dates'
import { absText, formatMoney, isNegative, parseAmountInput } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { cn } from '@/lib/utils'
import { type Account, usableAccounts } from './data'
import { useScheduledItems } from './planning'
import {
  TANDA_FREQUENCY_LABEL,
  type TandaFrequency,
  type TandaShareDetail,
  type TandaShareIssue,
  type TandaShareMovement,
  type TandaShareRound,
  type TandaShareSummary,
  useTandaShareDetail,
  useTandaSharesOverview,
} from './tandas'
import { Loading, PageHeader, useLookups } from './ui'

// Tandas que organiza alguien de fuera y en las que participas (4C).
// Los importes llegan calculados por la base; aquí no se suman ni restan.

type Lookups = ReturnType<typeof useLookups>

const MONEY_KINDS: Account['kind'][] = ['cash', 'checking', 'savings']
const FREQUENCIES: TandaFrequency[] = ['weekly', 'biweekly', 'semimonthly', 'monthly']

function myMoneyAccounts(lookups: Lookups): Account[] {
  return usableAccounts(lookups.accounts).filter((a) => a.owner_id === lookups.myOwner?.id && MONEY_KINDS.includes(a.kind))
}

/** Comparación para mostrar u ocultar (no es aritmética de dinero). */
function isPositive(value: number | string | null | undefined): boolean {
  return Number(value ?? 0) > 0
}

/** "La tanda te debe $X", "Le debes a la tanda $X" o "En paz" (sin aritmética). */
export function shareBalanceText(s: Pick<TandaShareSummary, 'balance' | 'is_mine'>): string {
  const value = String(s.balance)
  if (Number(s.balance) === 0) return 'En paz'
  const amount = formatMoney(absText(value))
  if (isNegative(value)) return s.is_mine ? `Le debes a la tanda ${amount}` : `Le debe a la tanda ${amount}`
  return s.is_mine ? `La tanda te debe ${amount}` : `La tanda le debe ${amount}`
}

function roundsText(rounds: number[]): string {
  return rounds.length === 1 ? `tu turno es la ronda ${rounds[0]}` : `tus turnos son las rondas ${rounds.join(', ')}`
}

// ---------------------------------------------------------------------
// Sección de la lista de Tandas
// ---------------------------------------------------------------------

export function TandaSharesSection() {
  const overview = useTandaSharesOverview()
  if (overview.isPending) return null
  if (overview.error) return <Notice tone="error">{overview.error.message}</Notice>
  const shares = overview.data.shares
  return (
    <section className="space-y-2" aria-label="Tandas en las que participas">
      <div className="flex items-center justify-between gap-2 px-1">
        <h2 className="text-lg font-semibold">Tandas en las que participas</h2>
        <Link to="/tandas/ajena/nueva" className="text-sm font-medium text-brand-700">Agregar</Link>
      </div>
      {shares.length === 0 ? (
        <Card>
          <CardText>¿Entras a una tanda que organiza alguien más? Regístrala aquí: lo que aportas no es gasto y tu turno no es ingreso; ves cuánto te debe la tanda o cuánto le debes.</CardText>
        </Card>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {shares.map((s) => <ShareRow key={s.id} share={s} />)}
        </div>
      )}
    </section>
  )
}

function ShareRow({ share: s }: { share: TandaShareSummary }) {
  return (
    <Link to={`/tandas/ajenas/${s.id}`} className="flex items-center gap-3 px-4 py-3 hover:bg-slate-50" aria-label={`Tanda ${s.name}`} data-testid="tanda-ajena">
      <div className="min-w-0 flex-1">
        <p className="font-medium">{s.name}{s.status === 'closed' && <span className="ml-2 text-xs font-normal text-slate-500">Cerrada</span>}</p>
        <p className="text-sm text-slate-500">Organiza {s.organizer} · {formatMoney(s.turn_amount)} por turno · {TANDA_FREQUENCY_LABEL[s.frequency].split(' (')[0]}</p>
        {s.status === 'active' && s.next_contribution && (
          <p className="text-sm text-slate-600">Próxima aportación: {formatShortDay(s.next_contribution.due_on)} · {formatMoney(s.next_contribution.pending)}</p>
        )}
        {isPositive(s.overdue) && <p className="text-sm font-medium text-red-700">Atrasado {formatMoney(s.overdue)}</p>}
      </div>
      <p className={cn('text-right text-sm tabular-nums', isNegative(String(s.balance)) && 'text-red-700')}>{shareBalanceText(s)}</p>
      <ChevronRight className="h-4 w-4 text-slate-400" aria-hidden />
    </Link>
  )
}

/** En Deudas: lo que le debes a una tanda después de recibir tu turno. */
export function TandaShareDebts() {
  const overview = useTandaSharesOverview()
  const owing = (overview.data?.shares ?? []).filter((s) => s.status === 'active' && isNegative(String(s.balance)))
  if (owing.length === 0) return null
  return (
    <section className="space-y-2" aria-label="Deudas con tandas">
      <h2 className="px-1 text-lg font-semibold">Tandas</h2>
      <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
        {owing.map((s) => (
          <Link key={s.id} to={`/tandas/ajenas/${s.id}`} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-slate-50" data-testid="deuda-tanda">
            <div className="min-w-0">
              <p className="truncate font-medium">{s.name}</p>
              <p className="text-sm text-slate-500">
                Organiza {s.organizer}{s.is_mine ? '' : ' · de la otra persona'}
                {s.next_contribution && ` · próxima aportación ${formatShortDay(s.next_contribution.due_on)}`}
              </p>
            </div>
            <span className="tabular-nums font-semibold">{formatMoney(absText(String(s.balance)))}</span>
          </Link>
        ))}
      </div>
      <p className="px-1 text-xs text-slate-500">Ya recibiste tu turno: lo que falta aportar es lo que le debes a la tanda. No está sumado en el total de arriba.</p>
    </section>
  )
}

// ---------------------------------------------------------------------
// Alta
// ---------------------------------------------------------------------

export function NewTandaSharePage() {
  const lookups = useLookups()
  const items = useScheduledItems()
  const [params] = useSearchParams()
  const sourceId = params.get('desde')
  if (lookups.loading || (sourceId && items.isPending)) return <Loading />
  const source = sourceId ? items.data?.find((i) => i.id === sourceId && !i.archived_at && i.purpose === 'expense') : undefined
  if (sourceId && !source) return <Notice tone="error">No encontramos ese pago programado (o ya se pasó a Tandas).</Notice>
  return (
    <div className="space-y-6">
      <PageHeader
        title="Tanda en la que participas"
        description="La organiza alguien más. Lo que aportas sale de tu cuenta y no es gasto; lo que recibes en tu turno no es ingreso."
      />
      <NewShareForm lookups={lookups} source={source} />
    </div>
  )
}

type Source = NonNullable<ReturnType<typeof useScheduledItems>['data']>[number]

function NewShareForm({ lookups, source }: { lookups: Lookups; source: Source | undefined }) {
  const { householdId } = useMembership()
  const navigate = useNavigate()
  const create = useOperation<Record<string, unknown>, { id: string; reclassified: number; kept: number }>('create_tanda_share')
  const me = lookups.myOwner
  const sourceFrequency = source && FREQUENCIES.includes(source.recurrence as TandaFrequency) ? (source.recurrence as TandaFrequency) : 'monthly'
  const [name, setName] = useState(source?.title ?? '')
  const [organizer, setOrganizer] = useState('')
  const [amount, setAmount] = useState(source?.expected_amount != null ? String(source.expected_amount) : '')
  const [frequency, setFrequency] = useState<TandaFrequency>(sourceFrequency)
  const [first, setFirst] = useState(source?.starts_on ?? todayMx())
  const [count, setCount] = useState('10')
  const [mine, setMine] = useState<number[]>([])
  const [errors, setErrors] = useState<Record<string, string>>({})

  if (!me) return <CardText>No encontramos tu titular en el espacio.</CardText>
  const total = Number.parseInt(count, 10)
  const validCount = Number.isInteger(total) && total >= 2 && total <= 60
  const toggle = (round: number) => setMine((list) => (list.includes(round) ? list.filter((r) => r !== round) : [...list, round].sort((a, b) => a - b)))

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!name.trim()) next.name = 'Escribe un nombre para la tanda.'
    if (!organizer.trim()) next.organizer = '¿Quién organiza la tanda?'
    if (value === null) next.amount = 'Escribe cuánto se aporta por turno.'
    if (!first) next.first = 'Elige la fecha de la primera ronda.'
    if (!validCount) next.count = 'Escribe cuántos turnos tiene la tanda (de 2 a 60).'
    const rounds = mine.filter((r) => validCount && r <= total)
    if (rounds.length === 0) next.rounds = 'Marca cuál es tu turno.'
    else if (validCount && rounds.length >= total) next.rounds = 'No todos los turnos pueden ser tuyos.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      const response = await create.mutateAsync({
        p_household_id: householdId,
        p_owner_id: me.id,
        p_name: name.trim(),
        p_organizer_counterparty_id: null,
        p_organizer_name: organizer.trim(),
        p_turn_amount: value,
        p_frequency: frequency,
        p_first_round_on: first,
        p_turns_count: total,
        p_my_rounds: rounds,
        p_source_item_id: source?.id ?? null,
        p_notes: null,
      })
      const r = response.result
      toast.success(source
        ? `Tanda registrada. ${r.reclassified === 1 ? '1 pago pasó' : `${r.reclassified} pagos pasaron`} a aportaciones${r.kept > 0 ? `; ${r.kept} conciliado${r.kept === 1 ? '' : 's'} se quedan como gasto` : ''}.`
        : 'Tanda registrada')
      navigate(`/tandas/ajenas/${r.id}`, { replace: true })
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  const createError = create.error
    ? create.error.code === 'invalid_input' && create.error.detail === 'first_round_on'
      ? frequency === 'semimonthly'
        ? 'En una tanda quincenal la primera ronda es un día 15 o un fin de mes.'
        : 'Revisa la fecha de la primera ronda.'
      : create.error.message
    : null

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Nueva tanda en la que participas">
      {source && (
        <Notice>
          Vas a pasar el pago programado «{source.title}» a Tandas. Lo que ya pagaste se vuelve aportación (deja de contar como gasto), salvo lo que esté en un periodo conciliado. El programado se archiva.
        </Notice>
      )}
      {createError && <Notice tone="error">{createError}</Notice>}
      <Field label="Nombre" value={name} onChange={(e) => setName(e.target.value)} error={errors.name} placeholder="Tanda de la oficina" />
      <Field label="¿Quién la organiza?" value={organizer} onChange={(e) => setOrganizer(e.target.value)} error={errors.organizer} placeholder="Nombre" />
      <Field label="Aportación por turno" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount}
        hint="Si tienes dos turnos, aportas dos veces en cada ronda." />
      <SelectField label="¿Cada cuánto?" value={frequency} onChange={(e) => setFrequency(e.target.value as TandaFrequency)}>
        {FREQUENCIES.map((f) => <option key={f} value={f}>{TANDA_FREQUENCY_LABEL[f]}</option>)}
      </SelectField>
      <Field label="Fecha de la primera ronda" type="date" value={first} onChange={(e) => setFirst(e.target.value)} error={errors.first} />
      <Field label="¿Cuántos turnos tiene la tanda?" inputMode="numeric" value={count} onChange={(e) => setCount(e.target.value.replace(/\D/g, ''))} error={errors.count} />
      {validCount && (
        <fieldset className="space-y-2">
          <legend className="text-sm font-medium">¿Cuál es tu turno?</legend>
          {errors.rounds && <p className="text-sm text-red-700" role="alert">{errors.rounds}</p>}
          <div className="flex flex-wrap gap-2">
            {Array.from({ length: total }, (_, i) => i + 1).map((r) => (
              <label key={r} className={cn('flex cursor-pointer items-center gap-1 rounded-lg border px-3 py-1.5 text-sm', mine.includes(r) ? 'border-brand-600 bg-brand-50 font-medium' : 'border-slate-200 bg-white')}>
                <input type="checkbox" className="sr-only" checked={mine.includes(r)} onChange={() => toggle(r)} aria-label={`Ronda ${r}`} />
                {r}
              </label>
            ))}
          </div>
          <CardText>Marca una ronda por cada turno tuyo.</CardText>
        </fieldset>
      )}
      <Button type="submit" className="w-full" loading={create.isPending}>{source ? 'Pasar a Tandas' : 'Registrar tanda'}</Button>
    </form>
  )
}

// ---------------------------------------------------------------------
// Detalle
// ---------------------------------------------------------------------

type Panel = 'none' | 'contribute' | 'payout' | 'writeoff' | 'close'

export function TandaShareDetailPage() {
  const { shareId = '' } = useParams()
  const lookups = useLookups()
  const detail = useTandaShareDetail(shareId)
  const [panel, setPanel] = useState<Panel>('none')

  if (lookups.loading || detail.isPending) return <Loading />
  if (detail.error) return <Notice tone="error">{detail.error.message}</Notice>
  const s = detail.data
  const owner = lookups.ownerById.get(s.owner_id)
  const active = s.status === 'active'
  const close = () => setPanel('none')
  const balanceNegative = isNegative(String(s.balance))

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">Organiza {s.organizer} · {TANDA_FREQUENCY_LABEL[s.frequency]}{!s.is_mine && ` · de ${owner?.display_name ?? 'la otra persona'}`}</p>
        <h1 className="text-2xl font-semibold">{s.name}</h1>
        <p className="mt-1 text-sm text-slate-600">
          {formatMoney(s.turn_amount)} por turno · {s.turns_count} turnos · {s.is_mine ? roundsText(s.my_rounds) : `rondas ${s.my_rounds.join(', ')}`} · en cada turno se entregan {formatMoney(s.pot)}
        </p>
      </div>

      {!active && <Notice tone="success">Participación cerrada: aportaciones y turnos quedaron en cero.</Notice>}

      <Card className="space-y-1">
        <CardText>{balanceNegative ? 'Le debes a la tanda' : 'La tanda te debe'}</CardText>
        <p className={cn('text-3xl font-bold tabular-nums', balanceNegative && 'text-red-700')} data-testid="saldo-tanda">{formatMoney(absText(String(s.balance)))}</p>
        <CardText>
          Aportado {formatMoney(s.contributed)} · recibido {formatMoney(s.received)}
          {isPositive(s.written_off) && ` · dado por perdido ${formatMoney(s.written_off)}`}
        </CardText>
        <CardText>
          {balanceNegative
            ? 'Ya recibiste tu turno: lo que falta aportar es una deuda con la tanda y sus fechas son compromisos.'
            : 'Lo que te van a entregar es por cobrar: no cuenta en tu disponible hasta que lo recibas.'}
        </CardText>
      </Card>

      {isPositive(s.overdue) && (
        <Notice tone="error"><p className="font-medium" data-testid="atrasado">{s.is_mine ? 'Tienes' : 'Hay'} {formatMoney(s.overdue)} de aportaciones atrasadas.</p></Notice>
      )}
      {s.is_mine && active && isPositive(s.write_off_limit) && panel === 'none' && (
        <Notice>
          De tu turno faltan {formatMoney(s.write_off_limit)} por entregarte. Queda como «la tanda te debe» hasta que te lo den; si ya no lo vas a recibir, puedes darlo por perdido.
        </Notice>
      )}

      {s.is_mine && active && panel === 'none' && (
        <div className="flex flex-wrap gap-2">
          <Button onClick={() => setPanel('contribute')}>Registrar aportación</Button>
          {isPositive(s.turns_left) && <Button variant="outline" onClick={() => setPanel('payout')}>Recibí mi turno</Button>}
          {isPositive(s.write_off_limit) && <Button variant="ghost" onClick={() => setPanel('writeoff')}>Dar por perdido</Button>}
          <Button variant="ghost" onClick={() => setPanel('close')}>Cerrar tanda</Button>
        </div>
      )}
      {!s.is_mine && <Notice>Solo {owner?.display_name ?? 'la otra persona'} registra en esta tanda. Tú la ves.</Notice>}
      {panel === 'contribute' && <MoneyForm share={s} lookups={lookups} kind="contribute" onDone={close} />}
      {panel === 'payout' && <MoneyForm share={s} lookups={lookups} kind="payout" onDone={close} />}
      {panel === 'writeoff' && <WriteOffForm share={s} onDone={close} />}
      {panel === 'close' && <ClosePanel share={s} onDone={close} />}

      <section className="space-y-2" aria-label="Rondas">
        <h2 className="text-lg font-semibold">Rondas</h2>
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {s.rounds.map((r) => <RoundRow key={r.round_no} round={r} />)}
        </div>
      </section>

      <section className="space-y-2" aria-label="Movimientos de la tanda">
        <h2 className="text-lg font-semibold">Movimientos</h2>
        {s.movements.length === 0 ? (
          <CardText>Todavía no hay aportaciones ni turnos recibidos.</CardText>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {s.movements.map((x) => <MovementRow key={x.id} movement={x} lookups={lookups} />)}
          </div>
        )}
      </section>
      {s.notes && <p className="whitespace-pre-wrap text-sm text-slate-500">{s.notes}</p>}
    </div>
  )
}

function RoundRow({ round: r }: { round: TandaShareRound }) {
  return (
    <div className="flex items-center gap-3 px-4 py-3" data-testid="ronda-ajena">
      <span className="w-8 text-sm font-semibold text-slate-500">{r.round_no}</span>
      <div className="min-w-0 flex-1">
        <p className="text-sm capitalize text-slate-600">{formatDay(r.due_on)}</p>
        {r.is_my_turn && (
          <p className="text-sm font-medium text-brand-700">
            Tu turno · {isPositive(r.turn_pending)
              ? isPositive(r.turn_settled) ? `recibiste ${formatMoney(r.turn_settled)}, faltan ${formatMoney(r.turn_pending)}` : `te entregan ${formatMoney(r.turn_expected)}`
              : 'recibido'}
          </p>
        )}
      </div>
      <span className={cn('text-right text-sm', r.is_overdue ? 'font-medium text-red-700' : isPositive(r.pending) ? 'text-slate-500' : 'text-emerald-700')}>
        {isPositive(r.pending)
          ? `${r.is_overdue ? 'Atrasado' : 'Por aportar'} ${formatMoney(r.pending)}`
          : `Aportado ${formatMoney(r.applied)}`}
      </span>
    </div>
  )
}

const MOVEMENT_LABEL: Record<TandaShareMovement['type'], string> = {
  tanda_share_contribution: 'Aportación',
  tanda_share_payout: 'Turno recibido',
  tanda_share_loss: 'Dado por perdido (gasto)',
}

function MovementRow({ movement: x, lookups }: { movement: TandaShareMovement; lookups: Lookups }) {
  const voidTx = useOperation<Record<string, unknown>, { version: number }>('void_transaction')
  const [confirming, setConfirming] = useState(false)
  const voided = x.status === 'void'
  const account = x.account_id ? lookups.accountById.get(x.account_id) : undefined

  const onVoid = async () => {
    try {
      await voidTx.mutateAsync({ p_transaction_id: x.id, p_expected_version: x.version, p_reason: 'Anulado desde la tanda' })
      toast.success('Movimiento anulado')
      setConfirming(false)
    } catch {
      /* el error se muestra en la fila */
    }
  }

  return (
    <div className="px-4 py-3" data-testid="movimiento-tanda-ajena">
      <div className="flex items-center gap-3">
        <Link to={`/movimientos/${x.id}`} className="min-w-0 flex-1">
          <p className={cn('font-medium', voided && 'line-through text-slate-500')}>{MOVEMENT_LABEL[x.type]}</p>
          <p className="text-sm text-slate-500">
            <span className="capitalize">{formatShortDay(x.operation_date)}</span>
            {account && ` · ${account.name}`}
            {x.replaces_transaction_id && ' · antes era un pago programado'}
            {voided && ' · anulado'}
          </p>
        </Link>
        <span className={cn('tabular-nums font-medium', voided && 'line-through text-slate-400')}>
          {x.type === 'tanda_share_payout' ? '+' : '−'}{formatMoney(x.amount)}
        </span>
        {x.can_void && !confirming && <Button size="sm" variant="ghost" onClick={() => setConfirming(true)}>Anular</Button>}
      </div>
      {confirming && (
        <div className="mt-2 flex flex-wrap items-center gap-2">
          {voidTx.error && <Notice tone="error">{voidTx.error.message}</Notice>}
          <CardText>¿Anular este movimiento? Queda en el historial.</CardText>
          <Button size="sm" variant="outline" loading={voidTx.isPending} onClick={onVoid}>Sí, anular</Button>
          <Button size="sm" variant="ghost" onClick={() => setConfirming(false)}>No</Button>
        </div>
      )}
    </div>
  )
}

function MoneyForm({ share: s, lookups, kind, onDone }: { share: TandaShareDetail; lookups: Lookups; kind: 'contribute' | 'payout'; onDone: () => void }) {
  const contribute = kind === 'contribute'
  const record = useOperation<Record<string, unknown>, { id: string }>(contribute ? 'record_tanda_share_contribution' : 'record_tanda_share_payout')
  const accounts = myMoneyAccounts(lookups)
  const suggested = contribute ? (s.next_contribution?.pending ?? s.per_round) : (s.next_turn?.pending ?? s.pot)
  const [accountId, setAccountId] = useState(accounts[0]?.id ?? '')
  const [amount, setAmount] = useState(String(suggested))
  const [date, setDate] = useState(todayMx())
  const [errors, setErrors] = useState<Record<string, string>>({})
  const title = contribute ? 'Registrar aportación' : 'Recibí mi turno'

  if (accounts.length === 0) {
    return <Card><CardText>Necesitas una cuenta de efectivo, débito o ahorro. <Link to="/cuentas/nueva" className="font-medium text-brand-700 underline">Crear una</Link></CardText></Card>
  }

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!accountId) next.account = contribute ? 'Elige de qué cuenta salió.' : 'Elige a qué cuenta entró.'
    if (value === null) next.amount = 'Escribe el importe.'
    if (!date) next.date = 'Elige la fecha.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await record.mutateAsync({ p_share_id: s.id, p_operation_date: date, p_amount: value, p_account_id: accountId, p_notes: null })
      toast.success(contribute ? 'Aportación registrada' : 'Turno registrado')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label={title}>
        <h2 className="text-lg font-semibold">{title}</h2>
        {record.error && <Notice tone="error">{record.error.message}</Notice>}
        <SelectField label={contribute ? '¿De qué cuenta salió?' : '¿A qué cuenta entró?'} value={accountId} onChange={(e) => setAccountId(e.target.value)} error={errors.account}>
          {accounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
        </SelectField>
        <Field label="Importe" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount}
          hint={contribute
            ? 'Se aplica a la ronda más antigua que falte. No es gasto.'
            : 'Si te entregaron menos, registra lo que recibiste: lo demás queda como «la tanda te debe». No es ingreso.'} />
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
        <div className="flex gap-2">
          <Button type="submit" loading={record.isPending}>Guardar</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function WriteOffForm({ share: s, onDone }: { share: TandaShareDetail; onDone: () => void }) {
  const writeOff = useOperation<Record<string, unknown>, { id: string }>('write_off_tanda_share')
  const [amount, setAmount] = useState(String(s.write_off_limit))
  const [date, setDate] = useState(todayMx())
  const [error, setError] = useState<string | null>(null)

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const value = parseAmountInput(amount)
    if (value === null) {
      setError('Escribe el importe.')
      return
    }
    setError(null)
    try {
      await writeOff.mutateAsync({ p_share_id: s.id, p_operation_date: date, p_amount: value, p_notes: null })
      toast.success('Registrado como gasto')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Dar por perdido">
        <h2 className="text-lg font-semibold">Dar por perdido</h2>
        {(error || writeOff.error) && <Notice tone="error">{error ?? writeOff.error!.message}</Notice>}
        <CardText>
          Lo que la tanda ya no te va a entregar se registra como gasto en «Intereses y comisiones» y deja de aparecer como por cobrar. Hasta {formatMoney(s.write_off_limit)}.
        </CardText>
        <Field label="Importe" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} />
        <div className="flex gap-2">
          <Button type="submit" loading={writeOff.isPending}>Sí, darlo por perdido</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function issueText(issue: TandaShareIssue): string {
  if (issue.code === 'contributions') return `Te faltan ${formatMoney(issue.amount)} de aportaciones`
  if (issue.code === 'turns') return `Te faltan ${formatMoney(issue.amount)} de tus turnos (recíbelos o dalos por perdidos)`
  return `El saldo con la tanda no está en cero (${formatMoney(issue.amount)})`
}

function ClosePanel({ share: s, onDone }: { share: TandaShareDetail; onDone: () => void }) {
  const closeShare = useOperation<Record<string, unknown>, { version: number }>('close_tanda_share')

  const onClose = async () => {
    try {
      await closeShare.mutateAsync({ p_share_id: s.id, p_expected_version: s.version })
      toast.success('Tanda cerrada')
      onDone()
    } catch {
      /* el error se muestra en el panel */
    }
  }

  return (
    <Card className="space-y-3" aria-label="Cerrar tanda">
      <h2 className="text-lg font-semibold">Cerrar tanda</h2>
      {closeShare.error && <Notice tone="error">{closeShare.error.message}</Notice>}
      {s.can_close ? (
        <>
          <CardText>Aportaste todo, recibiste tus turnos y el saldo está en cero. Al cerrarla ya no se registran ni anulan movimientos.</CardText>
          <div className="flex gap-2">
            <Button loading={closeShare.isPending} onClick={onClose}>Sí, cerrar</Button>
            <Button variant="ghost" onClick={onDone}>Cancelar</Button>
          </div>
        </>
      ) : (
        <>
          <CardText>Todavía no se puede cerrar. Falta:</CardText>
          <ul className="list-disc space-y-1 pl-5 text-sm" data-testid="pendiente-cierre-ajena">
            {s.close_issues.map((issue) => <li key={issue.code}>{issueText(issue)}</li>)}
          </ul>
          <Button variant="ghost" onClick={onDone}>Entendido</Button>
        </>
      )}
    </Card>
  )
}
