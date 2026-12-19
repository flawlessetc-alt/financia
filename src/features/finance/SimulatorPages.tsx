import { useQueryClient } from '@tanstack/react-query'
import { Calculator, Plus, Trash2 } from 'lucide-react'
import { useState } from 'react'
import { Link, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import { householdKeys, useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented, SelectField } from '@/components/ui/select'
import { formatFortnight, formatShortDay, todayMx } from '@/lib/dates'
import { formatMoney, isNegative, parseAmountInput } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { cn } from '@/lib/utils'
import type { Owner } from './data'
import { type GoalDetail, useGoalDetail } from './goals'
import type { ViewKind } from './planning'
import {
  ALTERNATIVE_LABEL,
  type ProjectionFortnight,
  type ProjectionItem,
  type Scenario,
  type ScenarioEvent,
  type SimAlternative,
  type SimReason,
  type SimulationInput,
  useProjection,
  useSimulation,
  useWhatIf,
  type Verdict,
  VERDICT_LABEL,
} from './projection'
import { Loading, PageHeader, useLookups } from './ui'

// Proyección por quincena, "¿Qué pasa si…?" y simulador de compras (5B).
// Las cifras llegan calculadas por la base; aquí no se suma dinero.

type Lookups = ReturnType<typeof useLookups>
type ViewChoice = 'me' | 'other' | 'joint' | 'shared'

function resolveView(choice: ViewChoice, lookups: Lookups): { view: ViewKind; ownerId: string | null; owners: Owner[] } {
  const me = lookups.myOwner
  const other = lookups.owners.find((o) => o.kind === 'member' && o.id !== me?.id)
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  if (choice === 'other' && other) return { view: 'member', ownerId: other.id, owners: [other] }
  if (choice === 'shared') return { view: 'shared', ownerId: null, owners: shared ? [shared] : [] }
  if (choice === 'joint') return { view: 'joint', ownerId: null, owners: lookups.owners.filter((o) => o.kind !== 'fund') }
  return { view: 'member', ownerId: me?.id ?? null, owners: me ? [me] : [] }
}

function viewOptions(lookups: Lookups, withOther = true): { value: ViewChoice; label: string }[] {
  const other = lookups.owners.find((o) => o.kind === 'member' && o.id !== lookups.myOwner?.id)
  return [
    { value: 'me', label: 'Yo' },
    ...(other && withOther ? [{ value: 'other' as const, label: other.display_name }] : []),
    ...(other ? [{ value: 'joint' as const, label: 'Juntos' }] : []),
    { value: 'shared', label: 'Ahorro común' },
  ]
}

/** Quincena con año cuando no es el año en curso. */
function fortnightLabel(start: string, today: string): string {
  const year = start.slice(0, 4)
  return `${formatFortnight(start)}${year !== today.slice(0, 4) ? ` de ${year}` : ''}`
}

function Money({ value, className }: { value: number | string; className?: string }) {
  return <span className={cn('tabular-nums', isNegative(value) && 'text-red-700', className)}>{formatMoney(value)}</span>
}

const VERDICT_STYLE: Record<Verdict, string> = {
  ok: 'bg-emerald-50 text-emerald-800 border-emerald-200',
  tight: 'bg-amber-50 text-amber-900 border-amber-200',
  not_now: 'bg-red-50 text-red-800 border-red-200',
}

export function VerdictBadge({ verdict }: { verdict: Verdict }) {
  return (
    <span className={cn('inline-block rounded-full border px-3 py-1 text-sm font-semibold', VERDICT_STYLE[verdict])} data-testid="veredicto">
      {VERDICT_LABEL[verdict]}
    </span>
  )
}

function reasonText(r: SimReason): string {
  const day = r.date ? formatShortDay(r.date) : ''
  switch (r.code) {
    case 'goes_negative':
      return `El saldo bajaría a ${formatMoney(r.amount)} el ${day}.`
    case 'below_cushion':
      return `Lo más bajo sería ${formatMoney(r.amount)} el ${day}: debajo del colchón de ${formatMoney(r.cushion)} en ${r.fortnights} ${r.fortnights === 1 ? 'quincena' : 'quincenas'}.`
    case 'stays_above':
      return `Lo más bajo sería ${formatMoney(r.amount)} el ${day}; no baja del colchón.`
    case 'base_negative':
      return `Aun sin esta compra, el saldo bajaría a ${formatMoney(r.amount)} el ${day}.`
    case 'interest':
      return `Pagarías ${formatMoney(r.amount)} de intereses.`
    case 'beyond_horizon':
      return `${r.count} ${r.count === 1 ? 'pago cae' : 'pagos caen'} después de los 12 meses que se proyectan.`
    case 'wait_until':
      return `Apartando cada quincena, podrías comprarlo el ${day} (${r.fortnights} ${r.fortnights === 1 ? 'quincena' : 'quincenas'}).` +
        (r.saved && Number(r.saved) > 0 ? ` Ya cuenta lo que llevas ahorrado: ${formatMoney(r.saved)}.` : '')
    case 'savings_not_used':
      return `Llevas ${formatMoney(r.amount)} ahorrado para esta meta; no se usó para decidir.`
  }
}

// ---------------------------------------------------------------------
// Proyección y "¿Qué pasa si…?"
// ---------------------------------------------------------------------

export function ProjectionPage() {
  const lookups = useLookups()
  const [choice, setChoice] = useState<ViewChoice>('me')
  const { view, ownerId, owners } = resolveView(choice, lookups)
  const projection = useProjection(view, ownerId, !lookups.loading && (view !== 'member' || Boolean(ownerId)))

  if (lookups.loading || projection.isPending) return <Loading />
  if (projection.error) return <Notice tone="error">{projection.error.message}</Notice>
  const p = projection.data
  const cushionOwner = choice === 'me' ? lookups.myOwner : choice === 'shared' ? owners[0] : undefined

  return (
    <div className="space-y-6">
      <PageHeader
        title="Proyección"
        description="Cómo se vería tu dinero quincena por quincena durante los próximos 12 meses. Es un cálculo: no cambia nada."
        action={<Link to="/simulador"><Button size="sm" variant="outline"><Calculator className="h-4 w-4" aria-hidden /> Simular compra</Button></Link>}
      />
      <Segmented label="Ver" value={choice} onChange={setChoice} options={viewOptions(lookups)} />

      <Card className="space-y-2" data-testid="resumen-proyeccion">
        <CardText>Lo más bajo en 12 meses</CardText>
        <p className="text-3xl font-bold"><Money value={p.lowest} /></p>
        <CardText>
          el {formatShortDay(p.lowest_date)} · hoy empieza en {formatMoney(p.start)}
          {Number(p.allocated) > 0 && ` (sin ${formatMoney(p.allocated)} apartado)`}
        </CardText>
        <CushionLine cushion={p.cushion} belowCushion={p.below_cushion} owner={cushionOwner} joint={choice === 'joint'} />
      </Card>

      <section className="space-y-2" aria-label="Quincenas">
        <h2 className="px-1 text-lg font-semibold">Por quincena</h2>
        <FortnightList fortnights={p.fortnights} today={p.today} />
      </section>

      <WhatIfPanel view={view} ownerId={ownerId} fortnights={p.fortnights} today={p.today} until={p.until} key={choice} />
    </div>
  )
}

function CushionLine({ cushion, belowCushion, owner, joint }: { cushion: number; belowCushion: number; owner?: Owner; joint: boolean }) {
  const [editing, setEditing] = useState(false)
  return (
    <div className="space-y-2 border-t border-slate-100 pt-2">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <CardText data-testid="colchon">
          Colchón de seguridad: {formatMoney(cushion)}
          {joint && ' (la suma de los de cada quien)'}
          {Number(cushion) > 0 && (belowCushion > 0
            ? ` · debajo en ${belowCushion} ${belowCushion === 1 ? 'quincena' : 'quincenas'}`
            : ' · nunca baja de él')}
        </CardText>
        {owner && !editing && <Button size="sm" variant="ghost" onClick={() => setEditing(true)}>Cambiar colchón</Button>}
      </div>
      {owner && editing && <CushionForm owner={owner} current={cushion} onDone={() => setEditing(false)} />}
    </div>
  )
}

function CushionForm({ owner, current, onDone }: { owner: Owner; current: number; onDone: () => void }) {
  const save = useOperation<Record<string, unknown>, { owner_id: string }>('set_safety_cushion')
  const queryClient = useQueryClient()
  const { householdId } = useMembership()
  const [amount, setAmount] = useState(String(current ?? 0))
  const [error, setError] = useState<string | null>(null)
  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const value = parseAmountInput(amount, { allowZero: true })
    if (value === null) {
      setError('Escribe un importe; 0 si no quieres colchón.')
      return
    }
    setError(null)
    try {
      await save.mutateAsync({ p_owner_id: owner.id, p_amount: value })
      await queryClient.invalidateQueries({ queryKey: householdKeys.all(householdId) })
      toast.success('Colchón guardado')
      onDone()
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Colchón de seguridad">
      {(error || save.error) && <Notice tone="error">{error ?? save.error?.message}</Notice>}
      <Field label="Importe del colchón" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)}
        hint="Lo mínimo que quieres conservar. Si una compra te deja debajo, el veredicto dice que queda justo." />
      <div className="flex gap-2">
        <Button type="submit" size="sm" loading={save.isPending}>Guardar</Button>
        <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
      </div>
    </form>
  )
}

