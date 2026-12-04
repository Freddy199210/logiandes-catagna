<#
  Rotación de la clave del dominio "documentos" sin pérdida de acceso (Tarea 4, Paso 3):
    1. svc-pedidos sube guia-0001.pdf -> cifrada con clave-documentos (SSE-KMS por defecto del bucket);
    2. se crea clave-documentos-2 en KES/Vault y pasa a ser la clave por defecto del bucket;
    3. svc-pedidos sube guia-0002.pdf -> usa clave-documentos-2; guia-0001 sigue legible con la original;
    4. se vuelven a cifrar los objetos antiguos copiándolos sobre sí mismos con la clave nueva;
    5. inventario por versión: el versionado conserva versiones antiguas cifradas con la clave vieja;
       se eliminan (retiro controlado) y solo entonces se retira clave-documentos;
    6. se verifica que todo sigue legible y que la clave vieja ya no existe en KES ni en Vault;
    7. rotación de la clave raíz transit/kes-raiz en Vault (nivel superior de la jerarquía).
  Uso:  .\storage\scripts\rotacion-claves.ps1
#>
param([string] $Cliente = "nodo-a-1")
. "$PSScriptRoot\..\..\data\scripts\comun.ps1"
$o = New-SshConfig
$EvAlm = Join-Path $Repo "storage\evidencias"
$log = Join-Path $EvAlm "06-rotacion-claves.log"
"# Rotación de claves del dominio documentos - $(Get-Date -Format s)" | Out-File $log -Encoding utf8
$tokOp = (Get-Content (Join-Path $Local "vault-operador.token") -Raw).Trim()
$ruta = "documentos/2026/12"

function Paso([string] $Titulo, [string] $Nodo, [string] $Cmd) {
  $r = Invoke-Nodo $Nodo $Cmd -Silencioso
  $t = "`n## $Titulo  [$Nodo]`n$r"
  Write-Host $t; Add-Content -LiteralPath $log -Value $t -Encoding utf8
  return $r
}
function Vault-Inventario([string] $Titulo) {
  # el token de operador viaja en un archivo temporal 0600 y se borra; no queda en la línea de órdenes
  $tmp = Join-Path $Local "tmp-op"; [IO.File]::WriteAllText($tmp, $tokOp)
  Copy-ANodo "kms" @($tmp) "/home/deploy/.op"; Remove-Item $tmp
  Paso $Titulo "kms" 'chmod 600 ~/.op; export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/etc/logiandes/ca.crt VAULT_TOKEN=$(cat ~/.op); echo "claves KMS guardadas por KES en Vault (kv/kes, cifradas con transit/kes-raiz):"; vault list kv/kes; vault read -format=json transit/keys/kes-raiz | jq -c "{name: .data.name, tipo: .data.type, exportable: .data.exportable, version_vigente: .data.latest_version, versiones: (.data.keys|keys)}"; shred -u ~/.op' | Out-Null
}
$stat = "mc stat --json svc-pedidos/$ruta/{0} | jq -r '""\(.name) clave=\(.metadata[""X-Amz-Server-Side-Encryption-Aws-Kms-Key-Id""] // .encryption.keyId // ""?"") sse=\(.metadata[""X-Amz-Server-Side-Encryption""] // ""?"") version=\(.versionID)""'"

# 1. objeto con la clave original
Paso "Subida de guia-0001.pdf con la clave por defecto original" $Cliente "printf '%%PDF-1.4\n%% Guia de remision 0001 - LogiAndes\n' > /tmp/guia-0001.pdf; head -c 40000 /dev/urandom >> /tmp/guia-0001.pdf; sha256sum /tmp/guia-0001.pdf; mc cp -q /tmp/guia-0001.pdf svc-pedidos/$ruta/guia-0001.pdf; $($stat -f 'guia-0001.pdf')" | Out-Null
Vault-Inventario "Inventario en Vault antes de la rotación"

# 2. nueva clave por defecto
Paso "Nueva clave clave-documentos-2 y cambio de la clave por defecto del bucket" "minio1" "sudo mc-admin 'mc admin kms key create local clave-documentos-2; mc encrypt set sse-kms clave-documentos-2 local/documentos; mc encrypt info local/documentos; mc admin kms key list local'" | Out-Null

# 3. objeto nuevo con la clave nueva; el antiguo sigue legible
Paso "guia-0002.pdf usa la clave nueva; guia-0001 sigue legible con la original" $Cliente "printf '%%PDF-1.4\n%% Guia de remision 0002\n' > /tmp/guia-0002.pdf; head -c 40000 /dev/urandom >> /tmp/guia-0002.pdf; mc cp -q /tmp/guia-0002.pdf svc-pedidos/$ruta/guia-0002.pdf; $($stat -f 'guia-0001.pdf'); $($stat -f 'guia-0002.pdf'); echo 'lectura guia-0001:'; mc cat svc-pedidos/$ruta/guia-0001.pdf | sha256sum; sha256sum /tmp/guia-0001.pdf" | Out-Null

