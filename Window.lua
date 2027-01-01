-- Player Notes: the notes window (/note) with search, the options, "/note set <setting> <value>" and the
-- Settings > AddOns entry, on EverlookUI. Notes stay in PlayerNotesDB on this computer only.
local ADDON, ns = ...
local UI = LibStub("EverlookUI-1")
local U = ns.Util

local app = UI:NewApp({
	name = "Player Notes",
	addon = ADDON,
	banner = "Interface\\AddOns\\" .. ADDON .. "\\Media\\NotesBanner", -- the night picture on top of the first page and on its /edb page
	slash = "/note",
	aliases = { "/playernotes" },
	shortSettings = false, -- "/note <text>" notes your target, so settings are "/note set chat off"
	chatSearch = false,    -- and "/note search <words>" would be a note; "/note search" alone opens the search box
	windowDesc = "the notes window: every note, search, settings",
	subtitle = "Notes on players",
	frameName = "PlayerNotes",
	tagline = "Your own notes on players, shown in tooltips, chat, menus and lists. They never leave this computer.",
	accent = { 1, 0.70, 0.28 },
	position = function() return ns.db end,
})
ns.app = app

-- For /note help (Core.lua's ns.RunSlash reads the words; these lines only list them, in the shared format).
app:Command("<text>", "<text>", "a note on your target")
app:Command("<name> <text>", "Name <text>", "a note on anyone (Name-Realm, or @Name with a player targeted)")
app:Command("<name>", "Name", "show a note;  /note del Name  deletes it")
app:Command("list", "list", "every note in chat")
app:StatusLines(function()
	local n = 0
	for _ in pairs(ns.db and ns.db.notes or {}) do n = n + 1 end
	local out = { n .. " notes, kept only on this computer. Or right-click a player > Add note." }
	if (ns.namelessNotes or 0) > 0 then
		out[#out + 1] = ns.namelessNotes .. " saved without a realm (the game didn't say it). They show for players of your"
			.. " own realm, and get the realm when you change them."
	end
	return out
end)

local function O() return ns.db.options end
-- more words the window's search finds a setting by
local KEYWORDS = {
	tooltip = { "mouseover", "hover" },
	chat = { "messages", "prefix" },
	chatLength = { "length", "truncate", "shorten", "characters", "cut" },
	menu = { "right-click", "context menu", "dropdown" },
	groupJoin = { "party", "raid", "alert", "joins", "warning" },
	hover = { "lfg", "group finder", "who list", "friends list", "guild roster" },
	color = { "colour", "text" },
	ignored = { "ignore", "ignore list", "blocked", "/ignore" },
}
local function Opt(key, kind, label, desc, extra)
	local def = {
		key = key:lower(), type = kind, label = label, desc = desc, keywords = KEYWORDS[key],
		get = function() return O()[key] end,
		set = function(v) O()[key] = v end,
	}
	for k, v in pairs(extra or {}) do def[k] = v end
	return app:Setting(def)
end

Opt("tooltip", "bool", "In tooltips", "The note is the last line when you mouse over the player.")
Opt("chat", "bool", "In chat, in front of their messages", "Say, yell, whispers, party, raid, guild, channels and instance chat.")
Opt("chatLength", "number", "How much of the note chat shows (letters)", "A longer note is cut short with \"...\" in chat; the tooltip and this window show all of it.",
	{ min = 10, max = 120, step = 5, disabled = function() return not O().chat end })
Opt("menu", "bool", "Under their name in right-click menus", "Add note / Edit note is always in the menu.")
Opt("groupJoin", "bool", "A chat line when a noted player joins your group")
Opt("ignored", "bool", "A note when you ignore a player",
	"\"Ignored - 1 Jan 2027 22:41\" goes in front of their note; it comes off when you stop ignoring them. Your own text stays.")
Opt("hover", "bool", "Beside the group finder, who, friends and guild lists", "A small note box next to the list's own tooltip.")
-- the shared EverlookTooltip switch: an opaque tooltip background (saved with the options)
do
	local Tip = LibStub("EverlookTooltip-1", true)
	if Tip and Tip.SolidSetting then Tip:SolidSetting(app, O) end
end
Opt("color", "color", "Note colour", nil, {
	set = function(v) O().color = { v[1], v[2], v[3] } end,
	after = function() ns.ApplyColor() end,
})

-- Every note, sorted by name, matching the search (name or note text, any case).
-- The window asks twice per redraw (the count and the list): the answer is kept until a note or the search changes.
-- Each name is put in lower case once per sort, not at every comparison.
local search = ""
local kept, keptQuery, keptNotes
local sortKey = {}
local function byName(a, b) return sortKey[a] < sortKey[b] end
function ns.Filtered(query)
	query = (query or search):lower()
	local notes = ns.db and ns.db.notes or {}
	if kept and keptQuery == query and keptNotes == notes then return kept end
	local rows = {}
	for _, e in pairs(notes) do
		local label = ns.Label(e):lower()
		if query == "" or label:find(query, 1, true) or e.text:lower():find(query, 1, true) then
			rows[#rows + 1] = e
			sortKey[e] = label
		end
	end
	table.sort(rows, byName)
	for e in pairs(sortKey) do sortKey[e] = nil end
	kept, keptQuery, keptNotes = rows, query, notes
	return rows
end
ns.listeners[#ns.listeners + 1] = function() kept = nil end

-- Enter in the notes box: add/edit when the text is a player name that is not just a search hit on note text.
function ns.EnterAdds(text)
	local name = U.Trim(text or "")
	local key = ns.Key(name)
	if not key then return false end
	for _, e in ipairs(ns.Filtered(name)) do
		if ns.Key(e.name, e.realm) ~= key then return false end
	end
	return true
end

local function Count()
	local n = 0
	for _ in pairs(ns.db and ns.db.notes or {}) do n = n + 1 end
	return n
end

-- "12 notes, 3 of them this week" or "No notes yet."
function ns.Summary()
	local n, week = 0, 0
	local since = time() - 7 * 86400
	for _, e in pairs(ns.db and ns.db.notes or {}) do
		n = n + 1
		if e.date and e.date >= since then week = week + 1 end
	end
	if n == 0 then return "No notes yet." end
	local s = n == 1 and "1 note" or (n .. " notes")
	if week == n then s = s .. (n == 1 and ", from this week" or ", all from this week")
	elseif week > 0 then s = s .. ", " .. week .. " of them this week" end
	return s
end

local function TargetName()
	local n, r = ns.UnitNameParts("target")
	if n and ns.Key(n, r) then return n, r end
end

app:Section("notes", "Notes", function(stack)
	-- the line under the title: what is true now; while you search, how many notes match
	UI.Header(stack, "Notes", function()
		if search ~= "" then
			local all = Count()
			return #ns.Filtered() .. " of " .. (all == 1 and "1 note" or (all .. " notes")) .. (#ns.Filtered() == 1 and " matches" or " match")
		end
		return ns.Summary()
	end)
	local list
	-- One box: typing searches names and notes; the button (or Enter on a player's name) adds or edits that
	-- player's note. A bad name says why, with an example.
	local function addNote(text, box)
		local name = U.Trim(text or "")
		if not ns.Key(name) then
			ns:Print(name == "" and "type a player's name first, like Bob or Bob-Realm."
				or ("'" .. U.Escape(name) .. "' is not a player name: letters only, like Bob or Bob-Realm."))
			return
		end
		box:ClearFocus()
		-- what you typed (and the search it makes) stays until the note is saved: cancelling the editor leaves the
		-- window as it was
		ns.OpenEditor(name, nil, function()
			if U.Trim(box:GetText() or "") ~= name then return end
			box:SetText("")
			search = ""
			stack:RefreshAll()
		end)
	end
	UI.Input(stack, {
		placeholder = "Search, or a name to add a note", width = 300,
		-- the line on the picture ("2 of 9 notes match") follows the search too
		onChange = function(text) search = U.Trim(text or ""); stack:RefreshAll() end,
		button = { label = "Add / edit note", width = 140, style = "accent", onClick = addNote },
		-- Enter adds a note only when the words are a player's name and no note text matches them (that is a
		-- search); otherwise it just leaves the box with the search in place
		onEnter = function(text, box) if ns.EnterAdds(text) then addNote(text, box) end end,
	})
	UI.ButtonRow(stack, {
		{ label = "Note on my target", width = 300, onClick = function()
			local n, r = TargetName()
			if n then ns.OpenEditor(n, r) else ns:Print("target a player first.") end
		end },
		refresh = function(row)
			local n, r = TargetName()
			row.buttons[1]:SetText(n and ("Note on " .. ns.Label({ name = n, realm = r or ns.OwnRealm() })) or "Note on my target (none targeted)")
			row.buttons[1]:SetUsable(n ~= nil)
		end,
	})
	-- nothing to list: say which of the two it is (no notes at all, or none with these words)
	local function emptyText()
		if Count() == 0 then return false end -- the block below says it
		if ns.EnterAdds(search) then return "No note on " .. U.Escape(search) .. " yet. Enter adds one." end
		return "No note has \"" .. U.Escape(U.Short(search, 30)) .. "\" in it."
	end
	UI.Empty(stack, { icon = "note", shown = function() return Count() == 0 end,
		text = "No notes yet. Type a name above, or right-click a player and pick Add note." })
	list = UI.List(stack, {
		items = function() return ns.Filtered() end,
		rowHeight = 40,
		empty = emptyText,
		first = 30, -- a long list fills its first rows at once and the rest in small pieces
		title = function(e) return ns.Label(e) end,
		detail = function(e) return ns.COLOR .. U.Escape(e.text) .. "|r  |cff8d94a3" .. ns.When(e) .. "|r" end,
		tooltip = function(e) return { ns.Label(e), U.Escape(e.text), "|cff8d94a3Set " .. ns.Date(e) .. "|r" } end,
		onClick = function(e) ns.OpenEditor(e.name, e.realm) end,
		buttons = {
			{ label = "Edit", width = 60, onClick = function(e) ns.OpenEditor(e.name, e.realm) end },
			{ label = "Delete", width = 70, style = "danger", confirm = true, onClick = function(e)
				ns.Delete(e.name, e.realm) -- the row leaving the list says it; no chat line
			end },
		},
	})
end)

app:Section("options", "Settings", function(stack)
	UI.Header(stack, "Where notes show", "Turn off any place you don't want to see them.")
	app:Widget(stack, "tooltip")
	if app:GetSetting("tipsolid") then app:Widget(stack, "tipsolid") end
	app:Widget(stack, "chat")
	app:Widget(stack, "chatlength")
	app:Widget(stack, "menu")
	app:Widget(stack, "groupjoin")
	app:Widget(stack, "hover")
	UI.Header(stack, "Automatic notes")
	app:Widget(stack, "ignored")
	UI.Header(stack, "Look")
	app:Widget(stack, "color")
	UI.Header(stack, "Privacy")
	UI.Note(stack, "Notes are stored only on this computer, shared by your characters. Player Notes never sends them anywhere: nobody else can see them.")
	UI.Header(stack, "Chat commands")
	UI.Note(stack, "/note  this window\n/note <text>  note on your target\n/note Name <text>  note on anyone (Name-Realm for other realms)\n/note Name  show a note,  /note del Name  delete it\n/note list  every note in chat\n/note set chat off  change a setting (/note settings lists them)\n/note help  all of this in chat")
end)

-- The window follows note changes made anywhere (editor, menus, chat).
ns.listeners[#ns.listeners + 1] = function() app:Refresh() end

-- "Note on <target>" follows your target while the window is open.
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:SetScript("OnEvent", function() if app:IsShown() then app:Refresh() end end)

-- The page in the EverlookDB window (/edb): how many notes, and a note on your target in one click.
local function TargetLabel()
	local n, r = TargetName()
	if n then return ns.Label({ name = n, realm = r or ns.OwnRealm() }), n, r end
end
local function NoteOnTarget()
	local _, n, r = TargetLabel()
	if n then ns.OpenEditor(n, r) end
end

if UI.RegisterHomePage then
	ns.home = UI.RegisterHomePage({
		addon = ADDON,
		status = function()
			local n = Count()
			if n == 0 then return "No notes yet. Right-click a player > Add note." end
			return ns.Summary()
		end,
		rows = {
			{ label = "Notes list", icon = "list", desc = "Every note, with a search over names and notes.",
				value = function() return tostring(Count()) end,
				onClick = function() app:Open("notes") end },
			{ label = "Note on my target", icon = "target", action = true, desc = "Add or edit the note on the player you have targeted.",
				value = function() return (TargetLabel()) end,
				shown = function() return TargetName() ~= nil end,
				onClick = NoteOnTarget },
			{ label = "Settings", icon = "sliders", desc = "Where notes show: tooltips, chat, menus, group joins.",
				onClick = function() app:Open("options") end },
		},
		primary = {
			label = function()
				local label = TargetLabel()
				return label and ("Note on " .. label) or "Open notes"
			end,
			onClick = function()
				if TargetName() then NoteOnTarget() else app:Open("notes") end
			end,
		},
		open = function() app:Open("notes") end,
		settings = function() app:Open("options") end,
	})
end
