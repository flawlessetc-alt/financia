import { AlertTriangle, ChevronRight, Handshake, Plus } from 'lucide-react'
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
import {
  type Agreement,
  AGREEMENT_RECURRENCE_LABEL,
  AGREEMENT_STATUS_LABEL,
  type AgreementDetail,
  type AgreementEvent,
  type AgreementPair,
  type AgreementPayment,
  type AgreementRecurrence,
  type AgreementTerms,
  CONFIRMATION_LABEL,
  isOpen,
  PAYMENT_MODE_LABEL,
  type PaymentMode,
  useAgreementDetail,
  useAgreementsOverview,
} from './agreements'
import { type Account, usableAccounts } from './data'
import { Loading, ownerLabel, PageHeader, useLookups } from './ui'

type Lookups = ReturnType<typeof useLookups>

const RECURRENCES: AgreementRecurrence[] = ['monthly', 'semimonthly', 'biweekly', 'weekly']
const PAYER_KINDS: Account['kind'][] = ['cash', 'checking', 'savings', 'credit_card']
const RECEIVER_KINDS: Account['kind'][] = ['cash', 'checking', 'savings', 'credit_card', 'loan']

/** Nombre de quien actuó (de su id de integrante): "Tú" o su nombre. */
function memberLabel(memberId: string | null | undefined, lookups: Lookups): string {
  const owner = lookups.owners.find((o) => o.kind === 'member' && o.member_id === memberId)
  return ownerLabel(owner, lookups.myOwner?.id)
}

function name(ownerId: string, lookups: Lookups): string {
  return lookups.ownerById.get(ownerId)?.display_name ?? 'la otra persona'
}

/** "tuya" o "de Ana". */
function whose(ownerId: string, lookups: Lookups): string {
  return ownerId === lookups.myOwner?.id ? 'tuya' : `de ${name(ownerId, lookups)}`
}

/** "Tú le debes a Ana", "Beto te debe" (sin aritmética). */
function whoOwes(a: { debtor_owner_id: string; creditor_owner_id: string }, lookups: Lookups): string {
  const me = lookups.myOwner?.id
  if (a.debtor_owner_id === me) return `Tú le debes a ${name(a.creditor_owner_id, lookups)}`
  if (a.creditor_owner_id === me) return `${name(a.debtor_owner_id, lookups)} te debe`
  return `${name(a.debtor_owner_id, lookups)} le debe a ${name(a.creditor_owner_id, lookups)}`
}

function termsText(t: AgreementTerms): string {
  if (t.payment_mode === 'tbd') return 'Forma de pago por definir'
  if (t.payment_mode === 'single') return `Un pago el ${formatDay(t.first_due_on!)}`
  return `${formatMoney(t.installment_amount)} ${AGREEMENT_RECURRENCE_LABEL[t.recurrence!].split(' (')[0]!.toLowerCase()} desde el ${formatDay(t.first_due_on!)}`
}

function StatusBadge({ status }: { status: Agreement['display_status'] }) {
  return (
    <span
      className={cn(
        'rounded-full px-2 py-0.5 text-xs font-medium',
        status === 'proposed' && 'bg-amber-50 text-amber-800',
        (status === 'accepted' || status === 'tbd') && 'bg-slate-100 text-slate-700',
        (status === 'fulfilled' || status === 'forgiven') && 'bg-emerald-50 text-emerald-700',
        (status === 'rejected' || status === 'withdrawn' || status === 'cancelled') && 'bg-slate-100 text-slate-500',
      )}
    >
      {AGREEMENT_STATUS_LABEL[status]}
    </span>
  )
}

// ---------------------------------------------------------------------
// Lista: saldos entre ustedes y acuerdos
// ---------------------------------------------------------------------

export function AgreementsPage() {
  return (
    <div className="space-y-6">
      <PageHeader
        title="Acuerdos entre ustedes"
        description="Lo que se deben entre ustedes, cómo y cuándo se paga. Cada acuerdo lo acepta la otra persona."
        action={<Link to="/acuerdos/nuevo"><Button size="sm"><Plus className="h-4 w-4" aria-hidden /> Nuevo</Button></Link>}
      />
      <AgreementsSection showAll />
    </div>
  )
}

