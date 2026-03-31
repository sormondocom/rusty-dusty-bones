# i486 / 386+ protected mode code generator
# Target: NEC Versa (486SL @ 20MHz), 32-bit flat protected mode

## Status: COMPLETE (codegen_i486.t0)

## Key differences from V30 code generator

| Aspect | V30 (16-bit real mode) | i486 (32-bit flat) |
|---|---|---|
| Registers | AX BX CX DX SI DI (16-bit) | EAX EBX ECX EDX ESI EDI (32-bit) |
| Pointer width | 2 bytes | 4 bytes |
| u32 representation | DX:AX split | Single EAX register |
| Comparison result | Short-jump hack (8 bytes) | SETCC instruction (3 bytes) |
| Zero-extension | Manual XOR + MOV | MOVZX instruction |
| Sign-extension | CBW trick (AX only) | MOVSX instruction |
| Addressing | Segmented (near = DS-relative) | Flat (any 32-bit address) |
| Stack frame | [BP - offset] (16-bit BP) | [EBP - offset] (32-bit EBP) |
| Arg stack slots | 2 bytes each | 4 bytes each |

## Calling convention

- Arguments 1–4: EAX, EBX, ECX, EDX (left to right)
- Arguments 5+: pushed right-to-left by caller; caller cleans stack
- Return value: EAX (all widths — no split needed)
- Callee-saved: ESI, EDI, EBP
- Frame: PUSH EBP / MOV EBP,ESP prologue

## Frame layout

```
[higher addresses]
  [arg5, arg6...]   pushed by caller (4 bytes each on 486)
  [return address]  pushed by CALL (4 bytes)
  [saved EBP]       pushed by PUSH EBP  ← EBP points here
  [saved ESI]       pushed in prologue
  [saved EDI]       pushed in prologue
  [local 0]         ← [EBP - frame_offset - 8]
  ...
  [local N]         ← ESP points here
```

## NASM output format

```nasm
[bits 32]
fn_<name>:
    push    ebp
    mov     ebp, esp
    sub     esp, 0x0028     ; frame size
    push    esi
    push    edi
    ...
    pop     edi
    pop     esi
    mov     esp, ebp
    pop     ebp
    ret
```

## Known limitations (same as V30)

- Spill reload stubbed — functions with >6 simultaneously live values
  produce incorrect code until `cg_ensure_reg` is completed
- Array indexing emits plain deref rather than `base + i * sizeof(elem)`

## Files

- `codegen_i486.t0` — complete code generator source (971 lines)
- `README.md` — this file
