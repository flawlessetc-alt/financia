import { zodResolver } from '@hookform/resolvers/zod'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { Copy, LogOut, UserMinus, UserPlus } from 'lucide-react'
import { useState } from 'react'
import { useForm } from 'react-hook-form'
import { Link, Navigate, useNavigate, useParams } from 'react-router'
import { toast } from 'sonner'
import { z } from 'zod'
import { useAuth } from '@/app/auth'
import { householdKeys, useHousehold, useMembership } from '@/app/household'
import { Button } from '@/components/ui/button'
import { Card, CardText, CardTitle } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { toAppError } from '@/lib/errors'
import { useOperation } from '@/lib/rpc'
import { supabase } from '@/lib/supabase'
import { formatDateTime, randomToken } from '@/lib/utils'
import { absText, formatMoney } from '@/lib/money'
import { useOwnerTotals } from '@/features/finance/data'
import { useLookups } from '@/features/finance/ui'
import { PersonalExportsSection } from './PersonalExports'

// ---------------------------------------------------------------------
// Crear espacio
// ---------------------------------------------------------------------

const createSchema = z.object({ name: z.string().trim().min(1, 'Escribe un nombre.').max(80, 'Máximo 80 caracteres.') })

export function CreateHouseholdPage() {
  const { membership } = useHousehold()
  const queryClient = useQueryClient()
  const create = useOperation<{ p_name: string }, { household_id: string }>('create_household')
  const form = useForm({ resolver: zodResolver(createSchema), defaultValues: { name: '' } })

  if (membership) return <Navigate to="/" replace />

  const onSubmit = form.handleSubmit(async ({ name }) => {
    try {
      await create.mutateAsync({ p_name: name })
      toast.success('Espacio creado')
      await queryClient.invalidateQueries({ queryKey: ['membership'] })
    } catch {
      /* el error se muestra en pantalla */
    }
  })

  return (
    <div className="mx-auto max-w-md space-y-6 px-4 py-10">
      <div>
        <p className="text-3xl font-bold text-brand-700">FINANCIA</p>
        <h1 className="mt-4 text-2xl font-semibold">Crea tu espacio financiero</h1>
        <p className="mt-2 text-slate-600">
          Es el lugar que compartirás con la otra persona. Después podrás invitarla.
        </p>
      </div>
      <Card>
        <form onSubmit={onSubmit} className="space-y-4" noValidate>
          {create.error && <Notice tone="error">{create.error.message}</Notice>}
          <Field label="Nombre del espacio" placeholder="Por ejemplo: Nuestra casa" {...form.register('name')} error={form.formState.errors.name?.message} />
          <Button type="submit" className="w-full" loading={create.isPending}>
            Crear espacio
          </Button>
        </form>
      </Card>
      <Notice>
        ¿Te invitaron a un espacio? Abre el enlace de invitación que te compartieron.
      </Notice>
      <PersonalExportsSection />
      <Button variant="ghost" className="w-full" onClick={() => supabase.auth.signOut()}>
        Cerrar sesión
      </Button>
    </div>
  )
}

// ---------------------------------------------------------------------
// Aceptar invitación
// ---------------------------------------------------------------------

