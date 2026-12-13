------------------------- MODULE StatsKillPaths -------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"). StatsKill lets a session end before
   its first row: a login that failed. The engine's path test drives logins that succeed (the login's row is the
   session's next step), so the cfgs whose paths it follows run this module (StatsKillPaths.<cfg>): a session's
   connection ends only after its first row. The checked model stays StatsKill. *)
EXTENDS StatsKill

\* SLook of a session that published its login's row; tla2path names the step SLookP
SLookP(s) == SLook(s) /\ pub[s]

NextP ==
  \/ \E s \in S, f \in F : SNew(s, f)
  \/ \E s \in S : SPublish(s) \/ SReqA(s) \/ SReqB(s) \/ SLookP(s) \/ SCleanup(s) \/ SDrain(s) \/ SErase(s)
                  \/ SClose(s)
  \/ RBegin \/ RSlotB \/ REnd \/ \E s \in S : RRow(s)
  \/ KBegin \/ KShut \/ KEnd \/ \E s \in S : KPin(s)

SpecP == Init /\ [][NextP]_vars
=============================================================================
