# Keeps the Fortnite Steam shortcut's library artwork in place. Started hidden by
# fortnite-steam.ps1 on every launch; it never delays the game.
#
#   Cover (<appid>p.*), logo (<appid>_logo.*) and logo position (<appid>.json):
#     missing -> restored from the saved copies in .\artwork\ (made from the artwork applied when
#     this was set up); present -> left alone.
#   Background (<appid>_hero.*): the newest key art loading screen from fortnite-api.com
#     (/v2/cosmetics/br/search/all?type=loadingscreen; Epic ships season and event key art as
#     loading screens, ids like LoadingScreen_S43KeyArt or LoadingScreen_DelilahKA2). Its 2048x1024
#     "background" image, if at least $minWidth px wide and naming no other mode (id, name or set),
#     is cropped to the hero ratio (centered across, a little above center down; see $cropAnchorY)
#     and scaled to 3840x1240. Applied when missing or when a different key art becomes the newest.
#     The same key art also becomes the wide cover (<appid>.*, Big Picture), cropped the same way to 920x430.
#     If fortnite-api.com cannot be reached, a missing background or wide cover is restored from the
#     last applied copy.
#
# Steam reads custom artwork when it starts, so a file restored while Steam is open shows after a restart.
# Log: .\artwork\artwork.log

param(
  [string]$GridDir,      # testing: use this grid folder instead of Steam's
  [string]$AppId,        # testing: use this shortcut app id
  [switch]$Force         # check for a new background even if it was checked a moment ago
)

$minWidth     = 1920
$heroWidth    = 3840
$heroHeight   = 1240
$wideWidth    = 920    # wide cover (<appid>.png, Big Picture and the library's horizontal shelves)
$wideHeight   = 430
# Where the crop sits vertically: 0 = top edge, 0.5 = centered. Above center keeps faces, which key art
# tends to place high, and Steam covers the bottom of the background with the logo and the play bar.
$cropAnchorY  = 0.3
$checkEverySec = 600   # Play starts this script more than once per session (relaunch); one look is enough
# Other Fortnite modes: key art whose id, name or set names one of these is skipped (whole words,
# any case; ids are split at capitals, so ReloadRopeSmileKeyArt reads "Reload Rope Smile Key Art").
# Juno, Sparks and Delmar are Epic's internal names for LEGO Fortnite, Festival and Rocket Racing.
$otherModes = @('Reload', 'LEGO', 'Juno', 'Festival', 'Sparks', 'Rocket Racing', 'Delmar', 'Creative', 'UEFN',
                'Save the World', 'STW', 'Ballistic', 'OG', 'Blitz', 'Delulu', 'Brick Life', 'Runners')
$listUrl   = 'https://fortnite-api.com/v2/cosmetics/br/search/all?type=loadingscreen&language=en'
$userAgent = 'FortniteSteamArtwork/1.0 (personal Steam library helper)'

$dir     = Join-Path $PSScriptRoot 'artwork'
$logFile = Join-Path $dir 'artwork.log'
$stateFile = Join-Path $dir 'state.json'

function Write-Log([string]$text) {
  $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $text
  try {
    Add-Content -Path $logFile -Value $line -Encoding UTF8
    $lines = @(Get-Content -Path $logFile -Encoding UTF8)
    if ($lines.Count -gt 300) { Set-Content -Path $logFile -Value $lines[-200..-1] -Encoding UTF8 }
  } catch { }
}

# Steam grid folder and app id of the shortcut that runs fortnite-steam (see fortnite-steam.ps1)
function Find-Shortcut {
  $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
  if (-not $steam) { $steam = 'C:\Program Files (x86)\Steam' }
  $latin1 = [Text.Encoding]::GetEncoding(28591)
  $marker = [string][char]2 + 'appid' + [char]0
  foreach ($file in Get-ChildItem -Path (Join-Path $steam 'userdata\*\config\shortcuts.vdf') -ErrorAction SilentlyContinue) {
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $text  = $latin1.GetString($bytes)
    $at    = $text.IndexOf($marker, [StringComparison]::Ordinal)
    while ($at -ge 0) {
      $next  = $text.IndexOf($marker, $at + 1, [StringComparison]::Ordinal)
      $entry = if ($next -ge 0) { $text.Substring($at, $next - $at) } else { $text.Substring($at) }
      if ($entry.IndexOf('fortnite-steam', [StringComparison]::OrdinalIgnoreCase) -ge 0) {
        return @{ Grid = Join-Path $file.DirectoryName 'grid'; AppId = [string][BitConverter]::ToUInt32($bytes, $at + $marker.Length) }
      }
      $at = $next
    }
  }
  return $null
}

function Find-Art([string]$grid, [string]$name) {
  Get-ChildItem -Path $grid -File -ErrorAction SilentlyContinue |
    Where-Object { $_.BaseName -eq $name -and $_.Extension -match '^\.(png|jpe?g|webp)$' } | Select-Object -First 1
}

