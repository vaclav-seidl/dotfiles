# Neovim Configuration Specification

## 1. General
- **1.1** Use vanilla Neovim, without third-party distributions.
- **1.2** Use `lazy.nvim` for plugin management.
- **1.3** Prefer native Neovim functionality over plugins.
- **1.4** Pin plugin versions and update them only explicitly.
- **1.5** Minimize dependencies. When a plugin is needed, prefer a `snacks.nvim` module over a separate plugin; `snacks.nvim` is the default library for pickers, prompts, notifications, the explorer, the terminal and other UI.
- **1.6** Start up in under 60 ms, measured with `nvim --startuptime`.
- **1.7** Memory usage is secondary to features and startup time.
- **1.8** Use a single configuration on Linux and Windows, with no hard-coded paths.
- **1.9** Install language tools (servers, debug adapters, formatters) from within Neovim, the same way on both platforms, from a list declared in the config.
- **1.10** Run `:checkhealth` after initial setup and when troubleshooting configuration or plugin issues. Review its warnings and errors to diagnose missing dependencies, unavailable tools, and configuration problems. Use `:checkhealth <name>` to rerun an individual check when available. `:checkhealth user.modes` checks the project at the working directory and every project mode's declared tooling (build tools, Mason packages, language servers, parsers, debug adapters), with the command that fixes each warning.
- **1.11** Keep the code layout clear:
    - `lua/plugins/` holds only `lazy.nvim` plugin specs. Plugins a project mode needs are declared in the mode and collected by `lua/plugins/modes.lua`.
    - `lua/config/` holds only the `lazy.nvim` bootstrap (`lazy.lua`).
    - `lua/user/` holds this configuration's own modules (project mode, build and run, project targets, tasks, tests, statusline segments, diagnostics). They are plain Lua modules, not plugins.
    - `lua/user/modes/` holds one file per project mode (9.16), with a guide to adding one (`README.md`) and the health check (`health.lua`).
    - Use neutral names; no personal names in paths.
- **1.12** Keep per-project state (selected configurations and targets) in Neovim's data and state directories (`stdpath("data")`, `stdpath("state")`), never in the project. Project files that hold personal settings, such as `CMakeUserPresets.json`, are ignored by the global Git ignore file tracked in these dotfiles (`git/.config/git/ignore`).

## 2. Editor
- **2.1** Use `which-key.nvim` to show available shortcuts. Prefer leader keys and group related shortcuts under a common prefix. Keep which-key descriptions and groups in sync when shortcuts are added, changed, or removed. Leader groups:
    - `<leader>a` AI
    - `<leader>c` Build and run, with `<leader>cp` Project for per-project setup
    - `<leader>d` Debug
    - `<leader>f` Find
    - `<leader>g` Git
    - `<leader>t` Tools
    - `<leader>u` Toggle
    - `<leader>T` Test
    - `<leader>w` Windows

  Under Build and Run, use descriptions for the configuration and target pickers that apply across supported build systems.

  Each leader group shows its own Nerd Font icon and color, and every icon is separated from its label by a space. Icons come from `mini.icons`; the terminal needs a Nerd Font (on Windows Terminal, a fallback font such as `Symbols Nerd Font Mono` is enough).
- **2.2** `<leader>ff` opens a project-wide file search. Show the filename first and preserve its nearest parent directories when an overlong path is shortened. In Snacks, `F4` toggles the preview to give results more room.
- **2.3** `<leader>fg` opens a project-wide text search.
- **2.4** `<leader>fb` opens a list of open buffers.
- **2.5** `<leader>tf` toggles the Snacks file explorer in a left sidebar, rooted at the project. Browse the project, expand and collapse directories, and open files in the main editor. Do not replace netrw. List the shortcut under Tools (`<leader>t`).
- **2.6** Long lines wrap visually at word boundaries, and wrapped lines keep the indentation of their first line.
- **2.7** Open files reload automatically within a second of being changed outside Neovim, unless they have unsaved changes.
- **2.8** Use `mini.pairs` to insert matching closing characters when typing an opening quote, bracket, or parenthesis, and place the cursor between the pair. In Markdown, typing `**` also inserts a closing `**`, so `**|**` shows the cursor (`|`) ready for bold text.
- **2.9** Highlight `TODO`, `FIXME`, and `NOTE` in source-code comments. Give each marker a distinct highlight that follows the editor's color scheme.
- **2.10** Render Markdown documentation in Neovim, including headings, lists, links, tables, and fenced code blocks. Keep the Markdown source editable and use the editor's color scheme for the rendered view.
- **2.11** Render Markdown in language-server hover documentation, including formatted signatures and syntax-highlighted code examples when the server provides them.
- **2.12** `<leader>tu` opens the Snacks undo picker under Tools in which-key. Browse edit branches, preview their changes, and select an undo state to restore it. Enable persistent undo so saved files retain their undo history across sessions.
- **2.13** Support separate copies using Neovim's named registers. For example, yank a selection with `"ay` and another with `"by`, then paste them independently with `"ap` and `"bp`.

