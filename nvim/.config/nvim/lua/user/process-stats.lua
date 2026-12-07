-- CPU and memory of programs started from Neovim, sampled once a second while any of
-- them runs. Only the started process is measured, not processes it starts.
--   Windows: Win32 API through LuaJIT's FFI (no helper processes).
--   Linux:   /proc/<pid>/stat and /proc/<pid>/statm.
--   Others:  nothing is reported.
-- Callers: track(task) after starting an overseer task, then format(task) to display it.
local M = {}

local ffi = require("ffi")
local INTERVAL_MS = 1000
local HISTORY = 20 -- samples kept for the sparkline

---@class ProcessStats.Entry
---@field task overseer.Task
---@field pid integer
---@field handle? ffi.cdata* Windows process handle
---@field last_cpu? number CPU seconds at the previous sample
---@field last_time? number wall seconds at the previous sample
---@field cpu? number percent of the whole machine
---@field memory? number private bytes (allocated by the process alone, in RAM or swapped out)
---@field history number[] recent cpu values

local entries = {} ---@type table<integer, ProcessStats.Entry> by task id
local timer
local cores = math.max(vim.uv.available_parallelism(), 1)

-- Platforms ---------------------------------------------------------------------

---@class ProcessStats.Platform
---@field open fun(entry: ProcessStats.Entry): boolean
---@field cpu_seconds fun(entry: ProcessStats.Entry): number?
---@field memory_bytes fun(entry: ProcessStats.Entry): number?
---@field close fun(entry: ProcessStats.Entry)

local function windows()
    -- Own type names, so other plugins' declarations of the Win32 types do not clash.
    local ok = pcall(ffi.cdef, [[
        typedef struct { uint32_t low; uint32_t high; } process_stats_filetime;
        typedef struct {
            uint32_t cb; uint32_t page_fault_count;
            size_t peak_working_set; size_t working_set;
            size_t quota_peak_paged_pool; size_t quota_paged_pool;
            size_t quota_peak_non_paged_pool; size_t quota_non_paged_pool;
            size_t pagefile_usage; size_t peak_pagefile_usage;
        } process_stats_memory;
    ]])
    -- Functions may already be declared by another plugin; declare each one separately.
    for _, declaration in ipairs({
        "void *OpenProcess(uint32_t access, int inherit, uint32_t pid);",
        "int CloseHandle(void *handle);",
        "int GetProcessTimes(void *handle, process_stats_filetime *creation, process_stats_filetime *exit,"
            .. " process_stats_filetime *kernel, process_stats_filetime *user);",
        "int K32GetProcessMemoryInfo(void *handle, process_stats_memory *counters, uint32_t size);",
    }) do
        pcall(ffi.cdef, declaration)
    end
    if not ok and not pcall(ffi.typeof, "process_stats_filetime") then return end

    local QUERY_LIMITED_INFORMATION, VM_READ = 0x1000, 0x0010
    local creation, exit = ffi.new("process_stats_filetime"), ffi.new("process_stats_filetime")
    local kernel, user = ffi.new("process_stats_filetime"), ffi.new("process_stats_filetime")
    local memory = ffi.new("process_stats_memory")
    local function seconds(time) return (time.high * 4294967296 + time.low) / 1e7 end -- 100 ns units

    return {
        open = function(entry)
            local handle = ffi.C.OpenProcess(bit.bor(QUERY_LIMITED_INFORMATION, VM_READ), 0, entry.pid)
            if handle == nil then return false end
            entry.handle = handle
            return true
        end,
        cpu_seconds = function(entry)
            if ffi.C.GetProcessTimes(entry.handle, creation, exit, kernel, user) == 0 then return end
            return seconds(kernel) + seconds(user)
        end,
        memory_bytes = function(entry)
            memory.cb = ffi.sizeof(memory)
            if ffi.C.K32GetProcessMemoryInfo(entry.handle, memory, memory.cb) == 0 then return end
            -- Despite its name, PagefileUsage is the private commit ("private bytes").
            return tonumber(memory.pagefile_usage)
        end,
        close = function(entry)
            if entry.handle then ffi.C.CloseHandle(entry.handle) end
            entry.handle = nil
        end,
    }
end

