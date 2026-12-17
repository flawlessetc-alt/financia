# FINANCIA — Registro de decisiones

Cada decisión aprobada por el propietario queda aquí, con fecha y su efecto técnico. Los identificadores (Dn) corresponden a `docs/PROPUESTA_ARQUITECTURA_FINANCIA.md`, sección P.

| Fecha | ID | Decisión | Efecto técnico |
|---|---|---|---|
| 2026-12-13 | — | Tecnología, estructura del proyecto y fases aprobadas | Base de la Fase 1 |
| 2026-12-13 | — | Tarjetas de crédito básicas en el MVP | Fase 2 incluye `credit_card_details`, `card_cycles` |
| 2026-12-13 | — | Saldo de obligaciones entre las dos personas en el MVP | Fase 2 incluye cuentas `owner_balance` |
| 2026-12-13 | D1 | Toda la información del espacio es visible para ambos integrantes | RLS de lectura: miembro activo del espacio |
| 2026-12-13 | D19 | Inicio de sesión con correo y contraseña, con verificación de correo | Supabase Auth email/password; `accept_invitation` exige correo verificado |
| 2026-12-13 | D20 | Máximo 2 integrantes por espacio en el MVP | `households.max_members = 2` + trigger de límite |
| 2026-12-13 | D14 | Política de salida (sección L): quien sale pierde el acceso de inmediato; el historial se conserva; exportación personal por 90 días; sin liquidación automática | RLS solo miembros activos; `personal_exports` en Fase 2 |
| 2026-12-13 | D14b | Solo el rol admin puede quitar a otra persona, con confirmación reforzada | RPC `remove_member` exige admin |
| 2026-12-13 | D12 | El repositorio de GitHub **permanece público** (decisión del propietario) | Reglas reforzadas: nunca secretos en el repositorio; `.env*` ignorados; revisión antes de cada commit |
| 2026-12-13 | D11 | Se usa **un solo proyecto Supabase** (el existente) para desarrollo y pruebas por ahora | Las pruebas SQL corren dentro de transacciones que se revierten; solo datos ficticios; antes de capturar datos reales se limpia el proyecto o se crea uno de producción (ver PENDIENTES) |
| 2026-12-13 | D3a | Hoy no hay fondo común, pero lo habrá: un **ahorro en común**. Lo que más importa es el historial de lo ahorrado en común | Titular `shared` (ya existe en cada espacio); cuentas del fondo común se crean cuando lo decidan. Reporte prioritario: saldo del ahorro común en el tiempo y aportaciones de cada persona |
| 2026-12-13 | D3a-bis | Poner dinero en el ahorro común es **aportación, no gasto** | Movimiento de traspaso persona → común (E.1/E.2); en los reportes: "Aportaste $X al ahorro común" |
| 2026-12-13 | D3b | **Pospuesta.** Cada persona vive en su casa; la casa compartida (de los papás) no se evalúa por ahora. Mientras tanto, todo gasto es de quien lo paga | Por defecto no hay reparto ni deuda automática. La captura no pregunta por reparto. Las modalidades de gasto compartido (E.1) quedan para cuando se retome D3b |
| 2026-12-13 | D3c | Reparto **caso por caso**, sin porcentaje por defecto | Si un movimiento se reparte, se captura el importe de cada persona; no se guarda un porcentaje predeterminado |
| 2026-12-13 | D22 | El dinero que una persona da a la otra sin esperar devolución se registra como **gasto de quien da e ingreso de quien recibe** (el propietario eligió esto en lugar del traspaso recomendado) | Categoría marcada como interna entre integrantes: aparece como gasto/ingreso en la vista personal y **se omite en la vista conjunta** para no contar dos veces el mismo dinero. Los préstamos (con devolución) siguen siendo saldo entre personas, no ingreso/gasto |
| 2026-12-13 | D4 | El disponible personal resta los compromisos **hasta el próximo ingreso, incluyendo ese día** | Horizonte de las fórmulas DSP (sección F.1) = fecha del próximo ingreso esperado de la persona |
| 2026-12-13 | D5 | El crédito sin usar **no** cuenta como disponible | Se muestra aparte como "crédito disponible" |
| 2026-12-13 | D7 | Ahorro en cuentas separadas **y** en apartados dentro de una cuenta; ninguno cuenta como disponible por defecto | Marca por cuenta/apartado "cuenta como disponible" (falso por defecto en ahorro) |
| 2026-12-13 | D9 | Los ingresos se registran **con su fecha real**; las quincenas solo agrupan para visualizar | Ingresos esperados en `scheduled_occurrences` con fecha propia |
| 2026-12-13 | D6 | Las compras a MSI se registran como **gasto completo en la fecha de compra**; la planeación muestra solo la mensualidad | Plan MSI genera los compromisos mensuales por ciclo (G.2/G.3), sin duplicar el gasto |
| 2026-12-13 | D21 | MSI mínimo en el MVP: alta de compra a MSI, mensualidades y alta de **MSI que ya existían** antes de usar la app | `installment_plans` en Fase 2; los MSI previos se dan de alta con mensualidades restantes sin registrar de nuevo el gasto |
| 2026-12-13 | D8 | Intereses y comisiones se **registran tal como vienen en el estado de cuenta**; no se calculan | Movimiento "Intereses y comisiones" (E.1) |
| 2026-12-13 | D10 | Edición libre con historial mientras no haya conciliación posterior a la fecha del movimiento; después, anular y crear reemplazo enlazado | Según E.13 |
| 2026-12-13 | D2 | Solo quien registró el movimiento (o la persona responsable del titular) puede editarlo o anularlo; la otra persona **propone** una corrección que se acepta o rechaza | Validación en las RPC de edición/anulación; tabla de propuestas de corrección |
| 2026-12-13 | D23 | Reglas de cálculo: (1) lo que te deben no es disponible hasta cobrarlo; (2) los pagos vencidos no realizados siguen comprometidos; (3) los importes "Por definir" no generan compromiso hasta tener cantidad | Fórmulas DSP de la sección F.1 |
| 2026-12-13 | D16 | Respaldo **semanal** manual + obligatorio **antes de cada migración**; pérdida máxima aceptada: 7 días. Se reevalúa al capturar datos reales | Procedimiento en `BACKUP_RESTORE.md`; retención 8 semanales + 12 mensuales; falta definir el cifrado |
| 2026-12-13 | D4b | Las vistas "Juntos" y "Ahorro común" calculan el disponible **hasta fin de mes** (el propietario eligió esto en lugar del fin de quincena propuesto) | Horizonte h de F.1 para esas vistas = último día del mes en curso (hora de México) |
| 2026-12-13 | D3c-bis | La opción "dividir un gasto" **se pospone** junto con D3b | La captura de la Fase 2 no ofrece reparto |
| 2026-12-13 | D11b | Se mantiene un solo proyecto Supabase también para datos reales. Al terminar la entrega 2A se borran los mensajes de la pantalla "Prueba" (con autorización) y empieza la captura real | Las pruebas SQL siempre en transacciones revertidas; respaldo antes de cada migración (D16) |
| 2026-12-13 | P4 | Pruebas automáticas en navegador con Playwright a partir de la entrega 2B | Dependencia de desarrollo; se instala con autorización |
| 2026-12-13 | D24 | Repeticiones de ingresos y pagos programados: una sola vez · cada semana · cada 2 semanas · cada quincena (día 15 y último día del mes) · cada mes en un día fijo (si el mes no tiene ese día, se usa el último) | `scheduled_items.recurrence` ∈ `once`, `weekly`, `biweekly`, `semimonthly`, `monthly`; las ocurrencias se calculan en la base |
| 2026-12-13 | D25 | En la vista "Ahorro común" cuentan **todas** sus cuentas (sean de ahorro o no). En la vista "Juntos" sigue D7 | "Tienes" del ahorro común = Σ saldos de sus cuentas `cash`/`checking`/`savings`; en "Juntos" solo las marcadas como disponibles |
| 2026-12-13 | D26 | Una aportación programada al ahorro común **es compromiso** en la vista personal de quien aporta; en "Juntos" no se descuenta (queda entre ustedes) | Ocurrencias `outflow` con destino al ahorro común entran al comprometido personal y se excluyen en "Juntos" (F.1: acreedor ∈ O) |
| 2026-12-13 | P4b | Las pruebas en navegador (Playwright) usan **respuestas simuladas** de Supabase: no tocan la base real. Los cálculos y la seguridad los cubren las pruebas SQL | `@playwright/test` como dependencia de desarrollo; las pruebas apuntan a una URL de Supabase ficticia para que ninguna petición llegue a producción |
| 2026-12-13 | D27 | Ingresos y pagos programados siguen D2: cada persona crea, cambia y confirma los suyos; los del ahorro común, cualquiera de las dos. La otra persona solo los ve | Validación `can_act_for_owner` en las RPC de planeación |
| 2026-12-16 | D28 | Tarjetas: si un estado de cuenta no se paga completo antes de su fecha límite, lo que falta queda como **pago vencido de ese corte** y sigue restando al disponible (D23). Al capturar el siguiente estado de cuenta, que ya lo incluye, el corte anterior se da por incluido en el nuevo | Ajusta G.2 ("pasa al siguiente ciclo"): así lo vencido nunca sale del comprometido. Cálculo en `private.card_cycle_rows` |
| 2026-12-16 | D29 | Tarjetas: el pago de más (después de cubrir el estado de cuenta pendiente y el ciclo abierto) **no** reduce mensualidades MSI futuras; el siguiente estado de cuenta lo corrige | Opción prudente: nunca muestra más disponible del real |
| 2026-12-16 | D30 | Compras a MSI: se pueden cambiar descripción, categoría y notas; para cambiar importe, fecha, tarjeta o meses se **anula** (el plan se cancela, TC-13) y se captura de nuevo | Trigger que impide editar esos datos en movimientos enlazados a un plan MSI |

