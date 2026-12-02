local quota = ""
local providers = { claude = "Claude", codex = "Codex" }

local function format_quota(entries)
    if entries.provider then
        entries = { entries }
    end

    local labels = {}
    for _, entry in ipairs(entries) do
        local name = providers[entry.provider]
        if name and type(entry.usage) == "table" then
            local windows = {}
            for _, key in ipairs({ "primary", "secondary" }) do
                local window = entry.usage[key]
                if type(window) == "table" and type(window.usedPercent) == "number" then
                    local period = ({ [300] = "5h", [10080] = "7d" })[window.windowMinutes]
                        or (key == "primary" and "session" or "weekly")
                    local left = math.max(0, math.min(100, 100 - window.usedPercent))
                    windows[#windows + 1] = string.format("%s %.0f%%%%", period, left)
                end
            end
            if #windows > 0 then
                labels[entry.provider] = "%#AiQuota" .. name .. "# " .. name .. " "
                    .. table.concat(windows, " · ") .. " %*"
            end
        end
    end

    if labels.codex and labels.claude then
        return labels.codex .. " " .. labels.claude
    end
    return labels.codex or labels.claude or ""
end

local function refresh()
    vim.system({ "codexbar", "usage", "--provider", "both", "--format", "json" },
        { text = true, timeout = 30000 }, vim.schedule_wrap(function(result)
            local ok, entries = pcall(vim.json.decode, result.stdout or "")
            quota = ok and type(entries) == "table" and format_quota(entries) or ""
            vim.cmd.redrawstatus()
            vim.defer_fn(refresh, 300000)
        end))
end

if vim.fn.executable("codexbar") == 1 then
    vim.schedule(refresh)
end

return {
    status = function()
        if vim.bo.buftype ~= "" or vim.startswith(vim.bo.filetype, "Agentic") then
            return ""
        end
        return quota
    end,
}
