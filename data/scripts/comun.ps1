<#
  Funciones comunes de los scripts de la Tarea 3 (dot-source):  . .\data\scripts\comun.ps1
  - Lee las salidas de OpenTofu (infra/envs/dev) y genera un ssh_config FUERA del repositorio
    (~/.logiandes/ssh_config) con el bastión como ProxyJump hacia los nodos privados.
  - Invoke-Nodo / Copy-ANodo / Copy-DesdeNodo envuelven ssh y scp.
  Requisitos: sesión de AWS (aws login) y TF_VAR_state_passphrase (infra/scripts/sesion.ps1).
#>
$ErrorActionPreference = "Stop"
$script:Repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$script:EnvDir = Join-Path $Repo "infra\envs\dev"
$script:Evidencias = Join-Path $Repo "data\evidencias"
$script:Clave = "$HOME\.ssh\logiandes_ed25519"
$script:Local = "$HOME\.logiandes"
$script:SshCfg = Join-Path $Local "ssh_config"

function Get-Salidas {
  Push-Location $EnvDir
  try { return (tofu output -json | ConvertFrom-Json) } finally { Pop-Location }
}

function New-SshConfig {
  $o = Get-Salidas
  $comun = @"
  User deploy
  IdentityFile $($Clave -replace '\\','/')
  IdentitiesOnly yes
  UserKnownHostsFile $(($Local -replace '\\','/'))/known_hosts
  StrictHostKeyChecking accept-new
  ServerAliveInterval 5
  ServerAliveCountMax 3
  ConnectTimeout 10
"@
  $txt = "Host bastion`n  HostName $($o.bastion_ip_publica.value)`n$comun`n"
  foreach ($p in $o.nodos.value.PSObject.Properties) {
    $txt += "Host $($p.Name)`n  HostName $($p.Value.ip_privada)`n  ProxyJump bastion`n$comun`n"
  }
  foreach ($p in $o.datos_miembros.value.PSObject.Properties) {
    $txt += "Host $($p.Name)`n  HostName $($p.Value.ip_privada)`n  ProxyJump bastion`n$comun`n"
  }
  if ($o.PSObject.Properties.Name -contains "almacen_minio") {
    foreach ($p in $o.almacen_minio.value.PSObject.Properties) {
      $txt += "Host $($p.Name)`n  HostName $($p.Value.ip_privada)`n  ProxyJump bastion`n$comun`n"
    }
    $txt += "Host kms`n  HostName $($o.almacen_kms.value.ip_privada)`n  ProxyJump bastion`n$comun`n"
  }
  if ($o.datos_restauracion.value) {
    $txt += "Host pg-restauracion`n  HostName $($o.datos_restauracion.value.ip_privada)`n  ProxyJump bastion`n$comun`n"
  }
  New-Item -ItemType Directory -Force $Local | Out-Null
  [IO.File]::WriteAllText($SshCfg, $txt.Replace("`r`n", "`n"))
  return $o
}

function Invoke-Nodo([string] $Nodo, [string] $Comando, [switch] $Silencioso) {
  # El comando viaja en base64 y se decodifica en el nodo: evita problemas de comillas y de
  # finales de línea entre PowerShell 5.1 y bash.
  $ErrorActionPreference = "Continue" # en PowerShell 5.1, stderr de un ejecutable nativo no debe abortar
  $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Comando.Replace("`r`n", "`n")))
  $salida = ssh -F $SshCfg $Nodo "echo $b64 | base64 -d | bash" 2>&1
  $codigo = $LASTEXITCODE
  $texto = ($salida | ForEach-Object { "$_" }) -join "`n"
  if (-not $Silencioso) { Write-Host $texto }
  if ($codigo -ne 0 -and -not $Silencioso) { Write-Warning "[$Nodo] código $codigo" }
  return $texto
}

function Copy-ANodo([string] $Nodo, [string[]] $Origen, [string] $Destino) {
  scp -F $SshCfg -q @Origen "${Nodo}:$Destino"
  if ($LASTEXITCODE -ne 0) { throw "scp hacia $Nodo falló" }
}

function Copy-DesdeNodo([string] $Nodo, [string] $Origen, [string] $Destino) {
  New-Item -ItemType Directory -Force $Destino | Out-Null
  scp -F $SshCfg -q -r "${Nodo}:$Origen" $Destino
  if ($LASTEXITCODE -ne 0) { throw "scp desde $Nodo falló" }
}

function ConvertFrom-PatroniJson([string] $Texto) {
  # patronictl puede escribir avisos con fecha antes del JSON (stderr unido a stdout): extraer solo el arreglo
  $m = [regex]::Match($Texto, "(?s)\[\s*\{.*\}\s*\]")
  if (-not $m.Success) { return @() }
  return ($m.Value | ConvertFrom-Json)
}

function Get-Lider([string] $Desde = "pg-a") {
  $j = Invoke-Nodo $Desde "sudo -u postgres patronictl -c /etc/patroni/patroni.yml list -f json" -Silencioso
  $l = (ConvertFrom-PatroniJson $j) | Where-Object { $_.Role -eq "Leader" }
  return $l.Member
}

function Write-Marca([string] $Archivo, [string] $Texto) {
  $l = "{0} {1}" -f (Get-Date -Format "HH:mm:ss.fff"), $Texto
  Write-Host $l -ForegroundColor Cyan
  Add-Content -LiteralPath $Archivo -Value $l -Encoding utf8
}
