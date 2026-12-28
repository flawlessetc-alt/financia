# FINANCIA — Estado del proyecto

**Última actualización:** 16 de diciembre de 2026
**Fase actual:** 7 — Asistente y automatización: plan aprobado (`PLAN_FASE_7.md`), entrega 7A en construcción; decisiones D18 y D55–D57 tomadas · Fase 6 — Despensa (publicada completa): plan aprobado (`PLAN_FASE_6.md`), entrega 6A publicada (falta su prueba de uso), entrega 6B publicada (falta su prueba de uso), entrega 6C publicada (falta su prueba de uso); decisiones D51–D54 tomadas · Fase 5 — Metas y simulador: plan aprobado (`PLAN_FASE_5.md`), entrega 5A publicada (falta su prueba de uso), entrega 5B publicada (falta su prueba de uso), entrega 5C publicada (falta su prueba de uso) · Fase 4 — Tandas (publicada completa): entrega 4A publicada (falta su prueba de uso), entrega 4B publicada (falta su prueba de uso), entrega 4C publicada (falta su prueba de uso) · Fase 2 publicada completa (falta su prueba de uso) · Entrega 3A publicada (falta su prueba de uso) · Entrega 3B publicada (falta su prueba de uso) · Entrega 3C publicada (falta su prueba de uso)

## Fase 0 — Diseño ✔
Propuesta v0.2 aprobada; decisiones registradas en `DECISIONES.md`.

## Fase 1 — Fundación

| Entregable | Estado |
|---|---|
| Proyecto React 19 + TypeScript 7 + Vite 8 + Tailwind 4 | ✔ compila, tipos sin errores |
| Componentes base (botón, campo, tarjeta, aviso), navegación móvil inferior y lateral en escritorio | ✔ |
| Cliente Supabase con variables de entorno (`.env.example`) | ✔ |
| Registro e inicio de sesión con correo y contraseña (correo verificado) | ✔ código |
| Crear espacio, invitar por enlace, aceptar, salir, quitar integrante | ✔ código |
| Migración `20261213120000_fase1_fundacion.sql`: 8 tablas, RLS, 9 RPC idempotentes, auditoría, límite de integrantes, broadcast en tiempo real | ✔ **aplicada** al proyecto `financia` (13-dic-2026) |
| Pruebas SQL `supabase/tests/fase1_pruebas.sql` (SEC-01 a 23, IDEM, CONC-01, EXIT) | ✔ **TODAS PASARON** contra el proyecto real (13-dic-2026); sin residuos verificados (0 usuarios de prueba, 0 espacios) |
| Security Advisor de Supabase | ✔ Sin errores. 8 avisos "authenticated puede ejecutar función SECURITY DEFINER": **intencionales** — son las RPC de la API; cada una valida identidad, membresía, permisos e idempotencia (propuesta J.2) |
| Pruebas unitarias (Vitest) | ✔ 6/6 |
| Tiempo real: canal privado por espacio, reconexión con recarga completa, indicador de estado | ✔ código |
| Prueba de sincronización y conflicto de edición (pantalla "Prueba") | ✔ código |
| PWA: manifiesto, iconos, service worker sin datos financieros, aviso de actualización | ✔ |
| `vercel.json` con reescritura SPA y encabezados de seguridad (CSP) | ✔ |
| Configuración de Auth en `supabase/config.jsonc` (contraseña ≥ 10 con letras y números, confirmación de correo) | ✔ local y en el panel |
| Proyecto en Vercel | ✔ https://flawlessetc-alt-financia.vercel.app — rutas, manifiesto, service worker y encabezados (CSP, X-Frame-Options) verificados; el código publicado contiene solo la clave publicable, ninguna clave secreta |
| Primera cuenta y espacio reales | ✔ creados (13-dic-2026) |
| Prueba obligatoria de 2 usuarios (8 puntos) | ✔ 13-dic-2026: invitación aceptada, mensajes en tiempo real entre las dos, aviso de conflicto mostrado con ambas versiones, indicador sin conexión/sincronizado, instalación en celular. Verificado en la base: 2 cuentas confirmadas, 1 espacio, 2 integrantes activos, auditoría con ambos actores. La prueba de "cuenta ajena" se cubrió con SEC-01..23 (datos ficticios) |
| Cerrar registro de cuentas nuevas en Supabase | ✔ desactivado en el panel (13-dic-2026) |
| Primer respaldo y restauración de prueba | ✔ 13-dic-2026: respaldo completo y restauración en base local temporal con conteos idénticos y pruebas SQL aprobadas (ver `BACKUP_RESTORE.md`). Pendiente: cifrado y frecuencia (D16) |

## Cómo cerrar la Fase 1
1. ~~Pegar la Publishable key en `.env.local`.~~ ✔
2. ~~Aplicar la migración.~~ ✔
3. ~~Ejecutar las pruebas SQL.~~ ✔
4. ~~Configurar Auth en el panel.~~ ✔ Falta poner la dirección de Vercel en *URL Configuration*.
5. ~~Commit + push y conectar Vercel.~~ ✔
6. ~~Prueba de 2 usuarios en dos dispositivos.~~ ✔
7. ~~Desactivar *Allow new users to sign up* en Supabase.~~ ✔
8. ~~Primer respaldo y restauración de prueba (P3).~~ ✔

**Fase 1 cerrada el 13-dic-2026.**

## Fase 2 — MVP financiero (plan: `PLAN_FASE_2.md`)

### Entrega 2A — Cuentas y movimientos

| Entregable | Estado |
|---|---|
| Migración `20261213200000_fase2a_cuentas_movimientos.sql`: categorías (30 por espacio), contrapartes, cuentas, movimientos y líneas, propuestas de corrección (D2), invariantes del libro (inmediatos + triggers diferidos), vistas de saldos, historial del ahorro común, 12 RPC nuevas | ✔ código · probada en base local · ✔ aplicada en Supabase el 13-dic-2026 |
| Pruebas `supabase/tests/fase2a_pruebas.sql`: escenario E.3 ajustado (D3b, D22) con saldos y patrimonio al centavo, INV-1/2/3/5/6, validaciones, edición/conflicto/anulación, propuestas, aislamiento SEC-17..25 | ✔ pasan en base local y en Supabase, junto con `fase1_pruebas.sql` |
| Pantallas: Inicio con resumen, Cuentas (lista, alta, detalle), Registrar (+) con "Deshacer", Movimientos (lista, filtros, detalle, editar/anular/proponer, historial), Ahorro común (mes por mes), Categorías, Más | ✔ código · typecheck, 14 pruebas unitarias y build OK |
| Script `scripts/local-db/probar-migraciones.ps1` (prueba de migraciones en base temporal local) | ✔ |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 13-dic-2026 (respaldo `2026-12-13_antes-2A`) |
| Borrar los mensajes de la pantalla "Prueba" antes de capturar datos reales (D11b) | ✔ 13-dic-2026: 4 mensajes borrados (quedan en el respaldo `2026-12-13_antes-2A`) |

