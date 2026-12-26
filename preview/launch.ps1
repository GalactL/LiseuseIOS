$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $scriptDir

Write-Host ""
Write-Host "============================================================" -ForegroundColor DarkYellow
Write-Host "  Liseuse — Apercu interactif iPhone (Windows)" -ForegroundColor Yellow
Write-Host "  100 % local — aucun fichier n'est envoye sur Internet" -ForegroundColor Gray
Write-Host "============================================================" -ForegroundColor DarkYellow
Write-Host ""

# 1. Verifier Node.js et npm
$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
$npmCmd = Get-Command npm -ErrorAction SilentlyContinue

if (-not $nodeCmd -or -not $npmCmd) {
    Write-Host "[Erreur] Node.js (avec npm) est requis pour lancer l'apercu local." -ForegroundColor Red
    Write-Host "Installez la version LTS de Node.js depuis : https://nodejs.org/" -ForegroundColor White
    Write-Host "Puis double-cliquez a nouveau sur Lancer-Liseuse-Preview.bat." -ForegroundColor Gray
    Write-Host ""
    Read-Host "Appuyez sur Entree pour fermer cette fenetre"
    exit 1
}

$nodeExe = $nodeCmd.Source
if ([string]::IsNullOrWhiteSpace($nodeExe)) {
    $nodeExe = $nodeCmd.Path
}

$nodeVersion = & $nodeExe -v
Write-Host "Node.js detecte : $nodeVersion" -ForegroundColor Green

# 2. Installer les dependances uniquement si node_modules ou Vite n'existe pas
$nodeModulesPath = Join-Path $scriptDir "node_modules"
$viteBin = Join-Path $scriptDir "node_modules\vite\bin\vite.js"
if (-not (Test-Path $nodeModulesPath) -or -not (Test-Path $viteBin)) {
    Write-Host ""
    Write-Host "Premiere execution : installation locale des dependances (npm install)..." -ForegroundColor Cyan
    & npm install
    if ($LASTEXITCODE -ne 0) {
        Write-Host ""
        Write-Host "[Erreur] L'installation des dependances a echoue." -ForegroundColor Red
        Read-Host "Appuyez sur Entree pour fermer cette fenetre"
        exit 1
    }
    Write-Host "Dependances installees avec succes." -ForegroundColor Green
}

if (-not (Test-Path $viteBin)) {
    Write-Host "[Erreur] Entree locale Vite introuvable : $viteBin" -ForegroundColor Red
    Read-Host "Appuyez sur Entree pour fermer cette fenetre"
    exit 1
}

# 3. Trouver un port libre sur 127.0.0.1 a partir de 4173
function Test-LocalPortAvailable {
    param([int]$Port)
    $listener = $null
    try {
        $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
        $listener.Start()
        return $true
    } catch {
        return $false
    } finally {
        if ($listener -ne $null) {
            $listener.Stop()
        }
    }
}

function Invoke-TaskKillTree {
    param([int]$TargetPid)
    if ($TargetPid -le 0) {
        return
    }
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & taskkill /PID $TargetPid /T /F 2>$null | Out-Null
    } catch {
        # Fallback gere par l'appelant
    } finally {
        $ErrorActionPreference = $previousPreference
    }
}

function Get-LocalPortListeningPids {
    param([int]$Port)
    $pids = @()

    if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
        try {
            $conns = Get-NetTCPConnection -LocalAddress '127.0.0.1' -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
            if ($conns) {
                $pids = @($conns | Select-Object -ExpandProperty OwningProcess -Unique)
            }
        } catch {
            $pids = @()
        }
    }

    if ($pids.Count -eq 0) {
        $previousPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $netstatLines = & netstat.exe -ano -p tcp 2>$null
            foreach ($line in $netstatLines) {
                if ($line -match "^\s*TCP\s+127\.0\.0\.1:$Port\s+\S+\s+LISTENING\s+(\d+)\s*$") {
                    $pids += [int]$Matches[1]
                }
            }
            $pids = @($pids | Select-Object -Unique)
        } catch {
            $pids = @()
        } finally {
            $ErrorActionPreference = $previousPreference
        }
    }

    return $pids
}

