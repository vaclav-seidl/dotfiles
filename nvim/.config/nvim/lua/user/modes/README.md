# Project modes

A project mode describes one build system and its languages completely: how to detect,
build, run, test, debug and clean a project, and which language servers, Mason packages,
Tree-sitter parsers, debug adapters, error patterns and plugins it needs. Each mode is
one Lua file in this folder that returns a table.

Everything else is an interface that knows no mode: the keys (`programming.lua`), tasks
and runs (`build-output.lua`), the statusline and project info (`build-status.lua`),
detection and the context (`project-mode.lua`), and the collectors for language servers
(`plugins/lspconfig.lua`), debug adapters (`plugins/debug.lua`), plugins
(`plugins/modes.lua`) and `:checkhealth user.modes` (`health.lua`).

## Adding a mode

1. Copy the template below to `lua/user/modes/<id>.lua` and fill it in.
2. Add `<id>` to `M.order` in `lua/user/project-mode.lua`. The position is the detection
   priority when several modes match one folder.
3. Run `:MasonToolsInstall` and `:TSInstallLanguages`, then `:checkhealth user.modes`.
4. Update `SPEC.md` (3.1, 8, 9.16).

Language servers are enabled everywhere once declared, so a file of that language gets
them in any project. Tools that two modes need (codelldb) are declared in both.

## Template

Every field except `name`, `markers` and `language` is optional. A missing action shows
a "has no …" message.

```lua
local tests = require("user.tests") -- only if the mode finds the nearest test

return {
    name = "Make",                       -- shown in messages and the mode picker
    markers = { "Makefile" },            -- files at the root; globs such as "*.csproj" work
    language = "C",                      -- or function(root) return "C" end
    tool = function(root) return "make" end, -- badge tool; defaults to name

    build = function(ctx, done)          -- call done after success (nil: just notify)
        ctx.task({ "make" }, { on_success = done })
    end,
    run = function(ctx) ctx.launch({ command = { "./app" } }) end,
    -- build_run = function(ctx) end,    -- default: build, then run
    -- debug = function(ctx) end,        -- default: start the debugger, no build
    clean = function(ctx) ctx.task({ "make", "clean" }, { operation = "Clean" }) end,
    -- configure = function(ctx) end,    -- <leader>cpc picker
    -- select_target = function(ctx) end,-- <leader>cpt picker
    -- status = function(ctx) return configuration, target end, -- statusline and info
    -- info = function(ctx) return { "- Line: value" } end,      -- extra project info lines
    test = {
        commands = function(ctx, filter) return { { "make", "test" } } end,
        -- nearest = function(ctx) return tests.above("^TEST%((%w+)") end,
    },

    -- Tooling: collected by the interfaces, checked by :checkhealth user.modes.
    executables = { "make" },            -- build tools the mode runs
    errorformat = { "%E%f:%l:%c: error: %m" }, -- quickfix patterns for its compilers and tests
    filetypes = { "c" },                 -- start Tree-sitter highlighting
    parsers = { "c" },                   -- installed by :TSInstallLanguages
    mason = { "codelldb" },              -- extra Mason packages
    -- mason_registries = { "github:owner/mason-registry" },
    -- filetype = { extension = { mk = "make" } }, -- vim.filetype.add rules
    -- formatters = { c = { "clang-format" } }, -- conform.nvim, <leader>cf; else the LSP formats
    lsp = {
        clangd = { mason = "clangd" },   -- plus config = {…} or a function returning it,
                                         -- and plugin = "name" when a plugin provides it
    },
    dap = function(tools)                -- tools.mason: Mason packages folder,
        return {                         -- tools.program(ext): program prompt
            adapters = { codelldb = { type = "server", port = "${port}",
                executable = { command = "codelldb", args = { "--port", "${port}" } } } },
            configurations = { c = { { name = "Launch", type = "codelldb", request = "launch",
                program = tools.program(), cwd = "${workspaceFolder}" } } },
        }
    end,
    plugins = {},                        -- lazy.nvim specs the mode needs
}
```

Further fields: `wait_after_save = true` makes actions wait for a task the save started
(CMake's automatic configure); `forget()` drops cached data when the working directory
changes.

## The context

Every function receives `ctx`, built by `project-mode.context(root)`:

| Field | Purpose |
|---|---|
| `ctx.root`, `ctx.mode` | project root (the working directory) and mode id |
| `ctx.task(command, opts)` | build, test or clean as an overseer task with progress, quickfix and output on failure. `opts`: `operation`, `env`, `on_success`, `name` |
| `ctx.launch({ command, env?, cwd? })` | run a program in the shared panel; it accepts input. Start the program itself, not a launcher (`dotnet run`, `cargo run`), so stop, the process monitor and exit codes see it; resolve what the launcher would start (path, arguments, environment, working directory) in the mode |
| `ctx.debug(program)` | start the debugger with its program prompt pre-filled |
| `ctx.debug_config(config)` | start the debugger with a complete nvim-dap configuration |
| `ctx.target()`, `ctx.choose_target(title, items, auto)` | the `<leader>cpt` selection, saved per project |
| `ctx.get(key)`, `ctx.set(key, value)` | other per-project values (profiles, artifacts) |
| `ctx.pick(title, items, active, on_choice)` | Snacks picker over `{ id, label }` items |
| `ctx.choose(items, prompt, on_choice)` | pick among strings; a single item is taken directly |
| `ctx.capture(command, on_success)` | run a command quietly, receive its stdout |
| `ctx.warn(message)` | report a problem |

For `test.nearest`, `user.tests` provides `above(pattern)` (the first matching line above
the cursor) and `path(types, sep)` (enclosing Tree-sitter node names, joined).

## Existing modes

| File | Notes |
|---|---|
| `cmake.lua` | profiles and targets through cmake-tools.nvim; profile details in the info |
| `cargo.lua` | profiles, workspace targets, a JSON pass that records executables |
| `dotnet.lua` | solutions and projects; tests scoped to the current file's project |
| `python.lua` | uv, Poetry, PDM or pip with `.venv`; build syncs the environment |
| `node.lua` | package.json scripts through the detected package manager |
