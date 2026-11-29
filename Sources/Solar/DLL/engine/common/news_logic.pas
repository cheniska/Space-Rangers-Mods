unit news_logic;
{ ============================================================================
  news_logic -- the PURE rules of news_filter (no game, host-testable):
    * the clan variant of a news key:  GalaxyNews.<rest>  ->  GalaxyNewsPirate.<rest>;
    * the regime variant of a planet news key (economic events):  GalaxyNews.Planet.<rest>  ->  GalaxyNewsRegime.<RegimeTag>.Planet.<rest>,
    and the same key without the variant digit (NeedFood2 -> NeedFood);
    * the set of galaxy arms (clusters) whose news are hidden (a 16-bit mask, arm = floor(star X / stride));
    * does a news text mention a star by its name (whole word), and the verdict for a text that names stars of several arms.
  The game side (hooks, the engine's text lookup and message queue) is entity\news_filter.
  ============================================================================ }

{$mode objfpc}{$H+}

interface

const
  NEWS_PREFIX      = 'GalaxyNews.';
  NEWS_PREFIX_CLAN = 'GalaxyNewsPirate.';
  NEWS_PREFIX_PLANET = 'GalaxyNews.Planet.';
  NEWS_PREFIX_REGIME = 'GalaxyNewsRegime.';
  NEWS_MAX_ARM     = 15;     { arms 0..15 (Constellations.GalaxyArmCount is clamped to 16) }

{ the clan key of a news key ('' = not a GalaxyNews.* key) }
function NewsClanKey(const key: WideString): WideString;

{ the regime key of a planet news key ('' = not a GalaxyNews.Planet.* key or no tag) }
function NewsRegimeKey(const key, tag: WideString): WideString;
{ the key without its trailing variant digits ('' = no digit to strip) }
function NewsStripVariant(const key: WideString): WideString;
{ the tag of a vanilla regime 0..4 ('' for any other number) }
function NewsVanillaTag(slot: LongInt): WideString;

{ the mask bit of an arm (0 for an arm outside 0..NEWS_MAX_ARM) }
function NewsArmBit(arm: LongInt): Word;
{ the arm of a star: floor(x / stride); -1 when the stride is not positive }
function NewsArmOfX(x: Double; stride: LongInt): LongInt;
{ the text names `name` as a whole word (the neighbours are not letters/digits); names shorter than 3 chars never match }
function NewsMentions(const text, name: WideString): Boolean;
{ hidden-arm stars were named and no visible-arm star was: the news is dropped }
function NewsHideVerdict(hiddenHit, visibleHit: Boolean): Boolean;

implementation

function NewsClanKey(const key: WideString): WideString;
begin
  if Copy(key, 1, Length(NEWS_PREFIX)) = NEWS_PREFIX then
    Result := NEWS_PREFIX_CLAN + Copy(key, Length(NEWS_PREFIX) + 1, MaxInt)
  else
    Result := '';
end;

function NewsRegimeKey(const key, tag: WideString): WideString;
begin
  if (tag <> '') and (Copy(key, 1, Length(NEWS_PREFIX_PLANET)) = NEWS_PREFIX_PLANET) then
    Result := NEWS_PREFIX_REGIME + tag + '.' + Copy(key, Length(NEWS_PREFIX) + 1, MaxInt)
  else
    Result := '';
end;

function NewsStripVariant(const key: WideString): WideString;
var n: LongInt;
begin
  n := Length(key);
  while (n > 0) and (key[n] >= '0') and (key[n] <= '9') do Dec(n);
  if (n = Length(key)) or (n = 0) then Result := '' else Result := Copy(key, 1, n);
end;

function NewsVanillaTag(slot: LongInt): WideString;
begin
  case slot of
    0: Result := 'Anarchy';
    1: Result := 'Dictatorship';
    2: Result := 'Monarchy';
    3: Result := 'Republic';
    4: Result := 'Democracy';
  else Result := '';
  end;
end;

function NewsArmBit(arm: LongInt): Word;
begin
  if (arm < 0) or (arm > NEWS_MAX_ARM) then Result := 0
  else Result := Word(1) shl arm;
end;

function NewsArmOfX(x: Double; stride: LongInt): LongInt;
begin
  if stride <= 0 then begin Result := -1; Exit; end;
  Result := Trunc(x / stride);
  if (x < 0) and (Result * Double(stride) > x) then Dec(Result);   { floor for negatives }
end;

function IsWordChar(c: WideChar): Boolean;
begin
  Result := ((c >= '0') and (c <= '9')) or ((c >= 'A') and (c <= 'Z')) or ((c >= 'a') and (c <= 'z'))
            or (c = '_') or (Ord(c) >= $00C0);
end;

function NewsMentions(const text, name: WideString): Boolean;
var p, ln, lt, from: LongInt; before, after: WideChar;
begin
  Result := False;
  ln := Length(name); lt := Length(text);
  if (ln < 3) or (lt < ln) then Exit;
  from := 1;
  while from <= lt - ln + 1 do
  begin
    p := Pos(name, Copy(text, from, MaxInt));
    if p = 0 then Exit;
    p := p + from - 1;
    if p > 1 then before := text[p - 1] else before := ' ';
    if p + ln <= lt then after := text[p + ln] else after := ' ';
    if (not IsWordChar(before)) and (not IsWordChar(after)) then begin Result := True; Exit; end;
    from := p + 1;
  end;
end;

function NewsHideVerdict(hiddenHit, visibleHit: Boolean): Boolean;
begin
  Result := hiddenHit and (not visibleHit);
end;

end.
