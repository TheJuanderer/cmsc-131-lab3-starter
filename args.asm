;
; args.asm - parse_args, the command line to a flag set, a pattern, and a
; file name. Callable from C.
;
; WHAT IT DOES, IN ONE PARAGRAPH
;
;   rengrep is run as, for example:   rengrep -nv -i hello notes.txt
;   The C driver hands this routine argc/argv unchanged. The routine walks
;   argv[1..argc-1] left to right. A token that starts with '-' (and is not
;   just "-") is a FLAG GROUP: each letter after the dash is looked up in
;   flag_table and turns on one bit in out->flags. Any other token is
;   POSITIONAL: the first one becomes the pattern, the second the file path,
;   and a third one is an error. The example above ends as
;       flags = n|v|i = 1|4|8 = 13, pattern = "hello", path = "notes.txt".
;
; The contract, from driver.c:
;
;       struct args *out            [ebp+16]
;       char **argv                 [ebp+12]
;       int argc                    [ebp+8]
;
;       int parse_args(int argc, char **argv, struct args *out)
;
;       struct args { int flags; char *pattern; char *path; };
;                     +0         +4             +8
;
;       FLAG_N = 1, FLAG_C = 2, FLAG_V = 4, FLAG_I = 8, FLAG_W = 16
;
; Return values (the driver decides what to print from these):
;
;       0       success: out is fully filled in
;       -1      usage error: pattern or file missing, or a third positional
;       > 0     an unknown flag letter, returned as its byte value, so the
;               driver can print "invalid option -- 'x'"
;
; Requirements from the manual:
;
;   * A token whose first byte is '-' and whose second byte is not NUL is a
;     flag group, wherever it appears. -nvi is -n -v -i. "-" alone is not a
;     flag group.
;   * Every other token is positional. The first is the pattern, the second
;     is the file.
;   * Keep the flag characters in a table, in bit order, and find each one
;     with scasb. The bit is 1 shifted left by the table index. A chain of
;     cmp/je is the structure the rubric marks down.
;   * Set cld explicitly. scasb honours the direction flag.
;   * Preserve ebx, esi, edi, and ebp. Return in eax.
;   * No calls into the C standard library.
;
; Register roles inside the routine:
;
;       ebx  index i of the next argv token to read (starts at 1)
;       edx  the out pointer, for the whole routine
;       esi  walks the bytes of the current token
;       edi  walks flag_table (repne scasb reads through edi)
;       ecx  scasb counter, then reused as the bit index / shift count
;       al   the flag letter currently being looked up
;

; Windows C puts a leading underscore on every exported name. Linux C does
; not. The Makefile passes -d ELF_TYPE on Linux. This block then respells
; the names below to match. asm_io.inc does the same for _asm_main in the
; bootcamp blocks. Leave this block alone.
%ifdef ELF_TYPE
  %define _parse_args parse_args
  section .note.GNU-stack noalloc noexec nowrite progbits
%endif

FLAG_COUNT      equ     5               ; number of bytes in flag_table

segment .data
; The position of a letter in this table IS its bit number:
;   index:  0   1   2   3   4
;   letter: n   c   v   i   w
;   bit:    1   2   4   8   16      (bit = 1 << index)
; Adding a flag = adding one byte here (and bumping FLAG_COUNT).
flag_table      db      'ncviw'

segment .text
        global  _parse_args

_parse_args:
        ; --- Prologue: standard cdecl frame, then save all 8 general
        ; registers so every register we touch is restored on return.
        enter   0,0
        pusha

        ; Algorithm overview:
        ;
        ;   clear out->flags, out->pattern, out->path
        ;   for each token in argv[1..argc-1]:
        ;       if the token is a flag group:
        ;           for each byte after the dash:
        ;               find it in the table with repne scasb
        ;               not found: return the byte
        ;               set the bit for its index
        ;       else if out->pattern is empty: out->pattern = token
        ;       else if out->path is empty:    out->path = token
        ;       else: return -1
        ;   return -1 if the pattern or the path is still empty
        ;   return 0
        ;
        cld                             ; DF=0 so scasb walks forward; never assume it

        ; --- Start from a clean result struct.
        mov     edx, [ebp+16]           ; edx = out
        mov     dword [edx],   0        ; out->flags   = 0
        mov     dword [edx+4], 0        ; out->pattern = NULL
        mov     dword [edx+8], 0        ; out->path    = NULL

        mov     ebx, 1                  ; start at argv[1] (argv[0] is the program name)

        ; ================================================================
        ; Outer loop: one iteration per argv token.
        ; ================================================================
