; serve-node.wisp — the supervisors' field node (sup 0261): its store under this daemon's
; root (field/), on 127.0.0.1:7820. One per machine, in a daemon of its own; the desktop's
; and server3's are peered only with each other, never with the chat-and-work field.
(require server "vendor/field/server.wisp")   ; the pinned field (vendor/field, field-pin), copied in at install
(event-buffer 64)
(define on-connection (lambda (cid) (field-connection cid)))
(define on-data (lambda (e) (field-data "sup" e)))
(define on-close (lambda (e) (field-closed e)))
(field-serve "sup" "127.0.0.1:7820")
