; # x-tmux -- a terminal multiplexer on x-lang
;
; ## tmux/command.x -- a command line, read as tmux reads one
;
; @author [Jon Ruttan](jonruttan@gmail.com)
; @copyright 2026 Jon Ruttan
; @license MIT No Attribution (MIT-0)
;
; A line is commands separated by `;` or a newline, each words: separated
; by spaces, quoted with '...' as they are or "..." with backslash
; escapes, a quote left open running to the end, and a backslash outside
; them taking the next character as it is, so `\;` is a semicolon and not
; a separator, and a backslash before a newline joining the lines.  A `#`
; starting a word starts a comment to the line's end, and `{` as a word
; takes the text to its `}` as one word, newlines and all.  A command's
; first word is its name, tmux's or an alias, or a prefix of only one
; name; then flags, each letter one, a letter that takes a value taking
; the rest of its word or the next; then its arguments.  Text that does
; not read is refused whole, with tmux's message, and none of it runs.
; A command of tmux's that x-tmux does not run reads, its words its
; arguments, and is refused as it runs.  The messages are tmux's, which
; the status line shows with a capital.

(module tmux/command)

(import x/sys/gc)

; tmux 3.8's commands, in its order: a prefix is looked for among these.
(def %names
  (lit ("attach-session" "bind-key" "break-pane" "capture-pane" "choose-buffer" "choose-client" "choose-tree"
        "clear-history" "clear-prompt-history" "clock-mode" "command-prompt" "confirm-before" "copy-mode"
        "customize-mode" "delete-buffer" "detach-client" "display-menu" "display-message" "display-popup"
        "display-panes" "find-window" "has-session" "if-shell" "join-pane" "kill-pane" "kill-server"
        "kill-session" "kill-window" "last-pane" "last-window" "link-window" "list-buffers" "list-clients"
        "list-commands" "list-keys" "list-panes" "list-sessions" "list-windows" "load-buffer" "lock-client"
        "lock-server" "lock-session" "move-pane" "move-window" "new-pane" "new-session" "new-window"
        "next-layout" "next-window" "paste-buffer" "pipe-pane" "previous-layout" "previous-window"
        "refresh-client" "rename-session" "rename-window" "resize-pane" "resize-window" "respawn-pane"
        "respawn-window" "rotate-window" "run-shell" "save-buffer" "select-layout" "select-pane"
        "select-window" "send-keys" "send-prefix" "server-access" "set-buffer" "set-environment" "set-hook"
        "set-option" "set-window-option" "show-buffer" "show-environment" "show-hooks" "show-messages"
        "show-options" "show-prompt-history" "show-window-options" "source-file" "split-window"
        "start-server" "suspend-client" "swap-pane" "swap-window" "switch-client" "switch-mode" "unbind-key"
        "unlink-window" "wait-for")))

; tmux 3.8's aliases: (ALIAS . NAME).
(def %aliases
  (lit (("attach" . "attach-session") ("bind" . "bind-key") ("breakp" . "break-pane")
        ("capturep" . "capture-pane") ("clearhist" . "clear-history") ("clearphist" . "clear-prompt-history")
        ("confirm" . "confirm-before") ("deleteb" . "delete-buffer") ("detach" . "detach-client")
        ("menu" . "display-menu") ("display" . "display-message") ("popup" . "display-popup")
        ("displayp" . "display-panes") ("findw" . "find-window") ("has" . "has-session") ("if" . "if-shell")
        ("joinp" . "join-pane") ("killp" . "kill-pane") ("killw" . "kill-window") ("lastp" . "last-pane")
        ("last" . "last-window") ("linkw" . "link-window") ("lsb" . "list-buffers") ("lsc" . "list-clients")
        ("lscm" . "list-commands") ("lsk" . "list-keys") ("lsp" . "list-panes") ("ls" . "list-sessions")
        ("lsw" . "list-windows") ("loadb" . "load-buffer") ("lockc" . "lock-client") ("lock" . "lock-server")
        ("locks" . "lock-session") ("movep" . "move-pane") ("movew" . "move-window") ("newp" . "new-pane")
        ("new" . "new-session") ("neww" . "new-window") ("nextl" . "next-layout") ("next" . "next-window")
        ("pasteb" . "paste-buffer") ("pipep" . "pipe-pane") ("prevl" . "previous-layout")
        ("prev" . "previous-window") ("refresh" . "refresh-client") ("rename" . "rename-session")
        ("renamew" . "rename-window") ("resizep" . "resize-pane") ("resizew" . "resize-window")
        ("respawnp" . "respawn-pane") ("respawnw" . "respawn-window") ("rotatew" . "rotate-window")
        ("run" . "run-shell") ("saveb" . "save-buffer") ("selectl" . "select-layout")
        ("selectp" . "select-pane") ("selectw" . "select-window") ("send" . "send-keys")
        ("setb" . "set-buffer") ("setenv" . "set-environment") ("set" . "set-option")
        ("setw" . "set-window-option") ("showb" . "show-buffer") ("showenv" . "show-environment")
        ("showmsgs" . "show-messages") ("show" . "show-options") ("showphist" . "show-prompt-history")
        ("showw" . "show-window-options") ("source" . "source-file") ("splitw" . "split-window")
        ("start" . "start-server") ("suspendc" . "suspend-client") ("swapp" . "swap-pane")
        ("swapw" . "swap-window") ("switchc" . "switch-client") ("unbind" . "unbind-key")
        ("unlinkw" . "unlink-window") ("wait" . "wait-for"))))

