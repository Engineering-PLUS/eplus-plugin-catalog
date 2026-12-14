# The knowledge-base map

Read this when the user wants to see, map, visualize or explore how a topic
connects across projects and documents, or refers to something they clicked
in a map.

`show_rfi_graph(query, project_id=None)` is a spec database tool
(`codebook-knowledge-hub`, or `rfi-knowledge-hub` on a seat not yet renamed).
It opens an interactive map of the knowledge base inline in the chat: the
spec sections and code books that mention a topic, how they connect, and the
concepts they share. The user explores it. **You never see the map, only a
short summary.** Call it from the main thread, never through the researcher.

**Past RFIs and submittals are no longer in the knowledge base**; they are in
the CA tracker. A map built before that change may still show some. When the
user wants to know how EPLUS answered a topic across projects, that is the
past-response search in Step 2 (mode `precedent`), not the map. If they ask
for both, do both and say which is which.

**When.** The user wants to see, map, visualize or explore how a topic
connects across projects and documents: "show me how card reader RFIs connect
across our projects", "map everything we have on ductbanks", "what's connected
to grounding and bonding?" when they want the picture rather than an answer.
A written answer, a citation or a spec requirement is Step 2, not the map. An
answer plus "show me" gets both: the map, and the researcher for the answer.

**Parameters.**

- `query`: the topic in one to three distinctive domain words — "card
  reader", "ductbank", "access control", "grounding bonding", "fiber
  backbone". Each word is matched separately as a substring of node labels,
  so short common words match far too much: never pass the user's sentence.
  Filler words and "rfi" are dropped by the server. 200 characters at most.
- `project_id` (optional): narrows the map to one project, as a
  case-insensitive substring of the project name ("NVA05D", "NVA06A",
  "POR03B", "SVY01D", "Miner", "CTX2"). Documents that match the topic
  directly stay in, even from other projects.

**After the call.** The result carries `status`, `counts` (rfi, submittal,
codebook, spec, concept, other), up to five `top_documents`, and `themes`.

- `success`: one to three sentences to orient the user — how many documents
  of each kind the counts give, the top documents, the themes — then let them
  explore. Do not describe nodes or links you cannot see, and name no
  connection beyond `top_documents` and `themes`. The `rfi` and `submittal`
  counts are zero once the knowledge base has been rebuilt; do not read that
  as "EPLUS never answered this".
- `empty`: say nothing matched and suggest a shorter or different wording.
  If they want a written search of the topic instead, that is Step 2.
- `error`: follow the failure protocol in the skill.
- One call per topic. Every call opens a new map, so never call again just to
  "refresh" one.

**What the user does in it, without you.** Clicking a document shows its
project, what it mentions, and "Read the source" with the passages that
mention the topic; "Expand neighbours" grows the map in place; there is a
search box, type filters, fit to view and fullscreen. Nothing in the map posts
to the chat or asks you anything.

**Selections.** When the user clicks a node you silently receive one line:
`In the RFI knowledge graph for "<query>", the user selected <type> "<label>" (<project>).`
There is nothing to answer. It matters only if the user later refers to it
("that one", "what does this section say?"). Then spawn `rfi-researcher` with
`model: haiku` on the direct path: the label's key words or section number as
the named authority, the project from the note, mode `determination`. If the
selected node is an RFI or a submittal, use mode `precedent` with its number
instead, so the researcher reads it from the CA tracker. Answer from its
brief. The note carries no file path; the researcher finds the document. If
the haiku override is refused, spawn it on its default model. A question
about that document that needs a determination or a draft is a normal Step 2.

**Never call `rfi_graph_data` or `rfi_graph_expand`.** They are the map's own
helpers, hidden from the model; if either shows up in your tool list, leave it
alone.

**Limits.** The map is built from a snapshot of the knowledge graph (the
server picks up a rebuild on its own). It shows at most 140 nodes, starting from the 12 best label matches and going one
step out, and leaves out generic hubs such as company names and umbrella spec
sections. Documents are merged and renamed, e.g. "RFI 119 · Card Biometric
Reader Location Confirmation". Say so if the user asks why a document is
missing.
