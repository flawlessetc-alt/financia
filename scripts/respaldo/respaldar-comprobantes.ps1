# FINANCIA — Copia de los comprobantes (Storage, bucket "attachments") dentro de un respaldo.
#
# Uso (PowerShell, desde la raíz del repositorio):
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\respaldo\respaldar-comprobantes.ps1 `
#     -Destino 'C:\Users\<usuario>\FINANCIA_respaldos\<fecha>'
#
# Requisitos: `npx supabase login` y `link` hechos (usa la sesión de la CLI; no guarda claves).
# Solo LEE de Supabase. Descarga cada archivo y comprueba tamaño y huella SHA-256 contra la base.
# Resultado en <Destino>\storage\: los archivos, manifiesto.csv y manifiesto.csv.sha256.
param(
  [Parameter(Mandatory = $true)][string]$Destino
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if ((Resolve-Path $Destino).Path.StartsWith($repo, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'El respaldo no puede quedar dentro del repositorio (es público).'
}
$out = Join-Path $Destino 'storage'
if (Test-Path $out) { throw "Ya existe $out; usa otra carpeta de respaldo." }

function Invoke-Consulta([string]$sql) {
  Push-Location $repo
  $ErrorActionPreference = 'Continue'  # la CLI escribe avisos en stderr
  try {
    # npx.cmd corta los argumentos en los saltos de línea: la consulta va en una sola línea.
    $salida = & npx.cmd supabase db query --remote --yes ($sql -replace '\s+', ' ') 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Falló la consulta a la base: $($salida -join ' ')" }
    $json = ($salida | Where-Object { $_ -is [string] }) -join "`n"
  } finally { Pop-Location }
  $i = $json.IndexOf('{')
  return @(($json.Substring($i) | ConvertFrom-Json).rows)
}

# 1. Lista de la base: objetos del bucket y, si está registrado, su comprobante.
$objetos = Invoke-Consulta @"
select o.name, (o.metadata ->> 'size')::bigint as size, a.sha256, a.removed_at is not null as retirado
from storage.objects o
left join public.attachments a on a.storage_path = o.name
where o.bucket_id = 'attachments'
order by o.name
"@
"Objetos en el bucket: $($objetos.Count)"
New-Item -ItemType Directory -Force $out | Out-Null

# 2. Descarga.
if ($objetos.Count -gt 0) {
  $tmp = Join-Path $out '_descarga'
  New-Item -ItemType Directory -Force $tmp | Out-Null
  Push-Location $repo
  $ErrorActionPreference = 'Continue'
  try {
    & npx.cmd supabase storage cp --remote --experimental -r -j 4 'ss:///attachments' $tmp
    if ($LASTEXITCODE -ne 0) { throw "Falló la descarga (código $LASTEXITCODE)." }
  } finally { Pop-Location; $ErrorActionPreference = 'Stop' }
}

# 3. Verificación archivo por archivo y manifiesto.
$filas = @()
$fallas = 0
foreach ($o in $objetos) {
  $rel = $o.name -replace '/', '\'
  $origen = @((Join-Path $tmp $rel), (Join-Path $tmp "attachments\$rel")) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  $estado = 'ok'
  $hash = ''
  if (-not $origen) { $estado = 'falta'; $fallas++ }
  else {
    $final = Join-Path $out $rel
    New-Item -ItemType Directory -Force (Split-Path -Parent $final) | Out-Null
    Move-Item -LiteralPath $origen -Destination $final
    $hash = (Get-FileHash -LiteralPath $final -Algorithm SHA256).Hash.ToLower()
    $tam = (Get-Item -LiteralPath $final).Length
    if ($tam -ne [int64]$o.size) { $estado = "tamaño $tam <> $($o.size)"; $fallas++ }
    elseif ($o.sha256 -and $o.sha256 -ne $hash) { $estado = 'huella distinta'; $fallas++ }
    elseif (-not $o.sha256) { $estado = 'ok (sin registrar)' }
  }
  $filas += [pscustomobject]@{ ruta = $o.name; bytes = $o.size; sha256 = $hash; retirado = $o.retirado; estado = $estado }
}
if ($tmp -and (Test-Path $tmp)) {
  $sobran = @(Get-ChildItem -Recurse -File $tmp)
  if ($sobran.Count -gt 0) { "Aviso: $($sobran.Count) archivo(s) descargados que la base no lista (quedan en _descarga)." }
  else { Remove-Item -Recurse -Force $tmp }
}

$manifiesto = Join-Path $out 'manifiesto.csv'
if ($filas.Count -gt 0) { $filas | Export-Csv -NoTypeInformation -Encoding UTF8 $manifiesto }
else { [IO.File]::WriteAllText($manifiesto, "ruta,bytes,sha256,retirado,estado`r`n") }
$h = (Get-FileHash $manifiesto -Algorithm SHA256).Hash.ToLower()
[IO.File]::WriteAllText("$manifiesto.sha256", "$h  manifiesto.csv")

"Archivos copiados: $($filas.Count - $fallas) de $($objetos.Count)"
if ($fallas -gt 0) { "RESULTADO: hubo fallas ($fallas); revisa manifiesto.csv"; exit 1 }
'RESULTADO: copia de comprobantes completa'
