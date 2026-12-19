import { expect, IDS, test } from './mock'

const created = (result: unknown) => ({ json: { status: 'created', result } })
const dbError = (code: string) => ({ status: 400, json: { code: 'P0001', message: code, details: '', hint: null } })

const CAT_ABARROTES = '00000000-0000-4000-8000-0000000006a1'
const CAT_LACTEOS = '00000000-0000-4000-8000-0000000006a2'
const CAT_LIMPIEZA = '00000000-0000-4000-8000-0000000006a3'
const ARROZ = '00000000-0000-4000-8000-0000000006b1'
const HUEVO = '00000000-0000-4000-8000-0000000006b2'
const JABON = '00000000-0000-4000-8000-0000000006b3'
const E1 = '00000000-0000-4000-8000-0000000006c1'
const E2 = '00000000-0000-4000-8000-0000000006c2'

// Cifras de fase6a_pruebas.sql: arroz 1.25 kg (mínimo 1), huevo 6 piezas
// (mínimo 12: hace falta), jabón sin mínimo.
const categories = [
  { id: CAT_ABARROTES, name: 'Abarrotes', version: 1, archived: false },
  { id: CAT_LACTEOS, name: 'Lácteos', version: 1, archived: false },
  { id: CAT_LIMPIEZA, name: 'Limpieza', version: 1, archived: false },
]

const item = (id: string, name: string, category_id: string, unit: string, stock: number, min: number | null, extra = {}) => ({
  id, version: 1, owner_id: IDS.ownerA, category_id, name, unit, min_quantity: min, notes: null, archived: false,
  stock, below_min: min !== null && stock < min, on_list: false, ...extra,
})

const items = [
  item(ARROZ, 'Arroz', CAT_ABARROTES, 'kg', 1.25, 1),
  item(HUEVO, 'Huevo', CAT_LACTEOS, 'piece', 6, 12),
  item(JABON, 'Jabón', CAT_LIMPIEZA, 'piece', 1, null, { on_list: true }),
]

const overview = (extra: Record<string, unknown> = {}) => ({
  owner_id: IDS.ownerA, can_manage: true, categories, items, below_min_count: 1, ...extra,
})

const arrozDetail = {
  ...items[0], can_manage: true, category_name: 'Abarrotes',
  movements: [
    { id: 'm2', kind: 'adjustment', quantity: -1.25, occurred_on: '2026-12-14', note: 'Ajuste de existencia', created_at: '2026-12-14T11:00:00Z', balance: 1.25 },
    { id: 'm1', kind: 'adjustment', quantity: 2.5, occurred_on: '2026-12-14', note: 'Existencia inicial', created_at: '2026-12-14T10:00:00Z', balance: 2.5 },
  ],
}

const list = (extra: Record<string, unknown> = {}) => ({
  owner_id: IDS.ownerA, list_id: 'l1', can_manage: true,
  entries: [
    { id: E1, version: 1, item_id: JABON, text: null, name: 'Jabón', unit: 'piece', quantity: 2, stock: 1, category_id: CAT_LIMPIEZA, status: 'pending', bought_at: null },
    { id: E2, version: 1, item_id: null, text: 'Algo para la fiesta', name: 'Algo para la fiesta', unit: null, quantity: null, stock: null, category_id: null, status: 'pending', bought_at: null },
  ],
  suggestions: [{ item_id: HUEVO, name: 'Huevo', unit: 'piece', stock: 6, min_quantity: 12, missing: 6 }],
  ...extra,
})

