unit ab_tranc;
(* ============================================================================
  ab_tranc -- a tranclucator released as an ALLY of the running arcade battle (hyperspace bubbles and black holes; mod SolABTranc).

  Vanilla: the artefact's "Activate" (TfShip2.UseMouseUp -> OnUseCode of ArtTranclucator = OnUseCodeTranclucator) deploys the stored
  ship into CurrentStar.Ships; outside normal space it only tries the planet's hangar, so in hyperspace it fails with "no room in the
  hangar".  The arcade battle has no use for a campaign ship at all.

  This unit hooks the script function OnUseCodeTranclucator (SE_OnUseCodeTranclucator).  While an arcade battle is running
  (PlayerArcadeShip <> nil) the click does not deploy anything: the stored TTranclucator ship (artefact + $68) is turned into an
  arcade AI ship exactly the way the script function ConvertToABShip does it (visual, hull = health, the five weapons by item type, the
  stats of the ship's items through ab_weapons), Team = 1 (an ally of the player), and is put into the running battle the way
  EnterCurrentSpace puts the encounter ships in (object list, visual, tracked-ship list of the player, enemy lists both ways, assets).
  The artefact is taken out of the hold lists while the ally fights (so it cannot be sold, dropped or activated again) and is put back
  at the same places when the battle is cleared (TfAB.ClearBattle); the ally's health goes back to the hull of the stored ship (an ally
  that died leaves the hull at 1 point).

  THE BUTTON.  The ship screen that the arcade battle opens (TfAB.OpenShipEquipment -> RunShipEquipment) is a view "from the arcade": TfShip2.OnOpen
  sets [form+3BDh] := (ArcadeBattleScreen = form's parent), and with that flag set TfShip2.ShowEquipmentInfo never opens the Use side panel, so
  there is no "Activate" button.  ShowEquipmentInfo is hooked: for a tranclucator artefact that holds a ship, while an arcade battle runs, the flag is
  cleared for the duration of that one call (and restored).  Nothing else reads it there; the drop / sell actions keep their own checks.

  A HYPERSPACE ROUTE HAS SEVERAL BUBBLES in one arcade session (TfAB switches between the map view and EnterCurrentSpace of each bubble; the
  battle objects live until TfAB.ClearBattle).  So the ally is folded back when the bubble is left (TfAB.EnterMapView): its health goes into
  the hull of the stored ship, the ally is deleted (before the vanilla EnterMapView: its CloseVictory must come after the ship's destructor,
  which may show the victory panel), the artefact returns to the hold and can be activated again in the next bubble.

  The hook must not disturb the many mods that call OnUseCodeTranclucator: it acts only (1) during an arcade battle, (2) when the item
  whose use code is running (the engine's "current use-code item") is a tranclucator artefact of the player that holds a ship; every
  other call goes to the original untouched.  The original's contract is kept: the result variable receives the launched ship (the
  stored TTranclucator object, so that scripts can still set TranclucatorData on it).

  Lang: ABTranc.Enable (0), ABTranc.Speed (6.5 x10: MaxSpeed 65 -> 6.5), ABTranc.Turn (3.5 x10)   [see EnsureCfg]
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function AbTranc_Install: Boolean;
{$IFDEF GE_TESTHOOKS}
function AbTranc_TestImageCleanup: LongInt;
{$ENDIF}

implementation

uses SysUtils, Math, gh_types, gh_client, sol_engine, sol_lang, gg_types, ab_weapons;

const
  { campaign TShip / TItem }
  FORM_SELECTED = $35C;                       { TfShip2: the selected / held item (its kind is at +34Ch, 3 = artefact) }
  FORM_ARCADEFLAG = $3BD;                     { TfShip2: the screen was opened from the arcade battle }
  SHIP_GRAPHIC = 1104;  SHIP_ARTEFACTS = 956;  SHIP_INVENTORY = 952;
  GR_KEY = 24;  GR_SIZEX = 28;
  ITEM_TYPE = 12;  ITEM_SLOTDATA = 76;  ART_TRANC_TYPE = 25;  ART_SHIP = 104;
  HULL_WEIGHT = 24;  HULL_POINTS = 96;
  { arcade TabObject / TabHit / TabShip }
  OBJ_STATE = $10;  OBJ_NEXT = $08;  OBJ_THRUST = $30;  OBJ_MAXSPEED = $40;
  HIT_HEALTH = $B0;  HIT_MAXHEALTH = $B4;
  SHIP_ENEMIES = $E0;  SHIP_TURNSPEED = $F0;
  SHIP_WCOUNT = $100;  SHIP_WEAPONS = $108;  WEAPON_SIZE = $30;  WEAPON_SLOTDATA = 4;
  SHIP_PRIMARY = 504;  SHIP_ENCOUNTER = 696;  SHIP_CONVERTED = 704;  SHIP_NOREWARD = 705;
  SHIP_TEAM = 720;  SHIP_HEALTHPCT = 724;  SHIP_DAMAGEPCT = 728;
  CACHE_ACQUIRE_SLOT = $10; { TCacheControlEC.AcquireData }
  CACHE_RELEASE_SLOT = $14; { TCacheControlEC.Release }

type
  TFnCreateShip = function(ClassRef: Pointer; Alloc: Byte): Pointer; register;
  TFnVisual     = procedure(Ship, GraphKey: Pointer; Diameter: LongInt); register;
  TFnShipProc   = procedure(Ship: Pointer); register;
  TFnQueue      = procedure(Ship, List, Owner: Pointer); register;
  TFnOther      = procedure(Ship, Other: Pointer); register;
  TFnGetHull    = function(Ship: Pointer): Pointer; register;
  TFnCreateObj  = function(ClassRef: Pointer; Alloc: Byte): Pointer; register;
  TFnFree       = procedure(Obj: Pointer); register;
  TFnIndexOf    = function(List, Item: Pointer): LongInt; register;
  TFnPlayer     = function: Pointer; register;
  TFnFindEq     = function(Ship: Pointer; ItemType: Byte; Slot: LongInt): Pointer; register;
  TFnUsable     = function(Ship, Item: Pointer): Boolean; register;
  TFnUse        = function(Args: Pointer; High: LongInt; Code: Pointer): LongInt; register;
  TFnClear      = procedure(Form: Pointer); register;
  TFnShowInfo   = procedure(Self, Item: Pointer; FromStorage: Byte); register;
  TFnDelete     = procedure(List: Pointer; Index: LongInt); register;
  TFnInsert     = procedure(List: Pointer; Index: LongInt; Item: Pointer); register;
  TFnRefresh    = procedure(Ship: Pointer; Flag: Byte); register;
  TFnSetInt     = procedure(Dst: Pointer; Value: LongInt); register;

var
  gEvItemInfo:LongInt=-1;
  gOrigUse, gOrigClear, gOrigShowInfo, gOrigMapView: Pointer;
  gCreate, gVisual, gAttach, gQueue, gAddEnemy, gAddTracked, gObjAdd, gGetHull, gRefresh, gPlayerFn, gFindEq, gUsable,
    gObjDelete, gRuinsVisual, gIndexOf, gCreateObj, gFree, gShipVmt, gListVmt, gPlayerVar, gObjFirst, gDelete, gInsert, gRefreshStats, gSetInt, gUseItemCell: PtrUInt;
  gCfgRoot: Pointer = nil;
  gEnabled: Boolean = False;
  gSpeed: Double = 6.5;
  gTurn: Double = 3.5;
  gOffset: Double = 2.0;
  gAllyShip: Pointer = nil;        { the arcade ally of this battle }
  gAllyArt: Pointer = nil;         { its artefact (stays in the hold) }
  gAllyTranc: Pointer = nil;       { the stored TTranclucator ship }
  gAllyOwner: Pointer = nil;
  gHidden: Boolean = False;        { the artefact is out of the hold lists }
  gAllyHp: LongInt = 0;            { the ally's health at its last tick (the object may be gone when the bubble is left) }
  gAllyDead: Boolean = False;      { its health was seen at 0 }
  gAllyLogTick: LongInt = 0;
  gStep: AnsiString = '';          { what Launch is doing (for the log of an exception) }
  gIdxArt: LongInt = -1;           { where it was: Artefacts / Inventory }
  gIdxInv: LongInt = -1;

procedure EnsureCfg;
begin
  if (gCfgRoot <> nil) and (LangRoot = gCfgRoot) then Exit;
  gCfgRoot := LangRoot;
  gEnabled := LangGetInt('ABTranc.Enable', 0) <> 0;
  gSpeed := LangGetInt('ABTranc.Speed', 65) / 10;
  gTurn := LangGetInt('ABTranc.Turn', 35) / 10;
  gOffset := LangGetInt('ABTranc.Offset', 20) / 10;
end;

function Ok(p: Pointer): Boolean;
begin
  Result := PtrUInt(p) > $10000;
end;

function PlayerArcade: Pointer;
begin
  Result := PPointer(gPlayerVar)^;
end;

{ is the arcade object o still in the arcade object list? (a destroyed ship is deleted from it) }
function InArcadeList(o: Pointer): Boolean;
var p: Pointer; guard: LongInt;
begin
  Result := False;
  p := PPointer(gObjFirst)^;
  guard := 0;
  while (p <> nil) and (guard < 6000) do
  begin
    if p = o then begin Result := True; Exit; end;
    p := PPointer(PtrUInt(p) + OBJ_NEXT)^;
    Inc(guard);
  end;
end;

{ the artefact whose use code is running: a tranclucator artefact of the player that holds a ship (nil = not our case) }
function ClickedArtefact(player: Pointer): Pointer;
var cell, a: Pointer; list: Pointer;
begin
  Result := nil;
  cell := PPointer(gUseItemCell)^;
  if not Ok(cell) then Exit;
  a := PPointer(cell)^;
  if (not Ok(a)) or (PByte(PtrUInt(a) + ITEM_TYPE)^ <> ART_TRANC_TYPE) or (not Ok(PPointer(PtrUInt(a) + ART_SHIP)^)) then Exit;
  list := PPointer(PtrUInt(player) + SHIP_ARTEFACTS)^;
  if (not Ok(list)) or (TFnIndexOf(Pointer(gIndexOf))(list, a) < 0) then Exit;           { it must really be in the player's hold }
  Result := a;
end;

{ out of the hold while the ally fights / back at the same places }
procedure DetachArtefact(player, art: Pointer);
var la, li: Pointer; index: LongInt;
begin
  la := PPointer(PtrUInt(player) + SHIP_ARTEFACTS)^;
  li := PPointer(PtrUInt(player) + SHIP_INVENTORY)^;
  if Ok(la) then
  begin
    index := TFnIndexOf(Pointer(gIndexOf))(la, art);
    if index >= 0 then TFnDelete(Pointer(gDelete))(la, index);
  end;
  if Ok(li) then
  begin
    index := TFnIndexOf(Pointer(gIndexOf))(li, art);
    if index >= 0 then TFnDelete(Pointer(gDelete))(li, index);
  end;
end;

procedure HideArtefact(player, art: Pointer);
var la, li: Pointer;
begin
  la := PPointer(PtrUInt(player) + SHIP_ARTEFACTS)^;
  li := PPointer(PtrUInt(player) + SHIP_INVENTORY)^;
  gIdxArt := -1; gIdxInv := -1;
  if Ok(la) then gIdxArt := TFnIndexOf(Pointer(gIndexOf))(la, art);
  if Ok(li) then gIdxInv := TFnIndexOf(Pointer(gIndexOf))(li, art);
  gHidden := True;
  DetachArtefact(player, art);
  TFnRefresh(Pointer(gRefreshStats))(player, 1);
end;

procedure RestoreArtefact(player: Pointer);
var la, li: Pointer; n: LongInt;
begin
  if not gHidden or (not Ok(player)) or (not Ok(gAllyArt)) then Exit;
  la := PPointer(PtrUInt(player) + SHIP_ARTEFACTS)^;
  li := PPointer(PtrUInt(player) + SHIP_INVENTORY)^;
  if ((gIdxArt >= 0) and not Ok(la)) or ((gIdxInv >= 0) and not Ok(li)) then Exit;
  try
    if (gIdxArt >= 0) and (TFnIndexOf(Pointer(gIndexOf))(la, gAllyArt) < 0) then
    begin
      n := PLongInt(PtrUInt(la) + 8)^;
      TFnInsert(Pointer(gInsert))(la, Min(gIdxArt, n), gAllyArt);
    end;
    if (gIdxInv >= 0) and (TFnIndexOf(Pointer(gIndexOf))(li, gAllyArt) < 0) then
    begin
      n := PLongInt(PtrUInt(li) + 8)^;
      TFnInsert(Pointer(gInsert))(li, Min(gIdxInv, n), gAllyArt);
    end;
  except
    { Keep one owner until both lists accepted the artefact. Insert may
      publish before notifying, even when it returns with an exception. }
    DetachArtefact(player, gAllyArt);
    raise;
  end;
  gHidden := False;
  TFnRefresh(Pointer(gRefreshStats))(player, 1);
end;

{ is the object an instance of the Delphi class with this name (or of a descendant)?  Walks the VMT chain: vmtClassName at -$38, vmtParent at -$24
  (a pointer to the variable that holds the parent's VMT) }
function HasClassName(obj: Pointer; const name: ShortString): Boolean;
var vmt, np, pp: Pointer; guard: LongInt; s: ShortString;
begin
  Result := False;
  if not Ok(obj) then Exit;
  vmt := PPointer(obj)^;
  guard := 0;
  while Ok(vmt) and (guard < 40) do
  begin
    np := PPointer(PtrUInt(vmt) - $38)^;
    if Ok(np) then
    begin
      SetLength(s, PByte(np)^);
      if Length(s) > 0 then Move(Pointer(PtrUInt(np) + 1)^, s[1], Length(s));
      if s = name then begin Result := True; Exit; end;
    end;
    pp := PPointer(PtrUInt(vmt) - $24)^;
    if not Ok(pp) then Exit;
    vmt := PPointer(pp)^;
    Inc(guard);
  end;
end;

{ the campaign ship -> an arcade AI ship (the steps of the script function ConvertToABShip) }
function BuildAlly(tr: Pointer): Pointer;
var
  ship, gr, hull, item, rec: Pointer;
  j: LongInt;
begin
  Result := nil;
  gr := PPointer(PtrUInt(tr) + SHIP_GRAPHIC)^;
  if not Ok(gr) then Exit;
  gStep := 'create the ship';
  ship := TFnCreateShip(Pointer(gCreate))(Pointer(gShipVmt), 1);
  if not Ok(ship) then Exit;
  try
    PByte(PtrUInt(ship) + SHIP_NOREWARD)^ := 1;
    gStep := 'visual (graphic class ' + IntToStr(PtrUInt(PPointer(gr)^)) + ' key ' + IntToStr(PtrUInt(PPointer(PtrUInt(gr) + GR_KEY)^)) + ')';
    { a ruins-like graphic (stations, some robots) has its own visual call, the ConvertToABShip way }
    if HasClassName(gr, 'TRuinsSE') then
      TFnVisual(Pointer(gRuinsVisual))(ship, PPointer(PtrUInt(gr) + GR_KEY)^,
                                       LongInt(Max(PLongInt(PtrUInt(gr) + GR_SIZEX)^, PLongInt(PtrUInt(gr) + GR_SIZEX + 4)^)))
    else
      TFnVisual(Pointer(gVisual))(ship, PPointer(PtrUInt(gr) + GR_KEY)^, PLongInt(PtrUInt(gr) + GR_SIZEX)^);
    gStep := 'hull and weapons';
    PByte(PtrUInt(ship) + SHIP_CONVERTED)^ := 1;
    hull := TFnGetHull(Pointer(gGetHull))(tr);
    if Ok(hull) then
    begin
      PLongInt(PtrUInt(ship) + HIT_MAXHEALTH)^ := PLongInt(PtrUInt(hull) + HULL_WEIGHT)^;
      PLongInt(PtrUInt(ship) + HIT_HEALTH)^ := PLongInt(PtrUInt(hull) + HULL_POINTS)^;
    end;
    PLongInt(PtrUInt(ship) + SHIP_WCOUNT)^ := 0;
    TFnShipProc(Pointer(gRefresh))(tr);
    for j := 0 to 4 do
    begin
      item := TFnFindEq(Pointer(gFindEq))(tr, 50, j);
      if (not Ok(item)) or (PByte(PtrUInt(item) + ITEM_TYPE)^ < 50) or (PByte(PtrUInt(item) + ITEM_TYPE)^ > 68) then Continue;
      if not TFnUsable(Pointer(gUsable))(tr, item) then Continue;
      rec := Pointer(PtrUInt(ship) + SHIP_WEAPONS + PtrUInt(j) * WEAPON_SIZE);
      AbWeapons_InitFromItem(rec, item);
      PLongWord(PtrUInt(rec) + WEAPON_SLOTDATA)^ := PLongWord(PtrUInt(item) + ITEM_SLOTDATA)^;
      PLongInt(PtrUInt(ship) + SHIP_WCOUNT)^ := PLongInt(PtrUInt(ship) + SHIP_WCOUNT)^ + 1;
      AbWeapons_ApplyItem(rec, item, tr);                      { the bonuses of the ship's items (needs ABWeapons.Enable) }
    end;
    PLongInt(PtrUInt(ship) + SHIP_PRIMARY)^ := 0;
    { the scripted-encounter setup of a converted ship }
    PByte(PtrUInt(ship) + SHIP_TEAM)^ := 1;
    PLongInt(PtrUInt(ship) + SHIP_HEALTHPCT)^ := 100;
    PLongInt(PtrUInt(ship) + SHIP_DAMAGEPCT)^ := 100;
    PDouble(PtrUInt(ship) + OBJ_THRUST)^ := 0;
    PDouble(PtrUInt(ship) + OBJ_MAXSPEED)^ := gSpeed;
    PDouble(PtrUInt(ship) + SHIP_TURNSPEED)^ := gTurn;
    PLongInt(PtrUInt(ship) + SHIP_ENCOUNTER)^ := 1;
    Result := ship;
  except
    TFnFree(Pointer(gFree))(ship);
    raise;
  end;
end;

{ Consume queued controls one by one. The native bulk loader frees entries
  without unlinking them until the entire batch has finished. }
procedure LoadAllyImages(ship, owner: Pointer);
var loads, control: Pointer; entries: PPointer; i: LongInt; vmt: PtrUInt;
begin
  loads := TFnCreateObj(Pointer(gCreateObj))(Pointer(gListVmt), 1);
  if not Ok(loads) then Exit;
  try
    try
      TFnQueue(Pointer(gQueue))(ship, loads, owner);
      gStep := 'load the images';
      entries := LBase(loads);
      for i := 0 to LCount(loads) - 1 do
      begin
        control := entries[i];
        if control = nil then Continue;
        entries[i] := nil;
        try
          vmt := PtrUInt(PPointer(control)^);
          TFnShipProc(PPointer(vmt + CACHE_ACQUIRE_SLOT)^)(control);
          TFnShipProc(PPointer(vmt + CACHE_RELEASE_SLOT)^)(control);
        finally
          TFnFree(Pointer(gFree))(control);
        end;
      end;
    except
      entries := LBase(loads);
      for i := 0 to LCount(loads) - 1 do
      begin
        control := entries[i];
        if control = nil then Continue;
        entries[i] := nil;
        try
          TFnFree(Pointer(gFree))(control);
        except
          { One broken control must not prevent releasing the rest of the queue. }
        end;
      end;
      raise;
    end;
  finally
    TFnFree(Pointer(gFree))(loads);
  end;
end;

{ The ally is published in the main arcade list after its links and assets. }
procedure PutIntoBattle(ship, player, form: Pointer);
var
  list, data, e: Pointer;
  i, n: LongInt;
begin
  gStep := 'place';
  Move(Pointer(PtrUInt(player) + OBJ_STATE)^, Pointer(PtrUInt(ship) + OBJ_STATE)^, 24);   { the player's place on the sphere ... }
  PDouble(PtrUInt(ship) + OBJ_STATE)^ := PDouble(PtrUInt(ship) + OBJ_STATE)^ + gOffset;   { ... a little aside }
  { the images of the ship and of its weapons (the vanilla loads them for the whole battle in EnterCurrentSpace) }
  if Ok(form) then
  begin
    gStep := 'queue the images';
    LoadAllyImages(ship, PPointer(PtrUInt(form) + $1C)^);
  end;
  gStep := 'attach the visual';
  TFnShipProc(Pointer(gAttach))(ship);
  gStep := 'tracked ship';
  TFnOther(Pointer(gAddTracked))(player, ship);
  gStep := 'enemies';
  list := PPointer(PtrUInt(player) + SHIP_ENEMIES)^;
  if Ok(list) then
  begin
    n := PLongInt(PtrUInt(list) + 8)^;
    data := PPointer(PtrUInt(list) + 4)^;
    if (n > 0) and (n < 512) and Ok(data) then
      for i := 0 to n - 1 do
      begin
        e := PPointer(PtrUInt(data) + 4 * PtrUInt(i))^;
        if (not Ok(e)) or (e = ship) or (PLongInt(PtrUInt(e) + HIT_HEALTH)^ <= 0) then Continue;
        TFnOther(Pointer(gAddEnemy))(ship, e);
        TFnOther(Pointer(gAddEnemy))(e, ship);
      end;
  end;
  gStep := 'object list';
  TFnShipProc(Pointer(gObjAdd))(ship);
end;

{ the click on "Activate" of a tranclucator artefact: True = handled (an ally was released) }
function Launch(Args: Pointer; High: LongInt): Boolean;
var player, art, tr, ship, arc, form: Pointer;
begin
  Result := False;
  arc := PlayerArcade;
  form := AbWeapons_Form;
  if (not AbWeapons_Ready) or (not Ok(arc)) or (PLongInt(PtrUInt(arc) + HIT_HEALTH)^ <= 0) then Exit;
  player := TFnPlayer(Pointer(gPlayerFn))();
  if not Ok(player) then Exit;
  if gHidden or (Ok(gAllyShip) and InArcadeList(gAllyShip)) then Exit;                                  { one ally per battle: the vanilla answers }
  art := ClickedArtefact(player);
  if art = nil then Exit;                                                                 { not "our" activation: untouched }
  tr := PPointer(PtrUInt(art) + ART_SHIP)^;
  ship := BuildAlly(tr);
  if ship = nil then Exit;
  try
    PutIntoBattle(ship, arc, form);
  except
    { TabShip.Destroy also removes backlinks from other ships. An arcade
      object already published requires the normal unlink-and-delete path. }
    if InArcadeList(ship) then TFnShipProc(Pointer(gObjDelete))(ship)
    else TFnFree(Pointer(gFree))(ship);
    raise;
  end;
  gAllyShip := ship;  gAllyArt := art;  gAllyTranc := tr; gAllyOwner := player;
  gAllyHp := PLongInt(PtrUInt(ship) + HIT_HEALTH)^;  gAllyDead := False;  gAllyLogTick := 0;
  gStep := 'hide the artefact';
  HideArtefact(player, art);
  if (High >= 0) and Ok(Args) and Ok(PPointer(Args)^) then
    TFnSetInt(Pointer(gSetInt))(PPointer(Args)^, LongInt(PtrUInt(tr)));                    { the contract: the result is the launched ship }
  GeLog('ab_tranc: the tranclucator is an ally of the battle (health ' + IntToStr(PLongInt(PtrUInt(ship) + HIT_HEALTH)^) + ', weapons ' +
        IntToStr(PLongInt(PtrUInt(ship) + SHIP_WCOUNT)^) + ')');
  Result := True;
end;

procedure FinishAlly(deleteShip: Boolean); forward;

procedure ClearAllyState;
begin
  gAllyShip := nil;
  if not gHidden then
  begin
    gAllyArt := nil;
    gAllyTranc := nil;
    gAllyOwner := nil;
  end;
end;

procedure TryFinishAlly(deleteShip: Boolean);
begin
  try
    FinishAlly(deleteShip);
  except
    on E: Exception do GeLog('ab_tranc: exception while taking the ally back: ' + AnsiString(E.ClassName) + ' ' + AnsiString(E.Message));
  end;
  ClearAllyState;
end;

function HkUse(Args: Pointer; High: LongInt; Code: Pointer): LongInt; register;
begin
  if gHidden and not Ok(gAllyShip) then
  begin
    TryFinishAlly(False);
    if gHidden then Exit(0);
  end;
  EnsureCfg;
  if gEnabled then
  begin
    gStep := '';
    try
      if Launch(Args, High) then begin Result := 0; Exit; end;
    except
      on E: Exception do
      begin
        { Report the failed activation without repeating it through vanilla. }
        GeLog('ab_tranc: exception while launching the tranclucator at step [' + gStep + ']: ' + AnsiString(E.ClassName) + ' ' + AnsiString(E.Message));
        Result := 0;
        Exit;
      end;
    end;
  end;
  Result := TFnUse(gOrigUse)(Args, High, Code);
end;

{ per tick of every arcade ship (ab_weapons calls it): the ally's health is remembered; a ship that is gone at the end of the bubble can only
  be judged by what was seen on the last tick }
procedure AllyTick(Self: Pointer);
var hp: LongInt;
begin
  if (Self <> gAllyShip) or (not Ok(Self)) then Exit;
  hp := PLongInt(PtrUInt(Self) + HIT_HEALTH)^;
  gAllyHp := hp;
  if (hp <= 0) and (not gAllyDead) then
  begin
    gAllyDead := True;
    GeLog('ab_tranc: the ally is destroyed');
  end;
  Inc(gAllyLogTick);
  if gAllyLogTick mod 200 = 1 then
    GeLog('ab_tranc: the ally health ' + IntToStr(hp) + ' of ' + IntToStr(PLongInt(PtrUInt(Self) + HIT_MAXHEALTH)^));
end;

{ the ally leaves the battle (the bubble is left / the battle is over): alive - its health goes into the hull of the stored ship and the
  artefact returns to the hold; destroyed - the tranclucator is gone for good: the artefact (which owns the stored ship) is freed.
  deleteShip: the ally object is deleted here (a bubble was left; the battle itself goes on in the next one); False = ClearBattle frees it. }
procedure FinishAlly(deleteShip: Boolean);
var player, hull, art: Pointer; hp: LongInt; inList: Boolean;
begin
  if (not Ok(gAllyArt)) or (not Ok(gAllyTranc)) then Exit;
  player := TFnPlayer(Pointer(gPlayerFn))();
  if not Ok(player) then Exit;
  if player <> gAllyOwner then
  begin
    { The old battle has no receiver in the new campaign. }
    art := gAllyArt;
    gHidden := False;
    ClearAllyState;
    TFnFree(Pointer(gFree))(art);
    Exit;
  end;
  if PPointer(PtrUInt(gAllyArt) + ART_SHIP)^ <> gAllyTranc then Exit;
  inList := Ok(gAllyShip) and InArcadeList(gAllyShip);
  if inList then
  begin
    gAllyHp := PLongInt(PtrUInt(gAllyShip) + HIT_HEALTH)^;
    if gAllyHp <= 0 then gAllyDead := True;
  end;
  GeLog('ab_tranc: leaving the battle: ally ' + IntToStr(gAllyHp) + ' hp, in the battle list ' + IntToStr(Ord(inList)) + ', destroyed ' + IntToStr(Ord(gAllyDead)));
  if deleteShip and inList then TFnShipProc(Pointer(gObjDelete))(gAllyShip);
  if gAllyDead then
  begin
    { the artefact is already out of the hold lists: free it (the stored ship goes with it, as in the vanilla deployment code) }
    art := gAllyArt;
    DetachArtefact(player, art);
    gHidden := False;
    ClearAllyState;
    TFnFree(Pointer(gFree))(art);
    TFnRefresh(Pointer(gRefreshStats))(player, 1);
    GeLog('ab_tranc: the destroyed tranclucator is gone for good (artefact and ship freed)');
    Exit;
  end;
  hull := TFnGetHull(Pointer(gGetHull))(gAllyTranc);
  if Ok(hull) then
  begin
    hp := gAllyHp;
    if hp < 1 then hp := 1;
    if hp > PLongInt(PtrUInt(hull) + HULL_WEIGHT)^ then hp := PLongInt(PtrUInt(hull) + HULL_WEIGHT)^;
    PLongInt(PtrUInt(hull) + HULL_POINTS)^ := hp;
    GeLog('ab_tranc: the stored tranclucator keeps ' + IntToStr(hp) + ' of ' + IntToStr(PLongInt(PtrUInt(hull) + HULL_WEIGHT)^) + ' hull points');
  end;
  RestoreArtefact(player);
end;

{ the bubble is left: the ally goes back (see FinishAlly); it is deleted BEFORE the vanilla EnterMapView, whose CloseVictory then closes
  the panel its destructor may open }
procedure HkMapView(Form: Pointer); register;
begin
  if Ok(gAllyShip) or gHidden then TryFinishAlly(True);
  TFnClear(gOrigMapView)(Form);
end;

procedure HkClear(Form: Pointer); register;
begin
  if Ok(gAllyShip) or gHidden then TryFinishAlly(False);
  TFnClear(gOrigClear)(Form);
end;

function IsTrancWithShip(item: Pointer): Boolean;
begin
  Result := Ok(item) and (PByte(PtrUInt(item) + ITEM_TYPE)^ = ART_TRANC_TYPE) and Ok(PPointer(PtrUInt(item) + ART_SHIP)^);
end;

{ the Use side panel for the tranclucator artefact in the ship screen opened from an arcade battle }
procedure HkShowInfo(Self, Item: Pointer; FromStorage: Byte); register;
var flag: Byte; clear: Boolean; sel: Pointer;
begin
  if gHidden and not Ok(gAllyShip) then TryFinishAlly(False);
  clear := False;
  flag := 0;
  try
    EnsureCfg;
    if gEnabled and Ok(Self) and Ok(PlayerArcade) then
    begin
      flag := PByte(PtrUInt(Self) + FORM_ARCADEFLAG)^;
      if flag <> 0 then
      begin
        { the item under the cursor, or - while the item is in the hand (the call comes with no item) - the item the screen has selected }
        clear := IsTrancWithShip(Item);
        if not clear then
        begin
          sel := PPointer(PtrUInt(Self) + FORM_SELECTED)^;
          clear := IsTrancWithShip(sel);
        end;
      end;
    end;
  except
    clear := False;
  end;
  if clear then PByte(PtrUInt(Self) + FORM_ARCADEFLAG)^ := 0;
  try
    TFnShowInfo(gOrigShowInfo)(Self, Item, FromStorage);
  finally
    if clear then PByte(PtrUInt(Self) + FORM_ARCADEFLAG)^ := flag;
  end;
  SolEventRaiseIfAny(Api, gEvItemInfo, PtrUInt(Self), PtrUInt(Item));
end;

function AbTranc_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['SE_OnUseCodeTranclucator', 'TfAB.ClearBattle', 'TfAB.EnterMapView', 'AB_ObjectDelete', 'TfShip2.ShowEquipmentInfo', 'TabShipAI', 'TList', 'TabShipAI.Create', 'TabHit.FindShip2',
                   'TabShip.AttachVisual', 'TabShip.QueueImageLoad', 'TabShip.AddEnemy', 'TabShip.AddTrackedShip',
                   'AB_ObjectAdd', 'F_TShip_GetHull', 'TShip.RefreshAssignedItemSlots', 'F_Player', 'TShip.FindEquippedItemInSlot',
                   'F_TShip_IsEquipmentUsable', 'F_TListIndexOf', 'F_TObjectCreate', 'F_TObjectFree', 'TabHit.SetGraphPosition', 'F_TListDelete', 'F_TEngineList_Insert', 'F_TShip_RefreshDerivedStats',
                   'F_VarSetInt', 'G_UseCodeItemCell', 'G_PlayerArcadeShip',
                   'G_ArcadeObjFirst']) then
  begin GeLog('ab_tranc: symbols missing -> vanilla tranclucator'); Exit; end;
  gCreate := GeSym('TabShipAI.Create');
  gShipVmt := GeSym('TabShipAI');
  gListVmt := GeSym('TList');
  gVisual := GeSym('TabHit.FindShip2');
  gAttach := GeSym('TabShip.AttachVisual');
  gQueue := GeSym('TabShip.QueueImageLoad');
  gAddEnemy := GeSym('TabShip.AddEnemy');
  gAddTracked := GeSym('TabShip.AddTrackedShip');
  gObjAdd := GeSym('AB_ObjectAdd');
  gGetHull := GeSym('F_TShip_GetHull');
  gRefresh := GeSym('TShip.RefreshAssignedItemSlots');
  gPlayerFn := GeSym('F_Player');
  gFindEq := GeSym('TShip.FindEquippedItemInSlot');
  gUsable := GeSym('F_TShip_IsEquipmentUsable');
  gIndexOf := GeSym('F_TListIndexOf');
  gCreateObj := GeSym('F_TObjectCreate');
  gFree := GeSym('F_TObjectFree');
  gRuinsVisual := GeSym('TabHit.SetGraphPosition');
  gObjDelete := GeSym('AB_ObjectDelete');
  gDelete := GeSym('F_TListDelete');
  gInsert := GeSym('F_TEngineList_Insert');
  gRefreshStats := GeSym('F_TShip_RefreshDerivedStats');
  gSetInt := GeSym('F_VarSetInt');
  gUseItemCell := GeSym('G_UseCodeItemCell');
  gPlayerVar := GeSym('G_PlayerArcadeShip');
  gObjFirst := GeSym('G_ArcadeObjFirst');
  AbWeapons_ShipTick := @AllyTick;
  gEvItemInfo := SolEventId(Api, 'Ship.ItemInfo');
  Result := True;
  Result := (SolHookEntryAuto(Api, 'AbTranc.Use', GE_OWNER, GeSym('SE_OnUseCodeTranclucator'), '', @HkUse, @gOrigUse) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbTranc.ShowInfo', GE_OWNER, GeSym('TfShip2.ShowEquipmentInfo'), '', @HkShowInfo, @gOrigShowInfo) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbTranc.MapView', GE_OWNER, GeSym('TfAB.EnterMapView'), '', @HkMapView, @gOrigMapView) = GH_OK) and Result;
  Result := (SolHookEntryAuto(Api, 'AbTranc.Clear', GE_OWNER, GeSym('TfAB.ClearBattle'), '', @HkClear, @gOrigClear) = GH_OK) and Result;
end;

{$IFDEF GE_TESTHOOKS}
var
  TestLoads: record
    Vmt: Pointer;
    Items: PPointer;
    Count, Capacity: LongInt;
  end;
  TestControls: array[0..3] of Pointer; { each entry is the fake control's VMT }
  TestEntries: array[0..3] of Pointer;
  TestVmt: array[0..CACHE_RELEASE_SLOT div SizeOf(Pointer)] of Pointer;
  TestAcquired, TestReleased, TestFreed: LongInt;

function TestCreateLoads(cls: Pointer; alloc: Byte): Pointer; register;
begin
  Result := @TestLoads;
end;

procedure TestQueueImages(ship, loads, owner: Pointer); register;
var i: LongInt;
begin
  TestLoads.Items := @TestEntries[0];
  TestLoads.Count := Length(TestEntries);
  TestLoads.Capacity := TestLoads.Count;
  for i := 0 to High(TestEntries) do TestEntries[i] := @TestControls[i];
end;

procedure TestAcquireImage(control: Pointer); register;
begin
  Inc(TestAcquired);
  if TestAcquired = 2 then raise EOutOfMemory.Create('injected asset load failure');
end;

procedure TestReleaseImage(control: Pointer); register;
begin
  Inc(TestReleased);
end;

procedure TestFreeImageResource(obj: Pointer); register;
begin
  Inc(TestFreed);
  if obj = @TestControls[2] then raise Exception.Create('injected queued control destructor failure');
end;

function AbTranc_TestImageCleanup: LongInt;
var savedCreate, savedQueue, savedFree: PtrUInt; i: LongInt; failed: Boolean;
begin
  savedCreate := gCreateObj; savedQueue := gQueue; savedFree := gFree;
  gCreateObj := PtrUInt(@TestCreateLoads);
  gQueue := PtrUInt(@TestQueueImages);
  gFree := PtrUInt(@TestFreeImageResource);
  TestVmt[CACHE_ACQUIRE_SLOT div SizeOf(Pointer)] := @TestAcquireImage;
  TestVmt[CACHE_RELEASE_SLOT div SizeOf(Pointer)] := @TestReleaseImage;
  for i := 0 to High(TestControls) do TestControls[i] := @TestVmt[0];
  TestAcquired := 0; TestReleased := 0; TestFreed := 0;
  failed := False;
  try
    try
      LoadAllyImages(nil, nil);
    except
      on EOutOfMemory do failed := True;
    end;
    if not failed or (TestAcquired <> 2) or (TestReleased <> 1) then Exit(1);
    if TestFreed <> Length(TestEntries) + 1 then Exit(2);
    for i := 0 to High(TestEntries) do
      if TestEntries[i] <> nil then Exit(3);
    Result := 0;
  finally
    gCreateObj := savedCreate; gQueue := savedQueue; gFree := savedFree;
  end;
end;
{$ENDIF}

end.
