; # x-tmux -- a terminal multiplexer on x-lang
;
; ## tmux/server.x -- the sessions, kept by a server
;
; @author [Jon Ruttan](jonruttan@gmail.com)
; @copyright 2026 Jon Ruttan
; @license MIT No Attribution (MIT-0)
;
; The server keeps the sessions and listens on a unix socket for the
; clients (tmux/client) that show them.  A session is a set of windows,
; numbered, one shown at a time; a window is panes laid out by tmux/layout,
; each a shell on a pseudo-terminal whose output a screen keeps.  The
; status line on the bottom row lists the windows.  One loop polls the
; socket, the clients and every pane; a pane's output is fed to its
; screen, and the rows it changed in the shown window are rendered for the
; session's client, if one is attached, at the pane's place.  Keys from
; the client go to the active pane, except after the prefix, C-b, which
; reads one key as a command:
;
;   %   split the active pane left and right      o   the next pane
;   "   split it top and bottom                   x   kill it, asked first
;   c   a new window                              &   kill the window, asked first
;   n   the next window                           p   the previous window
;   l   the window last shown                     0-9 the window numbered so
;   ,   rename the window                         d   detach the client
;   [   copy mode (tmux/copy)                     PgUp  copy mode, a page up
;   ]   paste the newest buffer                   C-b a C-b to the pane
;   #   list the buffers                          =   choose a buffer to paste
;   -   delete the newest buffer
;   z   zoom the active pane, or back             arrows  the pane that way
;   C-arrows  move its border a cell              M-arrows  5 cells
;   ;   the pane active before                    q   the panes' numbers
;   {   swap the pane with the one before         }   with the one after
;   C-o rotate the panes forward                  M-o backward
;   M-1 to M-7  a preset layout                   Space  the next one
;
; An arrow command repeats for half a second: another arrow then needs no
; prefix, as tmux's repeat-time has it.  Splitting, killing, resizing,
; picking, moving or laying out panes puts a zoomed pane back first.  The
; panes' numbers show for a second, a digit then picking that pane and
; any other key putting them away, the prefix going on as the prefix.
; The preset layouts are tmux's: M-1 even-horizontal, M-2 even-vertical,
; M-3 main-horizontal, M-4 main-vertical, M-5 tiled, M-6 and M-7 the
; main ones mirrored.
; In copy mode the active pane shows its history and keys move through
; it; PgUp's ends at the bottom.  What copy mode copies is kept as the
; newest of the server's paste buffers (tmux/paste), 50 at most, as tmux
; keeps them, and a paste types it to the active pane, each newline a
; carriage return.  Choosing a buffer shows them in a list (tmux/tree)
; over the active pane, tmux's buffer mode.  Keys and pastes the pane's program does not take at once wait
; for it, in order.  A question on the status line takes y
; for yes and any other key for no; a name asked for is typed and edited
; there, Enter taking it and Escape leaving it.  A window is named after
; its active pane's program until it is renamed, as tmux's
; automatic-rename names it.
; A window ends with its last pane, a session with its last window, and
; the server with its last session.
;
; The session being worked on lives in the module's globals; the others
; are records, and a session is entered (its record loaded into the
; globals, the one there written back to its own) before it is touched.

(module tmux/server)

(import x/sys/posix)
(import x/sys/gc)
(import x/sys/file)
(import x/sys/pty)
(import x/sys/socket)
(import x/sys/host)
(import x/sys/date)
(import tmux/format format-expand format-time format-true?)
(import vt/vt vt-make vt-make-history vt-feed! vt-render! vt-out vt-cursor vt-size vt-origin! vt-touch! vt-carry
  vt-cursor-shown? vt-cursor-keys? vt-bracketed? vt-history vt-now! vt-alternate vt-line vt-line-attr vt-style
  vt-style-fg vt-style-bg)
(import tmux/capture capture-range capture-lines)
(import vt/jit vt-jit!)
(import tmux/copy copy-enter copy-resize copy-view copy-origin! copy-touch! copy-cursor copy-position
  copy-top-time copy-do copy-selecting? copy-text copy-marks copy-vi? copy-key copy-recall copy-searched copy-search
  copy-incremental copy-matches copy-marked? copy-jump)
(import tmux/layout layout-new layout-rects layout-borders layout-split layout-remove layout-panes
  layout-resize layout-fit layout-size layout-beside layout-relabel layout-names layout-arrange)
(import tmux/command command-parse command-read command-list command-arguments command-words command-matches command-flag
  command-print command-print-escaped command-quote command-find command-listed command-alias command-usage)
(import tmux/keys key-read key-name key-bytes key-text-bytes key-order)
(import tmux/proto proto-conn proto-fd proto-send! proto-send-text! proto-fill! proto-each! proto-text
  proto-fields)
(import tmux/paste paste-empty paste-buffers paste-name paste-data paste-created paste-size paste-named paste-top
  paste-free paste-add paste-set paste-rename paste-sorted paste-sample paste-shown)
(import tmux/tree tree-start tree-build tree-key tree-up tree-down tree-resize tree-current tree-tagged tree-screen)
(import tmux/clock clock-runs clock-text clock-draw)

(import x/core/doors str-make str->ptr ptr->str ptr->int int->ptr ptr-ref ptr-set! ptr-ref-word ptr-set-word! ptr-call str-byte-len
  str-byte-sub str-byte-ref int= int/ int% ffi-dlopen ffi-dlsym obj-same?)
(import tmux/num tmux-num tmux-int)
(def %num tmux-num)
(def %to-int (fn (_ s) (tmux-int s 10)))
(def %int (fn (_ r) (if (> r 2147483647) (- r 4294967296) r)))
(def %min (fn (_ a b) (if (< a b) a b)))
(def %max (fn (_ a b) (if (< a b) b a)))

; libc's doors, looked up as the server starts: a handle is a fact of the
; process, and a state image is written by another
(def %c-read ()) (def %c-write ()) (def %c-waitpid ()) (def %c-kill ()) (def %c-memcpy ())
(def %c-tcgetpgrp ()) (def %c-strcmp ()) (def %c-time ()) (def %c-ctime ()) (def %c-strerror ())
(def %resolve!
  (fn (_)
    (def lib (ffi-dlopen () 1))
    (set! %c-tcgetpgrp (ffi-dlsym lib "tcgetpgrp"))
    (set! %c-read (ffi-dlsym lib "read"))
    (set! %c-write (ffi-dlsym lib "write"))
    (set! %c-waitpid (ffi-dlsym lib "waitpid"))
    (set! %c-kill (ffi-dlsym lib "kill"))
    (set! %c-memcpy (ffi-dlsym lib "memcpy"))
    (set! %c-strcmp (ffi-dlsym lib "strcmp"))
    (set! %c-time (ffi-dlsym lib "time"))
    (set! %c-ctime (ffi-dlsym lib "ctime"))
    (set! %c-strerror (ffi-dlsym lib "strerror"))
    (def buf (str-make 256))
    (ptr-call (ffi-dlsym lib "gethostname") (str->ptr buf) 255)
    (set! %host ((fn (self i) (if (= (ptr-ref (str->ptr buf) i 1) 0) (Str8 sub 0 i buf) (self (+ i 1)))) 0))
    (set! %host-short ((fn (_ parts) (if (null? parts) %host (first parts))) (Str8 split "." %host)))))

(def %esc
  (fn (_ text)
    (def e (str-make 1))
    (ptr-set! (str->ptr e) 0 27 1)
    (Str8 append e text)))

; --- output for the client ----------------------------------------------

; Bytes for the attached client gather here and go as one message when the
; session settles, or sooner when the buffer fills.
(def %obuf ()) (def %ofill 0)
(def %ocap 65536)

(def %out (fn (_ s) (%out-bytes (str->ptr s) (str-byte-len s))))
(def %out-bytes
  (fn (_ p n)
    (when (< (- %ocap %ofill) n) (%flush!))
    (if (< %ocap n)
      (unless (null? %client) (proto-send! (proto-fd %client) 79 p n))
      (when (< 0 n)
        (do (ptr-call %c-memcpy (int->ptr (+ (ptr->int (str->ptr %obuf)) %ofill)) p n)
            (set! %ofill (+ %ofill n)))))))
(def %flush!
  (fn (_)
    (when (< 0 %ofill)
      (do (unless (null? %client) (proto-send! (proto-fd %client) 79 (str->ptr %obuf) %ofill))
          (set! %ofill 0)))))

; --- the session being worked on -----------------------------------------

; A pane: (ID PID FD SCREEN RECT COPY SEARCH CHOOSE START CWD), RECT (ROW
; COL ROWS COLS), COPY its copy mode or nil, SEARCH the search its copy
; mode last ran, (TEXT . REGEX), or nil, CHOOSE its buffer mode or nil,
; START the command its program was started with, nil for the shell, and
; CWD the directory it was started in, which respawn-pane starts it in
; again.  A buffer mode is over a copy mode as tmux stacks its modes, and
; leaving it shows the copy mode again.
(def %pane-id (fn (_ p) (first p)))
(def %pane-pid (fn (_ p) (List ref 1 p)))
(def %pane-fd (fn (_ p) (List ref 2 p)))
(def %pane-screen (fn (_ p) (List ref 3 p)))
(def %pane-rect (fn (_ p) (List ref 4 p)))
(def %pane-copy (fn (_ p) (List ref 5 p)))
(def %pane-search (fn (_ p) (List ref 6 p)))
(def %pane-choose (fn (_ p) (List ref 7 p)))
(def %pane-start (fn (_ p) (List ref 8 p)))
(def %pane-cwd (fn (_ p) (List ref 9 p)))
(def %pane-clock (fn (_ p) (List ref 10 p)))
(def %with-copy
  (fn (_ p c)
    (list (%pane-id p) (%pane-pid p) (%pane-fd p) (%pane-screen p) (%pane-rect p) c
      ((fn (_ s) (if (null? s) (%pane-search p) s)) (if (null? c) () (copy-searched c)))
      (%pane-choose p) (%pane-start p) (%pane-cwd p) (%pane-clock p))))
(def %with-choose
  (fn (_ p m)
    (list (%pane-id p) (%pane-pid p) (%pane-fd p) (%pane-screen p) (%pane-rect p) (%pane-copy p) (%pane-search p) m
      (%pane-start p) (%pane-cwd p) (%pane-clock p))))
(def %with-clock
  (fn (_ p k)
    (list (%pane-id p) (%pane-pid p) (%pane-fd p) (%pane-screen p) (%pane-rect p) (%pane-copy p) (%pane-search p)
      (%pane-choose p) (%pane-start p) (%pane-cwd p) k)))
