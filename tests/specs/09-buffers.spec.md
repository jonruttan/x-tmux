# Buffers
# @weight 1

tmux/paste, the paste buffers as tmux 3.8's paste.c keeps them, and
tmux/tree, the list buffer mode and tree mode draw, as its mode-tree.c
draws one.
Each case is what tmux 3.8 gives for the same buffers: their names and
order from `list-buffers`, a sample as it writes one, and the list as
`choose-buffer` draws it in an 80x24 pane.  In a case's string, ^ is ESC.

## the store

### automatic buffers are named bufferN, the newest first; one set by name is not automatic, and the newest automatic one is the top

```tmux
(import tmux/paste paste-empty paste-buffers paste-name paste-add paste-set paste-top)
(def s0 (paste-add (paste-add paste-empty "one" 50 1) "two" 50 2))
(def s2 (paste-add (first (paste-set s0 "a named" "named" 50 3)) "three" 50 4))
(write (list (List map paste-name (paste-buffers s2)) (paste-name (paste-top s2))))
```
---
    (("buffer2" "named" "buffer1" "buffer0") "buffer2")

### sorted by creation, name or size, a tie by name, -r turning it about

```tmux
(import tmux/paste paste-empty paste-name paste-add paste-sorted)
(def s (paste-add (paste-add paste-empty "one" 50 1) "three" 50 2))
(write (List map (fn (_ o) (List map paste-name (paste-sorted s (first o) (rest o))))
  (list (pair 'creation #f) (pair 'name #f) (pair 'size #t) (pair 'size #f))))
```
---
    (("buffer1" "buffer0") ("buffer0" "buffer1") ("buffer1" "buffer0") ("buffer0" "buffer1"))

### past the limit the oldest automatic buffer goes, the names going on

```tmux
(import tmux/paste paste-empty paste-buffers paste-name paste-add)
(write (List map paste-name (paste-buffers (List fold (fn (_ s i) (paste-add s "z" 3 i)) paste-empty (list 1 2 3 4 5)))))
```
---
    ("buffer4" "buffer3" "buffer2")

### a name with a control character is refused, a rename takes the buffer out of the automatic ones in its place

```tmux
(import tmux/paste paste-empty paste-buffers paste-name paste-add paste-set paste-rename paste-top)
(def s (paste-add (paste-add paste-empty "one" 50 1) "two" 50 2))
(def r (first (paste-rename s "buffer1" "z")))
(write (list (rest (paste-set s "x" "tab\tx" 50 5)) (rest (paste-set s "x" "" 50 5)) (rest (paste-rename s "nosuch" "y"))
  (List map paste-name (paste-buffers r)) (paste-name (paste-top r))))
```
---
    ("invalid buffer name: tab\tx" "empty buffer name" "no buffer nosuch" ("z" "buffer0") "buffer0")

### a sample: a tab, a newline, a backslash and a control byte as C writes them, UTF-8 as it is, "..." past 200 bytes

```tmux
(import tmux/paste paste-sample)
(def esc (first (spec-bytes "^")))
(def b (fn (_ data) (list "b" data #t 0 0)))
(write (list (paste-sample (b (Str8 append "a\tb" esc "c\\d"))) (paste-sample (b "two\nlines 中"))
  (Str8 length (paste-sample (b (Str8 pad-right 205 #\y ""))))))
```
---
    ("a\\tb\\033c\\\\d" "two\\nlines 中" 203)

## the list

### each buffer led by its key, the preview's box under the list titled with the selected one and the order

```tmux
(import tmux/tree tree-enter tree-screen)
(def items (list (list "b2" "buffer2" "18:19: third") (list "n" "named" "18:19: a named buffer")
                 (list "b1" "buffer1" "18:19: second\\nline two") (list "b0" "buffer0" "18:19: first one")))
(def t (tree-enter (fn (_ o r f) items) (fn (_ tag cols rows) (list "third")) 24 80 (list 'creation 'name 'size) () #f 'normal))
(write (List map (fn (_ r) (Str8 trim-right (vt-row (tree-screen t) r))) (list 0 1 3 4 12 13 14 23)))
```
---
    ("(0) buffer2: 18:19: third" "(1) named: 18:19: a named buffer" "(3) buffer0: 18:19: first one" "" "┌ buffer2 (sort: creation) ────────────────────────────────────────────────────┐" "│ third                                                                        │" "│                                                                              │" "└──────────────────────────────────────────────────────────────────────────────┘")

