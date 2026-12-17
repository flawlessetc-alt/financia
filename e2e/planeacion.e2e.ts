import { availabilityMe, expect, IDS, test } from './mock'

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/

const created = (result: unknown) => ({ json: { status: 'created', result } })
const dbError = (code: string) => ({ status: 400, json: { code: 'P0001', message: code, details: '', hint: null } })

test.describe('Inicio: disponible (F.1)', () => {
  test('muestra lo que puedes usar hasta tu próximo ingreso, con su desglose', async ({ page, mock }) => {
    await page.goto('/')
    await expect(page.getByText('Puedes usar hasta el mar, 15 de dic de 2026')).toBeVisible()
    await expect(page.getByText('$8,800.00').first()).toBeVisible()

    // La app pide el cálculo a la base para la persona actual.
    const call = mock.calls.find((c) => c.fn === 'availability')
    expect(call?.body).toMatchObject({ p_household_id: IDS.household, p_view: 'member', p_owner_id: IDS.ownerA })

    await expect(page.getByText('Incluye $600.00 de pagos vencidos sin confirmar.')).toBeVisible()
    await expect(page.getByText(/Hay 1 pago sin importe definido/)).toBeVisible()
    await expect(page.getByText(/Próximo ingreso/)).toBeVisible()
    await expect(page.getByText('+$10,000.00')).toBeVisible()

    await page.getByRole('button', { name: 'Ver cómo se calcula' }).click()
    await expect(page.getByText('Tienes en efectivo y débito')).toBeVisible()
    await expect(page.getByText('$12,900.00')).toBeVisible()
    await expect(page.getByText('− $2,000.00')).toBeVisible()
    await expect(page.getByText('− $2,100.00')).toBeVisible()

    // Lo que te deben se muestra aparte (D23-1).
    await expect(page.getByText('Te deben', { exact: true })).toBeVisible()
    await expect(page.getByText('$7,000.00')).toBeVisible()
  })

  test('la vista "Juntos" pide el cálculo conjunto hasta fin de mes (D4b)', async ({ page, mock }) => {
    await page.goto('/')
    await page.getByRole('radio', { name: 'Juntos' }).click()
    await expect(page.getByText('Pueden usar hasta fin de mes')).toBeVisible()
    await expect(page.getByText('$30,000.00').first()).toBeVisible()
    const call = mock.calls.filter((c) => c.fn === 'availability').at(-1)
    expect(call?.body).toMatchObject({ p_view: 'joint', p_owner_id: null })
  })

  test('sin ingreso registrado avisa que calcula hasta fin de quincena', async ({ page, mock }) => {
    mock.options.availability = () => ({ ...availabilityMe, horizon_reason: 'no_income', next_income: null })
    await page.goto('/')
    await expect(page.getByText(/No tienes un ingreso registrado; calculamos hasta el fin de la quincena/)).toBeVisible()
    await expect(page.getByRole('link', { name: 'Registrar mi ingreso' })).toHaveAttribute('href', '/planeacion/nuevo?tipo=income')
  })

  test('la navegación lleva a Planeación', async ({ page }) => {
    await page.goto('/')
    await page.getByRole('link', { name: 'Planeación', exact: true }).filter({ visible: true }).first().click()
    await expect(page).toHaveURL(/\/planeacion$/)
    await expect(page.getByRole('heading', { name: 'Planeación', level: 1 })).toBeVisible()
  })
})

