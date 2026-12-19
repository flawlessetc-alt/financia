import { useQueryClient } from '@tanstack/react-query'
import { ChevronRight } from 'lucide-react'
import { useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import { householdKeys, useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Notice } from '@/components/ui/notice'
import { formatDay, formatShortDay } from '@/lib/dates'
import { messageFor } from '@/lib/errors'
import { formatMoney, isNegative } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { cn } from '@/lib/utils'
import {
  ALTERNATIVE_LABEL,
  type ScenarioAlt,
  type ScenarioSummary,
  useScenarioComparison,
  useScenarioDetail,
  useScenarios,
  VERDICT_LABEL,
} from './projection'
import { VerdictBadge } from './SimulatorPages'
import { Loading, PageHeader, useLookups } from './ui'

// Escenarios guardados (5C): la foto de una simulación, lo que dice hoy y
// la comparación de dos escenarios de la misma compra. Las cifras y las
// diferencias llegan calculadas por la base.

type Lookups = ReturnType<typeof useLookups>

function Money({ value }: { value: number | string | null | undefined }) {
  return <span className={cn('tabular-nums', isNegative(value ?? 0) && 'text-red-700')}>{formatMoney(value)}</span>
}

function Change({ value }: { value: number | null }) {
  if (value === null || value === undefined) return null
  if (Number(value) === 0) return <span className="text-slate-500">sin cambio</span>
  return (
    <span className={cn('tabular-nums font-medium', isNegative(value) ? 'text-red-700' : 'text-emerald-700')}>
      {isNegative(value) ? '−' : '+'}{formatMoney(String(value).replace(/^-/, ''))}
    </span>
  )
}

function whoseView(s: ScenarioSummary, lookups: Lookups): string {
  if (s.view === 'joint') return 'Juntos'
  if (s.view === 'shared') return 'Ahorro común'
  return s.owner_id === lookups.myOwner?.id ? 'Tu dinero' : (lookups.ownerById.get(s.owner_id ?? '')?.display_name ?? '—')
}

// ---------------------------------------------------------------------
// Lista
// ---------------------------------------------------------------------

export function ScenariosPage() {
  const [params] = useSearchParams()
  const goalId = params.get('meta')
  const navigate = useNavigate()
  const lookups = useLookups()
  const list = useScenarios(goalId)
  const [picked, setPicked] = useState<string[]>(params.get('comparar') ? [params.get('comparar')!] : [])

  if (lookups.loading || list.isPending) return <Loading />
  if (list.error) return <Notice tone="error">{list.error.message}</Notice>
  const items = list.data.scenarios
  const toggle = (id: string) =>
    setPicked(picked.includes(id) ? picked.filter((x) => x !== id) : [...picked.slice(-1), id])

  return (
    <div className="space-y-6">
      <PageHeader
        title="Escenarios guardados"
        description="Simulaciones que guardaste, para ver cómo cambian con el tiempo o compararlas."
        action={<Link to="/simulador"><Button size="sm" variant="outline">Nueva simulación</Button></Link>}
      />
      {items.length === 0 ? (
        <Card><CardText>Todavía no hay escenarios guardados. Simula una compra y toca "Guardar escenario".</CardText></Card>
      ) : (
        <>
          <p className="px-1 text-sm text-slate-600">Marca dos de la misma compra para compararlos.</p>
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {items.map((s) => (
              <div key={s.id} className="flex items-center gap-3 px-4 py-3" data-testid="escenario">
                <input type="checkbox" className="h-4 w-4" aria-label={`Comparar ${s.name}`}
                  checked={picked.includes(s.id)} onChange={() => toggle(s.id)} />
                <Link to={`/simulador/escenarios/${s.id}`} className="flex min-w-0 flex-1 items-center gap-3">
                  <div className="min-w-0 flex-1">
                    <p className="truncate font-medium">{s.name}</p>
                    <p className="truncate text-sm text-slate-500">
                      {formatMoney(s.amount)} el {formatShortDay(s.purchase_date)} · {whoseView(s, lookups)}
                      {s.goal_name && ` · ${s.goal_name}`} · simulado el {formatShortDay(s.simulated_on)}
                    </p>
                    <p className="truncate text-xs text-slate-500">
                      {s.verdicts.map((v) => `${ALTERNATIVE_LABEL[v.key]}: ${VERDICT_LABEL[v.verdict].toLowerCase()}`).join(' · ')}
                    </p>
                  </div>
                  <ChevronRight className="h-4 w-4 shrink-0 text-slate-400" aria-hidden />
                </Link>
              </div>
            ))}
          </div>
          <Button disabled={picked.length !== 2}
            onClick={() => navigate(`/simulador/comparar?a=${picked[0]}&b=${picked[1]}`)}>
            Comparar los dos
          </Button>
        </>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------
// Detalle: entonces contra hoy
// ---------------------------------------------------------------------

export function ScenarioDetailPage() {
  const { scenarioId = '' } = useParams()
  const lookups = useLookups()
  const detail = useScenarioDetail(scenarioId)
  const navigate = useNavigate()
  const queryClient = useQueryClient()
  const { householdId } = useMembership()
  const remove = useOperation<Record<string, unknown>, { id: string }>('delete_purchase_scenario')
  const [confirming, setConfirming] = useState(false)

  if (lookups.loading || detail.isPending) return <Loading />
  if (detail.error) return <Notice tone="error">{detail.error.message}</Notice>
  const s = detail.data

  const onDelete = async () => {
    try {
      await remove.mutateAsync({ p_scenario_id: s.id })
      await queryClient.invalidateQueries({ queryKey: householdKeys.all(householdId) })
      toast.success('Escenario borrado')
      navigate('/simulador/escenarios')
    } catch {
      /* se muestra abajo */
    }
  }

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">
          Escenario guardado · {whoseView(s, lookups)}
          {s.savings_goal_id && <> · <Link to={`/metas/${s.savings_goal_id}`} className="underline">{s.goal_name}</Link></>}
        </p>
        <h1 className="text-2xl font-semibold">{s.name}</h1>
        <p className="mt-1 text-sm text-slate-600">
          {formatMoney(s.amount)} para el {formatDay(s.purchase_date)} · simulado el {formatDay(s.simulated_on)}
        </p>
      </div>

      {s.date_moved && (
        <Notice>La fecha de compra ya pasó: lo de hoy se calcula como si compraras hoy ({formatShortDay(s.now_date)}).</Notice>
      )}
      {s.now_error && <Notice tone="error">Hoy no se puede volver a calcular: {messageFor(s.now_error)}</Notice>}

      <Card className="space-y-1" data-testid="sin-compra">
        <CardTitle>Sin la compra</CardTitle>
        <CardText>
          Cuando lo guardaste, lo más bajo era <Money value={s.then_base.lowest} />
          {s.now_base && <>; hoy es <Money value={s.now_base.lowest} /></>}.
        </CardText>
      </Card>

      {s.alternatives.filter((a) => a.then?.available).map((a) => (
        <Card key={a.key} className="space-y-2" data-testid={`entonces-hoy-${a.key}`}>
          <CardTitle>{ALTERNATIVE_LABEL[a.key]}</CardTitle>
          <div className="flex flex-wrap items-center gap-2 text-sm">
            <span className="text-slate-500">Entonces</span>{a.then?.verdict && <VerdictBadge verdict={a.then.verdict} />}
            {a.now?.available && a.now.verdict && <><span className="text-slate-500">Hoy</span><VerdictBadge verdict={a.now.verdict} /></>}
          </div>
          <CardText>
            Cuando lo guardaste te quedaban <Money value={a.then?.lowest} /> en el punto más bajo
            {a.now?.available ? <>; hoy, <Money value={a.now.lowest} /> (<Change value={a.lowest_change} />).</> : '.'}
          </CardText>
          <CardText>Costo total: {formatMoney(a.then?.total_cost)}{a.now?.available && Number(a.now.total_cost) !== Number(a.then?.total_cost) && ` (hoy ${formatMoney(a.now.total_cost)})`}</CardText>
        </Card>
      ))}

      <div className="flex flex-wrap gap-2">
        <Link to={`/simulador/escenarios?comparar=${s.id}${s.savings_goal_id ? `&meta=${s.savings_goal_id}` : ''}`}>
          <Button variant="outline">Comparar con otro</Button>
        </Link>
        {s.can_manage && !confirming && <Button variant="ghost" onClick={() => setConfirming(true)}>Borrar escenario</Button>}
      </div>
      {confirming && (
        <Card className="space-y-3">
          <CardText>¿Borrar este escenario? No cambia ningún movimiento ni saldo; queda registrado en el historial.</CardText>
          {remove.error && <Notice tone="error">{remove.error.message}</Notice>}
          <div className="flex gap-2">
            <Button variant="destructive" loading={remove.isPending} onClick={onDelete}>Sí, borrar</Button>
            <Button variant="ghost" onClick={() => setConfirming(false)}>Cancelar</Button>
          </div>
        </Card>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------
// Comparar dos escenarios de la misma compra
// ---------------------------------------------------------------------

function AltCell({ alt }: { alt: ScenarioAlt | null }) {
  if (!alt?.available) return <span className="text-sm text-slate-400">No se simuló</span>
  return (
    <div className="space-y-1 text-sm">
      {alt.verdict && <VerdictBadge verdict={alt.verdict} />}
      <p>Lo más bajo <Money value={alt.lowest} /></p>
      <p>Costo {formatMoney(alt.total_cost)}</p>
    </div>
  )
}

export function CompareScenariosPage() {
  const [params] = useSearchParams()
  const a = params.get('a') ?? ''
  const b = params.get('b') ?? ''
  const comparison = useScenarioComparison(a, b)
  if (comparison.isPending) return <Loading />
  if (comparison.error) {
    return (
      <div className="space-y-4">
        <Notice tone="error">{comparison.error.message}</Notice>
        <Link to="/simulador/escenarios"><Button variant="outline">Volver a los escenarios</Button></Link>
      </div>
    )
  }
  const c = comparison.data
  return (
    <div className="space-y-6">
      <PageHeader title="Comparar escenarios" description={c.a.goal_name ? `De la compra ${c.a.goal_name}.` : undefined} />
      <div className="grid grid-cols-2 gap-3">
        {[c.a, c.b].map((s) => (
          <Card key={s.id} className="space-y-1">
            <Link to={`/simulador/escenarios/${s.id}`} className="font-semibold underline">{s.name}</Link>
            <CardText>{formatMoney(s.amount)} el {formatShortDay(s.purchase_date)}</CardText>
            <CardText>Simulado el {formatShortDay(s.simulated_on)}</CardText>
          </Card>
        ))}
      </div>
      {c.alternatives.filter((x) => x.a?.available || x.b?.available).map((x) => (
        <Card key={x.key} className="space-y-3" data-testid={`comparar-${x.key}`}>
          <CardTitle>{ALTERNATIVE_LABEL[x.key]}</CardTitle>
          <div className="grid grid-cols-2 gap-3">
            <AltCell alt={x.a} />
            <AltCell alt={x.b} />
          </div>
          {x.lowest_diff !== null && (
            <CardText>
              Con "{c.b.name}", lo más bajo cambia <Change value={x.lowest_diff} /> y el costo <Change value={x.total_cost_diff} />.
            </CardText>
          )}
        </Card>
      ))}
    </div>
  )
}