function itemSign(item: ProjectionItem) {
  return isNegative(item.amount) ? '−' : '+'
}

function FortnightList({ fortnights, today, compare }: { fortnights: ProjectionFortnight[]; today: string; compare?: ProjectionFortnight[] }) {
  return (
    <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
      {fortnights.map((f, i) => (
        <details key={f.fortnight} className="group" data-testid="quincena">
          <summary className="flex cursor-pointer items-center gap-3 px-4 py-3 hover:bg-slate-50">
            <div className="min-w-0 flex-1">
              <p className="font-medium first-letter:uppercase">{fortnightLabel(f.fortnight, today)}</p>
              <p className={cn('text-sm', f.below_cushion ? 'text-amber-800' : 'text-slate-500')}>
                Lo más bajo <Money value={f.lowest} /> el {formatShortDay(f.lowest_date)}
                {f.below_cushion && ' · debajo del colchón'}
              </p>
            </div>
            <div className="text-right">
              <p className="font-semibold"><Money value={f.closing} /></p>
              {compare && <p className="text-xs text-slate-500">sin el escenario {formatMoney(compare[i]?.closing)}</p>}
            </div>
          </summary>
          <div className="space-y-1 px-4 pb-3 text-sm text-slate-600">
            <p>Empieza con <Money value={f.opening} /> · entra {formatMoney(f.income)} · sale {formatMoney(f.commitments)}
              {Number(f.scenario) !== 0 && <> · escenario <Money value={f.scenario} /></>}</p>
            {(f.items ?? []).map((item, k) => (
              <p key={k} className="flex justify-between gap-2">
                <span className="truncate">{formatShortDay(item.date)} · {item.label}{item.overdue && ' (vencido)'}</span>
                <span className={cn('tabular-nums', isNegative(item.amount) ? 'text-slate-900' : 'text-emerald-700')}>
                  {itemSign(item)}{formatMoney(String(item.amount).replace(/^-/, ''))}
                </span>
              </p>
            ))}
          </div>
        </details>
      ))}
    </div>
  )
}

