@echo off
setlocal
title Voice Chat - Baslatiliyor
set DOCKER="C:\Program Files\Docker\Docker\resources\bin\docker.exe"
set DOCKER_DESKTOP="C:\Program Files\Docker\Docker\Docker Desktop.exe"
set OLLAMA_APP="%LOCALAPPDATA%\Programs\Ollama\ollama app.exe"
set ROUTER_DIR=%USERPROFILE%\voice-language-router

echo.
echo ============================================
echo   Voice Chat baslatiliyor (qwen3-tutor)
echo ============================================
echo.

echo [1/5] Docker Desktop kontrol ediliyor...
tasklist /FI "IMAGENAME eq Docker Desktop.exe" | find /I "Docker Desktop.exe" >nul
if errorlevel 1 (
    echo   Docker Desktop baslatiliyor...
    start "" %DOCKER_DESKTOP%
) else (
    echo   Docker Desktop zaten acik.
)

echo [2/5] Docker daemon hazirlaniyor (15-30 sn surebilir)...
:wait_docker
%DOCKER% info >nul 2>&1
if errorlevel 1 (
    timeout /t 3 /nobreak >nul
    goto wait_docker
)
echo   Docker daemon hazir.

echo [3/5] Ollama + container'lar baslatiliyor...
tasklist /FI "IMAGENAME eq ollama app.exe" | find /I "ollama app.exe" >nul
if errorlevel 1 (
    echo   Ollama baslatiliyor...
    start "" %OLLAMA_APP%
) else (
    echo   Ollama zaten acik.
)
%DOCKER% start open-webui kokoro-fastapi openedai-speech

echo [4/5] Language router baslatiliyor (port 8100)...
netstat -ano | findstr ":8100" | findstr LISTENING >nul
if errorlevel 1 (
    start "Voice Language Router" cmd /k "%ROUTER_DIR%\start.bat"
    timeout /t 3 /nobreak >nul
) else (
    echo   Router zaten calisiyor.
)

echo [5/5] Tarayici aciliyor...
timeout /t 2 /nobreak >nul
start "" "http://localhost:3000/?models=qwen3-tutor&call=true"

echo.
echo ============================================
echo   Sistem hazir. Konusmaya baslayabilirsin.
echo   Kapatmak icin: Stop-VoiceChat.bat
echo ============================================
timeout /t 5 /nobreak >nul
