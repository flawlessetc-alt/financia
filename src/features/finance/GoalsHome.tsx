import { Link } from 'react-router'
import { Notice } from '@/components/ui/notice'
import { formatMoney } from '@/lib/money'
import { useGoalsOverview } from './goals'
import { useLookups } from './ui'

// Piezas pequeñas de metas que usan otras pantallas (Inicio, cuentas).

export function ProgressBar({ percent }: { percent: number }) {
  return (
    <div className="h-2 overflow-hidden rounded-full bg-slate-100" role="progressbar" aria-valuenow={percent} aria-valuemin={0} aria-valuemax={100}>
      <div className="h-full rounded-full bg-brand-600" style={{ width: `${percent}%` }} />
    </div>
  )
}

/** En Inicio: la meta activa más importante y el aviso de las 24 horas. */
export function GoalsHomeCard() {
  const lookups = useLookups()
  const overview = useGoalsOverview()
  if (lookups.loading || !overview.data) return null
  const active = overview.data.goals.filter((g) => g.status === 'active')
  const decide = active.filter((g) => g.think_done && g.can_manage)
  const top = active[0]
  if (!top) return null
  return (
    <section className="space-y-2" aria-label="Metas">
      {decide.map((g) => (
        <Notice key={g.id}>
          <p data-testid="aviso-24h">
            Ya pasaron 24 horas: ¿sigues queriendo comprar {g.name}?{' '}
            <Link to={`/metas/${g.id}`} className="font-medium text-brand-700">Decidir</Link>
          </p>
        </Notice>
      ))}
      <div className="flex items-baseline justify-between">
        <h2 className="text-lg font-semibold">Metas</h2>
        <Link to="/metas" className="text-sm font-medium text-brand-700">Ver todas</Link>
      </div>
      <Link to={`/metas/${top.id}`} className="block space-y-2 rounded-2xl border border-slate-200 bg-white px-4 py-3 hover:bg-slate-50" data-testid="meta-inicio">
        <div className="flex items-baseline justify-between gap-2">
          <p className="font-medium">{top.name}</p>
          <p className="text-sm tabular-nums">{formatMoney(top.saved)} de {formatMoney(top.target_amount)}</p>
        </div>
        <ProgressBar percent={top.percent} />
        <p className="text-sm text-slate-500">
          Faltan {formatMoney(top.remaining)}{top.per_fortnight !== null && ` · aparta ${formatMoney(top.per_fortnight)} por quincena`}
        </p>
      </Link>
    </section>
  )
}

/** Enlace a la meta de un apartado o de una cuenta dedicada. */
export function GoalLink({ goalId, prefix }: { goalId: string; prefix: string }) {
  const overview = useGoalsOverview()
  const goal = overview.data?.goals.find((x) => x.id === goalId)
  return (
    <Link to={`/metas/${goalId}`} className="font-medium text-brand-700">{prefix} {goal?.name ?? 'una meta'}</Link>
  )
}
