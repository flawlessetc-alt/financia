import { zodResolver } from '@hookform/resolvers/zod'
import { Archive, ArchiveRestore, Plus } from 'lucide-react'
import { useState } from 'react'
import { useForm } from 'react-hook-form'
import { Link, useNavigate, useParams } from 'react-router'
import { toast } from 'sonner'
import { z } from 'zod'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { SelectField } from '@/components/ui/select'
import { todayMx, formatDay } from '@/lib/dates'
import { formatMoney, parseAmountInput } from '@/lib/money'
import { useOperation } from '@/lib/rpc'
import { useMembership } from '@/app/household'
import { AllocationsSection } from './Allocations'
import { CardSection, NewCardForm } from './CardPages'
import { AccountHistorySection, ReconciliationSection } from './ReconciliationPages'
import { GoalLink } from './GoalsHome'
import { CustodyNotice, TandaShareAccountLink } from './TandaNotice'
import { ACCOUNT_KIND_LABEL, type Account, type AccountKind, useAccountEntries, useBalances, useOwnerTotals } from './data'
import { accountLabel, BalanceText, describeTransaction, Loading, ownerLabel, PageHeader, SignedAmount, sortOwners, useLookups } from './ui'

// ---------------------------------------------------------------------
// Lista de cuentas por titular
// ---------------------------------------------------------------------

export function AccountsPage() {
  const lookups = useLookups()
  const balances = useBalances()
  const totals = useOwnerTotals()
  const [showArchived, setShowArchived] = useState(false)

  if (lookups.loading || balances.isPending) return <Loading />
  if (lookups.error) return <Notice tone="error">{lookups.error.message}</Notice>

  const owners = sortOwners(lookups.owners, lookups.myOwner?.id)
  const archivedCount = lookups.accounts.filter((a) => a.archived_at).length

  return (
    <div className="space-y-6">
      <PageHeader
        title="Cuentas"
        description="Tu dinero, tus tarjetas y lo que tienen en común."
        action={
          <Link to="/cuentas/nueva">
            <Button size="sm"><Plus className="h-4 w-4" aria-hidden /> Nueva</Button>
          </Link>
        }
      />

      {owners.map((owner) => {
        const accounts = lookups.accounts.filter(
          (a) => a.owner_id === owner.id && (showArchived || !a.archived_at) && !(a.kind === 'owner_balance' && (balances.data?.get(a.id) ?? 0) === 0),
        )
        const t = totals.data?.get(owner.id)
        return (
          <section key={owner.id} className="space-y-2">
            <div className="flex items-baseline justify-between px-1">
              <h2 className="text-lg font-semibold">{owner.kind === 'shared' ? 'Ahorro común' : ownerLabel(owner, lookups.myOwner?.id)}</h2>
              {t && <span className="text-sm text-slate-500">Patrimonio {formatMoney(t.net_worth)}</span>}
            </div>
            {t && (
              <div className="grid grid-cols-2 gap-2 text-sm sm:grid-cols-4">
                <Stat label="Efectivo y débito" value={t.liquid} />
                <Stat label="Ahorro" value={t.savings} />
                <Stat label="Deudas" value={t.debts} />
                <Stat label="Te deben" value={t.receivable} />
              </div>
            )}
            {accounts.length === 0 ? (
              <Card><CardText>Aún no hay cuentas aquí.</CardText></Card>
            ) : (
              <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
                {accounts.map((account) => (
                  <Link key={account.id} to={`/cuentas/${account.id}`} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-slate-50">
                    <div className="min-w-0">
                      <p className="truncate font-medium">
                        {accountLabel(account, lookups.ownerById)}
                        {account.archived_at && <span className="ml-2 text-xs text-slate-500">(archivada)</span>}
                      </p>
                      <p className="text-sm text-slate-500">
                        {ACCOUNT_KIND_LABEL[account.kind]}
                        {account.kind === 'savings' && (account.is_liquid ? ' · cuenta como disponible' : ' · no cuenta como disponible')}
                      </p>
                    </div>
                    <BalanceText account={account} balance={balances.data?.get(account.id)} className="font-semibold" />
                  </Link>
                ))}
              </div>
            )}
          </section>
        )
      })}

      {archivedCount > 0 && (
        <Button variant="ghost" size="sm" onClick={() => setShowArchived((v) => !v)}>
          {showArchived ? 'Ocultar archivadas' : `Mostrar archivadas (${archivedCount})`}
        </Button>
      )}
    </div>
  )
}

