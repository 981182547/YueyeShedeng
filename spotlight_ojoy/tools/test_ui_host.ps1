param(
  [string]$MinGW = 'D:/BAIDUBEIFEN/Tool/mingw64/bin',
  [int]$Jobs = 8
)
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$build = Join-Path $project 'design/build/host-ui-ninja'
if (!(Test-Path -LiteralPath (Join-Path $project 'design/lvgl/lvgl.h'))) {
  throw 'Download official LVGL v9.4.0 to design/lvgl first. See tools/host_ui/README.md.'
}
$previousPath = $env:PATH
$env:PATH = "$MinGW;$env:PATH"
try {
  & cmake -S (Join-Path $PSScriptRoot 'host_ui') -B $build -G Ninja "-DCMAKE_MAKE_PROGRAM=$MinGW/ninja.exe" "-DCMAKE_C_COMPILER=$MinGW/gcc.exe" "-DCMAKE_CXX_COMPILER=$MinGW/g++.exe" -DCMAKE_BUILD_TYPE=Debug
  if ($LASTEXITCODE -ne 0) { throw 'Host configure failed' }
  & cmake --build $build --parallel $Jobs
  if ($LASTEXITCODE -ne 0) { throw 'Host build failed' }
  & ctest --test-dir $build --output-on-failure
  if ($LASTEXITCODE -ne 0) { throw 'Host UI assertions failed' }
  Get-Content -LiteralPath (Join-Path $PSScriptRoot 'host_screenshots/test-results.txt')
} finally { $env:PATH = $previousPath }
