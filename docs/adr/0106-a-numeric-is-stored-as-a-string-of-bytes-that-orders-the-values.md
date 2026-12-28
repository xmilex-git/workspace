---
status: accepted
date: 2026-12-28
---

# A NUMERIC is stored as a string of bytes that orders the values

Decided by the user, 2026-12-28. Issue: CBRD-28986, EPIC CBRD-28929.

The EPIC stopped on 2026-12-28. The code is on the fork branch `wip/cbrd-28986-numeric` and is not gated: 193 unit items pass in optdebug, no SQL suite has run. The times below are those of a program on the modules of the new executor, not of the engine.

## Decision

A NUMERIC has one stored form in table, index, list file, log, catalog and in a batch of the new executor:

`[length byte] [head] [pair]... ([0x66])`

- **Length byte.** The count of the bytes behind it, 1 to 21.
- **Head.** 0x80 alone is zero. The value is 0.P1P2... x 100^(e + 1), for e from -65 to 62. The head of a positive value is 0xC1 + e. That of a negative value has all bits turned.
- **Pair.** Two decimal digits P: P + 1 in a positive value, 101 - P in a negative one. There are up to 20. Zero pairs at the end are left out.
- **0x66** closes a negative value of fewer than 20 pairs.

| Value | Bytes |
|---|---|
| 0, 0.00 | `01 80` |
| 1.5, 1.50 | `03 c1 02 33` |
| 100.00 | `02 c2 02` |
| -12.34 | `04 3e 59 43 66` |

Compare: the bytes behind the length byte as they lie, then their count. Equality and hash: all bytes.

## The specification changes with it

- **A value does not know its scale.** 1.50 is 1.5 and prints 1.5: from a column NUMERIC (10,2), in an expression, in a conversion to a string, in a client, in unloaddb. The declared scale still rounds a value when it is written, and the declared precision still limits it.
- **Range.** 0, or from 1E-130 up to below 1E126. A value that is too small becomes 0. A quotient that is too small is an error, and so is each value that is too great.
- **Digits.** 40 when the count of digits before the decimal point is even, 39 when it is odd. A result with more digits is rounded half away from zero.
- Rounding and the number of digits of a division, AVG and a product stay, but for these limits.
- A quotient with a dividend of 39 or 40 digits is rounded exactly. Before, digits of the dividend were cut first, so its last digit can change.
- The behavior agrees with what Oracle Database shows for the same statements.

## What an application sees

- JDBC gets the text and makes a BigDecimal of it: 1.50 comes as 1.5 with the scale 1. `equals ()` with a BigDecimal of 1.50 is false, `compareTo ()` is 0. An application that prints a BigDecimal shows fewer zeros. The scale of the column in ResultSetMetaData stays. No suite of ours tests this.
- CCI hands on the text.
- `oracle_compat_number_behavior` has no effect on the zeros of a NUMERIC any more. Its other effects stay: a division of two integers gives a NUMERIC, and a FLOAT or DOUBLE prints without zeros at the end.

## Differences from Oracle that stay

- A text has "0.5", not ".5", and all digits of a very great or small number, not an exponent.
- In a record of a table zero bytes follow a value up to a multiple of 4: an offset in a record has two bits for flags. A key of an index and a list file have none.
- The limits of a declared precision and scale stay where they are narrower.

## Why

- Equal values have equal bytes. So one comparison and one hash serve index, sort, join, GROUP BY and DISTINCT, and nothing is converted before them. The old form told that only for two values of one scale.
- A value passes from the table to the index, to a temp file and to a new row as it lies.

## What it costs and gives

Two programs on the modules of the new executor, 1M rows, one thread, elapsed time, the old form against a form with the same bytes that also kept the scale:

- DISTINCT and hash join on a NUMERIC without a precision: -46 % and -44 %.
- Sort, an index key of several columns as one string, join with a precision, INSERT .. SELECT: no difference above the noise.
- SUM and sums of products: +14 to +19 %. GROUP BY with SUM: +13 %. A value must be joined from its digits before it is a number.

## Rules that follow

- No type choice, order or key may depend on the scale of a value. Only a domain has one.
- The bytes are known in `numeric_opfunc.[ch]` and in one section of `rowset_numeric.[ch]`. All others call these.
- Every value that is made passes `numeric_fits ()`. A new operation rounds with `float_numeric_round_and_pack ()` or `numeric_make_float ()`, never by itself.

## Consequences

- A database of an older build cannot be opened: the disk compatibility level changes. It needs unload and load.
- The size of a value changes. `DISK_SIZE ()` of a NUMERIC gives another number.

## Not chosen

- The old form with a repaired comparison: it is as fast with a precision, but it needs a conversion before each hash and comparison across scales and without a precision.
- The scale of a value in free bits of the length byte: 1.50 would stay 1.50, but equal values would have different bytes, and each comparison of whole fields would need care.
- An end mark in place of the length byte: each reader must look for the end of a value, 9 to 55 instructions each.
