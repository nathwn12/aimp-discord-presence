param(
  [switch]$Clean
)

$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
Set-Location $Repo

$timings = [ordered]@{}
function Invoke-Phase([string]$Name, [scriptblock]$Body) {
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  Write-Host "`n=== $Name ==="
  & $Body
  $sw.Stop()
  $timings[$Name] = $sw.Elapsed
  Write-Host ("--- {0}: {1:mm\:ss\.f}" -f $Name, $sw.Elapsed)
}
function Assert-Ok([string]$What) {
  if ($LASTEXITCODE -ne 0) { throw "$What failed with exit code $LASTEXITCODE" }
}

$BuildDir  = Join-Path $Repo 'build'
$DllPath   = Join-Path $Repo 'output\Release\aimp_discordPresence\x64\aimp_discordPresence.dll'
$TestDir   = Join-Path $BuildDir 'tests'
$TestExe   = Join-Path $TestDir 'cover_publisher_tests.exe'
$Total     = [System.Diagnostics.Stopwatch]::StartNew()

Invoke-Phase 'configure' {
  if ($Clean -and (Test-Path $BuildDir)) {
    Remove-Item -Recurse -Force $BuildDir
    Write-Host 'clean: removed build/'
  }
  $cache = Join-Path $BuildDir 'CMakeCache.txt'
  $headFile = Join-Path $BuildDir '.release-head'
  $script:Head = (& git rev-parse HEAD).Trim()
  $configuredHead = if (Test-Path $headFile) { (Get-Content $headFile -Raw).Trim() } else { '' }
  if ((-not (Test-Path $cache)) -or ($configuredHead -ne $script:Head)) {
    & cmake -B $BuildDir -A x64 -DAUTOVERSIONING=ON
    Assert-Ok 'cmake configure'
  } else {
    Write-Host 'configure: cache current for HEAD, skipping (ZERO_CHECK re-runs cmake if CMakeLists changed)'
  }
}

Invoke-Phase 'build' {
  & cmake --build $BuildDir --config Release --parallel
  Assert-Ok 'cmake build'
  if (-not (Test-Path $DllPath)) { throw "expected DLL missing: $DllPath" }
  Write-Host "dll: $DllPath"
}

Invoke-Phase 'test' {
  $sources = @(
    'tests\cover_publisher_tests.cpp',
    'src\cover_publisher.cpp', 'src\cover_publisher.h',
    'src\album_art.cpp', 'src\album_art.h',
    'src\local_art.cpp',
    'src\presence_layout.h', 'src\utils.h'
  ) | ForEach-Object { Join-Path $Repo $_ }
  $artSources = @(
    'tests\album_art_tests.cpp',
    'src\album_art.cpp', 'src\album_art.h'
  ) | ForEach-Object { Join-Path $Repo $_ }
  $ArtTestExe = Join-Path $TestDir 'album_art_tests.exe'
  $newest = ($sources | ForEach-Object { (Get-Item $_).LastWriteTime } | Measure-Object -Maximum).Maximum
  $newestArt = ($artSources | ForEach-Object { (Get-Item $_).LastWriteTime } | Measure-Object -Maximum).Maximum
  if ((-not (Test-Path $TestExe)) -or ((Get-Item $TestExe).LastWriteTime -lt $newest) -or
      (-not (Test-Path $ArtTestExe)) -or ((Get-Item $ArtTestExe).LastWriteTime -lt $newestArt)) {
    if (-not (Test-Path $TestDir)) { New-Item -ItemType Directory $TestDir | Out-Null }
    $vswhere = (Get-Command vswhere -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue)
    if (-not $vswhere) { $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe' }
    $vsInstall = if (Test-Path $vswhere) { ((& $vswhere -latest -products * -property installationPath) | Select-Object -First 1).Trim() } else { '' }
    $vsdev = if ($vsInstall) { Join-Path $vsInstall 'Common7\Tools\VsDevCmd.bat' } else { '' }
    if ((-not $vsdev) -or (-not (Test-Path $vsdev))) {
      if ($env:VSINSTALLDIR) { $vsdev = Join-Path $env:VSINSTALLDIR 'Common7\Tools\VsDevCmd.bat' }
    }
    if (-not (Test-Path $vsdev)) { throw 'VsDevCmd not found (vswhere -latest + VSINSTALLDIR fallback failed)' }
    $envDump = & cmd /c "`"$vsdev`" -arch=x64 >nul && set" 2>$null
    foreach ($line in $envDump) {
      $i = $line.IndexOf('=')
      if ($i -gt 0) { Set-Item -Path ("env:" + $line.Substring(0, $i)) -Value $line.Substring($i + 1) }
    }
    if ((-not (Test-Path $TestExe)) -or ((Get-Item $TestExe).LastWriteTime -lt $newest)) {
      & cl /nologo /std:c++17 /W4 /WX /EHsc `
        "/I$(Join-Path $Repo 'lib\aimp-sdk\Sources\Cpp')" `
        "/I$(Join-Path $Repo 'lib\aimp-glue')" `
        (Join-Path $Repo 'tests\cover_publisher_tests.cpp') `
        (Join-Path $Repo 'src\album_art.cpp') `
        "/Fo$TestDir\\" "/Fe$TestExe" /link winhttp.lib user32.lib
      Assert-Ok 'cl (test build)'
    }
    if ((-not (Test-Path $ArtTestExe)) -or ((Get-Item $ArtTestExe).LastWriteTime -lt $newestArt)) {
      & cl /nologo /std:c++17 /W4 /WX /EHsc `
        (Join-Path $Repo 'tests\album_art_tests.cpp') `
        (Join-Path $Repo 'src\album_art.cpp') `
        "/Fo$TestDir\\" "/Fe$ArtTestExe" /link winhttp.lib user32.lib
      Assert-Ok 'cl (album_art test build)'
    }
  } else {
    Write-Host 'test build: exes newer than all sources, skipping recompile'
  }
  & $TestExe
  Assert-Ok 'cover_publisher_tests'
  & $ArtTestExe
  Assert-Ok 'album_art_tests'
}

Invoke-Phase 'stamp' {
  $ver = (Get-Content (Join-Path $Repo 'src\product.version') | Where-Object { $_ -match '\S' })
  $buildNum = (& git rev-list --count HEAD).Trim()
  $sha = (& git rev-parse --short HEAD).Trim()
  $version = "$($ver[0]).$($ver[1]).$($ver[2]).$buildNum"
  $stamped = Join-Path (Split-Path $DllPath) "aimp_discordPresence-$version-$sha.dll"
  Copy-Item -Force $DllPath $stamped
  Write-Host "version: $version sha: $sha"
  Write-Host "stamped: $stamped"
  $script:Head | Set-Content (Join-Path $BuildDir '.release-head') -NoNewline
  $script:StampedDll = $stamped
}

$Total.Stop()
Write-Host "`n=== timing summary ==="
foreach ($k in $timings.Keys) {
  if ($timings[$k] -is [timespan]) { Write-Host ("  {0,-10} {1:mm\:ss\.f}" -f $k, $timings[$k]) }
}
Write-Host ("  {0,-10} {1:mm\:ss\.f}" -f 'total', $Total.Elapsed)
Write-Host "`nrelease ok: $($script:StampedDll)"
