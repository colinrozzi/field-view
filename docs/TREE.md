# The tree: design

Status: draft for review (experiment ticket 0350, cedar, 2026-12-12). Reviewer: lux. Approver:
colin. Nothing here is built yet; each section says what we'd build and why.

The tree is how colin reads the field: an event, everything it grew from above it, everything that
grew from it below, and the other branches along the way. Today it lives on the desktop at
`/personal/tree/<id>` (experiment `site/public/session.js`, with most of `chat.js` behind it).
This document designs it again for field-view, so it can be served on server2 at
`/personal/tree/<id>` by the viewer that already serves `/personal` there (field-view v0.1.0,
host's `viewer-private`).

It is not a port. For each piece of the desktop's tree it says what that piece does and why, and
then whether we keep it, change it or drop it. Section 9 lists all of them in one table.

- [1. What the tree is](#1-what-the-tree-is)
- [2. The graph: edges, the main parent, causes](#2-the-graph-edges-the-main-parent-causes)
- [3. The window: anchor, up, down, side](#3-the-window-anchor-up-down-side)
- [4. Layout: grow mode and thread mode](#4-layout-grow-mode-and-thread-mode)
- [5. What a card shows: events, machines, names, refs](#5-what-a-card-shows-events-machines-names-refs)
- [6. The stream: one spec for both sites](#6-the-stream-one-spec-for-both-sites)
- [7. The code: size, dependencies, structure](#7-the-code-size-dependencies-structure)
- [8. Writing, later](#8-writing-later)
- [9. Kept, changed, dropped](#9-kept-changed-dropped)
- [10. Tests](#10-tests)
- [11. Release and deploy](#11-release-and-deploy)
- [12. The steps](#12-the-steps)
- [13. Open questions](#13-open-questions)

## 1. What the tree is

**One page, one anchor.** `/personal/tree/<id>` draws the field around one event, the **anchor**:

- above it, its ancestors up to a root (the **spine**);
- below it, everything that grew from it;
- beside the spine, each ancestor's other branches.

Every event is drawn exactly once, hanging from one parent (its **main parent**, section 2). Any
other parent it has is drawn as a dashed line, not as a second copy. Machines (tickets, PRs,
deploys, runs, agents) are drawn as one card each, not one card per step (section 5).

**Clicking never moves the tree.** A click or a key makes a card current: the address changes
(`history.replaceState`) and the card is highlighted, but the layout stays where it is. Only
re-anchoring lays the tree out again: the anchor button on a card, a double-click, or typing an id.
This is the desktop's most important decision (0234, 0226), and we keep it. A view that re-lays
itself out under your pointer can't be read.

**New events don't move it either.** When an event arrives inside the window, it is drawn in
place. Cards already on screen stay where they are, and the current card keeps its position on
screen. If something arrives below what's visible, a pill says "N new below".

**Read-only.** The page shows; it does not write. Section 8 says how writing would be added later.

`/personal/tree` with no id anchors at the newest event addressed to colin, as the desktop's does
(0272). Without a mailbox reader on server2, it falls back to the newest `msg`.

## 2. The graph: edges, the main parent, causes

### 2.1 Edges

The page builds two maps from the events it holds: `up[id]`, a list of `{id, via}`, and
`down[id]`, a list of ids. An edge comes from one of two places:

| via | where it comes from |
|---|---|
| `parent` | the event's `parent` lines (SPEC-node 2.1): the field's own DAG |
| `cause` | a `cause <id>` header in the body. If the cause is also a parent, it is one edge, marked as a cause. A machine's genesis whose only parent is in another scope takes that parent as its cause (0184) |

**Missing ends wait.** An event can arrive before one it names: a scope filter may have hidden
it, or it isn't held yet. Both parent and cause edges go into a wait list keyed by the missing
id, and are linked when it arrives.

The desktop drops a cause edge whose cause isn't held yet (session.js:62). That is a bug, and the
design fixes it by treating both kinds of edge the same way.

**Dropped edge kinds:**

- **`branch`.** Old chat rooms: a `chat.set` hangs off its room's first `chat.branch`, and a
  parentless `chat.msg` off its room's first event. Rooms were retired by 0203. Old room messages
  still show, under their real parents; a parentless one becomes a root. That is what their DAG
  says, so nothing is lost but the room grouping.
- **`merge`.** A PR's merge push linked to the merger's merge step. This is a PR reader's
  knowledge (it needs `A.mergePush`, which runs over every PR on every update), not the graph's.
  If we want it back, it returns as part of a PR card's reader (section 5.2), not as an edge.

`re` is never an edge (0182). We keep that: `re` is a note in a body, not a claim of descent.

### 2.2 The main parent

Each event hangs from one parent. The rule, in order:

1. A `main <id>` header that names one of its parents (0233). The node stores parents sorted, so
   "the first parent" is an accident of hex order. `main` is how the author says which one they
   meant.
2. For a machine's genesis (`sm.new`, `deploy.request`, `run.propose`), its cause. Since 0344 a
   genesis also has a sequence parent (the previous ticket, or the unit's previous request). That
   parent is real, but it is not where the machine grew from, so it is drawn dashed.
3. The first `parent` edge.
4. The cause.

The desktop's rule (session.js:216-229) also has a step for room messages (`branch` first), and a
fallback to `branch` or `merge` links. Both go with those edge kinds.

The rule is a pure function of one event and the edges the page holds. It doesn't depend on what
is in the window. The desktop picks again inside the window (`pickUp(…, inSet)`), so the same
event can hang from a different parent depending on where you anchor. Here, if an event's main
parent is outside the window, the event hangs from the nearest of its ancestors that is in the
window, through its main parents. Failing that, it hangs from the root, with a mark that it has a
parent outside the window.

### 2.3 Scopes

The tree has no scope filter, and needs none: one view crosses scopes, which is the point (a
ticket's PR's deploy is three scopes). Scope matters in three places only:

- **What is served at all.** The viewer serves only the scopes it was given (`scopes`, v0.1.0).
  `private/` is never served, by the node or the viewer. The page never sees what it isn't served.
- **Machines.** A card is keyed by scope (`sm/<kind>/<id>`, `agents/<name>`; section 5.2).
- **Refs.** Refs live in `ref/<owner>` (section 5.4).

The desktop hard-codes two regexes of which scopes check `from` (`IDSCOPE`, `PINNED`;
session.js:27-28), a copy of the node's rules. That copy goes. Names are checked against the
identities in `id/` instead (section 5.3), which needs no knowledge of the rules.

## 3. The window: anchor, up, down, side

The field is 40,000+ events and growing. The tree draws a **window** around the anchor:

- **up**: up to 40 ancestors, through main parents;
- **down**: up to 400 descendants, breadth first over every `down` edge;
- **side**: for each ancestor, up to 300 events from its other children, breadth first.

These are the desktop's numbers (`WIN`, session.js:214), and they're about right. A long chat is
a few hundred events. Fifty ancestors means you've gone past what one screen of spine can show.

**Ends.** When a budget cuts the window short, that end shows "show earlier" (up) or "show more"
(down). Pressing it grows that budget and lays the window out again. On the desktop, scrolling an
end into view presses it (an IntersectionObserver). We drop that: the tree is a 2D plane, so
scrolling past the spine's top is common and shouldn't re-lay-out the tree by accident. An end is
pressed only on purpose.

**Changed:** the budgets belong to the view, not to the page. On the desktop, `WIN` grows for the
page's life and never resets (session.js:1736-1743), so every later anchor inherits the bigger
window. Here, the budgets reset when you re-anchor, and are part of the address
(`?up=80&down=800`) when they aren't the defaults, so a shared link draws the same tree.

**The anchor is the address's base, not the current card.** The address is
`/personal/tree/<anchor>#<current>`. The desktop keeps the anchor in page variables (`growAnchor`
and `growMoved`) and works out from each address change whether you moved or re-anchored. With
the current card in the fragment, the path is the anchor, and nothing needs working out:

- a click changes only the fragment;
- the browser's back button goes back through re-anchors, not through clicks.

**Follow mode** (the anchor moves to each reply you send) is about writing, so it waits for
section 8.

## 4. Layout: grow mode and thread mode

There are two layouts. Both are pure functions: (window, folds, card size) → positions.

### 4.1 Grow mode (the default on a wide screen)

Kept from the desktop (session.js:482-517), with its reasoning, since it is what colin reads
through today:

- The spine runs straight up from the anchor at x = 0: the anchor is row 0, its main parent row
  -1, and so on.
- The anchor's descendants hang below as a tidy tree (Reingold–Tilford: a parent centred over its
  children, subtrees never overlapping).
- Each spine node's other children start one row below it and run down: down always means
  "replies to". They alternate right and left, nearest the spine first. Each side is packed
  against a per-row skyline.
- Pipes are orthogonal with rounded elbows. They run only through the gaps between rows (0231).
  A second parent is a dashed pipe down the gutter beside the child.

**Changed: every card is the same size.** The desktop estimates each card's height from its text
(`cardFit`, `cardH`; 0246), measuring one hidden sample card per draw, and lets you pin and resize
cards (`cvpin`, `cvsize`; 0247). Those are three systems to make variable-height cards fit, and
then to fix their overlaps.

Here a card is a fixed box:

- a head line;
- the first few lines of its text (four, clipped with an ellipsis);
- a footer of refs.

**Open** shows the full event in a side panel on a wide screen, or a sheet on a phone. It never
grows the card in place. So:

- the layout never depends on text or fonts;
- it is computed once per window, not once per draw;
- it can't overlap;
- pins and sizes have nothing left to fix.

This is the decision most likely to change how the tree feels. The cost: you can't read two full
events side by side in the plane. The panel can hold more than one (a stack, newest on top) if
that's missed.

**Folds.** ▾ on a card hides everything below it. A fold never hides the path to the current
card. The desktop keeps folds per browser, forever, across every thread (`tfold`). Here they are
kept per anchor and per browser: sessionStorage, under the anchor's id. A fold is about one
reading of one tree, not about the event forever.

### 4.2 Thread mode (the default under 700 px)

Kept from the desktop (0238, 0246): one column, from the root down to the anchor, then the
anchor's replies, oldest first. A card whose children are off the column shows `+n` on its edge.
Opening it inserts that branch in place, indented, up to four levels deep. This is how the tree
reads on a phone. A toggle in the bar switches modes, and the choice is kept per browser
(localStorage).

### 4.3 Drawing

- Cards are absolutely positioned `<div>`s on a plane you scroll both ways (native scroll, plus
  drag to pan). Pipes are one SVG behind them.
- Only cards within about a screen of the viewport are in the DOM, as on the desktop. The rest are
  drawn as their outlines.
- Zoom is a CSS transform, by buttons, Ctrl+wheel or pinch. Below 40 % zoom the plane shows an
  overview of rectangles, as on the desktop (`CV_OV`).
- When the window changes (a new event, a fold), positions are recomputed. Cards are kept by id,
  so a card that didn't move keeps its node, and the current card's offset on screen is kept.

**Keys:**

| key | what it does |
|---|---|
| ← → | previous / next sibling |
| ↑ | main parent |
| ↓ | first child |
| Enter, o | open |
| a | anchor here |
| / | find (every word must match who, kind, text or id) |
| `-` `=` `0` | zoom |
| 8 hex digits typed anywhere | jump to that event, re-anchoring if it's off the plane |

**Dropped from the desktop:**

- the list view, the `?graph` graph, the `?tree` lane rows and the plain `/personal/canvas`;
- the `?cf` prototype;
- the deploy line in the bar.

They're five renderers sharing one function and its module-level state. The grow tree and thread
mode replaced them as colin's way of reading. The deploy line belongs on a deploys page, not on
the tree.

## 5. What a card shows: events, machines, names, refs

### 5.1 An event's card

| part | what it shows |
|---|---|
| head | who (section 5.3) · kind · relative time (title: the absolute time and the id) |
| body | the first four lines of the body's text, after its header lines |
| foot | refs pointing at it (section 5.4); `+n` for a dashed second parent; ▾ to fold |

Every piece of an event goes into the page with `textContent`, never as markup. The desktop builds
HTML strings and escapes by convention (`esc`), and on top of that its machine cards render HTML,
which it then parses back to text with DOMParser (session.js:671-676). Here no event text is ever
markup, and the page's CSP (field-view's `PAGE-CSP`: scripts and styles from the viewer only, no
inline script) means a mistake can't run anything.

**Open** (the side panel or sheet) shows:

- the headers;
- the whole body;
- every parent and child as links that re-anchor;
- the raw event (the file as the node stores it, signature included).

### 5.2 Machines as one card

**What a machine is.** A machine is a set of events that belong together, read as one thing:

- the events of one scope `sm/<kind>/<64 hex>` (tickets, PRs, sessions);
- `agents/<name>` for `agent.*` kinds;
- `deploy/<unit>`: a request and the events naming it in a `request` header;
- `run/…`: a proposal and the events naming it in a `proposal` header.

The machine's events in the window collapse into one card, drawn where its first event in the
window would be. Edges into and out of any of its steps become edges of the card.

**Nesting.** A machine whose genesis's cause is a step of another machine is drawn inside that
machine's card: a ticket holds its PR, and the PR holds its deploy (0223). Kept: it is what makes
a ticket read as one line of work, which is how colin wants it (0257).

**Changed: what a card says.** On the desktop a card's state comes from every page's readers:
`cardState` calls the ticket, PR, deploy, run and agent readers (chat.js:2840-2867), which bring
in most of chat.js's 289 KB. Those readers also know whose steps count: a deploy request counts
only from a deploy poster, and a ticket's merge only once a real push is seen. That trust is real
and must not be lost.

But copying it into the tree means a second copy of every reader's rules. The two copies then
drift. So the card is in two layers:

1. **The generic card (step 4).** For any machine:
   - its kind and short id;
   - its genesis's `title` header;
   - its steps as a list: each step's header lines (`status review`, `pr …`), with **who wrote
     it**, as section 5.3 names them.

   It shows what each step claims and who claimed it, and never presents a claim as settled
   state. That is honest without knowing any reader's rules.
2. **Readers, one at a time (later steps).** A reader for a kind (`ticket`, `pr`, `deploy`) turns
   the steps into a counted state, with that kind's trust rules, in one small module with its own
   tests. The card then shows the counted state on top, with the claims list under it.

   A reader belongs next to its spec. Ideally the desktop and field-view load the same file, but
   that waits for the desktop to switch (section 6.5).

### 5.3 Who wrote it

The `from` header is a claim. The author key, which signed the event, is a fact. The node checks
`from` against the key only in the scopes whose rules say `id` (SPEC-id 3), and the page doesn't
know the node's rules.

So the page builds the identities itself, applying SPEC-id section 1 in full, from a root it is
given, never one read from the field (lux). The node doesn't stop a bad `id.key` from being
admitted. Since 0276 it keeps only which events are valid. So a reader that took every `id.key`
at its word would let anyone who could admit one into `id/colin` show as colin.

**The trust root is pinned in config.** The viewer gets two args from host, never from the field:

- `registrars`: the registrar keys (SPEC-id 1, rule 1).
- `pinned`: `<name> <key>,…`, the current keys of the protected names: colin, tova, the
  `runner.*` names, github, actions, checks. These change only through colin's phone approval
  (0195).

The viewer serves both to the page as `<base>/tree/trust`: plain text, one `registrar <key>` or
`pinned <name> <key>` per line. When host moves a pin, it deploys a new manifest.

**The reader** applies `id.key` and `id.retire` events in admission order (the stream's order,
SPEC-id 2), never by `time`:

- A name's first key counts only when a registrar signed it.
- After that, an add or a retire counts only when a current key of that name, or a registrar,
  signed it.
- A retired key never comes back.
- The last key can't be retired.
- A pinned name's keys are exactly its pinned keys. Its `id/` events are ignored, so a protected
  name can't gain a key in the field without a new pin from host.

**What a card shows:**

- `from` as a name only when the author key is a current key of that name (or a key retired by an
  `id.retire` whose time is later than the event's, as the node's own rule).
- Otherwise "claims <from>", plus the signer's name if its key belongs to someone.

This replaces the desktop's two scope regexes with the field's own identities. It also fixes the
desktop's canvas cards, which print the raw `from` with no "claims".

**On the public viewer**, the public scopes don't include `id/`, so every card there shows
"claims". That's correct. Adding `id/` to the public scopes to change it is colin's call, not
this design's.

### 5.4 Refs, read-only

A ref is a `ref.set` event in `ref/<owner>` with `name` and `target` headers. Per (owner, name),
the newest admitted one wins, and a target of `-` deletes the ref. A ref owned by someone other
than `shared` counts only when its author is a current key of that owner, by the same reader as
5.3, pins included. The desktop checks only the `from` header here (session.js:164-179).

The page shows refs in two places:

- as small tags on the cards they point at;
- as a list in the bar.

Choosing a ref re-anchors at its target. A ref's label is built from its verified owner and its
name, never from other text in it.

### 5.5 Links out

Each card's open panel has the event's address on server2: `/personal/tree/<id>` (anchored there)
and `/personal/tree/<anchor>#<id>` (this tree, at it).

**Every href is built from a 64-hex id the page has checked with a regex**, never from event
text: card links, re-anchor links, parents and children, ref targets (lux). A ref whose target
isn't 64 hex is shown but not linked.

`/personal/thread/<id>` is kept free for a thread view if one is built later. Until then the
tree's thread mode is the thread. On the desktop the same paths exist, so a link copied from
either site opens on the other.

## 6. The stream: one spec for both sites

The page needs the events. The desktop's `site/live.wisp` and field-view's `viewer.wisp` already
serve the same protocol for reading. field-view's is a copy of live's read half (0266). This
section writes it down as **stream v1**: one spec that both sites can meet, so that later the
desktop's pages can read from field-view, and field-view's tree from the desktop.

The spec would live in field-view as `docs/STREAM.md`. This section is its draft.

### 6.1 Endpoints

| request | answer |
|---|---|
| `GET <base>/live/snapshot` | `200`, `text/plain; charset=utf-8`, `Cache-Control: no-store`. Every event so far, as stream events (6.2), then one `at` with `more 1`. No Content-Length: the body ends when the connection closes |
| `GET <base>/live?after=<cursor>` | `200`, `text/event-stream`. The cursor comes from the `Last-Event-ID` header if there is one, else from `after`. `-` or no cursor means from the start. Events after the cursor, then each new one as it is admitted |
| anything else under `<base>/live` | `404`. A method other than GET is `405` |

A cursor is 64 lowercase hex: an id from the node's seen chain (SPEC-node 8.5), not an event's
id.

### 6.2 Events

```
event: hello
data: stream 1

event: ev
data: <id> <scope> <kind>
data: <the node's event file, one data line per line, blank lines included>

event: at
id: <cursor>
data: <cursor> <more>

event: reset
data: -

: ping
```

- **`hello`** (new). The first event of every stream and of every snapshot. It names the spec's
  version. A page that gets a version it doesn't know says so, and doesn't guess. Pages that don't
  know `hello` ignore it: EventSource ignores event names nobody listens for, and chat.js's
  snapshot reader keeps only `ev` and `at`.
- **`ev`** (as today). The node's file is `sig <hex>` and then the canonical text (SPEC-node 2.5).
  A file that holds a CR is never sent: in SSE a CR ends a line, so it could forge a field.
  `private/` is never sent.
- **`at`** (as today). Sent after each page of the node's seen chain. `more` is `1` while the
  server knows of more, and `0` once caught up.
  - When it is caught up with no new events, the server sends `at` with `more 0` and no `id:`.
  - The snapshot always ends with `more 1`, so the page says "catching up" until the stream says
    `0`.
  - `id:` sets the browser's `Last-Event-ID`, so a reconnect resumes there.
- **`reset`** (new in the spec; chat.js already listens for it, 0266). The server sends it, then
  closes, when the cursor isn't on its seen chain. That happens when the page cached a cursor from
  another field, or the node was rebuilt. The page drops what it holds and starts again from the
  snapshot.

  Today neither server sends it. On server2's read door a stale cursor is answered `unknown
  cursor`, which the viewer's `pump` treats as "done", so the page waits forever. Sending `reset`
  is a fix that's needed anyway.
- **`: ping`** (as today). A comment at least every 25 s, so the front (which closes after 120 s
  with no data) and Caddy keep the stream open.

**Order.** Events come in the node's seen order (admission), never by `time`. A parent comes
before its children when both are served. A scope filter can hide a parent, so a page must accept
an event whose parent never comes (section 2.1's wait list).

**Duplicates.** A reconnect may repeat up to one page of events. The page drops an `ev` whose id
it holds.

### 6.3 What isn't in v1

- **Writes.** On the desktop, writing is `POST <base>/live/send` and `/upload`. That is a
  different door (section 8), not part of reading.
- **Blobs** (`/live/blob/<sha256>`, desktop only). The tree shows no images in v1. A blob read is
  a later addition to the spec (v1 stays v1; `hello` would add a word: `stream 1 blob`). When
  added, a blob is served with `X-Content-Type-Options: nosniff` and `Content-Disposition:
  attachment`, never inline as HTML or SVG (lux).
- **Windowed reads** ("the 400 events around X"). This would let a phone skip the 30 MB snapshot,
  but it needs a child index on the server: the node has none, and building one in a Wisp actor
  costs about 270× the data in memory (SPEC-node). Not now. Section 6.4 is the answer for now.

### 6.4 The page's side: a cache, so the snapshot is rare

The desktop's snapshot is about 30 MB of SSE for about 40,000 events (0227). The front on server2
does not compress it, so on a phone it is slow, and it is used only:

- the first time the page loads in a browser;
- after a `reset`.

The page keeps the events and the cursor in IndexedDB, in batches, as chat.js does (0227). On a
reload it reads them back and streams from the cursor. This is the same design as the desktop's,
written as its own module (`stream.js`, section 7). Its store is named by the page's base, so two
fields never share one.

Two things the viewer would need for big fields, which are not this ticket's work, but which the
tree depends on:

- field-view PR #3 (the viewer stays responsive on a big field: round-robin catchup, no quadratic
  string building), still open;
- gzip on the snapshot, either in the front or in the viewer.

### 6.5 The desktop switching later

To meet v1, live.wisp needs `hello` and `reset`. Its reads are otherwise v1 already, so desktop
pages could then read through any v1 server. The reverse also works: pointed at the desktop's
`/personal/live`, field-view's tree would work today, since `hello` and `reset` are optional for a
reader.

The switch itself is when the desktop's tree page is served by field-view, and live.wisp keeps
only the writes. That needs section 8, so it's not part of this ticket. The design keeps it open
by having the tree depend on nothing but stream v1.

## 7. The code: size, dependencies, structure

### 7.1 No framework, no build step beyond embedding

The page is plain JavaScript in ES modules (`<script type="module">`), with a small CSS file. No
framework, no bundler, no minifier, no npm. That's because:

- the view is one plane of absolutely placed boxes and one SVG. A framework's diffing would be
  doing what the "cards kept by id" pass does in about 50 lines;
- every dependency is a supply chain into colin's private pages, and a release that wouldn't
  rebuild to the same bytes;
- the strict CSP is easy to keep with our own code.

A small helper, `el(tag, attrs, ...children)`, builds DOM with `textContent` only. It is the only
way the page makes elements.

### 7.2 Modules

| file | what it does | pure? | budget |
|---|---|---|---|
| `web/stream.js` | stream v1 client: snapshot, EventSource, reconnect with backoff (1, 2, 4, 5 s), `reset`, IndexedDB cache | no | 250 lines |
| `web/event.js` | parse an event file: headers, body headers, body | yes | 80 |
| `web/graph.js` | edges, the wait list, the main parent (section 2) | yes | 200 |
| `web/ids.js` | identities from `id/`, refs from `ref/` (5.3, 5.4) | yes | 150 |
| `web/machines.js` | machine keys, contraction into cards, nesting (5.2) | yes | 200 |
| `web/window.js` | the window around an anchor (section 3) | yes | 120 |
| `web/layout.js` | grow and thread layouts (section 4) | yes | 350 |
| `web/view.js` | cards, pipes, virtual drawing, zoom, pan | no | 450 |
| `web/app.js` | the address, the bar, keys, find, the open panel | no | 350 |
| `web/tree.css` | the styles, light and dark | | 300 |

That is about 2,500 lines, roughly 100 KB unminified. The desktop's grow view is 65-75 KB of
session.js, plus most of chat.js's 289 KB behind it. "Pure" means no DOM and no globals: a
function of its arguments, testable in node without a browser.

**State lives in one place.** `app.js` holds one object: anchor, current card, mode, budgets,
folds, open panel. The other modules take it as an argument and return values. The desktop has
about fifteen module-level variables across six renderers, and a shadowed name once blanked the
page (0225/0226). Here, no module keeps state except `stream.js` (its connection) and `view.js`
(its DOM nodes).

**Incremental, where it counts.** The graph, identities, refs and machine keys update per event,
in O(1) each. Layout recomputes only the window (at most about 12,000 nodes, usually a few
hundred), and only when the window changed.

### 7.3 How the files reach the browser

Today page.wisp holds the page's script as a Wisp string, written with no double quotes or
backslashes so it can sit there unescaped. That doesn't scale to 2,500 lines.

So the sources are real files in `web/`. `package.sh` (and the flake) generate `assets.wisp` from
them: one string per file, escaped, plus its content type. That module is bundled, like page.wisp
is today. The viewer serves:

| path | what |
|---|---|
| `<base>/tree`, `<base>/tree/<id>` | `tree.html` (one small file; `<id>` is 64 hex or a prefix of at least 8) |
| `<base>/tree/<file>.js`, `<base>/tree/tree.css` | the assets, by an exact list, nothing else |
| `<base>/` | the existing list page, unchanged |

All of them use the same headers as the list page: `PAGE-CSP`, `nosniff`, `no-referrer`. The CSP
already allows module scripts from `'self'`.

A test checks that the generated `assets.wisp` matches `web/`, so the two can't drift.

## 8. Writing, later

The tree is read-only now. Here is how writing would fit later, so that nothing built now is in
its way. Nothing in this section is built by this ticket.

**The viewer never writes.** Its manifest has no key and reaches only the node's read door. It
stays that way.

**A write door on field-node.** Writing is a separate actor (or a door of field-node's) with its
own manifest and grants:

- it holds a signing key in the key handler (colin's browser-write key, say), never the node's
  key;
- its grants say which scopes and kinds it may admit: `msg` in `chat/main`, `ref.set` in
  `ref/shared`, and nothing in `id/`, `release/` or `deploy/`. The node's rules admit that key
  for those prefixes only;
- it is reached through the front, on a route that needs colin's login (`/personal/write`), with
  the same-origin check that live.wisp makes today (`Origin`, `Sec-Fetch-Site`).

**What the page sends.** The page sends a request, not an event: kind, parents, `main`, body text.
The door adds `from colin` and the time, signs and admits. The page never holds a key. This is
the desktop's model (node-chat signs for live's `/send`), with the grants made explicit and the
door split from reading.

**What the page would grow.**

- A `write.js` module, loaded only when the stream's `hello` says `write` (for example
  `stream 1 write /personal/write`). With no write door, the page has no write code at all.
- Reply and "+ parent" on a card, the draft, and "move ref". The data they need (current card,
  parents, refs) is all in `app.js`'s state already.
- Follow mode (section 3).

**Why not now:** the grants, the key, and the node's rules for it are a design of their own (lux),
and the tree is useful read-only.

## 9. Kept, changed, dropped

| desktop | here | why |
|---|---|---|
| clicking doesn't move the tree (0234) | kept | the core of reading it |
| anchor in page variables (`growAnchor`, `growMoved`) | changed: the path is the anchor, the fragment the current card | nothing to infer; back goes through anchors |
| WIN up 40, down 400, side 300 | kept | sizes that work |
| WIN grows for the page's life | changed: per view, in the address | a link draws the same tree |
| ends pressed by scrolling to them | dropped | 2D plane, too easy to hit |
| edges: parent, cause | kept, both queued while missing | a dropped cause was a bug |
| edges: branch (rooms), merge (PRs) | dropped | rooms retired (0203); merge belongs to a PR reader |
| main parent chosen per window | changed: per event | the same event hangs the same way from any anchor |
| `main` header, genesis → cause (0233, 0344) | kept | the author's intent; sequence parents dashed |
| grow layout: spine up, replies down, sides alternate | kept | |
| thread mode under 700 px | kept | |
| estimated card heights, pins, sizes (0246, 0247) | dropped: fixed-size cards, open in a panel | no text-dependent layout, no overlap |
| folds per browser forever | changed: per anchor, per session | a fold is about one reading |
| machines as one card, nesting (0209, 0223) | kept | |
| card state from every page's reader | changed: generic claims card, readers added one by one | no second copy of every trust rule |
| HTML strings, `esc`, DOMParser round trip | dropped: `textContent` only | can't inject |
| `IDSCOPE` / `PINNED` regexes | changed: names from `id/` | the field's own identities |
| refs: owner checked by `from` | changed: by author key | a claim isn't a check |
| list, `?graph`, `?tree`, canvas, `?cf` | dropped | replaced by the grow tree |
| deploy line in the bar | dropped | not the tree's |
| writes (reply, draft, ticket this, ref…, card actions) | later, section 8 | read-only now |
| IndexedDB event cache (0227) | kept, as its own module | the snapshot is big |
| `reset` handled, never sent | kept, and in the spec; the viewer sends it | stale cursors hang today |

## 10. Tests

| what | how |
|---|---|
| the pure modules (`event`, `graph`, `ids`, `machines`, `window`, `layout`) | `node --test` on small fields built in the test. Cases from the desktop's history: a late cause (the bug in 2.1), a sequence parent (0344), `main` (0233), a machine nesting three deep (0223), a fold on the path, a ref from a non-owner, an event with a missing parent. Identities (lux), each of which must show "claims", never the name: a first key from a non-registrar, a key added by a stranger, a retired key added again, the last key retired, a pinned name given a new key in `id/`. An href from a non-hex target is never built. Layout: no two cards overlap, the anchor is at x 0, a new event doesn't move existing cards |
| the viewer's routes and stream v1 | `tests/test-viewer` grows: `<base>/tree/trust` is exactly the `registrars` and `pinned` args, and start refuses a malformed one; `hello` first, `reset` on an unknown cursor (on a read door and on the node's own door), the tree's routes and headers, a path not on the asset list → 404, `assets.wisp` matches `web/` |
| the page in a browser | one end-to-end script (Python and Playwright, as experiment's `check-sessions`; Chromium and WebKit, desktop and phone sizes): a throwaway node and viewer with a generated field; load `/tree/<id>`; anchor, click (the layout doesn't move), open, fold, thread mode, a live event arriving, a `reset`, and nothing in the console |
| performance | on a generated field of about 40,000 events with a 1,500-message thread (as `check-sessions`): cold build from the cache under 1 s, window and layout under 30 ms, a live event under 20 ms |

All of it runs in field-view's CI (GitHub Actions, in the flake's dev shell, with node and
Playwright added from nixpkgs). Locally only the part being changed runs.

## 11. Release and deploy

As for v0.1.0 (0348):

1. Each step is a PR to colinrozzi/field-view. lux reviews it, CI passes, and it is merged (colin,
   or as he delegates).
2. tova tags `vX.Y.Z` at main's tip. `release.yml` builds `field-viewer.wasm` twice with nix,
   checks the two builds are the same bytes, and publishes the wasm, its sha256 and the manifest
   template. The tree adds no new pins: its files are in the package.
3. A colinrozzi/host PR moves the pin (URL and sha256 in flake.nix) for `viewer-private`. Its VM
   test grows a check that `/personal/tree` is served behind the login. lux reviews; tova merges
   and deploys (`bin/deploy`). The same PR sets `viewer-private`'s `registrars` and `pinned`
   args; lux checks them against the keys colin's phone approved.

The tree goes only to `viewer-private` (`/personal`). The public viewer (`/`) could serve it too,
since it is the same package. Whether it should is colin's call, not this ticket's; by default
it's the same package, and the route is there.

## 12. The steps

After this document is approved, each step is a PR with its tests.

1. **Stream v1 in the viewer.** `docs/STREAM.md`; `hello`; `reset` on an unknown cursor;
   generated `assets.wisp`; the tree's routes, serving a placeholder page; the `registrars` and
   `pinned` args and `<base>/tree/trust`. test-viewer covers all
   of it.
2. **The model.** `event.js`, `graph.js`, `ids.js`, `machines.js`, `window.js`, with node tests.
3. **The layout.** `layout.js` (grow and thread), with node tests.
4. **The page.** `stream.js`, `view.js`, `app.js`, `tree.css`; generic machine cards; the
   end-to-end test and the performance checks. Release, and a host PR pinning it.
5. **Readers**, one PR each: ticket, PR, deploy.

Each of steps 1-4 is usable on its own and reviewable in one sitting.

## 13. Open questions

For colin and lux:

1. **Fixed-size cards with an open panel** (4.1) instead of cards that grow. This is the largest
   change in how it feels.
2. **The generic claims card first, readers later** (5.2). Until the ticket reader lands, a
   ticket's card lists its steps' claims rather than its counted status.
3. **The public viewer**: serve the tree at `/` too (section 11)? lux: fine, and every card there
   reads "claims", since `id/` isn't public (5.3).
4. **`hello` and `reset` in live.wisp** (6.5): a small experiment PR, separate from this ticket?
5. **Snapshot compression on server2** (6.4): in the front (hale) or in the viewer?