local function linux()
    pcall(ffi.cdef, "long sysconf(int name);")
    local SC_CLK_TCK, SC_PAGESIZE = 2, 30
    local ok_ticks, ticks = pcall(function() return tonumber(ffi.C.sysconf(SC_CLK_TCK)) end)
    local ok_page, page = pcall(function() return tonumber(ffi.C.sysconf(SC_PAGESIZE)) end)
    ticks = ok_ticks and ticks > 0 and ticks or 100
    page = ok_page and page > 0 and page or 4096

    local function read(path, all)
        local file = io.open(path, "r")
        if not file then return end
        local text = file:read(all and "*a" or "*l")
        file:close()
        return text
    end

    return {
        open = function(entry) return read("/proc/" .. entry.pid .. "/stat") ~= nil end,
        cpu_seconds = function(entry)
            local stat = read("/proc/" .. entry.pid .. "/stat")
            -- The name (field 2) is in parentheses and may contain spaces; fields after it
            -- start at 3 (state), so utime (14) and stime (15) are the 12th and 13th.
            local rest = stat and stat:match("^.*%)%s+(.*)$")
            if not rest then return end
            local fields = vim.split(rest, " ", { trimempty = true })
            local utime, stime = tonumber(fields[12]), tonumber(fields[13])
            return utime and stime and (utime + stime) / ticks
        end,
        -- Private memory: private pages in RAM plus swapped-out pages (kB in smaps_rollup).
        -- Kernels before 4.14 lack smaps_rollup; fall back to resident minus shared pages.
        memory_bytes = function(entry)
            local rollup = read("/proc/" .. entry.pid .. "/smaps_rollup", true)
            if rollup then
                local kilobytes = 0
                for _, field in ipairs({ "Private_Clean", "Private_Dirty", "Swap" }) do
                    kilobytes = kilobytes + (tonumber(rollup:match("\n" .. field .. ":%s+(%d+)")) or 0)
                end
                return kilobytes * 1024
            end
            local statm = read("/proc/" .. entry.pid .. "/statm")
            local resident, shared = statm and statm:match("^%S+%s+(%S+)%s+(%S+)")
            return resident and (tonumber(resident) - tonumber(shared)) * page
        end,
        close = function() end,
    }
end

local platform ---@type ProcessStats.Platform|false|nil
local function get_platform()
    if platform == nil then
        local sysname = vim.uv.os_uname().sysname
        if sysname == "Windows_NT" then
            platform = windows() or false
        elseif sysname == "Linux" then
            platform = linux()
        else
            platform = false
        end
    end
    return platform or nil
end

-- Sampling ----------------------------------------------------------------------

local function forget(id)
    local entry = entries[id]
    if entry then
        local current = get_platform()
        if current then current.close(entry) end
        entries[id] = nil
    end
end

local function sample()
    local current = get_platform()
    local now = vim.uv.hrtime() / 1e9
    for id, entry in pairs(entries) do
        if entry.task:is_disposed() or not entry.task:is_running() then
            forget(id)
        elseif current then
            local cpu = current.cpu_seconds(entry)
            if cpu and entry.last_cpu and now > entry.last_time then
                entry.cpu = math.max(0, (cpu - entry.last_cpu) / (now - entry.last_time) / cores * 100)
                table.insert(entry.history, entry.cpu)
                if #entry.history > HISTORY then table.remove(entry.history, 1) end
            end
            entry.last_cpu, entry.last_time = cpu, now
            entry.memory = current.memory_bytes(entry)
            require("overseer.task_list").touch(entry.task) -- redraw the task list
        end
    end
    if next(entries) == nil and timer then
        timer:stop()
    end
    vim.cmd.redrawstatus()
end

--- Measure a running overseer task's process until it exits. Safe to call for any task.
---@param task overseer.Task
function M.track(task)
    local current = get_platform()
    local job = task.strategy and task.strategy.job_id
    if not current or not job then return end
    local ok, pid = pcall(vim.fn.jobpid, job)
    if not ok or not pid or pid <= 0 then return end
    forget(task.id)
    local entry = { task = task, pid = pid, history = {} }
    if not current.open(entry) then return end
    entries[task.id] = entry
    timer = timer or vim.uv.new_timer()
    if not timer:is_active() then
        timer:start(INTERVAL_MS, INTERVAL_MS, vim.schedule_wrap(sample))
    end
end

--- The latest numbers for a task, or nil when it is not measured (yet).
---@param task overseer.Task
---@return { cpu: number?, memory: number?, history: number[] }?
function M.get(task)
    local entry = entries[task.id]
    if not entry or (not entry.cpu and not entry.memory) then return end
    return { cpu = entry.cpu, memory = entry.memory, history = entry.history }
end

local function format_bytes(bytes)
    if bytes >= 1024 ^ 3 then return string.format("%.1f GB", bytes / 1024 ^ 3) end
    return string.format("%d MB", math.floor(bytes / 1024 ^ 2 + 0.5))
end

--- "CPU 14%  Private 420 MB" ("14% 420 MB" with opts.compact), plus a CPU sparkline with
--- opts.sparkline; nil when unknown.
---@param task overseer.Task
---@param opts? { sparkline?: boolean, compact?: boolean }
---@return string?
function M.format(task, opts)
    opts = opts or {}
    local stats = M.get(task)
    if not stats then return end
    local parts = {}
    local cpu_label, memory_label = opts.compact and "" or "CPU ", opts.compact and "" or "Private "
    if stats.cpu then parts[#parts + 1] = string.format("%s%d%%", cpu_label, math.floor(stats.cpu + 0.5)) end
    if stats.memory then parts[#parts + 1] = memory_label .. format_bytes(stats.memory) end
    if opts.sparkline and #stats.history > 1 then
        -- Scale to at least 10% so an idle program's noise stays flat.
        local max = math.max(10, unpack(stats.history))
        parts[#parts + 1] = require("user.sparkline").render(stats.history, { width = HISTORY, max = max })
    end
    return table.concat(parts, opts.compact and " " or "  ")
end

return M