- **2.14** Group these Snacks pickers under Find (`<leader>f`) in which-key:

    | Key | Picker |
    |---|---|
    | `<leader>fr` | recent files |
    | `<leader>fp` | projects; switches the working directory to the chosen project |
    | `<leader>fu` | text usages of the word under the cursor across the project |
    | `<leader>fd` | diagnostics across the workspace |
    | `<leader>fs` | language-server symbols in the current file |
    | `<leader>fS` | language-server symbols in the workspace; from a buffer without a suitable server (explorer, chat, terminal), it uses a visible window that has one |
    | `<leader>fq` | the current quickfix list (see 9.9 for how builds use it) |
    | `<leader>fn` | notification history |
    | `<leader>fk` | keymaps |
    | `<leader>fH` | help pages |
    | `<leader>fc` | commands |
    | `<leader>f:` | command history |
    | `<leader>fj` | the jump list |
    | `<leader>fm` | marks |
    | `<leader>f"` | registers |

- **2.15** Integrate paste history through Neovim's system clipboard register (`+`) using the same configuration on Linux and Windows. Each plain yank (`y` or `yy`) updates the system clipboard when a provider is available, so the desktop clipboard manager can retain successive yanks. Preserve normal `p` behavior and explicit register operations.
    - **Linux (Wayland/Niri)**. Use the `wl-clipboard` provider (`wl-copy` and `wl-paste`) and start `clipse -listen` in the desktop session. PRIMARY and CLIPBOARD are kept equal by the `clipse-watch@primary` and `clipse-watch@sync` services (each mirrors the other when it changes), so a selection, a Ctrl+C, and a yank are all pasteable via middle-click, Ctrl+V, or `"+p`. Open Clipse with `Mod+V`, select an older entry, then paste it in Neovim with `"+p`.
    - **Windows**. Use Neovim's Windows clipboard provider (`win32yank.exe`, or `clip.exe` and Windows PowerShell). Enable Clipboard history in **Settings → System → Clipboard** or from the first `Win+V` prompt. In Insert mode, use `Win+V` to select and paste an older entry through the terminal or GUI.
    - **Verification**. Run `:checkhealth vim.provider` to check clipboard support. Yank two different lines in succession and verify that both appear in the desktop history and each can be pasted back into Neovim.
- **2.16** Fold code by syntax structure using Tree-sitter, and switch to the language server's folding ranges when the server provides them. Open files with all folds expanded, and keep the folded line's syntax highlighting. Use Neovim's standard fold commands (`za`, `zc`, `zo`, `zM`, `zR`).
- **2.17** `<leader>tt` and `Ctrl+/` toggle a terminal in a bottom split, started in the project root. The terminal keeps running while hidden, and `Ctrl+/` also closes it from inside the terminal.
- **2.18** Group Snacks toggles under Toggle (`<leader>u`). Each toggle shows its new state in a notification:

    | Key | Toggle |
    |---|---|
    | `<leader>ux` | diagnostics |
    | `<leader>uh` | inlay hints |
    | `<leader>uw` | wrap |
    | `<leader>us` | spelling |
    | `<leader>ur` | reference highlighting |
    | `<leader>ui` | indent guides |
    | `<leader>ul` | line numbers |
    | `<leader>uL` | relative line numbers |
    | `<leader>uc` | conceal |
    | `<leader>uT` | Tree-sitter highlighting |
    | `<leader>ub` | dark/light background |
    | `<leader>uD` | dim inactive code |
    | `<leader>uz` | zen mode |
    | `<leader>uZ` | zoom |
    | `<leader>ug` | Git signs in the gutter (4.2) |

  `<leader>un` dismisses all notifications.

- **2.19** Use Snacks for these editor features:
    - **Prompts and choices.** Snacks provides `vim.ui.input` and `vim.ui.select`, so every prompt and choice uses Snacks windows.
    - **Notifications.** Snacks shows notifications, up to 60% of the editor width; longer lines wrap with their indentation kept, so nothing is cut off. `<leader>fn` browses their history.
    - **Code display.** Snacks draws indent guides, highlights references to the word under the cursor (`]]` and `[[` jump between them), draws the status column, and shows images inline.
    - **Large files.** Large files open without heavy features (bigfile and quickfile).
    - **Scratch buffers.** `<leader>t.` toggles a scratch buffer and `<leader>tS` picks one.
    - **File rename.** `<leader>cR` renames the current file and lets language servers update imports.
    - **Start screen.** Opening Neovim without files shows the Snacks dashboard. It offers shortcuts to find a file, recent files, grep, projects, a new file, the config, Lazy and quit, and lists recent files in the current directory, recent projects, and the startup time.

