import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'
import type { OccurrenceStatus, Recurrence } from './planning'

// ---------------------------------------------------------------------
// Tipos (espejo de supabase/migrations/20261218120000_fase3a_deudas.sql)
// Los importes llegan calculados por la base; aquí no se suman ni restan.
// "owed" positivo = lo que se debe.
// ---------------------------------------------------------------------

export type DebtStatus = 'active' | 'overdue' | 'paid' | 'closed'

export interface DebtSchedule {
  item_id: string
  version: number
  expected_amount: number | null
  recurrence: Recurrence
  starts_on: string
  ends_on: string | null
  account_id: string | null
}

export interface DebtNextPayment {
  due_date: string
  expected_amount: number | null
  pending_amount: number
  status: OccurrenceStatus
  occurrence_version: number
}

export interface Debt {
  id: string
  version: number
  account_id: string
  name: string
  kind: 'loan' | 'external_balance'
  owner_id: string
  archived: boolean
  creditor: string | null
  original_amount: number | null
  annual_rate: number | null
  contracted_on: string | null
  maturity_on: string | null
  notes: string | null
  owed: number
  capital_paid: number
  interest_paid: number
  payments_count: number
  last_payment_on: string | null
  overdue_count: number
  overdue_amount: number
  status: DebtStatus
  suggested_interest: number | null
  schedule: DebtSchedule | null
  next_payment: DebtNextPayment | null
}

export interface DebtsOverview {
  as_of: string
  total_owed: number
  by_owner: { owner_id: string; owed: number }[]
  debts: Debt[]
  cards: { account_id: string; name: string; owner_id: string; owed: number }[]
}

export interface DebtPayment {
  payment_group: string
  operation_date: string
  total: number
  capital: number
  interest: number
  account_id: string
  status: 'posted' | 'void' | 'partial_void'
  recorded_by: string
  recorded_at: string
  capital_transaction_id: string | null
  interest_transaction_id: string | null
  due_date: string | null
}

// ---------------------------------------------------------------------
// Consultas (bajo householdKeys.all → el tiempo real las refresca)
// ---------------------------------------------------------------------

export const debtKeys = {
  overview: (h: string) => [...householdKeys.all(h), 'debts_overview'] as const,
  payments: (h: string, debtId: string) => [...householdKeys.all(h), 'debt_payments', debtId] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

/** Todas las deudas del espacio, con su resumen calculado por la base. */
export function useDebtsOverview(enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: debtKeys.overview(householdId),
    enabled,
    queryFn: () => run<DebtsOverview>(supabase.rpc('debts_overview', { p_household_id: householdId })),
  })
}

/** Pagos de una deuda (capital + intereses por pago). */
export function useDebtPayments(debtId: string | undefined) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: debtKeys.payments(householdId, debtId ?? ''),
    enabled: Boolean(debtId),
    queryFn: () => run<DebtPayment[]>(supabase.rpc('debt_payments', { p_debt_id: debtId, p_limit: 50 })),
  })
}

// ---------------------------------------------------------------------
// Etiquetas
// ---------------------------------------------------------------------

export const DEBT_STATUS_LABEL: Record<DebtStatus, string> = {
  active: 'Al corriente',
  overdue: 'Con pagos vencidos',
  paid: 'Liquidada',
  closed: 'Archivada',
}

export const DEBT_KIND_LABEL: Record<Debt['kind'], string> = {
  loan: 'Préstamo de banco o financiera',
  external_balance: 'Deuda con una persona o negocio',
}

/** Tasa anual como texto ("24 % anual"), sin aritmética. */
export function rateText(rate: number | null): string | null {
  if (rate === null || rate === undefined) return null
  const text = String(rate)
  return `${text.includes('.') ? text.replace(/0+$/, '').replace(/\.$/, '') : text} % anual`
}
