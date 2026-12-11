# Run order: building a punch report

The order of a run, from finding the inputs to applying the answers. SKILL.md
and the other `reference/` files are the authority on each step; read only the
reference a step names. "What the user typed" is the text after `/punch-report`,
or the folder or project the user named when asking for the report: a folder
name, a PlanGrid project name, or nothing.

## The rule: build first, ask last

Users start this and walk away. Field results 2026-09-09 to 2026-09-23: runs
that asked before building sat on an unanswered question for 12 to 47 minutes
and some never produced a draft; one opened the folder picker with no
explanation and the user cancelled it. So:

- **No question, folder picker or confirmation before the draft exists.** Not
  `AskUserQuestion`, not `request_cowork_directory`, not a question in prose
  that waits for a reply. Every decision below has a default; take it. The
  one exception is **No match** in section 1.
- **Anything unknown goes on the draft, visibly.** A missing cover fact
  renders as a red `[MISSING: ...]` marker; everything else the draft still
  needs lands in the finish list with the one command that supplies it.
- **Questions come once, at the end**, after the draft is built and before it
  is delivered, together with the finish list (section 7). The answers are
  applied, then the report is delivered **once** (section 8). A user who never
  answers still has a complete draft in the session's working folder.
- **Nothing reaches the project folder until the run is done.** One delivery
  per run, after the answers: field result 2026-10-06, a run delivered v0.1,
  then v0.2 for the cover answers a few minutes later, and the user's folder
  held two versions and two broken zips from one request.
- **Every command finishes inside one call.** The shell tool stops a call at
  its timeout (177 s by default) and stops anything the call left running in
  the background when it returns, `nohup` and `setsid` included. So pass
  `timeout_ms: 600000` on the install and smoke test, the data pass, the
  render, `update_report.py` and `package.py`, never background a step, and
  never test for a running script with `pgrep -f <name>`: it matches the shell that is asking. Field result
  2026-10-06: a backgrounded delivery was killed mid-write, `pgrep -f` reported
  it still running, and a second packager was started on top of it.
- **Facts come from records, never from memory.** Client, address, EP number,
  inspector, scope decisions and the version come from the project folder's
  `client-profile.json`, PlanGrid, the user, or the project folder's own
  deliveries. Do not open memory files for any of them, and never label a
  memory fact as "the earlier report record". Field result 2026-09-23: a run
  filled the whole cover from a memory note, so the test could not tell the
  plugin's behaviour from the note's.

## 1. Find the inputs: one command

```bash
S="$HOME/mnt/.local-plugins/marketplaces/eplus-claude-plugins/plugins/eplus-punch-reports/skills/punch-report"
python3 "$S/scripts/locate_inputs.py" "<what the user typed>"
```

