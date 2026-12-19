; viewer.wisp — a field, read-only, for colin's browser (field-view, experiment ticket 0266).
; The read half of experiment's site/live.wisp, pointed at any node: an open page holds one
; Server-Sent Events connection here and gets every event the node shares after its cursor,
; then each new one as the node admits it. The page keeps the events and builds its own
; model; nothing here knows what a branch is. It writes nothing anywhere but its own state.
;
;   GET <base>/live?after=<cursor|->   (or a Last-Event-ID header, which the browser sends
;                                      when it reconnects)
;   GET <base>/live/snapshot           every event so far in one response, as the stream
;                                      sends them, ending with an "at" for the cursor they
;                                      reach, more 1: the stream says when the page is live
;   GET <base>, <base>/                the page (page.wisp, experiment 0348): reads the
;   GET <base>/app.js, <base>/app.css  snapshot, then the stream, and lists the events
;
; The stream and the snapshot are stream v1 (docs/STREAM.md, experiment 0350): each starts with
; a hello naming it, and a stream from a cursor the node doesn't know (field-node's "unknown
; cursor") is sent a reset and closed, so the page starts over instead of waiting for good.
;
; Anything else (another path, any method but GET) is refused. <base> is the page's path for
; this field, e.g. /personal/f/sup, or "/" (the page at /, the stream at /live); the node is its
; address, e.g. 127.0.0.1:7820.
;
; Scopes (experiment 0348): a viewer serves every scope the node shares ("*"), or only the scopes
; under its prefixes, on whole segments ("pub" passes pub and pub/a, never publicity), and never
; a scope with an empty, "." or ".." segment. This is the second layer: on a host, a viewer
; serving the public without a login reads a node listener that shares only those scopes.
;
; The login is Caddy's, before a request reaches here (forward_auth to the private site's
; /personal/auth): the viewer never sees a cookie, holds no key and cannot sign (its manifest
; grants no key and tcp to its node only; tests/test-viewer checks both).
;
; What it never sends: an event in private/ (the node doesn't share them; the viewer drops
; them too), or one whose text holds a CR (a line end in SSE, so it could forge a field of
; the stream). At most MAX-STREAMS pages stream at once; one more is refused with 503.
;
; Hosts (experiment 0365): with a file <dir>hosts listing the Host values it answers to, one a line
; ("127.0.0.1:7873", "localhost:7873"; # comments and blank lines ignored), a request with any
; other Host, or none, is refused with 421 before anything else is read. That is the defence
; against DNS rebinding: a page from evil.example that points its own name at 127.0.0.1 can
; reach a loopback viewer, but its requests say Host: evil.example. Read once, at start; a line
; that isn't a host[:port] stops the start. With no file (or an empty one), any Host, as before:
; on a host the front's route and login stand before the viewer, and its manifest is the host's.
;
; State, per connection, in <dir>viewer/<cid> (dir: viewer-start's, "" in a session): "head" while the request is coming in, then
; "at <cursor>" once streaming, or "snap <k>" while sending a snapshot. viewer/state/ holds
; the config (node, base) and the viewer's own files; viewer-snap/ the snapshot's chunks.
(module viewer
  (provide viewer-connection viewer-data viewer-closed viewer-tick viewer-start)
  (require peer "vendor/field/peer.wisp")
  (require page "./page.wisp")

  ; node pages per client per wake: more than this can run past one evaluation's step
  ; limit; the catchup timer sends the rest 50 ms later
  (define PAGES 1)
  (define MAX-STREAMS 16)
  (define GAP 60)
  (define b-nl (string-ref "\n" 0))
  (define b-cr (string-ref "\r" 0))
  (define b-space (string-ref " " 0))
  (define b-amp (string-ref "&" 0))
  (define b-comma (string-ref "," 0))

  (define split-from (lambda (s b i acc)
    (let (j (string-index s b i))
      (let (end (if (< j 0) (string-len s) j))
        (let (acc2 (if (< i end) (list-push acc (substring s i end)) acc))
          (if (< j 0) acc2 (split-from s b (+ j 1) acc2)))))))
  (define has-prefix (lambda (s p)
    (if (< (string-len s) (string-len p)) 0 (string=? (substring s 0 (string-len p)) p))))
  (define not-str= (lambda (a b) (if (string=? a b) 0 1)))
  (define find-str (lambda (s pat i)
    (if (< (string-len s) (+ i (string-len pat))) -1
      (if (string=? (substring s i (+ i (string-len pat))) pat) i (find-str s pat (+ i 1))))))
  (define digits-from (lambda (s i acc)
    (if (= i (string-len s)) acc
      (let (d (- (s32 (string-ref s i)) 48))
        (if (or (< d 0) (< 9 d)) acc (digits-from s (+ i 1) (+ (* acc 10) d)))))))
  ; DIR: 0 the directory every state path is under ("" in a session; a package's arg dir, e.g.
  ; "var/lib/host/viewer-public/", when its filesystem root is its spawner's "/"), 1 the scopes
  ; it serves: 2 its prefixes, unless 1 says every scope the node shares ("*", viewer-start)
  (define DIR (vector "" 1 (list)))
  (define in (lambda (p) (string-append (vector-ref DIR 0) p)))
  (define f-exists (lambda (p) (fs-exists (in p))))
  (define f-read-text (lambda (p) (fs-read-text (in p))))
  (define f-write (lambda (p t) (fs-write (in p) t)))
  (define f-append (lambda (p t) (fs-append (in p) t)))
  (define f-delete (lambda (p) (fs-delete (in p))))
  (define f-rename (lambda (a b) (fs-rename (in a) (in b))))
  (define f-list (lambda (p) (fs-list (in p))))
  (define f-mkdir (lambda (p) (fs-mkdir (in p))))
  (define exists? (lambda (p) (match (f-exists p) ((ok b) (if b 1 0)) ((err e) 0))))
  ; a non-negative integer -> decimal text (live gets this from store.wisp, which the viewer doesn't load)
  (define num->str (lambda (n)
    (if (< n 10) (substring "0123456789" n (+ n 1))
      (string-append (num->str (/ n 10)) (num->str (- n (* 10 (/ n 10))))))))

  ; ── the config ────────────────────────────────────────────────────────
  (define CONF-NODE "viewer/state/node")
  (define CONF-BASE "viewer/state/base")
  (define conf (lambda (p) (match (f-read-text p) ((ok t) t) ((err e) ""))))
  (define NODE (lambda () (conf CONF-NODE)))
  ; the request target, without its query, is exactly <base>/live<rest>
  (define target-path (lambda (t) (let (q (string-index t (string-ref "?" 0) 0)) (if (< q 0) t (substring t 0 q)))))
  (define is-path (lambda (target rest) (string=? (target-path target) (string-append (conf CONF-BASE) "/live" rest))))

  (define path (lambda (cid) (string-append "viewer/" cid)))
  (define state (lambda (cid) (match (f-read-text (path cid)) ((ok t) t) ((err e) ""))))

  ; ── the request ───────────────────────────────────────────────────────
  (define header (lambda (head name)
    (let (i (find-str head (string-append "\r\n" name ":") 0))
      (if (< i 0) ""
        (let (s (+ i (+ 3 (string-len name))))
          (let (e (find-str head "\r\n" s))
            (trim-left (substring head s (if (< e 0) (string-len head) e)))))))))
  (define trim-left (lambda (s)
    (if (and (< 0 (string-len s)) (= (string-ref s 0) b-space)) (trim-left (substring s 1 (string-len s))) s)))
  (define header-any (lambda (head a b) (let (v (header head a)) (if (string=? v "") (header head b) v))))

  ; a cursor is 64 hex characters, or "" for the start
  (define hex-ok (lambda (t i)
    (if (= i (string-len t)) 1
      (let (n (s32 (string-ref t i)))
        (if (or (and (<= 48 n) (<= n 57)) (and (<= 97 n) (<= n 102))) (hex-ok t (+ i 1)) 0)))))
  (define cursor-ok (lambda (c) (if (and (= (string-len c) 64) (= (hex-ok c 0) 1)) c "")))
  (define query-after (lambda (target) (query-param target "after")))
  ; the value of name= in the target's query, or ""
  (define query-param (lambda (target name)
    (let (q (string-index target (string-ref "?" 0) 0))
      (if (< q 0) ""
        (let (i (find-str target (string-append name "=") q))
          (if (< i 0) ""
            (let (e (string-index target b-amp i))
              (substring target (+ i (+ 1 (string-len name))) (if (< e 0) (string-len target) e)))))))))

  ; the page (page.wisp): <base>, <base>/, <base>/app.js and <base>/app.css
  (define is-page (lambda (target rest) (string=? (target-path target) (string-append (conf CONF-BASE) rest))))
  (define send-page (lambda (cid type body)
    (begin
      (page-send cid (string-append "HTTP/1.1 200 OK\r\nContent-Type: " type "; charset=utf-8\r\nContent-Length: "
        (num->str (string-len body)) "\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
        "Content-Security-Policy: " PAGE-CSP "\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n" body) "page")
      (f-delete (path cid))
      (tcp-close cid)
      "page")))
  ; stream v1's first event (docs/STREAM.md 2.1), in every stream and snapshot
  (define HELLO "event: hello\ndata: stream 1 pull\n\n")
  (define refuse (lambda (cid status)
    (begin
      (tcp-send cid (string-append "HTTP/1.1 " status "\r\nContent-Length: 0\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"))
      (f-delete (path cid))
      (tcp-close cid)
      "refused")))

  ; the pages streaming or pulling (both count to MAX-STREAMS)
  (define streaming-count (lambda (cs n)
    (if (null? cs) n (streaming-count (cdr cs) (if (or (= (has-prefix (state (car cs)) "at ") 1) (= (has-prefix (state (car cs)) "pull ") 1)) (+ n 1) n)))))

  ; ── hosts (see the top) ───────────────────────────────────────────────
  ; the Host values from <dir>hosts, or () for any
  (define HOSTS (vector (list)))
  (define host-char? (lambda (c)
    (or (and (< 47 c) (< c 59)) (or (and (< 96 c) (< c 123)) (or (and (< 64 c) (< c 91)) (or (= c 45) (or (= c 46) (or (= c 91) (= c 93)))))))))
  (define host-ok? (lambda (h i)
    (if (= i (string-len h)) 1 (if (host-char? (s32 (string-ref h i))) (host-ok? h (+ i 1)) 0))))
  (define strip-cr (lambda (l)
    (if (and (< 0 (string-len l)) (= (s32 (string-ref l (- (string-len l) 1))) 13)) (substring l 0 (- (string-len l) 1)) l)))
  ; the file's lines -> its hosts, or an error naming the first bad line
  (define parse-hosts (lambda (ls acc)
    (if (null? ls) acc
      (let (l (trim-left (strip-cr (car ls))))
        (if (or (= (string-len l) 0) (string=? (substring l 0 1) "#")) (parse-hosts (cdr ls) acc)
          (if (= (host-ok? l 0) 0) (error (string-append "hosts: not a host[:port]: " l))
            (parse-hosts (cdr ls) (cons l acc))))))))
  (define read-hosts (lambda ()
    (match (f-read-text "hosts")
      ((ok t) (parse-hosts (to-cons (split-from t b-nl 0 (list))) (list)))
      ((err e) (list)))))
  (define member? (lambda (x xs) (if (null? xs) 0 (if (string=? x (car xs)) 1 (member? x (cdr xs))))))
  (define host-allowed? (lambda (head)
    (if (null? (vector-ref HOSTS 0)) 1 (member? (header-any head "Host" "host") (vector-ref HOSTS 0)))))

  (define begin-stream (lambda (cid head)
    (let (line (substring head 0 (let (e (find-str head "\r\n" 0)) (if (< e 0) (string-len head) e))))
      (let (w (split-from line b-space 0 (list)))
        (if (= (host-allowed? head) 0) (refuse cid "421 Misdirected Request")
        (if (or (< (length w) 2) (not-str= (list-get w 0) "GET")) (refuse cid "405 Method Not Allowed")
        (if (= (is-page (list-get w 1) "") 1) (send-page cid "text/html" PAGE-HTML)
        (if (= (is-page (list-get w 1) "/") 1) (send-page cid "text/html" PAGE-HTML)
        (if (= (is-page (list-get w 1) "/app.js") 1) (send-page cid "text/javascript" PAGE-JS)
        (if (= (is-page (list-get w 1) "/app.css") 1) (send-page cid "text/css" PAGE-CSS)
        (if (= (is-path (list-get w 1) "/snapshot") 1) (begin-snapshot cid)
        (if (= (is-path (list-get w 1) "/pull") 1)
          (if (<= MAX-STREAMS (streaming-count (clients) 0)) (refuse cid "503 Service Unavailable") (begin-pull cid (list-get w 1)))
        (if (= (is-path (list-get w 1) "") 0) (refuse cid "404 Not Found")
        (if (<= MAX-STREAMS (streaming-count (clients) 0)) (refuse cid "503 Service Unavailable")
          (let (from (let (l (cursor-ok (header-any head "Last-Event-ID" "last-event-id")))
                       (if (string=? l "") (cursor-ok (query-after (list-get w 1))) l)))
            (begin
              (tcp-send cid (string-append
                "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n"
                "X-Content-Type-Options: nosniff\r\nX-Accel-Buffering: no\r\nConnection: keep-alive\r\n\r\n: hello\n\n" HELLO))
              (f-write (path cid) (string-append "at " from))
              (set-interval "catchup" GAP)
              "streaming"))))))))))))))))

  ; ── streaming ─────────────────────────────────────────────────────────
  ; one pull record "<id> <scope> <kind> <len>\n<file>" -> SSE text, or "" for one the viewer
  ; never sends: in private/, or with a CR anywhere (an SSE line end, so its text could start
  ; a field of the stream; the page parses data lines, never markup, and escapes what it shows)
  ; a scope of plain segments: none empty, "." or ".."
  (define plain-segments (lambda (s)
    (let (parts (split-keep s (string-ref "/" 0) 0 (list)))
      (all-plain (to-cons parts)))))
  (define all-plain (lambda (ps)
    (if (null? ps) 1
      (if (or (string=? (car ps) "") (or (string=? (car ps) ".") (string=? (car ps) ".."))) 0 (all-plain (cdr ps))))))
  ; split, keeping empty parts (split-from drops them)
  (define split-keep (lambda (s b i acc)
    (let (j (string-index s b i))
      (if (< j 0) (list-push acc (substring s i (string-len s)))
        (split-keep s b (+ j 1) (list-push acc (substring s i j)))))))
  ; whether scope s is under prefix p (no trailing /) on a whole segment: p itself or p/...
  (define under (lambda (s p) (or (string=? s p) (has-prefix s (string-append p "/")))))
  (define under-any (lambda (s ps) (if (null? ps) 0 (if (under s (car ps)) 1 (under-any s (cdr ps))))))
  ; the viewer's own scope filter, a second layer behind the node's listener: "*" passes every
  ; scope, a list only a plain scope under one of its prefixes
  (define scope-served (lambda (s)
    (if (= (vector-ref DIR 1) 1) 1 (if (= (plain-segments s) 0) 0 (under-any s (vector-ref DIR 2))))))
  ; the scopes arg: "*", or prefixes joined by ",", each plain segments with at most one
  ; trailing / (dropped) -> (list) for "*", the prefixes, or (list "") if it is malformed
  (define parse-scopes (lambda (text)
    (if (string=? text "*") (list)
      (check-prefixes (to-cons (split-keep text b-comma 0 (list))) (list)))))
  (define check-prefixes (lambda (ps acc)
    (if (null? ps) acc
      (let (p (let (q (car ps)) (if (and (< 1 (string-len q)) (= (string-ref q (- (string-len q) 1)) (string-ref "/" 0))) (substring q 0 (- (string-len q) 1)) q)))
        (if (= (plain-segments p) 0) (list "") (check-prefixes (cdr ps) (cons p acc)))))))
  (define sendable (lambda (w file)
    (if (= (has-prefix (list-get w 1) "private/") 1) 0
    (if (= (scope-served (list-get w 1)) 0) 0
      (if (or (<= 0 (string-index file b-cr 0)) (<= 0 (string-index (list-get w 1) b-cr 0)) (<= 0 (string-index (list-get w 2) b-cr 0))) 0 1)))))
  (define sse-event (lambda (w file)
    (if (= (sendable w file) 0) ""
      (string-append "event: ev\ndata: " (list-get w 0) " " (list-get w 1) " " (list-get w 2) "\n"
                     (data-lines file 0 "") "\n"))))
  ; every line of text from i as "data: <line>\n", blank ones too (a bare blank line would
  ; end the SSE event early)
  (define data-lines (lambda (text i out)
    (if (> i (string-len text)) out
      (let (j (string-index text b-nl i))
        (let (end (if (< j 0) (string-len text) j))
          (let (out2 (string-append out "data: " (substring text i end) "\n"))
            (if (< j 0) out2 (data-lines text (+ j 1) out2))))))))

  ; the records of a pull payload p from i, as SSE text handed to f in pieces of about PIECE
  ; bytes -> the bytes handed over. A page of a big field is a megabyte or more: appending each
  ; event to one string copied it again every time (quadratic), and one tick held the viewer for
  ; seconds, so every request waited (server3, 12-05). Pieces keep each append small.
  (define PIECE 16384)
  (define records-to (lambda (p i buf f n)
    (let (j (if (>= i (string-len p)) -1 (string-index p b-nl i)))
      (if (< j 0) (begin (if (< 0 (string-len buf)) (f buf) 0) (+ n (string-len buf)))
        (let (w (split-from (substring p i j) b-space 0 (list)))
          (let (end (if (< (length w) 4) -1 (+ (+ j 1) (digits-from (list-get w 3) 0 0))))
            (if (or (< end 0) (< (string-len p) end)) (begin (if (< 0 (string-len buf)) (f buf) 0) (+ n (string-len buf)))
              (let (b2 (string-append buf (sse-event w (substring p (+ j 1) end))))
                (if (< PIECE (string-len b2)) (begin (f b2) (records-to p end "" f (+ n (string-len b2))))
                  (records-to p end b2 f n))))))))))
  ; Every send to a page goes through page-send; one that fails is logged to DROPS-FILE as
  ; "<unix s> <cid> <bytes> <what>: <error>" and the page is forgotten -> 1 sent, 0 dropped
  (define DROPS-FILE "viewer/state/drops")
  (define DROPS-MAX 65536)
  (define page-send (lambda (cid text what)
    (match (tcp-send cid text)
      ((ok n) 1)
      ((err e)
        (begin
          (match (f-read-text DROPS-FILE)
            ((ok t) (if (< DROPS-MAX (string-len t)) (begin (f-delete (string-append DROPS-FILE ".old")) (f-rename DROPS-FILE (string-append DROPS-FILE ".old"))) 0))
            ((err x) 0))
          (f-append DROPS-FILE (string-append (num->str (s32 (/ (now) 1000u64))) " " cid " " (num->str (string-len text)) " " what ": " e "\n"))
          (f-delete (path cid))
          0)))))

  ; a cursor the node doesn't know (field-node answers "unknown cursor": its store was started anew,
  ; or the page kept another field's): the page is told to start over (STREAM.md 2.4), and the
  ; stream ends. Not asked with get: a read door answers a seen event outside its scopes as
  ; missing, so every cursor would look unknown there. A node of the field library before
  ; field-node answers such a cursor as caught up, and gets no reset.
  ; The cursors this viewer handed out in this run (to pages, and as its snapshot's): the node called
  ; one of them unknown only by contradicting itself, not because its store started anew (server2,
  ; 12-13: its read doors refused their own cursors in the old part of its chain, and the viewer
  ; wiped its snapshot and reset its pages in a loop, a core busy for hours). So for one of these
  ; the viewer never resets or wipes: it logs it (REFUSED-FILE), stalls that page or the snapshot,
  ; and tries again on the minute tick. At most ISSUED-MAX are kept; past that the map starts over,
  ; which at worst lets one more reset through.
  ; 0 the map (cursor -> 1), 1 how many it holds
  (define ISSUED (vector (hash-map) 0))
  (define ISSUED-MAX 4096)
  (define issue (lambda (c)
    (if (or (string=? c "") (string=? c "-")) 0
      (begin
        (if (<= ISSUED-MAX (vector-ref ISSUED 1)) (begin (vector-set! ISSUED 0 (hash-map)) (vector-set! ISSUED 1 0)) 0)
        (match (map-get (vector-ref ISSUED 0) c)
          ((some x) 0)
          ((none) (begin (map-set! (vector-ref ISSUED 0) c 1) (vector-set! ISSUED 1 (+ 1 (vector-ref ISSUED 1))))))))))
  (define issued? (lambda (c) (match (map-get (vector-ref ISSUED 0) c) ((some x) 1) ((none) 0))))
  (define REFUSED-FILE "viewer/state/node-refused")
  ; at most one line a minute, with how many refusals it held back since the last (lux: a page or
  ; anyone asking pull again and again with such a cursor must not make a write per request)
  (define REFUSED-AT (vector 0 0))   ; 0 the unix second of the last line, 1 refusals held back since
  (define refused (lambda (what c)
    (let (t (s32 (/ (now) 1000u64)))
      (if (< (- t (vector-ref REFUSED-AT 0)) 60)
        (begin (vector-set! REFUSED-AT 1 (+ 1 (vector-ref REFUSED-AT 1))) "refused")
        (begin
          (match (f-read-text REFUSED-FILE)
            ((ok x) (if (< DROPS-MAX (string-len x)) (begin (f-delete (string-append REFUSED-FILE ".old")) (f-rename REFUSED-FILE (string-append REFUSED-FILE ".old"))) 0))
            ((err x) 0))
          (f-append REFUSED-FILE (string-append (num->str t) " " what " " c
            (if (< 0 (vector-ref REFUSED-AT 1)) (string-append " (and " (num->str (vector-ref REFUSED-AT 1)) " more held back)") "") "\n"))
          (vector-set! REFUSED-AT 0 t)
          (vector-set! REFUSED-AT 1 0)
          "refused")))))
  (define reset-page (lambda (cid)
    (begin
      (page-send cid "event: reset\ndata: -\n\n" "reset")
      (f-delete (path cid))
      (tcp-close cid)
      "reset")))

  ; send cid what the node has after its cursor, up to n pages -> "more", "done" or "dropped"
  (define pump (lambda (cid node after n)
    (let (f (peer-request node (string-append "pull " (if (string=? after "") "-" after) "\n")))
      (if (= (list-get f 0) 0)
        (if (not-str= (list-get f 1) "unknown cursor") "done"
          (if (= (issued? after) 1) (begin (page-send cid ": the node refused its own cursor\n\n" "stream") (refused "stream" after) "done")
            (reset-page cid)))
        (let (p (list-get f 1))
          (let (j (string-index p b-nl 0))
            (let (head (split-from (substring p 0 j) b-space 0 (list)))
              (let (cursor (begin (issue (list-get head 0)) (list-get head 0)))
                (if (or (string=? cursor "-") (string=? cursor after))
                  (begin (page-send cid (string-append "event: at\ndata: " (if (string=? after "") "-" after) " 0\n\n") "stream") "done")
                  (if (= (begin (records-to p (+ j 1) "" (lambda (piece) (if (string=? (state cid) "") 0 (page-send cid piece "stream"))) 0)
                             (if (string=? (state cid) "") 0 (page-send cid (string-append "event: at\nid: " cursor "\ndata: " cursor " " (list-get head 1) "\n\n") "stream"))) 0) "dropped"
                    (begin
                      (f-write (path cid) (string-append "at " cursor))
                      (if (string=? (list-get head 1) "1")
                        (if (< 1 n) (pump cid node cursor (- n 1)) "more")
                        "sent"))))))))))))

  ; ── the snapshot ──────────────────────────────────────────────────────
  ; viewer-snap/<k> are chunks of SSE text, about CHUNK bytes each, oldest first;
  ; viewer-snap/<k>.at is the cursor after chunk k's last event; viewer-snap/state is
  ; "<k> <bytes>", the chunk being filled. A snapshot goes out one chunk per wake.
  ; viewer-snap/key is what it was built from (snap-key). It is kept across restarts while the key
  ; is the same, so a restart (a deploy) doesn't rebuild a big field's snapshot from nothing
  ; (server2's whole field, 12-13); any other key, or a node that calls its cursor unknown, starts
  ; it anew (lux: it never serves what the node or the scopes no longer give it).
  (define CHUNK 16384)
  (define SNAP "viewer-snap")
  (define snap-state (lambda ()
    (match (f-read-text (string-append SNAP "/state"))
      ((ok t) (let (i (string-index t b-space 0)) (list (digits-from t 0 0) (digits-from t (+ i 1) 0))))
      ((err e) (list 0 0)))))
  (define chunk-path (lambda (k) (string-append SNAP "/" (num->str k))))
  ; small files are replaced whole: written to a .tmp beside them and renamed over
  (define put (lambda (p text)
    (let (t (string-append p ".tmp"))
      (match (f-write t text)
        ((err e) (put-failed p "write"))
        ((ok x) (match (f-rename t p) ((ok y) "ok") ((err e) (put-failed p "rename"))))))))
  (define put-failed (lambda (p step)
    (begin (f-append "viewer/state/put-failed" (string-append p ": the " step " failed\n")) "failed")))
  (define chunk-at (lambda (k) (match (f-read-text (string-append (chunk-path k) ".at")) ((ok t) t) ((err e) ""))))
  (define snap-at (lambda () (let (st (snap-state)) (chunk-at (list-get st 0)))))
  ; append what the node has after the snapshot's cursor, up to n pages -> "more", "done", or
  ; "anew" when the node calls the cursor unknown (another node, or its store started anew): the
  ; snapshot is dropped and built again from the start
  (define grow (lambda (node after n)
    (let (f (peer-request node (string-append "pull " (if (string=? after "") "-" after) "\n")))
      (if (= (list-get f 0) 0)
        (if (not-str= (list-get f 1) "unknown cursor") "done"
          ; a cursor this run got from the node: don't wipe (see ISSUED); one from disk: start anew
          (if (= (issued? after) 1) (refused "snapshot" after) (begin (snap-anew) "anew")))
        (let (p (list-get f 1))
          (let (j (string-index p b-nl 0))
            (let (head (split-from (substring p 0 j) b-space 0 (list)))
              (let (cursor (list-get head 0))
                (if (or (string=? cursor "-") (string=? cursor after)) "done"
                  (begin
                    (snap-append-page p (+ j 1) cursor)
                    (if (string=? (list-get head 1) "1")
                      (if (< 1 n) (grow node cursor (- n 1)) "more")
                      "done")))))))))))
  ; a page's events onto the newest chunk (a new one past CHUNK bytes) in pieces, then its cursor
  ; and the state once: the events go in before the cursor moves, as snap-append's
  (define snap-append-page (lambda (p i at)
    (let (st (begin (issue at) (snap-state)))
      (let (k (if (< CHUNK (list-get st 1)) (+ (list-get st 0) 1) (list-get st 0)))
        (let (n (records-to p i "" (lambda (piece) (f-append (chunk-path k) piece)) 0))
          (begin
            (put (string-append (chunk-path k) ".at") at)
            (put (string-append SNAP "/state") (string-append (num->str k) " "
              (num->str (+ n (if (= k (list-get st 0)) (list-get st 1) 0)))))))))))
  (define snap-advance (lambda ()
    (match (tcp-connect (NODE))
      ((err e) "node unreachable")
      ((ok node)
        (let (r (grow node (snap-at) PAGES))
          (begin (tcp-close node) (if (or (string=? r "more") (string=? r "anew")) (set-interval "snap" GAP) 0) r))))))
  ; GET <base>/live/snapshot: the head now, then the chunks (snap-next). No Content-Length:
  ; the response ends when the connection closes.
  (define begin-snapshot (lambda (cid)
    (begin
      (tcp-send cid (string-append "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n" HELLO))
      (f-write (path cid) "snap 0")
      (set-interval "snapout" 20)
      "snapshot")))
  ; "snapout": one chunk to the first client still waiting for its snapshot, one per wake in all
  (define snap-next (lambda (cs)
    (if (null? cs) "no snapshots"
      (let (st (state (car cs)))
        (if (= (has-prefix st "snap ") 1)
          (begin (send-chunk (car cs) (digits-from st 5 0)) (set-interval "snapout" 20) "sent")
          (snap-next (cdr cs)))))))
  ; chunk k; after the last, an "at" for its cursor (more 1: the stream says when the page
  ; is live), and close
  (define send-chunk (lambda (cid k)
    (let (st (snap-state))
      (let (text (match (f-read-text (chunk-path k)) ((ok t) t) ((err e) "")))
        (let (at (chunk-at k))
          (if (= (page-send cid text "snapshot") 0) "dropped"
            (if (< k (list-get st 0))
              (begin (f-write (path cid) (string-append "snap " (num->str (+ k 1)))) "more")
              (begin
                (page-send cid (string-append "event: at\n" (if (string=? at "") "" (string-append "id: " at "\n"))
                                              "data: " (if (string=? at "") "-" at) " 1\n\n") "snapshot")
                (f-delete (path cid))
                (tcp-close cid)
                "done"))))))))

  ; ── pull: catching up as a peer does (docs/STREAM.md 2.6) ─────────────
  ; GET <base>/live/pull?after=<cursor|->&pages=<1..16>: up to that many of the node's pull replies,
  ; in its own framing ("ok <n>\n" and the payload), each payload's records filtered as the stream's
  ; (sendable) and framed anew. The first page is pulled at once, so a cursor the node calls unknown
  ; gets 409 before any head; each further page is one pull a "pullout" tick (state "pull <cursor>
  ; <pages left>"), so no evaluation runs past its step limit. The response ends after a payload
  ; whose more is 0, or after the pages asked for.
  (define PULL-MAX 16)
  ; the records of payload p from i that the stream would send -> (list pieces bytes), each piece a
  ; record's header line and file, as the node sent them
  (define kept-records (lambda (p i pieces n)
    (let (j (if (>= i (string-len p)) -1 (string-index p b-nl i)))
      (if (< j 0) (list pieces n)
        (let (w (split-from (substring p i j) b-space 0 (list)))
          (let (end (if (< (length w) 4) -1 (+ (+ j 1) (digits-from (list-get w 3) 0 0))))
            (if (or (< end 0) (< (string-len p) end)) (list pieces n)
              (if (= (sendable w (substring p (+ j 1) end)) 1)
                (kept-records p end (list-push pieces (substring p i end)) (+ n (- end i)))
                (kept-records p end pieces n)))))))))
  ; one pull from after -> (list "ok" reply cursor more), (list "unknown"), or (list "err" why)
  (define pull-page (lambda (node after)
    (let (f (peer-request node (string-append "pull " (if (string=? after "") "-" after) "\n")))
      (if (= (list-get f 0) 0)
        (if (string=? (list-get f 1) "unknown cursor") (list "unknown") (list "err" (list-get f 1)))
        (let (p (list-get f 1))
          (let (j (string-index p b-nl 0))
            (if (< j 0) (list "err" "no page head")
              (let (head (split-from (substring p 0 j) b-space 0 (list)))
                (let (kr (kept-records p (+ j 1) (list) 0))
                  (let (first (string-append (list-get head 0) " " (list-get head 1) "\n"))
                    (list "ok" (cons (string-append "ok " (num->str (+ (string-len first) (list-get kr 1))) "\n" first) (to-cons (list-get kr 0)))
                          (list-get head 0) (list-get head 1))))))))))))
  ; send a reply's pieces (a cons list) -> 1, or 0 if a send failed (the page is forgotten)
  (define send-pieces (lambda (cid ps)
    (if (null? ps) 1 (if (= (page-send cid (car ps) "pull") 0) 0 (send-pieces cid (cdr ps))))))
  (define pull-done (lambda (cid) (begin (f-delete (path cid)) (tcp-close cid) "pulled")))
  (define begin-pull (lambda (cid target)
    (let (from (cursor-ok (query-param target "after")))
      (let (pages (let (n (digits-from (query-param target "pages") 0 0)) (if (< n 1) 1 (if (< PULL-MAX n) PULL-MAX n))))
        (match (tcp-connect (NODE))
          ((err e) (refuse cid "503 Service Unavailable"))
          ((ok node)
            (let (r (pull-page node from))
              (begin
                (tcp-close node)
                (if (and (string=? (list-get r 0) "unknown") (= (issued? from) 1))
                  (begin (refused "pull" from) (refuse cid "503 Service Unavailable"))
                (if (string=? (list-get r 0) "unknown")
                  (begin
                    (tcp-send cid "HTTP/1.1 409 Conflict\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: 21\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\nerr 14\nunknown cursor")
                    (pull-done cid))
                (if (string=? (list-get r 0) "err") (refuse cid "502 Bad Gateway")
                  (begin
                    (tcp-send cid (string-append "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\n"
                      "X-Content-Type-Options: nosniff\r\nContent-Security-Policy: " PAGE-CSP "\r\nConnection: close\r\n\r\n"))
                    (pull-sent cid r (- pages 1))))))))))))))
  ; after a reply went out: close if it was the last, else wait for the next pullout tick
  (define pull-sent (lambda (cid r left)
    (if (= (begin (issue (list-get r 2)) (send-pieces cid (list-get r 1))) 0) "dropped"
      (if (or (< left 1) (not-str= (list-get r 3) "1") (string=? (list-get r 2) "-")) (pull-done cid)
        (begin (f-write (path cid) (string-append "pull " (list-get r 2) " " (num->str left))) (set-interval "pullout" GAP) "pulling")))))
  ; "pullout": one page to the first page still pulling, one per tick in all
  (define pull-next (lambda (cs)
    (if (null? cs) "no pulls"
      (let (st (state (car cs)))
        (if (= (has-prefix st "pull ") 1)
          (let (w (split-from st b-space 0 (list)))
            (match (tcp-connect (NODE))
              ((err e) (begin (set-interval "pullout" GAP) "node unreachable"))
              ((ok node)
                (let (r (pull-page node (list-get w 1)))
                  (begin
                    (tcp-close node)
                    (if (not-str= (list-get r 0) "ok") (pull-done (car cs))
                      (pull-sent (car cs) r (- (digits-from (list-get w 2) 0 0) 1))))))))
          (pull-next (cdr cs)))))))

  ; the connections: the files in viewer/ (viewer/state/ is the viewer's own, not one)
  (define file-names (lambda (es i acc)
    (if (>= i (length es)) acc
      (file-names es (+ i 1) (match (list-get es i) ((dir-entry name d) (if d acc (list-push acc name))))))))
  (define names (lambda (es i acc)
    (if (>= i (length es)) acc
      (names es (+ i 1) (match (list-get es i) ((dir-entry name d) (list-push acc name)))))))
  (define clients (lambda ()
    (match (f-list "viewer") ((ok es) (to-cons (file-names es 0 (list)))) ((err e) (list)))))
  ; a list built with list-push, as cons cells, built from the end in a tail call
  (define to-cons (lambda (xs) (to-cons-from xs (- (length xs) 1) (list))))
  (define to-cons-from (lambda (xs j acc)
    (if (< j 0) acc (to-cons-from xs (- j 1) (cons (list-get xs j) acc)))))
  (define forget-all (lambda (cs)
    (if (null? cs) 0 (begin (f-delete (path (car cs))) (forget-all (cdr cs))))))
  ; The streaming pages, one at a time: each catchup tick pumps the pages in turn from the one after
  ; the last that got events (RR-FILE), and stops at the first that gets some. A page that is caught up
  ; costs one small pull; one catching up costs a page of events. Serving every page in one tick held
  ; the viewer for as long as all their pages took (16 pages catching up on a 10 MB field: tens of
  ; seconds, and every request waited; server3, 12-05).
  (define RR-FILE "viewer/state/rr")
  (define rotate (lambda (cs last)   ; the cons list cs from the one after last, then the rest
    (let (xs (cons-to-list cs (list)))
      (let (i (index-of xs last 0))
        (if (< i 0) cs (append-cons (drop-list xs (+ i 1)) (take-list xs (+ i 1))))))))
  (define cons-to-list (lambda (cs acc) (if (null? cs) acc (cons-to-list (cdr cs) (list-push acc (car cs))))))
  (define index-of (lambda (xs x i) (if (>= i (length xs)) -1 (if (string=? (list-get xs i) x) i (index-of xs x (+ i 1))))))
  (define drop-list (lambda (xs i) (slice-list xs i (length xs) (list))))
  (define take-list (lambda (xs i) (slice-list xs 0 i (list))))
  (define slice-list (lambda (xs i j acc) (if (>= i j) acc (slice-list xs (+ i 1) j (list-push acc (list-get xs i))))))
  (define append-cons (lambda (a b) (to-cons (concat-list a b 0))))
  (define concat-list (lambda (a b i) (if (>= i (length b)) a (concat-list (list-push a (list-get b i)) b (+ i 1)))))
  (define advance-all (lambda (cs)
    (if (= (any-streaming cs) 0) "advanced"
      (match (tcp-connect (NODE))
        ((err e) "node unreachable")
        ((ok node) (let (r (advance-one (rotate cs (conf RR-FILE)) node))
                     (begin (tcp-close node) (if (string=? r "more") (set-interval "catchup" GAP) 0) "advanced")))))))
  (define any-streaming (lambda (cs)
    (if (null? cs) 0 (if (= (has-prefix (state (car cs)) "at ") 1) 1 (any-streaming (cdr cs))))))
  ; pump each streaming page in turn until one gets events -> "more" (pass again soon) or "done"
  (define advance-one (lambda (cs node)
    (if (null? cs) "done"
      (let (st (state (car cs)))
        (if (= (has-prefix st "at ") 1)
          (let (r (pump (car cs) node (substring st 3 (string-len st)) PAGES))
            (if (string=? r "done") (advance-one (cdr cs) node)
              (begin (f-write RR-FILE (car cs)) "more")))
          (advance-one (cdr cs) node))))))
  (define ping-all (lambda (cs)
    (if (null? cs) "pinged"
      (begin (if (= (has-prefix (state (car cs)) "at ") 1) (page-send (car cs) ": ping\n\n" "ping") 0)
             (ping-all (cdr cs))))))

  ; ── the watch on the node ─────────────────────────────────────────────
  (define WATCH-FILE "viewer/state/watch")
  (define watching (lambda () (conf WATCH-FILE)))
  (define watch (lambda ()
    (if (not-str= (watching) "") "already"
      (match (tcp-connect (NODE))
        ((err e) "node unreachable")
        ((ok c) (begin (tcp-set-active c "active") (tcp-send c "watch\n") (f-write WATCH-FILE c) "watching"))))))

  ; ── bounds on reads and sends (as live's, 2026-11-24) ─────────────────
  (define WAIT 20000)
  (define SEND-WAIT 10000)
  (define read-deadline (lambda ()
    (if (<= 0 (find-str (help "tcp") "tcp-set-read-timeout" 0)) (tcp-set-read-timeout WAIT) "no read timeout on this daemon")))
  (define send-deadline (lambda ()
    (if (<= 0 (find-str (help "tcp") "tcp-set-write-timeout" 0)) (tcp-set-write-timeout SEND-WAIT) "no write timeout on this daemon")))

  ; ── handlers ──────────────────────────────────────────────────────────
  (define ADV-MARK "viewer/state/adv")
  (define ADV-WAIT 300)
  (define conn-run (lambda (cid)
    (begin (tcp-activate cid) (tcp-set-active cid "active") (f-write (path cid) "head") "connected")))
  (define data-run (lambda (e)
    (let (cid (car e))
      (if (string=? cid (watching))   ; a new head: one pass ADV-WAIT ms later for however many arrive
        (if (= (exists? ADV-MARK) 1) "queued" (begin (f-write ADV-MARK "") (set-interval "adv" ADV-WAIT) "queued"))
        (let (st (state cid))
          (if (= (has-prefix st "head") 1)
            (let (buf (string-append (substring st 4 (string-len st)) (bytes->string (car (cdr e)))))
              (let (h (find-str buf "\r\n\r\n" 0))
                (if (< h 0)
                  (if (< 8000 (string-len buf)) (refuse cid "431 Request Header Fields Too Large")
                    (begin (f-write (path cid) (string-append "head" buf)) "partial"))
                  (begin-stream cid (substring buf 0 (+ h 2))))))
            "ignored"))))))
  (define closed-run (lambda (e)
    (let (cid (car e))
      (if (string=? cid (watching)) (begin (f-write WATCH-FILE "") "unwatched")
        (begin (f-delete (path cid)) "closed")))))
  ; "catchup": more pages are waiting; "snap": more for the snapshot; "snapout": a snapshot is
  ; being sent; "pullout": a pull has more pages to send; "adv": the watch saw something new; "minute": keepalive, and re-open the watch
  (define tick-run (lambda (name)
    (if (string=? name "adv") (begin (clear-interval "adv") (f-delete ADV-MARK) (clear-interval "catchup") (snap-advance) (advance-all (clients)))
    (if (string=? name "catchup") (begin (clear-interval "catchup") (advance-all (clients)))
    (if (string=? name "snap") (begin (clear-interval "snap") (snap-advance))
    (if (string=? name "snapout") (begin (clear-interval "snapout") (snap-next (clients)))
    (if (string=? name "pullout") (begin (clear-interval "pullout") (pull-next (clients)))
      (begin (beat) (watch) (snap-advance) (ping-all (clients)) (advance-all (clients))))))))))

  ; each handler writes BUSY-FILE on entry and deletes it on return, so a hang names its call;
  ; the minute tick writes BEAT-FILE for a watchdog
  (define BUSY-FILE "viewer/state/busy")
  (define BEAT-FILE "viewer/state/beat")
  (define unix-s (lambda () (num->str (s32 (/ (now) 1000u64)))))
  (define beat (lambda () (f-write BEAT-FILE (string-append (unix-s) "\n"))))
  (define busy (lambda (what arg f)
    (begin
      (f-write BUSY-FILE (string-append (unix-s) " " what " " arg "\n"))
      (let (r (f)) (begin (f-delete BUSY-FILE) r)))))
  (define viewer-connection (lambda (cid) (busy "connection" cid (lambda () (conn-run cid)))))
  (define viewer-data (lambda (e) (busy "data" (car e) (lambda () (data-run e)))))
  (define viewer-closed (lambda (e) (busy "closed" (car e) (lambda () (closed-run e)))))
  (define viewer-tick (lambda (name) (busy "tick" name (lambda () (tick-run name)))))

  ; the snapshot's key: the format of its chunks, the node it reads and the scopes it serves
  (define SNAP-KEY (vector ""))
  (define snap-key (lambda (node scopes) (string-append "format 1\nnode " node "\nscopes " scopes "\n")))
  (define forget-files (lambda (fs)
    (if (null? fs) 0 (begin (f-delete (string-append SNAP "/" (car fs))) (forget-files (cdr fs))))))
  ; drop every chunk and start again, with the key it is built under
  (define snap-anew (lambda ()
    (begin
      (match (f-list SNAP) ((ok es) (forget-files (to-cons (names es 0 (list))))) ((err e) 0))
      (f-mkdir SNAP)
      (put (string-append SNAP "/key") (vector-ref SNAP-KEY 0)))))
  ; at start: keep the snapshot when it was built under this key, else start it anew -> "kept" or "anew"
  (define snap-resume (lambda ()
    (if (string=? (match (f-read-text (string-append SNAP "/key")) ((ok t) t) ((err e) "")) (vector-ref SNAP-KEY 0)) "kept"
      (begin (snap-anew) "anew"))))
  ; addr: where to listen (127.0.0.1:<port>); node: the node to read; base: the page path;
  ; dir: the directory its state goes under ("" or ending in /); scopes: "*" or prefixes, a,b
  (define viewer-start (lambda (addr node base dir scopes)
    (let (ps (parse-scopes scopes))
    (if (and (not-str= scopes "*") (or (null? ps) (= (under-any "" ps) 1))) (error "scopes: * or scope prefixes a,b/c (plain segments: none empty, . or ..)")
    (begin
      (vector-set! DIR 0 dir)
      (vector-set! DIR 1 (if (string=? scopes "*") 1 0))
      (vector-set! DIR 2 ps)
      (vector-set! HOSTS 0 (read-hosts))
      (f-mkdir "viewer")
      (f-mkdir "viewer/state")
      (f-write CONF-NODE node)
      ; "/" is kept as "", so its paths join to /live, /live/snapshot and / (never //live)
      (f-write CONF-BASE (if (string=? base "/") "" base))
      (read-deadline)
      (send-deadline)
      (forget-all (clients))
      (f-write WATCH-FILE "")
      (f-delete ADV-MARK)
      (vector-set! SNAP-KEY 0 (snap-key node scopes))
      (snap-resume)
      (set-interval "snap" GAP)
      (watch)
      (set-interval "minute" 25000)
      (beat)
      (tcp-listen addr))))))
)
