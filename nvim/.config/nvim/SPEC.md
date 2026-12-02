# Neovim Configuration Specification

## 1. General
- **1.1** Use vanilla Neovim, without third-party distributions.
- **1.2** Use `lazy.nvim` for plugin management.
- **1.3** Prefer native Neovim functionality over plugins.
- **1.4** Pin plugin versions and update them only explicitly.
- **1.5** Minimize dependencies.
- **1.6** Start up in under 60 ms, measured with `nvim --startuptime`.
- **1.7** Memory usage is secondary to features and startup time.
- **1.8** Use a single configuration on Linux and Windows, with no hard-coded paths.
- **1.9** Install language tools (servers, debug adapters, formatters) from within Neovim, the same way on both platforms, from a list declared in the config.
- **1.10** Run `:checkhealth` after initial setup and when troubleshooting configuration or plugin issues. Review its warnings and errors to diagnose missing dependencies, unavailable tools, and configuration problems. Use `:checkhealth <name>` to rerun an individual check when available.

## 2. Editor
- **2.1** Use `which-key.nvim` to show available shortcuts. Prefer leader keys and group related shortcuts under a common prefix. Keep which-key descriptions and groups in sync when shortcuts are added, changed, or removed. Under Build and Run (`<leader>c`), use descriptions for the configuration and target pickers that apply across supported build systems.
- **2.2** `<leader>ff` opens a project-wide file search. Show the filename first and preserve its nearest parent directories when an overlong path is shortened. In Snacks, `F4` toggles the preview to give results more room.
- **2.3** `<leader>fg` opens a project-wide text search.
- **2.4** `<leader>fb` opens a list of open buffers.
- **2.5** `<leader>tf` toggles a file tree in a left sidebar. Browse the project from its root, expand and collapse directories, and open files in the main editor. List the shortcut under Tools (`<leader>t`) in the shortcut popup.
- **2.6** Long lines wrap visually at word boundaries, and wrapped lines keep the indentation of their first line.
- **2.7** Open files reload automatically within a second of being changed outside Neovim, unless they have unsaved changes.
- **2.8** Use `mini.pairs` to insert matching closing characters when typing an opening quote, bracket, or parenthesis, and place the cursor between the pair. In Markdown, typing `**` also inserts a closing `**`, so `**|**` shows the cursor (`|`) ready for bold text.
- **2.9** Highlight `TODO`, `FIXME`, and `NOTE` in source-code comments. Give each marker a distinct highlight that follows the editor's color scheme.
- **2.10** Render Markdown documentation in Neovim, including headings, lists, links, tables, and fenced code blocks. Keep the Markdown source editable and use the editor's color scheme for the rendered view.
- **2.11** Render Markdown in language-server hover documentation, including formatted signatures and syntax-highlighted code examples when the server provides them.
- **2.12** `<leader>tu` opens the Snacks undo picker under Tools in which-key. Browse edit branches, preview their changes, and select an undo state to restore it. Enable persistent undo so saved files retain their undo history across sessions.
- **2.13** Support separate copies using Neovim's named registers. For example, yank a selection with `"ay` and another with `"by`, then paste them independently with `"ap` and `"bp`.

- **2.14** Group these Snacks shortcuts under Find (`<leader>f`) in which-key:
    - `<leader>fR` resumes the last picker with its query.
    - `<leader>fu` finds text usages of the word under the cursor across the project.
    - `<leader>fd` browses diagnostics across the workspace.
    - `<leader>fs` finds language-server symbols in the current file.
    - `<leader>fq` browses the current quickfix list, including build errors.
    - `<leader>fh` browses the current file's Git history.

