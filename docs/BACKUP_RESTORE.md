# FINANCIA — Respaldo y recuperación

La estrategia completa está en `PROPUESTA_ARQUITECTURA_FINANCIA.md`, sección N. Este documento es el procedimiento operativo y la bitácora.

## Qué se respalda
1. Base de datos: roles + esquema + datos de `public`, `auth` y `storage`.
2. Archivos de Storage (cuando existan comprobantes).
3. Configuración no versionada (Auth, URL, plantillas de correo) — lista en `DEPLOYMENT.md`, paso 3.
4. Secretos: solo en el gestor de contraseñas del propietario.

Un CSV **no** es un respaldo.

## Frecuencia propuesta (D16, pendiente)
Semanal + obligatorio antes de cada migración en producción. Retención: 8 semanales + 12 mensuales. Cifrado AES-256; clave en el gestor de contraseñas.

## Procedimiento
Se completará al instalar las herramientas cliente de PostgreSQL 17 (requiere autorización; `supabase db dump` usa Docker, que no está instalado). Se validará con BAK-01 a BAK-07.

## Bitácora

| Fecha | Tipo | Resultado | Notas |
|---|---|---|---|
| — | — | — | Aún no hay datos reales |
