<#
  Pruebas de acceso endurecido y de la matriz de firewall (evidencias para el informe).
  Uso: .\pruebas-acceso.ps1   (requiere el entorno dev desplegado y la sesión de AWS)
#>
param([string] $Clave = "$HOME\.ssh\logiandes_ed25519")
$infra = Split-Path $PSScriptRoot -Parent
$log = Join-Path $infra "evidencias\07-acceso-ssh-firewall.log"
Push-Location (Join-Path $infra "envs\dev")
$bastion = tofu output -raw bastion_ip_publica
$nodos = (tofu output -json nodos) | ConvertFrom-Json
$lb = tofu output -raw lb_dns
Pop-Location
$ipNodo = $nodos.'nodo-a-1'.ip_privada
$kh = Join-Path $env:TEMP "logiandes_known_hosts"
$base = @("-o", "UserKnownHostsFile=$kh", "-o", "StrictHostKeyChecking=accept-new", "-o", "ConnectTimeout=8", "-o", "BatchMode=yes")
$proxy = "ssh -i $Clave -o UserKnownHostsFile=$kh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -W %h:%p deploy@$bastion"

function Prueba([string] $titulo, [string[]] $argumentos) {
  "`n### $titulo" | Out-File $log -Append -Encoding utf8
  "PS> ssh $($argumentos -join ' ')" | Out-File $log -Append -Encoding utf8
  $salida = & cmd /c ("ssh " + (($argumentos | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ') + " 2>&1")
  $salida | Out-File $log -Append -Encoding utf8
  "(código de salida: $LASTEXITCODE)" | Out-File $log -Append -Encoding utf8
}

"Pruebas de acceso - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')`nBastion: $bastion   Nodo probado: nodo-a-1 ($ipNodo)" | Out-File $log -Encoding utf8

Prueba "1. Acceso con llave al bastión (usuario deploy) - debe funcionar" ($base + @("-i", $Clave, "deploy@$bastion", "hostname; whoami"))
Prueba "2. Acceso por contraseña al bastión - debe ser rechazado" (@("-o", "UserKnownHostsFile=$kh", "-o", "ConnectTimeout=8", "-o", "PreferredAuthentications=password,keyboard-interactive", "-o", "PubkeyAuthentication=no", "-o", "BatchMode=yes", "deploy@$bastion"))
Prueba "3. Acceso como root con llave al bastión - debe ser rechazado" ($base + @("-i", $Clave, "root@$bastion", "whoami"))
Prueba "4. Acceso a un nodo de aplicación vía bastión (ProxyJump) - debe funcionar" ($base + @("-i", $Clave, "-o", "ProxyCommand=$proxy", "deploy@$ipNodo", "hostname; whoami; sudo sshd -T | grep -Ei '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|pubkeyauthentication|allowusers) '"))
Prueba "5. Acceso por contraseña a un nodo vía bastión - debe ser rechazado" (@("-o", "UserKnownHostsFile=$kh", "-o", "ConnectTimeout=8", "-o", "ProxyCommand=$proxy", "-o", "PreferredAuthentications=password,keyboard-interactive", "-o", "PubkeyAuthentication=no", "-o", "BatchMode=yes", "deploy@$ipNodo"))
Prueba "6. Acceso como root a un nodo vía bastión - debe ser rechazado" ($base + @("-i", $Clave, "-o", "ProxyCommand=$proxy", "root@$ipNodo", "whoami"))

"`n### 7. Puertos que deben estar cerrados desde Internet" | Out-File $log -Append -Encoding utf8
foreach ($p in @(@($bastion, 80), @($bastion, 8080), @($bastion, 3389), @($lb, 22), @($lb, 8080), @($lb, 5432))) {
  $c = New-Object Net.Sockets.TcpClient
  $ok = $c.ConnectAsync($p[0], $p[1]).Wait(4000) -and $c.Connected
  $c.Close()
  "{0}:{1} -> {2}" -f $p[0], $p[1], $(if ($ok) { "ABIERTO" } else { "cerrado / filtrado" }) | Out-File $log -Append -Encoding utf8
}
"`n### 8. Puertos que deben estar abiertos" | Out-File $log -Append -Encoding utf8
foreach ($p in @(@($lb, 80), @($bastion, 22))) {
  $c = New-Object Net.Sockets.TcpClient
  $ok = $c.ConnectAsync($p[0], $p[1]).Wait(4000) -and $c.Connected
  $c.Close()
  "{0}:{1} -> {2}" -f $p[0], $p[1], $(if ($ok) { "abierto" } else { "CERRADO" }) | Out-File $log -Append -Encoding utf8
}
Get-Content $log
