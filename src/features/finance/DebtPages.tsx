import { AlertTriangle, ChevronRight, HandCoins, Plus, Undo2 } from 'lucide-react'
import { useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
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
import { cn } from '@/lib/utils'
import { type Account, type Owner, usableAccounts } from './data'
import {
  type Debt,
  DEBT_KIND_LABEL,
  DEBT_STATUS_LABEL,
  type DebtPayment,
  rateText,
  useDebtPayments,
  useDebtsOverview,
} from './debts'
import { AgreementsSection } from './AgreementPages'
import { TandaShareDebts } from './TandaSharePages'
import { type Recurrence, RECURRENCE_LABEL } from './planning'
import { Loading, ownerLabel, PageHeader, useLookups } from './ui'

type Lookups = ReturnType<typeof useLookups>

const MONEY_KINDS = ['cash', 'checking', 'savings']
const RECURRENCES: Recurrence[] = ['monthly', 'semimonthly', 'biweekly', 'weekly', 'once']

function canManageOwner(owner: Owner | undefined, myOwnerId: string | undefined): boolean {
  return Boolean(owner) && (owner!.kind === 'shared' || owner!.id === myOwnerId)
}

function whoLabel(owner: Owner | undefined, myOwnerId: string | undefined): string {
  return owner?.kind === 'shared' ? 'Ahorro común' : ownerLabel(owner, myOwnerId)
}

/** Cuentas de dinero de un titular (de ahí sale el pago). */
function moneyAccounts(lookups: Lookups, ownerId: string): Account[] {
  return usableAccounts(lookups.accounts).filter((a) => a.owner_id === ownerId && MONEY_KINDS.includes(a.kind))
}

function optionalAmount(value: string): { ok: boolean; value: string | null } {
  if (value.trim() === '') return { ok: true, value: null }
  const parsed = parseAmountInput(value)
  return { ok: parsed !== null, value: parsed }
}

/** Tasa anual escrita por la persona ("24", "24.5", "18,9"). Hasta 4 decimales. */
function parseRate(value: string): { ok: boolean; value: string | null } {
  const text = value.trim().replace(',', '.').replace('%', '')
  if (text === '') return { ok: true, value: null }
  if (!/^\d{1,3}(\.\d{1,4})?$/.test(text)) return { ok: false, value: null }
  return { ok: true, value: text }
}

function StatusBadge({ status }: { status: Debt['status'] }) {
  return (
    <span
      className={cn(
        'rounded-full px-2 py-0.5 text-xs font-medium',
        status === 'overdue' && 'bg-red-50 text-red-700',
        status === 'active' && 'bg-slate-100 text-slate-700',
        status === 'paid' && 'bg-emerald-50 text-emerald-700',
        status === 'closed' && 'bg-slate-100 text-slate-500',
      )}
    >
      {DEBT_STATUS_LABEL[status]}
    </span>
  )
}

// ---------------------------------------------------------------------
// Lista de deudas
// ---------------------------------------------------------------------

export function DebtsPage() {
  const lookups = useLookups()
  const overview = useDebtsOverview()

  if (lookups.loading || overview.isPending) return <Loading />
  if (overview.error) return <Notice tone="error">{overview.error.message}</Notice>
  const data = overview.data
  const myOwnerId = lookups.myOwner?.id
  const active = data.debts.filter((d) => !d.archived)
  const archived = data.debts.filter((d) => d.archived)
  const cards = data.cards.filter((c) => Number(c.owed) > 0)

  return (
    <div className="space-y-6">
      <PageHeader
        title="Deudas"
        description="Lo que deben, a quién y cuándo toca pagar."
        action={<Link to="/deudas/nueva"><Button size="sm"><Plus className="h-4 w-4" aria-hidden /> Agregar</Button></Link>}
      />

      <Card>
        <p className="text-sm text-slate-500">Deben en total</p>
        <p className="text-3xl font-bold tabular-nums" data-testid="total-deudas">{formatMoney(data.total_owed)}</p>
        {data.by_owner.length > 1 && (
          <ul className="mt-2 space-y-1 text-sm text-slate-600">
            {data.by_owner.map((o) => (
              <li key={o.owner_id} className="flex justify-between">
                <span>{whoLabel(lookups.ownerById.get(o.owner_id), myOwnerId)}</span>
                <span className="tabular-nums">{formatMoney(o.owed)}</span>
              </li>
            ))}
          </ul>
        )}
        <p className="mt-2 text-xs text-slate-500">Incluye préstamos, deudas con otras personas y tarjetas. No incluye lo que se deben entre ustedes.</p>
      </Card>

      {active.length === 0 && cards.length === 0 && (
        <Card><CardText>No hay deudas registradas. Si tienes un préstamo o le debes a alguien, agrégalo para ver cuánto falta y cuándo pagar.</CardText></Card>
      )}

      {active.length > 0 && (
        <section className="space-y-2">
          <h2 className="px-1 text-lg font-semibold">Préstamos y otras deudas</h2>
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {active.map((d) => <DebtRow key={d.id} debt={d} lookups={lookups} />)}
          </div>
        </section>
      )}

      {cards.length > 0 && (
        <section className="space-y-2">
          <h2 className="px-1 text-lg font-semibold">Tarjetas de crédito</h2>
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {cards.map((c) => (
              <Link key={c.account_id} to={`/cuentas/${c.account_id}`} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-slate-50">
                <div className="min-w-0">
                  <p className="truncate font-medium">{c.name}</p>
                  <p className="text-sm text-slate-500">{whoLabel(lookups.ownerById.get(c.owner_id), myOwnerId)}</p>
                </div>
                <span className="tabular-nums font-semibold">{formatMoney(c.owed)}</span>
              </Link>
            ))}
          </div>
        </section>
      )}

      <TandaShareDebts />

      <AgreementsSection />

      {archived.length > 0 && (
        <details>
          <summary className="cursor-pointer px-1 text-sm text-slate-600">Archivadas ({archived.length})</summary>
          <div className="mt-2 divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {archived.map((d) => <DebtRow key={d.id} debt={d} lookups={lookups} />)}
          </div>
        </details>
      )}
    </div>
  )
}

function DebtRow({ debt: d, lookups }: { debt: Debt; lookups: Lookups }) {
  return (
    <Link to={`/deudas/${d.account_id}`} className="flex items-center gap-3 px-4 py-3 hover:bg-slate-50" data-testid={`deuda-${d.account_id}`}>
      <div className="min-w-0 flex-1">
        <p className="truncate font-medium">{d.name}</p>
        <p className="truncate text-sm text-slate-500">
          {d.creditor ? `${d.creditor} · ` : ''}{whoLabel(lookups.ownerById.get(d.owner_id), lookups.myOwner?.id)}
        </p>
        <p className="mt-1 flex flex-wrap items-center gap-2 text-xs text-slate-500">
          <StatusBadge status={d.status} />
          {d.next_payment && d.status !== 'paid' && (
            <span>
              Próximo pago {formatShortDay(d.next_payment.due_date)}
              {d.next_payment.expected_amount !== null && ` · ${formatMoney(d.next_payment.pending_amount)}`}
            </span>
          )}
        </p>
      </div>
      <span className="tabular-nums font-semibold">{formatMoney(d.owed)}</span>
      <ChevronRight className="h-4 w-4 text-slate-400" aria-hidden />
    </Link>
  )
}

// ---------------------------------------------------------------------
// Alta de deuda
// ---------------------------------------------------------------------

export function NewDebtPage() {
  const lookups = useLookups()
  if (lookups.loading) return <Loading />
  return (
    <div className="space-y-6">
      <PageHeader title="Agregar deuda" description="Un préstamo, un crédito o lo que le debes a alguien fuera del espacio." />
      <Card><NewDebtForm lookups={lookups} /></Card>
    </div>
  )
}

function NewDebtForm({ lookups }: { lookups: Lookups }) {
  const { householdId } = useMembership()
  const navigate = useNavigate()
  const create = useOperation<Record<string, unknown>, { debt_id: string; account_id: string }>('create_debt')
  const myOwnerId = lookups.myOwner?.id ?? ''
  const shared = lookups.owners.find((o) => o.kind === 'shared')

  const [ownerId, setOwnerId] = useState(myOwnerId)
  const [kind, setKind] = useState<Debt['kind']>('loan')
  const [name, setName] = useState('')
  const [creditor, setCreditor] = useState('')
  const [owed, setOwed] = useState('')
  const [original, setOriginal] = useState('')
  const [rate, setRate] = useState('')
  const [contractedOn, setContractedOn] = useState('')
  const [maturityOn, setMaturityOn] = useState('')
  const [withSchedule, setWithSchedule] = useState(false)
  const [payment, setPayment] = useState('')
  const [recurrence, setRecurrence] = useState<Recurrence>('monthly')
  const [firstPayment, setFirstPayment] = useState('')
  const [payFrom, setPayFrom] = useState('')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const effectiveOwner = ownerId || myOwnerId
  const fromOptions = moneyAccounts(lookups, effectiveOwner)

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const owedValue = parseAmountInput(owed, { allowZero: true })
    const originalValue = optionalAmount(original)
    const rateValue = parseRate(rate)
    const paymentValue = optionalAmount(payment)
    if (!name.trim()) next.name = 'Escribe un nombre.'
    if (kind === 'external_balance' && !creditor.trim()) next.creditor = '¿A quién le debes?'
    if (owedValue === null) next.owed = 'Escribe cuánto debes hoy (puede ser 0).'
    if (!originalValue.ok) next.original = 'Escribe una cantidad válida o déjalo vacío.'
    if (!rateValue.ok) next.rate = 'Escribe la tasa como número, por ejemplo 24 o 18.5.'
    if (contractedOn && maturityOn && maturityOn < contractedOn) next.maturityOn = 'Debe ser después de la fecha en que la contrataste.'
    if (withSchedule) {
      if (!paymentValue.ok) next.payment = 'Escribe una cantidad válida o déjalo vacío si aún no la sabes.'
      if (!firstPayment) next.firstPayment = 'Elige la fecha del siguiente pago.'
    }
    setErrors(next)
    if (Object.keys(next).length > 0) return

    try {
      const response = await create.mutateAsync({
        p_household_id: householdId,
        p_owner_id: effectiveOwner,
        p_kind: kind,
        p_name: name.trim(),
        p_owed: owedValue,
        p_as_of: null,
        p_creditor: creditor.trim() || null,
        p_original_amount: originalValue.value,
        p_annual_rate: rateValue.value,
        p_contracted_on: contractedOn || null,
        p_maturity_on: maturityOn || null,
        p_payment_amount: withSchedule ? paymentValue.value : null,
        p_recurrence: withSchedule ? recurrence : null,
        p_first_payment_on: withSchedule ? firstPayment : null,
        p_payment_account_id: withSchedule && payFrom ? payFrom : null,
        p_notes: null,
      })
      toast.success('Deuda agregada')
      navigate(`/deudas/${response.result.account_id}`, { replace: true })
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate>
      {create.error && <Notice tone="error">{create.error.message}</Notice>}
      <Segmented
        label="Tipo de deuda"
        value={kind}
        onChange={setKind}
        options={[
          { value: 'loan', label: 'Banco o financiera' },
          { value: 'external_balance', label: 'Persona o negocio' },
        ]}
      />
      {shared && (
        <SelectField label="¿De quién es la deuda?" value={effectiveOwner} onChange={(e) => { setOwnerId(e.target.value); setPayFrom('') }}>
          <option value={myOwnerId}>Mía</option>
          <option value={shared.id}>Del ahorro común (de las dos personas)</option>
        </SelectField>
      )}
      <Field label="Nombre" maxLength={60} placeholder={kind === 'loan' ? 'Ej. Préstamo del auto, Crédito nómina' : 'Ej. Préstamo de mi tío'}
        value={name} onChange={(e) => setName(e.target.value)} error={errors.name} />
      <Field label={kind === 'loan' ? 'Banco o financiera (opcional)' : '¿A quién le debes?'} maxLength={80}
        value={creditor} onChange={(e) => setCreditor(e.target.value)} error={errors.creditor} />
      <Field label="¿Cuánto debes hoy?" inputMode="decimal" placeholder="0.00" value={owed} onChange={(e) => setOwed(e.target.value)}
        error={errors.owed} hint="Lo que falta por pagar según tu último estado de cuenta o lo que acordaron." />

      <fieldset className="space-y-4 rounded-xl border border-slate-200 p-3">
        <legend className="px-1 text-sm font-semibold">Datos del crédito (opcionales)</legend>
        <div className="grid gap-4 sm:grid-cols-2">
          <Field label="Importe original" inputMode="decimal" placeholder="0.00" value={original} onChange={(e) => setOriginal(e.target.value)} error={errors.original} />
          <Field label="Tasa de interés anual (%)" inputMode="decimal" placeholder="Ej. 24" value={rate} onChange={(e) => setRate(e.target.value)}
            error={errors.rate} hint="Solo sirve para sugerirte los intereses de cada pago." />
          <Field label="Fecha en que la contrataste" type="date" value={contractedOn} onChange={(e) => setContractedOn(e.target.value)} />
          <Field label="Fecha en que termina" type="date" value={maturityOn} onChange={(e) => setMaturityOn(e.target.value)} error={errors.maturityOn} />
        </div>
      </fieldset>

      <fieldset className="space-y-4 rounded-xl border border-slate-200 p-3">
        <legend className="px-1 text-sm font-semibold">Pagos</legend>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={withSchedule} onChange={(e) => setWithSchedule(e.target.checked)} />
          Tiene pagos con fecha (aparecen en Planeación)
        </label>
        {withSchedule && (
          <>
            <div className="grid gap-4 sm:grid-cols-2">
              <Field label="Pago de cada vez (opcional)" inputMode="decimal" placeholder="Por definir" value={payment}
                onChange={(e) => setPayment(e.target.value)} error={errors.payment} hint="Capital más intereses. Vacío = por definir." />
              <SelectField label="¿Cada cuándo?" value={recurrence} onChange={(e) => setRecurrence(e.target.value as Recurrence)}>
                {RECURRENCES.map((r) => <option key={r} value={r}>{RECURRENCE_LABEL[r]}</option>)}
              </SelectField>
              <Field label="Fecha del siguiente pago" type="date" value={firstPayment} onChange={(e) => setFirstPayment(e.target.value)} error={errors.firstPayment} />
              <SelectField label="Cuenta con la que pagas (opcional)" value={payFrom} onChange={(e) => setPayFrom(e.target.value)}>
                <option value="">Sin definir</option>
                {fromOptions.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
              </SelectField>
            </div>
            {maturityOn && <CardText>Los pagos terminan en la fecha en que termina el crédito.</CardText>}
          </>
        )}
      </fieldset>

      <Button type="submit" className="w-full" loading={create.isPending}>Agregar deuda</Button>
    </form>
  )
}

// ---------------------------------------------------------------------
// Detalle de una deuda
// ---------------------------------------------------------------------

export function DebtDetailPage() {
  const { accountId = '' } = useParams()
  const [params, setParams] = useSearchParams()
  const lookups = useLookups()
  const overview = useDebtsOverview()
  const debt = overview.data?.debts.find((d) => d.account_id === accountId)
  const payments = useDebtPayments(debt?.id)
  const [panel, setPanel] = useState<'none' | 'pay' | 'details' | 'schedule'>(params.get('pagar') ? 'pay' : 'none')

  if (lookups.loading || overview.isPending) return <Loading />
  if (overview.error) return <Notice tone="error">{overview.error.message}</Notice>
  const account = lookups.accountById.get(accountId)
  if (!account) return <Notice tone="error">No encontramos esta deuda.</Notice>
  const owner = lookups.ownerById.get(account.owner_id)
  const canManage = canManageOwner(owner, lookups.myOwner?.id) && !account.archived_at

  // Préstamo que ya existía sin datos de deuda
  if (!debt) {
    if (account.kind !== 'loan' && account.kind !== 'external_balance') return <Notice tone="error">Esta cuenta no es una deuda.</Notice>
    return (
      <div className="space-y-6">
        <PageHeader title={account.name} description="Todavía no tiene los datos de la deuda." />
        {canManage ? <Card><DebtDetailsForm accountId={account.id} onDone={() => undefined} /></Card>
          : <Card><CardText>Solo la persona dueña de la deuda puede agregar sus datos.</CardText></Card>}
      </div>
    )
  }

  const closePanel = () => {
    setPanel('none')
    if (params.has('pagar')) setParams({}, { replace: true })
  }
  const rate = rateText(debt.annual_rate)

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">{DEBT_KIND_LABEL[debt.kind]} · {whoLabel(owner, lookups.myOwner?.id)}</p>
        <h1 className="text-2xl font-semibold">{debt.name}</h1>
        {debt.creditor && <p className="text-slate-600">{debt.creditor}</p>}
        <p className="mt-2 text-3xl font-bold tabular-nums" data-testid="debe">{formatMoney(debt.owed)}</p>
        <p className="mt-1 flex flex-wrap items-center gap-2 text-sm text-slate-500">
          <StatusBadge status={debt.status} />
          {rate && <span>{rate}</span>}
          {debt.maturity_on && <span>Termina el {formatDay(debt.maturity_on)}</span>}
        </p>
      </div>

      {debt.overdue_count > 0 && (
        <Notice tone="error">
          {debt.overdue_count === 1 ? 'Hay un pago vencido' : `Hay ${debt.overdue_count} pagos vencidos`} por {formatMoney(debt.overdue_amount)}.
        </Notice>
      )}

      <div className="grid grid-cols-2 gap-2 text-sm sm:grid-cols-3">
        <Tile label="Capital pagado" value={formatMoney(debt.capital_paid)} />
        <Tile label="Intereses y comisiones pagados" value={formatMoney(debt.interest_paid)} />
        {debt.original_amount !== null && <Tile label="Importe original" value={formatMoney(debt.original_amount)} />}
      </div>
      <p className="text-xs text-slate-500">Lo pagado cuenta los pagos registrados en la app desde que agregaste la deuda.</p>

      {debt.next_payment && debt.status !== 'paid' && (
        <Card>
          <p className="text-sm text-slate-500">Próximo pago</p>
          <p className="font-semibold">
            {formatDay(debt.next_payment.due_date)}
            {debt.next_payment.expected_amount === null ? ' · Por definir' : ` · ${formatMoney(debt.next_payment.pending_amount)}`}
          </p>
          {debt.next_payment.status === 'partial' && <p className="text-sm text-slate-500">Ya pagaste una parte.</p>}
        </Card>
      )}

      {canManage && panel === 'none' && (
        <div className="flex flex-wrap gap-2">
          <Button onClick={() => setPanel('pay')}><HandCoins className="h-4 w-4" aria-hidden /> Registrar pago</Button>
          <Button variant="outline" onClick={() => setPanel('details')}>Editar datos</Button>
          {!debt.schedule && <Button variant="outline" onClick={() => setPanel('schedule')}>Agregar calendario de pagos</Button>}
        </div>
      )}
      {panel === 'pay' && <PayDebtForm debt={debt} lookups={lookups} dueDate={params.get('pagar')} onDone={closePanel} />}
      {panel === 'details' && <Card><DebtDetailsForm accountId={debt.account_id} debt={debt} onDone={closePanel} /></Card>}
      {panel === 'schedule' && <Card><ScheduleForm debt={debt} lookups={lookups} onDone={closePanel} /></Card>}

      {debt.schedule && <ScheduleSection debt={debt} lookups={lookups} canManage={canManage} />}

      <PaymentsSection debt={debt} payments={payments.data} loading={payments.isPending} lookups={lookups} canManage={canManage} />

      {debt.notes && <Card><p className="text-sm text-slate-500">Notas</p><p className="whitespace-pre-wrap">{debt.notes}</p></Card>}

      <Link to={`/cuentas/${debt.account_id}`} className="inline-block text-sm font-medium text-brand-700">Ver todos los movimientos de la cuenta</Link>
    </div>
  )
}

function Tile({ label, value }: { label: string; value: string }) {
  return (
    <div className="rounded-xl bg-white p-3 shadow-sm ring-1 ring-slate-200">
      <p className="text-xs text-slate-500">{label}</p>
      <p className="font-semibold tabular-nums">{value}</p>
    </div>
  )
}

// ---------------------------------------------------------------------
// Pagar (capital + intereses, D35)
// ---------------------------------------------------------------------

function PayDebtForm({ debt, lookups, dueDate, onDone }: { debt: Debt; lookups: Lookups; dueDate: string | null; onDone: () => void }) {
  const pay = useOperation<Record<string, unknown>, { status: string | null }>('pay_debt')
  const next = debt.next_payment
  // Fecha del calendario que confirma este pago: la pedida en la URL o la siguiente pendiente.
  const linkable = next && (dueDate === null || dueDate === next.due_date) ? next : null
  const fromOptions = moneyAccounts(lookups, debt.owner_id)
  const defaultAccount = debt.schedule?.account_id && fromOptions.some((a) => a.id === debt.schedule!.account_id) ? debt.schedule.account_id : fromOptions[0]?.id ?? ''

  const [date, setDate] = useState(todayMx())
  const [accountId, setAccountId] = useState(defaultAccount)
  const [total, setTotal] = useState(linkable && linkable.expected_amount !== null ? String(linkable.pending_amount) : '')
  const [interest, setInterest] = useState(debt.suggested_interest !== null ? String(debt.suggested_interest) : '')
  const [link, setLink] = useState(Boolean(linkable))
  const [complete, setComplete] = useState(false)
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const nextErrors: Record<string, string> = {}
    const totalValue = parseAmountInput(total)
    const interestValue = interest.trim() === '' ? '0.00' : parseAmountInput(interest, { allowZero: true })
    if (!accountId) nextErrors.account = 'Elige la cuenta con la que pagaste.'
    if (totalValue === null) nextErrors.total = 'Escribe cuánto pagaste en total.'
    if (interestValue === null) nextErrors.interest = 'Escribe una cantidad válida o 0.'
    if (!date) nextErrors.date = 'Elige la fecha.'
    setErrors(nextErrors)
    if (Object.keys(nextErrors).length > 0) return

    try {
      await pay.mutateAsync({
        p_debt_id: debt.id,
        p_operation_date: date,
        p_account_id: accountId,
        p_total: totalValue,
        p_interest: interestValue,
        p_due_date: link && linkable ? linkable.due_date : null,
        p_occurrence_version: link && linkable ? linkable.occurrence_version : null,
        p_complete: link && linkable ? complete : false,
        p_description: null,
      })
      toast.success('Pago registrado')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Registrar pago">
        <h2 className="text-lg font-semibold">Registrar pago</h2>
        {pay.error && (
          <Notice tone="error">
            {pay.error.code === 'invalid_input' && pay.error.detail === 'interest'
              ? 'Los intereses no pueden ser más que el total.'
              : pay.error.message}
          </Notice>
        )}
        {fromOptions.length === 0 && <Notice tone="error">No hay una cuenta de dinero de la persona dueña de la deuda para pagarla.</Notice>}
        <SelectField label="¿Con qué cuenta pagaste?" value={accountId} onChange={(e) => setAccountId(e.target.value)} error={errors.account}>
          <option value="">Elige…</option>
          {fromOptions.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
        </SelectField>
        <Field label="Total pagado" inputMode="decimal" placeholder="0.00" value={total} onChange={(e) => setTotal(e.target.value)} error={errors.total} />
        <Field label="De eso, intereses y comisiones" inputMode="decimal" placeholder="0.00" value={interest} onChange={(e) => setInterest(e.target.value)}
          error={errors.interest}
          hint={debt.suggested_interest !== null
            ? `Sugerido con la tasa: ${formatMoney(debt.suggested_interest)}. Usa lo que diga tu estado de cuenta.`
            : 'Lo que diga tu estado de cuenta (intereses, comisiones e IVA). El resto baja la deuda.'} />
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
        {linkable && (
          <div className="space-y-2 rounded-xl bg-slate-50 p-3 text-sm">
            <label className="flex items-center gap-2">
              <input type="checkbox" checked={link} onChange={(e) => setLink(e.target.checked)} />
              Es el pago del {formatDay(linkable.due_date)}
            </label>
            {link && linkable.expected_amount !== null && (
              <label className="flex items-center gap-2">
                <input type="checkbox" checked={complete} onChange={(e) => setComplete(e.target.checked)} />
                Si pago menos, ya no se espera el resto de esa fecha
              </label>
            )}
          </div>
        )}
        <div className="flex gap-2">
          <Button type="submit" loading={pay.isPending}>Guardar pago</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

// ---------------------------------------------------------------------
// Datos de la deuda
// ---------------------------------------------------------------------

function DebtDetailsForm({ accountId, debt, onDone }: { accountId: string; debt?: Debt; onDone: () => void }) {
  const save = useOperation<Record<string, unknown>, { debt_id: string; version: number }>('save_debt')
  const [creditor, setCreditor] = useState(debt?.creditor ?? '')
  const [original, setOriginal] = useState(debt?.original_amount != null ? String(debt.original_amount) : '')
  const [rate, setRate] = useState(debt?.annual_rate != null ? String(debt.annual_rate) : '')
  const [contractedOn, setContractedOn] = useState(debt?.contracted_on ?? '')
  const [maturityOn, setMaturityOn] = useState(debt?.maturity_on ?? '')
  const [notes, setNotes] = useState(debt?.notes ?? '')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const originalValue = optionalAmount(original)
    const rateValue = parseRate(rate)
    if (!originalValue.ok) next.original = 'Escribe una cantidad válida o déjalo vacío.'
    if (!rateValue.ok) next.rate = 'Escribe la tasa como número, por ejemplo 24 o 18.5.'
    if (contractedOn && maturityOn && maturityOn < contractedOn) next.maturityOn = 'Debe ser después de la fecha en que la contrataste.'
    if (notes.length > 500) next.notes = 'Máximo 500 caracteres.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await save.mutateAsync({
        p_account_id: accountId,
        p_expected_version: debt?.version ?? 0,
        p_creditor: creditor.trim() || null,
        p_original_amount: originalValue.value,
        p_annual_rate: rateValue.value,
        p_contracted_on: contractedOn || null,
        p_maturity_on: maturityOn || null,
        p_notes: notes.trim() || null,
      })
      toast.success(debt ? 'Datos actualizados' : 'Datos de la deuda agregados')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Datos de la deuda">
      {save.error && <Notice tone="error">{save.error.message}</Notice>}
      <Field label="Acreedor (opcional)" maxLength={80} value={creditor} onChange={(e) => setCreditor(e.target.value)} />
      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="Importe original" inputMode="decimal" placeholder="0.00" value={original} onChange={(e) => setOriginal(e.target.value)} error={errors.original} />
        <Field label="Tasa de interés anual (%)" inputMode="decimal" value={rate} onChange={(e) => setRate(e.target.value)} error={errors.rate} />
        <Field label="Fecha en que la contrataste" type="date" value={contractedOn} onChange={(e) => setContractedOn(e.target.value)} />
        <Field label="Fecha en que termina" type="date" value={maturityOn} onChange={(e) => setMaturityOn(e.target.value)} error={errors.maturityOn} />
      </div>
      <Field label="Notas (opcional)" maxLength={500} value={notes} onChange={(e) => setNotes(e.target.value)} error={errors.notes} />
      <div className="flex gap-2">
        <Button type="submit" loading={save.isPending}>Guardar</Button>
        {debt && <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>}
      </div>
    </form>
  )
}

// ---------------------------------------------------------------------
// Calendario de pagos (programado 'debt_payment')
// ---------------------------------------------------------------------

function ScheduleForm({ debt, lookups, onDone }: { debt: Debt; lookups: Lookups; onDone: () => void }) {
  const create = useOperation<Record<string, unknown>, { id: string }>('create_debt_schedule')
  const fromOptions = moneyAccounts(lookups, debt.owner_id)
  const [amount, setAmount] = useState('')
  const [recurrence, setRecurrence] = useState<Recurrence>('monthly')
  const [startsOn, setStartsOn] = useState('')
  const [payFrom, setPayFrom] = useState('')
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = optionalAmount(amount)
    if (!value.ok) next.amount = 'Escribe una cantidad válida o déjalo vacío si aún no la sabes.'
    if (!startsOn) next.startsOn = 'Elige la fecha del siguiente pago.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await create.mutateAsync({
        p_debt_id: debt.id,
        p_expected_amount: value.value,
        p_recurrence: recurrence,
        p_starts_on: startsOn,
        p_ends_on: recurrence !== 'once' && debt.maturity_on && debt.maturity_on >= startsOn ? debt.maturity_on : null,
        p_account_id: payFrom || null,
      })
      toast.success('Calendario agregado: los pagos aparecen en Planeación')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Calendario de pagos">
      {create.error && <Notice tone="error">{create.error.message}</Notice>}
      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="Pago de cada vez (opcional)" inputMode="decimal" placeholder="Por definir" value={amount}
          onChange={(e) => setAmount(e.target.value)} error={errors.amount} hint="Capital más intereses. Vacío = por definir." />
        <SelectField label="¿Cada cuándo?" value={recurrence} onChange={(e) => setRecurrence(e.target.value as Recurrence)}>
          {RECURRENCES.map((r) => <option key={r} value={r}>{RECURRENCE_LABEL[r]}</option>)}
        </SelectField>
        <Field label="Fecha del siguiente pago" type="date" value={startsOn} onChange={(e) => setStartsOn(e.target.value)} error={errors.startsOn} />
        <SelectField label="Cuenta con la que pagas (opcional)" value={payFrom} onChange={(e) => setPayFrom(e.target.value)}>
          <option value="">Sin definir</option>
          {fromOptions.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
        </SelectField>
      </div>
      <div className="flex gap-2">
        <Button type="submit" loading={create.isPending}>Agregar calendario</Button>
        <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
      </div>
    </form>
  )
}

