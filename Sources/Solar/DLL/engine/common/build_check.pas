unit build_check;
{ ============================================================================
  build_check -- what the player and the log are told when SolHook's start-up build check switched hook groups off.

  The check itself lives in SolHook (DLL\core\gh_core.pas, gh_symbols.pas): the symbol table of a build carries a fingerprint of
  every function that holds one of our hooks (`fp|`) and the map "hook group -> code symbol" (`grp|`). Before the first hook is
  placed SolHook compares the live functions with the fingerprints; a group whose symbol lies in a function that differs (another
  build, a foreign patch) -- or on a build fact that is not verified -- is switched OFF as a whole: none of its hooks is installed,
  so the feature behaves as vanilla instead of running code that was written for different bytes.

  Here: one Windows error sound + message box naming the broken functions, the features that are off and the mods that depend on
  them, and the same text in SolHook.log. Shown once per start. Nothing here decides anything.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

uses gh_types;

{ call after the install pass; does nothing when no group is off }
procedure BuildCheck_Report(api: PSolHookApi);

implementation

uses Windows, gh_client, sol_engine;

type
  TGroupInfo = record
    group: string[24];
    what: string[100];            { the feature, in words }
    mods: string[140];            { the Solar mods that give it (Mods\Solar\...) }
  end;

const
  { hook group (the name up to the first dot) -> feature and the mods that depend on it. By SYSTEM_OVERVIEW.md / ModuleInfo of the
    mods; a group that is not listed is reported with the SolUtilities settings it belongs to. }
  GROUP_INFO: array[0..44] of TGroupInfo = (
    (group: 'SpaceZoom';      what: 'зум колесом в космосе';              mods: 'SolSpaceZoom'),
    (group: 'MapZoom';        what: 'зум карты галактики';                mods: 'SolMapZoom'),
    (group: 'MapLoupe';       what: 'лупа на карте галактики';            mods: 'SolMapZoom'),
    (group: 'MapView';        what: 'отображение карты галактики';        mods: 'SolGalamapHD / SolGalamapFullHD / SolGalamap1280x1024, SolBigGalaxy'),
    (group: 'MapLabels';      what: 'подписи на карте галактики';         mods: 'SolGalamapHD / SolGalamapFullHD / SolGalamap1280x1024'),
    (group: 'MapHide';        what: 'скрытие секторов на карте';          mods: 'SolCustomGalaxy, SolBigGalaxy'),
    (group: 'EditSectors';    what: 'имена секторов';                     mods: 'SolCustomGalaxy, SolBigGalaxy'),
    (group: 'ShopCompare';    what: 'сравнение предмета в магазине';      mods: 'SolShopCompare'),
    (group: 'CountBox';       what: 'ввод количества с клавиатуры';       mods: 'SolCountKeypad'),
    (group: 'NumberBox';      what: 'ввод числа с клавиатуры';            mods: 'SolCountKeypad'),
    (group: 'AbWeapons';      what: 'модификации оружия в аркаде';        mods: 'SolABWeapons'),
    (group: 'AbLoadout';      what: 'комплектации кораблей в аркаде';     mods: 'SolABLoadouts'),
    (group: 'AbTranc';        what: 'транк-союзник в аркаде';             mods: 'SolABTranc'),
    (group: 'NextDay';        what: 'ускоренный расчёт хода';             mods: 'SolNextDayFast'),
    (group: 'Generator';      what: 'генератор галактики';                mods: 'SolBigGalaxy, SolCustomGalaxy, SolFastGen'),
    (group: 'NewGame';        what: 'стадии создания новой игры';         mods: 'SolBigGalaxy, SolCustomGalaxy, SolFastGen'),
    (group: 'SimStart';       what: 'прогрев симуляции при старте';       mods: 'SolBigGalaxy, SolCustomGalaxy, SolFastGen'),
    (group: 'Intro';          what: 'экран генерации (прогресс)';         mods: 'SolBigGalaxy, SolCustomGalaxy, SolFastGen'),
    (group: 'IntroConsole';   what: 'консоль генерации';                  mods: 'SolBigGalaxy, SolCustomGalaxy, SolFastGen'),
    (group: 'GenAbort';       what: 'кнопка отмены генерации';            mods: 'SolBigGalaxy, SolCustomGalaxy, SolFastGen'),
    (group: 'EmptyGalaxy';    what: 'пустая галактика / кластеры руин';   mods: 'SolCustomGalaxy, SolBigGalaxy'),
    (group: 'Endgame';        what: 'условия концовки игры';              mods: 'SolUtilities (настройки Endgame)'),
    (group: 'Factions';       what: 'кастомные фракции (отношения)';      mods: 'ChildrenOfEltan'),
    (group: 'FactionSpawn';   what: 'рождение кораблей кастомных фракций'; mods: 'ChildrenOfEltan, SolClanSpawnFix'),
    (group: 'FactionKill';    what: 'гибель кастомных фракций';           mods: 'ChildrenOfEltan'),
    (group: 'Chameleon';      what: 'скины кораблей фракций';             mods: 'ChildrenOfEltan'),
    (group: 'NewsFilter';     what: 'фильтр новостей';                    mods: 'ChildrenOfEltan, SolPirateRulers'),
    (group: 'PlanetCard';     what: 'карточка планеты (кастомные фракции)'; mods: 'ChildrenOfEltan'),
    (group: 'PlanetMusic';    what: 'музыка планет по тегу';              mods: 'ChildrenOfEltan'),
    (group: 'GovRulers';      what: 'правители планет';                   mods: 'SolPirateRulers'),
    (group: 'StationRulers';  what: 'правители станций';                  mods: 'SolPirateRulers'),
    (group: 'Landing';        what: 'посадка на планеты';                 mods: 'SolDominatorLanding'),
    (group: 'GovRegime';      what: 'режимы правления планет';            mods: 'SolPlanets'),
    (group: 'Economy';        what: 'экономики планет';                   mods: 'SolPlanets'),
    (group: 'GalaxyTech';     what: 'технологический уровень галактики'; mods: 'SolUtilities (настройки GalaxyTech)'),
    (group: 'EquipFix';       what: 'исправление: оборудование/лут';      mods: 'SolUtilities (BugFix.EquipLootNull...)'),
    (group: 'PlanetFix';      what: 'исправление: планеты';               mods: 'SolUtilities (BugFix)'),
    (group: 'PortraitFilter'; what: 'выбор разрешённых портретов'; mods: 'SolChoosePortraits'),
    (group: 'PortraitPick';   what: 'исправление: выбор портрета';        mods: 'SolUtilities (BugFix.PortraitGaps)'),
    (group: 'SaveCrc';        what: 'исправление: CRC сохранений';        mods: 'SolUtilities (BugFix.SaveCrc)'),
    (group: 'ScriptFns';      what: 'нативные скрипт-функции';            mods: 'ВСЕ моды Solar, использующие нативные функции'),
    (group: 'LangReload';     what: 'перечитывание настроек Lang';        mods: 'SolUtilities (все настройки DLL)'),
    (group: 'Isolation';      what: 'изоляция систем на карте';           mods: 'SolCustomGalaxy, SolBigGalaxy'),
    (group: 'GalaxyAspect';   what: 'пропорции галактики';                mods: 'SolGalamapFullHD, SolGalamapHD'),
    (group: 'EcoSliders';     what: 'ползунки экономик';                  mods: 'SolPlanets')
  );

var
  gShown: LongInt = 0;

function Info(const g: AnsiString; out what, mods: AnsiString): Boolean;
var i: Integer;
begin
  for i := Low(GROUP_INFO) to High(GROUP_INFO) do
    if AnsiString(GROUP_INFO[i].group) = g then
    begin
      what := AnsiString(GROUP_INFO[i].what);
      mods := AnsiString(GROUP_INFO[i].mods);
      Exit(True);
    end;
  what := g;
  mods := 'SolUtilities (группа ' + g + ')';
  Result := False;
end;

function Field(const line: AnsiString; n: Integer): AnsiString;
var i, k: Integer; s: AnsiString;
begin
  s := '';
  k := 0;
  for i := 1 to Length(line) do
  begin
    if line[i] = '|' then
    begin
      if k = n then Break;
      Inc(k);
      s := '';
    end
    else s := s + line[i];
  end;
  if k <> n then s := '';
  Result := s;
end;

procedure BuildCheck_Report(api: PSolHookApi);
var n, i: LongInt; line, g, hook, why, what, mods, text, head: AnsiString; w: WideString;
begin
  n := SolHookBrokenCount(api);
  if n <= gShown then Exit;
  head := 'Проверка сборки: найдено несоответствие между игрой и таблицей хуков (SolHook).' + #13#10 +
          'Функции, на которые рассчитаны моды, в этом Rangers.exe другие (другая сборка игры или чужая правка кода).' + #13#10#13#10;
  text := '';
  for i := gShown to n - 1 do
  begin
    line := SolHookBrokenAt(api, i);
    g := Field(line, 0);
    hook := Field(line, 1);
    why := Field(line, 2);
    Info(g, what, mods);
    text := text + '• ' + what + ' [' + g + ']' + #13#10 +
            '    моды: ' + mods + #13#10 +
            '    причина: ' + why + #13#10;
    GeLogRaw(PAnsiChar('BUILD CHECK: OFF ' + g + ' (' + what + '); mods: ' + mods + '; ' + hook + ': ' + why));
  end;
  gShown := n;
  text := head + 'Эти возможности ОТКЛЮЧЕНЫ (хуки не установлены, игра работает как ванильная в этой части):' + #13#10#13#10 + text +
          #13#10 + 'Подробности в SolHook.log. Остальные возможности работают.';
  { tests set SOL_NO_MESSAGEBOX: the text is only logged }
  if GetEnvironmentVariableA('SOL_NO_MESSAGEBOX', nil, 0) > 0 then Exit;
  w := UTF8Decode(text);
  { MB_ICONERROR plays the Windows error sound; no owner window (the game's window does not exist yet) }
  MessageBoxW(0, PWideChar(w), 'Solar: проверка сборки игры', MB_OK or MB_ICONERROR or MB_SETFOREGROUND or MB_TOPMOST);
end;

end.
