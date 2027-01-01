#!/bin/sh
# tests/oracle/panes.sh -- x-tmux's session, run inside a real tmux pane.
#
# Usage: X=/path/to/x sh tests/oracle/panes.sh
#
# tmux is the terminal here: x-tmux runs in a detached tmux session of
# 80x24, keys are sent to it with send-keys, and what it draws is read
# back with capture-pane.  Each pane's shell is /bin/sh.
#
#   type      a command typed in the first pane, and its output
#   alt       a program on the alternate screen, its screen gone when it
#             leaves, the shell's lines back
#   utf8      wide and combining characters, each in its cells
#   styles    256 colours, RGB, italics and underscore drawn as tmux draws
#             them; a program's ?25l hiding the cursor, ?25h showing it
#   split -h  C-b %: a second pane right of the first, the border between,
#             each pane's terminal its own size (stty size)
#   split -v  C-b ": a third pane below the second
#   next      C-b o from the last pane comes back to the first
#   kill      C-b x, asked and answered y: the active pane gone, its
#             sibling given its space
#   exit      a pane's shell exiting removes the pane
#   zoom      C-b z: the active pane over the whole window, Z on the
#             status line, and back
#   arrows    C-b Left and Right: the pane that way, a zoomed pane put
#             back first
#   borders   C-b C-arrows and M-arrows: the border moved 1 and 5 cells,
#             an arrow repeating without the prefix
#   last      C-b ;: the pane active before, and back
#   swap      C-b { and }: the pane swapped with the one before and after,
#             taking its cell's size
#   rotate    C-b C-o and M-o: the panes moved on and back through the
#             cells, the pane moved into the active cell active
#   layouts   C-b M-2, M-1, Space: even-vertical, even-horizontal, and
#             the one after the last given
#   numbers   C-b q: each pane's size at its top right, its number red or
#             blue; a digit picking that pane, another key not typed, and
#             gone after a second
#   resize    the window grown to 100x30: the pane's terminal follows
#   copy      C-b [ and C-b PgUp: the history paged through, the position
#             at the top right after the time the top row was kept, q and
#             a page down to the bottom leaving
#   search    C-b [ then C-r: the prompt on the pane's bottom row, each key
#             searching, the matches black on cyan and the one the cursor
#             is on black on magenta, Enter keeping it with the count by
#             the position, q leaving
#   jumps     F asking for one key on the pane's bottom row, the key the
#             answer; F, f and T moving the cursor by it on its row
#   paste     two rows selected with emacs's keys and drawn black on
#             yellow, M-w copying them, C-b ] typing them to a cat; a
#             row the pane wrapped copied from C-a to C-e as one line; R's
#             rectangle drawn and copied by its columns
#   buffers   C-b # listing them over the pane; C-b = choosing one, the
#             newest first with its key, the selected row black on yellow
#             and the preview's box, Down and Enter pasting the second;
#             C-b - deleting the newest automatic one
#   menu      display-menu's box in the middle of the window, Down and
#             Enter running an item; C-b < on the window's name and C-b >,
#             whose h splits the pane
#   clock     C-b t: the time over the pane, a key putting it away
#   find      C-b f and a text on the screen: the tree of the panes that
#             have it, c showing every one
#   windows   C-b c, 1, l, n, p: windows made and shown, the status line
#             listing them with tmux's flags; a missing number refused for
#             a moment; C-b & asked, a no keeping the window and a yes
#             killing it; a window's last pane exiting closing it
#   detach    C-b d: the client leaves with status 0 and tmux's line, the
#             session kept by the server
#   ls        the session listed as tmux lists one
#   attach    the session back, as it was left; a session that is not
#             there refused as tmux refuses it
#   names     a window named after its foreground program, [tmux] in copy
#             mode, the shell's name back; C-b , edited and Escaped, then
#             taken, the name kept
#   prompt    C-b :: a command run, an unknown one refused, the history,
#             Tab completing and offering names, commands split by ; run
#             in order, a pane not there stopping the rest
#   status    status-left and status-right's formats at each end, the
#             windows' format justified right, status-style's colours,
#             display-message on the status line and -p in view mode,
#             status off giving the pane every row and set status back
#   exited    the last pane's shell exiting ends the session, the client
#             and the server
#   kill      kill-server ends a session made with new -d, and the server
#   config    -f FILE read as the server starts, a session made with no
#             command after it: its prefix, bind and bind
#             -n, a block over lines; source-file from the prompt, a file
#             not there refused, one that does not read shown and not run;
#             each line's error at start shown over the first pane; a
#             file's #() in status-right, a run-shell calling back into
#             the server, if-shell's choice, and run-shell from the prompt
#   shell     commands from a shell, run against x-tmux and against tmux
#             on a socket of its own, their output and status the same:
#             has-session, display -p, targets, split-window, new-window
#             and select-layout -t, list-windows and list-panes in their
#             forms, show-options, rename-session, send-keys' bytes,
#             kill-session, capture-pane, wait-for, pipe-pane, a pane's
#             cursor_x and cursor_y, run-shell, if-shell, #() and setw, set-environment and
#             show-environment, set-hook, show-hooks and the hooks going
#             off, swap-window, move-window, break-pane and join-pane
#             within and across sessions, the buffers' set-buffer,
#             list-buffers, delete-buffer and
#             paste-buffer -b, show-buffer, save-buffer and load-buffer
#             with files and the shell's own input and output,
#             clear-history, list-keys, list-commands, list-clients,
#             show-window-options and show-messages, and the errors of
#             each
#
# x-tmux runs from a shell in a tmux pane, each on a socket of its own, -f
# /dev/null keeping the tester's own tmux.conf out of both.
#
# The real tmux is the oracle twice over: it runs the test, and the sizes
# and layouts asserted are the ones it gives its own panes.
set -u
X=${X:-x}
BUNDLE="$(cd "$(dirname "$0")/../.." && pwd)"
# Every shell a pane starts is interactive and records the keys sent to
# it.  Both servers hand this to their panes, so none of it reaches the
# tester's history file, which a shell with no rc file also cuts to its
# default length on exit.
export HISTFILE=/dev/null
# A run stopped by a kill, the guard's, never reaches its trap, and its
# servers live on: tmux's on sockets named for its pid, x-tmux's in its
# directory, which holds its pid.  Each of a run that is gone is ended
# first, a pid counting as the run's only while it is a panes.sh.
gone() { ! ps -o command= -p "$1" 2>/dev/null | grep -q 'oracle/panes\.sh'; }
for k in "${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)"/xtmux-oracle-*; do
	[ -S "$k" ] && gone "${k##*-}" || continue
	env -u TMUX -u TMUX_PANE tmux -S "$k" kill-server 2>/dev/null
	rm -f "$k"
done
for d in "${TMPDIR:-/tmp}"/x-tmux-oracle.*; do
	[ -f "$d/pid" ] && gone "$(cat "$d/pid")" || continue
	for l in oracle oracle-sh; do
		X_BUNDLE_DIR=$d/bundles/ TMUX_TMPDIR=$d $X -l tmux -- -L $l kill-server 2>/dev/null
	done
	rm -rf "$d"
done
fx=$(mktemp -d "${TMPDIR:-/tmp}/x-tmux-oracle.XXXXXX")
echo $$ >"$fx/pid"
mkdir -p "$fx/bundles"
ln -s "$BUNDLE" "$fx/bundles/x-tmux"
# The bundles x-tmux needs (vt), from X_BUNDLE_DIR when the tester gives one.
for b in ${X_BUNDLE_DIR:+"$X_BUNDLE_DIR"/*}; do
	[ -f "$b/bundle.xon" ] && [ "$(cd "$b" && pwd -P)" != "$(cd "$BUNDLE" && pwd -P)" ] && ln -s "$b" "$fx/bundles/${b##*/}"
done
s=xtmux-oracle-$$
c=/tmp/xtc$$
r=xtmux-oracle-sh-$$
# The tmux the test runs in, on a socket of its own with no tmux.conf: the
# tester's server, its sessions and the panes a client of theirs shows are
# never sent a key, and a session the tester's config restores never lands
# in this one.
o=xtmux-oracle-outer-$$
tmux() { env -u TMUX -u TMUX_PANE tmux -L "$o" -f /dev/null "$@"; }
trap 'tmux kill-server 2>/dev/null; X_BUNDLE_DIR=$fx/bundles/ TMUX_TMPDIR=$fx $X -l tmux -- -L oracle kill-server 2>/dev/null; env tmux -L $r kill-server 2>/dev/null; X_BUNDLE_DIR=$fx/bundles/ TMUX_TMPDIR=$fx $X -l tmux -- -L oracle-sh kill-server 2>/dev/null; rm -f "$c" "${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)/$o" "${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)/$r"; rm -rf "$fx"' EXIT
failed=0

screen() { tmux capture-pane -p -t "$s" | sed 's/ *$//'; }
row() { screen | sed -n "$1p"; }
# Waits up to 60 seconds for TEXT on the screen.
wait_for() {
	i=0
	while ! screen | grep -qF -- "$1"; do
		i=$((i + 1))
		[ $i -lt 120 ] || return 1
		sleep 0.5
	done
}
check() {
	if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAIL: $1 -- got '$2', want '$3'" >&2; screen >&2; failed=1; fi
}

# The pane gets the tester's PATH: the shell tmux starts it with may put
# another x first.
tmux new-session -d -s "$s" -x 80 -y 24 \
	"env PATH='$PATH' SHELL=/bin/sh PS1='$ ' VISUAL= EDITOR= X_BUNDLE_DIR=$fx/bundles/ TMUX_TMPDIR=$fx /bin/sh"
