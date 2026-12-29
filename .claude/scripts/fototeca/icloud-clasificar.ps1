param(
  [Parameter(Mandatory)][string[]]$Tandas,   # ej. '2026-05'  o  '2026-04b','2026-04a'
  [Parameter(Mandatory)][string]$Clasif,     # carpeta de salida, ej. clasif-6
  [string]$Base = "$env:LOCALAPPDATA\CasaZaru\fototeca\icloud",
  [int]$Lote = 12                            # pedidos por envío (~40 MB); no cambiarlo al retomar la misma carpeta
)
# Clasifica una o más tandas por Batch y arma revision.html. Si el envío se corta, retoma; se detiene si hay un lote creado sin anotar
# (para no pagar doble). La llave sale de la variable de usuario ANTHROPIC_API_KEY. No lanzarlo junto con una bajada de iCloud.
$ErrorActionPreference = 'Stop'
$c = "$Base\$Clasif"; New-Item -ItemType Directory -Force $c | Out-Null
& "$PSScriptRoot\icloud-para-clasificar.ps1" -Tandas $Tandas
$lista = "$Base\clasificar-$($Tandas -join '_').csv"; if (-not (Test-Path $lista)) { throw "no está $lista" }
$h = @{ 'x-api-key' = [Environment]::GetEnvironmentVariable('ANTHROPIC_API_KEY', 'User'); 'anthropic-version' = '2023-06-01' }
$ini = (Get-Date).ToUniversalTime(); $ok = $false
for ($i = 1; $i -le 6 -and -not $ok; $i++) {
  try { & "$PSScriptRoot\5-clasificar.ps1" -Lista $lista -Modelo 'claude-opus-5-5' -Out "$c\clasificacion.jsonl" -Grupo 12 -Batch -Carpeta $c -Lote $Lote -ErrorAction Stop; $ok = $true }
  catch {
    "intento $i : $($_.Exception.Message)"; Start-Sleep 90
    $x = Invoke-RestMethod 'https://api.anthropic.com/v1/messages/batches?limit=20' -Headers $h
    $an = @(); if (Test-Path "$c\lotes.csv") { $an = @(Import-Csv "$c\lotes.csv" | % { $_.batch_id }) }
    $sobra = @($x.data | ? { ([datetime]$_.created_at).ToUniversalTime() -gt $ini -and $an -notcontains $_.id })
    if ($sobra) { throw "lote creado sin anotar: $($sobra.id -join ' ')" }
  }
}
if (-not $ok) { throw 'no se pudo enviar en 6 intentos' }
Add-Type -AssemblyName System.Web; & "$PSScriptRoot\icloud-revision.ps1" -Clasif $c