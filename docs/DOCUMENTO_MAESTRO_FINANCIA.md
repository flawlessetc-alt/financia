# FINANCIA — Documento Maestro de Producto, Arquitectura y Desarrollo

**Versión:** 1.0  
**Fecha:** Diciembre de 2026  
**Propósito:** Especificación funcional y técnica para construir FINANCIA con Claude Code.  
**Estado:** Diseño y planeación. Todavía no se autoriza el desarrollo de funcionalidades.

---

# 1. INSTRUCCIÓN GENERAL PARA CLAUDE CODE

Actúa como arquitecto de software, analista funcional, especialista en bases de datos, seguridad de aplicaciones y desarrollador senior.

Vamos a desarrollar una aplicación llamada **FINANCIA**.

No quiero que construyas una aplicación genérica para registrar ingresos y gastos. FINANCIA debe funcionar como un asistente de administración y toma de decisiones financieras personales y compartidas.

El objetivo es crear una aplicación que permita comprender la situación financiera real, anticipar compromisos, organizar el dinero, administrar deudas, controlar acuerdos económicos entre dos personas y tomar decisiones de compra con información confiable.

Debes trabajar con criterio técnico, documentar tus decisiones y explicar los conceptos de manera sencilla.

## REGLAS DE TRABAJO OBLIGATORIAS

1. No comiences a programar inmediatamente.
2. Primero analiza este documento completo.
3. Identifica contradicciones, omisiones, riesgos técnicos y reglas de negocio que necesiten definición.
4. No inventes reglas financieras cuando exista ambigüedad.
5. No simplifiques eliminando funcionalidades importantes sin explicar las consecuencias.
6. Propón una arquitectura que permita comenzar con un MVP y crecer sin reconstruir toda la aplicación.
7. No crees tablas ni ejecutes SQL hasta que se apruebe el modelo de datos.
8. No instales dependencias, modifiques archivos ni ejecutes migraciones durante la primera etapa.
9. No realices commits ni publiques cambios sin autorización.
10. Toda decisión importante debe quedar documentada.

**Tu primera entrega debe ser exclusivamente el análisis y diseño técnico de FINANCIA.**

Después de presentar la propuesta, espera revisión y autorización antes de comenzar a desarrollar.

---

# 2. VISIÓN Y PROPÓSITO DEL PRODUCTO

## 2.1 ¿Qué es FINANCIA?

FINANCIA es una aplicación de administración financiera personal y compartida que ayuda a las personas a entender, organizar y decidir qué hacer con su dinero.

No debe limitarse a mostrar cuánto gastaron o cuánto ingresaron.

Debe ayudar a responder preguntas como:

- ¿Cuánto dinero tengo realmente disponible?
- ¿Cuánto dinero tengo comprometido?
- ¿Qué pagos tengo pendientes antes de recibir mi siguiente ingreso?
- ¿Cuánto dinero me quedará después de cubrir mis compromisos?
- ¿Puedo comprar algo sin afectar mis obligaciones?
- ¿Qué deudas tengo y cuánto debo realmente?
- ¿Cuánto dinero le corresponde aportar a cada persona?
- ¿Qué compromisos económicos existen entre nosotros?
- ¿Cuánto dinero puedo ahorrar?
- ¿Estoy utilizando adecuadamente lo que compro para mi despensa?
- ¿Qué decisiones financieras puedo tomar sin poner en riesgo mi estabilidad?

## 2.2 Filosofía de FINANCIA

La aplicación debe funcionar como un acompañante financiero que facilita la organización y la toma de decisiones.

Debe priorizar:

- Claridad sobre complejidad.
- Información útil sobre cantidad de indicadores.
- Anticipación sobre registro histórico únicamente.
- Decisiones informadas sobre restricciones arbitrarias.
- Transparencia sobre supuestos.
- Responsabilidad financiera sin culpabilizar al usuario.

FINANCIA no debe juzgar, regañar ni utilizar mensajes que hagan sentir mal al usuario por gastar, endeudarse o no cumplir una meta.

## 2.3 Usuarios y modalidad de uso

La primera versión estará diseñada para dos usuarios que comparten un mismo espacio financiero.

Cada persona tendrá:

- Su propia cuenta de acceso.
- Su propia identidad.
- Sus propios permisos de autenticación.
- Acceso al espacio financiero compartido.
- Capacidad para consultar y capturar información.

Sin embargo, compartir la información no significa que todo el dinero o todas las obligaciones pertenezcan a ambos.

Es indispensable diferenciar:

1. Quién registró una operación.
2. A quién pertenece económicamente el dinero.
3. Quién es responsable de una deuda.
4. Quién debe realizar un pago.
5. Quién recibe un beneficio.
6. Qué obligaciones son compartidas.

Esta distinción es uno de los principios fundamentales de FINANCIA.

---

# 3. PLATAFORMAS Y TECNOLOGÍA

## 3.1 Tipo de aplicación

Desarrollar una aplicación web progresiva (PWA), responsive y mobile-first.

Debe funcionar desde:

- Windows mediante navegador.
- Android mediante Chrome.
- iPhone mediante Safari.

Debe permitir instalarse en la pantalla de inicio de los teléfonos cuando el navegador lo permita.

La experiencia móvil será prioritaria, pero la versión de escritorio debe conservar una experiencia completa y cómoda.

## 3.2 Arquitectura tecnológica definida

La arquitectura base será:

**Frontend**
- React.
- TypeScript.
- Vite.
- Tailwind CSS.
- shadcn/ui o componentes equivalentes.
- Librería de iconos moderna y consistente.

