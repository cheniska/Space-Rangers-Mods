unit gi_tree;
{ ============================================================================
  gi_tree -- the one place that knows the TObjectGI CONTROL-TREE layout of this build and how to walk it.
  Every entity that touches the live UI tree (panel_tree: ruler portraits; spacezoom: world/HUD split)
  uses these offsets and helpers instead of declaring its own.

  Offsets are compile-time constants of this build; the symbol table's build gate (TDS) vouches for them.
  Nothing here calls into the game: it is plain reads/writes of object fields, so it can be exercised by a
  host test on a synthetic tree.

  Walks are bounded (GI_MAX_SIBLINGS) and every pointer is range-checked, so a half-built tree never loops
  or faults.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

uses Windows;

const
  GI_OFS_CHILD  = $04;   { first child }
  GI_OFS_NEXT   = $10;   { next sibling }
  GI_OFS_PARENT = $14;   { TObjectGI.Parent, GI_MessageLoop.pas }
  GI_OFS_MLOOP  = $18;   { MessageLoop }
  GI_OFS_POS    = $20;   { TPoint LocalPosition (position inside the parent; SetPosition writes it) }
  GI_OFS_W      = $28;   { ClientSize.X }
  GI_OFS_H      = $2C;   { ClientSize.Y }
  GI_OFS_MODEW  = $40;   { Boolean PositionModeW: the control is anchored to the world, not the screen }
  GI_OFS_ACTIVE = $41;   { Boolean Active }
  GI_OFS_SCROLL = $54;   { TPoint ScrollOffset }
  GI_OFS_HITB   = $60;   { TRect HitTestBounds }
  GI_OFS_NAME   = $78;   { WideString ControlName }
  GI_OFS_USERV  = $8C;   { Integer UserValue; TRadioGroupGI tags the two images of an item with it: 0 = unchecked, 1 = checked }
  GI_OFS_LUP    = $B0;   { TObjectGI.LeftButtonUpCallback: TMethod (Code, Data) }
  GI_OFS_BUTTON_PRESSCODE = $1F0; { TGraphButtonGI.OnPressCode (EC_BlockPar pointer) }

  GI_MIN_PTR      = $10000;
  GI_MAX_SIBLINGS = 4096;
  GI_MASK_CAP     = 256;
  GI_WIDEN_CAP    = 64;

type
  PGiRect = ^TRect;
  { decides about one child; ctx is passed through untouched }
  TGiPred = function(c: Pointer; ctx: PtrInt): Boolean;

  TGiMask = record
    n: LongInt;
    p: array[0..GI_MASK_CAP - 1] of Pointer;
  end;

  TGiWiden = record
    n: LongInt;
    p: array[0..GI_WIDEN_CAP - 1] of Pointer;
    r: array[0..GI_WIDEN_CAP - 1] of TRect;
  end;

function GiValid(p: Pointer): Boolean;
function GiFirstChild(o: Pointer): Pointer;
function GiNextSibling(o: Pointer): Pointer;
{ the control name, nil when the object is unnamed }
function GiName(o: Pointer): PWideChar;
function GiWorldAnchored(o: Pointer): Boolean;
function GiActive(o: Pointer): Boolean;
procedure GiSetActive(o: Pointer; v: Boolean);
function GiHitBounds(o: Pointer): PGiRect;
function GiScroll(o: Pointer): PPoint;
{ the control's LocalPosition (read; WRITE it only through the virtual SetPosition, which also redraws) }
function GiLocalPos(o: Pointer): PPoint;
{ the TMessageLoopGI (screen) the control belongs to }
function GiMessageLoop(o: Pointer): Pointer;
{ ClientSize.X / .Y }
function GiWidth(o: Pointer): LongInt;
function GiHeight(o: Pointer): LongInt;

function GiUserValue(o: Pointer): LongInt;
{ the CHECKED-state image child of a RadioGroup (UserValue = 1 and Active), nil when no item is checked; its name is the
  name of the selected item (TRadioGroupGI.SelectItem activates the checked image of the selected item only) }
function GiRadioChecked(group: Pointer): Pointer;

{ does the wide string start with the ansi (ASCII) prefix? }
function GiNameStarts(nm: PWideChar; const prefix: AnsiString): Boolean;

{ deactivate (and remember) the ACTIVE children of Self for which pred is true }
procedure GiMaskIf(Self: Pointer; pred: TGiPred; ctx: PtrInt; var L: TGiMask);
procedure GiUnmask(var L: TGiMask);

{ give the ACTIVE children of Self for which pred is true the bounds rc (remembering the old ones) }
procedure GiWidenIf(Self: Pointer; pred: TGiPred; ctx: PtrInt; const rc: TRect; var W: TGiWiden);
procedure GiUnwiden(var W: TGiWiden);

implementation

function GiValid(p: Pointer): Boolean;
begin
  Result := PtrUInt(p) > GI_MIN_PTR;
end;

function GiFirstChild(o: Pointer): Pointer;
begin
  Result := PPointer(PtrUInt(o) + GI_OFS_CHILD)^;
end;

function GiNextSibling(o: Pointer): Pointer;
begin
  Result := PPointer(PtrUInt(o) + GI_OFS_NEXT)^;
end;

function GiName(o: Pointer): PWideChar;
begin
  Result := PWideChar(PPointer(PtrUInt(o) + GI_OFS_NAME)^);
  if PtrUInt(Result) <= GI_MIN_PTR then Result := nil;
end;

function GiWorldAnchored(o: Pointer): Boolean;
begin
  Result := PByte(PtrUInt(o) + GI_OFS_MODEW)^ <> 0;
end;

function GiActive(o: Pointer): Boolean;
begin
  Result := PByte(PtrUInt(o) + GI_OFS_ACTIVE)^ <> 0;
end;

procedure GiSetActive(o: Pointer; v: Boolean);
begin
  PByte(PtrUInt(o) + GI_OFS_ACTIVE)^ := Ord(v);
end;

function GiHitBounds(o: Pointer): PGiRect;
begin
  Result := PGiRect(PtrUInt(o) + GI_OFS_HITB);
end;

function GiScroll(o: Pointer): PPoint;
begin
  Result := PPoint(PtrUInt(o) + GI_OFS_SCROLL);
end;

function GiLocalPos(o: Pointer): PPoint;
begin
  Result := PPoint(PtrUInt(o) + GI_OFS_POS);
end;

function GiMessageLoop(o: Pointer): Pointer;
begin
  Result := PPointer(PtrUInt(o) + GI_OFS_MLOOP)^;
end;

function GiWidth(o: Pointer): LongInt;
begin
  Result := PLongInt(PtrUInt(o) + GI_OFS_W)^;
end;

function GiHeight(o: Pointer): LongInt;
begin
  Result := PLongInt(PtrUInt(o) + GI_OFS_H)^;
end;

function GiUserValue(o: Pointer): LongInt;
begin
  Result := PLongInt(PtrUInt(o) + GI_OFS_USERV)^;
end;

function GiRadioChecked(group: Pointer): Pointer;
var c: Pointer; guard: LongInt;
begin
  Result := nil;
  if not GiValid(group) then Exit;
  c := GiFirstChild(group);
  guard := 0;
  while GiValid(c) and (guard < GI_MAX_SIBLINGS) do
  begin
    if (GiUserValue(c) = 1) and GiActive(c) then begin Result := c; Exit; end;
    c := GiNextSibling(c);
    Inc(guard);
  end;
end;

function GiNameStarts(nm: PWideChar; const prefix: AnsiString): Boolean;
var i: LongInt;
begin
  Result := False;
  if nm = nil then Exit;
  for i := 1 to Length(prefix) do
    if nm[i - 1] <> WideChar(prefix[i]) then Exit;
  Result := True;
end;

procedure GiMaskIf(Self: Pointer; pred: TGiPred; ctx: PtrInt; var L: TGiMask);
var c: Pointer; guard: LongInt;
begin
  L.n := 0;
  c := GiFirstChild(Self);
  guard := 0;
  while GiValid(c) and (guard < GI_MAX_SIBLINGS) do
  begin
    if GiActive(c) and (L.n < GI_MASK_CAP) and pred(c, ctx) then
    begin
      L.p[L.n] := c; Inc(L.n);
      GiSetActive(c, False);
    end;
    c := GiNextSibling(c);
    Inc(guard);
  end;
end;

procedure GiUnmask(var L: TGiMask);
var i: LongInt;
begin
  for i := 0 to L.n - 1 do GiSetActive(L.p[i], True);
  L.n := 0;
end;

procedure GiWidenIf(Self: Pointer; pred: TGiPred; ctx: PtrInt; const rc: TRect; var W: TGiWiden);
var c: Pointer; guard: LongInt;
begin
  W.n := 0;
  c := GiFirstChild(Self);
  guard := 0;
  while GiValid(c) and (guard < GI_MAX_SIBLINGS) do
  begin
    if GiActive(c) and (W.n < GI_WIDEN_CAP) and pred(c, ctx) then
    begin
      W.p[W.n] := c;
      W.r[W.n] := GiHitBounds(c)^;
      GiHitBounds(c)^ := rc;
      Inc(W.n);
    end;
    c := GiNextSibling(c);
    Inc(guard);
  end;
end;

procedure GiUnwiden(var W: TGiWiden);
var i: LongInt;
begin
  for i := 0 to W.n - 1 do GiHitBounds(W.p[i])^ := W.r[i];
  W.n := 0;
end;

end.
