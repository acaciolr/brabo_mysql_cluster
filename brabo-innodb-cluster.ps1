<#
  ____   ____      _       ____   ____      _     ____    ___
 |  _ \ | __ )    / \     | __ ) |  _ \    / \   | __ )  / _ \
 | | | ||  _ \   / _ \    |  _ \ | |_) |  / _ \  |  _ \ | | | |
 | |_| || |_) | / ___ \   | |_) ||  _ <  / ___ \ | |_) || |_| |
 |____/ |____/ /_/   \_\  |____/ |_| \_\/_/   \_\|____/  \___/

  brabo-innodb-cluster.ps1  v2  -  MySQL InnoDB Cluster / ClusterSet LAB no Windows
  by DBA BRABO (Acacio Lima Rocha)  -  dbabrabo.com.br

  TOPOLOGIAS
    Cluster    : 1 InnoDB Cluster (3310/3320/3330) + 1 Router (6446 RW / 6447 RO)
    ClusterSet : Site A  brabo_cluster (3310/3320/3330) + brabo_router_a (6446/6447)
                 Site B  brabo_dr      (3340/3350/3360) + brabo_router_b (7446/7447)
                 Replicacao assincrona A -> B gerenciada pelo AdminAPI

  O QUE FAZ
    - Baixa MySQL Server, Shell e Router 8.4 LTS (ZIP, sem MSI, sem servico,
      sem admin - exceto se faltar o VC++ Redist)
    - Sobe sandboxes com config MINIMA de memoria e monta a topologia
    - Faz bootstrap do(s) Router(s) e valida RW/RO (+ replicacao A->B no ClusterSet)
    - Idempotente: pode rodar de novo que continua de onde parou
    - Lembra a topologia instalada (Stop/Start/Status nao precisam de -Topology)
    - Um lab Cluster ja existente vira ClusterSet sem recriar nada

  USO  (PowerShell 5.1+ ou 7)
    Set-ExecutionPolicy -Scope Process Bypass -Force      # se a politica bloquear
    .\brabo-innodb-cluster.ps1                            # Install, topologia Cluster
    .\brabo-innodb-cluster.ps1 -Topology ClusterSet       # Install ClusterSet (ou upgrade)
    .\brabo-innodb-cluster.ps1 -Action Status
    .\brabo-innodb-cluster.ps1 -Action Stop               # desliga tudo (libera RAM)
    .\brabo-innodb-cluster.ps1 -Action Start              # religa (reboot automatico)
    .\brabo-innodb-cluster.ps1 -Action Switchover         # ClusterSet: troca o primario (controlado)
    .\brabo-innodb-cluster.ps1 -Action Failover           # ClusterSet: simula perda do site primario
    .\brabo-innodb-cluster.ps1 -Action Remove             # apaga sandboxes e routers
    .\brabo-innodb-cluster.ps1 -Action Remove -Purge      # apaga TUDO, binarios incl.

  PARAMETROS OPCIONAIS
    -BaseDir         C:\DBABRABO\innodb-cluster  (sem espaco no caminho)
    -Version         8.4.13  (vazio = detecta a 8.4.x mais nova disponivel)
    -RootPassword    Brabo2026Lab  (so letras, numeros, _ . -  ; 8-32)
    -ClusterName     brabo_cluster     -DrClusterName  brabo_dr
    -ClusterSetName  brabo_cs
    -Ports           3310,3320,3330    -DrPorts        3340,3350,3360
                     (listas de portas: rode DE DENTRO do PowerShell; via
                      "powershell -File" a lista de inteiros nao converte)
    -Force           nao pede confirmacao

  SE O WINDOWS BLOQUEAR O ARQUIVO BAIXADO:
    Unblock-File .\brabo-innodb-cluster.ps1
#>

[CmdletBinding()]
param(
    [ValidateSet('Install','Status','Start','Stop','Remove','Switchover','Failover')]
    [string]$Action = 'Install',
    [ValidateSet('','Cluster','ClusterSet')]
    [string]$Topology = '',
    [string]$BaseDir = 'C:\DBABRABO\innodb-cluster',
    [string]$Version = '',
    [string]$RootPassword = 'Brabo2026Lab',
    [string]$ClusterName = 'brabo_cluster',
    [string]$DrClusterName = 'brabo_dr',
    [string]$ClusterSetName = 'brabo_cs',
    [int[]]$Ports = @(3310, 3320, 3330),
    [int[]]$DrPorts = @(3340, 3350, 3360),
    [switch]$Purge,
    [switch]$Force
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

# ---------------------------------------------------------------- caminhos
$BinDir      = Join-Path $BaseDir 'bin'
$DlDir       = Join-Path $BaseDir 'downloads'
$SbDir       = Join-Path $BaseDir 'sandboxes'
$LogDir      = Join-Path $BaseDir 'logs'
$TmpDir      = Join-Path $BaseDir 'tmp'
$StateFile   = Join-Path $BaseDir 'lab.json'
$LegacyRtDir = Join-Path $BaseDir 'router'        # v1 do script
$LegacyPid   = Join-Path $BaseDir 'router.pid'    # v1 do script

$Routers = @(
    @{ Id = 'a'; Name = 'brabo_router_a'; Dir = (Join-Path $BaseDir 'router_a'); Base = 6446 },
    @{ Id = 'b'; Name = 'brabo_router_b'; Dir = (Join-Path $BaseDir 'router_b'); Base = 7446 }
)

# Config MINIMA por instancia. Os performance_schema_* encolhem os historicos e
# digests (maior consumo idle) sem desligar nada que o AdminAPI usa.
$MysqldOptions = @(
    'bind_address=127.0.0.1',
    'mysqlx_bind_address=127.0.0.1',
    'innodb_buffer_pool_size=64M',
    'innodb_log_buffer_size=8M',
    'innodb_redo_log_capacity=64M',
    'max_connections=60',
    'table_open_cache=256',
    'thread_cache_size=8',
    'temptable_max_ram=32M',
    'key_buffer_size=8M',
    'binlog_expire_logs_seconds=86400',
    'explain_json_format_version=2',
    'loose-group_replication_message_cache_size=134217728',
    'performance_schema_digests_size=1000',
    'performance_schema_events_statements_history_long_size=1000',
    'performance_schema_events_stages_history_long_size=1000',
    'performance_schema_events_waits_history_long_size=1000',
    'performance_schema_events_transactions_history_long_size=1000',
    'performance_schema_max_digest_length=512',
    'performance_schema_max_sql_text_length=512'
)

# Origem dos ZIPs (dev.mysql.com = versao atual / archives = versoes antigas)
$Components = [ordered]@{
    server = @{ Label='MySQL Server'; Exe='mysqld.exe';      Name='mysql-{0}-winx64.zip'
                Get='https://dev.mysql.com/get/Downloads/MySQL-8.4/'
                Arch='https://downloads.mysql.com/archives/get/p/23/file/'
                Page='https://dev.mysql.com/downloads/mysql/8.4.html'
                Rx='mysql-(8\.4\.\d+)-winx64\.zip' }
    shell  = @{ Label='MySQL Shell';  Exe='mysqlsh.exe';     Name='mysql-shell-{0}-windows-x86-64bit.zip'
                Get='https://dev.mysql.com/get/Downloads/MySQL-Shell/'
                Arch='https://downloads.mysql.com/archives/get/p/43/file/'
                Page='https://dev.mysql.com/downloads/shell/'
                Rx='mysql-shell-(8\.4\.\d+)-windows-x86-64bit\.zip' }
    router = @{ Label='MySQL Router'; Exe='mysqlrouter.exe'; Name='mysql-router-{0}-winx64.zip'
                Get='https://dev.mysql.com/get/Downloads/MySQL-Router/'
                Arch='https://downloads.mysql.com/archives/get/p/41/file/'
                Page='https://dev.mysql.com/downloads/router/'
                Rx='mysql-router-(8\.4\.\d+)-winx64\.zip' }
}

# ---------------------------------------------------------------- saida
function Show-Banner {
    $b = @'

  ____   ____      _       ____   ____      _     ____    ___
 |  _ \ | __ )    / \     | __ ) |  _ \    / \   | __ )  / _ \
 | | | ||  _ \   / _ \    |  _ \ | |_) |  / _ \  |  _ \ | | | |
 | |_| || |_) | / ___ \   | |_) ||  _ <  / ___ \ | |_) || |_| |
 |____/ |____/ /_/   \_\  |____/ |_| \_\/_/   \_\|____/  \___/

