# FINANCIA — Plan de la Fase 7 (Asistente y automatización)

**Estado:** **aprobado** por el propietario (19-dic-2026) · **Fecha:** 19 de diciembre de 2026
**Base:** `PROPUESTA_ARQUITECTURA_FINANCIA.md` v0.2 (B.1 regla 3, C.4 fila 7, M.1 fila 7, R8 y R12), Módulos 10 y 11 y sección 8.9 del Documento Maestro, y las decisiones vigentes en `DECISIONES.md`.
**Requiere:** Fases 3 y 5 publicadas (lo están; también la 4 y la 6). Decisiones D18 y D55–D57 tomadas el 19-dic-2026 (sección 7).

## 1. Objetivo

Que FINANCIA **avise a tiempo** de lo que viene (pagos, ingresos, acuerdos, tandas y metas), ofrezca cada domingo un **cierre de la semana** que ayude a organizarse, y **responda preguntas** como "¿cuánto tengo disponible?" o "¿qué vence esta semana?" con cifras reales.

Reglas que no cambian:
- **Las cifras las calcula la base**, como siempre. Los avisos, el cierre y el asistente solo leen funciones que ya existen o que se agregan aquí, y todas viven en PostgreSQL.
- **Nada mueve dinero sin que una persona lo confirme** (D57). La app sugiere ("Hoy toca Netflix $219"), deja todo prellenado y la persona confirma con un toque.
- **La IA no escribe nada.** No registra, no confirma pagos, no acepta acuerdos ni autoriza compras (Módulo 10). Solo puede pedir resultados de funciones de lectura y explicarlos. Si no hay información suficiente, lo dice.
- **Sin juicios.** El cierre y los avisos organizan; no regañan ni califican (Documento Maestro 2.2 y Módulo 11).
- Toda escritura pasa por funciones RPC, con auditoría, RLS y pruebas, como en todo FINANCIA.

## 2. Lo que ya existe y lo que falta

| Ya existe | Falta (Fase 7) |
|---|---|
| Fechas de todo lo que viene: programaciones e ingresos esperados (2B), tarjetas (2C), deudas (3A), acuerdos (3B), tandas (4A–4C), metas y "Lo pienso 24 horas" (5A) | Avisos que lleguen solos, en la app y en el celular, con la anticipación que cada quien elija |
| Avisos solo al abrir la app (acuerdos por revisar, 24 horas) | Una bandeja de avisos y notificaciones del celular (web push) |
| Disponible, proyección, quincenas, movimientos y planeación (2A–2B, 5B) | Un cierre semanal: lo que entró, lo que salió, lo cubierto, lo pendiente, la diferencia con lo planeado y lo que viene |
| Confirmar una ocurrencia programada (2B) | Llegar a confirmarla desde el aviso, con todo prellenado |
| Funciones de lectura para todas las cifras | Un lugar para preguntar: primero preguntas guiadas y, al final, preguntas libres con IA |

## 3. Entregas

Tres entregas. Cada una se puede usar por sí sola y pide autorización para: respaldo → migración → pruebas SQL → commit/push → publicación. La 7A y la 7C piden además autorizaciones propias, indicadas en cada una.

### Entrega 7A — Avisos y recordatorios

- **Qué avisa** (generado por la base a partir de lo que ya existe; no hay que capturar nada):
  - Pagos e ingresos programados que vencen (y los que se pasaron sin confirmar).
  - Fecha límite de pago de cada tarjeta.
  - Pagos de deudas, pagos y confirmaciones pendientes de acuerdos.
  - Aportaciones y entregas de tandas.
  - Metas con fecha cercana, "Ya pasaron 24 horas" y compras futuras con fecha.
  - **Recordatorios propios** (tabla `financial_reminders`): texto libre, fecha y, si se quiere, que se repita cada semana, quincena o mes. Por ejemplo "Llevar el coche a servicio".
