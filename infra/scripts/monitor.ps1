<#
  Monitor de disponibilidad (equivalente en PowerShell de monitor.sh).
  Consulta el balanceador cada segundo y registra: hora, código HTTP de /healthz,
  tiempo de respuesta y nodo que atiende la solicitud a "/".

  Uso:  .\monitor.ps1 -Lb <dns-del-balanceador> -Log evidencia-failover.log [-Segundos 600]
#>
param(
  [Parameter(Mandatory)] [string] $Lb,
  [string] $Log = "evidencia-failover.log",
  [int] $Segundos = 0   # 0 = indefinido (Ctrl+C para detener)
)

$fin = if ($Segundos -gt 0) { (Get-Date).AddSeconds($Segundos) } else { [datetime]::MaxValue }
"hora codigo tiempo nodo" | Out-File -FilePath $Log -Encoding utf8

while ((Get-Date) -lt $fin) {
  $inicio = Get-Date
  $hora = $inicio.ToString("HH:mm:ss")
  $salud = (& curl.exe -s -m 2 -o NUL -w "%{http_code} %{time_total}s" "http://$Lb/healthz") -join ""
  $cuerpo = (& curl.exe -s -m 2 "http://$Lb/") -join ""
  $nodo = if ($cuerpo -match 'nodo-[a-z0-9-]+') { $Matches[0] } else { "sin-respuesta" }
  $linea = "$hora $salud $nodo"
  $linea
  $linea | Out-File -FilePath $Log -Append -Encoding utf8
  $espera = 1000 - [int]((Get-Date) - $inicio).TotalMilliseconds
  if ($espera -gt 0) { Start-Sleep -Milliseconds $espera }
}
