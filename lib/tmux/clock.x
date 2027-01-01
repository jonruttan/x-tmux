; # x-tmux -- a terminal multiplexer on x-lang
;
; ## tmux/clock.x -- the clock clock-mode shows, and its digits
;
; @author [Jon Ruttan](jonruttan@gmail.com)
; @copyright 2026 Jon Ruttan
; @license MIT No Attribution (MIT-0)
;
; A clock is as tmux 3.8's window-clock.c draws it: characters 5 cells
; wide and 5 rows high, a column between them, in the middle of the pane,
; each cell a # in the clock's colour on that colour; the time as plain
; text in a pane too small for that, and nothing in one too narrow for
; the text.  The panes' numbers are drawn in the same digits.

(module tmux/clock)

(import x/core/doors ptr-set! str-make str->ptr str-byte-len)
(import tmux/num tmux-num)
(import tmux/format format-time)

(def %num tmux-num)
(def %esc ((fn (_ s) (ptr-set! (str->ptr s) 0 27 1) s) (str-make 1)))

; Each character's five rows, a letter a row: F all 5 cells, S the first
; and the last, L the first, R the last, C the middle one, D all but the
; middle one, T the first, the middle and the last, N none.
(def %shapes
  (lit (("0" . "FSSSF") ("1" . "RRRRR") ("2" . "FRFLF") ("3" . "FRFRF") ("4" . "SSFRR") ("5" . "FLFRF") ("6" . "FLFSF")
        ("7" . "FRRRR") ("8" . "FSFSF") ("9" . "FSFRF") (":" . "NCNCN") ("A" . "FSFSS") ("P" . "FSFLL") ("M" . "SDTSS"))))
; The cells of a row's letter, each run (COLUMN WIDTH).
(def %rows
  (lit (("F" (0 5)) ("S" (0 1) (4 1)) ("L" (0 1)) ("R" (4 1)) ("C" (2 1)) ("D" (0 2) (3 2)) ("T" (0 1) (2 1) (4 1)) ("N"))))
(def %of (fn (_ key table) ((fn (_ e) (if (null? e) () (rest e))) (List find (fn (_ e) (str=? (first e) key)) table))))

; The runs (COLUMN WIDTH) of row J of character C, none for one the clock
; has no shape for.
(def clock-runs
  (fn (_ c j)
    (def shape (%of c %shapes))
    (if (null? shape) () (%of (Str8 sub j 1 shape) %rows))))

; Date D, as Date local gives one, as clock-mode-style STYLE writes it.
(def clock-text
  (fn (_ style d)
    (format-time
      (match
        ((str=? style "12") "%l:%M %p")
        ((str=? style "12-with-seconds") "%l:%M:%S %p")
        ((str=? style "24-with-seconds") "%H:%M:%S")
        (#t "%H:%M"))
      d)))

; What draws TEXT on a cleared screen of ROWS by COLS, FG and BG the
; SGR parameters of its colour.
(def clock-draw
  (fn (_ text rows cols fg bg)
    (def n (str-byte-len text))
    (def half (fn (_ k) (Num quotient k 2)))
    (def at (fn (_ row col) (Str8 append %esc "[" (%num (+ row 1)) ";" (%num (+ col 1)) "H")))
    (def in (fn (_ sgr) (Str8 append %esc "[" sgr "m")))
    (def clear (Str8 append (in "0") %esc "[H" %esc "[2J"))
    (match
      ((if (< cols n) #t (< rows 1)) clear)
      ((if (< cols (* 6 n)) #t (< rows 6))
        (Str8 append clear (at (half rows) (- (half cols) (half n))) (in fg) text (in "0")))
      (#t
        (do (def top (- (half rows) 3))
            (def left (- (half cols) (* 3 n)))
            (def row
              (fn (_ j)
                ((fn (self i)
                   (if (= i n) ()
                     (List append (List map
                       (fn (_ run)
                         (Str8 append (at (+ top j) (+ left (+ (* 6 i) (first run)))) (Str8 sub 0 (List ref 1 run) "#####")))
                       (clock-runs (Str8 sub i 1 text) j)) (self (+ i 1)))))
                 0)))
            (Str8 append clear (in (Str8 append fg ";" bg))
              (Str8 join "" (List flat-map row (lit (0 1 2 3 4)))) (in "0")))))))

(provide tmux/clock clock-runs clock-text clock-draw)
