# Voice Chat Stack Installer
# Windows 11 - PowerShell 5.1+
#
# Installs: Docker Desktop check + Ollama + Python venv for router +
# 3 Docker containers (open-webui, kokoro-fastapi, openedai-speech) +
# openedai-speech config override + desktop launchers.
#
# Usage:
#   Right-click install.ps1 -> Run with PowerShell
#   (Or from an elevated PowerShell: .\install.ps1)
#
# Idempotent: re-running skips already-done steps.

param(
    [switch]$SkipSystemCheck,
    [switch]$SkipPrereqCheck,
    [switch]$NoDesktopShortcuts,
    [switch]$ForceContinue
)

$ErrorActionPreference = 'Stop'
$script:InstallerRoot = $PSScriptRoot
$script:ArtifactsDir = Join-Path $InstallerRoot 'artifacts'
$script:RouterTargetDir = Join-Path $env:USERPROFILE 'voice-language-router'
$script:DesktopDir = [Environment]::GetFolderPath('Desktop')
$script:DockerExe = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
$script:OllamaExe = Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe'

# Ensure Docker Desktop's credential helpers are findable when docker.exe pulls.
$dockerBin = 'C:\Program Files\Docker\Docker\resources\bin'
if ((Test-Path $dockerBin) -and -not ($env:Path -split ';' -contains $dockerBin)) {
    $env:Path = "$env:Path;$dockerBin"
}

$script:StartTime = Get-Date
$script:StepTotal = 8
$script:StepCurrent = 0
$script:StepNames = @(
    'Prerequisite kontrolleri',
    'Docker daemon',
    'Docker imajlari indir (~10 GB, ilk seferinde yavas)',
    'Container olustur',
    'openedai-speech voice config deploy',
    'Ollama qwen3:8b modeli indir (~5 GB)',
    'Language router Python venv + deps',
    'Masaustu launcherlari'
)
$script:StepResults = [System.Collections.ArrayList]::new()

function Write-Banner($title) {
    $line = '=' * 64
    Write-Host ''
    Write-Host $line -ForegroundColor Cyan
    Write-Host "  $title" -ForegroundColor Cyan
    Write-Host $line -ForegroundColor Cyan
}

function Start-Step($index) {
    $script:StepCurrent = $index
    $name = $script:StepNames[$index - 1]
    $pct = [int](($index - 1) / $script:StepTotal * 100)
    $line = '-' * 64
    Write-Host ''
    Write-Host $line -ForegroundColor DarkCyan
    Write-Host ("  [{0}/{1}] ({2,3}%) {3}" -f $index, $script:StepTotal, $pct, $name) -ForegroundColor Cyan
    Write-Host $line -ForegroundColor DarkCyan
}

function Finish-Step($status, $detail = '') {
    $icon = switch ($status) {
        'ok'   { '[OK]' }
        'skip' { '[SKIP]' }
        'warn' { '[WARN]' }
        default { '[OK]' }
    }
    $color = switch ($status) {
        'ok'   { 'Green' }
        'skip' { 'DarkGray' }
        'warn' { 'Yellow' }
        default { 'Green' }
    }
    $msg = if ($detail) { "  $icon $detail" } else { "  $icon" }
    Write-Host $msg -ForegroundColor $color
    [void]$script:StepResults.Add([pscustomobject]@{
        Step   = $script:StepCurrent
        Name   = $script:StepNames[$script:StepCurrent - 1]
        Status = $status
        Detail = $detail
    })
}

function Write-Info($msg)  { Write-Host "    $msg" -ForegroundColor Gray }
function Write-Ok($msg)    { Write-Host "    [OK] $msg" -ForegroundColor Green }
function Write-Warn($msg)  { Write-Host "    [WARN] $msg" -ForegroundColor Yellow }
function Write-Skip($msg)  { Write-Host "    [SKIP] $msg" -ForegroundColor DarkGray }
function Write-Err($msg)   { Write-Host "    [ERROR] $msg" -ForegroundColor Red }

