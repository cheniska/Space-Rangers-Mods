unit news_filter;
{ ============================================================================
  news_filter -- the galaxy NEWS: a block of their own for a player in a pirate clan, and news of chosen arms hidden.

  1. CLAN NEWS.  Every news text is picked by PickLocalizedTextVariant('GalaxyNews.<what>') and the variants are read by the
     engine's text lookup (MB_CT, "LocalizedColorText"): key, key0..key9.  With Lang DLLSettings.GalaxyNews.PirateBlock = 1 and the
     player in a pirate clan (TPlayer.PirateClanReal, what ShipInPirateClan reads) the lookup of  GalaxyNews.<rest>  asks for
     GalaxyNewsPirate.<rest>  first -- a block with exactly the same set of keys as GalaxyNews -- and falls back to the ordinary key
     when the clan block has no text for it (a variant missing in GalaxyNewsPirate is read from GalaxyNews). Nothing else changes.
  2. HIDDEN ARMS.  Script function HideNewsArm(arm, on): arm = the 0-based galaxy arm resolved from its configured X boundaries,
     on = 1 hides, 0 shows again. A news bubble (message kind GalaxyNews) is posted by the engine from many places and carries no
     star, so the text is searched for the NAMES of the stars (whole word): the bubble is dropped when it names a star of a hidden arm
     and no star of a visible arm. The bubble cannot be refused (the callers use the returned node), so the engine posts it and it is
     immediately marked read, aged out and its sound as already played: the engine's own prune removes it. Session-scoped (like
     HideSector), the script sets it again after a load. Planet news (economic events) are not touched.
  Both parts are additive: no key / no hidden arm = the vanilla path. Pure rules: common\news_logic.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

function NewsFilter_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, gg_syms, gg_types, gg_calls, arms_config, faction_info, script_fns, news_logic, economy, gov_regime;

const
  KEY_PIRATE_NEWS = 'DLLSettings.GalaxyNews.PirateBlock';   { 1 = the clan block GalaxyNewsPirate }
  PLANET_GOV      = $77;       { TPlanet.Government: Byte }
  PL_PIRATE_CLAN  = $DBA;      { TPlayer.PirateClanReal: Boolean }
  MP_TURN         = $1C;       { TMessagePlayer.Turn: Integer }
  MP_WAS_READ     = $40;       { TMessagePlayer.WasRead: Boolean }
  MP_SOUND_PLAYED = $41;       { TMessagePlayer.NotificationSoundPlayed: Boolean }
  MP_KIND_NEWS    = 0;         { TPlayerMessageKind.pmGalaxyNews }
  AGED_OUT        = 100000;    { turns subtracted from the dropped bubble: older than any lifetime }

type
  { MB_CT: EAX = key (BSTR), EDX = @result (WideString) }
  TFnCT   = procedure(key, res: Pointer); register;
  { AddOrUpdatePlayerBubble: AL = kind, EDX = turn, ECX = text, [stack] = key; ret 4 }
  TFnPost = function(kind: Byte; turn: LongInt; text, key: Pointer): Pointer; register;

var
  gLog: PLogChannel = nil;
  gOrigCT: Pointer = nil;
  gOrigPost: Pointer = nil;
  gHiddenArms: Word = 0;

function PlayerInClan: Boolean;
var pl: Pointer;
begin
  Result := False;
  pl := PlayerShipC;
  if IsObj(pl) then Result := PByte(PtrUInt(pl) + PL_PIRATE_CLAN)^ <> 0;
end;

{ true when `key` (a BSTR) starts with GalaxyNews. -- the cheap test of the hot path }
function LooksLikeNews(key: Pointer): Boolean;
var p: PWideChar; i: LongInt;
begin
  Result := False;
  if key = nil then Exit;
  if PLongInt(key)[-1] < Length(NEWS_PREFIX) * 2 then Exit;   { BSTR byte length }
  p := PWideChar(key);
  for i := 0 to Length(NEWS_PREFIX) - 1 do
    if p[i] <> NEWS_PREFIX[i + 1] then Exit;
  Result := True;
end;

{ the text of an ECONOMIC EVENT of a planet (the news is picked while TryTriggerEconomicEvent runs) has a variant of the planet's regime:
  GalaxyNewsRegime.<RegimeTag>.Planet.<Event><variant>, else the same without the variant digit; no such text = the ordinary key }
function TryRegimeText(key, res: Pointer): Boolean;
var planet: Pointer; tag, full, alt: WideString;
begin
  Result := False;
  planet := Economy_EventPlanet;
  if planet = nil then Exit;
  try
    tag := GovRegime_TagOf(PByte(PtrUInt(planet) + PLANET_GOV)^);
    full := WideString(PWideChar(key));
    alt := NewsRegimeKey(full, tag);
    if alt = '' then Exit;
    TFnCT(gOrigCT)(Pointer(alt), res);
    if PWideString(res)^ <> '' then Exit(True);
    full := NewsStripVariant(full);
    if full = '' then Exit;
    alt := NewsRegimeKey(full, tag);
    TFnCT(gOrigCT)(Pointer(alt), res);
    Result := PWideString(res)^ <> '';
  except
    LogProblem(gLog, 'exception in the regime news lookup -> the ordinary key');
  end;
