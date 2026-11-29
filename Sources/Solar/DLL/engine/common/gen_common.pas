unit gen_common;
{ ============================================================================
  Shared glue of the generator entities: Delphi register-convention engine calls as typed
  function pointers, the three real asm thunks (hidden-result Bounds, DynArraySetLength, Delphi
  constructors), x87-faithful RND, field accessors. Transcribed 1:1 from the legacy SolLegacy.lpr;
  the only changes: addresses come from gen_syms variables (asm uses `dword ptr [var]`).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}
{$POINTERMATH ON}

interface

type
  TFnV1    = procedure(a: Pointer); register;
  TFnV2    = procedure(a, b: Pointer); register;
  TFnV2I   = procedure(a: Pointer; b: LongInt); register;
  TFnV3    = procedure(a, b, c: Pointer); register;
  TFnB1    = function(a: Pointer): Boolean; register;
  TFnB2    = function(a, b: Pointer): Boolean; register;
  TFnX1    = function(a: Pointer): Extended; register;
  TFnII_I  = function(a, b: LongInt): LongInt; register;
  TFnIII_I = function(a, b, c: LongInt): LongInt; register;
  TFnIIP_I = function(a, b: LongInt; c: Pointer): LongInt; register;
  TFnPP_P  = function(a, b: Pointer): Pointer; register;
  TFnRandExt = function: Extended; register;
  TFnDynClear = procedure(a, b: Pointer); register;

procedure LogPair(tag: PAnsiChar; a, b: LongInt);
procedure ClearStarsC(c: Pointer); inline;
function FindContainC(tree, pt: Pointer): Pointer; inline;
function CheckOverlapC(a, b: Pointer): Boolean; inline;
function IsDegenerateC(p: Pointer): Boolean; inline;
function ValidateAllC(gal: Pointer): Boolean; inline;
function CalcAreaC(p: Pointer): Extended; inline;
function RecalcRectC(c: Pointer): Extended; inline;
function CalcStarThrC(sz: LongInt): LongInt; inline;
function RandRange0C(hi: LongInt; gal: Pointer): LongInt; inline;
function ShuffleIdxC(v: LongInt): LongInt; inline;
function RandExtC: Extended; inline;
procedure VListClearC(list: Pointer); cdecl;
procedure DynSetLen1(parr, typeInfo: Pointer; n: LongInt); cdecl;
procedure DynLenC(var arr: Pointer; n: LongInt); inline;
procedure DynClrC(var arr: Pointer); inline;
function RND(x: Extended): LongInt;
function IDist(ax, ay, bx, by: Single): LongInt; inline;
function GalGenSeed(g: Pointer): LongInt; inline;
function GalNSec(g: Pointer): LongInt; inline;
function ConLines(c: Pointer): Pointer; inline;
function ConRectX1(c: Pointer): LongInt; inline;
function ConRectY1(c: Pointer): LongInt; inline;
function ConSizeCx(c: Pointer): LongInt; inline;
function ConSizeCy(c: Pointer): LongInt; inline;
procedure SetMAPXVal(v: LongInt); inline;
procedure SetMAPYVal(v: LongInt); inline;

implementation

uses Windows, sol_engine, gg_syms, gg_types, gg_calls;

procedure LogPair(tag: PAnsiChar; a, b: LongInt);
var sa, sb: ShortString;
begin
  Str(a, sa); Str(b, sb);
  GeLog('gen ' + AnsiString(tag) + ' ' + AnsiString(sa) + ' ' + AnsiString(sb));
end;



procedure ClearStarsC(c: Pointer); inline;
begin TFnV1(Pointer(F_ClearStars))(c); end;










function FindContainC(tree, pt: Pointer): Pointer; inline;
begin Result := TFnPP_P(Pointer(F_FindContain))(tree, pt); end;

function CheckOverlapC(a, b: Pointer): Boolean; inline;
begin Result := TFnB2(Pointer(F_CheckOverlap))(a, b); end;

function IsDegenerateC(p: Pointer): Boolean; inline;
begin Result := TFnB1(Pointer(F_IsDegenerate))(p); end;



function ValidateAllC(gal: Pointer): Boolean; inline;
begin Result := TFnB1(Pointer(F_ValidateAll))(gal); end;

function CalcAreaC(p: Pointer): Extended; inline;
begin Result := TFnX1(Pointer(F_CalcArea))(p); end;

function RecalcRectC(c: Pointer): Extended; inline;
begin Result := TFnX1(Pointer(F_RecalcRect))(c); end;

function CalcStarThrC(sz: LongInt): LongInt; inline;
begin Result := TFnII_I(Pointer(F_CalcStarThr))(sz, 1); end;


function RandRange0C(hi: LongInt; gal: Pointer): LongInt; inline;
begin Result := TFnIIP_I(Pointer(F_RandRange))(0, hi, Pointer(PtrUInt(gal) + $5C)); end;

