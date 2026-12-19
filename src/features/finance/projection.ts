import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'
import type { ViewKind } from './planning'

// ---------------------------------------------------------------------
// Proyección, "¿Qué pasa si…?" y simulador de compras (5B, espejo de
// 20261225120000_fase5b_simulador.sql). Todo se calcula en la base y nada
// se guarda; aquí solo se muestra.
// ---------------------------------------------------------------------

export type Verdict = 'ok' | 'tight' | 'not_now'

export const VERDICT_LABEL: Record<Verdict, string> = {
  ok: 'Se puede',
  tight: 'Se puede, pero queda justo',
  not_now: 'No conviene ahora',
}

export interface ProjectionItem {
  date: string
  due_date: string
  /** Con signo: positivo entra, negativo sale. */
  amount: number
  kind: string
  label: string
  source: 'scheduled' | 'card' | 'scenario'
  item_id?: string
  overdue?: boolean
  is_estimate?: boolean
}

export interface ProjectionFortnight {
  fortnight: string
  start_date: string
  end_date: string
  opening: number
  income: number
  commitments: number
  /** Lo hipotético de la quincena, con signo. */
  scenario: number
  closing: number
  lowest: number
  lowest_date: string
  below_cushion: boolean
  items?: ProjectionItem[]
}

export interface ProjectionRun {
  start: number
  cushion: number
  until: string
  lowest: number
  lowest_date: string
  lowest_fortnight: string
  below_cushion: number
  below_zero: number
  closing: number
  fortnights: ProjectionFortnight[]
}

export interface Projection extends ProjectionRun {
  view: ViewKind
  owner_id: string | null
  today: string
  real: number
  allocated: number
}

export interface ScenarioEvent {
  date: string
  amount: string
  direction: 'inflow' | 'outflow'
  label?: string
}

export interface Scenario {
  events: ScenarioEvent[]
  skip: { item_id: string; due_date: string }[]
}

export interface WhatIf {
  today: string
  events: ProjectionItem[]
  skipped: ProjectionItem[]
  without: ProjectionRun
  with: ProjectionRun
  difference: { lowest: number; closing: number }
  verdict: Verdict
}

export type AlternativeKey = 'cash' | 'card' | 'msi' | 'loan' | 'wait'

export const ALTERNATIVE_LABEL: Record<AlternativeKey, string> = {
  cash: 'De contado',
  card: 'Con tarjeta, en un pago',
  msi: 'A meses sin intereses',
  loan: 'Con un crédito',
  wait: 'Esperar y ahorrar',
}

export interface SimReason {
  code: 'goes_negative' | 'below_cushion' | 'stays_above' | 'base_negative' | 'interest' | 'beyond_horizon' | 'wait_until' | 'savings_not_used'
  amount?: number
  date?: string
  cushion?: number
  fortnights?: number
  count?: number
  saved?: number
}

export interface SimPayment {
  date: string
  amount: number
  label: string
  kind: string
  interest?: number
  cutoff_date?: string
}

export interface SimAlternative {
  key: AlternativeKey
  available: boolean
  missing?: string
  account_id?: string | null
  purchase_date: string
  upfront: number
  payments_count: number
  first_payment_date: string | null
  last_payment_date: string | null
  max_per_fortnight: number
  interest: number
  total_cost: number
  new_debt: number
  lowest: number
  lowest_date: string
  lowest_fortnight: string
  below_cushion: number
  closing: number
  verdict: Verdict
  reasons: SimReason[]
  payments: SimPayment[]
}

export interface Simulation {
  today: string
  until: string
  amount: number
  date: string
  cushion: number
  goal_id: string | null
  goal_saved: number
  base: { lowest: number; lowest_date: string; below_cushion: number; closing: number; verdict: Verdict }
  alternatives: SimAlternative[]
}

export interface SimulationInput {
  view: ViewKind
  ownerId: string | null
  amount: string
  date: string
  options: {
    card_account_id?: string
    msi_months?: number
    loan?: { down_payment: string; annual_rate: string; payments: number; frequency: 'monthly' | 'fortnightly' }
    save_per_fortnight?: string
    goal_id?: string
  }
}

