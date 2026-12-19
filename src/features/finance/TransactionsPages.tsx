import { History, Pencil, Plus, Repeat, Send, Undo2, XCircle } from 'lucide-react'
import { useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { SelectField } from '@/components/ui/select'
import { formatDay, formatShortDay, todayMx } from '@/lib/dates'
import { absText, formatMoney, parseAmountInput } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { formatDateTime } from '@/lib/utils'
import {
  type CaptureKind,
  canEditTransaction,
  type Proposal,
  type Transaction,
  TYPE_LABEL,
  useHistory,
  useMemberNames,
  useProposals,
  useTransaction,
  useTransactions,
} from './data'
import { AttachmentsSection } from './AttachmentsSection'
import { useDebtsOverview } from './debts'
import { isReconciled, useReconciledUntil } from './reconciliation'
import { TransactionForm } from './TransactionForm'
import { accountLabel, Loading, ownerLabel, PageHeader, sortOwners, TransactionList, useLookups } from './ui'
import { useTransactionTrip } from './pantry'

// ---------------------------------------------------------------------
// Captura rápida
// ---------------------------------------------------------------------

export function CapturePage() {
  const [params] = useSearchParams()
  const initial = (params.get('tipo') as CaptureKind | null) ?? 'expense'
  const lookups = useLookups()
  const hasAccounts = lookups.accounts.some((a) => a.kind !== 'owner_balance' && !a.archived_at)

  if (lookups.loading) return <Loading />

  return (
    <div className="space-y-6">
      <PageHeader title="Registrar" />
      {!hasAccounts ? (
        <Notice>
          Primero da de alta al menos una cuenta (efectivo, débito o tarjeta).{' '}
          <Link to="/cuentas/nueva" className="font-medium underline">Crear cuenta</Link>
        </Notice>
      ) : (
        <Card>
          <TransactionForm mode="create" initialKind={initial} initialToAccountId={params.get('hacia') ?? undefined} />
        </Card>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------
// Lista de movimientos
// ---------------------------------------------------------------------

const PAGE = 50

export function TransactionsPage() {
  const lookups = useLookups()
  const [ownerId, setOwnerId] = useState('')
  const [accountId, setAccountId] = useState('')
  const [categoryId, setCategoryId] = useState('')
  const [includeVoid, setIncludeVoid] = useState(false)
  const [limit, setLimit] = useState(PAGE)
  const query = useTransactions({ ownerId: ownerId || undefined, accountId: accountId || undefined, categoryId: categoryId || undefined, includeVoid, limit })
  const proposals = useProposals()
  const { memberId } = useMembership()

  if (lookups.loading) return <Loading />
  const pendingForMe = (proposals.data ?? []).filter((p) => p.status === 'pending' && p.proposed_by !== memberId)

  return (
    <div className="space-y-6">
      <PageHeader
        title="Movimientos"
        action={<Link to="/registrar"><Button size="sm"><Plus className="h-4 w-4" aria-hidden /> Registrar</Button></Link>}
      />

      {pendingForMe.length > 0 && (
        <Notice>
          Tienes {pendingForMe.length === 1 ? 'una propuesta de corrección' : `${pendingForMe.length} propuestas de corrección`} por revisar.{' '}
          <Link to={`/movimientos/${pendingForMe[0]!.transaction_id}`} className="font-medium underline">Revisar</Link>
        </Notice>
      )}

      <details className="rounded-2xl border border-slate-200 bg-white p-4">
        <summary className="cursor-pointer font-medium">Filtros</summary>
        <div className="mt-4 grid gap-4 sm:grid-cols-3">
          <SelectField label="Persona" value={ownerId} onChange={(e) => { setOwnerId(e.target.value); setLimit(PAGE) }}>
            <option value="">Todas</option>
            {sortOwners(lookups.owners, lookups.myOwner?.id).map((o) => (
              <option key={o.id} value={o.id}>{o.kind === 'shared' ? 'Ahorro común' : ownerLabel(o, lookups.myOwner?.id)}</option>
            ))}
          </SelectField>
          <SelectField label="Cuenta" value={accountId} onChange={(e) => { setAccountId(e.target.value); setLimit(PAGE) }}>
            <option value="">Todas</option>
            {lookups.accounts.filter((a) => a.kind !== 'owner_balance' && lookups.ownerById.get(a.owner_id)?.kind !== 'fund').map((a) => (
              <option key={a.id} value={a.id}>{accountLabel(a, lookups.ownerById)}</option>
            ))}
          </SelectField>
          <SelectField label="Categoría" value={categoryId} onChange={(e) => { setCategoryId(e.target.value); setLimit(PAGE) }}>
            <option value="">Todas</option>
            {lookups.categories.filter((c) => c.kind === 'income' || c.kind === 'expense').map((c) => (
              <option key={c.id} value={c.id}>{c.name}</option>
            ))}
          </SelectField>
        </div>
        <label className="mt-4 flex items-center gap-2 text-sm">
          <input type="checkbox" className="h-4 w-4" checked={includeVoid} onChange={(e) => setIncludeVoid(e.target.checked)} />
          Mostrar movimientos anulados
        </label>
      </details>

      {query.isPending ? (
        <Loading />
      ) : query.error ? (
        <Notice tone="error">{query.error.message}</Notice>
      ) : query.data.length === 0 ? (
        <Card className="space-y-2">
          <CardTitle>Sin movimientos</CardTitle>
          <CardText>Cuando registres un gasto, ingreso o transferencia, aparecerá aquí.</CardText>
        </Card>
      ) : (
        <>
          <TransactionList items={query.data} lookups={lookups} />
          {query.data.length >= limit && (
            <Button variant="outline" className="w-full" onClick={() => setLimit((l) => l + PAGE)}>Ver más</Button>
          )}
        </>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------
// Detalle de un movimiento: datos, editar/anular o proponer, historial
// ---------------------------------------------------------------------

export function TransactionDetailPage() {
  const { id = '' } = useParams()
  const navigate = useNavigate()
  const { memberId } = useMembership()
  const lookups = useLookups()
  const query = useTransaction(id)
  const names = useMemberNames()
  const proposals = useProposals()
  const reconciled = useReconciledUntil()
  const [mode, setMode] = useState<'view' | 'edit' | 'propose' | 'void' | 'replace' | 'refund'>('view')

  if (lookups.loading || query.isPending) return <Loading />
  if (query.error) return <Notice tone="error">{query.error.message}</Notice>
  if (!query.data) return <Notice tone="error">No encontramos este movimiento.</Notice>

  const { tx, entries } = query.data
  const canEdit = canEditTransaction(tx, entries, lookups.owners, memberId)
  const category = tx.category_id ? lookups.categoryById.get(tx.category_id) : undefined
  const from = lookups.accountById.get(tx.account_id)
  const to = tx.to_account_id ? lookups.accountById.get(tx.to_account_id) : undefined
  const pending = (proposals.data ?? []).find((p) => p.transaction_id === tx.id && p.status === 'pending')
  const who = (memberIdValue: string) => names.data?.get(memberIdValue) ?? 'Integrante'
  const isAdjustment = tx.type === 'adjustment'
  const locked = isReconciled(reconciled.data, tx.account_id, tx.operation_date)
    || isReconciled(reconciled.data, tx.to_account_id, tx.operation_date)
  const canReplace = locked && !isAdjustment && !tx.installment_plan_id && !tx.closes_plan_id
  // Devolución y perdón no se editan: se anulan y se registran de nuevo (3C).
  const fixed = tx.type === 'refund' || tx.type === 'forgiveness'
  const canRefund = canEdit && tx.type === 'expense' && !tx.debt_id

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">{TYPE_LABEL[tx.type]}{category ? ` · ${category.name}` : ''}</p>
        <h1 className={tx.status === 'void' ? 'text-2xl font-semibold line-through' : 'text-2xl font-semibold'}>
          {tx.description || category?.name || TYPE_LABEL[tx.type]}
        </h1>
        <p className="mt-2 text-3xl font-bold tabular-nums">
          {formatMoney(tx.type === 'opening_balance' ? absText(String(tx.amount)) : tx.amount)}
        </p>
        <dl className="mt-3 grid grid-cols-[auto_1fr] gap-x-4 gap-y-1 text-sm">
          <dt className="text-slate-500">Fecha</dt><dd className="capitalize">{formatDay(tx.operation_date)}</dd>
          <dt className="text-slate-500">{to ? 'Desde' : 'Cuenta'}</dt><dd>{accountLabel(from, lookups.ownerById)}</dd>
          {to && (<><dt className="text-slate-500">Hacia</dt><dd>{accountLabel(to, lookups.ownerById)}</dd></>)}
          <dt className="text-slate-500">Registró</dt><dd>{who(tx.recorded_by)} · {formatDateTime(tx.recorded_at)}</dd>
          {tx.notes && (<><dt className="text-slate-500">Notas</dt><dd className="whitespace-pre-wrap">{tx.notes}</dd></>)}
        </dl>
        {tx.status === 'void' && (
          <Notice tone="info">Anulado{tx.void_reason ? `: ${tx.void_reason}` : ''}. Ya no cuenta en los saldos, pero queda en el historial.</Notice>
        )}
        {tx.debt_id && <DebtLink debtId={tx.debt_id} isInterest={tx.type === 'expense'} />}
        {tx.agreement_id && (
          <p className="mt-2 text-sm">
            {tx.type === 'forgiveness' ? 'Lo que faltaba de un acuerdo entre ustedes, perdonado. Cuenta como apoyo.' : 'Pago de un acuerdo entre ustedes.'}{' '}
            <Link to={`/acuerdos/${tx.agreement_id}`} className="font-medium text-brand-700">Ver el acuerdo</Link>
          </p>
        )}
        {tx.tanda_id && (
          <p className="mt-2 text-sm">
            Movimiento de una tanda: no es gasto ni ingreso. Se anula desde la tanda.{' '}
            <Link to={`/tandas/${tx.tanda_id}`} className="font-medium text-brand-700">Ver la tanda</Link>
          </p>
        )}
        {tx.tanda_share_id && (
          <p className="mt-2 text-sm">
            {tx.type === 'tanda_share_loss'
              ? 'Lo que la tanda ya no te va a entregar: cuenta como gasto. Se anula desde la tanda.'
              : 'Movimiento de una tanda en la que participas: no es gasto ni ingreso. Se anula desde la tanda.'}{' '}
            <Link to={`/tandas/ajenas/${tx.tanda_share_id}`} className="font-medium text-brand-700">Ver la tanda</Link>
          </p>
        )}
        {tx.refund_of_transaction_id && (
          <p className="mt-2 text-sm">
            Devolución de una compra: baja el gasto de su categoría, no cuenta como ingreso.{' '}
            <Link to={`/movimientos/${tx.refund_of_transaction_id}`} className="font-medium text-brand-700">Ver la compra</Link>
          </p>
        )}
        {tx.type === 'card_payment' && tx.closes_plan_id && (
          <p className="mt-2 text-sm">Adelanto de una compra a meses: baja lo que falta de esa compra, no paga el corte.</p>
        )}
        {tx.type === 'expense' && <TripLink txId={tx.id} />}
        {tx.replaces_transaction_id && (
          <p className="mt-2 text-sm">
            Corrige un movimiento anulado. <Link to={`/movimientos/${tx.replaces_transaction_id}`} className="font-medium text-brand-700">Ver el original</Link>
          </p>
        )}
        {isAdjustment && tx.status === 'posted' && (
          <Notice>Ajuste por conciliación: cuadra la app con el banco. No cuenta como gasto ni ingreso; se quita deshaciendo la conciliación de la cuenta.</Notice>
        )}
        {locked && tx.status === 'posted' && !isAdjustment && (
          <p className="mt-2 text-sm text-slate-600">Conciliado: el importe, la fecha y la cuenta ya no se editan.</p>
        )}
      </div>

      {pending && <ProposalCard proposal={pending} tx={tx} canResolve={canEdit && pending.proposed_by !== memberId} who={who} />}

      {tx.status === 'posted' && mode === 'view' && !isAdjustment && !tx.tanda_id && !tx.tanda_share_id && (
        <div className="flex flex-wrap gap-2">
          {canEdit ? (
            <>
              {!fixed && (
                <Button variant="outline" size="sm" onClick={() => setMode('edit')}><Pencil className="h-4 w-4" aria-hidden /> Editar</Button>
              )}
              {canRefund && (
                <Button variant="outline" size="sm" onClick={() => setMode('refund')}><Undo2 className="h-4 w-4" aria-hidden /> Registrar devolución</Button>
              )}
              {canReplace && (
                <Button variant="outline" size="sm" onClick={() => setMode('replace')}><Repeat className="h-4 w-4" aria-hidden /> Anular y reemplazar</Button>
              )}
              <Button variant="ghost" size="sm" onClick={() => setMode('void')}><XCircle className="h-4 w-4" aria-hidden /> Anular</Button>
            </>
          ) : (
            !pending && (
              <Button variant="outline" size="sm" onClick={() => setMode('propose')}><Send className="h-4 w-4" aria-hidden /> Proponer corrección</Button>
            )
          )}
        </div>
      )}

      {mode === 'edit' && (
        <Card><CardTitle className="mb-4">Editar movimiento</CardTitle><TransactionForm mode="edit" tx={tx} lockedByReconciliation={locked} onDone={() => setMode('view')} /></Card>
      )}
      {mode === 'replace' && (
        <Card>
          <CardTitle className="mb-4">Anular y reemplazar</CardTitle>
          <TransactionForm mode="replace" tx={tx} onReplaced={(newId) => navigate(`/movimientos/${newId}`, { replace: true })} onDone={() => setMode('view')} />
        </Card>
      )}
      {mode === 'propose' && (
        <Card className="space-y-4">
          <CardTitle>Proponer corrección</CardTitle>
          <CardText>Lo registró {who(tx.recorded_by)}. Le llegará tu propuesta y decidirá si la acepta.</CardText>
          <ProposeVoid tx={tx} onDone={() => setMode('view')} />
          <TransactionForm mode="propose" tx={tx} lockedByReconciliation={locked} onDone={() => setMode('view')} />
        </Card>
      )}
      {mode === 'refund' && <RefundForm tx={tx} onDone={(newId) => (newId ? navigate(`/movimientos/${newId}`) : setMode('view'))} />}
      {mode === 'void' && <VoidForm tx={tx} onDone={(voided) => (voided ? navigate(-1) : setMode('view'))} />}

      <AttachmentsSection tx={tx} canEdit={canEdit} />

      <TransactionHistory tx={tx} who={who} />
    </div>
  )
}

// Devolución o cancelación de una compra (D38, D39): un movimiento nuevo
// con su fecha. Si la compra es a meses, el banco dice cuántas
// mensualidades quedan (D37).
function RefundForm({ tx, onDone }: { tx: Transaction; onDone: (newId: string | null) => void }) {
  const refund = useOperation<Record<string, unknown>, { id: string }>('record_refund')
  const [date, setDate] = useState(todayMx())
  const [amount, setAmount] = useState(String(tx.amount))
  const [remaining, setRemaining] = useState('')
  const [description, setDescription] = useState('')
  const [errors, setErrors] = useState<Record<string, string>>({})
  const isMsi = Boolean(tx.installment_plan_id)

  const submit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseAmountInput(amount)
    if (!value) next.amount = 'Escribe cuánto te devolvieron.'
    if (!date) next.date = 'Elige la fecha.'
    const count = remaining.trim() === '' ? null : Number(remaining)
    if (count !== null && (!Number.isInteger(count) || count < 1 || count > 60)) next.remaining = 'Entre 1 y 60.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      const result = await refund.mutateAsync({
        p_transaction_id: tx.id,
        p_operation_date: date,
        p_amount: value,
        p_remaining_installments: count,
        p_description: description.trim() || null,
      })
      toast.success('Devolución registrada')
      onDone(result.result?.id ?? null)
    } catch {
      /* se muestra abajo */
    }
  }

  return (
    <Card>
      <form onSubmit={submit} className="space-y-3" noValidate>
        <CardTitle>Registrar devolución</CardTitle>
        <CardText>
          El dinero regresa a la misma cuenta o tarjeta y baja el gasto de esta categoría en el mes de la devolución. La compra no se cambia.
        </CardText>
        {refund.error && <Notice tone="error">{refund.error.message}</Notice>}
        <div className="grid grid-cols-2 gap-3">
          <Field label="Fecha" type="date" max={todayMx()} min={tx.operation_date} value={date} onChange={(e) => setDate(e.target.value)} error={errors.date} />
          <Field label="Importe devuelto" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount} />
        </div>
        {isMsi && (
          <Field
            label="Mensualidades que quedan según el banco"
            hint="Si devolviste solo una parte. Déjalo vacío si ya no queda nada por pagar."
            inputMode="numeric"
            maxLength={2}
            value={remaining}
            onChange={(e) => setRemaining(e.target.value)}
            error={errors.remaining}
          />
        )}
        <Field label="Descripción (opcional)" maxLength={120} placeholder="Ej. Devolución en tienda" value={description} onChange={(e) => setDescription(e.target.value)} />
        <div className="flex gap-2">
          <Button type="submit" size="sm" loading={refund.isPending}>Registrar devolución</Button>
          <Button type="button" size="sm" variant="ghost" onClick={() => onDone(null)}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function VoidForm({ tx, onDone }: { tx: Transaction; onDone: (voided: boolean) => void }) {
  const voidTx = useOperation<Record<string, unknown>, unknown>('void_transaction')
  const [reason, setReason] = useState('')
  const submit = async () => {
    try {
      await voidTx.mutateAsync({ p_transaction_id: tx.id, p_expected_version: tx.version, p_reason: reason.trim() || null })
      toast.success('Movimiento anulado')
      onDone(true)
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card className="space-y-4">
      <CardTitle>¿Anular este movimiento?</CardTitle>
      <CardText>Deja de contar en los saldos. No se borra: queda en el historial como anulado.</CardText>
      {voidTx.error && <Notice tone="error">{voidTx.error.message}</Notice>}
      <Field label="Motivo (opcional)" maxLength={200} value={reason} onChange={(e) => setReason(e.target.value)} />
      <div className="flex gap-2">
        <Button variant="destructive" loading={voidTx.isPending} onClick={submit}>Anular</Button>
        <Button variant="ghost" onClick={() => onDone(false)}>Cancelar</Button>
      </div>
    </Card>
  )
}

function ProposeVoid({ tx, onDone }: { tx: Transaction; onDone: () => void }) {
  const propose = useOperation<Record<string, unknown>, unknown>('propose_correction')
  const submit = async () => {
    try {
      await propose.mutateAsync({ p_transaction_id: tx.id, p_action: 'void', p_message: 'Propongo anularlo' })
      toast.success('Propuesta enviada')
      onDone()
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  return (
    <Button variant="ghost" size="sm" loading={propose.isPending} onClick={submit}>
      <XCircle className="h-4 w-4" aria-hidden /> Proponer que se anule
    </Button>
  )
}

function ProposalCard({ proposal, tx, canResolve, who }: { proposal: Proposal; tx: Transaction; canResolve: boolean; who: (id: string) => string }) {
  const { memberId } = useMembership()
  const lookups = useLookups()
  const resolve = useOperation<Record<string, unknown>, unknown>('resolve_correction')
  const cancel = useOperation<Record<string, unknown>, unknown>('cancel_correction')
  const p = proposal.proposed

  const changes: string[] = []
  if (proposal.action === 'edit') {
    if (p.amount != null && formatMoney(String(p.amount)) !== formatMoney(tx.type === 'opening_balance' ? absText(String(tx.amount)) : tx.amount)) {
      changes.push(`Importe: ${formatMoney(String(p.amount))}`)
    }
    if (p.operation_date && p.operation_date !== tx.operation_date) changes.push(`Fecha: ${formatDay(String(p.operation_date))}`)
    if (p.category_id && p.category_id !== tx.category_id) changes.push(`Categoría: ${lookups.categoryById.get(String(p.category_id))?.name ?? '—'}`)
    if (p.account_id && p.account_id !== tx.account_id) changes.push(`Cuenta: ${accountLabel(lookups.accountById.get(String(p.account_id)), lookups.ownerById)}`)
    if (p.to_account_id && p.to_account_id !== tx.to_account_id) changes.push(`Hacia: ${accountLabel(lookups.accountById.get(String(p.to_account_id)), lookups.ownerById)}`)
    if ((p.description ?? '') !== (tx.description ?? '')) changes.push(`Descripción: ${p.description || '(sin descripción)'}`)
  }

  const act = async (accept: boolean) => {
    try {
      await resolve.mutateAsync({ p_proposal_id: proposal.id, p_accept: accept })
      toast.success(accept ? 'Corrección aplicada' : 'Propuesta rechazada')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }

  return (
    <Card className="space-y-3 border-amber-300 bg-amber-50">
      <CardTitle>Propuesta de {who(proposal.proposed_by)}</CardTitle>
      <CardText>{proposal.action === 'void' ? 'Propone anular este movimiento.' : 'Propone estos cambios:'}</CardText>
      {changes.length > 0 && <ul className="list-disc pl-5 text-sm">{changes.map((c) => <li key={c}>{c}</li>)}</ul>}
      {proposal.message && <p className="text-sm italic">“{proposal.message}”</p>}
      {(resolve.error || cancel.error) && <Notice tone="error">{(resolve.error ?? cancel.error)!.message}</Notice>}
      {canResolve && (
        <div className="flex gap-2">
          <Button size="sm" loading={resolve.isPending} onClick={() => act(true)}>Aceptar</Button>
          <Button size="sm" variant="ghost" onClick={() => act(false)}>Rechazar</Button>
        </div>
      )}
      {proposal.proposed_by === memberId && (
        <Button size="sm" variant="ghost" loading={cancel.isPending}
          onClick={() => cancel.mutateAsync({ p_proposal_id: proposal.id }).then(() => toast.success('Propuesta retirada')).catch(() => undefined)}>
          Retirar mi propuesta
        </Button>
      )}
    </Card>
  )
}

const FIELD_LABEL: Record<string, string> = {
  amount: 'importe',
  operation_date: 'fecha',
  account_id: 'cuenta',
  to_account_id: 'cuenta destino',
  category_id: 'categoría',
  description: 'descripción',
  notes: 'notas',
  status: 'estado',
}

function TransactionHistory({ tx, who }: { tx: Transaction; who: (id: string) => string }) {
  const history = useHistory('transactions', tx.id)
  if (history.isPending || !history.data || history.data.length === 0) return null
  return (
    <section className="space-y-2">
      <h2 className="flex items-center gap-2 text-lg font-semibold"><History className="h-5 w-5" aria-hidden /> Historial</h2>
      <ol className="space-y-2 text-sm">
        {history.data.map((row) => {
          const changed = row.action === 'update' && row.old_values && row.new_values
            ? Object.keys(FIELD_LABEL).filter((k) => JSON.stringify(row.old_values![k]) !== JSON.stringify(row.new_values![k])).map((k) => FIELD_LABEL[k])
            : []
          const verb = row.action === 'insert' ? 'Registró' : row.new_values?.status === 'void' && row.old_values?.status === 'posted' ? 'Anuló' : 'Cambió'
          return (
            <li key={row.id} className="rounded-xl bg-white p-3 ring-1 ring-slate-200">
              <span className="font-medium">{row.actor_member_id ? who(row.actor_member_id) : 'Sistema'}</span>{' '}
              {verb.toLowerCase()}
              {changed.length > 0 && verb === 'Cambió' ? ` ${changed.join(', ')}` : ''}
              <span className="block text-slate-500">{formatDateTime(row.occurred_at)}</span>
            </li>
          )
        })}
      </ol>
    </section>
  )
}

/** Movimiento que es parte del pago de una deuda (capital o intereses). */
function DebtLink({ debtId, isInterest }: { debtId: string; isInterest: boolean }) {
  const overview = useDebtsOverview()
  const debt = overview.data?.debts.find((d) => d.id === debtId)
  return (
    <p className="mt-2 text-sm">
      {isInterest ? 'Intereses y comisiones' : 'Capital'} de un pago de deuda{debt ? ` (${debt.name})` : ''}.{' '}
      {debt && <Link to={`/deudas/${debt.account_id}`} className="font-medium text-brand-700">Ver la deuda</Link>}
    </p>
  )
}

/** "Visita al súper del 14 dic" si el gasto está enlazado a una visita (6B). */
function TripLink({ txId }: { txId: string }) {
  const link = useTransactionTrip(txId, true)
  if (!link.data) return null
  const trip = link.data.shopping_trips
  return (
    <p className="mt-2 text-sm">
      <Link to={`/despensa/visitas/${link.data.trip_id}`} className="font-medium text-brand-700">
        Visita al súper{trip ? ` del ${formatShortDay(trip.trip_date)}${trip.store ? ` · ${trip.store}` : ''}` : ''}
      </Link>
    </p>
  )
}