test.describe('Planeación', () => {
  test('agrupa por quincena y separa los vencidos', async ({ page }) => {
    await page.goto('/planeacion')
    await expect(page.getByRole('heading', { name: /Vencidos sin confirmar/ })).toBeVisible()
    await expect(page.getByRole('heading', { name: '1 al 15 de diciembre' })).toBeVisible()
    await expect(page.getByRole('heading', { name: '16 al 31 de diciembre' })).toBeVisible()
    await expect(page.getByTestId(`fecha-${IDS.itemInternet}-2026-12-10`)).toContainText('vencido')
  })

  test('confirmar un pago crea el movimiento con los datos de la fecha', async ({ page, mock }) => {
    mock.options.rpc = {
      confirm_occurrence: () => created({ transaction_id: 'tx-1', transaction_version: 1, occurrence_id: 'o-1', occurrence_version: 1, status: 'confirmed', pending_amount: 0 }),
    }
    await page.goto('/planeacion')
    const row = page.getByTestId(`fecha-${IDS.itemInternet}-2026-12-10`)
    await row.getByRole('button', { name: 'Ya lo pagué' }).click()
    await expect(row.getByLabel('Importe real')).toHaveValue('600')
    await row.getByRole('button', { name: 'Registrar' }).click()
    await expect(page.getByText('Registrado', { exact: true })).toBeVisible()

    const call = mock.calls.find((c) => c.fn === 'confirm_occurrence')
    expect(call?.body).toMatchObject({
      p_item_id: IDS.itemInternet,
      p_due_date: '2026-12-10',
      p_expected_version: 0,
      p_amount: '600.00',
      p_account_id: IDS.da,
      p_category_id: IDS.catInternet,
      p_to_account_id: null,
      p_complete: false,
    })
    expect(String(call?.body.p_request_id)).toMatch(UUID)
  })

  test('si la otra persona cambió la fecha, avisa del conflicto', async ({ page, mock }) => {
    mock.options.rpc = { confirm_occurrence: () => dbError('conflict') }
    await page.goto('/planeacion')
    const row = page.getByTestId(`fecha-${IDS.itemInternet}-2026-12-10`)
    await row.getByRole('button', { name: 'Ya lo pagué' }).click()
    await row.getByRole('button', { name: 'Registrar' }).click()
    await expect(row.getByText('La otra persona acaba de cambiar esta fecha. Revisa la lista actualizada.')).toBeVisible()
  })

  test('un importe "Por definir" se puede fijar solo para esa fecha (D23)', async ({ page, mock }) => {
    mock.options.rpc = { update_occurrence: () => created({ occurrence_id: 'o-2', occurrence_version: 1, status: 'pending', pending_amount: 450 }) }
    await page.goto('/planeacion')
    const row = page.getByTestId(`fecha-${IDS.itemLuz}-2026-12-22`)
    await expect(row).toContainText('Por definir')
    await row.getByRole('button', { name: 'Poner importe' }).click()
    await row.getByLabel(/Importe para el/).fill('450')
    await row.getByRole('button', { name: 'Guardar' }).click()
    const call = mock.calls.find((c) => c.fn === 'update_occurrence')
    expect(call?.body).toMatchObject({ p_item_id: IDS.itemLuz, p_due_date: '2026-12-22', p_action: 'set_amount', p_amount: '450.00', p_expected_version: 0 })
  })

  test('saltar una fecha', async ({ page, mock }) => {
    mock.options.rpc = { update_occurrence: () => created({ occurrence_id: 'o-3', occurrence_version: 1, status: 'skipped', pending_amount: 0 }) }
    await page.goto('/planeacion')
    await page.getByTestId(`fecha-${IDS.itemInternet}-2026-12-10`).getByRole('button', { name: 'Saltar esta vez' }).click()
    await expect(page.getByText('Saltado', { exact: true })).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'update_occurrence')?.body).toMatchObject({ p_action: 'skip', p_expected_version: 0 })
  })

  test('lo de la otra persona se ve pero no se confirma (D27)', async ({ page }) => {
    await page.goto('/planeacion')
    const row = page.getByTestId(`fecha-${IDS.itemTandaB}-2026-12-20`)
    await expect(row).toContainText('Tanda de Beto')
    await expect(row.getByRole('button')).toHaveCount(0)

    await page.goto(`/planeacion/${IDS.itemTandaB}`)
    await expect(page.getByText('Solo Beto puede cambiar o confirmar este programado.')).toBeVisible()
    await expect(page.getByRole('button', { name: 'Editar' })).toHaveCount(0)
  })
})

