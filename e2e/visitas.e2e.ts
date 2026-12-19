import { expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const dbError = (code: string) => ({ status: 400, json: { code: 'P0001', message: code, details: '', hint: null } })

const CAT_ABARROTES = '00000000-0000-4000-8000-0000000007a1'
const CAT_LACTEOS = '00000000-0000-4000-8000-0000000007a2'
const ARROZ = '00000000-0000-4000-8000-0000000007b1'
const HUEVO = '00000000-0000-4000-8000-0000000007b2'
const EH = '00000000-0000-4000-8000-0000000007c1'
const EV = '00000000-0000-4000-8000-0000000007c2'
const TRIP = '00000000-0000-4000-8000-0000000007d1'
const TX600 = '00000000-0000-4000-8000-0000000007e1'
const TX250 = '00000000-0000-4000-8000-0000000007e2'
const TX300 = '00000000-0000-4000-8000-0000000007e3'

const categories = [
  { id: CAT_ABARROTES, name: 'Abarrotes', version: 1, archived: false },
  { id: CAT_LACTEOS, name: 'Lácteos', version: 1, archived: false },
]
const item = (id: string, name: string, category_id: string, unit: string, stock: number) => ({
  id, version: 1, owner_id: IDS.ownerA, category_id, name, unit, min_quantity: null, notes: null, archived: false,
  stock, below_min: false, on_list: false,
})
const overview = {
  owner_id: IDS.ownerA, can_manage: true, categories, below_min_count: 0,
  items: [item(ARROZ, 'Arroz', CAT_ABARROTES, 'kg', 1), item(HUEVO, 'Huevo', CAT_LACTEOS, 'piece', 0)],
}

// Lo tachado de la lista: huevo (30 piezas) y "Velas" (texto libre).
const list = {
  owner_id: IDS.ownerA, list_id: 'l1', can_manage: true, suggestions: [],
  entries: [
    { id: EH, version: 2, item_id: HUEVO, text: null, name: 'Huevo', unit: 'piece', quantity: 30, stock: 0, category_id: CAT_LACTEOS, status: 'bought', bought_at: '2026-12-14T10:00:00Z' },
    { id: EV, version: 2, item_id: null, text: 'Velas', name: 'Velas', unit: null, quantity: null, stock: null, category_id: null, status: 'bought', bought_at: '2026-12-14T10:00:00Z' },
  ],
}

// Caso 9: 600 de tarjeta + 250 en efectivo; anotado 820.
const summary = (extra: Record<string, unknown> = {}) => ({
  id: TRIP, version: 1, owner_id: IDS.ownerA, trip_date: '2026-12-14', store: 'Súper Centro', notes: null,
  lines_count: 3, priced_lines: 3, unpriced_lines: 0, priced_total: 820, expenses_count: 2, void_expenses: 0,
  expenses_total: 850, expense_status: 'ok', difference: 30, ...extra,
})
const expense = (id: string, amount: number, account_id: string, extra: Record<string, unknown> = {}) => ({
  transaction_id: id, operation_date: '2026-12-14', amount, account_id, category_id: IDS.catSalud,
  description: 'Súper · Súper Centro', status: 'posted', replacement_id: null, ...extra,
})
const detail = (extra: Record<string, unknown> = {}) => ({
  ...summary(), can_manage: true,
  lines: [
    { id: 'ln1', item_id: ARROZ, name: 'Arroz', unit: 'kg', quantity: 2, price: 64, stock: 3 },
    { id: 'ln2', item_id: HUEVO, name: 'Huevo', unit: 'piece', quantity: 30, price: 96, stock: 30 },
    { id: 'ln3', item_id: 'varia', name: 'Despensa varia', unit: 'package', quantity: 1, price: 660, stock: 1 },
  ],
  expenses: [expense(TX600, 600, IDS.ta), expense(TX250, 250, IDS.ea)],
  ...extra,
})

test.describe('Visitas al súper (6B)', () => {
  test('desde la lista: registrar visita y gasto con dos pagos', async ({ page, mock }) => {
    mock.options.rpc = {
      shopping_list: () => ({ json: list }),
      pantry_overview: () => ({ json: overview }),
      create_shopping_trip: () => created({ id: TRIP, version: 1, transaction_ids: [TX600, TX250] }),
      shopping_trip_detail: () => ({ json: detail() }),
    }
    await page.goto('/despensa/lista')
    await page.getByRole('link', { name: 'Registrar visita al súper' }).click()
    await expect(page).toHaveURL(/\/despensa\/visitas\/nueva\?desde=lista$/)
    await expect(page.getByLabel('Producto 1')).toHaveValue(HUEVO)
    await expect(page.getByLabel('Cantidad 1 (piezas)')).toHaveValue('30')
    await expect(page.getByText('También salen de la lista: Velas.')).toBeVisible()
    await page.getByLabel('Precio 1 (opcional)').fill('96')
    await page.getByRole('button', { name: 'Agregar producto' }).click()
    await page.getByLabel('Producto 2').selectOption({ label: 'Arroz' })
    await page.getByLabel('Cantidad 2 (kg)').fill('2')
    await page.getByLabel('Precio 2 (opcional)').fill('64')
    await page.getByRole('button', { name: 'Agregar producto' }).click()
    await page.getByLabel('Producto 3').selectOption({ label: 'Producto nuevo…' })
    await page.getByLabel('Nombre del producto 3').fill('Despensa varia')
    await page.getByLabel('Categoría del producto 3').selectOption({ label: 'Abarrotes' })
    await page.getByLabel('Unidad del producto 3').selectOption('package')
    await page.getByLabel('Cantidad 3 (paquetes)').fill('1')
    await page.getByLabel('Precio 3 (opcional)').fill('660')

    await page.getByLabel('Cuenta del pago 1').selectOption({ label: 'Tarjeta Ana' })
    await page.getByLabel('Importe del pago 1').fill('600')
    await page.getByLabel('Categoría del pago 1').selectOption({ label: 'Salud' })
    await page.getByRole('button', { name: 'Agregar otro pago' }).click()
    await page.getByLabel('Cuenta del pago 2').selectOption({ label: 'Efectivo Ana' })
    await page.getByLabel('Importe del pago 2').fill('250')
    await page.getByRole('button', { name: 'Registrar visita y gasto' }).click()
    await expect(page.getByText('Completa el pago 2: cuenta, importe y categoría.')).toBeVisible()
    await page.getByLabel('Categoría del pago 2').selectOption({ label: 'Salud' })
    await page.getByLabel('Tienda (opcional)').fill('Súper Centro')
    await page.getByRole('button', { name: 'Registrar visita y gasto' }).click()

    await expect(page).toHaveURL(new RegExp(`/despensa/visitas/${TRIP}$`))
    expect(mock.calls.find((c) => c.fn === 'create_shopping_trip')?.body).toMatchObject({
      p_household_id: IDS.household, p_owner_id: IDS.ownerA, p_trip_date: '2026-12-14', p_store: 'Súper Centro', p_notes: null,
      p_lines: [
        { item_id: HUEVO, quantity: '30', price: '96.00' },
        { item_id: ARROZ, quantity: '2', price: '64.00' },
        { new_item: { name: 'Despensa varia', category_id: CAT_ABARROTES, unit: 'package' }, quantity: '1', price: '660.00' },
      ],
      p_payments: [
        { account_id: IDS.ta, amount: '600.00', category_id: IDS.catSalud },
        { account_id: IDS.ea, amount: '250.00', category_id: IDS.catSalud },
      ],
      p_list_entry_ids: [EV],
    })
  })

  test('detalle: lo anotado contra lo gastado, quitar y enlazar gastos', async ({ page, mock }) => {
    let current = detail()
    mock.options.rpc = {
      shopping_trip_detail: () => ({ json: current }),
      unlink_shopping_trip_expense: () => created({ id: TRIP, version: 2 }),
      linkable_trip_expenses: () => ({ json: [{ transaction_id: TX300, operation_date: '2026-12-13', amount: 300, account_id: IDS.da, category_id: IDS.catSalud, description: 'Súper chico' }] }),
      link_shopping_trip_expense: () => created({ id: TRIP, version: 3 }),
      remove_shopping_trip_item: () => dbError('stock_would_be_negative'),
    }
    await page.goto(`/despensa/visitas/${TRIP}`)
    const card = page.getByTestId('resumen-visita')
    await expect(card).toContainText('$850.00')
    await expect(card).toContainText('Anotaste $820.00 y el gasto fue $850.00: faltan $30.00 por anotar.')
    await expect(page.getByTestId('producto-visita')).toHaveCount(3)
    await expect(page.getByTestId('gasto-visita')).toHaveCount(2)

    await page.getByRole('button', { name: 'Quitar Huevo' }).click()
    await expect(page.getByText('No se puede: la existencia quedaría en negativo.')).toBeVisible()

    current = detail({ expense_status: 'void', void_expenses: 1, expenses_count: 1, expenses_total: 600, difference: -220,
      expenses: [expense(TX600, 600, IDS.ta), expense(TX250, 250, IDS.ea, { status: 'void' })] })
    await page.reload()
    await expect(page.getByText(/Un gasto enlazado se anuló/)).toBeVisible()
    await expect(card).toContainText('anotaste $220.00 de más')
    await expect(page.getByTestId('gasto-visita').last()).toContainText('Anulado')
    await page.getByRole('button', { name: 'Quitar enlace: Súper · Súper Centro' }).last().click()
    await expect.poll(() => mock.calls.find((c) => c.fn === 'unlink_shopping_trip_expense')?.body).toMatchObject({ p_trip_id: TRIP, p_transaction_id: TX250 })

    await page.getByRole('button', { name: 'Enlazar un gasto que ya capturé' }).click()
    await expect(page.getByTestId('gasto-enlazable')).toContainText('Súper chico')
    await page.getByRole('button', { name: 'Enlazar Súper chico' }).click()
    await expect(page.getByText('Gasto enlazado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'link_shopping_trip_expense')?.body).toMatchObject({ p_trip_id: TRIP, p_transaction_id: TX300 })
  })

  test('visitas de la otra persona: se ven, no se cambian', async ({ page, mock }) => {
    const beto = { ...summary({ owner_id: IDS.ownerB, store: null, expense_status: 'none', expenses_count: 0, expenses_total: 0, difference: null }) }
    mock.options.rpc = {
      shopping_trips: (body) => ({ json: body.p_owner_id === IDS.ownerB
        ? { owner_id: IDS.ownerB, can_manage: false, trips: [beto] }
        : { owner_id: IDS.ownerA, can_manage: true, trips: [summary()] } }),
      shopping_trip_detail: () => ({ json: { ...detail(), ...beto, can_manage: false, expenses: [] } }),
    }
    await page.goto('/despensa/visitas')
    await expect(page.getByTestId('visita')).toContainText('faltan $30.00 por anotar')
    await page.getByRole('radio', { name: 'Beto' }).click()
    await expect(page.getByText('Es la despensa de Beto: puedes verla, pero solo esa persona la cambia.')).toBeVisible()
    await expect(page.getByRole('link', { name: 'Registrar visita' })).toHaveCount(0)
    await expect(page.getByTestId('visita')).toContainText('Sin gasto')
    await page.getByTestId('visita').click()
    await expect(page.getByRole('button', { name: /^Quitar/ })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Enlazar un gasto que ya capturé' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Agregar producto' })).toHaveCount(0)
  })

  test('el gasto muestra su visita al súper', async ({ page, mock }) => {
    mock.options.transactions = [{
      id: TX600, type: 'expense', operation_date: '2026-12-14', amount: 600, account_id: IDS.ta, to_account_id: null,
      category_id: IDS.catSalud, description: 'Súper · Súper Centro', notes: null, status: 'posted', void_reason: null, voided_at: null,
      recorded_by: IDS.memberA, updated_by: IDS.memberA, recorded_at: '2026-12-14T18:00:00Z', updated_at: '2026-12-14T18:00:00Z',
      version: 1, installment_plan_id: null, replaces_transaction_id: null,
    }]
    mock.options.transactionEntries = [
      { id: 'e1', transaction_id: TX600, account_id: IDS.ta, category_id: null, owner_id: IDS.ownerA, amount: -600 },
      { id: 'e2', transaction_id: TX600, account_id: null, category_id: IDS.catSalud, owner_id: IDS.ownerA, amount: 600 },
    ]
    mock.options.tripLinks = [{ trip_id: TRIP, shopping_trips: { trip_date: '2026-12-14', store: 'Súper Centro' } }]
    mock.options.rpc = { shopping_trip_detail: () => ({ json: detail() }) }
    await page.goto(`/movimientos/${TX600}`)
    await page.getByRole('link', { name: /Visita al súper del .*14 de dic · Súper Centro/ }).click()
    await expect(page).toHaveURL(new RegExp(`/despensa/visitas/${TRIP}$`))
  })
})
