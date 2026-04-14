#Requires -Version 5.1
<#
.SYNOPSIS
    Installa o aggiorna i principali strumenti per videoconferenze usando Winget.

.DESCRIPTION
    Lo script verifica se Zoom, Webex, Lifesize, Amazon Chime e Poly Lens
    sono gia' installati. Se presenti li aggiorna, altrimenti li installa.
    Mostra una barra di avanzamento testuale con percentuali e un riepilogo finale.

.NOTES
    Requisiti: Windows 10 1809+ / Windows 11, Winget installato.
    Eseguire come Amministratore per una corretta installazione di sistema.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Configurazione applicazioni
# ---------------------------------------------------------------------------
$Apps = @(
    [PSCustomObject]@{
        Name     = 'Zoom'
        WingetId = 'Zoom.Zoom'
        Icon     = '[Z]'
    },
    [PSCustomObject]@{
        Name     = 'Cisco Webex'
        WingetId = 'Cisco.Webex'
        Icon     = '[W]'
    },
    [PSCustomObject]@{
        Name     = 'Lifesize'
        WingetId = 'Lifesize.Lifesize'
        Icon     = '[L]'
    },
    [PSCustomObject]@{
        Name     = 'Amazon Chime'
        WingetId = 'Amazon.Chime'
        Icon     = '[A]'
    },
    [PSCustomObject]@{
        Name     = 'Poly Lens'
        WingetId = 'Poly.Lens'
        Icon     = '[P]'
    }
)

# ---------------------------------------------------------------------------
# Costanti UI
# ---------------------------------------------------------------------------
$BAR_WIDTH   = 40
$LINE_SEP    = '=' * 60

# ---------------------------------------------------------------------------
# Funzioni di utilita'
# ---------------------------------------------------------------------------

function Write-Header {
    Clear-Host
    Write-Host $LINE_SEP -ForegroundColor Cyan
    Write-Host '   VIDEO CONFERENCE TOOLS - INSTALLER / UPDATER' -ForegroundColor Cyan
    Write-Host $LINE_SEP -ForegroundColor Cyan
    Write-Host ''
}

function Write-ProgressBar {
    param(
        [int]    $Percent,
        [string] $Label = ''
    )

    $filled  = [int][Math]::Round($Percent / 100 * $BAR_WIDTH)
    $empty   = $BAR_WIDTH - $filled
    $bar     = ('#' * $filled) + ('-' * $empty)

    Write-Host -NoNewline "`r  [$bar] $Percent%  $Label          "
}

function Write-StepHeader {
    param([int]$Step, [int]$Total, [string]$AppName, [string]$Icon)

    Write-Host ''
    Write-Host $LINE_SEP -ForegroundColor DarkGray
    Write-Host "  $Icon  App $Step di $Total : $AppName" -ForegroundColor Yellow
    Write-Host $LINE_SEP -ForegroundColor DarkGray
}

