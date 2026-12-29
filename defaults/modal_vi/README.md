# MODAL VI

This Lua preset implements a subset of Vim editing in Pragtical. It runs
without an external editor. Press `Space ?` to see the current mode's keys.
Press `:` for Pragtical's command palette and `Space :` for Ex commands.
See [Compatibility limits](#compatibility-limits) for differences from Vim.

## Navigation

In NORMAL mode, press `Space` then `g` to open Go To Line. Enter a line
number and press Enter to jump there.

Press `Space e` to list editor commands, including `Space e s` for Settings
and `Space e l` for the log. `Space l` lists language server commands.
For example, `Space l g d` jumps to a definition and `Space l f` formats
the document with the optional LSP plugin.

In NORMAL mode, `H`, `M`, and `L` move to the first nonblank character
of the top, middle, or bottom visible line. In VISUAL mode, the same keys
extend the selection from its anchor. Use `3H` for the third line from the
top or `3L` for the third from the bottom. Each wrapped line counts once.

Use these scrolling keys in NORMAL or any VISUAL mode. Scrolling keeps the
selection anchor in place. The viewport follows wrapped rows and skips folds.

| Keys | Effect |
| --- | --- |
| `Ctrl+F`, `Ctrl+B` | Page forward or back with two rows of overlap. |
| `Ctrl+D`, `Ctrl+U` | Move down or up half a screen. |
| `Ctrl+E`, `Ctrl+Y` | Scroll down or up a row, keeping the cursor visible. |
| `zt`, `zz`, `zb` | Position the cursor line at the top, middle or bottom. |
| `zEnter`, `z.`, `z-` | Also move to the first nonblank on that line. |

A count before `Ctrl+D` or `Ctrl+U` sets the distance in rows for both
directions in this view. After `3Ctrl+D`, pressing `Ctrl+U` moves up three rows.

Use `ge` and `gE` for previous word and WORD ends. Repeat a character search
with `;` or reverse it with `,`. Use `{` and `}` for paragraph boundaries,
`+` and `-` for adjacent lines' first nonblank, and `4|` for column four.
Press `%` to match parentheses, brackets or braces. A count like `50%`
jumps to that percentage of the document.

Use `(` and `)` for sentences. Use `[(`, `])`, `[{` and `]}` to move to
unmatched delimiters. After `$`, vertical motions follow the ends of lines.

Set a mark with `ma`. Use `'a` for its line or `` `a `` for the exact position.
Use `''` to return to the previous jump line. `Ctrl+O` and `Ctrl+I` move
backwards and forwards in the jump list. Marks follow text as you edit.

In NORMAL, `/` opens Pragtical Find. `Space /` searches the project.
Use `g/` for Vim forward search and `?` for Vim backward search. Press
Enter to submit. Use `*` or `#` to find the word under the cursor, or
`g*` and `g#` for a substring.

After `/`, Normal `n` and `N` use Pragtical's next and previous matches.
After a Vim search they repeat it in the same or opposite direction.
Vim searches have their own pattern history, shared with Ex substitutions.
In Visual mode or after an operator, `/` keeps its Vim motion. For
example, `d/blue<Enter>` deletes up to the next match.

Use `gn` or `gN` to select a Vim match or find one in the requested
direction. Try `cgn` to change a match, `dgn` to delete it and `ygn` to yank
it. Use `g;` and `g,` to visit older and newer edits in this document.

Use `[[`, `]]`, `[]` and `][` for sections delimited by braces at column one.
`[m` and `]m` look for opening braces. `[/` and `]/` find C comment markers,
and `[#` and `]#` scan preprocessor conditionals. These scans use plain text.

`g0`, `g^` and `g$` use screen rows. `gm` goes to the screen midpoint and
`gM` goes halfway through the text. `go` takes a byte position. `ga` and
`g8` show character codes and UTF-8 bytes. `Ctrl+G` displays the file
position and `g Ctrl+G` reports document statistics.

`zh` and `zl` scroll horizontally. `zH` and `zL` scroll by half the view
width. Use `zs` or `ze` to align the cursor with a window edge. With code
folding enabled, `za` toggles a fold, `zc` closes it and `zo` opens it.
`zM` folds all regions and `zR` opens them. Pragtical detects the regions.
Manual fold creation and deletion are unavailable.

## Editing

Press `v`, `V` or `Ctrl+V` between an operator and a motion to change
the range type. For example, `dVw` deletes whole lines, `dvj` deletes
through the corresponding character below, and `d Ctrl+V j` deletes a
one-column rectangle across two lines.

Use `gI` to insert at column one and `gi` to resume the previous insertion.
`gR` overwrites by display width, including tabs and wide characters.
`gr` followed by a character replaces once. `U` restores the last edited
line. `gp` and `gP` place the cursor after pasted text. Use `[p` or `]p`
to match indentation on a linewise put. `zp` and `zP` avoid trailing
padding on a block put.

In NORMAL mode, type `d` to delete, `c` to change, or `y` to yank, then
type a motion. All three copy the affected text to the clipboard. Change
also enters INSERT so you can type the replacement.

| Keys | Effect |
| --- | --- |
| `dw` | Delete up to the next word, stopping before the newline. |
| `cw` | Change the rest of the current word and keep the spaces after it. |
| `d$` | Delete from the cursor through the end of the line. |
| `y2w` | Copy two words. |
| `2d3w` | Delete six words. Counts before and after the operator multiply. |
| `cc`, `dd`, `yy` | Change, delete, or yank whole lines. |

Common operator motions include `h j k l` and the arrows, `w W b B e E`,
`0 ^ $ g_`, `gg G`, `H M L`, and `f F t T` followed by a character.
Use `iw` for the inner word or `aw` to include adjacent space. The uppercase
forms `iW` and `aW` treat punctuation as part of the word. These objects also
work in VISUAL mode. Press Escape or switch views to cancel a pending operator.

Other objects include paragraphs (`ip`, `ap`), quotes, backticks, and paired
delimiters. For example, `ci"` changes the text between double quotes and
`da(` deletes the surrounding parentheses and their contents. `ib` and `iB`
select inside parentheses and braces. Use `is` and `as` for sentences, or
`it` and `at` for nested tags. For example, `cit` replaces the contents of
a tag and keeps both tags. Delimiter matching is textual and can differ from
Vim when quotes contain brackets.

- `D` and `C` delete or change to line end. `Y` yanks whole lines.
- `s` changes characters, `S` changes lines, and `X` deletes backwards.
- `r` replaces a character. `R` enters REPLACE. Backspace restores the
  overwritten text. Escape returns to NORMAL.
- `u` undoes an edit and `Ctrl+R` redoes it.
- `J` joins lines with spacing. `gJ` removes only the newline.
- `>>` and `<<` shift lines. Use a motion with either operator, as in `>j`.
- `~` toggles case. Use `gu`, `gU`, or `g~` with a motion or object.
  For example, `gUiw` capitalizes the entire word.
- `Ctrl+A` and `Ctrl+X` increase or decrease the next number. In VISUAL
  mode, prefix either with `g` to increase the step on each matching line.
- Use `=` with a motion to reindent, `gq` to reflow paragraphs to 79 columns,
  and `g?` for ROT13. Try `gg=G`, `gqap`, or `g?iw`.

## Insert shortcuts

By default INSERT uses Pragtical's shortcuts, including `Ctrl+C` for copy,
`Ctrl+V` for paste, `Ctrl+O` for Open File and Shift+Arrow for selection.
Enter uses the editor's normal indentation. Escape returns to NORMAL.
This setting leaves REPLACE, Visual modes and the other presets unchanged.

To use the Vim shortcuts below, turn off **Native Insert Shortcuts** in
**Settings → Plugins → Modal**. The setting applies immediately. For a Lua
startup configuration, set `config.plugins.modal.native_insert_shortcuts`
to `false` before the Vi preset loads.

With Vim shortcuts, `Ctrl+W` erases the previous word. `Ctrl+U` erases back
to the insertion start or line start. `Ctrl+H` acts as Backspace.
Use `Ctrl+T` or `Ctrl+D` to change indentation. `Ctrl+R` followed by a
register name inserts its contents. Enter, `Ctrl+J` and `Ctrl+M` open lines
without automatic indentation by default. Use `:set ai` to copy indentation.
The Normal commands `o` and `O` honor this option with either setting.

In INSERT, `Ctrl+O` runs one Normal command. `Ctrl+A` inserts the last
inserted text. `Ctrl+V` quotes a character or a three-digit decimal byte.
Use `Ctrl+Y` or `Ctrl+E` to copy from above or below when completion is
closed. The Insert key switches between Insert and Replace.

`Ctrl+N` and `Ctrl+P` use Pragtical's autocomplete plugin. After `Ctrl+X`,
use `Ctrl+L` for lines, `Ctrl+F` for files, `Ctrl+R` for registers or
`Ctrl+O` for LSP completion. `Ctrl+Y` accepts a suggestion and `Ctrl+E`
cancels. Enter accepts explicitly requested completions.

## Registers and selections

The unnamed register uses Pragtical's clipboard. Prefix an edit with `"a`
through `"z` to use a session register. An uppercase letter appends. Use
`"0` for the last unnamed yank, `"1` through `"9` for recent line deletes,
`"-` for a small delete, or `"_` to discard text without changing the
clipboard. For example, `"ayy` saves a line and `"ap` puts it below the cursor.

Use `p` to put a whole-line yank below the cursor or `P` to put it above.
For example, `yyp` duplicates the current line from any column. A characterwise
yank goes after or before the cursor character.

Press `v` to select characters, move to either end of the desired text, then
press `d` to delete, `y` to yank, or `c` to change the selection. Both ends
are included, even when moving backwards. Starting on the `b` in `abcde`,
`vlc` removes `bc` and enters INSERT. Type `X` and press Escape for `aXde`.

In VISUAL modes, `u`, `U` and `~` lowercase, uppercase or toggle the
selected text. A single `>` or `<` shifts the selection. Use `gv` to restore
the last selection or swap it with an active one. In character and line
selections, `I` inserts at the first line's start and `A` appends after the
last selected character.

Use `V` for **VISUAL LINE**. It selects the entire current line. For example,
`V2jy` yanks the current line and the next two, and `Vj>` indents two lines.

Use `Ctrl+v` for **VISUAL BLOCK**. Move with `h j k l` or the arrow keys to
select a rectangle. For example, `Ctrl+v`, `2j`, `l`, `d` deletes two columns
from three lines. Yank with `y`, then use `p` or `P` in NORMAL to put the
rows back as a rectangle. A count before the put repeats it horizontally.

In a block, `c` changes the selection, `I` inserts at its left edge, and `A`
appends at its right edge. Type once across the selected rows and press Escape
to return to one cursor. `I` skips rows that end before the block. `A` pads
short rows with spaces. Use `$` before `A` to append at each line's own end.

Press `v`, `V`, or `Ctrl+v` during a selection to switch its shape while
keeping its anchor. Press the current shape's key again, or Escape, to leave
Visual mode. In line and block selections, `o` swaps ends. In a block, `O`
swaps the horizontal corners.

In NORMAL mode, `.` repeats the last change at the cursor, including text
entered in INSERT. On `cat cat`, `cwdog<Esc>w.` produces `dog dog`.
Moving or yanking between edits preserves the change available to repeat.

## Macros

Type `qa` to start recording into register a and `q` in NORMAL to stop.
Use `@a` to play it, `3@a` to play it three times, and `@@` to replay the
last macro. `qA` appends to register a. Recording includes Insert text,
searches and Ex edits. A counted playback forms one undo step. Playback
stops at unrelated prompts and limits recursion to protect the editor.

## Command line

Press `:` to open Pragtical's command palette. To use Ex, press `Space`
then `:` or choose `modal:open-ex-command` from the palette. This also
works in Visual modes, which fill in the selected line range.

The examples use Vim notation. For `:w`, press `Space` then `:`, type `w`
and press Enter. Escape cancels. Tab cycles through matching commands,
filenames or supported `set` options. Shift+Tab cycles in reverse. Try
typing `sp` and pressing Tab to complete `split`.

Use `Ctrl+B` and `Ctrl+E` to move to the start or end of the prompt.
`Ctrl+U` deletes to the start, `Ctrl+W` removes a word and `Ctrl+R` inserts a
register. Up and Down recall input. Ex and search history are separate and
last for this session. `Ctrl+E` during completion restores the typed prefix.
Use `@:` in Normal mode to repeat the last Ex command.

### Files and windows

`ZZ` saves a modified document and closes its view. `ZQ` closes without
saving. `gf` opens the file under the cursor and `gF` follows a line number.
With the optional LSP plugin, `gd`, `gD` and `Ctrl+]` request a definition
and `K` requests symbol information.

Press `Ctrl+W` followed by one of these keys to manage native panes.

| Keys | Effect |
| --- | --- |
| `s`, `v`, `n` | Split above, split left or open a new split document. |
| `h j k l`, arrows | Focus a neighboring pane. |
| `w`, `W`, `p` | Cycle panes or return to the previous view. |
| `t`, `b` | Visit the first or last pane. |
| `x`, `r`, `R` | Exchange or rotate pane contents. |
| `H J K L`, `T` | Move a view to a split or a tab in another pane. |
| `+`, `-`, `<`, `>`, `=` | Resize panes or equalize dividers. |
| `o` | Gather other panes' document tabs into this one. |
| `f`, `F` | Open a file under the cursor in a split. |
| `q`, `c` | Close the active view using Pragtical's close command. |


| Command | Effect |
| --- | --- |
| `:w` | Save the file. An unnamed document prompts for a filename. |
| `:w path` | Name a new document or write a copy of a named one. |
| `:w! path` | Allow replacing an existing file. |
| `:q` | Close this view. Keep the last view open if there are edits. |
| `:q!` | Close without saving. Other views keep the shared document. |
| `:wq` | Save and close on success. |
| `:x` | Save only if modified, then close. |
| `:e`, `:e!` | Reload. The force form discards unsaved edits. |
| `:e path` | Open or create a file. Relative paths use the project root. |
| `:sp`, `:vs` | Split above or left. Supply a path to open another file. |

Pragtical stays open after the last view closes. The full command names
include `write`, `quit`, `edit`, `split` and `vsplit`.

### Tabs

Tab commands use the native tabs in the current Pragtical split. Each tab
holds one view. Other splits keep their own tabs and layout.

| Command | Effect |
| --- | --- |
| `:tabe path` | Open or create a file after this tab. Tab completes paths. |
| `:tabnew` | Open a blank tab. Also accepts a path, like `:tabedit`. |
| `:tabf name` | Find a file beside the current file or in the project root. |
| `:tab split` | Open a second view of the same document in a new tab. |
| `:tabs` | Pick a tab from a numbered list. |
| `:tabn`, `:tabp` | Go to the next or previous tab, wrapping at the ends. |
| `:tabfirst`, `:tablast` | Go to the first or last tab. |
| `:tabn 3`, `:tabn #` | Go to tab three or the last accessed tab. |
| `:tabm 0`, `:tabm` | Move this tab to the beginning or end. |
| `:tabm +2`, `:tabm -` | Move two places right or one place left. |
| `:tabc`, `:tabc 2` | Close this tab or tab two. The last tab stays open. |
| `:tabo`, `:tabo 2` | Keep only this tab or tab two. |
| `:2,4tabdo %s/old/new/g` | Replace matches in document tabs 2 through 4. |

Use `gt` and `gT` in NORMAL for next and previous. `3gt` goes to tab three,
`3gT` goes back three tabs and `g` followed by Tab returns to the previous
tab you visited. Ctrl+PageDown and Ctrl+PageUp also switch tabs.

Tab addresses use tab numbers. For example, `:0tabnew` inserts at the start
and `:2tabmove` moves the active tab after the original second tab.
`:tabclose` and `:tabonly` protect unsaved changes. Add `!` to discard them.
A document remains open if it still has a view in another tab or split.

`:tabdo` visits document tabs in order for editing commands or `w` on named
files. Use `:tabdo g/TODO/d` to remove lines containing TODO across tabs.
Each document has its own undo history.

### Editing

Use `.` for the current line, `$` for the last line, `%` for the entire
buffer, or a comma to separate two addresses.

| Command | Effect |
| --- | --- |
| `:12` | Jump to line 12. |
| `:.,.+2d` | Delete this line and the next two. |
| `:%y` | Yank the entire document. |
| `:2,5j` | Join lines 2 through 5. Add `!` to keep the original spacing. |
| `:2,5>`, `:2,5<` | Shift those lines right or left. |
| `:s/old/new/` | Replace the first match on this line. |
| `:%s/old/new/gi` | Replace every match, ignoring case. |
| `:undo`, `:redo` | Undo or redo a change. |
| `:g/pattern/d` | Delete matching lines. |
| `:v/pattern/d` | Delete lines that do not match. |
| `:g/pattern/p` | Print matching lines in Pragtical's log. |
| `:%normal I#` | Insert a hash before the first word of each line. |
| `:g/TODO/norm A!` | Append an exclamation mark to lines containing TODO. |

`:global` first marks matching lines in the range or the whole document.
A new line inserted by the command is skipped. `:normal` plays literal Vi
keys, finishing Insert mode automatically. `:normal!` uses the same preset
bindings. Use `u` to undo a batch of edits.

Vim search and substitute share a pattern. Leave it empty to reuse it.
Use `\<word\>` for word boundaries, `\(…\)` for a group, and `\1` in a
replacement to insert that group. An unescaped `&` in a replacement inserts
the whole match. In NORMAL, `&` repeats the substitution on this line without
flags and `g&` repeats it across the document with flags.

### Options

Use `:set` to show the supported values. Try `:set number?` to inspect one,
`:set nonumber` to hide line numbers and `:set nu!` to toggle them.
Multiple options can share a command, as in `:set et sw=2 ai`.

| Options | Scope |
| --- | --- |
| `number` (`nu`), `cursorline` (`cul`), `scrolloff` (`so`) | Editor |
| `wrap` | Current view with Pragtical's line wrapping plugin |
| `expandtab` (`et`), `autoindent` (`ai`) | Current document |
| `tabstop` (`ts`), `shiftwidth` (`sw`) | Same document indentation width |
| `ignorecase` (`ic`), `smartcase` (`scs`) | Vi searches and replacements |

These changes last for the current session. Use Settings for persistent
Pragtical preferences.

## Compatibility limits

The preset focuses on editing. Marks and jump history stay in one document.
Search translates common Vim patterns to Pragtical's PCRE2 engine. Advanced
Vim regex atoms and multiline searches can behave differently. Formatting
uses simple paragraph and indentation rules. The preset supplies a subset
of Ex commands. Shell commands, Vimscript, user mappings, command chaining
and Vim plugins are unsupported. The editor's native tab, undo, fold,
completion and mouse behavior can differ from Vim. `gs` runs a timer and
leaves the editor responsive. The preset does not provide a terminal,
a tag stack, Vim's Select mode or its spelling and digraph databases.