**Backend y base de datos**
- Supabase.
- PostgreSQL.
- Supabase Auth.
- Supabase Realtime.
- Supabase Storage cuando se requiera almacenar comprobantes o archivos.

**Control de versiones**
- Git.
- GitHub privado.

**Publicación**
- Vercel.

La arquitectura debe evitar dependencias innecesarias y facilitar el mantenimiento.

Antes de elegir versiones exactas de librerías, verifica compatibilidad con el entorno instalado y utiliza versiones estables y mantenidas.

## 3.3 Infraestructura existente

Los servicios ya fueron creados bajo las cuentas del propietario del proyecto.

**Carpeta local:**

`C:\Proyectos\FINANCIA`

**GitHub:**

`https://github.com/flawlessetc-alt/financia`

Repositorio privado, rama principal `main`.

**Supabase:**

`https://nddqqanpffwbdvphwtet.supabase.co`

**Vercel:**

Cuenta conectada a GitHub y con acceso al repositorio `financia`.

**Entorno local verificado:**
- Node.js: v26.15.0.
- npm: 11.21.3.
- Git: 2.56.1.windows.2.
- Windows PowerShell 5.1.
- Visual Studio Code.

No solicites al usuario volver a crear estos recursos.

## 3.4 Propiedad y continuidad

Todos los recursos deben permanecer bajo el control del propietario de FINANCIA.

- El repositorio de GitHub pertenece a su cuenta.
- El proyecto Supabase pertenece a su cuenta.
- El proyecto Vercel pertenece a su cuenta.
- Las credenciales y accesos no deben depender de la cuenta de Claude de un tercero.
- El proyecto debe poder continuar desarrollándose desde otra computadora o con otra cuenta de Claude Code.

Claude Code es una herramienta de desarrollo, no un servicio del que deba depender la operación de FINANCIA.

No utilizar servicios de pago sin autorización expresa.

Iniciar con los planes gratuitos cuando sean suficientes, documentando límites, riesgos y posibles costos futuros.

---

# 4. MODELO DE USO COMPARTIDO

## 4.1 Espacio financiero común

Implementar una estructura de tipo `household` o espacio financiero.

Los dos usuarios pertenecen al mismo espacio y pueden consultar la información compartida de acuerdo con sus permisos.

Cada registro financiero debe conservar, como mínimo, los datos necesarios para identificar:

- Espacio financiero.
- Usuario que capturó el registro.
- Usuario o entidad a quien corresponde económicamente.
- Fecha de operación.
- Fecha de registro.
- Estado de la operación.
- Importe.
- Moneda.
- Cuenta relacionada.
- Clasificación.
- Historial de modificaciones cuando aplique.

## 4.2 Responsabilidad económica

No asumir que una operación registrada por un usuario le pertenece automáticamente.

Ejemplos:

- Una persona registra una compra que corresponde económicamente a la otra.
- Una persona paga con su tarjeta una compra compartida.
- Una persona presta dinero a la otra.
- Una persona administra una tanda en la que también participa.
- Una persona realiza un pago en nombre de ambas.

El sistema debe permitir representar estas situaciones sin duplicar ni distorsionar los saldos.

## 4.3 Autenticación y autorización

Cada usuario tendrá su propia cuenta de Supabase Auth.

El acceso al espacio financiero se realizará mediante una relación de membresía.

No permitir que cualquier usuario se agregue a un espacio financiero sin autorización.

El diseño debe contemplar invitación, aceptación y activación de la membresía.

---

# 5. MÓDULOS FUNCIONALES

La aplicación se construirá por fases, pero la arquitectura inicial debe contemplar todos los módulos descritos aquí.

## MÓDULO 1. DASHBOARD FINANCIERO

Será la pantalla principal de FINANCIA.

Su objetivo es presentar una visión rápida de la situación financiera actual y futura.

Debe mostrar:

**Situación actual**
- Saldo total en cuentas.
- Dinero disponible.
- Dinero comprometido.
- Dinero destinado a ahorro.
- Deudas pendientes.
- Obligaciones próximas.

**Situación proyectada**
- Ingresos esperados.
- Ingresos confirmados.
- Gastos programados.
- Pagos próximos.
- Saldo proyectado.
- Dinero disponible después de compromisos.

**Información complementaria**
- Próximo ingreso.
- Próximos pagos.
- Deudas próximas a vencer.
- Metas de ahorro.
- Resumen del periodo actual.

Debe manejar periodos quincenales:

- Del día 1 al 15.
- Del día 16 al último día del mes.

Las fechas deben corresponder al calendario real.

**Regla fundamental:** nunca confundir un ingreso esperado con dinero que ya se recibió.

El dashboard debe diferenciar claramente:

- Saldo real.
- Saldo proyectado.
- Dinero comprometido.
- Dinero disponible.

No presentar como disponible dinero que ya tiene un destino u obligación.

## MÓDULO 2. MOVIMIENTOS FINANCIEROS

Permitir registrar:

- Ingresos.
- Gastos.
- Transferencias.
- Pagos de deudas.
- Préstamos.
- Aportaciones a ahorro.
- Aportaciones a tandas.
- Compras a meses sin intereses.
- Ajustes y movimientos necesarios para conciliación.

### Experiencia de captura

El registro de un movimiento debe ser rápido, idealmente en 10 a 15 segundos para operaciones sencillas.

Campos básicos:

