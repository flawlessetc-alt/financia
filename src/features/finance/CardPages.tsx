import { Check, CreditCard, Plus, Trash2 } from 'lucide-react'
import { useState } from 'react'
import { Link, useNavigate } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { SelectField } from '@/components/ui/select'
import { formatDay, formatShortDay, todayMx } from '@/lib/dates'
import { formatMoney, parseAmountInput } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { cn } from '@/lib/utils'
import {
  type CardCycle,
  type CardOverview,
  type CardPlan,
  type CardStatement,
  CYCLE_STATUS_LABEL,
  PLAN_CLOSE_LABEL,
  type DueRule,
  dueRuleText,
  useCardOverview,
  useCardStatements,
} from './cards'
import { type Account, type Owner, useAccounts, usableAccounts } from './data'

const DAYS = Array.from({ length: 31 }, (_, i) => i + 1)

function parseDay(value: string, max: number): number | null {
  if (!/^\d{1,2}$/.test(value.trim())) return null
  const n = Number(value)
  return n >= 1 && n <= max ? n : null
}

function optionalAmount(value: string): { ok: boolean; value: string | null } {
  if (value.trim() === '') return { ok: true, value: null }
  const parsed = parseAmountInput(value, { allowZero: true })
  return { ok: parsed !== null, value: parsed }
}

// ---------------------------------------------------------------------
// Alta de tarjeta (G.1)
// ---------------------------------------------------------------------

interface ExistingPlanInput {
  key: string
  description: string
  installment: string
  remaining: string
}

