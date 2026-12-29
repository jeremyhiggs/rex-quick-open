local page_size = 50
local typing_delay = 0.045
local selected_row = rex.tui.style({ fg = "#ffffff", bg = "#294573", bold = true })
local heading = rex.tui.style({ bold = true })
local muted = rex.tui.style({ dim = true })

local function backend(self, operation, args)
	args.operation = operation
	args.session_id = self.options.session_id
	args.block_id = self.options.origin
	args.picker_id = self.id
	local reply, err = rex.call("client.action", { action = "quick_open_backend", args = args })
	return reply and reply.result, err or "Quick Open request failed"
end

local function one_line(text)
	return text:gsub("[%z\1-\31\127]", " ")
end

local function file_label(file, mentioned)
	local path = file.path
	if file.end_line then
		path = string.format("%s:%d-%d", path, file.start_line, file.end_line)
	elseif file.start_line then
		path = string.format("%s:%d", path, file.start_line)
	end
	return mentioned and file.title and (file.title .. " · " .. path) or path
end

local function update_results(self, result, last_row)
	local cache = self.cache
	local selected = cache.index > 1 and cache.matches[cache.index]
	cache.matches, cache.count = result.matches or {}, result.count
	cache.index = last_row and math.max(1, #cache.matches) or 1
	if selected then
		for index, match in ipairs(cache.matches) do
			if
				match.path == selected.path
				and match.start_line == selected.start_line
				and match.end_line == selected.end_line
			then
				cache.index = index
				break
			end
		end
	end
	if self.options.mentioned and result.count == 0 and cache.field.text == "" then
		cache.status = "No file references found in terminal output"
	elseif result.count > page_size then
		cache.status =
			string.format("%d–%d of %d matches", cache.offset + 1, cache.offset + #cache.matches, result.count)
	else
		cache.status = string.format("%d of %d matches", #cache.matches, result.count)
	end
	if result.refreshing then
		cache.status = cache.status .. " (refreshing)"
	elseif result.partial then
		cache.status = cache.status .. " (index incomplete)"
	end
end

local function search(self, offset, last_row, typing)
	local cache = self.cache
	cache.revision = (cache.revision or 0) + 1
	local revision = cache.revision
	local query = cache.field.text
	cache.matches, cache.index, cache.status, cache.count = {}, 1, "Searching…", 0
	cache.offset = offset or 0
	-- Wait for a pause in typing. A slow search must never replace newer results.
	local function run(wait_for_refresh)
		if revision ~= cache.revision then
			return
		end
		local result, err = backend(self, "picker_search", {
			root = cache.root,
			query = query,
			mentioned = self.options.mentioned,
			limit = page_size,
			offset = offset,
			wait_for_refresh = wait_for_refresh,
		})
		if revision ~= cache.revision then
			return
		end
		if not result then
			cache.status = one_line(err)
		elseif result.count then
			if cache.offset > 0 and cache.offset >= result.count then
				search(self)
				return
			end
			update_results(self, result, last_row and not wait_for_refresh)
		end
		if result and result.refreshing then
			self:after(0.25, function()
				run(true)
			end)
		end
		if not result or result.count then
			self:redraw()
		end
	end
	self:after(typing and typing_delay or 0, function()
		run(false)
	end)
end

local function draw(self, frame)
	local cache = self.cache
	local menu = cache.menu
	local list = menu or cache
	local entries = menu and menu.choices or cache.matches or {}
	local status = menu and menu.status or cache.path_error or cache.status or "Loading worktree…"
	if cache.refreshing and not menu then
		status = "Refreshing…"
	end
	local hints = "Esc/Ctrl+Q/q Close"
	if menu then
		frame:print(1, 1, heading("Open with · " .. one_line(file_label(menu.file, self.options.mentioned))))
		hints = "↑↓ Select  ·  Enter Confirm  ·  Esc/← Back  ·  Ctrl+Q/q Close"
	elseif cache.field then
		frame:field(cache.field, 1, 1)
		local enter = self.options.viewer and "Preview" or "Open with"
		hints = "↑↓ Select  ·  Enter " .. enter .. "  ·  Ctrl+R Refresh  ·  Esc/Ctrl+Q Close"
		if cache.count > page_size and frame.width >= 88 then
			hints = hints .. "  ·  PgUp/PgDn Page"
		end
	end
	frame:print(1, 2, muted(status))
	local rows = math.max(0, frame.height - 3)
	local first = math.max(1, (list.index or 1) - rows + 1)
	for i = first, math.min(#entries, first + rows - 1) do
		local entry = entries[i]
		local label = menu and entry.title or file_label(entry, self.options.mentioned)
		if entry.reason then
			label = label .. " · " .. entry.reason
		end
		label = one_line(label)
		local row = i - first + 3
		if i == list.index then
			frame:print(1, row, selected_row(string.rep(" ", frame.width)))
			frame:print(1, row, selected_row("› " .. label))
		elseif entry.reason then
			frame:print(1, row, muted("  " .. label))
		else
			frame:print(1, row, "  " .. label)
		end
	end
	if frame.height > 2 then
		if cache.field and frame.width < 69 then
			if menu then
				hints = frame.width >= 41 and "↑↓ · Enter · Esc/← Back · Ctrl+Q/q Close"
					or "Esc Back · Ctrl+Q/q Close"
			else
				hints = "↑↓ · Enter · Esc/Ctrl+Q Close"
			end
		end
		frame:print(1, frame.height, muted(hints))
	end
end

local function dismiss(self, preview)
	local cache = self.cache
	cache.closing = true
	local target = {
		session_id = self.options.session_id,
		block_id = self.id,
	}
	local detached, err = rex.call("session.detach_block", target)
	if not detached and err and err:find("stream is not attached to session", 1, true) then
		-- Rex 1.1 preview 2 requires the plugin connection to join the session.
		local session = { session_id = self.options.session_id }
		local attached, attach_error = rex.call("session.attach", session)
		if attached then
			detached, err = rex.call("session.detach_block", target)
			rex.call("session.detach", session)
		else
			err = attach_error
		end
	end
	cache.closing = false
	if detached then
		cache.dismissed = true
		cache.revision = (cache.revision or 0) + 1
		if self.options.mentioned then
			backend(self, "picker_forget_mentions", {})
		end
		if self.options.mobile or not preview then
			backend(self, "picker_focus", {
				preview_id = preview and preview.block_id,
				viewer = preview and preview.viewer,
				mobile = self.options.mobile,
			})
		end
	else
		local list = cache.menu or cache
		list.status = one_line(err or "Could not dismiss Quick Open")
	end
end

local function finish(self, file, preview)
	local cache, options = self.cache, self.options
	cache.menu = nil
	self.state.selection = {
		host = cache.host,
		worktree = cache.root,
		path = file.path,
		title = file.title,
		start_line = file.start_line or options.start_line,
		end_line = file.end_line or options.end_line,
	}
	dismiss(self, preview)
end

local function preview(self, file, viewer)
	local cache = self.cache
	cache.busy = true
	local opened, err = backend(self, "picker_launch", {
		root = cache.root,
		path = file.path,
		linked = file.linked,
		viewer = viewer,
		mobile = self.options.mobile,
	})
	if not opened then
		cache.busy = false
		local list = cache.menu or cache
		list.status = one_line(err)
		return
	end
	finish(self, file, opened)
	cache.busy = false
end

local function choose_viewer(self, file)
	local cache = self.cache
	cache.busy = true
	local result, err = backend(self, "picker_viewers", {
		root = cache.root,
		path = file.path,
		linked = file.linked,
		mac_actions = self.options.mac_actions,
		remote_copy = self.options.remote_copy,
	})
	cache.busy = false
	if not result then
		return nil, one_line(err)
	end
	local choices = result.choices or {}
	local status = result.preview_error and one_line(result.preview_error)
		or (choices[1] and not choices[1].reason and "Select a viewer" or "No compatible viewers available")
	cache.menu = {
		file = file,
		choices = choices,
		index = 1,
		status = status,
	}
	return true
end

local function confirm(self)
	local cache = self.cache
	local menu = cache.menu
	if menu then
		local choice = menu.choices[menu.index]
		if not choice then
			return
		end
		if choice.reason then
			menu.status = one_line(choice.reason)
			return
		end
		local file = menu.file
		if not choice.file_action then
			preview(self, file, choice.id)
			return
		end
		cache.busy = true
		local result, err = backend(self, "picker_file_action", {
			root = cache.root,
			path = file.path,
			linked = file.linked,
			file_action = choice.id,
			remote_copy = self.options.remote_copy,
		})
		if result then
			finish(self, file)
		else
			menu.status = one_line(err)
		end
		cache.busy = false
		return
	end
	local file = cache.matches[cache.index]
	if not file then
		return
	end
	if self.options.viewer then
		preview(self, file, self.options.viewer)
	else
		local opened, err = choose_viewer(self, file)
		if not opened then
			cache.path_error = err
		end
	end
end

local function create(self)
	local cache, options = self.cache, self.options
	cache.matches, cache.index = {}, 1
	local first, last = options.start_line, options.end_line
	if (first and first < 1) or (last and (not first or last < first)) then
		cache.status = "Use a positive start line and an end line at or after it"
		return
	end
	local location, err = backend(self, "picker_prepare", { mentioned = options.mentioned })
	if cache.dismissed then
		return
	end
	if not location or location.not_worktree then
		cache.status = location and "Not a Git worktree" or one_line(err)
		return
	end
	local selection = self.state.selection
	if selection and (selection.host ~= location.host or selection.worktree ~= location.root) then
		self.state.selection = nil
	end
	cache.root, cache.host = location.root, location.host
	cache.field = rex.tui.field({ text = options.query or "" })
	search(self)
	if options.path then
		local _, viewer_error = choose_viewer(self, { path = options.path })
		cache.path_error = viewer_error
	end
	self:redraw()
end

local function key(self, event)
	local cache = self.cache
	if cache.busy or cache.closing or cache.dismissed then
		return
	end
	local menu = cache.menu
	local list = menu or cache
	if menu and (event.key == "esc" or event.key == "left") then
		cache.menu = nil
		return
	end
	if event.key == "esc" or event.key == "ctrl+q" or (event.key == "q" and (menu or not cache.field)) then
		dismiss(self)
		return
	end
	if not cache.field then
		return
	end
	cache.path_error = nil
	if event.key == "enter" then
		if not (cache.refreshing and self.options.mentioned) then
			confirm(self)
		end
	elseif event.key == "up" or event.key == "down" then
		local entries = menu and menu.choices or cache.matches
		local step = event.key == "up" and -1 or 1
		local index = list.index + step
		if not menu and index < 1 and cache.offset > 0 then
			search(self, cache.offset - page_size, true)
		elseif not menu and index > #entries and cache.offset + #entries < cache.count then
			search(self, cache.offset + page_size)
		else
			list.index = math.max(1, math.min(#entries, index))
		end
	elseif menu then
		return
	elseif event.key == "pageup" then
		if cache.offset > 0 then
			search(self, cache.offset - page_size)
		end
	elseif event.key == "pagedown" then
		if cache.offset + #cache.matches < cache.count then
			search(self, cache.offset + page_size)
		end
	elseif event.key == "ctrl+r" then
		if cache.refreshing then
			return
		end
		local revision = cache.revision
		cache.refreshing = true
		self:redraw()
		local mentioned = self.options.mentioned
		local result, err = backend(self, mentioned and "picker_prepare" or "refresh", {
			root = cache.root,
			mentioned = mentioned,
		})
		cache.refreshing = false
		if cache.dismissed then
			return
		end
		if mentioned then
			if result and result.root == cache.root then
				search(self, cache.offset)
			else
				cache.revision = cache.revision + 1
				cache.matches, cache.index, cache.offset, cache.count = {}, 1, 0, 0
				cache.field, cache.menu = nil, nil
				cache.status = result and "Reopen Quick Open to load the current worktree"
					or one_line(err) .. " · Reopen Quick Open"
			end
		elseif revision == cache.revision then
			if result then
				search(self)
			else
				cache.status = one_line(err)
			end
		end
		self:redraw()
	else
		local query = cache.field.text
		cache.field:key(event)
		if cache.field.text ~= query then
			search(self, nil, nil, true)
		end
	end
end

rex.block_type({
	name = "com.github.jeremyhiggs.quick-open.picker",
	title = "Quick Open File",
	options = {
		session_id = "string",
		origin = "string",
		query = "string?",
		mentioned = "boolean?",
		path = "string?",
		mac_actions = "boolean?",
		remote_copy = "boolean?",
		mobile = "boolean?",
		viewer = "string?",
		start_line = "integer?",
		end_line = "integer?",
	},
	create = create,
	draw = draw,
	key = key,
	methods = {
		origin = {
			description = "Return the original terminal block ID.",
			args = {},
			run = function(self)
				return { origin = self.options.origin }
			end,
		},
		selection = {
			description = "Return the last confirmed file selection as location metadata.",
			args = {},
			run = function(self)
				return self.state.selection or {}
			end,
		},
	},
})