; Whether pane P shows its clock: not while a mode entered since is over
; it.
(def %clock-on?
  (fn (_ p)
    (def k (%pane-clock p))
    (match
      ((null? k) #f)
      ((not (List ref 3 k)) #t)
      ((null? (%pane-copy p)) (null? (%pane-choose p)))
      (#t #f))))
; Pane P's modes by tmux's names, the one that shows first.
(def %modes
  (fn (_ p)
    (def m (%pane-choose p))
    (def others
      (List append (if (null? m) () (list (if (eq? (List ref 4 m) (lit tree)) "tree-mode" "buffer-mode")))
        (if (null? (%pane-copy p)) () (lit ("copy-mode")))))
    (match
      ((null? (%pane-clock p)) others)
      ((%clock-on? p) (pair "clock-mode" others))
      (#t (List append others (lit ("clock-mode")))))))
; Whether pane ID's tree mode is the one that shows: choose-tree and
; find-window let it be, as tmux does.
(def %tree-shows? (fn (_ id) (if (%in-mode? (%pane id)) (str=? (first (%modes (%pane id))) "tree-mode") #f)))
; Whether pane P is in a mode.
(def %in-mode? (fn (_ p) (not (null? (%modes p)))))

; A window: (INDEX TREE ACTIVE NAME AUTO CHECKED DUE ZOOMED ORDER LAYOUT
; ID), its layout, its active pane's id, its name, whether the name
; follows the active pane's program, when that was last looked at, in
; microseconds since the epoch, whether it is to be looked at again,
; whether its active pane is zoomed to fill it, its panes' ids in tmux's
; pane order, which numbers them, the place in layout-names of the preset
; layout last given it, -1 for none, and its id, the server's, as a
; pane's is; the shown window's TREE and ACTIVE are %tree and %active,
; written back as it is left.
(def %name "")       ; the session's name
(def %created 0)     ; when it was made, in seconds since the epoch
(def %tree ())       ; the shown window's layout
(def %panes ())      ; every window's panes, by id
(def %active 0)      ; the shown window's active pane's id
(def %sid 0)         ; the session's id, the N of $N
(def %rows 24) (def %cols 80)
(def %prefix #f)     ; the key table the next key is looked up in, "prefix" after C-b, or #f for root
(def %client ())     ; the attached client's connection
(def %done #f)       ; whether its last window has gone
(def %windows ())    ; the windows, by index
(def %window 0)      ; the shown window's index
(def %last ())       ; the indexes of the windows shown before, the latest first
(def %cwd "")        ; where the session was made, where a new window starts
(def %prompt ())     ; the question, (LABEL TEXT AT YES TYPED COMMAND CHANGED PANE ONE), or nil
(def %message ())    ; the message on the status line, or nil
(def %until 0)       ; when the message goes, in microseconds since the epoch
(def %recent ())     ; the panes' ids, the most recently active first
(def %repeat 0)      ; until when an arrow repeats its command, in microseconds since the epoch
(def %numbers 0)     ; until when the panes' numbers show, in microseconds since the epoch, or 0
(def %touched #f)    ; whether there is something to render
(def %env ())        ; the session's environment, as %env-global is the server's
(def %popup ())      ; the popup over the client, a Vector as %popup! makes it, or nil

; A session: a one-slot list holding its record, the globals above in order.
(def %current ())
; A session's record keeps its windows as links, (INDEX . ID), and the
; windows' fields as it left them, for %enter! to tell when another
; session that links one of them has changed it; the windows and their
; panes are the server's, in %store-windows and %store-panes.
(def %stash!
  (fn (_)
    (unless (null? %current)
      (do (%save-window!)
          (%store!)
          (%set-first! %current
            (list %name %created (List map rest %windows) () () %sid %rows %cols %prefix %client %done
              (List map (fn (_ w) (pair (first w) (%window-id w))) %windows)
              %window %last %cwd %prompt %message %until %recent %repeat %numbers %env %popup))
          (when %sweep-due (%sweep!))))))
(def %enter!
  (fn (_ s)
    (unless (obj-same? s %current)
      (do (%stash!)
          (def r (first s))
          (set! %name (first r)) (set! %created (List ref 1 r)) (set! %sid (List ref 5 r))
          (set! %rows (List ref 6 r)) (set! %cols (List ref 7 r)) (set! %prefix (List ref 8 r))
          (set! %client (List ref 9 r)) (set! %done (List ref 10 r))
          (set! %windows (List map (fn (_ l) (pair (first l) (%stored-window (rest l)))) (List ref 11 r)))
          (set! %window (List ref 12 r)) (set! %last (List ref 13 r))
          (set! %cwd (List ref 14 r)) (set! %prompt (List ref 15 r)) (set! %message (List ref 16 r))
          (set! %until (List ref 17 r)) (set! %recent (List ref 18 r)) (set! %repeat (List ref 19 r))
          (set! %numbers (List ref 20 r)) (set! %env (List ref 21 r)) (set! %popup (List ref 22 r))
          (set! %panes (%panes-of %windows))
          ((fn (_ w) (set! %tree (if (null? w) () (List ref 1 w))) (set! %active (if (null? w) 0 (List ref 2 w))))
           (%window-at %window))
          ; a window another session links changed there: drawn again as
          ; this session settles
          (unless (%same-all? (List ref 2 r) (List map rest %windows))
            (set! %repaint-due (pair s %repaint-due)))
          (set! %current s)))))

; Whether lists XS and YS hold the same objects in order.
(def %same-all?
  (fn (self xs ys)
    (match
      ((null? xs) (null? ys))
      ((null? ys) #f)
      ((obj-same? (first xs) (first ys)) (self (rest xs) (rest ys)))
      (#t #f))))
(def %record-name (fn (_ s) (first (first s))))
(def %record-client (fn (_ s) (if (obj-same? s %current) %client (List ref 9 (first s)))))
; Session S's links, (INDEX . ID), the session entered's from its globals.
(def %record-links
  (fn (_ s)
    (if (obj-same? s %current) (List map (fn (_ w) (pair (first w) (%window-id w))) %windows) (List ref 11 (first s)))))

; --- the windows and panes, which sessions link ---------------------------

(def %window-id (fn (_ w) (List ref 10 w)))
(def %has-id? (fn (_ ids id) (List any? (fn (_ x) (= x id)) ids)))

; Window ID's fields as the store has them.
(def %stored-window (fn (_ id) (rest (List find (fn (_ e) (= (first e) id)) %store-windows))))

; The panes of windows WS, from the store, in the windows' order.
(def %panes-of
  (fn (_ ws)
    (def ids (List fold (fn (_ acc w) (List append acc (layout-panes (List ref 1 w)))) () ws))
    (List filter (fn (_ p) (%has-id? ids (%pane-id p))) %store-panes)))

; The session entered's windows and panes written to the store over those
; it had.
(def %store!
  (fn (_)
    (def wids (List map %window-id %windows))
    (def pids (List map %pane-id %panes))
    (set! %store-windows
      (List append (List map (fn (_ w) (pair (%window-id w) (rest w))) %windows)
        (List filter (fn (_ e) (not (%has-id? wids (first e)))) %store-windows)))
    (set! %store-panes
      (List append %panes (List filter (fn (_ p) (not (%has-id? pids (%pane-id p)))) %store-panes)))))

; The windows no session links and the panes no window holds let go from
; the store; the session entered is stashed.
(def %sweep!
  (fn (_)
    (set! %sweep-due #f)
    (def links (List fold (fn (_ acc s) (List append acc (List map rest (List ref 11 (first s))))) () %sessions))
    (set! %store-windows (List filter (fn (_ e) (%has-id? links (first e))) %store-windows))
    (set! %menus (List filter (fn (_ e) (%has-id? links (first e))) %menus))
    (set! %menu-spots (List filter (fn (_ e) (%has-id? links (first e))) %menu-spots))
    (def held (List fold (fn (_ acc e) (List append acc (layout-panes (first (rest e))))) () %store-windows))
    (set! %store-panes (List filter (fn (_ p) (%has-id? held (%pane-id p))) %store-panes))))

; The session holding pane ID, the first that links its window; nil for
; none.
(def %holder-of
  (fn (_ id)
    (%stash!)
    (List find
      (fn (_ s) (List any? (fn (_ l) (%holds? (first (%stored-window (rest l))) id)) (List ref 11 (first s))))
      %sessions)))

; How many links window ID has, over every session, and in how many
; sessions.
(def %links-of
  (fn (_ id)
    (%stash!)
    (List fold
      (fn (_ acc s) ((fn (_ n) (pair (+ (first acc) n) (+ (rest acc) (if (< 0 n) 1 0))))
                     (List length (List filter (fn (_ l) (= (rest l) id)) (List ref 11 (first s))))))
      (pair 0 0) %sessions)))

; Whether a session but the one entered links window ID.
(def %linked-elsewhere?
  (fn (_ id)
    (List any? (fn (_ s) (if (obj-same? s %current) #f (List any? (fn (_ l) (= (rest l) id)) (List ref 11 (first s))))) %sessions)))

; Window I left by the session entered, as unlink-window leaves it: its
; panes kept for the sessions that link it, unless this one links it at
; another number too.
(def %unlink!
  (fn (_ i)
    (%save-window!)
    (%store!)
    (def id (%window-id (%window-at i)))
    (unless (List any? (fn (_ w) (if (= (first w) i) #f (= (%window-id w) id))) %windows)
      ((fn (_ ids)
         (set! %panes (List filter (fn (_ p) (not (%has-id? ids (%pane-id p)))) %panes))
         (set! %recent (List filter (fn (_ x) (not (%has-id? ids x))) %recent)))
       (layout-panes (List ref 1 (%window-at i)))))
    (%close-window! i)))

; Window I of the session entered gone, as kill-window and link-window -k
; take one: left when another session links it, else its panes killed.
(def %drop-window!
  (fn (_ i)
    (if (%linked-elsewhere? (%window-id (%window-at i))) (%unlink! i)
      (List for-each %remove! (layout-panes (if (= i %window) %tree (List ref 1 (%window-at i))))))))

; Window ID's last pane gone: the window left by every session that links
; it, the session entered entered again after.
(def %window-gone!
  (fn (_ id)
    (def here %current)
    (%stash!)
    ; the sessions and numbers that link it, read before any is left
    (def links
      (List fold
        (fn (_ acc s)
          ((fn (_ is) (if (null? is) acc (List append acc (list (pair s is)))))
           (List map first (List filter (fn (_ l) (= (rest l) id)) (List ref 11 (first s))))))
        () %sessions))
    (List for-each
      (fn (_ e)
        (%enter! (first e))
        (List for-each
          (fn (_ i) ((fn (_ w) (unless (null? w) (when (= (%window-id w) id) (%unlink! i)))) (%window-at i)))
          (rest e)))
      links)
    (unless (null? here)
      (when (List any? (fn (_ s) (obj-same? s here)) %sessions) (%enter! here)))))

(def %pane (fn (_ id) (List find (fn (_ p) (= (%pane-id p) id)) %panes)))
(def %set-pane!
  (fn (_ p)
    (set! %panes (List map (fn (_ q) (if (= (%pane-id q) (%pane-id p)) p q)) %panes))))

; --- the server's state --------------------------------------------------

(def %sessions ())   ; the sessions, oldest first
(def %conns ())      ; the clients' connections
(def %listen -1)     ; the socket listened on
(def %ids 0)         ; the next session's id, its name when it is given none
(def %pane-ids 0)    ; the next pane's id, the N of %N
(def %window-ids 0)  ; the next window's id, the N of @N
(def %store-windows ()) ; every window, (ID . FIELDS), FIELDS its record but its index, which is a session's
(def %store-panes ())   ; every window's panes
(def %sweep-due #f)  ; whether a window has left a session, so the store may hold ones none links
(def %repaint-due ()) ; the sessions to draw again as they settle, a window they link changed elsewhere
(def %read-ids ())   ; the panes read in this round of the loop
(def %socket-path "") ; the socket listened on, for a pane's TMUX
(def %started #f)    ; whether a session has been made
(def %quit #f)
(def %buf ())        ; a read's bytes, NUL-terminated

; --- panes --------------------------------------------------------------

; Every descriptor a pane's program must not keep: the socket, the
; clients', every pane's master, every pipe's ends.
(def %inherited
  (fn (_)
    (%stash!)
    (List append (list %listen) (List map proto-fd %conns)
      (List map %pane-fd %store-panes)
      (%pipe-fds) (%job-fds) (%popup-fds))))

; SHELL, or /bin/sh, in CWD on a new pseudo-terminal of COLS x ROWS, in
; %env-merged's environment with TERM screen, HOME the server's when it
; has none, as tmux gives a pane one, and TMUX and TMUX_PANE as tmux sets
; them for pane ID: the socket, the server's pid and the session's id,
; and the pane's, none for a popup's, ID nil; PWD CWD as given, as tmux
; sets it.  With COMMAND, the
; shell runs it with -c; EXTRA, NAME=VALUE entries, set over the rest,
; one without = left out as tmux leaves it.  Answers (PID . MASTER), the
; master non-blocking, or nil.
(def %shell
  (fn (_ cols rows cwd id command extra)
    (def tmux (Str8 append %socket-path "," (%num (Sys getpid)) "," (%num %sid)))
    (def child (Pty fork cols rows (%inherited)))
    (match
      ((null? child) ())
      ((= (first child) 0)
        (do (%env-push!)
            (when (null? (Sys getenv "HOME"))
              ((fn (_ e) (unless (if (null? e) #t (null? (List ref 1 e))) (Sys setenv "HOME" (List ref 1 e)))) (%env-find %env-global "HOME")))
            (Sys setenv "TERM" "screen")
            (Sys setenv "TMUX" tmux)
            (if (null? id) (Sys unsetenv "TMUX_PANE") (Sys setenv "TMUX_PANE" (Str8 append "%" (%num id))))
            (List for-each
              (fn (_ text) ((fn (_ e) (when (< (str-byte-len (first e)) (str-byte-len text)) (Sys setenv (first e) (List ref 1 e)))) (%env-entry text)))
              extra)
            (Sys chdir cwd)
            (Sys setenv "PWD" cwd)
            (def shell ((fn (_ s) (if (if (null? s) #t (= (Str8 length s) 0)) "/bin/sh" s)) (Sys getenv "SHELL")))
            (Sys exec shell (if (null? command) () (list "-c" command)))
            (Sys exit 127)))
      (#t (do (Sys nonblock! (rest child)) child)))))

; A shell in CWD in a new pane of RECT, numbered next, keeping
; history-limit rows of history.
(def %spawn!
  (fn (_ rect cwd)
    (def id %pane-ids)
    (set! %pane-ids (+ %pane-ids 1))
    (def rows (List ref 2 rect))
    (def cols (List ref 3 rect))
    (def child (%shell cols rows cwd id () ()))
    (when (null? child) (Err raise 'io "x-tmux: no pseudo-terminal for a pane" ()))
    (def screen (vt-origin! (vt-make-history rows cols (%option "history-limit")) (first rect) (List ref 1 rect)))
    (set! %panes (List append %panes (list (list id (first child) (rest child) screen rect () () () () cwd ()))))
    (set! %recent (pair id %recent))
    id))

; Pane ID's program ended and COMMAND, or the one it was started with,
; started in it again, in CWD, or the one it was started in, with EXTRA
; set over its environment, as tmux's respawn-pane does: its id, its
; place and its history kept, its screen cleared, its modes left, its
; pipe kept.  A CWD given is kept for the next.
(def %respawn!
  (fn (_ id command cwd extra)
    (def p (%pane id))
    (def start (if (null? command) (%pane-start p) command))
    (def dir (if (null? cwd) (%pane-cwd p) cwd))
    (def rect (%pane-rect p))
    (%let-go! p)
    (def child (%shell (List ref 3 rect) (List ref 2 rect) dir id start extra))
    (when (null? child) (Err raise 'io "x-tmux: no pseudo-terminal for a pane" ()))
    (def screen (%pane-screen p))
    (def reset (%reset-screen (List ref 2 rect)))
    (vt-feed! screen (str->ptr reset) (str-byte-len reset))
    (vt-touch! screen)
    (%set-pane! (list id (first child) (rest child) screen rect () () () start dir ()))
    (set! %touched #t)))

; Window WI shown and its panes but the first in its order ended, the
; first respawned over the whole window as %respawn! respawns it, as
; tmux's respawn-window does.
(def %respawn-window!
  (fn (_ wi command cwd extra)
    (%select! wi)
    (def order (%order))
    (List for-each %remove! (rest order))
    (%window-set! %window 7 #f)
    (%activate! (first order))
    (%respawn! (first order) command cwd extra)
    (%redraw!)))

; The command a respawn's ARGS give, their words joined, or nil for the
; one the pane was started with.
(def %spawn-command (fn (_ args) (if (null? args) () (Str8 join " " args))))

; Every value FLAGS give flag LETTER, in order.
(def %flag-values
  (fn (_ flags letter) (List map rest (List filter (fn (_ f) (str=? (first f) letter)) flags))))

; What resets a screen of ROWS as tmux's respawn resets a pane's: the
; main screen back, the scroll region whole, the attributes reset, the
; cursor shown, each row erased where it is, so none goes to the
; history, and the cursor at the top left.
(def %reset-screen
  (fn (_ rows)
    (Str8 append (%esc "[?1049l") (%esc "[r") (%esc "[0m") (%esc "[?25h") (%esc "[H")
      (Str8 join "" (List repeat rows (Str8 append (%esc "[2K") (%esc "[B"))))
      (%esc "[H"))))

; Pane ID made the active one.
(def %activate!
  (fn (_ id)
    (set! %active id)
    (set! %recent (pair id (List filter (fn (_ x) (not (= x id))) %recent)))))

; Every pane of window W placed where its layout puts it now, its zoomed
; pane over the whole window: a pane whose size has changed carried to a
; screen of the new size, its terminal told, and its copy mode and buffer
; mode carried too; every screen and mode marked to be drawn whole.
(def %place!
  (fn (_ w)
    (def whole (list 0 0 (%pane-rows) %cols))
    (List for-each
      (fn (_ r)
        (def p (%pane (first r)))
        (def rect (rest r))
        (def rows (List ref 2 rect))
        (def cols (List ref 3 rect))
        (def old (%pane-screen p))
        (def same (if (= (first (vt-size old)) rows) (= (rest (vt-size old)) cols) #f))
        (def screen
          (if same old (do (Pty window! (%pane-fd p) cols rows) (vt-carry old rows cols))))
        (vt-origin! screen (first rect) (List ref 1 rect))
        (vt-touch! screen)
        (def c
          (if (null? (%pane-copy p)) ()
            (copy-touch! (copy-origin! (if same (%pane-copy p) (copy-resize (%pane-copy p) rows cols))
                           (first rect) (List ref 1 rect)))))
        (def m
          (if (null? (%pane-choose p)) ()
            (%choose-with (%pane-choose p) (if same (first (%pane-choose p)) (tree-resize (first (%pane-choose p)) rows cols)))))
        (%set-pane! (list (%pane-id p) (%pane-pid p) (%pane-fd p) screen rect c (%pane-search p) m (%pane-start p) (%pane-cwd p) (%pane-clock p)))
        (unless (null? m) (%choose-touch! (%pane (%pane-id p))))
        (unless (null? (%pane-clock p)) (%touch-pane! (%pane (%pane-id p)))))
      (List map (fn (_ r) (if (if (List ref 7 w) (= (first r) (List ref 2 w)) #f) (pair (first r) whole) r))
        (layout-rects (List ref 1 w) 0 0)))))

; A pane gone: its program hung up and reaped, its space in its window
; given back, the window closed with its last pane.
(def %remove!
  (fn (_ id)
    (def p (%pane id))
    (%unpipe! id)
    (%let-go! p)
    (%take-pane! id)))

; Pane P's program let go: its process group hung up, as a program run by
; sh -c may outlive the shell, its terminal closed, and the program reaped
; from %reaping as it ends, not waited for, as tmux reaps it.
(def %let-go!
  (fn (_ p)
    (ptr-call %c-kill (- 0 (%pane-pid p)) 1)
    (ptr-call %c-kill (%pane-pid p) 1)
    (File close (%pane-fd p))
    (set! %reaping (pair (%pane-pid p) %reaping))
    (set! %pending (List filter (fn (_ w) (not (= (first w) (%pane-fd p)))) %pending))))

; Pane ID taken out of the session entered, its program left running:
; its space in its window given back, the window closed with its last
; pane.  Answers its record.
(def %take-pane!
  (fn (_ id)
    (def p (%pane id))
    (set! %panes (List filter (fn (_ q) (not (= (%pane-id q) id))) %panes))
    (set! %recent (List filter (fn (_ x) (not (= x id))) %recent))
    (%save-window!)
    (def w (List find (fn (_ w) (%holds? (List ref 1 w) id)) %windows))
    (def order (List ref 8 w))
    (def tree (layout-remove (List ref 1 w) id))
    (set! %sweep-due #t)
    (match
      ((null? tree) (%window-gone! (%window-id w)))
      (#t
        (do (def active (if (= (List ref 2 w) id) (%successor order id (layout-panes tree)) (List ref 2 w)))
            (set! %windows (List map (fn (_ x) (if (= (%window-id x) (%window-id w)) (%laid x tree active) x)) %windows))
            (%window-set! (first w) 7 #f)
            (%window-set! (first w) 8 (List filter (fn (_ x) (not (= x id))) order))
            (if (= (%window-id w) (%window-id (%window-at %window)))
              (do (set! %tree tree) (set! %active active) (%redraw!))
              (%place! (%window-at (first w)))))))
    p))

; Whether pane ID is in TREE.
(def %holds? (fn (_ tree id) (not (null? (List find (fn (_ x) (= x id)) (layout-panes tree))))))

; The pane after ID in ORDER that is in HERE, wrapping.
(def %after
  (fn (_ order id here)
    (def rest-of ((fn (self xs) (if (null? xs) () (if (= (first xs) id) (rest xs) (self (rest xs))))) order))
    (def next (List find (fn (_ x) (not (null? (List find (fn (_ y) (= x y)) here)))) (List append rest-of order)))
    (if (null? next) (first here) next)))

; The pane to be active after ID has gone, of the panes in HERE: the most
; recently active, tmux's last pane, else the one after it in ORDER.
(def %successor
  (fn (_ order id here)
    ((fn (_ x) (if (null? x) (%after order id here) x))
     (List find (fn (_ x) (not (null? (List find (fn (_ y) (= x y)) here)))) %recent))))

; The new pane is laid out before it is spawned, so its program starts
; at its own size: the child sets its terminal's window as it attaches,
; and on Darwin a window set on the master before then does not hold.
; It starts where the active pane's program was started.  A pane under 3
; cells the way it is split is refused, as tmux refuses it: answers nil,
; or tmux's message.
(def %split!
  (fn (_ direction)
    (%unzoom!)
    (def tree (layout-split %tree %active direction %pane-ids))
    (if (null? tree) "no space for new pane"
      (do (def rect (rest (List find (fn (_ r) (= (first r) %pane-ids)) (layout-rects tree 0 0))))
          (def id (%spawn! rect (Sys getcwd)))
          (set! %tree tree)
          (%window-set! %window 8
            ((fn (self xs) (if (= (first xs) %active) (pair %active (pair id (rest xs))) (pair (first xs) (self (rest xs)))))
             (%order)))
          (%activate! id)
          (%redraw!)
          ()))))

; --- zoom, the pane beside, resizing ------------------------------------

(def %zoomed? (fn (_) (List ref 7 (%window-at %window))))

; The shown window's active pane zoomed to fill it, or back in its place
; when it is; a window of one pane is left as it is.
(def %zoom!
  (fn (_)
    (match
      ((%zoomed?) (%unzoom!))
      ((null? (rest (layout-panes %tree))) ())
      (#t (do (%window-set! %window 7 #t) (%name-due! %window) (%redraw!))))))
(def %unzoom!
  (fn (_) (when (%zoomed?) (do (%window-set! %window 7 #f) (%redraw!)))))

; The pane beside the active one in DIRECTION, L R U or D, made active,
; the window unzoomed first.
(def %beside!
  (fn (_ direction)
    (%unzoom!)
    ((fn (_ id) (unless (null? id) (do (%activate! id) (%name-due! %window))))
     (layout-beside %tree %active direction %recent))))

; The active pane resized N cells in DIRECTION, its border moved, the
; window unzoomed first.
(def %resize!
  (fn (_ direction n)
    (%unzoom!)
    (set! %tree (layout-resize %tree %active direction n))
    (%redraw!)))

; The shown window's panes that are drawn: the zoomed one alone.
(def %shown (fn (_) (if (%zoomed?) (list %active) (layout-panes %tree))))

; --- the last pane, moving panes, the preset layouts ----------------------

; The shown window's panes in tmux's pane order.
(def %order (fn (_) (List ref 8 (%window-at %window))))

; The pane active before the active one in its window made active again,
; tmux's last-pane, the window unzoomed first: nil, or tmux's message.
(def %last-pane!
  (fn (_)
    ((fn (_ id)
       (if (null? id) "no last pane"
         (do (%unzoom!) (%activate! id) (%name-due! %window) ())))
     (List find (fn (_ x) (if (= x %active) #f (%holds? %tree x))) %recent))))

; The shown window's panes put in the order NEW, each taking the cell of
; the pane at its place in the order now, the window unzoomed first.
(def %reorder!
  (fn (_ new)
    (%unzoom!)
    (set! %tree (layout-relabel %tree (%order) new))
    (%window-set! %window 8 new)
    (%redraw!)))

; The active pane swapped with the one before it in order, or after it
; when FORWARD, wrapping, as swap-pane -U and -D; it stays active.
(def %swap!
  (fn (_ forward)
    (def order (%order))
    (def other (%after (if forward order (List reverse order)) %active order))
    (unless (= other %active)
      (%reorder! (List map (fn (_ x) (match ((= x %active) other) ((= x other) %active) (#t x))) order)))))

; The panes moved a cell back in order, the first to the last, or, BACK,
; a cell on, the last to the first, as rotate-window and its -D: the
; pane moved into the active one's cell made active.
(def %rotate!
  (fn (_ back)
    (def order (%order))
    (unless (null? (rest order))
      (do (def k (%number %active))
          (def new
            (if back
              ((fn (_ r) (pair (first r) (List reverse (rest r)))) (List reverse order))
              (List append (rest order) (list (first order)))))
          (%reorder! new)
          (%activate! (List ref k new))
          (%name-due! %window)))))

; The shown window laid out by the preset layout at K in layout-names, as
; select-layout, the window unzoomed first, and K kept for the next.  A
; layout bigger than the window is not taken.
(def %arrange!
  (fn (_ k)
    (%unzoom!)
    (%window-set! %window 9 k)
    (def t (layout-arrange (List ref k layout-names) (%order) %cols (%pane-rows)))
    (unless (null? t)
      ((fn (_ size)
         (when (if (<= (first size) %cols) (<= (rest size) (%pane-rows)) #f) (do (set! %tree t) (%redraw!))))
       (layout-size (layout-fit t %cols (%pane-rows)))))))

; The preset layout after the one last given the shown window, as
; next-layout, the first when none was.
(def %next-layout!
  (fn (_)
    (%arrange! (Num remainder (+ (List ref 9 (%window-at %window)) 1) (List length layout-names)))))

; The preset layout before the one last given the shown window, as
; previous-layout, the last when none was or the first was.
(def %previous-layout!
  (fn (_)
    ((fn (_ k) (%arrange! (if (< 0 k) (- k 1) (- (List length layout-names) 1))))
     (List ref 9 (%window-at %window)))))


; --- the panes' numbers ---------------------------------------------------

; The panes' numbers shown for display-panes-time.
(def %show-numbers!
  (fn (_) (set! %numbers (+ (%micros) (* 1000 (%option "display-panes-time")))) (set! %touched #t)))

; The panes' numbers put away, the panes under them drawn again.
(def %hide-numbers! (fn (_) (set! %numbers 0) (%redraw!)))

; The pane numbered K made active, as a digit does while the numbers
; show, the window unzoomed first; nothing when there is none.
(def %pick!
  (fn (_ k)
    (def order (%order))
    (when (< k (List length order))
      (do (%unzoom!) (%activate! (List ref k order)) (%name-due! %window)))))

; Each shown pane's number over it, as tmux's display-panes draws it, red
; for the active pane and blue for the others: in tmux's clock digits in
; a pane 5 cells a digit wide and 7 rows high, else as text in its
; middle; and its size at its top right.
(def %draw-numbers
  (fn (_)
    (def rects (layout-rects %tree 0 0))
    (List for-each
      (fn (_ id)
        (def rect (%pane-rect (%pane id)))
        (def row (first rect))
        (def col (List ref 1 rect))
        (def rows (List ref 2 rect))
        (def cols (List ref 3 rect))
        (def colour (if (= id %active) "1" "4"))
        (def text (%num (%number id)))
        (def len (Str8 length text))
        (def own (rest (List find (fn (_ r) (= (first r) id)) rects)))
        (def size (Str8 append (%num (List ref 3 own)) "x" (%num (List ref 2 own))))
        (%out (Str8 append (%goto row (+ col (%max 0 (- cols (Str8 length size))))) (%esc (Str8 append "[0;3" colour "m"))
                (if (< cols (Str8 length size)) (Str8 sub 0 cols size) size) (%esc "[0m")))
        (if (if (< cols (- (* len 6) 1)) #t (< rows 7))
          (unless (< cols len)
            (%out (Str8 append (%goto (+ row (Num quotient rows 2)) (+ col (Num quotient (- cols len) 2)))
                    (%esc (Str8 append "[0;3" colour "m")) text (%esc "[0m"))))
          (do (def top (+ row (Num quotient (- rows 5) 2)))
              (def left (+ col (Num quotient (- cols (- (* len 6) 1)) 2)))
              ((fn (self d)
                 (when (< d len)
                   (do (def digit (Str8 sub d 1 text))
                       ((fn (self j)
                          (when (< j 5)
                            (do (List for-each
                                  (fn (_ run)
                                    (%out (Str8 append (%goto (+ top j) (+ (+ left (* d 6)) (first run)))
                                            (%esc (Str8 append "[0;4" colour "m")) (Str8 pad-right (List ref 1 run) #\space "")
                                            (%esc "[0m"))))
                                  (clock-runs digit j))
                                (self (+ j 1)))))
                        0)
                       (self (+ d 1)))))
               0))))
      (%shown))))

; Every pane's program hung up and reaped.
(def %hang-up!
  (fn (_)
    (List for-each
      (fn (_ p)
        (%unpipe! (%pane-id p))
        (%let-go! p))
      %panes)
    (set! %panes ())))

; Every pane of every session hung up and reaped, each once, as the server
; ends.
(def %hang-up-all!
  (fn (_)
    (%stash!)
    (List for-each (fn (_ p) (%unpipe! (%pane-id p)) (%let-go! p)) %store-panes)
    (List for-each (fn (_ s) (unless (null? (List ref 22 (first s))) (%popup-let-go! (List ref 22 (first s))))) %sessions)
    (set! %store-panes ())
    (set! %panes ())))

; --- windows --------------------------------------------------------------

(def %window-at (fn (_ i) (List find (fn (_ w) (= (first w) i)) %windows)))

; Window W with TREE and ACTIVE.
(def %laid (fn (_ w tree active) (pair (first w) (pair tree (pair active (rest (rest (rest w))))))))

; The shown window's layout and active pane written back to each record
; of the window, a session may link one at two numbers; a record whose
; layout and active pane are these already is kept, so a session that
; links the window sees no change.
(def %save-window!
  (fn (_)
    ((fn (_ shown)
       (unless (null? shown)
         ((fn (_ id)
            (set! %windows
              (List map
                (fn (_ w)
                  (if (if (= (%window-id w) id) (not (if (obj-same? (List ref 1 w) %tree) (= (List ref 2 w) %active) #f)) #f)
                    (%laid w %tree %active) w))
                %windows)))
          (%window-id shown))))
     (%window-at %window))))

; Field K of window I's record set to V, in each record of the window.
(def %window-set!
  (fn (_ i k v)
    (def put (fn (self xs j) (if (= j k) (pair v (rest xs)) (pair (first xs) (self (rest xs) (+ j 1))))))
    ((fn (_ at)
       (unless (null? at)
         ((fn (_ id) (set! %windows (List map (fn (_ w) (if (= (%window-id w) id) (put w 0) w)) %windows)))
          (%window-id at))))
     (%window-at i))))

; The window holding pane ID.
(def %window-of
  (fn (_ id)
    (%save-window!)
    (List find (fn (_ w) (%holds? (List ref 1 w) id)) %windows)))

; Window W shown.
(def %show-window!
  (fn (_ w)
    (set! %window (first w))
    (set! %tree (List ref 1 w))
    (set! %active (List ref 2 w))
    (%redraw!)))

; The window numbered I shown, the one shown now the last.
(def %select!
  (fn (_ i)
    (unless (= i %window)
      (do (%save-window!)
          (set! %last (pair %window (List filter (fn (_ x) (not (= x i))) %last)))
          (%show-window! (%window-at i))))))

; A new window, numbered AT, or the lowest free when AT is nil, a shell in
; the session's directory, shown when SHOW.  Answers its number.
(def %new-window!
  (fn (_ at show)
    (def i (if (null? at) ((fn (self i) (if (null? (%window-at i)) i (self (+ i 1)))) 0) at))
    (def id (%spawn! (list 0 0 (%pane-rows) %cols) %cwd))
    (def w (list i (layout-new id %cols (%pane-rows)) id "x-tmux" #t 0 #f #f (list id) -1 %window-ids))
    (set! %window-ids (+ %window-ids 1))
    (when (if show (not (null? %windows)) #f) (do (%save-window!) (set! %last (pair %window %last))))
    (set! %windows
      ((fn (self ws) (match ((null? ws) (list w)) ((< i (first (first ws))) (pair w ws)) (#t (pair (first ws) (self (rest ws))))))
       %windows))
    (if show (%show-window! w) (do (%place! w) (%draw-status) (set! %touched #t)))
    (%hook! "window-linked" (%window-hook w))
    i))

; THEN run with window WI shown for it, and the window shown before shown
; again after: a command aimed at a window that is not the shown one.
; Answers what THEN answers.
(def %in-window!
  (fn (_ wi then)
    (if (= wi %window) (then)
      (do (%save-window!)
          (def back %window)
          (%show-window! (%window-at wi))
          (def r (then))
          (%save-window!)
          (set! %ofill 0)
          (%show-window! (%window-at back))
          r))))

; The window numbered I, empty now, closed: if it was shown, the last
; window shown, or the one before it, or the one after, shown in its
; place.
(def %close-window!
  (fn (_ i)
    (%hook! "window-unlinked" (%window-hook (%window-at i)))
    (set! %sweep-due #t)
    (set! %windows (List filter (fn (_ w) (not (= (first w) i))) %windows))
    (set! %last (List filter (fn (_ x) (not (= x i))) %last))
    (match
      ((null? %windows) (set! %done #t))
      ((= i %window)
        (if (null? %last)
          ((fn (_ before) (%show-window! (if (null? before) (first %windows) (first (List reverse before)))))
           (List filter (fn (_ w) (< (first w) i)) %windows))
          ((fn (_ j) (set! %last (rest %last)) (%show-window! (%window-at j))) (first %last))))
      (#t (do (%draw-status) (set! %touched #t))))))

; --- moving windows and panes --------------------------------------------

; The lowest number no window of the session entered has.
(def %free-index (fn (_) ((fn (self i) (if (null? (%window-at i)) i (self (+ i 1)))) 0)))

; Window I taken out of the session entered as %close-window! closes it,
; its panes' programs left running: (WINDOW . PANES), its record and its
; panes'.
(def %take-window!
  (fn (_ i)
    (%save-window!)
    (def w (%window-at i))
    (def ids (layout-panes (List ref 1 w)))
    (def in? (fn (_ id) (List any? (fn (_ x) (= x id)) ids)))
    (def ps (List filter (fn (_ p) (in? (%pane-id p))) %panes))
    (set! %panes (List filter (fn (_ p) (not (in? (%pane-id p)))) %panes))
    (set! %recent (List filter (fn (_ x) (not (in? x))) %recent))
    (%close-window! i)
    (pair w ps)))

; MOVED, (WINDOW . PANES), put in the session entered as window I, its
; layout fitted to this session's size, shown when SHOW or when the
; session has no other.
(def %put-window!
  (fn (_ moved i show)
    (def old (first moved))
    (def w (pair i (pair (layout-fit (List ref 1 old) %cols (%pane-rows)) (rest (rest old)))))
    (def shown (if show #t (null? %windows)))
    (set! %done #f)
    (when (if shown (not (null? %windows)) #f) (do (%save-window!) (set! %last (pair %window %last))))
    (set! %panes (List append %panes (rest moved)))
    (set! %recent (List append %recent (List map %pane-id (rest moved))))
    (set! %windows
      ((fn (self ws) (match ((null? ws) (list w)) ((< i (first (first ws))) (pair w ws)) (#t (pair (first ws) (self (rest ws))))))
       %windows))
    (if shown (%show-window! w) (do (%place! w) (%draw-status) (set! %touched #t)))
    (%hook! "window-linked" (%window-hook w))))

; The windows of the session entered numbered from 0 in their order, the
; shown one and the last ones kept: move-window -r.
(def %renumber!
  (fn (_)
    (%save-window!)
    (def olds (List map first %windows))
    (def new-of (fn (_ i) ((fn (self xs k) (if (= (first xs) i) k (self (rest xs) (+ k 1)))) olds 0)))
    (set! %windows ((fn (self ws k) (if (null? ws) () (pair (pair k (rest (first ws))) (self (rest ws) (+ k 1))))) %windows 0))
    (set! %last (List map new-of %last))
    (set! %window (new-of %window))
    (%draw-status)
    (set! %touched #t)))

; The windows of the session entered from number K up to the first gap
; moved up one: move-window -a's room after the window it names.
(def %shuffle-up!
  (fn (_ k)
    (def top ((fn (self i) (if (null? (%window-at i)) i (self (+ i 1)))) k))
    (%save-window!)
    (def up (fn (_ i) (if (if (<= k i) (< i top) #f) (+ i 1) i)))
    (set! %windows (List map (fn (_ w) (pair (up (first w)) (rest w))) %windows))
    (set! %last (List map up %last))
    (set! %window (up %window))))

; break-pane, as tmux runs it: pane SRC made a window of its own at DST,
; SESSION:INDEX in SRC's session when nil, the lowest free number when
; it gives none, named NAME, else as its program is, and shown when SHOW;
; a pane alone in its window takes the window with it.  Answers nil, or
; tmux's message.
(def %break-pane!
  (fn (_ src dst name show)
    (def from (%find (lit pane) src %current))
    (if (str? from) from
      ((fn (_ to)
         (match
           ((str? to) to)
           ((not (null? (rest to))) (if (null? (%window-at (rest to))) (%broken! from (first to) (rest to) name show) (Str8 append "index in use: " (%num (rest to)))))
           (#t (%broken! from (first to) (%free-index) name show))))
       (%find-index dst (first from))))))
(def %broken!
  (fn (_ from s i name show)
    (%enter! (first from))
    (%save-window!)
    (def wi (List ref 1 from))
    (def id (List ref 2 from))
    (def alone (null? (rest (layout-panes (List ref 1 (%window-at wi))))))
    (def was (if alone (= wi %window) #f))
    (def moved
      (if alone (%take-window! wi)
        ((fn (_ p)
           (set! %window-ids (+ %window-ids 1))
           (pair (list wi (layout-new id %cols (%pane-rows)) id "x-tmux" #t 0 #f #f (list id) -1 (- %window-ids 1)) (list p)))
         (%take-pane! id))))
    (def named (if (null? name) moved (pair (%set-nth (%set-nth (first moved) 3 name) 4 #f) (rest moved))))
    (%enter! s)
    (%put-window! named i (if show #t (if was (obj-same? s (first from)) #f)))
    ()))
(def %set-nth (fn (self xs k v) (if (= k 0) (pair v (rest xs)) (pair (first xs) (self (rest xs) (- k 1) v)))))

; join-pane and move-pane, as tmux runs them: pane SRC taken out of its
; window and split from DST, DIRECTION h or v, made the active pane and
; its window shown when SHOW.  Answers nil, or tmux's message.
(def %join-pane!
  (fn (_ src dst direction show)
    (def from (%find (lit pane) src %current))
    (def to (if (str? from) () (%find (lit pane) dst %current)))
    (match
      ((str? from) from)
      ((str? to) to)
      ((= (List ref 2 from) (List ref 2 to)) "source and target panes must be different")
      ((null? (layout-split (List ref 1 (%window-at (List ref 1 to))) (List ref 2 to) direction -1)) "create pane failed: pane too small")
      (#t
        (do (%enter! (first from))
            (def p (%take-pane! (List ref 2 from)))
            (%enter! (first to))
            (def join!
              (fn (_)
                (%unzoom!)
                (def at (List ref 2 to))
                (def id (%pane-id p))
                (set! %panes (List append %panes (list p)))
                (set! %tree (layout-split %tree at direction id))
                (%window-set! %window 8
                  ((fn (self xs) (if (null? xs) (list id) (if (= (first xs) at) (pair at (pair id (rest xs))) (pair (first xs) (self (rest xs))))))
                   (%order)))
                (if show (%activate! id) (set! %recent (List append %recent (list id))))
                (%redraw!)))
            (if show (do (%select! (List ref 1 to)) (join!)) (%in-window! (List ref 1 to) join!))
            ())))))

; swap-window, as tmux runs it: windows SRC and DST, the current one when
; nil, each put at the other's number; a session's current and last numbers
; are kept, then with SELECT, -d, each window's new one is made current.
(def %swap-window!
  (fn (_ src dst select)
    (def a (%find (lit window) src %current))
    (def b (if (str? a) () (%find (lit window) dst %current)))
    (match
      ((str? a) a)
      ((str? b) b)
      ((if (obj-same? (first a) (first b)) (= (List ref 1 a) (List ref 1 b)) #f) ())
      (#t
        (do (def ia (List ref 1 a))
            (def ib (List ref 1 b))
            (def same (obj-same? (first a) (first b)))
            (%enter! (first a)) (def ca %window) (def la %last)
            (%enter! (first b)) (def cb %window) (def lb %last)
            (%enter! (first a)) (def wa (%take-window! ia))
            (%enter! (first b)) (def wb (%take-window! ib))
            (%put-window! wa ib #f)
            (%enter! (first a))
            (%put-window! wb ia #f)
            (def back!
              (fn (_ s current last i)
                (%enter! s)
                (set! %last last)
                (%show-window! (%window-at current))
                (when select (%select! i))))
            (unless same (back! (first a) ca la ia))
            (back! (first b) cb lb ib)
            ())))))

; move-window, as tmux runs it: window SRC, the current one when nil, put
; at DST, SESSION:INDEX, the lowest free number when it gives none; with
; AFTER the number after it, the windows from there moved up; with KILL
; the window there killed first; shown unless QUIET.  Answers nil, or
; tmux's message.
(def %move-window!
  (fn (_ src dst after kill quiet)
    ; both targets read against the session current before either
    (def base %current)
    (def from (%find (lit window) src base))
    (def to (if (str? from) () (%find-index dst base)))
    (match
      ((str? from) from)
      ((str? to) to)
      (#t
        (do (%enter! (first to))
            (def k (match ((null? (rest to)) (%free-index)) (after (+ (rest to) 1)) (#t (rest to))))
            (def same (if (obj-same? (first to) (first from)) (= k (List ref 1 from)) #f))
            (def held (if same #f (not (null? (%window-at k)))))
            (match
              ((if same (not after) #f) (Str8 append "same index: " (%num k)))
              ((if held (not (if kill #t after)) #f) (Str8 append "index in use: " (%num k)))
              (#t
                (do (%enter! (first from))
                    (def i (List ref 1 from))
                    (def was (if quiet (if (obj-same? (first to) (first from)) (= %window i) #f) #f))
                    ; tmux puts the window in before it takes it out, so the
                    ; shown one goes to the last window, else the one before
                    ; it, wrapping to the highest, which may be this one
                    (def instead
                      (if (not was) ()
                        ((fn (_ last)
                           (if (not (null? last)) (first last)
                             ((fn (_ ns) ((fn (_ lower) (List fold (fn (_ m x) (if (< m x) x m)) -1 (if (null? lower) ns lower)))
                                          (List filter (fn (_ x) (< x i)) ns)))
                              (pair k (List filter (fn (_ x) (not (= x i))) (List map first %windows))))))
                         (List filter (fn (_ x) (not (= x i))) %last))))
                    (def moved (%take-window! i))
                    (%enter! (first to))
                    (when held
                      (if after (%shuffle-up! k)
                        (List for-each %remove! (layout-panes (List ref 1 (%window-at k))))))
                    (%put-window! moved k (not quiet))
                    (unless (null? instead) (%show-window! (%window-at instead)))
                    ()))))))))


; link-window, as tmux runs it: window SRC, the current one when nil,
; linked at DST, SESSION:INDEX, the lowest free number when it gives
; none, and kept where it is; with AFTER the number after it and with
; BEFORE the number itself, the windows from there moved up; with KILL
; the window there left first; shown unless QUIET.  Answers nil, or
; tmux's message.
(def %link-window!
  (fn (_ src dst after before kill quiet)
    ; both targets read against the session current before either
    (def base %current)
    (def from (%find (lit window) src base))
    (def to (if (str? from) () (%find-index dst base)))
    (match
      ((str? from) from)
      ((str? to) to)
      (#t
        (do (%enter! (first from))
            (def id (%window-id (%window-at (List ref 1 from))))
            (%enter! (first to))
            (def k (match ((null? (rest to)) (%free-index)) (after (+ (rest to) 1)) (#t (rest to))))
            (def there (%window-at k))
            (match
              ((if (null? there) #f (= (%window-id there) id)) (Str8 append "same index: " (%num k)))
              ((if (null? there) #f (not (if kill #t (if after #t before)))) (Str8 append "index in use: " (%num k)))
              (#t
                (do (unless (null? there) (if (if after #t before) (%shuffle-up! k) (%drop-window! k)))
                    (%save-window!)
                    (%store!)
                    (def w (pair k (%stored-window id)))
                    ; the window's panes, but those this session holds already
                    (def ps (List filter (fn (_ p) (not (%has-id? (List map %pane-id %panes) (%pane-id p)))) (%panes-of (list w))))
                    (%put-window! (pair w ps) k (not quiet))
                    ()))))))))

; The window after the shown one, or before it when BACK, wrapping; nil
; when the shown one is the only one.
(def %beside
  (fn (_ back)
    (def ws (if back (List reverse %windows) %windows))
    (def later ((fn (self xs) (if (null? xs) () (if (= (first (first xs)) %window) (rest xs) (self (rest xs))))) ws))
    (def w (if (null? later) (first ws) (first later)))
    (if (= (first w) %window) () w)))
(def %step!
  (fn (_ back none)
    ((fn (_ w) (if (null? w) (%say! none) (%select! (first w)))) (%beside back))))

; --- window names -----------------------------------------------------------

; Window I's name looked at now, as tmux's automatic-rename looks: its
; active pane's foreground program, or [tmux] while the pane is in copy
; mode; the status line drawn again when it changes, and window-renamed
; set off but for the first look, which names a new window.
(def %check-name!
  (fn (_ i)
    (%save-window!)
    (def w (%window-at i))
    (%window-set! i 5 (%micros))
    (%window-set! i 6 #f)
    (when (List ref 4 w)
      (do (def p (%pane (List ref 2 w)))
          (def name (if (%in-mode? p) "[tmux]" (%program (%pane-fd p))))
          (unless (if (null? name) #t (str=? name (List ref 3 w)))
            (do (%window-set! i 3 name) (%draw-status) (set! %touched #t)
                (unless (= (List ref 5 w) 0) (%hook! "window-renamed" (%window-hook (%window-at i))))))))))

; Window I's name to be looked at: now, or once 500 ms have passed since
; it last was, tmux's NAME_INTERVAL.
(def %name-due!
  (fn (_ i)
    (if (< (+ (List ref 5 (%window-at i)) 500000) (%micros)) (%check-name! i) (%window-set! i 6 #t))))

; The name of the foreground program on the terminal whose master is FD,
; the kernel's name for its process group's leader, or nil.
(def %program
  (fn (_ fd)
    (def pgrp (%int (ptr-call %c-tcgetpgrp fd)))
    (if (< pgrp 1) ()
      ((fn (_ e) (if (null? e) () (rest e)))
       (List find (fn (_ e) (eq? (first e) (lit comm))) (Host process pgrp))))))

; Window I renamed NAME, its name no longer following its program.
(def %rename!
  (fn (_ i name)
    (%window-set! i 3 name)
    (%window-set! i 4 #f)
    (%draw-status)
    (%hook! "window-renamed" (%window-hook (%window-at i)))))

; --- the status line's messages and questions -----------------------------

(def %micros
  (fn (_)
    (def t (Sys time-of-day))
    (+ (* (first t) 1000000) (rest t))))

; TEXT on the status line for display-time, or until a key, its first
; letter a capital, as tmux shows a command's message.
(def %say!
  (fn (_ text)
    (%show! (if (= (Str8 length text) 0) text (Str8 append (Str8 upcase (Str8 sub 0 1 text)) (Str8 sub 1 (- (Str8 length text) 1) text)))
      ())))

; TEXT on the status line for MS milliseconds, display-time's for nil, or
; until a key for 0, as display-message shows it.
(def %show!
  (fn (_ text ms)
    (def wait (if (null? ms) (%option "display-time") ms))
    (unless (null? %client) (%log! (Str8 append (%client-name %client) " message: " text)))
    (set! %message text)
    (set! %until (+ (%micros) (if (= wait 0) 315360000000000 (* 1000 wait))))
    (%draw-status)))

; Whether status-interval's seconds have passed since the status lines
; were last drawn for it, the next time set when they have; never for 0.
(def %status-next 0)
(def %status-tick!
  (fn (_)
    (def every (* 1000000 (%option "status-interval")))
    (def now (%micros))
    (if (if (< 0 every) (<= %status-next now) #f) (do (set! %status-next (+ now every)) #t) #f)))

; What display-message shows without a format, tmux's.
(def %display-template
  "[#{session_name}] #{window_index}:#{window_name}, current pane #{pane_index} - (%H:%M %d-%b-%y)")

; TEXT asked on the status line; YES called if the answer is y.
(def %ask!
  (fn (_ text yes)
    (set! %message ())
    (set! %prompt-key %runner)
    (set! %prompt (list text "" 0 yes #f #f () #f #f))
    (%draw-status)))

; LABEL on the status line and TEXT after it to be edited, the cursor at
; its end; YES called with the text Enter takes.  A COMMAND prompt keeps
; a history and completes commands' names.
(def %ask-for!
  (fn (_ label text yes command)
    (set! %message ())
    (set! %prompt-key %runner)
    (set! %prompt (list label text (str-byte-len text) yes #t command () #f #f))
    (set! %back -1)
    (set! %choices "")
    (%draw-status)))

; LABEL asked on the active pane's bottom row, as tmux's command-prompt
; -P: YES called with the text Enter takes, and CHANGED, unless nil, with
; the text after a prefix each time it changes, as -i's, and at once.
; With ONE, as -1, the first key typed is the answer.
(def %ask-in-pane!
  (fn (_ label yes changed one)
    (set! %message ())
    (set! %prompt-key %runner)
    (set! %prompt (list label "" 0 yes #t #f changed #t one))
    (set! %choices "")
    (set! %touched #t)
    (unless (null? changed) (changed "="))))
(def %in-pane? (fn (_) (if (null? %prompt) #f (List ref 7 %prompt))))

; The lines run from the command prompt, the latest first, 100 at most,
; tmux's prompt-history-limit; which of them the prompt shows, -1 for
; none; and the names Tab offers, shown after the text until the next key.
(def %history ())
(def %back -1)
(def %choices "")

; Where a question's text is shown from: as far along as keeps its cursor
; on the WIDTH it has after its label, tmux's.
(def %scrolled
  (fn (_ width)
    (%max 0 (- (+ (List ref 2 %prompt) 1) (%max 1 (- width (Str8 length (first %prompt))))))))


; TEXT read and run: text that does not read runs none of its commands.
(def %run-text!
  (fn (_ text)
    ((fn (_ parsed) (if (first parsed) (%run-all! (List ref 1 parsed)) (%say! (List ref 1 parsed))))
     (command-parse text))))

; COMMANDS run in turn, a command that fails stopping the ones after it,
; its message said.
(def %run-all! (fn (_ commands) (%run-for! () %current commands ())))

; COMMANDS run as KEY's binding, the key known to the message log.
(def %run-key!
  (fn (_ key commands)
    (def was %runner)
    (set! %runner key)
    (%run-all! commands)
    (set! %runner was)))

; The key whose binding asked the question shown; F, its answer, run as
; that key.
(def %prompt-key ())
(def %answered!
  (fn (_ f)
    (def was %runner)
    (set! %runner %prompt-key)
    (f)
    (set! %runner was)))

; TEXT's digits as a number, or nil when it is empty or holds another
; character; with SIGNED, a leading - too.
(def %count
  (fn (_ text)
    (def n (Str8 length text))
    ((fn (self i acc)
       (match
         ((= i n) (if (= n 0) () acc))
         (((fn (_ c) (if (< 47 c) (< c 58) #f)) (ptr-ref (str->ptr text) i 1))
           (self (+ i 1) (+ (* acc 10) (- (ptr-ref (str->ptr text) i 1) 48))))
         (#t ())))
     0 0)))
(def %signed
  (fn (_ text)
    (if (if (< 1 (Str8 length text)) (str=? (Str8 sub 0 1 text) "-") #f)
      ((fn (_ k) (if (null? k) () (- 0 k))) (%count (Str8 sub 1 (- (Str8 length text) 1) text)))
      (%count text))))

; TEXT less PREFIX when it starts with it.
(def %less
  (fn (_ prefix text)
    (if (if (<= (Str8 length prefix) (Str8 length text)) (str=? prefix (Str8 sub 0 (Str8 length prefix) text)) #f)
      (Str8 sub (Str8 length prefix) (- (Str8 length text) (Str8 length prefix)) text)
      text)))

; --- targets ------------------------------------------------------------

; A target read as tmux reads one, for a session, a window or a pane
; (KIND): SESSION:WINDOW.PANE, each part left out for the current one;
; %N a pane by its id; and a bare word a pane's number in the current
; window, else a window, else a session, as KIND allows.  A session is
; named whole or by the start of its name, when only one starts so; a
; window by its number or its name; a pane by its number, or + and - for
; the one after and before the active one.  A leading = asks for the
; whole name.  BASE is the current session.  Answers (SESSION WINDOW
; PANE), the session entered, or tmux's message.
(def %find
  (fn (_ kind target base)
    (%stash!)
    (def missing (fn (_ what text) (Str8 append "can't find " what ": " text)))
    (def at (fn (_ c) (Str8 index-of c target)))
    (def before (fn (_ i) (Str8 sub 0 i target)))
    (def after (fn (_ i) (Str8 sub (+ i 1) (- (Str8 length target) (+ i 1)) target)))
    ; in session S, window WT ("" for the current one), pane PT (nil for
    ; the window's active one)
    (def in
      (fn (_ s wt pt)
        (if (null? s) "no current session"
          (do (%enter! s)
              (%save-window!)
              (def wi (if (= (Str8 length wt) 0) %window (%window-named wt)))
              (match
                ((null? wi) (missing "window" (%less "=" wt)))
                ((null? pt) (list s wi (List ref 2 (%window-at wi))))
                (#t ((fn (_ id) (if (null? id) (missing "pane" pt) (list s wi id))) (%pane-in wi pt))))))))
    ; WINDOW.PANE, an empty PANE the window's active one
    (def window-dot
      (fn (_ s text)
        ((fn (_ dot)
           (if (null? dot) (in s text ())
             ((fn (_ pt) (in s (Str8 sub 0 dot text) (if (= (Str8 length pt) 0) () pt)))
              (Str8 sub (+ dot 1) (- (Str8 length text) (+ dot 1)) text))))
         (Str8 index-of "." text))))
    (match
      ((null? target) (in base "" ()))
      ((%prefix? "%" target)
        ((fn (_ id)
           ((fn (_ s)
              (if (null? s) (missing "pane" target)
                (do (%enter! s) (%save-window!) (list s (first (%window-of id)) id))))
            (if (null? id) () (%holder-of id))))
         (%count (Str8 sub 1 (- (Str8 length target) 1) target))))
      ((not (null? (at ":")))
        ((fn (_ part)
           (def s (if (= (Str8 length part) 0) base (%session-named part)))
           (if (null? s) (missing "session" part) (window-dot s (after (at ":")))))
         (before (at ":"))))
      ((not (null? (at "."))) (window-dot base target))
      ((eq? kind (lit session))
        ((fn (_ s) (if (null? s) (missing "session" target) (in s "" ()))) (%session-named target)))
      (#t
        (do (unless (null? base) (do (%enter! base) (%save-window!)))
            (def id (if (if (null? base) #t (not (eq? kind (lit pane)))) () (%pane-in %window target)))
            (def wi (if (null? base) () (%window-named target)))
            (def s (%session-named target))
            (match
              ((not (null? id)) (list base %window id))
              ((not (null? wi)) (in base target ()))
              ((not (null? s)) (in s "" ()))
              (#t (missing (symbol->str kind) target))))))))

; Where new-window's TARGET puts a window, as tmux reads it:
; SESSION:INDEX, either part left out for the current session and the
; lowest free number; a bare word a number, else a window's name, else a
; session.  A window named answers its number, which is in use.  BASE is
; the current session.  Answers (SESSION . INDEX), INDEX nil for the
; lowest free, the session entered, or tmux's message.
(def %find-index
  (fn (_ target base)
    (def place
      (fn (_ s text)
        (if (null? s) "no current session"
          (do (%enter! s)
              (%save-window!)
              (match
                ((= (Str8 length text) 0) (pair s ()))
                ((not (null? (%count text))) (pair s (%count text)))
                ; an offset here is of the number, whatever is there
                ((%offset? text)
                  ((fn (_ i) (if (if (null? i) #t (< i 0)) (Str8 append "can't find window: " text) (pair s i)))
                   ((fn (_ by) (if (null? by) () (+ %window by))) (%offset text))))
                (#t ((fn (_ wi) (if (null? wi) (Str8 append "can't find window: " text) (pair s wi)))
                     (%window-named text))))))))
    (def colon (if (null? target) () (Str8 index-of ":" target)))
    (match
      ((null? target) (place base ""))
      ((not (null? colon))
        ((fn (_ part wt)
           ((fn (_ s) (if (null? s) (Str8 append "can't find session: " part) (place s wt)))
            (if (= (Str8 length part) 0) base (%session-named part))))
         (Str8 sub 0 colon target) (Str8 sub (+ colon 1) (- (Str8 length target) (+ colon 1)) target)))
      (#t
        ((fn (_ r s) (if (if (str? r) (not (null? s)) #f) (place s "") r))
         (place base target) (%session-named target))))))

; The session TEXT names: by its whole name, else the one whose name it
; starts, when only one does; with a leading =, by its whole name only.
(def %session-named
  (fn (_ text)
    (if (%prefix? "=" text) (%named (%less "=" text))
      ((fn (_ s)
         (if (not (null? s)) s
           ((fn (_ ms) (if (if (null? ms) #f (null? (rest ms))) (first ms) ()))
            (List filter (fn (_ s) (%prefix? text (%record-name s))) %sessions))))
       (%named text)))))

; The window TEXT names in the session entered, its index: + or - and a
; number, 1 when left out, that many windows after or before the shown
; one, around the ends; its number, or its whole name, else the one whose
; name it starts, when only one does; with a leading =, its whole name
; only.  Nil for none.
(def %window-named
  (fn (_ text)
    (def t (%less "=" text))
    (def whole (%prefix? "=" text))
    (def starts (if (if whole #t (= (Str8 length t) 0)) () (List filter (fn (_ w) (%prefix? t (List ref 3 w))) %windows)))
    (def by-name
      (fn (_)
        (def named (List find (fn (_ w) (str=? (List ref 3 w) t)) %windows))
        (match
          ((not (null? named)) (first named))
          ((if (null? starts) #f (null? (rest starts))) (first (first starts)))
          (#t ()))))
    (def k (%count t))
    (match
      ((if whole #f (%offset? t))
        ((fn (_ by) (if (null? by) () (%nth-window by))) (%offset t)))
      ((if (null? k) #f (not (null? (%window-at k)))) k)
      (#t (by-name)))))
; Whether TEXT is an offset, + or - first, and its number: 1 for the sign
; alone, nil when what follows is not a number from 1.
(def %offset? (fn (_ text) (if (%prefix? "+" text) #t (%prefix? "-" text))))
(def %offset
  (fn (_ text)
    (def k (if (= (Str8 length text) 1) 1 (%count (Str8 sub 1 (- (Str8 length text) 1) text))))
    (match ((null? k) ()) ((< k 1) ()) ((%prefix? "-" text) (- 0 k)) (#t k))))
; The index of the window BY after the shown one, before it when BY is
; less than 0, around the ends.
(def %nth-window
  (fn (_ by)
    (def n (List length %windows))
    (def at ((fn (self ws i) (if (= (first (first ws)) %window) i (self (rest ws) (+ i 1)))) %windows 0))
    (first (List ref (int% (+ (int% (+ at by) n) n) n) %windows))))

; The pane TEXT names in window WI of the session entered, its id: its
; number, + or - the one after or before the active one; nil for none.
(def %pane-in
  (fn (_ wi text)
    (def w (%window-at wi))
    (def order (List ref 8 w))
    (def active (List ref 2 w))
    (match
      ((str=? text "+") (%after order active order))
      ((str=? text "-") (%after (List reverse order) active order))
      ; %ID, a pane of the window's by its id
      ((%prefix? "%" text)
        ((fn (_ id) (if (if (null? id) #f (not (null? (List find (fn (_ x) (= x id)) order)))) id ()))
         (%count (%less "%" text))))
      (#t ((fn (_ k) (if (if (null? k) #t (<= (List length order) k)) () (List ref k order))) (%count text))))))

; The session a command from the shell is run in: the one holding the
; pane its TMUX and TMUX_PANE name, when TMUX is this server's, else the
; one used last, as tmux finds it.
(def %best
  (fn (_ tmux pane)
    (%stash!)
    (def fields (Str8 split "," tmux))
    (def mine (if (< 2 (List length fields)) (str=? (List ref 1 fields) (%num (Sys getpid))) #f))
    (def id (if (if mine (%prefix? "%" pane) #f) (%count (Str8 sub 1 (- (Str8 length pane) 1) pane)) ()))
    (def holder (if (null? id) () (%holder-of id)))
    (match
      ((not (null? holder)) holder)
      ((null? %sessions) ())
      (#t (List ref (- (List length %sessions) 1) %sessions)))))

; Session S made the one used last.
(def %used! (fn (_ s) (set! %sessions (List append (List filter (fn (_ x) (not (obj-same? x s))) %sessions) (list s)))))

; The directions of the flags D L R U, as layout-beside names them.
(def %direction
  (fn (_ flags)
    ((fn (_ d) (if (null? d) () (%symbol (first d))))
     (List filter (fn (_ d) (not (null? (command-flag flags d)))) (lit ("D" "L" "R" "U"))))))
(def %symbol
  (fn (_ d) (match ((str=? d "D") (lit D)) ((str=? d "L") (lit L)) ((str=? d "R") (lit R)) (#t (lit U)))))

; TEMPLATE with each %% and %1 in it the ANSWER, as command-prompt fills
; its template.
(def %fill
  (fn (_ template answer)
    (def n (Str8 length template))
    ((fn (self i acc)
       (match
         ((= i n) acc)
         ((if (str=? (Str8 sub i 1 template) "%") (< (+ i 1) n) #f)
           ((fn (_ c) (if (if (str=? c "%") #t (str=? c "1")) (self (+ i 2) (Str8 append acc answer)) (self (+ i 1) (Str8 append acc "%"))))
            (Str8 sub (+ i 1) 1 template)))
         (#t (self (+ i 1) (Str8 append acc (Str8 sub i 1 template))))))
     0 "")))

; The first word of TEXT.
(def %first-word
  (fn (_ text) ((fn (_ ws) (if (null? ws) "" (first ws))) (List filter (fn (_ w) (< 0 (Str8 length w))) (Str8 split " " (Str8 trim text))))))

; The command prompt, as command-prompt asks: LABEL, or (NAME) for a
; TEMPLATE's first command, or : for none; INITIAL to edit; the answer
; run, put in the template.
(def %command-prompt!
  (fn (_ label initial template)
    (%ask-for!
      (match
        ((not (null? label)) (Str8 append (%format label) " "))
        ((null? template) ":")
        (#t (Str8 append "(" (%first-word template) ") ")))
      (if (null? initial) "" (%format initial))
      (fn (_ answer)
        (%remember! answer)
        (%run-text! (if (null? template) answer (%fill template answer))))
      #t)))

; --- key tables ---------------------------------------------------------

; The key tables, (TABLE . BINDINGS), each binding (KEY REPEAT COMMANDS
; NOTE), REPEAT whether it was bound with -r, COMMANDS as command-parse
; reads them, NOTE -N's or nil; the server's, as its options are.
(def %tables ())

; KEY's binding in TABLE, or nil.
(def %bound
  (fn (_ table key)
    ((fn (_ t) (if (null? t) () (List find (fn (_ b) (str=? (first b) key)) (rest t))))
     (List find (fn (_ t) (str=? (first t) table)) %tables))))

; TABLE's bindings, nil when it has none and so is not there.
(def %bound-table
  (fn (_ table) ((fn (_ t) (if (null? t) () (rest t))) (List find (fn (_ t) (str=? (first t) table)) %tables))))

; TABLE's bindings made BINDINGS.
(def %table!
  (fn (_ table bindings)
    (set! %tables
      (pair (pair table bindings) (List filter (fn (_ t) (not (str=? (first t) table))) %tables)))))

; KEY in TABLE bound to COMMANDS, repeating or not, with NOTE, or unbound
; for nil.
(def %bind!
  (fn (_ table key repeat commands note)
    ((fn (_ t)
       (%table! table
         ((fn (_ others) (if (null? commands) others (List append others (list (list key repeat commands note)))))
          (List filter (fn (_ b) (not (str=? (first b) key))) (if (null? t) () (rest t))))))
     (List find (fn (_ t) (str=? (first t) table)) %tables))))

; Whether string A sorts before B, as strcmp sorts them.
(def %before? (fn (_ a b) (< (%int (ptr-call %c-strcmp (str->ptr a) (str->ptr b))) 0)))

; TEXT padded with spaces to WIDTH characters.
(def %padded
  (fn (_ text width) (Str8 append text (Str8 repeat (%max 0 (- width (Str8 length text))) " "))))

; list-keys, as tmux writes it: the bindings of TABLE, or of every table
; in name order, each table's in tmux's order of its keys, or KEY's
; alone; with ONCE the first.  Each is a bind-key line, the tables and
; keys padded to the widest, -r's room kept when one repeats.  With
; NOTES, the prefix key or START and a space, the key and its note, or
; with ALL a binding with none its commands.  Answers the lines, or
; tmux's message.
(def %list-keys
  (fn (_ table key once notes all start)
    (def there? (fn (_ t) (if (str=? (first t) "root") #t (not (null? (rest t))))))
    (def all-tables (if (List any? (fn (_ t) (str=? (first t) "root")) %tables) %tables (pair (list "root") %tables)))
    (def known (List sort (fn (_ a b) (%before? (first a) (first b))) (List filter there? all-tables)))
    (def named (if (null? key) () (key-name key)))
    (def tables (if (null? table) known (List filter (fn (_ t) (str=? (first t) table)) known)))
    (def rows
      (List fold
        (fn (_ acc t)
          (List append acc
            (List map (fn (_ b) (pair (first t) b))
              (List sort (fn (_ a b) (< (key-order (first a)) (key-order (first b))))
                (List filter
                  (fn (_ b) (if (if (null? named) #t (str=? (first b) named)) (if notes (if all #t (not (null? (List ref 3 b)))) #t) #f))
                  (rest t))))))
        () tables))
    (def shown (if (if once (not (null? rows)) #f) (list (first rows)) rows))
    (def widest (fn (_ f) (List fold (fn (_ m r) (%max m (Str8 length (f r)))) 0 shown)))
    (match
      ((if (null? tables) (not (null? table)) #f) (Str8 append "table " table " doesn't exist"))
      ((if (null? named) (not (null? key)) #f) (Str8 append "invalid key: " key))
      ((if (null? shown) (not (null? key)) #f) (Str8 append "unknown key: " key))
      (notes
        ((fn (_ lead kw)
           (List map
             (fn (_ r) (Str8 append lead (%padded (first (rest r)) (+ kw 1))
                         ((fn (_ note) (if (null? note) (command-print-escaped (List ref 2 (rest r))) note)) (List ref 3 (rest r)))))
             shown))
         (Str8 append (if (null? start) (%option "prefix") start) " ")
         (widest (fn (_ r) (first (rest r))))))
      (#t
        ((fn (_ repeat tw kw)
           (List map
             (fn (_ r)
               (Str8 append "bind-key " (if repeat (if (List ref 1 (rest r)) "-r" "  ") "") " -T " (%padded (first r) tw) " "
                 (%padded (command-quote (first (rest r))) kw) " " (command-print-escaped (List ref 2 (rest r)))))
             shown))
         (List any? (fn (_ r) (List ref 1 (rest r))) shown)
         (widest first)
         (widest (fn (_ r) (first (rest r)))))))))

; tmux's bindings of the keys x-tmux has, with tmux's notes; the menus'
; items those whose commands it has.
(def %defaults
  (Str8 join "\n"
    (list "bind -N \"Send the prefix key\" C-b send-prefix" "bind -N \"Rotate through the panes\" C-o rotate-window"
      "bind -N \"Select next layout\" Space next-layout" "bind -N \"Split window vertically\" '\"' split-window"
      "bind -N \"List all paste buffers\" '#' list-buffers"
      "bind -N \"Delete the most recent paste buffer\" - delete-buffer"
      "bind -N \"Choose a paste buffer from a list\" = choose-buffer -Z"
      "bind -N \"Split window horizontally\" % split-window -h"
      "bind -N \"Kill current window\" & confirm-before -p \"kill-window #W? (y/n)\" kill-window"
      "bind -N \"Rename current window\" , command-prompt -I \"#W\" { rename-window -- \"%%\" }"
      "bind -N \"Select window 0\" 0 select-window -t :=0" "bind -N \"Select window 1\" 1 select-window -t :=1"
      "bind -N \"Select window 2\" 2 select-window -t :=2" "bind -N \"Select window 3\" 3 select-window -t :=3"
      "bind -N \"Select window 4\" 4 select-window -t :=4" "bind -N \"Select window 5\" 5 select-window -t :=5"
      "bind -N \"Select window 6\" 6 select-window -t :=6" "bind -N \"Select window 7\" 7 select-window -t :=7"
      "bind -N \"Select window 8\" 8 select-window -t :=8" "bind -N \"Select window 9\" 9 select-window -t :=9"
      "bind -N \"Prompt for a command\" : command-prompt"
      "bind -N \"Switch to previous client\" ( switch-client -p" "bind -N \"Switch to next client\" ) switch-client -n"
      "bind -N \"Switch to the last client\" L switch-client -l"
      "bind -N \"Move to the previously active pane\" \; last-pane"
      "bind -N \"List key bindings\" ? list-keys -N"
      "bind -N \"Enter copy mode\" [ copy-mode" "bind -N \"Paste the most recent paste buffer\" ] paste-buffer -p"
      "bind -N \"Create a new window\" c new-window" "bind -N \"Detach the current client\" d detach-client"
      "bind -N \"Select the previously current window\" l last-window"
      "bind -N \"Select the next window\" n next-window" "bind -N \"Select the next pane\" o select-pane -t :.+"
      "bind -N \"Select the previous window\" p previous-window" "bind -N \"Display pane numbers\" q display-panes"
      "bind -N \"Choose a session from a list\" s choose-tree -Zs" "bind -N \"Choose a window from a list\" w choose-tree -Zw"
      "bind -N \"Show a clock\" t clock-mode" "bind -N \"Search for a pane\" f command-prompt { find-window -Z \"%%\" }"
      "bind -N \"Kill the active pane\" x confirm-before -p \"kill-pane #P? (y/n)\" kill-pane"
      "bind -N \"Zoom the active pane\" z resize-pane -Z"
      (Str8 append "bind -N \"Display window menu\" < { display-menu -x W -y W -T '#[align=centre]#{window_index}:#{window_name}'"
        " '#{?#{>:#{session_windows},1},,-}Swap Left' l { swap-window -t :-1 }"
        " '#{?#{>:#{session_windows},1},,-}Swap Right' r { swap-window -t :+1 } ''"
        " Kill X { kill-window } Respawn R { respawn-window -k }"
        " Rename n { command-prompt -I '##W' { rename-window -- '%%' } } '' 'New At End' W { new-window } }")
      (Str8 append "bind -N \"Display pane menu\" > { display-menu -x P -y P -T '#[align=centre]#{pane_index} (#{pane_id})'"
        " 'Horizontal Split' h { split-window -h } 'Vertical Split' v { split-window -v } ''"
        " '#{?#{>:#{window_panes},1},Swap Up,}' u { swap-pane -U }"
        " '#{?#{>:#{window_panes},1},Swap Down,}' d { swap-pane -D } ''"
        " Kill X { kill-pane } Respawn R { respawn-pane -k }"
        " '#{?#{>:#{window_panes},1},,-}#{?window_zoomed_flag,Unzoom,Zoom}' z { resize-pane -Z } }")
      "bind -N \"Swap the active pane with the pane above\" \\{ swap-pane -U"
      "bind -N \"Swap the active pane with the pane below\" \\} swap-pane -D"
      "bind -N \"Show messages\" \\~ show-messages"
      "bind -N \"Set the even-horizontal layout\" M-1 select-layout even-horizontal"
      "bind -N \"Set the even-vertical layout\" M-2 select-layout even-vertical"
      "bind -N \"Set the main-horizontal layout\" M-3 select-layout main-horizontal"
      "bind -N \"Set the main-vertical layout\" M-4 select-layout main-vertical"
      "bind -N \"Select the tiled layout\" M-5 select-layout tiled"
      "bind -N \"Set the main-horizontal-mirrored layout\" M-6 select-layout main-horizontal-mirrored"
      "bind -N \"Set the main-vertical-mirrored layout\" M-7 select-layout main-vertical-mirrored"
      "bind -N \"Rotate through the panes in reverse\" M-o rotate-window -D"
      "bind -N \"Enter copy mode and scroll up\" PPage copy-mode -u"
      "bind -N \"Select the pane above the active pane\" -r Up select-pane -U"
      "bind -N \"Select the pane below the active pane\" -r Down select-pane -D"
      "bind -N \"Select the pane to the left of the active pane\" -r Left select-pane -L"
      "bind -N \"Select the pane to the right of the active pane\" -r Right select-pane -R"
      "bind -N \"Resize the pane up by 5\" -r M-Up resize-pane -U 5"
      "bind -N \"Resize the pane down by 5\" -r M-Down resize-pane -D 5"
      "bind -N \"Resize the pane left by 5\" -r M-Left resize-pane -L 5"
      "bind -N \"Resize the pane right by 5\" -r M-Right resize-pane -R 5"
      "bind -N \"Resize the pane up\" -r C-Up resize-pane -U" "bind -N \"Resize the pane down\" -r C-Down resize-pane -D"
      "bind -N \"Resize the pane left\" -r C-Left resize-pane -L"
      "bind -N \"Resize the pane right\" -r C-Right resize-pane -R")))

; --- options --------------------------------------------------------------

; The options x-tmux has: (NAME KIND DEFAULT LOW HIGH), KIND key, number
; (DEFAULT LOW and HIGH numbers), choice (LOW the choices), string or
; style.  A choice of off and on without a value is turned over.
(def %window-format "#I:#W#{?window_flags,#{window_flags}, }")
; The border-lines options' choices, in tmux's order.
(def %box-lines-names (lit ("single" "double" "heavy" "simple" "rounded" "padded" "none")))
(def %option-specs
  (list (list "clock-mode-colour" (lit colour) "blue" () ())
    (list "clock-mode-style" (lit choice) "24" (lit ("12" "24" "12-with-seconds" "24-with-seconds")) ())
    (list "display-panes-time" (lit number) 1000 1 2147483647)
    (list "display-time" (lit number) 750 0 2147483647)
    (list "history-limit" (lit number) 2000 0 2147483647)
    (list "menu-border-lines" (lit choice) "single" %box-lines-names ())
    (list "menu-border-style" (lit style) "bg=black,fg=white" () ())
    (list "menu-selected-style" (lit style) "bg=yellow,fg=black" () ())
    (list "menu-style" (lit style) "bg=black,fg=white" () ())
    (list "message-limit" (lit number) 1000 0 2147483647)
    (list "message-style" (lit style) "bg=yellow,fg=black" () ())
    (list "mode-keys" (lit choice) "emacs" (lit ("emacs" "vi")) ())
    (list "popup-border-lines" (lit choice) "single" %box-lines-names ())
    (list "popup-border-style" (lit style) "bg=black,fg=white" () ())
    (list "popup-style" (lit style) "bg=black,fg=white" () ())
    (list "prefix" (lit key) "C-b" () ())
    (list "repeat-time" (lit number) 500 0 2000000)
    (list "status" (lit choice) "on" (lit ("off" "on")) ())
    (list "status-interval" (lit number) 15 0 2147483647)
    (list "status-justify" (lit choice) "left" (lit ("left" "centre" "right" "absolute-centre")) ())
    (list "status-left" (lit string) "[#{session_name}] " () ())
    (list "status-left-length" (lit number) 10 0 32767)
    (list "status-left-style" (lit style) "default" () ())
    (list "status-right" (lit string)
      "#{?window_bigger,[#{window_offset_x}#,#{window_offset_y}] ,}\"#{=21:pane_title}\" %H:%M %d-%b-%y" () ())
    (list "status-right-length" (lit number) 40 0 32767)
    (list "status-right-style" (lit style) "default" () ())
    (list "status-style" (lit style) "bg=green,fg=black" () ())
    (list "window-status-current-format" (lit string) %window-format () ())
    (list "window-status-current-style" (lit style) "underscore" () ())
    (list "window-status-format" (lit string) %window-format () ())
    (list "window-status-last-style" (lit style) "default" () ())
    (list "window-status-separator" (lit string) " " () ())
    (list "window-status-style" (lit style) "default" () ())))

; Option NAME's entry, nil for none; clock-mode-color is tmux's other name
; for clock-mode-colour.
(def %option-spec
  (fn (_ name)
    (def own (if (str=? name "clock-mode-color") "clock-mode-colour" name))
    (List find (fn (_ s) (str=? (first s) own)) %option-specs)))

; The options' values, (NAME . VALUE).
(def %options ())
(def %option (fn (_ name) (rest (List find (fn (_ o) (str=? (first o) name)) %options))))

; Every option and key at its default; mode-keys vi when VISUAL or EDITOR
; is vi's, as tmux decides.
(def %defaults!
  (fn (_)
    (set! %options (List map (fn (_ s) (pair (first s) (List ref 2 s))) %option-specs))
    (%set-option! "mode-keys" (if (copy-vi?) "vi" "emacs"))
    (set! %tables ())
    (List for-each (fn (_ c) (%run! (rest c))) (List ref 1 (command-read %defaults)))))

; NAME set to VALUE, as set-option sets it: nil, or tmux's message.  The
; panes are placed again when the status line comes or goes.
(def %set-option!
  (fn (_ name value)
    (def spec (%option-spec name))
    (def kind (if (null? spec) () (List ref 1 spec)))
    (def put!
      (fn (_ v)
        (set! %options (List map (fn (_ o) (if (str=? (first o) (first spec)) (pair (first o) v) o)) %options))
        (unless (null? %current) (if (str=? name "status") (%redraw!) (%draw-status)))
        ()))
    (match
      ((null? spec) (Str8 append "invalid option: " name))
      ((if (null? value) (eq? kind (lit choice)) #f)
        (if (equal? (List ref 3 spec) (lit ("off" "on"))) (put! (if (str=? (%option name) "on") "off" "on"))
          "empty value"))
      ((null? value) "empty value")
      ((eq? kind (lit string)) (put! value))
      ((eq? kind (lit number))
        ((fn (_ k)
           (match
             ((null? k) (Str8 append "value is invalid: " value))
             ((< k (List ref 3 spec)) (Str8 append "value is too small: " value))
             ((< (List ref 4 spec) k) (Str8 append "value is too large: " value))
             (#t (put! k))))
         (%signed value)))
      ((eq? kind (lit choice))
        (if (null? (List find (fn (_ c) (str=? c value)) (List ref 3 spec))) (Str8 append "unknown value: " value)
          (do (when (str=? name "mode-keys") (set! %vi (str=? value "vi"))) (put! value))))
      ((eq? kind (lit colour))
        (if (if (List any? (fn (_ c) (not (null? (Str8 index-of c value)))) (lit ("," " "))) #t
              (if (str=? value "") #f (null? (%style-on %plain (Str8 append "fg=" value) %plain))))
          (Str8 append "invalid colour: " value)
          (put! value)))
      ((eq? kind (lit key)) ((fn (_ k) (if (null? k) (Str8 append "bad key: " value) (put! k))) (key-name value)))
      (#t (if (null? (%style-on %plain value %plain)) (Str8 append "invalid style: " value) (put! value))))))

; --- styles -------------------------------------------------------------------

; A style as SGR draws it: (FG BG ATTRIBUTES), FG and BG SGR's parameters
; for a colour, ATTRIBUTES the parameters of those it has, in order.  The
; terminal's own is plain.
(def %plain (lit ("39" "49" ())))
(def %attributes
  (lit (("bold" . "1") ("bright" . "1") ("dim" . "2") ("italics" . "3") ("underscore" . "4") ("blink" . "5")
        ("reverse" . "7") ("hidden" . "8") ("strikethrough" . "9"))))
(def %attribute-order (lit ("1" "2" "3" "4" "5" "7" "8" "9")))
(def %sgr
  (fn (_ s) (Str8 append "0" (Str8 join "" (List map (fn (_ a) (Str8 append ";" a)) (List ref 2 s))) ";" (first s) ";" (List ref 1 s))))

; STATE with STYLE laid over it, as tmux lays one: fg= and bg= a colour's
; name, bright name, colourN or #RRGGBB, or default for BASE's; an
; attribute added, noATTRIBUTE taken away, none every one taken away;
; default BASE again.  The parts go by commas or spaces; nil for a style
; that does not read.  fill=, align=, list, range and the like draw
; nothing here and are passed over.
(def %style-on
  (fn (_ state style base)
    (def names (lit ("black" "red" "green" "yellow" "blue" "magenta" "cyan" "white")))
    (def at (fn (self xs k c) (match ((null? xs) ()) ((str=? (first xs) c) k) (#t (self (rest xs) (+ k 1) c)))))
    (def hex (fn (_ s) (guard (e ()) (tmux-int s 16))))
    ; colour C as SGR's parameter, FROM 30 for the foreground, 40 the
    ; background, OWN BASE's
    (def colour
      (fn (_ c from own)
        (match
          ((str=? c "default") own)
          ((not (null? (at names 0 c))) (%num (+ from (at names 0 c))))
          ((if (%prefix? "bright" c) (not (null? (at names 0 (%less "bright" c)))) #f)
            (%num (+ from 60 (at names 0 (%less "bright" c)))))
          ((if (%prefix? "colour" c) #t (%prefix? "color" c))
            ((fn (_ k) (if (if (null? k) #t (< 255 k)) () (Str8 append (%num (+ from 8)) ";5;" (%num k))))
             (%count (%less "color" (%less "colour" c)))))
          ((if (%prefix? "#" c) (= (Str8 length c) 7) #f)
            ((fn (_ r g b)
               (if (if (null? r) #t (if (null? g) #t (null? b))) ()
                 (Str8 append (%num (+ from 8)) ";2;" (%num r) ";" (%num g) ";" (%num b))))
             (hex (Str8 sub 1 2 c)) (hex (Str8 sub 3 2 c)) (hex (Str8 sub 5 2 c))))
          (#t ()))))
    (def with
      (fn (_ attrs a keep)
        (List filter (fn (_ x) (if (str=? x a) keep (not (null? (List find (fn (_ y) (str=? y x)) attrs)))))
          %attribute-order)))
    (def passed (lit ("fill=" "align=" "list" "nolist" "range" "norange" "push-default" "pop-default" "width=")))
    ((fn (self parts st)
       (if (null? parts) st
         ((fn (_ p)
            (def attr (List find (fn (_ a) (str=? (first a) p)) %attributes))
            (def off (if (%prefix? "no" p) (List find (fn (_ a) (str=? (first a) (%less "no" p))) %attributes) ()))
            (def next (fn (_ s) (if (null? s) () (self (rest parts) s))))
            (match
              ((= (Str8 length p) 0) (self (rest parts) st))
              ((%prefix? "fg=" p)
                (next ((fn (_ c) (if (null? c) () (list c (List ref 1 st) (List ref 2 st)))) (colour (%less "fg=" p) 30 (first base)))))
              ((%prefix? "bg=" p)
                (next ((fn (_ c) (if (null? c) () (list (first st) c (List ref 2 st)))) (colour (%less "bg=" p) 40 (List ref 1 base)))))
              ((str=? p "default") (self (rest parts) base))
              ((str=? p "none") (self (rest parts) (list (first st) (List ref 1 st) ())))
              ((not (null? attr)) (self (rest parts) (list (first st) (List ref 1 st) (with (List ref 2 st) (rest attr) #t))))
              ((not (null? off)) (self (rest parts) (list (first st) (List ref 1 st) (with (List ref 2 st) (rest off) #f))))
              ((not (null? (List find (fn (_ x) (%prefix? x p)) passed))) (self (rest parts) st))
              (#t ())))
          (first parts))))
     (List flat-map (fn (_ w) (Str8 split " " w)) (Str8 split "," style)) state)))

; The style of the option NAME laid over STATE, default its own base.
(def %option-style (fn (_ name state) ((fn (_ s) (if (null? s) state s)) (%style-on state (%option name) state))))
(def %prefix? (fn (_ p s) (if (<= (Str8 length p) (Str8 length s)) (str=? p (Str8 sub 0 (Str8 length p) s)) #f)))

; --- files of commands -----------------------------------------------------

; PATH with a leading ~ made the home directory.
(def %home
  (fn (_ path)
    (if (%prefix? "~/" path) (Str8 append ((fn (_ h) (if (null? h) "" h)) (Sys getenv "HOME")) (%less "~" path)) path)))

; The file at PATH read, as source-file reads it: (missing MESSAGE) for a
; file that is not there, (parse (LINE . MESSAGE)) for one that does not
; read, which runs none of it, or (read COMMANDS), its commands to run,
; each after a function that keeps (SHOWN . LINE) in AT, a Vector of one,
; for what goes wrong in it.
(def %source
  (fn (_ path shown at)
    (def text (guard (e ()) (File read-all path)))
    (if (null? text) (list (lit missing) (Str8 append "no such file or directory: " path))
      ((fn (_ parsed)
         (if (not (first parsed)) (list (lit parse) (pair (List ref 1 parsed) (List ref 2 parsed)))
           (list (lit read)
             (List reverse
               (List fold (fn (_ acc c) (pair (rest c) (pair (fn (_) (Vector set! 0 (pair shown (first c)) at) ()) acc)))
                 () (List ref 1 parsed))))))
       (command-read text)))))

; What a file's commands said, as tmux shows them after its path: one a
; line, PATH:LINE: MESSAGE.
(def %where
  (fn (_ path said) (List map (fn (_ m) (Str8 append path ":" (%num (first m)) ": " (rest m))) said)))

; The errors of the files read as the server started, to show once the
; first session is made.
(def %config-errors ())

; FILES, each (PATH . QUIET), read and run as the server starts, as tmux
; reads its configuration: a quiet one that is not there is passed over,
; and what goes wrong kept for each line, the commands after it run.
(def %configure!
  (fn (_ files)
    (def at (Vector make 1 ()))
    (def keep!
      (fn (_ lines) (set! %config-errors (List append %config-errors lines))))
    (%run-for! () ()
      (List fold
        (fn (_ acc f)
          ((fn (_ r)
             (match
               ((eq? (first r) (lit missing)) (do (unless (rest f) (keep! (rest r))) acc))
               ((eq? (first r) (lit parse)) (do (keep! (%where (first f) (rest r))) acc))
               (#t (List append acc (List ref 1 r)))))
           (%source (%home (first f)) (first f) at)))
        () files)
      (fn (_ wrong)
        (when (str? wrong)
          (keep! (%where (first (Vector ref 0 at)) (list (pair (rest (Vector ref 0 at)) wrong)))))))))

; COMMANDS, files', run for source-file: (job START), its run parked
; until they have, then going on with WRONG, else the last of their
; messages, as tmux's source-file answers.
(def %sourced
  (fn (_ commands wrong)
    (def last (Vector make 1 ()))
    (list (lit job)
      (fn (_ run)
        (%run-for! (first run) %current commands
          (fn (_ w)
            (if (str? w) (Vector set! 0 w last)
              (set! %due
                (List append %due
                  (list (list (first run) (List ref 1 run)
                          (pair (fn (_) (if (null? wrong) (Vector ref 0 last) wrong)) (List ref 2 run))
                          (List ref 3 run))))))))
        ()))))

; LINES shown over the active pane in a view of them, as tmux shows a
; file's errors: copy mode on a screen holding them.
(def %show-lines! (fn (_ lines) (%show-lines-in! %active lines)))
; LINES shown so over pane ID.
(def %show-lines-in!
  (fn (_ id lines)
    (%clock-under! id)
    (def p (%pane id))
    (def rect (%pane-rect p))
    (def screen (vt-origin! (vt-make (List ref 2 rect) (List ref 3 rect)) (first rect) (List ref 1 rect)))
    (def text (Str8 join "\r\n" lines))
    (vt-feed! screen (str->ptr text) (str-byte-len text))
    (vt-feed! screen (str->ptr (%esc "[H")) 3)
    (%set-pane! (%with-copy p (copy-recall (copy-enter screen #f %vi) (%pane-search p))))
    (%name-due! %window)
    (set! %touched #t)))

; --- running a command -------------------------------------------------

; COMMAND, (NAME FLAGS ARGS) as command-parse reads it, run as tmux runs
; it: nil, or the message of what went wrong, tmux's, which the status
; line shows with a capital.  Without a session only the commands of a
; file of them run.
(def %run!
  (fn (_ command)
    (def name (first command))
    (def flags (List ref 1 command))
    (def args (List ref 2 command))
    (def on? (fn (_ letter) (not (null? (command-flag flags letter)))))
    (def target (fn (_) ((fn (_ t) (if (eq? t #t) () t)) (command-flag flags "t"))))
    (def source (fn (_) ((fn (_ t) (if (eq? t #t) () t)) (command-flag flags "s"))))
    (def is? (fn (_ n) (str=? name n)))
    (def table (fn (_) (if (on? "n") "root" ((fn (_ t) (if (null? t) "prefix" t)) (command-flag flags "T")))))
    ; the target found, its session entered, and THEN run on it: answers
    ; the message of what went wrong, or THEN's when it is one
    (def found
      (fn (_ kind then)
        ((fn (_ r) (if (str? r) r ((fn (_ x) (if (str? x) x ())) (then (List ref 1 r) (List ref 2 r)))))
         (%find kind (target) %current))))
    (def pane! (fn (_ then) (found (lit pane) (fn (_ wi id) (then id wi)))))
    (def window! (fn (_ then) (found (lit window) (fn (_ wi id) (then wi)))))
    (def session! (fn (_ then) (found (lit session) (fn (_ wi id) (then)))))
    ; session! for the environment's commands, whose target not found is
    ; tmux's no such session
    (def env-session!
      (fn (_ then)
        (if (if (null? (target)) #f (str? (%find (lit session) (target) %current))) (Str8 append "no such session: " (target))
          (session! then))))
    ; the target pane's window shown for THEN, given the pane; answers
    ; what THEN answers
    (def in-window!
      (fn (_ then)
        ((fn (_ r) (if (str? r) r (%in-window! (List ref 1 r) (fn (_) (then (List ref 2 r))))))
         (%find (lit pane) (target) %current))))
    (def format (fn (_ given) ((fn (_ f) (if (eq? f #t) given f)) (if (on? "F") (command-flag flags "F") given))))
    (def filter (fn (_ wi id) (if (on? "f") (format-true? (%expand (command-flag flags "f") wi id #f)) #t)))
    (def done (fn (_ x) ()))
    (unless (null? %current) (%save-window!))
    (match
      ((eq? flags #f) (Str8 append "command " name ": not in x-tmux"))
      ((is? "bind-key")
        ((fn (_ key)
           (if (null? key) (Str8 append "unknown key: " (first args))
             (if (null? (rest args)) (done (%bind! (table) key (on? "r") () ()))
               ((fn (_ cs) (if (first cs) (done (%bind! (table) key (on? "r") (List ref 1 cs) (command-flag flags "N"))) (List ref 1 cs)))
                (command-list (rest (command-arguments command)))))))
         (key-name (first args))))
      ((is? "unbind-key")
        (match
          ((on? "a") (done (%table! (table) ())))
          ((null? args) "command unbind-key: missing key")
          (#t ((fn (_ key) (if (null? key) (Str8 append "unknown key: " (first args)) (done (%bind! (table) key #f () ()))))
               (key-name (first args))))))
      ((if (is? "set-option") #t (is? "set-window-option"))
        ((fn (_ wrong) (if (if (on? "q") (%prefix? "invalid option" (if (null? wrong) "" wrong)) #f) () wrong))
         (if (on? "u")
           ((fn (_ s) (if (null? s) (Str8 append "invalid option: " (first args)) (%set-option! (first args) (List ref 2 s))))
            (%option-spec (first args)))
           (%set-option! (first args) (if (null? (rest args)) () (first (rest args)))))))
      ((is? "set-environment")
        ; the global environment, or the target session's; a file read
        ; before the first session sets none of a session's; -F's format
        ; expanded in the session the variable is set for
        ((fn (_ value)
           (def change (fn (_ env) (%env-change env (first args) (value) (on? "u") (on? "r") (on? "h"))))
           (match
             ((on? "g") ((fn (_ r) (if (str? r) r (do (set! %env-global (rest r)) ()))) (change %env-global)))
             ((if (null? %current) (null? (target)) #f) ((fn (_ r) (if (str? r) r ())) (change ())))
             (#t (env-session! (fn (_) ((fn (_ r) (if (str? r) r (do (set! %env (rest r)) ()))) (change %env)))))))
         (fn (_)
           (match
             ((null? (rest args)) ())
             ((on? "F") (if (null? %current) (format-expand (first (rest args)) (%look () ())) (%format (first (rest args)))))
             (#t (first (rest args)))))))
      ((is? "show-environment")
        ((fn (_ name)
           (if (on? "g") (%show-env %env-global name (on? "h") (on? "s"))
             (env-session! (fn (_) (%show-env %env name (on? "h") (on? "s"))))))
         (if (null? args) () (first args))))
      ((is? "set-hook")
        ((fn (_ h)
           (match
             ((str? h) h)
             ((on? "R") (done (%hook! (first h) ())))
             ((on? "u")
               (done (%hooks-put! (first h) (if (null? (rest h)) () (List filter (fn (_ e) (not (= (first e) (rest h)))) (%hook-entries (first h)))))))
             ((null? (rest args)) "empty value")
             (#t ((fn (_ parsed) (if (first parsed) (done (%hook-set! (first h) (rest h) (on? "a") (List ref 1 parsed))) (List ref 1 parsed)))
                  (command-parse (first (rest args)))))))
         (%hook-named (first args))))
      ((is? "show-hooks")
        (if (null? args) (done (%show-hooks! (if (on? "w") %window-hooks (if (on? "p") () %session-hooks)) ()))
          ((fn (_ h) (if (str? h) h (done (%show-hooks! () h)))) (%hook-named (first args)))))
      ((is? "source-file")
        ; the files read until one is not there or does not read, and
        ; those read before it run
        ((fn (self paths acc)
           (def go (fn (_ wrong) (if (null? acc) wrong (%sourced acc wrong))))
           (if (null? paths) (go ())
             ((fn (_ r)
                (match
                  ((eq? (first r) (lit missing)) (if (on? "q") (self (rest paths) acc) (go (List ref 1 r))))
                  ((eq? (first r) (lit parse))
                    ((fn (_ lines)
                       (if (null? %current) (set! %config-errors (List append %config-errors lines)) (%show-lines! lines))
                       (go ()))
                     (%where (%home (first paths)) (rest r))))
                  (#t (self (rest paths) (List append acc (List ref 1 r))))))
              (%source (%home (first paths)) (%home (first paths)) (Vector make 1 ())))))
         args ()))
      ((is? "wait-for") (%wait-for (first args) (on? "S") (on? "L") (on? "U")))
      ((if (is? "run-shell") #t (is? "if-shell"))
        ; the target pane, or with no session and none given none: a file
        ; read as the server starts runs these with none
        ((fn (_ r)
           (if (str? r) r
             ((fn (_ wi id)
                (def expand (fn (_ text) (if (null? wi) (format-expand text (%look () ())) (%expand text wi id #f))))
                (def dir
                  ((fn (_ given) (match ((not (null? given)) (expand given)) (%asked (%of %asker %cwds)) ((null? %current) ()) (#t %cwd)))
                   ((fn (_ d) (if (eq? d #t) () d)) (command-flag flags "c"))))
                (if (is? "if-shell")
                  (%if-shell (expand (first args)) (first (rest args)) (if (null? (rest (rest args))) () (List ref 2 args))
                    (on? "F") (on? "b") dir)
                  (match
                    ((null? args) ())
                    ((on? "C") (%commands-of (expand (first args))))
                    (#t (%run-shell (expand (first args)) (on? "b") (on? "E") dir (if (null? (target)) () id))))))
              (List ref 1 r) (List ref 2 r))))
         (if (if (null? (target)) (null? %current) #f) (list () () ()) (%find (lit pane) (target) %current))))
      ((is? "list-buffers")
        ((fn (_ order)
           (if (if (null? order) (on? "O") #f) "invalid sort order"
             ((fn (_ lines)
                (match
                  ((null? lines) ())
                  ((if %asked #t (null? %current)) (List for-each %said! lines))
                  (#t (%show-lines! lines)))
                ())
              (List map (fn (_ b) (%buffer-expand (format %list-buffers-format) b))
                (List filter (fn (_ b) (if (on? "f") (format-true? (%buffer-expand (command-flag flags "f") b)) #t))
                  (paste-sorted %paste (if (null? order) (lit creation) order) (on? "r")))))))
         (if (on? "O") (%sort-order (command-flag flags "O")) ())))
      ((is? "show-buffer") (%save-buffer "-" (command-flag flags "b") #f))
      ((is? "save-buffer") (%save-buffer (%path (first args)) (command-flag flags "b") (on? "a")))
      ((is? "load-buffer") (%load-buffer (%path (first args)) (command-flag flags "b")))
      ((is? "clear-history")
        ; ED 3, which clears a screen's history
        (pane! (fn (_ id wi) ((fn (_ clear) (vt-feed! (%pane-screen (%pane id)) (ptr->int (str->ptr clear)) (str-byte-len clear))) (%esc "[3J")))))
      ((is? "delete-buffer")
        ((fn (_ name)
           (def b (if (null? name) (paste-top %paste) (paste-named %paste name)))
           (match
             ((if (null? b) (not (null? name)) #f) (Str8 append "unknown buffer: " name))
             ((null? b) "no buffer")
             (#t (done (%paste-set! (paste-free %paste (paste-name b)))))))
         (command-flag flags "b")))
      ((is? "set-buffer")
        ((fn (_ name)
           (def b (if (null? name) () (paste-named %paste name)))
           (def top (if (null? name) (paste-top %paste) b))
           (match
             ((on? "n")
               (match
                 ((if (null? top) (not (null? name)) #f) (Str8 append "unknown buffer: " name))
                 ((null? top) "no buffer")
                 (#t ((fn (_ r) (if (null? (rest r)) (done (%paste-set! (first r))) (rest r)))
                      (paste-rename %paste (paste-name top) (command-flag flags "n"))))))
             ((null? args) "no data specified")
             (#t ((fn (_ r) (if (null? (rest r)) (done (%paste-set! (first r))) (rest r)))
                  (paste-set %paste (if (if (on? "a") (not (null? b)) #f) (Str8 append (paste-data b) (first args)) (first args))
                    name %buffer-limit (Sys now))))))
         ((fn (_ n) (if (eq? n #t) () n)) (command-flag flags "b"))))
      ((null? %current) "no current session")
      ((is? "choose-buffer")
        ((fn (_ order)
           (if (if (null? order) (on? "O") #f) "invalid sort order"
             (done (%choose! (if (null? order) (lit creation) order) (on? "r") (on? "N") (on? "Z")
                     (if (on? "f") (command-flag flags "f") ()) (format %choose-format)
                     (if (null? args) %choose-command (first args))))))
         (if (on? "O") (%sort-order (command-flag flags "O")) ())))
      ((is? "choose-tree")
        ((fn (_ order)
           (if (if (null? order) (on? "O") #f) "invalid sort order"
             (pane!
               (fn (_ id wi)
                 (unless (%tree-shows? id)
                   (%choose-tree! id wi (if (null? order) (lit index) order) (on? "r") (on? "N") (on? "Z")
                     (match ((on? "s") (lit session)) ((on? "w") (lit window)) (#t (lit pane)))
                     (if (on? "f") (command-flag flags "f") ()) (format %tree-format)
                     (if (null? args) %tree-command (first args))))))))
         (if (on? "O") (%tree-order (command-flag flags "O")) ())))
      ((is? "find-window")
        (pane!
          (fn (_ id wi)
            (unless (%tree-shows? id)
              (%choose-tree! id wi (lit index) #f #f (on? "Z") (lit pane)
                (%find-filter (first args) (on? "C") (on? "N") (on? "T") (on? "r") (on? "i")) %tree-format
                %tree-command)))))
      ((is? "clock-mode") (pane! (fn (_ id wi) (%clock! id))))
      ((is? "command-prompt")
        (done (%command-prompt! (command-flag flags "p") (command-flag flags "I") (if (null? args) () (first args)))))
      ((is? "confirm-before")
        (done (%ask! (if (on? "p") (Str8 append (%format (command-flag flags "p")) " ")
                       (Str8 append "Confirm '" (first args) "'? (y/n) "))
                (fn (_) (%run-text! (first args))))))
      ((is? "split-window")
        (in-window! (fn (_ id) (unless (= id %active) (%activate! id)) (%split! (if (on? "h") (lit h) (lit v))))))
      ((is? "new-window")
        ((fn (_ r)
           (match
             ((str? r) r)
             ((if (null? (rest r)) #f (not (null? (%window-at (rest r)))))
               (Str8 append "create window failed: index " (%num (rest r)) " in use"))
             (#t ((fn (_ i) (done (unless (null? (command-flag flags "n")) (%rename! i (command-flag flags "n")))))
                  (%new-window! (rest r) (not (on? "d")))))))
         (%find-index (target) %current)))
      ((is? "kill-pane") (pane! (fn (_ id wi) (%remove! id))))
      ((is? "respawn-pane")
        (pane!
          (fn (_ id wi)
            (if (not (on? "k"))
              (Str8 append "respawn pane failed: pane " %name ":" (%num wi) "." (%num (%index-of id (List ref 8 (%window-at wi))))
                " still active")
              (done (%respawn! id (%spawn-command args) (command-flag flags "c") (%flag-values flags "e")))))))
      ((is? "respawn-window")
        (window!
          (fn (_ wi)
            (if (not (on? "k")) (Str8 append "respawn window failed: window " %name ":" (%num wi) " still active")
              (done (%respawn-window! wi (%spawn-command args) (command-flag flags "c") (%flag-values flags "e")))))))
      ((is? "switch-client") (%switch-client! flags (on? "n") (on? "p") (on? "l")))
      ((is? "kill-window")
        (window! (fn (_ i) (List for-each %remove! (layout-panes (if (= i %window) %tree (List ref 1 (%window-at i))))))))
      ((is? "kill-session")
        (session! (fn (_) (List for-each (fn (_ i) (unless (null? (%window-at i)) (%drop-window! i))) (List map first %windows)))))
      ((is? "has-session") (session! (fn (_) ())))
      ((is? "rename-session")
        (session!
          (fn (_)
            (if (not (null? (%named (first args)))) (Str8 append "duplicate session: " (first args))
              (do (set! %name (first args)) (%stash!) (%draw-status) (set! %touched #t)
                  (%hook! "session-renamed" (%session-hook)))))))
      ((is? "list-windows")
        (do (def line
              (fn (_ wi)
                (when (filter wi (List ref 2 (%window-at wi)))
                  (%said! (%expand (format (if (on? "a") %list-windows-all %list-windows-format)) wi
                            (List ref 2 (%window-at wi)) #f)))))
            (if (on? "a")
              (done (%each-session! (fn (_) (List for-each (fn (_ w) (line (first w))) %windows))))
              (session! (fn (_) (List for-each (fn (_ w) (line (first w))) %windows))))))
      ((is? "list-panes")
        (do (def lines
              (fn (_ wi template)
                (List for-each
                  (fn (_ id) (when (filter wi id) (%said! (%expand (format template) wi id #f))))
                  (List ref 8 (%window-at wi)))))
            (match
              ((on? "a")
                (done (%each-session! (fn (_) (List for-each (fn (_ w) (lines (first w) %list-panes-all)) %windows)))))
              ((on? "s") (session! (fn (_) (List for-each (fn (_ w) (lines (first w) %list-panes-session)) %windows))))
              (#t (window! (fn (_ wi) (lines wi %list-panes-format)))))))
      ((is? "send-keys")
        ((fn (_ times)
           (match
             ((null? times) "repeat count invalid")
             ((< times 1) "repeat count too small")
             (#t
               (pane!
                 (fn (_ id wi)
                   (def p (%pane id))
                   (def clock (%clock-on? p))
                   (def ss3 (vt-cursor-keys? (%pane-screen p)))
                   (def bytes
                     (fn (_ words) (List map (fn (_ b) (%cursor-mode b ss3)) (%key-words words (on? "l") (on? "H")))))
                   ; a clock takes the first key, and all of them when no
                   ; client is there to have typed one, as tmux's does
                   (unless (if clock (if (null? %client) #t (if (null? args) (on? "N") #f)) #f)
                     (do (def every (bytes args))
                         ((fn (self k now)
                            (when (< 0 k)
                              (do (List for-each (fn (_ bs) (%send-bytes! (%pane-fd p) bs)) now)
                                  (self (- k 1) every))))
                          times (if clock (bytes (%past-clock! p args (on? "l") (on? "H"))) every)))))))))
         ((fn (_ n) (if (null? n) 1 (%count n))) (command-flag flags "N"))))
      ((if (is? "show-options") #t (is? "show-window-options"))
        (if (null? args)
          (done (when (on? "g")
                  (List for-each (fn (_ s) (%said! (%option-line (first s) (on? "v"))))
                    (%sorted-options
                      (match ((if (on? "w") #t (is? "show-window-options")) (lit window)) ((on? "s") (lit server)) (#t (lit session)))))))
          ((fn (_ spec)
             (match
               ((null? spec) (if (on? "q") () (Str8 append "invalid option: " (first args))))
               ((on? "g") (done (%said! (%option-line (first spec) (on? "v")))))
               (#t ())))
           (%option-spec (first args)))))
      ((is? "list-keys")
        ((fn (_ r) (if (str? r) r (done (%print-lines! r))))
         (%list-keys (command-flag flags "T") (if (null? args) () (first args)) (on? "1") (on? "N") (on? "a") (command-flag flags "P"))))
      ((is? "list-commands")
        ((fn (_ found)
           (match
             ((not (first found)) (List ref 1 found))
             ((if (null? args) #f (not (List any? (fn (_ n) (str=? n (List ref 1 found))) (command-listed))))
               (Str8 append "command " (List ref 1 found) ": not in x-tmux"))
             (#t (done (%print-lines!
                         (List map (fn (_ n) (%command-line n (format %list-commands-format)))
                           (if (null? args) (command-listed) (list (List ref 1 found)))))))))
         (if (null? args) (list #t ()) (command-find (first args)))))
      ((is? "list-clients")
        ((fn (_ from)
           (if (str? from) from
             (done (%print-lines!
                     (List fold
                       (fn (_ acc s)
                         (if (if (null? (%record-client s)) #t (if (null? from) #f (not (obj-same? s from)))) acc
                           (do (%enter! s) (%save-window!)
                               (if (filter %window %active) (List append acc (list (%format (format %list-clients-format)))) acc))))
                       () %sessions)))))
         (if (null? (target)) () ((fn (_ r) (if (str? r) r (first r))) (%find (lit session) (target) %current)))))
      ((is? "show-messages")
        (done (%print-lines! (List map (fn (_ m) (Str8 append (%clock (first m)) ": " (rest m))) %messages))))
      ((is? "last-pane") (%last-pane!))
      ((is? "last-window") (if (null? %last) "no last window" (done (%select! (first %last)))))
      ((is? "next-window") (if (null? (%beside #f)) "no next window" (done (%step! #f ""))))
      ((is? "previous-window") (if (null? (%beside #t)) "no previous window" (done (%step! #t ""))))
      ((is? "select-window")
        (match
          ((on? "l") (if (null? %last) "no last window" (done (%select! (first %last)))))
          ((on? "n") (if (null? (%beside #f)) "no next window" (done (%step! #f ""))))
          ((on? "p") (if (null? (%beside #t)) "no previous window" (done (%step! #t ""))))
          (#t (window! %select!))))
      ((is? "select-pane")
        (match
          ((on? "l") (%last-pane!))
          ((not (null? (%direction flags))) (done (%beside! (%direction flags))))
          (#t (pane! (fn (_ id wi) (if (= wi %window) (unless (= id %active) (do (%unzoom!) (%activate! id) (%name-due! %window)))
                                     (%activate-in! wi id)))))))
      ((is? "display-message")
        ((fn (_ given delay)
           (def ms (if (null? delay) () (%signed delay)))
           (match
             ((if (on? "F") (not (null? args)) #f) "only one of -F or argument must be given")
             ((if (null? delay) #f (null? ms)) "delay invalid")
             ((if (null? ms) #f (< ms 0)) "delay too small")
             ; a target not there is the current pane, as tmux has it; from
             ; the shell, which has none, no session at all
             (#t
               ((fn (_ r)
                  (if (str? r) r
                    ((fn (_ text)
                       (match
                         ((not (on? "p")) (%show! text ms))
                         (%asked (%said! text))
                         (#t (%show-lines! (list text))))
                       ())
                     (match
                       ((on? "l") given)
                       ((null? r) (format-expand (format-time given (Date local (Sys now))) (%look () ())))
                       (#t (%expand given (List ref 1 r) (List ref 2 r) #t))))))
                ((fn (_ r) (match ((not (str? r)) r) (%asked ()) (#t (%find (lit pane) () %current))))
                 (%find (lit pane) (target) %current))))))
         (match ((not (null? args)) (first args)) ((on? "F") (command-flag flags "F")) (#t %display-template))
         ((fn (_ d) (if (eq? d #t) () d)) (command-flag flags "d"))))
      ((is? "rename-window") (window! (fn (_ wi) (%rename! wi (first args)))))
      ((is? "resize-pane")
        (if (on? "Z") (done (%zoom!))
          ((fn (_ n)
             (match
               ((null? n) "adjustment invalid")
               ((null? (%direction flags)) ())
               (#t (done (%resize! (%direction flags) n)))))
           (if (null? args) 1 (%count (first args))))))
      ((is? "swap-pane") (done (%swap! (on? "D"))))
      ((is? "break-pane") (%break-pane! (source) (target) (if (on? "n") (command-flag flags "n") ()) (not (on? "d"))))
      ((if (is? "join-pane") #t (is? "move-pane")) (%join-pane! (source) (target) (if (on? "h") (lit h) (lit v)) (not (on? "d"))))
      ((is? "swap-window") (%swap-window! (source) (target) (on? "d")))
      ((is? "move-window")
        (if (on? "r") (session! (fn (_) (%renumber!)))
          (%move-window! (source) (target) (on? "a") (on? "k") (on? "d"))))
      ((is? "link-window") (%link-window! (source) (target) (on? "a") (on? "b") (on? "k") (on? "d")))
      ((is? "unlink-window")
        (window!
          (fn (_ i)
            (match
              ((< 1 (first (%links-of (%window-id (%window-at i))))) (done (%unlink! i)))
              ((on? "k") (done (%drop-window! i)))
              (#t "window only linked to one session")))))
      ((is? "rotate-window") (done (%rotate! (on? "D"))))
      ((is? "select-layout")
        (in-window!
          (fn (_ id)
            (match
              ((on? "n") (done (%next-layout!)))
              ((on? "p") (done (%previous-layout!)))
              ((null? args) (done (%arrange! (%max 0 (List ref 9 (%window-at %window))))))
              (#t ((fn (self names k)
                     (match
                       ((null? names) (Str8 append "malformed layout header: " (first args)))
                       ((str=? (symbol->str (first names)) (first args)) (done (%arrange! k)))
                       (#t (self (rest names) (+ k 1)))))
                   layout-names 0))))))
      ((is? "next-layout") (done (%next-layout!)))
      ((is? "previous-layout") (done (%previous-layout!)))
      ((is? "display-panes") (done (when (null? %popup) (%show-numbers!))))
      ((is? "display-menu")
        ((fn (_ r) (if (str? r) r (%menu! flags args (List ref 1 r) (List ref 2 r)))) (%find (lit pane) (target) %current)))
      ((is? "display-popup")
        ((fn (_ r) (if (str? r) r (%popup! flags args (List ref 1 r) (List ref 2 r))))
         (%find (lit pane) (target) %current)))
      ((is? "copy-mode") (done (do (%copy! (if (on? "u") #t (on? "e"))) (when (on? "u") (%copy-do! (lit page-up))))))
      ((is? "paste-buffer")
        ((fn (_ name)
           (def b (if (null? name) (paste-top %paste) (paste-named %paste name)))
           (if (if (null? b) (not (null? name)) #f) (Str8 append "no buffer " name)
             (done (unless (null? b)
                     (do (def fd (%pane-fd (%pane %active)))
                         (def send! (fn (_ t) (%send! fd (str->ptr t) (str-byte-len t))))
                         (def bracket (if (on? "p") (vt-bracketed? (%pane-screen (%pane %active))) #f))
                         (when bracket (send! (%esc "[200~")))
                         (send! (%typed (paste-data b)))
                         (when bracket (send! (%esc "[201~"))))))))
         ((fn (_ n) (if (eq? n #t) () n)) (command-flag flags "b"))))
      ((is? "capture-pane")
        (pane!
          (fn (_ id wi)
            (def screen (%pane-screen (%pane id)))
            (def h (if (on? "a") (vt-alternate screen) screen))
            (def value (fn (_ letter) ((fn (_ v) (if (null? v) () (%expand v wi id #f))) (command-flag flags letter))))
            ; with -q and no alternate screen, an empty capture: a line
            ; with -p, no buffer without
            (if (if (null? h) (not (on? "q")) #f) "no alternate screen"
              ((fn (_ lines)
                 (match
                   ((not (on? "p")) (unless (null? h) (%keep! (Str8 append (Str8 join "\n" lines) "\n") #f)))
                   (%asked (List for-each %said! lines))
                   (#t (%show-lines! lines)))
                 ())
               (if (null? h) (list "") (capture-lines h (capture-range h (value "S") (value "E")) (on? "e") (on? "C") (on? "J") (on? "N"))))))))
      ((is? "pipe-pane")
        (pane!
          (fn (_ id wi)
            (match
              ((if (on? "o") (not (null? (%pipe-of id))) #f) (do (%unpipe! id) ()))
              (#t (do (%unpipe! id)
                      (if (null? args) ()
                        (%pipe! id (%expand (first args) wi id #f) (on? "I") (if (on? "O") #t (not (on? "I")))))))))))
      ((is? "send-prefix")
        (done (%send-bytes! (%pane-fd (%pane %active)) (key-bytes (%option "prefix")))))
      ((is? "detach-client") (done (%detach! (Str8 append "[detached (from session " %name ")]"))))
      (#t ()))))

; LINE kept as the latest in the history, unless it is empty or the same
; as the latest.
(def %remember!
  (fn (_ line)
    (unless (if (= (str-byte-len line) 0) #t (if (null? %history) #f (str=? line (first %history))))
      (set! %history
        ((fn (self xs k) (if (if (null? xs) #t (= k 0)) () (pair (first xs) (self (rest xs) (- k 1)))))
         (pair line %history) 100)))))

; TEXT, the cursor at AT, with its first word completed as tmux completes
; a command's name: the one name it starts, and a space; else what the
; names it starts share, or, when that adds nothing, the names offered.
; Answers (TEXT . AT).
(def %complete
  (fn (_ text at)
    (def word (Str8 sub 0 at text))
    (def names (command-matches word))
    (def shared
      (List fold
        (fn (_ acc name)
          ((fn (self k) (if (if (< k (Str8 length acc)) (str=? (Str8 sub k 1 acc) (Str8 sub k 1 name)) #f) (self (+ k 1)) (Str8 sub 0 k acc)))
           0))
        (if (null? names) "" (first names)) names))
    (def after (Str8 sub at (- (str-byte-len text) at) text))
    (match
      ((if (null? names) #t (not (null? (List find (fn (_ c) (if (str=? c " ") #t (str=? c "\t"))) (%chars word))))) (pair text at))
      ((null? (rest names)) (pair (Str8 append (first names) " " after) (+ (Str8 length (first names)) 1)))
      ((< (Str8 length word) (Str8 length shared)) (pair (Str8 append shared after) (Str8 length shared)))
      (#t (do (set! %choices (Str8 join "" (List map (fn (_ name) (Str8 append " " name)) names))) (pair text at))))))
(def %chars (fn (_ s) ((fn (self i) (if (= i (Str8 length s)) () (pair (Str8 sub i 1 s) (self (+ i 1))))) 0)))

; The key at byte I of the N at P put to the text being typed, as tmux's
; prompt takes emacs's keys: answers the byte after it.  The command
; prompt takes Up and Down through its history and Tab to complete.  An
; incremental prompt is told each change of its text, and C-s and C-r ask
; it to search on down or up, or with no text, put the pane's last
; search's text to it.
(def %edit!
  (fn (_ p i n)
    (def b (ptr-ref p i 1))
    (def label (first %prompt))
    (def text (List ref 1 %prompt))
    (def at (List ref 2 %prompt))
    (def yes (List ref 3 %prompt))
    (def command (List ref 5 %prompt))
    (def changed (List ref 6 %prompt))
    (def pane (List ref 7 %prompt))
    (def len (str-byte-len text))
    (set! %choices "")
    (def show!
      (fn (_ t a) (set! %prompt (list label t a yes #t command changed pane #f)) (%draw-status) (set! %touched #t)))
    (def put!
      (fn (_ t a) (show! t a) (unless (if (null? changed) #t (str=? t text)) (changed (Str8 append "=" t)))))
    (def stop!
      (fn (_) (set! %prompt ()) (%draw-status) (set! %touched #t) (when pane (%touch-pane! (%pane %active)))))
    (def again!
      (fn (_ prefix)
        (if (< 0 len) (changed (Str8 append prefix text))
          ((fn (_ s) (show! s (str-byte-len s)) (changed (Str8 append "=" s)))
           ((fn (_ s) (if (null? s) "" (first s))) (%pane-search (%pane %active)))))))
    (def recall!
      (fn (_ k)
        (when (if command (if (< k (List length %history)) (<= -1 k) #f) #f)
          (do (set! %back k)
              ((fn (_ t) (put! t (str-byte-len t))) (if (= k -1) "" (List ref k %history)))))))
    (def move!
      (fn (_ k)
        (match
          ((eq? k (lit cancel)) (stop!))
          ((eq? k (lit left)) (put! text (%max 0 (- at 1))))
          ((eq? k (lit right)) (put! text (%min len (+ at 1))))
          ((eq? k (lit start-of-line)) (put! text 0))
          ((eq? k (lit end-of-line)) (put! text len))
          ((eq? k (lit up)) (recall! (+ %back 1)))
          ((eq? k (lit down)) (recall! (- %back 1)))
          (#t ()))))
    (match
      ((List ref 8 %prompt)
        ((fn (_ k) (unless (null? (first k)) (do (stop!) (%answered! (fn (_) (yes (first k)))))) (rest k)) (%one-key p i n)))
      ((= b 27) ((fn (_ k) (move! (first k)) (rest k)) (copy-key p i n #f)))
      (#t (do (match
              ((= b 13) (do (stop!) (%answered! (fn (_) (yes text)))))
              ((if command (= b 9) #f) ((fn (_ c) (put! (first c) (rest c))) (%complete text at)))
              ((if (null? changed) #f (= b 19)) (again! "+"))
              ((if (null? changed) #f (= b 18)) (again! "-"))
              ((if (= b 3) #t (= b 7)) (stop!))
              ((= b 1) (move! (lit start-of-line)))
              ((= b 5) (move! (lit end-of-line)))
              ((= b 2) (move! (lit left)))
              ((= b 6) (move! (lit right)))
              ((= b 21) (put! "" 0))
              ((= b 11) (put! (Str8 sub 0 at text) at))
              ((if (= b 127) #t (= b 8))
                (when (< 0 at) (put! (Str8 append (Str8 sub 0 (- at 1) text) (Str8 sub at (- len at) text)) (- at 1))))
              ((< 31 b) (put! (Str8 append (Str8 sub 0 at text) (%byte b) (Str8 sub at (- len at) text)) (+ at 1)))
              (#t ()))
              (+ i 1))))))

; The key at byte I of the N at P as a one-key prompt takes it, tmux's
; -1: (TEXT . NEXT), TEXT the character, or nil for a key that is not one,
; a sequence or a stray byte, and NEXT the byte after it.  Escape alone is
; its own byte.
(def %one-key
  (fn (_ p i n)
    (def b (ptr-ref p i 1))
    (def bytes (fn (self j k acc) (if (int= k 0) acc (self (+ j 1) (- k 1) (Str8 append acc (%byte (ptr-ref p j 1)))))))
    (def wide (match ((< b 128) 1) ((< b 192) 0) ((< b 224) 2) ((< b 240) 3) (#t 4)))
    (match
      ((if (= b 27) (< (+ i 1) n) #f) (pair () (rest (copy-key p i n #f))))
      ((= wide 0) (pair () (+ i 1)))
      ((< n (+ i wide)) (pair () n))
      (#t (pair (bytes i wide "") (+ i wide))))))

; --- drawing ------------------------------------------------------------

(def %goto (fn (_ row col) (%esc (Str8 append "[" (%num (+ row 1)) ";" (%num (+ col 1)) "H"))))

; The whole terminal drawn again: every window's layout fitted to the
; terminal and its panes placed, the terminal cleared, the shown window's
; screens and borders, the status line.
(def %redraw!
  (fn (_)
    (%save-window!)
    (set! %windows
      (List map (fn (_ w) (%laid w (layout-fit (List ref 1 w) %cols (%pane-rows)) (List ref 2 w))) %windows))
    (set! %tree (List ref 1 (%window-at %window)))
    (List for-each %place! %windows)
    (%menus-fit!)
    (unless (null? %popup) (%popup-fit! %popup))
    (%repaint!)))

; The client's screen cleared and the shown window's borders and the
; status line drawn on it, its panes and its popup to be rendered.
(def %repaint!
  (fn (_)
    (%out (%esc "[0m"))
    (%out (%esc "[2J"))
    (unless (%zoomed?) (List for-each %draw-border (layout-borders %tree 0 0)))
    (%draw-status)
    (set! %touched #t)))

; A border: a column of U+2502 or a row of U+2500.
(def %vbar (fn (_) (Str8 append (%byte 226) (%byte 148) (%byte 130))))
(def %hbar (fn (_) (Str8 append (%byte 226) (%byte 148) (%byte 128))))
(def %byte (fn (_ b) ((fn (_ s) (ptr-set! (str->ptr s) 0 b 1) s) (str-make 1))))
(def %draw-border
  (fn (_ b)
    (if (eq? (first b) (lit v))
      ((fn (self i)
         (when (< i (List ref 3 b))
           (do (%out (Str8 append (%goto (+ (List ref 1 b) i) (List ref 2 b)) (%vbar))) (self (+ i 1)))))
       0)
      (%out (Str8 append (%goto (List ref 1 b) (List ref 2 b))
              ((fn (self i acc) (if (= i 0) acc (self (- i 1) (Str8 append acc (%hbar))))) (List ref 3 b) ""))))))

; The status line, tmux's: a question or a message in message-style, or
; status-left, the windows and status-right as their options draw them.
; A question's text scrolls so its cursor shows, the names Tab offers
; underlined after it.  With status off a question or a message shows
; over the panes' bottom row, which is drawn again once it goes.  A
; question asked in a pane shows on its bottom row instead.
(def %overlaid #f)
(def %draw-status
  (fn (_)
    (def say (%sgr (%option-style "message-style" %plain)))
    (def bottom (fn (_ s) (%out (Str8 append (%goto (- %rows 1) 0) s (%esc "[0m")))))
    (match
      ((if (null? %prompt) #f (not (%in-pane?)))
        (do (def asked (%question %cols))
            (def room (%max 0 (- %cols (Str8 length asked))))
            (def choices (Str8 sub 0 (%min room (Str8 length %choices)) %choices))
            (set! %overlaid (not (%status?)))
            (bottom (Str8 append (%esc (Str8 append "[" say "m")) asked (%esc "[4m") choices (%esc "[24m")
                      (Str8 pad-right (- room (Str8 length choices)) #\space "")))))
      ((not (null? %message))
        (do (set! %overlaid (not (%status?)))
            (bottom (Str8 append (%esc (Str8 append "[" say "m")) (%fit %message)))))
      ((%status?) (do (set! %drawing #t) ((fn (_ cells) (set! %drawing #f) (bottom (%emit cells))) (%status-cells))))
      (%overlaid (do (set! %overlaid #f) (List for-each (fn (_ id) (%touch-pane! (%pane id))) (%shown)))))))

; The question as it shows on WIDTH columns: its label, and its text from
; where it scrolls to.
(def %question
  (fn (_ width)
    (def label ((fn (_ l) (Str8 sub 0 (%min width (Str8 length l)) l)) (first %prompt)))
    (def text (List ref 1 %prompt))
    (def from (%scrolled width))
    (Str8 append label (Str8 sub from (%min (- (str-byte-len text) from) (%max 0 (- width (Str8 length label)))) text))))

; Whether the status line shows, and the rows the panes have.
(def %status? (fn (_) (str=? (%option "status") "on")))
(def %pane-rows (fn (_) (if (%status?) (- %rows 1) %rows)))

; Pane P's screen, or its mode's, to be drawn whole.
(def %touch-pane!
  (fn (_ p)
    (match
      ((%clock-on? p) (vt-touch! (vt-origin! (first (%pane-clock p)) (first (%pane-rect p)) (List ref 1 (%pane-rect p)))))
      ((not (null? (%pane-choose p))) (%choose-touch! p))
      ((null? (%pane-copy p)) (vt-touch! (%pane-screen p)))
      (#t (copy-touch! (%pane-copy p))))))

; TEXT cut or padded to the terminal's width.
(def %fit
  (fn (_ text)
    (if (< %cols (Str8 length text)) (Str8 sub 0 %cols text) (Str8 pad-right %cols #\space text))))

; --- the status line's parts ------------------------------------------------

; A part of the status line is a list of cells, each (SGR . CHARACTER).
; TEXT's characters in STATE's style, each #[STYLE] in it laid over the
; style, its default BASE.
(def %cells
  (fn (_ text state base)
    (def n (str-byte-len text))
    (def at (fn (_ i) (if (< i n) (ptr-ref (str->ptr text) i 1) 0)))
    (def close (fn (self i) (match ((<= n i) -1) ((= (at i) 93) i) (#t (self (+ i 1))))))
    ((fn (self i st acc)
       (match
         ((<= n i) (List reverse acc))
         ((if (= (at i) 35) (= (at (+ i 1)) 91) #f)
           ((fn (_ j)
              (if (< j 0) (List reverse acc)
                (self (+ j 1) ((fn (_ s) (if (null? s) st s)) (%style-on st (Str8 sub (+ i 2) (- j (+ i 2)) text) base)) acc)))
            (close (+ i 2))))
         (#t
           ((fn (_ k) (self (+ i k) st (pair (pair (%sgr st) (Str8 sub i k text)) acc)))
            ((fn (_ b) (%min (- n i) (match ((< b 192) 1) ((< b 224) 2) ((< b 240) 3) (#t 4)))) (at i))))))
     0 state ())))
(def %blank (fn (_ k sgr) (if (< k 1) () (pair (pair sgr " ") (%blank (- k 1) sgr)))))
(def %take (fn (_ cells k) (if (if (null? cells) #t (< k 1)) () (pair (first cells) (%take (rest cells) (- k 1))))))
(def %drop (fn (_ cells k) (if (if (null? cells) #t (< k 1)) cells (%drop (rest cells) (- k 1)))))

; CELLS as the terminal draws them, each run's SGR before it.
(def %emit
  (fn (_ cells)
    ((fn (self cs sgr acc)
       (if (null? cs) (Str8 join "" (List reverse acc))
         (self (rest cs) (first (first cs))
           (pair (rest (first cs))
             (if (str=? (first (first cs)) sgr) acc (pair (%esc (Str8 append "[" (first (first cs)) "m")) acc))))))
     cells "" ())))
; TEXT's cells as %cells reads them, in three parts by the #[align=] each
; follows, left until one says: (LEFT CENTRE RIGHT).
(def %spread
  (fn (_ text state base)
    (def n (str-byte-len text))
    (def at (fn (_ i) (if (< i n) (ptr-ref (str->ptr text) i 1) 0)))
    (def close (fn (self i) (match ((<= n i) -1) ((= (at i) 93) i) (#t (self (+ i 1))))))
    (def side
      (fn (_ style)
        ((fn (_ p)
           (match
             ((null? p) ())
             ((if (str=? p "align=centre") #t (str=? p "align=absolute-centre")) "centre")
             ((str=? p "align=right") "right")
             (#t "left")))
         (List find (fn (_ p) (%prefix? "align=" p)) (List flat-map (fn (_ w) (Str8 split " " w)) (Str8 split "," style))))))
    ; each align's side and the cells before it, (CELLS . SIDE)
    (def marks
      ((fn (self i)
         (match
           ((<= n i) ())
           ((if (= (at i) 35) (= (at (+ i 1)) 91) #f)
             ((fn (_ j)
                (if (< j 0) ()
                  ((fn (_ s)
                     (if (null? s) (self (+ j 1))
                       (pair (pair (List length (%cells (Str8 sub 0 i text) state base)) s) (self (+ j 1)))))
                   (side (Str8 sub (+ i 2) (- j (+ i 2)) text)))))
              (close (+ i 2))))
           (#t (self (+ i 1)))))
       0))
    (def cells (%cells text state base))
    (def part
      (fn (_ want)
        ((fn (self cs k s ms)
           (def many (if (null? ms) (List length cs) (- (first (first ms)) k)))
           (List append (if (str=? s want) (%take cs many) ())
             (if (null? ms) () (self (%drop cs many) (first (first ms)) (rest (first ms)) (rest ms)))))
         cells 0 "left" marks)))
    (list (part "left") (part "centre") (part "right"))))
; %spread's PARTS laid on WIDTH columns of the cell FILL as tmux's
; format_draw lays them, the centre halfway between the others; without
; room for all, the centre is cut first, then the right, then the left.
(def %lay
  (fn (_ parts width fill)
    (def l (List length (first parts)))
    (def c (List length (List ref 1 parts)))
    (def r (List length (List ref 2 parts)))
    (def over (%max 0 (- (+ l c r) width)))
    (def c-shown (%max 0 (- c over)))
    (def over-r (- over (- c c-shown)))
    (def r-shown (%max 0 (- r over-r)))
    (def l-shown (- l (- over-r (- r r-shown))))
    (def r-at (- width r-shown))
    (def c-at (- (+ l-shown (int/ (- r-at l-shown) 2)) (int/ c-shown 2)))
    (List append (%take (first parts) l-shown) (List repeat (- c-at l-shown) fill)
      (%take (%drop (List ref 1 parts) (int/ (- c c-shown) 2)) c-shown)
      (List repeat (- r-at (+ c-at c-shown)) fill)
      (%drop (List ref 2 parts) (- r r-shown)))))
; A box's top row on COLS columns, its glyphs G as %popup-glyphs gives
; them, TITLE from its third column, in style STATE.
(def %box-top
  (fn (_ g title state cols)
    (def bar (pair (%sgr state) (List ref 1 g)))
    (List append (list (pair (%sgr state) (first g)))
      (%take (pair bar (List append (%lay (%spread title state state) (%max 0 (- cols 4)) bar) (list bar))) (- cols 2))
      (list (pair (%sgr state) (List ref 2 g))))))

; What a format's names are for window W and pane ID: the session's, the
; window's, the pane's, the client's and the machine's, and an option's
; value by its name.  With W nil, there is no session: only the
; machine's and the options'.
(def %host "") (def %host-short "")
(def %look
  (fn (_ w id)
    (def p (if (null? w) () (%pane id)))
    (def rect (if (null? w) () (%pane-rect p)))
    (def last? (if (if (null? w) #t (null? %last)) #f (= (first w) (first %last))))
    (def server? (fn (_ name) (List any? (fn (_ n) (str=? n name)) (list "host" "host_short" "pid"))))
    (def yes (fn (_ b) (if b "1" "0")))
    (def flags
      (fn (_)
        (Str8 append (match ((= (first w) %window) "*") (last? "-") (#t "")) (if (List ref 7 w) "Z" ""))))
    (def option
      (fn (_ name)
        ((fn (_ spec)
           (match
             ((null? spec) ())
             ((eq? (List ref 1 spec) (lit number)) (%num (%option name)))
             ((eq? (List ref 1 spec) (lit key)) ())
             (#t (%option (first spec)))))
         (%option-spec name))))
    (fn (_ name)
      (match
        ((if (< 0 (str-byte-len name)) (= (ptr-ref (str->ptr name) 0 1) 40) #f) (%format-job (str-byte-sub name 1 (- (str-byte-len name) 1))))
        ((if (str=? name "hook") #t (%prefix? "hook_" name))
          (if (null? %hook-formats) () ((fn (_ f) (if (null? f) () (rest f))) (List find (fn (_ f) (str=? (first f) name)) (first %hook-formats)))))
        ((if (null? w) (not (server? name)) #f) (option name))
        ((str=? name "session_name") %name)
        ((str=? name "session_windows") (%num (List length %windows)))
        ((str=? name "session_attached") (yes (not (null? %client))))
        ((str=? name "session_created") (%num %created))
        ((str=? name "session_id") (Str8 append "$" (%num %sid)))
        ((str=? name "window_id") (Str8 append "@" (%num (List ref 10 w))))
        ((str=? name "window_raw_flags") (flags))
        ((str=? name "window_layout") (%layout-json w (List ref 1 w)))
        ((str=? name "window_visible_layout")
          (%layout-json w (if (List ref 7 w) (layout-new (List ref 2 w) %cols (%pane-rows)) (List ref 1 w))))
        ((str=? name "history_size") (%num (vt-history (%pane-screen p))))
        ((str=? name "top_line_time") (if (null? (%pane-copy p)) () (%num (copy-top-time (%pane-copy p)))))
        ((str=? name "history_limit") (%num (%option "history-limit")))
        ((str=? name "pane_dead") "0")
        ((str=? name "pane_pipe") (yes (not (null? (%pipe-of id)))))
        ((str=? name "window_index") (%num (first w)))
        ((str=? name "window_name") (List ref 3 w))
        ((str=? name "window_flags") (flags))
        ((str=? name "window_active") (yes (= (first w) %window)))
        ((str=? name "window_linked") (yes (< 1 (first (%links-of (%window-id w))))))
        ((str=? name "window_linked_sessions") (%num (rest (%links-of (%window-id w)))))
        ((str=? name "window_linked_sessions_list")
          ((fn (_ id)
             (%stash!)
             ; a session's name once for each link it has, as tmux lists them
             (Str8 join ","
               (List fold
                 (fn (_ acc s)
                   (List append acc (List map (fn (_ l) (%record-name s)) (List filter (fn (_ l) (= (rest l) id)) (List ref 11 (first s))))))
                 () %sessions)))
           (%window-id w)))
        ((str=? name "window_last_flag") (yes last?))
        ((str=? name "window_zoomed_flag") (yes (List ref 7 w)))
        ((str=? name "window_panes") (%num (List length (layout-panes (List ref 1 w)))))
        ((str=? name "window_width") (%num %cols))
        ((str=? name "window_height") (%num (%pane-rows)))
        ((str=? name "window_bigger") "0")
        ((str=? name "window_offset_x") "0")
        ((str=? name "window_offset_y") "0")
        ((str=? name "pane_id") (Str8 append "%" (%num id)))
        ((str=? name "pane_index") (%num (%index-of id (List ref 8 w))))
        ((str=? name "pane_title") %host)
        ((str=? name "pane_current_command") ((fn (_ c) (if (null? c) "" c)) (%program (%pane-fd p))))
        ((str=? name "pane_pid") (%num (%pane-pid p)))
        ((str=? name "pane_width") (%num (List ref 3 rect)))
        ((str=? name "pane_height") (%num (List ref 2 rect)))
        ; the pane's own cursor, whatever mode is over it: at the right
        ; margin with a wrap due, the pane's width
        ((str=? name "cursor_x") (%num (rest (vt-cursor (%pane-screen p)))))
        ((str=? name "cursor_y") (%num (first (vt-cursor (%pane-screen p)))))
        ((str=? name "pane_active") (yes (= id (List ref 2 w))))
        ; tmux's window_pane_printable_flags: * the active pane, - the one
        ; before it, Z a zoomed one
        ((str=? name "pane_flags")
          (Str8 append (if (= id (List ref 2 w)) "*" "")
            (if (= id ((fn (_ x) (if (null? x) -1 x))
                       (List find (fn (_ x) (if (= x (List ref 2 w)) #f (%holds? (List ref 1 w) x))) %recent)))
              "-" "")
            (if (if (List ref 7 w) (= id (List ref 2 w)) #f) "Z" "")))
        ; what #{C:} searches, the pane's own lines whatever mode is over them
        ((str=? name "C:") ((fn (_ h) (Str8 join "\n" (capture-lines h (capture-range h () ()) #f #f #f #f))) (%pane-screen p)))
        ((str=? name "pane_in_mode") (%num (List length (%modes p))))
        ((str=? name "pane_mode") (if (%in-mode? p) (first (%modes p)) ""))
        ((str=? name "client_width") (%num %cols))
        ((str=? name "client_height") (%num %rows))
        ((str=? name "client_prefix") (yes (if %prefix (str=? %prefix "prefix") #f)))
        ((str=? name "client_name") (%client-field 0))
        ((str=? name "client_pid") (%client-field 1))
        ((str=? name "client_tty") (%client-field 2))
        ((str=? name "client_termname") (%client-field 3))
        ((str=? name "client_utf8") (if (null? %client) "" (yes (%client-field 4))))
        ((str=? name "client_session") (if (null? %client) "" %name))
        ((str=? name "client_flags") (if (null? %client) "" (Str8 append "attached,focused" (if (%client-field 4) ",UTF-8" ""))))
        ((str=? name "client_readonly") (if (null? %client) "" "0"))
        ((str=? name "client_control_mode") (if (null? %client) "" "0"))
        ((str=? name "client_key_table") (if (null? %client) "" (if %prefix %prefix "root")))
        ((str=? name "host") %host)
        ((str=? name "host_short") %host-short)
        ((str=? name "pid") (%num (Sys getpid)))
        (#t (option name))))))

; TEXT expanded for window WI and pane ID of the session entered, the time
; written in it first when TIME, as tmux writes it.
(def %expand
  (fn (_ text wi id time)
    (format-expand (if time (format-time text (Date local (Sys now))) text) (%look (%window-at wi) id))))
(def %format (fn (_ text) (%expand text %window %active #f)))

; The status line's cells: status-left, the windows, status-right, laid
; out as tmux lays them for status-justify, the windows cut about the
; shown one, < and > where they are cut, when there is no room for all;
; and with them %status-places' columns, (CELLS . PLACES).
(def %status-laid
  (fn (_)
    (%save-window!)
    (def base (%option-style "status-style" %plain))
    (def sgr (%sgr base))
    (def now (Date local (Sys now)))
    (def expand (fn (_ name w) (format-expand (format-time (%option name) now) (%look w (List ref 2 w)))))
    (def side
      (fn (_ name)
        ((fn (_ st) (%take (%cells (expand name (%window-at %window)) st st) (%option (Str8 append name "-length"))))
         (%option-style (Str8 append name "-style") base))))
    (def style-of
      (fn (_ w)
        (def current (%style-on base (%option "window-status-current-style") base))
        (match
          ((= (first w) %window)
            (if (if (null? current) #t (str=? (%option "window-status-current-style") "default"))
              (%option-style "window-status-style" base) current))
          ((if (null? %last) #f (= (first w) (first %last)))
            (%option-style "window-status-last-style" (%option-style "window-status-style" base)))
          (#t (%option-style "window-status-style" base)))))
    (def entry
      (fn (_ w)
        ((fn (_ st)
           (%cells (expand (if (= (first w) %window) "window-status-current-format" "window-status-format") w) st st))
         (style-of w))))
    (def separator (%cells (%option "window-status-separator") base base))
    ; the windows' cells, and where each one's start and end, (INDEX
    ; START . END)
    (def laid
      ((fn (self ws acc places)
         (if (null? ws) (pair acc places)
           ((fn (_ cells)
              (def start (List length acc))
              (def with (List append acc cells (if (null? (rest ws)) () separator)))
              (self (rest ws) with
                (pair (pair (first (first ws)) (pair start (+ start (List length cells)))) places)))
            (entry (first ws)))))
       %windows () ()))
    (def left (side "status-left"))
    (def right (side "status-right"))
    (def cells (first laid))
    (def total (List length cells))
    ; the list cut first, then the right, then the left
    (def wl (%max 0 (%min total (- %cols (+ (List length left) (List length right))))))
    (def right-cut (%take right (%max 0 (- %cols (List length left)))))
    (def left-cut (%take left %cols))
    (def lw (List length left-cut))
    (def rw (List length right-cut))
    ; those shown, and the columns of the list they are: (CELLS SHIFT FROM
    ; TO), SHIFT 1 after a <
    (def shown
      (if (<= total wl) (list cells 0 0 total)
        ((fn (_ centre)
           (def from (%max 0 (%min (- centre (/ wl 2)) (- total wl))))
           (def l? (if (< 0 from) (< 1 wl) #f))
           (def from2 (if l? (+ from 1) from))
           (def w2 (if l? (- wl 1) wl))
           (def r? (if (< (+ from2 w2) total) (< 1 w2) #f))
           (def w3 (if r? (- w2 1) w2))
           (list (List append (if l? (list (pair sgr "<")) ()) (%take (%drop cells from2) w3) (if r? (list (pair sgr ">")) ()))
             (if l? 1 0) from2 (+ from2 w3)))
         ((fn (_ f) (if (null? f) 0 (+ (first (rest f)) (/ (- (rest (rest f)) (first (rest f))) 2)))) (%by-id %window (rest laid))))))
    (def justify (%option "status-justify"))
    (def space (- %cols (+ lw rw wl)))
    (def at
      (match
        ((str=? justify "right") (+ lw space))
        ((str=? justify "centre") (+ lw (/ space 2)))
        ((str=? justify "absolute-centre") (%max lw (%min (+ lw space) (/ (- %cols wl) 2))))
        (#t lw)))
    (pair
      (List append left-cut (%blank (- at lw) sgr) (first shown) (%blank (- (+ lw space) at) sgr) right-cut)
      ((fn (_ shift from to)
         (List fold
           (fn (_ acc p)
             (if (if (< from (rest (rest p))) (< (first (rest p)) to) #f)
               (pair (pair (first p) (+ at (+ shift (- (%max from (first (rest p))) from)))) acc)
               acc))
           () (rest laid)))
       (List ref 1 shown) (List ref 2 shown) (List ref 3 shown)))))
(def %status-cells (fn (_) (first (%status-laid))))
; The windows the status line shows, (INDEX . COLUMN) where each starts.
(def %status-places
  (fn (_)
    (if (not (%status?)) ()
      (do (set! %drawing #t)
          ((fn (_ laid) (set! %drawing #f) (rest laid)) (%status-laid))))))

; Each changed row of the shown window's panes, a pane in copy mode its
; copy's with the position over its top right, the panes' numbers over
; them while they show, then the cursor where the active pane has it, or
; after the question on the status line.  The cursor is shown unless the
; active pane's program hid it, outside copy mode and the prompt, or the
; pane is in buffer mode, which hides it as tmux's does.
(def %render!
  (fn (_)
    (%out (%esc "[?25l"))
    (List for-each
      (fn (_ id)
        (%choose-fresh! (%pane id))
        (%clock-fresh! (%pane id))
        (def p (%pane id))
        (def m (%pane-choose p))
        (def c (if (if (null? m) (not (%clock-on? p)) #f) (%pane-copy p) ()))
        (def h (match ((%clock-on? p) (first (%pane-clock p))) ((not (null? m)) (tree-screen (first m))) ((null? c) (%pane-screen p)) (#t (copy-view c))))
        (def n (vt-render! h))
        (%out-bytes (vt-out h) n)
        (when (if (null? c) #f (< 0 n)) (do (%draw-matches p c) (%draw-selection p c) (%draw-position p c))))
      (%shown))
    (when (< 0 %numbers) (%draw-numbers))
    (def menu (%menu-shown))
    (unless (null? menu) (%draw-menu! menu))
    (match
      ((not (null? %popup)) (do (%draw-popup! %popup) (%out (%popup-cursor %popup))))
      ((null? menu) (%render-cursor!))
      (#t ()))))

; The terminal's cursor where the active pane's, its mode's or the
; question's is, shown unless that is hidden.
(def %render-cursor!
  (fn (_)
    (def p (%pane %active))
    (def c
      (match
        ((%clock-on? p) (vt-cursor (first (%pane-clock p))))
        ((not (null? (%pane-choose p))) (vt-cursor (tree-screen (first (%pane-choose p)))))
        ((null? (%pane-copy p)) (vt-cursor (%pane-screen p)))
        (#t (copy-cursor (%pane-copy p)))))
    (def rect (%pane-rect p))
    (def bottom (+ (first rect) (- (List ref 2 rect) 1)))
    (when (%in-pane?)
      (do (def asked (%question (List ref 3 rect)))
          (%out (Str8 append (%goto bottom (List ref 1 rect))
                  (%esc (Str8 append "[" (%sgr (%option-style "message-style" %plain)) "m")) asked (%esc "[0m")
                  (Str8 pad-right (%max 0 (- (List ref 3 rect) (Str8 length asked))) #\space "")))))
    (%out (Str8 append (%esc "[0m")
            (match
              ((null? %prompt)
                (%goto (+ (first rect) (first c)) (+ (List ref 1 rect) (%min (rest c) (- (List ref 3 rect) 1)))))
              ((%in-pane?)
                (%goto bottom
                  (+ (List ref 1 rect)
                     (%min (+ (str-byte-len (first %prompt)) (- (List ref 2 %prompt) (%scrolled (List ref 3 rect))))
                       (- (List ref 3 rect) 1)))))
              (#t (%goto (- %rows 1) (%min (+ (str-byte-len (first %prompt)) (- (List ref 2 %prompt) (%scrolled %cols))) (- %cols 1)))))
            (if (if (null? %prompt)
                  (match
                    ((%clock-on? p) #t)
                    ((not (null? (%pane-choose p))) #t)
                    ((null? (%pane-copy p)) (not (vt-cursor-shown? (%pane-screen p))))
                    (#t #f))
                  #f)
              ""
              (%esc "[?25h"))))))

; A copy mode's position, black on yellow at the right of its pane's top
; row, after the time its top row was kept, as tmux's
; copy-mode-position-format writes it.
(def %draw-position
  (fn (_ p c)
    (def rect (%pane-rect p))
    (def t (copy-top-time c))
    (def text
      (Str8 append (if (< 0 t) (Str8 append (format-expand "#{t/p:top_line_time}" (fn (_ name) (%num t))) " ") "")
        (copy-position c)))
    (%out (Str8 append (%goto (first rect) (+ (List ref 1 rect) (%max 0 (- (List ref 3 rect) (Str8 length text)))))
            (%esc "[0;30;43m") text (%esc "[0m")))))
; A copy mode's matches, black on cyan, the one the cursor is on black on
; magenta, tmux's copy-mode-match-style and copy-mode-current-match-style.
(def %draw-matches
  (fn (_ p c)
    (def rect (%pane-rect p))
    (List for-each
      (fn (_ m)
        (%out (Str8 append (%goto (+ (first rect) (first m)) (+ (List ref 1 rect) (List ref 1 m)))
                (%esc (if (List ref 3 m) "[0;30;45m" "[0;30;46m")) (List ref 2 m) (%esc "[0m"))))
      (copy-matches c))))
; A copy mode's selection, black on yellow, tmux's mode-style.
(def %draw-selection
  (fn (_ p c)
    (def rect (%pane-rect p))
    (List for-each
      (fn (_ m)
        (%out (Str8 append (%goto (+ (first rect) (first m)) (+ (List ref 1 rect) (List ref 1 m)))
                (%esc "[0;30;43m") (List ref 2 m) (%esc "[0m"))))
      (copy-marks c))))

; --- keys ---------------------------------------------------------------

; Whether copy mode reads vi's keys, mode-keys.
(def %vi #f)

; The key at byte I of the N at P run as TABLE binds it, after the prefix,
; after switch-client -T or while a binding repeats, or as root binds it
; when TABLE does not, as tmux tries root next; answers the byte after it.
; A key bound with -r lets another so bound run without the prefix for
; repeat-time after it.
(def %command!
  (fn (_ p i n table)
    (set! %touched #t)
    (set! %repeat 0)
    (def k (key-read p i n))
    ((fn (_ b)
       (unless (null? b)
         (do (when (List ref 1 b) (set! %repeat (+ (%micros) (* 1000 (%option "repeat-time")))))
             (%run-key! (first k) (List ref 2 b)))))
     ((fn (_ b) (if (null? b) (%bound "root" (first k)) b)) (%bound table (first k))))
    (rest k)))

; Pane ID's number in the shown window, tmux's pane index: its place in
; the window's pane order, from 0.
(def %number (fn (_ id) (%index-of id (%order))))
; The place of ID in ORDER, from 0.
(def %index-of
  (fn (_ id order)
    ((fn (self xs i) (if (= (first xs) id) i (self (rest xs) (+ i 1)))) order 0)))

; The active pane into copy mode, EXIT as tmux/copy's copy-enter, unless
; it is in it, the pane's last search to search again.
(def %copy!
  (fn (_ exit)
    (%clock-under! %active)
    (def p (%pane %active))
    (when (null? (%pane-copy p))
      (do (%set-pane! (%with-copy p (copy-recall (copy-enter (%pane-screen p) exit %vi) (%pane-search p))))
          (%name-due! %window)))))
; The prompt a jump's command CMD asks with, tmux's, or nil for another
; command.
(def %jump-label
  (fn (_ cmd)
    ((fn (_ e) (if (null? e) () (rest e)))
     (List find (fn (_ e) (eq? (first e) cmd))
       (list (pair (lit jump-forward) "(jump forward) ") (pair (lit jump-backward) "(jump backward) ")
             (pair (lit jump-to-forward) "(jump to forward) ") (pair (lit jump-to-backward) "(jump to backward) "))))))
; The active pane's copy mode after CMD: what CMD copies kept, out of the
; mode, its screen drawn whole, when CMD ends it, and the view drawn whole
; while there is a selection or there are matches to draw over it, or
; there were.  A search's commands ask for its text in the pane, vi's
; when Enter takes it, emacs's at each change; a jump's for one key.
(def %copy-do!
  (fn (_ cmd)
    (match
      ((eq? cmd (lit prompt-down))
        (%ask-in-pane! "(search down) " (fn (_ text) (%searched! (fn (_ c) (copy-search c text #t #t)))) () #f))
      ((eq? cmd (lit prompt-up))
        (%ask-in-pane! "(search up) " (fn (_ text) (%searched! (fn (_ c) (copy-search c text #f #t)))) () #f))
      ((eq? cmd (lit incremental-down))
        (%ask-in-pane! "(search down) " (fn (_ text) ())
          (fn (_ arg) (%searched! (fn (_ c) (copy-incremental c arg #f)))) #f))
      ((eq? cmd (lit incremental-up))
        (%ask-in-pane! "(search up) " (fn (_ text) ())
          (fn (_ arg) (%searched! (fn (_ c) (copy-incremental c arg #t)))) #f))
      ((not (null? (%jump-label cmd)))
        (%ask-in-pane! (%jump-label cmd) (fn (_ ch) (%copy-with! (fn (_ c) (copy-jump c cmd ch)))) () #t))
      (#t (do (def was (%pane-copy (%pane %active)))
              ((fn (_ text) (unless (if (null? text) #t (= (str-byte-len text) 0)) (%keep! text (eq? cmd (lit append)))))
               (copy-text was cmd))
              (if (List find (fn (_ x) (eq? x cmd)) (lit (search-again search-reverse search-word-down search-word-up)))
                (%searched! (fn (_ c) (copy-do c cmd)))
                (%copy-with! (fn (_ c) (copy-do c cmd)))))))))
; The active pane's copy mode after F, a search, and the heap collected:
; a search reads every line, and leaves much behind.
(def %searched! (fn (_ f) (%copy-with! f) (Heap collect)))
; The active pane's copy mode after F, as %copy-do! draws it.
(def %copy-with!
  (fn (_ f)
    (def p (%pane %active))
    (set! %touched #t)
    (def was (%pane-copy p))
    (unless (null? was)
      (do (def c (f was))
          (%set-pane! (%with-copy p c))
          (if (null? c)
            (do (%touch-pane! (%pane (%pane-id p))) (%name-due! %window))
            (when (if (copy-selecting? was) #t (if (copy-selecting? c) #t (if (copy-marked? was) #t (copy-marked? c))))
              (copy-touch! c)))))))

; --- paste buffers ------------------------------------------------------

(def %paste paste-empty)   ; the paste buffers, tmux/paste's store
(def %paste-gen 0)         ; how many times the store has changed
(def %buffer-limit 50)

; TEXT kept as the newest buffer, or, APPEND, added to the end of the
; newest automatic one, which tmux then sets again by its name.
(def %keep!
  (fn (_ text append)
    (def top (paste-top %paste))
    (%paste-set!
      (if (if append (not (null? top)) #f)
        (first (paste-set %paste (Str8 append (paste-data top) text) (paste-name top) %buffer-limit (Sys now)))
        (paste-add %paste text %buffer-limit (Sys now))))))

; The store made STORE: a buffer mode built before is built again before
; it is next drawn or given a key, in whichever session it is.
(def %paste-set!
  (fn (_ store)
    (set! %paste store)
    (set! %paste-gen (+ %paste-gen 1))))

; Buffer B's value for a format NAME, or LOOK's.
(def %buffer-look
  (fn (_ b look)
    (fn (_ name)
      (match
        ((str=? name "buffer_name") (paste-name b))
        ((str=? name "buffer_size") (%num (paste-size b)))
        ((str=? name "buffer_sample") (paste-sample b))
        ((str=? name "buffer_full") (paste-data b))
        ((str=? name "buffer_created") (%num (paste-created b)))
        ((str=? name "buffer_mode_format") %choose-format)
        (#t (look name))))))
; FORMAT expanded for buffer B, in the active pane when there is a
; session.
(def %buffer-expand
  (fn (_ format b)
    (format-expand format
      (%buffer-look b (if (null? %current) (fn (_ name) ()) (%look (%window-at %window) %active))))))

; list-buffers' line, tmux's.
(def %list-buffers-format "#{buffer_name}: #{buffer_size} bytes: \"#{buffer_sample}\"")
; A sort order by tmux's name, or nil.
(def %sort-order
  (fn (_ s)
    ((fn (_ e) (if (null? e) () (rest e)))
     (List find (fn (_ e) (str=? (first e) (Str8 downcase s)))
       (list (pair "creation" (lit creation)) (pair "name" (lit name)) (pair "title" (lit name))
             (pair "size" (lit size)))))))

; --- buffer mode ----------------------------------------------------------

; A buffer mode, or choose-tree's tree mode, is (TREE ZOOMED COMMAND GEN
; KIND): ZOOMED whether choosing zoomed the window, to put it back as the
; mode ends, COMMAND what Enter runs, %% the buffer's name or the item's
; target, GEN the store's %paste-gen it was built at, KIND buffer or tree.
(def %choose-format "#{t/p:buffer_created}: #{buffer_sample}")
(def %choose-command "paste-buffer -p -b '%%'")
(def %choose-with (fn (_ m t) (list t (List ref 1 m) (List ref 2 m) %paste-gen (List ref 4 m))))

; choose-buffer, tmux's: the active pane into buffer mode, unless there
; are no buffers.  The list is sorted by ORDER, REVERSED, and shows the
; buffers FILTER is true for (all of them when it is true for none), each
; name followed by FORMAT, with a preview unless OFF; ZOOM zooms the
; window for it.
(def %choose!
  (fn (_ order reversed off zoom filter format command)
    (unless (null? (paste-buffers %paste))
      (do (def build
            (fn (_ order reversed filter)
              (List map (fn (_ b) (list (paste-name b) (paste-name b) (%buffer-expand format b)))
                (List filter (fn (_ b) (if (null? filter) #t (format-true? (%buffer-expand filter b))))
                  (paste-sorted %paste order reversed)))))
          (def show
            (fn (_ name cols rows)
              ((fn (_ b) (if (null? b) () (List map paste-shown (Str8 split "\n" (paste-data b)))))
               (paste-named %paste name))))
          (def zoomed (if zoom (if (%zoomed?) #f (< 1 (List length (%order)))) #f))
          (when zoomed (%zoom!))
          (%clock-under! %active)
          (def p (%pane %active))
          (def rect (%pane-rect p))
          (%set-pane! (%with-choose p
                        (list (tree-start build show (List ref 2 rect) (List ref 3 rect) (lit (creation name size))
                                order reversed (if off (lit off) (lit normal)) () () filter)
                          zoomed command %paste-gen (lit buffer))))
          (%choose-touch! (%pane %active))
          (%name-due! %window)))))

; Pane P's buffer mode with tree T, drawn whole: no buffers left, it ends.
(def %choose-set!
  (fn (_ p t)
    (if (null? (tree-current t)) (%choose-end! p)
      (do (%set-pane! (%with-choose p (%choose-with (%pane-choose p) t)))
          (%choose-touch! (%pane (%pane-id p)))))))
; Pane P's buffer mode built again if the store has changed since it was;
; its tree mode always, for the sessions change unseen.
(def %choose-fresh!
  (fn (_ p)
    (def m (%pane-choose p))
    (unless (if (null? m) #t (if (eq? (List ref 4 m) (lit tree)) #f (= (List ref 3 m) %paste-gen)))
      (%choose-set! p (tree-build (first m))))))
; Pane P's buffer mode's screen at the pane's place, drawn whole.
(def %choose-touch!
  (fn (_ p)
    (def rect (%pane-rect p))
    (vt-touch! (vt-origin! (tree-screen (first (%pane-choose p))) (first rect) (List ref 1 rect)))
    (set! %touched #t)))
; Pane P out of buffer mode, its window put back if the mode zoomed it,
; and what is under it drawn whole.
(def %choose-end!
  (fn (_ p)
    (def zoomed (if (null? (%pane-choose p)) #f (List ref 1 (%pane-choose p))))
    (%set-pane! (%with-choose p ()))
    (when (if zoomed (%zoomed?) #f) (%zoom!))
    (%touch-pane! (%pane (%pane-id p)))
    (%name-due! %window)
    (set! %touched #t)))

; KEY in the active pane's buffer mode, tmux's window_buffer_key: Enter
; and p run its command on the selected buffer, P on each tagged one, and
; end the mode; d deletes the selected buffer and D the tagged ones.
(def %choose-key!
  (fn (_ key)
    (%choose-fresh! (%pane %active))
    (def p (%pane %active))
    (def m (%pane-choose p))
    (unless (null? m) (%choose-took! p m key))))
(def %choose-took!
  (fn (_ p m key)
    (def r (tree-key (first m) key))
    (def t (first r))
    (def left (List ref 2 r))
    (def run! (fn (_ names) (List for-each (fn (_ name) (%run-text! (%template (List ref 2 m) name))) names)))
    ; the selected buffer let go, the selection moved down to the next,
    ; or up from the last, first
    (def delete!
      (fn (_ t2 name)
        (def moved (if (equal? name (tree-current t2))
                     ((fn (_ d) (if (rest d) (first d) (tree-up t2 #f))) (tree-down t2 #f))
                     t2))
        (set! %paste (paste-free %paste name))
        moved))
    (match
      ((List ref 1 r) (%choose-end! p))
      ((null? left) (%choose-set! p t))
      ; tree mode's Enter runs its command on the item's target, tmux's
      ; window_tree_key; its other keys are the tree's
      ((eq? (List ref 4 m) (lit tree))
        (if (str=? left "Enter")
          ((fn (_ target) (%choose-end! p) (unless (null? target) (run! (list target)))) (%tree-target (tree-current t)))
          (%choose-set! p t)))
      ((if (str=? left "Enter") #t (str=? left "p")) (do (%choose-end! p) (run! (list (tree-current t)))))
      ((str=? left "P") (do (%choose-end! p) (run! (tree-tagged t))))
      ((str=? left "d") (%paste-done! p (delete! t (tree-current t))))
      ((str=? left "D") (%paste-done! p (List fold delete! t (tree-tagged t))))
      (#t (%choose-set! p t)))))
; After a delete in pane P's buffer mode, its tree T built again.
(def %paste-done!
  (fn (_ p t)
    (%paste-set! %paste)
    (%choose-set! p (tree-build t))))

; --- choose-tree ------------------------------------------------------------

; A tree item's line, tmux's WINDOW_TREE_DEFAULT_FORMAT with its light
; grey written white, and without a pane's title, which here is always
; the host's; its preview's labels, tmux's tree-mode-preview-format; and
; the command Enter runs.
(def %tree-format
  (Str8 append "#{?pane_format,#{pane_current_command}#[fg=white]#{pane_flags},"
    "#{?window_format,#{window_name}#[fg=white]#{window_flags},"
    "#[fg=white]#{session_windows} windows#{?session_attached, (attached),}}}"))
(def %tree-label "#{?pane_format,#{pane_index}:#{pane_title},#{window_index}:#{window_name}}")
(def %tree-command "switch-client -Zt '%%'")
; A sort order of choose-tree's by tmux's name, or nil.
(def %tree-order
  (fn (_ s)
    ((fn (_ e) (if (null? e) () (rest e)))
     (List find (fn (_ e) (str=? (first e) (Str8 downcase s))) (list (pair "index" (lit index)) (pair "name" (lit name)))))))

; FORMAT expanded for window WI and pane ID of the session entered, as
; the item of KIND, session, window or pane, that a tree has.
(def %tree-expand
  (fn (_ format kind wi id)
    (def look (%look (%window-at wi) id))
    (def yes (fn (_ k) (if (eq? kind k) "1" "0")))
    (format-expand format
      (fn (_ name)
        (match
          ((str=? name "session_format") (yes (lit session)))
          ((str=? name "window_format") (yes (lit window)))
          ((str=? name "pane_format") (yes (lit pane)))
          (#t (look name)))))))
; TEXT's runs for tmux/tree, (TEXT . SGR), each #[STYLE] in it laid over
; the plain style, SGR nil where it is the plain style.
(def %styled-runs
  (fn (_ text)
    (def own (%sgr %plain))
    (List reverse
      (List fold
        (fn (_ acc c)
          (def sgr (if (str=? (first c) own) () (first c)))
          (if (if (null? acc) #f (equal? (rest (first acc)) sgr))
            (pair (pair (Str8 append (first (first acc)) (rest c)) sgr) (rest acc))
            (pair (pair (rest c) sgr) acc)))
        () (%cells text %plain %plain)))))

; The session whose id is SID, or nil.
(def %session-id (fn (_ sid) (%stash!) (List find (fn (_ s) (= (List ref 5 (first s)) sid)) %sessions)))
; F's answer, F run with the session SID's entered, the one entered now
; entered again after.
(def %in-session
  (fn (_ sid f)
    (def home %current)
    ((fn (_ s)
       (if (null? s) ()
         (do (%enter! s) (%save-window!)
             ((fn (_ x) (unless (null? home) (%enter! home)) x) (f)))))
     (%session-id sid))))

; choose-tree's items: every session's, by ORDER, REVERSED, a session's
; windows under it, a window's panes under it, the panes FILTER is true
; for, every one when it is nil, and the windows and sessions holding
; them, each's line FORMAT; a session shut when SHUT is session, a window
; when it is session or window.  A session's tag is (0 SID), a window's
; (1 SID INDEX), a pane's (2 SID INDEX ID).
(def %tree-items
  (fn (_ order reversed filter format shut)
    (%stash!)
    (def home %current)
    (def turned (fn (_ xs) (if reversed (List reverse xs) xs)))
    (def before? (fn (_ a b) (< (%int (ptr-call %c-strcmp (str->ptr a) (str->ptr b))) 0)))
    (def by-name (fn (_ xs name) (if (eq? order (lit name)) (List sort (fn (_ a b) (before? (name a) (name b))) xs) xs)))
    (def kept? (fn (_ wi id) (if (null? filter) #t (format-true? (%tree-expand filter (lit pane) wi id)))))
    (def window
      (fn (_ w)
        (def wi (first w))
        (def panes (List filter (fn (_ id) (kept? wi id)) (List ref 8 w)))
        (if (null? panes) ()
          (list (list 1 %sid wi) (%num wi) (%styled-runs (%tree-expand format (lit window) wi (List ref 2 w)))
            ; by name tmux sorts panes by title, the host's for each here,
            ; so they keep their order, turned about or not
            ((if (eq? order (lit name)) (fn (_ xs) xs) turned)
             (List map (fn (_ id) (list (list 2 %sid wi id) (%num (%index-of id (List ref 8 w)))
                                    (%styled-runs (%tree-expand format (lit pane) wi id)) () #f #t))
               panes))
            (eq? shut (lit pane)) #t))))
    (def session
      (fn (_ s)
        (%enter! s)
        (%save-window!)
        (def windows (List filter (fn (_ x) (not (null? x))) (List map window (by-name %windows (fn (_ w) (List ref 3 w))))))
        (if (null? windows) ()
          (list (list 0 %sid) %name (%styled-runs (%tree-expand format (lit session) %window %active)) (turned windows)
            (not (eq? shut (lit session))) #f))))
    (def items
      (turned (List filter (fn (_ x) (not (null? x)))
                (List map session
                  (if (eq? order (lit name)) (by-name %sessions %record-name)
                    (List sort (fn (_ a b) (< (List ref 5 (first a)) (List ref 5 (first b)))) %sessions))))))
    (unless (null? home) (%enter! home))
    items))

; What Enter runs choose-tree's command on for the item TAG: tmux's
; window_tree_get_target, =SESSION:, =SESSION:INDEX., or
; =SESSION:INDEX.%ID.
(def %tree-target
  (fn (_ tag)
    ((fn (_ s)
       (if (null? s) ()
         (Str8 append "=" (%record-name s) ":"
           (match
             ((= (first tag) 0) "")
             ((= (first tag) 1) (Str8 append (%num (List ref 2 tag)) "."))
             (#t (Str8 append (%num (List ref 2 tag)) ".%" (%num (List ref 3 tag))))))))
     (%session-id (List ref 1 tag)))))

; The preview of the item TAG in COLS x ROWS: a procedure answering the
; text that draws it at ROW and COL, tmux's window_tree_draw.
(def %tree-show
  (fn (_ tag cols rows)
    (fn (_ row col)
      ((fn (_ x) (if (null? x) "" x))
       (%in-session (List ref 1 tag)
         (fn (_)
           (def w (%window-at (if (= (first tag) 0) %window (List ref 2 tag))))
           (match
             ((null? w) "")
             ((= (first tag) 0)
               (%side-by-side (List map first %windows) %window row col cols rows
                 (fn (_ wi) (List ref 2 (%window-at wi)))
                 (fn (_ wi) (%tree-expand %tree-label (lit window) wi (List ref 2 (%window-at wi))))))
             ((= (first tag) 1)
               (%side-by-side (List ref 8 w) (List ref 2 w) row col cols rows (fn (_ id) id)
                 (fn (_ id) (%tree-expand %tree-label (lit pane) (first w) id))))
             (#t (%pane-shot (List ref 3 tag) row col cols rows)))))))))

; ITEMS, windows or panes, CURRENT the shown one, side by side in SX x
; SY at ROW and COL, as tmux's window_tree_draw_session and
; window_tree_draw_window lay them: each the preview of PANE-OF's pane,
; LABEL-OF's label over it in red for the current one and blue for the
; rest, a line between them, < and > where some are left out.
(def %side-by-side
  (fn (_ items current row col sx sy pane-of label-of)
    (def border "0;37;40")
    (def total (List length items))
    (def visible (if (< (int/ sx total) 24) (%max 1 (int/ sx 24)) total))
    (def at (%index-of current items))
    (def start (match ((< at visible) 0) ((<= (- total visible) at) (- total visible)) (#t (- at (int/ visible 2)))))
    (def end (+ start visible))
    (def edges (fn (_ l r) (if (if (if l r #f) (<= sx 6) #f) #f (if (if (if l #t r) (<= sx 3) #f) #f #t))))
    (def left (if (edges (< 0 start) (< end total)) (< 0 start) #f))
    (def right (if (edges (< 0 start) (< end total)) (< end total) #f))
    (def room (- sx (if (if left right #f) 6 (if (if left #t right) 3 0))))
    (def each (int/ room visible))
    (def remaining (- room (* visible each)))
    (def vline (fn (_ c) (Str8 join "" (List map (fn (_ r) (Str8 append (%goto (+ row r) c) (%esc (Str8 append "[" border "m")) (%vbar))) (%upto sy)))))
    (if (= each 0) ""
      (Str8 append
        (if left (Str8 append (vline (+ col 2)) (%goto (+ row (int/ sy 2)) col) "<") "")
        (if right (Str8 append (vline (+ col (- sx 3))) (%goto (+ row (int/ sy 2)) (+ col (- sx 1))) ">") "")
        (Str8 join ""
          (List map
            (fn (_ i)
              (def item (List ref (+ start i) items))
              (def last (= (+ start i) (- end 1)))
              (def offset (+ (if left 3 0) (* i each)))
              (def width (if last (+ each remaining) (- each 1)))
              (Str8 append (%esc "[0m") (%pane-shot (pane-of item) row (+ col offset) width sy)
                (%label-box row (+ col offset) width sy border (Str8 append border (if (= item current) ";31" ";34")) (label-of item))
                (if last "" (vline (+ col (+ offset width))))))
            (%upto visible)))
        (%esc "[0m")))))
(def %upto (fn (_ n) ((fn (self k) (if (<= n k) () (pair k (self (+ k 1))))) 0)))

; LABEL in a box at the middle of SX x SY at ROW and COL, tmux's
; window_tree_draw_label: the box in style BORDER, the label in STYLE.
(def %label-box
  (fn (_ row col sx sy border style label)
    (def text (if (< (- sx 4) (Str8 length label)) (Str8 sub 0 (- sx 4) label) label))
    (def width (Str8 length text))
    (def ox (int/ (+ (- sx width) 1) 2))
    (def oy (int/ (+ sy 1) 2))
    (def bar (Str8 join "" (List map (fn (_ k) (%hbar)) (%upto (+ width 2)))))
    ; the corners U+250C, U+2510, U+2514, U+2518 by their last byte
    (def corner (fn (_ b) (Str8 append (%byte 226) (%byte 148) (%byte b))))
    (if (if (< sx 5) #t (if (< sy 3) #t (= width 0))) ""
      (Str8 append (%esc (Str8 append "[" border "m"))
        (%goto (+ row (- oy 1)) (+ col (- ox 2))) (corner 140) bar (corner 144)
        (%goto (+ row oy) (+ col (- ox 2))) (%vbar) (Str8 pad-right (+ width 2) #\space "") (%vbar)
        (%goto (+ row (+ oy 1)) (+ col (- ox 2))) (corner 148) bar (corner 152)
        (%goto (+ row oy) (+ col ox)) (%esc (Str8 append "[" style "m")) text (%esc "[0m")))))

; Pane ID's screen in NX x NY at ROW and COL, tmux's screen_write_preview:
; from the top left, or about the cursor when it is shown, the cursor's
; cell drawn reversed.
(def %pane-shot
  (fn (_ id row col nx ny)
    (def p (%pane id))
    (if (null? p) ""
      (do (def h (%pane-screen p))
          (def sy (first (vt-size h)))
          (def sx (rest (vt-size h)))
          (def shown (vt-cursor-shown? h))
          (def cursor (vt-cursor h))
          (def place
            (fn (_ c n size)
              (def from (if shown (if (< c (int/ n 3)) 0 (- c (int/ n 3))) 0))
              (if (if shown (< size (+ from n)) #f) (if (< size n) 0 (- size n)) from)))
          (def px (place (rest cursor) nx sx))
          (def py (place (first cursor) ny sy))
          (def base (vt-history h))
          (def to (+ px (%min nx (- sx px))))
          (def cell-sgr (fn (_ line c) (%esc (Str8 append "[" (vt-style h (vt-line-attr h line c)) "m"))))
          (def line-text
            (fn (_ line)
              ((fn (self c acc)
                 (if (<= to c) acc
                   ((fn (_ a)
                      (def stop ((fn (more k) (if (if (< k to) (= (vt-line-attr h line k) a) #f) (more (+ k 1)) k)) c))
                      (self stop (Str8 append acc (cell-sgr line c) (vt-line h line c stop))))
                    (vt-line-attr h line c))))
               px "")))
          (Str8 append
            (Str8 join "" (List map (fn (_ r) (Str8 append (%goto (+ row r) col) (line-text (+ base (+ py r))))) (%upto (%min ny (- sy py)))))
            (if (if shown (if (< (rest cursor) to) (< (first cursor) (+ py ny)) #f) #f)
              ((fn (_ line)
                 (Str8 append (%goto (+ row (- (first cursor) py)) (+ col (- (rest cursor) px)))
                   (%esc (Str8 append "[" (vt-style h (vt-line-attr h line (rest cursor))) ";7m"))
                   ((fn (_ s) (if (= (str-byte-len s) 0) " " s)) (vt-line h line (rest cursor) (+ (rest cursor) 1)))))
               (+ base (first cursor)))
              "")
            (%esc "[0m"))))))

; choose-tree, tmux's: pane ID of window WI into tree mode, its items
; sorted by ORDER, REVERSED, shut and selected as tmux shuts and selects
; them for KIND, session, window or pane, with a preview unless OFF;
; ZOOM zooms the window for it.
(def %choose-tree!
  (fn (_ id wi order reversed off zoom kind filter format command)
    (def w (%window-at wi))
    (def start
      (match
        ((eq? kind (lit session)) (list 0 %sid))
        ((eq? kind (lit window)) (list 1 %sid wi))
        ((= 1 (List length (layout-panes (List ref 1 w)))) (list 1 %sid wi))
        (#t (list 2 %sid wi id))))
    (def zoomed (if zoom (if (%zoomed?) #f (< 1 (List length (%order)))) #f))
    (when zoomed (%zoom!))
    (%clock-under! id)
    (def p (%pane id))
    (def rect (%pane-rect p))
    (def t (tree-start (fn (_ o r f) (%tree-items o r f format kind)) %tree-show (List ref 2 rect) (List ref 3 rect)
             (lit (index name)) order reversed (if off (lit off) (lit normal)) "preview" start filter))
    (%set-pane! (%with-choose (%pane id) (list t zoomed command %paste-gen (lit tree))))
    (%choose-touch! (%pane id))
    (%name-due! %window)))

; find-window's filter for TEXT, tmux's cmd_find_window_exec: a pane
; whose screen has it when CONTENT, whose window's name has it when NAME,
; and whose title does when TITLE, all three when none is asked for;
; REGEX takes it as a regular expression, FOLD in either case.
(def %find-filter
  (fn (_ text content name title regex fold)
    (def every (not (if content #t (if name #t title))))
    (def flags (match ((if regex fold #f) "/ri") (regex "/r") (fold "/i") (#t "")))
    (def star (if regex "" "*"))
    (def in (fn (_ value) (Str8 append "#{m" flags ":" star text star ",#{" value "}}")))
    ((fn (self xs) (if (null? (rest xs)) (first xs) (Str8 append "#{||:" (first xs) "," (self (rest xs)) "}")))
     (List append (if (if every #t content) (list (Str8 append "#{C" flags ":" text "}")) ())
       (if (if every #t name) (list (in "window_name")) ())
       (if (if every #t title) (list (in "pane_title")) ())))))

; --- clock-mode ---------------------------------------------------------------

; A pane's clock, tmux's clock mode, is (SCREEN TEXT COLOUR UNDER): the
; screen it is drawn on, the time and the colour it was drawn with, and
; whether a mode entered since is over it, as tmux stacks its modes; it
; shows again as that mode ends.

; Pane ID's clock shown, over any other mode.
(def %clock!
  (fn (_ id)
    (def p (%pane id))
    (unless (%clock-on? p)
      (do (%set-pane! (%with-clock p (list () "" () #f)))
          (%clock-fresh! (%pane id))
          (%clock-moved! id)))))

; Pane P's clock, when it shows, drawn again if the time, its options or
; the pane's size changed since it was.
(def %clock-fresh!
  (fn (_ p)
    (when (%clock-on? p)
      (do (def k (%pane-clock p))
          (def rows (List ref 2 (%pane-rect p)))
          (def cols (List ref 3 (%pane-rect p)))
          (def text (clock-text (%option "clock-mode-style") (Date local (Sys now))))
          (def colour
            ((fn (_ c) (if (str=? c "") %plain (%style-on %plain (Str8 append "fg=" c ",bg=" c) %plain)))
             (%option "clock-mode-colour")))
          (def size (if (null? (first k)) (pair 0 0) (vt-size (first k))))
          (def same (if (= (first size) rows) (= (rest size) cols) #f))
          (unless (if same (if (str=? text (List ref 1 k)) (equal? colour (List ref 2 k)) #f) #f)
            (do (def screen (if same (first k) (vt-make rows cols)))
                (def drawn (clock-draw text rows cols (first colour) (List ref 1 colour)))
                (vt-feed! screen (str->ptr drawn) (str-byte-len drawn))
                (%set-pane! (%with-clock p (list screen text colour #f)))
                (%touch-pane! (%pane (%pane-id p)))
                (%pane-touch! (%pane-id p))))))))

; Another mode to be entered in pane ID: its clock goes under it.
(def %clock-under!
  (fn (_ id)
    (def p (%pane id))
    (when (%clock-on? p)
      (do (%set-pane! (%with-clock p ((fn (_ k) (list (first k) (List ref 1 k) (List ref 2 k) #t)) (%pane-clock p))))
          (%touch-pane! (%pane id))
          (set! %touched #t)))))

; Pane P's clock put away, as any key does, and what is under it drawn.
(def %clock-end!
  (fn (_ p)
    (%set-pane! (%with-clock p ()))
    (%touch-pane! (%pane (%pane-id p)))
    (%clock-moved! (%pane-id p))))

; Pane ID in or out of a clock: drawn, and its windows' names looked at.
(def %clock-moved!
  (fn (_ id)
    (%pane-touch! id)
    (List for-each (fn (_ w) (%name-due! (first w))) (%windows-of id))))
; Pane ID changed: rendered here, and by the other sessions that link its
; window.
(def %pane-touch! (fn (_ id) (List for-each (fn (_ w) (%window-touch! (%window-id w))) (%windows-of id))))
(def %windows-of (fn (_ id) (List filter (fn (_ w) (%holds? (List ref 1 w) id)) %windows)))

; What send-keys' ARGS leave for the program of pane P, which shows a
; clock: their first key, or none at all, puts it away, a character of
; the key when LITERAL or no key's name.
(def %past-clock!
  (fn (_ p args literal hex)
    (if (null? args) (do (%clock-end! p) ())
      (do (%clock-end! p)
          (def a (first args))
          (def n (Str8 length a))
          (if (if (< n 2) #t (if hex #t (if literal #f (not (null? (key-name a))))))
            (rest args)
            (pair (Str8 sub 1 (- n 1) a) (rest args)))))))

; --- display-popup ------------------------------------------------------------

; A popup, tmux's: a command on its own pseudo-terminal in a box over the
; client's screen, every key the client types going to it while it
; shows.  A Vector: 0 its program's pid, -1 once that has ended; 1 the
; terminal's master, -1 once its output has ended; 2 its screen; 3 where
; the box is, (ROW COL ROWS COLS); 4 where it was asked to be, the same,
; which a smaller client cuts; 5 its title; 6 how it closes, of exit (as
; its program ends), exit-zero (as it ends with status 0) and any-key (at
; any key once it has ended); 7 the status it closes with, 129, SIGHUP's,
; until its program ends; 8 and 9 its -s and -S styles, or nil; 10 its
; border's lines, a choice of popup-border-lines; 11 the run waiting for
; it to close, or nil.  Each render draws it again over what the panes
; and the status line drew.

; Every session's popup's master that is open.
(def %popup-fds
  (fn (_)
    (List fold
      (fn (_ acc s)
        ((fn (_ pu) (if (if (null? pu) #t (< (Vector ref 1 pu) 0)) acc (pair (Vector ref 1 pu) acc))) (List ref 22 (first s))))
      () %sessions)))
; Whether popup PU's output has ended and its program has not.
(def %popup-ending? (fn (_ pu) (if (null? pu) #f (if (< (Vector ref 1 pu) 0) (< 0 (Vector ref 0 pu)) #f))))

; The rows and columns inside a box of ROWS x COLS with LINES, (ROWS .
; COLS): the whole box for none.
(def %popup-inner
  (fn (_ lines rows cols) (if (str=? lines "none") (pair rows cols) (pair (- rows 2) (- cols 2)))))

; OPTION's style with GIVEN laid over the plain style, its default the
; option's: their colours, no attributes, as tmux takes a popup's.
(def %popup-state
  (fn (_ option given)
    (def base ((fn (_ s) (list (first s) (List ref 1 s) ())) (%option-style option %plain)))
    (if (null? given) base
      ((fn (_ s) (if (null? s) base (list (first s) (List ref 1 s) ()))) (%style-on %plain given base)))))

; The box's characters for LINES: top left, across, top right, down,
; bottom left and bottom right, each of U+25xx by its last two bytes.
(def %popup-glyphs
  (fn (_ lines)
    (def u (fn (_ a b) (Str8 append (%byte 226) (%byte a) (%byte b))))
    (match
      ((str=? lines "double") (list (u 149 148) (u 149 144) (u 149 151) (u 149 145) (u 149 154) (u 149 157)))
      ((str=? lines "heavy") (list (u 148 143) (u 148 129) (u 148 147) (u 148 131) (u 148 151) (u 148 155)))
      ((str=? lines "rounded") (list (u 149 173) (u 148 128) (u 149 174) (u 148 130) (u 149 176) (u 149 175)))
      ((str=? lines "simple") (lit ("+" "-" "+" "|" "+" "+")))
      ((str=? lines "padded") (lit (" " " " " " " " " " " ")))
      (#t (list (u 148 140) (u 148 128) (u 148 144) (u 148 130) (u 148 148) (u 148 152))))))

; VALUE read as tmux's args_percentage reads a size: a number from 1 to
; MOST, or a percentage of MOST; the number, or what is wrong with it.
(def %popup-size
  (fn (_ value most)
    (def n (str-byte-len value))
    (def pct (if (< 0 n) (= (ptr-ref (str->ptr value) (- n 1) 1) 37) #f))
    (def k (%signed (if pct (Str8 sub 0 (- n 1) value) value)))
    (match
      ((null? k) "invalid")
      ((if pct (< k 0) #f) "too small")
      (#t ((fn (_ v) (match ((< v 1) "too small") ((< most v) "too large") (#t v))) (if pct (int/ (* most k) 100) k))))))
; The popup's size for -h H and -w W, half the client's each when not
; given: (ROWS . COLS), or tmux's message.
(def %popup-sizes
  (fn (_ h w)
    ((fn (_ rows)
       (if (str? rows) (Str8 append "height " rows)
         ((fn (_ cols) (if (str? cols) (Str8 append "width " cols) (pair rows cols)))
          (if (null? w) (int/ %cols 2) (%popup-size w %cols)))))
     (if (null? h) (int/ %rows 2) (%popup-size h %rows)))))

; Where a box of ROWS x COLS goes for -x X and -y Y, tmux's
; cmd_display_menu_get_popup_pos and get_menu_pos, on the client's columns
; and HIGH rows, Y the box's bottom row: C, the default, the
; middle; R and P the right and the left of pane ID of window WI, and P
; its bottom; S the status line; W the window's name on it, and L where the
; last menu was, both when MORE has them,
; the formats' values it adds; else a format, popup_centre_x and the
; others in it.  Answers (ROW . COL).
(def %popup-place
  (fn (_ x y rows cols wi id high more)
    (def rect (%pane-rect (%pane id)))
    (def below (fn (_ n) (%num (if (<= high n) (%max 0 (- high rows)) n))))
    (def names
      (List append
        more
        (list (pair "popup_width" (%num cols)) (pair "popup_height" (%num rows))
          (pair "popup_centre_x" (%num (%max 0 (- (int/ (- %cols 1) 2) (int/ cols 2)))))
          (pair "popup_centre_y" (below (+ (int/ (- high 1) 2) (int/ rows 2))))
          (pair "popup_last_x" "0") (pair "popup_last_y" (%num rows))
          (pair "popup_pane_top" (below (+ (first rect) rows)))
          (pair "popup_pane_bottom" (%num (+ (first rect) (List ref 2 rect))))
          (pair "popup_pane_left" (%num (List ref 1 rect)))
          (pair "popup_pane_right" (%num (%max 0 (- (+ (List ref 1 rect) (List ref 3 rect)) cols)))))
        (if (%status?) (list (pair "popup_status_line_y" (%num (- %rows 1)))) ())))
    (def look (%look (%window-at wi) id))
    (def number
      (fn (_ text)
        ((fn (_ k) (if (null? k) 0 k))
         (%signed
           (format-expand text
             (fn (_ name) ((fn (_ hit) (if (null? hit) (look name) (rest hit))) (List find (fn (_ n) (str=? (first n) name)) names))))))))
    (def col
      ((fn (_ n) (match ((<= %cols (+ n cols)) (%max 0 (- %cols cols))) ((< n 0) 0) (#t n)))
       (number
         (match
           ((if (null? x) #t (str=? x "C")) "#{popup_centre_x}")
           ((str=? x "R") "#{popup_pane_right}")
           ((str=? x "P") "#{popup_pane_left}")
           ((str=? x "M") "#{popup_mouse_centre_x}")
           ((str=? x "L") "#{popup_last_x}")
           ((str=? x "W") "#{popup_window_status_line_x}")
           (#t x)))))
    (def row
      ((fn (_ n) (match ((<= high (+ n rows)) (%max 0 (- high rows))) ((< n 0) 0) (#t n)))
       ((fn (_ n) (if (< n rows) 0 (- n rows)))
        (number
          (match
            ((if (null? y) #t (str=? y "C")) "#{popup_centre_y}")
            ((str=? y "P") "#{popup_pane_bottom}")
            ((str=? y "M") "#{popup_mouse_top}")
            ((str=? y "L") "#{popup_last_y}")
            ((str=? y "S") "#{popup_status_line_y}")
            ((str=? y "W") "#{popup_window_status_line_y}")
            (#t y))))))
    (pair row col)))

; TEXT as one word for /bin/sh: in single quotes, each ' as '\''.
(def %sh-word (fn (_ text) (Str8 append "'" (Str8 join "'\\''" (Str8 split "'" text)) "'")))

; display-popup, as tmux runs it, for pane ID of window WI in the session
; entered, FLAGS and ARGS as given: -C closes the popup; one there
; already is changed instead, its title, its styles, its lines and how
; it closes; none opens while the panes' numbers show.  Answers nil,
; tmux's message, or (job START) for the run to wait until it closes.
(def %popup!
  (fn (_ flags args wi id)
    (def on? (fn (_ letter) (not (null? (command-flag flags letter)))))
    (def given (fn (_ letter) ((fn (_ v) (if (eq? v #t) () v)) (command-flag flags letter))))
    (def es (List length (List filter (fn (_ f) (str=? (first f) "E")) flags)))
    (def closes
      (List append (match ((< 1 es) (lit (exit-zero))) ((= es 1) (lit (exit))) (#t ())) (if (on? "k") (lit (any-key)) ())))
    (def lines (match ((on? "B") "none") (#t (given "b"))))
    (match
      ((null? %client) "no current client")
      ((on? "C") (do (%popup-close!) ()))
      ((if (null? %popup) (< 0 %numbers) #f) ())
      (#t
        ((fn (_ size)
           (def title (if (on? "T") (%expand (given "T") wi id #f) ""))
           (match
             ((str? size) size)
             ((if (null? lines) #f (null? (List find (fn (_ n) (str=? n lines)) %box-lines-names)))
               (Str8 append "popup-border-lines unknown value: " lines))
             ((not (null? %popup))
               (do (%popup-change! title (given "s") (given "S") lines (if (if (on? "N") #t (not (null? closes))) closes #t)) ()))
             (#t
               (%popup-open! wi id (first size) (rest size) (if (null? lines) (%option "popup-border-lines") lines) title closes
                 (given "x") (given "y") (given "d") (given "s") (given "S") (%flag-values flags "e")
                 (match
                   ((null? args) ())
                   ((null? (rest args)) (if (= (str-byte-len (first args)) 0) () (first args)))
                   (#t (Str8 join " " (List map %sh-word args))))))))
         (if (null? %popup) (%popup-sizes (given "h") (given "w")) ()))))))

; A popup of ROWS x COLS with LINES, TITLE and CLOSES opened over the
; client, placed for X and Y, its program COMMAND, or the shell, in DIR,
; a format, or the session's directory, EXTRA set over its environment,
; its colours STYLE and BORDER over popup-style's and
; popup-border-style's.  Nothing opens in a box too small to hold a cell.
(def %popup-open!
  (fn (_ wi id rows cols lines title closes x y dir style border extra command)
    (def inner (%popup-inner lines rows cols))
    (if (if (< (first inner) 1) #t (< (rest inner) 1)) ()
      ((fn (_ at child)
         (if (null? child) ()
           (do (def pu (Vector make 12 ()))
               (Vector set! 0 (first child) pu)
               (Vector set! 1 (rest child) pu)
               (Vector set! 2 (vt-make-history (first inner) (rest inner) 0) pu)
               (Vector set! 3 (list (first at) (rest at) rows cols) pu)
               (Vector set! 4 (list (first at) (rest at) rows cols) pu)
               (Vector set! 5 title pu)
               (Vector set! 6 closes pu)
               (Vector set! 7 129 pu)
               (Vector set! 8 style pu)
               (Vector set! 9 border pu)
               (Vector set! 10 lines pu)
               (set! %popup pu)
               (set! %touched #t)
               (list (lit job) (fn (_ run) (Vector set! 11 run pu) ())))))
       (%popup-place x y rows cols wi id %rows ())
       (%shell (rest inner) (first inner) (if (null? dir) %cwd (%expand dir wi id #f)) () command extra)))))

; The popup shown changed, as tmux's popup_modify changes it: TITLE, the
; STYLE and BORDER given, its LINES when given, and how it CLOSES unless
; that is #t; drawn again.
(def %popup-change!
  (fn (_ title style border lines closes)
    (def pu %popup)
    (Vector set! 5 title pu)
    (unless (null? style) (Vector set! 8 style pu))
    (unless (null? border) (Vector set! 9 border pu))
    (unless (eq? closes #t) (Vector set! 6 closes pu))
    (unless (null? lines) (do (Vector set! 10 lines pu) (%popup-fit! pu)))
    (%refresh!)))

; Popup PU fitted to the client, tmux's popup_resize_cb: no bigger than
; it, moved in to fit, its screen and its terminal the size inside.
(def %popup-fit!
  (fn (_ pu)
    (def want (Vector ref 4 pu))
    (def rows (%min (List ref 2 want) %rows))
    (def cols (%min (List ref 3 want) %cols))
    (Vector set! 3
      (list (if (< %rows (+ (first want) rows)) (- %rows rows) (first want))
        (if (< %cols (+ (List ref 1 want) cols)) (- %cols cols) (List ref 1 want)) rows cols)
      pu)
    (def inner (%popup-inner (Vector ref 10 pu) rows cols))
    (def h (Vector ref 2 pu))
    (unless (if (< (first inner) 1) #t (if (< (rest inner) 1) #t (if (= (first (vt-size h)) (first inner)) (= (rest (vt-size h)) (rest inner)) #f)))
      (do (Vector set! 2 (vt-carry h (first inner) (rest inner)) pu)
          (when (< -1 (Vector ref 1 pu)) (Pty window! (Vector ref 1 pu) (rest inner) (first inner)))))))

; The client's screen drawn again whole.
(def %refresh! (fn (_) (List for-each %place! %windows) (%repaint!)))

; The popup taken down, its program hung up if it still runs, and the
; client's screen drawn again without it; the run waiting for it goes
; on, the shell that asked to leave with its status.
(def %popup-close!
  (fn (_)
    (unless (null? %popup)
      (do (def pu %popup)
          (set! %popup ())
          (%popup-let-go! pu)
          (unless (if %done #t (null? %client)) (%refresh!))
          (def run (Vector ref 11 pu))
          (unless (null? run)
            (do (unless (null? (first run))
                  (set! %statuses (pair (pair (first run) (Vector ref 7 pu)) (%without (first run) %statuses))))
                (set! %due (List append %due (list run)))
                (set! %soon #t)))))))
; Popup PU's program hung up, to be reaped as it ends, and its master
; closed.
(def %popup-let-go!
  (fn (_ pu)
    (def pid (Vector ref 0 pu))
    (def fd (Vector ref 1 pu))
    (when (< 0 pid)
      (do (ptr-call %c-kill (- 0 pid) 1) (ptr-call %c-kill pid 1)
          (set! %reaping (pair pid %reaping)) (Vector set! 0 -1 pu)))
    (when (< -1 fd)
      (do (File close fd) (Vector set! 1 -1 pu)
          (set! %pending (List filter (fn (_ w) (not (= (first w) fd))) %pending))))))

; What the popup's program wrote, READY says, fed to its screen; its
; output's end closes its master, and its ending gives the popup its
; status, closing it when it closes so.
(def %popup-heard!
  (fn (_ ready)
    (def pu %popup)
    (def fd (Vector ref 1 pu))
    (when (if (< -1 fd) (%ready-for? ready fd (lit in)) #f)
      ((fn (_ at got)
         (if (< 0 got)
           (do (ptr-set! at got 0 1) (vt-feed! (vt-now! (Vector ref 2 pu) (Sys now)) (ptr->int at) got) (%moved! got)
               (set! %touched #t))
           (unless (if (< got 0) (= (Err errno-of got) 35) #f)
             (do (File close fd) (Vector set! 1 -1 pu)
                 (set! %pending (List filter (fn (_ w) (not (= (first w) fd))) %pending))))))
       (str->ptr %buf) (%int (ptr-call %c-read fd (str->ptr %buf) 4096))))
    (when (%popup-ending? pu)
      ((fn (_ ended)
         (unless (null? ended)
           (do (Vector set! 0 -1 pu)
               (Vector set! 7 (rest ended) pu)
               (when (List any? (fn (_ c) (if (eq? c (lit exit)) #t (if (eq? c (lit exit-zero)) (= (rest ended) 0) #f))) (Vector ref 6 pu))
                 (%popup-close!)))))
       (%ended (Vector ref 0 pu))))))

; KEY, the bytes at P from I to NEXT, typed while the popup shows, as
; tmux's popup_key_cb takes it: Escape or C-c closes it, unless it is to
; close as its program ends and that still runs; with -k any key closes
; it once its program has ended; else a key goes to its program while
; that runs.
(def %popup-key!
  (fn (_ p i next key)
    (def pu %popup)
    (def runs (< 0 (Vector ref 0 pu)))
    (def closes (Vector ref 6 pu))
    (def on-end (List any? (fn (_ c) (if (eq? c (lit exit)) #t (eq? c (lit exit-zero)))) closes))
    (match
      ((if (if on-end runs #f) #f (if (str=? key "Escape") #t (str=? key "C-c"))) (%popup-close!))
      ((if runs #f (List any? (fn (_ c) (eq? c (lit any-key))) closes)) (%popup-close!))
      ((if runs (< -1 (Vector ref 1 pu)) #f) (%send! (Vector ref 1 pu) (int->ptr (+ (ptr->int p) i)) (- next i)))
      (#t ()))))

; Popup PU drawn over the panes, tmux's popup_draw_cb: its box in its
; border style, its title from the third column of the top, and its
; screen inside, each cell's default colours the popup style's.  A box
; a client has cut too small to hold a cell is drawn blank.
(def %draw-popup!
  (fn (_ pu)
    (def at (Vector ref 3 pu))
    (def row (first at))
    (def col (List ref 1 at))
    (def rows (List ref 2 at))
    (def cols (List ref 3 at))
    (def lines (Vector ref 10 pu))
    (def bare (str=? lines "none"))
    (def inner (%popup-inner lines rows cols))
    (def border (%popup-state "popup-border-style" (Vector ref 9 pu)))
    (def own (%popup-state "popup-style" (Vector ref 8 pu)))
    (def bsgr (%esc (Str8 append "[" (%sgr border) "m")))
    (def g (%popup-glyphs lines))
    (def across (fn (_ k) (Str8 join "" (List repeat (%max 0 k) (List ref 1 g)))))
    (def h (Vector ref 2 pu))
    (def base (vt-history h))
    (def fg (Str8 append ";" (first own)))
    (def bg (Str8 append ";" (List ref 1 own)))
    (def coloured (fn (_ v) (< 0 (int/ v 16777216))))
    (def cells
      (fn (_ line)
        ((fn (self c acc)
           (if (<= (rest inner) c) (Str8 join "" (List reverse acc))
             ((fn (_ a)
                (def stop ((fn (more k) (if (if (< k (rest inner)) (= (vt-line-attr h line k) a) #f) (more (+ k 1)) k)) c))
                (self stop
                  (pair (Str8 append
                          (%esc (Str8 append "[" (vt-style h a) (if (coloured (vt-style-fg h a)) "" fg) (if (coloured (vt-style-bg h a)) "" bg) "m"))
                          (vt-line h line c stop))
                    acc)))
              (vt-line-attr h line c))))
         0 ())))
    (def side (if bare "" (Str8 append bsgr (List ref 3 g))))
    (%out
      (if (if (< (first inner) 1) #t (< (rest inner) 1))
        (Str8 append
          (Str8 join "" (List map (fn (_ r) (Str8 append (%goto (+ row r) col) (%esc (Str8 append "[" (%sgr own) "m")) (Str8 pad-right cols #\space ""))) (%upto rows)))
          (%esc "[0m"))
        (Str8 append
          (if bare ""
            (Str8 append (%goto row col) (%emit (%box-top g (Vector ref 5 pu) border cols))))
          (Str8 join ""
            (List map (fn (_ r) (Str8 append (%goto (+ row (if bare r (+ r 1))) col) side (cells (+ base r)) side)) (%upto (first inner))))
          (if bare "" (Str8 append (%goto (+ row (- rows 1)) col) bsgr (List ref 4 g) (across (- cols 2)) (List ref 5 g)))
          (%esc "[0m"))))))

; Where the terminal's cursor goes while the popup shows: at its screen's,
; shown when its program shows it.
(def %popup-cursor
  (fn (_ pu)
    (def at (Vector ref 3 pu))
    (def h (Vector ref 2 pu))
    (def edge (if (str=? (Vector ref 10 pu) "none") 0 1))
    (def c (vt-cursor h))
    (Str8 append (%esc "[0m")
      (%goto (+ (first at) (+ edge (first c))) (+ (List ref 1 at) (+ edge (%min (rest c) (- (rest (vt-size h)) 1)))))
      (if (vt-cursor-shown? h) (%esc "[?25h") ""))))

; --- display-menu ---------------------------------------------------------------

; A menu, tmux's: a list of items in a box over its window, the keys typed
; there going to it while it shows.  A Vector: 0 its items, each nil, a
; line across, or (NAME CUT LABEL KEY COMMAND DIM), NAME's columns before
; CUT not shown when it is too long, nil when it is not, LABEL the KEY
; shown after it, or nil, and DIM one that cannot be chosen; 1 the item
; chosen, -1 for none; 2 where the box is in the window, (ROW COL ROWS
; COLS); 3 its title; 4 its border's lines, a choice of menu-border-lines;
; 5 its -s, -H and -S styles, each nil when not given; 6 whether choosing
; an item that cannot be chosen leaves it up; 7 the pane it was opened
; for, which its commands run on.

; The windows' menus, (WINDOW . MENU) by the window's id, and where each
; window's last menu was, (WINDOW ROW . COL).
(def %menus ())
(def %menu-spots ())
(def %by-id (fn (_ id entries) (List find (fn (_ e) (= (first e) id)) entries)))
(def %but-id (fn (_ id entries) (List filter (fn (_ e) (not (= (first e) id))) entries)))
; The shown window's menu, or nil.
(def %menu-shown
  (fn (_)
    (if (null? %menus) ()
      ((fn (_ e) (if (null? e) () (rest e))) (%by-id (%window-id (%window-at %window)) %menus)))))
; Window ID's menu made M, nil for none, and every client showing the
; window to draw it again.
(def %set-menu!
  (fn (_ id m)
    (set! %menus (if (null? m) (%but-id id %menus) (pair (pair id m) (%but-id id %menus))))
    (%window-touch! id)
    (when (if %done #f (= id (%window-id (%window-at %window)))) (%refresh!))))
; Window ID changed: rendered here, and by the other sessions that
; link the window.
(def %window-touch!
  (fn (_ id)
    (set! %touched #t)
    (List for-each
      (fn (_ s)
        (unless (obj-same? s %current)
          (when (List any? (fn (_ l) (= (rest l) id)) (List ref 11 (first s))) (set! %repaint-due (pair s %repaint-due)))))
      %sessions)))

; A menu's item NAMEd, a format, with KEY and COMMAND, for pane ID of
; window WI, as tmux's menu_add_item makes it: nil when its name comes to
; nothing.  The key shows when it takes a quarter of the client's width
; at most or there is room for it and the name; a name too long keeps its
; end and has a > after it.  One led by a - is dim.
(def %menu-item
  (fn (_ name key command wi id)
    (def text (%expand name wi id #f))
    (def n (str-byte-len text))
    (def dim (if (< 0 n) (= (ptr-ref (str->ptr text) 0 1) 45) #f))
    (def named (if dim () (key-name key)))
    (def most (- %cols 4))
    (def k (if (null? named) 0 (+ 3 (str-byte-len named))))
    (def fits (<= k (int/ most 4)))
    (def label (if (if (null? named) #f (if fits #t (if (< k most) (< n (- most k)) #f))) named ()))
    (def room (if (if (null? label) #f fits) (- most k) most))
    (if (= n 0) ()
      (list (if dim (Str8 sub 1 (- n 1) text) text)
        (if (< room n) (%max 0 (- (List length (%cells text %plain %plain)) (- room 1))) ())
        label named (%expand command wi id #f) dim))))
; ITEM's name in three parts, as %spread's, in style ST, and its key at
; the right in BASE.
(def %menu-parts
  (fn (_ item st base)
    (def cut (List ref 1 item))
    (def label (List ref 2 item))
    (def parts
      (%spread
        (Str8 append (first item) (if (null? cut) "" ">") (if (null? label) "" (Str8 append "#[default] #[align=right](" label ")")))
        st base))
    (if (null? cut) parts (pair (%drop (first parts) cut) (rest parts)))))
(def %parts-width (fn (_ parts) (List fold (fn (_ n p) (+ n (List length p))) 0 parts)))

; ARGS as a menu's items, a NAME, KEY and COMMAND each, or an empty NAME
; for a line, none first or after another; or tmux's message.
(def %menu-items
  (fn (_ args wi id)
    ((fn (self as acc)
       (match
         ((null? as) (List reverse acc))
         ((= 0 (str-byte-len (first as)))
           (self (rest as) (if (if (null? acc) #t (null? (first acc))) acc (pair () acc))))
         ((if (null? (rest as)) #t (null? (rest (rest as)))) "not enough arguments")
         (#t
           ((fn (_ item) (self (rest (rest (rest as))) (if (null? item) acc (pair item acc))))
            (%menu-item (first as) (List ref 1 as) (List ref 2 as) wi id)))))
     args ())))
; Whether item I of ITEMS can be chosen.
(def %menu-takes?
  (fn (_ items i) ((fn (_ item) (if (null? item) #f (not (List ref 5 item)))) (List ref i items))))
; The first item that can be chosen from I on by STEP, 1 or -1, around
; the N there are; -1 when none can.
(def %menu-seek
  (fn (_ items i step)
    (def n (List length items))
    ((fn (self i left)
       (match
         ((= left 0) -1)
         ((%menu-takes? items i) i)
         (#t (self ((fn (_ k) (match ((< k 0) (- n 1)) ((= k n) 0) (#t k))) (+ i step)) (- left 1)))))
     i n)))

; display-menu, as tmux runs it, for pane ID of window WI in the session
; entered, FLAGS and ARGS as given: the menu in place of one the window
; has.  Answers nil or tmux's message.
(def %menu!
  (fn (_ flags args wi id)
    (def on? (fn (_ letter) (not (null? (command-flag flags letter)))))
    (def given (fn (_ letter) ((fn (_ v) (if (eq? v #t) () v)) (command-flag flags letter))))
    (def from
      ((fn (_ c)
         (match
           ((null? c) 0)
           ((str=? c "-") -1)
           (#t
             ((fn (_ k)
                (match ((null? k) "invalid") ((< k 0) "too small") ((< 4294967295 k) "too large") (#t k)))
              (%signed c)))))
       (given "C")))
    (def lines (given "b"))
    (match
      ((null? %client) "no current client")
      ((str? from) (Str8 append "starting choice " from))
      (#t
        ((fn (_ items title)
           (match
             ((str? items) items)
             ((null? items) ())
             ((if (null? lines) #f (null? (List find (fn (_ n) (str=? n lines)) %box-lines-names)))
               (Str8 append "menu-border-lines unknown value: " lines))
             (#t
               (do (def wid (%window-id (%window-at wi)))
                   (def n (List length items))
                   (def rows (+ n 2))
                   (def cols
                     (+ 4
                       (List fold (fn (_ w item) (if (null? item) w (%max w (%parts-width (%menu-parts item %plain %plain)))))
                         (List length (%cells title %plain %plain)) items)))
                   (def spot ((fn (_ e) (if (null? e) (pair 0 0) (rest e))) (%by-id wid %menu-spots)))
                   (def start
                     (if (if (null? (given "x")) (null? (given "y")) #f) ()
                       ((fn (_ e) (if (null? e) () (rest e))) (%by-id wi (%status-places)))))
                   (def at
                     (%popup-place (given "x") (given "y") rows cols wi id (%pane-rows)
                       (List append
                         (list (pair "popup_last_x" (%num (rest spot))) (pair "popup_last_y" (%num (+ (first spot) rows))))
                         (if (null? start) ()
                           (list (pair "popup_window_status_line_x" (%num start))
                             (pair "popup_window_status_line_y" (%num (%pane-rows))))))))
                   (def m (Vector make 8 ()))
                   (Vector set! 0 items m)
                   (Vector set! 1
                     (match ((on? "M") -1) ((< from 0) -1) ((< from n) (%menu-seek items from 1)) (#t (%menu-seek items (- n 1) -1)))
                     m)
                   (Vector set! 2 (list (first at) (rest at) rows cols) m)
                   (Vector set! 3 title m)
                   (Vector set! 4 (if (null? lines) (%option "menu-border-lines") lines) m)
                   (Vector set! 5 (list (given "s") (given "H") (given "S")) m)
                   (Vector set! 6 (on? "O") m)
                   (Vector set! 7 id m)
                   (set! %menu-spots (pair (pair wid at) (%but-id wid %menu-spots)))
                   (%set-menu! wid m)
                   ()))))
         (%menu-items args wi id)
         (if (on? "T") (%expand (given "T") wi id #f) ""))))))

; The session's windows' menus moved in to fit them, as tmux's
; menu_resize moves them.
(def %menus-fit!
  (fn (_)
    (def in (fn (_ from size most) (if (< most (+ from size)) (%max 0 (- most size)) from)))
    (unless (null? %menus)
      (List for-each
        (fn (_ w)
          ((fn (_ e)
             (unless (null? e)
               ((fn (_ at)
                  (Vector set! 2
                    (list (in (first at) (List ref 2 at) (%pane-rows)) (in (List ref 1 at) (List ref 3 at) %cols)
                      (List ref 2 at) (List ref 3 at))
                    (rest e)))
                (Vector ref 2 (rest e)))))
           (%by-id (%window-id w) %menus)))
        %windows))))

; KEY typed while menu M shows, as tmux's menu_key takes it: an item's
; key chooses it, Enter the one chosen; Up, Down, k, j, PPage, NPage,
; Home, End, g and G move, over the items that cannot be chosen; Escape,
; C-c, C-g and q close it; another does nothing.
(def %menu-key!
  (fn (_ m key)
    (def items (Vector ref 0 m))
    (def n (List length items))
    (def at (Vector ref 1 m))
    (def old (%max 0 at))
    (def wid (%window-id (%window-at %window)))
    (def takes? (fn (_ i) (%menu-takes? items i)))
    (def is? (fn (_ names) (List any? (fn (_ k) (str=? k key)) names)))
    (def to! (fn (_ i) (Vector set! 1 i m) (%window-touch! wid)))
    ; from I by STEP to one that can be chosen, or to END
    (def onto (fn (self i step end) (if (if (takes? i) #t (= i end)) i (self (+ i step) step end))))
    ; five that can be chosen from I by STEP, or to END
    (def five
      (fn (_ i step end)
        ((fn (self i left)
           (if (if (= left 0) #t (= i end)) i
             ((fn (_ k) (self k (if (takes? k) (- left 1) left))) (+ i step))))
         i 5)))
    (def choose!
      (fn (_ i)
        (match
          ((< i 0) (%set-menu! wid ()))
          ((not (takes? i)) (unless (Vector ref 6 m) (%set-menu! wid ())))
          (#t
            (do (%set-menu! wid ())
                (%on-pane! (Vector ref 7 m) (fn (_) (%run-text! (List ref 4 (List ref i items))))))))))
    (def hit
      ((fn (self i)
         (match ((= i n) ()) ((if (takes? i) (if (null? (List ref 3 (List ref i items))) #f (str=? key (List ref 3 (List ref i items)))) #f) i)
           (#t (self (+ i 1)))))
       0))
    (match
      ((not (null? hit)) (choose! hit))
      ((is? (lit ("Up" "k" "BTab")))
        (to! ((fn (self i) ((fn (_ k) (if (if (takes? k) #t (= k old)) k (self k))) (if (< i 1) (- n 1) (- i 1)))) at)))
      ((is? (lit ("Down" "j")))
        (to! ((fn (self i) ((fn (_ k) (if (if (takes? k) #t (= k old)) k (self k))) (if (= i (- n 1)) 0 (+ i 1)))) at)))
      ((is? (lit ("PPage" "C-b"))) (to! (if (< at 6) 0 (five at -1 0))))
      ((is? (lit ("NPage"))) (to! (onto (if (< (- n 6) at) (- n 1) (five at 1 (- n 1))) -1 0)))
      ((is? (lit ("Home" "g"))) (to! (onto 0 1 (- n 1))))
      ((is? (lit ("End" "G"))) (to! (onto (- n 1) -1 0)))
      ((is? (lit ("Enter"))) (choose! at))
      ((is? (lit ("Escape" "C-c" "C-g" "q"))) (%set-menu! wid ()))
      (#t ()))))

; THEN run with pane ID of the shown window its active one, and the one
; that was active again after, unless THEN made another so, zoomed it or
; left the window.
(def %on-pane!
  (fn (_ id then)
    (def was %active)
    (def s %current)
    (def w %window)
    (if (if (= id was) #t (not (%holds? %tree id))) (then)
      (do (set! %active id)
          (then)
          (when (if (if (obj-same? s %current) (if %done #f (= w %window)) #f) (%holds? %tree was) #f)
            (when (if (= %active id) (not (%zoomed?)) (not (%holds? %tree id))) (set! %active was)))))))

; OPTION's style with GIVEN's colours over it, as tmux lays a menu's.
(def %menu-state
  (fn (_ option given)
    (def base (%option-style option %plain))
    (def s (if (null? given) () (%style-on %plain given base)))
    (if (null? s) base (list (first s) (List ref 1 s) (List ref 2 base)))))
; The ends of a line across a menu with LINES.
(def %menu-joins
  (fn (_ lines)
    (def u (fn (_ a b) (Str8 append (%byte 226) (%byte a) (%byte b))))
    (match
      ((str=? lines "double") (pair (u 149 160) (u 149 163)))
      ((str=? lines "heavy") (pair (u 148 163) (u 148 171)))
      ((str=? lines "simple") (pair "+" "+"))
      ((if (str=? lines "padded") #t (str=? lines "none")) (pair " " " "))
      (#t (pair (u 148 156) (u 148 164))))))

; Menu M drawn over the panes, tmux's screen_write_menu, cut at the
; window's edges, the hidden cursor left on the item chosen, or on the top
; row for none.
(def %draw-menu!
  (fn (_ m)
    (def at (Vector ref 2 m))
    (def cols (List ref 3 at))
    (def lines (Vector ref 4 m))
    (def g (%popup-glyphs (if (str=? lines "none") "padded" lines)))
    (def joins (%menu-joins lines))
    (def styles (Vector ref 5 m))
    (def own (%menu-state "menu-style" (first styles)))
    (def chosen (%menu-state "menu-selected-style" (List ref 1 styles)))
    (def border (%menu-state "menu-border-style" (List ref 2 styles)))
    (def edge (fn (_ c) (list (pair (%sgr border) c))))
    (def across (List repeat (- cols 2) (first (edge (List ref 1 g)))))
    (def line
      (fn (_ item i)
        (if (null? item) (List append (edge (first joins)) across (edge (rest joins)))
          (do (def dim (List ref 5 item))
              (def base (if (if dim #f (= i (Vector ref 1 m))) chosen own))
              (def blank (%blank 1 (%sgr base)))
              (List append (edge (List ref 3 g)) blank
                (%lay (%menu-parts item (if dim (%style-on base "dim" base) base) base) (- cols 4) (first blank))
                blank (edge (List ref 3 g)))))))
    (def rows
      (pair (%box-top g (Vector ref 3 m) border cols)
        ((fn (self items i)
           (if (null? items) (list (List append (edge (List ref 4 g)) across (edge (List ref 5 g))))
             (pair (line (first items) i) (self (rest items) (+ i 1)))))
         (Vector ref 0 m) 0)))
    ((fn (self rows row)
       (unless (if (null? rows) #t (<= (%pane-rows) row))
         (do (%out (Str8 append (%goto row (List ref 1 at)) (%emit (%take (first rows) (- %cols (List ref 1 at))))))
             (self (rest rows) (+ row 1)))))
     rows (first at))
    (%out (Str8 append (%esc "[0m") (%goto (%min (- %rows 1) (+ (first at) (+ 1 (Vector ref 1 m)))) (+ (List ref 1 at) 2))))))

; TEMPLATE with NAME put for its %% or %1, tmux's cmd_template_replace: in
; quotes, a ' written '\'' for %%, a " \ $ ; ~ led by a backslash for %%%.
(def %template
  (fn (_ template name)
    (def n (str-byte-len template))
    (def quoted
      (fn (_ dq)
        (Str8 join ""
          (List map
            (fn (_ c)
              (match
                ((if dq #f (str=? c "'")) "'\\''")
                ((if dq (not (null? (List find (fn (_ x) (str=? x c)) (lit ("\"" "\\" "$" ";" "~"))))) #f) (Str8 append "\\" c))
                (#t c)))
            (%bytes name)))))
    ((fn (self i replaced acc)
       (def b (if (< i n) (ptr-ref (str->ptr template) i 1) 0))
       (def at (fn (_ k) (if (< k n) (ptr-ref (str->ptr template) k 1) 0)))
       (match
         ((<= n i) (Str8 join "" (List reverse acc)))
         ((if (= b 37) (= (at (+ i 1)) 49) #f)
           (if (= (at (+ i 2)) 37) (self (+ i 3) replaced (pair (quoted #t) acc)) (self (+ i 2) replaced (pair name acc))))
         ((if (= b 37) (if (= (at (+ i 1)) 37) (not replaced) #f) #f)
           (if (= (at (+ i 2)) 37) (self (+ i 3) #t (pair (quoted #t) acc)) (self (+ i 2) #t (pair (quoted #f) acc))))
         (#t (self (+ i 1) replaced (pair (%byte b) acc)))))
     0 #f ())))
(def %bytes (fn (_ s) ((fn (self i) (if (= i (str-byte-len s)) () (pair (%byte (ptr-ref (str->ptr s) i 1)) (self (+ i 1))))) 0)))

; TEXT as a paste types it: each newline a carriage return.
(def %typed
  (fn (_ text)
    (def n (str-byte-len text))
    (def s (str-make (+ n 1)))
    (def p (str->ptr s))
    (ptr-call %c-memcpy p (str->ptr text) n)
    (ptr-set! p n 0 1)
    ((fn (self i) (when (< i n) (do (when (= (ptr-ref p i 1) 10) (ptr-set! p i 13 1)) (self (+ i 1))))) 0)
    s))

; --- input for the panes ------------------------------------------------

; Bytes for a pane's program that it has not taken: (FD BUF AT N) each,
; BUF's bytes AT to N-1 still to go, in the order they came.
(def %pending ())

; N bytes at P for the program on FD, after what it has not yet taken: as
; much as it takes now goes at once, and the rest waits for a poll to say
; it can take more.
(def %send!
  (fn (_ fd p n)
    (if (null? (List find (fn (_ w) (= (first w) fd)) %pending))
      ((fn (_ k) (when (< k n) (%wait! fd p k n))) (%put fd p n))
      (%wait! fd p 0 n))))
(def %wait!
  (fn (_ fd p from n)
    (def s (str-make (+ (- n from) 1)))
    (ptr-call %c-memcpy (str->ptr s) (int->ptr (+ (ptr->int p) from)) (- n from))
    (set! %pending (List append %pending (list (list fd s 0 (- n from)))))))
; How many of N bytes at P the program on FD takes without waiting.
(def %put
  (fn (_ fd p n)
    (Sys nonblock! fd)
    (def k (%int (ptr-call %c-write fd p n)))
    (Sys nonblock! fd #f)
    (%max k 0)))

; What waits written to each program READY says can take more, the oldest
; first.
(def %drain!
  (fn (_ ready)
    (set! %pending
      (List fold
        (fn (_ acc w)
          (def fd (first w))
          (if (if (null? (List find (fn (_ x) (= (first x) fd)) acc)) (%ready-for? ready fd (lit out)) #f)
            ((fn (_ at)
               (if (= at (List ref 3 w)) acc (List append acc (list (list fd (List ref 1 w) at (List ref 3 w))))))
             (+ (List ref 2 w)
                (%put fd (int->ptr (+ (ptr->int (str->ptr (List ref 1 w))) (List ref 2 w))) (- (List ref 3 w) (List ref 2 w)))))
            (List append acc (list w))))
        () %pending))))

; N typed bytes at P: each key the popup's while one shows; else runs of
; keys to the active pane, or each a command
; while it is in buffer mode or copy mode; the prefix and its command handled where they
; fall, a key while a question is asked its answer, a key while the
; panes' numbers show taken by them, and a key the root table binds run.
; Keys clear a message.
(def %keys!
  (fn (_ p n)
    (unless (null? %message) (do (set! %message ()) (%draw-status) (set! %touched #t)))
    ((fn (self i from)
       (unless (if %done #t (null? %client))
         (do (def pane (%pane %active))
             (def fd (%pane-fd pane))
             (def flush! (fn (_) (when (< from i) (%send! fd (int->ptr (+ (ptr->int p) from)) (- i from)))))
             (if (= i n)
               (flush!)
               (do (def b (ptr-ref p i 1))
                   (def k (key-read p i n))
                   (def key (first k))
                   (def on (fn (_ next) (self next next)))
                   (def repeats
                     (if (if (= %repeat 0) #t (< %repeat (%micros))) #f
                       ((fn (_ x) (if (null? x) #f (List ref 1 x))) (%bound "prefix" key))))
                   (unless repeats (set! %repeat 0))
                   (match
                     ((not (null? %popup)) (do (flush!) (%popup-key! p i (rest k) key) (on (rest k))))
                     ((if (< 0 %numbers) #f (not (null? (%menu-shown)))) (do (flush!) (%menu-key! (%menu-shown) key) (on (rest k))))
                     ((if (null? %prompt) #f (List ref 4 %prompt)) (on (%edit! p i n)))
                     ((not (null? %prompt))
                       (do (def yes (List ref 3 %prompt))
                           (set! %prompt ())
                           (%draw-status)
                           (set! %touched #t)
                           (when (= b 121) (%answered! yes))
                           (on (rest k))))
                     ((< 0 %numbers)
                       (do (%hide-numbers!)
                           (match
                             ((str=? key (%option "prefix")) (self i i))
                             ((if (< 47 b) (< b 58) #f) (do (%pick! (- b 48)) (on (+ i 1))))
                             (#t (on (rest k))))))
                     (%prefix ((fn (_ table) (set! %prefix #f) (on (%command! p i n table))) %prefix))
                     (repeats (do (flush!) (on (%command! p i n "prefix"))))
                     ((str=? key (%option "prefix")) (do (flush!) (set! %prefix "prefix") (on (rest k))))
                     ((%clock-on? pane)
                       (do (if (null? (%bound "root" key)) (%clock-end! pane)
                             (do (set! %touched #t) (%run-key! key (List ref 2 (%bound "root" key)))))
                           (on (rest k))))
                     ((not (null? (%pane-choose pane))) (do (%choose-key! key) (on (rest k))))
                     ((not (null? (%pane-copy pane)))
                       ((fn (_ c) (%copy-do! (first c)) (on (rest c))) (copy-key p i n %vi)))
                     ((not (null? (%bound "root" key)))
                       (do (flush!) (set! %touched #t) (%run-key! key (List ref 2 (%bound "root" key))) (on (rest k))))
                     ((%cursor-key? p i (rest k) (vt-cursor-keys? (%pane-screen pane)))
                       (do (flush!) (%send! fd (str->ptr (%cursor-key p i (vt-cursor-keys? (%pane-screen pane)))) 3)
                           (on (rest k))))
                     (#t (self (rest k) from))))))))
     0 0)))

; Whether the key at I to NEXT is an arrow, Home or End as the pane's
; program does not read it: ESC [ X when it asked for ESC O X (?1h), or
; ESC O X when it did not.  %cursor-key spells it as it reads it.
(def %cursor-key?
  (fn (_ p i next ss3)
    (if (if (= (- next i) 3) (= (ptr-ref p i 1) 27) #f)
      (if (not (null? (List find (fn (_ x) (= x (ptr-ref p (+ i 2) 1))) (lit (65 66 67 68 72 70)))))
        (if ss3 (= (ptr-ref p (+ i 1) 1) 91) (= (ptr-ref p (+ i 1) 1) 79))
        #f)
      #f)))
(def %cursor-key
  (fn (_ p i ss3)
    (def s (str-make 4))
    (ptr-set! (str->ptr s) 0 27 1)
    (ptr-set! (str->ptr s) 1 (if ss3 79 91) 1)
    (ptr-set! (str->ptr s) 2 (ptr-ref p (+ i 2) 1) 1)
    (ptr-set! (str->ptr s) 3 0 1)
    s))

; --- pane output ----------------------------------------------------------

; A pane's output read and fed to its screen, to be rendered if its window
; is shown; its end, or its program's, removes it.
(def %output!
  (fn (_ p)
    (def at (str->ptr %buf))
    (def got (%int (ptr-call %c-read (%pane-fd p) at 4096)))
    (if (< 0 got)
      (do (ptr-set! at got 0 1) (vt-feed! (vt-now! (%pane-screen p) (Sys now)) (ptr->int at) got) (%moved! got)
          (%pipe-out! (%pane-id p) at got)
          (when (%holds? %tree (%pane-id p)) (set! %touched #t))
          (%name-due! (first (%window-of (%pane-id p)))))
      (when (if (= got 0) #t (%gone? (%pane-pid p)))
        (do (%hook! "pane-exited" (%pane-hook (%window-of (%pane-id p)) (%pane-id p)))
            (%remove! (%pane-id p)))))))

; Bytes fed since the heap was last collected, a round of the loop
; counted as 1024: x collects only when asked, and a server runs for as
; long as its sessions do, idle or not.
(def %fed 0)
(def %collect-every 65536)
(def %moved!
  (fn (_ n)
    (set! %fed (+ %fed n))
    (when (< %collect-every %fed) (do (Heap collect) (set! %fed 0)))))

; Whether a pane's program has ended: waitpid with WNOHANG.
(def %gone? (fn (_ pid) (not (= 0 (%int (ptr-call %c-waitpid pid 0 1))))))

; COMMAND run by /bin/sh in DIR, the server's when nil, with IN, OUT and
; ERR its standard input, output and error, /dev/null for each nil, and
; every descriptor of CLOSE above 2 closed in it, in %env-merged's
; environment with TMUX set as tmux sets it for a job: the socket, the
; server's pid and the session's id, -1 without one, and no TMUX_PANE.
; Answers its pid, or -1.
(def %sh!
  (fn (_ command dir in out err close)
    (def tmux (Str8 append %socket-path "," (%num (Sys getpid)) "," (if (null? %current) "-1" (%num %sid))))
    (def pid (Sys fork))
    (when (= pid 0)
      (do (guard (e (Sys exit 125))
            (do (%env-push!)
                (Sys setenv "TMUX" tmux)
                (Sys unsetenv "TMUX_PANE")
                (def null (File open "/dev/null" (lit rdwr)))
                (Sys dup2 (if (null? in) null in) 0)
                (Sys dup2 (if (null? out) null out) 1)
                (Sys dup2 (if (null? err) null err) 2)
                (List for-each (fn (_ fd) (when (< 2 fd) (Sys close fd))) (pair null close))
                (unless (null? dir) (guard (e ()) (Sys chdir dir)))
                (Sys exec "/bin/sh" (list "-c" command))))
          (Sys exit 127)))
    pid))

; How process PID ended, waitpid with WNOHANG: nil while it runs, else
; (SIGNALLED . N), N its exit status or the signal that ended it.
(def %wstatus ())
(def %ended
  (fn (_ pid)
    (def r (%int (ptr-call %c-waitpid pid (str->ptr %wstatus) 1)))
    (match
      ((= r 0) ())
      ((< r 0) (pair #f 0))
      (#t ((fn (_ raw) (if (= (% raw 128) 0) (pair #f (/ (% raw 65536) 256)) (pair #t (% raw 128))))
           (ptr-ref (str->ptr %wstatus) 0 4))))))

; --- jobs: the shell commands of run-shell, if-shell and #() -------------

; Each job a Vector: 0 its pid; 1 the read end of its standard output, -1
; once that has ended; 2 what it has written, the latest first; 3 HEARD,
; (fn (_ text)) told all it has written each time it writes more, or nil;
; 4 DONE, (fn (_ text ended)) told all it wrote and how it ended, as
; %ended answers, once it has ended and its output with it.
(def %jobs ())

(def %job-fds (fn (_) (List filter (fn (_ fd) (< -1 fd)) (List map (fn (_ j) (Vector ref 1 j)) %jobs))))
(def %job-text (fn (_ j) (Str8 join "" (List reverse (Vector ref 2 j)))))

; COMMAND started in DIR as a job, its standard error with its output when
; ERR, else /dev/null's: answers nil, or what went wrong.
(def %job!
  (fn (_ command dir err heard done)
    (def ends (Sys pipe))
    (def pid (%sh! command dir () (rest ends) (if err (rest ends) ()) (List append (%inherited) (list (first ends) (rest ends)))))
    (Sys close (rest ends))
    (if (< pid 0) (do (Sys close (first ends)) "fork failed")
      (do (Sys nonblock! (first ends))
          (def j (Vector make 5 ()))
          (Vector set! 0 pid j)
          (Vector set! 1 (first ends) j)
          (Vector set! 3 heard j)
          (Vector set! 4 done j)
          (set! %jobs (pair j %jobs))
          ()))))

; What each job wrote, READY says, kept and HEARD told; a job whose output
; has ended and that has ended taken off and DONE told.  Answers whether
; any job wrote or ended.
(def %jobs-heard!
  (fn (_ ready)
    (def news #f)
    (List for-each
      (fn (_ j)
        (def fd (Vector ref 1 j))
        (when (if (< -1 fd) (%ready-for? ready fd (lit in)) #f)
          ((fn (_ got)
             (if (< 0 got)
               (do (Vector set! 2 (pair (str-byte-sub %buf 0 got) (Vector ref 2 j)) j)
                   (set! news #t)
                   (unless (null? (Vector ref 3 j)) ((Vector ref 3 j) (%job-text j))))
               (unless (if (< got 0) (= (Err errno-of got) 35) #f)
                 (do (File close fd) (Vector set! 1 -1 j)))))
           (%int (ptr-call %c-read fd (str->ptr %buf) 4096)))))
      %jobs)
    (List for-each
      (fn (_ j)
        (when (< (Vector ref 1 j) 0)
          ((fn (_ ended)
             (unless (null? ended)
               (do (set! %jobs (List filter (fn (_ x) (not (same? x j))) %jobs))
                   (set! news #t)
                   ((Vector ref 4 j) (%job-text j) ended))))
           (%ended (Vector ref 0 j)))))
      %jobs)
    news))

; Whether a job's output has ended and it has not: the poll kept short
; until it has.
(def %job-ending? (fn (_) (not (null? (List find (fn (_ j) (< (Vector ref 1 j) 0)) %jobs)))))

; TEXT's lines, the last one's newline or none.
(def %lines
  (fn (_ text)
    ((fn (_ xs) (List reverse (if (if (null? xs) #f (= (str-byte-len (first xs)) 0)) (rest xs) xs)))
     (if (= (str-byte-len text) 0) () (List reverse (Str8 split "\n" text))))))

; --- #(COMMAND) ---------------------------------------------------------------

; Each command a format has run: a Vector of 0 its text, 1 the last line
; it wrote, 2 when it last started and 4 when a format last asked for it,
; in seconds since the epoch, and 3 whether it runs.  As tmux keeps them,
; for the server, not a client's.
(def %format-jobs ())
(def %format-heard #f)  ; whether one has written a line since the status lines were drawn
(def %drawing #f)       ; whether a status line is being drawn, not a shell's command expanded
(def %format-news! (fn (_) (if %format-heard (do (set! %format-heard #f) #t) #f)))

; The last whole line TEXT holds, or nil when it has none.
(def %whole-line
  (fn (_ text) ((fn (_ xs) (if (null? (rest xs)) () (first (rest xs)))) (List reverse (Str8 split "\n" text)))))

; #(COMMAND), as tmux expands it: the last line COMMAND has written, empty
; until it has written one.  It starts the first time it is asked for,
; and again when asked for in a later second once it has ended; from the
; shell, whose command has gone before it could write, it is not run.  A
; command not asked for in tmux's hour is forgotten.
(def %format-job
  (fn (_ command)
    (def now (Sys now))
    (def fj (List find (fn (_ x) (str=? (Vector ref 0 x) command)) %format-jobs))
    (def start!
      (fn (_ x)
        (Vector set! 2 now x)
        (when (null? (%job! command (if (null? %current) () %cwd) #f
                       (fn (_ text) ((fn (_ line) (unless (null? line) (do (Vector set! 1 line x) (set! %format-heard #t)))) (%whole-line text)))
                       (fn (_ text ended)
                         (Vector set! 3 #f x)
                         (Vector set! 1 ((fn (_ xs) (if (null? xs) "" (List last xs))) (%lines text)) x)
                         (set! %format-heard #t))))
          (Vector set! 3 #t x))))
    (match
      ((if %asked (not %drawing) #f) "")
      ((null? fj)
        (do (set! %format-jobs
              (pair ((fn (_ x) (Vector set! 0 command x) (Vector set! 1 "" x) (Vector set! 4 now x) (start! x) x) (Vector make 5 #f))
                (List filter (fn (_ x) (if (Vector ref 3 x) #t (< (- now (Vector ref 4 x)) 3600))) %format-jobs)))
            ""))
      (#t
        (do (Vector set! 4 now fj)
            (unless (if (Vector ref 3 fj) #t (= (Vector ref 2 fj) now)) (start! fj))
            (Vector ref 1 fj))))))

; --- pipe-pane's pipes -----------------------------------------------------

; Each pane's pipe: (ID PID WRITE READ), WRITE taking the pane's output to
; its command, READ the command's output to the pane, -1 an end not asked
; for.  A command let go is reaped from %reaping as it ends.
(def %pipes ())
(def %reaping ())

(def %pipe-of (fn (_ id) (List find (fn (_ x) (= (first x) id)) %pipes)))

; The ends of every pipe, -1 left out.
(def %pipe-fds
  (fn (_)
    (List fold (fn (_ acc x) (List append acc (List filter (fn (_ fd) (< -1 fd)) (list (List ref 2 x) (List ref 3 x)))))
      () %pipes)))

; Pane ID's pipe closed, its command let go.
(def %unpipe!
  (fn (_ id)
    (def x (%pipe-of id))
    (unless (null? x)
      (do (List for-each (fn (_ fd) (when (< -1 fd) (File close fd))) (list (List ref 2 x) (List ref 3 x)))
          (set! %pending (List filter (fn (_ w) (not (= (first w) (List ref 2 x)))) %pending))
          (set! %reaping (pair (List ref 1 x) %reaping))
          (set! %pipes (List filter (fn (_ y) (not (eq? y x))) %pipes))))))

; COMMAND run by /bin/sh for pane ID: the pane's output to its standard
; input when OUT, its standard output to the pane when IN, /dev/null for
; the rest.  Answers nil, or what went wrong.
(def %pipe!
  (fn (_ id command in out)
    (def down (if out (Sys pipe) ()))
    (def up (if in (Sys pipe) ()))
    (def ends (List append (if out (list (first down) (rest down)) ()) (if in (list (first up) (rest up)) ())))
    (def pid (%sh! command () (if out (first down) ()) (if in (rest up) ()) () (List append (%inherited) ends)))
    (match
      ((< pid 0) (do (List for-each (fn (_ fd) (Sys close fd)) ends) "fork failed"))
      (#t
        (do (when out (do (Sys close (first down)) (Sys nonblock! (rest down))))
            (when in (do (Sys close (rest up)) (Sys nonblock! (first up))))
            (set! %pipes (pair (list id pid (if out (rest down) -1) (if in (first up) -1)) %pipes))
            ())))))

; Pane ID's N output bytes at P to its pipe's command, what it does not take
; now waiting for a poll; the pipe closed when the command no longer reads.
(def %pipe-out!
  (fn (_ id p n)
    (def x (%pipe-of id))
    (unless (if (null? x) #t (< (List ref 2 x) 0))
      ((fn (_ fd)
         (if (not (null? (List find (fn (_ w) (= (first w) fd)) %pending))) (%wait! fd p 0 n)
           (do (Sys nonblock! fd)
               ((fn (_ k)
                  (match
                    ((< k 0) (if (= (Err errno-of k) 32) (%unpipe! id) (%wait! fd p 0 n)))
                    ((< k n) (%wait! fd p k n))
                    (#t ())))
                (%int (ptr-call %c-write fd p n))))))
       (List ref 2 x)))))

; Pane ID's master, whichever session holds it; nil when it is gone.
(def %master-of
  (fn (_ id)
    (%stash!)
    ((fn (_ p) (if (null? p) () (%pane-fd p)))
     (List find (fn (_ p) (= (%pane-id p) id))
       %store-panes))))

; What each pipe's command wrote, READY says, sent to its pane; a pipe
; whose command has ended or stopped writing closed; the commands let go
; reaped as they end.
(def %pipes-heard!
  (fn (_ ready)
    (List for-each
      (fn (_ x)
        (def id (first x))
        (def fd (List ref 3 x))
        (match
          ((if (< -1 fd) (%ready-for? ready fd (lit in)) #f)
            ((fn (_ got master)
               (if (if (< 0 got) (not (null? master)) #f) (%send! master (str->ptr %buf) got) (%unpipe! id)))
             (%int (ptr-call %c-read fd (str->ptr %buf) 4096)) (%master-of id)))
          ((< fd 0) (when (%gone? (List ref 1 x)) (do (%unpipe! id) (set! %reaping (List filter (fn (_ q) (not (= q (List ref 1 x)))) %reaping)))))
          (#t ())))
      %pipes)
    (set! %reaping (List filter (fn (_ pid) (not (%gone? pid))) %reaping))))

; What the pipes are polled for: a command's output, and room for what
; waits for a command.
(def %pipe-polls
  (fn (_)
    (List fold
      (fn (_ acc x)
        (def w (List ref 2 x))
        (def r (List ref 3 x))
        (List append acc
          (if (< r 0) () (list (pair r (list (lit in)))))
          (if (if (< w 0) #t (null? (List find (fn (_ v) (= (first v) w)) %pending))) () (list (pair w (list (lit out)))))))
      () %pipes)))

; --- clients and the message log ---------------------------------------------

; What each client is, (CLIENT NAME PID TTY TERM UTF8): its name, tmux's,
; the terminal it runs on or "client-PID" without one; its TERM, and
; whether its locale is UTF-8's, as LC_ALL, LC_CTYPE or LANG says.
(def %clients ())
(def %known!
  (fn (_ c tty pid given)
    (def env (List map %env-entry given))
    (def value (fn (_ name) ((fn (_ e) (if (null? e) "" (List ref 1 e))) (%env-find env name))))
    (def locale
      ((fn (self names) (match ((null? names) "") ((< 0 (str-byte-len (value (first names)))) (value (first names))) (#t (self (rest names)))))
       (list "LC_ALL" "LC_CTYPE" "LANG")))
    (def up (Str8 upcase locale))
    (set! %clients
      (pair (list c (if (= (str-byte-len tty) 0) (Str8 append "client-" pid) tty) pid tty (value "TERM")
              (if (null? (Str8 index-of "UTF-8" up)) (not (null? (Str8 index-of "UTF8" up))) #t))
        (%without c %clients)))))
(def %client-name (fn (_ c) ((fn (_ k) (if (null? k) "" (first k))) (%of c %clients))))
(def %client-field (fn (_ i) (if (null? %client) "" ((fn (_ k) (if (null? k) "" (List ref i k))) (%of %client %clients)))))

; The session each client was shown before the one it shows, (CLIENT .
; SESSION), for switch-client -l.
(def %last-sessions ())

; The client a command is for, as tmux finds its current client: the
; session's own, else the client of the session used last that has one;
; nil for none.
(def %current-client
  (fn (_)
    (if (not (null? %client)) %client
      ((fn (_ s) (if (null? s) () (%record-client s)))
       (List find (fn (_ s) (not (null? (%record-client s)))) (List reverse %sessions))))))

; switch-client: the client -c names, or the current one, shown the
; session -t names, at its window when one is named, or with NEXT,
; PREVIOUS or LAST the session after its own in name order, before it,
; or the one it showed before; with -T the key table its next key is
; looked up in.  Answers nil, or tmux's message.
(def %switch-client!
  (fn (_ flags next previous last)
    (def named (command-flag flags "c"))
    (def target (command-flag flags "t"))
    (def table (command-flag flags "T"))
    (def c
      (if (null? named) (%current-client)
        ((fn (_ k) (if (null? k) () (first k)))
         (List find (fn (_ k) (if (str=? (List ref 1 k) named) #t (str=? (List ref 3 k) named))) %clients))))
    (def from (if (null? c) () (%session-of c)))
    (def ring
      (fn (_ step)
        (def names (%by-name))
        (def after ((fn (self xs) (if (null? xs) () (if (obj-same? (first xs) from) (rest xs) (self (rest xs))))) (if step names (List reverse names))))
        (if (null? after) (first (if step names (List reverse names))) (first after))))
    (match
      ((null? c) (if (null? named) "no current client" (Str8 append "can't find client: " named)))
      ((not (null? table))
        (if (if (str=? table "root") #f (null? (%bound-table table))) (Str8 append "table " table " doesn't exist")
          (do (%enter! from) (set! %prefix (if (str=? table "root") #f table)) (%draw-status) (set! %touched #t) ())))
      (last
        ((fn (_ s) (if (if (null? s) #t (null? (List find (fn (_ x) (obj-same? x s)) %sessions))) "can't find last session"
                     (%switch! c from s ())))
         (%of c %last-sessions)))
      ((if next #t previous) (%switch! c from (ring next) ()))
      ; the target's pane made its window's active one, the window's zoom
      ; kept with -Z
      (#t
        ((fn (_ r)
           (if (str? r) r
             ((fn (_ x) (if (str? x) x (%switch-pane! (List ref 2 r) (not (null? (command-flag flags "Z"))))))
              (%switch! c from (first r) (if (null? (Str8 index-of ":" (if (null? target) "" target))) () (List ref 1 r))))))
         (%find (lit session) target from))))))
; Pane ID made the shown window's active pane, when it holds it, as
; switch-client makes a target's; its zoom put back first, and again
; after when KEEP.
(def %switch-pane!
  (fn (_ id keep)
    (unless (if (null? id) #t (if (= id %active) #t (not (%holds? %tree id))))
      (do (def zoomed (if keep (%zoomed?) #f))
          (%unzoom!)
          (%activate! id)
          (when zoomed (%zoom!))
          (%name-due! %window)
          (set! %touched #t)))
    ()))

; Client C, shown session FROM, shown session TO instead, at window WI
; when it is given, its size kept: TO's own client sent away, as attach
; sends it, for a session has one client.
(def %switch!
  (fn (_ c from to wi)
    (%enter! from)
    (%flush!)
    (def cols %cols)
    (def rows %rows)
    (unless (obj-same? from to)
      (do (set! %client ()) (set! %prefix #f) (%popup-close!)
          (%enter! to)
          (unless (null? %client) (%detach! (Str8 append "[detached (from session " %name ")]")))
          (set! %client c)
          (set! %cols cols) (set! %rows rows)
          (set! %last-sessions (pair (pair c from) (%without c %last-sessions)))
          (%used! %current)))
    (unless (null? wi) (%select! wi))
    (%redraw!)
    (%settle!)
    (unless (obj-same? from to) (%hook! "client-session-changed" (%session-hook)))
    ()))

; list-clients' and list-commands' lines, tmux's.
(def %list-clients-format
  "#{client_name}: #{session_name} [#{client_width}x#{client_height} #{client_termname}] #{?client_flags,(,}#{client_flags}#{?client_flags,),}")
(def %list-commands-format
  "#{command_list_name}#{?command_list_alias, (#{command_list_alias}),} #{command_list_usage}")

; Command NAME's line, TEMPLATE expanded with its name, alias and usage.
(def %command-line
  (fn (_ name template)
    (def look (if (null? %current) (%look () ()) (%look (%window-at %window) %active)))
    (format-expand template
      (fn (_ n)
        (match
          ((str=? n "command_list_name") name)
          ((str=? n "command_list_alias") ((fn (_ a) (if (null? a) "" a)) (command-alias name)))
          ((str=? n "command_list_usage") (command-usage name))
          (#t (look n)))))))

; LINES written for the shell that asked, or shown over the pane.
(def %print-lines!
  (fn (_ lines)
    (match
      ((null? lines) ())
      ((if %asked #t (null? %current)) (List for-each %said! lines))
      (#t (%show-lines! lines)))))

; The server's messages, tmux's message log: each command run and each
; message shown or sent, (TIME . TEXT), the newest first, message-limit's
; kept.
(def %messages ())
(def %log!
  (fn (_ text)
    (def limit (%option "message-limit"))
    (set! %messages
      ((fn (self xs k) (if (if (null? xs) #t (< k 1)) () (pair (first xs) (self (rest xs) (- k 1)))))
       (pair (pair (Sys now) text) %messages) limit))))
(def %clock (fn (_ t) (format-time "%H:%M" (Date local t))))

; The key whose binding is running, or nil; a prompt's answer runs as the
; key that asked for it.
(def %runner ())

; COMMAND, run for client C or for nil, logged as tmux logs it: by the
; client that sent it, or the key of the attached client's that ran it,
; or by none.
(def %log-command!
  (fn (_ c command)
    (def text (command-print (list command)))
    (match
      ((not (null? c)) (%log! (Str8 append (%client-name c) " command: " text)))
      ((if (null? %runner) #t (null? %client)) (%log! (Str8 append "command: " text)))
      (#t (%log! (Str8 append (%client-name %client) " key " %runner ": " text))))))

; --- commands from the shell ------------------------------------------------

; Whether the command running came from the shell, and what it has for
; the shell's standard output, the latest first: a line, or (BYTES) for
; bytes written as they are, with no newline after.
(def %asked #f)
(def %asker ())   ; the client the command running came from, or nil
(def %said ())
(def %said! (fn (_ line) (set! %said (pair line %said))))
(def %said-bytes! (fn (_ bytes) (set! %said (pair (list bytes) %said))))

; list-windows' and list-panes' lines, tmux's.
(def %list-windows-format
  "#{window_index}: #{window_name}#{window_raw_flags} (#{window_panes} panes) [#{window_width}x#{window_height}] [layout #{window_layout}] #{window_id}#{?window_active, (active),}")
(def %list-windows-all
  "#{session_name}:#{window_index}: #{window_name}#{window_raw_flags} (#{window_panes} panes) [#{window_width}x#{window_height}] ")
(def %pane-line
  "[#{pane_width}x#{pane_height}] [history #{history_size}/#{history_limit}, #{history_bytes} bytes] #{pane_id}#{?pane_active, (active),}#{?pane_dead, (dead),}")
(def %list-panes-format (Str8 append "#{pane_index}: " %pane-line))
(def %list-panes-session (Str8 append "#{window_index}.#{pane_index}: " %pane-line))
(def %list-panes-all (Str8 append "#{session_name}:#{window_index}.#{pane_index}: " %pane-line))

; The sessions in name order, as tmux sorts them.
(def %by-name
  (fn (_)
    (%stash!)
    (def before? (fn (_ a b) (< (%int (ptr-call %c-strcmp (str->ptr (%record-name a)) (str->ptr (%record-name b)))) 0)))
    (List fold
      (fn (_ acc s)
        ((fn (self xs) (match ((null? xs) (list s)) ((before? s (first xs)) (pair s xs)) (#t (pair (first xs) (self (rest xs))))))
         acc))
      () %sessions)))

; F run in each session, entered, in name order.
(def %each-session! (fn (_ f) (List for-each (fn (_ s) (%enter! s) (%save-window!) (f)) (%by-name))))

; Pane ID made window WI's active pane, the window not shown: put back
; from a zoom first, as tmux's select-pane does.
(def %activate-in!
  (fn (_ wi id)
    (def w (%window-at wi))
    (unless (= id (List ref 2 w))
      (do (%window-set! wi 2 id)
          (set! %recent (pair id (List filter (fn (_ x) (not (= x id))) %recent)))
          (when (List ref 7 w) (do (%window-set! wi 7 #f) (%place! (%window-at wi))))
          (%name-due! wi)))))

; send-keys' arguments as bytes for a pane, as tmux reads them, each a
; list of numbers: a key's name for its bytes, else its text; with
; LITERAL, each its text; with HEX, each a byte in hexadecimal, one that
; is not passed over.
(def %key-words
  (fn (_ args literal hex)
    (List map
      (fn (_ a)
        (match
          (hex ((fn (_ k) (if (if (null? k) #t (< 255 k)) () (list k))) (%hex a)))
          (literal (key-text-bytes a))
          (#t ((fn (_ k) (if (null? k) (key-text-bytes a) (key-bytes k))) (key-name a)))))
      args)))

; TEXT's hexadecimal digits, a leading 0x let be, as a number; nil when it
; holds another character or none.
(def %hex
  (fn (_ text)
    (def t (if (%prefix? "0x" text) (Str8 sub 2 (- (Str8 length text) 2) text) text))
    (def n (str-byte-len t))
    ((fn (self i acc)
       (if (= i n) (if (= n 0) () acc)
         ((fn (_ c)
            (match
              ((if (< 47 c) (< c 58) #f) (self (+ i 1) (+ (* acc 16) (- c 48))))
              ((if (< 96 c) (< c 103) #f) (self (+ i 1) (+ (* acc 16) (- c 87))))
              ((if (< 64 c) (< c 71) #f) (self (+ i 1) (+ (* acc 16) (- c 55))))
              (#t ())))
          (ptr-ref (str->ptr t) i 1))))
     0 0)))

; A key's BYTES as the pane's program reads an arrow, Home or End: SS3
; when it asked for them so (?1h), as a typed one is sent.
(def %cursor-mode
  (fn (_ bytes ss3)
    (if (if (= (List length bytes) 3)
          (if (= (first bytes) 27)
            (if (= (List ref 1 bytes) (if ss3 91 79)) (List any? (fn (_ x) (= x (List ref 2 bytes))) (lit (65 66 67 68 72 70))) #f)
            #f)
          #f)
      (list 27 (if ss3 79 91) (List ref 2 bytes))
      bytes)))

; BYTES, a list of numbers, sent to the program on FD, a NUL as any other.
(def %send-bytes!
  (fn (_ fd bytes)
    (def n (List length bytes))
    (def s (str-make (+ n 1)))
    ((fn (self i bs) (unless (null? bs) (do (ptr-set! (str->ptr s) i (first bs) 1) (self (+ i 1) (rest bs))))) 0 bytes)
    (%send! fd (str->ptr s) n)))

; The options of SCOPE, session, window or server, in name order: x-tmux's
; window options are clock-mode-*, mode-keys, menu-*, popup-* and window-status-*, and it has no
; server's.
(def %sorted-options
  (fn (_ scope)
    (def window?
      (fn (_ name) (List any? (fn (_ p) (%prefix? p name)) (lit ("clock-mode-" "menu-" "mode-keys" "popup-" "window-status")))))
    (def server? (fn (_ name) (str=? name "message-limit")))
    (List filter
      (fn (_ s)
        (match
          ((eq? scope (lit window)) (window? (first s)))
          ((eq? scope (lit session)) (if (window? (first s)) #f (not (server? (first s)))))
          (#t (server? (first s)))))
      %option-specs)))

; Option NAME's line as show-options writes it: its name and its value,
; quoted as tmux quotes a word; with BARE, its value alone, as it is.
(def %option-line
  (fn (_ name bare)
    (def v ((fn (_ x) (if (str? x) x (%num x))) (%option name)))
    (if bare v (Str8 append name " " (%quote-word v)))))

; TEXT as a word tmux reads back as TEXT: '' for none; in "..." when it
; holds a space or one of # ' ; $ { } %, in '...' when it holds a ", with
; \ before a " or $ inside "...", and a lone such character or a leading ~
; after a backslash; a backslash doubled, a tab \t, a newline \n and
; another control character \ and its octal.
(def %quote-word
  (fn (_ text)
    (def n (str-byte-len text))
    (def at (fn (_ i) (ptr-ref (str->ptr text) i 1)))
    (def holds? (fn (_ cs) ((fn (self i) (if (= i n) #f (if (List any? (fn (_ c) (= c (at i))) cs) #t (self (+ i 1))))) 0)))
    (def mark (match ((holds? (lit (32 35 39 59 36 123 125 37))) "\"") ((holds? (lit (34))) "'") (#t "")))
    (def tilde (if (< 0 n) (= (at 0) 126) #f))
    (def escaped
      ((fn (self i acc)
         (if (= i n) (Str8 join "" (List reverse acc))
           ((fn (_ c)
              (self (+ i 1)
                (pair
                  (match
                    ((= c 92) "\\\\")
                    ((= c 9) "\\t")
                    ((= c 10) "\\n")
                    ((if (str=? mark "\"") (if (= c 34) #t (= c 36)) #f) (Str8 append "\\" (%byte c)))
                    ((if (< c 32) #t (= c 127)) (Str8 append "\\" (%octal c)))
                    (#t (%byte c)))
                  acc)))
            (at i))))
       0 ()))
    (match
      ((= n 0) "''")
      ((if (= n 1) (if (not (= (at 0) 32)) (if tilde #t (< 0 (Str8 length mark))) #f) #f) (Str8 append "\\" text))
      (#t (Str8 append mark (if tilde "\\" "") escaped mark)))))
(def %octal
  (fn (_ c) (Str8 append (%num (>> c 6)) (%num (& (>> c 3) 7)) (%num (& c 7)))))

; Window W's layout as tmux 3.8 writes window_layout: TREE's cells as
; JSON, each its type (h, v or p), size and place; a container its cells;
; a pane whether it is the active one, else its place among the panes
; active before it, its number and its id.
(def %layout-json
  (fn (_ w tree)
    (def active (List ref 2 w))
    (def order (List ref 8 w))
    (def before (List filter (fn (_ x) (if (= x active) #f (not (null? (List find (fn (_ y) (= x y)) order))))) %recent))
    (def cell
      (fn (self t row col)
        (def shape (first t))
        (def head
          (Str8 append "{\"t\":\"" (if (eq? shape (lit pane)) "p" (symbol->str shape)) "\",\"w\":" (%num (List ref 1 t))
            ",\"h\":" (%num (List ref 2 t)) ",\"x\":" (%num col) ",\"y\":" (%num row)))
        (if (eq? shape (lit pane))
          ((fn (_ id)
             (def l ((fn (self xs i) (match ((null? xs) ()) ((= (first xs) id) i) (#t (self (rest xs) (+ i 1))))) before 0))
             (Str8 append head (match ((= id active) ",\"a\":true") ((null? l) "") (#t (Str8 append ",\"l\":" (%num l))))
               ",\"i\":" (%num (%index-of id order)) ",\"I\":\"%" (%num id) "\"}"))
           (List ref 3 t))
          (Str8 append head ",\"c\":["
            (Str8 join ","
              (List reverse
                (rest
                  (List fold
                    (fn (_ acc c)
                      (def at (first acc))
                      (pair (+ at (+ (if (eq? shape (lit h)) (List ref 1 c) (List ref 2 c)) 1))
                            (pair (if (eq? shape (lit h)) (self c row at) (self c at col)) (rest acc))))
                    (pair (if (eq? shape (lit h)) col row) ()) (List ref 3 t)))))
            "]}"))))
    (Str8 append "{\"V\":2,\"L\":" (cell tree 0 0) "}")))

; A command line from the shell: TMUX, TMUX_PANE, the shell's directory
; and the command's words, split at ASCII's unit separator, as
; tmux/client sends them.  Run in the session tmux would find for it, its
; lines written for the shell's output, and the client sent away with
; tmux's status and message.  Before the first session is made, as when
; a command a file runs calls back, it runs in none, as the file's do.
(def %shell-command!
  (fn (_ c text)
    (def fields (Str8 split (%byte 31) text))
    (def parsed (command-words (rest (rest (rest (rest (rest fields)))))))
    (def base (%best (first fields) (List ref 1 fields)))
    (set! %cwds (pair (pair c (List ref 2 fields)) %cwds))
    (%known! c (List ref 3 fields) (List ref 4 fields) ())
    (match
      ((not (first parsed)) (%leave! c 1 (List ref 1 parsed)))
      ((null? %sessions) (%run-for! c () (List ref 1 parsed) ()))
      ((null? base) (%leave! c 1 "no current session"))
      (#t (%run-for! c base (List ref 1 parsed) ())))))

; The directory each shell's command came from, (CLIENT . DIRECTORY), and
; the status a run-shell has given one to leave with, (CLIENT . STATUS).
(def %cwds ())
(def %statuses ())
(def %of (fn (_ c xs) ((fn (_ x) (if (null? x) () (rest x))) (List find (fn (_ x) (eq? (first x) c)) xs))))
(def %without (fn (_ c xs) (List filter (fn (_ x) (not (eq? (first x) c))) xs)))

; COMMANDS run for the client C, or for a key, the prompt or a file when C
; is nil, each in the session BASE: what each prints written for C, and C
; sent away with tmux's status and the first command's message that went
; wrong, or for nil, that message on the status line.  With KEEP, (fn (_
; wrong)), a file's commands run: each message KEEP's and the run going
; on, and KEEP told #t at the end in the place of C.  A command that waits
; on a channel (wait-for) parks the run, (C BASE COMMANDS KEEP) with the
; commands after it; one that runs a shell command (run-shell, if-shell,
; source-file's commands) parks it on its job, to go on once that ends.
; A command may be a function, run in its place: a job's ending, or a
; file's line, or a hook's formats.  A command that works sets off
; after-NAME, and the hooks a command sets off run next, before the
; commands after it.  Without a session that is still there, none is
; entered.
(def %run-for!
  (fn (self c base commands keep)
    (def live (if (null? base) #f (not (null? (List find (fn (_ s) (obj-same? s base)) %sessions)))))
    (if live (%enter! base) (do (%stash!) (set! %current ())))
    (set! %asked (not (null? c)))
    (set! %asker c)
    (match
      ((if (null? commands) #t (if (null? c) (if (null? %current) #f %done) #f)) (if (null? keep) (%finish! c ()) (do (set! %asked #f) (keep #t))))
      (#t
        ((fn (_ command)
           (unless (procedure? command) (%log-command! c command))
           (def w (if (procedure? command) (command) (%run! command)))
           (unless (if (str? w) #t (procedure? command)) (%hook! (Str8 append "after-" (first command)) ()))
           (def fired (%take-fired!))
           (def next (List append fired (rest commands)))
           (match
             ((null? w) (self c base next keep))
             ((str? w) (if (null? keep) (do (set! %fired fired) (%finish! c w)) (do (keep w) (self c base next keep))))
             ((eq? (first w) (lit then)) (self c base (List append (List ref 1 w) next) keep))
             ((eq? (first w) (lit job))
               (do (unless (null? c) (%tell! c))
                   (set! %asked #f)
                   ((fn (_ wrong) (unless (null? wrong) (if (null? keep) (%finish! c wrong) (do (keep wrong) (self c base next keep)))))
                    ((List ref 1 w) (list c base next keep)))))
             (#t (%park! (List ref 1 w) (List ref 2 w) (list c base next keep)))))
         (first commands))))))
(def %finish!
  (fn (_ c wrong)
    (set! %asked #f)
    (set! %asker ())
    (if (null? c)
      (unless (if (null? wrong) #t (null? %current)) (%say! wrong))
      (do (%tell! c)
          (when (%live? c)
            (%leave! c (if (null? wrong) ((fn (_ n) (if (null? n) 0 n)) (%of c %statuses)) 1) (if (null? wrong) "" wrong)))
          (unless (null? %current) (%settle!))))))
; What the commands run for C have printed, sent to it.
(def %tell!
  (fn (_ c)
    (unless (if (null? %said) #t (not (%live? c)))
      (proto-send-text! (proto-fd c) 79
        (Str8 join "" (List map (fn (_ s) (if (str? s) (Str8 append s "\n") (first s))) (List reverse %said)))))
    (set! %said ())))

; --- wait-for's channels ----------------------------------------------------

; A run parked is (CLIENT BASE COMMANDS KEEP), as %run-for! takes it.
(def %woken ())    ; the channels signalled while none waited
(def %waiting ())  ; the runs waiting on a channel, each (CHANNEL . RUN)
(def %locks ())    ; the channels locked, each (CHANNEL . RUNS), the runs waiting to lock it in turn
(def %due ())      ; the runs woken, to go on once the loop has heard its clients

; RUN parked on CHANNEL, to lock it when LOCK: what it has printed so far
; sent to its client.
(def %park!
  (fn (_ channel lock run)
    (unless (null? (first run)) (%tell! (first run)))
    (set! %asked #f)
    (if lock
      (set! %locks (List map (fn (_ l) (if (str=? (first l) channel) (pair channel (List append (rest l) (list run))) l)) %locks))
      (set! %waiting (List append %waiting (list (pair channel run)))))))

; wait-for, as tmux runs it: -S wakes the runs waiting on CHANNEL, or
; keeps the signal for the next when none waits; -L locks it, or waits
; for it; -U hands it to the next run waiting to lock it, or unlocks it;
; and with none, waits for -S.  Answers nil, tmux's message, or (wait
; CHANNEL LOCK) for a run to wait.
(def %wait-for
  (fn (_ channel signal lock unlock)
    (def named (fn (_ x) (str=? (first x) channel)))
    (def held (List find named %locks))
    (match
      (signal
        ((fn (_ woken)
           (if (null? woken)
             (when (null? (List find (fn (_ x) (str=? x channel)) %woken)) (set! %woken (pair channel %woken)))
             (do (set! %waiting (List filter (fn (_ x) (not (named x))) %waiting))
                 (set! %due (List append %due (List map rest woken)))))
           ())
         (List filter named %waiting)))
      (unlock
        (match
          ((null? held) (Str8 append "channel " channel " not locked"))
          ((null? (rest held)) (do (set! %locks (List filter (fn (_ x) (not (named x))) %locks)) ()))
          (#t (do (set! %locks (List map (fn (_ l) (if (named l) (pair channel (rest (rest l))) l)) %locks))
                  (set! %due (List append %due (list (first (rest held)))))
                  ()))))
      (lock (if (null? held) (do (set! %locks (pair (list channel) %locks)) ()) (list (lit wait) channel #t)))
      ((not (null? (List find (fn (_ x) (str=? x channel)) %woken)))
        (do (set! %woken (List filter (fn (_ x) (not (str=? x channel))) %woken)) ()))
      (#t (list (lit wait) channel #f)))))

; --- the environment ---------------------------------------------------------

; The global environment, and the session's in %env: (NAME VALUE HIDDEN)
; each in name order, VALUE nil for one to be taken from a new process's
; (setenv -r), HIDDEN for one kept from them (-h).  The global one is the
; server's as it starts.  A session's takes update-environment's names
; from the client that makes it or attaches to it, those the client does
; not have to be taken away; the names are tmux 3.8a's default, which
; x-tmux does not let be set.
(def %env-global ())
(def %update-environment
  (lit ("DISPLAY" "KRB5CCNAME" "MSYSTEM" "SSH_ASKPASS" "SSH_AUTH_SOCK" "SSH_AGENT_PID" "SSH_CONNECTION"
        "WAYLAND_DISPLAY" "WINDOWID" "XAUTHORITY" "XDG_CURRENT_DESKTOP" "XDG_SESSION_DESKTOP" "XDG_SESSION_TYPE")))

; NAME=VALUE as (NAME VALUE #f), split at its first =.
(def %env-entry
  (fn (_ text)
    (def n (str-byte-len text))
    ((fn (self i)
       (match
         ((= i n) (list text "" #f))
         ((= (str-byte-ref text i) 61) (list (str-byte-sub text 0 i) (str-byte-sub text (+ i 1) (- n (+ i 1))) #f))
         (#t (self (+ i 1)))))
     0)))
(def %env-find (fn (_ env name) (List find (fn (_ e) (str=? (first e) name)) env)))
(def %env-unset (fn (_ env name) (List filter (fn (_ e) (not (str=? (first e) name))) env)))
(def %env-set
  (fn (_ env name value hidden)
    (def before? (fn (_ e) (< (%int (ptr-call %c-strcmp (str->ptr (first e)) (str->ptr name))) 0)))
    (List append (List filter before? env) (list (list name value hidden))
      (List filter (fn (_ e) (if (before? e) #f (not (str=? (first e) name)))) env))))

; ENV with update-environment's names as GIVEN has them, NAME=VALUE each.
(def %env-update
  (fn (_ env given)
    (def entries (List map %env-entry given))
    (List fold (fn (_ acc name) ((fn (_ e) (%env-set acc name (if (null? e) () (List ref 1 e)) #f)) (%env-find entries name)))
      env %update-environment)))

; The environment a process started now gets: the global one with the
; session's over it, none of a session when none is entered.
(def %env-merged
  (fn (_)
    (List fold (fn (_ acc e) (%env-set acc (first e) (List ref 1 e) (List ref 2 e))) %env-global
      (if (null? %current) () %env))))

; In a process just forked, its environment made %env-merged's: every
; variable taken away, and those neither to be taken nor hidden set.
(def %env-push!
  (fn (_)
    (def given (%env-merged))
    (List for-each (fn (_ text) (Sys unsetenv (first (%env-entry text)))) (Sys environ))
    (List for-each (fn (_ e) (unless (if (null? (List ref 1 e)) #t (List ref 2 e)) (Sys setenv (first e) (List ref 1 e)))) given)))

; show-environment's lines for ENV, as tmux writes them: NAME's or every
; variable's, of those HIDDEN or not as asked; NAME=VALUE, or -NAME for
; one to be taken away; with SHELL, as sh commands to set or unset them.
; Answers nil, or tmux's message for a NAME not there.
(def %show-env
  (fn (_ env name hidden shell)
    (def line
      (fn (_ e)
        (match
          ((if shell (null? (List ref 1 e)) #f) (Str8 append "unset " (first e) ";"))
          (shell (Str8 append (first e) "=\"" (%sh-escaped (List ref 1 e)) "\"; export " (first e) ";"))
          ((null? (List ref 1 e)) (Str8 append "-" (first e)))
          (#t (Str8 append (first e) "=" (List ref 1 e))))))
    (def shown? (fn (_ e) (if (List ref 2 e) hidden (not hidden))))
    (if (null? name)
      (do (List for-each (fn (_ e) (when (shown? e) (%said! (line e)))) env) ())
      ((fn (_ e) (match ((null? e) (Str8 append "unknown variable: " name)) ((shown? e) (do (%said! (line e)) ())) (#t ())))
       (%env-find env name)))))

; TEXT for sh's "...": a $, `, " or backslash after a backslash.
(def %sh-escaped
  (fn (_ text)
    (def n (str-byte-len text))
    ((fn (self i acc)
       (if (= i n) (Str8 join "" (List reverse acc))
         ((fn (_ b) (self (+ i 1) (pair (Str8 append (if (if (= b 36) #t (if (= b 96) #t (if (= b 34) #t (= b 92)))) "\\" "")
                                         (str-byte-sub text i 1))
                                    acc)))
          (str-byte-ref text i))))
     0 ())))

; set-environment's change to ENV for NAME, as tmux makes it: -u takes it
; out, -r marks it to be taken away, else it is set to VALUE, hidden when
; HIDDEN.  Answers (#t . ENV), or tmux's message.
(def %env-change
  (fn (_ env name value unset remove hidden)
    (def n (str-byte-len name))
    (match
      ((= n 0) "empty variable name")
      (((fn (self i) (if (= i n) #f (if (= (str-byte-ref name i) 61) #t (self (+ i 1))))) 0) "variable name contains =")
      ((if unset (not (null? value)) #f) "can't specify a value with -u")
      (unset (pair #t (%env-unset env name)))
      ((if remove (not (null? value)) #f) "can't specify a value with -r")
      (remove (pair #t (%env-set env name () #f)))
      ((null? value) "no value specified")
      (#t (pair #t (%env-set env name value hidden))))))

; --- hooks -----------------------------------------------------------------

; tmux 3.8a's hooks, those of a session and those of a window or pane, in
; its order.  x-tmux sets off after-NAME after each command NAME that
; worked, and session-created, session-closed, session-renamed,
; window-linked, window-unlinked, window-renamed, pane-exited,
; client-attached and client-detached; the others may be set, and never
; go off.
(def %session-hooks
  (lit ("after-bind-key" "after-capture-pane" "after-copy-mode" "after-display-message" "after-display-panes"
        "after-kill-pane" "after-list-buffers" "after-list-clients" "after-list-keys" "after-list-panes"
        "after-list-sessions" "after-list-windows" "after-load-buffer" "after-lock-server" "after-new-session"
        "after-new-window" "after-paste-buffer" "after-pipe-pane" "after-refresh-client" "after-rename-session"
        "after-rename-window" "after-resize-pane" "after-resize-window" "after-save-buffer" "after-select-layout"
        "after-select-pane" "after-select-window" "after-send-keys" "after-set-buffer" "after-set-environment"
        "after-set-hook" "after-set-option" "after-show-environment" "after-show-messages" "after-show-options"
        "after-split-window" "after-swap-window" "after-unbind-key" "alert-activity" "alert-bell" "alert-silence"
        "client-active" "client-attached" "client-created" "client-closed" "client-detached" "client-focus-in"
        "client-focus-out" "client-resized" "client-session-changed" "client-light-theme" "client-dark-theme"
        "command-error" "marked-pane-changed" "session-closed" "session-created" "session-added-to-group"
        "session-renamed" "session-removed-from-group" "session-window-changed" "window-linked" "window-unlinked")))
(def %window-hooks
  (lit ("pane-activity" "pane-bell" "pane-command-finished" "pane-command-started" "pane-created" "pane-died"
        "pane-exited" "pane-focus-in" "pane-focus-out" "pane-mode-changed" "pane-mode-entered" "pane-mode-exited"
        "pane-moved" "pane-prompt-closed" "pane-prompt-opened" "pane-resized" "pane-set-clipboard"
        "pane-shell-prompt" "pane-title-changed" "window-created" "window-closed" "window-layout-changed"
        "window-pane-changed" "window-renamed" "window-resized" "window-unzoomed" "window-zoomed")))

; The hooks set, (NAME . ENTRIES), ENTRIES ((INDEX COMMANDS) ...) in index
; order: one table, whichever of -g, -w, -p or a target sets them.
(def %hooks ())
(def %hook-entries (fn (_ name) ((fn (_ h) (if (null? h) () (rest h))) (List find (fn (_ h) (str=? (first h) name)) %hooks))))
(def %hooks-put!
  (fn (_ name entries)
    (def others (List filter (fn (_ h) (not (str=? (first h) name))) %hooks))
    (set! %hooks (if (null? entries) others (pair (pair name entries) others)))))

; TEXT, NAME or NAME[N], as set-hook and show-hooks find it: (NAME . N),
; N nil for none, or tmux's message.  A prefix of only one hook's name
; names it.
(def %hook-named
  (fn (_ text)
    (def n (str-byte-len text))
    (def open ((fn (self i) (match ((= i n) -1) ((= (str-byte-ref text i) 91) i) (#t (self (+ i 1))))) 0))
    (def base (if (< open 0) text (str-byte-sub text 0 open)))
    (def index
      (if (< open 0) ()
        (if (if (< (+ open 2) n) (= (str-byte-ref text (- n 1)) 93) #f)
          (guard (e (lit bad)) (tmux-int (str-byte-sub text (+ open 1) (- n (+ open 2))) 10))
          (lit bad))))
    (def all (List append %session-hooks %window-hooks))
    (def matches (if (List any? (fn (_ h) (str=? h base)) all) (list base) (List filter (fn (_ h) (%prefix? base h)) all)))
    (match
      ((if (null? matches) #t (eq? index (lit bad))) (Str8 append "invalid option: " text))
      ((not (null? (rest matches))) (Str8 append "ambiguous option: " text))
      (#t (pair (first matches) index)))))

; Hook NAME's COMMANDS set: at INDEX, after its last with APPEND, else in
; the place of all it had.
(def %hook-set!
  (fn (_ name index append commands)
    (def had (%hook-entries name))
    (def at (match ((not (null? index)) index) ((if append (not (null? had)) #f) (+ 1 (first (first (List reverse had))))) (#t 0)))
    (def kept (if (if (null? index) (not append) #f) () (List filter (fn (_ e) (not (= (first e) at))) had)))
    (%hooks-put! name (List sort (fn (_ a b) (< (first a) (first b))) (pair (list at commands) kept)))))

; show-hooks' lines: NAME's, or every hook's of NAMES; each command set,
; NAME[N] and it as tmux writes it back, and a hook with none its name.
(def %show-hooks!
  (fn (_ names h)
    (def line (fn (_ name e) (Str8 append name "[" (%num (first e)) "] " (command-print (List ref 1 e)))))
    (def each
      (fn (_ name)
        ((fn (_ es) (if (null? es) (%said! name) (List for-each (fn (_ e) (%said! (line name e))) es))) (%hook-entries name))))
    (match
      ((null? h) (List for-each each names))
      ((null? (rest h)) (each (first h)))
      (#t ((fn (_ e) (%said! (if (null? e) (Str8 append (first h) "[" (%num (rest h)) "] ") (line (first h) e))))
           (List find (fn (_ e) (= (first e) (rest h))) (%hook-entries (first h))))))))

; Hooks set off and not yet run: their commands, to run next in the run
; that set them off, or in one of their own in the session %fired-in.
; Each hook's are between a function giving #{hook} and FORMATS, (NAME .
; VALUE) each, their values, and one taking them away.
(def %fired ())
(def %fired-in ())
(def %hook-formats ())
(def %hook!
  (fn (_ name formats)
    (def entries (%hook-entries name))
    (unless (null? entries)
      (do (when (null? %fired) (set! %fired-in %current))
          (set! %fired
            (List append %fired
              (list (fn (_) (set! %hook-formats (pair (pair (pair "hook" name) formats) %hook-formats)) ()))
              (List fold (fn (_ acc e) (List append acc (List ref 1 e))) () entries)
              (list (fn (_) (unless (null? %hook-formats) (set! %hook-formats (rest %hook-formats))) ()))))))))
(def %take-fired! (fn (_) ((fn (_ f) (set! %fired ()) f) %fired)))

; The hooks set off outside a run, run; %soon for the loop's next poll
; not to wait, when what they changed is still to be drawn.
(def %soon #f)
(def %run-fired!
  (fn (_)
    (unless (null? %fired)
      (do (set! %due (List append %due (list (list () %fired-in (%take-fired!) ()))))
          (%go-on!)))))

; The formats a hook set off in the session entered gives, and for window
; W, and for pane ID in it.
(def %session-hook (fn (_) (list (pair "hook_session" (Str8 append "$" (%num %sid))) (pair "hook_session_name" %name))))
(def %window-hook
  (fn (_ w)
    (List append (%session-hook)
      (list (pair "hook_window" (Str8 append "@" (%num (List ref 10 w)))) (pair "hook_window_name" (List ref 3 w))))))
(def %pane-hook (fn (_ w id) (pair (pair "hook_pane" (Str8 append "%" (%num id))) (%window-hook w))))

; --- buffers and files -------------------------------------------------------

; PATH as save-buffer and load-buffer find it: as it is when it starts at
; the root, else in the directory of the shell that asked, or the
; session's.
(def %file-path
  (fn (_ path)
    (if (%prefix? "/" path) path
      ((fn (_ dir) (if (null? dir) path (Str8 append dir "/" path)))
       (match (%asked (%of %asker %cwds)) ((null? %current) ()) (#t %cwd))))))

; TEXT, a path as save-buffer and load-buffer are given one: a format,
; but for `-`.
(def %path
  (fn (_ text)
    (match ((str=? text "-") text) ((null? %current) (format-expand text (%look () ()))) (#t (%format text)))))

; What went wrong with PATH, as tmux says it: strerror's text for the
; errno behind R, a call's answer, and the path.
(def %file-wrong (fn (_ r path) (Str8 append (ptr->str (ptr-call %c-strerror (Err errno-of r))) ": " path)))

; BYTES written to the file at PATH, after what it holds when APPEND:
; nil, or what went wrong.
(def %file-write
  (fn (_ path bytes append)
    (def fd (File open path (list (lit wronly) (lit creat) (if append (lit append) (lit trunc))) 438))
    (if (< fd 0) (%file-wrong fd path)
      ((fn (self at)
         (if (= at (str-byte-len bytes)) (do (File close fd) ())
           ((fn (_ k) (if (< k 1) ((fn (_ wrong) (File close fd) wrong) (%file-wrong k path)) (self (+ at k))))
            (%int (ptr-call %c-write fd (int->ptr (+ (ptr->int (str->ptr bytes)) at)) (- (str-byte-len bytes) at))))))
       0))))

; The bytes of the file at PATH: (#t . BYTES), or what went wrong.
(def %file-read
  (fn (_ path)
    (def fd (File open path (lit rdonly)))
    (if (< fd 0) (%file-wrong fd path)
      ((fn (self chunks)
         ((fn (_ got)
            (match
              ((< 0 got) (self (pair (proto-text (ptr->int (str->ptr %buf)) got) chunks)))
              ((= got 0) (do (File close fd) (pair #t (Str8 join "" (List reverse chunks)))))
              (#t ((fn (_ wrong) (File close fd) wrong) (%file-wrong got path)))))
          (%int (ptr-call %c-read fd (str->ptr %buf) 4096))))
       ()))))

; The shells asked for their standard input, each (CLIENT CHUNKS THEN):
; CHUNKS what it has sent, the latest first, and THEN, (fn (_ bytes)),
; run with all of it once it ends.
(def %stdins ())

; A client's standard input: N bytes at P more of it, none its end.
(def %stdin-heard!
  (fn (_ c p n)
    (def w (List find (fn (_ x) (eq? (first x) c)) %stdins))
    (unless (null? w)
      (if (< 0 n)
        (set! %stdins (List map (fn (_ x) (if (eq? x w) (list c (pair (proto-text p n) (List ref 1 w)) (List ref 2 w)) x)) %stdins))
        (do (set! %stdins (%without c %stdins))
            ((List ref 2 w) (Str8 join "" (List reverse (List ref 1 w)))))))))

; BYTES made the buffer NAME, or the newest when nil; none when there are
; no bytes.  Answers nil, or tmux's message.
(def %load!
  (fn (_ bytes name)
    (match
      ((= (str-byte-len bytes) 0) ())
      ((null? name) (do (%keep! bytes #f) ()))
      (#t ((fn (_ r) (if (null? (rest r)) (do (%paste-set! (first r)) ()) (rest r)))
           (paste-set %paste bytes name %buffer-limit (Sys now)))))))

; load-buffer, as tmux runs it: the file at PATH, a format, made the
; buffer NAME; `-` the standard input of the shell that asked, the run
; parked until it has all come.
(def %load-buffer
  (fn (_ path name)
    (match
      ((not (str=? path "-")) ((fn (_ r) (if (str? r) r (%load! (rest r) name))) (%file-read (%file-path path))))
      ((not %asked) "Bad file descriptor: -")
      (#t
        ((fn (_ c)
           (list (lit job)
             (fn (_ run)
               (set! %stdins
                 (pair (list c ()
                         (fn (_ bytes)
                           (set! %due (List append %due (list (list (first run) (List ref 1 run) (pair (fn (_) (%load! bytes name)) (List ref 2 run)) (List ref 3 run)))))))
                   %stdins))
               (proto-send-text! (proto-fd c) 82 "")
               ())))
         %asker)))))

; show-buffer and save-buffer, as tmux runs them: buffer NAME's bytes, the
; newest's when nil, written as they are to the file at PATH, a format,
; after what it holds when APPEND; `-`, or show-buffer, to the shell that
; asked, or shown over the pane without one.
(def %save-buffer
  (fn (_ path name append)
    (def b (if (null? name) (paste-top %paste) (paste-named %paste name)))
    (match
      ((if (null? b) (not (null? name)) #f) (Str8 append "no buffer " name))
      ((null? b) "no buffers")
      ((not (str=? path "-")) (%file-write (%file-path path) (paste-data b) append))
      (%asked (do (%said-bytes! (paste-data b)) ()))
      ((null? %current) ())
      (#t (do (%show-lines! (Str8 split "\n" (paste-data b))) ())))))

; --- run-shell and if-shell ---------------------------------------------

; TEXT read as commands, to run in the place of the command that gave it:
; (then COMMANDS), or the message of what does not read.
(def %commands-of
  (fn (_ text)
    ((fn (_ parsed) (if (first parsed) (list (lit then) (List ref 1 parsed)) (List ref 1 parsed)))
     (command-parse text))))

; COMMAND run as a job in DIR, its standard error with its output when
; ERR, for a command that answers what FINISH, (fn (_ text ended)),
; answers once it has ended.  In a run, (job START) parks the run on it;
; with BACKGROUND the run goes on, and FINISH runs on its own once the job
; ends, in the session entered now.
(def %job-for
  (fn (_ command dir err background finish)
    (def base %current)
    (def due! (fn (_ run text ended) (set! %due (List append %due (list (list (first run) (List ref 1 run) (pair (fn (_) (finish text ended)) (List ref 2 run)) (List ref 3 run)))))))
    (match
      (background (%job! command dir err () (fn (_ text ended) (due! (list () base () ()) text ended))))
      (#t (list (lit job) (fn (_ run) (%job! command dir err () (fn (_ text ended) (due! run text ended)))))))))

; run-shell, as tmux runs it: COMMAND's output, and then its status when
; not 0, to the shell that asked, or shown in pane ID's view, the active
; pane's when nil, as tmux shows it; the shell's status that of COMMAND.
(def %run-shell
  (fn (_ command background err dir id)
    (%job-for command dir err background
      (fn (_ text ended)
        (def code (if (first ended) (+ 128 (rest ended)) (rest ended)))
        (def lines
          (List append (%lines text)
            (match
              ((first ended) (list (Str8 append "'" command "' terminated by signal " (%num (rest ended)))))
              ((= code 0) ())
              (#t (list (Str8 append "'" command "' returned " (%num code)))))))
        (when %asked (set! %statuses (pair (pair %asker code) (%without %asker %statuses))))
        (match
          ((null? lines) ())
          ((if %asked (null? id) #f) (List for-each %said! lines))
          ((null? %current) ())
          (#t ((fn (_ at) (unless (null? (%pane at)) (%show-lines-in! at lines))) (if (null? id) %active id))))
        ()))))

; if-shell, as tmux runs it: the commands YES when TEST succeeds, else
; NO's, none when there are none; with FORMAT, TEST is true when not
; empty and not 0, and runs no command.
(def %if-shell
  (fn (_ test yes no format background dir)
    (def pick (fn (_ ok) (if ok (%commands-of yes) (if (null? no) () (%commands-of no)))))
    (if format (pick (format-true? test))
      (%job-for test dir #f background (fn (_ text ended) (pick (if (first ended) #f (= (rest ended) 0))))))))

; The runs woken, gone on with; a client that has left is passed over.
(def %go-on!
  (fn (self)
    (unless (null? %due)
      ((fn (_ run)
         (set! %due (rest %due))
         (when (if (null? (first run)) #t (%live? (first run)))
           (guard (e (unless (null? (first run)) (when (%live? (first run)) (%leave! (first run) 1 (Str8 append "x-tmux: " (Err text e))))))
             (%run-for! (first run) (List ref 1 run) (List ref 2 run) (List ref 3 run))))
         (self))
       (first %due)))))

; Every run's client parked or due sent away, as the server goes: tmux's
; status 0.
(def %release!
  (fn (_)
    (List for-each
      (fn (_ run) (unless (null? (first run)) (when (%live? (first run)) (%leave! (first run) 0 ""))))
      (List append %due (List map rest %waiting) (List fold (fn (_ acc l) (List append acc (rest l))) () %locks)))
    (set! %due ()) (set! %waiting ()) (set! %locks ())))

; --- sessions and clients ---------------------------------------------------

; The session entered brought up to date: drawn again when a window it
; links changed in another session, ended when its last pane has gone,
; else what changed rendered for its client.
(def %settle!
  (fn (_)
    (when (List any? (fn (_ x) (obj-same? x %current)) %repaint-due)
      (do (set! %repaint-due (List filter (fn (_ x) (not (obj-same? x %current))) %repaint-due))
          (unless %done (%refresh!))))
    (match
      (%done (%end!))
      ((if %touched (not (null? %client)) #f) (do (%render!) (%flush!) (set! %touched #f)))
      (#t (do (set! %ofill 0) (set! %touched #f))))))

; The session entered ended: its client told, its panes hung up.
(def %end!
  (fn (_)
    (%detach! "[exited]")
    (%hang-up!)
    (%hook! "session-closed" (%session-hook))
    (def s %current)
    (set! %sessions (List filter (fn (_ x) (not (obj-same? x s))) %sessions))
    (set! %repaint-due (List filter (fn (_ x) (not (obj-same? x s))) %repaint-due))
    (set! %sweep-due #t)
    (set! %current ())
    (set! %client ())))

; The session entered's client sent away with LINE to print.
(def %detach!
  (fn (_ line)
    (unless (null? %client)
      (do (set! %ofill 0)
          (%leave! %client 0 line)
          (set! %client ())
          (%popup-close!)
          (%hook! "client-detached" (%session-hook))))))

; A client sent away: told to print LINE and exit with STATUS, its
; connection closed.
(def %leave!
  (fn (_ c status line)
    (unless (if (= status 0) #t (= (str-byte-len line) 0)) (%log! (Str8 append (%client-name c) " message: " line)))
    (proto-send-text! (proto-fd c) 88 (Str8 append (%num status) "\t" line))
    (%drop! c)))
(def %drop!
  (fn (_ c)
    (when (%live? c)
      (do (File close (proto-fd c))
          (set! %conns (List filter (fn (_ x) (not (eq? x c))) %conns))
          (set! %cwds (%without c %cwds))
          (set! %statuses (%without c %statuses))
          (set! %stdins (%without c %stdins))
          (set! %clients (%without c %clients))
          (set! %last-sessions (%without c %last-sessions))))))
(def %live? (fn (_ c) (not (null? (List find (fn (_ x) (eq? x c)) %conns)))))

; The session C is attached to, or nil.
(def %session-of (fn (_ c) (List find (fn (_ s) (eq? (%record-client s) c)) %sessions)))
(def %named (fn (_ name) (List find (fn (_ s) (str=? (%record-name s) name)) %sessions)))

; C attached to the session entered, at COLS x ROWS: a client already
; there sent away.
(def %attach!
  (fn (_ c cols rows)
    (unless (eq? %client c) (%detach! (Str8 append "[detached (from session " %name ")]")))
    (%used! %current)
    (set! %client c)
    (set! %cols cols) (set! %rows rows)
    (%redraw!)
    (%settle!)
    (%hook! "client-attached" (%session-hook))))

(def %now (fn (_) (ptr-call %c-time 0)))

; The environment a client sends from field K of F on, its NAME=VALUE
; entries split by US, and its fields joined again, a value may hold a tab.
(def %given-env
  (fn (_ f k)
    (def tail ((fn (self xs i) (if (if (null? xs) #t (= i k)) xs (self (rest xs) (+ i 1)))) f 0))
    (if (null? tail) () (List filter (fn (_ e) (< 0 (str-byte-len e))) (Str8 split (%byte 31) (Str8 join "\t" tail))))))

; The commands the client runs itself logged as it sent them: NAME, FLAGS
; as command-parse has them.
(def %client-command!
  (fn (_ c name flags)
    (%log-command! c (list name (List filter (fn (_ f) (if (eq? (rest f) #t) #t (< 0 (str-byte-len (rest f))))) flags) ()))))

; A new session: COLS TAB ROWS TAB DETACHED TAB NAME TAB CWD TAB TTY TAB
; PID TAB the client's environment.
(def %new!
  (fn (_ c f)
    (def name (if (= (Str8 length (List ref 3 f)) 0) (%num %ids) (List ref 3 f)))
    (%known! c (List ref 5 f) (List ref 6 f) (%given-env f 7))
    (%client-command! c "new-session" (List append (if (str=? (List ref 2 f) "1") (list (pair "d" #t)) ()) (list (pair "s" (List ref 3 f)))))
    (if (not (null? (%named name)))
      (%leave! c 1 (Str8 append "duplicate session: " name))
      (do (%stash!)
          (def s (list ()))
          (set! %current s)
          (set! %name name) (set! %created (%now)) (set! %tree ()) (set! %panes ()) (set! %active 0)
          (set! %sid %ids) (set! %ids (+ %ids 1))
          (set! %cols (%to-int (first f))) (set! %rows (%to-int (List ref 1 f)))
          (set! %prefix #f) (set! %client ()) (set! %done #f)
          (set! %windows ()) (set! %window 0) (set! %last ()) (set! %cwd (List ref 4 f))
          (set! %prompt ()) (set! %message ()) (set! %until 0) (set! %recent ()) (set! %repeat 0)
          (set! %numbers 0) (set! %env (%env-update () (%given-env f 7))) (set! %popup ())
          (set! %sessions (List append %sessions (list s)))
          (set! %started #t)
          (%new-window! () #t)
          (%hook! "session-created" (%session-hook))
          (unless (null? %config-errors) (do (%show-lines! %config-errors) (set! %config-errors ())))
          (set! %ofill 0)
          (%stash!)
          (if (str=? (List ref 2 f) "1")
            (%leave! c 0 "")
            (%attach! c (%to-int (first f)) (%to-int (List ref 1 f))))))))

; An attach: COLS TAB ROWS TAB NAME TAB TTY TAB PID TAB the client's
; environment, NAME empty for the newest session with no client, or the
; newest.
(def %attach-to!
  (fn (_ c f)
    (def name (List ref 2 f))
    (%known! c (List ref 3 f) (List ref 4 f) (%given-env f 5))
    (%client-command! c "attach-session" (list (pair "t" name)))
    (def free (List filter (fn (_ s) (null? (%record-client s))) %sessions))
    (def s
      (match
        ((< 0 (Str8 length name)) (%named name))
        ((not (null? free)) (List ref (- (List length free) 1) free))
        ((null? %sessions) ())
        (#t (List ref (- (List length %sessions) 1) %sessions))))
    (match
      ((null? %sessions) (%leave! c 1 "no sessions"))
      ((null? s) (%leave! c 1 (Str8 append "can't find session: " name)))
      ((str=? (first f) "0") (%leave! c 1 "open terminal failed: not a terminal"))
      (#t (do (%enter! s) (set! %env (%env-update %env (%given-env f 5))) (%attach! c (%to-int (first f)) (%to-int (List ref 1 f))))))))

; The sessions, a line each in name order, tmux's.
(def %list
  (fn (_ c)
    (def sorted (%by-name))
    (def line
      (fn (_ s)
        (def r (first s))
        (Str8 append (first r) ": " (%num (List length (List ref 11 r))) " windows (created " (%ctime (List ref 1 r)) ")"
          (if (null? (List ref 9 r)) "" " (attached)"))))
    (%leave! c 0 (Str8 join "\n" (List map line sorted)))))

; Seconds since the epoch as ctime(3) writes them, without its newline.
; The time_t goes in as 8 bytes, sign-extended: a 4-byte word's musl reads
; all 8, its glibc the low word.
(def %ctime
  (fn (_ t)
    (def cell (str-make 9))
    (ptr-set-word! (str->ptr cell) 0 t)
    (when (< %word-size 8) (ptr-set-word! (str->ptr cell) %word-size (if (< t 0) -1 0)))
    (def s (ptr->str (ptr-call %c-ctime (str->ptr cell))))
    (Str8 trim-right s)))

; Every session ended and the server with them.
(def %kill!
  (fn (_ c)
    (List for-each (fn (_ s) (%enter! s) (%detach! "[server exited]")) %sessions)
    (%hang-up-all!)
    (%release!)
    (set! %sessions ())
    (set! %current ())
    (set! %client ())
    (%leave! c 0 "")
    (set! %quit #t)))

; C known by its TEXT, TTY TAB PID, and NAME, the command it asks for,
; logged.
(def %asked-by!
  (fn (_ c text name)
    ((fn (_ f) (%known! c (first f) (if (null? (rest f)) "" (List ref 1 f)) ())) (proto-fields text))
    (%client-command! c name ())))

; One message from C.
(def %message!
  (fn (_ c type p n)
    (when (%live? c)
      (match
        ((= type 78) (%new! c (proto-fields (proto-text p n))))
        ((= type 65) (%attach-to! c (proto-fields (proto-text p n))))
        ((= type 76) (do (%asked-by! c (proto-text p n) "list-sessions") (%list c)))
        ((= type 75) (do (%asked-by! c (proto-text p n) "kill-server") (%kill! c)))
        ((= type 67) (%shell-command! c (proto-text p n)))
        ((= type 68) (%stdin-heard! c p n))
        (#t
          ((fn (_ s)
             (unless (null? s)
               (do (%enter! s)
                   (if (= type 73)
                     (do (%used! s) (%keys! (int->ptr p) n))
                     (when (= type 83)
                       ((fn (_ f) (set! %cols (%to-int (first f))) (set! %rows (%to-int (List ref 1 f))) (%redraw!))
                        (proto-fields (proto-text p n)))))
                   (%settle!))))
           (%session-of c)))))))

; What a client has sent; its end detaches it.
(def %hear!
  (fn (_ c)
    (if (< 0 (proto-fill! c))
      (proto-each! c
        (fn (_ type p n)
          (guard (e (when (%live? c) (%leave! c 1 (Str8 append "x-tmux: " (Err text e)))))
            (%message! c type p n))))
      ((fn (_ s)
         (unless (null? s) (do (%enter! s) (set! %client ()) (%popup-close!)))
         (%drop! c))
       (%session-of c)))))

; --- the loop -----------------------------------------------------------

(def %ready? (fn (_ ready fd) (not (null? (List find (fn (_ r) (= (first r) fd)) ready)))))
; Whether READY has FD ready for EVENT, or, for in, for anything but out:
; a hang-up or an error is read as an end.
(def %ready-for?
  (fn (_ ready fd event)
    ((fn (_ r)
       (if (null? r) #f
         (not (null? (List find (fn (_ e) (if (eq? event (lit out)) (eq? e event) (not (eq? e (lit out))))) (rest r))))))
     (List find (fn (_ r) (= (first r) fd)) ready))))
; What a pane's descriptor is polled for: out too while bytes wait for it.
(def %wants
  (fn (_ fd)
    (pair fd (if (null? (List find (fn (_ w) (= (first w) fd)) %pending)) (list (lit in)) (list (lit in) (lit out))))))

; How long a poll may wait, in milliseconds: a second, or, with a pane's
; clock up, to the next second's start.
(def %beat
  (fn (_ clocks) (if clocks (+ 1 (Num quotient (- 1000000 (rest (Sys time-of-day))) 1000)) 1000)))

(def %serve
  (fn (self)
    (unless %quit
      (do (%stash!)
          (def fds
            (List append (list (pair %listen (list (lit in))))
              (List map (fn (_ c) (pair (proto-fd c) (list (lit in)))) %conns)
              (List map %wants
                (List append (List map %pane-fd %store-panes) (%popup-fds)))
              (%pipe-polls)
              (List map (fn (_ fd) (pair fd (list (lit in)))) (%job-fds))))
          ; a message or the panes' numbers to take down, a name to look at
          ; or a popup's program to see end keeps the poll short
          (def saying
            (List find
              (fn (_ s)
                (def r (first s))
                (match
                  ((not (null? (List ref 16 r))) #t)
                  ((< 0 (List ref 20 r)) #t)
                  ((%popup-ending? (List ref 22 r)) #t)
                  (#t (List any? (fn (_ fields) (List ref 5 fields)) (List ref 2 r)))))
              %sessions))
          (def clocks (List any? %clock-on? %store-panes))
          (def ready (Sys poll fds (match (%soon 0) ((if (null? saying) (not (%job-ending?)) #f) (%beat clocks)) (#t 100))))
          (set! %soon #f)
          (when (%ready? ready %listen)
            (set! %conns (List append %conns (list (proto-conn (Socket accept %listen))))))
          (List for-each (fn (_ c) (when (if (%live? c) (%ready? ready (proto-fd c)) #f) (%hear! c))) %conns)
          (%go-on!)
          (%run-fired!)
          (%drain! ready)
          (%pipes-heard! ready)
          (when (%jobs-heard! ready) (%go-on!))
          (def tick (if (%status-tick!) #t (%format-news!)))
          (set! %read-ids ())
          (List for-each
            (fn (_ s)
              (when (not (null? (List find (fn (_ x) (obj-same? x s)) %sessions)))
                (do (%enter! s)
                    (when (if tick (if %done #f (not (null? %client))) #f) (do (%draw-status) (set! %touched #t)))
                    ; a pane in a window more than one session links is read
                    ; once, and the others showing it render it
                    (List for-each
                      (fn (_ p)
                        (unless %done
                          (when (%ready-for? ready (%pane-fd p) (lit in))
                            (if (%has-id? %read-ids (%pane-id p))
                              (when (%holds? %tree (%pane-id p)) (set! %touched #t))
                              (do (set! %read-ids (pair (%pane-id p) %read-ids)) (%output! p))))))
                      %panes)
                    (unless (if %done #t (null? %popup)) (%popup-heard! ready))
                    (when (if (null? %message) #f (< %until (%micros)))
                      (do (set! %message ()) (%draw-status) (set! %touched #t)))
                    (when (if (< 0 %numbers) (< %numbers (%micros)) #f) (%hide-numbers!))
                    (when (if clocks (if %done #f (not (null? %client))) #f)
                      (List for-each (fn (_ id) (%clock-fresh! (%pane id))) (%shown)))
                    (unless %done (List for-each (fn (_ w) (when (List ref 6 w) (%name-due! (first w)))) %windows))
                    (%settle!))))
            %sessions)
          (unless (null? %fired) (do (%run-fired!) (set! %soon #t)))
          (when (if %started (null? %sessions) #f) (do (%release!) (set! %quit #t)))
          (%moved! 1024)
          (self)))))

; The server, listening on FD at PATH until its last session ends, FILES
; read as it starts; the socket is removed as it leaves.
(def tmux-serve
  (fn (_ fd path files)
    (Sys signal 13 (Sys sig-ign))
    (Sys signal 1 (Sys sig-ign))
    (%resolve!)
    (vt-jit!)
    (%defaults!)
    (set! %buf (str-make 4097))
    (set! %wstatus (str-make 4))
    (set! %obuf (str-make (+ %ocap 1)))
    (set! %listen fd)
    (set! %socket-path path)
    (set! %env-global (List fold (fn (_ acc text) ((fn (_ e) (%env-set acc (first e) (List ref 1 e) #f)) (%env-entry text))) () (Sys environ)))
    (%configure! files)
    (guard (e ()) (%serve))
    (%hang-up-all!)
    (guard (e ()) (File unlink path))
    0))

(provide tmux/server tmux-serve)
