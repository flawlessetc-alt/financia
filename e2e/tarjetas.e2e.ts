import { availabilityMe, cardCommitments, expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const dbError = (code: string) => ({ status: 400, json: { code: 'P0001', message: code, details: '', hint: null } })

test.describe('Tarjetas: alta (G.1)', () => {
  test('crear una tarjeta con su saldo desglosado y un MSI vigente', async ({ page, mock }) => {
    mock.options.rpc = { create_credit_card: () => created({ account_id: IDS.ta, opening_transaction_id: 'tx-1' }) }
    await page.goto('/cuentas/nueva')
    await page.getByLabel('Tipo de cuenta').selectOption('credit_card')
    await expect(page.getByRole('heading', { name: 'Nueva tarjeta de crédito' })).toBeVisible()

    await page.getByLabel('Nombre').fill('Tarjeta Ana')
    await page.getByLabel('Día de corte').selectOption('5')
    await page.getByLabel('Días después del corte').fill('20')
    await page.getByLabel('Límite de crédito (opcional)').fill('30,000')
    await page.getByLabel('Lo que falta pagar de tu último estado de cuenta').fill('5000')
    await page.getByLabel('Compras desde el último corte (sin MSI)').fill('1800.5')
    await page.getByRole('button', { name: 'Agregar MSI vigente' }).click()
    await page.getByLabel('MSI 1: descripción').fill('Refrigerador')
    await page.getByLabel('Mensualidad', { exact: true }).fill('500')
    await page.getByLabel('Mensualidades que faltan').fill('4')
    await page.getByRole('button', { name: 'Crear tarjeta' }).click()

    await expect(page).toHaveURL(new RegExp(`/cuentas/${IDS.ta}$`))
    const call = mock.calls.find((c) => c.fn === 'create_credit_card')
    // Los importes viajan como texto normalizado: el navegador no hace cuentas.
    expect(call?.body).toMatchObject({
      p_household_id: IDS.household,
      p_owner_id: IDS.ownerA,
      p_name: 'Tarjeta Ana',
      p_cutoff_day: 5,
      p_due_rule: 'days_after_cutoff',
      p_due_value: 20,
      p_credit_limit: '30000.00',
      p_statement_amount: '5000.00',
      p_current_purchases: '1800.50',
      p_existing_plans: [{ description: 'Refrigerador', installment_amount: '500.00', remaining_installments: '4' }],
    })
  })

  test('sin día de corte no se envía', async ({ page, mock }) => {
    await page.goto('/cuentas/nueva')
    await page.getByLabel('Tipo de cuenta').selectOption('credit_card')
    await page.getByLabel('Nombre').fill('Otra')
    await page.getByRole('button', { name: 'Crear tarjeta' }).click()
    await expect(page.getByText('Elige el día de corte.')).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'create_credit_card')).toBe(false)
  })
})

test.describe('Tarjetas: detalle (G.2)', () => {
  test('muestra deuda, crédito sin usar, cortes y MSI', async ({ page, mock }) => {
    await page.goto(`/cuentas/${IDS.ta}`)
    await expect(page.getByText('Debes en total')).toBeVisible()
    await expect(page.getByText('$9,800.00').last()).toBeVisible()
    await expect(page.getByText('$20,200.00')).toBeVisible()
    await expect(page.getByText('No cuenta como disponible')).toBeVisible()
    await expect(page.getByText(/Corte el día 5 · pago 20 días después del corte/)).toBeVisible()

    // Aviso después del corte para capturar el estado de cuenta.
    await expect(page.getByText(/Ya pasó el corte del/)).toBeVisible()
    const dec = page.getByTestId('corte-2026-12-05')
    await expect(dec.getByText('Cerrado: falta el estado de cuenta')).toBeVisible()
    await expect(dec.getByText('~$5,000.00')).toBeVisible()
    await expect(page.getByTestId('corte-2027-01-05').getByText('Incluye $1,000.00 de mensualidades MSI')).toBeVisible()

    const plan = page.getByTestId(`msi-${IDS.planTv}`)
    await expect(plan.getByText('Televisión')).toBeVisible()
    await expect(plan.getByText(/0 de 6 · \$1,000.00 al mes/)).toBeVisible()

    await expect(page.getByRole('link', { name: 'Pagar tarjeta' })).toHaveAttribute('href', `/registrar?tipo=transfer&hacia=${IDS.ta}`)
    expect(mock.calls.find((c) => c.fn === 'card_overview')?.body).toMatchObject({ p_account_id: IDS.ta })
  })

  test('capturar el estado de cuenta con intereses', async ({ page, mock }) => {
    mock.options.rpc = { register_card_statement: () => created({ statement_id: IDS.statementDec, version: 1 }) }
    await page.goto(`/cuentas/${IDS.ta}`)
    await page.getByTestId('corte-2026-12-05').getByRole('button', { name: 'Capturar estado de cuenta' }).click()
    await expect(page.getByLabel('Fecha de corte')).toHaveValue('2026-12-05')
    await expect(page.getByLabel('Fecha límite de pago')).toHaveValue('2026-12-25')
    await page.getByLabel('Pago para no generar intereses').fill('5150')
    await page.getByLabel('Intereses y comisiones (opcional)').fill('150')
    await page.getByRole('button', { name: 'Guardar' }).click()
    await expect(page.getByText('Estado de cuenta guardado')).toBeVisible()

    expect(mock.calls.find((c) => c.fn === 'register_card_statement')?.body).toMatchObject({
      p_account_id: IDS.ta,
      p_cutoff_date: '2026-12-05',
      p_expected_version: 0,
      p_no_interest_payment: '5150.00',
      p_due_date: '2026-12-25',
      p_minimum_payment: null,
      p_interest_amount: '150.00',
    })
  })

  test('una fecha que no es de corte muestra el aviso de la base', async ({ page, mock }) => {
    mock.options.rpc = { register_card_statement: () => dbError('card_cutoff_mismatch') }
    await page.goto(`/cuentas/${IDS.ta}`)
    await page.getByTestId('corte-2026-12-05').getByRole('button', { name: 'Capturar estado de cuenta' }).click()
    await page.getByLabel('Pago para no generar intereses').fill('5000')
    await page.getByRole('button', { name: 'Guardar' }).click()
    await expect(page.getByText(/no corresponde a ningún corte de la tarjeta/)).toBeVisible()
  })

  test('agregar un MSI que ya existía', async ({ page, mock }) => {
    mock.options.rpc = { add_existing_installment_plan: () => created({ installment_plan_id: 'p-2', transaction_id: 't-2' }) }
    await page.goto(`/cuentas/${IDS.ta}`)
    await page.getByRole('button', { name: 'Agregar uno que ya tenías' }).click()
    await page.getByLabel('Descripción').fill('Celular')
    await page.getByLabel('Mensualidad', { exact: true }).fill('750')
    await page.getByLabel('Mensualidades que faltan').fill('3')
    await page.getByRole('button', { name: 'Agregar', exact: true }).click()
    await expect(page.getByText('MSI agregado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'add_existing_installment_plan')?.body).toMatchObject({
      p_account_id: IDS.ta, p_description: 'Celular', p_installment_amount: '750.00', p_remaining_installments: 3,
    })
  })
})

