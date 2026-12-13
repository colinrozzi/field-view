# Stream v1: how a page reads a field

Status: field-view v0.2.0 (experiment 0350). The design and its reasons are in colinrozzi/tree-view's
docs/TREE.md, section 6, reviewed by lux and approved by colin in field-view#5.
This page is the contract. A server that meets it can be read by any page that does:
field-view's viewer (`viewer.wisp`). experiment's `site/live.wisp` serves the same `ev` and `at`,
without `hello` and `reset`, and stays that way (colin, 12-12); a page that reads it works without
them.

`<base>` is the page's path for one field: `/personal`, or `/personal/f/sup`, or empty when a
viewer serves at `/`.

## 1. Requests

| request | answer |
|---|---|
| `GET <base>/live/snapshot` | `200`, `text/plain; charset=utf-8`, `Cache-Control: no-store`. A `hello` (2.1), every event so far as `ev`s, then one `at` with `more 1`. No Content-Length: the body ends when the connection closes |
| `GET <base>/live` | `200`, `text/event-stream`, `Cache-Control: no-store`. A `hello`, then every event after the cursor, then each new one as the node admits it |
| any other path under `<base>/live` | `404` |
| any method but GET | `405` |
| too many open streams | `503` (the viewer allows 16) |

**The cursor** comes from the `Last-Event-ID` header if it has one, else from the query's
`after=`. It is 64 lowercase hex: the id of an event on the node's seen chain (SPEC-node 8.5),
which isn't necessarily an event the page was sent. Anything else, `-` included, means from the
start.

## 2. Events

The body is SSE (the WHATWG EventSource format), and the snapshot uses the same text. Each event
ends with a blank line. Lines are separated by LF only.

### 2.1 `hello`

```
event: hello
data: stream 1
```

It comes first in every stream and every snapshot. `stream 1` is this spec. Later versions add
words after the number (for example `stream 1 blob`) for things a page may use if it knows them.
A page that gets a number it doesn't know says so and stops.

A page written before `hello` ignores it, since nobody listens for that name.

### 2.2 `ev`

```
event: ev
data: <id> <scope> <kind>
data: sig <128 hex>
data: field 1
data: author <64 hex>
...
```

The first data line is the event's id, scope and kind. The lines after it are the node's file for
the event (SPEC-node 2.5): `sig <hex>`, then the canonical text. There is one `data:` line per
line of the file, blank lines included, so joining them with LF gives the file back.

The server never sends:

- an event in `private/`;
- an event in a scope it doesn't serve;
- an event whose file, scope or kind holds a CR. In SSE a CR ends a line, so it could start a
  field of the stream.

### 2.3 `at`

```
event: at
id: <cursor>
data: <cursor> <more>
```

`at` is sent after each page of the node's seen chain. `more` is `1` while the server knows the
node has more, and `0` when it is caught up. `id:` sets the browser's `Last-Event-ID`, so an
automatic reconnect resumes there.

- **Caught up.** When there's nothing new, the server sends `data: <cursor|-> 0` with no `id:`.
- **The snapshot.** It ends with `more 1`, always. A page reads it, then opens the stream from its
  cursor, and says "catching up" until the stream says `0`.

### 2.4 `reset`

```
event: reset
data: -
```

The cursor isn't on this node's seen chain. That happens when a page keeps a cursor from another
field, or the node's store was started anew.

The server sends `reset` and closes the stream. The page forgets everything it keeps for this
`<base>` and starts again from the snapshot. A server that can't reach its node doesn't send
`reset`: an unreachable node isn't a node that lacks the cursor.

### 2.5 Keepalive

A comment line, `: ping`, then a blank line, at least every 25 seconds on an open stream.
Proxies in front (Caddy, colinrozzi/front, which closes after 120 s with no data) see traffic.

### 2.6 `pull`: catching up as a peer does (the word `pull`)

Two field nodes sync by pulling pages after a cursor (SPEC-node 8.5): `pull <after>` answers
`ok <n>\n` and n bytes, the payload `<cursor> <more>\n` and a page of records, each
`<id> <scope> <kind> <len>\n` and the event's file; the peer repeats from the new cursor until
`more` is 0, then follows what is new. A page catches up the same way, over https, with the same
framing, so the browser syncs like a peer and one spec serves both (colin, tova, 12-13). The server
passes the node's pages through almost as they are and does no work per line, so a big field comes
at the speed of the node and the network (server2's 132,000 events, 12-13).

A server whose `hello` says `stream 1 pull` also answers:

```
GET <base>/live/pull?after=<cursor|->&pages=<1..16>
```

**The body** is up to `pages` replies in the node's own framing, one after another, ending early
after a payload whose `more` is 0:

```
ok <n>\n<n bytes: "<cursor> <more>\n" then records "<id> <scope> <kind> <len>\n<file>">
```

The page asks again with the last payload's cursor while `more` is 1, then opens the stream (1)
from it for what is new. A cursor the node doesn't know is answered `409`, with the body
`err 14\nunknown cursor`, and the page starts over as for `reset` (2.4). Without `pull` in `hello`,
a page reads the snapshot as before.

**The response** (lux): `200`, `Content-Type: application/octet-stream`, `X-Content-Type-Options:
nosniff`, `Cache-Control: no-store` and the page's CSP. It is never served as anything a browser
renders: the records are raw event files, and anyone can write an event's body.

**What the server sends** is what the stream would send (2.2): the node's read door filters by
scope as for the stream, and the server still drops what it never sends (`private/`, scopes
outside its own, a file with a CR), framing the payload anew around what is left. No filtering
moves from the door to the server (lux).

**How the page reads it** (lux): by length, with bounds. A reply header must be exactly
`ok <n>` with n at most 4 MiB; a payload's first line exactly `<cursor|-> <0|1>`; a record header
exactly `<64 hex> <scope> <kind> <len>` with len at most 1 MiB and within its payload. On anything
else the page stops reading, keeps the pages it parsed whole, and goes on from the last whole
page's cursor. It never scans for a next header or trusts a length it hasn't checked.

## 3. Order and repeats

- **Order.** Events come in the node's seen order, which is the order it admitted them, never by
  their `time`. A parent the node holds comes before its children.
- **Missing parents.** A scope the server doesn't serve can hide a parent, so a page must accept
  an event whose parent never comes.
- **Repeats.** A reconnect can repeat up to a page of events. A page drops an `ev` whose id it
  already holds.

## 4. Not in v1

- **Writes.** Writing is a separate door with its own grants (tree-view's TREE.md section 8). On the desktop
  that is live.wisp's `POST <base>/live/send` and `/upload`, which aren't part of this spec.
- **Blobs.** A later word in `hello`. When it comes, a blob is served with `nosniff` and as an
  attachment, never inline as HTML or SVG.
- **Catching up as a peer**, in the node's own framing, is in v1 as an optional word, `pull` (2.6).
- **Windowed reads.** No "the events around X". A page keeps what it has read, in IndexedDB, and
  streams from its cursor (tree-view's TREE.md 6.4).
