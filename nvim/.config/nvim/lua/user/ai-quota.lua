-- AI usage limits from `codexbar`: the statusline shows the 5-hour window used per
-- agent; show() opens a notification with every window, reset times and pace.
local quota = ""
local entries = {}
local providers = { claude = "Claude", codex = "Codex" }
local order = { "codex", "claude" }

local function period(key, window)
    return ({ [300] = "5h", [10080] = "7d" })[window.windowMinutes]
        or (key == "primary" and "session" or "weekly")
end

local function used(window)
    return math.max(0, math.min(100, window.usedPercent))
end

local function windows(entry)
    local result = {}
    for _, key in ipairs({ "primary", "secondary" }) do
        local window = type(entry.usage) == "table" and entry.usage[key]
        if type(window) == "table" and type(window.usedPercent) == "number" then
            result[#result + 1] = { key = key, period = period(key, window), window = window }
        end
    end
    return result
end

local function format_status()
    local labels = {}
    for _, provider in ipairs(order) do
        local entry = entries[provider]
        local first = entry and windows(entry)[1]
        if first then
            local name = providers[provider]
            labels[#labels + 1] = string.format("%%#AiQuota%s# %s %s %.0f%%%% %%*",
                name, name, first.period, used(first.window))
        end
    end
    return table.concat(labels, " ")
end

local timer = vim.uv.new_timer()
local fetching = false

-- Fetch usage now. A failed fetch keeps the last good data and retries sooner.
local function refresh()
    if fetching then return end
    fetching = true
    vim.system({ "codexbar", "usage", "--provider", "both", "--format", "json" },
        { text = true, timeout = 30000 }, vim.schedule_wrap(function(result)
            fetching = false
            local ok, decoded = pcall(vim.json.decode, result.stdout or "")
            local fresh = {}
            if ok and type(decoded) == "table" then
                for _, entry in ipairs(decoded.provider and { decoded } or decoded) do
                    if type(entry) == "table" and providers[entry.provider] then fresh[entry.provider] = entry end
                end
            end
            if next(fresh) then
                entries = fresh
                quota = format_status()
                vim.cmd.redrawstatus()
            end
            timer:stop()
            timer:start(next(fresh) and 300000 or 60000, 0, vim.schedule_wrap(refresh))
        end))
end

if vim.fn.executable("codexbar") == 1 then
    vim.schedule(refresh)
end

local M = {}

--- Fetch usage now instead of waiting for the next scheduled refresh.
M.refresh = refresh

function M.status()
    if vim.bo.buftype ~= "" or vim.startswith(vim.bo.filetype, "Agentic") then
        return ""
    end
    return quota
end

--- Toggle a notification with every usage window, reset times and pace, per agent.
function M.show()
    local lines, highest = {}, 0
    for _, provider in ipairs(order) do
        local entry = entries[provider]
        if entry and #windows(entry) > 0 then
            lines[#lines + 1] = "**" .. providers[provider] .. "**"
            for _, item in ipairs(windows(entry)) do
                local percent = used(item.window)
                highest = math.max(highest, percent)
                local reset = item.window.resetDescription
                lines[#lines + 1] = string.format("- %s: %.0f%% used%s", item.period, percent,
                    reset and (", resets " .. reset:gsub("\u{202f}", " ")) or "")
            end
            local pace = type(entry.pace) == "table" and type(entry.pace.secondary) == "table" and entry.pace.secondary.summary
            if pace then lines[#lines + 1] = "- Pace: " .. pace end
            local credits = type(entry.usage.codexResetCredits) == "table" and entry.usage.codexResetCredits.availableCount
            if credits and credits > 0 then lines[#lines + 1] = "- Reset credits: " .. credits end
            lines[#lines + 1] = ""
        end
    end
    if #lines == 0 then
        if vim.fn.executable("codexbar") ~= 1 then
            return vim.notify("Usage limits need codexbar", vim.log.levels.WARN, { title = "AI usage" })
        end
        refresh()
        return vim.notify("Loading usage data, try again in a few seconds", vim.log.levels.INFO, { title = "AI usage" })
    end
    local level = highest >= 90 and vim.log.levels.ERROR or highest >= 75 and vim.log.levels.WARN or vim.log.levels.INFO
    require("user.sticky-notify").toggle("ai-usage", vim.trim(table.concat(lines, "\n")), level, "AI usage")
end

return M