export function AcceptInvitationPage() {
  const { token = '' } = useParams()
  const { session, loading } = useAuth()
  const { membership } = useHousehold()
  const navigate = useNavigate()
  const queryClient = useQueryClient()
  const accept = useOperation<{ p_token: string }, { household_id: string }>('accept_invitation')
  const next = `/invitacion/${token}`

  if (loading) return null

  return (
    <div className="mx-auto max-w-md space-y-6 px-4 py-10">
      <div>
        <p className="text-3xl font-bold text-brand-700">FINANCIA</p>
        <h1 className="mt-4 text-2xl font-semibold">Te invitaron a un espacio financiero</h1>
      </div>
      <Card className="space-y-4">
        {!session ? (
          <>
            <CardText>Para unirte necesitas tu propia cuenta, con el mismo correo al que llegó la invitación.</CardText>
            <Link to={`/registro?next=${encodeURIComponent(next)}`}>
              <Button className="w-full">Crear mi cuenta</Button>
            </Link>
            <Link to={`/entrar?next=${encodeURIComponent(next)}`}>
              <Button variant="outline" className="w-full">
                Ya tengo cuenta
              </Button>
            </Link>
          </>
        ) : membership ? (
          <>
            <Notice>Ya perteneces al espacio «{membership.householdName}».</Notice>
            <Button className="w-full" onClick={() => navigate('/')}>
              Ir al inicio
            </Button>
          </>
        ) : (
          <>
            <CardText>
              Entraste como <strong>{session.user.email}</strong>.
            </CardText>
            {accept.error && <Notice tone="error">{accept.error.message}</Notice>}
            <Button
              className="w-full"
              loading={accept.isPending}
              onClick={() =>
                accept
                  .mutateAsync({ p_token: token })
                  .then(async () => {
                    toast.success('¡Listo! Ya eres parte del espacio.')
                    await queryClient.invalidateQueries({ queryKey: ['membership'] })
                    navigate('/', { replace: true })
                  })
                  .catch(() => undefined)
              }
            >
              Unirme al espacio
            </Button>
          </>
        )}
      </Card>
    </div>
  )
}

// ---------------------------------------------------------------------
// Administrar el espacio
// ---------------------------------------------------------------------

interface MemberRow {
  id: string
  role: 'admin' | 'member'
  status: 'active' | 'left' | 'removed'
  joined_at: string
  left_at: string | null
  user_id: string
  profiles: { display_name: string } | null
}

interface InvitationRow {
  id: string
  invited_email: string
  expires_at: string
}

const inviteSchema = z.object({ email: z.email('Escribe un correo válido.') })

