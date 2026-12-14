unit ship_view_refresh;
{$mode objfpc}{$H+}

interface

const
  EV_SHIP_VIEW_BEFORE_REFRESH = 'Ship.View.BeforeRefresh'; { form, nesting depth }
  EV_SHIP_VIEW_REFRESHED = 'Ship.View.Refreshed';          { form, nesting depth }

function ShipViewRefresh_Install: Boolean;
function ShipViewRefresh_Available: Boolean;

implementation

uses gh_types, gh_client, sol_engine;

type
  TRefresh = procedure(Form: Pointer); register;

var
  OriginalRefresh: Pointer;
  BeforeRefresh, AfterRefresh: LongInt;
  Depth: PtrUInt;
  Installed: Boolean;

procedure Refresh(Form: Pointer); register;
begin
  Inc(Depth);
  try
    SolEventRaiseIfAny(Api, BeforeRefresh, PtrUInt(Form), Depth);
    TRefresh(OriginalRefresh)(Form);
    SolEventRaiseIfAny(Api, AfterRefresh, PtrUInt(Form), Depth);
  finally
    Dec(Depth);
  end;
end;

function ShipViewRefresh_Install: Boolean;
begin
  if Installed then Exit(True);
  if not GeSymsOk(['TfShip2.RefreshShipView']) then Exit(False);
  BeforeRefresh := SolEventId(Api, EV_SHIP_VIEW_BEFORE_REFRESH);
  AfterRefresh := SolEventId(Api, EV_SHIP_VIEW_REFRESHED);
  if (BeforeRefresh < 0) or (AfterRefresh < 0) then Exit(False);
  Installed := SolHookEntryAuto(Api, 'ShipView.Refresh', GE_OWNER,
    GeSym('TfShip2.RefreshShipView'), '', @Refresh, @OriginalRefresh) = GH_OK;
  Result := Installed;
end;

function ShipViewRefresh_Available: Boolean;
begin
  Result := Installed;
end;

end.
