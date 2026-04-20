# Voice Chat Stack Installer

![Platform](https://img.shields.io/badge/platform-Windows%2011-blue)
![License](https://img.shields.io/badge/license-MIT-green)
![Language](https://img.shields.io/badge/docs-Turkish-red)

**EN** — Double-click installer for a local English/Turkish voice-practice stack on Windows 11. Sets up Ollama (qwen3 LLM) + Open-WebUI (Whisper STT + chat UI) + Kokoro-FastAPI + openedai-speech (XTTS v2) + a language-aware TTS router that handles Turkish/English code-switching. Runs fully offline on a single NVIDIA GPU (8+ GB VRAM).

**TR** — Yerel İngilizce/Türkçe sesli pratik sistemini yeni bir Windows 11 bilgisayara kurar. Tüm dokümantasyon Türkçedir.

## Mimari

- **Ollama** (host, port 11434) — LLM runtime, `qwen3:8b` base model
- **Open-WebUI** (container, port 3000) — web arayüzü + Whisper STT
- **Kokoro-FastAPI** (container, port 8880) — hızlı İngilizce TTS
- **openedai-speech** (container, port 8000) — XTTS v2 (Türkçe dahil 17 dil)
- **voice-language-router** (host Python, port 8100) — code-switching proxy

## Gereksinimler

- **Windows 11**, PowerShell 5.1+ (yerleşik)
- **NVIDIA GPU** + CUDA destekli sürücü (containerlar `--gpus all` kullanıyor)
- **~25 GB boş disk** (container imajları + modeller)
- **16+ GB RAM**, **8+ GB VRAM** (qwen3:8b Q4 ~5 GB + XTTS ~3 GB + Whisper 0.5 GB)
- İnternet bağlantısı (ilk kurulum indirmeleri için)

## Kurulum adımları

### 1. Ön yüklemeler (installer deneyecek; manuel alternatif)

```
winget install Docker.DockerDesktop
winget install Ollama.Ollama
winget install Python.Python.3.12
```

Docker Desktop kurulumundan sonra **bilgisayarı yeniden başlat** (WSL2 + NVIDIA container toolkit için).

### 2. Kurulum (çift tık)

Klasörde iki numaralı dosya göreceksin. Sırayla çalıştır:

1. **`1-INSTALL.bat`** → çift tık. Pre-flight sistem kontrolü + 8 adım altyapı kurulumu (~20-40 dk). Bitince sonraki adım talimatı yazar.
2. Tarayıcı aç: `http://localhost:3000` → admin hesabı oluştur (ilk kullanıcı otomatik admin olur).
3. **`2-CONFIGURE.bat`** → çift tık. qwen3-tutor modeli + TTS/STT ayarlarını Open-WebUI DB'ye direkt yazar.

İki bat dosyası da PowerShell script'lerini arka planda çağırır (`scripts\` klasöründe). Çalıştıktan sonra pencere açık kalır; herhangi bir tuşa basınca kapanır.

**PowerShell'den alternatif kullanım:**
```powershell
cd "D:\AI\voice-chat-installer\scripts"
.\install.ps1
# ...admin olustur...
.\configure-openwebui.ps1
```

### 3. Installer ne yapar

- Docker daemon'u başlatır
- 3 container imajını indirir
- Ollama'ya `qwen3:8b` model indirir
- 3 container'ı oluşturur (restart=no, GPU, doğru portlar + volume'lar)
- `voice_to_speaker.yaml`'ı openedai-speech'e kopyalar
- `%USERPROFILE%\voice-language-router\` altına router'ı kurar + venv
- Masaüstüne `Start-VoiceChat.bat` + `Stop-VoiceChat.bat` kopyalar

### 3. Mikrofon izni

Chrome/Edge → `http://localhost:3000` → site ayarları → Microphone = **Allow**.

### 4. Kullanım

- **Başlat**: Masaüstünden `Start-VoiceChat.bat` çift tık
- **Durdur**: `Stop-VoiceChat.bat` çift tık
- Başlatıldığında tarayıcıda Call Mode otomatik açılır

## Sorun giderme

- **`docker: command not found`** → Docker Desktop yüklü değil veya PATH'te değil. Installer `C:\Program Files\Docker\Docker\resources\bin\docker.exe` mutlak yolunu kullanır.
- **`--gpus all` hata veriyor** → NVIDIA Container Toolkit eksik. Docker Desktop ayarları → Resources → WSL Integration açık mı kontrol et.
- **Kokoro container başlamıyor** → İlk seferinde 2 GB model indiriyor, 1-2 dk bekle.
- **openedai-speech XTTS yüklenmiyor** → `COQUI_TOS_AGREED=1` env var eksik olabilir. Installer ekliyor.
- **Router `address already in use`** → Port 8100 başka bir şey kullanıyor; `netstat -ano | findstr 8100` ile bul.
- **Call Mode açılmıyor** → Model ID'nin `qwen3-tutor` olduğundan emin ol (büyük/küçük harf duyarlı).

## Parametre seçenekleri

Bat wrapper'a parametre geçirmek için komut satırından çalıştır:

```cmd
1-INSTALL.bat -SkipSystemCheck    :: Pre-flight sistem kontrolünü atla
1-INSTALL.bat -SkipPrereqCheck    :: Docker/Ollama/Python kontrolünü atla
1-INSTALL.bat -NoDesktopShortcuts :: Masaüstüne .bat kopyalama
1-INSTALL.bat -ForceContinue      :: FAIL kontrolleri olsa da devam et
```

Veya doğrudan PowerShell:
```powershell
.\scripts\install.ps1 -SkipSystemCheck
```

## Pre-flight sistem kontrolü

Script başında 8 kalem kontrol yapılır ve tablo halinde gösterilir:

| Component | Gereksinim | Not |
|---|---|---|
| Windows | Win 11 (build 22000+) | Win 10 = WARN |
| Mimari | x64 (AMD64) | ARM desteklenmez |
| PowerShell | 5.1+ | Windows 11 ile hazır gelir |
| CPU | 4+ logical core | Whisper STT için |
| RAM | 16 GB (min 8 GB) | Docker + LLM için |
| Disk (sys) | 25 GB boş alan | Imaj + model için |
| NVIDIA GPU | CUDA + 8 GB VRAM (min 6) | XTTS + LLM için şart |
| WSL2 | Aktif | Docker Desktop için şart |

Kritik kontrol FAIL olursa, script kullanıcıya sorar (veya `-ForceContinue` ile atlatılır).

## Dosya yapısı

```
voice-chat-installer\
├── 1-INSTALL.bat                         # cift tik -> kurulum
├── 2-CONFIGURE.bat                       # cift tik -> config import
├── README.md                             # bu dokuman
└── scripts\                              # tum calisir kod (tek tiklanacak kisim degil)
    ├── install.ps1                       # infrastructure kurulumu
    ├── configure-openwebui.ps1           # admin sonrasi config import
    └── artifacts\
        ├── voice-language-router\
        │   ├── main.py                   # code-switching proxy (FastAPI)
        │   ├── requirements.txt          # lingua, httpx, pyloudnorm, soundfile
        │   └── start.bat                 # router launcher
        ├── openedai-speech\
        │   └── voice_to_speaker.yaml     # tutor + tutor-en + tutor-tr voices
        ├── desktop\
        │   ├── Start-VoiceChat.bat
        │   └── Stop-VoiceChat.bat
        └── openwebui\
            ├── qwen3-tutor-model.json    # custom model (DB'ye yazilacak)
            ├── audio-config.json         # TTS/STT ayarlari
            ├── apply_config.py           # container-icinde DB writer
            └── tutor-system-prompt.txt   # referans
```
