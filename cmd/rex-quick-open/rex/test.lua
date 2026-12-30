-- Test Quick Open with a fake Rex API.
do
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
end
local actions, launched, bindings = {}, {}, {}
local root = "/worktree"
local shell_home = "/shell-home"
local files = "other.md\0src/main.go\0"
local next_id = 0
local options
local closed = {}
local picker_flavor = "com.github.jeremyhiggs.quick-open.picker"
local picker_origins = {}
local children = {}
local no_worktree = false
local remote_calls = 0
local viewer_checks = 0
local path_checks, login_path = 0, "/login/tools:/bin"
---@type string?
local login_cli = "/login/tools/rex"
local menu_env, scan_env, child_env
local file_actions = {}
local close_race, slow_scan, refresh_race = false, false, false
local failed_refresh_race, fail_next_refresh = false, false
local expect_newer = false
local platform = "macos"
local performed = {}
local queued, client_actions = {}, {}
local queue_error = false
local remote_control = true
local foreground = { cwd = root }
local terminal_child
local login_roots = 0
local process_queries = 0
local resumed_thread = "00000000-0000-7000-8000-000000000001"
local context_failure
local codex_context = { resumed = true, cwd = root, thread = resumed_thread }
local selected_resume = false
local catalog, native_request
local outside_link, clipboard_path
local video_zoom
local mobile_video
local server_focus, queued_tab, selected_tab
local function response(stdout)
	return { ok = true, stdout = stdout }
