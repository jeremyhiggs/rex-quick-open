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
			if argv[1] == "/server/rex" then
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
assert(dofile("cmd/rex-quick-open/rex/rex_quick_open/actions.lua"))({
	helper = "/helper",
	rex = "/server/rex",
	path = "/server",
})
local ctx = { session_id = "session", block_id = "origin", client_id = "client" }
local first = actions.quick_open_file(ctx, { path = "other.md", viewer = "bat" })
assert(menu_env.REX_QUICK_OPEN_VIEWER_PATH == "/server" and options.env == menu_env)
assert(first.block_id == "preview1" and first.path == "other.md")
assert(launched[1].layout.block.label == "Quick Open File — other.md")
assert(options.shell == "none" and options.command[4] == "other.md")
assert(options.exit.on_completion == true, "preview must close when the viewer exits")
assert(launched[1].focus and #performed == 0, "CLI callers use exact server focus")
local second = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(menu_env == options.env and menu_env.REX_QUICK_OPEN_VIEWER_PATH == "/server")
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
assert(dofile("cmd/rex-quick-open/rex/rex_quick_open/actions.lua"))({
	helper = "/helper",
	rex = "/server/rex",
	path = "/server",
})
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
assert(dofile("cmd/rex-quick-open/rex/rex_quick_open/actions.lua"))({
	helper = "/helper",
	rex = "/server/rex",
	path = "/server",
})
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

-- A missing CLI must not prevent viewer discovery or leave a pending refresh.
do
	local setup = dofile("cmd/rex-quick-open/rex/rex_quick_open/actions.lua")
	local count = #children
	local menu =
		{ operation = "picker_viewers", root = root, session_id = "session", block_id = "origin", path = "other.md" }
	setup({ helper = "/helper", path = "/server" })
	for _ = 1, 2 do
		local ok, message = pcall(actions.quick_open_backend, {}, origin)
		assert(not ok and message:find("server PATH", 1, true))
	end
	actions.quick_open_backend({}, menu)
	assert(menu_env.REX_QUICK_OPEN_VIEWER_PATH == "/server" and #children == count)
	setup({ helper = "/helper", path = "/server", rex = "/server/rex" })
	actions.quick_open_backend({}, origin)
	assert(children[#children][1] == "/server/rex" and child_env.PATH == "/server")
	actions.quick_open_backend({}, { operation = "refresh", root = root })
	assert(scan_env.PATH == "/server")
end

-- A slow remote cold scan yields a partial snapshot and detached refresh.
assert(dofile("cmd/rex-quick-open/rex/rex_quick_open/actions.lua"))({
	helper = "/helper",
	rex = "rex",
	path = "/registered",
})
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
assert(dofile("cmd/rex-quick-open/rex/rex_quick_open/actions.lua"))({
	helper = "/helper",
	rex = "rex",
	platform = "darwin",
})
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
assert(dofile("cmd/rex-quick-open/rex/rex_quick_open/actions.lua"))({
	helper = "/helper",
	rex = "/server/rex",
	path = "/server",
})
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
assert(dofile("cmd/rex-quick-open/rex/rex_quick_open/actions.lua"))({
	helper = "/helper",
	rex = "/server/rex",
	path = "/server",
})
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
assert(not bindings.q, "Quick Open must leave plain q to the focused application")
local close_video = bindings["ctrl+q"]
assert(not close_video({ session_id = "session", block_id = "origin" }))
assert(not close_video({ session_id = "other", block_id = video.block_id }))
assert(bindings.escape(video_context) and closed[video.block_id])
assert(not bindings.escape(video_context), "closed previews no longer handle keys")
video = actions.quick_open_backend({}, request)
video_context.block_id = video.block_id
assert(close_video(video_context) and closed[video.block_id])
assert(not close_video(video_context), "Ctrl+Q falls through after the video closes")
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
