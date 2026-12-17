import { useMutation } from '@tanstack/react-query'
import { useRef } from 'react'
import { AppError, toAppError } from './errors'
import { supabase } from './supabase'

/** Respuesta de toda RPC de escritura: nueva o repetición de una anterior. */
export interface RpcResponse<T> {
  status: 'created' | 'replayed'
  result: T
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

/**
 * Llama una RPC. Ante fallas de red reintenta con LOS MISMOS argumentos
 * (incluido p_request_id): la base devuelve el resultado original en vez de
 * repetir la operación.
 */
export async function callRpc<T>(fn: string, args: Record<string, unknown>, retries = 2): Promise<RpcResponse<T>> {
  for (let attempt = 0; ; attempt++) {
    let error: unknown
    let data: unknown
    try {
      const response = await supabase.rpc(fn, args)
      data = response.data
      error = response.error
    } catch (thrown) {
      error = thrown
    }
    if (!error) return data as RpcResponse<T>

    const appError = toAppError(error)
    if (appError.code === 'network' && attempt < retries) {
      await sleep(600 * 2 ** attempt)
      continue
    }
    throw appError
  }
}

const PENDING_PREFIX = 'financia:sin-respuesta:'

interface Pending {
  id: string
  /** Contenido enviado (sin p_request_id), para reconocer un reintento. */
  args: string
  /** true si viene de sessionStorage (la página se recargó). */
  restored?: boolean
}

function readPending(fn: string): Pending | null {
  try {
    const raw = sessionStorage.getItem(PENDING_PREFIX + fn)
    if (!raw) return null
    const parsed = JSON.parse(raw) as Pending
    return parsed && typeof parsed.id === 'string' && typeof parsed.args === 'string' ? { ...parsed, restored: true } : null
  } catch {
    return null
  }
}

function writePending(fn: string, pending: Pending | null) {
  try {
    if (pending) sessionStorage.setItem(PENDING_PREFIX + fn, JSON.stringify({ id: pending.id, args: pending.args }))
    else sessionStorage.removeItem(PENDING_PREFIX + fn)
  } catch {
    /* almacenamiento no disponible: queda solo en memoria */
  }
}

/**
 * Operación idempotente para formularios (I.4).
 * - Mientras el contenido no cambie, un reintento usa el MISMO p_request_id:
 *   la base devuelve el resultado original en vez de repetir la operación.
 * - Si el envío anterior se quedó sin respuesta y la persona cambió el
 *   formulario, antes de enviar se consulta si el anterior sí se aplicó; si
 *   se aplicó, se devuelve ese resultado y no se crea un duplicado.
 * - P5: el envío sin respuesta se guarda en sessionStorage. Tras recargar la
 *   página solo se reutiliza si el contenido es idéntico.
 */
export function useOperation<TArgs extends Record<string, unknown>, TResult>(fn: string) {
  const unanswered = useRef<Pending | null>(readPending(fn))
  const setUnanswered = (value: Pending | null) => {
    unanswered.current = value
    writePending(fn, value)
  }

  return useMutation<RpcResponse<TResult>, AppError, TArgs>({
    mutationFn: async (args) => {
      const key = JSON.stringify(args)
      const pending = unanswered.current
      let requestId: string

      if (pending && pending.args === key) {
        requestId = pending.id
      } else {
        if (pending && !pending.restored) {
          const previous = await callRpc<TResult | null>('get_operation_result', { p_request_id: pending.id }, 1)
            .catch(() => null)
          if (previous && (previous as unknown) !== null) {
            setUnanswered(null)
            return previous as RpcResponse<TResult>
          }
        }
        requestId = crypto.randomUUID()
      }

      setUnanswered({ id: requestId, args: key })
      try {
        const response = await callRpc<TResult>(fn, { p_request_id: requestId, ...args })
        setUnanswered(null)
        return response
      } catch (error) {
        const appError = toAppError(error)
        if (appError.code !== 'network') setUnanswered(null)
        throw appError
      }
    },
  })
}
