@echo off
title Voice Chat - Durduruluyor
set DOCKER="C:\Program Files\Docker\Docker\resources\bin\docker.exe"

echo.
echo ============================================
echo   Voice Chat durduruluyor
echo ============================================
echo.

echo [1/3] Language router durduruluyor...
for /f "tokens=5" %%a in ('netstat -ano ^| findstr ":8100 " ^| findstr LISTENING') do (
    taskkill /F /PID %%a >nul 2>&1
)

echo [2/3] Container'lar durduruluyor...
%DOCKER% stop open-webui kokoro-fastapi openedai-speech

echo [3/3] Ollama kapatiliyor (VRAM bosalacak)...
taskkill /F /IM "ollama app.exe" >nul 2>&1
taskkill /F /IM "ollama.exe" >nul 2>&1

echo.
echo ============================================
echo   Sistem durduruldu.
echo   Docker Desktop tray'den manuel kapatilabilir.
echo ============================================
timeout /t 3 /nobreak >nul
