import { expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const G1 = '00000000-0000-4000-8000-0000000000f7'
const G2 = '00000000-0000-4000-8000-0000000000f8'
const AL1 = '00000000-0000-4000-8000-0000000000f9'
const TX = '00000000-0000-4000-8000-0000000000fa'

/** G1 de fase5a_pruebas.sql: Emergencias de Ana, 5,000 de 10,000, 714.29 por quincena. */
const goal = (extra: Record<string, unknown> = {}) => ({
  id: G1, version: 1, kind: 'savings', name: 'Emergencias', description: null, owner_id: IDS.ownerA, is_shared: false,
  can_manage: true, target_amount: 10000, target_date: '2027-03-31', priority: 'high', status: 'active',
  payment_method: null, allows_financing: false, saved: 5000, saved_allocations: 2000, saved_accounts: 3000,
  remaining: 5000, percent: 50, reached: false, fortnights_left: 7, per_fortnight: 714.29, is_late: false,
  thinking: false, think_until: null, think_done: false, by_owner: [{ owner_id: IDS.ownerA, amount: 5000 }],
  purchase_transaction_id: null, closed_at: null, created_at: '2026-12-10T10:00:00Z',
  ...extra,
})

const detail = (extra: Record<string, unknown> = {}) => ({
  ...goal(),
  as_of: '2026-12-14',
  allocations: [
    { id: AL1, account_id: IDS.da, amount: 2000, version: 1, released_at: null, created_at: '2026-12-10T10:00:00Z', can_manage: true },
  ],
  accounts: [],
  ...extra,
})

/** Laptop: compra de Ana, a meses. */
const laptop = (extra: Record<string, unknown> = {}) => detail({
  id: G2, kind: 'purchase', name: 'Laptop', target_amount: 12000, target_date: null, priority: 'medium',
  payment_method: 'msi', allows_financing: true, saved: 1500, saved_allocations: 1500, saved_accounts: 0,
  remaining: 10500, percent: 12, fortnights_left: null, per_fortnight: null, ...extra,
})

test.describe('Metas y compras futuras (5A)', () => {
  test('alta: meta de ahorro con fecha', async ({ page, mock }) => {
    mock.options.rpc = { create_savings_goal: () => created({ id: G1, version: 1 }) }
    mock.options.goalDetail = detail()
    await page.goto('/metas/nueva')
    await page.getByRole('button', { name: 'Crear meta' }).click()
    await expect(page.getByText('Escribe un nombre para la meta.')).toBeVisible()
    await page.getByLabel('Nombre').fill('Emergencias')
    await page.getByLabel('¿Cuánto quieres juntar?').fill('10000')
    await page.getByLabel('Fecha objetivo (opcional)').fill('2027-03-31')
    await page.getByLabel('Prioridad').selectOption('high')
    await page.getByRole('button', { name: 'Crear meta' }).click()
    await expect(page.getByText('Meta creada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'create_savings_goal')?.body).toMatchObject({
      p_household_id: IDS.household, p_owner_id: IDS.ownerA, p_kind: 'savings', p_name: 'Emergencias',
      p_target_amount: '10000.00', p_target_date: '2027-03-31', p_priority: 'high', p_payment_method: null, p_allows_financing: false,
    })
    await expect(page).toHaveURL(new RegExp(`/metas/${G1}$`))
  })

  test('alta: compra de las dos, con forma de pago', async ({ page, mock }) => {
    mock.options.rpc = { create_savings_goal: () => created({ id: G2, version: 1 }) }
    mock.options.goalDetail = laptop()
    await page.goto('/metas/nueva')
    await page.getByRole('radio', { name: 'Comprar algo' }).click()
    await page.getByLabel('¿De quién es?').selectOption('both')
    await expect(page.getByText('El dinero no cambia de dueña.', { exact: false })).toBeVisible()
    await page.getByLabel('Nombre').fill('Refrigerador')
    await page.getByLabel('Precio estimado').fill('15000')
    await page.getByLabel('¿Cómo piensas pagarla?').selectOption('msi')
    await page.getByText('Aceptaría financiarla').click()
    await page.getByRole('button', { name: 'Crear meta' }).click()
    await expect(page.getByText('Meta creada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'create_savings_goal')?.body).toMatchObject({
      p_owner_id: IDS.ownerC, p_kind: 'purchase', p_target_amount: '15000.00', p_payment_method: 'msi', p_allows_financing: true,
    })
  })

  test('lista e Inicio: avance, ritmo por quincena y aviso de las 24 horas', async ({ page, mock }) => {
    mock.options.goalsOverview = { as_of: '2026-12-14', goals: [goal(), laptop({ think_done: true, think_until: '2026-12-13T10:00:00Z' })] }
    await page.goto('/metas')
    const rows = page.getByTestId('meta')
    await expect(rows).toHaveCount(2)
    await expect(rows.first()).toContainText('$5,000.00')
    await expect(rows.first()).toContainText('de $10,000.00')
    await expect(rows.first()).toContainText('aparta $714.29 por quincena')
    await expect(rows.nth(1)).toContainText('Ya pasaron 24 horas')
    await page.goto('/')
    await expect(page.getByTestId('meta-inicio')).toContainText('Emergencias')
    await expect(page.getByTestId('meta-inicio')).toContainText('Faltan $5,000.00 · aparta $714.29 por quincena')
    await expect(page.getByTestId('aviso-24h')).toContainText('¿sigues queriendo comprar Laptop?')
  })

  test('detalle y apartar: solo tus cuentas de dinero; el ritmo es solo una guía (D50)', async ({ page, mock }) => {
    mock.options.goalDetail = detail()
    mock.options.rpc = { allocate_to_goal: () => created({ id: 'x', version: 1 }) }
    await page.goto(`/metas/${G1}`)
    await expect(page.getByTestId('ahorrado')).toHaveText('$5,000.00')
    await expect(page.getByTestId('ritmo')).toContainText('aparta $714.29 por quincena (7 quincenas)')
    await expect(page.getByText('no resta de tu disponible hasta que lo apartas', { exact: false })).toBeVisible()
    await expect(page.getByTestId('apartado-meta')).toContainText('Débito Ana')
    await page.getByRole('button', { name: 'Apartar para esta meta' }).click()
    await expect(page.getByLabel('¿En qué cuenta?').locator('option')).toHaveText(['Débito Ana', 'Efectivo Ana'])
    await expect(page.getByLabel('Importe')).toHaveValue('714.29')
    await page.getByRole('button', { name: 'Apartar', exact: true }).click()
    await expect(page.getByText('Dinero apartado para la meta')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'allocate_to_goal')?.body).toMatchObject({ p_goal_id: G1, p_account_id: IDS.da, p_amount: '714.29' })
  })

  test('D48: meta de las dos muestra cuánto lleva cada una y acepta cuentas comunes', async ({ page, mock }) => {
    mock.options.goalDetail = detail({
      is_shared: true, owner_id: IDS.ownerC, per_fortnight: null, target_date: null,
      by_owner: [{ owner_id: IDS.ownerA, amount: 1000 }, { owner_id: IDS.ownerB, amount: 1500 }, { owner_id: IDS.ownerC, amount: 500 }],
    })
    mock.options.rpc = { set_goal_account: () => created({ dedicated: true }) }
    await page.goto(`/metas/${G1}`)
    const people = page.getByTestId('por-persona')
    await expect(people).toContainText('Tú')
    await expect(people).toContainText('Beto')
    await expect(people).toContainText('Ahorro común')
    await page.getByRole('button', { name: 'Apartar para esta meta' }).click()
    await expect(page.getByLabel('¿En qué cuenta?').locator('option')).toHaveText(['Débito Ana', 'Efectivo Ana', 'Cuenta común'])
    await page.getByRole('button', { name: 'Cancelar' }).click()
    await page.getByRole('button', { name: 'Dedicar una cuenta de ahorro' }).click()
    await expect(page.getByLabel('Cuenta de ahorro').locator('option')).toHaveText(['Cuenta común'])
    await page.getByRole('button', { name: 'Dedicar', exact: true }).click()
    await expect(page.getByText('Cuenta dedicada a la meta')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'set_goal_account')?.body).toMatchObject({ p_goal_id: G1, p_account_id: IDS.cc, p_dedicated: true })
  })

  test('lo pienso 24 horas y después decido', async ({ page, mock }) => {
    let done = false
    mock.options.goalDetail = () => laptop(done ? { think_done: true, think_until: '2026-12-13T10:00:00Z', version: 2 } : {})
    mock.options.rpc = { set_goal_thinking: () => created({ id: G2, version: 2 }) }
    await page.goto(`/metas/${G2}`)
    await page.getByRole('button', { name: 'Lo pienso 24 horas' }).click()
    await expect(page.getByText('Te lo recordamos en 24 horas')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'set_goal_thinking')?.body).toMatchObject({ p_goal_id: G2, p_thinking: true })
    done = true
    await page.reload()
    await expect(page.getByTestId('decidir-24h')).toBeVisible()
    await page.getByRole('button', { name: 'Sí, sigo' }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'set_goal_thinking').length).toBe(2)
    expect(mock.calls.filter((c) => c.fn === 'set_goal_thinking')[1]?.body).toMatchObject({ p_thinking: false, p_expected_version: 2 })
  })

  test('ya lo compré: registra el gasto o enlaza uno capturado', async ({ page, mock }) => {
    mock.options.goalDetail = laptop()
    mock.options.transactions = [{
      id: TX, type: 'expense', operation_date: '2026-12-13', amount: 11800, account_id: IDS.da, to_account_id: null, category_id: IDS.catSalud,
      description: 'Laptop tienda', notes: null, status: 'posted', void_reason: null, voided_at: null, recorded_by: IDS.memberA,
      updated_by: IDS.memberA, recorded_at: '2026-12-13T10:00:00Z', updated_at: '2026-12-13T10:00:00Z', version: 1,
      installment_plan_id: null, replaces_transaction_id: null,
    }]
    mock.options.rpc = { purchase_savings_goal: () => created({ id: G2, version: 2, transaction_id: 'nuevo', released: 1 }) }
    await page.goto(`/metas/${G2}`)
    await page.getByRole('button', { name: 'Ya lo compré' }).click()
    await expect(page.getByLabel('¿Con qué pagaste?').locator('option')).toHaveText(['Débito Ana', 'Efectivo Ana', 'Cuenta común', 'Tarjeta Ana'])
    await page.getByLabel('¿Con qué pagaste?').selectOption(IDS.ta)
    await page.getByLabel('Importe').fill('11500')
    await page.getByRole('button', { name: 'Guardar' }).click()
    await expect(page.getByText('¡Comprada! Lo apartado se liberó')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'purchase_savings_goal')?.body).toMatchObject({
      p_goal_id: G2, p_transaction_id: null, p_amount: '11500.00', p_account_id: IDS.ta, p_operation_date: '2026-12-14', p_description: 'Laptop',
    })
    await page.getByRole('button', { name: 'Ya lo compré' }).click()
    await page.getByRole('radio', { name: 'Ya lo capturé' }).click()
    await page.getByLabel('¿Cuál gasto?').selectOption(TX)
    await page.getByRole('button', { name: 'Guardar' }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'purchase_savings_goal').length).toBe(2)
    expect(mock.calls.filter((c) => c.fn === 'purchase_savings_goal')[1]?.body).toMatchObject({ p_transaction_id: TX, p_amount: null })
  })

  test('descartar: liberar lo apartado es una decisión explícita', async ({ page, mock }) => {
    mock.options.goalDetail = detail()
    mock.options.rpc = { set_savings_goal_status: () => created({ id: G1, version: 2, released: 1 }) }
    await page.goto(`/metas/${G1}`)
    await page.getByRole('button', { name: 'Descartar' }).click()
    await expect(page.getByText('Liberar lo apartado ($5,000.00)')).toBeVisible()
    await page.getByRole('button', { name: 'Sí, descartar' }).click()
    await expect(page.getByText('Meta descartada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'set_savings_goal_status')?.body).toMatchObject({ p_status: 'discarded', p_release: true })
  })

  test('la otra persona solo la ve', async ({ page, mock }) => {
    mock.options.goalDetail = detail({ can_manage: false, owner_id: IDS.ownerB,
      allocations: [{ id: AL1, account_id: IDS.db, amount: 2000, version: 1, released_at: null, created_at: '2026-12-10T10:00:00Z', can_manage: false }] })
    await page.goto(`/metas/${G1}`)
    await expect(page.getByText('Solo Beto maneja esta meta. Tú la ves.')).toBeVisible()
    await expect(page.getByRole('button', { name: 'Apartar para esta meta' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Liberar' })).toHaveCount(0)
  })

  test('en la cuenta: el apartado de una meta enlaza a ella y no se edita ahí', async ({ page, mock }) => {
    mock.options.goalsOverview = { as_of: '2026-12-14', goals: [goal()] }
    mock.options.allocations = [{ id: AL1, account_id: IDS.da, title: 'Emergencias', purpose: 'savings_goal', amount: 2000,
      counts_as_available: false, released_at: null, version: 1, savings_goal_id: G1 }]
    await page.goto(`/cuentas/${IDS.da}`)
    await expect(page.getByRole('link', { name: 'Para la meta Emergencias' })).toBeVisible()
    await expect(page.getByRole('button', { name: 'Editar', exact: true })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Liberar' })).toHaveCount(1)
  })
})