# 4. volver a cifrar los objetos antiguos (copia sobre sí mismos con la clave nueva)
$recifrar = @'
mc ls --recursive --json local/documentos | jq -r .key | while read -r k; do
  clave=$(mc stat --json "local/documentos/$k" | jq -r '.metadata["X-Amz-Server-Side-Encryption-Aws-Kms-Key-Id"] // ""')
  if echo "$clave" | grep -qv 'clave-documentos-2$'; then
    mc cp -q --enc-kms "local/documentos/=clave-documentos-2" "local/documentos/$k" "local/documentos/$k" && echo "recifrado: $k ($clave -> clave-documentos-2)"
  fi
done | tail -n 8
echo "objetos actuales por clave:"
mc ls --recursive --json local/documentos | jq -r .key | while read -r k; do mc stat --json "local/documentos/$k" | jq -r '.metadata["X-Amz-Server-Side-Encryption-Aws-Kms-Key-Id"]'; done | sort | uniq -c
'@
Paso "Recifrado de los objetos antiguos con clave-documentos-2" "minio1" ("sudo mc-admin " + "'" + $recifrar.Replace("'", "'\''") + "'") | Out-Null
Paso "Verificación: guia-0001 recifrada y legible" $Cliente "$($stat -f 'guia-0001.pdf'); mc cat svc-pedidos/$ruta/guia-0001.pdf | sha256sum" | Out-Null

# 5. inventario por versión y retiro controlado de la clave vieja
$versiones = @'
echo "versiones (todas) por clave antes del retiro:"
mc ls --versions --recursive --json local/documentos | jq -r '"\(.key) \(.versionId)"' | while read -r k v; do
  mc stat --json --version-id "$v" "local/documentos/$k" 2>/dev/null | jq -r '.metadata["X-Amz-Server-Side-Encryption-Aws-Kms-Key-Id"] // "sin-clave"'
done | sort | uniq -c
echo "eliminando versiones no actuales (cifradas con la clave anterior):"
mc rm --recursive --versions --non-current --force local/documentos/ | tail -n 3
echo "versiones restantes por clave:"
mc ls --versions --recursive --json local/documentos | jq -r '"\(.key) \(.versionId)"' | while read -r k v; do
  mc stat --json --version-id "$v" "local/documentos/$k" 2>/dev/null | jq -r '.metadata["X-Amz-Server-Side-Encryption-Aws-Kms-Key-Id"] // "sin-clave"'
done | sort | uniq -c
'@
Paso "Inventario de versiones y retiro de las versiones con la clave anterior" "minio1" ("sudo mc-admin " + "'" + $versiones.Replace("'", "'\''") + "'") | Out-Null
Paso "Retiro de clave-documentos en KES (y por tanto en Vault)" "minio1" "sudo curl -sS -X DELETE --cacert /etc/logiandes/ca.crt --cert /etc/minio/kes/cliente.crt --key /etc/minio/kes/cliente.key https://kms.datos.logiandes.local:7373/v1/key/delete/clave-documentos -w 'http_code=%{http_code}\n'; sudo mc-admin 'mc admin kms key list local'" | Out-Null
Vault-Inventario "Inventario en Vault después del retiro"

# 6. todo sigue legible
Paso "Lectura de todos los objetos de documentos tras el retiro y subida nueva" $Cliente "ok=0; err=0; for k in `$(mc ls --recursive svc-pedidos/documentos/ | awk '{print `$NF}'); do mc cat svc-pedidos/documentos/`$k >/dev/null 2>&1 && ok=`$((ok+1)) || err=`$((err+1)); done; echo lecturas_ok=`$ok lecturas_error=`$err; mc cp -q /tmp/guia-0002.pdf svc-pedidos/$ruta/guia-0003.pdf && $($stat -f 'guia-0003.pdf')" | Out-Null

# 7. clave raíz de KES en Vault
$tmp = Join-Path $Local "tmp-op"; [IO.File]::WriteAllText($tmp, $tokOp); Copy-ANodo "kms" @($tmp) "/home/deploy/.op"; Remove-Item $tmp
Paso "Rotación de la clave raíz transit/kes-raiz (las claves KMS siguen descifrándose)" "kms" 'chmod 600 ~/.op; export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/etc/logiandes/ca.crt VAULT_TOKEN=$(cat ~/.op); vault write -f -format=json transit/keys/kes-raiz/rotate | jq -c "{version_vigente: .data.latest_version, version_minima_descifrado: .data.min_decryption_version}"; shred -u ~/.op' | Out-Null
Paso "Tras rotar kes-raiz: KES sigue sirviendo claves (subida y lectura)" $Cliente "mc cp -q /tmp/guia-0001.pdf svc-pedidos/$ruta/guia-0004.pdf && mc cat svc-pedidos/$ruta/guia-0004.pdf | sha256sum && $($stat -f 'guia-0004.pdf')" | Out-Null
