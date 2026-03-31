# V30 / 8086 real mode assembly stubs
# Assembled with: nasm -f bin -o <output>.com <input>.asm
# Target: NEC UltraLite / NEC V30 / IBM PC compatible

# Files to be written here:
#
#   seed.asm          - Hand-written seed binary (entry point, cap record probe,
#                       stage 1 loader). ~300 lines. Trust anchor.
#
#   bios_stubs.asm    - Assembly implementations of the extern functions
#                       declared in probe_x86.t0:
#                         bios_mem_size()       INT 12h
#                         bios_equip_flags()    INT 11h
#                         bios_disk_reset()     INT 13h AH=00
#                         bios_ramdrive_check() NEC-specific
#                         bios_cpu_probe()      PUSH SP / POP AX trick
#                         write_mem_u8/u16/u32  Direct memory writes
#                         mem_copy / mem_zero   Block memory operations
#
#   calling_conv.md   - Notes on calling convention for this target:
#                       Parameters in AX, BX, CX, DX (first 4),
#                       remainder on stack. Return value in AX (or DX:AX).
#                       Caller cleans stack. DS=SS assumed.

# NASM invocation:
#   nasm -f bin -o seed.com seed.asm
#
# Transfer to hardware:
#   Via serial cable: use XMODEM or raw copy
#   Via floppy: write to boot sector or as a .COM file under DOS
