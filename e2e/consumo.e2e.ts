import { expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })

const CAT = '00000000-0000-4000-8000-0000000008a1'
const PAN = '00000000-0000-4000-8000-0000000008b1'
const LECHE = '00000000-0000-4000-8000-0000000008b2'
const W1 = '00000000-0000-4000-8000-0000000008c1'
const TRIP = '00000000-0000-4000-8000-0000000008d1'

// Cifras de fase6c_pruebas.sql: pan a 5.00 por pieza; 3 caducados = 15.00.
const pan = {
  id: PAN, version: 1, owner_id: IDS.ownerA, category_id: CAT, name: 'Pan', unit: 'piece', min_quantity: null, notes: null,
  archived: false, stock: 9, below_min: false, on_list: false,
}
const panDetail = (extra: Record<string, unknown> = {}) => ({
  ...pan, can_manage: true, category_name: 'Otros', last_unit_price: 5,
  movements: [
    { id: 'm2', kind: 'consumption', quantity: -1, occurred_on: '2026-12-14', note: null, created_at: '2026-12-14T11:00:00Z', balance: 9 },
    { id: 'm1', kind: 'purchase', quantity: 10, occurred_on: '2026-12-10', note: 'Visita al súper', created_at: '2026-12-10T10:00:00Z', balance: 10, trip_id: TRIP, price: 50 },
  ],
  prices: [{ trip_id: TRIP, trip_date: '2026-12-10', store: 'Súper Centro', quantity: 10, price: 50, unit_price: 5 }],
  waste: [],
  ...extra,
})

const insights = {
  owner_id: IDS.ownerA, from: '2026-09-16', to: '2026-12-14',
  frequent: [
    { item_id: LECHE, name: 'Leche', unit: 'l', times: 2, quantity: 10 },
    { item_id: PAN, name: 'Pan', unit: 'piece', times: 1, quantity: 10 },
  ],
  consumed: [{ item_id: LECHE, name: 'Leche', unit: 'l', times: 3, quantity: 10, estimated_value: 280 }],
  wasted: [{ item_id: PAN, name: 'Pan', unit: 'piece', times: 1, quantity: 3, estimated_value: 15 }],
  wasted_total: 15, unpriced_waste: 1,
  monthly: [
    { month: '2026-11-01', total: 500, expenses: 1 },
    { month: '2026-12-01', total: 600, expenses: 3 },
  ],
}

