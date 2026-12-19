# FINANCIA — Plan de la Fase 5 (Metas y simulador)

**Estado:** **aprobado** por el propietario (18-dic-2026) · **Fecha:** 18 de diciembre de 2026
**Base:** `PROPUESTA_ARQUITECTURA_FINANCIA.md` v0.2 (secciones C.4 fila 5, allocations, E.12, F, H.2), Módulos 7 y 8 y regla 6.11 del Documento Maestro, y las decisiones vigentes en `DECISIONES.md` (en especial D5, D7, D23 y D25).
**Requiere:** Fase 4 publicada (falta solo su prueba de uso). Decisiones D13 y D48–D50 tomadas el 18-dic-2026 (sección 7).

## 1. Objetivo

Que cada persona pueda **ahorrar con un propósito** y **decidir una compra con números**, no solo con el saldo de la cuenta:

- **Metas y compras futuras:** qué quieren lograr o comprar, cuánto cuesta, cuánto llevan ahorrado, cuánto falta, para cuándo y cuánto tendrían que apartar cada quincena para llegar a tiempo.
- **Simulador de compras:** antes de comprar, ver qué le pasa a su dinero en las próximas quincenas con cada forma de pago (contado, tarjeta, meses sin intereses, crédito con intereses o esperar y ahorrar). La app avisa cuando una compra se puede pagar pero deja sin dinero para lo que ya está comprometido (Módulo 7: "técnicamente pagable, pero financieramente inconveniente").

Reglas que no cambian:
- **Las simulaciones nunca modifican movimientos reales** (regla 6.11). Son cálculos de solo lectura en la base. Solo se guarda algo si la persona pide guardar el escenario, y aun así es una foto que no toca el libro.
- Los cálculos viven en la base; el navegador no suma dinero.
- Una meta no mueve dinero. Ahorrar para ella es **apartar** dinero en una cuenta, como ya existe desde la Fase 2 (D7), o pasarlo a una cuenta de ahorro con un movimiento normal.

## 2. Lo que ya existe y lo que falta

| Ya existe | Falta (Fase 5) |
|---|---|
| Apartados dentro de una cuenta (`allocations`, 2B), con propósito `savings_goal` reservado y sin meta a la cual enlazarse | Tabla de metas y compras futuras; enlazar apartados y cuentas de ahorro dedicadas a una meta (D49) |
| Disponible y proyectado a una fecha (`availability`, `projected_balance`) con ingresos esperados, pagos programados, tarjetas, MSI, acuerdos y tandas | Proyección **por quincena** a varios meses, con cambios hipotéticos que no se guardan (un solo motor para Planeación y Simulador, E.12) |
| Tarjetas con ciclos de corte y pago, y MSI con mensualidades por corte (2C, 3C) | Simular una compra con tarjeta o a meses en una tarjeta real, con sus fechas reales de pago |
| Deudas con capital e intereses (3A) | Simular un crédito nuevo: pago fijo, intereses totales y costo total |
| Pausa, recordatorios y avisos: no existen | "Lo pienso 24 horas" opcional en una compra futura (Módulo 8), con aviso dentro de la app |
| Margen de seguridad para decir si una compra conviene: sin definir | Colchón de cada persona (D13) |

## 3. Entregas

Tres entregas. Cada una se puede usar por sí sola y pide autorización para: respaldo → migración → pruebas SQL → commit/push → publicación.

### Entrega 5A — Metas y compras futuras

- **Meta** (tabla `savings_goals`): nombre, descripción, de quién es (una de ustedes o las dos, D48), importe objetivo, fecha objetivo (opcional), prioridad (alta, media, baja) y estado.
  - **De ahorro:** fondo de emergencias, vacaciones, etc.
  - **De compra** (compra futura): además del precio estimado, la forma de pago prevista (contado, tarjeta, meses sin intereses, crédito) y si acepta financiamiento.