interface DraftEvent extends ScenarioEvent { key: number }

function WhatIfPanel({ view, ownerId, fortnights, today, until }: {
  view: ViewKind; ownerId: string | null; fortnights: ProjectionFortnight[]; today: string; until: string
}) {
  const [events, setEvents] = useState<DraftEvent[]>([])
  const [skip, setSkip] = useState<string[]>([])
  const [scenario, setScenario] = useState<Scenario | null>(null)
  const [direction, setDirection] = useState<'outflow' | 'inflow'>('outflow')
  const [label, setLabel] = useState('')
  const [amount, setAmount] = useState('')
  const [date, setDate] = useState(today)
  const [skipChoice, setSkipChoice] = useState('')
  const [error, setError] = useState<string | null>(null)
  const result = useWhatIf(view, ownerId, scenario)

  const payments = fortnights.flatMap((f) => f.items ?? []).filter((i) => i.source === 'scheduled' && isNegative(i.amount) && i.item_id)
  const keyOf = (i: ProjectionItem) => `${i.item_id}|${i.due_date}`

  const addEvent = () => {
    const value = parseAmountInput(amount)
    if (value === null) return setError('Escribe el importe.')
    if (!date || date < today || date > until) return setError('Elige una fecha dentro de los próximos 12 meses.')
    setError(null)
    setEvents([...events, { key: Date.now(), date, amount: value, direction, label: label.trim() || undefined }])
    setAmount('')
    setLabel('')
  }
  const calculate = () => {
    if (events.length === 0 && skip.length === 0) return setError('Agrega algo al escenario.')
    setError(null)
    setScenario({
      events: events.map(({ date: d, amount: a, direction: dir, label: l }) => ({ date: d, amount: a, direction: dir, ...(l ? { label: l } : {}) })),
      skip: skip.map((k) => {
        const [itemId = '', dueDate = ''] = k.split('|')
        return { item_id: itemId, due_date: dueDate }
      }),
    })
  }

  return (
    <section className="space-y-3" aria-label="¿Qué pasa si…?">
      <h2 className="px-1 text-lg font-semibold">¿Qué pasa si…?</h2>
      <Card className="space-y-4">
        <CardText>Prueba un gasto, un ingreso extra o dejar de pagar algo. No se guarda nada.</CardText>
        {error && <Notice tone="error">{error}</Notice>}
        <Segmented label="Tipo" value={direction} onChange={setDirection}
          options={[{ value: 'outflow', label: 'Un gasto' }, { value: 'inflow', label: 'Un ingreso extra' }]} />
        <div className="grid gap-3 sm:grid-cols-3">
          <Field label="Concepto (opcional)" value={label} onChange={(e) => setLabel(e.target.value)} />
          <Field label="Importe" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} />
          <Field label="Fecha" type="date" value={date} min={today} max={until} onChange={(e) => setDate(e.target.value)} />
        </div>
        <Button type="button" variant="outline" size="sm" onClick={addEvent}><Plus className="h-4 w-4" aria-hidden /> Agregar al escenario</Button>
        {payments.length > 0 && (
          <div className="flex flex-wrap items-end gap-2">
            <SelectField label="Quitar un pago" value={skipChoice} onChange={(e) => setSkipChoice(e.target.value)} className="min-w-0 flex-1">
              <option value="">Elige un pago…</option>
              {payments.filter((i) => !skip.includes(keyOf(i))).map((i) => (
                <option key={keyOf(i)} value={keyOf(i)}>{formatShortDay(i.due_date)} · {i.label} · {formatMoney(String(i.amount).replace(/^-/, ''))}</option>
              ))}
            </SelectField>
            <Button type="button" variant="outline" size="sm" disabled={!skipChoice}
              onClick={() => { setSkip([...skip, skipChoice]); setSkipChoice('') }}>Quitar</Button>
          </div>
        )}
        {(events.length > 0 || skip.length > 0) && (
          <ul className="space-y-1 text-sm" aria-label="Escenario">
            {events.map((e) => (
              <li key={e.key} className="flex items-center justify-between gap-2">
                <span>{formatShortDay(e.date)} · {e.label ?? (e.direction === 'inflow' ? 'Ingreso extra' : 'Gasto')} · {e.direction === 'inflow' ? '+' : '−'}{formatMoney(e.amount)}</span>
                <Button type="button" size="sm" variant="ghost" aria-label="Quitar del escenario" onClick={() => setEvents(events.filter((x) => x.key !== e.key))}>
                  <Trash2 className="h-4 w-4" aria-hidden />
                </Button>
              </li>
            ))}
            {skip.map((k) => {
              const item = payments.find((i) => keyOf(i) === k)
              return (
                <li key={k} className="flex items-center justify-between gap-2">
                  <span>Sin pagar: {item ? `${item.label} del ${formatShortDay(item.due_date)}` : 'pago'}</span>
                  <Button type="button" size="sm" variant="ghost" aria-label="Volver a contar el pago" onClick={() => setSkip(skip.filter((x) => x !== k))}>
                    <Trash2 className="h-4 w-4" aria-hidden />
                  </Button>
                </li>
              )
            })}
          </ul>
        )}
        <div className="flex gap-2">
          <Button type="button" onClick={calculate} loading={result.isFetching}>Calcular</Button>
          {scenario && <Button type="button" variant="ghost" onClick={() => { setScenario(null); setEvents([]); setSkip([]) }}>Limpiar</Button>}
        </div>
      </Card>

      {scenario && result.error && <Notice tone="error">{result.error.message}</Notice>}
      {scenario && result.data && (
        <div className="space-y-3" data-testid="resultado-escenario">
          <Card className="space-y-2">
            <VerdictBadge verdict={result.data.verdict} />
            <CardText>
              Lo más bajo: <Money value={result.data.with.lowest} /> el {formatShortDay(result.data.with.lowest_date)} (sin el escenario,{' '}
              {formatMoney(result.data.without.lowest)}).
            </CardText>
            <CardText>Al final de los 12 meses: <Money value={result.data.with.closing} /> (diferencia <Money value={result.data.difference.closing} />).</CardText>
          </Card>
          <FortnightList fortnights={result.data.with.fortnights} compare={result.data.without.fortnights} today={result.data.today} />
        </div>
      )}
    </section>
  )
}