xt="$X -l tmux -- -L oracle -f /dev/null"
# The name tmux gives a window whose program is /bin/sh, which x-tmux's
# panes run: x-tmux names its windows as tmux does.
tmux new-window -d -t "$s" -n probe /bin/sh
sleep 1
W=$(tmux display -p -t "$s:probe" '#{pane_current_command}')
tmux kill-window -t "$s:probe"
# The status line's row without status-right's default, the host in
# quotes and the time.
H=$(tmux display -p '#{host}')
bar() { row "$1" | sed "s/ *\"$H\" [0-9][0-9]:[0-9][0-9] [0-9][0-9]-[A-Z][a-z][a-z]-[0-9][0-9]\$//"; }
tmux send-keys -t "$s" "$xt new 2>$fx/err; echo EXIT \$?" Enter
wait_for "[0] 0:$W*" || { echo "FAIL: no status line" >&2; cat "$fx/err" >&2; exit 1; }

# type
tmux send-keys -t "$s" 'echo one; echo two' Enter
wait_for 'two'
check "type -- the command's output in the pane" "$(screen | grep -c '^one$') $(screen | grep -c '^two$')" "1 1"
check "type -- the status line on the bottom row" "$(bar 24)" "[0] 0:$W*"
check "type -- status-right's pane title and time at its right end" \
	"$(row 24 | grep -cE "^\[0\] 0:$W\* +\"$H\" [0-9]{2}:[0-9]{2} [0-9]{2}-[A-Z][a-z]{2}-[0-9]{2}\$") $(row 24 | wc -c | tr -d ' ')" "1 81"

# alt
tmux send-keys -t "$s" "printf '\\033[?1049h\\033[HFULL-SCREEN'; sleep 2; printf '\\033[?1049l'; echo after-alt" Enter
wait_for 'FULL-SCREEN'
check "alt -- the program's screen shows alone" "$(screen | grep -c '^one$') $(row 1)" "0 FULL-SCREEN"
wait_for 'after-alt'
check "alt -- its screen gone when it leaves, the shell's lines back" "$(screen | grep -c '^FULL-SCREEN') $(screen | grep -c '^one$') $(screen | grep -c '^after-alt$')" "0 1 1"
tmux send-keys -t "$s" 'clear' Enter
sleep 1

# utf8
tmux send-keys -t "$s" "printf '\\346\\227\\245\\346\\234\\254|e\\314\\201|\\360\\237\\230\\200|\\n'" Enter
wait_for '|'
want=$(printf '\346\227\245\346\234\254|e\314\201|\360\237\230\200|')
check "utf8 -- wide and combining characters in a pane, as tmux shows them" "$(screen | grep -cxF "$want")" "1"
tmux send-keys -t "$s" 'clear' Enter
sleep 1

# styles
# The letters in octal, so the line typed does not hold what is checked.
tmux send-keys -t "$s" "printf '\\033[38;5;196m\\120\\033[m\\n\\033[48;2;1;2;3m\\121\\033[m\\n\\033[3;4m\\122\\033[m\\n'" Enter
wait_for 'R'
sleep 1
styled() { tmux capture-pane -e -p -t "$s" | grep -c -- "$1"; }
check "styles -- 256 colours, RGB, italics and underscore reach the terminal" \
	"$(styled '38;5;196mP') $(styled '48;2;1;2;3mQ') $(styled '3;4mR')" "1 1 1"
tmux send-keys -t "$s" "printf '\\033[?25l'; sleep 2; printf '\\033[?25h'" Enter
sleep 1
check "styles -- a program's ?25l hides the cursor" "$(tmux display -p -t "$s" '#{cursor_flag}')" "0"
sleep 3
check "styles -- and ?25h shows it" "$(tmux display -p -t "$s" '#{cursor_flag}')" "1"
tmux send-keys -t "$s" 'clear' Enter
sleep 1

# split -h
tmux send-keys -t "$s" C-b %
sleep 2
tmux send-keys -t "$s" 'stty size' Enter
wait_for '23 39'
check "split -h -- the new pane is 39 wide, as tmux's is" "$(screen | grep -c '23 39$')" "1"
blank40=$(printf '%40s' '')
check "split -h -- the border is column 41" "$(row 5)" "${blank40}│"

# split -v
tmux send-keys -t "$s" C-b '"'
sleep 2
tmux send-keys -t "$s" 'stty size' Enter
wait_for '11 39'
check "split -v -- the new pane is 11 rows of 39" "$(screen | grep -c '11 39$')" "1"
check "split -v -- the border row is 12, right of the column" "$(row 12)" "${blank40}│$(printf '─%.0s' $(seq 1 39))"

# next
tmux send-keys -t "$s" C-b o
sleep 1
tmux send-keys -t "$s" 'echo first again' Enter
wait_for 'first again'
check "next -- C-b o from the last pane is the first" "$(screen | grep -c '^first again ')" "1"

# kill
tmux send-keys -t "$s" C-b x
wait_for 'kill-pane 0? (y/n)'
check "kill -- C-b x asks first, the pane by its number" "$(bar 24)" "kill-pane 0? (y/n)"
tmux send-keys -t "$s" y
sleep 2
tmux send-keys -t "$s" 'stty size' Enter
wait_for '11 80'
check "kill -- the right column takes the window, its panes 80 wide" "$(screen | grep -c '^11 80$')" "1"

# exit
tmux send-keys -t "$s" 'exit' Enter
sleep 2
tmux send-keys -t "$s" 'stty size' Enter
wait_for '23 80'
check "exit -- the last pane takes the window" "$(screen | grep -c '^23 80$')" "1"

# zoom, arrows, resize: each pane's size as its shell's stty reads it
size() { tmux send-keys -t "$s" "clear; echo $1:\$(stty size)" Enter; wait_for "$1:" && sleep 0.5; screen | grep -o "$1:[0-9]* [0-9]*" | sed "s/^$1://"; }
tmux send-keys -t "$s" C-b %
sleep 2
tmux send-keys -t "$s" C-b z
sleep 1
check "zoom -- C-b z gives the active pane the window, marked Z" "$(size z1) $(bar 24)" "23 80 [0] 0:$W*Z"
tmux send-keys -t "$s" C-b z
sleep 1
check "zoom -- again puts it back" "$(size z2) $(bar 24)" "23 39 [0] 0:$W*"
tmux send-keys -t "$s" C-b Left
sleep 1
check "arrows -- C-b Left the pane on the left" "$(size a1)" "23 40"
tmux send-keys -t "$s" C-b C-Right
sleep 1
check "borders -- C-b C-Right moves its border a cell right" "$(size r1)" "23 41"
tmux send-keys -t "$s" C-b M-Left
sleep 1
check "borders -- C-b M-Left 5 cells left" "$(size r2)" "23 36"
tmux send-keys -t "$s" C-b C-Right C-Right C-Right
sleep 1
check "borders -- an arrow repeats without the prefix for a moment" "$(size r3)" "23 39"
tmux send-keys -t "$s" C-b z
sleep 1
tmux send-keys -t "$s" C-b Right
sleep 1
check "arrows -- an arrow from a zoomed pane puts it back first" "$(size a2) $(bar 24)" "23 40 [0] 0:$W*"

# last pane, swapping, rotating, layouts, numbers: the active pane's
# name, A the left pane and B the right, and its size
who() { tmux send-keys -t "$s" "clear; echo $1:\$P:\$(stty size)" Enter; wait_for "$1:" && sleep 0.5; screen | grep -o "$1:[AB]:[0-9]* [0-9]*" | sed "s/^$1://"; }
# C-b and a key sent as it is; a lone ; ends a command on tmux's command
# line, even after -l, so it goes as \;
prefixed() { tmux send-keys -t "$s" C-b; tmux send-keys -t "$s" -l "$1"; }
tmux send-keys -t "$s" 'P=B' Enter
prefixed '\;'
sleep 1
tmux send-keys -t "$s" 'P=A' Enter
check "last -- C-b ; the pane active before" "$(who l1)" "A:23 39"
prefixed '\;'
sleep 1
check "last -- again the other" "$(who l2)" "B:23 40"
prefixed '{'
sleep 1
check "swap -- C-b { swaps the pane with the one before, its cell's size" "$(who m1)" "B:23 39"
prefixed '}'
sleep 1
check "swap -- C-b } with the one after" "$(who m2)" "B:23 40"
tmux send-keys -t "$s" C-b C-o
sleep 1
check "rotate -- C-b C-o moves the panes on, the active cell's new pane active" "$(who m3)" "A:23 40"
tmux send-keys -t "$s" C-b M-o
sleep 1
check "rotate -- C-b M-o moves them back" "$(who m4)" "B:23 40"
tmux send-keys -t "$s" C-b M-2
sleep 1
check "layouts -- C-b M-2 even-vertical" "$(who y1)" "B:11 80"
tmux send-keys -t "$s" C-b M-1
sleep 1
check "layouts -- C-b M-1 even-horizontal" "$(who y2)" "B:23 39"
tmux send-keys -t "$s" C-b Space
sleep 1
check "layouts -- C-b Space the one after the last given" "$(who y3)" "B:11 80"
tmux send-keys -t "$s" C-b q
sleep 0.3
check "numbers -- C-b q puts each pane's size at its top right" "$(row 1 | grep -c '80x11$') $(row 13 | grep -c '80x11$')" "1 1"
check "numbers -- the active pane's red, the other's blue" \
	"$(tmux capture-pane -e -p -t "$s" | grep -c '41m') $(tmux capture-pane -e -p -t "$s" | grep -c '44m')" "5 5"
