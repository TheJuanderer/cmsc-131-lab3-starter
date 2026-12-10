<!--no-pdf-->
# CMSC 131 Lab 3 Starter

[![lab3-checks](https://github.com/WhiteLicorice/cmsc-131-lab3-starter/actions/workflows/test.yml/badge.svg)](https://github.com/WhiteLicorice/cmsc-131-lab3-starter/actions/workflows/test.yml)

A grep clone whose correctness is agreement with `grep` itself, byte for byte. The manual is the assignment. This file is the repository's own notes.

## Layout

```text
Makefile            platform preamble and build rules
driver.c            provided: file reading, the line loop, and output
cdecl.h             provided: the cdecl macros for the C boundary
args.asm            yours
match.asm           yours
lines.asm           yours
fmt.asm             yours
run_tests.sh        provided: the correctness gate
contract_test.c     provided: the second pass, in C
contract_regs.asm   provided: register checks for contract_test
LICENSE             provided: the repository licence
tests/              provided: the test corpus
```

## What to Run

On Windows, run these commands in Git Bash, the shell from Block 1. In that
shell, `make` is your alias for `mingw32-make`. On Linux, use
your terminal.

```bash
make
make check
```

`make` builds `rengrep` and `contract_test`. `make check` builds both, then
runs `./run_tests.sh`, which reports each test and exits nonzero when any
of them differ.

The first `make check` takes the longest, often more than a minute on
Windows. It saves the output of your installed `grep` in `.grep-cache`, and
later runs read that saved output. A change to your `grep`, `run_tests.sh`,
or a test file makes the next run save the output again.

The gate has two passes. The first runs your tool and `grep` with the same
arguments and compares the two outputs byte for byte. It does that across
all 32 flag subsets, 7 patterns, and 6 files: 1344 comparisons. The second
is `contract_test`. It calls the four routines directly. It checks the
capacity argument, the boundary rules, the formatter, the parser, and the
register discipline. Both passes run every time, because each one catches
what the other cannot.

## Reading a First Run

The assembly files ship as stubs that assemble and link as-is, so the build
works before you write any code. Right now the parser stub exits 2 for
every command. The gate requires exit 0 for a valid invocation, so all
1345 checks fail. That red run is the correct starting state for a starter.
Expect the first passing cells once `args.asm` and `lines.asm` are in
place, and the badge turns green when the matching and formatting routines
are done.

The provided files are fixtures. The grader compares your fork against the
starter. An edit to `driver.c`, `Makefile`, `run_tests.sh`, or a `tests/`
file appears as a diff in the open.

## Documentation

The three sections at the end of this file are yours. Complete Design Notes
and Subsystem Ownership before the Week 1 progress report. Complete Quirks
and Issues before the Week 3 progress report. Each section says what it
needs. Leave the rest of this file as it is.

---

## Design Notes

Complete this section before the Week 1 progress report. The syllabus asks
for problem analysis, a solution architecture, and an estimated timeline.
Keep each part short. Update it when the plan changes.

### Problem analysis

The tool implements five flags: `-n` prefixes selected lines with their
1-based line number, `-c` prints only the selected-line count, `-v` selects
nonmatching lines, `-i` ignores ASCII letter case, and `-w` requires a whole
word match. The oracle is `grep -F` under the C locale. Agreement means the
same output bytes for the same arguments; a literal substring inside a
longer word matches unless `-w` is enabled.

### Solution architecture

`parse_args` recognizes grouped flags with `scasb` over the `ncviw` table
and records the two positional arguments. `index_lines` scans the file
buffer once and stores each line's byte offset and length, excluding its
newline. The driver calls `line_matches` for each indexed line; it uses
`repe cmpsb` for exact byte comparisons, a register-only folding loop for
`-i`, and one shared boundary check for `-w`. `int_to_dec` divides by ten,
pushes remainders, and pops them into the output in forward order.

The assembly routines preserve `ebx`, `esi`, `edi`, and `ebp`; each routine
sets `cld` before using a string instruction. In matching, `esi` and `edi`
are the candidate and pattern pointers, while `ecx` is the comparison count.
The line index uses `ecx` as its byte offset. The formatter uses `eax` for
the quotient, `edx` for the remainder, `ebx` for ten, and `esi` for the
output pointer. The parser uses `ebx` for the argument index, `esi` for the
current token, `edi` for the flag table, and `ecx` for the `scasb` count and
bit index.

`args.asm`
```javascript
 Stack frame (after enter 0,0 and pusha), addresses grow upward:

       [ebp+16]   out   (struct args *)
       [ebp+12]   argv  (char **)
       [ebp+8]    argc  (int)
       [ebp+4]    return address
       [ebp]      saved ebp
       [ebp-4]    saved eax  \
       [ebp-8]    saved ecx   |
       [ebp-12]   saved edx   |  pusha block (32 bytes)
       [ebp-16]   saved ebx   |  esp points at saved edi
       [ebp-20]   saved esp   |  => saved eax is at [esp+28]
       [ebp-24]   saved ebp   |
       [ebp-28]   saved esi   |
       [ebp-32]   saved edi  /   <- esp

 Register roles inside the routine:
       ebx  index of the current argv token (starts at 1, skips argv[0])
       edx  pointer to the out struct
       esi  pointer to the current byte of the token being read
       edi  pointer into flag_table (scasb works through edi)
       ecx  scasb counter / shift count
       al   the flag character being looked up
```

### Timeline

One line per week. Name the subsystem each week finishes and the member
who owns it.

| Week | Goal | Owner |
|---|---|---|
| 1 | Args and lines | Brent |
| 2 | Matching | Jared |
| 3 | Formatting and flags | JM |
| 4 | Defense | All members |

## Subsystem Ownership

Complete this section before the Week 1 progress report. The manual lists
the three subsystems. Each member owns one. In a group of four, two members
share one. The commit history must agree with this table.

| Subsystem | Owner |
|---|---|
| Buffering and lines (`lines.asm`) | Brent |
| Matching (`match.asm`) | Jared |
| Formatting and flags (`fmt.asm`, `args.asm`, the tests you add) | JM |

## Quirks and Issues

Complete this section before the Week 3 progress report. The syllabus asks
for documentation of quirks and issues with the complete implementation.
One entry per item. State what happens, what causes it, and what the group
did about it.

### Known issues

- None known within the specified fixed-string grep subset.

### Quirks

- With `-c -v` and an empty pattern, GNU grep prints no output; adding `-w`
  makes it print the ordinary count. The driver handles this special case
  before calling the formatter because an empty pattern matches every line
  without `-w`, but matches no whole word with `-w`.
