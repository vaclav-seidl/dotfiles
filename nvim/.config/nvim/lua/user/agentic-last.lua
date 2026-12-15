-- Remembers the provider and model of the last submitted agentic prompt and
-- makes them the defaults of the next nvim run.
local M = {}

local path = vim.fn.stdpath("state") .. "/agentic-last.json"
local written -- last saved { provider, model }, skips identical writes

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

--- Sets `provider` and its `initial_model` from the saved choice.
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
    if type(last.model) == "string" then
        opts.acp_providers = opts.acp_providers or {}
        opts.acp_providers[last.provider] = opts.acp_providers[last.provider] or {}
        opts.acp_providers[last.provider].initial_model = last.model
    end
    return opts
end

--- on_prompt_submit hook: saves the session's provider key and model id.
function M.save(data)
    local session = require("agentic.session_registry").get(data.session_key)
    if not session then
        return
    end
    local last = {
        provider = session.provider_name,
        model = session.config_options and session.config_options:get_model_id(),
    }
    if vim.deep_equal(last, written) then
        return
    end
    vim.fn.writefile({ vim.json.encode(last) }, path)
    written = last
end

return M