test.describe('Consumo, desperdicio e historial (6C)', () => {
  test('"Usé…" y "Se acabó" desde el producto', async ({ page, mock }) => {
    mock.options.rpc = {
      pantry_item_detail: () => ({ json: panDetail() }),
      consume_pantry_item: () => created({ id: PAN, consumed: 2, stock: 7 }),
    }
    await page.goto(`/despensa/${PAN}`)
    await expect(page.getByTestId('precio')).toContainText('$5.00 / pieza')
    await page.getByLabel('Usé (piezas)').fill('2')
    await page.getByRole('button', { name: 'Anotar consumo' }).click()
    await expect(page.getByText('Consumo anotado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'consume_pantry_item')?.body).toMatchObject({ p_item_id: PAN, p_quantity: '2', p_all: false })
    await page.getByRole('button', { name: 'Se acabó', exact: true }).click()
    await expect(page.getByText('Deja la existencia en cero (9 piezas como consumo).')).toBeVisible()
    await page.getByRole('button', { name: 'Sí, se acabó' }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'consume_pantry_item').at(-1)?.body).toMatchObject({ p_item_id: PAN, p_quantity: null, p_all: true })
  })

  test('desperdicio: solo con confirmación, con su valor estimado y se puede anular', async ({ page, mock }) => {
    let detail = panDetail()
    mock.options.rpc = {
      pantry_item_detail: () => ({ json: detail }),
      record_waste: () => created({ id: W1, version: 1, estimated_value: 15, stock: 6 }),
      void_waste_record: () => created({ id: W1, version: 2, stock: 9 }),
    }
    await page.goto(`/despensa/${PAN}`)
    await page.getByRole('button', { name: 'Se echó a perder…' }).click()
    await expect(page.getByText('El valor estimado usa el último precio anotado: $5.00 por pieza. Solo es informativo.')).toBeVisible()
    await page.getByLabel('Cuánto se desperdició (piezas)').fill('3')
    await page.getByRole('button', { name: 'Registrar desperdicio' }).click()
    await expect(page.getByText('Confirma que de verdad se desperdició.')).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'record_waste')).toBe(false)
    await page.getByLabel('Confirmo que se desperdició').check()
    await page.getByRole('button', { name: 'Registrar desperdicio' }).click()
    await expect(page.getByText('Desperdicio registrado: $15.00 estimados')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'record_waste')?.body).toMatchObject({
      p_item_id: PAN, p_quantity: '3', p_reason: 'expired', p_note: null, p_confirmed: true,
    })

    detail = panDetail({
      stock: 6,
      movements: [
        { id: 'm3', kind: 'waste', quantity: -3, occurred_on: '2026-12-14', note: 'Caducó', created_at: '2026-12-14T12:00:00Z', balance: 6,
          waste_record_id: W1, waste_version: 1, estimated_value: 15 },
        ...panDetail().movements,
      ],
    })
    await page.reload()
    const waste = page.getByTestId('movimiento').first()
    await expect(waste).toContainText('Desperdicio')
    await expect(waste).toContainText('Valor estimado $15.00')
    await waste.getByRole('button', { name: 'Anular desperdicio' }).click()
    await expect(page.getByText('Desperdicio anulado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'void_waste_record')?.body).toMatchObject({ p_record_id: W1, p_expected_version: 1 })
  })

  test('"Se acabó" desde la lista de la despensa pide confirmar', async ({ page, mock }) => {
    mock.options.rpc = {
      pantry_overview: () => ({ json: { owner_id: IDS.ownerA, can_manage: true, below_min_count: 0,
        categories: [{ id: CAT, name: 'Otros', version: 1, archived: false }], items: [pan] } }),
      consume_pantry_item: () => created({ id: PAN, consumed: 9, stock: 0 }),
    }
    await page.goto('/despensa')
    await page.getByRole('button', { name: 'Se acabó Pan' }).click()
    expect(mock.calls.some((c) => c.fn === 'consume_pantry_item')).toBe(false)
    await page.getByRole('button', { name: 'Sí, se acabó Pan' }).click()
    await expect(page.getByText('Pan: se acabó')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'consume_pantry_item')?.body).toMatchObject({ p_item_id: PAN, p_all: true })
  })

  test('historial: frecuentes, consumo, desperdicio y súper por mes', async ({ page, mock }) => {
    mock.options.rpc = { pantry_insights: () => ({ json: insights }) }
    await page.goto('/despensa/historial')
    await expect(page.getByTestId('frecuente').first()).toContainText('Leche')
    await expect(page.getByTestId('frecuente').first()).toContainText('2 veces · 10 litros')
    await expect(page.getByTestId('consumido')).toContainText('$280.00')
    await expect(page.getByTestId('desperdiciado')).toContainText('$15.00')
    await expect(page.getByText('Valor estimado desperdiciado: $15.00 (1 registro sin precio).')).toBeVisible()
    await expect(page.getByTestId('mes').first()).toContainText('$600.00')
    await expect(page.getByTestId('mes').first()).toContainText('3 gastos')
    expect(mock.calls.find((c) => c.fn === 'pantry_insights')?.body).toMatchObject({
      p_household_id: IDS.household, p_owner_id: IDS.ownerA, p_from: '2026-09-16', p_to: '2026-12-14',
    })
    await page.getByRole('radio', { name: '30 días' }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'pantry_insights').at(-1)?.body).toMatchObject({ p_from: '2026-11-15' })
  })
})
