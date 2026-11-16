# Degraded mode (the spec database could not be reached)

Read this when the researcher's brief comes back with `Status: degraded`, or
when Step 2 found the knowledge base connector missing from the session.

After a degraded brief, the researcher has already tried the direct corpus
tools, so do not retry the read tools here, and never call them from the main
thread.

Still deliver a consistent artifact instead of improvising:

1. Tell the user in plain language that the spec database couldn't be
   reached, so citations are pending verification. Put the brief's
   Technical details (the raw error) in a clearly-labeled technical details
   section, not in the main message.
2. Produce a **PENDING VERIFICATION** response shell. Unlike a normal
   response it restates the question, because it is never stamped or
   logged and the restatement is what makes it replayable:
   - The question and parsed attributes (Step 1 output)
   - The determination section marked
     `[PENDING VERIFICATION — spec database unavailable]`
   - Placeholder citation lines naming what must be verified (e.g.,
     "Spec section 26 05 00 — clause TBD") — never invented clause or
     code numbers
   - The brief's Queries run, copied into the technical details section,
     so the run can be replayed when the database is back
3. **Never call `commit_approved_rfi` with a PENDING VERIFICATION
   shell** — degraded-mode output must not enter the knowledge base.
   Offer, in a plain sentence, to try the lookup again.

If the researcher could not be spawned at all, Step 2 says to stop and tell
the user; do not research inline.
