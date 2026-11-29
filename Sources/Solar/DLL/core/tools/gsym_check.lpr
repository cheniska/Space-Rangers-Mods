program gsym_check;
{ Validates a SolSymbols table against an executable ON DISK (no game needed).
    gsym_check <Rangers.exe> <table.gsym> [allow]
  `allow` = migration mode: a table made for another build is resolved by scan and reported.
  Prints the resolution report; exit code = number of unresolved symbols (0 = clean). }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

uses Windows, gh_symbols;

procedure Log(const who, text: AnsiString);
begin
  WriteLn(text);
end;

function ReadAll(const path: UnicodeString; out buf: PByte; out size: DWORD): Boolean;
var h: THandle; nr: DWORD;
begin
  Result := False; buf := nil; size := 0;
  h := CreateFileW(PWideChar(path), GENERIC_READ, FILE_SHARE_READ, nil, OPEN_EXISTING, 0, 0);
  if h = INVALID_HANDLE_VALUE then Exit;
  size := GetFileSize(h, nil);
  GetMem(buf, size);
  Result := ReadFile(h, buf^, size, nr, nil) and (nr = size);
  CloseHandle(h);
end;

var
  file_: PByte; fsize: DWORD; img: PByte;
  nt, opt, sh, i, nsec, optSize, imgSize, hdrSize, vs, rs, raw, rva: LongWord;
  imageBase: LongWord;
  failed: LongInt;
  allow: Boolean;
begin
  if ParamCount < 2 then
  begin
    WriteLn('usage: gsym_check <exe> <table.gsym> [allow]');
    Halt(2);
  end;
  allow := (ParamCount >= 3) and (ParamStr(3) = 'allow');
  if not ReadAll(UnicodeString(ParamStr(1)), file_, fsize) then
  begin WriteLn('cannot read ', ParamStr(1)); Halt(2); end;
  if (fsize < $200) or (PWord(file_)^ <> $5A4D) then begin WriteLn('not an exe'); Halt(2); end;
  nt := PLongWord(file_ + $3C)^;
  nsec := PWord(file_ + nt + 6)^;
  optSize := PWord(file_ + nt + 20)^;
  opt := nt + 24;
  imageBase := PLongWord(file_ + opt + 28)^;
  imgSize := PLongWord(file_ + opt + 56)^;
  hdrSize := PLongWord(file_ + opt + 60)^;
  sh := opt + optSize;
  GetMem(img, imgSize);
  FillChar(img^, imgSize, 0);
  Move(file_^, img^, hdrSize);
  for i := 0 to nsec - 1 do
  begin
    vs := PLongWord(file_ + sh + i * 40 + 8)^;
    rva := PLongWord(file_ + sh + i * 40 + 12)^;
    rs := PLongWord(file_ + sh + i * 40 + 16)^;
    raw := PLongWord(file_ + sh + i * 40 + 20)^;
    if (rs > 0) and (raw + rs <= fsize) and (rva + rs <= imgSize) then
      Move((file_ + raw)^, (img + rva)^, rs);
  end;
  GsLog := @Log;
  if not GsAttach(img, imageBase) then begin WriteLn('cannot attach the image'); Halt(2); end;
  WriteLn('image: ', ParamStr(1), '  base=', HexStr(imageBase, 8), '  TDS=', HexStr(GsImageTds, 8));
  if not GsLoadTable(UnicodeString(ParamStr(2)), allow) then begin WriteLn('table not loaded'); Halt(2); end;
  failed := GsResolveAll;
  Halt(failed);
end.