/** Saldos entre ustedes, avisos y acuerdos. En Deudas se muestra resumido. */
export function AgreementsSection({ showAll = false }: { showAll?: boolean }) {
  const lookups = useLookups()
  const overview = useAgreementsOverview()
  if (lookups.loading || overview.isPending) return <Loading />
  if (overview.error) return <Notice tone="error">{overview.error.message}</Notice>
  const data = overview.data
  const open = data.agreements.filter(isOpen)
  const closed = data.agreements.filter((a) => !isOpen(a))
  // Solo saldos entre ustedes dos (los saldos con una tanda se ven en Tandas).
  const isMember = (id: string) => lookups.ownerById.get(id)?.kind === 'member'
  const pairs = data.pairs.filter((p) => isMember(p.debtor_owner_id) && isMember(p.creditor_owner_id))

  return (
    <section className="space-y-3" aria-label="Entre ustedes">
      {!showAll && (
        <div className="flex items-baseline justify-between px-1">
          <h2 className="text-lg font-semibold">Entre ustedes</h2>
          <Link to="/acuerdos" className="text-sm font-medium text-brand-700">Ver acuerdos</Link>
        </div>
      )}

      {pairs.length === 0 && open.length === 0 && (
        <Card><CardText>No se deben nada entre ustedes. Si una persona le presta a la otra, aquí pueden acordar cómo se devuelve.</CardText></Card>
      )}
      {pairs.map((p) => <PairCard key={`${p.debtor_owner_id}:${p.creditor_owner_id}`} pair={p} lookups={lookups} />)}

      {open.length > 0 && (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {open.map((a) => <AgreementRow key={a.id} agreement={a} lookups={lookups} />)}
        </div>
      )}
      {showAll && closed.length > 0 && (
        <details>
          <summary className="cursor-pointer px-1 text-sm text-slate-600">Cerrados ({closed.length})</summary>
          <div className="mt-2 divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {closed.map((a) => <AgreementRow key={a.id} agreement={a} lookups={lookups} />)}
          </div>
        </details>
      )}
    </section>
  )
}

function PairCard({ pair: p, lookups }: { pair: AgreementPair; lookups: Lookups }) {
  const params = new URLSearchParams({ deudor: p.debtor_owner_id, importe: String(p.uncovered) })
  return (
    <Card data-testid={`saldo-${p.debtor_owner_id}`}>
      <p className="text-sm text-slate-500">{whoOwes(p, lookups)}</p>
      <p className="text-2xl font-bold tabular-nums">{formatMoney(p.balance)}</p>
      {Number(p.uncovered) > 0 ? (
        <div className="mt-2 space-y-2">
          <p className="flex items-start gap-2 text-sm text-amber-800">
            <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden />
            <span>{formatMoney(p.uncovered)} no tienen acuerdo: no está escrito cómo ni cuándo se paga.</span>
          </p>
          <Link to={`/acuerdos/nuevo?${params.toString()}`}><Button size="sm" variant="outline">Hacer un acuerdo</Button></Link>
        </div>
      ) : (
        <p className="mt-1 text-sm text-slate-500">Todo está explicado con acuerdos.</p>
      )}
    </Card>
  )
}

function AgreementRow({ agreement: a, lookups }: { agreement: Agreement; lookups: Lookups }) {
  return (
    <Link to={`/acuerdos/${a.id}`} className="flex items-center gap-3 px-4 py-3 hover:bg-slate-50" data-testid={`acuerdo-${a.id}`}>
      <div className="min-w-0 flex-1">
        <p className="truncate font-medium">{a.terms.concept}</p>
        <p className="truncate text-sm text-slate-500">{whoOwes(a, lookups)}</p>
        <p className="mt-1 flex flex-wrap items-center gap-2 text-xs text-slate-500">
          <StatusBadge status={a.display_status} />
          {a.my_action === 'respond' && <span className="font-medium text-amber-800">Te toca contestar</span>}
          {a.my_action === 'confirm' && <span className="font-medium text-amber-800">Confirma {a.payments_to_confirm === 1 ? 'un pago' : `${a.payments_to_confirm} pagos`}</span>}
          {Number(a.overdue_amount) > 0 && <span className="font-medium text-red-700">Vencido {formatMoney(a.overdue_amount)}</span>}
          {a.next_installment && Number(a.overdue_amount) === 0 && (
            <span>Próximo pago {formatShortDay(a.next_installment.due_date)} · {formatMoney(a.next_installment.pending_amount)}</span>
          )}
        </p>
      </div>
      <span className="text-right">
        <span className="block tabular-nums font-semibold">{formatMoney(a.status === 'accepted' ? a.remaining : a.terms.amount)}</span>
        {a.status === 'accepted' && Number(a.paid) > 0 && <span className="block text-xs text-slate-500">falta</span>}
      </span>
      <ChevronRight className="h-4 w-4 text-slate-400" aria-hidden />
    </Link>
  )
}

// ---------------------------------------------------------------------
// Condiciones (alta y cambios)
// ---------------------------------------------------------------------

interface TermsValues {
  concept: string
  amount: string
  mode: PaymentMode
  installment: string
  recurrence: AgreementRecurrence
  firstDue: string
  notes: string
}

