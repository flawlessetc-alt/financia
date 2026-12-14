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