tmux send-keys -t "$s" 0
sleep 1
check "numbers -- a digit picks that pane and puts them away" "$(who n1) $(row 1 | grep -c '80x11$')" "A:11 80 0"
tmux send-keys -t "$s" C-b q
sleep 0.3
tmux send-keys -t "$s" x
sleep 1
check "numbers -- another key puts them away, not typed" "$(screen | grep -c '^\$ x') $(row 1 | grep -c '80x11$')" "0 0"
tmux send-keys -t "$s" C-b q
sleep 1.5
check "numbers -- gone after a second" "$(row 13 | grep -c '80x11$')" "0"
tmux send-keys -t "$s" 'exit' Enter
sleep 2
check "arrows -- the left pane takes the window again" "$(size a3)" "23 80"

# resize
tmux resize-window -t "$s" -x 100 -y 30
sleep 2
tmux send-keys -t "$s" 'stty size' Enter
wait_for '29 100'
check "resize -- the pane's terminal is the window less the status line" "$(screen | grep -c '^29 100$')" "1"

# copy
kept=$(date +%H:%M)
tmux send-keys -t "$s" 'clear; seq 1 200' Enter
wait_for '200'
tmux send-keys -t "$s" C-b '['
wait_for '[0/'
check "copy -- C-b [ shows the position at the top right" "$(row 1 | grep -cE ' \[0/[0-9]+\]$')" "1"
check "copy -- no time by it while the top row is the screen's" "$(row 1 | grep -cE '[0-9]:[0-9][0-9] \[0/')" "0"
tmux send-keys -t "$s" PageUp
wait_for '[27/'
check "copy -- PgUp is a page, two rows short" "$(row 1 | grep -cE ' \[27/[0-9]+\]$')" "1"
shown=$(row 1 | sed -n 's/.* \([0-9][0-9]:[0-9][0-9]\) \[27\/.*/\1/p')
check "copy -- the time the top row was kept by the position" \
  "$(if [ "$shown" = "$kept" ] || [ "$shown" = "$(date +%H:%M)" ]; then echo kept; else echo "$shown"; fi)" "kept"
tmux send-keys -t "$s" Up
sleep 1
check "copy -- Up moves the cursor, not the page" "$(row 1 | grep -cE ' \[27/[0-9]+\]$')" "1"
tmux send-keys -t "$s" q
sleep 1
check "copy -- q leaves, the pane as it is" "$(screen | grep -c '\[[0-9]*/[0-9]*\]$') $(screen | grep -c '^200$')" "0 1"
tmux send-keys -t "$s" C-b PageUp
wait_for '[27/'
tmux send-keys -t "$s" PageDown
sleep 1
check "copy -- after C-b PgUp, a page down to the bottom leaves" "$(screen | grep -c '\[[0-9]*/[0-9]*\]$')" "0"
tmux send-keys -t "$s" 'echo still-here' Enter
wait_for 'still-here'
check "copy -- keys reach the shell again" "$(screen | grep -c '^still-here$')" "1"

# search
tmux send-keys -t "$s" 'clear; seq 1 199; echo s""200' Enter
wait_for 's200'
tmux send-keys -t "$s" C-b '['
wait_for '[0/'
tmux send-keys -t "$s" C-r
sleep 1
check "search -- C-r asks on the pane's bottom row" "$(row 29)" "(search up)"
tmux send-keys -t "$s" 199
sleep 2
# a row captured alone starts from no attribute, so its own colours show
match() { tmux capture-pane -e -p -t "$s" -S "$1" -E "$1" | grep -c "$2"; }
check "search -- each key searches, the match the cursor is on black on magenta" "$(match 26 '30m.*45m') $(row 27)" "1 199"
tmux send-keys -t "$s" Enter
sleep 1
check "search -- Enter keeps the match, the prompt gone, the count by the position" \
  "$(match 26 '45m') $(screen | grep -c '^(search') $(row 1 | grep -cE ' \[0/[0-9]+\] \([0-9]+ results\)$')" "1 0 1"
tmux send-keys -t "$s" C-r 1 8
sleep 3
check "search -- the other matches black on cyan, the count by the position" \
  "$(match 7 '30m.*46m') $(match 15 '30m.*46m') $(match 16 '30m.*45m') $(row 1 | grep -cE ' \([0-9]+ results\)$')" "1 1 1 1"
tmux send-keys -t "$s" Escape
sleep 1
tmux send-keys -t "$s" q
sleep 1
check "search -- q leaves, the matches gone" "$(screen | grep -c '\[[0-9]*/[0-9]*\]') $(match 7 '46m')" "0 0"

# jumps
tmux send-keys -t "$s" 'clear; echo jump-here x' Enter
wait_for 'jump-here x'
tmux send-keys -t "$s" C-b '['
wait_for '[0/'
cursor() { tmux display -p -t "$s" '#{cursor_x}'; }
tmux send-keys -t "$s" Up F
sleep 1
check "jumps -- F asks on the pane's bottom row" "$(row 29)" "(jump backward)"
tmux send-keys -t "$s" j
sleep 1
check "jumps -- the key typed is the answer: the cursor on the j, the prompt gone" \
  "$(cursor) $(screen | grep -c '^(jump')" "0 0"
tmux send-keys -t "$s" f x
sleep 1
check "jumps -- f on to the x" "$(cursor)" "10"
tmux send-keys -t "$s" T h
sleep 1
check "jumps -- T back to the cell after the h" "$(cursor)" "6"
tmux send-keys -t "$s" q
sleep 1

# paste
tmux send-keys -t "$s" 'clear; echo one-two; echo three' Enter
wait_for 'three'
tmux send-keys -t "$s" C-b '['
wait_for '[0/'
tmux send-keys -t "$s" Up Up C-a C-Space C-e Down
sleep 1
# a row captured alone starts from no attribute, so its own colours show
yellow() { tmux capture-pane -e -p -t "$s" -S "$1" -E "$1" | grep -c '43m'; }
check "paste -- the selection drawn black on yellow" "$(yellow 0) $(yellow 1) $(yellow 2)" "1 1 0"
tmux send-keys -t "$s" M-w
sleep 1
check "paste -- M-w copies and leaves copy mode" "$(screen | grep -c '\[[0-9]*/[0-9]*\]$')" "0"
tmux send-keys -t "$s" "cat >$fx/pasted" Enter
sleep 1
tmux send-keys -t "$s" C-b ']'
sleep 1
tmux send-keys -t "$s" Enter C-d
sleep 1
check "paste -- C-b ] types the newest buffer, a newline a carriage return" "$(cat "$fx/pasted")" "one-two
three"
# a row of 150 that the 100-wide pane wraps, selected from its start to its end
tmux send-keys -t "$s" "clear; printf '%0150d\\n' 0" Enter
sleep 1
tmux send-keys -t "$s" C-b '['
wait_for '[0/'
tmux send-keys -t "$s" Up Up C-a C-Space C-e M-w
sleep 1
tmux send-keys -t "$s" "cat >$fx/joined" Enter
sleep 1
tmux send-keys -t "$s" C-b ']'
sleep 1
tmux send-keys -t "$s" Enter C-d
sleep 1
check "paste -- a wrapped row copied as one line" "$(cat "$fx/joined")" "$(printf '%0150d' 0)"
# a rectangle, R with emacs's keys: drawn from its left end to its right
# on each row, past a short row's end; copied short of the cursor's column
tmux send-keys -t "$s" "clear; printf 'abcdef\\nab\\nabcdefghij\\n'" Enter
wait_for 'abcdefghij'
tmux send-keys -t "$s" C-b '['
wait_for '[0/'
tmux send-keys -t "$s" Up Up Up C-a C-f C-Space R Down Down C-f C-f
sleep 1
# the text drawn black on yellow in row R
drawn() { tmux capture-pane -e -p -t "$s" -S "$1" -E "$1" | grep -o '43m[^[:cntrl:]]*' | head -1 | sed 's/^43m\(.*\)/[\1]/'; }
check "paste -- a rectangle drawn on each of its rows" "$(drawn 0)$(drawn 1)$(drawn 2)$(drawn 3)" "[bcd][b  ][bcd]"
tmux send-keys -t "$s" M-w
sleep 1
tmux send-keys -t "$s" "cat >$fx/block" Enter
sleep 1
tmux send-keys -t "$s" C-b ']'
sleep 1
tmux send-keys -t "$s" Enter C-d
sleep 1
check "paste -- a rectangle copied, its columns on each row" "$(cat "$fx/block")" "bc
b
bc"

# buffers: C-b # shows list-buffers over the pane, C-b = a list of them to
# choose from, the newest first, C-b - deletes the newest automatic one
xb() { X_BUNDLE_DIR=$fx/bundles/ TMUX_TMPDIR=$fx $X -l tmux -- -L oracle "$@"; }
xb setb -b oracle-named "named one"
xb setb "oracle newest"
top=$(xb lsb -F '#{buffer_name}' | head -1)
tmux send-keys -t "$s" 'clear' Enter
sleep 1
tmux send-keys -t "$s" C-b '#'
wait_for "$top: 13 bytes"
check "buffers -- C-b # shows list-buffers over the pane" "$(row 1 | sed 's/ *\[0\/[0-9]*\]$//')" "$(xb lsb | head -1)"
tmux send-keys -t "$s" q
sleep 1
tmux send-keys -t "$s" "cat >$fx/chosen" Enter
sleep 1
tmux send-keys -t "$s" C-b =
wait_for '(sort: creation)'
check "buffers -- C-b = lists the newest first, each led by its key, its time and sample" \
	"$(row 1 | sed 's/ [0-9][0-9]:[0-9][0-9]: / T: /')|$(row 2 | sed 's/ [0-9][0-9]:[0-9][0-9]: / T: /')" \
	"(0) $top: T: oracle newest|(1) oracle-named: T: named one"
