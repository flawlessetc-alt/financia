import { expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })

const N1 = '00000000-0000-4000-8000-0000000009a1'
const N2 = '00000000-0000-4000-8000-0000000009a2'
const N3 = '00000000-0000-4000-8000-0000000009a3'
const R1 = '00000000-0000-4000-8000-0000000009b1'
const AG = '00000000-0000-4000-8000-0000000009c1'

const notice = (id: string, extra: Record<string, unknown>) => ({
  id, version: 1, kind: 'scheduled', source_type: 'scheduled_item', source_id: IDS.itemInternet, due_date: '2026-12-10',
  title: 'Pago: Internet', amount: 600, link: `/planeacion/${IDS.itemInternet}?confirmar=2026-12-10`, read: false, overdue: true,
  created_at: '2026-12-14T14:00:00Z', ...extra,
})

// Hoy = 14 dic 2026. Internet venció el 10 (sin confirmar); predial hoy; una propuesta de acuerdo ya leída.
const inbox = {
  today: '2026-12-14',
  unread: 2,
  items: [
    notice(N1, {}),
    notice(N2, { kind: 'custom', source_type: 'reminder', source_id: R1, due_date: '2026-12-14', title: 'Pagar predial', amount: null,
      link: '/avisos/recordatorios', overdue: false }),
    notice(N3, { kind: 'agreement', source_type: 'agreement_proposal', source_id: AG, due_date: '2026-12-14',
      title: 'Te toca responder una propuesta: Préstamo', amount: null, link: `/acuerdos/${AG}`, read: true, overdue: false }),
  ],
}

const settings = [
  { kind: 'scheduled', enabled: true, days_before: 1, push: true },
  { kind: 'card', enabled: true, days_before: 1, push: true },
  { kind: 'debt', enabled: true, days_before: 1, push: true },
  { kind: 'agreement', enabled: true, days_before: 1, push: true },
  { kind: 'tanda', enabled: true, days_before: 1, push: true },
  { kind: 'goal', enabled: true, days_before: 1, push: true },
  { kind: 'custom', enabled: true, days_before: 0, push: true },
]

const reminder = {
  id: R1, version: 1, owner_id: IDS.ownerC, title: 'Pagar predial', notes: 'Antes de fin de mes', starts_on: '2026-12-14',
  recurrence: 'monthly', ends_on: null, archived: false, next_date: '2026-12-14', can_manage: true,
}

