# field-view

A read-only viewer for a field: a Wisp actor pointed at one node, serving the snapshot and
event stream that colin's pages read, so the thread, tree and canvas views work on any field
at `/personal/f/<field>/...`. Experiment ticket 0266; milestone 1 is the sup field at
`/personal/f/sup`.

- `viewer.wisp`: the viewer (the read half of experiment's `site/live.wisp`). `GET <base>/live`
  (SSE from a cursor) and `GET <base>/live/snapshot`; nothing else, no writes. It never sends an
  event in `private/` or one whose text holds a CR, and serves at most 16 streams at once.
- `serve-viewer.wisp`: the start file; `viewer.conf` beside it gives `listen`, `node`, `base`.
- `viewer.toml.in`: its manifest: tcp to its node and its own listen address only, no key (it
  cannot sign), no process, no runtime, reads its own files and writes only its own state.
- `vendor/field`: the field library, pinned at v0.1.9 (b7aa4c8); the viewer uses `peer.wisp`.
- `tests/test-viewer`: end to end on a throwaway daemon, including what the manifest refuses.

### As one package (experiment 0290)

The viewer can also run as a bundled package: one wasm with its code built in, and one manifest,
with nothing of its code on disk.

- `package.sh`: builds `dist/field-viewer.wasm` with `theater-repl bundle` (wisp v0.1.58+),
  embedding `package-start.wisp`, `viewer.wisp` and the field library's `peer.wisp` and
  `paths.wisp`. The package carries that theater-repl's interpreter.
- `package-start.wisp`: its start file. `listen`, `node` and `base` come from the manifest's
  `initial_state` args, checked (loopback addresses, a base that is a path) before it starts.
- `viewer-package.toml.in`: its manifest, with the same grants as `viewer.toml.in`, except that
  its filesystem holds only its state (`viewer/`, `viewer-snap/`).
- `VIEWER_PACKAGE=dist/field-viewer.wasm tests/test-viewer` runs every check against the package
  (needs a theater-repl where `new --manifest` passes the manifest's `initial_state`, wisp #172).

The login is not the viewer's: Caddy guards `<base>/live*` with forward_auth to the private
site's `/personal/auth`, so the viewer never sees a cookie.