function ScheduleSection({ debt, lookups, canManage }: { debt: Debt; lookups: Lookups; canManage: boolean }) {
  const schedule = debt.schedule!
  const update = useOperation<Record<string, unknown>, unknown>('update_scheduled_item')
  const archive = useOperation<Record<string, unknown>, unknown>('set_scheduled_item_archived')
  const [editing, setEditing] = useState(false)
  const [amount, setAmount] = useState(schedule.expected_amount != null ? String(schedule.expected_amount) : '')
  const [payFrom, setPayFrom] = useState(schedule.account_id ?? '')
  const [error, setError] = useState<string | null>(null)
  const fromOptions = moneyAccounts(lookups, debt.owner_id)
  const account = schedule.account_id ? lookups.accountById.get(schedule.account_id) : undefined

  const onSave = async (event: React.FormEvent) => {
    event.preventDefault()
    const value = optionalAmount(amount)
    if (!value.ok) { setError('Escribe una cantidad válida o déjalo vacío.'); return }
    setError(null)
    try {
      await update.mutateAsync({
        p_item_id: schedule.item_id,
        p_expected_version: schedule.version,
        p_title: `Pago de ${debt.name}`.slice(0, 80),
        p_expected_amount: value.value,
        p_ends_on: schedule.ends_on,
        p_amount_is_estimate: false,
        p_account_id: payFrom || null,
        p_to_account_id: debt.account_id,
        p_category_id: null,
        p_notes: null,
      })
      toast.success('Calendario actualizado')
      setEditing(false)
    } catch (e) {
      setError((e as Error).message)
    }
  }

  const onRemove = async () => {
    try {
      await archive.mutateAsync({ p_item_id: schedule.item_id, p_expected_version: schedule.version, p_archived: true })
      toast.success('Calendario quitado: los pagos ya no aparecen en Planeación')
    } catch (e) {
      toast.error((e as Error).message)
    }
  }

  return (
    <section className="space-y-2">
      <h2 className="text-lg font-semibold">Calendario de pagos</h2>
      <Card>
        <p className="font-medium">
          {RECURRENCE_LABEL[schedule.recurrence].split(' (')[0]} · {schedule.expected_amount === null ? 'Por definir' : formatMoney(schedule.expected_amount)}
        </p>
        <p className="text-sm text-slate-500">
          Desde el {formatDay(schedule.starts_on)}{schedule.ends_on ? ` hasta el ${formatDay(schedule.ends_on)}` : ''}
          {account ? ` · con ${account.name}` : ''}
        </p>
        <p className="mt-1 text-xs text-slate-500">Cada pago aparece en Planeación y cuenta como comprometido en tu disponible.</p>
        {canManage && !editing && (
          <div className="mt-3 flex flex-wrap gap-2">
            <Button size="sm" variant="outline" onClick={() => setEditing(true)}>Cambiar importe o cuenta</Button>
            <Button size="sm" variant="ghost" loading={archive.isPending} onClick={onRemove}>Quitar calendario</Button>
          </div>
        )}
        {editing && (
          <form onSubmit={onSave} className="mt-3 space-y-3" noValidate>
            {error && <Notice tone="error">{error}</Notice>}
            <Field label="Pago de cada vez" inputMode="decimal" placeholder="Por definir" value={amount} onChange={(e) => setAmount(e.target.value)} />
            <SelectField label="Cuenta con la que pagas" value={payFrom} onChange={(e) => setPayFrom(e.target.value)}>
              <option value="">Sin definir</option>
              {fromOptions.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
            </SelectField>
            <div className="flex gap-2">
              <Button type="submit" size="sm" loading={update.isPending}>Guardar</Button>
              <Button type="button" size="sm" variant="ghost" onClick={() => setEditing(false)}>Cancelar</Button>
            </div>
          </form>
        )}
      </Card>
    </section>
  )
}

// ---------------------------------------------------------------------
// Pagos registrados
// ---------------------------------------------------------------------

function PaymentsSection({ debt, payments, loading, lookups, canManage }: {
  debt: Debt
  payments: DebtPayment[] | undefined
  loading: boolean
  lookups: Lookups
  canManage: boolean
}) {
  return (
    <section className="space-y-2">
      <h2 className="text-lg font-semibold">Pagos</h2>
      {loading ? <CardText>Cargando pagos…</CardText> : !payments || payments.length === 0 ? (
        <Card><CardText>Todavía no hay pagos registrados de esta deuda.</CardText></Card>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white" data-testid="pagos-deuda">
          {payments.map((p) => <PaymentRow key={p.payment_group} debt={debt} payment={p} lookups={lookups} canManage={canManage} />)}
        </div>
      )}
    </section>
  )
}

function PaymentRow({ debt, payment: p, lookups, canManage }: { debt: Debt; payment: DebtPayment; lookups: Lookups; canManage: boolean }) {
  const voidPayment = useOperation<Record<string, unknown>, unknown>('void_debt_payment')
  const [confirming, setConfirming] = useState(false)
  const account = lookups.accountById.get(p.account_id)
  const isVoid = p.status === 'void'

  const onVoid = async () => {
    try {
      await voidPayment.mutateAsync({ p_payment_group: p.payment_group, p_reason: null })
      toast.success('Pago anulado: la deuda vuelve a como estaba')
      setConfirming(false)
    } catch (e) {
      toast.error((e as Error).message)
    }
  }

  return (
    <div className={cn('px-4 py-3', isVoid && 'opacity-60')}>
      <div className="flex items-center gap-3">
        <div className="min-w-0 flex-1">
          <p className="font-medium">
            <span className="capitalize">{formatShortDay(p.operation_date)}</span>
            {account ? ` · ${account.name}` : ''}
            {isVoid && <span className="ml-1 text-sm font-normal text-slate-500">· anulado</span>}
          </p>
          <p className="text-sm text-slate-500">
            Capital {formatMoney(p.capital)} · intereses {formatMoney(p.interest)}
            {p.due_date && ` · pago del ${formatShortDay(p.due_date)}`}
          </p>
          <p className="text-xs">
            {p.capital_transaction_id && <Link className="text-brand-700" to={`/movimientos/${p.capital_transaction_id}`}>Capital</Link>}
            {p.capital_transaction_id && p.interest_transaction_id && ' · '}
            {p.interest_transaction_id && <Link className="text-brand-700" to={`/movimientos/${p.interest_transaction_id}`}>Intereses</Link>}
          </p>
        </div>
        <span className={cn('tabular-nums font-semibold', isVoid && 'line-through')}>{formatMoney(p.total)}</span>
      </div>
      {canManage && !isVoid && !confirming && (
        <Button size="sm" variant="ghost" className="mt-1" onClick={() => setConfirming(true)}>
          <Undo2 className="h-4 w-4" aria-hidden /> Anular pago
        </Button>
      )}
      {confirming && (
        <div className="mt-2 space-y-2 rounded-xl bg-amber-50 p-3 text-sm">
          <p className="flex items-start gap-2">
            <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-600" aria-hidden />
            Se anulan el capital y los intereses de este pago. {debt.schedule && p.due_date ? 'Esa fecha vuelve a quedar pendiente.' : ''}
          </p>
          <div className="flex gap-2">
            <Button size="sm" variant="destructive" loading={voidPayment.isPending} onClick={onVoid}>Sí, anular</Button>
            <Button size="sm" variant="ghost" onClick={() => setConfirming(false)}>No</Button>
          </div>
        </div>
      )}
    </div>
  )
}
