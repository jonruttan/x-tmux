# Matching
# @weight 1

tmux/match: the glob and the regular expression that #{m:} and #{C:}
ask, as tmux 3.8a answers them.

## globs

### * any run, a / and a leading . in it too; ? one character, of any width

```tmux
(import tmux/match glob-match?)
(def all (fn (_ xs) (List map (fn (_ x) (glob-match? (first x) (rest x))) xs)))
(write (list (all (list (pair "" "") (pair "" "a") (pair "*" "") (pair "*" ".a") (pair "*/b" "a/b") (pair "a*" "a")))
             (all (list (pair "a*c*e" "abcde") (pair "a*c*e" "abcdef") (pair "*ab" "aab") (pair "*aab*" "aaab")))
             (all (list (pair "a?pha" "alpha") (pair "a?" "a") (pair "é?" "éa") (pair "?a" "éa") (pair "*?a" "éa")))))
```
---
    ((#t #f #t #t #t #t) (#t #f #t #t) (#t #f #t #t #t))

### brackets: one of them, a range, none of them after ! or ^, a ] first one of them; unclosed, nothing

```tmux
(import tmux/match glob-match?)
(def all (fn (_ xs) (List map (fn (_ x) (glob-match? (first x) (rest x))) xs)))
(write (list (all (list (pair "[a-c]lpha" "alpha") (pair "[a-c]" "d") (pair "[xyz]" "y") (pair "[a-]" "-")))
             (all (list (pair "[!a]*" "beta") (pair "[^a]*" "beta") (pair "[!b]*" "beta") (pair "[à-ê]" "é")))
             (all (list (pair "[]]x" "]x") (pair "[" "[") (pair "a[" "a[") (pair "*[z]*" "a z b")))))
```
---
    ((#t #f #t #t) (#t #t #f #t) (#t #f #f #t))

### \ takes the next character as it is

```tmux
(import tmux/match glob-match?)
(write (List map (fn (_ x) (glob-match? (first x) (rest x))) (list (pair "\\*" "*") (pair "\\*" "a") (pair "\\[a]" "[a]") (pair "a\\?" "ab"))))
```
---
    (#t #f #t #f)

## either case

### a letter folded in the pattern and the text, one after a \ in a regular expression kept

```tmux
(import tmux/match matcher)
(def asks (fn (_ p regex fold text) ((matcher p regex fold) text)))
(write (list (asks "AL*" #f #t "alpha") (asks "al*" #f #f "ALPHA") (asks "AL" #t #t "xalpha")
             (asks "A\\W" #t #t "a-") (asks "A\\W" #t #t "ab") (asks "\\[A" #t #t "x[a") (asks "[" #t #t "[")))
```
---
    (#t #f #t #t #f #t #f)
