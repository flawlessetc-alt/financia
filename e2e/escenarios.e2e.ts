import { expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const dbError = (code: string) => ({ status: 400, json: { code: 'P0001', message: code, details: '', hint: null } })
const G = '00000000-0000-4000-8000-0000000000fb'
const S1 = '00000000-0000-4000-8000-0000000000c1'
const S2 = '00000000-0000-4000-8000-0000000000c2'

// Cifras de fase5c_pruebas.sql: S1 "A meses" (12,000 el 20 dic) y S2 "En febrero".
const alt = (key: string, extra: Record<string, unknown> = {}) => ({
  key, available: true, purchase_date: '2026-12-20', upfront: 0, payments_count: 1, first_payment_date: '2026-12-20',
  last_payment_date: '2026-12-20', max_per_fortnight: 12000, interest: 0, total_cost: 12000, new_debt: 0, lowest: 9000,
  lowest_date: '2027-01-05', lowest_fortnight: '2027-01-01', below_cushion: 0, closing: 0, verdict: 'ok', reasons: [], payments: [],
  ...extra,
})

const simulation = {
  today: '2026-12-14', until: '2027-12-31', amount: 12000, date: '2026-12-20', cushion: 5000, goal_id: null, goal_saved: 0,
  base: { lowest: 9000, lowest_date: '2027-01-05', below_cushion: 0, closing: 70000, verdict: 'ok' },
  alternatives: [
    alt('cash', { upfront: 12000, lowest: -3000, verdict: 'not_now', reasons: [{ code: 'goes_negative', amount: -3000, date: '2027-01-05' }] }),
    alt('card', { lowest: 1000, verdict: 'tight' }),
    { key: 'msi', available: false, missing: 'msi_months' },
    { key: 'loan', available: false, missing: 'loan' },
    { key: 'wait', available: false, missing: 'save_per_fortnight' },
  ],
}

const summary = (extra: Record<string, unknown> = {}) => ({
  id: S1, name: 'A meses', view: 'member', owner_id: IDS.ownerA, savings_goal_id: G, goal_name: 'Laptop', amount: 12000,
  purchase_date: '2026-12-20', options: {}, simulated_on: '2026-12-14', created_at: '2026-12-14T10:00:00Z', created_by: IDS.memberA,
  cushion: 5000, can_manage: true, verdicts: [{ key: 'cash', verdict: 'not_now' }, { key: 'msi', verdict: 'ok' }], ...extra,
})

const small = (lowest: number, verdict: string, total = 12000) => ({ available: true, verdict, lowest, total_cost: total })
const none = { available: false, missing: 'loan' }

const detail = (extra: Record<string, unknown> = {}) => ({
  ...summary(),
  as_of: '2026-12-14', now_date: '2026-12-20', date_moved: false, now_error: null,
  then_result: simulation, now_result: simulation,
  then_base: { lowest: 9000, lowest_date: '2027-01-05', below_cushion: 0, closing: 0, verdict: 'ok' },
  now_base: { lowest: 14000, lowest_date: '2027-01-05', below_cushion: 0, closing: 0, verdict: 'ok' },
  alternatives: [
    { key: 'cash', then: small(-3000, 'not_now'), now: small(2000, 'tight'), lowest_change: 5000 },
    { key: 'card', then: none, now: none, lowest_change: null },
    { key: 'msi', then: small(9000, 'ok'), now: small(14000, 'ok'), lowest_change: 5000 },
    { key: 'loan', then: none, now: none, lowest_change: null },
    { key: 'wait', then: none, now: none, lowest_change: null },
  ],
  ...extra,
})

test.describe('Escenarios guardados (5C)', () => {
  test('guardar la simulación: la base la vuelve a calcular', async ({ page, mock }) => {
    mock.options.rpc = {
      simulate_purchase: () => ({ json: simulation }),
      save_purchase_scenario: () => created({ id: S1 }),
      purchase_scenario_detail: () => ({ json: detail() }),
    }
    await page.goto('/simulador')
    await page.getByLabel('¿Cuánto cuesta?').fill('12000')
    await page.getByLabel('¿Cuándo la comprarías?').fill('2026-12-20')
    await page.getByRole('button', { name: 'Simular' }).click()
    await expect(page.getByLabel('Nombre del escenario')).toHaveValue('Compra de $12,000.00')
    await page.getByLabel('Nombre del escenario').fill('')
    await page.getByRole('button', { name: 'Guardar escenario' }).click()
    await expect(page.getByText('Ponle un nombre al escenario.')).toBeVisible()
    await page.getByLabel('Nombre del escenario').fill('De contado o tarjeta')
    await page.getByRole('button', { name: 'Guardar escenario' }).click()
    await expect(page.getByText('Escenario guardado').first()).toBeVisible()
    const body = mock.calls.find((c) => c.fn === 'save_purchase_scenario')?.body
    expect(body).toMatchObject({
      p_household_id: IDS.household, p_name: 'De contado o tarjeta', p_view: 'member', p_owner_id: IDS.ownerA,
      p_amount: '12000.00', p_date: '2026-12-20', p_options: { card_account_id: IDS.ta },
    })
    expect(body).not.toHaveProperty('p_result')
    await page.getByRole('link', { name: 'Verlo' }).click()
    await expect(page).toHaveURL(new RegExp(`/simulador/escenarios/${S1}$`))
  })

  test('volver a un escenario: lo que decía entonces y lo que dice hoy', async ({ page, mock }) => {
    mock.options.rpc = { purchase_scenario_detail: () => ({ json: detail() }) }
    await page.goto(`/simulador/escenarios/${S1}`)
    await expect(page.getByRole('heading', { name: 'A meses', exact: true })).toBeVisible()
    await expect(page.getByTestId('sin-compra')).toContainText('lo más bajo era $9,000.00; hoy es $14,000.00')
    const cash = page.getByTestId('entonces-hoy-cash')
    await expect(cash).toContainText('Cuando lo guardaste te quedaban -$3,000.00 en el punto más bajo; hoy, $2,000.00 (+$5,000.00)')
    await expect(cash).toContainText('No conviene ahora')
    await expect(cash).toContainText('Se puede, pero queda justo')
    await expect(page.getByTestId('entonces-hoy-loan')).toHaveCount(0)
    expect(mock.calls.find((c) => c.fn === 'purchase_scenario_detail')?.body).toMatchObject({ p_scenario_id: S1 })
  })

  test('fecha que ya pasó y algo que hoy ya no se puede calcular', async ({ page, mock }) => {
    mock.options.rpc = {
      purchase_scenario_detail: () => ({ json: detail({
        date_moved: true, now_date: '2026-12-14', now_error: 'account_archived', now_result: null, now_base: null,
        alternatives: detail().alternatives.map((a) => ({ ...a, now: null, lowest_change: null })),
      }) }),
    }
    await page.goto(`/simulador/escenarios/${S1}`)
    await expect(page.getByText('La fecha de compra ya pasó', { exact: false })).toBeVisible()
    await expect(page.getByText('Hoy no se puede volver a calcular', { exact: false })).toBeVisible()
    await expect(page.getByTestId('entonces-hoy-cash')).toContainText('te quedaban -$3,000.00 en el punto más bajo.')
  })

  test('borrar: pide confirmación y no toca movimientos', async ({ page, mock }) => {
    mock.options.rpc = {
      purchase_scenario_detail: () => ({ json: detail() }),
      delete_purchase_scenario: () => created({ id: S1, deleted: true }),
      purchase_scenarios: () => ({ json: { as_of: '2026-12-14', scenarios: [] } }),
    }
    await page.goto(`/simulador/escenarios/${S1}`)
    await page.getByRole('button', { name: 'Borrar escenario' }).click()
    await expect(page.getByText('No cambia ningún movimiento ni saldo', { exact: false })).toBeVisible()
    await page.getByRole('button', { name: 'Sí, borrar' }).click()
    await expect(page.getByText('Escenario borrado')).toBeVisible()
    await expect(page).toHaveURL(/\/simulador\/escenarios$/)
    expect(mock.calls.find((c) => c.fn === 'delete_purchase_scenario')?.body).toMatchObject({ p_scenario_id: S1 })
  })

  test('la otra persona no ve "Borrar" en un escenario que no maneja', async ({ page, mock }) => {
    mock.options.rpc = { purchase_scenario_detail: () => ({ json: detail({ can_manage: false }) }) }
    await page.goto(`/simulador/escenarios/${S1}`)
    await expect(page.getByRole('heading', { name: 'A meses', exact: true })).toBeVisible()
    await expect(page.getByRole('button', { name: 'Borrar escenario' })).toHaveCount(0)
  })

  test('lista y comparar dos de la misma compra', async ({ page, mock }) => {
    mock.options.rpc = {
      purchase_scenarios: () => ({ json: { as_of: '2026-12-14', scenarios: [
        summary(), summary({ id: S2, name: 'En febrero', purchase_date: '2027-02-01', verdicts: [{ key: 'cash', verdict: 'tight' }] }),
      ] } }),
      compare_purchase_scenarios: () => ({ json: {
        a: summary(), b: summary({ id: S2, name: 'En febrero', purchase_date: '2027-02-01' }),
        base: { a: detail().then_base, b: detail().then_base },
        alternatives: [
          { key: 'cash', a: small(-3000, 'not_now'), b: small(1000, 'tight'), lowest_diff: 4000, total_cost_diff: 0 },
          { key: 'card', a: none, b: none, lowest_diff: null, total_cost_diff: null },
          { key: 'msi', a: small(9000, 'ok'), b: none, lowest_diff: null, total_cost_diff: null },
          { key: 'loan', a: none, b: none, lowest_diff: null, total_cost_diff: null },
          { key: 'wait', a: none, b: none, lowest_diff: null, total_cost_diff: null },
        ],
      } }),
    }
    await page.goto(`/simulador/escenarios?meta=${G}`)
    const rows = page.getByTestId('escenario')
    await expect(rows).toHaveCount(2)
    await expect(rows.first()).toContainText('Laptop')
    await expect(rows.first()).toContainText('De contado: no conviene ahora')
    expect(mock.calls.find((c) => c.fn === 'purchase_scenarios')?.body).toMatchObject({ p_goal_id: G })
    const compare = page.getByRole('button', { name: 'Comparar los dos' })
    await expect(compare).toBeDisabled()
    await page.getByLabel('Comparar A meses').check()
    await page.getByLabel('Comparar En febrero').check()
    await compare.click()
    await expect(page).toHaveURL(new RegExp(`/simulador/comparar\\?a=${S1}&b=${S2}$`))
    await expect(page.getByTestId('comparar-cash')).toContainText('lo más bajo cambia +$4,000.00 y el costo sin cambio')
    await expect(page.getByTestId('comparar-msi')).toContainText('No se simuló')
    await expect(page.getByTestId('comparar-loan')).toHaveCount(0)
  })

  test('comparar compras distintas explica por qué no se puede', async ({ page, mock }) => {
    mock.options.rpc = { compare_purchase_scenarios: () => dbError('scenario_mismatch') }
    await page.goto(`/simulador/comparar?a=${S1}&b=${S2}`)
    await expect(page.getByText('Solo se comparan dos escenarios distintos de la misma compra.')).toBeVisible()
  })
})
