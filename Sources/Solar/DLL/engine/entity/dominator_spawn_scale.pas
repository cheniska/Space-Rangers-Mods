unit dominator_spawn_scale;
{ The weighted dominator selector uses an absolute 0..100 star scale. A large
  galaxy reaches the row with zero Bertor weight too early. Replace only its
  CountFactionStars call with the equivalent count in a 73-star vanilla galaxy.
  Enabled by DLLSettings.DominatorSpawn.ScaleToVanilla73. }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function DominatorSpawnScale_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_lang, gg_types;

type
  { TGalaxy.CountFactionStars: EAX=galaxy, DL=faction -> EAX=count. }
  TCountFactionStars = function(galaxy: Pointer; faction: Byte): LongInt; register;

var
  gOriginal: Pointer = nil;
  gActive: Boolean = False;

function CountForWeightedSpawn(galaxy: Pointer; faction: Byte): LongInt; register;
var
  stars: Pointer;
  count: LongInt;
begin
  Result := TCountFactionStars(gOriginal)(galaxy, faction);
  if not gActive then Exit;
  if LangGetInt('DLLSettings.DominatorSpawn.ScaleToVanilla73', 0) = 0 then Exit;
  if galaxy = nil then Exit;
  stars := GalStars(galaxy);
  if stars = nil then Exit;
  count := LCount(stars);
  if count <= 73 then Exit;
  { Round to the nearest whole system: the original row selection is integer. }
  Result := LongInt((Int64(Result) * 73 + count div 2) div count);
end;

function DominatorSpawnScale_Install: Boolean;
begin
  Result := False;
  if not GeSymsOk(['SITE_DOMSPAWN_COUNT', 'F_TGalaxy_CountFactionStars']) then
  begin
    GeLog('DominatorSpawnScale: symbols missing -> vanilla subtype weights');
    Exit;
  end;
  Result := SolHookCallSite(Api, 'DominatorSpawnScale.Count', GE_OWNER,
    GeSym('SITE_DOMSPAWN_COUNT'), GeSym('F_TGalaxy_CountFactionStars'),
    @CountForWeightedSpawn, @gOriginal) = GH_OK;
  gActive := Result;
end;

end.
