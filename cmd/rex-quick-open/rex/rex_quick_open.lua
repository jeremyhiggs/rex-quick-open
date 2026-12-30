local M = {}

function M.setup(opts, ctx)
	assert(rex.plugin, "Quick Open requires Rex Server 1.1 with Lua block support")
	local file = assert(io.open(ctx.module_dir .. "/version.txt", "r"))
	local version = file:read("*l")
	file:close()

	local helper = opts.helper or "rex-quick-open"
	if opts.helper and helper:sub(1, 1) ~= "/" then
		error("Quick Open needs an absolute opts.helper path", 0)
	end
	local result = rex.exec({ helper, "plugin-info" }, { timeout = 3 })
	if not result or not result.ok then
		error(
			"Install rex-quick-open " .. version .. " on the Rex server PATH or set opts.helper to its absolute path",
			0
		)
	end

	local config = assert(rex.json.decode(result.stdout))
	if config.version ~= version then
		error("Quick Open needs rex-quick-open " .. version .. ", found " .. tostring(config.version), 0)
	end

	local setup = dofile(ctx.module_dir .. "/rex/quick_open.lua")
	setup(config)
	rex.plugin({ name = "quick-open-block", module = "quick_open_block" })
end

return M
