; # x-tmux -- a terminal multiplexer on x-lang
;
; ## tmux/match.x -- a text matched by a glob or a regular expression
;
; @author [Jon Ruttan](jonruttan@gmail.com)
; @copyright 2026 Jon Ruttan
; @license MIT No Attribution (MIT-0)
;
; What tmux's #{m:} and #{C:} ask.  A glob matches a whole text, as
; fnmatch has it with no flags: * any run of characters, / and a leading .
; among them, ? one character, [abc] one of these, [a-c] one of a range,
; [!a] and [^a] one that is none of these, a ] first in the brackets one
; of them, \ the character after it as it is.  A [ that no ] closes
; matches nothing.  The [:alpha:] classes are not here.  A regular
; expression, x/type/regex's, matches anywhere in the text; one that does
; not read matches nothing.  Either case is for the letters A to Z.

(module tmux/match)

(import x/core/doors str-byte-len str->ptr ptr-ref)

; The character at byte I of P and its bytes: (CODE . LEN).
(def %char-at
  (fn (_ p i)
    (def b (ptr-ref p i 1))
    (def len (match ((< b 192) 1) ((< b 224) 2) ((< b 240) 3) (#t 4)))
    (pair
      ((fn (self k code) (if (= k len) code (self (+ k 1) (+ (* code 64) (- (ptr-ref p (+ i k) 1) 128)))))
       1 (- b (match ((= len 1) 0) ((= len 2) 192) ((= len 3) 224) (#t 240))))
      len)))

; Whether the bracket expression of P, N bytes, whose inside starts at I
; has CODE: (HAS . END), END past its ], or nil when it has none.
(def %bracket
  (fn (_ p n i code)
    (def turned (if (< i n) ((fn (_ b) (if (= b 33) #t (= b 94))) (ptr-ref p i 1)) #f))
    (def from (if turned (+ i 1) i))
    ((fn (self k has)
       (match
         ((<= n k) ())
         ((if (= (ptr-ref p k 1) 93) (< from k) #f) (pair (if turned (not has) has) (+ k 1)))
         (#t
           ((fn (_ low)
              (def after (+ k (rest low)))
              (if (if (< (+ after 1) n) (if (= (ptr-ref p after 1) 45) (not (= (ptr-ref p (+ after 1) 1) 93)) #f) #f)
                ((fn (_ high)
                   (self (+ after 1 (rest high)) (if has #t (if (<= (first low) code) (<= code (first high)) #f))))
                 (%char-at p (+ after 1)))
                (self after (if has #t (= code (first low))))))
            (%char-at p k)))))
     from #f)))

; Whether the glob PATTERN matches all of TEXT.
(def glob-match?
  (fn (_ pattern text)
    (def p (str->ptr pattern))
    (def n (str-byte-len pattern))
    (def t (str->ptr text))
    (def m (str-byte-len text))
    ; PATTERN from I against TEXT from J, STAR where the last * was met,
    ; (I . J) past it, or nil: a mismatch gives that * a character more
    ((fn (self i j star)
       (def again
         (fn (_)
           (if (if (null? star) #t (<= m (rest star))) #f
             ((fn (_ next) (self (first star) next (pair (first star) next)))
              (+ (rest star) (rest (%char-at t (rest star))))))))
       (def c (if (< i n) (ptr-ref p i 1) -1))
       (match
         ((= c 42) (self (+ i 1) j (pair (+ i 1) j)))
         ((= j m) (if (= i n) #t #f))
         ((= c -1) (again))
         ((= c 63) (self (+ i 1) (+ j (rest (%char-at t j))) star))
         ((= c 91)
           ((fn (_ at)
              ((fn (_ r) (if (if (null? r) #f (first r)) (self (rest r) (+ j (rest at)) star) (again)))
               (%bracket p n (+ i 1) (first at))))
            (%char-at t j)))
         (#t
           ((fn (_ k) (if (= (ptr-ref p k 1) (ptr-ref t j 1)) (self (+ k 1) (+ j 1) star) (again)))
            (if (if (= c 92) (< (+ i 1) n) #f) (+ i 1) i)))))
     0 0 ())))

; x/type/regex loaded once, at the first regular expression.
(def %regex-loaded #f)
(def regex-read
  (fn (_ text)
    (guard (e #f)
      (unless %regex-loaded (do (import x/type/regex) (set! %regex-loaded #t)))
      (Regex compile text))))

; PATTERN as a question of a text, (fn (_ text)): whether it matches, as a
; regular expression when REGEX, else a glob, FOLD matching either case.
(def matcher
  (fn (_ pattern regex fold)
    (def folded (fn (_ s) (if fold (Str8 downcase s) s)))
    ; a \ and the letter after it stay, for \W is not \w
    (def asked
      (if (not regex) (folded pattern)
        ((fn (self parts)
           (if (null? (rest parts)) (folded (first parts))
             (Str8 append (folded (first parts)) "\\"
               ((fn (_ next)
                  (match
                    ((= (str-byte-len next) 0) (if (null? (rest (rest parts))) "" (Str8 append "\\" (self (rest (rest parts))))))
                    (#t (Str8 append (Str8 sub 0 1 next) (self (pair (Str8 sub 1 (- (Str8 length next) 1) next) (rest (rest parts))))))))
                (first (rest parts))))))
         (Str8 split "\\" pattern))))
    (if (not regex) (fn (_ text) (glob-match? asked (folded text)))
      ((fn (_ rx) (if (eq? rx #f) (fn (_ text) #f) (fn (_ text) (not (null? (Regex find-at (folded text) 0 rx))))))
       (regex-read asked)))))

(provide tmux/match glob-match? regex-read matcher)
