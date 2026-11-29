unit portrait_filter_logic;
{ Pure portrait permissions. Identity is the resource base, never a position in
  a merged list. A disabled/unloaded mod must not erase its saved preferences. }
{$mode objfpc}{$H+}
interface
type
  TPortraitEntry = record
    Key, Category, Roles, Source, ImageId: WideString; { ImageId includes GI+GAI file ranges }
    Enabled, Protected, Playable: Boolean;
  end;
  TPortraitEntries = array of TPortraitEntry;
function PortraitFind(const entries: TPortraitEntries; const key: WideString): LongInt;
function PortraitEnabledCount(const entries: TPortraitEntries; const category: WideString): LongInt;
{ False means rejected: unknown identity, player selection, or last of race. }
function PortraitSet(var entries: TPortraitEntries; index: LongInt; enabled: Boolean): Boolean;
procedure PortraitSetCategory(var entries: TPortraitEntries; const category: WideString; enabled: Boolean);
function PortraitSetSource(var entries: TPortraitEntries; const source: WideString;
  playerView, enabled: Boolean): Boolean;
procedure PortraitRepair(var entries: TPortraitEntries);
function PortraitSource(const filename: WideString): WideString;
function PortraitFamily(const key: WideString): WideString;
function PortraitRepresentative(const entries: TPortraitEntries; index: LongInt): LongInt;
function PortraitVisibleInView(const entries: TPortraitEntries; index: LongInt; playerView: Boolean): Boolean;
{ Maps a forbidden portrait onto an enabled one of the SAME category. Prefer
  its ordinary role pool; a race with only one face still has a valid fallback.
  Does not assign PortraitFaceId or otherwise change simulation state. }
function PortraitReplacement(const entries: TPortraitEntries; index: LongInt;
  const role: WideString): LongInt;
implementation
function PortraitSetSource(var entries: TPortraitEntries; const source: WideString;
  playerView, enabled: Boolean): Boolean;
var i: LongInt;
begin
  Result := True;
  for i := High(entries) downto 0 do
    if (entries[i].Source=source) and (entries[i].Playable=playerView) then
      if not PortraitSet(entries,i,enabled) then Result := False;
end;
function PortraitFind(const entries: TPortraitEntries; const key: WideString): LongInt;
var i: LongInt;
begin
  for i := 0 to High(entries) do if entries[i].Key = key then Exit(i);
  Result := -1;
end;
function PortraitEnabledCount(const entries: TPortraitEntries; const category: WideString): LongInt;
var i: LongInt;
begin
  Result := 0;
  for i := 0 to High(entries) do
    if (entries[i].Category = category) and entries[i].Enabled then Inc(Result);
end;
function PortraitRepresentative(const entries: TPortraitEntries; index: LongInt): LongInt;
var i: LongInt;
begin
  Result := index;
  if (index < 0) or (index > High(entries)) or (entries[index].ImageId = '') then Exit;
  for i := 0 to index-1 do
    if entries[i].ImageId = entries[index].ImageId then Exit(i);
end;
function SameImage(const entries: TPortraitEntries; a,b: LongInt): Boolean;
begin
  Result := (a=b) or ((entries[a].ImageId <> '') and (entries[a].ImageId=entries[b].ImageId));
end;
function PortraitVisibleInView(const entries: TPortraitEntries; index: LongInt; playerView: Boolean): Boolean;
var i: LongInt;
begin
  Result := False;
  if (index < 0) or (index > High(entries)) then Exit;
  if entries[index].Playable <> playerView then Exit;
  for i := 0 to index-1 do
    if (entries[i].Playable=playerView) and SameImage(entries,i,index) then Exit;
  Result := True;
end;
function PortraitFamily(const key: WideString): WideString;
var i: LongInt;
const names: array[0..7] of WideString = ('Maloc','Peleng','People','Fei','Gaal','Blazer','Keller','Terron');
begin
  for i := 0 to High(names) do
    if Copy(key,1,Length(names[i])+1) = '2'+names[i] then Exit(names[i]);
  if Pos('Klissan',key)>0 then Exit('Klissan');
  Result := Copy(key,2,Length(key));
  while (Result <> '') and (Result[Length(Result)] in ['0'..'9']) do Delete(Result,Length(Result),1);
