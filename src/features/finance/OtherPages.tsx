import { Bell, BookOpen, CalendarCheck, Calculator, ChevronRight, CircleDollarSign, FolderTree, LogOut, MessageCircleQuestion, PiggyBank, RefreshCw, ShoppingBasket, Target, Users, Wallet } from 'lucide-react'
import { useState } from 'react'
import { Link } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { Segmented } from '@/components/ui/select'
import { formatMonth } from '@/lib/dates'
import { formatMoney } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { supabase } from '@/lib/supabase'
import { type Category, useSharedHistory } from './data'
import { Loading, PageHeader, useLookups } from './ui'

// ---------------------------------------------------------------------
// Ahorro común: historial mensual (D3a)
// ---------------------------------------------------------------------

export function SharedSavingsPage() {
  const lookups = useLookups()
  const history = useSharedHistory(12)
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  const members = lookups.owners.filter((o) => o.kind === 'member')
  const sharedAccounts = lookups.accounts.filter((a) => a.owner_id === shared?.id && !a.archived_at)

  if (lookups.loading || history.isPending) return <Loading />
  if (history.error) return <Notice tone="error">{history.error.message}</Notice>

  const months = [...history.data].reverse() // más reciente primero
  const current = months[0]
  const hasActivity = months.some((m) => Number(m.closing_balance) !== 0 || Object.keys(m.contributions).length > 0)

  return (
    <div className="space-y-6">
      <PageHeader title="Ahorro común" description="Lo que tienen ahorrado entre las dos personas y cuánto ha puesto cada quien." />

      <Card className="space-y-1">
        <CardText>Ahorrado hoy</CardText>
        <p className="text-3xl font-bold tabular-nums">{formatMoney(current?.closing_balance ?? 0)}</p>
        {sharedAccounts.length === 0 && (
          <CardText>
            Aún no tienen una cuenta de ahorro común. <Link to="/cuentas/nueva" className="font-medium text-brand-700 underline">Crear una</Link> (elige "Ahorro común" en "¿De quién es?").
          </CardText>
        )}
      </Card>

      {sharedAccounts.length > 0 && (
        <div className="flex flex-wrap gap-2">
          <Link to="/registrar?tipo=contribution"><Button size="sm">Aportar</Button></Link>
          <Link to="/registrar?tipo=withdrawal"><Button size="sm" variant="outline">Retirar</Button></Link>
        </div>
      )}

      {hasActivity && (
        <section className="space-y-2">
          <h2 className="text-lg font-semibold">Mes por mes</h2>
          <div className="overflow-x-auto rounded-2xl border border-slate-200 bg-white">
            <table className="w-full min-w-[520px] text-sm">
              <thead className="bg-slate-50 text-left text-slate-600">
                <tr>
                  <th scope="col" className="px-3 py-2 font-medium">Mes</th>
                  {members.map((m) => (
                    <th key={m.id} scope="col" className="px-3 py-2 text-right font-medium">Aportó {m.id === lookups.myOwner?.id ? 'tú' : m.display_name}</th>
                  ))}
                  <th scope="col" className="px-3 py-2 text-right font-medium">Retiros</th>
                  <th scope="col" className="px-3 py-2 text-right font-medium">Gastos</th>
                  <th scope="col" className="px-3 py-2 text-right font-medium">Saldo al cierre</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {months.map((m) => (
                  <tr key={m.month_start}>
                    <th scope="row" className="px-3 py-2 text-left font-medium capitalize">{formatMonth(m.month_start)}</th>
                    {members.map((o) => (
                      <td key={o.id} className="px-3 py-2 text-right tabular-nums">{m.contributions[o.id] ? formatMoney(m.contributions[o.id]) : '—'}</td>
                    ))}
                    <td className="px-3 py-2 text-right tabular-nums">
                      {Object.keys(m.withdrawals).length > 0
                        ? Object.entries(m.withdrawals).map(([ownerId, value]) => (
                            <span key={ownerId} className="block">
                              {formatMoney(value)} <span className="text-slate-500">({ownerId === lookups.myOwner?.id ? 'tú' : lookups.ownerById.get(ownerId)?.display_name})</span>
                            </span>
                          ))
                        : '—'}
                    </td>
                    <td className="px-3 py-2 text-right tabular-nums">{Number(m.expenses) ? formatMoney(m.expenses) : '—'}</td>
                    <td className="px-3 py-2 text-right font-semibold tabular-nums">{formatMoney(m.closing_balance)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <p className="text-xs text-slate-500">Las aportaciones no cuentan como gasto de quien aporta: el dinero sigue siendo de ustedes.</p>
        </section>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------
// Categorías
// ---------------------------------------------------------------------

export function CategoriesPage() {
  const { householdId } = useMembership()
  const lookups = useLookups()
  const [kind, setKind] = useState<'expense' | 'income'>('expense')
  const [name, setName] = useState('')
  const create = useOperation<Record<string, unknown>, unknown>('create_category')

  if (lookups.loading) return <Loading />
  const list = lookups.categories.filter((c) => c.kind === kind && !c.is_member_internal && !c.system_key)
  const active = list.filter((c) => !c.archived_at)
  const archived = list.filter((c) => c.archived_at)

  const add = async (event: React.FormEvent) => {
    event.preventDefault()
    if (!name.trim()) return
    try {
      await create.mutateAsync({ p_household_id: householdId, p_kind: kind, p_name: name.trim() })
      setName('')
      toast.success('Categoría agregada')
    } catch {
      /* se muestra abajo */
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title="Categorías" description="Para saber en qué se va y de dónde llega el dinero." />
      <Segmented label="Tipo" value={kind} onChange={setKind} options={[{ value: 'expense', label: 'Gastos' }, { value: 'income', label: 'Ingresos' }]} />
      <form onSubmit={add} className="flex items-end gap-2" noValidate>
        <div className="flex-1">
          <Field label="Nueva categoría" maxLength={60} value={name} onChange={(e) => setName(e.target.value)} placeholder={kind === 'expense' ? 'Ej. Café' : 'Ej. Aguinaldo'} />
        </div>
        <Button type="submit" loading={create.isPending}>Agregar</Button>
      </form>
      {create.error && <Notice tone="error">{create.error.message}</Notice>}
      <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
        {active.map((c) => <CategoryRow key={c.id} category={c} />)}
      </div>
      {archived.length > 0 && (
        <details>
          <summary className="cursor-pointer text-sm text-slate-600">Archivadas ({archived.length})</summary>
          <div className="mt-2 divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {archived.map((c) => <CategoryRow key={c.id} category={c} />)}
          </div>
        </details>
      )}
    </div>
  )
}

function CategoryRow({ category }: { category: Category }) {
  const update = useOperation<Record<string, unknown>, unknown>('update_category')
  const [editing, setEditing] = useState(false)
  const [name, setName] = useState(category.name)
  const save = async (archived: boolean, newName = category.name) => {
    try {
      await update.mutateAsync({ p_category_id: category.id, p_expected_version: category.version, p_name: newName, p_archived: archived })
      setEditing(false)
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  return (
    <div className="flex items-center gap-2 px-4 py-2">
      {editing ? (
        <>
          <input aria-label="Nombre" className="h-10 flex-1 rounded-lg border border-slate-300 px-3" value={name} maxLength={60} onChange={(e) => setName(e.target.value)} />
          <Button size="sm" loading={update.isPending} onClick={() => save(Boolean(category.archived_at), name.trim())}>Guardar</Button>
          <Button size="sm" variant="ghost" onClick={() => setEditing(false)}>Cancelar</Button>
        </>
      ) : (
        <>
          <span className="flex-1">{category.name}</span>
          {!category.archived_at && <Button size="sm" variant="ghost" onClick={() => setEditing(true)}>Renombrar</Button>}
          <Button size="sm" variant="ghost" loading={update.isPending} onClick={() => save(!category.archived_at)}>
            {category.archived_at ? 'Reactivar' : 'Archivar'}
          </Button>
        </>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------
// Más
// ---------------------------------------------------------------------

const MORE_LINKS = [
  { to: '/preguntar', label: 'Pregúntale a FINANCIA', description: 'Respuestas rápidas con tus cifras: disponible, pagos, deudas y ahorro.', Icon: MessageCircleQuestion },
  { to: '/cierre', label: 'Cierre semanal', description: 'Lo que entró, salió y quedó pendiente cada semana.', Icon: CalendarCheck },
  { to: '/avisos', label: 'Avisos y recordatorios', description: 'Lo que vence pronto, tus recordatorios y las notificaciones del celular.', Icon: Bell },
  { to: '/cuentas', label: 'Cuentas', description: 'Saldos, apartados y movimientos de cada cuenta.', Icon: Wallet },
  { to: '/ahorro-comun', label: 'Ahorro común', description: 'Historial de lo ahorrado entre las dos personas.', Icon: PiggyBank },
  { to: '/metas', label: 'Metas', description: 'Ahorro con propósito y compras futuras.', Icon: Target },
  { to: '/simulador', label: 'Simular una compra', description: 'Contado, tarjeta, meses, crédito o esperar: qué conviene.', Icon: Calculator },
  { to: '/despensa', label: 'Despensa', description: 'Lo que hay en casa, la lista de compras y las visitas al súper.', Icon: ShoppingBasket },
  { to: '/tandas', label: 'Tandas', description: 'Tandas que administran o en las que participan.', Icon: CircleDollarSign },
  { to: '/categorias', label: 'Categorías', description: 'Agregar, renombrar o archivar.', Icon: FolderTree },
  { to: '/manual', label: 'Manual de uso', description: 'Paso a paso para usar FINANCIA, también en PDF.', Icon: BookOpen },
  { to: '/espacio', label: 'Espacio', description: 'Integrantes e invitaciones.', Icon: Users },
  { to: '/prueba-sincronizacion', label: 'Prueba de sincronización', description: 'Comprobar el tiempo real entre dispositivos.', Icon: RefreshCw },
]

export function MorePage() {
  return (
    <div className="space-y-6">
      <PageHeader title="Más" />
      <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
        {MORE_LINKS.map(({ to, label, description, Icon }) => (
          <Link key={to} to={to} className="flex items-center gap-3 px-4 py-3 hover:bg-slate-50">
            <Icon className="h-5 w-5 text-brand-600" aria-hidden />
            <div className="flex-1">
              <p className="font-medium">{label}</p>
              <p className="text-sm text-slate-500">{description}</p>
            </div>
            <ChevronRight className="h-4 w-4 text-slate-400" aria-hidden />
          </Link>
        ))}
      </div>
      <Button variant="ghost" className="w-full" onClick={() => supabase.auth.signOut()}>
        <LogOut className="h-4 w-4" aria-hidden /> Cerrar sesión
      </Button>
    </div>
  )
}