export function NewCardForm({ ownerOptions, defaultOwnerId }: { ownerOptions: Owner[]; defaultOwnerId: string }) {
  const { householdId } = useMembership()
  const navigate = useNavigate()
  const create = useOperation<Record<string, unknown>, { account_id: string }>('create_credit_card')
  const [ownerId, setOwnerId] = useState(defaultOwnerId)
  const [name, setName] = useState('')
  const [institution, setInstitution] = useState('')
  const [last4, setLast4] = useState('')
  const [cutoffDay, setCutoffDay] = useState('')
  const [dueRule, setDueRule] = useState<DueRule>('days_after_cutoff')
  const [dueValue, setDueValue] = useState('20')
  const [limit, setLimit] = useState('')
  const [statement, setStatement] = useState('')
  const [statementDue, setStatementDue] = useState('')
  const [current, setCurrent] = useState('')
  const [plans, setPlans] = useState<ExistingPlanInput[]>([])
  const [errors, setErrors] = useState<Record<string, string>>({})

  const effectiveOwner = ownerId || defaultOwnerId
  const setPlan = (key: string, patch: Partial<ExistingPlanInput>) =>
    setPlans((list) => list.map((p) => (p.key === key ? { ...p, ...patch } : p)))

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const day = parseDay(cutoffDay, 31)
    const due = parseDay(dueValue, dueRule === 'days_after_cutoff' ? 60 : 31)
    const limitValue = optionalAmount(limit)
    const statementValue = optionalAmount(statement)
    const currentValue = optionalAmount(current)
    if (!name.trim()) next.name = 'Escribe un nombre.'
    if (last4.trim() && !/^\d{4}$/.test(last4.trim())) next.last4 = 'Deben ser 4 números.'
    if (day === null) next.cutoffDay = 'Elige el día de corte.'
    if (due === null) next.dueValue = dueRule === 'days_after_cutoff' ? 'Entre 1 y 60 días.' : 'Un día entre 1 y 31.'
    if (!limitValue.ok || limitValue.value === '0.00') next.limit = 'Escribe una cantidad válida o déjalo vacío.'
    if (!statementValue.ok) next.statement = 'Escribe una cantidad válida o déjalo vacío.'
    if (!currentValue.ok) next.current = 'Escribe una cantidad válida o déjalo vacío.'
    const existing = plans.map((p) => ({
      description: p.description.trim(),
      installment_amount: parseAmountInput(p.installment),
      remaining_installments: parseDay(p.remaining, 60),
    }))
    if (existing.some((p) => !p.description || !p.installment_amount || p.remaining_installments === null)) {
      next.plans = 'Completa cada MSI: descripción, mensualidad y cuántas faltan (1 a 60).'
    }
    setErrors(next)
    if (Object.keys(next).length > 0) return

    try {
      const response = await create.mutateAsync({
        p_household_id: householdId,
        p_owner_id: effectiveOwner,
        p_name: name.trim(),
        p_cutoff_day: day,
        p_due_rule: dueRule,
        p_due_value: due,
        p_credit_limit: limitValue.value,
        p_institution: institution.trim() || null,
        p_last4: last4.trim() || null,
        p_statement_amount: statementValue.value ?? '0',
        p_statement_due_date: statementValue.value && statementValue.value !== '0.00' && statementDue ? statementDue : null,
        p_current_purchases: currentValue.value ?? '0',
        p_existing_plans: existing.map((p) => ({
          description: p.description,
          installment_amount: p.installment_amount,
          remaining_installments: String(p.remaining_installments),
        })),
      })
      toast.success('Tarjeta creada')
      navigate(`/cuentas/${response.result.account_id}`, { replace: true })
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  const hasStatement = Boolean(parseAmountInput(statement))

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate>
      {create.error && (
        <Notice tone="error">
          {create.error.code === 'card_cutoff_mismatch'
            ? 'La fecha del último corte no coincide con el día de corte. Revisa el día de corte.'
            : create.error.message}
        </Notice>
      )}
      <SelectField label="¿De quién es?" value={effectiveOwner} onChange={(e) => setOwnerId(e.target.value)}>
        {ownerOptions.map((o) => (
          <option key={o.id} value={o.id}>{o.kind === 'shared' ? 'Ahorro común (de las dos personas)' : 'Mía'}</option>
        ))}
      </SelectField>
      <Field label="Nombre" placeholder="Ej. Tarjeta Oro, Visa BBVA" maxLength={60} value={name} onChange={(e) => setName(e.target.value)} error={errors.name} />
      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="Banco (opcional)" maxLength={60} value={institution} onChange={(e) => setInstitution(e.target.value)} />
        <Field label="Últimos 4 dígitos (opcional)" inputMode="numeric" maxLength={4} value={last4} onChange={(e) => setLast4(e.target.value)} error={errors.last4} />
      </div>

      <fieldset className="space-y-4 rounded-xl border border-slate-200 p-3">
        <legend className="px-1 text-sm font-semibold">Fechas de la tarjeta</legend>
        <SelectField label="Día de corte" value={cutoffDay} onChange={(e) => setCutoffDay(e.target.value)} error={errors.cutoffDay}
          hint="Si el mes no tiene ese día (por ejemplo 31), el corte es el último día del mes.">
          <option value="">Elige…</option>
          {DAYS.map((d) => <option key={d} value={d}>{d}</option>)}
        </SelectField>
        <div className="grid gap-4 sm:grid-cols-2">
          <SelectField label="Fecha límite de pago" value={dueRule} onChange={(e) => setDueRule(e.target.value as DueRule)}>
            <option value="days_after_cutoff">Días después del corte</option>
            <option value="fixed_day">Un día fijo del mes</option>
          </SelectField>
          <Field label={dueRule === 'days_after_cutoff' ? 'Días después del corte' : 'Día del mes'} inputMode="numeric" maxLength={2}
            value={dueValue} onChange={(e) => setDueValue(e.target.value)} error={errors.dueValue} />
        </div>
        <Field label="Límite de crédito (opcional)" inputMode="decimal" placeholder="0.00" value={limit} onChange={(e) => setLimit(e.target.value)}
          error={errors.limit} hint="Solo informativo: el crédito sin usar nunca cuenta como dinero disponible." />
      </fieldset>

      <fieldset className="space-y-4 rounded-xl border border-slate-200 p-3">
        <legend className="px-1 text-sm font-semibold">¿Cómo está hoy?</legend>
        <Field label="Lo que falta pagar de tu último estado de cuenta" inputMode="decimal" placeholder="0.00" value={statement}
          onChange={(e) => setStatement(e.target.value)} error={errors.statement}
          hint="El pago para no generar intereses del último corte, menos lo que ya pagaste. Vacío si ya está pagado." />
        {hasStatement && (
          <Field label="Fecha límite de ese pago (opcional)" type="date" value={statementDue} onChange={(e) => setStatementDue(e.target.value)}
            hint="Si la dejas vacía se calcula con la regla de la tarjeta." />
        )}
        <Field label="Compras desde el último corte (sin MSI)" inputMode="decimal" placeholder="0.00" value={current}
          onChange={(e) => setCurrent(e.target.value)} error={errors.current} />

        <div className="space-y-2">
          <p className="text-sm font-medium text-slate-700">Compras a meses sin intereses que ya tenías</p>
          <p className="text-sm text-slate-500">Así la app cuenta solo la mensualidad de cada mes, no todo el saldo.</p>
          {plans.map((p, index) => (
            <div key={p.key} className="space-y-2 rounded-xl bg-slate-50 p-3">
              <Field label={`MSI ${index + 1}: descripción`} maxLength={120} placeholder="Ej. Refrigerador" value={p.description}
                onChange={(e) => setPlan(p.key, { description: e.target.value })} />
              <div className="grid grid-cols-2 gap-2">
                <Field label="Mensualidad" inputMode="decimal" placeholder="0.00" value={p.installment}
                  onChange={(e) => setPlan(p.key, { installment: e.target.value })} />
                <Field label="Mensualidades que faltan" inputMode="numeric" maxLength={2} value={p.remaining}
                  onChange={(e) => setPlan(p.key, { remaining: e.target.value })} />
              </div>
              <Button type="button" size="sm" variant="ghost" onClick={() => setPlans((list) => list.filter((x) => x.key !== p.key))}>
                <Trash2 className="h-4 w-4" aria-hidden /> Quitar
              </Button>
            </div>
          ))}
          {errors.plans && <p className="text-sm text-red-600">{errors.plans}</p>}
          <Button type="button" size="sm" variant="outline"
            onClick={() => setPlans((list) => [...list, { key: crypto.randomUUID(), description: '', installment: '', remaining: '' }])}>
            <Plus className="h-4 w-4" aria-hidden /> Agregar MSI vigente
          </Button>
        </div>
      </fieldset>

      <Button type="submit" className="w-full" loading={create.isPending}>Crear tarjeta</Button>
    </form>
  )
}