function termsFrom(t: AgreementTerms | null, amount = ''): TermsValues {
  return {
    concept: t?.concept ?? '',
    amount: t ? String(t.amount) : amount,
    mode: t?.payment_mode ?? 'tbd',
    installment: t?.installment_amount != null ? String(t.installment_amount) : '',
    recurrence: t?.recurrence ?? 'monthly',
    firstDue: t?.first_due_on ?? '',
    notes: t?.notes ?? '',
  }
}

/** Valida y arma los parámetros de las condiciones. La base vuelve a validar todo. */
function termsArgs(v: TermsValues): { errors: Record<string, string>; args: Record<string, unknown> } {
  const errors: Record<string, string> = {}
  const amount = parseAmountInput(v.amount)
  const installment = v.mode === 'installments' ? parseAmountInput(v.installment) : null
  if (!v.concept.trim()) errors.concept = 'Escribe de qué es el acuerdo.'
  if (amount === null) errors.amount = 'Escribe el importe.'
  if (v.mode === 'installments' && installment === null) errors.installment = 'Escribe cuánto se paga cada vez.'
  if (v.mode !== 'tbd' && !v.firstDue) errors.firstDue = 'Elige la fecha.'
  return {
    errors,
    args: {
      p_concept: v.concept.trim(),
      p_amount: amount,
      p_payment_mode: v.mode,
      p_installment_amount: v.mode === 'installments' ? installment : null,
      p_recurrence: v.mode === 'installments' ? v.recurrence : null,
      p_first_due_on: v.mode === 'tbd' ? null : v.firstDue,
      p_notes: v.notes.trim() || null,
    },
  }
}

function termsError(code: string | undefined, detail: string | null | undefined, fallback: string): string {
  if (code === 'invalid_input' && detail === 'installment_amount') return 'Cada pago no puede ser mayor que el total.'
  if (code === 'invalid_input' && detail === 'installments') return 'Son demasiados pagos (máximo 240). Sube el importe de cada pago.'
  if (code === 'invalid_input' && detail === 'first_due_on') return 'Revisa la fecha.'
  return fallback
}

function TermsFields({ values: v, onChange, errors }: { values: TermsValues; onChange: (v: TermsValues) => void; errors: Record<string, string> }) {
  const set = <K extends keyof TermsValues>(key: K, value: TermsValues[K]) => onChange({ ...v, [key]: value })
  return (
    <>
      <Field label="¿De qué es?" maxLength={120} placeholder="Ej. Préstamo para el coche, Mitad de la renta"
        value={v.concept} onChange={(e) => set('concept', e.target.value)} error={errors.concept} />
      <Field label="Importe total" inputMode="decimal" placeholder="0.00" value={v.amount} onChange={(e) => set('amount', e.target.value)}
        error={errors.amount} hint="Sin intereses: entre ustedes solo cuentan importes y fechas." />
      <Segmented
        label="¿Cómo se paga?"
        value={v.mode}
        onChange={(mode) => set('mode', mode)}
        options={[
          { value: 'single', label: PAYMENT_MODE_LABEL.single },
          { value: 'installments', label: PAYMENT_MODE_LABEL.installments },
          { value: 'tbd', label: PAYMENT_MODE_LABEL.tbd },
        ]}
      />
      {v.mode === 'tbd' && <CardText>Queda escrito que se debe, sin fecha. No aparece como pago pendiente hasta que acuerden cómo.</CardText>}
      {v.mode === 'single' && (
        <Field label="¿Para cuándo?" type="date" value={v.firstDue} onChange={(e) => set('firstDue', e.target.value)} error={errors.firstDue} />
      )}
      {v.mode === 'installments' && (
        <div className="grid gap-4 sm:grid-cols-2">
          <Field label="Cada pago" inputMode="decimal" placeholder="0.00" value={v.installment} onChange={(e) => set('installment', e.target.value)}
            error={errors.installment} hint="El último pago lleva lo que falte." />
          <SelectField label="¿Cada cuándo?" value={v.recurrence} onChange={(e) => set('recurrence', e.target.value as AgreementRecurrence)}>
            {RECURRENCES.map((r) => <option key={r} value={r}>{AGREEMENT_RECURRENCE_LABEL[r]}</option>)}
          </SelectField>
          <Field label="Primer pago" type="date" value={v.firstDue} onChange={(e) => set('firstDue', e.target.value)} error={errors.firstDue} />
        </div>
      )}
      <Field label="Notas (opcional)" maxLength={500} value={v.notes} onChange={(e) => set('notes', e.target.value)} />
    </>
  )
}

// ---------------------------------------------------------------------
// Nuevo acuerdo
// ---------------------------------------------------------------------

export function NewAgreementPage() {
  const lookups = useLookups()
  if (lookups.loading) return <Loading />
  return (
    <div className="space-y-6">
      <PageHeader title="Nuevo acuerdo" description="La otra persona lo verá y podrá aceptarlo o rechazarlo." />
      <Card><NewAgreementForm lookups={lookups} /></Card>
    </div>
  )
}

