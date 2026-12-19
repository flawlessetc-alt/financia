import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Despensa (6A, espejo de 20261227120000_fase6a_despensa.sql): productos,
// existencias y lista de compras. La existencia y lo que hace falta los
// calcula la base; aquí solo se muestran.
// ---------------------------------------------------------------------

export type PantryUnit = 'piece' | 'kg' | 'g' | 'l' | 'ml' | 'package'

export const UNITS: PantryUnit[] = ['piece', 'kg', 'g', 'l', 'ml', 'package']

/** Nombre de la unidad en singular y plural. */
export const UNIT_LABEL: Record<PantryUnit, [string, string]> = {
  piece: ['pieza', 'piezas'],
  kg: ['kg', 'kg'],
  g: ['g', 'g'],
  l: ['litro', 'litros'],
  ml: ['ml', 'ml'],
  package: ['paquete', 'paquetes'],
}

export type MovementKind = 'purchase' | 'consumption' | 'adjustment' | 'waste'

export const MOVEMENT_LABEL: Record<MovementKind, string> = {
  purchase: 'Compra',
  consumption: 'Consumo',
  adjustment: 'Ajuste',
  waste: 'Desperdicio',
}

const NUMBER = new Intl.NumberFormat('es-MX', { maximumFractionDigits: 3 })

/** "2.5 kg", "1 pieza", "6 piezas". Solo da formato; la cifra viene de la base. */
export function formatQuantity(value: number | string | null | undefined, unit: PantryUnit | null | undefined): string {
  if (value === null || value === undefined) return '—'
  const n = Number(value)
  const text = NUMBER.format(n)
  if (!unit) return text
  return `${text} ${UNIT_LABEL[unit][n === 1 ? 0 : 1]}`
}

/** Cantidad escrita a mano: hasta 3 decimales. Devuelve el texto para la base o null si no es válida. */
export function parseQuantityInput(raw: string, { allowZero = false } = {}): string | null {
  const text = raw.trim().replace(',', '.')
  if (!/^\d{1,9}(\.\d{1,3})?$/.test(text)) return null
  if (!allowZero && /^0+(\.0+)?$/.test(text)) return null
  return text
}

export interface PantryCategory {
  id: string
  name: string
  version: number
  archived: boolean
}

export interface PantryItem {
  id: string
  version: number
  owner_id: string
  category_id: string
  name: string
  unit: PantryUnit
  min_quantity: number | null
  notes: string | null
  archived: boolean
  stock: number
  below_min: boolean
  on_list: boolean
}

export interface PantryOverview {
  owner_id: string
  can_manage: boolean
  categories: PantryCategory[]
  items: PantryItem[]
  below_min_count: number
}

export interface PantryMovement {
  id: string
  kind: MovementKind
  quantity: number
  occurred_on: string
  note: string | null
  created_at: string
  /** Existencia después de este movimiento. */
  balance: number
  /** Visita al súper de la que vino la compra (6B). */
  trip_id?: string | null
  price?: number | null
  /** Registro de desperdicio de este movimiento (6C). */
  waste_record_id?: string | null
  waste_version?: number | null
  estimated_value?: number | null
}

export interface PriceRecord {
  trip_id: string
  trip_date: string
  store: string | null
  quantity: number
  price: number
  unit_price: number
}

export type WasteReason = 'expired' | 'spoiled' | 'other'

export const WASTE_REASON_LABEL: Record<WasteReason, string> = {
  expired: 'Caducó',
  spoiled: 'Se echó a perder',
  other: 'Otro',
}

export interface WasteRecord {
  id: string
  version: number
  occurred_on: string
  quantity: number
  reason: WasteReason
  note: string | null
  estimated_value: number | null
  voided: boolean
}

export interface PantryItemDetail extends PantryItem {
  can_manage: boolean
  category_name: string | null
  movements: PantryMovement[]
  /** Último precio anotado por unidad (6C); null si nunca se anotó. */
  last_unit_price?: number | null
  prices?: PriceRecord[]
  waste?: WasteRecord[]
}

export interface ShoppingEntry {
  id: string
  version: number
  item_id: string | null
  text: string | null
  name: string
  unit: PantryUnit | null
  quantity: number | null
  stock: number | null
  category_id: string | null
  status: 'pending' | 'bought'
  bought_at: string | null
}

export interface ShoppingSuggestion {
  item_id: string
  name: string
  unit: PantryUnit
  stock: number
  min_quantity: number
  missing: number
}

export interface ShoppingList {
  owner_id: string
  list_id: string | null
  can_manage: boolean
  entries: ShoppingEntry[]
  suggestions: ShoppingSuggestion[]
}

export const pantryKeys = {
  overview: (h: string, owner: string) => [...householdKeys.all(h), 'pantry_overview', owner] as const,
  item: (h: string, id: string) => [...householdKeys.all(h), 'pantry_item_detail', id] as const,
  list: (h: string, owner: string) => [...householdKeys.all(h), 'shopping_list', owner] as const,
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

export function usePantry(ownerId: string | undefined) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: pantryKeys.overview(householdId, ownerId ?? ''),
    enabled: Boolean(ownerId),
    queryFn: () => run<PantryOverview>(supabase.rpc('pantry_overview', { p_household_id: householdId, p_owner_id: ownerId })),
  })
}

