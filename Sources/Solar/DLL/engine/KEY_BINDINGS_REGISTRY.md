# Реестр клавиш для SolUtilities

## Реализация (2026-11-10)

Исправление сохранения: пользовательские ключи имеют плоское имя `SolKeys_<ID>` в `cfg.txt`. Точка в прежнем имени интерпретировалась при чтении как разделитель пути, хотя при записи была частью имени параметра; из-за этого при загрузке игры привязки возвращались к умолчанию. Существующие 173 параметра в локальном `cfg.txt` перенесены без изменения значений. Подписи и значения в новой вкладке выровнены по левому краю.

Оформление вкладки сверено с исходным `CfgSettings`: кнопка «Управление» повторяет свойства штатных кнопок и располагается на 40 пикселей ниже последней видимой; её положение обновляется при переключении режима настроек. Текст строк использует `Font.2Normal` и цвет 205,205,205. Кнопки выбора привязки используют изображения `Bm.FormCount2.2Add*` и размер 21×21, как кнопка «плюс» в `SolChoosePortraits`. Подпись «Сброс» использует `Font.2Ranger`.

При закрытии `CfgSettings` нативный обработчик скрывает `SolKeysPanel`, возвращает штатное содержимое `PanelSet` и снимает нажатие с кнопки управления. Скрипты перехода между вкладками также синхронизируют нажатие кнопок. Ванильный `OnOpen` выставляет первую кнопку при повторном открытии.

Постраничное переключение удалено: шесть шаблонов содержимого создаются внутри штатного `PanelSet`; для списка используется его единственная полоса прокрутки. При выборе категории нативный обработчик скрывает остальные шаблоны и обновляет диапазон прокрутки. Переключение категорий использует графические кнопки `Bm.FormCount2.2Sub*` и `Bm.FormCount2.2Add*` размером 21×21, как в `SolChoosePortraits`.

Каталог `key_bindings_catalog.tsv` содержит 173 контекстные записи в шести категориях: космос, корабль, планета и станция, аркадный бой, меню, диалоги и интерфейс. Одно действие, доступное в нескольких контекстах, имеет отдельную запись для каждого из них. Конфликтом считается совпадение клавиши и модификаторов **внутри одной категории**; одинаковые сочетания в разных категориях разрешены.

Экран настроек находится в `SolUtilities/CFG/Main.txt`, локализация и значения по умолчанию — в `Rus/Lang.txt` и `Eng/Lang.txt`, нативный перехват — в `DLL/engine/entity/ui_keybindings.pas`. Выбор сохраняется в пользовательской конфигурации при нажатии «Применить»; закрытие настроек без применения отменяет изменения. В каждой категории все строки находятся в прокручиваемой панели. `SolKeysView(0,step)` переключает категорию, `SolKeysSelect(row)` начинает захват строки в текущей категории, `SolKeysRefresh()` обновляет экран, `SolKeysResult()` забирает результат захвата, `SolKeysName(index)` возвращает имя конфликтующего действия, `SolKeysReset()` сбрасывает текущую категорию.

Проверены сборка DLL, офлайн-тесты движка, слияние новой вкладки с исходным `Main.dat` и двукратный DAT roundtrip RU/EN. Поведение в запущенной игре ещё не проверялось. Общая проверка `sr.py build` останавливается на существующем `MS_Keller.scr` до проверки интерфейса.

Составлен 2026-11-10 по текущим исходникам `SpaceRangersHD_decomp` и установленным `Mods/Solar`. Это **реестр исходных привязок**, не описание уже работающего переназначения. Игровая проверка отсутствует. Адреса `@addr` в исходниках декомпиляции относятся к сборке 2026-10-06; для текущего EXE 2026-10-26 их нельзя переносить без проверки в IDA и таблицах Solar.

## Правило учёта

- Одна строка = действие в конкретном контексте. Одинаковые клавиши в разных контекстах могут обозначать разные действия; это не конфликт само по себе.
- Запись `без модификаторов` означает, что обработчик отвергает Ctrl/Shift/Alt. Запись `Ctrl+…` означает физическую проверку `IsVirtualKeyDown`, если не указано иное.
- `↓↑` означает, что для удержания нужны согласованные события нажатия и отпускания. `контекст` означает, что клавиша проходит через несколько экранных обработчиков или действие зависит от режима.
- Резервные клавиши и ввод текста перечислены отдельно. До реализации не объявлять их переназначаемыми.
- Источник в таблице — путь относительно `SpaceRangersHD_decomp/source/`, с номером первой значимой строки.

