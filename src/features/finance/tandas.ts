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

// ---------------------------------------------------------------------
// Tandas en las que participas (4C, espejo de
// 20261223120000_fase4c_tandas_ajenas.sql). La organiza alguien de fuera.
// ---------------------------------------------------------------------

export interface TandaShareSummary {
  id: string
  version: number
  name: string
  status: 'active' | 'closed'
  owner_id: string
  /** Es tuya (la registras tú); la otra persona solo la ve. */
  is_mine: boolean
  organizer: string
  turn_amount: number
  frequency: TandaFrequency
  first_round_on: string
  turns_count: number
  my_rounds: number[]
  /** Lo que se entrega en cada turno. */
  pot: number
  /** Lo que aportas en cada ronda (un turno por cada ronda tuya). */
  per_round: number
  balance_account_id: string
  /** Positivo: la tanda te debe. Negativo: le debes a la tanda. */
  balance: number
  contributed: number
  received: number
  written_off: number
  /** Aportaciones de rondas que ya pasaron y no has pagado. */
  overdue: number
  next_contribution: { round_no: number; due_on: string; pending: number } | null
  next_turn: { round_no: number; due_on: string; pending: number } | null
  /** Lo que todavía te deben entregar de tus turnos. */
  turns_left: number
  /** Lo máximo que se puede dar por perdido hoy (D46). */
  write_off_limit: number
}

export interface TandaShareRound {
  round_no: number
  due_on: string
  expected: number
  applied: number
  pending: number
  is_overdue: boolean
  is_my_turn: boolean
  turn_expected: number
  turn_settled: number
  turn_pending: number
}

export interface TandaShareMovement {
  id: string
  type: 'tanda_share_contribution' | 'tanda_share_payout' | 'tanda_share_loss'
  operation_date: string
  amount: number
  status: 'posted' | 'void'
  version: number
  description: string | null
  account_id: string | null
  replaces_transaction_id: string | null
  can_void: boolean
}

export type TandaShareIssue = { code: 'contributions' | 'turns' | 'balance'; amount: number }

export interface TandaShareDetail extends TandaShareSummary {
  as_of: string
  notes: string | null
  rounds: TandaShareRound[]
  movements: TandaShareMovement[]
  close_issues: TandaShareIssue[]
  can_close: boolean
}

export const tandaShareKeys = {
  overview: (h: string) => [...householdKeys.all(h), 'tanda_shares_overview'] as const,
  detail: (h: string, id: string) => [...householdKeys.all(h), 'tanda_share_detail', id] as const,
}

export function useTandaSharesOverview() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: tandaShareKeys.overview(householdId),
    queryFn: () => run<{ as_of: string; shares: TandaShareSummary[] }>(supabase.rpc('tanda_shares_overview', { p_household_id: householdId })),
  })
}

export function useTandaShareDetail(id: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: tandaShareKeys.detail(householdId, id),
    enabled: Boolean(id),
    queryFn: () => run<TandaShareDetail>(supabase.rpc('tanda_share_detail', { p_share_id: id })),
  })
}
