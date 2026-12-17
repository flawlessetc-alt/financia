import { useMemo, useState } from 'react'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented, SelectField } from '@/components/ui/select'
import { todayMx } from '@/lib/dates'
import { absText, parseAmountInput } from '@/lib/money'
import { callRpc, useOperation } from '@/lib/rpc'
import { MSI_MONTHS } from './cards'
import { cn } from '@/lib/utils'
import { type Account, type CaptureKind, type Transaction, kindOfType, usableAccounts } from './data'
import { accountLabel, ownerLabel, useLookups } from './ui'

type Mode = 'create' | 'edit' | 'propose' | 'replace'

const MONEY: Account['kind'][] = ['cash', 'checking', 'savings']
const MONEY_AND_CARD: Account['kind'][] = ['cash', 'checking', 'savings', 'credit_card']

export const PASS_KINDS: { value: CaptureKind; label: string; help: string }[] = [
  { value: 'contribution', label: 'Aportación al ahorro común', help: 'Pasa a ser dinero de las dos personas. No cuenta como gasto.' },
  { value: 'withdrawal', label: 'Retiro del ahorro común', help: 'Sacas dinero del ahorro común hacia una cuenta tuya.' },
  { value: 'loan', label: 'Le presté', help: 'La otra persona te lo devolverá. También sirve si pagaste una deuda suya (su tarjeta o préstamo).' },
  { value: 'repayment', label: 'Le pagué lo que le debía', help: 'Baja lo que le debes.' },
  { value: 'support', label: 'Apoyo (sin devolución)', help: 'Cuenta como gasto tuyo e ingreso de la otra persona.' },
]

const LAST_ACCOUNT_KEY = 'financia:ultima-cuenta:'
const RECENT_CATEGORIES_KEY = 'financia:categorias-recientes'

function readLocal(key: string): string | null {
  try {
    return localStorage.getItem(key)
  } catch {
    return null
  }
}
function writeLocal(key: string, value: string) {
  try {
    localStorage.setItem(key, value)
  } catch {
    /* almacenamiento no disponible: no es crítico */
  }
}

interface TransactionFormProps {
  mode: Mode
  /** Tipo de captura inicial (solo en create). */
  initialKind?: CaptureKind
  /** Movimiento a editar o corregir. */
  tx?: Transaction
  /** Cuenta de destino sugerida (ej. "Pagar tarjeta" desde el detalle de la tarjeta). */
  initialToAccountId?: string
  /** D10: el movimiento ya está conciliado (solo descripción, categoría y notas). */
  lockedByReconciliation?: boolean
  /** Modo "replace": se llama con el id del movimiento nuevo. */
  onReplaced?: (id: string) => void
  onDone?: () => void
}

