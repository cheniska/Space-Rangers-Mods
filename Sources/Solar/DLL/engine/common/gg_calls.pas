unit gg_calls;
{ Engine-call wrappers shared by the galaxy-map entities (Delphi register convention as typed function
  pointers; addresses come from gg_syms). Transcribed from the legacy GalaxyGrowth.pas. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function ConfigBlockGet(root, name: Pointer): Pointer;
function ConfigGetElNoThrow(blk: Pointer; const path: WideString): Pointer;
function FindNamedObj(root: Pointer; const name: WideString): Pointer;
procedure SetElementText(el, wstr: Pointer);
function TListIndexOfC(l, item: Pointer): LongInt;

procedure TListAddC(l, item: Pointer);
procedure ClearListsC(c: Pointer);
procedure ObjFreeC(x: Pointer);
procedure InitStarsC(c, s: Pointer);
procedure ChainEdgesC(c: Pointer);
procedure BuildDistListC(gal: Pointer);
procedure BuildBoundaryC(gal: Pointer; idx: LongInt);
procedure SetFromRectC(poly, rect: Pointer);
procedure SubdivideC(tree, poly: Pointer);
procedure AddVertexC(poly, a, b: Pointer);
procedure AssignStarsC(gal, tree: Pointer);
procedure BuildConLinesC(c: Pointer);
function TObjectCreateC(cls: Pointer): Pointer;
function TPoly2DCreateC: Pointer;
procedure BoundsRectC(x, y, w, h: LongInt; res: Pointer); cdecl;
function DConstruct(metaClass, ctorAddr: Pointer): Pointer; cdecl;

function TConsCreateC: Pointer;
function TPlanetCreateC: Pointer;
function PtInSectorC(c, pt: Pointer): LongBool;
function PtNearBndC(c, pt: Pointer): LongBool;
function RandIntC(lo, hi: LongInt): LongInt;
procedure GalConTiersC(g: Pointer);
function PlayerShipC: Pointer;
procedure PlanetInitAfterC(p, s: Pointer);
procedure PlanetCalcParamC(p: Pointer);
procedure StarPrepareDayC(s: Pointer);
procedure GalRebuildStarDistC(g: Pointer);
procedure StarInitPropsC(star: Pointer; isStory: Byte);
function SysReallocBstr(pbstr, psz: Pointer; charLen: LongWord): LongInt;
procedure WStrAsg(dstVar: Pointer; src: Pointer);
procedure WStrClr(varP: Pointer);
procedure TListDeleteC(l: Pointer; idx: LongInt);
procedure ShipChangeStateC(ship: Pointer; state: Byte);
procedure OrbitPosC(planet: Pointer; out2: PSingle);
procedure TListClearC(l: Pointer);
procedure FreeMemC(p: Pointer);

implementation

uses gg_syms;

type
  TFnBlockGet = function(root, name: Pointer): Pointer; register;
  TFnGetElRaw = function(blk, path: Pointer; raise_: Byte): Pointer; register;
  TFnFindObj  = function(obj, name: Pointer; flag: LongInt): Pointer; register;
  TFnSetText  = procedure(el, wstr: Pointer); register;
  TFnP1_I     = function(a, b: Pointer): LongInt; register;
  TFnV1       = procedure(a: Pointer); register;
  TFnV2       = procedure(a, b: Pointer); register;
  TFnV2I      = procedure(a: Pointer; b: LongInt); register;
  TFnV3       = procedure(a, b, c: Pointer); register;    { AddVertex: EAX=poly,EDX=@a,ECX=@b }
  TFnB2       = function(a, b: Pointer): Boolean; register;
  TFnII_I     = function(a, b: LongInt): LongInt; register;
  TFnState    = procedure(a: Pointer; b: Byte); register;
  TFnPlayer   = function: Pointer; register;
  TFnRealloc  = function(pbstr, psz: Pointer; charLen: LongWord): LongInt; stdcall;
  TFnP1_V     = procedure(a: Pointer; b: LongInt); register;

function ConfigBlockGet(root, name: Pointer): Pointer;
begin Result := TFnBlockGet(Pointer(F_BlockGet))(root, name); end;

function ConfigGetElNoThrow(blk: Pointer; const path: WideString): Pointer;
begin Result := TFnGetElRaw(Pointer(F_GetEl))(blk, Pointer(path), 0); end;

function FindNamedObj(root: Pointer; const name: WideString): Pointer;
begin Result := TFnFindObj(Pointer(F_FindObj))(root, Pointer(name), 0); end;

procedure SetElementText(el, wstr: Pointer);
begin TFnSetText(Pointer(F_SetText))(el, wstr); end;

function TListIndexOfC(l, item: Pointer): LongInt;
begin Result := TFnP1_I(Pointer(F_TListIndexOf))(l, item); end;

procedure TListAddC(l, item: Pointer);
begin TFnV2(Pointer(F_TListAdd))(l, item); end;

procedure ClearListsC(c: Pointer);
begin TFnV1(Pointer(F_ClearLists))(c); end;

procedure ObjFreeC(x: Pointer);
begin TFnV1(Pointer(F_TObjectFree))(x); end;

procedure InitStarsC(c, s: Pointer);
begin TFnV2(Pointer(F_InitStars))(c, s); end;

procedure ChainEdgesC(c: Pointer);
begin TFnV1(Pointer(F_ChainEdges))(c); end;

procedure BuildDistListC(gal: Pointer);
begin TFnV1(Pointer(F_BuildDistList))(gal); end;

procedure BuildBoundaryC(gal: Pointer; idx: LongInt);
begin TFnV2I(Pointer(F_BuildBoundary))(gal, idx); end;

procedure SetFromRectC(poly, rect: Pointer);
begin TFnV2(Pointer(F_SetFromRect))(poly, rect); end;

procedure SubdivideC(tree, poly: Pointer);
begin TFnV2(Pointer(F_Subdivide))(tree, poly); end;

procedure AddVertexC(poly, a, b: Pointer);
begin TFnV3(Pointer(F_AddVertex))(poly, a, b); end;

procedure AssignStarsC(gal, tree: Pointer);
begin TFnV2(Pointer(F_AssignStars))(gal, tree); end;

procedure BuildConLinesC(c: Pointer);
begin TFnV1(Pointer(F_BuildConLines))(c); end;

{ Delphi virtual-constructor call: EAX=metaclass, DL=1 ("allocate"), returns the new instance in EAX. }
function DConstruct(metaClass, ctorAddr: Pointer): Pointer; cdecl; assembler;
asm
  push ebx
  mov  eax, metaClass
  mov  dl, 1
  mov  ebx, ctorAddr
  call ebx
  pop  ebx
end;

function TObjectCreateC(cls: Pointer): Pointer;
begin Result := DConstruct(cls, Pointer(F_TObjectCreate)); end;

function TPoly2DCreateC: Pointer;
begin Result := DConstruct(PPointer(P_META_POLY)^, Pointer(F_TPoly2DCreate)); end;

{ RTL `Bounds(ALeft,ATop,AWidth,AHeight): TRect` -- the hidden result pointer is pushed AFTER AHeight }
procedure BoundsRectC(x, y, w, h: LongInt; res: Pointer); cdecl; assembler;
asm
  push ebx
  mov  eax, x
  mov  edx, y
  mov  ecx, w
  push h
  push res
  mov  ebx, dword ptr [F_Bounds]
  call ebx
  pop  ebx
end;

function TConsCreateC: Pointer;
begin Result := DConstruct(PPointer(P_META_CONS)^, Pointer(F_TConsCreate)); end;

function TPlanetCreateC: Pointer;
begin Result := DConstruct(PPointer(ADR_TPlanetCls)^, Pointer(F_TPlanetCreate)); end;

function PtInSectorC(c, pt: Pointer): LongBool;
begin Result := TFnB2(Pointer(F_PointInSector))(c, pt); end;

function PtNearBndC(c, pt: Pointer): LongBool;
begin Result := TFnB2(Pointer(F_PointNearBnd))(c, pt); end;

function RandIntC(lo, hi: LongInt): LongInt;
begin Result := TFnII_I(Pointer(F_RandInt))(lo, hi); end;

procedure GalConTiersC(g: Pointer);
begin TFnV1(Pointer(F_GalConTiers))(g); end;

function PlayerShipC: Pointer;
begin Result := TFnPlayer(Pointer(F_Player))(); end;

procedure PlanetInitAfterC(p, s: Pointer);
begin TFnV2(Pointer(F_PlanetInitAfter))(p, s); end;

procedure PlanetCalcParamC(p: Pointer);
begin TFnV1(Pointer(F_PlanetCalcParam))(p); end;

procedure StarPrepareDayC(s: Pointer);
begin TFnV1(Pointer(F_StarPrepareDay))(s); end;

procedure GalRebuildStarDistC(g: Pointer);
begin TFnV1(Pointer(F_GalRebuildStarDist))(g); end;

{ TStar_InitProperties(star, isStory): EAX=star, DL=isStory (byte) }
function DConstructDl(a: Pointer; isStory: Byte; fn: Pointer): Pointer; cdecl; assembler;
asm
  push ebx
  mov  eax, a
  mov  dl,  isStory
  mov  ebx, fn
  call ebx
  pop  ebx
end;

procedure StarInitPropsC(star: Pointer; isStory: Byte);
begin DConstructDl(star, isStory, Pointer(F_StarInitProps)); end;

{ SysReAllocStringLen import thunk (STDCALL(pbstr,psz,charLen), ret 12) called through a typed stdcall pointer }
function SysReallocBstr(pbstr, psz: Pointer; charLen: LongWord): LongInt;
begin Result := TFnRealloc(Pointer(F_SysReallocBstr))(pbstr, psz, charLen); end;

{ @WStrAsg(dstVar, src): (re)allocates *dstVar as an independent copy of src, releasing the old *dstVar }
procedure WStrAsg(dstVar: Pointer; src: Pointer);
begin TFnV2(Pointer(F_WStrAsg))(dstVar, src); end;

procedure WStrClr(varP: Pointer);
begin TFnV1(Pointer(F_WStrClr))(varP); end;

procedure TListDeleteC(l: Pointer; idx: LongInt);
begin TFnP1_V(Pointer(F_TListDelete))(l, idx); end;

{ TShip_ChangeState(ship, state) -- EAX=ship, DL=state (byte) }
procedure ShipChangeStateC(ship: Pointer; state: Byte);
begin TFnState(Pointer(F_ShipChangeState))(ship, state); end;

procedure OrbitPosC(planet: Pointer; out2: PSingle);
begin TFnV2(Pointer(F_GetOrbitPos))(planet, out2); end;


procedure TListClearC(l: Pointer);
begin TFnV1(Pointer(F_TListClear))(l); end;

procedure FreeMemC(p: Pointer);
begin TFnV1(Pointer(F_FreeMem))(p); end;

end.
