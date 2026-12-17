import { expect, IDS, type Mock, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const TX = '00000000-0000-4000-8000-0000000000b9'
const NEW_TX = '00000000-0000-4000-8000-0000000000b8'
const ADJ = '00000000-0000-4000-8000-0000000000b7'
const REC = '00000000-0000-4000-8000-0000000000b6'

const tx = (extra: Record<string, unknown> = {}) => ({
  id: TX, type: 'expense', operation_date: '2026-12-05', amount: 300, account_id: IDS.da, to_account_id: null,
  category_id: IDS.catSalud, description: 'Farmacia', notes: null, status: 'posted', void_reason: null, voided_at: null,
  recorded_by: IDS.memberA, updated_by: IDS.memberA, recorded_at: '2026-12-05T18:00:00Z', updated_at: '2026-12-05T18:00:00Z',
  version: 1, installment_plan_id: null, replaces_transaction_id: null, ...extra,
})
const entries = [
  { id: 'e1', transaction_id: TX, account_id: IDS.da, category_id: null, owner_id: IDS.ownerA, amount: -300 },
  { id: 'e2', transaction_id: TX, account_id: null, category_id: IDS.catSalud, owner_id: IDS.ownerA, amount: 300 },
]

function conciliatedTx(mock: Mock, extra: Record<string, unknown> = {}) {
  mock.options.transactions = [tx(extra)]
  mock.options.transactionEntries = entries
  mock.options.reconciledUntil = [{ account_id: IDS.da, statement_date: '2026-12-10' }]
}

test.describe('Conciliación (E.13, D10, D33)', () => {
  test('conciliar una cuenta con el saldo del banco', async ({ page, mock }) => {
    mock.options.rpc = { reconcile_account: () => created({ reconciliation_id: REC, version: 1, difference: -50, adjustment_transaction_id: ADJ }) }
    await page.goto(`/cuentas/${IDS.da}`)
    await page.getByRole('button', { name: 'Conciliar con el banco' }).click()
    await expect(page.getByTestId('saldo-app')).toContainText('$10,400.00')
    await page.getByLabel('¿Cuánto dice el banco?').fill('10,350')
    await page.getByRole('button', { name: 'Conciliar', exact: true }).click()
    await expect(page.getByText('Conciliada. Se registró un ajuste de -$50.00')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'reconcile_account')?.body).toMatchObject({
      p_account_id: IDS.da, p_statement_date: '2026-12-14', p_bank_balance: '10350.00', p_notes: null,
    })
  })

  test('aviso si algo cambió en lo conciliado y deshacer la más reciente', async ({ page, mock }) => {
    mock.options.reconciliationOverview = (body) => ({
      account_id: body.p_account_id, kind: 'checking', date: body.p_date, balance_at_date: 10400, reconciled_until: '2026-12-10',
      reconciliations: [{
        id: REC, statement_date: '2026-12-10', bank_balance: 9150, app_balance: 9200, difference: -50, adjustment_transaction_id: ADJ,
        status: 'active', notes: null, reconciled_by: IDS.memberA, created_at: '2026-12-11T00:00:00Z', undone_at: null, version: 1,
        is_latest: true, drift: 450,
      }],
    })
    mock.options.rpc = { undo_reconciliation: () => created({ reconciliation_id: REC, version: 2 }) }
    await page.goto(`/cuentas/${IDS.da}`)
    await expect(page.getByTestId('ultima-conciliacion')).toContainText('Conciliada al')
    await expect(page.getByTestId('ultima-conciliacion')).toContainText('ajuste de -$50.00')
    await expect(page.getByText(/a esa fecha la app difiere \$450.00/)).toBeVisible()
    await page.getByText(/Conciliaciones anteriores/).click()
    await page.getByRole('button', { name: 'Deshacer' }).click()
    await page.getByRole('button', { name: 'Sí, deshacer' }).click()
    await expect(page.getByText('Conciliación deshecha: los movimientos vuelven a ser editables')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'undo_reconciliation')?.body).toMatchObject({ p_reconciliation_id: REC, p_expected_version: 1 })
  })

  test('no permite una fecha ya conciliada', async ({ page, mock }) => {
    mock.options.reconciliationOverview = (body) => ({
      account_id: body.p_account_id, kind: 'checking', date: body.p_date, balance_at_date: 10400, reconciled_until: '2026-12-14', reconciliations: [],
    })
    await page.goto(`/cuentas/${IDS.da}`)
    await page.getByRole('button', { name: 'Conciliar con el banco' }).click()
    await page.getByLabel('¿Cuánto dice el banco?').fill('100')
    await page.getByRole('button', { name: 'Conciliar', exact: true }).click()
    await expect(page.getByText(/Ya está conciliada hasta el/)).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'reconcile_account')).toBe(false)
  })

  test('un movimiento conciliado se anula y reemplaza', async ({ page, mock }) => {
    conciliatedTx(mock)
    mock.options.rpc = { replace_transaction: () => created({ id: NEW_TX, type: 'expense', version: 1, replaced_id: TX, replaced_version: 2 }) }
    await page.goto(`/movimientos/${TX}`)
    await expect(page.getByText('Conciliado: el importe, la fecha y la cuenta ya no se editan.')).toBeVisible()

    // Editar solo deja cambiar descripción, categoría y notas.
    await page.getByRole('button', { name: 'Editar' }).click()
    await expect(page.getByLabel('Importe')).toBeDisabled()
    await expect(page.getByLabel('Fecha')).toBeDisabled()
    await page.getByRole('button', { name: 'Cancelar' }).click()

    await page.getByRole('button', { name: 'Anular y reemplazar' }).click()
    await expect(page.getByLabel('Importe')).toBeEnabled()
    await page.getByLabel('Importe').fill('350')
    await page.getByLabel('Motivo de la corrección (opcional)').fill('Eran 350')
    await page.getByRole('button', { name: 'Anular y reemplazar' }).click()
    await expect(page).toHaveURL(new RegExp(`/movimientos/${NEW_TX}$`))
    expect(mock.calls.find((c) => c.fn === 'replace_transaction')?.body).toMatchObject({
      p_transaction_id: TX, p_expected_version: 1, p_amount: '350.00', p_operation_date: '2026-12-05',
      p_account_id: IDS.da, p_category_id: IDS.catSalud, p_reason: 'Eran 350',
    })
  })

  test('un ajuste por conciliación no se edita ni se anula a mano', async ({ page, mock }) => {
    conciliatedTx(mock, { id: TX, type: 'adjustment', amount: -50, category_id: null, description: 'Ajuste por conciliación' })
    await page.goto(`/movimientos/${TX}`)
    await expect(page.getByText(/Ajuste por conciliación: cuadra la app con el banco/)).toBeVisible()
    await expect(page.getByRole('button', { name: 'Editar' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Anular', exact: true })).toHaveCount(0)
  })
})

test.describe('Historial por cuenta', () => {
  test('muestra quién hizo qué en la cuenta', async ({ page, mock }) => {
    mock.options.accountHistory = [
      { id: 3, table_name: 'account_reconciliations', record_id: REC, action: 'insert', actor_member_id: IDS.memberA,
        occurred_at: '2026-12-11T00:00:00Z', old_values: null, new_values: { account_id: IDS.da, statement_date: '2026-12-10' } },
      { id: 2, table_name: 'transactions', record_id: TX, action: 'insert', actor_member_id: IDS.memberB,
        occurred_at: '2026-12-05T18:00:00Z', old_values: null, new_values: { account_id: IDS.da, type: 'expense', amount: 300, description: 'Farmacia' } },
      { id: 1, table_name: 'accounts', record_id: IDS.da, action: 'insert', actor_member_id: IDS.memberA,
        occurred_at: '2026-12-01T18:00:00Z', old_values: null, new_values: { id: IDS.da } },
    ]
    await page.goto(`/cuentas/${IDS.da}`)
    await page.getByRole('button', { name: /Historial de cambios/ }).click()
    const list = page.getByTestId('historial-cuenta')
    await expect(list.getByText(/concilió al/)).toBeVisible()
    await expect(list.getByText('creó la cuenta')).toBeVisible()
    await expect(list.getByRole('link', { name: /Beto registró «Farmacia» \$300.00/ })).toHaveAttribute('href', `/movimientos/${TX}`)
    expect(mock.calls.find((c) => c.fn === 'account_history')?.body).toMatchObject({ p_account_id: IDS.da })
  })
})

test.describe('Comprobantes (D.6)', () => {
  // PNG de 1×1 píxel
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64')

  test('subir una foto y registrarla', async ({ page, mock }) => {
    mock.options.transactions = [tx()]
    mock.options.transactionEntries = entries
    mock.options.storage = (path, method) =>
      method === 'POST' && path.startsWith(`/storage/v1/object/attachments/${IDS.household}/transactions/`)
        ? { json: { Key: path.replace('/storage/v1/object/', ''), Id: 'obj-1' } }
        : undefined
    mock.options.rpc = { add_attachment: () => created({ id: 'att-1', version: 1, duplicate: false }) }
    await page.goto(`/movimientos/${TX}`)
    await page.getByLabel('Archivo del comprobante').setInputFiles({ name: 'ticket.png', mimeType: 'image/png', buffer: png })
    await expect(page.getByText('Comprobante agregado')).toBeVisible()
    const body = mock.calls.find((c) => c.fn === 'add_attachment')?.body
    expect(body).toMatchObject({ p_transaction_id: TX, p_file_name: 'ticket.png' })
    expect(String(body?.p_storage_path)).toMatch(new RegExp(`^${IDS.household}/transactions/[0-9a-f-]{36}\\.png$`))
    expect(String(body?.p_sha256)).toMatch(/^[0-9a-f]{64}$/)
  })

  test('rechaza tipos de archivo no permitidos sin subir nada', async ({ page, mock }) => {
    mock.options.transactions = [tx()]
    mock.options.transactionEntries = entries
    await page.goto(`/movimientos/${TX}`)
    await page.getByLabel('Archivo del comprobante').setInputFiles({ name: 'notas.txt', mimeType: 'text/plain', buffer: Buffer.from('hola') })
    await expect(page.getByText('Solo fotos (JPG, PNG, WEBP, HEIC) o PDF.')).toBeVisible()
    expect(mock.calls.some((c) => c.fn.startsWith('storage') || c.fn === 'add_attachment')).toBe(false)
  })

  test('ver un comprobante pide un enlace firmado', async ({ page, mock }) => {
    const path = `${IDS.household}/transactions/00000000-0000-4000-8000-0000000000c1.jpg`
    mock.options.transactions = [tx()]
    mock.options.transactionEntries = entries
    mock.options.attachments = [{ id: 'att-1', transaction_id: TX, storage_path: path, file_name: 'ticket.jpg', mime_type: 'image/jpeg',
      size_bytes: 120000, uploaded_by: IDS.memberA, created_at: '2026-12-05T18:00:00Z', version: 1 }]
    mock.options.storage = (p, method) =>
      method === 'POST' && p === `/storage/v1/object/sign/attachments/${path}` ? { json: { signedURL: `/object/sign/attachments/${path}?token=t` } } : undefined
    await page.goto(`/movimientos/${TX}`)
    await expect(page.getByText('ticket.jpg')).toBeVisible()
    await expect(page.getByText('117 KB')).toBeVisible()
    const popup = page.waitForEvent('popup')
    await page.getByRole('button', { name: 'Ver' }).click()
    await (await popup).close()
    expect(mock.calls.some((c) => c.fn === `storage POST /storage/v1/object/sign/attachments/${path}`)).toBe(true)
  })
})

test.describe('Salir del espacio (sección L)', () => {
  test('antes de salir muestra lo pendiente y avisa de la exportación', async ({ page, mock }) => {
    mock.options.ownerTotals = [
      { owner_id: IDS.ownerA, liquid: 12900, savings: 0, debts: 0, receivable: 7000, payable: 0, net_worth: 19900 },
      { owner_id: IDS.ownerC, liquid: 0, savings: 3500, debts: 0, receivable: 0, payable: 0, net_worth: 3500 },
    ]
    await page.goto('/espacio')
    await page.getByRole('button', { name: 'Salir del espacio' }).click()
    await expect(page.getByText('Te deben $7,000.00.')).toBeVisible()
    await expect(page.getByText('El ahorro común tiene $3,500.00.')).toBeVisible()
    await expect(page.getByText(/podrás descargar durante 90 días/)).toBeVisible()
    expect(mock.calls.some((c) => c.fn === 'leave_household')).toBe(false)
  })

  test('quien salió descarga su exportación', async ({ page, mock }) => {
    mock.options.noMembership = true
    mock.options.rpc = { mark_export_downloaded: () => created({ export_id: 'x1', downloaded_at: '2026-12-14T18:00:00Z' }) }
    mock.options.personalExports = [{
      id: 'x1', reason: 'voluntary', cutoff_at: '2026-12-14T18:00:00Z', expires_at: '2027-03-14T18:00:00Z', downloaded_at: null, purged_at: null,
      data: {
        cutoff_at: '2026-12-14T18:00:00Z', household: { name: 'Casa de prueba' },
        person: { display_name: 'Ana', joined_at: '2026-12-01T00:00:00Z', left_at: '2026-12-14T18:00:00Z' },
        totals: { liquid: 12900, savings: 0, debts: 0, receivable: 7000, payable: 0, net_worth: 19900 },
        shared_totals: { net_worth: 3500 },
        accounts: [{ name: 'Débito Ana', kind: 'checking', natural_balance: 10400 }],
        transactions: [
          { operation_date: '2026-12-05', type: 'expense', status: 'posted', amount: 300, description: 'Farmacia, "la de la esquina"', category: 'Salud', account: 'Débito Ana' },
          { operation_date: '2026-12-06', type: 'owner_contribution', status: 'posted', amount: 1000, account: 'Débito Ana', to_account: 'Cuenta común' },
        ],
        attachments: [],
      },
    }]
    await page.goto('/')
    await expect(page).toHaveURL(/\/crear-espacio$/)
    const card = page.getByTestId('exportacion')
    await expect(card.getByText(/Saliste del espacio/)).toBeVisible()
    const download = page.waitForEvent('download')
    await card.getByRole('button', { name: 'Movimientos (CSV)' }).click()
    const file = await download
    expect(file.suggestedFilename()).toBe('financia-movimientos-2026-12-14.csv')
    const text = (await (await file.createReadStream()).toArray()).join('')
    expect(text).toContain('Fecha,Tipo,Estado,Importe')
    expect(text).toContain('"Farmacia, ""la de la esquina"""')
    await expect.poll(() => mock.calls.some((c) => c.fn === 'mark_export_downloaded')).toBe(true)

    const resumen = page.waitForEvent('download')
    await card.getByRole('button', { name: 'Resumen' }).click()
    const html = (await (await (await resumen).createReadStream()).toArray()).join('')
    expect(html).toContain('Te deben: $7,000.00')
    expect(html).toContain('Ahorro común (de las dos personas): $3,500.00')
  })
})
