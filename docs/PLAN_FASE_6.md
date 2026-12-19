# FINANCIA — Plan de la Fase 6 (Despensa)

**Estado:** **aprobado** por el propietario (18-dic-2026) · **Fecha:** 18 de diciembre de 2026
**Base:** `PROPUESTA_ARQUITECTURA_FINANCIA.md` v0.2 (secciones E.11, M.1 fila 6 y tablas de la sección 8.8 del Documento Maestro), Módulo 9 del Documento Maestro, y las decisiones vigentes en `DECISIONES.md` (en especial D1, D3b y D10).
**Requiere:** Fase 2 publicada (lo está). Las Fases 3 a 5 no son necesarias, pero ya están publicadas. Decisiones D51–D54 tomadas el 18-dic-2026 (sección 7).

## 1. Objetivo

Que cada persona sepa **qué tiene en su casa, qué le hace falta, qué compra seguido, qué consume más y qué se le echa a perder**, y que sus idas al súper queden ligadas a lo que gastó, sin contar el gasto dos veces.

Reglas que no cambian:
- **Una visita al súper no es un gasto.** El gasto es el movimiento de siempre (Fase 2). La visita se **enlaza** a ese movimiento: juntos representan **un solo gasto** (E.11, cierre de la fase: "visita + movimiento = un gasto").
- La despensa **no mueve dinero**: inventario, listas, consumo y desperdicio no cambian saldos, disponible ni proyección.
- **No se registra desperdicio sin que la persona lo confirme** (Módulo 9).
- Los cálculos (existencias, frecuentes, diferencias entre la visita y el gasto) viven en la base. Toda escritura pasa por funciones RPC, como en todo FINANCIA.
- Cada quien tiene **su propia despensa** (D51). La otra persona la puede ver (D1) pero no la modifica.

## 2. Lo que ya existe y lo que falta

| Ya existe | Falta (Fase 6) |
|---|---|
| Gastos con categoría (por ejemplo "Supermercado"), cuenta, fecha y comprobante (Fase 2) | Saber qué productos se compraron en ese gasto |
| Captura rápida de un gasto (H.3) | Registrar la visita y su gasto en un solo paso, o enlazar una visita a gastos ya capturados |
| Exportación personal al salir (2D) | Incluir la despensa en la exportación |
| Nada de inventario, listas ni consumo | Productos con existencia, mínimo, lista de compras, consumo, desperdicio e historial |

## 3. Entregas

Tres entregas. Cada una se puede usar por sí sola y pide autorización para: respaldo → migración → pruebas SQL → commit/push → publicación.

### Entrega 6A — Inventario y lista de compras

- **Categorías de productos** (tabla `pantry_categories`): una lista por espacio con valores iniciales (frutas y verduras, carnes, lácteos, abarrotes, bebidas, congelados, limpieza, higiene, mascotas, otros). Se pueden agregar, renombrar y archivar, como las categorías de gastos.
- **Productos** (tabla `pantry_items`): de qué persona son (D51), nombre, categoría, **unidad** (pieza, kg, g, litro, ml, paquete) y un **mínimo** opcional (D52).
- **Existencia** = suma de sus movimientos de despensa (tabla `pantry_movements`): compra, consumo, ajuste y desperdicio. Igual que los saldos de las cuentas: la base la calcula y nunca se guarda a mano. Se usan cantidades con hasta 3 decimales (por ejemplo 0.250 kg). No puede quedar en negativo.
- **Ajustar existencia:** "Tengo X" corrige la cantidad con un movimiento de ajuste (para el primer inventario o cuando no cuadra lo anotado), y queda en el historial.
- **Lista de compras** (tablas `shopping_lists` y `shopping_list_items`): una lista abierta por persona. Se agregan productos del inventario o texto libre ("algo para la fiesta"), con la cantidad que se quiere comprar. **Hace falta:** los productos debajo de su mínimo aparecen como sugerencia para agregar a la lista, sin agregarse solos.
- **Pantallas:** Despensa (por categoría, con existencia, "hace falta" y búsqueda), alta y detalle del producto (existencia, mínimo, historial de movimientos), Lista de compras (marcar, quitar, agregar sugerencias). Despensa en el menú "Más".
- **Permisos:** solo la dueña o el dueño cambia su despensa; la otra persona la ve.

