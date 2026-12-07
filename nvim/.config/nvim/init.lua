-- No remote plugins: skip the language providers.
for _, provider in ipairs({ "python3", "node", "perl", "ruby" }) do
    vim.g["loaded_" .. provider .. "_provider"] = 0
end

-- Plugin manager
require('config.lazy')

-- Editor
vim.o.number = true -- diagnostics color the line number (SPEC 3.3.7)
vim.o.wrap = true
vim.o.undofile = true
-- Fold by syntax tree; buffers switch to language-server folds when available.
vim.o.foldmethod = "expr"
vim.o.foldexpr = "v:lua.vim.treesitter.foldexpr()"
vim.o.foldtext = ""
vim.o.foldlevelstart = 99
vim.opt.fillchars:append({ fold = " " })
vim.o.linebreak = true   -- wrap long lines at word boundaries
vim.o.breakindent = true -- keep indentation on wrapped lines

vim.api.nvim_create_autocmd("TextYankPost", {
    group = vim.api.nvim_create_augroup("ClipboardYank", { clear = true }),
    desc = "Send plain yanks to the system clipboard history",
    callback = function()
        local event = vim.v.event
        if event.operator == "y" and (event.regname == "" or event.regname == '"')
            and not vim.tbl_contains(vim.opt.clipboard:get(), "unnamedplus")
            and vim.fn.has("clipboard") == 1 then
            vim.fn.setreg("+", event.regcontents, event.regtype)
        end
    end,
})

-- Reload files changed outside Neovim (e.g. by LLM agents)
vim.o.autoread = true
local function checktime()
    if vim.fn.getcmdwintype() == "" and vim.api.nvim_get_mode().mode ~= "c" then
        vim.cmd("silent! checktime")
    end
end
vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "CursorHold", "CursorHoldI" }, { callback = checktime })
vim.uv.new_timer():start(750, 750, vim.schedule_wrap(checktime))

-- Theme
require("catppuccin").setup({
    flavour = "frappe", -- latte, frappe, macchiato, mocha
    custom_highlights = function(colors)
        return {
            AiQuotaCodex = { fg = colors.teal },
            AiQuotaClaude = { fg = colors.peach },
            AgenticTitle = { fg = colors.base, bg = colors.lavender, bold = true },
            AgenticDiffDeleteWord = { fg = colors.base, bg = colors.red, bold = true },
            AgenticDiffAddWord = { fg = colors.base, bg = colors.green, bold = true },
            AgenticStatusPending = { fg = colors.base, bg = colors.mauve },
            AgenticStatusCompleted = { fg = colors.base, bg = colors.green },
            AgenticStatusFailed = { fg = colors.base, bg = colors.red },
            AgenticPermissionButtonAllow = { fg = colors.base, bg = colors.green, bold = true },
            AgenticPermissionButtonReject = { fg = colors.base, bg = colors.red, bold = true },
            AgenticPermissionButtonInactive = { fg = colors.text, bg = colors.surface0 },
            AgenticSpinnerGenerating = { fg = colors.blue, bold = true },
            AgenticSpinnerThinking = { fg = colors.mauve, bold = true },
            AgenticSpinnerSearching = { fg = colors.yellow, bold = true },
        }
    end,
})
vim.cmd.colorscheme "catppuccin-nvim"

require("user.programming")
require("user.windows")

-- Agentic
vim.keymap.set("n", "<leader>aa", function() require("agentic").toggle() end, { desc = "Toggle AI chat" })
vim.keymap.set("n", "<leader>ac", function() require("agentic").switch_provider({ provider = "claude-agent-acp" }) end, { desc = "Switch to Claude" })
vim.keymap.set("n", "<leader>ax", function() require("agentic").switch_provider({ provider = "codex-acp" }) end, { desc = "Switch to Codex" })
vim.keymap.set("n", "<leader>aq", function() require("user.ai-quota").show() end, { desc = "Show AI usage limits" })

-- Which key
local wk = require("which-key")
wk.add({
  -- Group icons are Nerd Font glyphs (names in comments).
  { "<leader>f", group = "Find", icon = { icon = "\u{f002}", color = "green" } },             -- fa-search
  { "<leader>l", group = "lazy", icon = { icon = "\u{f04b2}", color = "blue" } },             -- md-sleep
  { "<leader>c", group = "Build and run", icon = { icon = "\u{f085}", color = "cyan" } },     -- fa-gears
  { "<leader>cp", group = "Project", icon = { icon = "\u{f07b}", color = "yellow" } },        -- fa-folder
  { "<leader>t", group = "Tools", icon = { icon = "\u{f0ad}", color = "orange" } },           -- fa-wrench
  { "<leader>u", group = "Toggle", icon = { icon = "\u{f205}", color = "yellow" } },          -- fa-toggle_on
  { "<leader>T", group = "Test", icon = { icon = "\u{f0668}", color = "red" } },              -- md-test_tube
  { "<leader>w", group = "Windows", icon = { icon = "\u{eb7f}", color = "blue" } },           -- cod-window
  { "<leader>a", group = "AI", mode = { "n", "x" }, icon = { icon = "\u{f06a9}", color = "purple" } }, -- md-robot
  { "<leader>g", group = "Git", mode = { "n", "x" }, icon = { icon = "\u{e702}", color = "orange" } },  -- dev-git

  -- Hide other keys, couldn't find a way to do it automatically in non-hackish way
  { "<leader>A", hidden=true},
  { "<leader>d", group = "Debug", icon = { icon = "\u{ead8}", color = "red" } },              -- cod-debug
  { "<leader>D", hidden=true},
  { "<leader>J", hidden=true},
  { "<leader>?", hidden=true},
})
