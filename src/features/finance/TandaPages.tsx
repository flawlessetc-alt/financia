import { ArrowDown, ArrowUp, ChevronRight, Plus, Trash2, Users } from 'lucide-react'
import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router'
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
import {
  type CloseIssue,
  TANDA_FREQUENCY_LABEL,
  type TandaDetail,
  type TandaFrequency,
  type TandaMember,
  type TandaMovement,
  type TandaRound,
  type TandaSummary,
  useTandaDetail,
  useTandasOverview,
} from './tandas'
import { TandaSharesSection } from './TandaSharePages'
import { Loading, PageHeader, useLookups } from './ui'

type Lookups = ReturnType<typeof useLookups>

const MONEY_KINDS: Account['kind'][] = ['cash', 'checking', 'savings']
const FREQUENCIES: TandaFrequency[] = ['weekly', 'biweekly', 'semimonthly', 'monthly']

/** Cuentas de dinero de un titular (para aportar o recibir). */
function moneyAccountsOf(lookups: Lookups, ownerId: string | null | undefined): Account[] {
  return usableAccounts(lookups.accounts).filter((a) => a.owner_id === ownerId && MONEY_KINDS.includes(a.kind))
}

/** "La tanda le debe $X", "Le debe a la tanda $X" o "En paz" (sin aritmética). */
function owesText(m: TandaMember): string {
  const value = String(m.tanda_owes)
  if (Number(m.tanda_owes) === 0) return 'En paz'
  const amount = formatMoney(absText(value))
  if (isNegative(value)) return m.is_me ? `Le debes a la tanda ${amount}` : `Le debe a la tanda ${amount}`
  return m.is_me ? `La tanda te debe ${amount}` : `La tanda le debe ${amount}`
}

function memberName(m: TandaMember | undefined): string {
  if (!m) return '—'
  return m.is_me ? 'Tú' : m.name
}

// ---------------------------------------------------------------------
// Lista
// ---------------------------------------------------------------------

export function TandasPage() {
  const lookups = useLookups()
  const overview = useTandasOverview()
  if (lookups.loading || overview.isPending) return <Loading />
  if (overview.error) return <Notice tone="error">{overview.error.message}</Notice>
  const tandas = overview.data.tandas

  return (
    <div className="space-y-6">
      <PageHeader
        title="Tandas"
        description="El dinero de una tanda no es tuyo aunque esté en tu cuenta: aquí se lleva aparte, con quién aporta y a quién le toca."
        action={<Link to="/tandas/nueva"><Button size="sm"><Plus className="h-4 w-4" aria-hidden /> Nueva</Button></Link>}
      />
      {tandas.length > 0 && <h2 className="px-1 text-lg font-semibold">Tandas que administras</h2>}
      {tandas.length === 0 ? (
        <Card className="space-y-2">
          <Users className="h-6 w-6 text-brand-600" aria-hidden />
          <CardText>
            ¿Administras una tanda? Dala de alta con sus participantes y el orden de los turnos. Las aportaciones no son tu ingreso y las entregas no son tu gasto.
          </CardText>
        </Card>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {tandas.map((t) => <TandaRow key={t.id} tanda={t} lookups={lookups} />)}
        </div>
      )}
      <TandaSharesSection />
    </div>
  )
}

function TandaRow({ tanda: t, lookups }: { tanda: TandaSummary; lookups: Lookups }) {
  const held = lookups.accountById.get(t.held_in_account_id)
  return (
    <Link to={`/tandas/${t.id}`} className="flex items-center gap-3 px-4 py-3 hover:bg-slate-50" aria-label={`Tanda ${t.name}`}>
      <div className="min-w-0 flex-1">
        <p className="font-medium">{t.name}{t.status === 'closed' && <span className="ml-2 text-xs font-normal text-slate-500">Cerrada</span>}</p>
        <p className="text-sm text-slate-500">
          {formatMoney(t.turn_amount)} por turno · {TANDA_FREQUENCY_LABEL[t.frequency].split(' (')[0]} · entregadas {t.delivered_count} de {t.turns_count}
        </p>
        {t.status === 'active' && t.next_round && (
          <p className="text-sm text-slate-600">Ronda {t.next_round.round_no}: {formatShortDay(t.next_round.due_on)} → {t.next_round.recipient}</p>
        )}
        {Number(t.shortfall) > 0 && <p className="text-sm font-medium text-red-700">Faltan {formatMoney(t.shortfall)} de aportaciones</p>}
        {t.is_admin && t.ready_to_close && <p className="text-sm text-emerald-700">Todo cuadra: ya puedes cerrarla</p>}
      </div>
      <div className="text-right">
        <p className="text-sm font-semibold tabular-nums">{formatMoney(t.custody)}</p>
        <p className="text-xs text-slate-500">en {held?.name ?? 'la caja'}</p>
      </div>
      <ChevronRight className="h-4 w-4 text-slate-400" aria-hidden />
    </Link>
  )
}

