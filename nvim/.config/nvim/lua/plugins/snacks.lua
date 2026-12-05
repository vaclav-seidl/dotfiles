local picker_keys = {
    -- Find
    { "ff", "files", "Find project files" },
    { "fr", "recent", "Find recent files" },
    { "fp", "projects", "Switch project" },
    { "fg", "grep", "Search project text" },
    { "fb", "buffers", "Find open buffers" },
    { "fu", "grep_word", "Find text usages of word under cursor" },
    { "fd", "diagnostics", "Browse diagnostics" },
    { "fs", "lsp_symbols", "Find symbols in current file" },
    { "fq", "qflist", "Browse quickfix list" },
    { "fn", "notifications", "Browse notification history" },
    { "fk", "keymaps", "Find keymaps" },
    { "fH", "help", "Find help pages" },
    { "fc", "commands", "Find commands" },
    { "f:", "command_history", "Browse command history" },
    { "fj", "jumps", "Browse jump list" },
    { "fm", "marks", "Browse marks" },
    { 'f"', "registers", "Browse registers" },
    -- Git
    { "gs", "git_status", "Git status" },
    { "gl", "git_log", "Git log" },
    { "gf", "git_log_file", "Current file's Git history" },
    { "gd", "git_diff", "Browse changed hunks" },
    { "gS", "git_stash", "Browse stashes" },
    { "gr", "git_branches", "Switch branch" },
    { "gi", "gh_issue", "GitHub issues" },
    { "gp", "gh_pr", "GitHub pull requests" },
    -- Tools
    { "tu", "undo", "Browse undo history" },
}

local keys = {}
for _, mapping in ipairs(picker_keys) do
    local suffix, source, description = unpack(mapping)
    keys[#keys + 1] = {
        "<leader>" .. suffix,
        function() Snacks.picker[source]() end,
        desc = description,
    }
end

local function terminal()
    Snacks.terminal.toggle(nil, {
        cwd = vim.uv.cwd(),
        win = { position = "bottom", height = 0.3 },
    })
end

-- Snacks asks the current buffer's language servers. From a buffer without one
-- (explorer, chat, terminal, CMake), use a visible window whose server can search.
local function workspace_symbols()
    local function supported(buf)
        return #vim.lsp.get_clients({ bufnr = buf, method = "workspace/symbol" }) > 0
    end
    if not supported(0) then
        local window = vim.iter(vim.api.nvim_tabpage_list_wins(0)):find(function(win)
            return supported(vim.api.nvim_win_get_buf(win))
        end)
        if not window then
            return vim.notify("Open a source file first: no language server here can search the project",
                vim.log.levels.WARN, { title = "Workspace symbols" })
        end
        vim.api.nvim_set_current_win(window)
    end
    Snacks.picker.lsp_workspace_symbols()
end

local function explorer()
    local open = Snacks.picker.get({ source = "explorer" })[1]
    if open then open:close() else Snacks.explorer({ cwd = vim.fn.getcwd() }) end
end

-- The current file's symbols as a tree in a right sidebar that stays open: jumping keeps
-- it, and it does not close when the cursor leaves it. Reopen it to refresh.
local function outline()
    local open = Snacks.picker.get({ source = "lsp_symbols" })[1]
    if open then return open:close() end
    Snacks.picker.lsp_symbols({
        title = "Outline",
        focus = "list",
        auto_close = false,
        jump = { close = false },
        layout = { preset = "sidebar", preview = false, layout = { position = "right" } },
    })
end

vim.list_extend(keys, {
    { "<leader>tt", terminal, desc = "Toggle terminal" },
    { "<C-/>", terminal, mode = { "n", "t" }, desc = "Toggle terminal" },
    { "<C-_>", terminal, mode = { "n", "t" }, desc = "which_key_ignore" },
    { "<leader>tf", explorer, desc = "Toggle file explorer" },
    { "<leader>to", outline, desc = "Toggle symbol outline" },
    { "<leader>fS", workspace_symbols, desc = "Find symbols in workspace" },
    { "<leader>gg", function() Snacks.lazygit() end, desc = "LazyGit" },
    { "<leader>gb", function() Snacks.git.blame_line() end, desc = "Blame current line" },
    { "<leader>gB", function() Snacks.gitbrowse() end, mode = { "n", "x" }, desc = "Open file on GitHub" },
    { "<leader>t.", function() Snacks.scratch() end, desc = "Toggle scratch buffer" },
    { "<leader>tS", function() Snacks.scratch.select() end, desc = "Select scratch buffer" },
    { "<leader>cs", function() require("user.project-scripts").pick() end, desc = "Run project task or script" },
    { "<leader>un", function() Snacks.notifier.hide() end, desc = "Dismiss all notifications" },
    { "<leader>cR", function() Snacks.rename.rename_file() end, desc = "Rename file (updates imports)" },
    { "]]", function() Snacks.words.jump(vim.v.count1) end, mode = { "n", "t" }, desc = "Next reference" },
    { "[[", function() Snacks.words.jump(-vim.v.count1) end, mode = { "n", "t" }, desc = "Previous reference" },
})

