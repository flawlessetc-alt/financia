import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Tipos (espejo de las tablas de supabase/migrations)
// ---------------------------------------------------------------------

export type OwnerKind = 'member' | 'shared' | 'fund'
export interface Owner {
  id: string
  kind: OwnerKind
  member_id: string | null
  display_name: string
  status: 'active' | 'closed'
}

export type AccountKind = 'cash' | 'checking' | 'savings' | 'credit_card' | 'loan' | 'owner_balance' | 'external_balance' | 'custody_cash'
export interface Account {
  id: string
  name: string
  kind: AccountKind
  owner_id: string
  is_liquid: boolean
  counterpart_owner_id: string | null
  counterparty_id: string | null
  institution: string | null
  last4: string | null
  archived_at: string | null
  version: number
  /** Cuenta de ahorro dedicada a una meta (D49). */
  savings_goal_id?: string | null
}

export interface Category {
  id: string
  name: string
  kind: 'income' | 'expense' | 'owner_transfer' | 'opening_balance' | 'adjustment'
  system_key: string | null
  is_member_internal: boolean
  archived_at: string | null
  version: number
}

export type TransactionType =
  | 'income' | 'expense' | 'transfer' | 'owner_contribution' | 'owner_withdrawal' | 'member_support'
  | 'card_payment' | 'loan_given' | 'loan_payment' | 'settlement' | 'paid_on_behalf' | 'opening_balance'
  | 'card_charge' | 'loan_received' | 'tanda_contribution' | 'tanda_payout' | 'custody_receipt' | 'tanda_cover' | 'adjustment'
  | 'tanda_share_contribution' | 'tanda_share_payout' | 'tanda_share_loss'
  | 'refund' | 'forgiveness'

export interface Transaction {
  id: string
  type: TransactionType
  operation_date: string
  amount: number
  account_id: string
  to_account_id: string | null
  category_id: string | null
  description: string | null
  notes: string | null
  status: 'posted' | 'void'
  void_reason: string | null
  voided_at: string | null
  recorded_by: string
  updated_by: string
  recorded_at: string
  updated_at: string
  version: number
  /** Compra a meses sin intereses (D30: solo se editan descripción, categoría y notas). */
  installment_plan_id: string | null
  /** Movimiento anulado al que este corrige (E.13). */
  replaces_transaction_id: string | null
  debt_id?: string | null
  debt_payment_group?: string | null
  agreement_id?: string | null
  /** Adelanto o devolución que cerró un plan MSI (3C, D37, D38). */
  closes_plan_id?: string | null
  /** Compra que esta devolución regresa (D38). */
  refund_of_transaction_id?: string | null
  tanda_id?: string | null
  /** Tanda ajena en la que participas (4C). */
  tanda_share_id?: string | null
}

export interface Entry {
  id: string
  transaction_id: string
  account_id: string | null
  category_id: string | null
  owner_id: string
  amount: number
}

export interface OwnerTotal {
  owner_id: string
  liquid: number
  savings: number
  debts: number
  receivable: number
  payable: number
  net_worth: number
}

export interface Proposal {
  id: string
  transaction_id: string
  base_version: number
  action: 'edit' | 'void'
  proposed: Record<string, string | number | null>
  message: string | null
  status: 'pending' | 'accepted' | 'rejected' | 'cancelled'
  proposed_by: string
  resolved_by: string | null
  resolved_at: string | null
  resolution_note: string | null
  created_at: string
  version: number
}

export interface MemberName {
  id: string
  display_name: string
}

export interface SharedMonth {
  month_start: string
  closing_balance: number
  contributions: Record<string, number>
  withdrawals: Record<string, number>
  income: number
  expenses: number
}