function Stat({ label, value }: { label: string; value: number }) {
  return (
    <div className="rounded-xl bg-white p-3 shadow-sm ring-1 ring-slate-200">
      <p className="text-xs text-slate-500">{label}</p>
      <p className="tabular-nums font-semibold">{formatMoney(value)}</p>
    </div>
  )
}

// ---------------------------------------------------------------------
// Nueva cuenta
// ---------------------------------------------------------------------

const CREATABLE: AccountKind[] = ['checking', 'cash', 'savings', 'credit_card', 'loan']

const newAccountSchema = z.object({
  owner_id: z.string().min(1, 'Elige de quién es.'),
  kind: z.enum(['checking', 'cash', 'savings', 'credit_card', 'loan']),
  name: z.string().trim().min(1, 'Escribe un nombre.').max(60, 'Máximo 60 caracteres.'),
  opening: z.string().refine((v) => v.trim() === '' || parseAmountInput(v, { allowZero: true }) !== null, 'Escribe una cantidad válida (ej. 1500.50).'),
  opening_date: z.string().min(10, 'Elige una fecha.'),
  is_liquid: z.boolean(),
  institution: z.string().trim().max(60, 'Máximo 60 caracteres.'),
  last4: z.string().trim().refine((v) => v === '' || /^\d{4}$/.test(v), 'Deben ser 4 números.'),
})
type NewAccountValues = z.infer<typeof newAccountSchema>

export function NewAccountPage() {
  const { householdId } = useMembership()
  const lookups = useLookups()
  const navigate = useNavigate()
  const create = useOperation<Record<string, unknown>, { account_id: string }>('create_account')
  const form = useForm<NewAccountValues>({
    resolver: zodResolver(newAccountSchema),
    values: {
      owner_id: lookups.myOwner?.id ?? '',
      kind: 'checking',
      name: '',
      opening: '',
      opening_date: todayMx(),
      is_liquid: false,
      institution: '',
      last4: '',
    },
    resetOptions: { keepDirtyValues: true },
  })
  const kind = form.watch('kind')
  const owes = kind === 'loan'

  if (lookups.loading) return <Loading />
  const ownerOptions = lookups.owners.filter((o) => o.id === lookups.myOwner?.id || o.kind === 'shared')

  const kindSelect = (
    <SelectField label="Tipo de cuenta" {...form.register('kind')}>
      {CREATABLE.map((k) => <option key={k} value={k}>{ACCOUNT_KIND_LABEL[k]}</option>)}
    </SelectField>
  )

  if (kind === 'credit_card') {
    // Las tarjetas tienen su propio alta: corte, fecha límite y saldo desglosado (G.1).
    return (
      <div className="space-y-6">
        <PageHeader title="Nueva tarjeta de crédito" description="Con su día de corte y lo que debes hoy, la app calcula cuánto pagar en cada corte." />
        <Card className="space-y-4">
          {kindSelect}
          <NewCardForm ownerOptions={ownerOptions} defaultOwnerId={lookups.myOwner?.id ?? ''} />
        </Card>
      </div>
    )
  }

  const onSubmit = form.handleSubmit(async (values) => {
    try {
      const response = await create.mutateAsync({
        p_household_id: householdId,
        p_owner_id: values.owner_id,
        p_kind: values.kind,
        p_name: values.name,
        p_opening_balance: parseAmountInput(values.opening, { allowZero: true }) ?? '0',
        p_opening_date: values.opening_date,
        p_is_liquid: values.kind === 'savings' ? values.is_liquid : null,
        p_institution: values.institution || null,
        p_last4: values.last4 || null,
      })
      toast.success('Cuenta creada')
      navigate(`/cuentas/${response.result.account_id}`, { replace: true })
    } catch {
      /* el error se muestra arriba del formulario */
    }
  })

  return (
    <div className="space-y-6">
      <PageHeader title="Nueva cuenta" description="Efectivo, débito, ahorro, tarjeta o préstamo." />
      <Card>
        <form onSubmit={onSubmit} className="space-y-4" noValidate>
          {create.error && <Notice tone="error">{create.error.message}</Notice>}
          <SelectField label="¿De quién es?" {...form.register('owner_id')} error={form.formState.errors.owner_id?.message}>
            {ownerOptions.map((o) => (
              <option key={o.id} value={o.id}>{o.kind === 'shared' ? 'Ahorro común (de las dos personas)' : 'Mía'}</option>
            ))}
          </SelectField>
          {kindSelect}
          <Field label="Nombre" placeholder="Ej. Nómina BBVA, Efectivo, Tarjeta Oro" {...form.register('name')} error={form.formState.errors.name?.message} />
          <Field
            label={owes ? '¿Cuánto debes hoy?' : '¿Cuánto tienes hoy?'}
            inputMode="decimal"
            placeholder="0.00"
            hint={owes ? 'Lo que marca tu estado de cuenta o la app del banco. Si no debes nada, déjalo vacío.' : 'Puedes dejarlo vacío si empieza en cero.'}
            {...form.register('opening')}
            error={form.formState.errors.opening?.message}
          />
          <Field label="¿A qué fecha corresponde ese saldo?" type="date" {...form.register('opening_date')} error={form.formState.errors.opening_date?.message} />
          {kind === 'savings' && (
            <label className="flex items-start gap-3 rounded-xl border border-slate-200 p-3 text-sm">
              <input type="checkbox" className="mt-1 h-5 w-5" {...form.register('is_liquid')} />
              <span>
                <span className="font-medium">Contar este ahorro como dinero disponible</span>
                <br />
                <span className="text-slate-500">Normalmente no: así el ahorro no se gasta sin darte cuenta.</span>
              </span>
            </label>
          )}
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Banco (opcional)" {...form.register('institution')} error={form.formState.errors.institution?.message} />
            <Field label="Últimos 4 dígitos (opcional)" inputMode="numeric" maxLength={4} {...form.register('last4')} error={form.formState.errors.last4?.message} />
          </div>
          <Button type="submit" className="w-full" loading={create.isPending}>Crear cuenta</Button>
        </form>
      </Card>
    </div>
  )
}

