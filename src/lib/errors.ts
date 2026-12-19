/** Error de la app con un código estable y un mensaje en lenguaje cotidiano. */
export class AppError extends Error {
  readonly code: string
  readonly detail: string | null

  constructor(code: string, message: string, detail: string | null = null) {
    super(message)
    this.name = 'AppError'
    this.code = code
    this.detail = detail
  }
}

const MESSAGES: Record<string, string> = {
  network: 'No pudimos conectarnos. Revisa tu internet e intenta de nuevo.',
  not_authenticated: 'Tu sesión terminó. Vuelve a iniciar sesión.',
  not_found: 'No encontramos esto o ya no tienes acceso.',
  forbidden: 'No tienes permiso para hacer esto.',
  invalid_input: 'Revisa los datos e intenta de nuevo.',
  conflict: 'Alguien más cambió esto hace un momento.',
  IDEMPOTENCY_KEY_REUSED: 'Esta operación ya se había enviado con otros datos. Intenta de nuevo.',
  already_member: 'Esa persona ya pertenece a un espacio financiero.',
  household_full: 'El espacio ya tiene el máximo de integrantes.',
  invalid_invitation: 'La invitación no es válida, ya se usó o ya venció. Pide una nueva.',
  invitation_email_mismatch: 'Esta invitación es para otro correo. Entra con el correo que recibió la invitación.',
  email_not_verified: 'Primero confirma tu correo con el enlace que te enviamos.',
  permission: 'No tienes permiso para hacer esto.',
  account_archived: 'Esa cuenta está archivada. Reactívala o elige otra.',
  account_not_empty: 'Solo se puede archivar una cuenta con saldo en cero.',
  duplicate_name: 'Ya existe uno con ese nombre.',
  invalid_category: 'Elige una categoría válida para este tipo de movimiento.',
  invalid_account: 'Esa combinación de cuentas no es válida para este movimiento.',
  ledger_unbalanced: 'El movimiento no cuadra. No se guardó nada.',
  transaction_void: 'Este movimiento ya está anulado.',
  proposal_pending: 'Ya hay una propuesta de corrección pendiente para este movimiento.',
  proposal_closed: 'Esa propuesta ya se resolvió.',
  schedule_archived: 'Ese programado está archivado. Reactívalo para usarlo.',
  occurrence_closed: 'Esa fecha ya está confirmada o saltada.',
  allocation_exceeds_balance: 'No alcanza: lo apartado en la cuenta no puede pasar su saldo.',
  allocation_released: 'Ese apartado ya se liberó.',
  card_cutoff_mismatch: 'Esa fecha no corresponde a un corte de la tarjeta. Revisa el día de corte.',
  reconciled: 'Este movimiento ya está conciliado: el importe, la fecha y la cuenta no se cambian. Usa "Anular y reemplazar".',
  installment_linked: 'Esta compra es a meses: solo se puede cambiar la descripción, la categoría y las notas. Para cambiar lo demás, anúlala y vuelve a capturarla.',
  debt_exists: 'Esta cuenta ya tiene los datos de su deuda.',
  debt_linked: 'Este movimiento es parte del pago de una deuda: así ya no cuadraría con ella. Anula el pago completo desde la deuda y regístralo de nuevo.',
  agreement_state: 'Este acuerdo ya cambió de estado (se aceptó, se rechazó, se retiró o se canceló). Revisa cómo está ahora.',
  agreement_pending: 'Ya hay una propuesta esperando respuesta. Espera a que la contesten o retírala.',
  agreement_linked: 'Este movimiento es un pago de un acuerdo: tiene que seguir yendo de quien debe a quien cobra. Si fue otra cosa, anúlalo y regístralo de nuevo.',
  agreement_exceeded: 'Lo pagado no puede pasar del importe del acuerdo.',
  installment_state: 'Esta compra a meses ya no tiene mensualidades por pagar o ya cambió. Revisa cómo está ahora.',
  installment_exceeded: 'El adelanto no puede pasar de lo que falta de la compra a meses. Si pagaste de más, registra el resto como pago normal de la tarjeta.',
  refund_exceeded: 'Lo devuelto no puede pasar del importe de la compra.',
  refund_linked: 'Esta compra tiene devoluciones: no se puede anular ni cambiar su cuenta, categoría o importe por debajo de lo devuelto. Primero anula las devoluciones.',
  plan_change_linked: 'Este movimiento cambió una compra a meses (adelanto o devolución): solo se cambia la descripción y las notas. Para corregirlo, anúlalo y regístralo de nuevo.',
  plan_change_order: 'Esta compra a meses cambió otra vez después. Primero anula el cambio más reciente.',
  tanda_state: 'Esta tanda ya está cerrada.',
  tanda_linked: 'Este movimiento es de una tanda: no se edita. Anúlalo desde la tanda y regístralo de nuevo.',
  tanda_custody_short: 'En la caja de la tanda no hay dinero suficiente para eso (en esa fecha o después).',
  tanda_turn_delivered: 'Ese turno ya se entregó. Si fue un error, anula la entrega desde la tanda.',
  tanda_over_pot: 'Con eso se entregaría más que la bolsa de la ronda. Revisa el importe.',
  tanda_no_shortfall: 'Esa persona no tiene ese faltante: solo se cubre lo que no aportó de rondas cuya fecha ya llegó.',
  tanda_not_settled: 'La tanda todavía no cuadra: revisa lo que falta antes de cerrarla.',
  goal_state: 'La meta no está activa para eso. Revisa si está en pausa, cumplida, comprada o descartada.',
  goal_not_reached: 'Todavía no juntas el total de la meta. Puedes descartarla o seguir ahorrando.',
  account_dedicated: 'Esa cuenta está dedicada a una meta: todo su saldo ya cuenta para ella.',
  scenario_mismatch: 'Solo se comparan dos escenarios distintos de la misma compra.',
  category_in_use: 'Esa categoría tiene productos activos: muévelos a otra categoría o archívalos primero.',
  expense_in_trip: 'Ese gasto ya está enlazado a otra visita al súper.',
  expense_not_eligible: 'Solo se pueden enlazar gastos registrados (no anulados) de una cuenta de la misma persona.',
  stock_would_be_negative: 'No se puede: la existencia quedaría en negativo. Corrige primero cuánto tienes.',
  tanda_write_off_limit: 'Solo se puede dar por perdido lo que la tanda te quedó debiendo de turnos cuya fecha ya pasó.',
  unknown: 'Algo salió mal. Intenta de nuevo en un momento.',
}

export function messageFor(code: string): string {
  return MESSAGES[code] ?? MESSAGES.unknown!
}

interface PostgrestLikeError {
  message?: string
  code?: string
  details?: string | null
}

/** Convierte errores de Supabase/red en AppError con mensaje claro. */
export function toAppError(error: unknown): AppError {
  if (error instanceof AppError) return error
  const e = (error ?? {}) as PostgrestLikeError
  const raw = e.message ?? String(error)

  if (/failed to fetch|networkerror|fetch failed|load failed|network request failed/i.test(raw)) {
    return new AppError('network', messageFor('network'))
  }
  if (e.code === '42501') {
    return new AppError('permission', messageFor('permission'))
  }
  if (e.code === 'P0001' && raw in MESSAGES) {
    return new AppError(raw, messageFor(raw), e.details ?? null)
  }
  return new AppError('unknown', messageFor('unknown'), raw)
}
