return function(config)
	local helper = assert(config.helper, "Quick Open requires the installed helper path")
	local rex_cli = config.rex
	local env = config.path and { PATH = config.path } or nil
	local terminal = "com.superlogical.terminal"
	local picker = "com.github.jeremyhiggs.quick-open.picker"
	local file_viewer = "com.superlogical.viewer.file"
	local file_browser = "com.superlogical.fs.browser"
	local cache, previews, refreshing = {}, {}, {}
	local pickers = {}
	local video_panes = {}
	local generation = 0
	local timed_out = "Quick Open host request timed out"

	local function checked(value, err)
		if value == nil then
			error(err or "Quick Open request failed", 0)
		end
		return value
	end

	-- Viewers and the Rex CLI share one login shell lookup per config load.
	local cached_env, login_error
	local function viewer_environment(deadline)
		if cached_env then
			return cached_env
		end
		local environment = { PATH = config.path, REX_QUICK_OPEN_VIEWER_PATH = config.path }
		if deadline and deadline - os.time() < 3 then
			return environment
		end
		local result, err = rex.exec({ helper, "viewer-path", "--json" }, { timeout = 3, text = false })
		local login = result and result.ok and not result.timed_out and rex.json.decode(result.stdout)
		if login and login.path then
			environment.REX_QUICK_OPEN_VIEWER_PATH = login.path
			if not rex_cli and login.rex and login.rex:sub(1, 1) == "/" then
				rex_cli = login.rex
				env = { PATH = login.path }
				environment.PATH = login.path
			end
		else
			login_error = err
				or (result and result.timed_out and "Login shell timed out.")
				or "Could not read the login shell PATH."
		end
		cached_env = environment
		return environment
	end

	local function require_cli(deadline)
		if not rex_cli then
			viewer_environment(deadline)
			if not cached_env then
				error(timed_out, 0)
			end
			if not rex_cli then
				local reason = login_error or "The login shell PATH also lacks rex."
				error(
					"Cannot find the Rex CLI on the server PATH. "
						.. reason
						.. " Add rex to PATH and run rex config reload.",
					0
				)
			end
		end
		return rex_cli
	end

	local function preview_label(path)
		local prefix = "Quick Open File — "
		path = path:gsub("[%z\1-\31\127]", "�")
		-- Rex limits labels to 128 characters. Bound bytes conservatively,
		-- keeping the filename and never cutting a UTF-8 character in half.
		if #prefix + #path > 128 then
			local first = #path - (128 - #prefix - #"…") + 1
			while path:byte(first) and path:byte(first) >= 128 and path:byte(first) < 192 do
				first = first + 1
			end
			path = "…" .. path:sub(first)
		end
		return prefix .. path
	end

	local function command_result(argv, stdin, deadline, environment)
		local timeout = deadline and deadline - os.time() or 25
		if timeout <= 0 then
			return nil, timed_out
		end
		table.insert(argv, 1, helper)
		local result, err = rex.exec(argv, { stdin = stdin, timeout = timeout, text = false, env = environment or env })
		if not result then
			return nil, err or "Quick Open helper failed"
		end
		if result.timed_out then
			return nil, timed_out
		end
		if not result.ok then
			return nil, result.stderr ~= "" and result.stderr or "Quick Open helper failed"
		end
		return result.stdout
	end

	local function command(argv, stdin, deadline, environment)
		return checked(command_result(argv, stdin, deadline, environment))
	end

	local function decode(argv, stdin, deadline, environment)
		return checked(rex.json.decode(command(argv, stdin, deadline, environment)))
	end

	local function scan(root, kind, deadline)
		return command_result({ "scan", root, kind }, nil, deadline)
	end

	local function snapshot(root, files, complete, revision)
		local _, count = files:gsub("%z", "")
		local item = { files = files, count = count, complete = complete, revision = revision or 0 }
		cache[root] = item
		return item
	end

	local function refresh(root, deadline)
		generation = generation + 1
		local marker = { started = os.time(), revision = generation }
		refreshing[root] = marker
		-- Run ls-files once for both kinds of files. This gives Git the full
		-- helper timeout without running past the backend's time limit.
		local files, err = scan(root, "all", deadline)
		if refreshing[root] == marker then
			refreshing[root] = nil
		end
		if not files then
			return nil, err
		end
		-- A successful scan is useful until a newer scan actually completes.
		-- Do not discard it just because another refresh is pending or failed.
		if not cache[root] or cache[root].revision < marker.revision then
			return snapshot(root, files, true, marker.revision)
		end
		return cache[root]
	end

	local function active_refresh(root)
		local marker = refreshing[root]
		if marker and os.time() - marker.started >= 30 then
			refreshing[root] = nil
			return false
		end
		return marker ~= nil
	end

	local function primary_endpoint()
		local status = checked(rex.call("server.status", {}))
		for _, listener in ipairs(status.listeners or {}) do
			if listener.primary then
				return listener.endpoint
			end
		end
	end

	-- The short-lived child invokes a separate server action. It updates the
	-- same in-memory cache while the picker stays responsive.
	local function start_refresh(root, deadline)
		if active_refresh(root) then
			return true
		end
		local endpoint = primary_endpoint()
		if not endpoint then
			return false
		end
		local cli = require_cli(deadline)
		local marker = { started = os.time() }
		refreshing[root] = marker
		local args =
			checked(rex.json.encode({ action = "quick_open_backend", args = { operation = "refresh", root = root } }))
		local child = rex.exec.start({
			cli,
			"--autostart=false",
			"-S",
			endpoint,
			"--timeout",
			"30s",
			"api",
			"call",
			"client.action",
			args,
		}, {
			detach = true,
			env = env,
			stdout = false,
			stderr = false,
			timeout = 30,
		})
		if not child and refreshing[root] == marker then
			refreshing[root] = nil
		end
		return child ~= nil
	end

	local function refresh_for_request(root, deadline)
		local item, err = refresh(root, deadline)
		if not item then
			if err == timed_out and deadline then
				if start_refresh(root, deadline) then
					error("Refresh continues in the background; reopen Quick Open when ready", 0)
				end
				error("Refresh timed out and could not restart; retry Quick Open", 0)
			end
			error(err, 0)
		end
		return item
	end

	local function terminal_location(session, origin)
		local process =
			checked(rex.call(terminal .. ".process", { session_id = session, block_id = origin, args = {} }))
		local foreground = process.foreground
		local codex = foreground
			and foreground.name == "codex"
			and foreground.pid
			and { pid = foreground.pid, needs_cwd = not foreground.cwd }
		if foreground and foreground.cwd then
			return { cwd = foreground.cwd }, codex
		end
		if foreground and foreground.path == "/usr/bin/login" and foreground.user_id == 0 then
			return { login_pid = foreground.pid }
		end
		local child = process.child
		if
			child
			and child.cwd
			and (not foreground or not foreground.user_id or foreground.user_id == child.user_id)
		then
			return { cwd = child.cwd }, codex
		end
		if codex then
			return {}, codex
		end
		error("Cannot determine the originating pane's working directory", 0)
	end

	local function codex_thread(session, origin, pid)
		local resumed = rex.call(terminal .. ".program_resume_records", {
			session_id = session,
			block_id = origin,
			args = {},
		})
		local thread
		for _, record in ipairs(resumed and resumed.records or {}) do
			if record.program == "codex" and record.owner and record.owner.pid == pid then
				local command = record.reported_command or record.command
				if command and command[2] == "resume" and command[3] then
					if record.chosen then
						return command[3], true
					end
					thread = thread or command[3]
				end
			end
		end
		return thread, false
	end

	local function local_host(session, origin)
		local info = rex.session.describe_block({ session_id = session, block_id = origin })
		local status = rex.call("server.status", {})
		if info and info.block and status and info.block.host_id == status.host_id then
			return status.host_id, info.block
		end
		error("Quick Open needs a terminal on the checkout host", 0)
	end

	local function has_flavor(host, flavor)
		local catalog = rex.call("block_creator.list", {})
		for _, creator in ipairs(catalog and catalog.creators or {}) do
			if creator.host_id == host and not creator.availability then
				for _, item in ipairs(creator.flavors or {}) do
					if item.flavor == flavor then
						return true
					end
				end
			end
		end
		return false
	end

	local function worktree(args, deadline)
		return decode(
			args.login_pid and { "root", "--login-pid", tostring(args.login_pid) } or { "root", args.cwd },
			nil,
			deadline
		)
	end

	local function resolve_checkout(args, deadline)
		local session, origin = args.session_id, args.block_id
		local host = local_host(session, origin)
		local location, codex = terminal_location(session, origin)
		local thread, chosen
		if codex and (args.mentioned or codex.needs_cwd) then
			thread, chosen = codex_thread(session, origin, codex.pid)
		end
		if codex and codex.needs_cwd then
			local helper_args = { "codex-context", tostring(codex.pid) }
			if chosen and location.cwd then
				helper_args[3], helper_args[4] = thread, location.cwd
			end
			local context = decode(helper_args, nil, deadline)
			if context.resumed then
				checked(context.cwd, "Cannot determine the resumed Codex checkout")
			end
			location.cwd = context.cwd or location.cwd
			thread = context.thread or thread
			checked(location.cwd, "Cannot determine the originating pane's working directory")
		end
		return { worktree = worktree(location, deadline), cwd = location.cwd, thread = thread, host = host }
	end

	local function prepare_inventory(root, deadline)
		if not cache[root] then
			local tracked, err = scan(root, "tracked", deadline)
			if not tracked and err ~= timed_out then
				error(err, 0)
			end
			local other
			if tracked == "" then
				other, err = scan(root, "untracked", deadline)
				if not other and err ~= timed_out then
					error(err, 0)
				end
			end
			-- Another picker may have filled the cache while this one waited.
			if not cache[root] then
				snapshot(root, (tracked or "") .. (other or ""), other ~= nil)
			end
		end
		start_refresh(root, deadline)
		return cache[root].count
	end

	local function capture_output(session, origin)
		local function read(method, args)
			return checked(
				rex.call(terminal .. "." .. method, { session_id = session, block_id = origin, args = args })
			)
		end
		local capture = read("format", { format = "html", trim = true, unwrap = true, max_bytes = 240 * 1024 })
		local parts, offset = { capture.content }, #capture.content
		if capture.id then
			local chunk
			repeat
				chunk = read("blob_read", { id = capture.id, offset = offset, max_bytes = 240 * 1024 })
				if chunk.data == "" and not chunk.eof then
					error("Rex could not finish reading the terminal output", 0)
				end
				parts[#parts + 1] = chunk.data
				offset = offset + #chunk.data
			until chunk.eof
		end
		return table.concat(parts)
	end

	local function prepare_mentions(args, pane, deadline)
		local root = pane.worktree.root
		local session, origin, id = args.session_id, args.block_id, args.picker_id
		local output = capture_output(session, origin)
		local references = command({ "mentions", root, pane.cwd or root, pane.thread }, output, deadline)
		local key = session .. ":" .. origin
		local owner = pickers[key]
		if
			id
			and (not owner or owner.id == id)
			and rex.session.describe_block({ session_id = session, block_id = id })
		then
			owner = pickers[key] or { id = id }
			if owner.id == id then
				owner.references, owner.mention_root = references, root
				pickers[key] = owner
			end
		end
		return references
	end

	local function prepare_picker(args, deadline)
		local pane = resolve_checkout(args, deadline)
		local result = pane.worktree
		result.host = pane.host
		if result.not_worktree then
			return result
		end
		if args.mentioned then
			return result, prepare_mentions(args, pane, deadline)
		end
		result.count = prepare_inventory(checked(result.root, "Cannot determine Git worktree"), deadline)
		return result
	end

	local function file_helper(operation, linked)
		if not linked then
			return operation
		end
		if operation == "file-path" or operation == "preview-path" then
			return "linked-path"
		end
		return "linked-" .. operation
	end

	local function viewer_menu(root, path, viewer, deadline, linked)
		local environment = viewer_environment(deadline)
		local argv = { file_helper("viewer-menu", linked), root, path, viewer }
		return decode(argv, nil, deadline, environment), environment
	end

	local function terminal_preview(root, path, viewer, deadline, linked)
		local menu, viewer_env = viewer_menu(root, path, viewer, deadline, linked)
		if menu.preview_error then
			error(menu.preview_error, 0)
		end
		for _, item in ipairs(menu.choices or {}) do
			if item.available and (not viewer or viewer == item.id) then
				local block = {
					flavor = terminal .. ".shell",
					label = preview_label(path),
					options = {
						command = { helper, file_helper("preview", linked), root, path, item.id },
						cwd = root,
						shell = "none",
						env = viewer_env,
						exit = { on_completion = true },
					},
				}
				return block, item.id
			end
		end
		error("Viewer is unavailable or incompatible", 0)
	end

	local function split(session, origin, block, full_width)
		return rex.session.new_split({
			session_id = session,
			anchor_id = origin,
			direction = full_width and "vertical" or "horizontal",
			side = "after",
			focus = true,
			layout = { block = block },
		})
	end

	local function graphics_viewer(viewer)
		return viewer == "timg" or viewer == "icat"
	end

	local function focus_action(graphics)
		return graphics and "pane.focus.down" or "pane.focus.right"
	end

	local function focus_client(client_id, action, session, block, timeout, args)
		return rex.client.perform({
			client_id = client_id,
			action = action,
			args = args,
			session_id = session,
			block_id = block,
			timeout_ms = timeout,
		})
	end

	local function select_client_window(client_id, session, block, window)
		return focus_client(
			client_id,
			"session.select",
			session,
			block,
			1500,
			{ session_id = session, window_id = window }
		)
	end

	local function supports(client, name)
		for _, action in ipairs(client and client.actions or {}) do
			if action.name == name then
				return true
			end
		end
		return false
	end

	local function launch(args, deadline)
		local origin, session, root, path = args.block_id, args.session_id, args.root, args.path
		local host = local_host(session, origin)
		local viewer = args.viewer
		local current, native_error
		if viewer == "rex" or not viewer then
			local file = decode({ file_helper("preview-path", args.linked), root, path }, nil, deadline)
			if has_flavor(host, file_viewer) then
				local opened
				opened, native_error = rex.call("session.open_items", {
					session_id = session,
					opener = origin,
					direction = "horizontal",
					with = file_viewer,
					items = { { kind = "file", path = file.path } },
				})
				if opened and type(opened.block_id) == "string" then
					current, viewer = opened.block_id, opened.flavor
					rex.session.set_block_label({
						session_id = session,
						block_id = current,
						label = preview_label(path),
					})
				end
			end
		end
		if not current then
			if viewer == "rex" then
				error(native_error or "Rex built-in viewer is unavailable or incompatible", 0)
			end
			local block
			block, viewer = terminal_preview(root, path, viewer, deadline, args.linked)
			local full_width = args.mobile and graphics_viewer(viewer)
			current = checked(split(session, origin, block, full_width)).block_ids[1]
			if full_width then
				rex.call("session.zoom_block", { session_id = session, block_id = current, zoom = true })
			end
		end
		local key = session .. ":" .. origin
		local old = previews[key]
		previews[key] = current
		if viewer == "timg" then
			video_panes[current] = session
		end
		if old and old ~= current then
			if rex.session.describe_block({ session_id = session, block_id = old }) then
				local closed, err = rex.call("block.close", { session_id = session, block_id = old })
				if not closed then
					-- The old viewer can exit between describe and close.
					local exists, absent = rex.session.describe_block({ session_id = session, block_id = old })
					if exists or not absent or not absent:lower():find("not found", 1, true) then
						error(err or "Could not close previous preview", 0)
					end
				end
			end
			video_panes[old] = nil
		end
		return { block_id = current, origin = origin, path = path, viewer = viewer }
	end

	local function close_video(ctx)
		local session, block = ctx.session_id, ctx.block_id
		if not session or not block or video_panes[block] ~= session then
			return false
		end
		local closed = rex.call("block.close", { session_id = session, block_id = block })
		if closed then
			video_panes[block] = nil
		end
		return closed ~= nil and closed ~= false
	end

	rex.bind("escape", close_video)
	rex.bind("q", close_video)

	local function existing_pickers(session, origin, host)
		local previous = {}
		local result = rex.call("session.list_blocks", { session_id = session })
		for _, block in ipairs(result and result.blocks or {}) do
			if block.flavor == picker and block.host_id == host and not block.availability then
				local owner = rex.call("block.method", {
					session_id = session,
					block_id = block.block_id,
					method = "origin",
				})
				if owner and owner.origin == origin then
					previous[block.block_id] = true
				end
			end
		end
		return previous
	end

	local function open_picker(args)
		local session, origin = args.session_id, args.block_id
		local host, anchor = local_host(session, origin)
		local window = checked(anchor.window_id, "Quick Open needs a terminal in a window")
		if not has_flavor(host, picker) then
			error("Quick Open needs its Rex Lua block plugin. Run rex-quick-open register on the checkout host.", 0)
		end
		local key = session .. ":" .. origin
		-- The Lua config can reload while detached picker blocks still exist.
		local old = not pickers[key] and existing_pickers(session, origin, host) or {}
		local block = {
			flavor = picker,
			label = args.mentioned and "Quick Open Mentioned File" or "Quick Open File",
			options = {
				session_id = session,
				origin = origin,
				query = args.query,
				mentioned = args.mentioned,
				path = args.path,
				viewer = args.viewer,
				start_line = args.start_line,
				end_line = args.end_line,
				mac_actions = args.mac_actions,
				remote_copy = args.remote_copy and has_flavor(host, file_browser) or nil,
				mobile = args.mobile,
				mobile_client_id = args.mobile_client_id,
			},
		}
		local placement = { session_id = session, focus = true, layout = { block = block } }
		local opened
		if args.mobile then
			placement.window_label = block.label
			opened = checked(rex.session.new_window(placement))
			window = opened.window_id
		else
			placement.window_id = window
			placement.bounds = { 0.10, 0.10, 0.80, 0.66 }
			opened = checked(rex.session.new_layer(placement))
		end
		local previous = pickers[key]
		local current = opened.block_ids[1]
		if not previous or previous.id ~= current then
			pickers[key] = { id = current }
		end
		pickers[key].mobile_client = args.mobile_client_id
		if previous and previous.id ~= current then
			old[previous.id] = true
		end
		old[current] = nil
		for id in pairs(old) do
			rex.call("block.close", { session_id = session, block_id = id })
		end
		if args.mobile then
			rex.session.focus_block({ session_id = session, block_id = current })
		end
		return { block_id = current, origin = origin, window_id = window }
	end

	local function focus_after_picker(args)
		local session, origin, preview = args.session_id, args.block_id, args.preview_id
		local key = session .. ":" .. origin
		local picker_id, owner = args.picker_id, pickers[key]
		if picker_id and owner and owner.id ~= picker_id then
			return {}
		end
		if picker_id and not owner then
			-- A config reload clears the table while the picker stays open.
			local info = rex.session.describe_block({ session_id = session, block_id = picker_id })
			local block = info and info.block
			if not block or block.flavor ~= picker or block.placement ~= "detached" then
				return {}
			end
		end
		if (preview and previews[key] ~= preview) or not (preview or picker_id) then
			return {}
		end
		local target = preview or origin
		local client_id = picker_id and ((owner and owner.mobile_client) or args.mobile_client_id)
		local client = client_id and rex.client.inspect({ client_id = client_id })
		local mobile = client and client.client and client.client.info and client.client.info.platform == "ios"
		local zoom = preview and args.mobile and graphics_viewer(args.viewer)
		local window
		if mobile and supports(client, "session.select") then
			local info = rex.session.describe_block({ session_id = session, block_id = target })
			window = info and info.block and info.block.window_id
		elseif preview and mobile then
			local action = focus_action(zoom)
			if supports(client, action) then
				focus_client(client_id, action, session, origin, 1500)
			end
		end
		if pickers[key] ~= owner or (preview and previews[key] ~= preview) then
			return {}
		end
		local focused
		if zoom then
			focused = rex.call("session.zoom_block", { session_id = session, block_id = target, zoom = true })
		else
			focused = rex.session.focus_block({ session_id = session, block_id = target })
		end
		if focused and window then
			select_client_window(client_id, session, target, window)
		end
		return {}
	end

	local function local_file_action(root, path, action, deadline, linked)
		if action == "finder" then
			return decode({ file_helper("reveal", linked), root, path }, nil, deadline)
		elseif action == "copy-path" then
			local file = decode({ file_helper("file-path", linked), root, path }, nil, deadline)
			command({ "clipboard", file.path }, nil, deadline)
			return file
		end
		error("Unknown file action", 0)
	end

	-- Wait for the File Browser's clipboard event before closing its block.
	local copy_browser_selection = [[
local sent = false
local event = "com.superlogical.fs.clipboard_written"
rex.on(event, function(_, item)
  if item.block_id == rex.block_id then sent = true end
end)
local target = { session_id = rex.session_id, block_id = rex.block_id }
target.method, target.args = "resize", { columns = 40, rows = 15 }
local resized, err = rex.call("block.method", target)
if not resized then error(err, 0) end
target.method, target.args = nil, { path = rex.args.path }
local copied
for _ = 1, 8 do
  copied, err = rex.call("com.superlogical.fs.copy_path", target)
  if copied then break end
  if not err or not err:find("user interface is not running", 1, true) then error(err, 0) end
  rex.sleep(0.05)
end
if not copied then error(err, 0) end
if not sent and not rex.wait(event, { block_id = rex.block_id }, 1) then
  error("Rex did not send the clipboard update", 0)
end
rex.stop(0)
]]

	local function copy_remote_path(args, anchor, deadline)
		local path = decode({ file_helper("file-path", args.linked), args.root, args.path }, nil, deadline)
		local session = args.session_id
		local endpoint = checked(primary_endpoint(), "Cannot connect to the checkout host's Rex server")
		local payload = checked(rex.json.encode({ path = path.path }))
		local cli = require_cli(deadline)
		local browser = checked(rex.session.new_layer({
			session_id = session,
			window_id = anchor.window_id,
			bounds = { 0.38, 0.38, 0.24, 0.24 },
			focus = true,
			layout = { block = { flavor = file_browser, label = "Copy path", options = { working_dir = args.root } } },
		})).block_ids[1]
		local target = { session_id = session, block_id = browser }
		local copied, err = rex.exec({
			cli,
			"--autostart=false",
			"-S",
			endpoint,
			"--timeout",
			"2s",
			"do",
			"-s",
			session,
			"-b",
			browser,
			"-e",
			copy_browser_selection,
			"--args",
			payload,
		}, { timeout = 4, env = env })
		local closed, close_error = rex.call("block.close", target)
		if not copied or not copied.ok then
			error((copied and copied.stderr ~= "" and copied.stderr) or err or "Could not copy path", 0)
		end
		checked(closed, close_error)
		return path
	end

	local function check_linked_file(args)
		local owner = pickers[args.session_id .. ":" .. args.block_id]
		if owner and owner.id == args.picker_id and owner.mention_root == args.root and owner.references then
			for _, ref in ipairs(checked(rex.json.decode(owner.references))) do
				if ref.linked and ref.path == args.path then
					return
				end
			end
		end
		error("Reopen Quick Open Mentioned File to select this link", 0)
	end

	local function backend(ctx, args)
		if ctx.server then
			error("Quick Open backend must run on the checkout's host", 0)
		end
		if args.linked then
			check_linked_file(args)
		end
		local root = args.root
		-- Rex's cross-server reply expires after ten seconds. Reserve time for
		-- transport and process termination; detached refreshes have no such RPC deadline.
		local deadline = args.cross_host and os.time() + 6 or nil
		if args.operation == "registration" then
			return { config_file = config.config_file, helper = helper }
		elseif args.operation == "worktree" then
			if args.session_id and args.block_id then
				return resolve_checkout(args, deadline).worktree
			end
			return worktree(args, deadline)
		elseif args.operation == "picker_open" then
			return open_picker(args)
		elseif args.operation == "picker_focus" then
			return focus_after_picker(args)
		elseif args.operation == "picker_forget_mentions" then
			local owner = pickers[args.session_id .. ":" .. args.block_id]
			if owner and owner.id == args.picker_id then
				owner.references, owner.mention_root = nil, nil
			end
			return {}
		elseif args.operation == "picker_prepare" then
			local result = prepare_picker(args, deadline)
			return result
		elseif args.operation == "refresh" then
			local host
			if args.picker_id then
				local pane = resolve_checkout(args, deadline)
				host = pane.host
				if pane.worktree.root ~= root then
					return pane.worktree
				end
			end
			local item = refresh_for_request(root, deadline)
			return { root = root, host = host, count = item.count }
		elseif args.operation == "picker_search" then
			local query, limit, offset = args.query or "", tostring(args.limit), tostring(args.offset or 0)
			if args.mentioned then
				local session, origin = args.session_id, args.block_id
				local owner = pickers[session .. ":" .. origin]
				local references
				if owner and owner.id == args.picker_id and owner.mention_root == root then
					references = owner.references
				end
				if not references then
					local prepared
					prepared, references = prepare_picker(args, deadline)
					if prepared.root ~= root then
						error("Reopen Quick Open to load the current worktree", 0)
					end
				end
				return decode({ "search-mentioned", query, limit, offset }, references, deadline)
			end
			-- The config VM can reload while Rex keeps the Lua block running.
			if not cache[root] then
				if worktree({ cwd = root }, deadline).root ~= root then
					error("Reopen Quick Open to reload this checkout", 0)
				end
				prepare_inventory(root, deadline)
			end
			local item = cache[root]
			local pending = active_refresh(root)
			if args.wait_for_refresh and pending then
				return { refreshing = true }
			end
			local result = decode({ "search", query, limit, offset }, item.files, deadline)
			result.partial = not item.complete or pending
			result.refreshing = pending
			return result
		elseif args.operation == "picker_viewers" then
			local host = local_host(args.session_id, args.block_id)
			local mac_actions = args.mac_actions and config.platform == "darwin"
			local copy_path = mac_actions or (args.remote_copy and has_flavor(host, file_browser))
			local menu = viewer_menu(root, args.path, nil, deadline, args.linked)
			if menu.preview_error and not copy_path then
				error(menu.preview_error, 0)
			end
			local available, unavailable = {}, {}
			if not menu.preview_error then
				if has_flavor(host, file_viewer) then
					available[1] = { id = "rex", title = "Rex built-in viewer" }
				end
				for _, choice in ipairs(menu.choices or {}) do
					if choice.available then
						available[#available + 1] = { id = choice.id, title = choice.title }
					else
						unavailable[#unavailable + 1] = { id = choice.id, title = choice.title, reason = choice.reason }
					end
				end
			end
			if mac_actions then
				available[#available + 1] = { id = "finder", title = "Reveal in Finder", file_action = true }
			end
			if copy_path then
				available[#available + 1] = { id = "copy-path", title = "Copy path", file_action = true }
			end
			for _, choice in ipairs(unavailable) do
				available[#available + 1] = choice
			end
			return { choices = available, preview_error = menu.preview_error }
		elseif args.operation == "picker_file_action" then
			local host, anchor = local_host(args.session_id, args.block_id)
			if args.remote_copy and args.file_action == "copy-path" and has_flavor(host, file_browser) then
				return copy_remote_path(args, anchor, deadline)
			end
			if config.platform ~= "darwin" then
				error("This file action needs a local Mac client", 0)
			end
			return local_file_action(root, args.path, args.file_action, deadline, args.linked)
		elseif args.operation == "path" then
			return decode({ "file-path", root, args.path }, nil, deadline)
		elseif args.operation == "launch" or args.operation == "picker_launch" then
			return launch(args, deadline)
		end
		error("Unknown Quick Open operation", 0)
	end

	rex.action({
		name = "quick_open_backend",
		title = "Quick Open Backend (automation)",
		category = "Automation",
		args = {
			operation = "string",
			root = "string?",
			cwd = "string?",
			login_pid = "integer?",
			query = "string?",
			mentioned = "boolean?",
			linked = "boolean?",
			limit = "integer?",
			offset = "integer?",
			wait_for_refresh = "boolean?",
			path = "string?",
			viewer = "string?",
			start_line = "integer?",
			end_line = "integer?",
			mac_actions = "boolean?",
			remote_copy = "boolean?",
			mobile = "boolean?",
			mobile_client_id = "string?",
			picker_id = "string?",
			preview_id = "string?",
			file_action = "string?",
			session_id = "string?",
			block_id = "string?",
			cross_host = "boolean?",
		},
		run = backend,
	})

	local function request(ctx, args)
		if not ctx.server then
			return backend(ctx, args)
		end
		local remote = rex.server(ctx.server)
		args.cross_host = true
		local result, err = remote.call("client.action", { action = "quick_open_backend", args = args })
		if not result then
			error("Quick Open on " .. ctx.server .. ": " .. (err or "Install Quick Open on the checkout host"), 0)
		end
		return result.result
	end

	local function mac_client(ctx)
		if config.platform ~= "darwin" then
			return false
		end
		-- A desktop Rex action runs on the client host, even for a remote file.
		if ctx.server then
			return true
		end
		local client = ctx.client_id and rex.client.inspect({ client_id = ctx.client_id })
		return client
				and client.client
				and client.client.info
				and client.client.info.platform == "macos"
				and client.client.principal
				and client.client.principal.transport == "unix"
			or false
	end

	local function file_action(ctx, root, path, action)
		if action == "path" then
			return request(ctx, { operation = "path", root = root, path = path })
		end
		if not mac_client(ctx) then
			error("This file action needs a local Mac client", 0)
		end
		local selected
		if not ctx.server then
			selected = local_file_action(root, path, action)
		elseif action == "finder" then
			error("Finder cannot reveal a file on another host", 0)
		elseif action == "copy-path" then
			selected = request(ctx, { operation = "path", root = root, path = path })
			command({ "clipboard", selected.path })
		else
			error("Unknown file action", 0)
		end
		return { action = action, path = selected.path }
	end

	local function ios_action_client(ctx)
		if not ctx.client_id or (ctx.origin ~= "palette" and ctx.origin ~= "key" and ctx.origin ~= "api") then
			return
		end
		local client = rex.client.inspect({ client_id = ctx.client_id })
		local info = client and client.client and client.client.info
		if info and info.platform == "ios" and (ctx.origin ~= "api" or info.kind == "app") then
			return client
		end
	end

	local function open(ctx, args, mentioned)
		if args.action and (not args.path or args.viewer) then
			error("File actions require a path and exclude a viewer", 0)
		end
		local origin = assert(ctx.block_id, "Quick Open requires an active terminal pane")
		local session = assert(ctx.session_id, "Quick Open requires a Rex session")
		local mobile = ios_action_client(ctx)
		if not args.path or not (args.viewer or args.action) then
			local opened = request(ctx, {
				operation = "picker_open",
				session_id = session,
				block_id = origin,
				query = args.query,
				mentioned = mentioned,
				path = args.path,
				viewer = args.viewer,
				start_line = args.start_line,
				end_line = args.end_line,
				mac_actions = not ctx.server and mac_client(ctx) or nil,
				remote_copy = ctx.server and mac_client(ctx) or nil,
				mobile = mobile and true or nil,
				mobile_client_id = mobile and ctx.client_id or nil,
			})
			if opened and opened.window_id and supports(mobile, "session.select") then
				local selected = select_client_window(ctx.client_id, session, opened.block_id, opened.window_id)
				if not selected then
					pcall(rex.client.queue, "session.select", { session_id = session, window_id = opened.window_id })
				end
			end
			if supports(mobile, "client.keyboard.show") then
				pcall(rex.client.queue, "client.keyboard.show")
			end
			return opened
		end
		local target = { session_id = session, block_id = origin }
		if ctx.server then
			local location, codex = terminal_location(session, origin)
			target.cwd, target.login_pid = location.cwd, location.login_pid
			if not (codex and codex.needs_cwd) then
				target.session_id, target.block_id = nil, nil
			end
		end
		target.operation = "worktree"
		local prepared = request(ctx, target)
		if prepared.not_worktree then
			error("Not a Git worktree. Change to a Git worktree in the originating pane and try again.", 0)
		end
		if args.action then
			return file_action(ctx, prepared.root, args.path, args.action)
		end
		local result = request(ctx, {
			operation = "picker_launch",
			root = prepared.root,
			path = args.path,
			viewer = args.viewer,
			session_id = session,
			block_id = origin,
			mobile = mobile and true or nil,
		})
		local graphics = graphics_viewer(result.viewer)
		local action = focus_action(graphics)
		if supports(mobile, action) then
			local focused, err = focus_client(ctx.client_id, action, session, origin)
			if not focused then
				error("Preview opened, but Rex could not switch to it: " .. (err or "Select the preview pane"), 0)
			end
			if graphics then
				request(ctx, {
					operation = "picker_focus",
					session_id = session,
					block_id = origin,
					preview_id = result.block_id,
					viewer = result.viewer,
					mobile = true,
				})
			end
		end
		return result
	end

	rex.action({
		name = "quick_open_file",
		title = "Quick Open File",
		category = "Files",
		keywords = "find search git preview",
		args = {
			query = "string?",
			path = "string?",
			viewer = "string?",
			action = "string?",
			start_line = "integer?",
			end_line = "integer?",
		},
		run = open,
	})

	rex.action({
		name = "quick_open_mentioned_file",
		title = "Quick Open Mentioned File",
		category = "Files",
		keywords = "find search links references terminal output agent preview",
		args = { query = "string?", viewer = "string?" },
		run = function(ctx, args)
			return open(ctx, args, true)
		end,
	})
end
