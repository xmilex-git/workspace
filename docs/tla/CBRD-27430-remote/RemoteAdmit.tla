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
     reqDba the utility request the session then sends is DBA-only on develop: its tool logs in as DBA
            (util_restart_as_dba), and CHECK_AUTHORIZATION of the request table comes on top (#712)
     reqFiles the utility request works on files its tool names by path (loaddb, unloaddb); such a request is
            for any user, and every other one is DBA-only, so reqDba is ~reqFiles. Since #693 it runs, and the
            tool opens the files on its own host (docs/tla/CBRD-27430-files)

   Policy (round 1 Q1, user 2026-12-08: develop's rule as it is):
     "develop"      with the password from anywhere; without it an admin tool that asks for DBA on the word of
                    its OS user goes in from this host or an HA node
     "password"     the login checks the password of every connection; only a log receiver goes by address
     "addr_and_pw"  from this host or an HA node only, and the password too

   Mutant: "none" | "trust_remote" | "copier_by_password" | "no_dba_group" | "no_request_auth"
           | "files_remote"   the server opens the files of a loaddb or unloaddb request by the tool's paths
           | "files_refused"  such a request is refused (the boundary of #682, before #693) *)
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
    \* @type: Bool;
    reqFiles,
    \* @type: Str;
    outcome,   \* "pending" | "session" | "ER_AU_INVALID_PASSWORD" | "ER_INACCESSIBLE_IP" | "ER_AU_DBA_ONLY"
    \* @type: Str;
    req,       \* "none" | "run" | "ER_AU_DBA_ONLY" | "not_supported"
    \* @type: Str;
    opens      \* who opens the files the request's tool names: "none" | "tool" | "server"

vars == <<ctype, addr, pw, trust, dba, wos, reqDba, reqFiles, outcome, req, opens>>

Outcomes == {"pending", "session", "ER_AU_INVALID_PASSWORD", "ER_INACCESSIBLE_IP", "ER_AU_DBA_ONLY"}

TypeOK ==
    /\ ctype \in {"csql", "admin", "copier"}
    /\ addr \in {"this", "ha", "other"}
    /\ pw \in BOOLEAN /\ trust \in BOOLEAN /\ dba \in BOOLEAN /\ wos \in BOOLEAN /\ reqDba \in BOOLEAN
    /\ outcome \in Outcomes
    /\ req \in {"none", "run", "ER_AU_DBA_ONLY", "not_supported"}
    /\ reqFiles \in BOOLEAN
    /\ opens \in {"none", "tool", "server"}
    /\ reqDba = ~reqFiles
    /\ (wos => ctype = "admin")
    /\ (trust => ctype = "admin" /\ dba)

Init ==
    /\ ctype \in {"csql", "admin", "copier"}
    /\ addr \in {"this", "ha", "other"}
    /\ pw \in BOOLEAN /\ trust \in BOOLEAN /\ dba \in BOOLEAN /\ wos \in BOOLEAN /\ reqDba \in BOOLEAN
    /\ (wos => ctype = "admin")
    /\ (trust => ctype = "admin" /\ dba)
    /\ reqFiles \in BOOLEAN
    /\ reqDba = ~reqFiles
    /\ outcome = "pending"
    /\ req = "none"
    /\ opens = "none"

Near == addr \in {"this", "ha"}
GroupOk == ~wos \/ dba \/ Mutant = "no_dba_group"

\* a log receiver: by address, a password does not stand in for it (boot_check_client_admission)
CopierVerdict ==
    IF Near THEN "session"
    ELSE IF Mutant = "copier_by_password" /\ pw THEN "session"
    ELSE "ER_INACCESSIBLE_IP"

\* a csql that is not an admin client: the password alone
CsqlVerdict == IF pw THEN "session" ELSE "ER_AU_INVALID_PASSWORD"

\* the login takes the tool's word for DBA without a password (decision 16's mark)
TrustTaken ==
    /\ trust
    /\ Policy = "develop"
    /\ Near \/ Mutant = "trust_remote"

\* an admin client: the login (password, or the mark where it is taken), then develop's admission
AdminVerdict ==
    IF Policy = "addr_and_pw" /\ ~Near THEN "ER_INACCESSIBLE_IP"
    ELSE IF ~(pw \/ TrustTaken) THEN "ER_AU_INVALID_PASSWORD"
    ELSE IF Near /\ Policy = "develop" THEN "session"
    ELSE IF GroupOk THEN "session"
    ELSE "ER_AU_DBA_ONLY"

Verdict ==
    IF ctype = "copier" THEN CopierVerdict
    ELSE IF ctype = "csql" THEN CsqlVerdict
    ELSE AdminVerdict

Decide ==
    /\ outcome = "pending"
    /\ outcome' = Verdict
    /\ UNCHANGED <<ctype, addr, pw, trust, dba, wos, reqDba, reqFiles, req, opens>>

\* the session sends a utility request (cas_csql.cpp CAS_CSQL_SUB_UTILITY)
Request ==
    /\ outcome = "session"
    /\ ctype = "admin"
    /\ req = "none"
    /\ req' = IF reqFiles /\ Mutant = "files_refused" THEN "not_supported"
              ELSE IF reqDba /\ ~dba /\ Mutant # "no_request_auth" THEN "ER_AU_DBA_ONLY"
              ELSE "run"
    /\ opens' = IF ~reqFiles \/ Mutant = "files_refused" THEN "none"
                ELSE IF Mutant = "files_remote" THEN "server"
                ELSE "tool"
    /\ UNCHANGED <<ctype, addr, pw, trust, dba, wos, reqDba, reqFiles, outcome>>

Next == Decide \/ Request
Spec == Init /\ [][Next]_vars

\* A1 (user 2026-12-08: develop's rule): without the password only a log receiver from an HA node, or an admin
\* tool that asks for DBA on the word of its OS user from this host or an HA node, becomes a session
NoPasswordOnlyNear ==
    outcome = "session" /\ ~pw => (ctype = "copier" /\ Near) \/ (ctype = "admin" /\ trust /\ Near)
\* A1 (the same decision, the other way): what develop takes on the address keeps going in
NearToolGoesIn == outcome # "pending" /\ ctype = "admin" /\ trust /\ Near => outcome = "session"
\* A2 (ADR 0083 decision 35; boot_check_client_admission: "only from this host or an HA node"): a log receiver
\* goes in from there without a password, and from nowhere else
CopierByAddress ==
    outcome # "pending" /\ ctype = "copier" =>
        IF Near THEN outcome = "session" ELSE outcome = "ER_INACCESSIBLE_IP"
\* A3 (develop: a client with the proof goes in from anywhere)
ProvenGoesIn == outcome # "pending" /\ ctype # "copier" /\ pw /\ (wos => dba) => outcome = "session"
\* A4 (develop: from elsewhere, lifting the standby's read-only state is for the DBA group)
StandbyWriteDbaOnly == outcome = "session" /\ wos /\ ~Near => dba
\* A5 (develop's tools log in as DBA, all but loaddb and unloaddb; CHECK_AUTHORIZATION on top): a DBA-only utility
\* request runs for the DBA group alone
DbaOnlyRequest == req = "run" /\ reqDba => dba
\* A7: every session here came by cub_master, whatever its address: the server opens no file a tool names for
\* it (the local socket alone vouches for the OS user who names the path)
NoToolFilesRemote == opens # "server"
\* A8 (#693, develop: loaddb and unloaddb of another host run for any user, with the files of the tool's host)
FilesRunRemote == req # "none" /\ reqFiles => req = "run" /\ opens = "tool"
\* A6: the errors are develop's
SameErrors ==
    /\ (outcome = "ER_AU_INVALID_PASSWORD" => ctype # "copier" /\ ~pw)
    /\ (outcome = "ER_INACCESSIBLE_IP" => ctype = "copier" /\ ~Near)
    /\ (outcome = "ER_AU_DBA_ONLY" => wos /\ ~dba /\ pw /\ ~Near)

IndInv ==
    /\ TypeOK
    /\ NoPasswordOnlyNear
    /\ NearToolGoesIn
    /\ CopierByAddress
    /\ ProvenGoesIn
    /\ StandbyWriteDbaOnly
    /\ DbaOnlyRequest
    /\ NoToolFilesRemote
    /\ FilesRunRemote
    /\ SameErrors
    /\ (req # "none" => outcome = "session" /\ ctype = "admin")
    /\ (req = "none" => opens = "none")

\* witnesses
NotCopierIn == ~(outcome = "session" /\ ctype = "copier" /\ ~pw)
NotToolFromOther == ~(req = "run" /\ addr = "other")
NotNearWithoutPassword == ~(outcome = "session" /\ ctype = "admin" /\ ~pw)
NotRequestRefused == req # "ER_AU_DBA_ONLY"
NotFilesByTool == opens # "tool"

CInit == Policy = "develop" /\ Mutant = "none"
================================================================================