## Decisiones técnicas tomadas durante la implementación

| Fecha | Tema | Decisión | Motivo |
|---|---|---|---|
| 2026-12-13 | Salida del único admin | Si el último admin sale y queda otro integrante activo, ese integrante pasa a ser admin automáticamente | Evitar un espacio sin nadie que pueda invitar |
| 2026-12-13 | Invitaciones | El token lo genera el navegador; la base solo guarda su resumen SHA-256. Una nueva invitación revoca la anterior pendiente | El token nunca queda guardado en texto plano, ni siquiera en el registro de idempotencia |
| 2026-12-13 | Un espacio por persona | Una persona solo puede ser integrante activa de un espacio a la vez | Coherente con D20 y simplifica la interfaz |
| 2026-12-13 | Invitaciones sin correo automático | La app muestra el enlace de invitación para compartirlo (WhatsApp, etc.) | No requiere servicio de correo adicional |
| 2026-12-16 | Ciclos de tarjeta calculados | Los ciclos no se guardan: se calculan con el día de corte. Solo se guardan los estados de cuenta capturados (`card_statements`, en lugar de la tabla `card_cycles` del plan); un estado de cuenta con corte hasta 10 días distinto del nominal reemplaza ese corte | Cambiar el día de corte o capturar tarde no deja ciclos huérfanos; menos datos que mantener sincronizados |
| 2026-12-16 | Enlace MSI ↔ compra | El enlace vive en `transactions.installment_plan_id` (único), no en el plan. Anular la compra cancela el plan (TC-13) | Un solo lugar para el enlace; el trigger valida tarjeta e importe |
| 2026-12-16 | Alta de tarjetas | `create_account` ya no crea tarjetas; se usa `create_credit_card`, que pide día de corte y regla de pago y desglosa el saldo inicial | Sin datos de corte no se puede calcular el pago por corte. En producción no había tarjetas |