// ---------------------------------------------------------------------
// Detalle de tarjeta: ciclos, estado de cuenta y MSI (G.2)
// ---------------------------------------------------------------------

export function CardSection({ account, canManage }: { account: Account; canManage: boolean }) {
  const overview = useCardOverview(account.id, account.kind === 'credit_card')
  const statements = useCardStatements(account.id, account.kind === 'credit_card' && canManage)
  const [statementFor, setStatementFor] = useState<CardCycle | null>(null)
  const [editingRules, setEditingRules] = useState(false)

  if (account.kind !== 'credit_card') return null
  if (overview.isPending) return <CardText>Cargando la tarjeta…</CardText>
  if (overview.error) return <Notice tone="error">{overview.error.message}</Notice>
  const data = overview.data
  const pendingStatements = data.cycles.filter((c) => c.needs_statement)

  return (
    <section className="space-y-4">
      <div className="grid grid-cols-2 gap-2 text-sm">
        <div className="rounded-xl bg-white p-3 shadow-sm ring-1 ring-slate-200">
          <p className="text-xs text-slate-500">Debes en total</p>
          <p className="font-semibold tabular-nums">{formatMoney(data.debt)}</p>
        </div>
        {data.unused_credit !== null && (
          <div className="rounded-xl bg-white p-3 shadow-sm ring-1 ring-slate-200">
            <p className="text-xs text-slate-500">Crédito sin usar</p>
            <p className="font-semibold tabular-nums">{formatMoney(data.unused_credit)}</p>
            <p className="text-xs text-slate-500">No cuenta como disponible</p>
          </div>
        )}
      </div>
      <p className="text-sm text-slate-600">
        Corte el día {data.cutoff_day} · pago {dueRuleText(data.due_rule, data.due_value)}
        {canManage && !editingRules && (
          <button type="button" className="ml-2 font-medium text-brand-700" onClick={() => setEditingRules(true)}>Cambiar</button>
        )}
      </p>
      {editingRules && <CardRulesForm data={data} onDone={() => setEditingRules(false)} />}

      {canManage && (
        <Link to={`/registrar?tipo=transfer&hacia=${account.id}`}>
          <Button size="sm"><CreditCard className="h-4 w-4" aria-hidden /> Pagar tarjeta</Button>
        </Link>
      )}

      {pendingStatements.map((c) => (
        <Notice key={c.cutoff_date}>
          Ya pasó el corte del {formatDay(c.cutoff_date)}. Captura su estado de cuenta para usar la cifra del banco en vez de la estimación.
          {canManage && (
            <span className="block pt-1">
              <button type="button" className="font-medium underline" onClick={() => setStatementFor(c)}>Capturar estado de cuenta</button>
            </span>
          )}
        </Notice>
      ))}

      {statementFor && (
        <StatementForm
          accountId={account.id}
          cycle={statementFor}
          statement={statements.data?.find((s) => s.id === statementFor.statement_id)}
          onDone={() => setStatementFor(null)}
        />
      )}

      <div className="space-y-2">
        <h2 className="text-lg font-semibold">Pagos por corte</h2>
        <CardText>Un solo pago por corte. Sin estado de cuenta es una estimación (~): compras del ciclo, más mensualidades MSI, menos pagos.</CardText>
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {data.cycles.map((c) => (
            <CycleRow key={c.cutoff_date} cycle={c} canManage={canManage} onStatement={() => setStatementFor(c)} />
          ))}
        </div>
      </div>

      <PlansSection data={data} account={account} canManage={canManage} />
    </section>
  )
}

