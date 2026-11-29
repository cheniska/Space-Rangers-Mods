# Solar — архитектура хуков и DLL

2026-11-06, следующий подэтап: подключено игровое кольцо трассы (20 вызовов), нормальные сбросы и сохранение при ошибке. В кольцо записываются существующие игровые ячейки; отсутствие безопасного отображения останавливает новый путь. Исправлена синхронизация снимков уже завершённых вложенных контекстов. Прогоны `native_trace` прошли дважды42/42, включая чтение трассы после освобождения исполнителя. Тестовый модv21 установлен:23 сценария в Init/Turn, три хода прошли.

Добавлен явный API `ExecuteNativeRunDebug`: события Win32 заимствуются, управляющие флаги синхронизируются в точках ожидания, текущие Code/Unit отображаются в игровые объекты. Обработчик наблюдения привязан к потоку и восстанавливается при выходе; DebugContext игровых представлений восстанавливается только после явной отладочной привязки. `RunDebug` возвращает pending throw вызывающему интерпретатору, без оформления ошибки обычного Run. Проверки `native_debug`:45/45,47/47,50/50; последний прогон включает режимы1/2/3, вложенные функции, остановку, pending и шесть точных пар ошибок с FPU. Полная сборка `native_debug_final_acceptance.log` завершилась0. Это прямой вызов нового API в августовском sr-lab: автоматического выбора DLL для игрового RunDebug и подключения рабочего потока ещё нет. Основная VM выключена; компилятор/источники/aScript lifecycle и приёмка26.10 остаются работой этапа1.

2026-11-06: общий вход скриптового `Run` реализован в `sol_script_gateway.pas`. Один хук SolHook принадлежит `SolScriptGateway`; события `Script.Run.Select.v1`, `Script.Run.Begin.v1`, `Script.Run.End.v1` разделяют выбор исполнителя и профилирование. SolScriptProfile использует события для Run и сохраняет остальные 14 хуков. Проверены оба порядка загрузки двух независимых DLL, передача регистров/Carry, исключения и отказ при изменённой сигнатуре. Исполнитель выбирается до входа в VM; интерпретация не выполняется внутри обработчика события.

`se_native_run_gateway` пока предоставляет явный opt-in для выбранного Code в текущем потоке; автоматической подмены всей VM нет. Живой sr-lab прошёл через этот хук дважды 33/33. Затем подключены игровые ячейки callback/интервала шагов: потоковая привязка в owned Run, восстановление в finally. Прогоны native_step: 34/34 и дважды37/37, включая отмену из callback и продолжение; пять пар native/DLL ошибок совпали по классу, тексту и FPU. Полная сборка проходит. Это августовский autoplay; окончательная приёмка на26.10 ещё требуется. В runtime установлен только тестовый модv20 (22 сценария ExecuteCodeFromString в Init/Turn), новая VM и общий gateway не развёрнуты. Этап1 не завершён: остаются native call trace, RunDebug/thread и конкретная интеграция compiler/source/aScript lifecycle. Проверенный бэкап: `backups/script_stage1_native_step_verified_20261106_222005`.

Статус: **реализовано** как SolSymbols + SolHook + SolEngine; рабочее руководство —
[`../engine/AGENT_GUIDE.md`](../engine/AGENT_GUIDE.md). Ниже сохранены проектные решения,
история их реализации и устаревшие промежуточные состояния с датами. При расхождении
актуальное поведение устанавливать по коду и проверкам текущего билда. Решения пользователя
отмечены **[П]**, допущения проекта — **[Д]**, исторически непроверенное — **[?]**.

## Перенос скриптового движка: последовательность, 2026-11-04

**Native local identity, 2026-11-06.** Compiled graph root owns one private cell per native slot from the start, including repeated names; no temporary local-cell teardown and lookup by name. Native reader reuses this scope, binds named links by actual native cell, and preserves exact NameOrder permutation (+0C) and duplicate tie order. It rejects nil/out-of-range/duplicate indexes. Empty compiled scopes use GraphApi.CellVmt; native root AST/context identity stays canonical. Local graph401/0leaks, packed native reader35/0leaks, native_scope_identity_final_acceptance.log full PASS. Native_scope_identity attempt3 PASS22/22 with v19 Init+3turns and direct native/DLL comparison inside an actual cloned function frame (two scalar catch(e), result18), plus previous scalar/array pending tests and native exception60/60. User mod v19 installed CLI10/0warnings,21 stock ExecuteCodeFromString; no custom builtins/FFI. Do not infer all error compatibility: original mixed int→array catch variable reuse is separately preserved as a negative case, not fixed by the positive test. Common Run entry/unhandled dispatch/error propagation still required; whole replacement off. Native Code.Process is not authoritative at entry: original Run receives Process separately and sets Code.Process only before host calls.

**Граница входящего Process, 2026-11-06.** TSeGameExecutor.RunAsNativeEntry импортирует native handler stack через отдельные opaque code/target proxies, не исполняя foreign code как FPC. Private barrier возвращает pending throw к вызывающему; Commit сначала создаёт независимый native snapshot, затем копирует обратно в исходные списки Process, сохраняя native code/target identities. True возвращает pending; игровой entry adapter обязан dispatch/RaiseUnhandled (пока не установлен). native_process_entry attempt8 PASS21/21 с пользовательским v18 Init+3 хода и vanilla control: число17 и массив[17] из скомпилированного игрой кода исполняются в DLL, после её cleanup ловятся внешними GAME finally/catch. Current graph389/0leaks, native_process_entry_final_acceptance.log exit0. Constructor compiled graph принимает отдельные Local/Enclosing/Globals с приоритетом; root код регистрируется канонически до импорта ссылок, не копируется второй раз. Однако дубль имён catch-переменных ещё требует identity-preserving reader/relink проверки: original int→array reuse catch(e) сам выдаёт Not array:e, DLL в расширенном отрицательном случае пока отличается раньше. Этот дефект не закрыт положительными21 сценариями. WholeVM выключена. V18 installed, entry_v18_final/deployment_manifest.json, CLI10/0warnings,20 ExecuteCodeFromString с ref shadowing156 и обязательными anchors; дополнительных builtins/FFI в моде нет.

**Владение native исключениями, 2026-11-06.** Capture текста не освобождает Delphi object автоматически: VMT counters показали40/0 (attempt7, out/native_exception_lifetime_attempt7.log). Добавлен явный TSeNativeExceptionScope.ReleaseConsumed(native TObject.Free) только для consuming handler; повторный вызов безопасен, пассивная область не освобождает чужой/rethrown объект. Подключено в RunCapturingNativeError. exception_detail_current attempt8 PASS19/19, 40/40; расширенный attempt9 PASS19/19,60/60 включая ошибки исполнителя и handled-native→owned error, продолжение выполнения и nested scopes. Win32 LastError observer сохраняет. native_exception_ownership_acceptance.log полный PASS. VMT observers исключительно лабораторные, общий SolHook и exact MAP/SHA table; production exception VMT не изменяется. Native entrypoint rethrow/перенос особых классов ошибок ещё остаётся частью интеграции, whole replacement off.

**Current frame, Process и native ошибки, 2026-11-06.** Следующие абзацы описывают более ранние состояния. Текущий native context материализует актуальные locals/parent/code, сохраняет identity и escaped captures до удаления исходного владельца. Process mirror переносит реальные handler targets и pending values, не изменяя original caller Process. Local graph347/0leaks; process_bridge_acceptance.log exit0; native_process attempt2 PASS15/15 с v17 Init+3хода. В owned Run/RunDebug устранена утечка клона Caught при finally rethrow. Текущие retained snapshots требуют отдельного memory/perf аудита.

Общий se_native_exception.TSeNativeExceptionScope читает класс/текст Delphi по scoped thread-local VEH observation до раскрутки SEH. Поток исключения не перехватывает, foreign RTTI/деструкторы не вызывает; формат @RaiseExcept проверен в Oct26 IDA. Вложенные scopes подтверждены exception_detail_current attempt3 PASS17/17. TSeGameExecutor.RunCapturingNativeError получает metadata на внешней границе Run; attempt4 PASS18/18 проверил настоящую ошибку TFileEC из owned script/library call, сохранение записей до ошибки, отсутствие выполнения после неё и успешный следующий executor. executor_exception_acceptance.log exit0. Это пока опциональная API, не установка всей VM и не готовая трансляция/освобождение foreign exceptions во всех игровых entrypoints. Concrete aScript game views/effects, полный lifecycle/reload/save/load и Oct26 acceptance остаются работой этапа1. Production whole replacement off, runtime symbols1646; dev1670/45ScriptRuntime deps. Проверенные бэкапы: script_stage1_process_bridge_verified_20261106_175654 (1217 файлов), script_stage1_exception_detail_verified_20261106_181534 (1224).

**Приёмка производительности, указание пользователя 2026-11-06.** После функциональной интеграции проверить горячие переходы EXE↔DLL: число вызовов, время обработчика отдельно от поиска/подготовки аргументов/Push/Pull/контекста. По замерам убирать лишние круговые вызовы и повторные преобразования; для уже перенесённых чистых операций ядра использовать прямой owned путь, для игровых функций — общий реестр и проверенный ABI с сохранением актуальных регистраций и хуков. Массовый перенос gameplay functions не требуется. Замерять production-путь отдельно от differential verification и подтверждать равенство результатов на одинаковых начальных состояниях.

**Общий реестр и новые values, 2026-11-06.** Native AST writer подключён к class/function graph. Код новых классов и функций, созданный owned compiler, материализуется в Delphi-объекты; в тесте игра использует возвращённые class/function/array после уничтожения private executor. Local245/0leaks, global_registry_acceptance.log exit0; new_values attempt3 PASS12/12 (v15), global_registry attempt2 PASS13/13 (v16 Init/3хода). Compiled-root scope переносит snapshot cells без освобождения и synthetic class references, что сохраняет исходный GetClass и исключает двойное владение функциями.

SolEngine и SolScriptEngine не зависят друг от друга: функции читаются из actual ScriptFunctionScope через общий host ABI. BindGameGlobalRegistry каждый раз перечитывает root и snapshot, поэтому новые регистрации и reload не требуют отдельных адаптеров. Private core pointers не попадают в native AST: они заменяются на handlers и persistent cells реального реестра; дополнительные внешние функции идут тем же путём. Writer reserves все locals до заполнения тел/связей. Borrowed links к private cells без persistent native context пока запрещены — это оставшийся context/process подэтап, а не завершённая VM. В основную игру новая VM и dev таблица не установлены. Пользовательский мод v16 содержит только штатный код, без новых builtins/FFI; целевой runtime Oct26, самостоятельная лаборатория August.

**Актуально 2026-11-06: массивы, library ABI, borrowed классы.** Stage1 всё ещё не завершён, production whole-VM replacement выключен. Граф значений сохраняет native identity для массивов/ref, host5/library6 и существующих классов8. Имена/BSTR с NUL, рост/удаление/общие массивы проверены через actual native callbacks. Library dispatcher передаёт native cells/context для ref/code, повторяет caller-cleaned word ABI, float32 bits в EAX; private FPC objects в native аргументы не передаются. Class graph читает native TCodeEC/методы нашим reader, синхронизирует поля, сохраняет aliases; удаления owned/native проверены. TransientRoot полей снимается при native destroy; явные висячие aliases отклоняются. SolHook устанавливает 6 отдельных class-specific NewInstance/FreeInstance observers (cell/array/code), модуль с callbacks закреплён до завершения процесса, при частичном install — passthrough. Центральные symbols для library signature и code VMT сверены с текущей Oct26 IDA.

Приёмка: array_executor attempt3 PASS8/8; library_executor attempt1 PASS9/9; class_executor attempt4 PASS10/10. В class attempt1 исправлена запись в уничтоженные native поля, attempt2 — ошибочное тестовое OOr на empty; attempt3 — graphics infra failure до cases. Local graph137/0leaks, class_bridge_acceptance.log exit0. Мод v14 установлен штатным CLI10стадий/0warnings (class_v14/deployment_manifest.json), Init+3хода PASS в August lab, целевой ручной runtime — Oct26. Бэкапы после каждого подэтапа в backups/script_stage1_*verified*. Пользователь отменил cap3attempts: найденные ошибки исправлять и проверять до успеха. Новые owned классы и generic function value graph пока требуют native code writer; полный вложенный code-context/process и aScript world integration остаются. Не считать успешный borrowed bridge полной VM.

**Native root entry, 2026-11-06.** Добавлен `TSeGameExecutor.CreateCompiled`: native TCodeEC читается через graph reader, без вызова оригинального compiler/interpreter; скалярные root locals становятся ссылками на интернированные native bindings, и Run возвращает изменения игре. `native_entry_attempt1.json` PASS6/6, включая v12 Init/3 хода, прежние мосты, compiled functions и новый root: original native_root дал эталон42, наш kernel исполнил его native definition, записал ответ в настоящий caller root_answer, временная привязка result восстановлена, повторный original native_root дал42. Изменяется только лабораторная function definition на время пробы, production detour TCodeEC.Run пока не установлен. Local reader/root30 +executor46,0 утечек; полная приёмка `native_entry_acceptance.log` exit0. Whole-engine replacement выключен. Далее нужны full array/class/library values, native callback code-context/process synchronization и интеграция runtime entry; отдельные игровые билтины остаются в существующем реестре, а не массово переписываются.

**Приёмка расширенного compiled-functions подэтапа:** `compiled_functions_attempt2.json` PASS5/5: v12 Init,3 реальных хода, native host calls, общие native/ref переменные и четыре native compiled function bodies в нашем kernel. Контроль450002 совпал. Это August autoplay, основной мод собран для Oct26; полной замены VM нет. До перехода к native Run entry сохраняется отдельный checkpoint с v12 и текущими исходниками.

**2026-11-06, native compiled functions.** `se_native_code_reader` читает исходный EC_Expression graph: собственные локалы/литералы, выражения, operand arrays с Delphi length header, code units, переходы, exception cells и source metadata. Named/array-element ссылки перелинковываются; ни native TVarEC/TCodeEC, ни native managed array не передаются FPC как собственные объекты. `TSeGameExecutor.ImportFunction` исполняет скопированное тело своим kernel; игровые host callbacks по-прежнему вызываются через существующий native мост. Массивы/классы/library callbacks в imported value graph пока явно отвергаются: полной native VM ещё нет. Локально23 проверки reader с проверкой ошибочных переходов/циклов/operands и0 утечек; общая приёмка compiled_functions_acceptance.log exit0 (до добавления двух последних parent/ownership-cycle проверок, они отдельно PASS). SR-lab compiled_functions attempt1 PASS3/3: native host bridge, namespace writeback и четыре настоящие native compiled functions (ветвящийся цикл, рекурсия, строка, catch), без вызова оригинального исполнителя для скопированных тел.

Мод v12 установлен для Oct26: `TMP/ScriptEngineStage1_20261106/compiled_v12_verified/deployment_manifest.json`, полный build10 стадий/0warnings. Четырнадцать literal runtime workloads + Lang; новые функции вызываются штатным ExecuteCodeFromString, без новых билтинов/FFI. Начальные сборки RScript останавливались на вложенных апострофах в генерируемом исходнике; скрытый диалог сохранён `TMP/rscript_diag_v12_20261106_015508/window_0.bmp`. Передача строк обычными name/value параметрами устранила ошибку; тот же RScript exe SHA1cf7724e... собрал SCR за0.44с. Установленная основная VM пока оригинальная. Подробный gotcha хранится в notes/rscript-turn-op-gotchas.md, не приписывать ошибку длине строки или sandbox.

**Дополнение 2026-11-06, native переменные.** `se_game_executor` интернирует скалярные namespace cells по native identity; имена/ref-алиасы сохраняют общий target. Перед host-вызовом изменённые значения передаются в native namespace через штатный ResetKind, неизменённые перечитываются; после вызова обновляется owned scope. Заимствованные аргументы передаются самой native ячейкой и не освобождаются мостом. Изменения до исключения сохраняются, повторного вызова оригинала нет. Run синхронизирует namespace на выходе и восстанавливает thread-local dispatcher/observer. Локально46 проверок,7/7 аллокаций,0 утечек; `game_bindings_acceptance.log` exit0. SR-lab `game_bindings_attempt2.json` PASS2/2: прежний executor и два ref-параметра на один настоящий native target, изменение вернулось в игровой caller. Попытка1 прервана на зависшей sandbox-подготовке без контрольных случаев; не считать её PASS. Whole-engine replacement по-прежнему выключен; borrowed NativeCode пока принадлежит оригинальному caller, массивы/код/классы и контекст требуют дальнейшей интеграции.

**Актуально, 2026-11-06: игровой исполнитель.** Этап 1 не завершён, полная замена VM в основной игре выключена. Тела ядра211/буфера64/aScript129 перенесены; это не означает завершённой native-интеграции. Установленный тестовый мод v11 для Oct26: `TMP/ScriptEngineStage1_20261106/script_api_v11_class_compat/deployment_manifest.json`. `script_api_v11_attempt3.json` PASS: Init, реальные ходы, Lang, namespace/RNG/package, продолжение после простого native-исключения, 37 проверок каждой из двух реализаций API. Ошибки теста в первых попытках исправлены: GScriptName только Global, ClassId после загрузки нельзя считать равным1. Подробные class/message native-исключения ранее исчерпали три попытки: остаются непроверенными, не повторять под новым названием.

`se_native_lists` переводит идентичности элементов и вызывает Delphi TList Get/Put/Add/IndexOf/Delete; Count из общего gg_types. `native_lists_attempt1.json` PASS в August autoplay, локально15 проверок; checkpoint `script_stage1_native_lists_verified_20261106_010707`.

`se_game_executor` — вход в собственный компилятор/интерпретатор с захваченным native namespace и мостом игровых host-функций. Thread-local dispatcher восстанавливается в finally; без dispatcher прежний путь не меняется. Native handler получает настоящие Delphi TVarEC через штатный конструктор и заимствованный native Code. Поддержаны скаляры, double/BSTR, общие ref-цели и обратная передача скалярных результатов. Локально32 проверки, баланс6/6 аллокаций,0 утечек. `game_executor_attempt3.json` PASS с реальными abs/substr, строковым результатом и вложенной собственной функцией; попытки1–2 выявили синтаксическую ошибку теста (`};` после определения функции). Общая приёмка `out/game_executor_acceptance.log` exit0. Это лабораторный вход, не перехват игрового TCodeEC.Run. Массивы/код/классы, lifetime/identity, script/world/UI/effects и активный контекст остаются. Неподдержанные типы явно отвергаются; повтор оригинала после побочных эффектов запрещён. Production DLL пока не связывает новый executor. Dev-таблица1648 символов, установленная1646.

