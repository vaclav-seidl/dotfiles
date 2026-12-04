return function()
    local failures = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified and vim.bo[buf].buftype == "" then
            local name = vim.api.nvim_buf_get_name(buf)
            if name ~= "" then
                local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
                    vim.cmd.update({ mods = { silent = true } })
                end)
                if not ok or (vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified) then
                    local reason = ok and "still modified"
                        or (tostring(err):match("Vim:(E%d+:[^\n]+)") or tostring(err):match("^[^\n]+"))
                    failures[#failures + 1] = vim.fn.fnamemodify(name, ":~:.") .. ": " .. reason
                end
            end
        end
    end
    if #failures > 0 then
        vim.notify(table.concat(failures, "\n"), vim.log.levels.ERROR, { title = "Could not save all files" })
        return false
    end
    return true
end