`$HOME` is this session's own folder, `/sessions/<session>`. Do not look the
name up with `ls /sessions`: it lists every session on the machine.
Set `S` again in every later call that uses `"$S"`; a new shell call does not
keep it.
It reports the **project folder** (the connected folder whose name matches
the argument, else the only one connected), where to **deliver**, the **next
version** (from that folder's own `-DRAFT-vN.N` files), and the inputs it
found: a pull folder (`tasks.json`), Task Report PDFs, `client-profile.json`,
an earlier package.

- **Project folder NONE:** carry on. Build and deliver into the session
  outputs folder it names. Section 7 asks for the folder; nothing before it.
- **An earlier package in the project folder** (`*-Punch-Report-*.zip`) **and
  a request about that report** (change, finish, answer, re-issue): this is a
  revision. Go to `reference/revising.md`; it starts from that package and
  changes only what changed.
- **An earlier package, and a request for a new walk** (another visit, date or
  set of pins): a fresh run, not a revision. Build a fresh workspace, never
  `--from-package`; `prefill_config.py --project-folder` still reads the client
  profile from that package. The earlier walk's Task Report PDF does not hold
  the new pins, so treat this run as having none. Deliver as
  usual, without `--keep-previous`: the packager sees that the earlier report
  covers other pins, prints a `kept` line and leaves it. Say in
  the final message that the new report took the next version number and the
  earlier walk's report was left as it is.
- **The route** is the line `locate_inputs.py` prints; follow it.
- **No connector, a Task Report PDF on disk:** the `plangrid` tools are not
  loaded, the sign-in fails or the calls error. Build from the PDF
  (`reference/build-data.md`, Step 0a): it holds every task, photo, the
  project name and the address. No question, no "relaunch the app", no
  "ask Victor to add the connector" before the draft. Field result
  2026-10-22: a run did exactly that with the PDF already in the folder.
- **No PlanGrid at all, photos and notes:** `reference/notes-report.md`.
- **The pull:** a pull folder on disk is copied into the workspace (section
  2). Otherwise use the `plangrid` MCP: `list_projects` (page with `offset` if
  `more > 0`), take the project whose name matches the argument or the project
  folder's name. When the user typed nothing and nothing matches, take the most
  recently updated project, and say which one you took in the finish list and
  the final message. Then `get_tasks` (which also carries `coverage.project`
  with PlanGrid's site address and `custom_id`) and one `list_sheets`;
  `scripts/pull_mcp.sh` fetches their packets (`reference/build-data.md`, Step
  0b). Never retype a result into a file. **Pull the scope, not the project:**
  when the user names a visit, a walk date, an engineer or a range, the second
  `get_tasks` call carries `numbers=[...]` (or `since`), so the photos, the Task
  Report and the package hold that walk only (Step 0b). Field result 2026-10-06:
  a 36-item visit pulled all 94 tasks and 163 photos and the data pass timed out.
- **No match: the one question before a draft.** The user named a project,
  `list_projects` finds nothing for it (search again with
  `active_only: false`), and there is no pull or Task Report PDF on disk.
  Never substitute an unrelated project: field result 2026-09-24, "htx2"
  matched nothing and the most recent project would have put a Project Miner
  report in the htx2 folder. Ask one `AskUserQuestion`: **an empty report**
  (the cover plus three blank item pages to fill in by hand, two Word files),
  up to two PlanGrid projects whose names come closest, or **I'll add the
  inputs** (a pull, a Task Report PDF, or photos and notes in the folder, then
  tell you). **No connector and nothing on disk** (the `plangrid` tools are not
  loaded, the sign-in fails or every call errors, and there is no pull, Task
  Report PDF, photos or notes) gets the same one question: say in one sentence
  that PlanGrid cannot be reached, leave out the project options, which cannot
  be listed, and word the last one **I'll add the inputs or reconnect
  PlanGrid**. A project picked from the options is a normal run. An empty
  report is built and delivered like this, and nothing else from sections 3
  to 6 applies. **A user who asks for a blank or empty report in so many
  words** gets the same, with no question: the item pages carry Location and
  Date Recorded and no sheet-clip column.

  ```bash
  bash "$S/scripts/init_workspace.sh" <workspace>
  cd <workspace>/_pipeline && bash scripts/install_deps.sh
  python3 scripts/blank_template.py --pages 3
  python3 scripts/prefill_config.py --project-name "<what the user typed>" --version <next version> \
      [--project-folder <project folder>]
  RENDER_ONLY=1 bash scripts/run_pipeline.sh
  python3 scripts/package.py <workspace> "<deliver to>" --template-only
  ```

  `--template-only` delivers the body and the cover and nothing else: no
  package, no review sheet, no client profile, no paperwork. The final
  message names the two files, says the item pages are blank for the
  engineer to fill in (more pages: `--pages N`), and lists the cover fields
  marked `[MISSING]`; no finish-list questions.
- **No Task Report PDF** (none attached, none found): **read
  `reference/task-report-export.md` now**, right after `list_projects`, and
  export one from PlanGrid in the built-in browser. The
  clips are wanted unless the user says "no clips" in so many words; naming
  the sources to draft from ("only pics and notes") is not that. Open
  PlanGrid and check the sign-in as soon as `list_projects` gives the uid;
  start the export, **filtered to the scope**, right after the data pass; it
  generates while the items are drafted and is collected before the render.
  It never holds the run up: if the user is signed out, tell them (a task in
  the task list and the first sentence of the next status line) and carry
  on; if the export has not arrived by the render, build without pin clips
  and it is a finish-list entry, not a question. **Never render while an export is pending:** collect it first
  (field result 2026-10-06: a run opened PlanGrid only after rendering and had
  to render a second time for the clips).

## 2. Build the workspace

```bash
bash "$S/scripts/init_workspace.sh" <workspace>
cd <workspace>/_pipeline && bash scripts/install_deps.sh && bash scripts/smoke_test.sh
```

`<workspace>` is in the session outputs folder, named after the report
(`$HOME/mnt/outputs/<project>-punch-<walkdate>/`). The stamper
lays out the template, copies the plugin's scripts, makes the tree writable,
and exits non-zero naming anything missing. **Do not write your own `cp`
lines for this, and do not let a worker.** Then copy the inputs in once,
beside `_pipeline/`: the pull folder (or the MCP route writes
`plangrid_mcp/` and `plangrid_pull/`), the Task Report PDF if there is one.
The project folder stays read-only until delivery.

`${CLAUDE_PLUGIN_ROOT}` is the host-side path of the same folder (Read and
Grep use it); it does not exist inside the sandbox, so do not `find /` for it.
Workers never edit the scripts. If the run cannot deliver without a code
change, the main thread makes the smallest edit in place in the workspace copy
(never a `_v2` copy), records it in `LESSONS-LEARNED.md`, and files it with
`report_issue` before delivering; a later run starts from the plugin's scripts
and will not have it.

## 3. Data, then the cover from records

```bash
bash scripts/run_pipeline.sh            # scope rules in front (below); consolidate, photos, sheet clips; stops before drafting
python3 scripts/prefill_config.py --project-name "<PlanGrid project name>" --version <next version> \
    [--project-folder <project folder>] [--building "<only if a source on record states it>"]
```

**Scope rules go in front of the data pass**, only the ones in force: the
user's own words, and the `drop_phrases` list in the client profile (the
project folder's, or the one in the newest package there:
`unzip -p "<package>.zip" client-profile.json`), which the pipeline does not
read by itself. Write them into the workspace `CLAUDE.md`, "This report's
values".

```bash
SCOPE=11-30 TITLE="Visit 2" CREATED_AFTER=2026-08-31 DROP_PHRASES="Observation only for record; <another>" \
    bash scripts/run_pipeline.sh
```

`prefill_config.py` fills `report.config.json` from `client-profile.json`
(the project folder's copy, or the one inside the newest package there), the
PlanGrid project name, the Task Report header, the pin dates and the pin
authors, sets the issuance date to TBD and the file name from the version,
and records each value's source in `fact_sources`. The EPLUS project name
`<CLIENT> - <BUILDING> - <EP no>` (`STACK - POR03C - 27073`) gives the
client, the building and the EP number, and the Task Report header gives the
site address: **never ask for a fact these records state** (field result
2026-10-22: a run asked for the client, building and EP number, all in the
header). Whatever no record states stays empty and shows as
`[MISSING: ...]`. Do not fill those from memory or from inference; the
finish list asks for them.

**Facts the user put in the request are a record too.** Apply them right after
the prefill, in one call, and never ask for them again in section 7:

```bash
python3 scripts/update_report.py --set client_display_name="Stack" --set inspector="Jim McGlynn" \
    --set issuance_date=TBD --no-render
```

Only what the request states plainly: a client, building or area, EP number,
address, inspector, or an issuance date ("Date TBD" means leave it TBD and do
not ask). **A bare company name in the request is the client** ("..., Stack,
Date TBD" means client Stack); "by <name> as the field engineer" is the
inspector. Field results 2026-10-06: three runs on "Stack, Date TBD" asked
for the client again or asked what "Stack" meant, and one asked for the
issuance date.

## 4. The decisions, already made

These used to be intake questions. They are defaults now, each reversible
later with one command (sections 8 and 9):

| Decision | Default in the draft | Changed later with `update_report.py` |
|---|---|---|
| Pins PlanGrid deleted or archived | left out, listed in the finish list | `--deleted-pins keep` |
| Near-miss record-only notes | kept, listed | `--drop N` |
| A pull spanning two walk dates | one list, every item carries its pin date | `--set visit_sections=by_date` |
| Issuance date | TBD | `--set issuance_date=YYYY-MM-DD` |
| Client, address, EP number, building, inspector | from the profile, the PlanGrid project name and the Task Report header, else `[MISSING]` | `--set <key>=...` |
| Cover | EPLUS's own coversheet filled in (`stack.docx` for STACK, `default.docx` otherwise), a separate `-Cover.docx`; body page 1 blank for it | `--set cover_template=<name>`; the user's own cover: `--set cover_mode=supplied` (SKILL.md, "The reviewer's own cover") |
| No PlanGrid connector | built from the Task Report PDF on disk | none needed; a re-run with the connector gets full-size photos |
| Wording | every item drafted in field-report voice; inferred items flagged with confidence and an Editor's Note | `--item N --description "..."` |
| No Task Report PDF | exported from PlanGrid in the browser; if it does not arrive, no pin clips | `--task-report "<pdf>"` |
| Items without photos | an empty paste grid | `--item N --photo-mode none` |
| Where it goes | the project folder, else the session outputs folder | `--deliver <folder>` |

## 5. Draft, check precedent, render

Draft every item (`reference/drafting.md`; hand it to a worker with
`reference/worker-brief.md` pasted verbatim), check precedent. If a PlanGrid
Task Report export is pending (or the user was signed out), collect it now,
before the render (`reference/task-report-export.md`, step 5), so the first
render carries the clips. Then:

```bash
RENDER_ONLY=1 bash scripts/run_pipeline.sh
```

It builds the master, renders, verifies, writes the run record and the review
sheet, and prints the **finish list** (also in `build/finish.json` and at the
top of `ISSUES-LIST.md`). Then look at three preview pages: the cover, one item
with photos, one without (`scripts/render_preview.py`). Nothing more. With the
user's own cover (`cover_mode` not `template`) there is no cover page to look at.

**A worker's Open questions do not go to the user mid-run.** The main thread
settles each one from house policy (SKILL.md) and the defaults above, writes
the question and the choice made into `ISSUES-LIST.md`, and carries on. Only a
question with no default and no safe choice stops that one item: it ships as
`undetermined` with an Editor's Note, and the question joins the finish list.

## 6. Paperwork

`run_record.py` fills the identity fields. Write what only a person can:
`ISSUES-LIST.md` (the reviewer's open questions, blocking first, below the
generated finish list), the scope paragraph and precedent pass in
`PROCESS-LOG.md`, the **"Scope decision, read this first" section of
`_pipeline/CLAUDE.md`** (how many items the pull held, which this report
covers, what was excluded and on whose direction), `LESSONS-LEARNED.md`
("nothing broke" is fine), `handoff/HANDOFF.md`, and the README scope
paragraph. `package.py` refuses to deliver while any still carries template
text; field results 2026-10-06: the CLAUDE.md scope section and the
PROCESS-LOG precedent bullets were missed and deliveries were refused. The
render prints **PAPERWORK TO WRITE** with every section still in template
form (also `build/finish.json` `paperwork`): write them all before section 7,
replacing each template line whole rather than appending to it. Nothing is
delivered yet.

## 7. The draft, the finish list, then the questions

In this order, short:

1. **What was built.** The body `.docx` and its `-Cover.docx` (none with the
   user's own cover), as links
   **in the workspace** (`_pipeline/build/`), and one line:
   it goes to `<project folder>` (or, with none connected, stays in the
   session's working folder) once the questions below are answered.
2. **The finish list**, from the pipeline's output, the blocking entries
   first: missing cover facts, issuance date, pin clips, delivery folder.
   Then the review points in one or two lines.
3. **One `AskUserQuestion`**, at most four questions, for the blocking gaps
   a person can answer on the spot (identity block, issuance date, the
   project folder to deliver to, deleted pins), leaving out anything the
   request already settled (section 3) and anything a record already states
   (the finish list names only what is missing or a guess). Every question offers
   "Leave it for the reviewer" (the `[MISSING]`/TBD stays), so every question
   has at least two options; a question with one option is rejected and never
   shown (field result 2026-10-06). Say that the report is delivered as soon
   as they answer, whatever the answers.

**With no folder connected**, a typed folder name delivers nothing: offer
"Connect the project folder now". On that answer say "I'll open the folder
picker; choose the project folder and the report goes there", then call
`request_cowork_directory` (the draft exists, so the rule at the top no longer
holds it back) and deliver with the answers in one call, which also records the
folder: `python3 scripts/update_report.py --set ... --deliver "<folder name>"`.

## 8. Apply the answers, then deliver once

All the answers in **one** `update_report.py` call, from `_pipeline/`, with
no `--deliver`: it edits the config or the drafts, re-renders (seconds, no
worker), verifies and logs the change in `PROCESS-LOG.md`. Skip it when every
answer was "leave it". Then the one delivery, with `timeout_ms: 600000`:

```bash
python3 scripts/update_report.py --set client_display_name="ServerFarm CTX2" --set ep_project_no=27625 \
    --set issuance_date=2026-09-30
python3 scripts/package.py <workspace> "<deliver to>"
```

The one write to the project folder in the run, and it lands as v0.1 with the
answers in it. The package is built and checked in the workspace and copied
over only when complete, so a cut-short delivery never leaves a broken file
in the folder; just run the same command again (a file ending in `.part` is an
unfinished copy, which the next delivery replaces). It also refuses when something
changed after the last render, or when the last render or `update_report.py` call
stopped with an error: repeat that call if its changes are missing, run
`RENDER_ONLY=1 bash scripts/run_pipeline.sh`, then deliver again. It never overwrites. **The
folder keeps only the current version and the inputs**: earlier versions of
the report already there (body, cover, review sheet) are written into the new
package under `previous-versions/`, with the versions the earlier package still
held; the earlier package is replaced (never put inside the new one), and both
leave the folder only after the new zip is verified. Three lines the packager can
print are for the user, so pass them on in the final message:

- `kept : ...`: an earlier report stays where it is, next to the new one, because
  it is another walk's, or because the packager cannot tell it apart or cannot
  open it. Pass on the reason the line gives.
- `WARNING : ... was edited after it was delivered`: read the whole line. It says
  what is missing from this version and what to do about it. Tell the user exactly
  that, name the file (it is kept inside the new package), and import it only when
  the line asks for it (`reference/revising.md`, "A reviewed .docx comes back").
  Points it calls left open are not in this version. A line that starts with `note`
  needs no action.
- `WARNING : nobody can tell whether ... was edited`, or `its photos could not be
  compared`: name the file, say it is kept in the new package under
  `previous-versions/`, and ask the user whether somebody edited it.

If the app
has not allowed deletes in that folder yet, the packager prints `CLEANUP
PENDING` and three steps. **Step 1: post the message it prints, as written,
before asking for anything.** It names every file that will be deleted, says
they are the previous version, that identical copies are inside the new
package, that nothing else in the folder is touched, and that declining just
leaves them there. The app's permission prompt names one file and gives no
reason, so without this message people cannot tell what they are approving
(field result 2026-09-23: "I'll tidy them out of the folder" was all the user
got). Never shorten it to a summary and never ask before posting it. Step 2:
call `allow_cowork_file_delete` (ToolSearch
`select:mcp__cowork__allow_cowork_file_delete`; if that name is not found,
ToolSearch `file delete`) once with the path it names (one approval
covers the folder). Step 3: if allowed, run
`python3 scripts/package.py --prune "<folder>"`. Read the whole packager
output, never a `tail` of it, so the message is not cut. That is the only delete in a
run, and it removes only the earlier version: its report files have copies in
the new package, and its package is replaced by the new one. The Task Report
PDF and `client-profile.json` always stay.

**The delivery message** closes the run: the report and its cover as links
**in the folder they were delivered to**, and one line that the package
beside them holds the working files and the review sheet (if that is the session outputs folder, say
so first: connecting a project folder and `update_report.py --deliver
"<folder>"` moves it), what is still `[MISSING]` or TBD, and, if the PlanGrid
export did not arrive, where it waits.

## 9. Changes after the delivery: surgical edits, never a rebuild

A change the user asks for **after** the delivery (a later reply in the same
session, or a new session on a delivered report) is one `update_report.py`
call, from `_pipeline/`; several can ride in one call. It edits the config or
the drafts, re-renders, verifies, logs the change in `PROCESS-LOG.md`, and with
`--deliver` packages the next version (v0.1 to v0.2):

```bash
python3 scripts/update_report.py --set client_display_name="ServerFarm CTX2" --set ep_project_no=27625 \
    --set issuance_date=2026-09-30 --deliver
python3 scripts/update_report.py --task-report "$HOME/mnt/<folder>/PlanGrid Task Report.pdf" --deliver
python3 scripts/update_report.py --item 12 --description "..." --deliver
python3 scripts/update_report.py --deliver "<newly connected folder>"
```

**Several answers go in ONE call**, so the folder gets one new version, not
one per answer (field result 2026-09-23: a date, then a folder, then a Task
Report gave three renders and two deliveries a minute apart). A delivery to a
folder that holds a Task Report PDF with a page for at least one of this
report's pins uses it in the same call while the report has no pin clips.
Another walk's export is named and not used. One
`--item` per call; for several items in one call use `--edits`. If it says the Task
Report PDF cannot be read, ask for the file again; the other changes went through. Every `--deliver` tidies the folder as in
section 8, including `CLEANUP PENDING`.

Do not start a worker, re-read references, re-run the data steps or re-draft
items for any of these. A scope change (`--scope`, `--created-after`) re-runs
the data steps inside the same command; new items it brings in are named in
its error and are the only ones to draft. In a new session the workspace is
gone: rebuild it from the delivered package (`reference/revising.md`, three
commands), then the same calls.

## 10. What the project folder holds when the run is done

| File | What it is |
|---|---|
| `<Project>-Punch-Report-DRAFT-vN.N.docx` | the report body, the file of record; page 1 is blank for the cover |
| `<Project>-Punch-Report-DRAFT-vN.N-Cover.docx` | the cover: EPLUS's coversheet with this report's facts (cover mode `template`) |
| `<Project>-Punch-Report-DRAFT-vN.N.zip` | the package: the workspace for this report's pins (data, drafts, their photos, clips, paperwork, scripts), the review spreadsheet (`_pipeline/build/<report>-Review.xlsx`) and `client-profile.json` (the next report reads it from here), plus the earlier versions' body, cover and review sheet under `previous-versions/` (never an earlier package) |
| `PlanGrid Task Report ... .pdf`, photos, notes | the user's own inputs; never moved |

Nothing else: three files per delivery. Field result 2026-10-22: five files
(body, cover, review sheet, package, client profile) left the user unsure
which was the report. The review sheet goes beside the report only when the
user asks for it (`package.py --review-sheet`). A `client-profile.json` an
older delivery left in the folder stays there and is still read. Files in the session outputs folder stay there; the session
discards them. The `.docx` is the file of record; a PDF is made only when
asked (`scripts/export_pdf.py`, then `package.py --pdf`, described as a
convenience copy).