### Entrega 2B — Planeación y disponible

| Entregable | Estado |
|---|---|
| Decisiones D24–D27 (repeticiones, vista "Ahorro común", aportación programada, permisos de planeación) | ✔ 13-dic-2026 en `DECISIONES.md` |
| Migración `20261213230000_fase2b_planeacion.sql`: programados (`scheduled_items`) con repetición, fechas con estado propio (`scheduled_occurrences`), apartados (`allocations`), disponible por vista (`availability`), proyectado (`projected_balance`), calendario (`planned_occurrences`), confirmar/saltar/reabrir/importe por fecha, anulación que regresa la fecha a pendiente (E.13), INV-7 | ✔ aplicada en Supabase el 16-dic-2026 |
| Pruebas `supabase/tests/fase2b_pruebas.sql`: fechas y quincenas (DSP-14, bisiesto), DSP-01..07 y 10..13 ajustados, D4/D4b/D23/D25/D26/D27, confirmación (IDEM-07, CONC-02, parcial, anulación), apartados, validaciones, aislamiento SEC-26..35, INV-7 | ✔ pasan en base local y en Supabase (16-dic-2026) junto con fase 1 y 2A; no dejan datos |
| Pantallas: Inicio con "Puedes usar hasta…" y selector Yo / la otra persona / Juntos / Ahorro común, desglose, próximo ingreso, pagos, proyectado; Planeación por quincena con vencidos, confirmar (también parcial), saltar, reabrir y poner importe; alta y edición de programados; apartados en el detalle de cuenta; navegación móvil Inicio · Movimientos · (+) · Planeación · Más | ✔ código · typecheck, 18 pruebas unitarias y build OK |
| Pruebas automáticas en navegador (Playwright, P4b): `npm run test:e2e`, 14 pruebas × celular y escritorio, con Supabase simulado (sin tocar la base real), día fijo 14-dic-2026, sobre una compilación de producción (`dist-e2e`) | ✔ 28/28 pasan (dos corridas seguidas) |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 16-dic-2026 (respaldo `2026-12-16_antes-2B`) |
| Fuera de la 2B: compromisos de tarjeta (DSP-05 con tarjeta, DSP-08) → entrega 2C | ✔ cubiertos en la 2C |

### Entrega 2C — Tarjetas de crédito y meses sin intereses

| Entregable | Estado |
|---|---|
| Decisiones D28–D30 (lo no pagado queda vencido en su corte, el pago de más no adelanta MSI, las compras a MSI se anulan y recapturan) | ✔ 16-dic-2026 en `DECISIONES.md` |
| Migración `20261216120000_fase2c_tarjetas.sql`: datos de la tarjeta (`credit_card_details`), estados de cuenta (`card_statements`), planes MSI (`installment_plans`, enlazados con `transactions.installment_plan_id`); ciclos calculados por día de corte (fin de mes, corte movido ±10 días); un pago por corte con pagos aplicados al corte más antiguo; alta con saldo desglosado y MSI vigentes; estado de cuenta con intereses y comisiones; compras a MSI; `card_overview`, `card_commitments`; disponible y proyectado con pagos de tarjeta y crédito sin usar (informativo); INV-8 | ✔ aplicada en Supabase el 16-dic-2026 |
| Pruebas `supabase/tests/fase2c_pruebas.sql`: TC-01..TC-13, D28/D29/D30, DSP-05/DSP-08 con tarjeta, corte movido, fin de mes, intereses, conflictos, validaciones, aislamiento SEC-40..52, idempotencia, INV-7 e INV-8, auditoría. Ajustes en 2A/2B: las tarjetas ya se crean con `create_credit_card` | ✔ las 4 (fase 1, 2A, 2B, 2C) pasan en base local y en Supabase (16-dic-2026); no dejan datos |
| Pantallas: alta de tarjeta (corte, fecha límite, límite, lo que falta del último estado de cuenta, compras desde el corte, MSI vigentes); detalle con deuda, crédito sin usar, pagos por corte (estimado ~ o del banco), capturar/corregir/quitar estado de cuenta, MSI vigentes y "Agregar uno que ya tenías", cambiar corte y límite, "Pagar tarjeta"; opción "A meses sin intereses" al capturar un gasto con tarjeta; aviso de corte en Inicio; pagos de tarjeta en Inicio y Planeación | ✔ código · typecheck, 18 pruebas unitarias y build OK |
| Pruebas en navegador: 10 nuevas de tarjetas (en total 24, cada una en celular y escritorio) | ✔ 48/48 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 16-dic-2026 (respaldo `2026-12-16_antes-2C`) |
| Las pruebas SQL usaban fechas fijas y habrían dejado de pasar con el tiempo (la 2B hacia febrero de 2027) | ✔ 17-dic-2026: cada prueba fija "hoy" en 16-dic-2026 dentro de su transacción |

### Entrega 2D — Conciliación, historial, comprobantes y salida

| Entregable | Estado |
|---|---|
| Decisiones D31–D33 (la base guarda la exportación personal 90 días, con sus comprobantes; solo se deshace la conciliación más reciente) y decisiones técnicas | ✔ 16/17-dic-2026 en `DECISIONES.md` |
| Migración `20261217120000_fase2d_conciliacion_comprobantes_salida.sql`: conciliaciones (`account_reconciliations`) con ajuste automático y candado del periodo conciliado; "Anular y reemplazar" (`replace_transaction`); historial por cuenta (`account_history`); comprobantes (`attachments` + bucket privado `attachments` en Storage); exportación personal al salir (`personal_exports`, 90 días) | ✔ aplicada en Supabase el 16-dic-2026 |
| Pruebas `supabase/tests/fase2d_pruebas.sql`: REC-01..11, HIST-01, ATT-01..07, IDEM-08, EXIT-01..06, SEC-10/22, aislamiento, auditoría, invariantes. Restauración con revisión de invariantes (BAK-05) en `probar-migraciones.ps1` | ✔ las 5 (fase 1, 2A–2D) pasan en base local restaurada del respaldo y en Supabase (16-dic-2026); no dejan datos |
| Pantallas: "Conciliar con el banco" y conciliaciones anteriores en el detalle de cuenta (con "Deshacer" la más reciente); "Historial de cambios" por cuenta; candado y "Anular y reemplazar" en movimientos conciliados; comprobantes (foto o PDF) en cada movimiento; resumen "Antes de salir"; descarga de la exportación (resumen, CSV, JSON y comprobantes) | ✔ código · typecheck, 18 pruebas unitarias y build OK |
| P5 (solicitudes sin respuesta en `sessionStorage`) y P6 (carga por pantallas: 177 KB comprimido al inicio) | ✔ |
| Pruebas en navegador: 11 nuevas (en total 35, cada una en celular y escritorio) | ✔ 70/70 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 16-dic-2026 (respaldo `2026-12-16_antes-2D`) |
| Prueba de uso con datos ficticios (conciliar, adjuntar, salir y descargar) | Pendiente (la hace la persona usuaria) |