export function HouseholdPage() {
  const membership = useMembership()
  const { session } = useAuth()
  const queryClient = useQueryClient()
  const isAdmin = membership.role === 'admin'
  const [inviteLink, setInviteLink] = useState<string | null>(null)
  const [removing, setRemoving] = useState<MemberRow | null>(null)
  const [confirmName, setConfirmName] = useState('')
  const [confirmLeave, setConfirmLeave] = useState(false)

  const members = useQuery({
    queryKey: householdKeys.members(membership.householdId),
    queryFn: async () => {
      const { data, error } = await supabase
        .from('household_members')
        .select('id, role, status, joined_at, left_at, user_id, profiles(display_name)')
        .eq('household_id', membership.householdId)
        .order('joined_at')
      if (error) throw toAppError(error)
      return data as unknown as MemberRow[]
    },
  })

  const invitations = useQuery({
    queryKey: householdKeys.invitations(membership.householdId),
    enabled: isAdmin,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('household_invitations')
        .select('id, invited_email, expires_at')
        .eq('household_id', membership.householdId)
        .eq('status', 'pending')
        .gt('expires_at', new Date().toISOString())
      if (error) throw toAppError(error)
      return data as InvitationRow[]
    },
  })

  const invite = useOperation<{ p_household_id: string; p_email: string; p_token: string }, unknown>('create_invitation')
  const revoke = useOperation<{ p_invitation_id: string }, unknown>('revoke_invitation')
  const leave = useOperation<{ p_household_id: string }, unknown>('leave_household')
  const remove = useOperation<{ p_household_id: string; p_member_id: string }, unknown>('remove_member')

  const form = useForm({ resolver: zodResolver(inviteSchema), defaultValues: { email: '' } })

  const onInvite = form.handleSubmit(async ({ email }) => {
    const token = randomToken()
    try {
      await invite.mutateAsync({ p_household_id: membership.householdId, p_email: email, p_token: token })
      setInviteLink(`${window.location.origin}/invitacion/${token}`)
      form.reset()
      queryClient.invalidateQueries({ queryKey: householdKeys.invitations(membership.householdId) })
    } catch {
      /* el error se muestra en pantalla */
    }
  })

  const active = members.data?.filter((m) => m.status === 'active') ?? []
  const former = members.data?.filter((m) => m.status !== 'active') ?? []
  const full = active.length >= 2

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold">{membership.householdName}</h1>
        <p className="text-slate-600">Quiénes forman parte de este espacio.</p>
      </div>

      <Card className="space-y-3">
        <CardTitle>Integrantes</CardTitle>
        {members.isPending && <CardText>Cargando…</CardText>}
        <ul className="divide-y divide-slate-100">
          {active.map((m) => (
            <li key={m.id} className="flex items-center justify-between gap-3 py-3">
              <div>
                <p className="font-medium">
                  {m.profiles?.display_name ?? 'Persona'}
                  {m.user_id === session?.user.id && <span className="text-slate-500"> (tú)</span>}
                </p>
                <p className="text-sm text-slate-500">
                  {m.role === 'admin' ? 'Administra el espacio' : 'Integrante'} · desde {formatDateTime(m.joined_at)}
                </p>
              </div>
              {isAdmin && m.id !== membership.memberId && (
                <Button variant="ghost" size="sm" onClick={() => setRemoving(m)} aria-label={`Quitar a ${m.profiles?.display_name}`}>
                  <UserMinus className="h-4 w-4" aria-hidden /> Quitar
                </Button>
              )}
            </li>
          ))}
        </ul>
        {former.length > 0 && (
          <div className="border-t border-slate-100 pt-3">
            <p className="text-sm font-medium text-slate-500">Ex-integrantes</p>
            {former.map((m) => (
              <p key={m.id} className="text-sm text-slate-500">
                {m.profiles?.display_name ?? 'Persona'} · salió el {m.left_at ? formatDateTime(m.left_at) : '—'}
              </p>
            ))}
          </div>
        )}
      </Card>

      {removing && (
        <Card className="space-y-3 border-red-200">
          <CardTitle>¿Quitar a {removing.profiles?.display_name}?</CardTitle>
          <CardText>
            Perderá el acceso de inmediato. Su historial se conserva. Para confirmar, escribe su nombre tal como aparece.
          </CardText>
          {remove.error && <Notice tone="error">{remove.error.message}</Notice>}
          <Field label="Nombre" value={confirmName} onChange={(e) => setConfirmName(e.target.value)} />
          <div className="flex gap-2">
            <Button variant="outline" onClick={() => { setRemoving(null); setConfirmName('') }}>
              Cancelar
            </Button>
            <Button
              variant="destructive"
              disabled={confirmName.trim() !== (removing.profiles?.display_name ?? '').trim()}
              loading={remove.isPending}
              onClick={() =>
                remove
                  .mutateAsync({ p_household_id: membership.householdId, p_member_id: removing.id })
                  .then(() => {
                    toast.success('La persona ya no forma parte del espacio.')
                    setRemoving(null)
                    setConfirmName('')
                  })
                  .catch(() => undefined)
              }
            >
              Quitar del espacio
            </Button>
          </div>
        </Card>
      )}

      {isAdmin && !full && (
        <Card className="space-y-4">
          <div>
            <CardTitle>Invitar a la otra persona</CardTitle>
            <CardText>Recibirás un enlace para compartírselo. Vence en 7 días y solo funciona con ese correo.</CardText>
          </div>
          <form onSubmit={onInvite} className="space-y-4" noValidate>
            {invite.error && <Notice tone="error">{invite.error.message}</Notice>}
            <Field label="Correo de la otra persona" type="email" inputMode="email" {...form.register('email')} error={form.formState.errors.email?.message} />
            <Button type="submit" loading={invite.isPending}>
              <UserPlus className="h-5 w-5" aria-hidden /> Crear invitación
            </Button>
          </form>
          {inviteLink && (
            <Notice tone="success">
              <p>Comparte este enlace (por ejemplo, por WhatsApp). Solo se muestra una vez:</p>
              <p className="break-all font-mono text-xs">{inviteLink}</p>
              <Button
                size="sm"
                variant="outline"
                onClick={() => navigator.clipboard.writeText(inviteLink).then(() => toast.success('Enlace copiado'))}
              >
                <Copy className="h-4 w-4" aria-hidden /> Copiar enlace
              </Button>
            </Notice>
          )}
          {invitations.data && invitations.data.length > 0 && (
            <div className="space-y-2">
              <p className="text-sm font-medium text-slate-700">Invitación pendiente</p>
              {invitations.data.map((inv) => (
                <div key={inv.id} className="flex items-center justify-between gap-2 text-sm">
                  <span>
                    {inv.invited_email} · vence {formatDateTime(inv.expires_at)}
                  </span>
                  <Button
                    size="sm"
                    variant="ghost"
                    loading={revoke.isPending}
                    onClick={() =>
                      revoke
                        .mutateAsync({ p_invitation_id: inv.id })
                        .then(() => {
                          setInviteLink(null)
                          toast.success('Invitación cancelada')
                        })
                        .catch((e) => toast.error(toAppError(e).message))
                    }
                  >
                    Cancelar
                  </Button>
                </div>
              ))}
            </div>
          )}
        </Card>
      )}

      <Card className="space-y-3">
        <CardTitle>Salir del espacio</CardTitle>
        <CardText>
          Perderás el acceso de inmediato. El historial se conserva para quien se queda. Nada se reparte automáticamente.
        </CardText>
        {leave.error && <Notice tone="error">{leave.error.message}</Notice>}
        {!confirmLeave ? (
          <Button variant="outline" onClick={() => setConfirmLeave(true)}>
            <LogOut className="h-5 w-5" aria-hidden /> Salir del espacio
          </Button>
        ) : (
          <div className="space-y-3">
          <LeaveSummary />
          <div className="flex gap-2">
            <Button variant="outline" onClick={() => setConfirmLeave(false)}>
              Cancelar
            </Button>
            <Button
              variant="destructive"
              loading={leave.isPending}
              onClick={() =>
                leave
                  .mutateAsync({ p_household_id: membership.householdId })
                  .then(() => {
                    toast.success('Saliste del espacio.')
                    queryClient.clear()
                    queryClient.invalidateQueries({ queryKey: ['membership'] })
                  })
                  .catch(() => undefined)
              }
            >
              Sí, salir
            </Button>
          </div>
          </div>
        )}
      </Card>
    </div>
  )
}