function CycleAmount({ c }: { c: CardCycle }) {
  if (c.status === 'superseded') return <span className="text-sm text-slate-500">Incluido después</span>
  if (c.status === 'paid') {
    return (
      <span className="inline-flex items-center gap-1 tabular-nums text-slate-600">
        <Check className="h-4 w-4 text-emerald-600" aria-hidden />
        {formatMoney(c.amount_due)}
      </span>
    )
  }
  return (
    <span className="text-right">
      <span className={cn('block tabular-nums font-semibold', c.status === 'overdue' && 'text-red-700')}>
        {c.is_estimate ? '~' : ''}{formatMoney(c.pending)}
      </span>
      {Number(c.payments_applied) > 0 && <span className="block text-xs text-slate-500">de {formatMoney(c.amount_due)}</span>}
    </span>
  )
}

function CycleRow({ cycle: c, canManage, onStatement }: { cycle: CardCycle; canManage: boolean; onStatement: () => void }) {
  const closed = c.status !== 'open' && c.status !== 'future'
  return (
    <div className="px-4 py-3" data-testid={`corte-${c.cutoff_date}`}>
      <div className="flex items-center gap-3">
        <div className="min-w-0 flex-1">
          <p className="font-medium">Corte del {formatShortDay(c.cutoff_date)}</p>
          <p className="text-sm text-slate-500">
            Paga antes del {formatShortDay(c.due_date)} · <span className={cn(c.status === 'overdue' && 'font-medium text-red-700')}>{CYCLE_STATUS_LABEL[c.status]}</span>
          </p>
          {Number(c.installments) > 0 && !c.has_statement && (
            <p className="text-xs text-slate-500">Incluye {formatMoney(c.installments)} de mensualidades MSI</p>
          )}
        </div>
        <CycleAmount c={c} />
      </div>
      {canManage && closed && c.status !== 'superseded' && (
        <div className="mt-2">
          <Button size="sm" variant="outline" onClick={onStatement}>
            {c.has_statement ? 'Corregir estado de cuenta' : 'Capturar estado de cuenta'}
          </Button>
        </div>
      )}
    </div>
  )
}

