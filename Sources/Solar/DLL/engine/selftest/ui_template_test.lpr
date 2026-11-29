program ui_template_test;
{$mode objfpc}{$H+}
uses SysUtils, ui_template_logic;
var a: TUiTemplateArgs; failed: Boolean;
procedure Check(ok: Boolean; const message_: string);
begin if not ok then begin WriteLn('FAIL ',message_); Halt(1); end; end;
begin
  SetLength(a,3); a[0]:='301'; a[1]:='0,3,0'; a[2]:='@0@';
  Check(UiExpand('SolCpPlus@0@',a)='SolCpPlus301','arbitrary instance index');
  Check(UiExpand('@1@',a)='0,3,0','coordinates stay config data');
  Check(UiExpand('@2@',a)='@0@','argument contents are not recursively evaluated');
  Check(UiExpand('plain',a)='plain','literal config preserved');
  failed:=False;
  try UiExpand('@3@',a); except on E: EConvertError do failed:=True; end;
  Check(failed,'missing argument fails closed');
  failed:=False;
  try UiExpand('@0',a); except on E: EConvertError do failed:=True; end;
  Check(failed,'malformed argument fails closed');
  WriteLn('ALL PASSED (UI template expansion)');
end.