## Общие действия игры

| ID | Контекст и действие | Исходная клавиша | Источник | Особенность |
|---|---|---|---|---|
| common.save | Игровой экран: открыть сохранение | F2 | `screens/fPanelMain.pas:1440`, `screens/fStarMap.pas:1093` | Запрет в Iron Will/спецрежиме |
| common.load | Игровой экран: открыть загрузку | F3 | `screens/fPanelMain.pas:1456`, `screens/fStarMap.pas:1113` | Есть отдельные F3/L в меню |
| common.quick_save | Быстрое сохранение | F5 | `screens/fPanelMain.pas:1469`, `screens/fStarMap.pas:1121` | Есть проверки режима |
| common.quick_load_3 | Быстрая загрузка слота 3 | F6 | `screens/fPanelMain.pas:1470`, `screens/fStarMap.pas:1126` |  |
| common.quick_load_2 | Быстрая загрузка слота 2 | F7 | `screens/fPanelMain.pas:1471`, `screens/fStarMap.pas:1127` |  |
| common.quick_load_1 | Быстрая загрузка слота 1 | F8 | `screens/fPanelMain.pas:1472`, `screens/fStarMap.pas:1128` |  |
| common.end_turn | Завершить ход | Space | `screens/fPanelMain.pas:1463`, `screens/fStarMap.pas:1187` | В космосе Space при просмотре хода прерывает просмотр |
| common.galaxy | Открыть галактическую карту | M | `screens/fPanelMain.pas:1464`, `screens/fStarMap.pas:3594` | Также доступно на планете |
| common.ship | Открыть корабль | S | `screens/fPanelMain.pas:1465`, `screens/fStarMap.pas:3586` | Повторяется на торговых и планетарных экранах |
| common.quest | Открыть квесты | R | `screens/fPanelMain.pas:1466`, `screens/fStarMap.pas:3598` | Повторяется на планете |
| common.journal | Открыть журнал | F1 | `screens/fPanelMain.pas:1467`, `screens/fStarMap.pas:1152` |  |
| common.menu | Открыть меню игры | Esc | `screens/fPanelMain.pas:1468`, `screens/fStarMap.pas:3599` | Вложенные экраны используют Esc для закрытия/отмены |
| common.dismiss_messages | Убрать сообщения | F11 | `screens/fPanelMain.pas:1473`, `screens/fStarMap.pas:1148` | Также корабль и рейтинг |

## Космос: карта, приказы, оружие

| ID | Действие | Исходная клавиша | Источник | Особенность |
|---|---|---|---|---|
| space.pan_left | Прокрутка влево | Left ↓↑ | `screens/fStarMap.pas:1154`, `:1200` | Удержание; пары down/up обязательны |
| space.pan_right | Прокрутка вправо | Right ↓↑ | `screens/fStarMap.pas:1159`, `:1205` | То же |
| space.pan_up | Прокрутка вверх | Up ↓↑ | `screens/fStarMap.pas:1164`, `:1210` | То же |
| space.pan_down | Прокрутка вниз | Down ↓↑ | `screens/fStarMap.pas:1169`, `:1215` | То же |
| space.center_player | Центрировать карту на игроке | C | `screens/fStarMap.pas:1174` | В просмотре хода центрирует корабль фильма |
| space.center_dominator_1 | Центрировать на доминаторе 1 | X | `screens/fStarMap.pas:1179` | Только режим приказов |
| space.center_dominator_2 | Центрировать на доминаторе 2 | Z | `screens/fStarMap.pas:1183` | Только режим приказов |
| space.scan | Выбрать сканирование | I | `screens/fStarMap.pas:3510` | Без модификаторов |
| space.talk | Выбрать переговоры | T | `screens/fStarMap.pas:3511` | Без модификаторов |
| space.weapon_1_5 | Переключить выбор орудия 1–5 | 1–5 | `screens/fStarMap.pas:3512` | Пять отдельных действий/назначений |
| space.weapon_all | Выбрать все доступные орудия | OEM_3 | `screens/fStarMap.pas:3534` | Подпись клавиши зависит от раскладки |
| space.weapon_untargeted | Выбрать орудия без цели | OEM_PLUS или Num+ | `screens/fStarMap.pas:3559` | Две исходные клавиши |
| space.weapon_clear | Снять выбор орудий/целей | Num− | `screens/fStarMap.pas:3567` |  |
| space.interceptor_target | Выбрать цель перехватчиков | N | `screens/fStarMap.pas:3555` | Нужен корпус с перехватчиками |
| space.capital_ruins | Войти в режим руин | B | `screens/fStarMap.pas:3546` | Нужен большой корабль |
| space.afterburner | Форсаж | F | `screens/fStarMap.pas:3602` | Только режим приказов |
| space.film_history | История хода | H | `screens/fStarMap.pas:3600` |  |
| space.weapon_panel | Показать/скрыть панель оружия | W | `screens/fStarMap.pas:3601` |  |
| space.pickup_off | Отключить цели подбора | Num0 | `screens/fStarMap.pas:1129` | Только режим приказов |
| space.pickup_on | Включить цели подбора | NumDel | `screens/fStarMap.pas:1136` | Только режим приказов |
| space.price_snapshot | Сохранить видимые цены | Insert | `screens/fStarMap.pas:1143` | Только режим приказов |
| space.music_next | Сменить музыку | Ctrl+Num+ | `screens/fStarMap.pas:1084` | Физическая проверка Ctrl |

