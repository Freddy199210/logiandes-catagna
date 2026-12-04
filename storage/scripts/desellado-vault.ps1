<#
  Procedimiento de desellado de Vault tras un reinicio (Tarea 4, Paso 3), medido:
    1. estado inicial: Vault desellado, subida y lectura cifradas funcionan;
    2. reinicio del nodo de claves: Vault arranca SELLADO; KES no puede obtener claves y MinIO
       rechaza escrituras y lecturas de objetos SSE-KMS (fallo seguro);
    3. dos custodios aportan dos de los tres fragmentos (umbral 2) y Vault se desella;
    4. KES (reiniciado por systemd mientras Vault está sellado) se reconecta y el servicio vuelve sin tocar MinIO.
  Uso:  .\storage\scripts\desellado-vault.ps1
#>
param([string] $Cliente = "nodo-a-1")
. "$PSScriptRoot\..\..\data\scripts\comun.ps1"
$o = New-SshConfig
$EvAlm = Join-Path $Repo "storage\evidencias"
$log = Join-Path $EvAlm "07-desellado-vault.log"
"# Desellado de Vault tras reinicio - $(Get-Date -Format s)" | Out-File $log -Encoding utf8
$vaultEnv = "export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/etc/logiandes/ca.crt;"
$sondeo = "head -c 2048 /dev/urandom > /tmp/sondeo.bin; timeout 25 mc cp -q /tmp/sondeo.bin svc-evidencias/evidencias/sondeo/`$(date +%s).bin >/dev/null 2>&1 && echo escritura=OK || echo escritura=FALLA; timeout 25 mc cat svc-pedidos/documentos/2026/12/guia-0002.pdf >/dev/null 2>&1 && echo lectura=OK || echo lectura=FALLA"
function Sondeo([string] $Etapa) {
  $r = Invoke-Nodo $Cliente $sondeo -Silencioso
  $s = Invoke-Nodo "kms" "$vaultEnv vault status -format=json 2>/dev/null | jq -c '{sealed, progress: .progress, t}'" -Silencioso
  Write-Marca $log "$Etapa | $($r -replace "`n", ' ') | vault=$($s.Trim())"
}

Sondeo "antes del reinicio"
$t0 = Get-Date
Invoke-Nodo "kms" "sudo systemctl reboot" -Silencioso | Out-Null
Write-Marca $log "reinicio del nodo kms"
Start-Sleep 30
do { Start-Sleep 5; $up = Invoke-Nodo "kms" "systemctl is-active vault kes" -Silencioso } until ($up -match "active")
Write-Marca $log "kms de nuevo arriba tras $([int]((Get-Date) - $t0).TotalSeconds) s; servicios: $($up -replace "`n", ' ')"
Sondeo "Vault sellado"
Invoke-Nodo "kms" "sudo journalctl -u kes --no-pager -n 4 -o cat | cut -c1-200" -Silencioso | Add-Content -LiteralPath $log -Encoding utf8

# Desellado: dos custodios, cada uno aporta su fragmento (aquí, los dos primeros del archivo local)
$v = Get-Content (Join-Path $Local "vault-init.json") -Raw | ConvertFrom-Json
$t1 = Get-Date
$i = 1
foreach ($k in $v.unseal_keys_b64[0..1]) {
  $tmp = Join-Path $Local "tmp-k"; [IO.File]::WriteAllText($tmp, "{`"key`": `"$k`"}")
  Copy-ANodo "kms" @($tmp) "/home/deploy/.desellar.json"; Remove-Item $tmp
  $r = Invoke-Nodo "kms" "chmod 600 ~/.desellar.json; curl -sS --cacert /etc/logiandes/ca.crt -X PUT --data @/home/deploy/.desellar.json https://127.0.0.1:8200/v1/sys/unseal | jq -c '{sealed, progress, t}'; shred -u ~/.desellar.json" -Silencioso
  Write-Marca $log "custodio $i aporta su fragmento: $($r.Trim())"
  $i++
}
do { Start-Sleep 3; $r = Invoke-Nodo $Cliente $sondeo -Silencioso } until ($r -match "escritura=OK" -or ((Get-Date) - $t1).TotalSeconds -gt 180)
Write-Marca $log ("servicio de cifrado recuperado {0:N0} s después de iniciar el desellado (sin tocar MinIO; systemd reinicia KES hasta que Vault responde)" -f ((Get-Date) - $t1).TotalSeconds)
Sondeo "después del desellado"