// ---------------------------------------------------------------------
// Simulador de compras
// ---------------------------------------------------------------------

const MSI_OPTIONS = [3, 6, 9, 12, 18, 24]

function goalChoice(goal: GoalDetail, lookups: Lookups): ViewChoice {
  if (goal.is_shared) return 'shared'
  return goal.owner_id === lookups.myOwner?.id ? 'me' : 'other'
}

export function SimulatorPage() {
  const [params] = useSearchParams()
  const goalId = params.get('meta') ?? ''
  const lookups = useLookups()
  const goal = useGoalDetail(goalId)
  if (lookups.loading || (goalId && goal.isPending)) return <Loading />
  return <SimulatorForm lookups={lookups} goal={goalId ? goal.data : undefined} />
}

function SimulatorForm({ lookups, goal }: { lookups: Lookups; goal?: GoalDetail }) {
  const today = todayMx()
  const [choice, setChoice] = useState<ViewChoice>(goal ? goalChoice(goal, lookups) : 'me')
  const { view, ownerId, owners } = resolveView(choice, lookups)
  const cards = lookups.accounts.filter((a) => a.kind === 'credit_card' && !a.archived_at && owners.some((o) => o.id === a.owner_id))
  const [amount, setAmount] = useState(goal ? String(goal.target_amount) : '')
  const [date, setDate] = useState(today)
  const [cardId, setCardId] = useState('')
  const [msi, setMsi] = useState(goal?.payment_method === 'msi' ? '6' : '')
  const [withLoan, setWithLoan] = useState(goal?.payment_method === 'loan')
  const [down, setDown] = useState('0')
  const [rate, setRate] = useState('')
  const [loanPayments, setLoanPayments] = useState('12')
  const [frequency, setFrequency] = useState<'monthly' | 'fortnightly'>('monthly')
  const [save, setSave] = useState(goal?.per_fortnight ? String(goal.per_fortnight) : '')
  const [error, setError] = useState<string | null>(null)
  const [input, setInput] = useState<SimulationInput | null>(null)
  const simulation = useSimulation(input)
  const card = cards.find((c) => c.id === cardId) ?? cards[0]

  const onSubmit = (event: React.FormEvent) => {
    event.preventDefault()
    const value = parseAmountInput(amount)
    if (value === null) return setError('Escribe cuánto cuesta.')
    if (!date || date < today) return setError('Elige una fecha de hoy en adelante.')
    const options: SimulationInput['options'] = {}
    if (card) options.card_account_id = card.id
    if (card && msi) options.msi_months = Number(msi)
    if (withLoan) {
      const downValue = parseAmountInput(down || '0', { allowZero: true })
      const rateValue = parseAmountInput(rate, { allowZero: true })
      const n = Number(loanPayments)
      if (downValue === null || rateValue === null || !Number.isInteger(n) || n < 1 || n > 120) {
        return setError('Completa el crédito: enganche, tasa anual y número de pagos (1 a 120).')
      }
      options.loan = { down_payment: downValue, annual_rate: rateValue, payments: n, frequency }
    }
    if (save.trim()) {
      const saveValue = parseAmountInput(save)
      if (saveValue === null) return setError('Escribe cuánto podrías apartar por quincena, o déjalo vacío.')
      options.save_per_fortnight = saveValue
    }
    if (goal) options.goal_id = goal.id
    setError(null)
    setInput({ view, ownerId, amount: value, date, options })
  }

  return (
    <div className="space-y-6">
      <PageHeader
        title="Simular una compra"
        description="Compara pagarla de contado, con tarjeta, a meses, con un crédito o esperando a juntarla. No se guarda nada a menos que lo pidas."
        action={<Link to="/simulador/escenarios"><Button size="sm" variant="outline">Guardados</Button></Link>}
      />
      {goal && (
        <Notice>
          Simulando <Link to={`/metas/${goal.id}`} className="font-medium underline">{goal.name}</Link>
          {Number(goal.saved) > 0 && ` · llevas ${formatMoney(goal.saved)} ahorrado`}.
        </Notice>
      )}
      <Card>
        <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Simular una compra">
          {error && <Notice tone="error">{error}</Notice>}
          <Segmented label="¿Con el dinero de quién?" value={choice} onChange={(v) => { setChoice(v); setCardId('') }}
            options={viewOptions(lookups, false)} />
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="¿Cuánto cuesta?" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} />
            <Field label="¿Cuándo la comprarías?" type="date" min={today} value={date} onChange={(e) => setDate(e.target.value)} />
          </div>
          {cards.length > 0 ? (
            <div className="grid gap-3 sm:grid-cols-2">
              <SelectField label="Tarjeta" value={card?.id ?? ''} onChange={(e) => setCardId(e.target.value)}>
                {cards.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
              </SelectField>
              <SelectField label="Meses sin intereses" value={msi} onChange={(e) => setMsi(e.target.value)}>
                <option value="">No comparar</option>
                {MSI_OPTIONS.map((m) => <option key={m} value={m}>{m} meses</option>)}
              </SelectField>
            </div>
          ) : (
            <CardText>No hay tarjetas de crédito para comparar con tarjeta o a meses.</CardText>
          )}
          <label className="flex items-center gap-2 text-sm font-medium">
            <input type="checkbox" checked={withLoan} onChange={(e) => setWithLoan(e.target.checked)} className="h-4 w-4" />
            Comparar con un crédito
          </label>
          {withLoan && (
            <div className="grid gap-3 sm:grid-cols-2">
              <Field label="Enganche" inputMode="decimal" value={down} onChange={(e) => setDown(e.target.value)} />
              <Field label="Tasa de interés anual (%)" inputMode="decimal" placeholder="36" value={rate} onChange={(e) => setRate(e.target.value)}
                hint="La que te dé el banco o la tienda. No es el CAT oficial." />
              <Field label="Número de pagos" inputMode="numeric" value={loanPayments} onChange={(e) => setLoanPayments(e.target.value)} />
              <SelectField label="Cada cuándo" value={frequency} onChange={(e) => setFrequency(e.target.value as 'monthly' | 'fortnightly')}>
                <option value="monthly">Cada mes</option>
                <option value="fortnightly">Cada 15 días</option>
              </SelectField>
            </div>
          )}
          <Field label="Para esperar y ahorrar: ¿cuánto apartarías por quincena? (opcional)" inputMode="decimal" placeholder="0.00"
            value={save} onChange={(e) => setSave(e.target.value)} />
          <Button type="submit" loading={simulation.isFetching}><Calculator className="h-4 w-4" aria-hidden /> Simular</Button>
        </form>
      </Card>

      {input && simulation.error && <Notice tone="error">{simulation.error.message}</Notice>}
      {input && simulation.data && (
        <section className="space-y-3" aria-label="Resultado de la simulación">
          <Card className="space-y-1">
            <CardText>
              Sin la compra, lo más bajo sería <Money value={simulation.data.base.lowest} /> el {formatShortDay(simulation.data.base.lowest_date)}.
              Colchón: {formatMoney(simulation.data.cushion)}.
            </CardText>
          </Card>
          {simulation.data.alternatives.map((a) => <AlternativeCard key={a.key} alt={a} />)}
          <SaveScenarioForm input={input} defaultName={goal ? goal.name : `Compra de ${formatMoney(input.amount)}`} key={JSON.stringify(input)} />
          <p className="px-1 text-xs text-slate-500">
            Es una estimación con lo que tienes programado. El veredicto no usa tus ahorros ni lo apartado; solo los menciona.
          </p>
        </section>
      )}
    </div>
  )
}

