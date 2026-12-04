-- Fallback renderer for Markdown tables that are wider than the window.
--
-- markview.nvim gives up on tables wider than ~90% of a window when 'wrap' is
-- on, leaving the raw `| a | b |` source to be soft-wrapped. For those tables we
-- hide the source lines (`conceal_lines`) and draw a bordered table as virtual
-- lines instead, wrapping each cell's text inside its column.

local M = {}

local md = require("markview.renderers.markdown")
local tostr = require("markview.renderers.markdown.tostring")
local utils = require("markview.utils")

---@param buf integer
local function enabled_for(buf)
    return vim.bo[buf].filetype == "AgenticChat"
end

local function dw(s) return vim.fn.strdisplaywidth(s) end

--- Split `text` into lines of at most `width` display cells, breaking on spaces
--- and hard-splitting words that are longer than `width`.
local function wrap(text, width)
    local lines, cur = {}, ""
    local function push_word(word)
        while dw(word) > width do
            local n = vim.fn.strchars(word)
            local cut = n
            while cut > 1 and dw(vim.fn.strcharpart(word, 0, cut)) > width do cut = cut - 1 end
            lines[#lines + 1] = vim.fn.strcharpart(word, 0, cut)
            word = vim.fn.strcharpart(word, cut, n)
        end
        cur = word
    end
    for word in text:gmatch("%S+") do
        if cur == "" then
            push_word(word)
        elseif dw(cur) + 1 + dw(word) <= width then
            cur = cur .. " " .. word
        else
            lines[#lines + 1] = cur
            push_word(word)
        end
    end
    if cur ~= "" or #lines == 0 then lines[#lines + 1] = cur end
    return lines
end

--- Give each column its natural width when possible; otherwise share the
--- available space so narrow columns keep their width and wide ones wrap.
local function column_widths(natural, avail)
    local n = #natural
    local widths, todo = {}, {}
    for i = 1, n do todo[i] = i end
    table.sort(todo, function(a, b) return natural[a] < natural[b] end)
    local left = avail
    for k, i in ipairs(todo) do
        local share = math.floor(left / (n - k + 1))
        widths[i] = math.max(1, math.min(natural[i], share))
        left = left - widths[i]
    end
    return widths
end

local function cells(buf, row)
    local out = {}
    for _, col in ipairs(row) do
        if col.class == "column" then
            local text = tostr.tostring(buf, col.text) or col.text
            out[#out + 1] = vim.trim(text)
        end
    end
    return out
end

local function pad(s, width, align)
    local gap = width - dw(s)
    if align == "right" then return string.rep(" ", gap) .. s end
    if align == "center" then
        local l = math.floor(gap / 2)
        return string.rep(" ", l) .. s .. string.rep(" ", gap - l)
    end
    return s .. string.rep(" ", gap)
end

---@param buf integer
---@param item markview.parsed.markdown.tables
---@return boolean rendered
local function render(buf, item, win)
    local range = item.range
    local header = cells(buf, item.header)
    local rows = {}
    for _, r in ipairs(item.rows) do rows[#rows + 1] = cells(buf, r) end

    local ncol = #header
    for _, r in ipairs(rows) do ncol = math.max(ncol, #r) end
    if ncol == 0 then return false end

    local natural = {}
    for i = 1, ncol do
        natural[i] = math.max(1, dw(header[i] or ""))
        for _, r in ipairs(rows) do natural[i] = math.max(natural[i], dw(r[i] or "")) end
    end

    local info = vim.fn.getwininfo(win)[1]
    local avail = info.width - info.textoff - range.col_start
        - (ncol + 1) -- vertical borders
        - 2 * ncol -- one space of padding on each side of a cell
        - 1 -- keep the last column off the window edge
    if avail < ncol * 3 then return false end

    local widths = column_widths(natural, avail)
    local indent = string.rep(" ", range.col_start)
    local bhl = "MarkviewTableBorder"
    local hhl = "MarkviewTableHeader"

    local function rule(l, m, r, hl)
        local chunks = { { indent .. l, hl } }
        for i = 1, ncol do
            chunks[#chunks + 1] = { string.rep("─", widths[i] + 2) .. (i == ncol and r or m), hl }
        end
        return chunks
    end

    local function row_lines(row, border_hl, text_hl)
        local wrapped, height = {}, 1
        for i = 1, ncol do
            wrapped[i] = wrap(row[i] or "", widths[i])
            height = math.max(height, #wrapped[i])
        end
        local out = {}
        for h = 1, height do
            local chunks = { { indent .. "│", border_hl } }
            for i = 1, ncol do
                local align = item.alignments and item.alignments[i] or "default"
                chunks[#chunks + 1] = { " " .. pad(wrapped[i][h] or "", widths[i], align) .. " ", text_hl }
                chunks[#chunks + 1] = { "│", border_hl }
            end
            out[#out + 1] = chunks
        end
        return out
    end

    local lines = { rule("╭", "┬", "╮", hhl) }
    vim.list_extend(lines, row_lines(header, hhl, "@markup.strong"))
    lines[#lines + 1] = rule("├", "┼", "┤", hhl)
    for i, r in ipairs(rows) do
        vim.list_extend(lines, row_lines(r, bhl, nil))
        if i < #rows then lines[#lines + 1] = rule("├", "┼", "┤", bhl) end
    end
    lines[#lines + 1] = rule("╰", "┴", "╯", bhl)

    -- Virtual lines attached to a concealed line are hidden with it, so anchor
    -- them to a visible neighbour of the table.
    local line_count = vim.api.nvim_buf_line_count(buf)
    local anchor, above
    if range.row_end < line_count then
        anchor, above = range.row_end, true
    elseif range.row_start > 0 then
        anchor, above = range.row_start - 1, false
    else
        return false
    end

    for row = range.row_start, range.row_end - 1 do
        vim.api.nvim_buf_set_extmark(buf, md.ns, row, 0, { conceal_lines = "", undo_restore = false })
    end
    vim.api.nvim_buf_set_extmark(buf, md.ns, anchor, 0, {
        virt_lines = lines,
        virt_lines_above = above,
        undo_restore = false,
    })
    return true
end

function M.setup()
    local original = md.table
    md.table = function(buf, item)
        local win = utils.buf_getwin(buf)
        if not enabled_for(buf) or type(win) ~= "number" or not vim.wo[win].wrap then
            return original(buf, item)
        end

        -- Same test markview uses to decide that a table won't fit.
        local width = vim.api.nvim_win_get_width(win)
        local table_width = 1
        local widest = {}
        for _, row in ipairs(vim.list_extend({ item.header, item.separator }, item.rows)) do
            local c = 1
            for _, col in ipairs(row) do
                if col.class == "column" then
                    widest[c] = math.max(widest[c] or 0, dw(col.text))
                    c = c + 1
                end
            end
        end
        for _, w in ipairs(widest) do table_width = table_width + 1 + w end

        if table_width < width * 0.9 or not render(buf, item, win) then
            return original(buf, item)
        end
    end
end

return M
