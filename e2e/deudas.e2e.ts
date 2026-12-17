import { debtPa, debtsOverview, expect, IDS, plannedOccurrences, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const dbError = (code: string, details = '') => ({ status: 400, json: { code: 'P0001', message: code, details, hint: null } })
const GROUP = '00000000-0000-4000-8000-0000000000c7'
const CAP_TX = '00000000-0000-4000-8000-0000000000c8'

test.describe('Deudas: lista y detalle (3A)', () => {
  test('la lista muestra cuánto deben, el estado y las tarjetas', async ({ page, mock }) => {
    mock.options.withLoan = true
    mock.options.debtsOverview = debtsOverview
    await page.goto('/deudas')
    await expect(page.getByRole('heading', { name: 'Deudas', level: 1 })).toBeVisible()
    await expect(page.getByTestId('total-deudas')).toHaveText('$59,800.00')
    const row = page.getByTestId(`deuda-${IDS.pa}`)
    await expect(row).toContainText('Préstamo auto')
    await expect(row).toContainText('Banco Uno')
    await expect(row).toContainText('Con pagos vencidos')
    await expect(row).toContainText('$50,000.00')
    await expect(page.getByRole('link', { name: /Tarjeta Ana/ })).toHaveAttribute('href', `/cuentas/${IDS.ta}`)
  })

  test('Deudas está en la navegación', async ({ page }) => {
    await page.goto('/')
    await page.getByRole('link', { name: 'Deudas', exact: true }).filter({ visible: true }).first().click()
    await expect(page.getByRole('heading', { name: 'Deudas', level: 1 })).toBeVisible()
  })

  test('registrar un pago con capital e intereses (D35)', async ({ page, mock }) => {
    mock.options.withLoan = true
    mock.options.debtsOverview = debtsOverview
    mock.options.rpc = { pay_debt: () => created({ payment_group: GROUP, capital_transaction_id: CAP_TX, status: 'confirmed' }) }
    await page.goto(`/deudas/${IDS.pa}`)
    await expect(page.getByTestId('debe')).toHaveText('$50,000.00')
    await expect(page.getByText('Hay un pago vencido por $3,000.00.')).toBeVisible()
    await expect(page.getByText('24 % anual')).toBeVisible()

    await page.getByRole('button', { name: 'Registrar pago' }).click()
    const form = page.getByRole('form', { name: 'Registrar pago' })
    await expect(form.getByLabel('Total pagado')).toHaveValue('3000')
    await expect(form.getByLabel('De eso, intereses y comisiones')).toHaveValue('1000')
    await expect(form.getByText('Sugerido con la tasa: $1,000.00')).toBeVisible()
    await form.getByLabel('De eso, intereses y comisiones').fill('950.50')
    await form.getByRole('button', { name: 'Guardar pago' }).click()
    await expect(page.getByText('Pago registrado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'pay_debt')?.body).toMatchObject({
      p_debt_id: IDS.debtPa, p_account_id: IDS.da, p_total: '3000.00', p_interest: '950.50', p_operation_date: '2026-12-14',
      p_due_date: '2026-12-10', p_occurrence_version: 0, p_complete: false,
    })
  })

  test('los intereses no pueden pasar del total', async ({ page, mock }) => {
    mock.options.withLoan = true
    mock.options.debtsOverview = debtsOverview
    mock.options.rpc = { pay_debt: () => dbError('invalid_input', 'interest') }
    await page.goto(`/deudas/${IDS.pa}`)
    await page.getByRole('button', { name: 'Registrar pago' }).click()
    const form = page.getByRole('form', { name: 'Registrar pago' })
    await form.getByLabel('Total pagado').fill('500')
    await form.getByRole('button', { name: 'Guardar pago' }).click()
    await expect(form.getByText('Los intereses no pueden ser más que el total.')).toBeVisible()
  })

  test('un pago sin fecha del calendario no confirma ninguna', async ({ page, mock }) => {
    mock.options.withLoan = true
    mock.options.debtsOverview = debtsOverview
    mock.options.rpc = { pay_debt: () => created({ payment_group: GROUP, capital_transaction_id: CAP_TX, status: null }) }
    await page.goto(`/deudas/${IDS.pa}`)
    await page.getByRole('button', { name: 'Registrar pago' }).click()
    const form = page.getByRole('form', { name: 'Registrar pago' })
    await form.getByLabel(/Es el pago del/).uncheck()
    await form.getByLabel('Total pagado').fill('500')
    await form.getByLabel('De eso, intereses y comisiones').fill('')
    await form.getByRole('button', { name: 'Guardar pago' }).click()
    await expect(page.getByText('Pago registrado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'pay_debt')?.body).toMatchObject({
      p_total: '500.00', p_interest: '0.00', p_due_date: null, p_occurrence_version: null,
    })
  })

  test('anular un pago completo', async ({ page, mock }) => {
    mock.options.withLoan = true
    mock.options.debtsOverview = { ...debtsOverview, debts: [{ ...debtPa, owed: 48000, capital_paid: 2000, interest_paid: 1000, payments_count: 1 }] }
    mock.options.debtPayments = [{
      payment_group: GROUP, operation_date: '2026-12-10', total: 3000, capital: 2000, interest: 1000, account_id: IDS.da,
      status: 'posted', recorded_by: IDS.memberA, recorded_at: '2026-12-10T18:00:00Z', capital_transaction_id: CAP_TX,
      interest_transaction_id: null, due_date: '2026-12-10',
    }]
    mock.options.rpc = { void_debt_payment: () => created({ payment_group: GROUP, voided: 2 }) }
    await page.goto(`/deudas/${IDS.pa}`)
    const list = page.getByTestId('pagos-deuda')
    await expect(list).toContainText('Capital $2,000.00 · intereses $1,000.00')
    await expect(list).toContainText('$3,000.00')
    await list.getByRole('button', { name: 'Anular pago' }).click()
    await expect(list.getByText(/Esa fecha vuelve a quedar pendiente/)).toBeVisible()
    await list.getByRole('button', { name: 'Sí, anular' }).click()
    await expect(page.getByText('Pago anulado: la deuda vuelve a como estaba')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'void_debt_payment')?.body).toMatchObject({ p_payment_group: GROUP })
  })
})

