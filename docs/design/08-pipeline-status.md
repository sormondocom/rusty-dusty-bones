# 08 — Pipeline status

## Current state (all three code generators complete)

The full Tier 0 compilation pipeline is wired end-to-end for all three targets.
All front-end emission stubs have been replaced with live calls. Every IR kind
is handled by every code generator.

## Pipeline

```
source bytes  (.t0 file)
  │
  ▼  lexer.t0
  │  Token stream: 73 kinds, keyword table, peek/advance interface
  │
  ▼  parser.t0
  │  Single forward pass. Populates SymbolTable. Type-checks expressions.
  │  Calls ir_* bridge functions at every semantic event.
  │  No AST — IR is emitted directly during parsing.
  │
  ▼  ir.t0
  │  Flat IrBlock: up to 255 IrInstr (8 bytes each) per function.
  │  45 instruction kinds. SSA-lite: immutable expression values +
  │  FRAME_ADDR+LOAD/STORE for mutable locals. No phi nodes.
  │
  ├──▶ codegen_v30.t0   → NASM x86 real mode (16-bit, segmented)
  ├──▶ codegen_i486.t0  → NASM x86 protected mode (32-bit flat)
  └──▶ codegen_m68k.t0  → Motorola 68k syntax (Mac OS 8)
         │
         ▼  assembler (NASM / vasmm68k_mot)
            flat binary → real hardware
```

## What each module does

### lexer.t0 (539 lines)
Tokenizes .t0 source. Single lookahead via `lexer_peek` / `lexer_advance`.
73 token kinds. Keyword table with 22 keywords (16 language + 6 type keywords).
Handles decimal, hex (`0xFF`), binary (`0b0001`), and byte (`b'x'`) literals.
Line numbers tracked throughout for error messages.

### symbol_table.t0 (334 lines)
The compiler's memory. Fixed-size arrays (no heap). Stores functions,
structs, enums, constants, and locals. Type IDs fit in a `u8`. Frame offsets
tracked for locals — the code generator reads `frame_size` for the prologue.
`type_size()` accounts for pointer width (2 bytes on V30, 4 on 486/68k).

### parser.t0 (1286 lines)
Recursive descent, single pass, one token lookahead. Simultaneously:
- Populates the SymbolTable (functions, structs, enums, locals, constants)
- Type-checks every expression against its declared type
- Emits IR instructions via bridge functions in ir.t0

All 22 emission sites are wired. No stubs remain in the front-end.

### ir.t0 (596 lines)
Flat IrBlock: 255 instructions × 8 bytes + parallel IrImm array for u32
immediates + IrValType table for each value's type. Control flow via
LABEL/JMP/BRCOND — no phi nodes; mutable locals use FRAME_ADDR+LOAD/STORE.

Bridge functions called from the parser:
- `ir_emit_int_lit`, `ir_emit_bool_lit` — literal values
- `ir_emit_local_load`, `ir_emit_local_store` — variable access
- `ir_emit_assign`, `ir_emit_compound_assign` — assignment
- `ir_emit_binop_tok` — all binary operators
- `ir_emit_field_load`, `ir_emit_deref_load` — memory reads
- `ir_emit_addr_of`, `ir_emit_cast` — address-of, type cast
- `ir_emit_return`, `ir_emit_break` — control transfer
- `ir_begin_if`, `ir_begin_else`, `ir_end_if`, `ir_end_if_no_else` — conditionals
- `ir_begin_loop`, `ir_end_loop` — loops
- `ir_begin_fn`, `ir_end_fn` — function scope

### codegen_v30.t0 (1025 lines)
NEC V30 / Intel 8086 in 16-bit real mode. LRU register allocator, 6 working
regs (AX BX CX DX SI DI). Key constraint: 32-bit values split across DX:AX.
Comparisons use a short-jump materialization sequence (no SETCC on 8086).
Shift count must be in CL. Emits NASM ASCII source.

### codegen_i486.t0 (971 lines)
Intel 486 in 32-bit flat protected mode. Same LRU allocator, 6 working regs
(EAX EBX ECX EDX ESI EDI). All types fit in one register — no DX:AX split.
SETCC replaces the short-jump hack. MOVZX/MOVSX for clean widening.
3-operand IMUL available. Emits NASM ASCII source with `[bits 32]` header.

### codegen_m68k.t0 (1093 lines)
Motorola 68k targeting Mac OS 8. Extended allocator: 6 data regs (D0-D5)
+ 2 address regs (A0-A1). Pointer-typed values steered to address registers.
A5 (Mac OS global base) is never touched. LINK/UNLK for frame setup/teardown.
No SETCC before 68060 — comparison uses branch workaround with per-instruction
local labels. Source operand LEFT, destination RIGHT (opposite of Intel).
EOR for XOR. MULS.L/MULU.L (68020+ 32-bit multiply). Motorola assembler syntax.

## Known limitations

### Spill reload (all three generators)

The register allocator evicts old values when all working registers are full,
but the reload path does not yet emit the FRAME_ADDR+LOAD sequence needed to
bring spilled values back into registers.

Impact: functions with more than 6 simultaneously live IR values produce
incorrect code. The probe functions we've written have at most 4-5 live values
at any point — they are safe.

Fix needed: in each generator's `cg_ensure_reg`, when `ra_get` returns
`REG_NONE`, allocate a register AND emit a reload from the spill slot.
Spill slot offsets must be tracked when values are evicted.

### Array indexing

Array element access (`a[i]`) currently emits a plain pointer dereference
rather than computing `base + i * sizeof(element)`. Full indexing requires
a multiply (or shift-add chain for power-of-2 sizes).

### i486 and 68k seed binaries

The V30 seed binary (`seed.asm`) is complete and verified (539 bytes). The i486
and 68k seed binaries are not yet written. The architecture for each is
documented in their respective target READMEs.

## Memory budget (V30 / real mode)

| Component | Size |
|---|---|
| Symbol table (static arrays) | ~60 KB |
| IrBlock (one active at a time) | ~3.6 KB |
| CgOut buffer (one active) | 16 KB |
| **Total working set** | **~80 KB** |
| Real mode budget | 640 KB |
| **Headroom** | **~560 KB** |

The compiler fits comfortably in real mode. The seed binary and BIOS stubs
together are under 800 bytes.