end
local function place_picker(args, window)
	options = args.layout.block.options
	next_id = next_id + 1
	launched[#launched + 1] = args
	local block = "picker" .. next_id
	picker_origins[block] = options.origin
	server_focus = options.mobile and "origin" or block
	return { block_ids = { block }, window_id = window }
end
rex = {
	bind = function(key, handler)
		bindings[key] = handler
	end,
	action = function(a)
		actions[a.name] = a.run
	end,
	client = {
		inspect = function(args)
			assert(args.client_id == "client")
			return {
				client = { info = { platform = platform, kind = "app" }, principal = { transport = "unix" } },
				actions = client_actions,
			}
		end,
		perform = function(args)
			assert(args.client_id == "client" and args.session_id == "session")
			if args.action == "session.select" then
				local window = server_focus:match("^picker") and "picker-window" or "window"
				assert(args.args.session_id == "session" and args.args.window_id == window)
				assert(args.block_id == server_focus)
			else
				assert(args.block_id == "origin")
			end
			performed[#performed + 1] = args.action
			if not remote_control then
				return nil, "Turn on Remote Control in Settings"
			end
			if args.action == "session.select" then
				selected_tab = args.block_id
			end
			return {}
		end,
		queue = function(name, args)
			assert(launched[#launched].focus)
			if queue_error then
				error("Client disconnected")
			end
			if name == "session.select" then
				assert(args.session_id == "session" and args.window_id == "picker-window")
				queued_tab = server_focus
			end
			queued[#queued + 1] = name
		end,
	},
	exec = setmetatable({}, {
		__call = function(_, argv, opts)
			if argv[1] == login_cli then
				assert(argv[7] == "do" and argv[9] == "session" and argv[11] == "clipboard")
				clipboard_path = argv[15].path
				return response("")
			end
			local operation = argv[2]
			if operation == "root" then
				if foreground.path == "/usr/bin/login" then
					assert(argv[3] == "--login-pid" and argv[4] == "123")
					login_roots = login_roots + 1
				end
				return response((no_worktree or argv[3] == shell_home) and { not_worktree = true } or { root = root })
			end
			if operation == "codex-context" then
				assert(argv[3] == "123")
				if argv[4] == resumed_thread and argv[5] == root then
					return response({ resumed = true, cwd = root, thread = resumed_thread })
				end
				return context_failure or response(codex_context)
			end
			if operation == "mentions" then
				assert(argv[3] == root and argv[4] == root and argv[5] == resumed_thread)
				return response({ { path = "src/main.go", title = "Entry point" } })
			end
			if operation == "search-mentioned" then
				return response({ matches = opts.stdin, count = #opts.stdin })
			end
			assert(not no_worktree, "must not search or scan outside a checkout")
			if operation == "scan" then
				scan_env = opts.env
				if argv[4] == "all" and fail_next_refresh then
					fail_next_refresh = false
					return { ok = false, stderr = "scan failed" }
				end
				if argv[4] == "all" and failed_refresh_race then
					failed_refresh_race = false
					fail_next_refresh = true
					assert(not pcall(actions.quick_open_backend, {}, { operation = "refresh", root = root }))
				end
				if slow_scan and argv[4] == "tracked" then
					assert(opts.timeout <= 6, "cross-host request must be bounded")
					return { timed_out = true, ok = false }
				end
				if refresh_race and argv[4] == "all" then
					refresh_race = false
					files = files .. "newer.md\0"
					actions.quick_open_backend({}, { operation = "refresh", root = root })
					return response("obsolete.md\0")
				end
				if argv[4] == "all" then
					return response(files .. "new.md\0")
				end
				return response(argv[4] == "tracked" and files or "new.md\0")
			end
			if operation == "search" then
				assert(opts.stdin:find("main.go", 1, true))
				if expect_newer then
					assert(opts.stdin:find("newer.md", 1, true) and not opts.stdin:find("obsolete.md", 1, true))
				end
				if argv[3] == "new" then
					assert(opts.stdin:find("new.md", 1, true), "full search needs the untracked inventory")
					return response({ count = 1, matches = { { title = "new.md", directory = ".", path = "new.md" } } })
				end
				return response({
					count = 2,
					matches = {
						{ title = "other.md", directory = ".", path = "other.md" },
						{ title = "main.go", directory = "src", path = "src/main.go" },
					},
				})
			end
			if operation == "viewer-path" then
				assert(opts.env == nil and opts.timeout <= 3)
				path_checks = path_checks + 1
				if login_path == "" then
					return { ok = false, timed_out = true }
				end
				assert(argv[3] == "--json")
				return response({ path = login_path, rex = login_cli })
			end
			if operation == "viewer-menu" then
				menu_env = opts.env
				viewer_checks = viewer_checks + 1
				if argv[4] == outside_link then
					return response({ preview_error = "file resolves outside the worktree" })
				end
				local choices
				if argv[4] == "clip.mp4" then
					choices = { { id = "timg", title = "timg (Video)", available = true } }
				else
					choices = {
						{ id = "bat", title = "bat", available = true },
						{ id = "leaf", title = "leaf", available = false, reason = "Not installed" },
					}
				end
				if argv[5] then
					for _, choice in ipairs(choices) do
						if choice.id == argv[5] then
							return response({ choices = { choice } })
						end
					end
					choices = {}
				end
				return response({ choices = choices })
			end
			if operation == "file-path" or operation == "reveal" or operation == "preview-path" then
				if operation == "preview-path" and argv[4] == outside_link then
					return { ok = false, stderr = "file resolves outside the worktree" }
				end
				local prefix = opts.timeout <= 6 and "/remote" or ""
				file_actions[#file_actions + 1] = { operation, argv[3], argv[4], prefix }
				return response({ path = prefix .. argv[3] .. "/" .. argv[4] })
			end
			if operation == "clipboard" then
				assert(opts.timeout > 6)
				file_actions[#file_actions + 1] = { operation, argv[3] }
				return response("")
			end
			error("unexpected operation " .. operation)
		end,
	}),
	json = {
		decode = function(v)
			return v
		end,
		encode = function(v)
			return v
		end,
	},
	server = function(host)
		assert(host == "remote")
		return {
			session = rex.session,
			call = function(method, args)
				assert(method == "client.action" and args.action == "quick_open_backend")
				remote_calls = remote_calls + 1
				return { result = actions.quick_open_backend({}, args.args) }
			end,
		}
	end,
	call = function(method, args)
		if method == "com.superlogical.terminal.process" then
			assert(args.block_id == "origin")
			process_queries = process_queries + 1
			return { foreground = foreground, child = terminal_child }
		end
		if method == "com.superlogical.terminal.program_resume_records" then
			return {
				records = selected_resume and {
					{
						chosen = true,
						program = "codex",
						owner = { pid = 123 },
						command = { "codex", "resume", resumed_thread },
					},
				} or {},
			}
		end
		if method == "com.superlogical.terminal.format" then
			return { content = "See src/main.go" }
		end
		if method == "server.status" then
			return { host_id = "host", listeners = { { primary = true, endpoint = "unix:///sample/rex.sock" } } }
		end
		if method == "block_creator.list" then
			return catalog
		end
		if method == "session.list_blocks" then
			local blocks = {}
			for id in pairs(picker_origins) do
				if not closed[id] then
					blocks[#blocks + 1] = {
						block_id = id,
						flavor = picker_flavor,
						host_id = "host",
					}
				end
			end
			return { blocks = blocks }
		end
		if method == "block.method" then
			assert(args.method == "origin" and not closed[args.block_id])
			return { origin = picker_origins[args.block_id] }
		end
		if method == "session.open_items" then
			native_request = args
			return { block_id = "native", flavor = args.with }
		end
		if method == "block.close" then
			assert(args.block_id ~= "origin" and args.block_id ~= "")
			closed[args.block_id] = true
			if close_race then
				return nil, "block not found"
			end
			return {}
		end
		if method == "session.zoom_block" then
			video_zoom = args
			return {}
		end
		error("unexpected method " .. method)
	end,
	session = {
		describe_block = function(args)
			assert(args.block_id ~= "wrong")
			if closed[args.block_id] then
				return nil, "block not found"
			end
			if picker_origins[args.block_id] then
				return { block = { flavor = picker_flavor, placement = "detached", host_id = "host" } }
			end
			return { block = { host_id = "host", window_id = "window" } }
		end,
		set_block_label = function(args)
			assert(args.block_id == "native" and args.label == "Quick Open File — src/main.go")
		end,
		focus_block = function(args)
			server_focus = args.block_id
			return {}
		end,
		new_split = function(args)
			options = args.layout.block.options
			local direction = mobile_video and options.command[5] == "timg" and "vertical" or "horizontal"
			assert(args.anchor_id == "origin" and args.direction == direction and args.side == "after")
			next_id = next_id + 1
			launched[#launched + 1] = args
			return { block_ids = { "preview" .. next_id } }
		end,
		new_layer = function(args)
			assert(args.window_id == "window" and args.focus and args.bounds[3] > 0)
			if args.layout.block.flavor == "com.superlogical.fs.browser" then
				assert(args.layout.block.options.working_dir == root)
				return { block_ids = { "clipboard" } }
			end
			assert(not args.layout.block.options.mobile)
			return place_picker(args, "window")
		end,
		new_window = function(args)
			assert(args.focus and args.layout.block.options.mobile)
			return place_picker(args, "picker-window")
		end,
	},
}
rex.exec.start = function(argv, opts)
	assert(opts.detach)
	child_env = opts.env
	children[#children + 1] = argv
	return {}
end
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
local ctx = { session_id = "session", block_id = "origin", client_id = "client" }
local first = actions.quick_open_file(ctx, { path = "other.md", viewer = "bat" })
assert(menu_env.REX_QUICK_OPEN_VIEWER_PATH == login_path and options.env == menu_env)
assert(first.block_id == "preview1" and first.path == "other.md")
assert(launched[1].layout.block.label == "Quick Open File — other.md")
assert(options.shell == "none" and options.command[4] == "other.md")
assert(options.exit.on_completion == true, "preview must close when the viewer exits")
assert(launched[1].focus and #performed == 0, "CLI callers use exact server focus")
local second = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(path_checks == 1 and menu_env == options.env and menu_env.REX_QUICK_OPEN_VIEWER_PATH == login_path)
assert(second.block_id == "preview2" and #launched == 2)
assert(viewer_checks == 2, "explicit viewer must be validated only at launch")
assert(launched[2].layout.block.label == "Quick Open File — src/main.go")
local unavailable, message = pcall(actions.quick_open_file, ctx, { path = "src/main.go", viewer = "leaf" })
assert(not unavailable and message:find("Viewer is unavailable or incompatible", 1, true))
assert(#launched == 2 and not closed[second.block_id], "unavailable viewer must leave the preview unchanged")
closed[second.block_id] = true
local long_path = string.rep("世界/", 30) .. "file\nname.md"
local third = actions.quick_open_file(ctx, { path = long_path, viewer = "bat" })
assert(third.block_id == "preview3" and #launched == 3)
local label = launched[3].layout.block.label
assert(#label <= 128 and label:find("Quick Open File — …", 1, true) == 1)
assert(label:sub(-#"file�name.md") == "file�name.md")
assert(options.command[4] == long_path, "only the label may be shortened or sanitized")
closed[third.block_id] = true
no_worktree = true
ctx.server = "remote"
local ok, err = pcall(actions.quick_open_file, ctx, { path = "src/main.go", viewer = "bat" })
assert(not ok and err:find("Not a Git worktree", 1, true) and remote_calls == 1)
no_worktree = false
local checks = viewer_checks
local remote = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(remote.path == "src/main.go" and remote.viewer == "bat")
assert(remote_calls == 3 and viewer_checks == checks + 1 and #launched == 4)
close_race = true
local race = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(race.block_id == "preview5" and closed[remote.block_id], "already-closed preview is successful cleanup")
closed[race.block_id] = true
close_race = false

-- Show tracked files first on a cold start, then include untracked files.
local origin = { operation = "picker_prepare", session_id = "session", block_id = "origin" }
local function search_request(query)
	return { operation = "picker_search", root = root, query = query, limit = 50 }
end
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
local backend = actions.quick_open_backend
assert(backend({}, origin).count > 0)
assert(backend({}, search_request("")).partial)
backend({}, { operation = "refresh", root = root })
local new = backend({}, search_request("new"))
assert(new.matches[1].path == "new.md" and not new.partial)
refresh_race = true
backend({}, { operation = "refresh", root = root })
expect_newer = true
backend({}, search_request(""))
expect_newer = false

-- A newer failed scan must not discard an older successful scan, even if
-- neither had populated a cache before starting.
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
backend = actions.quick_open_backend
failed_refresh_race = true
assert(backend({}, { operation = "refresh", root = root }).count > 0)
assert(not backend({}, search_request("")).partial)

-- A detached child may fail before it reaches the backend. Expire that
-- marker so a completed snapshot does not stay marked as refreshing.
local real_time, now = os.time, 100
rawset(os, "time", function()
	return now
end)
backend({}, origin)
assert(backend({}, search_request("")).partial)
now = now + 31
assert(not backend({}, search_request("")).partial)
local child_count = #children
backend({}, origin)
assert(#children == child_count + 1, "expired marker must allow another refresh")
rawset(os, "time", real_time)

-- A tight remote deadline must not set the cache for the next viewer menu.
do
	assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper", path = "/registered" })
	local request = {
		operation = "picker_viewers",
		session_id = "session",
		block_id = "origin",
		root = root,
		path = "other.md",
		cross_host = true,
	}
	local probes = path_checks
	local clock = 0
	rawset(os, "time", function()
		local start = clock
		clock = 4
		return start
	end)
	actions.quick_open_backend({}, request)
	rawset(os, "time", real_time)
	assert(menu_env.REX_QUICK_OPEN_VIEWER_PATH == "/registered" and path_checks == probes)
	actions.quick_open_backend({}, request)
	assert(menu_env.REX_QUICK_OPEN_VIEWER_PATH == login_path and path_checks == probes + 1)
end

-- A missing CLI must not prevent viewer discovery or leave a pending refresh.
do
	local setup = dofile("cmd/rex-quick-open/rex/quick_open.lua")
	local probes, count = path_checks, #children
	local menu =
		{ operation = "picker_viewers", root = root, session_id = "session", block_id = "origin", path = "other.md" }
	login_cli = nil
	setup({ helper = "/helper", path = "/server" })
	assert(path_checks == probes)
	for _ = 1, 2 do
		local ok, message = pcall(actions.quick_open_backend, {}, origin)
		assert(not ok and message:find("server PATH", 1, true) and message:find("login shell PATH", 1, true))
	end
	actions.quick_open_backend({}, menu)
	assert(menu_env.REX_QUICK_OPEN_VIEWER_PATH == login_path and path_checks == probes + 1 and #children == count)
	login_cli = "/login/tools/rex"
	setup({ helper = "/helper", path = "/server" })
	actions.quick_open_backend({}, origin)
	assert(children[#children][1] == login_cli and child_env.PATH == login_path)
	actions.quick_open_backend({}, { operation = "refresh", root = root })
	assert(scan_env.PATH == "/server")
	actions.quick_open_backend({}, menu)
	assert(path_checks == probes + 2)
end

-- A slow remote cold scan yields a partial snapshot and detached refresh.
login_path = ""
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper", rex = "rex", path = "/registered" })
slow_scan = true
origin.cross_host = true
local initial = actions.quick_open_backend({}, origin)
origin.cross_host = nil
local refresh_child = children[#children]
assert(initial.count == 0 and refresh_child[7] == "api" and refresh_child[9] == "client.action")
assert(refresh_child[10].action == "quick_open_backend" and refresh_child[10].args.operation == "refresh")
slow_scan = false

-- iOS must navigate on the calling client from the captured origin.
ctx.origin = "palette"
platform = "ios"
client_actions = { { name = "pane.focus.right" } }
local ios = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(launched[#launched].focus and performed[1] == "pane.focus.right")
assert(menu_env.REX_QUICK_OPEN_VIEWER_PATH == "/registered" and options.env == menu_env)
login_path = "/new/tools:/bin"
closed[ios.block_id] = true
ctx.server = nil
local local_ios = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(launched[#launched].focus and performed[2] == "pane.focus.right")
assert(menu_env.REX_QUICK_OPEN_VIEWER_PATH == "/registered" and options.env == menu_env)
closed[local_ios.block_id] = true
platform = "macos"
actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(launched[#launched].focus and #performed == 2, "desktop uses exact server focus")
closed["preview" .. next_id] = true
platform = "ios"
remote_control = false
local opened, focus_error = pcall(actions.quick_open_file, ctx, { path = "src/main.go", viewer = "bat" })
assert(not opened and focus_error:find("Preview opened", 1, true) and focus_error:find("Remote Control", 1, true))
assert(not closed["preview" .. next_id], "permission failure must leave the preview open")
client_actions = {}
local perform_count = #performed
local unsupported = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(unsupported.block_id and #performed == perform_count, "preview opens without an unsupported focus action")

-- A macOS terminal may report its root-owned login wrapper with no cwd.
-- Resolve the wrapper's child on the checkout host, not the client host.
closed["preview" .. next_id] = true
ctx.origin = "cli"
foreground = { path = "/usr/bin/login", user_id = 0, pid = 123 }
local login = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(login.path == "src/main.go" and login_roots == 1)
closed[login.block_id] = true
ctx.server = "remote"
local remote_login = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(remote_login.path == "src/main.go" and login_roots == 2)
foreground = { path = "/usr/bin/another", user_id = 0, pid = 123 }
local unknown, cwd_error = pcall(actions.quick_open_file, ctx, { path = "src/main.go", viewer = "bat" })
assert(not unknown and cwd_error:find("Cannot determine", 1, true) and login_roots == 2)
-- The foreground job can hide its cwd while the shell still reports it.
foreground = { pid = 123, user_id = 1000 }
terminal_child = { cwd = root, user_id = 1000 }
local resolved = actions.quick_open_file(ctx, { path = "src/main.go", action = "path" })
assert(resolved.path == "/remote" .. root .. "/src/main.go")
foreground.user_id = 0
assert(not pcall(actions.quick_open_file, ctx, { path = "src/main.go", action = "path" }))

-- A resumed Codex process may hide its cwd while its parent shell stays at home.
foreground = { name = "codex", pid = 123, user_id = 1000 }
terminal_child = { cwd = shell_home, user_id = 1000 }
local prepare_resume = {
	operation = "picker_prepare",
	mentioned = true,
	session_id = ctx.session_id,
	block_id = ctx.block_id,
}
local resumed = actions.quick_open_backend({}, prepare_resume)
assert(resumed.root == root, "a resumed Codex thread identifies the checkout when the parent shell is at home")
local search_resume = {
	operation = "picker_search",
	mentioned = true,
	root = root,
	limit = 50,
	session_id = ctx.session_id,
	block_id = ctx.block_id,
}
local references = actions.quick_open_backend({}, search_resume)
assert(references.matches[1].title == "Entry point", "mentioned files come from the exact resumed thread")
assert(
	actions.quick_open_file(ctx, { path = "src/main.go", action = "path" }).path == "/remote" .. root .. "/src/main.go"
)
terminal_child.cwd = root
for _, failure in ipairs({ { timed_out = true }, { ok = false, stderr = "failed" }, { ok = true } }) do
	context_failure = failure
	assert(not pcall(actions.quick_open_backend, {}, prepare_resume), "failed context cannot use the parent checkout")
end
context_failure = nil
codex_context = {}
prepare_resume.mentioned = false
assert(actions.quick_open_backend({}, prepare_resume).root == root, "empty context allows the shell checkout")
local refresh_picker = {
	operation = "refresh",
	session_id = ctx.session_id,
	block_id = ctx.block_id,
	picker_id = "picker",
	root = "/previous",
}
assert(actions.quick_open_backend({}, refresh_picker).root == root, "refresh detects a changed checkout")
prepare_resume.mentioned = true
codex_context = { resumed = true }
local missing_thread, thread_error = pcall(actions.quick_open_backend, {}, prepare_resume)
assert(not missing_thread and thread_error:find("resumed Codex checkout", 1, true), "do not guess the checkout")
selected_resume = true
local selected = actions.quick_open_backend({}, prepare_resume)
assert(selected.root == root, "use the thread selected after Codex started")
references = actions.quick_open_backend({}, search_resume)
assert(references.matches[1].title == "Entry point", "search the thread reported by Rex")
ctx.server = nil
local before_open = process_queries
local local_file = actions.quick_open_file(ctx, { path = "src/main.go", action = "path" })
assert(local_file.path == root .. "/src/main.go" and process_queries == before_open + 1)
selected_resume = false
terminal_child = nil
foreground = { cwd = root }
ctx.server = nil
ctx.origin = "palette"
platform = "macos"
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper", rex = "rex", platform = "darwin" })
local before_actions = #launched
local special = "-- [你好] notes.md"
local revealed = actions.quick_open_file(ctx, { path = special, action = "finder" })
assert(revealed.action == "finder" and revealed.path == root .. "/" .. special)
assert(file_actions[#file_actions][1] == "reveal" and file_actions[#file_actions][3] == special)
local copied = actions.quick_open_file(ctx, { path = special, action = "copy-path" })
assert(copied.action == "copy-path" and copied.path == root .. "/" .. special)
assert(file_actions[#file_actions][1] == "clipboard" and file_actions[#file_actions][2] == copied.path)
ctx.server = "remote"
local remote_copy = actions.quick_open_file(ctx, { path = special, action = "copy-path" })
assert(remote_copy.path == "/remote" .. root .. "/" .. special)
assert(file_actions[#file_actions][1] == "clipboard" and file_actions[#file_actions][2] == remote_copy.path)
assert(not pcall(actions.quick_open_file, ctx, { path = special, action = "finder" }))
local path_result = actions.quick_open_file(ctx, { path = special, action = "path" })
assert(path_result.path == remote_copy.path and file_actions[#file_actions][1] == "file-path")
ctx.server = nil
platform = "ios"
assert(not pcall(actions.quick_open_file, ctx, { path = special, action = "copy-path" }))
assert(#launched == before_actions, "File actions must not create a preview")

local viewer_flavor = "com.superlogical.viewer.file"
ctx.origin = "cli"
local missing, missing_error = pcall(actions.quick_open_file, ctx, {})
assert(not missing and missing_error:find("Lua block plugin", 1, true) and #launched == before_actions)
catalog = { creators = {
	{ host_id = "other-host", flavors = { { flavor = picker_flavor } } },
} }
assert(not pcall(actions.quick_open_file, ctx, {}), "picker must run on the checkout host")
catalog.creators[2] = {
	host_id = "host",
	flavors = { { flavor = picker_flavor }, { flavor = viewer_flavor }, { flavor = "com.superlogical.fs.browser" } },
}
local picker_open = actions.quick_open_file(ctx, { query = "hidden", start_line = 1, end_line = 2 })
assert(picker_open.block_id and launched[#launched].layout.block.flavor == picker_flavor)
assert(options.origin == "origin" and options.session_id == "session" and options.query == "hidden")
assert(options.start_line == 1 and options.end_line == 2)
platform = "macos"
assert(actions.quick_open_file(ctx, { path = special }).block_id)
assert(closed[picker_open.block_id], "reopening replaces the previous picker")
assert(options.path == special and options.mac_actions)
ctx.server = "remote"
local previous_remote_calls = remote_calls
assert(actions.quick_open_file(ctx, {}).block_id and remote_calls == previous_remote_calls + 1)
assert(options.remote_copy and not options.mac_actions, "a remote picker copies through the Mac client")
local mentioned = actions.quick_open_mentioned_file(ctx, { query = "guide" })
assert(mentioned.block_id and remote_calls == previous_remote_calls + 2)
assert(options.mentioned and options.query == "guide", "mentioned files use the checkout host's picker")
platform = "ios"
ctx.origin = "palette"
assert(actions.quick_open_file(ctx, {}).block_id and #queued == 0, "missing keyboard action leaves the picker open")
assert(options.mobile == true, "mobile clients pass their platform to the picker")
client_actions = { { name = "client.keyboard.show" } }
assert(actions.quick_open_file(ctx, {}).block_id and queued[1] == "client.keyboard.show")
queue_error = true
ctx.origin = "key"
assert(actions.quick_open_file(ctx, {}).block_id and #queued == 1, "a failed handoff leaves the picker open")
queue_error = false
ctx.origin = "cli"
assert(
	actions.quick_open_file(ctx, {}).block_id and #queued == 1,
	"CLI opens the picker without requesting the keyboard"
)
client_actions = { { name = "client.keyboard.show" }, { name = "session.select" }, { name = "pane.focus.right" } }
remote_control = true
ctx.origin = "api"
local mobile_mentioned = actions.quick_open_mentioned_file(ctx, {})
assert(options.mobile and options.mentioned and server_focus == mobile_mentioned.block_id)
assert(mobile_mentioned.window_id == "picker-window" and selected_tab == mobile_mentioned.block_id)
assert(queued[2] == "client.keyboard.show" and not queued[3])
ctx.server = nil
ctx.origin = "palette"
remote_control = false
local local_picker = actions.quick_open_mentioned_file(ctx, {})
assert(queued_tab == local_picker.block_id, "the calling client can select its own tab with Remote Control off")
assert(queued[3] == "session.select" and queued[4] == "client.keyboard.show")
remote_control = true
local mobile_picker = actions.quick_open_file(ctx, {})
assert(selected_tab == mobile_picker.block_id and server_focus == mobile_picker.block_id)
local launch_request = {
	operation = "picker_launch",
	session_id = "session",
	block_id = "origin",
	root = root,
	path = "src/main.go",
	viewer = "bat",
}
local mobile_preview = actions.quick_open_backend({}, launch_request)
launch_request.operation, launch_request.picker_id = "picker_focus", mobile_picker.block_id
launch_request.preview_id = mobile_preview.block_id
local attempts = #performed
remote_control = true
actions.quick_open_backend({}, launch_request)
assert(performed[attempts + 1] == "session.select" and server_focus == mobile_preview.block_id)
launch_request.preview_id = "stale"
actions.quick_open_backend({}, launch_request)
assert(#performed == attempts + 1, "a stale preview does not change focus")
launch_request.preview_id = mobile_preview.block_id
launch_request.picker_id = local_picker.block_id
server_focus = mobile_picker.block_id
actions.quick_open_backend({}, launch_request)
assert(
	#performed == attempts + 1 and server_focus == mobile_picker.block_id,
	"a stale picker cannot refocus its preview"
)
launch_request.picker_id = mobile_picker.block_id
remote_control = false
server_focus = "origin"
actions.quick_open_backend({}, launch_request)
assert(
	#performed == attempts + 2 and server_focus == mobile_preview.block_id,
	"refusal leaves the preview focused on Rex"
)
client_actions = {}
server_focus = "origin"
actions.quick_open_backend({}, launch_request)
assert(#performed == attempts + 2 and server_focus == mobile_preview.block_id, "unsupported clients keep server focus")
client_actions = { { name = "session.select" } }
remote_control = true
launch_request.preview_id = nil
launch_request.picker_id = local_picker.block_id
server_focus = mobile_picker.block_id
actions.quick_open_backend({}, launch_request)
assert(#performed == attempts + 2 and server_focus == mobile_picker.block_id, "a replaced picker cannot steal focus")
launch_request.picker_id = mobile_picker.block_id
actions.quick_open_backend({}, launch_request)
assert(#performed == attempts + 3 and performed[#performed] == "session.select")
assert(server_focus == "origin" and selected_tab == "origin", "dismissal focuses and selects the originating pane")
closed[mobile_preview.block_id] = true

local reload_picker = actions.quick_open_file(ctx, {})
assert(options.mobile_client_id == "client")
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
local dismiss_reload = {
	operation = "picker_focus",
	session_id = "session",
	block_id = "origin",
	picker_id = reload_picker.block_id,
	mobile_client_id = options.mobile_client_id,
}
actions.quick_open_backend({}, dismiss_reload)
assert(server_focus == "origin" and selected_tab == "origin", "restore the iOS tab after a config reload")
server_focus = "sibling"
dismiss_reload.picker_id = mobile_picker.block_id
actions.quick_open_backend({}, dismiss_reload)
assert(server_focus == "sibling", "a closed picker cannot steal focus after reload")
attempts = #performed
platform = "macos"
local desktop_picker = actions.quick_open_file(ctx, {})
launch_request.picker_id, launch_request.mobile = desktop_picker.block_id, nil
server_focus = "sibling"
actions.quick_open_backend({}, launch_request)
assert(server_focus == "origin" and #performed == attempts, "desktop dismissal restores the original pane")

local request = { operation = "picker_prepare", session_id = "session", block_id = "origin" }
local prepared = actions.quick_open_backend({}, request)
assert(prepared.root == root and prepared.host == "host")
local sibling = actions.quick_open_file({ session_id = "session", block_id = "sibling" }, {})
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
server_focus = "sibling"
actions.quick_open_backend({}, launch_request)
assert(server_focus == "origin", "a desktop picker can restore focus after reload")
local replacement = actions.quick_open_file({ session_id = "session", block_id = "origin" }, {})
assert(
	closed[desktop_picker.block_id] and not closed[replacement.block_id],
	"reopen retires the old picker after reload"
)
assert(not closed[sibling.block_id], "reopen keeps the sibling terminal's picker")
local reloaded_backend = actions.quick_open_backend
local pending = reloaded_backend({}, { operation = "picker_search", root = root, query = "", limit = 50 })
assert(pending.partial and pending.refreshing and pending.count == 2)
local poll = search_request("new")
poll.wait_for_refresh = true
assert(reloaded_backend({}, poll).count == nil, "polling must wait for the complete snapshot")
reloaded_backend({}, { operation = "refresh", root = root })
local reloaded = reloaded_backend({}, poll)
assert(reloaded.matches[1].path == "new.md", "an open picker can search after config reload")
request.operation, request.root, request.path = "picker_viewers", prepared.root, "src/main.go"
local choices = actions.quick_open_backend({}, request).choices
assert(#choices == 3 and choices[1].id == "rex" and choices[2].id == "bat")
assert(choices[3].id == "leaf" and choices[3].reason == "Not installed")
request.operation, request.viewer = "picker_launch", choices[1].id
local native = actions.quick_open_backend({}, request)
assert(native.block_id == "native" and native.viewer == viewer_flavor)
assert(native_request.with == viewer_flavor and native_request.opener == "origin")
assert(native_request.items[1].path == root .. "/src/main.go" and native_request.items[1].kind == "file")
assert(actions.quick_open_backend({}, request).block_id == native.block_id and not closed.native)
closed.native = true
table.remove(catalog.creators[2].flavors, 2)
request.operation = "picker_viewers"
choices = actions.quick_open_backend({}, request).choices
assert(#choices == 2 and choices[1].id == "bat" and choices[2].id == "leaf")
request.operation = "picker_launch"
local available, viewer_error = pcall(actions.quick_open_backend, {}, request)
assert(not available and viewer_error:find("Rex built-in viewer is unavailable", 1, true))
request.viewer = nil
local fallback = actions.quick_open_backend({}, request)
assert(fallback.viewer == "bat" and options.command[4] == "src/main.go")
assert(not video_zoom, "text previews keep their split view")
request.path, request.viewer = "clip.mp4", "timg"
local desktop_video = actions.quick_open_backend({}, request)
assert(desktop_video.viewer == "timg" and not video_zoom)
request.mobile, mobile_video = true, true
local video = actions.quick_open_backend({}, request)
assert(video.viewer == "timg" and video_zoom.block_id == video.block_id and video_zoom.zoom)
local video_context = { session_id = "session", block_id = video.block_id }
assert(not bindings.escape({ session_id = "session", block_id = "origin" }))
assert(not bindings.q({ session_id = "other", block_id = video.block_id }))
assert(bindings.escape(video_context) and closed[video.block_id])
assert(not bindings.escape(video_context), "closed previews no longer handle keys")
video = actions.quick_open_backend({}, request)
video_context.block_id = video.block_id
assert(bindings.q(video_context) and closed[video.block_id])
ctx.origin, platform, remote_control = "palette", "ios", true
client_actions = { { name = "pane.focus.down" } }
local direct_video = actions.quick_open_file(ctx, { path = "clip.mp4", viewer = "timg" })
assert(performed[#performed] == "pane.focus.down" and video_zoom.block_id == direct_video.block_id)

outside_link = "outside.md"
local old_preview_count = #launched
local preview_ok, preview_failure = pcall(actions.quick_open_file, ctx, { path = outside_link, viewer = "bat" })
assert(not preview_ok and preview_failure:find("outside the worktree", 1, true) and #launched == old_preview_count)
local remote_options =
	{ session_id = "session", block_id = "origin", root = root, path = outside_link, remote_copy = true }
remote_options.operation = "picker_viewers"
local blocked = actions.quick_open_backend({}, remote_options)
assert(blocked.preview_error and #blocked.choices == 1 and blocked.choices[1].id == "copy-path")
remote_options.operation, remote_options.file_action = "picker_file_action", "copy-path"
assert(actions.quick_open_backend({}, remote_options).path == root .. "/" .. outside_link)
assert(clipboard_path == root .. "/" .. outside_link and closed.clipboard)
print("Rex action tests passed")

local block_types, timers = {}, {}
local queries, opened_files = {}, {}
local detached = 0
local preview_focus_calls = 0
local dismiss_focus_calls = 0
local attachment_required, session_attached = false, false
local preview_error, on_detach, on_refresh, on_prepare
local picker_root = root
local scan_pending
local hidden = "z/hidden.txt"
rex = {
	block_type = function(spec)
		block_types[spec.name] = spec
	end,
	tui = {
		style = function()
			return function(value)
				return value
			end
		end,
		field = function(options)
			function options:key(event)
				self.last_key = event.key
				self.text = self.text .. (event.text or "")
				return true
			end
			return options
		end,
	},
	call = function(method, request_args)
		if method == "session.detach_block" then
			assert(request_args.session_id == "session" and request_args.block_id == "picker")
			if attachment_required and not session_attached then
				return nil, "stream is not attached to session"
			end
			if on_detach then
				on_detach()
			end
			detached = detached + 1
			return {}
		end
		if method == "session.attach" or method == "session.detach" then
			assert(attachment_required and request_args.session_id == "session")
			session_attached = method == "session.attach"
			return {}
		end
		assert(method == "client.action" and request_args.action == "quick_open_backend")
		local args = request_args.args
		assert(args.session_id == "session" and args.block_id == "origin")
		if args.operation == "picker_prepare" then
			if on_prepare then
				on_prepare()
			end
			return { result = { root = picker_root, host = "host" } }
		end
		if args.operation == "picker_focus" then
			assert(args.picker_id == "picker")
			if args.preview_id then
				preview_focus_calls = preview_focus_calls + 1
				assert(args.preview_id == "preview" and detached == #opened_files)
			else
				dismiss_focus_calls = dismiss_focus_calls + 1
			end
			return { result = {} }
		end
		if args.operation == "picker_forget_mentions" then
			return { result = {} }
		end
		assert(args.root == root)
		if args.operation == "refresh" then
			if on_refresh then
				on_refresh()
			end
			return { result = { root = picker_root, host = "host" } }
		end
		if args.operation == "picker_search" then
			queries[#queries + 1] = args.query
			if scan_pending and args.wait_for_refresh then
				return { result = { refreshing = true } }
			end
			if args.query == "many" then
				local offset = args.offset or 0
				local matches = {}
				for index = offset + 1, math.min(offset + args.limit, 51) do
					matches[#matches + 1] = { path = "file" .. index }
				end
				return { result = { count = 51, matches = matches } }
			end
			local matches = args.query == "hid" and { { path = hidden }, { path = "hid-other.txt" } } or {}
			if args.query == "" then
				matches = { { path = "initial.txt" } }
			end
			return {
				result = {
					count = #matches,
					matches = matches,
					refreshing = scan_pending,
				},
			}
		end
		if args.operation == "picker_viewers" then
			if args.path == "missing.txt" then
				return nil, "file is no longer available"
			end
			return {
				result = {
					choices = {
						{ id = "rex", title = "Rex built-in viewer" },
						{ id = "less", title = "less" },
						{ id = "leaf", title = "leaf", reason = "Not installed" },
					},
				},
			}
		end
		assert(args.operation == "picker_launch")
		if preview_error then
			return nil, "file is no longer available"
		end
		opened_files[#opened_files + 1] = args
		return { result = { path = args.path, block_id = "preview" } }
	end,
}
dofile("cmd/rex-quick-open/rex/rex_quick_open/block.lua")
local block_type = assert(block_types[picker_flavor])
local last_delay
local picker = {
	id = "picker",
	cache = {},
	state = {},
	options = { session_id = "session", origin = "origin", start_line = 2, end_line = 4 },
	after = function(_, delay, callback)
		last_delay = delay
		timers[#timers + 1] = callback
	end,
	redraw = function() end,
}
local selection = block_type.methods.selection.run
local function reopen()
	timers, picker.cache = {}, {}
	block_type.create(picker)
	timers[1]()
end
block_type.create(picker)
assert(last_delay == 0, "opening the picker skips the typing delay")
assert(next(selection(picker)) == nil)
timers[1]()
assert(picker.cache.matches[1].path == "initial.txt")
timers, queries = {}, {}
block_type.key(picker, { key = "h", text = "h" })
block_type.key(picker, { key = "i", text = "i" })
block_type.key(picker, { key = "d", text = "d" })
assert(last_delay > 0 and last_delay <= 0.05, "typing batches rapid input with a short delay")
block_type.key(picker, { key = "enter" })
assert(not picker.cache.menu and #opened_files == 0, "Enter during a pending search must not open a stale result")
for _, timer in ipairs(timers) do
	timer()
end
assert(#queries == 1 and queries[1] == "hid", "only the latest query should reach the index")
block_type.key(picker, { key = "down" })
block_type.key(picker, { key = "enter" })
assert(picker.cache.menu.file.path == "hid-other.txt" and picker.cache.menu.index == 1)
preview_error = true
block_type.key(picker, { key = "enter" })
assert(next(selection(picker)) == nil and picker.cache.menu.status == "file is no longer available")
assert(detached == 0, "a failed preview keeps the picker visible")
preview_error = false
block_type.key(picker, { key = "down" })
block_type.key(picker, { key = "down" })
block_type.key(picker, { key = "enter" })
assert(#opened_files == 0 and picker.cache.menu.status == "Not installed")
block_type.key(picker, { key = "left" })
assert(picker.cache.menu == nil and picker.cache.field.text == "hid" and picker.cache.index == 2)
block_type.key(picker, { key = "up" })
block_type.key(picker, { key = "enter" })
on_detach = function()
	block_type.key(picker, { key = "enter" })
end
block_type.key(picker, { key = "enter" })
on_detach = nil
local picked = selection(picker)
assert(opened_files[1].path == hidden and opened_files[1].viewer == "rex" and picked.path == hidden)
assert(detached == 1 and #opened_files == 1, "repeated Enter while dismissing must open only one preview")
assert(preview_focus_calls == 0 and dismiss_focus_calls == 0, "desktop previews use server focus from launch")
picker.options.mobile = true
picker.options.query = "hid"
reopen()
block_type.key(picker, { key = "enter" })
block_type.key(picker, { key = "down" })
block_type.key(picker, { key = "enter" })
assert(opened_files[2].viewer == "less")
assert(preview_focus_calls == 1, "mobile previews restore focus after dismissal")
picker.options.viewer = "less"
reopen()
block_type.key(picker, { key = "enter" })
assert(picker.cache.menu == nil and opened_files[3].viewer == "less")
assert(picked.host == "host" and picked.worktree == root)
assert(picked.start_line == 2 and picked.end_line == 4)
assert(selection(picker, { path = "injected" }).path == hidden, "a read cannot change the selection")

timers = {}
scan_pending = true
picker.cache = {}
picker.options.query = "hid"
block_type.create(picker)
timers[1]()
assert(picker.cache.status == "2 of 2 matches (refreshing)")
block_type.key(picker, { key = "down" })
timers[2]()
assert(picker.cache.index == 2 and #picker.cache.matches == 2, "polling keeps the current results")
scan_pending = false
timers[3]()
assert(picker.cache.status == "2 of 2 matches" and picker.cache.index == 2)

scan_pending = true
reopen()
picker.cache.matches = { { path = "hid-other.txt" }, { path = "later.txt" } }
block_type.key(picker, { key = "down" })
block_type.key(picker, { key = "up" })
scan_pending = false
timers[2]()
assert(picker.cache.index == 2 and picker.cache.matches[2].path == "hid-other.txt", "keep the first file after sorting")

timers = {}
picker.cache = {}
picker.options.query = "many"
block_type.create(picker)
timers[1]()
assert(picker.cache.matches[1].path == "file1" and #picker.cache.matches == 50)
block_type.key(picker, { key = "pagedown" })
assert(last_delay == 0, "paging skips the typing delay")
timers[2]()
assert(picker.cache.matches[1].path == "file51" and #picker.cache.matches == 1)
block_type.key(picker, { key = "up" })
timers[3]()
assert(picker.cache.matches[picker.cache.index].path == "file50")
picker.options.mobile = false
block_type.key(picker, { key = "esc" })
assert(detached == 4 and dismiss_focus_calls == 1, "Esc dismisses the search and refocuses the desktop origin")
picker.options.mobile = true

timers = {}
picker.cache = {}
picker.options.query, picker.options.viewer = "hid", nil
block_type.create(picker)
timers[1]()
block_type.key(picker, { key = "q", text = "q" })
assert(detached == 4 and picker.cache.field.text == "hidq", "q in search must edit the query")
block_type.key(picker, { key = "ctrl+q" })
assert(detached == 5, "Ctrl+Q dismisses the search screen")

timers = {}
picker.cache = {}
block_type.create(picker)
timers[1]()
block_type.key(picker, { key = "left" })
assert(picker.cache.field.last_key == "left" and detached == 5, "Left in search goes to the field")
block_type.key(picker, { key = "right" })
assert(picker.cache.field.last_key == "right" and detached == 5, "Right in search goes to the field")
block_type.key(picker, { key = "enter" })
assert(picker.cache.menu)
block_type.key(picker, { key = "left" })
assert(not picker.cache.menu and detached == 5 and picker.cache.field.text == "hid")
block_type.key(picker, { key = "enter" })
assert(picker.cache.menu)
block_type.key(picker, { key = "q", text = "q" })
assert(detached == 6, "q in the viewer menu dismisses the picker")
reopen()
block_type.key(picker, { key = "down" })
block_type.key(picker, { key = "enter" })
local focus_before = dismiss_focus_calls
block_type.key(picker, { key = "esc" })
assert(not picker.cache.menu and picker.cache.field.text == "hid" and picker.cache.index == 2)
assert(detached == 6 and dismiss_focus_calls == focus_before, "Esc backs out of the menu without moving focus")
block_type.key(picker, { key = "esc" })
assert(detached == 7 and dismiss_focus_calls == focus_before + 1, "Esc at the top level restores the mobile origin")
reopen()
block_type.key(picker, { key = "enter" })
block_type.key(picker, { key = "ctrl+q" })
assert(detached == 8, "Ctrl+Q in the viewer menu dismisses the picker")
attachment_required = true
reopen()
block_type.key(picker, { key = "esc" })
assert(detached == 9 and not session_attached, "dismissal joins the session only when required")
attachment_required = false

picker.options.path = "missing.txt"
reopen()
assert(picker.cache.path_error == "file is no longer available" and #picker.cache.matches == 2)
block_type.key(picker, { key = "h", text = "h" })
assert(not picker.cache.path_error, "typing clears the initial path error")
picker.options.path = nil

on_prepare = function()
	block_type.key(picker, { key = "esc" })
end
timers, picker.cache = {}, {}
block_type.create(picker)
on_prepare = nil
assert(picker.cache.dismissed and #timers == 0, "closing during prepare cancels the initial search")

reopen()
on_refresh = function()
	block_type.key(picker, { key = "esc" })
end
local timer_count = #timers
block_type.key(picker, { key = "ctrl+r" })
assert(picker.cache.dismissed and #timers == timer_count, "closing during refresh cancels further searches")

reopen()
local before_refresh = #queries
on_refresh = function()
	block_type.key(picker, { key = "q", text = "q" })
	timers[#timers]()
	assert(queries[before_refresh + 1] == "hidq")
end
timer_count = #timers
block_type.key(picker, { key = "ctrl+r" })
assert(#timers == timer_count + 2, "refresh schedules a search against the new inventory")
timers[#timers]()
assert(queries[before_refresh + 2] == "hidq", "refresh uses the latest query")

reopen()
on_refresh = function()
	block_type.key(picker, { key = "enter" })
	assert(not picker.cache.menu, "cannot confirm a stale result during refresh")
end
picker_root = "/different-worktree"
block_type.key(picker, { key = "ctrl+r" })
assert(not picker.cache.field and #picker.cache.matches == 0 and next(selection(picker)) == nil)
picker_root, on_refresh = root, nil

local row_text = {}
local frame = {
	width = 43,
	height = 8,
	print = function(_, _, row, text)
		row_text[row] = text:sub(1, 43)
	end,
	field = function() end,
}
local basename = string.rep("s", 46) .. ".txt"
reopen()
picker.cache.matches =
	{ { path = "first/" .. basename, title = basename }, { path = "second/" .. basename, title = basename } }
block_type.draw(picker, frame)
assert(row_text[3]:find("first/", 1, true) and row_text[4]:find("second/", 1, true))
block_type.key(picker, { key = "enter" })
block_type.draw(picker, frame)
assert(row_text[1]:find("first/", 1, true), "the viewer heading must show the distinguishing directory")

picker.options.mentioned = true
picker.options.query = "hid"
reopen()
assert(block_type.methods.origin.run(picker).origin == "origin")
assert(#picker.cache.matches == 2)
local opens_before = #opened_files
on_prepare = function()
	block_type.key(picker, { key = "enter" })
	assert(not picker.cache.menu, "Enter cannot select while the checkout is being verified")
end
picker_root = "/different-worktree"
block_type.key(picker, { key = "ctrl+r" })
on_prepare = nil
assert(not picker.cache.field and not picker.cache.menu and #picker.cache.matches == 0)
block_type.key(picker, { key = "enter" })
assert(not picker.cache.menu and #opened_files == opens_before)
block_type.draw(picker, frame)
assert(row_text[2]:find("Reopen Quick Open", 1, true) and row_text[8]:find("Close", 1, true))
local before_dismissal = detached
block_type.key(picker, { key = "ctrl+q" })
assert(detached == before_dismissal + 1, "an invalidated picker can still be dismissed")
print("Rex picker block tests passed")
