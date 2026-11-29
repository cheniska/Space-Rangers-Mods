unit portcheck_logic;
{ ============================================================================
  portcheck_logic -- PURE rules of the NextDay-port data self-check (no game access, host-tested).
  The ports read the engine's owner-mask tables through two helpers (coalition mask, pirate-clan mask). A helper that reads
  the wrong cell silently changes game behaviour (seen: warriors never kept their route on Human/Maloc/Peleng planets), so at
  the first use the helpers are evaluated for all 8 owner ids and the result is compared with the known table of this build.
  Any difference = the ports stay OFF (the original code runs), the details go to SolHook.log, and the player gets a warning
  that asks for a bug report (portcheck text below; Lang DLLSettings.Warnings.PortSelfCheck overrides it).
  ============================================================================ }

{$mode objfpc}{$H+}

interface

const
  { owner ids: 0 Maloc, 1 Peleng, 2 Human, 3 Feyan, 4 Gaal, 5 Dominator, 6 Uninhabited, 7 Pirate }
  EXPECT_COALITION_MASK  = $1F;     { owners 0..4 }
  EXPECT_PIRATECLAN_MASK = $80;     { owner 7 }
  WARNING_LANG_KEY = 'DLLSettings.Warnings.PortSelfCheck';

{ bit o of coalitionBits / clanBits = the helper answered YES for owner id o. '' = identical to the expected tables;
  otherwise one line per differing owner (CRLF-separated), naming the table, the owner, what was read and what is expected }
function MaskProblems(coalitionBits, clanBits: Byte): AnsiString;

{ the built-in player warning (Russian + English in one text) }
function DefaultWarningText: WideString;

implementation

const
  OwnerName: array[0..7] of AnsiString = ('Maloc', 'Peleng', 'Human', 'Feyan', 'Gaal', 'Dominator', 'Uninhabited', 'Pirate');

function N1(v: LongInt): AnsiString;
var s: ShortString;
begin Str(v, s); Result := AnsiString(s); end;

function YesNo(b: Boolean): AnsiString;
begin if b then Result := 'YES' else Result := 'NO'; end;

procedure Compare(const table: AnsiString; got, expect: Byte; var res: AnsiString);
var o: LongInt; g, e: Boolean;
begin
  for o := 0 to 7 do
  begin
    g := ((got shr o) and 1) <> 0;
    e := ((expect shr o) and 1) <> 0;
    if g <> e then
      res := res + table + ': owner ' + N1(o) + ' (' + OwnerName[o] + ') reads ' + YesNo(g) + ', expected ' + YesNo(e) + #13#10;
  end;
end;

function MaskProblems(coalitionBits, clanBits: Byte): AnsiString;
begin
  Result := '';
  Compare('PlanetOwnerMasks.Coalition', coalitionBits, EXPECT_COALITION_MASK, Result);
  Compare('PlanetOwnerMasks.PirateClan', clanBits, EXPECT_PIRATECLAN_MASK, Result);
end;

function DefaultWarningText: WideString;
begin
  Result :=
    #$0412#$041D#$0418#$041C#$0410#$041D#$0418#$0415 + ': SolEngine - ' +
    #$0441#$0430#$043C#$043E#$043F#$0440#$043E#$0432#$0435#$0440#$043A#$0430 + ' NextDay ' +
    #$043D#$0435 + ' ' + #$043F#$0440#$043E#$0439#$0434#$0435#$043D#$0430 + '. ' +
    #$0423#$0441#$043A#$043E#$0440#$0435#$043D#$043D#$044B#$0435 + ' ' + #$043F#$043E#$0440#$0442#$044B + ' ' +
    #$043E#$0442#$043A#$043B#$044E#$0447#$0435#$043D#$044B + ', ' + #$0438#$0433#$0440#$0430 + ' ' +
    #$0440#$0430#$0431#$043E#$0442#$0430#$0435#$0442 + ' ' + #$043F#$043E + '-' + #$0432#$0430#$043D#$0438#$043B#$044C#$043D#$043E#$043C#$0443 + '. ' +
    #$041F#$043E#$0436#$0430#$043B#$0443#$0439#$0441#$0442#$0430 + ', ' + #$043E#$0442#$043F#$0440#$0430#$0432#$044C#$0442#$0435 + ' ' +
    #$0440#$0430#$0437#$0440#$0430#$0431#$043E#$0442#$0447#$0438#$043A#$0430#$043C + ' ' + #$0431#$0430#$0433#$0440#$0435#$043F#$043E#$0440#$0442 + ' ' +
    #$0438 + ' ' + #$0444#$0430#$0439#$043B + ' SolHook.log ' + #$0438#$0437 + ' ' + #$043F#$0430#$043F#$043A#$0438 + ' ' + #$0438#$0433#$0440#$044B + '.' +
    #13#10 +
    'WARNING: SolEngine NextDay self-check FAILED. The accelerated ports are off and the game runs vanilla. ' +
    'Please send the developers a bug report together with SolHook.log from the game folder.';
end;

end.
