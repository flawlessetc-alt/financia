import { useQueryClient } from '@tanstack/react-query'
import { ChevronRight, ShoppingCart } from 'lucide-react'
import { type FormEvent, useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import { householdKeys, useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented, SelectField } from '@/components/ui/select'
import { addDays, formatMonth, formatShortDay, todayMx } from '@/lib/dates'
import { formatMoney } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { cn } from '@/lib/utils'
import {
  formatQuantity,
  MOVEMENT_LABEL,
  type PantryCategory,
  type PantryItem,
  type PantryItemDetail,
  type PantryUnit,
  parseQuantityInput,
  type InsightRow,
  type ShoppingEntry,
  UNIT_LABEL,
  UNITS,
  WASTE_REASON_LABEL,
  type WasteReason,
  usePantry,
  usePantryInsights,
  usePantryItem,
  useShoppingList,
} from './pantry'
import { Loading, PageHeader, sortOwners, useLookups } from './ui'

// Despensa (6A): productos por persona (D51), existencias calculadas por la
// base, "hace falta" y lista de compras. Solo la dueña o el dueño cambia su
// despensa; la otra persona la ve.

type Lookups = ReturnType<typeof useLookups>

/** Escribe y luego refresca todo lo del espacio. */
export function useWrite<TResult = Record<string, unknown>>(fn: string) {
  const op = useOperation<Record<string, unknown>, TResult>(fn)
  const queryClient = useQueryClient()
  const { householdId } = useMembership()
  const write = async (args: Record<string, unknown>) => {
    const response = await op.mutateAsync(args)
    await queryClient.invalidateQueries({ queryKey: householdKeys.all(householdId) })
    return response.result
  }
  return { write, pending: op.isPending, error: op.error, reset: op.reset }
}

/** Personas con despensa (yo primero) y la elegida en la dirección (?de=). */
export function usePantryOwner(lookups: Lookups) {
  const [params, setParams] = useSearchParams()
  const members = sortOwners(lookups.owners, lookups.myOwner?.id).filter((o) => o.kind === 'member')
  const ownerId = params.get('de') ?? lookups.myOwner?.id
  const owner = members.find((o) => o.id === ownerId) ?? lookups.myOwner
  const choose = (id: string) => setParams(id === lookups.myOwner?.id ? {} : { de: id }, { replace: true })
  return { members, owner, choose, suffix: owner && owner.id !== lookups.myOwner?.id ? `?de=${owner.id}` : '' }
}

export function OwnerPicker({ lookups, picker }: { lookups: Lookups; picker: ReturnType<typeof usePantryOwner> }) {
  if (picker.members.length < 2 || !picker.owner) return null
  return (
    <Segmented
      label="De quién"
      value={picker.owner.id}
      options={picker.members.map((o) => ({ value: o.id, label: o.id === lookups.myOwner?.id ? 'Mía' : o.display_name }))}
      onChange={picker.choose}
    />
  )
}

export function ReadOnlyNotice({ name }: { name: string }) {
  return <Notice>Es la despensa de {name}: puedes verla, pero solo esa persona la cambia.</Notice>
}

export function Tag({ tone, children }: { tone: 'warn' | 'info' | 'muted'; children: string }) {
  return (
    <span className={cn('shrink-0 rounded-full px-2 py-0.5 text-xs font-medium',
      tone === 'warn' && 'bg-amber-100 text-amber-900',
      tone === 'info' && 'bg-sky-100 text-sky-900',
      tone === 'muted' && 'bg-slate-100 text-slate-600')}>
      {children}
    </span>
  )
}

function Signed({ value, unit }: { value: number; unit: PantryUnit }) {
  const negative = String(value).startsWith('-')
  return (
    <span className={cn('tabular-nums', negative ? 'text-red-700' : 'text-emerald-700')}>
      {negative ? '−' : '+'}{formatQuantity(String(value).replace(/^-/, ''), unit)}
    </span>
  )
}

// ---------------------------------------------------------------------
// Despensa: productos por categoría
// ---------------------------------------------------------------------

export function PantryPage() {
  const lookups = useLookups()
  const picker = usePantryOwner(lookups)
  const pantry = usePantry(picker.owner?.id)
  const [search, setSearch] = useState('')
  const [showArchived, setShowArchived] = useState(false)

  if (lookups.loading || (picker.owner && pantry.isPending)) return <Loading />
  if (!picker.owner) return <Notice tone="error">No encontramos tu despensa.</Notice>
  if (pantry.error) return <Notice tone="error">{pantry.error.message}</Notice>
  const data = pantry.data!
  const needle = search.trim().toLocaleLowerCase('es')
  const visible = data.items.filter((i) => (showArchived || !i.archived) && (!needle || i.name.toLocaleLowerCase('es').includes(needle)))
  const groups = data.categories
    .map((c) => ({ category: c, items: visible.filter((i) => i.category_id === c.id) }))
    .filter((g) => g.items.length > 0)

  return (
    <div className="space-y-6">
      <PageHeader
        title="Despensa"
        description="Lo que hay en casa y lo que hace falta."
        action={
          <div className="flex flex-wrap justify-end gap-2">
            <Link to={`/despensa/lista${picker.suffix}`}><Button size="sm" variant="outline"><ShoppingCart className="h-4 w-4" aria-hidden /> Lista de compras</Button></Link>
            <Link to={`/despensa/visitas${picker.suffix}`}><Button size="sm" variant="ghost">Visitas</Button></Link>
            <Link to={`/despensa/historial${picker.suffix}`}><Button size="sm" variant="ghost">Historial</Button></Link>
          </div>
        }
      />
      <OwnerPicker lookups={lookups} picker={picker} />
      {!data.can_manage && <ReadOnlyNotice name={picker.owner.display_name} />}
      {data.below_min_count > 0 && (
        <Notice>
          {data.below_min_count === 1 ? 'Hace falta 1 producto' : `Hacen falta ${data.below_min_count} productos`} (por debajo de su mínimo).{' '}
          <Link to={`/despensa/lista${picker.suffix}`} className="font-medium underline">Ver la lista de compras</Link>
        </Notice>
      )}
      {data.items.length === 0 ? (
        <Card className="space-y-3">
          <CardText>
            {data.can_manage ? 'Todavía no hay productos. Agrega lo que tienes en casa y cuánto hay.' : 'Todavía no tiene productos.'}
          </CardText>
        </Card>
      ) : (
        <>
          <Field label="Buscar producto" type="search" value={search} onChange={(e) => setSearch(e.target.value)} />
          {groups.length === 0 && <CardText className="px-1">Ningún producto coincide.</CardText>}
          {groups.map(({ category, items }) => (
            <section key={category.id} className="space-y-2">
              <h2 className="px-1 text-sm font-semibold text-slate-500">{category.name}</h2>
              <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
                {items.map((item) => <ItemRow key={item.id} item={item} canManage={data.can_manage} />)}
              </div>
            </section>
          ))}
          {data.items.some((i) => i.archived) && (
            <label className="flex items-center gap-2 px-1 text-sm text-slate-600">
              <input type="checkbox" className="h-4 w-4" checked={showArchived} onChange={(e) => setShowArchived(e.target.checked)} />
              Mostrar archivados
            </label>
          )}
        </>
      )}
      {data.can_manage && (
        <div className="flex flex-wrap gap-2">
          <Link to="/despensa/nuevo"><Button>Agregar producto</Button></Link>
          <Link to="/despensa/categorias"><Button variant="ghost">Categorías de la despensa</Button></Link>
        </div>
      )}
    </div>
  )
}

function ItemRow({ item, canManage }: { item: PantryItem; canManage: boolean }) {
  return (
    <div className="flex items-center hover:bg-slate-50" data-testid="producto">
    <Link to={`/despensa/${item.id}`} className="flex min-w-0 flex-1 items-center gap-3 py-3 pl-4 pr-2">
      <div className="min-w-0 flex-1">
        <p className={cn('truncate font-medium', item.archived && 'text-slate-400')}>{item.name}</p>
        <p className="text-sm text-slate-500">
          Hay {formatQuantity(item.stock, item.unit)}
          {item.min_quantity !== null && ` · mínimo ${formatQuantity(item.min_quantity, item.unit)}`}
        </p>
      </div>
      {item.archived && <Tag tone="muted">Archivado</Tag>}
      {item.below_min && <Tag tone="warn">Hace falta</Tag>}
      {item.on_list && <Tag tone="info">En la lista</Tag>}
      <ChevronRight className="h-4 w-4 shrink-0 text-slate-400" aria-hidden />
    </Link>
    {canManage && !item.archived && Number(item.stock) > 0 && <FinishButton item={item} />}
    </div>
  )
}

// ---------------------------------------------------------------------
// Formulario de producto (alta y edición)
// ---------------------------------------------------------------------

interface ItemDraft {
  name: string
  categoryId: string
  unit: PantryUnit
  min: string
  notes: string
  initial: string
}

function validateDraft(d: ItemDraft, withInitial: boolean) {
  const errors: Partial<Record<keyof ItemDraft, string>> = {}
  if (!d.name.trim()) errors.name = 'Escribe el nombre.'
  if (!d.categoryId) errors.categoryId = 'Elige una categoría.'
  const min = d.min.trim() ? parseQuantityInput(d.min) : null
  if (d.min.trim() && !min) errors.min = 'Escribe una cantidad mayor que cero, con hasta 3 decimales.'
  const initial = withInitial && d.initial.trim() ? parseQuantityInput(d.initial, { allowZero: true }) : null
  if (withInitial && d.initial.trim() && !initial) errors.initial = 'Escribe una cantidad, con hasta 3 decimales.'
  return { errors, min, initial }
}

function ItemFields({ draft, set, errors, categories, unitLocked, withInitial }: {
  draft: ItemDraft
  set: (patch: Partial<ItemDraft>) => void
  errors: Partial<Record<keyof ItemDraft, string>>
  categories: PantryCategory[]
  unitLocked: boolean
  withInitial: boolean
}) {
  const unitName = UNIT_LABEL[draft.unit][1]
  return (
    <>
      <Field label="Nombre" value={draft.name} maxLength={80} error={errors.name} onChange={(e) => set({ name: e.target.value })} />
      <SelectField label="Categoría" value={draft.categoryId} error={errors.categoryId} onChange={(e) => set({ categoryId: e.target.value })}>
        <option value="">Elige…</option>
        {categories.filter((c) => !c.archived || c.id === draft.categoryId).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
      </SelectField>
      <SelectField label="Unidad" value={draft.unit} disabled={unitLocked}
        hint={unitLocked ? 'La unidad ya no se puede cambiar porque el producto tiene movimientos.' : undefined}
        onChange={(e) => set({ unit: e.target.value as PantryUnit })}>
        {UNITS.map((u) => <option key={u} value={u}>{UNIT_LABEL[u][1]}</option>)}
      </SelectField>
      {withInitial && (
        <Field label="¿Cuánto tienes ahora?" inputMode="decimal" value={draft.initial} error={errors.initial}
          hint={`En ${unitName}. Puedes dejarlo vacío y anotarlo después.`} onChange={(e) => set({ initial: e.target.value })} />
      )}
      <Field label="Mínimo (opcional)" inputMode="decimal" value={draft.min} error={errors.min}
        hint={`En ${unitName}. Si hay menos, aparece como "hace falta".`} onChange={(e) => set({ min: e.target.value })} />
      <Field label="Notas (opcional)" value={draft.notes} maxLength={200} onChange={(e) => set({ notes: e.target.value })} />
    </>
  )
}

export function NewPantryItemPage() {
  const lookups = useLookups()
  const pantry = usePantry(lookups.myOwner?.id)
  const navigate = useNavigate()
  const create = useWrite<{ id: string }>('create_pantry_item')
  const { householdId } = useMembership()
  const [draft, setDraft] = useState<ItemDraft>({ name: '', categoryId: '', unit: 'piece', min: '', notes: '', initial: '' })
  const [errors, setErrors] = useState<Partial<Record<keyof ItemDraft, string>>>({})

  if (lookups.loading || (lookups.myOwner && pantry.isPending)) return <Loading />
  if (!lookups.myOwner) return <Notice tone="error">No encontramos tu despensa.</Notice>
  if (pantry.error) return <Notice tone="error">{pantry.error.message}</Notice>

  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    const checked = validateDraft(draft, true)
    setErrors(checked.errors)
    if (Object.keys(checked.errors).length) return
    try {
      const result = await create.write({
        p_household_id: householdId, p_owner_id: lookups.myOwner!.id, p_name: draft.name.trim(),
        p_category_id: draft.categoryId, p_unit: draft.unit, p_min_quantity: checked.min,
        p_initial_quantity: checked.initial, p_notes: draft.notes.trim() || null,
      })
      toast.success('Producto agregado')
      navigate(`/despensa/${result.id}`, { replace: true })
    } catch {
      /* se muestra abajo */
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title="Agregar producto" description="Va a tu despensa; la otra persona podrá verlo." />
      <Card>
        <form onSubmit={onSubmit} className="space-y-4" noValidate aria-label="Agregar producto">
          {create.error && <Notice tone="error">{create.error.message}</Notice>}
          <ItemFields draft={draft} set={(p) => setDraft({ ...draft, ...p })} errors={errors}
            categories={pantry.data!.categories} unitLocked={false} withInitial />
          <Button type="submit" className="w-full" loading={create.pending}>Guardar producto</Button>
        </form>
      </Card>
    </div>
  )
}

// ---------------------------------------------------------------------
// Detalle del producto
// ---------------------------------------------------------------------

export function PantryItemPage() {
  const { itemId = '' } = useParams()
  const lookups = useLookups()
  const detail = usePantryItem(itemId)
  const [editing, setEditing] = useState(false)

  if (lookups.loading || detail.isPending) return <Loading />
  if (detail.error) return <Notice tone="error">{detail.error.message}</Notice>
  const item = detail.data
  const owner = lookups.ownerById.get(item.owner_id)

  return (
    <div className="space-y-6">
      <PageHeader title={item.name} description={item.category_name ?? undefined}
        action={<Link to={`/despensa${item.can_manage ? '' : `?de=${item.owner_id}`}`}><Button size="sm" variant="ghost">Despensa</Button></Link>} />
      {!item.can_manage && <ReadOnlyNotice name={owner?.display_name ?? 'la otra persona'} />}
      {item.archived && <Notice>Este producto está archivado: no aparece en la despensa ni en las sugerencias.</Notice>}
      <Card className="space-y-2">
        <CardText>Hay</CardText>
        <p className="text-3xl font-semibold tabular-nums" data-testid="existencia">{formatQuantity(item.stock, item.unit)}</p>
        <div className="flex flex-wrap items-center gap-2 text-sm text-slate-600">
          <span>{item.min_quantity !== null ? `Mínimo: ${formatQuantity(item.min_quantity, item.unit)}` : 'Sin mínimo'}</span>
          {item.below_min && <Tag tone="warn">Hace falta</Tag>}
          {item.on_list && <Tag tone="info">En la lista</Tag>}
        </div>
        {item.notes && <CardText>{item.notes}</CardText>}
      </Card>
      {item.can_manage && !item.archived && Number(item.stock) > 0 && <ConsumeCard item={item} />}
      {item.can_manage && !item.archived && Number(item.stock) > 0 && <WasteCard item={item} />}
      {item.can_manage && !item.archived && <StockForm item={item} />}
      {item.can_manage && !item.archived && !item.on_list && <AddToListForm item={item} />}
      {item.can_manage && (editing
        ? <EditItemForm item={item} onDone={() => setEditing(false)} />
        : <Button variant="outline" onClick={() => setEditing(true)}>Editar producto</Button>)}
      <section className="space-y-2">
        <h2 className="px-1 text-sm font-semibold text-slate-500">Historial</h2>
        {item.movements.length === 0 ? (
          <CardText className="px-1">Sin movimientos todavía.</CardText>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {item.movements.map((m) => (
              <div key={m.id} className="flex items-center gap-3 px-4 py-3" data-testid="movimiento">
                <div className="min-w-0 flex-1">
                  <p className="font-medium">{MOVEMENT_LABEL[m.kind]}</p>
                  <p className="truncate text-sm text-slate-500">{formatShortDay(m.occurred_on)}{m.note && ` · ${m.note}`}{m.price !== null && m.price !== undefined && ` · ${formatMoney(m.price)}`}</p>
                  {m.trip_id && <Link to={`/despensa/visitas/${m.trip_id}`} className="text-sm font-medium text-brand-700">Ver la visita</Link>}
                  {m.waste_record_id && (
                    <p className="text-sm text-slate-500">
                      {m.estimated_value !== null && m.estimated_value !== undefined ? `Valor estimado ${formatMoney(m.estimated_value)}` : 'Sin precio anotado para estimar su valor'}
                    </p>
                  )}
                  {m.waste_record_id && item.can_manage && <VoidWasteButton recordId={m.waste_record_id} version={m.waste_version ?? 1} />}
                </div>
                <div className="text-right text-sm">
                  <p><Signed value={m.quantity} unit={item.unit} /></p>
                  <p className="text-slate-500">quedó {formatQuantity(m.balance, item.unit)}</p>
                </div>
              </div>
            ))}
          </div>
        )}
      </section>
      <PriceHistory item={item} />
    </div>
  )
}

function StockForm({ item }: { item: PantryItemDetail }) {
  const save = useWrite<{ adjusted: number }>('set_pantry_quantity')
  const [value, setValue] = useState('')
  const [error, setError] = useState<string | null>(null)
  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    const quantity = parseQuantityInput(value, { allowZero: true })
    if (!quantity) return setError('Escribe una cantidad, con hasta 3 decimales.')
    setError(null)
    try {
      const result = await save.write({ p_item_id: item.id, p_quantity: quantity, p_note: null })
      setValue('')
      toast.success(Number(result.adjusted) === 0 ? 'Ya estaba así: no hubo cambio' : 'Existencia corregida')
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Corregir existencia">
        <CardTitle>¿Cuánto tienes?</CardTitle>
        <CardText>Escribe lo que hay ahora y queda como ajuste en el historial.</CardText>
        {save.error && <Notice tone="error">{save.error.message}</Notice>}
        <Field label={`Tengo (${UNIT_LABEL[item.unit][1]})`} inputMode="decimal" value={value} error={error ?? undefined}
          onChange={(e) => setValue(e.target.value)} />
        <Button type="submit" variant="outline" loading={save.pending}>Guardar existencia</Button>
      </form>
    </Card>
  )
}

function AddToListForm({ item }: { item: PantryItemDetail }) {
  const add = useWrite('add_to_shopping_list')
  const { householdId } = useMembership()
  const [value, setValue] = useState('')
  const [error, setError] = useState<string | null>(null)
  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    const quantity = value.trim() ? parseQuantityInput(value) : null
    if (value.trim() && !quantity) return setError('Escribe una cantidad mayor que cero, con hasta 3 decimales.')
    setError(null)
    try {
      await add.write({ p_household_id: householdId, p_owner_id: item.owner_id, p_item_id: item.id, p_text: null, p_quantity: quantity })
      setValue('')
      toast.success('Agregado a la lista de compras')
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Agregar a la lista">
        {add.error && <Notice tone="error">{add.error.message}</Notice>}
        <Field label={`Cuánto comprar (${UNIT_LABEL[item.unit][1]}, opcional)`} inputMode="decimal" value={value}
          error={error ?? undefined} onChange={(e) => setValue(e.target.value)} />
        <Button type="submit" variant="outline" loading={add.pending}>Agregar a la lista</Button>
      </form>
    </Card>
  )
}

function EditItemForm({ item, onDone }: { item: PantryItemDetail; onDone: () => void }) {
  const pantry = usePantry(item.owner_id)
  const update = useWrite('update_pantry_item')
  const [draft, setDraft] = useState<ItemDraft>({
    name: item.name, categoryId: item.category_id, unit: item.unit,
    min: item.min_quantity === null ? '' : String(item.min_quantity), notes: item.notes ?? '', initial: '',
  })
  const [errors, setErrors] = useState<Partial<Record<keyof ItemDraft, string>>>({})
  if (pantry.isPending) return <Loading />
  if (pantry.error) return <Notice tone="error">{pantry.error.message}</Notice>

  const send = async (archived: boolean) => {
    const checked = validateDraft(draft, false)
    setErrors(checked.errors)
    if (Object.keys(checked.errors).length) return
    try {
      await update.write({
        p_item_id: item.id, p_expected_version: item.version, p_name: draft.name.trim(), p_category_id: draft.categoryId,
        p_unit: draft.unit, p_min_quantity: checked.min, p_notes: draft.notes.trim() || null, p_archived: archived,
      })
      toast.success(archived === item.archived ? 'Producto actualizado' : archived ? 'Producto archivado' : 'Producto restaurado')
      onDone()
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card>
      <form onSubmit={(e) => { e.preventDefault(); void send(item.archived) }} className="space-y-4" noValidate aria-label="Editar producto">
        {update.error && <Notice tone="error">{update.error.message}</Notice>}
        <ItemFields draft={draft} set={(p) => setDraft({ ...draft, ...p })} errors={errors}
          categories={pantry.data.categories} unitLocked={item.movements.length > 0} withInitial={false} />
        <div className="flex flex-wrap gap-2">
          <Button type="submit" loading={update.pending}>Guardar cambios</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
          <Button type="button" variant="outline" disabled={update.pending} onClick={() => void send(!item.archived)}>
            {item.archived ? 'Restaurar producto' : 'Archivar producto'}
          </Button>
        </div>
        {!item.archived && <CardText>Al archivarlo se quita de la lista de compras y deja de sugerirse; su historial se conserva.</CardText>}
      </form>
    </Card>
  )
}

// ---------------------------------------------------------------------
// Lista de compras
// ---------------------------------------------------------------------

export function ShoppingListPage() {
  const lookups = useLookups()
  const picker = usePantryOwner(lookups)
  const list = useShoppingList(picker.owner?.id)
  const pantry = usePantry(picker.owner?.id)
  const add = useWrite('add_to_shopping_list')
  const { householdId } = useMembership()

  if (lookups.loading || (picker.owner && (list.isPending || pantry.isPending))) return <Loading />
  if (!picker.owner) return <Notice tone="error">No encontramos tu despensa.</Notice>
  if (list.error || pantry.error) return <Notice tone="error">{(list.error ?? pantry.error)!.message}</Notice>
  const data = list.data!
  const pending = data.entries.filter((e) => e.status === 'pending')
  const bought = data.entries.filter((e) => e.status === 'bought')

  const addSuggestion = async (itemId: string, missing: number) => {
    try {
      await add.write({ p_household_id: householdId, p_owner_id: data.owner_id, p_item_id: itemId, p_text: null, p_quantity: String(missing) })
      toast.success('Agregado a la lista')
    } catch {
      /* se muestra abajo */
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title="Lista de compras" description="Lo que hay que comprar."
        action={<Link to={`/despensa${picker.suffix}`}><Button size="sm" variant="ghost">Despensa</Button></Link>} />
      <OwnerPicker lookups={lookups} picker={picker} />
      {!data.can_manage && <ReadOnlyNotice name={picker.owner.display_name} />}
      {add.error && <Notice tone="error">{add.error.message}</Notice>}

      {data.suggestions.length > 0 && (
        <section className="space-y-2">
          <h2 className="px-1 text-sm font-semibold text-slate-500">Hace falta</h2>
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-amber-200 bg-amber-50/50">
            {data.suggestions.map((s) => (
              <div key={s.item_id} className="flex items-center gap-3 px-4 py-3" data-testid="sugerencia">
                <div className="min-w-0 flex-1">
                  <p className="truncate font-medium">{s.name}</p>
                  <p className="text-sm text-slate-600">
                    Hay {formatQuantity(s.stock, s.unit)} de {formatQuantity(s.min_quantity, s.unit)} · faltan {formatQuantity(s.missing, s.unit)}
                  </p>
                </div>
                {data.can_manage && (
                  <Button size="sm" variant="outline" disabled={add.pending} aria-label={`Agregar ${s.name}`}
                    onClick={() => void addSuggestion(s.item_id, s.missing)}>
                    Agregar
                  </Button>
                )}
              </div>
            ))}
          </div>
        </section>
      )}

      <section className="space-y-2">
        <h2 className="px-1 text-sm font-semibold text-slate-500">Por comprar</h2>
        {pending.length === 0 ? (
          <Card><CardText>La lista está vacía.</CardText></Card>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {pending.map((e) => <EntryRow key={e.id} entry={e} canManage={data.can_manage} />)}
          </div>
        )}
      </section>

      {data.can_manage && <AddEntryForm ownerId={data.owner_id} items={pantry.data!.items} />}

      {data.can_manage && (
        <Link to={`/despensa/visitas/nueva${bought.length ? '?desde=lista' : ''}`} className="block">
          <Button variant="outline" className="w-full">Registrar visita al súper</Button>
        </Link>
      )}

      {bought.length > 0 && (
        <section className="space-y-2">
          <h2 className="px-1 text-sm font-semibold text-slate-500">Ya comprado</h2>
          <CardText className="px-1">Al registrar la visita al súper, lo tachado pasa a la visita y suma a tu despensa.</CardText>
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {bought.map((e) => <EntryRow key={e.id} entry={e} canManage={data.can_manage} />)}
          </div>
        </section>
      )}
    </div>
  )
}

function EntryRow({ entry, canManage }: { entry: ShoppingEntry; canManage: boolean }) {
  const update = useWrite('update_shopping_list_item')
  const remove = useWrite('remove_shopping_list_item')
  const done = entry.status === 'bought'
  const toggle = async () => {
    try {
      await update.write({ p_entry_id: entry.id, p_expected_version: entry.version, p_quantity: entry.quantity, p_bought: !done })
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  const onRemove = async () => {
    try {
      await remove.write({ p_entry_id: entry.id })
      toast.success('Quitado de la lista')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  const label = entry.name
  return (
    <div className="flex items-center gap-3 px-4 py-3" data-testid="renglon">
      <input type="checkbox" className="h-5 w-5" aria-label={`Comprado: ${label}`} checked={done}
        disabled={!canManage || update.pending} onChange={() => void toggle()} />
      <div className="min-w-0 flex-1">
        <p className={cn('truncate font-medium', done && 'text-slate-400 line-through')}>
          {entry.item_id ? <Link to={`/despensa/${entry.item_id}`} className="hover:underline">{label}</Link> : label}
        </p>
        <p className="text-sm text-slate-500">
          {entry.quantity !== null ? formatQuantity(entry.quantity, entry.unit) : entry.item_id ? 'Sin cantidad' : 'Texto libre'}
          {entry.stock !== null && ` · hay ${formatQuantity(entry.stock, entry.unit)}`}
        </p>
      </div>
      {canManage && (
        <Button size="sm" variant="ghost" disabled={remove.pending} aria-label={`Quitar ${label}`} onClick={() => void onRemove()}>
          Quitar
        </Button>
      )}
    </div>
  )
}

const OTHER = '__otra__'

function AddEntryForm({ ownerId, items }: { ownerId: string; items: PantryItem[] }) {
  const add = useWrite('add_to_shopping_list')
  const { householdId } = useMembership()
  const [choice, setChoice] = useState('')
  const [text, setText] = useState('')
  const [quantity, setQuantity] = useState('')
  const [error, setError] = useState<string | null>(null)
  const active = items.filter((i) => !i.archived && !i.on_list)
  const chosen = items.find((i) => i.id === choice)

  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    if (!choice) return setError('Elige un producto o "Otra cosa".')
    if (choice === OTHER && !text.trim()) return setError('Escribe qué hay que comprar.')
    const q = quantity.trim() ? parseQuantityInput(quantity) : null
    if (quantity.trim() && !q) return setError('Escribe una cantidad mayor que cero, con hasta 3 decimales.')
    setError(null)
    try {
      await add.write({
        p_household_id: householdId, p_owner_id: ownerId,
        p_item_id: choice === OTHER ? null : choice, p_text: choice === OTHER ? text.trim() : null, p_quantity: q,
      })
      setChoice('')
      setText('')
      setQuantity('')
      toast.success('Agregado a la lista')
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Agregar a la lista">
        <CardTitle>Agregar a la lista</CardTitle>
        {(error || add.error) && <Notice tone="error">{error ?? add.error?.message}</Notice>}
        <SelectField label="Qué" value={choice} onChange={(e) => setChoice(e.target.value)}>
          <option value="">Elige…</option>
          {active.map((i) => <option key={i.id} value={i.id}>{i.name}</option>)}
          <option value={OTHER}>Otra cosa (escribirla)</option>
        </SelectField>
        {choice === OTHER && (
          <Field label="Qué hay que comprar" value={text} maxLength={80} onChange={(e) => setText(e.target.value)} />
        )}
        <Field label={chosen ? `Cuánto (${UNIT_LABEL[chosen.unit][1]}, opcional)` : 'Cuánto (opcional)'} inputMode="decimal"
          value={quantity} onChange={(e) => setQuantity(e.target.value)} />
        <Button type="submit" variant="outline" loading={add.pending}>Agregar</Button>
      </form>
    </Card>
  )
}

// ---------------------------------------------------------------------
// Categorías de la despensa (compartidas por el espacio)
// ---------------------------------------------------------------------

export function PantryCategoriesPage() {
  const lookups = useLookups()
  const pantry = usePantry(lookups.myOwner?.id)
  const create = useWrite('create_pantry_category')
  const { householdId } = useMembership()
  const [name, setName] = useState('')
  const [error, setError] = useState<string | null>(null)

  if (lookups.loading || (lookups.myOwner && pantry.isPending)) return <Loading />
  if (!lookups.myOwner) return <Notice tone="error">No encontramos tu despensa.</Notice>
  if (pantry.error) return <Notice tone="error">{pantry.error.message}</Notice>
  const categories = pantry.data!.categories

  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    if (!name.trim()) return setError('Escribe el nombre.')
    setError(null)
    try {
      await create.write({ p_household_id: householdId, p_name: name.trim() })
      setName('')
      toast.success('Categoría agregada')
    } catch {
      /* se muestra abajo */
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title="Categorías de la despensa" description="Las comparten las dos personas."
        action={<Link to="/despensa"><Button size="sm" variant="ghost">Despensa</Button></Link>} />
      <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
        {categories.filter((c) => !c.archived).map((c) => <CategoryRow key={c.id} category={c} />)}
      </div>
      {categories.some((c) => c.archived) && (
        <section className="space-y-2">
          <h2 className="px-1 text-sm font-semibold text-slate-500">Archivadas</h2>
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {categories.filter((c) => c.archived).map((c) => <CategoryRow key={c.id} category={c} />)}
          </div>
        </section>
      )}
      <Card>
        <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Agregar categoría">
          {(error || create.error) && <Notice tone="error">{error ?? create.error?.message}</Notice>}
          <Field label="Nueva categoría" value={name} maxLength={60} onChange={(e) => setName(e.target.value)} />
          <Button type="submit" variant="outline" loading={create.pending}>Agregar categoría</Button>
        </form>
      </Card>
    </div>
  )
}

function CategoryRow({ category }: { category: PantryCategory }) {
  const update = useWrite('update_pantry_category')
  const [editing, setEditing] = useState(false)
  const [name, setName] = useState(category.name)
  const send = async (newName: string, archived: boolean) => {
    try {
      await update.write({ p_category_id: category.id, p_expected_version: category.version, p_name: newName, p_archived: archived })
      setEditing(false)
      toast.success(archived === category.archived ? 'Categoría renombrada' : archived ? 'Categoría archivada' : 'Categoría restaurada')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  if (editing) {
    return (
      <form className="flex items-end gap-2 px-4 py-3" noValidate
        onSubmit={(e) => { e.preventDefault(); if (name.trim()) void send(name.trim(), category.archived) }}>
        <div className="flex-1"><Field label={`Nuevo nombre de ${category.name}`} value={name} maxLength={60} onChange={(e) => setName(e.target.value)} /></div>
        <Button type="submit" size="sm" loading={update.pending}>Guardar</Button>
        <Button type="button" size="sm" variant="ghost" onClick={() => setEditing(false)}>Cancelar</Button>
      </form>
    )
  }
  return (
    <div className="flex items-center gap-2 px-4 py-3" data-testid="categoria">
      <p className={cn('flex-1 font-medium', category.archived && 'text-slate-400')}>{category.name}</p>
      {!category.archived && <Button size="sm" variant="ghost" onClick={() => setEditing(true)}>Renombrar</Button>}
      <Button size="sm" variant="ghost" disabled={update.pending} aria-label={`${category.archived ? 'Restaurar' : 'Archivar'} ${category.name}`}
        onClick={() => void send(category.name, !category.archived)}>
        {category.archived ? 'Restaurar' : 'Archivar'}
      </Button>
    </div>
  )
}

// ---------------------------------------------------------------------
// Consumo y desperdicio (6C): movimientos de despensa, no tocan dinero.
// ---------------------------------------------------------------------

/** "Se acabó" desde la lista de la despensa, con confirmación. */
function FinishButton({ item }: { item: PantryItem }) {
  const consume = useWrite('consume_pantry_item')
  const [asking, setAsking] = useState(false)
  const onConfirm = async () => {
    try {
      await consume.write({ p_item_id: item.id, p_quantity: null, p_all: true, p_note: null })
      toast.success(`${item.name}: se acabó`)
    } catch (error) {
      toast.error((error as Error).message)
    }
    setAsking(false)
  }
  if (!asking) {
    return <Button size="sm" variant="ghost" className="mr-2 shrink-0" aria-label={`Se acabó ${item.name}`} onClick={() => setAsking(true)}>Se acabó</Button>
  }
  return (
    <div className="mr-2 flex shrink-0 gap-1">
      <Button size="sm" variant="outline" loading={consume.pending} aria-label={`Sí, se acabó ${item.name}`} onClick={() => void onConfirm()}>Sí</Button>
      <Button size="sm" variant="ghost" onClick={() => setAsking(false)}>No</Button>
    </div>
  )
}

function ConsumeCard({ item }: { item: PantryItemDetail }) {
  const consume = useWrite<{ consumed: number; stock: number }>('consume_pantry_item')
  const [value, setValue] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [asking, setAsking] = useState(false)
  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    const quantity = parseQuantityInput(value)
    if (!quantity) return setError('Escribe una cantidad mayor que cero, con hasta 3 decimales.')
    setError(null)
    try {
      await consume.write({ p_item_id: item.id, p_quantity: quantity, p_all: false, p_note: null })
      setValue('')
      toast.success('Consumo anotado')
    } catch {
      /* se muestra abajo */
    }
  }
  const onFinish = async () => {
    try {
      await consume.write({ p_item_id: item.id, p_quantity: null, p_all: true, p_note: null })
      setAsking(false)
      toast.success('Anotado: se acabó')
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Anotar consumo">
        <CardTitle>¿Usaste algo?</CardTitle>
        {consume.error && <Notice tone="error">{consume.error.message}</Notice>}
        <Field label={`Usé (${UNIT_LABEL[item.unit][1]})`} inputMode="decimal" value={value} error={error ?? undefined}
          onChange={(e) => setValue(e.target.value)} />
        <div className="flex flex-wrap gap-2">
          <Button type="submit" variant="outline" loading={consume.pending && !asking}>Anotar consumo</Button>
          {asking ? (
            <>
              <Button type="button" variant="destructive" loading={consume.pending} onClick={() => void onFinish()}>Sí, se acabó</Button>
              <Button type="button" variant="ghost" onClick={() => setAsking(false)}>No</Button>
            </>
          ) : (
            <Button type="button" variant="ghost" onClick={() => setAsking(true)}>Se acabó</Button>
          )}
        </div>
        {asking && <CardText>Deja la existencia en cero ({formatQuantity(item.stock, item.unit)} como consumo).</CardText>}
      </form>
    </Card>
  )
}

function WasteCard({ item }: { item: PantryItemDetail }) {
  const record = useWrite<{ estimated_value: number | null }>('record_waste')
  const [open, setOpen] = useState(false)
  const [value, setValue] = useState('')
  const [reason, setReason] = useState<WasteReason>('expired')
  const [note, setNote] = useState('')
  const [confirmed, setConfirmed] = useState(false)
  const [error, setError] = useState<string | null>(null)
  if (!open) return <Button variant="outline" onClick={() => setOpen(true)}>Se echó a perder…</Button>

  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    const quantity = parseQuantityInput(value)
    if (!quantity) return setError('Escribe cuánto se desperdició: mayor que cero, con hasta 3 decimales.')
    if (!confirmed) return setError('Confirma que de verdad se desperdició.')
    setError(null)
    try {
      const result = await record.write({ p_item_id: item.id, p_quantity: quantity, p_reason: reason, p_note: note.trim() || null, p_confirmed: true })
      toast.success(result.estimated_value !== null ? `Desperdicio registrado: ${formatMoney(result.estimated_value)} estimados` : 'Desperdicio registrado')
      setOpen(false)
      setValue('')
      setNote('')
      setConfirmed(false)
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Registrar desperdicio">
        <CardTitle>Se echó a perder</CardTitle>
        {(error || record.error) && <Notice tone="error">{error ?? record.error?.message}</Notice>}
        <Field label={`Cuánto se desperdició (${UNIT_LABEL[item.unit][1]})`} inputMode="decimal" value={value}
          onChange={(e) => setValue(e.target.value)} />
        <Segmented label="Motivo" value={reason} onChange={setReason}
          options={(Object.keys(WASTE_REASON_LABEL) as WasteReason[]).map((k) => ({ value: k, label: WASTE_REASON_LABEL[k] }))} />
        <Field label="Nota (opcional)" value={note} maxLength={200} onChange={(e) => setNote(e.target.value)} />
        <CardText>
          {item.last_unit_price !== null && item.last_unit_price !== undefined
            ? `El valor estimado usa el último precio anotado: ${formatMoney(item.last_unit_price)} por ${UNIT_LABEL[item.unit][0]}. Solo es informativo.`
            : 'No hay precio anotado de este producto: se registra sin valor estimado.'}
        </CardText>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" className="h-4 w-4" checked={confirmed} onChange={(e) => setConfirmed(e.target.checked)} />
          Confirmo que se desperdició
        </label>
        <div className="flex gap-2">
          <Button type="submit" variant="destructive" loading={record.pending}>Registrar desperdicio</Button>
          <Button type="button" variant="ghost" onClick={() => setOpen(false)}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function VoidWasteButton({ recordId, version }: { recordId: string; version: number }) {
  const voidRecord = useWrite('void_waste_record')
  const onVoid = async () => {
    try {
      await voidRecord.write({ p_record_id: recordId, p_expected_version: version })
      toast.success('Desperdicio anulado: la existencia volvió a como estaba')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  return (
    <Button size="sm" variant="ghost" className="px-0" loading={voidRecord.pending} onClick={() => void onVoid()}>Anular desperdicio</Button>
  )
}

function PriceHistory({ item }: { item: PantryItemDetail }) {
  if (!item.prices || item.prices.length === 0) return null
  return (
    <section className="space-y-2">
      <h2 className="px-1 text-sm font-semibold text-slate-500">Precios anotados</h2>
      <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
        {item.prices.map((p, i) => (
          <Link key={`${p.trip_id}-${i}`} to={`/despensa/visitas/${p.trip_id}`} className="flex items-center gap-3 px-4 py-3 hover:bg-slate-50" data-testid="precio">
            <div className="min-w-0 flex-1">
              <p className="font-medium">{formatShortDay(p.trip_date)}{p.store && ` · ${p.store}`}</p>
              <p className="text-sm text-slate-500">{formatQuantity(p.quantity, item.unit)} por {formatMoney(p.price)}</p>
            </div>
            <p className="tabular-nums">{formatMoney(p.unit_price)} / {UNIT_LABEL[item.unit][0]}</p>
          </Link>
        ))}
      </div>
    </section>
  )
}

// ---------------------------------------------------------------------
// Historial e indicadores de la despensa
// ---------------------------------------------------------------------

const PERIODS = [
  { value: '30', label: '30 días' },
  { value: '90', label: '90 días' },
  { value: '365', label: '12 meses' },
] as const

export function PantryHistoryPage() {
  const lookups = useLookups()
  const picker = usePantryOwner(lookups)
  const [period, setPeriod] = useState<(typeof PERIODS)[number]['value']>('90')
  const to = todayMx()
  const from = addDays(to, -(Number(period) - 1))
  const insights = usePantryInsights(picker.owner?.id, from, to)

  if (lookups.loading || (picker.owner && insights.isPending)) return <Loading />
  if (!picker.owner) return <Notice tone="error">No encontramos tu despensa.</Notice>
  if (insights.error) return <Notice tone="error">{insights.error.message}</Notice>
  const data = insights.data!

  return (
    <div className="space-y-6">
      <PageHeader title="Historial de la despensa" description="Lo que más compras, consumes y desperdicias, y el súper por mes."
        action={<Link to={`/despensa${picker.suffix}`}><Button size="sm" variant="ghost">Despensa</Button></Link>} />
      <OwnerPicker lookups={lookups} picker={picker} />
      <Segmented label="Periodo" value={period} onChange={setPeriod} options={PERIODS.map((p) => ({ ...p }))} />

      <InsightList title="Lo que más compras" rows={data.frequent} empty="Sin compras en el periodo."
        detail={(r) => `${r.times === 1 ? '1 vez' : `${r.times} veces`} · ${formatQuantity(r.quantity, r.unit)}`} testId="frecuente" />
      <InsightList title="Lo más consumido" rows={data.consumed} empty="Sin consumos anotados en el periodo."
        detail={(r) => `${r.times === 1 ? '1 vez' : `${r.times} veces`} · ${formatQuantity(r.quantity, r.unit)}`}
        value={(r) => r.estimated_value} testId="consumido" />
      <section className="space-y-2">
        <InsightList title="Lo más desperdiciado" rows={data.wasted} empty="Sin desperdicio en el periodo. ¡Bien!"
          detail={(r) => formatQuantity(r.quantity, r.unit)} value={(r) => r.estimated_value} testId="desperdiciado" />
        {data.wasted.length > 0 && (
          <CardText className="px-1">
            Valor estimado desperdiciado: {formatMoney(data.wasted_total)}
            {data.unpriced_waste > 0 && ` (${data.unpriced_waste === 1 ? '1 registro' : `${data.unpriced_waste} registros`} sin precio)`}.
          </CardText>
        )}
      </section>

      <section className="space-y-2">
        <h2 className="px-1 text-sm font-semibold text-slate-500">Súper por mes</h2>
        <CardText className="px-1">Suma de los gastos enlazados a visitas, cada gasto una sola vez.</CardText>
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {[...data.monthly].reverse().map((m) => (
            <div key={m.month} className="flex items-center gap-3 px-4 py-2" data-testid="mes">
              <p className="flex-1 capitalize">{formatMonth(m.month)}</p>
              <p className="text-sm text-slate-500">{m.expenses === 1 ? '1 gasto' : `${m.expenses} gastos`}</p>
              <p className="w-28 text-right tabular-nums">{formatMoney(m.total)}</p>
            </div>
          ))}
        </div>
      </section>
    </div>
  )
}

function InsightList({ title, rows, empty, detail, value, testId }: {
  title: string
  rows: InsightRow[]
  empty: string
  detail: (row: InsightRow) => string
  value?: (row: InsightRow) => number | null | undefined
  testId: string
}) {
  return (
    <section className="space-y-2">
      <h2 className="px-1 text-sm font-semibold text-slate-500">{title}</h2>
      {rows.length === 0 ? (
        <Card><CardText>{empty}</CardText></Card>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {rows.map((r) => {
            const v = value?.(r)
            return (
              <Link key={r.item_id} to={`/despensa/${r.item_id}`} className="flex items-center gap-3 px-4 py-3 hover:bg-slate-50" data-testid={testId}>
                <div className="min-w-0 flex-1">
                  <p className="truncate font-medium">{r.name}</p>
                  <p className="text-sm text-slate-500">{detail(r)}</p>
                </div>
                {value && <p className="tabular-nums">{v !== null && v !== undefined ? formatMoney(v) : 'sin precio'}</p>}
              </Link>
            )
          })}
        </div>
      )}
    </section>
  )
}