## Fase 3 — Deudas y acuerdos (plan: `PLAN_FASE_3.md`)

| Entregable | Estado |
|---|---|
| Plan de la Fase 3 y decisiones D15, D34–D36 | ✔ aprobado 17-dic-2026 |

### Entrega 3A — Deudas con capital e intereses

| Entregable | Estado |
|---|---|
| Decisiones técnicas de 3A (pago en dos movimientos, calendario por deuda, interés sugerido) | ✔ 17-dic-2026 en `DECISIONES.md` |
| Migración `20261218120000_fase3a_deudas.sql`: datos de la deuda (`debts`: acreedor, importe original, tasa, fechas); enlace de cada pago con su deuda (`transactions.debt_id`, `debt_payment_group`); calendario de pagos (`scheduled_items` con propósito `debt_payment`); funciones `create_debt`, `save_debt`, `create_debt_schedule`, `pay_debt`, `void_debt_payment`, `debt_payments`, `debts_overview` | ✔ aplicada en Supabase el 17-dic-2026 |
| Pruebas `supabase/tests/fase3a_pruebas.sql`: DEU-01..11, SEC-53..65, idempotencia, auditoría, invariantes | ✔ las 6 (fase 1, 2A–2D, 3A) pasan en base local restaurada del respaldo y en Supabase (17-dic-2026); no dejan datos |
| Pantallas: "Deudas" (en la barra del celular) con total, por titular y tarjetas; alta de préstamo o deuda con una persona; detalle con pagos, intereses pagados, calendario y "Registrar pago" (capital + intereses, con sugerencia); "Anular pago"; los pagos de deudas aparecen en Planeación y en el disponible y llevan a la deuda; los movimientos de un pago enlazan a su deuda | ✔ código · typecheck, 18 pruebas unitarias y build OK |
| Pruebas en navegador: 10 nuevas (en total 45, cada una en celular y escritorio) | ✔ 90/90 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 17-dic-2026 (respaldo `2026-12-17_antes-3A`) |
| Prueba de uso con datos ficticios (agregar una deuda, pagar con intereses, anular) | Pendiente (la hace la persona usuaria) |

### Entrega 3B — Acuerdos entre ustedes

| Entregable | Estado |
|---|---|
| Decisiones técnicas de 3B (versiones, confirmación de pagos, calendario calculado, aviso de saldo sin acuerdo) | ✔ 17-dic-2026 en `DECISIONES.md` · algunas esperan confirmación (ver abajo) |
| Migración `20261219120000_fase3b_acuerdos.sql`: acuerdos (`financial_agreements`), versiones de sus condiciones (`agreement_terms`), historial (`agreement_events`), enlace de cada pago (`transactions.agreement_id`); fechas de pago calculadas en Planeación y en el disponible; exportación personal con los acuerdos; funciones `propose_agreement`, `respond_agreement`, `propose_agreement_change`, `propose_agreement_cancel`, `withdraw_agreement_proposal`, `pay_agreement`, `confirm_agreement_payment`, `agreements_overview`, `agreement_detail` | ✔ aplicada en Supabase el 17-dic-2026 |
| Pruebas `supabase/tests/fase3b_pruebas.sql`: Caso 5 con acuerdo, ACU-01..16, concurrencia, idempotencia, SEC-66..74, EXIT-07, invariantes INV-10 y auditoría | ✔ las 7 (fase 1, 2A–2D, 3A, 3B) pasan en base local restaurada del respaldo `2026-12-17_antes-3A` y en Supabase (17-dic-2026); no dejan datos |
| Pantallas: "Entre ustedes" en Deudas (saldo, aviso de lo que no tiene acuerdo); lista de acuerdos; nuevo acuerdo (un pago, en pagos o por definir); detalle con aceptar/rechazar/retirar, proponer cambio o cancelar, registrar pago, confirmar o "no lo reconozco", fechas e historial; avisos en tiempo real y en Inicio; pagos de acuerdos en Planeación y en movimientos | ✔ código · typecheck, 18 pruebas unitarias y build OK |
| Pruebas en navegador: 9 nuevas (en total 54, cada una en celular y escritorio) | ✔ 108/108 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 17-dic-2026 (respaldo `2026-12-17_antes-3B`) |
| Prueba de uso con datos ficticios (proponer desde un celular, aceptar desde el otro, pagar y confirmar) | Pendiente (la hacen las dos personas) |

### Entrega 3C — MSI completo y cierre

| Entregable | Estado |
|---|---|
| Decisiones D37–D40 (adelantar MSI como lo diga el banco, devolución con su fecha, la devolución baja el gasto, perdonar como un apoyo) y técnicas de 3C (cadena de planes, anular en orden, límites) | ✔ 17-dic-2026 en `DECISIONES.md`; P11 resuelta por D40 |
| Migración `20261220120000_fase3c_msi.sql`: planes MSI que se cierran y continúan en un plan nuevo enlazado (`installment_plans`: estado `closed`, `origin_plan_id`, `replaces_plan_id`, `closed_on`, `close_reason`, `billed_installments`, `absorbed_amount`); tipos de movimiento `refund` (devolución) y `forgiveness` (perdón); enlaces `transactions.closes_plan_id` y `refund_of_transaction_id`; ciclos de tarjeta y resumen con planes cerrados y adelantos; INV-8f..i; funciones `advance_installment_plan`, `restructure_installment_plan`, `record_refund`, `forgive_agreement`; acuerdos con lo perdonado | ✔ aplicada en Supabase el 17-dic-2026 |
| Pruebas `supabase/tests/fase3c_pruebas.sql`: MSI-00..09 (adelantar, liquidar, anular en orden, reestructurar, devolución parcial y total, anular la compra), REF-01..12, PER-01..08 (D40), SEC-75..82, invariantes INV-1..10 y auditoría | ✔ las 8 (fase 1, 2A–2D, 3A, 3B, 3C) pasan en base local restaurada del respaldo `2026-12-17_antes-3B` (con 3B y 3C aplicadas) y en Supabase (17-dic-2026); TC-01..13 de la 2C siguen pasando; no dejan datos |
| Pantallas: en la tarjeta, "Adelantar o liquidar" y "Reestructurar" en cada MSI vigente, y planes terminados con su motivo; en un gasto, "Registrar devolución" (con mensualidades que quedan si es a meses); las devoluciones no se editan (se anulan) y enlazan a la compra; en el acuerdo, "Perdonar lo que falta" para quien cobra y estado "Perdonado" | ✔ código · typecheck, 18 pruebas unitarias y build OK |
| Pruebas en navegador: 10 nuevas (en total 64, cada una en celular y escritorio) | ✔ 128/128 pasan |
| Ajustes de pantalla de la prueba de uso de la Fase 2 | Esperan los comentarios de la prueba de uso |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 17-dic-2026 (respaldo `2026-12-17_antes-3C`) |
| Prueba de uso con datos ficticios (adelantar un MSI, registrar una devolución, perdonar un acuerdo) | Pendiente (la hace la persona usuaria) |

