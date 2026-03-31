# 02 — The capability record

## Purpose

The capability record is the 16-byte manifest the seed binary writes after
interrogating the hardware. Every subsequent decision the compiler makes —
which language features are available, which passes to run, what to generate —
flows from reading this record.

It is the compiler's "what am I running on?" answer, written in a format
that can be read by the most primitive possible code.

## Format

Fixed offsets. No padding. No dynamic layout. Readable with LOAD + bit-AND
using only the 14-operation floor.

```
Offset  Size  Field          Description
------  ----  -----          -----------
0       4     magic          0x44454553 ('SEED' little-endian) — sanity check
4       1     cpu_family     0=8086/V30, 1=286, 2=386+, 3=68k, 4=PPC
5       1     cpu_flags      bit 0=32-bit flat mode, bit 1=FPU, bit 2=CPUID
6       2     ram_kb         Usable RAM in kilobytes (max 65535 = 64MB)
8       1     storage_flags  bit 0=floppy, bit 1=HDD, bit 2=RAM drive
9       2     storage_kb     Available storage in kilobytes
11      1     stage_flags    Which compiler stages are already compiled
12      1     reserved       Must be 0x00
13      3     (padding)      Pad to 16 bytes total
```

Total: 16 bytes — fits in one cache line on every target.

## cpu_family values

| Value | Meaning |
|---|---|
| 0x00 | 8086 / NEC V30 — real mode only |
| 0x01 | 80286 — protected mode available but 16-bit |
| 0x02 | 80386 / 80486 — 32-bit flat mode available |
| 0x03 | Motorola 68000 / 68020 / 68030 / 68040 |
| 0x04 | PowerPC (32-bit) |

## cpu_flags bit definitions

| Bit | Mask | Meaning |
|---|---|---|
| 0 | 0x01 | 32-bit flat addressing available |
| 1 | 0x02 | FPU present (387 or built-in) |
| 2 | 0x04 | CPUID instruction available (486+) |
| 3–7 | — | Reserved, must be 0 |

## storage_flags bit definitions

| Bit | Mask | Meaning |
|---|---|---|
| 0 | 0x01 | Floppy drive present |
| 1 | 0x02 | Hard disk drive present |
| 2 | 0x04 | RAM drive present (NEC UltraLite) |
| 3 | 0x08 | CD-ROM present |
| 4–7 | — | Reserved, must be 0 |

## stage_flags bit definitions

Tracks which compiler stages have been successfully compiled and verified
via bit-identical self-check.

| Bit | Mask | Meaning |
|---|---|---|
| 0 | 0x01 | Tier 0 stage compiled and verified |
| 1 | 0x02 | Tier 1 stage compiled and verified |
| 2 | 0x04 | Tier 2 stage compiled and verified |
| 3 | 0x08 | Tier 3 stage compiled and verified |
| 4–7 | — | Reserved |

## Memory location

The record is written to a fixed address known to all stages:

| Target | Address | Rationale |
|---|---|---|
| V30 / 8086 | 0x0800 | Above interrupt vector table (0x0000–0x03FF) and BIOS data area (0x0400–0x04FF). Below first program load address. |
| 486 | 0x0800 (initially) | Same location, then relocated when entering protected mode |
| 68k Mac | Fixed handle in System heap | Allocated via Mac OS Memory Manager at boot |

## Capability gates (what each field unlocks)

### Tier 0 (always available)
- Any machine with a stored-program CPU and enough RAM to hold the seed binary
- Minimum: cpu_family set, ram_kb > 4

### Tier 1 unlock conditions
- ram_kb > 64 (enough for compiler data structures)
- storage_flags != 0 (somewhere to write intermediate files)

### Tier 2 unlock conditions
- cpu_flags & 0x01 (32-bit flat addressing)
- storage_flags & 0x02 (HDD — generics produce large binaries)
- ram_kb > 1024

### Tier 3 unlock conditions
- ram_kb > 4096 (borrow checker is memory-hungry)
- storage_kb > 10000 (full generics + monomorphization)
- cpu_flags & 0x01 (32-bit required)

## Implementation

See: `src/tier0/probe_x86.t0` for the V30/486 probe implementation.

The probe is the first function that runs on any target. It must be written
entirely in Tier 0 (or in assembly for the absolute seed), using only the
14-operation floor.

## Design principle

Sixteen bytes is the compiler's entire model of the world it's running in.
Everything else — which features exist, how large the stack can be, whether
to use far pointers or near, whether to write intermediate files to HDD or
RAM drive — derives from these sixteen bytes.

This is not a configuration file. It's a fact about the hardware, discovered
at runtime, written once, read many times.