export function TransactionForm({ mode, initialKind = 'expense', tx, initialToAccountId, lockedByReconciliation = false, onReplaced, onDone }: TransactionFormProps) {
  const { householdId } = useMembership()
  const lookups = useLookups()
  const myOwnerId = lookups.myOwner?.id

  const fixedKind = tx ? kindOfType(tx.type) : null
  const [kind, setKind] = useState<CaptureKind>(fixedKind ?? initialKind)
  const isOpening = kind === 'opening'

  const txAccount = tx ? lookups.accountById.get(tx.account_id) : undefined
  const initialAmount = tx ? (isOpening ? absText(String(tx.amount)) : String(tx.amount)) : ''

  const [amount, setAmount] = useState(initialAmount)
  const [accountId, setAccountId] = useState(() => {
    if (tx) return tx.account_id
    const remembered = readLocal(LAST_ACCOUNT_KEY + (fixedKind ?? initialKind)) ?? ''
    const target = initialToAccountId ? lookups.accountById.get(initialToAccountId) : undefined
    if (!target) return remembered
    // Para pagar una tarjeta, el origen debe ser una cuenta de dinero del mismo titular.
    const sameOwner = (a: Account) => a.owner_id === target.owner_id && MONEY.includes(a.kind) && !a.archived_at
    const rememberedAccount = lookups.accountById.get(remembered)
    if (rememberedAccount && sameOwner(rememberedAccount)) return remembered
    return lookups.accounts.find(sameOwner)?.id ?? remembered
  })
  const [toAccountId, setToAccountId] = useState(tx?.to_account_id ?? initialToAccountId ?? '')
  const [msi, setMsi] = useState(false)
  const [months, setMonths] = useState('12')
  // D30: una compra a meses solo cambia descripción, categoría y notas.
  const lockedByPlan = Boolean(tx?.installment_plan_id)
  const lockedByRecon = lockedByReconciliation && mode !== 'replace'
  const locked = lockedByPlan || lockedByRecon
  const [reason, setReason] = useState('')
  const [categoryId, setCategoryId] = useState(tx?.category_id ?? '')
  const [date, setDate] = useState(tx?.operation_date ?? todayMx())
  const [description, setDescription] = useState(tx?.description ?? '')
  const [notes, setNotes] = useState(tx?.notes ?? '')
  const [message, setMessage] = useState('')
  const [showMore, setShowMore] = useState(Boolean(tx?.notes))
  const [fieldErrors, setFieldErrors] = useState<Record<string, string>>({})

  const record = useOperation<Record<string, unknown>, { id: string; version: number }>('record_transaction')
  const recordMsi = useOperation<Record<string, unknown>, { id: string; version: number }>('record_installment_purchase')
  const update = useOperation<Record<string, unknown>, { id: string; version: number }>('update_transaction')
  const propose = useOperation<Record<string, unknown>, { id: string }>('propose_correction')
  const replace = useOperation<Record<string, unknown>, { id: string; version: number }>('replace_transaction')

  // ---- Opciones de cuentas según el tipo de captura -------------------
  const usable = usableAccounts(lookups.accounts)
  const keep = (list: Account[], id: string | null | undefined) => {
    const current = id ? lookups.accountById.get(id) : undefined
    return current && !list.some((a) => a.id === current.id) ? [...list, current] : list
  }
  const otherMembers = lookups.owners.filter((o) => o.kind === 'member' && o.id !== myOwnerId)
  const sharedOwner = lookups.owners.find((o) => o.kind === 'shared')

  const { fromOptions, toOptions } = useMemo(() => {
    const mineOrShared = (a: Account) => a.owner_id === myOwnerId || a.owner_id === sharedOwner?.id
    const ofOwner = (ownerId: string | undefined) => (a: Account) => a.owner_id === ownerId
    if (tx) {
      // Al editar, los titulares no cambian: se elige otra cuenta del mismo titular.
      const fromOwner = lookups.accountById.get(tx.account_id)?.owner_id
      const toOwner = tx.to_account_id ? lookups.accountById.get(tx.to_account_id)?.owner_id : undefined
      return {
        fromOptions: keep(usable.filter(ofOwner(fromOwner)), tx.account_id),
        toOptions: toOwner ? keep(usable.filter(ofOwner(toOwner)), tx.to_account_id) : [],
      }
    }
    switch (kind) {
      case 'expense':
        return { fromOptions: usable.filter((a) => mineOrShared(a) && MONEY_AND_CARD.includes(a.kind)), toOptions: [] }
      case 'income':
        return { fromOptions: usable.filter((a) => mineOrShared(a) && MONEY.includes(a.kind)), toOptions: [] }
      case 'transfer': {
        const from = usable.filter(mineOrShared)
        const fromOwner = lookups.accountById.get(accountId)?.owner_id
        return { fromOptions: from, toOptions: usable.filter((a) => a.owner_id === fromOwner && a.id !== accountId) }
      }
      case 'contribution':
        return {
          fromOptions: usable.filter((a) => a.owner_id === myOwnerId && MONEY.includes(a.kind)),
          toOptions: usable.filter((a) => a.owner_id === sharedOwner?.id && MONEY.includes(a.kind)),
        }
      case 'withdrawal':
        return {
          fromOptions: usable.filter((a) => a.owner_id === sharedOwner?.id && MONEY.includes(a.kind)),
          toOptions: usable.filter((a) => a.owner_id === myOwnerId && MONEY.includes(a.kind)),
        }
      case 'support':
        return {
          fromOptions: usable.filter((a) => a.owner_id === myOwnerId && MONEY_AND_CARD.includes(a.kind)),
          toOptions: usable.filter((a) => otherMembers.some((o) => o.id === a.owner_id) && MONEY.includes(a.kind)),
        }
      case 'loan':
      case 'repayment':
        return {
          fromOptions: usable.filter((a) => a.owner_id === myOwnerId && MONEY_AND_CARD.includes(a.kind)),
          toOptions: usable.filter((a) => otherMembers.some((o) => o.id === a.owner_id) && a.kind !== 'external_balance'),
        }
      default:
        return { fromOptions: [], toOptions: [] }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [kind, tx, accountId, lookups.accounts, myOwnerId, sharedOwner?.id])

  const needsTo = !['income', 'expense', 'opening'].includes(kind)
  const needsCategory = kind === 'income' || kind === 'expense'

  // Si la cuenta elegida ya no aplica (cambió el tipo), se toma la primera válida.
  const effectiveAccountId = fromOptions.some((a) => a.id === accountId) ? accountId : (fromOptions[0]?.id ?? '')
  const effectiveToId = toOptions.some((a) => a.id === toAccountId) ? toAccountId : (toOptions[0]?.id ?? '')
  const canUseMsi = mode === 'create' && kind === 'expense' && lookups.accountById.get(effectiveAccountId)?.kind === 'credit_card'
  const useMsi = canUseMsi && msi
  const operation = mode === 'create' ? (useMsi ? recordMsi : record) : mode === 'edit' ? update : mode === 'replace' ? replace : propose

  const categoryOptions = lookups.categories.filter(
    (c) => c.kind === kind && !c.is_member_internal && (!c.archived_at || c.id === tx?.category_id),
  )
  const recentIds = (readLocal(RECENT_CATEGORIES_KEY) ?? '').split(',').filter(Boolean)
  const recent = recentIds.map((id) => categoryOptions.find((c) => c.id === id)).filter(Boolean).slice(0, 6) as typeof categoryOptions

  const label = (a: Account) => {
    const owner = lookups.ownerById.get(a.owner_id)
    const who = owner?.kind === 'shared' ? 'Ahorro común' : ownerLabel(owner, myOwnerId)
    return `${accountLabel(a, lookups.ownerById)} · ${who}`
  }

  // ---- Guardar ---------------------------------------------------------
  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const errors: Record<string, string> = {}
    const normalized = parseAmountInput(amount)
    if (!normalized) errors.amount = 'Escribe una cantidad mayor a cero (ej. 250 o 99.90).'
    if (!effectiveAccountId) errors.account = 'No hay una cuenta válida. Crea una en Cuentas.'
    if (needsTo && !effectiveToId) errors.to = 'No hay una cuenta de destino válida.'
    if (needsCategory && !categoryId) errors.category = 'Elige una categoría.'
    if (!date) errors.date = 'Elige una fecha.'
    setFieldErrors(errors)
    if (Object.keys(errors).length > 0) return

    const payload = {
      p_operation_date: date,
      p_amount: normalized,
      p_account_id: effectiveAccountId,
      p_to_account_id: needsTo ? effectiveToId : null,
      p_category_id: needsCategory ? categoryId : null,
      p_description: description.trim() || null,
      p_notes: notes.trim() || null,
    }

    try {
      if (mode === 'create') {
        const response = useMsi
          ? await recordMsi.mutateAsync({
            p_household_id: householdId,
            p_operation_date: payload.p_operation_date,
            p_amount: payload.p_amount,
            p_account_id: payload.p_account_id,
            p_category_id: payload.p_category_id,
            p_months: Number(months),
            p_description: payload.p_description,
            p_notes: payload.p_notes,
          })
          : await record.mutateAsync({ p_household_id: householdId, p_kind: kind, ...payload })
        writeLocal(LAST_ACCOUNT_KEY + kind, effectiveAccountId)
        if (needsCategory) writeLocal(RECENT_CATEGORIES_KEY, [categoryId, ...recentIds.filter((id) => id !== categoryId)].slice(0, 12).join(','))
        const created = response.result
        toast.success(useMsi ? `Guardado a ${months} meses sin intereses` : 'Guardado', {
          duration: 5000,
          action: {
            label: 'Deshacer',
            onClick: () => {
              callRpc('void_transaction', {
                p_request_id: crypto.randomUUID(),
                p_transaction_id: created.id,
                p_expected_version: created.version,
                p_reason: 'Deshacer',
              })
                .then(() => toast('Movimiento anulado'))
                .catch((error: Error) => toast.error(error.message))
            },
          },
        })
        setAmount('')
        setDescription('')
        setNotes('')
        setMsi(false)
        onDone?.()
      } else if (mode === 'edit' && tx) {
        await update.mutateAsync({ p_transaction_id: tx.id, p_expected_version: tx.version, ...payload })
        toast.success('Cambios guardados')
        onDone?.()
      } else if (mode === 'replace' && tx) {
        const response = await replace.mutateAsync({
          p_transaction_id: tx.id, p_expected_version: tx.version, ...payload, p_reason: reason.trim() || null,
        })
        toast.success('Movimiento reemplazado: el original quedó anulado')
        onReplaced?.(response.result.id)
        onDone?.()
      } else if (mode === 'propose' && tx) {
        await propose.mutateAsync({ p_transaction_id: tx.id, p_action: 'edit', p_message: message.trim() || null, ...payload })
        toast.success('Propuesta enviada')
        onDone?.()
      }
    } catch {
      /* el error se muestra arriba del formulario */
    }
  }

  if (lookups.loading) return null

  const kindTabs: { value: CaptureKind; label: string }[] = [
    { value: 'expense', label: 'Gasto' },
    { value: 'income', label: 'Ingreso' },
    { value: 'contribution', label: 'Pasé dinero' },
    { value: 'transfer', label: 'Entre mis cuentas' },
  ]
  const isPass = PASS_KINDS.some((p) => p.value === kind)

  return (
    <form onSubmit={onSubmit} className="space-y-4" noValidate>
      {operation.error && (
        <Notice tone="error">
          {operation.error.code === 'conflict' ? 'Alguien cambió este movimiento hace un momento. Vuelve a abrirlo para ver la versión actual.' : operation.error.message}
        </Notice>
      )}

      {lockedByRecon && !lockedByPlan && (
        <Notice>
          Este movimiento ya está conciliado: aquí solo cambias la descripción, la categoría y las notas.
          Para cambiar el importe, la fecha o la cuenta usa "Anular y reemplazar".
        </Notice>
      )}
      {mode === 'replace' && (
        <Notice>
          Se anula el movimiento original y se registra este en su lugar, enlazados. Si la fecha queda dentro de lo conciliado,
          la conciliación mostrará la diferencia.
        </Notice>
      )}

      {lockedByPlan && (
        <Notice>
          Es una compra a meses sin intereses: aquí solo cambias la descripción, la categoría y las notas.
          Para cambiar el importe, la fecha, la tarjeta o los meses, anúlala y vuelve a capturarla.
        </Notice>
      )}

      {mode === 'create' && (
        <Segmented
          label="Tipo de movimiento"
          value={isPass ? 'contribution' : kind}
          options={kindTabs}
          onChange={(value) => {
            setKind(value)
            setFieldErrors({})
            setCategoryId('')
            const remembered = readLocal(LAST_ACCOUNT_KEY + value)
            if (remembered) setAccountId(remembered)
          }}
        />
      )}

      {mode === 'create' && isPass && (
        <SelectField label="¿Qué fue?" value={kind} onChange={(e) => setKind(e.target.value as CaptureKind)}
          hint={PASS_KINDS.find((p) => p.value === kind)?.help}>
          {PASS_KINDS.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}
        </SelectField>
      )}

      <Field
        label={isOpening ? (txAccount?.kind === 'credit_card' || txAccount?.kind === 'loan' ? 'Saldo inicial (lo que debías)' : 'Saldo inicial') : 'Importe'}
        inputMode="decimal"
        placeholder="0.00"
        autoFocus={mode === 'create'}
        className="h-16 text-3xl font-semibold tabular-nums"
        value={amount}
        onChange={(e) => setAmount(e.target.value)}
        disabled={locked}
        error={fieldErrors.amount}
      />

      {needsCategory && (
        <div className="space-y-2">
          {recent.length > 0 && (
            <div className="flex flex-wrap gap-2" aria-label="Categorías recientes">
              {recent.map((c) => (
                <button
                  key={c.id}
                  type="button"
                  onClick={() => setCategoryId(c.id)}
                  className={cn(
                    'rounded-full border px-3 py-1.5 text-sm',
                    categoryId === c.id ? 'border-brand-600 bg-brand-50 text-brand-800' : 'border-slate-300 bg-white text-slate-700',
                  )}
                >
                  {c.name}
                </button>
              ))}
            </div>
          )}
          <SelectField label="Categoría" value={categoryId} onChange={(e) => setCategoryId(e.target.value)} error={fieldErrors.category}>
            <option value="">Elige…</option>
            {categoryOptions.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </SelectField>
        </div>
      )}

      {!isOpening && (
        <SelectField
          label={kind === 'income' ? '¿A qué cuenta llegó?' : needsTo ? 'Desde' : '¿Con qué pagaste?'}
          value={effectiveAccountId}
          onChange={(e) => setAccountId(e.target.value)}
          disabled={locked}
          error={fieldErrors.account}
        >
          {fromOptions.length === 0 && <option value="">No hay cuentas disponibles</option>}
          {fromOptions.map((a) => <option key={a.id} value={a.id}>{label(a)}</option>)}
        </SelectField>
      )}

      {canUseMsi && (
        <div className="space-y-3 rounded-xl border border-slate-200 p-3">
          <label className="flex items-start gap-3 text-sm">
            <input type="checkbox" className="mt-0.5 h-5 w-5" checked={msi} onChange={(e) => setMsi(e.target.checked)} />
            <span>
              <span className="font-medium">A meses sin intereses</span>
              <span className="block text-slate-500">Cada corte cuenta solo la mensualidad; la deuda total sí aparece en la tarjeta.</span>
            </span>
          </label>
          {msi && (
            <SelectField label="¿A cuántos meses?" value={months} onChange={(e) => setMonths(e.target.value)}>
              {MSI_MONTHS.map((m) => <option key={m} value={m}>{m} meses</option>)}
            </SelectField>
          )}
        </div>
      )}

      {needsTo && (
        <SelectField label="Hacia" value={effectiveToId} onChange={(e) => setToAccountId(e.target.value)} disabled={locked} error={fieldErrors.to}>
          {toOptions.length === 0 && <option value="">No hay cuentas de destino</option>}
          {toOptions.map((a) => <option key={a.id} value={a.id}>{label(a)}</option>)}
        </SelectField>
      )}

      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="Fecha" type="date" value={date} onChange={(e) => setDate(e.target.value)} disabled={locked} error={fieldErrors.date} />
        <Field label="Descripción (opcional)" maxLength={120} placeholder="Ej. Súper de la semana" value={description} onChange={(e) => setDescription(e.target.value)} />
      </div>

      {showMore ? (
        <div className="space-y-1.5">
          <label htmlFor="tx-notes" className="block text-sm font-medium text-slate-700">Notas (opcional)</label>
          <textarea id="tx-notes" maxLength={1000} rows={3} value={notes} onChange={(e) => setNotes(e.target.value)}
            className="w-full rounded-xl border border-slate-300 bg-white p-3 text-base outline-none focus:border-brand-600 focus:ring-2 focus:ring-brand-600/20" />
        </div>
      ) : (
        <button type="button" className="text-sm font-medium text-brand-700" onClick={() => setShowMore(true)}>+ Agregar notas</button>
      )}

      {mode === 'replace' && (
        <Field label="Motivo de la corrección (opcional)" maxLength={200} placeholder="Ej. Eran $350, no $300" value={reason} onChange={(e) => setReason(e.target.value)} />
      )}

      {mode === 'propose' && (
        <Field label="Mensaje para la otra persona (opcional)" maxLength={500} placeholder="Ej. Fueron $120, no $100" value={message} onChange={(e) => setMessage(e.target.value)} />
      )}

      <div className="flex gap-2">
        <Button type="submit" className="flex-1" loading={operation.isPending}>
          {mode === 'create' ? 'Guardar' : mode === 'edit' ? 'Guardar cambios' : mode === 'replace' ? 'Anular y reemplazar' : 'Enviar propuesta'}
        </Button>
        {mode !== 'create' && onDone && <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>}
      </div>
    </form>
  )
}
