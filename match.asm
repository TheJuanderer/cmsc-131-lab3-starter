;
; match.asm - line_matches, substring search with case folding and word
; boundaries. Callable from C.
;
; WHAT IT DOES, IN ONE PARAGRAPH
;
;   Answers "does pat appear anywhere in this line?" for one line. It tries
;   every possible start position in the line, left to right (a "candidate").
;   At each candidate it compares patlen bytes of the line with the pattern:
;     - exact mode (no -i): with the hardware string compare, repe cmpsb;
;     - fold mode (-i): with a byte loop that lowercases A-Z on both sides
;       in registers, so the line buffer itself is never modified.
;   If the bytes are equal and -w is on, it also checks that the match is a
;   whole word (no letter/digit/underscore just before or just after). The
;   first candidate that passes everything returns 1; if none does, 0.
;
;   Example: line = "a cat", pat = "cat", whole = 1
;       start 0 "a c" no | 1 " ca" no | 2 "cat" yes, before ' ' ok,
;       after = end of line ok -> return 1
;   Same line with pat = "ca", whole = 1 (last valid start = 5-2 = 3):
;       start 2 "ca" bytes match, but the byte after is 't', a word byte
;       -> rejected, keep going | start 3 "at" no | start 4 > 3 -> return 0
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
;       [ebp+24] = fold     (nonzero = -i given)
;       [ebp+28] = whole    (nonzero = -w given)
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
; Local variables and register roles:
;
;       [ebp-4]   start   offset in the line of the current candidate
;       [ebp-8]   last    last valid start = linelen - patlen
;       [ebp-12]  base    copy of the line pointer (esi/edi get advanced
;                         by the compare, so the base is reloaded from here)
;       ebx       start, loaded into a register for addressing
;       esi       walks the line bytes being compared
;       edi       walks the pattern bytes being compared
;       ecx       bytes left to compare
;       al, dl    the line byte and pattern byte (fold path), or the
;                 neighbouring byte being tested for -w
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

; WORD_BYTE_JUMPS reg, label
; Jump to the supplied failure label when the byte in the register is a
; word byte. Letters, digits, and underscore are the complete word set.
; Falls through (no jump) when the byte is NOT a word byte, which is the
; "boundary is fine" case. Comparisons are unsigned (jb/jbe), so bytes
; 0x80-0xFF are treated as non-word bytes. %% labels are local to each
; expansion, so the macro can be used more than once.
%macro WORD_BYTE_JUMPS 2
        cmp     %1, 'A'
        jb      %%lower                 ; below 'A' -> not uppercase, try lowercase
        cmp     %1, 'Z'
        jbe     %2                      ; 'A'..'Z' -> word byte
%%lower:
        cmp     %1, 'a'
        jb      %%digit
        cmp     %1, 'z'
        jbe     %2                      ; 'a'..'z' -> word byte
%%digit:
        cmp     %1, '0'
        jb      %%underscore
        cmp     %1, '9'
        jbe     %2                      ; '0'..'9' -> word byte
%%underscore:
        cmp     %1, '_'
        je      %2                      ; '_' -> word byte
%endmacro

_line_matches:
        ; --- Prologue: reserve 12 bytes of locals, then save all registers.
        enter   12,0                    ; start, last valid start, line base
        pusha

        cld                             ; cmpsb advances both comparison pointers
        mov     eax, [ebp+12]
        sub     eax, [ebp+20]           ; signed bound: linelen - patlen
        jl      .no_match               ; also rejects an over-long pattern
        mov     [ebp-8], eax            ; last = linelen - patlen
        mov     eax, [ebp+8]
        mov     [ebp-12], eax           ; preserve the line base across cmpsb
        mov     dword [ebp-4], 0        ; first candidate start

        ; ================================================================
        ; Candidate loop: try start = 0, 1, ..., last.
        ; ================================================================