test.describe('Avisos y recordatorios (7A)', () => {
  test('la campana y la tarjeta de Inicio muestran los avisos; al abrir la app se generan los que falten', async ({ page, mock }) => {
    mock.options.inbox = inbox
    await page.goto('/')
    await expect(page.getByRole('link', { name: 'Avisos: 2 sin leer' })).toBeVisible()
    const card = page.getByLabel('Avisos', { exact: true })
    await expect(card.getByText('Pago: Internet')).toBeVisible()
    await expect(card.getByText(/Venció el/)).toBeVisible()
    await expect(card.getByText('2 sin leer')).toBeVisible()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'refresh_notifications').length).toBe(1)
    expect(mock.calls.find((c) => c.fn === 'refresh_notifications')?.body).toMatchObject({ p_household_id: IDS.household })
  })

  test('"Ver" marca leído y lleva a la confirmación prellenada, sin registrar nada (D57)', async ({ page, mock }) => {
    mock.options.inbox = inbox
    mock.options.rpc = { mark_notifications_read: () => created({ updated: 1 }) }
    await page.goto('/avisos')
    const rows = page.getByTestId('aviso')
    await expect(rows).toHaveCount(3)
    await expect(rows.nth(0)).toContainText('$600.00')
    await expect(rows.nth(1)).toContainText('Hoy')
    await expect(rows.nth(2)).toContainText('Desde hoy')
    await page.getByRole('button', { name: 'Ver Pago: Internet' }).click()
    await expect(page).toHaveURL(new RegExp(`/planeacion/${IDS.itemInternet}\\?confirmar=2026-12-10$`))
    expect(mock.calls.find((c) => c.fn === 'mark_notifications_read')?.body).toMatchObject({ p_household_id: IDS.household, p_ids: [N1] })
    await expect(page.getByLabel('Importe real')).toHaveValue('600')
    await expect(page.getByRole('button', { name: 'Registrar' })).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'confirm_occurrence')).toBe(false)
  })

  test('descartar un aviso y marcar todo como leído', async ({ page, mock }) => {
    mock.options.inbox = inbox
    mock.options.rpc = {
      dismiss_notification: () => created({ id: N2 }),
      mark_notifications_read: () => created({ updated: 2 }),
    }
    await page.goto('/avisos')
    await page.getByRole('button', { name: 'Descartar Pagar predial' }).click()
    await expect(page.getByText('Aviso descartado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'dismiss_notification')?.body).toMatchObject({ p_notification_id: N2 })
    await page.getByRole('button', { name: 'Marcar todo como leído' }).click()
    await expect.poll(() => mock.calls.find((c) => c.fn === 'mark_notifications_read')?.body).toMatchObject({ p_ids: null })
  })

  test('bandeja vacía', async ({ page }) => {
    await page.goto('/avisos')
    await expect(page.getByText('No tienes avisos')).toBeVisible()
    await expect(page.getByRole('link', { name: 'Avisos', exact: true })).toBeVisible()
  })

  test('ajustes: anticipación, apagar un tipo y celular', async ({ page, mock }) => {
    mock.options.rpc = {
      reminder_settings: () => ({ json: settings }),
      update_reminder_setting: () => created({ kind: 'x' }),
      push_devices: () => ({ json: { count: 0, this_device: false } }),
    }
    await page.goto('/avisos/ajustes')
    await expect(page.getByTestId('ajuste')).toHaveCount(7)
    await expect(page.getByLabel('Cuándo avisar: Mis recordatorios')).toHaveValue('0')
    await page.getByLabel('Cuándo avisar: Pagos e ingresos programados').selectOption('3')
    await expect.poll(() => mock.calls.find((c) => c.fn === 'update_reminder_setting')?.body).toMatchObject({
      p_household_id: IDS.household, p_kind: 'scheduled', p_enabled: true, p_days_before: 3, p_push: true,
    })
    await page.getByLabel('Avisar: Tandas', { exact: true }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'update_reminder_setting').at(-1)?.body).toMatchObject({
      p_kind: 'tanda', p_enabled: false, p_days_before: 1,
    })
    await page.getByLabel('Al celular: Acuerdos').click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'update_reminder_setting').at(-1)?.body).toMatchObject({
      p_kind: 'agreement', p_enabled: true, p_push: false,
    })
    // Sin clave pública configurada en esta compilación: se explica y la bandeja sigue funcionando.
    const push = page.getByLabel('Notificaciones del celular')
    await expect(push.getByText('sin importes ni nombres', { exact: false })).toBeVisible()
    await expect(push.getByText('aún no están activadas', { exact: false })).toBeVisible()
  })

  test('recordatorios propios: alta con validación, cambio y archivo', async ({ page, mock }) => {
    mock.options.rpc = {
      financial_reminders: () => ({ json: [reminder] }),
      create_financial_reminder: () => created({ id: 'nuevo', version: 1 }),
      update_financial_reminder: () => created({ id: R1, version: 2 }),
      archive_financial_reminder: () => created({ id: R1, version: 2 }),
    }
    await page.goto('/avisos/recordatorios')
    const row = page.getByTestId('recordatorio')
    await expect(row).toContainText('Pagar predial')
    await expect(row).toContainText('Cada mes')
    await expect(row).toContainText('Ahorro común')

    await page.getByRole('button', { name: 'Nuevo recordatorio' }).click()
    const form = page.getByRole('form', { name: 'Nuevo recordatorio' })
    await form.getByRole('button', { name: 'Guardar recordatorio' }).click()
    await expect(form.getByText('Escribe qué te recordamos.')).toBeVisible()
    await form.getByLabel('Qué te recordamos').fill('Llevar el coche a servicio')
    await form.getByLabel('Fecha').fill('2027-01-10')
    await form.getByLabel('Se repite').selectOption('monthly')
    await form.getByLabel('Hasta (opcional)').fill('2027-01-01')
    await form.getByRole('button', { name: 'Guardar recordatorio' }).click()
    await expect(form.getByText('Debe ser después de la primera fecha.')).toBeVisible()
    await form.getByLabel('Hasta (opcional)').fill('')
    await form.getByRole('button', { name: 'Guardar recordatorio' }).click()
    await expect(page.getByText('Recordatorio guardado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'create_financial_reminder')?.body).toMatchObject({
      p_household_id: IDS.household, p_owner_id: IDS.ownerA, p_title: 'Llevar el coche a servicio', p_notes: null,
      p_starts_on: '2027-01-10', p_recurrence: 'monthly', p_ends_on: null,
    })

    await page.getByRole('button', { name: 'Cambiar Pagar predial' }).click()
    const edit = page.getByRole('form', { name: 'Cambiar Pagar predial' })
    await edit.getByLabel('Qué te recordamos').fill('Pagar predial 2027')
    await edit.getByRole('button', { name: 'Guardar' }).click()
    await expect(page.getByText('Recordatorio actualizado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'update_financial_reminder')?.body).toMatchObject({
      p_reminder_id: R1, p_expected_version: 1, p_title: 'Pagar predial 2027', p_recurrence: 'monthly',
    })

    await page.getByRole('button', { name: 'Archivar Pagar predial' }).click()
    await page.getByRole('button', { name: 'Sí, archivar Pagar predial' }).click()
    await expect(page.getByText('Recordatorio archivado')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'archive_financial_reminder')?.body).toMatchObject({ p_reminder_id: R1, p_expected_version: 1 })
  })
})