### t tags a buffer and goes down: its name and text cyan, the key and the colon grey, the selected row black on yellow

```tmux
(import tmux/tree tree-enter tree-key tree-screen tree-tagged)
(def items (list (list "b2" "buffer2" "18:19: third") (list "n" "named" "18:19: a named buffer")))
(def t (first (tree-key (tree-enter (fn (_ o r f) items) (fn (_ tag cols rows) ()) 24 80 (list 'creation 'name 'size) () #f 'normal) "t")))
(def esc (first (spec-bytes "^")))
(def shown (fn (_ s) (if (null? (Str8 index-of esc s)) s (Str8 join "^" (Str8 split esc s)))))
(write (list (tree-tagged t) (List map shown (capture-lines (tree-screen t) (capture-range (tree-screen t) "0" "1") #t #f #f #f))))
```
---
    (("b2") ("^[37m(0) ^[36mbuffer2*^[37m: ^[36m18:19: third^[39m" "^[30m^[43m(1) named: 18:19: a named buffer"))

### a buffer's key picks it as Enter; q ends the mode; O sorts the next way; v hides the preview, then makes it big

```tmux
(import tmux/tree tree-enter tree-key tree-screen tree-current tree-order)
(def items (list (list "b2" "buffer2" "x") (list "n" "named" "y") (list "b1" "buffer1" "z") (list "b0" "buffer0" "w")))
(def t (tree-enter (fn (_ o r f) items) (fn (_ tag cols rows) ()) 24 80 (list 'creation 'name 'size) () #f 'normal))
(def picked (tree-key t "2"))
(def row (fn (_ t r) (Str8 trim-right (vt-row (tree-screen t) r))))
(def off (first (tree-key t "v")))
(def big (first (tree-key off "v")))
(write (list (tree-current (first picked)) (List ref 2 picked) (List ref 1 (tree-key t "q"))
  (tree-order (first (tree-key t "O"))) (row (first (tree-key t "O")) 12) (row off 12) (row big 4)))
```
---
    ("b1" "Enter" #t 'name "┌ buffer2 (sort: name) ────────────────────────────────────────────────────────┐" "" "┌ buffer2 (sort: creation) ────────────────────────────────────────────────────┐")

### the list wraps from the top to the bottom; a pane of 12 rows has no room for the preview

```tmux
(import tmux/tree tree-enter tree-key tree-screen tree-current)
(def items (list (list "b2" "buffer2" "x") (list "n" "named" "y") (list "b1" "buffer1" "z") (list "b0" "buffer0" "w")))
(def t (tree-enter (fn (_ o r f) items) (fn (_ tag cols rows) ()) 12 80 (list 'creation 'name 'size) () #f 'normal))
(write (list (tree-current (first (tree-key t "Up"))) (tree-current (first (tree-key (first (tree-key t "End")) "Down")))
  (Str8 trim-right (vt-row (tree-screen t) 6))))
```
---
    ("b0" "b2" "")

### a filter keeps its items and is noted in the title, every item shown when it keeps none; c lets it go, the selection kept

```tmux
(import tmux/tree tree-start tree-key tree-screen)
(def items (list (list "a" "a" "x") (list "b" "b" "y")))
(def build (fn (_ o r f) (if (null? f) items (List filter (fn (_ it) (str=? (first it) f)) items))))
(def start (fn (_ cols f) (tree-start build (fn (_ tag cols rows) ()) 24 cols (list 'creation) () #f 'normal () () f)))
(def rows (fn (_ t) (List map (fn (_ r) (Str8 trim-right (vt-row (tree-screen t) r))) (list 0 1 12))))
(write (list (rows (start 80 "b")) (rows (start 80 "z")) (rows (first (tree-key (start 80 "b") "c")))))
```
---
    (("(0) b: y" "" "┌ b (sort: creation) (filter: active) ─────────────────────────────────────────┐") ("(0) a: x" "(1) b: y" "┌ a (sort: creation) (filter: no matches) ─────────────────────────────────────┐") ("(0) a: x" "(1) b: y" "┌ b (sort: creation) ──────────────────────────────────────────────────────────┐"))

## the tree

choose-tree's list: a session's windows under it while it is open, a
window's panes under it, as `choose-tree` draws them for two sessions, a
of two windows, the second of two panes, and b of one.

### each child led by tmux's branch, the lines down from a parent that is not the last, an open item's - and a shut one's +

```tmux
(import tmux/tree tree-start tree-screen)
(def items
  (list (list "a" "a" "2 windows (attached)"
          (list (list "a0" "0" "one*" (list (list "p0" "0" "bash*" () #f #t)) #t #t)
                (list "a1" "1" "two" (list (list "p1" "0" "bash-" () #f #t) (list "p2" "1" "bash*" () #f #t)) #t #t))
          #t #f)
        (list "b" "b" "1 windows" (list (list "b0" "0" "bee*" (list (list "p3" "0" "bash*" () #f #t)) #f #t)) #t #f)))
(def t (tree-start (fn (_ o r f) items) (fn (_ tag cols rows) ()) 24 80 (list 'index 'name) () #f 'normal "preview" "a0" ()))
(write (List map (fn (_ r) (Str8 trim-right (vt-row (tree-screen t) r))) (list 0 1 2 3 4 5 6 7 8 12)))
```
---
    ("(0) - a: 2 windows (attached)" "(1) ├─→ - 0: one*" "(2) │   └─→ 0: bash*" "(3) └─→ - 1: two" "(4)     ├─→ 0: bash-" "(5)     └─→ 1: bash*" "(6) - b: 1 windows" "(7) └─→ + 0: bee*" "" "┌ 0 (sort: index) (view: preview) ─────────────────────────────────────────────┐")

### Right opens a shut item and Left shuts an open one; Left on a child shuts its parent and selects it; M-- shuts every top item and M-+ opens them

```tmux
(import tmux/tree tree-enter tree-key tree-screen tree-current)
(def items
  (list (list "a" "a" "2 windows" (list (list "a0" "0" "one*" () #f #t) (list "a1" "1" "two" () #f #t)) #t #f)
        (list "b" "b" "1 windows" (list (list "b0" "0" "bee*" () #f #t)) #f #f)))
(def t (tree-enter (fn (_ o r f) items) (fn (_ tag cols rows) ()) 24 80 (list 'index 'name) () #f 'normal))
(def key (fn (_ t k) (first (tree-key t k))))
(def row (fn (_ t r) (Str8 trim-right (vt-row (tree-screen t) r))))
(def opened (key (key t "End") "Right"))
(def parent (key (key t "Down") "Left"))
(def shut (key t "M--"))
(write (list (row opened 3) (row opened 4) (tree-current opened) (row (key opened "Left") 4) (row parent 0) (row parent 1)
  (tree-current parent) (row shut 1) (row (key shut "M-+") 4)))
```
---
    ("(3) - b: 1 windows" "(4) └─→ 0: bee*" "b" "" "(0) + a: 2 windows" "(1) + b: 1 windows" "a" "(1) + b: 1 windows" "(4) └─→ 0: bee*")

### tagging an item lets go of the tags below it; a tagged name has a *; a tag kept when the items are built again, new lists

```tmux
(import tmux/tree tree-enter tree-key tree-build tree-screen tree-tagged)
(def items
  (list (list "a" "a" "2 windows" (list (list "a0" "0" "one*" () #f #t) (list "a1" "1" "two" () #f #t)) #t #f)))
(def t (tree-enter (fn (_ o r f) items) (fn (_ tag cols rows) ()) 24 80 (list 'index 'name) () #f 'normal))
(def key (fn (_ t k) (first (tree-key t k))))
(def one (key (key t "Down") "t"))
(def top (key (key (key one "Up") "Up") "t"))
(def fresh (tree-enter (fn (_ o r) (list (list (list 0 1) "s" "x"))) (fn (_ tag cols rows) ()) 24 80 (list 'index) () #f 'normal))
(write (list (tree-tagged one) (Str8 trim-right (vt-row (tree-screen one) 1)) (tree-tagged top) (Str8 trim-right (vt-row (tree-screen top) 0))
  (tree-tagged (tree-build (key fresh "t")))))
```
---
    (("a0") "(1) ├─→ 0*: one*" ("a") "(0) - a*: 2 windows" ((0 1)))

### a preview drawn by a procedure, given the box's first row and column

```tmux
(import tmux/tree tree-enter tree-screen)
(def esc (first (spec-bytes "^")))
(def seen ())
(def show (fn (_ tag cols rows) (fn (_ row col) (set! seen (list tag cols rows row col)) (Str8 append esc "[14;3Hat " tag))))
(def t (tree-enter (fn (_ o r) (list (list "s" "s" "x"))) show 24 80 (list 'index) () #f 'normal))
(write (list seen (Str8 trim-right (vt-row (tree-screen t) 13))))
```
---
    (("s" 76 10 13 2) "│ at s                                                                         │")
