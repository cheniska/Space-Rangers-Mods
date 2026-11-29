param([switch]$Test)
$ErrorActionPreference='Stop'
$here=$PSScriptRoot
$dllRoot=Split-Path $here -Parent
$fpc='C:\FPC\3.2.2\bin\i386-win32\fpc.exe'
$out=Join-Path $here 'out'
New-Item -ItemType Directory -Force $out | Out-Null
Push-Location $here
try {
  & py -3.14 -X utf8 "$here\generate_stage_hooks.py"
  if($LASTEXITCODE -ne 0){throw 'Stage site verification failed'}
  & py -3.14 -X utf8 "$here\generate_stage_catalog.py"
  if($LASTEXITCODE -ne 0){throw 'Stage source catalog failed'}
  $flags=@('-Twin32','-O2',"-Fu$dllRoot\core","-Fu$dllRoot\engine\common","-FE$out","-FU$out")
  & $fpc @flags "-o$out\SolScriptProfile.XenoPlugin.dll" SolScriptProfile.lpr
  if($LASTEXITCODE -ne 0){throw 'Profiler build failed'}
  if($Test){
    & $fpc @flags profile_logic_test.lpr
    if($LASTEXITCODE -ne 0){throw 'Logic test build failed'}
    & "$out\profile_logic_test.exe"
    if($LASTEXITCODE -ne 0){throw 'Logic test failed'}
    $it=Join-Path $out 'it'
    New-Item -ItemType Directory -Force $it | Out-Null
    Copy-Item -LiteralPath "$dllRoot\core\out\SolHook.XenoPlugin.dll" -Destination $it -Force
    Copy-Item -Path "$dllRoot\core\tables\SolSymbols.*.gsym" -Destination $it -Force
    & $fpc @flags -dPROFILE_TEST -dGE_TESTHOOKS "-FU$it" "-o$it\SolScriptProfile.test.dll" SolScriptProfile.lpr
    if($LASTEXITCODE -ne 0){throw 'Test DLL build failed'}
    & $fpc @flags "-FU$it" "-o$it\gateway_consumer_test.dll" gateway_consumer_test.lpr
    if($LASTEXITCODE -ne 0){throw 'Gateway consumer build failed'}
    & $fpc @flags -WB10000000 "-o$it\profile_integration.exe" profile_integration.lpr
    if($LASTEXITCODE -ne 0){throw 'Integration build failed'}
    $executables = @('E:\disasm2500\Rangers.exe', "$dllRoot\builds\Rangers_2026-10-06.exe")
    foreach ($gameExe in $executables) {
      Write-Host "== SolScriptProfile integration: $gameExe"
      foreach ($testCase in @('normal','gatewayfirst','missing','tamper')) {
        & "$it\profile_integration.exe" $gameExe $testCase
        if ($LASTEXITCODE -ne 0) { throw "Profiler integration failed: $testCase ($gameExe)" }
        if ($testCase -eq 'gatewayfirst') {
          Copy-Item -LiteralPath "$it\SolHook.log" -Destination "$out\native_report_test.log" -Force
          & py -3.14 -X utf8 "$here\test_native_report.py"
          if ($LASTEXITCODE -ne 0) { throw "Native report decoding failed ($gameExe)" }
        }
      }
    }
  }
} finally {Pop-Location}
