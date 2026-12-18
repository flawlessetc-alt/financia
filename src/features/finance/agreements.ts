import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'
import type { OccurrenceStatus } from './planning'

// ---------------------------------------------------------------------
// Tipos (espejo de supabase/migrations/20261219120000_fase3b_acuerdos.sql)
// Los importes llegan calculados por la base; aquí no se suman ni restan.
// ---------------------------------------------------------------------

export type AgreementStatus = 'proposed' | 'accepted' | 'rejected' | 'withdrawn' | 'cancelled'
export type AgreementDisplayStatus = AgreementStatus | 'tbd' | 'fulfilled' | 'forgiven'
export type PaymentMode = 'single' | 'installments' | 'tbd'
export type AgreementRecurrence = 'weekly' | 'biweekly' | 'semimonthly' | 'monthly'
export type PaymentConfirmation = 'confirmed' | 'pending' | 'disputed'

export interface AgreementTerms {
  id: string
  version_no: number
  change_kind: 'terms' | 'cancel'
  concept: string
  amount: number
  payment_mode: PaymentMode
  installment_amount: number | null
  recurrence: AgreementRecurrence | null
  first_due_on: string | null
  notes: string | null
  status: 'proposed' | 'accepted' | 'rejected' | 'withdrawn' | 'superseded'
  proposed_by: string
  proposed_at: string
  decided_by: string | null
  decided_at: string | null
}

export interface Agreement {
  id: string
  version: number
  status: AgreementStatus
  display_status: AgreementDisplayStatus
  debtor_owner_id: string
  creditor_owner_id: string
  created_by: string
  created_at: string
  terms: AgreementTerms
  pending: AgreementTerms | null
  paid: number
  remaining: number
  overdue_amount: number
  next_installment: { due_date: string; pending_amount: number; expected_amount: number; is_overdue: boolean } | null
  payments_to_confirm: number
  payments_disputed: number
  my_action: 'respond' | 'confirm' | null
  /** Lo perdonado por quien cobra (D40). paid no lo incluye. */
  forgiven?: number
  /** Quien consulta es quien cobra y puede perdonar lo que falta. */
  can_forgive?: boolean
}

export interface AgreementPair {
  debtor_owner_id: string
  creditor_owner_id: string
  balance: number
  covered: number
  uncovered: number
}

export interface AgreementsOverview {
  as_of: string
  agreements: Agreement[]
  pairs: AgreementPair[]
  actions_for_me: number
}

export interface AgreementEvent {
  id: string
  event_type: 'proposed' | 'accepted' | 'rejected' | 'withdrawn' | 'payment_confirmed' | 'payment_disputed'
  terms_id: string | null
  version_no: number | null
  change_kind: 'terms' | 'cancel' | null
  transaction_id: string | null
  actor_member_id: string
  note: string | null
  created_at: string
}

export interface AgreementPayment {
  transaction_id: string
  /** settlement: pago · forgiveness: lo que faltaba, perdonado (D40). */
  type?: 'settlement' | 'forgiveness'
  version: number
  operation_date: string
  amount: number
  status: 'posted' | 'void'
  account_id: string
  to_account_id: string
  recorded_by: string
  recorded_at: string
  confirmation: PaymentConfirmation | null
  confirmation_note: string | null
}

export interface AgreementInstallment {
  seq: number
  due_date: string
  expected_amount: number
  confirmed_amount: number
  pending_amount: number
  status: Exclude<OccurrenceStatus, 'skipped'>
  is_overdue: boolean
}

export interface AgreementDetail extends Agreement {
  versions: AgreementTerms[]
  events: AgreementEvent[]
  payments: AgreementPayment[]
  installments: AgreementInstallment[]
}

// ---------------------------------------------------------------------
// Consultas (bajo householdKeys.all → el tiempo real las refresca)
// ---------------------------------------------------------------------

export const agreementKeys = {
  overview: (h: string) => [...householdKeys.all(h), 'agreements_overview'] as const,
  detail: (h: string, id: string) => [...householdKeys.all(h), 'agreement_detail', id] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

/** Acuerdos del espacio y saldos entre ustedes, calculados por la base. */
export function useAgreementsOverview() {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: agreementKeys.overview(householdId),
    queryFn: () => run<AgreementsOverview>(supabase.rpc('agreements_overview', { p_household_id: householdId })),
  })
}

export function useAgreementDetail(id: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: agreementKeys.detail(householdId, id),
    enabled: Boolean(id),
    queryFn: () => run<AgreementDetail>(supabase.rpc('agreement_detail', { p_agreement_id: id })),
  })
}

// ---------------------------------------------------------------------
// Etiquetas
// ---------------------------------------------------------------------

export const AGREEMENT_STATUS_LABEL: Record<AgreementDisplayStatus, string> = {
  proposed: 'Por aceptar',
  accepted: 'Vigente',
  tbd: 'Por definir',
  fulfilled: 'Cumplido',
  forgiven: 'Perdonado',
  rejected: 'Rechazado',
  withdrawn: 'Retirado',
  cancelled: 'Cancelado',
}

export const PAYMENT_MODE_LABEL: Record<PaymentMode, string> = {
  single: 'Un pago',
  installments: 'En pagos',
  tbd: 'Por definir',
}

export const AGREEMENT_RECURRENCE_LABEL: Record<AgreementRecurrence, string> = {
  monthly: 'Cada mes',
  semimonthly: 'Cada quincena (día 15 y último día del mes)',
  biweekly: 'Cada 2 semanas',
  weekly: 'Cada semana',
}

export const CONFIRMATION_LABEL: Record<PaymentConfirmation, string> = {
  confirmed: 'Confirmado',
  pending: 'Falta que lo confirme quien recibe',
  disputed: 'No lo reconoce quien recibe',
}

/** ¿El acuerdo sigue abierto (se espera algo de alguien)? */
export function isOpen(a: Agreement): boolean {
  return a.display_status === 'proposed' || a.display_status === 'accepted' || a.display_status === 'tbd'
}
