; supervisor.wisp — a machine's supervisor (experiment 0262, doc/supervisors part 3): a Wisp
; actor on that machine's sup-field node. It takes commands in sup/<machine>, runs actors
; in its daemon, and posts what happens. Built from the agent host's intake and actors code
; (0253, 0256).
;
; Commands (from a name in the config's `commanders`, at most an hour old when first read,
; each acted on once):
;   sup.start   actor NAME, manifest URL      sup.stop    actor NAME
;   sup.restart actor NAME [, manifest URL]   sup.status  actor NAME
; Replies in sup/<machine>, signed with its own key (sup.<machine>), parented on the command:
; sup.started (id, manifest, sha256), sup.stopped, sup.status (state, chain head and count),
; sup.refused (why). An actor's life in actors/<machine>/<name>, each event parented on the
; one before, one run a chain: actor.started (parent: its sup.started), actor.events (new
; chain entries each pass: hash, parent, type, size; theater keeps no payloads), then
; actor.stopped, actor.exited or actor.crashed.
;
; Manifests (lux, 0262): a URL must start with one of the config's `manifests` prefixes,
; then REPO/REF/PATH, REF a 40-hex commit or a tag vN[.N...], never a branch, PATH ending
; .toml. The daemon's [http] allowed_hosts names only GitHub's hosts. The fetched manifest is
; kept under state/m/ and spawned from that copy, with its sha256 in sup.started, so the
; field says exactly what ran, and a later change at the URL changes nothing running.
; Actors share this daemon with the field's node, and Theater lets a child's filesystem
; grant be only inside its spawner's (the daemon's root). So actors get an area of their own,
; <root>/actors/, and a manifest with a filesystem grant anywhere else (the root itself, its
; field/ store and ids, sup/, a parent of the root) is refused (lux, 0262).
;
; A manifest may ask only for the handler types in the config's `handlers` (never process or
; runtime: an actor running programs would make the fence meaningless), and if it says
; "path" or "type" anywhere the line reader doesn't read, it's refused (fail closed; lux).
;
; Config (lines):  machine NAME | commanders NAME... | manifests PREFIX... | handlers TYPE... | root /ABS/FS/ROOT
; (spawn-actor needs an absolute path; root is this daemon's fs root). The config and this code
; are root's on server3 (sup/), read-only to the daemon. State, under sup-state/ (its own):
; cursor, handled (written before it acts), actors ("name id last-event last-hash url sha"),
; known ("name url": a restart with no URL uses the last one), log. When the supervisor starts
; again, the actors in its record that ended with it run again from their kept manifests.
(module supervisor
  (provide sup-start sup-tick sup-pass sup-event sup-check sup-paths url-ok?)
  (require list "std/list.wisp")
  (require str "std/str.wisp")
  (require client "vendor/field/client.wisp")

  (define MAX-AGE 3600000s64)
  (define PAGES 20)
  (define EVENTS-MAX 100)   ; chain lines per actor.events (16 KiB bodies, ~100 bytes a line)
  (define TAIL 256)         ; what chain-watch keeps
  (define MANIFEST-MAX 65536)
  (define PATHS (vector "sup/config" "field/ids" "sup-state"))   ; sup/ is root-owned on server3; sup-state/ is its own
  (define sup-paths (lambda (config ids st) (begin (vector-set! PATHS 0 config) (vector-set! PATHS 1 ids) (vector-set! PATHS 2 st))))
  (define state (lambda (f) (string-append (vector-ref PATHS 2) "/" f)))

  (define read-or (lambda (p d) (match (fs-read-text p) ((ok t) t) ((err e) d))))
  (define nonempty (lambda (xs) (filter (lambda (x) (< 0 (string-len x))) xs)))
  (define words (lambda (s) (nonempty (split s " "))))
  (define lines-of (lambda (p) (filter (lambda (l) (< 0 (length (words l)))) (split (read-or p "") "\n"))))
  (define cat (lambda (xs) (fold (lambda (acc x) (string-append acc x)) "" xs)))
  (define rest (lambda (xs i out) (if (>= i (length xs)) out (rest xs (+ i 1) (list-push out (list-get xs i))))))
  (define joined (lambda (xs sep) (fold (lambda (acc x) (if (string=? acc "") x (string-append acc sep x))) "" xs)))
  (define clip (lambda (s n) (if (< n (string-len s)) (substring s 0 n) s)))
  (define flat (lambda (s) (joined (split s "\n") " ")))
  (define dash (lambda (s) (if (string=? s "") "-" s)))
  (define undash (lambda (s) (if (string=? s "-") "" s)))
  (define log (lambda (line) (fs-append (state "log") (string-append line "\n"))))

  ; ── the config ────────────────────────────────────────────────────────
  (define row (lambda (word) (fold (lambda (acc l) (let (w (words l)) (if (string=? (list-get w 0) word) (append acc (rest w 1 (list))) acc)))
                                   (list) (lines-of (vector-ref PATHS 0)))))
  (define one (lambda (word) (let (r (row word)) (if (= (length r) 0) "" (list-get r 0)))))
  (define machine (lambda () (one "machine")))
  (define NAME (lambda () (string-append "sup." (machine))))
  (define scope (lambda () (string-append "sup/" (machine))))
  (define act-scope (lambda (name) (string-append "actors/" (machine) "/" name)))

  ; ── what a command may say ────────────────────────────────────────────
  (define all-of (lambda (s i pass)
    (if (>= i (string-len s)) 1 (if (= (pass (s32 (string-ref s i))) 1) (all-of s (+ i 1) pass) 0))))
  (define digit? (lambda (c) (if (and (<= 48 c) (<= c 57)) 1 0)))
  (define lower? (lambda (c) (if (and (<= 97 c) (<= c 122)) 1 0)))
  (define hex? (lambda (c) (if (or (= (digit? c) 1) (and (<= 97 c) (<= c 102))) 1 0)))
  (define name? (lambda (s)
    (if (and (< 0 (string-len s)) (<= (string-len s) 32) (= (lower? (s32 (string-ref s 0))) 1))
      (all-of s 0 (lambda (c) (if (or (= (lower? c) 1) (= (digit? c) 1) (= c 45)) 1 0))) 0)))
  (define id-name? (lambda (s)
    (if (and (< 0 (string-len s)) (<= (string-len s) 64))
      (all-of s 0 (lambda (c) (if (or (= (lower? c) 1) (= (digit? c) 1) (= c 45) (= c 46) (= c 95)) 1 0))) 0)))
  (define url-char? (lambda (c)   ; letters, digits, . _ - /
    (if (or (= (lower? c) 1) (= (digit? c) 1) (and (<= 65 c) (<= c 90)) (= c 46) (= c 95) (= c 45) (= c 47)) 1 0)))
  (define tag? (lambda (s)   ; v1, v1.2, v1.2.3
    (if (and (<= 2 (string-len s)) (= (s32 (string-ref s 0)) 118) (= (digit? (s32 (string-ref s 1))) 1))
      (all-of s 1 (lambda (c) (if (or (= (digit? c) 1) (= c 46)) 1 0))) 0)))
  (define ref-ok? (lambda (r) (if (or (and (= (string-len r) 40) (= (all-of r 0 hex?) 1)) (= (tag? r) 1)) 1 0)))
  ; "" if url may be fetched, else why not
  (define url-why (lambda (url)
    (let (p (filter (lambda (x) (starts-with url x)) (row "manifests")))
      (if (= (length p) 0) (string-append "the manifest URL isn't under this supervisor's prefixes (" (joined (row "manifests") ", ") ")")
        (let (tail (substring url (string-len (list-get p 0)) (string-len url)))
          (let (parts (split tail "/"))
            (if (or (= (all-of tail 0 url-char?) 0) (< (length parts) 3) (<= 0 (string-index tail "..")))
              "the manifest URL must be PREFIX/REPO/REF/PATH, with only letters, digits and . _ - /"
              (if (= (ref-ok? (list-get parts 1)) 0)
                (string-append "the manifest URL's ref '" (clip (list-get parts 1) 64) "' isn't a 40-hex commit or a tag vN: a branch's bytes can change under the same URL")
                (if (not (ends-with url ".toml")) "the manifest URL must name a .toml file" "")))))))))
  (define url-ok? (lambda (url) (if (string=? (url-why url) "") 1 0)))

  ; the values of a manifest's path = "..." lines (its filesystem grants)
  (define quoted (lambda (l)
    (let (i (string-index l "\""))
      (if (< i 0) "" (let (j (string-index l "\"" (+ i 1))) (if (< j 0) "" (substring l (+ i 1) j)))))))
  ; the quoted values of the lines `KEY = "..."` (KEY first on its line, after spaces)
  (define values-of (lambda (text key)
    (map quoted (filter (lambda (l) (let (w (words l)) (and (< 0 (length w)) (or (string=? (list-get w 0) key) (starts-with (list-get w 0) (string-append key "="))))))
                        (split text "\n")))))
  (define grant-paths (lambda (text) (values-of text "path")))
  (define count-from (lambda (s pat i n) (let (j (string-index s pat i)) (if (< j 0) n (count-from s pat (+ j 1) (+ n 1))))))
  ; fail closed (lux): every "path" and every "type" in the text must be one the line reader
  ; read, so a tab-indented line, an inline table or a quoted key can't carry an unchecked grant
  (define form-why (lambda (text)
    (if (or (not (= (count-from text "path" 0 0) (length (grant-paths text)))) (not (= (count-from text "type" 0 0) (length (values-of text "type")))))
      "the manifest says 'path' or 'type' in a form this supervisor doesn't read (write each as its own KEY = \"...\" line, with no other use of those words)"
      "")))
  ; the handler types a manifest may ask for: the config's `handlers`, else these. Never runtime
  ; (Theater's: spawn, stop and kill any actor, shut the runtime down) or process (run programs
  ; as this daemon's user), and by default not lifecycle (watch or fate-share with other actors)
  ; or http-client (it could reach live, private and the node on loopback: lux; a config line
  ; adds it back, once there is a host check for it).
  (define DEFAULT-HANDLERS (list "self" "timer" "filesystem" "message-server" "random"))
  (define allowed-handlers (lambda () (let (h (row "handlers")) (if (= (length h) 0) DEFAULT-HANDLERS h))))
  ; "" if every handler type is allowed, else why not (lux)
  (define handlers-why (lambda (text)
    (let (bad (filter (lambda (t) (not (member t (allowed-handlers) string=?))) (values-of text "type")))
      (if (= (length bad) 0) ""
        (string-append "the manifest asks for a '" (clip (list-get bad 0) 40) "' handler; this supervisor allows only " (joined (allowed-handlers) ", "))))))
  (define slashed (lambda (p) (if (ends-with p "/") p (string-append p "/"))))
  (define actors-dir (lambda () (string-append (one "root") "/actors/")))
  ; inside <root>/actors/ and below it, with no .. to climb out
  (define inside-actors? (lambda (p)
    (and (starts-with (slashed p) (actors-dir)) (< (string-len (actors-dir)) (string-len (slashed p))) (< (string-index p "..") 0))))
  ; "" if the manifest's form, handler types and filesystem grants are all allowed, else why not
  (define grants-why (lambda (text)
    (let (f (form-why text)) (if (not (string=? f "")) f (let (h (handlers-why text)) (if (not (string=? h "")) h (paths-why text)))))))
  (define paths-why (lambda (text)
    (let (bad (filter (lambda (p) (not (inside-actors? p))) (grant-paths text)))
      (if (= (length bad) 0) ""
        (string-append "the manifest grants " (clip (list-get bad 0) 200) ", outside " (actors-dir)
                       ": an actor's files go there, away from this daemon's field store, ids and keys")))))
  (define ends-with (lambda (s p) (and (<= (string-len p) (string-len s)) (string=? (substring s (- (string-len s) (string-len p)) (string-len s)) p))))
  (define s64-of (lambda (s i acc)
    (if (>= i (string-len s)) acc (s64-of s (+ i 1) (+ (* acc 10s64) (s64 (- (s32 (string-ref s i)) 48)))))))
  (define header (lambda (body key) (header-from (split body "\n") (string-append key " ") 0)))
  (define header-from (lambda (ls p i)
    (if (>= i (length ls)) ""
      (let (l (list-get ls i))
        (if (= (string-len l) 0) "" (if (starts-with l p) (substring l (string-len p) (string-len l)) (header-from ls p (+ i 1))))))))

  (define keys-of (lambda (name)
    (if (= (id-name? name) 0) (list)
      (map (lambda (l) (list-get (words l) 0)) (lines-of (string-append (vector-ref PATHS 1) "/" name "/keys"))))))
  (define commander-of (lambda (names key i)
    (if (>= i (length names)) "" (if (member key (keys-of (list-get names i)) string=?) (list-get names i) (commander-of names key (+ i 1))))))

  (define COMMANDS (list "sup.start" "sup.stop" "sup.restart" "sup.status"))
  (define REPLIES (list "sup.started" "sup.stopped" "sup.status" "sup.refused"))
  ; an event read back (field-read: id sig author scope kind time parents links body), and when
  ; it was first read -> (list "ok" kind actor url who) or (list "refused" why)
  (define sup-check (lambda (ev seen)
    (let (who (commander-of (row "commanders") (list-get ev 2) 0))
      (if (string=? who "")
        (list "refused" (string-append "key " (clip (list-get ev 2) 16) "… isn't a key of anyone who may command this supervisor ("
                                       (let (c (joined (row "commanders") ", ")) (if (string=? c "") "nobody" c)) ")"))
        (let (kind (list-get ev 4))
          (let (actor (header (list-get ev 8) "actor"))
            (let (url (header (list-get ev 8) "manifest"))
              (if (= (name? actor) 0) (list "refused" (string-append "'" (clip (flat actor) 64) "' isn't an actor name: a lower-case letter, then letters, digits or '-', at most 32"))
                (if (< MAX-AGE (- seen (s64-of (list-get ev 5) 0 0s64))) (list "refused" "it was more than an hour old when the supervisor first read it")
                  (if (and (string=? kind "sup.start") (string=? url "")) (list "refused" "a start names a manifest URL")
                    (if (and (not (string=? url "")) (= (url-ok? url) 0)) (list "refused" (url-why url))
                      (list "ok" kind actor url who))))))))))))

  ; ── posting ───────────────────────────────────────────────────────────
  ; -> the event's id, or "" (logged; the chain goes on from the event before)
  (define post (lambda (sc kind actor id parent text)
    (let (r (field-post-to (field-addr) (NAME) sc kind
                           (cat (list "from " (NAME) "\nactor " actor "\nid " (dash id) "\n\n" text "\n"))
                           (if (string=? parent "") (list) (list parent)) (list)))
      (if (= (string-len r) 64) r (begin (log (cat (list kind " " actor " not posted: " r))) "")))))
  (define reply (lambda (kind actor id cmd text) (post (scope) kind actor id cmd text)))
  (define life (lambda (kind actor id parent text) (post (act-scope actor) kind actor id parent text)))

  ; ── its record of running actors ──────────────────────────────────────
  (define records (lambda () (filter (lambda (w) (= (length w) 6)) (map words (lines-of (state "actors"))))))
  (define record-of (lambda (name) (let (r (filter (lambda (w) (string=? (list-get w 0) name)) (records))) (if (= (length r) 0) (list) (list-get r 0)))))
  (define by-id (lambda (id) (let (r (filter (lambda (w) (string=? (list-get w 1) id)) (records))) (if (= (length r) 0) (list) (list-get r 0)))))
  (define write-records (lambda (rs) (fs-write-durable (state "actors") (cat (map (lambda (w) (string-append (joined w " ") "\n")) rs)))))
  (define put (lambda (w) (write-records (list-push (filter (lambda (x) (not (string=? (list-get x 0) (list-get w 0)))) (records)) w))))
  (define drop (lambda (name) (write-records (filter (lambda (w) (not (string=? (list-get w 0) name))) (records)))))
  (define known-url (lambda (name)
    (let (r (filter (lambda (w) (and (= (length w) 2) (string=? (list-get w 0) name))) (map words (lines-of (state "known")))))
      (if (= (length r) 0) "" (list-get (list-get r (- (length r) 1)) 1)))))

  ; ── its actors' chains ────────────────────────────────────────────────
  (define tail-of (lambda (id)
    (match (chain-tail id TAIL)
      ((ok xs) (map (lambda (x) (match x ((chain-event h p t n) (list h p t (number->string n))))) xs))
      ((err e) (list)))))
  (define index-of-hash (lambda (xs h i) (if (>= i (length xs)) -1 (if (string=? (list-get (list-get xs i) 0) h) i (index-of-hash xs h (+ i 1))))))
  (define slice (lambda (xs from to out) (if (or (>= from to) (>= from (length xs))) out (slice xs (+ from 1) to (list-push out (list-get xs from))))))
  ; post a record's new chain entries as one actor.events -> the record after
  (define flush-events (lambda (w)
    (let (xs (tail-of (list-get w 1)))
      (let (at (if (string=? (undash (list-get w 3)) "") -1 (index-of-hash xs (list-get w 3) 0)))
        (let (gap (and (< at 0) (not (string=? (undash (list-get w 3)) "")) (= (length xs) TAIL)))
          (let (new (slice xs (+ at 1) (+ (+ at 1) EVENTS-MAX) (list)))
            (if (= (length new) 0) w
              (let (e (life "actor.events" (list-get w 0) (list-get w 1) (undash (list-get w 2))
                            (cat (list (if gap "gap yes: entries older than these were dropped before the supervisor read them\n" "")
                                       (cat (map (lambda (x) (string-append (joined x " ") "\n")) new))))))
                (if (string=? e "") w
                  (let (w2 (list (list-get w 0) (list-get w 1) e (list-get (list-get new (- (length new) 1)) 0) (list-get w 4) (list-get w 5)))
                    (begin (put w2) w2)))))))))))

  ; ── commands ──────────────────────────────────────────────────────────
  ; write the manifest copy it spawns from -> 1, or 0 if it couldn't
  (define keep (lambda (rel text) (begin (fs-mkdir (state "m")) (match (fs-write rel text) ((ok u) 1) ((err e) 0)))))
  ; its state can be written: without that it can't record what it handled, and would answer a
  ; command again each pass (server3, 12-02: sup-state couldn't be made in a root-owned root)
  ; (a file it can make and remove: its cursor is written through a rename, which needs both)
  (define writable? (lambda ()
    (match (fs-write (state "probe") "1")
      ((ok u) (match (fs-delete (state "probe")) ((ok v) 1) ((err e) 0)))
      ((err e) 0))))
  (define running? (lambda (id) (match (actor-status id) ((ok s) (if (string=? s "Running") 1 0)) ((err e) 0))))
  ; fetch url -> (list "ok" text) or (list "err" why)
  (define fetch (lambda (url)
    (match (http-get url)
      ((err e) (list "err" "the manifest couldn't be fetched (a host this daemon doesn't allow, or no answer)"))
      ((ok r) (match r ((http-response st hs body)
        (if (not (= st 200)) (list "err" (string-append "fetching the manifest answered " (number->string st)))
          (match body
            ((some bs) (if (< MANIFEST-MAX (length bs)) (list "err" "the manifest is over 64 KiB") (list "ok" (bytes->string bs))))
            ((none) (list "err" "the manifest came back empty"))))))))))
  (define start (lambda (actor url cmd)
    (let (w (record-of actor))
      (if (and (< 0 (length w)) (= (running? (list-get w 1)) 1))
        (begin (reply "sup.refused" actor (list-get w 1) cmd (string-append actor " is already running")) "refused")
        (let (f (fetch url))
          (if (string=? (list-get f 0) "err") (begin (reply "sup.refused" actor "" cmd (list-get f 1)) "refused")
            (if (not (string=? (grants-why (list-get f 1)) "")) (begin (reply "sup.refused" actor "" cmd (grants-why (list-get f 1))) "refused")
            (let (sha (sha256 (list-get f 1)))
              (let (rel (string-append (vector-ref PATHS 2) "/m/" actor "-" (substring sha 0 16) ".toml"))
                (if (= (keep rel (list-get f 1)) 0)
                  (begin (reply "sup.refused" actor "" cmd (string-append "couldn't keep the manifest copy under " (vector-ref PATHS 2) "/m: is it writable by this daemon's user?")) "refused")
                (begin
                  (match (spawn-actor (string-append (one "root") "/" rel))
                    ((err e) (begin (reply "sup.refused" actor "" cmd (string-append "spawn-actor refused the manifest (sha256 " sha ")")) "refused"))
                    ((ok id)
                      (begin
                        (monitor id) (chain-watch id)
                        (fs-append (state "known") (string-append actor " " url "\n"))
                        (let (s (reply "sup.started" actor id cmd (string-append "manifest " url "\nsha256 " sha)))
                          (let (e (life "actor.started" actor id s (string-append "manifest " url "\nsha256 " sha)))
                            (begin (put (list actor id (dash e) "-" url sha)) "sup.started")))))))))))))))))
  ; its record goes first, so the `terminated` that follows isn't taken for an exit
  (define stop (lambda (actor cmd)
    (let (w (record-of actor))
      (if (= (length w) 0) (begin (reply "sup.refused" actor "" cmd (string-append actor " isn't running")) "refused")
        (let (w2 (flush-events w))
          (begin
            (drop actor) (stop-actor (list-get w2 1)) (unmonitor (list-get w2 1))
            (reply "sup.stopped" actor (list-get w2 1) cmd "stopped")
            (life "actor.stopped" actor (list-get w2 1) (undash (list-get w2 2)) (string-append "stopped on command " cmd))
            "sup.stopped"))))))
  (define status (lambda (actor cmd)
    (let (w (record-of actor))
      (if (= (length w) 0) (reply "sup.status" actor "" cmd "state not running")
        (let (id (list-get w 1))
          (reply "sup.status" actor id cmd
                 (cat (list "state " (match (actor-status id) ((ok s) s) ((err e) "gone")) "\n"
                            (match (chain-head id) ((ok v) (match v ((chain-head h c r) (cat (list "head " h "\ncount " (number->string c) "\n"))))) ((err e) ""))
                            "manifest " (list-get w 4) "\nsha256 " (list-get w 5)))))))))
  (define restart (lambda (actor url cmd)
    (let (u (if (string=? url "") (let (w (record-of actor)) (if (< 0 (length w)) (list-get w 4) (known-url actor))) url))
      (if (string=? u "") (begin (reply "sup.refused" actor "" cmd (string-append actor " has no manifest URL yet: start it, or name one")) "refused")
        (begin (if (< 0 (length (record-of actor))) (stop actor cmd) "") (start actor u cmd))))))

  ; ── acting on a command ───────────────────────────────────────────────
  (define handled? (lambda (id) (member id (lines-of (state "handled")) string=?)))
  (define mark (lambda (id) (if (handled? id) 0 (fs-append (state "handled") (string-append id "\n")))))
  (define handle (lambda (id seen)
    (if (handled? id) "already"
      (let (ev (field-read (field-addr) id))
        (if (= (length ev) 1) (list-get ev 0)
          ; sup.status is both a command and a reply: its own replies are never commands
          (if (match (key-public (NAME)) ((ok k) (string=? (list-get ev 2) k)) ((err e) 0)) (begin (mark id) "own reply")
          (let (c (sup-check ev seen))
            (begin
              (mark id)   ; before it acts, so a crash never starts an actor twice
              (let (actor (header (list-get ev 8) "actor"))
                (if (string=? (list-get c 0) "refused") (reply "sup.refused" (if (= (name? actor) 1) actor "-") "" id (list-get c 1))
                  (let (kind (list-get c 1))
                    (if (string=? kind "sup.start") (start actor (list-get c 3) id)
                      (if (string=? kind "sup.stop") (stop actor id)
                        (if (string=? kind "sup.restart") (restart actor (list-get c 3) id)
                          (status actor id)))))))))))))))
  ; its own reply in the field marks the command answered, so a lost state never acts twice
  (define note-reply (lambda (id)
    (let (ev (field-read (field-addr) id))
      (if (= (length ev) 1) 0
        (match (key-public (NAME)) ((ok k) (if (string=? (list-get ev 2) k) (map mark (list-get ev 6)) 0)) ((err e) 0))))))
  (define sort-out (lambda (es i reqs)
    (if (>= i (length es)) reqs
      (let (e (list-get es i))
        (if (or (< (length e) 4) (not (string=? (list-get e 2) (scope)))) (sort-out es (+ i 1) reqs)
          (begin
            (if (member (list-get e 3) REPLIES string=?) (note-reply (list-get e 1)) 0)
            (sort-out es (+ i 1) (if (member (list-get e 3) COMMANDS string=?) (list-push reqs (list-get e 1)) reqs))))))))
  (define act (lambda (ids i seen) (if (>= i (length ids)) 0 (begin (handle (list-get ids i) seen) (act ids (+ i 1) seen)))))
  ; read every new page first (so its own replies are noted), act, then move the cursor
  (define scan (lambda (cursor n reqs)
    (let (r (field-scope-after (field-addr) cursor (scope) ""))
      (if (= (list-get r 2) -1) "store unreachable"
        (let (reqs2 (sort-out (list-get r 1) 0 reqs))
          (let (next (if (string=? (list-get r 0) "") cursor (list-get r 0)))
            (if (and (= (list-get r 2) 1) (< 1 n)) (scan next (- n 1) reqs2)
              (begin
                (act reqs2 0 (s64 (now)))
                (if (string=? next cursor) 0 (fs-write-durable (state "cursor") next))
                (string-append "acted on " (number->string (length reqs2)))))))))))

  ; ── lifecycle and passes ──────────────────────────────────────────────
  (define ended (lambda (w why kind)
    (let (w2 (flush-events w))
      (begin (drop (list-get w2 0)) (life kind (list-get w2 0) (list-get w2 1) (undash (list-get w2 2)) why) kind))))
  ; on-actor-event: e is (id type) on this daemon; an actor it didn't stop has ended
  (define sup-event (lambda (e)
    (if (< (length e) 2) "other"
      (let (w (by-id (list-get e 0)))
        (if (= (length w) 0) "not ours"
          (if (string=? (list-get e 1) "terminated") (ended w "terminated: it stopped without a stop command" "actor.exited")
            (ended w (string-append "lifecycle " (clip (list-get e 1) 200)) "actor.crashed")))))))
  ; after the supervisor restarted: close the old run with actor.exited, then run the actor again
  ; from the manifest copy it kept (no new fetch: what runs is what was started), its
  ; actor.started hung on that actor.exited, so the actor's life stays one line (ilse, 0261).
  ; The copy sits in sup-state/, which the daemon's user can write, so it is checked again as a
  ; start checks a fetched one: its sha256 must be the recorded one, and its form, handlers and
  ; grants must pass today's config; else actor.refused and no spawn (lux).
  (define resume-why (lambda (w copy)
    (match (fs-read-text copy)
      ((err e) "its kept manifest is gone")
      ((ok text)
        (if (not (string=? (sha256 text) (list-get w 5))) "its kept manifest isn't the one it started (its sha256 changed)"
          (grants-why text))))))
  (define resume (lambda (w)
    (let (w2 (flush-events w))
      (let (x (life "actor.exited" (list-get w2 0) (list-get w2 1) (undash (list-get w2 2)) "it stopped when the supervisor restarted"))
        (let (copy (string-append (vector-ref PATHS 2) "/m/" (list-get w2 0) "-" (substring (list-get w2 5) 0 16) ".toml"))
          (begin
            (drop (list-get w2 0))
            (let (why (resume-why w2 copy))
            (if (not (string=? why "")) (begin (life "actor.refused" (list-get w2 0) "" (if (string=? x "") (undash (list-get w2 2)) x) (string-append "not run again: " why)) "refused")
            (match (spawn-actor (string-append (one "root") "/" copy))
              ((err e) (begin (life "actor.crashed" (list-get w2 0) "" (if (string=? x "") (undash (list-get w2 2)) x) "it couldn't be started again after the supervisor restarted") "lost"))
              ((ok id)
                (begin
                  (monitor id) (chain-watch id)
                  (let (s (life "actor.started" (list-get w2 0) id (if (string=? x "") (undash (list-get w2 2)) x)
                                (string-append "resumed after the supervisor restarted\nmanifest " (list-get w2 4) "\nsha256 " (list-get w2 5))))
                    (begin (put (list (list-get w2 0) id (dash s) "-" (list-get w2 4) (list-get w2 5))) "resumed")))))))))))))
  (define sup-pass (lambda ()
    (begin (fs-mkdir (vector-ref PATHS 2))
           (let (r (scan (read-or (state "cursor") "") PAGES (list))) (begin (map flush-events (records)) r)))))
  (define sup-tick (lambda (name) (sup-pass)))
  ; -> "started", or why not
  (define sup-start (lambda ()
    (if (or (= (name? (machine)) 0) (string=? (one "root") "")) "the config needs 'machine NAME' and 'root /ABS'"
      (match (key-public (NAME))
        ((err e) (string-append "no key " (NAME) " in this daemon"))
        ((ok k)
          (if (= (member k (keys-of (NAME)) string=?) 0)
            (string-append "the key " (NAME) " (" (clip k 16) "…) isn't one of " (NAME) "'s in field/ids")
            (if (= (begin (fs-mkdir (vector-ref PATHS 2)) (fs-mkdir "actors") (writable?)) 0)
              (string-append (vector-ref PATHS 2) " isn't writable by this daemon's user, so the supervisor won't start: it couldn't record what it handled")
            (begin
              ; an actor in its record that is still running is watched again (actors outlive the
              ; supervisor's session); one that isn't (a daemon restart ends them all) runs again
              (map (lambda (w) (if (= (running? (list-get w 1)) 1) (begin (monitor (list-get w 1)) (chain-watch (list-get w 1)) 0)
                                 (resume w)))
                   (records))
              (set-interval "pass" 5000)
              "started"))))))))
)