# --------------------------------------------------------------------
# Pre-flight system requirements
# --------------------------------------------------------------------

function New-Check([string]$name, [string]$need, [string]$have, [string]$status) {
    return [pscustomobject]@{
        Name   = $name
        Need   = $need
        Have   = $have
        Status = $status  # OK / WARN / FAIL
    }
}

function Test-SystemRequirements {
    $line = '-' * 64
    Write-Host ''
    Write-Host $line -ForegroundColor DarkCyan
    Write-Host '  [0/8] PRE-FLIGHT SISTEM KONTROLU' -ForegroundColor Cyan
    Write-Host $line -ForegroundColor DarkCyan

    $checks = [System.Collections.ArrayList]::new()

    # ----- Windows version -----
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        $winName = $os.Caption
        $winBuild = [int]($os.BuildNumber)
        $winStatus = if ($winBuild -ge 22000) { 'OK' } elseif ($winBuild -ge 19041) { 'WARN' } else { 'FAIL' }
        [void]$checks.Add((New-Check 'Windows' 'Win 11 (build 22000+)' "$winName (build $winBuild)" $winStatus))
    } catch {
        [void]$checks.Add((New-Check 'Windows' 'Win 11' 'bilinmiyor' 'WARN'))
    }

    # ----- Architecture -----
    $arch = $env:PROCESSOR_ARCHITECTURE
    $archStatus = if ($arch -eq 'AMD64') { 'OK' } else { 'FAIL' }
    [void]$checks.Add((New-Check 'Mimari' 'x64 (AMD64)' $arch $archStatus))

    # ----- PowerShell -----
    $psv = $PSVersionTable.PSVersion
    $psStatus = if ($psv.Major -ge 5) { 'OK' } else { 'FAIL' }
    [void]$checks.Add((New-Check 'PowerShell' '5.1+' "$($psv.Major).$($psv.Minor).$($psv.Build)" $psStatus))

    # ----- CPU cores -----
    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        $cores = [int]$cs.NumberOfLogicalProcessors
        $ramBytes = [int64]$cs.TotalPhysicalMemory
    } catch {
        $cores = 0
        $ramBytes = 0
    }
    $coreStatus = if ($cores -ge 4) { 'OK' } elseif ($cores -ge 2) { 'WARN' } else { 'FAIL' }
    [void]$checks.Add((New-Check 'CPU cekirdek' '4+ logical core' "$cores cekirdek" $coreStatus))

    # ----- RAM -----
    $ramGB = [math]::Round($ramBytes / 1GB, 1)
    $ramStatus = if ($ramGB -ge 16) { 'OK' } elseif ($ramGB -ge 8) { 'WARN' } else { 'FAIL' }
    [void]$checks.Add((New-Check 'RAM' '16 GB (min 8)' "$ramGB GB" $ramStatus))

    # ----- Disk free -----
    $sysDrive = ($env:SystemDrive).TrimEnd(':')
    try {
        $drive = Get-PSDrive -Name $sysDrive -PSProvider FileSystem -ErrorAction Stop
        $freeGB = [math]::Round($drive.Free / 1GB, 1)
    } catch {
        $freeGB = 0
    }
    $diskStatus = if ($freeGB -ge 25) { 'OK' } elseif ($freeGB -ge 15) { 'WARN' } else { 'FAIL' }
    [void]$checks.Add((New-Check "Disk ${sysDrive}:" '25 GB bos alan' "$freeGB GB bos" $diskStatus))

    # ----- GPU / VRAM -----
    $gpuName = 'yok'
    $gpuVramGB = 0
    $gpuStatus = 'FAIL'
    try {
        $smi = & nvidia-smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>&1
        if ($LASTEXITCODE -eq 0 -and $smi) {
            $first = ($smi | Select-Object -First 1) -as [string]
            $parts = $first -split ',' | ForEach-Object { $_.Trim() }
            if ($parts.Count -ge 2) {
                $gpuName = $parts[0]
                $gpuVramGB = [math]::Round([int]$parts[1] / 1024, 1)
                $gpuStatus = if ($gpuVramGB -ge 8) { 'OK' } elseif ($gpuVramGB -ge 6) { 'WARN' } else { 'FAIL' }
            }
        }
    } catch { }
    $gpuHave = if ($gpuName -ne 'yok') { "$gpuName ($gpuVramGB GB)" } else { 'NVIDIA GPU yok / driver eksik' }
    [void]$checks.Add((New-Check 'NVIDIA GPU' 'CUDA + 8 GB VRAM (min 6)' $gpuHave $gpuStatus))

    # ----- WSL2 -----
    $wslStatus = 'FAIL'
    $wslHave = 'kurulu degil'
    try {
        $wslRaw = & wsl.exe --status 2>&1
        if ($LASTEXITCODE -eq 0) {
            $joined = $wslRaw -join [char]0
            # Drop the NUL bytes that PowerShell inserts between UTF-16 chars
            $joined = $joined -replace [char]0, ''
            if ($joined -match 'Default Version\s*:\s*2' -or $joined -match '2') {
                $wslStatus = 'OK'
                $wslHave = 'WSL2 aktif'
            } else {
                $wslStatus = 'WARN'
                $wslHave = 'WSL1 (v2 gerekli)'
            }
        }
    } catch { }
    [void]$checks.Add((New-Check 'WSL2' 'WSL2 aktif' $wslHave $wslStatus))

    # ----- Print table -----
    Write-Host ''
    $fmt = '  {0,-14}  {1,-28}  {2,-38}  [{3}]'
    Write-Host ('  {0,-14}  {1,-28}  {2,-38}  {3}' -f 'Component', 'Gereksinim', 'Sistem', 'Durum') -ForegroundColor White
    Write-Host ('  {0,-14}  {1,-28}  {2,-38}  {3}' -f ('-' * 14), ('-' * 28), ('-' * 38), '------') -ForegroundColor DarkGray
    foreach ($c in $checks) {
        $have = if ($c.Have.Length -gt 38) { $c.Have.Substring(0, 35) + '...' } else { $c.Have }
        $color = switch ($c.Status) {
            'OK'   { 'Green' }
            'WARN' { 'Yellow' }
            'FAIL' { 'Red' }
        }
        Write-Host ($fmt -f $c.Name, $c.Need, $have, $c.Status) -ForegroundColor $color
    }
    Write-Host ''

    # ----- Decision -----
    $fails = ($checks | Where-Object { $_.Status -eq 'FAIL' }).Count
    $warns = ($checks | Where-Object { $_.Status -eq 'WARN' }).Count

    if ($fails -gt 0) {
        Write-Err "Kritik $fails adet kontrol basarisiz."
        Write-Host '  Kurulum bu sistemde calismayacak veya stabil olmayacak.' -ForegroundColor Red
        Write-Host '  FAIL olan satirlari duzelt ve scripti tekrar calistir.' -ForegroundColor Red
        Write-Host ''
        if (-not $ForceContinue) {
            $ans = Read-Host 'Yine de devam et? (e/h)'
            if ($ans -notmatch '^[eEyY]') { exit 1 }
            Write-Warn 'Kullanici --force ile devam ediyor; riski kabul etti.'
        }
    } elseif ($warns -gt 0) {
        Write-Warn "$warns uyari var. Kurulum devam edebilir ama performans sinirli olabilir."
    } else {
        Write-Ok 'Tum sistem kontrolleri gecti.'
    }
    Write-Host ''
}

