; package-start.wisp — the viewer's start file when it runs as a bundled package (experiment
; 0290): viewer.wisp and the field library are built into the package (package.sh), so nothing
; is read from disk but the viewer's own state. Where it listens, its node and its page base come
; from the manifest's initial_state ("arg listen …", "arg node …", "arg base …"), not viewer.conf.
; A missing or malformed arg stops the start file, so the viewer never runs half-configured.
(require viewer "./viewer.wisp")
(event-buffer 64)
(define on-connection (lambda (cid) (viewer-connection cid)))
(define on-data (lambda (e) (viewer-data e)))
(define on-close (lambda (e) (viewer-closed e)))
(define on-tick (lambda (name) (viewer-tick name)))
(define listen (start-arg "listen"))
(define node (start-arg "node"))
(define base (start-arg "base"))
; 127.0.0.1:<port> for both addresses, and a base that is a path (lux: refuse, never guess)
(define loopback? (lambda (a)
  (if (< (string-len a) 11) 0 (string=? (substring a 0 10) "127.0.0.1:"))))
(if (= (loopback? listen) 0) (error "arg listen must be 127.0.0.1:<port>") 0)
(if (= (loopback? node) 0) (error "arg node must be 127.0.0.1:<port>") 0)
(if (= (string-len base) 0) (error "arg base is empty") 0)
(if (string=? (substring base 0 1) "/") 0 (error "arg base must start with /"))
(viewer-start listen node base)
