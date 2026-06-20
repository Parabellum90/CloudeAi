<#
.SYNOPSIS
    Remediation Toolkit  -  Console unificata per task di manutenzione endpoint.
.DESCRIPTION
    Menu interattivo che raggruppa 8 tool di remediation.
    Eseguire come Administrator: le azioni di sistema vengono svolte con
    privilegi elevati, ma le operazioni sul profilo puntano sempre
    all'utente interattivo loggato (non all'account admin).

    Tool 8  -  Ottimizzazione Memoria & BCD:
      * fsutil behavior set memoryusage 2
      * bcdedit /set increaseuserva <RAM_GB*512>  (auto-rilevamento RAM)
      * bcdedit /set disabledynamictick yes
      Backup BCD automatico prima di ogni modifica; rollback via voce menu.

.PARAMETER NoPause
    Sopprime i prompt "Premi un tasto"  -  utile per esecuzione unattended/batch.
.PARAMETER Tool
    Avvia direttamente un tool (1-8) saltando il menu interattivo.
.EXAMPLE
    .\Remediation A2A.ps1
    .\Remediation A2A.ps1 -NoPause -Tool 8
.NOTES
    Autore   : IT Automation  -  A2A Group
    Versione : 2.4
    Requires : PowerShell 5.1+, RunAsAdministrator
#>

#Requires -Version 5.1
#Requires -RunAsAdministrator

[CmdletBinding()]
param(
    [switch]$NoPause,
    [ValidateRange(1,8)]
    [int]$Tool = 0
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'

# ════════════════════════════════════════════════════════════════════════════
#  CORE  -  CONFIGURAZIONE GLOBALE
# ════════════════════════════════════════════════════════════════════════════

$Script:Cfg = @{
    LogDir        = 'C:\Temp\Remediation'
    Timestamp     = Get-Date -Format 'yyyyMMdd_HHmmss'
    DownloadDir   = 'C:\Temp\SWInstall'
    DownloadRetry = 3
    RetryDelaySec = 8
    TlsFlags      = [Net.SecurityProtocolType]::Tls12
    NoPause       = $NoPause.IsPresent
}
$Script:Cfg.LogFile = Join-Path $Script:Cfg.LogDir "Remediation_$($Script:Cfg.Timestamp).log"
$Script:Cfg.JsonLog = Join-Path $Script:Cfg.LogDir "Remediation_$($Script:Cfg.Timestamp).json"

$Script:JsonEntries = [System.Collections.Generic.List[hashtable]]::new()

# Costanti di logging a scope script: evitano di ricostruire le hashtable ad ogni chiamata Write-Log
$Script:LogIcons  = @{ OK='[OK]'; ACT='[>>]'; ERR='[!!]'; WARN='[/!\]'; INFO='[--]'; HEAD='[==]'; SKIP='[ ]'; STEP='[->]' }
$Script:LogColors = @{ OK='Green'; ACT='Yellow'; ERR='Red'; WARN='DarkYellow'; INFO='Gray'; HEAD='Cyan'; SKIP='DarkGray'; STEP='Magenta' }

# ════════════════════════════════════════════════════════════════════════════
#  CORE  -  UTENTE LOGGATO (admin-safe)
# ════════════════════════════════════════════════════════════════════════════

function Get-LoggedUser {
    if ($Script:Cfg.ContainsKey('CachedUser') -and $Script:Cfg.CachedUser) { return $Script:Cfg.CachedUser }
    $user = $null; $domain = $null

    try {
        $exp = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA Stop | Select-Object -First 1
        if ($exp) {
            $o = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA Stop
            if ($o.ReturnValue -eq 0) { $user = $o.User; $domain = $o.Domain }
        }
    } catch {}

    if (-not $user) {
        try {
            $wu = (Get-CimInstance Win32_ComputerSystem -EA Stop).UserName
            if ($wu -and $wu -match '\\') { $domain,$user = $wu -split '\\',2 }
        } catch {}
    }

    if (-not $user) {
        try {
            $qr = (query user 2>$null) -split "`n" |
                  Where-Object { $_ -notmatch 'USERNAME' -and $_ -match '\S' } |
                  Select-Object -First 1
            if ($qr) { $user = ($qr -replace '^\s*>?\s*') -replace '\s.*' }
        } catch {}
    }

    if (-not $user) { $user = $env:USERNAME }

    try {
        $nt   = if ($domain) { "$domain\$user" } else { $user }
        $sid  = ([Security.Principal.NTAccount]$nt).Translate([Security.Principal.SecurityIdentifier]).Value
        $prof = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" `
                 -Name ProfileImagePath -EA Stop).ProfileImagePath
    } catch {
        $prof = "C:\Users\$user"
        if (-not (Test-Path $prof)) { $prof = Split-Path $env:APPDATA -Parent }
    }

    $result = [PSCustomObject]@{
        User         = $user
        Domain       = $domain
        Profile      = $prof
        AppData      = Join-Path $prof 'AppData\Roaming'
        LocalAppData = Join-Path $prof 'AppData\Local'
    }
    $Script:Cfg['CachedUser'] = $result
    return $result
}

# ════════════════════════════════════════════════════════════════════════════
#  CORE  -  LOGGING & UI
# ════════════════════════════════════════════════════════════════════════════

function Initialize-Environment {
    foreach ($d in @($Script:Cfg.LogDir, $Script:Cfg.DownloadDir)) {
        if (-not (Test-Path $d)) { New-Item -Path $d -ItemType Directory -Force | Out-Null }
    }
    try { Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force } catch {}
    try {
        [Net.ServicePointManager]::SecurityProtocol = $Script:Cfg.TlsFlags -bor [Net.SecurityProtocolType]::Tls13
    } catch {
        try { [Net.ServicePointManager]::SecurityProtocol = $Script:Cfg.TlsFlags } catch {}
    }
}

function Write-Log {
    param(
        [string]$Msg,
        [ValidateSet('OK','ACT','ERR','WARN','INFO','HEAD','SKIP','STEP')]
        [string]$Level = 'INFO',
        [string]$Tool  = ''
    )
    $ts   = Get-Date -Format 'HH:mm:ss'
    $line = "  [$ts] $($Script:LogIcons[$Level])  $Msg"

    Write-Host $line -ForegroundColor $Script:LogColors[$Level]

    try { Add-Content -Path $Script:Cfg.LogFile -Value $line -Encoding UTF8 } catch {}

    $Script:JsonEntries.Add(@{
        timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        level     = $Level
        tool      = $Tool
        message   = $Msg
    })
}

function Write-JsonLog {
    try {
        $Script:JsonEntries | ConvertTo-Json -Depth 3 |
            Set-Content -Path $Script:Cfg.JsonLog -Encoding UTF8 -Force
    } catch {}
}

function Write-Section {
    param([string]$Title, [string]$Color = 'Cyan')
    Write-Host "`n  $('-' * 64)`n  >  $Title`n  $('-' * 64)" -ForegroundColor $Color
}

function Write-Banner {
    param([string]$Title, [string]$Sub = '')
    Clear-Host
    $pad = $Title.PadRight(58)
    Write-Host ''
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host "  |  $pad|" -ForegroundColor Cyan
    if ($Sub) { Write-Host ("  |  " + $Sub.PadRight(58) + "|") -ForegroundColor DarkCyan }
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host ''
}

function Pause-AndReturn {
    if (-not $Script:Cfg.NoPause) {
        Write-Host ''
        Write-Host '  Premi un tasto per tornare al menu...' -ForegroundColor DarkGray
        $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
    }
    Write-JsonLog
}

function Format-Bytes {
    param([long]$B)
    if ($B -ge 1GB) { return '{0:N2} GB' -f ($B / 1GB) }
    if ($B -ge 1MB) { return '{0:N2} MB' -f ($B / 1MB) }
    if ($B -ge 1KB) { return '{0:N2} KB' -f ($B / 1KB) }
    return "$B B"
}

# Accesso sicuro a proprieta' assenti (registry/CIM) sotto StrictMode.
function Get-Prop {
    param($Obj, [string]$Name, $Default = $null)
    if ($null -ne $Obj -and $Obj.PSObject.Properties[$Name]) { return $Obj.$Name }
    return $Default
}

function Assert-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    if (-not $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Log 'Richiesti privilegi Administrator. Riavvia come Admin.' ERR
        return $false
    }
    return $true
}

# ════════════════════════════════════════════════════════════════════════════
#  CORE  -  DOWNLOAD HARDENED
# ════════════════════════════════════════════════════════════════════════════

function Invoke-Download {
    param(
        [string]$Name,
        [string]$Url,
        [string]$Dest,
        [int]   $Retries     = $Script:Cfg.DownloadRetry,
        [int]   $DelayBase   = $Script:Cfg.RetryDelaySec,
        [string]$ExpectedHash = '',
        [string]$ToolName    = ''
    )

    if ($WhatIfPreference) {
        Write-Log "[WhatIf] Download: $Url -> $Dest" SKIP $ToolName
        return $true
    }

    for ($attempt = 1; $attempt -le $Retries; $attempt++) {
        Write-Log "Download [$Name]  -  tentativo $attempt/$Retries" ACT $ToolName
        Write-Log "URL: $Url" INFO $ToolName
        try {
            $req = [System.Net.HttpWebRequest]::Create($Url)
            $req.UserAgent         = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
            $req.Accept            = 'application/octet-stream,*/*'
            $req.Timeout           = 30000
            $req.ReadWriteTimeout  = 120000
            $req.AllowAutoRedirect = $true
            $resp = $null; $rs = $null; $fs = $null
            try {
                $resp = $req.GetResponse()
                $rs   = $resp.GetResponseStream()
                $fs   = [System.IO.File]::Create($Dest)
                $rs.CopyTo($fs, 81920)
            } finally {
                if ($fs)   { $fs.Dispose() }
                if ($rs)   { $rs.Dispose() }
                if ($resp) { $resp.Dispose() }
            }

            if (-not (Test-Path $Dest) -or (Get-Item $Dest -EA Stop).Length -lt 1024) {
                throw "File assente o troppo piccolo (possibile errore HTTP)."
            }

            Write-Log "Download OK  -  $([Math]::Round((Get-Item $Dest).Length / 1MB, 2)) MB -> $Dest" OK $ToolName

            if ($ExpectedHash) {
                $actual = (Get-FileHash -Path $Dest -Algorithm SHA256).Hash
                if ($actual -ine $ExpectedHash) {
                    throw "Hash SHA256 non corrispondente! Atteso: $ExpectedHash  Ottenuto: $actual"
                }
                Write-Log "Hash SHA256 verificato." OK $ToolName
            } else {
                Write-Log "Nessun hash SHA256 atteso: integrita' affidata alla sola firma Authenticode." WARN $ToolName
            }

            try {
                $sig = Get-AuthenticodeSignature -FilePath $Dest -EA Stop
                switch ($sig.Status) {
                    'Valid'     { Write-Log "Firma digitale valida  -  $($sig.SignerCertificate.Subject.Split(',')[0])" OK $ToolName }
                    'NotSigned' { Write-Log "File non firmato digitalmente." WARN $ToolName }
                    default     { Write-Log "Firma digitale: $($sig.Status)  -  $($sig.StatusMessage)" WARN $ToolName }
                }
            } catch { Write-Log "Verifica firma non disponibile: $_" INFO $ToolName }

            return $true

        } catch {
            if (Test-Path $Dest) { Remove-Item $Dest -Force -EA SilentlyContinue }
            Write-Log "Tentativo $attempt fallito: $_" WARN $ToolName
            if ($attempt -lt $Retries) {
                Write-Log "Attendo $($DelayBase * $attempt)s prima del prossimo tentativo..." INFO $ToolName
                Start-Sleep -Seconds ($DelayBase * $attempt)
            }
        }
    }
    Write-Log "Download FALLITO dopo $Retries tentativi: [$Name]" ERR $ToolName
    return $false
}

