local M = {}

local function absolute(path)
	return type(path) == "string" and path:sub(1, 1) == "/"
end

local function plugin_info(helper, version)
	local result, err = rex.exec({ helper, "plugin-info" }, { timeout = 3 })
	if not result then
		error("Cannot start " .. helper .. ". Check the Rex server PATH or opts.helper. " .. (err or ""), 0)
	end
	if result.timed_out then
		error("Quick Open helper timed out after 3 seconds", 0)
	end
	if not result.ok then
		local detail = (result.stderr or ""):gsub("%s+$", "")
		error("Quick Open needs rex-quick-open " .. version .. ". " .. (detail ~= "" and detail or "Helper failed"), 0)
	end
	local config = rex.json.decode(result.stdout)
	if type(config) ~= "table" or type(config.version) ~= "string" then
		error("Invalid Quick Open helper response", 0)
	end
	if config.version ~= version then
		error("Quick Open needs rex-quick-open " .. version .. ", found " .. config.version, 0)
	end
	if
		not absolute(config.helper)
		or (config.rex ~= nil and not absolute(config.rex))
		or (config.path ~= "" and not absolute(config.path))
		or (config.platform ~= "darwin" and config.platform ~= "linux")
	then
		error("Invalid Quick Open helper paths or platform", 0)
	end
	return config
end

function M.setup(opts, ctx)
	assert(rex.plugin, "Quick Open requires Rex Server 1.1 with Lua block support")
	-- Amber supplies module_dir. Plain Lua tests can load this file directly.
	local dir = ctx and ctx.module_dir
	if not dir then
		local source = debug.getinfo(1, "S").source
		dir = assert(source:match("^@(.*/?)rex/rex_quick_open%.lua$"), "Cannot locate Quick Open module")
		dir = dir == "" and "." or dir:gsub("/$", "")
	end
	local file = assert(io.open(dir .. "/version.txt", "r"))
	local version = file:read("*a"):match("^%s*(%S+)%s*$")
	file:close()
	assert(version, "Invalid Quick Open version.txt")
	opts = opts or {}
	if opts.helper ~= nil and not absolute(opts.helper) then
		error("Quick Open needs an absolute opts.helper path", 0)
	end
	local config = plugin_info(opts.helper or "rex-quick-open", version)
	local setup = dofile(dir .. "/rex/rex_quick_open/actions.lua")
	setup(config)
	rex.plugin({ name = "quick-open-block", module = "rex_quick_open.block" })
end

return M