'@
    Write-Host $b -ForegroundColor Cyan
    Write-Host '     MySQL InnoDB Cluster / ClusterSet LAB  -  by DBA BRABO  (v2)' -ForegroundColor Yellow
    Write-Host ''
}
function Step($m) { Write-Host ''; Write-Host ">>> $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "    [OK] $m" -ForegroundColor Green }
function Info($m) { Write-Host "    $m" }
function Warn($m) { Write-Host "    [AVISO] $m" -ForegroundColor Yellow }
function Die($m)  { throw "ERRO: $m" }
function J($v)    { ConvertTo-Json -InputObject $v -Compress -Depth 5 }

# ---------------------------------------------------------------- estado do lab
function Get-State {
    $s = @{ Topology = ''; PrimaryCluster = ''; RouterAScope = '' }
    if (Test-Path $StateFile) {
        try {
            $o = Get-Content $StateFile -Raw | ConvertFrom-Json
            foreach ($p in $o.PSObject.Properties) { $s[$p.Name] = [string]$p.Value }
        } catch {}
    }
    return $s
}
function Save-State {
    New-Item -ItemType Directory -Force -Path $BaseDir | Out-Null
    $script:State.Topology = $Topology
    (ConvertTo-Json -InputObject $script:State) | Set-Content -Path $StateFile -Encoding ASCII
}
function Get-PrimaryCluster {
    if ($Topology -eq 'ClusterSet' -and $script:State.PrimaryCluster) { return $script:State.PrimaryCluster }
    return $ClusterName
}
function Get-OtherCluster([string]$n) { if ($n -eq $ClusterName) { return $DrClusterName } else { return $ClusterName } }
function Get-ClusterPorts([string]$n)  { if ($n -eq $DrClusterName) { return ,@($DrPorts) } else { return ,@($Ports) } }
function Get-Reversed($arr) {
    $c = @($arr | ForEach-Object { $_ })     # copia: nao mexe no array original
    [array]::Reverse($c)
    return $c
}
function Get-ActivePorts {
    if ($Topology -eq 'ClusterSet') { return ,@($Ports + $DrPorts) } else { return ,@($Ports) }
}
function Get-ActiveRouters {
    if ($Topology -eq 'ClusterSet') { return ,@($Routers) } else { return ,@($Routers[0]) }
}

# ---------------------------------------------------------------- utilitarios
function Get-Listening {
    [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() |
        ForEach-Object { $_.Port } | Sort-Object -Unique
}
function Test-Port([int]$p) { return (@(Get-Listening) -contains $p) }
function Wait-Port([int]$p, [int]$sec = 60) {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) { if (Test-Port $p) { return $true }; Start-Sleep -Milliseconds 700 }
    return $false
}

# Executa binario nativo sem o PS 5.1 transformar stderr em erro fatal.
# Linhas de stderr vazias viravam "RemoteException" no ISE: aqui viram linha em branco.
function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments, [switch]$Quiet)
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe @Arguments 2>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) {
                $l = [string]$_.Exception.Message
                if ($l -match '^System\.Management\.Automation\.RemoteException$' -or $l -match '^Exception of type') { $l = '' }
            } else { $l = [string]$_ }
            if ($null -eq $l) { $l = '' }
            $l = $l.Replace($RootPassword, '********')
            if (-not $Quiet) { Write-Host "    | $l" }
            $l
        }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    return [pscustomobject]@{ Code = $code; Output = (@($out) -join "`n") }
}