- **2.15** Integrate paste history through Neovim's system clipboard register (`+`) using the same configuration on Linux and Windows. Each plain yank (`y` or `yy`) updates the system clipboard when a provider is available, so the desktop clipboard manager can retain successive yanks. Preserve normal `p` behavior and explicit register operations.
    - **Linux (Wayland/Niri)**. Use the `wl-clipboard` provider (`wl-copy` and `wl-paste`) and start `clipse -listen` in the desktop session. Open Clipse with `Mod+V`, select an older entry, then paste it in Neovim with `"+p`.
    - **Windows**. Use Neovim's Windows clipboard provider (`win32yank.exe`, or `clip.exe` and Windows PowerShell). Enable Clipboard history in **Settings → System → Clipboard** or from the first `Win+V` prompt. In Insert mode, use `Win+V` to select and paste an older entry through the terminal or GUI.
    - **Verification**. Run `:checkhealth vim.provider` to check clipboard support. Yank two different lines in succession and verify that both appear in the desktop history and each can be pasted back into Neovim.
- **2.16** Fold code by syntax structure using Tree-sitter, and switch to the language server's folding ranges when the server provides them. Open files with all folds expanded, and keep the folded line's syntax highlighting. Use Neovim's standard fold commands (`za`, `zc`, `zo`, `zM`, `zR`).
- **2.17** `<leader>tt` and `Ctrl+/` toggle a terminal in a bottom split, started in the project root. The terminal keeps running while hidden, and `Ctrl+/` also closes it from inside the terminal.

## 3. Language Support
- **3.1** Supported languages: C++, C#, Rust, TypeScript, QML, CMake, Lua.
- **3.2** Supported frameworks: Qt, .NET, Avalonia, Angular.
- **3.3** For every language in 3.1, in a project opened at its root:
    - **3.3.1** Syntax highlighting.
    - **3.3.2** Code completion while typing, using `blink.cmp` with language-server, path, snippet and buffer sources. Show documentation for the selected item and signature help while typing arguments. `Enter` accepts the selected item and `Ctrl+E` dismisses the menu.
    - **3.3.3** Use `gd` for definition and `gD` for declaration where the language server supports it. Use `gri` to jump to a single implementation or open a Snacks picker when multiple implementations exist. Use `Ctrl+O` to return to the previous location.
    - **3.3.4** Find all usages of a symbol.
    - **3.3.5** Show documentation for the symbol under the cursor.
    - **3.3.6** Rename a symbol across the project.
    - **3.3.7** Show diagnostic messages under the affected line, wrapped to fit the editor window. Keep severity colors and gutter signs. Do not underline the affected code.
    - **3.3.8** Format the current buffer on demand. Do not format on save.
    - **3.3.9** Show inlay hints (parameter names and inferred types) where the language server supports them. `<leader>th` toggles them for all buffers.
- **3.4** Qt: C++ navigation resolves Qt headers; QML navigation resolves the project's own QML modules.
- **3.5** Angular: completion, navigation and diagnostics also work inside component templates.
- **3.6** Avalonia: `.axaml` files get XML highlighting, completion and validation.
- **3.7** Debugging, for C++, Rust and .NET executables and TypeScript (Node and browser): breakpoints, stepping, variable inspection and call stack.
- **3.8** CMake projects:
    - **3.8.1** Save multiple named configurations per project (e.g. Debug, Release) and switch between them.
    - **3.8.2** Build the selected configuration from within Neovim.
    - **3.8.3** Navigation and diagnostics follow the selected configuration.

## 4. Git
- **4.1** `<leader>tg` opens `lazygit`.

## 5. Review
- **5.1** Show a diff of all changed files in the project root against the last commit.

## 6. LLM
- **6.1** Supported agents: Codex and Claude, both running locally without an API key.
- **6.2** `<leader>aa` toggles a chat window on the right.
- **6.3** `<leader>a` followed by the agent's letter switches agents: `c` for Claude, `x` for Codex.
- **6.4** Allow switching the model.
- **6.5** Allow switching the reasoning effort.
- **6.6** Render Markdown in the chat output. Use `<leader>al` to switch between the right sidebar and a wide bottom layout for tables that need more room. Refresh the Markdown preview when the chat window is resized.
- **6.7** The chat window follows the editor's color scheme.

