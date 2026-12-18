import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Tipos (espejo de supabase/migrations/20261216120000_fase2c_tarjetas.sql)
// Los importes llegan calculados por la base; aquí no se suman ni restan.
// ---------------------------------------------------------------------

export type DueRule = 'days_after_cutoff' | 'fixed_day'
export type CycleStatus = 'superseded' | 'future' | 'open' | 'paid' | 'overdue' | 'statement' | 'closed'

export interface CardCycle {
  period_start: string
  cutoff_date: string
  due_date: string
  statement_id: string | null
  has_statement: boolean
  statement_amount: number | null
  regular_charges: number
  installments: number
  payments_applied: number
  amount_due: number
  pending: number
  status: CycleStatus
  is_estimate: boolean
  needs_statement: boolean
}

export interface CardPlan {
  id: string
  description: string
  total_amount: number
  installments_count: number
  installment_amount: number
  last_installment_amount: number
  first_cutoff_date: string
  is_existing: boolean
  /** closed: terminó por adelanto, devolución o reestructura (3C). */
  status: 'active' | 'closed' | 'cancelled'
  version: number
  /** La compra original (también en los planes que salieron de ella). */
  transaction_id: string | null
  origin_plan_id?: string | null
  replaces_plan_id?: string | null
  closed_on?: string | null
  close_reason?: PlanCloseReason | null
  closing_transaction_id?: string | null
  /** Desde qué fecha se puede adelantar, devolver o reestructurar. */
  change_from?: string | null
  billed_count: number
  remaining_count: number
  remaining_amount: number
  next_cutoff: string | null
  last_cutoff: string | null
}

export type PlanCloseReason = 'advance' | 'refund' | 'restructure'

export const PLAN_CLOSE_LABEL: Record<PlanCloseReason, string> = {
  advance: 'Adelanto',
  refund: 'Devolución',
  restructure: 'Reestructura',
}

export interface CardOverview {
  account_id: string
  name: string
  owner_id: string
  as_of: string
  cutoff_day: number
  due_rule: DueRule
  due_value: number
  credit_limit: number | null
  starts_on: string
  version: number
  debt: number
  balance: number
  unused_credit: number | null
  cycles: CardCycle[]
  plans: CardPlan[]
}

export interface CardStatement {
  id: string
  account_id: string
  cutoff_date: string
  due_date: string
  no_interest_payment: number
  minimum_payment: number | null
  statement_balance: number | null
  interest_transaction_id: string | null
  version: number
}

export interface CardCommitment {
  account_id: string
  card_name: string
  owner_id: string
  period_start: string
  cutoff_date: string
  due_date: string
  amount_due: number
  payments_applied: number
  pending: number
  status: CycleStatus
  is_estimate: boolean
  needs_statement: boolean
}

// ---------------------------------------------------------------------
// Consultas (bajo householdKeys.all → el tiempo real las refresca)
// ---------------------------------------------------------------------

export const cardKeys = {
  overview: (h: string, id: string) => [...householdKeys.all(h), 'card_overview', id] as const,
  statements: (h: string, id: string) => [...householdKeys.all(h), 'card_statements', id] as const,
  commitments: (h: string, until: string) => [...householdKeys.all(h), 'card_commitments', until] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

/** Resumen de una tarjeta: deuda, ciclos y MSI, calculado por la base (G.2). */
export function useCardOverview(accountId: string, enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: cardKeys.overview(householdId, accountId),
    enabled,
    queryFn: () => run<CardOverview>(supabase.rpc('card_overview', { p_account_id: accountId })),
  })
}

/** Estados de cuenta capturados de una tarjeta (para corregirlos). */
export function useCardStatements(accountId: string, enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: cardKeys.statements(householdId, accountId),
    enabled,
    queryFn: () =>
      run<CardStatement[]>(
        supabase.from('card_statements')
          .select('id, account_id, cutoff_date, due_date, no_interest_payment, minimum_payment, statement_balance, interest_transaction_id, version')
          .eq('household_id', householdId).eq('account_id', accountId).order('cutoff_date', { ascending: false }),
      ),
  })
}

/** Pagos de tarjeta pendientes hasta una fecha y cortes que esperan su estado de cuenta. */
export function useCardCommitments(until: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: cardKeys.commitments(householdId, until),
    queryFn: () => run<CardCommitment[]>(supabase.rpc('card_commitments', { p_household_id: householdId, p_until: until })),
  })
}

// ---------------------------------------------------------------------
// Etiquetas
// ---------------------------------------------------------------------

export const CYCLE_STATUS_LABEL: Record<CycleStatus, string> = {
  superseded: 'Incluido en el siguiente estado de cuenta',
  future: 'Ciclo futuro',
  open: 'Ciclo abierto',
  paid: 'Pagado',
  overdue: 'Vencido',
  statement: 'Por pagar',
  closed: 'Cerrado: falta el estado de cuenta',
}

export function dueRuleText(rule: DueRule, value: number): string {
  return rule === 'days_after_cutoff' ? `${value} días después del corte` : `el día ${value}`
}

/** Opciones de meses sin intereses más comunes. */
export const MSI_MONTHS = [3, 6, 9, 10, 12, 13, 15, 18, 20, 24, 36, 48]
