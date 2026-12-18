# FINANCIA — Plan de la Fase 4 (Tandas)

**Estado:** **aprobado** por el propietario (17-dic-2026) · **Fecha:** 17 de diciembre de 2026
**Base:** `PROPUESTA_ARQUITECTURA_FINANCIA.md` v0.2 (B.6, C.2, C.4 fila 4, D, E.1, E.3 Op11–Op14, E.10, F/DSP-09, INV-4), Módulo 6, reglas 6.10 y Caso 6 del Documento Maestro, y las decisiones vigentes en `DECISIONES.md`.
**Requiere:** Fase 3 publicada (falta solo su prueba de uso). Decisiones D41–D44 tomadas el 17-dic-2026.

## 1. Objetivo

Que una tanda se lleve **clara y separada del dinero propio**: quién aporta, cuánto, cuándo le toca a cada quien, qué se ha recibido y entregado, qué falta y dónde está guardado el dinero de la tanda.

Dos situaciones (D41):
- **Una de ustedes administra la tanda.** El dinero que entra **no es ingreso** de quien administra: es de la tanda (un fondo de terceros) aunque esté en su cuenta del banco. Su disponible no sube por guardarlo.
- **Una de ustedes participa en una tanda de otra persona** (por ejemplo, la de la oficina). Cada aportación **no es gasto**: es dinero que la tanda te debe hasta tu turno. Lo que recibes en tu turno **no es ingreso**.

Todo sigue las reglas de siempre: los cálculos viven en la base, cada aportación y entrega es un movimiento normal del libro y nada cambia sin quedar en el historial.

## 2. Lo que ya existe y lo que falta

| Ya existe | Falta (Fase 4) |
|---|---|
| Titular de tipo "fondo" (`economic_owners.kind = 'fund'`, `fund_ref_type = 'tanda'`), sin uso todavía | Tablas de tandas: participantes, turnos, aportaciones esperadas y recibidas, entregas, conciliación |
| Tipos de movimiento reservados: `tanda_contribution`, `tanda_payout`, `custody_receipt` | Sus reglas contables, funciones y pruebas |
| Contrapartes (personas sin acceso) y saldos con ellas (`external_balance`) | Cuenta de **custodia** (`custody_cash`): el dinero de la tanda guardado en la cuenta de una persona |
| Disponible, Planeación y conciliación bancaria (Fase 2) | Disponible que distingue "De otros en tu cuenta"; conciliación bancaria = saldo propio + custodias guardadas en la cuenta |
| Hoy una tanda ajena se registra como pago programado genérico (gasto) | Participación en tandas ajenas sin gasto ni ingreso, con su turno por cobrar |

## 3. Entregas

Tres entregas. Cada una se puede usar por sí sola y pide autorización para: respaldo → migración → pruebas SQL → commit/push → publicación.

### Entrega 4A — Tandas que administran
- **Alta de la tanda** (tablas `tandas`, `tanda_members`, `tanda_turns`): nombre, quién administra (una de ustedes), importe por turno, frecuencia (semanal, catorcenal, quincenal, mensual), fecha de la primera ronda, **cuenta donde se guarda el dinero** de la tanda y participantes. Un participante es una de ustedes o una persona de fuera (contraparte). Cada participante tiene **uno o más turnos completos** y aporta por cada uno (D44). El orden de entrega se fija al crearla; quien administra puede intercambiar turnos que aún no se entregan (queda en el historial).
- **Al crearla** la base crea su titular (fondo), su cuenta de custodia guardada en la cuenta elegida y un saldo por participante.
- **Registrar aportación** (E.1 y E.3):
  - De una persona de fuera: entra a la custodia y baja lo que esa persona le debe a la tanda. **No hay líneas de quien administra** (Op11).
  - De una de ustedes: sale de su cuenta y la tanda le queda debiendo su turno (Op12, Op13). Su disponible baja.
- **Registrar entrega del turno**: sale de la custodia hacia quien recibe (de fuera, Op14; o una de ustedes: entra a su cuenta y la tanda ya no le debe).
- **Disponible y saldo real:** el dinero de la tanda no cuenta en el disponible de nadie; Inicio y la cuenta muestran "En tu Débito hay $3,000 de la tanda" (DSP-09).
- **Conciliación bancaria (2D):** el banco se compara con saldo propio + custodias guardadas en esa cuenta.
- **Permisos:** quien administra registra todo; la otra persona ve todo (D1) y puede registrar solo sus propias aportaciones.
- **Revisión INV-4:** custodia = suma de saldos con participantes (con signo contrario); el fondo nunca tiene patrimonio propio.

**Pruebas:** Caso 6 completo centavo por centavo (Op11–Op14 de la propuesta), TND-01 a TND-12 (alta, varios turnos de un participante, aportaciones de fuera y propias, entrega a persona de fuera y del espacio, intercambio de turnos, anular aportación o entrega, permisos), DSP-09, conciliación bancaria con custodia, INV-4, aislamiento SEC-83+, idempotencia.

