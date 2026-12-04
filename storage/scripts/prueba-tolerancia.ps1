<#
  Tolerancia a la pérdida de nodos/unidades con codificación de borrado EC:2 (4 unidades):
    0. línea base: 20 objetos escritos y leídos por svc-pedidos;
    1. cae minio4 (servicio detenido = nodo/unidad fuera): se espera lectura Y escritura;
    2. cae además minio3 (2 de 4 fuera): se espera lectura sí, escritura NO (quórum de escritura 3);
    3. vuelven ambos nodos: la autocuración reconstruye los fragmentos y se verifica todo.
  Cada paso lee los 20 objetos base y los escritos durante la falla, y escribe 10 nuevos.
  Uso:  .\storage\scripts\prueba-tolerancia.ps1
#>
param([string] $Cliente = "nodo-a-1")
. "$PSScriptRoot\..\..\data\scripts\comun.ps1"
$o = New-SshConfig
$EvAlm = Join-Path $Repo "storage\evidencias"
$log = Join-Path $EvAlm "05-tolerancia.log"
"# Tolerancia a fallas EC:2 - $(Get-Date -Format s)" | Out-File $log -Encoding utf8

$prueba = @'
etapa=$1; n_esc=${2:-10}
f=/tmp/obj-tolerancia.bin; [ -f $f ] || head -c 262144 /dev/urandom > $f
ok_l=0; err_l=0
for k in $(mc ls --recursive svc-pedidos/documentos/tolerancia/ 2>/dev/null | awk '{print $NF}'); do
  if mc cat svc-pedidos/documentos/tolerancia/$k > /dev/null 2>&1; then ok_l=$((ok_l+1)); else err_l=$((err_l+1)); fi
done
ok_e=0; err_e=0; ultimo=""
for i in $(seq 1 $n_esc); do
  out=$(timeout 20 mc cp -q $f svc-pedidos/documentos/tolerancia/$etapa-$i.bin 2>&1)
  if [ $? -eq 0 ]; then ok_e=$((ok_e+1)); else err_e=$((err_e+1)); ultimo=$(echo "$out" | tail -1 | cut -c1-140); fi
done
echo "etapa=$etapa lecturas_ok=$ok_l lecturas_error=$err_l escrituras_ok=$ok_e escrituras_error=$err_e $ultimo"
'@
$prueba | Set-Content -Encoding ascii (Join-Path $Local "tolerancia.sh")
Copy-ANodo $Cliente @((Join-Path $Local "tolerancia.sh")) "/home/deploy/s3cli/"
Invoke-Nodo $Cliente "sed -i 's/\r$//' ~/s3cli/tolerancia.sh" -Silencioso | Out-Null

function Etapa([string] $Nombre, [int] $Escrituras = 10) {
  $r = Invoke-Nodo $Cliente "bash ~/s3cli/tolerancia.sh $Nombre $Escrituras" -Silencioso
  $d = Invoke-Nodo "minio1" "sudo mc-admin 'mc admin info local --json' | jq -r '.info.backend | ""unidades_en_linea=\(.onlineDisks) fuera_de_linea=\(.offlineDisks)""'" -Silencioso
  Write-Marca $log "$r | $($d.Trim())"
}

Etapa "base" 20
$vol = $o.almacen_minio.value.minio2.unidades.'minio2-d2'
$inst = $o.almacen_minio.value.minio2.id
aws ec2 detach-volume --volume-id $vol --force | Out-Null
aws ec2 wait volume-available --volume-ids $vol
Write-Marca $log "unidad minio2-d2 ($vol) desconectada en caliente (1 de 4 unidades fuera)"
Start-Sleep 10
Etapa "falla-unidad"
aws ec2 attach-volume --volume-id $vol --instance-id $inst --device /dev/sdg | Out-Null
aws ec2 wait volume-in-use --volume-ids $vol
Start-Sleep 10
Invoke-Nodo "minio2" "sudo umount -l /data2 2>/dev/null; sudo mount -a; findmnt /data2 -no SOURCE,TARGET; sudo systemctl restart minio" -Silencioso | Out-Null
Write-Marca $log "unidad minio2-d2 reconectada y montada de nuevo en /data2"
Start-Sleep 20
Invoke-Nodo "minio1" "sudo mc-admin 'mc admin heal -r local/documentos' 2>&1 | tail -n 3" -Silencioso | Add-Content -LiteralPath $log -Encoding utf8
Etapa "unidad-recuperada"
Invoke-Nodo "minio2" "sudo systemctl stop minio" -Silencioso | Out-Null
Write-Marca $log "nodo minio2 detenido (2 de 4 unidades fuera)"
Start-Sleep 10
Etapa "falla-nodo"
Invoke-Nodo "minio2" "sudo systemctl start minio" -Silencioso | Out-Null
Write-Marca $log "nodo minio2 de nuevo en línea"
Start-Sleep 20
$heal = Invoke-Nodo "minio1" "sudo mc-admin 'mc admin heal -r local/documentos' 2>&1 | tail -n 4" -Silencioso
Add-Content -LiteralPath $log -Value "autocuración: $heal" -Encoding utf8
Etapa "recuperado"
Invoke-Nodo "minio2" 'for d in /data1 /data2; do echo "$d: $(sudo ls $d/documentos/tolerancia 2>/dev/null | wc -l) objetos con fragmentos"; done' -Silencioso |
  Add-Content -LiteralPath $log -Encoding utf8
Get-Content $log
