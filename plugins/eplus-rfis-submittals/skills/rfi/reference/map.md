# The knowledge-base map

Read this when the user wants to see, map, visualize or explore how a topic
connects across projects and documents, or refers to something they clicked
in a map.

`show_rfi_graph(query, project_id=None)` opens an interactive map of the
knowledge base inline in the chat: the RFIs, submittals, code books and spec
sections that mention a topic, how they connect, and the concepts they share.
The user explores it. **You never see the map, only a short summary.** Call it
from the main thread, never through the researcher.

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

- `success`: one to three sentences to orient the user — how many RFIs and
  submittals, the top documents, the themes — then let them explore. Do not
  describe nodes or links you cannot see, and name no connection beyond
  `top_documents` and `themes`.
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
("that one", "what's this RFI about?"). Then spawn `rfi-researcher` with
`model: haiku` on the direct path: the RFI number or the label's key words as
the named authority, the project from the note as project_id, mode
`precedent`. Answer from its brief. The note carries no file path; the
researcher finds the document. If the haiku override is refused, spawn it on
its default model. A question about that document that needs a determination
or a draft is a normal Step 2.

A map selection, and an answer about a document from the map, is never a
response to log, and it is not the user moving on to another RFI (Step 4).

**Never call `rfi_graph_data` or `rfi_graph_expand`.** They are the map's own
helpers, hidden from the model; if either shows up in your tool list, leave it
alone.

**Limits.** The map is built from a snapshot of the knowledge graph, so an RFI
logged through `commit_approved_rfi` does not appear until the graph is
rebuilt (the server picks up a rebuild on its own). It shows at most 140
nodes, starting from the 12 best label matches and going one step out, and
leaves out generic hubs such as company names and umbrella spec sections.
Documents are merged and renamed, e.g. "RFI 119 · Card Biometric Reader
Location Confirmation". Say so if the user asks why a document is missing.