**Pruebas:** DES-01 a DES-08: alta y validaciones (unidad, cantidades, mínimo); existencia = suma de movimientos; ajuste; no quedar en negativo; "hace falta"; lista (agregar, quitar, texto libre); permisos (la otra persona solo ve); aislamiento entre espacios (SEC), idempotencia y auditoría. INV-6a: existencia de cada producto = suma de sus movimientos. Todas las suites anteriores siguen pasando.

### Entrega 6B — Visitas al súper ligadas a su gasto

- **Visita** (tabla `shopping_trips`): fecha, tienda (texto), de qué persona es, notas y productos comprados. **No tiene importe contable propio** (E.11).
- **Productos de la visita:** producto (o uno nuevo en ese momento), cantidad y **precio opcional** (D54). Cada línea suma a la existencia (movimiento de compra) y marca como comprado lo que estaba en la lista.
- **Enlazar con el gasto** (tabla `shopping_trip_transactions`): una visita se enlaza a **uno o varios gastos** (por ejemplo, parte con tarjeta y parte en efectivo), y **cada gasto solo puede estar en una visita** (D53, restricción única en la base). Solo gastos registrados de la misma persona.
  - **"Registrar visita y gasto"**: en un solo paso captura el gasto (con las mismas reglas de la Fase 2) y la visita enlazada, en una sola operación.
  - **"Enlazar a un gasto que ya capturé"**: busca entre los gastos de la persona que todavía no tienen visita.
- **Diferencia:** si se anotaron precios, la base compara la suma de los productos con la suma de los gastos enlazados y muestra la diferencia ("anotaste $820; el gasto fue $850: faltan $30 por anotar"). Solo es informativa (D54): no bloquea ni crea movimientos.
- **Anular el gasto** enlazado (Fase 2) no borra la visita: queda marcada "sin gasto válido" para que se enlace a otro. Las existencias no cambian, porque los productos sí se compraron.
- **Pantallas:** Visitas (lista por fecha con total de los gastos enlazados y diferencia), nueva visita (desde la lista de compras: lo marcado pasa a la visita), detalle. En el gasto se muestra "Visita al súper del 14 dic" con enlace.

**Pruebas:** VIS-01 a VIS-08: visita con productos y existencias; registrar visita y gasto en un paso (libro, disponible y auditoría); enlazar a uno y a varios gastos; un gasto en dos visitas → rechazado; gasto de otra persona → rechazado; anular el gasto; diferencia con y sin precios; idempotencia y permisos. **Prueba de cierre de la fase "visita + movimiento = un gasto":** el disponible, los saldos y los totales por categoría bajan una sola vez al enlazar, y no cambian al quitar el enlace. INV-6b: ninguna transacción está en más de una visita.

**Caso 9** (cifras escritas antes de programar): visita del 14 dic pagada con $600 de tarjeta y $250 en efectivo. Se anotan arroz 2 kg a $64.00, huevo 30 piezas a $96.00 y otros productos hasta sumar $820.00. Resultado esperado: el gasto total es $850 una sola vez, el disponible baja $250 hoy y la tarjeta queda con $600 más por pagar en su corte, la existencia del arroz sube 2 kg y la diferencia muestra $30.

### Entrega 6C — Consumo, desperdicio, historial y cierre de la fase

- **Consumo:** "Usé…" (cantidad) y "Se acabó" (deja la existencia en cero) desde el producto o la lista de la despensa. Es un movimiento de consumo; no toca dinero.
- **Desperdicio confirmado** (tabla `waste_records`): "Se echó a perder" pide confirmar la cantidad y el motivo (caducó, se echó a perder, otro). Valor estimado: el último precio anotado de ese producto × la cantidad, solo informativo. Sin confirmación no hay registro (Módulo 9).
- **Historial e indicadores** (calculados en la base, por persona y periodo):
  - **Frecuentes:** lo que más veces se compra (últimos 90 días).
  - **Más consumidos** y **más desperdiciados** (cantidad y valor estimado).
  - **Precio de un producto** a lo largo del tiempo (de los precios anotados).
  - **Súper por mes:** suma de los gastos enlazados a visitas, sin contar dos veces (de los movimientos, no de los productos).
