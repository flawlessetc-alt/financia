import { ChevronDown, History, Scale } from 'lucide-react'
import { useState } from 'react'
import { Link } from 'react-router'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { formatDay, todayMx } from '@/lib/dates'
import { formatMoney, parseAmountInput } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { cn, formatDateTime } from '@/lib/utils'
import { type Account, TYPE_LABEL, type TransactionType, useMemberNames } from './data'
import {
  type AccountHistoryRow,
  type Reconciliation,
  RECONCILABLE_KINDS,
  useAccountHistory,
  useReconciliationOverview,
} from './reconciliation'

/** Acepta "-1,234.50" para saldos negativos; el signo se pasa como texto. */
function parseSigned(raw: string): string | null {
  const text = raw.trim()
  const negative = text.startsWith('-')
  const value = parseAmountInput(negative ? text.slice(1) : text, { allowZero: true })
  if (value === null) return null
  return negative && value !== '0.00' ? `-${value}` : value
}

// ---------------------------------------------------------------------
// Conciliación (E.13, D10, D33)
// ---------------------------------------------------------------------

export function ReconciliationSection({ account, canManage }: { account: Account; canManage: boolean }) {
  const [date, setDate] = useState(todayMx())
  const [open, setOpen] = useState(false)
  const applies = RECONCILABLE_KINDS.includes(account.kind) && !account.archived_at
  const overview = useReconciliationOverview(account.id, date, applies)

  if (!applies) return null
  if (overview.isPending) return null
  if (overview.error) return <Notice tone="error">{overview.error.message}</Notice>
  const data = overview.data
  const latest = data.reconciliations.find((r) => r.is_latest)
  const owes = account.kind === 'credit_card' || account.kind === 'loan'

  return (
    <section className="space-y-2">
      <div className="flex items-baseline justify-between">
        <h2 className="flex items-center gap-2 text-lg font-semibold"><Scale className="h-5 w-5" aria-hidden /> Conciliación</h2>
        {canManage && !open && <Button size="sm" variant="outline" onClick={() => setOpen(true)}>Conciliar con el banco</Button>}
      </div>
      {latest ? (
        <Card className="space-y-1" data-testid="ultima-conciliacion">
          <p className="font-medium">Conciliada al {formatDay(latest.statement_date)}</p>
          <p className="text-sm text-slate-600">
            {owes ? 'Debías según el banco' : 'Saldo del banco'}: {formatMoney(latest.bank_balance)}
            {Number(latest.difference) !== 0 ? ` · ajuste de ${formatMoney(latest.difference)}` : ' · cuadró sin ajuste'}
          </p>
          <p className="text-sm text-slate-500">Los movimientos hasta esa fecha ya no se editan: se anulan y se reemplazan.</p>
        </Card>
      ) : (
        <CardText>Compara el saldo de tu banco con el de la app. Si no coinciden, la app registra un ajuste para que cuadren.</CardText>
      )}
      {latest && latest.drift !== null && Number(latest.drift) !== 0 && (
        <Notice>
          Algo cambió en lo ya conciliado: a esa fecha la app difiere {formatMoney(latest.drift)} de lo que decía el banco.
          Revisa los movimientos anulados o reemplazados, o vuelve a conciliar.
        </Notice>
      )}
      {open && (
        <ReconcileForm account={account} owes={owes} date={date} setDate={setDate} balanceAtDate={data.balance_at_date}
          reconciledUntil={data.reconciled_until} onDone={() => { setOpen(false); setDate(todayMx()) }} />
      )}
      {data.reconciliations.length > 0 && (
        <details>
          <summary className="cursor-pointer px-1 text-sm text-slate-600">Conciliaciones anteriores ({data.reconciliations.length})</summary>
          <div className="mt-2 divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {data.reconciliations.map((r) => <ReconciliationRow key={r.id} r={r} owes={owes} canManage={canManage} />)}
          </div>
        </details>
      )}
    </section>
  )
}