- **Ajustes por persona** (tabla `reminder_settings`): encender o apagar cada tipo, con cuánta anticipación (el mismo día, 1 o 3 días antes) y si llega al celular.
- **Bandeja de avisos** (tabla `notifications`): en Inicio, con el número de avisos sin leer; cada aviso lleva a su pantalla. Se marcan leídos o se descartan. Un aviso no se repite: un aviso por persona, por cosa y por fecha (restricción única).
- **Sugerir, no registrar (D57):** el aviso de una programación que toca hoy abre la confirmación de esa ocurrencia (2B) con importe, cuenta y categoría prellenados. Si no se confirma, al día siguiente aparece como pendiente, igual que hoy en Planeación.
- **Notificaciones del celular (D55):**
  - Web push estándar, sin costo. Cada dispositivo se suscribe al permitir notificaciones (tabla `push_subscriptions`).
  - En iPhone solo llegan si FINANCIA está agregada a la pantalla de inicio (iOS 16.4 o posterior, R8). Si no, los avisos quedan en la bandeja.
  - **El texto del celular no lleva importes ni nombres** (por ejemplo "Tienes 2 pagos que vencen mañana"), porque se ve en la pantalla bloqueada. El detalle se ve dentro de la app.
- **Cómo corre:** una tarea programada en la base (`pg_cron`) genera los avisos todos los días a las 8:00 hora de México. Una Edge Function los envía al celular. Las claves para firmar las notificaciones (VAPID) se guardan como secretos de Supabase; en el repositorio solo va la pública.
- **Autorizaciones propias de la 7A:**
  - activar `pg_cron` y `pg_net` en Supabase;
  - crear y guardar las claves VAPID;
  - publicar la primera Edge Function;
  - agregar al service worker de la PWA el código que recibe las notificaciones.

**Pruebas:**
- AVI-01 a AVI-10:
  - cada tipo de aviso con su fecha y anticipación;
  - no se duplica al correr dos veces el mismo día;
  - ajustes apagados = sin aviso;
  - recordatorios propios que se repiten;
  - la otra persona no recibe los avisos de lo tuyo, salvo lo que es de las dos (acuerdos, metas de las dos, ahorro común);
  - leer y descartar;
  - el texto del celular sin importes;
  - el aviso de "hoy toca" lleva a la confirmación sin registrar nada.
- SEC (aislamiento, sin escritura directa), idempotencia y auditoría.
- Prueba con un celular real (Android y iPhone con la app instalada).

### Entrega 7B — Cierre semanal

- **Semana de lunes a domingo (D56).** El domingo a las 18:00 llega el aviso "Tu cierre de la semana está listo". Se puede abrir cualquier semana pasada.
- **Qué muestra** (función `weekly_review`, por vista: tu dinero, la otra persona, "Juntos" y ahorro común, como en la Fase 5):
  - Ingresos recibidos y gastos realizados, con sus categorías principales.
  - Compromisos cubiertos: lo programado de la semana que ya se pagó o se recibió.
  - Pendientes: lo programado que se pasó sin confirmar.
  - Diferencia con lo planeado: lo que costó más o menos de lo esperado, y lo que no estaba planeado.
  - Saldo actual (disponible) y las obligaciones de los próximos 14 días.
  - Movimientos del ahorro común y de las metas de la semana; el súper de la semana (gastos enlazados a visitas, Fase 6).
- **Revisado (tabla `financial_checkins`):** cada persona puede marcar su cierre como revisado y dejar una nota. Se guarda una foto de las cifras de ese momento, como en los escenarios (5C), para verla igual más adelante.
- **Lenguaje:** describe, no califica. Por ejemplo: "Esta semana entraron $10,000 y salieron $4,850. Quedó pendiente Internet ($600)". Nunca "gastaste de más".

**Caso 10** (cifras escritas antes de programar): semana del lunes 14 al domingo 20 de dic de 2026, vista "tu dinero".
- **Planeado:** sueldo $10,000 el 15; renta $4,000 el 15; Internet $600 el 18.
- **Real:** sueldo recibido el 15 por $10,000; renta pagada el 16 por $4,000; Internet sin confirmar; súper de $850 el 14 (Caso 9), no planeado.
- **Esperado:**
  - ingresos $10,000 y gastos $4,850;
  - compromisos cubiertos 2 de 3 (sueldo y renta) y pendiente Internet $600;
  - diferencia con lo planeado: renta sin diferencia, y $850 no planeados (súper);
  - el cierre no cambia ningún saldo.

