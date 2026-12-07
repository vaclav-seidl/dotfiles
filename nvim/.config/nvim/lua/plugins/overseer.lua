return {
    "stevearc/overseer.nvim",
    lazy = true,
    cmd = { "OverseerOpen", "OverseerClose", "OverseerToggle", "OverseerRun", "OverseerTaskAction" },
    opts = {
        task_list = {
            direction = "bottom",
            min_height = 12,
            max_height = { 25, 0.3 },
            keymaps = { ["<Esc>"] = { "<CMD>close<CR>", desc = "Close task list" } },
            -- The standard rows, plus CPU, memory and a CPU sparkline for programs started with Run.
            render = function(task)
                local lines = require("overseer.render").format_standard(task)
                local usage = require("user.process-monitor").format(task, { sparkline = true })
                if usage then table.insert(lines, { { usage, "Comment" } }) end
                return lines
            end,
        },
    },
    config = function(_, opts)
        local overseer = require("overseer")
        overseer.setup(opts)
        overseer.register_template(require("user.project-scripts").provider)
        local group = vim.api.nvim_create_augroup("OverseerPanel", { clear = true })
        -- The bottom panel is a task list plus an output window. Closing the list closes
        -- the output, but not the other way round; close the whole panel either way.
        vim.api.nvim_create_autocmd("WinClosed", {
            group = group,
            callback = function(event)
                local win = tonumber(event.match)
                if win and vim.api.nvim_win_is_valid(win) and vim.b[vim.api.nvim_win_get_buf(win)].overseer_task then
                    vim.schedule(overseer.close)
                end
            end,
        })
        -- q and Esc close the panel from the output window too (normal mode, so Esc
        -- still leaves terminal insert mode first).
        vim.api.nvim_create_autocmd("BufWinEnter", {
            group = group,
            callback = function(event)
                if vim.b[event.buf].overseer_task then
                    for _, key in ipairs({ "q", "<Esc>" }) do
                        vim.keymap.set("n", key, overseer.close, { buffer = event.buf, desc = "Close task panel" })
                    end
                end
            end,
        })
    end,
}