- Tipo de movimiento.
- Importe.
- Fecha.
- Cuenta.
- Categoría.
- Descripción.
- Responsable económico.
- Persona que realizó el registro.

Los campos adicionales deben aparecer cuando sean necesarios.

Considerar:

- Categorías personalizables.
- Descripciones rápidas.
- Movimientos recurrentes.
- Comprobantes.
- Captura mediante lenguaje natural como funcionalidad futura.
- Edición y cancelación controladas.
- Prevención de duplicados.
- Historial de cambios.

### Reglas contables

Una transferencia entre cuentas propias no es un ingreso ni un gasto consolidado.

Una transferencia entre cuentas de dos personas tampoco debe generar automáticamente un ingreso o gasto económico.

Los movimientos deben distinguir el flujo de efectivo de la naturaleza económica de la operación.

Evitar contabilizar dos veces una misma compra cuando se registra posteriormente su pago con tarjeta.

## MÓDULO 3. PLANEACIÓN QUINCENAL

Permitir organizar el dinero por periodos de pago.

El usuario debe poder visualizar:

- Dinero disponible al inicio.
- Ingresos previstos.
- Ingresos confirmados.
- Gastos fijos.
- Gastos variables.
- Deudas.
- Compromisos.
- Ahorros.
- Saldo proyectado.

Debe existir un calendario de pagos e ingresos.

Permitir simular escenarios sin alterar los movimientos reales.

Ejemplo:

¿Qué sucede si adelanto el pago de una deuda?

¿Qué sucede si compro algo antes de mi siguiente quincena?

¿Qué sucede si recibo menos dinero del esperado?

Las simulaciones deben estar separadas de los registros contables reales.

## MÓDULO 4. DEUDAS

Administrar deudas personales, compartidas y obligaciones financieras.

Información mínima:

- Acreedor.
- Responsable económico.
- Importe original.
- Saldo pendiente.
- Tasa de interés.
- Fecha de contratación.
- Fecha de vencimiento.
- Periodicidad.
- Importe de pago.
- Capital.
- Intereses.
- Historial de pagos.
- Estado de la deuda.

Contemplar:

- Tarjetas de crédito.
- Préstamos personales.
- Créditos bancarios.
- Compras a meses sin intereses.
- Préstamos entre personas.
- Deudas compartidas.
- Deudas pagadas por una persona en beneficio de otra.

### Reglas

Distinguir capital e intereses.

Un pago debe reducir el saldo de la obligación conforme a su distribución.

No asumir que el pago total de una tarjeta equivale al gasto del periodo: las compras ya pudieron haberse registrado previamente.

Los meses sin intereses representan compromisos futuros y deben reflejarse en las proyecciones de flujo de efectivo.

## MÓDULO 5. ACUERDOS FINANCIEROS ENTRE USUARIOS

Este módulo es especialmente importante.

Permitirá documentar acuerdos económicos entre los dos usuarios.

Ejemplos:

- Una persona presta dinero a la otra.
- Una persona paga una deuda de la otra.
- Ambas aportan dinero para una meta.
- Una persona adelanta dinero para una compra compartida.
- Se acuerda devolver dinero en determinadas fechas.
- Se comparte un gasto de manera proporcional.

Cada acuerdo debe incluir:

- Participantes.
- Importe.
- Concepto.
- Responsable de aportar.
- Beneficiario.
- Distribución de responsabilidades.
- Fecha de creación.
- Fecha o calendario de cumplimiento.
- Estado.
- Evidencia de aceptación.
- Historial de aportaciones y pagos.

### Reglas obligatorias

**Aceptación mutua**

Los acuerdos que impliquen obligaciones entre usuarios deben contar con aceptación de las personas involucradas.

**Responsabilidad bancaria y personal separadas**

Ejemplo:

Una persona utiliza su tarjeta bancaria para liquidar una deuda de la otra.

Deben existir dos obligaciones diferenciadas:

1. La deuda bancaria de la persona titular de la tarjeta.
2. El compromiso de reembolso de la otra persona.

No convertirlas en una sola deuda.

**Pagos confirmados**

Registrar quién realizó el pago y quién lo confirmó.

**Reembolsos por definir**

Cuando todavía no exista un acuerdo sobre el reembolso, permitir que el estado sea “Por definir”.

No asumir automáticamente una fecha, importe o responsable.

**Trazabilidad**

Los cambios de importe, responsables o condiciones deben conservar historial.

## MÓDULO 6. TANDA

Administrar tandas de manera independiente y transparente.

El sistema debe permitir que una persona sea simultáneamente administradora y participante.

Registrar:

- Nombre de la tanda.
- Administrador.
- Participantes.
- Importe de aportación.
- Frecuencia.
- Fechas de aportación.
- Orden de entrega.
- Turnos.
- Aportaciones recibidas.
- Entregas realizadas.
- Faltantes.
- Conciliaciones.

### Reglas financieras

El dinero recibido de participantes no constituye automáticamente ingreso personal del administrador.

Los fondos pertenecientes a terceros deben mantenerse identificados.

No compensar faltantes de la tanda con dinero personal sin registrar explícitamente esa operación.

Distinguir:

- Dinero propio.
- Dinero recibido de participantes.
- Dinero pendiente de entregar.
- Dinero entregado.
- Diferencias por conciliar.

El sistema debe facilitar la detección de faltantes y retrasos.

## MÓDULO 7. SIMULADOR DE COMPRAS

Permitir evaluar si una compra es financieramente viable.

La evaluación debe considerar:

- Dinero disponible.
- Compromisos existentes.
- Próximos ingresos.
- Próximos pagos.
- Deudas.
- Ahorros.
- Fechas de vencimiento.
- Gastos necesarios.
- Escenarios de financiamiento.

Permitir comparar:

- Compra de contado.
- Compra financiada.
- Meses sin intereses.
- Compra con tarjeta.
- Compra aplazada.

Mostrar el efecto de cada alternativa sobre el flujo de efectivo.

No recomendar una compra únicamente porque exista saldo suficiente en una cuenta.

Una compra puede ser técnicamente pagable, pero financieramente inconveniente si compromete obligaciones próximas.

Las simulaciones no deben modificar movimientos reales.

## MÓDULO 8. METAS Y COMPRAS FUTURAS

Permitir registrar objetivos financieros y compras que se desean realizar más adelante.

Información:

- Nombre del objetivo.
- Descripción.
- Precio estimado.
- Prioridad.
- Fecha objetivo.
- Importe ahorrado.
- Importe faltante.
- Método de pago previsto.
- Posibilidad de financiamiento.
- Estado.

Permitir relacionar una meta con aportaciones de ahorro.

Incluir la posibilidad de pausar una compra durante 24 horas antes de tomar una decisión, de manera opcional y sin imponer restricciones.

## MÓDULO 9. DESPENSA Y SUPERMERCADO

Este módulo debe ayudar a controlar compras y consumo doméstico.

Funciones:

- Inventario sencillo.
- Cantidades aproximadas.
- Lista de compras.
- Categorías de productos.
- Historial de compras.
- Registro de consumo.
- Detección de productos frecuentes.
- Seguimiento de desperdicio confirmado.
- Relación entre visitas al supermercado y movimientos financieros.

El sistema debe permitir identificar:

- Qué productos existen.
- Qué productos hacen falta.
- Qué productos se compran frecuentemente.
- Qué productos se consumen más.
- Qué productos se desperdician.

### Reglas

No registrar desperdicio si el usuario no lo confirma.

No duplicar el gasto de supermercado al vincular una visita con un movimiento financiero.

La visita y el movimiento financiero pueden relacionarse, pero no deben representar dos gastos distintos.

## MÓDULO 10. ASISTENTE FINANCIERO

Incorporar un asistente que permita consultar la información de FINANCIA mediante preguntas en lenguaje natural.

Ejemplos:

- ¿Cuánto dinero tengo disponible?
- ¿Cuánto debo antes de la siguiente quincena?
- ¿Puedo comprar algo de $3,000?
- ¿Qué deudas debería revisar primero?
- ¿Cuánto hemos ahorrado?
- ¿Qué pagos vencen esta semana?
- ¿Cuánto dinero corresponde aportar a cada persona?

### Reglas de seguridad y confiabilidad

Los cálculos financieros deben realizarse mediante lógica determinista del sistema.

La IA puede interpretar preguntas, explicar resultados y presentar escenarios.

La IA no debe:

- Inventar saldos.
- Inventar ingresos.
- Crear deudas sin autorización.
- Modificar acuerdos.
- Confirmar pagos.
- Autorizar compras.
- Ejecutar operaciones financieras por su cuenta.

Las respuestas deben basarse en información real y actualizada de la base de datos.

Cuando no exista información suficiente, debe indicarlo claramente.

Este módulo puede implementarse en una fase posterior.

## MÓDULO 11. RECORDATORIOS Y CIERRE FINANCIERO

Permitir configurar recordatorios para:

- Pagos.
- Deudas.
- Fechas de vencimiento.
- Ingresos previstos.
- Aportaciones.
- Metas.
- Acuerdos.
- Compras programadas.

Incluir un cierre semanal que permita revisar:

- Ingresos recibidos.
- Gastos realizados.
- Compromisos cubiertos.
- Pagos pendientes.
- Variaciones frente a lo planeado.
- Saldo actual.
- Próximas obligaciones.

El cierre debe ayudar a organizar, no convertirse en una evaluación negativa del usuario.

---

# 6. REGLAS CONTABLES Y DE NEGOCIO TRANSVERSALES

Estas reglas tienen prioridad sobre las decisiones visuales o de implementación.

## 6.1 Separación del dinero

No mezclar:

- Dinero personal.
- Dinero compartido.
- Dinero perteneciente a terceros.
- Dinero destinado a ahorro.
- Dinero comprometido.
- Dinero recibido en administración.

## 6.2 Identidad y responsabilidad

Diferenciar siempre:

- Usuario que registra.
- Propietario económico.
- Responsable de la obligación.
- Pagador.
- Beneficiario.

## 6.3 Ingresos esperados

Un ingreso esperado no aumenta el saldo real.

Solo debe incorporarse al saldo real cuando se confirme su recepción.

## 6.4 Gastos comprometidos

Un importe destinado a cubrir una obligación futura no debe presentarse como dinero libremente disponible.

## 6.5 Transferencias

Las transferencias no deben incrementar ni disminuir artificialmente el resultado financiero consolidado.

## 6.6 Tarjetas de crédito

Distinguir compras, deuda generada, pagos realizados, capital e intereses.

Evitar duplicar el gasto al registrar tanto la compra como el pago de la tarjeta.

## 6.7 Meses sin intereses

Cada mensualidad debe generar un compromiso futuro que afecte la proyección del dinero disponible.

## 6.8 Préstamos

Distinguir el desembolso del préstamo, la obligación de devolución y los pagos realizados.

## 6.9 Acuerdos

