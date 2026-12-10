# Duo Commander

A dual-pane file manager for macOS, in the Total Commander tradition — built around one idea: **every key binding and every external tool is yours to change in a config file.**

The feature list is deliberately short. Two panes, keyboard navigation, copy/move/rename/new-folder/trash, recursive search, and whatever editor, viewer, terminal and diff tool you point it at. Native Swift and SwiftUI, no dependencies.

```
┌─ favorites ───────────────────────────────────────────────┐
│ 1 home  2 Desktop  3 work  4 Downloads  5 +   → left pane │
├────────────────────────────┬──────────────────────────────┤
│ 📂 ~/work/DuoCommander     │ 📁 ~/Downloads               │
│ Name          Size  Mod.   │ Name          Size  Mod.     │
│ ..                         │ ..                           │
│▌Sources/        ––  12-09  │ archive.zip  4.2 MB  12-08   │
│▌Tests/          ––  12-09  │ notes.md      1 KB   12-07   │
│ README.md    14 KB  12-09  │                              │
├────────────────────────────┴──────────────────────────────┤
│ ⌃R Rename ⌃E Edit ⌃C Copy ⌃M Move ⌃N Folder ⌃D Trash  ⌃F │
└───────────────────────────────────────────────────────────┘
```

## Build and run

Requires macOS 14 and a Swift 6 toolchain (Xcode 16).

```bash
swift test                    # 272 tests over the pure logic
./Scripts/bundle.sh           # produces "Duo Commander.app"
open "build/Duo Commander.app"
```

