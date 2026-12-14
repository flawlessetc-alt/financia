import { ArrowDownLeft, ArrowLeftRight, ArrowUpRight, Wallet } from 'lucide-react'
import { Link } from 'react-router'
import { useAuth } from '@/app/auth'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Notice } from '@/components/ui/notice'
import { useOwnerTotals, useTransactions } from '@/features/finance/data'
import { Loading, TransactionList, useLookups } from '@/features/finance/ui'
import { absText, formatMoney, isNegative } from '@/lib/money'

export function HomePage() {
  const membership = useMembership()
  const { session } = useAuth()
  const name = (session?.user.user_metadata?.display_name as string | undefined) ?? ''
  const lookups = useLookups()
  const totals = useOwnerTotals()
  const recent = useTransactions({ limit: 5 })

  if (lookups.loading || totals.isPending) return <Loading />

  const mine = lookups.myOwner ? totals.data?.get(lookups.myOwner.id) : undefined
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  const sharedTotal = shared ? totals.data?.get(shared.id) : undefined
  const hasAccounts = lookups.accounts.some((a) => a.kind !== 'owner_balance')

  return (
    <div className="space-y-6">
      <div>
        <p className="text-slate-600">Hola{name ? `, ${name}` : ''}</p>
        <h1 className="text-2xl font-semibold">{membership.householdName}</h1>
      </div>

      {!hasAccounts ? (
        <Card className="space-y-3">
          <Wallet className="h-6 w-6 text-brand-600" aria-hidden />
          <CardTitle>Empieza por tus cuentas</CardTitle>
          <CardText>
            Da de alta tu efectivo, tu débito, tus tarjetas y, si quieren, la cuenta del ahorro común, cada una con su saldo de hoy.
          </CardText>
          <Link to="/cuentas/nueva"><Button>Crear mi primera cuenta</Button></Link>
        </Card>
      ) : (
        <>
          <Card className="space-y-3">
            <CardText>Tienes en efectivo y débito</CardText>
            <p className="text-4xl font-bold tabular-nums">{formatMoney(mine?.liquid ?? 0)}</p>
            <div className="grid grid-cols-2 gap-x-4 gap-y-1 text-sm">
              {Number(mine?.savings) !== 0 && <><span className="text-slate-500">Ahorro</span><span className="text-right tabular-nums">{formatMoney(mine?.savings)}</span></>}
              {Number(mine?.debts) !== 0 && (
                <><span className="text-slate-500">Tarjetas y préstamos</span>
                  <span className="text-right tabular-nums">{isNegative(String(mine?.debts)) ? `Debes ${formatMoney(absText(String(mine?.debts)))}` : formatMoney(mine?.debts)}</span></>
              )}
              {Number(mine?.receivable) !== 0 && <><span className="text-slate-500">Te deben</span><span className="text-right tabular-nums">{formatMoney(mine?.receivable)}</span></>}
              {Number(mine?.payable) !== 0 && <><span className="text-slate-500">Debes</span><span className="text-right tabular-nums">{formatMoney(absText(String(mine?.payable)))}</span></>}
            </div>
            <p className="text-xs text-slate-500">Pronto: "Puedes usar hasta tu próximo ingreso", que restará tus pagos programados.</p>
          </Card>

          <div className="grid grid-cols-3 gap-2">
            <Link to="/registrar?tipo=expense"><Button variant="secondary" className="w-full flex-col gap-1 py-3 h-auto"><ArrowUpRight className="h-5 w-5" aria-hidden />Gasto</Button></Link>
            <Link to="/registrar?tipo=income"><Button variant="secondary" className="w-full flex-col gap-1 py-3 h-auto"><ArrowDownLeft className="h-5 w-5" aria-hidden />Ingreso</Button></Link>
            <Link to="/registrar?tipo=contribution"><Button variant="secondary" className="w-full flex-col gap-1 py-3 h-auto"><ArrowLeftRight className="h-5 w-5" aria-hidden />Pasé dinero</Button></Link>
          </div>

          {shared && (
            <Link to="/ahorro-comun">
              <Card className="flex items-center justify-between transition-colors hover:border-brand-600">
                <div>
                  <CardTitle>Ahorro común</CardTitle>
                  <CardText>Historial y aportaciones de cada quien</CardText>
                </div>
                <p className="text-xl font-semibold tabular-nums">{formatMoney(sharedTotal?.net_worth ?? 0)}</p>
              </Card>
            </Link>
          )}

          <section className="space-y-2">
            <div className="flex items-baseline justify-between">
              <h2 className="text-lg font-semibold">Últimos movimientos</h2>
              <Link to="/movimientos" className="text-sm font-medium text-brand-700">Ver todos</Link>
            </div>
            {recent.error ? (
              <Notice tone="error">{recent.error.message}</Notice>
            ) : recent.data && recent.data.length > 0 ? (
              <TransactionList items={recent.data} lookups={lookups} />
            ) : (
              <CardText>Todavía no hay movimientos.</CardText>
            )}
          </section>
        </>
      )}
    </div>
  )
}
