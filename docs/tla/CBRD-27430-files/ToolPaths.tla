------------------------------- MODULE ToolPaths -------------------------------
(* Map ticket #693, round 1 Q5: which file operation a tool does when the server asks for it. The tool does not
   open a path on the server's word: it does an operation only on a file its own command line names. A decision
   table over every input class; MAP.md has the claims.

   Inputs (chosen in Init, every combination):
     util  "loaddb" | "unloaddb"
     op    "read"    open for reading, read, an access check
           "write"   create, truncate, write
           "remove"
     cls   what the path the server names is to this tool:
           "input"   a file the command line names for reading (loaddb: the schema, index, trigger, object,
                     error control and ignored class files, the list of schema files; unloaddb: the class list)
           "listed"  loaddb: a file the list of schema files names (the tool reads the list itself)
           "config"  unloaddb: unloaddb.cfg of the tool's directory
           "output"  unloaddb: a name that begins with the output prefix, in the output directory
           "hash"    unloaddb: the path --hash-file names. The hash file itself is the server's own temporary
                     file for a remote session (Q6, user 2026-12-08); the tool only creates and removes the
                     name, so that a path it cannot create fails as on develop
           "other"   anything else on the tool's host

   Mutant: "none"
           | "trust_server"   the tool does whatever operation the server names
           | "write_inputs"   a file named for reading may be written or removed
           | "refuse_listed"  loaddb's tool refuses the files its list of schema files names
           | "hash_on_tool"   the hash file's pages are read back from the tool's host *)
EXTENDS Naturals

CONSTANTS
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str;
    util,
    \* @type: Str;
    op,
    \* @type: Str;
    cls,
    \* @type: Str;
    verdict    \* "pending" | "done" | "refused"

\* @type: <<Str, Str, Str, Str>>;
vars == <<util, op, cls, verdict>>

\* what a command line of the utility can name
ClsOf(u) == IF u = "loaddb" THEN {"input", "listed", "other"} ELSE {"input", "config", "output", "hash", "other"}

TypeOK ==
    /\ util \in {"loaddb", "unloaddb"}
    /\ op \in {"read", "write", "remove"}
    /\ cls \in ClsOf(util)
    /\ verdict \in {"pending", "done", "refused"}

Init ==
    /\ util \in {"loaddb", "unloaddb"}
    /\ op \in {"read", "write", "remove"}
    /\ cls \in {"input", "listed", "config", "output", "hash", "other"}
    /\ cls \in ClsOf(util)
    /\ verdict = "pending"

Readable == cls \in {"input", "listed", "config"}

Allowed ==
    IF Mutant = "trust_server" THEN TRUE
    ELSE IF cls = "other" THEN FALSE
    ELSE IF cls = "listed" /\ Mutant = "refuse_listed" THEN FALSE
    ELSE IF cls = "hash" THEN op # "read" \/ Mutant = "hash_on_tool"
    ELSE IF op = "read" THEN TRUE
    ELSE cls = "output" \/ Mutant = "write_inputs"

Decide ==
    /\ verdict = "pending"
    /\ verdict' = IF Allowed THEN "done" ELSE "refused"
    /\ UNCHANGED <<util, op, cls>>

Next == Decide
Spec == Init /\ [][Next]_vars

\* C9: the tool does an operation only on a file its own command line names
OnlyOwnFiles == verdict = "done" => cls # "other"
\* C10: a file named for reading is never written or removed
InputsNotWritten == verdict = "done" /\ op # "read" => cls \in {"output", "hash"}
\* C11: every file develop's utility works on is served
OwnFilesServed == verdict = "refused" => (cls = "other" \/ (op # "read" /\ Readable) \/ (op = "read" /\ cls = "hash"))
\* C12 (Q6): the hash file's contents never travel: the tool creates and removes the name it was given, no more
HashNotOnTool == verdict = "done" /\ cls = "hash" => op # "read"

IndInv ==
  /\ TypeOK
  /\ OnlyOwnFiles
  /\ InputsNotWritten
  /\ OwnFilesServed
  /\ HashNotOnTool

\* witnesses
NotRefused == verdict # "refused"
NotOutputWritten == ~(verdict = "done" /\ op = "write")
NotListedRead == ~(verdict = "done" /\ cls = "listed")
NotHashChecked == ~(verdict = "done" /\ cls = "hash" /\ op = "write")

CInit == Mutant = "none"
================================================================================
