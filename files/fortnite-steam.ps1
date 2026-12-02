# Fortnite from Steam: launched through the Epic Games Launcher (so a pending update is applied first),
# with only the time the game itself runs counted as play time.
#
# Steam (and the Non-Steam Playtimes plugin, which reads Steam's list of running apps) counts a
# non-Steam game as played for as long as the program the shortcut started is alive. So:
#   1. Play in Steam -> this script asks Epic to launch Fortnite, starts a hidden watcher (-Watch)
#      outside Steam's reach, and quits at once: the update/login wait is not counted.
#   2. The watcher waits (up to 10 hours) for the game to start, then launches this same Steam
#      shortcut again (steam://rungameid/...).
#   3. That second run finds the game already running and stays open until it closes: counted.
# If the shortcut cannot be found in Steam's shortcuts.vdf, the script falls back to staying open
# from the start (the wait is counted, but no play time is lost).
# -Monitor (started at sign-in from the Startup folder): when Fortnite is started from the Epic
# launcher instead, Steam knows nothing of it. The monitor sees the game appear with no run of this
# script that Steam started, and launches the Steam shortcut itself, so that time is counted too.
# It only starts Epic's launch link and reads the process list: no game files are touched.
# Each Steam launch also starts fortnite-artwork.ps1 (hidden, in the background), which restores
# missing library artwork and keeps the background on the newest fortnite.gg key art.

param([switch]$Watch, [switch]$Monitor)

$game     = 'FortniteClient-Win64-Shipping'   # the game itself, not the _EAC_EOS starter
$epicLink = 'com.epicgames.launcher://apps/Fortnite?action=launch&silent=true'
$maxWait  = [TimeSpan]::FromHours(10)          # longest update / login wait
$graceSec = 30                                  # a self-restart of the game within this keeps the session
# Fortnite's own starters: a self-restart of the game comes back through these
$starters = 'FortniteLauncher', 'FortniteClient-Win64-Shipping_EAC_EOS', 'FortniteClient-Win64-Shipping_EAC', 'FortniteClient-Win64-Shipping_BE'

function Test-Game { [bool](Get-Process -Name $game -ErrorAction SilentlyContinue) }

# Wait for the game to appear; $false if it did not within $maxWait
function Wait-GameStart {
  $deadline = (Get-Date) + $maxWait
  while (-not (Test-Game)) {
    if ((Get-Date) -gt $deadline) { return $false }
    Start-Sleep -Seconds 3
  }
  return $true
}

# Stay until the game is gone. A game that restarts itself does so through its starters, so only
# while one of them is up is it given up to $graceSec to come back; after a crash, a forced close or
# a plain exit none is, and the run ends at once, so Steam stops showing Fortnite as running.
# (A fixed 30-second wait here kept Steam showing it for half a minute after every crash.)
function Wait-GameEnd {
  while ($true) {
    Wait-Process -Name $game -ErrorAction SilentlyContinue
    $deadline = (Get-Date).AddSeconds($graceSec)
    $back = $false
    while ((Get-Date) -lt $deadline -and (Get-Process -Name $starters -ErrorAction SilentlyContinue)) {
      if (Test-Game) { $back = $true; break }
      Start-Sleep -Milliseconds 500
    }
    if (-not $back -and -not (Test-Game)) { return }
  }
}

# The Steam game id of the shortcut that runs this script (steam://rungameid/<id>), or $null.
# shortcuts.vdf is binary: each entry starts with 0x02 "appid" 0x00 and a 4-byte little-endian id;
# the entry whose text names this script is ours (by name without extension, so a shortcut that
# starts it through fortnite-steam.vbs counts too). Game id = appid << 32 | 0x02000000.
function Get-ShortcutGameId {
  $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
  if (-not $steam) { $steam = 'C:\Program Files (x86)\Steam' }
  $me     = [IO.Path]::GetFileNameWithoutExtension($PSCommandPath)
  $latin1 = [Text.Encoding]::GetEncoding(28591)        # one char per byte, so indexes match
  $marker = [string][char]2 + 'appid' + [char]0
  foreach ($file in Get-ChildItem -Path (Join-Path $steam 'userdata\*\config\shortcuts.vdf') -ErrorAction SilentlyContinue) {
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $text  = $latin1.GetString($bytes)
    $at    = $text.IndexOf($marker, [StringComparison]::Ordinal)
    while ($at -ge 0) {
      $next  = $text.IndexOf($marker, $at + 1, [StringComparison]::Ordinal)
      $entry = if ($next -ge 0) { $text.Substring($at, $next - $at) } else { $text.Substring($at) }
      if ($entry.IndexOf($me, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
        $appid = [BitConverter]::ToUInt32($bytes, $at + $marker.Length)
        return ([Numerics.BigInteger]$appid * 4294967296 + 33554432).ToString()
      }
      $at = $next
    }
  }
  return $null
}

# Start this script again with -Watch, hidden, through WMI so it is not a child of the process
# Steam is watching (Steam would otherwise keep counting while it waits)
function Start-Watcher {
  $cmd = '"{0}\powershell.exe" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -Watch' -f $PSHOME, $PSCommandPath
  try {
    $startup = New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly -Property @{ ShowWindow = [uint16]0 }
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd; ProcessStartupInformation = $startup }
    return ($r.ReturnValue -eq 0)
  } catch { return $false }
}