// ---------------------------------------------------------------------
// Alta
// ---------------------------------------------------------------------

type TurnDraft = { kind: 'owner'; ownerId: string } | { kind: 'external'; name: string }

export function NewTandaPage() {
  const lookups = useLookups()
  if (lookups.loading) return <Loading />
  return (
    <div className="space-y-6">
      <PageHeader title="Nueva tanda" description="Tú la administras: registras las aportaciones y las entregas. La otra persona la ve y registra sus propias aportaciones." />
      <NewTandaForm lookups={lookups} />
    </div>
  )
}

function NewTandaForm({ lookups }: { lookups: Lookups }) {
  const { householdId } = useMembership()
  const navigate = useNavigate()
  const create = useOperation<Record<string, unknown>, { id: string }>('create_tanda')
  const me = lookups.myOwner
  const other = lookups.owners.find((o) => o.kind === 'member' && o.id !== me?.id && o.status === 'active')
  const myAccounts = moneyAccountsOf(lookups, me?.id)
  const [name, setName] = useState('')
  const [amount, setAmount] = useState('')
  const [frequency, setFrequency] = useState<TandaFrequency>('monthly')
  const [first, setFirst] = useState(todayMx())
  const [held, setHeld] = useState(myAccounts[0]?.id ?? '')
  const [turns, setTurns] = useState<TurnDraft[]>(me ? [{ kind: 'owner', ownerId: me.id }, { kind: 'external', name: '' }] : [])
  const [errors, setErrors] = useState<Record<string, string>>({})

  if (!me) return <CardText>No encontramos tu titular en el espacio.</CardText>
  if (myAccounts.length === 0) {
    return <CardText>Para guardar el dinero de la tanda necesitas una cuenta de efectivo, débito o ahorro. <Link to="/cuentas/nueva" className="font-medium text-brand-700 underline">Crear una</Link></CardText>
  }

  const ownerOptions = [me, ...(other ? [other] : [])]
  const update = (index: number, next: TurnDraft) => setTurns((list) => list.map((t, i) => (i === index ? next : t)))
  const move = (index: number, delta: number) =>
    setTurns((list) => {
      const target = index + delta
      if (target < 0 || target >= list.length) return list
      const copy = [...list]
      ;[copy[index], copy[target]] = [copy[target]!, copy[index]!]
      return copy
    })

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!name.trim()) next.name = 'Escribe un nombre para la tanda.'
    if (value === null) next.amount = 'Escribe cuánto se aporta por turno.'
    if (!first) next.first = 'Elige la fecha de la primera ronda.'
    if (!held) next.held = 'Elige dónde se guarda el dinero.'
    if (turns.length < 2) next.turns = 'Una tanda necesita al menos dos turnos.'
    if (turns.some((t) => t.kind === 'external' && !t.name.trim())) next.turns = 'Escribe el nombre de cada persona de fuera.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      const response = await create.mutateAsync({
        p_household_id: householdId,
        p_name: name.trim(),
        p_turn_amount: value,
        p_frequency: frequency,
        p_first_round_on: first,
        p_held_in_account_id: held,
        p_turns: turns.map((t) => (t.kind === 'owner' ? { owner_id: t.ownerId } : { name: t.name.trim() })),
        p_notes: null,
      })
      toast.success('Tanda creada')
      navigate(`/tandas/${response.result.id}`, { replace: true })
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
    <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Nueva tanda">
      {createError && <Notice tone="error">{createError}</Notice>}
      <Field label="Nombre" value={name} onChange={(e) => setName(e.target.value)} error={errors.name} placeholder="Tanda de la oficina" />
      <Field label="Aportación por turno" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount}
        hint="Quien tiene dos turnos aporta dos veces en cada ronda." />
      <SelectField label="¿Cada cuánto?" value={frequency} onChange={(e) => setFrequency(e.target.value as TandaFrequency)}>
        {FREQUENCIES.map((f) => <option key={f} value={f}>{TANDA_FREQUENCY_LABEL[f]}</option>)}
      </SelectField>
      <Field label="Fecha de la primera ronda" type="date" value={first} onChange={(e) => setFirst(e.target.value)} error={errors.first} />
      <SelectField label="¿Dónde se guarda el dinero de la tanda?" value={held} onChange={(e) => setHeld(e.target.value)} error={errors.held}
        hint="Sigue siendo de la tanda: no cuenta en tu disponible.">
        {myAccounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
      </SelectField>

      <fieldset className="space-y-2">
        <legend className="text-sm font-medium">Turnos, en orden de entrega</legend>
        {errors.turns && <p className="text-sm text-red-700" role="alert">{errors.turns}</p>}
        {turns.map((t, i) => (
          <div key={i} className="flex flex-wrap items-end gap-2 rounded-xl border border-slate-200 bg-white p-2" data-testid="turno">
            <span className="w-16 pb-2 text-sm font-medium text-slate-600">Ronda {i + 1}</span>
            <SelectField
              label="¿Quién?"
              className="min-w-[8rem] flex-1"
              value={t.kind === 'owner' ? t.ownerId : 'external'}
              onChange={(e) => update(i, e.target.value === 'external' ? { kind: 'external', name: '' } : { kind: 'owner', ownerId: e.target.value })}
            >
              {ownerOptions.map((o) => <option key={o.id} value={o.id}>{o.id === me.id ? 'Yo' : o.display_name}</option>)}
              <option value="external">Persona de fuera</option>
            </SelectField>
            {t.kind === 'external' && (
              <Field label="Nombre" className="min-w-[8rem] flex-1" value={t.name} onChange={(e) => update(i, { kind: 'external', name: e.target.value })} />
            )}
            <div className="flex gap-1 pb-1">
              <Button type="button" size="sm" variant="ghost" aria-label={`Subir ronda ${i + 1}`} onClick={() => move(i, -1)} disabled={i === 0}><ArrowUp className="h-4 w-4" aria-hidden /></Button>
              <Button type="button" size="sm" variant="ghost" aria-label={`Bajar ronda ${i + 1}`} onClick={() => move(i, 1)} disabled={i === turns.length - 1}><ArrowDown className="h-4 w-4" aria-hidden /></Button>
              <Button type="button" size="sm" variant="ghost" aria-label={`Quitar ronda ${i + 1}`} onClick={() => setTurns((list) => list.filter((_, j) => j !== i))}><Trash2 className="h-4 w-4" aria-hidden /></Button>
            </div>
          </div>
        ))}
        <Button type="button" size="sm" variant="outline" onClick={() => setTurns((list) => [...list, { kind: 'external', name: '' }])}>
          <Plus className="h-4 w-4" aria-hidden /> Agregar turno
        </Button>
        <CardText>Una persona puede tener varios turnos: agrégala una vez por turno. Cada ronda se entrega la aportación de todos los turnos.</CardText>
      </fieldset>

      <Button type="submit" className="w-full" loading={create.isPending}>Crear tanda</Button>
    </form>
  )
}

