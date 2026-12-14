/**
 * Dinero en la interfaz. Regla del proyecto: el navegador NO hace cuentas con
 * dinero (sumas, restas, repartos); eso vive en PostgreSQL. Aquí solo se
 * valida lo que escribe la persona y se da formato a lo que llega de la base.
 *
 * Los importes viajan como texto ("1234.50") para no pasar por números de
 * punto flotante.
 */

const formatter = new Intl.NumberFormat('es-MX', {
  style: 'currency',
  currency: 'MXN',
  minimumFractionDigits: 2,
  maximumFractionDigits: 2,
})

/** Da formato a un importe que viene de la base (texto o número). */
export function formatMoney(value: string | number | null | undefined): string {
  if (value === null || value === undefined || value === '') return formatter.format(0)
  const n = typeof value === 'number' ? value : Number(value)
  return formatter.format(Number.isFinite(n) ? n : 0)
}

/** Verdadero si el importe que viene de la base es negativo (solo para estilo). */
export function isNegative(value: string | number | null | undefined): boolean {
  return typeof value === 'number' ? value < 0 : typeof value === 'string' && value.trim().startsWith('-')
}

/** Valor absoluto de un importe en texto, sin aritmética: quita el signo. */
export function absText(value: string): string {
  return value.trim().replace(/^-/, '')
}

/**
 * Convierte lo que escribe la persona ("1,234.5", "$ 80", "99,90") en texto
 * normalizado con 2 decimales ("1234.50"). Devuelve null si no es válido.
 * Acepta punto o coma decimal; las comas de miles se ignoran si hay punto.
 */
export function parseAmountInput(raw: string, { allowZero = false } = {}): string | null {
  let text = raw.replace(/[\s$]/g, '')
  if (!text) return null

  if (text.includes('.') && text.includes(',')) {
    text = text.replace(/,/g, '') // 1,234.50
  } else if (text.includes(',')) {
    const parts = text.split(',')
    // "99,90" → decimal; "1,234" o "1,234,567" → miles
    text = parts.length === 2 && parts[1]!.length <= 2 ? `${parts[0]}.${parts[1]}` : parts.join('')
  }

  const match = /^(\d{1,12})(?:\.(\d{0,2}))?$/.exec(text)
  if (!match) return null
  const integer = match[1]!.replace(/^0+(?=\d)/, '')
  const decimals = (match[2] ?? '').padEnd(2, '0')
  const normalized = `${integer}.${decimals}`
  if (!allowZero && /^0\.00$/.test(normalized)) return null
  return normalized
}
