; # x-tmux -- a terminal multiplexer on x-lang
;
; ## tmux/client.x -- a command, sent to the server
;
; @author [Jon Ruttan](jonruttan@gmail.com)
; @copyright 2026 Jon Ruttan
; @license MIT No Attribution (MIT-0)
;
; Each command connects to the server's socket and sends one message
; (tmux/proto).  New and attach then show a session on this terminal:
; the terminal raw, what is typed sent to the server, what the server
; sends written out, until the server sends the client away; the line it
; sends with that is printed as the terminal is given back.  New starts
; the server when there is none.

(module tmux/client)

(import x/sys/posix)
(import x/sys/proc)
(import x/repl/term)
(import x/sys/file)
(import x/sys/socket)
(import x/sys/gc)
(import tmux/proto proto-conn proto-fd proto-send! proto-send-text! proto-fill! proto-each! proto-text
  proto-fields)
(import tmux/server tmux-serve)

(import x/core/doors str-make str->ptr ptr->str ptr->int int->ptr ptr-ref ptr-set! ptr-call str-byte-len ffi-dlopen ffi-dlsym)
(import tmux/num tmux-num tmux-int)
(def %num tmux-num)
(def %to-int (fn (_ s) (tmux-int s 10)))
(def %int (fn (_ r) (if (> r 2147483647) (- r 4294967296) r)))
; libc, looked up as each command starts: a handle is a fact of the
; process, and each key read and each of the server's writes calls these.
(def %c-write ()) (def %c-read ()) (def %c-recv ()) (def %c-ttyname ())
(def %resolve!
  (fn (_)
    (def lib (ffi-dlopen () 1))
    (set! %c-write (ffi-dlsym lib "write"))
    (set! %c-read (ffi-dlsym lib "read"))
    (set! %c-recv (ffi-dlsym lib "recv"))
    (set! %c-ttyname (ffi-dlsym lib "ttyname"))))

; Who this client is, as tmux's tells its server: the terminal on its
; standard input, empty for none, and its process id, joined by SEP.
(def %who
  (fn (_ sep)
    (def p (ptr-call %c-ttyname 0))
    (Str8 append (if (= (ptr->int p) 0) "" (ptr->str p)) sep (%num (Sys getpid)))))
(def %write (fn (_ fd s) (ptr-call %c-write fd (str->ptr s) (str-byte-len s))))
(def %esc
  (fn (_ text)
    (def e (str-make 1))
    (ptr-set! (str->ptr e) 0 27 1)
    (Str8 append e text)))

; A connection to the server at PATH, or nil when none answers.
(def %connect (fn (_ path) (guard (e ()) (proto-conn (Socket unix-connect path)))))

; A server started at PATH, reading FILES as it starts: the socket made
; here, so a client can connect as soon as this returns, and a process
; forked off to serve it, apart from this terminal.
(def %start!
  (fn (_ path files)
    (def parts (Str8 split "/" path))
    (def dir (Str8 join "/" (List take (- (List length parts) 1) parts)))
    (guard (e ()) (File mkdir dir 448))
    (guard (e ()) (File unlink path))
    (def fd (Socket unix-listen path))
    (def pid (Sys fork))
    (if (= pid 0)
      (do (Sys setsid)
          (Proc quiet!)
          (Sys exit (tmux-serve fd path files)))
      (Socket close fd))))

; The terminal's size, (COLS . ROWS); 80 x 24 when it is not one.
(def %size (fn (_) (guard (e (pair 80 24)) (if (Term tty? 0) (Term window 0) (pair 80 24)))))

; A message sent (none when TEXT is nil) and the server's answer waited
; for: answers the exit status, the server's line printed.
(def %ask
  (fn (_ c type text)
    (unless (null? text) (proto-send-text! (proto-fd c) type text))
    ((fn (self)
       (if (< 0 (proto-fill! c))
         ((fn (_ out) (if (null? out) (self) (%finish out)))
          (%answer c))
         (%finish (pair 1 "[lost server]")))))))

; Standard input sent to the server as it is read, 32768 bytes a message
; at most, and a message of none at its end.
(def %send-stdin!
  (fn (_ c)
    (def buf (str-make 32769))
    ((fn (self)
       ((fn (_ got)
          (if (< 0 got) (do (proto-send! (proto-fd c) 68 (str->ptr buf) got) (self))
            (proto-send! (proto-fd c) 68 (str->ptr buf) 0)))
        (%int (ptr-call %c-read 0 (str->ptr buf) 32768)))))))