`swift run DuoCommander` works for development, but the `.app` bundle is the one macOS will reliably grant folder access to — see [Folder permissions](#folder-permissions).

### Diagnostic modes

Some things cannot be proven by a model test: whether the cursor is actually *painted*, whether the status bar got squeezed out of the window, whether a keystroke is fast. Those have their own harnesses, which read pixels and measure milliseconds:

```bash
swift run DuoCommander --render-check    # is the cursor drawn, in every state
swift run DuoCommander --perf-check      # ms per keystroke, by folder size
XDG_CONFIG_HOME=$(mktemp -d) swift run DuoCommander --layout-check
```

`--layout-check` builds a real `AppState`, so point `XDG_CONFIG_HOME` at a scratch directory to keep it away from your own config. `--perf-check` takes `DUO_PERF_SIZES=1000` to measure one folder size instead of three.

## Default keys

**Type a letter to find a file; commands live on ⌃.**

Typing a letter in any macOS list jumps to a matching row. When you press `c` in a file list, your hand expects to land on something beginning with "c" — a copy starting instead is a surprise, and a key that moves files deserves a modifier. ⌃ rather than ⌘ because ⌘C/⌘V already mean clipboard copy and paste to every Mac user, which is not what "copy to the other pane" does.

| Command | Key | | Navigate & select | Key |
|---|---|---|---|---|
| **Copy** to other pane | `⌃C` | | Find by name | just type |
| Open in **editor** | `⌃E` | | Next match | repeat the letter |
| **Move** to other pane | `⌃M` | | Switch pane | `Tab` |
| Rename | `⌃R` | | Move cursor | `↑` `↓` |
| New folder | `⌃N` | | Extend selection | `⇧↑` `⇧↓` |
| **Move to Trash** | `⌃D` `⌫` | | Open / enter folder | `Enter` / `→` |
| Open in viewer | `⌃V` | | Parent folder | `←` / `⌘↑` |
| Toggle hidden files | `⌃H` | | Select all | `⌘A` |
| Reveal in Finder | `⌃O` | | Cancel find / collapse | `Esc` |
| Open **terminal** here | `⌃T` | | Reload config | `⇧⌘,` |
| **Search** folder and below | `⌃F` `⌘F` | | Go to folder | `⇧⌘G` `⌘L` |
| **Compare** left and right | `⌃=` | | **Quick Look** | `Space` |
| Follow other pane's folder | `⌃S` | | Copy / paste files | `⌘C` / `⌘V` |
| Go to **favorite** | `⌃1`–`⌃5` | | Get Info | `⌘I` |
| Add folder to favorites | `⌘D` | | Bigger / smaller text | `⌘+` / `⌘-` |

**`⌫` deletes.** Finder leaves a bare `⌫` doing nothing and reserves deletion for `⌘⌫`, but a key labelled "delete" that jumps to the parent folder instead is the more surprising of the two — and deletion here is always to the Trash, so it is always recoverable. `⌦` and `⌘⌫` do the same. Parent folder is still on `←` and `⌘↑`. To match Finder exactly, put `"backspace": "goParent"` (or `"none"`) in your config.

**Total Commander's function keys** work too — F2 rename, F3 edit, F4 view, F5 copy, F6 move, F7 new folder, F8 trash, F9 compare — as do the Mac-native equivalents ⇧⌘C, ⇧⌘M, ⇧⌘N, ⌘R, ⌘E, ⌘⌫. Function keys only reach the app if **System Settings → Keyboard → Keyboard Shortcuts → Function Keys → "Use F1, F2, etc. as standard function keys"** is on.

⌃Space (input source) and ⌃arrows (Mission Control) are left alone, because macOS owns them.

## Features

### Find by typing

- Type to jump to the first row starting with those letters. Case and accents are ignored (`cafe` → `café.txt`).
- Keep typing within a second to extend the prefix (`s` `r` `c` → `src`).
- **Repeat one letter** to step through the matches, wrapping at the end.
- While a prefix is open, `Space` is part of the filename; on its own it is Quick Look.
- `Esc` cancels the prefix first, and only collapses the selection once there is no prefix left.
- Turn it off with `"typeToSelect": false` to free bare letters for commands.

Korean filenames do not work this way, and cannot: a Korean IME delivers pre-composition jamo (`ㅎ`, `ㅏ`, `ㄴ`), and comparing those against a composed filename needs a real text field. Use `⌃F` instead — that is a text field, so it gets finished characters.

### Search a folder and everything under it (`⌃F`)

- Results fill in as you type; a new keystroke cancels the running walk and starts another.
- **Part of a name is enough** (`port` finds `report.md` and `export`). Case, accents and Unicode normalisation are ignored, so **Korean filenames match**.
- `*` and `?` switch to a **glob against the whole name** (`*.png`, `file-?.txt`) — the shell meaning, because a substring search for `*.png` would find nothing.
- Each row says **which folder it came from**: several files with the same name is the normal case in a recursive search.
- `↑` `↓` to move, `↩` to go there. A folder opens; a file takes the pane to its folder with the cursor on it.
- Hidden files follow the pane's own setting (`⌃H`). App bundles are not descended into.
- Stops at **1000 matches** — a list longer than that is not one anybody reads, and a search started on `/` by accident has to end. It says so when it stops.
- Unreadable subfolders are skipped rather than aborting the search.

### Compare left and right (`⌃=`)

Hands what you are looking at to a diff tool.

- **Two items selected in one pane** compares those two with each other — picking two files side by side in one folder is the common case, and pulling in the other pane there would be a surprise.
- Otherwise it compares **what each pane has focused**, left pane always on the left.
- **Folders work too**: two paths go out and the diff tool decides what they mean, so this is one action rather than two.
- With the cursor on `..`, the pane's own folder goes out — so `⌃=` from both `..` rows compares the two folders.

### Favorites (`⌃1`–`⌃5`)

Five folders in numbered slots. The strip above the panes shows the same slots as chips, so a click does exactly what the key does.

- The number on the chip *is* the shortcut. A name alone would leave the keys undiscoverable, so the bar and the keys always agree.
- `⌘D` saves the current folder in the first free slot. **Clicking an empty (dashed) chip** puts the current folder there.
- Right-click a chip → set to this folder / rename / remove.
- A favorite pointing at an unplugged disk is **dimmed, not deleted**. Plug it back in and it works; click it meanwhile and the status bar says why not.
- Stored in `~/.config/duo/favorites.json`, hand-editable. An empty list stays empty — it will not refill itself on the next launch.

### Right-click menus

File rows and empty space (and the header, footer and `..`) each get a Finder-shaped menu. Control-click works the same.

Finder's *actual* menu cannot be borrowed: it is built inside Finder, and the extensions that add to it load into Finder, not into other apps. Everything the *system* offers about a file is here, though — the real **Open With** list from Launch Services, real **Quick Look**, the **Share** sheet, and Finder's **Get Info** window.

| On a row | On empty space |
|---|---|
| Open · **Open With ▸** · Quick Look | New Folder · Paste |
| Copy / Move / **Compare** with other pane | Sort By ▸ · Hidden files · Refresh |
| Rename · **Duplicate** · **Compress** · Trash | Select All · Go to Folder · Search here |
| Copy · Copy Pathname | Reveal in Finder · Terminal · Copy Pathname |
| Get Info · Reveal · Terminal · Edit | Follow other pane's folder · Add to Favorites |
| Share… | |

- Right-clicking **inside the selection** acts on all of it; right-clicking outside it selects that row first. Finder does the same, and the alternative is how people delete a file they could not see highlighted.
- **Open With** is the real Launch Services list, default app first. For a multi-file selection, only apps that can open all of them.
- **Compress** shells out to `ditto` (one item) or `zip` (several). Those are the tools that already handle resource forks, symlinks and permissions the way the rest of macOS expects.
- **Get Info** has no public API, so Finder is asked to open its own window. macOS prompts once for automation permission; if you decline, the status bar says so and nothing else breaks.
- `⌘C` / `⌘V` are **Finder's file clipboard** — paths go on the pasteboard, and pasting copies them into the current folder. Copy in Finder and paste here, or the other way round.

### Two panes to the same folder (`⌃S`)

`⌃S` sends the **focused** pane to the other pane's folder. To line up on the left, press it in the right pane, and vice versa.

One direction, not two. The pane you are looking at is the one you can see is in the wrong place, so "make this one match that one" is the move that needs a key; its mirror image on a second key just meant working out which key moved which pane first.

If both panes are already there it does nothing and says so — navigating resets the cursor to the top, and losing your place to achieve nothing is a bad trade.

### Text size (`⌘+` / `⌘-` / `⌘0`)

Fonts, padding, column widths and icons grow together, in seven steps from 75% to 160%. The current level appears in the status bar only when it is not 100%.

Steps rather than a percentage per press: multiplying by 1.1 lands on values nobody chose (1.21, 1.331) and never returns to exactly 1.0, so `⌘-` after `⌘+` would leave the window subtly off. With a ladder, **`⌘+` then `⌘-` is always a no-op**.

### Drag and drop

Finder's rules, with nothing to configure.

| | |
|---|---|
| Within one volume | move |
| Across volumes | copy (a cross-volume move is a copy plus a delete, which is not done quietly) |
| Hold `⌥` | always copy |
| Hold `⌘` | always move |

- **Drag out** to Finder, the other pane, or another app. Dragging one row of a multi-row selection carries **the whole selection** — the selection does not collapse under the press.
- **Drop onto a folder row** to go inside it; that row gets a border. Anywhere else (a file row, blank space, header, footer) targets **that pane's current folder**, and the whole pane gets the border — a single file row lighting up would read as "into this file".
- Name clashes raise the **same prompt** as `⌃C`/`⌃M`: skip / replace / keep both. Replace moves the existing item to the Trash first, here too.
- Dragging a folder into itself, into its own subfolder, or into the folder it is already in shows a **no-drop cursor**. So does a drop while a prompt is up or a transfer is running: no drop is silently swallowed.

### Mouse and selection

One click selects a row, double-click opens, `⇧`-click extends a range, `⌘`-click toggles one row. Clicking **anywhere** in a pane — including the blank area below the last row — makes that pane the active one.

The selection model is Finder's, not Total Commander's: there is one selection, and the cursor is its focused member.

- `↑` `↓` always leave **exactly one** row selected.
- `⇧↑` `⇧↓` grow a range. Inside a multi-row selection, the row the range grows from is marked with a blue bar on the left.
- `⌘`-click collects files that are not next to each other. For the keyboard, add `"space": "toggleSelectionAtCursor"` (unbound by default, since Space is Quick Look).
- **The inactive pane draws no highlight at all.** With two identical lists on screen, highlights in both leave no way to tell which one the next keystroke will act on. `Tab` brings it back exactly where it was.
- The pane footer always names the target — a filename, or "N selected" — so there is something to check before pressing `⌃C`.
- `..` is a way to move, not a file: it is never part of a selection, and `⌃C` on it does nothing.
- Leaving a folder puts the cursor on the folder you just left.

## Configuration

`~/.config/duo/config.json` is written on first launch, with the **whole default keymap spelled out**, so everything that can be rebound is visible by opening the file. Press **⇧⌘,** to reload it without quitting.

### Key bindings

```json
{
  "keys": {
    "f3": "edit",
    "f5": "copyToOtherPane",
    "tab": "none"
  }
}
```

- Entries overlay the defaults; there is no need to list everything.
- `"none"` **removes** a default binding.
- Key names: `f1`–`f20`, `tab`, `enter`, `escape`, `space`, `backspace`, `delete`, `up`/`down`/`left`/`right`, `home`/`end`, `pageup`/`pagedown`, a single character (`a`), `period`/`comma`/`slash`/`minus`/`equal`/`backslash`.
- Modifiers: `cmd`, `shift`, `alt` (= `option`), `ctrl`, joined with `+` (`cmd+shift+n`).
- A typo disables that one entry and raises a warning. The app always starts.

Actions: `cursorUp` `cursorDown` `cursorPageUp` `cursorPageDown` `cursorTop` `cursorBottom` `cursorUpExtend` `cursorDownExtend` `cursorPageUpExtend` `cursorPageDownExtend` `cursorTopExtend` `cursorBottomExtend` `openItem` `goParent` `switchPane` `goToPath` `findInFolder` `selectAll` `collapseSelection` `toggleSelectionAtCursor` `copyToOtherPane` `moveToOtherPane` `rename` `newFolder` `trash` `duplicate` `compress` `copyToClipboard` `pasteFromClipboard` `edit` `view` `openInFinder` `openTerminal` `quickLook` `getInfo` `compare` `refresh` `toggleHidden` `syncPanes` `reloadConfig` `zoomIn` `zoomOut` `zoomReset` `goFavorite1`–`goFavorite5` `addFavorite`

**Help → Show Key Bindings** lists the keymap actually in effect.

### External tools

```json
{
  "editor":   { "command": "open", "args": ["-a", "Sublime Text", "{files}"] },
  "viewer":   { "command": "open", "args": ["{file}"] },
  "terminal": { "command": "open", "args": ["-b", "com.googlecode.iterm2", "{dir}"] },
  "comparer": { "command": "open", "args": ["-a", "ysDiff", "{file}", "{otherFile}"] }
}
```

- A `command` without a `/` is looked up on `PATH` (`code`, `nvim`, `subl`); an absolute path is used as given.
- Substitutions: `{file}` the row under the cursor · `{files}` every selected path, expanded into separate arguments · `{name}` filename · `{dir}` this pane's folder · `{otherDir}` the other pane's folder · `{otherFile}` the other pane's focused row.
- iTerm2 ships as `iTerm.app` while calling itself iTerm2, so `-a iTerm2` does not resolve — the default addresses it by bundle id.

Swapping tools:

```json
{ "terminal": { "command": "open", "args": ["-a", "Ghostty", "{dir}"] } }
{ "editor":   { "command": "/opt/homebrew/bin/code", "args": ["-g", "{file}"] } }
{ "comparer": { "command": "open", "args": ["-a", "Kaleidoscope", "{file}", "{otherFile}"] } }
{ "comparer": { "command": "/usr/bin/opendiff", "args": ["{file}", "{otherFile}"] } }
```

A terminal editor needs a terminal wrapped around it:

```json
{ "editor": { "command": "open", "args": ["-a", "Ghostty", "--args", "-e", "nvim", "{file}"] } }
```

### Everything else

| Key | Default | Meaning |
|---|---|---|
| `leftPath` / `rightPath` | `~` / `~/Downloads` | Starting folders when there is no session. A missing path falls back to home |
| `restoreLastDirectories` | `true` | Reopen the folders you quit on |
| `showHidden` | `false` | Show hidden files |
| `directoriesFirst` | `true` | Group folders above files |
| `confirmTrash` | `true` | Ask before moving to the Trash |
| `typeToSelect` | `true` | Letters jump to a name. `false` frees bare letters for commands |
| `showFavoritesBar` | `true` | Show the favorites strip. `⌃1`–`⌃5` work either way |

## Path entry

Put the cursor on `..` and press **Rename (`⌃R`)**: the current folder's full path appears in the field, and typing a different one **navigates** there. It reads oddly written down, but it is the fastest path entry on a file manager — the one row with no name to change offers the folder's own name instead. Total Commander does the same. `⇧⌘G` (Finder's key) and `⌘L` open it from anywhere.

- `~` works. A path not starting with `/` is **relative to the current folder** (`child`, `../sibling`, `..`).
- Shapes copied out of a terminal or a log are accepted: surrounding whitespace and quotes, a trailing `/`, `file://`, percent-encoding, `\ `-escaped spaces.
- **A file path is not an error**: the pane opens its folder with the file focused.
- A path that does not exist is reported, and **nothing is created**. New folders are `⌃N`'s job.

## Session

On quit, both panes' folders, which pane was active, the text size and **each pane's sort order** go to `~/.config/duo/session.json`, and the next launch starts there.

A separate file from `config.json` on purpose: the config is hand-written, and rewriting it on every quit would reorder the keys and reformat the file around something the user never typed. `leftPath`/`rightPath` stay meaningful as "where a fresh install starts".

- If a saved folder is gone (an ejected disk), **only that pane** falls back to `leftPath`/`rightPath`.
- `"restoreLastDirectories": false` starts from the configured paths every time. **Text size and sort order are remembered regardless** — that setting is about which folders to open, not about forgetting view options.
- **Sort is per pane**, so "left by date, right by name" comes back as it was. Column headers, the right-click menu and the View menu all save it.
- `directoriesFirst` lives in `config.json`, not the session: a stale copy in the session file must not quietly override the file you edited. The session remembers which column and which direction, nothing more.

## Folder permissions

Desktop, Documents, Downloads and removable volumes are granted per app, and **macOS identifies an app by its code signature**. An ad-hoc signature (`codesign -s -`) is the hash of the binary, which changes on every build — so every rebuild looks like a brand new app and every folder is asked about again.

`Scripts/bundle.sh` signs with the first certificate it finds in your keychain (Apple Development, Developer ID, or Mac Developer). The app's identity becomes "this bundle id, signed by this certificate", which survives rebuilds, so **you are asked once**.

The identity printed at the end of the build tells you which you got. A `cdhash` means the next build will ask again; `certificate leaf` means it will not:

```
==> Identity
    identifier "dev.yuseshin.duocommander" and anchor apple generic
    and certificate leaf[subject.CN] = "Apple Development: ..."
```

- Pick a certificate with `DUO_SIGN_IDENTITY="Developer ID Application: ..." ./Scripts/bundle.sh`, or pass `-` to force ad-hoc.
- With no certificate it falls back to ad-hoc and warns. One Apple Development certificate from Xcode's account pane is enough; Keychain Access → Certificate Assistant can also make one.
- After changing how it is signed, clear the grants recorded under the old identity once: `tccutil reset All dev.yuseshin.duocommander`
- To stop the per-folder prompts entirely, add the app to **System Settings → Privacy & Security → Full Disk Access**. A file manager is a tool for looking at the whole disk, so that is the honest permission. A fixed signature makes that registration survive rebuilds too.
- `build/` is wiped on every build. Copy the app to `/Applications` and work from there; grants follow the signature, not the location.

The prompt wording comes from the `NS...UsageDescription` keys in `Resources/Info.plist`. They do not reduce how often macOS asks, but a window demanding Desktop access with no reason given is one people just deny.

## Safety

It is a tool that deletes and moves files, so one bug is data loss. Therefore:

- **There is no permanent-delete API.** Deletion is always `FileManager.trashItem`, recoverable from Finder's Trash.
- **Overwriting moves the existing file to the Trash first.** Nothing is unlinked in place.
- Copying or moving a folder into itself or its own subfolder is refused, after resolving symlinks.
- Name validation rejects `..`, `/` and empty strings.
- A partial failure does not abort the rest: every item lands in succeeded / skipped / failed and the result is reported.
- Large copies run off the main thread, so the window never freezes.

These rules are pinned by the tests in `Tests/DuoCoreTests`.

## Layout

```
Sources/DuoCore/           pure logic, no UI — this is what the tests cover
  FileItem.swift             one row's data
  DirectoryLister.swift      reading a directory
  Sorting.swift              sort rules
  FileOperations.swift       copy/move/trash/rename/duplicate + safety checks
  FileSearch.swift           recursive name search + glob matching
  Action.swift               the action names (the config file's vocabulary)
  KeyChord.swift             parsing "cmd+shift+n"
  KeyEventDecoder.swift      key event → candidate chords (IME-proof)
  Keymap.swift               default keymap + user overrides
  ExternalCommand.swift      launching tools + variable substitution
  Configuration.swift        reading and writing the config file
  Session.swift              what to restore on the next launch
  Favorites.swift            favorite slots + their file
  PathResolver.swift         interpreting a typed path
  DropResolver.swift         is a drop a copy or a move (Finder's rules)
  TextScale.swift            text size steps

Sources/DuoCommander/      the SwiftUI / AppKit app
  AppState.swift             action dispatch — the single entry point
  PaneModel.swift            one pane's observable state
  KeyRouter.swift            NSEvent → KeyChord → action
  PaneListView.swift         the file list, drawn (AppKit) + all its mouse input
  PaneContextMenu.swift      right-click menus (Open With, Share, Sort By)
  QuickLook.swift            the preview panel
  Clipboard.swift            the file clipboard (⌘C / ⌘V)
  Scaled.swift               text size → fonts and lengths
  RenderCheck.swift          is the cursor really drawn (reads pixels)
  LayoutCheck.swift          status bar, zoom, menus, session (reads pixels)
  PerfCheck.swift            ms per keystroke, by folder size
  Views/                     panes, favorites bar, dialogs, search sheet
```

Everything goes through `AppState.perform(_ action:)`. That is what lets the keymap stay pure data, and lets the menus, the status bar and the help sheet all read the same keymap instead of keeping their own copies.

### Why the file list is not SwiftUI

It started as `List` + `FileRow`, chosen because `List` is `NSTableView`-backed and so `scrollTo` actually works. Scrolling was never the problem. Each row is handed its `isCursor` and `isSelected` from the enclosing body, so **one arrow key rebuilt every row in the folder** — 1.3 seconds per keystroke in a folder of 1000 files.

`--perf-check` is the harness that found it, and the numbers it reported:

| | 1000 files, one arrow key |
|---|---|
| as it shipped at the time | 1280 ms |
| after removing environment-reading modifiers from rows | 122 ms |
| after drawing the list (`PaneListView`) | **11.6 ms** |

The second row was the regression. `duoFont` / `duoPadding` / `duoFrame`, added for `⌘+`, are each a `ViewModifier` that reads the environment, and SwiftUI allocates a dynamic-property node per modifier per view: eight per row across a thousand rows is **eight thousand** nodes rebuilt on every keystroke. So rows no longer read the environment — the pane reads it once and passes a `PaneMetrics` value down. Low-count views (status bar, favorites bar, dialogs) still use `duoFont`, where it is free and easier to read.

The third row is the structural fix. With a uniform row height, "which row is at this y" and "which rows are in this rect" are arithmetic, and arithmetic does not care how long the list is: an update costs what is **on screen**, not what is in the folder (11 ms at 3000 files too).

While that was being written, `--render-check` caught two bugs in the new code: a document view that **starts at zero width** and so drew nothing (autoresizing is proportional, and zero scaled stays zero), and a scroll computed against a **zero-height viewport** before the first layout, which pushed the cursor off the top.

## Not here yet

Comparing files is a separate app that `⌃=` hands off to. The right-click menu has no **Finder extension items** (Dropbox and friends), no **Tags**, no **Quick Actions** and no **Services** — the first two live only inside Finder, and the Services menu needs an `NSServicesMenuRequestor` implementation. Also missing: browsing inside archives, FTP/remote, tabs, batch rename, folder compare/sync, folder size calculation.
