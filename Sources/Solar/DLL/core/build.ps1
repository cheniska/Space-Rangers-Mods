# Builds SolHook (+ tools). Usage: powershell -File build.ps1 [-Test] [-Exe <Rangers.exe>]
#   -Test : also builds and runs gh_selftest + gs_selftest (synthetic code/image, no game needed)
#   -Exe  : also validates tables\SolSymbols.<TDS>.gsym against that exe on disk (gsym_check)
param([switch]$Test, [string]$Exe = '')
$ErrorActionPreference = 'Stop'
$fpc = 'C:\FPC\3.2.2\bin\i386-win32\fpc.exe'
$here = $PSScriptRoot
Set-Location $here
$out = Join-Path $here 'out'
New-Item -ItemType Directory -Force $out | Out-Null

function Build($src, $extra) {
  & $fpc -Twin32 -O2 "-Fu$here" -FE"$out" -FU"$out" @extra $src
  if ($LASTEXITCODE -ne 0) { throw "build failed: $src" }
}

Build 'SolHook.lpr' @("-o$out\SolHook.XenoPlugin.dll")
Build 'tools\gsym_check.lpr' @()

if ($Test) {
  Build 'selftest\gh_selftest.lpr' @()
  Build 'selftest\gs_selftest.lpr' @()
  Build 'selftest\gh_flags_test.lpr' @()
  Push-Location $out
  foreach ($t in 'gh_selftest.exe', 'gs_selftest.exe', 'gh_flags_test.exe') {
    & "$out\$t"
    if ($LASTEXITCODE -ne 0) { Pop-Location; throw "$t exit code $LASTEXITCODE" }
  }
  Pop-Location
}

if ($Exe -ne '') {
  # only the table made for THIS exe (PE TimeDateStamp); tables of older builds stay in the folder for rollback
  $fs = [System.IO.File]::OpenRead($Exe)
  try {
    $br = New-Object System.IO.BinaryReader($fs)
    $fs.Position = 0x3C; $nt = $br.ReadUInt32()
    $fs.Position = $nt + 8; $tds = $br.ReadUInt32()
  } finally { $fs.Close() }
  $tdsText = '{0:X8}' -f $tds
  Write-Host "exe build (TDS) $tdsText"
  $tables = @(Get-ChildItem "$here\tables\SolSymbols.$tdsText.gsym" -ErrorAction SilentlyContinue)
  if ($tables.Count -eq 0) { throw "no table tables\SolSymbols.$tdsText.gsym for this exe -- run tools\gen_gsym.py in the IDB of this build" }
  foreach ($tbl in $tables) {
    Write-Host "== $($tbl.Name) vs $Exe"
    & "$out\gsym_check.exe" $Exe $tbl.FullName
    if ($LASTEXITCODE -ne 0) { throw "table check failed ($LASTEXITCODE unresolved)" }
  }
}
Write-Host 'OK'
