; serve-gate.wisp — server3's door to the supervisors' field (sup 0261): TLS on :7444 with
; the new.colinrozzi.com certificate ([tcp.server_tls] in this daemon's config), a challenge
; signed by a key in field/gate-keys (only the desktop's supervisor, sup.desktop), then the
; node on loopback. As today's field's gate on :7443 (field/gate.wisp, 0051), for this field.
(require gate "experiment/field/gate.wisp")
(event-buffer 64)
(define on-connection (lambda (cid) (gate-connection cid)))
(define on-data (lambda (e) (gate-data "sup.server3" "127.0.0.1:7820" e)))   ; the key its nonces are signed with: this daemon has only sup.server3
(define on-close (lambda (e) (gate-closed e)))
(gate-serve "0.0.0.0:7444")