function Test-Command($cmd) {
    $null -ne (Get-Command $cmd -ErrorAction SilentlyContinue)
}

function Invoke-Docker {
    param([Parameter(ValueFromRemainingArguments)] $DockerArgs)
    & $script:DockerExe @DockerArgs
}

# --------------------------------------------------------------------
# Prerequisite checks
# --------------------------------------------------------------------

function Test-Prerequisites {
    Start-Step 1
    $missing = @()

    # Docker Desktop
    if (Test-Path $script:DockerExe) {
        Write-Ok "Docker Desktop present at $script:DockerExe"
    } else {
        Write-Err 'Docker Desktop NOT found.'
        $missing += 'Docker.DockerDesktop'
    }

    # Ollama
    if (Test-Path $script:OllamaExe) {
        Write-Ok "Ollama present at $script:OllamaExe"
    } else {
        Write-Err 'Ollama NOT found.'
        $missing += 'Ollama.Ollama'
    }

    # Python 3.10+
    $pythonCmd = $null
    foreach ($candidate in @('python', 'py', 'python3')) {
        if (Test-Command $candidate) {
            try {
                $ver = (& $candidate --version 2>&1) -replace '^Python\s+', ''
                $major, $minor = $ver.Split('.')[0..1]
                if ([int]$major -ge 3 -and [int]$minor -ge 10) {
                    $pythonCmd = $candidate
                    Write-Ok "Python $ver found ($candidate)"
                    break
                }
            } catch { }
        }
    }
    if (-not $pythonCmd) {
        Write-Err 'Python 3.10+ NOT found.'
        $missing += 'Python.Python.3.12'
    }
    $script:PythonCmd = $pythonCmd

    # NVIDIA GPU (warning only)
    try {
        $gpu = & nvidia-smi --query-gpu=name,memory.total --format=csv,noheader 2>&1 | Select-Object -First 1
        Write-Ok "GPU: $gpu"
    } catch {
        Write-Warn 'nvidia-smi not available. Containers need CUDA GPU; CPU-only will fail.'
    }

    if ($missing.Count -gt 0) {
        Write-Host ''
        Write-Warn 'Eksik bilesenler var. Kurmak icin:'
        foreach ($pkg in $missing) {
            Write-Host "    winget install $pkg" -ForegroundColor Yellow
        }
        Write-Host ''
        Write-Warn 'Docker Desktop kurulumundan sonra bilgisayari yeniden baslatman'
        Write-Warn 'gerekebilir (WSL2 + NVIDIA container toolkit icin).'
        $answer = Read-Host 'Simdi winget ile kurmayi dene? (e/h)'
        if ($answer -match '^[eEyY]') {
            foreach ($pkg in $missing) {
                Write-Host "`n  Installing $pkg ..."
                & winget install --id $pkg --silent --accept-package-agreements --accept-source-agreements
            }
            Write-Warn "Kurulum bitince bu script'i tekrar calistir."
            exit 0
        } else {
            Write-Err 'Kurulum iptal edildi.'
            exit 1
        }
    }
}

