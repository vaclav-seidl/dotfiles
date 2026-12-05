local M = {}
local marks = {}
local visible = {}
local highlights = {
    [vim.diagnostic.severity.ERROR] = "DiagnosticVirtualTextError",
    [vim.diagnostic.severity.WARN] = "DiagnosticVirtualTextWarn",
    [vim.diagnostic.severity.INFO] = "DiagnosticVirtualTextInfo",
    [vim.diagnostic.severity.HINT] = "DiagnosticVirtualTextHint",
}
local marker = "│ "

local function wrap(message, width)
    local lines = {}
    for paragraph in vim.gsplit(message, "\n", { plain = true }) do
        local line = ""
        for word in paragraph:gmatch("%S+") do
            local joined = line == "" and word or (line .. " " .. word)
            if vim.fn.strdisplaywidth(joined) <= width then
                line = joined
            else
                if line ~= "" then lines[#lines + 1] = line end
                while vim.fn.strdisplaywidth(word) > width and vim.fn.strchars(word, 1) > 1 do
                    local take = math.min(width, vim.fn.strchars(word, 1))
                    local chunk = vim.fn.strcharpart(word, 0, take, true)
                    while take > 1 and vim.fn.strdisplaywidth(chunk) > width do
                        take = take - 1
                        chunk = vim.fn.strcharpart(word, 0, take, true)
                    end
                    lines[#lines + 1] = chunk
                    word = word:sub(#chunk + 1)
                end
                line = word
            end
        end
        lines[#lines + 1] = line
    end
    return lines
end

local function render(buf, namespace, diagnostics)
    if not vim.api.nvim_buf_is_valid(buf) then return end
    local ns = marks[namespace]
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

    local width = math.huge
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        local info = vim.fn.getwininfo(win)[1]
        width = math.min(width, info.width - info.textoff - vim.fn.strdisplaywidth(marker))
    end
    if width == math.huge or width < 2 then return end

    local by_line = {}
    local line_count = vim.api.nvim_buf_line_count(buf)
    for _, diagnostic in ipairs(diagnostics) do
        local row = math.min(diagnostic.lnum, line_count - 1)
        local lines = by_line[row] or {}
        local hl = highlights[diagnostic.severity]
        for _, line in ipairs(wrap(diagnostic.message, width)) do
            lines[#lines + 1] = { { marker .. line, hl } }
        end
        by_line[row] = lines
    end
    for row, lines in pairs(by_line) do
        vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { virt_lines = lines })
    end
end

function M.setup()
    vim.diagnostic.handlers.wrapped_diagnostics = {
        show = function(namespace, buf, diagnostics)
            marks[namespace] = marks[namespace] or vim.api.nvim_create_namespace("wrapped-diagnostics-" .. namespace)
            visible[buf] = visible[buf] or {}
            visible[buf][namespace] = diagnostics
            -- Let the native diagnostic signs settle the gutter width first.
            vim.schedule(function()
                if visible[buf] and visible[buf][namespace] == diagnostics then
                    render(buf, namespace, diagnostics)
                end
            end)
        end,
        hide = function(namespace, buf)
            if visible[buf] then visible[buf][namespace] = nil end
            if marks[namespace] and vim.api.nvim_buf_is_valid(buf) then
                vim.api.nvim_buf_clear_namespace(buf, marks[namespace], 0, -1)
            end
        end,
    }
    -- No letters in the gutter (it holds Git signs); the line number takes the severity color.
    local severity = vim.diagnostic.severity
    vim.diagnostic.config({
        signs = {
            text = { [severity.ERROR] = "", [severity.WARN] = "", [severity.INFO] = "", [severity.HINT] = "" },
            numhl = {
                [severity.ERROR] = "DiagnosticSignError",
                [severity.WARN] = "DiagnosticSignWarn",
                [severity.INFO] = "DiagnosticSignInfo",
                [severity.HINT] = "DiagnosticSignHint",
            },
        },
        underline = false,
        virtual_text = false,
        virtual_lines = false,
        wrapped_diagnostics = true,
    })

    local group = vim.api.nvim_create_augroup("WrappedDiagnostics", { clear = true })
    local function redraw(buf)
        for namespace, diagnostics in pairs(visible[buf] or {}) do
            render(buf, namespace, diagnostics)
        end
    end
    vim.api.nvim_create_autocmd("BufWinEnter", {
        group = group,
        callback = function(event) redraw(event.buf) end,
    })
    vim.api.nvim_create_autocmd("WinResized", {
        group = group,
        callback = function()
            local buffers = {}
            for _, win in ipairs(vim.v.event.windows or {}) do
                if vim.api.nvim_win_is_valid(win) then buffers[vim.api.nvim_win_get_buf(win)] = true end
            end
            for buf in pairs(buffers) do redraw(buf) end
        end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        callback = function(event) visible[event.buf] = nil end,
    })
end

return M