- **Exportación personal** con la despensa (productos, movimientos, listas, visitas y desperdicio).
- Ajustes de pantalla que salgan de las pruebas de uso de las fases anteriores.
- **Prueba de uso** con datos ficticios en sus celulares: armar el primer inventario, hacer una lista, registrar una visita con su gasto, consumir y marcar algo desperdiciado.

**Pruebas:** CON-01 a CON-06: consumo, "se acabó", desperdicio solo con confirmación y su valor estimado; frecuentes, más consumidos y desperdiciados con cifras escritas antes; súper por mes igual a la suma de los gastos enlazados; exportación; permisos. INV-1 a INV-10 e INV-6. Todas las suites anteriores siguen pasando.

## 4. Cómo se comprueba que las cifras cuadran

Igual que en las fases anteriores:
- Las reglas en la base rechazan lo que no cuadra (cantidades negativas, existencias debajo de cero, un gasto en dos visitas, enlazar gastos ajenos).
- Los casos llevan cifras escritas antes de programar (Caso 9).
- `check_ledger_invariants` y los nuevos INV-6a/6b corren después de cada prueba.
- Las pruebas corren en transacciones que se revierten, con "hoy" fijo.

Lo nuevo es la **prueba de un solo gasto**: se comparan el disponible, los saldos y el total de la categoría antes y después de enlazar una visita. Solo deben cambiar al capturar el gasto, nunca al enlazarlo.

## 5. Qué no entra en la Fase 6

- Una despensa compartida entre las dos casas (D51). Se puede agregar después si se retoma D3b.
- Leer el ticket con la cámara (OCR) o escanear códigos de barras.
- Comparar precios entre tiendas o sugerir dónde comprar.
- Recetas, nutrición o planear comidas.
- Avisos fuera de la app, como "se va a caducar" o "te falta leche" (Fase 7).
- Repartir un gasto del súper entre las dos personas (D3b, pospuesta).

## 6. Riesgos y cómo se manejan

| Riesgo | Manejo |
|---|---|
| Contar el súper dos veces (la visita y el gasto) | La visita no tiene importe contable; cada gasto solo puede estar en una visita (restricción única) y la prueba de un solo gasto |
| Capturar todo el ticket se vuelve pesado | Precios opcionales (D54); la visita se arma desde la lista de compras; "Registrar visita y gasto" en un paso |
| Existencias que no cuadran con la realidad | "Tengo X" ajusta con un movimiento visible en el historial; la existencia siempre es la suma de movimientos |
| Desperdicio registrado sin querer | Solo con confirmación explícita y deshacible (anular el registro) |
| La fase crece | Tres entregas. OCR, códigos de barras, recetas y despensa compartida quedan fuera explícitamente |

## 7. Preguntas resueltas (18-dic-2026)

1. **D51 · Una despensa por persona.** Cada quien lleva el inventario, las listas y las visitas de su casa (D3b: cada persona vive en su casa). La otra persona la puede ver (D1) pero no la modifica.
2. **D52 · Cantidades con número y unidad.** Por ejemplo "2 kg de arroz" o "6 piezas de huevo", con un mínimo opcional que sugiere el producto para la lista de compras cuando la existencia baja de ahí.
3. **D53 · Una visita, uno o varios gastos.** Una visita se puede enlazar a varios gastos (pago dividido), y cada gasto solo puede estar en una visita, para nunca contarlo dos veces.
4. **D54 · Precios opcionales e informativos.** Se pueden anotar los precios de los productos para el historial; no mueven dinero. Si la suma no coincide con el gasto, la app solo muestra la diferencia.
