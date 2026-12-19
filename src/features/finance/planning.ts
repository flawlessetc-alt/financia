import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'
import type { CycleStatus } from './cards'

// ---------------------------------------------------------------------
// Tipos (espejo de supabase/migrations/20261213230000_fase2b_planeacion.sql)
// Los importes llegan calculados por la base; aquí no se suman ni restan.
// ---------------------------------------------------------------------

export type Purpose = 'income' | 'expense' | 'contribution' | 'debt_payment' | 'agreement_payment' | 'agreement_receivable'
  | 'tanda_contribution' | 'tanda_collect' | 'tanda_turn' | 'tanda_share_contribution' | 'tanda_share_turn'
export type Recurrence = 'once' | 'weekly' | 'biweekly' | 'semimonthly' | 'monthly'
export type OccurrenceStatus = 'pending' | 'partial' | 'confirmed' | 'skipped'
export type ViewKind = 'member' | 'shared' | 'joint'
export type AllocationPurpose = 'savings_goal' | 'commitment' | 'emergency' | 'other'

export interface ScheduledItem {
  id: string
  purpose: Purpose
  direction: 'inflow' | 'outflow'
  title: string
  owner_id: string
  expected_amount: number | null
  amount_is_estimate: boolean
  account_id: string | null
  to_account_id: string | null
  category_id: string | null
  recurrence: Recurrence
  starts_on: string
  ends_on: string | null
  notes: string | null
  archived_at: string | null
  created_by: string
  version: number
}

export interface Occurrence {
  item_id: string
  due_date: string
  fortnight_start: string
  occurrence_id: string | null
  occurrence_version: number
  title: string
  purpose: Purpose
  direction: 'inflow' | 'outflow'
  owner_id: string
  account_id: string | null
  to_account_id: string | null
  category_id: string | null
  amount_is_estimate: boolean
  expected_amount: number | null
  confirmed_amount: number
  pending_amount: number
  status: OccurrenceStatus
  is_overdue: boolean
  is_waived: boolean
  item_version: number
}

export interface AvailabilityItem {
  /** Para un pago de tarjeta ('card_payment') es el id de la cuenta de la tarjeta. */
  item_id: string
  due_date: string
  direction: 'inflow' | 'outflow'
  purpose: Purpose | 'card_payment'
  title: string
  owner_id: string
  expected_amount: number | null
  confirmed_amount: number
  pending_amount: number
  status: OccurrenceStatus | CycleStatus
  amount_is_estimate: boolean
  is_overdue: boolean
  /** Solo en pagos de tarjeta: fecha de corte del ciclo. */
  cutoff_date?: string
}

export interface Availability {
  view: ViewKind
  owner_ids: string[]
  as_of: string
  horizon: string
  horizon_reason: 'next_income' | 'no_income' | 'end_of_month'
  real: number
  allocated: number
  committed: number
  overdue: number
  /** Parte de "comprometido" que son pagos de tarjeta (Fase 2C). */
  card_committed: number
  /** Crédito sin usar de las tarjetas: informativo, nunca es disponible. */
  unused_credit: number
  unknown_amount_count: number
  available: number
  expected_income: number
  projected_at_horizon: number
  receivable: number
  payable: number
  debts: number
  next_income: { date: string; amount: number; unknown_amount: boolean; titles: string[] } | null
  items: AvailabilityItem[]
}

export interface Allocation {
  id: string
  account_id: string
  title: string
  purpose: AllocationPurpose
  amount: number
  counts_as_available: boolean
  released_at: string | null
  version: number
  /** Apartado para una meta (5A). */
  savings_goal_id?: string | null
}

export interface AllocationTotal {
  account_id: string
  balance: number
  allocated: number
  free: number
  exceeds_balance: boolean
}

// ---------------------------------------------------------------------
// Consultas (bajo householdKeys.all → el tiempo real las refresca)
// ---------------------------------------------------------------------

