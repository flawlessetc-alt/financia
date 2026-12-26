import { expect, test } from './mock'

test.describe('Manual de uso (D58)', () => {
  test('se abre desde Más, muestra los pasos y ofrece el PDF', async ({ page, mock }) => {
    await page.goto('/mas')
    await page.getByRole('link', { name: /Manual de uso/ }).click()
    await expect(page).toHaveURL(/\/manual$/)
    await expect(page.getByRole('heading', { name: 'Empezar: una sola vez' })).toBeVisible()
    await expect(page.getByLabel('Empezar: una sola vez').getByRole('listitem')).toHaveCount(6)
    await expect(page.getByRole('heading', { name: 'Cada semana: el cierre del domingo' })).toBeVisible()
    await expect(page.getByRole('heading', { name: 'Reglas de oro' })).toBeVisible()
    const pdf = page.getByRole('link', { name: 'Descargar el manual en PDF' })
    await expect(pdf).toHaveAttribute('href', '/manual/Manual_FINANCIA.pdf')
    // El manual es texto fijo: no escribe nada.
    expect(mock.calls.some((c) => c.fn !== 'refresh_notifications' && c.body.p_request_id)).toBe(false)
  })
})
