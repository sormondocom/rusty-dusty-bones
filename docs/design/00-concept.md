# 00 — Concept and philosophy

## The question this project answers

Can we build a Rust-shaped compiler that self-constructs from the most basic
machine language — targeting real vintage hardware, not emulators?

## The machines

- **NEC UltraLite** (1988): NEC V30 processor (8086-compatible clone), 640KB RAM,
  volatile RAM drive + optional 720KB floppy. MS-DOS 3.3 in ROM.
- **NEC Versa** (1993, 1st gen): Intel 486SL @ 20MHz, 4–20MB RAM, hard drive.
  The most capable development host of the three.
- **Mac OS 8 machine**: 68k or PowerPC depending on model. Cooperative
  multitasking. Toolbox API. HFS filesystem.

## The core insight

A compiler that arrives on a machine, interrogates it, and decides what it can
become. The language isn't defined top-down. The seed is the intersection of
what every target can support; the tree grows outward as hardware capabilities
allow.

This is not "stripped-down Rust." It is a language whose semantics can be fully
expressed using operations that existed on the IBM System/360 in 1964. That's a
meaningful constraint, not an arbitrary one.

## Why 1960 as the floor?

The 1960s is when computing converged. Before that — the 1940s and 1950s —
every machine was genuinely idiosyncratic. By 1964 (IBM System/360) you have:

- Stored-program architecture as standard
- Binary representation universal
- Register-based computation standard
- Subroutine call/return mechanisms established
- Conditional branching universal

Every machine we're targeting is either a direct descendant of 1960s thinking
or explicitly designed to be compatible with it.

## The 14-operation floor

These operations are present on every stored-program machine since ~1960:

| Operation | Why universal |
|---|---|
| LOAD | No computation without moving data from memory |
| STORE | Results must persist |
| ADD | Minimum arithmetic |
| SUB | Required for comparison and address arithmetic |
| AND | Masking — essential for hardware probing |
| OR | Setting bits, combining flags |
| XOR | Inversion, flag clearing |
| SHL / SHR | Fast multiply/divide by powers of 2 |
| MOV | Register copy |
| LI | Load immediate — constants into registers |
| JMP | Unconditional branch |
| BEQ/BNE | Conditional branch |
| CMP | Compare (or fused into branch) |
| CALL | Subroutine call |
| RET | Return from subroutine |

Deliberately excluded before 1980: floating point, hardware multiply/divide,
string/block ops, atomic operations.

## The self-organization principle

The seed binary arrives on a machine and asks: "what are you?"

It probes CPU type, RAM, storage, and writes a 16-byte capability record.
Every subsequent decision — which language features to unlock, which passes
to run, what code to generate — flows from reading that record.

The tree doesn't grow the same way on every platform. That's the design.

- UltraLite with 640KB RAM drive: Tier 0, maybe early Tier 1
- Versa 486 with 8MB and HDD: Tier 2
- Mac with 32MB and cooperative OS: Tier 3

Same language, same syntax, same seed. Different capability ceilings.

## Spiritual ancestors

- **Forth** — closest in spirit. Each system built from a tiny kernel that
  defines words, and new words define the next layer.
- **Oberon** — Wirth's final language. Self-hosting, minimal, expandable.
- **Chicken Scheme** — compiles to C as portable IR. Our portable IR plays
  the same role.
- **mrustc** — Rust compiler written in C++ that bootstraps rustc without
  requiring a prior rustc. Our direct practical inspiration.
- **Bootstrappable Builds** project — making trust chains fully auditable
  from a 357-byte binary called hex0.

## Why keep it in assembly at the seed level?

If the seed is assembly, the trust chain bottoms out at something a human can
read and verify line by line. No hidden compiler behavior, no undefined C
semantics, no mystery. Three different ISAs, but the same logical program —
about 300 lines each, small enough to hold in your head.

That auditability is the whole point.
