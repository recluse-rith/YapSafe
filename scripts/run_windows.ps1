# Windows launcher for YapSafe.
# Usage: powershell -ExecutionPolicy Bypass -File scripts\run_windows.ps1 relay|alice|bob|both
param(
  [ValidateSet('relay', 'alice', 'bob', 'both')]
  [string]$Mode = 'alice'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot

function Find-App {
  $candidates = @(
    (Join-Path $Root 'build\windows\x64\runner\Debug\yapsafe_app.exe'),
    (Join-Path $Root 'build\windows\x64\runner\Release\yapsafe_app.exe'),
    (Join-Path $Root 'build\windows\arm64\runner\Debug\yapsafe_app.exe'),
    (Join-Path $Root 'build\windows\arm64\runner\Release\yapsafe_app.exe')
  )
  foreach ($c in $candidates) {
    if (Test-Path $c) { return $c }
  }
  return $null
}

function Start-Profile([string]$Profile) {
  $app = Find-App
  if (-not $app) {
    throw "YapSafe Windows app not built yet. Run: cd `"$Root`"; flutter build windows --debug"
  }
  $env:YAPSAFE_PROFILE = $Profile
  Start-Process -FilePath $app
}

switch ($Mode) {
  'relay' {
    Push-Location (Join-Path $Root 'relay_go')
    try { go run ./cmd/server -addr :7001 } finally { Pop-Location }
  }
  'both' {
    Start-Profile 'alice'
    Start-Sleep -Seconds 1
    Start-Profile 'bob'
  }
  default { Start-Profile $Mode }
}