// Guardar la simulación (5C): la base la vuelve a calcular y guarda la foto.
function SaveScenarioForm({ input, defaultName }: { input: SimulationInput; defaultName: string }) {
  const save = useOperation<Record<string, unknown>, { id: string }>('save_purchase_scenario')
  const queryClient = useQueryClient()
  const { householdId } = useMembership()
  const [name, setName] = useState(defaultName)
  const [savedId, setSavedId] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    if (!name.trim()) return setError('Ponle un nombre al escenario.')
    setError(null)
    try {
      const response = await save.mutateAsync({
        p_household_id: householdId, p_name: name.trim(), p_view: input.view, p_owner_id: input.ownerId,
        p_amount: input.amount, p_date: input.date, p_options: input.options,
      })
      await queryClient.invalidateQueries({ queryKey: householdKeys.all(householdId) })
      setSavedId(response.result.id)
      toast.success('Escenario guardado')
    } catch {
      /* se muestra abajo */
    }
  }
  if (savedId) {
    return (
      <Notice tone="success">
        Escenario guardado. <Link to={`/simulador/escenarios/${savedId}`} className="font-medium underline">Verlo</Link>
      </Notice>
    )
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Guardar escenario">
        <CardText>Guárdalo para ver más adelante cómo cambió, o para compararlo con otra opción de la misma compra.</CardText>
        {(error || save.error) && <Notice tone="error">{error ?? save.error?.message}</Notice>}
        <Field label="Nombre del escenario" value={name} maxLength={80} onChange={(e) => setName(e.target.value)} />
        <Button type="submit" variant="outline" loading={save.isPending}>Guardar escenario</Button>
      </form>
    </Card>
  )
}