test.describe('Despensa (6A)', () => {
  test('la despensa por categoría, con lo que hace falta y búsqueda', async ({ page, mock }) => {
    mock.options.rpc = { pantry_overview: () => ({ json: overview() }) }
    await page.goto('/mas')
    await page.getByRole('link', { name: /Despensa/ }).click()
    await expect(page).toHaveURL(/\/despensa$/)
    await expect(page.getByText('Hace falta 1 producto')).toBeVisible()
    await expect(page.getByRole('heading', { name: 'Abarrotes' })).toBeVisible()
    const rows = page.getByTestId('producto')
    await expect(rows).toHaveCount(3)
    await expect(rows.filter({ hasText: 'Arroz' })).toContainText('Hay 1.25 kg · mínimo 1 kg')
    await expect(rows.filter({ hasText: 'Huevo' })).toContainText('Hace falta')
    await expect(rows.filter({ hasText: 'Jabón' })).toContainText('En la lista')
    await page.getByLabel('Buscar producto').fill('arr')
    await expect(rows).toHaveCount(1)
    await expect(page.getByRole('heading', { name: 'Lácteos' })).toHaveCount(0)
    const body = mock.calls.find((c) => c.fn === 'pantry_overview')?.body
    expect(body).toEqual({ p_household_id: IDS.household, p_owner_id: IDS.ownerA })
  })

  test('agregar un producto: valida y manda las cantidades como texto', async ({ page, mock }) => {
    mock.options.rpc = {
      pantry_overview: () => ({ json: overview() }),
      create_pantry_item: () => created({ id: ARROZ, version: 1 }),
      pantry_item_detail: () => ({ json: arrozDetail }),
    }
    await page.goto('/despensa/nuevo')
    await page.getByRole('button', { name: 'Guardar producto' }).click()
    await expect(page.getByText('Escribe el nombre.')).toBeVisible()
    await expect(page.getByText('Elige una categoría.')).toBeVisible()
    await page.getByLabel('Nombre').fill('Arroz')
    await page.getByLabel('Categoría').selectOption({ label: 'Abarrotes' })
    await page.getByLabel('Unidad').selectOption('kg')
    await page.getByLabel('¿Cuánto tienes ahora?').fill('2.5555')
    await page.getByRole('button', { name: 'Guardar producto' }).click()
    await expect(page.getByText('Escribe una cantidad, con hasta 3 decimales.')).toBeVisible()
    await page.getByLabel('¿Cuánto tienes ahora?').fill('2,5')
    await page.getByLabel('Mínimo (opcional)').fill('1')
    await page.getByRole('button', { name: 'Guardar producto' }).click()
    await expect(page).toHaveURL(new RegExp(`/despensa/${ARROZ}$`))
    expect(mock.calls.find((c) => c.fn === 'create_pantry_item')?.body).toMatchObject({
      p_household_id: IDS.household, p_owner_id: IDS.ownerA, p_name: 'Arroz', p_category_id: CAT_ABARROTES,
      p_unit: 'kg', p_min_quantity: '1', p_initial_quantity: '2.5', p_notes: null,
    })
  })

  test('detalle: "Tengo…" corrige la existencia y el historial muestra cómo quedó', async ({ page, mock }) => {
    mock.options.rpc = {
      pantry_item_detail: () => ({ json: arrozDetail }),
      set_pantry_quantity: () => created({ id: ARROZ, stock: 0.5, adjusted: -0.75 }),
      add_to_shopping_list: () => created({ id: E1, list_id: 'l1' }),
    }
    await page.goto(`/despensa/${ARROZ}`)
    await expect(page.getByTestId('existencia')).toHaveText('1.25 kg')
    const moves = page.getByTestId('movimiento')
    await expect(moves).toHaveCount(2)
    await expect(moves.first()).toContainText('−1.25 kg')
    await expect(moves.first()).toContainText('quedó 1.25 kg')
    await expect(moves.last()).toContainText('Existencia inicial')
    await page.getByLabel('Tengo (kg)').fill('0.5')
    await page.getByRole('button', { name: 'Guardar existencia' }).click()
    await expect(page.getByText('Existencia corregida')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'set_pantry_quantity')?.body).toMatchObject({ p_item_id: ARROZ, p_quantity: '0.5', p_note: null })
    await page.getByLabel('Cuánto comprar (kg, opcional)').fill('2')
    await page.getByRole('button', { name: 'Agregar a la lista' }).click()
    await expect(page.getByText('Agregado a la lista de compras')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'add_to_shopping_list')?.body).toMatchObject({
      p_owner_id: IDS.ownerA, p_item_id: ARROZ, p_text: null, p_quantity: '2',
    })
  })

  test('lista de compras: sugerencias, marcar, quitar y texto libre', async ({ page, mock }) => {
    mock.options.rpc = {
      shopping_list: () => ({ json: list() }),
      pantry_overview: () => ({ json: overview() }),
      add_to_shopping_list: () => created({ id: 'nuevo', list_id: 'l1' }),
      update_shopping_list_item: () => created({ id: E1, version: 2 }),
      remove_shopping_list_item: () => created({ id: E2 }),
    }
    await page.goto('/despensa/lista')
    const suggestion = page.getByTestId('sugerencia')
    await expect(suggestion).toContainText('Hay 6 piezas de 12 piezas · faltan 6 piezas')
    await page.getByRole('button', { name: 'Agregar Huevo' }).click()
    await expect(page.getByText('Agregado a la lista').first()).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'add_to_shopping_list')?.body).toMatchObject({ p_item_id: HUEVO, p_quantity: '6', p_text: null })

    await expect(page.getByTestId('renglon')).toHaveCount(2)
    await page.getByLabel('Comprado: Jabón').click()
    await expect.poll(() => mock.calls.find((c) => c.fn === 'update_shopping_list_item')?.body).toMatchObject({
      p_entry_id: E1, p_expected_version: 1, p_quantity: 2, p_bought: true,
    })
    await page.getByRole('button', { name: 'Quitar Algo para la fiesta' }).click()
    await expect(page.getByText('Quitado de la lista')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'remove_shopping_list_item')?.body).toMatchObject({ p_entry_id: E2 })

    const form = page.getByRole('form', { name: 'Agregar a la lista' })
    await form.getByRole('button', { name: 'Agregar' }).click()
    await expect(page.getByText('Elige un producto o "Otra cosa".')).toBeVisible()
    await form.getByLabel('Qué', { exact: true }).selectOption({ label: 'Otra cosa (escribirla)' })
    await form.getByLabel('Qué hay que comprar').fill('Velas')
    await form.getByRole('button', { name: 'Agregar' }).click()
    await expect.poll(() => mock.calls.filter((c) => c.fn === 'add_to_shopping_list').at(-1)?.body).toMatchObject({
      p_item_id: null, p_text: 'Velas', p_quantity: null,
    })
  })

  test('la despensa de la otra persona se ve pero no se cambia', async ({ page, mock }) => {
    const beto = items.map((i) => ({ ...i, owner_id: IDS.ownerB }))
    mock.options.rpc = {
      pantry_overview: () => ({ json: overview({ owner_id: IDS.ownerB, can_manage: false, items: beto }) }),
      shopping_list: () => ({ json: list({ owner_id: IDS.ownerB, can_manage: false }) }),
    }
    await page.goto('/despensa')
    await page.getByRole('radio', { name: 'Beto' }).click()
    await expect(page).toHaveURL(new RegExp(`/despensa\\?de=${IDS.ownerB}$`))
    await expect(page.getByText('Es la despensa de Beto: puedes verla, pero solo esa persona la cambia.')).toBeVisible()
    await expect(page.getByRole('link', { name: 'Agregar producto' })).toHaveCount(0)
    expect(mock.calls.filter((c) => c.fn === 'pantry_overview').at(-1)?.body).toMatchObject({ p_owner_id: IDS.ownerB })
    await page.getByRole('link', { name: 'Lista de compras' }).first().click()
    await expect(page.getByText('Es la despensa de Beto: puedes verla, pero solo esa persona la cambia.')).toBeVisible()
    await expect(page.getByLabel('Comprado: Jabón')).toBeDisabled()
    await expect(page.getByRole('button', { name: /^Quitar/ })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Agregar Huevo' })).toHaveCount(0)
    await expect(page.getByRole('form', { name: 'Agregar a la lista' })).toHaveCount(0)
  })

  test('categorías: archivar una con productos muestra el motivo', async ({ page, mock }) => {
    mock.options.rpc = {
      pantry_overview: () => ({ json: overview() }),
      update_pantry_category: () => dbError('category_in_use'),
      create_pantry_category: () => created({ id: 'nueva' }),
    }
    await page.goto('/despensa/categorias')
    await expect(page.getByTestId('categoria')).toHaveCount(3)
    await page.getByRole('button', { name: 'Archivar Abarrotes' }).click()
    await expect(page.getByText('Esa categoría tiene productos activos')).toBeVisible()
    await page.getByLabel('Nueva categoría').fill('Panadería')
    await page.getByRole('button', { name: 'Agregar categoría' }).click()
    await expect(page.getByText('Categoría agregada')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'create_pantry_category')?.body).toMatchObject({ p_household_id: IDS.household, p_name: 'Panadería' })
  })
})