## Корабль, планета и станция

| ID | Контекст и действие | Исходная клавиша | Источник | Особенность |
|---|---|---|---|---|
| ship.config_1_9 | Применить конфигурацию оборудования 1–9 | 1–9 | `screens/fShip2.pas:3856` | Девять отдельных назначений |
| ship.save_config_1_9 | Сохранить конфигурацию оборудования 1–9 | Ctrl+1–9 | `screens/fShip2.pas:3859` | Физическая проверка Ctrl |
| ship.to_storage | Переложить с корабля на склад | Ctrl+I | `screens/fShip2.pas:3871` | Физическая проверка Ctrl |
| ship.from_storage | Переложить со склада на корабль | Ctrl+O | `screens/fShip2.pas:3874` | Физическая проверка Ctrl |
| ship.chameleon | Открыть настройку хамелеона | K | `screens/fShip2.pas:3881` | Только при доступном оборудовании |
| ship.close | Закрыть экран корабля | S / Esc / Enter | `screens/fShip2.pas:3889`, `:3920` | Esc при выборе предмета возвращает предмет |
| ship.capital_ruins | Войти в режим руин | B | `screens/fShip2.pas:3894` | Как в космосе |
| ship.afterburner | Форсаж | F | `screens/fShip2.pas:3902` | Как в космосе |
| ship.storage_scroll | Листать склад | Left / Right / Up / Down | `screens/fShip2.pas:3930` | Четыре направления, разное действие |
| ship.rewards | Открыть награды | R | `screens/fShip2.pas:3952` |  |
| ship.rocket_load | Загрузить ракеты | U | `screens/fShip2.pas:3953` |  |
| ship.rocket_unload | Выгрузить ракеты | Y | `screens/fShip2.pas:3954` |  |
| planet.takeoff | Взлететь | F | `screens/fHangar.pas:548`, `screens/fPlanetNO.pas:1534` | Контекст |
| planet.repair | Починить корпус | A | `screens/fHangar.pas:552` | Ангар |
| planet.refuel | Заправить корабль | B | `screens/fHangar.pas:556` | Ангар |
| planet.research | Показать исследования | E | `screens/fPlanetNO.pas:1535` | Планета без посадки |
| planet.research_page | Листать страницы исследований | Left / Right | `screens/fPlanetNO.pas:1536` | При открытой панели |
| planet.text_quest | Начать текстовый квест | Q | `screens/fPlanetNO.pas:1554` | Если доступна кнопка |
| dock.hangar | Открыть ангар | H | `screens/fPanelPlanet.pas:230`, `screens/fPanelRuins.pas:220` |  |
| dock.equipment_shop | Открыть магазин оборудования | E | `screens/fPanelPlanet.pas:231`, `screens/fPanelRuins.pas:218` |  |
| dock.goods_shop | Открыть торговлю товарами | T | `screens/fPanelPlanet.pas:232`, `screens/fPanelRuins.pas:219` |  |
| dock.services | Открыть правительство/услуги | G | `screens/fPanelPlanet.pas:233`, `screens/fPanelRuins.pas:217` | Разные формы |
| dock.info | Открыть информационный центр | I | `screens/fPanelPlanet.pas:234`, `screens/fPanelRuins.pas:220` |  |
| dock.planet | Открыть планету | P | `screens/fPanelPlanet.pas:235` | Только посадка на планету |

