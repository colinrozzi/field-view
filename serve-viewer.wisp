; serve-viewer.wisp — start a field viewer (viewer.wisp) in this session: the start file for a
; viewer service. viewer.conf, beside it, says where: three lines "listen 127.0.0.1:<port>",
; "node 127.0.0.1:<port>" and "base /personal/f/<field>", and optionally "scopes a,b/c" (the
; scope prefixes it serves; every scope the node shares without it). Caddy sends <base>/live here, after
; its forward_auth to the private site's /personal/auth.
(require viewer "viewer.wisp")
(event-buffer 64)
(define on-connection (lambda (cid) (viewer-connection cid)))
(define on-data (lambda (e) (viewer-data e)))
(define on-close (lambda (e) (viewer-closed e)))
(define on-tick (lambda (name) (viewer-tick name)))
(define conf-text (match (fs-read-text "viewer.conf") ((ok t) t) ((err e) "")))
(define conf-get (lambda (key) (conf-scan (string-append "\n" conf-text) (string-append "\n" key " ") 0)))
(define conf-scan (lambda (t pat i)
  (if (< (string-len t) (+ i (string-len pat))) ""
    (if (string=? (substring t i (+ i (string-len pat))) pat)
      (let (s (+ i (string-len pat)))
        (let (e (string-index t (string-ref "\n" 0) s))
          (substring t s (if (< e 0) (string-len t) e))))
      (conf-scan t pat (+ i 1))))))
(define scopes (let (s (conf-get "scopes")) (if (string=? s "") "*" s)))
(viewer-start (conf-get "listen") (conf-get "node") (conf-get "base") "" scopes)
