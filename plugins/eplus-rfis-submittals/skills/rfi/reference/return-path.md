# Logging a finalized RFI response (return path)

Read this when the user brings back a response that was edited and issued
outside the chat and asks to log, commit or save it.

Users routinely take the draft, edit it in Word or email, issue it, and come
back later, often in a brand-new chat, just to log the final version. When a
user provides a finalized or issued RFI response (pasted text or an attached
document) and asks to log, commit, or save it:

1. Skip Steps 2–3. Do not run the researcher and do not rewrite the issued
   content. The user's final wording is authoritative; commit it
   **verbatim** (converted to clean markdown if it arrives as a document).
   When the issued document states the question, put it above the response
   as the same one-line `Question:` header Step 4 adds, so both record
   shapes match; otherwise add nothing.
2. Find the project code and RFI number exactly as Step 1 of the skill
   defines them (short project code, uppercase, no spaces; the number as
   printed, leading zeros kept, no `RFI-` or `#` prefix), and the metadata
   as Step 4's "What to send" defines it. Take them from the issued document
   first; ask only for what neither the document nor the user gives. Never
   invent an RFI number.
3. Call `commit_approved_rfi(...)` with `project_id` = the project code and
   the same `rfi_id` string Step 4 would build (`<project code>-<number>`),
   so the issued text replaces any version logged from the chat, and
   `source: "issued response"` in the metadata. If it fails, follow Step 4's
   failure rule.
4. Tell the user in one line: "RFI 1514 logged for EPLUS internal model
   alignment."

Asking for the keys here is fine: the user asked to log, so logging is the
task. Outside this path, never ask about logging.
