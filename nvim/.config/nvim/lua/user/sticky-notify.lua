-- Info notifications that stay until dismissed. Showing one again while it is
-- open closes it, so the same key or click toggles it.
local M = {}

local function open(id)
    return #Snacks.notifier.get_history({
        filter = function(notif) return notif.id == id and not notif.hidden end,
    }) > 0
end

function M.toggle(id, message, level, title)
    if open(id) then return Snacks.notifier.hide(id) end
    Snacks.notifier.notify(message, level, { id = id, title = title, timeout = 0 })
end

return M
