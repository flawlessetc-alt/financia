import { ChevronRight, Plus, Target } from 'lucide-react'
import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented, SelectField } from '@/components/ui/select'
import { formatDay, formatShortDay, todayMx } from '@/lib/dates'
import { formatMoney, parseAmountInput } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { type Account, useTransactions, usableAccounts } from './data'
import {
  GOAL_KIND_LABEL,
  GOAL_PAYMENT_LABEL,
  GOAL_PRIORITY_LABEL,
  GOAL_STATUS_LABEL,
  type GoalDetail,
  type GoalKind,
  type GoalPaymentMethod,
  type GoalPriority,
  type GoalSummary,
  useGoalDetail,
  useGoalsOverview,
} from './goals'
import { ProgressBar } from './GoalsHome'
import { Loading, ownerLabel, PageHeader, useLookups } from './ui'

// Metas y compras futuras (5A). Los importes llegan calculados por la base.

type Lookups = ReturnType<typeof useLookups>

const MONEY_KINDS: Account['kind'][] = ['cash', 'checking', 'savings']
const PRIORITIES: GoalPriority[] = ['high', 'medium', 'low']
const METHODS: GoalPaymentMethod[] = ['cash', 'card', 'msi', 'loan']

function isPositive(value: number | string | null | undefined): boolean {
  return Number(value ?? 0) > 0
}

function whose(goal: Pick<GoalSummary, 'is_shared' | 'owner_id'>, lookups: Lookups): string {
  if (goal.is_shared) return 'De las dos'
  return ownerLabel(lookups.ownerById.get(goal.owner_id), lookups.myOwner?.id)
}

/** Cuentas donde puedo apartar para la meta (D48): las mías o las comunes en una meta de las dos. */
function allocatableAccounts(goal: GoalSummary, lookups: Lookups): Account[] {
  const mine = lookups.myOwner?.id
  const shared = lookups.owners.find((o) => o.kind === 'shared')?.id
  return usableAccounts(lookups.accounts).filter((a) => {
    if (!MONEY_KINDS.includes(a.kind) || a.savings_goal_id) return false
    if (goal.is_shared) return a.owner_id === mine || a.owner_id === shared
    return a.owner_id === goal.owner_id && (a.owner_id === mine || a.owner_id === shared)
  })
}

// ---------------------------------------------------------------------
// Lista
// ---------------------------------------------------------------------

export function GoalsPage() {
  const lookups = useLookups()
  const overview = useGoalsOverview()
  if (lookups.loading || overview.isPending) return <Loading />
  if (overview.error) return <Notice tone="error">{overview.error.message}</Notice>
  const open = overview.data.goals.filter((g) => g.status === 'active' || g.status === 'paused')
  const closed = overview.data.goals.filter((g) => g.status !== 'active' && g.status !== 'paused')

  return (
    <div className="space-y-6">
      <PageHeader
        title="Metas"
        description="Lo que quieren lograr o comprar. Ahorrar para una meta es apartar dinero: no se gasta ni se mueve."
        action={<Link to="/metas/nueva"><Button size="sm"><Plus className="h-4 w-4" aria-hidden /> Nueva</Button></Link>}
      />
      {open.length === 0 ? (
        <Card className="space-y-2">
          <Target className="h-6 w-6 text-brand-600" aria-hidden />
          <CardText>¿Quieres juntar para emergencias, unas vacaciones o una compra? Crea una meta y aparta dinero para ella; la app te dice cuánto llevas y cuánto falta.</CardText>
        </Card>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {open.map((g) => <GoalRow key={g.id} goal={g} lookups={lookups} />)}
        </div>
      )}
      {closed.length > 0 && (
        <details>
          <summary className="cursor-pointer px-1 text-sm text-slate-600">Cumplidas, compradas y descartadas ({closed.length})</summary>
          <div className="mt-2 divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {closed.map((g) => <GoalRow key={g.id} goal={g} lookups={lookups} />)}
          </div>
        </details>
      )}
    </div>
  )
}

