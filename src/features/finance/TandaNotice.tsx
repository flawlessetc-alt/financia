import { Link } from 'react-router'
import { Notice } from '@/components/ui/notice'
import { formatMoney } from '@/lib/money'
import { useTandaSharesOverview, useTandasOverview } from './tandas'
import { useLookups } from './ui'

/** DSP-09: "En tu Débito hay $3,000 de la tanda". En Inicio y en la cuenta. */
export function CustodyNotice({ accountId, onlyMine = false }: { accountId?: string; onlyMine?: boolean }) {
  const lookups = useLookups()
  const overview = useTandasOverview()
  if (lookups.loading || !overview.data) return null
  const rows = overview.data.custody_by_account.filter((c) => {
    if (accountId) return c.account_id === accountId
    const account = lookups.accountById.get(c.account_id)
    return !onlyMine || account?.owner_id === lookups.myOwner?.id
  })
  if (rows.length === 0) return null
  return (
    <Notice>
      {rows.map((c) => {
        const account = lookups.accountById.get(c.account_id)
        const mine = account?.owner_id === lookups.myOwner?.id
        const names = c.tandas.length === 1 ? `la tanda ${c.tandas[0]}` : `las tandas ${c.tandas.join(', ')}`
        return (
          <p key={c.account_id} data-testid="custodia">
            En {mine ? 'tu' : 'la cuenta'} {account?.name ?? 'cuenta'} hay {formatMoney(c.amount)} de {names}. No es tuyo: no cuenta en el disponible.{' '}
            <Link to="/tandas" className="font-medium text-brand-700">Ver tandas</Link>
          </p>
        )
      })}
    </Notice>
  )
}

/** Cuenta "Tanda X" de una tanda en la que participas: se maneja desde la tanda (4C). */
export function TandaShareAccountLink({ accountId, fallback }: { accountId: string; fallback: React.ReactNode }) {
  const overview = useTandaSharesOverview()
  if (overview.isPending) return null
  const share = overview.data?.shares.find((s) => s.balance_account_id === accountId)
  if (!share) return <>{fallback}</>
  return (
    <Link to={`/tandas/ajenas/${share.id}`} className="inline-block text-sm font-medium text-brand-700">
      Es tu saldo con la tanda {share.name}: ver aportaciones y turnos
    </Link>
  )
}
