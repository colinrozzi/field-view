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

The login is not the viewer's: Caddy guards `<base>/live*` with forward_auth to the private
site's `/personal/auth`, so the viewer never sees a cookie.
