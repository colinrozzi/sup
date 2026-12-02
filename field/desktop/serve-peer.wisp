; serve-peer.wisp — the desktop's supervisors' node and server3's, both ways (sup 0261),
; through server3's gate on :7444 (TLS, then a challenge signed with this daemon's sup.desktop
; key). server3 can't reach the desktop, so this one session does both directions: "server3"
; pulls server3's events in, "server3-push" pulls ours out. Every scope: this field holds
; nothing but supervisors' commands and their actors' lives. As field/desktop/serve-peer.wisp.
(require peer "experiment/field/peer.wisp")
(event-buffer 64)
(fs-mkdir "field/peers")
(define LOCAL "127.0.0.1:7820")
(define GATE "tls:new.colinrozzi.com:new.colinrozzi.com:7444:sup.desktop")
(define pull-in (lambda ()
  (let (r (peer-pull "server3" GATE LOCAL (list)))
    (begin (if (string=? r "more") (set-interval "catchup-in" 50) (clear-interval "catchup-in")) r))))
(define pull-out (lambda ()
  (let (r (peer-pull "server3-push" LOCAL GATE (list)))
    (begin (if (string=? r "more") (set-interval "catchup-out" 50) (clear-interval "catchup-out")) r))))
(define on-tick (lambda (name)
  (if (string=? name "catchup-in") (pull-in)
    (if (string=? name "catchup-out") (pull-out)
      (begin (pull-in) (pull-out))))))
; no pull in the start file itself: a start file that pulls a page hits the evaluation step
; limit (agent-host, 2026-11-30); the first tick does it
(set-interval "every" 5000)
(set-interval "catchup-in" 50)