function GoalRow({ goal: g, lookups }: { goal: GoalSummary; lookups: Lookups }) {
  return (
    <Link to={`/metas/${g.id}`} className="block space-y-2 px-4 py-3 hover:bg-slate-50" data-testid="meta">
      <div className="flex items-center gap-3">
        <div className="min-w-0 flex-1">
          <p className="truncate font-medium">
            {g.name}
            {g.status !== 'active' && <span className="ml-2 text-xs font-normal text-slate-500">{GOAL_STATUS_LABEL[g.status]}</span>}
          </p>
          <p className="truncate text-sm text-slate-500">
            {GOAL_KIND_LABEL[g.kind]} · {whose(g, lookups)} · prioridad {GOAL_PRIORITY_LABEL[g.priority].toLowerCase()}
            {g.target_date && ` · para el ${formatShortDay(g.target_date)}`}
          </p>
        </div>
        <span className="text-right text-sm tabular-nums">
          <span className="font-semibold">{formatMoney(g.saved)}</span>
          <span className="block text-xs text-slate-500">de {formatMoney(g.target_amount)}</span>
        </span>
        <ChevronRight className="h-4 w-4 text-slate-400" aria-hidden />
      </div>
      <ProgressBar percent={g.percent} />
      {g.status === 'active' && g.per_fortnight !== null && (
        <p className="text-sm text-slate-600">Para llegar a tiempo: aparta {formatMoney(g.per_fortnight)} por quincena</p>
      )}
      {g.is_late && <p className="text-sm font-medium text-amber-700">Ya pasó la fecha y faltan {formatMoney(g.remaining)}</p>}
      {g.think_done && g.status === 'active' && <p className="text-sm font-medium text-brand-700">Ya pasaron 24 horas: ¿sigues queriendo comprarla?</p>}
    </Link>
  )
}

// ---------------------------------------------------------------------
// Alta y edición
// ---------------------------------------------------------------------

export function NewGoalPage() {
  const lookups = useLookups()
  if (lookups.loading) return <Loading />
  return (
    <div className="space-y-6">
      <PageHeader title="Nueva meta" description="Una meta no mueve dinero: lo que apartas para ella sigue en tu cuenta, pero ya no cuenta como disponible." />
      <GoalForm lookups={lookups} />
    </div>
  )
}