return {
    "folke/snacks.nvim",
    -- Loaded at startup: bigfile, quickfile, statuscolumn, notifier and input hook in early.
    lazy = false,
    priority = 1000,
    opts = {
        bigfile = { enabled = true },
        -- Start screen when Neovim opens without files.
        dashboard = {
            enabled = true,
            preset = {
                keys = {
                    { icon = " ", key = "f", desc = "Find file", action = ":lua Snacks.picker.files()" },
                    { icon = " ", key = "r", desc = "Recent files", action = ":lua Snacks.picker.recent()" },
                    { icon = " ", key = "g", desc = "Search text", action = ":lua Snacks.picker.grep()" },
                    { icon = " ", key = "p", desc = "Projects", action = ":lua Snacks.picker.projects()" },
                    { icon = " ", key = "n", desc = "New file", action = ":ene | startinsert" },
                    { icon = " ", key = "c", desc = "Config",
                        action = ":lua Snacks.picker.files({ cwd = vim.fn.stdpath('config') })" },
                    { icon = "󰒲 ", key = "L", desc = "Lazy", action = ":Lazy" },
                    { icon = " ", key = "q", desc = "Quit", action = ":qa" },
                },
            },
            sections = {
                { section = "header" },
                { section = "keys", gap = 1, padding = 1 },
                { icon = " ", title = "Recent files", section = "recent_files", cwd = true, indent = 2, padding = 1 },
                { icon = " ", title = "Projects", section = "projects", indent = 2, padding = 1 },
                { section = "startup" },
            },
        },
        quickfile = { enabled = true },
        -- Wider than the default 40%, and long lines wrap instead of being cut (project info, AI usage).
        notifier = { enabled = true, width = { min = 40, max = 0.6 } },
        styles = { notification = { wo = { wrap = true, breakindent = true } } },
        input = { enabled = true },
        indent = { enabled = true },
        words = { enabled = true },
        statuscolumn = { enabled = true },
        image = { enabled = true },
        explorer = { enabled = true, replace_netrw = false },
        lazygit = { enabled = true },
        gh = { enabled = true },
        scratch = { enabled = true },
        terminal = { enabled = true },
        picker = {
            enabled = true,
            win = {
                input = { keys = { ["<F4>"] = { "toggle_preview", mode = { "i", "n" } } } },
                list = { keys = { ["<F4>"] = "toggle_preview" } },
            },
            sources = {
                files = {
                    formatters = {
                        file = { filename_first = true, truncate = "left", min_width = 1 },
                    },
                },
            },
        },
    },
    config = function(_, opts)
        require("snacks").setup(opts)
        Snacks.toggle.diagnostics():map("<leader>ux")
        Snacks.toggle.option("wrap", { name = "Wrap" }):map("<leader>uw")
        Snacks.toggle.option("spell", { name = "Spelling" }):map("<leader>us")
        Snacks.toggle.words():map("<leader>ur")
        Snacks.toggle.indent():map("<leader>ui")
        Snacks.toggle.line_number():map("<leader>ul")
        Snacks.toggle.option("relativenumber", { name = "Relative Numbers" }):map("<leader>uL")
        Snacks.toggle.option("conceallevel", { off = 0, on = 2, name = "Conceal" }):map("<leader>uc")
        Snacks.toggle.treesitter():map("<leader>uT")
        Snacks.toggle.option("background", { off = "light", on = "dark", name = "Dark Background" }):map("<leader>ub")
        Snacks.toggle.dim():map("<leader>uD")
        Snacks.toggle.zen():map("<leader>uz")
        Snacks.toggle.zoom():map("<leader>uZ")
    end,
    keys = keys,
}