check "buffers -- the selected row black on yellow" "$(tmux capture-pane -e -p -t "$s" -S 0 -E 0 | grep -c "43m(0) $top")" "1"
check "buffers -- the preview's box under the list, titled with the buffer and the order" \
	"$(row 15 | grep -cF "┌ $top (sort: creation) ─")$(row 16 | grep -cF '│ oracle newest')$(row 29 | grep -c '^└')" "111"
tmux send-keys -t "$s" Down Enter
sleep 1
tmux send-keys -t "$s" Enter C-d
sleep 1
check "buffers -- Down and Enter paste the second" "$(cat "$fx/chosen")" "named one"
tmux send-keys -t "$s" C-b -
sleep 1
check "buffers -- C-b - deletes the newest automatic one" "$(xb lsb -F '#{buffer_name}' | head -1)" "oracle-named"

# tree: C-b w lists the sessions open and their windows shut under them,
# the selected row the shown window's, its preview titled with its index;
# a line's key switches the client to its item
xb new -d -s oracle-tree
tmux send-keys -t "$s" 'clear' Enter
sleep 1
tmux send-keys -t "$s" C-b w
wait_for '(view: preview)'
check "tree -- C-b w: the first session, attached, with its windows" "$(row 1 | grep -c '^(0) - 0: [0-9]* windows (attached)$')" "1"
check "tree -- the other session open, its window shut, the last" \
	"$(screen | grep -A1 ') - oracle-tree: 1 windows$' | sed 's/^([0-9]) //')" "- oracle-tree: 1 windows
└─→ + 0: $W*"
check "tree -- the shown window's row selected, the preview titled with its index" \
	"$(yellow 1)$(screen | grep -cF '┌ 0 (sort: index) (view: preview) ─')" "11"
k=$(screen | grep -A1 ') - oracle-tree: 1 windows$' | tail -1 | sed 's/^(\([0-9]\)).*/\1/')
tmux send-keys -t "$s" "$k"
sleep 1
check "tree -- a line's key switches the client to its window" "$(xb lsc -F '#{client_session}')" "oracle-tree"
xb switchc -t 0
xb kill-session -t oracle-tree
wait_for "[0] 0:$W*"

# popup: a 20 x 6 box over the middle of the 100 x 30 client, at column
# 49 - 10 and from row 14 + 3 less its height, its title in the top
# border; a key goes to its program, Escape closes it, and the shell
# that asked leaves with SIGHUP's 129, or with the status of a program
# that closes it as it ends (-E)
tmux send-keys -t "$s" 'clear' Enter
sleep 1
xb popup -w 20 -h 6 -T pop 'echo in-popup; cat' & popped=$!
wait_for 'in-popup'
check "popup -- its box in the middle, titled" "$(row 12)" "$(printf '%39s' '')┌─pop──────────────┐"
check "popup -- its program's output inside the box" "$(row 13)" "$(printf '%39s' '')│in-popup          │"
tmux send-keys -t "$s" 'typed' Enter
wait_for '│typed'
check "popup -- a key goes to its program, the prefix too" "$(tmux send-keys -t "$s" C-b c; sleep 1; xb lsw | wc -l | tr -d ' ')" "1"
tmux send-keys -t "$s" Escape
wait $popped
check "popup -- Escape closes it, the shell that asked leaving with 129" "$?" "129"
sleep 1
check "popup -- the panes drawn again where it was" "$(screen | grep -c '│')" "0"
xb popup -E 'exit 3'
check "popup -- -E closes it as its program ends, with its status" "$?" "3"

# menu: a 5 x 11 box over the middle of the 100 x 29 window, at column
# 49 - 5 and from row 14 + 2 less its height; Down passes the line and
# Enter runs the item; C-b < has the window's menu standing on its name
# in the status line, and C-b > the pane's, whose h splits it
tmux send-keys -t "$s" 'clear' Enter
sleep 1
xb menu -T M A a 'setb -b oracle-menu a' '' Bee b 'setb -b oracle-menu b'
wait_for 'Bee (b)'
check "menu -- its box in the middle, titled" "$(row 12)" "$(printf '%44s' '')┌─M───────┐"
check "menu -- an item, its key at the right, and a line across" "$(row 13)$(row 14)" \
	"$(printf '%44s' '')│ A   (a) │$(printf '%44s' '')├─────────┤"
tmux send-keys -t "$s" Down Enter
sleep 1
check "menu -- Down and Enter run the second item, the box gone" "$(xb showb -b oracle-menu)$(screen | grep -c '│')" "b0"
xb deleteb -b oracle-menu
tmux send-keys -t "$s" C-b '<'
wait_for 'New At End'
check "menu -- C-b < stands on the window's name" "$(row 29)" "    └────────────────┘"
tmux send-keys -t "$s" q
sleep 1
tmux send-keys -t "$s" C-b '>'
wait_for 'Vertical Split'
tmux send-keys -t "$s" h
sleep 1
check "menu -- C-b > and h split the pane" "$(xb lsp | wc -l | tr -d ' ')" "2"
xb killp
sleep 1

# clock: 5 characters of 6 columns in the middle of the 100 x 29 pane, so
# from column 50 - 15 and row 14 - 3: the colon's cells in column 50, on
# the second row and the fourth
tmux send-keys -t "$s" 'clear' Enter
sleep 1
tmux send-keys -t "$s" C-b t
sleep 2
check "clock -- C-b t shows the time, its colon in the middle" \
	"$(for r in 12 13 14 15 16; do row $r | cut -c50 | sed 's/^$/ /'; done | tr -d '\n')" " # # "
check "clock -- the pane is in clock-mode" "$(xb display -p '#{pane_in_mode} #{pane_mode}')" "1 clock-mode"
tmux send-keys -t "$s" x
sleep 1
check "clock -- a key puts it away and is not typed" "$(xb display -p '#{pane_in_mode}')$(screen | grep -c 'x$\|##')" "00"

# find: the text is on the pane's screen, so the filter keeps it
tmux send-keys -t "$s" 'clear; echo find-me' Enter
sleep 1
tmux send-keys -t "$s" C-b f
wait_for '(find-window)'
tmux send-keys -t "$s" 'd-me' Enter
wait_for '(filter: active)'
check "find -- C-b f asks for a text and shows the panes that have it" \
	"$(screen | grep -c '(filter: active)') $(xb display -p '#{pane_mode} #{C:d-me}')" "1 tree-mode 1"
tmux send-keys -t "$s" c
sleep 1
check "find -- c lets the filter go" "$(screen | grep -c '(filter')$(screen | grep -c '(view: preview)')" "01"
tmux send-keys -t "$s" q
sleep 1

# the screen as the copy checks left it, for attach's
tmux send-keys -t "$s" 'clear; echo still-here' Enter
wait_for 'still-here'

# windows
st() { bar 30; }
tmux send-keys -t "$s" C-b c
wait_for "1:$W*"
check "windows -- C-b c a new window, listed after the first, the first the last shown" "$(st)" "[0] 0:$W- 1:$W*"
tmux send-keys -t "$s" 'stty size; echo in-one' Enter
wait_for 'in-one'
check "windows -- the new window's pane is the window less the status line" "$(screen | grep -c '^29 100$')" "1"
tmux send-keys -t "$s" C-b c
wait_for "2:$W*"
check "windows -- a third, the last shown the second" "$(st)" "[0] 0:$W  1:$W- 2:$W*"
tmux send-keys -t "$s" C-b 1
wait_for 'in-one'
check "windows -- C-b 1 shows the second, as it was left" "$(st) $(screen | grep -c '^in-one$')" "[0] 0:$W  1:$W* 2:$W- 1"
tmux send-keys -t "$s" C-b l
sleep 1
check "windows -- C-b l the last shown" "$(st)" "[0] 0:$W  1:$W- 2:$W*"
tmux send-keys -t "$s" C-b n
wait_for 'still-here'
check "windows -- C-b n wraps to the first" "$(st)" "[0] 0:$W* 1:$W  2:$W-"
tmux send-keys -t "$s" C-b p
sleep 1
check "windows -- C-b p wraps back to the third" "$(st)" "[0] 0:$W- 1:$W  2:$W*"
tmux send-keys -t "$s" C-b 7
wait_for "Can't find window"
check "windows -- C-b 7 refused on the status line" "$(st)" "Can't find window: 7"
sleep 2
check "windows -- the message gone after a moment" "$(st)" "[0] 0:$W- 1:$W  2:$W*"
tmux send-keys -t "$s" C-b '&'
wait_for 'kill-window'
check "windows -- C-b & asks first" "$(st)" "kill-window $W? (y/n)"
tmux send-keys -t "$s" n
sleep 1
check "windows -- a no keeps the window" "$(st)" "[0] 0:$W- 1:$W  2:$W*"
tmux send-keys -t "$s" C-b '&'
wait_for 'kill-window'
tmux send-keys -t "$s" y
wait_for "0:$W*"
check "windows -- a yes kills it, the last shown shown" "$(st)" "[0] 0:$W* 1:$W-"
tmux send-keys -t "$s" C-b 1
wait_for "1:$W*"
tmux send-keys -t "$s" 'exit' Enter
wait_for "[0] 0:$W*"
check "windows -- a window's last pane exiting closes it" "$(st) $(screen | grep -c '^still-here$')" "[0] 0:$W* 1"

# detach
tmux send-keys -t "$s" C-b d
wait_for 'EXIT 0'
check "detach -- the client leaves with tmux's line and status 0" \
	"$(screen | grep -cxF '[detached (from session 0)]') $(screen | grep -cx 'EXIT 0')" "1 1"

