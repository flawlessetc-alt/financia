import { ChevronRight, Plus } from 'lucide-react'
import { type FormEvent, useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented, SelectField } from '@/components/ui/select'
import { formatDay, formatShortDay, todayMx } from '@/lib/dates'
import { absText, formatMoney, isNegative, parseAmountInput } from '@/lib/money'
import { cn } from '@/lib/utils'
import { type Account, type Category, usableAccounts } from './data'
import {
  formatQuantity,
  type PantryCategory,
  type PantryItem,
  type PantryUnit,
  parseQuantityInput,
  type TripDetail,
  type TripSummary,
  UNIT_LABEL,
  UNITS,
  useLinkableExpenses,
  usePantry,
  useShoppingList,
  useShoppingTrip,
  useShoppingTrips,
} from './pantry'
import { OwnerPicker, ReadOnlyNotice, Tag, usePantryOwner, useWrite } from './PantryPages'
import { accountLabel, Loading, PageHeader, useLookups } from './ui'

// Visitas al súper (6B). La visita no tiene importe propio (E.11): lo
// gastado está en los gastos enlazados (D53) y la diferencia con lo
// anotado la calcula la base; solo es informativa (D54).

type Lookups = ReturnType<typeof useLookups>

const PAYMENT_KINDS = ['cash', 'checking', 'savings', 'credit_card']

function paymentAccounts(lookups: Lookups): Account[] {
  return usableAccounts(lookups.accounts).filter((a) => a.owner_id === lookups.myOwner?.id && PAYMENT_KINDS.includes(a.kind))
}

function expenseCategories(lookups: Lookups): Category[] {
  return lookups.categories.filter((c) => c.kind === 'expense' && !c.archived_at && !c.is_member_internal)
}

function tripTitle(t: { trip_date: string; store: string | null }) {
  return `Visita del ${formatShortDay(t.trip_date)}${t.store ? ` · ${t.store}` : ''}`
}

/** "Anotaste $820 y el gasto fue $850: faltan $30 por anotar." Cifras de la base. */
function DifferenceText({ trip }: { trip: TripSummary }) {
  if (trip.expense_status === 'none') return <span>Sin gasto enlazado.</span>
  if (trip.priced_lines === 0 || trip.difference === null) return <span>Gasto: {formatMoney(trip.expenses_total)} · sin precios anotados.</span>
  const diff = String(trip.difference)
  if (Number(trip.difference) === 0) return <span>Anotaste {formatMoney(trip.priced_total)}: cuadra con el gasto.</span>
  return isNegative(diff) ? (
    <span>Anotaste {formatMoney(trip.priced_total)} y el gasto fue {formatMoney(trip.expenses_total)}: anotaste {formatMoney(absText(diff))} de más.</span>
  ) : (
    <span>Anotaste {formatMoney(trip.priced_total)} y el gasto fue {formatMoney(trip.expenses_total)}: faltan {formatMoney(diff)} por anotar.</span>
  )
}

// ---------------------------------------------------------------------
// Lista de visitas
// ---------------------------------------------------------------------