end;

procedure HkCT(key, res: Pointer); register;
var alt: WideString;
begin
  if LooksLikeNews(key) then
  begin
    try
      if (LangGetInt(KEY_PIRATE_NEWS, 0) <> 0) and PlayerInClan then
      begin
        alt := NewsClanKey(WideString(PWideChar(key)));
        if alt <> '' then
        begin
          TFnCT(gOrigCT)(Pointer(alt), res);
          if PWideString(res)^ <> '' then Exit;       { the clan block has this text }
        end;
      end;
    except
      LogProblem(gLog, 'exception in the clan news lookup -> the ordinary key');
    end;
    if TryRegimeText(key, res) then Exit;
  end;
  TFnCT(gOrigCT)(key, res);
end;

{ the text names a star of a hidden arm and no star of a visible one }
function InHiddenArm(text: Pointer): Boolean;
var
  gal, stars, st, nm: Pointer;
  i, n, arm: LongInt;
  tx, name: WideString;
  hiddenHit, visibleHit: Boolean;
begin
  Result := False;
  gal := LiveGalaxy;
  if gal = nil then Exit;
  stars := GalStars(gal);
  if stars = nil then Exit;
  tx := WideString(PWideChar(text));
  hiddenHit := False; visibleHit := False;
  n := LCount(stars);
  for i := 0 to n - 1 do
  begin
    st := LGet(stars, i);
    if st = nil then Continue;
    nm := StarNameP(st)^;
    if nm = nil then Continue;
    name := WideString(PWideChar(nm));
    if not NewsMentions(tx, name) then Continue;
    arm := GgArmIndexForX(StarXP(st)^, MAPXVal);
    if (gHiddenArms and NewsArmBit(arm)) <> 0 then hiddenHit := True else visibleHit := True;
  end;
  Result := NewsHideVerdict(hiddenHit, visibleHit);
end;

function HkPost(kind: Byte; turn: LongInt; text, key: Pointer): Pointer; register;
var node: Pointer;
begin
  node := TFnPost(gOrigPost)(kind, turn, text, key);
  Result := node;
  if (kind <> MP_KIND_NEWS) or (gHiddenArms = 0) or (node = nil) or (text = nil) then Exit;
  try
    if InHiddenArm(text) then
    begin
      PBoolean(PtrUInt(node) + MP_WAS_READ)^ := True;
      PBoolean(PtrUInt(node) + MP_SOUND_PLAYED)^ := True;
      PLongInt(PtrUInt(node) + MP_TURN)^ := PLongInt(PtrUInt(node) + MP_TURN)^ - AGED_OUT;
      LogAt(gLog, LV_INFO, 'news of a hidden arm dropped: ' + AnsiString(WideString(PWideChar(text))));
    end;
  except
    LogProblem(gLog, 'exception while filtering a news bubble -> kept');
  end;
end;

function Handler_HideNewsArm(argArray: PPointer; argCount: LongInt; ctx: Pointer): LongInt; register;
var arm, on_: LongInt; bit: Word;
begin
  if argCount < 2 then begin Result := LongInt(argArray[0]); Exit; end;
  arm := SvGetFlt(argArray[1]);
  on_ := SvGet(argArray[2]);
  bit := NewsArmBit(arm);
  if bit <> 0 then
  begin
    if on_ <> 0 then gHiddenArms := gHiddenArms or bit else gHiddenArms := gHiddenArms and (not bit);
  end;
  SvSetInt(argArray[0], LongInt(gHiddenArms));
  Result := LongInt(argArray[0]);
end;

function NewsRegistrar(registry: Pointer): LongInt; cdecl;
begin
  RegisterScriptFn(registry, 'HideNewsArm', @Handler_HideNewsArm);
  Result := 1;
end;

function NewsFilter_Install: Boolean;
var aCT, aPost: PtrUInt;
begin
  Result := False;
  gLog := LogChannel('NewsFilter', LOG_FAMILY);
  if not GeSymsOk(['F_MB_CT', 'F_nd_post_bubble', 'F_Player']) then
  begin LogProblem(gLog, 'symbols missing -> vanilla news'); Exit; end;
  aCT := GeSym('F_MB_CT'); aPost := GeSym('F_nd_post_bubble');
  ScriptFns_AddRegistrar(@NewsRegistrar);
  Result := SolHookEntryAuto(Api, 'NewsFilter.TextLookup', GE_OWNER, aCT, '', @HkCT, @gOrigCT) = GH_OK;
  Result := (SolHookEntryAuto(Api, 'NewsFilter.PostBubble', GE_OWNER, aPost, '', @HkPost, @gOrigPost) = GH_OK)
            and Result;
end;

end.