test.describe('Deudas: alta (3A)', () => {
  test('agregar un préstamo con calendario de pagos', async ({ page, mock }) => {
    mock.options.rpc = { create_debt: () => created({ debt_id: IDS.debtPa, account_id: IDS.pa, version: 1 }) }
    await page.goto('/deudas/nueva')
    await page.getByLabel('Nombre').fill('Préstamo auto')
    await page.getByLabel('Banco o financiera (opcional)').fill('Banco Uno')
    await page.getByLabel('¿Cuánto debes hoy?').fill('50,000')
    await page.getByLabel('Importe original').fill('60000')
    await page.getByLabel('Tasa de interés anual (%)').fill('24,5')
    await page.getByLabel('Tiene pagos con fecha').check()
    await page.getByLabel('Pago de cada vez (opcional)').fill('3000')
    await page.getByLabel('Fecha del siguiente pago').fill('2027-01-10')
    await page.getByLabel('Cuenta con la que pagas (opcional)').selectOption({ label: 'Débito Ana' })
    await page.getByRole('button', { name: 'Agregar deuda' }).click()
    await expect(page).toHaveURL(new RegExp(`/deudas/${IDS.pa}$`))
    expect(mock.calls.find((c) => c.fn === 'create_debt')?.body).toMatchObject({
      p_household_id: IDS.household, p_owner_id: IDS.ownerA, p_kind: 'loan', p_name: 'Préstamo auto', p_owed: '50000.00',
      p_creditor: 'Banco Uno', p_original_amount: '60000.00', p_annual_rate: '24.5', p_payment_amount: '3000.00',
      p_recurrence: 'monthly', p_first_payment_on: '2027-01-10', p_payment_account_id: IDS.da,
    })
  })

  test('una deuda con una persona pide a quién se le debe', async ({ page, mock }) => {
    await page.goto('/deudas/nueva')
    await page.getByRole('radio', { name: 'Persona o negocio' }).click()
    await page.getByLabel('Nombre').fill('Préstamo del tío')
    await page.getByLabel('¿Cuánto debes hoy?').fill('5000')
    await page.getByRole('button', { name: 'Agregar deuda' }).click()
    await expect(page.getByText('¿A quién le debes?', { exact: true }).last()).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'create_debt')).toBe(false)
  })
})

test.describe('Deudas en Planeación y movimientos (3A)', () => {
  test('el pago de una deuda en Planeación lleva a registrarlo en la deuda', async ({ page, mock }) => {
    mock.options.withLoan = true
    mock.options.debtsOverview = debtsOverview
    const debtOccurrence = {
      ...plannedOccurrences[0]!, item_id: IDS.itemPa, due_date: '2026-12-10', title: 'Pago de Préstamo auto', purpose: 'debt_payment',
      direction: 'outflow', to_account_id: IDS.pa, category_id: null, expected_amount: 3000, pending_amount: 3000, is_overdue: true,
    }
    mock.options.rpc = { planned_occurrences: () => ({ json: [debtOccurrence, ...plannedOccurrences.slice(1)] }) }
    await page.goto('/planeacion')
    const row = page.getByTestId(`fecha-${IDS.itemPa}-2026-12-10`)
    await expect(row).toContainText('pago de deuda')
    await row.getByRole('button', { name: 'Registrar pago' }).click()
    await expect(page).toHaveURL(new RegExp(`/deudas/${IDS.pa}\\?pagar=2026-12-10$`))
    await expect(page.getByRole('form', { name: 'Registrar pago' })).toBeVisible()
  })

  test('un movimiento de un pago de deuda enlaza a la deuda', async ({ page, mock }) => {
    mock.options.withLoan = true
    mock.options.debtsOverview = debtsOverview
    mock.options.transactions = [{
      id: CAP_TX, type: 'loan_payment', operation_date: '2026-12-10', amount: 2000, account_id: IDS.da, to_account_id: IDS.pa,
      category_id: null, description: 'Pago de Préstamo auto', notes: null, status: 'posted', void_reason: null, voided_at: null,
      recorded_by: IDS.memberA, updated_by: IDS.memberA, recorded_at: '2026-12-10T18:00:00Z', updated_at: '2026-12-10T18:00:00Z',
      version: 1, installment_plan_id: null, replaces_transaction_id: null, debt_id: IDS.debtPa, debt_payment_group: GROUP,
    }]
    mock.options.transactionEntries = [
      { id: 'e1', transaction_id: CAP_TX, account_id: IDS.da, category_id: null, owner_id: IDS.ownerA, amount: -2000 },
      { id: 'e2', transaction_id: CAP_TX, account_id: IDS.pa, category_id: null, owner_id: IDS.ownerA, amount: 2000 },
    ]
    await page.goto(`/movimientos/${CAP_TX}`)
    await expect(page.getByText('Capital de un pago de deuda (Préstamo auto).')).toBeVisible()
    await expect(page.getByRole('link', { name: 'Ver la deuda' })).toHaveAttribute('href', `/deudas/${IDS.pa}`)
  })
})
