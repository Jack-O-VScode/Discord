# Puts the Jungle Glass themes back after a Discord or Spotify update.
#
# install-auto-repair.bat copies this to %LOCALAPPDATA%\JungleGlass and runs it
# at every login. fix-spotify.bat runs just the Spotify half.
#
# It checks first and touches nothing when a theme is still in place. Only when
# an update removed it does it close that app, repair it and open it again.
#
# Works in Windows PowerShell 5.1, so keep this file plain ASCII.

param(
    [ValidateSet('Both', 'Discord', 'Spotify')]
    [string]$Only = 'Both',
    [int]$Delay = 0,     # seconds to wait first, so the apps can finish updating after login
    [switch]$Login       # started by Windows: show a small message if a repair fails
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$stateDir = Join-Path $env:LOCALAPPDATA 'JungleGlass'
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
$logFile = Join-Path $stateDir 'auto-repair.log'

# keep the log from growing forever
if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt 1MB) {
    Move-Item $logFile "$logFile.old" -Force
}

function Log([string]$msg, [string]$color = 'Gray') {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $msg"
    Write-Host $line -ForegroundColor $color
    Add-Content -Path $logFile -Value $line
}

# npm and pnpm also install .ps1 wrappers; the .cmd ones pass exit codes more reliably
function Find-Tool([string]$name) {
    foreach ($candidate in "$name.cmd", "$name.exe", $name) {
        $cmd = Get-Command $candidate -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { return $cmd.Source }
    }
    return $null
}

# Runs a program, copies what it prints into the log, and returns its exit code
function Invoke-Tool([string]$exe, [string[]]$toolArgs, [string]$workDir) {
    Log "> $(Split-Path -Leaf $exe) $($toolArgs -join ' ')" 'DarkGray'
    if ($workDir) { Push-Location $workDir }
    try {
        & $exe @toolArgs 2>&1 | ForEach-Object {
            # drop colour codes, and keep only the last frame of progress lines
            $text = "$_" -replace "$([char]27)\[[0-9;?]*[A-Za-z]", ''
            $text = ($text -split "`r" | Where-Object { $_.Trim() } | Select-Object -Last 1)
            if ($text) { Log "    $($text.Trim())" 'DarkGray' }
        }
        return $LASTEXITCODE
    } catch {
        Log "    $($_.Exception.Message)" 'Yellow'
        return -1
    } finally {
        if ($workDir) { Pop-Location }
    }
}

# ---------------------------------------------------------------- Spotify

function Get-SpicetifyPath {
    $found = Find-Tool 'spicetify'
    if ($found) { return $found }
    $default = Join-Path (Join-Path $env:LOCALAPPDATA 'spicetify') 'spicetify.exe'
    if (Test-Path $default) { return $default }
    return $null
}

function Get-SpotifyApps([string]$spicetify) {
    $dir = & $spicetify config spotify_path 2>$null | Select-Object -Last 1
    if ($dir) { $dir = "$dir".Trim() }
    if (-not $dir -or -not (Test-Path $dir)) { $dir = Join-Path $env:APPDATA 'Spotify' }
    return (Join-Path $dir 'Apps')
}

# 'ok', 'updated' (an update put Spotify's own files back) or 'no-theme'.
# After an update the old theme files can still be there next to the new .spa
# files, and Spotify uses the .spa files, so those are what decides.
function Get-SpotifyState([string]$apps) {
    if (Get-ChildItem -Path $apps -Filter '*.spa' -File -ErrorAction SilentlyContinue) { return 'updated' }
    $extension = Join-Path (Join-Path (Join-Path $apps 'xpui') 'extensions') 'jungleGlass.js'
    if (Test-Path $extension) { return 'ok' }
    return 'no-theme'
}

