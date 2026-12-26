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

$nodeVersion = & node -v
Write-Host "Node.js detecte : $nodeVersion" -ForegroundColor Green

# 2. Installer les dependances uniquement si node_modules n'existe pas
$nodeModulesPath = Join-Path $scriptDir "node_modules"
if (-not (Test-Path $nodeModulesPath)) {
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

$port = 4173
while (-not (Test-LocalPortAvailable -Port $port) -and $port -lt 4220) {
    $port++
}

$url = "http://127.0.0.1:$port"

Write-Host ""
Write-Host "Demarrage du serveur local sur $url ..." -ForegroundColor Cyan
Write-Host "Astuce : gardez cette fenetre ouverte pendant l'utilisation." -ForegroundColor Gray
Write-Host "Appuyez sur Ctrl+C pour arreter l'apercu." -ForegroundColor Gray
Write-Host ""

# 4. Lancer Vite en arriere-plan localement (strictement 127.0.0.1) et ouvrir le navigateur une fois pret
$viteProcess = Start-Process -FilePath "npm.cmd" `
    -ArgumentList @("exec", "--", "vite", "--host", "127.0.0.1", "--port", "$port", "--strictPort") `
    -WorkingDirectory $scriptDir `
    -NoNewWindow `
    -PassThru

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

try {
    Wait-Process -Id $viteProcess.Id
} finally {
    if (-not $viteProcess.HasExited) {
        Stop-Process -Id $viteProcess.Id -Force -ErrorAction SilentlyContinue
    }
}
