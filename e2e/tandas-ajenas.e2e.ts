import { expect, IDS, plannedOccurrences, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const S1 = '00000000-0000-4000-8000-0000000000d7'
const SA = '00000000-0000-4000-8000-0000000000d8'
const P1 = '00000000-0000-4000-8000-0000000000d9'
const C1 = '00000000-0000-4000-8000-0000000000da'

const round = (round_no: number, due_on: string, extra: Record<string, unknown> = {}) => ({
  round_no, due_on, expected: 1000, applied: 0, pending: 1000, is_overdue: false, is_my_turn: false,
  turn_expected: 0, turn_settled: 0, turn_pending: 0, ...extra,
})

/** S1 de fase4c_pruebas.sql al 16 dic, antes de pagar la ronda 3: recibió su turno y le debe a la tanda. */
const summary = (extra: Record<string, unknown> = {}) => ({
  id: S1, version: 1, name: 'Tanda oficina', status: 'active', owner_id: IDS.ownerA, is_mine: true, organizer: 'Rosa',
  turn_amount: 1000, frequency: 'monthly', first_round_on: '2026-10-01', turns_count: 5, my_rounds: [2], pot: 5000, per_round: 1000,
  balance_account_id: SA, balance: -3000, contributed: 2000, received: 5000, written_off: 0, overdue: 1000,
  next_contribution: { round_no: 3, due_on: '2026-12-01', pending: 1000 }, next_turn: null, turns_left: 0, write_off_limit: 0,
  ...extra,
})

const detail = (extra: Record<string, unknown> = {}) => ({
  ...summary(),
  as_of: '2026-12-14', notes: null,
  rounds: [
    round(1, '2026-10-01', { applied: 1000, pending: 0 }),
    round(2, '2026-11-01', { applied: 1000, pending: 0, is_my_turn: true, turn_expected: 5000, turn_settled: 5000 }),
    round(3, '2026-12-01', { is_overdue: true }),
    round(4, '2027-01-01'),
    round(5, '2027-02-01'),
  ],
  movements: [
    { id: P1, type: 'tanda_share_payout', operation_date: '2026-11-01', amount: 5000, status: 'posted', version: 1, description: null,
      account_id: IDS.da, replaces_transaction_id: null, can_void: true },
    { id: C1, type: 'tanda_share_contribution', operation_date: '2026-10-01', amount: 1000, status: 'posted', version: 1, description: null,
      account_id: IDS.da, replaces_transaction_id: 'antes', can_void: true },
  ],
  close_issues: [{ code: 'contributions', amount: 3000 }, { code: 'balance', amount: -3000 }],
  can_close: false,
  ...extra,
})

test.describe('Tandas en las que participas (4C)', () => {
  test('alta: quien organiza, tus turnos y validaciones', async ({ page, mock }) => {
    mock.options.rpc = { create_tanda_share: () => created({ id: S1, version: 1, reclassified: 0, kept: 0 }) }
    mock.options.tandaShareDetail = detail()
    await page.goto('/tandas/ajena/nueva')
    await page.getByLabel('Nombre', { exact: true }).fill('Tanda oficina')
    await page.getByLabel('Aportación por turno').fill('1000')
    await page.getByRole('button', { name: 'Registrar tanda' }).click()
    await expect(page.getByText('¿Quién organiza la tanda?')).toBeVisible()
    await expect(page.getByText('Marca cuál es tu turno.')).toBeVisible()
    await page.getByLabel('¿Quién la organiza?').fill('Rosa')
    await page.getByLabel('Fecha de la primera ronda').fill('2026-10-01')
    await page.getByLabel('¿Cuántos turnos tiene la tanda?').fill('5')
    await expect(page.getByRole('checkbox')).toHaveCount(5)
    await page.getByText('2', { exact: true }).click()
    await page.getByRole('button', { name: 'Registrar tanda' }).click()
    await expect(page.getByText('Tanda registrada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'create_tanda_share')?.body).toMatchObject({
      p_household_id: IDS.household, p_owner_id: IDS.ownerA, p_name: 'Tanda oficina', p_organizer_name: 'Rosa',
      p_turn_amount: '1000.00', p_frequency: 'monthly', p_first_round_on: '2026-10-01', p_turns_count: 5, p_my_rounds: [2],
      p_source_item_id: null,
    })
    await expect(page).toHaveURL(new RegExp(`/tandas/ajenas/${S1}$`))
  })

  test('D47: pasar un pago programado a Tandas', async ({ page, mock }) => {
    mock.options.rpc = { create_tanda_share: () => created({ id: S1, version: 1, reclassified: 2, kept: 1 }) }
    mock.options.tandaShareDetail = detail()
    await page.goto(`/planeacion/${IDS.itemInternet}`)
    await page.getByRole('link', { name: 'Pasar a Tandas' }).click()
    await expect(page).toHaveURL(new RegExp(`/tandas/ajena/nueva\\?desde=${IDS.itemInternet}$`))
    await expect(page.getByText('Vas a pasar el pago programado «Internet» a Tandas.', { exact: false })).toBeVisible()
    await expect(page.getByLabel('Nombre', { exact: true })).toHaveValue('Internet')
    await expect(page.getByLabel('Aportación por turno')).toHaveValue('600')
    await expect(page.getByLabel('Fecha de la primera ronda')).toHaveValue('2026-12-10')
    await page.getByLabel('¿Quién la organiza?').fill('Lupe')
    await page.getByText('4', { exact: true }).click()
    await page.getByRole('button', { name: 'Pasar a Tandas' }).click()
    await expect(page.getByText('2 pagos pasaron a aportaciones; 1 conciliado se quedan como gasto', { exact: false })).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'create_tanda_share')?.body).toMatchObject({
      p_source_item_id: IDS.itemInternet, p_turn_amount: '600.00', p_my_rounds: [4],
    })
  })

  test('el pago programado de la otra persona no se puede pasar', async ({ page }) => {
    await page.goto(`/planeacion/${IDS.itemTandaB}`)
    await expect(page.getByText('Tanda de Beto').first()).toBeVisible()
    await expect(page.getByRole('link', { name: 'Pasar a Tandas' })).toHaveCount(0)
  })

  test('detalle: ya recibiste tu turno, le debes a la tanda (todo de la base)', async ({ page, mock }) => {
    mock.options.tandaShareDetail = detail()
    await page.goto(`/tandas/ajenas/${S1}`)
    await expect(page.getByText('Organiza Rosa · Mensual')).toBeVisible()
    await expect(page.getByText('Le debes a la tanda', { exact: true })).toBeVisible()
    await expect(page.getByTestId('saldo-tanda')).toHaveText('$3,000.00')
    await expect(page.getByText('Ya recibiste tu turno: lo que falta aportar es una deuda', { exact: false })).toBeVisible()
    await expect(page.getByTestId('atrasado')).toHaveText('Tienes $1,000.00 de aportaciones atrasadas.')
    const rounds = page.getByTestId('ronda-ajena')
    await expect(rounds).toHaveCount(5)
    await expect(rounds.nth(1)).toContainText('Tu turno · recibido')
    await expect(rounds.nth(2)).toContainText('Atrasado $1,000.00')
    await expect(page.getByTestId('movimiento-tanda-ajena').nth(1)).toContainText('antes era un pago programado')
    await expect(page.getByRole('button', { name: 'Recibí mi turno' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Dar por perdido' })).toHaveCount(0)
  })

  test('aportar: solo tus cuentas de dinero; propone lo que falta', async ({ page, mock }) => {
    mock.options.tandaShareDetail = detail()
    mock.options.rpc = { record_tanda_share_contribution: () => created({ id: 'x', version: 1 }) }
    await page.goto(`/tandas/ajenas/${S1}`)
    await page.getByRole('button', { name: 'Registrar aportación' }).click()
    await expect(page.getByLabel('¿De qué cuenta salió?').locator('option')).toHaveText(['Débito Ana', 'Efectivo Ana'])
    await expect(page.getByLabel('Importe')).toHaveValue('1000')
    await page.getByRole('button', { name: 'Guardar' }).click()
    await expect(page.getByText('Aportación registrada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'record_tanda_share_contribution')?.body).toMatchObject({
      p_share_id: S1, p_amount: '1000.00', p_account_id: IDS.da, p_operation_date: '2026-12-14',
    })
  })

  test('D46: te entregan menos; queda pendiente y puedes darlo por perdido', async ({ page, mock }) => {
    const rounds = detail().rounds.map((r) => (r.round_no === 2 ? { ...r, turn_settled: 4500, turn_pending: 500 } : r))
    mock.options.tandaShareDetail = detail({ balance: -2500, received: 4500, turns_left: 500, write_off_limit: 500,
      next_turn: { round_no: 2, due_on: '2026-11-01', pending: 500 }, rounds })
    mock.options.rpc = {
      record_tanda_share_payout: () => created({ id: 'p', version: 1 }),
      write_off_tanda_share: () => created({ id: 'l', version: 1 }),
    }
    await page.goto(`/tandas/ajenas/${S1}`)
    await expect(page.getByTestId('ronda-ajena').nth(1)).toContainText('recibiste $4,500.00, faltan $500.00')
    await expect(page.getByText('Queda como «la tanda te debe» hasta que te lo den', { exact: false })).toBeVisible()
    await page.getByRole('button', { name: 'Recibí mi turno' }).click()
    await expect(page.getByLabel('Importe')).toHaveValue('500')
    await page.getByRole('button', { name: 'Cancelar' }).click()
    await page.getByRole('button', { name: 'Dar por perdido' }).click()
    await expect(page.getByText('se registra como gasto en «Intereses y comisiones»', { exact: false })).toBeVisible()
    await page.getByRole('button', { name: 'Sí, darlo por perdido' }).click()
    await expect(page.getByText('Registrado como gasto')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'write_off_tanda_share')?.body).toMatchObject({ p_share_id: S1, p_amount: '500.00' })
  })

  test('cerrar: dice qué falta', async ({ page, mock }) => {
    mock.options.tandaShareDetail = detail()
    await page.goto(`/tandas/ajenas/${S1}`)
    await page.getByRole('button', { name: 'Cerrar tanda' }).click()
    await expect(page.getByTestId('pendiente-cierre-ajena')).toContainText('Te faltan $3,000.00 de aportaciones')
  })

  test('la otra persona solo la ve', async ({ page, mock }) => {
    mock.options.tandaShareDetail = detail({ is_mine: false, owner_id: IDS.ownerB,
      movements: detail().movements.map((m) => ({ ...m, can_void: false })) })
    await page.goto(`/tandas/ajenas/${S1}`)
    await expect(page.getByText('Solo Beto registra en esta tanda. Tú la ves.')).toBeVisible()
    await expect(page.getByRole('button', { name: 'Registrar aportación' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Anular' })).toHaveCount(0)
  })

  test('lista de Tandas y Deudas: lo que le debes a la tanda', async ({ page, mock }) => {
    mock.options.tandaSharesOverview = { as_of: '2026-12-14', shares: [summary()] }
    await page.goto('/tandas')
    const row = page.getByTestId('tanda-ajena')
    await expect(row).toContainText('Organiza Rosa')
    await expect(row).toContainText('Le debes a la tanda $3,000.00')
    await expect(row).toContainText('Atrasado $1,000.00')
    await page.goto('/deudas')
    await expect(page.getByTestId('deuda-tanda')).toContainText('Tanda oficina')
    await expect(page.getByTestId('deuda-tanda')).toContainText('$3,000.00')
  })

  test('Planeación: aportación y tu turno llevan a la tanda, sin confirmar ahí', async ({ page, mock }) => {
    const base = { ...plannedOccurrences[0]!, item_id: S1, due_date: '2026-12-20', fortnight_start: '2026-12-16', account_id: null,
      category_id: null, expected_amount: 1000, pending_amount: 1000, is_overdue: false, item_version: 1 }
    const contribution = { ...base, title: 'Tanda oficina · ronda 3', purpose: 'tanda_share_contribution', direction: 'outflow', owner_id: IDS.ownerA }
    const turn = { ...base, title: 'Tu turno · tanda oficina · ronda 3', purpose: 'tanda_share_turn', direction: 'inflow', owner_id: IDS.ownerA,
      expected_amount: 5000, pending_amount: 5000 }
    mock.options.rpc = { planned_occurrences: () => ({ json: [...plannedOccurrences, contribution, turn] }) }
    mock.options.tandaShareDetail = detail()
    await page.goto('/planeacion')
    const rows = page.getByTestId(`fecha-${S1}-2026-12-20`)
    await expect(rows).toHaveCount(2)
    await expect(rows.filter({ hasText: 'Tu turno' })).toContainText('por cobrar: no cuenta en tu disponible')
    await expect(rows.getByRole('button', { name: 'Ya lo pagué' })).toHaveCount(0)
    await expect(rows.getByRole('button', { name: 'Ya llegó' })).toHaveCount(0)
    await rows.getByRole('link', { name: 'Ir a la tanda' }).click()
    await expect(page).toHaveURL(new RegExp(`/tandas/ajenas/${S1}$`))
  })
})
