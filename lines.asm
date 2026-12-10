;
; lines.asm - index_lines, a file buffer to a list of lines. Callable from C.
;
; This is your starting point: it assembles and links as-is, so the build
; works before you write any code. Right now it returns 0 lines, which makes
; rengrep print nothing. Your job is to replace that with the index
; described below.
;
; The contract, from driver.c:
;
;       int max                     [ebp+20]
;       struct line *out            [ebp+16]
;       int len                     [ebp+12]
;       char *buf                   [ebp+8]
;
;       struct line { int offset; int length; };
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
; The manual calls this "buffer to line index". Walk the buffer, find the
; newlines yourself, and record where each line starts and how long it
; is. The driver reads the file into one buffer and uses your index to
; treat it as a list of lines.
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
        enter   8,0                     ; locals: current line start, count
        pusha

        mov     dword [ebp-4], 0        ; first byte of the current line
        mov     dword [ebp-8], 0        ; entries written
        mov     ecx, 0                  ; byte offset being scanned

        cmp     dword [ebp+12], 0       ; empty buffer has no lines
        jle     .done
        cmp     dword [ebp+20], 0       ; zero capacity writes nothing
        jle     .done

.scan:
        cmp     ecx, [ebp+12]
        jge     .tail
        mov     esi, [ebp+8]
        cmp     byte [esi+ecx], 10
        jne     .next_byte

        ; A newline closes [start, ecx), so its length excludes the LF.
        mov     eax, [ebp-8]
        cmp     eax, [ebp+20]
        jge     .done
        mov     edi, [ebp+16]
        mov     edx, [ebp-4]
        mov     [edi+eax*8], edx
        mov     edx, ecx
        sub     edx, [ebp-4]
        mov     [edi+eax*8+4], edx
        inc     eax
        mov     [ebp-8], eax
        lea     eax, [ecx+1]
        mov     [ebp-4], eax

.next_byte:
        inc     ecx
        jmp     .scan

.tail:
        ; Only a nonempty unterminated tail is a final line. A trailing LF
        ; already closed the last line and must not add an extra entry.
        mov     eax, [ebp-4]
        cmp     eax, [ebp+12]
        jge     .done
        mov     eax, [ebp-8]
        cmp     eax, [ebp+20]
        jge     .done
        mov     edi, [ebp+16]
        mov     edx, [ebp-4]
        mov     [edi+eax*8], edx
        mov     edx, [ebp+12]
        sub     edx, [ebp-4]
        mov     [edi+eax*8+4], edx
        inc     eax
        mov     [ebp-8], eax

.done:
        mov     eax, [ebp-8]
        mov     [esp+28], eax
        popa
        leave
        ret
