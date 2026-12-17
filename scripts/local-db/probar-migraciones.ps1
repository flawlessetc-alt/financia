<#
.SYNOPSIS
  Prueba migraciones nuevas en una base TEMPORAL local, creada a partir de un
  respaldo, antes de aplicarlas en Supabase. No toca la base real.

.DESCRIPTION
  1. Crea una base PostgreSQL 17 temporal (puerto 54329, solo localhost).
  2. Restaura roles y el respaldo indicado (errores esperados: supabase_vault).
  3. Aplica las migraciones indicadas, cada una en una sola transacción.
  4. Ejecuta todos los archivos de supabase/tests (terminan en ROLLBACK).
  5. Apaga y BORRA la base temporal (contiene una copia de datos reales).

  Requisitos: binarios portátiles de PostgreSQL 17.12 en $Herramientas\pgsql
  (ver docs/BACKUP_RESTORE.md) y un respaldo hecho con el procedimiento de
  ese documento. Este script no usa contraseñas ni se conecta a Supabase.

.EXAMPLE
  .\scripts\local-db\probar-migraciones.ps1 `
    -Respaldo C:\Users\yo\FINANCIA_respaldos\2026-12-13 `
    -Migraciones supabase\migrations\20261213200000_fase2a_cuentas_movimientos.sql
#>
param(
  [Parameter(Mandatory)] [string] $Respaldo,
  [Parameter(Mandatory)] [string[]] $Migraciones,
  [string] $Herramientas = "$env:USERPROFILE\FINANCIA_herramientas"
)

# 'Continue': en PowerShell 5.1 los avisos esperados de psql/pg_restore (por
# ejemplo "role postgres already exists") llegan como errores; este script
# decide qué es una falla revisando la salida y el código de salida.
$ErrorActionPreference = 'Continue'
$bin = Join-Path $Herramientas 'pgsql\bin'
$tmp = Join-Path $Herramientas 'pgtest'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

if (-not (Test-Path (Join-Path $bin 'postgres.exe'))) { throw "No encontré PostgreSQL portátil en $bin" }
if (-not (Test-Path (Join-Path $Respaldo 'financia_completo.dump'))) { throw "No encontré financia_completo.dump en $Respaldo" }

Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
$env:PGHOST = 'localhost'; $env:PGPORT = '54329'; $env:PGUSER = 'postgres'
$ok = $true

try {
  if (Test-Path "$tmp\data\postmaster.pid") { & "$bin\pg_ctl.exe" -D "$tmp\data" -m fast -w stop }
  if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
  & "$bin\initdb.exe" -D "$tmp\data" -U postgres -A trust -E UTF8 --locale=C | Out-Null
  # Sin tubería ni redirección: el servidor hereda la salida y la tubería nunca se cerraría.
  & "$bin\pg_ctl.exe" -D "$tmp\data" -o "-p 54329 -c listen_addresses=localhost" -l "$tmp\log.txt" -w start

  # Roles (los GRANT "GRANTED BY supabase_admin" se repiten sin esa cláusula)
  & "$bin\psql.exe" -d postgres -q -f (Join-Path $Respaldo 'roles.sql') 2>&1 | Out-Null
  $fix = Join-Path $tmp 'grants_fix.sql'
  Get-Content (Join-Path $Respaldo 'roles.sql') | Where-Object { $_ -match '^GRANT .* GRANTED BY supabase_admin;$' } |
    ForEach-Object { $_ -replace ' GRANTED BY supabase_admin;', ';' } | Out-File -Encoding ascii $fix
  & "$bin\psql.exe" -d postgres -q -f $fix 2>&1 | Out-Null

  & "$bin\createdb.exe" restore_test
  $errores = & "$bin\pg_restore.exe" -d restore_test (Join-Path $Respaldo 'financia_completo.dump') 2>&1 | Where-Object { $_ -match 'error:' }
  $inesperados = $errores | Where-Object { $_ -notmatch 'vault|supabase_vault' }
  Write-Host "Restauración: $(@($errores).Count) errores ($(@($inesperados).Count) inesperados)"
  if (@($inesperados).Count -gt 0) { $inesperados | ForEach-Object { Write-Host "  $_" }; $ok = $false }

  # BAK-05: el libro restaurado cuadra (invariantes de todos los espacios).
  $inv = & "$bin\psql.exe" -d restore_test -X -A -t -c "select count(*) from public.households h cross join lateral private.check_ledger_invariants(h.id)" 2>&1
  if ("$inv".Trim() -eq '0') { Write-Host 'Invariantes del respaldo restaurado: OK' }
  else { Write-Host "Invariantes del respaldo restaurado: FALLA ($inv)"; $ok = $false }

  foreach ($m in $Migraciones) {
    $path = if ([IO.Path]::IsPathRooted($m)) { $m } else { Join-Path $repo $m }
    Write-Host "Aplicando $([IO.Path]::GetFileName($path))…"
    & "$bin\psql.exe" -d restore_test -v ON_ERROR_STOP=1 -q -1 -f $path 2>&1 | Where-Object { $_ -match 'ERROR' } | ForEach-Object { Write-Host "  $_"; $ok = $false }
    if ($LASTEXITCODE -ne 0) { $ok = $false; throw "La migración falló: $path" }
  }

  foreach ($test in Get-ChildItem (Join-Path $repo 'supabase\tests') -Filter *.sql | Sort-Object Name) {
    $salida = & "$bin\psql.exe" -d restore_test -v ON_ERROR_STOP=1 -q -f $test.FullName 2>&1 | ForEach-Object { "$_" }
    if ($salida -match 'TODAS LAS PRUEBAS PASARON') {
      Write-Host "OK   $($test.Name)"
    } else {
      $ok = $false
      Write-Host "FALLA $($test.Name)"
      $salida | Where-Object { $_ -match 'FALLA|ERROR' } | Select-Object -First 5 | ForEach-Object { Write-Host "  $_" }
    }
  }
}
finally {
  if (Test-Path "$tmp\data\postmaster.pid") { & "$bin\pg_ctl.exe" -D "$tmp\data" -m fast -w stop }
  if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
  Write-Host 'Base temporal apagada y borrada.'
}

if ($ok) { Write-Host 'RESULTADO: todo correcto' } else { Write-Host 'RESULTADO: hubo fallas'; exit 1 }