## 7. Status Bar
- **7.1** Use `lualine.nvim` for a colorful but unobtrusive statusline. Use the editor's color scheme and disable animations.
- **7.2** Show the current git branch.
- **7.3** Show the remaining usage limits of the LLM agents. Where this information is not available (e.g. on Windows), the segment is hidden without errors.
- **7.4** Show the active build system with the selected configuration and project or target, such as `CMake · Release · server` or `Cargo · dev · app/cli`. Update the segment when a selection changes. Omit any part that is not selected, and hide the segment when Neovim is not at a supported project root. Do not load build plugins at startup to compute it.

## 8. Tools
- **8.1** Plugins: `mason.nvim`, `mason-tool-installer.nvim`, `nvim-lspconfig`, `nvim-treesitter`, `nvim-dap`, `nvim-dap-view`, `roslyn.nvim`, `cmake-tools.nvim`, `blink.cmp`.
- **8.2** C++: `clangd`, `codelldb`.
- **8.3** QML: `qmlls`.
- **8.4** CMake: `neocmakelsp`.
- **8.5** C#: Roslyn, `netcoredbg`.
- **8.6** Avalonia: `lemminx`.
- **8.7** Rust: `rust-analyzer`, `codelldb`, and the Tree-sitter TOML parser for Cargo profile discovery.
- **8.8** TypeScript: `vtsls`, `eslint`, `js-debug-adapter`.
- **8.9** Angular: `angular-language-server`.
- **8.10** Lua: `lua-language-server`.

## 9. Programming
- **9.1** Group build and run shortcuts under `<leader>c` in the shortcut popup. Move any existing file-navigation shortcuts under that prefix to the file-navigation group.
- **9.2** `<leader>cb` builds the current project. When a target or project and configuration can be selected, use both selections for the build.
- **9.3** `<leader>cc` builds the current project, then runs the selected executable if the build succeeds. Show program output in a Neovim terminal.
- **9.4** `<leader>cr` runs the previously built executable for the selected target and configuration.
- **9.5** `<leader>cs` opens a configuration picker for the active build system. List saved CMake configurations, C# configurations from the solution (`.sln` or `.slnx`) or standalone `.csproj`, and Cargo profiles (`dev`, `release`, and any custom profiles defined at the workspace root). The selected configuration applies to build, run, navigation, and diagnostics. Honor solution-to-project configuration mappings for C#.
- **9.6** `<leader>ct` opens a picker for what to build. List CMake targets, C# projects in the solution, or Cargo targets identified by workspace package and target name. A standalone C# project is selected automatically. Use the selection with the active configuration for subsequent builds and runs. Libraries can be built, and run commands require an executable target or project.
- **9.7** Run commands from the project root and make build errors navigable through the quickfix list.
- **9.8** Use `snacks.nvim` picker windows for `<leader>cs` and `<leader>ct` across supported build systems. Show the active selection when opening either picker.
- **9.9** Use the same output shortcuts under Build and Run (`<leader>c`) for every supported build system. `<leader>co` opens the latest build log for the project, including output from successful builds. `<leader>ce` uses Snacks to search and jump to compiler errors and warnings. Use `]q` and `[q` to move through those quickfix entries. `<leader>cl` reopens the most recent run terminal after its window is closed.
- **9.10** `<leader>cx` cleans generated build artifacts through a handler for the active build system. Use the selected configuration and project or package where the build system supports that scope. CMake cleans the active build directory and configuration, Cargo cleans the active profile and selected package, .NET uses `dotnet clean`, and npm runs the project's `clean` script when defined. Show the result in the shared build log and report when no clean handler is available.
- **9.11** Save all modified file-backed buffers before building, running, testing, or starting a debugger. If a file cannot be saved, report the failure and stop the action. Leave unnamed and scratch buffers open.
- **9.12** Group test shortcuts under Test (`<leader>T`) in which-key. `<leader>Ta` runs all tests, `<leader>Tn` runs the test nearest the cursor (or its enclosing class, module, or suite), and `<leader>Tl` reruns the last test request. Use a test handler for each build system: CMake builds and then runs CTest with the active configuration, Cargo runs `cargo test` with the selected package and profile, .NET runs `dotnet test` for the project that owns the current file, and npm runs the `test` script. Show the output in the shared build log and add failure locations to the quickfix list.
