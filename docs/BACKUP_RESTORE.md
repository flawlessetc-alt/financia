# FINANCIA — Respaldo y recuperación

La estrategia completa está en `PROPUESTA_ARQUITECTURA_FINANCIA.md`, sección N. Este documento es el procedimiento operativo y la bitácora.

## Qué se respalda
1. Base de datos: roles + esquema + datos de `public`, `auth` y `storage`.
2. Archivos de Storage (cuando existan comprobantes).
3. Configuración no versionada (Auth, URL, plantillas de correo) — lista en `DEPLOYMENT.md`, paso 3.
4. Secretos: solo en el gestor de contraseñas del propietario.

Un CSV **no** es un respaldo.

## Frecuencia (D16, aprobada 13-dic-2026)
Semanal + obligatorio antes de cada migración en producción. Retención: 8 semanales + 12 mensuales. Cifrado AES-256; clave en el gestor de contraseñas.

## Procedimiento
Herramientas: cliente de PostgreSQL 17.12 (`winget install PostgreSQL.PostgreSQL.17`, solo *command line tools*; mismo número de versión que el servidor de Supabase).

Conexión (Session pooler, puerto 5432): host `aws-1-us-west-2.pooler.supabase.com`, usuario `postgres.<project-ref>`, base `postgres`, `PGSSLMODE=require`. La contraseña vive **solo** en `.env.local` como `SUPABASE_DB_PASSWORD` (sin prefijo `VITE_`) y en el gestor de contraseñas; se pasa por la variable `PGPASSWORD`, nunca en la línea de comandos.

Los respaldos se guardan **fuera del repositorio**: `C:\Users\<usuario>\FINANCIA_respaldos\<fecha>\`.

1. `pg_dumpall --roles-only --no-role-passwords -f roles.sql`
2. `pg_dump -Fc -f financia_completo.dump` (todos los esquemas)
3. Conteos de la base de origen → `conteos_origen.txt`
4. Huella SHA-256 del `.dump` → `financia_completo.dump.sha256`
5. Verificación de integridad: `pg_restore -f -` del archivo completo y comparación de filas por tabla, funciones y políticas contra `conteos_origen.txt`.
6. Restauración de prueba en una base local temporal, con los binarios portátiles de PostgreSQL 17.12 (`postgresql-17.12-4-windows-x64-binaries.zip` de EnterpriseDB; las *command line tools* no traen lo necesario para crear un servidor). Se descomprimen en una carpeta temporal, sin instalar ni crear servicios:
   1. `initdb -U postgres -A trust` y `pg_ctl start` en el puerto 54329, solo `localhost`.
   2. `psql -f roles.sql`. Errores esperados: `postgres already exists`, `permission denied to alter role` (bien: el `postgres` local sigue siendo superusuario) y los `GRANT ... GRANTED BY supabase_admin`, que se vuelven a ejecutar quitando `GRANTED BY`.
   3. `createdb restore_test` y `pg_restore -d restore_test financia_completo.dump`. Errores esperados: solo los de `supabase_vault` (módulo interno de Supabase, existe solo en sus servidores; FINANCIA no lo usa).
   4. Comparar los conteos con `conteos_origen.txt` y ejecutar `supabase/tests/fase1_pruebas.sql` (termina en ROLLBACK).
   5. `pg_ctl stop` y borrar la base temporal (contiene una copia de datos reales).

   Los binarios se conservan en `C:\Users\<usuario>\FINANCIA_herramientas\pgsql` (fuera del repositorio) y el script `scripts/local-db/probar-migraciones.ps1` automatiza los pasos 1–5 para probar cada migración antes de aplicarla.

7. **Comprobantes (Storage)**, después del paso 2, en la misma carpeta del respaldo:
   `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\respaldo\respaldar-comprobantes.ps1 -Destino '<carpeta del respaldo>'`
   Usa la sesión de la CLI de Supabase (no guarda claves), solo lee, y deja en `storage\` cada archivo con su ruta original más `manifiesto.csv` (ruta, bytes, SHA-256, si fue retirado). Comprueba que cada archivo descargado tenga el tamaño que dice Storage y la huella que guardó la base al registrarlo; si algo no coincide, termina con "hubo fallas".
   **Para recuperar** archivos: `npx.cmd supabase storage cp --remote --experimental -r <carpeta>\storage\<id del espacio> ss:///attachments/<id del espacio>` (con autorización; nunca se borran los existentes).

Pendiente: cifrado AES-256 de los archivos (D16).

## Bitácora

| Fecha | Tipo | Resultado | Notas |
|---|---|---|---|
| 13-dic-2026 | Completo (roles + base, 488 KB) | ✔ Archivo legible y completo: filas de las 8 tablas de `public` y `auth.users`, 14 funciones `private`, 9 `public` y 9 políticas coinciden con el origen | Datos: solo las 2 cuentas reales y la prueba de 2 usuarios |
| 13-dic-2026 | Restauración de prueba (base local temporal) | ✔ Conteos idénticos al origen; RLS activo en las 8 tablas; `fase1_pruebas.sql` → TODAS LAS PRUEBAS PASARON | Solo 8 errores esperados de `supabase_vault`. Base temporal y binarios borrados al terminar |
| 13-dic-2026 | Completo antes de la migración 2A (488 KB) | ✔ Archivo legible; conteos guardados (`2026-12-13_antes-2A`) | Probado con `probar-migraciones.ps1`: migración 2A + pruebas fase 1 y 2A pasan en la copia local |
| 16-dic-2026 | Completo antes de la migración 2B (645 KB) | ✔ Archivo legible; conteos guardados (`2026-12-16_antes-2B`) | Migración 2B probada antes en copia local (`probar-migraciones.ps1`: fase 1, 2A y 2B pasan) |
| 16-dic-2026 | Completo antes de la migración 2C (740 KB) | ✔ Archivo legible; conteos guardados (`2026-12-16_antes-2C`), iguales a los de antes de la 2B | Migración 2C probada antes en copia local (fase 1, 2A, 2B y 2C pasan) |
| 16-dic-2026 | Migración 2C aplicada en Supabase | ✔ `fase1`, `fase2a`, `fase2b` y `fase2c_pruebas.sql` → TODAS LAS PRUEBAS PASARON en remoto | Tablas nuevas sin filas; sin cuentas ni movimientos reales todavía |
| 16-dic-2026 | Completo antes de la migración 2D (861 KB) | ✔ Archivo legible; conteos guardados (`2026-12-16_antes-2D`), iguales a los de antes de la 2C | Migración 2D probada antes en copia local, con revisión de invariantes tras restaurar (BAK-05) |
| 16-dic-2026 | Migración 2D aplicada en Supabase | ✔ `fase1`, `fase2a`…`fase2d_pruebas.sql` → TODAS LAS PRUEBAS PASARON en remoto | Tablas nuevas y bucket `attachments` (privado) sin filas ni archivos. Desde ahora el respaldo debe incluir Storage (P3) |
| 17-dic-2026 | Comprobantes (Storage) con `respaldar-comprobantes.ps1` en `2026-12-16_antes-2D` | ✔ 0 de 0 archivos (bucket vacío); manifiesto y huella guardados | La descarga con archivos se comprueba con el primer comprobante de la prueba de uso |
| 13-dic-2026 | Migración 2A aplicada en Supabase | ✔ `fase1_pruebas.sql` y `fase2a_pruebas.sql` → TODAS LAS PRUEBAS PASARON en remoto; 30 categorías; "Ahorro común" renombrado | Sin cuentas ni movimientos reales todavía |
