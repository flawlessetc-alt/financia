import { ArrowDownLeft, ArrowLeftRight, ArrowUpRight, CalendarClock, ChevronDown, Wallet } from 'lucide-react'
import { useState } from 'react'
import { Link } from 'react-router'
import { useAuth } from '@/app/auth'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Notice } from '@/components/ui/notice'
import { Segmented } from '@/components/ui/select'
import { useAgreementsOverview } from '@/features/finance/agreements'
import { useCardCommitments } from '@/features/finance/cards'
import { CustodyNotice } from '@/features/finance/TandaNotice'
import { useTransactions } from '@/features/finance/data'
import { type Availability, useAvailability, type ViewKind } from '@/features/finance/planning'
import { GoalsHomeCard } from '@/features/finance/GoalsHome'
import { InboxHomeCard } from '@/features/finance/NotificationWidgets'
import { Loading, TransactionList, useLookups } from '@/features/finance/ui'
import { formatDay, formatShortDay, todayMx } from '@/lib/dates'
import { formatMoney, isNegative } from '@/lib/money'
import { cn } from '@/lib/utils'

type HomeView = 'me' | 'other' | 'joint' | 'shared'
const VIEW_KEY = 'financia:vista-inicio'

function readView(): HomeView {
  try {
    const v = localStorage.getItem(VIEW_KEY)
    return v === 'other' || v === 'joint' || v === 'shared' ? v : 'me'
  } catch {
    return 'me'
  }
}

