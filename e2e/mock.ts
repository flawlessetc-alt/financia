import { test as base, type Page, type Route } from '@playwright/test'

/**
 * Supabase simulado para las pruebas en navegador (decisión P4b).
 * Solo datos ficticios. Las cifras de "disponible" las calcula la base real
 * (y las prueban los archivos de supabase/tests); aquí solo se comprueba que
 * la app pide lo correcto y muestra lo que recibe.
 */

export const FAKE_SUPABASE = 'http://127.0.0.1:54399'

export const IDS = {
  userA: '00000000-0000-4000-8000-0000000000a1',
  memberA: '00000000-0000-4000-8000-0000000000a2',
  memberB: '00000000-0000-4000-8000-0000000000b2',
  household: '00000000-0000-4000-8000-000000000001',
  ownerA: '00000000-0000-4000-8000-0000000000a3',
  ownerB: '00000000-0000-4000-8000-0000000000b3',
  ownerC: '00000000-0000-4000-8000-0000000000c3',
  da: '00000000-0000-4000-8000-0000000000d1',
  ea: '00000000-0000-4000-8000-0000000000d2',
  cc: '00000000-0000-4000-8000-0000000000d3',
  db: '00000000-0000-4000-8000-0000000000d4',
  catSueldo: '00000000-0000-4000-8000-0000000000e1',
  catInternet: '00000000-0000-4000-8000-0000000000e2',
  catSalud: '00000000-0000-4000-8000-0000000000e3',
  itemInternet: '00000000-0000-4000-8000-0000000000f1',
  itemSueldo: '00000000-0000-4000-8000-0000000000f2',
  itemTandaB: '00000000-0000-4000-8000-0000000000f3',
  itemLuz: '00000000-0000-4000-8000-0000000000f4',
  allocation: '00000000-0000-4000-8000-0000000000a9',
  ta: '00000000-0000-4000-8000-0000000000d5',
  planTv: '00000000-0000-4000-8000-0000000000a8',
  txTv: '00000000-0000-4000-8000-0000000000a7',
  statementDec: '00000000-0000-4000-8000-0000000000a6',
  pa: '00000000-0000-4000-8000-0000000000d6',
  debtPa: '00000000-0000-4000-8000-0000000000a5',
  itemPa: '00000000-0000-4000-8000-0000000000f5',
}

const owners = [
  { id: IDS.ownerA, kind: 'member', member_id: IDS.memberA, display_name: 'Ana', status: 'active' },
  { id: IDS.ownerB, kind: 'member', member_id: IDS.memberB, display_name: 'Beto', status: 'active' },
  { id: IDS.ownerC, kind: 'shared', member_id: null, display_name: 'Ahorro común', status: 'active' },
]

const account = (id: string, name: string, kind: string, owner_id: string, is_liquid: boolean) => ({
  id, name, kind, owner_id, is_liquid, counterpart_owner_id: null, counterparty_id: null,
  institution: null, last4: null, archived_at: null, version: 1,
})

const accounts = [
  account(IDS.da, 'Débito Ana', 'checking', IDS.ownerA, true),
  account(IDS.ea, 'Efectivo Ana', 'cash', IDS.ownerA, true),
  account(IDS.cc, 'Cuenta común', 'savings', IDS.ownerC, false),
  account(IDS.db, 'Débito Beto', 'checking', IDS.ownerB, true),
  account(IDS.ta, 'Tarjeta Ana', 'credit_card', IDS.ownerA, false),
]

/** Préstamo de Ana (3A): solo aparece si la prueba lo pide (withLoan). */
export const loanAccount = account(IDS.pa, 'Préstamo auto', 'loan', IDS.ownerA, false)

/** Respuesta de debts_overview con el préstamo de Ana (cifras de la base). */
export const debtPa = {
  id: IDS.debtPa, version: 1, account_id: IDS.pa, name: 'Préstamo auto', kind: 'loan', owner_id: IDS.ownerA, archived: false,
  creditor: 'Banco Uno', original_amount: 60000, annual_rate: 24, contracted_on: '2026-06-01', maturity_on: '2028-06-01', notes: null,
  owed: 50000, capital_paid: 0, interest_paid: 0, payments_count: 0, last_payment_on: null, overdue_count: 1, overdue_amount: 3000,
  status: 'overdue', suggested_interest: 1000,
  schedule: { item_id: IDS.itemPa, version: 1, expected_amount: 3000, recurrence: 'monthly', starts_on: '2026-12-10', ends_on: '2028-06-01', account_id: IDS.da },
  next_payment: { due_date: '2026-12-10', expected_amount: 3000, pending_amount: 3000, status: 'pending', occurrence_version: 0 },
}
export const debtsOverview = {
  as_of: '2026-12-14', total_owed: 59800,
  by_owner: [{ owner_id: IDS.ownerA, owed: 59800 }],
  debts: [debtPa],
  cards: [{ account_id: IDS.ta, name: 'Tarjeta Ana', owner_id: IDS.ownerA, owed: 9800 }],
}