# Executa com timeout e stdin (usado no bootstrap do Router)
function Invoke-Timed {
    param([string]$Exe, [string[]]$Arguments, [int]$TimeoutSec = 300, [string]$StdIn = '')
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = (@($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"','\"') + '"' } else { $_ } }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.RedirectStandardInput  = $true
    $psi.CreateNoWindow = $true
    $p  = [System.Diagnostics.Process]::Start($psi)
    $so = $p.StandardOutput.ReadToEndAsync()
    $se = $p.StandardError.ReadToEndAsync()
    if ($StdIn) { $p.StandardInput.WriteLine($StdIn) }
    $p.StandardInput.Close()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        try { $p.Kill() } catch {}
        Die "$([IO.Path]::GetFileName($Exe)) passou de $TimeoutSec s e foi abortado."
    }
    $p.WaitForExit()
    $txt = ($so.Result + "`n" + $se.Result).Replace($RootPassword, '********')
    $txt -split "`r?`n" | Where-Object { $_.Trim() } | ForEach-Object { Write-Host "    | $_" }
    return [pscustomobject]@{ Code = $p.ExitCode; Output = $txt }
}

# Cabecalho JS comum a todas as etapas do MySQL Shell
function Get-JsPrelude {
    return @"
var pwd = $(J $RootPassword);
var dir = $(J $SbDir);
function cx(port) { return {scheme: 'mysql', user: 'root', host: '127.0.0.1', port: port, password: pwd}; }
function connectAny(ports) {
  for (var i = 0; i < ports.length; i++) {
    try { shell.connect(cx(ports[i])); return ports[i]; } catch (e) {}
  }
  throw new Error('nenhuma instancia acessivel em ' + ports.join(','));
}
function ensureMembers(c, others) {
  for (var i = 0; i < others.length; i++) {
    var port = others[i];
    var key  = '127.0.0.1:' + port;
    var topo = c.status().defaultReplicaSet.topology;
    if (topo[key]) {
      var st = topo[key].status;
      if (st == 'ONLINE' || st == 'RECOVERING') { println('>> ' + key + ' ja e membro (' + st + ')'); continue; }
      println('>> ' + key + ' esta ' + st + ', fazendo rejoin ...');
      c.rejoinInstance(cx(port));
      continue;
    }
    println('>> Adicionando ' + key + ' ...');
    try {
      c.addInstance(cx(port), {recoveryMethod: 'incremental'});
    } catch (e) {
      println('>> incremental falhou (' + e.message + '), tentando clone ...');
      c.addInstance(cx(port), {recoveryMethod: 'clone'});
    }
  }
}

"@
}

# Roda um trecho JS no MySQL Shell (arquivo temporario apagado no final)
function Invoke-Shell([string]$Name, [string]$Js) {
    New-Item -ItemType Directory -Force -Path $TmpDir | Out-Null
    $f = Join-Path $TmpDir "$Name.js"
    Set-Content -Path $f -Value ((Get-JsPrelude) + $Js) -Encoding ASCII
    try { $r = Invoke-Native -Exe $script:MysqlshExe -Arguments @('--no-wizard', '--file', $f) }
    finally { Remove-Item $f -Force -ErrorAction SilentlyContinue }
    if ($r.Code -ne 0) { Die "etapa '$Name' do MySQL Shell falhou (exit $($r.Code)). Veja a saida acima e $LogDir." }
    return $r
}

# ---------------------------------------------------------------- pre-requisitos
function Test-Prereqs([bool]$Fresh) {
    Step "Checando pre-requisitos (topologia: $Topology)"
    if (-not [Environment]::Is64BitOperatingSystem) { Die 'Windows 64 bits e obrigatorio.' }
    if ($PSVersionTable.PSVersion.Major -lt 5)       { Die 'PowerShell 5.1 ou superior e obrigatorio.' }
    if ($BaseDir -match '\s')                        { Die "BaseDir nao pode ter espaco: '$BaseDir'" }
    if ($RootPassword -notmatch '^[A-Za-z0-9_.\-]{8,32}$') { Die 'RootPassword: 8-32 chars, so letras, numeros, _ . -' }
    if ($Ports.Count -lt 3)                          { Die 'Informe 3 portas em -Ports.' }
    if ($Topology -eq 'ClusterSet') {
        if ($DrPorts.Count -lt 3) { Die 'Informe 3 portas em -DrPorts.' }
        $dup = @($Ports | Where-Object { $DrPorts -contains $_ })
        if ($dup.Count) { Die "Portas repetidas entre -Ports e -DrPorts: $($dup -join ', ')" }
        if ($ClusterName -eq $DrClusterName) { Die '-ClusterName e -DrClusterName precisam ser diferentes.' }
    }
    Ok "Windows x64, PowerShell $($PSVersionTable.PSVersion)"

    $active  = Get-ActivePorts
    $newInst = @($active | Where-Object { -not (Test-Path (Join-Path $SbDir $_)) }).Count
    $os = Get-CimInstance Win32_OperatingSystem
    $freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
    $totGB  = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $needGB = [math]::Round($newInst * 0.5 + 0.1, 1)
    if ($freeGB -lt 1.0) { Die "RAM livre muito baixa ($freeGB GB). Feche programas e rode de novo." }
    if ($Fresh -and $newInst -gt 0 -and $freeGB -lt ($needGB + 1.0)) {
        Warn "RAM livre $freeGB GB de $totGB GB. Subir $newInst instancia(s) nova(s) consome ~$needGB GB."
        Warn 'Vai ficar apertado (o Windows pode comecar a paginar). Feche navegador/Teams se puder.'
        if (-not $Force) {
            $a = Read-Host '    Continuar mesmo assim? (S/N)'
            if ($a -notmatch '^[sS]') { Die 'Cancelado pelo usuario.' }
        }
    } else {
        Ok "RAM livre $freeGB GB de $totGB GB"
    }

    $drv = Split-Path -Qualifier $BaseDir
    $free = [math]::Round((Get-PSDrive ($drv.TrimEnd(':'))).Free / 1GB, 1)
    if ($Fresh -and $free -lt 3) { Die "Pouco disco em $drv ($free GB). Precisa de ~3 GB." }
    Ok "Disco livre em ${drv}: $free GB"

    if ($Fresh) {
        $busy = @()
        $listen = @(Get-Listening)
        foreach ($p in $active) {
            if (-not (Test-Path (Join-Path $SbDir $p))) {
                foreach ($q in @($p, $p * 10)) { if ($listen -contains $q) { $busy += $q } }
            }
        }
        foreach ($r in (Get-ActiveRouters)) {
            $configured = Test-Path (Join-Path $r.Dir 'mysqlrouter.conf')
            if ($r.Id -eq 'a' -and (Test-Path (Join-Path $LegacyRtDir 'mysqlrouter.conf'))) { $configured = $true }
            if (-not $configured) {
                foreach ($q in ($r.Base)..($r.Base + 4)) { if ($listen -contains $q) { $busy += $q } }
            }
        }
        if ($busy.Count) { Die "Portas ja em uso por outro programa: $($busy -join ', '). Use -Ports/-DrPorts ou libere-as." }
        Ok "Portas livres para: $($active -join ', ') + Router(s)"
    }
}

function Test-VCRedist {
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\X64',
                   'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\X64') {
        try {
            $v = Get-ItemProperty -Path $k -ErrorAction Stop
            if ($v.Installed -eq 1 -and [int]$v.Minor -ge 30) { return $true }
        } catch {}
    }
    return $false
}

function Install-VCRedist {
    Step 'Checando Visual C++ Redistributable (exigido pelo MySQL no Windows)'
    if (Test-VCRedist) { Ok 'VC++ 2015-2022 x64 presente'; return }
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Die 'VC++ 2015-2022 x64 ausente/antigo. Rode ESTE script UMA vez como Administrador (so pra instalar o VC++) ou instale manualmente: https://aka.ms/vs/17/release/vc_redist.x64.exe'
    }
    New-Item -ItemType Directory -Force -Path $DlDir | Out-Null
    $exe = Join-Path $DlDir 'vc_redist.x64.exe'
    if (-not (Get-File 'https://aka.ms/vs/17/release/vc_redist.x64.exe' $exe -Exe)) {
        Die 'Falha ao baixar o VC++ Redistributable. Instale manualmente: https://aka.ms/vs/17/release/vc_redist.x64.exe'
    }
    Info 'Instalando VC++ (silencioso)...'
    $p = Start-Process -FilePath $exe -ArgumentList '/install','/quiet','/norestart' -Wait -PassThru
    if (@(0, 1638, 3010) -notcontains $p.ExitCode) { Die "Instalador do VC++ retornou $($p.ExitCode)." }
    Ok "VC++ instalado (exit $($p.ExitCode))"
}

# ---------------------------------------------------------------- download
$script:HasCurl = [bool](Get-Command curl.exe -ErrorAction SilentlyContinue)

function Test-Remote([string]$url) {
    try {
        if ($script:HasCurl) {
            $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            $r = & curl.exe -sIL --max-time 25 -o NUL -w '%{http_code}|%{content_type}' $url 2>$null
            $ErrorActionPreference = $old
            $parts = ("$r").Split('|')
            return ($parts[0] -eq '200' -and $parts[1] -notmatch 'html')
        }
        $h = Invoke-WebRequest -Uri $url -Method Head -UseBasicParsing -TimeoutSec 25 -MaximumRedirection 10
        return ($h.StatusCode -eq 200 -and "$($h.Headers['Content-Type'])" -notmatch 'html')
    } catch { return $false }
}

