import { expect, IDS, plannedOccurrences, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const AG = '00000000-0000-4000-8000-0000000000c1'
const PAY_TX = '00000000-0000-4000-8000-0000000000c2'

const terms = (extra: Record<string, unknown> = {}) => ({
  id: '00000000-0000-4000-8000-0000000000c3', version_no: 1, change_kind: 'terms', concept: 'Préstamo para el coche',
  amount: 5000, payment_mode: 'installments', installment_amount: 1000, recurrence: 'monthly', first_due_on: '2026-12-20',
  notes: null, status: 'accepted', proposed_by: IDS.memberA, proposed_at: '2026-12-10T18:00:00Z',
  decided_by: IDS.memberB, decided_at: '2026-12-10T19:00:00Z', ...extra,
})

/** Beto le debe 5,000 a Ana (yo = Ana), en 5 pagos de 1,000. */
const agreement = (extra: Record<string, unknown> = {}) => ({
  id: AG, version: 2, status: 'accepted', display_status: 'accepted', debtor_owner_id: IDS.ownerB, creditor_owner_id: IDS.ownerA,
  created_by: IDS.memberA, created_at: '2026-12-10T18:00:00Z', terms: terms(), pending: null, paid: 0, remaining: 5000,
  overdue_amount: 0, next_installment: { due_date: '2026-12-20', pending_amount: 1000, expected_amount: 1000, is_overdue: false },
  payments_to_confirm: 0, payments_disputed: 0, my_action: null, ...extra,
})

const detail = (extra: Record<string, unknown> = {}) => ({
  ...agreement(extra),
  versions: [terms()],
  events: [
    { id: 'e2', event_type: 'accepted', terms_id: terms().id, version_no: 1, change_kind: 'terms', transaction_id: null, actor_member_id: IDS.memberB, note: null, created_at: '2026-12-10T19:00:00Z' },
    { id: 'e1', event_type: 'proposed', terms_id: terms().id, version_no: 1, change_kind: 'terms', transaction_id: null, actor_member_id: IDS.memberA, note: null, created_at: '2026-12-10T18:00:00Z' },
  ],
  payments: [],
  installments: [1, 2, 3, 4, 5].map((k) => ({
    seq: k, due_date: ['2026-12-20', '2027-01-20', '2027-02-20', '2027-03-20', '2027-04-20'][k - 1], expected_amount: 1000,
    confirmed_amount: 0, pending_amount: 1000, status: 'pending', is_overdue: false,
  })),
})

const overview = (agreements: unknown[], extra: Record<string, unknown> = {}) => ({
  as_of: '2026-12-14', agreements, pairs: [], actions_for_me: 0, ...extra,
})

test.describe('Acuerdos entre ustedes (3B)', () => {
  test('Deudas avisa del saldo sin acuerdo y propone uno prellenado', async ({ page, mock }) => {
    mock.options.agreementsOverview = overview([], {
      pairs: [{ debtor_owner_id: IDS.ownerB, creditor_owner_id: IDS.ownerA, balance: 5000, covered: 0, uncovered: 5000 }],
    })
    mock.options.rpc = { propose_agreement: () => created({ agreement_id: AG, version: 1, status: 'proposed' }) }
    mock.options.agreementDetail = detail({ status: 'proposed', display_status: 'proposed', version: 1, pending: terms({ status: 'proposed', decided_by: null, decided_at: null }) })
    await page.goto('/deudas')
    const card = page.getByTestId(`saldo-${IDS.ownerB}`)
    await expect(card).toContainText('Beto te debe')
    await expect(card).toContainText('$5,000.00 no tienen acuerdo')
    await card.getByRole('link', { name: 'Hacer un acuerdo' }).click()

    await expect(page.getByRole('radio', { name: 'Beto me debe' })).toHaveAttribute('aria-checked', 'true')
    await expect(page.getByLabel('Importe total')).toHaveValue('5000')
    await page.getByLabel('¿De qué es?').fill('Préstamo para el coche')
    await page.getByRole('radio', { name: 'En pagos' }).click()
    await page.getByLabel('Cada pago').fill('1,000')
    await page.getByLabel('Primer pago').fill('2026-12-20')
    await page.getByRole('button', { name: 'Proponer acuerdo' }).click()
    await expect(page).toHaveURL(new RegExp(`/acuerdos/${AG}$`))
    expect(mock.calls.find((c) => c.fn === 'propose_agreement')?.body).toMatchObject({
      p_household_id: IDS.household, p_debtor_owner_id: IDS.ownerB, p_creditor_owner_id: IDS.ownerA,
      p_concept: 'Préstamo para el coche', p_amount: '5000.00', p_payment_mode: 'installments',
      p_installment_amount: '1000.00', p_recurrence: 'monthly', p_first_due_on: '2026-12-20', p_notes: null,
    })
  })

  test('"Por definir" no pide fecha', async ({ page, mock }) => {
    mock.options.rpc = { propose_agreement: () => created({ agreement_id: AG, version: 1, status: 'proposed' }) }
    mock.options.agreementDetail = detail()
    await page.goto('/acuerdos/nuevo')
    await page.getByRole('radio', { name: 'Yo le debo a Beto' }).click()
    await page.getByLabel('¿De qué es?').fill('Boletos')
    await page.getByLabel('Importe total').fill('800')
    await expect(page.getByText('No aparece como pago pendiente hasta que acuerden cómo.')).toBeVisible()
    await page.getByRole('button', { name: 'Proponer acuerdo' }).click()
    await expect(page).toHaveURL(new RegExp(`/acuerdos/${AG}$`))
    expect(mock.calls.find((c) => c.fn === 'propose_agreement')?.body).toMatchObject({
      p_debtor_owner_id: IDS.ownerA, p_creditor_owner_id: IDS.ownerB, p_payment_mode: 'tbd', p_first_due_on: null, p_recurrence: null,
    })
  })

  test('aceptar un cambio que propuso la otra persona (D15)', async ({ page, mock }) => {
    const change = terms({ id: 'v2', version_no: 2, amount: 6000, status: 'proposed', proposed_by: IDS.memberB, decided_by: null, decided_at: null })
    mock.options.agreementDetail = detail({ version: 3, pending: change, my_action: 'respond' })
    mock.options.rpc = { respond_agreement: () => created({ agreement_id: AG, version: 4, status: 'accepted' }) }
    await page.goto(`/acuerdos/${AG}`)
    const card = page.getByTestId('propuesta')
    await expect(card).toContainText('Beto propone un cambio (versión 2)')
    await expect(card).toContainText('$6,000.00 (antes $5,000.00)')
    await expect(card).toContainText('Mientras no se acepte, sigue valiendo lo acordado antes.')
    await page.getByText('Historial').click()
    await expect(page.getByTestId('historial-acuerdo')).toContainText('Propusiste el acuerdo')
    await expect(page.getByTestId('historial-acuerdo')).toContainText('Beto aceptó el acuerdo')
    await card.getByRole('button', { name: 'Aceptar' }).click()
    await expect(page.getByText('Aceptado', { exact: true })).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'respond_agreement')?.body).toMatchObject({
      p_agreement_id: AG, p_expected_version: 3, p_accept: true, p_note: null,
    })
  })

  test('mi propia propuesta se puede retirar, no aceptar', async ({ page, mock }) => {
    mock.options.agreementDetail = detail({
      status: 'proposed', display_status: 'proposed', version: 1,
      pending: terms({ status: 'proposed', decided_by: null, decided_at: null }),
    })
    mock.options.rpc = { withdraw_agreement_proposal: () => created({ agreement_id: AG, version: 2, status: 'withdrawn' }) }
    await page.goto(`/acuerdos/${AG}`)
    const card = page.getByTestId('propuesta')
    await expect(card).toContainText('Tú propusiste este acuerdo')
    await expect(card.getByRole('button', { name: 'Aceptar' })).toHaveCount(0)
    await card.getByRole('button', { name: 'Retirar propuesta' }).click()
    await expect(page.getByText('Propuesta retirada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'withdraw_agreement_proposal')?.body).toMatchObject({ p_agreement_id: AG, p_expected_version: 1 })
  })

  test('confirmar y no reconocer pagos (D34)', async ({ page, mock }) => {
    const payment = (id: string, amount: number) => ({
      transaction_id: id, version: 1, operation_date: '2026-12-12', amount, status: 'posted', account_id: IDS.db, to_account_id: IDS.da,
      recorded_by: IDS.memberB, recorded_at: '2026-12-12T18:00:00Z', confirmation: 'pending', confirmation_note: null,
    })
    const OTHER_TX = '00000000-0000-4000-8000-0000000000c4'
    mock.options.agreementDetail = detail({ paid: 1600, remaining: 3400, my_action: 'confirm', payments_to_confirm: 2 })
    ;(mock.options.agreementDetail as { payments: unknown[] }).payments = [payment(PAY_TX, 1000), payment(OTHER_TX, 600)]
    mock.options.rpc = { confirm_agreement_payment: (body) => created({ transaction_id: body.p_transaction_id, confirmation: body.p_confirm ? 'confirmed' : 'disputed' }) }
    await page.goto(`/acuerdos/${AG}`)
    const list = page.getByTestId('pagos-acuerdo')
    await expect(list).toContainText('Registró Beto')
    await expect(list.getByText('Falta que lo confirme quien recibe')).toHaveCount(2)

    await list.getByRole('listitem').first().getByRole('button', { name: 'Sí, lo recibí' }).click()
    await expect(page.getByText('Pago confirmado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'confirm_agreement_payment')?.body).toMatchObject({
      p_transaction_id: PAY_TX, p_expected_version: 1, p_confirm: true,
    })

    const second = list.getByRole('listitem').nth(1)
    await second.getByRole('button', { name: 'No lo reconozco' }).click()
    await second.getByLabel('¿Qué no cuadra? (opcional)').fill('No me llegó')
    await second.getByRole('button', { name: 'Enviar' }).click()
    await expect(page.getByText('Marcado como no reconocido')).toBeVisible()
    expect(mock.calls.filter((c) => c.fn === 'confirm_agreement_payment')[1]?.body).toMatchObject({
      p_transaction_id: OTHER_TX, p_confirm: false, p_note: 'No me llegó',
    })
  })

  test('registrar un pago de lo que yo debo', async ({ page, mock }) => {
    mock.options.agreementDetail = detail({ debtor_owner_id: IDS.ownerA, creditor_owner_id: IDS.ownerB })
    mock.options.rpc = { pay_agreement: () => created({ transaction_id: PAY_TX, paid: 1000, remaining: 4000, confirmation: 'pending' }) }
    await page.goto(`/acuerdos/${AG}?pagar=1`)
    await expect(page.getByText('Tú le debes a Beto')).toBeVisible()
    const form = page.getByRole('form', { name: 'Registrar pago' })
    await expect(form.getByLabel('Importe')).toHaveValue('1000')
    await expect(form.getByLabel(/¿De qué cuenta tuya salió\?/)).toHaveValue(IDS.da)
    await expect(form.getByLabel(/¿A qué cuenta de Beto llegó\?/)).toHaveValue(IDS.db)
    await form.getByRole('button', { name: 'Guardar pago' }).click()
    await expect(page.getByText('Pago registrado. Beto lo confirmará.')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'pay_agreement')?.body).toMatchObject({
      p_agreement_id: AG, p_operation_date: '2026-12-14', p_account_id: IDS.da, p_to_account_id: IDS.db, p_amount: '1000.00',
    })
  })

  test('el importe de más se explica con el mensaje de la base', async ({ page, mock }) => {
    mock.options.agreementDetail = detail({ debtor_owner_id: IDS.ownerA, creditor_owner_id: IDS.ownerB })
    mock.options.rpc = { pay_agreement: () => ({ status: 400, json: { code: 'P0001', message: 'agreement_exceeded', details: '', hint: null } }) }
    await page.goto(`/acuerdos/${AG}?pagar=1`)
    const form = page.getByRole('form', { name: 'Registrar pago' })
    await form.getByLabel('Importe').fill('9000')
    await form.getByRole('button', { name: 'Guardar pago' }).click()
    await expect(form.getByText('Lo pagado no puede pasar del importe del acuerdo.')).toBeVisible()
  })

  test('Planeación: el pago de un acuerdo lleva a registrarlo', async ({ page, mock }) => {
    mock.options.agreementDetail = detail({ debtor_owner_id: IDS.ownerA, creditor_owner_id: IDS.ownerB })
    const row = {
      ...plannedOccurrences[0]!, item_id: AG, due_date: '2026-12-20', fortnight_start: '2026-12-16', title: 'Pago a Beto · Préstamo para el coche',
      purpose: 'agreement_payment', direction: 'outflow', owner_id: IDS.ownerA, account_id: null, category_id: null,
      expected_amount: 1000, pending_amount: 1000, is_overdue: false, item_version: 2,
    }
    const receivable = { ...row, owner_id: IDS.ownerB, purpose: 'agreement_receivable', direction: 'inflow', title: 'Cobro a Ana · Préstamo para el coche' }
    mock.options.rpc = { planned_occurrences: () => ({ json: [...plannedOccurrences, row, receivable] }) }
    await page.goto('/planeacion')
    const fecha = page.getByTestId(`fecha-${AG}-2026-12-20`).first()
    await expect(fecha).toContainText('acuerdo entre ustedes')
    await expect(fecha.getByRole('button', { name: 'Ya lo pagué' })).toHaveCount(0)
    await fecha.getByRole('link', { name: 'Registrar pago' }).click()
    await expect(page).toHaveURL(new RegExp(`/acuerdos/${AG}\\?pagar=1$`))
    await expect(page.getByRole('form', { name: 'Registrar pago' })).toBeVisible()
  })

  test('aviso en Inicio y aviso en tiempo real al recibir una propuesta', async ({ page, mock }) => {
    let calls = 0
    const proposed = agreement({
      status: 'proposed', display_status: 'proposed', version: 1, my_action: 'respond',
      pending: terms({ status: 'proposed', proposed_by: IDS.memberB, decided_by: null, decided_at: null }),
    })
    mock.options.agreementsOverview = () => (++calls === 1 ? overview([]) : overview([proposed], { actions_for_me: 1 }))
    await page.goto('/')
    await expect(page.getByRole('heading', { level: 1 })).toBeVisible()
    await expect.poll(() => calls).toBeGreaterThan(0)
    // La base avisa por el canal del espacio; al volver a la app se vuelve a pedir.
    await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
    await expect(page.getByText('Te propusieron un acuerdo')).toBeVisible()
    await expect(page.getByText('Tienes un acuerdo por revisar.')).toBeVisible()
  })
})