const categories = [
  { id: IDS.catSueldo, name: 'Sueldo', kind: 'income', system_key: null, is_member_internal: false, archived_at: null, version: 1 },
  { id: IDS.catInternet, name: 'Teléfono e internet', kind: 'expense', system_key: null, is_member_internal: false, archived_at: null, version: 1 },
  { id: IDS.catSalud, name: 'Salud', kind: 'expense', system_key: null, is_member_internal: false, archived_at: null, version: 1 },
]

const item = (id: string, purpose: string, title: string, owner_id: string, amount: number | null, recurrence: string,
  starts_on: string, account_id: string | null, category_id: string | null) => ({
  id, purpose, direction: purpose === 'income' ? 'inflow' : 'outflow', title, owner_id, expected_amount: amount,
  amount_is_estimate: false, account_id, to_account_id: null, category_id, recurrence, starts_on, ends_on: null,
  notes: null, archived_at: null, created_by: IDS.memberA, version: 1,
})

export const scheduledItems = [
  item(IDS.itemSueldo, 'income', 'Sueldo', IDS.ownerA, 10000, 'semimonthly', '2026-12-15', IDS.da, IDS.catSueldo),
  item(IDS.itemInternet, 'expense', 'Internet', IDS.ownerA, 600, 'monthly', '2026-12-10', IDS.da, IDS.catInternet),
  item(IDS.itemTandaB, 'expense', 'Tanda de Beto', IDS.ownerB, 1000, 'monthly', '2026-12-20', IDS.db, IDS.catSalud),
  item(IDS.itemLuz, 'expense', 'Luz', IDS.ownerA, null, 'once', '2026-12-22', IDS.da, IDS.catInternet),
]

const occurrence = (it: (typeof scheduledItems)[number], due_date: string, fortnight_start: string,
  extra: Partial<Record<string, unknown>> = {}) => ({
  item_id: it.id, due_date, fortnight_start, occurrence_id: null, occurrence_version: 0, title: it.title,
  purpose: it.purpose, direction: it.direction, owner_id: it.owner_id, account_id: it.account_id,
  to_account_id: null, category_id: it.category_id, amount_is_estimate: false, expected_amount: it.expected_amount,
  confirmed_amount: 0, pending_amount: it.expected_amount ?? 0, status: 'pending', is_overdue: false, is_waived: false,
  item_version: 1, ...extra,
})

export const plannedOccurrences = [
  occurrence(scheduledItems[1]!, '2026-12-10', '2026-12-01', { is_overdue: true }),
  occurrence(scheduledItems[0]!, '2026-12-15', '2026-12-01'),
  occurrence(scheduledItems[2]!, '2026-12-20', '2026-12-16'),
  occurrence(scheduledItems[3]!, '2026-12-22', '2026-12-16'),
  occurrence(scheduledItems[0]!, '2026-12-31', '2026-12-16'),
]

/** Respuesta de availability para la vista personal de Ana (cifras de la base). */
export const availabilityMe = {
  view: 'member', owner_ids: [IDS.ownerA], as_of: '2026-12-14', horizon: '2026-12-15', horizon_reason: 'next_income',
  real: 12900, allocated: 2000, committed: 2100, overdue: 600, card_committed: 0, unused_credit: 0, unknown_amount_count: 1, available: 8800,
  expected_income: 10000, projected_at_horizon: 18800, receivable: 7000, payable: 0, debts: 5000,
  next_income: { date: '2026-12-15', amount: 10000, unknown_amount: false, titles: ['Sueldo'] },
  items: [
    { item_id: IDS.itemInternet, due_date: '2026-12-10', direction: 'outflow', purpose: 'expense', title: 'Internet', owner_id: IDS.ownerA,
      expected_amount: 600, confirmed_amount: 0, pending_amount: 600, status: 'pending', amount_is_estimate: false, is_overdue: true },
    { item_id: IDS.itemSueldo, due_date: '2026-12-15', direction: 'inflow', purpose: 'income', title: 'Sueldo', owner_id: IDS.ownerA,
      expected_amount: 10000, confirmed_amount: 0, pending_amount: 10000, status: 'pending', amount_is_estimate: false, is_overdue: false },
  ],
}

