local plugin = dofile("cmd/rex-quick-open/rex/rex_quick_open.lua")
local ctx = { module_dir = "cmd/rex-quick-open" }
local version = assert(io.open(ctx.module_dir .. "/version.txt"))
local expected = version:read("*l"):match("%S+")
version:close()
local registered, block, binary = {}, false, ""
local info =
	{ version = "old", rex = "/bin/rex", helper = "/installed/rex-quick-open", platform = "darwin", path = "/bin" }
rex = {
	exec = function(argv, opts)
		assert(opts.timeout == 3)
		binary = argv[1]
		assert(argv[2] == "plugin-info")
		if binary == "/missing" then
			return nil, "not found"
		end
		if binary == "/timeout" then
			return { ok = false, timed_out = true }
		end
		if binary == "/failed" then
			return { ok = false, stderr = "cannot find Rex CLI" }
		end
		if binary == "/malformed" then
			return { ok = true, stdout = "bad" }
		end
		return { ok = true, stdout = info }
	end,
	json = {
		decode = function(value)
			return value
		end,
	},
	bind = function(key, fn)
		assert(key and fn)
	end,
	action = function(action)
		registered[action.name] = action.run
	end,
	plugin = function(spec)
		assert(spec.name == "quick-open-block" and spec.module == "rex_quick_open.block")
		block = true
	end,
}
local function rejected(opts, message)
	local ok, err = pcall(plugin.setup, opts, ctx)
	assert(not ok and tostring(err):find(message, 1, true), tostring(err))
	assert(not next(registered) and not block)
end
rejected({}, "found old")
rejected({ helper = "/missing" }, "not found")
rejected({ helper = "/timeout" }, "timed out")
rejected({ helper = "/failed" }, "cannot find Rex CLI")
rejected({ helper = "/malformed" }, "Invalid Quick Open helper response")
rejected({ helper = "./relative" }, "absolute")
rejected({ helper = false }, "absolute")
info.version = expected
info.rex = "relative"
rejected({}, "Invalid Quick Open helper paths")
info.rex = nil
plugin.setup(nil, nil)
assert(binary == "rex-quick-open" and registered.quick_open_file and registered.quick_open_mentioned_file)
assert(registered.quick_open_backend({}, { operation = "registration" }).helper == info.helper)
assert(block)
plugin.setup({ helper = "/custom/bin/rex-quick-open" }, ctx)
assert(binary == "/custom/bin/rex-quick-open")

-- A reload with the wrong helper must leave no actions in the new config.
registered, block = {}, false
info.version = "next"
rejected({}, "found next")
info.version = expected
plugin.setup({}, ctx)
assert(block and registered.quick_open_file and registered.quick_open_mentioned_file)

print("Amber setup tests passed")
