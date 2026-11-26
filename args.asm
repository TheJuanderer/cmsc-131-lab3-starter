;
; args.asm - parse_args, the command line to a flag set, a pattern, and a
; file name. Callable from C.
;
; This is your starting point: it assembles and links as-is, so the build
; works before you write any code. Right now it returns -1, which makes
; rengrep print its usage line for every command. Nothing else runs until
; this routine works, so write it first. It is the shortest of the four.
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
; Fill out and return 0. Return -1 when the pattern or the file is missing,
; or when a third positional token appears. Return the offending character,
; as a positive number, on an unknown flag. The driver prints it.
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
; Bit order: n=bit0 (1), c=bit1 (2), v=bit2 (4), i=bit3 (8), w=bit4 (16).
; Adding a flag = adding one byte here (and bumping FLAG_COUNT).
flag_table      db      'ncviw'

segment .text
        global  _parse_args

_parse_args:
        enter   0,0
        pusha

        ;
        ; TODO: parse.
        ;
        ; The steps the manual describes:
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
        ; After repne scasb finds a byte, ecx has been decremented once for
        ; the hit as well. Work the index out from that before you shift.
        ;
        cld                             ; scasb honours DF; never assume it

        mov     edx, [ebp+16]           ; edx = out
        mov     dword [edx],   0        ; out->flags   = 0
        mov     dword [edx+4], 0        ; out->pattern = NULL
        mov     dword [edx+8], 0        ; out->path    = NULL

        mov     ebx, 1                  ; start at argv[1]

.next_token:
        cmp     ebx, [ebp+8]            ; i >= argc ? (signed)
        jge     .check_done
        mov     eax, [ebp+12]           ; eax = argv
        mov     esi, [eax+ebx*4]        ; esi = argv[i]
        inc     ebx

        ; Flag group = first byte '-' AND second byte not NUL.
        cmp     byte [esi], '-'
        jne     .positional
        cmp     byte [esi+1], 0         ; lone "-" is positional
        je      .positional
        inc     esi                     ; skip the dash

.flag_loop:
        mov     al, [esi]               ; next flag character
        test    al, al
        jz      .next_token             ; end of group -> next token
        inc     esi

        mov     edi, flag_table         ; scasb compares al with [edi]
        mov     ecx, FLAG_COUNT
        repne   scasb                   ; stops on match or ecx == 0
        jne     .unknown                ; ZF=0: no byte matched

        ; HIT: scasb decremented ecx for the matching byte too.
        ; Match at index i => ecx = FLAG_COUNT - (i+1) = 4 - i
        ; => i = 4 - ecx.
        neg     ecx
        add     ecx, FLAG_COUNT - 1     ; ecx = i
        mov     eax, 1
        shl     eax, cl                 ; eax = 1 << i
        or      [edx], eax              ; flags |= bit (repeats are harmless)
        jmp     .flag_loop

.unknown:
        movzx   eax, al                 ; offending char as positive int
        jmp     .exit

.positional:
        ; Test for NULL, not for "empty string": the empty pattern ""
        ; is a valid pattern (pointer non-NULL, first byte NUL).
        cmp     dword [edx+4], 0
        jne     .try_path
        mov     [edx+4], esi            ; 1st positional = pattern
        jmp     .next_token
.try_path:
        cmp     dword [edx+8], 0
        jne     .fail                   ; 3rd positional -> usage error
        mov     [edx+8], esi            ; 2nd positional = file
        jmp     .next_token

.check_done:
        cmp     dword [edx+4], 0        ; pattern missing?
        je      .fail
        cmp     dword [edx+8], 0        ; path missing?
        je      .fail
        xor     eax, eax                ; success
        jmp     .exit

.fail:
        mov     eax, -1

.exit:
        ; popa would overwrite eax with the saved value, so patch the saved
        ; eax slot (esp+28 right after pusha) with our result first.
        mov     [esp+28], eax
        popa                            ; restore everything; eax = result
        leave
        ret