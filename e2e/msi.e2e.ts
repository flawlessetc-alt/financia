import { cardOverview, expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const dbError = (code: string) => ({ status: 400, json: { code: 'P0001', message: code, details: '', hint: null } })
const NEW_PLAN = '00000000-0000-4000-8000-0000000000b9'
const REFUND_TX = '00000000-0000-4000-8000-0000000000b8'
const AG = '00000000-0000-4000-8000-0000000000c1'

const tvPurchase = (extra: Record<string, unknown> = {}) => ({
  id: IDS.txTv, type: 'expense', operation_date: '2026-12-08', amount: 6000, account_id: IDS.ta, to_account_id: null,
  category_id: IDS.catSalud, description: 'Televisión', notes: null, status: 'posted', void_reason: null, voided_at: null,
  recorded_by: IDS.memberA, updated_by: IDS.memberA, recorded_at: '2026-12-08T18:00:00Z', updated_at: '2026-12-08T18:00:00Z',
  version: 1, installment_plan_id: IDS.planTv, replaces_transaction_id: null, debt_id: null, debt_payment_group: null,
  agreement_id: null, closes_plan_id: null, refund_of_transaction_id: null, ...extra,
})

test.describe('MSI: adelantar, liquidar y reestructurar (3C, D37)', () => {
  test('adelantar parte: el banco dice cuántas mensualidades quedan', async ({ page, mock }) => {
    mock.options.rpc = { advance_installment_plan: () => created({ closed_plan_id: IDS.planTv, new_plan_id: NEW_PLAN, liquidated: false }) }
    await page.goto(`/cuentas/${IDS.ta}`)
    await page.getByRole('button', { name: 'Adelantar o liquidar' }).click()
    await expect(page.getByText(/Faltan \$6,000.00/)).toBeVisible()
    // Solo cuentas de dinero de quien tiene la tarjeta
    const from = page.getByLabel('¿De qué cuenta salió?')
    await expect(from.locator('option')).toHaveText(['Elige…', 'Débito Ana', 'Efectivo Ana'])
    await from.selectOption(IDS.da)
    await expect(page.getByLabel('Importe')).toHaveValue('6000')
    await page.getByLabel('Importe').fill('2000')
    await page.getByLabel('Mensualidades que quedan según el banco').fill('4')
    await page.getByRole('button', { name: 'Registrar adelanto' }).click()
    await expect(page.getByText('Adelanto registrado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'advance_installment_plan')?.body).toMatchObject({
      p_plan_id: IDS.planTv, p_expected_version: 1, p_from_account_id: IDS.da, p_operation_date: '2026-12-14',
      p_amount: '2000.00', p_remaining_installments: 4,
    })
  })

  test('liquidar: sin mensualidades; el exceso se explica con el mensaje de la base', async ({ page, mock }) => {
    let first = true
    mock.options.rpc = {
      advance_installment_plan: () => {
        if (first) { first = false; return dbError('installment_exceeded') }
        return created({ closed_plan_id: IDS.planTv, new_plan_id: null, liquidated: true })
      },
    }
    await page.goto(`/cuentas/${IDS.ta}`)
    await page.getByRole('button', { name: 'Adelantar o liquidar' }).click()
    await page.getByLabel('¿De qué cuenta salió?').selectOption(IDS.da)
    await page.getByLabel('Importe').fill('6500')
    await page.getByRole('button', { name: 'Registrar adelanto' }).click()
    await expect(page.getByText(/El adelanto no puede pasar de lo que falta/)).toBeVisible()
    await page.getByLabel('Importe').fill('6000')
    await page.getByRole('button', { name: 'Registrar adelanto' }).click()
    await expect(page.getByText('Adelanto registrado')).toBeVisible()
    const calls = mock.calls.filter((c) => c.fn === 'advance_installment_plan')
    expect(calls[1]?.body).toMatchObject({ p_amount: '6000.00', p_remaining_installments: null })
  })

  test('reestructurar pide las mensualidades nuevas', async ({ page, mock }) => {
    mock.options.rpc = { restructure_installment_plan: () => created({ closed_plan_id: IDS.planTv, new_plan_id: NEW_PLAN }) }
    await page.goto(`/cuentas/${IDS.ta}`)
    await page.getByRole('button', { name: 'Reestructurar' }).click()
    await expect(page.getByText(/No mueve dinero/)).toBeVisible()
    await page.getByRole('button', { name: 'Reestructurar' }).click()
    await expect(page.getByText('Entre 1 y 60.')).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'restructure_installment_plan')).toBe(false)
    await page.getByLabel('Mensualidades nuevas').fill('12')
    await page.getByRole('button', { name: 'Reestructurar' }).click()
    await expect(page.getByText('Compra a meses reestructurada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'restructure_installment_plan')?.body).toMatchObject({
      p_plan_id: IDS.planTv, p_expected_version: 1, p_operation_date: '2026-12-14', p_remaining_installments: 12,
    })
  })

  test('un plan cerrado queda en "Terminados" con su motivo', async ({ page, mock }) => {
    mock.options.cardOverview = {
      ...cardOverview,
      plans: [
        { ...cardOverview.plans[0], id: NEW_PLAN, total_amount: 4000, installments_count: 4, installment_amount: 1000,
          replaces_plan_id: IDS.planTv, origin_plan_id: IDS.planTv, remaining_count: 4, remaining_amount: 4000, version: 1 },
        { ...cardOverview.plans[0], status: 'closed', close_reason: 'advance', closed_on: '2026-12-10', billed_count: 0,
          remaining_count: 0, remaining_amount: 0, next_cutoff: null, version: 2 },
      ],
    }
    await page.goto(`/cuentas/${IDS.ta}`)
    await expect(page.getByTestId(`msi-${NEW_PLAN}`).getByText(/0 de 4 · \$1,000.00 al mes/)).toBeVisible()
    await page.getByText('Terminados o cancelados (1)').click()
    await expect(page.getByTestId(`msi-${IDS.planTv}`).getByText(/Adelanto el .* · se quedaron 0 mensualidades cortadas/)).toBeVisible()
    await expect(page.getByRole('button', { name: 'Adelantar o liquidar' })).toHaveCount(1)
  })
})