export const projectionKeys = {
  projection: (h: string, view: ViewKind, ownerId: string | null) => [...householdKeys.all(h), 'projection', view, ownerId] as const,
  whatIf: (h: string, view: ViewKind, ownerId: string | null, scenario: Scenario | null) =>
    [...householdKeys.all(h), 'what_if', view, ownerId, scenario] as const,
  simulation: (h: string, input: SimulationInput | null) => [...householdKeys.all(h), 'simulate_purchase', input] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

export function useProjection(view: ViewKind, ownerId: string | null, enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: projectionKeys.projection(householdId, view, ownerId),
    enabled,
    queryFn: () => run<Projection>(supabase.rpc('projection', { p_household_id: householdId, p_view: view, p_owner_id: ownerId })),
  })
}

export function useWhatIf(view: ViewKind, ownerId: string | null, scenario: Scenario | null) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: projectionKeys.whatIf(householdId, view, ownerId, scenario),
    enabled: scenario !== null,
    queryFn: () =>
      run<WhatIf>(supabase.rpc('what_if', { p_household_id: householdId, p_view: view, p_owner_id: ownerId, p_scenario: scenario })),
  })
}

export function useSimulation(input: SimulationInput | null) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: projectionKeys.simulation(householdId, input),
    enabled: input !== null,
    queryFn: () =>
      run<Simulation>(supabase.rpc('simulate_purchase', {
        p_household_id: householdId,
        p_view: input!.view,
        p_owner_id: input!.ownerId,
        p_amount: input!.amount,
        p_date: input!.date,
        p_options: input!.options,
      })),
  })
}

// ---------------------------------------------------------------------
// Escenarios guardados (5C, espejo de 20261226120000_fase5c_escenarios.sql)
// ---------------------------------------------------------------------

export interface ScenarioSummary {
  id: string
  name: string
  view: ViewKind
  owner_id: string | null
  savings_goal_id: string | null
  goal_name: string | null
  amount: number
  purchase_date: string
  options: SimulationInput['options']
  simulated_on: string
  created_at: string
  created_by: string
  cushion: number
  can_manage: boolean
  verdicts: { key: AlternativeKey; verdict: Verdict }[]
}

export interface ScenarioAlt {
  available: boolean
  missing?: string | null
  verdict?: Verdict
  lowest?: number
  lowest_date?: string
  below_cushion?: number
  upfront?: number
  interest?: number
  total_cost?: number
  max_per_fortnight?: number
  purchase_date?: string
  payments_count?: number
}

export interface ScenarioDetail extends ScenarioSummary {
  as_of: string
  now_date: string
  date_moved: boolean
  then_result: Simulation
  now_result: Simulation | null
  now_error: string | null
  then_base: Simulation['base']
  now_base: Simulation['base'] | null
  alternatives: { key: AlternativeKey; then: ScenarioAlt | null; now: ScenarioAlt | null; lowest_change: number | null }[]
}

export interface ScenarioComparison {
  a: ScenarioSummary
  b: ScenarioSummary
  base: { a: Simulation['base']; b: Simulation['base'] }
  alternatives: { key: AlternativeKey; a: ScenarioAlt | null; b: ScenarioAlt | null; lowest_diff: number | null; total_cost_diff: number | null }[]
}

export const scenarioKeys = {
  list: (h: string, goalId: string | null) => [...householdKeys.all(h), 'purchase_scenarios', goalId] as const,
  detail: (h: string, id: string) => [...householdKeys.all(h), 'purchase_scenario_detail', id] as const,
  compare: (h: string, a: string, b: string) => [...householdKeys.all(h), 'compare_purchase_scenarios', a, b] as const,
}

export function useScenarios(goalId: string | null = null, enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: scenarioKeys.list(householdId, goalId),
    enabled,
    queryFn: () =>
      run<{ as_of: string; scenarios: ScenarioSummary[] }>(
        supabase.rpc('purchase_scenarios', { p_household_id: householdId, p_goal_id: goalId }),
      ),
  })
}

export function useScenarioDetail(id: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: scenarioKeys.detail(householdId, id),
    enabled: Boolean(id),
    queryFn: () => run<ScenarioDetail>(supabase.rpc('purchase_scenario_detail', { p_scenario_id: id })),
  })
}

export function useScenarioComparison(a: string, b: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: scenarioKeys.compare(householdId, a, b),
    enabled: Boolean(a && b),
    queryFn: () => run<ScenarioComparison>(supabase.rpc('compare_purchase_scenarios', { p_a: a, p_b: b })),
  })
}