function NewAgreementForm({ lookups }: { lookups: Lookups }) {
  const { householdId } = useMembership()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const propose = useOperation<Record<string, unknown>, { agreement_id: string }>('propose_agreement')
  const me = lookups.myOwner
  const other = lookups.owners.find((o) => o.kind === 'member' && o.id !== me?.id && o.status === 'active')
  const [direction, setDirection] = useState<'i_owe' | 'owes_me'>(params.get('deudor') === me?.id ? 'i_owe' : 'owes_me')
  const [values, setValues] = useState<TermsValues>(termsFrom(null, params.get('importe') ?? ''))
  const [errors, setErrors] = useState<Record<string, string>>({})

  if (!me || !other) return <CardText>Para hacer un acuerdo, las dos personas tienen que estar en el espacio.</CardText>

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const { errors: next, args } = termsArgs(values)
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      const response = await propose.mutateAsync({
        p_household_id: householdId,
        p_debtor_owner_id: direction === 'i_owe' ? me.id : other.id,
        p_creditor_owner_id: direction === 'i_owe' ? other.id : me.id,
        ...args,
      })
      toast.success(`Acuerdo enviado a ${other.display_name}`)
      navigate(`/acuerdos/${response.result.agreement_id}`, { replace: true })
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Nuevo acuerdo">
      {propose.error && <Notice tone="error">{termsError(propose.error.code, propose.error.detail, propose.error.message)}</Notice>}
      <Segmented
        label="¿Quién le debe a quién?"
        value={direction}
        onChange={setDirection}
        options={[
          { value: 'owes_me', label: `${other.display_name} me debe` },
          { value: 'i_owe', label: `Yo le debo a ${other.display_name}` },
        ]}
      />
      <TermsFields values={values} onChange={setValues} errors={errors} />
      <Button type="submit" className="w-full" loading={propose.isPending}>Proponer acuerdo</Button>
    </form>
  )
}

// ---------------------------------------------------------------------
// Detalle
// ---------------------------------------------------------------------

type Panel = 'none' | 'pay' | 'change' | 'cancel' | 'forgive'

export function AgreementDetailPage() {
  const { agreementId = '' } = useParams()
  const [params, setParams] = useSearchParams()
  const lookups = useLookups()
  const { memberId } = useMembership()
  const detail = useAgreementDetail(agreementId)
  const [panel, setPanel] = useState<Panel>(params.get('pagar') ? 'pay' : 'none')

  if (lookups.loading || detail.isPending) return <Loading />
  if (detail.error) return <Notice tone="error">{detail.error.message}</Notice>
  const a = detail.data
  const me = lookups.myOwner?.id
  const isParty = a.debtor_owner_id === me || a.creditor_owner_id === me
  const canAct = isParty && a.status === 'accepted' && !a.pending
  const closePanel = () => {
    setPanel('none')
    if (params.has('pagar')) setParams({}, { replace: true })
  }

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">{whoOwes(a, lookups)}</p>
        <h1 className="text-2xl font-semibold">{a.terms.concept}</h1>
        <p className="mt-2 text-3xl font-bold tabular-nums" data-testid="falta">{formatMoney(a.status === 'accepted' ? a.remaining : a.terms.amount)}</p>
        <p className="mt-1 flex flex-wrap items-center gap-2 text-sm text-slate-500">
          <StatusBadge status={a.display_status} />
          {a.status === 'accepted' && (
            <span>
              de {formatMoney(a.terms.amount)} · pagado {formatMoney(a.paid)}
              {Number(a.forgiven ?? 0) > 0 && <> · perdonado {formatMoney(a.forgiven)}</>}
            </span>
          )}
        </p>
        <p className="mt-1 text-sm text-slate-600">{termsText(a.terms)}</p>
        {a.terms.notes && <p className="mt-1 whitespace-pre-wrap text-sm text-slate-500">{a.terms.notes}</p>}
      </div>

      {Number(a.overdue_amount) > 0 && <Notice tone="error">Hay pagos vencidos por {formatMoney(a.overdue_amount)}.</Notice>}
      {a.payments_disputed > 0 && (
        <Notice tone="error">
          {a.payments_disputed === 1 ? 'Hay un pago que no reconoce' : `Hay ${a.payments_disputed} pagos que no reconoce`} {name(a.creditor_owner_id, lookups)}. Revísenlo juntos y corrijan el movimiento.
        </Notice>
      )}

      {a.pending && <PendingProposal agreement={a} lookups={lookups} memberId={memberId} />}
      {a.status === 'proposed' && !a.pending && <Notice>Esta propuesta ya no está esperando respuesta.</Notice>}

      {a.next_installment && (
        <Card>
          <p className="text-sm text-slate-500">Próximo pago</p>
          <p className="font-semibold">{formatDay(a.next_installment.due_date)} · {formatMoney(a.next_installment.pending_amount)}</p>
        </Card>
      )}

      {canAct && panel === 'none' && (
        <div className="flex flex-wrap gap-2">
          {Number(a.remaining) > 0 && <Button onClick={() => setPanel('pay')}><Handshake className="h-4 w-4" aria-hidden /> Registrar pago</Button>}
          <Button variant="outline" onClick={() => setPanel('change')}>Proponer cambio</Button>
          <Button variant="ghost" onClick={() => setPanel('cancel')}>Proponer cancelar</Button>
          {a.can_forgive && <Button variant="ghost" onClick={() => setPanel('forgive')}>Perdonar lo que falta</Button>}
        </div>
      )}
      {panel === 'pay' && canAct && <PayAgreementForm agreement={a} lookups={lookups} onDone={closePanel} />}
      {panel === 'change' && canAct && <ChangeForm agreement={a} onDone={closePanel} />}
      {panel === 'cancel' && canAct && <CancelForm agreement={a} lookups={lookups} onDone={closePanel} />}
      {panel === 'forgive' && canAct && a.can_forgive && <ForgiveForm agreement={a} lookups={lookups} onDone={closePanel} />}

      {a.installments.length > 0 && <InstallmentsSection agreement={a} />}
      <PaymentsSection agreement={a} lookups={lookups} />
      <HistorySection agreement={a} lookups={lookups} />
    </div>
  )
}