export const planningKeys = {
  availability: (h: string, view: ViewKind, ownerId: string | null) => [...householdKeys.all(h), 'availability', view, ownerId] as const,
  planned: (h: string, from: string, to: string) => [...householdKeys.all(h), 'planned', from, to] as const,
  items: (h: string) => [...householdKeys.all(h), 'scheduled_items'] as const,
  allocations: (h: string) => [...householdKeys.all(h), 'allocations'] as const,
  allocationTotals: (h: string) => [...householdKeys.all(h), 'allocation_totals'] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

/** "Puedes usar" de una vista, calculado por la base (F.1). */
export function useAvailability(view: ViewKind, ownerId: string | null, enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: planningKeys.availability(householdId, view, ownerId),
    enabled,
    queryFn: () =>
      run<Availability>(supabase.rpc('availability', { p_household_id: householdId, p_view: view, p_owner_id: ownerId })),
  })
}

/** Calendario de ingresos y pagos esperados entre dos fechas, más lo vencido. */
export function usePlanned(from: string, to: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: planningKeys.planned(householdId, from, to),
    queryFn: () =>
      run<Occurrence[]>(supabase.rpc('planned_occurrences', { p_household_id: householdId, p_from: from, p_to: to })),
  })
}

export function useScheduledItems() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: planningKeys.items(householdId),
    queryFn: () =>
      run<ScheduledItem[]>(
        supabase.from('scheduled_items')
          .select('id, purpose, direction, title, owner_id, expected_amount, amount_is_estimate, account_id, to_account_id, category_id, recurrence, starts_on, ends_on, notes, archived_at, created_by, version')
          .eq('household_id', householdId).order('title'),
      ),
  })
}

export function useAllocations() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: planningKeys.allocations(householdId),
    queryFn: () =>
      run<Allocation[]>(
        supabase.from('allocations')
          .select('id, account_id, title, purpose, amount, counts_as_available, released_at, version, savings_goal_id')
          .eq('household_id', householdId).is('released_at', null).order('created_at'),
      ),
  })
}

export function useAllocationTotals() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: planningKeys.allocationTotals(householdId),
    queryFn: async () => {
      const rows = await run<AllocationTotal[]>(
        supabase.from('account_allocation_totals').select('account_id, balance, allocated, free, exceeds_balance')
          .eq('household_id', householdId),
      )
      return new Map(rows.map((r) => [r.account_id, r]))
    },
  })
}

// ---------------------------------------------------------------------
// Etiquetas
// ---------------------------------------------------------------------

export const PURPOSE_LABEL: Record<Purpose, string> = {
  income: 'Ingreso',
  expense: 'Pago',
  contribution: 'Aportación al ahorro común',
  debt_payment: 'Pago de deuda',
  agreement_payment: 'Pago de un acuerdo',
  agreement_receivable: 'Por cobrar de un acuerdo',
  tanda_contribution: 'Aportación a una tanda',
  tanda_collect: 'Por cobrar de una tanda',
  tanda_turn: 'Turno de una tanda',
  tanda_share_contribution: 'Aportación a una tanda',
  tanda_share_turn: 'Tu turno en una tanda',
}

export const RECURRENCE_LABEL: Record<Recurrence, string> = {
  once: 'Una sola vez',
  weekly: 'Cada semana',
  biweekly: 'Cada 2 semanas',
  semimonthly: 'Cada quincena (día 15 y último día del mes)',
  monthly: 'Cada mes',
}

export const STATUS_LABEL: Record<OccurrenceStatus, string> = {
  pending: 'Pendiente',
  partial: 'Parcial',
  confirmed: 'Hecho',
  skipped: 'Saltado',
}

export const ALLOCATION_PURPOSE_LABEL: Record<AllocationPurpose, string> = {
  emergency: 'Emergencias',
  savings_goal: 'Meta de ahorro',
  commitment: 'Para un pago',
  other: 'Otro',
}