function StatementForm({ accountId, cycle, statement, onDone }: {
  accountId: string
  cycle: CardCycle
  statement: CardStatement | undefined
  onDone: () => void
}) {
  const register = useOperation<Record<string, unknown>, unknown>('register_card_statement')
  const remove = useOperation<Record<string, unknown>, unknown>('remove_card_statement')
  const [cutoff, setCutoff] = useState(statement?.cutoff_date ?? cycle.cutoff_date)
  const [due, setDue] = useState(statement?.due_date ?? cycle.due_date)
  const [payment, setPayment] = useState(statement ? String(statement.no_interest_payment) : '')
  const [minimum, setMinimum] = useState(statement?.minimum_payment != null ? String(statement.minimum_payment) : '')
  const [balance, setBalance] = useState(statement?.statement_balance != null ? String(statement.statement_balance) : '')
  const [interest, setInterest] = useState('')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const paymentValue = parseAmountInput(payment, { allowZero: true })
    const minimumValue = optionalAmount(minimum)
    const balanceValue = optionalAmount(balance)
    const interestValue = optionalAmount(interest)
    if (!cutoff) next.cutoff = 'Elige la fecha de corte.'
    if (!paymentValue) next.payment = 'Escribe el pago para no generar intereses (puede ser 0).'
    if (!minimumValue.ok) next.minimum = 'Escribe una cantidad válida o déjalo vacío.'
    if (!balanceValue.ok) next.balance = 'Escribe una cantidad válida o déjalo vacío.'
    if (!interestValue.ok) next.interest = 'Escribe una cantidad válida o déjalo vacío.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await register.mutateAsync({
        p_account_id: accountId,
        p_cutoff_date: cutoff,
        p_expected_version: statement?.version ?? 0,
        p_no_interest_payment: paymentValue,
        p_due_date: due || null,
        p_minimum_payment: minimumValue.value,
        p_statement_balance: balanceValue.value,
        p_interest_amount: interestValue.value,
      })
      toast.success('Estado de cuenta guardado')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  const onRemove = async () => {
    if (!statement) return
    try {
      await remove.mutateAsync({ p_statement_id: statement.id, p_expected_version: statement.version })
      toast.success('Estado de cuenta quitado: el corte vuelve a estimarse')
      onDone()
    } catch (error) {
      toast.error((error as Error).message)
    }
  }

  const error = register.error
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate>
        <CardTitle>{statement ? 'Corregir estado de cuenta' : 'Capturar estado de cuenta'}</CardTitle>
        {error && (
          <Notice tone="error">
            {error.code === 'card_cutoff_mismatch'
              ? 'Esa fecha no corresponde a ningún corte de la tarjeta (se permite hasta 10 días de diferencia).'
              : error.code === 'conflict'
                ? 'La otra persona acaba de cambiar este estado de cuenta. Ciérralo y vuelve a abrirlo.'
                : error.message}
          </Notice>
        )}
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Fecha de corte" type="date" value={cutoff} onChange={(e) => setCutoff(e.target.value)} error={errors.cutoff} />
          <Field label="Fecha límite de pago" type="date" value={due} onChange={(e) => setDue(e.target.value)} />
        </div>
        <Field label="Pago para no generar intereses" inputMode="decimal" placeholder="0.00" value={payment}
          onChange={(e) => setPayment(e.target.value)} error={errors.payment}
          hint="Esta cifra reemplaza la estimación del corte. Ya incluye las mensualidades MSI." />
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Pago mínimo (opcional)" inputMode="decimal" placeholder="0.00" value={minimum} onChange={(e) => setMinimum(e.target.value)} error={errors.minimum} />
          <Field label="Saldo al corte (opcional)" inputMode="decimal" placeholder="0.00" value={balance} onChange={(e) => setBalance(e.target.value)} error={errors.balance} />
        </div>
        <Field label="Intereses y comisiones (opcional)" inputMode="decimal" placeholder="0.00" value={interest}
          onChange={(e) => setInterest(e.target.value)} error={errors.interest}
          hint="Si el estado de cuenta trae intereses o comisiones, se registran como gasto de la tarjeta en la fecha de corte." />
        <div className="flex flex-wrap gap-2">
          <Button type="submit" size="sm" loading={register.isPending}>Guardar</Button>
          <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
          {statement && (
            <Button type="button" size="sm" variant="ghost" loading={remove.isPending} onClick={onRemove}>Quitar estado de cuenta</Button>
          )}
        </div>
      </form>
    </Card>
  )
}