function Stop-ViteProcessTree {
    param(
        [System.Diagnostics.Process]$Process,
        [int]$Port
    )

    if ($null -ne $Process) {
        Invoke-TaskKillTree -TargetPid $Process.Id
        try {
            if (-not $Process.HasExited) {
                Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
            }
        } catch {
            # Ignore si le processus est deja arrete
        }
    }

    # Verifier qu'aucun node.exe ne reste lie au port local
    $deadline = (Get-Date).AddSeconds(3)
    while ((Get-Date) -lt $deadline) {
        if (Test-LocalPortAvailable -Port $Port) {
            return
        }

        $boundPids = Get-LocalPortListeningPids -Port $Port
        foreach ($owningPid in $boundPids) {
            $proc = Get-Process -Id $owningPid -ErrorAction SilentlyContinue
            if ($null -ne $proc -and $proc.ProcessName -ieq 'node') {
                Invoke-TaskKillTree -TargetPid $owningPid
                Stop-Process -Id $owningPid -Force -ErrorAction SilentlyContinue
            }
        }

        if (Test-LocalPortAvailable -Port $Port) {
            return
        }
        Start-Sleep -Milliseconds 150
    }
}

$port = 4173
while (-not (Test-LocalPortAvailable -Port $port) -and $port -lt 4220) {
    $port++
}

if (-not (Test-LocalPortAvailable -Port $port)) {
    Write-Host "[Erreur] Aucun port local libre trouve entre 4173 et 4220 sur 127.0.0.1." -ForegroundColor Red
    Read-Host "Appuyez sur Entree pour fermer cette fenetre"
    exit 1
}

$url = "http://127.0.0.1:$port"

Write-Host ""
Write-Host "Demarrage du serveur local sur $url ..." -ForegroundColor Cyan
Write-Host "Astuce : gardez cette fenetre ouverte pendant l'utilisation." -ForegroundColor Gray
Write-Host "Appuyez sur Ctrl+C pour arreter l'apercu." -ForegroundColor Gray
Write-Host ""

# 4. Lancer node.exe directement sur vite.js (strictement 127.0.0.1) et nettoyer l'arbre de processus dans finally
$viteBinArg = if ($viteBin -match '\s') { '"{0}"' -f $viteBin } else { $viteBin }
$viteProcess = Start-Process -FilePath $nodeExe `
    -ArgumentList @($viteBinArg, "--host", "127.0.0.1", "--port", "$port", "--strictPort") `
    -WorkingDirectory $scriptDir `
    -NoNewWindow `
    -PassThru

try {
    $ready = $false
    for ($i = 0; $i -lt 45; $i++) {
        if ($viteProcess.HasExited) {
            break
        }
        try {
            $tcp = New-Object System.Net.Sockets.TcpClient
            $tcp.Connect("127.0.0.1", $port)
            $tcp.Close()
            $ready = $true
            break
        } catch {
            Start-Sleep -Milliseconds 350
        }
    }

    if ($ready) {
        Write-Host "Apercu pret : ouverture de $url dans votre navigateur..." -ForegroundColor Green
        Write-Host "Mode 100 % local — aucun fichier n'est envoye sur Internet." -ForegroundColor Gray
        Start-Process $url
    } elseif (-not $viteProcess.HasExited) {
        Write-Host "Le serveur demarre encore. Ouvrez manuellement : $url" -ForegroundColor Yellow
    } else {
        Write-Host "[Erreur] Le serveur local s'est arrete de maniere inattendue." -ForegroundColor Red
        Read-Host "Appuyez sur Entree pour fermer cette fenetre"
        exit 1
    }

    Wait-Process -Id $viteProcess.Id -ErrorAction SilentlyContinue
} finally {
    Stop-ViteProcessTree -Process $viteProcess -Port $port
}
