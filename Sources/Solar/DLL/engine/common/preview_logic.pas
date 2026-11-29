unit preview_logic;
{ Bounded BGRA -> RGB save-preview copy. No game state or graphics API. }
{$mode objfpc}{$H+}{$POINTERMATH ON}
interface
function PreviewOrigin(var X, Y: LongInt; W, H, SrcW, SrcH: LongInt): Boolean;
procedure CopyPreview(Dest: PByte; DestPitch, W, H: LongInt; Source: PByte;
  SourcePitch, SrcW, SrcH, X, Y: LongInt);
implementation
function PreviewOrigin(var X, Y: LongInt; W, H, SrcW, SrcH: LongInt): Boolean;
begin
  Result := (W > 0) and (H > 0) and (SrcW > 0) and (SrcH > 0);
  if not Result then Exit;
  if X > SrcW - W then X := SrcW - W;
  if Y > SrcH - H then Y := SrcH - H;
  if X < 0 then X := 0;
  if Y < 0 then Y := 0;
end;
procedure CopyPreview(Dest: PByte; DestPitch, W, H: LongInt; Source: PByte;
  SourcePitch, SrcW, SrcH, X, Y: LongInt);
var Row, Col, CW, CH: LongInt; S, D: PByte;
begin
  { Validate row sizes using wide arithmetic before touching either allocation. }
  if (Dest = nil) or (Source = nil) or
     not PreviewOrigin(X, Y, W, H, SrcW, SrcH) then Exit;
  if (Int64(DestPitch) < Int64(W) * 3) or
     (Int64(SourcePitch) < Int64(SrcW) * 4) or
     (Int64(DestPitch) * H > High(LongInt)) or
     (Int64(SourcePitch) * SrcH > High(LongInt)) then Exit;
  CW := W; if CW > SrcW then CW := SrcW;
  CH := H; if CH > SrcH then CH := SrcH;
  for Row := 0 to H - 1 do
  begin
    D := Dest + Row * DestPitch;
    FillChar(D^, W * 3, 0);  { deterministic padding if the capture is smaller than the preview }
    if Row >= CH then Continue;
    S := Source + (Y + Row) * SourcePitch + X * 4;
    for Col := 0 to CW - 1 do
    begin
      D[Col * 3] := S[Col * 4 + 2];
      D[Col * 3 + 1] := S[Col * 4 + 1];
      D[Col * 3 + 2] := S[Col * 4];
    end;
  end;
end;
end.