test.describe('Tarjetas: compras a meses (D6)', () => {
  test('un gasto con tarjeta puede ser a meses sin intereses', async ({ page, mock }) => {
    mock.options.rpc = {
      record_installment_purchase: () => created({ id: IDS.txTv, type: 'expense', version: 1, installment_plan_id: IDS.planTv }),
    }
    await page.goto('/registrar')
    await page.getByLabel('Importe').fill('6000')
    await page.getByLabel('Categoría').selectOption({ label: 'Salud' })
    // Con débito no aparece la opción.
    await page.getByLabel('¿Con qué pagaste?').selectOption({ label: 'Débito Ana · Tú' })
    await expect(page.getByText('A meses sin intereses')).toHaveCount(0)
    await page.getByLabel('¿Con qué pagaste?').selectOption({ label: 'Tarjeta Ana · Tú' })
    await page.getByText('A meses sin intereses').click()
    await page.getByLabel('¿A cuántos meses?').selectOption('6')
    await page.getByRole('button', { name: 'Guardar' }).click()
    await expect(page.getByText('Guardado a 6 meses sin intereses')).toBeVisible()

    expect(mock.calls.find((c) => c.fn === 'record_installment_purchase')?.body).toMatchObject({
      p_household_id: IDS.household, p_amount: '6000.00', p_account_id: IDS.ta, p_category_id: IDS.catSalud, p_months: 6,
    })
    expect(mock.calls.some((c) => c.fn === 'record_transaction')).toBe(false)
  })

  test('"Pagar tarjeta" abre la transferencia con la tarjeta como destino', async ({ page }) => {
    await page.goto(`/registrar?tipo=transfer&hacia=${IDS.ta}`)
    await expect(page.getByLabel('Hacia')).toHaveValue(IDS.ta)
    await expect(page.getByLabel('Desde')).toHaveValue(IDS.da)
  })
})

test.describe('Tarjetas en Inicio y Planeación', () => {
  test('Inicio avisa del corte y el pago de tarjeta lleva a la tarjeta', async ({ page, mock }) => {
    mock.options.cardCommitments = cardCommitments
    mock.options.availability = () => ({
      ...availabilityMe,
      card_committed: 5000,
      unused_credit: 20200,
      items: [
        ...availabilityMe.items,
        { item_id: IDS.ta, due_date: '2026-12-25', direction: 'outflow', purpose: 'card_payment', title: 'Tarjeta Ana',
          owner_id: IDS.ownerA, expected_amount: 5000, confirmed_amount: 0, pending_amount: 5000, status: 'closed',
          amount_is_estimate: true, is_overdue: false, cutoff_date: '2026-12-05' },
      ],
    })
    await page.goto('/')
    await expect(page.getByText(/La tarjeta Tarjeta Ana cortó el/)).toBeVisible()
    await expect(page.getByRole('link', { name: 'Captura su estado de cuenta' })).toHaveAttribute('href', `/cuentas/${IDS.ta}`)
    const payment = page.getByRole('link', { name: /Tarjeta Ana.*pago de tarjeta/ })
    await expect(payment).toHaveAttribute('href', `/cuentas/${IDS.ta}`)
    await expect(payment.getByText('~$5,000.00')).toBeVisible()
    await expect(page.getByText('Crédito sin usar (no cuenta)')).toBeVisible()
  })

  test('Planeación muestra el pago de tarjeta en su quincena', async ({ page, mock }) => {
    mock.options.cardCommitments = cardCommitments
    await page.goto('/planeacion')
    const section = page.locator('section').filter({ has: page.getByRole('heading', { name: '16 al 31 de diciembre' }) })
    const row = section.getByRole('link', { name: /Pago de tarjeta · Tarjeta Ana/ })
    await expect(row).toHaveAttribute('href', `/cuentas/${IDS.ta}`)
    await expect(row.getByText('~$5,000.00')).toBeVisible()
  })
})
