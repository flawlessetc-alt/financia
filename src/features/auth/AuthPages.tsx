import { zodResolver } from '@hookform/resolvers/zod'
import { MailCheck } from 'lucide-react'
import { useState } from 'react'
import { useForm } from 'react-hook-form'
import { Link, Navigate, useNavigate, useSearchParams } from 'react-router'
import { z } from 'zod'
import { useAuth } from '@/app/auth'
import { Button } from '@/components/ui/button'
import { Card } from '@/components/ui/card'
import { Field } from '@/components/ui/field'
import { Notice } from '@/components/ui/notice'
import { supabase } from '@/lib/supabase'

/** Solo se permiten destinos internos después de iniciar sesión. */
function safeNext(value: string | null): string {
  return value && value.startsWith('/') && !value.startsWith('//') ? value : '/'
}

function AuthShell({ title, subtitle, children }: { title: string; subtitle: string; children: React.ReactNode }) {
  return (
    <div className="flex min-h-dvh items-center justify-center bg-slate-50 px-4 py-10">
      <div className="w-full max-w-sm space-y-6">
        <div className="text-center">
          <p className="text-3xl font-bold text-brand-700">FINANCIA</p>
          <h1 className="mt-4 text-xl font-semibold">{title}</h1>
          <p className="mt-1 text-sm text-slate-600">{subtitle}</p>
        </div>
        <Card>{children}</Card>
      </div>
    </div>
  )
}

const loginSchema = z.object({
  email: z.email('Escribe un correo válido.'),
  password: z.string().min(1, 'Escribe tu contraseña.'),
})

export function LoginPage() {
  const { session } = useAuth()
  const [params] = useSearchParams()
  const next = safeNext(params.get('next'))
  const navigate = useNavigate()
  const [error, setError] = useState<string | null>(null)
  const form = useForm({ resolver: zodResolver(loginSchema), defaultValues: { email: '', password: '' } })

  if (session) return <Navigate to={next} replace />

  const onSubmit = form.handleSubmit(async ({ email, password }) => {
    setError(null)
    const { error: authError } = await supabase.auth.signInWithPassword({ email, password })
    if (authError) {
      setError(
        /confirm/i.test(authError.message)
          ? 'Primero confirma tu correo con el enlace que te enviamos.'
          : 'El correo o la contraseña no coinciden.',
      )
      return
    }
    navigate(next, { replace: true })
  })

  return (
    <AuthShell title="Entrar" subtitle="Tu dinero, claro y en orden.">
      <form onSubmit={onSubmit} className="space-y-4" noValidate>
        {error && <Notice tone="error">{error}</Notice>}
        <Field label="Correo" type="email" autoComplete="email" inputMode="email" {...form.register('email')} error={form.formState.errors.email?.message} />
        <Field label="Contraseña" type="password" autoComplete="current-password" {...form.register('password')} error={form.formState.errors.password?.message} />
        <Button type="submit" className="w-full" loading={form.formState.isSubmitting}>
          Entrar
        </Button>
        <p className="text-center text-sm text-slate-600">
          ¿No tienes cuenta?{' '}
          <Link className="font-medium text-brand-700 underline" to={`/registro?next=${encodeURIComponent(next)}`}>
            Crear cuenta
          </Link>
        </p>
      </form>
    </AuthShell>
  )
}

const signUpSchema = z
  .object({
    displayName: z.string().trim().min(1, 'Escribe tu nombre.').max(60, 'Máximo 60 caracteres.'),
    email: z.email('Escribe un correo válido.'),
    password: z
      .string()
      .min(10, 'Usa al menos 10 caracteres.')
      .regex(/[A-Za-z]/, 'Incluye al menos una letra.')
      .regex(/[0-9]/, 'Incluye al menos un número.'),
    confirm: z.string(),
  })
  .refine((v) => v.password === v.confirm, { path: ['confirm'], message: 'Las contraseñas no coinciden.' })

export function SignUpPage() {
  const { session } = useAuth()
  const [params] = useSearchParams()
  const next = safeNext(params.get('next'))
  const [sentTo, setSentTo] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const form = useForm({
    resolver: zodResolver(signUpSchema),
    defaultValues: { displayName: '', email: '', password: '', confirm: '' },
  })

  if (session) return <Navigate to={next} replace />

  const onSubmit = form.handleSubmit(async ({ displayName, email, password }) => {
    setError(null)
    const { error: authError } = await supabase.auth.signUp({
      email,
      password,
      options: {
        data: { display_name: displayName },
        emailRedirectTo: `${window.location.origin}/entrar?next=${encodeURIComponent(next)}`,
      },
    })
    if (authError) {
      setError(
        /password/i.test(authError.message)
          ? 'La contraseña es muy débil. Usa al menos 10 caracteres con letras y números.'
          : 'No pudimos crear la cuenta. Intenta de nuevo en un momento.',
      )
      return
    }
    setSentTo(email)
  })

  if (sentTo) {
    return (
      <AuthShell title="Revisa tu correo" subtitle="Falta un paso.">
        <div className="space-y-4 text-center">
          <MailCheck className="mx-auto h-12 w-12 text-brand-600" aria-hidden />
          <p className="text-sm text-slate-700">
            Te enviamos un enlace a <strong>{sentTo}</strong>. Ábrelo para confirmar tu correo y después entra con tu
            contraseña.
          </p>
          <Link className="text-sm font-medium text-brand-700 underline" to={`/entrar?next=${encodeURIComponent(next)}`}>
            Ir a entrar
          </Link>
        </div>
      </AuthShell>
    )
  }

  return (
    <AuthShell title="Crear cuenta" subtitle="Cada persona tiene su propia cuenta.">
      <form onSubmit={onSubmit} className="space-y-4" noValidate>
        {error && <Notice tone="error">{error}</Notice>}
        <Field label="Tu nombre" autoComplete="given-name" {...form.register('displayName')} error={form.formState.errors.displayName?.message} />
        <Field label="Correo" type="email" autoComplete="email" inputMode="email" {...form.register('email')} error={form.formState.errors.email?.message} />
        <Field
          label="Contraseña"
          type="password"
          autoComplete="new-password"
          hint="Al menos 10 caracteres, con letras y números."
          {...form.register('password')}
          error={form.formState.errors.password?.message}
        />
        <Field label="Repite la contraseña" type="password" autoComplete="new-password" {...form.register('confirm')} error={form.formState.errors.confirm?.message} />
        <Button type="submit" className="w-full" loading={form.formState.isSubmitting}>
          Crear cuenta
        </Button>
        <p className="text-center text-sm text-slate-600">
          ¿Ya tienes cuenta?{' '}
          <Link className="font-medium text-brand-700 underline" to={`/entrar?next=${encodeURIComponent(next)}`}>
            Entrar
          </Link>
        </p>
      </form>
    </AuthShell>
  )
}