export const availabilityJoint = {
  ...availabilityMe, view: 'joint', owner_ids: [IDS.ownerA, IDS.ownerB, IDS.ownerC], horizon: '2026-12-31',
  horizon_reason: 'end_of_month', real: 35100, committed: 3100, overdue: 0, unknown_amount_count: 0, available: 30000,
  expected_income: 32000, projected_at_horizon: 61900, receivable: 0, payable: 0, next_income: null, items: [],
}

/** Tarjeta de Ana (corte día 5, paga 20 días después). Cifras como las daría la base. */
const cycle = (cutoff_date: string, due_date: string, status: string, amount_due: number, pending: number,
  extra: Partial<Record<string, unknown>> = {}) => ({
  period_start: '2026-11-06', cutoff_date, due_date, statement_id: null, has_statement: false, statement_amount: null,
  regular_charges: amount_due, installments: 0, payments_applied: amount_due - pending, amount_due, pending, status,
  is_estimate: true, needs_statement: false, ...extra,
})

export const cardOverview = {
  account_id: IDS.ta, name: 'Tarjeta Ana', owner_id: IDS.ownerA, as_of: '2026-12-14', cutoff_day: 5,
  due_rule: 'days_after_cutoff', due_value: 20, credit_limit: 30000, starts_on: '2026-12-01', version: 1,
  debt: 9800, balance: -9800, unused_credit: 20200,
  cycles: [
    cycle('2027-01-05', '2027-01-25', 'open', 2800, 2800, { period_start: '2026-12-06', installments: 1000, regular_charges: 1800 }),
    cycle('2026-12-05', '2026-12-25', 'closed', 5000, 5000, { needs_statement: true }),
  ],
  plans: [
    { id: IDS.planTv, description: 'Televisión', total_amount: 6000, installments_count: 6, installment_amount: 1000,
      last_installment_amount: 1000, first_cutoff_date: '2027-01-05', is_existing: false, status: 'active', version: 1,
      transaction_id: IDS.txTv, billed_count: 0, remaining_count: 6, remaining_amount: 6000,
      next_cutoff: '2027-01-05', last_cutoff: '2027-06-05' },
  ],
}

export const cardCommitments = [
  { account_id: IDS.ta, card_name: 'Tarjeta Ana', owner_id: IDS.ownerA, period_start: '2026-11-06', cutoff_date: '2026-12-05',
    due_date: '2026-12-25', amount_due: 5000, payments_applied: 0, pending: 5000, status: 'closed', is_estimate: true, needs_statement: true },
]

export interface RpcCall {
  fn: string
  body: Record<string, unknown>
}

export interface MockOptions {
  availability?: (body: Record<string, unknown>) => unknown
  rpc?: Record<string, (body: Record<string, unknown>) => { status?: number; json: unknown }>
  /** Bandeja de avisos (7A); por omisión, vacía. */
  inbox?: unknown | (() => unknown)
  allocations?: unknown[]
  allocationTotals?: unknown[]
  cardCommitments?: unknown[]
  cardOverview?: unknown
  cardStatements?: unknown[]
  reconciliationOverview?: (body: Record<string, unknown>) => unknown
  reconciledUntil?: unknown[]
  accountHistory?: unknown[]
  attachments?: unknown[]
  transactions?: unknown[]
  transactionEntries?: unknown[]
  personalExports?: unknown[]
  ownerTotals?: unknown[]
  /** Simula a alguien que ya no pertenece a ningún espacio. */
  noMembership?: boolean
  /** Respuesta de Storage (subir, firmar). */
  storage?: (path: string, method: string) => { status?: number; json: unknown } | undefined
  /** Agrega el préstamo de Ana a las cuentas (3A). */
  withLoan?: boolean
  debtsOverview?: unknown
  debtPayments?: unknown[]
  /** Acuerdos (3B): objeto fijo o función (para simular cambios en tiempo real). */
  agreementsOverview?: unknown | (() => unknown)
  agreementDetail?: unknown
  /** Tandas (4A). */
  tandasOverview?: unknown | (() => unknown)
  tandaDetail?: unknown | (() => unknown)
  /** Tandas en las que participas (4C). */
  tandaSharesOverview?: unknown | (() => unknown)
  tandaShareDetail?: unknown | (() => unknown)
  /** Metas (5A). */
  goalsOverview?: unknown | (() => unknown)
  goalDetail?: unknown | (() => unknown)
  /** Visita a la que está enlazado un gasto (6B). */
  tripLinks?: unknown[]
}

export interface Mock {
  calls: RpcCall[]
  unmocked: string[]
  options: MockOptions
}

