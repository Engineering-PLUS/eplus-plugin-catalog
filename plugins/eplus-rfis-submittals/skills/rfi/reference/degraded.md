# Degraded mode (a lookup could not be performed)

Read this when the researcher's brief comes back with `Status: degraded` or
`Precedent: unavailable`, or when Step 2 found a connector missing from the
session.

After a degraded brief, the researcher has already tried the direct tools, so
do not retry them here, and never call the spec database read tools or
`search_responses` from the main thread.

## The spec database could not be reached

Still deliver a consistent artifact instead of improvising:

1. Tell the user in plain language that the spec database couldn't be
   reached, so citations are pending verification. Put the brief's
   Technical details (the raw error) in a clearly-labeled technical details
   section, not in the main message.
2. Produce a **PENDING VERIFICATION** response shell. Unlike a normal
   response it restates the question, because it is never stamped and the
   restatement is what makes it replayable:
   - The question and parsed attributes (Step 1 output)
   - The determination section marked
     `[PENDING VERIFICATION — spec database unavailable]`
   - Placeholder citation lines naming what must be verified (e.g.,
     "Spec section 26 05 00 — clause TBD") — never invented clause or
     code numbers
   - The brief's Queries run, copied into the technical details section,
     so the run can be replayed when the database is back
3. If the brief lists Past EPLUS responses, show them under the shell in the
   Precedent section, labelled as what EPLUS answered before. They do not
   fill in the determination: a past response is not the requirement.
4. Offer, in a plain sentence, to try the lookup again.

## The CA tracker could not be reached

The spec lookup still stands. Draft from the clauses as usual, and say in one
plain line that EPLUS's past responses could not be checked, so the answer has
not been compared with earlier ones. Do not write "no precedent found": that
is a different result. Put the raw error in the technical details section, and
offer to check again.

## Both failed

The PENDING VERIFICATION shell above, with a line that past responses could
not be checked either.

If the researcher could not be spawned at all, Step 2 says to stop and tell
the user; do not research inline.