# ════════════════════════════════════════════════════════════════════════════
#  CORE  -  INSTALL HARDENED
# ════════════════════════════════════════════════════════════════════════════

function Invoke-Install {
    param(
        [string]$Name,
        [string]$InstallerPath,
        [string]$SilentArgs,
        [int]   $TimeoutSec = 600,
        [int]   $Retries    = 2,
        [string]$ToolName   = ''
    )

    if ($WhatIfPreference) {
        Write-Log "[WhatIf] Install: $InstallerPath $SilentArgs" SKIP $ToolName
        return $true
    }

    if (-not (Test-Path $InstallerPath)) {
        Write-Log "File installer non trovato: $InstallerPath" ERR $ToolName
        return $false
    }

    try {
        $sig = Get-AuthenticodeSignature -FilePath $InstallerPath -EA Stop
        if ($sig.Status -notin @('Valid','NotSigned')) {
            Write-Log "Firma non valida ($($sig.Status))  -  installazione bloccata per sicurezza." ERR $ToolName
            return $false
        }
    } catch {}

    for ($attempt = 1; $attempt -le $Retries; $attempt++) {
        Write-Log "Avvio install [$Name]  -  tentativo $attempt/$Retries" STEP $ToolName
        Write-Log "Args: $SilentArgs" INFO $ToolName
        try {
            $proc   = Start-Process -FilePath $InstallerPath -ArgumentList $SilentArgs -PassThru -EA Stop
            $exited = $proc.WaitForExit($TimeoutSec * 1000)
            if (-not $exited) {
                try { $proc.Kill() } catch {}
                Write-Log "Timeout ($TimeoutSec s)  -  processo terminato." WARN $ToolName
                if ($attempt -lt $Retries) { Start-Sleep -Seconds 5; continue }
                return $false
            }
            $code = $proc.ExitCode
            if ($code -in @(3010,1641)) { Write-Log "Install OK [ExitCode: $code]  -  riavvio consigliato" OK $ToolName }
            else                        { Write-Log "Install OK [ExitCode: $code]" OK $ToolName }
            return $true
        } catch {
            Write-Log "Errore avvio installer (tentativo $attempt): $_" WARN $ToolName
            if ($attempt -lt $Retries) { Start-Sleep -Seconds 10 }
        }
    }
    Write-Log "Install FALLITA dopo $Retries tentativi: [$Name]" ERR $ToolName
    return $false
}

# ════════════════════════════════════════════════════════════════════════════
#  CORE  -  RETRY HELPER
# ════════════════════════════════════════════════════════════════════════════

function Invoke-WithRetry {
    param(
        [string]      $Label,
        [scriptblock] $Action,
        [int]         $Retries  = 3,
        [int]         $Delay    = 5,
        [string]      $ToolName = ''
    )
    for ($i = 1; $i -le $Retries; $i++) {
        try {
            & $Action
            Write-Log "OK: $Label" OK $ToolName
            return $true
        } catch {
            if ($i -lt $Retries) {
                Write-Log "Retry $i/$Retries [$Label]: $_" WARN $ToolName
                Start-Sleep -Seconds $Delay
            } else {
                Write-Log "FALLITO [$Label]: $_" ERR $ToolName
                return $false
            }
        }
    }
}

# ════════════════════════════════════════════════════════════════════════════
#  CORE  -  PURGE CARTELLA (cmd del+rd, molto piu veloce di Remove-Item ricorsivo)
#           Ritorna il processo per consentire esecuzione parallela.
# ════════════════════════════════════════════════════════════════════════════

