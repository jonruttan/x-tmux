# Formats
# @weight 1

tmux/format: a format expanded as tmux expands one, and the time
conversions its status line writes.  Each expansion is the one tmux 3.8's
display-message -p gives for the same format and values.

## values

### a name's value, a one-letter name's, and nothing for a name with none

```tmux
(def vars (list (pair "session_name" "abcdef") (pair "window_index" "0") (pair "window_name" "sh")
                (pair "window_flags" "*") (pair "path" "/usr/local/bin")))
(def look (fn (_ n) ((fn (_ e) (if (null? e) () (rest e))) (Assoc find n vars))))
(write (list (format-expand "[#{session_name}] #I:#W#F" look) (format-expand "[#{nosuch}]#X" look)))
```
---
    ("[abcdef] 0:sh*" "[]#X")

### ## #, and #} for # , and }, a #[style] kept, and a #(command) empty when the lookup has none

```tmux
(def look (fn (_ n) ()))
(write (list (format-expand "a##b#,c#}d" look) (format-expand "#[fg=red]x#(true)y" look)
             (format-expand "a#" look) (format-expand "a#{session_name" look)))
```
---
    ("a#b,c}d" "#[fg=red]xy" "a" "a")

### a #(command) asked for by "(" and the command, its formats expanded first, its ( ) nested, and one not closed ending the text

```tmux
(def look
  (fn (_ n)
    (match
      ((str=? n "session_name") "work")
      ((if (< 0 (Str8 length n)) (str=? (Str8 sub 0 1 n) "(") #f) (Str8 append "<" n ">"))
      (#t ()))))
(write (list (format-expand "a#(echo #{session_name})b" look) (format-expand "#(echo $(date) (x))|" look)
             (format-expand "a#(echo" look)))
```
---
    ("a<(echo work>b" "<(echo $(date) (x)>|" "a")

## conditions

### a name's value or a format's, true when not empty and not 0, and no else empty

```tmux
(def vars (list (pair "session_name" "abcdef") (pair "window_flags" "") (pair "zero" "0")))
(def look (fn (_ n) ((fn (_ e) (if (null? e) () (rest e))) (Assoc find n vars))))
(write (List map (fn (_ f) (format-expand f look))
            (list "#{?#{==:a,a},yes,no}" "#{?nosuch,yes,no}" "#{?session_name,yes}|" "#{?zero,yes,no}"
                  "#I:#W#{?window_flags,#{window_flags}, }|")))
```
---
    ("yes" "no" "yes|" "no" ": |")

### a comparison 1 or 0, strings in order, || and && joining

```tmux
(def look (fn (_ n) ()))
(write (format-expand "#{==:a,a} #{!=:a,b} #{<:2,10} #{>:2,10} #{<=:a,a} #{||:0,} #{&&:1,x} #{||:,}" look))
```
---
    "1 1 0 1 1 0 1 0"

## modifiers

### a value's first characters, its last, all of a short one, and a format's

```tmux
(def look (fn (_ n) (if (str=? n "session_name") "abcdef" ())))
(write (format-expand "#{=3:session_name}|#{=-3:session_name}|#{=9:session_name}|#{=2:#{session_name}}|#{=2:abc}" look))
```
---
    "abc|def|abcdef|ab|"

### a path's last part and the rest, and a literal

```tmux
(def look (fn (_ n) (if (str=? n "path") "/usr/local/bin" ())))
(write (format-expand "#{b:path}|#{d:path}|#{d:nosuch}#{b:nosuch}|#{l:#{x}}" look))
```
---
    "bin|/usr/local||#{x}"

## time

### the status line's conversions, others as they are

```tmux
(import x/sys/date)
(write (format-time "%H:%M %d-%b-%y|%a %A %B %e %j|%I%p %T %D %F|%% %q" (Date from-unix 1234567890)))
```
---
    "23:31 13-Feb-09|Fri Friday February 13 044|11PM 23:31:30 02/13/09 2009-02-13|% %q"

### %k and %l, an hour of one digit led by a space

```tmux
(import x/sys/date)
(write (List map (fn (_ t) (format-time "%k|%l" (Date from-unix t))) (list 11100 1234567890 0)))
```
---
    (" 3| 3" "23|11" " 0|12")

## matching

What tmux 3.8a's display-message -p gives for the same format.

### m: a glob that matches the whole of a text, a regular expression anywhere in it, and either case

```tmux
(def look (fn (_ n) (if (str=? n "window_name") "alpha" ())))
(def all (fn (_ fs) (List map (fn (_ f) (format-expand f look)) fs)))
(write (list (all (list "#{m:al*,#{window_name}}" "#{m:al,#{window_name}}" "#{m:#{window_name},alpha}" "#{m:AL*,alpha}"))
             (all (list "#{m/r:^al,#{window_name}}" "#{m/r:^(al|ga),gamma}" "#{m/r:^pha,alpha}" "#{m/r:[,x}"))
             (all (list "#{m/i:AL*,#{window_name}}" "#{m/ri:AL,alpha}" "#{m/ir:AL,alpha}"))))
```
---
    (("1" "0" "1" "0") ("1" "1" "0" "0") ("1" "1" "1"))

### m's glob ends at the first comma, the text being all after it; with no comma there is nothing

```tmux
(def look (fn (_ n) ()))
(write (List map (fn (_ f) (format-expand f look))
  (list "#{m:*a,b*,alpha}" "#{m:a,a,b}" "#{m:*a#,b*,xa#,by}" "#{m:,}" "#{m:,a}" "#{m:a}")))
```
---
    ("1" "0" "1" "1" "0" "")

### C: the first of the screen's lines that has the glob, by number from 1; 0 for none, or with no screen

```tmux
(def look (fn (_ n) (if (str=? n "C:") "\n\nNeedle one\nx1 a,b [z]\nlast" ())))
(def all (fn (_ fs) (List map (fn (_ f) (format-expand f look)) fs)))
(write (list (all (list "#{C:needle}" "#{C:Needle}" "#{C:N?edle}" "#{C:x[1]}" "#{C:a,b}" "#{C:last }" "#{C:}"))
             (all (list "#{C/i:needle}" "#{C/r:^Nee.*e$}" "#{C/ri:^nee}" "#{C/r:^eed}" "#{C/r:st$}" "#{C/r:[}"))
             (format-expand "#{?#{C:one},y,n}" look) (format-expand "#{C:one}" (fn (_ n) ()))))
```
---
    (("0" "3" "3" "4" "4" "0" "1") ("3" "3" "3" "0" "5" "0") "y" "0")