**Pruebas:**
- CIE-01 a CIE-08:
  - Caso 10 al centavo;
  - semanas que cruzan mes y quincena;
  - movimientos anulados que no cuentan;
  - traspasos y aportaciones al ahorro común que no cuentan como gasto (D3a-bis);
  - las cuatro vistas;
  - la foto al marcar revisado;
  - permisos.
- INV-1 a INV-10 e INV-6. Todas las suites anteriores siguen pasando.

### Entrega 7C — Asistente: preguntas guiadas y, al final, IA

**Parte 1 — Preguntas guiadas (sin IA, sin costo, sin enviar datos fuera):**
- Pantalla "Pregúntale a FINANCIA" con las preguntas del Módulo 10 como botones, más una búsqueda por palabras. Cada pregunta usa funciones que ya existen y responde con frases y cifras de la base, con enlace a su pantalla:

  | Pregunta | Función que responde |
  |---|---|
  | ¿Cuánto dinero tengo disponible? | `availability` |
  | ¿Cuánto debo antes de la siguiente quincena? | `availability` y compromisos (2B–2C) |
  | ¿Puedo comprar algo de $X? | `simulate_purchase` (5B) |
  | ¿Qué deudas debería revisar primero? | `debts_overview` (3A): orden por fecha y tasa, sin recomendar qué pagar |
  | ¿Cuánto hemos ahorrado? | ahorro común y metas (2A, 5A) |
  | ¿Qué pagos vencen esta semana? | `planned_occurrences` y tarjetas |
  | ¿Cuánto ha aportado cada persona? | historial del ahorro común (D3a) |

- **"¿Cuánto corresponde aportar a cada persona?"** responde lo que ha aportado cada quien. Aclara que **no hay una regla de reparto definida** (D3b sigue pospuesta), para no inventarla.

**Parte 2 — Preguntas libres con IA (D18). Solo si se autoriza contratarla:**
- **Cómo funciona:**
  - Una Edge Function (`assistant`) recibe la pregunta y la manda a Claude (Anthropic) junto con una lista cerrada de **herramientas de solo lectura**: las mismas funciones de la parte 1.
  - La IA elige qué consultar. La función la ejecuta con la identidad de la persona (RLS y membresía como siempre) y le devuelve las cifras. La IA redacta la respuesta.
  - **No existe ninguna herramienta que escriba.**
- **Comprobación antes de mostrar la respuesta:** cada cifra de dinero de la respuesta debe aparecer en los resultados de las herramientas que se consultaron. Si no aparece, la respuesta no se muestra y se avisa. Esto es el cierre de la fase: "la IA solo cita resultados de funciones".
- **Tope mensual:**
  - Lo fijan ustedes en dólares.
  - La base cuenta lo usado; al llegar al tope el asistente vuelve a las preguntas guiadas hasta el mes siguiente.
  - El tope se configura también en la consola de Anthropic como segunda barrera.
- **Privacidad:**
  - A la IA solo le llegan la pregunta y las cifras ya calculadas que pidió; nunca la base completa, comprobantes ni datos de acceso.
  - La pantalla lo dice antes de usarla.
  - La clave de la API va solo en los secretos de Supabase, nunca en el repositorio ni en el navegador.
- **Registro (tabla `assistant_logs`):** pregunta, herramientas usadas, costo estimado y si la respuesta se mostró. Solo lo ve la persona que preguntó. Se borra a los 90 días.
- **Autorizaciones propias de la parte 2:**
  - contratar la API de Anthropic y fijar el tope;
  - guardar la clave como secreto de Supabase;
  - publicar la Edge Function.

**Pruebas:**
- ASI-01 a ASI-10:
  - cada pregunta guiada con cifras de casos anteriores, como Caso 8 y Caso 10;
  - "no hay información suficiente" cuando falta.
- Con la IA simulada en las pruebas:
  - una respuesta con una cifra inventada se bloquea;
  - pedir "registra un pago" o "acepta el acuerdo" no hace nada y se explica;
  - el tope mensual corta;
  - la otra persona no ve los registros;
  - otro espacio no responde;
  - sin escrituras en el libro.