Los acuerdos entre personas deben conservar sus participantes, condiciones, aceptación e historial.

## 6.10 Tandas

Los fondos de participantes no son ingresos personales.

## 6.11 Simulaciones

Nunca deben modificar los movimientos reales.

## 6.12 Auditoría

Las operaciones relevantes deben ser trazables.

## 6.13 Precisión monetaria

Utilizar `NUMERIC(14,2)` o una representación decimal equivalente en la base de datos.

No utilizar tipos de punto flotante para almacenar dinero.

La moneda inicial será MXN.

Diseñar el modelo para permitir incorporar otras monedas posteriormente, sin necesidad de implementarlas en el MVP.

## 6.14 Fechas

Almacenar fechas y horas de forma consistente.

Considerar la zona horaria de México y evitar errores en periodos quincenales, vencimientos y movimientos cercanos al cambio de día o mes.

---

# 7. EXPERIENCIA DE USUARIO (UX/UI)

La aplicación debe ser extremadamente intuitiva.

El usuario no debe necesitar conocimientos contables o financieros para utilizarla.

## 7.1 Principios de diseño

- Diseño limpio.
- Apariencia moderna y profesional.
- Interfaz amigable.
- Mobile-first.
- Botones grandes.
- Pocos pasos.
- Formularios cortos.
- Navegación clara.
- Jerarquía visual.
- Uso moderado de colores.
- Iconografía consistente.
- Gráficas fáciles de interpretar.
- Textos breves y sencillos.

Evitar pantallas saturadas de información.

## 7.2 Accesibilidad cognitiva

Diseñar para personas que pueden tener dificultades de concentración, organización o seguimiento de tareas.

Por ello:

- Evitar demasiadas decisiones en una sola pantalla.
- Utilizar asistentes paso a paso cuando sea conveniente.
- Mostrar primero la información importante.
- Dividir operaciones complejas en pasos pequeños.
- Utilizar ejemplos.
- Explicar términos financieros con lenguaje cotidiano.
- Mostrar confirmaciones claras.
- Evitar alertas innecesarias.
- Permitir corregir errores fácilmente.

## 7.3 Lenguaje

Utilizar lenguaje cotidiano.

Ejemplo:

En lugar de “Flujo de efectivo proyectado”, utilizar “Dinero que tendrás después de tus próximos pagos”.

Se pueden mostrar los términos técnicos como información complementaria.

## 7.4 Navegación

Proponer una navegación sencilla que permita acceder rápidamente a:

- Inicio.
- Movimientos.
- Planeación.
- Deudas.
- Más módulos.

En móvil, considerar navegación inferior.

En escritorio, utilizar una estructura que aproveche mejor el espacio.

## 7.5 Retroalimentación

Cada operación debe ofrecer confirmación clara.

Ejemplos:

- Movimiento registrado.
- Pago confirmado.
- Acuerdo pendiente de aceptación.
- Cambios sincronizados.
- No fue posible sincronizar.

Los errores deben explicar qué sucedió y qué puede hacer el usuario.

No mostrar mensajes técnicos innecesarios.

---

# 8. ARQUITECTURA DE DATOS

Diseñar un modelo relacional en PostgreSQL.

No crear todas las tablas inmediatamente. Primero presentar un diagrama entidad-relación, explicar las relaciones y validar la normalización.

El modelo debe contemplar las siguientes entidades conceptuales.

## 8.1 Usuarios y espacios compartidos

- `profiles`
- `households`
- `household_members`
- Invitaciones o mecanismos de vinculación de usuarios.

## 8.2 Cuentas y movimientos

- `accounts`
- `categories`
- `transactions`
- `transaction_entries`
- `recurring_transactions`
- `account_reconciliations`

## 8.3 Planeación financiera

- `budgets`
- `scheduled_payments`
- `financial_periods`

## 8.4 Deudas

- `debts`
- `debt_payments`

## 8.5 Acuerdos

- `financial_agreements`
- `agreement_payments`
- `agreement_contributions`
- `agreement_schedules`
- `agreement_confirmations`

## 8.6 Metas y compras

- `purchase_plans`
- `purchase_scenarios`
- `savings_goals`

## 8.7 Tandas

- `tandas`
- `tanda_members`
- `tanda_turns`
- `tanda_contributions`
- `tanda_disbursements`
- `tanda_reconciliations`

## 8.8 Despensa

- `pantry_categories`
- `pantry_items`
- `pantry_movements`
- `shopping_lists`
- `shopping_list_items`
- `shopping_trips`
- `product_consumption`
- `waste_records`

## 8.9 Recordatorios y auditoría

- `financial_reminders`
- `financial_checkins`
- `audit_logs`

Esta lista es una referencia inicial, no una obligación de crear una tabla por cada elemento.

Puedes proponer ajustes para evitar redundancias, relaciones incorrectas o complejidad innecesaria.

Para cada entidad propuesta, documentar:

- Propósito.
- Campos.
- Tipos de datos.
- Claves primarias.
- Claves foráneas.
- Restricciones.
- Relaciones.
- Índices.
- Reglas de acceso.
- Reglas de integridad.

El diseño debe permitir que cada operación tenga trazabilidad y pertenezca al espacio financiero correspondiente.

---

# 9. SEGURIDAD Y PROTECCIÓN DE INFORMACIÓN

La información financiera es sensible.

La seguridad debe formar parte del diseño desde el inicio.

## 9.1 Supabase Auth

Implementar autenticación mediante Supabase Auth.

Cada usuario tendrá su propia identidad.