function ShuffleIdxC(v: LongInt): LongInt; inline;
begin Result := TFnIII_I(Pointer(F_ShuffleIndex))(v, 0, 7); end;

function RandExtC: Extended; inline;
begin Result := TFnRandExt(Pointer(F_RandExt))(); end;

{ TList.Clear via VMT slot +8 (self@EAX) -- verified elsewhere in this project
  (rangers_galaxy_map_generation memory note): TList.VMT[2] = Clear. }
procedure VListClearC(list: Pointer); cdecl; assembler;
asm
  mov eax, list
  mov edx, [eax]
  call dword ptr [edx+8]
end;

{ Delphi virtual-constructor call: EAX=metaclass, DL=1 ("allocate"), returns
  the new instance in EAX. Used for both TConstellation.Create and
  TPolygon2D.Create (galaxy_gen.cpp: TConsCreate / TPoly2DCreate). }



{ RTL `Bounds(ALeft,ATop,AWidth,AHeight: Integer): TRect` -- TRect (16 bytes)
  returns via a hidden result pointer that, because it doesn't fit in the 3
  register slots already used by ALeft/ATop/AWidth, is pushed on the stack
  AFTER AHeight (mirrors galaxy_gen.cpp's BoundsRect asm thunk exactly: this
  is a direct transliteration, not a re-derivation, precisely because that
  push order is the one genuinely nonobvious corner of the Delphi ABI here). }

{ DynArraySetLength(@arr, TypeInfo, dims=1, newLen): the RTL helper takes a
  variable number of dimension-size stack args (it's how it supports multi-
  dimensional dynamic arrays), so IT cannot self-clean its stack -- the
  CALLER must. Transliterated from galaxy_gen.cpp's DynLen thunk. }
procedure DynSetLen1(parr, typeInfo: Pointer; n: LongInt); cdecl; assembler;
asm
  push ebx
  push n
  mov  eax, parr
  mov  edx, typeInfo
  mov  ecx, 1
  mov  ebx, dword ptr [F_DynSetLen]
  call ebx
  add  esp, 4
  pop  ebx
end;

procedure DynLenC(var arr: Pointer; n: LongInt); inline;
begin DynSetLen1(@arr, PPointer(P_DYNARR_TI)^, n); end;

procedure DynClrC(var arr: Pointer); inline;
begin TFnDynClear(Pointer(F_DynClear))(@arr, PPointer(P_DYNARR_TI)^); end;

{ ============================================================================
  round-to-nearest-even (matches Delphi's @ROUND under the FPU's inherited,
  unmodified control word -- we run on the game's own thread/FPU state, same
  as galaxy_gen.cpp's RND) and x87 sqrt (FPC's Sqrt on Extended already
  compiles to a plain `fsqrt`, so no thunk is needed for DSQRT).
  ============================================================================ }
function RND(x: Extended): LongInt;
var tmp: Int64;
begin
  asm
    fld   x
    fistp tmp
    fwait
  end;
  Result := LongInt(tmp);
end;

{ rounded Euclidean distance between two (x,y) float pairs -- matches
  galaxy_gen.cpp's idist(): the subtraction and the sum-of-squares happen at
  full Extended (x87-native) precision here, which is what the ORIGINAL game
  code did too (this port's whole reason to exist). }
function IDist(ax, ay, bx, by: Single): LongInt; inline;
var dx, dy: Extended;
begin
  dx := ax - bx;
  dy := ay - by;
  Result := RND(Sqrt(dx * dx + dy * dy));
end;

{ ============================================================================
  Galaxy / TList / TConstellation / TStar field accessors (raw offsets, same
  values as galaxy_gen.cpp's GAL_*/LCOUNT/LBASE/LGET/CON*/STAR* macros).
  ============================================================================ }
function GalGenSeed(g: Pointer): LongInt; inline; begin Result := PLongInt(PtrUInt(g) + $58)^; end;
function GalNSec(g: Pointer): LongInt; inline; begin Result := PLongInt(PtrUInt(g) + $160)^; end;



function ConLines(c: Pointer): Pointer; inline; begin Result := PPointer(PtrUInt(c) + $44)^; end;
function ConRectX1(c: Pointer): LongInt; inline; begin Result := PLongInt(PtrUInt(c) + $2C)^; end;
function ConRectY1(c: Pointer): LongInt; inline; begin Result := PLongInt(PtrUInt(c) + $30)^; end;
function ConSizeCx(c: Pointer): LongInt; inline; begin Result := PLongInt(PtrUInt(c) + $3C)^; end;
function ConSizeCy(c: Pointer): LongInt; inline; begin Result := PLongInt(PtrUInt(c) + $40)^; end;

procedure SetMAPXVal(v: LongInt); inline; begin PLongInt(P_LangMapX)^ := v; end;
procedure SetMAPYVal(v: LongInt); inline; begin PLongInt(P_LangMapY)^ := v; end;

end.
