# Changelog

## Unreleased (experiment 0365)

- Hosts: with a file `<dir>hosts` (one Host value a line, `# ` comments), the viewer answers only
  requests whose Host is listed and refuses any other, or none, with an empty `421 Misdirected
  Request`. That defends a loopback viewer with no login (field-node's `bin/field-node-local`)
  against DNS rebinding: a page from evil.example that points its name at 127.0.0.1 sends
  `Host: evil.example` (lux). Read at start; a line that isn't a host[:port] stops the start.
  Without the file, any Host, as before: server2's viewers run under the host's manifests and
  behind the front, unchanged.

## v0.1.3 (2026-12-13, experiment 0350)

- A node that calls unknown a cursor it handed out in this run (server2, 12-13: its read doors
  refused the seen events written before 0343 moved its store) no longer makes the viewer wipe its
  snapshot and reset pages in a loop (a core busy for hours). For such a cursor the viewer logs it
  (viewer/state/node-refused, at most a line a minute), stalls the snapshot or the page, and tries
  again on the minute tick;
  pull answers 503, not 409. A cursor from disk or an older run still starts over, as before.

## v0.1.2 (2026-12-13, experiment 0350)

- `pull` (STREAM.md 2.6): `GET <base>/live/pull?after=<cursor|->&pages=<1..16>` answers the node's
  pull replies in its own framing (`ok <n>` and the payload), filtered as the stream is and framed
  anew, so a page catches up as a peer does, at the speed of the node and the network. `hello` says
  `stream 1 pull`. An unknown cursor gets 409 and `err 14\nunknown cursor`. Served as
  application/octet-stream, nosniff, under the page's CSP (lux).

## v0.1.1 (2026-12-13, experiment 0350)

- The viewer stays responsive on a big field (remy, #6): the stream is cut into 16 KB pieces, and
  catch-up advances one connection per tick in round robin.

- The snapshot is kept across restarts (viewer-snap/key: its format, the node it reads, the scopes
  it serves), so a deploy doesn't rebuild a big field's snapshot from nothing (server2, 12-13). Any
  other key at start, or a node that calls the snapshot's cursor unknown, starts it anew (lux).

- Stream v1 (`docs/STREAM.md`): the stream and the snapshot start with `event: hello` /
  `data: stream 1`.
- A stream from a cursor the node answers `unknown cursor` (field-node, e.g. server2's read doors)
  is sent `event: reset` and closed, so the page starts over instead of waiting for good. Not
  asked with `get`, which a read door answers as missing for a seen event outside its scopes.

## v0.1.0 (experiment 0348)

The first release, for server2's web node (colinrozzi/host).

- `scopes`: a viewer serves every scope its node shares, or only those under its prefixes, on
  whole segments.
- `base` may be `/`: the page at `/`, the data at `/live` and `/live/snapshot`.
- Its own page at `<base>/`, with `app.js` and `app.css`, under a strict CSP.
- The package is bundled against `package/field-viewer.toml` (self, timer, filesystem, tcp), so
  it imports nothing else and evaluates nothing sent to it. Its state goes under `arg dir`
  (the template's `@STATE@` root and `@DIR@`, as field-node's), so it can run with its spawner's
  filesystem root.
- Built reproducibly by nix with theater-repl v0.1.88; released by tag.