export function TripsPage() {
  const lookups = useLookups()
  const picker = usePantryOwner(lookups)
  const trips = useShoppingTrips(picker.owner?.id)

  if (lookups.loading || (picker.owner && trips.isPending)) return <Loading />
  if (!picker.owner) return <Notice tone="error">No encontramos tu despensa.</Notice>
  if (trips.error) return <Notice tone="error">{trips.error.message}</Notice>
  const data = trips.data!

  return (
    <div className="space-y-6">
      <PageHeader title="Visitas al súper" description="Lo que compraste y el gasto con que lo pagaste."
        action={<Link to={`/despensa${picker.suffix}`}><Button size="sm" variant="ghost">Despensa</Button></Link>} />
      <OwnerPicker lookups={lookups} picker={picker} />
      {!data.can_manage && <ReadOnlyNotice name={picker.owner.display_name} />}
      {data.can_manage && (
        <Link to="/despensa/visitas/nueva" className="block"><Button className="w-full"><Plus className="h-4 w-4" aria-hidden /> Registrar visita</Button></Link>
      )}
      {data.trips.length === 0 ? (
        <Card><CardText>Todavía no hay visitas registradas.</CardText></Card>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {data.trips.map((t) => (
            <Link key={t.id} to={`/despensa/visitas/${t.id}`} className="flex items-center gap-3 px-4 py-3 hover:bg-slate-50" data-testid="visita">
              <div className="min-w-0 flex-1">
                <p className="truncate font-medium">{tripTitle(t)}</p>
                <p className="text-sm text-slate-500">
                  {t.lines_count === 1 ? '1 producto' : `${t.lines_count} productos`} · <DifferenceText trip={t} />
                </p>
              </div>
              {t.expense_status === 'void' && <Tag tone="warn">Sin gasto válido</Tag>}
              {t.expense_status === 'none' && <Tag tone="muted">Sin gasto</Tag>}
              <ChevronRight className="h-4 w-4 shrink-0 text-slate-400" aria-hidden />
            </Link>
          ))}
        </div>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------
// Renglones de producto (alta de visita y agregar en el detalle)
// ---------------------------------------------------------------------

const NEW = '__nuevo__'

interface LineDraft {
  key: string
  itemId: string
  name: string
  categoryId: string
  unit: PantryUnit
  quantity: string
  price: string
}

const blankLine = (itemId = '', quantity = ''): LineDraft => ({
  key: crypto.randomUUID(), itemId, name: '', categoryId: '', unit: 'piece', quantity, price: '',
})

/** Valida los renglones y los convierte a lo que espera la base. Devuelve el error o las líneas. */
function buildLines(lines: LineDraft[]): { error: string } | { lines: Record<string, unknown>[] } {
  const out: Record<string, unknown>[] = []
  for (const [i, l] of lines.entries()) {
    const n = i + 1
    if (!l.itemId) return { error: `Elige el producto ${n}.` }
    if (l.itemId === NEW && (!l.name.trim() || !l.categoryId)) return { error: `Escribe el nombre y la categoría del producto ${n}.` }
    const quantity = parseQuantityInput(l.quantity)
    if (!quantity) return { error: `Revisa la cantidad del producto ${n}: mayor que cero, con hasta 3 decimales.` }
    const price = l.price.trim() ? parseAmountInput(l.price, { allowZero: true }) : null
    if (l.price.trim() && !price) return { error: `Revisa el precio del producto ${n}.` }
    out.push({
      ...(l.itemId === NEW
        ? { new_item: { name: l.name.trim(), category_id: l.categoryId, unit: l.unit } }
        : { item_id: l.itemId }),
      quantity,
      price,
    })
  }
  const ids = out.map((x) => x.item_id).filter(Boolean)
  if (new Set(ids).size !== ids.length) return { error: 'Hay un producto repetido: junta las cantidades en un solo renglón.' }
  return { lines: out }
}

function LineFields({ n, line, set, items, categories, onRemove }: {
  n: number
  line: LineDraft
  set: (patch: Partial<LineDraft>) => void
  items: PantryItem[]
  categories: PantryCategory[]
  onRemove?: () => void
}) {
  const item = items.find((i) => i.id === line.itemId)
  const unit = item?.unit ?? (line.itemId === NEW ? line.unit : null)
  return (
    <div className="space-y-3 rounded-xl border border-slate-200 p-3" data-testid="renglon-visita">
      <SelectField label={`Producto ${n}`} value={line.itemId} onChange={(e) => set({ itemId: e.target.value })}>
        <option value="">Elige…</option>
        {items.map((i) => <option key={i.id} value={i.id}>{i.name}</option>)}
        <option value={NEW}>Producto nuevo…</option>
      </SelectField>
      {line.itemId === NEW && (
        <>
          <Field label={`Nombre del producto ${n}`} value={line.name} maxLength={80} onChange={(e) => set({ name: e.target.value })} />
          <div className="grid grid-cols-2 gap-3">
            <SelectField label={`Categoría del producto ${n}`} value={line.categoryId} onChange={(e) => set({ categoryId: e.target.value })}>
              <option value="">Elige…</option>
              {categories.filter((c) => !c.archived).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
            </SelectField>
            <SelectField label={`Unidad del producto ${n}`} value={line.unit} onChange={(e) => set({ unit: e.target.value as PantryUnit })}>
              {UNITS.map((u) => <option key={u} value={u}>{UNIT_LABEL[u][1]}</option>)}
            </SelectField>
          </div>
        </>
      )}
      <div className="grid grid-cols-2 gap-3">
        <Field label={`Cantidad ${n}${unit ? ` (${UNIT_LABEL[unit][1]})` : ''}`} inputMode="decimal" value={line.quantity}
          onChange={(e) => set({ quantity: e.target.value })} />
        <Field label={`Precio ${n} (opcional)`} inputMode="decimal" value={line.price} hint="Lo que costó el renglón."
          onChange={(e) => set({ price: e.target.value })} />
      </div>
      {onRemove && <Button type="button" size="sm" variant="ghost" onClick={onRemove}>Quitar producto {n}</Button>}
    </div>
  )
}

// ---------------------------------------------------------------------
// Registrar visita (y gasto)
// ---------------------------------------------------------------------

export function NewTripPage() {
  const lookups = useLookups()
  const [params] = useSearchParams()
  const fromList = params.get('desde') === 'lista'
  const pantry = usePantry(lookups.myOwner?.id)
  const list = useShoppingList(fromList ? lookups.myOwner?.id : undefined)

  if (lookups.loading || (lookups.myOwner && (pantry.isPending || (fromList && list.isPending)))) return <Loading />
  if (!lookups.myOwner) return <Notice tone="error">No encontramos tu despensa.</Notice>
  if (pantry.error || list.error) return <Notice tone="error">{(pantry.error ?? list.error)!.message}</Notice>

  const bought = fromList ? (list.data?.entries ?? []).filter((e) => e.status === 'bought') : []
  const initialLines = bought.filter((e) => e.item_id).map((e) => blankLine(e.item_id!, e.quantity === null ? '' : String(e.quantity)))
  const freeEntries = bought.filter((e) => !e.item_id)
  return <NewTripForm lookups={lookups} items={pantry.data!.items.filter((i) => !i.archived)} categories={pantry.data!.categories}
    initialLines={initialLines.length ? initialLines : [blankLine()]} freeEntries={freeEntries.map((e) => ({ id: e.id, name: e.name }))} />
}

interface PaymentDraft {
  key: string
  accountId: string
  amount: string
  categoryId: string
}

function NewTripForm({ lookups, items, categories, initialLines, freeEntries }: {
  lookups: Lookups
  items: PantryItem[]
  categories: PantryCategory[]
  initialLines: LineDraft[]
  freeEntries: { id: string; name: string }[]
}) {
  const navigate = useNavigate()
  const { householdId } = useMembership()
  const create = useWrite<{ id: string }>('create_shopping_trip')
  const accounts = paymentAccounts(lookups)
  const expenseCats = expenseCategories(lookups)
  const defaultCat = expenseCats.find((c) => c.name === 'Súper y despensa')?.id ?? ''
  const blankPayment = (): PaymentDraft => ({ key: crypto.randomUUID(), accountId: accounts[0]?.id ?? '', amount: '', categoryId: defaultCat })

  const [date, setDate] = useState(todayMx())
  const [store, setStore] = useState('')
  const [notes, setNotes] = useState('')
  const [lines, setLines] = useState<LineDraft[]>(initialLines)
  const [payMode, setPayMode] = useState<'now' | 'later'>('now')
  const [payments, setPayments] = useState<PaymentDraft[]>([blankPayment()])
  const [error, setError] = useState<string | null>(null)

  const setLine = (key: string, patch: Partial<LineDraft>) => setLines(lines.map((l) => (l.key === key ? { ...l, ...patch } : l)))
  const setPayment = (key: string, patch: Partial<PaymentDraft>) => setPayments(payments.map((p) => (p.key === key ? { ...p, ...patch } : p)))

  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    if (!date || date > todayMx()) return setError('Elige la fecha de la visita (hoy o antes).')
    const built = buildLines(lines)
    if ('error' in built) return setError(built.error)
    const pays: Record<string, unknown>[] = []
    if (payMode === 'now') {
      for (const [i, p] of payments.entries()) {
        const amount = parseAmountInput(p.amount)
        if (!p.accountId || !amount || !p.categoryId) return setError(`Completa el pago ${i + 1}: cuenta, importe y categoría.`)
        pays.push({ account_id: p.accountId, amount, category_id: p.categoryId })
      }
    }
    if (built.lines.length === 0 && pays.length === 0) return setError('Agrega al menos un producto.')
    setError(null)
    try {
      const result = await create.write({
        p_household_id: householdId, p_owner_id: lookups.myOwner!.id, p_trip_date: date,
        p_store: store.trim() || null, p_notes: notes.trim() || null, p_lines: built.lines, p_payments: pays,
        p_list_entry_ids: freeEntries.length ? freeEntries.map((e) => e.id) : null,
      })
      toast.success(pays.length ? 'Visita y gasto registrados' : 'Visita registrada')
      navigate(`/despensa/visitas/${result.id}`, { replace: true })
    } catch {
      /* se muestra abajo */
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title="Registrar visita" description="Lo que compraste suma a tu despensa y sale de la lista." />
      <form onSubmit={onSubmit} className="space-y-6" noValidate aria-label="Registrar visita">
        {(error || create.error) && <Notice tone="error">{error ?? create.error?.message}</Notice>}
        <Card className="space-y-4">
          <div className="grid grid-cols-2 gap-3">
            <Field label="Fecha" type="date" value={date} max={todayMx()} onChange={(e) => setDate(e.target.value)} />
            <Field label="Tienda (opcional)" value={store} maxLength={80} onChange={(e) => setStore(e.target.value)} />
          </div>
          <Field label="Notas (opcional)" value={notes} maxLength={500} onChange={(e) => setNotes(e.target.value)} />
        </Card>

        <section className="space-y-3">
          <h2 className="px-1 text-sm font-semibold text-slate-500">Productos</h2>
          {lines.map((l, i) => (
            <LineFields key={l.key} n={i + 1} line={l} set={(p) => setLine(l.key, p)} items={items} categories={categories}
              onRemove={lines.length > 1 ? () => setLines(lines.filter((x) => x.key !== l.key)) : undefined} />
          ))}
          <Button type="button" variant="outline" onClick={() => setLines([...lines, blankLine()])}>
            <Plus className="h-4 w-4" aria-hidden /> Agregar producto
          </Button>
          {freeEntries.length > 0 && (
            <CardText className="px-1">También salen de la lista: {freeEntries.map((e) => e.name).join(', ')}.</CardText>
          )}
        </section>

        <Card className="space-y-4">
          <CardTitle>¿Cómo lo pagaste?</CardTitle>
          <Segmented label="Gasto de la visita" value={payMode} onChange={setPayMode}
            options={[{ value: 'now', label: 'Registrar el gasto ahora' }, { value: 'later', label: 'Ya lo capturé / después' }]} />
          {payMode === 'later' ? (
            <CardText>Después, desde la visita, la enlazas con el gasto que ya capturaste.</CardText>
          ) : (
            <>
              <CardText>Si pagaste con dos formas (por ejemplo tarjeta y efectivo), agrega un pago por cada una. Cada pago es un gasto.</CardText>
              {payments.map((p, i) => (
                <div key={p.key} className="space-y-3 rounded-xl border border-slate-200 p-3" data-testid="pago">
                  <SelectField label={`Cuenta del pago ${i + 1}`} value={p.accountId} onChange={(e) => setPayment(p.key, { accountId: e.target.value })}>
                    <option value="">Elige…</option>
                    {accounts.map((a) => <option key={a.id} value={a.id}>{accountLabel(a, lookups.ownerById)}</option>)}
                  </SelectField>
                  <div className="grid grid-cols-2 gap-3">
                    <Field label={`Importe del pago ${i + 1}`} inputMode="decimal" value={p.amount} onChange={(e) => setPayment(p.key, { amount: e.target.value })} />
                    <SelectField label={`Categoría del pago ${i + 1}`} value={p.categoryId} onChange={(e) => setPayment(p.key, { categoryId: e.target.value })}>
                      <option value="">Elige…</option>
                      {expenseCats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
                    </SelectField>
                  </div>
                  {payments.length > 1 && (
                    <Button type="button" size="sm" variant="ghost" onClick={() => setPayments(payments.filter((x) => x.key !== p.key))}>Quitar pago {i + 1}</Button>
                  )}
                </div>
              ))}
              {payments.length < 5 && (
                <Button type="button" variant="outline" onClick={() => setPayments([...payments, blankPayment()])}>Agregar otro pago</Button>
              )}
            </>
          )}
        </Card>

        <Button type="submit" className="w-full" loading={create.pending}>
          {payMode === 'now' ? 'Registrar visita y gasto' : 'Registrar visita'}
        </Button>
      </form>
    </div>
  )
}

// ---------------------------------------------------------------------
// Detalle de la visita
// ---------------------------------------------------------------------

export function TripDetailPage() {
  const { tripId = '' } = useParams()
  const lookups = useLookups()
  const trip = useShoppingTrip(tripId)
  const [editing, setEditing] = useState(false)

  if (lookups.loading || trip.isPending) return <Loading />
  if (trip.error) return <Notice tone="error">{trip.error.message}</Notice>
  const t = trip.data
  const owner = lookups.ownerById.get(t.owner_id)

  return (
    <div className="space-y-6">
      <PageHeader title={tripTitle(t)} description={<span className="capitalize">{formatDay(t.trip_date)}</span>}
        action={<Link to={`/despensa/visitas${t.can_manage ? '' : `?de=${t.owner_id}`}`}><Button size="sm" variant="ghost">Visitas</Button></Link>} />
      {!t.can_manage && <ReadOnlyNotice name={owner?.display_name ?? 'la otra persona'} />}
      {t.expense_status === 'void' && (
        <Notice tone="error">Un gasto enlazado se anuló: esta visita no tiene un gasto válido completo. Quita el anulado y enlaza el correcto. Lo comprado sigue en la despensa.</Notice>
      )}
      <Card className="space-y-1" data-testid="resumen-visita">
        <CardText>Gastado</CardText>
        <p className="text-3xl font-semibold tabular-nums">{formatMoney(t.expenses_total)}</p>
        <p className="text-sm text-slate-600"><DifferenceText trip={t} /></p>
        {t.unpriced_lines > 0 && t.priced_lines > 0 && (
          <p className="text-sm text-slate-500">{t.unpriced_lines === 1 ? '1 producto sin precio' : `${t.unpriced_lines} productos sin precio`}.</p>
        )}
        {t.notes && <CardText>{t.notes}</CardText>}
      </Card>

      <section className="space-y-2">
        <h2 className="px-1 text-sm font-semibold text-slate-500">Productos</h2>
        {t.lines.length === 0 ? (
          <CardText className="px-1">Sin productos anotados.</CardText>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {t.lines.map((l) => <TripLineRow key={l.id} line={l} canManage={t.can_manage} />)}
          </div>
        )}
        {t.can_manage && <AddTripLineForm trip={t} />}
      </section>

      <section className="space-y-2">
        <h2 className="px-1 text-sm font-semibold text-slate-500">Gastos enlazados</h2>
        {t.expenses.length === 0 ? (
          <CardText className="px-1">Todavía no hay gasto enlazado.</CardText>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {t.expenses.map((e) => <TripExpenseRow key={e.transaction_id} trip={t} expense={e} lookups={lookups} />)}
          </div>
        )}
        {t.can_manage && <LinkExpense trip={t} lookups={lookups} />}
      </section>

      {t.can_manage && (editing
        ? <EditTripForm trip={t} onDone={() => setEditing(false)} />
        : <Button variant="outline" onClick={() => setEditing(true)}>Editar fecha, tienda o notas</Button>)}
    </div>
  )
}

function TripLineRow({ line, canManage }: { line: TripDetail['lines'][number]; canManage: boolean }) {
  const remove = useWrite('remove_shopping_trip_item')
  const onRemove = async () => {
    try {
      await remove.write({ p_line_id: line.id })
      toast.success('Producto quitado de la visita')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  return (
    <div className="flex items-center gap-3 px-4 py-3" data-testid="producto-visita">
      <div className="min-w-0 flex-1">
        <Link to={`/despensa/${line.item_id}`} className="truncate font-medium hover:underline">{line.name}</Link>
        <p className="text-sm text-slate-500">{formatQuantity(line.quantity, line.unit)}{line.price !== null ? ` · ${formatMoney(line.price)}` : ' · sin precio'}</p>
      </div>
      {canManage && (
        <Button size="sm" variant="ghost" disabled={remove.pending} aria-label={`Quitar ${line.name}`} onClick={() => void onRemove()}>Quitar</Button>
      )}
    </div>
  )
}

function AddTripLineForm({ trip }: { trip: TripDetail }) {
  const [open, setOpen] = useState(false)
  const pantry = usePantry(open ? trip.owner_id : undefined)
  const add = useWrite('add_shopping_trip_items')
  const [line, setLine] = useState<LineDraft>(blankLine())
  const [error, setError] = useState<string | null>(null)
  if (!open) return <Button variant="outline" onClick={() => setOpen(true)}><Plus className="h-4 w-4" aria-hidden /> Agregar producto</Button>
  if (pantry.isPending) return <Loading />
  if (pantry.error) return <Notice tone="error">{pantry.error.message}</Notice>
  const inTrip = new Set(trip.lines.map((l) => l.item_id))

  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    const built = buildLines([line])
    if ('error' in built) return setError(built.error)
    setError(null)
    try {
      await add.write({ p_trip_id: trip.id, p_lines: built.lines })
      setLine(blankLine())
      setOpen(false)
      toast.success('Producto agregado a la visita')
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Agregar producto a la visita">
        {(error || add.error) && <Notice tone="error">{error ?? add.error?.message}</Notice>}
        <LineFields n={1} line={line} set={(p) => setLine({ ...line, ...p })} categories={pantry.data.categories}
          items={pantry.data.items.filter((i) => !i.archived && !inTrip.has(i.id))} />
        <div className="flex gap-2">
          <Button type="submit" loading={add.pending}>Agregar</Button>
          <Button type="button" variant="ghost" onClick={() => setOpen(false)}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}

function TripExpenseRow({ trip, expense, lookups }: { trip: TripDetail; expense: TripDetail['expenses'][number]; lookups: Lookups }) {
  const unlink = useWrite('unlink_shopping_trip_expense')
  const voided = expense.status === 'void'
  const onUnlink = async () => {
    try {
      await unlink.write({ p_trip_id: trip.id, p_transaction_id: expense.transaction_id })
      toast.success('Enlace quitado. El gasto no cambió.')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  const label = expense.description || lookups.categoryById.get(expense.category_id ?? '')?.name || 'Gasto'
  return (
    <div className="flex items-center gap-3 px-4 py-3" data-testid="gasto-visita">
      <div className="min-w-0 flex-1">
        <Link to={`/movimientos/${expense.transaction_id}`} className={cn('truncate font-medium hover:underline', voided && 'line-through text-slate-400')}>{label}</Link>
        <p className="text-sm text-slate-500">
          {formatShortDay(expense.operation_date)} · {accountLabel(lookups.accountById.get(expense.account_id), lookups.ownerById)}
        </p>
        {voided && expense.replacement_id && (
          <p className="text-sm"><Link to={`/movimientos/${expense.replacement_id}`} className="font-medium text-brand-700">Ver el gasto que lo corrige</Link></p>
        )}
      </div>
      <div className="text-right">
        <p className={cn('tabular-nums', voided && 'line-through text-slate-400')}>{formatMoney(expense.amount)}</p>
        {voided && <Tag tone="warn">Anulado</Tag>}
      </div>
      {trip.can_manage && (
        <Button size="sm" variant="ghost" disabled={unlink.pending} aria-label={`Quitar enlace: ${label}`} onClick={() => void onUnlink()}>Quitar</Button>
      )}
    </div>
  )
}

function LinkExpense({ trip, lookups }: { trip: TripDetail; lookups: Lookups }) {
  const [open, setOpen] = useState(false)
  const candidates = useLinkableExpenses(trip.id, open)
  const link = useWrite('link_shopping_trip_expense')
  if (!open) return <Button variant="outline" onClick={() => setOpen(true)}>Enlazar un gasto que ya capturé</Button>
  if (candidates.isPending) return <Loading />
  if (candidates.error) return <Notice tone="error">{candidates.error.message}</Notice>

  const onLink = async (txId: string) => {
    try {
      await link.write({ p_trip_id: trip.id, p_transaction_id: txId })
      setOpen(false)
      toast.success('Gasto enlazado')
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card className="space-y-3">
      <CardTitle>Enlazar un gasto</CardTitle>
      <CardText>Gastos tuyos sin visita, cerca de la fecha. Enlazarlo no cambia tus saldos: el gasto ya está contado.</CardText>
      {link.error && <Notice tone="error">{link.error.message}</Notice>}
      {candidates.data.length === 0 ? (
        <CardText>No hay gastos para enlazar. Captura el gasto y vuelve aquí.</CardText>
      ) : (
        <div className="divide-y divide-slate-100 overflow-hidden rounded-xl border border-slate-200">
          {candidates.data.map((e) => {
            const label = e.description || lookups.categoryById.get(e.category_id ?? '')?.name || 'Gasto'
            return (
              <div key={e.transaction_id} className="flex items-center gap-3 px-3 py-2" data-testid="gasto-enlazable">
                <div className="min-w-0 flex-1">
                  <p className="truncate font-medium">{label}</p>
                  <p className="text-sm text-slate-500">{formatShortDay(e.operation_date)} · {accountLabel(lookups.accountById.get(e.account_id), lookups.ownerById)}</p>
                </div>
                <span className="tabular-nums">{formatMoney(e.amount)}</span>
                <Button size="sm" variant="outline" disabled={link.pending} aria-label={`Enlazar ${label}`} onClick={() => void onLink(e.transaction_id)}>Enlazar</Button>
              </div>
            )
          })}
        </div>
      )}
      <Button variant="ghost" onClick={() => setOpen(false)}>Cancelar</Button>
    </Card>
  )
}

function EditTripForm({ trip, onDone }: { trip: TripDetail; onDone: () => void }) {
  const update = useWrite('update_shopping_trip')
  const [date, setDate] = useState(trip.trip_date)
  const [store, setStore] = useState(trip.store ?? '')
  const [notes, setNotes] = useState(trip.notes ?? '')
  const [error, setError] = useState<string | null>(null)
  const onSubmit = async (event: FormEvent) => {
    event.preventDefault()
    if (!date || date > todayMx()) return setError('Elige la fecha de la visita (hoy o antes).')
    setError(null)
    try {
      await update.write({ p_trip_id: trip.id, p_expected_version: trip.version, p_trip_date: date,
        p_store: store.trim() || null, p_notes: notes.trim() || null })
      toast.success('Visita actualizada')
      onDone()
    } catch {
      /* se muestra abajo */
    }
  }
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-3" noValidate aria-label="Editar visita">
        {(error || update.error) && <Notice tone="error">{error ?? update.error?.message}</Notice>}
        <Field label="Fecha" type="date" value={date} max={todayMx()} onChange={(e) => setDate(e.target.value)}
          hint="Cambia la fecha de las compras en la despensa; la del gasto se cambia en el gasto." />
        <Field label="Tienda (opcional)" value={store} maxLength={80} onChange={(e) => setStore(e.target.value)} />
        <Field label="Notas (opcional)" value={notes} maxLength={500} onChange={(e) => setNotes(e.target.value)} />
        <div className="flex gap-2">
          <Button type="submit" loading={update.pending}>Guardar cambios</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}