function CardRulesForm({ data, onDone }: { data: CardOverview; onDone: () => void }) {
  const update = useOperation<Record<string, unknown>, unknown>('update_credit_card')
  const [cutoffDay, setCutoffDay] = useState(String(data.cutoff_day))
  const [dueRule, setDueRule] = useState<DueRule>(data.due_rule)
  const [dueValue, setDueValue] = useState(String(data.due_value))
  const [limit, setLimit] = useState(data.credit_limit != null ? String(data.credit_limit) : '')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const day = parseDay(cutoffDay, 31)
    const due = parseDay(dueValue, dueRule === 'days_after_cutoff' ? 60 : 31)
    const limitValue = optionalAmount(limit)
    if (day === null) next.cutoffDay = 'Elige el día de corte.'
    if (due === null) next.dueValue = dueRule === 'days_after_cutoff' ? 'Entre 1 y 60 días.' : 'Un día entre 1 y 31.'
    if (!limitValue.ok || limitValue.value === '0.00') next.limit = 'Escribe una cantidad válida o déjalo vacío.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await update.mutateAsync({
        p_account_id: data.account_id,
        p_expected_version: data.version,
        p_cutoff_day: day,
        p_due_rule: dueRule,
        p_due_value: due,
        p_credit_limit: limitValue.value,
      })
      toast.success('Datos de la tarjeta actualizados')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate>
        <CardTitle>Fechas y límite</CardTitle>
        {update.error && (
          <Notice tone="error">
            {update.error.code === 'card_cutoff_mismatch'
              ? 'Con ese día de corte, algún estado de cuenta ya capturado no correspondería a ningún corte.'
              : update.error.message}
          </Notice>
        )}
        <SelectField label="Día de corte" value={cutoffDay} onChange={(e) => setCutoffDay(e.target.value)} error={errors.cutoffDay}>
          {DAYS.map((d) => <option key={d} value={d}>{d}</option>)}
        </SelectField>
        <div className="grid gap-3 sm:grid-cols-2">
          <SelectField label="Fecha límite de pago" value={dueRule} onChange={(e) => setDueRule(e.target.value as DueRule)}>
            <option value="days_after_cutoff">Días después del corte</option>
            <option value="fixed_day">Un día fijo del mes</option>
          </SelectField>
          <Field label={dueRule === 'days_after_cutoff' ? 'Días después del corte' : 'Día del mes'} inputMode="numeric" maxLength={2}
            value={dueValue} onChange={(e) => setDueValue(e.target.value)} error={errors.dueValue} />
        </div>
        <Field label="Límite de crédito (opcional)" inputMode="decimal" placeholder="0.00" value={limit} onChange={(e) => setLimit(e.target.value)} error={errors.limit} />
        <div className="flex gap-2">
          <Button type="submit" size="sm" loading={update.isPending}>Guardar</Button>
          <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

// ---------------------------------------------------------------------
// Meses sin intereses (D6, D21)
// ---------------------------------------------------------------------

function PlansSection({ data, account, canManage }: { data: CardOverview; account: Account; canManage: boolean }) {
  const accountId = account.id
  const [adding, setAdding] = useState(false)
  const active = data.plans.filter((p) => p.status === 'active' && p.remaining_count > 0)
  const finished = data.plans.filter((p) => p.status !== 'active' || p.remaining_count === 0)

  return (
    <div className="space-y-2">
      <div className="flex items-baseline justify-between">
        <h2 className="text-lg font-semibold">Meses sin intereses</h2>
        {canManage && !adding && <Button size="sm" variant="outline" onClick={() => setAdding(true)}>Agregar uno que ya tenías</Button>}
      </div>
      <CardText>Las compras nuevas a meses se capturan como gasto con la opción "A meses sin intereses". Para una devolución, abre la compra y elige "Registrar devolución".</CardText>
      {adding && <ExistingPlanForm accountId={accountId} onDone={() => setAdding(false)} />}
      {active.length === 0 ? (
        <Card><CardText>No hay compras a meses vigentes.</CardText></Card>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {active.map((p) => <ActivePlan key={p.id} plan={p} account={account} canManage={canManage} />)}
        </div>
      )}
      {finished.length > 0 && (
        <details>
          <summary className="cursor-pointer px-1 text-sm text-slate-600">Terminados o cancelados ({finished.length})</summary>
          <div className="mt-2 divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {finished.map((p) => <PlanRow key={p.id} plan={p} />)}
          </div>
        </details>
      )}
    </div>
  )
}

