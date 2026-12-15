-- Remembers the provider, model and effort (thought level) of the last
-- submitted agentic prompt and makes them the defaults of the next nvim run.
-- Mode is left out on purpose: it would silently carry approval modes over.
local M = {}

local path = vim.fn.stdpath("state") .. "/agentic-last.json"
local written -- last saved { provider, model, effort }, skips identical writes

local function read()
    local ok, lines = pcall(vim.fn.readfile, path)
    if not ok then
        return nil
    end
    local decoded, data = pcall(vim.json.decode, table.concat(lines, "\n"))
    if decoded and type(data) == "table" and type(data.provider) == "string" then
        return data
    end
end

--- Sets `provider` and its `initial_model` and `default_thought_level`.
--- @param opts table agentic setup options
--- @return table opts
function M.apply(opts)
    local last = read()
    if not last then
        return opts
    end
    local known = (opts.acp_providers or {})[last.provider]
        or require("agentic.config_default").acp_providers[last.provider]
    if not known then
        return opts
    end
    written = last
    opts.provider = last.provider
    opts.acp_providers = opts.acp_providers or {}
    local provider = opts.acp_providers[last.provider] or {}
    opts.acp_providers[last.provider] = provider
    if type(last.model) == "string" then
        provider.initial_model = last.model
    end
    if type(last.effort) == "string" then
        provider.default_thought_level = last.effort
    end
    return opts
end

--- on_prompt_submit hook: saves the session's provider key, model and effort.
function M.save(data)
    local session = require("agentic.session_registry").get(data.session_key)
    if not session then
        return
    end
    local options = session.config_options
    local last = {
        provider = session.provider_name,
        model = options and options:get_model_id(),
        effort = options and options.thought_level and options.thought_level.currentValue,
    }
    if vim.deep_equal(last, written) then
        return
    end
    vim.fn.writefile({ vim.json.encode(last) }, path)
    written = last
end

return M