// ---------------------------------------------------------------------
// Detalle
// ---------------------------------------------------------------------

type Panel = 'none' | 'contribute' | 'payout' | 'swap' | 'cover' | 'close' | 'rename'

/** Comparación para mostrar u ocultar (no es aritmética de dinero). */
function isPositive(value: number | string | null | undefined): boolean {
  return Number(value ?? 0) > 0
}

export function TandaDetailPage() {
  const { tandaId = '' } = useParams()
  const lookups = useLookups()
  const detail = useTandaDetail(tandaId)
  const [panel, setPanel] = useState<Panel>('none')

  if (lookups.loading || detail.isPending) return <Loading />
  if (detail.error) return <Notice tone="error">{detail.error.message}</Notice>
  const t = detail.data
  const held = lookups.accountById.get(t.held_in_account_id)
  const admin = lookups.owners.find((o) => o.kind === 'member' && o.member_id === t.admin_member_id)
  const mine = t.members.find((m) => m.is_me)
  const active = t.status === 'active'
  const open = t.rounds.filter((r) => r.status !== 'delivered')
  const untouched = t.rounds.filter((r) => r.status === 'pending')
  const coverable = t.members.filter((m) => !m.is_admin && isPositive(m.due_now))
  const close = () => setPanel('none')

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">{t.is_admin ? 'Tú administras' : `Administra ${admin?.display_name ?? 'la otra persona'}`} · {TANDA_FREQUENCY_LABEL[t.frequency]}</p>
        <h1 className="text-2xl font-semibold">{t.name}</h1>
        <p className="mt-1 text-sm text-slate-600">
          {formatMoney(t.turn_amount)} por turno · {t.turns_count} turnos · se entregan {formatMoney(t.pot)} por ronda
        </p>
      </div>

      {!active && <Notice tone="success">Tanda cerrada: todas las rondas se entregaron y todo quedó en cero.</Notice>}

      <Card className="space-y-1">
        <CardText>En la caja de la tanda</CardText>
        <p className="text-3xl font-bold tabular-nums" data-testid="caja">{formatMoney(t.custody)}</p>
        <CardText>Guardado en {held?.name ?? 'una cuenta de quien administra'}. Es de la tanda: no cuenta en el disponible de nadie.</CardText>
      </Card>

      {isPositive(t.reconciliation.shortfall) && (
        <Notice tone="error">
          <p className="font-medium" data-testid="faltante-total">Faltan {formatMoney(t.reconciliation.shortfall)} de aportaciones de rondas que ya pasaron.</p>
          <p>{t.is_admin ? 'Puedes esperar a que aporten, entregar el turno con lo que haya o cubrir tú el faltante (te lo quedan debiendo).' : 'Quien administra decide si espera, entrega con lo que haya o lo cubre.'}</p>
        </Notice>
      )}

      {active && panel === 'none' && (
        <div className="flex flex-wrap gap-2">
          {(t.is_admin || mine) && (
            <Button onClick={() => setPanel('contribute')}>{t.is_admin ? 'Registrar aportación' : 'Registrar mi aportación'}</Button>
          )}
          {t.is_admin && open.length > 0 && <Button variant="outline" onClick={() => setPanel('payout')}>Entregar turno</Button>}
          {t.is_admin && coverable.length > 0 && <Button variant="outline" onClick={() => setPanel('cover')}>Cubrir faltante</Button>}
          {t.is_admin && untouched.length > 1 && <Button variant="ghost" onClick={() => setPanel('swap')}>Cambiar turnos</Button>}
          {t.members.some((m) => m.counterparty_id) && <Button variant="ghost" onClick={() => setPanel('rename')}>Cambiar nombre</Button>}
          {t.is_admin && <Button variant="ghost" onClick={() => setPanel('close')}>Cerrar tanda</Button>}
        </div>
      )}
      {panel === 'contribute' && <ContributionForm tanda={t} lookups={lookups} onDone={close} />}
      {panel === 'payout' && <PayoutForm tanda={t} lookups={lookups} onDone={close} />}
      {panel === 'cover' && <CoverForm tanda={t} lookups={lookups} onDone={close} />}
      {panel === 'swap' && <SwapForm tanda={t} onDone={close} />}
      {panel === 'close' && <ClosePanel tanda={t} onDone={close} />}
      {panel === 'rename' && <RenameForm tanda={t} onDone={close} />}

      <section className="space-y-2" aria-label="Rondas">
        <h2 className="text-lg font-semibold">Rondas</h2>
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {t.rounds.map((r) => <RoundRow key={r.round_no} round={r} tanda={t} />)}
        </div>
      </section>

      <section className="space-y-2" aria-label="Participantes">
        <h2 className="text-lg font-semibold">Participantes</h2>
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {t.members.map((m) => (
            <div key={m.id} className="px-4 py-3" data-testid="participante">
              <div className="flex items-baseline justify-between gap-2">
                <p className="font-medium">{memberName(m)}{m.turns > 1 ? ` · ${m.turns} turnos` : ''}</p>
                <p className={cn('text-sm tabular-nums', isNegative(String(m.tanda_owes)) && 'text-red-700')}>{owesText(m)}</p>
              </div>
              <p className="text-sm text-slate-500">
                Aporta {formatMoney(m.per_round)} por ronda · aportó {formatMoney(m.contributed)} · recibió {formatMoney(m.received)}
              </p>
              {isPositive(m.shortfall) && (
                <p className="text-sm font-medium text-red-700">{m.is_me ? 'Te falta aportar' : 'Le falta aportar'} {formatMoney(m.shortfall)} de rondas que ya pasaron</p>
              )}
              {isPositive(m.covered) && (
                <p className="text-sm text-slate-600" data-testid="cubierto">
                  {t.is_admin ? 'Le cubriste' : 'Quien administra le cubrió'} {formatMoney(m.covered)}
                  {m.owes_admin !== null && isPositive(m.owes_admin) && ` · ${t.is_admin ? 'te debe' : 'le debe a quien administra'} ${formatMoney(m.owes_admin)}`}
                  {m.owner_id && ' · queda como saldo entre ustedes'}
                </p>
              )}
            </div>
          ))}
        </div>
      </section>

      <section className="space-y-2" aria-label="Cuadre de la tanda">
        <h2 className="text-lg font-semibold">Cuadre</h2>
        <Card className="space-y-1 text-sm" data-testid="cuadre">
          <CuadreLine label="Debían aportar hasta hoy" value={t.reconciliation.expected_to_date} />
          <CuadreLine label="Aportado (incluye lo cubierto)" value={t.reconciliation.received} />
          <CuadreLine label="Entregado" value={t.reconciliation.delivered} />
          <CuadreLine label="En la caja" value={t.reconciliation.custody} />
          <p className={cn('pt-1', t.reconciliation.custody_matches ? 'text-emerald-700' : 'text-red-700')}>
            {t.reconciliation.custody_matches ? 'La caja cuadra: lo aportado menos lo entregado es lo que hay.' : 'La caja no cuadra con lo aportado y entregado. Revisa los movimientos.'}
          </p>
        </Card>
      </section>

      <section className="space-y-2" aria-label="Movimientos de la tanda">
        <h2 className="text-lg font-semibold">Movimientos</h2>
        {t.movements.length === 0 ? (
          <CardText>Todavía no hay aportaciones ni entregas.</CardText>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {t.movements.map((x) => <MovementRow key={x.id} movement={x} tanda={t} />)}
          </div>
        )}
      </section>
      {t.notes && <p className="whitespace-pre-wrap text-sm text-slate-500">{t.notes}</p>}
    </div>
  )
}