function ReconcileForm({ account, owes, date, setDate, balanceAtDate, reconciledUntil, onDone }: {
  account: Account
  owes: boolean
  date: string
  setDate: (value: string) => void
  balanceAtDate: number
  reconciledUntil: string | null
  onDone: () => void
}) {
  const reconcile = useOperation<Record<string, unknown>, { difference: number; adjustment_transaction_id: string | null }>('reconcile_account')
  const [bank, setBank] = useState('')
  const [notes, setNotes] = useState('')
  const [errors, setErrors] = useState<Record<string, string>>({})
  const today = todayMx()

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const next: Record<string, string> = {}
    const value = parseSigned(bank)
    if (!date || date > today) next.date = 'Elige una fecha de hoy o anterior.'
    else if (reconciledUntil && date <= reconciledUntil) next.date = `Ya está conciliada hasta el ${formatDay(reconciledUntil)}: elige una fecha posterior.`
    if (value === null) next.bank = 'Escribe el saldo tal como lo muestra el banco (ej. 1500.50).'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    try {
      const response = await reconcile.mutateAsync({
        p_account_id: account.id, p_statement_date: date, p_bank_balance: value, p_notes: notes.trim() || null,
      })
      const diff = response.result.difference
      toast.success(Number(diff) === 0 ? 'Cuadra: conciliada sin ajustes' : `Conciliada. Se registró un ajuste de ${formatMoney(diff)}`)
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate>
        <CardTitle>Conciliar {account.name}</CardTitle>
        {reconcile.error && <Notice tone="error">{reconcile.error.message}</Notice>}
        <Field label="Fecha del saldo del banco" type="date" max={today} value={date} onChange={(e) => setDate(e.target.value)} error={errors.date}
          hint="Por ejemplo, la fecha de corte de tu estado de cuenta o la de hoy." />
        <p className="text-sm text-slate-600" data-testid="saldo-app">
          Según la app, {owes ? 'debías' : 'tenías'} <span className="font-semibold tabular-nums">{formatMoney(balanceAtDate)}</span> al cierre de ese día.
        </p>
        <Field label={owes ? '¿Cuánto debías según el banco?' : '¿Cuánto dice el banco?'} inputMode="decimal" placeholder="0.00"
          value={bank} onChange={(e) => setBank(e.target.value)} error={errors.bank} />
        <Field label="Nota (opcional)" maxLength={500} value={notes} onChange={(e) => setNotes(e.target.value)} />
        <CardText>Si no coinciden, se registra un ajuste por la diferencia (no cuenta como gasto ni ingreso).</CardText>
        <div className="flex gap-2">
          <Button type="submit" size="sm" loading={reconcile.isPending}>Conciliar</Button>
          <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function ReconciliationRow({ r, owes, canManage }: { r: Reconciliation; owes: boolean; canManage: boolean }) {
  const undo = useOperation<Record<string, unknown>, unknown>('undo_reconciliation')
  const [confirming, setConfirming] = useState(false)
  const onUndo = async () => {
    try {
      await undo.mutateAsync({ p_reconciliation_id: r.id, p_expected_version: r.version })
      toast.success('Conciliación deshecha: los movimientos vuelven a ser editables')
      setConfirming(false)
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  return (
    <div className="space-y-2 px-4 py-3">
      <div className="flex items-center gap-3">
        <div className="min-w-0 flex-1">
          <p className={cn('font-medium', r.status === 'undone' && 'text-slate-400 line-through')}>Al {formatDay(r.statement_date)}</p>
          <p className="text-sm text-slate-500">
            {owes ? 'Debías' : 'Banco'} {formatMoney(r.bank_balance)} · app {formatMoney(r.app_balance)}
            {r.status === 'undone' && ' · deshecha'}
          </p>
        </div>
        {Number(r.difference) !== 0 && r.adjustment_transaction_id && (
          <Link to={`/movimientos/${r.adjustment_transaction_id}`} className="text-sm font-medium text-brand-700">
            Ajuste {formatMoney(r.difference)}
          </Link>
        )}
      </div>
      {canManage && r.is_latest && !confirming && (
        <Button size="sm" variant="ghost" onClick={() => setConfirming(true)}>Deshacer</Button>
      )}
      {confirming && (
        <div className="flex flex-wrap items-center gap-2 text-sm">
          <span>¿Deshacer esta conciliación{r.adjustment_transaction_id ? ' y anular su ajuste' : ''}?</span>
          <Button size="sm" variant="destructive" loading={undo.isPending} onClick={onUndo}>Sí, deshacer</Button>
          <Button size="sm" variant="ghost" onClick={() => setConfirming(false)}>No</Button>
        </div>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------
// Historial por cuenta
// ---------------------------------------------------------------------

const TX_FIELDS: Record<string, string> = {
  amount: 'importe',
  operation_date: 'fecha',
  account_id: 'cuenta',
  to_account_id: 'cuenta destino',
  category_id: 'categoría',
  description: 'descripción',
  notes: 'notas',
}

function changedFields(row: AccountHistoryRow, labels: Record<string, string>): string[] {
  if (!row.old_values || !row.new_values) return []
  return Object.keys(labels)
    .filter((k) => JSON.stringify(row.old_values![k]) !== JSON.stringify(row.new_values![k]))
    .map((k) => labels[k]!)
}

function describe(row: AccountHistoryRow): { text: string; link?: string } {
  const v = (row.new_values ?? row.old_values ?? {}) as Record<string, unknown>
  const o = (row.old_values ?? {}) as Record<string, unknown>
  const str = (x: unknown) => (x == null ? '' : String(x))
  switch (row.table_name) {
    case 'accounts':
      if (row.action === 'insert') return { text: 'creó la cuenta' }
      if (o.archived_at == null && v.archived_at != null) return { text: 'archivó la cuenta' }
      if (o.archived_at != null && v.archived_at == null) return { text: 'reactivó la cuenta' }
      return { text: 'cambió los datos de la cuenta' }
    case 'transactions': {
      const label = str(v.description) || TYPE_LABEL[v.type as TransactionType] || 'movimiento'
      const what = `«${label}» ${formatMoney(str(v.amount))}`
      const link = `/movimientos/${row.record_id}`
      if (row.action === 'insert') return { text: `registró ${what}`, link }
      if (o.status === 'posted' && v.status === 'void') return { text: `anuló ${what}`, link }
      const fields = changedFields(row, TX_FIELDS)
      return { text: `cambió ${fields.length > 0 ? fields.join(', ') : 'datos'} de ${what}`, link }
    }
    case 'account_reconciliations':
      if (row.action === 'insert') return { text: `concilió al ${formatDay(str(v.statement_date))}` }
      if (v.status === 'undone' && o.status === 'active') return { text: `deshizo la conciliación al ${formatDay(str(v.statement_date))}` }
      return { text: 'cambió una conciliación' }
    case 'card_statements':
      if (row.action === 'insert') return { text: `capturó el estado de cuenta del corte ${formatDay(str(v.cutoff_date))}` }
      if (row.action === 'delete') return { text: `quitó el estado de cuenta del corte ${formatDay(str(v.cutoff_date))}` }
      return { text: `corrigió el estado de cuenta del corte ${formatDay(str(v.cutoff_date))}` }
    case 'installment_plans':
      if (row.action === 'insert') return { text: `agregó la compra a meses «${str(v.description)}»` }
      if (v.status === 'cancelled' && o.status !== 'cancelled') return { text: `canceló la compra a meses «${str(v.description)}»` }
      return { text: `cambió la compra a meses «${str(v.description)}»` }
    case 'allocations':
      if (row.action === 'insert') return { text: `apartó «${str(v.title)}» ${formatMoney(str(v.amount))}` }
      if (v.released_at != null && o.released_at == null) return { text: `liberó el apartado «${str(v.title)}»` }
      return { text: `cambió el apartado «${str(v.title)}»` }
    case 'credit_card_details':
      return { text: row.action === 'insert' ? 'configuró las fechas de la tarjeta' : 'cambió las fechas o el límite de la tarjeta' }
    default:
      return { text: 'hizo un cambio' }
  }
}

export function AccountHistorySection({ account }: { account: Account }) {
  const [open, setOpen] = useState(false)
  const history = useAccountHistory(account.id, open)
  const names = useMemberNames()
  const who = (id: string | null) => (id ? names.data?.get(id) ?? 'Integrante' : 'Sistema')

  return (
    <section className="space-y-2">
      <button type="button" onClick={() => setOpen((v) => !v)} aria-expanded={open}
        className="flex items-center gap-2 text-lg font-semibold">
        <History className="h-5 w-5" aria-hidden /> Historial de cambios
        <ChevronDown className={cn('h-4 w-4 transition-transform', open && 'rotate-180')} aria-hidden />
      </button>
      {open && (
        history.isPending ? <CardText>Cargando…</CardText>
          : history.error ? <Notice tone="error">{history.error.message}</Notice>
          : history.data.length === 0 ? <CardText>Sin cambios registrados.</CardText>
          : (
            <ol className="space-y-2 text-sm" data-testid="historial-cuenta">
              {history.data.map((row) => {
                const { text, link } = describe(row)
                const body = (
                  <>
                    <span className="font-medium">{who(row.actor_member_id)}</span> {text}
                    <span className="block text-slate-500">{formatDateTime(row.occurred_at)}</span>
                  </>
                )
                return (
                  <li key={row.id} className="rounded-xl bg-white ring-1 ring-slate-200">
                    {link ? <Link to={link} className="block p-3 hover:bg-slate-50">{body}</Link> : <div className="p-3">{body}</div>}
                  </li>
                )
              })}
            </ol>
          )
      )}
    </section>
  )
}
