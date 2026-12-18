# FINANCIA — Pendientes, riesgos y decisiones abiertas

## Decisiones abiertas (antes de la Fase 2)
Todas las decisiones previas a la Fase 2 se tomaron el 13-dic-2026 (ver `DECISIONES.md`). Queda **pospuesta D3b** (gastos compartidos: reparto, reembolso o aportación), que se retomará cuando quieran evaluar la casa compartida.

## Pendientes técnicos

| # | Pendiente | Cuándo |
|---|---|---|
| P1 | **Correos de confirmación:** el servicio de correo incluido en Supabase podría entregar solo a direcciones del equipo del proyecto (verificar en el panel). Si la segunda persona no recibe el correo: (a) crear su cuenta desde el panel con "Auto Confirm User", o (b) configurar un SMTP propio | Al hacer la prueba de 2 usuarios |
| P2 | **Un solo proyecto Supabase (D11):** antes de capturar datos reales, confirmar que no queden datos de prueba (las pruebas SQL se revierten solas; la pantalla "Prueba" sí guarda mensajes) y decidir si se separa producción. ✔ D11b: un solo proyecto; mensajes de "Prueba" borrados el 13-dic-2026 (0 en la base) | Antes de usar datos reales |
| P3 | Respaldos: ✔ primer respaldo y restauración de prueba (13-dic-2026). ✔ BAK-05 (restauración con revisión de invariantes) desde la 2D. Falta: cifrado AES-256, ✔ copia de Storage (`scripts/respaldo/respaldar-comprobantes.ps1`, 17-dic-2026), y completar el resto de BAK-01 a 07 | Fase 2 |
| P4 | Pruebas e2e automatizadas con 2 navegadores (Playwright). ✔ Parte simulada (P4b, `npm run test:e2e`) desde la 2B. Falta: prueba de 2 usuarios reales en tiempo real (se hace a mano con datos ficticios) | Fase 2 |
| P5 | ✔ 2D: las solicitudes sin respuesta se guardan en `sessionStorage` | — |
| P6 | ✔ 2D: carga por pantallas (177 KB comprimido al inicio) | — |
| P7 | 4 vulnerabilidades moderadas en dependencias de compilación de la PWA (`glob`/`minimatch` vía workbox). No llegan al navegador. Revisar cuando `vite-plugin-pwa` publique corrección | Revisión mensual |
| P8 | ✔ 2D: exportación personal al salir (D31, D32). Falta: avisar por correo a quien fue quitada (no hay servicio de correo; hoy la ve al volver a entrar) | Cuando haya correo (P1) |
| P9 | Modo oscuro | Fase 2 (diseño) |
| P10 | Fijar en Vercel una versión de Node soportada (≥ 22.22) | Al crear el proyecto en Vercel |
| P11 | **Pregunta abierta (3B):** si quien cobra decide perdonar lo que le deben, ¿cómo se registra? Hoy cancelar un acuerdo no mueve dinero y el saldo entre ustedes queda igual. No se programó una regla sin preguntar | Antes de la 3C |

## Riesgos vigentes
Ver propuesta, sección M.4. Cambios: R1 (repositorio público) aceptado por el propietario (D12), mitigado con reglas de no-secretos; R4 (pruebas sobre datos reales) mitigado con pruebas en transacciones revertidas (D11).