function Get-File([string]$url, [string]$out, [switch]$Exe) {
    Info "Baixando $url"
    $tmp = "$out.part"
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    if ($script:HasCurl) {
        $r = Invoke-Native -Exe 'curl.exe' -Arguments @('-fL', '--retry', '3', '--retry-delay', '3', '--connect-timeout', '30', '-s', '-S', '-o', $tmp, $url)
        if ($r.Code -ne 0) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue; return $false }
    } else {
        try { Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing } catch { return $false }
    }
    $fs = [IO.File]::OpenRead($tmp); $hdr = New-Object byte[] 2; [void]$fs.Read($hdr, 0, 2); $len = $fs.Length; $fs.Close()
    $magic = [Text.Encoding]::ASCII.GetString($hdr)
    $okSig = if ($Exe) { $magic -eq 'MZ' } else { $magic -eq 'PK' }
    if (-not $okSig -or $len -lt 1MB) { Remove-Item $tmp -Force; return $false }
    Move-Item $tmp $out -Force
    Ok ("Baixado {0} ({1:N0} MB)" -f [IO.Path]::GetFileName($out), ($len / 1MB))
    return $true
}

function Find-Exe([string]$exe) {
    if (-not (Test-Path $BinDir)) { return $null }
    $f = Get-ChildItem -Path $BinDir -Recurse -Filter $exe -ErrorAction SilentlyContinue |
         Where-Object { $_.Directory.Name -eq 'bin' } | Sort-Object FullName -Descending | Select-Object -First 1
    if ($f) { return $f.FullName } else { return $null }
}

function Get-Candidates($c, [string[]]$preferred) {
    $list = New-Object System.Collections.ArrayList
    foreach ($v in $preferred) { if ($v -and -not $list.Contains($v)) { [void]$list.Add($v) } }
    if (-not $Version) {
        try {
            $html = (Invoke-WebRequest -Uri $c.Page -UseBasicParsing -TimeoutSec 20).Content
            [regex]::Matches($html, $c.Rx) | ForEach-Object { $_.Groups[1].Value } |
                Sort-Object { [version]$_ } -Descending -Unique |
                ForEach-Object { if (-not $list.Contains($_)) { [void]$list.Add($_) } }
        } catch {}
        for ($i = 20; $i -ge 8; $i--) { $v = "8.4.$i"; if (-not $list.Contains($v)) { [void]$list.Add($v) } }
    }
    return ,$list
}

function Install-Component([string]$key, [string[]]$preferred) {
    $c = $Components[$key]
    $have = Find-Exe $c.Exe
    if ($have) { Ok "$($c.Label) ja instalado: $have"; return }

    New-Item -ItemType Directory -Force -Path $DlDir, $BinDir | Out-Null
    $done = $false
    foreach ($v in (Get-Candidates $c $preferred)) {
        $name = $c.Name -f $v
        $zip  = Join-Path $DlDir $name
        if (-not (Test-Path $zip)) {
            foreach ($base in @($c.Get, $c.Arch)) {
                $url = $base + $name
                if (Test-Remote $url) { if (Get-File $url $zip) { break } }
            }
        }
        if (Test-Path $zip) {
            Info "Extraindo $name ..."
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $dest = Join-Path $BinDir ([IO.Path]::GetFileNameWithoutExtension($name))
            if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, $BinDir)
            $script:ResolvedVersion[$key] = $v
            $done = $true
            break
        }
    }
    if (-not $done) { Die "Nao achei o ZIP do $($c.Label) 8.4 para download. Baixe manualmente em $($c.Page) e coloque em $DlDir." }
    $have = Find-Exe $c.Exe
    if (-not $have) { Die "$($c.Exe) nao encontrado apos extrair." }
    Ok "$($c.Label) $($script:ResolvedVersion[$key]) -> $have"
}

function Initialize-Binaries([bool]$AllowDownload) {
    Step 'Binarios MySQL 8.4 LTS (Server / Shell / Router)'
    $script:ResolvedVersion = @{}
    if ($AllowDownload) {
        Install-Component 'server' @($Version)
        $sv = $script:ResolvedVersion['server']; if (-not $sv) { $sv = $Version }
        Install-Component 'shell'  @($sv)
        Install-Component 'router' @($sv)
    }
    $script:MysqldExe  = Find-Exe 'mysqld.exe'
    $script:MysqlshExe = Find-Exe 'mysqlsh.exe'
    $script:RouterExe  = Find-Exe 'mysqlrouter.exe'
    if (-not ($script:MysqldExe -and $script:MysqlshExe -and $script:RouterExe)) {
        Die "Binarios nao encontrados em $BinDir. Rode primeiro: -Action Install"
    }
    $dirs = @($script:MysqldExe, $script:MysqlshExe, $script:RouterExe) | ForEach-Object { Split-Path $_ -Parent }
    $env:Path = (($dirs | Select-Object -Unique) -join ';') + ';' + $env:Path

    foreach ($e in @($script:MysqldExe, $script:MysqlshExe, $script:RouterExe)) {
        $r = Invoke-Native -Exe $e -Arguments @('--version') -Quiet
        if ($r.Code -ne 0) { Die "$([IO.Path]::GetFileName($e)) nao executa (exit $($r.Code)). Normalmente e VC++ Redistributable faltando/antigo." }
        Ok ($r.Output.Trim() -split "`n")[0]
    }
}

# mysqlsh no PATH do usuario (vale em terminais novos)
function Set-UserPath([switch]$RemoveOnly) {
    $cur = [Environment]::GetEnvironmentVariable('Path', 'User'); if (-not $cur) { $cur = '' }
    $parts = @($cur.Split(';') | Where-Object { $_ -and -not $_.StartsWith($BinDir, [StringComparison]::OrdinalIgnoreCase) })
    if (-not $RemoveOnly) { $parts += (Split-Path $script:MysqlshExe -Parent) }
    $new = $parts -join ';'
    if ($new -ne $cur) {
        [Environment]::SetEnvironmentVariable('Path', $new, 'User')
        if ($RemoveOnly) { Ok 'mysqlsh removido do PATH do usuario' }
        else { Ok 'mysqlsh adicionado ao PATH do usuario (vale em terminal novo)' }
    }
}

# ---------------------------------------------------------------- sandboxes
# Acrescenta no my.cnf de sandboxes ja existentes os ajustes de memoria novos.
function Update-SandboxConfig {
    foreach ($p in (Get-ActivePorts)) {
        $cnf = Join-Path (Join-Path $SbDir $p) 'my.cnf'
        if (-not (Test-Path $cnf)) { continue }
        $lines = @(Get-Content $cnf)
        $idx = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq '[mysqld]') { $idx = $i; break } }
        if ($idx -lt 0) { continue }
        $add = @()
        foreach ($o in $MysqldOptions) {
            $key = ($o.Split('=')[0]) -replace '^loose[-_]', ''
            $pat = '^\s*(loose[-_])?' + (($key -split '[-_]') -join '[-_]') + '\s*='
            if (-not @($lines | Where-Object { $_ -match $pat }).Count) { $add += $o }
        }
        if ($add.Count) {
            $tail = @()
            if ($idx + 1 -le $lines.Count - 1) { $tail = $lines[($idx + 1)..($lines.Count - 1)] }
            $new = @($lines[0..$idx]) + $add + $tail
            Set-Content -Path $cnf -Value $new -Encoding ASCII
            Info "my.cnf da $p recebeu $($add.Count) ajuste(s) de memoria (vale no proximo restart)"
        }
    }
}

