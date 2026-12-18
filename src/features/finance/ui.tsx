import { ChevronRight } from 'lucide-react'
import type { ReactNode } from 'react'
import { Link } from 'react-router'
import { useMembership } from '@/app/household'
import { formatDay } from '@/lib/dates'
import { absText, formatMoney, isNegative } from '@/lib/money'
import { cn } from '@/lib/utils'
import {
  type Account,
  type Category,
  type Owner,
  type Transaction,
  TYPE_LABEL,
  useAccounts,
  useCategories,
  useOwners,
} from './data'

/** Mapas de búsqueda por id (cuentas, categorías, titulares). */
export function useLookups() {
  const owners = useOwners()
  const accounts = useAccounts()
  const categories = useCategories()
  const { memberId } = useMembership()
  const ownerById = new Map((owners.data ?? []).map((o) => [o.id, o]))
  const accountById = new Map((accounts.data ?? []).map((a) => [a.id, a]))
  const categoryById = new Map((categories.data ?? []).map((c) => [c.id, c]))
  const myOwner = owners.data?.find((o) => o.kind === 'member' && o.member_id === memberId)
  return {
    loading: owners.isPending || accounts.isPending || categories.isPending,
    error: owners.error ?? accounts.error ?? categories.error,
    owners: owners.data ?? [],
    accounts: accounts.data ?? [],
    categories: categories.data ?? [],
    ownerById,
    accountById,
    categoryById,
    myOwner,
  }
}

/** "Tú", el nombre de la otra persona o "Ahorro común". */
export function ownerLabel(owner: Owner | undefined, myOwnerId: string | undefined): string {
  if (!owner) return '—'
  if (owner.id === myOwnerId) return 'Tú'
  return owner.display_name
}

/** Orden de grupos: yo, la otra persona, ahorro común. */
export function sortOwners(owners: Owner[], myOwnerId: string | undefined): Owner[] {
  const rank = (o: Owner) => (o.id === myOwnerId ? 0 : o.kind === 'member' ? 1 : 2)
  return [...owners].filter((o) => o.kind !== 'fund').sort((a, b) => rank(a) - rank(b) || a.display_name.localeCompare(b.display_name))
}

export function accountLabel(account: Account | undefined, ownerById: Map<string, Owner>): string {
  if (!account) return '—'
  if (account.kind === 'owner_balance') {
    return `Saldo con ${ownerById.get(account.counterpart_owner_id ?? '')?.display_name ?? 'la otra persona'}`
  }
  return account.name
}

/** Saldo de una cuenta en lenguaje cotidiano (la cifra viene de la base). */
export function BalanceText({ account, balance, className }: { account: Account; balance: number | undefined; className?: string }) {
  const value = balance ?? 0
  const negative = isNegative(String(value))
  const text = formatMoney(absText(String(value)))
  let label: ReactNode
  if (account.kind === 'credit_card' || account.kind === 'loan') {
    label = negative ? <>Debes {text}</> : value === 0 ? <>Sin deuda</> : <>A tu favor {text}</>
  } else if (account.kind === 'owner_balance' || account.kind === 'external_balance') {
    label = negative ? <>Debes {text}</> : value === 0 ? <>En paz</> : <>Te deben {text}</>
  } else {
    label = negative ? <>−{text}</> : <>{text}</>
  }
  return <span className={cn('tabular-nums', negative && 'text-red-700', className)}>{label}</span>
}

/** Importe con signo de una línea de cuenta (viene calculado de la base). */
export function SignedAmount({ value, className }: { value: number; className?: string }) {
  const negative = isNegative(String(value))
  return (
    <span className={cn('tabular-nums font-medium', negative ? 'text-slate-900' : 'text-emerald-700', className)}>
      {negative ? '−' : '+'}
      {formatMoney(absText(String(value)))}
    </span>
  )
}

/** Título y detalle de un movimiento para listas. */
export function describeTransaction(
  tx: Transaction,
  lookups: Pick<ReturnType<typeof useLookups>, 'accountById' | 'categoryById' | 'ownerById'>,
): { title: string; detail: string } {
  const category: Category | undefined = tx.category_id ? lookups.categoryById.get(tx.category_id) : undefined
  const from = accountLabel(lookups.accountById.get(tx.account_id), lookups.ownerById)
  const to = tx.to_account_id ? accountLabel(lookups.accountById.get(tx.to_account_id), lookups.ownerById) : null
  const title = tx.description || category?.name || TYPE_LABEL[tx.type]
  const parts = [category && tx.description ? category.name : TYPE_LABEL[tx.type], to ? `${from} → ${to}` : from]
  return { title, detail: parts.join(' · ') }
}

export function TransactionRow({ tx, lookups }: { tx: Transaction; lookups: ReturnType<typeof useLookups> }) {
  const { title, detail } = describeTransaction(tx, lookups)
  const tone =
    tx.type === 'income' || tx.type === 'refund' ? 'text-emerald-700' : tx.type === 'expense' ? 'text-slate-900' : 'text-slate-600'
  const sign = tx.type === 'income' || tx.type === 'refund' ? '+' : tx.type === 'expense' ? '−' : ''
  return (
    <Link
      to={`/movimientos/${tx.id}`}
      className={cn('flex items-center gap-3 px-4 py-3 hover:bg-slate-50', tx.status === 'void' && 'opacity-60')}
    >
      <div className="min-w-0 flex-1">
        <p className={cn('truncate font-medium', tx.status === 'void' && 'line-through')}>{title}</p>
        <p className="truncate text-sm text-slate-500">{detail}</p>
      </div>
      <div className="text-right">
        <p className={cn('tabular-nums font-semibold', tone)}>
          {sign}
          {tx.type === 'opening_balance' ? formatMoney(absText(String(tx.amount))) : formatMoney(tx.amount)}
        </p>
        {tx.status === 'void' && <p className="text-xs text-slate-500">Anulado</p>}
      </div>
      <ChevronRight className="h-4 w-4 shrink-0 text-slate-400" aria-hidden />
    </Link>
  )
}

/** Lista de movimientos agrupada por día. */
export function TransactionList({ items, lookups }: { items: Transaction[]; lookups: ReturnType<typeof useLookups> }) {
  const groups: { date: string; items: Transaction[] }[] = []
  for (const tx of items) {
    const last = groups[groups.length - 1]
    if (last && last.date === tx.operation_date) last.items.push(tx)
    else groups.push({ date: tx.operation_date, items: [tx] })
  }
  return (
    <div className="space-y-4">
      {groups.map((group) => (
        <section key={group.date}>
          <h3 className="mb-1 px-1 text-sm font-medium capitalize text-slate-500">{formatDay(group.date)}</h3>
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {group.items.map((tx) => (
              <TransactionRow key={tx.id} tx={tx} lookups={lookups} />
            ))}
          </div>
        </section>
      ))}
    </div>
  )
}

export function PageHeader({ title, description, action }: { title: string; description?: ReactNode; action?: ReactNode }) {
  return (
    <div className="flex items-start justify-between gap-4">
      <div>
        <h1 className="text-2xl font-semibold">{title}</h1>
        {description && <p className="mt-1 text-slate-600">{description}</p>}
      </div>
      {action}
    </div>
  )
}

export function Loading() {
  return <p className="py-10 text-center text-slate-500" role="status">Cargando…</p>
}