function PlanRow({ plan: p }: { plan: CardPlan }) {
  const content = (
    <div className="flex items-center gap-3 px-4 py-3" data-testid={`msi-${p.id}`}>
      <div className="min-w-0 flex-1">
        <p className="truncate font-medium">{p.description}</p>
        <p className="text-sm text-slate-500">
          {p.status === 'cancelled'
            ? 'Cancelado'
            : p.status === 'closed'
              ? `${p.close_reason ? PLAN_CLOSE_LABEL[p.close_reason] : 'Cerrado'}${p.closed_on ? ` el ${formatShortDay(p.closed_on)}` : ''} · se quedaron ${p.billed_count} mensualidades cortadas`
              : `${p.billed_count} de ${p.installments_count} · ${formatMoney(p.installment_amount)} al mes`}
          {p.is_existing && ' · ya existía'}
          {p.status === 'active' && p.next_cutoff && ` · siguiente corte ${formatShortDay(p.next_cutoff)}`}
        </p>
      </div>
      {p.status === 'active' && p.remaining_count > 0 && (
        <span className="text-right">
          <span className="block tabular-nums font-semibold">{formatMoney(p.remaining_amount)}</span>
          <span className="block text-xs text-slate-500">por pagar</span>
        </span>
      )}
    </div>
  )
  return p.transaction_id ? <Link to={`/movimientos/${p.transaction_id}`} className="block hover:bg-slate-50">{content}</Link> : content
}

// Plan vigente con sus acciones (3C, D37): adelantar o liquidar, reestructurar.
function ActivePlan({ plan, account, canManage }: { plan: CardPlan; account: Account; canManage: boolean }) {
  const [action, setAction] = useState<'advance' | 'restructure' | null>(null)
  return (
    <div>
      <PlanRow plan={plan} />
      {canManage && action === null && (
        <div className="flex flex-wrap gap-2 px-4 pb-3">
          <Button size="sm" variant="outline" onClick={() => setAction('advance')}>Adelantar o liquidar</Button>
          <Button size="sm" variant="ghost" onClick={() => setAction('restructure')}>Reestructurar</Button>
        </div>
      )}
      {action === 'advance' && <AdvancePlanForm plan={plan} account={account} onDone={() => setAction(null)} />}
      {action === 'restructure' && <RestructurePlanForm plan={plan} onDone={() => setAction(null)} />}
    </div>
  )
}

function parseCount(value: string): number | null | 'bad' {
  if (value.trim() === '') return null
  const n = Number(value)
  return Number.isInteger(n) && n >= 1 && n <= 60 ? n : 'bad'
}