export function usePantryItem(id: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: pantryKeys.item(householdId, id),
    enabled: Boolean(id),
    queryFn: () => run<PantryItemDetail>(supabase.rpc('pantry_item_detail', { p_item_id: id })),
  })
}

export function useShoppingList(ownerId: string | undefined) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: pantryKeys.list(householdId, ownerId ?? ''),
    enabled: Boolean(ownerId),
    queryFn: () => run<ShoppingList>(supabase.rpc('shopping_list', { p_household_id: householdId, p_owner_id: ownerId })),
  })
}

// ---------------------------------------------------------------------
// Visitas al súper (6B, espejo de 20261228120000_fase6b_visitas.sql). La
// visita no tiene importe propio: lo gastado viene de los gastos enlazados
// y la diferencia con lo anotado la calcula la base (D54).
// ---------------------------------------------------------------------

export interface TripSummary {
  id: string
  version: number
  owner_id: string
  trip_date: string
  store: string | null
  notes: string | null
  lines_count: number
  priced_lines: number
  unpriced_lines: number
  priced_total: number
  expenses_count: number
  void_expenses: number
  expenses_total: number
  /** none: sin gasto enlazado; void: alguno se anuló; ok. */
  expense_status: 'none' | 'void' | 'ok'
  /** Gastado − anotado. Null si no hay precios o no hay gasto vigente. */
  difference: number | null
}

export interface TripLine {
  id: string
  item_id: string
  name: string
  unit: PantryUnit
  quantity: number
  price: number | null
  stock: number
}

export interface TripExpense {
  transaction_id: string
  operation_date: string
  amount: number
  account_id: string
  category_id: string | null
  description: string | null
  status: 'posted' | 'void'
  replacement_id: string | null
}

export interface TripDetail extends TripSummary {
  can_manage: boolean
  lines: TripLine[]
  expenses: TripExpense[]
}

export interface LinkableExpense {
  transaction_id: string
  operation_date: string
  amount: number
  account_id: string
  category_id: string | null
  description: string | null
}

export const tripKeys = {
  list: (h: string, owner: string) => [...householdKeys.all(h), 'shopping_trips', owner] as const,
  detail: (h: string, id: string) => [...householdKeys.all(h), 'shopping_trip_detail', id] as const,
  linkable: (h: string, id: string) => [...householdKeys.all(h), 'linkable_trip_expenses', id] as const,
  ofTransaction: (h: string, txId: string) => [...householdKeys.all(h), 'shopping_trip_transactions', txId] as const,
}

export function useShoppingTrips(ownerId: string | undefined) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: tripKeys.list(householdId, ownerId ?? ''),
    enabled: Boolean(ownerId),
    queryFn: () =>
      run<{ owner_id: string; can_manage: boolean; trips: TripSummary[] }>(
        supabase.rpc('shopping_trips', { p_household_id: householdId, p_owner_id: ownerId }),
      ),
  })
}

export function useShoppingTrip(id: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: tripKeys.detail(householdId, id),
    enabled: Boolean(id),
    queryFn: () => run<TripDetail>(supabase.rpc('shopping_trip_detail', { p_trip_id: id })),
  })
}

export function useLinkableExpenses(tripId: string, enabled: boolean) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: tripKeys.linkable(householdId, tripId),
    enabled: enabled && Boolean(tripId),
    queryFn: () => run<LinkableExpense[]>(supabase.rpc('linkable_trip_expenses', { p_trip_id: tripId })),
  })
}

/** La visita a la que está enlazado un gasto, si hay. */
export function useTransactionTrip(txId: string, enabled: boolean) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: tripKeys.ofTransaction(householdId, txId),
    enabled: enabled && Boolean(txId),
    queryFn: async () => {
      const rows = await run<{ trip_id: string; shopping_trips: { trip_date: string; store: string | null } | null }[]>(
        supabase.from('shopping_trip_transactions').select('trip_id, shopping_trips(trip_date, store)').eq('transaction_id', txId).limit(1),
      )
      return rows[0] ?? null
    },
  })
}

// ---------------------------------------------------------------------
// Historial e indicadores de la despensa (6C). Todo calculado en la base.
// ---------------------------------------------------------------------

export interface InsightRow {
  item_id: string
  name: string
  unit: PantryUnit
  times: number
  quantity: number
  estimated_value?: number | null
}

export interface PantryInsights {
  owner_id: string
  from: string
  to: string
  frequent: InsightRow[]
  consumed: InsightRow[]
  wasted: InsightRow[]
  wasted_total: number
  unpriced_waste: number
  monthly: { month: string; total: number; expenses: number }[]
}

export function usePantryInsights(ownerId: string | undefined, from: string, to: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: [...householdKeys.all(householdId), 'pantry_insights', ownerId ?? '', from, to] as const,
    enabled: Boolean(ownerId),
    queryFn: () =>
      run<PantryInsights>(supabase.rpc('pantry_insights', { p_household_id: householdId, p_owner_id: ownerId, p_from: from, p_to: to })),
  })
}