function Start-Sandboxes([int[]]$list) {
    Step "Instancias sandbox ($($list -join ', '))"
    New-Item -ItemType Directory -Force -Path $SbDir | Out-Null
    $plan = @()
    foreach ($p in $list) {
        $a = 'deploy'
        if (Test-Path (Join-Path $SbDir $p)) { if (Test-Port $p) { $a = 'running' } else { $a = 'start' } }
        $plan += @{ port = $p; action = $a }
    }
    $js = @"
var opts = $(J $MysqldOptions);
var plan = $(J $plan);
for (var i = 0; i < plan.length; i++) {
  var p = plan[i];
  if (p.action == 'deploy') {
    println('>> Criando sandbox ' + p.port + ' ...');
    dba.deploySandboxInstance(p.port, {password: pwd, sandboxDir: dir, mysqldOptions: opts});
  } else if (p.action == 'start') {
    println('>> Iniciando sandbox ' + p.port + ' ...');
    dba.startSandboxInstance(p.port, {sandboxDir: dir});
  } else {
    println('>> Sandbox ' + p.port + ' ja esta rodando');
  }
}
"@
    Invoke-Shell 'sandboxes' $js | Out-Null
    foreach ($p in $list) { if (-not (Wait-Port $p 90)) { Die "Instancia $p nao subiu. Log: $SbDir\$p\sandboxdata\error.log" } }
    Ok "$($list.Count) instancias no ar"
}

# ---------------------------------------------------------------- clusters
# Garante um InnoDB Cluster: cria (ou cria como replica do ClusterSet), faz
# reboot se estiver em outage completo, adiciona/rejoin dos membros.
function Set-GrCluster([string]$Name, [int[]]$ClusterPorts, [bool]$Replica) {
    Step "InnoDB Cluster '$Name' ($($ClusterPorts -join ', '))$(if ($Replica) { ' - replica do ClusterSet' })"
    $others = @($ClusterPorts | Select-Object -Skip 1)
    $prim   = Get-PrimaryCluster
    $js = @"
var name    = $(J $Name);
var seed    = $($ClusterPorts[0]);
var others  = $(J $others);
var replica = $(if ($Replica) { 'true' } else { 'false' });
var primPorts = $(J (Get-ClusterPorts $prim));

function hasMetadata() {
  var r = session.runSql("SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = 'mysql_innodb_cluster_metadata'").fetchOne();
  return r[0] > 0;
}

shell.connect(cx(seed));
var c = null;
try {
  c = dba.getCluster();
  println('>> Cluster ' + name + ' acessivel');
} catch (e1) {
  if (hasMetadata()) {
    println('>> ' + name + ' fora do ar (' + e1.message + ')');
    println('>> rebootClusterFromCompleteOutage ...');
    c = dba.rebootClusterFromCompleteOutage(name);
  } else if (!replica) {
    println('>> Criando cluster ' + name + ' na porta ' + seed + ' ...');
    c = dba.createCluster(name);
  } else {
    connectAny(primPorts);
    var cs = dba.getClusterSet();
    println('>> Criando replica cluster ' + name + ' na porta ' + seed + ' ...');
    try {
      c = cs.createReplicaCluster(cx(seed), name, {recoveryMethod: 'incremental'});
    } catch (e2) {
      println('>> incremental falhou (' + e2.message + '), tentando clone ...');
      c = cs.createReplicaCluster(cx(seed), name, {recoveryMethod: 'clone'});
    }
  }
}

ensureMembers(c, others);

if (!replica) {
  try {
    var rs = c.listRouters().routers;
    for (var k in rs) {
      if (String(k).split('::')[1] == 'brabo_router') {
        c.removeRouterMetadata(k);
        println('>> metadata do router da v1 removida: ' + k);
      }
    }
  } catch (e3) {}
}
println('');
println(c.status());
"@
    Invoke-Shell "cluster-$Name" $js | Out-Null
    Ok "Cluster '$Name' configurado"
}

function Set-ClusterSet {
    $prim = Get-PrimaryCluster
    Step "ClusterSet '$ClusterSetName' (primario: $prim)"
    $js = @"
var csName    = $(J $ClusterSetName);
var canCreate = $(if ($prim -eq $ClusterName) { 'true' } else { 'false' });
var primPorts = $(J (Get-ClusterPorts $prim));
connectAny(primPorts);
try {
  dba.getClusterSet();
  println('>> ClusterSet acessivel');
} catch (e) {
  if (!canCreate) { throw e; }
  println('>> Criando ClusterSet ' + csName + ' ...');
  dba.getCluster().createClusterSet(csName);
}
"@
    Invoke-Shell 'clusterset' $js | Out-Null
    Ok 'ClusterSet ok'
}

# Religa replicacao de clusters que ficaram fora (apos Stop/Start ou Failover)
function Repair-ClusterSet {
    Step 'Checando saude do ClusterSet'
    $js = @"
var names = $(J @($ClusterName, $DrClusterName));
connectAny($(J (Get-ActivePorts)));
var cs = dba.getClusterSet();
var st = cs.status();
var prim = st.primaryCluster;
for (var i = 0; i < names.length; i++) {
  var n = names[i];
  if (n == prim || !st.clusters[n]) continue;
  var g = st.clusters[n].globalStatus;
  if (g != 'OK') {
    println('>> ' + n + ' globalStatus=' + g + ' -> rejoinCluster ...');
    try { cs.rejoinCluster(n); } catch (e) { println('>> rejoinCluster ' + n + ': ' + e.message); }
  } else {
    println('>> ' + n + ' replicando OK');
  }
}
println('');
println(cs.status());
println('PRIMARY_CLUSTER=' + cs.status().primaryCluster);
"@
    $r = Invoke-Shell 'repair' $js
    $m = [regex]::Match($r.Output, 'PRIMARY_CLUSTER=(\S+)')
    if ($m.Success) { $script:State.PrimaryCluster = $m.Groups[1].Value }
    Ok "ClusterSet saudavel - primario: $($script:State.PrimaryCluster)"
}

function Set-Topology {
    if ($Topology -eq 'Cluster') {
        Set-GrCluster $ClusterName $Ports $false
        $script:State.PrimaryCluster = $ClusterName
        Save-State
        return
    }
    $prim = Get-PrimaryCluster
    if ($prim -eq $DrClusterName) {
        Set-GrCluster $DrClusterName $DrPorts $true
        Set-ClusterSet
        Set-GrCluster $ClusterName $Ports $false
    } else {
        Set-GrCluster $ClusterName $Ports $false
        Set-ClusterSet
        Set-GrCluster $DrClusterName $DrPorts $true
    }
    Repair-ClusterSet
    Save-State
}

