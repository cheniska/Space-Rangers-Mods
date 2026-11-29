procedure WrapRun; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 0
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+0]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 0
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+0]
end;

procedure WrapRunDebug; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 1
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+4]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 1
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+4]
end;

procedure WrapLinkAll; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  cmp dword ptr [Detail], 1
  jl @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 2
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+8]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 2
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+8]
end;

procedure WrapCopyCode; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 3
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+12]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 3
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+12]
end;

procedure WrapEvaluate; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  cmp dword ptr [Detail], 1
  jl @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 4
  call ProfEnter
  add esp, 8
  popad
  popfd
  push dword ptr [esp+4]
  call dword ptr [Original+16]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 4
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret 4
@@pass:
  popfd
  jmp dword ptr [Original+16]
end;

procedure WrapResolve; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  cmp dword ptr [Detail], 2
  jl @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 5
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+20]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 5
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+20]
end;

procedure WrapFindName; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  cmp dword ptr [Detail], 2
  jl @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 6
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+24]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 6
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+24]
end;

procedure WrapAssign; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  cmp dword ptr [Detail], 2
  jl @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 7
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+28]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 7
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+28]
end;

procedure WrapActionCache; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 8
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+32]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 8
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+32]
end;

procedure WrapUICache; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 9
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+36]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 9
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+36]
end;

procedure WrapCompileText; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 10
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+40]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 10
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+40]
end;

procedure WrapExecuteText; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 11
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+44]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 11
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+44]
end;

procedure WrapGalaxy; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 12
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+48]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 12
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+48]
end;

procedure WrapClearCode; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 13
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+52]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 13
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+52]
end;

procedure WrapTurnJob; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 14
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+56]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 14
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+56]
end;

procedure WrapStar; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 15
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+60]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 15
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+60]
end;

procedure WrapMissile; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 16
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+64]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 16
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+64]
end;

procedure WrapShipDay; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 18
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+72]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 18
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+72]
end;

procedure WrapShipInventory; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 19
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+76]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 19
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+76]
end;

procedure WrapShipArtefacts; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 20
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+80]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 20
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+80]
end;

procedure WrapShipStats; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 21
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+84]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 21
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+84]
end;

procedure WrapShipHealth; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 22
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+88]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 22
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+88]
end;

procedure WrapPirateDay; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 23
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+92]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 23
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+92]
end;

procedure WrapWarriorDay; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 24
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+96]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 24
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+96]
end;

procedure WrapKlingDay; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 25
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+100]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 25
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+100]
end;

procedure WrapTransportDay; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 26
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+104]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 26
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+104]
end;

procedure WrapRangerDay; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 27
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+108]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 27
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+108]
end;

procedure WrapTrancDay; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 28
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+112]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 28
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+112]
end;

procedure WrapRuinsDay; assembler; nostackframe;
asm
  pushfd
  cmp byte ptr [HooksReady], 0
  je @@pass
  cmp byte ptr [Enabled], 0
  je @@pass
  popfd
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 29
  call ProfEnter
  add esp, 8
  popad
  popfd
  call dword ptr [Original+116]
  pushfd
  pushad
  mov eax, esp
  push eax
  push dword 29
  call ProfLeave
  add esp, 8
  popad
  popfd
  ret
@@pass:
  popfd
  jmp dword ptr [Original+116]
end;


