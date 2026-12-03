<#
  Experimento de conmutación por error bajo carga (Tarea 3, Paso 3). Reproducible:
    1. fija el modo de replicación en Patroni (async: synchronous_mode=false;
       sync: synchronous_mode=quorum con synchronous_node_count=1 -> ANY 1);
    2. lanza el generador de carga en nodo-a-1 contra el HAProxy local (127.0.0.1:5000);
    3. tras -SegundosAntes provoca la caída ABRUPTA del primario:
         apagado: apagado inmediato del kernel (sysrq 'o'), equivale a desenchufar la VM;
         kill9  : SIGKILL a Patroni y a todos los procesos de PostgreSQL del nodo;
    4. registra cada segundo el estado del clúster desde un miembro sobreviviente;
    5. al terminar la carga mide la pérdida de escrituras confirmadas (medir_rpo.py);
    6. reincorpora el antiguo primario (arranca la VM o Patroni) y mide cuándo vuelve como réplica;
    7. copia todo a data/evidencias/failover-<corrida>/ (luego: python data/scripts/analizar.py).
  Uso:  .\experimento-failover.ps1 -Modo async -Corrida async-1 [-Metodo apagado]
#>
param(
  [Parameter(Mandatory)] [ValidateSet("async", "sync")] [string] $Modo,
  [Parameter(Mandatory)] [string] $Corrida,
  [ValidateSet("apagado", "kill9")] [string] $Metodo = "apagado",
  [int] $SegundosAntes = 60,
  [int] $SegundosDespues = 120,
  [int] $Hilos = 4,
  [string] $Cliente = "nodo-a-1",
  # Reanudar desde el paso 4 una corrida cuya carga y caída ya ocurrieron (p. ej. si falló la orquestación)
  [string] $Reanudar = "",
  [double] $TCaida = 0
)
. "$PSScriptRoot\comun.ps1"
$o = New-SshConfig
$dir = Join-Path $Evidencias "failover-$Corrida"
New-Item -ItemType Directory -Force $dir | Out-Null
$ev = Join-Path $dir "eventos.log"
$pat = "sudo -u postgres patronictl -c /etc/patroni/patroni.yml"
$miembros = @($o.datos_miembros.value.PSObject.Properties.Name)

if ($Reanudar) {
  $lider = $Reanudar; $t0 = $TCaida
  $sobreviviente = ($miembros | Where-Object { $_ -ne $lider })[0]
  Write-Marca $ev ("Reanudación desde el paso 4: primario caído {0}, t_caida={1:F3}" -f $lider, $t0)
} else {
# 1. Modo de replicación
$lider = Get-Lider
$valor = if ($Modo -eq "sync") { "quorum" } else { "false" }
Invoke-Nodo $lider "$pat edit-config --force -s synchronous_mode=$valor -s synchronous_node_count=1" -Silencioso | Out-Null
Start-Sleep 15
$lista = Invoke-Nodo $lider "$pat list; sudo -u postgres psql -Atc 'show synchronous_standby_names'"
$lista | Out-File -LiteralPath (Join-Path $dir "cluster-antes.txt") -Encoding utf8
Write-Marca $ev "Modo $Modo (synchronous_mode=$valor); líder inicial: $lider"
$sobreviviente = ($miembros | Where-Object { $_ -ne $lider })[0]

# Relojes: ambos nodos sincronizados con Amazon Time Sync (chrony)
Invoke-Nodo $Cliente "chronyc tracking | grep -E 'Reference|System time'" -Silencioso | Out-File (Join-Path $dir "reloj-cliente.txt") -Encoding utf8
Invoke-Nodo $lider "chronyc tracking | grep -E 'Reference|System time'" -Silencioso | Out-File (Join-Path $dir "reloj-lider.txt") -Encoding utf8

# 2. Carga
$dur = $SegundosAntes + $SegundosDespues + 60 # margen: cada ssh por el bastión tarda varios segundos
Invoke-Nodo $Cliente "cd ~/logiandes; rm -rf ~/corridas/$Corrida; setsid nohup python3 generador_carga.py --corrida $Corrida --duracion $dur --hilos $Hilos --salida ~/corridas/$Corrida < /dev/null > ~/corridas/$Corrida.out 2>&1 &" -Silencioso | Out-Null
Write-Marca $ev "Generador iniciado en $Cliente ($Hilos hilos, $dur s)"

# Monitor del clúster desde un miembro que no cae
$mon = "setsid nohup bash -c 'for i in `$(seq 1 $($SegundosDespues + 20)); do echo `"== `$(date +%s.%N)`"; $pat list -f json 2>&1; sleep 1; done' < /dev/null > /tmp/monitor-$Corrida.log 2>&1 &"
Start-Sleep ($SegundosAntes - 5)
Invoke-Nodo $sobreviviente $mon -Silencioso | Out-Null
Start-Sleep 5

# 3. Caída abrupta del primario
if ($Metodo -eq "apagado") {
  $cmd = "T0=`$(date +%s.%N); echo T0=`$T0; sleep 1; sudo sh -c 'echo 1 > /proc/sys/kernel/sysrq; echo o > /proc/sysrq-trigger'"
  $desfase = 1.0
} else {
  $cmd = "T0=`$(date +%s.%N); echo T0=`$T0; sudo systemctl kill -s SIGKILL logiandes-patroni"
  $desfase = 0.0
}
$r = Invoke-Nodo $lider $cmd -Silencioso
$t0 = [double](([regex]::Match($r, "T0=([\d.]+)")).Groups[1].Value) + $desfase
Write-Marca $ev ("Caída del primario {0} por {1}: t_caida={2:F3}" -f $lider, $Metodo, $t0)
}