Diseñar el acceso al espacio compartido mediante membresías autorizadas.

## 9.2 Row Level Security (RLS)

Activar RLS en todas las tablas que contengan información financiera o datos privados.

Las políticas deben garantizar:

- Un usuario solo accede a espacios de los que es miembro activo.
- Un usuario no puede consultar información de espacios ajenos.
- Un usuario no puede modificar membresías arbitrariamente.
- Los acuerdos respetan sus participantes y permisos.
- Las operaciones financieras no pueden manipularse mediante llamadas directas a la API.
- Los registros de auditoría tienen protección adecuada.

No confiar únicamente en las validaciones del frontend.

La base de datos debe aplicar las reglas de autorización.

## 9.3 Protección de credenciales

Nunca incluir:

- Claves `service_role` en el frontend.
- Secretos en el repositorio.
- Contraseñas en archivos de código.
- Tokens en documentos públicos.
- Credenciales en commits.

Utilizar variables de entorno.

Crear `.env.example` con nombres de variables y valores de ejemplo no secretos.

El archivo `.env.local` debe permanecer fuera de Git.

La clave pública o publishable puede utilizarse en el cliente, acompañada siempre de políticas RLS correctamente configuradas.

## 9.4 Auditoría

Registrar cambios relevantes:

- Creación de movimientos.
- Modificación de importes.
- Cancelaciones.
- Pagos.
- Confirmaciones.
- Cambios de responsables.
- Aceptación o rechazo de acuerdos.
- Modificaciones de información sensible.

La auditoría debe conservar actor, fecha, acción y referencia al registro afectado.

## 9.5 Backups y recuperación

Documentar:

- Mecanismos de respaldo disponibles.
- Frecuencia y limitaciones del plan contratado.
- Procedimiento de exportación.
- Procedimiento de restauración.
- Pruebas de recuperación.
- Responsabilidades de mantenimiento.

No asumir que el plan gratuito ofrece respaldos automáticos con las mismas garantías que un plan de pago.

---

# 10. SINCRONIZACIÓN EN TIEMPO REAL

La aplicación será compartida entre dos usuarios.

Por lo tanto, los cambios realizados por una persona deben reflejarse en la sesión de la otra sin tener que recargar manualmente la página.

Utilizar Supabase Realtime cuando corresponda.

Contemplar:

- Suscripciones a cambios relevantes.
- Actualización de dashboards.
- Actualización de movimientos.
- Cambios en acuerdos.
- Confirmaciones de pagos.
- Estados de sincronización.
- Reconexión automática.
- Manejo de sesiones desconectadas.

## 10.1 Ediciones simultáneas

Diseñar un mecanismo para detectar conflictos.

No permitir que una actualización sobrescriba silenciosamente un cambio más reciente.

Evaluar control de concurrencia optimista mediante versión del registro o `updated_at`.

Para operaciones financieras críticas, aplicar transacciones de base de datos.

## 10.2 Idempotencia

Las operaciones financieras no deben duplicarse por reintentos, reconexiones o solicitudes repetidas.

Evaluar identificadores de idempotencia para operaciones críticas.

## 10.3 Disponibilidad sin conexión

Para el MVP no es obligatorio implementar un modo offline completo.

La aplicación puede conservar la interfaz disponible y mostrar información previamente cargada cuando sea técnicamente viable.

Sin embargo:

- No confirmar operaciones financieras sensibles sin conexión.
- No presentar operaciones pendientes como registradas definitivamente.
- Mostrar claramente cuándo no existe conexión.
- Reintentar de manera segura cuando vuelva la conexión.
- Evitar duplicados al recuperar la conectividad.

---

# 11. ALMACENAMIENTO DE ARCHIVOS

Utilizar Supabase Storage cuando sea necesario almacenar:

- Comprobantes.
- Documentos relacionados con deudas.
- Evidencias de pagos.
- Archivos de acuerdos.

Los archivos deben tener controles de acceso y políticas adecuadas.

No almacenar información privada mediante enlaces públicos innecesarios.

Evaluar límites de tamaño y formatos permitidos.

---

# 12. PUBLICACIÓN Y DESPLIEGUE

La aplicación debe publicarse mediante Vercel, conectado al repositorio de GitHub.

## 12.1 Ambientes

Separar, en la medida que la infraestructura lo permita:

- Desarrollo local.
- Pruebas.
- Producción.

Evitar que las pruebas modifiquen datos financieros reales.

## 12.2 Despliegue

Documentar:

1. Preparación del proyecto.
2. Configuración de variables de entorno.
3. Conexión con GitHub.
4. Configuración de Vercel.
5. Compilación.
6. Despliegue.
7. Verificación de funcionamiento.
8. Publicación de cambios posteriores.

## 12.3 URL

FINANCIA debe contar con una dirección HTTPS accesible desde computadora y teléfonos.

No es necesario comprar un dominio propio en la primera versión.

## 12.4 Continuidad

El proyecto debe poder descargarse y ejecutarse desde otra computadora.

Documentar los pasos para:

- Clonar el repositorio.
- Instalar dependencias.
- Configurar variables de entorno.
- Aplicar migraciones.
- Ejecutar localmente.
- Publicar cambios.

---

# 13. ROADMAP DE IMPLEMENTACIÓN

El desarrollo debe organizarse por fases.

No implementar todo al mismo tiempo.

## FASE 0. PREPARACIÓN Y DISEÑO

Objetivo: dejar definido cómo se construirá FINANCIA.

