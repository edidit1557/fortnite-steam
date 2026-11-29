# 포트나이트 Steam 바로가기 설정 (Setup.cmd 가 실행합니다)
#
#  1. 실행 스크립트를 설치 폴더(기본 %LOCALAPPDATA%\FortniteSteam)에 복사하고 다운로드 차단을 풉니다.
#  2. Steam 을 잠시 닫고, Steam 라이브러리에 "Fortnite" 비 Steam 게임 바로가기를 추가하거나 고칩니다.
#     (shortcuts.vdf 는 바꾸기 전에 같은 폴더에 백업합니다)
#  3. Epic 런처에서 직접 켠 게임도 Steam 플레이 시간에 들어가도록 시작 프로그램에 감시기를 등록합니다.
#  4. Millennium 이 설치되어 있으면 External Data Sources 플러그인(수정본)을 설치하고
#     이 바로가기에 한국어 게임플레이 피드를 연결합니다. Non-Steam Playtimes 플러그인과
#     Glass Dusk 테마(둘 다 수정본, 자동 업데이트 꺼짐)도 설치합니다. 테마는 켜지 않습니다.
#  5. 라이브러리 이미지(표지, 로고, 배경, 넓은 표지)를 바로 적용하고, 닫았던 Steam 을 다시 켭니다.
#
# 다시 실행해도 됩니다: 이미 있는 바로가기와 설정은 새로 만들지 않고 고칩니다.

param(
  [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'FortniteSteam'),
  [switch]$Yes,               # 묻지 않고 진행
  [switch]$NoPlugin,          # Millennium 플러그인과 피드 설정은 건너뜀
  # 시험용
  [string]$SteamPath,
  [string]$AccountId,
  [string]$StartupDir = [Environment]::GetFolderPath('Startup'),
  [switch]$NoSteamControl,    # Steam 을 닫거나 켜지 않음
  [switch]$NoArtwork          # 라이브러리 이미지 적용을 건너뜀
)

$ErrorActionPreference = 'Stop'
$steamWasRunning = $false
trap {
  Write-Host ''
  Write-Host "설정을 마치지 못했습니다: $($_.Exception.Message)" -ForegroundColor Red
  Write-Host '이미 바꾼 Steam 파일은 같은 폴더의 백업(*.bak-날짜)으로 되돌릴 수 있습니다.' -ForegroundColor Red
  if ($steamWasRunning) { Start-Process -FilePath (Join-Path $SteamPath 'steam.exe') }
  exit 1
}
$package  = $PSScriptRoot
$appName  = 'Fortnite'
$feedUrl  = 'https://edidit1557.github.io/fortnite-feed/feed.xml'
$pluginId = 'io.tsukasa.external-data-sources'
$playtimesId = 'non-steam-playtimes'
$themeId  = 'glass-dusk'
$wscript  = Join-Path $env:SystemRoot 'System32\wscript.exe'

function Say([string]$text, [string]$color = 'Gray') { Write-Host $text -ForegroundColor $color }
function Step([string]$text) { Write-Host ''; Write-Host "== $text" -ForegroundColor Cyan }
function Confirm-Step([string]$question) {
  if ($Yes) { return $true }
  $answer = Read-Host "$question [Y/n]"
  return ($answer -eq '' -or $answer -match '^(y|yes|ㅛ|네|예)$')
}

# ---------------------------------------------------------------------------------------------
# Binary VDF (shortcuts.vdf): 0x00 map, 0x01 string, 0x02 int32, 0x03 float, 0x07 uint64, 0x08 end
# ---------------------------------------------------------------------------------------------
function Read-Vdf([byte[]]$bytes) {
  $script:vdfBytes = $bytes
  $script:vdfPos = 0
  $root = Read-VdfMap
  if ($script:vdfPos -ne $bytes.Length) { throw "shortcuts.vdf: unexpected data after byte $script:vdfPos" }
  return , $root
}

function Read-VdfString {
  $start = $script:vdfPos
  while ($script:vdfBytes[$script:vdfPos] -ne 0) { $script:vdfPos++ }
  $text = [Text.Encoding]::UTF8.GetString($script:vdfBytes, $start, $script:vdfPos - $start)
  $script:vdfPos++
  return $text
}