test.describe('Nuevo programado', () => {
  test('crea un ingreso quincenal con el importe normalizado', async ({ page, mock }) => {
    mock.options.rpc = { create_scheduled_item: () => created({ id: 'nuevo', version: 1 }) }
    await page.goto('/planeacion/nuevo?tipo=income')
    await expect(page.getByRole('radio', { name: 'Ingreso' })).toHaveAttribute('aria-checked', 'true')
    await page.getByLabel('Nombre').fill('Sueldo')
    await page.getByLabel('Importe', { exact: true }).fill('10,000')
    await page.getByLabel('¿Se repite?').selectOption('semimonthly')
    await page.getByLabel('Primera fecha').fill('2026-12-15')
    await page.getByLabel('Categoría').selectOption({ label: 'Sueldo' })
    await page.getByRole('button', { name: 'Guardar', exact: true }).click()
    await expect(page).toHaveURL(/\/planeacion$/)

    const call = mock.calls.find((c) => c.fn === 'create_scheduled_item')
    expect(call?.body).toMatchObject({
      p_household_id: IDS.household,
      p_purpose: 'income',
      p_owner_id: IDS.ownerA,
      p_title: 'Sueldo',
      p_expected_amount: '10000.00',
      p_recurrence: 'semimonthly',
      p_starts_on: '2026-12-15',
      p_category_id: IDS.catSueldo,
      p_to_account_id: null,
      p_ends_on: null,
    })
  })

  test('"Por definir" envía el importe vacío (D23)', async ({ page, mock }) => {
    mock.options.rpc = { create_scheduled_item: () => created({ id: 'nuevo', version: 1 }) }
    await page.goto('/planeacion/nuevo?tipo=expense')
    await page.getByLabel('Nombre').fill('Luz')
    await page.getByLabel(/Por definir/).check()
    await page.getByLabel('Categoría').selectOption({ label: 'Teléfono e internet' })
    await page.getByRole('button', { name: 'Guardar', exact: true }).click()
    await expect(page).toHaveURL(/\/planeacion$/)
    expect(mock.calls.find((c) => c.fn === 'create_scheduled_item')?.body).toMatchObject({ p_purpose: 'expense', p_expected_amount: null, p_amount_is_estimate: false })
  })

  test('valida antes de enviar', async ({ page, mock }) => {
    await page.goto('/planeacion/nuevo')
    await page.getByRole('button', { name: 'Guardar', exact: true }).click()
    await expect(page.getByText('Escribe un nombre.')).toBeVisible()
    await expect(page.getByText(/Escribe una cantidad mayor a cero/)).toBeVisible()
    await expect(page.getByText('Elige una categoría.')).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'create_scheduled_item')).toBe(false)
  })
})

test.describe('Apartados (D7)', () => {
  test('muestra lo apartado y lo libre, y explica si no alcanza', async ({ page, mock }) => {
    mock.options.allocations = [
      { id: IDS.allocation, account_id: IDS.da, title: 'Emergencias', purpose: 'emergency', amount: 2000, counts_as_available: false, released_at: null, version: 1 },
    ]
    mock.options.allocationTotals = [{ account_id: IDS.da, balance: 10400, allocated: 2000, free: 8400, exceeds_balance: false }]
    mock.options.rpc = { create_allocation: () => dbError('allocation_exceeds_balance') }

    await page.goto(`/cuentas/${IDS.da}`)
    await expect(page.getByRole('heading', { name: 'Apartados' })).toBeVisible()
    await expect(page.getByText('Emergencias').first()).toBeVisible()
    await expect(page.getByText('$8,400.00')).toBeVisible()

    await page.getByRole('button', { name: 'Apartar dinero' }).click()
    await page.getByLabel('¿Para qué es?').fill('Viaje')
    await page.getByLabel('Importe').fill('9000')
    await page.getByRole('button', { name: 'Apartar', exact: true }).click()
    await expect(page.getByText('No alcanza: lo apartado en esta cuenta no puede pasar su saldo.')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'create_allocation')?.body).toMatchObject({
      p_account_id: IDS.da, p_title: 'Viaje', p_amount: '9000.00', p_purpose: 'emergency', p_counts_as_available: false,
    })
  })
})
