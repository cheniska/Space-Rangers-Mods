unit endgame;
{ ============================================================================
  endgame -- the Terron / "Гралгар" endgame star of a multi-cluster galaxy.
  The new-game naming pass picks the endgame star as the geometrically farthest one; with several clusters that is
  a star of the LAST cluster. Both hooks pin it to the last star of CLUSTER 0 instead (base = Stars.Count div
  GalaxyCount; target = Stars[base-1]). Single galaxy (GalaxyCount < 2): no override, exact vanilla.
    (A) naming-loop compare  `cmp eax,[ebp-34h]; jz special`  -> the UNIQUE endgame graphic goes to our star
    (B) after the loop       `mov eax,[P_NGGalaxy]`           -> var_34 (name copy + boss placement) = our star
  Transcribed from the legacy GalaxyGrowth.pas (growgalaxy.cpp).
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$ASMMODE INTEL}

interface

function Endgame_Install: Boolean;

implementation

uses gh_types, gh_client, sol_engine, gg_types, arms_config;

var
  gAddrNGGalaxy: PtrUInt = 0;
  gOrigStar: Pointer = nil;       { trampoline: the displaced `mov eax,[P_NGGalaxy]` + jump back }

{ the cluster-0 last star, or nil (single galaxy / no galaxy yet) }
function GgEndgameTarget: Pointer; register;
var pp, gal, stars: Pointer; count, base, idx, gc: LongInt;
begin
  Result := nil;
  gc := GgGetGalaxyCount;
  if gc < 2 then Exit;
  pp := PPointer(gAddrNGGalaxy)^;  if pp = nil then Exit;
  gal := PPointer(pp)^;            if gal = nil then Exit;
  stars := GalStars(gal);          if stars = nil then Exit;
  count := LCount(stars);
  base := count div gc;
  if base < 1 then Exit;
  idx := base - 1;
  if (idx < 0) or (idx >= count) then Exit;
  Result := LGet(stars, idx);
end;

{ GATE over `cmp ebx,[ebp-20h]; jz special` (SolHook API v4; register: EBX = the current star of the loop). With several galaxies the star that gets
  the end-of-game tag is the last star of cluster 0 (GgEndgameTarget): the current star is "the tag star" iff it is that one (jz taken), otherwise
  not (fall). With one galaxy (no target) the game's own comparison runs. No frame slot is read here any more.
  BUILD-SPECIFIC FACT (2026-10-06, O+): the current star is EBX (before: eax from a frame copy); the pattern pins it. }
function EndgameTagCb(cur, a1, a2: PtrUInt): LongInt; cdecl;
var tgt: Pointer;
begin
  tgt := GgEndgameTarget;
  if tgt = nil then Exit(GH_GATE_VANILLA);
  if cur = PtrUInt(tgt) then Result := GH_GATE_TAKEN else Result := GH_GATE_FALL;
end;

procedure EndgameStarHook; assembler; nostackframe;
asm
  pushad
  pushfd
  call GgEndgameTarget
  test eax, eax
  jz   @skip
  mov  [ebp-020h], eax             { the farthest-star slot = cluster-0 last star }
@skip:
  popfd
  popad
  jmp  dword ptr [gOrigStar]       { displaced `mov eax,[P_NGGalaxy]`, then back }
end;

function Endgame_Install: Boolean;
const
  TagPattern  = '3B 5D E0 74 ??';          { cmp ebx,[ebp-20h]; jz special }
  StarPattern = 'A1 ?? ?? ?? ??';          { mov eax,ds:[Galaxy cell] }
var aTag, aStar: PtrUInt; dummy: Pointer;
begin
  Result := False;
  gAddrNGGalaxy := GeSym('P_NGGalaxy');
  aTag := GeSym('SITE_ENDGAME_TAG_ADDR');
  aStar := GeSym('SITE_ENDGAME_STAR_ADDR');
  if (gAddrNGGalaxy = 0) or (aTag = 0) or (aStar = 0) then
  begin GeLog('endgame: symbols missing -> no endgame-star pinning'); Exit; end;
  dummy := nil;
  Result := (SolHookGate(Api, 'Endgame.NamingTag', GE_OWNER, aTag, TagPattern, @EndgameTagCb, 'ebx', 0) = GH_OK)
        and (SolHookSiteAuto(Api, 'Endgame.NamingStar', GE_OWNER, aStar, StarPattern, @EndgameStarHook, @gOrigStar) = GH_OK);
end;

end.