Подтверждённые Oct26 IDA дефекты TEther.Destroy/GetIndexedEntry сохранены совместимо. Прогоны пользователь разрешил заранее: не просить повторного подтверждения каждого запуска, использовать сохранённые разрешения среды. После подэтапа — независимый проверенный бэкап.


**Источники/первые native зависимости, 2026-11-05 23:15.** Этап 1 НЕ завершён: 129/129 тел aScript перенесены, но полноценные native value/code/script facades, вызовы игровых функций, world/UI/effect binding, исключения и синхронизация активных вызовов остаются. Whole-engine replacement выключен. В runtime установлен v9 тестового мода (manifest `TMP/ScriptEngineStage1_20261105/dependencies_v9/deployment_manifest.json`); Init + реальные Turn проверяют 13 ExecuteCodeFromString, код из Lang, RNG Delphi с восстановлением seed и сохраняемые счётчики прогонов/ошибок. `out/rscript/dependencies_v9_attempt2.json` **PASS 6/6**, контроль450002: anchored Init, 3 настоящих хода, Lang, чтение реальных native cells/массивов/ref/DLL signature через лабораторный FFI, 256 RNG комбинаций, 13 core comparisons + intentional mismatch. Первая попытка 5/6 остановилась на ошибке синтаксиса самого namespace-test; исправлено. Это августовский autoplay, НЕ полный native replacement на Oct26.

RNG Delphi отделён от FPC RTL (`se_script_random`), использует общий seed игры через SolSymbols; ещё 42 комбинации подтверждены вызовами настоящего Oct26 @RandInt в mapped-image integration с восстановлением seed. Native DAT pool сохраняет identity/BSTR и отвергает stale nodes после unload; 42 локальные ABI-проверки. Native namespace snapshot читает все типы и копирует DLL signatures с Delphi length header (FPC header несовместим); 46 локальных проверок. SolEngine публикует `Script.RegistryChanged` и `Config.LangReloaded` через общую шину, без второго хука; SolScriptEngine читает namespace после bootstrap и сбрасывает приватные Lang-кэши при reload, включая тот же адрес корня. `native_registry_reload_acceptance.log` и `registry_reload_engine_acceptance.log` PASS, файлы из `out/native_dependencies_deployment.json` установлены с SHA-проверкой: SolEngine, SolScriptEngine, таблица Oct26 (1627 symbols на этой установленной ревизии). Новых игровых builtins нет, production по-прежнему возвращает оригинальные результаты прежних150 проверок. Backup `backups/script_stage1_native_dependencies_v9_verified_20261105_230338` (848 файлов) включает engine/common и общие core units.

**В работе после этого checkpoint:** `se_native_code_sources` использует родной package-aware cache только для bytes, держит native control до уничтожения lease, release возвращает cursor, eviction сохраняет исходный порядок. Закрыт риск записи в freed cached buffer после detach при reload; 37 локальных lifecycle/ABI-проверок, реальный package-acquire ещё НЕ проверен. Добавлены 19 package/cache symbols в dev-таблицу (ещё не установленную), `se_native_file_host` для оставшихся EC_Buf file paths. Обнаружен конфликт глобального budget-allocator verifier с полными SCR; вводятся thread-local scoped buffer callbacks только на candidate phase и отдельный полный allocator owned runtime. Эти последние изменения ещё требуют полного build/SR-lab/checkpoint. Не считать их завершёнными зависимостями и не активировать whole replacement.


**aScript: исходниковый перенос 129/129, 2026-11-05.** `ascript129_acceptance.log` полный PASS: model candidate/oracle 208 checks digest81D45741, cache842, support66068/F944A30C, requests72, OS-thread249, heap=0; прежние core211/buffer64/150 live adapters integrations/fail-closed PASS. Model теперь 74 процедуры +cache26 +requests17 +decoders9 +runtime3 =129 без дублей. Дополнительно 4 Globals-template routines (`se_script_templates`), полный SCR LoadFromBuffer/LoadFromFile и SAV LoadState/ResolveLoadedReferences; scalar game identities переводятся через GameHandle/WrapScriptGameRef/ID lookup services, script-owned nodes остаются private. `se_code_sources` передаёт только copied bytes/cache lease (release/evict order), НЕ оригинальный компилятор. `se_script_game_effects` и 47 typed reads в `se_script_inspection` — НЕ завершённые native bindings. Их наличие не считается реимплементацией игровых конструкторов/ChanceToWin/загрузчика пакетов. Создание экипировки/распределение грузов на настоящих объектах пока НЕ проверено. Тесты разбирают/компилируют настоящий установленный v7 SCR трижды; проверяют SAV scalar/ID/ship-state/EtherID roundtrip с deferred ship IDs; запускают/перезапускают owned templates на минимальном полноценном SCR и откат при rejected anchor. Дефекты Ether и OOB video-resume сохранены/ограничены, см. ниже.

После source129 SR-lab `out/rscript/ascript_source129_attempt1.json` **PASS 5/5, exit0, 22с**, контроль450002, helpers1209шагов; 13 программ native-versus-owned сравнения ядра +intentional mismatch прошли, owned-native-diff210шагов/16мс. Это по-прежнему отдельный августовский autoplay и проверка ядра на 13 программах, НЕ доказательство сравнения всех 129 aScript в настоящем игровом контексте. Вторую/третью попытки не запускать после успеха. Runner теперь cold по умолчанию с известным рабочим графическим профилем; запускать require_escalated (Direct3D внутри Codex sandbox недоступен). Сохранены отдельные `_game.log`, `_results.txt`. Этап1 в целом и native integration НЕ завершены; `check_ascript_progress.py` намеренно пишет ascript_stage_complete=false, replacement_active=false. Следующий блок — источники кода/контексты и затем native dependencies/interop, без bytecode; после каждого блока новый бэкап и до3 SR-lab попыток. В runtime активны только прежние150 сравнивающих адаптеров с авторитетным оригиналом, новый whole-engine replacement не включён.

**aScript116 checkpoint, 2026-11-05:** 116/129 тел процедур, осталось 13 (точный список `out/ascript_progress.json`; пересчитать `tools/check_ascript_progress.py`). Это НЕ конец подэтапа и НЕ завершённая native binding. Cache/UI/lifecycle 26+3, model 61, requests/dispatcher/TScriptThread 17, decoders 9. Полный EC_Thread перенесён отдельным `se_script_thread`, 14 процедур; `se_script_ui_host` — явные borrowed UI/platform контракты без алгоритмов диспетчера, пока не привязанные к native игре. Последний полный `out/ascript116_acceptance.log` PASS: source-oracle pairs support66068/F944A30C, model134/E7424E44, requests72/destroyed21, OS-thread249; cache842; прежние ядро/buffer150 integrations/fail-closed тоже PASS. Heap logs=0. Проверены реальные OS events/threads, фильтры/статусы/очереди, UI/video/music/timers как fixture effects, приоритет диспетчера, nullable guards, item/config/custom-info action contexts. Реальные окна/битвы/видео игрой не запускались. Оригинальный дефект `TryDispatchResumingScriptRequest` (просмотр чужих record через text-quest layout, OOB у video) сохранён; небезопасный video-resume не считается проверенным. Новая production активация не выполнялась. В пользовательском v7 три новые программы пока только прошли сборку/статику; SR-lab новых сценариев выполнить после завершения подэтапа.

**Продолжение aScript, 2026-11-05 20:52: 102/129 тел, подэтап НЕ завершён.** Добавлены `se_script_types` (9 SCR-декодеров), `se_ascript_model` (58 процедур: узлы, lifecycle, привязки, состояния, диалоги, места, действия, snapshots, SaveState, imports, контекст), `se_ascript_requests` (6 completion/clear/has), 3 verbatim lifecycle/step-log в `se_ascript_runtime.inc`, ExecuteGameplayUiCode (cache-слой теперь 26). Учёт без двойного счёта: `tools/check_ascript_progress.py`, `out/ascript_progress.json` перечисляет оставшиеся 27. Зависимости: полный TStringsEC+CompareWideChars (26), EC_Struct (14), EC_Ether (13), 6 геометрических и дополнительные string helpers. `se_script_world` — только контракт borrowed game views, НЕ завершённая native binding; классификация VMT, interning, списки и перевод native↔owned объектов ещё впереди. Адреса FPC views не должны уходить в игровые скриптовые ячейки: публикация CurShip уже пишет NativeHandle, остальные пути loader ещё предстоит реализовать с переводом. Полная замена aScript не включена, тестовые owned объекты не выдаются игре.

Офлайн: support candidate/oracle 66068 checks digest F944A30C; model 123 checks digest E7424E44 (последнее расширение контекста пока только candidate; oracle повторить общим build); cache/UI/runtime 842 checks; requests candidate/oracle 26 checks, destroyed=20; heap logs без утечек. Оригинальные дефекты Ether сохранены: getter возвращает Self, destructor только Leave без Free; тест освобождает lock вне порта, многократное Add с Count>0 небезопасно и не считается доказанным. Нужна сверка этих мест по машинному коду перед native активацией. Общий `build.ps1` включает новые oracle/tests; `ascript_partial_acceptance.log` PASS до последнего UI/runtime/requests расширения, повторить после партии. Пользовательский v7 уже собран/установлен для 26.10.2026: 13 stock ExecuteCodeFromString (добавлены затенение параметров, рекурсия, finally), старые anchors/Global→GRun/Init+Turn сохранены. `TMP/ScriptEngineStage1_20261105/ascript_v7` 10 стадий PASS/warnings0/deployed; `ascript_v7_verify` PASS. Raw lab driver синхронизирован на 13 случаев, статическая проверка PASS; новые три сценария ещё не исполнены SR-lab. Native production DLL не менялась, продолжаются прежние 150 сравнений. Backup после завершения всего aScript обязателен; ядро имеет отдельный verified checkpoint ниже.

**SR-lab повторная приёмка по просьбе пользователя, 2026-11-05 20:28: PASS.** Вне песочницы Codex, cold mode (`run_stage_lab.py srlab_scope_fixed 3`): все 5 случаев PASS, контроль 450002 шага совпал, процесс/CLI exit=0, 34 с; 4 перезагрузки сейва. `helpers` исполнил 1167 шагов, `owned-native-diff` 165 шагов, 312 мс: все 10 программ сравнили результат оригинального ExecuteCodeFromString с test-only DLL полного собственного ядра, намеренный mismatch обнаружен. Три отрицательных случая дали ожидаемые ошибки. Это прогоны отдельного августовского autoplay TDS6A7AFC5C, НЕ проверка установленного v6 мода или production replacement на 26.10.2026 и НЕ покрытие всех 211 функций реальными игровыми вызовами. Первый cold-прогон выявил ложный unsupported на параметре функции (case 5): диагностический CheckBindings теперь связывает собственный scope определения перед проверкой, без правки семантики оригинального ядра. Регрессии обычного/ref параметра и запрещённого внешнего имени в функции PASS, heap=0. Отчёты `script_engine/out/rscript/srlab_scope_fixed_attempt3.json`, `_game.log`, `_results.txt`; предыдущий неуспех `d3d_retry_attempt3.json` сохранён. Исправленная DLL обновлена только в изолированной копии SR-lab, основной runtime не изменялся.

**Диагностика Direct3D, 2026-11-05:** дополнительный запуск `tools/run_stage_lab.py d3d_outside_sandbox 1` с `require_escalated` устранил D3DERR_NOTAVAILABLE: Max Texture Size=16384x16384 и Initializing Direct3D device... ok! вместо 0x0 и отказа CreateDevice внутри песочницы Codex. Последующие графические запуски SR-lab выполнять через разрешённый запуск вне песочницы, без замены системного DirectX/драйверов. Это отдельная диагностика окружения, не четвёртая приёмка ядра. Полный прогон всё ещё НЕ PASS: warm-процесс завершился с кодом 1, контроль и все 5 случаев skipped, CLI exit=4; точная причина последующего завершения ещё не установлена. Доказательства: `script_engine/out/rscript/d3d_outside_sandbox_attempt1.json` и сохранённый `d3d_outside_sandbox_game.log`. Основная игра/EXE/драйверы не изменялись.

**Последний рабочий checkpoint после ядра:** `backups/script_stage1_core_20261105_193131`, 462 файла, SHA256-сверка в verified_files.json. Runtime DLL SHA256 `640047C6EA61EBA2A6AE5E9EFB1590C414F4F336CC3EB17CD2AAC8660C6EF27A`, установленный мод v6; manifests `TMP/ScriptEngineStage1_20261105/native_core_verify` и `core_v6_verify` PASS. Этап 1 в целом ещё НЕ завершён. В dev после checkpoint уточнены полный BSTR length и x87 сохранение в test-only wire probe и явное Windows.GetTickCount; при следующем build проверить их текущую версию.

**aScript в работе:** `se_ascript_cache.pas` — 25 полных процедур (6 классов cache/library + CompileScriptText/ExecuteScriptText/RunScriptCode/GetCachedActionCode/LogScriptCallHistory), `se_script_text.pas` — 5 полных вспомогательных функций EC_Str. `se_ascript_env` и `se_config_host` задают обязательные host-контракты логирования, игровых регистраций, текущего контекста и borrowed DAT nodes; неперенесённые игровые алгоритмы ими не подменяются. Собственный TSeScriptContext — временный базовый контекст, НЕ полная реализация TScript. `prepare_ascript_cache.py` не перезаписывает candidate при обычном запуске; source oracle отдельно. `tests/ascript_cache_test.lpr` PASS 820 checks, heap=0: сортировка/попадания/пустые cache nodes, action/step masks, native sticky cache до инвалидирования, приоритет scope, восстановление CurrentScript, реальные DLL imports. Это пока 25/129 aScript, не завершённый подэтап; остальные 104 (объектная модель, SCR/SAV, binding, очереди/потоки/UI) в работе, SR-lab для aScript ещё не запускался. Тест пока отдельно от общего build.ps1, включить при следующей партии. Обновлять raw SR-lab fixture и пользовательский anchored mod вместе с реализацией; после завершения aScript максимум 3 прогона и новый отдельный бэкап.

**Активная задача, 2026-11-05 09:04:** самостоятельно довести этап 1 до движка без зависимости от оригинальных компилятора/исполнителя; порядок: завершение ядра (включая EC_Buf) → полный aScript → все источники кода → зависимости и границы игры. Байткод не реализовывать. После каждого подэтапа — сравнение SR-lab, максимум три попытки всего с исправлениями между ними; после третьего провала записать причину и непроверенные пути, продолжить следующий подэтап, не включать непроверенную замену оригинала. **После каждого подэтапа новый отдельный бэкап**, предыдущие не перезаписывать. Перед продолжением сделан `backups/script_stage1_checkpoint_20261105_090406`, SHA256-сверка всех 410 файлов (`verified_files.csv`): script_engine, core/tables, оба установленных мода.

**Контрольная точка ядра, 2026-11-05 19:30:** full owned core 211/211 процедур вызваны на 20 программах, 4043 asserts, candidate/oracle digest `77A9810C`, SHA транскриптов `989FDEDA691B7EB89111DB72E6B5CACB1DED6EBA287D4B146B0C7531CCBB7FDB`, heap=0. Полный буфер64: старые 50 прошли прежний набор; дополнительные14 — 2 197 728 checks с настоящей ZLib.dll, XOR/CRC-инвариантами, многокусковым чтением 600000 байт и трассами файловых ошибок/позиции/acquire depth; heap=0. `build.ps1` теперь включает эти проверки, FFI fixture, wire ABI tests и отдельную SR-lab probe DLL, `out/stage1_core_acceptance.log` PASS. Новая DLL с полными модулями установлена через `TMP/ScriptEngineStage1_20261105/native_core`, пользовательский мод **v6** через `core_v6`, warnings pipeline=0. Важно: активны прежние 150 сравнений и результат оригинала; полное ядро добавлено как отдельная owned-реализация, общая замена игрового исполнения ещё НЕ включена, native scopes/объекты будут связаны в следующих подэтапах.

SR-lab ядра: **ровно три попытки исчерпаны**, никакого успешного native/owned сравнения на этом подэтапе нет. Attempt1 `out/rscript/stage1_core_attempt1.log` (обычный профиль), attempt2 JSON+log (software vertex processing, HardwareRender=False, без triple buffer), attempt3 JSON+log (дополнительно однопоточный DX, 1024×768, cold mode). Во всех случаях D3DERR_NOTAVAILABLE, MaxTexture=0×0, затем AV при загрузке; контроль 450002 и все 5 случаев skipped, exit=2. Подготовлен реальный дифференциальный driver `tests/rscript/core_compare.rscript.txt`: оригинальный ExecuteCodeFromString исполняется один раз, затем тестовая `SolScriptEngine.SrLab.dll` независимо компилирует/исполняет тот же текст своим ядром и сравнивает результат; 10 кейсов плюс проверка намеренного несовпадения. Он использует стандартную libraryfunction только в изолированной лаборатории; пользовательский v6 не содержит FFI и новых builtins. Wire фиксирован 20/28 байт, в тестах проверены mismatch, unsupported scope/effects, compile error и лимит исполнения, FPU сохраняется. Probe cells ABI сверен с исходниками 28766d7 и текущими, PE TDS проверяется, managed ownership не передаётся. Не выдавать подготовку driver за его успешный запуск. Клона `.local/decomp` и Delphi toolchain локально нет — исходный SR-lab exe не пересобирался. После третьей попытки графику далее не чинить в этом подэтапе, двигаться к aScript. Отдельный новый бэкап по завершении контрольной точки создаётся `tools/checkpoint_stage.py core`.

v6 сохраняет Global→GRun и player/planet/star, Init+Turn; на каждом ходе 10 ExecuteCodeFromString: дополнительно циклы, функции/ref, многомерный индекс `[1,2]`, caught throw и классы. Новых пользовательских API нет. Сырой набор SR-lab и пользовательский мод обновлять дальше вместе с реализацией. При написании рекурсивного теста исправлена ошибка самого fixture: в RScript оператор выхода **exit**, а return может оказаться безрезультатным именем; алгоритм ядра ради этого не менялся. Старый промежуточный статус ниже (173/211 и т.п.) исторический.

