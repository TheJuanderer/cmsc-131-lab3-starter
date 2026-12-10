;
; lines.asm - index_lines, a file buffer to a list of lines. Callable from C.
;
; WHAT IT DOES, IN ONE PARAGRAPH
;
;   The driver reads the whole file into one byte buffer. This routine does
;   not copy anything. It scans the buffer once, byte by byte, and for every
;   line records WHERE it starts (offset from the buffer start) and HOW LONG
;   it is (newline not counted). The driver then uses buf+offset and length
;   to look at each line without needing NUL terminators.
;
;   Example: buf = "ab\n\ncd"  (len 6, no newline at the end)
;
;       offset: 0  1  2   3   4  5
;       byte:   a  b  LF  LF  c  d
;
;       entry 0: offset 0, length 2   "ab"
;       entry 1: offset 3, length 0   ""   (the empty line between the LFs)
;       entry 2: offset 4, length 2   "cd" (the unterminated tail)
;       return 3
;
; The contract, from driver.c:
;
;       int max                     [ebp+20]
;       struct line *out            [ebp+16]
;       int len                     [ebp+12]
;       char *buf                   [ebp+8]
;
;       struct line { int offset; int length; };   8 bytes per entry:
;                     +0          +4                entry k is at out + k*8
;
; Fill out with one entry per line and return the number of entries
; written. The capacity is a hard limit: stop when out is full and return
; what you wrote. max == 0 writes nothing and returns 0.
;
; Requirements from the manual:
;
;   * A line's length EXCLUDES its trailing newline.
;   * A file with no trailing newline still indexes its last line.
;   * An empty file (len == 0) has zero lines.
;   * Preserve ebx, esi, edi, and ebp. Return the count in eax.
;   * No calls into the C standard library.
;
; Local variables and register roles:
;
;       [ebp-4]  start  offset of the first byte of the line being built
;       [ebp-8]  count  how many entries have been written to out so far
;       ecx      offset of the byte currently being examined
;       esi      buf (reloaded each byte)
;       edi      out (reloaded each time an entry is written)
;       eax/edx  scratch: entry index, offset and length being stored
;

; Windows C puts a leading underscore on every exported name. Linux C does
; not. The Makefile passes -d ELF_TYPE on Linux. This block then respells
; the names below to match. asm_io.inc does the same for _asm_main in the
; bootcamp blocks. Leave this block alone.
%ifdef ELF_TYPE
  %define _index_lines index_lines
  section .note.GNU-stack noalloc noexec nowrite progbits
%endif

segment .text
        global  _index_lines

_index_lines:
        ; --- Prologue: reserve 8 bytes of locals, then save all registers.
        enter   8,0                     ; locals: current line start, count
        pusha

        mov     dword [ebp-4], 0        ; start = 0: the first line begins at byte 0
        mov     dword [ebp-8], 0        ; count = 0: no entries written yet
        mov     ecx, 0                  ; scan position = 0

        ; --- Early exits. jle is signed, so a negative len or max is also
        ; treated as "nothing to do".
        cmp     dword [ebp+12], 0       ; empty buffer has no lines
        jle     .done
        cmp     dword [ebp+20], 0       ; zero capacity writes nothing
        jle     .done

        ; ================================================================
        ; Main scan: look at buf[ecx]; every LF closes one line.
        ; ================================================================
.scan:
        cmp     ecx, [ebp+12]           ; reached the end of the buffer?
        jge     .tail                   ; yes -> handle a possible last line
        mov     esi, [ebp+8]            ; esi = buf
        cmp     byte [esi+ecx], 10      ; is buf[ecx] a newline (LF, 10)?
        jne     .next_byte              ; ordinary byte -> keep scanning

        ; A newline closes [start, ecx), so its length excludes the LF.
        mov     eax, [ebp-8]            ; eax = count = index of the new entry
        cmp     eax, [ebp+20]           ; out already full (count >= max)?
        jge     .done                   ; yes -> stop, return what we have
        mov     edi, [ebp+16]           ; edi = out
        mov     edx, [ebp-4]
        mov     [edi+eax*8], edx        ; out[count].offset = start
        mov     edx, ecx
        sub     edx, [ebp-4]
        mov     [edi+eax*8+4], edx      ; out[count].length = ecx - start
        inc     eax
        mov     [ebp-8], eax            ; count++
        lea     eax, [ecx+1]
        mov     [ebp-4], eax            ; next line starts right after the LF

.next_byte:
        inc     ecx                     ; advance to the next byte
        jmp     .scan

        ; ================================================================
        ; End of buffer: record the last line if it had no closing LF.
        ; ================================================================
.tail:
        ; Only a nonempty unterminated tail is a final line. A trailing LF
        ; already closed the last line and must not add an extra entry.
        mov     eax, [ebp-4]
        cmp     eax, [ebp+12]           ; start >= len means no bytes after the last LF
        jge     .done
        mov     eax, [ebp-8]
        cmp     eax, [ebp+20]           ; still room for one more entry?
        jge     .done
        mov     edi, [ebp+16]           ; edi = out
        mov     edx, [ebp-4]
        mov     [edi+eax*8], edx        ; out[count].offset = start
        mov     edx, [ebp+12]
        sub     edx, [ebp-4]
        mov     [edi+eax*8+4], edx      ; out[count].length = len - start
        inc     eax
        mov     [ebp-8], eax            ; count++

.done:
        ; Return count. popa would restore the caller's eax, so overwrite
        ; the saved eax slot (esp+28 just after pusha) with the result.
        mov     eax, [ebp-8]
        mov     [esp+28], eax
        popa
        leave                           ; frees the locals and restores ebp
        ret
