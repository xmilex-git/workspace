---
status: accepted
date: 2026-12-27
---

# The new executor is built of modules, with one table row for each part

Decided by the user, 2026-12-27. Scope: EPIC CBRD-28929, `src/query/exec` and what it adds elsewhere.

## Context

The user wants a structure in which a part can be changed or added in its place and the rest works on, so that the code is easy to maintain.

Measured on the branch at edb29f352d. A function over a batch takes one loop and one row of a table: good. A step of a condition (`REX_LIKE`) is
named in seven files: the enumerator, its shape, its check, its link, its emission, its two forms and its name in the dump. The walk over the wanted
rows exists three times. Loops for the types are made by macros in one file and by templates in another. `rowset_expr_kernels.c` has 2,330 lines with
numbers, conditions, collections, regular expressions, serials and session variables.

## Decision

- **D1. One job for a module.** A module is one header and its sources. The header says what the module does, who owns the memory and what a caller keeps
  to. A caller reads the header only. A file has one reason to change; when a family of functions grows, it gets a file of its own.
- **D2. Layers, in one direction.** formats of values (`rowset`) -> functions over a batch (`rowset_fn_*`, `rowset_numeric`, `rowset_string`) -> programs of
  expressions (`rowset_expr*`) -> row sources (`rs_*`) -> the run of a statement (`qexec_*`). The plan (`xasl_plan_*`) stands beside them and knows only its
  own bytes. No module includes one above it. The core of a function knows neither a rowset nor a plan.
  The context of a run (`qexec_ctx`) stands below the row sources, for they include it; a program of expressions knows only `exec_run.h`. The client checks, dumps and lays out a plan, so four includes go up;
  each has its reason in the test.
- **D3. One row for each part.** A function, a step and a row source type are each described in one row of one table: what it takes and gives, its check,
  its flags, its loop for a row and its loop for a batch, its name in a dump, its words in a trace. All others read the row: the check of a plan, the link,
  the dump, the trace, the compiler. There is no second `switch` over the same enumeration. A missing row stops the build.
  - An exception is a fact that two or three rows have and all others would leave empty: it stays a `switch` in one function.
  - The table may be a list macro when two libraries read different columns: the client has the check and the dump, only the server has the loops.
  - A faster variant of a row source (a unique key, a row by its address) is a row of its own, chosen by the compiler, not a test in the loop.
  - A row has no empty entry: a part that does nothing names the default function, so a caller tests nothing.
- **D4. Only the layer of values knows types.** What the engine must know of a type in a batch stands in one traits structure: its format, how a cell is read and written, its order,
  its bytes in a list file. Joins, sorts, aggregates, set operations and spills do not know types: they ask that layer, for a whole batch, for hashes and for keys
  that are compared as bytes or as one 64-bit number, and work on these. A `switch` over types above the layer of values is a finding.
  The hash and the key come with their first user.
- **D5. Templates for loops.** One body of a loop. The type, "can be NULL", "is constant" and the operation are template parameters, chosen one time before the first row.
  No macro makes a function. Bodies stay in the source file with a list of the instances; a header holds a body only when it must be inlined.
  For a row there is no virtual call, no pointer to a function and no test of what is the same in all rows.
  Many instances are only for the loops that a measurement shows to be hot: the scan of a page, the load and the probe of a hash table, the hash of a key.
  An ordinary function has two bodies: one row and a batch.
  - The instances are an explicit list of the combinations that occur. One general loop serves all others, so a missing instance costs time, never a result.
  - The choice is made one time, at the link or at the open, and stands as a pointer in the state.
  - A constant is brought to the right side before the loop (`5 < a` runs as `a > 5`), so no loop exists for a constant on the left where the operation allows it.
  - "Can be NULL" is no parameter for cells of a fixed size: a word of rows is computed and the NULL bits are joined after it.
- **D6. A row source is one file.** `rs_<name>.c` has its spec, its state, its functions and its row; a large one is cut into `rs_<name>_<part>.c`. It knows its children only as row sources. What two of them need (a hash table, sorted
  runs, a spill, a key as bytes) is a module of its own.
- **D7. No abstraction for one user.** A part becomes a module, a parameter or a template when a second user is there or its issue is the next one. Else the plain code stays.
- **D8. The structure costs no speed.** The instructions of the measured programs stay within 1 % when code moves. If they do not, the structure is corrected, not the number.
  The way through the table is the rule. A measured hot place may jump over it with a direct call, when the way through the table stays and gives the same result; a comment names the measurement.

## How it is checked

- A unit item reads the includes of `src/query/exec` and fails when a module includes one above it (D2).
- `static_assert` fixes the count of each table (D3).
- **The proof of the structure**: a patch, kept with the tests, that adds one test function, one test type of step and one test row source. Each touches one source file with its loops, one
  table row, one declaration in the header of the module and the source list of each library, and nothing else; a step with a check of its own also adds that check in the file that both libraries have. A review counts the files that a new part touched; more than that is a finding.

## Checked against a mature engine

The rules were compared with the structure of a mature commercial engine before they were applied (2026-12-27; the notes are private). It has the layers, the table row for each operator and each
row source, the loops from one source and a file for each row source. Taken over from it: joins and sorts that know no types, a row for each variant, default functions, the direct call at a hot place.
"No abstraction for one user" (D7) is our own rule.

## Consequences

The steps, the loops made by macros and the large kernel file are moved into this form before a second session writes functions, and before the first row source (CBRD-28934)
is written: each later part copies what it finds. Moves are commits without a change of behavior.

This replaces the rule of the first design that forbids templates and makes loops by including a macro file.
