;
; fmt.asm - int_to_dec, integer to decimal text. Callable from C.
;
; WHAT IT DOES, IN ONE PARAGRAPH
;
;   The driver needs to print numbers (line numbers for -n, the count for
;   -c) without printf. This routine turns an int into its ASCII digits.
;   Dividing by 10 peels digits off the RIGHT end first (1234 -> 4, 3, 2, 1),
;   so each digit is pushed on the stack as it is found, then the digits
;   are popped off, which reverses them into the correct order (1, 2, 3, 4).
;
;   Example: n = 120
;       120 / 10 = 12 rem 0  -> push '0'
;        12 / 10 =  1 rem 2  -> push '2'
;         1 / 10 =  0 rem 1  -> push '1'   quotient 0 -> stop
;       pop '1', '2', '0'    -> out = "120", return 3
;
; The contract, from driver.c:
;
;       char *out                   [ebp+12]
;       int n                       [ebp+8]
;
;       int int_to_dec(int n, char *out)
;
; Write the decimal text of n into out, return the number of bytes written.
; No leading zeros except for n == 0, which is "0". No sign. No terminator.
; The caller provides a buffer at least 16 bytes (a 32-bit value has at
; most 10 decimal digits).
;
; Requirements from the manual:
;
;   * Divide by ten repeatedly, collecting remainders, which come out
;     backwards.
;   * The stack does the reversal. Push each remainder, then pop them into
;     the output in order.
;   * The loop must be bottom-tested so that zero emits one digit. A
;     top-tested loop emits nothing for n == 0, which is the classic bug.
;   * Clear edx before every div. The div writes its remainder there.
;   * Preserve ebx, esi, edi, and ebp. Return the byte count in eax.
;   * No calls into the C standard library.
;
; The driver never passes a negative. It does pass 0, for -c on a file
; with no matching line, and int_to_dec must print that as one digit.
;
; Register roles:
;
;       eax  the number still to convert (the running quotient)
;       edx  remainder of each div = the next digit, then its ASCII code
;       ebx  the constant divisor 10
;       ecx  how many digits are currently pushed on the stack
;       esi  where the next output byte is written
;

; Windows C puts a leading underscore on every exported name. Linux C does
; not. The Makefile passes -d ELF_TYPE on Linux. This block then respells
; the names below to match. asm_io.inc does the same for _asm_main in the
; bootcamp blocks. Leave this block alone.
%ifdef ELF_TYPE
  %define _int_to_dec int_to_dec
  section .note.GNU-stack noalloc noexec nowrite progbits
%endif

segment .text
        global  _int_to_dec

_int_to_dec:
        ; --- Prologue: standard frame, then save all 8 general registers.
        enter   0,0
        pusha

        mov     eax, [ebp+8]            ; current quotient (starts as n)
        mov     esi, [ebp+12]           ; output pointer (starts at out)
        mov     ebx, 10                 ; divisor
        xor     ecx, ecx                ; number of digits on the stack

        ; ================================================================
        ; Phase 1: produce digits right-to-left and push them.
        ; ================================================================
.digits:
        xor     edx, edx                ; div uses edx:eax as its dividend
        div     ebx                     ; eax = eax / 10, edx = eax % 10 (0..9)
        add     dl, '0'                 ; digit value -> ASCII character
        push    edx                     ; remainders reverse the digit order
        inc     ecx                     ; one more digit waiting on the stack
        test    eax, eax
        jnz     .digits                 ; bottom test makes zero emit "0"

        ; ================================================================
        ; Phase 2: pop digits (most significant first) into out.
        ; Every push above is matched by one pop here, so the stack is back
        ; to the pusha block when this loop ends.
        ; ================================================================
.write_digits:
        pop     edx                     ; last pushed = leftmost digit
        mov     [esi], dl               ; store its ASCII byte
        inc     esi
        dec     ecx
        jnz     .write_digits           ; until all digits are written

        ; popa restores the caller's eax too; replace its saved slot with
        ; the byte count returned by this routine.
        mov     eax, [ebp+12]           ; eax = start of out
        mov     edx, esi
        sub     edx, eax                ; edx = bytes written = esi - out
        mov     [esp+28], edx           ; saved-eax slot = return value
        popa
        leave
        ret