function Start-FolderPurge {
    param([Parameter(Mandatory=$true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $safe = $Path.TrimEnd('\')
    $cmd  = 'pushd "{0}" && del /f /s /q * >nul 2>&1 & for /d %%d in (*) do rd /s /q "%%d" >nul 2>&1 & popd' -f $safe
    return Start-Process -FilePath "$env:ComSpec" -ArgumentList @('/d','/q','/c',$cmd) -WindowStyle Hidden -PassThru
}

# ════════════════════════════════════════════════════════════════════════════
#  TOOL 1  -  TRAVELHUB USB ETHERNET NO SAFE MODE
# ════════════════════════════════════════════════════════════════════════════

function Invoke-TravelHubNoSafeMode {
    Write-Banner 'TOOL 1  -  TravelHub USB Ethernet (NoSafeMode)'
    $tName      = 'TravelHub'
    $networkKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
    Write-Section 'Scansione adapter USB Ethernet'
    Write-Log "Avvio ricerca adapter USB Ethernet su $env:COMPUTERNAME" HEAD $tName

    $count = 0
    Get-ChildItem $networkKey -ErrorAction SilentlyContinue | ForEach-Object {
        $props = Get-ItemProperty -Path $_.PsPath -ErrorAction SilentlyContinue
        $desc  = Get-Prop $props 'DriverDesc'
        if ($desc -and $desc -like '*USB*' -and $desc -like '*Ethernet*') {
            Write-Log "Adapter trovato: $desc" STEP $tName
            Invoke-WithRetry -Label "Configura: $desc" -ToolName $tName -Action {
                Set-ItemProperty -Path $_.PsPath -Name 'IdlePowerSaving' -Value 0 -Type DWord -Force -EA Stop
                Set-ItemProperty -Path $_.PsPath -Name 'SelectiveSuspend' -Value 0 -Type DWord -Force -EA Stop
            }
            $count++
        }
    }

    if ($count -eq 0) { Write-Log 'Nessun adapter USB Ethernet trovato.' WARN $tName }
    else              { Write-Log "Configurati $count adapter USB Ethernet." OK $tName }
    Pause-AndReturn
}

# ════════════════════════════════════════════════════════════════════════════
#  TOOL 2  -  PULIZIA CRONOLOGIA POWERSHELL (utente loggato)
# ════════════════════════════════════════════════════════════════════════════

function Invoke-ClearPSHistory {
    Write-Banner 'TOOL 2  -  Pulizia Cronologia PowerShell'
    $tName = 'PSHistory'
    $u     = Get-LoggedUser
    Write-Log "Utente target: $($u.User)  ->  $($u.Profile)" OK $tName

    $historyFile = Join-Path $u.AppData 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt'
    Write-Section 'Rimozione file di cronologia'
    Write-Log "Path: $historyFile" INFO $tName

    if (Test-Path $historyFile) {
        Invoke-WithRetry -Label 'Elimina ConsoleHost_history.txt' -ToolName $tName -Action {
            Remove-Item $historyFile -Force -EA Stop
        } | Out-Null
    } else {
        Write-Log 'File non trovato  -  nessuna azione.' SKIP $tName
    }
    Pause-AndReturn
}

# ════════════════════════════════════════════════════════════════════════════
#  TOOL 3  -  PULIZIA MENU START & QUICK ACCESS (profilo utente loggato)
# ════════════════════════════════════════════════════════════════════════════

function Invoke-StartMenuCleanup {
    Write-Banner 'TOOL 3  -  Pulizia Menu Start & Quick Access'
    $tName = 'StartMenu'
    $u     = Get-LoggedUser
    Write-Log "Utente target: $($u.User)  ->  $($u.Profile)" OK $tName

    Write-Section 'File Recenti & Jump Lists'
    @(
        @{ P = "$($u.AppData)\Microsoft\Windows\Recent\*";                       L = 'File Recenti' }
        @{ P = "$($u.AppData)\Microsoft\Windows\Recent\AutomaticDestinations\*"; L = 'Jump Lists Auto' }
        @{ P = "$($u.AppData)\Microsoft\Windows\Recent\CustomDestinations\*";    L = 'Jump Lists Custom' }
    ) | ForEach-Object {
        $dir   = $_.P -replace '\\\*$'
        $items = @(Get-ChildItem $dir -Recurse -Force -EA SilentlyContinue)
        if ($items.Count -eq 0) { Write-Log "Skip: $($_.L) (vuota)" SKIP $tName; return }
        $sz = [long]($items | Measure-Object Length -Sum -EA SilentlyContinue).Sum
        Write-Log "$($_.L) -> $($items.Count) elementi ($(Format-Bytes $sz))" ACT $tName
        Invoke-WithRetry -Label $_.L -ToolName $tName -Action {
            Remove-Item $_.P -Recurse -Force -EA SilentlyContinue
        } | Out-Null
    }

    Write-Section 'Cache Miniature Explorer'
    $thumbDir   = "$($u.LocalAppData)\Microsoft\Windows\Explorer"
    $thumbFiles = @(Get-ChildItem $thumbDir -Filter 'thumbcache_*.db' -Force -EA SilentlyContinue)
    if ($thumbFiles.Count -eq 0) {
        Write-Log 'Cache vuota.' SKIP $tName
    } else {
        $sz = [long]($thumbFiles | Measure-Object Length -Sum).Sum
        Write-Log "Stop Explorer  -  $($thumbFiles.Count) file ($(Format-Bytes $sz))" ACT $tName
        try { Stop-Process -Name explorer -Force -EA Stop; Start-Sleep -Milliseconds 800 } catch {}
        $ok = 0; $ko = 0
        foreach ($f in $thumbFiles) {
            try { Remove-Item $f.FullName -Force -EA Stop; $ok++ } catch { $ko++ }
        }
        Write-Log "Thumbcache: rimossi $ok / falliti $ko" $(if ($ko -eq 0) { 'OK' } else { 'WARN' }) $tName
        try { Start-Process explorer.exe } catch {}
    }

    Write-Section 'Quick Access  -  Ripristino Pin Standard'
    $keep = @('Desktop','Downloads','Documents','Pictures') |
            ForEach-Object { [IO.Path]::GetFullPath((Join-Path $u.Profile $_)) }
    try {
        $shell = New-Object -ComObject Shell.Application
        $qa    = $shell.Namespace('shell:::{679f85cb-0220-4080-b29b-5540cc05aab6}')
        $pins  = @($qa.Items() | Where-Object { $_.IsFolder })
        $rem   = 0; $kpt = 0
        foreach ($p in $pins) {
            $pp = [IO.Path]::GetFullPath($p.Path)
            if ($keep | Where-Object { $_ -ieq $pp }) {
                Write-Log "Mantenuto: $($p.Name)" OK $tName; $kpt++
            } else {
                try { $p.InvokeVerb('unpinfromhome'); Write-Log "Unpin: $($p.Name)" STEP $tName; $rem++ }
                catch { Write-Log "Unpin fallito: $($p.Name)" WARN $tName }
            }
        }
        $cur = @($qa.Items() | Where-Object { $_.IsFolder } | ForEach-Object { [IO.Path]::GetFullPath($_.Path) })
        foreach ($f in $keep) {
            if ($cur -notcontains $f -and (Test-Path $f)) {
                try { $shell.Namespace($f).Self.InvokeVerb('pintohome'); Write-Log "Pin aggiunto: $(Split-Path $f -Leaf)" OK $tName }
                catch { Write-Log "Pin non aggiunto: $f" WARN $tName }
            }
        }
        Write-Log "Quick Access  -  Rimossi: $rem  Mantenuti: $kpt" OK $tName
    } catch { Write-Log "Errore Quick Access: $_" ERR $tName }
    Pause-AndReturn
}

# ════════════════════════════════════════════════════════════════════════════
#  TOOL 4  -  ALLINEAMENTO SCCM (sotto-menu espanso)
# ════════════════════════════════════════════════════════════════════════════

$Script:SCCM = @{
    CCMNamespace  = 'root\ccm'
    DCMNamespace  = 'root\ccm\dcm'
    SCCMCache     = 'C:\Windows\ccmcache'
    CCMService    = 'CcmExec'

    GPOPaths = @(
        'C:\Windows\Temp',
        "$env:LOCALAPPDATA\Temp",
        'C:\Windows\System32\GroupPolicy\Machine',
        'C:\Windows\System32\GroupPolicy\User',
        'C:\Windows\SoftwareDistribution\ReportingEvents.log'
    )

    # Fonte: https://learn.microsoft.com/mem/configmgr/develop/reference/core/clients/client-classes/triggerschedule-method
    Actions = [PSCustomObject[]]@(
        [PSCustomObject]@{ Group='Inventory';  Name='Hardware Inventory';                       ID='00000000-0000-0000-0000-000000000001' }
        [PSCustomObject]@{ Group='Inventory';  Name='Software Inventory';                       ID='00000000-0000-0000-0000-000000000002' }
        [PSCustomObject]@{ Group='Inventory';  Name='Discovery Data Collection';                ID='00000000-0000-0000-0000-000000000003' }
        [PSCustomObject]@{ Group='Inventory';  Name='File Collection';                          ID='00000000-0000-0000-0000-000000000010' }
        [PSCustomObject]@{ Group='Inventory';  Name='IDMIF Collection';                         ID='00000000-0000-0000-0000-000000000011' }
        [PSCustomObject]@{ Group='Policy';     Name='Machine Policy Retrieval & Eval';          ID='00000000-0000-0000-0000-000000000021' }
        [PSCustomObject]@{ Group='Policy';     Name='Evaluate Machine Policies';                ID='00000000-0000-0000-0000-000000000022' }
        [PSCustomObject]@{ Group='Policy';     Name='LS Refresh Locations';                     ID='00000000-0000-0000-0000-000000000024' }
        [PSCustomObject]@{ Group='Policy';     Name='User Policy Retrieval';                    ID='00000000-0000-0000-0000-000000000026' }
        [PSCustomObject]@{ Group='Policy';     Name='User Policy Evaluation';                   ID='00000000-0000-0000-0000-000000000027' }
        [PSCustomObject]@{ Group='SoftUpd';    Name='SW Updates Scan';                          ID='00000000-0000-0000-0000-000000000113' }
        [PSCustomObject]@{ Group='SoftUpd';    Name='SW Updates Deployment Eval';               ID='00000000-0000-0000-0000-000000000108' }
        [PSCustomObject]@{ Group='SoftUpd';    Name='SW Updates Assignments Eval';              ID='00000000-0000-0000-0000-000000000109' }
        [PSCustomObject]@{ Group='SoftUpd';    Name='SW Metering Report';                       ID='00000000-0000-0000-0000-000000000031' }
        [PSCustomObject]@{ Group='AppMgmt';    Name='Application Manager Policy';               ID='00000000-0000-0000-0000-000000000122' }
        [PSCustomObject]@{ Group='AppMgmt';    Name='Application Manager User Policy';          ID='00000000-0000-0000-0000-000000000123' }
        [PSCustomObject]@{ Group='AppMgmt';    Name='Application Manager Global Eval';          ID='00000000-0000-0000-0000-000000000121' }
        [PSCustomObject]@{ Group='Compliance'; Name='Client Machine Authentication';            ID='00000000-0000-0000-0000-000000000012' }
        [PSCustomObject]@{ Group='Compliance'; Name='Certificates Maintenance';                 ID='00000000-0000-0000-0000-000000000051' }
        [PSCustomObject]@{ Group='Endpoint';   Name='Endpoint Protection Full Scan';            ID='00000000-0000-0000-0000-000000000058' }
        [PSCustomObject]@{ Group='Endpoint';   Name='Endpoint Protection Quick Scan';           ID='00000000-0000-0000-0000-000000000059' }
        [PSCustomObject]@{ Group='Endpoint';   Name='Endpoint Protection Definition Update';    ID='00000000-0000-0000-0000-000000000060' }
    )
}

function Test-CCMAvailable {
    param([string]$ToolName = 'SCCM')
    $svc = Get-Service -Name $Script:SCCM.CCMService -EA SilentlyContinue
    if (-not $svc) {
        Write-Log "Agente CCM ($($Script:SCCM.CCMService)) non trovato su questo host." ERR $ToolName
        return $false
    }
    if ($svc.Status -ne 'Running') {
        Write-Log "Servizio $($Script:SCCM.CCMService) non in esecuzione (stato: $($svc.Status))." WARN $ToolName
        Write-Log 'Tentativo avvio CcmExec...' ACT $ToolName
        try {
            Start-Service -Name $Script:SCCM.CCMService -EA Stop
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            do { Start-Sleep -Milliseconds 500 }
            while ((Get-Service -Name $Script:SCCM.CCMService -EA SilentlyContinue).Status -ne 'Running' -and $sw.Elapsed.TotalSeconds -lt 10)
            Write-Log 'CcmExec avviato.' OK $ToolName
        } catch {
            Write-Log "Impossibile avviare CcmExec: $_" ERR $ToolName
            return $false
        }
    }
    return $true
}

function Restart-CCMService {
    param([string]$ToolName = 'SCCM')
    Write-Section 'Restart CcmExec'
    $svc = Get-Service -Name $Script:SCCM.CCMService -EA SilentlyContinue
    if (-not $svc) { Write-Log 'CcmExec non trovato.' ERR $ToolName; return $false }

    try {
        Write-Log 'Stop CcmExec...' ACT $ToolName
        Stop-Service -Name $Script:SCCM.CCMService -Force -EA Stop
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ((Get-Process -Name 'CcmExec' -EA SilentlyContinue) -and $sw.Elapsed.TotalSeconds -lt 15) {
            Start-Sleep -Milliseconds 500
        }
        Write-Log 'Start CcmExec...' ACT $ToolName
        Start-Service -Name $Script:SCCM.CCMService -EA Stop
        $sw2 = [System.Diagnostics.Stopwatch]::StartNew()
        do {
            Start-Sleep -Milliseconds 500
            $wmiReady = $null -ne (Get-CimInstance -Namespace $Script:SCCM.CCMNamespace -ClassName SMS_Client -EA SilentlyContinue)
        } while (-not $wmiReady -and $sw2.Elapsed.TotalSeconds -lt 15)
        Write-Log "CcmExec riavviato (WMI pronto in $([int]$sw2.Elapsed.TotalSeconds)s)." OK $ToolName
        return $true
    } catch {
        Write-Log "Errore restart CcmExec: $_" ERR $ToolName
        return $false
    }
}

function Clear-SCCMCache {
    param([string]$ToolName = 'SCCM')
    Write-Section 'Pulizia Cache CCM'

    $comOk = $false
    try {
        $com   = New-Object -ComObject 'UIResource.UIResourceMgr' -EA Stop
        $cache = $com.GetCacheInfo()
        $elems = @($cache.GetCacheElements())
        $n = 0
        foreach ($el in $elems) {
            try { $cache.DeleteCacheElement($el.CacheElementID); $n++ } catch {}
        }
        Write-Log "COM: rimossi $n / $($elems.Count) elementi." $(if ($n -eq $elems.Count) { 'OK' } else { 'WARN' }) $ToolName
        $comOk = $true
    } catch {
        Write-Log "COM UIResourceMgr non disponibile: $_" WARN $ToolName
    }

    $cacheDir = $Script:SCCM.SCCMCache
    if (Test-Path $cacheDir) {
        $items = @(Get-ChildItem $cacheDir -Force -EA SilentlyContinue)
        if ($items.Count -eq 0) {
            Write-Log 'ccmcache gia vuota.' SKIP $ToolName
        } elseif (-not $comOk) {
            Write-Log "Pulizia filesystem ccmcache ($($items.Count) elementi)..." ACT $ToolName
            Invoke-WithRetry -Label 'Elimina ccmcache' -ToolName $ToolName -Action {
                Get-ChildItem $Script:SCCM.SCCMCache -Force -EA SilentlyContinue |
                    Remove-Item -Recurse -Force -EA Stop
            } | Out-Null
        } else {
            Write-Log "ccmcache: $($items.Count) elementi residui (probabilmente in uso)." INFO $ToolName
        }
    } else {
        Write-Log 'ccmcache non trovata.' SKIP $ToolName
    }
}

function Clear-SCCMPolicyCache {
    param([string]$ToolName = 'SCCM')
    Write-Section 'Pulizia Policy Cache & Temp'

    foreach ($p in ($Script:SCCM.GPOPaths | Where-Object { $_ -notlike '*.log' })) {
        if (-not (Test-Path $p)) { Write-Log "Skip: $p" SKIP $ToolName; continue }
        $cnt = @(Get-ChildItem $p -Force -EA SilentlyContinue).Count
        Write-Log "Pulizia ($cnt elementi): $p" ACT $ToolName
        Invoke-WithRetry -Label "Elimina: $(Split-Path $p -Leaf)" -ToolName $ToolName -Action {
            Get-ChildItem $p -Force -EA SilentlyContinue | Remove-Item -Recurse -Force -EA SilentlyContinue
        } | Out-Null
    }

    foreach ($f in ($Script:SCCM.GPOPaths | Where-Object { $_ -like '*.log' })) {
        if (-not (Test-Path $f)) { Write-Log "Skip: $(Split-Path $f -Leaf)" SKIP $ToolName; continue }
        try { Remove-Item $f -Force -EA Stop; Write-Log "Rimosso: $(Split-Path $f -Leaf)" OK $ToolName }
        catch { Write-Log "Errore rimozione $(Split-Path $f -Leaf): $_" WARN $ToolName }
    }

    Write-Log 'Pulizia chiavi WMI CCM policy...' ACT $ToolName
    try {
        $classes = @(Get-CimClass -Namespace 'root\ccm\Policy\Machine\ActualConfig' -EA Stop |
                     Where-Object { $_.CimClassName -match '^CCM_' -and $_.CimClassName -notmatch 'CCM_ClientSDK' })
        Write-Log "Namespace policy WMI accessibile ($($classes.Count) classi CCM)." OK $ToolName
    } catch {
        Write-Log "Namespace policy WMI non accessibile (normale se CCM non configurato): $_" INFO $ToolName
    }
}

function Invoke-SCCMActions {
    param(
        [ValidateSet('All','Inventory','Policy','SoftUpd','AppMgmt','Compliance','Endpoint')]
        [string]$Group    = 'All',
        [string]$ToolName = 'SCCM'
    )

    $items = if ($Group -eq 'All') { $Script:SCCM.Actions } else { @($Script:SCCM.Actions | Where-Object { $_.Group -eq $Group }) }
    if ($items.Count -eq 0) { Write-Log "Nessuna azione per gruppo: $Group" WARN $ToolName; return }

    $groupLabel = if ($Group -eq 'All') { 'Completo' } else { $Group }
    Write-Section "Trigger CCM Actions  -  $groupLabel ($($items.Count) azioni)"

    $ok = 0; $err = 0; $idx = 0
    foreach ($a in $items) {
        $idx++
        Write-Progress -Activity "CCM Actions [$groupLabel]" -Status "$idx/$($items.Count)  -  $($a.Name)" `
                       -PercentComplete (($idx / $items.Count) * 100)
        try {
            $null = Invoke-CimMethod -Namespace $Script:SCCM.CCMNamespace -ClassName 'SMS_CLIENT' `
                        -MethodName 'TriggerSchedule' -Arguments @{ sScheduleID = "{$($a.ID)}" } -EA Stop
            Write-Log ('[{0,2}/{1}] [{2,-10}] {3}' -f $idx, $items.Count, $a.Group, $a.Name) OK $ToolName
            $ok++
        } catch {
            try {
                $null = Invoke-WmiMethod -Namespace $Script:SCCM.CCMNamespace -Class 'SMS_CLIENT' `
                            -Name 'TriggerSchedule' -ArgumentList "{$($a.ID)}" -EA Stop
                Write-Log ('[{0,2}/{1}] [{2,-10}] {3} [WMI fallback]' -f $idx, $items.Count, $a.Group, $a.Name) OK $ToolName
                $ok++
            } catch {
                Write-Log ('[{0,2}/{1}] [{2,-10}] {3} -- ERR: {4}' -f $idx, $items.Count, $a.Group, $a.Name, $_) WARN $ToolName
                $err++
            }
        }
    }
    Write-Progress -Activity "CCM Actions [$groupLabel]" -Completed
    Write-Log "Actions ${groupLabel}: OK $ok / WARN $err / TOT $($items.Count)" `
              $(if ($err -eq 0) { 'OK' } elseif ($ok -gt 0) { 'WARN' } else { 'ERR' }) $ToolName
}

function Invoke-SCCMBaseline {
    param([string]$ToolName = 'SCCM')
    Write-Section 'Baseline / DCM Evaluation'

    try {
        $bl = @(Get-CimInstance -Namespace $Script:SCCM.DCMNamespace -ClassName 'SMS_DesiredConfiguration' -EA Stop)
    } catch {
        try {
            $bl = @(Get-WmiObject -Namespace $Script:SCCM.DCMNamespace -Class 'SMS_DesiredConfiguration' -EA Stop)
        } catch {
            Write-Log "DCM namespace non disponibile: $_" WARN $ToolName
            return
        }
    }

    if ($bl.Count -eq 0) { Write-Log 'Nessuna baseline DCM trovata.' WARN $ToolName; return }
    Write-Log "Baseline rilevate: $($bl.Count)" INFO $ToolName

    $ok = 0; $err = 0; $idx = 0
    foreach ($b in $bl) {
        $idx++
        Write-Progress -Activity 'DCM Baseline Evaluation' -Status "$idx/$($bl.Count)  -  $($b.Name)" `
                       -PercentComplete (($idx / $bl.Count) * 100)
        try {
            $null = Invoke-CimMethod -Namespace $Script:SCCM.DCMNamespace -ClassName 'SMS_DesiredConfiguration' `
                        -MethodName 'TriggerEvaluation' -Arguments @{ Name = $b.Name; Version = $b.Version } -EA Stop
            Write-Log ('[{0,2}/{1}] {2} v{3}' -f $idx, $bl.Count, $b.Name, $b.Version) OK $ToolName
            $ok++
        } catch {
            try {
                $cls  = [wmiclass]"\\.\$($Script:SCCM.DCMNamespace):SMS_DesiredConfiguration"
                $null = $cls.TriggerEvaluation($b.Name, $b.Version)
                Write-Log ('[{0,2}/{1}] {2} v{3} [WMI fallback]' -f $idx, $bl.Count, $b.Name, $b.Version) OK $ToolName
                $ok++
            } catch {
                Write-Log ('[{0,2}/{1}] {2} -- ERR: {3}' -f $idx, $bl.Count, $b.Name, $_) WARN $ToolName
                $err++
            }
        }
    }
    Write-Progress -Activity 'DCM Baseline Evaluation' -Completed
    Write-Log "Baseline: OK $ok / WARN $err / TOT $($bl.Count)" `
              $(if ($err -eq 0) { 'OK' } elseif ($ok -gt 0) { 'WARN' } else { 'ERR' }) $ToolName
}

function Invoke-SCCMGPUpdate {
    param([string]$ToolName = 'SCCM')
    Write-Section 'GPUpdate /force'
    try {
        $p = Start-Process 'gpupdate.exe' -ArgumentList '/force' -NoNewWindow -Wait -PassThru -EA Stop
        if ($p.ExitCode -eq 0) { Write-Log 'GPUpdate completato.' OK $ToolName }
        else                   { Write-Log "GPUpdate ExitCode: $($p.ExitCode)" WARN $ToolName }
    } catch { Write-Log "Errore gpupdate: $_" ERR $ToolName }
}

function Reset-SoftwareDistribution {
    param([string]$ToolName = 'SCCM')
    Write-Section 'Reset Software Distribution'

    $paths = @(
        "$env:SystemRoot\SoftwareDistribution\Download",
        "$env:SystemRoot\SoftwareDistribution\DataStore",
        "$env:SystemDrive\SWSetup"
    )
    $svcs  = @('wuauserv','bits','CcmExec')
    $wasUp = @{}

    foreach ($s in $svcs) {
        $sObj = Get-Service -Name $s -EA SilentlyContinue
        if ($sObj) {
            $wasUp[$s] = ($sObj.Status -eq 'Running')
            if ($sObj.Status -eq 'Running') {
                try { Stop-Service -Name $s -Force -EA Stop; Write-Log "Stop: $s" ACT $ToolName }
                catch { Write-Log "Stop $s fallito: $_" WARN $ToolName }
            }
        }
    }
    Start-Sleep -Seconds 2

    $sdPurges = @()
    foreach ($p in $paths) {
        if (-not (Test-Path $p)) { Write-Log "Skip: $p" SKIP $ToolName; continue }
        $proc = Start-FolderPurge -Path $p
        if ($proc) { $sdPurges += @{ Proc = $proc; Label = $p }; Write-Log "Avviato purge: $p" ACT $ToolName }
        else       { Write-Log "Skip purge non avviato: $p" SKIP $ToolName }
    }
    foreach ($pg in $sdPurges) {
        if (-not $pg.Proc.WaitForExit(60000)) {
            try { $pg.Proc.Kill() } catch {}
            Write-Log "Timeout: $($pg.Label)" WARN $ToolName
        } else {
            Write-Log "Svuotato: $($pg.Label)" OK $ToolName
        }
    }

    foreach ($s in $svcs) {
        if ($wasUp.ContainsKey($s) -and $wasUp[$s]) {
            try { Start-Service -Name $s -EA Stop; Write-Log "Ripristinato: $s" OK $ToolName }
            catch { Write-Log "Ripristino $s fallito: $_" WARN $ToolName }
        }
    }
}

function Get-SCCMClientHealth {
    param([string]$ToolName = 'SCCM')
    Write-Section 'SCCM Client Health Check'

    $svc = Get-Service -Name $Script:SCCM.CCMService -EA SilentlyContinue
    if (-not $svc) { Write-Log 'CcmExec non installato.' ERR $ToolName; return }
    Write-Log ("CcmExec servizio : {0}" -f $svc.Status) $(if ($svc.Status -eq 'Running') { 'OK' } else { 'WARN' }) $ToolName

    try {
        $ci = Get-CimInstance -Namespace $Script:SCCM.CCMNamespace -ClassName 'CCM_InstalledComponent' `
              -Filter "Name='SmsClient'" -EA Stop | Select-Object -First 1
        if ($ci) { Write-Log "Client version : $($ci.Version)" INFO $ToolName }
    } catch {
        try {
            $reg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\SMS\Mobile Client' -EA Stop
            Write-Log "Client version : $($reg.ProductVersion)" INFO $ToolName
        } catch { Write-Log 'Versione client non leggibile.' WARN $ToolName }
    }

    try {
        $ag = Get-CimInstance -Namespace $Script:SCCM.CCMNamespace -ClassName 'SMS_Authority' -EA Stop | Select-Object -First 1
        if ($ag) { Write-Log "Sito assegnato  : $($ag.CurrentManagementPoint) [$($ag.Name)]" INFO $ToolName }
        else     { Write-Log 'Nessun sito assegnato.' WARN $ToolName }
    } catch { Write-Log 'SMS_Authority non accessibile.' WARN $ToolName }

    try {
        $hi = Get-CimInstance -Namespace $Script:SCCM.CCMNamespace -ClassName 'InventoryActionStatus' `
              -Filter "InventoryActionID='{00000000-0000-0000-0000-000000000001}'" -EA Stop | Select-Object -First 1
        if ($hi) {
            $last = if ($hi.LastCycleStartedDate) {
                try { [Management.ManagementDateTimeConverter]::ToDateTime($hi.LastCycleStartedDate) } catch { $hi.LastCycleStartedDate }
            } else { 'mai' }
            Write-Log "HW Inventory    : $last" INFO $ToolName
        }
    } catch { Write-Log 'InventoryActionStatus non accessibile.' INFO $ToolName }

    $reboot = $false
    @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired',
        'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\PendingFileRenameOperations'
    ) | ForEach-Object { if (Test-Path $_) { $reboot = $true } }
    Write-Log ("Pending reboot  : $(if ($reboot) { 'SI' } else { 'No' })") $(if ($reboot) { 'WARN' } else { 'OK' }) $ToolName
}

function Invoke-SCCMFullAlignment {
    param(
        [switch]$WithGPO,
        [switch]$WithRestart,
        [string]$ToolName = 'SCCM'
    )
    Write-Log "=== Allineamento SCCM completo | GPO:$WithGPO | Restart:$WithRestart ===" HEAD $ToolName

    if (-not (Test-CCMAvailable -ToolName $ToolName)) { return }
    if ($WithRestart) { Restart-CCMService -ToolName $ToolName }

    Clear-SCCMCache -ToolName $ToolName

    if ($WithGPO) {
        Clear-SCCMPolicyCache -ToolName $ToolName
        Invoke-SCCMGPUpdate   -ToolName $ToolName
    }

    # Apre SCCM Client Properties per monitoraggio visivo delle azioni in corso
    Write-Log 'Apertura SCCM Client Properties per monitoraggio azioni...' ACT $ToolName
    $cplPath = @(
        (Join-Path $env:WinDir 'CCM\smscfgrc.cpl'),
        (Join-Path $env:SystemDrive 'Windows\CCM\smscfgrc.cpl')
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1

    try {
        if ($cplPath) { Start-Process 'control.exe' -ArgumentList "`"$cplPath`"" -EA Stop }
        else          { Start-Process 'control.exe' -ArgumentList 'smscfgrc' -EA Stop }
        Write-Log "SCCM Client Properties aperto." OK $ToolName
    } catch {
        Write-Log "smscfgrc.cpl non trovato - agente CCM non installato?" WARN $ToolName
    }

    Invoke-SCCMActions -Group 'Policy'    -ToolName $ToolName
    Invoke-SCCMActions -Group 'Inventory' -ToolName $ToolName
    Invoke-SCCMActions -Group 'SoftUpd'   -ToolName $ToolName
    Invoke-SCCMActions -Group 'AppMgmt'   -ToolName $ToolName
    Invoke-SCCMBaseline                   -ToolName $ToolName
    Get-SCCMClientHealth                  -ToolName $ToolName
}

function Show-SCCMSubMenu {
    do {
        Clear-Host
        Write-Host ''
        Write-Host '  +--------------------------------------------------+' -ForegroundColor Cyan
        Write-Host '  |       TOOL 4  -  Allineamento SCCM               |' -ForegroundColor Cyan
        Write-Host '  +--------------------------------------------------+' -ForegroundColor Cyan
        Write-Host '  |                                                  |'
        Write-Host '  |  1  >  Full Alignment                            |'
        Write-Host '  |        Cache + Policy + GPO + Azioni + DCM      |' -ForegroundColor DarkGray
        Write-Host '  |                                                  |'
        Write-Host '  |  2  >  Fast Alignment                            |'
        Write-Host '  |        Cache + Azioni + DCM                      |' -ForegroundColor DarkGray
        Write-Host '  |                                                  |'
        Write-Host '  |  3  >  Full Alignment + Restart CcmExec          |'
        Write-Host '  |        Come opzione 1, riavvia agente prima      |' -ForegroundColor DarkGray
        Write-Host '  |                                                  |'
        Write-Host '  |  4  >  Reset Software Distribution               |'
        Write-Host '  |        Svuota cache WU + SWSetup                 |' -ForegroundColor DarkGray
        Write-Host '  |                                                  |'
        Write-Host '  |  5  >  Health Check agente CCM                   |'
        Write-Host '  |        Versione, sito, inventory, reboot pending |' -ForegroundColor DarkGray
        Write-Host '  |                                                  |'
        Write-Host '  +--------------------------------------------------+' -ForegroundColor Cyan
        Write-Host '  |  I  >  Indietro                                  |' -ForegroundColor DarkGray
        Write-Host '  +--------------------------------------------------+' -ForegroundColor Cyan
        Write-Host ''
        $c = (Read-Host '  Seleziona opzione').Trim().ToLower()
        switch ($c) {
            '1' { Invoke-SCCMFullAlignment -WithGPO              -ToolName 'SCCM'; Pause-AndReturn }
            '2' { Invoke-SCCMFullAlignment                        -ToolName 'SCCM'; Pause-AndReturn }
            '3' { Invoke-SCCMFullAlignment -WithGPO -WithRestart -ToolName 'SCCM'; Pause-AndReturn }
            '4' { Reset-SoftwareDistribution                      -ToolName 'SCCM'; Pause-AndReturn }
            '5' { Get-SCCMClientHealth                            -ToolName 'SCCM'; Pause-AndReturn }
            'i' { return }
            default { Write-Host "  [!] Scelta non valida: '$c'" -ForegroundColor Yellow; Start-Sleep 1 }
        }
    } while ($true)
}

function Invoke-SCCMAlignment { Show-SCCMSubMenu }

# ════════════════════════════════════════════════════════════════════════════
#  TOOL 5  -  INSTALL LENOVO SYSTEM UPDATE + INTEL DSA
# ════════════════════════════════════════════════════════════════════════════

function Invoke-InstallLenovoIntel {
    Write-Banner 'TOOL 5  -  Install Lenovo System Update + Intel DSA'
    $tName = 'InstallSW'
    Write-Log "Avvio installazione su $env:COMPUTERNAME" HEAD $tName

    $list = @(
        [ordered]@{
            Name  = 'Lenovo System Update'
            Url   = 'https://download.lenovo.com/pccbbs/thinkvantage_en/system_update_5.08.03.59.exe'
            File  = 'lenovo_system_update_5.08.03.59.exe'
            Args  = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-'
            Hash  = ''
        }
        [ordered]@{
            Name  = 'Intel DSA'
            Url   = 'https://dsadata.intel.com/installer'
            File  = 'intel_dsa_installer.exe'
            Args  = '--silent'
            Hash  = ''
        }
    )

    foreach ($sw in $list) {
        Write-Section $sw.Name
        $dest = Join-Path $Script:Cfg.DownloadDir $sw.File

        if (-not (Invoke-Download -Name $sw.Name -Url $sw.Url -Dest $dest -ExpectedHash $sw.Hash -ToolName $tName)) {
            Write-Log "Installazione [$($sw.Name)] saltata per errore download." ERR $tName
            continue
        }

        Invoke-Install -Name $sw.Name -InstallerPath $dest -SilentArgs $sw.Args -ToolName $tName | Out-Null
        try { Remove-Item $dest -Force -EA Stop; Write-Log "Cleanup: $dest" OK $tName } catch {}
    }
    Pause-AndReturn
}

# ════════════════════════════════════════════════════════════════════════════
#  TOOL 6  -  RIMOZIONE LENOVO SYSTEM UPDATE + INTEL DSA
# ════════════════════════════════════════════════════════════════════════════

$Script:RegUninstallPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

# Win32_Product deliberatamente NON usato: innesca MSI reconfiguration di tutti i prodotti installati.
function Get-UninstallEntry ([string[]]$Names) {
    foreach ($path in $Script:RegUninstallPaths) {
        $e = Get-ItemProperty -Path $path -EA SilentlyContinue |
             Where-Object { $n = (Get-Prop $_ 'DisplayName'); $n -and ($Names | Where-Object { $n -like "*$_*" }) } |
             Select-Object -First 1
        if ($e) { return $e }
    }
    return $null
}

function Invoke-RemoveLenovoIntel {
    Write-Banner 'TOOL 6  -  Rimozione Lenovo System Update + Intel DSA'
    $tName = 'RemoveSW'

    $list = @(
        [PSCustomObject]@{
            Name         = 'Lenovo System Update'
            DisplayNames = @('Lenovo System Update','System Update')
            Services     = @('SUService','Lenovo System Update')
            Processes    = @('tvsukernel','TvsuCommandLauncher','System Update')
            Folders      = @(
                "$env:ProgramFiles\Lenovo\System Update",
                "${env:ProgramFiles(x86)}\Lenovo\System Update",
                "$env:ProgramData\Lenovo\SystemUpdate",
                "$env:LOCALAPPDATA\Lenovo\SystemUpdate",
                "$env:TEMP\Lenovo"
            )
            RegKeys      = @(
                'HKLM:\SOFTWARE\Lenovo\System Update',
                'HKLM:\SOFTWARE\WOW6432Node\Lenovo\System Update',
                'HKCU:\SOFTWARE\Lenovo\System Update'
            )
        },
        [PSCustomObject]@{
            Name         = 'Intel Driver & Support Assistant'
            DisplayNames = @('Intel(r) Driver & Support Assistant','Intel Driver & Support Assistant','Intel(R) Driver & Support Assistant')
            Services     = @('DSAService','DSAUpdateService','Intel DSA')
            Processes    = @('DSAService','DSATray','IntelDSAService')
            Folders      = @(
                "$env:ProgramFiles\Intel\DSA",
                "${env:ProgramFiles(x86)}\Intel\Driver and Support Assistant",
                "$env:ProgramFiles\Intel\Driver and Support Assistant",
                "$env:ProgramData\Intel\DSA",
                "$env:LOCALAPPDATA\Intel\DSA",
                "$env:APPDATA\Intel\DSA"
            )
            RegKeys      = @(
                'HKLM:\SOFTWARE\Intel\DSA',
                'HKLM:\SOFTWARE\WOW6432Node\Intel\DSA',
                'HKCU:\SOFTWARE\Intel\DSA'
            )
        }
    )

    foreach ($sw in $list) {
        Write-Section $sw.Name
        Write-Log "Rilevamento: $($sw.Name)" ACT $tName

        foreach ($proc in $sw.Processes) {
            $p = Get-Process -Name $proc -EA SilentlyContinue
            if ($p) {
                try { $p | Stop-Process -Force -EA Stop; Write-Log "Processo terminato: $proc" OK $tName }
                catch { Write-Log "Stop processo fallito: $proc  -  $_" WARN $tName }
            }
        }

        $entry = Get-UninstallEntry $sw.DisplayNames
        if ($entry) {
            $dispVer = Get-Prop $entry 'DisplayVersion'
            Write-Log "Rilevato: $(Get-Prop $entry 'DisplayName') $(if ($dispVer) { "v$dispVer" })" OK $tName

            $quiet     = Get-Prop $entry 'QuietUninstallString'
            $uninstall = Get-Prop $entry 'UninstallString'
            $cmd = if ($quiet) {
                $quiet
            } elseif ($uninstall -and $uninstall -match 'msiexec') {
                $a = ($uninstall -replace '/I','/X' -replace '/i','/x')
                if ($a -notmatch '/q') { "$a /qn /norestart" } else { $a }
            } elseif ($uninstall) {
                "$uninstall /S /silent /quiet"
            } else {
                $null
            }

            if (-not $cmd) {
                Write-Log 'Nessuna UninstallString valida  -  procedo con pulizia residui.' WARN $tName
            } else {
                Invoke-WithRetry -Label 'Uninstall' -ToolName $tName -Retries 2 -Action {
                    $p = Start-Process 'cmd.exe' -ArgumentList "/c $cmd" -Wait -PassThru -WindowStyle Hidden
                    if ($p.ExitCode -notin @(0,3010,1605)) { throw "ExitCode: $($p.ExitCode)" }
                } | Out-Null
            }
        } else {
            Write-Log "Non trovato nel registro  -  pulizia residui." SKIP $tName
        }

        foreach ($svc in $sw.Services) {
            if (Get-Service -Name $svc -EA SilentlyContinue) {
                Invoke-WithRetry -Label "Rimuovi servizio: $svc" -ToolName $tName -Action {
                    Stop-Service -Name $svc -Force -EA Stop
                    sc.exe delete $svc | Out-Null
                } | Out-Null
            } else { Write-Log "Servizio: $svc (non presente)" SKIP $tName }
        }

        foreach ($f in $sw.Folders) {
            if (Test-Path $f) {
                Invoke-WithRetry -Label "Cartella: $(Split-Path $f -Leaf)" -ToolName $tName -Action {
                    Remove-Item $f -Recurse -Force -EA Stop
                } | Out-Null
            } else { Write-Log "Cartella: $(Split-Path $f -Leaf) (non presente)" SKIP $tName }
        }

        foreach ($k in $sw.RegKeys) {
            if (Test-Path $k) {
                Invoke-WithRetry -Label "Registro: $($k -replace '.*\\','')" -ToolName $tName -Action {
                    Remove-Item $k -Recurse -Force -EA Stop
                } | Out-Null
            } else { Write-Log "Registro: $($k -replace '.*\\','') (non presente)" SKIP $tName }
        }
    }

    Write-Host ''
    if (-not $Script:Cfg.NoPause) {
        $r = Read-Host '  Vuoi riavviare il computer ora? [S/N]'
        if ($r -match '^[Ss]$') { Write-Log 'Riavvio richiesto.' WARN $tName; Restart-Computer -Force }
    }
    Pause-AndReturn
}

# ════════════════════════════════════════════════════════════════════════════
#  TOOL 7  -  ADVANCED DISK CLEANUP (profilo utente loggato)
# ════════════════════════════════════════════════════════════════════════════

function Invoke-WindowsUpdateDownloadCleanup {
    param([string]$ToolName = 'DiskCleanup')
    Write-Section 'Pulizia Cache Windows Update Download'

    $wuDownload = Join-Path $env:SystemRoot 'SoftwareDistribution\Download'
    if (-not (Test-Path $wuDownload)) {
        Write-Log "Skip: Windows Update Download non trovato ($wuDownload)" SKIP $ToolName
        return
    }

    $services      = @('wuauserv','bits')
    $runningBefore = @{}
    foreach ($svc in $services) {
        $s = Get-Service -Name $svc -EA SilentlyContinue
        if (-not $s) { Write-Log "Servizio non trovato: $svc" SKIP $ToolName; continue }
        $runningBefore[$svc] = ($s.Status -eq 'Running')
        if ($s.Status -eq 'Running') {
            try { Write-Log "Stop temporaneo servizio: $svc" ACT $ToolName; Stop-Service -Name $svc -Force -EA Stop }
            catch { Write-Log "Stop servizio fallito: $svc  -  $_" WARN $ToolName }
        }
    }

    try {
        $items = @(Get-ChildItem -Path $wuDownload -Force -EA SilentlyContinue)
        if ($items.Count -eq 0) {
            Write-Log 'Cache Windows Update Download gia vuota.' SKIP $ToolName
        } else {
            $size  = [long]($items | Measure-Object Length -Sum -EA SilentlyContinue).Sum
            Write-Log "Elementi rilevati: $($items.Count) ($(Format-Bytes $size))" ACT $ToolName
            $purge = Start-FolderPurge -Path $wuDownload
            if (-not $purge) { Write-Log 'Purge WU Download non avviato.' SKIP $ToolName }
            elseif (-not $purge.WaitForExit(45000)) {
                try { $purge.Kill() } catch {}
                Write-Log 'Timeout purge WU Download.' WARN $ToolName
            } else {
                Write-Log 'Cache WU Download svuotata.' OK $ToolName
            }
        }
    } catch {
        Write-Log "Errore pulizia Windows Update Download: $_" WARN $ToolName
    } finally {
        foreach ($svc in $services) {
            if ($runningBefore.ContainsKey($svc) -and $runningBefore[$svc]) {
                try { Start-Service -Name $svc -EA Stop; Write-Log "Servizio ripristinato: $svc" OK $ToolName }
                catch { Write-Log "Ripristino servizio fallito: $svc  -  $_" WARN $ToolName }
            }
        }
    }
}

function Invoke-DiskCleanup {
    Write-Banner 'TOOL 7  -  Advanced Disk Cleanup'
    $tName  = 'DiskCleanup'
    $start  = Get-Date
    $before = (Get-PSDrive C -EA SilentlyContinue).Free

    $u = Get-LoggedUser
    Write-Log "Utente target: $($u.User)  ->  $($u.Profile)" OK $tName

    if (-not (Test-Path $u.Profile)) {
        Write-Log "Profilo non trovato: $($u.Profile)" ERR $tName
        Pause-AndReturn; return
    }

    # FASE 1: CleanMgr avviato subito in background (e' il task piu lungo)
    Write-Section 'Pulizia Parallela'
    $reg          = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
    $key          = 'StateFlags0064'
    $cleanMgrProc = $null
    try {
        Get-ChildItem $reg -EA Stop | ForEach-Object {
            Set-ItemProperty $_.PSPath -Name $key -Value 2 -Type DWord -Force -EA SilentlyContinue
        }
        $cleanMgrProc = Start-Process (Join-Path $env:SystemRoot 'System32\cleanmgr.exe') `
                            -ArgumentList '/sagerun:64' -WindowStyle Hidden -PassThru
        Write-Log "CleanMgr avviato in background (PID: $($cleanMgrProc.Id))" ACT $tName
    } catch { Write-Log "CleanMgr non avviato: $_" WARN $tName }

    # FASE 2: purge cartelle in parallelo
    $targets = @(
        @{ P = Join-Path $u.LocalAppData 'Temp';                        L = 'Temp Utente' }
        @{ P = Join-Path $u.LocalAppData 'Microsoft\Windows\INetCache'; L = 'IE/Edge INetCache' }
        @{ P = Join-Path $u.LocalAppData 'Microsoft\Windows\WER';       L = 'Windows Error Reporting' }
        @{ P = Join-Path $u.LocalAppData 'CrashDumps';                  L = 'CrashDumps' }
        @{ P = 'C:\Windows\Temp';                                        L = 'Windows Temp' }
        @{ P = Join-Path $env:SystemRoot 'Prefetch';                     L = 'Prefetch' }
    )
    $purges = @()
    foreach ($t in $targets) {
        if (-not (Test-Path $t.P)) { Write-Log "Skip: $($t.L)" SKIP $tName; continue }
        $proc = Start-FolderPurge -Path $t.P
        if ($proc) { $purges += @{ Proc = $proc; Label = $t.L }; Write-Log "Avviato purge: $($t.L)" ACT $tName }
        else       { Write-Log "Skip purge non avviato: $($t.L)" SKIP $tName }
    }

    # FASE 3: ibernazione off (istantaneo, mentre i purge girano)
    try {
        $p = Start-Process 'powercfg.exe' -ArgumentList '/hibernate off' -WindowStyle Hidden -PassThru -Wait
        if ($p.ExitCode -eq 0) { Write-Log 'Ibernazione disabilitata (hiberfil.sys rimosso).' OK $tName }
        else                   { Write-Log "powercfg ExitCode: $($p.ExitCode)" WARN $tName }
    } catch { Write-Log "Errore powercfg: $_" ERR $tName }

    # FASE 4: WU Download cleanup (stop/start servizi: sequenziale)
    Invoke-WindowsUpdateDownloadCleanup -ToolName $tName

    # FASE 5: attesa purge paralleli (timeout 60s ciascuno)
    foreach ($pg in $purges) {
        if (-not $pg.Proc.WaitForExit(60000)) {
            try { $pg.Proc.Kill() } catch {}
            Write-Log "Timeout purge: $($pg.Label)" WARN $tName
        } else {
            Write-Log "Completato: $($pg.Label)" OK $tName
        }
    }

    # FASE 6: attesa CleanMgr (avviato in FASE 1, molto tempo gia passato)
    if ($cleanMgrProc) {
        Write-Log 'Attesa CleanMgr (max residuo 180s)...' ACT $tName
        if (-not $cleanMgrProc.WaitForExit(180000)) {
            try { $cleanMgrProc.Kill() } catch {}
            Write-Log 'CleanMgr timeout - terminato.' WARN $tName
        } else {
            Write-Log "CleanMgr OK (ExitCode: $($cleanMgrProc.ExitCode))" OK $tName
        }
        Get-ChildItem $reg -EA SilentlyContinue | ForEach-Object {
            Remove-ItemProperty $_.PSPath -Name $key -EA SilentlyContinue
        }
    }

    $after   = (Get-PSDrive C -EA SilentlyContinue).Free
    $elapsed = (Get-Date) - $start
    Write-Section 'Riepilogo' 'Green'
    Write-Log "Spazio prima   : $(Format-Bytes $before)" INFO $tName
    Write-Log "Spazio dopo    : $(Format-Bytes $after)"  INFO $tName
    Write-Log "Recuperato     : $(Format-Bytes ([Math]::Max(0L, $after - $before)))" OK $tName
    Write-Log ("Durata         : {0:mm\:ss}" -f $elapsed) INFO $tName
    Pause-AndReturn
}

# ════════════════════════════════════════════════════════════════════════════
#  TOOL 8  -  OTTIMIZZAZIONE MEMORIA & BCD
# ════════════════════════════════════════════════════════════════════════════

function Get-BcdEditPath {
    $bcd = Join-Path $env:SystemRoot 'System32\bcdedit.exe'
    if (Test-Path $bcd) { return $bcd }
    return 'bcdedit.exe'
}

function Get-InstalledRamGB {
    try {
        $ramGB = [Math]::Round((Get-CimInstance -ClassName Win32_ComputerSystem -EA Stop).TotalPhysicalMemory / 1GB, 0)
        return [int]$ramGB
    } catch {
        try {
            $ramGB = [Math]::Round(((Get-CimInstance -ClassName Win32_OperatingSystem -EA Stop).TotalVisibleMemorySize * 1KB) / 1GB, 0)
            return [int]$ramGB
        } catch { return 0 }
    }
}

function Invoke-BcdEditCommand {
    param(
        [Parameter(Mandatory=$true)][string[]]$Arguments,
        [Parameter(Mandatory=$true)][string]$Description,
        [string]$ToolName = 'MemBcd'
    )

    $exe     = Get-BcdEditPath
    $cmdLine = "bcdedit $($Arguments -join ' ')"
    Write-Log $Description STEP $ToolName
    Write-Log "Comando: $cmdLine" INFO $ToolName

    if ($WhatIfPreference) { Write-Log "[WhatIf] $cmdLine" SKIP $ToolName; return $true }

    try {
        $output = & $exe @Arguments 2>&1
        $code   = $LASTEXITCODE
        $output | Where-Object { $_ -and $_.ToString().Trim() } |
            ForEach-Object { Write-Log ("BCD: " + $_.ToString().Trim()) INFO $ToolName }
        if ($code -eq 0) { Write-Log "OK: $cmdLine" OK $ToolName; return $true }
        Write-Log "ExitCode ${code}: $cmdLine" WARN $ToolName
        return $false
    } catch {
        Write-Log "Errore: $cmdLine  -  $_" ERR $ToolName
        return $false
    }
}

function New-BcdBackup {
    param([string]$ToolName = 'MemBcd')
    $backupPath = Join-Path $Script:Cfg.LogDir ('BCD_Backup_{0}.bcd' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
    Write-Log "Creazione backup BCD: $backupPath" ACT $ToolName

    $ok = Invoke-BcdEditCommand -Arguments ([string[]]@('/export', $backupPath)) `
              -Description "Backup preventivo store BCD -> $backupPath" -ToolName $ToolName

    if ($ok) {
        $Script:Cfg['LastBcdBackup'] = $backupPath
        Write-Log "Backup BCD creato: $backupPath" OK $ToolName
    } else {
        Write-Log 'Backup BCD non completato. Operazione annullata.' ERR $ToolName
    }
    return $ok
}

function Restore-BcdFromBackup {
    param([string]$ToolName = 'MemBcd')
    $backups = @(Get-ChildItem -Path $Script:Cfg.LogDir -Filter 'BCD_Backup_*.bcd' -EA SilentlyContinue |
                 Sort-Object LastWriteTime -Descending)

    if ($backups.Count -eq 0) {
        Write-Log "Nessun backup BCD trovato in: $($Script:Cfg.LogDir)" ERR $ToolName
        return $false
    }

    Write-Section 'Backup BCD disponibili'
    for ($i = 0; $i -lt [Math]::Min($backups.Count, 5); $i++) {
        $b = $backups[$i]
        Write-Log ("  [$($i+1)]  $($b.Name)  ($($b.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))") INFO $ToolName
    }

    if ($Script:Cfg.NoPause) {
        $chosen = $backups[0]
        Write-Log "NoPause: ripristino automatico backup piu recente: $($chosen.Name)" WARN $ToolName
    } else {
        Write-Host ''
        $sel = (Read-Host "  Inserisci numero [1-$([Math]::Min($backups.Count,5))] oppure Invio per annullare").Trim()
        if ([string]::IsNullOrEmpty($sel) -or $sel -notmatch '^\d+$') {
            Write-Log 'Ripristino annullato.' INFO $ToolName; return $false
        }
        $idx = [int]$sel - 1
        if ($idx -lt 0 -or $idx -ge $backups.Count) {
            Write-Log 'Selezione non valida.' WARN $ToolName; return $false
        }
        $chosen = $backups[$idx]
    }

    Write-Log "Ripristino BCD da: $($chosen.FullName)" ACT $ToolName
    $ok = Invoke-BcdEditCommand -Arguments ([string[]]@('/import', $chosen.FullName)) `
              -Description "Ripristino store BCD da backup: $($chosen.Name)" -ToolName $ToolName

    if ($ok) { Write-Log 'Ripristino BCD completato. Riavviare per rendere effettive le modifiche.' OK $ToolName }
    else     { Write-Log 'Ripristino BCD fallito. Verificare il file di backup.' ERR $ToolName }
    return $ok
}

function Show-MemBcdCurrentState {
    param([string]$ToolName = 'MemBcd')
    Write-Section 'Stato attuale BCD  -  valori ottimizzazione'

    $exe  = Get-BcdEditPath
    $keys = @('disabledynamictick','increaseuserva','useplatformclock','useplatformtick',
              'tscsyncpolicy','x2apicpolicy','bootux')

    try {
        $output = & $exe /enum '{current}' 2>&1
        if ($LASTEXITCODE -ne 0) { Write-Log "Impossibile leggere BCD current. ExitCode: $LASTEXITCODE" WARN $ToolName; return }
        $lines = @($output | ForEach-Object { $_.ToString() })

        foreach ($k in $keys) {
            $pattern = '^\s*' + [regex]::Escape($k) + '\s+(.+)$'
            $row     = $lines | Where-Object { $_ -match $pattern } | Select-Object -First 1
            $value   = if ($row) { ([regex]::Match($row, $pattern)).Groups[1].Value.Trim() } else { 'default / non configurato' }
            Write-Log ('{0,-22}: {1}' -f $k, $value) INFO $ToolName
        }

        Write-Log '--- fsutil memoryusage ---' INFO $ToolName
        try {
            $fu = & fsutil behavior query memoryusage 2>&1
            $fu | Where-Object { $_ -and $_.ToString().Trim() } |
                ForEach-Object { Write-Log $_.ToString().Trim() INFO $ToolName }
        } catch { Write-Log 'fsutil non disponibile.' WARN $ToolName }

    } catch { Write-Log "Errore durante lettura BCD: $_" ERR $ToolName }
}

function Invoke-MemoryBcdOptimize {
    param([string]$ToolName = 'MemBcd')
    Write-Section 'Applicazione Ottimizzazioni Memoria & BCD'

    $backupOk = New-BcdBackup -ToolName $ToolName
    if (-not $backupOk) {
        Write-Log 'Backup BCD fallito  -  operazione interrotta per sicurezza.' ERR $ToolName
        return $false
    }

    $ok = 0; $err = 0

    # fsutil behavior set memoryusage 2
    Write-Log 'fsutil behavior set memoryusage 2  -  ottimizzazione gestione cache RAM' STEP $ToolName
    try {
        $fuOut  = & fsutil behavior set memoryusage 2 2>&1
        $fuCode = $LASTEXITCODE
        $fuOut | Where-Object { $_ -and $_.ToString().Trim() } |
            ForEach-Object { Write-Log "fsutil: $($_.ToString().Trim())" INFO $ToolName }
        if ($fuCode -eq 0) { Write-Log 'fsutil memoryusage 2  -  OK' OK $ToolName; $ok++ }
        else               { Write-Log "fsutil ExitCode: $fuCode" WARN $ToolName; $err++ }
    } catch { Write-Log "Errore fsutil: $_" ERR $ToolName; $err++ }

    # bcdedit /set increaseuserva  -  solo x86 (su x64 il loader lo ignora)
    if ([Environment]::Is64BitOperatingSystem) {
        Write-Log 'OS x64: increaseuserva non applicabile (parametro solo 32-bit) - skip.' SKIP $ToolName
    } else {
        $ramGB = Get-InstalledRamGB
        if ($ramGB -gt 0) {
            $uservaValue = [Math]::Min(3072, [int]($ramGB * 1024 / 2))
            Write-Log "RAM ${ramGB} GB (x86)  -  increaseuserva: $uservaValue MB" INFO $ToolName
            if (Invoke-BcdEditCommand -Arguments ([string[]]@('/set','increaseuserva',"$uservaValue")) `
                    -Description "bcdedit /set increaseuserva $uservaValue" -ToolName $ToolName) { $ok++ } else { $err++ }
        } else {
            Write-Log 'RAM non rilevata  -  saltato increaseuserva.' WARN $ToolName
        }
    }

    # bcdedit /set disabledynamictick yes
    if (Invoke-BcdEditCommand -Arguments ([string[]]@('/set','disabledynamictick','yes')) `
            -Description 'bcdedit /set disabledynamictick yes  -  disabilita Dynamic Tick per ridurre latenza' `
            -ToolName $ToolName) { $ok++ } else { $err++ }

    Write-Section 'Riepilogo ottimizzazioni'
    Write-Log "Comandi OK : $ok / $($ok + $err)" $(if ($err) { 'WARN' } else { 'OK' }) $ToolName
    return ($ok -gt 0)
}

function Invoke-MemoryBcdRestore {
    param([string]$ToolName = 'MemBcd')
    Write-Section 'Ripristino Impostazioni BCD a Default'

    if (-not (New-BcdBackup -ToolName $ToolName)) {
        Write-Log 'Backup BCD fallito  -  operazione interrotta.' ERR $ToolName
        return $false
    }

    $ok = 0; $err = 0

    if (Invoke-BcdEditCommand -Arguments ([string[]]@('/deletevalue','increaseuserva')) `
            -Description 'Rimuovi increaseuserva -> default' -ToolName $ToolName) { $ok++ } else { $err++ }

    if (Invoke-BcdEditCommand -Arguments ([string[]]@('/deletevalue','disabledynamictick')) `
            -Description 'Rimuovi disabledynamictick -> default' -ToolName $ToolName) { $ok++ } else { $err++ }

    Write-Log 'Ripristino fsutil memoryusage 1 (default di sistema)' STEP $ToolName
    try {
        $fuOut  = & fsutil behavior set memoryusage 1 2>&1
        $fuCode = $LASTEXITCODE
        $fuOut | Where-Object { $_ -and $_.ToString().Trim() } |
            ForEach-Object { Write-Log "fsutil: $($_.ToString().Trim())" INFO $ToolName }
        if ($fuCode -eq 0) { Write-Log 'fsutil memoryusage 1  -  OK (default ripristinato)' OK $ToolName; $ok++ }
        else               { Write-Log "fsutil ExitCode: $fuCode" WARN $ToolName; $err++ }
    } catch { Write-Log "Errore fsutil restore: $_" ERR $ToolName; $err++ }

    Write-Log "Ripristino: OK $ok / ERR $err" $(if ($err) { 'WARN' } else { 'OK' }) $ToolName
    return ($ok -gt 0)
}

function Write-MemBcdRebootNotice {
    param([string]$ToolName = 'MemBcd')
    Write-Host ''
    Write-Host '  +----------------------------------------------------------+' -ForegroundColor Yellow
    Write-Host '  |  [!]  RIAVVIO NECESSARIO per rendere effettive le        |' -ForegroundColor Yellow
    Write-Host '  |       modifiche BCD e di sistema.                        |' -ForegroundColor Yellow
    Write-Host '  +----------------------------------------------------------+' -ForegroundColor Yellow
    Write-Log 'Riavvio richiesto per applicare o completare le modifiche.' WARN $ToolName

    if (-not $Script:Cfg.NoPause) {
        $r = Read-Host '  Vuoi riavviare ora? [S/N]'
        if ($r -match '^[Ss]$') { Write-Log 'Riavvio richiesto dall operatore.' WARN $ToolName; Restart-Computer -Force }
    }
}

function Show-MemBcdSubMenu {
    # RAM calcolata una sola volta per la durata del sottomenu (CIM call evitata ad ogni ridisegno)
    if (-not $Script:Cfg.ContainsKey('CachedRamGB')) {
        $Script:Cfg['CachedRamGB'] = Get-InstalledRamGB
    }
    $ramGB      = $Script:Cfg['CachedRamGB']
    $uservaCalc = if ([Environment]::Is64BitOperatingSystem) { 'n/a (x64)' }
                  elseif ($ramGB -gt 0) { "$([Math]::Min(3072,[int]($ramGB * 1024 / 2))) MB" }
                  else { 'N/D' }

    Clear-Host
    Write-Host ''
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host '  |      TOOL 8 - Ottimizzazione Memoria & BCD                    |' -ForegroundColor Cyan
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host ("  |  RAM rilevata : ${ramGB} GB   |   increaseuserva calcolato : $($uservaCalc.PadRight(10))|") -ForegroundColor DarkCyan
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host '  |                                                                |'
    Write-Host '  |   1  >  Visualizza stato attuale (BCD + fsutil)               |'
    Write-Host '  |                                                                |'
    Write-Host '  |   2  >  APPLICA tutte le ottimizzazioni                       |'
    Write-Host '  |         [*] fsutil memoryusage 2                              |'
    Write-Host '  |         [*] bcdedit increaseuserva (solo x86, skip su x64)    |'
    Write-Host '  |         [*] bcdedit disabledynamictick yes                    |'
    Write-Host '  |                                                                |'
    Write-Host '  |   3  >  RIPRISTINA default BCD + fsutil                      |' -ForegroundColor Yellow
    Write-Host '  |   4  >  ROLLBACK da backup BCD precedente                    |' -ForegroundColor Yellow
    Write-Host '  |                                                                |'
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host '  |   B  >  Torna al menu principale                              |' -ForegroundColor DarkGray
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  [!] Backup BCD automatico prima di ogni modifica.' -ForegroundColor DarkYellow
    Write-Host "  [i] Backup salvati in: $($Script:Cfg.LogDir)" -ForegroundColor DarkGray
    Write-Host ''
}

function Invoke-MemoryBcdOptimization {
    Write-Banner 'TOOL 8  -  Ottimizzazione Memoria & BCD'
    $tName = 'MemBcd'
    Write-Log "Host: $env:COMPUTERNAME" HEAD $tName

    if ($Script:Cfg.NoPause) {
        Write-Log 'Modalita NoPause: applicazione automatica ottimizzazioni.' WARN $tName
        Show-MemBcdCurrentState -ToolName $tName
        $changed = Invoke-MemoryBcdOptimize -ToolName $tName
        if ($changed) { Write-MemBcdRebootNotice -ToolName $tName }
        Write-JsonLog
        return
    }

    do {
        Show-MemBcdSubMenu
        $choice  = (Read-Host '  Seleziona opzione').Trim().ToLower()
        $changed = $false

        switch ($choice) {
            '1' { Show-MemBcdCurrentState     -ToolName $tName; $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown'); Write-JsonLog }
            '2' { $changed = Invoke-MemoryBcdOptimize  -ToolName $tName; if ($changed) { Write-MemBcdRebootNotice -ToolName $tName }; $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown'); Write-JsonLog }
            '3' { $changed = Invoke-MemoryBcdRestore   -ToolName $tName; if ($changed) { Write-MemBcdRebootNotice -ToolName $tName }; $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown'); Write-JsonLog }
            '4' { $changed = Restore-BcdFromBackup     -ToolName $tName; if ($changed) { Write-MemBcdRebootNotice -ToolName $tName }; $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown'); Write-JsonLog }
            'b' { Write-JsonLog; return }
            default { Write-Host "  [!] Scelta non valida: '$choice'" -ForegroundColor Yellow; Start-Sleep 1 }
        }
    } while ($true)
}

# ════════════════════════════════════════════════════════════════════════════
#  MENU PRINCIPALE
# ════════════════════════════════════════════════════════════════════════════

function Show-MainMenu {
    Clear-Host
    $u = Get-LoggedUser
    Write-Host ''
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host '  |            REMEDIATION TOOLKIT  v2.4                          |' -ForegroundColor Cyan
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host ("  |  Admin    : $($env:USERNAME.PadRight(51))|") -ForegroundColor DarkCyan
    Write-Host ("  |  Utente   : $($u.User.PadRight(51))|")       -ForegroundColor DarkCyan
    Write-Host ("  |  Host     : $($env:COMPUTERNAME.PadRight(51))|") -ForegroundColor DarkCyan
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host '  |                                                                |'
    Write-Host '  |   1  >  TravelHub  -  USB Ethernet NoSafeMode                |'
    Write-Host '  |   2  >  Pulizia Cronologia PowerShell                         |'
    Write-Host '  |   3  >  Pulizia Menu Start & Quick Access                     |'
    Write-Host '  |   4  >  Allineamento SCCM  (sotto-menu)                       |'
    Write-Host '  |   5  >  Install Lenovo System Update + Intel DSA              |'
    Write-Host '  |   6  >  Rimozione Lenovo System Update + Intel DSA            |'
    Write-Host '  |   7  >  Advanced Disk Cleanup                                 |'
    Write-Host '  |   8  >  Ottimizzazione Memoria & BCD                          |'
    Write-Host '  |                                                                |'
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host '  |   X  >  Esci                                                  |' -ForegroundColor DarkGray
    Write-Host '  +================================================================+' -ForegroundColor Cyan
    Write-Host ''
    Write-Host "  Log : $($Script:Cfg.LogFile)" -ForegroundColor DarkGray
    Write-Host "  JSON: $($Script:Cfg.JsonLog)"  -ForegroundColor DarkGray
    if ($Script:Cfg.NoPause) { Write-Host '  [Modalita -NoPause attiva]' -ForegroundColor DarkCyan }
    Write-Host ''
}

function Invoke-Tool {
    param([string]$Choice)
    switch ($Choice) {
        '1' { Invoke-TravelHubNoSafeMode }
        '2' { Invoke-ClearPSHistory }
        '3' { Invoke-StartMenuCleanup }
        '4' { Invoke-SCCMAlignment }
        '5' { Invoke-InstallLenovoIntel }
        '6' { Invoke-RemoveLenovoIntel }
        '7' { Invoke-DiskCleanup }
        '8' { Invoke-MemoryBcdOptimization }
        'x' { return $true }
        default { Write-Host "  [!] Scelta non valida: '$Choice'" -ForegroundColor Yellow; Start-Sleep 1 }
    }
    return $false
}

# ════════════════════════════════════════════════════════════════════════════
#  ENTRY POINT
# ════════════════════════════════════════════════════════════════════════════

Initialize-Environment
Write-Log "=== Remediation Toolkit v2.4  -  Admin: $env:USERNAME@$env:COMPUTERNAME ===" HEAD

if ($Tool -gt 0) {
    $u = Get-LoggedUser
    Write-Log "Modalita diretta: Tool $Tool  -  Utente target: $($u.User)" INFO
    Invoke-Tool -Choice "$Tool"
    Write-JsonLog
    exit 0
}

do {
    Show-MainMenu
    $choice = (Read-Host '  Seleziona opzione').Trim().ToLower()
    $exit   = Invoke-Tool -Choice $choice
} while (-not $exit)

Write-Log '=== Remediation Toolkit terminato ===' HEAD
Write-JsonLog
