------------------------------ MODULE RemoteAdmit ------------------------------
(* Map ticket #682: which connection handed over by cub_master becomes a fold session, and which utility request
   it may run. A decision table over every input class; MAP.md has the claims.

   Inputs (chosen in Init, every combination):
     ctype  "csql"   a csql that is not an admin client (the password proof alone decides on develop)
            "admin"  a thin command tool or an admin csql (BOOT_ADMIN_CLIENT_TYPE)
            "copier" the log receiver of an HA peer (DB_CLIENT_TYPE_LOG_COPIER)
     addr   "this" | "ha" | "other": where the TCP connection comes from (css_peer_is_this_host,
            css_is_ha_node_address)
     pw     the password the connection carries is the declared user's (an empty one for a user without one is)
     trust  the connect header says "DBA without a password, on the word of my OS user" (decision 16)
     dba    the declared user is DBA or in the DBA group
     wos    the client type writes on a standby (BOOT_WRITE_ON_STANDY_CLIENT_TYPE)
     reqDba the utility request the session then sends is DBA-only on develop (CHECK_AUTHORIZATION)

   Policy (the open decision of round 1):
     "password"     the login checks the password of every connection; only a log receiver goes by address
     "develop"      develop's rule as it is: with the password from anywhere, without it from this host or an HA node
     "addr_and_pw"  from this host or an HA node only, and the password too

   Mutant: "none" | "trust_remote" | "copier_by_password" | "no_dba_group" | "no_request_auth" *)
EXTENDS Naturals

CONSTANTS
    \* @type: Str;
    Policy,
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str;
    ctype,
    \* @type: Str;
    addr,
    \* @type: Bool;
    pw,
    \* @type: Bool;
    trust,
    \* @type: Bool;
    dba,
    \* @type: Bool;
    wos,
    \* @type: Bool;
    reqDba,
    \* @type: Str;
    outcome,   \* "pending" | "session" | "ER_AU_INVALID_PASSWORD" | "ER_INACCESSIBLE_IP" | "ER_AU_DBA_ONLY"
    \* @type: Str;
    req        \* "none" | "run" | "ER_AU_DBA_ONLY"

vars == <<ctype, addr, pw, trust, dba, wos, reqDba, outcome, req>>

Outcomes == {"pending", "session", "ER_AU_INVALID_PASSWORD", "ER_INACCESSIBLE_IP", "ER_AU_DBA_ONLY"}

TypeOK ==
    /\ ctype \in {"csql", "admin", "copier"}
    /\ addr \in {"this", "ha", "other"}
    /\ pw \in BOOLEAN /\ trust \in BOOLEAN /\ dba \in BOOLEAN /\ wos \in BOOLEAN /\ reqDba \in BOOLEAN
    /\ outcome \in Outcomes
    /\ req \in {"none", "run", "ER_AU_DBA_ONLY"}
    /\ (wos => ctype = "admin")
    /\ (trust => ctype = "admin")

Init ==
    /\ ctype \in {"csql", "admin", "copier"}
    /\ addr \in {"this", "ha", "other"}
    /\ pw \in BOOLEAN /\ trust \in BOOLEAN /\ dba \in BOOLEAN /\ wos \in BOOLEAN /\ reqDba \in BOOLEAN
    /\ (wos => ctype = "admin")
    /\ (trust => ctype = "admin")
    /\ outcome = "pending"
    /\ req = "none"

Near == addr \in {"this", "ha"}
\* the password counts as checked
PwOk == pw \/ (Mutant = "trust_remote" /\ trust)
GroupOk == ~wos \/ dba \/ Mutant = "no_dba_group"

\* a log receiver: by address, a password does not stand in for it (boot_check_client_admission)
CopierVerdict ==
    IF addr = "ha" THEN "session"
    ELSE IF Mutant = "copier_by_password" /\ pw THEN "session"
    ELSE "ER_INACCESSIBLE_IP"

ByPassword ==
    IF ~PwOk THEN "ER_AU_INVALID_PASSWORD"
    ELSE IF ~GroupOk THEN "ER_AU_DBA_ONLY"
    ELSE "session"

Verdict ==
    IF ctype = "copier" THEN CopierVerdict
    ELSE IF ctype = "csql" THEN ByPassword
    ELSE IF Policy = "password" THEN ByPassword
    ELSE IF Policy = "develop" THEN
        IF pw /\ GroupOk THEN "session"
        ELSE IF Near THEN "session"
        ELSE IF pw THEN "ER_AU_DBA_ONLY"
        ELSE "ER_AU_INVALID_PASSWORD"
    ELSE \* "addr_and_pw"
        IF ~Near THEN "ER_INACCESSIBLE_IP" ELSE ByPassword

Decide ==
    /\ outcome = "pending"
    /\ outcome' = Verdict
    /\ UNCHANGED <<ctype, addr, pw, trust, dba, wos, reqDba, req>>

\* the session sends a utility request (cas_csql.cpp CAS_CSQL_SUB_UTILITY)
Request ==
    /\ outcome = "session"
    /\ ctype = "admin"
    /\ req = "none"
    /\ req' = IF reqDba /\ ~dba /\ Mutant # "no_request_auth" THEN "ER_AU_DBA_ONLY" ELSE "run"
    /\ UNCHANGED <<ctype, addr, pw, trust, dba, wos, reqDba, outcome>>

Next == Decide \/ Request
Spec == Init /\ [][Next]_vars

\* A1 (locked: the login goes through the password check; the local OS-user trust does not apply)
PasswordAlways == outcome = "session" /\ ctype # "copier" => pw
\* A2 (ADR 0083 decision 35): a log receiver goes in from an HA node without a password, and from nowhere else
CopierByAddress ==
    outcome # "pending" /\ ctype = "copier" =>
        IF addr = "ha" THEN outcome = "session" ELSE outcome = "ER_INACCESSIBLE_IP"
\* A3 (develop: a client with the proof goes in from anywhere)
ProvenGoesIn == outcome # "pending" /\ ctype # "copier" /\ pw /\ (wos => dba) => outcome = "session"
\* A4 (develop: lifting the standby's read-only state is for the DBA group)
StandbyWriteDbaOnly == outcome = "session" /\ wos => dba
\* A5 (develop CHECK_AUTHORIZATION): a DBA-only utility request runs for the DBA group alone
DbaOnlyRequest == req = "run" /\ reqDba => dba
\* A6: the errors are develop's
SameErrors ==
    /\ (outcome = "ER_AU_INVALID_PASSWORD" => ctype # "copier" /\ ~pw)
    /\ (outcome = "ER_INACCESSIBLE_IP" => ctype = "copier" /\ addr # "ha")
    /\ (outcome = "ER_AU_DBA_ONLY" => wos /\ ~dba /\ pw)

IndInv ==
    /\ TypeOK
    /\ PasswordAlways
    /\ CopierByAddress
    /\ ProvenGoesIn
    /\ StandbyWriteDbaOnly
    /\ DbaOnlyRequest
    /\ SameErrors
    /\ (req # "none" => outcome = "session" /\ ctype = "admin")

\* witnesses
NotCopierIn == ~(outcome = "session" /\ ctype = "copier" /\ ~pw)
NotToolFromOther == ~(req = "run" /\ addr = "other")
NotRequestRefused == req # "ER_AU_DBA_ONLY"

CInit == Policy = "password" /\ Mutant = "none"
================================================================================