function Read-VdfMap {
  $items = New-Object System.Collections.ArrayList
  while ($true) {
    if ($script:vdfPos -ge $script:vdfBytes.Length) { throw 'shortcuts.vdf: file ends inside a section' }
    $type = $script:vdfBytes[$script:vdfPos]; $script:vdfPos++
    if ($type -eq 8) { return , $items }
    $key = Read-VdfString
    switch ($type) {
      0 { $value = Read-VdfMap }
      1 { $value = Read-VdfString }
      2 { $value = [BitConverter]::ToInt32($script:vdfBytes, $script:vdfPos); $script:vdfPos += 4 }
      3 { $value = [BitConverter]::ToSingle($script:vdfBytes, $script:vdfPos); $script:vdfPos += 4 }
      7 { $value = [BitConverter]::ToUInt64($script:vdfBytes, $script:vdfPos); $script:vdfPos += 8 }
      default { throw "shortcuts.vdf: unknown field type $type" }
    }
    [void]$items.Add([pscustomobject]@{ T = [int]$type; K = $key; V = $value })
  }
}

function Write-VdfString([IO.BinaryWriter]$w, [string]$text) {
  $w.Write([Text.Encoding]::UTF8.GetBytes($text)); $w.Write([byte]0)
}

function Write-VdfMap([IO.BinaryWriter]$w, $items) {
  foreach ($item in $items) {
    $w.Write([byte]$item.T)
    Write-VdfString $w $item.K
    switch ($item.T) {
      0 { Write-VdfMap $w $item.V }
      1 { Write-VdfString $w ([string]$item.V) }
      2 { $w.Write([int32]$item.V) }
      3 { $w.Write([single]$item.V) }
      7 { $w.Write([uint64]$item.V) }
    }
  }
  $w.Write([byte]8)
}

function ConvertTo-VdfBytes($root) {
  $stream = New-Object IO.MemoryStream
  $w = New-Object IO.BinaryWriter($stream)
  Write-VdfMap $w $root
  $w.Flush()
  return , $stream.ToArray()
}

function Get-VdfField($map, [string]$key) { $map | Where-Object { $_.K -ieq $key } | Select-Object -First 1 }

function Set-VdfField($map, [int]$type, [string]$key, $value) {
  $field = Get-VdfField $map $key
  if ($field) { $field.T = $type; $field.V = $value } else { [void]$map.Add([pscustomobject]@{ T = $type; K = $key; V = $value }) }
}

# Steam's classic id for a shortcut: crc32(exe + name) with the top bit set
function Get-ShortcutAppId([string]$exe, [string]$name) {
  $table = New-Object 'uint32[]' 256
  for ($i = 0; $i -lt 256; $i++) {
    $c = [uint32]$i
    for ($k = 0; $k -lt 8; $k++) { if ($c -band 1) { $c = [uint32](0xEDB88320 -bxor ($c -shr 1)) } else { $c = [uint32]($c -shr 1) } }
    $table[$i] = $c
  }
  $crc = [uint32]::MaxValue
  foreach ($byte in [Text.Encoding]::UTF8.GetBytes($exe + $name)) { $crc = [uint32]($table[($crc -bxor $byte) -band 0xFF] -bxor ($crc -shr 8)) }
  $crc = [uint32]($crc -bxor [uint32]::MaxValue)
  return [uint32]($crc -bor [uint32]2147483648)
}