# Library artwork check (fortnite-artwork.ps1, same folder): started hidden through WMI like the
# watcher, so it neither delays the game nor counts as play time. Missing script: nothing happens.
function Start-ArtworkCheck {
  $script = Join-Path $PSScriptRoot 'fortnite-artwork.ps1'
  if (-not (Test-Path $script)) { return }
  $cmd = '"{0}\powershell.exe" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}"' -f $PSHOME, $script
  try {
    $startup = New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly -Property @{ ShowWindow = [uint16]0 }
    Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd; ProcessStartupInformation = $startup } | Out-Null
  } catch { }
}

# The other runs of this script now alive, by mode: 'main' (started by the Steam shortcut),
# 'watch', 'monitor'
function Get-ScriptRuns {
  $me = [IO.Path]::GetFileName($PSCommandPath)
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.IndexOf($me, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
    ForEach-Object {
      if ($_.CommandLine -match '\s-Watch\b') { 'watch' } elseif ($_.CommandLine -match '\s-Monitor\b') { 'monitor' } else { 'main' }
    }
}

if ($MyInvocation.InvocationName -eq '.') { return }   # dot-sourced (for testing): functions only

if ($Watch) {
  # one watcher at a time, even if Play was pressed twice during an update
  $mutex = New-Object Threading.Mutex($false, 'Local\GlassDusk-FortniteSteamWatch')
  try { if (-not $mutex.WaitOne(0)) { exit } } catch [Threading.AbandonedMutexException] { }
  if (-not (Wait-GameStart)) { exit 1 }
  $id = Get-ShortcutGameId
  if ($id) { Start-Process "steam://rungameid/$id" }
  exit
}

if ($Monitor) {
  $mutex = New-Object Threading.Mutex($false, 'Local\GlassDusk-FortniteSteamMonitor')
  try { if (-not $mutex.WaitOne(0)) { exit } } catch [Threading.AbandonedMutexException] { }
  while ($true) {
    while (-not (Test-Game)) { Start-Sleep -Seconds 5 }
    # The game is up. Steam is counting it if a plain run of this script (the one the Steam
    # shortcut starts) is alive; a -Watch run will start one shortly. Only when neither has been
    # around for $handOffSec does the monitor start the shortcut itself.
    $handOffSec = 20
    $lastHelper = Get-Date
    while (Test-Game) {
      $modes = @(Get-ScriptRuns)
      if ($modes -contains 'main') { break }
      if ($modes -contains 'watch') { $lastHelper = Get-Date }
      elseif (((Get-Date) - $lastHelper).TotalSeconds -ge $handOffSec) {
        $id = Get-ShortcutGameId
        if ($id) { Start-Process "steam://rungameid/$id" }
        break
      }
      Start-Sleep -Seconds 2
    }
    while (Test-Game) { Start-Sleep -Seconds 5 }   # this game run is settled: wait for its end
  }
}

# Every launch from Steam: put back missing library artwork, refresh the background key art
Start-ArtworkCheck

# Launched by Steam with the game already running (the watcher's relaunch, or Play pressed while
# playing): this is the counted part
if (Test-Game) { Wait-GameEnd; exit }

Start-Process $epicLink

if ((Get-ShortcutGameId) -and (Start-Watcher)) { exit }   # the wait happens outside Steam's count

# fallback: wait here (counted), then stay for the game
if (Wait-GameStart) { Wait-GameEnd } else { exit 1 }
