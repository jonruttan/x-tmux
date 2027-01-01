# Clock
# @weight 1

tmux/clock: the clock clock-mode shows, as tmux 3.8's window-clock.c
draws it: the time by clock-mode-style, and its characters' cells by
that file's table.  In a case's string, ^ is ESC.

## the time

### each style's, the hour of a 12-hour one led by a space when it is one digit, and midnight 12

```tmux
(import x/sys/date)
(import tmux/clock clock-text)
(def styles (list "12" "24" "12-with-seconds" "24-with-seconds"))
(write (List map (fn (_ t) (List map (fn (_ s) (clock-text s (Date from-unix t))) styles)) (list 1234567890 11100 0)))
```
---
    (("11:31 PM" "23:31" "11:31:30 PM" "23:31:30") (" 3:05 AM" "03:05" " 3:05:00 AM" "03:05:00") ("12:00 AM" "00:00" "12:00:00 AM" "00:00:00"))

## the drawing

### every character it has, in the smallest screen five of them fit

```tmux
(import tmux/clock clock-draw)
(def drawn
  (fn (_ text rows cols)
    (def h (spec-feed! vt-feed-pure! (vt-make rows cols) (clock-draw text rows cols "34" "44")))
    (List map (fn (_ r) (Str8 trim-right (vt-row h r))) (list 0 1 2 3 4))))
(write (list (drawn "01234" 6 30) (drawn "56789" 6 30) (drawn ":APM" 6 24)))
```
---
    (("#####     # ##### ##### #   #" "#   #     #     #     # #   #" "#   #     # ##### ##### #####" "#   #     # #         #     #" "#####     # ##### #####     #") ("##### ##### ##### ##### #####" "#     #         # #   # #   #" "##### #####     # ##### #####" "    # #   #     # #   #     #" "##### #####     # ##### #####") ("      ##### ##### #   #" "  #   #   # #   # ## ##" "      ##### ##### # # #" "  #   #   # #     #   #" "      #   # #     #   #"))

### in the middle of a larger screen, plain text in the middle of one too small, and nothing in one narrower than the text

```tmux
(import tmux/clock clock-draw)
(def drawn (fn (_ rows cols) (spec-feed! vt-feed-pure! (vt-make rows cols) (clock-draw "11:11" rows cols "34" "44"))))
(def row (fn (_ rows cols r) (Str8 trim-right (vt-row (drawn rows cols) r))))
(write (list (row 23 80 7) (row 23 80 8) (row 23 80 12) (row 23 80 13) (row 24 29 12) (row 5 80 2) (row 7 5 3) (row 7 4 3)))
```
---
    ("" "                             #     #           #     #" "                             #     #           #     #" "" "            11:11" "                                      11:11" "11:11" "")

### the screen cleared, then each run of cells a # in the colour on the colour, or the text in the colour alone

```tmux
(import tmux/clock clock-draw)
(def esc (first (spec-bytes "^")))
(def shown (fn (_ s) (Str8 join "^" (Str8 split esc s))))
(write (list (shown (clock-draw "1" 6 6 "34" "44")) (shown (clock-draw "1" 5 6 "34" "44")) (shown (clock-draw "11" 5 1 "34" "44"))))
```
---
    ("^[0m^[H^[2J^[34;44m^[1;5H#^[2;5H#^[3;5H#^[4;5H#^[5;5H#^[0m" "^[0m^[H^[2J^[3;4H^[34m1^[0m" "^[0m^[H^[2J")