# 4-5. Esperar el fin de la carga y medir el RPO
Start-Sleep ($SegundosDespues + 10)
do { $r = Invoke-Nodo $Cliente "test -f ~/corridas/$Corrida/resumen.json && echo FIN" -Silencioso; Start-Sleep 3 } until ($r -match "FIN")
Invoke-Nodo $Cliente "cd ~/logiandes && python3 medir_rpo.py --dir ~/corridas/$Corrida" -Silencioso | Out-Null
$nuevo = Get-Lider $sobreviviente
Write-Marca $ev "Nuevo líder: $nuevo"
Invoke-Nodo $sobreviviente "$pat list; $pat history" -Silencioso | Out-File (Join-Path $dir "cluster-despues.txt") -Encoding utf8

# 6. Reincorporación del antiguo primario
$tReinicio = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0
if ($Metodo -eq "apagado") {
  $id = $o.datos_miembros.value.$lider.id
  aws ec2 wait instance-stopped --instance-ids $id
  $tReinicio = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0
  aws ec2 start-instances --instance-ids $id | Out-Null
  Write-Marca $ev "VM de $lider detenida por el apagado abrupto; se vuelve a encender"
} else {
  Invoke-Nodo $lider "sudo systemctl start logiandes-patroni" -Silencioso | Out-Null
  Write-Marca $ev "Patroni de $lider reiniciado"
}
$limite = (Get-Date).AddMinutes(10)
do {
  Start-Sleep 5
  $j = Invoke-Nodo $sobreviviente "$pat list -f json" -Silencioso
  $m = (ConvertFrom-PatroniJson $j) | Where-Object { $_.Member -eq $lider }
} until (($m -and $m.State -eq "streaming") -or (Get-Date) -gt $limite)
$tRe = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0
Write-Marca $ev ("{0} reincorporado como réplica ({1}) {2:F0} s después de arrancarlo" -f $lider, $m.State, ($tRe - $tReinicio))

# 7. Evidencias
Copy-DesdeNodo $Cliente "~/corridas/$Corrida/*" $dir
Copy-DesdeNodo $sobreviviente "/tmp/monitor-$Corrida.log" $dir
$grepViejo = 'sudo sh -c "grep -ahiE ''rewind|demot|following|starting as|crash|recover'' /var/log/patroni/patroni.log*" | grep -v " no action" | tail -n 40'
Invoke-Nodo $lider $grepViejo -Silencioso | Out-File (Join-Path $dir "patroni-antiguo-primario.log") -Encoding utf8
$grepNuevo = 'sudo sh -c "grep -ahiE ''promot|acquired|failover|cleaning|elect'' /var/log/patroni/patroni.log*" | grep -v " no action" | tail -n 40'
Invoke-Nodo $nuevo $grepNuevo -Silencioso | Out-File (Join-Path $dir "patroni-nuevo-primario.log") -Encoding utf8
Invoke-Nodo $sobreviviente "$pat list" -Silencioso | Out-File (Join-Path $dir "cluster-final.txt") -Encoding utf8
@{ corrida = $Corrida; modo = $Modo; metodo = $Metodo; lider_inicial = $lider; nuevo_lider = $nuevo
   t_caida = $t0; t_reinicio_antiguo = $tReinicio; t_reincorporado = $tRe; estado_reincorporado = "$($m.State)"
   hilos = $Hilos; segundos_antes = $SegundosAntes; segundos_despues = $SegundosDespues } |
  ConvertTo-Json | Out-File (Join-Path $dir "meta.json") -Encoding ascii
Get-Content (Join-Path $dir "rpo.json")
Write-Marca $ev "Corrida $Corrida terminada"