const MISSING_TEXT: Record<string, string> = {
  card_account_id: 'Necesita una tarjeta de crédito.',
  msi_months: 'Elige a cuántos meses para compararla.',
  loan: 'Marca "Comparar con un crédito" para verla.',
  save_per_fortnight: 'Escribe cuánto apartarías por quincena para verla.',
}

function AlternativeCard({ alt }: { alt: SimAlternative }) {
  if (!alt.available) {
    return (
      <Card className="space-y-1 opacity-70" data-testid={`alt-${alt.key}`}>
        <CardTitle>{ALTERNATIVE_LABEL[alt.key]}</CardTitle>
        <CardText>{MISSING_TEXT[alt.missing ?? ''] ?? 'No disponible.'}</CardText>
      </Card>
    )
  }
  const regular = alt.payments.find((p) => p.kind !== 'down_payment')
  return (
    <Card className="space-y-3" data-testid={`alt-${alt.key}`}>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <CardTitle>{ALTERNATIVE_LABEL[alt.key]}</CardTitle>
        <VerdictBadge verdict={alt.verdict} />
      </div>
      <dl className="grid grid-cols-2 gap-x-4 gap-y-1 text-sm">
        <dt className="text-slate-500">Pagas al comprar</dt><dd className="text-right tabular-nums">{formatMoney(alt.upfront)}</dd>
        {alt.key === 'wait' ? (
          <><dt className="text-slate-500">Compras el</dt><dd className="text-right">{formatShortDay(alt.purchase_date)}</dd></>
        ) : (
          alt.payments_count > 0 && alt.key !== 'cash' && regular && (
            <>
              <dt className="text-slate-500">Pagos</dt>
              <dd className="text-right tabular-nums">
                {alt.payments.filter((p) => p.kind !== 'down_payment').length} de {formatMoney(regular.amount)}
                {alt.first_payment_date && ` desde el ${formatShortDay(regular.date)}`}
              </dd>
            </>
          )
        )}
        <dt className="text-slate-500">Lo más que sale en una quincena</dt><dd className="text-right tabular-nums">{formatMoney(alt.max_per_fortnight)}</dd>
        <dt className="text-slate-500">Lo más bajo</dt>
        <dd className="text-right"><Money value={alt.lowest} /> el {formatShortDay(alt.lowest_date)}</dd>
        <dt className="text-slate-500">Quincenas debajo del colchón</dt><dd className="text-right tabular-nums">{alt.below_cushion}</dd>
        <dt className="text-slate-500">Intereses</dt><dd className="text-right tabular-nums">{formatMoney(alt.interest)}</dd>
        <dt className="text-slate-500">Costo total</dt><dd className="text-right font-semibold tabular-nums">{formatMoney(alt.total_cost)}</dd>
        {Number(alt.new_debt) > 0 && (
          <><dt className="text-slate-500">Deuda nueva</dt><dd className="text-right tabular-nums">{formatMoney(alt.new_debt)}</dd></>
        )}
      </dl>
      <ul className="list-disc space-y-1 pl-5 text-sm text-slate-700">
        {alt.reasons.map((r, i) => <li key={i}>{reasonText(r)}</li>)}
      </ul>
      {alt.payments.length > 1 && (
        <details>
          <summary className="cursor-pointer text-sm text-slate-600">Ver los {alt.payments.length} pagos</summary>
          <ul className="mt-2 space-y-1 text-sm">
            {alt.payments.map((p, i) => (
              <li key={i} className="flex justify-between gap-2">
                <span>{formatShortDay(p.date)} · {p.label}</span>
                <span className="tabular-nums">{formatMoney(p.amount)}</span>
              </li>
            ))}
          </ul>
        </details>
      )}
    </Card>
  )
}
