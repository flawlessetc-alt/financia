import { expect, IDS, test } from './mock'

// Respuestas de fase7c_pruebas.sql (hoy = 21 dic 2026). La base las redacta;
// la pantalla solo las muestra.
const answer = (question: string, lines: string[], extra: Record<string, unknown> = {}) => ({
  json: {
    question, view: 'member', as_of: '2026-12-21', lines, figures: [], link: '/', link_label: 'Ver en Inicio',
    insufficient: false, sources: [], ...extra,
  },
})

test.describe('Pregúntale a FINANCIA (7C)', () => {
  test('preguntas guiadas: disponible y Juntos, sin escribir nada', async ({ page, mock }) => {
    mock.options.rpc = {
      assistant_answer: (body) => (body.p_params as { view: string }).view === 'joint'
        ? answer('disponible', ['Tienen disponible $15,250.00 hasta el 31 de diciembre (fin de mes).'], { view: 'joint' })
        : answer('disponible', [
          'Tienes disponible $11,250.00 hasta el 31 de diciembre (tu próximo ingreso).',
          'Es lo que hay en las cuentas ($18,850.00) menos lo apartado ($3,000.00) y lo comprometido hasta esa fecha ($4,600.00).',
        ]),
    }
    await page.goto('/preguntar')
    await expect(page.getByText('No usa inteligencia artificial')).toBeVisible()
    await page.getByRole('button', { name: '¿Cuánto dinero tengo disponible?' }).click()
    const respuesta = page.getByTestId('respuesta')
    await expect(respuesta).toContainText('Tienes disponible $11,250.00 hasta el 31 de diciembre (tu próximo ingreso).')
    await expect(page.getByRole('link', { name: 'Ver en Inicio' })).toHaveAttribute('href', '/')
    expect(mock.calls.find((c) => c.fn === 'assistant_answer')?.body).toMatchObject({
      p_household_id: IDS.household, p_question: 'disponible', p_params: { view: 'member' },
    })
    await page.getByRole('radio', { name: 'Juntos' }).click()
    await expect(respuesta).toContainText('Tienen disponible $15,250.00')
    await expect(page).toHaveURL(/p=disponible/)
    // Preguntar no escribe: ninguna llamada con p_request_id salvo los avisos del día (7A).
    expect(mock.calls.some((c) => c.fn !== 'refresh_notifications' && c.body.p_request_id)).toBe(false)
  })

  test('buscar por palabras y preguntar por una compra', async ({ page, mock }) => {
    mock.options.rpc = {
      assistant_answer: () => answer('comprar', [
        'Si compras algo de $1,500.00 hoy y lo pagas de contado, tu saldo más bajo en los próximos 12 meses sería $2,500.00, el 21 de diciembre.',
        'Quedarías por debajo de tu colchón de $3,000.00.',
      ], { link: '/simulador', link_label: 'Abrir el simulador' }),
    }
    await page.goto('/preguntar')
    await page.getByLabel('Buscar una pregunta').fill('deudas')
    await expect(page.getByRole('button', { name: '¿Qué deudas debería revisar primero?' })).toBeVisible()
    await expect(page.getByRole('button', { name: '¿Cuánto hemos ahorrado?' })).toHaveCount(0)
    await page.getByLabel('Buscar una pregunta').fill('xyz')
    await expect(page.getByText('No encontré esa pregunta.')).toBeVisible()
    await page.getByLabel('Buscar una pregunta').fill('compra')
    await page.getByRole('button', { name: '¿Puedo comprar algo?' }).click()
    const form = page.getByRole('form', { name: 'Importe de la compra' })
    await form.getByLabel('¿De cuánto es la compra?').fill('0')
    await form.getByRole('button', { name: 'Preguntar' }).click()
    await expect(form.getByText('Escribe un importe mayor a cero')).toBeVisible()
    expect(mock.calls.filter((c) => c.fn === 'assistant_answer')).toHaveLength(0)
    await form.getByLabel('¿De cuánto es la compra?').fill('$1,500')
    await form.getByRole('button', { name: 'Preguntar' }).click()
    await expect(page.getByTestId('respuesta')).toContainText('Quedarías por debajo de tu colchón de $3,000.00.')
    await expect(page.getByText('Solo es una estimación: nada se registra.')).toBeVisible()
    expect(mock.calls.find((c) => c.fn === 'assistant_answer')?.body).toMatchObject({
      p_question: 'comprar', p_params: { view: 'member', amount: '1500' },
    })
  })

  test('sin información suficiente y reparto sin inventar', async ({ page, mock }) => {
    mock.options.rpc = {
      assistant_answer: (body) => body.p_question === 'ahorrado'
        ? answer('ahorrado', ['Aún no hay cuentas de ahorro común ni metas registradas, así que no hay información suficiente.'],
          { insufficient: true, link: '/ahorro-comun', link_label: 'Ver Ahorro común' })
        : answer('corresponde', ['Al ahorro común, desde el inicio:', 'Beto ha aportado $1,000.00 (este mes: $1,000.00).',
          'No hay una regla definida para repartir cuánto le toca aportar a cada quien (es una decisión pendiente), así que no la calculo. Arriba está lo que ha aportado cada persona.']),
    }
    await page.goto('/preguntar?p=ahorrado')
    await expect(page.getByText('No hay información suficiente', { exact: true })).toBeVisible()
    await page.getByRole('button', { name: '¿Cuánto corresponde aportar a cada persona?' }).click()
    await expect(page.getByTestId('respuesta')).toContainText('No hay una regla definida para repartir')
    expect(mock.calls.filter((c) => c.fn === 'assistant_answer').at(-1)?.body).toMatchObject({ p_question: 'corresponde' })
  })
})