/** Tipo de captura (lo que la persona eligió) a partir del tipo guardado. */
export type CaptureKind = 'income' | 'expense' | 'transfer' | 'contribution' | 'withdrawal' | 'support' | 'loan' | 'repayment' | 'opening'
export function kindOfType(type: TransactionType): CaptureKind | null {
  switch (type) {
    case 'opening_balance': return 'opening'
    case 'income': return 'income'
    case 'expense': return 'expense'
    case 'transfer': case 'card_payment': case 'loan_payment': return 'transfer'
    case 'owner_contribution': return 'contribution'
    case 'owner_withdrawal': return 'withdrawal'
    case 'member_support': return 'support'
    case 'loan_given': case 'paid_on_behalf': return 'loan'
    case 'settlement': return 'repayment'
    default: return null
  }
}

// ---------------------------------------------------------------------
// Claves de consulta (bajo householdKeys.all → el tiempo real las refresca)
// ---------------------------------------------------------------------

export const financeKeys = {
  owners: (h: string) => [...householdKeys.all(h), 'owners'] as const,
  accounts: (h: string) => [...householdKeys.all(h), 'accounts'] as const,
  balances: (h: string) => [...householdKeys.all(h), 'balances'] as const,
  categories: (h: string) => [...householdKeys.all(h), 'categories'] as const,
  ownerTotals: (h: string) => [...householdKeys.all(h), 'owner_totals'] as const,
  memberNames: (h: string) => [...householdKeys.all(h), 'member_names'] as const,
  transactions: (h: string, filters: object) => [...householdKeys.all(h), 'transactions', filters] as const,
  transaction: (h: string, id: string) => [...householdKeys.all(h), 'transaction', id] as const,
  accountEntries: (h: string, id: string) => [...householdKeys.all(h), 'account_entries', id] as const,
  history: (h: string, table: string, id: string) => [...householdKeys.all(h), 'history', table, id] as const,
  proposals: (h: string) => [...householdKeys.all(h), 'proposals'] as const,
  sharedHistory: (h: string) => [...householdKeys.all(h), 'shared_history'] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

// ---------------------------------------------------------------------
// Consultas
// ---------------------------------------------------------------------

export function useOwners() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.owners(householdId),
    queryFn: () =>
      run<Owner[]>(
        supabase.from('economic_owners').select('id, kind, member_id, display_name, status')
          .eq('household_id', householdId).order('kind', { ascending: false }).order('display_name'),
      ),
  })
}

export function useAccounts() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.accounts(householdId),
    queryFn: () =>
      run<Account[]>(
        supabase.from('accounts')
          .select('id, name, kind, owner_id, is_liquid, counterpart_owner_id, counterparty_id, institution, last4, archived_at, version, savings_goal_id')
          .eq('household_id', householdId).order('name'),
      ),
  })
}

/** Saldos calculados por la base, como mapa cuenta → saldo. */
export function useBalances() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.balances(householdId),
    queryFn: async () => {
      const rows = await run<{ account_id: string; balance: number }[]>(
        supabase.from('account_balances').select('account_id, balance').eq('household_id', householdId),
      )
      return new Map(rows.map((r) => [r.account_id, r.balance]))
    },
  })
}

export function useCategories() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.categories(householdId),
    queryFn: () =>
      run<Category[]>(
        supabase.from('categories').select('id, name, kind, system_key, is_member_internal, archived_at, version')
          .eq('household_id', householdId).order('name'),
      ),
  })
}

export function useOwnerTotals() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.ownerTotals(householdId),
    queryFn: async () => {
      const rows = await run<OwnerTotal[]>(
        supabase.from('owner_totals').select('owner_id, liquid, savings, debts, receivable, payable, net_worth')
          .eq('household_id', householdId),
      )
      return new Map(rows.map((r) => [r.owner_id, r]))
    },
  })
}

