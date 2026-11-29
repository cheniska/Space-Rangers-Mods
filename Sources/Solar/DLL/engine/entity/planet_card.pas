unit planet_card;
{ ============================================================================
  planet_card -- the planet CARD of a landable custom faction is the vanilla one, as for the first five races.
  Lang DLLSettings.Galaxy.CanBeLandedCard:  1 = on, 0 = off (every site below is a pass-through); ABSENT = follows the landing
  entity (on when DLLSettings.Galaxy.DominatorPlanetLanding > 0): a faction the player may land on has the living card.
  Log: channel PlanetCard of the family Factions (Lang DLLSettings.Log.PlanetCard / .Factions / .All).

  A faction whose CustomFaction tag carries the keyword CanBeLanded (the landing entity lets the player land there) is a
  living civilisation like Maloc..Gaal, but the vanilla UI treats ANY custom faction as "something else": the planet info
  panel with the emblem / race / population / economy / government / relation, the text of the planet and the turn-film
  card test the tag and fall back to the standard item panel with the mod's own text. The tests are all the same call,
  @WStrCmp, so each site is retargeted to a thunk that answers "equal" (ZF = 1) for such a tag and calls the vanilla
  compare otherwise:

    TfStarMap.ShowObjectInfo      the planet card (PlanetInfoPanel), its race emblem, the planet rows with the relation face
                                  (star tag = '' ?)
    TPlanet.GetInfoText           the planet text: Planet.Civil.Info.TextAboutPlanet (tags replaced) instead of the
                                  mod's Planet.<Tag>.Info.TextAboutPlanet  (planet tag = '' ?, star tag = '' ?)
    TfStarMap.ShowFilmObjectInfo  the card while the turn is calculated: the snapshot's Faction must equal the owner's
                                  InternalName to count as civilised (Faction = ''?  -- here ZF = "same")

  The emblem of the card still comes from the tag (GetFactionEmblemPath(GetFactionResourceName)), so the faction keeps its
  own emblem (Data.Race.Emblem of the mod).

  THE NAME of the faction on the card. The race line of the card / text is the planet's race (Race.Name.<Race> of the Lang:
  "Maloc", "Fei" ...). A mod gives the faction its own name the vanilla way, in ITS Lang:
        Race ^{ Name ^{ <Tag>=Agills } }
  (the tag is the CustomFaction string, planet first, then star). TPlanet.GetNativeRaceName is replaced for such a planet --
  that covers the card, the planet text (<Race>) and every other screen asking for it -- and the turn-film card, which reads the
  owner table directly, gets the same name (the snapshot's Faction is the tag). No Race.Name entry = the race name.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function PlanetCard_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, faction_keys, faction_logic, faction_info;

const
  SITE_NAMES: array[0..6] of AnsiString = (
    'SITE_CARD_MAP_PANEL', 'SITE_CARD_MAP_EMBLEM', 'SITE_CARD_MAP_ROWS', 'SITE_CARD_INFOTEXT_PLANET',
    'SITE_CARD_INFOTEXT_STAR', 'SITE_CARD_FILM_PIRATE', 'SITE_CARD_FILM_CIVIL');

  NAME_PREFIX = 'Race.Name.';
  SNAP_OFS_FACTION = $24;                      { PEPlanetInfo.Faction (WideString), the film snapshot }
  FILM_SNAPSHOT_OFS = $34;                    { the snapshot is [ebp-34h] of ShowFilmObjectInfo (O+ 2026-10-06; was [ebp-30h] in Aug) }

var
  gOrigCmp: Pointer = nil;                     { @WStrCmp }
  gOrigSetText: Pointer = nil;                 { TLabelGI.SetText }
  gNameOrig: Pointer = nil;      { SolHook trampoline: the vanilla TPlanet.GetNativeRaceName }
  gFilmName: WideString = '';                  { keeps the text handed to SetText alive }
  gLog: PLogChannel = nil;

type
  TFnSetText = procedure(lbl, text: Pointer); register;

{ the card feature is on: its own flag, else the landing entity's }
function CardEnabled: Boolean;
var v: LongInt;
begin
  v := LangGetInt(KEY_CARD, -1);
  if v >= 0 then Result := v <> 0
  else Result := LangGetInt(KEY_LANDING, 0) > 0;
end;

{ 1 = the tag (WideString data pointer) is a landable faction and the feature is on }
function CardTagLandable(tag: Pointer): LongInt; register;
begin
  Result := 0;
  if tag = nil then Exit;
  if not CardEnabled then Exit;
  if TagCanBeLanded(tag) then Result := 1;
end;

{ replaces `call @WStrCmp` (EAX = a, EDX = b, result in ZF) at the sites above }
procedure CardCmpThunk; assembler; nostackframe;
asm
  test eax, eax
  jz   @orig
  push eax
  push edx
  call CardTagLandable
  test eax, eax
  pop  edx
  pop  eax
  jz   @orig
  xor  edx, edx                    { ZF = 1: "equal" }
  ret
@orig:
  jmp  dword ptr [gOrigCmp]
end;

{ ---- the name of the faction ---------------------------------------------------------------------------------------- }

{ Race.Name.<tag> of the Lang; '' when the tag has none (or is not a usable key) }
function FactionName(const tag: WideString): WideString;
var p: Pointer;
begin
  Result := '';
  if not TagUsable(tag) then Exit;
  p := LangGetStr(NAME_PREFIX + tag);
  if p <> nil then Result := WideString(PWideChar(p));
end;

{ TPlanet.GetNativeRaceName: eax = planet, edx = @result. 1 = the result is filled with the faction's name }
function NativeRaceName(planet, res: Pointer): LongInt; register;
var tags: TTagList; i: LongInt; v: WideString;
begin
  Result := 0;
  if (not IsObj(planet)) or (res = nil) then Exit;
  if not CardEnabled then Exit;
  tags := TagCandidates(planet);
  for i := 0 to High(tags) do
  begin
    v := FactionName(tags[i]);
    if v <> '' then
    begin
      PWideString(res)^ := v;
      LogAt(gLog, LV_INFO, 'race name of the tag ' + AnsiString(tags[i]) + ' -> ' + AnsiString(v));
      Result := 1;
      Exit;
    end;
  end;
end;

{ entry hook; the vanilla body (whatever its prologue is in this build) is reached through the SolHook trampoline }
procedure NativeNameTramp; assembler; nostackframe;
asm
  push eax
  push edx
  call NativeRaceName
  test eax, eax
  pop  edx
  pop  eax
  jz   @orig
  ret
@orig:
  jmp  dword ptr [gNameOrig]
end;

{ the turn-film card: SetText(InfoPlanetOwner, race name); eax = label, edx = text, ecx = the snapshot's Faction (the tag) }
function FilmRaceText(lbl, text, faction: Pointer): Pointer; register;
begin
  Result := text;
  if faction = nil then Exit;
  if not CardEnabled then Exit;
  gFilmName := FactionName(TagText(faction));
  if gFilmName <> '' then Result := Pointer(gFilmName);
end;

{ replaces `call TLabelGI.SetText` at SITE_CARD_FILM_RACENAME; the snapshot is [ebp-30h] of the caller (Faction at +24h) }
procedure FilmRaceThunk; assembler; nostackframe;
asm
  mov  ecx, [ebp-FILM_SNAPSHOT_OFS]
  test ecx, ecx
  jz   @plain                      { no snapshot: vanilla text }
  mov  ecx, [ecx+SNAP_OFS_FACTION]
  push eax
  call FilmRaceText
  mov  edx, eax
  pop  eax
@plain:
  jmp  dword ptr [gOrigSetText]
end;

function PlanetCard_Install: Boolean;
var i: LongInt; site, cmp, aName: PtrUInt;
begin
  Result := False;
  gLog := LogChannel('PlanetCard', LOG_FAMILY);
  cmp := GeSym('F_WStrCmp');
  aName := GeSym('TPlanet.GetNativeRaceName');
  if (cmp = 0) or (aName = 0) or (GeSym('TLabelGI.SetText') = 0) or (GeSym('SITE_CARD_FILM_RACENAME') = 0) then
  begin LogProblem(gLog, 'symbols missing -> vanilla cards'); Exit; end;
  for i := Low(SITE_NAMES) to High(SITE_NAMES) do
    if GeSym(SITE_NAMES[i]) = 0 then begin LogProblem(gLog, SITE_NAMES[i] + ' missing -> vanilla cards'); Exit; end;
  Result := True;
  for i := Low(SITE_NAMES) to High(SITE_NAMES) do
  begin
    site := GeSym(SITE_NAMES[i]);
    Result := (SolHookCallSite(Api, 'PlanetCard.' + SITE_NAMES[i], GE_OWNER, site, cmp, @CardCmpThunk, @gOrigCmp) = GH_OK) and Result;
  end;
  Result := (SolHookEntryAuto(Api, 'PlanetCard.RaceName', GE_OWNER, aName, '', @NativeNameTramp, @gNameOrig) = GH_OK) and Result;
  Result := (SolHookCallSite(Api, 'PlanetCard.FilmRaceName', GE_OWNER, GeSym('SITE_CARD_FILM_RACENAME'), GeSym('TLabelGI.SetText'),
                             @FilmRaceThunk, @gOrigSetText) = GH_OK) and Result;
end;

end.