Промежуточный dev-статус этой задачи (не деплой): `src/se_owned_core.pas` содержит все 211 тел EC_Expression с самостоятельным владением значениями/массивами/кодом и исходным ассемблером; `src/se_buffer.pas` дополнен до 64 методов. Старые se_values/se_analyzer/se_compiler_terms пока остаются отдельными native-layout views для 150 действующих проверок; их игровые managed-объекты не смешивать с owned-core. `tools/prepare_owned_core.py` готовит отдельный исходниковый oracle и инструментированные копии кандидата/oracle; обычный запуск кандидат не перезаписывает. `tests/owned_core_test.lpr`: первый кандидат PASS 3879 assertions, 16 программ, затронуты 211/211 routines (это покрытие вызовов, не всех веток и не native differential). Пройдены реальные cdecl DLL-вызовы через тестовый `owned_ffi_fixture.dll` для float32-bits/UTF16/mixed 6 args/ref/code/void. Oracle run/diff, полный buffer64 test, новый SR-lab, финальная интеграция и aScript ещё впереди. Файловый backend `se_file_host` — явный непренесённый контракт пакетной файловой системы; ZLib.dll остаётся исходной внешней библиотекой, загрузку не подменять фиктивной реализацией. `tools/complete_buffer.py` готовит 64-method oracle; `prepare_buffer.py` сохраняет старый 50-method oracle для предыдущих tests и запрещает затирать полный порт флагом --write-port. Полный aScript инвентаризирован `out/ascript_scope.json`: 129 процедур (TScript 29, free 50, прочие 50); разбор источников/контекстов и реализация ещё не закончены. Runtime по-прежнему последняя подтверждённая установка 150 + v5, описанная ниже.

**Актуально на 2026-11-05, 07:06: перенесено и подключено к сравнению 150 процедур.** Завершены 46 прежних проверок (4 скалярных, 5 читателей литералов, 15 методов анализатора, 14 операций памяти, 8 CRC); новая партия — 50 полных методов `EC_Buf` в `script_engine/src/se_buffer.pas`. В runtime 26.10.2026 / TDS 6ADF851C установлены финальная DLL и тестовый мод **v5**, оба deployment manifest проверены. Это проверка на отдельных копиях: оригинал исполняется один раз и остаётся источником игровых результатов. Полная самостоятельная VM ещё не включена. Следующие записи о 54 процедурах/v4 и работе «в процессе» — исторические промежуточные состояния.

Установленная DLL SHA256 `517C1D87C2CCEBF0C10C9F3998FC10D480142AFEBD975CD1789F260634ABCC5B`, таблица `24FFF5E80BA8642CD40C60912635D6C03EF91FC6646409D892AA0D6CB9E3CB95`. Пайплайн: `TMP/ScriptEngineTest_20261105/native_final` (8 стадий), `v5_acceptance` (10 стадий), `native_verify` и `v5_verify`; warnings=0, manifest verification PASS. Исходники и прежний runtime сохранены в `backups/script_verify150_20261105_051229`; pipeline дополнительно сохраняет заменяемые файлы.

Приёмка `script_engine/out/acceptance150_release.log` и `core_acceptance150.log` PASS. 50 методов буфера: 3 810 015 проверок состояния/данных/выделений/логов, heap report без утечек. Интеграция проверяет установку 96 новых адаптеров, 14 CALL-перехватов к трём коротким CRC-процедурам и 5 наблюдателей освобождения/лога; исходные короткие CRC-входы не затираются. Счётчики эталонных fixtures: REST46 state=44/effects=2/unverified=0, BUF50 state=48/effects=2/unverified=0; это офлайн-покрытие, не игровые вызовы. Исполнен машинный код актуального EXE для 14 memory и 8 CRC функций и 37 методов буфера на заранее выделенных изолированных записях; остальные требуют инициализированной Delphi RTL, поэтому проверены отдельными исходниковыми oracle fixtures. Проверены намеренные несовпадения, отказ снимка, исключения оригинала, отключение, ABI и x87. Missing-symbol/tamper для каждой новой группы не устанавливают её перехваты. В `verify_smoke.log` намеренные MISMATCH/ERROR — положительные тесты диагностики, итог TEST_RESULT errors=0.

Новые модули: `se_live_raw` сохраняет все GPR/EFLAGS/стек и полный x87 образ, включая 80-битный результат; `se_live_runner/group` ограничивают сравнения (4096 на функцию/ход и 16 MiB полезных снимков на функцию/ход), бюджет проверяется до копирования. На вложенном пути анализатора/буфера допускается первый образец метода за ход; CRC Init/Finish/Invert допускаются вложенно. `se_live_parser` сравнивает токены, курсор/частичные out-значения, оба пула и порядок освобождения, включая сохранённые старые ссылки AcquireToken. `se_live_buffer` сравнивает заголовки, определённые байты, результаты, освобождения и NaN-сообщения без повторной записи в игровой лог. ReAllocREC/FreeEC/log остаются явными host contracts: в shadow используется private process heap, реальная игровая политика OOM/cache eviction не вызывается повторно и не считается перенесённой. Неинициализированные новые байты дают **partial**, большие объекты/неподдерживаемое владение — **skipped**, не compared. Никаких production-заглушек или новых скриптовых функций.

Для следующего игрового прогона: Verify=1 уже сохранён, перезапустить игру, включить SolScriptEngineTest, посадка на планету и несколько ходов; ожидаются **SE_TEST BEGIN SolScriptEngineTest v5 Init/Turn** и ALL PASS. Для путей сериализации сохранить отдельный тестовый слот и загрузить его в том же процессе; обычное открытие квеста дополняет CRC/hex. Затем читать игровые логи и SolHook.log: **SE_VERIFY50_COVERAGE**, **SE_VERIFY_REST46_COVERAGE**, **SE_VERIFY_BUF50_COVERAGE**, а также per-symbol compared/effects/partial/skipped/nested/limited/error/mismatch/aborted. ALL PASS не доказывает вызов всех 150 процедур. Игру пользователь запускает сам; v5 пока не подтверждён в игре. Последний самостоятельный August SR-lab `out/rscript/lab_20261105_065831.json` не дошёл до контрольного случая: Direct3D `D3DERR_NOTAVAILABLE`, далее AV при загрузке. Это ограничение окружения, а не успешный прогон; статическая проверка сырого набора и всех четырёх embedded-программ PASS (`out/rscript/syntax_report.json`), штатные проверки мода PASS. Предыдущие 4/4 SR-lab не считать текущей проверкой v5.

Повторный вход: `prepare_buffer.py`, `generate_live150.py`, `generate_live150_tests.py`, затем `build.ps1`. Обычные генераторы не перезаписывают реализации. ABI и адреса проверены MCP/IDA на текущем EXE (`out/live150_abi.json`, `live150_sites.json`, `live150_vmts.json`); адреса и fingerprints только в общей core/tables, группы SolScriptEngineRest и SolScriptEngineBuffer. Таблица разрешает 1618/1618 символов, использует 218 из 256 facts — следующая большая партия должна проверить вместимость. `tools/stage_live150.py` готовит SolUtilities для стандартного sr.py build/deploy; каталог уже существует, повторная подготовка требует нового имени, не перезаписывать старый отчёт.

**Актуально после подключения 50 процедур (2026-11-04, 22:57):** в runtime 26.10.2026 / TDS 6ADF851C установлена новая SolScriptEngine DLL: 4 прежних и 50 новых процедур проверяются на реальных вызовах, плюс служебный FreeInstance observer класса инструкций. Это режим сравнения, игра получает оригинальные результаты; самостоятельная VM ещё не включена. Другие 46 из 100 перенесённых процедур остаются офлайн. Тестовый мод v4 установлен, использует штатную ExecuteCodeFromString в Init/Turn; игровой прогон выполняет пользователь. Новые результаты игры пока не получены. Подробности подключения и приёмки — запись «Игровое подключение следующих 50» ниже; старые записи о неподключённых 50 и ожидающем v3 являются историческими.

**[П]** Переносить компилятор, исполнитель и связанные части постепенно, с проверками и прогонами каждого этапа. Первоначальная цель — совместимость, без одновременного изменения представления кода и оптимизации. Рабочий каталог: `DLL/script_engine`. Самостоятельный `SolScriptEngine.XenoPlugin.dll` использует общие SolHook/SolSymbols и собственный Lang-гейт; отдельный `SolScriptEngine.dll` остаётся офлайн-стендом. Скриптовые хуки принадлежат только SolScriptEngine; общая таблица символов остаётся в `DLL/core/tables`, отдельные копии резолвера и таблиц не создавать.

Исходники SolScriptEngine физически отделены: корневой `SolScriptEngine.lpr` — точка входа; `src/` — реализация движка; `tests/` — офлайн-тесты и эталоны; `tools/` — проверки и служебные инструменты; `out/` — только результаты сборки. Собственный `build.ps1` не использует исходники или выходные файлы `DLL/engine`. Будущие части компилятора, VM и игрового моста размещать внутри `script_engine/src` по мере переноса. Общую инфраструктуру подключать из её канонических каталогов; исходники игры остаются внешним эталоном, их копию в новом проекте не заводить. Между SolEngine и SolScriptEngine — явный версионируемый ABI, без импорта приватных юнитов друг друга.

Границы по оригинальному GAMESOURCE: `EC_Expression` содержит значения, массивы, анализатор, компиляцию выражений/блоков, исполнение, встроенные функции и отладку; прямо зависит от EC_Buf и стандартных Windows/RTL/Math. `EC_Buf` тянет EC_File/EC_Struct: сериализацию нельзя считать независимой от ресурсного слоя. `aScript` связывает код с SCR, игровыми объектами, областями видимости и жизненным циклом; `aScriptFun` реализует игровые билтины и межскриптовые вызовы. Код из Lang/DAT входит через игровые точки компиляции/кэша и тоже входит в приёмку. Адаптированный FPC-каталог не является эталоном: в нём уже есть изменения зависимостей и алгоритмов.

Порядок приёмки:

Зафиксированный рабочий пайплайн (указание пользователя 2026-11-04): перед партией бэкап; читать точный блок оригинального GAMESOURCE, не считать FPC-адаптацию эталоном; переносить связную часть в DLL/script_engine/src с полной исходной семантикой; сравнивать с исходными телами на граничных и случайных входах, включая состояние и исключения; build.ps1 выполняет тесты DLL и установки хуков; только новые runtime-хуки требуют своей проверки ABI/символов, полного DLL/check_build.ps1 и установки через общие SolHook/SolSymbols. Тестовые сценарии дополнять через штатный язык, без новых встроенных функций/экспортов: scripts → sr.py build --deploy → аудит одного мода → verify манифеста. Сохранять штатный граф игрока/планеты/звезды и Global→GRun→Init/Turn. SR-lab run_rscript_lab.ps1 — отдельный baseline августовского движка в dev-копии, не проверка октябрьской DLL. Игру запускает пользователь; проверка текущих ########.log/SolHook.log: ALL PASS, реальные calls>0, mismatch/error=0, отдельно непокрытые функции. После каждого значимого результата обновлять этот раздел, в памяти держать ссылку. Крупная партия переноса не означает автоматического подключения всех её функций к игре: отмечать офлайн/игровую границу явно.

1. Скалярные помощники и стенд сравнения. Начат: `SeCompareNames` в Win32 DLL; тест динамически загружает DLL и сравнивает с неизменённым ассемблерным телом оригинального исходника. `verify_baseline.py` проверяет совпадение эталона с исходником и байты процедуры в текущем EXE, фиксирует SHA-256 и карту аннотированных процедур четырёх основных юнитов. Адреса аннотаций явно помечены как старый билд. Это офлайн-проверка, без выполнения оригинального EXE.
2. Модель значений: преобразования, владение строками/массивами/классами, ref и копирование. До передачи игровых объектов определить ABI и использовать аллокатор владельца; Delphi/FPC RTTI, WideString, динамические массивы и исключения не считать автоматически совместимыми. Приёмка — сравнение результатов и побочных эффектов, затем контролируемое включение в игре.
3. Массивы/поиск/области видимости: порядок имён, замещение, алиасы, срок жизни; проверки рекурсии и вложенных функций.
4. Выражения и вызовы: сохранить порядок вычисления, результат, host/library callbacks, исключения; сначала существующее представление команд. Офлайн-набор и игровой прогон до следующей партии.
5. Блоковый исполнитель, переходы, try/except, отладчик; сравнение последовательности игровых вызовов и состояния.
6. Компилятор/анализатор: положительные и ошибочные программы, диагностические позиции, include; компиляция эталоном и DLL с перекрёстным исполнением, если представление совместимо.
7. SCR/буферы и игровые входы: Init/Turn, межскриптовые вызовы, Lang/DAT, кэши, reload/LangRoot, сохранение/загрузка; совместимость существующих модов. Не подключать неготовые стадии к runtime.
8. После совместимой базовой реализации — свежий профиль, отделение неизменяемого кода от контекста вызова, затем новое внутреннее представление/байткод. Оптимизации принимать отдельными A/B-прогонами.

Состояние первого шага: компаратор перенесён; 256612 дифференциальных случаев через DLL, включая nil, все UTF-16 code units и случайные общие префиксы. Сборка и запуск: `powershell -NoProfile -ExecutionPolicy Bypass -File DLL/script_engine/build.ps1`. Игра не изменена; игрового прогона и сравнения скорости пока нет. Первый шаг не означает перенос всей VM.

Следующий пакет, 2026-11-04: `src/se_scalars.pas` содержит TrimScriptString, ScriptStringToInt и ScriptDwordToHex под именами SeTrimString/SeStringToInt/SeDwordToHex. 417701 офлайн-сравнение с телами функций, автоматически извлекаемыми без правок из исходного EC_Expression: все UTF-16 code units, пустые строки, встроенные NUL, случайные строки, переполнение и границы DWORD. Генератор эталона — `tools/generate_scalar_oracle.py`; тест — `tests/scalars_test.lpr`. Эти тесты связывают реализацию непосредственно с EXE стенда; через DLL проверен только компаратор. WideString здесь внутренний API: совместимость managed-строк и аллокаторов на границе с игрой ещё не реализована, строки не экспортируются. Через IDA текущей сборки подтверждены TrimScriptString (VA 007B24C0) и ScriptStringToInt (VA 007B25A4): набор краевых пробелов, пропуск посторонних символов, знак только в позиции 1 и арифметика modulo 2^32 без overflow trap. Адреса — исследовательские сведения, в реализацию не включены. Дробные преобразования остаются следующим отдельным пакетом: проверить точность вычислений Delphi/FPC, локаль, форматирование, исключения; затем переходить к модели значений и владению. Бэкап проекта перед пакетом — `backups/script_engine_scalars_20261104_*`.

Следующая партия, 2026-11-04: перенесены ещё 7 функций — IsScriptIntegerText, IsNonIntegerScriptText, FormatScriptError (se_scalars), TryReadIntegerLiteral, TryReadStringLiteral, TryReadDwordLiteral, TryReadMemberName (se_tokens). Итого 11 оригинальных функций ядра. se_tokens содержит полную нумерацию токенов и все поля TCodeAnalyzerUnitEC; InstanceSize 0x1C, ширина enum и смещения полей проверяются Win32-тестом. Узлы принадлежат новому движку, в игровые объекты не подставляются; один и тот же полный тип узла используется в кандидате и исходном эталоне читателей. Семантика ошибок сохранена: пустая строка/одинокий минус проходят IsScriptIntegerText, DWORD при отказе может содержать частично накопленное значение, курсор и строковый результат при отказе не обязаны оставаться прежними, начальный nil в TryReadMemberName даёт исходное исключение. В новом пакете нет дробных преобразований и нет новых runtime-хуков.

Проверки партии: 256612 сравнений компаратора через DLL, 769866 сравнений скалярных помощников и 206244 сравнений четырёх читателей токенов. Эталонные тела 10 помощников извлекаются без изменения из GAMESOURCE. Для читателей сравниваются Boolean, выходное значение, конечный Token, класс исключения, неизменность входных полей; проверяются обрезанные цепочки, переполнение, hex/binary и 50000 детерминированных случайных цепочек. Все существующие mapped-image/mismatch/fault/alias/disable/missing/tamper проверки также прошли, новых предупреждений нет. Бэкап проекта: `backups/script_engine_tokens_20261104_202151`. Runtime в этой партии не обновлялся: действующая игровая проверка по-прежнему охватывает первые 4 функции. Новые функции проверены офлайн, ABI игровых вызовов к ним ещё не подключён.

Оценка объёма по исходникам (`tools/inventory_scope.py`, полный список в out/source_scope.json): EC_Expression — 211 аннотированных процедур/методов, 7322 строки; aScript — 129/5153; EC_Buf — 64/1038; aScriptFun — 648/16508. Ядро + интеграция = 340 процедур; вместе со всем EC_Buf — 404. Это граница просмотра, а не точное число обязательных новых реализаций: часть оригинальных границ сохраняется мостом, а EC_File/EC_Struct и RTL требуют отдельной проверки зависимостей. 648 игровых привязок aScriptFun не означают переписывание 648 игровых алгоритмов: первоначально сохранять их оригинальные реализации с явным ABI-мостом, перенося позже по необходимости. В ядре 59 методов TVarEC, 25 TVarArrayEC, 15 анализатора, 17 выражений, 15 TCodeEC, 10 процесса, 8 компилятора, 7 вспомогательных объектов выражений и 54 свободные функции. Счётчик функций не отражает долю работы: владение/ссылки, вызовы/исключения, VM/компилятор и SCR/Lang/save/reload существенно сложнее первых помощников. Переход к байткоду — следующий отдельный проект после совместимого baseline.

Тестовый RScript, 2026-11-04: `script_engine/tests/rscript/smoke.rscript.txt` проверяет преобразования строк в int, переполнение, trim с сохранением копии, UTF-16 текст, десятичные/hex/binary литералы, именованные функции, передачу значений и повторные вызовы в цикле. В состоянии мира ничего не меняет, из host-эффектов только SFT. SE_Check бросает исключение с меткой проверки, при успехе 4 групповые PASS-строки и `SE_TEST ALL PASS`. Отдельные syntax_error.rscript.txt, invalid_dword.rscript.txt, missing_member.rscript.txt не включаются в успешный скрипт: набор `suite.json` задаёт ожидаемые ошибки компиляции/связывания. `102b` в оригинале становится именем, потому ожидается Not link var, а не compile-error.

Проверка `py -3.14 -X utf8 DLL/script_engine/tools/check_rscript.py` включена в build.ps1 и использует существующий движковый krsyntax; проверяет успешную компиляцию smoke, отсутствие лишних неизвестных имён, диагностический формат Code,Position и ожидаемые непривязанные имена негативных случаев. Результаты в out/rscript. Это адаптированный парсер, не доказательство исполнения актуальным Rangers.exe. Исполнение набора в SR-lab теперь тоже проверено; воспроизведение из dev: `powershell -NoProfile -ExecutionPolicy Bypass -File DLL/script_engine/tools/run_rscript_lab.ps1`. Обёртка задаёт отдельную лабораторную игру через SRLAB_GAME только на время запуска и пишет отчёт с новым временем. Будущий запуск в текущей игре должен компилировать smoke после включения проверяющих хуков: раннюю компиляцию до Map.Frame текущий плагин не охватывает.