/** Nombres de integrantes (actuales y anteriores) para el historial. */
export function useMemberNames() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.memberNames(householdId),
    queryFn: async () => {
      const rows = await run<{ id: string; status?: string; profiles: { display_name: string } | null }[]>(
        supabase.from('household_members').select('id, status, profiles(display_name)').eq('household_id', householdId),
      )
      // L.2: quien salió sigue apareciendo en el historial como ex-integrante.
      return new Map(rows.map((r) => {
        const name = r.profiles?.display_name ?? 'Integrante'
        return [r.id, r.status && r.status !== 'active' ? `${name} (ex-integrante)` : name]
      }))
    },
  })
}

export interface TransactionFilters {
  accountId?: string
  ownerId?: string
  categoryId?: string
  includeVoid?: boolean
  limit: number
}

const TX_COLUMNS =
  'id, type, operation_date, amount, account_id, to_account_id, category_id, description, notes, status, void_reason, voided_at, recorded_by, updated_by, recorded_at, updated_at, version, installment_plan_id, replaces_transaction_id, debt_id, debt_payment_group, agreement_id, closes_plan_id, refund_of_transaction_id, tanda_id, tanda_share_id'

export function useTransactions(filters: TransactionFilters) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.transactions(householdId, filters),
    queryFn: async () => {
      let query = supabase.from('transactions').select(TX_COLUMNS).eq('household_id', householdId)
      if (!filters.includeVoid) query = query.eq('status', 'posted')
      if (filters.accountId) query = query.or(`account_id.eq.${filters.accountId},to_account_id.eq.${filters.accountId}`)
      if (filters.categoryId) query = query.eq('category_id', filters.categoryId)
      if (filters.ownerId) {
        // Movimientos con alguna línea del titular (lo calcula la base).
        const ids = await run<{ transaction_id: string }[]>(
          supabase.from('transaction_entries').select('transaction_id').eq('household_id', householdId)
            .eq('owner_id', filters.ownerId).not('account_id', 'is', null),
        )
        const unique = [...new Set(ids.map((r) => r.transaction_id))]
        if (unique.length === 0) return []
        query = query.in('id', unique.slice(0, 500))
      }
      return run<Transaction[]>(
        query.order('operation_date', { ascending: false }).order('recorded_at', { ascending: false }).limit(filters.limit),
      )
    },
  })
}

export function useTransaction(id: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.transaction(householdId, id),
    queryFn: async () => {
      const tx = await run<Transaction | null>(
        supabase.from('transactions').select(TX_COLUMNS).eq('household_id', householdId).eq('id', id).maybeSingle(),
      )
      if (!tx) return null
      const entries = await run<Entry[]>(
        supabase.from('transaction_entries').select('id, transaction_id, account_id, category_id, owner_id, amount')
          .eq('transaction_id', id),
      )
      return { tx, entries }
    },
  })
}

/** Líneas de una cuenta (importe con signo calculado por la base). */
export function useAccountEntries(accountId: string, limit = 200) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: [...financeKeys.accountEntries(householdId, accountId), limit],
    queryFn: async () => {
      const rows = await run<(Entry & { created_at: string; transactions: Transaction })[]>(
        supabase.from('transaction_entries')
          .select(`id, transaction_id, account_id, category_id, owner_id, amount, created_at, transactions!inner(${TX_COLUMNS})`)
          .eq('household_id', householdId).eq('account_id', accountId).eq('transactions.status', 'posted')
          .order('created_at', { ascending: false })
          .limit(limit),
      )
      // Orden por fecha de operación (texto YYYY-MM-DD), lo más reciente primero.
      return rows.sort((a, b) =>
        b.transactions.operation_date.localeCompare(a.transactions.operation_date) ||
        b.transactions.recorded_at.localeCompare(a.transactions.recorded_at),
      )
    },
  })
}

export interface HistoryRow {
  id: number
  action: string
  actor_member_id: string | null
  occurred_at: string
  old_values: Record<string, unknown> | null
  new_values: Record<string, unknown> | null
}

