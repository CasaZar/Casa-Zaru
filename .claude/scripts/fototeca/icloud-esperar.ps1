param([Parameter(Mandatory)][string]$Tanda, [int]$MaxMin = 180)
# Espera a que Chrome termine de bajar «Fotos en iCloud.zip», lo renombra icloud-<Tanda>.zip y lo procesa.
$dl = "$env:USERPROFILE\Downloads"; $t0 = Get-Date; $visto = $null
while ($true) {
  $zip = Get-ChildItem $dl -Filter '*.zip' | ? { $_.Name -like 'Fotos*iCloud*' } | Select-Object -First 1
  $bajando = Get-ChildItem $dl -Force -Filter '*.crdownload'
  if ($zip -and -not $bajando) { break }
  # Chrome borra el .crdownload si la descarga se corta: avisar en vez de esperar las 3 horas
  if ($bajando) { $visto = Get-Date } elseif ($visto -and ((Get-Date) - $visto).TotalMinutes -gt 3) { throw 'la descarga se cortó: volver a lanzarla en iCloud' }
  if (((Get-Date) - $t0).TotalMinutes -gt $MaxMin) { throw 'tiempo agotado esperando la descarga' }
  Start-Sleep 20
}
$nuevo = Join-Path $dl "icloud-$Tanda.zip"
Rename-Item $zip.FullName $nuevo
"bajado: {0:N1} MB en {1:N0} min" -f ((Get-Item $nuevo).Length / 1MB), ((Get-Date) - $t0).TotalMinutes
& "$PSScriptRoot\icloud-tanda.ps1" -Zip $nuevo -Tanda $Tanda -BorrarZip
