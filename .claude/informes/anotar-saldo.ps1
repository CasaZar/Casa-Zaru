# Anota el saldo de una cuenta en ~\.casazaru\saldos.csv (privado, fuera del repo): Fecha;Hora;Cuenta;Saldo;Fuente.
# Es la fuente de «Caja hoy»: libro-mensual.ps1 toma, por cuenta, el saldo más nuevo entre la cartola y este archivo,
# y muestra de qué fecha es cada uno. Se usa para lo que no llega en una cartola de Descargas: el saldo disponible de
# Mercado Pago leído en vivo, la cuenta 42159 o un saldo leído en la web del banco cuando la cartola es de otro día.
# Nunca borra filas: si el mismo saldo (fecha, hora, cuenta) ya está, no lo repite.
#
#   & anotar-saldo.ps1 -Cuenta 'Mercado Pago' -Saldo 1234567 -Fuente 'saldo disponible en mercadopago.cl'
#   & anotar-saldo.ps1 -Cuenta 'Banco de Chile 42159' -Saldo 250000 -Fecha 2026-12-16 -Hora 09:10 -Fuente 'web del banco'
param(
  [Parameter(Mandatory)][ValidateSet('BCI 7175', 'Banco de Chile FAN', 'Banco de Chile 42159', 'Mercado Pago')][string]$Cuenta,
  [Parameter(Mandatory)][double]$Saldo,
  [string]$Fecha = (Get-Date).ToString('yyyy-MM-dd'),
  [string]$Hora = (Get-Date).ToString('HH:mm'),
  [Parameter(Mandatory)][string]$Fuente
)
$ErrorActionPreference = 'Stop'
$null = [datetime]::ParseExact($Fecha, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
$null = [datetime]::ParseExact($Hora, 'HH:mm', [Globalization.CultureInfo]::InvariantCulture)
if ($Fuente -match ';') { throw 'La fuente no puede llevar «;» (es el separador del archivo).' }
$dir = Join-Path $env:USERPROFILE '.casazaru'
$csv = Join-Path $dir 'saldos.csv'
$utf8 = New-Object Text.UTF8Encoding $true
if (-not (Test-Path $csv)) { [IO.File]::WriteAllText($csv, "Fecha;Hora;Cuenta;Saldo;Fuente`r`n", $utf8) }
$monto = [math]::Round($Saldo).ToString([Globalization.CultureInfo]::InvariantCulture)
$ya = @(Import-Csv $csv -Delimiter ';' -Encoding UTF8 | Where-Object { $_.Fecha -eq $Fecha -and $_.Hora -eq $Hora -and $_.Cuenta -eq $Cuenta })
if ($ya.Count) { Write-Output "Ya estaba: $Cuenta $Fecha $Hora = $($ya[0].Saldo)"; return }
[IO.File]::AppendAllText($csv, "$Fecha;$Hora;$Cuenta;$monto;$Fuente`r`n", $utf8)
Write-Output "Anotado: $Cuenta $Fecha $Hora = $monto ($Fuente)"
