# Changelog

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
