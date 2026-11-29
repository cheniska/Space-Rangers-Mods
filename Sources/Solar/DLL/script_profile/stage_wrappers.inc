procedure WrapStage0; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 1
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+0]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+0]
end;

procedure WrapStage1; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 2
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+4]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+4]
end;

procedure WrapStage2; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 3
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+8]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+8]
end;

procedure WrapStage3; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 4
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+12]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+12]
end;

procedure WrapStage4; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 5
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+16]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+16]
end;

procedure WrapStage5; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 6
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+20]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+20]
end;

procedure WrapStage6; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 7
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+24]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+24]
end;

procedure WrapStage7; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 8
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+28]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+28]
end;

procedure WrapStage8; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 9
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+32]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+32]
end;

procedure WrapStage9; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 10
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+36]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+36]
end;

procedure WrapStage10; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 11
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+40]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+40]
end;

procedure WrapStage11; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 12
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+44]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+44]
end;

procedure WrapStage12; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 13
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+48]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+48]
end;

procedure WrapStage13; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 14
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+52]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+52]
end;

procedure WrapStage14; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 15
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+56]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+56]
end;

procedure WrapStage15; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 16
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+60]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+60]
end;

procedure WrapStage16; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 17
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+64]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+64]
end;

procedure WrapStage17; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 18
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+68]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+68]
end;

procedure WrapStage18; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 19
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+72]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+72]
end;

procedure WrapStage19; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 20
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+76]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+76]
end;

procedure WrapStage20; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 21
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+80]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+80]
end;

procedure WrapStage21; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 22
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+84]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+84]
end;

procedure WrapStage22; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 23
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+88]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+88]
end;

procedure WrapStage23; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 24
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+92]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+92]
end;

procedure WrapStage24; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 25
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+96]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+96]
end;

procedure WrapStage25; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 26
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+100]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+100]
end;

procedure WrapStage26; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 27
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+104]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+104]
end;

procedure WrapStage27; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 28
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+108]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+108]
end;

procedure WrapStage28; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 29
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+112]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+112]
end;

procedure WrapStage29; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 30
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+116]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+116]
end;

procedure WrapStage30; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 31
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+120]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+120]
end;

procedure WrapStage31; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 32
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+124]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+124]
end;

procedure WrapStage32; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 33
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+128]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+128]
end;

procedure WrapStage33; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 34
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+132]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+132]
end;

procedure WrapStage34; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 35
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+136]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+136]
end;

procedure WrapStage35; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 36
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+140]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+140]
end;

procedure WrapStage36; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 37
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+144]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+144]
end;

procedure WrapStage37; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 38
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+148]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+148]
end;

procedure WrapStage38; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 39
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+152]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+152]
end;

procedure WrapStage39; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 40
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+156]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+156]
end;

procedure WrapStage40; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 41
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+160]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+160]
end;

procedure WrapStage41; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 42
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+164]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+164]
end;

procedure WrapStage42; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 43
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+168]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+168]
end;

procedure WrapStage43; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 44
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+172]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+172]
end;

procedure WrapStage44; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 45
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+176]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+176]
end;

procedure WrapStage45; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 46
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+180]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+180]
end;

procedure WrapStage46; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 47
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+184]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+184]
end;

procedure WrapStage47; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 48
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+188]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+188]
end;

procedure WrapStage48; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 49
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+192]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+192]
end;

procedure WrapStage49; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 50
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+196]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+196]
end;

procedure WrapStage50; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 51
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+200]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+200]
end;

procedure WrapStage51; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 52
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+204]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+204]
end;

procedure WrapStage52; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 53
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+208]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+208]
end;

procedure WrapStage53; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 54
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+212]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+212]
end;

procedure WrapStage54; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 55
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+216]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+216]
end;

procedure WrapStage55; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 56
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+220]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+220]
end;

procedure WrapStage56; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 57
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+224]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+224]
end;

procedure WrapStage57; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 58
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+228]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+228]
end;

procedure WrapStage58; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 59
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+232]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+232]
end;

procedure WrapStage59; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 60
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+236]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+236]
end;

procedure WrapStage60; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 61
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+240]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+240]
end;

procedure WrapStage61; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 62
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+244]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+244]
end;

procedure WrapStage62; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 63
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+248]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+248]
end;

procedure WrapStage63; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 64
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+252]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+252]
end;

procedure WrapStage64; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 65
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+256]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+256]
end;

procedure WrapStage65; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 66
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+260]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+260]
end;

procedure WrapStage66; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 67
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+264]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+264]
end;

procedure WrapStage67; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 68
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+268]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+268]
end;

procedure WrapStage68; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 69
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+272]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+272]
end;

procedure WrapStage69; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 70
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+276]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+276]
end;

procedure WrapStage70; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 71
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+280]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+280]
end;

procedure WrapStage71; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 72
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+284]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+284]
end;

procedure WrapStage72; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 73
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+288]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+288]
end;

procedure WrapStage73; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 74
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+292]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+292]
end;

procedure WrapStage74; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 75
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+296]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+296]
end;

procedure WrapStage75; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 76
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+300]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+300]
end;

procedure WrapStage76; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 77
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+304]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+304]
end;

procedure WrapStage77; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 78
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+308]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+308]
end;

procedure WrapStage78; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 79
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+312]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+312]
end;

procedure WrapStage79; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 80
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+316]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+316]
end;

procedure WrapStage80; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 81
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+320]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+320]
end;

procedure WrapStage81; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 82
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+324]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+324]
end;

procedure WrapStage82; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [StageHooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  push dword 83
  call ProfStage
  add esp, 4
  popad
  popfd
  jmp dword ptr [OriginalStage+328]
@@pass:
  popfd
  jmp dword ptr [OriginalStage+328]
end;

const StageWrappers:array[0..STAGE_SITE_COUNT-1]of Pointer=(@WrapStage0,@WrapStage1,@WrapStage2,@WrapStage3,@WrapStage4,@WrapStage5,@WrapStage6,@WrapStage7,@WrapStage8,@WrapStage9,@WrapStage10,@WrapStage11,@WrapStage12,@WrapStage13,@WrapStage14,@WrapStage15,@WrapStage16,@WrapStage17,@WrapStage18,@WrapStage19,@WrapStage20,@WrapStage21,@WrapStage22,@WrapStage23,@WrapStage24,@WrapStage25,@WrapStage26,@WrapStage27,@WrapStage28,@WrapStage29,@WrapStage30,@WrapStage31,@WrapStage32,@WrapStage33,@WrapStage34,@WrapStage35,@WrapStage36,@WrapStage37,@WrapStage38,@WrapStage39,@WrapStage40,@WrapStage41,@WrapStage42,@WrapStage43,@WrapStage44,@WrapStage45,@WrapStage46,@WrapStage47,@WrapStage48,@WrapStage49,@WrapStage50,@WrapStage51,@WrapStage52,@WrapStage53,@WrapStage54,@WrapStage55,@WrapStage56,@WrapStage57,@WrapStage58,@WrapStage59,@WrapStage60,@WrapStage61,@WrapStage62,@WrapStage63,@WrapStage64,@WrapStage65,@WrapStage66,@WrapStage67,@WrapStage68,@WrapStage69,@WrapStage70,@WrapStage71,@WrapStage72,@WrapStage73,@WrapStage74,@WrapStage75,@WrapStage76,@WrapStage77,@WrapStage78,@WrapStage79,@WrapStage80,@WrapStage81,@WrapStage82);
