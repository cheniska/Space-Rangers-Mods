unit map_preview;
{ Clamp the galaxy save-preview crop to the actual captured render target,
  not the possibly larger map panel. DLLSettings.BugFix.MapPreviewBounds. }
{$mode objfpc}{$H+}{$ASMMODE INTEL}{$POINTERMATH ON}
interface
function MapPreview_Install: Boolean;
{$ifdef GE_TESTHOOKS}
function MapPreview_SelfTest: LongInt;
{$endif}
implementation
uses gh_types, gh_client, sol_engine, bugfix, preview_logic, gi_tree;
const
  BUF_WIDTH = $04; BUF_HEIGHT = $08; BUF_PITCH = $0C;
  BUF_PIXELS = $10; BUF_BPP = $1C;  { TGraphBufGR, GAMESOURCE GR_GraphBuf.pas }
var gOrig: Pointer;
{$ifdef GE_TESTHOOKS}
  gTestMode: LongInt = -1;
{$endif}
function Enabled: Boolean; register;
begin
{$ifdef GE_TESTHOOKS}
  if gTestMode >= 0 then Exit(gTestMode = 1);
{$endif}
  Result := BugFixOn(bfMapPreviewBounds);
end;
procedure SafeCopy(Dest: PByte; DestPitch, W, H, X, Y: LongInt; Capture: Pointer); stdcall;
begin
  if not GiValid(Capture) then Exit;
  if PLongInt(PByte(Capture) + BUF_BPP)^ <> 4 then Exit;
  CopyPreview(Dest, DestPitch, W, H, PPointer(PByte(Capture) + BUF_PIXELS)^,
    PLongInt(PByte(Capture) + BUF_PITCH)^, PLongInt(PByte(Capture) + BUF_WIDTH)^,
    PLongInt(PByte(Capture) + BUF_HEIGHT)^, X, Y);
end;
{ BUILD-SPECIFIC FACT (6ADF851C): TfGalaxy2.OnOpen at this call owns
  CaptureBuffer=[ebp-C4], First.X=[ebp-40], First.Y=[ebp-3C].
  Original Delphi converter: EAX=dest EDX=destPitch ECX=source;
  stack [esp+4]=height, +8=width, +12=sourcePitch, callee pops 12.
  Verified against the EXE and source, recorded as MapPreview.capture in facts.src. }
procedure CopyHook; assembler; nostackframe;
asm
  push eax
  push edx
  push ecx
  call Enabled
  test al, al
  pop ecx
  pop edx
  pop eax
  jz @vanilla
  push dword ptr [ebp-$C4]
  push dword ptr [ebp-$3C]
  push dword ptr [ebp-$40]
  push dword ptr [esp+16]
  push dword ptr [esp+24]
  push edx
  push eax
  call SafeCopy
  ret 12
@vanilla:
  jmp dword ptr [gOrig]
end;
function MapPreview_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['SITE_MAP_PREVIEW_COPY', 'F_CopyBgraToRgb24']) then Exit;
  Result := SolHookCallSite(Api, 'MapPreview.Copy', GE_OWNER,
    GeSym('SITE_MAP_PREVIEW_COPY'), GeSym('F_CopyBgraToRgb24'), @CopyHook, @gOrig) = GH_OK;
end;
{$ifdef GE_TESTHOOKS}
function InvokeTest(Dest, Capture: Pointer): Boolean; assembler; nostackframe;
asm
  push ebp
  mov ebp, esp
  sub esp, $C4
  mov [ebp-$C4], edx
  mov dword ptr [ebp-$40], 18
  mov dword ptr [ebp-$3C], 19
  push 32
  push 3
  push 2
  mov edx, 9
  xor ecx, ecx
  call CopyHook
  lea eax, [ebp-$C4]
  cmp eax, esp
  sete al
  mov esp, ebp
  pop ebp
end;
procedure VanillaTest(Dest: PByte; DestPitch: LongInt; Source: Pointer;
  SourcePitch, W, H: LongInt); register;
begin
  if (DestPitch = 9) and (Source = nil) and (SourcePitch = 32) and (W = 3) and (H = 2) then
    Dest^ := $A5;
end;
function MapPreview_SelfTest: LongInt;
var Capture: array[0..39] of Byte; S: array[0..191] of Byte;
  D: array[0..19] of Byte; I: LongInt; Saved: Pointer;
begin
  Result := 0; Saved := gOrig;
  FillChar(Capture, SizeOf(Capture), 0);
  PLongInt(@Capture[BUF_WIDTH])^ := 8; PLongInt(@Capture[BUF_HEIGHT])^ := 6;
  PLongInt(@Capture[BUF_PITCH])^ := 32; PLongInt(@Capture[BUF_BPP])^ := 4;
  PPointer(@Capture[BUF_PIXELS])^ := @S[0];
  for I := 0 to High(S) do S[I] := I;
  FillChar(D, SizeOf(D), $EF);
  try
    gTestMode := 1;
    if not InvokeTest(@D[1], @Capture[0]) then Inc(Result);
    if (D[0] <> $EF) or (D[19] <> $EF) then Inc(Result);
    { crop (18,19) clamps to (5,4); final pixel is source (7,5) }
    if (D[1] <> S[4*32+5*4+2]) or (D[18] <> S[5*32+7*4]) then Inc(Result);
    gTestMode := 0; gOrig := @VanillaTest;
    if not InvokeTest(@D[1], @Capture[0]) then Inc(Result);
    if D[1] <> $A5 then Inc(Result);
  finally gTestMode := -1; gOrig := Saved; end;
end;
{$endif}
end.
