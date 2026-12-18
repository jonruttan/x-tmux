; # x-tmux -- a terminal multiplexer on x-lang
;
; ## tmux/proto.x -- the messages between a client and the server
;
; @author [Jon Ruttan](jonruttan@gmail.com)
; @copyright 2026 Jon Ruttan
; @license MIT No Attribution (MIT-0)
;
; A message on the unix socket is a type byte, its payload's length as four
; bytes, high byte first, then the payload.  A payload is bytes and is
; handed over as an address and a count, never a string: typed keys carry
; NULs.  The types:
;
;   client to server   N new session   COLS TAB ROWS TAB DETACHED TAB NAME TAB CWD
;                                      TAB WHO TAB ENV
;                      A attach        COLS TAB ROWS TAB NAME TAB WHO TAB ENV,
;                                      COLS 0 from a client not on a terminal
;                      L list sessions WHO
;                      K kill the server WHO
;                      C a command     TMUX US TMUX_PANE US CWD US TTY US PID US
;                                      WORD US WORD ..., US ASCII's unit
;                                      separator, 31
;                      WHO             TTY TAB PID: the client's terminal,
;                                      empty for none, and its process id
;                      ENV             the client's environment, NAME=VALUE US
;                                      NAME=VALUE ...
;                      I input         the keys typed
;                      S size          COLS TAB ROWS
;                      D data          bytes of standard input, none its end
;   server to client   O output        bytes for the terminal
;                      R read          standard input asked for, sent as D
;                      X exit          STATUS TAB LINES: printed as the client
;                                      leaves with the status
;
; A connection keeps what it has read in a buffer of its own until a whole
; message is there.  Its descriptor blocks: it is read when poll says
; there is something to read.

(module tmux/proto)


(import x/core/doors str-make str->ptr ptr->int int->ptr ptr-ref ptr-set! ptr-call str-byte-len str-byte-sub
  ffi-dlopen ffi-dlsym)

; libc, looked up when a connection is made, as vt/vt looks it up when
; a screen is: a handle is a fact of the process, and every message sent
; or read calls these.
(def %c-write ()) (def %c-read ()) (def %c-memmove ()) (def %c-memcpy ())
(def %resolve!
  (fn (_)
    (def lib (ffi-dlopen () 1))
    (set! %c-write (ffi-dlsym lib "write"))
    (set! %c-read (ffi-dlsym lib "read"))
    (set! %c-memmove (ffi-dlsym lib "memmove"))
    (set! %c-memcpy (ffi-dlsym lib "memcpy"))))
(def %int (fn (_ r) (if (> r 2147483647) (- r 4294967296) r)))

; The most a connection holds unread.
(def %capacity 262144)

; A connection: (FD BUFFER FILL), FILL a one-slot list.
(def proto-conn (fn (_ fd) (%resolve!) (list fd (str-make (+ %capacity 1)) (list 0))))
(def proto-fd (fn (_ c) (first c)))

; N bytes at pointer P sent as a message of TYPE (a character code): the
; whole of it, a short write written on.  Answers #f when the peer has gone.
(def proto-send!
  (fn (_ fd type p n)
    (def head (str-make 6))
    (def at (str->ptr head))
    (ptr-set! at 0 type 1)
    (ptr-set! at 1 (& (>> n 24) 255) 1) (ptr-set! at 2 (& (>> n 16) 255) 1)
    (ptr-set! at 3 (& (>> n 8) 255) 1) (ptr-set! at 4 (& n 255) 1)
    (if (%write-all fd (ptr->int at) 5) (%write-all fd (ptr->int p) n) #f)))
(def %write-all
  (fn (self fd p n)
    (if (= n 0) #t
      ((fn (_ w) (if (< w 1) #f (self fd (+ p w) (- n w))))
       (%int (ptr-call %c-write fd (int->ptr p) n))))))

(def proto-send-text! (fn (_ fd type s) (proto-send! fd type (str->ptr s) (str-byte-len s))))

; Whatever the socket has read into the connection: answers the count, 0
; at the peer's end, below 0 on an error or with the buffer full.
(def proto-fill!
  (fn (_ c)
    (def fill (first (List ref 2 c)))
    (def room (- %capacity fill))
    (if (= room 0) -1
      ((fn (_ got) (if (< 0 got) (%set-first! (List ref 2 c) (+ fill got)) ()) got)
       (%int (ptr-call %c-read (first c) (int->ptr (+ (ptr->int (str->ptr (List ref 1 c))) fill)) room))))))

; Each whole message the connection holds handed to (F TYPE ADDRESS COUNT),
; in order, and dropped; a message read in part is kept.
(def proto-each!
  (fn (_ c f)
    (def buf (str->ptr (List ref 1 c)))
    (def fill (first (List ref 2 c)))
    (def used
      ((fn (self at)
         (if (< (- fill at) 5) at
           ((fn (_ n)
              (if (< (- fill at) (+ n 5)) at
                (do (f (ptr-ref buf at 1) (+ (ptr->int buf) (+ at 5)) n)
                    (self (+ at (+ n 5))))))
            (| (<< (ptr-ref buf (+ at 1) 1) 24) (| (<< (ptr-ref buf (+ at 2) 1) 16)
               (| (<< (ptr-ref buf (+ at 3) 1) 8) (ptr-ref buf (+ at 4) 1)))))))
       0))
    (if (< 0 used)
      (do (ptr-call %c-memmove buf (int->ptr (+ (ptr->int buf) used)) (- fill used))
          (%set-first! (List ref 2 c) (- fill used)))
      ())))

; A payload's bytes as a string, for the payloads that are text.
(def proto-text
  (fn (_ p n)
    (def s (str-make (+ n 1)))
    (ptr-call %c-memcpy (str->ptr s) (int->ptr p) n)
    (ptr-set! (str->ptr s) n 0 1)
    (str-byte-sub s 0 n)))

; A text payload's fields, split at its tabs.
(def proto-fields (fn (_ text) (Str8 split "\t" text)))

(provide tmux/proto proto-conn proto-fd proto-send! proto-send-text! proto-fill! proto-each!
  proto-text proto-fields)