// ---------------------------------------------------------------------
// Detalle de cuenta
// ---------------------------------------------------------------------

const editSchema = z.object({
  name: z.string().trim().min(1, 'Escribe un nombre.').max(60, 'Máximo 60 caracteres.'),
  is_liquid: z.boolean(),
  institution: z.string().trim().max(60, 'Máximo 60 caracteres.'),
  last4: z.string().trim().refine((v) => v === '' || /^\d{4}$/.test(v), 'Deben ser 4 números.'),
})

export function AccountDetailPage() {
  const { id = '' } = useParams()
  const lookups = useLookups()
  const balances = useBalances()
  const entries = useAccountEntries(id)
  const [editing, setEditing] = useState(false)

  if (lookups.loading || balances.isPending) return <Loading />
  const account = lookups.accountById.get(id)
  if (!account) return <Notice tone="error">No encontramos esta cuenta.</Notice>

  const owner = lookups.ownerById.get(account.owner_id)
  const canManage = account.kind !== 'owner_balance' && (owner?.kind === 'shared' || owner?.id === lookups.myOwner?.id)

  return (
    <div className="space-y-6">
      <div>
        <p className="text-sm text-slate-500">
          {ACCOUNT_KIND_LABEL[account.kind]} · {owner?.kind === 'shared' ? 'Ahorro común' : ownerLabel(owner, lookups.myOwner?.id)}
        </p>
        <h1 className="text-2xl font-semibold">{accountLabel(account, lookups.ownerById)}</h1>
        <p className="mt-2 text-3xl font-bold">
          <BalanceText account={account} balance={balances.data?.get(account.id)} />
        </p>
        {account.archived_at && <p className="mt-1 text-sm text-slate-500">Cuenta archivada</p>}
      </div>

      {canManage && !editing && (
        <div className="flex flex-wrap gap-2">
          <Button variant="outline" size="sm" onClick={() => setEditing(true)}>Editar datos</Button>
          <ArchiveButton account={account} />
        </div>
      )}
      {canManage && editing && <EditAccountForm account={account} onDone={() => setEditing(false)} />}

      <CustodyNotice accountId={account.id} />
      {account.savings_goal_id && (
        <p className="text-sm" data-testid="cuenta-dedicada">Dedicada a una meta: todo su saldo cuenta para ella. <GoalLink goalId={account.savings_goal_id} prefix="Ver" /></p>
      )}
      {!account.archived_at && <AllocationsSection account={account} canManage={canManage} />}
      {!account.archived_at && <CardSection account={account} canManage={canManage} />}
      {account.kind === 'loan' && (
        <Link to={`/deudas/${account.id}`} className="inline-block text-sm font-medium text-brand-700">Ver la deuda: pagos, intereses y calendario</Link>
      )}
      {account.kind === 'external_balance' && (
        <TandaShareAccountLink
          accountId={account.id}
          fallback={<Link to={`/deudas/${account.id}`} className="inline-block text-sm font-medium text-brand-700">Ver la deuda: pagos, intereses y calendario</Link>}
        />
      )}
      <ReconciliationSection account={account} canManage={canManage} />

      <section className="space-y-2">
        <h2 className="text-lg font-semibold">Movimientos</h2>
        {entries.isPending ? (
          <Loading />
        ) : entries.error ? (
          <Notice tone="error">{entries.error.message}</Notice>
        ) : entries.data.length === 0 ? (
          <Card><CardText>Sin movimientos todavía.</CardText></Card>
        ) : (
          <div className="divide-y divide-slate-100 overflow-hidden rounded-2xl border border-slate-200 bg-white">
            {entries.data.map((entry) => {
              const { title, detail } = describeTransaction(entry.transactions, lookups)
              return (
                <Link key={entry.id} to={`/movimientos/${entry.transaction_id}`} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-slate-50">
                  <div className="min-w-0">
                    <p className="truncate font-medium">{title}</p>
                    <p className="truncate text-sm text-slate-500">{formatDay(entry.transactions.operation_date)} · {detail}</p>
                  </div>
                  <SignedAmount value={entry.amount} />
                </Link>
              )
            })}
          </div>
        )}
      </section>

      <AccountHistorySection account={account} />
    </div>
  )
}

