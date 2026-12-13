import { CheckCircle2, RefreshCw, Users } from 'lucide-react'
import { Link } from 'react-router'
import { useAuth } from '@/app/auth'
import { useMembership } from '@/app/household'
import { Card, CardText, CardTitle } from '@/components/ui/card'

export function HomePage() {
  const membership = useMembership()
  const { session } = useAuth()
  const name = (session?.user.user_metadata?.display_name as string | undefined) ?? ''

  return (
    <div className="space-y-6">
      <div>
        <p className="text-slate-600">Hola{name ? `, ${name}` : ''}</p>
        <h1 className="text-2xl font-semibold">{membership.householdName}</h1>
      </div>

      <Card className="space-y-2">
        <div className="flex items-center gap-2">
          <CheckCircle2 className="h-5 w-5 text-brand-600" aria-hidden />
          <CardTitle>La base de FINANCIA está lista</CardTitle>
        </div>
        <CardText>
          Aquí aparecerá tu resumen: cuánto puedes usar hasta tu próximo ingreso, tus próximos pagos y lo que tienen en
          común. Lo construiremos en la siguiente fase.
        </CardText>
      </Card>

      <div className="grid gap-4 md:grid-cols-2">
        <Link to="/espacio">
          <Card className="h-full transition-colors hover:border-brand-600">
            <Users className="mb-2 h-6 w-6 text-brand-600" aria-hidden />
            <CardTitle>Tu espacio</CardTitle>
            <CardText>Integrantes e invitación para la otra persona.</CardText>
          </Card>
        </Link>
        <Link to="/prueba-sincronizacion">
          <Card className="h-full transition-colors hover:border-brand-600">
            <RefreshCw className="mb-2 h-6 w-6 text-brand-600" aria-hidden />
            <CardTitle>Prueba de sincronización</CardTitle>
            <CardText>Comprueba que lo que escribe una persona le llega a la otra al instante.</CardText>
          </Card>
        </Link>
      </div>
    </div>
  )
}