Успешный запуск SR-lab, 2026-11-04 21:00:57: отчёт `script_engine/out/rscript/lab_20261104_210057.json`, exit_code=0, 4/4 ожидаемых исхода, smoke выполнил 921 шаг и вывел все пять PASS-строк. Контроль лаборатории сошёлся на 450002 шагах, три перезагрузки мира успешны, полный повторный прогон 11 с. Среда — отдельная `.local/game-2026-08-11`: копии CFG/DATA и базовых библиотек из runtime, сохранённый DLL/builds/Rangers_old.exe с требуемым SHA f0034336…, обязательный INSTALL.TXT; без dsound/Xeno и без модов. Движок autoplay SHA b66685a… (декомпиляция 28766d7), отдельный профиль и новый тестовый мир. Проверка SHA не отключалась; первоначальный отказ относился к SHA EXE, а не к установленной несовместимости всех ресурсов. Перенос данных в отдельную копию проверен успешным созданием мира и исполнением тестов. Это baseline августовского лабораторного движка, не запуск октябрьской DLL SolScriptEngine и не проверка её хуков. Метаданные среды — out/rscript/environment.json. Основной runtime и сейвы пользователя не менялись.

Реальный прогон исправил две ошибки первоначального теста: встроенный int() вызывает Trunc(AsFloat), а не ScriptStringToInt; строку с минусом он трактует иначе, и сравнивать через него граничные целые нельзя. Для проверки ScriptStringToInt теперь используется присваивание строки переменной типа int, для DWORD→int — типизированное присваивание; малые контрольные случаи int() сохранены отдельно. Исходники переименованы из неоднозначного .rs в .rscript.txt. В suite.json явно задан output_prefix="SE_TEST ", иначе SR-lab собирает только стандартные "lab: " строки. Бэкап исходного набора — backups/script_rscript_run_20261104_204708.

Граница покрытия: девять доступных из языка помощников задействуются компиляцией/исполнением успешного скрипта, FormatScriptError — отдельной ошибкой компилятора; ScriptDwordToHex не является RScript builtin, xref из quests/fPlanetQuest — CRC квеста, и остаётся в нативных тестах. Нет утверждения, что этот RScript вызывает все 11 функций в новой DLL: новые семь ещё не подключены к игре, текущие четыре хуки покрывают только вызовы после активации. Курсор и частичные выходные значения при отказе проверяются нативным tokens_test, потому что RScript не предоставляет к ним прямого доступа.

### Проверка оригинала и переноса в игре

Крупные партии 2026-11-04 после первого игрового прогона: завершены 15 методов TCodeAnalyzerEC в se_analyzer (собственный TSeAnalyzer, полный пул, лексер, позиции, фильтры и проверка скобок), ScriptStringToFloat в se_scalars и TryReadFloatLiteral в se_tokens — 17 функций. Затем se_binary: все 14 исходных EC_Mem accessors (смещение указателя, 6 записей, 7 чтений); se_crc: полный CrcUnit из 8 внешних функций, включая инкрементальный CRC и корректирующие 4 байта. Итого 50 оригинальных процедур/методов: 28 из EC_Expression и 22 зависимости. Внутренние новые вспомогательные процедуры в это число не входят. ScriptFloatToString/форматирование Delphi RTL ещё не перенесено. Сам EC_Buf, его компрессия/файлы и политика выделения памяти с eviction пока остаются оригинальными: заглушек для них не создавалось.

Полный токенизатор перенесён транскрипцией оригинальных тел без упрощения. Отдельный original-source oracle генерируется tools/prepare_analyzer.py; обычная сборка не перезаписывает src/se_analyzer.pas. Сохранены необычные правила точки SourceLength=2, закрытия строки любым видом кавычки, накопления source offset при переносах, сохранения содержимого узлов в пуле и поведения на неполных входах. analyzer_test проверяет все 65536 UTF-16 code units, 6000 случайных текстов, append/delete/acquire/recycle/reserve/clear, обе цепочки с Prev/Next/Last, ошибки и полный сценарий RScript. Последний прогон: 328639973 сравнений отдельных полей/состояний; это не число независимых исходников. floats_test: 108720 сравнений битов Double, Boolean, курсора и частичного out-значения, 3 точности × 4 округления FPU с замаскированными аппаратными исключениями. Это FPC-компиляция независимых исходных тел, не подтверждение поведения Delphi на новых runtime-хуках.

binary_test: 7620118 проверок всех 16-битных значений на смещениях 0..7, случайных 64-битных данных, float/double NaN, signed zero, выходных canaries и wrap смещения указателя; эталон — 14 неизменённых ассемблерных тел EC_Mem. Запись дробных значений копирует биты, не выполняет лишнее численное преобразование. crc_test: 60015 проверок 8 функций, стандартный вектор 123456789=CBF43926, дробление потока, исправляющие байты и достижение целевого CRC. Эталон CRC включает ровно два известных исправления JGE→JAE текущей 6ADF851C; через IDA подтверждены JNB в ComputeCrc32/UpdateCrc32 (ветки 45EF7C,45EFC5), tools/prepare_binary.py сверяет TDS и opcode 73 в runtime EXE. Адреса используются только офлайн как ворота версии, не в реализации. Тест Ptr=80000000/Count=-1 не разыменовывает адрес и отличает корректное unsigned сравнение от старого signed. Четыре больших теста запускаются с heaptrc, HaltOnNotReleased, отдельными *.heap.log: утечек 0. Полный build.ps1, прежние 674313+ последующие сравнительные тесты и mapped-image install/missing/tamper прошли без новых предупреждений.

Игровая граница партий: дополнительных хуков, скриптовых функций и экспортов не добавлено; новые реализации доступны в исходниках и сборках dev, к игровым вызовам они ещё не подключены. Установленная рабочая DLL по-прежнему сравнивает первые 4 помощника. Тестовый мод обновлён до сценария v2 через штатные операции: вложенные комментарии, hex escape, case-sensitive имена, битовые операторы, дроби и знаки экспоненты. Метка SE_TEST BEGIN SolScriptEngineTest v2 Init/Turn отличает новый код от сохранённого старого экземпляра; ожидается GROUP END lexer-and-floats и ALL PASS. Граф привязок и GRun сохранены. RScript-пакетирование превращает escaped CR/LF в буквальный перенос внутри SCR-строки: этот отдельный случай оставлен в raw SR-lab и нативных тестах, исключён из игрового мода во избежание ложного quote warning. Обычный hex escape и trim в моде остаются. Августовский SR-lab выполнил расширенный сырой набор: 4/4, smoke 953 шага, контроль 450002 совпал; отчёт out/rscript/lab_20261104_214749.json. Ручной прогон v2 в октябрьской игре пока не подтверждён.

Бэкапы партий: backups/script_engine_analyzer_20261104_213017 и backups/script_engine_binary_20261104_214001. Повторный вход — tools/prepare_analyzer.py и prepare_binary.py, build.ps1; для тестового мода — prepare_test_mod.py, sr.py build SolScriptEngineTest --source <test_mod/Mods/Solar/SolScriptEngineTest> --deploy и verify манифеста. Не использовать --write-port или --write-table при обычной проверке: они предназначены для осознанного первоначального переноса, не для перезаписи доработанного кандидата.

Установка v2 подтверждена: TMP/ScriptEngineTest_20261104/lexer_floats_v2_final/deployment_manifest.json, 10 стадий pipeline, warnings=0, verify установленного состава pass. Последний полный build.ps1 после всех изменений исходников/fixtures — pass, ошибок/предупреждений нет; все четыре heap-отчёта 0 unfreed blocks. Основную игру в этой партии не запускали, новая production DLL в runtime не подменялась: установлен только обновлённый тестовый мод.

Подтверждён пользовательский прогон актуальной игры, 2026-11-04 21:20–21:22: игровой ########.log содержит Init=1, Turn=61, ALL PASS=62, FAIL=0. XenoNative подтверждает загрузку SolScriptEngine, SE_VERIFY_INSTALLED — 21:20:30. Последний полный отчёт сравнения 21:22:14: CompareNames=570165, TrimString=305, StringToInt=16090; у всех mismatch=0/error=0. DwordToHex=0, следовательно квестовый hex в этом прогоне НЕ проверен. Эти счётчики общие по игровой сессии, не исключительно по тестовому моду. Поздние hits растут дальше последнего отчёта, но не подменяют подтверждённые calls/mismatch/error. Расхождений SE_VERIFY_MISMATCH/SE_VERIFY_ERROR в просмотренном логе нет. Сводка без копирования полных логов: script_engine/out/rscript/game_20261104_2122.json. Подтверждены реальный запуск мода и совместимость трёх подключённых чистых функций на этих входах; 7 новых помощников по-прежнему только офлайн, компилятор/VM целиком не заменены.

Ручной игровой тест, 2026-11-04: создан и установлен Solar/SolScriptEngineTest (зависимость SolUtilities, [not for release] в реестре). Рабочие исходники в script_engine/test_mod/Mods/Solar/SolScriptEngineTest, генератор tools/prepare_test_mod.py. По уточнению пользователя обязательный штатный граф сохранён: Player TStarShip, BasePlanet, BaseStar, GroupPlayer, StatePlayer и все 5 исходных рёбер; Global через GCntRun/GRun запускает один экземпляр. Init выполняет проверки при старте экземпляра, Turn повторяет их на ходе. Не заменять этот граф выполнением одних только проверок в условном Global без GRun. Для ручного старта включить мод, перезапустить игру, совершить посадку на планету, затем ход. Lang SolScriptEngineTest.Enable=1, 0 отключает проверки в Global/Init/Turn.

Мод не объявляет новых функций языка, не использует loadlibrary/libraryfunction, не добавляет экспортов DLL. Временный проект прямого FFI-вызова помощников удалён по указанию пользователя. Нативные помощники задействуются только штатными выражениями, присваиваниями, литералами, trim, поиском имён; для текущих 4 хуков включённый Verify сравнивает соответствующие вызовы. Ошибка утверждения записывается как SE_TEST FAIL <метка>, без throw и намеренного срыва игры. Игровой лог содержит SE_TEST BEGIN ... Init/Turn, групповые END и итог ALL PASS или FAILED checks=N. Нет изменения денег/предметов/заданий, кроме штатной привязки экземпляра скрипта. CRC/hex квеста имеет косвенный путь через TfPlanetQuest.GetQuestContentHash/LoadQuestById; автоматический старт квеста не добавлен. Намеренно некорректный исходник для FormatScriptError остаётся в SR-lab, не загружается как мод. ALL PASS не означает покрытия этих двух отдельных путей и не означает переноса оставшихся частей VM.

Приёмка установленного варианта с привязками: TMP/ScriptEngineTest_20261104/anchored, 10 стадий sr.py build --deploy, warnings=0; script syntax/name checks, RU/EN/DAT roundtrip и адресный mods_audit прошли. Манифест deployment_manifest.json. Игра по просьбе пользователя не запускалась: ручной прогон предстоит пользователю. Бэкап исходной заготовки и build.ps1 — backups/script_testmod_20261104_211016, runtime до обновлений сохранён pipeline.

Режим сравнения, 2026-11-04: `SolScriptEnginePlugin.lpr` + `src/se_verify.pas`, установлен в Native SolUtilities. `DLLSettings.ScriptEngine.Verify=1` в RU/EN включает четыре чистые функции (компаратор, Trim, StringToInt, DwordToHex); отсутствие ключа, 0 или другое значение отключает. Lang перечитывается на Map.Frame и Galaxy.DayBegin, без кэша по корню: учитываются reload и смена LangRoot. Установка ленивая, после первого включающего runtime-события; ранняя загрузка до события не охвачена. При выключении уже установленные хуки становятся сквозными; до первого включения их нет. Оригинал вызывается один раз, его результат всегда возвращается игре. Кандидат использует собственные копии BSTR, не записывает игровые строки и не передаёт managed-значения через ABI. Trim сохраняет вход до оригинала из-за возможного alias входа/выхода. Ошибка кандидата перехватывается; исключения оригинала не превращаются в результат кандидата. Счётчики накопительные: `SE_VERIFY_COUNTS <symbol> calls=N mismatch=N error=N` после хода; первые 20 несовпадений/ошибок за процесс подробно в SolHook.log. `SE_VERIFY_MISMATCH` содержит caller, вход, оригинал и кандидат; строки — длина и первые 128 UTF-16 code units в hex. Отсутствие несовпадений при calls=0 ничего не проверяет. Диагностика замедляет игру и не предназначена для замера ускорения.

Общая инфраструктура `sol_engine.pas` (историческое имя клиента SolHook) и `sol_lang.pas` физически перенесена из engine/common в core, единая копия для всех плагинов; `GeAttach` принимает имя владельца, по умолчанию SolEngine. Проект script_engine не импортирует исходники engine. Символы SE.* генерируются из текущей IDB каноническим генератором адресно (`tools/add_verify_symbols_ida.py`), с fp и группой SolScriptEngine; принятые остальные записи таблицы сохраняются. Хуки называются SolScriptEngine.*, чтобы префикс совпадал с группой проверки отпечатков. Неудачная установка оставляет частичные хуки выключенными и не повторяется до перезапуска.

Приёмка режима: 674313 прежних сравнений; установка всех четырёх хуков до/после на копии актуального EXE; вызов реального компаратора через детур; синтетические оригиналы строковых функций, корректные и намеренно неправильные результаты, сохранение результата оригинала, alias, пойманная ошибка кандидата, отключение и сохранение nonvolatile-регистров. Missing-symbol и tamper запускаются отдельными процессами, tamper до инициализации SolHook: вся группа не устанавливается. Полный DLL/check_build.ps1 прошёл после перемещения общего слоя. SolUtilities собран/установлен единым sr.py pipeline, проверен по deployment_manifest; исходники и таблицы до изменений сохранены в `backups/script_verify_20261104_200535`, runtime-файлы — в бэкапе pipeline. Это офлайн-приёмка: игровой запуск и реальные счётчики ещё не проверены. Компилятор и VM пока не участвуют в двойном исполнении.

## 1. Цели

1. **[П]** Перерабатывается вся система хуков/инжектов/DLL.
2. **[П]** Основа — Xeno (`XenoCore`, `dsound.dll`, Host API V1). Мы добавляем свои плагины поверх.
3. **[П]** Должна быть возможна лёгкая миграция на новый билд `Rangers.exe` (адреса перемешиваются).
4. **[П]** Совместимость с Xeno-модами и с чужими модерами; кто уступает — настраивается.
5. **[П]** В идеале наша DLL становится главной среди плагинов на базе Xeno (платформа с API).
6. Минимум видов хуков. Одна общая инфраструктура вместо копий в 7 `.lpr`.

## 2. Что не меняем (чужое)

