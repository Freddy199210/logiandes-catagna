<#
  Prueba de falla de un nodo de aplicación (función de aptitud FF-HA-01).

  Modos:
    destruir  : tofu destroy -target del nodo, espera >= 3 min y lo recrea con tofu apply.
    terminar  : termina la instancia con la API de EC2 (caída abrupta fuera de OpenTofu) y la recrea con tofu apply.
    servicio  : detiene el servicio HTTP del nodo por SSH (vía bastión) para medir la detección
                por health checks (interval x unhealthy_threshold) y luego lo reinicia.

  Durante toda la prueba corren en segundo plano:
    - el monitor (monitor.ps1), una consulta por segundo al balanceador;
    - un registro de la salud de los destinos del balanceador cada 2 s.

  Requisitos: sesión de AWS activa, TF_VAR_state_passphrase definida y tofu init hecho en envs/dev.
  Uso: .\prueba-falla.ps1 -Modo destruir -Nodo nodo-b-1
#>
param(
  [ValidateSet("destruir", "terminar", "servicio")] [string] $Modo = "destruir",
  [string] $Nodo = "nodo-b-1",
  [int] $SegundosFalla = 190,
  [string] $Clave = "$HOME\.ssh\logiandes_ed25519"
)
$ErrorActionPreference = "Stop"
$infra = Split-Path $PSScriptRoot -Parent
$envDir = Join-Path $infra "envs\dev"
$sello = Get-Date -Format "yyyyMMdd-HHmmss"
$dir = Join-Path $infra "evidencias\falla-$Modo-$sello"
New-Item -ItemType Directory -Force $dir | Out-Null

function Marca([string] $texto) {
  $l = "{0} {1}" -f (Get-Date -Format "HH:mm:ss"), $texto
  Write-Host $l -ForegroundColor Cyan
  $l | Out-File (Join-Path $dir "eventos.log") -Append -Encoding utf8
}

Push-Location $envDir
try {
  $lb = (tofu output -raw lb_dns)
  $tg = (tofu output -raw target_group_arn)
  $nodos = (tofu output -json nodos) | ConvertFrom-Json
  $bastion = (tofu output -raw bastion_ip_publica)
  $region = ((tofu output -raw lb_dns) -split '\.')[1]
  $idNodo = $nodos.$Nodo.id
  $ipNodo = $nodos.$Nodo.ip_privada
  # SSH no interactivo: known_hosts propio, aceptar huella nueva, sin preguntas y con tiempo límite
  $kh = Join-Path $env:TEMP "logiandes_known_hosts"
  $salto = "ssh -i $Clave -o UserKnownHostsFile=$kh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR -W %h:%p deploy@$bastion"
  $opcionesSsh = @("-i", $Clave, "-o", "UserKnownHostsFile=$kh", "-o", "StrictHostKeyChecking=accept-new", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "LogLevel=ERROR", "-o", "ProxyCommand=$salto")
  Marca "Inicio prueba modo=$Modo nodo=$Nodo id=$idNodo lb=$lb"

  # Monitor de disponibilidad (1 s) y salud de destinos (2 s) en segundo plano
  $total = $SegundosFalla + 420
  $jMon = Start-Job -ArgumentList (Join-Path $PSScriptRoot "monitor.ps1"), $lb, (Join-Path $dir "monitor.log"), $total -ScriptBlock {
    param($s, $lb, $log, $seg) & $s -Lb $lb -Log $log -Segundos $seg | Out-Null
  }
  $jSalud = Start-Job -ArgumentList $tg, $region, (Join-Path $dir "salud-destinos.log"), $total -ScriptBlock {
    param($tg, $region, $log, $seg)
    $fin = (Get-Date).AddSeconds($seg)
    while ((Get-Date) -lt $fin) {
      $h = Get-Date -Format "HH:mm:ss"
      $r = aws elbv2 describe-target-health --target-group-arn $tg --region $region --query "TargetHealthDescriptions[].[Target.Id,TargetHealth.State,TargetHealth.Reason]" --output text 2>&1
      ($r -split "`n" | Where-Object { $_ } | ForEach-Object { "$h $($_ -replace '\s+', ' ')" }) | Out-File $log -Append -Encoding utf8
      Start-Sleep -Seconds 2
    }
  }

  Marca "Línea base de 30 s"
  Start-Sleep -Seconds 30

  if ($Modo -eq "destruir") {
    Marca "FALLA: tofu destroy -target del nodo $Nodo"
    tofu destroy -target="module.compute.module.nodo[\`"$Nodo\`"]" -auto-approve -no-color *> (Join-Path $dir "tofu-destroy.log")
    Marca "Fin de tofu destroy"
  } elseif ($Modo -eq "terminar") {
    Marca "FALLA: aws ec2 terminate-instances $idNodo (caída abrupta fuera de OpenTofu)"
    aws ec2 terminate-instances --instance-ids $idNodo --region $region --query "TerminatingInstances[0].CurrentState.Name" --output text | Out-File (Join-Path $dir "terminate.log") -Encoding utf8
    Marca "Instancia en terminación"
  } else {
    Marca "FALLA: se detiene el servicio HTTP de $Nodo ($ipNodo) vía bastión"
    ssh @opcionesSsh "deploy@$ipNodo" "sudo systemctl stop logiandes-app"
    Marca "Servicio detenido"
  }

  Marca "Se mantiene la falla $SegundosFalla s con el monitor activo"
  Start-Sleep -Seconds $SegundosFalla

  if ($Modo -in @("destruir", "terminar")) {
    Marca "RECUPERACIÓN: tofu apply"
    tofu apply -auto-approve -no-color *> (Join-Path $dir "tofu-apply.log")
    Marca "Fin de tofu apply"
    $nodos = (tofu output -json nodos) | ConvertFrom-Json
    $idNodo = $nodos.$Nodo.id
  } else {
    Marca "RECUPERACIÓN: se reinicia el servicio"
    ssh @opcionesSsh "deploy@$ipNodo" "sudo systemctl start logiandes-app"
  }

  # Espera hasta que el nodo vuelva a estar sano en el balanceador (máx. 6 min)
  $limite = (Get-Date).AddMinutes(6)
  do {
    Start-Sleep -Seconds 2
    $estado = aws elbv2 describe-target-health --target-group-arn $tg --region $region --targets "Id=$idNodo,Port=8080" --query "TargetHealthDescriptions[0].TargetHealth.State" --output text
  } while ($estado -ne "healthy" -and (Get-Date) -lt $limite)
  Marca "Nodo $Nodo ($idNodo) en estado: $estado"

  Marca "Observación posterior de 30 s"
  Start-Sleep -Seconds 30
} finally {
  Get-Job | Stop-Job -ErrorAction SilentlyContinue
  Get-Job | Remove-Job -Force -ErrorAction SilentlyContinue
  Pop-Location
  Marca "Fin. Evidencias en $dir"
}