function GoalForm({ lookups, goal, onDone }: { lookups: Lookups; goal?: GoalDetail; onDone?: () => void }) {
  const { householdId } = useMembership()
  const navigate = useNavigate()
  const create = useOperation<Record<string, unknown>, { id: string }>('create_savings_goal')
  const update = useOperation<Record<string, unknown>, { id: string }>('update_savings_goal')
  const operation = goal ? update : create
  const me = lookups.myOwner
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  const [kind, setKind] = useState<GoalKind>(goal?.kind ?? 'savings')
  const [whoseGoal, setWhose] = useState<'me' | 'both'>('me')
  const [name, setName] = useState(goal?.name ?? '')
  const [amount, setAmount] = useState(goal ? String(goal.target_amount) : '')
  const [date, setDate] = useState(goal?.target_date ?? '')
  const [priority, setPriority] = useState<GoalPriority>(goal?.priority ?? 'medium')
  const [method, setMethod] = useState<GoalPaymentMethod | ''>(goal?.payment_method ?? '')
  const [financing, setFinancing] = useState(goal?.allows_financing ?? false)
  const [description, setDescription] = useState(goal?.description ?? '')
  const [errors, setErrors] = useState<Record<string, string>>({})

  if (!me) return <CardText>No encontramos tu titular en el espacio.</CardText>
  const purchase = kind === 'purchase'

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!name.trim()) next.name = 'Escribe un nombre para la meta.'
    if (value === null) next.amount = purchase ? 'Escribe cuánto cuesta (aproximado).' : 'Escribe cuánto quieres juntar.'
    if (date && date < todayMx() && date !== goal?.target_date) next.date = 'La fecha objetivo no puede ser antes de hoy.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    const common = {
      p_name: name.trim(),
      p_target_amount: value,
      p_target_date: date || null,
      p_priority: priority,
      p_payment_method: purchase && method ? method : null,
      p_allows_financing: purchase && financing,
      p_description: description.trim() || null,
    }
    try {
      if (goal) {
        await update.mutateAsync({ p_goal_id: goal.id, p_expected_version: goal.version, ...common })
        toast.success('Meta actualizada')
        onDone?.()
      } else {
        const response = await create.mutateAsync({
          p_household_id: householdId,
          p_owner_id: whoseGoal === 'both' && shared ? shared.id : me.id,
          p_kind: kind,
          ...common,
        })
        toast.success('Meta creada')
        navigate(`/metas/${response.result.id}`, { replace: true })
      }
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label={goal ? 'Editar meta' : 'Nueva meta'}>
      {operation.error && <Notice tone="error">{operation.error.message}</Notice>}
      {!goal && (
        <Segmented label="Tipo de meta" value={kind} onChange={setKind}
          options={[{ value: 'savings', label: 'Ahorrar' }, { value: 'purchase', label: 'Comprar algo' }]} />
      )}
      {!goal && shared && (
        <SelectField label="¿De quién es?" value={whoseGoal} onChange={(e) => setWhose(e.target.value as 'me' | 'both')}
          hint={whoseGoal === 'both' ? 'Cada quien aparta en sus propias cuentas o en las del ahorro común. El dinero no cambia de dueña.' : undefined}>
          <option value="me">Mía</option>
          <option value="both">De las dos</option>
        </SelectField>
      )}
      <Field label="Nombre" value={name} onChange={(e) => setName(e.target.value)} error={errors.name}
        placeholder={purchase ? 'Laptop, refrigerador…' : 'Emergencias, vacaciones…'} maxLength={60} />
      <Field label={purchase ? 'Precio estimado' : '¿Cuánto quieres juntar?'} inputMode="decimal" placeholder="0.00"
        value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount} />
      <Field label="Fecha objetivo (opcional)" type="date" value={date} onChange={(e) => setDate(e.target.value)} error={errors.date}
        hint="Con fecha, la app te dice cuánto apartar por quincena. Es solo una guía: no resta de tu disponible." />
      <SelectField label="Prioridad" value={priority} onChange={(e) => setPriority(e.target.value as GoalPriority)}>
        {PRIORITIES.map((p) => <option key={p} value={p}>{GOAL_PRIORITY_LABEL[p]}</option>)}
      </SelectField>
      {purchase && (
        <>
          <SelectField label="¿Cómo piensas pagarla?" value={method} onChange={(e) => setMethod(e.target.value as GoalPaymentMethod | '')}>
            <option value="">Todavía no sé</option>
            {METHODS.map((m) => <option key={m} value={m}>{GOAL_PAYMENT_LABEL[m]}</option>)}
          </SelectField>
          <label className="flex items-start gap-3 text-sm">
            <input type="checkbox" className="mt-0.5 h-5 w-5" checked={financing} onChange={(e) => setFinancing(e.target.checked)} />
            <span>Aceptaría financiarla <span className="block text-slate-500">Meses sin intereses o un crédito.</span></span>
          </label>
        </>
      )}
      <Field label="Descripción (opcional)" value={description} onChange={(e) => setDescription(e.target.value)} maxLength={500} />
      <div className="flex gap-2">
        <Button type="submit" className={goal ? undefined : 'w-full'} loading={operation.isPending}>{goal ? 'Guardar' : 'Crear meta'}</Button>
        {goal && <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>}
      </div>
    </form>
  )
}

// ---------------------------------------------------------------------
// Detalle
// ---------------------------------------------------------------------

type Panel = 'none' | 'edit' | 'allocate' | 'account' | 'purchase' | 'achieve' | 'discard'

