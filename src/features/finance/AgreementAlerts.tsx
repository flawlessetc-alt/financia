import { useEffect, useRef } from 'react'
import { useNavigate } from 'react-router'
import { toast } from 'sonner'
import { useMembership } from '@/app/household'
import { type Agreement, type AgreementsOverview, useAgreementsOverview } from './agreements'

// ---------------------------------------------------------------------
// Avisos en tiempo real (la base avisa del cambio; aquí solo se compara)
// ---------------------------------------------------------------------

/** Muestra un aviso cuando la otra persona propone, contesta o paga. */
export function AgreementAlerts() {
  const overview = useAgreementsOverview()
  const { memberId } = useMembership()
  const navigate = useNavigate()
  const previous = useRef<Map<string, Agreement> | null>(null)

  useEffect(() => {
    const data: AgreementsOverview | undefined = overview.data
    if (!data) return
    const before = previous.current
    previous.current = new Map(data.agreements.map((a) => [a.id, a]))
    if (!before) return
    for (const a of data.agreements) {
      const old = before.get(a.id)
      const go = { label: 'Ver', onClick: () => navigate(`/acuerdos/${a.id}`) }
      if (a.my_action === 'respond' && old?.pending?.id !== a.pending?.id) {
        toast(a.pending?.change_kind === 'cancel' ? 'Te propusieron cancelar un acuerdo'
          : a.status === 'proposed' ? 'Te propusieron un acuerdo' : 'Te propusieron un cambio en un acuerdo',
        { description: a.terms.concept, action: go })
      } else if (old?.pending && old.pending.proposed_by === memberId && !a.pending) {
        const accepted = a.terms.id === old.pending.id || a.status === 'cancelled'
        toast(accepted ? 'Aceptaron tu propuesta' : 'Rechazaron tu propuesta', { description: a.terms.concept, action: go })
      } else if (a.payments_to_confirm > (old?.payments_to_confirm ?? 0) && a.my_action === 'confirm') {
        toast('Confirma un pago', { description: a.terms.concept, action: go })
      }
    }
  }, [overview.data, memberId, navigate])

  return null
}