- Una prueba manual con la IA real antes de publicar.

## 4. Cómo se comprueba que todo cuadra

Igual que en las fases anteriores:
- Las reglas en la base rechazan lo que no cuadra. Por ejemplo, avisos duplicados, avisos de cosas de otro espacio o un aviso a quien no le corresponde.
- Los casos llevan cifras escritas antes de programar (Caso 10).
- `check_ledger_invariants` y las invariantes de cada fase corren después de cada prueba. Ni los avisos, ni el cierre, ni el asistente cambian el libro.
- Las pruebas corren en transacciones que se revierten, con "hoy" fijo. La tarea programada se prueba llamando a la función con una fecha fija; la Edge Function de envío, con un servicio de push simulado.

Lo nuevo:
- **Prueba de "no escribe":** se comparan el libro y las tablas de dinero antes y después de generar avisos, abrir cierres y hacer preguntas. Deben quedar idénticos.
- **Prueba de "solo cita":** respuestas de la IA simuladas con cifras correctas pasan; las que traen una cifra que no salió de una función se bloquean.

## 5. Qué no entra en la Fase 7

- Que la app o la IA **registren dinero solas** (D57). Tampoco que la IA cree deudas, confirme pagos, acepte acuerdos o autorice compras (Módulo 10).
- Recomendaciones de inversión, crédito o "qué deuda pagar primero". El asistente ordena y explica; no aconseja productos financieros.
- Avisos por correo, SMS o WhatsApp (D55).
- Conectar cuentas bancarias, leer estados de cuenta o tickets automáticamente.
- Presupuestos por categoría (fuera del MVP, C.4).
- Hablarle al asistente por voz.
- Repartir gastos entre las dos personas (D3b, pospuesta).

## 6. Riesgos y cómo se manejan

| Riesgo | Manejo |
|---|---|
| Notificaciones que no llegan en iPhone (R8) | La bandeja en la app es la fuente principal; instrucciones para agregar FINANCIA a la pantalla de inicio; prueba con un iPhone real |
| Demasiados avisos | Un aviso por cosa y fecha; ajustes por tipo y anticipación; agrupados en un solo mensaje del celular por día |
| Información sensible en la pantalla bloqueada | El texto del celular no lleva importes ni nombres |
| Costo de la IA (R12) | IA solo en la parte 2 y opcional; tope mensual contado en la base y en la consola de Anthropic; vuelve a las preguntas guiadas al llegar al tope |
| La IA inventa cifras | Solo herramientas de lectura; comprobación de cifras antes de mostrar; si no cuadra, no se muestra |
| Datos financieros en un servicio externo | Solo cifras calculadas y la pregunta; aviso claro antes de usarla; registros que se borran a los 90 días; se puede no contratar la parte 2 |
| La tarea programada deja de correr (pausa del plan gratuito, R2) | Al abrir la app se generan los avisos que falten, con la misma regla de no duplicar |
| Horario de México | México no cambia de horario desde 2022: las 8:00 de México son las 14:00 UTC todo el año; la fecha de "hoy" sigue saliendo de `private.today_mx()` |
| La fase crece | Tres entregas; la IA es la última y depende de una autorización aparte |

## 7. Preguntas resueltas (19-dic-2026)

1. **D18 · Asistente: guiado primero, IA al final.** Primero preguntas frecuentes con respuestas calculadas por la base, sin costo y sin enviar datos fuera. Al final, IA opcional (Claude) con un tope mensual que fijan ustedes. Solo recibe cifras ya calculadas y no puede registrar nada. Contratarla se pide aparte.
2. **D55 · Recordatorios en la app y en el celular.** Bandeja de avisos en Inicio y notificaciones web push, sin costo. En iPhone llegan solo con la app agregada a la pantalla de inicio; si no, quedan en la bandeja. Sin correo.
3. **D56 · Cierre semanal de lunes a domingo, con aviso el domingo** (18:00). Cada persona ve su cierre y el de "Juntos", y puede marcarlo como revisado. Las quincenas siguen igual para la planeación.
4. **D57 · Automatizaciones: solo sugerir.** La app avisa y deja todo prellenado; nunca se registra dinero sin que una persona lo confirme.