### Entrega 4A — Tandas que administran

| Entregable | Estado |
|---|---|
| Decisiones D41–D44 y técnicas de 4A (quien crea la tanda la administra, una entrega por ronda, la caja nunca en negativo, anular desde la tanda) | ✔ 17/18-dic-2026 en `DECISIONES.md` |
| Migración `20261221120000_fase4a_tandas.sql`: tablas `tandas`, `tanda_members`, `tanda_turns` (RLS, auditoría, tiempo real); cuenta de custodia `custody_cash` con `held_in_account_id`; titular fondo por tanda; enlaces `transactions.tanda_id`, `tanda_member_id`, `tanda_turn_id`; líneas contables de `custody_receipt`, `tanda_contribution` y `tanda_payout` (Op11–Op14); ningún otro movimiento toca cuentas de una tanda; anular solo quien administra (o cada quien su aportación); conciliación bancaria = saldo propio + caja guardada en la cuenta; revisión INV-4a..f; funciones `create_tanda`, `record_tanda_contribution`, `record_tanda_payout`, `swap_tanda_turns`, `tandas_overview`, `tanda_detail` | ✔ aplicada en Supabase el 18-dic-2026 |
| Pruebas `supabase/tests/fase4a_pruebas.sql`: TND-01 (alta y validaciones), Caso 6 Op11–Op14 centavo por centavo, DSP-09, TND-02..12 (varios turnos, permisos, entrega a una de ustedes, caja sin dinero, anular, no se edita, intercambio, detalle), REC-01..04 (conciliación con custodia), SEC-01..05 y SEC-83..90, idempotencia, INV-4 y auditoría | ✔ las 9 (fase 1, 2A–2D, 3A–3C, 4A) pasan en base local restaurada del respaldo `2026-12-17_antes-3C` (con 3C y 4A aplicadas); ✔ las 9 pasan también en Supabase el 18-dic-2026; no dejan datos |
| Pantallas: Tandas (lista, nueva con orden de turnos, detalle con caja, rondas, participantes y movimientos); registrar aportación (quien administra, cualquiera; la otra persona, la suya), entregar turno con lo real, cambiar turnos, anular; aviso "En tu Débito hay $X de la tanda" en Inicio y en la cuenta; los movimientos de tanda enlazan a su tanda y no se editan; los saldos con una tanda no aparecen como deuda entre ustedes | ✔ código · typecheck y build OK |
| Pruebas en navegador: 8 nuevas (en total 72, cada una en celular y escritorio) | ✔ 144/144 pasan |
| Pruebas unitarias (vitest) | ⚠ no arrancan en esta computadora con Node 26 (falla igual sin los cambios de 4A); pendiente revisar la versión de Node o de vitest |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 18-dic-2026 (respaldo `2026-12-18_antes-4A`) |
| Prueba de uso con datos ficticios (crear una tanda, aportar desde los dos celulares, entregar un turno) | Pendiente |

### Entrega 4B — Calendario, faltantes y cierre

| Entregable | Estado |
|---|---|
| Decisión D45 (cubrir el faltante de la otra persona = saldo entre ustedes) y técnicas de 4B (faltante = ronda vencida sin aportar, entregas en partes, cierre solo si todo está en cero) | ✔ 18-dic-2026 en `DECISIONES.md` |
| Migración `20261222120000_fase4b_tandas_calendario.sql`: calendario calculado por ronda y participante (lo aportado se aplica en orden), faltantes, movimiento `tanda_cover` (cubrir faltante, E.10 y D45) con saldo de quien administra con la persona de fuera, entregas en partes hasta la bolsa, Planeación (aportación = compromiso; por cobrar y turno solo informativos), conciliación de la tanda (esperado, aportado, entregado, caja), cierre (`close_tanda`), INV-4g..i, exportación personal con tandas | ✔ aplicada en Supabase el 18-dic-2026 |
| Pruebas `supabase/tests/fase4b_pruebas.sql`: FAL-01..04 (faltantes y conciliación), PLN-01..06 (Planeación y disponible de quien administra y de quien participa), COV-01..07 y E.10 centavo por centavo (Pedro), D45 (B), PAR-01..05 (entrega en partes), VOID-01, CLS-01..09 (cierre con y sin pendientes), REC-10, EXIT-10..11, SEC-91..94, idempotencia y cifras finales | ✔ las 10 (fase 1, 2A–2D, 3A–3C, 4A, 4B) pasan en base local restaurada del respaldo `2026-12-18_antes-4A` (con 4A y 4B aplicadas); ✔ las 10 pasan también en Supabase el 18-dic-2026; no dejan datos |
| Pantallas: faltantes por ronda y participante, "Cubrir faltante", entrega de lo que falta de una ronda, cuadre de la tanda, "Cerrar tanda" (dice qué falta), aviso de faltante en la lista; en Planeación las fechas de tandas llevan a la tanda y no se confirman ahí | ✔ código · typecheck y build OK |
| Pruebas en navegador: 7 nuevas (en total 79, cada una en celular y escritorio) | ✔ 158/158 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 18-dic-2026 (respaldo `2026-12-18_antes-4B`) |
| Prueba de uso con datos ficticios (faltante, cubrirlo, entregar en partes, cerrar) | Pendiente |

### Entrega 4C — Tandas en las que participas