function Repair-Spotify {
    $spicetify = Get-SpicetifyPath
    if (-not $spicetify) { Log 'Spotify: Spicetify is not installed on this PC, skipping.'; return $true }

    $apps = Get-SpotifyApps $spicetify
    if (-not (Test-Path $apps)) { Log 'Spotify: not found (or it is the Microsoft Store version), skipping.'; return $true }

    $state = Get-SpotifyState $apps
    if ($state -eq 'ok') { Log 'Spotify: theme is in place, nothing to do.' 'Green'; return $true }
    if ($state -eq 'no-theme') {
        Log 'Spotify: Spicetify is applied but Jungle Glass is not set up. Run install-spotify.bat once.' 'Yellow'
        return $false
    }

    Log 'Spotify: an update removed the theme. Repairing...' 'Cyan'
    # A new Spotify often needs a new Spicetify. "upgrade" also puts the theme
    # back by itself when it finds Spotify's own files.
    Invoke-Tool $spicetify @('upgrade') | Out-Null
    if ((Get-SpotifyState $apps) -eq 'updated') {
        Invoke-Tool $spicetify @('backup', 'apply') | Out-Null
    }

    $state = Get-SpotifyState $apps
    if ($state -eq 'ok') { Log 'Spotify: repaired.' 'Green'; return $true }
    if ($state -eq 'no-theme') {
        Log 'Spotify: Spicetify is back, but Jungle Glass is not set up. Run install-spotify.bat once.' 'Yellow'
    } else {
        Log 'Spotify: could not repair it. Spicetify may not support this Spotify version yet; it will be tried again at the next login.' 'Red'
    }
    return $false
}

# ---------------------------------------------------------------- Discord

$discordDir = Join-Path $env:LOCALAPPDATA 'Discord'
$officialDir = Join-Path $env:APPDATA 'Vencord'
$ownBuildDir = Join-Path $env:USERPROFILE 'Vencord'     # made by setup-plugin.bat

function Test-OwnBuild {
    return Test-Path (Join-Path (Join-Path (Join-Path $ownBuildDir 'src') 'userplugins') 'jungleEffects')
}

# Returns '' when Vencord is attached to the newest Discord, otherwise what is wrong
function Get-DiscordProblem {
    $newest = Get-ChildItem -Path $discordDir -Directory -Filter 'app-*' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^app-\d+(\.\d+){1,3}$' -and (Test-Path (Join-Path $_.FullName 'resources')) } |
        Sort-Object { [version]$_.Name.Substring(4) } | Select-Object -Last 1
    if (-not $newest) { return 'no Discord version was found' }

    # Discord's new "Phoenix" app cannot run Vencord. The launcher settings say which one starts.
    $launcher = Join-Path $discordDir 'launcher_settings.toml'
    if ((Test-Path $launcher) -and (Select-String -Path $launcher -Pattern '^\s*distribution\s*=\s*["'']phoenix["'']' -Quiet)) {
        return 'Discord switched to its new Phoenix app, which Vencord does not support'
    }

    # Vencord renames Discord's app.asar to _app.asar and puts a tiny loader in its place
    $resources = Join-Path $newest.FullName 'resources'
    $loader = Join-Path $resources 'app.asar'
    if (-not (Test-Path (Join-Path $resources '_app.asar')) -or -not (Test-Path $loader)) {
        return "an update to $($newest.Name) removed Vencord"
    }

    # the loader is useless if the Vencord files it points to are gone
    if ((Get-Item $loader).Length -lt 64KB) {
        $text = [IO.File]::ReadAllText($loader)
        if ($text -match 'require\(("(?:[^"\\]|\\.)*")\)') {
            $target = [regex]::Unescape($Matches[1].Trim('"'))
            if ($target -and -not (Test-Path -LiteralPath $target)) { return "Vencord's own files are missing" }
        }
    }
    return ''
}

