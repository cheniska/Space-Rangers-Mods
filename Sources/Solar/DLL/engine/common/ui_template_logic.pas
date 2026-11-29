unit ui_template_logic;
{$mode objfpc}{$H+}
interface
type TUiTemplateArgs = array of WideString;
function UiExpand(const text: WideString; const args: TUiTemplateArgs): WideString;
implementation
uses SysUtils;
function UiExpand(const text: WideString; const args: TUiTemplateArgs): WideString;
var i,j,index_: LongInt;
begin
  Result := ''; i := 1;
  while i <= Length(text) do
  begin
    if (text[i]='@') and (i<Length(text)) and (text[i+1] in ['0'..'9']) then
    begin
      j := i+1; index_ := 0;
      if (j>Length(text)) or not (text[j] in ['0'..'9']) then
        raise EConvertError.Create('Invalid UI template argument');
      while (j<=Length(text)) and (text[j] in ['0'..'9']) do
      begin
        index_ := index_*10+Ord(text[j])-Ord('0'); Inc(j);
        if index_>63 then raise EConvertError.Create('UI template argument out of range');
      end;
      if (j>Length(text)) or (text[j]<>'@') or (index_>High(args)) then
        raise EConvertError.Create('Missing UI template argument');
      Result := Result+args[index_]; i := j+1;
    end
    else begin Result := Result+text[i]; Inc(i); end;
  end;
end;
end.
