# 01 — ISA floor and target machine survey

## Target machine details

### NEC UltraLite (1988)

- **CPU**: NEC V30 — 8086-compatible clone with minor differences
- **Mode**: Real mode only. 1MB ceiling, hard stop. No protected mode.
- **RAM**: 640KB usable conventional memory
- **Storage**: Volatile RAM drive (battery-backed, must recharge weekly or
  contents lost) + optional external 720KB 3.5" floppy drive
- **OS**: MS-DOS 3.3 in ROM
- **Key quirk**: The RAM drive is battery-backed SRAM, not a hard disk.
  Intermediate compiler files written there are fast but at risk. Design
  compiler passes to write output as atomically as possible.
- **V30 vs 8086**: The PUSH SP instruction behaves differently. V30 pushes
  the post-decrement value; 8086 pushes the pre-decrement value. The seed
  probe uses this to distinguish them.
- **Role in project**: Most constrained target. Tier 0 or early Tier 1 ceiling.
  Not a development machine — a runtime target.

### NEC Versa (1st gen, UltraLite Versa, 1993)

- **CPU**: Intel 486SL @ 20MHz
- **Mode**: 32-bit protected mode available. Flat address space.
- **RAM**: Typically 4MB base, expandable to ~20MB
- **Storage**: Internal hard drive + floppy
- **OS**: DOS or early Windows
- **Role in project**: The primary development host. Most capable of the three
  for compilation. Can run multi-pass compilers with intermediate files on HDD.
  Target for Tier 2.

### Mac OS 8 machine

- **CPU**: 68k (68040 era) OR PowerPC (7x00/8x00/9x00 era)
  - Mac OS 8 runs on both via built-in 68k emulator on PPC
  - Must probe at runtime to determine which
- **RAM**: 32–256MB typical
- **OS**: Mac OS 8 — cooperative multitasking, Toolbox API, HFS filesystem
- **OS call mechanism**: A-line traps ($Axxx opcodes intercepted by OS)
  for 68k; system calls via Toolbox on PPC
- **Endianness**: Big-endian (both 68k and PPC)
- **Role in project**: Tier 3 target. Separate ISA family from x86.
  Different code generator entirely.

## ISA comparison for the three targets

### Conceptual operations (universal)

| Operation | V30/8086 | 486 | 68k |
|---|---|---|---|
| Move register | MOV ax, bx | MOV eax, ebx | MOVE.W d0, d1 |
| Load immediate | MOV ax, 42 | MOV eax, 42 | MOVE.W #42, d0 |
| Add | ADD ax, bx | ADD eax, ebx | ADD.W d1, d0 |
| Compare | CMP ax, bx | CMP eax, ebx | CMP.W d1, d0 |
| Jump | JMP label | JMP label | BRA label |
| Branch if equal | JE label | JE label | BEQ label |
| Call | CALL proc | CALL proc | JSR proc |
| Return | RET | RET | RTS |
| Load from memory | MOV ax, [bx] | MOV eax, [ebx] | MOVE.W (a0), d0 |
| Store to memory | MOV [bx], ax | MOV [ebx], eax | MOVE.W d0, (a0) |

### Key structural differences

| Aspect | x86 (real mode) | x86 (486) | 68k |
|---|---|---|---|
| Address space | Segmented 1MB | Flat 32-bit | Flat 32-bit |
| Register model | 8 GPRs, special segment regs | 8 GPRs (32-bit) | 8 data + 8 address regs |
| Return address | Stack (CALL pushes) | Stack (CALL pushes) | Stack (JSR pushes) |
| OS call | INT 21h / INT 13h etc | INT 80h / DOS | TRAP #0 / A-line traps |
| I/O model | Separate I/O ports (IN/OUT) | Separate I/O ports | Memory-mapped |
| Endianness | Little-endian | Little-endian | Big-endian |
| Stack push | PUSH ax | PUSH eax | MOVE.W d0, -(sp) |
| Stack pop | POP ax | POP eax | MOVE.W (sp)+, d0 |

### Where the segmentation problem hits

The V30 in real mode uses segmented addressing. Each segment register (CS, DS,
ES, SS) provides a 16-bit base; the effective address is base×16 + offset.
This means:

- Individual segments are capped at 64KB
- Pointers are either near (16-bit offset within segment) or far (32-bit
  segment:offset)
- The compiler must track which segment each variable lives in
- Multi-pass compilation must swap passes in/out of segments

The capability record is designed to be writable with near pointers — it lives
in a known fixed location within the data segment.

## Toolchain for development

- **Assembler**: NASM (cross-platform, targets x86 16/32-bit, produces flat
  binaries suitable for DOS .COM files and boot sectors)
- **68k assembler**: vasmm68k_mot or GNU as with m68k cross-target
- **Transfer to hardware**: Serial null-modem cable, or floppy written from
  modern machine, or CompactFlash IDE adapter for the Versa
- **Development workflow**: Write and assemble on modern machine, transfer
  binary to target, test on real hardware

## Hardware probe strategy

Each platform's seed probe uses different mechanisms but produces the same
16-byte capability record:

| Field | V30/UltraLite | 486/Versa | 68k/Mac |
|---|---|---|---|
| CPU type | PUSH SP trick | CPUID instruction | Gestalt gestaltProcessorType |
| RAM | INT 12h (BIOS) | INT 15h E820 map | Gestalt gestaltPhysicalRAMSize |
| Storage | INT 13h + equip flags | INT 13h + BIOS | Gestalt + FSFindFolder |
| OS | DOS version check | DOS version check | Gestalt gestaltSystemVersion |
