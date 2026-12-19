import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Pregúntale a FINANCIA (7C, parte 1; espejo de
// 20270101120000_fase7c_asistente.sql). La base calcula y redacta; aquí
// solo se muestra. Sin IA y sin enviar datos fuera.
// ---------------------------------------------------------------------

export type QuestionKey =
  | 'disponible' | 'antes_quincena' | 'comprar' | 'deudas' | 'ahorrado' | 'vencen_semana' | 'aportado' | 'corresponde'

export type AssistantView = 'member' | 'joint'

export interface AssistantAnswer {
  question: QuestionKey
  view: AssistantView
  as_of: string
  lines: string[]
  figures: { label: string; amount: number }[]
  link: string
  link_label: string
  insufficient: boolean
  sources: string[]
}

export interface Question {
  key: QuestionKey
  text: string
  /** Palabras extra para la búsqueda. */
  words: string
  /** La respuesta cambia entre "Yo" y "Juntos". */
  byView: boolean
}

export const QUESTIONS: Question[] = [
  { key: 'disponible', text: '¿Cuánto dinero tengo disponible?', words: 'saldo libre gastar', byView: true },
  { key: 'antes_quincena', text: '¿Cuánto debo antes de la siguiente quincena?', words: 'pagar pagos compromisos pendientes', byView: true },
  { key: 'comprar', text: '¿Puedo comprar algo?', words: 'compra gastar simulador alcanza', byView: true },
  { key: 'deudas', text: '¿Qué deudas debería revisar primero?', words: 'prestamos préstamos tarjetas credito crédito', byView: true },
  { key: 'ahorrado', text: '¿Cuánto hemos ahorrado?', words: 'ahorro metas común comun', byView: false },
  { key: 'vencen_semana', text: '¿Qué pagos vencen esta semana?', words: 'vence pagos semana pendientes', byView: true },
  { key: 'aportado', text: '¿Cuánto ha aportado cada persona?', words: 'aportaciones ahorro común comun', byView: false },
  { key: 'corresponde', text: '¿Cuánto corresponde aportar a cada persona?', words: 'reparto toca aportaciones', byView: false },
]

function normalize(text: string): string {
  return text.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase()
}

/** Búsqueda por palabras (sin acentos): cada palabra escrita debe aparecer. */
export function searchQuestions(query: string): Question[] {
  const tokens = normalize(query).split(/[^a-z0-9ñ]+/).filter((t) => t.length > 1)
  if (tokens.length === 0) return QUESTIONS
  return QUESTIONS.filter((q) => {
    const hay = normalize(`${q.text} ${q.words}`)
    return tokens.every((t) => hay.includes(t))
  })
}

/** "$1,500.50" o "1500" → "1500.50"/"1500"; null si no es un importe válido. Solo texto, no suma. */
export function parseAmountText(text: string): string | null {
  const clean = text.replace(/[$,\s]/g, '')
  return /^\d{1,12}(\.\d{1,2})?$/.test(clean) && !/^0+(\.0+)?$/.test(clean) ? clean : null
}

async function run<T>(promise: PromiseLike<{ data: unknown; error: unknown }>): Promise<T> {
  const { data, error } = await promise
  if (error) throw toAppError(error)
  return data as T
}

export function useAssistantAnswer(question: QuestionKey | null, view: AssistantView, amount: string | null) {
  const { householdId } = useMembership()
  const enabled = question !== null && (question !== 'comprar' || amount !== null)
  return useQuery({
    queryKey: [...householdKeys.all(householdId), 'assistant', question, view, amount] as const,
    enabled,
    queryFn: () => run<AssistantAnswer>(supabase.rpc('assistant_answer', {
      p_household_id: householdId,
      p_question: question,
      p_params: question === 'comprar' ? { view, amount } : { view },
    })),
  })
}
