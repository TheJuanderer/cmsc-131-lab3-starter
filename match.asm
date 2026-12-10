;
; match.asm - line_matches, substring search with case folding and word
; boundaries. Callable from C.
;
; This is your starting point: it assembles and links as-is, so the build
; works before you write any code. Right now it always returns 0 (no
; match), which makes rengrep print nothing. Your job is to replace that
; with the search described below.
;
; The contract, from driver.c:
;
;       int line_matches(char *line, int linelen,
;                        char *pat, int patlen,
;                        int fold, int whole)
;
; so on the stack after a cdecl call:
;       [ebp+8]  = line
;       [ebp+12] = linelen
;       [ebp+16] = pat
;       [ebp+20] = patlen
;       [ebp+24] = fold
;       [ebp+28] = whole
;
; Return 1 in eax if pat occurs in line, 0 otherwise.
;
; Requirements from the manual:
;
;   * Use the x86 string instructions for the inner comparison. repe cmpsb
;     at minimum. A mov/cmp loop does not satisfy the activity.
;   * fold: compare case-insensitively WITHOUT modifying the buffer. Fold
;     in a register at comparison time. This path cannot use repe cmpsb
;     (it compares raw bytes), so a folding loop for that path is expected.
;   * whole: a match counts only when the byte before the match and the
;     byte after it are both non-word characters or absent. A failed
;     word-boundary check does NOT end the search. Keep scanning.
;   * The search bound is linelen - patlen, not linelen. Compare it with a
;     signed jump. When patlen is larger than linelen the difference is
;     negative. An unsigned jump reads it as enormous, and the scan runs
;     off the line into memory the process does not own and faults. This
;     is the Block 5 lesson.
;   * An empty pattern matches at every position, as it does in grep. A
;     rep prefix with ecx = 0 executes nothing and leaves the flags as they
;     were, so set ZF yourself before repe cmpsb. A bottom-tested folding
;     loop needs its own guard.
;   * Set cld explicitly. The direction flag persists across calls and
;     assuming it is clear is how a routine that works alone breaks when
;     called after something else.
;   * Preserve ebx, esi, edi, and ebp. Return in eax.
;   * No calls into the C standard library.
;
; Word characters are A-Z, a-z, 0-9, and _.
;

; Windows C puts a leading underscore on every exported name. Linux C does
; not. The Makefile passes -d ELF_TYPE on Linux. This block then respells
; the names below to match. asm_io.inc does the same for _asm_main in the
; bootcamp blocks. Leave this block alone.
%ifdef ELF_TYPE
  %define _line_matches line_matches
  section .note.GNU-stack noalloc noexec nowrite progbits
%endif

segment .text
        global  _line_matches

; Jump to the supplied failure label when the byte in the register is a
; word byte. Letters, digits, and underscore are the complete word set.
%macro WORD_BYTE_JUMPS 2
        cmp     %1, 'A'
        jb      %%lower
        cmp     %1, 'Z'
        jbe     %2
%%lower:
        cmp     %1, 'a'
        jb      %%digit
        cmp     %1, 'z'
        jbe     %2
%%digit:
        cmp     %1, '0'
        jb      %%underscore
        cmp     %1, '9'
        jbe     %2
%%underscore:
        cmp     %1, '_'
        je      %2
%endmacro

_line_matches:
        enter   12,0                    ; start, last valid start, line base
        pusha

        cld                             ; cmpsb advances both comparison pointers
        mov     eax, [ebp+12]
        sub     eax, [ebp+20]           ; signed bound: linelen - patlen
        jl      .no_match               ; also rejects an over-long pattern
        mov     [ebp-8], eax
        mov     eax, [ebp+8]
        mov     [ebp-12], eax           ; preserve the line base across cmpsb
        mov     dword [ebp-4], 0        ; first candidate start

.candidate:
        mov     ebx, [ebp-4]
        cmp     ebx, [ebp-8]
        jg      .no_match
        cmp     dword [ebp+24], 0       ; nonzero selects the folding path
        jne     .fold_compare_setup

        ; For an empty pattern, test establishes ZF=1 before zero-count
        ; repe cmpsb, which otherwise leaves the previous ZF untouched.
        mov     esi, [ebp-12]
        add     esi, ebx
        mov     edi, [ebp+16]
        mov     ecx, [ebp+20]
        test    ecx, ecx
        repe    cmpsb
        jne     .next_candidate
        jmp     .candidate_equal

.fold_compare_setup:
        mov     esi, [ebp-12]
        add     esi, ebx
        mov     edi, [ebp+16]
        mov     ecx, [ebp+20]
        test    ecx, ecx
        jz      .candidate_equal        ; do not read for an empty pattern

.fold_compare:
        mov     al, [esi]
        mov     dl, [edi]
        cmp     al, 'A'
        jb      .line_folded
        cmp     al, 'Z'
        ja      .line_folded
        add     al, 32
.line_folded:
        cmp     dl, 'A'
        jb      .pattern_folded
        cmp     dl, 'Z'
        ja      .pattern_folded
        add     dl, 32
.pattern_folded:
        cmp     al, dl
        jne     .next_candidate
        inc     esi
        inc     edi
        dec     ecx
        jnz     .fold_compare

.candidate_equal:
        cmp     dword [ebp+28], 0       ; boundary check is shared by both paths
        je      .matched
        mov     ebx, [ebp-4]
        test    ebx, ebx
        jz      .check_after
        mov     esi, [ebp-12]
        mov     al, [esi+ebx-1]
        WORD_BYTE_JUMPS al, .next_candidate

.check_after:
        mov     edx, [ebp-4]
        add     edx, [ebp+20]           ; byte immediately after this match
        cmp     edx, [ebp+12]
        je      .matched                ; line end is a word boundary
        mov     esi, [ebp-12]
        mov     al, [esi+edx]
        WORD_BYTE_JUMPS al, .next_candidate

.matched:
        mov     eax, 1
        jmp     .return

.next_candidate:
        inc     dword [ebp-4]           ; a failed boundary keeps searching
        jmp     .candidate

.no_match:
        xor     eax, eax
.return:
        mov     [esp+28], eax
        popa
        leave
        ret
