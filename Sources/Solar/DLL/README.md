# Нативная часть Solar

- [SolHook](core/) — API перехватов, резолвер и исходные таблицы символов.
- [SolEngine](engine/) — нативные расширения модов Solar.
- [SolScriptProfile](script_profile/) — профилировщик RScript.

## Сборка для Windows x86

Скриптам нужен Free Pascal 3.2.2 (i386-win32). Для SolEngine также нужен Clang.
Проверьте пути к компиляторам в начале соответствующих скриптов.

Из каталога `DLL`:

```powershell
powershell -File .\core\build.ps1 -Test
powershell -File .\engine\build.ps1
```

Для SolScriptProfile достаточно сохранённых `stage_sites.inc`,
`stage_wrappers.inc` и `wrappers.inc`. Из каталога `script_profile`:

```powershell
New-Item -ItemType Directory -Force out | Out-Null
$fpcArgs = @('-Twin32', '-O2', '-Fu../core', '-Fu../engine/common', '-FEout', '-FUout')
fpc @fpcArgs '-oout/SolScriptProfile.XenoPlugin.dll' SolScriptProfile.lpr
```

`build_v2.ps1` перегенерирует файлы профилировщика и использует локальные
экземпляры целевых EXE и дерева исходников игры. Готовые таблицы
`SolSymbols.<TDS>.gsym` для запуска берутся из соответствующего архива Solar.

SolPBEngine использует отдельный [форк MatrixGame](https://github.com/cheniska/MatrixGame).
