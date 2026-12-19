import { useState } from 'react'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { SelectField } from '@/components/ui/select'
import { formatMoney, parseAmountInput } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import type { Account } from './data'
import { GoalLink } from './GoalsHome'
import { type Allocation, ALLOCATION_PURPOSE_LABEL, type AllocationPurpose, useAllocations, useAllocationTotals } from './planning'

const PURPOSES: AllocationPurpose[] = ['emergency', 'savings_goal', 'commitment', 'other']

/** Apartados de una cuenta de dinero (D7). */
export function AllocationsSection({ account, canManage }: { account: Account; canManage: boolean }) {
  const allocations = useAllocations()
  const totals = useAllocationTotals()
  const [adding, setAdding] = useState(false)

  if (!['cash', 'checking', 'savings'].includes(account.kind)) return null
  const list = (allocations.data ?? []).filter((a) => a.account_id === account.id)
  const total = totals.data?.get(account.id)
  if (!canManage && list.length === 0) return null

  return (
    <section className="space-y-2">
      <div className="flex items-baseline justify-between">
        <h2 className="text-lg font-semibold">Apartados</h2>
        {canManage && !adding && <Button size="sm" variant="outline" onClick={() => setAdding(true)}>Apartar dinero</Button>}
      </div>
      <CardText>Dinero que sigue en esta cuenta pero que no quieres gastar. No cuenta en "Puedes usar", salvo que lo marques.</CardText>
      {total && list.length > 0 && (
        <div className="grid grid-cols-2 gap-2 text-sm">
          <div className="rounded-xl bg-white p-3 shadow-sm ring-1 ring-slate-200">
            <p className="text-xs text-slate-500">Apartado</p>
            <p className="font-semibold tabular-nums">{formatMoney(total.allocated)}</p>
          </div>
          <div className="rounded-xl bg-white p-3 shadow-sm ring-1 ring-slate-200">
            <p className="text-xs text-slate-500">Libre</p>
            <p className="font-semibold tabular-nums">{formatMoney(total.free)}</p>
          </div>
        </div>
      )}
      {total?.exceeds_balance && (
        <Notice>Lo apartado es más que el saldo de la cuenta. Revisa si quieres bajar o liberar algún apartado.</Notice>
      )}
      {adding && <AllocationForm account={account} onDone={() => setAdding(false)} />}
      {list.length > 0 && (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {list.map((a) => <AllocationRow key={a.id} allocation={a} account={account} canManage={canManage} />)}
        </div>
      )}
      {list.length === 0 && !adding && <Card><CardText>Sin apartados.</CardText></Card>}
    </section>
  )
}

function AllocationRow({ allocation, account, canManage }: { allocation: Allocation; account: Account; canManage: boolean }) {
  const [editing, setEditing] = useState(false)
  const release = useOperation<Record<string, unknown>, unknown>('release_allocation')
  const onRelease = async () => {
    try {
      await release.mutateAsync({ p_allocation_id: allocation.id, p_expected_version: allocation.version })
      toast.success('Apartado liberado: vuelve a contar como disponible')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  if (editing) return <div className="p-3"><AllocationForm account={account} allocation={allocation} onDone={() => setEditing(false)} /></div>
  return (
    <div className="flex items-center gap-3 px-4 py-3">
      <div className="min-w-0 flex-1">
        <p className="truncate font-medium">{allocation.title}</p>
        <p className="text-sm text-slate-500">
          {allocation.savings_goal_id ? <GoalLink goalId={allocation.savings_goal_id} prefix="Para la meta" /> : ALLOCATION_PURPOSE_LABEL[allocation.purpose]}
          {allocation.counts_as_available && ' · cuenta como disponible'}
        </p>
      </div>
      <span className="tabular-nums font-semibold">{formatMoney(allocation.amount)}</span>
      {canManage && (
        <div className="flex gap-1">
          {!allocation.savings_goal_id && <Button size="sm" variant="ghost" onClick={() => setEditing(true)}>Editar</Button>}
          <Button size="sm" variant="ghost" loading={release.isPending} onClick={onRelease}>Liberar</Button>
        </div>
      )}
    </div>
  )
}

function AllocationForm({ account, allocation, onDone }: { account: Account; allocation?: Allocation; onDone: () => void }) {
  const { householdId } = useMembership()
  const create = useOperation<Record<string, unknown>, unknown>('create_allocation')
  const update = useOperation<Record<string, unknown>, unknown>('update_allocation')
  const operation = allocation ? update : create
  const [title, setTitle] = useState(allocation?.title ?? '')
  const [amount, setAmount] = useState(allocation ? String(allocation.amount) : '')
  const [purpose, setPurpose] = useState<AllocationPurpose>(allocation?.purpose ?? 'emergency')
  const [countsAsAvailable, setCountsAsAvailable] = useState(allocation?.counts_as_available ?? false)
  const [errors, setErrors] = useState<Record<string, string>>({})

  const onSubmit = async (event: React.FormEvent) => {
    event.preventDefault()
    const normalized = parseAmountInput(amount)
    const next: Record<string, string> = {}
    if (!title.trim()) next.title = 'Escribe para qué es.'
    if (!normalized) next.amount = 'Escribe una cantidad mayor a cero.'
    setErrors(next)
    if (Object.keys(next).length > 0) return
    const common = { p_title: title.trim(), p_purpose: purpose, p_amount: normalized, p_counts_as_available: countsAsAvailable }
    try {
      if (allocation) {
        await update.mutateAsync({ p_allocation_id: allocation.id, p_expected_version: allocation.version, ...common })
        toast.success('Apartado actualizado')
      } else {
        await create.mutateAsync({ p_household_id: householdId, p_account_id: account.id, ...common })
        toast.success('Dinero apartado')
      }
      onDone()
    } catch {
      /* se muestra arriba */
    }
  }

  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate>
        {operation.error && (
          <Notice tone="error">
            {operation.error.code === 'allocation_exceeds_balance'
              ? 'No alcanza: lo apartado en esta cuenta no puede pasar su saldo.'
              : operation.error.message}
          </Notice>
        )}
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="¿Para qué es?" maxLength={60} placeholder="Ej. Emergencias, Viaje" value={title} onChange={(e) => setTitle(e.target.value)} error={errors.title} />
          <Field label="Importe" inputMode="decimal" placeholder="0.00" value={amount} onChange={(e) => setAmount(e.target.value)} error={errors.amount} />
        </div>
        <SelectField label="Tipo" value={purpose} onChange={(e) => setPurpose(e.target.value as AllocationPurpose)}>
          {PURPOSES.map((p) => <option key={p} value={p}>{ALLOCATION_PURPOSE_LABEL[p]}</option>)}
        </SelectField>
        <label className="flex items-start gap-3 text-sm">
          <input type="checkbox" className="mt-0.5 h-5 w-5" checked={countsAsAvailable} onChange={(e) => setCountsAsAvailable(e.target.checked)} />
          <span>Contar este apartado como dinero disponible <span className="block text-slate-500">Normalmente no: así no se gasta sin darte cuenta.</span></span>
        </label>
        <div className="flex gap-2">
          <Button type="submit" size="sm" loading={operation.isPending}>{allocation ? 'Guardar' : 'Apartar'}</Button>
          <Button type="button" size="sm" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}