# ---------------------------------------------------------------- routers
function Get-RouterPorts([string]$conf) {
    $r = @{ rw = 0; ro = 0; xrw = 0; xro = 0; split = 0 }
    $sec = ''
    foreach ($line in (Get-Content $conf)) {
        if ($line -match '^\s*\[routing:([^\]]+)\]') { $sec = $matches[1]; continue }
        if ($line -match '^\s*\[') { $sec = ''; continue }
        if ($sec -and $line -match '^\s*bind_port\s*=\s*(\d+)') {
            $p = [int]$matches[1]
            if     ($sec -match 'x_rw$')     { $r.xrw = $p }
            elseif ($sec -match 'x_ro$')     { $r.xro = $p }
            elseif ($sec -match 'rw_split$') { $r.split = $p }
            elseif ($sec -match '_rw$')      { $r.rw = $p }
            elseif ($sec -match '_ro$')      { $r.ro = $p }
        }
    }
    if (-not $r.rw -or -not $r.ro) { Die "Nao achei as portas RW/RO em $conf" }
    return $r
}

function Set-RouterBasePort([string]$conf, [int]$base) {
    $off = $base - 6446
    $new = foreach ($l in (Get-Content $conf)) {
        if ($l -match '^(\s*bind_port\s*=\s*)(\d+)\s*$') {
            $p = [int]$matches[2]
            if ($p -ge 6446 -and $p -le 6450) { $matches[1] + ($p + $off) } else { $l }
        } else { $l }
    }
    Set-Content -Path $conf -Value $new -Encoding ASCII
}

function Get-RouterProc($r) {
    $f = Join-Path $r.Dir 'router.pid'
    if (-not (Test-Path $f)) { return $null }
    try {
        $id = [int]((Get-Content $f -Raw).Trim())
        $p = Get-Process -Id $id -ErrorAction Stop
        if ($p.ProcessName -eq 'mysqlrouter') { return $p }
    } catch {}
    return $null
}

function Stop-OneRouter($r) {
    $p = Get-RouterProc $r
    if ($p) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 500 }
    Remove-Item (Join-Path $r.Dir 'router.pid') -Force -ErrorAction SilentlyContinue
}

function Stop-AllRouters {
    foreach ($r in $Routers) { Stop-OneRouter $r }
    $left = @(Get-Process -Name mysqlrouter -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($BinDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    })
    foreach ($p in $left) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    Remove-Item $LegacyPid -Force -ErrorAction SilentlyContinue
}

function Clear-LegacyRouter {
    if (Test-Path (Join-Path $LegacyRtDir 'mysqlrouter.conf')) {
        Step 'Migrando o Router da v1 (pasta router) para router_a'
        Stop-AllRouters
        Remove-Item $LegacyRtDir -Recurse -Force -ErrorAction SilentlyContinue
        $script:State.RouterAScope = ''
        Ok 'Router antigo removido (novo bootstrap feito adiante)'
    }
}

