-- Build, run, test and debug keys. Each key calls the active project mode's handler
-- (lua/user/modes/<mode>.lua); see lua/user/modes/README.md for the interface.
local mode = require("user.project-mode")
local output = require("user.build-output")

-- Actions every mode can offer, with the message shown when a mode does not.
local unavailable = {
    build = "This build system has no build step",
    run = "This build system cannot run programs",
    clean = "This build system has no clean handler",
    target = "This build system has no target picker",
}

-- The build configuration picker message names the modes that have one.
local function no_configuration()
    local names = {}
    for _, id in ipairs(mode.order) do
        if mode.modes[id].configure then names[#names + 1] = mode.modes[id].name end
    end
    return "The build configuration picker currently supports " .. table.concat(names, ", ", 1, #names - 1)
        .. (#names > 1 and " and " or "") .. names[#names]
end

local function handler(spec, kind)
    if kind == "build" then return spec.build and function(ctx) spec.build(ctx) end end
    if kind == "build_run" then
        return spec.build_run or (spec.build and spec.run and function(ctx)
            spec.build(ctx, function() spec.run(ctx) end)
        end)
    end
    if kind == "build_debug" then return spec.debug or function(ctx) ctx.debug() end end
    if kind == "configuration" then return spec.configure end
    if kind == "target" then return spec.select_target end
    return spec[kind]
end

local function action(kind)
    local root = vim.uv.cwd()
    output.begin(root)
    local test = kind:match("^test_(.+)")
    local save = test or kind == "build" or kind == "build_run" or kind == "build_debug" or kind == "run"
    local was_running = output.running(root)
    if save and not require("user.save-buffers")() then return end
    local id = mode.get(root)
    local spec = id and mode.modes[id]
    if spec and spec.wait_after_save and save and not was_running and output.after_success(root, function()
        if vim.uv.cwd() == root then action(kind) end
    end) then return end
    -- Outside a project, debugging still starts the debugger for the current file.
    if not spec and kind == "build_debug" then return mode.context(root).debug() end
    if not spec then return output.warn("Open Neovim at a " .. mode.supported() .. " project root") end

    local ctx = mode.context(root)
    if test then return require("user.tests").run(test, ctx) end
    local run = handler(spec, kind)
    if not run then
        return output.warn(kind == "configuration" and no_configuration() or unavailable[kind] or ("No " .. kind .. " handler"))
    end
    run(ctx)
end

for _, mapping in ipairs({
    { "o", output.log, "Show last build output" },
    { "e", output.errors, "Find build errors and warnings" },
    { "l", output.run_log, "Show last run output" },
    { "k", output.stop, "Stop a running build or program" },
    { ".", output.rerun, "Rerun last build, test or task" },
    { "pi", function() require("user.build-status").show() end, "Show project info" },
    { "pm", mode.pick, "Select project mode" },
    { "pr", function() mode.pick_root() end, "Select project root" },
}) do
    vim.keymap.set("n", "<leader>c" .. mapping[1], function()
        mapping[2](vim.uv.cwd())
    end, { desc = mapping[3] })
end

for _, mapping in ipairs({
    { "b", "build", "Build project" },
    { "c", "build_run", "Build and run project" },
    { "r", "run", "Run built program" },
    { "x", "clean", "Clean project build artifacts" },
    { "pc", "configuration", "Select build configuration" },
    { "pt", "target", "Select project or target" },
}) do
    vim.keymap.set("n", "<leader>c" .. mapping[1], function() action(mapping[2]) end, { desc = mapping[3] })
end

for _, mapping in ipairs({
    { "a", "test_all", "Run all tests" },
    { "n", "test_nearest", "Run nearest test" },
    { "l", "test_last", "Rerun last tests" },
}) do
    vim.keymap.set("n", "<leader>T" .. mapping[1], function() action(mapping[2]) end, { desc = mapping[3] })
end

return {
    --- Build the selected target, then start debugging it.
    debug = function() action("build_debug") end,
}
