local M = {}
local builds = {}
local runs = {}

function M.warn(message)
    vim.notify(message, vim.log.levels.WARN, { title = "Build and run" })
end

local function build_log_lines(build)
    local lines = { "$ " .. build.title, "" }
    vim.list_extend(lines, build.lines or {})
    lines[#lines + 1] = ""
    lines[#lines + 1] = build.code and ("Exited with code " .. build.code) or "Build running…"
    return lines
end

local function render_log(build)
    if not build.buf or not vim.api.nvim_buf_is_valid(build.buf) then return end
    vim.bo[build.buf].modifiable = true
    vim.api.nvim_buf_set_lines(build.buf, 0, -1, false, build_log_lines(build))
    vim.bo[build.buf].modifiable = false
end

local function show(buf)
    local win = vim.fn.bufwinid(buf)
    if win ~= -1 then
        vim.api.nvim_set_current_win(win)
    else
        vim.cmd("botright sbuffer " .. buf)
    end
end

function M.log(root)
    local build = builds[root]
    if not build then return M.warn("No build output for this project") end
    if not build.buf or not vim.api.nvim_buf_is_valid(build.buf) then
        build.buf = vim.api.nvim_create_buf(false, true)
        vim.bo[build.buf].bufhidden = "wipe"
        render_log(build)
    end
    show(build.buf)
    vim.wo.wrap = true
end

function M.close_log(root)
    local build = builds[root]
    if build and build.buf and vim.api.nvim_buf_is_valid(build.buf) then
        vim.api.nvim_buf_delete(build.buf, {})
    end
end

local function quickfix(build)
    local list = vim.fn.getqflist({ id = build.id, nr = 0 })
    if list.nr == 0 then
        vim.fn.setqflist({}, " ", { title = build.title, items = build.items })
        build.id = vim.fn.getqflist({ id = 0 }).id
    elseif vim.fn.getqflist({ id = 0 }).id ~= build.id then
        vim.cmd.chistory({ count = list.nr, mods = { silent = true } })
    end
end

function M.errors(root)
    local build = builds[root]
    if not build then return M.warn("No build output for this project") end
    if build.job then return M.warn("The build is still running") end
    if #build.items == 0 then return M.warn("No navigable diagnostics. Use <leader>co to read the build output.") end

    quickfix(build)
    require("snacks").picker.qflist({
        title = "Build errors and warnings",
        confirm = function(picker, item)
            if not item then return end
            picker:close()
            quickfix(build)
            vim.cmd.cc({ count = item.idx })
        end,
    })
end

local errorformat = table.concat({
    "%DProject directory: %f",
    "%E%f(%l\\,%c): error %m",
    "%W%f(%l\\,%c): warning %m",
    "%E%f(%l): error %m",
    "%W%f(%l): warning %m",
    "%E%f:%l:%c - error %m",
    "%E%f:%l:%c: error: %m",
    "%E%f:%l:%c: fatal error: %m",
    "%W%f:%l:%c: warning: %m",
    "%ECMake Error at %f:%l (%m",
    "%WCMake Warning at %f:%l (%m",
    "%Aerror%*[^:]: %m",
    "%Z %#--> %f:%l:%c",
    -- Test failures: Rust panics, .NET stack frames, JavaScript stack frames.
    "thread %m panicked at %f:%l:%c:",
    "%\\s%#at %m in %f:line %l",
    "%\\s%#at %.%#(%f:%l:%c)",
    "%\\s%#at %f:%l:%c",
    "%f:%l:%c:%m",
    "%f:%l:%m",
}, ",")

function M.running(root)
    local build = builds[root]
    return build and build.job ~= nil
end

function M.stop(root)
    if M.running(root) then builds[root].job:kill(15) end
end

function M.after_success(root, callback)
    if not M.running(root) then return false end
    builds[root].after_success = callback
    return true
end

function M.start(root, command, opts)
    if M.running(root) then return M.warn("A build is already running for this project") end
    local previous = builds[root]
    local build = { title = table.concat(command, " "), items = {}, buf = previous and previous.buf }
    vim.fn.setqflist({}, " ", { title = build.title, items = {} })
    build.id = vim.fn.getqflist({ id = 0 }).id
    builds[root] = build
    render_log(build)

    local function finish(result)
        build.job = nil
        local stdout = opts.on_output and opts.on_output(result) or result.stdout
        local output = (stdout or "") .. "\n" .. (result.stderr or "")
        build.lines = vim.split(output, "\n", { trimempty = true })
        build.code = result.code
        local lines = vim.list_extend({ "Project directory: " .. root }, build.lines)
        -- Keep locations in project files; drop runtime and dependency stack frames.
        build.items = vim.tbl_filter(function(item)
            if item.valid ~= 1 or item.bufnr == 0 then return false end
            local file = vim.api.nvim_buf_get_name(item.bufnr)
            return vim.fn.filereadable(file) == 1 and not file:find("/node_modules/", 1, true)
        end, vim.fn.getqflist({ lines = lines, efm = errorformat }).items)
        vim.fn.setqflist({}, "r", { id = build.id, items = build.items })
        render_log(build)
        if result.code ~= 0 and vim.uv.cwd() == root and vim.fn.getqflist({ id = 0 }).id == build.id then
            if #build.items > 0 then vim.cmd.copen() else M.log(root) end
        end
        opts.on_exit(result.code)
        if result.code == 0 and build.after_success then build.after_success() end
    end

    local ok, job = pcall(vim.system, opts.spawn or command, {
        cwd = root,
        text = true,
        env = opts.env,
    }, vim.schedule_wrap(finish))
    if ok then
        build.job = job
    else
        finish({ code = 1, stderr = tostring(job) })
    end
end

function M.record_run(root, buf)
    local previous = runs[root]
    runs[root] = buf
    if previous and vim.api.nvim_buf_is_valid(previous) and #vim.fn.win_findbuf(previous) == 0 then
        local channel = vim.bo[previous].channel
        if channel > 0 and vim.fn.jobwait({ channel }, 0)[1] ~= -1 then
            vim.api.nvim_buf_delete(previous, { force = true })
        end
    end
end

function M.run_log(root)
    local buf = runs[root]
    if not buf or not vim.api.nvim_buf_is_valid(buf) then return M.warn("No run output for this project") end
    show(buf)
end

return M
