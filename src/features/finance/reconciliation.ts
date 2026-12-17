import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Conciliación e historial por cuenta (Fase 2D). Los importes llegan
// calculados por la base, en lenguaje cotidiano (tarjeta: lo que debes).
// ---------------------------------------------------------------------

export interface Reconciliation {
  id: string
  statement_date: string
  bank_balance: number
  app_balance: number
  difference: number
  adjustment_transaction_id: string | null
  status: 'active' | 'undone'
  notes: string | null
  reconciled_by: string
  created_at: string
  undone_at: string | null
  version: number
  is_latest: boolean
  /** Cuánto cambió la cuenta en lo ya conciliado (0 = sigue cuadrando). */
  drift: number | null
}

export interface ReconciliationOverview {
  account_id: string
  kind: string
  date: string
  balance_at_date: number
  reconciled_until: string | null
  reconciliations: Reconciliation[]
}

export interface AccountHistoryRow {
  id: number
  table_name: string
  record_id: string
  action: 'insert' | 'update' | 'delete'
  actor_member_id: string | null
  occurred_at: string
  old_values: Record<string, unknown> | null
  new_values: Record<string, unknown> | null
}

export const reconciliationKeys = {
  overview: (h: string, id: string, date: string) => [...householdKeys.all(h), 'reconciliation', id, date] as const,
  until: (h: string) => [...householdKeys.all(h), 'reconciled_until'] as const,
  history: (h: string, id: string) => [...householdKeys.all(h), 'account_history', id] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

/** Estado de conciliación de una cuenta y su saldo (según la app) a una fecha. */
export function useReconciliationOverview(accountId: string, date: string, enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: reconciliationKeys.overview(householdId, accountId, date),
    enabled,
    queryFn: () =>
      run<ReconciliationOverview>(supabase.rpc('account_reconciliation_overview', { p_account_id: accountId, p_date: date })),
  })
}

/**
 * Fecha hasta la que cada cuenta está conciliada (D10). Solo compara fechas:
 * un movimiento con fecha igual o anterior ya no se edita, se reemplaza.
 */
export function useReconciledUntil() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: reconciliationKeys.until(householdId),
    queryFn: async () => {
      const rows = await run<{ account_id: string; statement_date: string }[]>(
        supabase.from('account_reconciliations').select('account_id, statement_date')
          .eq('household_id', householdId).eq('status', 'active'),
      )
      const map = new Map<string, string>()
      for (const r of rows) {
        const current = map.get(r.account_id)
        if (!current || r.statement_date > current) map.set(r.account_id, r.statement_date)
      }
      return map
    },
  })
}

export function isReconciled(until: Map<string, string> | undefined, accountId: string | null | undefined, date: string): boolean {
  if (!until || !accountId) return false
  const limit = until.get(accountId)
  return Boolean(limit && date <= limit)
}

/** Historial de cambios de una cuenta: la cuenta, sus movimientos y conciliaciones. */
export function useAccountHistory(accountId: string, enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: reconciliationKeys.history(householdId, accountId),
    enabled,
    queryFn: () => run<AccountHistoryRow[]>(supabase.rpc('account_history', { p_account_id: accountId, p_limit: 100 })),
  })
}

export const RECONCILABLE_KINDS = ['cash', 'checking', 'savings', 'credit_card', 'loan']