Entregables:

- Arquitectura.
- Modelo de datos.
- Diagrama entidad-relación.
- Matriz de permisos.
- Reglas contables.
- Diseño de navegación.
- Propuesta visual.
- Estructura de carpetas.
- Estrategia de seguridad.
- Estrategia de sincronización.
- Plan de implementación.
- Riesgos y decisiones pendientes.

No escribir funcionalidades todavía.

## FASE 1. FUNDACIÓN TÉCNICA

Objetivo: comprobar que la arquitectura funciona.

Incluye:

- Proyecto React y TypeScript.
- Configuración de Vite.
- Tailwind.
- Componentes visuales.
- Configuración de Supabase.
- Autenticación.
- Modelo de usuarios.
- Espacio financiero compartido.
- Políticas RLS iniciales.
- PWA.
- Conexión con Realtime.

### Prueba obligatoria de dos usuarios

Antes de desarrollar los módulos financieros, demostrar que:

1. El usuario A puede iniciar sesión.
2. El usuario B puede iniciar sesión.
3. Ambos pertenecen al mismo espacio financiero.
4. Ambos pueden consultar información autorizada.
5. El usuario A registra un cambio de prueba.
6. El usuario B lo visualiza sin recargar manualmente.
7. Un usuario ajeno al espacio no puede acceder.
8. La aplicación puede recuperarse de una desconexión.

No utilizar datos financieros reales durante estas pruebas.

## FASE 2. MVP FINANCIERO

Objetivo: permitir utilizar FINANCIA para organizar la economía cotidiana.

Incluir:

- Dashboard.
- Cuentas.
- Categorías.
- Movimientos.
- Ingresos y gastos.
- Transferencias.
- Planeación quincenal.
- Compromisos.
- Calendario.
- Saldo real y proyectado.
- Disponible financiero.

Esta fase debe ser funcional, segura y consistente.

## FASE 3. DEUDAS Y ACUERDOS

Incluir:

- Registro de deudas.
- Pagos.
- Capital e intereses.
- Meses sin intereses.
- Acuerdos entre usuarios.
- Confirmaciones.
- Responsabilidades económicas.
- Historial.

## FASE 4. TANDAS

Incluir:

- Participantes.
- Aportaciones.
- Turnos.
- Entregas.
- Conciliación.
- Faltantes.

## FASE 5. METAS Y SIMULADOR

Incluir:

- Metas de ahorro.
- Compras futuras.
- Simulador de compras.
- Escenarios de contado y financiamiento.

## FASE 6. DESPENSA

Incluir:

- Inventario.
- Listas.
- Compras.
- Consumo.
- Historial.
- Desperdicio confirmado.

## FASE 7. ASISTENTE Y AUTOMATIZACIÓN

Incluir:

- Consultas en lenguaje natural.
- Explicaciones financieras.
- Recordatorios.
- Cierre semanal.
- Automatizaciones autorizadas.

---

# 14. PRUEBAS Y CONTROL DE CALIDAD

No basta con que una pantalla se vea bien.

FINANCIA debe funcionar correctamente.

Implementar pruebas para:

- Autenticación.
- Autorización.
- Aislamiento entre espacios.
- RLS.
- Cálculos financieros.
- Transferencias.
- Pagos de deudas.
- Meses sin intereses.
- Acuerdos.
- Tandas.
- Movimientos duplicados.
- Concurrencia.
- Reconexión.
- Sincronización.
- Fechas y periodos quincenales.
- Diseño responsive.

## Casos financieros mínimos

**Caso 1. Transferencia**

Una persona transfiere $1,000 entre sus cuentas.

El saldo de origen disminuye y el de destino aumenta. No se registra un gasto ni un ingreso consolidado.

**Caso 2. Ingreso esperado**

Se registra un ingreso esperado de $10,000.

El saldo real no aumenta hasta confirmar que se recibió.

**Caso 3. Compra con tarjeta**

Se registra una compra de $2,000 con tarjeta.

Posteriormente se registra el pago de la tarjeta.

El sistema no debe contabilizar $4,000 de gasto.

**Caso 4. Préstamo entre usuarios**

Una persona presta $3,000 a la otra.

Debe existir una obligación de devolución, sin confundir el préstamo con un ingreso ordinario.

**Caso 5. Pago por cuenta de otra persona**

Una persona paga una deuda de la otra mediante su tarjeta.

Se conserva la obligación bancaria de la primera y el compromiso de reembolso de la segunda.

**Caso 6. Tanda**

El administrador recibe aportaciones de participantes.

El dinero recibido no debe incrementar sus ingresos personales.

**Caso 7. Concurrencia**

Dos usuarios intentan modificar simultáneamente el mismo registro.

El sistema debe detectar y resolver o rechazar el conflicto sin perder información.

---

# 15. DOCUMENTACIÓN DEL PROYECTO

Mantener documentación dentro del repositorio.

Como mínimo:

- `README.md`: descripción e instrucciones generales.
- `CLAUDE.md`: instrucciones permanentes para Claude Code.
- `docs/ARQUITECTURA.md`: arquitectura técnica.
- `docs/MODELO_DATOS.md`: entidades y relaciones.
- `docs/REGLAS_NEGOCIO.md`: reglas contables y financieras.
- `docs/SEGURIDAD.md`: autenticación, permisos y RLS.
- `docs/DEPLOYMENT.md`: publicación en Vercel.
- `docs/BACKUP_RESTORE.md`: respaldo y recuperación.
- `docs/ESTADO_PROYECTO.md`: estado actual.
- `docs/PENDIENTES.md`: pendientes, riesgos y decisiones abiertas.
- `supabase/migrations/`: migraciones versionadas.