| Entregable | Estado |
|---|---|
| Decisiones D46 (te entregan menos: queda pendiente; "Dar por perdido" = gasto) y D47 (pasar un pago programado a Tandas reclasifica sus pagos) y técnicas de 4C | ✔ 18-dic-2026 en `DECISIONES.md` |
| Migración `20261223120000_fase4c_tandas_ajenas.sql`: tabla `tanda_shares` (RLS, auditoría, tiempo real); movimientos `tanda_share_contribution`, `tanda_share_payout` y `tanda_share_loss` con su saldo con la tanda; calendario de aportaciones y turnos; Planeación (aportación = compromiso; tu turno = por cobrar); pasar un pago programado (D47); dar por perdido (D46); cierre; INV-4j..m; exportación personal con tandas ajenas; funciones `create_tanda_share`, `record_tanda_share_contribution`, `record_tanda_share_payout`, `write_off_tanda_share`, `close_tanda_share`, `tanda_shares_overview`, `tanda_share_detail` | ✔ aplicada en Supabase el 18-dic-2026 |
| Pruebas `supabase/tests/fase4c_pruebas.sql`: TND-20..28 (alta y validaciones, aportar antes y después del turno, turno recibido antes de terminar = deuda con la tanda, compromisos y por cobrar en Planeación, permisos, no se edita), D46 (entrega menor, límite y gasto en Intereses y comisiones), CLS-20..22, D47 (uno se reclasifica, el conciliado se queda), LST-01, EXIT-20, SEC-95..98, idempotencia, invariantes y auditoría | ✔ las 11 (fase 1, 2A–2D, 3A–3C, 4A–4C) pasan en base local restaurada del respaldo `2026-12-18_antes-4B` (con 4B y 4C aplicadas); ✔ las 11 pasan también en Supabase el 18-dic-2026; no dejan datos |
| Pantallas: sección "Tandas en las que participas" en Tandas; alta (quién organiza, tus turnos); detalle con saldo ("La tanda te debe" / "Le debes a la tanda"), rondas, atrasos y movimientos; registrar aportación, "Recibí mi turno", "Dar por perdido", "Cerrar tanda", anular; "Pasar a Tandas" desde un pago programado tuyo; en Deudas, lo que le debes a una tanda; en Planeación e Inicio las fechas llevan a la tanda; la cuenta "Tanda X" lleva a su tanda | ✔ código · typecheck y build OK |
| Pruebas en navegador: 10 nuevas (en total 89, cada una en celular y escritorio) | ✔ 178/178 pasan |
| Ajustes de pantallas por las pruebas de uso de las Fases 2 y 3 | Sin comentarios recibidos todavía |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 18-dic-2026 (respaldo `2026-12-18_antes-4C`) |
| Prueba de uso con datos ficticios (entrar a una tanda, aportar, recibir el turno, pasar un pago programado) | Pendiente |

## Fase 5 — Metas y simulador (plan: `PLAN_FASE_5.md`)

### Entrega 5A — Metas y compras futuras

| Entregable | Estado |
|---|---|
| Decisiones D13 y D48–D50 y técnicas de 5A (metas de las dos con titular "Ahorro común", lo ahorrado, ritmo, cerrar, 24 horas) | ✔ 18-dic-2026 en `DECISIONES.md` |
| Migración `20261224120000_fase5a_metas.sql`: tabla `savings_goals` (RLS, auditoría, tiempo real); apartados enlazados a una meta y cuentas de ahorro dedicadas; reglas en cualquier camino (trigger de apartados); lo ahorrado, lo que falta, porcentaje y ritmo por quincena calculados en la base; estados; "Lo pienso 24 horas"; "Ya lo compré" (gasto nuevo o enlazado + liberar en una operación); INV-5a..d; exportación personal con metas; funciones `create_savings_goal`, `update_savings_goal`, `set_savings_goal_status`, `set_goal_thinking`, `allocate_to_goal`, `set_goal_account`, `purchase_savings_goal`, `goals_overview`, `goal_detail` | ✔ aplicada en Supabase el 18-dic-2026 |
| Pruebas `supabase/tests/fase5a_pruebas.sql`: META-01..09 (alta y validaciones, apartar y dedicar, ritmo 714.29, permisos, estados, 24 horas, comprar registrando y enlazando, quitar cuenta), D48 (cuánto lleva cada una), D50 y D7 en el disponible, LST-05, EXIT-30, SEC-100..104, idempotencia, INV-5 y auditoría | ✔ las 12 (fase 1, 2A–2D, 3A–3C, 4A–4C, 5A) pasan en base local restaurada del respaldo `2026-12-18_antes-4C` (con 4C y 5A aplicadas); ✔ las 12 pasan también en Supabase el 18-dic-2026; no dejan datos |
| Pantallas: Metas (lista con avance y ritmo, nueva, detalle con lo ahorrado por persona, apartar, dedicar cuenta, editar, pausar, cumplir, descartar con o sin liberar, "Lo pienso 24 horas", "Ya lo compré"); en Inicio la meta principal y el aviso de las 24 horas; en la cuenta, el apartado enlaza a su meta y la cuenta dedicada lo indica; Metas en el menú | ✔ código · typecheck y build OK |
| Pruebas en navegador: 10 nuevas (en total 99, cada una en celular y escritorio) | ✔ 198/198 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 18-dic-2026 (respaldo `2026-12-18_antes-5A`) |
| Prueba de uso con datos ficticios (crear una meta, apartar, dedicar una cuenta, comprar) | Pendiente |

### Entrega 5B — Proyección y simulador de compras

| Entregable | Estado |
|---|---|
| Decisiones técnicas de 5B (proyección, colchón por vista, veredicto, alternativas, ¿qué pasa si…?) | ✔ 18-dic-2026 en `DECISIONES.md` (el colchón de "Juntos" queda por confirmar) |
| Migración `20261225120000_fase5b_simulador.sql`: colchón por titular (`set_safety_cushion`); `projection` (25 quincenas con inicio, ingresos, compromisos, cierre, punto más bajo y colchón); `what_if` (escenario hipotético con y sin); `simulate_purchase` (contado, tarjeta, MSI, crédito, esperar y ahorrar, con veredicto y razones). Solo lectura (STABLE); nada se guarda salvo el colchón | ✔ aplicada en Supabase el 18-dic-2026 |
| Pruebas `supabase/tests/fase5b_pruebas.sql`: SIM-01 (cierre de cada quincena = disponible proyectado, en las 4 vistas), SIM-02..15 (quincenas, punto más bajo, colchón, ¿qué pasa si…?, tarjeta, MSI con redondeo, crédito, esperar, veredictos, vistas, tandas y acuerdos), CASO 8 al centavo, SIM-NW (nada se escribe), SEC-110..115 | ✔ las 13 (fase 1, 2A–2D, 3A–3C, 4A–4C, 5A, 5B) pasan en base local restaurada del respaldo `2026-12-18_antes-5A` (con 5A y 5B aplicadas); ✔ las 13 pasan también en Supabase el 18-dic-2026; no dejan datos |
| Pantallas: Proyección (desde Planeación; Yo / la otra persona / Juntos / Ahorro común; punto más bajo, colchón y cambiarlo, quincenas con su detalle) con "¿Qué pasa si…?"; Simular una compra (en Más y desde una compra futura, que llena el importe y la forma de pago) con las cinco alternativas, su veredicto y sus razones | ✔ código · typecheck y build OK |
| Pruebas en navegador: 5 nuevas (en total 104, cada una en celular y escritorio) | ✔ 208/208 pasan (en una corrida previa falló una vez la de acuerdos en Planeación; pasó al repetirla) |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 18-dic-2026 (respaldo `2026-12-18_antes-5B`) |
| Prueba de uso con datos ficticios (ver la proyección, cambiar el colchón, probar un ¿qué pasa si…?, simular una compra) | Pendiente |

