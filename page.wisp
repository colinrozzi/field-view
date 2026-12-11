; page.wisp — the viewer's own page (experiment 0348): GET <base>/ (or <base>) serves PAGE-HTML,
; <base>/app.js and <base>/app.css its script and style, so a node with no site of its own can be
; read in a browser. The page reads <base>/live/snapshot, then follows <base>/live from the
; cursor it reached, and lists the events newest first: time, scope, kind, author (short) and
; body. Every piece of an event goes into the page as text (textContent), never as markup, and
; the CSP (PAGE-CSP) lets it load nothing but its own script, style and streams.
(module page
  (provide PAGE-HTML PAGE-JS PAGE-CSS PAGE-CSP)

  (define PAGE-CSP "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")

  (define PAGE-HTML "<!doctype html>
<html lang=\"en\">
<head>
<meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<title>Field</title>
<link rel=\"stylesheet\" href=\"app.css\">
<script src=\"app.js\" defer></script>
</head>
<body>
<header><h1>Field</h1><span id=\"status\">loading</span></header>
<ol id=\"events\"></ol>
</body>
</html>
")

  (define PAGE-CSS ":root { color-scheme: light dark; --fg: #1d1d1f; --bg: #fbfbfa; --muted: #6b6b70; --line: #e3e3e0; }
@media (prefers-color-scheme: dark) { :root { --fg: #e8e8e6; --bg: #18181a; --muted: #9a9aa0; --line: #2e2e32; } }
* { box-sizing: border-box; }
body { margin: 0 auto; max-width: 52rem; padding: 0 16px 3rem; font: 15px/1.45 system-ui, sans-serif; color: var(--fg); background: var(--bg); }
header { display: flex; align-items: baseline; justify-content: space-between; gap: 1rem; border-bottom: 1px solid var(--line); }
h1 { font-size: 1.2rem; margin: 1rem 0 .6rem; }
#status { color: var(--muted); font-size: .85rem; }
ol { list-style: none; margin: 0; padding: 0; }
li { padding: .7rem 0; border-bottom: 1px solid var(--line); }
.meta { display: flex; flex-wrap: wrap; gap: .2rem .8rem; color: var(--muted); font-size: .8rem; }
.scope { color: var(--fg); font-weight: 600; }
.body { margin: .35rem 0 0; white-space: pre-wrap; overflow-wrap: anywhere; font: inherit; }
")

  ; the script: no double quotes or backslashes, so it sits in a Wisp string as written
  (define PAGE-JS "'use strict';
(function () {
  var MAX = 500;
  var path = location.pathname;
  if (path.charAt(path.length - 1) !== '/') path = path + '/';
  var list = document.getElementById('events');
  var status = document.getElementById('status');
  var NL = String.fromCharCode(10);
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }
  // one event: its first data line is <id> <scope> <kind>, the rest its file
  function parse(data) {
    var nl = data.indexOf(NL);
    var head = (nl < 0 ? data : data.slice(0, nl)).split(' ');
    var file = nl < 0 ? '' : data.slice(nl + 1);
    var ev = { id: head[0], scope: head[1] || '', kind: head[2] || '', author: '', time: 0, body: '' };
    var lines = file.split(NL);
    for (var i = 0; i < lines.length; i++) {
      var l = lines[i];
      if (l.indexOf('author ') === 0) ev.author = l.slice(7);
      else if (l.indexOf('time ') === 0) ev.time = Number(l.slice(5));
      else if (l.indexOf('body ') === 0) { ev.body = lines.slice(i + 1).join(NL); break; }
    }
    return ev;
  }
  var seen = {};
  function show(data) {
    var ev = parse(data);
    if (!ev.id || seen[ev.id]) return;
    seen[ev.id] = 1;
    var li = el('li');
    var meta = el('div', 'meta');
    meta.appendChild(el('span', '', ev.time ? new Date(ev.time).toLocaleString() : ''));
    meta.appendChild(el('span', 'scope', ev.scope));
    meta.appendChild(el('span', '', ev.kind));
    meta.appendChild(el('span', '', ev.author.slice(0, 8)));
    li.appendChild(meta);
    li.appendChild(el('pre', 'body', ev.body));
    list.insertBefore(li, list.firstChild);
    while (list.children.length > MAX) list.removeChild(list.lastChild);
  }
  // SSE text (the snapshot) -> [name, data] per event
  function blocks(text) {
    var out = [];
    var parts = text.split(NL + NL);
    for (var i = 0; i < parts.length; i++) {
      var name = 'message', data = [], ls = parts[i].split(NL);
      for (var j = 0; j < ls.length; j++) {
        if (ls[j].indexOf('event: ') === 0) name = ls[j].slice(7);
        else if (ls[j].indexOf('data: ') === 0) data.push(ls[j].slice(6));
        else if (ls[j] === 'data:') data.push('');
      }
      if (data.length) out.push([name, data.join(NL)]);
    }
    return out;
  }
  function follow(after) {
    var es = new EventSource(path + 'live?after=' + encodeURIComponent(after));
    es.addEventListener('ev', function (e) { show(e.data); });
    es.addEventListener('at', function () { status.textContent = 'live'; });
    es.onerror = function () { status.textContent = 'reconnecting'; };
  }
  fetch(path + 'live/snapshot', { cache: 'no-store' }).then(function (r) {
    if (!r.ok) throw new Error(r.status);
    return r.text();
  }).then(function (text) {
    var at = '-';
    blocks(text).forEach(function (b) {
      if (b[0] === 'ev') show(b[1]);
      else if (b[0] === 'at') at = b[1].split(' ')[0];
    });
    status.textContent = 'live';
    follow(at);
  }).catch(function () { status.textContent = 'unavailable'; });
})();
")
)
