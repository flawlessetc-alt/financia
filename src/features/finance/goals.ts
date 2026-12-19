import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Metas y compras futuras (5A, espejo de 20261224120000_fase5a_metas.sql).
// Los importes llegan calculados por la base; aquí no se suman ni restan.
// ---------------------------------------------------------------------

export type GoalKind = 'savings' | 'purchase'
export type GoalStatus = 'active' | 'paused' | 'achieved' | 'purchased' | 'discarded'
export type GoalPriority = 'high' | 'medium' | 'low'
export type GoalPaymentMethod = 'cash' | 'card' | 'msi' | 'loan'

export const GOAL_KIND_LABEL: Record<GoalKind, string> = { savings: 'Meta de ahorro', purchase: 'Compra futura' }
export const GOAL_STATUS_LABEL: Record<GoalStatus, string> = {
  active: 'Activa',
  paused: 'En pausa',
  achieved: 'Cumplida',
  purchased: 'Comprada',
  discarded: 'Descartada',
}
export const GOAL_PRIORITY_LABEL: Record<GoalPriority, string> = { high: 'Alta', medium: 'Media', low: 'Baja' }
export const GOAL_PAYMENT_LABEL: Record<GoalPaymentMethod, string> = {
  cash: 'De contado',
  card: 'Con tarjeta',
  msi: 'A meses sin intereses',
  loan: 'Con un crédito',
}

export interface GoalSummary {
  id: string
  version: number
  kind: GoalKind
  name: string
  description: string | null
  owner_id: string
  /** De las dos (titular "Ahorro común", D48). */
  is_shared: boolean
  can_manage: boolean
  target_amount: number
  target_date: string | null
  priority: GoalPriority
  status: GoalStatus
  payment_method: GoalPaymentMethod | null
  allows_financing: boolean
  /** Apartados + cuentas dedicadas (D49). */
  saved: number
  saved_allocations: number
  saved_accounts: number
  remaining: number
  percent: number
  reached: boolean
  fortnights_left: number | null
  /** Solo informativo (D50). */
  per_fortnight: number | null
  is_late: boolean
  thinking: boolean
  think_until: string | null
  /** Ya pasaron las 24 horas: preguntar si sigue queriendo la compra. */
  think_done: boolean
  by_owner: { owner_id: string; amount: number }[]
  purchase_transaction_id: string | null
  closed_at: string | null
  created_at: string
}

export interface GoalAllocation {
  id: string
  account_id: string
  amount: number
  version: number
  released_at: string | null
  created_at: string
  can_manage: boolean
}

export interface GoalDetail extends GoalSummary {
  as_of: string
  allocations: GoalAllocation[]
  accounts: { account_id: string; balance: number; can_manage: boolean }[]
}

export const goalKeys = {
  overview: (h: string) => [...householdKeys.all(h), 'goals_overview'] as const,
  detail: (h: string, id: string) => [...householdKeys.all(h), 'goal_detail', id] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

export function useGoalsOverview() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: goalKeys.overview(householdId),
    queryFn: () => run<{ as_of: string; goals: GoalSummary[] }>(supabase.rpc('goals_overview', { p_household_id: householdId })),
  })
}

export function useGoalDetail(id: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: goalKeys.detail(householdId, id),
    enabled: Boolean(id),
    queryFn: () => run<GoalDetail>(supabase.rpc('goal_detail', { p_goal_id: id })),
  })
}