- **Ahorrado de la meta** = apartados activos enlazados a ella, más el saldo de las cuentas de ahorro dedicadas a ella (D49). Lo calcula la base; también **lo que falta**, el porcentaje y, si tiene fecha, **cuánto apartar por quincena** para llegar a tiempo (solo informativo, D50: no resta del disponible).
- **Aportar a la meta:** "Apartar para esta meta" crea un apartado enlazado en la cuenta que elijas (mismas reglas de 2B: no más que el saldo propio de la cuenta). Liberar o reducir el apartado baja lo ahorrado. Nada de esto es gasto ni ingreso.
- **Estados:** activa · en pausa (la persona la detiene sin perder lo ahorrado) · cumplida (se alcanzó el objetivo) · comprada · descartada. Descartar o cumplir ofrece liberar los apartados; nunca se liberan en silencio.
- **"Lo pienso 24 horas"** (opcional, Módulo 8): en una compra futura, la marca como "pensándolo" hasta la misma hora del día siguiente. Al terminar, Inicio muestra "Ya pasaron 24 horas: ¿sigues queriendo comprar X?". No bloquea nada: es solo un recordatorio dentro de la app (las notificaciones fuera de la app son de la Fase 7).
- **"Ya lo compré":** registra el gasto real (o enlaza uno ya capturado), marca la meta como comprada y libera sus apartados **en la misma operación**, para que el dinero apartado no siga restando del disponible después de gastarlo.
- **Pantallas:** Metas (lista por prioridad, con barra de avance y lo que falta), alta y detalle (apartados, ritmo por quincena, historial). En Inicio, la meta más próxima. En la cuenta, los apartados muestran su meta.
- **Permisos:** cada quien maneja sus metas; la otra persona las ve (D1). En una meta de las dos, cada quien maneja sus propios apartados (D48).
- La **exportación personal** al salir incluye las metas.

**Pruebas:** META-01 a META-12: alta y validaciones; ahorrado con apartados en varias cuentas; reducir y liberar; fecha objetivo y ritmo por quincena, con cifras escritas antes; estados; pausa de 24 horas con "hoy" fijo; "Ya lo compré" (gasto, liberación y disponible antes y después); metas comunes (D48); cuentas dedicadas (D49). También DSP con apartados de meta, permisos, aislamiento SEC, idempotencia, exportación y que todas las suites anteriores sigan pasando.

### Entrega 5B — Motor de proyección y simulador de compras

- **Proyección por quincena** (función de solo lectura): para la vista Yo, la otra persona, Juntos o Ahorro común, y de hoy a 12 meses, por cada quincena:
  - con cuánto empieza;
  - ingresos esperados;
  - compromisos: pagos, tarjetas, MSI, acuerdos, tandas y deudas;
  - apartados;
  - con cuánto termina;
  - el punto más bajo.
- Es el mismo cálculo del disponible de hoy, extendido en el tiempo (E.12): con un escenario vacío debe dar exactamente lo mismo que `projected_balance` en cada fecha.
- **Escenario hipotético:** la función recibe cambios que **no se guardan** (una compra, un ingreso extra, quitar un pago) y devuelve la proyección con y sin el cambio.
- **Simulador de una compra:** importe, fecha y para quién. Compara lado a lado:
  1. **Contado:** sale de la cuenta elegida en la fecha.
  2. **Tarjeta:** se carga a una tarjeta real y se paga en la fecha de pago de su corte (como 2C).
  3. **Meses sin intereses:** de 3 a 24 mensualidades en una tarjeta real, cada una en su corte, con el mismo redondeo de centavos que los MSI reales (2C).
  4. **Crédito con intereses:** enganche, tasa anual, plazo y frecuencia. La base calcula el pago fijo, los intereses totales y el costo total (pagos iguales; la tasa es la que se captura; sin CAT oficial).
  5. **Esperar y ahorrar ("aplazada"):** cuándo se podría comprar de contado apartando un importe por quincena, y la proyección comprando en esa fecha.
- **Qué muestra cada alternativa:** el pago inicial, lo que compromete por quincena, el **punto más bajo** del dinero proyectado y en qué quincena, las quincenas que quedarían **por debajo del colchón** (D13), los intereses y el costo total, y cómo cambian las deudas.
- **Veredicto con razones**, nunca solo por saldo:
  - **"Se puede"**: nunca baja del colchón.
  - **"Se puede, pero queda justo"**: baja del colchón en alguna quincena; dice cuál y por qué.
  - **"No conviene ahora"**: en alguna quincena no alcanza para lo comprometido.
- **Ahorros:** lo que está en cuentas de ahorro no disponibles o apartado no se usa para decidir (D7). La app solo lo menciona: "Si usas tu ahorro de emergencias…".
- **"¿Qué pasa si…?" en Planeación:** el mismo motor, para probar un gasto o ingreso suelto y ver sus quincenas.
- **Desde una compra futura (5A):** el botón "Simular" llena el simulador con su precio y su forma de pago prevista.

**Pruebas:**
- **SIM-01 a SIM-15:**
  - un escenario vacío es igual a `projected_balance`;
  - cada alternativa con cifras escritas antes, centavo por centavo (contado, tarjeta con su corte, MSI de 3 y de 12 con redondeo, crédito con tasa y su tabla de pagos, aplazada);
  - punto más bajo y colchón;
  - veredictos;
  - vistas Yo, Juntos y Ahorro común;
  - tandas y acuerdos dentro de la proyección.