# 패키지 폴더를 Millennium 폴더에 설치합니다. 내용이 다르면 기존 폴더를 설치 폴더\backup 에 남기고
# $keep 에 있는 파일(예: 플레이 시간 기록)만 그대로 둔 채 바꿉니다.
function Get-FolderHashes([string]$dir, [string[]]$skip) {
  $map = @{}
  Get-ChildItem -LiteralPath $dir -Recurse -Force -File | ForEach-Object {
    $rel = $_.FullName.Substring($dir.Length).TrimStart('\')
    if ($skip -notcontains $rel) { $map[$rel] = (Get-FileHash -LiteralPath $_.FullName).Hash }
  }
  return $map
}

function Install-Folder([string]$from, [string]$to, [string[]]$keep = @()) {
  $name = Split-Path $to -Leaf
  if (Test-Path $to) {
    $want = Get-FolderHashes $from @()
    $have = Get-FolderHashes $to $keep
    $same = $want.Count -eq $have.Count -and -not ($want.Keys | Where-Object { $have[$_] -ne $want[$_] })
    if ($same) { Say "$name : 이미 같은 버전입니다."; return }
    $keepDir = Join-Path $InstallDir 'backup'
    New-Item -ItemType Directory -Force -Path $keepDir | Out-Null
    $kept = Join-Path $keepDir ("$name-{0:yyyyMMdd-HHmmss}" -f (Get-Date))
    Copy-Item -LiteralPath $to -Destination $kept -Recurse
    Get-ChildItem -LiteralPath $to -Force | Where-Object { $keep -notcontains $_.Name } | Remove-Item -Recurse -Force
    Say "기존 $name 백업: $kept"
  }
  New-Item -ItemType Directory -Force -Path $to | Out-Null
  Get-ChildItem -LiteralPath $from -Force | Copy-Item -Destination $to -Recurse -Force
  Get-ChildItem -LiteralPath $to -Recurse -Force -File | Unblock-File
  Say "$name 를 설치했습니다."
}

function Set-Property($object, [string]$name, $value) {
  $object | Add-Member -NotePropertyName $name -NotePropertyValue $value -Force
}

function ConvertTo-Int32([uint32]$value) { [BitConverter]::ToInt32([BitConverter]::GetBytes($value), 0) }
function ConvertTo-UInt32([int32]$value) { [BitConverter]::ToUInt32([BitConverter]::GetBytes($value), 0) }

# ---------------------------------------------------------------------------------------------
Write-Host '포트나이트 Steam 바로가기 설정' -ForegroundColor White

# Steam 위치와 계정
Step 'Steam 확인'
if (-not $SteamPath) { $SteamPath = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath }
if (-not $SteamPath -or -not (Test-Path $SteamPath)) { throw 'Steam 설치 폴더를 찾지 못했습니다. Steam 을 설치하고 한 번 로그인한 뒤 다시 실행해 주세요.' }
$SteamPath = [IO.Path]::GetFullPath((Resolve-Path $SteamPath).Path)
Say "Steam: $SteamPath"

if (-not $AccountId) {
  $accounts = @(Get-ChildItem -Path (Join-Path $SteamPath 'userdata') -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^\d+$' -and $_.Name -ne '0' -and (Test-Path (Join-Path $_.FullName 'config')) })
  if ($accounts.Count -eq 0) { throw 'Steam 계정 폴더(userdata)가 없습니다. Steam 에 한 번 로그인한 뒤 다시 실행해 주세요.' }
  if ($accounts.Count -eq 1) { $AccountId = $accounts[0].Name }
  else {
    # 가장 최근에 로그인한 계정 (loginusers.vdf: MostRecent, 없으면 timestamp 가 가장 큰 계정)
    $login = Join-Path $SteamPath 'config\loginusers.vdf'
    $best = $null
    if (Test-Path $login) {
      $text = Get-Content -Path $login -Raw -Encoding UTF8
      $found = [regex]::Matches($text, '"(\d{17})"\s*\{([^}]*)\}') | ForEach-Object {
        $body = $_.Groups[2].Value
        [pscustomobject]@{
          Id = [string]([uint64]$_.Groups[1].Value - 76561197960265728)
          Recent = [bool]($body -match '"MostRecent"\s*"1"')
          Time = if ($body -match '"timestamp"\s*"(\d+)"') { [uint64]$Matches[1] } else { 0 }
        }
      } | Where-Object { $accounts.Name -contains $_.Id } | Sort-Object Recent, Time -Descending
      if ($found) { $best = @($found)[0].Id }
    }
    if (-not $best) { throw ('Steam 계정이 여러 개입니다. 사용할 계정 번호를 지정해 주세요: setup.ps1 -AccountId <번호>  (' + ($accounts.Name -join ', ') + ')') }
    $AccountId = $best
  }
}
$configDir = Join-Path $SteamPath "userdata\$AccountId\config"
if (-not (Test-Path $configDir)) { New-Item -ItemType Directory -Force -Path $configDir | Out-Null }
Say "계정 폴더: userdata\$AccountId"

# Steam 닫기 (바로가기 목록은 Steam 이 꺼져 있을 때만 바꿀 수 있습니다)
if (-not $NoSteamControl -and (Get-Process steam -ErrorAction SilentlyContinue)) {
  Step 'Steam 닫기'
  if (-not (Confirm-Step 'Steam 이 실행 중입니다. 설정을 위해 Steam 을 잠시 닫을까요?')) { throw '취소했습니다. Steam 을 닫고 다시 실행해 주세요.' }
  $steamWasRunning = $true
  Start-Process -FilePath (Join-Path $SteamPath 'steam.exe') -ArgumentList '-shutdown'
  $deadline = (Get-Date).AddSeconds(90)
  while ((Get-Process steam -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
  if (Get-Process steam -ErrorAction SilentlyContinue) { throw 'Steam 이 닫히지 않았습니다. 직접 종료한 뒤 다시 실행해 주세요.' }
  Say 'Steam 을 닫았습니다.'
}

# 1. 파일 복사
Step "실행 스크립트 설치: $InstallDir"
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
$source = Join-Path $package 'files'
foreach ($name in 'fortnite-steam.vbs', 'fortnite-steam.ps1', 'fortnite-artwork.ps1', 'icon.png') {
  Copy-Item -Path (Join-Path $source $name) -Destination (Join-Path $InstallDir $name) -Force
}
New-Item -ItemType Directory -Force -Path (Join-Path $InstallDir 'artwork') | Out-Null
foreach ($name in 'cover.jpg', 'logo.png', 'logo-position.json') {   # 사용자가 바꿔 둔 기준 이미지는 덮어쓰지 않음
  $target = Join-Path $InstallDir "artwork\$name"
  if (-not (Test-Path $target)) { Copy-Item -Path (Join-Path $source "artwork\$name") -Destination $target }
}
Get-ChildItem -Path $InstallDir -Recurse -File | Unblock-File
$vbs  = Join-Path $InstallDir 'fortnite-steam.vbs'
$icon = Join-Path $InstallDir 'icon.png'
Say '복사하고 다운로드 차단을 풀었습니다.'

# 2. Steam 바로가기
Step 'Steam 라이브러리 바로가기'
$vdfPath = Join-Path $configDir 'shortcuts.vdf'
if (Test-Path $vdfPath) {
  $original = [IO.File]::ReadAllBytes($vdfPath)
  $root = Read-Vdf $original
  $roundTrip = [Convert]::ToBase64String((ConvertTo-VdfBytes $root))
  if ($roundTrip -ne [Convert]::ToBase64String($original)) {
    throw 'shortcuts.vdf 를 그대로 다시 쓸 수 없는 형식이라 건드리지 않았습니다.'
  }
} else {
  $original = $null
  $root = New-Object System.Collections.ArrayList
}
$list = Get-VdfField $root 'shortcuts'
if (-not $list) { $list = [pscustomobject]@{ T = 0; K = 'shortcuts'; V = (New-Object System.Collections.ArrayList) }; [void]$root.Add($list) }
$entries = $list.V

$exe = '"' + $wscript + '"'
$ours = $entries | Where-Object {
  $_.T -eq 0 -and ((Get-VdfField $_.V 'LaunchOptions').V + ' ' + (Get-VdfField $_.V 'Exe').V) -match 'fortnite-steam\.vbs'
} | Select-Object -First 1

if ($ours) {
  $entry = $ours.V
  $appId = ConvertTo-UInt32 (Get-VdfField $entry 'appid').V
  Say "이미 있는 바로가기를 고칩니다 (앱 ID $appId)."
} else {
  $used = @($entries | ForEach-Object { $f = Get-VdfField $_.V 'appid'; if ($f) { ConvertTo-UInt32 $f.V } })
  $appId = Get-ShortcutAppId $exe $appName
  while ($used -contains $appId) { $appId = [uint32]((Get-Random -Minimum 0 -Maximum 2147483647) -bor 2147483648) }
  $entry = New-Object System.Collections.ArrayList
  Set-VdfField $entry 2 'appid' (ConvertTo-Int32 $appId)
  Set-VdfField $entry 1 'AppName' $appName
  foreach ($field in @(
      @(1, 'Exe', ''), @(1, 'StartDir', ''), @(1, 'icon', ''), @(1, 'ShortcutPath', ''), @(1, 'LaunchOptions', ''),
      @(2, 'IsHidden', 0), @(2, 'AllowDesktopConfig', 1), @(2, 'AllowOverlay', 1), @(2, 'OpenVR', 0), @(2, 'Devkit', 0),
      @(1, 'DevkitGameID', ''), @(2, 'DevkitOverrideAppID', 0), @(2, 'LastPlayTime', 0), @(1, 'FlatpakAppID', ''),
      @(1, 'sortas', ''))) {
    Set-VdfField $entry $field[0] $field[1] $field[2]
  }
  Set-VdfField $entry 0 'tags' (New-Object System.Collections.ArrayList)
  $index = 0
  while ($entries | Where-Object { $_.K -eq [string]$index }) { $index++ }
  [void]$entries.Add([pscustomobject]@{ T = 0; K = [string]$index; V = $entry })
  Say "새 바로가기를 추가합니다 (앱 ID $appId)."
}
Set-VdfField $entry 1 'Exe' $exe
Set-VdfField $entry 1 'StartDir' ('"' + (Split-Path $wscript) + '"')
Set-VdfField $entry 1 'icon' $icon
Set-VdfField $entry 1 'LaunchOptions' ('"' + $vbs + '"')

$bytes = ConvertTo-VdfBytes $root
if ($original) {
  $backup = "$vdfPath.bak-{0:yyyyMMdd-HHmmss}" -f (Get-Date)
  Copy-Item -Path $vdfPath -Destination $backup
  Say "기존 목록 백업: $backup"
}
[IO.File]::WriteAllBytes($vdfPath, $bytes)
Say '바로가기를 저장했습니다.'

# 3. 시작 프로그램 감시기
Step '시작 프로그램 등록 (Epic 런처로 켠 게임도 플레이 시간에 포함)'
New-Item -ItemType Directory -Force -Path $StartupDir | Out-Null
$lnkPath = Join-Path $StartupDir 'Fortnite Steam playtime monitor.lnk'
$shell = New-Object -ComObject WScript.Shell
$lnk = $shell.CreateShortcut($lnkPath)
$lnk.TargetPath = $wscript
$lnk.Arguments = '"' + $vbs + '" -Monitor'
$lnk.WorkingDirectory = $InstallDir
$lnk.WindowStyle = 1
$lnk.Description = 'Counts Fortnite started from the Epic launcher in Steam'
$lnk.Save()
if (-not $NoSteamControl) { Start-Process -FilePath $wscript -ArgumentList ('"' + $vbs + '" -Monitor') }   # 이미 돌고 있으면 새 감시기는 스스로 끝납니다
Say "등록했습니다: $lnkPath"

# 4. Millennium 플러그인과 피드
Step 'Millennium 플러그인과 테마 (피드, 플레이 시간, Glass Dusk)'
$millennium = Join-Path $SteamPath 'millennium'
if ($NoPlugin) {
  Say '건너뜁니다 (-NoPlugin).'
} elseif (-not (Test-Path $millennium)) {
  Say 'Millennium 이 설치되어 있지 않아 플러그인과 테마 설치는 건너뜁니다.' 'Yellow'
  Say '  소식 카드, 플레이 시간 표시, 테마를 쓰려면 https://steambrew.app 에서 Millennium 을 설치한 뒤' 'Yellow'
  Say '  Setup.cmd 를 한 번 더 실행해 주세요. 나머지 기능(실행, 플레이 시간, 라이브러리 이미지)은 이미 동작합니다.' 'Yellow'
} else {
  $pluginDir = Join-Path $millennium 'plugins'
  New-Item -ItemType Directory -Force -Path $pluginDir | Out-Null
  $star = Join-Path $pluginDir "$pluginId.star"
  $newStar = Join-Path $package "plugin\$pluginId.star"
  if ((Test-Path $star) -and ((Get-FileHash $star).Hash -ne (Get-FileHash $newStar).Hash)) {
    $keep = Join-Path $InstallDir 'backup'
    New-Item -ItemType Directory -Force -Path $keep | Out-Null
    $kept = Join-Path $keep ("$pluginId-{0:yyyyMMdd-HHmmss}.star" -f (Get-Date))
    Copy-Item -Path $star -Destination $kept
    Say "기존 플러그인 백업: $kept"
  }
  Copy-Item -Path $newStar -Destination $star -Force
  Say 'External Data Sources 플러그인을 설치했습니다.'

  # 수정본이라 Millennium 자동 업데이트 연결(metadata.json)을 빼고 설치합니다. 플레이 시간 기록은 그대로 둡니다.
  Install-Folder (Join-Path $package "plugin\$playtimesId") (Join-Path $pluginDir $playtimesId) @('sessions.json', 'sessions.json.tmp')
  Install-Folder (Join-Path $package "theme\$themeId") (Join-Path $millennium "themes\$themeId")

  $configPath = Join-Path $millennium 'config\config.json'
  New-Item -ItemType Directory -Force -Path (Split-Path $configPath) | Out-Null
  if (Test-Path $configPath) {
    Copy-Item -Path $configPath -Destination ("$configPath.bak-{0:yyyyMMdd-HHmmss}" -f (Get-Date))
    $config = Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
  } else {
    $config = [pscustomobject]@{}
  }
  if (-not $config.plugins) { $config | Add-Member -NotePropertyName plugins -NotePropertyValue ([pscustomobject]@{}) -Force }
  $enabled = @($config.plugins.enabledPlugins | Where-Object { $_ })
  foreach ($id in $playtimesId, $pluginId) { if ($enabled -notcontains $id) { $enabled += $id } }
  $config.plugins | Add-Member -NotePropertyName enabledPlugins -NotePropertyValue ([object[]]$enabled) -Force
  if (-not $config.plugins.$pluginId) { $config.plugins | Add-Member -NotePropertyName $pluginId -NotePropertyValue ([pscustomobject]@{}) -Force }
  $plugin = $config.plugins.$pluginId
  if (-not $plugin.config) { $plugin | Add-Member -NotePropertyName config -NotePropertyValue ([pscustomobject]@{}) -Force }
  $plugin.config | Add-Member -NotePropertyName ([string]$appId) -Force -NotePropertyValue ([pscustomobject]@{
    feed = $feedUrl; maxItemsFromFeedInWhatsNew = 3; showFeedInWhatsNew = $true
  })

  # 테마: 설치만 하고 켜지는 않습니다(활성 테마는 그대로). 이 테마 설정이 아직 없을 때만 공유한 설정(조건, 색상)을
  # 미리 넣어 두어, 받는 사람이 직접 켜면 같은 모습으로 보이게 합니다. 받는 사람이 바꾼 설정은 그대로 둡니다.
  if (-not $config.themes) { Set-Property $config themes ([pscustomobject]@{}) }
  $themes = $config.themes
  if (-not $themes.conditions) { Set-Property $themes conditions ([pscustomobject]@{}) }
  if (-not $themes.themeColors) { Set-Property $themes themeColors ([pscustomobject]@{}) }
  if (-not $themes.conditions.$themeId) {
    $shared = Get-Content -Path (Join-Path $package "theme\$themeId-settings.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    Set-Property $themes.conditions $themeId $shared.conditions
    Set-Property $themes.themeColors $themeId $shared.themeColors
  }
  if ($themes.activeTheme -eq $themeId) {
    $themeNote = 'Glass Dusk 테마는 이미 켜져 있어 그대로 두었습니다.'
  } else {
    $themeNote = 'Glass Dusk 테마를 설치만 했습니다. 쓰려면 Steam 의 Millennium 설정 > 테마에서 Glass Dusk 를 고르세요.'
  }

  [IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 64), (New-Object Text.UTF8Encoding($false)))
  Say "플러그인을 켜고 피드를 연결했습니다: $feedUrl"
  Say $themeNote
}

# 5. 라이브러리 이미지
if (-not $NoArtwork) {
  Step '라이브러리 이미지 (표지, 로고, 배경, 넓은 표지)'
  $grid = Join-Path $configDir 'grid'
  & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $InstallDir 'fortnite-artwork.ps1') -GridDir $grid -AppId ([string]$appId) -Force
  $log = Join-Path $InstallDir 'artwork\artwork.log'
  if (Test-Path $log) { Get-Content -Path $log -Encoding UTF8 | Select-Object -Last 4 | ForEach-Object { Say "  $_" } }
}

if ($steamWasRunning) {
  Step 'Steam 다시 켜기'
  Start-Process -FilePath (Join-Path $SteamPath 'steam.exe')
}

Write-Host ''
Write-Host '설정을 마쳤습니다. Steam 라이브러리에서 "Fortnite" 를 실행해 보세요.' -ForegroundColor Green