function Start-OneRouter($r) {
    $conf = Join-Path $r.Dir 'mysqlrouter.conf'
    $boot = -not (Test-Path $conf)
    if (-not $boot -and $r.Id -eq 'a' -and $script:State.RouterAScope -ne $Topology) {
        Info "$($r.Name) foi configurado para '$($script:State.RouterAScope)' -> refazendo bootstrap para $Topology"
        $boot = $true
    }
    if ($boot) {
        Stop-OneRouter $r
        if (Test-Path $r.Dir) { Remove-Item $r.Dir -Recurse -Force }
        Info "Bootstrap do $($r.Name) (base $($r.Base)) ..."
        $baseArgs = @(
            '--bootstrap', "root:$RootPassword@127.0.0.1:$($Ports[0])",
            '--directory', $r.Dir,
            '--name', $r.Name,
            '--conf-bind-address', '127.0.0.1',
            '--disable-rest',
            '--force')
        if ($r.Base -eq 6446) {
            $res = Invoke-Timed -Exe $script:RouterExe -TimeoutSec 240 -StdIn $RootPassword -Arguments $baseArgs
        } else {
            $res = Invoke-Timed -Exe $script:RouterExe -TimeoutSec 240 -StdIn $RootPassword -Arguments ($baseArgs + @('--conf-base-port', "$($r.Base)"))
            if ($res.Code -ne 0 -and $res.Output -match 'conf-base-port') {
                Warn '--conf-base-port nao aceito nesta versao; bootstrap padrao + ajuste das portas no conf'
                if (Test-Path $r.Dir) { Remove-Item $r.Dir -Recurse -Force }
                $res = Invoke-Timed -Exe $script:RouterExe -TimeoutSec 240 -StdIn $RootPassword -Arguments $baseArgs
                if ($res.Code -eq 0 -and (Test-Path $conf)) { Set-RouterBasePort $conf $r.Base }
            }
        }
        if ($res.Code -ne 0 -or -not (Test-Path $conf)) { Die "Bootstrap do $($r.Name) falhou (exit $($res.Code))." }
        if ($r.Id -eq 'a') { $script:State.RouterAScope = $Topology; Save-State }
        Ok "Bootstrap do $($r.Name) concluido"
    }

    $pt = Get-RouterPorts $conf
    if ((Get-RouterProc $r) -and (Test-Port $pt.rw)) { Ok "$($r.Name) ja esta rodando (RW $($pt.rw) / RO $($pt.ro))"; return }
    $p = Start-Process -FilePath $script:RouterExe -ArgumentList @('-c', "`"$conf`"") -WindowStyle Hidden -PassThru
    Set-Content -Path (Join-Path $r.Dir 'router.pid') -Value $p.Id -Encoding ASCII
    if (-not (Wait-Port $pt.rw 40)) { Die "$($r.Name) nao abriu a $($pt.rw). Log: $($r.Dir)\log\mysqlrouter.log" }
    Ok "$($r.Name) rodando (PID $($p.Id)) - RW $($pt.rw) / RO $($pt.ro)"
}

function Start-Routers {
    Step 'MySQL Router'
    foreach ($r in (Get-ActiveRouters)) { Start-OneRouter $r }
}

# ---------------------------------------------------------------- validacao
function Get-RouterEndpoints {
    $eps = @()
    foreach ($r in (Get-ActiveRouters)) {
        $conf = Join-Path $r.Dir 'mysqlrouter.conf'
        if (Test-Path $conf) {
            $pt = Get-RouterPorts $conf
            $eps += @{ label = $r.Name; rw = $pt.rw; ro = $pt.ro; xrw = $pt.xrw; xro = $pt.xro; split = $pt.split }
        }
    }
    return ,$eps
}

function Test-Lab([switch]$SkipReplication) {
    Step 'Validando roteamento pelo(s) Router(s)'
    $eps = Get-RouterEndpoints
    if ($eps.Count -eq 0) { Warn 'Nenhum Router configurado para validar.'; return }
    $repl = @()
    if ($Topology -eq 'ClusterSet' -and -not $SkipReplication) {
        $repl = Get-ClusterPorts (Get-OtherCluster (Get-PrimaryCluster))
    }
    $js = @"
var eps  = $(J $eps);
var repl = $(J $repl);
function q(port, label) {
  shell.connect(cx(port));
  var r = session.runSql('SELECT @@port, @@super_read_only').fetchOne();
  println('>> ' + label + ' (porta ' + port + ') -> membro ' + r[0] + '  super_read_only=' + r[1]);
  session.close();
}
for (var i = 0; i < eps.length; i++) {
  q(eps[i].rw, eps[i].label + ' RW');
  q(eps[i].ro, eps[i].label + ' RO');
}
if (repl.length > 0) {
  shell.connect(cx(eps[0].rw));
  session.runSql('CREATE DATABASE IF NOT EXISTS brabo_lab');
  session.runSql('CREATE TABLE IF NOT EXISTS brabo_lab.ping (id INT AUTO_INCREMENT PRIMARY KEY, marca VARCHAR(40) NOT NULL, criado DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6))');
  var marca = 'brabo-' + new Date().getTime();
  session.runSql('INSERT INTO brabo_lab.ping (marca) VALUES (?)', [marca]);
  session.close();
  var p  = connectAny(repl);
  var t0 = new Date().getTime();
  var ok = false;
  for (var k = 0; k < 40 && !ok; k++) {
    try { ok = session.runSql('SELECT COUNT(*) FROM brabo_lab.ping WHERE marca = ?', [marca]).fetchOne()[0] > 0; } catch (e) {}
    if (!ok) { session.runSql('DO SLEEP(0.5)'); }
  }
  if (!ok) { throw new Error('a linha gravada no primario nao chegou no cluster replica em 20s'); }
  println('>> Replicacao entre clusters OK: linha gravada via ' + eps[0].label + ' chegou na porta ' + p + ' em ' + (new Date().getTime() - t0) + ' ms');
}
"@
    Invoke-Shell 'validate' $js | Out-Null
    if ($repl.Count) { Ok 'Roteamento RW/RO e replicacao A <-> B funcionando' } else { Ok 'Roteamento RW/RO funcionando' }
}

function Show-Memory {
    $procs = @(Get-Process -Name mysqld, mysqlrouter -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($BinDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    })
    if ($procs.Count) {
        $mb = [math]::Round((($procs | Measure-Object WorkingSet64 -Sum).Sum) / 1MB)
        Info "Processos do lab: $($procs.Count)  |  RAM em uso: $mb MB"
    } else { Info 'Nenhum processo do lab rodando.' }
}

function Show-Summary {
    $eps = Get-RouterEndpoints
    Write-Host ''
    Write-Host '==================================================================' -ForegroundColor Green
    if ($Topology -eq 'ClusterSet') {
        Write-Host '  INNODB CLUSTERSET NO AR  -  by DBA BRABO' -ForegroundColor Green
    } else {
        Write-Host '  INNODB CLUSTER NO AR  -  by DBA BRABO' -ForegroundColor Green
    }
    Write-Host '==================================================================' -ForegroundColor Green
    if ($Topology -eq 'ClusterSet') {
        $prim = Get-PrimaryCluster
        Info "ClusterSet .....: $ClusterSetName   (cluster PRIMARIO: $prim)"
        Info "Site A .........: $ClusterName  (membros $($Ports -join ', '))"
        Info "Site B .........: $DrClusterName  (membros $($DrPorts -join ', '))"
    } else {
        Info "Cluster ........: $ClusterName  (membros $($Ports -join ', '))"
    }
    foreach ($e in $eps) {
        Info ("{0,-16} RW {1} / RO {2}   X RW {3} / X RO {4}   RW-split {5}" -f ($e.label + ' :'), $e.rw, $e.ro, $e.xrw, $e.xro, $e.split)
    }
    Info 'Usuario ........: root  (senha = -RootPassword; padrao Brabo2026Lab)'
    Info "Conectar .......: mysqlsh root@127.0.0.1:$($eps[0].rw)   (terminal novo: mysqlsh ja no PATH)"
    Info "Pasta do lab ...: $BaseDir"
    Show-Memory
    Write-Host ''
    Info 'Comandos:  -Action Status | Stop | Start | Remove [-Purge]'
    if ($Topology -eq 'ClusterSet') {
        Info '           -Action Switchover  (troca controlada do cluster primario)'
        Info '           -Action Failover    (simula perda total do site primario)'
    } else {
        Info '           -Topology ClusterSet  (transforma este lab em ClusterSet)'
    }
    Write-Host ''
}

# ---------------------------------------------------------------- acoes
function Stop-Lab {
    Step 'Parando o lab'
    Stop-AllRouters
    Ok 'Router(s) parado(s)'
    if (-not $script:MysqlshExe) { return }
    if ($Topology -eq 'ClusterSet') {
        $prim  = Get-PrimaryCluster
        $order = @(Get-Reversed (Get-ClusterPorts (Get-OtherCluster $prim))) + @(Get-Reversed (Get-ClusterPorts $prim))
    } else {
        $order = @(Get-Reversed $Ports)
    }
    $order = @($order | Where-Object { Test-Path (Join-Path $SbDir $_) })
    if (-not $order.Count) { return }
    $js = @"
var ports = $(J $order);
for (var i = 0; i < ports.length; i++) {
  try { dba.stopSandboxInstance(ports[i], {password: pwd, sandboxDir: dir}); println('>> ' + ports[i] + ' parada'); }
  catch (e) {
    println('>> stop ' + ports[i] + ': ' + e.message);
    try { dba.killSandboxInstance(ports[i], {sandboxDir: dir}); println('>> ' + ports[i] + ' finalizada (kill)'); } catch (e2) {}
  }
}
"@
    Invoke-Shell 'stop' $js | Out-Null
    Ok 'Instancias paradas - RAM liberada'
}

function Show-Status {
    Step "Status ($Topology)"
    $active = Get-ActivePorts
    $up = @($active | Where-Object { Test-Port $_ })
    Info "Instancias no ar: $(if ($up.Count) { $up -join ', ' } else { 'nenhuma' })"
    foreach ($e in (Get-RouterEndpoints)) {
        Info "$($e.label): $(if (Test-Port $e.rw) { 'no ar' } else { 'parado' }) (RW $($e.rw))"
    }
    if ($Topology -eq 'ClusterSet') { Info "Cluster primario (ultimo conhecido): $(Get-PrimaryCluster)" }
    Show-Memory
    if ($up.Count -eq 0) { return }
    $isCs = $(if ($Topology -eq 'ClusterSet') { 'true' } else { 'false' })
    $js = @"
connectAny($(J $up));
if ($isCs) {
  try {
    var cs = dba.getClusterSet();
    println(cs.status({extended: 1}));
    println(cs.listRouters());
  } catch (e) {
    println('>> ClusterSet indisponivel: ' + e.message);
    try { println(dba.getCluster().status()); } catch (e2) {}
    println('>> Rode: -Action Start');
  }
} else {
  try { println(dba.getCluster().status()); }
  catch (e) { println('>> Cluster indisponivel: ' + e.message); println('>> Rode: -Action Start'); }
}
"@
    Invoke-Shell 'status' $js | Out-Null
}

function Remove-Lab {
    if (-not $Force) {
        $ans = Read-Host "Isso apaga sandboxes e routers em $BaseDir$(if ($Purge) { ' e TODOS os binarios' }). Digite SIM para confirmar"
        if ($ans -ne 'SIM') { Info 'Cancelado.'; return }
    }
    Stop-Lab
    $all = @(@($Ports + $DrPorts) | Select-Object -Unique | Where-Object { Test-Path (Join-Path $SbDir $_) })
    if ($script:MysqlshExe -and $all.Count) {
        $js = @"
var ports = $(J $all);
for (var i = 0; i < ports.length; i++) {
  try { dba.deleteSandboxInstance(ports[i], {sandboxDir: dir}); println('>> sandbox ' + ports[i] + ' apagada'); }
  catch (e) { println('>> ' + ports[i] + ': ' + e.message); }
}
"@
        Invoke-Shell 'delete' $js | Out-Null
    }
    foreach ($r in $Routers) { Remove-Item $r.Dir -Recurse -Force -ErrorAction SilentlyContinue }
    Remove-Item $LegacyRtDir, $SbDir, $TmpDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item $StateFile, $LegacyPid -Force -ErrorAction SilentlyContinue
    if ($Purge) {
        Set-UserPath -RemoveOnly
        Set-Location $env:TEMP
        try { Stop-Transcript | Out-Null } catch {}
        Remove-Item $BaseDir -Recurse -Force -ErrorAction SilentlyContinue
        Ok "Tudo removido ($BaseDir)"
    } else { Ok 'Sandboxes e routers removidos (binarios mantidos para reinstalar rapido)' }
}

function Invoke-Switchover {
    $prim   = Get-PrimaryCluster
    $target = Get-OtherCluster $prim
    Step "Switchover controlado: '$prim' -> '$target'"
    $js = @"
var target = $(J $target);
connectAny($(J (Get-ClusterPorts $target)));
var cs = dba.getClusterSet();
cs.setPrimaryCluster(target);
println('');
println(cs.status());
"@
    Invoke-Shell 'switchover' $js | Out-Null
    $script:State.PrimaryCluster = $target
    Save-State
    Ok "Cluster primario agora e '$target'"
    Start-Sleep -Seconds 3
    Test-Lab
    Info "Os Routers seguem o primario sozinhos: a RW agora cai nas portas $((Get-ClusterPorts $target) -join ', ')."
    Info 'Para voltar: rode -Action Switchover de novo.'
}

function Invoke-Failover {
    $prim   = Get-PrimaryCluster
    $target = Get-OtherCluster $prim
    $lost   = Get-ClusterPorts $prim
    if (-not $Force) {
        $ans = Read-Host "Isso DERRUBA as instancias de '$prim' ($($lost -join ', ')) e promove '$target' na forca. Digite SIM para confirmar"
        if ($ans -ne 'SIM') { Info 'Cancelado.'; return }
    }
    Step "Simulando perda total do site primario '$prim'"
    $js = @"
var ports = $(J $lost);
for (var i = 0; i < ports.length; i++) {
  try { dba.killSandboxInstance(ports[i], {sandboxDir: dir}); println('>> ' + ports[i] + ' derrubada (kill)'); }
  catch (e) { println('>> kill ' + ports[i] + ': ' + e.message); }
}
"@
    Invoke-Shell 'failover-kill' $js | Out-Null
    Start-Sleep -Seconds 2

    Step "forcePrimaryCluster('$target')"
    $js = @"
var target = $(J $target);
connectAny($(J (Get-ClusterPorts $target)));
var cs = dba.getClusterSet();
cs.forcePrimaryCluster(target);
println('');
println(cs.status());
"@
    Invoke-Shell 'failover-force' $js | Out-Null
    $script:State.PrimaryCluster = $target
    Save-State
    Ok "'$target' promovido a primario"
    Start-Sleep -Seconds 5
    Test-Lab -SkipReplication
    Write-Host ''
    Info "Site '$prim' esta FORA e ficou INVALIDATED no ClusterSet."
    Info 'Para trazer o site antigo de volta como replica:  .\brabo-innodb-cluster.ps1 -Action Start'
    Info '(sobe as instancias, faz reboot do cluster antigo e rejoinCluster no ClusterSet)'
}

# ---------------------------------------------------------------- main
Show-Banner
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$log = Join-Path $LogDir ("{0}-{1:yyyyMMdd-HHmmss}.log" -f $Action.ToLower(), (Get-Date))
try { Start-Transcript -Path $log -Force | Out-Null } catch {}
$exit = 0
try {
    # ---- resolve a topologia (parametro x lab ja instalado)
    $script:State = Get-State
    if (-not $script:State.Topology -and (Test-Path (Join-Path $SbDir $Ports[0]))) { $script:State.Topology = 'Cluster' }
    if ($Action -eq 'Install') {
        if (-not $Topology) {
            if ($script:State.Topology) { $Topology = $script:State.Topology } else { $Topology = 'Cluster' }
        }
        if ($script:State.Topology -eq 'ClusterSet' -and $Topology -eq 'Cluster') {
            Die 'O lab instalado e ClusterSet. Para voltar a Cluster simples: -Action Remove e depois Install.'
        }
        if ($script:State.Topology -eq 'Cluster' -and $Topology -eq 'ClusterSet') {
            Info "Lab atual e Cluster: sera transformado em ClusterSet sem recriar o site A."
        }
    } else {
        if ($Topology -and $script:State.Topology -and $Topology -ne $script:State.Topology) {
            Warn "Ignorando -Topology ${Topology}: o lab instalado e $($script:State.Topology)."
        }
        $Topology = $script:State.Topology
        if (-not $Topology) {
            if ($Action -ne 'Remove') { Die "Nenhum lab instalado em $BaseDir. Rode primeiro: -Action Install" }
            $Topology = 'ClusterSet'
        }
    }
    if (($Action -eq 'Switchover' -or $Action -eq 'Failover') -and $Topology -ne 'ClusterSet') {
        Die "-Action $Action so existe na topologia ClusterSet. Rode: -Topology ClusterSet"
    }

    switch ($Action) {
        'Install' {
            Test-Prereqs $true
            Install-VCRedist
            Initialize-Binaries $true
            Set-UserPath
            Clear-LegacyRouter
            Update-SandboxConfig
            Start-Sandboxes (Get-ActivePorts)
            Set-Topology
            Start-Routers
            Test-Lab
            Show-Summary
        }
        'Start' {
            Test-Prereqs $false
            Initialize-Binaries $false
            Clear-LegacyRouter
            Update-SandboxConfig
            Start-Sandboxes (Get-ActivePorts)
            Set-Topology
            Start-Routers
            Test-Lab
            Show-Summary
        }
        'Stop'       { Initialize-Binaries $false; Stop-Lab; Show-Memory }
        'Status'     { Initialize-Binaries $false; Show-Status }
        'Switchover' { Initialize-Binaries $false; Invoke-Switchover }
        'Failover'   { Initialize-Binaries $false; Invoke-Failover }
        'Remove' {
            try { Initialize-Binaries $false } catch { Warn 'Binarios nao encontrados; removendo so as pastas.' }
            Remove-Lab
        }
    }
} catch {
    Write-Host ''
    Write-Host ("    " + $_.Exception.Message) -ForegroundColor Red
    Write-Host "    Log completo: $log" -ForegroundColor Red
    Write-Host '    Corrija e rode de novo: o script continua de onde parou.' -ForegroundColor Red
    $exit = 1
} finally {
    try { Stop-Transcript | Out-Null } catch {}
}
exit $exit