`XenoNative\`, `XenoCore.dll`, `dsound.dll`, `XenoNative.ini`, XenoStable — только официальный
релиз Xeno (сейчас loader 0.6.8). Подстраиваемся под него. Расположение наших плагинов:
`Mods\Solar\SolUtilities\Native\` (грузятся только при активном SolUtilities в ModCFG).

## 3. Три слоя **[П]**

```
SolSymbols   адреса, сигнатуры, версия билда (данные под конкретный exe)
SolHook      движок хуков: патчер, реестр, арбитраж, политика, API, резолвер символов
SolEngine    переписанные функции из обособленных юнитов entity/*, общий слой common/
```

Логический порядок: `SolSymbols` → `SolHook` → `SolEngine`. Физический порядок `Initialize`
между плагинами одного мода определяет имя файла, а не мы, поэтому порядок обеспечивается
идемпотентным `SolHook_EnsureInit` (раздел 10a), а не манифестом.
Все три — плагины Xeno (`Legacy=0`). Диагностика (`OwnerTrace`, `ScriptProfile`,
`ScriptNilArray`, `ShipListsDiag`, `SpriteFrameLog`) — отдельные необязательные DLL поверх
`SolHook`.

### 3.1 SolSymbols **[Д]**

- Рекомендация: **данные, не код**. Файл таблицы, генерируемый скриптом из IDB (IDA MCP,
  `make_signature_for_function`). Резолвер живёт в `SolHook`. Миграция = перегенерация файла,
  без компиляции. Несколько билдов — несколько файлов, выбор по хэшу exe.
- Запись: `имя | вид (func / vmt / global) | сигнатура с масками | смещение | ожидаемое число совпадений`.
- DLL допустима, если нужно встроить сразу несколько билдов в один бинарь. **[?] решение за пользователем.**
- Билд-гейт: если найденный exe не соответствует таблице — не ставится ничего (ваниль).
- Никогда не смешивать адреса разных билдов (правило проекта).

### 3.2 SolHook **[Д]**

- Резолвер: поиск сигнатуры в `.text`, **ровно одно совпадение**, иначе символ не разрешён и
  причина пишется в лог. VMT Delphi — по имени класса из самого VMT. Кэш результатов по хэшу exe.
- Патчер: три примитива (раздел 4). Проверка «что лежит по адресу» до записи.
- Реестр: `имя | символ | примитив | цель | владелец | статус | причина`.
  Один итоговый отчёт «N из M установлено».
- Политика конфликтов (раздел 5).
- Публичное API `SolHook_GetApi` (раздел 6).
- Тонкие адаптеры над хостом Xeno: лог (`host->log` + свой файл), конфиг (`host->configGet*`,
  ini рядом с DLL).

### 3.3 SolEngine **[П][Д]**

- Одна DLL, собранная из юнитов-сущностей:
  ```
  entity/generator.pas      entity/growth.pas        entity/factions.pas
  entity/chameleon.pas      entity/landing.pas       entity/simstart.pas
  nextday/nd_*.pas          порты NextDay + ускорения (одна папка: общий слой линз nd_core)
  entity/ui_countbox.pas    entity/ui_spacezoom.pas ...
  common/                   обёртки вызовов движка, типы, раскладки структур, Lang, реестр скрипт-функций, ключи багфиксов
  ```
- Каждый юнит самодостаточен: свой включатель в конфиге, регистрация через `Register(api)`,
  может быть вынесен в отдельную DLL без переписывания.
- Раскладки смещений — константы времени компиляции в `common/` (и `nextday/nd_core`), с самопроверкой при старте.
  Порты `NextDay` копируют тело функции и всё равно требуют пересборки при изменении структур.
- Поправка: разрез на DLL **не** изолирует краши (один процесс). Он даёт только независимую
  замену и версионирование.
- Варианты одной функции — «провайдеры» за ОДНИМ хуком. Пример генератора:
  `entity/generator.pas` (единственный хук на `0x7B36A8` + выбор), `generator_port.pas`
  (порт ванили), `generator_fast.pas` (быстрый). Реализации регистрируются у владельца хука и
  выбираются по конфигу; реестр видит одного владельца адреса, а не двух конкурентов. Сторонний
  модер может зарегистрировать свой провайдер через API (как у Xeno `registerFullGenerator`).
  Все провайдеры собираются всегда; флагами сборки остаётся только диагностика (`SCov`).

## 4. Примитивы хуков **[Д]**

| Примитив | Где применяется |
|---|---|
| Подмена указателя (слот VMT, колбэк в объекте) | `ui_countbox`, подклассы кораблей, `TPlayer.NextDay` |
| Подмена call-сайта (`E8`) | порты `NextDay`, оптимизации |
| Детур входа функции (`E9` + трамплин) | когда нет VMT и нет единого call-сайта |

Порядок выбора реестром: указатель → call-сайт → детур → mid-function. Mid-function допустим
только с записью «почему нельзя иначе» в реестре. Аппаратные watchpoint-ы и SEH-наблюдатель
остаются только в диагностике.

**Переносимый детур (API v3, 2026-10-14, `GH_F_RELOC`).** Детур, у которого вызывающий НЕ присылает вытесняемые байты: SolHook декодирует целые инструкции
из живого образа (`gh_x86.pas`, определитель длины, проверен на всех 1 053 562 инструкциях `Rangers.exe` против границ IDA), копирует ≥5 байт в
трамплин, переносит `jcc rel8/rel32 → 0F 8x rel32`, `jmp`, `call`, `loop/jecxz` (в тройку), отказывает (`GH_E_BADSPEC`), если ветвь вытесняемых байтов
целится в сами вытесняемые байты или инструкция не декодируется. `original` = исполняемая копия ванильного кода «с адреса хука». Необязательная
маска-шаблон проверяет ТО, на что опирается трамплин. `GH_F_ENTRY`: адрес — вход функции, `E9`/`FF25` там = чужой хук (политика). Причина: байты пролога
и смещения переходов — свойство компиляции билда (Delphi O+ ставит `push ebx/esi/edi/ebp`, убирает кадр, меняет размеры), а не игры.

**Отпечатки тел функций (вид `body` таблицы).** `body|имя|базовый символ|длина||fnv`: символ разрешается, только пока FNV-1a живых байт функции равен записанному из exe генератором.

## 5. Совместимость и политика конфликтов **[П]**

> Уточнение 2026-10-04: Xeno-моды несовместимы с SolUtilities (раздел 7a), хуки SolUtilities
> стоят всегда. Режимы ниже (`Yield`/`Ours`/`Chain`/`Off`) нужны как защита при принудительном
> одновременном включении и для чужих (не Xeno) DLL; насколько они остаются настраиваемыми —
> открытый вопрос (раздел 11). Минимум, который сохраняем в любом случае: обнаружение чужого
> хука, отказ от двойной установки и понятная запись в лог.

Перед установкой любого хука реестр читает, что лежит по адресу. Чужой `E9`/`E8`/трамплин →
«занято неизвестным». Политика (по каждому адресу или группой, по умолчанию общая) хранится в
`SolHook.XenoPlugin.ini` (Lang при `Initialize` ещё не загружен):

| Режим | Поведение |
|---|---|
| `Yield` (по умолчанию) | свой хук пропускаем, пишем в лог адрес и причину |
| `Ours` | наш приоритетнее: вытесняем или встаём цепочкой; явный выбор пользователя, с логом |
| `Chain` | оба работают, чужая точка входа вызывается как «оригинал»; не везде возможно |
| `Off` | свой хук отключён |

Порядок установки определяет загрузчик Xeno, а не мы. `Ours` надёжен только если мы ставимся
раньше или умеем вытеснить/зацепить уже стоящий хук.

### 5.1 Известные претензии Xeno **[?]** (из исходников `other_hook\XenoMods-1.0.0`, не перепроверено)

| Плагин | Что трогает | Capability |
|---|---|---|
| XenoGalaxyGenerator | 4 места внутри генератора, геометрия, планировщик баз; опц. вход генератора | `0x1` |
| XenoNextDay | вход `TGalaxy.NextDay` и `TStar.NextDay` (находит по цели `E8` на `NextDay+0x302`) | `0x2` |
| XenoDomRangers | первые 6 байт предиката хамелеона (`55 8B EC 83 C4 F4`), мьютекс `Local\XenoDomRangersNpcChameleonV1` | `0` |
| XenoCoalitionSupplyLines, XenoScriptHotReload | хуков нет | `0` |
| XenoEquipmentInflation, XenoStable, XenoHangarPaging | **не определено**, нужен дизасм DLL | — |

Следствия:
- Наша подмена call-сайта `NextDay+0x302` (наш `SITE_STAR1`) отключает `XenoNextDay` (он найдёт
  наш хук вместо `TStar.NextDay`). «Уступить» здесь = не трогать этот сайт.
- Хамелеон: оба патчат одни и те же 6 байт; `Chain` возможен только если мы ставимся вторыми.
- Генератор: арбитраж через `exclusiveCapabilities` бит 0. `Query` вызывается ДО загрузки Lang,
  поэтому заявка не может зависеть от Lang-ключа. Заявляется всегда (согласуется с
  несовместимостью Xeno-модов: загрузчик отклонит `XenoGalaxyGenerator`).
- Xeno VMT не пишет → наши VMT-подмены с ним не пересекаются.

### 5.2 Что берём у Xeno и не дублируем **[П]**

| Задача | У Xeno | У нас |
|---|---|---|
| Обнаружение/загрузка | `XenoCore`, манифесты | — |
| Порядок | `Priority`/`Dependence` только между модами; между плагинами мода — имя файла | `SolHook_EnsureInit` |
| Выключатель | `[Plugin] Enabled` в `<Имя>.XenoPlugin.ini` | — |
| Лог / конфиг | `host->log`, `host->configGet*`, `pluginRoot` | адаптеры |
| Арбитраж владения | `exclusiveCapabilities` | реестр по адресам поверх |
| Перезапуск при смене набора DLL | `AutoRestartNativeMods` | — |
| Сигнатурный резолвер | нет в API (каждый плагин копирует `runtime_scan`) | `SolHook` |

Capability-биты: в заголовке Xeno определён только бит 0 (генератор), бит 1 определяет сам
`XenoNextDay`. Общего реестра битов нет → свои биты брать можно, но коллизия с будущими Xeno
не исключена. До согласования используем только существующие (0, 1).

## 6. Публичное API (платформа) **[П]**

- `SolHook_GetApi` — версионированная структура: размер первым полем, номер версии,
  **только добавление полей в конец** (как `XenoPluginInfoV1`). Старый плагин работает с новым core.
- API v9 добавляет `UpdateData`: зарегистрированную через `GH_F_DATA` ячейку можно обновить только её владельцу после проверки живого значения. Это нужно для повторного применения настроек при reload без отдельного патчера.
- Состав (минимум): подписка на события («начало дня», «звезда обработана», «открыт CountBox»),
  регистрация скрипт-функции с проверкой коллизии имён (в т.ч. с Xeno), запрос «кто владеет
  адресом X», регистрация хука через реестр.
- Выпускается как `0.x`; `1.0` фиксируется после пилота и миграции `NextDay`.
- Наши собственные юниты используют то же API, что и сторонние.
- Единый префикс `Sol*` для имён платформы и модов; `Gal*` сохраняется там, где означает игровую галактику. Ключи настроек — `DLLSettings.*` и тематические блоки Lang.
  Чужие пространства имён не трогаем.
- Core маленький, без игровой логики. При любой ошибке — режим «ничего не ставим» (ваниль).

## 7. Конфигурация

- Установка хуков — в `Initialize`, до загрузки Lang. Политика конфликтов — ini рядом с DLL.
- Значения фич — рантайм из Lang `DLLSettings.*`, кэш по указателю корня (`BLK_PP`), корень = nil → ваниль.
- Миграция ключей по `dll_settings_gating_design` (GalaxyMapZoom*, DominatorPlanetLanding,
  StartSimulation*, `NextDayEngine.ini`). `Constellations.*` остаются как контент.

## 7a. Поведение по умолчанию и фазы установки **[П]**

**С подключённым SolUtilities игра работает как ваниль.** SolUtilities только добавляет
возможности и ВСЕ новые нативные скрипт-функции. Возможности включаются Lang-ключами
`DLLSettings.*` и прочими настройками. Остальные моды раздела Galaxy **не содержат DLL**
и пользуются тем, что даёт SolUtilities (Dependence=SolUtilities).

Следствия:
- Публичный контракт для авторов модов = схема ключей `DLLSettings.*` + список скрипт-функций.
  Требует документации и версионирования, ломать нельзя.
- Все скрипт-функции существуют всегда; функция выключенной возможности безопасна (no-op / код
  «выключено»). Регистрация с проверкой коллизии имён (в т.ч. с Xeno).
- Умолчания всех ключей возможностей = выключено.
- **Баг-фиксы (null-guard, div/0 и т.п.) — такие же ключи [П]** (`DLLSettings.Fixes.*`),
  умолчание в коде = выключено. Включает их Lang самого SolUtilities (он ставит флаги в 1).
  Исключений из правила нет: **без включённых флагов в Lang игра работает как чистая ваниль.**
  Фикс должен менять поведение только там, где ваниль падает или считает неверно.

**Установка [П]:** обычно хуки ставятся один раз в `Initialize`; при выключенной
возможности хук ПРОПУСКАЕТ вызов на оригинал (pass-through, поведение побайтно ванильное).
Значения ключей читаются в рантайме (Lang к `Initialize` не загружен): кэш по указателю корня
Lang, корень = nil → всё выключено. Скрипт-функции регистрируются в `Initialize` (до
`Game_InitScripts`). Хуки фазы `Initialize` ставятся до старта игры в одном потоке.
Хук `ScriptOpt.LinkLookup` подключается через SolHook при первом
`LinkAll` в режиме 1 или 2. До этого внутренний вызов `GetVarNE` остаётся штатным.
После установки режим 0 переводит обработчик в сквозной режим.

`SolGenAbort` ставит запрос на возврат в меню. Вступление закрывается на стадии 8.
Штатный `TfIntroduction.OnClose` дожидается потока, а `TfMainForm.OnOpen`
освобождает галактику. Указатель на галактику остаётся опубликованным до входа
в меню, поэтому штатный деструктор получает созданные объекты.

**Xeno-моды несовместимы с SolUtilities [П]:** хуки SolUtilities занимают адреса всегда,
поэтому Xeno-плагины, хукающие те же адреса, с ним не работают. Это решается на уровне модов
(`Conflict` в `ModuleInfo`), а не на уровне хуков. Остаётся подсистема обнаружения чужого хука
как защита от двойной установки (раздел 5) и совместимость с глобальным Xeno (`XenoStable`,
загрузчик).

## 8. Известные проблемы текущего кода (чего избегаем)

- Монолит `GalaxyGrowth.pas` (5380 строк, ~35 хуков), в нём не относящиеся к галактике вещи.
- Копии патч-примитивов, логгера, структур хоста в 5–7 `.lpr`; ~60 вызовов `VirtualProtect`.
- Две независимые `kr_addrs` (171 и 509 адресов, 24 общих VA); сырые `$00xxxxxx` в
  `CountKeypad`, `SpaceZoom`, `GalaxyGrowth`; ожидаемые байты вписаны в код.
- `NextDayEngine`: порты + 10 оптимизаций (один шаблон off/fast/verify ×10) + диагностика в одном `.lpr`;
  `Initialize` учитывает 8 из 20 флагов `ok`; инструментация `SCov` (213 точек) внутри исходника;
  `star_nextday_part1.inc` включается дважды ради варианта.
- Устаревшие шапки (ini, «pure library», `planet_pilot_fpc`); `README` не отражает деплой.
- Мусор в `src\`: `_bak*`, `.o`, `.exe`, `.bak`.

## 9. Миграция на новый билд (процедура; отработана 2026-10-14, август O- → октябрь O+)

Конвейер и скрипты — `core\tools\migrate\README.md`. Коротко: карта «старый ea → новый ea» (аннотации `@addr` декомпа как ground truth, затем хэш тела,
граф вызовов, выравнивание инструкций) → разметка новой IDB → `symbols.src` нового билда → `gen_gsym.py` → `check_build.ps1`.
Что показал первый прогон на смене компилятора: адреса и порядок функций не важны (переносим по идентичности); 55 из 101 установок хуков не
проходили проверку байтов, потому что в них были зашиты байты пролога и смещения переходов — после перевода на `SolHookEntryAuto/SiteAuto`
(§4) от билда остаются только «факты кадра/регистра» трамплинов, закреплённые масками. Смещения полей структур и значения констант не изменились.
Ограничение: сигнатуры переживают перемешивание адресов; изменение самих функций (правки логики) требует пересмотра соответствующих
транскрибированных портов (`nextday\*`) — их отпечатки `body` перестанут разрешаться и быстрые пути выключатся сами (fail-closed).

## 10. План работ (по порядку)

0. Разбор оставшихся Xeno-DLL (EquipmentInflation, XenoStable, HangarPaging) — по необходимости
   перед реестром конфликтов, не блокирует `core`.
1. Проба: пустой `SolHook` + проверка, как загрузчик Xeno ищет DLL и как работает порядок.
2. `xeno_api.pas` (один Pascal-перевод `xeno_plugin_api.h`), логгер, конфиг, патчер.
3. Резолвер + генератор таблицы `SolSymbols` под текущий билд (сверка со старыми адресами).
4. Пилот: `ui_countbox` + `ui_spacezoom` на новом `SolHook`.
5. Разрез `GalaxyGrowth` на юниты-сущности; перенос `GalaxyGen`.
6. `NextDay` + `Perf` (шаблон оптимизации off/fast/verify — один раз).
7. Диагностика на новый каркас; уборка `src\`; обновление шапок и `README`.

## 10a. Результаты пробной сборки (2026-10-04, проверено в игре)

Лог: `DLL\core\probe\solprobe_result_20261004.log`; `XenoNative.log` за сессию 20261004-200633.

- **Две фазы загрузчика.** Сначала ВСЕ DLL модуля загружаются (`LoadLibrary` + `Query`,
  `plugin_prepare=ready`), потом вызывается `Initialize` по очереди. К моменту `Initialize`
  любого плагина все соседние DLL уже в процессе: `GetModuleHandle` и `GetProcAddress` на
  соседа работают.
- **Порядок `Initialize` внутри одного мода** — ординальный (регистрозависимый ASCII) порядок
  имён файлов: `SolEngine…` → `SolHook…` → `GalaxyGen` → `NextDayEngine` (заглавные раньше
  строчных). `Priority`/`Dependence` — поля `ModuleInfo` мода и между плагинами одного мода
  не работают.
- **Следствие:** `SolEngine` (по имени) инициализируется РАНЬШЕ `SolHook`; `SolHook_ProbeState`
  в этот момент = 0. Опираться на порядок имён нельзя. Решение: `SolHook` экспортирует
  идемпотентный `SolHook_EnsureInit(host)`; и собственный `Initialize` `SolHook`, и
  `Initialize` каждого потребителя зовут его первым делом. Порядок тогда не важен.
- `LoadLibrary` по полному пути из `host->pluginRoot` возвращает тот же экземпляр модуля,
  что и загрузчик (разных копий нет); `Initialize` вызывается ровно один раз.
- `host.size = 44` (полная структура V1, включая `configGet*`). `pluginRoot` =
  `…\SolUtilities\Native`, `configPath` = `…\Native\<Имя>.XenoPlugin.ini` (даже если файла нет).
- `host->log` пишет в `XenoNative.log` строкой `plugin[<id>] <msg>`.
- Глобальный `ShipListsDiag` всё ещё грузится из `XenoNative\Plugins\` (не перенесён).

## 10b. Состояние реализации (2026-10-04)

Готово и проверено selftest-ом на синтетическом коде (`build.ps1 -Test`, 23/23):
`xeno_api.pas`, `gh_types.pas`, `gh_core.pas`, `SolHook.lpr`, `gh_client.pas`.
- Три примитива: PTR, CALLSITE, DETOUR (E9 + трамплин).
- Обнаружение чужого хука: E9/FF25 на входе, цель call/указателя вне exe → `GH_E_FOREIGN`
  с именем модуля; иначе `GH_E_MISMATCH`. Пока только политика `Yield`.
- Реестр на 512 записей, `SolHook.log` в корне игры, итог в `XenoNative.log`.
- В игру `SolHook` ещё не задеплоен, потребителей нет.

**Резолвер символов (`gh_symbols.pas`) готов и проверен на настоящем exe:**
- Таблица `tables\SolSymbols.<TDS>.gsym` (текст, формат в шапке `gh_symbols.pas`), виды записей
  `func`/`abs`/`call`/`vmt`/`vslot`. Лежит рядом с `SolHook.XenoPlugin.dll`.
- Порядок: адрес-подсказка из таблицы проверяется по сигнатуре (быстрый путь) → иначе скан
  исполняемых секций, **ровно одно совпадение** → сверка с `expect` (только для своего билда).
- VMT Delphi ищется по имени класса (`vmtClassName` + `vmtSelfPtr`), без сигнатур.
- Другой билд: по умолчанию ничего не резолвится (ваниль); `SolHook.XenoPlugin.ini`
  `[Symbols] AllowOtherBuild=1` — режим миграции (скан + отчёт «MOVED from»), `Report=1` — полный отчёт в лог.
- API: `Resolve(name)`, `BuildExact()`.
- Инструмент `out\gsym_check.exe <exe> <table> [allow]` проверяет таблицу против exe на диске, без игры.
- Проверено: 13/13 символов на текущем билде (хинт и чистый скан, 75 мс на скан); на старом билде
  (`Rangers_old.exe`, TDS 6A4E23A9) в режиме миграции 13/13, сдвиги до 0x8F000; адрес
  `GenerateConstellationsAndStars` на старом билде совпал с записанным в памяти (0x850D00).

**Генератор таблицы (2026-10-04) готов и проверен:**
- Вход — `tables\symbols.src` (`вид|имя|адрес|extra|заметка`), единый список имён и адресов.
  Первичное наполнение сделал `tools\kr_addrs_to_src.py` из обоих `kr_addrs.pas`: 715 символов
  (512 функций, 126 глобалов, 60 адресов в коде, 3 VMT, 11 слотов, 3 алиаса). Дальше список
  ведётся вручную; игра его не читает.
- `tools\gen_gsym.py` запускается внутри IDA (`py_exec_file`), читает `symbols.src` и пишет
  `SolSymbols.<TDS>.gsym` + `.report.txt`. Возобновляемый (кэш `gen_cache.json`, бюджет 35 с на вызов;
  фактически хватило одного вызова, ~1 мин).
- Сигнатура растёт по инструкциям до единственного совпадения в исполняемых секциях **файла**
  (не IDB: в базе нет заголовка PE, TDS и секции берутся из `Rangers.exe`; перед работой
  сверяются байты IDB и файла, расхождений 0). Затираются rel32, абсолютные адреса, disp32 и
  imm32-указатели на образ.
- Виды записей: `func`, `call` (функция найдена как цель уникального вызова), `abs` (глобал
  читается из кода, который на него ссылается), `vmt` (по имени класса), `vslot`, `vfunc`
  (виртуальный метод = указатель в слоте VMT), `alias` (база + смещение).
- Запасные пути для неоднозначных: буквальные смещения → слот VMT → уникальный call → для адресов
  внутри функции alias на символ функции.
- **Результат:** 712 из 715 сгенерировано, все 3 неудачи — адреса строковых литералов
  `D_SWeaponStar/Shock/Kamikaze` (соседние участки кода идентичны). Правильное решение на стороне
  потребителя: не зависеть от строк движка, а сравнивать со своими литералами.
- **Проверка на настоящих exe** (`gsym_check`): текущий билд 722/722 и с подсказками, и **чистым
  сканом без подсказок** (1,7 с); старый билд `Rangers_old.exe` (TDS 6A4E23A9) в режиме
  миграции 721/722 (643 сдвинулись, не найден `F_NormalShipSelectSituationalMessage`).
  Что на старом билде найдено ЕДИНСТВЕННЫМ совпадением, но независимо сверено только выборочно
  (`GenerateConstellationsAndStars` = 0x850D00 совпал с записью в памяти).
- Процедура миграции теперь: `gsym_check <новый exe> <старая таблица> allow` → список «найдено /
  сдвинулось / не найдено»; для новой IDB — обновить адреса в `symbols.src` из этого отчёта и снова
  прогнать `gen_gsym.py`.

**Пилот CountKeypad (2026-10-04) — сделан, в игре не проверен:**
- Новая DLL `DLL\engine\` (`SolEngine`), юнит `entity\ui_countbox.pas` — перенос `CountKeypad.pas` на
  SolHook + таблицу символов, общий слой `engine\sol_engine.pas` (API, лог, `GeSym` по имени).
  В исходнике нет ни одного адреса игры; слоты VMT патчатся через реестр SolHook; оригиналы берутся
  из `original`, который вернул SolHook. Активация по содержимому формы (объект `Key0`), как и раньше.
- Урок: адреса `CountKeypad` были вписаны в сам `.pas` и в `kr_addrs` не попадали; их пришлось
  добавить в `symbols.src` вручную (раздел «added by hand»). `kr_addrs_to_src.py` теперь не
  перезаписывает существующий `symbols.src` без `--force`.
- Интеграционный тест `DLL\engine\build.ps1 -Test`: копия настоящего образа `Rangers.exe` кладётся
  по `0x400000` в тестовый процесс, загружается SolEngine (раньше SolHook, как у загрузчика),
  проверяется перенаправление обоих слотов `TfCount2` — 9/9. Нашёл реальную ошибку (имена в таблице).
- `CountKeypad` убран из `GalaxyGen` (его нельзя ставить дважды). Задеплоено в
  `Mods\Solar\SolUtilities\Native\`: `SolHook`, `SolEngine`, `SolSymbols.6A7AFC5C.gsym`, новая
  `GalaxyGen`; бэкап прежних — `backups\galengine_pilot_pre_20261004`.

**Переименование (2026-10-04):** `GalaxyGen` → `SolLegacy` (плагин, DLL, `SolLegacy.lpr`; экспорты и
лог `galaxy_gen.log` сохранены, папка `src\galaxy_gen\` пока прежняя). Это временная DLL «всё, что ещё
не перенесено в SolEngine»; сущности (включая `NextDay`) уходят из неё по одной, пустую удалить.
Capability генератора (бит 0) пока заявляет она, переедет вместе с генератором.

**Сущность 2: ui_spacezoom (2026-10-04) — сделана и задеплоена, в игре не проверена.**
- Перенос `SpaceZoom.pas` (830 строк, 28 сырых адресов): все адреса теперь по именам из таблицы
  (45 новых символов в `symbols.src`: `TfStarMap.*`, `TPanelGI.*` + слоты, `Gfx.*`, `Par.*`,
  `Cfg.LangRootCell`); все патчи через реестр SolHook; ассемблерные обёртки call-сайтов прыгают
  через переменные (раньше — через константные адреса).
- Поведение сохранено: при старте патчатся два слота `TfStarMap`; остальное (11 слотов общего VMT
  `TPanelGI`, детур `IsMapPointBlocked`, два call-сайта или таблица методов D3D) — на первом кадре и
  только при Lang `SpaceZoom.Enable=1` (Lang при `Initialize` не загружен, D3D-устройства ещё нет).
- Новый общий модуль `engine\sol_lang.pas` (чтение Lang-ключей по цепочке движка через символы).
- Интеграционный тест расширен до 33 проверок: слоты при старте, затем шаг первого кадра через
  тестовый экспорт `SolEngine_Test_SpaceZoomInstallRest` (только в тестовой сборке, `-dGE_TESTHOOKS`).
  Проверен режим software; режим hardware (таблица D3D) без устройства не проверяется.
- `SpaceZoom` убран из `SolLegacy`; бэкап прежних DLL — `backups\galengine_spacezoom_pre_20261004`.

**Сущности 3..: семейство ГЕНЕРАТОРА (2026-10-04) — перенесено в SolEngine и задеплоено, в игре не проверено.**
Раньше «генератор» был перемешан: порт ванили держал внутри вызов быстрого генератора, оркестратор
рукавов и порт жили в одном `.lpr`, настраиваемая галактика сидела в `GalaxyGrowth`, состояние прогресса
было общими глобалами. Теперь каждая часть — отдельная сущность, и друг о друге они не знают:

| Юнит | Роль | Знает о |
|---|---|---|
| `generator.pas` | единственный хук на `TGalaxy.GenerateConstellationsAndStars` (SolHook DETOUR), «ванильный» гейт по Lang-ключам, **выбор провайдера** на каждый рукав | arms, оба провайдера |
| `galaxy_arms.pas` | сколько рукавов, зазор, генерация лишних рукавов в начале координат, перенос и слияние | только тип провайдера и `galaxy_custom` (число секторов) |
 | `galaxy_custom.pas` | редактируемые числа (звёзды/сектора/размер/пропорции), сид следующей генерации, файлы `galaxy_custom*.cfg`, скрипт-функции `SolCgGet/Step/Restore/SeedGet/SeedSet` | не знает, как генерируется |
| `gen_classic.pas` | провайдер: порт ванильного алгоритма (Extended, порядок RNG), без быстрого режима внутри | только общий слой |
| `gen_fast.pas` + `gen_layout_sim.pas` | провайдер: быстрая раскладка (Вороной), чистый Pascal-ядро с тест-стендом | только общий слой |
| `gen_common.pas`, `gen_syms.pas`, `gen_progress.pas` | общий слой: обёртки вызовов движка, адреса по именам из таблицы, запись прогресса | — |
| `engine\script_fns.pas` | **единый реестр нативных скрипт-функций**: единственный владелец хука `MB_about_Scripts` | — |

 `SolCgSeedGet()` возвращает десятичную строку с сидом следующей генерации; при первом вызове создаёт случайное значение 100000..2147483647. `SolCgSeedSet(text)` принимает десятичную строку 0..2147483647 и возвращает действующий сид; пустое или неверное значение оставляет прежний. Оба билтина предназначены для поля `Edit` в `SolCustomGalaxy`. При запуске новой игры выбранный сид записывается в `TGalaxy.GenerationSeed` и `RandomState` до генерации; без открытия вкладки остаётся штатный случайный сид игры. Значение не сохраняется между партиями.

Размер галактики задаётся при генерации. FullHD подгоняет пропорции обычной новой галактики, а в CustomGalaxy подгонка зависит от «Сохранять пропорции» отдельно для основного и дополнительных рукавов. После загрузки существующего мира событие `Galaxy.Loaded` из хука `TGalaxy.LoadFromBuffer` восстанавливает размеры до конфигурационных `OnLoad`. Перезагрузка Lang с открытой партией повторяет восстановление, поскольку штатная инициализация обновляет глобальные размеры из настроек.

Размеры читаются из сохранённых контуров секторов, включая резервные контуры скрытых секторов. При положительном зазоре контуры позволяют определить размеры каждого рукава. Для неоднозначных контуров сохраняются прежний расчёт и локальные записи размеров. Галактокарта вписывает существующую геометрию в фактические размеры поля с равномерным масштабом. Смена FullHD влияет на расположение полос при вписывании.

- Перенос механический: код порта, оркестратора и `Cg*` взят из старых файлов скриптом построчно; изменено
  только то, что нужно для новой схемы (адреса — переменные из таблицы с теми же именами, ассемблерные
  вставки с адресом прыгают через `dword ptr [var]`, прогресс — запись `GP`, лог — через SolHook).
- Хук на генератор теперь ставит SolHook: 9-байтный пролог читается живьём после проверки формы
  (`55 8B EC 81 C4`), оригинал — трамплин SolHook. Отпечаток билда по заголовку PE заменён билд-гейтом
  таблицы символов.
- **Capability генератора (бит 0) теперь заявляет SolEngine**, `SolLegacy` не заявляет ничего.
- `GalaxyGrowth.pas` похудел 5380 → 5012 строк, `SolLegacy.lpr` 1471 → 226, код `SolLegacy` вдвое меньше.
- Швы SolEngine ↔ SolLegacy (временные, пока не уйдёт simstart/intro): экспорты `SolEngine_GetGenProgress`
  (запись прогресса для подписи на экране интро), `SolEngine_CgApplyAtGenStart` (зовётся хуком старта
  новой игры), `SolEngine_AddScriptRegistrar` (в него `SolLegacy` добавляет свой реестр функций).
  Безопасны до `Initialize`; если SolEngine нет — швы инертны.
- Проверено без игры: интеграционный тест на образе настоящего `Rangers.exe` (+ загрузка `SolLegacy`):
  хук генератора, хук реестра, заявка capability, все хуки `SolLegacy` по-прежнему встают; тест-стенд
  раскладки (100 % успеха на 20/29/82/120 секторах). Сам алгоритм порта без движка исполнить нельзя.
- Лог генератора теперь в `SolHook.log` (префикс `gen …`), а не в `galaxy_gen.log`.
- Дублирование `gen_fast` ↔ `gen_common` убрано (сделано позже тем же днём): 15 копий вспомогательных
  функций, `RND/IDist` и поля-аксессоры заменены общими (−112 строк); у `gen_fast` остались только три
  вызова движка, нужных ему одному (`SetOutline`, `AddNeighbor`, `CreateTriangle`).
- Расстановка звёзд в `gen_fast` остаётся копией классической — **намеренно не выносится в общее**
  (решение пользователя: будет переделана отдельно).

**Прогресс новой игры (2026-10-04) — отдельные сущности, швы с SolLegacy убраны; в игре не проверено.**
Вывод прогресса вынесен из `GalaxyGrowth` (там он был перемешан с симстартом и стадиями потока):

| Юнит | Роль |
|---|---|
| `engine\progress_text.pas` | **только текст прогресса генерации**: шаблоны фаз (Lang `GalProgress.*`, английские умолчания), подстановка `%1..%5`; про экран не знает |
| `entity\ng_stage.pas` | поток новой игры: хуки «начало потока» / «сброс», чтение стадии со стека потока (строка стадии), **событие «старт потока»** (на него подписан `galaxy_custom`) |
| `entity\simstart.pas` | длина settle-цикла (`StartSimulationTurns`), состояние счётчика (`SimActive/SimCur/SimTotal`), 3 хука |
| `entity\intro_progress.pas` | **вывод на экран**: метка `SimTurns` показывает только ход симуляции при `DLLSettings.Galaxy.SimCounter=1`; отсутствие ключа/0 скрывает счётчик. Хук `RevealTick` обновляет текст; положение задаётся в Main. Журнал `SimLog*` и `SimProgress` включается независимо через `DLLSettings.Console.Journal` (колесо — `DLLSettings.Console.Wheel`). В SolUtilities: счётчик включён, журнал и колесо выключены. |

- Хуки — SolHook (детур с трамплином вместо вручную скопированных инструкций; прыжки по `push addr; ret`
  с константными адресами возврата ушли). Операнд границы цикла пишется напрямую, но только если там
  ванильные 301 или наше прошлое значение.
- Убраны временные швы: `SolEngine_GetGenProgress` и `SolEngine_CgApplyAtGenStart` (теперь подписка на
  событие `ng_stage`). Остался один шов: `SolEngine_AddScriptRegistrar` для скрипт-функций `SolLegacy`.
- `GalaxyGrowth.pas`: 5380 → 4589 строк.
- Проверено без игры: интеграционный тест на образе настоящего `Rangers.exe` — все 7 новых хуков встают,
  операнд цикла = 301, швы убраны, `SolLegacy` по-прежнему ставит все свои хуки.

**Карта галактики (2026-10-04) — перенесена в SolEngine и задеплоена, в игре не проверена.**
Хаб `ApplyFix` в `GalaxyGrowth` раньше сам вызывал подпись кластера, цвета, инициализацию зума и лупы и
вычислял окно с зумом внутри. Теперь хаб ничего не знает о соседях, а они подключаются к нему:

| Юнит | Роль |
|---|---|
| `entity\map_view.pas` | **хаб вида**: letterbox (равномерный масштаб, центрирование, сдвиг на кластер), защита от деления на 0 в пустой системе, цвета рас (`Race.Color.*`); точки подключения `MapView_AddFrameHandler` (покадровые обработчики) и `MapView_Modifier` (модификатор окна); общий флаг `MapRefreshing` и мгновенное обновление формы |
| `entity\map_labels.pas` | имена звёзд по кластерам (два `Block_Get` в `TStar_InitProperties`), метка кластера |
| `entity\map_clusters.pas` | скрипт-функции `StarMapSwitchGalaxy`, `StarMapGetPlayerCluster`, `StarMapGetObjectCluster` |
| `entity\map_zoom.pas` | зум и панорама (колесо, стрелки, край экрана, `C`, `Home`), кроп фонов, обрезка линий, сохранение цели прыжка; ставит хуки только при `DLLSettings.Galaxy.MapZoom=1` на первом кадре |
| `entity\map_loupe.pas` | лупа (`DLLSettings.Galaxy.MapLoupe=1`), независима от зума |
| `engine\cluster_view.pas`, `engine\arms_config.pas` | какой кластер смотрим / к какому относится объект; число рукавов и зазор (кэш по корню Lang) |
| `engine\gg_types.pas`, `gg_calls.pas`, `gg_syms.pas` | теневые классы объектов движка, обёртки вызовов, адреса по именам (генерируется) |

**Добавленные рукава (2026-11-14).** `Constellations.AddedArms` содержит именованные дочерние блоки, например `Eltan`. Каждый блок добавляет один рукав; `Name` задаёт подпись карты, `GalaxyCountStars` и `GalaxyCountConstellations` задают его размеры (0 или отсутствие ключа наследует размеры исходного рукава). Дочерние имена сортируются по Unicode, поэтому порядок слияния Lang разных модов не влияет на номер рукава. Исходный рукав продолжает читать прежние глобальные настройки. Если `AddedArms` отсутствует, действует старый `GalaxyArmCount`.

Нативные скриптовые функции `StarMapGetArmIndex(id: string): int` и `StarMapGetArmId(index: int): string` переводят текстовый ID в текущий номер кластера и обратно. Для неизвестного ID возвращается `-1`, для неверного номера — пустая строка. Моды должны проверять индекс перед заселением рукава. Раздача стартовых систем доминаторам очищается только в добавленных рукавах перед созданием гарнизонов; при одном рукаве не выполняется.

- Перенос механический (нарезка кода по маркерам, правка только нужного): `ApplyFix` больше не знает про
  зум — вместо `if gZoomMode = 1 then GgZoomApply` стоит `if Assigned(MapView_Modifier)`; запуск «по первому
  кадру» стал покадровыми обработчиками.
- Мёртвый код **не перенесён**: `ConfigJumpHook` в старом коде был объявлен, но нигде не устанавливался (зум
  вызывает восстановление цели прыжка напрямую).
- Хуки — SolHook: детур (9 смещённых байт) на шаг трансформации рендера, call-site на делитель, два на
  `Block_Get`, для зума/лупы три call-site + два слота VMT `TfGalaxy2`.
- Добавлены в `sol_lang` чтение `Main`-конфига и RGB, `LangRoot`; в `script_fns` — `SvGetFlt`.
- `GalaxyGrowth.pas`: 4589 → 3363 строк, `SolLegacy` ещё меньше (код ~50 КБ).
- Проверено без игры: интеграционный тест на образе настоящего `Rangers.exe` — все хуки карты встают,
  шаги зума и лупы (через тестовые экспорты) патчат слоты и call-сайты как нужно, `SolLegacy` по-прежнему
  ставит все свои хуки. Алгоритмы зума/лупы без движка не исполнить.
- Осталось дублирование: `gg_types` (карта) и `gen_common` (генератор) содержат совпадающие по именам
  аксессоры — слить, когда уйдут рост/фракции.

**Изоляция и скрытие (2026-10-04) — перенесены в SolEngine и задеплоены, в игре не проверены.**

| Юнит | Роль |
|---|---|
| `entity\isolation.pas` | запрет гиперпрыжков в/из звезды или сектора (`IsolateSector`, `IsolateStar`); два хука на входы `TShip.OrderJump` и построения траектории; после запрета корабль получает локальный облёт, чтобы ИИ не выбирал ту же звезду каждый день |
| `entity\map_hide.pas` | скрытие сектора/звезды на карте (`HideSector`, `HideStar`): три хука рендера + перестройка геометрии (соседи растут в освободившееся место, линия скрытой звезды исчезает) |
| `engine\ptr_sets.pas`, `gg_resolve.pas`, `galaxy_geometry.pas` | наборы указателей, разрешение значения «сектор/звезда» из скрипта, перенос и перестройка Вороного кластера |

- Хуки скрытия сектора — SolHook-детуры (7 смещённых байт без относительных операндов) со вторым адресом
  продолжения для скрытого случая (новые символы `HIDE_SECTOR_BODY_SKIP`, `HIDE_SECTOR_NAME_SKIP`).
- **Хук скрытия звезды переделан**: старый заменял 8 байт, среди которых вызов с относительным адресом
  (трамплин его бы испортил). Теперь заменяется только цель самого вызова (`HIDE_STAR_CALL`), а предыдущая
  инструкция остаётся родной; поведение то же (скрытая звезда отвечает «не видна», остальные — в
  исходную функцию).
- Общие помощники геометрии остались и в `GalaxyGrowth` (создание сектора ими пользуется): временное
  дублирование, уйдёт вместе с `CreateSector`.
- Добавлено в `script_fns`: `SvSetInt`. В `gg_syms` и `gg_calls` — недостающие адреса и обёртки.
- `GalaxyGrowth.pas`: 3358 → 2952 строки.
- Проверено без игры: интеграционный тест на образе настоящего `Rangers.exe` (5 новых хуков, остальное как раньше).

Не сделано: события и регистрация скрипт-функций в API, политики `Ours`/`Chain`, автоматическая
выгрузка нового `symbols.src` из отчёта миграции (сейчас вручную), сверка найденного на старом
билде со старой IDB.

## 11. Открытые вопросы

- Остаётся ли политика конфликтов настраиваемой (`Yield`/`Ours`/`Chain`/`Off`), или достаточно
  «обнаружить чужой хук → не ставить → лог» + `Conflict` в `ModuleInfo`? (рекомендация — второе)- `SolSymbols`: файл данных или DLL? (рекомендация — файл)
- Нужен ли разбор трёх оставшихся Xeno-DLL до пилота или после?
- Какие capability-биты закрепляем за собой, если вообще?
- ~~Где `SolHook` берёт `Priority`~~ — закрыто пробой (раздел 10a): порядка между плагинами
  одного мода нет, используем идемпотентный `SolHook_EnsureInit`.

| `entitydit_sectors.pas` | CreateSector/SetSectorName + кастомные имена секторов (детур Galaxy_SectorToString_new); `edit_stars.pas` — CreateStar; `edit_planets.pas` — DeletePlanet |

### SolLegacy удалён (2026-10-04)

Последние сущности перенесены в SolEngine, `SolLegacy` и шов `SolEngine_AddScriptRegistrar` удалены; в игре не проверено.

| Юнит | Что делает | Хуки / скрипт-функции |
|---|---|---|
| `entity\endgame.pas` | эндгейм-звезда = последняя звезда кластера 0 | 2 хука нейминга (тег, звезда) |
| `entity\empty_galaxy.pas` | дальние кластеры пусты и нейтральны | CountOwners, PercentOwners, InitProps (callsite), станции |
| `entity\equip_fix.pas` | защита от nil-источника | LootDrop, RaidGroup |
| `entity\chameleon.pas` | хамелеон NPC | предикат @5EF330; `ShipChameleonCurType/Detected`, `IsShipChameleonActive` |
| `entity\factions.pas` | союзы CustomFaction, отношение игрока, флаг боя | ShipAttitude, PlanetAttitude, CustomBattle, TaggedBattle; `CustomFactionClear/Add/Group` |
| `entity\landing.pas` | посадка на планеты доминаторов/по тегу `CanBeLanded` | CanLand, ClickGate, OrderGate; Lang `DLLSettings.Galaxy.DominatorPlanetLanding` |

Правило для хуков, у которых в вытесняемых байтах есть относительный переход: трамплин не используется, хук сам повторяет
вытесненные инструкции и прыгает на адреса из символов (`site+N` либо отдельный символ вида `CANLAND_CLICK_LAND`).
Старые исходники — `backups\native_sources\galaxy_gen_final_20261004`; в `src\galaxy_gen` остался только `kr_addrs.pas` (нужен `kr_addrs_to_src.py`).

### NextDayEngine влит в SolEngine (2026-10-04)

Отдельная DLL `NextDayEngine` удалена; её порты `NextDay` теперь часть SolEngine и ставятся через SolHook (в игре не проверено).
Поведение прежнее: ваниль по умолчанию, порт включается Lang-ключом `DLLSettings.NextDay.*` (0 — оригинал, 1 — порт, 2 — сверка).

| Слой | Юниты |
|---|---|
| адреса | `engine\nd_syms.pas` (~600 имён из таблицы символов, литералов нет) |
| линзы и общие вызовы | `engine\nd_core.pas` (бывший `kr_engine.pas`: классы-«линзы» над объектами движка, шимы, обёртки) |
| инфраструктура | `nd_log`, `nd_obs` (SEH-трассировка), `nd_config` (Lang), `nd_profile` (профиль дня, сэмплер), `nd_dispatch` (диспетчер, таймеры, хуки `Hook_T*`), `nd_hook`, `nd_install` |
| порты по сущностям | `nd_planet`, `nd_star` (+`nd_star_body.inc`, дважды: базовый и `STAR_OPT`), `nd_star_digest`, `nd_galaxy`, `nd_ship`, `nd_normalship`, `nd_pirate`, `nd_ranger`, `nd_transport`, `nd_warrior`, `nd_kling`, `nd_tranclucator`, `nd_ruins`, `nd_player`, `nd_layout` (проверка смещений) |
| ускорения и диагностика | `nd_repel`, `nd_statbonus`, `nd_attack`, `nd_selectbest`, `nd_perf_*`, `nd_diag_*`, `nd_transit` |

Особенности:
- Методы класса нельзя реализовать вне юнита класса, поэтому 15 методов портов (`TPlanet/TGalaxy/TShip/TPlayer.NextDay` и сопутствующие)
  стали class helper'ами в своих юнитах.
- Константы-адреса стали переменными, поэтому `asm`-вставки читают их как `mov reg, ИМЯ`; обращение `[ИМЯ]` разыменовывало бы саму переменную
  (так исправлен вытесненный `mov eax,[88363Ch]` в обходе имён пиратов).
- Резолвер SolHook теперь ищет сигнатуры в закрытой копии образа, снятой при первом подключении: иначе символ функции, чей вход уже
  перехвачен другим юнитом (CountOwners), больше не находился.
- `TEngineList.IndexOf` читает штатный буфер списка, сохраняя первый индекс совпадения. При
  изменённом входе игрового метода поиск передаётся ему. В `AttackStrengthFast` обычное оружие
  без разброса использует уже рассчитанный максимум. Замена включается после проверки тела
  `GetWeaponMinDamage` и целей двух вызовов в нём.
- Исходники прежней DLL: `backups\native_sources\nextday_engine_final_20261004`; в `src\nextday_engine` остался `kr_addrs.pas` и служебные скрипты.

### Ключи багфиксов (2026-10-04)

Правка поведения, отличающегося от ванили (убирает краш или визуальный дефект), по правилу «ваниль по умолчанию» выключена.
Каждая правка — Lang-ключ `DLLSettings.BugFix.<Имя>` (1 — правка включена, 0 — ваниль); `DLLSettings.BugFix.All` задаёт значение
всех неуказанных, отсутствие ключа = 0. Юнит `engine\bugfix.pas`: `BugFixOn(правка)`, значение кэшируется по указателю корня Lang.
Lang самого `SolUtilities` ставит все ключи в 1 («SolUtilities активен = багфиксы включены»); другой Lang может выключить отдельную
правку, а без ключей хуки пропускают оригинал.

| Ключ | Что чинит | Юнит |
|---|---|---|
| `EquipLootNull` | краш `Loot_GenEquipmentDrop`: пустой источник-планета в системе без населённых планет | `equip_fix` |
| `EquipRaidNull` | тот же nil-выбор в `TPlanet_NextDay_PirateRaidGroup` | `equip_fix` |
| `MapEmptySystem` | краш карты: делитель сегмента имени = 0 в системе без владельцев | `map_view` |
| `MapLetterbox` | растянутая карта на не-4:3: равномерный масштаб (включается и без ключа, если нужны зум карты или мультирукав) | `map_view` |
| `PlanetMouseNull` | краш экрана планеты `TfPlanetNO.ResearchMapMouseMove`: движение мыши при `Player.CurrentPlanet = nil` (AV 0x7E872E, чтение 0x13C) | `planet_fix` |

Новая правка: добавить значение в `TBugFix` и имя в `FIX_NAMES`, спросить `BugFixOn` в хуке (хук при выключенной правке выполняет оригинал),
дописать строку в Lang `SolUtilities` и сюда.

### События SolHook (API v2, 2026-10-04)

`TSolHookApi` дополнен в конце (размер и версия в начале, старый клиент работает: `GH_API_V1_SIZE` = 32 байта v1; новый клиент без событий
проверяет `SolHookHasEvents`). Функции: `Subscribe(имя, proc, owner)`, `Unsubscribe(имя, proc)`, `EventId(имя)`, `RaiseEvent(id, a1, a2)`,
`HasSubscribers(id)`; обёртки в `gh_client`: `SolEventSubscribe/Id/Raise/RaiseIfAny`, в SolEngine — `GeOn(имя, proc)`. Реализация — `core\gh_events.pas`.

Правила: событие создаётся по имени при первом обращении (издатель и подписчик могут прийти в любом порядке); до 64 событий по 16 подписчиков,
статические таблицы; обработчик `procedure(arg1, arg2: PtrUInt); cdecl`, вызывается синхронно в потоке издателя, в порядке подписки;
повторная подписка той же процедуры принимается, но не дублируется; исключение из обработчика шина не перехватывает; регистры сохраняет издатель
(в голом `asm`-хуке — `pushad/pushfd`). Издатель на горячем пути зовёт `RaiseIfAny` (при отсутствии подписчиков стоит одну проверку).

| Событие | Когда | arg1 / arg2 | Издатель |
|---|---|---|---|
| `Game.NewGameThread` | поток новой игры начался (до чтения числа звёзд и размера карты) | — | `ng_stage` |
| `Map.Frame` | каждый кадр карты галактики, до расчёта вида | форма карты | `map_view` |
| `Galaxy.DayBegin` | перед `TGalaxy.NextDay` | галактика | `nd_dispatch` |
| `Galaxy.DayEnd` | после `TGalaxy.NextDay` | галактика | `nd_dispatch` |
| `Star.DayEnd` | после `TStar.NextDay` одной звезды | звезда / RecordFilm (0/1) | `nd_dispatch` |

Свои подписчики на этих событиях: `galaxy_custom` (старт потока), `map_labels` / `map_zoom` / `map_loupe` (кадр карты); прежние списки
обработчиков внутри `ng_stage` и `map_view` удалены. События `Galaxy.*`/`Star.DayEnd` публикуются хуками NextDay независимо от того, включён
ли порт (хук стоит всегда). Скрипт-функции через события не регистрируются (остаются реестром `script_fns`).

### Политики конфликтов Yield / Chain / Ours / Off (2026-10-04)

Реализованы в `gh_core.pas`, настраиваются в `SolHook.XenoPlugin.ini` рядом с DLL (в `Native` лежит шаблон с комментариями; без файла всё `Yield`):

```
[Conflicts]
Default=Yield
NextDay=Off                  ; группа = имя хука до первой точки
Landing.CanLand=Ours         ; точное имя хука (имена и итоги — в SolHook.log)
```
Побеждает самая точная запись: точное имя, затем группа, затем `Default`. Политика применяется, когда по адресу уже стоит ЧУЖОЙ хук
(`E9`/`FF25` на входе функции, цель вызова или слота вне exe); неизвестные байты без признаков чужого хука по-прежнему `GH_E_MISMATCH`.

| Режим | PTR / CALLSITE | DETOUR |
|---|---|---|
| `Yield` | пропуск, `GH_E_FOREIGN` | пропуск, `GH_E_FOREIGN` |
| `Chain` | пишем свой адрес, `original` = чужая цель | пишем `E9` на входе (только 5 байт: чужой хук мог вернуться внутрь байтов за ними), `original` = копия чужого перехода; цепочка: наш → чужой → его трамплин → ваниль |
| `Ours` | пишем свой адрес, `original` = ванильная цель (`expected`) | обычный детур поверх чужого, `original` = ванильный трамплин; чужой хук мёртв |
| `Off` | `GH_E_DISABLED`, ничего не пишем (работает и без чужого хука) | то же |

`Chain` возможен только для хука, который зовёт `original`. Договорённость API: **`original = nil` означает «замена оригинал не зовёт»**; для такого хука
`Chain` превращается в `Yield` (в логе так и написано), иначе чужой хук молча умер бы. Все хуки SolEngine, которые не используют `original`
(`equip_fix`, `chameleon`, `factions`, `landing`, обе точки `empty_galaxy` и `endgame` с жёсткими адресами возврата, хуки `NextDay.*` на call-сайтах и VMT,
`PirateName/AsteroidScan/PlanetPos/EvalEff`), теперь передают `nil`. Хуки с трамплином (`edit_sectors`, карта, `NextDay` быстрые пути `NdDetourEntry` и т. д.)
цепляются. Результат установки остаётся `GH_OK` и для цепочки, и для вытеснения; в `SolHook.log` пометки `CHAINED over …` / `EVICTED …`.
Порядок установки по-прежнему определяет загрузчик Xeno: если чужой хук придёт после нашего, решать будет он.
Проверено синтетическим тестом (`core\selftest\gh_selftest.lpr`, 17 новых проверок: PTR/CALLSITE/DETOUR, группа, `Off`, `Chain` без `original`).

Символы `D_SWeaponStar/Shock/Kamikaze` (литералы строк без уникальной сигнатуры) заданы как `alias` от `D_SWeaponAuraEffect` (смещения `+38/+54/+7C`
в hex, это тот же пул строк); таблица проверена `build.ps1 -Exe` на настоящем exe: 813 символов, 0 не найдено. Смещение алиаса в таблице —
hex; при смене записи в `symbols.src` нужно удалить её ключ из `tables\gen_cache.json` (кэш ключуется по виду|имени|адресу, не по содержимому).


### Раскладка папок SolEngine и чистка (2026-10-04)

`DLL\engine\common` (общий слой), `entity` (по юниту на сущность), `nextday` (порты NextDay), `selftest`. Объединены дубли общего слоя: `gen_syms` слит в
`gg_syms` (две независимые группы разрешения символов остались: `GgSymsResolve` — карта/правка, `GenSymsResolve` — генератор, чтобы отказ одной не
выключал другую), из `gen_common` убраны копии `gg_types`/`gg_calls`, `LiveGalaxy`/`IntToWS`/`GgGetGalaxyCount`/`ZLog`/`FindNamedObj` больше не
дублируются по юнитам. Из таблиц символов SolEngine удалены неиспользуемые имена (`gg_syms`, `nd_syms`). Старые папки `galaxy_gen` и `nextday_engine`
вынесены в `к удалению\src_cleanup_20261004`; адресные таблицы старых проектов для конвертера лежат в `core	ables\legacy`.

Известный остаток: две системы «линз» над структурами движка — компактные смещения `gg_types` (карта, правка галактики, генератор) и полные классы `nd_core`
(порты NextDay). Они независимы и обе сверяются при старте; слияние возможно, но трогает проверенный транскрибированный код и ничего не даёт пользователю.

### Аудит полноты переноса (2026-10-04)

Сверено с прежними проектами: все 20 скрипт-функций (`CreateSector/CreateStar/DeletePlanet/SetSectorName`, `Isolate*`, `Hide*`, `StarMap*`, `SolCg*`, `ShipChameleon*`/`IsShipChameleonActive`,
`CustomFaction*`) зарегистрированы SolEngine; все метки патчей прежнего `GalaxyGrowth` (CANLAND*, CHAMELEON, CNTOWNERS/PCTOWNERS, CUSTOM/TAGGED_BATTLE, ENDGAME_*, INITPROPS_NEUTRAL,
LOOTDROP/RAIDGROUP_NULLGUARD, PLANET/SHIP_ATT, RUINS_CLUSTERGATE, SECTORNAME) и все 20 хуков `NextDayEngine` стоят через SolHook; хуки CountKeypad и SpaceZoom перенесены раньше.
Сознательно не перенесено: реестровая версия хамелеона из C++ (`ShipChameleonApply/Mode/Clear/Reset`) — с 2026-09-25 заменена полевой (`CurType/Detected/IsActive`),
диагностические плагины `owner_trace`, `script_nil_array`, `script_profile`, `ship_lists_diag`, `spriteframelog_fpc` (отдельные инструменты, не часть SolUtilities).
`SolUtilities\ModuleInfo.txt`: `Conflict=XenoBigGalaxy, XenoDomRangers` — только те Xeno-моды, чьи плагины хукают те же адреса (генератор, NextDay, хамелеон);
`XenoEquipmentInflation`/`XenoHangarPaging` не разобраны и в конфликт не внесены.

### Восстановление Коалиции после пиратской победы

`entity/coalition_state.pas` регистрирует `SolCoalitionState(state)` через общий реестр `script_fns` без собственного хука. `state=0` записывает `0` в `CoalitionDefeatedTurn`, `PirateWinTurn`, `PirateWinType` (Коалиция восстановлена); `state=1` записывает текущий ход в первые два поля и `5` в `PirateWinType` (пиратская победа). Результат `1` означает успешную запись, `0` — неверный аргумент или отсутствие объекта галактики. Билтин не меняет системы и планеты; если у Коалиции нет территории, движок может снова признать её разгромленной на следующем ходе. Новости, достижения и задания сохраняют историческое состояние. Источники: `SpaceRangersHD_decomp/source/game/aGalaxy.pas`, `ProcessCoalitionDefeat`; `source/script/aScriptFun.pas`, `SF_CoalitionDefeated`, `SF_PirateWin`. В игре пока не проверено.

## GATE (API v4, 2026-10-14)
`SolHookGate(api,name,owner,site,pattern,decide,regs,alt)` — перехват пары `[инструкции]; jcc` (≥5 байт, без веток до jcc, без esp-операндов).
Колбэк `TSolGateFn(a0,a1,a2): LongInt; cdecl` получает до 3 регистров (`regs`: `'ebx ebp'`, `'base'` = базовый регистр операнда пары, `-` = пропуск)
и возвращает GH_GATE_VANILLA / TAKEN / FALL / ALT (ALT — прыжок на адрес `alt`). VANILLA исполняет исходную пару через релоцированный трамплин.
Вместо рукописного asm: регистр сайта берётся из указания, не из байтов. Проверка офлайн: `tools\reloc_check g<addr>`, hook_audit (вид Gate).
Факты билда (в каком регистре/слоте лежит значение) описаны в `tables\facts.src` и проверяются `tools\verify_facts.py` (IDA); якоря — `tools\anchors.py`.

## Страховки времени выполнения (API v5, 2026-10-14)
Каждый установленный хук проходит через guard-thunk (`inc hits[i]; mov last,i+1; cmp off[i],0; jne vanilla; jmp replacement`).
VEH (только наблюдает) при AV в модуле хука пишет в SolHook.log `FAULT ...` с регистрами и выключает этот хук (ини `[Safety] AutoDisable`,
`Guard`, `DumpEverySec`); счётчики `hits <имя> +N (total M)` — в лог раз в 60 с и при выгрузке, `never hit:` — не сработавшие.
`SolHookHits(api,name)` — программный доступ. Инструменты: `tools\hooks_manifest.py` (единая таблица хуков → engine\HOOKS_MANIFEST.md,
сверка с логом/фактами), `tools\layout_verify.py` (смещения полей движка против `@offset` декомпа; `--gen TShip` — заготовка структуры).

## Один набор DLL на несколько билдов (API v6, 2026-10-14)

Таблица символов `SolSymbols.<TDS>.gsym` выбирается по TDS exe (так было и раньше). Новое: в таблицу каждого билда пишется
секция **фактов** — допущений, на которых написан код хука (регистр/слот кадра, флаг, счётчик), — и **констант**:
* `fact|id|ok|fail|unverified|символ сайта` — генерирует `verify_facts.states` (в IDA этого билда) + `tools\gsym_facts.py`.
  `ok` = абстрактный интерпретатор доказал факт в IDB этого билда, либо `manual`-факт назван в `tables\attest.<TDS>.txt`
  (человек проверил глазами, `site_view.py`). Иначе `fail` / `unverified`.
* `ApiInstall`: если адрес хука равен адресу сайта факта, не `ok` — хук не ставится (статус `GH_E_FACT`, в логе id факта).
  Поэтому на билде, где допущения не подтверждены, хук остаётся ванильным, а не падает на чужом регистре. Правка исходников хуков
  не нужна. `[Symbols] IgnoreFacts=1` в ini отключает проверку (только диагностика).
* `const|имя|значение(hex, возможен -)|заметка` — числовые константы билда: `SolHookConst(api, name, default)` (`GsConst`).
  Пока ни один хук их не читает: кодогенерация трамплинов по константам — следующий шаг, если понадобится реально
  поддерживать август (O-) тем же кодом. Сейчас на августе 10 фактов FAIL + 4 unverified → 11 хуков выключены, остальные ставятся
  по своим сигнатурам/байтам.
Проверка без игры: `ge_integration` на образе `Rangers_old.exe` показал 10–11 пропусков `build-specific fact`; на октябрьском
образе фактами ничего не блокируется (145 хуков).

## Guard transparency (2026-10-31)
GuardThunk preserves incoming EFLAGS and the stack before entering either the replacement or the original trampoline. Diagnostic INC/CMP must be enclosed by PUSHFD/POPFD on both exits. The disabled gate callback returns EAX=0 with MOV, preserving flags too. This does not change the gate callback ABI. Regression: selftest/gh_flags_test.lpr (flags including DF, general registers, ESP, real fault followed by disabled-original path), included in build.ps1 -Test. No game addresses or gameplay rules change.

Повторный пользовательский прогон v2 подтверждён по свежим логам 2026-11-04 21:54–21:55 (проверено после выхода игры): Init=1, Turn=74, ALL PASS=75, FAIL=0; группа lexer-and-floats завершена 75 раз. SE_VERIFY_INSTALLED в 21:54:21; последний полный отчёт 21:55:22: CompareNames=586382, TrimString=370, StringToInt=16484, у всех mismatch=0/error=0. DwordToHex=0 — игрового покрытия нет. SE_VERIFY_MISMATCH/ERROR в SolHook.log отсутствуют. Это подтверждает игровой сценарий v2 и три подключённых помощника; новые токенизатор/дроби/память/CRC остаются проверенными офлайн, поскольку runtime-хуков для них ещё нет. Эта запись заменяет прежнее ожидание ручного прогона v2 выше.
Партия «следующие 50», 2026-11-04 22:00–22:11: добавлены src/se_values.pas (39 методов TVarEC) и src/se_compiler_terms.pas (все 8 методов TCompilerEC, Destroy/CopyFrom TExpressionInstrEC и InitInstr). С прежними 50 — 100 оригинальных процедур. Машинный список точных имён: script_engine/out/values_batch.json; извлечение оригинальных тел/оракулов — tools/prepare_values.py. Обычный build не перегенерирует candidate; --write-port используется только явно при первичной транскрипции. Для candidate IntToStr→WideString преобразование записано явно. Ошибка автоматического переименования текста исключения InitInstr поймана сравнением и исправлена до приёмки.

Граница партии принципиальна: универсальная ячейка пока гибридная, а не законченный автономный TVarEC. 39 перенесённых методов реализованы полностью, но ResetKind и ScriptFloatToString НЕ объявлены перенесёнными и НЕ включены в число 100. Они являются двумя явными внутренними callback-контрактами; при отсутствии привязки зависимый путь выдаёт понятную ошибку, без упрощённого fallback. В игровом plugin привязки этих контрактов и ABI-адаптер для новых методов пока не установлены. Код и массивы — непрозрачные borrowed Pointer, не фиктивные классы VM. Совпадение полей/размера не разрешает передавать игровые managed-объекты между Delphi и FPC. Конструктор/деструктор TVarEC, ConvertToKind, AssignFrom/Assume, владение массивами/функциями, сериализация, ANSI packing и оставшиеся 6 бинарных операций в эту партию не входят.

Офлайн value_oracle извлекается из исходника независимо от проверяемого файла. Обеим сторонам подключён тестовый контракт ResetKind: его логика взята из исходника, а создание ещё не перенесённого объекта кода использует только тестовый TObject lifetime fixture. Это mock зависимости в тесте, не реализация TCodeEC и не часть DLL. Форматирование в тестовом контракте — исходный ScriptFloatToString на FPC RTL; это НЕ доказательство совпадения Delphi FloatToStr. Указанные зависимости не являются предметом differential-приёмки данной партии.

Новая приёмка build.ps1: PASS, ошибок/предупреждений нет. values_test: 54 658 операций, 4 193 703 проверок полей/результатов/исключений; compiler_terms_test: 23 484 201 проверка полей, связей и выбора редукции. Проверены все 11 тегов, смешанные типы, изменение payload/сигнатуры, nil/цепочки ссылок, назначения с alias, переполнение/деление на ноль, NaN/Inf/signed zero, ошибки отсутствующих зависимостей; отдельные ожидаемые результаты фиксируют оригинальные странности SetFunction, reference GetClass/SetClass и signed путь reference SetDword. Для компилятора — пары операторов, 10 000 последовательностей с удалениями, приоритет и левейший выбор; для инструкций все 39 токенов, независимая копия и оригинальное очищение Operands при self-copy. Свежие хвосты heap-отчётов обеих новых программ: 0 unfreed memory blocks. Вся прежняя приёмка, mapped-image проверки четырёх хуков, missing-symbol и tamper тоже PASS; main game не запускалась.

Тестовый мод v3: обычные языковые преобразования значений, арифметика, сравнения, унарные операции, скобки и приоритет; добавлена группа values-and-precedence. Сохранены player/planet/star, граф, Global→GRun, Init+Turn, никаких дополнительных встроенных функций/экспортов. Версия BEGIN SolScriptEngineTest v3 отличает новый сценарий от сохранённого v2. Расширенный сырой RScript-набор в августовском SR-lab: out/rscript/lab_20261104_220911.json, 4/4, smoke 1021 шаг/max713, контроль 450002 совпал. Первый запуск выполнил все assertions, но был fail из-за забытой новой строки в expected output; ожидание исправлено и повторный запуск PASS. Это проверка оригинального августовского языка, не исполнение новой DLL.

Установка v3 штатным pipeline: TMP/ScriptEngineTest_20261104/values_precedence_v3/deployment_manifest.json, 10 стадий, warnings=0, deployed=true; отдельный sr.py verify PASS (values_precedence_v3_verify). Установлен только обновлённый тестовый мод; новые native DLL не развёрнуты. Runtime по-прежнему сравнивает первые четыре функции; игровой прогон v3 ожидает пользователя. Бэкапы: backups/script_engine_values_20261104_220009 и backups/script_testmod_v3_20261104_*; резервные копии игровых данных также сохраняет pipeline.
Уточнение пользователя по приёмке, 2026-11-04: тестовый мод предназначен именно для актуального runtime Rangers.exe от 26.10.2026 (TDS 6ADF851C). Пользователь самостоятельно запускает его в основной игре и делает несколько ходов; агент затем проверяет игровые логи. Августовский SR-lab используется только как дополнительная проверка и не заменяет приёмку на актуальном билде. Следующие версии мода готовить и устанавливать для этого октябрьского runtime, сохраняя обязательные привязки и Init/Turn.

Игровое подключение следующих 50, 2026-11-04 22:20–22:57. Пользователь явно попросил подключить перенесённые реализации к сравнению в актуальной игре. Добавлены src/se_live_base.pas (сырые native views/FPU), se_live_values.pas (изолированные ячейки и ссылки), se_live_compiler.pas (графы и инструкции), se_live_verify.pas (учёт, диспетчер, установка). Generated se_live_names/se_live_wrappers — только ABI-адаптеры; сами перенесённые тела методов не перегенерируются. Production экспортов и скриптовых билтинов не добавлено; тестовые handlers/oracles включаются исключительно в SE_TEST DLL.

Защита игровой границы: оригинал вызывается один раз и остаётся авторитетным. Кандидат выполняется на собственных FPC ячейках, строках и массивах. Native Delphi dynamic-array count читается из data-4, затем содержимое копируется в FPC allocation; общих managed-массивов нет. Алиасы входов и reference chains сохраняются отображением native→shadow; лимиты 512 ячеек/8192 compiler terms. Циклы ссылок отклоняются до кандидата. Неактивный RefValue не разыменовывается, включая stale payload; Double в snapshot и сравнениях неактивных полей копируется как 8 байт, включая signalling NaN. FNSAVE/FRSTOR сохраняют x87 до оригинала и после сравнения; проверены стек, control/status/tag и значения регистров x87, а также ret8 и EBX/ESI/EDI для SetFloat.

Две зависимости 39 методов теперь реально привязаны: оригинальный ResetKind вызывается на отдельной native-format scratch-ячейке (не на FPC managed-объекте); ScriptFloatToString вызывается через EAX=result slot + stack Double, результат копируется и BSTR освобождается штатно. Созданные для кандидата пустые TCodeEC освобождаются оригинальным деструктором. Reset существующего borrowed FunctionValue не имитируется: такой вход пропускается с skipped. Сравнение каждого метода включает возвращённое значение и поля всех затронутых shadow-ячеек; native object pointers сопоставляются с исходными. Кандидат не меняет игровые ячейки. Это ABI-мост для диагностики, а не перенос ResetKind/FloatToString в число 100.

Деструкторы: TCompilerEC.Destroy сравнивает последовательность реально вызванных DeleteUnit с удалениями shadow-графа (effects), а при нефинальном флаге также живое очищенное состояние. TExpressionInstrEC.Destroy проверяется через слот FreeInstance только класса TExpressionInstrEC: observer читает Opcode/OperandCount/Operands уже после тела деструктора, но ДО освобождения памяти. Глобальный аллокатор не перехватывается; освобождённая память не читается. 50 entry hooks + 1 служебный vslot hook принадлежат группе SolScriptEngine50. При выключении, отсутствии символов или fingerprint/fact mismatch — passthrough; настройка прежняя DLLSettings.ScriptEngine.Verify=1, runtime refresh/reload сохранён.

Адреса/ABI подтверждены через MCP IDA и сравнением IDB bytes с реальным Oct26 PE: out/live50_abi.json (50 процедур + 3 зависимости). add_live50_symbols_ida.py использует канонический gen_gsym.py только для SE50 subset, сохраняя прежнюю таблицу. Важный предел core: SIGMAX=96; длинные общие прологи арифметики не решать удлинением сигнатуры. Использованы уникальные внутренние anchors и signed bias к входу (32-bit hex), либо канонические call/vfunc anchors. Добавлены VMT/FreeInstance-slot/оригинал и 51 ABI attestation в общие tables; новые адреса не спрятаны в implementation. Старые таблицы для иных билдов не менялись.

Офлайн-приёмка: DLL/check_build.ps1 PASS (core, таблица, аудит, engine integration/tamper); финальный script_engine/build.ps1 PASS, новых warning/error нет. Для всех 50 входов проверены ваниль до и entry detour после; для FreeInstance slot — до/после отдельно. Исходниковые нативные fixtures проверяют raw BSTR result, Delphi array header, alias/self-copy, scalar reset, native-format ABI, авторитетный результат при mismatch/candidate fault, распространение исключения оригинала без повторного вызова, disabled passthrough, FPU и оба деструктора. Отдельные процессы missing/tamper старой группы и missing50/tamper50 проходят; новая группа не пишет код/slot при отказе. Fixtures не являются игровым прогоном Delphi VM. Вся прежняя differential-приёмка сохранена.

Покрытие после каждого хода: SE_VERIFY_COUNTS SE50.<имя> содержит hits, compared (совпавшие состояния), effects (совпавшие эффекты удаления), observed, nested, skipped, error, mismatch, aborted. Сам по себе hits не доказывает проверку. SE_VERIFY50_COVERAGE суммирует state/effects/unverified для новых 50; дополнительно остаются отчёты первых четырёх функций. Другие 46 процедур из 100 не подключены. Отчёт явно не приравнивает nested/skipped/aborted к совпадениям. Детали mismatch ограничены, оригинальное выполнение сохраняется.

Тестовый мод v4 под 26.10.2026 сохраняет граф/привязки и GRun. В Init/Turn добавлены 3 штатных ExecuteCodeFromString: арифметика, вызов int и newarray/index/free; SF_ExecuteCodeFromString → CompileScriptText действительно создаёт анализатор/код и компилирует строку без кеша. Это позволяет вызвать compiler hooks после первого Map.Frame. Подтверждение языка в дополнительном августовском SR-lab: out/rscript/lab_20261104_224600.json, 4/4, smoke 1038 шагов/max720, контроль 450002 совпал. Первый новый прогон обнаружил ошибку ожидания int('12x3') (123, а не 12); аргумент исправлен на '1x2', повторный прогон PASS. Игровая метка: SE_TEST BEGIN SolScriptEngineTest v4 Init/Turn, новая группа GROUP END runtime-compiler.

Установлено штатным pipeline: TMP/ScriptEngineTest_20261104/live50_v4/deployment_manifest.json (10 стадий, warnings=0, verify PASS) и live50_native_final/deployment_manifest.json для SolUtilities (8 стадий, warnings=0, verify PASS). Оба RU/EN Verify=1 сохранены. Runtime DLL SHA256 E3626CE42B9D1BE3C4BB3E2B1348068C418CC270312FBA678550D7846BC68354; текущий gsym 11F797B136AF43A9FEB809E6E8353AD58B47E0BDA6E50212BDF31B62C815307B. Хеши совпадают с dev; промежуточный native_build superseded финальным native_final. Бэкап исходников/прежней DLL/таблиц: backups/script_verify50_20261104_222014, игровые бэкапы также в pipeline. Основную игру агент не запускал; пользователь перезапускает, садится и делает несколько ходов. Проверять именно v4 marker: сохранённый экземпляр может содержать старый код.

Связь с SolEngine (вопрос пользователя в этой задаче): сохранять существующий runtime реестр script_fns/ScriptFunctionScope и ABI host callback (EAX=array with result cell at 0, EDX=high bound/число аргументов без result, ECX=TCodeEC context). Новые билтины SolEngine должны подхватываться как записи value_host_function; SolScriptEngine не должен держать закрытый switch имён или импортировать приватные units SolEngine. Полный новый dispatcher ещё не перенесён; при его переносе необходим native-value/context bridge. В этом подключении игровой dispatcher/реестр не заменялись.
Работа в процессе, 2026-11-05: пользователь поручил закончить runtime-проверки оставшихся 46 и перенести ещё 50 сразу с ними. Бэкап backups/script_verify150_20261105_051229 (script_engine целиком, core/tables, оба runtime-мода). Новая партия выбрана: 50 EC_Buf методов, исключены 4 redundant write aliases, 2 zlib, DAT cipher, 3 CRC wrappers, 4 file operations. tools/prepare_buffer.py создал src/se_buffer.pas, out/buffer_oracle.pas и out/buffer_batch.json; обычная сборка не перезаписывает candidate. Исходники TBufEC перенесены полностью, TObjectEx заменён TObject по проверенному source: родитель не добавляет полей, Create/Destroy только inherited. Allocator/free/log — явные неперенесённые host contracts. tests/buffer_test.lpr уже PASS: 3 810 015 state/result/allocation/log checks, all 50 methods, -gh; allocator fixture использует process heap с учётом владения и заполнением выросших bytes CD (OOM/cache policy не проверяет). Это пока НЕ подключено к main build/игре.

Для оставшихся 46: scalar4 + token readers5 + analyzer15 + memory14 + CRC8. MCP tools/inspect_live150_ida.py подтвердил 99 адресов/тел текущего PE (46+50+allocator/free/logger3), отчёт out/live150_abi.json. Важный найденный факт: CRC InitCrc32=4 bytes, FinishCrc32/InvertCrc32=3 bytes — entry detour на них запрещён (затрёт соседний вход). Есть 5/5/4 direct CALL xrefs соответственно: для них ставить SolHookCallSite, все остальные >=5 bytes. Чистые tiny CRC следует сравнивать даже при nested guard (без heap/side effects), иначе Invert всегда nested внутри Extend/WriteCorrection и останется без сравнений. Native memory14 cdecl (float writes stack raw 4/8), CRC register; scalar FormatScriptError EAX=Code EDX=Position ECX=WideString result slot. Analyzer AppendText EAX=Self EDX=BSTR ECX=SourceOffset + stack4 NewlineOffset / ret4; остальные regular register.

Создан src/se_live_group.pas (общие counters/report/budget4096 на функцию/ход), ещё никуда не подключён. Следующий шаг — runtime adapters для остальных46 и новых50, symbols/facts/gsym через MCP, интеграционные проверки/мод/деплой. Старый runtime пока остаётся 54 процедуры + v4. Для больших буферов/CRC нужны явные ограниченные snapshots и бюджет bytes, пропуски не считать compared. Новые неинициализированные bytes после realloc нельзя сравнивать как определённый результат: сравнивать header + сохранённые/записанные диапазоны с effects/partial marker. Для NaN GetSingle/GetDouble порт вызывает log contract; в shadow callback надо захватывать ожидаемую запись и сравнивать с наблюдаемым реальным AppendLogLineThreadSafe (не писать предупреждение дважды). Native ANSI strings читать/copy по len data-4, не передавать FPC managed ANSI в Delphi. Для analyzer lifecycle нужны class-specific FreeInstance observers (root и token nodes), аналогично имеющемуся instruction observer. Native analyzer AcquireToken сохраняет старые Prev/Next на detached token; это надо сравнивать, не обнулять. CRC/memory функции самодостаточны и могут реально выполняться на mapped PE в офлайн-тестах; scalar/analyzer/buffer allocator требуют runtime RTL, в mapped тестах использовать исходниковые fixtures. План массива IDs: rest0..3 scalar,4..8 readers,9..23 analyzer,24..37 memory,38..45 CRC; buffers0..49 в buffer_batch.json.