function PendingProposal({ agreement: a, lookups, memberId }: { agreement: AgreementDetail; lookups: Lookups; memberId: string }) {
  const respond = useOperation<Record<string, unknown>, { status: string }>('respond_agreement')
  const withdraw = useOperation<Record<string, unknown>, { status: string }>('withdraw_agreement_proposal')
  const [note, setNote] = useState('')
  const p = a.pending!
  const mine = p.proposed_by === memberId
  const who = memberLabel(p.proposed_by, lookups)
  const initial = a.status === 'proposed'

  const answer = async (accept: boolean) => {
    try {
      await respond.mutateAsync({ p_agreement_id: a.id, p_expected_version: a.version, p_accept: accept, p_note: note.trim() || null })
      toast.success(accept ? 'Aceptado' : 'Rechazado')
    } catch {
      /* el error se muestra en la tarjeta */
    }
  }
  const takeBack = async () => {
    try {
      await withdraw.mutateAsync({ p_agreement_id: a.id, p_expected_version: a.version })
      toast.success('Propuesta retirada')
    } catch {
      /* el error se muestra en la tarjeta */
    }
  }
  const error = respond.error ?? withdraw.error

  return (
    <Card className="space-y-3 ring-2 ring-amber-200" data-testid="propuesta">
      <p className="font-semibold">
        {p.change_kind === 'cancel'
          ? `${who} ${mine ? 'propusiste' : 'propone'} cancelar este acuerdo`
          : initial
            ? `${who} ${mine ? 'propusiste' : 'propone'} este acuerdo`
            : `${who} ${mine ? 'propusiste' : 'propone'} un cambio (versión ${p.version_no})`}
      </p>
      {p.change_kind === 'terms' && (
        <dl className="grid grid-cols-[auto,1fr] gap-x-3 gap-y-1 text-sm">
          <dt className="text-slate-500">Importe</dt>
          <dd className="tabular-nums">{formatMoney(p.amount)}{!initial && Number(p.amount) !== Number(a.terms.amount) && <span className="text-slate-500"> (antes {formatMoney(a.terms.amount)})</span>}</dd>
          <dt className="text-slate-500">Forma de pago</dt>
          <dd>{termsText(p)}</dd>
          {!initial && p.concept !== a.terms.concept && (<><dt className="text-slate-500">Concepto</dt><dd>{p.concept}</dd></>)}
          {p.notes && (<><dt className="text-slate-500">Notas</dt><dd className="whitespace-pre-wrap">{p.notes}</dd></>)}
        </dl>
      )}
      {!initial && <CardText>Mientras no se acepte, sigue valiendo lo acordado antes.</CardText>}
      {error && <Notice tone="error">{error.message}</Notice>}
      {a.my_action === 'respond' && (
        <>
          <Field label="Comentario (opcional)" maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
          <div className="flex gap-2">
            <Button loading={respond.isPending} onClick={() => answer(true)}>Aceptar</Button>
            <Button variant="outline" loading={respond.isPending} onClick={() => answer(false)}>Rechazar</Button>
          </div>
        </>
      )}
      {mine && (
        <div className="flex flex-wrap items-center gap-2">
          <CardText>Esperando a {name(a.debtor_owner_id === lookups.myOwner?.id ? a.creditor_owner_id : a.debtor_owner_id, lookups)}.</CardText>
          <Button size="sm" variant="ghost" loading={withdraw.isPending} onClick={takeBack}>Retirar propuesta</Button>
        </div>
      )}
    </Card>
  )
}