function AdvancePlanForm({ plan, account, onDone }: { plan: CardPlan; account: Account; onDone: () => void }) {
  const advance = useOperation<Record<string, unknown>, unknown>('advance_installment_plan')
  const accounts = useAccounts()
  const sources = usableAccounts(accounts.data).filter(
    (a) => a.owner_id === account.owner_id && ['cash', 'checking', 'savings'].includes(a.kind),
  )
  const [from, setFrom] = useState('')
  const [date, setDate] = useState(todayMx())
  const [amount, setAmount] = useState(String(plan.remaining_amount))
  const [remaining, setRemaining] = useState('')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const submit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    const count = parseCount(remaining)
    if (!from) next.from = 'Elige de qué cuenta salió.'
    if (!value) next.amount = 'Escribe cuánto adelantaste.'
    if (!date) next.date = 'Elige la fecha.'
    if (count === 'bad') next.remaining = 'Entre 1 y 60.'
    setErrors(next)
    if (Object.keys(next).length > 0 || count === 'bad') return
    try {
      await advance.mutateAsync({
        p_plan_id: plan.id,
        p_expected_version: plan.version,
        p_from_account_id: from,
        p_operation_date: date,
        p_amount: value,
        p_remaining_installments: count,
      })
      toast.success('Adelanto registrado')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  return (
    <form onSubmit={submit} className="space-y-3 border-t border-slate-100 px-4 py-3" noValidate>
      <CardTitle>Adelantar o liquidar</CardTitle>
      <CardText>
        Es un pago a la tarjeta que el banco aplica a esta compra. Faltan {formatMoney(plan.remaining_amount)}. Si pagas todo, queda liquidada; si pagas una parte, escribe cuántas mensualidades quedan según el banco y la app recalcula cada una. Un pago normal de la tarjeta no adelanta mensualidades.
      </CardText>
      {advance.error && <Notice tone="error">{advance.error.message}</Notice>}
      <SelectField label="¿De qué cuenta salió?" value={from} onChange={(e) => setFrom(e.target.value)} error={errors.from}>
        <option value="">Elige…</option>
        {sources.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
      </SelectField>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Fecha" type="date" min={plan.change_from ?? undefined} max={todayMx()} value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
        <Field label="Importe" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount} />
      </div>
      <Field
        label="Mensualidades que quedan según el banco"
        hint="Déjalo vacío si liquidas todo lo que falta."
        inputMode="numeric"
        maxLength={2}
        value={remaining}
        onChange={(e) => setRemaining(e.target.value)}
        error={errors.remaining}
      />
      <div className="flex gap-2">
        <Button type="submit" size="sm" loading={advance.isPending}>Registrar adelanto</Button>
        <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
      </div>
    </form>
  )
}

function RestructurePlanForm({ plan, onDone }: { plan: CardPlan; onDone: () => void }) {
  const restructure = useOperation<Record<string, unknown>, unknown>('restructure_installment_plan')
  const [date, setDate] = useState(todayMx())
  const [count, setCount] = useState('')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const submit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const n = parseCount(count)
    if (n === null || n === 'bad') next.count = 'Entre 1 y 60.'
    if (!date) next.date = 'Elige la fecha.'
    setErrors(next)
    if (Object.keys(next).length > 0 || n === null || n === 'bad') return
    try {
      await restructure.mutateAsync({
        p_plan_id: plan.id,
        p_expected_version: plan.version,
        p_operation_date: date,
        p_remaining_installments: n,
      })
      toast.success('Compra a meses reestructurada')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  return (
    <form onSubmit={submit} className="space-y-3 border-t border-slate-100 px-4 py-3" noValidate>
      <CardTitle>Reestructurar</CardTitle>
      <CardText>
        Lo que falta ({formatMoney(plan.remaining_amount)}) se reparte en las mensualidades nuevas que diga el banco, a partir del corte actual. No mueve dinero.
      </CardText>
      {restructure.error && <Notice tone="error">{restructure.error.message}</Notice>}
      <div className="grid grid-cols-2 gap-3">
        <Field label="Fecha" type="date" min={plan.change_from ?? undefined} max={todayMx()} value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
        <Field label="Mensualidades nuevas" inputMode="numeric" maxLength={2} value={count} onChange={(e) => setCount(e.target.value)} error={errors.count} />
      </div>
      <div className="flex gap-2">
        <Button type="submit" size="sm" loading={restructure.isPending}>Reestructurar</Button>
        <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
      </div>
    </form>
  )
}

function ExistingPlanForm({ accountId, onDone }: { accountId: string; onDone: () => void }) {
  const add = useOperation<Record<string, unknown>, unknown>('add_existing_installment_plan')
  const [description, setDescription] = useState('')
  const [installment, setInstallment] = useState('')
  const [remaining, setRemaining] = useState('')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const amount = parseAmountInput(installment)
    const count = parseDay(remaining, 60)
    if (!description.trim()) next.description = 'Escribe qué compraste.'
    if (!amount) next.installment = 'Escribe la mensualidad.'
    if (count === null) next.remaining = 'Entre 1 y 60.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await add.mutateAsync({
        p_account_id: accountId,
        p_description: description.trim(),
        p_installment_amount: amount,
        p_remaining_installments: count,
      })
      toast.success('MSI agregado')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate>
        <CardTitle>MSI que ya tenías</CardTitle>
        <CardText>Su saldo (mensualidad × las que faltan) se suma a lo que debes en la tarjeta, a partir de hoy. La primera mensualidad que falta cae en el corte actual.</CardText>
        {add.error && <Notice tone="error">{add.error.message}</Notice>}
        <Field label="Descripción" maxLength={120} placeholder="Ej. Refrigerador" value={description} onChange={(e) => setDescription(e.target.value)} error={errors.description} />
        <div className="grid grid-cols-2 gap-3">
          <Field label="Mensualidad" inputMode="decimal" placeholder="0.00" value={installment} onChange={(e) => setInstallment(e.target.value)} error={errors.installment} />
          <Field label="Mensualidades que faltan" inputMode="numeric" maxLength={2} value={remaining} onChange={(e) => setRemaining(e.target.value)} error={errors.remaining} />
        </div>
        <div className="flex gap-2">
          <Button type="submit" size="sm" loading={add.isPending}>Agregar</Button>
          <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