function fakeJwt(): string {
  const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString('base64url')
  const exp = Math.floor(Date.now() / 1000) + 24 * 3600
  return `${encode({ alg: 'HS256', typ: 'JWT' })}.${encode({ sub: IDS.userA, role: 'authenticated', aud: 'authenticated', exp })}.firma-ficticia`
}

async function handle(route: Route, mock: Mock) {
  const request = route.request()
  const url = new URL(request.url())
  const path = url.pathname
  const json = (body: unknown, status = 200) => route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body) })

  if (path.startsWith('/rest/v1/rpc/')) {
    const fn = path.slice('/rest/v1/rpc/'.length)
    const body = (request.postDataJSON() ?? {}) as Record<string, unknown>
    mock.calls.push({ fn, body })
    const custom = mock.options.rpc?.[fn]
    if (custom) {
      const r = custom(body)
      return json(r.json, r.status ?? 200)
    }
    if (fn === 'availability') {
      return json(mock.options.availability ? mock.options.availability(body) : body.p_view === 'joint' ? availabilityJoint : availabilityMe)
    }
    if (fn === 'planned_occurrences') return json(plannedOccurrences)
    if (fn === 'card_commitments') return json(mock.options.cardCommitments ?? [])
    if (fn === 'card_overview') return json(mock.options.cardOverview ?? cardOverview)
    if (fn === 'account_reconciliation_overview') {
      return json(mock.options.reconciliationOverview?.(body) ?? {
        account_id: body.p_account_id, kind: 'checking', date: body.p_date, balance_at_date: 10400, reconciled_until: null, reconciliations: [],
      })
    }
    if (fn === 'account_history') return json(mock.options.accountHistory ?? [])
    if (fn === 'debts_overview') return json(mock.options.debtsOverview ?? { ...debtsOverview, debts: [], total_owed: 9800, by_owner: [{ owner_id: IDS.ownerA, owed: 9800 }] })
    if (fn === 'debt_payments') return json(mock.options.debtPayments ?? [])
    if (fn === 'agreements_overview') {
      const o = mock.options.agreementsOverview
      return json((typeof o === 'function' ? o() : o) ?? { as_of: '2026-12-14', agreements: [], pairs: [], actions_for_me: 0 })
    }
    if (fn === 'agreement_detail' && mock.options.agreementDetail) return json(mock.options.agreementDetail)
    if (fn === 'tandas_overview') {
      const o = mock.options.tandasOverview
      return json((typeof o === 'function' ? o() : o) ?? { as_of: '2026-12-14', tandas: [], custody_by_account: [] })
    }
    if (fn === 'tanda_detail' && mock.options.tandaDetail) {
      const o = mock.options.tandaDetail
      return json(typeof o === 'function' ? o() : o)
    }
    if (fn === 'tanda_shares_overview') {
      const o = mock.options.tandaSharesOverview
      return json((typeof o === 'function' ? o() : o) ?? { as_of: '2026-12-14', shares: [] })
    }
    if (fn === 'tanda_share_detail' && mock.options.tandaShareDetail) {
      const o = mock.options.tandaShareDetail
      return json(typeof o === 'function' ? o() : o)
    }
    if (fn === 'goals_overview') {
      const o = mock.options.goalsOverview
      return json((typeof o === 'function' ? o() : o) ?? { as_of: '2026-12-14', goals: [] })
    }
    if (fn === 'goal_detail' && mock.options.goalDetail) {
      const o = mock.options.goalDetail
      return json(typeof o === 'function' ? o() : o)
    }
    if (fn === 'notifications_inbox') {
      const o = mock.options.inbox
      return json((typeof o === 'function' ? o() : o) ?? { today: '2026-12-14', unread: 0, items: [] })
    }
    if (fn === 'refresh_notifications') return json({ status: 'created', result: { created: 0, resolved: 0 } })
    if (fn === 'get_operation_result') return json(null)
    mock.unmocked.push(`rpc ${fn}`)
    return json({ message: 'no simulado' }, 404)
  }

  if (path.startsWith('/rest/v1/')) {
    const table = path.slice('/rest/v1/'.length)
    const select = url.searchParams.get('select') ?? ''
    switch (table) {
      case 'household_members':
        if (select.includes('households')) {
          if (mock.options.noMembership) return json(null)
          return json({ id: IDS.memberA, role: 'admin', household_id: IDS.household, households: { id: IDS.household, name: 'Casa de prueba' } })
        }
        return json([
          { id: IDS.memberA, profiles: { display_name: 'Ana' } },
          { id: IDS.memberB, profiles: { display_name: 'Beto' } },
        ])
      case 'economic_owners': return json(owners)
      case 'accounts': return json(mock.options.withLoan ? [...accounts, loanAccount] : accounts)
      case 'categories': return json(categories)
      case 'account_balances':
        return json([
          { account_id: IDS.da, balance: 10400 }, { account_id: IDS.ea, balance: 2500 },
          { account_id: IDS.cc, balance: 3500 }, { account_id: IDS.db, balance: 22200 }, { account_id: IDS.ta, balance: -9800 },
          ...(mock.options.withLoan ? [{ account_id: IDS.pa, balance: -50000 }] : []),
        ])
      case 'owner_totals': return json(mock.options.ownerTotals ?? [])
      case 'transactions': {
        const rows = mock.options.transactions ?? []
        const byId = url.searchParams.get('id')?.replace(/^eq\./, '')
        if (byId) {
          const found = rows.find((r) => (r as { id: string }).id === byId)
          return request.headers()['accept']?.includes('vnd.pgrst.object') ? json(found ?? null) : json(found ? [found] : [])
        }
        return json(rows)
      }
      case 'transaction_entries': return json(mock.options.transactionEntries ?? [])
      case 'account_reconciliations': return json(mock.options.reconciledUntil ?? [])
      case 'attachments': return json(mock.options.attachments ?? [])
      case 'personal_exports': return json(mock.options.personalExports ?? [])
      case 'audit_logs': return json([])
      case 'household_invitations': return json([])
      case 'correction_proposals': return json([])
      case 'scheduled_items': return json(scheduledItems)
      case 'allocations': return json(mock.options.allocations ?? [])
      case 'account_allocation_totals': return json(mock.options.allocationTotals ?? [])
      case 'card_statements': return json(mock.options.cardStatements ?? [])
      case 'shopping_trip_transactions': return json(mock.options.tripLinks ?? [])
      default:
        mock.unmocked.push(`tabla ${table}`)
        return json({ message: 'no simulado' }, 404)
    }
  }

  if (path.startsWith('/storage/v1/')) {
    mock.calls.push({ fn: `storage ${request.method()} ${path}`, body: {} })
    const custom = mock.options.storage?.(path, request.method())
    if (custom) return json(custom.json, custom.status ?? 200)
    mock.unmocked.push(`storage ${path}`)
    return json({ message: 'no simulado' }, 404)
  }

  if (path.startsWith('/auth/v1/')) {
    mock.unmocked.push(`auth ${path}`)
    return json({}, 200)
  }
  mock.unmocked.push(path)
  return route.abort()
}