function PayAgreementForm({ agreement: a, lookups, onDone }: { agreement: AgreementDetail; lookups: Lookups; onDone: () => void }) {
  const pay = useOperation<Record<string, unknown>, { confirmation: string }>('pay_agreement')
  const accounts = usableAccounts(lookups.accounts)
  const fromOptions = accounts.filter((x) => x.owner_id === a.debtor_owner_id && PAYER_KINDS.includes(x.kind))
  const toOptions = accounts.filter((x) => x.owner_id === a.creditor_owner_id && RECEIVER_KINDS.includes(x.kind))
  const suggested = a.next_installment ? a.next_installment.pending_amount : a.remaining
  const [from, setFrom] = useState(fromOptions[0]?.id ?? '')
  const [to, setTo] = useState(toOptions[0]?.id ?? '')
  const [amount, setAmount] = useState(String(suggested))
  const [date, setDate] = useState(todayMx())
  const [errors, setErrors] = useState<Record<string, string>>({})
  const iAmReceiver = a.creditor_owner_id === lookups.myOwner?.id

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!from) next.from = 'Elige de qué cuenta salió.'
    if (!to) next.to = 'Elige a qué cuenta llegó.'
    if (value === null) next.amount = 'Escribe cuánto se pagó.'
    if (!date) next.date = 'Elige la fecha.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await pay.mutateAsync({ p_agreement_id: a.id, p_operation_date: date, p_account_id: from, p_to_account_id: to, p_amount: value, p_description: null })
      toast.success(iAmReceiver ? 'Pago registrado y confirmado' : `Pago registrado. ${name(a.creditor_owner_id, lookups)} lo confirmará.`)
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Registrar pago">
        <h2 className="text-lg font-semibold">Registrar pago</h2>
        {pay.error && <Notice tone="error">{pay.error.message}</Notice>}
        <SelectField label={`¿De qué cuenta ${whose(a.debtor_owner_id, lookups)} salió?`} value={from} onChange={(e) => setFrom(e.target.value)} error={errors.from}>
          <option value="">Elige…</option>
          {fromOptions.map((x) => <option key={x.id} value={x.id}>{x.name}</option>)}
        </SelectField>
        <SelectField label={`¿A qué cuenta ${whose(a.creditor_owner_id, lookups)} llegó?`} value={to} onChange={(e) => setTo(e.target.value)} error={errors.to}>
          <option value="">Elige…</option>
          {toOptions.map((x) => <option key={x.id} value={x.id}>{x.name}</option>)}
        </SelectField>
        <Field label="Importe" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount}
          hint={`Falta ${formatMoney(a.remaining)} del acuerdo.`} />
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
        <CardText>{iAmReceiver ? 'Como tú lo recibes, queda confirmado.' : 'Cuenta desde ahora; quien lo recibe lo confirmará.'}</CardText>
        <div className="flex gap-2">
          <Button type="submit" loading={pay.isPending}>Guardar pago</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function ChangeForm({ agreement: a, onDone }: { agreement: AgreementDetail; onDone: () => void }) {
  const change = useOperation<Record<string, unknown>, { version: number }>('propose_agreement_change')
  const [values, setValues] = useState<TermsValues>(termsFrom(a.terms))
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const { errors: next, args } = termsArgs(values)
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      await change.mutateAsync({ p_agreement_id: a.id, p_expected_version: a.version, ...args })
      toast.success('Cambio propuesto')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Proponer cambio">
        <h2 className="text-lg font-semibold">Proponer cambio</h2>
        <CardText>La otra persona tiene que aceptarlo. Mientras tanto, sigue valiendo lo acordado. Si ya hubo pagos, las fechas nuevas cubren lo que falta.</CardText>
        {change.error && <Notice tone="error">{termsError(change.error.code, change.error.detail, change.error.message)}</Notice>}
        <TermsFields values={values} onChange={setValues} errors={errors} />
        <div className="flex gap-2">
          <Button type="submit" loading={change.isPending}>Enviar propuesta</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function CancelForm({ agreement: a, lookups, onDone }: { agreement: AgreementDetail; lookups: Lookups; onDone: () => void }) {
  const cancel = useOperation<Record<string, unknown>, { version: number }>('propose_agreement_cancel')
  const [note, setNote] = useState('')
  const other = a.debtor_owner_id === lookups.myOwner?.id ? a.creditor_owner_id : a.debtor_owner_id
  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    try {
      await cancel.mutateAsync({ p_agreement_id: a.id, p_expected_version: a.version, p_note: note.trim() || null })
      toast.success('Propuesta de cancelar enviada')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Proponer cancelar">
        <h2 className="text-lg font-semibold">Proponer cancelar</h2>
        <CardText>
          Se cancela solo si {name(other, lookups)} acepta. Cancelar no borra los pagos ni mueve dinero: el saldo entre ustedes
          sigue como está en sus cuentas.
        </CardText>
        {cancel.error && <Notice tone="error">{cancel.error.message}</Notice>}
        <Field label="¿Por qué? (opcional)" maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
        <div className="flex gap-2">
          <Button type="submit" variant="outline" loading={cancel.isPending}>Enviar propuesta</Button>
          <Button type="button" variant="ghost" onClick={onDone}>No cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

// Perdonar lo que falta (D40): cuenta como apoyo de quien cobra a quien
// debía, solo en sus vistas personales. Solo quien cobra lo hace.
function ForgiveForm({ agreement: a, lookups, onDone }: { agreement: AgreementDetail; lookups: Lookups; onDone: () => void }) {
  const forgive = useOperation<Record<string, unknown>, { forgiven: number }>('forgive_agreement')
  const [note, setNote] = useState('')
  const debtor = name(a.debtor_owner_id, lookups)
  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    try {
      await forgive.mutateAsync({ p_agreement_id: a.id, p_expected_version: a.version, p_note: note.trim() || null })
      toast.success('Listo: lo que faltaba quedó perdonado')
      onDone()
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Perdonar lo que falta">
        <h2 className="text-lg font-semibold">Perdonar lo que falta</h2>
        <CardText>
          {debtor} ya no te deberá {formatMoney(a.remaining)}: el saldo entre ustedes baja por ese importe y el acuerdo queda cumplido.
          Cuenta como un apoyo: gasto "Apoyo dado" para ti e ingreso "Apoyo recibido" para {debtor}, solo en sus vistas personales
          (no en "Juntos"). No mueve dinero de ninguna cuenta. Lo puedes anular después desde el movimiento.
        </CardText>
        {forgive.error && <Notice tone="error">{forgive.error.message}</Notice>}
        <Field label="Nota (opcional)" maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
        <div className="flex gap-2">
          <Button type="submit" loading={forgive.isPending}>Perdonar {formatMoney(a.remaining)}</Button>
          <Button type="button" variant="ghost" onClick={onDone}>No</Button>
        </div>
      </form>
    </Card>
  )
}

function InstallmentsSection({ agreement: a }: { agreement: AgreementDetail }) {
  return (
    <section className="space-y-2">
      <h2 className="px-1 text-lg font-semibold">Fechas de pago</h2>
      <ol className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white" data-testid="fechas-acuerdo">
        {a.installments.map((i) => (
          <li key={i.seq} className="flex items-center justify-between gap-3 px-4 py-2 text-sm">
            <span className="capitalize">
              {formatShortDay(i.due_date)}
              {i.is_overdue && <span className="ml-1 font-medium normal-case text-red-700">· vencido</span>}
            </span>
            <span className="text-right tabular-nums">
              {i.status === 'confirmed' ? <span className="text-emerald-700">Pagado {formatMoney(i.expected_amount)}</span>
                : i.status === 'partial' ? <>Faltan {formatMoney(i.pending_amount)} <span className="text-slate-500">de {formatMoney(i.expected_amount)}</span></>
                  : formatMoney(i.expected_amount)}
            </span>
          </li>
        ))}
      </ol>
      <p className="px-1 text-xs text-slate-500">Lo pagado se aplica a las fechas en orden.</p>
    </section>
  )
}

function PaymentsSection({ agreement: a, lookups }: { agreement: AgreementDetail; lookups: Lookups }) {
  const iAmReceiver = a.creditor_owner_id === lookups.myOwner?.id
  return (
    <section className="space-y-2">
      <h2 className="px-1 text-lg font-semibold">Pagos</h2>
      {a.payments.length === 0 ? (
        <Card><CardText>Todavía no hay pagos de este acuerdo.</CardText></Card>
      ) : (
        <ul className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white" data-testid="pagos-acuerdo">
          {a.payments.map((p) => <PaymentRow key={p.transaction_id} payment={p} lookups={lookups} canConfirm={iAmReceiver} />)}
        </ul>
      )}
    </section>
  )
}

function PaymentRow({ payment: p, lookups, canConfirm }: { payment: AgreementPayment; lookups: Lookups; canConfirm: boolean }) {
  const confirm = useOperation<Record<string, unknown>, { confirmation: string }>('confirm_agreement_payment')
  const [disputing, setDisputing] = useState(false)
  const [note, setNote] = useState('')
  const answer = async (ok: boolean) => {
    try {
      await confirm.mutateAsync({ p_transaction_id: p.transaction_id, p_expected_version: p.version, p_confirm: ok, p_note: note.trim() || null })
      toast.success(ok ? 'Pago confirmado' : 'Marcado como no reconocido')
      setDisputing(false)
    } catch {
      /* el error se muestra en la fila */
    }
  }
  const void_ = p.status === 'void'
  return (
    <li className="px-4 py-3">
      <div className="flex items-center justify-between gap-3">
        <div className="min-w-0">
          <Link to={`/movimientos/${p.transaction_id}`} className={cn('font-medium hover:underline', void_ && 'text-slate-400 line-through')}>
            {formatDay(p.operation_date)}
          </Link>
          <p className="text-sm text-slate-500">
            {p.type === 'forgiveness' ? 'Lo que faltaba, perdonado' : <>Registró {memberLabel(p.recorded_by, lookups)}</>}
            {void_ ? ' · anulado' : p.confirmation && (
              <span className={cn(p.confirmation === 'disputed' && 'font-medium text-red-700', p.confirmation === 'pending' && 'text-amber-800')}>
                {' · '}{CONFIRMATION_LABEL[p.confirmation]}
              </span>
            )}
          </p>
          {p.confirmation === 'disputed' && p.confirmation_note && <p className="text-sm text-slate-600">“{p.confirmation_note}”</p>}
        </div>
        <span className={cn('tabular-nums font-semibold', void_ && 'text-slate-400 line-through')}>{formatMoney(p.amount)}</span>
      </div>
      {canConfirm && !void_ && p.confirmation !== 'confirmed' && (
        <div className="mt-2 space-y-2">
          {confirm.error && <Notice tone="error">{confirm.error.message}</Notice>}
          {disputing && <Field label="¿Qué no cuadra? (opcional)" maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />}
          <div className="flex flex-wrap gap-2">
            {!disputing && <Button size="sm" loading={confirm.isPending} onClick={() => answer(true)}>Sí, lo recibí</Button>}
            {!disputing && p.confirmation === 'pending' && <Button size="sm" variant="outline" onClick={() => setDisputing(true)}>No lo reconozco</Button>}
            {disputing && <Button size="sm" variant="outline" loading={confirm.isPending} onClick={() => answer(false)}>Enviar</Button>}
            {disputing && <Button size="sm" variant="ghost" onClick={() => setDisputing(false)}>Cancelar</Button>}
          </div>
        </div>
      )}
    </li>
  )
}

function eventText(e: AgreementEvent, lookups: Lookups): string {
  const mine = lookups.owners.some((o) => o.id === lookups.myOwner?.id && o.member_id === e.actor_member_id)
  const who = memberLabel(e.actor_member_id, lookups)
  // "Propusiste…" si fuiste tú; "Ana propuso…" si fue la otra persona.
  const say = (third: string, second: string) => (mine ? second.charAt(0).toUpperCase() + second.slice(1) : `${who} ${third}`)
  const cancel = e.change_kind === 'cancel'
  const version = e.version_no ?? 1
  switch (e.event_type) {
    case 'proposed':
      return cancel ? say('propuso cancelar', 'propusiste cancelar')
        : version > 1 ? say(`propuso un cambio (versión ${version})`, `propusiste un cambio (versión ${version})`)
          : say('propuso el acuerdo', 'propusiste el acuerdo')
    case 'accepted':
      return cancel ? say('aceptó cancelar', 'aceptaste cancelar')
        : version > 1 ? say(`aceptó la versión ${version}`, `aceptaste la versión ${version}`)
          : say('aceptó el acuerdo', 'aceptaste el acuerdo')
    case 'rejected': return cancel ? say('no aceptó cancelar', 'no aceptaste cancelar') : say(`rechazó la versión ${version}`, `rechazaste la versión ${version}`)
    case 'withdrawn': return say('retiró su propuesta', 'retiraste tu propuesta')
    case 'payment_confirmed': return say('confirmó un pago', 'confirmaste un pago')
    case 'payment_disputed': return say('no reconoció un pago', 'no reconociste un pago')
  }
}

function HistorySection({ agreement: a, lookups }: { agreement: AgreementDetail; lookups: Lookups }) {
  return (
    <details className="rounded-2xl border border-slate-200 bg-white p-4">
      <summary className="cursor-pointer font-semibold">Historial</summary>
      <ol className="mt-3 space-y-2 text-sm" data-testid="historial-acuerdo">
        {a.events.map((e) => (
          <li key={e.id}>
            <p>{eventText(e, lookups)}</p>
            <p className="text-xs text-slate-500">
              {new Date(e.created_at).toLocaleString('es-MX', { timeZone: 'America/Mexico_City', dateStyle: 'medium', timeStyle: 'short' })}
              {e.note && ` · “${e.note}”`}
            </p>
          </li>
        ))}
      </ol>
    </details>
  )
}