### Entrega 4B — Calendario, faltantes y cierre
- **Calendario calculado** (como los acuerdos de la 3B): por ronda, quién debe aportar cuánto y a quién le toca. Lo recibido se aplica a las rondas en orden.
- **Planeación:** las aportaciones de ustedes son compromiso en su disponible (D23). Para quien administra, lo que deben aportar otros aparece como "por cobrar de la tanda" y **no** cuenta en su disponible.
- **Faltantes (D42):** si alguien no aporta a tiempo queda como **faltante visible** de ese participante en esa ronda. La entrega del turno se registra con lo que realmente se entregue. Si quien administra pone el dinero, es una **acción explícita** ("Cubrir faltante"): sale de su cuenta, la tanda registra la aportación del participante y ese participante le queda debiendo a quien administra (E.10). Nunca se compensa en silencio.
- **Conciliación de la tanda:** por ronda y participante, esperado vs. recibido vs. entregado vs. lo que hay en custodia.
- **Cierre:** cuando todas las rondas se entregaron y todo cuadra (custodia en cero, saldos en cero), la tanda se cierra. Si algo no cuadra, la app dice qué falta.
- **Sin comisión** para quien administra (D43).
- La **exportación personal** al salir incluye las tandas donde la persona administra o participa.

**Pruebas:** faltante visible, cubrir faltante (E.10, "Pedro te debe $1,000"), entrega parcial, rondas en orden, cierre con y sin pendientes, Planeación y disponible de quien administra y de quien participa, EXIT con tandas.

### Entrega 4C — Participar en tandas de otras personas y cierre de la fase
- **Tanda ajena** (D41): nombre, quien la organiza (contraparte), importe por turno, frecuencia, fechas, **tu(s) turno(s)** y cuántos turnos hay.
- **Aportación:** sale de tu cuenta; no es gasto, sube "La tanda te debe". **Turno recibido:** entra a tu cuenta; no es ingreso. Si recibes tu turno antes de terminar de aportar, lo que falta queda como deuda con la tanda (aparece en Deudas) y sus fechas como compromiso.
- **Planeación:** tus aportaciones son compromiso; tu turno aparece como "por cobrar" y no cuenta en el disponible hasta recibirlo (D23).
- Se puede pasar una tanda ajena que hoy está como pago programado genérico.
- Ajustes de pantalla que salgan de las pruebas de uso de las Fases 2 y 3.
- **Prueba de uso** de tandas con datos ficticios en sus celulares.

**Pruebas:** TND-20 a TND-28 (aportar antes y después del turno, turno recibido, deuda con la tanda, compromisos y por cobrar), invariantes INV-1 a INV-10 y INV-4, todas las suites anteriores siguen pasando.

## 4. Cómo se comprueba que el dinero cuadra

Igual que en las Fases 2 y 3: reglas en la base que rechazan lo que no cuadra; casos con cifras escritas antes de programar (el Caso 6 de la propuesta y el faltante cubierto de E.10, centavo por centavo); `check_ledger_invariants` y la revisión de tandas (INV-4) después de cada prueba y de cada restauración; pruebas en transacciones que se revierten, con "hoy" fijo.

## 5. Qué no entra en la Fase 4

Medios números o turnos compartidos (D44) · comisión o pago para quien administra (D43) · tandas con intereses o con sorteo de turnos · recordatorios y notificaciones fuera de la app (Fase 7) · cobros o pagos digitales desde la app · gastos compartidos (D3b, pospuesta).

## 6. Riesgos y cómo se manejan

| Riesgo | Manejo |
|---|---|
| Confundir el dinero de la tanda con el propio | Cuenta de custodia separada; "De otros en tu cuenta" en Inicio y en la cuenta; el disponible no lo cuenta; la conciliación bancaria lo suma aparte |
| Quien administra cubre faltantes sin darse cuenta | Cubrir es una acción explícita; si no, el faltante queda visible y la entrega se registra con lo real (D42) |
| La tanda no cuadra al final | Conciliación por ronda y participante; el cierre solo procede si todo está en cero, y si no, dice qué falta |
| La fase crece | Tres entregas; medios números, comisiones y sorteos quedan fuera explícitamente |

## 7. Preguntas resueltas (17-dic-2026)

1. **D41 · La Fase 4 cubre administrar y participar.** Participar en una tanda ajena: las aportaciones no son gasto y el turno recibido no es ingreso.
2. **D42 · Faltante visible por omisión.** La entrega se registra con lo real; cubrir un faltante es una acción explícita y el participante queda debiéndole a quien administra.
3. **D43 · Sin comisión para quien administra.** Si hace falta algún día, se agrega como cargo explícito.
4. **D44 · Varios turnos completos por participante, sin medios números.**