export function GoalDetailPage() {
  const { goalId = '' } = useParams()
  const lookups = useLookups()
  const detail = useGoalDetail(goalId)
  const [panel, setPanel] = useState<Panel>('none')
  const status = useOperation<Record<string, unknown>, { version: number }>('set_savings_goal_status')
  const thinking = useOperation<Record<string, unknown>, { version: number }>('set_goal_thinking')

  if (lookups.loading || detail.isPending) return <Loading />
  if (detail.error) return <Notice tone="error">{detail.error.message}</Notice>
  const g = detail.data
  const open = g.status === 'active' || g.status === 'paused'
  const close = () => setPanel('none')
  const active = g.allocations.filter((a) => !a.released_at)
  const released = g.allocations.filter((a) => a.released_at)

  const changeStatus = async (next: 'active' | 'paused') => {
    try {
      await status.mutateAsync({ p_goal_id: g.id, p_expected_version: g.version, p_status: next, p_release: false })
      toast.success(next === 'paused' ? 'Meta en pausa: lo ahorrado se queda' : 'Meta activa otra vez')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  const think = async (value: boolean) => {
    try {
      await thinking.mutateAsync({ p_goal_id: g.id, p_expected_version: g.version, p_thinking: value })
      toast.success(value ? 'Te lo recordamos en 24 horas' : 'Listo')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">
          {GOAL_KIND_LABEL[g.kind]} · {whose(g, lookups)} · prioridad {GOAL_PRIORITY_LABEL[g.priority].toLowerCase()}
          {g.status !== 'active' && ` · ${GOAL_STATUS_LABEL[g.status]}`}
        </p>
        <h1 className="text-2xl font-semibold">{g.name}</h1>
        {g.description && <p className="mt-1 text-sm text-slate-600">{g.description}</p>}
        {g.kind === 'purchase' && (g.payment_method || g.allows_financing) && (
          <p className="mt-1 text-sm text-slate-600">
            {g.payment_method ? GOAL_PAYMENT_LABEL[g.payment_method] : 'Forma de pago por decidir'}
            {g.allows_financing && ' · aceptarías financiarla'}
          </p>
        )}
        {g.kind === 'purchase' && g.status === 'active' && (
          <Link to={`/simulador?meta=${g.id}`} className="mt-2 inline-block">
            <Button size="sm" variant="outline">Simular la compra</Button>
          </Link>
        )}
        {g.kind === 'purchase' && (
          <Link to={`/simulador/escenarios?meta=${g.id}`} className="ml-2 mt-2 inline-block text-sm text-brand-700 underline">
            Escenarios guardados
          </Link>
        )}
      </div>

      <Card className="space-y-2">
        <div className="flex items-baseline justify-between gap-2">
          <CardText>Llevas</CardText>
          <CardText>{g.percent}%</CardText>
        </div>
        <p className="text-3xl font-bold tabular-nums" data-testid="ahorrado">{formatMoney(g.saved)}</p>
        <ProgressBar percent={g.percent} />
        <CardText>
          de {formatMoney(g.target_amount)}{g.target_date && ` para el ${formatDay(g.target_date)}`}
          {isPositive(g.remaining) ? ` · faltan ${formatMoney(g.remaining)}` : ' · ¡ya lo juntaste!'}
        </CardText>
        {g.status === 'active' && g.per_fortnight !== null && (
          <CardText>
            <span data-testid="ritmo">Para llegar a tiempo: aparta {formatMoney(g.per_fortnight)} por quincena ({g.fortnights_left} {g.fortnights_left === 1 ? 'quincena' : 'quincenas'}).</span>{' '}
            Es una guía: no resta de tu disponible hasta que lo apartas.
          </CardText>
        )}
        {g.is_late && <p className="text-sm font-medium text-amber-700">Ya pasó la fecha objetivo. Puedes cambiarla o seguir a tu ritmo.</p>}
        {g.is_shared && g.by_owner.length > 0 && (
          <ul className="space-y-0.5 pt-1 text-sm" data-testid="por-persona">
            {g.by_owner.map((o) => {
              const owner = lookups.ownerById.get(o.owner_id)
              return (
                <li key={o.owner_id} className="flex justify-between">
                  <span className="text-slate-600">{owner?.kind === 'shared' ? 'Ahorro común' : ownerLabel(owner, lookups.myOwner?.id)}</span>
                  <span className="tabular-nums">{formatMoney(o.amount)}</span>
                </li>
              )
            })}
          </ul>
        )}
      </Card>

      {g.status === 'purchased' && (
        <Notice tone="success">
          Comprada. Lo apartado se liberó.{' '}
          {g.purchase_transaction_id && <Link to={`/movimientos/${g.purchase_transaction_id}`} className="font-medium text-brand-700">Ver el gasto</Link>}
        </Notice>
      )}
      {g.status === 'achieved' && <Notice tone="success">¡Meta cumplida!</Notice>}
      {g.status === 'paused' && <Notice>En pausa: lo ahorrado se queda, pero no se aparta más hasta reactivarla.</Notice>}
      {!g.can_manage && <Notice>Solo {whose(g, lookups)} maneja esta meta. Tú la ves.</Notice>}

      {g.can_manage && g.status === 'active' && g.thinking && g.think_until && (
        <Notice>
          Te lo estás pensando hasta el {formatShortDay(g.think_until.slice(0, 10))} a las {new Date(g.think_until).toLocaleTimeString('es-MX', { hour: '2-digit', minute: '2-digit' })}. Nada está bloqueado.
        </Notice>
      )}
      {g.can_manage && g.status === 'active' && g.think_done && (
        <Card className="space-y-2" data-testid="decidir-24h">
          <p className="font-medium">Ya pasaron 24 horas. ¿Sigues queriendo comprar {g.name}?</p>
          <div className="flex flex-wrap gap-2">
            <Button size="sm" loading={thinking.isPending} onClick={() => think(false)}>Sí, sigo</Button>
            <Button size="sm" variant="outline" onClick={() => setPanel('discard')}>Ya no</Button>
          </div>
        </Card>
      )}

      {g.can_manage && open && panel === 'none' && (
        <div className="flex flex-wrap gap-2">
          {g.status === 'active' && <Button onClick={() => setPanel('allocate')}>Apartar para esta meta</Button>}
          {g.status === 'active' && <Button variant="outline" onClick={() => setPanel('account')}>Dedicar una cuenta de ahorro</Button>}
          {g.kind === 'purchase' && <Button variant="outline" onClick={() => setPanel('purchase')}>Ya lo compré</Button>}
          {g.kind === 'purchase' && g.status === 'active' && !g.thinking && !g.think_done && (
            <Button variant="ghost" loading={thinking.isPending} onClick={() => think(true)}>Lo pienso 24 horas</Button>
          )}
          {g.reached && <Button variant="ghost" onClick={() => setPanel('achieve')}>Marcar cumplida</Button>}
          <Button variant="ghost" onClick={() => setPanel('edit')}>Editar</Button>
          <Button variant="ghost" loading={status.isPending} onClick={() => changeStatus(g.status === 'active' ? 'paused' : 'active')}>
            {g.status === 'active' ? 'Pausar' : 'Reactivar'}
          </Button>
          <Button variant="ghost" onClick={() => setPanel('discard')}>Descartar</Button>
        </div>
      )}
      {g.can_manage && (g.status === 'achieved' || g.status === 'discarded') && panel === 'none' && (
        <Button variant="ghost" loading={status.isPending} onClick={() => changeStatus('active')}>Reactivar</Button>
      )}
      {panel === 'edit' && <Card><GoalForm lookups={lookups} goal={g} onDone={close} /></Card>}
      {panel === 'allocate' && <AllocateForm goal={g} lookups={lookups} onDone={close} />}
      {panel === 'account' && <DedicateForm goal={g} lookups={lookups} onDone={close} />}
      {panel === 'purchase' && <PurchaseForm goal={g} lookups={lookups} onDone={close} />}
      {(panel === 'achieve' || panel === 'discard') && <ClosePanel goal={g} target={panel === 'achieve' ? 'achieved' : 'discarded'} onDone={close} />}

      <section className="space-y-2" aria-label="Lo ahorrado">
        <h2 className="text-lg font-semibold">Lo ahorrado</h2>
        {active.length === 0 && g.accounts.length === 0 ? (
          <CardText>Todavía no hay nada apartado para esta meta.</CardText>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {g.accounts.map((a) => <DedicatedRow key={a.account_id} goal={g} row={a} lookups={lookups} />)}
            {active.map((a) => <AllocationRow key={a.id} allocation={a} lookups={lookups} />)}
          </div>
        )}
        {released.length > 0 && (
          <details>
            <summary className="cursor-pointer px-1 text-sm text-slate-600">Apartados liberados ({released.length})</summary>
            <ul className="mt-2 space-y-1 px-1 text-sm text-slate-500">
              {released.map((a) => (
                <li key={a.id}>{lookups.accountById.get(a.account_id)?.name ?? 'Cuenta'} · {formatMoney(a.amount)} · liberado el {formatShortDay(a.released_at!.slice(0, 10))}</li>
              ))}
            </ul>
          </details>
        )}
      </section>
    </div>
  )
}

function AllocationRow({ allocation: a, lookups }: { allocation: GoalDetail['allocations'][number]; lookups: Lookups }) {
  const release = useOperation<Record<string, unknown>, unknown>('release_allocation')
  const account = lookups.accountById.get(a.account_id)
  const onRelease = async () => {
    try {
      await release.mutateAsync({ p_allocation_id: a.id, p_expected_version: a.version })
      toast.success('Apartado liberado: vuelve a contar como disponible')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  return (
    <div className="flex items-center gap-3 px-4 py-3" data-testid="apartado-meta">
      <div className="min-w-0 flex-1">
        <p className="truncate font-medium">Apartado en {account?.name ?? 'una cuenta'}</p>
        <p className="text-sm text-slate-500">{ownerLabel(lookups.ownerById.get(account?.owner_id ?? ''), lookups.myOwner?.id)} · desde el {formatShortDay(a.created_at.slice(0, 10))}</p>
      </div>
      <span className="tabular-nums font-semibold">{formatMoney(a.amount)}</span>
      {a.can_manage && <Button size="sm" variant="ghost" loading={release.isPending} onClick={onRelease}>Liberar</Button>}
    </div>
  )
}

function DedicatedRow({ goal: g, row, lookups }: { goal: GoalDetail; row: GoalDetail['accounts'][number]; lookups: Lookups }) {
  const setAccount = useOperation<Record<string, unknown>, unknown>('set_goal_account')
  const account = lookups.accountById.get(row.account_id)
  const onRemove = async () => {
    try {
      await setAccount.mutateAsync({ p_goal_id: g.id, p_account_id: row.account_id, p_dedicated: false })
      toast.success('La cuenta ya no está dedicada a esta meta')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  return (
    <div className="flex items-center gap-3 px-4 py-3" data-testid="cuenta-meta">
      <div className="min-w-0 flex-1">
        <p className="truncate font-medium">{account?.name ?? 'Cuenta de ahorro'}</p>
        <p className="text-sm text-slate-500">Cuenta dedicada: todo su saldo cuenta para la meta</p>
      </div>
      <span className="tabular-nums font-semibold">{formatMoney(row.balance)}</span>
      {row.can_manage && <Button size="sm" variant="ghost" loading={setAccount.isPending} onClick={onRemove}>Quitar</Button>}
    </div>
  )
}

function AllocateForm({ goal: g, lookups, onDone }: { goal: GoalDetail; lookups: Lookups; onDone: () => void }) {
  const allocate = useOperation<Record<string, unknown>, { id: string }>('allocate_to_goal')
  const accounts = allocatableAccounts(g, lookups)
  const [accountId, setAccountId] = useState(accounts[0]?.id ?? '')
  const [amount, setAmount] = useState(g.per_fortnight !== null ? String(g.per_fortnight) : '')
  const [error, setError] = useState<string | null>(null)

  if (accounts.length === 0) {
    return <Card><CardText>No tienes cuentas de efectivo, débito o ahorro donde apartar para esta meta.</CardText></Card>
  }
  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const value = parseAmountInput(amount)
    if (value === null) {
      setError('Escribe cuánto quieres apartar.')
      return
    }
    setError(null)
    try {
      await allocate.mutateAsync({ p_goal_id: g.id, p_account_id: accountId, p_amount: value })
      toast.success('Dinero apartado para la meta')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }
  const serverError = allocate.error
    ? allocate.error.code === 'allocation_exceeds_balance' ? 'No alcanza: lo apartado en esa cuenta no puede pasar su saldo.' : allocate.error.message
    : null
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Apartar para esta meta">
        <h2 className="text-lg font-semibold">Apartar para esta meta</h2>
        {(error || serverError) && <Notice tone="error">{error ?? serverError}</Notice>}
        <SelectField label="¿En qué cuenta?" value={accountId} onChange={(e) => setAccountId(e.target.value)}
          hint="El dinero se queda en la cuenta; solo deja de contar como disponible.">
          {accounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
        </SelectField>
        <Field label="Importe" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} />
        <div className="flex gap-2">
          <Button type="submit" loading={allocate.isPending}>Apartar</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function DedicateForm({ goal: g, lookups, onDone }: { goal: GoalDetail; lookups: Lookups; onDone: () => void }) {
  const setAccount = useOperation<Record<string, unknown>, unknown>('set_goal_account')
  const accounts = allocatableAccounts(g, lookups).filter((a) => a.kind === 'savings')
  const [accountId, setAccountId] = useState(accounts[0]?.id ?? '')
  if (accounts.length === 0) {
    return (
      <Card className="space-y-2">
        <CardText>No tienes cuentas de ahorro libres para dedicar. <Link to="/cuentas/nueva" className="font-medium text-brand-700 underline">Crear una</Link></CardText>
        <Button size="sm" variant="ghost" onClick={onDone}>Cerrar</Button>
      </Card>
    )
  }
  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    try {
      await setAccount.mutateAsync({ p_goal_id: g.id, p_account_id: accountId, p_dedicated: true })
      toast.success('Cuenta dedicada a la meta')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Dedicar una cuenta de ahorro">
        <h2 className="text-lg font-semibold">Dedicar una cuenta de ahorro</h2>
        {setAccount.error && <Notice tone="error">{setAccount.error.message}</Notice>}
        <SelectField label="Cuenta de ahorro" value={accountId} onChange={(e) => setAccountId(e.target.value)}
          hint="Todo su saldo cuenta como ahorrado para esta meta.">
          {accounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
        </SelectField>
        <div className="flex gap-2">
          <Button type="submit" loading={setAccount.isPending}>Dedicar</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function ClosePanel({ goal: g, target, onDone }: { goal: GoalDetail; target: 'achieved' | 'discarded'; onDone: () => void }) {
  const status = useOperation<Record<string, unknown>, { released: number }>('set_savings_goal_status')
  const hasSavings = isPositive(g.saved)
  const [release, setRelease] = useState(target === 'discarded')
  const onConfirm = async () => {
    try {
      await status.mutateAsync({ p_goal_id: g.id, p_expected_version: g.version, p_status: target, p_release: hasSavings && release })
      toast.success(target === 'achieved' ? '¡Meta cumplida!' : 'Meta descartada')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }
  return (
    <Card className="space-y-3" aria-label={target === 'achieved' ? 'Marcar cumplida' : 'Descartar'}>
      <h2 className="text-lg font-semibold">{target === 'achieved' ? 'Marcar cumplida' : 'Descartar meta'}</h2>
      {status.error && <Notice tone="error">{status.error.message}</Notice>}
      {hasSavings && (
        <label className="flex items-start gap-3 text-sm">
          <input type="checkbox" className="mt-0.5 h-5 w-5" checked={release} onChange={(e) => setRelease(e.target.checked)} />
          <span>
            Liberar lo apartado ({formatMoney(g.saved)})
            <span className="block text-slate-500">Vuelve a contar como disponible y las cuentas dedicadas quedan libres. Si no lo marcas, sigue apartado.</span>
          </span>
        </label>
      )}
      <div className="flex gap-2">
        <Button loading={status.isPending} onClick={onConfirm}>{target === 'achieved' ? 'Sí, cumplida' : 'Sí, descartar'}</Button>
        <Button variant="ghost" onClick={onDone}>Cancelar</Button>
      </div>
    </Card>
  )
}

function PurchaseForm({ goal: g, lookups, onDone }: { goal: GoalDetail; lookups: Lookups; onDone: () => void }) {
  const purchase = useOperation<Record<string, unknown>, { transaction_id: string; released: number }>('purchase_savings_goal')
  const recent = useTransactions({ limit: 30 })
  const mine = lookups.myOwner?.id
  const shared = lookups.owners.find((o) => o.kind === 'shared')?.id
  const accounts = usableAccounts(lookups.accounts).filter(
    (a) => (a.owner_id === mine || a.owner_id === shared) && [...MONEY_KINDS, 'credit_card'].includes(a.kind),
  )
  const categories = lookups.categories.filter((c) => c.kind === 'expense' && !c.is_member_internal && !c.system_key && !c.archived_at)
  const expenses = (recent.data ?? []).filter((t) => t.type === 'expense' && t.status === 'posted')
  const [mode, setMode] = useState<'new' | 'existing'>('new')
  const [accountId, setAccountId] = useState(accounts[0]?.id ?? '')
  const [categoryId, setCategoryId] = useState(categories[0]?.id ?? '')
  const [amount, setAmount] = useState(String(g.target_amount))
  const [date, setDate] = useState(todayMx())
  const [txId, setTxId] = useState('')
  const [error, setError] = useState<string | null>(null)

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const value = parseAmountInput(amount)
    if (mode === 'new' && (value === null || !accountId || !categoryId || !date)) {
      setError('Completa cuenta, importe, categoría y fecha.')
      return
    }
    if (mode === 'existing' && !txId) {
      setError('Elige el gasto que ya capturaste.')
      return
    }
    setError(null)
    try {
      await purchase.mutateAsync(mode === 'new'
        ? { p_goal_id: g.id, p_expected_version: g.version, p_transaction_id: null, p_operation_date: date, p_amount: value,
            p_account_id: accountId, p_category_id: categoryId, p_description: g.name }
        : { p_goal_id: g.id, p_expected_version: g.version, p_transaction_id: txId, p_operation_date: null, p_amount: null,
            p_account_id: null, p_category_id: null, p_description: null })
      toast.success('¡Comprada! Lo apartado se liberó')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Ya lo compré">
        <h2 className="text-lg font-semibold">Ya lo compré</h2>
        {(error || purchase.error) && <Notice tone="error">{error ?? purchase.error!.message}</Notice>}
        <Segmented label="El gasto" value={mode} onChange={setMode}
          options={[{ value: 'new', label: 'Registrarlo ahora' }, { value: 'existing', label: 'Ya lo capturé' }]} />
        {mode === 'new' ? (
          <>
            <SelectField label="¿Con qué pagaste?" value={accountId} onChange={(e) => setAccountId(e.target.value)}>
              {accounts.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
            </SelectField>
            <Field label="Importe" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
            <SelectField label="Categoría" value={categoryId} onChange={(e) => setCategoryId(e.target.value)}>
              {categories.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
            </SelectField>
            <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} />
          </>
        ) : (
          <SelectField label="¿Cuál gasto?" value={txId} onChange={(e) => setTxId(e.target.value)}>
            <option value="">Elige un gasto reciente</option>
            {expenses.map((t) => (
              <option key={t.id} value={t.id}>{formatShortDay(t.operation_date)} · {t.description ?? 'Gasto'} · {formatMoney(t.amount)}</option>
            ))}
          </SelectField>
        )}
        <CardText>Al guardar, la meta queda como comprada y lo apartado para ella se libera, para que no siga restando de tu disponible.</CardText>
        <div className="flex gap-2">
          <Button type="submit" loading={purchase.isPending}>Guardar</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

