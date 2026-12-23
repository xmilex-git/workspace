---
name: cubrid-manual
description: Search the CUBRID manual (RST docs in en/ and ko/) for SQL syntax, configuration parameters, API references, admin utilities, and any CUBRID documentation. Use when you need to look up CUBRID behavior, verify SQL semantics, or answer questions about CUBRID features.
---

# CUBRID manual search

The manual is `/home/cubrid/dev/cubrid-manual`, in `en/` and `ko/`, as `.rst` files. Search `en/`, unless the user writes in Korean or asks for the Korean text.

| Topic | Place |
|---|---|
| SQL syntax, data types, identifiers, keywords, partitions | `sql/` |
| functions | `sql/function/` (`string_fn.rst`, `datetime_fn.rst`, `numeric_fn.rst`, ...) |
| SELECT, INSERT, UPDATE, DELETE, MERGE, CTE | `sql/query/` |
| utilities, configuration parameters, troubleshooting | `admin/` (`admin_utils.rst`) |
| JDBC, CCI, PHP, Python, Node.js, ODBC, Perl, Ruby, ADO.NET | `api/` |
| PL/CSQL, Java stored procedures, packages | `pl/` |
| release notes | `release_note/` |
| HA, security, shard, csql, environment, installation | `ha.rst`, `security.rst`, `shard.rst`, `csql.rst`, `env.rst`, `install.rst` |

1. Select the place from the table.
2. Search it without case: `rg -i -g '*.rst' "<search_term>" /home/cubrid/dev/cubrid-manual/en/<place>`.
3. Read the section around the hit, not the full file. When several files match, take the most specific one.
