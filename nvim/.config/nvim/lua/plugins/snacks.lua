local picker_keys = {
    { "ff", "files", "Find project files" },
    { "fg", "grep", "Search project text" },
    { "fb", "buffers", "Find open buffers" },
    { "fR", "resume", "Resume last picker" },
    { "fu", "grep_word", "Find text usages of word under cursor" },
    { "fd", "diagnostics", "Browse diagnostics" },
    { "fs", "lsp_symbols", "Find symbols in current file" },
    { "fq", "qflist", "Browse quickfix entries" },
    { "fh", "git_log_file", "Browse current file's Git history" },
    { "tu", "undo", "Browse undo history" },
}

local keys = {}
for _, mapping in ipairs(picker_keys) do
    local suffix, source, description = unpack(mapping)
    keys[#keys + 1] = {
        "<leader>" .. suffix,
        function() require("snacks").picker[source]() end,
        desc = description,
    }
end

local function terminal()
    require("snacks").terminal.toggle(nil, {
        cwd = vim.uv.cwd(),
        win = { position = "bottom", height = 0.3 },
    })
end
keys[#keys + 1] = { "<leader>tt", terminal, desc = "Toggle terminal" }
keys[#keys + 1] = { "<C-/>", terminal, mode = { "n", "t" }, desc = "Toggle terminal" }
keys[#keys + 1] = { "<C-_>", terminal, mode = { "n", "t" }, desc = "which_key_ignore" }

return {
    "folke/snacks.nvim",
    lazy = true,
    opts = {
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
    keys = keys,
}