function CuadreLine({ label, value }: { label: string; value: number }) {
  return (
    <p className="flex justify-between gap-2">
      <span className="text-slate-600">{label}</span>
      <span className="tabular-nums font-medium">{formatMoney(value)}</span>
    </p>
  )
}

function RoundRow({ round: r, tanda: t }: { round: TandaRound; tanda: TandaDetail }) {
  const missing = r.cells.filter((c) => c.is_shortfall)
  return (
    <div className="px-4 py-3" data-testid="ronda">
      <div className="flex items-center gap-3">
        <span className="w-8 text-sm font-semibold text-slate-500">{r.round_no}</span>
        <div className="flex-1">
          <p className="font-medium">{memberName(t.members.find((m) => m.id === r.tanda_member_id))}</p>
          <p className="text-sm text-slate-500 capitalize">{formatDay(r.due_on)}</p>
        </div>
        {r.status === 'delivered' && (
          <span className="text-right text-sm text-emerald-700">Entregado {formatMoney(r.delivered)}<br /><span className="text-xs text-slate-500">{formatShortDay(r.payouts[r.payouts.length - 1]?.operation_date ?? r.due_on)}</span></span>
        )}
        {r.status === 'partial' && (
          <span className="text-right text-sm text-amber-700">Entregado {formatMoney(r.delivered)} de {formatMoney(r.expected)}<br /><span className="text-xs">faltan {formatMoney(r.remaining)}</span></span>
        )}
        {r.status === 'pending' && <span className="text-sm text-slate-500">Por entregar</span>}
      </div>
      {missing.length > 0 && (
        <ul className="mt-2 space-y-0.5 pl-11 text-sm text-red-700">
          {missing.map((c) => (
            <li key={c.tanda_member_id} data-testid="faltante">
              {memberName(t.members.find((m) => m.id === c.tanda_member_id))}: faltan {formatMoney(c.pending)}
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}

function movementLabel(x: TandaMovement, member: TandaMember | undefined): string {
  if (x.type === 'tanda_payout') return `Entrega · ronda ${x.round_no} · ${memberName(member)}`
  if (x.type === 'tanda_cover') return `Faltante cubierto · ${memberName(member)}`
  return `Aportación · ${memberName(member)}`
}

function MovementRow({ movement: x, tanda: t }: { movement: TandaMovement; tanda: TandaDetail }) {
  const voidTx = useOperation<Record<string, unknown>, { version: number }>('void_transaction')
  const [confirming, setConfirming] = useState(false)
  const member = t.members.find((m) => m.id === x.tanda_member_id)
  const voided = x.status === 'void'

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
    <div className="px-4 py-3" data-testid="movimiento-tanda">
      <div className="flex items-center gap-3">
        <Link to={`/movimientos/${x.id}`} className="min-w-0 flex-1">
          <p className={cn('font-medium', voided && 'line-through text-slate-500')}>{movementLabel(x, member)}</p>
          <p className="text-sm text-slate-500 capitalize">{formatShortDay(x.operation_date)}{voided ? ' · anulado' : ''}</p>
        </Link>
        <span className={cn('tabular-nums font-medium', voided && 'line-through text-slate-400')}>
          {x.type === 'tanda_payout' ? '−' : '+'}{formatMoney(x.amount)}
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

/** Lo que conviene proponer: lo que le falta a hoy o, si va al corriente, una ronda. */
function suggestedContribution(m: TandaMember | undefined): string {
  if (!m) return ''
  return String(isPositive(m.due_now) ? m.due_now : m.per_round)
}

function ContributionForm({ tanda: t, lookups, onDone }: { tanda: TandaDetail; lookups: Lookups; onDone: () => void }) {
  const record = useOperation<Record<string, unknown>, { id: string }>('record_tanda_contribution')
  const options = t.is_admin ? t.members : t.members.filter((m) => m.is_me)
  const [memberId, setMemberId] = useState(options[0]?.id ?? '')
  const member = t.members.find((m) => m.id === memberId)
  const accounts = member?.owner_id ? moneyAccountsOf(lookups, member.owner_id) : []
  const [accountId, setAccountId] = useState('')
  const [amount, setAmount] = useState(suggestedContribution(options[0]))
  const [date, setDate] = useState(todayMx())
  const [errors, setErrors] = useState<Record<string, string>>({})
  const effectiveAccount = accounts.some((a) => a.id === accountId) ? accountId : (accounts[0]?.id ?? '')

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!member) next.member = 'Elige quién aporta.'
    if (member?.owner_id && !effectiveAccount) next.account = 'Elige de qué cuenta salió.'
    if (value === null) next.amount = 'Escribe cuánto aportó.'
    if (!date) next.date = 'Elige la fecha.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await record.mutateAsync({
        p_tanda_id: t.id,
        p_tanda_member_id: memberId,
        p_operation_date: date,
        p_amount: value,
        p_account_id: member?.owner_id ? effectiveAccount : null,
        p_notes: null,
      })
      toast.success('Aportación registrada')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Registrar aportación">
        <h2 className="text-lg font-semibold">Registrar aportación</h2>
        {record.error && <Notice tone="error">{record.error.message}</Notice>}
        <SelectField label="¿Quién aporta?" value={memberId} error={errors.member}
          onChange={(e) => {
            setMemberId(e.target.value)
            setAmount(suggestedContribution(t.members.find((x) => x.id === e.target.value)))
          }}>
          {options.map((m) => <option key={m.id} value={m.id}>{memberName(m)}</option>)}
        </SelectField>
        {member?.owner_id ? (
          <SelectField label="¿De qué cuenta salió?" value={effectiveAccount} onChange={(e) => setAccountId(e.target.value)} error={errors.account}
            hint="No es gasto: la tanda te lo regresa en tu turno.">
            {accounts.length === 0 && <option value="">No hay cuentas de dinero</option>}
            {accounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
          </SelectField>
        ) : (
          <CardText>Entra a la caja de la tanda. No es tu ingreso.</CardText>
        )}
        <Field label="Importe" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount}
          hint="Lo aportado se aplica a las rondas en orden." />
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
        <div className="flex gap-2">
          <Button type="submit" loading={record.isPending}>Guardar aportación</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function PayoutForm({ tanda: t, lookups, onDone }: { tanda: TandaDetail; lookups: Lookups; onDone: () => void }) {
  const record = useOperation<Record<string, unknown>, { id: string }>('record_tanda_payout')
  const open = t.rounds.filter((r) => r.status !== 'delivered')
  const [roundNo, setRoundNo] = useState(String(open[0]?.round_no ?? ''))
  const round = open.find((r) => String(r.round_no) === roundNo)
  const member = t.members.find((m) => m.id === round?.tanda_member_id)
  const accounts = member?.owner_id ? moneyAccountsOf(lookups, member.owner_id) : []
  const [accountId, setAccountId] = useState('')
  const [amount, setAmount] = useState(String(open[0]?.remaining ?? t.pot))
  const [date, setDate] = useState(todayMx())
  const [errors, setErrors] = useState<Record<string, string>>({})
  const effectiveAccount = accounts.some((a) => a.id === accountId) ? accountId : (accounts[0]?.id ?? '')

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!round) next.round = 'Elige la ronda.'
    if (member?.owner_id && !effectiveAccount) next.account = 'Elige a qué cuenta llegó.'
    if (value === null) next.amount = 'Escribe cuánto se entregó.'
    if (!date) next.date = 'Elige la fecha.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await record.mutateAsync({
        p_tanda_id: t.id,
        p_round_no: Number(roundNo),
        p_operation_date: date,
        p_amount: value,
        p_to_account_id: member?.owner_id ? effectiveAccount : null,
        p_notes: null,
      })
      toast.success('Entrega registrada')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Entregar turno">
        <h2 className="text-lg font-semibold">Entregar turno</h2>
        {record.error && <Notice tone="error">{record.error.message}</Notice>}
        <SelectField label="Ronda" value={roundNo} error={errors.round}
          onChange={(e) => {
            setRoundNo(e.target.value)
            const next = open.find((r) => String(r.round_no) === e.target.value)
            if (next) setAmount(String(next.remaining))
          }}>
          {open.map((r) => (
            <option key={r.round_no} value={r.round_no}>
              Ronda {r.round_no} · {memberName(t.members.find((m) => m.id === r.tanda_member_id))}{r.status === 'partial' ? ` · faltan ${formatMoney(r.remaining)}` : ''}
            </option>
          ))}
        </SelectField>
        {member?.owner_id ? (
          <SelectField label="¿A qué cuenta llegó?" value={effectiveAccount} onChange={(e) => setAccountId(e.target.value)} error={errors.account}
            hint="No es ingreso: es lo que la tanda le debía.">
            {accounts.length === 0 && <option value="">No hay cuentas de dinero</option>}
            {accounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
          </SelectField>
        ) : (
          <CardText>Sale de la caja de la tanda hacia {member?.name ?? 'esa persona'}. No es tu gasto.</CardText>
        )}
        <Field label="Importe entregado" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount}
          hint={`En la caja hay ${formatMoney(t.custody)}. Registra lo que realmente entregaste; si fue menos, después puedes entregar lo que falte.`} />
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
        <div className="flex gap-2">
          <Button type="submit" loading={record.isPending}>Guardar entrega</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

/** E.10 / D45: quien administra pone el dinero que alguien no aportó. */
function CoverForm({ tanda: t, lookups, onDone }: { tanda: TandaDetail; lookups: Lookups; onDone: () => void }) {
  const cover = useOperation<Record<string, unknown>, { id: string }>('cover_tanda_shortfall')
  const options = t.members.filter((m) => !m.is_admin && isPositive(m.due_now))
  const [memberId, setMemberId] = useState(options[0]?.id ?? '')
  const member = options.find((m) => m.id === memberId)
  const accounts = moneyAccountsOf(lookups, lookups.myOwner?.id)
  const [accountId, setAccountId] = useState('')
  const [amount, setAmount] = useState(String(options[0]?.due_now ?? ''))
  const [date, setDate] = useState(todayMx())
  const [errors, setErrors] = useState<Record<string, string>>({})
  const effectiveAccount = accounts.some((a) => a.id === accountId) ? accountId : (accounts[0]?.id ?? '')

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!member) next.member = 'Elige a quién cubres.'
    if (!effectiveAccount) next.account = 'Elige de qué cuenta sale.'
    if (value === null) next.amount = 'Escribe cuánto pones.'
    if (!date) next.date = 'Elige la fecha.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await cover.mutateAsync({
        p_tanda_id: t.id,
        p_tanda_member_id: memberId,
        p_operation_date: date,
        p_amount: value,
        p_account_id: effectiveAccount,
        p_notes: null,
      })
      toast.success(`Listo: ${member?.name ?? 'esa persona'} te queda debiendo`)
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Cubrir faltante">
        <h2 className="text-lg font-semibold">Cubrir faltante</h2>
        {cover.error && <Notice tone="error">{cover.error.message}</Notice>}
        <SelectField label="¿A quién cubres?" value={memberId} error={errors.member}
          onChange={(e) => {
            setMemberId(e.target.value)
            const m = options.find((x) => x.id === e.target.value)
            if (m) setAmount(String(m.due_now))
          }}>
          {options.map((m) => <option key={m.id} value={m.id}>{memberName(m)} · le faltan {formatMoney(m.due_now)}</option>)}
        </SelectField>
        <SelectField label="¿De qué cuenta sale?" value={effectiveAccount} onChange={(e) => setAccountId(e.target.value)} error={errors.account}>
          {accounts.length === 0 && <option value="">No hay cuentas de dinero</option>}
          {accounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
        </SelectField>
        <Field label="Importe" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount} />
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
        <CardText>
          Sale de tu cuenta y la tanda lo cuenta como aportación de {member ? memberName(member) : 'esa persona'}.
          {member?.owner_id ? ' Queda como saldo entre ustedes.' : ` ${member?.name ?? 'Esa persona'} te queda debiendo.`} No es gasto.
        </CardText>
        <div className="flex gap-2">
          <Button type="submit" loading={cover.isPending}>Guardar</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function issueText(issue: CloseIssue, t: TandaDetail): string {
  if (issue.code === 'round') {
    const r = t.rounds.find((x) => x.round_no === issue.round_no)
    return `Ronda ${issue.round_no} (${memberName(t.members.find((m) => m.id === r?.tanda_member_id))}): faltan ${formatMoney(issue.missing)} por entregar`
  }
  if (issue.code === 'custody') return `En la caja quedan ${formatMoney(issue.amount)}`
  const m = t.members.find((x) => x.id === issue.tanda_member_id)
  const amount = formatMoney(absText(String(issue.tanda_owes)))
  return isNegative(String(issue.tanda_owes)) ? `${memberName(m)} le debe a la tanda ${amount}` : `La tanda le debe a ${memberName(m)} ${amount}`
}

function ClosePanel({ tanda: t, onDone }: { tanda: TandaDetail; onDone: () => void }) {
  const closeTanda = useOperation<Record<string, unknown>, { version: number }>('close_tanda')

  const onClose = async () => {
    try {
      await closeTanda.mutateAsync({ p_tanda_id: t.id, p_expected_version: t.version })
      toast.success('Tanda cerrada')
      onDone()
    } catch {
      /* el error se muestra en el panel */
    }
  }

  return (
    <Card className="space-y-3" aria-label="Cerrar tanda">
      <h2 className="text-lg font-semibold">Cerrar tanda</h2>
      {closeTanda.error && <Notice tone="error">{closeTanda.error.message}</Notice>}
      {t.can_close ? (
        <>
          <CardText>Todas las rondas se entregaron, la caja está en cero y nadie le debe a la tanda. Al cerrarla ya no se registran ni anulan movimientos.</CardText>
          <div className="flex gap-2">
            <Button loading={closeTanda.isPending} onClick={onClose}>Sí, cerrar</Button>
            <Button variant="ghost" onClick={onDone}>Cancelar</Button>
          </div>
        </>
      ) : (
        <>
          <CardText>Todavía no se puede cerrar. Falta:</CardText>
          <ul className="list-disc space-y-1 pl-5 text-sm" data-testid="pendiente-cierre">
            {t.close_issues.map((issue, i) => <li key={i}>{issueText(issue, t)}</li>)}
          </ul>
          <Button variant="ghost" onClick={onDone}>Entendido</Button>
        </>
      )}
    </Card>
  )
}

/** Corregir el nombre de una persona de fuera (no mueve dinero). */
function RenameForm({ tanda: t, onDone }: { tanda: TandaDetail; onDone: () => void }) {
  const rename = useOperation<Record<string, unknown>, { id: string; name: string }>('rename_counterparty')
  const outside = t.members.filter((m) => m.counterparty_id)
  const [memberId, setMemberId] = useState(outside[0]?.id ?? '')
  const current = outside.find((m) => m.id === memberId)
  const [name, setName] = useState(current?.name ?? '')
  const [error, setError] = useState<string | null>(null)

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    if (!current?.counterparty_id) return
    const clean = name.trim()
    if (clean.length === 0 || clean.length > 80) {
      setError('Escribe un nombre de 1 a 80 letras.')
      return
    }
    setError(null)
    try {
      await rename.mutateAsync({ p_counterparty_id: current.counterparty_id, p_name: clean })
      toast.success('Nombre actualizado')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Cambiar nombre">
        <h2 className="text-lg font-semibold">Cambiar nombre</h2>
        {(error || rename.error) && <Notice tone="error">{error ?? rename.error!.message}</Notice>}
        <SelectField label="Participante" value={memberId}
          onChange={(e) => { setMemberId(e.target.value); setName(outside.find((m) => m.id === e.target.value)?.name ?? '') }}>
          {outside.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
        </SelectField>
        <Field label="Nombre nuevo" value={name} onChange={(e) => setName(e.target.value)} maxLength={80} autoComplete="off" />
        <CardText>Solo cambia cómo se llama; no mueve dinero. Se ve igual en todas las tandas donde aparece esta persona.</CardText>
        <div className="flex gap-2">
          <Button type="submit" loading={rename.isPending}>Guardar nombre</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function SwapForm({ tanda: t, onDone }: { tanda: TandaDetail; onDone: () => void }) {
  const swap = useOperation<Record<string, unknown>, { version: number }>('swap_tanda_turns')
  const pending = t.rounds.filter((r) => r.status === 'pending')
  const [a, setA] = useState(String(pending[0]?.round_no ?? ''))
  const [b, setB] = useState(String(pending[1]?.round_no ?? ''))
  const [error, setError] = useState<string | null>(null)
  const label = (round: (typeof pending)[number]) => `Ronda ${round.round_no} · ${memberName(t.members.find((m) => m.id === round.tanda_member_id))}`

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    if (a === b) {
      setError('Elige dos rondas distintas.')
      return
    }
    setError(null)
    try {
      await swap.mutateAsync({ p_tanda_id: t.id, p_expected_version: t.version, p_round_a: Number(a), p_round_b: Number(b) })
      toast.success('Turnos intercambiados')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Cambiar turnos">
        <h2 className="text-lg font-semibold">Cambiar turnos</h2>
        {(error || swap.error) && <Notice tone="error">{error ?? swap.error!.message}</Notice>}
        <SelectField label="Esta ronda" value={a} onChange={(e) => setA(e.target.value)}>
          {pending.map((r) => <option key={r.round_no} value={r.round_no}>{label(r)}</option>)}
        </SelectField>
        <SelectField label="con esta ronda" value={b} onChange={(e) => setB(e.target.value)}>
          {pending.map((r) => <option key={r.round_no} value={r.round_no}>{label(r)}</option>)}
        </SelectField>
        <CardText>Solo turnos que aún no se entregan. El cambio queda en el historial.</CardText>
        <div className="flex gap-2">
          <Button type="submit" loading={swap.isPending}>Intercambiar</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}
