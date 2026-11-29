program layout_test;
{ Test bench for gen_layout_sim.
  layout_test W H N seeds [candidates] [maxRelax] [lo*100] [hi*100] [img.ppm]
  Prints success rate, attempts, relax iterations, time and area spread. }
{$mode objfpc}{$H+}
uses SysUtils, Windows, gen_layout_sim;

var
  W, H, N, seeds, cand, relax, lo, hi, sd, okc, cleanc, i, j, k, x, y, maxAtt, sumAtt, sumRel: LongInt;
  imgPath: string;
  P: TLSParams; R: TLSResult;
  t0, t1, tot, maxT: QWord;
  mn, mx, sumMn, sumMx, worstMn, worstMx, avg: Double;
  f: file;
  px: array of Byte;
  col: LongInt;

function Hash(a: LongInt): LongInt;
begin Result := (a * 2654435761) and $7FFFFFFF; end;

procedure DumpImg(const path: string; const R: TLSResult; scale: LongInt);
var iw, ih, xx, yy, o, c: LongInt; hdr: string; b: array[0..2] of Byte; ss: AnsiString;
    function SetPx(ax, ay: LongInt; r, g, bb: Byte): Boolean;
    begin
      Result := False;
      if (ax < 0) or (ay < 0) or (ax >= iw) or (ay >= ih) then Exit;
      px[(ay * iw + ax) * 3] := r; px[(ay * iw + ax) * 3 + 1] := g; px[(ay * iw + ax) * 3 + 2] := bb;
    end;
    procedure Line(x1, y1, x2, y2: Double);
    var st, q: LongInt; d: Double;
    begin
      d := Sqrt(Sqr(x2 - x1) + Sqr(y2 - y1)) * scale;
      st := Trunc(d) + 1;
      for q := 0 to st do SetPx(Round((x1 + (x2 - x1) * q / st) * scale), Round((y1 + (y2 - y1) * q / st) * scale), 0, 0, 0);
    end;
var p2, p3: LongInt;
begin
  iw := W * scale; ih := H * scale;
  SetLength(px, iw * ih * 3);
  for yy := 0 to ih - 1 do
    for xx := 0 to iw - 1 do
    begin
      c := R.owner[(yy div scale div LS_CELL) * R.cols + (xx div scale div LS_CELL)];
      o := Hash(c + 7);
      SetPx(xx, yy, 90 + (o and 127), 90 + ((o shr 7) and 127), 90 + ((o shr 14) and 127));
    end;
  for c := 0 to N - 1 do
  begin
    for p2 := 0 to R.poly[c].n - 1 do
    begin
      p3 := (p2 + 1) mod R.poly[c].n;
      Line(R.poly[c].v[p2].x, R.poly[c].v[p2].y, R.poly[c].v[p3].x, R.poly[c].v[p3].y);
    end;
    for yy := -2 to 2 do for xx := -2 to 2 do
      SetPx(Round(R.cx[c] * scale) + xx, Round(R.cy[c] * scale) + yy, 255, 0, 0);
  end;
  AssignFile(f, path); Rewrite(f, 1);
  ss := 'P6' + #10 + IntToStr(iw) + ' ' + IntToStr(ih) + #10 + '255' + #10;
  BlockWrite(f, ss[1], Length(ss));
  BlockWrite(f, px[0], Length(px));
  CloseFile(f);
end;

begin
  if ParamCount < 4 then begin WriteLn('usage: W H N seeds [cand] [relax] [lo] [hi] [img]'); Halt(1); end;
  W := StrToInt(ParamStr(1)); H := StrToInt(ParamStr(2)); N := StrToInt(ParamStr(3)); seeds := StrToInt(ParamStr(4));
  cand := 6; relax := 25; lo := 50; hi := 160; imgPath := '';
  if ParamCount >= 5 then cand := StrToInt(ParamStr(5));
  if ParamCount >= 6 then relax := StrToInt(ParamStr(6));
  if ParamCount >= 7 then lo := StrToInt(ParamStr(7));
  if ParamCount >= 8 then hi := StrToInt(ParamStr(8));
  if ParamCount >= 9 then imgPath := ParamStr(9);
  okc := 0; cleanc := 0; maxAtt := 0; sumAtt := 0; sumRel := 0; tot := 0; maxT := 0;
  sumMn := 0; sumMx := 0; worstMn := 1E30; worstMx := 0;
  for sd := 1 to seeds do
  begin
    P.MapX := W; P.MapY := H; P.NSec := N;
    if N >= 20 then P.StoryIdx := 19 else P.StoryIdx := N - 1;
    P.PlayerRace := sd mod 5;
    P.Seed := QWord(sd) * 7919;
    P.AreaLo := lo / 100; P.AreaHi := hi / 100; P.StoryLo := 0.25;
    P.Candidates := cand; P.MaxAttempts := 300; P.MaxRelax := relax;
    t0 := GetTickCount64;
    R := Default(TLSResult);
    if LSGenerate(P, R) then
    begin
      Inc(okc);
      if R.clean then Inc(cleanc);
      avg := Double(W) * H / N;
      mn := R.minArea / avg; mx := R.maxArea / avg;
      sumMn := sumMn + mn; sumMx := sumMx + mx;
      if mn < worstMn then worstMn := mn;
      if mx > worstMx then worstMx := mx;
      Inc(sumAtt, R.attempts); Inc(sumRel, R.relaxIters);
      if R.attempts > maxAtt then maxAtt := R.attempts;
      if (imgPath <> '') and (sd = 1) then DumpImg(imgPath, R, 4);
    end
    else WriteLn('seed ', sd, ' FAILED  bad=', R.nBad, ' shape=', R.nShape, ' cross=', R.nCross, ' band=', R.nBand);
    t1 := GetTickCount64;
    tot := tot + (t1 - t0); if t1 - t0 > maxT then maxT := t1 - t0;
  end;
  WriteLn(Format('%dx%d n=%d cand=%d relax=%d band=%.2f..%.2f : ok %d/%d clean %d  attempts avg %.2f max %d  relax avg %.2f  ms avg %.2f max %d  minA %.2f (worst %.2f) maxA %.2f (worst %.2f)',
    [W, H, N, cand, relax, lo / 100, hi / 100, okc, seeds, cleanc, sumAtt / (okc + 0.0001), maxAtt, sumRel / (okc + 0.0001),
     tot / seeds, maxT, sumMn / (okc + 0.0001), worstMn, sumMx / (okc + 0.0001), worstMx]));
end.
