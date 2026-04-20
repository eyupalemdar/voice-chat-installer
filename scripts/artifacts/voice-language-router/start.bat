@echo off
title Voice Language Router (port 8100)
cd /d "%~dp0"
if not exist ".venv\" (
    echo [setup] Creating venv...
    python -m venv .venv
    call ".venv\Scripts\activate.bat"
    python -m pip install --upgrade pip
    pip install -r requirements.txt
) else (
    call ".venv\Scripts\activate.bat"
)
echo [run] Starting router on http://0.0.0.0:8100 ...
python main.py
