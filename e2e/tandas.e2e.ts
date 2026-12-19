import { expect, IDS, test } from './mock'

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
  contributed: 0, received: 0, tanda_owes: 0, ...extra,
})

/** Caso 6 después de Op11–Op13: hay 3,000 en la caja, guardados en Débito Ana. */
const detail = (extra: Record<string, unknown> = {}) => ({
  id: T1, version: 1, name: 'Tanda oficina', status: 'active', notes: null, admin_member_id: IDS.memberA, is_admin: true,
  turn_amount: 1000, frequency: 'monthly', first_round_on: '2026-12-01', turns_count: 3, pot: 3000,
  fund_owner_id: 'f', custody_account_id: 'c', held_in_account_id: IDS.da, custody: 3000, as_of: '2026-12-14',
  members: [
    member(MJ, 'Juan', { counterparty_id: 'cp', contributed: 1000, tanda_owes: 1000 }),
    member(MA, 'Ana', { owner_id: IDS.ownerA, member_id: IDS.memberA, is_me: true, contributed: 1000, tanda_owes: 1000 }),
    member(MB, 'Beto', { owner_id: IDS.ownerB, member_id: IDS.memberB, contributed: 1000, tanda_owes: 1000 }),
  ],
  rounds: [
    { round_no: 1, due_on: '2026-12-01', turn_id: 'u1', tanda_member_id: MJ, recipient: 'Juan', payout: null },
    { round_no: 2, due_on: '2027-01-01', turn_id: 'u2', tanda_member_id: MA, recipient: 'Ana', payout: null },
    { round_no: 3, due_on: '2027-02-01', turn_id: 'u3', tanda_member_id: MB, recipient: 'Beto', payout: null },
  ],
  movements: [
    { id: C3, type: 'tanda_contribution', operation_date: '2026-12-02', amount: 1000, status: 'posted', version: 1, description: null,
      tanda_member_id: MB, round_no: null, account_id: IDS.db, recorded_by: IDS.memberB, created_at: '2026-12-02T10:00:00Z', can_void: true },
    { id: C1, type: 'custody_receipt', operation_date: '2026-12-01', amount: 1000, status: 'posted', version: 1, description: null,
      tanda_member_id: MJ, round_no: null, account_id: null, recorded_by: IDS.memberA, created_at: '2026-12-01T10:00:00Z', can_void: true },
  ],
  ...extra,
})

const overview = {
  as_of: '2026-12-14',
  tandas: [{
    id: T1, version: 1, name: 'Tanda oficina', status: 'active', admin_member_id: IDS.memberA, is_admin: true,
    turn_amount: 1000, frequency: 'monthly', first_round_on: '2026-12-01', turns_count: 3, pot: 3000, custody: 3000,
    held_in_account_id: IDS.da, delivered_count: 0, next_round: { round_no: 1, due_on: '2026-12-01', recipient: 'Juan' }, my_member_id: MA,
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
