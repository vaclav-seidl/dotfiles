-- Sparklines: a row of block characters, one per value, scaled to the largest value
-- (or opts.max). Pure text, so it fits a statusline, a task list or a float.
local M = {}

local blocks = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

--- Render the last opts.width values (default: all) as a sparkline.
---@param values number[]
---@param opts? { width?: integer, max?: number }
---@return string
function M.render(values, opts)
    opts = opts or {}
    local first = opts.width and math.max(#values - opts.width + 1, 1) or 1
    local max = opts.max
    if not max then
        max = 0
        for i = first, #values do max = math.max(max, values[i]) end
    end
    local out = {}
    for i = first, #values do
        local level = max > 0 and math.floor(values[i] / max * (#blocks - 1) + 0.5) + 1 or 1
        out[#out + 1] = blocks[math.min(math.max(level, 1), #blocks)]
    end
    return table.concat(out)
end

return M
