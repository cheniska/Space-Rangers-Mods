unit bugfix;
{ ============================================================================
  bugfix -- the switchboard of the SolEngine BUG FIXES. A fix changes behaviour that vanilla runs differently (it removes a
  crash or a visual defect), so by the "vanilla by default" rule none of them is on by itself: each is a Lang key,
    DLLSettings.BugFix.<Name>     1 = fix on, 0 = vanilla
    DLLSettings.BugFix.All        the value of every <Name> that is not set (absent = 0)
  The SolUtilities mod ships its own Lang with the keys set to 1, which is "SolUtilities active = bug fixes active"; another
  Lang (loaded later) can switch a single fix off again, and without any key the game runs as vanilla through the hooks.

    Name              what it fixes                                                    site
    EquipLootNull     Loot_GenEquipmentDrop crash: nil source planet in a system       equip_fix
                      without an inhabited planet
    EquipRaidNull     TPlanet_NextDay_PirateRaidGroup crash: the same nil pick         equip_fix
    MapEmptySystem    galaxy map crash: the name-segment divisor is 0 for a system     map_view
                      whose planets are all unowned
    MapLetterbox      galaxy map stretched on a non-4:3 screen: a uniform pixel        map_view
                      scale that frames the whole galaxy (also forced on while the
                      map zoom or a multi-arm galaxy needs the same framing)
    PlanetMouseNull   planet research screen crash: a mouse move arrives while the           planet_fix
                      player has no current planet (landing / takeoff race)
    SaveCrc           save/load CRC32 is 0 when the buffer straddles 0x80000000         save_crc
                      (signed address compare): "Integrity check fail" on a good save
    BackgroundStart   the deactivation of the window at game START (launched from      background_run
                      another window) pauses the fullscreen game until a click:
                      it is ignored, the window is brought to the foreground once
    PortraitGaps      pilot portrait pick (new game, change of face): a gap in the      portrait_pick
                      Data.StyleFace<Race> index list hides every portrait after it
    MapPreviewBounds  galaxy save-preview crop extends beyond the actual captured     map_preview
                      render target when the map panel is larger than the window

  The value is cached per Lang root pointer, so a hook may ask on every call.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

type
  TBugFix = (bfEquipLootNull, bfEquipRaidNull, bfMapEmptySystem, bfMapLetterbox, bfPlanetMouseNull, bfPortraitGaps, bfSaveCrc, bfBackgroundStart, bfMapPreviewBounds, bfHyperspaceCargo, bfTempLists, bfResourceCleanup);

function BugFixOn(f: TBugFix): Boolean;

implementation

uses sol_lang;

const
  FIX_NAMES: array[TBugFix] of WideString = ('EquipLootNull', 'EquipRaidNull', 'MapEmptySystem', 'MapLetterbox', 'PlanetMouseNull', 'PortraitGaps', 'SaveCrc', 'BackgroundStart', 'MapPreviewBounds', 'HyperspaceCargo', 'TempLists', 'ResourceCleanup');

var
  gRoot: Pointer = nil;
  gOn: array[TBugFix] of Boolean;
  gHave: Boolean = False;

procedure Reload(root: Pointer);
var f: TBugFix; all: LongInt;
begin
  all := LangGetInt('DLLSettings.BugFix.All', 0);
  for f := Low(TBugFix) to High(TBugFix) do
    gOn[f] := LangGetInt('DLLSettings.BugFix.' + FIX_NAMES[f], all) <> 0;
  gRoot := root;
  gHave := True;
end;

function BugFixOn(f: TBugFix): Boolean;
var r: Pointer;
begin
  r := LangRoot;
  if r = nil then begin Result := False; Exit; end;   { the config is not loaded yet: vanilla }
  if (not gHave) or (r <> gRoot) then Reload(r);
  Result := gOn[f];
end;

end.
