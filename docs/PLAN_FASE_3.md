# FINANCIA — Plan de la Fase 3 (Deudas y acuerdos)

**Estado:** **aprobado** por el propietario (17-dic-2026) · **Fecha:** 17 de diciembre de 2026
**Base:** `PROPUESTA_ARQUITECTURA_FINANCIA.md` v0.2 (secciones C.4, D, E.3 Op9, M.1), Módulos 4 y 5 y reglas 6.7–6.9 del Documento Maestro, y las decisiones vigentes en `DECISIONES.md`.
**Requiere:** Fase 2 cerrada (falta solo la prueba de uso con datos ficticios). Decisiones D15 y D34–D36 tomadas el 17-dic-2026.

## 1. Objetivo

Que cada persona vea **cuánto debe, a quién, cuánto es capital y cuánto intereses, y cuándo le toca pagar**, y que lo que se deben entre ustedes dos quede **documentado en un acuerdo aceptado por ambas personas**, con su calendario, sus pagos confirmados y su historial.

Todo sigue las reglas de siempre: los cálculos viven en la base, cada pago es un movimiento normal del libro (no hay "tablas de pagos" con importes propios) y nada cambia sin quedar en el historial.

## 2. Lo que ya existe y lo que falta

| Ya existe (Fase 2) | Falta (Fase 3) |
|---|---|
| Cuentas de préstamo bancario (`loan`) y deudas con otras personas fuera del espacio (`external_balance`) con su saldo | Datos de la deuda: acreedor, tasa, plazo, periodicidad, pago, fechas, estado. Desglose de cada pago en **capital e intereses**. Calendario de pagos en la planeación |
| Tarjetas con cortes, pagos y MSI mínimo (alta, mensualidades, MSI que ya tenías) | **MSI completo:** adelantar mensualidades o liquidar el plan, devolución/cancelación de la compra, reestructura |
| Saldo entre ustedes: "Le presté", "Pagué su tarjeta o préstamo", "Me devolvió" | **Acuerdos:** qué se debe, por qué, cómo y cuándo se paga; propuesta → aceptación o rechazo; "Por definir"; cambios con nueva aceptación; pagos confirmados por quien recibe; historial |
| Pantalla de cuentas con deudas mezcladas | Pantalla **Deudas** (entra a la barra de navegación del celular, como prevé la propuesta) |

## 3. Entregas

Tres entregas. Cada una se puede usar por sí sola y pide autorización para: respaldo → migración → pruebas SQL → commit/push → publicación.

### Entrega 3A — Deudas con capital e intereses
- **Ficha de la deuda** (tabla `debts`, una por cuenta de préstamo, tarjeta o deuda externa): acreedor, responsable económico (la persona o el fondo común), importe original, fecha de contratación y de vencimiento, tasa anual (opcional, solo informativa), periodicidad, pago acordado, estado (vigente, liquidada, en atraso).
- **Pagar una deuda:** un solo movimiento con tres partes: sale el total de tu cuenta; el **capital** baja la deuda; los **intereses** (y comisiones/IVA) son gasto. El desglose se captura como lo dice el banco, con sugerencia si hay tasa (D35).
- **Calendario:** el pago periódico aparece en Planeación y en el disponible como compromiso (con fecha y "vencido" si no se pagó, igual que las programaciones de la 2B).
- **Pantalla Deudas:** total que debes y a quién; por deuda: saldo, capital pagado, intereses pagados, próximo pago, historial de pagos; aviso de pago próximo en Inicio.
- Las tarjetas aparecen en Deudas (con su información de la 2C); no se duplica nada.

**Pruebas:** DEU-01 a DEU-10 (pago con desglose, saldo resultante, intereses como gasto, deuda liquidada, atraso, calendario en disponible, deuda del fondo común), invariantes, aislamiento SEC-53+, idempotencia.

