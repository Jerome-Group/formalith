----------------------------- MODULE GuardedSave -----------------------------
EXTENDS Naturals
CONSTANT Fault
VARIABLES phase, heads, expected, arrived, writes
vars == <<phase, heads, expected, arrived, writes>>

Init == /\ phase = "Editing"
        /\ heads = {"base"}
        /\ expected = {}
        /\ arrived = FALSE
        /\ writes = 0

Prepare == /\ phase = "Editing"
           /\ expected' = heads
           /\ phase' = "Prepared"
           /\ UNCHANGED <<heads, arrived, writes>>

OtherCopy == /\ ~arrived
             /\ heads' = (heads \ {"base"}) \cup {"peer"}
             /\ arrived' = TRUE
             /\ UNCHANGED <<phase, expected, writes>>

Cancel == /\ phase = "Prepared"
          /\ phase' = "Cancelled"
          /\ UNCHANGED <<heads, expected, arrived, writes>>

Save == /\ phase = "Prepared"
        /\ (expected = heads \/ Fault = "SkipBase")
        /\ heads' = {"local"}
        /\ writes' = writes + 1
        /\ phase' = "Recorded"
        /\ UNCHANGED <<expected, arrived>>

Stale == /\ phase = "Prepared" /\ expected # heads
         /\ phase' = "Stale"
         /\ UNCHANGED <<heads, expected, arrived, writes>>

Refresh == /\ phase = "Stale"
           /\ phase' = "Editing"
           /\ UNCHANGED <<heads, expected, arrived, writes>>

Retry == /\ phase = "Recorded"
         /\ phase' = "Replayed"
         /\ writes' = IF Fault = "RepeatWrite" THEN writes + 1 ELSE writes
         /\ UNCHANGED <<heads, expected, arrived>>

DifferentPayload == /\ phase = "Recorded"
                    /\ phase' = "Refused"
                    /\ UNCHANGED <<heads, expected, arrived, writes>>

Done == /\ phase \in {"Cancelled", "Replayed", "Refused"}
        /\ UNCHANGED vars

Next == Prepare \/ OtherCopy \/ Cancel \/ Save \/ Stale \/ Refresh \/ Retry \/ DifferentPayload \/ Done

NoLostWork == arrived => ("peer" \in heads \/ ("peer" \in expected /\ writes > 0))
SingleReceipt == writes <= 1
=============================================================================
