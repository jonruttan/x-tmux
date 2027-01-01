# A command line
# @weight 1

tmux/command: a line typed at C-b : read as tmux reads one.  Each
message is the one tmux 3.8 shows on its status line for the same line.

## words

### commands separated by ;, words by spaces, quotes kept together

```tmux
(write (command-parse "rename-window \"a b\"; neww"))
```
---
    (#t (("rename-window" () ("a b")) ("new-window" () ())))

### a ; inside a word separates too, and an escaped one does not

```tmux
(write (list (command-parse "renamew x;neww") (command-parse "renamew x\;y")))
```
---
    ((#t (("rename-window" () ("x")) ("new-window" () ()))) (#t (("rename-window" () ("x;y")))))

### single quotes as they are, a backslash in double quotes escaping, a quote left open running to the end

```tmux
(write (list (command-parse "renamew 'a\\b'") (command-parse "renamew \"q\\\"x\"") (command-parse "renamew 'abc")))
```
---
    ((#t (("rename-window" () ("a\\b")))) (#t (("rename-window" () ("q\"x")))) (#t (("rename-window" () ("abc")))))

### a backslash at the end is a syntax error, and an empty line no commands

```tmux
(write (list (command-parse "renamew a\\") (command-parse "") (command-parse "   ")))
```
---
    ((#f "syntax error") (#t ()) (#t ()))

## names

### an alias, a whole name, or a prefix of only one name

```tmux
(write (list (command-find "splitw") (command-find "split") (command-find "next") (command-find "lastp")))
```
---
    ((#t "split-window") (#t "split-window") (#t "next-window") (#t "last-pane"))

### an unknown name, and a prefix of several

```tmux
(write (list (command-find "bar") (command-find "n")))
```
---
    ((#f "unknown command: bar") (#f "ambiguous command: n, could be: new-pane, new-session, new-window, next-layout, next-window"))

### the names a prefix completes to, in tmux's order

```tmux
(write (list (command-matches "sel") (command-matches "split-w") (command-matches "z")))
```
---
    (("select-layout" "select-pane" "select-window") ("split-window") ())

### a line with an unknown command runs none of it

```tmux
(write (list (command-parse "foo; neww") (command-parse "neww; foo")))
```
---
    ((#f "unknown command: foo") (#f "unknown command: foo"))

## flags and arguments

### flags alone or together, a value in the next word or the same one

```tmux
(write (list (command-parse "split-window -hv") (command-parse "selectp -t 1") (command-parse "selectp -t1")
             (command-parse "selectp -l -- ")))
```
---
    ((#t (("split-window" (("h" . #t) ("v" . #t)) ()))) (#t (("select-pane" (("t" . "1")) ()))) (#t (("select-pane" (("t" . "1")) ()))) (#t (("select-pane" (("l" . #t)) ()))))

### an unknown flag, a value missing, too few and too many arguments

```tmux
(List for-each (fn (_ line) (write (List ref 1 (command-parse line))) (write "|"))
  (list "split-window -x" "detach-client -x" "selectp -t" "kill-window -t" "rename-window" "rename-window a b"))
```
---
    "command split-window: unknown flag -x""|""command detach-client: unknown flag -x""|""command select-pane: -t expects an argument""|""command kill-window: -t expects an argument""|""command rename-window: too few arguments (need at least 1)""|""command rename-window: too many arguments (need at most 1)""|"

### a flag given twice kept twice, a value for each, and the words after the first argument its arguments

```tmux
(write (command-parse "popup -EE -e A=1 -e B=2 -w 50% top -d"))
```
---
    (#t (("display-popup" (("E" . #t) ("E" . #t) ("e" . "A=1") ("e" . "B=2") ("w" . "50%")) ("top" "-d"))))

### a value looked up

```tmux
(def c (List ref 1 (first (List ref 1 (command-parse "selectp -l -t 2")))))
(write (list (command-flag c "t") (command-flag c "l") (command-flag c "U")))
```
---
    ("2" #t ())

## written back

### a command whole, its bare flags together and in order, then each with a value, ; between commands

```tmux
(write (command-print (List ref 1 (command-parse "selectw -t 1 -l ; send -l -t 0 x ; neww -d -n nm -t 3 ; setenv -gF A '#{b}' ; display-popup -E 'echo hi'"))))
```
---
    "select-window -l -t 1 ; send-keys -l -t 0 x ; new-window -d -n nm -t 3 ; set-environment -Fg A \"#{b}\" ; display-popup -E \"echo hi\""

### each word quoted as tmux quotes it: "..." for a space, # ' ; $ { } %, '...' for a ", a backslash before one such alone or a ~ that starts

```tmux
(write (command-print (List ref 1 (command-parse "send -t 0 hello 'two words' '' 'a\"b' 'x$y' 'semi;colon' 'a#b' \"it's\" 'pct%x' 'back\\slash' '~home' '~' ';' '$' '\"' ' ' '~a b' 'a`c'"))))
```
---
    "send-keys -t 0 hello \"two words\" '' 'a\"b' \"x\\$y\" \"semi;colon\" \"a#b\" \"it's\" \"pct%x\" back\\\\slash \\~home \\~ \\; \\$ \\\" \" \" \"\\~a b\" a`c"

### a block as braces, its commands with ; between them and -- dropped, an empty one {  }, and \; between commands for list-keys

```tmux
(write (list (command-print (List ref 1 (command-parse "command-prompt -I \"#W\" { rename-window -- \"%%\" } ; if -F 1 { display a ; display b } {}")))
             (command-print-escaped (List ref 1 (command-parse "display a ; display b")))))
```
---
    ("command-prompt -I \"#W\" { rename-window \"%%\" } ; if-shell -F 1 { display-message a ; display-message b } {  }" "display-message a \\; display-message b")

## usage

### tmux's usage with only the flags x-tmux takes, a group's letters kept or the whole group gone, and an alias

```tmux
(write (list (command-usage "clear-history") (command-usage "list-keys") (command-usage "show-messages")
             (command-alias "list-keys") (command-alias "kill-server")))
```
---
    ("[-H] [-t target-pane]" "[-1aN] [-P prefix-string][-T key-table] [key]" "" "lsk" ())

### display-popup's usage without -c, the client x-tmux has one of a session

```tmux
(write (list (command-usage "display-popup") (command-alias "display-popup")))
```
---
    ("[-BCEkN] [-b border-lines] [-d start-directory] [-e environment] [-h height] [-s style] [-S border-style] [-t target-pane] [-T title] [-w width] [-x position] [-y position] [shell-command [argument ...]]" "popup")

### display-menu's usage without -c, and its flags up to the first item, a block among its arguments

```tmux
(write (list (command-usage "display-menu") (command-parse "menu -O -C - -x W One o {killp} '' -Two t 'setb x'")))
```
---
    ("[-MO] [-b border-lines] [-C starting-choice] [-H selected-style] [-s style] [-S border-style] [-t target-pane] [-T title] [-x position] [-y position] name [key] [command] ..." (#t (("display-menu" (("O" . #t) ("C" . "-") ("x" . "W")) ("One" "o" "killp" "" "-Two" "t" "setb x") (2)))))