# ls
tmux send-keys -t "$s" 'clear' Enter
sleep 1
tmux send-keys -t "$s" "$xt ls; echo LS \$?" Enter
wait_for 'LS 0'
check "ls -- the session kept, listed as tmux lists it" "$(screen | grep -cE '^0: 1 windows \(created [A-Z][a-z]{2} [A-Z][a-z]{2} [ 0-9][0-9] [0-9:]{8} [0-9]{4}\)$')" "1"

# attach
tmux send-keys -t "$s" "$xt attach -t nosuch; echo EXIT \$?" Enter
wait_for 'EXIT 1'
check "attach -- a session that is not there refused as tmux refuses it" "$(screen | grep -cxF "can't find session: nosuch")" "1"
tmux send-keys -t "$s" "$xt attach; echo EXIT \$?" Enter
wait_for "[0] 0:$W*"
check "attach -- the session back as it was left" "$(screen | grep -c '^still-here$') $(bar 30)" "1 [0] 0:$W*"
tmux send-keys -t "$s" "$xt ls" Enter
wait_for '(attached)'
check "attach -- ls marks the session attached" "$(screen | grep -c '^0: 1 windows (created .*) (attached)$')" "1"

# names
tmux send-keys -t "$s" 'clear; cat' Enter
sleep 1
tmux send-keys -t "$s" 'hello' Enter
wait_for '0:cat*'
check "names -- a window named after its foreground program" "$(bar 30)" "[0] 0:cat*"
tmux send-keys -t "$s" C-b '['
wait_for '0:[tmux]*'
check "names -- [tmux] while the pane is in copy mode" "$(bar 30)" "[0] 0:[tmux]*"
tmux send-keys -t "$s" q
wait_for '0:cat*'
tmux send-keys -t "$s" C-d
wait_for "0:$W*"
check "names -- the shell's name back when the program ends" "$(bar 30)" "[0] 0:$W*"
tmux send-keys -t "$s" C-b ,
wait_for '(rename-window)'
check "names -- C-b , asks for the name, the old one to edit" "$(bar 30)" "(rename-window) $W"
tmux send-keys -t "$s" C-u wurk Left Left BSpace o
sleep 1
check "names -- the name edited as tmux's prompt edits" "$(bar 30)" "(rename-window) work"
tmux send-keys -t "$s" Escape
sleep 1
check "names -- Escape leaves the name as it was" "$(bar 30)" "[0] 0:$W*"
tmux send-keys -t "$s" C-b ,
wait_for '(rename-window)'
tmux send-keys -t "$s" C-u work Enter
wait_for '0:work*'
tmux send-keys -t "$s" 'echo after-rename' Enter
wait_for 'after-rename'
sleep 1
check "names -- a renamed window keeps its name" "$(bar 30)" "[0] 0:work*"

# prompt
prefixed :
sleep 1
check "prompt -- C-b : asks for a command" "$(bar 30)" ":"
tmux send-keys -t "$s" -l 'renamew cmd'
tmux send-keys -t "$s" Enter
wait_for '0:cmd*'
check "prompt -- a command run" "$(bar 30)" "[0] 0:cmd*"
prefixed :
tmux send-keys -t "$s" -l 'foo'
tmux send-keys -t "$s" Enter
check "prompt -- an unknown command refused with tmux's message" \
	"$(wait_for 'Unknown command: foo' && echo seen)" "seen"
prefixed :
tmux send-keys -t "$s" Up Up
sleep 1
check "prompt -- Up goes back through the history" "$(bar 30)" ":renamew cmd"
tmux send-keys -t "$s" C-u
tmux send-keys -t "$s" -l 'sel'
tmux send-keys -t "$s" Tab
sleep 1
check "prompt -- Tab completes what the names share" "$(bar 30)" ":select-"
tmux send-keys -t "$s" Tab
sleep 1
check "prompt -- a second Tab offers the names" "$(bar 30)" ":select- select-layout select-pane select-window"
tmux send-keys -t "$s" C-c
sleep 1
prefixed :
tmux send-keys -t "$s" -l 'splitw -h ; renamew two'
tmux send-keys -t "$s" Enter
wait_for '0:two*'
check "prompt -- commands split by ; run in order" "$(bar 30) $(row 2 | grep -c '│')" "[0] 0:two* 1"
prefixed :
tmux send-keys -t "$s" -l 'killp -t 9 ; renamew no'
tmux send-keys -t "$s" Enter
check "prompt -- a pane not there refused, the commands after it not run" \
	"$(wait_for "Can't find pane: 9" && echo seen)" "seen"
wait_for '0:two*'
prefixed :
tmux send-keys -t "$s" -l 'killp -t 1 ; renamew work'
tmux send-keys -t "$s" Enter
wait_for '0:work*'
sleep 1
check "prompt -- kill-pane -t the pane of that number" "$(bar 30) $(row 2 | grep -c '│')" "[0] 0:work* 0"

# status
typed() { prefixed :; tmux send-keys -t "$s" -l "$1"; tmux send-keys -t "$s" Enter; }
typed "set -g status-left '<#S|#I> ' ; set -g status-right '#{=3:window_name}|#{window_panes}'"
wait_for 'wor|1'
check "status -- status-left and status-right's formats, at each end" "$(row 30)" "$(printf '%-95s%s' '<0|0> 0:work*' 'wor|1')"
typed "set -g status-justify right ; set -g window-status-current-format '(#W#{?window_zoomed_flag,+,})'"
wait_for '(work)'
check "status -- the windows' own format, justified right" "$(row 30)" "$(printf '%s%89s%s' '<0|0> ' '(work)' 'wor|1')"
typed "set -g status-style bg=blue,fg=white"
sleep 1
check "status -- status-style's colours" "$(tmux capture-pane -e -p -t "$s" | sed -n 30p | grep -c '44m')" "1"
typed "display -d 5000 '#{session_name}.#{window_index}.#{pane_index} #{==:#W,work}'"
wait_for '0.0.0 1'
check "status -- display-message's format on the status line" "$(bar 30)" "0.0.0 1"
sleep 5
typed "display -p 'shown #{window_name}'"
wait_for 'shown work'
check "status -- display-message -p's text over the pane, in view mode" "$(row 1 | grep -c '^shown work  *\[0/0\]$')" "1"
tmux send-keys -t "$s" q
sleep 1
typed "set status off"
sleep 1
check "status -- status off gives the pane every row" "$(size off) $(screen | grep -c 'wor|1')" "30 100 0"
typed "set status"
wait_for 'wor|1'
check "status -- set status again turns it back on" "$(size on)" "29 100"
typed "set -gu status-left ; set -gu status-right ; set -gu status-justify ; set -gu window-status-current-format ; set -gu status-style"
wait_for '[0] 0:work*'

# exited
tmux send-keys -t "$s" 'exit' Enter
wait_for '[exited]'
check "exited -- the client leaves with tmux's line" "$(screen | grep -cxF '[exited]')" "1"
tmux send-keys -t "$s" "clear; $xt ls; echo GONE \$?" Enter
wait_for 'GONE 1'
check "exited -- the session and the server gone with the last pane" "$(screen | grep -c '^no server running on ')" "1"

# kill
tmux send-keys -t "$s" "clear; $xt new -d -s work; $xt ls | sed 's/ (created.*//'; echo MADE \$?" Enter
wait_for 'MADE 0'
check "kill -- new -d makes the session named" "$(screen | grep -cx 'work: 1 windows')" "1"
tmux send-keys -t "$s" "clear; $xt kill-server; echo KILLED \$?; $xt ls; echo LISTED \$?" Enter
wait_for 'LISTED 1'
check "kill -- kill-server ends it and the server" \
	"$(screen | grep -cx 'KILLED 0') $(screen | grep -c '^no server running on ') $(ls "$fx/x-tmux-$(id -u)" | wc -l | tr -d ' ')" "1 1 0"

# config, its files at a short path so that their errors fit a row
ln -s "$fx" "$c"
printf '%s\n' '# keys of its own' 'set -g prefix C-a' 'bind r renamew fromconf' 'bind -n M-z renamew zed' \
	'bind q { renamew \' '  queued }' >"$c/good.conf"
printf '%s\n' 'renamew sourced' >"$c/more.conf"
printf '%s\n' 'set -g display-time abc' 'bind Foo neww' 'set -g history-limit 50' >"$c/bad.conf"
printf '%s\n' 'renamew never' 'foo' >"$c/unread.conf"
tmux send-keys -t "$s" "clear; $X -l tmux -- -L oracle -f $c/good.conf; echo CONF \$?" Enter
wait_for "0:$W*"
tmux send-keys -t "$s" C-a r
wait_for '0:fromconf*'
check "config -- -f FILE's prefix and its binding" "$(screen | grep -c '0:fromconf\*')" "1"
tmux send-keys -t "$s" M-z
wait_for '0:zed*'
check "config -- bind -n a key bound without the prefix" "$(screen | grep -c '0:zed\*')" "1"
tmux send-keys -t "$s" C-a q
wait_for '0:queued*'
check "config -- a block over lines, a line joined by \\" "$(screen | grep -c '0:queued\*')" "1"
tmux send-keys -t "$s" C-a :
sleep 1
tmux send-keys -t "$s" -l "source-file $c/more.conf"
tmux send-keys -t "$s" Enter
wait_for '0:sourced*'
check "config -- source-file from the prompt runs the file" "$(screen | grep -c '0:sourced\*')" "1"
tmux send-keys -t "$s" C-a :
sleep 1
tmux send-keys -t "$s" -l "source-file $c/none.conf"
tmux send-keys -t "$s" Enter
check "config -- a file that is not there refused as tmux refuses it" \
	"$(wait_for "No such file or directory: " && echo seen)" "seen"
