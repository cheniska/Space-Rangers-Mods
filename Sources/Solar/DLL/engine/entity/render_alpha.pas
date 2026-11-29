unit render_alpha;
{ A guarded alternative for the one OKGF palette-alpha call in GR_Main.
  Mode 0: original. Mode 1: fast for eligible separate buffers.
  Mode 2: render with the original and compare against the fast result. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$L ../out/render_alpha_fast.obj}

interface

procedure RenderAlpha_LoadConfig;
function RenderAlpha_Report: AnsiString;
function RenderAlpha_TestInstall: Boolean;

implementation

uses Windows, SysUtils, gh_types, gh_client, sol_engine, sol_lang;

type
  TAlphaFn = procedure(dest: Pointer; destPitch, destX, destY: LongInt;
    source: Pointer; sourcePitch, sourceX, sourceY, width, height: LongInt;
    palette: Pointer); cdecl;

procedure alpha_fast_init; cdecl; external name 'alpha_fast_init';
procedure alpha_fast_16(dest: Pointer; destPitch, destX, destY: LongInt;
    source: Pointer; sourcePitch, sourceX, sourceY, width, height: LongInt;
    palette: Pointer); cdecl; external name 'alpha_fast_16';

const
  SCRATCH_SIDE = 512;

var
  gOriginal: Pointer = nil;
  gInstalled: Boolean = False;
  gTried: Boolean = False;
  gMode: LongInt = 0;
  gRenderTid: DWORD = 0;
  gCalls, gEligible, gFast, gVerified, gMismatches: Int64;

function Eligible(dest: Pointer; destPitch, destX, destY: LongInt;
  source: Pointer; sourcePitch, sourceX, sourceY, width, height: LongInt;
  palette: Pointer): Boolean;
var s0, s1, d0, d1, p0, p1: Int64;
begin
  Result := False;
  if (dest = nil) or (source = nil) or (palette = nil) or
     (width <= 0) or (height <= 0) or (width > SCRATCH_SIDE) or
     (height > SCRATCH_SIDE) or (Int64(width) * height < 256) or
     (destPitch <= 0) or (sourcePitch <= 0) or
     (destX < 0) or (destY < 0) or (sourceX < 0) or (sourceY < 0) or
     ((Int64(destX) + width) * 2 > destPitch) or
     (Int64(sourceX) + width > sourcePitch) then Exit;
  s0 := Int64(PtrUInt(source)) + Int64(sourceY) * sourcePitch + sourceX;
  s1 := s0 + Int64(height - 1) * sourcePitch + width;
  d0 := Int64(PtrUInt(dest)) + Int64(destY) * destPitch + Int64(destX) * 2;
  d1 := d0 + Int64(height - 1) * destPitch + Int64(width) * 2;
  p0 := Int64(PtrUInt(palette)); p1 := p0 + 1024;
  Result := (s1 <= d0) or (d1 <= s0);
  Result := Result and ((p1 <= d0) or (d1 <= p0));
end;

procedure HkAlpha(dest: Pointer; destPitch, destX, destY: LongInt;
  source: Pointer; sourcePitch, sourceX, sourceY, width, height: LongInt;
  palette: Pointer); cdecl;
var y, rowBytes: LongInt; d, q, scratch: PByte; equal: Boolean;
begin
  if (gMode = 0) or (GetCurrentThreadId <> gRenderTid) then
  begin
    TAlphaFn(gOriginal)(dest, destPitch, destX, destY,
      source, sourcePitch, sourceX, sourceY, width, height, palette);
    Exit;
  end;
  Inc(gCalls);
  if not Eligible(dest, destPitch, destX, destY,
      source, sourcePitch, sourceX, sourceY, width, height, palette) then
  begin
    TAlphaFn(gOriginal)(dest, destPitch, destX, destY,
      source, sourcePitch, sourceX, sourceY, width, height, palette);
    Exit;
  end;
  Inc(gEligible);
  if gMode = 1 then
  begin
    Inc(gFast);
    alpha_fast_16(dest, destPitch, destX, destY,
      source, sourcePitch, sourceX, sourceY, width, height, palette);
    Exit;
  end;
  rowBytes := width * 2;
  scratch := HeapAlloc(GetProcessHeap, 0, rowBytes * height);
  if scratch = nil then
  begin
    TAlphaFn(gOriginal)(dest, destPitch, destX, destY,
      source, sourcePitch, sourceX, sourceY, width, height, palette);
    Exit;
  end;
  try
    d := PByte(PtrUInt(dest) + PtrUInt(destY) * PtrUInt(destPitch) + PtrUInt(destX) * 2);
    for y := 0 to height - 1 do
      Move(PByte(PtrUInt(d) + PtrUInt(y) * PtrUInt(destPitch))^,
        PByte(PtrUInt(scratch) + PtrUInt(y) * PtrUInt(rowBytes))^, rowBytes);
    alpha_fast_16(scratch, rowBytes, 0, 0,
      source, sourcePitch, sourceX, sourceY, width, height, palette);
    TAlphaFn(gOriginal)(dest, destPitch, destX, destY,
      source, sourcePitch, sourceX, sourceY, width, height, palette);
    equal := True;
    for y := 0 to height - 1 do
    begin
      q := PByte(PtrUInt(scratch) + PtrUInt(y) * PtrUInt(rowBytes));
      if not CompareMem(Pointer(PtrUInt(d) + PtrUInt(y) * PtrUInt(destPitch)), q, rowBytes) then
      begin equal := False; Break; end;
    end;
    Inc(gVerified);
    if not equal then
    begin
      Inc(gMismatches);
      if gMismatches <= 8 then
        GeLog('RENDER_ALPHA mismatch w=' + IntToStr(width) + ' h=' + IntToStr(height) +
          ' row=' + IntToStr(y));
    end;
  finally
    HeapFree(GetProcessHeap, 0, scratch);
  end;
end;

function RenderAlpha_TestInstall: Boolean;
begin
  if not gTried then
  begin
    gTried := True;
    if GeSymsOk(['RenderAlpha.DrawCall', 'RenderAlpha.ImportThunk']) then
    begin
      alpha_fast_init;
      gInstalled := SolHookCallSite(Api, 'RenderAlpha.PaletteBlit', GE_OWNER,
        GeSym('RenderAlpha.DrawCall'), GeSym('RenderAlpha.ImportThunk'),
        @HkAlpha, @gOriginal) = GH_OK;
    end;
    if gInstalled then GeLog('RENDER_ALPHA installed: palette blit call')
    else GeLog('RENDER_ALPHA unavailable: call hook not installed');
  end;
  Result := gInstalled;
end;

procedure RenderAlpha_LoadConfig;
var m: LongInt;
begin
  m := LangGetInt('DLLSettings.NextDay.RenderAlphaMode', 0);
  if (m < 0) or (m > 2) then m := 0;
  gMode := 0;
  gRenderTid := GetCurrentThreadId;
  if (m > 0) and not RenderAlpha_TestInstall then Exit;
  gMode := m;
  GeLog('RENDER_ALPHA mode=' + IntToStr(gMode));
end;

function RenderAlpha_Report: AnsiString;
begin
  Result := '';
  if gMode = 0 then Exit;
  Result := 'RENDER_ALPHA mode=' + IntToStr(gMode) +
    ' calls=' + IntToStr(gCalls) + ' eligible=' + IntToStr(gEligible) +
    ' fast=' + IntToStr(gFast) + ' verified=' + IntToStr(gVerified) +
    ' mismatches=' + IntToStr(gMismatches);
  gCalls := 0; gEligible := 0; gFast := 0; gVerified := 0; gMismatches := 0;
end;

end.
