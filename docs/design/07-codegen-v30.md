# 07 — V30 code generator

## Target

NEC V30 / Intel 8086 / 8088 in real mode.
Used on: NEC UltraLite, IBM PC compatibles.
Assembler output: NASM flat binary (.COM or .EXE format).

## Register model

| Register | Role | Notes |
|---|---|---|
| AX | Return value, arg 1 | Caller-saved |
| BX | Arg 2 | Caller-saved |
| CX | Arg 3, shift count | Caller-saved. SHL/SHR require count in CL. |
| DX | Arg 4, DX:AX high word | Caller-saved. 32-bit values use DX:AX. |
| SI | Working register | Callee-saved |
| DI | Working register | Callee-saved |
| BP | Frame pointer | Callee-saved. Never allocated. |
| SP | Stack pointer | Never touched except prologue/epilogue |

Working register pool for the allocator: AX, BX, CX, DX, SI, DI (6 total).

## Calling convention

- Arguments 1–4: AX, BX, CX, DX (left to right)
- Arguments 5+: pushed right-to-left by caller; caller cleans stack
- Return value: AX (8-bit or 16-bit), DX:AX (32-bit)
- Callee saves/restores: SI, DI, BP
- Frame pointer: BP (set up in prologue)

## Frame layout

```
[higher addresses]
  [arg5, arg6...] ← pushed by caller before CALL
  [return addr]   ← pushed by CALL instruction
  [saved BP]      ← pushed by PUSH BP  ← BP points here after MOV BP,SP
  [saved SI]      ← pushed in prologue
  [saved DI]      ← pushed in prologue
  [local 0]       ← frame_offset 0 = [BP - 2] (after SI/DI saves)
  [local 1]       ← frame_offset 2
  ...
  [local N]       ← SP points here
[lower addresses]
```

Wait — note: SI and DI are pushed *after* the frame pointer setup in our
prologue, meaning they're below BP. This means locals are at negative
offsets from BP that must account for the SI/DI saves (4 bytes total).

**Actual frame offset calculation:**
`local at frame_offset F` → `[BP - F - 4]`

The code generator adds 4 to all frame offsets to skip over the saved
SI and DI. This is handled in `cg_emit_prologue` and `cg_bp_rel`.

## Prologue / epilogue

```nasm
; Prologue
push    bp
mov     bp, sp
sub     sp, FRAME_SZ    ; only if frame_sz > 0
push    si
push    di

; Epilogue
pop     di
pop     si
mov     sp, bp
pop     bp
ret
```

## Key V30 constraints

**No SETCC instruction.** The 386+ has `SETE AL`, `SETNE AL`, etc.
The V30/8086 does not. Comparisons that produce a boolean value use a
short-jump sequence:

```nasm
cmp     ax, bx
xor     cx, cx          ; result = 0
jCC     +5              ; if condition true, skip over jmp
jmp     +3              ; skip over the "mov cl, 1"
mov     cl, 1           ; result = 1
```

This is 8 bytes. The offsets (+5 and +3) are hardcoded.

**Shift count must be in CL.** `SHL reg, CL` is the only form on 8086.
`SHL reg, imm8` was added in the 186. The code generator moves the
shift count into CL before emitting the shift instruction. This
temporarily ties up CX — if the shift count was in CX already, no
move is needed.

**32-bit values are split across DX:AX.** The V30 is 16-bit. A u32
is two 16-bit registers: the low word in the main register, the high
word always in DX. This is a significant constraint:
- 32-bit loads require two memory accesses
- 32-bit stores require two memory accesses
- Only one 32-bit value can be "live" in the high word at a time
- The allocator must never allocate DX to anything when a u32 is live

In practice, the probe code uses very few 32-bit operations — primarily
the `magic` field write. This can be handled by keeping u32 values
always in DX:AX and never allocating DX to other values.

**MUL/IMUL destroy DX:AX.** After a multiply, DX and AX are clobbered.
The allocator must evict any values in those registers before emitting
a MUL instruction.

## Register allocator design

Simple LRU pool of 6 registers. When all 6 are occupied and a new value
needs a register, the oldest (least recently used) register is evicted.

Eviction writes the value to its frame spill slot. Reload reads it back.
Spill slots are allocated above the local frame (at higher offsets from
BP, growing upward toward the return address).

This is not optimal — a proper allocator would do liveness analysis and
avoid spilling values that are about to be used. For Tier 0 correctness
is more important than optimality.

## NASM output format

The code generator produces ASCII NASM source, not raw binary. The
NASM assembler runs separately to produce the final binary.

This is intentional: it makes the generated code human-readable,
debuggable, and inspectable without a disassembler. On real hardware
with limited debugging tools, this is a significant advantage.

Output format:
```
fn_<name>:                  ; global function label
    push    bp              ; prologue
    mov     bp, sp
    ...
.L<fn_idx>_<label_idx>:    ; local labels
    ...
    ret                     ; epilogue embedded in RET translation
```

## Known limitations (acceptable at Tier 0)

1. No peephole optimization — dead JMPs after RET are not eliminated
2. No 32-bit division (synthesized via repeated subtraction if needed)
3. No PUSH/POP for register-to-register moves (always uses MOV)
4. CX is reserved during shifts — can cause unnecessary spills
5. DX:AX pair not tracked as a unit — u32 support is limited
6. Spill reload is stubbed (TODO) — functions with >6 live values
   will produce incorrect code until this is implemented

## Relationship to 486 code generator

The 486 code generator (`targets/i486/codegen_i486.t0`) is structurally
identical but differs in:
- 32-bit registers (EAX, EBX, ECX, EDX, ESI, EDI)
- Flat addressing (no segment registers, no near/far pointer distinction)
- Pointer width = 4 bytes instead of 2
- SETCC instructions available (no short-jump hack needed)
- 32-bit immediates fit in one instruction (no DX:AX split)
- Protected mode setup code in the seed

The two generators share the same calling convention *concept* but with
different physical register widths. Source code compiled for one target
will produce different but semantically equivalent assembly for the other.