function Read-State {
  try { if (Test-Path $stateFile) { return Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json } } catch { }
  return $null
}

function Save-State($state) {
  ($state | ConvertTo-Json) | Set-Content -Path $stateFile -Encoding UTF8
}

# Downloads with Windows' curl.exe (some sites refuse PowerShell's own web client)
function Get-File([string]$url, [string]$path) {
  & "$env:SystemRoot\System32\curl.exe" --silent --fail --location --max-time 60 --user-agent $userAgent --output $path $url
  if ($LASTEXITCODE -ne 0) { throw "download failed (curl exit $LASTEXITCODE): $url" }
}

function Get-Json([string]$url) {
  $tmp = [IO.Path]::GetTempFileName()
  try { Get-File $url $tmp; return [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8) | ConvertFrom-Json }
  finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
}

function Get-Image([string]$url) {
  $tmp = [IO.Path]::GetTempFileName()
  try { Get-File $url $tmp; $bytes = [IO.File]::ReadAllBytes($tmp) }
  finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
  return [Drawing.Image]::FromStream((New-Object IO.MemoryStream(, $bytes)))
}

# The other mode a loading screen names, if any: its id split into words, its name and its set
function Test-OtherMode($item) {
  $words = ([regex]::Matches([string]$item.id, '[A-Z]+(?![a-z])|[A-Z]?[a-z]+|\d+') | ForEach-Object { $_.Value }) -join ' '
  $text = '{0} | {1} | {2}' -f $words, $item.name, $item.set.value
  foreach ($mode in $otherModes) {
    if ($text -match ('(?i)(^|[^A-Za-z0-9])' + [regex]::Escape($mode) + '($|[^A-Za-z0-9])')) { return $mode }
  }
  return $null
}

# Key art loading screens: ids with "KeyArt" (any case) or ending in KA / KA2 ...
function Test-KeyArtId([string]$id) { ($id -match '(?i)keyart') -or ($id -cmatch 'KA\d*$') }

# The newest qualifying key art: @{ Id; Title; Added; Image (System.Drawing.Image) }, or $null when
# none qualifies or the newest is the one applied ($knownId)
function Find-KeyArt([string]$knownId) {
  $list = Get-Json $listUrl
  $items = @($list.data | Where-Object { $_.id -and (Test-KeyArtId $_.id) } | Sort-Object { [string]$_.added } -Descending)
  foreach ($item in $items | Select-Object -First 10) {
    $label = "'$($item.name)' ($($item.id))"
    $mode = Test-OtherMode $item
    if ($mode) { Write-Log "skip $label`: other mode ($mode)"; continue }
    if ($knownId -and $item.id -eq $knownId) { return $null }   # the applied one is still the newest
    $url = $item.images.other.background
    if (-not $url) { Write-Log "skip $label`: no background image"; continue }
    $image = Get-Image $url
    if ($image.Width -lt $minWidth) {
      Write-Log "skip $label`: $($image.Width)x$($image.Height) is under $minWidth px wide"
      $image.Dispose(); continue
    }
    return @{ Id = [string]$item.id; Title = [string]$item.name; Added = [string]$item.added; Image = $image }
  }
  return $null
}

# Crop to the $width x $height ratio (centered across, $cropAnchorY down), scale to that size, save as PNG
function Save-Crop([Drawing.Image]$image, [string]$path, [int]$width, [int]$height) {
  $ratio = $width / $height
  if ($image.Width / $image.Height -gt $ratio) {
    $h = $image.Height; $w = [int][Math]::Round($h * $ratio)
  } else {
    $w = $image.Width; $h = [int][Math]::Round($w / $ratio)
  }
  $src = New-Object Drawing.Rectangle ([int](($image.Width - $w) / 2)), ([int](($image.Height - $h) * $cropAnchorY)), $w, $h
  $bmp = New-Object Drawing.Bitmap $width, $height, ([Drawing.Imaging.PixelFormat]::Format24bppRgb)
  $g = [Drawing.Graphics]::FromImage($bmp)
  try {
    $g.InterpolationMode  = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode    = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.CompositingQuality = [Drawing.Drawing2D.CompositingQuality]::HighQuality
    $attr = New-Object Drawing.Imaging.ImageAttributes
    $attr.SetWrapMode([Drawing.Drawing2D.WrapMode]::TileFlipXY)   # no dark seam at the edges
    $g.DrawImage($image, (New-Object Drawing.Rectangle 0, 0, $width, $height), $src.X, $src.Y, $src.Width, $src.Height,
                 [Drawing.GraphicsUnit]::Pixel, $attr)
    $tmp = "$path.tmp"
    $bmp.Save($tmp, [Drawing.Imaging.ImageFormat]::Png)
    Move-Item -Path $tmp -Destination $path -Force
  } finally { $g.Dispose(); $bmp.Dispose() }
}

if ($MyInvocation.InvocationName -eq '.') { return }   # dot-sourced (for testing): functions only

