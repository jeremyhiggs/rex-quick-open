local root = "/worktree"
local picker_flavor = "com.github.jeremyhiggs.quick-open.picker"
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
local styles = {}
rex = {
	text = {
		width = function(value)
			return #(value:gsub("↑", "u"):gsub("↓", "d"):gsub("←", "l"))
		end,
	},
	block_type = function(spec)
		block_types[spec.name] = spec
	end,
	tui = {
		style = function(options)
			assert(type(options) == "table")
			return function(value)
				styles[value] = options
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
assert(detached == 5 and picker.cache.menu and picker.cache.field.text == "hid", "q leaves the viewer menu unchanged")
block_type.key(picker, { key = "ctrl+q" })
assert(detached == 6, "Ctrl+Q still closes the menu after q")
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
	print = function(self, x, row, ...)
		local text = table.concat({ ... })
		if row == self.height then
			assert(x + rex.text.width(text) - 1 <= self.width)
			if x > 3 then
				text = row_text[row] .. "   " .. text
			end
		end
		row_text[row] = row == self.height and text or text:sub(1, self.width)
	end,
	field = function(_, field, x, row)
		assert(x == 1 and row == 1)
		row_text[row] = field.text
	end,
}
local basename = string.rep("s", 46) .. ".txt"
reopen()
picker.cache.matches =
	{ { path = "first/" .. basename, title = basename }, { path = "second/" .. basename, title = basename } }
block_type.draw(picker, frame)
assert(row_text[1] == "hid", "the search hint must not overlap the query")
assert(styles.enter.bold and styles[" open"].fg and not styles[" open"].bold)
assert(row_text[8]:find("esc/ctrl+q close", 1, true))
assert(row_text[3]:find("first/", 1, true) and row_text[4]:find("second/", 1, true))
block_type.key(picker, { key = "enter" })
block_type.draw(picker, frame)
assert(row_text[1]:find("first/", 1, true), "the viewer heading must show the distinguishing directory")
assert(row_text[8] == "enter run   esc/← back   ctrl+q close")
frame.width = 26
row_text = {}
block_type.draw(picker, frame)
assert(row_text[7]:find("─", 1, true), "the viewer menu separates shortcuts from choices")
assert(row_text[8] == "esc/← back   ctrl+q close")
frame.width = 43

reopen()
for i = 1, 12 do
	picker.cache.matches[i] = { path = "file" .. i }
end
picker.cache.index = 12
frame.height = 12
row_text = {}
block_type.draw(picker, frame)
assert(row_text[9] == "› file12" and not row_text[10], "leave space between the selection and the divider")
assert(row_text[11]:find("─", 1, true) and row_text[12]:find("close", 1, true))
frame.height = 4
row_text = {}
block_type.draw(picker, frame)
assert(row_text[3] == "› file12" and row_text[4]:find("close", 1, true), "keep the result in a short pane")
frame.height = 8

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
assert(row_text[2]:find("Reopen Quick Open", 1, true))
assert(row_text[8]:find("esc/ctrl+q close", 1, true))
local before_dismissal = detached
block_type.key(picker, { key = "q", text = "q" })
assert(detached == before_dismissal and not picker.cache.dismissed, "q cannot dismiss an invalidated picker")
block_type.key(picker, { key = "ctrl+q" })
assert(detached == before_dismissal + 1, "an invalidated picker can still be dismissed")
print("Rex picker block tests passed")
