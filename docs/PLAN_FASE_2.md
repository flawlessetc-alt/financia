# FINANCIA — Plan de la Fase 2 (MVP financiero)

**Estado:** **aprobado** por el propietario (13-dic-2026) · **Fecha:** 13 de diciembre de 2026
**Base:** `PROPUESTA_ARQUITECTURA_FINANCIA.md` v0.2 (secciones C, E, F, G, H, M) y las decisiones del 13-dic-2026 en `DECISIONES.md`.

## 1. Objetivo

Que cada persona pueda registrar su dinero (cuentas, ingresos, gastos, tarjetas y MSI), ver **cuánto puede usar hasta su próximo ingreso** y llevar el **historial del ahorro en común**, con cálculos hechos en la base de datos y comprobados con casos con cifras.

## 2. Cómo cambian el diseño las decisiones de hoy

| Decisión | Efecto en la Fase 2 |
|---|---|
| D3a · Habrá ahorro en común | Se pueden crear cuentas del titular "Fondo común" (ya existe en cada espacio). Pantalla de **historial del ahorro común**: saldo en el tiempo y aportaciones de cada persona por mes |
| D3a-bis · Aportar es traspaso | "Aportar al ahorro común" y "Retirar del ahorro común" no cuentan como gasto ni ingreso; aparecen en la sección "Traspasos" |
| D3b · Pospuesta | **No** se construyen las modalidades de gasto compartido (reparto con reembolso, gasto del fondo pagado por una persona). Todo gasto es de quien lo paga |
| D3c · Caso por caso | Sin porcentaje por defecto. La opción "dividir" se pospone con D3b (sección 7) |
| D22 · Apoyo = gasto e ingreso | El apoyo usa categorías de gasto e ingreso marcadas "entre integrantes". La vista personal las muestra; la vista "Juntos" las omite. Cuadra por titular: A (cuenta −, gasto +) · B (cuenta +, ingreso −) |
| D4, D4b, D5, D7, D9, D23 | Fórmulas de disponible de la sección F.1: horizonte personal = próximo ingreso de la persona incluyendo ese día; vistas "Juntos" y "Ahorro común" = **fin de mes**; sin crédito; sin ahorro; lo que te deben y los importes "Por definir" no cuentan; lo vencido sí |
| D6, D21, D8 | Tarjetas con ciclos, MSI completo en la fecha de compra con mensualidades por ciclo, alta de MSI que ya existían, intereses capturados del estado de cuenta |
| D10, D2 | Editar con historial hasta conciliar; después, anular y reemplazar. Solo quien registró (o la persona dueña de la cuenta) edita; la otra persona propone una corrección |
| D16 | Respaldo **antes de cada migración** de esta fase |

Se mantienen del MVP aprobado: **saldo entre ustedes** para préstamos y pagos de lo que se debía (no para gastos repartidos), y **tarjetas básicas**.

## 3. Entregas

La fase se divide en cuatro entregas. Cada una termina con algo que se puede usar y probar, y cada una pide autorización para: respaldo → migración → pruebas SQL → commit/push → publicación.

### Entrega 2A — Cuentas y movimientos (el libro)
**Base de datos**
- Tablas: `categories` (catálogo inicial por espacio, editable), `counterparties`, `accounts`, `transactions`, `transaction_entries`, `correction_proposals` (D2).
- Reglas automáticas: cada movimiento suma 0 en total y por titular; la línea de una cuenta lleva el titular de la cuenta; nada financiero se borra (se anula).
- Vista `account_balances` (saldos calculados, no guardados).
- Funciones (todas idempotentes, con auditoría y tiempo real): crear/editar/archivar cuenta con saldo inicial; registrar ingreso; registrar gasto; transferir entre cuentas propias; aportar y retirar del ahorro común; apoyo entre integrantes (D22); préstamo entre integrantes, pago de lo que se debía; editar movimiento (con versión y conflicto); anular; proponer, aceptar y rechazar corrección.

**Pantallas**
- **Cuentas:** lista por titular (Yo / la otra persona / Ahorro común) con saldos.
- **Movimientos:** lista por fecha con filtros (cuenta, categoría, persona), detalle con historial de cambios.
- **Captura rápida (+):** Gasto · Ingreso · Pasé dinero (pregunta qué es: aportación al ahorro común, préstamo, pago de lo que debía o apoyo) · Transferencia. Meta: 10–15 segundos. "Deshacer" durante 5 segundos.
- **Ahorro común:** saldo actual, gráfica en el tiempo y aportaciones por persona y mes.
- Navegación móvil: Inicio · Movimientos · (+) · Planeación · Más.

**Pruebas:** INV-1, 2, 3, 5, 6; operaciones del escenario E.3 que aplican al MVP (Op0–Op10 y Op15, ajustadas a D22 y D3b); edición con conflicto; idempotencia; seguridad (la otra persona no puede editar lo tuyo, nadie de fuera ve nada).