Actualizar la documentación cada vez que se apruebe un cambio importante.

No dejar decisiones relevantes únicamente en el historial de conversación con Claude.

---

# 16. CONTROL DE CAMBIOS Y AUTORIZACIONES

El usuario es el propietario y responsable de aprobar las decisiones del producto.

Claude debe solicitar autorización antes de:

- Cambiar la arquitectura.
- Eliminar funcionalidades.
- Modificar reglas contables.
- Crear o eliminar tablas importantes.
- Ejecutar migraciones en producción.
- Modificar políticas de seguridad.
- Instalar dependencias que cambien significativamente el proyecto.
- Contratar servicios.
- Realizar operaciones que generen costos.
- Publicar cambios en producción.
- Eliminar información.
- Ejecutar operaciones irreversibles.

Para cada decisión importante presentar:

1. Situación actual.
2. Problema o necesidad.
3. Alternativas.
4. Recomendación.
5. Impacto.
6. Riesgos.
7. Autorización requerida.

---

# 17. CRITERIOS DE ACEPTACIÓN DEL PRODUCTO

FINANCIA podrá considerarse correctamente implementada cuando:

1. Los dos usuarios puedan acceder mediante cuentas individuales.
2. La información compartida se sincronice correctamente.
3. Los datos financieros estén protegidos mediante RLS.
4. Se distinga quién registra y a quién corresponde económicamente cada operación.
5. Los cálculos de saldo y disponibilidad sean consistentes.
6. Las transferencias no se contabilicen como ingresos o gastos.
7. Los compromisos futuros se reflejen correctamente.
8. Las deudas y acuerdos conserven sus responsabilidades.
9. Los movimientos sean auditables.
10. No existan duplicados por reintentos.
11. La aplicación funcione en Windows, Android y iPhone.
12. La PWA pueda instalarse cuando el dispositivo lo permita.
13. La aplicación esté publicada mediante Vercel.
14. El repositorio y los servicios permanezcan bajo propiedad del usuario.
15. El proyecto pueda mantenerse y continuarse sin depender de la cuenta de Claude utilizada inicialmente.
16. Exista documentación suficiente para instalar, ejecutar, mantener, respaldar y recuperar el sistema.

---

# 18. PRIMER ENTREGABLE SOLICITADO A CLAUDE CODE

Después de leer este documento, debes generar una propuesta técnica integral.

La propuesta debe contener los siguientes apartados:

**A. Análisis del producto**
- Comprensión de FINANCIA.
- Problema que resuelve.
- Usuarios.
- Alcance funcional.
- Principios fundamentales.

**B. Arquitectura**
- Diagrama de arquitectura.
- Componentes.
- Comunicación entre frontend y Supabase.
- Uso de Realtime.
- PWA.
- Despliegue.

**C. Modelo de datos**
- Diagrama entidad-relación.
- Entidades propuestas.
- Relaciones.
- Normalización.
- Reglas de integridad.
- Datos que deben conservarse por auditoría.

**D. Seguridad**
- Autenticación.
- Membresías.
- RLS.
- Matriz de permisos.
- Protección de credenciales.
- Almacenamiento de archivos.

**E. Reglas financieras**
- Tratamiento de ingresos y gastos.
- Transferencias.
- Deudas.
- Meses sin intereses.
- Acuerdos.
- Tandas.
- Disponibilidad financiera.
- Proyecciones.

**F. Experiencia de usuario**
- Mapa de navegación.
- Pantallas.
- Flujos principales.
- Propuesta de dashboard.
- Captura de movimientos.
- Diseño móvil y escritorio.

**G. Sincronización**
- Estrategia Realtime.
- Manejo de desconexiones.
- Concurrencia.
- Idempotencia.
- Recuperación.

**H. Roadmap**
- Fases.
- Dependencias.
- Entregables.
- Pruebas.
- Riesgos.

**I. Infraestructura**
- GitHub.
- Supabase.
- Vercel.
- Variables de entorno.
- Migraciones.
- Respaldos.
- Publicación.
- Continuidad.

**J. Decisiones pendientes**
Presenta todas las preguntas que necesiten respuesta del propietario antes de desarrollar.

Prioriza las preguntas que afecten el modelo de datos, la contabilidad, los permisos y la seguridad.

No hagas preguntas sobre decisiones que puedan resolverse técnicamente sin afectar el comportamiento del producto.

---

# 19. INSTRUCCIÓN FINAL: NO DESARROLLAR TODAVÍA

Por el momento, tu tarea consiste únicamente en analizar y presentar la propuesta solicitada.

**No ejecutes `npm install`, no crees componentes, no generes tablas, no ejecutes SQL, no modifiques archivos y no realices commits.**

Puedes inspeccionar los archivos existentes para conocer el estado del repositorio, pero no debes alterarlos.

Si encuentras información que contradiga este documento, indícala antes de continuar.

Al finalizar, presenta:

1. Tu comprensión del proyecto.
2. La arquitectura recomendada.
3. El modelo de datos propuesto.
4. Los riesgos detectados.
5. Las decisiones que necesitan aprobación.
6. El plan de trabajo por fases.

Espera mi autorización expresa para comenzar la Fase 1.

**La prioridad es construir una aplicación financieramente confiable, segura, intuitiva, mantenible y verdaderamente útil para sus dos usuarios.**