test.describe('Devoluciones (3C, D38, D39)', () => {
  test('devolución parcial de una compra a meses', async ({ page, mock }) => {
    mock.options.transactions = [tvPurchase()]
    mock.options.rpc = { record_refund: () => created({ id: REFUND_TX, type: 'refund', version: 1, refunded: 1200 }) }
    await page.goto(`/movimientos/${IDS.txTv}`)
    await page.getByRole('button', { name: 'Registrar devolución' }).click()
    await expect(page.getByText(/baja el gasto de esta categoría/)).toBeVisible()
    await expect(page.getByLabel('Importe devuelto')).toHaveValue('6000')
    await page.getByLabel('Importe devuelto').fill('1200')
    await page.getByLabel('Mensualidades que quedan según el banco').fill('6')
    await page.getByRole('button', { name: 'Registrar devolución' }).last().click()
    await expect(page).toHaveURL(new RegExp(`/movimientos/${REFUND_TX}$`))
    expect(mock.calls.find((c) => c.fn === 'record_refund')?.body).toMatchObject({
      p_transaction_id: IDS.txTv, p_operation_date: '2026-12-14', p_amount: '1200.00', p_remaining_installments: 6,
    })
  })

  test('una compra sin meses no pide mensualidades', async ({ page, mock }) => {
    mock.options.transactions = [tvPurchase({ installment_plan_id: null, account_id: IDS.da, amount: 900, description: 'Farmacia' })]
    mock.options.rpc = { record_refund: () => dbError('refund_exceeded') }
    await page.goto(`/movimientos/${IDS.txTv}`)
    await page.getByRole('button', { name: 'Registrar devolución' }).click()
    await expect(page.getByLabel('Mensualidades que quedan según el banco')).toHaveCount(0)
    await page.getByLabel('Importe devuelto').fill('1000')
    await page.getByRole('button', { name: 'Registrar devolución' }).last().click()
    await expect(page.getByText('Lo devuelto no puede pasar del importe de la compra.')).toBeVisible()
  })

  test('una devolución no se edita: se anula', async ({ page, mock }) => {
    mock.options.transactions = [tvPurchase({
      id: REFUND_TX, type: 'refund', amount: 1200, installment_plan_id: null, refund_of_transaction_id: IDS.txTv,
      closes_plan_id: IDS.planTv, description: 'Devolución: Televisión',
    })]
    await page.goto(`/movimientos/${REFUND_TX}`)
    await expect(page.getByText(/Devolución de una compra/)).toBeVisible()
    await expect(page.getByRole('link', { name: 'Ver la compra' })).toHaveAttribute('href', `/movimientos/${IDS.txTv}`)
    await expect(page.getByRole('button', { name: 'Anular', exact: true })).toBeVisible()
    await expect(page.getByRole('button', { name: 'Editar' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Registrar devolución' })).toHaveCount(0)
  })
})

test.describe('Perdonar lo que falta de un acuerdo (3C, D40)', () => {
  const terms = {
    id: '00000000-0000-4000-8000-0000000000c3', version_no: 1, change_kind: 'terms', concept: 'Préstamo para el coche',
    amount: 5000, payment_mode: 'single', installment_amount: null, recurrence: null, first_due_on: '2026-12-20',
    notes: null, status: 'accepted', proposed_by: IDS.memberA, proposed_at: '2026-12-10T18:00:00Z',
    decided_by: IDS.memberB, decided_at: '2026-12-10T19:00:00Z',
  }
  const detail = (extra: Record<string, unknown> = {}) => ({
    id: AG, version: 2, status: 'accepted', display_status: 'accepted', debtor_owner_id: IDS.ownerB, creditor_owner_id: IDS.ownerA,
    created_by: IDS.memberA, created_at: '2026-12-10T18:00:00Z', terms, pending: null, paid: 2000, remaining: 3000,
    overdue_amount: 0, next_installment: null, payments_to_confirm: 0, payments_disputed: 0, my_action: null,
    forgiven: 0, can_forgive: true, versions: [terms], events: [], payments: [], installments: [], ...extra,
  })

  test('quien cobra perdona lo que falta', async ({ page, mock }) => {
    mock.options.agreementDetail = detail()
    mock.options.rpc = { forgive_agreement: () => created({ transaction_id: REFUND_TX, agreement_id: AG, forgiven: 3000 }) }
    await page.goto(`/acuerdos/${AG}`)
    await page.getByRole('button', { name: 'Perdonar lo que falta' }).click()
    const form = page.getByRole('form', { name: 'Perdonar lo que falta' })
    await expect(form.getByText(/Beto ya no te deberá \$3,000.00/)).toBeVisible()
    await expect(form.getByText(/Cuenta como un apoyo/)).toBeVisible()
    await form.getByRole('button', { name: 'Perdonar $3,000.00' }).click()
    await expect(page.getByText('Listo: lo que faltaba quedó perdonado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'forgive_agreement')?.body).toMatchObject({ p_agreement_id: AG, p_expected_version: 2 })
  })

  test('quien debe no ve la opción', async ({ page, mock }) => {
    mock.options.agreementDetail = detail({ debtor_owner_id: IDS.ownerA, creditor_owner_id: IDS.ownerB, can_forgive: false })
    await page.goto(`/acuerdos/${AG}`)
    await expect(page.getByRole('button', { name: 'Registrar pago' })).toBeVisible()
    await expect(page.getByRole('button', { name: 'Perdonar lo que falta' })).toHaveCount(0)
  })

  test('un acuerdo perdonado lo dice', async ({ page, mock }) => {
    mock.options.agreementDetail = detail({
      display_status: 'forgiven', remaining: 0, forgiven: 3000, can_forgive: false,
      payments: [{
        transaction_id: REFUND_TX, type: 'forgiveness', version: 1, operation_date: '2026-12-14', amount: 3000, status: 'posted',
        account_id: IDS.db, to_account_id: IDS.da, recorded_by: IDS.memberA, recorded_at: '2026-12-14T18:00:00Z',
        confirmation: 'confirmed', confirmation_note: null,
      }],
    })
    await page.goto(`/acuerdos/${AG}`)
    await expect(page.getByText('Perdonado', { exact: true })).toBeVisible()
    await expect(page.getByText(/pagado \$2,000.00 · perdonado \$3,000.00/)).toBeVisible()
    await expect(page.getByTestId('pagos-acuerdo')).toContainText('Lo que faltaba, perdonado')
  })
})
