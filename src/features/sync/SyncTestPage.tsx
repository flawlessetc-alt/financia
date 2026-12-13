import { useQuery, useQueryClient } from '@tanstack/react-query'
import { Pencil, Radio, Send } from 'lucide-react'
import { useEffect, useState } from 'react'
import { toast } from 'sonner'
import { householdKeys, useHousehold, useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { toAppError } from '@/lib/errors'
import { useOperation } from '@/lib/rpc'
import { supabase } from '@/lib/supabase'
import { cn, formatDateTime } from '@/lib/utils'

interface ProbeRow {
  id: string
  message: string
  version: number
  updated_at: string
  updated_by_member: string
}

interface MemberName {
  id: string
  profiles: { display_name: string } | null
}

interface ConflictInfo {
  probeId: string
  mine: string
  currentVersion: number
  currentMessage: string
}

/**
 * Prueba obligatoria de dos usuarios (Fase 1). Solo mensajes de prueba,
 * nunca datos financieros.
 */
export function SyncTestPage() {
  const membership = useMembership()
  const { lastEvent, syncStatus } = useHousehold()
  const queryClient = useQueryClient()
  const [message, setMessage] = useState('')
  const [editing, setEditing] = useState<{ id: string; text: string; version: number } | null>(null)
  const [conflict, setConflict] = useState<ConflictInfo | null>(null)
  const [highlight, setHighlight] = useState<string | null>(null)

  const probes = useQuery({
    queryKey: householdKeys.probes(membership.householdId),
    queryFn: async () => {
      const { data, error } = await supabase
        .from('sync_probes')
        .select('id, message, version, updated_at, updated_by_member')
        .eq('household_id', membership.householdId)
        .order('created_at', { ascending: false })
        .limit(20)
      if (error) throw toAppError(error)
      return data as ProbeRow[]
    },
  })

  const names = useQuery({
    queryKey: householdKeys.members(membership.householdId).concat('names'),
    queryFn: async () => {
      const { data, error } = await supabase
        .from('household_members')
        .select('id, profiles(display_name)')
        .eq('household_id', membership.householdId)
      if (error) throw toAppError(error)
      return Object.fromEntries((data as unknown as MemberName[]).map((m) => [m.id, m.profiles?.display_name ?? 'Persona']))
    },
  })

  // Resalta lo que llegó en vivo desde la otra sesión.
  useEffect(() => {
    if (lastEvent?.table !== 'sync_probes') return
    setHighlight(lastEvent.id)
    const timer = setTimeout(() => setHighlight(null), 2500)
    return () => clearTimeout(timer)
  }, [lastEvent])

  const create = useOperation<{ p_household_id: string; p_message: string }, { id: string }>('create_sync_probe')
  const update = useOperation<{ p_probe_id: string; p_expected_version: number; p_message: string }, { version: number }>(
    'update_sync_probe',
  )

  const refresh = () => queryClient.invalidateQueries({ queryKey: householdKeys.probes(membership.householdId) })

  const send = async () => {
    if (!message.trim()) return
    try {
      await create.mutateAsync({ p_household_id: membership.householdId, p_message: message })
      setMessage('')
      toast.success('Mensaje registrado')
      refresh()
    } catch {
      /* se muestra en pantalla */
    }
  }

  const saveEdit = async (id: string, text: string, version: number) => {
    try {
      await update.mutateAsync({ p_probe_id: id, p_expected_version: version, p_message: text })
      setEditing(null)
      setConflict(null)
      toast.success('Cambio guardado')
      refresh()
    } catch (error) {
      const appError = toAppError(error)
      if (appError.code === 'conflict' && appError.detail) {
        const current = JSON.parse(appError.detail) as { current_version: number; current_message: string }
        setConflict({ probeId: id, mine: text, currentVersion: current.current_version, currentMessage: current.current_message })
      }
    }
  }

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold">Prueba de sincronización</h1>
        <p className="text-slate-600">
          Abre FINANCIA en dos dispositivos, uno con cada cuenta. Lo que escriba una persona debe aparecer en la otra sin
          recargar. Solo mensajes de prueba: nunca datos reales.
        </p>
      </div>

      <Card className="space-y-3">
        <div className="flex items-center gap-2 text-sm text-slate-600">
          <Radio className={cn('h-4 w-4', syncStatus === 'synced' ? 'text-emerald-600' : 'text-amber-600')} aria-hidden />
          {syncStatus === 'synced' ? 'Escuchando cambios en vivo' : 'Sin conexión en vivo; se actualizará al reconectar'}
        </div>
        {create.error && <Notice tone="error">{create.error.message}</Notice>}
        <form
          className="flex items-end gap-2"
          onSubmit={(e) => {
            e.preventDefault()
            void send()
          }}
        >
          <div className="flex-1">
            <Field label="Mensaje de prueba" value={message} maxLength={200} onChange={(e) => setMessage(e.target.value)} />
          </div>
          <Button type="submit" size="icon" loading={create.isPending} aria-label="Enviar mensaje">
            {!create.isPending && <Send className="h-5 w-5" aria-hidden />}
          </Button>
        </form>
      </Card>

      {conflict && (
        <Card className="space-y-3 border-amber-300">
          <CardTitle>Alguien más cambió este mensaje</CardTitle>
          <CardText>Para no perder ningún cambio, elige qué hacer:</CardText>
          <div className="grid gap-2 text-sm md:grid-cols-2">
            <div className="rounded-xl bg-slate-100 p-3">
              <p className="font-medium">Versión actual</p>
              <p>{conflict.currentMessage}</p>
            </div>
            <div className="rounded-xl bg-brand-50 p-3">
              <p className="font-medium">Tu cambio</p>
              <p>{conflict.mine}</p>
            </div>
          </div>
          <div className="flex flex-wrap gap-2">
            <Button variant="outline" onClick={() => { setConflict(null); setEditing(null); refresh() }}>
              Usar la versión actual
            </Button>
            <Button onClick={() => saveEdit(conflict.probeId, conflict.mine, conflict.currentVersion)} loading={update.isPending}>
              Aplicar mi cambio sobre la actual
            </Button>
          </div>
        </Card>
      )}

      <Card className="space-y-2">
        <CardTitle>Mensajes</CardTitle>
        {probes.isPending && <CardText>Cargando…</CardText>}
        {probes.data?.length === 0 && <CardText>Todavía no hay mensajes.</CardText>}
        <ul className="divide-y divide-slate-100">
          {probes.data?.map((p) => (
            <li key={p.id} className={cn('rounded-lg px-2 py-3 transition-colors', highlight === p.id && 'bg-emerald-50')}>
              {editing?.id === p.id ? (
                <div className="space-y-2">
                  <Field label="Editar mensaje" value={editing.text} maxLength={200} onChange={(e) => setEditing({ ...editing, text: e.target.value })} />
                  <div className="flex gap-2">
                    <Button size="sm" variant="outline" onClick={() => setEditing(null)}>
                      Cancelar
                    </Button>
                    <Button size="sm" loading={update.isPending} onClick={() => saveEdit(p.id, editing.text, editing.version)}>
                      Guardar
                    </Button>
                  </div>
                </div>
              ) : (
                <div className="flex items-start justify-between gap-3">
                  <div>
                    <p>{p.message}</p>
                    <p className="text-xs text-slate-500">
                      {names.data?.[p.updated_by_member] ?? '…'} · {formatDateTime(p.updated_at)} · versión {p.version}
                      {highlight === p.id && <span className="ml-1 font-medium text-emerald-700">· recibido en vivo</span>}
                    </p>
                  </div>
                  <Button
                    size="sm"
                    variant="ghost"
                    aria-label="Editar mensaje"
                    onClick={() => setEditing({ id: p.id, text: p.message, version: p.version })}
                  >
                    <Pencil className="h-4 w-4" aria-hidden />
                  </Button>
                </div>
              )}
            </li>
          ))}
        </ul>
      </Card>
    </div>
  )
}
