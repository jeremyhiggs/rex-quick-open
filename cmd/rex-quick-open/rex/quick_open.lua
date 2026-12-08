-- Native Rex prompts, with the inventory stored in the server's Lua VM.
return function(config)
	local helper = assert(config.helper, "Quick Open requires the installed helper path")
	local rex_cli = config.rex or "rex"
	local env = config.path and { PATH = config.path } or nil
	local terminal = "com.superlogical.terminal"
	local limit = 1998
	local cache, previews, refreshing = {}, {}, {}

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

	local function command(argv, stdin)
		table.insert(argv, 1, helper)
		local result = checked(rex.exec(argv, { stdin = stdin, timeout = 25, text = false, env = env }))
		if not result.ok then
			error(result.stderr ~= "" and result.stderr or "Quick Open helper failed", 0)
		end
		return result.stdout
	end

	local function decode(argv, stdin)
		return checked(rex.json.decode(command(argv, stdin)))
	end

	local function scan(root, kind)
		return command({ "scan", root, kind })
	end

	local function snapshot(root, tracked, other)
		local files = tracked .. other
		local _, count = files:gsub("%z", "")
		local item = { files = files, count = count }
		cache[root] = item
		return item
	end

	local function refresh(root)
		local tracked = scan(root, "tracked")
		local other = scan(root, "untracked")
		return snapshot(root, tracked, other)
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
		if refreshing[root] and os.time() - refreshing[root] < 30 then
			return
		end
		local endpoint = primary_endpoint()
		if not endpoint then
			return
		end
		refreshing[root] = os.time()
		local args = checked(rex.json.encode({ operation = "refresh", root = root }))
		local child = rex.exec.start({
			rex_cli,
			"--autostart=false",
			"-S",
			endpoint,
			"--timeout",
			"30s",
			"do",
			"quick_open_backend",
			"--args",
			args,
		}, {
			detach = true,
			stdout = false,
			stderr = false,
			timeout = 30,
		})
		if not child then
			refreshing[root] = nil
		end
	end

	local function backend(ctx, args)
		if ctx.server then
			error("Quick Open backend must run on the checkout's host", 0)
		end
		local root = args.root
		if args.operation == "prepare" then
			local location = decode({ "root", args.cwd })
			if location.not_worktree then
				return location
			end
			root = checked(location.root, "Cannot determine Git worktree")
			if not cache[root] then
				local tracked = scan(root, "tracked")
				if tracked == "" then
					snapshot(root, tracked, scan(root, "untracked"))
				else
					snapshot(root, tracked, "")
				end
			end
			start_refresh(root)
			return { root = root, count = cache[root].count }
		elseif args.operation == "refresh" then
			local item = refresh(root)
			refreshing[root] = nil
			return { root = root, count = item.count }
		elseif args.operation == "search" then
			local item = checked(cache[root], "Reopen Quick Open to reload this checkout")
			return decode({ "search", args.query or "", tostring(args.limit or limit) }, item.files)
		elseif args.operation == "viewers" then
			return decode({ "viewers", root, args.path })
		elseif args.operation == "launch" then
			-- Validate again on the host before changing the pane layout.
			local choices = decode({ "viewers", root, args.path })
			local available = false
			for _, item in ipairs(choices) do
				if item.id == args.viewer and item.available then
					available = true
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
			if old then
				local description = rex.session.describe_block({ session_id = session, block_id = old })
				if not description then
					old = nil
				end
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
				checked(rex.call("block.close", { session_id = session, block_id = old }))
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
			query = "string?",
			limit = "integer?",
			path = "string?",
			viewer = "string?",
			session_id = "string?",
			block_id = "string?",
		},
		run = backend,
	})

	local function request(ctx, args)
		if not ctx.server then
			return backend(ctx, args)
		end
		local remote = rex.server(ctx.server)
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

	local function back_to_palette(ctx)
		-- A queued toggle can run while Rex is still dismissing the native
		-- prompt. Reopen it on the same client after this action ends.
		local endpoint = checked(primary_endpoint(), "Cannot find the Rex server")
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
		local origin = assert(ctx.block_id, "Quick Open requires an active terminal pane")
		local session = assert(ctx.session_id, "Quick Open requires a Rex session")
		local process =
			checked(rex.call(terminal .. ".process", { session_id = session, block_id = origin, args = {} }))
		local cwd = process.foreground and process.foreground.cwd
		if not cwd then
			error("Cannot determine the originating pane's working directory", 0)
		end
		local prepared = request(ctx, { operation = "prepare", cwd = cwd })
		if prepared.not_worktree then
			if ctx.client_id and (ctx.origin == "palette" or ctx.origin == "key") then
				local selected = answer(rex.ui.pick({
					title = "Not a Git checkout",
					items = {
						{
							id = "back",
							title = "Back to command palette",
							subtitle = "Open a Git checkout and try again",
						},
					},
				}))
				if selected == "back" then
					back_to_palette(ctx)
				end
				return
			end
			error("Not a Git checkout. Open a Git checkout in the originating pane and try again.", 0)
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
			local viewer = args.viewer
			if viewer and not available[viewer] then
				error("Viewer is unavailable or incompatible", 0)
			end
			table.insert(items, 1, {
				id = "back",
				title = "Back to files",
				detail = #items == 0 and "No compatible viewers" or nil,
			})
			while not viewer do
				local selected = answer(rex.ui.pick({ title = "Open with…", items = items }))
				if selected == nil then
					return
				end
				if selected == "back" then
					path = nil
					break
				elseif available[selected] then
					viewer = selected
				end
			end
			if viewer then
				return request(ctx, {
					operation = "launch",
					root = root,
					path = path,
					viewer = viewer,
					session_id = session,
					block_id = origin,
				})
			end
		end
	end

	rex.action({
		name = "quick_open_file",
		title = "Quick Open File",
		category = "Files",
		keywords = "find search git preview",
		args = { query = "string?", path = "string?", viewer = "string?" },
		run = open,
	})
end