.candidate:
        mov     ebx, [ebp-4]            ; ebx = start
        cmp     ebx, [ebp-8]
        jg      .no_match               ; start > last: every position failed
        cmp     dword [ebp+24], 0       ; nonzero selects the folding path
        jne     .fold_compare_setup

        ; ---- Exact path (no -i): hardware compare of patlen bytes ------
        ; repe cmpsb compares [esi] with [edi], advances both, decrements
        ; ecx, and repeats while equal and ecx != 0. ZF=1 at the end means
        ; every byte matched.
        ; For an empty pattern, test establishes ZF=1 before zero-count
        ; repe cmpsb, which otherwise leaves the previous ZF untouched.
        mov     esi, [ebp-12]
        add     esi, ebx                ; esi = line + start
        mov     edi, [ebp+16]           ; edi = pat
        mov     ecx, [ebp+20]           ; ecx = patlen
        test    ecx, ecx
        repe    cmpsb
        jne     .next_candidate         ; a byte differed -> try next start
        jmp     .candidate_equal        ; all bytes equal -> boundary check

        ; ---- Fold path (-i): same comparison, but lowercase A-Z first ---
.fold_compare_setup:
        mov     esi, [ebp-12]
        add     esi, ebx                ; esi = line + start
        mov     edi, [ebp+16]           ; edi = pat
        mov     ecx, [ebp+20]           ; ecx = patlen
        test    ecx, ecx
        jz      .candidate_equal        ; do not read for an empty pattern

.fold_compare:
        mov     al, [esi]               ; al = line byte (copy; buffer untouched)
        mov     dl, [edi]               ; dl = pattern byte
        ; Lowercase al if it is 'A'..'Z' ('a' - 'A' = 32).
        cmp     al, 'A'
        jb      .line_folded
        cmp     al, 'Z'
        ja      .line_folded
        add     al, 32
.line_folded:
        ; Lowercase dl the same way.
        cmp     dl, 'A'
        jb      .pattern_folded
        cmp     dl, 'Z'
        ja      .pattern_folded
        add     dl, 32
.pattern_folded:
        cmp     al, dl
        jne     .next_candidate         ; mismatch -> try next start
        inc     esi
        inc     edi
        dec     ecx
        jnz     .fold_compare           ; bottom-tested: guarded by the jz above

        ; ================================================================
        ; Bytes match at this start. Without -w that is a match; with -w
        ; the bytes on both sides of the match must be non-word bytes.
        ; ================================================================
.candidate_equal:
        cmp     dword [ebp+28], 0       ; boundary check is shared by both paths
        je      .matched                ; no -w -> done
        ; Byte BEFORE the match: line[start-1], absent when start == 0.
        mov     ebx, [ebp-4]
        test    ebx, ebx
        jz      .check_after            ; match at line start -> left side ok
        mov     esi, [ebp-12]
        mov     al, [esi+ebx-1]         ; al = line[start-1]
        WORD_BYTE_JUMPS al, .next_candidate

.check_after:
        ; Byte AFTER the match: line[start+patlen], absent at line end.
        mov     edx, [ebp-4]
        add     edx, [ebp+20]           ; byte immediately after this match
        cmp     edx, [ebp+12]
        je      .matched                ; line end is a word boundary
        mov     esi, [ebp-12]
        mov     al, [esi+edx]           ; al = line[start+patlen]
        WORD_BYTE_JUMPS al, .next_candidate

.matched:
        mov     eax, 1                  ; found it
        jmp     .return

.next_candidate:
        inc     dword [ebp-4]           ; a failed boundary keeps searching
        jmp     .candidate

.no_match:
        xor     eax, eax                ; no position matched -> return 0
.return:
        ; popa would restore the caller's eax, so overwrite the saved eax
        ; slot (esp+28 just after pusha) with the result first.
        mov     [esp+28], eax
        popa
        leave                           ; frees the locals and restores ebp
        ret
