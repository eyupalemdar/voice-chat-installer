# Configure Open-WebUI after initial admin account creation.
#
# Imports qwen3-tutor custom model + TTS/STT audio settings directly
# into the open-webui SQLite DB.
#
# Run this AFTER visiting http://localhost:3000 and creating the admin
# account. Re-runnable (upsert semantics).
#
# Usage:
#   .\configure-openwebui.ps1

$ErrorActionPreference = 'Stop'

$script:InstallerRoot = $PSScriptRoot
$script:ArtifactsDir = Join-Path $InstallerRoot 'artifacts\openwebui'
$script:DockerExe = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'

$script:StartTime = Get-Date
$script:StepTotal = 4
$script:StepNames = @(
    'Container durumu + admin hesabi',
    'Artifact dosyalarini container''a kopyala',
    'DB write (qwen3-tutor + config.audio)',
    'open-webui restart + cleanup'
)

function Write-Banner($title) {
    $line = '=' * 64
    Write-Host ''
    Write-Host $line -ForegroundColor Cyan
    Write-Host "  $title" -ForegroundColor Cyan
    Write-Host $line -ForegroundColor Cyan
}

function Start-Step($index) {
    $name = $script:StepNames[$index - 1]
    $pct = [int](($index - 1) / $script:StepTotal * 100)
    $line = '-' * 64
    Write-Host ''
    Write-Host $line -ForegroundColor DarkCyan
    Write-Host ("  [{0}/{1}] ({2,3}%) {3}" -f $index, $script:StepTotal, $pct, $name) -ForegroundColor Cyan
    Write-Host $line -ForegroundColor DarkCyan
}

function Write-Ok($m)   { Write-Host "    [OK] $m" -ForegroundColor Green }
function Write-Info($m) { Write-Host "    $m" -ForegroundColor Gray }
function Write-Err($m)  { Write-Host "    [ERROR] $m" -ForegroundColor Red }

Write-Banner 'Open-WebUI Config Import'
Write-Host ("  Artifacts dir : {0}" -f $script:ArtifactsDir) -ForegroundColor Gray
Write-Host ("  Target        : open-webui container /app/backend/data/webui.db") -ForegroundColor Gray

# ---------------- Step 1 ----------------
Start-Step 1
$state = (& $script:DockerExe inspect open-webui --format '{{.State.Status}}' 2>&1).Trim()
if ($state -ne 'running') {
    Write-Err "open-webui container calismiyor (state: $state)."
    Write-Info 'Once install.ps1 veya Start-VoiceChat.bat ile containerlari kaldir.'
    exit 1
}
Write-Ok "open-webui state: $state"

# ---------------- Step 2 ----------------
Start-Step 2
$files = @(
    @{ src = Join-Path $script:ArtifactsDir 'qwen3-tutor-model.json'; dst = '/tmp/qwen3-tutor-model.json' },
    @{ src = Join-Path $script:ArtifactsDir 'audio-config.json';      dst = '/tmp/audio-config.json' },
    @{ src = Join-Path $script:ArtifactsDir 'apply_config.py';        dst = '/tmp/apply_config.py' }
)
$i = 0
foreach ($f in $files) {
    $i++
    if (-not (Test-Path $f.src)) {
        Write-Err "Eksik artifact: $($f.src)"
        exit 1
    }
    Write-Info ("[{0}/{1}] {2}" -f $i, $files.Count, (Split-Path $f.src -Leaf))
    & $script:DockerExe cp $f.src "open-webui:$($f.dst)" | Out-Null
}
Write-Ok 'Artifact dosyalari kopyalandi.'

# ---------------- Step 3 ----------------
Start-Step 3
Write-Info 'apply_config.py calistiriliyor (admin lookup + model upsert + audio merge)...'
& $script:DockerExe exec open-webui python3 /tmp/apply_config.py
$rc = $LASTEXITCODE
if ($rc -eq 2) {
    Write-Host ''
    Write-Err 'Admin hesabi bulunamadi.'
    Write-Host ''
    Write-Host '  http://localhost:3000 adresinde admin hesabi olustur,' -ForegroundColor Yellow
    Write-Host "  sonra bu script'i tekrar calistir." -ForegroundColor Yellow
    exit 1
}
if ($rc -ne 0) {
    Write-Err "apply_config.py exit code: $rc"
    exit $rc
}
Write-Ok 'DB yazimlari tamam.'

# ---------------- Step 4 ----------------
Start-Step 4
Write-Info 'open-webui restart...'
& $script:DockerExe restart open-webui | Out-Null
Start-Sleep -Seconds 3
Write-Info 'Gecici dosyalar temizleniyor...'
& $script:DockerExe exec open-webui sh -c 'rm -f /tmp/qwen3-tutor-model.json /tmp/audio-config.json /tmp/apply_config.py' 2>&1 | Out-Null
Write-Ok 'Restart + cleanup tamam.'

# ---------------- Summary ----------------
$elapsed = (Get-Date) - $script:StartTime
Write-Banner 'CONFIG IMPORT BITTI'
Write-Host ("  Sure: {0} sn" -f [int]$elapsed.TotalSeconds) -ForegroundColor Gray
Write-Host ''
Write-Host '  http://localhost:3000 adresinde:' -ForegroundColor White
Write-Host '    - Workspace -> Models: qwen3-tutor goruntulenmeli'
Write-Host '    - Admin -> Settings -> Audio: TTS engine=openai, voice=bella, base URL dolu'
Write-Host ''
Write-Host '  Gorunmuyorsa: sayfa cache temizle (Ctrl+Shift+R) ve tekrar yukle.' -ForegroundColor Gray
Write-Host ''