# --------------------------------------------------------------------
# Docker daemon
# --------------------------------------------------------------------

function Start-DockerIfNeeded {
    Start-Step 2
    try {
        & $script:DockerExe info 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Ok 'Docker daemon running.'
            return
        }
    } catch { }

    Write-Warn 'Docker daemon down. Starting Docker Desktop...'
    $dd = 'C:\Program Files\Docker\Docker\Docker Desktop.exe'
    if (Test-Path $dd) {
        Start-Process $dd
    }
    $waited = 0
    while ($waited -lt 120) {
        Start-Sleep -Seconds 3
        $waited += 3
        & $script:DockerExe info 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Ok "Docker daemon ready after ${waited}s."
            return
        }
        Write-Host "    waiting... ($waited s)" -ForegroundColor DarkGray
    }
    throw 'Docker daemon did not come up within 120s.'
}

# --------------------------------------------------------------------
# Docker images + containers
# --------------------------------------------------------------------

$script:Images = @(
    'ghcr.io/open-webui/open-webui:cuda',
    'ghcr.io/remsky/kokoro-fastapi-gpu:latest',
    'ghcr.io/matatonic/openedai-speech:latest'
)

function Pull-Images {
    Start-Step 3
    $i = 0
    foreach ($img in $script:Images) {
        $i++
        Write-Info "[$i/$($script:Images.Count)] pulling $img"
        Invoke-Docker pull $img
    }
    Write-Ok 'Tum imajlar hazir.'
}

