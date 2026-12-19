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
}

export interface PantryItemDetail extends PantryItem {
  can_manage: boolean
  category_name: string | null
  movements: PantryMovement[]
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
