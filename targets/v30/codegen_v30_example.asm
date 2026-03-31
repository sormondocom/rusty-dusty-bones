; codegen_v30_example.asm
; Worked example: hand-traced V30 code generation output
; Source: detect_ram() from probe_x86.t0
;
; Source:
;   fn detect_ram() -> u16 {
;       let kb: u16 = bios_mem_size();
;       if kb > 640 {
;           return 640;
;       }
;       return kb;
;   }
;
; IR (hand-traced from parser + ir.t0):
;   %0 = LI    u16, 0x0000          ; function entry label placeholder
;   LABEL  .L1_0                    ; fn entry label
;   %1 = CALL  bios_mem_size, 0     ; kb = bios_mem_size()
;   %2 = LI    u16, 0x0280          ; 640 = 0x280
;   %3 = GTU   %1, %2               ; kb > 640 (unsigned compare)
;   BRCOND %3, .L1_1, .L1_2
;   LABEL  .L1_1                    ; then branch
;   %4 = LI    u16, 0x0280          ; 640
;   RET    %4
;   JMP    .L1_3
;   LABEL  .L1_2                    ; else/merge branch
;   JMP    .L1_3
;   LABEL  .L1_3                    ; merge
;   RET    %1                       ; return kb
;
; Generated V30 NASM assembly (what codegen_v30.t0 produces):
;
; Calling convention:
;   bios_mem_size() takes no arguments, returns u16 in AX
;   detect_ram() returns u16 in AX
;   Frame: no locals → frame_sz = 0, no SUB SP

%ifndef COM_FILE
bits 16
org 0x0100          ; DOS .COM entry point
%endif

; ─────────────────────────────────────────────────────────
; fn_detect_ram:
; ─────────────────────────────────────────────────────────

fn_detect_ram:
    push    bp
    mov     bp, sp
    ; frame_sz = 0 — no locals beyond the parameter-sized frame
    ; (kb is allocated to a register, not a frame slot, in this function)
    push    si
    push    di

.L1_0:
    ; %1 = CALL bios_mem_size, 0 args
    call    fn_bios_mem_size
    ; return value in AX → ra_alloc gives AX to %1
    ; (AX is already %1's register)

    ; %2 = LI u16, 0x0280  (640)
    mov     bx, 0x0280      ; ra_alloc gives BX to %2

    ; %3 = GTU %1, %2  → cmp ax, bx; set result in CX (next free reg)
    cmp     ax, bx
    xor     cx, cx
    ; JA +5 (jump to "mov cl, 1" if above/unsigned-greater)
    db      0x77, 0x05
    ; jmp +3 (skip the "mov cl, 1")
    db      0xEB, 0x03
    ; mov cl, 1
    db      0xB1, 0x01      ; MOV CL, 1  (%3 is in CX/CL)

    ; BRCOND %3, .L1_1, .L1_2
    test    cl, cl
    jnz     .L1_1
    jmp     .L1_2

.L1_1:
    ; then branch: return 640
    ; %4 = LI u16, 0x0280
    mov     ax, 0x0280      ; return value goes directly into AX

    ; RET %4
    pop     di
    pop     si
    mov     sp, bp
    pop     bp
    ret

    jmp     .L1_3           ; unreachable but emitted for uniformity

.L1_2:
    jmp     .L1_3

.L1_3:
    ; return kb — %1 is in AX, already the return register
    ; RET %1
    pop     di
    pop     si
    mov     sp, bp
    pop     bp
    ret

; ─────────────────────────────────────────────────────────
; fn_bios_mem_size:
; Stub — implemented in bios_stubs.asm for the real target.
; This version is for unit testing on a modern machine
; under DOSBOX or as a .COM file.
; ─────────────────────────────────────────────────────────

fn_bios_mem_size:
    int     0x12            ; BIOS: returns KB of base memory in AX
    ret

; ─────────────────────────────────────────────────────────
; Notes on the code generation:
;
; 1. REGISTER ALLOCATION
;    The allocator assigned:
;      %1 (kb from bios_mem_size) → AX  (return value register)
;      %2 (constant 640)          → BX  (next free)
;      %3 (comparison result)     → CX  (next free)
;      %4 (constant 640 again)    → AX  (directly to return register)
;
;    This is a good allocation — the return value ends up in AX
;    without needing a MOV. A smarter allocator would notice this
;    and skip %4 entirely, but correct output is more important
;    than optimal output at Tier 0.
;
; 2. THE COMPARISON HACK
;    The V30 / 8086 doesn't have SETCC instructions (those arrived
;    with the 486). The code generator uses a short-forward-jump
;    sequence to materialize the comparison result as 0 or 1 in
;    a register. The encoding uses raw bytes (db 0x77, 0x05) for
;    the JA instruction with a 5-byte forward offset.
;
;    This is correct but fragile — the offset is hardcoded to 5 bytes,
;    which is the exact size of:
;      jmp +3  (2 bytes: EB 03)
;      mov cl, 1  (2 bytes: B1 01)
;    Changing the "set" instruction size would break the offset.
;    A future improvement: emit the comparison result directly via the
;    subsequent BRCOND instruction and avoid materializing it as a
;    register value at all.
;
; 3. DEAD JMP AFTER RET
;    The "jmp .L1_3" after the first RET is unreachable. The code
;    generator emits it because ir_end_if() always emits a JMP to
;    the merge label, even if the preceding instruction was a RET.
;    A peephole pass could eliminate this. At Tier 0 we accept the
;    redundant bytes.
;
; 4. FRAME SETUP WITH NO LOCALS
;    detect_ram() has one local (kb) but the register allocator
;    keeps it in a register throughout. The frame_sz is therefore 0
;    and no SUB SP is emitted. The PUSH BP / MOV BP,SP / PUSH SI /
;    PUSH DI still happen — they're always emitted for ABI compliance.
;    A smarter generator could omit them for leaf functions with no
;    callee-saved registers modified. Again: correct first.
;
; ─────────────────────────────────────────────────────────