end;
function PortraitSet(var entries: TPortraitEntries; index: LongInt; enabled: Boolean): Boolean;
var i, j, target, remaining, playableCount, roleCount: LongInt;
begin
  Result := False;
  if (index < 0) or (index > High(entries)) then Exit;
  if not enabled then
  begin
    for target := 0 to High(entries) do
    if SameImage(entries,target,index) then
    begin
      if entries[target].Protected then Exit;
      if not entries[target].Enabled then Continue;
      remaining := 0; playableCount := 0;
      for i := 0 to High(entries) do
        if not SameImage(entries,i,index) and entries[i].Enabled and
          (entries[i].Category = entries[target].Category) then
        begin
          Inc(remaining);
          if entries[i].Playable then Inc(playableCount);
        end;
      if remaining=0 then Exit;
      if entries[target].Playable and (playableCount=0) then Exit;
    { Every role advertised by this race must keep an eligible image. One
      image can cover several roles; check each independently across ALL mods. }
      for j := 1 to Length(entries[target].Roles) do
      begin
        if Pos(entries[target].Roles[j], 'RWPTLDBN') = 0 then Continue;
        roleCount := 0;
        for i := 0 to High(entries) do
          if not SameImage(entries,i,index) and entries[i].Enabled and
            (entries[i].Category = entries[target].Category) and
            (Pos(entries[target].Roles[j], entries[i].Roles) > 0) then Inc(roleCount);
        if roleCount = 0 then Exit;
      end;
    end;
  end;
  for i := 0 to High(entries) do
    if SameImage(entries,i,index) then entries[i].Enabled := enabled;
  Result := True;
end;
procedure PortraitRepair(var entries: TPortraitEntries);
var desired: array of Boolean; i: LongInt;
begin
  { Reapply exclusions through exactly the same coverage rules as clicks. }
  SetLength(desired, Length(entries));
  for i := 0 to High(entries) do
  begin desired[i] := entries[i].Enabled; entries[i].Enabled := True; end;
  for i := High(entries) downto 0 do
    if not desired[i] then PortraitSet(entries,i,False);
end;
function PortraitSource(const filename: WideString): WideString;
var s, low: WideString; i, start: LongInt;
begin
  s := filename;
  for i := 1 to Length(s) do if s[i] = '\' then s[i] := '/';
  low := s;
  for i := 1 to Length(low) do
    if low[i] in ['A'..'Z'] then low[i] := WideChar(Ord(low[i])+32);
  if Copy(low,1,5) = 'mods/' then start := 6
  else begin start := Pos('/mods/',low); if start = 0 then Exit(''); Inc(start,6); end;
  { Mods / collection / module / resource or package. }
  i := start;
  while (i <= Length(s)) and (s[i] <> '/') do Inc(i);
  start := i+1; i := start;
  while (i <= Length(s)) and (s[i] <> '/') do Inc(i);
  Result := Copy(s,start,i-start);
end;
procedure PortraitSetCategory(var entries: TPortraitEntries; const category: WideString; enabled: Boolean);
var i: LongInt;
begin
  for i := High(entries) downto 0 do
    if entries[i].Category = category then PortraitSet(entries, i, enabled);
end;
function PortraitReplacement(const entries: TPortraitEntries; index: LongInt;
  const role: WideString): LongInt;
var i, fallback, count, ordinal: LongInt; wanted: WideString;
begin
  Result := index;
  if (index < 0) or (index > High(entries)) then Exit;
  if entries[index].Enabled or entries[index].Protected then Exit;
  wanted := role;
  if (wanted='') and ((entries[index].Roles='B') or (entries[index].Roles='N')) then
    wanted := entries[index].Roles;
  fallback := -1; count := 0;
  for i := 0 to High(entries) do
    if (entries[i].Category = entries[index].Category) and entries[i].Enabled then
    begin
      if fallback < 0 then fallback := i;
      if (wanted = '') or (Pos(wanted, entries[i].Roles) > 0) then Inc(count);
    end;
  if count = 0 then
  begin
    if (wanted = '') and (fallback >= 0) then Result := fallback;
    Exit;
  end;
  ordinal := index mod count;
  for i := 0 to High(entries) do
    if (entries[i].Category = entries[index].Category) and entries[i].Enabled and
      ((wanted = '') or (Pos(wanted, entries[i].Roles) > 0)) then
    begin
      if ordinal = 0 then Exit(i);
      Dec(ordinal);
    end;
end;
end.
