param(
  [Parameter(Mandatory)][string[]]$Tandas,     # ej. 2026-11,2026-10b,2026-10a
  [string]$Base = "$env:LOCALAPPDATA\CasaZaru\fototeca\icloud",
  [string]$Out
)
# Junta las tandas de iCloud en la lista que pide 5-clasificar.ps1 (id,tipo,origen,fecha,imgs),
# sin las repetidas ni las que no tuvieron miniatura. No gasta nada.
$ErrorActionPreference = 'Stop'
if (-not $Out) { $Out = Join-Path $Base ("clasificar-{0}.csv" -f ($Tandas -join '_')) }
$filas = foreach ($t in $Tandas) {
  $dir = Join-Path $Base $t; $mini = Join-Path $dir 'mini'
  $rep = @{}; if (Test-Path "$dir\repetidas.csv") { Import-Csv "$dir\repetidas.csv" | % { $rep[$_.id] = 1 } }
  $ok = @{};  Import-Csv "$mini\_log.csv" | ? estado -eq 'ok' | % { $ok[$_.id] = 1 }
  foreach ($r in Import-Csv "$dir\lista.csv") {
    if ($rep[$r.id] -or -not $ok[$r.id]) { continue }
    $imgs = if ($r.tipo -eq 'foto') { "$mini\$($r.id).jpg" } else { (Get-ChildItem $mini -Filter "$($r.id)_*.jpg" | Sort-Object Name | % FullName) -join '|' }
    [pscustomobject]@{ id = $r.id; tipo = $r.tipo; origen = 'iCloud (iPhone)'; fecha = $r.fecha; imgs = $imgs }
  }
}
$filas | Export-Csv $Out -NoTypeInformation -Encoding UTF8
"para clasificar: $(@($filas).Count) ($(@($filas | ? tipo -eq 'video').Count) videos)  ->  $Out"
