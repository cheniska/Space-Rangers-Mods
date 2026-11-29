unit portrait_pick;
(* ============================================================================
  portrait_pick -- the pilot portraits a PLAYER may pick, when the index list has GAPS.

  The portraits live in Main  Data.StyleFace<Race>  ("00=RWPTLD", "01=...", mods add their own indices: Kotyanka packs 26..83, SR1Faces
  15..25 ...). Both pick screens -- the new game (TfGameSettings2) and the change of face at a ruins (TfSelectFace) -- take as the last
  portrait of a race "the first missing index minus one" (InitializeLayout) and step with idx-1 / idx+1: with the indices 0..14 and
  26..28 only 0..14 can be picked, the portraits after the gap are never shown. NPC pilots are not affected (they take the ids from the
  key names of the list).

  With the fix on, RefreshPortrait of both screens first normalizes the index (portrait_logic, host-tested): the last portrait is the
  largest existing index, and a click lands on the next EXISTING portrait in its direction (wrapping around the ends). The vanilla
  RefreshPortrait then runs on that index. The list is read from the merged Main (sol_lang.MainDataHasBlock) on every refresh.

  Bug fix: acts only when Lang DLLSettings.BugFix.PortraitGaps is on (see bugfix.pas); off = vanilla through the hooks.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

function PortraitPick_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, sol_lang, bugfix, portrait_logic, portrait_filter;

const
  RACE_NAMES: array[0..4] of WideString = ('Maloc', 'Peleng', 'People', 'Fei', 'Gaal');   { OwnerInfo[RaceToOwner(race)].InternalName }

  { TfSelectFace: PlayerRace, CaptainPortraitIndex, LastPortraitByRace[Maloc..Gaal] }
  SEL_RACE = $D0;  SEL_IDX = $D4;  SEL_LAST = $D8;
  { TfGameSettings2 }
  GS2_RACE = $DC;  GS2_IDX = $E4;  GS2_LAST = $E8;

type
  TFnRefresh = procedure(Self: Pointer); register;

var
  gOrigSel: Pointer = nil;
  gOrigGs2: Pointer = nil;
  gPrevSel: LongInt = 0;
  gPrevGs2: LongInt = 0;

{ normalize the screen's CaptainPortraitIndex and LastPortraitByRace[race]; any doubt = leave the screen to vanilla }
procedure Fix(Self: Pointer; raceOfs, idxOfs, lastOfs: PtrUInt; var prev: LongInt);
var
  race: Byte;
  have: TFaceHave;
  i, idx, n, hi: LongInt;
  base: WideString;
begin
  try
    if not BugFixOn(bfPortraitGaps) and not CpActive then Exit;
    race := PByte(PtrUInt(Self) + raceOfs)^;
    if race > 4 then Exit;
    if CpActive then
    begin
      idx := PLongInt(PtrUInt(Self) + idxOfs)^;
      n := CpNormalize(Self,race,idx,prev,hi);
      if hi >= 0 then
      begin
        PLongInt(PtrUInt(Self) + idxOfs)^ := n;
        PLongInt(PtrUInt(Self) + lastOfs + 4 * PtrUInt(race))^ := hi;
        prev := n;
      end;
      Exit;
    end;
    base := 'Data.StyleFace' + RACE_NAMES[race] + '.';
    FillChar(have, SizeOf(have), 0);
    for i := 0 to FACE_SCAN - 1 do have[i] := MainDataHasBlock(base + WideString(FaceKey(i)));
    hi := FaceMax(have);
    if hi < 0 then Exit;
    idx := PLongInt(PtrUInt(Self) + idxOfs)^;
    n := FaceNormalize(have, idx, prev);
    if n < 0 then Exit;
    if n <> idx then GeLogNum('PortraitPick', 'PP_STEP', idx, n);
    PLongInt(PtrUInt(Self) + idxOfs)^ := n;
    PLongInt(PtrUInt(Self) + lastOfs + 4 * PtrUInt(race))^ := hi;
    prev := n;
  except
    GeLog('portrait_pick: exception while normalizing the portrait index -> vanilla');
  end;
end;

procedure HkRefreshSel(Self: Pointer); register;
begin
  Fix(Self, SEL_RACE, SEL_IDX, SEL_LAST, gPrevSel);
  TFnRefresh(gOrigSel)(Self);
end;

procedure HkRefreshGs2(Self: Pointer); register;
begin
  Fix(Self, GS2_RACE, GS2_IDX, GS2_LAST, gPrevGs2);
  TFnRefresh(gOrigGs2)(Self);
end;

function PortraitPick_Install: Boolean;
var a, b: PtrUInt;
begin
  Result := False;
  if not GeSymsOk(['TfSelectFace.RefreshPortrait', 'TfGameSettings2.RefreshPortrait', 'Par.Check', 'Par.Get', 'Par.ToInt',
                   'F_GetEl', 'Cfg.MainDataCell']) then
  begin GeLog('portrait_pick: symbols missing -> vanilla portrait pick'); Exit; end;
  a := GeSym('TfSelectFace.RefreshPortrait');
  b := GeSym('TfGameSettings2.RefreshPortrait');
  Result := SolHookEntryAuto(Api, 'PortraitPick.SelectFace', GE_OWNER, a, '', @HkRefreshSel, @gOrigSel) = GH_OK;
  Result := (SolHookEntryAuto(Api, 'PortraitPick.GameSettings', GE_OWNER, b, '', @HkRefreshGs2, @gOrigGs2) = GH_OK) and Result;
end;

end.
