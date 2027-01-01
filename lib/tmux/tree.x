; # x-tmux -- a terminal multiplexer on x-lang
;
; ## tmux/tree.x -- a list to choose from, as tmux 3.8's mode-tree draws one
;
; @author [Jon Ruttan](jonruttan@gmail.com)
; @copyright 2026 Jon Ruttan
; @license MIT No Attribution (MIT-0)
;
; A port of tmux's mode-tree.c: the items as lines, each with the key that
; picks it, an item's children under it while it is open, the selected
; line drawn in mode-style, tagged ones in cyan, and under them a box
; previewing the selected item, titled with its name, the sort order and
; the view.  An item is (TAG NAME TEXT CHILDREN OPEN ALIGN): TAG what
; stays the same of it from one build to the next, NAME what it is
; called, TEXT what is drawn after, a string, or runs of (TEXT . SGR) with
; SGR nil for the line's own style; CHILDREN its items, OPEN whether it
; starts open, ALIGN whether its name is lined up on the right with the
; others of its depth.  A flat list's items are (TAG NAME TEXT).
;
; A line is (TAG NAME TEXT DEPTH PARENT-LAST LAST KIDS OPEN FLAT ALIGN
; PARENT): PARENT-LAST whether its parent's line is the last of its
; siblings, LAST whether it is, KIDS whether it has children, FLAT whether
; none of its siblings has, PARENT the parent's tag.
;
; A tree is (LINES CURRENT OFFSET TAGGED ORDER REVERSED PREVIEW ROWS COLS
; HEIGHT SCREEN BUILD SHOW ORDERS VIEW STATES ITEMS FILTER NONE): CURRENT
; the selected line's place, OFFSET the first shown, TAGGED the tagged
; items' tags, ORDER the sort order and REVERSED whether it is turned
; about, PREVIEW normal, big or off, HEIGHT the rows the list has, SCREEN
; the screen it is drawn on, BUILD (fn (_ order reversed filter))
; answering the items, SHOW (fn (_ tag cols rows)) answering the lines
; that preview one, or a procedure (fn (_ row col)) answering the text
; that draws it there, ORDERS the orders O steps through, VIEW the view's
; name for the title or nil,
; STATES the items opened and closed since they were built, (TAG . OPEN),
; FILTER what BUILD keeps the items by, nil for all of them, NONE whether
; it kept none, and so all of them show.
;
; tree-key takes a key by tmux's name: (TREE DONE KEY), DONE when the key
; ends the mode, KEY what is left for the mode to do, an item's key
; turned to Enter, or nil when the tree took it.  Searching, typing a
; filter, help, the menu and the mouse are not here.

(module tmux/tree)

(import vt/vt vt-make vt-feed!)
(import vt/width char-width)
(import x/core/doors str-byte-len str-byte-sub str->ptr ptr-ref ptr-set! str-make int/)
(import tmux/num tmux-num)

(def %min (fn (_ a b) (if (< a b) a b)))
(def %max (fn (_ a b) (if (< a b) b a)))
(def %num tmux-num)

(def %lines-of (fn (_ t) (first t)))
(def %current (fn (_ t) (List ref 1 t)))
(def %offset (fn (_ t) (List ref 2 t)))
(def %tagged (fn (_ t) (List ref 3 t)))
(def %order (fn (_ t) (List ref 4 t)))
(def %reversed (fn (_ t) (List ref 5 t)))
(def %preview (fn (_ t) (List ref 6 t)))
(def %rows (fn (_ t) (List ref 7 t)))
(def %cols (fn (_ t) (List ref 8 t)))
(def %height (fn (_ t) (List ref 9 t)))
(def %screen (fn (_ t) (List ref 10 t)))
(def %build (fn (_ t) (List ref 11 t)))
(def %show (fn (_ t) (List ref 12 t)))
(def %orders (fn (_ t) (List ref 13 t)))
(def %view (fn (_ t) (List ref 14 t)))
(def %states (fn (_ t) (List ref 15 t)))
(def %item-list (fn (_ t) (List ref 16 t)))
(def %filter (fn (_ t) (List ref 17 t)))
(def %none? (fn (_ t) (List ref 18 t)))
(def %size (fn (_ t) (List length (%lines-of t))))
(def %with
  (fn (_ t k v) ((fn (self xs i) (if (null? xs) () (pair (if (= i k) v (first xs)) (self (rest xs) (+ i 1))))) t 0)))

