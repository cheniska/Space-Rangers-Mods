unit gg_types;
{ Named-field overlays ("shadow classes") for the live engine objects the galaxy-map entities touch, and
  the list/field accessors over them. NEVER constructed: always TGgXxx(existingLivePointer). Transcribed
  unchanged from the legacy GalaxyGrowth.pas (field names/order mirror GAMESOURCE, offsets are the audited
  values). Overlaps in name with gen_common on purpose: the generator layer keeps its own raw-offset copy until
  the growth/faction entities migrate and the two layers can be merged. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

type
  TGgGalaxy = class(TObject)
    _g00: array[0..$27] of Byte;    // TObject's implicit VMT ptr already covers +00..+03
    Stars: Pointer;                                     // +2C TGalaxy.Stars
    _g30: array[0..7] of Byte;
    Planets: Pointer;                                    // +38 TGalaxy.Planets
    Rangers: Pointer;                                     // +3C TGalaxy.FRangers
    _g40: array[0..$11F] of Byte;
    NSec: LongInt;                                        // +160 sector count cache
    Cons: Pointer;                                        // +164 TGalaxy.Cons
  end;

  TGgCon = class(TObject)                                 // TConstellation ("sector")
    _g00: array[0..7] of Byte;      // TObject's implicit VMT ptr already covers +00..+03
    X: Single;                                            // +0C
    Y: Single;                                            // +10
    _g14: array[0..3] of Byte;
    Stars: Pointer;                                       // +18
    _g1C: array[0..3] of Byte;
    PBound: Pointer;                                      // +20
    _g24: array[0..7] of Byte;
    RectX: LongInt;                                       // +2C
    RectY: LongInt;                                       // +30
    _g34: array[0..7] of Byte;
    SizeX: LongInt;                                       // +3C
    SizeY: LongInt;                                       // +40
    Edges: Pointer;                                       // +44
    _g48: array[0..$37] of Byte;
    Poly: Pointer;                                        // +80
  end;

  TGgStar = class(TObject)
    _g00: array[0..$0B] of Byte;    // TObject's implicit VMT ptr already covers +00..+03
    Name: Pointer;                                        // +10 WideString var
    X: Single;                                            // +14
    Y: Single;                                            // +18
    _g1C: array[0..7] of Byte;
    Planets: Pointer;                                     // +24
    _g28: array[0..3] of Byte;
    Ships: Pointer;                                       // +2C
    _g30: array[0..$11] of Byte;
    Owner: Byte;                                          // +42 star-level owning faction
    _g43: array[0..0] of Byte;
    Tag: Pointer;                                         // +44 TStar.CustomFaction WideString
                                                           //   var (also read as "SpecialName" by
                                                           //   emptygalaxy's stock-owner filter --
                                                           //   same field, dual role)
    _g48: array[0..$13] of Byte;
    SafeRadius: Single;                                   // +5C
    _g60: array[0..$1B] of Byte;
    Fon: LongInt;                                         // +7C
    _g80: array[0..$4F] of Byte;
    Con: Pointer;                                         // +D0 owning TConstellation
  end;

  TGgPlanet = class(TObject)
    Id: LongInt;                                          // +04 planet id (TObject's implicit VMT ptr covers +00..+03)
    Seed: LongInt;                                        // +08 generation seed
    _g0C: array[0..7] of Byte;
    Name: Pointer;                                        // +14 WideString var
    Star: Pointer;                                        // +18
    _g1C: array[0..$0B] of Byte;
    Orbit: Double;                                        // +28
    _g30: array[0..$43] of Byte;
    Owner: Byte;                                          // +74
    _g75: array[0..0] of Byte;
    Race: Byte;                                           // +76
    Gov: Byte;                                            // +77
    _g78: array[0..$8F] of Byte;
    QuestNum: LongInt;                                    // +108
    AttList: Pointer;                                     // +10C
    _g110: array[0..3] of Byte;
    Warriors: Pointer;                                    // +114
    _g118: array[0..$23] of Byte;
    GoneItems: Pointer;                                   // +13C
    _g140: array[0..$1F] of Byte;
    MainPirate: Byte;                                     // +160 the main pirate planet of a clan
    _g161: array[0..2] of Byte;
    Tag: Pointer;                                         // +164 TPlanet.CustomFaction WideString var
  end;

  TGgShip = class(TObject)
    Id: LongInt;             // +04 (TObject's implicit VMT ptr already covers +00..+03)
    _g08: array[0..3] of Byte;
    TypeKey: Pointer;                                     // +0C TypeNameOverrideKey WideString var ('' = a vanilla type)
    ShipTypeN: Byte;                                      // +10 SE_ShipTypeN (t_Kling==0)
    Owner: Byte;                                          // +11 OwnerId
    _g12: array[0..1] of Byte;
    PosX: Single;                                         // +14
    PosY: Single;                                         // +18
    CurPlanet: Pointer;                                   // +1C
    CurRuins: Pointer;                                    // +20
    CurStar: Pointer;                                     // +24
    _g28: array[0..3] of Byte;
    HomePlanet: Pointer;                                  // +2C
    _g30: array[0..$AF] of Byte;
    Seed: LongInt;                                        // +E0 stable seed for repeatable choices
    _gE4: array[0..$2E7] of Byte;
    ScriptObj: Pointer;                                   // +3CC 0 if non-script
    _g3D0: array[0..$5F] of Byte;
    OrderObj: Pointer;                                    // +430
    _g434: array[0..$7B] of Byte;
    Standing: Byte;                                       // +4B0 TShip.CurStanding
    _g4B1: array[0..$1E] of Byte;
    TargPlanet: Pointer;                                  // +4D0
  end;

  { polygon-chain node used only by TranslatePolygonChain/TranslateFull's
    ConPoly walk (not a GAMESOURCE game object -- an internal geometry node
    of the engine's own polygon-clipping helper). RectX0/RectX1 are the two
    fields TranslatePolygonChain shifts by dx (a rect's left/right X, not an
    X/Y pair -- named to match what the C++ original's comment called them). }
  TGgPolyNode = class(TObject)
    Next: Pointer;                                        // +04
    _g08: array[0..3] of Byte;
    VList: Pointer;                                        // +0C
    _g10: array[0..$17] of Byte;
    RectX0: Single;                                        // +28
    _g2C: array[0..3] of Byte;
    RectX1: Single;                                        // +30
  end;

  TGgRanger = class(TObject)
    _g00: array[0..$403] of Byte;   // TObject's implicit VMT ptr already covers +00..+03
    Race: Byte;                                           // +408
  end;

function GalStars(g: Pointer): Pointer; inline;
function GalCons(g: Pointer): Pointer; inline;
function GalPlanets(g: Pointer): Pointer; inline;
function GalRangers(g: Pointer): Pointer; inline;
function GalNSecP(g: Pointer): PLongInt; inline;
function GalConsP(g: Pointer): PPointer; inline;
function LCount(l: Pointer): LongInt; inline;
procedure SetLCount(l: Pointer; v: LongInt); inline;
function LBase(l: Pointer): PPointer; inline;
function LGet(l: Pointer; idx: LongInt): Pointer; inline;
function LClass(l: Pointer): Pointer; inline;
function ConXP(c: Pointer): PSingle; inline;
function ConYP(c: Pointer): PSingle; inline;
function ConStars(c: Pointer): Pointer; inline;
function ConPBound(c: Pointer): Pointer; inline;
function ConEdges(c: Pointer): Pointer; inline;
function ConPoly(c: Pointer): Pointer; inline;
function ConRectXP(c: Pointer): PLongInt; inline;
function ConRectYP(c: Pointer): PLongInt; inline;
function ConSizeXP(c: Pointer): PLongInt; inline;
function ConSizeYP(c: Pointer): PLongInt; inline;
function StarXP(s: Pointer): PSingle; inline;
function StarYP(s: Pointer): PSingle; inline;
function StarFonP(s: Pointer): PLongInt; inline;
function StarCon(s: Pointer): Pointer; inline;
function StarPlanets(s: Pointer): Pointer; inline;
function StarShips(s: Pointer): Pointer; inline;
function StarSafeRadius(s: Pointer): Single; inline;
function StarNameP(s: Pointer): PPointer; inline;
function StarTagP(s: Pointer): PPointer; inline;
function StarOwnerP(s: Pointer): PByte; inline;
function PlanetStarP(p: Pointer): PPointer; inline;
function PlanetStar(p: Pointer): Pointer; inline;
function PlanetWarriors(p: Pointer): Pointer; inline;
function PlanetOwnerP(p: Pointer): PByte; inline;
function PlanetRaceP(p: Pointer): PByte; inline;
function PlanetGovP(p: Pointer): PByte; inline;
function PlanetIdP(p: Pointer): PLongInt; inline;
function PlanetSeedP(p: Pointer): PLongInt; inline;
function PlanetMainPirateP(p: Pointer): PByte; inline;
function PlanetTagP(p: Pointer): PPointer; inline;
function PlanetOrbitP(p: Pointer): PDouble; inline;
function PlanetAttList(p: Pointer): Pointer; inline;
function PlanetQuestNum(p: Pointer): LongInt; inline;
function PlanetGoneItems(p: Pointer): Pointer; inline;
function ShipCurPlanetP(s: Pointer): PPointer; inline;
function ShipCurRuinsP(s: Pointer): PPointer; inline;
function ShipCurStarP(s: Pointer): PPointer; inline;
function ShipHomePlanetP(s: Pointer): PPointer; inline;
function ShipPosP(s: Pointer): PSingle; inline;
function ShipOrderObjP(s: Pointer): PPointer; inline;
function ShipTargPlanetP(s: Pointer): PPointer; inline;
function ShipStandingP(s: Pointer): PByte; inline;
function ShipScriptObjP(s: Pointer): PPointer; inline;
const
  { the layout of TShip.ScriptObj / CurStanding / the script binding as plain constants (asm trampolines cannot use the record);
    the TGgShip record above is the same layout }
  GG_SHIP_OFS_SCRIPT   = $3CC;   { TShip.ScriptObj }
  GG_SHIP_OFS_STANDING = $4B0;   { TShip.CurStanding (uint8) }
  GG_SHIP_OFS_RANDOM_STATE = $E4; { TShip.RandomState, aShip.pas }
  GG_SHIP_OFS_PILOT_RACE = $408;  { TShip.PilotRace, aShip.pas }
  GG_SCRIPT_OFS_TAG    = $24;    { TScriptShip.StateText: the custom faction name (ShipCustomFaction) }
{ the faction tag (WideString data pointer, nil = none) cell of a ship's script binding }
function ScriptTagP(scr: Pointer): PPointer; inline;
function ShipIdP(s: Pointer): PLongInt; inline;
function ShipSeedP(s: Pointer): PLongInt; inline;
function ShipOwnerP(s: Pointer): PByte; inline;
function ShipTypeP(s: Pointer): PByte; inline;
function ShipTypeKeyP(s: Pointer): PPointer; inline;
function ShipRandomStateP(s: Pointer): PLongWord; inline;
function ShipPilotRaceP(s: Pointer): PByte; inline;
function RangerRaceP(r: Pointer): PByte; inline;
function MAPXVal: LongInt; inline;
function MAPYVal: LongInt; inline;
function LiveGalaxy: Pointer; inline;

implementation

uses gg_syms;

function GalStars(g: Pointer): Pointer; inline; begin Result := TGgGalaxy(g).Stars; end;
function GalCons(g: Pointer): Pointer; inline; begin Result := TGgGalaxy(g).Cons; end;
function GalPlanets(g: Pointer): Pointer; inline; begin Result := TGgGalaxy(g).Planets; end;
function GalRangers(g: Pointer): Pointer; inline; begin Result := TGgGalaxy(g).Rangers; end;
function GalNSecP(g: Pointer): PLongInt; inline; begin Result := @TGgGalaxy(g).NSec; end;
function GalConsP(g: Pointer): PPointer; inline; begin Result := @TGgGalaxy(g).Cons; end;

function LCount(l: Pointer): LongInt; inline; begin Result := PLongInt(PtrUInt(l) + 8)^; end;
procedure SetLCount(l: Pointer; v: LongInt); inline; begin PLongInt(PtrUInt(l) + 8)^ := v; end;
function LBase(l: Pointer): PPointer; inline; begin Result := PPointer(PtrUInt(l) + 4)^; end;
function LGet(l: Pointer; idx: LongInt): Pointer; inline; begin Result := LBase(l)[idx]; end;
function LClass(l: Pointer): Pointer; inline; begin Result := PPointer(l)^; end;

function ConXP(c: Pointer): PSingle; inline; begin Result := @TGgCon(c).X; end;
function ConYP(c: Pointer): PSingle; inline; begin Result := @TGgCon(c).Y; end;
function ConStars(c: Pointer): Pointer; inline; begin Result := TGgCon(c).Stars; end;
function ConPBound(c: Pointer): Pointer; inline; begin Result := TGgCon(c).PBound; end;
function ConEdges(c: Pointer): Pointer; inline; begin Result := TGgCon(c).Edges; end;
function ConPoly(c: Pointer): Pointer; inline; begin Result := TGgCon(c).Poly; end;
function ConRectXP(c: Pointer): PLongInt; inline; begin Result := @TGgCon(c).RectX; end;
function ConRectYP(c: Pointer): PLongInt; inline; begin Result := @TGgCon(c).RectY; end;
function ConSizeXP(c: Pointer): PLongInt; inline; begin Result := @TGgCon(c).SizeX; end;
function ConSizeYP(c: Pointer): PLongInt; inline; begin Result := @TGgCon(c).SizeY; end;

function StarXP(s: Pointer): PSingle; inline; begin Result := @TGgStar(s).X; end;
function StarYP(s: Pointer): PSingle; inline; begin Result := @TGgStar(s).Y; end;
function StarFonP(s: Pointer): PLongInt; inline; begin Result := @TGgStar(s).Fon; end;
function StarCon(s: Pointer): Pointer; inline; begin Result := TGgStar(s).Con; end;
function StarPlanets(s: Pointer): Pointer; inline; begin Result := TGgStar(s).Planets; end;
function StarShips(s: Pointer): Pointer; inline; begin Result := TGgStar(s).Ships; end;
function StarSafeRadius(s: Pointer): Single; inline; begin Result := TGgStar(s).SafeRadius; end;
function StarNameP(s: Pointer): PPointer; inline; begin Result := @TGgStar(s).Name; end;
function StarTagP(s: Pointer): PPointer; inline; begin Result := @TGgStar(s).Tag; end;
function StarOwnerP(s: Pointer): PByte; inline; begin Result := @TGgStar(s).Owner; end;

function PlanetStarP(p: Pointer): PPointer; inline; begin Result := @TGgPlanet(p).Star; end;
function PlanetStar(p: Pointer): Pointer; inline; begin Result := TGgPlanet(p).Star; end;
function PlanetWarriors(p: Pointer): Pointer; inline; begin Result := TGgPlanet(p).Warriors; end;
function PlanetOwnerP(p: Pointer): PByte; inline; begin Result := @TGgPlanet(p).Owner; end;
function PlanetRaceP(p: Pointer): PByte; inline; begin Result := @TGgPlanet(p).Race; end;
function PlanetGovP(p: Pointer): PByte; inline; begin Result := @TGgPlanet(p).Gov; end;
function PlanetIdP(p: Pointer): PLongInt; inline; begin Result := @TGgPlanet(p).Id; end;
function PlanetSeedP(p: Pointer): PLongInt; inline; begin Result := @TGgPlanet(p).Seed; end;
function PlanetMainPirateP(p: Pointer): PByte; inline; begin Result := @TGgPlanet(p).MainPirate; end;
function PlanetTagP(p: Pointer): PPointer; inline; begin Result := @TGgPlanet(p).Tag; end;
function PlanetOrbitP(p: Pointer): PDouble; inline; begin Result := @TGgPlanet(p).Orbit; end;
function PlanetAttList(p: Pointer): Pointer; inline; begin Result := TGgPlanet(p).AttList; end;
function PlanetQuestNum(p: Pointer): LongInt; inline; begin Result := TGgPlanet(p).QuestNum; end;
function PlanetGoneItems(p: Pointer): Pointer; inline; begin Result := TGgPlanet(p).GoneItems; end;

function ShipCurPlanetP(s: Pointer): PPointer; inline; begin Result := @TGgShip(s).CurPlanet; end;
function ShipCurRuinsP(s: Pointer): PPointer; inline; begin Result := @TGgShip(s).CurRuins; end;
function ShipCurStarP(s: Pointer): PPointer; inline; begin Result := @TGgShip(s).CurStar; end;
function ShipHomePlanetP(s: Pointer): PPointer; inline; begin Result := @TGgShip(s).HomePlanet; end;
function ShipPosP(s: Pointer): PSingle; inline; begin Result := @TGgShip(s).PosX; end;
function ShipOrderObjP(s: Pointer): PPointer; inline; begin Result := @TGgShip(s).OrderObj; end;
function ShipTargPlanetP(s: Pointer): PPointer; inline; begin Result := @TGgShip(s).TargPlanet; end;
function ShipStandingP(s: Pointer): PByte; inline; begin Result := @TGgShip(s).Standing; end;
function ShipScriptObjP(s: Pointer): PPointer; inline; begin Result := @TGgShip(s).ScriptObj; end;
function ScriptTagP(scr: Pointer): PPointer; inline; begin Result := PPointer(PtrUInt(scr) + GG_SCRIPT_OFS_TAG); end;
function ShipIdP(s: Pointer): PLongInt; inline; begin Result := @TGgShip(s).Id; end;
function ShipSeedP(s: Pointer): PLongInt; inline; begin Result := @TGgShip(s).Seed; end;
function ShipOwnerP(s: Pointer): PByte; inline; begin Result := @TGgShip(s).Owner; end;
function ShipTypeP(s: Pointer): PByte; inline; begin Result := @TGgShip(s).ShipTypeN; end;
function ShipTypeKeyP(s: Pointer): PPointer; inline; begin Result := @TGgShip(s).TypeKey; end;
function ShipRandomStateP(s: Pointer): PLongWord; inline; begin Result := PLongWord(PtrUInt(s) + GG_SHIP_OFS_RANDOM_STATE); end;
function ShipPilotRaceP(s: Pointer): PByte; inline; begin Result := PByte(PtrUInt(s) + GG_SHIP_OFS_PILOT_RACE); end;
function RangerRaceP(r: Pointer): PByte; inline; begin Result := @TGgRanger(r).Race; end;

function MAPXVal: LongInt; inline; begin Result := PLongInt(P_LangMapX)^; end;
function MAPYVal: LongInt; inline; begin Result := PLongInt(P_LangMapY)^; end;
function LiveGalaxy: Pointer; inline; begin Result := PPointer(P_Galaxy)^; end;

end.
