import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Tipos (espejo de supabase/migrations/20261221120000_fase4a_tandas.sql y
// 20261222120000_fase4b_tandas_calendario.sql)
// Los importes llegan calculados por la base; aquí no se suman ni restan.
// ---------------------------------------------------------------------

export type TandaFrequency = 'weekly' | 'biweekly' | 'semimonthly' | 'monthly'

export const TANDA_FREQUENCY_LABEL: Record<TandaFrequency, string> = {
  weekly: 'Semanal',
  biweekly: 'Catorcenal (cada 14 días)',
  semimonthly: 'Quincenal (15 y fin de mes)',
  monthly: 'Mensual',
}

export interface TandaSummary {
  id: string
  version: number
  name: string
  status: 'active' | 'closed'
  admin_member_id: string
  is_admin: boolean
  turn_amount: number
  frequency: TandaFrequency
  first_round_on: string
  turns_count: number
  /** Lo que se entrega en cada ronda (calculado por la base). */
  pot: number
  /** Dinero de la tanda que hay hoy en su caja. */
  custody: number
  held_in_account_id: string
  delivered_count: number
  next_round: { round_no: number; due_on: string; recipient: string } | null
  my_member_id: string | null
  /** Lo que no se ha aportado de rondas cuya fecha ya pasó (D42). */
  shortfall: number
  ready_to_close: boolean
}

export interface CustodyByAccount {
  account_id: string
  amount: number
  tandas: string[]
}

export interface TandasOverview {
  as_of: string
  tandas: TandaSummary[]
  custody_by_account: CustodyByAccount[]
}

export interface TandaMember {
  id: string
  name: string
  owner_id: string | null
  counterparty_id: string | null
  member_id: string | null
  is_me: boolean
  /** Es quien administra la tanda. */
  is_admin: boolean
  turns: number
  per_round: number
  contributed: number
  received: number
  /** Positivo: la tanda le debe. Negativo: le debe a la tanda. */
  tanda_owes: number
  /** Lo que debía haber aportado hasta hoy. */
  expected_to_date: number
  /** Lo que le falta aportar de rondas que ya llegaron (incluye la de hoy). */
  due_now: number
  /** Faltante: lo pendiente de rondas cuya fecha ya pasó. */
  shortfall: number
  /** Lo que le cubrió quien administra (E.10). */
  covered: number
  /** Persona de fuera: lo que le debe a quien administra por lo cubierto. */
  owes_admin: number | null
}

export interface TandaCell {
  tanda_member_id: string
  expected: number
  applied: number
  pending: number
  is_shortfall: boolean
}

export interface TandaRound {
  round_no: number
  due_on: string
  turn_id: string
  tanda_member_id: string
  recipient: string
  /** Bolsa de la ronda. */
  expected: number
  /** Aportado y aplicado a esta ronda. */
  received: number
  shortfall: number
  delivered: number
  /** Lo que falta entregar de la bolsa. */
  remaining: number
  status: 'delivered' | 'partial' | 'pending'
  payout: { transaction_id: string; amount: number; operation_date: string; version: number } | null
  payouts: { transaction_id: string; amount: number; operation_date: string }[]
  cells: TandaCell[]
}

export interface TandaMovement {
  id: string
  type: 'custody_receipt' | 'tanda_contribution' | 'tanda_payout' | 'tanda_cover'
  operation_date: string
  amount: number
  status: 'posted' | 'void'
  version: number
  description: string | null
  tanda_member_id: string
  round_no: number | null
  account_id: string | null
  recorded_by: string
  created_at: string
  can_void: boolean
}

export interface TandaDetail {
  id: string
  version: number
  name: string
  status: 'active' | 'closed'
  notes: string | null
  admin_member_id: string
  is_admin: boolean
  turn_amount: number
  frequency: TandaFrequency
  first_round_on: string
  turns_count: number
  pot: number
  fund_owner_id: string
  custody_account_id: string
  held_in_account_id: string
  custody: number
  as_of: string
  members: TandaMember[]
  rounds: TandaRound[]
  movements: TandaMovement[]
  reconciliation: {
    expected_to_date: number
    received: number
    delivered: number
    shortfall: number
    custody: number
    custody_matches: boolean
  }
  /** Lo que falta para poder cerrarla (vacío = se puede). */
  close_issues: CloseIssue[]
  can_close: boolean
}

export type CloseIssue =
  | { code: 'round'; round_no: number; missing: number }
  | { code: 'custody'; amount: number }
  | { code: 'member'; tanda_member_id: string; name: string; tanda_owes: number }

// ---------------------------------------------------------------------
// Consultas (bajo householdKeys.all → el tiempo real las refresca)
// ---------------------------------------------------------------------

export const tandaKeys = {
  overview: (h: string) => [...householdKeys.all(h), 'tandas_overview'] as const,
  detail: (h: string, id: string) => [...householdKeys.all(h), 'tanda_detail', id] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

/** Tandas del espacio y el dinero de tandas guardado en cada cuenta (DSP-09). */
export function useTandasOverview() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: tandaKeys.overview(householdId),
    queryFn: () => run<TandasOverview>(supabase.rpc('tandas_overview', { p_household_id: householdId })),
  })
}

export function useTandaDetail(id: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: tandaKeys.detail(householdId, id),
    enabled: Boolean(id),
    queryFn: () => run<TandaDetail>(supabase.rpc('tanda_detail', { p_tanda_id: id })),
  })
}