function Test-WingetInstalled {
    <#
    .SYNOPSIS Verifica che winget sia disponibile nel PATH.
    #>
    try {
        $null = Get-Command winget -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Get-AppInstallStatus {
    <#
    .SYNOPSIS
        Controlla se un pacchetto Winget e' gia' installato.
    .OUTPUTS
        $true se installato, $false altrimenti.
    #>
    param([string]$WingetId)

    $output = winget list --id $WingetId --exact 2>&1 | Out-String
    # winget list restituisce il nome del pacchetto se trovato
    return ($output -match [regex]::Escape($WingetId))
}

function Invoke-WingetOperation {
    <#
    .SYNOPSIS
        Esegue install o upgrade per un pacchetto e restituisce l'esito.
    .OUTPUTS
        [PSCustomObject] con proprieta' Success (bool) e Message (string).
    #>
    param(
        [string] $WingetId,
        [string] $Operation   # 'install' o 'upgrade'
    )

    $args = @(
        $Operation,
        '--id', $WingetId,
        '--exact',
        '--silent',
        '--accept-package-agreements',
        '--accept-source-agreements'
    )

    $output  = & winget @args 2>&1 | Out-String
    $success = ($LASTEXITCODE -eq 0)

    # Winget puo' restituire 0x8A15002B (no update needed) come "successo"
    if ($output -match 'No applicable update found' -or
        $output -match 'No newer package versions are available') {
        return [PSCustomObject]@{ Success = $true; Message = 'Gia'' aggiornato' }
    }

    if ($success) {
        $verb = if ($Operation -eq 'install') { 'Installato' } else { 'Aggiornato' }
        return [PSCustomObject]@{ Success = $true; Message = $verb }
    }

    # Prova a estrarre un messaggio di errore leggibile
    $errLine = ($output -split "`n" | Where-Object { $_ -match 'error|failed|errore' } | Select-Object -First 1).Trim()
    if (-not $errLine) { $errLine = "Codice uscita: $LASTEXITCODE" }

    return [PSCustomObject]@{ Success = $false; Message = "ERRORE - $errLine" }
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

Write-Header

# -- Verifica prerequisito winget ------------------------------------------
if (-not (Test-WingetInstalled)) {
    Write-Host '  [ERRORE] Winget non trovato. Installa "App Installer" dal Microsoft Store.' -ForegroundColor Red
    exit 1
}

Write-Host '  Winget rilevato. Avvio elaborazione...' -ForegroundColor Green
Write-Host ''

# ---------------------------------------------------------------------------
# Raccolta risultati
# ---------------------------------------------------------------------------
$Results = [System.Collections.Generic.List[PSCustomObject]]::new()

$totalApps = $Apps.Count

for ($i = 0; $i -lt $totalApps; $i++) {
    $app      = $Apps[$i]
    $stepNum  = $i + 1

    Write-StepHeader -Step $stepNum -Total $totalApps -AppName $app.Name -Icon $app.Icon

    # -- Avanzamento globale -----------------------------------------------
    $globalPct = [int][Math]::Round(($i / $totalApps) * 100)
    Write-ProgressBar -Percent $globalPct -Label 'Analisi in corso...'
    Start-Sleep -Milliseconds 300   # pausa estetica

    # -- Verifica installazione --------------------------------------------
    Write-Host ''
    Write-Host "  Verifica stato installazione..." -ForegroundColor Gray

    $isInstalled = Get-AppInstallStatus -WingetId $app.WingetId
    $operation   = if ($isInstalled) { 'upgrade' } else { 'install' }
    $verb        = if ($isInstalled) { 'AGGIORNAMENTO' } else { 'INSTALLAZIONE' }
    $statusColor = if ($isInstalled) { 'Cyan' } else { 'Magenta' }

    Write-Host "  Stato  : $(if ($isInstalled) { 'GIA'' INSTALLATA - avvio aggiornamento' } else { 'NON INSTALLATA - avvio installazione' })" -ForegroundColor $statusColor

    # -- Simulazione avanzamento (25% -> 75%) durante operazione -----------
    $bgJob = Start-Job -ScriptBlock {
        param($Id, $Op)
        & winget $Op --id $Id --exact --silent `
              --accept-package-agreements `
              --accept-source-agreements 2>&1
    } -ArgumentList $app.WingetId, $operation

    Write-Host "  Azione : $verb in corso..." -ForegroundColor White

    $tick = 25
    while ($bgJob.State -eq 'Running') {
        if ($tick -lt 90) { $tick += 3 }
        Write-ProgressBar -Percent $tick -Label "$verb..."
        Start-Sleep -Milliseconds 500
    }

    # Recupera output e codice uscita
    $jobOutput   = Receive-Job -Job $bgJob | Out-String
    $jobExitCode = $bgJob.ChildJobs[0].JobStateInfo.Reason
    Remove-Job -Job $bgJob -Force

    # -- Determina esito manualmente (job non espone $LASTEXITCODE) --------
    $noUpdate = $jobOutput -match 'No applicable update found' -or
                $jobOutput -match 'No newer package versions are available' -or
                $jobOutput -match 'nessun aggiornamento'

    $installOk = $jobOutput -match 'Successfully installed' -or
                 $jobOutput -match 'installato correttamente' -or
                 $jobOutput -match 'upgrade' -or
                 $noUpdate

    # Fallback: controlla se ora e' installata
    if (-not $installOk) {
        $installOk = Get-AppInstallStatus -WingetId $app.WingetId
    }

    Write-ProgressBar -Percent 100 -Label 'Completato!'
    Write-Host ''

    if ($installOk) {
        $msg = if ($noUpdate) { 'Gia'' aggiornato (nessuna nuova versione)' } `
               elseif ($isInstalled) { 'Aggiornato con successo' } `
               else { 'Installato con successo' }
        Write-Host "  Risultato: $msg" -ForegroundColor Green
        $Results.Add([PSCustomObject]@{
            App     = $app.Name
            Status  = if ($isInstalled) { 'AGGIORNATA' } else { 'INSTALLATA' }
            Success = $true
        })
    } else {
        $errLine = ($jobOutput -split "`n" |
                    Where-Object { $_ -match 'error|failed|errore' } |
                    Select-Object -First 1).Trim()
        if (-not $errLine) { $errLine = 'Errore sconosciuto (vedi log winget)' }
        Write-Host "  Risultato: ERRORE - $errLine" -ForegroundColor Red
        $Results.Add([PSCustomObject]@{
            App     = $app.Name
            Status  = 'ERRORE'
            Success = $false
        })
    }

    Start-Sleep -Milliseconds 400
}

# ---------------------------------------------------------------------------
# Avanzamento globale al 100%
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host $LINE_SEP -ForegroundColor DarkGray
Write-Host '  Elaborazione completata!' -ForegroundColor Yellow
Write-ProgressBar -Percent 100 -Label 'Tutte le app elaborate'
Write-Host ''

# ---------------------------------------------------------------------------
# Riepilogo finale
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host $LINE_SEP -ForegroundColor Cyan
Write-Host '   RIEPILOGO INSTALLAZIONI' -ForegroundColor Cyan
Write-Host $LINE_SEP -ForegroundColor Cyan
Write-Host ''

$colW = 25
Write-Host ('  {0,-' + $colW + '} {1}') -f 'Applicazione', 'Stato' -ForegroundColor White
Write-Host ('  ' + ('-' * ($colW + 16))) -ForegroundColor DarkGray

foreach ($r in $Results) {
    $color = if ($r.Success) { 'Green' } else { 'Red' }
    $icon  = if ($r.Success) { '[OK]' } else { '[!!]' }
    Write-Host ('  {0,-' + $colW + '} {1} {2}') -f $r.App, $icon, $r.Status -ForegroundColor $color
}

Write-Host ''

$ok   = ($Results | Where-Object { $_.Success }).Count
$fail = ($Results | Where-Object { -not $_.Success }).Count

Write-Host "  Totale  : $($Results.Count) app elaborate" -ForegroundColor White
Write-Host "  Successi: $ok" -ForegroundColor Green
if ($fail -gt 0) {
    Write-Host "  Errori  : $fail  (controlla i messaggi sopra)" -ForegroundColor Red
}

Write-Host ''
Write-Host $LINE_SEP -ForegroundColor Cyan
Write-Host '  Script terminato.' -ForegroundColor Cyan
Write-Host $LINE_SEP -ForegroundColor Cyan
Write-Host ''