export function HomePage() {
  const membership = useMembership()
  const { session } = useAuth()
  const name = (session?.user.user_metadata?.display_name as string | undefined) ?? ''
  const lookups = useLookups()
  const recent = useTransactions({ limit: 5 })
  const [view, setViewState] = useState<HomeView>(readView)

  const myOwnerId = lookups.myOwner?.id ?? null
  const other = lookups.owners.find((o) => o.kind === 'member' && o.id !== myOwnerId)
  const effective: HomeView = view === 'other' && !other ? 'me' : view
  const apiView: ViewKind = effective === 'joint' ? 'joint' : effective === 'shared' ? 'shared' : 'member'
  const ownerId = effective === 'me' ? myOwnerId : effective === 'other' ? (other?.id ?? null) : null
  const availability = useAvailability(apiView, ownerId, !lookups.loading && (apiView !== 'member' || Boolean(ownerId)))

  const setView = (v: HomeView) => {
    setViewState(v)
    try {
      localStorage.setItem(VIEW_KEY, v)
    } catch {
      /* no es crítico */
    }
  }

  if (lookups.loading) return <Loading />
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  const hasAccounts = lookups.accounts.some((a) => a.kind !== 'owner_balance')

  const viewOptions: { value: HomeView; label: string }[] = [
    { value: 'me', label: 'Yo' },
    ...(other ? [{ value: 'other' as const, label: other.display_name }] : []),
    ...(other ? [{ value: 'joint' as const, label: 'Juntos' }] : []),
    ...(shared ? [{ value: 'shared' as const, label: 'Ahorro común' }] : []),
  ]

  return (
    <div className="space-y-6">
      <div>
        <p className="text-slate-600">Hola{name ? `, ${name}` : ''}</p>
        <h1 className="text-2xl font-semibold">{membership.householdName}</h1>
      </div>

      <AgreementsNotice />

      <InboxHomeCard />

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
          {viewOptions.length > 1 && <Segmented label="Ver" value={effective} onChange={setView} options={viewOptions} />}

          {availability.isPending ? (
            <Loading />
          ) : availability.error ? (
            <Notice tone="error">{availability.error.message}</Notice>
          ) : (
            <AvailabilityCard data={availability.data} view={effective} otherName={other?.display_name} />
          )}
          {effective === 'me' && <CustodyNotice onlyMine />}

          <div className="grid grid-cols-3 gap-2">
            <Link to="/registrar?tipo=expense"><Button variant="secondary" className="h-auto w-full flex-col gap-1 py-3"><ArrowUpRight className="h-5 w-5" aria-hidden />Gasto</Button></Link>
            <Link to="/registrar?tipo=income"><Button variant="secondary" className="h-auto w-full flex-col gap-1 py-3"><ArrowDownLeft className="h-5 w-5" aria-hidden />Ingreso</Button></Link>
            <Link to="/registrar?tipo=contribution"><Button variant="secondary" className="h-auto w-full flex-col gap-1 py-3"><ArrowLeftRight className="h-5 w-5" aria-hidden />Pasé dinero</Button></Link>
          </div>

          <GoalsHomeCard />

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

function Line({ label, value, sign, strong, tone }: { label: string; value: number; sign?: '−' | '+'; strong?: boolean; tone?: string }) {
  return (
    <>
      <span className={cn('text-slate-600', strong && 'font-semibold text-slate-900')}>{label}</span>
      <span className={cn('text-right tabular-nums', strong && 'font-semibold', tone)}>
        {sign && Number(value) !== 0 ? `${sign} ` : ''}{formatMoney(value)}
      </span>
    </>
  )
}

function AvailabilityCard({ data, view, otherName }: { data: Availability; view: HomeView; otherName?: string }) {
  const [open, setOpen] = useState(false)
  const personal = view === 'me' || view === 'other'
  const you = view === 'me'
  const negative = isNegative(String(data.available))
  const payments = data.items.filter((i) => i.direction === 'outflow')
  const incomes = data.items.filter((i) => i.direction === 'inflow')

  const title = personal
    ? `${you ? 'Puedes' : `${otherName ?? 'La otra persona'} puede`} usar hasta el ${formatDay(data.horizon)}`
    : `${view === 'shared' ? 'Disponible en el ahorro común' : 'Pueden usar'} hasta fin de mes`

  return (
    <div className="space-y-4">
      {(view === 'me' || view === 'shared') && <StatementReminders shared={view === 'shared'} />}
      <Card className="space-y-3">
        <CardText className="first-letter:uppercase">{title}</CardText>
        <p className={cn('text-4xl font-bold tabular-nums', negative && 'text-red-700')}>{formatMoney(data.available)}</p>

        {data.horizon_reason === 'no_income' && (
          <Notice>
            {you ? 'No tienes' : 'No hay'} un ingreso registrado; calculamos hasta el fin de la quincena.{' '}
            {you && <Link to="/planeacion/nuevo?tipo=income" className="font-medium underline">Registrar mi ingreso</Link>}
          </Notice>
        )}
        {data.overdue > 0 && (
          <p className="text-sm font-medium text-red-700">Incluye {formatMoney(data.overdue)} de pagos vencidos sin confirmar.</p>
        )}
        {data.unknown_amount_count > 0 && (
          <p className="text-sm text-amber-700">
            {data.unknown_amount_count === 1
              ? 'Hay 1 pago sin importe definido que todavía no se cuenta.'
              : `Hay ${data.unknown_amount_count} pagos sin importe definido que todavía no se cuentan.`}
          </p>
        )}

        <button type="button" onClick={() => setOpen((v) => !v)} className="flex items-center gap-1 text-sm font-medium text-brand-700" aria-expanded={open}>
          <ChevronDown className={cn('h-4 w-4 transition-transform', open && 'rotate-180')} aria-hidden />
          {open ? 'Ocultar el cálculo' : 'Ver cómo se calcula'}
        </button>
        {open && (
          <div className="grid grid-cols-[1fr_auto] gap-x-4 gap-y-1 border-t border-slate-100 pt-3 text-sm">
            <Line label={view === 'shared' ? 'Tienen en el ahorro común' : personal ? 'Tienes en efectivo y débito' : 'Tienen en efectivo y débito'} value={data.real} />
            <Line label="Apartado" value={data.allocated} sign="−" />
            <Line label={`Pagos hasta el ${formatShortDay(data.horizon)}`} value={data.committed} sign="−" />
            <Line label={personal ? 'Puedes usar' : 'Pueden usar'} value={data.available} strong />
            <p className="col-span-2 pt-2 text-xs text-slate-500">
              {view === 'shared'
                ? 'En el ahorro común cuentan todas sus cuentas.'
                : 'Las cuentas de ahorro y lo apartado no cuentan, salvo que las marques. El crédito de las tarjetas y lo que te deben tampoco.'}
            </p>
          </div>
        )}
      </Card>

      {personal && data.next_income && (
        <Card className="flex items-center justify-between gap-3">
          <div>
            <CardText>Próximo ingreso · {formatDay(data.next_income.date)}</CardText>
            <p className="font-medium">{data.next_income.titles.join(', ')}</p>
          </div>
          <p className="text-xl font-semibold tabular-nums text-emerald-700">
            {data.next_income.unknown_amount && data.next_income.amount === 0 ? 'Por definir' : `+${formatMoney(data.next_income.amount)}`}
          </p>
        </Card>
      )}
      {!personal && incomes.length > 0 && (
        <Card className="flex items-center justify-between gap-3">
          <CardText>Ingresos esperados hasta fin de mes</CardText>
          <p className="text-xl font-semibold tabular-nums text-emerald-700">+{formatMoney(data.expected_income)}</p>
        </Card>
      )}

      <section className="space-y-2">
        <div className="flex items-baseline justify-between">
          <h2 className="text-lg font-semibold">Pagos hasta el {formatShortDay(data.horizon)}</h2>
          <Link to="/planeacion" className="text-sm font-medium text-brand-700">Planeación</Link>
        </div>
        {payments.length === 0 ? (
          <Card className="flex items-center gap-3">
            <CalendarClock className="h-5 w-5 text-slate-400" aria-hidden />
            <CardText>No hay pagos programados en este periodo.</CardText>
          </Card>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {payments.map((p) => (
              <Link key={`${p.item_id}:${p.due_date}`} to={p.purpose === 'card_payment' ? `/cuentas/${p.item_id}` : p.purpose === 'agreement_payment' ? `/acuerdos/${p.item_id}` : p.purpose === 'tanda_contribution' ? `/tandas/${p.item_id}` : p.purpose === 'tanda_share_contribution' ? `/tandas/ajenas/${p.item_id}` : `/planeacion/${p.item_id}`} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-slate-50">
                <div className="min-w-0">
                  <p className="truncate font-medium">{p.title}</p>
                  <p className="text-sm text-slate-500">
                    <span className="capitalize">{formatShortDay(p.due_date)}</span>
                    {p.is_overdue && <span className="ml-1 font-medium text-red-700">· vencido</span>}
                    {p.status === 'partial' && ' · parcial'}
                    {p.purpose === 'contribution' && ' · aportación'}
                    {p.purpose === 'debt_payment' && ' · pago de deuda'}
                    {p.purpose === 'agreement_payment' && ' · acuerdo entre ustedes'}
                    {(p.purpose === 'tanda_contribution' || p.purpose === 'tanda_share_contribution') && ' · aportación a la tanda'}
                    {p.purpose === 'card_payment' && ` · pago de tarjeta${p.cutoff_date ? ` (corte ${formatShortDay(p.cutoff_date)})` : ''}`}
                  </p>
                </div>
                <span className="tabular-nums font-semibold">
                  {p.expected_amount === null ? <span className="text-sm font-medium text-amber-700">Por definir</span> : `${p.amount_is_estimate ? '~' : ''}${formatMoney(p.pending_amount)}`}
                </span>
              </Link>
            ))}
          </div>
        )}
      </section>

      <Card className="grid grid-cols-[1fr_auto] gap-x-4 gap-y-1 text-sm">
        <span className="text-slate-600">
          {personal ? 'Te quedarían' : 'Les quedarían'} el {formatShortDay(data.horizon)}
          {personal && data.next_income ? ', con el ingreso' : ', con lo esperado'}
        </span>
        <span className="text-right font-semibold tabular-nums">{formatMoney(data.projected_at_horizon)}</span>
        <span className="col-span-2 text-xs text-slate-500">Estimado: depende de que lleguen los ingresos y se hagan los pagos esperados.</span>
        {data.receivable > 0 && <Line label={you ? 'Te deben' : personal ? 'Le deben' : 'Les deben'} value={data.receivable} />}
        {data.payable > 0 && <Line label={you ? 'Debes' : personal ? 'Debe' : 'Deben'} value={data.payable} />}
        {data.debts > 0 && <Line label="Tarjetas y préstamos" value={data.debts} />}
        {data.unused_credit > 0 && <Line label="Crédito sin usar (no cuenta)" value={data.unused_credit} tone="text-slate-500" />}
        {data.receivable > 0 && (
          <span className="col-span-2 text-xs text-slate-500">Lo que se debe no cuenta como disponible hasta que se pague.</span>
        )}
      </Card>

      {view === 'shared' && (
        <Link to="/ahorro-comun" className="block text-sm font-medium text-brand-700">Ver el historial del ahorro común</Link>
      )}
    </div>
  )
}

/** Aviso después de cada corte: capturar el estado de cuenta (G.2). */
function StatementReminders({ shared }: { shared: boolean }) {
  const lookups = useLookups()
  const commitments = useCardCommitments(todayMx())
  if (lookups.loading || !commitments.data) return null
  const sharedOwner = lookups.owners.find((o) => o.kind === 'shared')
  const pending = commitments.data.filter(
    (c) => c.needs_statement && (shared ? c.owner_id === sharedOwner?.id : c.owner_id === lookups.myOwner?.id),
  )
  if (pending.length === 0) return null
  return (
    <Notice>
      {pending.map((c) => (
        <p key={`${c.account_id}:${c.cutoff_date}`}>
          La tarjeta {c.card_name} cortó el {formatShortDay(c.cutoff_date)}.{' '}
          <Link to={`/cuentas/${c.account_id}`} className="font-medium underline">Captura su estado de cuenta</Link>
        </p>
      ))}
    </Notice>
  )
}

/** Acuerdos que esperan algo de ti: contestar una propuesta o confirmar un pago. */
function AgreementsNotice() {
  const overview = useAgreementsOverview()
  const count = overview.data?.actions_for_me ?? 0
  if (count === 0) return null
  return (
    <Notice>
      <p>{count === 1 ? 'Tienes un acuerdo por revisar.' : `Tienes ${count} acuerdos por revisar.`}</p>
      <Link to="/acuerdos" className="font-medium text-brand-700">Ver acuerdos</Link>
    </Notice>
  )
}