export function useHistory(table: string, recordId: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.history(householdId, table, recordId),
    queryFn: () =>
      run<HistoryRow[]>(
        supabase.from('audit_logs').select('id, action, actor_member_id, occurred_at, old_values, new_values')
          .eq('household_id', householdId).eq('table_name', table).eq('record_id', recordId)
          .order('occurred_at', { ascending: false }).limit(50),
      ),
  })
}

export function useProposals() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: financeKeys.proposals(householdId),
    queryFn: () =>
      run<Proposal[]>(
        supabase.from('correction_proposals')
          .select('id, transaction_id, base_version, action, proposed, message, status, proposed_by, resolved_by, resolved_at, resolution_note, created_at, version')
          .eq('household_id', householdId).order('created_at', { ascending: false }).limit(100),
      ),
  })
}

export function useSharedHistory(months = 12) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: [...financeKeys.sharedHistory(householdId), months],
    queryFn: () =>
      run<SharedMonth[]>(supabase.rpc('shared_savings_history', { p_household_id: householdId, p_months: months })),
  })
}

// ---------------------------------------------------------------------
// Ayudas de presentación (sin aritmética de dinero)
// ---------------------------------------------------------------------

export const ACCOUNT_KIND_LABEL: Record<AccountKind, string> = {
  cash: 'Efectivo',
  checking: 'Débito / nómina',
  savings: 'Ahorro',
  credit_card: 'Tarjeta de crédito',
  loan: 'Préstamo / crédito',
  owner_balance: 'Saldo entre ustedes',
  external_balance: 'Me deben / debo (fuera del espacio)',
  custody_cash: 'Caja de tanda',
}

export const TYPE_LABEL: Record<TransactionType, string> = {
  income: 'Ingreso',
  expense: 'Gasto',
  transfer: 'Transferencia',
  card_payment: 'Pago de tarjeta',
  loan_payment: 'Pago de préstamo',
  owner_contribution: 'Aportación al ahorro común',
  owner_withdrawal: 'Retiro del ahorro común',
  member_support: 'Apoyo',
  loan_given: 'Préstamo',
  paid_on_behalf: 'Pago de una deuda de la otra persona',
  settlement: 'Pago de lo que se debía',
  opening_balance: 'Saldo inicial',
  card_charge: 'Cargo de tarjeta',
  loan_received: 'Préstamo recibido',
  tanda_contribution: 'Aportación a tanda',
  tanda_payout: 'Entrega de tanda',
  tanda_cover: 'Faltante de tanda cubierto',
  tanda_share_contribution: 'Aportación a tanda',
  tanda_share_payout: 'Turno de tanda recibido',
  tanda_share_loss: 'Tanda dada por perdida',
  custody_receipt: 'Dinero recibido en custodia',
  adjustment: 'Ajuste',
  refund: 'Devolución',
  forgiveness: 'Perdón de lo que se debía',
}

/** Cuentas donde se puede capturar (sin cuentas de sistema, de tandas ni archivadas). */
export function usableAccounts(accounts: Account[] | undefined): Account[] {
  return (accounts ?? []).filter((a) => a.kind !== 'owner_balance' && a.kind !== 'custody_cash' && !a.archived_at)
}

/** Titular de la persona actual. */
export function useMyOwner(): Owner | undefined {
  const { memberId } = useMembership()
  const owners = useOwners().data
  return owners?.find((o) => o.kind === 'member' && o.member_id === memberId)
}

/** D2: ¿puede la persona editar/anular este movimiento? (la base lo vuelve a validar) */
export function canEditTransaction(tx: Transaction, entries: Entry[], owners: Owner[], myMemberId: string): boolean {
  if (tx.recorded_by === myMemberId) return true
  const memberOwners = entries
    .map((e) => owners.find((o) => o.id === e.owner_id))
    .filter((o): o is Owner => Boolean(o) && o!.kind === 'member')
  if (memberOwners.length === 0) return true
  return memberOwners.some((o) => o.member_id === myMemberId)
}
