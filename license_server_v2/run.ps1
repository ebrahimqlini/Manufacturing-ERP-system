$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

$python = Join-Path $root '.venv\Scripts\python.exe'
if (-not (Test-Path -LiteralPath $python)) {
    throw "Virtual environment missing. Run: python -m venv .venv; .\.venv\Scripts\python.exe -m pip install -r requirements.txt"
}

if (-not (Test-Path -LiteralPath (Join-Path $root '.env'))) {
    Write-Warning ".env not found; using defaults and .env.example values."
}

& $python -m uvicorn app.asgi:app --host 127.0.0.1 --port 8443
