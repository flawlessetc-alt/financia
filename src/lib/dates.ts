/** Fechas de operación: día calendario en hora de México (YYYY-MM-DD). */

const ymd = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'America/Mexico_City',
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
})

/** Hoy en México, como YYYY-MM-DD. */
export function todayMx(now: Date = new Date()): string {
  return ymd.format(now)
}

const longDate = new Intl.DateTimeFormat('es-MX', { timeZone: 'UTC', weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' })
const monthYear = new Intl.DateTimeFormat('es-MX', { timeZone: 'UTC', month: 'long', year: 'numeric' })

/** "vie, 12 dic 2026" para una fecha YYYY-MM-DD (sin cambiar de día por zona horaria). */
export function formatDay(date: string): string {
  return longDate.format(new Date(`${date}T00:00:00Z`))
}

/** "diciembre de 2026" para el primer día de un mes YYYY-MM-01. */
export function formatMonth(date: string): string {
  return monthYear.format(new Date(`${date}T00:00:00Z`))
}

const shortDate = new Intl.DateTimeFormat('es-MX', { timeZone: 'UTC', weekday: 'short', day: 'numeric', month: 'short' })
const monthOnly = new Intl.DateTimeFormat('es-MX', { timeZone: 'UTC', month: 'long' })

/** "vie, 15 ene" (sin año) para listas de próximos pagos. */
export function formatShortDay(date: string): string {
  return shortDate.format(new Date(`${date}T00:00:00Z`))
}

/** Suma días a una fecha YYYY-MM-DD (calendario, sin zona horaria). */
export function addDays(date: string, days: number): string {
  const d = new Date(`${date}T00:00:00Z`)
  d.setUTCDate(d.getUTCDate() + days)
  return d.toISOString().slice(0, 10)
}

/** Inicio de la quincena (día 1 o 16) de una fecha YYYY-MM-DD. */
export function fortnightStart(date: string): string {
  return `${date.slice(0, 8)}${Number(date.slice(8, 10)) <= 15 ? '01' : '16'}`
}

/** "1 al 15 de enero" o "16 al 31 de enero" para el inicio de una quincena. */
export function formatFortnight(start: string): string {
  const d = new Date(`${start}T00:00:00Z`)
  const month = monthOnly.format(d)
  if (d.getUTCDate() === 1) return `1 al 15 de ${month}`
  const last = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate()
  return `16 al ${last} de ${month}`
}