## Аркадный бой

| ID | Действие | Исходная клавиша | Источник | Особенность |
|---|---|---|---|---|
| arcade.thrust | Тяга вперёд | Up / R ↓↑ | `arcade/ab_MainForm.pas:812`, `:865` | Два исходных варианта; отпускание обязательно |
| arcade.reverse | Обратная тяга | Down / F ↓↑ | `arcade/ab_MainForm.pas:819`, `:872` | То же |
| arcade.turn_left | Повернуть влево | Left / D ↓↑ | `arcade/ab_MainForm.pas:833`, `:886` | То же |
| arcade.turn_right | Повернуть вправо | Right / G ↓↑ | `arcade/ab_MainForm.pas:840`, `:893` | То же |
| arcade.primary_fire | Основной огонь | Ctrl ↓↑ | `arcade/ab_MainForm.pas:847`, `:900` | Физическая клавиша также модификатор других действий |
| arcade.secondary_fire | Дополнительный огонь | Space / Shift ↓↑ | `arcade/ab_MainForm.pas:826`, `:879` | Два исходных варианта; Space также пауза на карте боя |
| arcade.weapon_1_5 | Выбрать оружие 1–5 | 1–5 | `arcade/ab_MainForm.pas:733` | Пять назначений |
| arcade.weapon_group_1_5 | Переключить группу оружия 1–5 | Shift+1–5 | `arcade/ab_MainForm.pas:728` | Физическая проверка Shift |
| arcade.autopilot | Автопилот | A | `arcade/ab_MainForm.pas:855` |  |
| arcade.ship | Открыть корабль | S | `arcade/ab_MainForm.pas:856` |  |
| arcade.pause | Пауза боя | P / Pause | `arcade/ab_MainForm.pas:857` |  |
| arcade.exit | Выход/подтверждение выхода | Esc | `arcade/ab_MainForm.pas:698`, `:854` | Защитное действие |
| arcade.map_pause | Пауза на карте боя | Space | `arcade/ab_MainForm.pas:737` | Контекст `ArcadeViewMode=2` |
| arcade.map_enter | Войти в текущую область | Enter / Space | `arcade/ab_MainForm.pas:744`, `:802` | Контекст карты боя |
| arcade.map_center | Центрировать карту на игроке | C | `arcade/ab_MainForm.pas:755` | Контекст карты боя |
| arcade.victory_panel | Скрыть/показать панель победы | Tab | `arcade/ab_MainForm.pas:719` | Только после победы |

## Меню и вспомогательные экраны

Эти клавиши также существуют в игре. Для полного обещания «все клавиши» их нужно решить отдельно, поскольку одинаковые Esc/Enter/стрелки повторяются на многих формах. Базовый вариант — общие назначения `ui.accept`, `ui.cancel`, `ui.up/down/left/right`, `ui.page_up/down`, `ui.home/end` с контекстными исключениями, а не десятки отдельных записей для каждой формы.

