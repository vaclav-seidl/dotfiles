-- Window (split) management: <leader>w group, Ctrl+arrows between windows,
-- Ctrl+Shift+arrows swap windows, Ctrl+Tab cycles windows. Snacks.layout only
-- arranges its own picker windows, so splits use Neovim's window commands.

local function wincmd(cmd)
    return function() vim.cmd.wincmd(cmd) end
end

-- Only editor windows take part in swaps; sidebars (explorer, chat, terminal) stay put.
local function editor_window(win)
    return vim.bo[vim.api.nvim_win_get_buf(win)].buftype == ""
        and vim.api.nvim_win_get_config(win).relative == ""
end

-- Swap the current window's buffer and view with its neighbor in `dir` (h/j/k/l).
local function swap(dir)
    return function()
        local cur = vim.api.nvim_get_current_win()
        local other = vim.fn.win_getid(vim.fn.winnr(dir))
        if other == cur or not editor_window(cur) or not editor_window(other) then return end
        local cur_buf, cur_view = vim.api.nvim_win_get_buf(cur), vim.fn.winsaveview()
        local other_buf = vim.api.nvim_win_get_buf(other)
        local other_view = vim.api.nvim_win_call(other, vim.fn.winsaveview)
        vim.api.nvim_win_set_buf(cur, other_buf)
        vim.fn.winrestview(other_view)
        vim.api.nvim_win_set_buf(other, cur_buf)
        vim.api.nvim_set_current_win(other)
        vim.fn.winrestview(cur_view)
    end
end

local leader = {
    { "v", wincmd("v"), "Split vertically (side by side)" },
    { "h", wincmd("s"), "Split horizontally (stacked)" },
    { "c", wincmd("c"), "Close window" },
    { "o", wincmd("o"), "Close other windows" },
    { "m", function() Snacks.zen.zoom() end, "Maximize window (toggle)" },
    { "=", wincmd("="), "Equalize sizes" },
}
for _, map in ipairs(leader) do
    local key, action, desc = unpack(map)
    vim.keymap.set("n", "<leader>w" .. key, action, { desc = desc })
end

local nav = {
    { "<C-Left>", "h", "Go to left window" },
    { "<C-Down>", "j", "Go to lower window" },
    { "<C-Up>", "k", "Go to upper window" },
    { "<C-Right>", "l", "Go to right window" },
}
for _, map in ipairs(nav) do
    local key, cmd, desc = unpack(map)
    vim.keymap.set("n", key, wincmd(cmd), { desc = desc })
    -- Ctrl+Shift+arrow carries the file along: swap with that neighbor.
    vim.keymap.set("n", key:gsub("<C%-", "<C-S-"), swap(cmd), { desc = desc:gsub("Go to", "Swap with") })
end

-- Cycle through the windows laid out in the tab (splits and sidebars), in window order;
-- floating windows such as pickers and notifications are skipped.
local function cycle_window(step)
    return function()
        local wins = vim.tbl_filter(function(win)
            return vim.api.nvim_win_get_config(win).relative == ""
        end, vim.api.nvim_tabpage_list_wins(0))
        if #wins < 2 then return end
        local cur = vim.fn.index(wins, vim.api.nvim_get_current_win())
        vim.api.nvim_set_current_win(wins[(cur + step) % #wins + 1])
    end
end
vim.keymap.set("n", "<C-Tab>", cycle_window(1), { desc = "Next window" })
vim.keymap.set("n", "<C-S-Tab>", cycle_window(-1), { desc = "Previous window" })