; The commands x-tmux runs: (NAME FLAGS VALUED LEAST MOST), the letters
; of its flags, those of its flags that take a value, and how few and how
; many arguments it takes, -1 for no limit.
(def %commands
  (lit (("bind-key" "nr" "NT" 1 -1) ("break-pane" "d" "nst" 0 0) ("capture-pane" "aCeJNpq" "ESt" 0 0) ("choose-buffer" "NrZ" "FfO" 0 1)
        ("choose-tree" "NrswZ" "FfOt" 0 1) ("clear-history" "H" "t" 0 0) ("clock-mode" "" "t" 0 0) ("command-prompt" "" "Ip" 0 1) ("confirm-before" "" "p" 1 1)
        ("copy-mode" "eu" "" 0 0) ("delete-buffer" "" "b" 0 0) ("detach-client" "" "" 0 0)
        ("display-message" "aCIlNpv" "cdFt" 0 1)
        ("display-menu" "MO" "bCHsStTxy" 1 -1) ("display-panes" "" "" 0 0) ("display-popup" "BCEkN" "bdehsStTwxy" 0 -1) ("find-window" "CiNrTZ" "t" 1 1) ("has-session" "" "t" 0 0) ("if-shell" "bF" "t" 2 3) ("join-pane" "dhv" "st" 0 0)
        ("kill-pane" "" "t" 0 0) ("kill-session" "" "t" 0 0) ("kill-window" "" "t" 0 0) ("link-window" "abdk" "st" 0 0)
        ("last-pane" "" "" 0 0) ("last-window" "" "" 0 0) ("list-buffers" "r" "FfO" 0 0) ("list-clients" "" "Fft" 0 0)
        ("list-commands" "" "F" 0 1) ("list-keys" "1aN" "PT" 0 1) ("list-panes" "as" "Fft" 0 0)
        ("list-windows" "a" "Fft" 0 0) ("load-buffer" "" "b" 1 1) ("move-pane" "dhv" "st" 0 0) ("move-window" "adkr" "st" 0 0) ("new-window" "d" "nt" 0 0)
        ("next-layout" "" "" 0 0) ("next-window" "" "" 0 0) ("paste-buffer" "p" "b" 0 0)
        ("pipe-pane" "IOo" "t" 0 1) ("previous-layout" "" "" 0 0) ("previous-window" "" "" 0 0)
        ("rename-session" "" "t" 1 1)
        ("rename-window" "" "t" 1 1)
        ("resize-pane" "DLRUZ" "" 0 1) ("respawn-pane" "k" "cet" 0 -1) ("respawn-window" "k" "cet" 0 -1) ("rotate-window" "DU" "" 0 0) ("run-shell" "bCE" "ct" 0 1) ("save-buffer" "a" "b" 1 1)
        ("select-layout" "np" "t" 0 1)
        ("select-pane" "DLRUl" "t" 0 0) ("select-window" "lnp" "t" 0 0) ("send-keys" "Hl" "Nt" 0 -1)
        ("send-prefix" "" "" 0 0) ("set-buffer" "a" "bn" 0 1) ("set-environment" "Fghru" "t" 1 2) ("set-hook" "agpRuw" "t" 1 2)
        ("set-option" "gqsuw" "" 1 2) ("set-window-option" "gqu" "" 1 2) ("show-buffer" "" "b" 0 0)
        ("show-environment" "ghs" "t" 0 1) ("show-hooks" "gpw" "t" 0 1)
        ("show-messages" "" "" 0 0) ("show-options" "gqsvw" "t" 0 1) ("show-window-options" "gv" "t" 0 1)
        ("source-file" "q" "" 1 -1) ("split-window" "hv" "t" 0 0)
        ("swap-pane" "DU" "" 0 0) ("swap-window" "d" "st" 0 0) ("switch-client" "lnpZ" "ctT" 0 0) ("unbind-key" "anq" "T" 0 1) ("unlink-window" "k" "t" 0 0) ("wait-for" "LSU" "" 1 1))))