### Entrega 5C — Escenarios guardados y cierre de la fase

| Entregable | Estado |
|---|---|
| Decisiones técnicas de 5C (escenarios guardados, entonces contra hoy, comparar, exportación) | ✔ 18-dic-2026 en `DECISIONES.md` |
| Migración `20261226120000_fase5c_escenarios.sql`: tabla `purchase_scenarios` (RLS, auditoría, tiempo real, sin escritura directa); funciones `save_purchase_scenario`, `purchase_scenarios`, `purchase_scenario_detail` (entonces contra hoy), `compare_purchase_scenarios`, `delete_purchase_scenario`; exportación personal con escenarios | ✔ aplicada en Supabase el 18-dic-2026 |
| Pruebas `supabase/tests/fase5c_pruebas.sql`: SCN-01 (guardar, validaciones, idempotencia, no toca el libro), SCN-02 (entonces −3,000 → hoy 2,000; fecha pasada), SCN-03 (comparar: +4,000; compras distintas no), SCN-04 (borrar y auditoría), SCN-05 (permisos y aislamiento), SCN-06 (exportación), INV | ✔ las 14 (fase 1, 2A–2D, 3A–3C, 4A–4C, 5A–5C) pasan en base local restaurada del respaldo `2026-12-18_antes-5B` (con 5B y 5C aplicadas); ✔ las 14 pasan también en Supabase el 18-dic-2026; no dejan datos |
| Pantallas: "Guardar escenario" en el simulador; Escenarios guardados (lista, filtrada por compra futura desde la meta); detalle con entonces contra hoy y borrar; comparar dos | ✔ código · typecheck y build OK |
| Pruebas en navegador: 7 nuevas (en total 111, cada una en celular y escritorio) | ✔ 222/222 pasan |
| Ajustes de pantallas por las pruebas de uso de las Fases 2, 3 y 4 | Sin comentarios recibidos todavía |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 18-dic-2026 (respaldo `2026-12-18_antes-5C`) |
| Prueba de uso en sus celulares con datos ficticios (crear una meta, apartar, simular una compra a meses, guardarla y comprarla) | Pendiente |

## Fase 6 — Despensa (plan: `PLAN_FASE_6.md`)

### Entrega 6A — Inventario y lista de compras

| Entregable | Estado |
|---|---|
| Decisiones D51–D54 y técnicas de 6A (categorías, productos y existencia, "Tengo X", lista de compras, permisos, exportación) | ✔ 18-dic-2026 en `DECISIONES.md` |
| Migración `20261227120000_fase6a_despensa.sql`: tablas `pantry_categories`, `pantry_items`, `pantry_movements`, `shopping_lists`, `shopping_list_items` (RLS, auditoría, tiempo real, sin escritura directa); 10 categorías iniciales por espacio; existencia = suma de movimientos; funciones `create_pantry_category`, `update_pantry_category`, `create_pantry_item`, `update_pantry_item`, `set_pantry_quantity`, `pantry_overview`, `pantry_item_detail`, `add_to_shopping_list`, `update_shopping_list_item`, `remove_shopping_list_item`, `shopping_list`; INV-6; exportación personal con despensa | ✔ aplicada en Supabase el 18-dic-2026 |
| Pruebas `supabase/tests/fase6a_pruebas.sql`: DES-01..08 (alta y validaciones, existencia = suma de movimientos, "Tengo X", no quedar en negativo, hace falta, lista con texto libre, permisos, archivar), IDEM-6a, SEC-120..126, EXIT-31, el libro no cambia, auditoría e INV | ✔ las 15 (fase 1, 2A–2D, 3A–3C, 4A–4C, 5A–5C, 6A) pasan en base local restaurada del respaldo `2026-12-18_antes-5C` (con 5C y 6A aplicadas); ✔ las 15 pasan también en Supabase el 18-dic-2026; no dejan datos (quedan solo las 10 categorías iniciales de la despensa en el espacio) |
| Pantallas: Despensa en el menú Más (por categoría, existencia, "hace falta", "en la lista", búsqueda, archivados; ver la de la otra persona sin cambiarla); agregar producto; detalle con "¿Cuánto tienes?", agregar a la lista, editar, archivar e historial con lo que quedó; Lista de compras (sugerencias de lo que hace falta, marcar comprado, quitar, agregar de la despensa o texto libre); categorías de la despensa | ✔ código · typecheck y build OK |
| Pruebas en navegador: 6 nuevas (en total 117, cada una en celular y escritorio) | ✔ 234/234 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 18-dic-2026 (respaldo `2026-12-18_antes-6A`) |
| Prueba de uso con datos ficticios (agregar productos, corregir la existencia, armar la lista) | Pendiente |

### Entrega 6B — Visitas al súper ligadas a su gasto

| Entregable | Estado |
|---|---|
| Decisiones técnicas de 6B (visita, precios, registrar visita y gasto, enlazar, gasto anulado o corregido, lista, exportación) | ✔ 18-dic-2026 en `DECISIONES.md` |
| Migración `20261228120000_fase6b_visitas.sql`: tablas `shopping_trips`, `shopping_trip_items`, `shopping_trip_transactions` (RLS, auditoría, tiempo real, sin escritura directa; un gasto en una sola visita); funciones `create_shopping_trip` (con pagos en la misma operación), `update_shopping_trip`, `add_shopping_trip_items`, `remove_shopping_trip_item`, `link_shopping_trip_expense`, `unlink_shopping_trip_expense`, `shopping_trips`, `shopping_trip_detail`, `linkable_trip_expenses`; el enlace sigue al gasto corregido; la lista oculta lo que ya entró en una visita; historial del producto con su visita y precio; INV-6b, 6e y 6f; exportación con visitas | ✔ aplicada en Supabase el 18-dic-2026 |
| Pruebas `supabase/tests/fase6b_pruebas.sql`: VIS-01 (validaciones), CASO 9 al centavo (850 una vez, disponible −250, tarjeta 600, arroz +2 kg, diferencia 30), VIS-02 (gastos con fecha de la visita, lista, historial), IDEM-6b, prueba de cierre "visita + movimiento = un gasto" (registrar, enlazar, quitar y volver a enlazar), VIS-03..05 (enlazar, un gasto en dos visitas, gasto ajeno o anulado), VIS-06 (corregir y anular), VIS-07 (sin precios), VIS-08 (editar, agregar y quitar productos, no quedar en negativo), VIS-09 y SEC-130..136 (permisos y aislamiento), EXIT-32, auditoría e INV | ✔ las 16 (fase 1, 2A–2D, 3A–3C, 4A–4C, 5A–5C, 6A, 6B) pasan en base local restaurada del respaldo `2026-12-18_antes-6A` (con 6A y 6B aplicadas); ✔ las 16 pasan también en Supabase el 18-dic-2026; no dejan datos |
| Pantallas: Visitas (lista con gasto y diferencia; ver las de la otra persona sin cambiarlas); Registrar visita (productos de la despensa o nuevos, cantidad y precio opcional; desde la lista llega con lo tachado; uno o varios pagos, o enlazar después); detalle (gastado contra anotado, aviso de gasto anulado, quitar y agregar productos, enlazar un gasto ya capturado, quitar enlaces, editar); en el gasto, "Visita al súper del …"; en el historial del producto, la visita y el precio. "Despensa" en la barra lateral de escritorio (faltaba desde 6A) | ✔ código · typecheck y build OK |
| Pruebas en navegador: 4 nuevas (en total 121, cada una en celular y escritorio) | ✔ 242/242 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 18-dic-2026 (respaldo `2026-12-18_antes-6B`) |
| Prueba de uso con datos ficticios (registrar una visita con dos pagos desde la lista, enlazar un gasto ya capturado) | Pendiente |