| Контекст | Исходные клавиши и действия | Источник |
|---|---|---|
| Главное меню | Q квесты; R робот; A/F аркада; M моды; F3/L загрузка; Esc выход/закрытие окна; N/Enter новая игра; C настройки | `screens/fMainForm.pas:424` |
| Меню игры | Esc вернуться; S/F2 сохранение; L/F3 загрузка; C настройки; E выход; H справка | `screens/fGameMenu.pas:171` |
| Настройки игры | Esc отмена; Enter применить | `screens/fCfgSettings.pas:1596` |
| Новая игра | Enter продолжить; Esc отмена; Ctrl+Shift+Left/Right изменить все сложности | `screens/fGameSettings2.pas:1291` |
| Галактическая карта | M/Esc закрыть; Enter/J перейти; F11 убрать сообщения | `screens/fGalaxy2.pas:639` |
| Торговля/правительство | Space конец хода; S корабль; стрелки листать; PageUp/PageDown текст; Insert добавить сообщение; наследуются общие и планетарные действия | `screens/fEquipmentShop.pas:1509`, `screens/fGoodsShop2.pas:1356`, `screens/fGov.pas:906` |
| Информация, журнал, диалоги | Стрелки и PageUp/PageDown листать; Esc закрыть; F/I поиск или сведения; Ctrl+C/V/Backspace операции с полем; Ctrl+Delete/Insert очистка/экспорт журнала | `screens/fInfo.pas:814`, `screens/fJournal.pas:359`, `screens/fTalk.pas:1027` |
| Сохранения и выбор | Стрелки, PageUp/PageDown, Home/End листать; Enter выбрать; Esc отменить; Delete удалить сохранение | `screens/fSaveManager.pas:583`, `screens/fLoadRobot.pas:223`, `arcade/fLoadAB.pas:142` |
| Количество/подтверждения | Left/Right и Home/End изменить число; Enter принять; Esc отменить; Y/N диалог хамелеона | `screens/fCount1.pas:335`, `screens/fCount2.pas:337`, `screens/fChameleon.pas:276` |
| Остальные экраны | Достижения, награды, рейтинг, счёт, сканер, ввод текста, моды, финал, вступление, выбор лица, руины: преимущественно Esc/Enter, стрелки и PageUp/PageDown; специальные клавиши требуют отдельной сверки при реализации | `screens/fAchievements.pas:107`, `screens/fRewards.pas:348`, `screens/fRating2.pas:180`, `screens/fScore.pas:1414`, `screens/fScaner.pas:1058`, `screens/fTextBox.pas:211`, `screens/fMods.pas:882`, `screens/fGameEnd.pas:418`, `screens/fIntroduction.pas:317`, `screens/fSelectFace.pas:277`, `screens/fRuinsTalk.pas:1237` |

## Горячие клавиши установленных модов Solar

| Контекст | Действие | Исходная клавиша | Источник | Решение для реестра |
|---|---|---|---|---|
| Космос | Переключить вид галактики | Tab или G | `Mods/Solar/SolArms/CFG/Main.txt:46`, `Mods/Solar/ChildrenOfEltan/CFG/Main.txt:817` | Два мода добавляют один и тот же обработчик с одинаковым именем блока; проверить итоговый merged `Main` перед реализацией |
| Космос | Действия буксира | 0; Shift+0; Ctrl+Shift+0 | `Mods/Solar/SolTowUnit/CFG/Main.txt:90` | Мод `[not for release]`; отдельные действия и режимы, `KEYMOD` 0/1/3 |

## Зарезервированные и неучтённые механизмы

| Механизм | Исходная клавиша | Причина отдельного решения |
|---|---|---|
| Снимок экрана | F9 | Глобально в `ui/GI_MessageLoop.pas:2320`, после рассылки обычного KeyDown. Перевод одного экранного события его не заменит. |
| Ввод в текстовые поля | Буквы, цифры, Backspace, Enter, Ctrl+C/V | `WM_CHAR` идёт отдельным путём в `ui/GI_MessageLoop.pas:2297`; глобальная подмена виртуальных клавиш может испортить ввод. |
| Физические модификаторы | Ctrl, Shift, Alt | Многие формы вызывают `IsVirtualKeyDown`/`GetAsyncKeyState`; простая подмена `Key` в callback не изменит результат этих проверок. |
| Нативная отладка/читы | Ctrl+Shift+Alt+M, Ctrl+Shift+Alt+K и другие | Не включать в пользовательское управление до отдельной инвентаризации и решения. |
| Планетарные бои | Не определены | `Robot`/связанные исполняемые компоненты не представлены полным набором экранных обработчиков в проверенном дереве `source/screens`; исследовать интерфейс отдельно. |
| Иные установленные моды | Не определены | Здесь проверены только `OnKey` в установленном Solar. Чужие моды могут читать `KEY` или физическое состояние клавиш; автоматическая совместимость не подтверждена. |

## Следующая проверка перед кодом

1. Сверить штатные подписи клавиш в локализации/справке и дополнить реестр действиями из ресурсов `Main/Lang`, которые не видны по обработчикам Pascal.
2. Пройти все `OnKey` в установленном Solar и итоговый merged `Main`, затем решить, какие модовые действия интегрируются в общую вкладку.
3. Проверить нативный путь `WM_KEYDOWN/WM_KEYUP`, порядок `BroadcastKeyDown`, обработку `WM_CHAR` и фокус, чтобы перенос назначений не менял ввод текста и сохранял пары down/up.
4. Для каждого ID зафиксировать политику конфликтов, допустимые клавиши и запасной способ выхода из меню. После этого реестр станет спецификацией интерфейса и хранения профиля.