tmux send-keys -t "$s" C-a :
sleep 1
tmux send-keys -t "$s" -l "source-file $c/unread.conf"
tmux send-keys -t "$s" Enter
wait_for "$c/unread.conf:2: unknown command: foo"
check "config -- a file that does not read shown, none of it run" \
	"$(screen | grep -cF "$c/unread.conf:2: unknown command: foo") $(screen | grep -c '0:never')" "1 0"
tmux send-keys -t "$s" q
sleep 1
tmux send-keys -t "$s" C-d
wait_for 'CONF 0'
tmux send-keys -t "$s" "clear; $X -l tmux -- -L oracle -f $c/bad.conf new; echo BAD \$?" Enter
wait_for "$c/bad.conf:2: unknown key: Foo"
check "config -- each line's error shown over the first pane, the rest run" \
	"$(screen | grep -cF "$c/bad.conf:1: value is invalid: abc") $(screen | grep -cF "$c/bad.conf:2: unknown key: Foo") $(screen | grep -c '0:\[tmux\]\*')" "1 1 1"
tmux send-keys -t "$s" q
sleep 1
tmux send-keys -t "$s" C-d
wait_for 'BAD 0'
# a file's shell commands: #() in status-right, tmux's last line, a
# command whose run-shell calls back into the server reading the file,
# if-shell's choice, and a run-shell's output with no session dropped
cat >"$c/jobs.conf" <<EOF
set -g status-right '[#(echo HELLO; echo SECOND)]#(exit 4)'
run-shell "$X -l tmux -- -L oracle set -g status-left 'back '"
if-shell 'test 1 = 1' 'bind r renamew yes' 'bind r renamew no'
run-shell 'echo dropped; exit 2'
EOF
tmux send-keys -t "$s" "clear; $X -l tmux -- -L oracle -f $c/jobs.conf new; echo JOBS \$?" Enter
# the call-back boots a client of its own, and if-shell's line waits for it
wait_for 'back 0:'
wait_for '[SECOND]'
sleep 1
check "config -- #() the last line its command wrote, a run-shell calling back, none of it shown" \
	"$(screen | tail -1 | grep -c "^back 0:$W\* .*\[SECOND\]$") $(screen | grep -c dropped)" "1 0"
tmux send-keys -t "$s" C-b r
wait_for '0:yes*'
check "config -- if-shell's command for a command that succeeds" "$(screen | grep -c '0:yes\*')" "1"
tmux send-keys -t "$s" C-b :
sleep 1
tmux send-keys -t "$s" -l "run-shell 'echo inside; exit 5'"
tmux send-keys -t "$s" Enter
wait_for "returned 5"
check "config -- run-shell from the prompt shown over the pane, its status after its output" \
	"$(row 1 | sed 's/ *\[0\/0\]$//')|$(row 2)" "inside|'echo inside; exit 5' returned 5"
tmux send-keys -t "$s" q
sleep 1
tmux send-keys -t "$s" C-d
wait_for 'JOBS 0'