### Entrega 6C — Consumo, desperdicio, historial y cierre de la fase

| Entregable | Estado |
|---|---|
| Decisiones técnicas de 6C (consumo, desperdicio con valor estimado, indicadores, precio en el tiempo, exportación) | ✔ 18-dic-2026 en `DECISIONES.md` |
| Migración `20261229120000_fase6c_consumo.sql`: tabla `waste_records` (RLS, auditoría, tiempo real, sin escritura directa); funciones `consume_pantry_item` ("Usé…" y "Se acabó"), `record_waste` (solo con confirmación), `void_waste_record`, `pantry_insights`; el detalle del producto con precios y desperdicio; INV-6g y 6h; exportación con desperdicio | ✔ aplicada en Supabase el 19-dic-2026 |
| Pruebas `supabase/tests/fase6c_pruebas.sql` con cifras escritas antes: CON-01/02 (usé, se acabó, no pasar de la existencia), CON-03/04 (desperdicio solo con confirmación, 3 × 5.00 = 15.00, sin precio sin valor, anular), IDEM-6c, CON-05 (frecuentes, consumo de leche 10 l = 280.00, desperdicio 15.00, precios 28 y 25 por litro, periodo), CON-06 (súper por mes: dic 600, nov 500 = suma de gastos enlazados vigentes), el dinero no cambia, CON-07 y SEC-140..145 (permisos y aislamiento), EXIT-33, auditoría e INV | ✔ las 17 (fase 1, 2A–2D, 3A–3C, 4A–4C, 5A–5C, 6A–6C) pasan en base local restaurada del respaldo `2026-12-18_antes-6B` (con 6B y 6C aplicadas); ✔ las 17 pasan también en Supabase el 19-dic-2026; no dejan datos |
| Pantallas: en el producto, "¿Usaste algo?" (Usé… y Se acabó con confirmación), "Se echó a perder…" (cantidad, motivo, nota, valor estimado y confirmación), anular un desperdicio desde el historial y precios anotados; "Se acabó" desde la lista de la despensa; Historial de la despensa (lo que más compras, consumes y desperdicias, y el súper por mes; por persona y periodo) | ✔ código · typecheck y build OK |
| Pruebas en navegador: 4 nuevas (en total 125, cada una en celular y escritorio) | ✔ 250/250 pasan |
| Ajustes de pantallas por las pruebas de uso de las fases anteriores | Sin comentarios recibidos todavía |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 19-dic-2026 (respaldo `2026-12-19_antes-6C`) |
| Prueba de uso en sus celulares con datos ficticios (armar el primer inventario, hacer una lista, registrar una visita con su gasto, consumir y marcar algo desperdiciado) | Pendiente |

## Fase 7 — Asistente y automatización (plan: `PLAN_FASE_7.md`)

Plan aprobado el 19-dic-2026 (D18, D55–D57).

### Entrega 7A — Avisos y recordatorios

| Entregable | Estado |
|---|---|
| Decisiones técnicas de 7A (qué y a quién, ventana, bandeja y ajustes, "hoy toca", celular, claves, tarea diaria) | ✔ 19-dic-2026 en `DECISIONES.md` |
| Migración `20261230120000_fase7a_avisos.sql`: tablas `notifications`, `reminder_settings`, `financial_reminders`, `push_subscriptions` (RLS, auditoría, sin escritura directa); generación de avisos sin duplicar; bandeja, leer y descartar; ajustes; recordatorios propios; dispositivos; `push_outbox`/`push_report` solo para el servidor; exportación con recordatorios y ajustes; la auditoría ya no guarda claves de dispositivos | ✔ aplicada en Supabase el 19-dic-2026 |
| Pruebas `supabase/tests/fase7a_pruebas.sql` con cifras escritas antes (hoy = 14 dic 2026): AVI-01 (cada tipo con su fecha y anticipación: A recibe 7, B 2), AVI-02 (destinatarios y RLS), AVI-03 (sin duplicados al correr varias veces, idempotencia), AVI-04 (ajustes), AVI-05 (acuerdos: propuesta, pago pendiente 1,000 → 600 tras pagar 400, confirmar), AVI-06 (celular: "Tienes 9 avisos nuevos. 3 vencen hoy o ya vencieron.", sin importes ni nombres, no se envía dos veces, dispositivos borrados), AVI-07 (leer y descartar), AVI-08 (confirmar lo retira), AVI-09 (tarjeta y repetición), AVI-10 (recordatorios y "avisar no escribe en el libro"), SEC-150..159, EXIT-34, auditoría e invariantes | ✔ las 18 (fase 1 a 7A) pasan en base local restaurada del respaldo `2026-12-19_antes-6C` (con 6C y 7A aplicadas); ✔ las 18 pasan también en Supabase el 19-dic-2026; no dejan datos |
| Edge Function `supabase/functions/send-push` (solo entrega lo que prepara la base) y migración de la tarea diaria (`pg_cron` 8:00 de México) | ✔ 19-dic-2026: claves VAPID y secreto compartido como secretos de Supabase y en el Vault (fuera del repositorio); función publicada (rechaza llamadas sin el secreto, 401); `pg_cron` y `pg_net` activados; tarea `financia-avisos-diarios` (`0 14 * * *`) activa; recorrido completo probado (generación + llamada por `pg_net` → 200) |
| Pantallas: campana con avisos sin leer en el encabezado, avisos en Inicio, bandeja (ver, descartar, marcar todo), ajustes por tipo (anticipación y celular), activar notificaciones en este dispositivo (con instrucciones para iPhone), mis recordatorios (alta, cambio, archivo); el aviso "hoy toca" abre la confirmación prellenada | ✔ código · typecheck y build OK |
| Service worker: recibe la notificación y abre la bandeja (`public/push-sw.js`) | ✔ publicado con la app |
| Clave pública `VITE_VAPID_PUBLIC_KEY` en Vercel (sin ella, la app dice que las notificaciones aún no están activadas) | Pendiente: se agrega en el panel de Vercel |
| Pruebas en navegador: 6 nuevas (en total 131, cada una en celular y escritorio) | ✔ 262/262 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 19-dic-2026 (respaldo `2026-12-19_antes-7A`) |
| Prueba con un celular real (Android y iPhone con la app instalada) | Pendiente |

