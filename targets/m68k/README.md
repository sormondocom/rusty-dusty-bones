# Motorola 68k / Mac OS 8 code generator
# Target: Mac OS 8 on 68020/68030/68040, or PowerPC via 68k emulation

## Status: COMPLETE (codegen_m68k.t0)

## Register model

| Register | Role |
|---|---|
| D0-D5 | Working data registers (allocator pool) |
| D6-D7 | Callee-saved scratch (not in pool) |
| A0-A1 | Working address registers for pointers (allocator pool) |
| A2-A4 | Callee-saved (not in pool — available for future expansion) |
| A5 | Mac OS application global base — MUST NEVER BE TOUCHED |
| A6 | Frame pointer (set by LINK instruction) |
| A7 | Stack pointer |

The allocator steers pointer-typed IR values to A0/A1, integers to D0-D5.

## Key differences from x86 generators

| Feature | x86 | 68k |
|---|---|---|
| Operand order | dest, src (Intel) | src, dest (Motorola) |
| Size suffix | None (register implies size) | .B .W .L on every instruction |
| Frame setup | PUSH EBP / MOV EBP,ESP | LINK A6,#-framesize (one instruction) |
| Frame teardown | POP EBP | UNLK A6 (one instruction) |
| Subroutine call | CALL sym | JSR sym |
| Return | RET | RTS |
| Stack push | PUSH reg | MOVE.L reg,-(A7) |
| Stack pop | POP reg | MOVE.L (A7)+,reg |
| SETCC | Available (386+) | Not until 68060 — branch workaround used |
| XOR mnemonic | XOR | EOR |
| Unsigned MUL | MUL ax,bx | MULU.L src,dst (68020+) |

## Calling convention

- Arguments 1–4: D0, D1, D2, D3 (integer); A0 (pointer args)
- Arguments 5+: pushed right-to-left; caller cleans (ADDA.L #n,A7)
- Return: D0 (integers/bool), A0 (pointers)
- Callee-saves: D3–D7, A2–A6

## Frame layout

```
[higher addresses]
  [arg N ... arg 1]   pushed right-to-left (4 bytes each)
  [return address]    pushed by JSR (4 bytes)
  [saved A6]          pushed by LINK
  ← A6 points here
  [saved D3-D5]       from MOVEM.L D3-D5,-(A7)  (12 bytes)
  [local 0]           ← A6 - 4 - 12 = A6 - 16
  [local 1]
  ...
  ← A7 points here
```

Frame offset adjustment: 12 bytes (MOVEM saves 3 longs = 12 bytes).

## Comparison sequence

68k lacks SETCC before 68060. The generator uses:
```
CMP.sz rhs,lhs          ; sets flags based on lhs - rhs
MOVEQ  #0,dst           ; clear result
Bcc    .STnn            ; branch if condition true
BRA    .DNnn
.STnn:
MOVEQ  #1,dst
.DNnn:
```
Labels are unique per instruction index within the function.

## Assembly syntax

Motorola syntax (for vasmm68k_mot or gas with -m68k):
- Immediate values: #42 or $FF (dollar sign hex prefix)
- Register indirect: (A0)
- Register indirect with offset: 8(A0) or -4(A6)
- Pre-decrement (push): -(A7)
- Post-increment (pop): (A7)+

## Files

- `codegen_m68k.t0` — complete code generator source (1093 lines)
- `README.md` — this file

