import { expect, IDS, plannedOccurrences, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const dbError = (code: string) => ({ status: 400, json: { code: 'P0001', message: code, details: '', hint: null } })
const T1 = '00000000-0000-4000-8000-0000000000c7'
const MJ = '00000000-0000-4000-8000-0000000000c8'
const MA = '00000000-0000-4000-8000-0000000000c9'
const MB = '00000000-0000-4000-8000-0000000000ca'
const C1 = '00000000-0000-4000-8000-0000000000cb'
const C3 = '00000000-0000-4000-8000-0000000000cc'

const member = (id: string, name: string, extra: Record<string, unknown>) => ({
  id, name, owner_id: null, counterparty_id: null, member_id: null, is_me: false, turns: 1, per_round: 1000,
  contributed: 0, received: 0, tanda_owes: 0, is_admin: false, expected_to_date: 0, due_now: 0, shortfall: 0, covered: 0,
  owes_admin: null, ...extra,
})

const round = (round_no: number, due_on: string, tanda_member_id: string, recipient: string, extra: Record<string, unknown> = {}) => ({
  round_no, due_on, turn_id: `u${round_no}`, tanda_member_id, recipient, payout: null, expected: 3000, received: 0, shortfall: 0,
  delivered: 0, remaining: 3000, status: 'pending', payouts: [], cells: [], ...extra,
})

/** Caso 6 después de Op11–Op13: hay 3,000 en la caja, guardados en Débito Ana. */
const detail = (extra: Record<string, unknown> = {}) => ({
  id: T1, version: 1, name: 'Tanda oficina', status: 'active', notes: null, admin_member_id: IDS.memberA, is_admin: true,
  turn_amount: 1000, frequency: 'monthly', first_round_on: '2026-12-01', turns_count: 3, pot: 3000,
  fund_owner_id: 'f', custody_account_id: 'c', held_in_account_id: IDS.da, custody: 3000, as_of: '2026-12-14',
  members: [
    member(MJ, 'Juan', { counterparty_id: 'cp', contributed: 1000, tanda_owes: 1000 }),
    member(MA, 'Ana', { owner_id: IDS.ownerA, member_id: IDS.memberA, is_me: true, is_admin: true, contributed: 1000, tanda_owes: 1000 }),
    member(MB, 'Beto', { owner_id: IDS.ownerB, member_id: IDS.memberB, contributed: 1000, tanda_owes: 1000 }),
  ],
  rounds: [
    round(1, '2026-12-01', MJ, 'Juan', { received: 3000 }),
    round(2, '2027-01-01', MA, 'Ana'),
    round(3, '2027-02-01', MB, 'Beto'),
  ],
  movements: [
    { id: C3, type: 'tanda_contribution', operation_date: '2026-12-02', amount: 1000, status: 'posted', version: 1, description: null,
      tanda_member_id: MB, round_no: null, account_id: IDS.db, recorded_by: IDS.memberB, created_at: '2026-12-02T10:00:00Z', can_void: true },
    { id: C1, type: 'custody_receipt', operation_date: '2026-12-01', amount: 1000, status: 'posted', version: 1, description: null,
      tanda_member_id: MJ, round_no: null, account_id: null, recorded_by: IDS.memberA, created_at: '2026-12-01T10:00:00Z', can_void: true },
  ],
  reconciliation: { expected_to_date: 3000, received: 3000, delivered: 0, shortfall: 0, custody: 3000, custody_matches: true },
  close_issues: [{ code: 'round', round_no: 1, missing: 3000 }],
  can_close: false,
  ...extra,
})

const overview = {
  as_of: '2026-12-14',
  tandas: [{
    id: T1, version: 1, name: 'Tanda oficina', status: 'active', admin_member_id: IDS.memberA, is_admin: true,
    turn_amount: 1000, frequency: 'monthly', first_round_on: '2026-12-01', turns_count: 3, pot: 3000, custody: 3000,
    held_in_account_id: IDS.da, delivered_count: 0, next_round: { round_no: 1, due_on: '2026-12-01', recipient: 'Juan' }, my_member_id: MA,
    shortfall: 0, ready_to_close: false,
  }],
  custody_by_account: [{ account_id: IDS.da, amount: 3000, tandas: ['Tanda oficina'] }],
}

test.describe('Tandas que administran (4A)', () => {
  test('alta: orden de turnos, varios turnos y persona de fuera', async ({ page, mock }) => {
    mock.options.rpc = { create_tanda: () => created({ id: T1, version: 1 }) }
    mock.options.tandaDetail = detail()
    await page.goto('/tandas/nueva')
    await page.getByLabel('Nombre', { exact: true }).first().fill('Tanda oficina')
    await page.getByLabel('Aportación por turno').fill('1000')
    await page.getByLabel('Fecha de la primera ronda').fill('2026-12-01')
    // Solo cuentas de dinero de quien administra
    await expect(page.getByLabel('¿Dónde se guarda el dinero de la tanda?').locator('option')).toHaveText(['Débito Ana', 'Efectivo Ana'])
    const turns = page.getByTestId('turno')
    await turns.nth(1).getByLabel('Nombre').fill('Juan')
    await page.getByRole('button', { name: 'Agregar turno' }).click()
    await turns.nth(2).getByLabel('¿Quién?').selectOption(IDS.ownerB)
    // Juan recibe primero
    await page.getByRole('button', { name: 'Subir ronda 2' }).click()
    await page.getByRole('button', { name: 'Crear tanda' }).click()
    await expect(page.getByText('Tanda creada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'create_tanda')?.body).toMatchObject({
      p_household_id: IDS.household, p_name: 'Tanda oficina', p_turn_amount: '1000.00', p_frequency: 'monthly',
      p_first_round_on: '2026-12-01', p_held_in_account_id: IDS.da,
      p_turns: [{ name: 'Juan' }, { owner_id: IDS.ownerA }, { owner_id: IDS.ownerB }],
    })
    await expect(page).toHaveURL(new RegExp(`/tandas/${T1}$`))
  })

  test('alta: pide nombres y explica la fecha quincenal', async ({ page, mock }) => {
    mock.options.rpc = { create_tanda: () => ({ status: 400, json: { code: 'P0001', message: 'invalid_input', details: 'first_round_on', hint: null } }) }
    await page.goto('/tandas/nueva')
    await page.getByLabel('Nombre', { exact: true }).first().fill('Quincenal')
    await page.getByLabel('Aportación por turno').fill('500')
    await page.getByRole('button', { name: 'Crear tanda' }).click()
    await expect(page.getByText('Escribe el nombre de cada persona de fuera.')).toBeVisible()
    await page.getByTestId('turno').nth(1).getByLabel('Nombre').fill('Pedro')
    await page.getByLabel('¿Cada cuánto?').selectOption('semimonthly')
    await page.getByRole('button', { name: 'Crear tanda' }).click()
    await expect(page.getByText('En una tanda quincenal la primera ronda es un día 15 o un fin de mes.')).toBeVisible()
  })

  test('detalle: caja, rondas, saldos de cada participante (todo de la base)', async ({ page, mock }) => {
    mock.options.tandaDetail = detail()
    await page.goto(`/tandas/${T1}`)
    await expect(page.getByText('Tú administras')).toBeVisible()
    await expect(page.getByTestId('caja')).toHaveText('$3,000.00')
    await expect(page.getByText('Guardado en Débito Ana.', { exact: false })).toBeVisible()
    await expect(page.getByTestId('ronda')).toHaveCount(3)
    await expect(page.getByTestId('participante').nth(1)).toContainText('La tanda te debe $1,000.00')
    await expect(page.getByTestId('participante').nth(0)).toContainText('La tanda le debe $1,000.00')
    await expect(page.getByText('se entregan $3,000.00 por ronda')).toBeVisible()
  })

  test('aportación de alguien de fuera: sin cuenta; de Beto: desde su cuenta', async ({ page, mock }) => {
    mock.options.tandaDetail = detail()
    mock.options.rpc = { record_tanda_contribution: () => created({ id: 'x', version: 1 }) }
    await page.goto(`/tandas/${T1}`)
    await page.getByRole('button', { name: 'Registrar aportación' }).click()
    await expect(page.getByText('Entra a la caja de la tanda. No es tu ingreso.')).toBeVisible()
    await page.getByRole('button', { name: 'Guardar aportación' }).click()
    await expect(page.getByText('Aportación registrada')).toBeVisible()
    expect(mock.calls.filter((c) => c.fn === 'record_tanda_contribution')[0]?.body).toMatchObject({
      p_tanda_id: T1, p_tanda_member_id: MJ, p_amount: '1000.00', p_account_id: null, p_operation_date: '2026-12-14',
    })
    await page.getByRole('button', { name: 'Registrar aportación' }).click()
    await page.getByLabel('¿Quién aporta?').selectOption(MB)
    await expect(page.getByLabel('¿De qué cuenta salió?').locator('option')).toHaveText(['Débito Beto'])
    await page.getByRole('button', { name: 'Guardar aportación' }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'record_tanda_contribution').length).toBe(2)
    expect(mock.calls.filter((c) => c.fn === 'record_tanda_contribution')[1]?.body).toMatchObject({ p_tanda_member_id: MB, p_account_id: IDS.db })
  })

  test('entregar turno con lo real; la caja sin dinero se explica', async ({ page, mock }) => {
    let first = true
    mock.options.tandaDetail = detail()
    mock.options.rpc = {
      record_tanda_payout: () => {
        if (first) { first = false; return dbError('tanda_custody_short') }
        return created({ id: 'p', version: 1 })
      },
    }
    await page.goto(`/tandas/${T1}`)
    await page.getByRole('button', { name: 'Entregar turno' }).click()
    await expect(page.getByLabel('Importe entregado')).toHaveValue('3000')
    await page.getByLabel('Importe entregado').fill('3500')
    await page.getByRole('button', { name: 'Guardar entrega' }).click()
    await expect(page.getByText(/no hay dinero suficiente/)).toBeVisible()
    await page.getByLabel('Importe entregado').fill('3000')
    await page.getByRole('button', { name: 'Guardar entrega' }).click()
    await expect(page.getByText('Entrega registrada')).toBeVisible()
    expect(mock.calls.filter((c) => c.fn === 'record_tanda_payout')[1]?.body).toMatchObject({
      p_tanda_id: T1, p_round_no: 1, p_amount: '3000.00', p_to_account_id: null,
    })
  })

  test('cambiar turnos y anular un movimiento', async ({ page, mock }) => {
    mock.options.tandaDetail = detail()
    mock.options.rpc = {
      swap_tanda_turns: () => created({ id: T1, version: 2 }),
      void_transaction: () => created({ id: C3, version: 2 }),
    }
    await page.goto(`/tandas/${T1}`)
    await page.getByRole('button', { name: 'Cambiar turnos' }).click()
    await page.getByLabel('con esta ronda').selectOption('3')
    await page.getByRole('button', { name: 'Intercambiar' }).click()
    await expect(page.getByText('Turnos intercambiados')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'swap_tanda_turns')?.body).toMatchObject({ p_tanda_id: T1, p_expected_version: 1, p_round_a: 1, p_round_b: 3 })
    await page.getByTestId('movimiento-tanda').first().getByRole('button', { name: 'Anular' }).click()
    await page.getByRole('button', { name: 'Sí, anular' }).click()
    await expect(page.getByText('Movimiento anulado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'void_transaction')?.body).toMatchObject({ p_transaction_id: C3, p_expected_version: 1 })
  })

  test('cambiar el nombre de una persona de fuera', async ({ page, mock }) => {
    mock.options.tandaDetail = detail()
    mock.options.rpc = { rename_counterparty: () => created({ id: 'cp', name: 'Juan Pérez', version: 2 }) }
    await page.goto(`/tandas/${T1}`)
    await page.getByRole('button', { name: 'Cambiar nombre' }).click()
    const form = page.getByRole('form', { name: 'Cambiar nombre' })
    await expect(form.getByLabel('Participante')).toHaveValue(MJ)
    await expect(form.getByLabel('Nombre nuevo')).toHaveValue('Juan')
    await form.getByLabel('Nombre nuevo').fill('   ')
    await form.getByRole('button', { name: 'Guardar nombre' }).click()
    await expect(form.getByText('Escribe un nombre de 1 a 80 letras.')).toBeVisible()
    await form.getByLabel('Nombre nuevo').fill('  Juan Pérez ')
    await form.getByRole('button', { name: 'Guardar nombre' }).click()
    await expect(page.getByText('Nombre actualizado')).toBeVisible()
    expect(mock.calls.filter((c) => c.fn === 'rename_counterparty')).toHaveLength(1)
    expect(mock.calls.find((c) => c.fn === 'rename_counterparty')?.body).toMatchObject({ p_counterparty_id: 'cp', p_name: 'Juan Pérez' })
  })

  test('quien no administra solo registra sus aportaciones', async ({ page, mock }) => {
    mock.options.tandaDetail = detail({ is_admin: false, admin_member_id: IDS.memberB })
    await page.goto(`/tandas/${T1}`)
    await expect(page.getByText('Administra Beto')).toBeVisible()
    await expect(page.getByRole('button', { name: 'Entregar turno' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Cambiar turnos' })).toHaveCount(0)
    await page.getByRole('button', { name: 'Registrar mi aportación' }).click()
    await expect(page.getByLabel('¿Quién aporta?').locator('option')).toHaveText(['Tú'])
  })

  test('DSP-09: Inicio y la cuenta avisan del dinero de la tanda; lista de tandas', async ({ page, mock }) => {
    mock.options.tandasOverview = overview
    await page.goto('/')
    await expect(page.getByTestId('custodia')).toContainText('En tu Débito Ana hay $3,000.00 de la tanda Tanda oficina')
    await page.goto(`/cuentas/${IDS.da}`)
    await expect(page.getByTestId('custodia')).toContainText('No es tuyo: no cuenta en el disponible.')
    await page.goto('/tandas')
    await expect(page.getByRole('link', { name: 'Tanda oficina' })).toContainText('entregadas 0 de 3')
    await expect(page.getByRole('link', { name: 'Tanda oficina' })).toContainText('Ronda 1')
  })
})

/** Ronda 1 vencida (1 dic): Juan no aportó; Ana y Beto sí. Hoy es 14 dic. */
const withShortfall = (extra: Record<string, unknown> = {}) => detail({
  custody: 2000,
  members: [
    member(MJ, 'Juan', { counterparty_id: 'cp', expected_to_date: 1000, due_now: 1000, shortfall: 1000 }),
    member(MA, 'Ana', { owner_id: IDS.ownerA, member_id: IDS.memberA, is_me: true, is_admin: true, contributed: 1000, tanda_owes: 1000, expected_to_date: 1000 }),
    member(MB, 'Beto', { owner_id: IDS.ownerB, member_id: IDS.memberB, contributed: 1000, tanda_owes: 1000, expected_to_date: 1000 }),
  ],
  rounds: [
    round(1, '2026-12-01', MJ, 'Juan', { received: 2000, shortfall: 1000, cells: [
      { tanda_member_id: MJ, expected: 1000, applied: 0, pending: 1000, is_shortfall: true },
      { tanda_member_id: MA, expected: 1000, applied: 1000, pending: 0, is_shortfall: false },
      { tanda_member_id: MB, expected: 1000, applied: 1000, pending: 0, is_shortfall: false },
    ] }),
    round(2, '2027-01-01', MA, 'Ana'),
    round(3, '2027-02-01', MB, 'Beto'),
  ],
  reconciliation: { expected_to_date: 3000, received: 2000, delivered: 0, shortfall: 1000, custody: 2000, custody_matches: true },
  ...extra,
})

test.describe('Calendario, faltantes y cierre (4B)', () => {
  test('faltante visible por ronda y participante (D42)', async ({ page, mock }) => {
    mock.options.tandaDetail = withShortfall()
    await page.goto(`/tandas/${T1}`)
    await expect(page.getByTestId('faltante-total')).toHaveText('Faltan $1,000.00 de aportaciones de rondas que ya pasaron.')
    await expect(page.getByTestId('faltante')).toHaveText(['Juan: faltan $1,000.00'])
    await expect(page.getByTestId('participante').nth(0)).toContainText('Le falta aportar $1,000.00 de rondas que ya pasaron')
    await expect(page.getByTestId('cuadre')).toContainText('La caja cuadra')
    // Al registrar la aportación de Juan se propone lo que le falta
    await page.getByRole('button', { name: 'Registrar aportación' }).click()
    await expect(page.getByLabel('Importe')).toHaveValue('1000')
  })

  test('cubrir faltante: sale de tu cuenta y te quedan debiendo (E.10)', async ({ page, mock }) => {
    mock.options.tandaDetail = withShortfall()
    mock.options.rpc = { cover_tanda_shortfall: () => created({ id: 'cv', version: 1, owes_you: 1000 }) }
    await page.goto(`/tandas/${T1}`)
    await page.getByRole('button', { name: 'Cubrir faltante' }).click()
    const form = page.getByRole('form', { name: 'Cubrir faltante' })
    // Solo quien tiene algo pendiente, y nunca quien administra
    await expect(form.getByLabel('¿A quién cubres?').locator('option')).toHaveText(['Juan · le faltan $1,000.00'])
    await expect(form.getByLabel('¿De qué cuenta sale?').locator('option')).toHaveText(['Débito Ana', 'Efectivo Ana'])
    await expect(form.getByLabel('Importe')).toHaveValue('1000')
    await expect(form).toContainText('Juan te queda debiendo. No es gasto.')
    await form.getByRole('button', { name: 'Guardar' }).click()
    await expect(page.getByText('Listo: Juan te queda debiendo')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'cover_tanda_shortfall')?.body).toMatchObject({
      p_tanda_id: T1, p_tanda_member_id: MJ, p_amount: '1000.00', p_account_id: IDS.da, p_operation_date: '2026-12-14',
    })
  })

  test('lo cubierto se ve en el participante y en los movimientos', async ({ page, mock }) => {
    mock.options.tandaDetail = detail({
      members: [
        member(MJ, 'Juan', { counterparty_id: 'cp', contributed: 1000, covered: 1000, owes_admin: 1000 }),
        member(MA, 'Ana', { owner_id: IDS.ownerA, member_id: IDS.memberA, is_me: true, is_admin: true }),
        member(MB, 'Beto', { owner_id: IDS.ownerB, member_id: IDS.memberB, covered: 500 }),
      ],
      movements: [{ id: 'cv', type: 'tanda_cover', operation_date: '2026-12-14', amount: 1000, status: 'posted', version: 1, description: null,
        tanda_member_id: MJ, round_no: null, account_id: IDS.da, recorded_by: IDS.memberA, created_at: '2026-12-14T10:00:00Z', can_void: true }],
    })
    await page.goto(`/tandas/${T1}`)
    await expect(page.getByTestId('cubierto').nth(0)).toHaveText('Le cubriste $1,000.00 · te debe $1,000.00')
    await expect(page.getByTestId('cubierto').nth(1)).toHaveText('Le cubriste $500.00 · queda como saldo entre ustedes')
    await expect(page.getByTestId('movimiento-tanda')).toContainText('Faltante cubierto · Juan')
  })

  test('entrega en partes: se propone lo que falta de la bolsa', async ({ page, mock }) => {
    mock.options.tandaDetail = detail({
      rounds: [
        round(1, '2026-12-01', MJ, 'Juan', { delivered: 2000, remaining: 1000, status: 'partial',
          payouts: [{ transaction_id: 'p', amount: 2000, operation_date: '2026-12-03' }] }),
        round(2, '2027-01-01', MA, 'Ana'),
        round(3, '2027-02-01', MB, 'Beto'),
      ],
    })
    mock.options.rpc = { record_tanda_payout: () => created({ id: 'p2', version: 1 }) }
    await page.goto(`/tandas/${T1}`)
    await expect(page.getByTestId('ronda').nth(0)).toContainText('Entregado $2,000.00 de $3,000.00')
    await expect(page.getByTestId('ronda').nth(0)).toContainText('faltan $1,000.00')
    // Una ronda con entrega ya no se intercambia
    await page.getByRole('button', { name: 'Cambiar turnos' }).click()
    await expect(page.getByLabel('Esta ronda', { exact: true }).locator('option')).toHaveCount(2)
    await page.getByRole('button', { name: 'Cancelar' }).click()
    await page.getByRole('button', { name: 'Entregar turno' }).click()
    await expect(page.getByLabel('Importe entregado')).toHaveValue('1000')
    await page.getByRole('button', { name: 'Guardar entrega' }).click()
    await expect(page.getByText('Entrega registrada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'record_tanda_payout')?.body).toMatchObject({ p_round_no: 1, p_amount: '1000.00' })
  })

  test('cerrar: dice qué falta; si todo cuadra, se cierra', async ({ page, mock }) => {
    let closed = false
    mock.options.tandaDetail = () => closed
      ? detail({ status: 'closed', version: 8, custody: 0, close_issues: [] })
      : detail({
        version: 7,
        close_issues: [
          { code: 'round', round_no: 3, missing: 3000 },
          { code: 'custody', amount: 500 },
          { code: 'member', tanda_member_id: MJ, name: 'Juan', tanda_owes: -500 },
        ],
      })
    await page.goto(`/tandas/${T1}`)
    await page.getByRole('button', { name: 'Cerrar tanda' }).click()
    await expect(page.getByTestId('pendiente-cierre').locator('li')).toHaveText([
      'Ronda 3 (Beto): faltan $3,000.00 por entregar',
      'En la caja quedan $500.00',
      'Juan le debe a la tanda $500.00',
    ])
    await expect(page.getByRole('button', { name: 'Sí, cerrar' })).toHaveCount(0)
    await page.getByRole('button', { name: 'Entendido' }).click()

    mock.options.tandaDetail = () => closed
      ? detail({ status: 'closed', version: 8, custody: 0, close_issues: [] })
      : detail({ version: 7, custody: 0, close_issues: [], can_close: true })
    mock.options.rpc = { close_tanda: () => { closed = true; return created({ id: T1, version: 8, status: 'closed' }) } }
    await page.reload()
    await page.getByRole('button', { name: 'Cerrar tanda' }).click()
    await page.getByRole('button', { name: 'Sí, cerrar' }).click()
    await expect(page.getByText('Tanda cerrada', { exact: true })).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'close_tanda')?.body).toMatchObject({ p_tanda_id: T1, p_expected_version: 7 })
    // En la app la refresca el tiempo real; aquí se vuelve a cargar
    await page.reload()
    await expect(page.getByText('Tanda cerrada: todas las rondas se entregaron')).toBeVisible()
    await expect(page.getByRole('button', { name: 'Registrar aportación' })).toHaveCount(0)
  })

  test('Planeación: aportación, por cobrar y turno llevan a la tanda', async ({ page, mock }) => {
    const base = { ...plannedOccurrences[0]!, item_id: T1, due_date: '2026-12-20', fortnight_start: '2026-12-16', account_id: null,
      category_id: null, expected_amount: 1000, pending_amount: 1000, is_overdue: false, item_version: 1 }
    const contribution = { ...base, title: 'Tanda Tanda oficina · ronda 2', purpose: 'tanda_contribution', direction: 'outflow', owner_id: IDS.ownerA }
    const collect = { ...base, title: 'Por cobrar · tanda Tanda oficina · ronda 2', purpose: 'tanda_collect', direction: 'inflow', owner_id: IDS.ownerA,
      expected_amount: 2000, pending_amount: 2000 }
    const turn = { ...base, title: 'Turno de la tanda Tanda oficina · ronda 2', purpose: 'tanda_turn', direction: 'inflow', owner_id: IDS.ownerA,
      expected_amount: 3000, pending_amount: 3000 }
    mock.options.rpc = { planned_occurrences: () => ({ json: [...plannedOccurrences, contribution, collect, turn] }) }
    mock.options.tandaDetail = detail()
    await page.goto('/planeacion')
    const rows = page.getByTestId(`fecha-${T1}-2026-12-20`)
    await expect(rows).toHaveCount(3)
    await expect(rows.filter({ hasText: 'Por cobrar' })).toContainText('lo que deben aportar otros (no es tuyo ni cuenta en tu disponible)')
    await expect(rows.filter({ hasText: 'Turno de la tanda' })).toContainText('te la entregan en tu turno (no cuenta en tu disponible)')
    await expect(rows.filter({ hasText: 'ronda 2' }).filter({ hasText: 'aportación a la tanda' })).toHaveCount(1)
    await expect(page.getByTestId(`fecha-${T1}-2026-12-20`).getByRole('button', { name: 'Ya lo pagué' })).toHaveCount(0)
    await expect(page.getByTestId(`fecha-${T1}-2026-12-20`).getByRole('button', { name: 'Ya llegó' })).toHaveCount(0)
    await rows.getByRole('link', { name: 'Ir a la tanda' }).click()
    await expect(page).toHaveURL(new RegExp(`/tandas/${T1}$`))
  })

  test('lista: faltante y lista para cerrar', async ({ page, mock }) => {
    mock.options.tandasOverview = { ...overview, tandas: [{ ...overview.tandas[0]!, shortfall: 1000 },
      { ...overview.tandas[0]!, id: 'otra', name: 'Tanda corta', shortfall: 0, ready_to_close: true }] }
    await page.goto('/tandas')
    await expect(page.getByRole('link', { name: 'Tanda oficina' })).toContainText('Faltan $1,000.00 de aportaciones')
    await expect(page.getByRole('link', { name: 'Tanda corta' })).toContainText('Todo cuadra: ya puedes cerrarla')
  })
})