### Entrega 7B — Cierre semanal

| Entregable | Estado |
|---|---|
| Decisiones técnicas de 7B (ingresos y gastos, apoyos, compromisos, no planeado, metas, semana por omisión, aviso) | ✔ 19-dic-2026 en `DECISIONES.md` (por confirmar con ustedes) |
| Migración `20261231120000_fase7b_cierre.sql`: tabla `financial_checkins` (RLS, auditoría, aviso en vivo); `weekly_review` por vista (tu dinero, la otra persona, "Juntos", ahorro común) y semana; marcar como revisada con nota y foto de cifras; historial de revisiones; aviso "Tu cierre de la semana está listo"; tipo de aviso "Cierre semanal" en los ajustes; al apagar un tipo de aviso, sus pendientes salen de la bandeja; exportación con revisiones | ✔ aplicada en Supabase el 19-dic-2026 |
| Migración `20261231130000_fase7b_tarea_domingo.sql` (tarea del domingo 18:00 de México) | ✔ aplicada el 19-dic-2026; tarea `financia-cierre-domingo` (`0 0 * * 1`) activa |
| Pruebas `supabase/tests/fase7b_pruebas.sql` con cifras escritas antes (Caso 10: entraron $10,000, salieron $4,850, 2 de 3 cubiertos, pendiente Internet $600, renta sin diferencia, $850 no planeados): CIE-01..08 (vistas, semana que cruza mes y año, anulados, aportaciones al ahorro común que no son gasto, foto de cifras, aviso del domingo), SEC-160..165, EXIT-35; ajuste de `fase7a_pruebas.sql` para el nuevo tipo de aviso | ✔ las 19 (fase 1 a 7B) pasan en base local restaurada del respaldo `2026-12-19_antes-7A`; ✔ las 19 pasan también en Supabase el 19-dic-2026; no dejan datos |
| Pantalla "Cierre semanal" (menú y Más): resumen en palabras, por categoría, lo programado, lo no planeado, disponible y próximos 14 días, ahorro común, metas, súper; semana anterior/siguiente; marcar como revisada con nota; ver las cifras guardadas | ✔ código · typecheck y build OK |
| Pruebas en navegador: 3 nuevas (en total 134, cada una en celular y escritorio) | ✔ 268/268 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 19-dic-2026 (respaldo `2026-12-19_antes-7B`) |

### Entrega 7C — Pregúntale a FINANCIA

**Parte 1 — Preguntas guiadas (sin IA)**

| Entregable | Estado |
|---|---|
| Decisiones técnicas (preguntas guiadas, qué cuenta en cada respuesta, "corresponde aportar", "solo cita cifras") | ✔ 19-dic-2026 en `DECISIONES.md` |
| Migración `20270101120000_fase7c_asistente.sql`: `assistant_answer` (solo lectura) con 8 preguntas, vista "Yo"/"Juntos", "no hay información suficiente" cuando falta; comprobador de cifras `asst_unbacked_amounts` | ✔ aplicada en Supabase el 19-dic-2026 |
| Pruebas `supabase/tests/fase7c_pruebas.sql` con cifras escritas antes (hoy = 21 dic 2026): ASI-01 disponible 11,250 ("Juntos" 15,250), ASI-02 antes de la quincena 4,600 (vencido 600), ASI-03 comprar 1,500 → saldo más bajo 2,500 (colchón 3,000; 4,500 → −500), ASI-04 deudas en orden sin recomendar, ASI-05 ahorro común 1,300 y Viaje 25%, ASI-06 esta semana 4,000 + 600 de antes, ASI-07/08 aportaciones sin inventar reparto, ASI-09 toda cifra del texto tiene respaldo y una inventada se detecta, ASI-10 sin información suficiente y "preguntar no escribe", SEC-170/171 | ✔ las 20 (fase 1 a 7C) pasan en base local restaurada del respaldo `2026-12-19_antes-7A`; ✔ las 20 pasan también en Supabase el 19-dic-2026; no dejan datos |
| Pantalla "Pregúntale a FINANCIA" (menú "Preguntar" y Más): preguntas como botones, búsqueda por palabras, "Yo"/"Juntos", importe para "¿Puedo comprar?", enlace a la pantalla de cada tema | ✔ código · typecheck y build OK |
| Pruebas en navegador: 3 nuevas (en total 137, cada una en celular y escritorio) | ✔ 274/274 pasan |
| Respaldo previo + aplicar en Supabase + pruebas remotas + publicar | ✔ 19-dic-2026 (respaldo `2026-12-19_antes-7C`) |

**Parte 2 — Preguntas libres con IA:** ✘ descartada el 26-dic-2026 (D58: sin IA y sin suscripciones). En su lugar, base de conocimientos: preguntas guiadas y manual de uso.

### Manual de uso (base de conocimientos, D58)

| Entregable | Estado |
|---|---|
| Manual en infografía `docs/manual/index.html` y su PDF `docs/manual/Manual_FINANCIA.pdf` (7 páginas) | ✔ 26-dic-2026 |
| Pantalla "Manual de uso" en la app (`/manual`, menú y Más) con el mismo contenido y botón "Descargar el manual en PDF" (`public/manual/Manual_FINANCIA.pdf`) | ✔ código · typecheck y build OK |
| Pruebas en navegador: 1 nueva (en total 138, cada una en celular y escritorio) | ✔ 276/276 pasan |

### Ajuste — Cambiar el nombre de un participante de fuera (26-dic-2026)

| Entregable | Estado |
|---|---|
| Migración `20270102120000_renombrar_contacto.sql`: `rename_counterparty` (no mueve dinero; renombra también "Saldo con …") | ✔ aplicada en Supabase el 27-dic-2026 (respaldo `2026-12-27_antes-renombrar`) |
| Botón "Cambiar nombre" en el detalle de la tanda | ✔ código · typecheck y build OK |
| Pruebas `supabase/tests/contactos_pruebas.sql` (CON-01..05) y 1 prueba en navegador | ✔ las 21 suites pasan en local y en Supabase (sin dejar datos); ✔ 278/278 en navegador. Se acotaron dos comprobaciones de fase7a/fase7b al espacio de prueba, porque ya hay avisos reales |
