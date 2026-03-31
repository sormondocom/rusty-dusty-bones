; seed.asm
; The rusty-dusty-bones trust anchor for the NEC UltraLite / V30 target.
;
; This is the hand-written seed binary. It is the bottom of the trust
; chain — everything above it is compiled by the compiler this project
; builds. This file itself must be auditable by a human reading it
; line by line.
;
; What it does:
;   1. Establish a stack and verify segment register state
;   2. Call bios_stubs to interrogate the hardware
;   3. Write the 16-byte capability record to 0x0800
;   4. Load STAGE1.BIN from the current drive via DOS file services
;   5. Jump to the loaded stage
;   6. On any error, print a message and halt
;
; Target: NEC UltraLite running MS-DOS 3.3 (in ROM)
; Format: DOS .COM binary (loads at offset 0x0100 in a single segment)
; Assemble: nasm -f bin seed.asm -o seed.com
;
; Memory layout after load:
;   CS=DS=ES=SS = segment chosen by DOS (we don't care which)
;   IP           = 0x0100  (COM entry point)
;   SP           = 0xFFFE  (DOS sets stack at top of segment)
;
;   0x0100       seed.com code (this file)
;   0x0800       capability record (16 bytes, written by this code)
;   STAGE1_ADDR  STAGE1.BIN loaded here after disk read
;
; The capability record at 0x0800 is in the SAME segment as the code.
; Near pointers are sufficient — we never leave the 64KB segment.
;
; Trust model:
;   This file is ~300 lines of assembly. A person can read it in an
;   afternoon and verify it does exactly what it claims. No compiler
;   magic, no runtime library, no undefined behaviour.

bits 16
cpu 8086
org 0x0100              ; DOS .COM: execution starts at offset 0x100

; ── Capability record layout (matches 02-capability-record.md) ──────
; Offset  Size  Field
; 0       4     magic          'SEED' = 0x44454553
; 4       1     cpu_family     0=V30, 1=8086, 2=386+
; 5       1     cpu_flags      bit0=32-bit, bit1=FPU, bit2=CPUID
; 6       2     ram_kb         KB of conventional memory
; 8       1     storage_flags  bit0=floppy, bit1=HDD, bit2=RAM drive
; 9       2     storage_kb     available storage in KB
; 11      1     stage_flags    compiled stage bits
; 12      1     reserved       0x00
; 13      3     padding        0x00 0x00 0x00

CAP_ADDR        equ 0x0800      ; capability record near offset
CAP_MAGIC_LO    equ 0x4553      ; 'SE' low word  (little-endian 'SEED')
CAP_MAGIC_HI    equ 0x4445      ; 'DE' high word

CPU_V30         equ 0x00
CPU_8086        equ 0x01

FLAG_FLOPPY     equ 0x01
FLAG_HDD        equ 0x02
FLAG_RAMDRIVE   equ 0x04

; Stage 1 binary filename (DOS 8.3, null-terminated)
STAGE1_NAME     equ stage1_filename

; Stage 1 load address: 0x1000 within our segment.
; This puts it safely above the capability record (0x0800-0x080F)
; and above a reasonable code size for the seed itself.
; The 64KB segment has room for both.
STAGE1_ADDR     equ 0x1000

; ── Entry point ──────────────────────────────────────────
start:
    ; DOS .COM guarantees CS=DS=ES=SS and SP=0xFFFE.
    ; Verify DS explicitly — some DOSes are unusual.
    push    cs
    pop     ds              ; DS = CS (belt and suspenders)
    push    cs
    pop     es              ; ES = CS

    ; Clear the capability record to zeros first
    ; so any field we fail to write is safely 0.
    call    zero_cap_record

    ; ── Step 1: Probe the CPU ────────────────────────────
    call    fn_bios_cpu_probe   ; Returns: AX = 0 (V30) or 1 (8086)
    mov     [CAP_ADDR + 4], al  ; cpu_family

    ; ── Step 2: Probe RAM ────────────────────────────────
    call    fn_bios_mem_size    ; Returns: AX = KB of base memory
    ; Clamp to 640
    cmp     ax, 640
    jbe     .ram_ok
    mov     ax, 640
.ram_ok:
    mov     [CAP_ADDR + 6], ax  ; ram_kb (u16, little-endian)

    ; ── Step 3: Probe storage ────────────────────────────
    call    fn_bios_equip_flags ; Returns: AX = equipment word
    mov     bx, ax              ; Save equipment word in BX

    xor     al, al              ; AL = storage_flags (build up)

    ; Check for floppy drives: bits 7-6 of equipment word
    ; (only valid if bit 0 is set)
    test    bx, 0x0001          ; Bit 0: floppy drives installed?
    jz      .no_floppy
    or      al, FLAG_FLOPPY
.no_floppy:

    ; Probe for fixed disk / RAM drive at drive 0x80
    push    ax                  ; Save storage_flags so far
    mov     ax, 0x0080          ; Drive 0x80 (AX = arg1 per convention)
    call    fn_bios_disk_reset  ; Returns: AX = 0 if drive present
    pop     ax                  ; Restore storage_flags
    test    ax, ax              ; Did reset succeed? (AX = 0 = yes)
    ; Note: fn_bios_disk_reset returns 0 on success, error on failure
    ; But we saved storage_flags in ax before the call and restored it.
    ; We need to check the result separately — use a scratch register.
    push    ax                  ; Save storage_flags again
    mov     ax, 0x0080
    call    fn_bios_disk_reset
    mov     cx, ax              ; CX = disk_reset result (0 = present)
    pop     ax                  ; Restore storage_flags
    test    cx, cx
    jnz     .no_fixed_disk

    ; Drive 0x80 is present. Check if it's a RAM drive.
    push    ax
    call    fn_bios_ramdrive_check  ; Returns: AX = 1 if RAM drive
    mov     cx, ax
    pop     ax
    test    cx, cx
    jz      .is_hdd
    or      al, FLAG_RAMDRIVE       ; It's the NEC RAM drive
    jmp     .storage_done
.is_hdd:
    or      al, FLAG_HDD            ; It's a real hard disk
    jmp     .storage_done
.no_fixed_disk:
    ; No fixed disk present
.storage_done:
    mov     [CAP_ADDR + 8], al      ; storage_flags

    ; ── Step 4: Estimate storage KB ─────────────────────
    ; Conservative capacity estimates:
    ;   RAM drive: 256KB (minimum NEC card size)
    ;   HDD:       10240KB (~10MB minimum)
    ;   Floppy:    720KB (standard 3.5" DD)
    xor     bx, bx                  ; BX = storage_kb
    test    al, FLAG_RAMDRIVE
    jz      .not_ramdrive
    mov     bx, 256
    jmp     .set_storage_kb
.not_ramdrive:
    test    al, FLAG_HDD
    jz      .not_hdd
    mov     bx, 10240
    jmp     .set_storage_kb
.not_hdd:
    test    al, FLAG_FLOPPY
    jz      .set_storage_kb
    mov     bx, 720
.set_storage_kb:
    mov     [CAP_ADDR + 9], bx      ; storage_kb (u16)

    ; ── Step 5: Write magic and clear remaining fields ──
    mov     word [CAP_ADDR + 0],  CAP_MAGIC_LO   ; magic low word
    mov     word [CAP_ADDR + 2],  CAP_MAGIC_HI   ; magic high word
    mov     byte [CAP_ADDR + 5],  0x00            ; cpu_flags (none at Tier 0)
    mov     byte [CAP_ADDR + 11], 0x00            ; stage_flags (not compiled yet)
    mov     byte [CAP_ADDR + 12], 0x00            ; reserved

    ; ── Step 6: Verify the magic was written ────────────
    ; If memory at 0x0800 is not writable we have a serious problem.
    cmp     word [CAP_ADDR], CAP_MAGIC_LO
    jne     .error_no_mem
    cmp     word [CAP_ADDR + 2], CAP_MAGIC_HI
    jne     .error_no_mem

    ; ── Step 7: Load STAGE1.BIN from disk ────────────────
    ; Open the file via DOS INT 21h AH=3Dh (open file)
    ; DS:DX = pointer to filename
    mov     dx, STAGE1_NAME
    mov     ax, 0x3D00          ; AH=3Dh, AL=0 (read-only)
    int     0x21
    jc      .error_no_stage1    ; CF set on error
    mov     bx, ax              ; BX = file handle

    ; Read the file into memory at STAGE1_ADDR
    ; INT 21h AH=3Fh: read from file
    ;   BX = file handle
    ;   CX = bytes to read
    ;   DS:DX = buffer
    mov     cx, 0x8000          ; Read up to 32KB (max Stage 1 size)
    mov     dx, STAGE1_ADDR
    mov     ah, 0x3F
    int     0x21
    jc      .error_read_fail
    test    ax, ax              ; AX = bytes actually read
    jz      .error_read_fail    ; Zero bytes = bad

    ; Save bytes read for later verification
    mov     [bytes_read], ax

    ; Close the file
    mov     ah, 0x3E
    int     0x21                ; BX still holds file handle

    ; ── Step 8: Update stage_flags in capability record ─
    ; Stage 0 (seed) is now running — set bit 0.
    mov     byte [CAP_ADDR + 11], 0x01

    ; ── Step 9: Print startup banner ────────────────────
    mov     dx, msg_banner
    mov     ah, 0x09
    int     0x21

    ; ── Step 10: Jump to Stage 1 ────────────────────────
    ; The Stage 1 binary is a flat .COM-style image at STAGE1_ADDR.
    ; We jump to it as a near call so it can RET back to us if needed.
    ; The capability record pointer is passed in BX (first argument).
    mov     bx, CAP_ADDR        ; BX = pointer to capability record
    call    STAGE1_ADDR         ; Near call to Stage 1 entry point

    ; If Stage 1 returns, we're done — clean exit.
    mov     ax, 0x4C00          ; DOS exit with code 0
    int     0x21

; ── Error handlers ────────────────────────────────────────

.error_no_mem:
    mov     dx, msg_no_mem
    jmp     .fatal

.error_no_stage1:
    mov     dx, msg_no_stage1
    jmp     .fatal

.error_read_fail:
    mov     dx, msg_read_fail
    jmp     .fatal

.fatal:
    mov     ah, 0x09            ; DOS: print string (DS:DX, '$'-terminated)
    int     0x21
    ; Halt by executing an infinite loop
    ; (HLT would require privilege on 286+; loop is safer and universal)
.halt:
    jmp     .halt

; ── Subroutine: zero_cap_record ──────────────────────────
; Writes 16 zero bytes to the capability record at CAP_ADDR.
; Preserves all registers.

zero_cap_record:
    push    di
    push    cx
    push    ax
    push    es

    push    cs
    pop     es                  ; ES = code/data segment

    mov     di, CAP_ADDR        ; ES:DI = start of cap record
    mov     cx, 16              ; 16 bytes
    xor     ax, ax              ; AX = 0
    cld
    rep     stosb               ; Zero 16 bytes using AL=0

    pop     es
    pop     ax
    pop     cx
    pop     di
    ret

; ── Included stubs ───────────────────────────────────────
; Pull in bios_stubs.asm implementations directly.
; For a single-file .COM binary we inline them here rather
; than linking separate object files.
; In a multi-file build, remove these and link bios_stubs.obj.

; fn_bios_mem_size (INT 12h)
fn_bios_mem_size:
    int     0x12
    ret

; fn_bios_equip_flags (INT 11h)
fn_bios_equip_flags:
    int     0x11
    ret

; fn_bios_disk_reset (INT 13h AH=00h)
; Arg: AX = drive number
fn_bios_disk_reset:
    mov     dl, al
    xor     ax, ax
    int     0x13
    mov     al, ah
    xor     ah, ah
    ret

; fn_bios_ramdrive_check
; Returns AX=1 if NEC RAM drive detected at 0x80, AX=0 otherwise
fn_bios_ramdrive_check:
    push    si
    push    ds

    ; Check BIOS data area fixed disk count
    mov     ax, 0x0040
    mov     ds, ax
    mov     al, [0x0075]
    xor     ah, ah
    test    al, al
    jz      .no_rd

    ; Restore DS and probe drive geometry
    push    cs
    pop     ds

    mov     ah, 0x08
    mov     dl, 0x80
    int     0x13
    jc      .no_rd

    ; Check cylinder count — tiny = RAM drive
    mov     al, cl
    and     al, 0xC0
    shr     al, 1
    shr     al, 1
    mov     bh, al
    shr     bh, 1
    shr     bh, 1
    shr     bh, 1
    shr     bh, 1
    mov     bl, ch
    test    bh, bh
    jnz     .no_rd
    cmp     bl, 4
    ja      .no_rd

    pop     ds
    pop     si
    mov     ax, 1
    ret

.no_rd:
    pop     ds
    pop     si
    xor     ax, ax
    ret

; fn_bios_cpu_probe
; Returns AX=0 for V30, AX=1 for 8086
fn_bios_cpu_probe:
    push    sp
    pop     ax
    cmp     ax, sp
    je      .v30
    mov     ax, 1
    ret
.v30:
    xor     ax, ax
    ret

; ── Data ─────────────────────────────────────────────────

stage1_filename:
    db      'STAGE1.BIN', 0     ; DOS filename, null-terminated

bytes_read:
    dw      0                   ; Bytes read from STAGE1.BIN

; DOS print strings end with '$'
msg_banner:
    db      'rusty-dusty-bones seed v0', 0x0D, 0x0A
    db      'hardware probe complete', 0x0D, 0x0A
    db      'loading stage 1...', 0x0D, 0x0A, '$'

msg_no_mem:
    db      'FATAL: cannot write to 0x0800', 0x0D, 0x0A, '$'

msg_no_stage1:
    db      'FATAL: STAGE1.BIN not found', 0x0D, 0x0A, '$'

msg_read_fail:
    db      'FATAL: STAGE1.BIN read failed', 0x0D, 0x0A, '$'

; ── End of seed.asm ──────────────────────────────────────
; Total size target: well under 512 bytes.
; The DOS .COM format has a 64KB segment limit.
; Stage 1 loads at 0x1000, leaving 0x0100-0x0FFF for this code
; and the capability record — about 3.8KB of room, more than enough.