; The server's exit message in what C holds, as (STATUS . LINE), or nil;
; output for the terminal written out, and standard input sent when it
; is asked for.
(def %answer
  (fn (_ c)
    (def out (list ()))
    (proto-each! c
      (fn (_ type p n)
        (match
          ((= type 79) (ptr-call %c-write 1 (int->ptr p) n))
          ((= type 82) (%send-stdin! c))
          ((= type 88)
            ((fn (_ text)
               (def tab (Str8 index-of "\t" text))
               (%set-first! out (pair (%to-int (Str8 sub 0 tab text)) (Str8 sub (+ tab 1) (- (str-byte-len text) (+ tab 1)) text))))
             (proto-text p n)))
          (#t ()))))
    (first out)))

(def %finish
  (fn (_ out)
    (unless (= (Str8 length (rest out)) 0)
      (%write (if (= (first out) 0) 1 2) (Str8 append (rest out) "\n")))
    (first out)))

; A session shown on this terminal: TYPE and TEXT the message that asks
; for it.  Answers the exit status.
; The terminal is taken only once the server's first message is output: a
; refusal comes as an exit message first, and is printed as any other.
(def %show
  (fn (_ c type text)
    (proto-send-text! (proto-fd c) type text)
    (Sys poll (list (pair (proto-fd c) (list (lit in)))) -1)
    (if (= (%first-type c) 88)
      (%ask c 0 ())
      (do (def token (Term raw! 0))
          (%write 1 (%esc "[?1049h"))
          (def out (guard (e (pair 1 "[lost server]")) (%relay c (%size))))
          (%write 1 (Str8 append (%esc "[0m") (%esc "[?1049l")))
          (Term restore! 0 token)
          (%finish out)))))

; The type of the next message from the server, left unread: recv with
; MSG_PEEK.
(def %first-type
  (fn (_ c)
    (def b (str-make 2))
    (if (< 0 (%int (ptr-call %c-recv (proto-fd c) (str->ptr b) 1 2)))
      (ptr-ref (str->ptr b) 0 1)
      0)))

; Keys to the server, its output to the terminal, a change of size told,
; until the server sends this client away.  The heap is collected every
; 64 rounds: x collects only when asked, and a client stays as long as
; it is attached.
(def %relay
  (fn (_ c size)
    (def buf (str-make 4097))
    (def fd (proto-fd c))
    (def rounds (list 0))
    ((fn (self size)
       (%set-first! rounds (+ (first rounds) 1))
       (when (= (first rounds) 64) (do (Heap collect) (%set-first! rounds 0)))
       (def ready (Sys poll (list (pair 0 (list (lit in))) (pair fd (list (lit in)))) 500))
       (def keys (List find (fn (_ r) (= (first r) 0)) ready))
       (def now (%size))
       (unless (if (= (first now) (first size)) (= (rest now) (rest size)) #f)
         (proto-send-text! fd 83 (Str8 append (%num (first now)) "\t" (%num (rest now)))))
       (def typed (if (null? keys) 1 (%int (ptr-call %c-read 0 (str->ptr buf) 4096))))
       (when (if (null? keys) #f (< 0 typed)) (proto-send! fd 73 (str->ptr buf) typed))
       (match
         ((< typed 1) (pair 1 "[lost tty]"))
         ((null? (List find (fn (_ r) (= (first r) fd)) ready)) (self now))
         ((< (proto-fill! c) 1) (pair 1 "[lost server]"))
         (#t ((fn (_ out) (if (null? out) (self now) out)) (%answer c)))))
     size)))

(def %size-text (fn (_) ((fn (_ s) (Str8 append (%num (first s)) "\t" (%num (rest s)))) (%size))))

; new-session: a session NAME (empty for the next number) made, shown
; unless DETACHED; a server started for it reads FILES.
(def tmux-new
  (fn (_ path files detached name)
    (%resolve!)
    (when (if (not detached) (not (Term tty? 0)) #f)
      (do (%write 2 "open terminal failed: not a terminal\n") (Sys exit 1)))
    (def c ((fn (_ c) (if (null? c) (do (%start! path files) (%connect path)) c)) (%connect path)))
    (def text (Str8 append (%size-text) "\t" (if detached "1" "0") "\t" name "\t" (%cwd) "\t" (%who "\t") (%environ)))
    (match
      ((null? c) (do (%write 2 (Str8 append "error connecting to " path "\n")) 1))
      (detached (%ask c 78 text))
      (#t (%show c 78 text)))))

; attach-session: the session NAME, or the newest, shown.  Not on a
; terminal, the size sent is 0 x 0, and the server answers whether the
; session is there before it refuses.
(def tmux-attach
  (fn (_ path name)
    (%resolve!)
    (def c (%connect path))
    (match
      ((null? c) (do (%write 2 "no sessions\n") 1))
      ((Term tty? 0) (%show c 65 (Str8 append (%size-text) "\t" name "\t" (%who "\t") (%environ))))
      (#t (%ask c 65 (Str8 append "0\t0\t" name "\t" (%who "\t") (%environ)))))))

; list-sessions and kill-server: TYPE asked of the server.
(def tmux-ask
  (fn (_ path type)
    (%resolve!)
    (def c (%connect path))
    (if (null? c)
      (do (%write 2 (Str8 append "no server running on " path "\n")) 1)
      (%ask c type (%who "\t")))))

; Any other command, its WORDS sent to the server with TMUX and
; TMUX_PANE, which name the pane it is typed in, and the directory it is
; run in, where run-shell and if-shell run theirs, and read there, as tmux
; reads them once it has a server: what it writes printed, its message
; on standard error, and tmux's status answered.
(def tmux-command
  (fn (_ path words)
    (%resolve!)
    (def c (%connect path))
    (def us (%us))
    (def env (fn (_ name) ((fn (_ v) (if (null? v) "" v)) (Sys getenv name))))
    (if (null? c)
      (do (%write 2 (Str8 append "no server running on " path "\n")) 1)
      (%ask c 67 (Str8 join us (pair (env "TMUX") (pair (env "TMUX_PANE") (pair (%cwd) (pair (%who us) words)))))))))

; The directory this runs in, as tmux names it: by PWD when that is the
; same directory, so a link in the path stays as the shell wrote it.
(def %cwd
  (fn (_)
    (def here (Sys getcwd))
    (def pwd (Sys getenv "PWD"))
    (match
      ((null? pwd) here)
      ((not (= (Sys chdir pwd) 0)) here)
      ((str=? (Sys getcwd) here) pwd)
      (#t (do (Sys chdir here) here)))))

; The unit separator, between a message's words.
(def %us (fn (_) ((fn (_ us) (ptr-set! (str->ptr us) 0 31 1) us) (str-make 1))))

; The client's environment as a message's last field: a tab, then its
; NAME=VALUE entries split by the unit separator.
(def %environ (fn (_) (Str8 append "\t" (Str8 join (%us) (Sys environ)))))

(provide tmux/client tmux-new tmux-attach tmux-ask tmux-command)