function ArchiveButton({ account }: { account: Account }) {
  const archive = useOperation<Record<string, unknown>, unknown>('set_account_archived')
  const archived = Boolean(account.archived_at)
  const onClick = async () => {
    try {
      await archive.mutateAsync({ p_account_id: account.id, p_expected_version: account.version, p_archived: !archived })
      toast.success(archived ? 'Cuenta reactivada' : 'Cuenta archivada')
    } catch (error) {
      toast.error((error as Error).message)
    }
  }
  return (
    <Button variant="ghost" size="sm" onClick={onClick} loading={archive.isPending}>
      {archived ? <ArchiveRestore className="h-4 w-4" aria-hidden /> : <Archive className="h-4 w-4" aria-hidden />}
      {archived ? 'Reactivar' : 'Archivar'}
    </Button>
  )
}

function EditAccountForm({ account, onDone }: { account: Account; onDone: () => void }) {
  const update = useOperation<Record<string, unknown>, unknown>('update_account')
  const form = useForm({
    resolver: zodResolver(editSchema),
    defaultValues: {
      name: account.name,
      is_liquid: account.is_liquid,
      institution: account.institution ?? '',
      last4: account.last4 ?? '',
    },
  })
  const onSubmit = form.handleSubmit(async (values) => {
    try {
      await update.mutateAsync({
        p_account_id: account.id,
        p_expected_version: account.version,
        p_name: values.name,
        p_is_liquid: account.kind === 'savings' ? values.is_liquid : null,
        p_institution: values.institution || null,
        p_last4: values.last4 || null,
      })
      toast.success('Cuenta actualizada')
      onDone()
    } catch {
      /* se muestra arriba */
    }
  })
  return (
    <Card>
      <form onSubmit={onSubmit} className="space-y-4" noValidate>
        <CardTitle>Editar datos</CardTitle>
        {update.error && <Notice tone="error">{update.error.message}</Notice>}
        <Field label="Nombre" {...form.register('name')} error={form.formState.errors.name?.message} />
        {account.kind === 'savings' && (
          <label className="flex items-center gap-3 text-sm">
            <input type="checkbox" className="h-5 w-5" {...form.register('is_liquid')} />
            Contar este ahorro como dinero disponible
          </label>
        )}
        <div className="grid gap-4 sm:grid-cols-2">
          <Field label="Banco (opcional)" {...form.register('institution')} error={form.formState.errors.institution?.message} />
          <Field label="Últimos 4 dígitos (opcional)" inputMode="numeric" maxLength={4} {...form.register('last4')} error={form.formState.errors.last4?.message} />
        </div>
        <p className="text-sm text-slate-500">El saldo inicial se corrige desde su movimiento "Saldo inicial".</p>
        <div className="flex gap-2">
          <Button type="submit" loading={update.isPending}>Guardar</Button>
          <Button type="button" variant="ghost" onClick={onDone}>Cancelar</Button>
        </div>
      </form>
    </Card>
  )
}