Add-Type -AssemblyName System.Drawing
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
New-Item -ItemType Directory -Force -Path $dir | Out-Null

$mutex = New-Object Threading.Mutex($false, 'Local\GlassDusk-FortniteSteamArtwork')
try { if (-not $mutex.WaitOne(0)) { exit } } catch [Threading.AbandonedMutexException] { }

if (-not ($GridDir -and $AppId)) {
  $found = Find-Shortcut
  if (-not $found) { Write-Log 'Fortnite shortcut not found in Steam shortcuts.vdf'; exit 1 }
  if (-not $GridDir) { $GridDir = $found.Grid }
  if (-not $AppId) { $AppId = $found.AppId }
}
New-Item -ItemType Directory -Force -Path $GridDir | Out-Null

# Cover, logo, logo position: restore what is missing from the saved copies
$saved = @(
  @{ Name = "${AppId}p";    Copy = 'cover' },
  @{ Name = "${AppId}_logo"; Copy = 'logo' },
  @{ Name = $AppId;          Copy = 'logo-position'; Json = $true }
)
foreach ($item in $saved) {
  $copy = Get-ChildItem -Path $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -eq $item.Copy } | Select-Object -First 1
  $present = if ($item.Json) { Test-Path (Join-Path $GridDir "$($item.Name).json") } else { [bool](Find-Art $GridDir $item.Name) }
  if ($present) { continue }
  if (-not $copy) { Write-Log "$($item.Copy) missing and no saved copy"; continue }
  Copy-Item -Path $copy.FullName -Destination (Join-Path $GridDir ($item.Name + $copy.Extension)) -Force
  Write-Log "restored $($item.Copy)"
}

# Background and wide cover: both made from the newest key art
$state = Read-State
$targets = @(
  @{ Name = "${AppId}_hero"; Copy = 'hero';  Width = $heroWidth; Height = $heroHeight },
  @{ Name = $AppId;          Copy = 'wide';  Width = $wideWidth; Height = $wideHeight }
)
$allPresent = -not ($targets | Where-Object { -not (Find-Art $GridDir $_.Name) })
$recent = $state -and $state.lastCheck -and ((Get-Date) - [datetime]$state.lastCheck).TotalSeconds -lt $checkEverySec
if ($allPresent -and $recent -and -not $Force) { exit }

# Make $source (.png or .jpg) the grid image $target.Name, keeping a copy (<copy>-applied.*) for restores
function Set-Art($target, [string]$source, [string]$ext) {
  $current = Find-Art $GridDir $target.Name
  $original = Join-Path $dir "$($target.Copy)-original.*"
  if ($current -and -not (Test-Path $original)) {   # the image before this helper, kept once
    Copy-Item -Path $current.FullName -Destination (Join-Path $dir ("$($target.Copy)-original" + $current.Extension))
  }
  if ($current) { Remove-Item -Path $current.FullName -Force }
  Copy-Item -Path $source -Destination (Join-Path $GridDir ($target.Name + $ext)) -Force
  Get-ChildItem -Path $dir -Filter "$($target.Copy)-applied.*" -File | Remove-Item -Force
  Copy-Item -Path $source -Destination (Join-Path $dir ("$($target.Copy)-applied" + $ext)) -Force
}

# Pick the newest qualifying key art; a missing image means both are made again
$knownId = if ($allPresent -and $state -and $state.keyArtId) { [string]$state.keyArtId } else { '' }
try {
  $art = Find-KeyArt $knownId
  $state = [pscustomobject]@{
    keyArtId = if ($art) { $art.Id } elseif ($state) { $state.keyArtId } else { $null }
    keyArtTitle = if ($art) { $art.Title } elseif ($state) { $state.keyArtTitle } else { $null }
    lastCheck = (Get-Date).ToString('o')
  }
  if ($art) {
    try {
      foreach ($target in $targets) {
        $tmp = Join-Path $dir "$($target.Copy)-new.png"
        try {
          Save-Crop $art.Image $tmp $target.Width $target.Height
          Set-Art $target $tmp '.png'
        } finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
      }
      Write-Log "background and wide cover set to key art '$($art.Title)' ($($art.Id), added $($art.Added.Substring(0, 10)), $($art.Image.Width)x$($art.Image.Height))"
    } finally { $art.Image.Dispose() }
  } else {
    Write-Log "background and wide cover up to date (key art $($state.keyArtId))"
  }
  Save-State $state
} catch {
  Write-Log "key art check failed: $($_.Exception.Message)"
}

foreach ($target in $targets) {
  $lastCopy = Get-ChildItem -Path $dir -Filter "$($target.Copy)-applied.*" -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not (Find-Art $GridDir $target.Name) -and $lastCopy) {
    Copy-Item -Path $lastCopy.FullName -Destination (Join-Path $GridDir ($target.Name + $lastCopy.Extension)) -Force
    Write-Log "restored $($target.Copy) from the last applied copy"
  }
}
