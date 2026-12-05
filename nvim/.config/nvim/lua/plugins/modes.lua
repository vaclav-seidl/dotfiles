-- Plugins that project modes need, declared in lua/user/modes/<id>.lua (field plugins).
local specs = {}
for _, mode in ipairs(require("user.project-mode").all()) do
    vim.list_extend(specs, mode.plugins or {})
end
return specs
