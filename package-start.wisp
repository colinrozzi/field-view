; package-start.wisp — the viewer's start file when it runs as a bundled package (experiment
; 0290): viewer.wisp and the field library are built into the package (package.sh), so nothing
; is read from disk but the viewer's own state. Its config comes from the manifest's initial_state,
; not viewer.conf: listen and node (127.0.0.1:<port>), base (the page's path: "/", or a path not
; ending in /), dir (its state's
; directory under its filesystem root, ending in /, or "." for the root itself) and scopes ("*",
; or the scope prefixes it serves, a,b/c; experiment 0348). A missing or malformed arg stops the
; start file, so the viewer never runs half-configured.
(require viewer "./viewer.wisp")
(event-buffer 64)
(define on-connection (lambda (cid) (viewer-connection cid)))
(define on-data (lambda (e) (viewer-data e)))
(define on-close (lambda (e) (viewer-closed e)))
(define on-tick (lambda (name) (viewer-tick name)))
(define listen (start-arg "listen"))
(define node (start-arg "node"))
(define base (start-arg "base"))
(define dir (start-arg "dir"))
(define scopes (start-arg "scopes"))
; 127.0.0.1:<port> for both addresses, and a base that is a path (lux: refuse, never guess)
(define not-slash-end (lambda (d) (if (string=? (substring d (- (string-len d) 1) (string-len d)) "/") 0 1)))
(define loopback? (lambda (a)
  (if (< (string-len a) 11) 0 (string=? (substring a 0 10) "127.0.0.1:"))))
(if (= (loopback? listen) 0) (error "arg listen must be 127.0.0.1:<port>") 0)
(if (= (loopback? node) 0) (error "arg node must be 127.0.0.1:<port>") 0)
(if (= (string-len base) 0) (error "arg base is empty") 0)
(if (string=? (substring base 0 1) "/") 0 (error "arg base must start with /"))
; base is plain path characters, so it can't break out of a header or the page
(define path-chars (lambda (s i)
  (if (= i (string-len s)) 1
    (let (c (s32 (string-ref s i)))
      (if (or (and (< 47 c) (< c 58)) (or (and (< 96 c) (< c 123)) (or (and (< 64 c) (< c 91)) (or (= c 47) (or (= c 45) (or (= c 95) (= c 46)))))))
        (path-chars s (+ i 1)) 0)))))
(if (= (path-chars base 0) 0) (error "arg base: letters, digits and / - _ . only") 0)
(if (and (< 1 (string-len base)) (string=? (substring base (- (string-len base) 1) (string-len base)) "/")) (error "arg base: / or a path not ending in /") 0)
; dir: "." or a relative path ending in /, plain characters
(if (string=? dir ".") 0
  (if (or (= (path-chars dir 0) 0) (or (string=? (substring dir 0 1) "/") (not-slash-end dir))) (error "arg dir: . or a relative path ending in /") 0))
(if (< -1 (string-index dir "..")) (error "arg dir: no ..") 0)
(viewer-start listen node base (if (string=? dir ".") "" dir) scopes)