; Field K of XS, nil past its end; X as a truth, nil false.
(def %field (fn (_ xs k) (if (< k (List length xs)) (List ref k xs) ())))
(def %yes? (fn (_ x) (if (null? x) #f x)))
(def %children (fn (_ it) (%field it 3)))

(def tree-screen %screen)
(def tree-order %order)
(def tree-reversed? %reversed)

; The selected item's tag, or nil.
(def tree-current
  (fn (_ t) (if (= (%size t) 0) () (first (List ref (%current t) (%lines-of t))))))
; The tagged items' tags, in the tree's order, shown or not.
(def tree-tagged
  (fn (_ t) (List filter (fn (_ tag) (%tagged? t tag)) (%all-tags (%item-list t)))))
(def %tagged? (fn (_ t tag) (not (null? (List find (fn (_ x) (equal? x tag)) (%tagged t))))))
; The tags of ITEMS and of all their children, in order.
(def %all-tags
  (fn (self items)
    (if (null? items) ()
      (pair (first (first items)) (List append (self (%children (first items))) (self (rest items)))))))

; A tree of ROWS x COLS built and drawn, ORDER the first of ORDERS unless
; given, PREVIEW normal, or off or big.
(def tree-enter
  (fn (_ build show rows cols orders order reversed preview)
    (tree-start build show rows cols orders order reversed preview () () ())))
; tree-enter's tree, VIEW the view's name, the item tagged START
; selected when there is one, its items kept by FILTER.
(def tree-start
  (fn (_ build show rows cols orders order reversed preview view start filter)
    (def t (tree-build
             (list () 0 0 () (if (null? order) (first orders) order) reversed preview rows cols rows () build show orders
               view () () filter #f)))
    (if (null? start) t (tree-select t start))))

; T with the line of the item tagged TAG selected, and drawn, when there
; is one.
(def tree-select
  (fn (_ t tag)
    ((fn (_ i) (if (< i 0) t (tree-draw (%check (%with t 1 i))))) (%place t tag))))
; The place of the line of the item tagged TAG, or -1.
(def %place
  (fn (_ t tag)
    ((fn (self xs i) (match ((null? xs) -1) ((equal? (first (first xs)) tag) i) (#t (self (rest xs) (+ i 1)))))
     (%lines-of t) 0)))

; T built again: its items asked for, all of them when its filter keeps
; none, its lines laid out from them, the selected one kept by its tag,
; or its place when it is gone, the list's height set and the offset
; keeping the selected line shown, the tags of items gone dropped.
(def tree-build
  (fn (_ t)
    (def was (tree-current t))
    (def ask (fn (_ filter) ((%build t) (%order t) (%reversed t) filter)))
    (def kept (ask (%filter t)))
    (def none (if (null? kept) (not (null? (%filter t))) #f))
    (def items (if none (ask ()) kept))
    (def all (%all-tags items))
    (def laid (%with (%with t 16 items) 18 none))
    (def lines (%lay-out laid))
    (def found ((fn (self xs i) (match ((null? xs) -1) ((equal? (first (first xs)) was) i) (#t (self (rest xs) (+ i 1)))))
                lines 0))
    (def n (List length lines))
    (def current (match ((<= 0 found) found) ((< (%current t) n) (%current t)) (#t (%max 0 (- n 1)))))
    (def tags (List filter (fn (_ tag) (not (null? (List find (fn (_ x) (equal? x tag)) all)))) (%tagged t)))
    (def built (%with (%with (%with laid 0 lines) 1 current) 3 tags))
    (tree-draw (%check (%with built 9 (%list-height built))))))

; Whether item IT of T is open: as it was last opened or closed, else as
; it was built.
(def %open?
  (fn (_ t it)
    ((fn (_ s) (if (null? s) (%yes? (%field it 4)) (rest s)))
     (List find (fn (_ s) (equal? (first s) (first it))) (%states t)))))

; T's items as lines, tmux's mode_tree_build_lines: an open item's
; children after it.
(def %lay-out
  (fn (_ t)
    (def walk
      (fn (self items depth parent parent-last)
        (def flat (null? (List find (fn (_ it) (not (null? (%children it)))) items)))
        ((fn (more xs)
           (if (null? xs) ()
             ((fn (_ it)
                (def last (null? (rest xs)))
                (def kids (not (null? (%children it))))
                (def open (%open? t it))
                (pair (list (first it) (List ref 1 it) (List ref 2 it) depth parent-last last kids open flat
                        (%yes? (%field it 5)) parent)
                  (List append (if (if kids open #f) (self (%children it) (+ depth 1) (first it) last) ()) (more (rest xs)))))
              (first xs))))
         items)))
    (walk (%item-list t) 0 () #f)))

; The rows the list has, tmux's mode_tree_set_height.
(def %list-height
  (fn (_ t)
    (def sy (%rows t))
    (def n (%size t))
    (def h
      (match
        ((eq? (%preview t) (lit normal))
          ((fn (_ h) (if (< h 10) sy h)) (if (< n (* (int/ sy 3) 2)) (int/ sy 2) (* (int/ sy 3) 2))))
        ((eq? (%preview t) (lit big)) (%max 2 (%min n (int/ sy 4))))
        (#t sy)))
    (if (< (- sy h) 2) sy h)))

; T with its offset keeping the selected line shown, the list not left
; with empty rows at its bottom.
(def %check
  (fn (_ t)
    (def h (%height t))
    (def n (%size t))
    (def o (if (<= n h) 0 (%min (%offset t) (- n h))))
    (def c (%current t))
    (%with t 2 (match ((< c o) c) ((< (+ o (- h 1)) c) (+ (- c h) 1)) (#t o)))))

; T a row up, or down; at the end, WRAP to the other, else stay.  down
; answers (T . MOVED).
(def tree-up
  (fn (_ t wrap)
    (def n (%size t))
    (def c (%current t))
    (match
      ((= n 0) t)
      ((< 0 c) (%with (%with t 1 (- c 1)) 2 (if (< (- c 1) (%offset t)) (- (%offset t) 1) (%offset t))))
      (wrap (%with (%with t 1 (- n 1)) 2 (if (<= (%height t) n) (- n (%height t)) (%offset t))))
      (#t t))))
(def tree-down
  (fn (_ t wrap)
    (def n (%size t))
    (def c (%current t))
    (match
      ((= n 0) (pair t #f))
      ((< c (- n 1))
        (pair (%with (%with t 1 (+ c 1)) 2 (if (< (+ (%offset t) (- (%height t) 1)) (+ c 1)) (+ (%offset t) 1) (%offset t)))
          #t))
      (wrap (pair (%with (%with t 1 0) 2 0) #t))
      (#t (pair t #f)))))

; T of ROWS x COLS, built and drawn again.
(def tree-resize (fn (_ t rows cols) (tree-build (%with (%with t 7 rows) 8 cols))))

; The key that picks the line at place I, tmux's: 0 to 9, then M-a to
; M-z, or nil.
(def %key
  (fn (_ i) (match ((< i 10) (%num i)) ((< i 36) (Str8 append "M-" (%byte (+ 97 (- i 10))))) (#t ()))))
(def %byte (fn (_ b) ((fn (_ s) (ptr-set! (str->ptr s) 0 b 1) s) (str-make 1))))

; T with item TAG opened, or closed, and built again.
(def %opened (fn (_ t tag open) (tree-build (%with t 15 (pair (pair tag open) (%states t))))))
; The tags of the items above the one tagged TAG, and below it.
(def %family
  (fn (_ t tag)
    (def line (fn (_ g) (List find (fn (_ l) (equal? (first l) g)) (%lines-of t))))
    (def above ((fn (self g) (if (null? g) () (pair g (self (List ref 10 (line g)))))) (List ref 10 (line tag))))
    (def item ((fn (self items)
                 (if (null? items) ()
                   (if (equal? (first (first items)) tag) (first items)
                     ((fn (_ found) (if (null? found) (self (rest items)) found)) (self (%children (first items)))))))
               (%item-list t)))
    (List append above (if (null? item) () (%all-tags (%children item))))))

; T after KEY, tmux's mode_tree_key: (T DONE KEY).
(def tree-key
  (fn (_ t key)
    (def n (%size t))
    (def is? (fn (_ names) (not (null? (List find (fn (_ x) (str=? x key)) names)))))
    (def took (fn (_ t2) (list (tree-draw (%check t2)) #f ())))
    (def built (fn (_ t2) (list (tree-build t2) #f ())))
    (def picked ((fn (self i) (match ((<= (%min n 36) i) -1) ((str=? (%key i) key) i) (#t (self (+ i 1))))) 0))
    (def line (if (= n 0) () (List ref (%current t) (%lines-of t))))
    (match
      ((= n 0) (list t #t ()))
      ((<= 0 picked) (list (%with t 1 picked) #f "Enter"))
      ((is? (lit ("q" "Escape" "C-g"))) (list t #t ()))
      ((is? (lit ("Up" "k" "C-p"))) (took (tree-up t #t)))
      ((is? (lit ("Down" "j" "C-n"))) (took (first (tree-down t #t))))
      ((is? (lit ("PPage" "C-b")))
        (took ((fn (self t2 k) (if (if (= k 0) #t (= (%current t2) 0)) t2 (self (tree-up t2 #t) (- k 1)))) t (%height t))))
      ((is? (lit ("NPage" "C-f")))
        (took ((fn (self t2 k) (if (if (= k 0) #t (= (%current t2) (- n 1))) t2 (self (first (tree-down t2 #t)) (- k 1))))
               t (%height t))))
      ((is? (lit ("g" "Home"))) (took (%with (%with t 1 0) 2 0)))
      ((is? (lit ("G" "End")))
        (took (%with (%with t 1 (- n 1)) 2 (if (< (- (%height t) 1) (- n 1)) (+ (- n (%height t)) 0) 0))))
      ; tagging one lets go of the tags above it and below it; tmux moves
      ; down after a tag, the key's mouse event never nil
      ((str=? key "t")
        ((fn (_ tag)
           (def family (%family t tag))
           (def kept (List filter (fn (_ x) (if (equal? x tag) #f (null? (List find (fn (_ f) (equal? f x)) family)))) (%tagged t)))
           (took (first (tree-down (%with t 3 (if (%tagged? t tag) kept (pair tag kept))) #f))))
         (first line)))
      ((str=? key "T") (took (%with t 3 ())))
      ((str=? key "C-t") (took (%with t 3 (List map first (List filter (fn (_ l) (null? (List ref 10 l))) (%lines-of t))))))
      ((str=? key "O") (built (%with t 4 (%next-order t))))
      ((str=? key "r") (built (%with t 5 (not (%reversed t)))))
      ; the line's item closed, or its parent's when it is shut or has no
      ; children, that line selected; at the top, up
      ((is? (lit ("Left" "h" "-")))
        ((fn (_ tag)
           (if (null? tag) (took (tree-up t #f))
             ((fn (_ t2) (list (tree-select t2 tag) #f ())) (%opened t tag #f))))
         (if (if (List ref 8 line) #t (not (List ref 7 line))) (List ref 10 line) (first line))))
      ; the line's item opened, or down when it is open or has no children
      ((is? (lit ("Right" "l" "+")))
        (if (if (List ref 8 line) #t (List ref 7 line)) (took (first (tree-down t #f))) (built (%with t 15 (pair (pair (first line) #t) (%states t))))))
      ((is? (lit ("M--" "M-+")))
        (built (%with t 15 (List append (List map (fn (_ it) (pair (first it) (str=? key "M-+"))) (%item-list t)) (%states t)))))
      ((str=? key "c") (built (%with t 17 ())))
      ((str=? key "v")
        (built (%with t 6 (match ((eq? (%preview t) (lit off)) (lit big))
                                 ((eq? (%preview t) (lit normal)) (lit off))
                                 (#t (lit normal))))))
      (#t (list t #f key)))))
; The order after T's in its orders, the first after the last.
(def %next-order
  (fn (_ t)
    ((fn (self xs) (match ((null? xs) (first (%orders t)))
                          ((eq? (first xs) (%order t)) (if (null? (rest xs)) (first (%orders t)) (first (rest xs))))
                          (#t (self (rest xs)))))
     (%orders t))))

; --- drawing ------------------------------------------------------------

(def %esc (fn (_ s) (Str8 append (%byte 27) s)))
(def %at (fn (_ row col) (%esc (Str8 append "[" (%num (+ row 1)) ";" (%num (+ col 1)) "H"))))
(def %plain (%esc "[0m"))
(def %border (%esc "[0;37;40m"))

; TEXT's first characters that fit in COLS cells: (TEXT . CELLS).
(def %clip
  (fn (_ text cols)
    (def n (str-byte-len text))
    (def p (str->ptr text))
    ((fn (self i w)
       (if (<= n i) (pair text w)
         ((fn (_ len)
            ((fn (_ cw) (if (< cols (+ w cw)) (pair (str-byte-sub text 0 i) w) (self (+ i len) (+ w cw))))
             (%width p i len)))
          (%len (ptr-ref p i 1)))))
     0 0)))
; The bytes the UTF-8 character led by B takes, and the cells it takes.
(def %len (fn (_ b) (match ((< b 192) 1) ((< b 224) 2) ((< b 240) 3) (#t 4))))
(def %width
  (fn (_ p i len)
    (if (= len 1) 1
      ((fn (self k cp) (if (= k len) (char-width cp) (self (+ k 1) (+ (* cp 64) (- (ptr-ref p (+ i k) 1) 128)))))
       1 (- (ptr-ref p i 1) (match ((= len 2) 192) ((= len 3) 224) (#t 240)))))))
(def %spaces (fn (_ k) (Str8 pad-right (%max 0 k) #\space "")))

; RUNS, each (TEXT . SGR), as the terminal draws them in COLS cells:
; (TEXT . CELLS).
(def %draw-runs
  (fn (_ runs cols)
    ((fn (self rs used acc)
       (if (if (null? rs) #t (<= cols used)) (pair (Str8 join "" (List reverse acc)) used)
         ((fn (_ c) (self (rest rs) (+ used (rest c)) (pair (first c) (pair (%esc (Str8 append "[" (rest (first rs)) "m")) acc))))
          (%clip (first (first rs)) (- cols used)))))
     runs 0 ())))

; LINE's runs at place I in T, tmux's MODE_TREE_PREFIX_FORMAT and the
; name and text after it: KEYLEN the cells of the widest key, ALIGNS each
; depth's widest lined-up name, BODY the SGR of the line's own style.
(def %line-runs
  (fn (_ t line i keylen aligns body)
    (def grey "0;37")
    (def key (%key i))
    (def depth (List ref 3 line))
    (def branch
      (if (= depth 0) ()
        (List append
          ((fn (self k) (if (< k 1) () (pair (pair (if (List ref 4 line) "    " (Str8 append (%vbar) "   ")) grey) (self (- k 1)))))
           (- depth 1))
          (list (pair (Str8 append (if (List ref 5 line) (%corner 148) (%corner 156)) (%hbar) (%arrow) " ") grey)))))
    (def marker
      (match
        ((List ref 6 line) (if (List ref 7 line) (list (pair "-" "0;31") (pair " " grey)) (list (pair "+" "0;32") (pair " " grey))))
        ((List ref 8 line) ())
        (#t (list (pair "  " grey)))))
    (def name ((fn (_ s) (if (List ref 9 line) (Str8 pad-left (List ref depth aligns) #\space s) s)) (List ref 1 line)))
    (def text (List ref 2 line))
    (List append
      (list (pair ((fn (_ s) (Str8 append s (%spaces (- keylen (str-byte-len s))))) (if (null? key) "" (Str8 append "(" key ")"))) grey))
      branch marker
      (list (pair (Str8 append name (if (%tagged? t (first line)) "*" "")) body))
      (if (null? text) () (list (pair ": " grey)))
      (match
        ((null? text) ())
        ((str? text) (list (pair text body)))
        (#t (List map (fn (_ r) (pair (first r) (if (null? (rest r)) body (rest r)))) text))))))

; T drawn on a screen of its own, tmux's mode_tree_draw.
(def tree-draw
  (fn (_ t)
    (def w (%cols t))
    (def h (%height t))
    (def sy (%rows t))
    (def lines (%lines-of t))
    (def screen (vt-make sy w))
    (def parts ())
    (def out! (fn (_ s) (set! parts (pair s parts))))
    (def keylen (if (= (%size t) 0) 0 (+ 3 (str-byte-len (%key (- (%min (%size t) 36) 1))))))
    (def deepest (List fold (fn (_ m l) (%max m (List ref 3 l))) 0 lines))
    (def aligns
      ((fn (self d)
         (if (< deepest d) ()
           (pair (List fold (fn (_ m l) (if (if (List ref 9 l) (= (List ref 3 l) d) #f) (%max m (str-byte-len (List ref 1 l))) m))
                   0 lines)
             (self (+ d 1)))))
       0))
    (def row!
      (fn (_ i line)
        (def tagged (%tagged? t (first line)))
        (def runs (%line-runs t line i keylen aligns (if tagged "0;36" "0")))
        (out! (%at (- i (%offset t)) 0))
        (if (= i (%current t))
          ((fn (_ chosen)
             ((fn (_ d) (out! (Str8 append (first d) (%spaces (- w (rest d))) %plain)))
              (%draw-runs (List map (fn (_ r) (pair (first r) chosen)) runs) w)))
           (if tagged "0;36;43" "0;30;43"))
          (out! (Str8 append (first (%draw-runs runs w)) %plain)))))
    ((fn (self xs i)
       (unless (if (null? xs) #t (< (+ (%offset t) (- h 1)) i))
         (do (when (<= (%offset t) i) (row! i (first xs))) (self (rest xs) (+ i 1)))))
     lines 0)
    (unless (if (= (%size t) 0) #t
              (if (eq? (%preview t) (lit off)) #t
                (if (<= sy 4) #t (if (< h 2) #t (if (<= (- sy h) 4) #t (<= w 4))))))
      (do (def line (List ref (%current t) lines))
          (def bar (fn (_ k) ((fn (self k acc) (if (= k 0) acc (self (- k 1) (Str8 append acc (%hbar))))) k "")))
          (out! (Str8 append %border (%at h 0) (%corner 140) (bar (- w 2)) (%corner 144)))
          ((fn (self r) (when (< r (- sy 1))
                          (do (out! (Str8 append (%at r 0) (%vbar) (%at r (- w 1)) (%vbar))) (self (+ r 1)))))
           (+ h 1))
          (out! (Str8 append (%at (- sy 1) 0) (%corner 148) (bar (- w 2)) (%corner 152)))
          (def title (Str8 append " " (List ref 1 line) " (sort: " (symbol->str (%order t)) (if (%reversed t) ", reversed" "") ")"
                       (if (null? (%view t)) "" (Str8 append " (view: " (%view t) ")"))))
          ; the filter's note, and the space that ends the title
          (def note (match ((null? (%filter t)) "") ((%none? t) " (filter: no matches)") (#t " (filter: active)")))
          (def wide (str-byte-len title))
          (when (<= wide (- w 2))
            (out! (Str8 append (%at h 1) title (if (<= (+ wide (str-byte-len note) 1) (- w 2)) note "") " ")))
          (out! %plain)
          (def bx (- w 4))
          (def by (- sy (+ h 2)))
          (when (if (< 0 bx) (< 0 by) #f)
            ((fn (_ shown)
               (if (procedure? shown) (out! (shown (+ h 1) 2))
                 ((fn (self lines r)
                    (unless (if (null? lines) #t (= r by))
                      (do (unless (= (str-byte-len (first lines)) 0)
                            (out! (Str8 append (%at (+ h (+ 1 r)) 2) (first (%clip (first lines) bx)))))
                          (self (rest lines) (+ r 1)))))
                  shown 0)))
             ((%show t) (first line) bx by)))))
    (def text (Str8 join "" (List reverse parts)))
    (vt-feed! screen (str->ptr text) (str-byte-len text))
    (%with t 10 screen)))

; Box drawing: U+2500, U+2502, and the corners U+250C, U+2510, U+2514,
; U+2518 and the tee U+251C by their last byte; the arrow U+2192.
(def %hbar (fn (_) (Str8 append (%byte 226) (%byte 148) (%byte 128))))
(def %vbar (fn (_) (Str8 append (%byte 226) (%byte 148) (%byte 130))))
(def %corner (fn (_ b) (Str8 append (%byte 226) (%byte 148) (%byte b))))
(def %arrow (fn (_) (Str8 append (%byte 226) (%byte 134) (%byte 146))))

(provide tmux/tree tree-enter tree-start tree-build tree-draw tree-key tree-up tree-down tree-resize tree-select tree-current
  tree-tagged tree-screen tree-order tree-reversed?)