- **2.20** Manage splits under Windows (`<leader>w`) with Neovim's window commands (Snacks layouts only arrange floating picker windows). No tabs: switch files with buffers.

    | Key | Action |
    |---|---|
    | `<leader>wv` / `<leader>wh` | split vertically (side by side) / horizontally (stacked) |
    | `<leader>wc` / `<leader>wo` | close window / close other windows |
    | `<leader>wm` | maximize window, toggle (Snacks zoom) |
    | `<leader>w=` | equalize sizes |

  In normal mode, `Ctrl+arrows` move to the neighboring window, `Ctrl+Shift+arrows` swap the window's file with that neighbor (sidebars such as explorer, chat and terminal never move), and `Ctrl+Tab` / `Ctrl+Shift+Tab` cycle through the open windows (splits and sidebars, not floating windows). Kitty passes `Ctrl+Tab` and `Ctrl+Shift+arrows` through instead of using them for its own tabs and scrolling.

- **2.21** `<leader>fR` searches and replaces text across the project with `grug-far.nvim`, rooted at the project. It starts with the word under the cursor, or the selection in visual mode. Every match shows as a change before anything is written; apply all of them or only some. `q` closes it.
- **2.22** `<leader>to` toggles a symbol outline of the current file in a right sidebar, under Tools: functions, types and their members as a tree, from the language server (a Snacks symbols picker, no extra plugin). `Enter` jumps to a symbol and keeps the outline open; it stays open when the cursor leaves it. It does not follow edits; toggle it again to refresh.
- **2.23** `<leader>te` opens the `yazi` file manager in a floating window at the current file, and `<leader>tE` at the project root, under Tools (`yazi.nvim`, with the user's yazi configuration). Opening a file in yazi edits it in Neovim. It does not replace netrw or open for directories.

## 3. Language Support
- **3.1** Supported languages: C++, C#, Rust, TypeScript, Python, QML, CMake, Lua.
- **3.2** Supported frameworks: Qt, .NET, Avalonia, Angular.
- **3.3** For every language in 3.1, in a project opened at its root:
    - **3.3.1** Syntax highlighting.
    - **3.3.2** Code completion on request (`Ctrl+Space` opens the menu; nothing pops up while typing), using `blink.cmp` with language-server, path, snippet and buffer sources. Show documentation for the selected item and signature help while typing arguments. `Enter` accepts the selected item and `Ctrl+E` dismisses the menu.
    - **3.3.3** Navigate with Snacks pickers. Each one jumps directly when there is a single result. `Ctrl+O` returns to the previous location.

        | Key | Jumps to |
        |---|---|
        | `gd` | definition |
        | `gD` | declaration, where the language server supports it |
        | `gri` | implementations |
        | `grt` | type definition |
        | `grc` | callers of the function under the cursor (incoming calls) |
        | `grC` | functions it calls (outgoing calls) |

    - **3.3.4** `grr` finds all usages of a symbol in a Snacks picker.
    - **3.3.5** `K` shows documentation for the symbol under the cursor in a rounded popup of at most 100×30. Pressing `K` again or `Esc` closes it without entering it, and moving the cursor or typing also closes it. `Ctrl+W w` enters the popup to scroll. When no popup is open, `Esc` clears search highlighting.
    - **3.3.6** Rename a symbol across the project (`grn`).
    - **3.3.7** Show diagnostic messages under the affected line, wrapped to fit the editor window. Keep severity colors. Put no sign letters in the gutter, which belongs to Git (4.2); instead, the affected line's number takes the severity color, so line numbers are on by default (`<leader>ul` hides them). Do not underline the affected code.
    - **3.3.8** `<leader>cf` formats the current buffer on demand with `conform.nvim`: the formatters a mode (or the editor languages) declares for the filetype, otherwise the language server. Markdown uses `prettier`. Do not format on save.
    - **3.3.9** Show inlay hints (parameter names and inferred types) where the language server supports them. `<leader>uh` toggles them for all buffers.
    - **3.3.10** `<leader>ca` (or the built-in `gra`) applies code actions and fixes offered by the language server, such as clangd's "fix available" diagnostics.
- **3.4** Qt: C++ navigation resolves Qt headers; QML navigation resolves the project's own QML modules.
- **3.5** Angular: completion, navigation and diagnostics also work inside component templates.
- **3.6** Avalonia: `.axaml` files get XML highlighting, completion and validation.
- **3.7** Debugging, for C++, Rust and .NET executables, Python programs and TypeScript (Node and browser): breakpoints, stepping, variable inspection and call stack.
    - **3.7.1** `<leader>dc` continues a running debug session. Without one, it saves files and builds the selected target and configuration (CMake, Cargo, .NET). The debugger starts only if the build succeeds. The program prompt is pre-filled with the executable or assembly just built. CMake starts the selected executable directly, without the prompt, with its launch arguments, the profile's environment (3.8.7) and the target's working directory (3.8.8). .NET starts the built assembly directly too, with the launch profile's arguments, environment and working directory (9.4).
    - **3.7.2** Node and Python projects, and files outside a supported project, skip the build and start the debugger directly.
- **3.8** CMake projects:
    - **3.8.1** Save multiple named configurations ("profiles") per project and switch between them, as in CLion. A profile is a visible configure preset in `CMakeUserPresets.json`, plus the first build preset that points at it (for options such as parallel jobs).
    - **3.8.2** Profiles are written by hand or by an agent; Neovim provides no editor for them. A typical file has a hidden base preset with shared settings (generator, compilers, cache variables) and one configure and build preset per profile, with build directories under `build/`. Without presets, the configuration picker falls back to CMake build types.
    - **3.8.3** Build the selected profile from within Neovim. If the project has presets but none is selected yet, ask for a profile first.
    - **3.8.4** Navigation and diagnostics follow the selected profile.
    - **3.8.5** Toolchains (switching compilers and kits) are not supported yet.
    - **3.8.6** Do not draw CMake target names over the editor (cmake-tools' virtual text). The targets that contain the current file are listed in the project info instead (9.15).
    - **3.8.7** The selected profile applies to every command, not only those CMake runs with `--preset`:
        - Its `environment` (such as a toolchain's `bin` on `PATH`) applies to builds, cleans, tests, and the programs run or debugged.
        - Its `binaryDir` is the build directory, even before cmake-tools has configured the profile.
        - A profile restored without its build preset gets it back before the next build.
    - **3.8.8** A profile can give each target a working directory in its vendor data, inherited like its other fields. Run (9.3) and debug (3.7.1) start the target there; targets without one start in the project root:

        ```json
        "vendor": { "nvim": { "workingDirectories": { "app": "${sourceDir}/bin/app" } } }
        ```

## 4. Git
- **4.1** Group Git shortcuts under Git (`<leader>g`):

    | Key | Action |
    |---|---|
    | `<leader>gg` | Snacks lazygit |
    | `<leader>gs` | status picker |
    | `<leader>gl` | log picker |
    | `<leader>gf` | the current file's history |
    | `<leader>gb` | blame for the current line |
    | `<leader>gB` | open the file or selection on GitHub |
    | `<leader>gd` | changed hunks |
    | `<leader>gS` | stashes |
    | `<leader>gr` | switch branch |
    | `<leader>gi` | GitHub issues; needs `gh` logged in |
    | `<leader>gp` | GitHub pull requests; needs `gh` logged in |
- **4.2** Show Git changes in the gutter with `gitsigns.nvim`, in the color scheme's colors: added lines green, changed blue, deleted red. `<leader>ug` toggles the signs (2.18). In a file under Git:

    | Key | Action |
    |---|---|
    | `]h` / `[h` | next / previous hunk |
    | `<leader>ga` | stage the hunk under the cursor, or unstage it if staged; in visual mode, the selected lines |
    | `<leader>gx` | revert the hunk to the last staged version; in visual mode, the selected lines |
    | `<leader>gh` | preview the hunk's change inline |

## 5. Review
- **5.1** Review changes against the last commit in lazygit (`<leader>gg`), where hunks and lines can also be staged. `<leader>gd` jumps to individual changed hunks.
- **5.2** Review an agent's changes side by side with `codediff.nvim` and comment on lines with `review.nvim` (`lua/plugins/review.lua`), listed under Tools:

    | Key | Action |
    |---|---|
    | `<leader>tr` | review uncommitted changes against the last commit |
    | `<leader>tR` | pick commits to review |

    The file list is a 50-column directory tree (single-child folders joined into one row) with file icons from `mini.icons` and added/removed line counts per file, untracked files included. Its section headers read `Changes (3 +5 -1)`, without a "·".

    In the review, `i` adds a comment on the line, `?` lists the other keys. `Esc` or `q` closes the review from any pane and puts the comments into the prompt of the current Agentic chat (section 6), in the editor tab, without submitting them; with no comments it only closes. Comment popups, the help and the commit picker also close with `Esc`. The clipboard is left alone, and the export preview (`C`) is disabled because it closes only with `q`.

    Build codediff's diff library from source (`./build.sh`) instead of downloading a prebuilt one, and never download its file watcher binary (`CODEDIFF_WATCHER_NO_AUTO_INSTALL`); the review polls for changes instead.

## 6. LLM
- **6.1** Supported agents: OpenCode, Claude and Codex, all running locally without an API key.
- **6.2** `<leader>aa` toggles a chat window on the right.
- **6.3** Group chat shortcuts under AI (`<leader>a`). `<leader>ap` opens a picker to switch agents.
- **6.4** `<leader>am` switches the model of the current chat.
- **6.5** `<leader>ae` switches the thought (reasoning effort) level. `<leader>ao` opens the options modal with all configurable settings of the current chat.
- **6.6** Render Markdown in the chat output. Refresh the Markdown preview when the chat window is resized.
- **6.7** The chat window follows the editor's color scheme.
- **6.8** In the prompt, `Enter` sends the message (insert and normal mode) and `Shift+Enter` inserts a new line.
- **6.9** Context and session shortcuts:

    | Key | Action |
    |---|---|
    | `<leader>ai` | paste an image |
    | `<leader>an` | new session |
    | `<leader>aS` | pick a session |
    | `<leader>ar` | restore the last session |
    | `<leader>ak` | stop generating |
    | `<leader>am` | switch the model (6.4) |
    | `<leader>ao` | open the options modal (6.5) |
    | `<leader>ap` | switch agents (6.3) |
    | `<leader>ae` | set the thought level (6.5) |
    | `<leader>aq` | show AI usage limits (7.3) |

## 7. Status Bar
- **7.1** Use `lualine.nvim` for a colorful but unobtrusive statusline. Use the editor's color scheme and disable animations.
- **7.2** Show the current git branch.
- **7.3** Show how much of each LLM agent's 5-hour usage limit has been used (e.g. `Codex 5h 0%  Claude 5h 14%`). `<leader>aq` or clicking the segment shows a Snacks notification with every window (5-hour and 7-day), reset times, pace and reset credits; it is a warning from 75% used and an error from 90%. Like the project info (9.15), it stays until dismissed: the same key or click closes it. Where this information is not available (e.g. on Windows), the segment is hidden without errors.
- **7.4** The rightmost section shows the project mode badge (9.16), such as `C++/CMake` or `TS/pnpm`, instead of the scroll position and cursor location, which are not shown. Clicking it opens the mode picker (`<leader>cpm`). It is hidden when no mode applies.

  Left of the badge, styled like the Git branch on the left side, the selected configuration and the project or target are shown as separate sections, such as `Release │ server` or `dev │ app/cli`, without a joining character. Update them when a selection or the mode changes. Omit any part that is not selected, and hide them when Neovim is not at a supported project root. Do not load build plugins at startup to compute it. `<leader>cpi` or clicking the segment shows a Snacks notification with the project details (9.15).
- **7.5** While a build, test or task runs, show a spinner and its progress in a third section after the target. Show the first of these that is available:
    - Ninja-style steps with a percentage, such as `412/1380 29%`.
    - A percentage, from Make's `[ 30%]` or the terminal progress sequence (OSC 9;4) that `dotnet` sends.
    - The latest output line, truncated, with terminal control sequences removed (colours, cursor moves, titles; Windows' pseudo-console adds cursor moves to every program's output).
    - The operation name.

  Without a build, the section lists the running programs (9.3) with their CPU and private memory (9.18), such as `▶ server.exe 2% 180 MB, app.exe 14% 420 MB`.

  Escape `%` so the statusline never fails to render.

## 8. Tools
- **8.1** Plugins: `snacks.nvim`, `which-key.nvim`, `lualine.nvim`, `mason.nvim`, `mason-tool-installer.nvim`, `nvim-lspconfig`, `conform.nvim`, `nvim-treesitter`, `nvim-dap`, `nvim-dap-view`, `roslyn.nvim`, `cmake-tools.nvim`, `overseer.nvim`, `blink.cmp`, `agentic.nvim`, `markview.nvim`, `mini.icons`, `mini.pairs`, `todo-comments.nvim`, `grug-far.nvim`, `gitsigns.nvim`, `yazi.nvim`.
- **8.2** C++: `clangd`, `codelldb`.
- **8.3** QML: `qmlls`.
- **8.4** CMake: `neocmakelsp`. Its global settings live in `~/.config/neocmakelsp/config.toml`, tracked in these dotfiles; a project's `.neocmake.toml` overrides them. Raise `line_max_words` to effectively disable the line-length lint (C0301).
- **8.5** C#: Roslyn, `netcoredbg`.
- **8.6** Avalonia: `lemminx`.
- **8.7** Rust: `rust-analyzer`, `codelldb`, and the Tree-sitter TOML parser for Cargo profile discovery.
- **8.8** TypeScript: `vtsls`, `eslint`, `js-debug-adapter`.
- **8.9** Angular: `angular-language-server`.
- **8.10** Lua: `lua-language-server`.
- **8.11** Python: `basedpyright` (completion, navigation, types, inlay hints) with the project's interpreter, `ruff` (diagnostics, formatting, fixes), `debugpy`, and the Tree-sitter Python parser.

## 9. Programming
- **9.1** Group build and run shortcuts under `<leader>c` in the shortcut popup. Move any existing file-navigation shortcuts under that prefix to the file-navigation group. Keep frequent actions at the top level; settings chosen once per project go in the Project submenu (`<leader>cp`):

    | Key | Action |
    |---|---|
    | `<leader>cpr` | project root (9.16) |
    | `<leader>cpm` | project mode (9.16) |
    | `<leader>cpc` | build configuration (9.5) |
    | `<leader>cpt` | project or target (9.6) |
    | `<leader>cpi` | project info (9.15) |
- **9.2** `<leader>cb` builds the current project. When a target or project and configuration can be selected, use both selections for the build.
- **9.3** `<leader>cc` builds the current project, then runs the selected executable if the build succeeds. A program runs as an `overseer.nvim` task in the shared output panel (9.9), which opens as soon as it starts with the cursor in its output window, in normal mode: `q` or `Esc` dismisses it at once, and `i` types input. Each program has its own run slot, separate from the build slot: a running program never blocks a build, a server keeps running while a client starts, and running the same program again stops and replaces it. While programs run, the statusline progress section lists them (7.5). `<leader>ck` always opens a Snacks picker of everything running in the project (the build, test or task, and each program) and stops the one chosen. When it ends, a notification reports success or the exit code; its output is not parsed into the quickfix list.
- **9.4** `<leader>cr` runs the previously built executable for the selected target and configuration. For .NET it starts what `dotnet run` would, without the `dotnet run` launcher: MSBuild's `RunCommand`, `RunArguments` and `RunWorkingDirectory` (the first target framework of a multi-targeted project), plus the project's launch profile from `Properties/launchSettings.json` as `dotnet run` picks it (the first profile with `commandName` `Project`): its `environmentVariables`, `applicationUrl` as `ASPNETCORE_URLS` unless set, `commandLineArgs` and `workingDirectory`.
- **9.5** `<leader>cpc` opens a configuration picker for the active build system. List CMake profiles (3.8), C# configurations from the solution (`.sln` or `.slnx`) or standalone `.csproj`, and Cargo profiles (`dev`, `release`, and any custom profiles defined at the workspace root). The selected configuration applies to build, run, navigation, and diagnostics. Honor solution-to-project configuration mappings for C#.
- **9.6** `<leader>cpt` opens a picker for what to build. List CMake targets, C# projects in the solution, or Cargo targets identified by workspace package and target name. A standalone C# project is selected automatically. Use the selection with the active configuration for subsequent builds and runs. Libraries can be built, and run commands require an executable target or project.
- **9.7** Run commands from the project root; a CMake program starts in its target's working directory when the profile sets one (3.8.8). Builds, cleans, tests and tasks run as `overseer.nvim` tasks in the background, one at a time per project, and report the result in a notification. Cargo builds show readable output; a quick second pass with `--message-format=json` afterwards finds the built executables.
- **9.8** Use `snacks.nvim` picker windows for `<leader>cpc` and `<leader>cpt` across supported build systems. Show the active selection when opening either picker.
- **9.9** Build output and errors work the same way for every supported build system:
    - **On failure.** The output panel opens only when a build fails. If the output contains error locations in project files, the quickfix list opens instead.
    - **Quickfix.** Each project keeps one quickfix list that every run reuses. A run with errors replaces it and makes it current. A clean run empties it without adding a list or switching away from another list, such as grep results. Error locations are parsed with the active mode's patterns, then generic `file:line:col` and `file:line` ones.
    - **Output shortcuts.** `<leader>co` opens the latest output for the project, including output from successful builds. `<leader>ce` searches and jumps to the last build's errors and warnings with Snacks; when there are none, it opens the output instead. `]q` and `[q` move through quickfix entries. `<leader>cl` opens the panel focused on the most recently started program.
    - **Output panel.** The panel docks at the bottom: the task list on the left, the output on the right. `q`, `Esc` (normal mode) or `:q` in either window closes the whole panel. Under each running program, the task list adds a dimmed line with its CPU, private memory and a CPU sparkline (9.18).
- **9.10** `<leader>cx` cleans generated build artifacts through a handler for the active build system. Use the selected configuration and project or package where the build system supports that scope. CMake cleans the active build directory and configuration, Cargo cleans the active profile and selected package, .NET uses `dotnet clean`, and Node runs the project's `clean` script through its package manager when defined. Show the result in the shared build output and report when no clean handler is available.
- **9.11** Save all modified file-backed buffers before building, running, testing, or starting a debugger. If a file cannot be saved, report the failure and stop the action. Leave unnamed and scratch buffers open.
- **9.12** Group test shortcuts under Test (`<leader>T`) in which-key. `<leader>Ta` runs all tests, `<leader>Tn` runs the test nearest the cursor (or its enclosing class, module, or suite), and `<leader>Tl` reruns the last test request. Use a test handler for each build system: CMake builds and then runs CTest with the active configuration, Cargo runs `cargo test` with the selected package and profile, .NET runs `dotnet test` for the project that owns the current file, and Node runs the `test` script through its package manager. Show the output in the shared build output and add failure locations to the quickfix list.
- **9.13** `<leader>cs` opens one task picker for the project:
    - **Project scripts.** The picker lists runnable files at the top level of the project's `scripts/` folder (subfolders are ignored), filtered for the current platform:

        | Script | Linux | Windows |
        |---|---|---|
        | `.sh` | `bash` | not listed |
        | `.py` | `python3` | `python` |
        | `.ps1` | `pwsh`, when installed | `pwsh`, or Windows PowerShell |
        | `.cmd` / `.bat` | not listed | `cmd /c` |
        | executable without extension | run directly | not listed |

    - **Detected tasks.** The picker also lists the tasks `overseer.nvim` detects: npm scripts, Makefile and justfile targets, VS Code `tasks.json`, Cargo commands, and others.
    - **Arguments.** A script asks for arguments in a Snacks prompt, pre-filled with the last ones used for it in this session. Quoted groups stay one argument; an empty answer runs without arguments; `Esc` cancels.
    - **Output.** A task runs like a build (9.7, 9.9, 7.5), except that the output panel opens as soon as it starts with the cursor in its output window, in normal mode: `q` or `Esc` dismisses it, and `i` types input into a running task.
- **9.14** `<leader>c.` reruns the last build, test, script, task or program run for the project: the exact same command with the same arguments, including the follow-up step of build-and-run; the run that follows a build does not replace the build as what is rerun. Script arguments and the rerun history are kept in memory only and reset when Neovim restarts.

- **9.15** `<leader>cpi` toggles the project info in a Snacks notification that stays until dismissed (`<leader>cpi` again, or `<leader>un` to dismiss all notifications):
    - The mode badge and project root, and whether the mode was detected or selected with `<leader>cpm`.
    - The selected configuration and target.
    - Mode-specific details, one section per project mode (9.16). For CMake:
        - The selected profile as resolved through `inherits`: its name and parents, generator, toolchain file, cache variables, environment, and the build preset's jobs, targets and configuration. Only fields the presets set are listed.
        - The build directory, and the compiler CMake found there (path, ID and version), once configured.
        - The selected executable, and the targets that contain the current file.
    - The latest build, test or task, with its status and the number of error locations.

- **9.16** A project mode names the build system that every build, run, test, clean and picker action dispatches on, much like an Emacs major mode, but per project. Each mode is self-contained in one file in `lua/user/modes/`: detection, the build, run, debug, clean, picker, test, status and info handlers, and its languages' tooling (language servers and their settings, Mason packages and registries, Tree-sitter parsers and filetypes, debug adapters and configurations, quickfix error patterns, and plugins). A mode's run and debug handlers start the program itself, not a launcher such as `dotnet run`, `cargo run` or `npm start`: the mode resolves what the launcher would start (program, arguments, environment, working directory) and passes it as one launch spec, so stopping, the process monitor (9.18) and exit codes apply to the program. Everything else is an interface that knows no mode: the keys, tasks and runs, statusline and project info, and the collectors for language servers, debug adapters, plugins and health. Adding a mode means adding its file and listing it in the detection order (see `lua/user/modes/README.md`). Declared language servers are enabled for their filetypes in every project, not only in their mode's; tools that two modes need are declared in both. Lua and Markdown, the editor's own languages, are not project modes and are declared in `lua/plugins/lspconfig.lua`.
    - **Modes**, in detection priority:

        | Mode | Detected by | Language | Tool in the badge |
        |---|---|---|---|
        | CMake | `CMakeLists.txt` | C++, or C when `project()` names C without CXX | CMake |
        | Cargo | `Cargo.toml` | Rust | Cargo |
        | .NET | `.sln`, `.slnx`, `.csproj` or `.fsproj` | C#, or F# for F#-only projects | .NET |
        | Python | `pyproject.toml`, `setup.py`, `setup.cfg`, `requirements.txt` or `Pipfile` | Python | uv (`uv.lock`), Poetry (`poetry.lock` or `[tool.poetry]`), PDM (`pdm.lock`), otherwise pip |
        | Node | `package.json` | TS with `tsconfig.json`, otherwise JS | the package manager |

    - **Detection.** Markers are checked at the project root (the working directory). When several match, the first in the table is active.
    - **Project root.** The working directory is the project root.
        - Opening a file follows it into its project: the root becomes the outermost folder with mode markers inside the file's Git repository (a Cargo workspace, the top `CMakeLists.txt`), or the nearest one without Git. A notification names the new root and its badge.
        - Files that belong to the working directory's project leave it alone. A working directory that is not a project (no markers and no `.git`, such as home) is always left.
        - Folders inside dependencies and tool caches are never adopted: any path with a hidden folder, `node_modules` or `target`, Neovim's data and cache directories, and `$VIMRUNTIME`. Jumping to a definition in the Rust standard library or a plugin therefore keeps the project.
        - `<leader>cpr` lists the project folders above the current file, up to its Git root (listed even without markers), marking the active and the detected one. Choosing one changes the working directory like `<leader>fp`. A choice other than the detected root is remembered per project in `stdpath("state")` and used for files under it; choosing the detected root forgets it.
    - **Selection.** `<leader>cpm` picks among the modes detected at the root, or Auto to return to detection. The choice persists per project in `stdpath("state")` (1.12), and is ignored if its markers disappear.
    - **Language and tool** are detected, not selected; they label the badge (`<language>/<tool>`).
    - **Node package manager.** The `packageManager` field in `package.json` wins, then the lockfile (`bun.lock`/`bun.lockb`, `pnpm-lock.yaml`, `yarn.lock`, `package-lock.json`), then npm. Every Node command runs scripts through it (`<pm> run <script>`), passing script arguments after `--` for npm only.

- **9.17** Python projects (mode in 9.16):
    - **Environment.** The project's `.venv` (`Scripts` on Windows), or the environment Poetry keeps elsewhere, is the interpreter for running, testing, debugging and `basedpyright`.
    - **`<leader>cb`** has no build to do and syncs the environment instead: `uv sync`, `poetry install`, `pdm install`, or for pip, `python -m venv .venv` if missing, then `pip install -r requirements.txt` (or `-e .`).
    - **`<leader>cpt`** lists the `[project.scripts]` and `[tool.poetry.scripts]` entry points, `main.py`, packages with a `__main__.py` (at the root or under `src/`), and the current file. Without a selection, the only entry point or main module is used, otherwise the current file.
    - **`<leader>cr`** runs the target through the tool (`uv run hello`, `uv run python -m pkg`, `uv run python file.py`); pip uses the `.venv` executables directly. **`<leader>cc`** runs without syncing first.
    - **`<leader>dc`** starts `debugpy` with the project's interpreter without building: a file as the program, a package as a module, and an entry point by calling its function.
    - **Tests** run `python -m pytest` in the environment; `<leader>Tn` runs `file.py::Class::test` found with Tree-sitter.
    - **`<leader>cx`** removes `__pycache__`, `.pytest_cache`, `.ruff_cache`, `.mypy_cache`, and `build`, `dist` and `*.egg-info` at the root, never `.venv`, listing what it removed.
    - **Project info** adds the tool and its version, the environment and its Python version, and the entry points. There is no configuration picker yet (10.0).

- **9.18** The process monitor watches every program started with Run, in every mode (shown in 7.5 and 9.9):
    - **Sampling.** Once a second, only while a program is running. Only the started process is measured, not processes it starts.
    - **CPU** is the share of the whole machine, as in Task Manager: one full core on a 32-core machine is 3%.
    - **Memory** is private memory: what the program allocated for itself, in RAM or swapped out, without shared libraries. On Windows, the private commit (private bytes); on Linux, private and swapped pages from `/proc/<pid>/smaps_rollup`.
    - **Sparkline.** The last 20 CPU samples as block characters (`▁▂▃▄▅▆▇█`), scaled to at least 10% so an idle program stays flat.
    - **Platforms.** Windows reads the process through the Win32 API (LuaJIT FFI) and Linux reads `/proc`, so sampling starts no helper processes. Other systems show no numbers.
    - **Exit.** On Windows, a program that crashes (an unhandled exception or fail-fast) can leave its pseudo-console open, so Neovim never reports the exit and the run would stay RUNNING. When the process has ended and the run still shows RUNNING 1.5 seconds later, the monitor finishes it with the process's real exit code. The notification shows crash codes in hex, as Windows tools do (`0xE0434352` for an unhandled .NET exception).
    - **Code.** Monitoring lives in `lua/user/process-monitor.lua` and the sparkline in `lua/user/sparkline.lua`; neither knows about the other's callers.

## 10. Planned
Not implemented yet, in suggested order:
- **10.0** Python: choose the interpreter or virtual environment with `<leader>cpc` (today the project's `.venv`, or Poetry's environment, is used).
- **10.4** A test explorer with per-test results and running or debugging a single test from the gutter (`neotest`).
- **10.5** Saved run configurations per target: arguments, and for modes other than CMake (which has 3.8.7 and 3.8.8), environment and working directory.
- **10.6** Debugger polish: conditional breakpoints and logpoints, breakpoints kept across restarts, inline variable values.
- **10.8** CMake toolchains (3.8.5).
- **10.9** `<leader>ch` goes to the related file: it jumps directly with one partner and opens a Snacks picker with several. Each mode (9.16) supplies its own rule:
    - C++: header ↔ source, through the `:LspClangdSwitchSourceHeader` command nvim-lspconfig already defines.
    - Avalonia: `View.axaml` ↔ `View.axaml.cs` (code-behind).
    - Angular: `x.component.ts` ↔ `.html` ↔ `.scss`/`.css` ↔ `.spec.ts`.
    - Where a mode has no rule (Rust, Python, plain C#), the key reports that nothing is related.
- **10.13** Code text objects: select and jump by function, class and argument (`mini.ai` with Tree-sitter text objects).
