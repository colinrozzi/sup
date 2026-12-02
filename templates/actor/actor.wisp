; actor.wisp — the smallest typed Theater actor, in Granite: init keeps no state.
; Typed exports like this one carry the interface metadata Theater checks at spawn.
(export "theater:simple/actor.init"
  (fn actor-init ((state (option (list u8))))
    (result (tuple (option (list u8))) string)
    (ok (tuple (option (list u8))) string (tuple (none (list u8))))))
