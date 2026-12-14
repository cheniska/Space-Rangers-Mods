# Builds SolEngine -> out\SolEngine.XenoPlugin.dll   (uses DLL\core for SolHook's shared units)
#   -Test : also runs the integration test against a memory copy of the real Rangers.exe image
param([switch]$Test, [string]$Exe = '')
$ErrorActionPreference = 'Stop'
$fpc = 'C:\FPC\3.2.2\bin\i386-win32\fpc.exe'
$clang = 'C:\Program Files\LLVM\bin\clang.exe'
$here = $PSScriptRoot
$core = Join-Path (Split-Path $here -Parent) 'core'
Set-Location $here
$out = Join-Path $here 'out'
New-Item -ItemType Directory -Force $out | Out-Null
& $clang -m32 -O3 -std=c11 -Wall -Wextra -Werror -fno-fast-math -c "$here\common\render_alpha_fast.c" -o "$out\render_alpha_fast.obj"
if ($LASTEXITCODE -ne 0) { throw 'Render alpha C object build failed' }
& $fpc -Twin32 -O2 "-Fu$core" "-Fu$here\common" "-Fu$here\entity" "-Fu$here\spacezoom" "-Fu$here\nextday" -FE"$out" -FU"$out" "-o$out\SolEngine.XenoPlugin.dll" SolEngine.lpr
if ($LASTEXITCODE -ne 0) { throw 'SolEngine build failed' }
if ($Test) {
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$out" -FU"$out" "$here\selftest\sol_economics_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'SolEconomics policy test build failed' }
  & "$out\sol_economics_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'SolEconomics policy test failed' }
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$out" -FU"$out" "$here\selftest\artefact_highlight_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'Artefact highlight rules test build failed' }
  & "$out\artefact_highlight_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'Artefact highlight rules test failed' }
  & py -3.14 -X utf8 -B "$here\selftest\test_opt_test_log.py"
  if ($LASTEXITCODE -ne 0) { throw 'Optimization report log checks failed' }
  foreach ($name in @('music_interop_test', 'ui_slide_test', 'space_split_test', 'script_copy_targets_test', 'script_array_bulk_test', 'script_opt_events_test', 'script_opt_scope_test')) {
    & $fpc -Twin32 -O2 -gh "-Fu$core" "-Fu$here\common" -FE"$out" -FU"$out" "$here\selftest\$name.lpr"
    if ($LASTEXITCODE -ne 0) { throw "$name build failed" }
    & "$out\$name.exe"
    if ($LASTEXITCODE -ne 0) { throw "$name failed" }
  }
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$out" -FU"$out" "$here\selftest\portrait_filter_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'portrait_filter_test build failed' }
  & "$out\portrait_filter_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'portrait_filter_test failed' }
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$out" -FU"$out" "$here\selftest\ui_template_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'ui_template_test build failed' }
  & "$out\ui_template_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'ui_template_test failed' }
  & py -3.14 "$here\selftest\fullhd_menu_test.py"
  if ($LASTEXITCODE -ne 0) { throw 'fullhd_menu_test failed' }
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$out" -FU"$out" "$here\selftest\preview_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'preview_test build failed' }
  & "$out\preview_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'preview_test failed' }
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$out" -FU"$out" "$here\selftest\shopcompare_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'shopcompare_test build failed' }
  & "$out\shopcompare_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'shopcompare_test failed' }
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$out" -FU"$out" "$here\selftest\dialog_keys_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'dialog_keys_test build failed' }
  & "$out\dialog_keys_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'dialog_keys_test failed' }
  # integration test: SolHook + SolEngine against a memory copy of the real Rangers.exe image
  & "$core\build.ps1"            # SolHook (+ gsym_check) into core\out
  $it = Join-Path $out 'it'      # test sandbox: the test build of SolEngine has extra exports
  New-Item -ItemType Directory -Force "$it\units" | Out-Null
  & $fpc -Twin32 -O2 -dGE_TESTHOOKS "-Fu$core" "-Fu$here\common" "-Fu$here\entity" "-Fu$here\spacezoom" "-Fu$here\nextday" -FE"$it" -FU"$it\units" "-o$it\SolEngine.XenoPlugin.dll" "$here\SolEngine.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'SolEngine (test build) failed' }
  & $fpc -Twin32 -O2 "-Fu$core" -FE"$it" -FU"$it\units" "$here\selftest\ge_integration.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'ge_integration build failed' }
  # host test of the pure faction rules (faction_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\faction_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'faction_test build failed' }
  & "$it\faction_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'faction_test failed' }
  # host test of the faction table (faction_registry)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\registry_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'registry_test build failed' }
  & "$it\registry_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'registry_test failed' }
  # host test of the pure ship queues (spawn_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\spawn_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'spawn_test build failed' }
  & "$it\spawn_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'spawn_test failed' }
  # host test of the pure portrait-pick rules (portrait_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\portrait_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'portrait_test build failed' }
  & "$it\portrait_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'portrait_test failed' }
  # host test of the pure news rules (news_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\news_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'news_test build failed' }
  & "$it\news_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'news_test failed' }
  # host test of the pure political-regime rules (gov_regime_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\gov_regime_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'gov_regime_test build failed' }
  & "$it\gov_regime_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'gov_regime_test failed' }
  # host test of the pure economy-factor rules (economy_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\economy_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'economy_test build failed' }
  & "$it\economy_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'economy_test failed' }
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\market_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'market_test build failed' }
  & "$it\market_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'market_test failed' }
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\npc_transport_diag_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'npc_transport_diag_test build failed' }
  & "$it\npc_transport_diag_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'npc_transport_diag_test failed' }
  # host test of the pure per-race rules (race_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\race_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'race_test build failed' }
  & "$it\race_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'race_test failed' }
  # host test of the custom-equipment storage rules (equip_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\equip_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'equip_test build failed' }
  & "$it\equip_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'equip_test failed' }
  & $fpc -Twin32 -O2 "-Fu$here\entity" "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\equip_owner_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'equip_owner_test build failed' }
  & "$it\equip_owner_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'equip_owner_test failed' }
  # host test of the pure GTL rules (galaxy_tech_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\galaxy_tech_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'galaxy_tech_test build failed' }
  & "$it\galaxy_tech_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'galaxy_tech_test failed' }
  # host test of the pure aspect fit (aspect_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\aspect_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'aspect_test build failed' }
  & "$it\aspect_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'aspect_test failed' }
  # host test of the pure log rules (log_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\log_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'log_test build failed' }
  & "$it\log_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'log_test failed' }
  # host test of the pure console-journal rules (console_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\console_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'console_test build failed' }
  & "$it\console_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'console_test failed' }
  # host test of the pure background-pendulum rules (bgscroll_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\bgscroll_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'bgscroll_test build failed' }
  & "$it\bgscroll_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'bgscroll_test failed' }
  # host test of the NextDay-port data self-check rules (portcheck_logic)
  & $fpc -Twin32 -O2 "-Fu$here\common" -FE"$it" -FU"$it\units" "$here\selftest\portcheck_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'portcheck_test build failed' }
  & "$it\portcheck_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'portcheck_test failed' }
  # host test of the space-zoom rules + the control-tree classification on a synthetic tree (sz_logic, gi_tree, sz_state)
  & $fpc -Twin32 -O2 "-Fu$here\common" "-Fu$here\spacezoom" -FE"$it" -FU"$it\units" "$here\selftest\sz_test.lpr"
  if ($LASTEXITCODE -ne 0) { throw 'sz_test build failed' }
  & "$it\sz_test.exe"
  if ($LASTEXITCODE -ne 0) { throw 'sz_test failed' }
  Copy-Item "$core\out\SolHook.XenoPlugin.dll" $it -Force
  Copy-Item "$core\tables\SolSymbols.*.gsym" $it -Force   # every build's table: the resolver takes the one named after the exe's TDS
  $out = $it
  Push-Location $out
  if ($Exe -ne '') { $env:SOL_EXE = $Exe }
  & "$out\ge_integration.exe"
  $code = $LASTEXITCODE
  Pop-Location
  if ($code -ne 0) { throw "ge_integration exit code $code" }
  # Inject a failure at the second hook of each multi-hook feature; the first patch must remain a vanilla passthrough.
  Push-Location $out
  $env:SOL_TEST_PARTIAL = '1'
  try {
    & "$out\ge_integration.exe"
    $partialCode = $LASTEXITCODE
  } finally {
    Remove-Item Env:\SOL_TEST_PARTIAL -ErrorAction SilentlyContinue
    Pop-Location
  }
  if ($partialCode -ne 0) { throw "ge_integration (partial install) exit code $partialCode" }
  # A missing graphics symbol must disable only its consumer, not the unrelated map and isolation entities.
  Push-Location $out
  $env:SOL_TEST_MISSING_SYMBOL = 'Gfx.D3DDeviceCell'
  try {
    & "$out\ge_integration.exe"
    $symbolCode = $LASTEXITCODE
  } finally {
    Remove-Item Env:\SOL_TEST_MISSING_SYMBOL -ErrorAction SilentlyContinue
    Pop-Location
  }
  if ($symbolCode -ne 0) { throw "ge_integration (independent symbols) exit code $symbolCode" }
  # the other direction: damage one byte inside a hooked function of the image (TPlanet_CalcShopCapacity, group Economy) -> the build check must switch the group off
  Push-Location $out
  $env:SOL_TAMPER_SYMBOL = 'F_TPlanet_CalcShopCapacity'; $env:SOL_TAMPER_GROUP = 'Economy'
  & "$out\ge_integration.exe"
  $code2 = $LASTEXITCODE
  Remove-Item Env:\SOL_TAMPER_SYMBOL, Env:\SOL_TAMPER_GROUP
  Pop-Location
  if ($code2 -ne 0) { throw "ge_integration (tamper) exit code $code2" }
}
Write-Host 'OK'
