-- Test the native picker action with a fake Rex API.
local actions, prompts, launched = {}, {}, {}
local root = "/worktree"
local files = "other.md\0src/main.go\0"
local next_id = 0
local prompt_count = 0
local current = "origin"
local options
local closed = {}
local large_repo = false
local file_pickers = {}
local children = {}
local no_worktree = false
local remote_calls = 0
local viewer_checks = 0
local file_actions, viewer_pickers = {}, {}
local close_race, slow_scan, refresh_race = false, false, false
local failed_refresh_race, fail_next_refresh = false, false
local expect_newer = false
local platform = "macos"
local performed = {}
local remote_control = true
local foreground = { cwd = root }
local login_roots = 0
local function response(stdout)
	return { ok = true, stdout = stdout }
end
rex = {
	action = function(a)
		actions[a.name] = a.run
	end,
	exec = setmetatable({}, {
		__call = function(_, argv, opts)
			local operation = argv[2]
			if operation == "--autostart=false" then
				assert(argv[3] == "whoami" and opts.env.REX_SERVER == false)
				return response({ endpoint = "unix:///local/rex.sock" })
			end
			if operation == "root" then
				if foreground.path == "/usr/bin/login" then
					assert(argv[3] == "--login-pid" and argv[4] == "123")
					login_roots = login_roots + 1
				end
				return response(no_worktree and { not_worktree = true } or { root = root })
			end
			assert(not no_worktree, "must not search or scan outside a checkout")
			if operation == "scan" then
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
				if large_repo then
					if argv[3] == "hidden" then
						return response({
							count = 1,
							matches = { { title = "hidden.txt", directory = "z", path = "z/hidden.txt" } },
						})
					end
					assert(argv[3] == "")
					local matches = {}
					assert(argv[4] == "1998")
					for i = 1, 1998 do
						matches[i] = { title = "file" .. i, directory = "src", path = "src/file" .. i }
					end
					return response({ count = 2001, matches = matches })
				end
				return response({
					count = 2,
					matches = {
						{ title = "other.md", directory = ".", path = "other.md" },
						{ title = "main.go", directory = "src", path = "src/main.go" },
					},
				})
			end
			if operation == "viewers" then
				viewer_checks = viewer_checks + 1
				return response({
					{ id = "bat", title = "bat", available = true },
					{ id = "leaf", title = "leaf", available = false, reason = "Not installed" },
				})
			end
			if operation == "file-path" or operation == "reveal" then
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
			call = function(method, args)
				assert(method == "client.action" and args.action == "quick_open_backend")
				remote_calls = remote_calls + 1
				return { result = actions.quick_open_backend({}, args.args) }
			end,
		}
	end,
	call = function(method, args)
		if method == "client.inspect" then
			assert(args.client_id == "client")
			return { client = { info = { platform = platform }, principal = { transport = "unix" } } }
		end
		if method == "client.perform" then
			assert(args.client_id == "client" and args.block_id == "origin" and args.session_id == "session")
			performed[#performed + 1] = args.action
			if not remote_control then
				return nil, "Turn on Remote Control in Settings"
			end
			return {}
		end
		if method == "com.superlogical.terminal.process" then
			assert(args.block_id == "origin")
			return { foreground = foreground }
		end
		if method == "server.status" then
			return { listeners = { { primary = true, endpoint = "unix:///sample/rex.sock" } } }
		end
		if method == "block.close" then
			assert(args.block_id == "preview1" or close_race)
			closed[args.block_id] = true
			if close_race then
				return nil, "block not found"
			end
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
			return {}
		end,
		new_split = function(args)
			assert(args.anchor_id == "origin" and args.direction == "horizontal" and args.side == "after")
			options = args.layout.block.options
			next_id = next_id + 1
			launched[#launched + 1] = args
			return { block_ids = { "preview" .. next_id } }
		end,
	},
	ui = {
		pick = function(args)
			prompt_count = prompt_count + 1
			if args.title == "Open with…" then
				viewer_pickers[#viewer_pickers + 1] = args.items
				assert(args.items[1].id == "back")
				assert(args.items[3].detail == "Not installed")
				assert(args.items[3].subtitle == nil, "unavailability should only be shown once")
				assert(args.items[2].detail == nil)
			else
				file_pickers[#file_pickers + 1] = args
			end
			current = "wrong" -- Focus changes must not affect the captured origin.
			local selected = table.remove(prompts, 1)
			if selected == "cancel" then
				return nil, "cancelled"
			end
			return selected
		end,
	},
}
rex.exec.start = function(argv, opts)
	assert(opts.detach)
	children[#children + 1] = argv
	return {}
end
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
local ctx = { session_id = "session", block_id = current, client_id = "client" }
prompts = { "1", "leaf", "bat" }
local first = actions.quick_open_file(ctx, {})
assert(first.block_id == "preview1" and first.path == "other.md")
assert(launched[1].layout.block.label == "Quick Open File — other.md")
assert(prompt_count == 3 and #launched == 1)
assert(options.shell == "none" and options.command[4] == "other.md")
assert(options.exit.on_completion == true, "preview must close when the viewer exits")
assert(launched[1].focus and #performed == 0, "CLI callers use exact server focus")
assert(viewer_checks == 2, "interactive selection must revalidate at launch")
local second = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(second.block_id == "preview2" and #launched == 2)
assert(viewer_checks == 3, "explicit viewer must be validated only at launch")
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
large_repo = true
for i = 1, 1999 do
	files = files .. "src/file" .. i .. "\0"
end
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
file_pickers = {}
prompts = { { text = "hidden" }, "1", "bat" }
local large = actions.quick_open_file(ctx, {})
assert(large.path == "z/hidden.txt", "a query can find files outside the first page")
assert(#file_pickers == 2 and #file_pickers[1].items == 2000)
assert(file_pickers[1].allow_other and file_pickers[1].title:find("1998 of 2001", 1, true))
assert(file_pickers[2].items[2].title == "hidden.txt")
assert(file_pickers[1].items[1].id == "back")
-- Back returns to the previous file results, retaining the full-worktree query.
closed[large.block_id] = true
file_pickers = {}
prompts = { { text = "hidden" }, "1", "back", "1", "bat" }
local reopened = actions.quick_open_file(ctx, {})
assert(reopened.path == "z/hidden.txt" and #file_pickers == 3)
assert(file_pickers[3].items[2].title == "hidden.txt")
assert(#launched == 5, "Back must not launch a preview")
prompts = { "back" }
assert(actions.quick_open_file(ctx, {}) == nil)
local back = children[#children]
assert(back[5] == "-C" and back[6] == ctx.client_id and back[9]:find("client.palette.toggle", 1, true))
assert(#launched == 5, "Back to palette must not launch a preview")
-- A folder outside Git is not an empty worktree or a Git error. Palette users
-- can go back or quit. The CLI returns an error with no prompt.
no_worktree = true
ctx.origin = "palette"
file_pickers = {}
prompts = { "back" }
assert(actions.quick_open_file(ctx, {}) == nil)
assert(file_pickers[1].title == "Not a Git worktree" and #file_pickers[1].items == 1)
assert(file_pickers[1].items[1].id == "back")
assert(children[#children][9]:find("client.palette.toggle", 1, true))
ctx.server = "remote"
prompts = { "cancel" }
assert(actions.quick_open_file(ctx, {}) == nil and remote_calls == 1)
assert(file_pickers[2].title == "Not a Git worktree")
ctx.origin = "cli"
local ok, err = pcall(actions.quick_open_file, ctx, { path = "src/main.go", viewer = "bat" })
assert(not ok and err:find("Not a Git worktree", 1, true))
assert(#file_pickers == 2 and #launched == 5 and remote_calls == 2)
-- A named remote viewer needs prepare and launch RPCs. Launch checks
-- that the viewer works on the host before it opens or reuses the pane.
no_worktree = false
closed[reopened.block_id] = true
local checks = viewer_checks
local remote = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(remote.path == "src/main.go" and remote.viewer == "bat")
assert(remote_calls == 4 and viewer_checks == checks + 1 and #launched == 6)
close_race = true
local race = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(race.block_id == "preview7" and closed[remote.block_id], "already-closed preview is successful cleanup")
close_race = false
no_worktree = true
ctx.origin = "palette"
prompts = { "back" }
assert(actions.quick_open_file(ctx, {}) == nil)
assert(children[#children][4] == "unix:///local/rex.sock", "remote Back must reopen the local client palette")

-- Show tracked files first on a cold start. A full search waits for the rest
-- of the files so it does not miss matches.
no_worktree = false
large_repo = false
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
local backend = actions.quick_open_backend
local prepared = backend({}, { operation = "prepare", cwd = root, cross_host = true })
assert(prepared.count > 0)
local new = backend({}, { operation = "search", root = root, query = "new", cross_host = true })
assert(new.matches[1].path == "new.md" and not new.partial)
refresh_race = true
backend({}, { operation = "refresh", root = root })
expect_newer = true
backend({}, { operation = "search", root = root, query = "" })
expect_newer = false

-- A newer failed scan must not discard an older successful scan, even if
-- neither had populated a cache before starting.
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
backend = actions.quick_open_backend
failed_refresh_race = true
assert(backend({}, { operation = "refresh", root = root }).count > 0)
assert(not backend({}, { operation = "search", root = root, query = "" }).partial)

-- A detached child may fail before it reaches the backend. Expire that
-- marker so a completed snapshot does not stay marked as refreshing.
local real_time, now = os.time, 100
rawset(os, "time", function()
	return now
end)
backend({}, { operation = "prepare", cwd = root })
assert(backend({}, { operation = "search", root = root, query = "" }).partial)
now = now + 31
assert(not backend({}, { operation = "search", root = root, query = "" }).partial)
local child_count = #children
backend({}, { operation = "prepare", cwd = root })
assert(#children == child_count + 1, "expired marker must allow another refresh")
rawset(os, "time", real_time)

-- A slow remote cold scan yields a partial snapshot and detached refresh.
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper" })
slow_scan = true
local initial = actions.quick_open_backend({}, { operation = "prepare", cwd = root, cross_host = true })
local refresh_child = children[#children]
assert(initial.count == 0 and refresh_child[7] == "api" and refresh_child[9] == "client.action")
assert(refresh_child[10].action == "quick_open_backend" and refresh_child[10].args.operation == "refresh")
slow_scan = false

-- iOS must navigate on the calling client from the captured origin.
ctx.origin = "palette"
platform = "ios"
local ios = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(launched[#launched].focus and performed[1] == "pane.focus.right")
closed[ios.block_id] = true
ctx.server = nil
local local_ios = actions.quick_open_file(ctx, { path = "src/main.go", viewer = "bat" })
assert(launched[#launched].focus and performed[2] == "pane.focus.right")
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
foreground = { cwd = root }
ctx.server = nil
ctx.origin = "palette"
platform = "macos"
assert(dofile("cmd/rex-quick-open/rex/quick_open.lua"))({ helper = "/helper", platform = "darwin" })
local before_actions = #launched
local special = "-- [你好] notes.md"
prompts = { "finder" }
local revealed = actions.quick_open_file(ctx, { path = special })
assert(revealed.action == "finder" and revealed.path == root .. "/" .. special)
assert(file_actions[#file_actions][1] == "reveal" and file_actions[#file_actions][3] == special)
prompts = { "copy-path" }
local copied = actions.quick_open_file(ctx, { path = special })
assert(copied.action == "copy-path" and copied.path == root .. "/" .. special)
assert(file_actions[#file_actions][1] == "clipboard" and file_actions[#file_actions][2] == copied.path)
ctx.server = "remote"
prompts = { "finder", "copy-path" }
local remote_copy = actions.quick_open_file(ctx, { path = special })
assert(remote_copy.path == "/remote" .. root .. "/" .. special)
assert(file_actions[#file_actions][1] == "clipboard" and file_actions[#file_actions][2] == remote_copy.path)
local remote_items = viewer_pickers[#viewer_pickers]
assert(remote_items[#remote_items - 1].detail == "File is on another host")
assert(not pcall(actions.quick_open_file, ctx, { path = special, action = "finder" }))
local path_result = actions.quick_open_file(ctx, { path = special, action = "path" })
assert(path_result.path == remote_copy.path and file_actions[#file_actions][1] == "file-path")
ctx.server = nil
platform = "ios"
prompts = { "copy-path", "cancel" }
assert(actions.quick_open_file(ctx, { path = special }) == nil)
local ios_items = viewer_pickers[#viewer_pickers]
assert(ios_items[#ios_items].detail == "Clipboard access needs a local Mac")
assert(ios_items[#ios_items - 1].id == "leaf")
assert(not pcall(actions.quick_open_file, ctx, { path = special, action = "copy-path" }))
assert(#launched == before_actions, "File actions must not create a preview")
print("Rex action tests passed")