/** L.4: antes de salir, lo pendiente. No se liquida nada automáticamente. */
function LeaveSummary() {
  const lookups = useLookups()
  const totals = useOwnerTotals()
  if (lookups.loading || !totals.data) return null
  const mine = lookups.myOwner ? totals.data.get(lookups.myOwner.id) : undefined
  const shared = lookups.owners.find((o) => o.kind === 'shared')
  const sharedTotal = shared ? totals.data.get(shared.id) : undefined
  const lines: string[] = []
  if (mine && Number(mine.receivable) !== 0) lines.push(`Te deben ${formatMoney(mine.receivable)}.`)
  if (mine && Number(mine.payable) !== 0) lines.push(`Debes ${formatMoney(absText(String(mine.payable)))}.`)
  if (sharedTotal && Number(sharedTotal.net_worth) !== 0) lines.push(`El ahorro común tiene ${formatMoney(sharedTotal.net_worth)}.`)
  return (
    <Notice>
      <p className="font-medium">Antes de salir</p>
      {lines.length > 0 ? lines.map((l) => <p key={l}>{l}</p>) : <p>No tienes saldos pendientes con la otra persona.</p>}
      {lines.length > 0 && <p>Si quieren liquidar algo, regístrenlo antes de salir: la app no reparte nada sola.</p>}
      <p>Al salir se guarda una copia de tus datos (movimientos, cuentas, saldos y comprobantes) que podrás descargar durante 90 días.</p>
    </Notice>
  )
}