# Updates and rebuilds the Vencord that setup-plugin.bat made, keeping the old build if that fails
function Update-OwnBuild {
    $git = Find-Tool 'git'
    $pnpm = Find-Tool 'pnpm'
    if (-not $git -or -not $pnpm) { Log 'Discord: Git or pnpm is missing, using the existing Vencord build.' 'Yellow'; return }

    $dist = Join-Path $ownBuildDir 'dist'
    $backup = Join-Path $stateDir 'vencord-dist-backup'
    if (Test-Path $backup) { Remove-Item $backup -Recurse -Force }
    if (Test-Path $dist) { Copy-Item $dist $backup -Recurse -Force }

    if ((Invoke-Tool $git @('-C', $ownBuildDir, 'pull', '--ff-only')) -ne 0) {
        Log 'Discord: could not download the latest Vencord, using the version already here.' 'Yellow'
    }
    # nobody can answer questions at login, so tell pnpm not to ask any
    $code = Invoke-Tool $pnpm @('install', '--frozen-lockfile', '--config.confirm-modules-purge=false') $ownBuildDir
    if ($code -eq 0) { $code = Invoke-Tool $pnpm @('build') $ownBuildDir }

    if ($code -ne 0 -and (Test-Path $backup)) {
        Log 'Discord: building the new Vencord failed, going back to the previous build.' 'Yellow'
        if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
        Copy-Item $backup $dist -Recurse -Force
    }
}

function Repair-Discord {
    if (-not (Test-Path $discordDir)) { Log 'Discord: not installed on this PC, skipping.'; return $true }
    $own = Test-OwnBuild
    if (-not $own -and -not (Test-Path $officialDir)) { Log 'Discord: Vencord was never set up on this PC, skipping.'; return $true }

    $problem = Get-DiscordProblem
    if (-not $problem) { Log 'Discord: Vencord is in place, nothing to do.' 'Green'; return $true }
    Log "Discord: $problem. Repairing..." 'Cyan'

    # Vencord's own installer closes Discord, attaches Vencord, switches Discord
    # back from Phoenix if needed, and opens Discord again.
    if ($own) {
        Update-OwnBuild
        $node = Find-Tool 'node'
        if (-not $node) { Log 'Discord: Node.js is missing. Run setup-plugin.bat again.' 'Red'; return $false }
        Invoke-Tool $node @('scripts/runInstaller.mjs', '--', '--install', '--branch', 'stable') $ownBuildDir | Out-Null
    } else {
        $installer = Join-Path $stateDir 'VencordInstallerCli.exe'
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -OutFile $installer `
                -Uri 'https://github.com/Vencord/Installer/releases/latest/download/VencordInstallerCli.exe'
        } catch {
            Log "Discord: could not download Vencord's installer: $($_.Exception.Message)" 'Yellow'
        }
        if (-not (Test-Path $installer)) { return $false }
        Invoke-Tool $installer @('--repair', '--branch', 'stable') | Out-Null
    }

    $problem = Get-DiscordProblem
    if (-not $problem) { Log 'Discord: repaired.' 'Green'; return $true }
    Log "Discord: could not repair it ($problem). It will be tried again at the next login." 'Red'
    return $false
}

# ---------------------------------------------------------------- Run

if ($Delay -gt 0) { Start-Sleep -Seconds $Delay }

# Spicetify refuses to run as administrator, and files it changed that way can
# leave Spotify with a blank window
try {
    $me = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Log 'Please run this normally, not as administrator.' 'Red'
        exit 1
    }
} catch { }

$failed = @()
if ($Only -ne 'Spotify') { if (-not (Repair-Discord)) { $failed += 'Discord' } }
if ($Only -ne 'Discord') { if (-not (Repair-Spotify)) { $failed += 'Spotify' } }

if ($failed) {
    if ($Login) {
        # closes by itself after 30 seconds
        $message = "The $($failed -join ' and ') theme could not be repaired automatically.`n`nDetails: $logFile"
        (New-Object -ComObject WScript.Shell).Popup($message, 30, 'Jungle Glass', 48) | Out-Null
    }
    exit 1
}
exit 0
