-- yazi file manager in a float (SPEC 2.23), opened at the current file. It does not
-- replace netrw or the Snacks explorer for directories. Uses the user's yazi config.
return {
    "mikavilpas/yazi.nvim",
    version = "*", -- release tags
    cmd = "Yazi",
    dependencies = { { "nvim-lua/plenary.nvim", lazy = true } },
    keys = {
        { "<leader>te", "<cmd>Yazi<cr>", desc = "Open yazi at current file" },
        -- The project root is the working directory (project-mode follows the opened file).
        { "<leader>tE", "<cmd>Yazi cwd<cr>", desc = "Open yazi at project root" },
    },
    opts = { open_for_directories = false },
}
