return {
    "carlos-algms/agentic.nvim",
    lazy = true,
    keys = {
        { "<leader>al", function()
            require("agentic").rotate_layout({ "right", "bottom" })
        end, desc = "Switch chat between sidebar and wide layout" },
    },
    opts = {
        provider = "codex-acp",
        windows = { position = "right" },
        headers = {
            input = function(parts)
                local header = { parts.title, "options: " .. (vim.g.maplocalleader or "\\") .. "o" }
                header[#header + 1] = parts.context
                header[#header + 1] = parts.suffix
                return table.concat(header, " | ")
            end,
        },
        keymaps = {
            prompt = {
                paste_image = {
                    { "<leader>ai", mode = { "n" } },
                    { "<localLeader>p", mode = { "n" } },
                    { "<C-v>", mode = { "i" } },
                },
            },
        },
    },
}
