-- Native Rex prompts, with the inventory stored in the server's Lua VM.
return function(config)
	local helper = assert(config.helper, "Quick Open requires the installed helper path")
	local rex_cli = config.rex or "rex"
	local env = config.path and { PATH = config.path } or nil
	local terminal = "com.superlogical.terminal"
	local limit = 1998
	local cache, previews, refreshing = {}, {}, {}
	local generation = 0
	local timed_out = "Quick Open host request timed out"

	local function checked(value, err)
		if value == nil then
			error(err or "Quick Open request failed", 0)
		end
		return value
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

	local function command(argv, stdin, deadline)
		local timeout = deadline and deadline - os.time() or 25
		if timeout <= 0 then
			error(timed_out, 0)
		end
		table.insert(argv, 1, helper)
		local result = checked(rex.exec(argv, { stdin = stdin, timeout = timeout, text = false, env = env }))
		if result.timed_out then
			error(timed_out, 0)
		end
		if not result.ok then
			error(result.stderr ~= "" and result.stderr or "Quick Open helper failed", 0)
		end
		return result.stdout
	end

	local function decode(argv, stdin, deadline)
		return checked(rex.json.decode(command(argv, stdin, deadline)))
	end

	local function scan(root, kind, deadline)
		return command({ "scan", root, kind }, nil, deadline)
	end

	local function snapshot(root, tracked, other, revision)
		local files = tracked .. (other or "")
		local _, count = files:gsub("%z", "")
		local item = { files = files, count = count, complete = other ~= nil, revision = revision or 0 }
		cache[root] = item
		return item
	end

	local function refresh(root, deadline)
		generation = generation + 1
		local marker = { started = os.time(), revision = generation }
		refreshing[root] = marker
		-- Run ls-files once for both kinds of files. This gives Git the full
		-- helper timeout without running past the backend's time limit.
		local ok, files = pcall(scan, root, "all", deadline)
		if refreshing[root] == marker then
			refreshing[root] = nil
		end
		if not ok then
			error(files, 0)
		end
		-- A successful scan is useful until a newer scan actually completes.
		-- Do not discard it just because another refresh is pending or failed.
		if not cache[root] or cache[root].revision < marker.revision then
			return snapshot(root, files, "", marker.revision)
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
	-- same in-memory cache even while the native picker is awaiting an answer.
	local function start_refresh(root)
		if active_refresh(root) then
			return true
		end
		local endpoint = primary_endpoint()
		if not endpoint then
			return false
		end
		local marker = { started = os.time() }
		refreshing[root] = marker
		local args =
			checked(rex.json.encode({ action = "quick_open_backend", args = { operation = "refresh", root = root } }))
		local child = rex.exec.start({
			rex_cli,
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
		local ok, item = pcall(refresh, root, deadline)
		if not ok then
			if item == timed_out and deadline then
				if start_refresh(root) then
					error("Refresh continues in the background; reopen Quick Open when ready", 0)
				end
				error("Refresh timed out and could not restart; retry Quick Open", 0)
			end
			error(item, 0)
		end
		return item
	end

	local function backend(ctx, args)
		if ctx.server then
			error("Quick Open backend must run on the checkout's host", 0)
		end
		local root = args.root
		-- Rex's cross-server reply expires after ten seconds. Reserve time for
		-- transport and process termination; detached refreshes have no such RPC deadline.
		local deadline = args.cross_host and os.time() + 6 or nil
		if args.operation == "registration" then
			return { config_file = config.config_file, helper = helper }
		elseif args.operation == "prepare" then
			local location = decode(
				args.login_pid and { "root", "--login-pid", tostring(args.login_pid) } or { "root", args.cwd },
				nil,
				deadline
			)
			if location.not_worktree then
				return location
			end
			root = checked(location.root, "Cannot determine Git worktree")
			if not cache[root] then
				local ok, tracked = pcall(scan, root, "tracked", deadline)
				if not ok and tracked ~= timed_out then
					error(tracked, 0)
				end
				if not ok then
					tracked = ""
				end
				local other
				if ok and tracked == "" then
					local other_ok, discovered = pcall(scan, root, "untracked", deadline)
					if not other_ok and discovered ~= timed_out then
						error(discovered, 0)
					end
					other = other_ok and discovered or nil
				end
				-- Another picker may have filled the cache while this one waited.
				if not cache[root] then
					snapshot(root, tracked, other)
				end
			end
			start_refresh(root)
			return { root = root, count = cache[root].count }
		elseif args.operation == "refresh" then
			local item = refresh_for_request(root, deadline)
			return { root = root, count = item.count }
		elseif args.operation == "search" then
			local item = checked(cache[root], "Reopen Quick Open to reload this checkout")
			local query = args.query or ""
			if query ~= "" and (not item.complete or active_refresh(root)) then
				item = refresh_for_request(root, deadline)
			end
			local result = decode({ "search", query, tostring(args.limit or limit) }, item.files, deadline)
			result.partial = not item.complete or active_refresh(root)
			return result
		elseif args.operation == "viewers" then
			return decode({ "viewers", root, args.path }, nil, deadline)
		elseif args.operation == "path" then
			return decode({ "file-path", root, args.path }, nil, deadline)
		elseif args.operation == "launch" then
			-- Check the viewer on the host before changing the pane layout.
			local choices = decode({ "viewers", root, args.path }, nil, deadline)
			local available = false
			for _, item in ipairs(choices) do
				if item.id == args.viewer and item.available then
					available = true
					break
				end
			end
			if not available then
				error("Viewer is unavailable or incompatible", 0)
			end
			local origin = args.block_id
			local session = args.session_id
			checked(rex.session.describe_block({ session_id = session, block_id = origin }))
			local key = session .. ":" .. origin
			local old = previews[key]
			if old and not rex.session.describe_block({ session_id = session, block_id = old }) then
				old = nil
			end
			local options = {
				command = { helper, "preview", root, args.path, args.viewer },
				cwd = root,
				shell = "none",
				env = env,
				exit = { on_completion = true },
			}
			-- Rex has no API to replace a terminal's running command. Create a
			-- replacement beside the origin before closing the preview we own.
			local opened = checked(rex.session.new_split({
				session_id = session,
				anchor_id = origin,
				direction = "horizontal",
				side = "after",
				focus = true,
				layout = {
					block = { flavor = terminal .. ".shell", label = preview_label(args.path), options = options },
				},
			}))
			previews[key] = opened.block_ids[1]
			if old then
				local closed, err = rex.call("block.close", { session_id = session, block_id = old })
				if not closed then
					-- The old viewer can exit between describe and close.
					local exists, absent = rex.session.describe_block({ session_id = session, block_id = old })
					if exists or not absent or not absent:lower():find("not found", 1, true) then
						error(err or "Could not close previous preview", 0)
					end
				end
			end
			return { block_id = previews[key], origin = origin, path = args.path, viewer = args.viewer }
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
			limit = "integer?",
			path = "string?",
			viewer = "string?",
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

	local function answer(value, reason, detail)
		if value == nil and reason ~= "cancelled" then
			error(detail or reason or "Rex prompt failed", 0)
		end
		return value
	end

	local function mac_client(ctx)
		if config.platform ~= "darwin" then
			return false
		end
		-- A desktop Rex action runs on the client host, even for a remote file.
		if ctx.server then
			return true
		end
		local client = ctx.client_id and rex.call("client.inspect", { client_id = ctx.client_id })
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
		if action == "finder" then
			if ctx.server then
				error("Finder cannot reveal a file on another host", 0)
			end
			selected = decode({ "reveal", root, path })
		elseif action == "copy-path" then
			selected = request(ctx, { operation = "path", root = root, path = path })
			command({ "clipboard", selected.path })
		else
			error("Unknown file action", 0)
		end
		return { action = action, path = selected.path }
	end

	local function back_to_palette(ctx)
		-- A queued toggle can run while Rex is still dismissing the native
		-- prompt. Reopen it on the same client after this action ends.
		local endpoint
		if ctx.server then
			-- server.status follows the remote checkout. The child runs on
			-- the local client host, so discover the bundled server there.
			local identity = checked(rex.exec({ rex_cli, "--autostart=false", "whoami", "--json" }, {
				timeout = 5,
				env = { PATH = config.path, REX_SERVER = false },
			}))
			if not identity.ok then
				error("Cannot find the local Rex server", 0)
			end
			endpoint = checked(rex.json.decode(identity.stdout)).endpoint
		else
			endpoint = primary_endpoint()
		end
		endpoint = checked(endpoint, "Cannot find the Rex server")
		checked(rex.exec.start({
			rex_cli,
			"--autostart=false",
			"-S",
			endpoint,
			"-C",
			ctx.client_id,
			"do",
			"-e",
			'rex.sleep(0.25); return rex.call("client.perform", {client_id=rex.client_id, action="client.palette.toggle"})',
		}, { detach = true, stdout = false, stderr = false, timeout = 10 }))
	end

	local function open(ctx, args)
		if args.action and args.viewer then
			error("Choose a viewer or a file action, not both", 0)
		end
		local origin = assert(ctx.block_id, "Quick Open requires an active terminal pane")
		local session = assert(ctx.session_id, "Quick Open requires a Rex session")
		local interactive = ctx.client_id and (ctx.origin == "palette" or ctx.origin == "key")
		local process =
			checked(rex.call(terminal .. ".process", { session_id = session, block_id = origin, args = {} }))
		local foreground = process.foreground
		local cwd = foreground and foreground.cwd
		local login_pid
		if not cwd and foreground and foreground.path == "/usr/bin/login" and foreground.user_id == 0 then
			login_pid = foreground.pid
		end
		if not cwd and not login_pid then
			error("Cannot determine the originating pane's working directory", 0)
		end
		local prepared = request(ctx, { operation = "prepare", cwd = cwd, login_pid = login_pid })
		if prepared.not_worktree then
			if interactive then
				local selected = answer(rex.ui.pick({
					title = "Not a Git worktree",
					items = {
						{
							id = "back",
							title = "Back to command palette",
							subtitle = "Change to a Git worktree and try again",
						},
					},
				}))
				if selected == "back" then
					back_to_palette(ctx)
				end
				return
			end
			error("Not a Git worktree. Change to a Git worktree in the originating pane and try again.", 0)
		end
		local root = prepared.root
		local path, query = args.path, args.query
		while true do
			while not path do
				local result = request(ctx, { operation = "search", root = root, query = query or "", limit = limit })
				local items, by_id = {}, {}
				for i, file in ipairs(result.matches or {}) do
					local id = tostring(i)
					items[#items + 1] = { id = id, title = file.title, subtitle = file.directory, icon = "document" }
					by_id[id] = file.path
				end
				local title = "Quick Open File"
				if result.count > #items then
					title = string.format("%s — %d of %d files", title, #items, result.count)
				end
				if result.partial then
					title = title .. " (refreshing)"
				end
				items[#items + 1] = { id = "refresh", title = "Refresh results", icon = "clock" }
				if ctx.client_id then
					table.insert(items, 1, { id = "back", title = "Back to command palette" })
				end
				local selected = answer(rex.ui.pick({
					title = title,
					placeholder = "Filter listed files or search all files",
					confirm = "Search all files",
					items = items,
					allow_other = true,
				}))
				if selected == nil then
					return
				end
				if type(selected) == "table" then
					query = selected.text
				elseif selected == "refresh" then
					request(ctx, { operation = "refresh", root = root })
				elseif selected == "back" then
					back_to_palette(ctx)
					return
				else
					path = by_id[selected]
				end
			end
			local viewer, action = args.viewer, args.action
			if not viewer and not action then
				local choices = request(ctx, { operation = "viewers", root = root, path = path })
				local items, available = {}, {}
				for _, item in ipairs(choices) do
					items[#items + 1] = {
						id = item.id,
						title = item.title,
						detail = not item.available and item.reason or nil,
						icon = "document",
					}
					available[item.id] = item.available
				end
				table.insert(items, 1, {
					id = "back",
					title = "Back to files",
					detail = #items == 0 and "No compatible viewers" or nil,
				})
				local mac = mac_client(ctx)
				if mac then
					table.insert(items, {
						id = "finder",
						title = "Reveal in Finder",
						detail = ctx.server and "File is on another host" or nil,
						icon = "folder",
					})
					available.finder = not ctx.server
				end
				table.insert(items, {
					id = "copy-path",
					title = "Copy path",
					detail = not mac and "Clipboard access needs a local Mac" or nil,
				})
				available["copy-path"] = mac
				while not viewer and not action do
					local selected = answer(rex.ui.pick({ title = "Open with…", items = items }))
					if selected == nil then
						return
					end
					if selected == "back" then
						path = nil
						break
					elseif available[selected] then
						if selected == "finder" or selected == "copy-path" then
							action = selected
						else
							viewer = selected
						end
					end
				end
			end
			if action then
				return file_action(ctx, root, path, action)
			end
			if viewer then
				-- iOS keeps its own visible pane when a server split gains focus.
				local client_focus = false
				if interactive then
					local client = rex.call("client.inspect", { client_id = ctx.client_id })
					client_focus = client ~= nil and client.client.info.platform == "ios"
				end
				local result = request(ctx, {
					operation = "launch",
					root = root,
					path = path,
					viewer = viewer,
					session_id = session,
					block_id = origin,
				})
				if client_focus then
					local focused, err = rex.call("client.perform", {
						client_id = ctx.client_id,
						action = "pane.focus.right",
						session_id = session,
						block_id = origin,
					})
					if not focused then
						error(
							"Preview opened, but Rex could not switch to it: "
								.. (err or "Select the preview pane manually"),
							0
						)
					end
				end
				return result
			end
		end
	end

	rex.action({
		name = "quick_open_file",
		title = "Quick Open File",
		category = "Files",
		keywords = "find search git preview",
		args = { query = "string?", path = "string?", viewer = "string?", action = "string?" },
		run = open,
	})
end
