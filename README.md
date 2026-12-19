# field-view

A read-only viewer for a field: a Wisp actor pointed at one node, serving the snapshot and
event stream that colin's pages read, so the thread, tree and canvas views work on any field
at `/personal/f/<field>/...`. Experiment ticket 0266; milestone 1 is the sup field at
`/personal/f/sup`.

- `viewer.wisp`: the viewer (the read half of experiment's `site/live.wisp`). `GET <base>/live`
  (SSE from a cursor) and `GET <base>/live/snapshot`, and its own page; nothing else, no writes.
  It never sends an event in `private/` or one whose text holds a CR, and serves at most 16
  streams at once.
- `docs/STREAM.md`: stream v1, the contract between a viewer and the pages that read it (experiment
  0350): `hello` first, `ev`, `at`, and `reset` for a cursor the node doesn't know. A page catches up
  with `pull` (`<base>/live/pull`), the node's own pull replies, as a peer does. The pages
  themselves, the tree first, are colinrozzi/tree-view's.
- `page.wisp`: the page (experiment 0348), for a node with no site of its own. `GET <base>/` (or
  `<base>`) is the HTML, `<base>/app.js` and `<base>/app.css` its script and style. It reads the
  snapshot, then follows the stream, and lists the events newest first. Event text is only ever
  set as text, never markup, and every page response carries a CSP that loads nothing but its own
  script, style and streams.
- Hosts (experiment 0365): a file `<dir>hosts`, one Host value a line (`127.0.0.1:7873`,
  `localhost:7873`), makes the viewer answer only those and refuse any other Host, or none, with
  421: the defence against DNS rebinding for a viewer on loopback with no login in front of it.
  Without the file it answers any Host, as before (a host's viewers, behind the front).
- Scopes (experiment 0348): a viewer serves every scope its node shares (`*`), or only those
  under its prefixes, matched on whole segments (`pub` passes `pub` and `pub/a`, never
  `publicity`); a scope with an empty, `.` or `..` segment never passes. This is a second layer:
  a host gives a public viewer a node listener that shares only the public scopes.
- `serve-viewer.wisp`: the start file; `viewer.conf` beside it gives `listen`, `node`, `base`, and
  optionally `scopes` (every scope without it).
- `viewer.toml.in`: its manifest: tcp to its node and its own listen address only, no key (it
  cannot sign), no process, no runtime, reads its own files and writes only its own state.
- `vendor/field`: the field library, pinned at v0.1.9 (b7aa4c8); the viewer uses `peer.wisp`.
- `tests/test-viewer`: end to end on a throwaway daemon, including what the manifest refuses.

### As one package (experiment 0290, 0348)

The viewer runs as a bundled package: one wasm with its code built in, and one manifest, with
nothing of its code on disk.

- `package.sh`: builds `dist/field-viewer.wasm` with `theater-repl bundle --manifest
  package/field-viewer.toml`, embedding `package-start.wisp`, `viewer.wisp`, `page.wisp` and the
  field library's `peer.wisp` and `paths.wisp`. The package imports only what that manifest
  grants and exports no evaluate. It carries that theater-repl's interpreter.
- `package/field-viewer.toml`: the manifest template it is bundled against. A host writes its own
  from it, with the same handler types (self, timer, filesystem, tcp) and its @NAMES@ filled in:
  `@PACKAGE@`, `@STATE@` (the filesystem root, `/` under colinrozzi/root, as field-node's),
  `@DIR@` (the state directory under it, no leading or trailing `/`, e.g.
  `var/lib/host/viewer-public`; the restrict allows `/<dir>` alone), `@LISTEN@`, `@NODE@`,
  `@BASE@` and `@SCOPES@`.
- `package-start.wisp`: its start file. Its args are `listen` and `node` (`127.0.0.1:<port>`),
  `base` (`/`, or a path of plain characters not ending in `/`; with `/` the page is at `/` and
  the data at `/live` and `/live/snapshot`), `dir` (relative, ending in `/`, or `.`)
  and `scopes` (`*`, or prefixes `a,b/c`). Each is checked before it starts; a bad one stops the
  start.
- `VIEWER_PACKAGE=dist/field-viewer.wasm tests/test-viewer` runs every check against the package,
  then a second viewer for some scopes, one with base `/` and its state nested as under
  colinrozzi/root, and starts that its bad args refuse.

**Releases** are built by nix (`flake.nix`) with the theater-repl `WISP` names (v0.1.88, by its
published sha256) and the field library at vendor/field's commit. The same sources give the same
bytes: CI builds twice and compares. A tag `vX.Y.Z` pushed by colinrozzi publishes
`field-viewer.wasm`, its sha256 and `field-viewer.toml` (`.github/workflows/release.yml`).
Anyone can rebuild one with `nix build github:colinrozzi/field-view/vX.Y.Z#field-viewer`.

**Main builds** (experiment 0354): after `ci` passes on a push to main, `.github/workflows/publish.yml`
builds `field-viewer.wasm` from that commit the same way (twice, compared) and publishes it as
`field-viewer-<commit>.wasm` (the full 40-hex commit) in the standing prerelease `main-builds-2` (its first, `main-builds`, was made immutable and its tag can't be reused), never
replacing one. Its asset `latest` is one line, `<commit> field-viewer.wasm <sha256>`, for the newest
build; it moves only forward (to a commit that has the current one as an ancestor), so runs
finishing out of order can't move it back. The newest 30 builds are kept. server2's deployer
reads `latest` and deploys from it (colinrozzi/host, docs/0354-deployer.md), so a merge to main
ships. `nix build github:colinrozzi/field-view/<commit>#field-viewer` rebuilds one. Tags stay for milestones.

The login is not the viewer's: in front of it, Caddy (server3) or colinrozzi/front (server2)
checks colin's login before a private viewer's routes, so the viewer never sees a cookie.