### Entrega 2B — Planeación y disponible
**Base de datos**
- Tablas: `scheduled_items` y `scheduled_occurrences` (ingresos esperados y pagos programados con recurrencia), `allocations` (apartados).
- Función de confirmación: convierte un pago o ingreso esperado en movimiento real, en una sola operación, sin duplicarse aunque se toque dos veces.
- Funciones de cálculo (solo lectura): saldo real, apartado, comprometido, **disponible hasta el próximo ingreso**, ingresos esperados, proyectado a una fecha, te deben, debes, quincenas.

**Pantallas**
- **Inicio:** "Puedes usar hasta el {fecha}: **$X**", con desglose al tocar; próximo ingreso, próximos pagos, proyectado (marcado como estimado), "entre ustedes". Selector Yo / la otra persona / Juntos / Ahorro común.
- **Planeación:** calendario por quincena de ingresos y pagos esperados; confirmar, saltar o confirmar parcial.
- **Apartados** dentro de cada cuenta.

**Pruebas:** DSP-01 a DSP-14 (excepto DSP-09, que es de tandas), INV-7, IDEM-07 (confirmar dos veces), CONC-02, fechas en hora de México (23:59, fin de quincena, febrero, bisiesto).

### Entrega 2C — Tarjetas de crédito y MSI
**Base de datos**
- Tablas: `credit_card_details`, `card_cycles` (generados a partir del día de corte), `installment_plans`.
- Funciones: dar de alta tarjeta con saldo inicial desglosado (saldo del último corte, compras del ciclo actual y MSI vigentes); registrar estado de cuenta; pagar tarjeta (se aplica al ciclo más antiguo pendiente); compra a MSI; intereses y comisiones del estado de cuenta.
- Un solo compromiso por ciclo, que entra al "comprometido" del disponible.

**Pantallas:** detalle de tarjeta con ciclos, estado de cuenta, MSI vigentes y "crédito sin usar" (informativo); aviso después de cada corte para capturar el estado de cuenta; opción "a meses" en la captura de gasto con tarjeta.

**Pruebas:** TC-01 a TC-13, INV-8.

### Entrega 2D — Conciliación, comprobantes, exportación y cierre
- **Conciliación:** comparar el saldo del banco con el de la app; ajuste explícito si difiere; a partir de ahí, las ediciones anteriores se vuelven anulación y reemplazo (D10).
- **Historial visible** de cambios por movimiento y por cuenta.
- **Comprobantes:** foto o PDF por movimiento en Storage privado (solo integrantes del espacio).
- **Exportación personal** al salir del espacio (sección L), disponible 90 días.
- Mejoras técnicas pendientes: guardar en el navegador las operaciones sin respuesta (P5) y dividir el código por pantallas para que cargue más rápido (P6).
- **Prueba de uso** con datos ficticios en sus celulares antes de capturar dinero real.

**Pruebas:** EXIT-01 a 06, IDEM-08, SEC-17 a 25, BAK (restauración con verificación de invariantes).

## 4. Cómo se comprueba que el dinero cuadra

1. **Reglas en la base:** un movimiento que no cuadre se rechaza; no depende de la pantalla.
2. **Casos con cifras:** los resultados esperados ya están escritos en la propuesta (E.3, F.2, G.4). Las pruebas los reproducen y comparan centavo por centavo.
3. **Revisión de invariantes** (`check_ledger_invariants`) después de cada prueba y de cada restauración de respaldo.
4. **Las pruebas siguen el formato de la Fase 1:** archivos en `supabase/tests/` que terminan en ROLLBACK y no dejan datos.

## 5. Qué no entra en la Fase 2

Gastos compartidos y reembolsos (D3b, pospuesta) · deudas con tasas y simulaciones (F3) · acuerdos formales con aceptación (F3) · tandas (F4) · metas completas y simulador (F5) · despensa (F6) · notificaciones y asistente (F7) · modo oscuro (P9, si sobra tiempo).

## 6. Riesgos y cómo se manejan

| Riesgo | Manejo |
|---|---|
| Un error de cálculo que se note tarde | Casos con cifras antes de cada publicación; los cálculos viven en un solo lugar (la base) |
| Una migración daña datos reales | Respaldo obligatorio antes de cada migración (D16); pruebas siempre en transacciones revertidas (D11b) |
| La captura es lenta y se deja de usar | Meta de 10–15 segundos; prueba de uso real antes de cerrar la fase |
| La fase crece demasiado | Cuatro entregas separadas; cada una se puede usar por sí sola |

## 7. Preguntas resueltas (13-dic-2026)

1. **Horizonte de las vistas "Juntos" y "Ahorro común": fin de mes** (D4b). La vista personal sigue usando el próximo ingreso (D4).
2. **Dividir un gasto: se pospone** junto con D3b. La captura de la Fase 2 no trae la opción "dividir".
3. **Datos reales: un solo proyecto de Supabase** (D11b). Al terminar la entrega 2A se borran los mensajes de la pantalla "Prueba" (con autorización) y empieza la captura real.
4. **Playwright: sí, en la entrega 2B** (P4). Se pedirá autorización al instalarlo.