# shell
# tmux's sessions are made 80x23: x-tmux gives a detached session's
# status line its row, where tmux gives a window with no client all 24.
# x-tmux has no history_bytes, so the size list-panes gives is left out,
# and so is history_size: a shell's prompt reaches tmux's history or not by
# when it is drawn against the split.
real() { env -u TMUX -u TMUX_PANE SHELL=/bin/sh tmux -L "$r" -f /dev/null "$@"; }
mine() { env -u TMUX -u TMUX_PANE SHELL=/bin/sh X_BUNDLE_DIR=$fx/bundles/ TMUX_TMPDIR=$fx $X -l tmux -- -L oracle-sh -f /dev/null "$@"; }
said() { "$@" 2>&1; echo "rc $?"; }
both() { check "shell -- $1" "$($2 mine)" "$($2 real)"; }
sized() { if [ "$1" = real ]; then echo "-x 80 -y 23"; fi; }
made() {
	$1 new -d -s work $(sized $1); $1 renamew -t work:0 main; $1 neww -d -t work -n ed; $1 new -d -s play $(sized $1); $1 renamew -t play:0 game
	said $1 has -t work; said $1 has -t wo; said $1 has -t nope
}
both "has-session by name, by the start of one, and none" made
shown() {
	said $1 display -p '#S'
	said $1 display -p -t work:1 '#S #I.#P #{pane_id} #{window_id} #{session_id}'
	said $1 display -p -t nope:0 'still #S'
}
both "display -p in the newest session, at a target, and at none" shown
split() {
	said $1 split-window -h -t work:0; said $1 split-window -v -t work:0.1
	said $1 display -p -t work '#I.#P'
	said $1 lsp -t work:0 -F '#{pane_index} #{pane_active} #{pane_width}x#{pane_height}'
}
both "split-window -t in a window not shown" split
windows() {
	said $1 neww -d -t work:5 -n five; said $1 neww -d -t work:1; said $1 neww -d -t zz:1; said $1 neww -d -t ed
	said $1 lsw -t work; said $1 lsw -a; said $1 lsw -t work -F '#I' -f '#{==:#W,ed}'
}
both "new-window -t and list-windows' forms" windows
panes() {
	said $1 lsp -t work:0 | sed 's/history [0-9]*\//history N\//; s/[0-9]* bytes]/ bytes]/'
	said $1 lsp -s -t work | sed 's/history [0-9]*\//history N\//; s/[0-9]* bytes]/ bytes]/'
	said $1 lsp -a | sed 's/history [0-9]*\//history N\//; s/[0-9]* bytes]/ bytes]/'
	said $1 lsp -t work:0 -F '#P' -f '#{pane_active}'
}
both "list-panes' forms" panes
layout() {
	said $1 select-layout -t work:0 even-vertical; said $1 select-layout -t work:0 bogus
	said $1 lsp -t work:0 -F '#P #{pane_width}x#{pane_height}'
	said $1 lsw -t work -F '#{window_layout}' -f '#{==:#I,0}'
}
both "select-layout -t" layout
options() {
	said $1 show -g status; said $1 show -gv status-left; said $1 show -g status-left
	said $1 show -g status-right; said $1 show -gw mode-keys
	said $1 show -g nosuch; said $1 show -gq nosuch; said $1 show status
}
both "show-options, its quoting and its refusals" options
names() {
	said $1 rename -t play work; said $1 rename -t play games; said $1 has -t =games
	said $1 renamew -t work:9 x; said $1 renamew -t work:5 fifth; said $1 lsw -t work -F '#I #W' -f '#{==:#I,5}'
}
both "rename-session and rename-window -t" names
keys() {
	f=$fx/keys.$1
	$1 send -t work:1 "stty raw -echo; head -c 47 >$f; stty sane" Enter
	sleep 2
	said $1 send -t work:1 Up C-Up M-a F1 F5 BTab S-F1 C-Home Home DC C-Space
	said $1 send -N 2 -t work:1 x
	said $1 send -H -t work:1 41 zz 7a
	i=0
	while [ "$(wc -c <"$f" 2>/dev/null | tr -d ' ')" != 47 ] && [ $i -lt 60 ]; do i=$((i + 1)); sleep 0.5; done
	od -An -tu1 "$f"
}
both "send-keys' bytes for keys, -N and -H" keys
wrong() {
	said $1 frob; said $1 has -x; said $1 send -N 0 -t work q; said $1 send -N x -t work q
	said $1 send -t work:0.7 a; said $1 send -t nope a; said $1 kill-session -t games; said $1 kill-session -t games
	said $1 has -t games
}
both "errors, and kill-session" wrong
captured() {
	$1 new -d -s cap $(sized $1)
	# the screen cleared by the printf, so its rows are 0 to 2 whatever
	# the prompt
	$1 send -t cap "printf '\\033[H\\033[2Ja\\033[1mb\\033[0m  c\\n\\033[44m  \\033[m\\nx\\\\\\\\y\\n'" Enter
	sleep 2
	said $1 capture-pane -p -t cap -S 0 -E 2; said $1 capture-pane -pe -t cap -S 0 -E 1
	said $1 capture-pane -pC -t cap -S 2 -E 2; said $1 capture-pane -p -t cap -S 2 -E 1
	said $1 capture-pane -t cap -S 0 -E 0
	said $1 capture-pane -pa -t cap; said $1 capture-pane -paq -t cap
	said $1 capture-pane -p -t nope
	# a row of 100 that wraps, and one with spaces written after its text
	$1 send -t cap "printf '\\033[H\\033[2J%0100d\\nab  \\n'" Enter
	sleep 2
	said $1 capture-pane -pJ -t cap -S 0 -E 2; said $1 capture-pane -pN -t cap -S 0 -E 2
	said $1 capture-pane -pJe -t cap -S 0 -E 2
}
both "capture-pane's lines, -e, -C, a buffer, -a, a pane not there, -J and -N" captured
waited() {
	said $1 wait-for; said $1 wait-for -U ch; said $1 wait-for -S ch; said $1 wait-for ch
	(sleep 1; $1 wait-for -S go) &
	said $1 wait-for go
	said $1 wait-for -L lk; (sleep 1; $1 wait-for -U lk) &
	said $1 wait-for -L lk; said $1 wait-for -U lk
	wait
}
both "wait-for's signals and locks, and its errors" waited
piped() {
	f=$fx/pipe.$1
	said $1 pipe-pane -t cap "cat >$f"; said $1 display -p -t cap '#{pane_pipe}'
	$1 send -t cap "echo piped-$1" Enter
	sleep 2
	said $1 pipe-pane -o -t cap 'cat >/dev/null'; said $1 display -p -t cap '#{pane_pipe}'
	said $1 pipe-pane -o -t cap 'cat >/dev/null'; said $1 display -p -t cap '#{pane_pipe}'
	said $1 pipe-pane -t cap; said $1 display -p -t cap '#{pane_pipe}'
	grep -c "^piped-$1" "$f"
	said $1 pipe-pane -I -t cap "echo echo from-$1"
	sleep 2
	$1 capture-pane -p -t cap | grep -c "^from-$1"
	said $1 pipe-pane -t cap:7 true
}
both "pipe-pane's output to a command, -o, closing, -I and a window not there" piped
placed() {
	f=$fx/cursor.$1
	# the cursor where the printf leaves it, the sleep keeping the prompt
	# away: after three rows' text, and at the right margin with a wrap due
	$1 send -t cap "printf '\\033[H\\033[2Jone\\ntwo\\nabc'; sleep 5" Enter
	sleep 2
	said $1 display -p -t cap '#{cursor_x},#{cursor_y}'
	said $1 pipe-pane -t cap "echo #{cursor_x},#{cursor_y} >$f"
	sleep 1
	cat "$f"; $1 pipe-pane -t cap
	sleep 3
	$1 send -t cap "printf '\\033[H\\033[2J%080d' 0; sleep 3" Enter
	sleep 2
	said $1 display -p -t cap '#{cursor_x},#{cursor_y}'
	sleep 2
}
both "cursor_x and cursor_y, from display -p and in pipe-pane's command" placed
shelled() {
	said $1 run-shell 'echo hi; echo two; exit 3'; said $1 run-shell 'echo s; kill -9 $$'
	said $1 run-shell 'printf abc'; said $1 run-shell -E 'echo e >&2'; said $1 run-shell 'echo e >&2'
	said $1 run-shell -C 'display -p -t work from-c'; said $1 run-shell -C nosuch; said $1 run-shell
	said $1 run-shell -t work 'echo #{session_name}' \; display -p -t work after
	said $1 run-shell pwd; said $1 run-shell -c /usr pwd
	said $1 run-shell 'echo "[$TMUX_PANE]"; test -n "$TMUX" && echo has'
	said $1 if-shell true 'display -p yes' 'display -p no'; said $1 if-shell 'exit 7' 'display -p yes' 'display -p no'
	said $1 if-shell false 'display -p yes'; said $1 if-shell -F -t work '#{==:#{session_name},work}' 'display -p eq' 'display -p ne'
	said $1 if-shell -F 0 'display -p yes' 'display -p no'; said $1 if-shell true nosuch; said $1 if-shell true
	said $1 display -p -t work 'a#(echo hi)b'
	said $1 setw -g mode-keys vi; said $1 show -gw mode-keys; said $1 set-window-option -g mode-keys emacs
}
both "run-shell's output and status, -C, -E, -c; if-shell's choice, -F; #() from the shell; setw" shelled
# the servers' own environments differ, x-tmux's by the bundle's
# variables, so only names set here are shown
environed() {
	f=$fx/env.$1
	said $1 showenv -t work DISPLAY; said $1 setenv -t work BAR 1; said $1 setenv -g BAZ 2; said $1 setenv -t work -r HOME
	said $1 setenv -t work -h HID x; said $1 setenv -g QQ 1; said $1 setenv -gr QQ; said $1 setenv -gh GH y
	said $1 showenv -t work BAR; said $1 showenv -t work HOME; said $1 showenv -t work HID; said $1 showenv -t work -h HID
	said $1 showenv -t work -s BAR; said $1 showenv -t work -s HOME; said $1 setenv -g Q 'a"b$c`d\e'; said $1 showenv -gs Q
	said $1 showenv -t work NOPE; said $1 setenv -t work -u BAR; said $1 showenv -t work BAR
	said $1 setenv -t work -F FMT '#{session_name}'; said $1 showenv -t work FMT; said $1 setenv -t work BAR 1
	said $1 setenv; said $1 setenv A B C; said $1 setenv 'A=B' x; said $1 setenv '' x; said $1 setenv -u A b
	said $1 setenv -r A b; said $1 setenv -t nosuch A b; said $1 showenv -t nosuch A; said $1 setenv ONE
	said $1 run-shell 'echo "[$BAZ][${QQ-unset}][${GH-hidden}]"'
	$1 neww -d -t work:7
	$1 send -t work:7 "echo \"[\$BAR][\$BAZ][\${HOME-unset}][\${HID-hidden}][\$FMT]\" >$f" Enter
	i=0
	while [ ! -s "$f" ] && [ $i -lt 20 ]; do i=$((i + 1)); sleep 0.5; done
	cat "$f"
	$1 killw -t work:7
}
both "set-environment's global and session variables, -r, -h, -u, -F, show-environment's forms, a new pane's and a job's" environed
hooked() {
	said $1 neww -d -t work:7
	said $1 set-hook -g window-renamed "setenv -gF WR '#{hook}|#{hook_window_name}'"; said $1 renamew -t work:7 zz
	sleep 1; said $1 showenv -g WR
	said $1 set-hook -g after-new-window "setenv -gF HOOKED '#{hook}|#{hook_window}'"
	said $1 set-hook -ga after-new-window 'setenv -g HOOK2 yes'; said $1 show-hooks -g after-new-window
	said $1 neww -d -t work:8; sleep 1; said $1 showenv -g HOOKED; said $1 showenv -g HOOK2
	said $1 set-hook -g session-renamed "setenv -gF REN '#{hook}|#{hook_session_name}'"; said $1 rename -t cap cap2
	sleep 1; said $1 showenv -g REN
	said $1 set-hook -g pane-exited "setenv -gF EX '#{hook}|#{hook_pane}'"; said $1 splitw -t work:7
	p=$($1 display -p -t work:7.1 '#{pane_id}')
	$1 send -t work:7.1 exit Enter
	i=0
	while [ "$($1 showenv -g EX 2>/dev/null)" = "" ] && [ $i -lt 20 ]; do i=$((i + 1)); sleep 0.5; done
	[ "$($1 showenv -g EX)" = "EX=pane-exited|$p" ] && echo "the pane that exited"
	said $1 set-hook -g session-created "setenv -gF SC '#{hook_session_name}'"; $1 new -d -s hk $(sized $1)
	sleep 1; said $1 showenv -g SC
	said $1 set-hook -g session-closed "setenv -gF SX '#{hook}|#{hook_session_name}'"; said $1 kill-session -t hk
	sleep 1; said $1 showenv -g SX
	said $1 set-hook -g window-unlinked "setenv -gF WU '#{hook}'"; said $1 killw -t work:8; sleep 1; said $1 showenv -g WU
	said $1 set-hook -g 'after-new-window[5]' 'display -p five'; said $1 show-hooks -g after-new-window
	said $1 set-hook -gu 'after-new-window[0]'; said $1 show-hooks -g after-new-window
	said $1 show-hooks -g 'after-new-window[9]'; said $1 show-hooks -g after-new-windo; said $1 show-hooks -g session-created
	said $1 set-hook -gu after-new-window; said $1 show-hooks -g after-new-window
	said $1 set-hook -g nosuch x; said $1 set-hook -g after-new-window; said $1 set-hook -g after-new-window nosuchcmd
	said $1 show-hooks -g nosuch; said $1 set-hook -g after-ne x
	said $1 set-hook -R -g session-renamed; sleep 1; said $1 showenv -g REN
	said $1 set-hook -g after-select-window 'setenv -g SW ran'; said $1 selectw -t work:99; said $1 showenv -g SW
	said $1 set-hook -g client-resized "display -p 'two words' ; send -l -t 0 x ; selectw -l -t 1 ; display -p \"it's\" ; display -p '' ; display -p 'a\"b' ; display -p '~h' ; display -p '\$' ; send -t 0 a '#b' 'c d' '~'"
	said $1 show-hooks -g client-resized
	$1 show-hooks -g | wc -l | tr -d ' '; $1 show-hooks -gw | wc -l | tr -d ' '
	said $1 set-hook -g after-display-message 'setenv -g DM yes'; said $1 display -p -t work hi; sleep 1; said $1 showenv -g DM
	for h in window-renamed session-renamed pane-exited session-created session-closed window-unlinked after-select-window client-resized after-display-message; do
		$1 set-hook -gu $h
	done
	$1 killw -t work:7
}
both "set-hook's hooks going off, their formats, an array's entries, -a, -u, -R, show-hooks' forms and refusals, commands written back" hooked
buffered() {
	said $1 deleteb
	said $1 setb one; said $1 setb -b named "a named"; said $1 setb "two
lines"; said $1 setb -a -b named "+more"; said $1 setb ""
	said $1 setb "$(printf 'a\tb\033c\\d')"
	said $1 setb -b "tab	x" no; said $1 setb -b "" no; said $1 setb -n x -b nosuch; said $1 setb
	said $1 lsb
	said $1 lsb -O name; said $1 lsb -O size -r; said $1 lsb -O bogus; said $1 lsb -F '#{buffer_name}' -f '#{==:#{buffer_size},3}'
	said $1 setb -b buffer1 -n renamed; said $1 setb -n top; said $1 lsb -F '#{buffer_name}'
	said $1 deleteb; said $1 deleteb -b nosuch; said $1 deleteb -b named; said $1 lsb -F '#{buffer_name}'
	said $1 pasteb -b nosuch
}
both "the buffers: set-buffer, list-buffers' forms, renames, delete-buffer and their errors" buffered
filed() {
	# one directory for both, so a refusal's path is the same; the files
	# each writes named for it
	d=$fx/bufs; mkdir -p $d
	(
		cd $d
		$1 deleteb -b named 2>/dev/null; while $1 deleteb 2>/dev/null; do :; done
		said $1 showb; said $1 saveb none.$1; said $1 showb -b nope; said $1 saveb -b nope none.$1; ls none.$1 2>/dev/null
		$1 setb one; $1 setb -b named 'a named'; $1 setb "$(printf 'two\nlines\ttab\033esc')"
		said $1 showb | od -c; said $1 showb -b named; echo
		said $1 saveb out.$1; od -c out.$1; said $1 saveb -b named out2.$1; said $1 saveb -a -b named out2.$1; cat out2.$1; echo
		said $1 saveb /nonexistent/dir/x; said $1 saveb; said $1 saveb a b; said $1 saveb - | od -c
		mkdir -p sub; (cd sub && said $1 saveb -b named rel.$1); ls sub | grep -c "^rel.$1\$"
		said $1 saveb -b named "f-#{session_name}.$1"; ls | grep -c "^f-.*\.$1\$"
		printf 'from file\n' >in1; said $1 loadb in1; said $1 showb; said $1 loadb -b lb in1; said $1 showb -b lb
		said $1 loadb nofile; said $1 loadb; printf 'piped\nin' | $1 loadb -; echo "rc $?"; said $1 showb; echo
		printf 'named pipe' | $1 loadb -b named -; echo "rc $?"; said $1 showb -b named; echo
		: >empty; said $1 loadb empty; said $1 showb; echo; said $1 lsb -F '#{buffer_name}:#{buffer_size}'
		$1 deleteb -b named; $1 deleteb -b lb; while $1 deleteb 2>/dev/null; do :; done
	)
	$1 send -t cap 'seq 1 100; clear' Enter
	sleep 2
	said $1 display -p -t cap '#{==:#{history_size},0}'; said $1 clearhist -t cap; said $1 display -p -t cap '#{history_size}'
	said $1 clearhist -H -t cap; said $1 clearhist -t nope; said $1 clearhist x
}
both "show-buffer, save-buffer to a file, -a, - and a format, load-buffer from a file and from standard input, clear-history, and their refusals" filed
moved() {
	ws() { sleep 1; $1 lsw -t "$2" -F '#I:#W:#{window_panes}#{?window_active,*,}' | tr '\n' ' '; echo; }
	$1 new -d -s mv $(sized $1); $1 renamew -t mv:0 a; $1 neww -d -t mv: -n b; $1 neww -d -t mv: -n c; $1 neww -d -t mv:5 -n f
	said $1 swapw -s mv:0 -t mv:2; ws $1 mv; said $1 swapw -d -s mv:0 -t mv:2; ws $1 mv; said $1 swapw -t mv:7
	said $1 movew -s mv:1 -t mv:2; said $1 movew -s mv:1 -t mv:3; ws $1 mv; said $1 movew -d -s mv:3 -t mv:1; ws $1 mv
	said $1 movew -a -s mv:5 -t mv:0; ws $1 mv; said $1 movew -k -s mv:0 -t mv:2; ws $1 mv; said $1 movew -r -t mv; ws $1 mv
	said $1 movew -s mv:9 -t mv:3; said $1 movew -s mv:0 -t mv:0
	said $1 splitw -t mv:0; said $1 breakp -s mv:0.1 -t mv:1; said $1 breakp -d -n nm -s mv:0.1; ws $1 mv
	said $1 breakp -s mv:1; ws $1 mv
	said $1 joinp -s mv:0 -t mv:0; said $1 joinp -s mv:4 -t mv:0; ws $1 mv; said $1 joinp -d -h -s mv:2 -t mv:0.1; ws $1 mv
	$1 lsp -t mv:0 -F '#P:#{pane_width}#{?pane_active,*,}' | tr '\n' ' '; echo
	$1 new -d -s mw $(sized $1); said $1 movew -s mv:3 -t mw:; ws $1 mv; ws $1 mw; said $1 breakp -s mw:0 -t mv:; ws $1 mv; ws $1 mw
	$1 kill-session -t mv
}
both "swap-window, move-window -a -k -r -d, break-pane, join-pane and their refusals, across sessions" moved
offset() {
	ws() { $1 lsw -t of -F '#I:#W#F' | tr '\n' ' '; echo; }
	$1 new -d -s of $(sized $1); $1 renamew -t of:0 a; $1 neww -d -t of: -n b; $1 neww -d -t of: -n c
	said $1 selectw -t of:+1; ws $1; said $1 selectw -t of:-; ws $1; said $1 selectw -t of:-4; ws $1
	said $1 selectw -t of:+x; said $1 selectw -t of:+0; said $1 swapw -d -s of:- -t of:+; ws $1
	said $1 movew -s of:0 -t of:+5; ws $1; said $1 movew -s of:1 -t of:-9
	$1 kill-session -t of
}
both "windows by + and -, a number after them, around the ends, and none there" offset
respawned() {
	seen() { sleep 1; $1 capture-pane -p -t "$2" | sed 's/ *$//' | grep -v '^$'; }
	mkdir -p $fx/rd; $1 new -d -s rs $(sized $1); $1 splitw -t rs; $1 respawnp -k -t rs:0.1 'echo second; sleep 30'
	said $1 respawnp -t rs:0.0; said $1 respawnp -t rs:0.1
	said $1 respawnp -k -t rs:0.0 -c $fx/rd 'pwd; sleep 30'; seen $1 rs:0.0
	said $1 respawnp -k -t rs:0.0 -e A=1 -e B=2 -e bad 'echo a=$A b=$B; pwd; sleep 30'; seen $1 rs:0.0
	said $1 respawnp -k -t rs:0.1; seen $1 rs:0.1
	$1 display -p -t rs:0.0 '#{pane_id} #{pane_index} #{window_panes} #{pane_active}'
	said $1 respawnp -t nope; said $1 respawnp -k -t rs:0.9
	said $1 respawnw -t rs:0; said $1 respawnw -k -t rs:0 'echo whole; sleep 30'; seen $1 rs:0
	$1 lsp -t rs:0 -F '#P #{pane_active} #{pane_width}x#{pane_height}'
	said $1 respawnw -k -t rs:7; said $1 respawnw -k -t nope:0
	said $1 switchc -t rs; said $1 switchc -n; said $1 switchc -T prefix; said $1 switchc -c nope; said $1 switchc -x; said $1 switchc a
	$1 kill-session -t rs
}
both "respawn-pane and respawn-window: -k, -c kept, -e, the command kept, their refusals; switch-client with no client" respawned
linked() {
	ws() { sleep 1; $1 lsw -t "$2" -F '#I:#W:#{window_panes}:#{window_linked}:#{window_linked_sessions}#{?window_active,*,}' | tr '\n' ' '; echo; }
	$1 new -d -s la $(sized $1); $1 renamew -t la:0 one; $1 neww -d -t la: -n two
	$1 new -d -s lb $(sized $1); $1 renamew -t lb:0 bee
	said $1 linkw -s la:0 -t lb:3; ws $1 la; ws $1 lb
	said $1 linkw -s la:0 -t lb:0; said $1 linkw -s la:0 -t lb:3; said $1 linkw -d -s la:1 -t lb:
	said $1 linkw -k -s la:1 -t lb:0; ws $1 lb; said $1 linkw -a -d -s la:0 -t lb:1; ws $1 lb
	$1 splitw -t lb:3; $1 renamew -t lb:3 shared; ws $1 la
	$1 display -p -t la:0 '#{window_linked_sessions_list}'
	said $1 unlinkw -t lb:3; ws $1 lb; said $1 unlinkw -t la:9
	$1 neww -d -t la:5 -n solo; said $1 unlinkw -t la:5; said $1 unlinkw -k -t la:5
	said $1 killw -t lb:1; ws $1 la; ws $1 lb
	said $1 linkw -s la:8 -t lb; said $1 linkw -s nope:0 -t lb; said $1 linkw x
	$1 kill-session -t lb; ws $1 la; $1 kill-session -t la
}
both "link-window -a -d -k, unlink-window, a linked window shared, killed and its session ended, and their refusals" linked
listed() {
	$1 bind -T lt a display hi; $1 bind -T lt 'M-"' display 'q;q'; $1 bind -r -T lt b kill-pane
	$1 bind -N 'a note' -T lt c 'display one; display two'; $1 bind -n F7 new-window
	said $1 lsk -T lt; said $1 lsk -1 -T lt; said $1 lsk -T lt c; said $1 lsk -T root F7
	said $1 lsk -T nope; said $1 lsk -T lt F12; said $1 lsk -T lt NoSuchKey; said $1 lsk a b
	said $1 lsk -N -T lt; said $1 lsk -N -a -T lt; said $1 lsk -N -P '> ' -T lt c; said $1 lsk -N -T prefix C-b
	$1 unbind -a -T lt; $1 unbind -n F7; said $1 lsk -T lt
	# commands whose flags x-tmux takes all of, so the usage is tmux's whole
	said $1 lscm clear-history; said $1 lscm bind; said $1 lscm kill-server; said $1 lscm nope; said $1 lscm a b
	said $1 lscm -F '#{command_list_name}|#{command_list_alias}' show-messages
	said $1 lsc; said $1 lsc -t nope
	said $1 showw -g mode-keys; said $1 showw -gv mode-keys; said $1 showw nope; said $1 showw -q x
	$1 display -p logged >/dev/null; said $1 nosuch
	$1 showmsgs | sed 's/^[0-9][0-9]:[0-9][0-9]: //; s/^client-[0-9]* //' | head -4; said $1 showmsgs x
}
both "list-keys' forms, notes and refusals, list-commands, list-clients, show-window-options, show-messages" listed
released() {
	(sleep 1; $1 kill-server) &
	said $1 wait-for never
	wait
}
both "kill-server lets a waiter go" released

exit $failed
