import { expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })

const RENTA = '00000000-0000-4000-8000-000000000aa1'
const INTERNET = '00000000-0000-4000-8000-000000000aa2'
const CK = '00000000-0000-4000-8000-000000000ab1'

// CASO 10 (fase7b_pruebas.sql): semana del 14 al 20 de dic de 2026, vista de Ana.
const caso10 = (extra: Record<string, unknown> = {}) => ({
  view: 'member', owner_id: IDS.ownerA, week_start: '2026-12-14', week_end: '2026-12-20', as_of: '2026-12-21', is_closed: true,
  income: 10000, expense: 4850, net: 5150,
  income_by_category: [{ category_id: IDS.catSueldo, name: 'Sueldo', amount: 10000, count: 1 }],
  expense_by_category: [
    { category_id: 'c1', name: 'Vivienda', amount: 4000, count: 1 },
    { category_id: 'c2', name: 'Súper y despensa', amount: 850, count: 1 },
  ],
  commitments: {
    total: 3, covered: 2, skipped: 0, pending_amount: 600,
    items: [
      { kind: 'scheduled', source_id: IDS.itemSueldo, title: 'Sueldo', owner_id: IDS.ownerA, due_date: '2026-12-15', direction: 'inflow',
        expected: 10000, confirmed: 10000, pending: 0, status: 'confirmed', difference: 0 },
      { kind: 'scheduled', source_id: RENTA, title: 'Renta', owner_id: IDS.ownerA, due_date: '2026-12-15', direction: 'outflow',
        expected: 4000, confirmed: 4000, pending: 0, status: 'confirmed', difference: 0 },
      { kind: 'scheduled', source_id: INTERNET, title: 'Internet', owner_id: IDS.ownerA, due_date: '2026-12-18', direction: 'outflow',
        expected: 600, confirmed: 0, pending: 600, status: 'pending', difference: null },
    ],
  },
  unplanned: { amount: 850, items: [{ transaction_id: 't1', date: '2026-12-14', category: 'Súper y despensa', description: 'Visita al súper', amount: 850 }] },
  available: 8800,
  next_14_days: { total: 600, items: [{ title: 'Internet', due_date: '2026-12-18', amount: 600, overdue: true }] },
  shared_savings: { contributed: 0, withdrawn: 0, by_owner: [] },
  goals: [],
  groceries: { amount: 850, count: 1 },
  current_week_start: '2026-12-21', can_review: true, checkins: [],
  ...extra,
})

test.describe('Cierre semanal (7B)', () => {
  test('Caso 10: describe la semana sin calificar y se navega entre semanas', async ({ page, mock }) => {
    mock.options.rpc = { weekly_review: () => ({ json: caso10() }) }
    await page.goto('/cierre')
    await expect(page.getByTestId('resumen')).toHaveText(
      'Esta semana entraron $10,000.00 y salieron $4,850.00. Quedó pendiente Internet ($600.00).')
    const programado = page.getByLabel('Lo programado')
    await expect(programado.getByText('Cubiertos 2 de 3.')).toBeVisible()
    await expect(programado.getByText(/Renta/).locator('..')).toContainText('Igual a lo planeado')
    await expect(programado).toContainText('Pendiente')
    await expect(page.getByLabel('Lo que no estaba planeado')).toContainText('$850.00')
    await expect(page.getByLabel('Hoy')).toContainText('Venció el')
    await expect(page.getByLabel('Súper de la semana')).toContainText('$850.00 en 1 gasto')
    await expect(page.getByText(/de más|de menos|gastaste/i)).toHaveCount(0)
    expect(mock.calls.find((c) => c.fn === 'weekly_review')?.body).toMatchObject({
      p_household_id: IDS.household, p_view: 'member', p_owner_id: IDS.ownerA, p_week_start: null,
    })
    await page.getByRole('button', { name: 'Semana anterior' }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'weekly_review').at(-1)?.body).toMatchObject({ p_week_start: '2026-12-07' })
    await expect(page).toHaveURL(/semana=2026-12-07/)
  })

  test('Juntos: marcar como revisada con nota', async ({ page, mock }) => {
    mock.options.rpc = {
      weekly_review: (body) => ({ json: caso10({ view: body.p_view, owner_id: body.p_owner_id }) }),
      mark_week_reviewed: () => created({ id: CK, version: 1 }),
    }
    await page.goto('/cierre?vista=joint&semana=2026-12-14')
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'weekly_review').at(-1)?.body).toMatchObject({
      p_view: 'joint', p_owner_id: null, p_week_start: '2026-12-14',
    })
    const form = page.getByRole('form', { name: 'Marcar como revisada' })
    await form.getByLabel('Nota (opcional)').fill('Falta pagar Internet')
    await form.getByRole('button', { name: 'Marcar como revisada' }).click()
    await expect(page.getByText('Semana marcada como revisada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'mark_week_reviewed')?.body).toMatchObject({
      p_household_id: IDS.household, p_view: 'joint', p_owner_id: null, p_week_start: '2026-12-14', p_note: 'Falta pagar Internet',
    })
  })

  test('las cifras guardadas al revisar se ven igual después', async ({ page, mock }) => {
    const mine = { id: CK, version: 1, member_id: IDS.memberA, member_name: 'Ana', view: 'member', owner_id: IDS.ownerA,
      week_start: '2026-12-14', note: 'Todo en orden', reviewed_at: '2026-12-21T02:00:00Z', mine: true }
    const other = { ...mine, id: 'x', member_id: IDS.memberB, member_name: 'Beto', note: null, mine: false }
    mock.options.rpc = {
      // Hoy ya incluye un taxi de 150 que se anotó después de revisar.
      weekly_review: () => ({ json: caso10({ expense: 5000, checkins: [mine, other] }) }),
      weekly_checkin: () => ({ json: { ...mine, snapshot: caso10() } }),
    }
    await page.goto('/cierre')
    const reviewed = page.getByLabel('Revisión de la semana')
    await expect(reviewed.getByTestId('revision')).toHaveCount(2)
    await expect(reviewed).toContainText('La revisaste el')
    await expect(reviewed).toContainText('“Todo en orden”')
    await expect(reviewed.getByRole('button', { name: 'Actualizar revisión' })).toBeVisible()
    await expect(page.getByTestId('resumen').first()).toContainText('salieron $5,000.00')
    await reviewed.getByRole('button', { name: 'Ver las cifras de cuando la revisaste' }).click()
    const saved = page.getByLabel('Cifras guardadas')
    await expect(saved.getByTestId('resumen')).toContainText('salieron $4,850.00')
    expect(mock.calls.find((c) => c.fn === 'weekly_checkin')?.body).toMatchObject({ p_checkin_id: CK })
  })
})