### Entrega 3B — Acuerdos entre ustedes
- **Acuerdo** (tablas `financial_agreements`, `agreement_schedules`, `agreement_events`): explica un saldo entre ustedes. Incluye concepto, quién debe y a quién, importe, forma de pago (un pago, pagos fijos con calendario, o **"Por definir"**), fechas y notas.
- **Estados:** propuesto → aceptado o rechazado; aceptado → cumplido o cancelado (de común acuerdo); "Por definir" mientras no haya fecha ni forma de pago.
- **Aceptación:** solo la otra persona acepta o rechaza (quien propone no puede). Queda registrado quién, cuándo y qué versión aceptó.
- **Cambios:** cambiar importe, fechas o forma de pago de un acuerdo aceptado crea una nueva versión que se tiene que volver a aceptar (D15). Mientras tanto sigue valiendo la versión anterior.
- **Pagos:** cada pago es un "Me devolvió" o "Le pagué" (ya existen) enlazado al acuerdo. El pago cuenta al registrarse y **quien recibe lo confirma** después; si no lo reconoce, lo marca para que se corrija (D34). Sin intereses entre ustedes (D36).
- **Relación con el saldo:** un acuerdo no mueve dinero; explica el saldo que ya existe (por ejemplo el Caso 5: "pagué tu préstamo con mi tarjeta" deja dos obligaciones distintas — la deuda de tu tarjeta con el banco y lo que la otra persona te debe —, y el acuerdo dice cómo se va a devolver). La app avisa si hay saldo entre ustedes sin acuerdo.
- **Planeación:** las fechas de un acuerdo aceptado son compromiso para quien paga; para quien cobra aparecen como "por cobrar", **sin contar en su disponible** (D23). Lo "Por definir" no genera compromisos (D23).
- **Avisos en tiempo real:** "Te propusieron un acuerdo", "Aceptó / rechazó tu acuerdo", "Confirma este pago".
- La **exportación personal** al salir incluye los acuerdos y sus eventos (sección L).

**Pruebas:** ACU-01 a ACU-15 (proponer, aceptar, rechazar, solo la contraparte acepta, cambio con nueva aceptación, "Por definir" sin compromisos, pagos parciales, confirmación, cumplido al llegar a cero, cancelación, Caso 5 completo con acuerdo), concurrencia (dos aceptaciones), idempotencia, aislamiento, salida (EXIT con acuerdos).

### Entrega 3C — MSI completo y cierre de la fase
- **Adelantar mensualidades o liquidar** un MSI: el pago extra a la tarjeta se marca explícitamente como adelanto de ese plan (D29 dice que un pago de más, sin marcarlo, no adelanta MSI). Las mensualidades restantes bajan o el plan termina.
- **Devolución o cancelación** de una compra a MSI: el plan se cancela y la tarjeta refleja el saldo devuelto.
- **Reestructura** (cuando el banco cambia el plazo): se cierra el plan y se crea otro con lo que quedaba, enlazados.
- Ajustes de pantalla que salgan de la prueba de uso de la Fase 2.
- **Prueba de uso** de deudas y acuerdos con datos ficticios en sus celulares.

**Pruebas:** MSI-01 a MSI-08, TC-01 a TC-13 siguen pasando, invariantes INV-1 a INV-8.

## 4. Cómo se comprueba que el dinero cuadra

Igual que en la Fase 2: reglas en la base que rechazan lo que no cuadra; casos con cifras escritas antes de programar (el Caso 5 y un préstamo bancario con intereses, centavo por centavo); `check_ledger_invariants` después de cada prueba y de cada restauración; pruebas en transacciones que se revierten, con "hoy" fijo.

## 5. Qué no entra en la Fase 3

Gastos compartidos y "dividir un gasto" (D3b, pospuesta) · aportaciones de ambas personas a una meta (Fase 5) · simulaciones de deuda: "¿qué pasa si adelanto pagos?", comparar créditos, CAT (Fase 5, simulador) · intereses calculados automáticamente por la app (D8 sigue vigente: los intereses se registran como los cobra el banco) · tandas (Fase 4) · notificaciones push y recordatorios fuera de la app (Fase 7).

## 6. Riesgos y cómo se manejan

| Riesgo | Manejo |
|---|---|
| Los acuerdos se sienten burocráticos y no se usan | Crear un acuerdo toma 3 datos; "Por definir" es válido; la app lo sugiere solo cuando ya hay saldo entre ustedes |
| Desglose capital/intereses equivocado | El desglose siempre se puede ver y corregir antes de guardar; la deuda se concilia con el estado de cuenta del banco (2D) |
| Un acuerdo cambia sin que la otra persona se entere | Cambios con nueva aceptación (D15) y aviso en tiempo real; todo en `agreement_events` |
| La fase crece | Tres entregas; simulaciones y gastos compartidos quedan fuera explícitamente |

## 7. Preguntas resueltas (17-dic-2026)

1. **D15 · Cambiar un acuerdo aceptado requiere nueva aceptación.** Mientras no se acepta, sigue valiendo la versión anterior.
2. **D34 · Los pagos entre ustedes cuentan al registrarse** y quien recibe los confirma después.
3. **D35 · El desglose capital/intereses se captura como lo dice el banco**, con sugerencia prellenada si la deuda tiene tasa.
4. **D36 · Los acuerdos entre ustedes no llevan intereses.**
