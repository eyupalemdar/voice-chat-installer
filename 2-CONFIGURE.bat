@echo off
setlocal
title Voice Chat Stack - 2. CONFIGURE
cd /d "%~dp0"

echo.
echo ================================================================
echo   Voice Chat Stack - ADIM 2: CONFIGURE
echo ================================================================
echo.
echo Bu scripti calistirmadan once Open-WebUI'da admin hesabi
echo olusturmus olmalisin (http://localhost:3000).
echo.

powershell -ExecutionPolicy Bypass -NoProfile -File "%~dp0scripts\configure-openwebui.ps1" %*
set PS_EXIT=%errorlevel%

echo.
echo ================================================================
if "%PS_EXIT%"=="0" (
    echo   ADIM 2 basariyla bitti.
    echo.
    echo   KURULUM TAMAMLANDI. Kullanim:
    echo     - Masaustunden Start-VoiceChat.bat cift tik -^> sistem kalkar
    echo     - Konusmaya baslayabilirsin.
) else (
    echo   ADIM 2 hata ile cikti. Exit code: %PS_EXIT%
    echo   En sik hata: Admin hesabi henuz olusturulmamis.
    echo   Tarayicida http://localhost:3000 ac, admin hesabini olustur,
    echo   sonra bu dosyaya tekrar cift tikla.
)
echo ================================================================
echo.
echo   Pencereyi kapatmak icin herhangi bir tusa bas...
pause >nul
