import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Cierre semanal (7B, espejo de 20261231120000_fase7b_cierre.sql). Todas
// las cifras las calcula la base; aquí solo se muestran.
// ---------------------------------------------------------------------

export type ReviewView = 'member' | 'joint' | 'shared'

export type CommitmentStatus = 'pending' | 'partial' | 'confirmed' | 'skipped'

export interface CategoryTotal {
  category_id: string
  name: string
  amount: number
  count: number
}

export interface WeekCommitment {
  kind: 'scheduled' | 'agreement' | 'tanda' | 'tanda_share'
  source_id: string
  title: string
  owner_id: string
  due_date: string
  direction: 'inflow' | 'outflow'
  expected: number | null
  confirmed: number
  pending: number
  status: CommitmentStatus
  difference: number | null
}

export interface WeeklyData {
  view: ReviewView
  owner_id: string | null
  week_start: string
  week_end: string
  as_of: string
  is_closed: boolean
  income: number
  expense: number
  net: number
  income_by_category: CategoryTotal[]
  expense_by_category: CategoryTotal[]
  commitments: { total: number; covered: number; skipped: number; pending_amount: number; items: WeekCommitment[] }
  unplanned: { amount: number; items: { transaction_id: string; date: string; category: string; description: string | null; amount: number }[] }
  available: number | null
  next_14_days: { total: number; items: { title: string; due_date: string; amount: number; overdue: boolean }[] }
  shared_savings: { contributed: number; withdrawn: number; by_owner: { owner_id: string; contributed: number; withdrawn: number }[] }
  goals: { id: string; name: string; kind: 'savings' | 'purchase'; owner_id: string; saved: number; target: number | null; target_date: string | null }[]
  groceries: { amount: number; count: number }
}

export interface Checkin {
  id: string
  version: number
  member_id: string
  member_name: string
  view: ReviewView
  owner_id: string | null
  week_start: string
  note: string | null
  reviewed_at: string
  mine?: boolean
}

export interface WeeklyReview extends WeeklyData {
  current_week_start: string
  can_review: boolean
  checkins: Checkin[]
}

export const weeklyKeys = {
  review: (h: string, view: ReviewView, owner: string | null, week: string | null) =>
    [...householdKeys.all(h), 'weekly_review', view, owner, week] as const,
  checkin: (h: string, id: string) => [...householdKeys.all(h), 'weekly_checkin', id] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

export function useWeeklyReview(view: ReviewView, ownerId: string | null, week: string | null, enabled = true) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: weeklyKeys.review(householdId, view, ownerId, week),
    enabled,
    queryFn: () => run<WeeklyReview>(supabase.rpc('weekly_review', {
      p_household_id: householdId, p_view: view, p_owner_id: ownerId, p_week_start: week,
    })),
  })
}

export function useWeeklyCheckin(id: string | null) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: weeklyKeys.checkin(householdId, id ?? ''),
    enabled: Boolean(id),
    queryFn: () => run<Checkin & { snapshot: WeeklyData }>(supabase.rpc('weekly_checkin', { p_checkin_id: id })),
  })
}

/** Lunes de la semana de una fecha (YYYY-MM-DD). Solo calendario; no toca dinero. */
export function weekStartOf(date: string): string {
  const d = new Date(`${date}T12:00:00Z`)
  const dow = (d.getUTCDay() + 6) % 7
  d.setUTCDate(d.getUTCDate() - dow)
  return d.toISOString().slice(0, 10)
}

export function isMonday(date: string): boolean {
  return /^\d{4}-\d{2}-\d{2}$/.test(date) && weekStartOf(date) === date
}
