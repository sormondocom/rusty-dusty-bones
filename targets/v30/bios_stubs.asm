; bios_stubs.asm
; Assembly implementations of all extern functions declared in:
;   src/tier0/probe_x86.t0  — hardware probe
;   src/tier0/lexer.t0      — tokenizer support
;
; Calling convention (matches codegen_v30.t0):
;   Arguments 1-4:  AX, BX, CX, DX  (left to right)
;   Arguments 5+:   pushed right-to-left by caller
;   Return value:   AX (8/16-bit)
;   Callee-saves:   SI, DI, BP
;   Caller-saves:   AX, BX, CX, DX (may be clobbered freely)
;
; Assemble with:
;   nasm -f obj bios_stubs.asm -o bios_stubs.obj
;   (then link with the compiled .t0 object files)
;
; Or for a flat .COM binary during development:
;   nasm -f bin bios_stubs.asm -o bios_stubs.bin
;
; All labels are prefixed fn_ to match the code generator's
; output convention for Tier 0 function names.

bits 16
cpu 8086            ; Restrict to V30/8086 instruction set

; ── fn_bios_mem_size ─────────────────────────────────────
; fn bios_mem_size() -> u16
; Returns the amount of conventional memory in kilobytes.
; Uses BIOS INT 12h which returns the value directly in AX.
; On a standard PC this reads from the BIOS data area at 0x0413.
; Maximum value: 640 (KB) under DOS real mode.
;
; No arguments. Returns u16 in AX.

global fn_bios_mem_size
fn_bios_mem_size:
    int     0x12        ; BIOS memory size service
                        ; Returns: AX = KB of conventional memory
    ret                 ; AX is already the return value

; ── fn_bios_equip_flags ──────────────────────────────────
; fn bios_equip_flags() -> u16
; Returns the BIOS equipment word from INT 11h.
; Bit layout of the returned word:
;   bits 7-6: number of floppy drives (if bit 0 set)
;             00=1, 01=2, 10=3, 11=4
;   bit  5-4: initial video mode
;   bit  1:   math coprocessor installed
;   bit  0:   floppy drive(s) installed
; The caller (detect_storage in probe_x86.t0) extracts
; bits 7-6 to determine floppy count.
;
; No arguments. Returns u16 in AX.

global fn_bios_equip_flags
fn_bios_equip_flags:
    int     0x11        ; BIOS equipment determination service
                        ; Returns: AX = equipment word
    ret

; ── fn_bios_disk_reset ───────────────────────────────────
; fn bios_disk_reset(drive: u8) -> u8
; Resets the disk controller for the specified drive.
; Used to probe whether a drive exists: if the reset
; succeeds (AH=0), the drive is present.
;
; Argument: AX = drive number
;   0x00 = floppy A:
;   0x01 = floppy B:
;   0x80 = first hard disk / RAM drive (drive C:)
;   0x81 = second hard disk (drive D:)
;
; Returns: AX = 0x00 on success, error code in AH on failure
;          (we return AH in AL since our convention is u8 result)
;
; INT 13h AH=00h: Reset Disk System
;   DL = drive number
;   Returns: AH = status (0=success), CF = set on error

global fn_bios_disk_reset
fn_bios_disk_reset:
    ; AX holds the drive argument — move to DL for INT 13h
    mov     dl, al          ; DL = drive number (low byte of AX)
    xor     ax, ax          ; AH = 0x00 (reset function)
    int     0x13            ; BIOS disk services: reset
    ; On return: AH = status byte (0 = success)
    ; CF is set on error, but AH is the definitive status
    mov     al, ah          ; Return AH (status) in AL
    xor     ah, ah          ; Zero-extend to u8 return in AX
    ret

; ── fn_bios_ramdrive_check ───────────────────────────────
; fn bios_ramdrive_check() -> u8
; Returns 1 if the NEC UltraLite RAM drive is present, 0 otherwise.
;
; Detection strategy:
; The UltraLite RAM drive appears as the first fixed disk (drive 0x80)
; when no actual hard disk is installed. We distinguish it from a
; real hard disk by checking the BIOS fixed disk count at 0x0475
; and the equipment word:
;
;   - If the BIOS fixed disk count (byte at 0040:0075) is non-zero,
;     something is at drive 0x80.
;   - If INT 11h equipment word bit 0 is set (floppies present) and
;     the system appears to be an NEC machine (we check the ROM
;     copyright string at F000:E000), then drive 0x80 is the RAM drive.
;
; Simpler fallback: attempt a reset of drive 0x80 and a get-parameters
; call (INT 13h AH=08h). If parameters come back with a very small
; cylinder count (1-4 cylinders, 1 head) it's the RAM drive, not a
; real disk. A real hard disk would have many more cylinders.
;
; We use the simple approach: probe fixed disk count at BIOS data area.
; 0040:0075 = number of fixed disk drives found by BIOS POST.
; If non-zero AND the drive geometry is tiny, report as RAM drive.
;
; No arguments. Returns u8 in AX: 1=RAM drive present, 0=not present.

