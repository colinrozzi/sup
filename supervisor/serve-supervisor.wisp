; serve-supervisor.wisp — this machine's supervisor (sup 0262) as a service of the
; supervisors' field daemon (field/install-desktop and install-server3 add it when
; ../supervisor exists). Until sup-start says "started" (its key sup.<machine> is in the
; node's field/ids), it tries again every 10 s; then the supervisor's own timer runs the
; passes. The first try is on the timer, not here: a pass in a start file can reach the step
; limit (agent-host, 0253).
; the field client talks to this machine's supervisors' node (field 0268: set here, not by
; editing client.wisp; install-desktop rewrites the address for a test node)
(require client "vendor/field/client.wisp")
(field-client-at "127.0.0.1:7820")
(require supervisor "sup/supervisor.wisp")
(event-buffer 64)
(define boot (lambda () (let (r (sup-start)) (begin (if (string=? r "started") (clear-interval "boot") 0) r))))
(define on-tick (lambda (name) (if (string=? name "boot") (boot) (sup-tick name))))
; its actors' lifecycle; and the start reports Wisp actors send whoever their manifest names
(define on-actor-event (lambda (e) (sup-event e)))
(define on-message (lambda (e) "ignored"))
(set-interval "boot" 10000)