.next_token:
        cmp     ebx, [ebp+8]            ; i >= argc ? (signed)
        jge     .check_done             ; no tokens left -> final validation
        mov     eax, [ebp+12]           ; eax = argv
        mov     esi, [eax+ebx*4]        ; esi = argv[i] (pointers are 4 bytes)
        inc     ebx                     ; i++ now, so every path below can just loop

        ; Flag group = first byte '-' AND second byte not NUL.
        cmp     byte [esi], '-'
        jne     .positional             ; no dash -> pattern or file name
        cmp     byte [esi+1], 0         ; lone "-" is positional
        je      .positional
        inc     esi                     ; skip the dash; esi -> first flag letter

        ; ================================================================
        ; Inner loop: one iteration per letter in a flag group ("-nvi").
        ; ================================================================
.flag_loop:
        mov     al, [esi]               ; next flag character
        test    al, al
        jz      .next_token             ; NUL = end of group -> next token
        inc     esi

        ; Look the letter up: repne scasb compares al with [edi], edi++,
        ; ecx--, and repeats while they differ and ecx is not zero.
        mov     edi, flag_table         ; scasb compares al with [edi]
        mov     ecx, FLAG_COUNT         ; search at most the 5 table bytes
        repne   scasb                   ; stops on match or ecx == 0
        jne     .unknown                ; ZF=0: no byte matched -> bad flag

        ; HIT: scasb decremented ecx for the matching byte too.
        ; Match at index i => ecx = FLAG_COUNT - (i+1) = 4 - i
        ; => i = 4 - ecx.
        ; Example: 'v' is index 2; scasb ran 3 times, ecx = 5-3 = 2 = 4-2.
        neg     ecx
        add     ecx, FLAG_COUNT - 1     ; ecx = i
        mov     eax, 1
        shl     eax, cl                 ; eax = 1 << i  (the flag's bit)
        or      [edx], eax              ; flags |= bit (repeats are harmless)
        jmp     .flag_loop              ; next letter in the same group

.unknown:
        ; al still holds the unrecognised letter (scasb does not change al).
        movzx   eax, al                 ; offending char as positive int
        jmp     .exit

        ; ================================================================
        ; Positional token: fill pattern first, then path, else error.
        ; ================================================================
.positional:
        ; Test for NULL, not for "empty string": the empty pattern ""
        ; is a valid pattern (pointer non-NULL, first byte NUL).
        cmp     dword [edx+4], 0
        jne     .try_path               ; pattern already taken
        mov     [edx+4], esi            ; 1st positional = pattern
        jmp     .next_token
.try_path:
        cmp     dword [edx+8], 0
        jne     .fail                   ; 3rd positional -> usage error
        mov     [edx+8], esi            ; 2nd positional = file
        jmp     .next_token

        ; ================================================================
        ; All tokens read: both positionals are required.
        ; ================================================================
.check_done:
        cmp     dword [edx+4], 0        ; pattern missing?
        je      .fail
        cmp     dword [edx+8], 0        ; path missing?
        je      .fail
        xor     eax, eax                ; success -> return 0
        jmp     .exit

.fail:
        mov     eax, -1                 ; usage error

.exit:
        ; popa would overwrite eax with the saved value, so patch the saved
        ; eax slot (esp+28 right after pusha) with our result first.
        ; pusha layout from esp upward: edi esi ebp esp ebx edx ecx eax
        ;                       offset:  0   4   8   12  16  20  24  28
        mov     [esp+28], eax
        popa                            ; restore everything; eax = result
        leave                           ; undo enter: esp = ebp, pop ebp
        ret