global fn_bios_ramdrive_check
fn_bios_ramdrive_check:
    push    si
    push    ds

    ; Check BIOS data area: byte at 0x0475 = number of hard disks
    mov     ax, 0x0040          ; BIOS data area segment
    mov     ds, ax
    mov     al, [0x0075]        ; Number of fixed disks found
    xor     ah, ah
    test    al, al
    jz      .no_ramdrive        ; No fixed disks at all → no RAM drive

    ; A disk at 0x80 exists. Now check its geometry via INT 13h AH=08h
    ; (Get Drive Parameters). The RAM drive will have a very small
    ; cylinder count — typically 1 cylinder.
    push    cs
    pop     ds                  ; Restore DS to code segment for safety

    mov     ah, 0x08            ; Get drive parameters
    mov     dl, 0x80            ; Drive 0x80
    int     0x13
    jc      .no_ramdrive        ; Error → not a normal drive

    ; On success:
    ;   CH = low 8 bits of max cylinder number
    ;   CL bits 7-6 = high 2 bits of max cylinder number
    ;   DH = max head number
    ;   BL = drive type (for floppies only; ignore for fixed)
    ;
    ; Extract cylinder count: bits 7-6 of CL + all of CH
    mov     al, cl
    and     al, 0xC0            ; High 2 bits of cylinder
    shr     al, 1
    shr     al, 1               ; AL = high 2 bits shifted to positions 7-6→5-4
    ; Actually: cylinder = (CL >> 6) << 8 | CH
    mov     bh, al
    shr     bh, 1
    shr     bh, 1
    shr     bh, 1
    shr     bh, 1               ; BH = top 2 bits in positions 1-0
    mov     bl, ch              ; BL = low 8 bits of cylinder
    ; Full cylinder count in BX (crude — we only care if it's tiny)
    ; BH holds 0 or 1 for the high bits; BL holds the cylinder count.
    ; A RAM drive will have BH=0, BL=0 (0 cylinders = 1 actual cylinder,
    ; since BIOS reports max cylinder index not count).
    ; A real hard disk will have BL >= 1 (many cylinders).
    test    bh, bh
    jnz     .no_ramdrive        ; High cylinder bits set → real disk
    cmp     bl, 4               ; More than 4 cylinders → real disk
    ja      .no_ramdrive

    ; Tiny geometry → RAM drive present
    pop     ds
    pop     si
    mov     ax, 1
    ret

.no_ramdrive:
    pop     ds
    pop     si
    xor     ax, ax
    ret

; ── fn_bios_cpu_probe ────────────────────────────────────
; fn bios_cpu_probe() -> u8
; Distinguishes the NEC V30 from the Intel 8086/8088 using
; the PUSH SP behaviour difference:
;
;   8086/8088: PUSH SP pushes the value SP had BEFORE the push
;              (i.e., the pre-decrement value is stored)
;   NEC V30:   PUSH SP pushes the value SP had AFTER the push
;              (i.e., the post-decrement value is stored)
;
; After PUSH SP:
;   POP AX gives us the pushed value.
;   If AX == SP (current), we're on a V30 (post-decrement).
;   If AX == SP + 2 (pre-decrement), we're on an 8086.
;
; Returns: AX = 0 for V30, AX = 1 for 8086/8088

global fn_bios_cpu_probe
fn_bios_cpu_probe:
    push    sp              ; Push SP — value depends on CPU
    pop     ax              ; AX = what was pushed
    cmp     ax, sp          ; V30: pushed post-decrement value = current SP
    je      .is_v30         ; If AX == SP → V30
    ; 8086: pushed pre-decrement value = SP + 2 (before PUSH decremented it)
    mov     ax, 1           ; Return 1 for 8086
    ret
.is_v30:
    xor     ax, ax          ; Return 0 for V30
    ret

; ── fn_write_mem_u8 ──────────────────────────────────────
; fn write_mem_u8(addr: u16, val: u8)
; Writes a single byte to an absolute near address in the
; current data segment.
;
; Arguments: AX = addr (u16), BX = val (u8, in BL)
; Returns: nothing (unit)
;
; The capability record lives at 0x0800, well within the
; default DS for a .COM program (DS = CS = 0x0100 segment).
; addr is a near offset within DS.

global fn_write_mem_u8
fn_write_mem_u8:
    ; AX = address, BL = byte value
    mov     si, ax          ; SI = destination offset
    mov     [si], bl        ; Write byte
    ret

; ── fn_write_mem_u16 ─────────────────────────────────────
; fn write_mem_u16(addr: u16, val: u16)
; Writes a 16-bit word (little-endian) to a near address.
;
; Arguments: AX = addr (u16), BX = val (u16)
; Returns: nothing

global fn_write_mem_u16
fn_write_mem_u16:
    mov     si, ax          ; SI = destination offset
    mov     [si], bx        ; Write word (little-endian automatically)
    ret

; ── fn_write_mem_u32 ─────────────────────────────────────
; fn write_mem_u32(addr: u16, val: u32)
; Writes a 32-bit dword (little-endian) to a near address.
;
; Arguments: AX = addr (u16), BX = val_lo (u16), CX = val_hi (u16)
; Note: The Tier 0 calling convention passes u32 as DX:AX for return,
; but for arguments, a u32 occupies two argument slots: lo in BX,
; hi in CX (since AX carries addr).
; Returns: nothing

global fn_write_mem_u32
fn_write_mem_u32:
    mov     si, ax          ; SI = destination offset
    mov     [si],     bx    ; Write low word
    mov     [si + 2], cx    ; Write high word
    ret

; ── fn_mem_copy ──────────────────────────────────────────
; fn mem_copy(dst: *mut u8, src: *const u8, len: u8)
; Copies len bytes from src to dst. No overlap handling.
; Uses REP MOVSB for efficiency on the V30.
;
; Arguments: AX = dst, BX = src, CX = len (u8, so max 255)
; Returns: nothing
;
; REP MOVSB uses: DS:SI = source, ES:DI = dest, CX = count
; We assume DS = ES = the program's data segment (true for .COM).

global fn_mem_copy
fn_mem_copy:
    push    di
    push    si
    push    es
    push    ds

    ; Set up ES:DI = dst, DS:SI = src, CX = len
    ; For a flat .COM file DS = ES = CS = the single segment
    mov     di, ax          ; DI = dst offset
    mov     si, bx          ; SI = src offset
    ; CX already holds len (in CL, but CX has the full arg)
    ; Since len is u8 (passed in CL = low byte of CX), zero-extend
    xor     ch, ch          ; CH = 0, so CX = len as u16

    push    ds
    pop     es              ; ES = DS (same segment for near copy)

    cld                     ; Direction: forward (increment SI, DI)
    rep     movsb           ; Copy CX bytes from DS:SI to ES:DI

    pop     ds
    pop     es
    pop     si
    pop     di
    ret

; ── fn_mem_zero ──────────────────────────────────────────
; fn mem_zero(dst: *mut u8, len: u8)
; Zeroes len bytes starting at dst.
; Uses REP STOSB for efficiency.
;
; Arguments: AX = dst, BX = len (u8, in BL)
; Returns: nothing
;
; REP STOSB uses: ES:DI = dest, AL = fill byte, CX = count

global fn_mem_zero
fn_mem_zero:
    push    di
    push    es

    mov     di, ax          ; DI = dst offset
    xor     cx, cx
    mov     cl, bl          ; CX = len (zero-extended from u8)
    xor     al, al          ; AL = 0 (fill byte)

    push    ds
    pop     es              ; ES = DS

    cld
    rep     stosb           ; Zero CX bytes at ES:DI

    pop     es
    pop     di
    ret

; ── write_str / write_u8_hex / write_u32_dec (IR debug) ──
; These are declared extern in ir.t0 for the debug dump path.
; For the seed binary we provide minimal stubs — the debug
; dump is not called on real hardware during the probe, only
; during development on a host machine.
;
; A real implementation would write to DOS stdout via INT 21h
; AH=02h (character output) or AH=09h (string output).

global write_str
write_str:
    ; Arguments: AX = buf (unused), BX = buf_len (unused),
    ;            CX = s (pointer to null-terminated string),
    ;            DX = s_len (unused)
    ; Write CX-pointed null-terminated string to stdout via INT 21h
    push    si
    push    ds
    push    cx
    pop     si              ; SI = string pointer (near)
    ; DS is already correct for near pointers in .COM
.write_str_loop:
    mov     al, [si]
    test    al, al
    jz      .write_str_done
    mov     ah, 0x02        ; DOS: write character in DL
    mov     dl, al
    int     0x21
    inc     si
    jmp     .write_str_loop
.write_str_done:
    pop     ds
    pop     si
    xor     ax, ax          ; Return 0 (bytes written — stub)
    ret

global write_u8_hex
write_u8_hex:
    ; Stub: write AX (the val arg, in BL) as "XX" hex to stdout
    push    bx
    push    cx
    mov     cl, bl          ; CL = byte to print
    ; High nibble
    mov     al, cl
    shr     al, 1
    shr     al, 1
    shr     al, 1
    shr     al, 1
    call    .print_nibble
    ; Low nibble
    mov     al, cl
    and     al, 0x0F
    call    .print_nibble
    pop     cx
    pop     bx
    xor     ax, ax
    ret
.print_nibble:
    cmp     al, 10
    jl      .digit
    add     al, 'a' - 10
    jmp     .emit
.digit:
    add     al, '0'
.emit:
    mov     ah, 0x02
    mov     dl, al
    int     0x21
    ret

global write_u32_dec
write_u32_dec:
    ; Stub: minimal decimal print of a u16 in BX (ignores DX:BX high)
    ; A proper implementation would divide repeatedly by 10.
    ; For now emit "?" to indicate a value was present.
    mov     ah, 0x02
    mov     dl, '?'
    int     0x21
    xor     ax, ax
    ret
