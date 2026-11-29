program preview_test;
{$mode objfpc}{$H+}{$POINTERMATH ON}
uses SysUtils, preview_logic, fullhd_logic;
var Failures: LongInt = 0;
procedure Check(Ok: Boolean; const Msg: String);
begin if not Ok then begin Inc(Failures); WriteLn('FAIL: ', Msg); end; end;
procedure CopyCase(SW, SH, W, H, X, Y: LongInt);
var S,D: array of Byte; SP, DP, I,J, EX,EY,CW,CH: LongInt; V: Byte;
begin
  SP := SW*4+12; DP := W*3+7;
  SetLength(S,SP*SH+32); SetLength(D,DP*H+32);
  FillChar(S[0],Length(S),$CD); FillChar(D[0],Length(D),$EF);
  for J:=0 to SH-1 do for I:=0 to SW-1 do
  begin S[16+J*SP+I*4]:=I mod 251; S[16+J*SP+I*4+1]:=J mod 251;
    S[16+J*SP+I*4+2]:=(I+J) mod 251; end;
  CopyPreview(@D[16],DP,W,H,@S[16],SP,SW,SH,X,Y);
  EX:=X; EY:=Y; PreviewOrigin(EX,EY,W,H,SW,SH);
  CW:=W; if CW>SW then CW:=SW; CH:=H; if CH>SH then CH:=SH;
  for J:=0 to H-1 do
  begin
    for I:=0 to W-1 do
    begin
      if (I<CW) and (J<CH) then V:=(EX+I+EY+J) mod 251 else V:=0;
      Check(D[16+J*DP+I*3]=V,'red / black padding');
      if (I<CW) and (J<CH) then V:=(EY+J) mod 251 else V:=0;
      Check(D[16+J*DP+I*3+1]=V,'green');
      if (I<CW) and (J<CH) then V:=(EX+I) mod 251 else V:=0;
      Check(D[16+J*DP+I*3+2]=V,'blue');
    end;
    for I:=W*3 to DP-1 do Check(D[16+J*DP+I]=$EF,'destination pitch padding');
  end;
  for I:=0 to 15 do begin Check(D[I]=$EF,'prefix canary'); Check(D[Length(D)-1-I]=$EF,'suffix canary'); end;
end;
var X,Y: LongInt; Tiny: array[0..15] of Byte;
begin
  Check(not FullHDAllowed(1760,990,1920,1080),'reported window rejected');
  Check(not FullHDAllowed(1920,1079,1920,1080),'short height rejected');
  Check(not FullHDAllowed(1919,1080,1920,1080),'short width rejected');
  Check(FullHDAllowed(1920,1080,1920,1080),'exact FullHD accepted');
  Check(FullHDAllowed(2560,1440,1920,1080),'larger screen accepted');
  Check(FullHDAllowed(800,600,0,0),'mod absent');
  CopyCase(1760,990,300,225,1800,950);
  CopyCase(1920,1080,300,225,100,100);
  CopyCase(1760,990,300,225,-100,-100);
  CopyCase(30,20,300,225,1800,950);
  CopyCase(300,225,300,225,High(LongInt),High(LongInt));
  X:=0;Y:=0;Check(not PreviewOrigin(X,Y,0,225,1760,990),'zero crop');
  FillChar(Tiny,SizeOf(Tiny),$EF);
  CopyPreview(@Tiny[0],1,300,225,@Tiny[0],1,1760,990,0,0);
  Check(Tiny[0]=$EF,'invalid pitch rejected');
  if Failures<>0 then Halt(1);
  WriteLn('ALL PASSED: bounded preview copies, padding, canaries and FullHD limits');
end.