- **SIM-NW (nada se escribe):** el conteo de todas las tablas, la auditoría y los saldos son iguales antes y después de simular. La función es `STABLE` y el rol solo puede ejecutarla.
- Aislamiento SEC y todas las suites anteriores siguen pasando.

### Entrega 5C — Escenarios guardados y cierre de la fase

- **Guardar un escenario** (tabla `purchase_scenarios`): una foto de la simulación (datos de entrada y resultados) con su fecha, enlazada opcionalmente a una compra futura. No toca el libro.
- **Volver a un escenario guardado:** la app muestra lo que decía entonces y lo que dice **hoy** con los datos actuales ("cuando lo guardaste te quedaban $X; hoy, $Y"). Se puede borrar un escenario porque no es un registro financiero; queda en auditoría.
- **Comparar** dos escenarios guardados de la misma compra.
- Ajustes de pantalla que salgan de las pruebas de uso de las Fases 2, 3 y 4.
- **Prueba de uso** con datos ficticios en sus celulares: crear una meta, apartar, simular una compra a meses y comprarla.

**Pruebas:** SCN-01 a SCN-06 (guardar, ver contra hoy, comparar, borrar, permisos, exportación). INV-1 a INV-10 e INV-4. Todas las suites anteriores siguen pasando.

## 4. Cómo se comprueba que el dinero cuadra

Igual que en las fases anteriores:
- Las reglas en la base rechazan lo que no cuadra.
- Los casos llevan cifras escritas antes de programar. Habrá un **Caso 8** nuevo: una compra de $12,000 simulada de contado, a 6 MSI y con crédito al 36% anual, con su proyección quincenal centavo por centavo.
- `check_ledger_invariants` corre después de cada prueba.
- Las pruebas corren en transacciones que se revierten, con "hoy" fijo.

Lo nuevo es la **prueba de no escritura**: se cuentan las filas de todas las tablas y las líneas de auditoría antes y después de cada simulación, y deben ser iguales.

## 5. Qué no entra en la Fase 5

- Gastos compartidos y "dividir un gasto" (D3b, pospuesta).
- CAT oficial y comisiones de apertura detalladas: el crédito se simula con la tasa y el plazo que se capturan.
- Inversiones y rendimientos.
- Simular cambios en deudas existentes, como adelantar pagos de un préstamo. Se puede agregar después con el mismo motor.
- Recordatorios y notificaciones fuera de la app (Fase 7).
- Recomendaciones automáticas de qué comprar o el "asistente" (Fase 7).
- Despensa (Fase 6).

## 6. Riesgos y cómo se manejan

| Riesgo | Manejo |
|---|---|
| Que una simulación cambie datos reales | Funciones de solo lectura (`STABLE`), sin permiso de escritura, y la prueba SIM-NW en cada suite |
| Que el simulador y Planeación digan cosas distintas | Un solo motor; la prueba "escenario vacío = `projected_balance`" en cada fecha |
| Proyecciones largas que se vuelven lentas | Horizonte máximo de 12 meses, por quincena. Un crédito más largo muestra sus totales y solo proyecta los primeros 12 meses |
| Decir "se puede" solo porque hay saldo | El veredicto mira todas las quincenas del horizonte, los compromisos y el colchón (D13), no el saldo de hoy |
| Que lo apartado para una meta siga restando después de comprar | "Ya lo compré" registra el gasto y libera los apartados en la misma operación |
| La fase crece | Tres entregas. Inversiones, CAT oficial y simulaciones de deudas existentes quedan fuera explícitamente |

## 7. Preguntas resueltas (18-dic-2026)

1. **D13 · Colchón por persona.** Cada persona define un importe fijo que su proyección no debe pasar hacia abajo en ninguna quincena; mientras no lo defina, es $0.
2. **D48 · Metas de las dos.** Una meta puede ser de una persona o de las dos. En una meta de las dos, cada quien aparta en sus propias cuentas o en las del ahorro común, y la meta muestra cuánto lleva cada una; el dinero nunca cambia de dueña por la meta.
3. **D49 · Apartados y cuentas dedicadas.** Lo ahorrado de una meta son sus apartados más el saldo de las cuentas de ahorro dedicadas a ella.
4. **D50 · Ritmo por quincena solo informativo.** "Para llegar a tiempo aparta $X por quincena" no resta del disponible hasta que de verdad se aparta.
