# x-tmux

<p align="center"><img src="docs/bitwise-banner.svg" alt="x-tmux, with Bitwise the owl" width="100%"></p>

A terminal multiplexer written in
[x-lang](https://github.com/jonruttan/x-lang), after tmux, loaded as a
lang.

    x -l tmux -- [OPTIONS] [COMMAND [ARGS]]

    x -l tmux               # a session; C-b d detaches
    x -l tmux -- --help     # the options and the commands
    x -l tmux -- ls         # the sessions the server keeps
    x -l tmux -- attach     # back into one

## Install

It needs x-lang at the release `bundle.xon` declares.

    make install    copies the bundle to <share>/bundles/tmux and writes
                    its boot image

## Sessions

`new-session` (or `new`) makes a session and shows it on the terminal it
runs in: numbered windows of panes, each a shell on a pseudo-terminal,
laid out and bordered as tmux lays out its panes, with tmux's status
line listing the windows.  A
server keeps the sessions, as tmux's does; a client shows one, and
detaching leaves it running.  Each pane keeps a screen: the
bytes its program writes, read as a terminal reads them, into a grid of
cells and attributes, and the rows that changed rendered back out at the
pane's place.  tmux is what it is tested against.

## Panes and windows

The prefix is C-b, and after it, as tmux binds its keys:

    %     split the active pane left and right
    "     split it top and bottom
    o     the next pane
    arrows    the pane that way
    C-arrows  move the active pane's border a cell that way
    M-arrows  5 cells
    z     zoom the active pane to fill the window, or put it back
    ;     the pane active before
    q     show the panes' numbers; a digit then picks that pane
    t     show a clock over the active pane, until a key
    f     search every pane for a text, and choose from those that have it
    {     swap the active pane with the one before it
    }     swap it with the one after it
    C-o   rotate the panes forward through their places
    M-o   rotate them backward
    M-1   even-horizontal layout: the panes side by side
    M-2   even-vertical: one above another
    M-3   main-horizontal: the first pane above the others
    M-4   main-vertical: the first pane left of the others
    M-5   tiled: a grid
    M-6   main-horizontal-mirrored: the first pane below the others
    M-7   main-vertical-mirrored: the first pane right of the others
    Space the next of those layouts
    x     kill the active pane, asked first
    c     a new window
    n     the next window
    p     the previous window
    l     the window last shown
    0-9   the window of that number
    &     kill the window, asked first
    ,     rename the window
    :     the command prompt
    d     detach
    ( )   the client to the previous session, by name; to the next
    L     the client to the session it showed last
    s w   choose a session, or a window, from a tree of them all
    [     copy mode
    PgUp  copy mode, a page up; a page down to the bottom leaves it
    ]     paste the newest buffer
    #     list the buffers
    =     choose a buffer to paste
    -     delete the newest buffer
    ?     list the keys bound, with their notes
    ~     show the server's messages
    < >   a menu for the window; one for the pane
    C-b   a C-b to the pane

A new window takes the lowest free number and starts its shell where the
session was made.  The status line marks the shown window `*`, underlined,
and the one shown before it `-`; closing the shown window shows that one.
The status line's parts and styles are options, below.
A question on the status line takes `y` for yes and any other key for no.
A window is named after its active pane's foreground program, `[tmux]`
while that pane is in a mode, looked at as its panes write and at most
every half second, as tmux's automatic-rename names it; the name is the
kernel's for the process.  C-b `,` asks for a name on the status line,
the old one there to edit with emacs's keys, Enter taking it and Escape
leaving it; a renamed window keeps its name.
C-b `:` reads a line of tmux's commands, by their names, their aliases
or a prefix of only one name, with their flags and arguments as tmux
reads them; `;` splits the line and quotes and `\` work as in tmux.  A
line that does not read runs none of it, and a command that fails stops
the ones after it, tmux's message on the status line.  Up and Down go
through the last 100 lines, and Tab completes a command's name, a second
Tab showing the names it could be.  The commands are those of the keys
above: split-window, new-window, kill-pane, kill-window, kill-session,
select-pane, last-pane, select-window, next-window, previous-window,
last-window, rename-window, resize-pane, swap-pane, rotate-window,
select-layout, next-layout, previous-layout, display-panes, copy-mode,
paste-buffer, list-buffers, choose-buffer, delete-buffer, set-buffer,
choose-tree, find-window, clock-mode, display-menu, display-popup, send-prefix, switch-client and
detach-client, those of the
shell below,
with command-prompt,
confirm-before, display-message and those of the configuration below.
`display-message [-lp] [-d MS] [-F FORMAT] [FORMAT]` shows a format on
the status line for display-time, or MS, or until a key for 0; `-p`
shows it over the pane, `-l` as it is, and with no format tmux's
`[#{session_name}] #{window_index}:...` line.
An arrow picks, of the panes across the border that way, the one most
recently active, wrapping at the window's edges.  A resize moves the
border beside the pane, taking cells from the panes beyond it, each
keeping one, as tmux's resize-pane does; for half a second after a
key bound with -r, as the arrows are, another such key runs without the
prefix, tmux's repeat-time.  A zoomed window is marked `Z` on the status line;
splitting, killing, resizing, picking, moving or laying out panes puts
its pane back first.
A pane's number is its place in the window's pane order, which a split,
a swap or a rotation changes and a layout does not; swapping and
rotating move the panes through the places, each place keeping its
size.  The preset layouts are tmux's, sized as tmux sizes them, the main
pane 80 cells wide or 24 rows high; Space goes on from the layout last
given.  C-b `q` shows each pane's number for a second, in tmux's clock
digits where the pane has room, red for the active pane and blue for the
others, with its size at its top right; a digit picks that pane, the
prefix goes on as the prefix, and any other key puts the numbers away.
A pane whose shell exits is removed and its space given to the pane
after it, or before it when it was the last, and the pane active before
it is active again; every window's layout follows the terminal's size,
the change spread over its panes as tmux spreads it.  A window ends with
its last pane, a session with its last window, and the server with its
last session.

    choose-tree [-NrswZ] [-F FORMAT] [-f FILTER] [-O ORDER] [-t PANE] [TEMPLATE]

`choose-tree`, C-b `s` and `w`, lists every session over the pane, its
windows under it and their panes under them, each line led by the key
that picks it and the session's window count, the window's name and
flags, or the pane's command and flags.  `-s` starts with the sessions
shut, `-w` with the windows shut, and the selection on the pane's
session, its window, or with neither the pane, or its window when it is
the window's only one.  The box under the list previews the selected
one: a pane's screen, a window's panes side by side, a session's
windows side by side, each labelled, in red for the active one, as
tmux draws them.  The list takes choose-buffer's keys, and:

    Right +, Left -          open the item, or shut it or go to its parent
    M-+ M--                  open, or shut, every session
    Enter, or its key        switch to it, as TEMPLATE, `switch-client -Zt '%%'`
    O r                      sort by index or name, or turn it about
    c                        show every pane again, the filter let go

`%%` is the item's target, `=SESSION:`, `=SESSION:WINDOW.` or
`=SESSION:WINDOW.%PANE`, and `switch-client` to a pane makes it active,
`-Z` keeping a zoomed window zoomed.  `-f` keeps the panes its filter
is true for and what holds them, or every pane when it is true for
none, and the title says `(filter: active)` or `(filter: no matches)`;
typing one with `f` is not here.  `-F` is each line's text after the
name, and the formats have `session_format`, `window_format`,
`pane_format` and `pane_flags`.  The `activity` and `z` orders, `-G`
`-h` `-i` `-k` `-K` `-y`, killing with `x` `X`, marking, the `:`
prompt, `<` `>` scrolling the preview, the `H` and `i` keys, and the
preview following a pane's changes until a key are not here.  A pane
already in tree mode stays as it is.

    find-window, findw [-CiNrTZ] [-t PANE] TEXT

`find-window`, asked for by C-b `f`, is `choose-tree` with a filter that
keeps the panes TEXT is found in: on the screen, a line of it, not the
history, with `-C`, in the window's name with `-N`, in the pane's title
with `-T`, which here is always the host, and in any of them with none
of the three.  TEXT is a glob, `*` `?` and `[...]`, or a regular
expression with `-r`, `-i` takes either case, and `-Z` zooms the window
while the tree shows.  A comma in TEXT ends it for the name and the
title, and formats in it are expanded, as tmux has it.

    display-menu, menu [-MO] [-b LINES] [-C ITEM] [-H STYLE] [-s STYLE] [-S STYLE] [-t PANE]
        [-T TITLE] [-x X] [-y Y] NAME KEY COMMAND ...

`display-menu` shows a menu over the pane's window: an item for each
NAME, a format, its KEY beside it, and an empty NAME alone a line
across.  An item whose name comes to nothing is left out, and one led by
`-` is dim and cannot be chosen.  An item's key runs its COMMAND on the
pane; Up, Down, `k`, `j`, PPage, NPage, Home, End, `g` and `G` move and
Enter runs the one chosen; Escape, C-c, C-g and `q` close it.  `-C` is
the item chosen first, from 0, `-` for none; `-x` and `-y` place it as
display-popup's do, with `W` at the window's name on the status line and
`L` where the last menu was; `-H` colours the chosen item, and `-T`,
`-b`, `-s` and `-S` are display-popup's.  C-b `<` is a menu for the
window and C-b `>` one for the pane, with those of tmux's items whose
commands are here: not marking, floating a pane, `New After`, pasting or
copy mode's.  `-c` and the mouse are not here: `-M` starts with no item
chosen.

    clock-mode [-t PANE]

`clock-mode`, C-b `t`, shows the time over the pane in cells 5 rows high,
as plain text where that does not fit, until a key is typed: the key puts
the clock away and goes nowhere else, unless the root table binds it,
which then runs with the clock left up.  A mode entered over the clock
shows it again as it ends.

    display-popup, popup [-BCEkN] [-b LINES] [-d DIR] [-e NAME=VALUE] [-h ROWS] [-s STYLE]
        [-S STYLE] [-t PANE] [-T TITLE] [-w COLS] [-x X] [-y Y] [COMMAND [ARGUMENT...]]

`display-popup` runs COMMAND, or the shell, on its own terminal in a box
over the client's screen, half its size and in its middle unless `-h`
and `-w` give a size, as a number or a percentage, and `-x` and `-y` a
place: a number, a format, or tmux's letters `C` the middle, `R` and
`P` the pane's right and left, `P` its bottom, `S` the status line.
Every key goes to the program, the prefix too; Escape or C-c closes the
box.  `-E` closes it as the program ends, `-EE` only when it ends with
status 0, and `-k` at any key once it has ended.  `-T` titles the box,
`-b` draws it in `single`, `double`, `heavy`, `simple`, `rounded` or
`padded` lines, `-B` with none, `-s` and `-S` colour it and its border,
and `-C` closes it.  Asked again while one shows, it changes that one's
title, colours, lines and closing.  The command that asked waits until
the box closes, a shell leaving with the program's status, or 129 when
it closed first.  The client's detaching or switching closes it.  `-c`,
the mouse, dragging and resizing it, and the `M` and `W` places are not
here.

## Copy mode

Each pane keeps the 2000 rows that scroll off its top, as tmux keeps its
history.  Copy mode shows the pane as it was when the mode began, history
and all, with tmux's position at its top right -- led, when the top row
is the history's, by the time that row entered it -- and moves through it as
tmux's does, with tmux's keys: emacs's, or vi's when `VISUAL` or `EDITOR`
names vi.

    Up Down          the cursor a row, scrolling at the top and bottom
                     (emacs C-p C-n, vi k j)
    Left Right       a column (emacs C-f, vi h l)
    PgUp PgDn        a page, two rows short of the pane (emacs M-v C-v;
                     vi C-f, a page down)
    vi C-u C-d       half a page
    Home End         the line's start and end (emacs C-a C-e, vi 0 $)
    emacs M-< M->    the top of the history and the bottom (vi g G)
    q                leave (emacs Escape and C-c too)

With vi's keys the cursor stays on a row's characters, its end the last of
them.  A selection runs from where it began to the cursor, drawn black on
yellow, and copying it leaves the mode:

    emacs C-Space, vi Space    begin a selection
    emacs C-g, vi Escape       clear it
    vi V                       select whole lines
    emacs R, vi v C-v          a rectangle, or back to rows
    vi o                       the cursor to the selection's other end
    emacs M-w C-w, vi Enter    copy it
    vi A                       copy it to the end of the newest buffer
    emacs C-k, vi D            copy from the cursor to the line's end

A line is a row and the rows the terminal wrapped it onto.  As tmux
copies: with emacs's keys a selection stops short of the cell its later
end is on, and with vi's takes it; a row's trailing blanks are left out,
and a row's end, a newline, is taken where the selection runs past its
last character.  A row that wrapped keeps the blanks it holds and goes on
into the next with no newline.  What is copied is kept as the newest of
the server's paste buffers, 50 at most, and C-b `]` types the newest to
the active pane, each newline a carriage return.  Keys and pastes a
pane's program does not take at once wait for it, in order.

A rectangle takes the same columns from each row, from its left end to
its right, with emacs's keys short of the cursor's column where it is
the right end.  While there is one the cursor keeps its column up and
down, past a row's end, and the line's end is past the pane's edge.

A search asks for its text on the pane's bottom row:

    vi / ?           search down or up for the text Enter takes
    emacs C-s C-r    search down or up as the text is typed; C-s and C-r
                     there search on, or with no text, take the last
    n N              search again, the same way or the other
    vi * #           search down or up for the word at the cursor

As tmux searches, a search goes on from the other end, and a line is
searched as one, its wrapped rows and all.  Text all in lower case
matches either case, and vi's text is a regular expression where it has
one of `^$*+()?[].\`.  The matches on the pane show black on cyan, the
one the cursor is on black on magenta, and the position counts them,
for 200 ms at most as tmux does: past that it shows the count rounded
down to 1000, 100 or 10 with a `+`, or none.
The cursor goes to a match's start, but with emacs's keys a search down
puts it past the match's end.  A pane's last search is kept for its next
copy mode, n searching up.  The matches go with a selection, and with
emacs's keys with a move too.

The word at the cursor runs to a space or a character in tmux's
word-separators, the printable ASCII not a letter, a digit or `_`,
over a wrap; on a separator, it is the word after it.

A jump asks for one key on the pane's bottom row, the key typed its
answer, and moves to that character on the cursor's line, with
emacs's keys and vi's alike:

    f F              to the next or the one before
    t T              the cell before the next, or after the one before
    ; ,              jump again, the same way or the other

A jump stays on its line, the rows a wrap joins, and with emacs's keys
lets the matches go, as a move does.

## The paste buffers

The buffers are kept as tmux keeps them.  What copy mode copies is an
automatic buffer, named bufferN; one set by name with `set-buffer -b`,
or renamed with `-n`, is not, and only automatic buffers count towards
the 50.  Copy mode's append sets the newest automatic buffer again
under its name, so it is no longer automatic.  With no `-b`, a paste
and a delete take the newest automatic buffer.

    list-buffers [-r] [-F FORMAT] [-f FILTER] [-O ORDER]
    delete-buffer [-b NAME]
    set-buffer [-a] [-b NAME] [-n NEW] [DATA]
    paste-buffer [-p] [-b NAME]
    choose-buffer [-NrZ] [-F FORMAT] [-f FILTER] [-O ORDER] [TEMPLATE]
    show-buffer, showb [-b NAME]
    save-buffer, saveb [-a] [-b NAME] PATH
    load-buffer, loadb [-b NAME] PATH
    clear-history, clearhist [-H] [-t PANE]

`show-buffer` writes a buffer's bytes as they are, with no newline
after, to the shell that asked, or from a key over the pane.
`save-buffer` writes them to PATH, a format, `-a` after what the file
holds, and `load-buffer` makes PATH's bytes a buffer, an empty file
none; a PATH that does not start at the root is in the directory of the
shell that asked, or the session's.  `-` is the shell's own standard
output or input, so `pbpaste | x-tmux load-buffer -` and `x-tmux
save-buffer - | pbcopy` work.  A file that does not open is refused as
tmux refuses it, `No such file or directory: PATH`.  There is no
load-buffer -w.  `clear-history` lets a pane's history go; -H is taken
and does nothing more, hyperlinks not being kept.

`list-buffers` writes `NAME: SIZE bytes: "SAMPLE"` for each buffer, the
newest first, or by `-O name` or `size`; from a key its lines show over
the pane as tmux shows a command's output.  A sample is the buffer's
first 200 bytes, a newline, a tab, a backslash and a byte that is not
printable written as C writes them in a string.  The formats have
`buffer_name`, `buffer_size`, `buffer_sample`, `buffer_full` and
`buffer_created`, which `#{t:...}` and `#{t/p:...}` write as a time.

`choose-buffer`, C-b `=`, lists the buffers over the pane, each led by
the key that picks it, 0 to 9 then M-a to M-z, and its time and sample,
with a box under them previewing the selected one:

    Up Down, k j, C-p C-n    the buffer above or below, wrapping
    PgUp PgDn, C-b C-f       a page
    g G, Home End            the first or the last
    Enter p, or its key      paste it, as TEMPLATE, `paste-buffer -p -b '%%'`
    t T C-t                  tag it and go down, untag them all, tag them all
    P                        paste the tagged ones
    d D                      delete it, or the tagged ones
    O r                      the next sort order, or turn it about
    v                        a bigger preview, none, or the usual
    c                        show every buffer again, the filter let go
    q Escape C-g             leave

`-Z` zooms the window while the list shows, `-N` starts with no
preview, and `-f` keeps the buffers its filter is true for, as
choose-tree's does.  Searching, typing a filter, help and the editor of
tmux's buffer mode are not here.

## The screen

Each pane's screen is kept by the library
[x-lib-vt](https://github.com/jonruttan/x-lib-vt), which `bundle.xon`
requires.  `vt/vt` is the engine in x, the reference.  `vt/jit` compiles the
same engine with x-lang's assembler lane, proves it against the
reference on a random exercise of every sequence the screen reads, and
adopts it; where there is no JIT, or the two disagree, the reference
stays.  Compiled, a full 24x80 coloured repaint is read and rendered in
about 0.16 ms, against about 45 ms for the reference.  The rows are
reached through a row map, as tmux keeps its lines: a scroll turns the
region's part of the map and blanks the rows it frees, so a line
scrolled off a 24x80 screen costs about 1 µs compiled.  A line feed at the
bottom of a region on the main screen copies the region's top row to the
history first, and an erase of the whole screen copies the rows in use,
as tmux's scroll-on-clear does; ED 3 empties the history.

Read: printable bytes (wrapping at the margin, tmux's cursor running to
column 80 before a wrap), CR, LF, VT, FF, BS, TAB; CUP, HVP, CUU, CUD,
CUF, CUB, CHA, VPA; EL, ED, ECH; ICH, DCH; IL, DL; SU (each row kept in
the history, as a line feed keeps it) and SD; DECSTBM, IND, RI, NEL;
DECSC, DECRC; the alternate screen, ?1049 (with the cursor saved and
restored), ?47 and ?1047, as tmux keeps it; OSC strings and charset
designations, swallowed.  UTF-8: a character takes the cells its width
gives, wide ones two and combining marks none, by a table that agrees
with tmux 3.8; a byte no character starts with, or a character cut
short, is U+FFFD.

SGR: bold, dim, italics, underscore (4:0 to 4:5 too, any but 4:0 an
underscore), blink, reverse, hidden and strikethrough, each with its
reset; a foreground and a background of the 8 colours, the 8 bright
ones (90-97, 100-107), the 256 (38;5;N) and RGB (38;2;R;G;B), with
semicolons or colons; an underscore's colour (58) passed over.  A
sequence with a private marker (`CSI > 4;1 m`) is not an SGR.  A cell's
attribute byte numbers its style in the screen's table of 255, which a
render writes as each style's SGR; a table that fills gives up the
styles no cell uses.

The modes a program sets: ?25l hides the terminal's cursor while its
pane is the active one; ?1h has the arrows, Home and End sent to it as
ESC O X, whichever the terminal sends; ?2004h brackets C-b `]`'s paste between
ESC [ 200 ~ and ESC [ 201 ~, as `paste-buffer -p` does.  The mouse's
modes (?1000, ?1002, ?1003, ?1006) are kept, but no mouse report is
sent yet.  The compiled engine hands each byte past ASCII to the
reference, so text past ASCII reads at the reference's speed, and each
ED, SGR, SU, SD, mode set and reset, and colon between parameters.

## Configuration

As the server starts it reads tmux's files of commands, as tmux reads
them: `-f FILE`'s, else those of `/etc/tmux.conf`, `~/.tmux.conf`,
`$XDG_CONFIG_HOME/tmux/tmux.conf` and `~/.config/tmux/tmux.conf` that
are there.  A file holds a command a line, `;` splitting a line, `#`
starting a comment, `\` at a line's end joining the next, and `{ }`
holding commands over lines.  A file that does not read runs none of
it; otherwise each command runs and each that fails is reported, as
`FILE:LINE: MESSAGE` over the first session's first pane.  A tmux
command x-tmux does not have reads, and says `command NAME: not in
x-tmux` when it runs.

    bind-key, bind [-nr] [-T TABLE] KEY COMMAND...
    unbind-key, unbind [-an] [-T TABLE] [KEY]
    set-option, set [-gqsuw] OPTION [VALUE]
    set-hook [-agRu] HOOK[INDEX] [COMMAND]
    set-environment, setenv [-Fghru] [-t SESSION] NAME [VALUE]
    source-file, source [-q] FILE...

A key is named as tmux names it (`C-a`, `M-Left`, `^x`, `PPage`, `F5`);
`-n` binds it without the prefix, `-r` lets it repeat, and the keys
above are tmux's own bindings, which bind and unbind change.  The
options, with tmux's defaults:

    prefix              C-b
    display-time        750, milliseconds a message shows; 0 until a key
    display-panes-time  1000, milliseconds C-b q's numbers show
    repeat-time         500, milliseconds a -r key repeats
    history-limit       2000, rows a new pane keeps
    mode-keys           emacs, or vi when VISUAL or EDITOR is vi's
    clock-mode-colour   blue, for tmux's theme blue
    clock-mode-style    24; or 12, 12-with-seconds, 24-with-seconds
    menu-border-lines   single
    menu-border-style   bg=black,fg=white, for tmux's dark grey and light grey
    menu-selected-style bg=yellow,fg=black, for tmux's yellow and black
    menu-style          bg=black,fg=white, for tmux's dark grey and white
    message-limit       1000, the server's messages show-messages keeps
    message-style       bg=yellow,fg=black
    popup-border-lines  single
    popup-border-style  bg=black,fg=white, for tmux's dark grey and light grey
    popup-style         bg=black,fg=white, for tmux's dark grey and white
    status              on, or off: the panes have every row; set
                        status without a value turns it over
    status-interval     15, seconds between the status line's drawings
    status-justify      left, centre, right or absolute-centre
    status-left         [#{session_name}]
    status-left-length  10
    status-left-style   default
    status-right        tmux's: the pane's title in quotes and the time
    status-right-length 40
    status-right-style  default
    status-style        bg=green,fg=black
    window-status-format          #I:#W#{?window_flags,#{window_flags}, }
    window-status-current-format  the same
    window-status-style           default
    window-status-current-style   underscore
    window-status-last-style      default
    window-status-separator       a space

The status line is tmux's: status-left, then the windows, each in its
format and style, the shown one in window-status-current-*, the
separator between them, then status-right at the right end, each side
cut to its length.  When the windows do not fit they are cut about the
shown one, `<` and `>` where they are cut.  A style is tmux's: `fg=` and
`bg=` a colour's name, `bright` name, `colourN` or `#RRGGBB`, or
`default`; the attributes bold, dim, italics, underscore, blink, reverse,
hidden and strikethrough, `no` before one taking it away; `none` and
`default`.  A style option lies over status-style, and `#[STYLE]` in a
format over the style of its part.

A format is tmux's: `#{NAME}`; `#{?COND,A,B}`; `#{==:A,B}`, `!=`, `<`,
`>`, `<=`, `>=`, `||` and `&&`; `#{m:GLOB,X}`, 1 when GLOB matches all
of X, and `#{C:GLOB}`, the number of the first line on the pane's screen
GLOB is found in, or 0, each with `/r` for a regular expression and `/i`
for either case of A to Z, as `#{m/ri:P,X}`; `#{=N:X}` and `#{=-N:X}` cut to N
characters; `#{l:X}`, `#{b:X}` and `#{d:X}`; the letters `#H #h #D #P
#T #S #I #W #F`; `##`, `#,` and `#}`; `#(COMMAND)`, the last line COMMAND
wrote, run with `sh -c` the first time it is asked for and again a
second after it ends, empty until it has written one and from the
shell, as tmux has it.  The
names: session_name, session_windows, session_attached,
session_created; window_index, window_name, window_flags,
window_active, window_last_flag, window_zoomed_flag, window_panes,
window_width, window_height, window_linked, window_linked_sessions,
window_linked_sessions_list; pane_id, pane_index, pane_title (the host,
as tmux gives it), pane_current_command, pane_pid, pane_width,
pane_height, pane_active, pane_in_mode (how many modes it is in),
pane_mode (the one that shows), cursor_x and cursor_y (the
pane's cursor, each from 0); client_width, client_height,
client_prefix; host, host_short, pid; in a hook's commands, hook and
hook_session, hook_session_name, hook_window, hook_window_name and
hook_pane as tmux gives them; and an option by its name.
status-left, status-right and display-message write strftime's `%H %M
%S %d %e %k %l %m %y %Y %b %h %B %a %A %I %p %R %T %D %F %j` and `%%` first.

source-file from the prompt shows a file that does not read in the same
view, and a failing command's message on the status line.

## Commands

    new-session, new [-d] [-s NAME]      a session made and shown here,
                                         or with -d only made
    attach-session, attach, a [-t NAME]  a session shown here: NAME, or
                                         the newest not shown elsewhere
    list-sessions, ls                    the sessions, as tmux lists them
    kill-server                          every session ended, and the server
    any other command x-tmux runs        sent to the server and run there

Any other command is the prompt's, read from the shell's words as tmux
reads them, `;` a word of its own between commands, and run in the
session tmux would run it in: the one holding the pane `$TMUX` and
`$TMUX_PANE` name, which x-tmux sets in each pane, else the one used
last.  What it prints goes to standard output, its message to standard
error, and the status is tmux's.  With no server, `no server running on
PATH`.  Those that serve scripts:

    has-session, has [-t SESSION]         status 0 when it is there
    rename-session, rename [-t SESSION] NAME
    kill-session [-t SESSION]
    display-message, display -p [-t PANE] [FORMAT]
    list-windows, lsw [-a] [-F FORMAT] [-f FILTER] [-t SESSION]
    list-panes, lsp [-as] [-F FORMAT] [-f FILTER] [-t TARGET]
    send-keys, send [-Hl] [-N COUNT] [-t PANE] KEY ...
    show-options, show [-gqsvw] [NAME]
    show-window-options, showw [-gv] [NAME]
    list-keys, lsk [-1aN] [-P PREFIX] [-T TABLE] [KEY]
    list-commands, lscm [-F FORMAT] [COMMAND]
    list-clients, lsc [-F FORMAT] [-f FILTER] [-t SESSION]
    show-messages, showmsgs
    split-window [-hv] [-t PANE], new-window [-d] [-n NAME] [-t SESSION:INDEX],
    select-layout [-np] [-t PANE] [LAYOUT], rename-window [-t WINDOW] NAME
    capture-pane [-aCeJNpq] [-S START] [-E END] [-t PANE]
    pipe-pane [-IOo] [-t PANE] [COMMAND]
    wait-for [-L | -S | -U] CHANNEL
    run-shell, run [-bCE] [-c DIRECTORY] [-t PANE] [COMMAND]
    if-shell, if [-bF] [-t PANE] TEST COMMAND [COMMAND]
    set-window-option, setw [-gqu] NAME [VALUE]
    set-environment, setenv [-Fghru] [-t SESSION] NAME [VALUE]
    show-environment, showenv [-ghs] [-t SESSION] [NAME]
    set-hook [-agpRuw] [-t TARGET] HOOK[INDEX] [COMMAND]
    show-hooks [-gpw] [-t TARGET] [HOOK[INDEX]]
    break-pane, breakp [-d] [-n NAME] [-s PANE] [-t SESSION:INDEX]
    join-pane, joinp, move-pane, movep [-dhv] [-s PANE] [-t PANE]
    swap-window, swapw [-d] [-s WINDOW] [-t WINDOW]
    move-window, movew [-adkr] [-s WINDOW] [-t SESSION:INDEX]
    link-window, linkw [-abdk] [-s WINDOW] [-t SESSION:INDEX]
    unlink-window, unlinkw [-k] [-t WINDOW]
    respawn-pane, respawnp [-k] [-c DIRECTORY] [-e NAME=VALUE] [-t PANE] [COMMAND]
    respawn-window, respawnw [-k] [-c DIRECTORY] [-e NAME=VALUE] [-t WINDOW] [COMMAND]
    switch-client, switchc [-lnp] [-c CLIENT] [-t SESSION] [-T TABLE]

A target is tmux's: `SESSION:WINDOW.PANE`, each part left out for the
current one; `%N` a pane by its id; a session or a window by its name
or the start of only one, `=` asking for the whole name, a window also
by its number, or `+` or `-` and how many after or before the shown one;
a pane by its number, `+` or `-`; a bare word a pane,
else a window, else a session.  list-windows and list-panes print
tmux's lines, the layout as tmux 3.8's JSON; send-keys sends a key's
bytes as tmux does, xterm's modifiers on the cursor and function keys;
show-options quotes a value as tmux does.
x-tmux gives a session made with -d and no client a status line, so its
panes have 23 rows where tmux's have 24; list-panes has no
`history_bytes`; send-keys to a pane in copy mode goes to its program;
a command run from inside a pane is not refused as nesting.

capture-pane writes a pane's lines as tmux does: 0 the screen's top
row, a negative line the history's, `-` its oldest or the screen's last;
with -e each change of style as tmux's SGR; with -C a backslash twice
and ESC as `\033`; with -a the screen under the alternate one; without
-p the lines kept as a paste buffer.  A line runs to the cells tmux's
grid would hold for it, its trailing spaces dropped; with -N they stay;
with -J a line runs to its last cell written and one that wrapped goes
on into the next.  A cell an erase blanks keeps the whole style, where
tmux's keeps only the background, so -e may write an attribute or
foreground there that tmux does not;
a tab is captured as the spaces it moved over; a curly underscore is
written 4, and an underscore's colour is not kept; there is no -b, -T,
-P or -M.  wait-for waits for a signal on a channel, one sent with no
one waiting kept for the next; -L and -U lock and unlock it, the lock
given to the next to wait; kill-server lets every waiter go.  pipe-pane
runs COMMAND with `sh -c`, the pane's output to its standard input
(-O), its standard output to the pane (-I), or both; no COMMAND closes
the pane's pipe, -o only opens one when there is none, and
`#{pane_pipe}` says whether one is open.  run-shell runs COMMAND with
`sh -c` in the shell's directory or -c's, its standard error dropped
unless -E: its output, then `'COMMAND' returned N` or `terminated by
signal N`, printed for the shell, which gets its status, or shown over
the pane from a key or with -t; -b runs it without waiting, showing what
it wrote over the pane, and -C runs COMMAND as tmux commands.  if-shell
runs the first COMMAND when TEST succeeds, else the second; with -F
TEST is a format, true when not empty and not 0.  A file's run-shell or
if-shell is waited for before its next line, the server serving
clients meanwhile, so a command that calls back into it runs.
set-window-option is set-option's; there is no run-shell -d.  A
run-shell's output replaces what a view shows, where tmux adds to it.

The environment a pane's program, a run-shell's or a pipe-pane's gets is
tmux's: the server's own as it started, set-environment -g changing it,
with the session's over it.  A session takes tmux's update-environment
names, DISPLAY, SSH_AUTH_SOCK and the rest, from the client that makes
it or attaches to it, a name the client does not have marked to be
taken away;
x-tmux does not let update-environment be set.  -u takes a name out,
-r marks it to be taken away, -h hides it from new processes and from
show-environment without -h, and -F expands VALUE as a format.
show-environment prints NAME=VALUE, or -NAME for one marked, and with
-s as sh commands.  set-hook sets COMMAND, read as tmux reads it, for a
hook: at INDEX, after the last with -a, else in the place of all it
had; -u unsets it, or INDEX's, and -R runs it now.  A hook's commands
run after the command that set it off, before those after it.
after-NAME goes off after each command NAME that worked, and
session-created, session-closed, session-renamed, window-linked,
window-unlinked, window-renamed, pane-exited, client-attached and
client-detached as tmux sets them off; tmux's other hooks may be set,
and never go off.  show-hooks writes each command back as tmux does,
and with -w the window and pane hooks.  Hooks are one table: -g, -w, -p
and a target set the same, and show-hooks without -g shows them all.
break-pane makes a pane a window of its own, at INDEX or the lowest free
number, a pane alone in its window taking the window with it;
join-pane and move-pane split PANE, below it or with -h right of it,
for the -s pane; swap-window puts two windows each at the other's
number, the current number kept or with -d the current window
followed; move-window puts a window at INDEX, with -a after it and the
windows there moved up, with -k the window there killed, and -r
numbers a session's windows again from 0.  Each works within a session
and across them, the window or pane made current unless -d, and
refuses as tmux refuses: `index in use: N`, `same index: N`, `source
and target panes must be different`.  join-pane has no -b or -l, and
swap-window sets off window-unlinked and window-linked, which tmux's
does not.

respawn-pane runs COMMAND, by `sh -c`, or the command the pane last ran,
or the shell, in the pane in place of its program: the pane keeps its
id, number and history, leaves copy mode, its screen cleared.  -c
starts it in DIRECTORY, which later respawns keep; -e sets NAME=VALUE
for it alone, and may repeat.  Without -k a pane whose program runs is
refused, `respawn pane failed: pane S:W.P still active`.  respawn-window
kills the window's panes but its first and respawns that one over the
whole window, the window shown and unzoomed, refused as tmux refuses
without -k.  Their words after the flags are joined into one command
for `sh -c`, where tmux runs two or more as a program and its
arguments.
switch-client shows the client -c names, by its name or terminal, or the
current one, the session -t names, at its window when one is named;
-n and -p the session after and before the client's in name order,
around the end; -l the one it showed before.  A client that leaves a
session leaves it with no client; the session it goes to, its client
sent away as attach sends one.  -T makes TABLE the one the client's next
key is looked up in, then root again, a key the table lacks looked up in
root; `table T doesn't exist` for one with no bindings.  With no client
attached, `no current client`.

link-window puts a window in a second place, at INDEX or the lowest free
number, in another session or the same one: the one window, its panes,
name and layout, shown in each.  -a links it after INDEX and -b at it,
the windows there moved up; -k unlinks or kills the window at INDEX;
the window is made current unless -d.  It refuses as tmux refuses,
`index in use: N`, `same index: N`.  unlink-window takes a window out of
one session, the session's last window shown; a window linked once is
refused, `window only linked to one session`, or killed with -k.  A
session whose last window goes ends.  kill-window kills a linked window
in every session, and kill-session kills only the windows no other
session links.  A window linked into sessions of two sizes has the
layout of the session that laid it out last.

list-keys writes each binding as the bind-key that makes it, the tables
in name order and each table's keys in tmux's order of them, the table
and key padded to the widest and `-r` marked when one repeats; -1 the
first alone, KEY its binding alone.  With -N it writes the bindings with
a note, each led by the prefix key or -P's text, -a adding those with
none by their commands; every binding x-tmux makes has tmux's note.  The
tables are x-tmux's: prefix, root and those bind -T makes; copy mode's
keys are not a table, and there is no -F, -O or -r.  list-commands writes
`NAME (ALIAS) USAGE` for each command x-tmux runs, its usage tmux's with
only the flags x-tmux takes; -F's format has `command_list_name`,
`command_list_alias` and `command_list_usage`.  list-clients writes
tmux's `NAME: SESSION [WIDTHxHEIGHT TERM] (FLAGS)` for each client
attached, the name its terminal's, or `client-PID` for one with none,
the flags `attached,focused` and `UTF-8` when its locale is; the
`client_*` formats are those, `client_tty`, `client_pid`, `client_utf8`,
`client_readonly`, `client_control_mode` and `client_key_table`, with no
uid, user or terminal type.  show-window-options is show-options -w;
x-tmux's options are the server's alone, so without -g it prints nothing,
where tmux prints those set on the window.
show-messages writes the server's log, the newest first and
message-limit's kept, each `HH:MM: ` and what tmux logs: each command
run, by the client that sent it, by the key of the attached client's
that ran it, a prompt's answer by the key that asked, or by none; and
each message shown or sent back, an error to an attached client
capitalised as its status line shows it.  It has no -J, -T or -t.

A hook's commands run in the session's current window and pane, where
tmux runs an after-NAME's at its command's target: after new-window,
`#{window_index}` is the shown window's, not the new one's.

Each may be led by `-L NAME` or `-S PATH` for the server's socket,
`$TMUX_TMPDIR/x-tmux-UID/NAME` (`/tmp` when `TMUX_TMPDIR` is not set,
`default` with no `-L`), and `-f FILE` for the file a server it starts
reads; with no command after them, new-session.  The engine's own
commands:

    vt check FILE         FILE fed to a screen by each engine, compared
                          after every 4096-byte read
    vt bench FILE         FILE fed and rendered by each engine, timed
    vt dump FILE          FILE fed to a 24x80 screen: its rows and cursor
    vt exercise SEED N    N random operations, as bytes

## Tests

    make test     the suite
    make check    the suite against tests/contract/known-failures.txt
    make card     docs/card.md: its format and its programs

[docs/card.md](docs/card.md) is the card: the command line, the keys, the
commands, the options and the formats, in tables and programs that `make
card` runs against a server of their own.

The screen engine's specs are x-lib-vt's: what tmux 3.8 shows for the
same bytes, and the compiled engine held to the reference read by read.
`tests/specs/03-layout` holds the layout to the pane sizes tmux 3.8
reports for the same splits, kills, resizes, swaps, rotations, preset
layouts and window sizes, and the pane an arrow picks to tmux's;
`04-copy` holds copy mode's moves to the
positions and cursors tmux 3.8 reports for the same keys; `05-command`
holds the command line's words, names and flags to how tmux 3.8 reads
them, its messages to tmux's, and commands written back to how tmux 3.8
writes them; `06-keys` holds the keys typed and
the names bind reads to tmux 3.8's, the bytes send-keys sends to
tmux's, and a file of commands and a shell's words to how tmux 3.8
reads them; `07-format` holds formats to what tmux
3.8's display-message -p gives for them; `08-capture` holds the lines
capture-pane names and writes, plain, with -e, -C, -J and -N, to tmux
3.8's.

    X=/path/to/x sh tests/oracle/panes.sh

runs x-tmux inside a real tmux pane, drives it with send-keys and reads
it with capture-pane: typing, both splits, the next pane, a kill, a shell
exiting, zoom, arrows, moved borders, the last pane, swaps, rotations,
layouts, a resize, each pane's size checked by `stty size`; the panes'
numbers; copy mode;
windows made, shown, refused, asked about, killed and closed; then
detaching, `ls`, attaching again, window names and renaming, the command
prompt, the status line's options and display-message, the last
pane exiting and
`kill-server`, with tmux's messages; then a configuration's prefix,
bindings and errors, and source-file; then commands from a shell, run
against x-tmux and against tmux on a socket of its own, their output,
messages, status and send-keys' bytes the same, and capture-pane,
wait-for, pipe-pane, run-shell, if-shell and setw's, set-environment,
show-environment, set-hook, show-hooks and the hooks going off,
swap-window, move-window, link-window, unlink-window, break-pane and
join-pane, show-buffer,
save-buffer, load-buffer and clear-history, list-keys, list-commands,
list-clients, show-window-options and show-messages, respawn-pane,
respawn-window and switch-client's refusals with no client; a file's
#() and run-shell calling back into the server.

## Licence

MIT No Attribution (MIT-0). See [LICENSE](LICENSE).