/** Abre una sesión ficticia de Ana y simula Supabase. */
export async function setupMock(page: Page, options: MockOptions = {}): Promise<Mock> {
  const mock: Mock = { calls: [], unmocked: [], options }
  const session = {
    access_token: fakeJwt(),
    token_type: 'bearer',
    expires_in: 24 * 3600,
    expires_at: Math.floor(Date.now() / 1000) + 24 * 3600,
    refresh_token: 'refresh-ficticio',
    user: {
      id: IDS.userA, aud: 'authenticated', role: 'authenticated', email: 'ana@financia.test',
      user_metadata: { display_name: 'Ana' }, app_metadata: {}, created_at: '2026-12-01T00:00:00Z',
    },
  }
  // supabase-js guarda la sesión en "sb-<primera parte del host>-auth-token".
  await page.addInitScript((value) => {
    window.localStorage.setItem('sb-127-auth-token', value)
  }, JSON.stringify(session))

  await page.route(`${FAKE_SUPABASE}/**`, (route) => handle(route, mock))
  // Red de seguridad: nada puede salir hacia un proyecto real de Supabase.
  await page.route(/supabase\.co/, (route) => {
    mock.unmocked.push(`REAL ${route.request().url()}`)
    return route.abort()
  })
  // Tiempo real: se acepta la conexión y no se envían avisos.
  await page.routeWebSocket(/\/realtime\/v1\/websocket/, () => {})
  return mock
}

/** Día fijo de las pruebas: los datos simulados están pensados para esta fecha. */
export const TODAY = '2026-12-14T12:00:00-06:00'

export const test = base.extend<{ mock: Mock }>({
  // auto: toda prueba usa el Supabase simulado, aunque no pida "mock".
  mock: [
    async ({ page }, use) => {
      await page.clock.setFixedTime(new Date(TODAY))
      const mock = await setupMock(page)
      await use(mock)
      // Ninguna petición puede quedar sin simular.
      if (mock.unmocked.length > 0) throw new Error(`Peticiones sin simular: ${mock.unmocked.join(', ')}`)
    },
    { auto: true },
  ],
})

export { expect } from '@playwright/test'
