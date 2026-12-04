<#
  Despliegue del almacenamiento de objetos después de "tofu apply" (con salida_temporal = true):
    1. espera a que cloud-init termine en minio1..4 y kms;
    2. Vault: arranca, se inicializa (Shamir 3 fragmentos, umbral 2) y se desella. Los fragmentos y
       el token root se guardan SOLO en ~/.logiandes/vault-init.json (fuera del repositorio);
    3. configura Vault (KV, transit kes-raiz, AppRole, auditoría, política operador) y arranca KES;
       revoca el token root y deja un token de operador sin acceso a secretos;
    4. arranca MinIO en los cuatro nodos y espera a que el clúster esté en línea;
    5. crea claves KMS, buckets, cuotas, cifrado, ciclo de vida, políticas y cuentas por servicio;
    6. configura los clientes: HAProxy s3 + mc en los nodos de aplicación, HAProxy s3 en los de datos.
  Uso:  . .\infra\scripts\sesion.ps1 ; .\storage\scripts\desplegar-almacen.ps1
#>
. "$PSScriptRoot\..\..\data\scripts\comun.ps1"
$o = New-SshConfig
$EvAlm = Join-Path $Repo "storage\evidencias"
New-Item -ItemType Directory -Force $EvAlm | Out-Null
$log = Join-Path $EvAlm "00-despliegue.log"
$nodo = Join-Path $PSScriptRoot "nodo"
$minio = @($o.almacen_minio.value.PSObject.Properties.Name)
$vaultEnv = "export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/etc/logiandes/ca.crt;"
$prefijo = $o.prefijo_ssm_almacen.value

function Get-Cuentas([string[]] $Nombres) {
  ($Nombres | ForEach-Object {
    $c = aws ssm get-parameter --name "$prefijo/servicios/$_" --with-decryption --query Parameter.Value --output text
    "$_ $c"
  }) -join "`n"
}
function Copy-Secreto([string] $Nodo, [string] $Contenido, [string] $Destino) {
  # Archivo temporal local fuera del repositorio -> home del usuario deploy (0750) -> se borra en ambos lados
  $tmp = Join-Path $Local ("tmp-" + [guid]::NewGuid().ToString("N"))
  [IO.File]::WriteAllText($tmp, $Contenido.Replace("`r`n", "`n") + "`n")
  try { Copy-ANodo $Nodo @($tmp) $Destino; Invoke-Nodo $Nodo "chmod 600 $Destino" -Silencioso | Out-Null } finally { Remove-Item -Force $tmp }
}

# 1. cloud-init
foreach ($n in $minio + @("kms")) {
  $limite = (Get-Date).AddMinutes(20)
  do {
    $r = Invoke-Nodo $n "test -f /var/lib/logiandes-listo && echo LISTO || (sudo tail -n 1 /var/log/logiandes-instalar.log; echo PENDIENTE)" -Silencioso
    if ($r -match "LISTO") { break }
    Write-Host "[$n] $($r -replace "`n", ' | ')"; Start-Sleep 15
  } while ((Get-Date) -lt $limite)
  $b = Invoke-Nodo $n "sudo grep -E 'binarios:|OK$|fin del' /var/log/logiandes-instalar.log" -Silencioso
  Write-Marca $log "[$n] aprovisionado: $($b -replace "`n", ' / ')"
}

# 2. Vault: inicializar (una sola vez) y desellar
$init = Join-Path $Local "vault-init.json"
Invoke-Nodo "kms" "sudo systemctl start vault; sleep 4; $vaultEnv vault status -format=json | jq '{initialized, sealed}'" -Silencioso | Out-Null
if (-not (Test-Path $init)) {
  $j = Invoke-Nodo "kms" "$vaultEnv vault operator init -key-shares=3 -key-threshold=2 -format=json" -Silencioso
  $m = [regex]::Match($j, "(?s)\{.*\}")
  if (-not $m.Success) { throw "vault operator init falló: $j" }
  [IO.File]::WriteAllText($init, $m.Value)
  Write-Marca $log "Vault inicializado: 3 fragmentos de desellado, umbral 2 (guardados fuera del repositorio)"
}
$v = Get-Content $init -Raw | ConvertFrom-Json
foreach ($k in $v.unseal_keys_b64[0..1]) {
  Copy-Secreto "kms" "{`"key`": `"$k`"}" "/home/deploy/.desellar.json"
  Invoke-Nodo "kms" "curl -sS --cacert /etc/logiandes/ca.crt -X PUT --data @/home/deploy/.desellar.json https://127.0.0.1:8200/v1/sys/unseal | jq -c '{sealed, progress, t}'; shred -u /home/deploy/.desellar.json" -Silencioso | Out-Null
}
$estado = Invoke-Nodo "kms" "$vaultEnv vault status | grep -E 'Initialized|Sealed|Total Shares|Threshold|Storage Type|Version'" -Silencioso
Write-Marca $log "Vault desellado: $($estado -replace "`n", ' / ')"

# 3. Vault + KES
if ($v.root_token) {
  Copy-Secreto "kms" $v.root_token "/home/deploy/.vault-root"
  Copy-ANodo "kms" @("$nodo\configurar-vault-kes.sh") "/home/deploy/"
  $tok = Invoke-Nodo "kms" "sed -i 's/\r$//' ~/configurar-vault-kes.sh; sudo bash ~/configurar-vault-kes.sh /home/deploy/.vault-root 2>/home/deploy/.vault-setup.log; sudo cat /home/deploy/.vault-setup.log >&2" -Silencioso
  $operador = ($tok -split "`n" | Where-Object { $_ -match '^hvs\.' } | Select-Object -Last 1)
  if (-not $operador) { throw "No se obtuvo el token de operador:`n$tok" }
  [IO.File]::WriteAllText((Join-Path $Local "vault-operador.token"), $operador.Trim())
  ($tok -split "`n" | Where-Object { $_ -notmatch '^hvs\.' }) -join "`n" | Out-File (Join-Path $EvAlm "01-vault-kes.log") -Encoding utf8
  # Revocar el token root: si se necesita de nuevo, se regenera con los fragmentos (operator generate-root)
  Invoke-Nodo "kms" "$vaultEnv VAULT_TOKEN=`$(cat /home/deploy/.vault-root) vault token revoke -self; shred -u /home/deploy/.vault-root" -Silencioso | Out-Null
  $v.root_token = $null
  [IO.File]::WriteAllText($init, ($v | ConvertTo-Json))
  Write-Marca $log "Vault configurado (KV v1, transit kes-raiz, AppRole kes, auditoría); KES arrancado; token root revocado"
}