function Test-Container($name) {
    $out = & $script:DockerExe ps -a --format '{{.Names}}' 2>&1
    return $out -contains $name
}

function Create-Containers {
    Start-Step 4

    # open-webui volume (Open-WebUI stores its DB/config here)
    & $script:DockerExe volume create open-webui 2>&1 | Out-Null

    if (Test-Container 'open-webui') {
        Write-Skip 'open-webui already exists.'
    } else {
        Invoke-Docker run -d `
            --name open-webui `
            --restart no `
            --gpus all `
            -p 3000:8080 `
            -v open-webui:/app/backend/data `
            -e WHISPER_MODEL=base `
            $script:Images[0]
        Write-Ok 'open-webui created (port 3000).'
    }

    if (Test-Container 'kokoro-fastapi') {
        Write-Skip 'kokoro-fastapi already exists.'
    } else {
        Invoke-Docker run -d `
            --name kokoro-fastapi `
            --restart no `
            --gpus all `
            -p 8880:8880 `
            -e USE_GPU=true `
            -e DOWNLOAD_MODEL=true `
            -e DEVICE=gpu `
            $script:Images[1]
        Write-Ok 'kokoro-fastapi created (port 8880).'
    }

    # openedai-speech volumes
    & $script:DockerExe volume create openedai-speech-config 2>&1 | Out-Null
    & $script:DockerExe volume create openedai-speech-voices 2>&1 | Out-Null

    if (Test-Container 'openedai-speech') {
        Write-Skip 'openedai-speech already exists.'
    } else {
        Invoke-Docker run -d `
            --name openedai-speech `
            --restart no `
            --gpus all `
            -p 8000:8000 `
            -v openedai-speech-config:/app/config `
            -v openedai-speech-voices:/app/voices `
            -e COQUI_TOS_AGREED=1 `
            -e TTS_HOME=voices `
            -e HF_HOME=voices `
            $script:Images[2]
        Write-Ok 'openedai-speech created (port 8000).'
    }

    # Make sure all three are running
    Invoke-Docker start open-webui kokoro-fastapi openedai-speech | Out-Null
    Write-Ok 'Containers started.'
}

function Deploy-VoiceConfig {
    Start-Step 5
    $yaml = Join-Path $script:ArtifactsDir 'openedai-speech\voice_to_speaker.yaml'
    if (-not (Test-Path $yaml)) {
        throw "Missing: $yaml"
    }
    # Wait for openedai-speech to be running
    $ready = $false
    for ($i = 0; $i -lt 10; $i++) {
        $state = (Invoke-Docker inspect openedai-speech --format '{{.State.Status}}').Trim()
        if ($state -eq 'running') { $ready = $true; break }
        Start-Sleep -Seconds 2
    }
    if (-not $ready) { Write-Warn 'openedai-speech not running yet; config copy may fail.' }

    Invoke-Docker cp $yaml "openedai-speech:/app/config/voice_to_speaker.yaml"
    Invoke-Docker restart openedai-speech | Out-Null
    Write-Ok 'voice_to_speaker.yaml deployed and openedai-speech restarted.'
}

# --------------------------------------------------------------------
# Ollama model
# --------------------------------------------------------------------

function Pull-OllamaModel {
    Start-Step 6

    # Ensure Ollama server is running (the tray app starts the daemon)
    $trayApp = Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama app.exe'
    $ollamaRunning = Get-Process -Name 'ollama app' -ErrorAction SilentlyContinue
    if (-not $ollamaRunning -and (Test-Path $trayApp)) {
        Write-Info 'Ollama tray app baslatiliyor...'
        Start-Process $trayApp
        Start-Sleep -Seconds 5
    }

    # Wait for daemon (ollama list is the canonical readiness check)
    Write-Info 'Ollama daemon hazirlik kontrolu (port 11434)...'
    $ready = $false
    for ($i = 0; $i -lt 20; $i++) {
        $listOut = & $script:OllamaExe list 2>&1
        if ($LASTEXITCODE -eq 0) { $ready = $true; break }
        Start-Sleep -Seconds 2
    }
    if (-not $ready) {
        throw 'Ollama daemon did not respond (ollama list failed after 40s).'
    }

    # Check if qwen3:8b already pulled
    $listOut = & $script:OllamaExe list 2>&1
    $hasQwen = $listOut -match '^qwen3:8b'
    if ($hasQwen) {
        Write-Skip 'qwen3:8b zaten mevcut.'
    } else {
        Write-Info 'qwen3:8b indiriliyor (~5 GB, birkac dakika surebilir)...'
        & $script:OllamaExe pull qwen3:8b
        if ($LASTEXITCODE -ne 0) { throw "ollama pull failed (exit $LASTEXITCODE)" }
        Write-Ok 'qwen3:8b indirildi.'
    }
}

# --------------------------------------------------------------------
# Router (Python venv)
# --------------------------------------------------------------------

function Install-Router {
    Start-Step 7
    $src = Join-Path $script:ArtifactsDir 'voice-language-router'
    if (-not (Test-Path $script:RouterTargetDir)) {
        New-Item -ItemType Directory -Path $script:RouterTargetDir | Out-Null
    }
    Copy-Item (Join-Path $src 'main.py') $script:RouterTargetDir -Force
    Copy-Item (Join-Path $src 'requirements.txt') $script:RouterTargetDir -Force
    Copy-Item (Join-Path $src 'start.bat') $script:RouterTargetDir -Force
    Write-Ok "Router files copied to $script:RouterTargetDir"

    $venv = Join-Path $script:RouterTargetDir '.venv'
    if (-not (Test-Path (Join-Path $venv 'Scripts\python.exe'))) {
        Write-Host '    Creating venv...'
        & $script:PythonCmd -m venv $venv
    } else {
        Write-Skip 'venv already exists.'
    }

    $vpy = Join-Path $venv 'Scripts\python.exe'
    Write-Host '    Installing dependencies (lingua ~300 MB, pyloudnorm, etc.)...'
    & $vpy -m pip install --upgrade pip --quiet
    & $vpy -m pip install -r (Join-Path $script:RouterTargetDir 'requirements.txt') --quiet
    Write-Ok 'Router deps installed.'
}

# --------------------------------------------------------------------
# Desktop launchers
# --------------------------------------------------------------------

function Install-Launchers {
    Start-Step 8
    if ($NoDesktopShortcuts) {
        Write-Skip 'Desktop launcher kopyalama -NoDesktopShortcuts flag ile atlandi.'
        return
    }
    $src = Join-Path $script:ArtifactsDir 'desktop'
    Copy-Item (Join-Path $src 'Start-VoiceChat.bat') $script:DesktopDir -Force
    Copy-Item (Join-Path $src 'Stop-VoiceChat.bat')  $script:DesktopDir -Force
    Write-Ok "Start-VoiceChat.bat + Stop-VoiceChat.bat -> $script:DesktopDir"
}

# --------------------------------------------------------------------
# Disable auto-start (optional housekeeping)
# --------------------------------------------------------------------

# --------------------------------------------------------------------
# Post-install component status + manual steps
# --------------------------------------------------------------------

function Test-ComponentStatus {
    $rows = @()
    $ports = @(
        @{ name = 'open-webui'; port = 3000 },
        @{ name = 'openedai-speech'; port = 8000 },
        @{ name = 'kokoro-fastapi'; port = 8880 },
        @{ name = 'Ollama'; port = 11434 }
    )
    foreach ($p in $ports) {
        try {
            $tcp = Test-NetConnection -ComputerName localhost -Port $p.port -WarningAction SilentlyContinue
            $status = if ($tcp.TcpTestSucceeded) { 'UP' } else { 'DOWN' }
        } catch {
            $status = 'DOWN'
        }
        $rows += [pscustomobject]@{ Component = $p.name; Port = $p.port; Status = $status }
    }
    return $rows
}

function Write-Summary {
    $elapsed = (Get-Date) - $script:StartTime
    $mins = [int]$elapsed.TotalMinutes
    $secs = [int]$elapsed.Seconds

    Write-Host ''
    Write-Banner 'KURULUM TAMAMLANDI'
    Write-Host ("  Toplam sure: {0} dk {1} sn" -f $mins, $secs) -ForegroundColor Gray
    Write-Host ''

    Write-Host '  Bilesen durumu:' -ForegroundColor White
    $status = Test-ComponentStatus
    $status | ForEach-Object {
        $clr = if ($_.Status -eq 'UP') { 'Green' } else { 'Yellow' }
        Write-Host ("    - {0,-18} port {1,-6} [{2}]" -f $_.Component, $_.Port, $_.Status) -ForegroundColor $clr
    }
    Write-Host ''

    Write-Host '  SONRAKI ADIMLAR:' -ForegroundColor White
    Write-Host ''
    Write-Host '  [1] Admin hesabi:' -ForegroundColor White
    Write-Host '      Tarayicida http://localhost:3000 ac, ilk kullanici olarak admin olustur.'
    Write-Host ''
    Write-Host '  [2] Otomatik config import:' -ForegroundColor White
    Write-Host '      PowerShell: .\configure-openwebui.ps1' -ForegroundColor Yellow
    Write-Host '      (qwen3-tutor model + TTS/STT ayarlari DB''ye direkt yazilir.)'
    Write-Host ''
    Write-Host '  [3] Mikrofon izni:' -ForegroundColor White
    Write-Host '      Chrome/Edge: http://localhost:3000 -> site ayarlari -> Microphone=Allow'
    Write-Host ''
    Write-Host '  [4] Opsiyonel: Windows Startup temizligi (manuel baslatma modu):' -ForegroundColor White
    Write-Host '      - Docker Desktop -> Settings -> General ->'
    Write-Host '        "Start Docker Desktop when you sign in" KAPAT'
    Write-Host '      - Task Manager -> Startup apps -> Ollama -> Disable'
    Write-Host ''
    Write-Host '  [5] Test:' -ForegroundColor White
    Write-Host '      Masaustunden Start-VoiceChat.bat cift tik, Call Mode acilir.'
    Write-Host ''
    Write-Host ('=' * 64) -ForegroundColor Cyan
}

# --------------------------------------------------------------------
# Main
# --------------------------------------------------------------------

Write-Banner 'Voice Chat Stack Installer'
Write-Host ("  Kullanici    : {0}" -f $env:USERNAME) -ForegroundColor Gray
Write-Host ("  Router       : {0}" -f $script:RouterTargetDir) -ForegroundColor Gray
Write-Host ("  Masaustu     : {0}" -f $script:DesktopDir) -ForegroundColor Gray
Write-Host ("  Toplam adim  : {0} (+ pre-flight sistem kontrolu)" -f $script:StepTotal) -ForegroundColor Gray
Write-Host ("  Tahmini sure : ilk kurulumda 20-40 dk (indirmeler dahil)") -ForegroundColor Gray
Write-Host ("  Baslangic    : {0}" -f $script:StartTime.ToString('HH:mm:ss')) -ForegroundColor Gray

if (-not $SkipSystemCheck) { Test-SystemRequirements }
if (-not $SkipPrereqCheck) { Test-Prerequisites } else { $script:StepCurrent = 1 }
Start-DockerIfNeeded
Pull-Images
Create-Containers
Deploy-VoiceConfig
Pull-OllamaModel
Install-Router
Install-Launchers
Write-Summary
