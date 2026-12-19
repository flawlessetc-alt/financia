import { expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const G = '00000000-0000-4000-8000-0000000000fb'
const RENTA = '00000000-0000-4000-8000-0000000000fc'

// Cifras de fase5b_pruebas.sql (vista de A): empieza en 10,000; sueldo 6,000
// cada quincena; renta 7,000 cada 5; tarjeta 1,000 el 25 ene.
const item = (date: string, amount: number, label: string, kind: string, extra: Record<string, unknown> = {}) => ({
  date, due_date: date, amount, label, kind, source: kind === 'card_payment' ? 'card' : 'scheduled', ...extra,
})

const fortnights = [
  { fortnight: '2026-12-16', start_date: '2026-12-14', end_date: '2026-12-31', opening: 10000, income: 6000, commitments: 0, scenario: 0,
    closing: 16000, lowest: 10000, lowest_date: '2026-12-14', below_cushion: false,
    items: [item('2026-12-31', 6000, 'Sueldo Ana', 'income', { item_id: IDS.itemSueldo })] },
  { fortnight: '2027-01-01', start_date: '2027-01-01', end_date: '2027-01-15', opening: 16000, income: 6000, commitments: 7000, scenario: 0,
    closing: 15000, lowest: 9000, lowest_date: '2027-01-05', below_cushion: false,
    items: [item('2027-01-05', -7000, 'Renta', 'expense', { item_id: RENTA }), item('2027-01-15', 6000, 'Sueldo Ana', 'income', { item_id: IDS.itemSueldo })] },
  { fortnight: '2027-01-16', start_date: '2027-01-16', end_date: '2027-01-31', opening: 15000, income: 6000, commitments: 1000, scenario: 0,
    closing: 20000, lowest: 14000, lowest_date: '2027-01-25', below_cushion: false,
    items: [item('2027-01-25', -1000, 'Tarjeta Ana', 'card_payment'), item('2027-01-31', 6000, 'Sueldo Ana', 'income', { item_id: IDS.itemSueldo })] },
]

const run = (extra: Record<string, unknown> = {}) => ({
  start: 10000, cushion: 5000, until: '2027-12-31', lowest: 9000, lowest_date: '2027-01-05', lowest_fortnight: '2027-01-01',
  below_cushion: 0, below_zero: 0, closing: 20000, fortnights, ...extra,
})

const projection = (extra: Record<string, unknown> = {}) => ({
  view: 'member', owner_id: IDS.ownerA, today: '2026-12-14', real: 10000, allocated: 0, is_estimate: true, ...run(), ...extra,
})

const alt = (key: string, extra: Record<string, unknown>) => ({
  key, available: true, purchase_date: '2026-12-20', upfront: 0, payments_count: 1, first_payment_date: '2026-12-20',
  last_payment_date: '2026-12-20', max_per_fortnight: 12000, interest: 0, total_cost: 12000, new_debt: 0, lowest: 9000,
  lowest_date: '2027-01-05', lowest_fortnight: '2027-01-01', below_cushion: 0, closing: 0, verdict: 'ok', reasons: [], payments: [],
  ...extra,
})

/** CASO 8: compra de 12,000 el 20 dic. */
const simulation = {
  today: '2026-12-14', until: '2027-12-31', amount: 12000, date: '2026-12-20', cushion: 5000, goal_id: null, goal_saved: 0,
  base: { lowest: 9000, lowest_date: '2027-01-05', below_cushion: 0, closing: 70000, verdict: 'ok' },
  alternatives: [
    alt('cash', { upfront: 12000, lowest: -3000, below_cushion: 4, verdict: 'not_now',
      payments: [{ date: '2026-12-20', amount: 12000, label: 'Pago de contado', kind: 'purchase' }],
      reasons: [{ code: 'goes_negative', amount: -3000, date: '2027-01-05' }] }),
    alt('card', { lowest: 1000, lowest_date: '2027-02-05', below_cushion: 2, verdict: 'tight', new_debt: 12000, first_payment_date: '2027-01-25',
      payments: [{ date: '2027-01-25', amount: 12000, label: 'Pago de Tarjeta Ana', kind: 'card_payment', cutoff_date: '2027-01-05' }],
      reasons: [{ code: 'below_cushion', amount: 1000, date: '2027-02-05', cushion: 5000, fortnights: 2 }] }),
    alt('msi', { payments_count: 6, max_per_fortnight: 2000, new_debt: 12000, first_payment_date: '2027-01-25', last_payment_date: '2027-06-25',
      payments: [1, 2, 3, 4, 5, 6].map((k) => ({ date: `2027-0${k}-25`, amount: 2000, label: `Mensualidad ${k} de 6 (Tarjeta Ana)`, kind: 'msi_installment' })),
      reasons: [{ code: 'stays_above', amount: 9000, date: '2027-01-05', cushion: 5000 }] }),
    alt('loan', { upfront: 2000, payments_count: 13, max_per_fortnight: 2000, interest: 2055.45, total_cost: 14055.45, new_debt: 10000, lowest: 7000,
      payments: [{ date: '2026-12-20', amount: 2000, label: 'Enganche', kind: 'down_payment' },
        { date: '2027-01-20', amount: 1004.62, interest: 300, label: 'Pago 1 de 12 del crédito', kind: 'loan_payment' }],
      reasons: [{ code: 'stays_above', amount: 7000, date: '2027-01-05', cushion: 5000 }, { code: 'interest', amount: 2055.45 }] }),
    { key: 'wait', available: false, missing: 'save_per_fortnight' },
  ],
}

test.describe('Proyección y simulador (5B)', () => {
  test('proyección: desde Planeación, punto más bajo, colchón y detalle por quincena', async ({ page, mock }) => {
    mock.options.rpc = { projection: () => ({ json: projection() }) }
    await page.goto('/planeacion')
    await page.getByRole('link', { name: /Proyección y ¿qué pasa si…?/ }).click()
    await expect(page.getByTestId('resumen-proyeccion')).toContainText('$9,000.00')
    await expect(page.getByTestId('resumen-proyeccion')).toContainText('hoy empieza en $10,000.00')
    await expect(page.getByTestId('colchon')).toContainText('Colchón de seguridad: $5,000.00 · nunca baja de él')
    const rows = page.getByTestId('quincena')
    await expect(rows).toHaveCount(3)
    await expect(rows.nth(1)).toContainText('$15,000.00')
    await rows.nth(1).locator('summary').click()
    await expect(rows.nth(1)).toContainText('Renta')
    await expect(rows.nth(1)).toContainText('−$7,000.00')
    expect(mock.calls.find((c) => c.fn === 'projection')?.body).toMatchObject({
      p_household_id: IDS.household, p_view: 'member', p_owner_id: IDS.ownerA,
    })
    await page.getByRole('radio', { name: 'Juntos' }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'projection').at(-1)?.body).toMatchObject({ p_view: 'joint', p_owner_id: null })
    await expect(page.getByTestId('colchon')).toContainText('la suma de los de cada quien')
  })

  test('colchón de seguridad (D13): se guarda con su propia operación', async ({ page, mock }) => {
    mock.options.rpc = {
      projection: () => ({ json: projection() }),
      set_safety_cushion: () => created({ owner_id: IDS.ownerA, safety_cushion: 6000 }),
    }
    await page.goto('/planeacion/proyeccion')
    await page.getByRole('button', { name: 'Cambiar colchón' }).click()
    await page.getByLabel('Importe del colchón').fill('6000')
    await page.getByRole('button', { name: 'Guardar' }).click()
    await expect(page.getByText('Colchón guardado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'set_safety_cushion')?.body).toMatchObject({ p_owner_id: IDS.ownerA, p_amount: '6000.00' })
  })

  test('¿qué pasa si…?: un gasto y quitar un pago, sin guardar nada', async ({ page, mock }) => {
    mock.options.rpc = {
      projection: () => ({ json: projection() }),
      what_if: () => ({ json: {
        today: '2026-12-14', events: [], skipped: [], verdict: 'tight', without: run(),
        with: run({ lowest: 2500, lowest_date: '2027-01-05', below_cushion: 1, closing: 13500 }),
        difference: { lowest: -6500, closing: -6500 },
      } }),
    }
    await page.goto('/planeacion/proyeccion')
    await page.getByRole('button', { name: 'Calcular' }).click()
    await expect(page.getByText('Agrega algo al escenario.')).toBeVisible()
    await page.getByLabel('Concepto (opcional)').fill('Celular')
    await page.getByLabel('Importe').fill('6500')
    await page.getByLabel('Fecha').fill('2027-01-04')
    await page.getByRole('button', { name: 'Agregar al escenario' }).click()
    await page.getByLabel('Quitar un pago').selectOption(`${RENTA}|2027-01-05`)
    await page.getByRole('button', { name: 'Quitar', exact: true }).click()
    await expect(page.getByRole('list', { name: 'Escenario' })).toContainText('Sin pagar: Renta')
    await page.getByRole('button', { name: 'Calcular' }).click()
    await expect(page.getByTestId('resultado-escenario')).toContainText('Se puede, pero queda justo')
    await expect(page.getByTestId('resultado-escenario')).toContainText('$2,500.00')
    expect(mock.calls.find((c) => c.fn === 'what_if')?.body).toMatchObject({
      p_view: 'member', p_owner_id: IDS.ownerA,
      p_scenario: {
        events: [{ date: '2027-01-04', amount: '6500.00', direction: 'outflow', label: 'Celular' }],
        skip: [{ item_id: RENTA, due_date: '2027-01-05' }],
      },
    })
    // Al abrir la app se generan los avisos del día (7A): no toca dinero ni el escenario.
    expect(mock.calls.some((c) => !['projection', 'what_if', 'refresh_notifications'].includes(c.fn) && c.body.p_request_id)).toBe(false)
  })

  test('simulador: CASO 8 con contado, tarjeta, 6 MSI y crédito', async ({ page, mock }) => {
    mock.options.rpc = { simulate_purchase: () => ({ json: simulation }) }
    await page.goto('/mas')
    await page.getByRole('link', { name: /Simular una compra/ }).click()
    await page.getByRole('button', { name: 'Simular' }).click()
    await expect(page.getByText('Escribe cuánto cuesta.')).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'simulate_purchase')).toBe(false)
    await page.getByLabel('¿Cuánto cuesta?').fill('12000')
    await page.getByLabel('¿Cuándo la comprarías?').fill('2026-12-20')
    await page.getByLabel('Meses sin intereses').selectOption('6')
    await page.getByText('Comparar con un crédito').click()
    await page.getByLabel('Enganche').fill('2000')
    await page.getByLabel('Tasa de interés anual (%)').fill('36')
    await page.getByLabel('Número de pagos').fill('12')
    await page.getByRole('button', { name: 'Simular' }).click()
    await expect(page.getByTestId('alt-cash')).toContainText('No conviene ahora')
    await expect(page.getByTestId('alt-cash')).toContainText('El saldo bajaría a -$3,000.00')
    await expect(page.getByTestId('alt-card')).toContainText('Se puede, pero queda justo')
    await expect(page.getByTestId('alt-card')).toContainText('debajo del colchón de $5,000.00 en 2 quincenas')
    await expect(page.getByTestId('alt-msi')).toContainText('Se puede')
    await expect(page.getByTestId('alt-msi')).toContainText('6 de $2,000.00')
    await expect(page.getByTestId('alt-loan')).toContainText('$14,055.45')
    await expect(page.getByTestId('alt-loan')).toContainText('Pagarías $2,055.45 de intereses.')
    await expect(page.getByTestId('alt-wait')).toContainText('Escribe cuánto apartarías por quincena')
    expect(mock.calls.find((c) => c.fn === 'simulate_purchase')?.body).toMatchObject({
      p_household_id: IDS.household, p_view: 'member', p_owner_id: IDS.ownerA, p_amount: '12000.00', p_date: '2026-12-20',
      p_options: {
        card_account_id: IDS.ta, msi_months: 6,
        loan: { down_payment: '2000.00', annual_rate: '36.00', payments: 12, frequency: 'monthly' },
      },
    })
  })

  test('simular desde una compra futura: se llena con la meta', async ({ page, mock }) => {
    mock.options.goalDetail = {
      id: G, version: 1, kind: 'purchase', name: 'Laptop', description: null, owner_id: IDS.ownerA, is_shared: false, can_manage: true,
      target_amount: 12000, target_date: null, priority: 'medium', status: 'active', payment_method: 'msi', allows_financing: true,
      saved: 3000, saved_allocations: 3000, saved_accounts: 0, remaining: 9000, percent: 25, reached: false, fortnights_left: null,
      per_fortnight: null, is_late: false, thinking: false, think_until: null, think_done: false,
      by_owner: [{ owner_id: IDS.ownerA, amount: 3000 }], purchase_transaction_id: null, closed_at: null, created_at: '2026-12-10T10:00:00Z',
      as_of: '2026-12-14', allocations: [], accounts: [],
    }
    mock.options.rpc = { simulate_purchase: () => ({ json: { ...simulation, goal_id: G, goal_saved: 3000 } }) }
    await page.goto(`/metas/${G}`)
    await page.getByRole('button', { name: 'Simular la compra' }).click()
    await expect(page.getByText('Simulando').first()).toContainText('Laptop')
    await expect(page.getByText('Simulando').first()).toContainText('llevas $3,000.00 ahorrado')
    await expect(page.getByLabel('¿Cuánto cuesta?')).toHaveValue('12000')
    await expect(page.getByLabel('Meses sin intereses')).toHaveValue('6')
    await page.getByLabel('Para esperar y ahorrar: ¿cuánto apartarías por quincena? (opcional)').fill('3000')
    await page.getByRole('button', { name: 'Simular' }).click()
    await expect(page.getByTestId('alt-msi')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'simulate_purchase')?.body).toMatchObject({
      p_amount: '12000.00', p_date: '2026-12-14', p_options: { goal_id: G, msi_months: 6, save_per_fortnight: '3000.00' },
    })
  })
})