(def %char (fn (_ s i) (Str8 sub i 1 s)))
(import x/core/doors str-byte-len str-byte-sub str-byte-ref int/ int%)
(import tmux/num tmux-num)
(def %prefix? (fn (_ p s) (if (<= (str-byte-len p) (str-byte-len s)) (str=? p (str-byte-sub s 0 (str-byte-len p))) #f)))
(def %has? (fn (_ letters c) (not (null? (List find (fn (_ x) (str=? x c)) (%letters letters))))))
(def %letters
  (fn (_ s) ((fn (self i) (if (= i (Str8 length s)) () (pair (%char s i) (self (+ i 1))))) 0)))

; --- words --------------------------------------------------------------

; TEXT as commands, each (LINE . WORDS), LINE where it starts, from 1:
; (#t COMMANDS), or (#f LINE MESSAGE) for a backslash that ends the text
; or a `{` that no `}` closes.
(def %words
  (fn (_ text)
    (def n (Str8 length text))
    (def end-word (fn (_ word words) (if (null? word) words (pair word words))))
    (def end-command (fn (_ at words done) (if (null? words) done (pair (pair at (List reverse words)) done))))
    ; a `{...}` word is (TEXT) until more is added to it, so %command
    ; knows it for a block
    (def add (fn (_ word s) (Str8 append (match ((null? word) "") ((str? word) word) (#t (first word))) s)))
    ; at I on LINE: WORD the word so far, nil for none; WORDS this
    ; command's, the latest first, the command started on AT; DONE the
    ; commands before, the latest first.  x collects only when asked, and
    ; a step leaves its garbage, so the heap is collected every 256 bytes.
    ((fn (self i line at word words done)
       (when (= (& i 255) 0) (Heap collect))
       (def start (if (if (null? word) (null? words) #f) line at))
       (if (= i n)
         (list #t (List reverse (end-command at (end-word word words) done)))
         ((fn (_ c)
            (match
              ((if (str=? c " ") #t (str=? c "\t")) (self (+ i 1) line at () (end-word word words) done))
              ((str=? c "\n") (self (+ i 1) (+ line 1) at () () (end-command at (end-word word words) done)))
              ((str=? c ";") (self (+ i 1) line at () () (end-command at (end-word word words) done)))
              ((if (str=? c "#") (null? word) #f) (self (%line-end text i) line at word words done))
              ((str=? c "\\")
                (match
                  ((= (+ i 1) n) (list #f line "syntax error"))
                  ((str=? (%char text (+ i 1)) "\n") (self (+ i 2) (+ line 1) at word words done))
                  (#t (self (+ i 2) line start (add word (%char text (+ i 1))) words done))))
              ((if (str=? c "{") (null? word) #f)
                ((fn (_ b)
                   (if (null? b) (list #f (+ 1 (%newlines text 0 n)) "syntax error")
                     (self (first b) (+ line (%newlines text i (first b))) start (list (rest b)) words done)))
                 (%block text (+ i 1))))
              ((if (str=? c "'") #t (str=? c "\""))
                ((fn (_ q) (self (first q) (+ line (%newlines text i (first q))) start (add word (rest q)) words done))
                 (%quoted text (+ i 1) c)))
              (#t (self (+ i 1) line start (add word c) words done))))
          (%char text i))))
     0 1 1 () () ())))

; The quoted text from I of TEXT to the quote Q that closes it, or to the
; end when none does: (NEXT . TEXT), NEXT the index after it.  Inside
; "...", a backslash takes the next character as it is.
(def %quoted
  (fn (_ line i q)
    (def n (Str8 length line))
    ((fn (self i text)
       (match
         ((= i n) (pair n text))
         ((str=? (%char line i) q) (pair (+ i 1) text))
         ((if (str=? q "\"") (if (str=? (%char line i) "\\") (< (+ i 1) n) #f) #f)
           (self (+ i 2) (Str8 append text (%char line (+ i 1)))))
         (#t (self (+ i 1) (Str8 append text (%char line i))))))
     i "")))

; The text from I of TEXT to the `}` that closes the `{` before it,
; quotes skipped and blocks inside counted: (NEXT . TEXT), or nil when
; none closes it.
(def %block
  (fn (_ text i)
    (def n (Str8 length text))
    ((fn (self j depth)
       (if (= j n) ()
         ((fn (_ c)
            (match
              ((if (str=? c "'") #t (str=? c "\"")) (self (first (%quoted text (+ j 1) c)) depth))
              ((str=? c "\\") (self (%min n (+ j 2)) depth))
              ((str=? c "{") (self (+ j 1) (+ depth 1)))
              ((str=? c "}") (if (= depth 0) (pair (+ j 1) (Str8 sub i (- j i) text)) (self (+ j 1) (- depth 1))))
              (#t (self (+ j 1) depth))))
          (%char text j))))
     i 0)))

; The index of the newline after I in TEXT, or its end.
(def %line-end
  (fn (_ text i)
    ((fn (self j) (if (if (< j (Str8 length text)) (not (str=? (%char text j) "\n")) #f) (self (+ j 1)) j)) i)))

; How many newlines TEXT holds from I up to J.
(def %newlines
  (fn (_ text i j)
    ((fn (self k acc) (if (< k j) (self (+ k 1) (if (str=? (%char text k) "\n") (+ acc 1) acc)) acc)) i 0)))
(def %min (fn (_ a b) (if (< a b) a b)))

; --- names --------------------------------------------------------------

; The tmux commands whose names start with WORD, in tmux's order.
(def command-matches (fn (_ word) (List filter (fn (_ name) (%prefix? word name)) %names)))

; The command WORD names, as tmux finds it: an alias, a whole name, or a
; prefix of only one name; (#t NAME) or (#f MESSAGE).
(def command-find
  (fn (_ word)
    (def alias (List find (fn (_ a) (str=? (first a) word)) %aliases))
    (match
      ((not (null? alias)) (list #t (rest alias)))
      ((not (null? (List find (fn (_ x) (str=? x word)) %names))) (list #t word))
      (#t ((fn (_ matches)
             (match
               ((null? matches) (list #f (Str8 append "unknown command: " word)))
               ((null? (rest matches)) (list #t (first matches)))
               (#t (list #f (Str8 append "ambiguous command: " word ", could be: " (Str8 join ", " matches))))))
           (command-matches word))))))

; --- commands -----------------------------------------------------------

; WORDS read as a command: (#t (NAME FLAGS ARGS)), FLAGS ((LETTER .
; VALUE) ...), VALUE #t for a flag that takes none, or (#f MESSAGE).  A
; word that was a `{...}` block comes as (TEXT); a command with blocks
; among its arguments is (NAME FLAGS ARGS BLOCKS), BLOCKS their places
; in ARGS from 0, so it is written back with its braces.
(def %command
  (fn (_ given)
    (def r (%command-of (List map (fn (_ w) (if (str? w) w (first w))) given)))
    (if (first r) (list #t (%blocks (List ref 1 r) given)) r)))
(def %blocks
  (fn (_ c given)
    (def args (List ref 2 c))
    (def tail ((fn (self xs k) (if (< k 1) xs (self (rest xs) (- k 1)))) given (- (List length given) (List length args))))
    (def marked
      ((fn (self xs i acc) (if (null? xs) (List reverse acc) (self (rest xs) (+ i 1) (if (str? (first xs)) acc (pair i acc)))))
       tail 0 ()))
    (if (null? marked) c (list (first c) (List ref 1 c) args marked))))
(def %command-of
  (fn (_ words)
    (def found (command-find (first words)))
    (def name (List ref 1 found))
    (def spec (if (first found) (List find (fn (_ c) (str=? (first c) name)) %commands) ()))
    (def say (fn (_ text) (list #f (Str8 append "command " name ": " text))))
    (match
      ((not (first found)) found)
      ((null? spec) (list #t (list name #f (rest words))))
      (#t
        ((fn (self ws flags)
           (match
             ((if (null? ws) #f (str=? (first ws) "--")) (%arguments spec name (List reverse flags) (rest ws)))
             ((if (null? ws) #t (if (< (Str8 length (first ws)) 2) #t (not (str=? (%char (first ws) 0) "-"))))
               (%arguments spec name (List reverse flags) ws))
             (#t
               ((fn (each letters flags-of)
                  (match
                    ((null? letters) (self (rest ws) flags-of))
                    ((%has? (List ref 1 spec) (first letters)) (each (rest letters) (pair (pair (first letters) #t) flags-of)))
                    ((%has? (List ref 2 spec) (first letters))
                      (do (def tail (Str8 join "" (rest letters)))
                          (match
                            ((< 0 (Str8 length tail)) (self (rest ws) (pair (pair (first letters) tail) flags-of)))
                            ((null? (rest ws)) (say (Str8 append "-" (first letters) " expects an argument")))
                            (#t (self (rest (rest ws)) (pair (pair (first letters) (first (rest ws))) flags-of))))))
                    (#t (say (Str8 append "unknown flag -" (first letters))))))
                (rest (%letters (first ws))) flags))))
         (rest words) ())))))

; NAME's arguments ARGS checked against SPEC's counts.
(def %arguments
  (fn (_ spec name flags args)
    (def n (List length args))
    (match
      ((< n (List ref 3 spec))
        (list #f (Str8 append "command " name ": too few arguments (need at least " (%str (List ref 3 spec)) ")")))
      ((if (< -1 (List ref 4 spec)) (< (List ref 4 spec) n) #f)
        (list #f (Str8 append "command " name ": too many arguments (need at most " (%str (List ref 4 spec)) ")")))
      (#t (list #t (list name flags args))))))

(def %str tmux-num)

; LINE read as tmux reads a command line: (#t ((NAME FLAGS ARGS) ...)),
; or (#f MESSAGE) for the first thing that does not read.  A command of
; tmux's that x-tmux does not run has #f for its flags.
(def command-parse
  (fn (_ line)
    ((fn (_ r) (if (first r) (list #t (List map rest (List ref 1 r))) (list #f (List ref 2 r))))
     (command-read line))))

; TEXT read as tmux reads a file of commands: (#t ((LINE NAME FLAGS ARGS)
; ...)), LINE where each starts, or (#f LINE MESSAGE) for the first thing
; that does not read.
(def command-read
  (fn (_ text)
    (def w (%words text))
    (if (not (first w)) w
      ((fn (self cs done)
         (if (null? cs) (list #t (List reverse done))
           ((fn (_ c) (if (first c) (self (rest cs) (pair (pair (first (first cs)) (List ref 1 c)) done)) (list #f (first (first cs)) (List ref 1 c))))
            (%command (rest (first cs))))))
       (List ref 1 w) ()))))

; ARGS, the words after a key bound to them, read as commands: one word
; read as a line, else the words themselves, a `;` word between commands.
(def command-list
  (fn (_ args)
    (if (null? (rest args)) (command-parse ((fn (_ a) (if (str? a) a (first a))) (first args))) (command-words args))))

; Command C's arguments, each block one as the reader gives it, (TEXT),
; so a command handed them on keeps its blocks.
(def command-arguments
  (fn (_ c)
    (def marked (if (< 3 (List length c)) (List ref 3 c) ()))
    ((fn (self xs i acc)
       (if (null? xs) (List reverse acc)
         (self (rest xs) (+ i 1) (pair (if (List any? (fn (_ k) (= k i)) marked) (list (first xs)) (first xs)) acc))))
     (List ref 2 c) 0 ())))

; WORDS, a shell's or a binding's, read as commands, a `;` word between
; them: (#t ((NAME FLAGS ARGS) ...)), or (#f MESSAGE).
(def command-words
  (fn (_ args)
    ((fn (self ws words done)
       (def finish
         (fn (_ done)
           ((fn (each cs acc)
              (if (null? cs) (list #t (List reverse acc))
                ((fn (_ c) (if (first c) (each (rest cs) (pair (List ref 1 c) acc)) c)) (%command (first cs)))))
            (List reverse done) ())))
       (match
         ((null? ws) (finish (if (null? words) done (pair (List reverse words) done))))
         ((if (str? (first ws)) (str=? (first ws) ";") #f) (self (rest ws) () (if (null? words) done (pair (List reverse words) done))))
         (#t (self (rest ws) (pair (first ws) words) done))))
     args () ())))

; The value of flag LETTER in FLAGS, #t for one that takes none, or nil
; when it was not given.
(def command-flag
  (fn (_ flags letter)
    ((fn (_ f) (if (null? f) () (rest f))) (List find (fn (_ f) (str=? (first f) letter)) flags))))

; --- usage --------------------------------------------------------------------

; The commands the client runs itself, as %commands has them.
(def %client-commands
  (lit (("attach-session" "" "t" 0 0) ("kill-server" "" "" 0 0) ("list-sessions" "" "" 0 0) ("new-session" "d" "s" 0 0))))

; Each command's usage as tmux 3.8a's list-commands writes it, after its
; name and alias.
(def %usages
  (lit (("attach-session" . "[-dErx] [-c working-directory] [-f flags] [-t target-session]")
        ("bind-key" . "[-nr] [-T key-table] [-N note] key [command [argument ...]]")
        ("break-pane" . "[-abdPW] [-F format] [-n window-name] [-s src-pane] [-t dst-window] [-x width] [-y height] [-X x-position] [-Y y-position]")
        ("capture-pane" . "[-aCeFHIJLMNpPqRT] [-b buffer-name] [-E end-line] [-S start-line] [-t target-pane]")
        ("choose-buffer" . "[-kNrZ] [-F format] [-f filter] [-K key-format] [-O sort-order] [-t target-pane] [template]")
        ("choose-tree" . "[-GhikNrswyZ] [-F format] [-f filter] [-K key-format] [-O sort-order] [-t target-pane] [template]")
        ("clear-history" . "[-H] [-t target-pane]")
        ("clock-mode" . "[-t target-pane]")
        ("command-prompt" . "[-1CbeFiklNP] [-I inputs] [-p prompts] [-t target-client] [-T prompt-type] [template]")
        ("confirm-before" . "[-by] [-c confirm-key] [-p prompt] [-t target-client] command")
        ("copy-mode" . "[-dekHMqSu] [-s src-pane] [-t target-pane]")
        ("delete-buffer" . "[-b buffer-name]")
        ("detach-client" . "[-aP] [-E shell-command] [-s target-session] [-t target-client]")
        ("display-message" . "[-aCIjlNpv] [-c target-client] [-d delay] [-F format] [-t target-pane] [message]")
        ("display-panes" . "[-kNZ] [-d duration] [-s source-window] [-t target-pane] [template]")
        ("find-window" . "[-CiNrTZ] [-t target-pane] match-string")
        ("display-menu" . "[-MO] [-b border-lines] [-c target-client] [-C starting-choice] [-H selected-style] [-s style] [-S border-style] [-t target-pane] [-T title] [-x position] [-y position] name [key] [command] ...")
        ("display-popup" . "[-BCEkN] [-b border-lines] [-c target-client] [-d start-directory] [-e environment] [-h height] [-s style] [-S border-style] [-t target-pane] [-T title] [-w width] [-x position] [-y position] [shell-command [argument ...]]")
        ("has-session" . "[-t target-session]")
        ("if-shell" . "[-bF] [-t target-pane] shell-command command [command]")
        ("join-pane" . "[-bdfhv] [-l size] [-s src-pane] [-t dst-pane]")
        ("kill-pane" . "[-a] [-f filter] [-t target-pane]")
        ("kill-server" . "")
        ("kill-session" . "[-aCg] [-f filter] [-t target-session]")
        ("kill-window" . "[-a] [-f filter] [-t target-window]")
        ("link-window" . "[-abdk] [-s src-window] [-t dst-window]")
        ("last-pane" . "[-deZ] [-t target-window]")
        ("last-window" . "[-t target-session]")
        ("list-buffers" . "[-F format] [-f filter] [-O order]")
        ("list-clients" . "[-F format] [-f filter] [-O order][-t target-session]")
        ("list-commands" . "[-F format] [command]")
        ("list-keys" . "[-1aNr] [-F format] [-O order] [-P prefix-string][-T key-table] [key]")
        ("list-panes" . "[-asr] [-F format] [-f filter] [-O order][-t target-window]")
        ("list-sessions" . "[-r] [-F format] [-f filter] [-O order]")
        ("list-windows" . "[-ar] [-F format] [-f filter] [-O order][-t target-session]")
        ("load-buffer" . "[-b buffer-name] [-t target-client] path")
        ("move-pane" . "[-bdfhMv] [-D lines] [-l size] [-L columns] [-P position] [-R columns] [-s src-pane] [-t dst-pane] [-U lines] [-X x-position] [-Y y-position] [-z z-index]")
        ("move-window" . "[-abdkr] [-s src-window] [-t dst-window]")
        ("new-session" . "[-AdDEPX] [-c start-directory] [-e environment] [-F format] [-f flags] [-n window-name] [-s session-name] [-t target-session] [-x width] [-y height] [shell-command [argument ...]]")
        ("new-window" . "[-abdEkPS] [-c start-directory] [-e environment] [-F format] [-n window-name] [-t target-window] [shell-command [argument ...]]")
        ("next-layout" . "[-t target-window]")
        ("next-window" . "[-a] [-t target-session]")
        ("paste-buffer" . "[-dprS] [-s separator] [-b buffer-name] [-t target-pane]")
        ("pipe-pane" . "[-IOo] [-t target-pane] [shell-command]")
        ("previous-layout" . "[-t target-window]")
        ("previous-window" . "[-a] [-t target-session]")
        ("rename-session" . "[-t target-session] new-name")
        ("rename-window" . "[-t target-window] new-name")
        ("resize-pane" . "[-MTZ] [-D lines] [-L columns] [-R columns] [-U lines] [-x width] [-y height] [-t target-pane]")
        ("respawn-pane" . "[-Ek] [-c start-directory] [-e environment] [-t target-pane] [shell-command [argument ...]]")
        ("respawn-window" . "[-Ek] [-c start-directory] [-e environment] [-t target-window] [shell-command [argument ...]]")
        ("rotate-window" . "[-DUZ] [-t target-window]")
        ("run-shell" . "[-bCE] [-c start-directory] [-d delay] [-t target-pane] [shell-command [argument ...]]")
        ("save-buffer" . "[-a] [-b buffer-name] path")
        ("select-layout" . "[-Enop] [-t target-pane] [layout-name]")
        ("select-pane" . "[-DdeLlMmRUZ] [-T title] [-t target-pane]")
        ("select-window" . "[-lnpT] [-t target-window]")
        ("send-keys" . "[-FHKlMRX] [-c target-client] [-N repeat-count] [-t target-pane] [key ...]")
        ("send-prefix" . "[-2] [-t target-pane]")
        ("set-buffer" . "[-aw] [-b buffer-name] [-n new-buffer-name] [-t target-client] [data]")
        ("set-environment" . "[-Fhgru] [-t target-session] variable [value]")
        ("set-hook" . "[-agpERTuw] [-B name:what:format] [-t target-pane] [hook] [command]")
        ("set-option" . "[-aFgopqsuUw] [-t target-pane] option [value]")
        ("set-window-option" . "[-aFgoqu] [-t target-window] option [value]")
        ("show-buffer" . "[-b buffer-name]")
        ("show-environment" . "[-hgs] [-t target-session] [variable]")
        ("show-hooks" . "[-Bgpw] [-F format] [-t target-pane] [hook]")
        ("show-messages" . "[-JT] [-t target-client]")
        ("show-options" . "[-AgHpqsvw] [-F format] [-t target-pane] [option]")
        ("show-window-options" . "[-gv] [-F format] [-t target-window] [option]")
        ("source-file" . "[-Fnqv] [-t target-pane] path ...")
        ("split-window" . "[-bdefhIklPvWZ] [-B border-lines] [-c start-directory] [-e environment] [-F format] [-l size] [-m message] [-p percentage] [-s style] [-S active-border-style] [-R inactive-border-style] [-T title] [-t target-pane] [shell-command [argument ...]]")
        ("swap-pane" . "[-dDUZ] [-s src-pane] [-t dst-pane]")
        ("swap-window" . "[-d] [-s src-window] [-t dst-window]")
        ("switch-client" . "[-ElnprZ] [-c target-client] [-t target-session] [-T key-table] [-O order]")
        ("unbind-key" . "[-anq] [-T key-table] key")
        ("unlink-window" . "[-k] [-t target-window]")
        ("wait-for" . "[-ELSUlv] [-F format] [-w waiter] name"))))

; The commands x-tmux runs, in tmux's order.
(def command-listed
  (fn (_) (List filter (fn (_ name) (not (null? (%spec-of name)))) %names)))
(def %spec-of
  (fn (_ name)
    ((fn (_ s) (if (null? s) (List find (fn (_ c) (str=? (first c) name)) %client-commands) s))
     (List find (fn (_ c) (str=? (first c) name)) %commands))))

; NAME's alias, or nil.
(def command-alias
  (fn (_ name) ((fn (_ a) (if (null? a) () (first a))) (List find (fn (_ a) (str=? (rest a) name)) %aliases))))

; NAME's usage as tmux writes it, with only the flags x-tmux takes: a
; group of letters keeps those it takes, a flag with a value goes when it
; does not take it, the arguments stay.
(def command-usage
  (fn (_ name)
    (def spec (%spec-of name))
    (def takes? (fn (_ c) (if (%has? (List ref 1 spec) c) #t (%has? (List ref 2 spec) c))))
    (def text ((fn (_ u) (if (null? u) "" (rest u))) (List find (fn (_ u) (str=? (first u) name)) %usages)))
    (def kept
      (fn (_ word)
        (def n (Str8 length word))
        (def inner (if (if (< 2 n) (str=? (%char word 0) "[") #f) (Str8 sub 1 (- n 2) word) ""))
        (match
          ((not (if (< 1 (Str8 length inner)) (str=? (%char inner 0) "-") #f)) word)
          ((null? (Str8 index-of " " inner))
            ((fn (_ ls) (if (null? ls) () (Str8 append "[-" (Str8 join "" ls) "]")))
             (List filter takes? (rest (%letters inner)))))
          ((takes? (%char inner 1)) word)
          (#t ()))))
    ; each word with the space before it, a group's word kept or dropped
    ; whole, the space before a dropped one going to the next kept
    ((fn (self i space pending acc)
       (if (<= (Str8 length text) i) (Str8 trim (Str8 join "" (List reverse acc)))
         ((fn (_ c)
            (if (str=? c " ") (self (+ i 1) (Str8 append space c) pending acc)
              ((fn (_ end)
                 ((fn (_ k) (if (null? k) (self end "" (if (null? pending) space pending) acc)
                              (self end "" () (pair (Str8 append (if (null? pending) space pending) k) acc))))
                  (kept (Str8 sub i (- end i) text))))
               (%word-end text i))))
          (%char text i))))
     0 "" () ())))

; Where the word of TEXT at I ends: after the `]` that closes a `[`
; there, or at a space.
(def %word-end
  (fn (_ text i)
    (def n (Str8 length text))
    (if (str=? (%char text i) "[")
      ((fn (self j depth)
         (match
           ((= j n) j)
           ((str=? (%char text j) "[") (self (+ j 1) (+ depth 1)))
           ((str=? (%char text j) "]") (if (= depth 1) (+ j 1) (self (+ j 1) (- depth 1))))
           (#t (self (+ j 1) depth))))
       i 0)
      ((fn (self j) (if (if (< j n) (not (str=? (%char text j) " ")) #f) (self (+ j 1)) j)) i))))

; --- written back ----------------------------------------------------------

; COMMANDS, (NAME FLAGS ARGS) each, written as tmux writes them back, as
; show-hooks shows them: the whole name; the flags that take no value
; together, in byte order; each that takes one, in that order, with its
; value; the arguments; each word quoted as command-quote quotes it, and
; ` ; ` between the commands; an argument that was a block in braces,
; its commands written so.  command-print-escaped puts ` \; ` between
; them, as list-keys writes a binding's.
(def command-print (fn (_ commands) (Str8 join " ; " (List map %written commands))))
(def command-print-escaped (fn (_ commands) (Str8 join " \\; " (List map %written commands))))
(def %braced
  (fn (_ text)
    ((fn (_ r) (if (first r) (Str8 append "{ " (command-print (List ref 1 r)) " }") (command-quote text)))
     (command-parse text))))
(def %written
  (fn (_ c)
    (def blocks (if (< 3 (List length c)) (List ref 3 c) ()))
    (def arg
      (fn (_ a i) (if (List any? (fn (_ b) (= b i)) blocks) (%braced a) (command-quote a))))
    (def flags
      (List sort (fn (_ a b) (< (str-byte-ref (first a) 0) (str-byte-ref (first b) 0)))
        ((fn (_ f) (if (if (null? f) #t (eq? f #f)) () f)) (List ref 1 c))))
    (def bare (List filter (fn (_ f) (eq? (rest f) #t)) flags))
    (Str8 join " "
      (List append (list (first c))
        (if (null? bare) () (list (Str8 append "-" (Str8 join "" (List map first bare)))))
        (List fold (fn (_ acc f) (if (eq? (rest f) #t) acc (List append acc (list (Str8 append "-" (first f)) (command-quote (rest f))))))
          () flags)
        ((fn (self as i acc) (if (null? as) (List reverse acc) (self (rest as) (+ i 1) (pair (arg (first as) i) acc))))
         (List ref 2 c) 0 ())))))

; WORD as tmux quotes a word it writes back: '' for none; in "..." when it
; holds one of ` #';${}%`, a `"` or `$` in it after a backslash; else in
; '...' when it holds a `"`; one such byte alone, or a `~` alone, after a
; backslash instead; a backslash doubled, a tab, newline, carriage return
; and the like as C writes them, another control byte in octal; and a `~`
; that starts it after a backslash, but not in '...'.
(def command-quote
  (fn (_ word)
    (def n (str-byte-len word))
    (def holds? (fn (_ set) ((fn (self i) (if (= i n) #f (if (%in? (str-byte-ref word i) set) #t (self (+ i 1))))) 0)))
    (def mark (match ((holds? " #';${}%") "\"") ((holds? "\"") "'") (#t "")))
    (def tilde (fn (_ s) (if (< 0 (str-byte-len s)) (= (str-byte-ref s 0) 126) #f)))
    (match
      ((= n 0) "''")
      ((if (= n 1) (if (str=? mark "") (str=? word "~") (not (str=? word " "))) #f) (Str8 append "\\" word))
      (#t ((fn (_ e) (Str8 append mark (if (if (tilde e) (not (str=? mark "'")) #f) "\\" "") e mark)) (%escaped word (str=? mark "\"")))))))
(def %in? (fn (_ b set) ((fn (self i) (if (= i (str-byte-len set)) #f (if (= (str-byte-ref set i) b) #t (self (+ i 1))))) 0)))

; WORD's bytes as tmux's vis(3) writes them: a backslash doubled; tab,
; newline, carriage return, bell, backspace, vertical tab, form feed and
; NUL as C writes them; another byte under a space, or DEL, as a backslash
; and three octal digits; in "..." (QUOTED) a `"` or `$` after a
; backslash; the rest as they are.
(def %escaped
  (fn (_ word quoted)
    (def n (str-byte-len word))
    (def c-style (lit ((9 . "\\t") (10 . "\\n") (13 . "\\r") (7 . "\\a") (8 . "\\b") (11 . "\\v") (12 . "\\f") (0 . "\\0"))))
    (def octal (fn (_ b) (Str8 append "\\" (tmux-num (int/ b 64)) (tmux-num (int% (int/ b 8) 8)) (tmux-num (int% b 8)))))
    ((fn (self i acc)
       (if (= i n) (Str8 join "" (List reverse acc))
         ((fn (_ b)
            (def c (List find (fn (_ e) (= (first e) b)) c-style))
            (self (+ i 1)
              (pair
                (match
                  ((= b 92) "\\\\")
                  ((not (null? c)) (rest c))
                  ((if (< b 32) #t (= b 127)) (octal b))
                  ((if quoted (if (= b 34) #t (= b 36)) #f) (Str8 append "\\" (str-byte-sub word i 1)))
                  (#t (str-byte-sub word i 1)))
                acc)))
          (str-byte-ref word i))))
     0 ())))

(provide tmux/command command-parse command-read command-list command-arguments command-words command-find command-matches
  command-flag command-print command-print-escaped command-quote command-listed command-alias command-usage)