# 4. MinIO distribuido
foreach ($n in $minio) {
  Copy-ANodo $n @("$nodo\mc-admin.sh") "/home/deploy/"
  Invoke-Nodo $n "sed -i 's/\r$//' ~/mc-admin.sh; sudo install -o root -g root -m 0700 ~/mc-admin.sh /usr/local/sbin/mc-admin; rm ~/mc-admin.sh; sudo systemctl start --no-block minio" -Silencioso | Out-Null
}
$limite = (Get-Date).AddMinutes(5)
do {
  Start-Sleep 10
  $s = Invoke-Nodo "minio1" "curl -s -o /dev/null -w '%{http_code}' --cacert /etc/logiandes/ca.crt https://localhost:9000/minio/health/cluster" -Silencioso
} until ($s -match "200" -or (Get-Date) -gt $limite)
Write-Marca $log "MinIO distribuido en línea (health/cluster = $s)"

# 5. Buckets, claves, políticas y cuentas
Copy-Secreto "minio1" (Get-Cuentas @("svc-pgbackrest", "svc-pgbackrest-expira", "svc-restauracion", "svc-pedidos", "svc-evidencias", "svc-auditoria")) "/home/deploy/.cuentas"
Invoke-Nodo "minio1" "rm -rf ~/politicas; mkdir -p ~/politicas" -Silencioso | Out-Null
Copy-ANodo "minio1" @(Get-ChildItem "$Repo\storage\politicas\*.json" | ForEach-Object FullName) "/home/deploy/politicas/"
Copy-ANodo "minio1" @("$nodo\configurar-buckets.sh") "/home/deploy/"
Invoke-Nodo "minio1" "sed -i 's/\r$//' ~/configurar-buckets.sh; sudo bash ~/configurar-buckets.sh /home/deploy/politicas /home/deploy/.cuentas 2>&1" -Silencioso |
  Out-File (Join-Path $EvAlm "02-buckets-politicas.log") -Encoding utf8
Write-Marca $log "Claves KMS, buckets, cuotas, cifrado, ciclo de vida, políticas y cuentas creadas"

# 6. Clientes
foreach ($n in @($o.nodos.value.PSObject.Properties.Name)) {
  Invoke-Nodo $n "mkdir -p ~/s3cli" -Silencioso | Out-Null
  Copy-ANodo $n @("$Repo\storage\haproxy\s3.cfg", "$nodo\configurar-cliente-s3.sh") "/home/deploy/s3cli/"
  Copy-Secreto $n (Get-Cuentas @("svc-pedidos", "svc-evidencias", "svc-auditoria", "svc-pgbackrest")) "/home/deploy/.cuentas"
  $r = Invoke-Nodo $n "sed -i 's/\r$//' ~/s3cli/*.sh; sudo bash ~/s3cli/configurar-cliente-s3.sh app /home/deploy/s3cli /home/deploy/.cuentas 2>&1 | tail -n 6" -Silencioso
  Write-Marca $log "[$n] cliente S3: $($r -replace "`n", ' / ')"
}
$datos = @($o.datos_miembros.value.PSObject.Properties.Name)
if ($o.datos_restauracion.value) { $datos += "pg-restauracion" }
foreach ($n in $datos) {
  Invoke-Nodo $n "mkdir -p ~/s3cli" -Silencioso | Out-Null
  Copy-ANodo $n @("$Repo\storage\haproxy\s3.cfg", "$nodo\configurar-cliente-s3.sh") "/home/deploy/s3cli/"
  $r = Invoke-Nodo $n "sed -i 's/\r$//' ~/s3cli/*.sh; sudo bash ~/s3cli/configurar-cliente-s3.sh datos /home/deploy/s3cli 2>&1 | tail -n 2" -Silencioso
  Write-Marca $log "[$n] cliente S3: $($r -replace "`n", ' / ')"
}
