# Sets up the automatic repair, then runs it once straight away.
# Run it with install-auto-repair.bat; undo it with remove-auto-repair.bat.
#
# What it adds to this PC:
#   %LOCALAPPDATA%\JungleGlass\auto-repair.ps1   the repair script and its log
#   a "Jungle Glass auto-repair" shortcut in your Startup folder

param([switch]$Remove)

$ErrorActionPreference = 'Stop'

$dir = Join-Path $env:LOCALAPPDATA 'JungleGlass'
$script = Join-Path $dir 'auto-repair.ps1'
$shortcut = Join-Path ([Environment]::GetFolderPath('Startup')) 'Jungle Glass auto-repair.lnk'

if ($Remove) {
    foreach ($file in $shortcut, $script) {
        if (Test-Path $file) { Remove-Item $file -Force; Write-Host "Removed $file" }
    }
    Write-Host 'Auto-repair is off. Your themes are not affected.' -ForegroundColor Green
    exit 0
}

New-Item -ItemType Directory -Force -Path $dir | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'auto-repair.ps1') $script -Force

$powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
$link.TargetPath = $powershell
$link.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`" -Login -Delay 90"
$link.WindowStyle = 7   # start minimised
$link.Description = 'Puts the Jungle Glass themes back after a Discord or Spotify update'
$link.Save()
Write-Host 'Auto-repair is on: it checks both apps about 90 seconds after you log in to Windows.' -ForegroundColor Green

Write-Host ''
Write-Host 'Checking and repairing now. Discord and Spotify may close and reopen; this can take a few minutes.' -ForegroundColor Cyan
Write-Host ''
& $powershell -NoProfile -ExecutionPolicy Bypass -File $script
$code = $LASTEXITCODE

Write-Host ''
if ($code -eq 0) {
    Write-Host 'All done.' -ForegroundColor Green
} else {
    Write-Host 'Something could not be repaired - see the lines above.' -ForegroundColor Yellow
    Write-Host "The same text is saved in $dir\auto-repair.log"
}
