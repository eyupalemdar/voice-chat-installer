@echo off
setlocal
title Voice Chat Stack - 1. INSTALL
cd /d "%~dp0"

echo.
echo ================================================================
echo   Voice Chat Stack - ADIM 1: INSTALL
echo ================================================================
echo.
echo Bu pencere kapanirsa script yarida kesilir. Bitmesini bekle.
echo.

powershell -ExecutionPolicy Bypass -NoProfile -File "%~dp0scripts\install.ps1" %*
set PS_EXIT=%errorlevel%

echo.
echo ================================================================
if "%PS_EXIT%"=="0" (
    echo   ADIM 1 basariyla bitti.
    echo.
    echo   SONRAKI ADIM:
    echo     1. Tarayici ac: http://localhost:3000
    echo     2. Admin hesabini olustur
    echo     3. Bu klasorden 2-CONFIGURE.bat'a cift tikla
) else (
    echo   ADIM 1 hata ile cikti. Exit code: %PS_EXIT%
    echo   Mesajlari oku ve sorunu gider, sonra tekrar cift tikla.
)
echo ================================================================
echo.
echo   Pencereyi kapatmak icin herhangi bir tusa bas...
pause >nul
