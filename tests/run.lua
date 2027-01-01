-- Offline test run for Player Notes. Loads the addon in TOC order against wowmock.lua
-- (secret values throw on compare/index/math) and drives notes, slash, chat, menus,
-- tooltips, group joins and the hover hint through it.
local ROOT = ...
local ADDON = "PlayerNotes"
local ns = {}
local failures, passes = {}, 0

local function step(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passes = passes + 1
		print("  ok   " .. name)
	else
		failures[#failures + 1] = name .. ": " .. tostring(err)
		print("  FAIL " .. name .. "\n         " .. tostring(err))
	end
end
local function check(cond, msg) if not cond then error(msg, 2) end end
local function eq(a, b, what) if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function S(v) return MOCK.Secret(v) end
local function lastLog() return MOCK.log[#MOCK.log] or "" end

------------------------------------------------------------------------
-- Extra API this addon uses
------------------------------------------------------------------------
time, date = os.time, os.date
UNKNOWNOBJECT = "Unknown"
GetNormalizedRealmName = function() return "MockRealm" end

MOCK.menuTags = {}
Menu = { ModifyMenu = function(tag, fn) MOCK.menuTags[tag] = fn end }
MenuUtil = { CreateTitle = function(text) return { kind = "title", text = text } end }
local function MenuRoot()
	local root = { items = { { kind = "title", text = "Name" } } }
	function root:Insert(d, i) table.insert(self.items, i or #self.items + 1, d) end
	function root:CreateDivider() self.items[#self.items + 1] = { kind = "divider" } end
	function root:CreateButton(text, fn) local b = { kind = "button", text = text, fn = fn }; self.items[#self.items + 1] = b; return b end
	return root
end

MOCK.tooltipCalls = {}
TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) MOCK.tooltipCalls[kind] = fn end }

MOCK.chatFilters = {}
ChatFrameUtil = { AddMessageEventFilter = function(event, fn) MOCK.chatFilters[event] = fn end }

MOCK.foci = {}
GetMouseFoci = function() return MOCK.foci end

local lfgResults = {}
C_LFGList = {
	GetSearchResultInfo = function(id) local r = lfgResults[id]; return r and { numMembers = #r.members } end,
	GetSearchResultLeaderInfo = function(id) local r = lfgResults[id]; return r and { name = r.members[1] } end,
	GetSearchResultPlayerInfo = function(id, i) local r = lfgResults[id]; return r and r.members[i] and { name = r.members[i], isLeader = i == 1 } end,
}
LFGBrowseFrame = { GetParent = function() return nil end }
FRIENDS_BUTTON_TYPE_BNET, FRIENDS_BUTTON_TYPE_WOW = 2, 3
C_FriendList = { GetFriendInfoByIndex = function(i) return { name = "Pal" .. i } end }

-- Taint guard: record every global the addon assigns, and any hooksecurefunc use.
local hooks = 0
hooksecurefunc = function() hooks = hooks + 1 end
local globalWrites = {}
local addonEnv = setmetatable({}, {
	__index = _G,
	__newindex = function(_, k, v) globalWrites[k] = true; _G[k] = v end,
})
local OWN_GLOBALS = { PlayerNotesDB = true, SLASH_PLAYERNOTES1 = true, SLASH_PLAYERNOTES2 = true, LibStub = true } -- LibStub: embedded library loader

------------------------------------------------------------------------
step("load TOC files", function()
	local toc = assert(io.open(ROOT .. "/PlayerNotes.toc")):read("*a")
	for line in toc:gmatch("[^\r\n]+") do
		if not line:match("^%s*#") and line:match("%.lua%s*$") then
			local chunk, err = loadfile(ROOT .. "/" .. line:gsub("%s+$", ""))
			if not chunk then error("syntax: " .. err) end
			setfenv(chunk, addonEnv)
			chunk(ADDON, ns)
		end
	end
	check(SlashCmdList.PLAYERNOTES, "slash command missing")
end)

step("ADDON_LOADED sets up storage, menus, tooltips and chat filters", function()
	MOCK.Fire("ADDON_LOADED", ADDON)
	check(PlayerNotesDB and PlayerNotesDB.notes and ns.db == PlayerNotesDB, "db not initialised")
	for _, tag in ipairs({ "PLAYER", "PARTY", "RAID_PLAYER", "FRIEND", "ENEMY_PLAYER", "TARGET", "FOCUS", "COMMUNITIES_GUILD_MEMBER" }) do
		check(MOCK.menuTags["MENU_UNIT_" .. tag], "menu tag not registered: " .. tag)
	end
	check(MOCK.tooltipCalls[Enum.TooltipDataType.Unit], "unit tooltip post-call missing")
	for _, ev in ipairs({ "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_WHISPER", "CHAT_MSG_PARTY", "CHAT_MSG_RAID", "CHAT_MSG_GUILD", "CHAT_MSG_CHANNEL", "CHAT_MSG_INSTANCE_CHAT" }) do
		check(MOCK.chatFilters[ev] == ns.ChatFilter, "chat filter missing: " .. ev)
	end
	MOCK.Fire("PLAYER_ENTERING_WORLD")
end)

step("name normalization", function()
	local key, name, realm = ns.Key("bob")
	eq(key, "bob-mockrealm", "key"); eq(name, "Bob", "name"); eq(realm, "MockRealm", "realm")
	eq(ns.Key("BOB"), "bob-mockrealm", "case-insensitive")
	eq(ns.Key("Bob-MockRealm"), "bob-mockrealm", "own realm spelled out")
	eq(ns.Key("Bob-Some Realm"), "bob-somerealm", "realm with space")
	eq(ns.Key("Bob", "Azjol-Nerub"), "bob-azjolnerub", "realm with hyphen")
	eq(ns.Key("Bob-Azjol-Nerub"), "bob-azjolnerub", "name-realm with hyphen")
	eq(ns.Key("  Bob  "), "bob-mockrealm", "trimmed")
	eq(ns.Key("Zoë"), "zoë-mockrealm", "non-ASCII name")
	eq(ns.Key(S("Bob")), nil, "secret name")
	eq(ns.Key("Bob", S("Realm")), nil, "secret realm")
	eq(ns.Key(""), nil, "empty"); eq(ns.Key(nil), nil, "nil")
	eq(ns.Key("two words"), nil, "spaces"); eq(ns.Key("x1"), nil, "digits"); eq(ns.Key("Unknown"), nil, "unknown")
	eq(ns.Label({ name = "Bob", realm = "MockRealm" }), "Bob", "own-realm label")
	eq(ns.Label({ name = "Bob", realm = "Other" }), "Bob-Other", "other-realm label")
end)

step("set, get, edit, delete", function()
	local e = ns.Set("bob", nil, "cool healer")
	check(e and e.text == "cool healer" and e.name == "Bob" and type(e.date) == "number", "set failed")
	eq(ns.Get("BOB-MockRealm"), e, "get by other spelling")
	ns.Set("Bob", nil, "  piece of\nshit  ")
	eq(ns.Get("bob").text, "piece of shit", "cleaned text")
	ns.Set("Bob", nil, string.rep("a", 400))
	check(#ns.Get("bob").text <= ns.MAX_LEN, "text not capped")
	check(ns.Delete("bob"), "delete returned false")
	eq(ns.Get("bob"), nil, "after delete")
	check(not ns.Delete("bob"), "second delete should be false")
	ns.Set("Bob", nil, "x"); ns.Set("Bob", nil, "")
	eq(ns.Get("bob"), nil, "empty text deletes")
	eq(ns.Set(S("Bob"), nil, "x"), nil, "secret name is ignored")
	eq(ns.Util.Short("abcdef", 3), "abc...", "short")
	eq(ns.Util.Short("aéz", 2), "a...", "short keeps UTF-8 whole")
end)

step("slash parsing", function()
	ns.Set("Known", nil, "already noted")
	local T = { "Targ", nil }
	local cases = {
		{ "", nil, { cmd = "window" } },
		{ "", T, { cmd = "window" } },
		{ "settings", T, { cmd = "settings" } },
		{ "get", T, { cmd = "settings" } },
		{ "status", T, { cmd = "verb", text = "status" } },
		{ "version", nil, { cmd = "verb", text = "version" } },
		{ "search", T, { cmd = "verb", text = "search" } },
		{ "ai", T, { cmd = "verb", text = "ai" } },
		{ "apply", T, { cmd = "verb", text = "apply" } },
		{ "ai is cool", T, { cmd = "set", name = "Targ", text = "ai is cool" } },
		{ "get chat", T, { cmd = "verb", text = "get chat" } },
		{ "status is unknown", T, { cmd = "set", name = "Targ", text = "status is unknown" } },
		{ "get well soon", T, { cmd = "set", name = "Targ", text = "get well soon" } },
		{ "set chat off", T, { cmd = "setting", text = "chat off" } },
		{ "Set cool guy", nil, { cmd = "set", name = "Set", text = "cool guy" } },
		{ "help", T, { cmd = "help" } },
		{ "list", nil, { cmd = "list" } },
		{ "cool healer", T, { cmd = "set", name = "Targ", text = "cool healer" } },
		{ "ninjalooted axe in ZF", T, { cmd = "set", name = "Targ", text = "ninjalooted axe in ZF" } },
		{ "Bob cool healer", nil, { cmd = "set", name = "Bob", text = "cool healer" } },
		{ "Bob-Other cool healer", T, { cmd = "set", name = "Bob-Other", text = "cool healer" } },
		{ "@Bob cool", T, { cmd = "set", name = "Bob", text = "cool" } },
		{ "Known", T, { cmd = "show", name = "Known" } },
		{ "Known new text", T, { cmd = "set", name = "Known", text = "new text" } },
		{ "targ is great", T, { cmd = "set", name = "targ", text = "is great" } },
		{ "Bob", nil, { cmd = "show", name = "Bob" } },
		{ "del Bob", nil, { cmd = "del", name = "Bob" } },
		{ "delete Bob-Other", T, { cmd = "del", name = "Bob-Other" } },
		{ "del", T, { cmd = "del", name = "Targ" } },
		{ "x1 hello", nil, { cmd = "bad", name = "x1" } },
		{ "hepl", T, { cmd = "typo", text = "hepl" } },
		{ "lsit", T, { cmd = "typo", text = "lsit" } },
		{ "setings", nil, { cmd = "typo", text = "setings" } },
		{ "hepl me out", T, { cmd = "set", name = "Targ", text = "hepl me out" } },
		{ "@hepl", T, { cmd = "show", name = "hepl" } },
		{ "noob", T, { cmd = "set", name = "Targ", text = "noob" } },
		{ "great", T, { cmd = "set", name = "Targ", text = "great" } },
		{ "bad", T, { cmd = "set", name = "Targ", text = "bad" } },
	}
	for _, c in ipairs(cases) do
		local p = ns.ParseSlash(c[1], c[2])
		for k, v in pairs(c[3]) do eq(p[k], v, "'" .. c[1] .. "' " .. k) end
		for _, k in ipairs({ "cmd", "name", "text" }) do
			if c[3][k] == nil then eq(p[k], nil, "'" .. c[1] .. "' " .. k) end
		end
	end
	eq(ns.ParseSlash(S("x"), nil).cmd, "help", "secret input")
	eq(ns.ParseSlash("hepl", T).near, "help", "typo suggestion")
	-- a player with a note called Lisa is no slip of "list"
	ns.Set("Lisa", nil, "friend")
	eq(ns.ParseSlash("lisa", T).cmd, "show", "noted name that looks like a command")
	ns.Delete("Lisa")
	eq(ns.ParseSlash("Targ", { "Targ" }).cmd, "show", "target's own name")
end)

step("slash end to end", function()
	SlashCmdList.PLAYERNOTES("Ninja ninjalooted axe in ZF")
	eq(ns.Get("ninja").text, "ninjalooted axe in ZF", "set via slash")
	SlashCmdList.PLAYERNOTES("ninja")
	check(lastLog():find("ninjalooted"), "show printed: " .. lastLog())
	local before = #MOCK.log
	SlashCmdList.PLAYERNOTES("list")
	check(#MOCK.log > before and table.concat(MOCK.log, "\n", before + 1):find("Ninja"), "list printed")
	SlashCmdList.PLAYERNOTES("del Ninja")
	eq(ns.Get("ninja"), nil, "deleted via slash")
	-- target a player and note them
	MOCK.secretsOn = false
	MOCK.units.target = { name = "Targ" }
	SlashCmdList.PLAYERNOTES("cool healer")
	eq(ns.Get("Targ").text, "cool healer", "note on target")
	SlashCmdList.PLAYERNOTES("hepl")
	eq(ns.Get("Targ").text, "cool healer", "a typo became a note")
	check(lastLog():find("Did you mean /note help?", 1, true) and lastLog():find("/note @Targ hepl", 1, true), "typo reply: " .. lastLog())
	SlashCmdList.PLAYERNOTES("")
	check(PlayerNotesOptionsWindow and PlayerNotesOptionsWindow:IsShown(), "bare /note opens the notes window")
	SlashCmdList.PLAYERNOTES("")
	check(not PlayerNotesOptionsWindow:IsShown(), "bare /note closes it again")
	MOCK.units.target = nil
	MOCK.secretsOn = true
end)

step("chat filter: noted, unnoted and secret senders", function()
	ns.Set("Talker", "Other Realm", "ninjalooted axe in ZF and also some more words that are long")
	local hide, msg, author, extra = ns.ChatFilter(nil, "CHAT_MSG_SAY", "hello", "Talker-OtherRealm", "lang")
	eq(hide, false, "not hidden")
	check(msg:find("%[ninjalooted axe in ZF") and msg:find("hello$"), "prefixed: " .. tostring(msg))
	check(#msg < 80, "tag truncated")
	eq(author, "Talker-OtherRealm", "author passed on"); eq(extra, "lang", "extra args passed on")
	local r = { ns.ChatFilter(nil, "CHAT_MSG_SAY", "hello", "Nobody-MockRealm") }
	check(r[1] == false and r[2] == nil, "unnoted sender untouched")
	r = { ns.ChatFilter(nil, "CHAT_MSG_PARTY", "hello", S("Talker-OtherRealm")) }
	check(r[1] == false and r[2] == nil, "secret sender untouched")
	r = { ns.ChatFilter(nil, "CHAT_MSG_PARTY", S("hello"), "Talker-OtherRealm") }
	check(r[1] == false and r[2] == nil, "secret message untouched")
	-- with no notes at all, the sender's name is never even looked at
	local saved = ns.db.notes
	ns.db.notes = {}
	local keyCalls, key = 0, ns.Key
	ns.Key = function(...) keyCalls = keyCalls + 1; return key(...) end
	r = { ns.ChatFilter(nil, "CHAT_MSG_SAY", "hello", "Talker-OtherRealm") }
	ns.Key = key
	ns.db.notes = saved
	check(r[1] == false and r[2] == nil, "no notes: message untouched")
	eq(keyCalls, 0, "name work with zero notes")
	ns.Set("Pipe", nil, "a|cffff0000b")
	local _, m2 = ns.ChatFilter(nil, "CHAT_MSG_SAY", "hi", "Pipe")
	check(m2:find("a||cffff0000b", 1, true), "pipes escaped")
end)

step("unit tooltip line; secret names skipped", function()
	local lines = {}
	GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
	GameTooltip.GetUnit = function() return "Bob", "mouseover" end
	ns.Set("Bob", nil, "cool healer")
	MOCK.units.mouseover = { name = "Bob" }
	MOCK.secretsOn = true
	MOCK.tooltipCalls[Enum.TooltipDataType.Unit](GameTooltip, {})
	eq(#lines, 0, "secret unit name must add nothing")
	MOCK.secretsOn = false
	MOCK.tooltipCalls[Enum.TooltipDataType.Unit](GameTooltip, {})
	eq(lines[1], " ", "a blank line before the EverlookDB block")
	local plain = lines[2] and lines[2]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	eq(plain, "Note  cool healer", "tooltip line on the shared layout")
	check(lines[2]:find("^|c"), "label coloured")
	GameTooltip.GetUnit = function() return S("x"), S("mouseover") end
	MOCK.tooltipCalls[Enum.TooltipDataType.Unit](GameTooltip, { guid = S("Player-1") })
	eq(#lines, 2, "secret unit token adds nothing")
	MOCK.units.mouseover = nil
	MOCK.secretsOn = true
end)

step("right-click menus", function()
	ns.Set("Bob", nil, "cool healer")
	local root = MenuRoot()
	MOCK.menuTags.MENU_UNIT_FRIEND(nil, root, { name = "Bob-MockRealm", chatTarget = "Bob-MockRealm" })
	eq(root.items[2].kind, "title", "note title under name")
	check(root.items[2].text:find("cool healer"), "note title text")
	local btn = root.items[#root.items]
	eq(btn.text, "Edit note\226\128\166", "edit label")
	btn.fn()
	check(PlayerNotesEditor:IsShown(), "editor opened")
	eq(PlayerNotesEditor.title:GetText(), "Note on Bob", "editor title")
	PlayerNotesEditor:Hide()

	root = MenuRoot()
	MOCK.menuTags.MENU_UNIT_PLAYER(nil, root, { name = "Newguy", server = "Other Realm" })
	eq(root.items[#root.items].text, "Add note\226\128\166", "add label")
	eq(#root.items, 3, "no note title for unnoted")

	-- NPC target: no entry even though the menu has a name
	MOCK.secretsOn = false
	MOCK.units.target = { name = "Hogger" }
	local isPlayer = UnitIsPlayer
	UnitIsPlayer = function() return false end
	root = MenuRoot()
	MOCK.menuTags.MENU_UNIT_TARGET(nil, root, { unit = "target", name = "Hogger" })
	eq(#root.items, 1, "NPC menu untouched")
	UnitIsPlayer = isPlayer
	MOCK.units.target = nil
	MOCK.secretsOn = true

	root = MenuRoot()
	MOCK.menuTags.MENU_UNIT_PARTY(nil, root, { name = S("Bob") })
	eq(#root.items, 1, "secret name menu untouched")
	MOCK.units.party1 = { name = "Bob" }
	root = MenuRoot()
	MOCK.menuTags.MENU_UNIT_PARTY(nil, root, { unit = "party1", name = "Bob" })
	eq(#root.items, 1, "secret unit name menu untouched")
	MOCK.units.party1 = nil
end)

step("editor: Enter saves, Escape closes, Delete deletes", function()
	local f = ns.OpenEditor("Edited", "Other")
	check(f:IsShown(), "shown")
	eq(f.title:GetText(), "Note on Edited-Other", "title")
	check(f.titleBar and f.title == f.titleBar.title, "the editor has the title bar")
	check(f.eluiClose and f.eluiClose:GetParent() == f.titleBar, "close sits in the title bar")
	f.eluiClose:GetScript("OnClick")(f.eluiClose)
	check(not f:IsShown(), "the title bar close closes")
	ns.OpenEditor("Edited", "Other")
	f.box:SetText("great tank")
	local logged0 = #MOCK.log
	f.box:GetScript("OnEnterPressed")(f.box)
	eq(ns.Get("Edited-Other").text, "great tank", "saved")
	eq(#MOCK.log, logged0, "chat line on save")
	check(not f:IsShown(), "closed after save")
	ns.OpenEditor("Edited", "Other")
	eq(f.box:GetText(), "great tank", "prefilled")
	f:GetScript("OnKeyDown")(f, "ESCAPE")
	check(not f:IsShown(), "escape closes")
	ns.OpenEditor("Edited", "Other")
	local logged = #MOCK.log
	f:Delete()
	eq(ns.Get("Edited-Other"), nil, "deleted")
	eq(#MOCK.log, logged, "chat lines from the editor")
	MOCK.combat = true
	ns.OpenEditor("Edited", "Other")
	f:GetScript("OnKeyDown")(f, "ESCAPE")
	check(not f:IsShown(), "escape closes in combat")
	MOCK.combat = false
end)

step("group join prints once per noted newcomer", function()
	ns.Set("Ganker", nil, "ninjalooted axe in ZF")
	MOCK.secretsOn = false
	MOCK.SetGroup(3, false)
	MOCK.units.party1.name, MOCK.units.party2.name = "Healer", "Ganker"
	local before = #MOCK.log
	MOCK.Fire("GROUP_ROSTER_UPDATE")
	eq(#MOCK.log - before, 1, "one line")
	check(lastLog():find("Ganker") and lastLog():find("ninjalooted"), "line text: " .. lastLog())
	MOCK.Fire("GROUP_ROSTER_UPDATE")
	eq(#MOCK.log - before, 1, "no repeat")
	MOCK.SetGroup(1, false); MOCK.Fire("GROUP_ROSTER_UPDATE")
	-- several noted players at once (joining a raid): one line for all of them
	ns.Set("Healer", nil, "cool healer")
	before = #MOCK.log
	MOCK.SetGroup(4, false)
	MOCK.units.party1.name, MOCK.units.party2.name, MOCK.units.party3.name = "Healer", "Ganker", "Nobody"
	MOCK.Fire("GROUP_ROSTER_UPDATE")
	eq(#MOCK.log - before, 1, "one line for two noted newcomers")
	check(lastLog():find("Noted players joined", 1, true) and lastLog():find("Ganker", 1, true) and lastLog():find("Healer", 1, true)
		and not lastLog():find("Nobody", 1, true), "summary line: " .. lastLog())
	ns.Delete("Healer")
	MOCK.SetGroup(1, false); MOCK.Fire("GROUP_ROSTER_UPDATE")
	before = #MOCK.log
	MOCK.secretsOn = true
	MOCK.SetGroup(5, true)
	for i = 2, 5 do MOCK.units["raid" .. i].name = "Ganker" end
	MOCK.Fire("GROUP_ROSTER_UPDATE") -- secret names: skipped, no error
	eq(#MOCK.log - before, 0, "secret names skipped")
	MOCK.SetGroup(1, false); MOCK.Fire("GROUP_ROSTER_UPDATE")
end)

step("party and raid frames: the note shows when the game hides who the frame is", function()
	local lines = {}
	GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
	ns.Set("Healer", nil, "cool healer")
	MOCK.secretsOn = false
	MOCK.SetGroup(3, false)
	MOCK.units.party1.name = "Healer"
	MOCK.Fire("GROUP_ROSTER_UPDATE")          -- names readable: remembered per unit token
	MOCK.secretsOn = true                     -- now (in a dungeon) the game hides them
	GameTooltip.GetUnit = function() return S("x"), S("party1") end
	local frame = { unit = "party1" }
	GameTooltip.GetOwner = function() return frame end
	MOCK.tooltipCalls[Enum.TooltipDataType.Unit](GameTooltip, { guid = S("Player-1") })
	local found = false
	for _, l in ipairs(lines) do if tostring(l):find("cool healer", 1, true) then found = true end end
	check(found, "note on a party frame's tooltip")
	GameTooltip.GetOwner = nil
	MOCK.secretsOn = false
	ns.Delete("Healer")
	MOCK.SetGroup(1, false); MOCK.Fire("GROUP_ROSTER_UPDATE")
	MOCK.secretsOn = true
end)

step("hover hint: who, friends, roster, group finder; secret names skipped", function()
	local function fs(t) return { GetText = function() return t end } end
	local function row(fields, parent)
		fields.GetParent = function() return parent end
		return fields
	end
	ns.Set("Bob", nil, "cool healer")
	-- who row
	MOCK.foci = { row({ Name = fs("Bob"), Class = fs("Priest"), Level = fs("60"), Variable = fs("Orgrimmar") }) }
	ns.UpdateHover()
	check(PlayerNotesHint and PlayerNotesHint:IsShown(), "who hint shown")
	eq(PlayerNotesHint.text:GetText(), "Note: cool healer", "who hint text")
	-- unnoted row hides it
	MOCK.foci = { row({ Name = fs("Other"), Class = fs("Priest"), Level = fs("60"), Variable = fs("x") }) }
	ns.UpdateHover()
	check(not PlayerNotesHint:IsShown(), "hidden for unnoted")
	-- friends row
	ns.Set("Pal4", nil, "")
	ns.Set("Pal", nil, "old friend")
	C_FriendList.GetFriendInfoByIndex = function() return { name = "Pal" } end
	MOCK.foci = { row({ buttonType = FRIENDS_BUTTON_TYPE_WOW, id = 4 }) }
	ns.UpdateHover()
	eq(PlayerNotesHint.text:GetText(), "Note: old friend", "friends hint")
	-- guild/community roster row
	MOCK.foci = { row({ memberInfo = { name = "Bob-MockRealm" }, GetMemberList = function() end }) }
	ns.UpdateHover()
	eq(PlayerNotesHint.text:GetText(), "Note: cool healer", "roster hint")
	-- group finder listing: leader + members
	lfgResults[7] = { members = { "Leader", "Bob", "Pal" } }
	local scroll = row({}, LFGBrowseFrame)
	MOCK.foci = { row({ resultID = 7 }, scroll) }
	ns.UpdateHover()
	local t = PlayerNotesHint.text:GetText()
	check(t:find("Bob:|r cool healer", 1, true) and t:find("Pal:|r old friend", 1, true), "lfg hint: " .. t)
	-- listing outside the group finder is ignored
	MOCK.foci = { row({ resultID = 7 }, nil) }
	ns.UpdateHover()
	check(not PlayerNotesHint:IsShown(), "resultID outside LFGBrowseFrame ignored")
	-- secret names on a row
	MOCK.foci = { row({ memberInfo = { name = S("Bob") }, GetMemberList = function() end }) }
	ns.UpdateHover()
	check(not PlayerNotesHint:IsShown(), "secret roster name skipped")
	lfgResults[8] = { members = { S("Bob") } }
	MOCK.foci = { row({ resultID = 8 }, scroll) }
	ns.UpdateHover()
	check(not PlayerNotesHint:IsShown(), "secret lfg name skipped")
	MOCK.foci = {}
	ns.UpdateHover()
	check(not PlayerNotesHint:IsShown(), "nothing hovered")
end)

step("hover watch runs only while a social or group finder window is open", function()
	local w = ns.hoverWatcher
	check(w and not w:IsShown(), "mouse watched with no list window open")
	local friends = CreateFrame("Frame", "FriendsFrame")
	friends:Hide()
	ns.WatchHoverWindows()
	check(not w:IsShown(), "watched while the friends window is closed")
	friends:Show()
	check(w:IsShown(), "not watching while the friends window is open")
	friends:Hide()
	check(not w:IsShown(), "still watching after the friends window closed")
	-- a window that loads on demand is picked up when its addon loads
	local communities = CreateFrame("Frame", "CommunitiesFrame")
	communities:Hide()
	MOCK.Fire("ADDON_LOADED", "Blizzard_Communities")
	communities:Show()
	check(w:IsShown(), "late-loaded guild window not watched")
	MOCK.combat = true
	check(w:IsShown(), "combat changes nothing while the window is open")
	MOCK.combat = false
	communities:Hide()
	check(not w:IsShown(), "still watching after the guild window closed")
	FriendsFrame, CommunitiesFrame = nil, nil
end)

step("options: defaults; a file from before options keeps its notes and gets them", function()
	local o = PlayerNotesDB.options
	for _, k in ipairs({ "tooltip", "chat", "menu", "groupJoin", "hover" }) do eq(o[k], true, k) end
	eq(o.chatLength, 40, "chatLength")
	eq(ns.COLOR, "|cffffb347", "note colour unchanged by default")
	local saved = PlayerNotesDB
	PlayerNotesDB = { version = 1, notes = { ["bob-mockrealm"] = { name = "Bob", realm = "MockRealm", text = "x", date = 1 } } }
	ns.InitDB()
	check(PlayerNotesDB.notes["bob-mockrealm"].text == "x", "notes lost")
	eq(PlayerNotesDB.options.chat, true, "option not filled")
	eq(PlayerNotesDB.options.chatLength, 40, "chatLength not filled")
	PlayerNotesDB = { version = 1, notes = {}, options = { chat = false, color = { 0, 1, 0 } } }
	ns.InitDB()
	eq(PlayerNotesDB.options.chat, false, "saved option overwritten")
	eq(ns.COLOR, "|cff00ff00", "saved colour not applied")
	PlayerNotesDB = saved
	ns.InitDB()
	eq(ns.COLOR, "|cffffb347", "colour back")
end)

step("options switch each place off, from chat with /note set", function()
	ns.Set("Opty", nil, "watch out for him")
	MOCK.log = {}
	SlashCmdList.PLAYERNOTES("set chat off")
	eq(PlayerNotesDB.options.chat, false, "chat off")
	check(lastLog():find("off", 1, true), "reply: " .. lastLog())
	local r = { ns.ChatFilter(nil, "CHAT_MSG_SAY", "hi", "Opty") }
	check(r[1] == false and r[2] == nil, "chat tag with chat off")
	SlashCmdList.PLAYERNOTES("set chat on")
	SlashCmdList.PLAYERNOTES("set chatlength 10")
	eq(PlayerNotesDB.options.chatLength, 10, "chatlength")
	local _, m = ns.ChatFilter(nil, "CHAT_MSG_SAY", "hi", "Opty")
	check(m:find("[watch out...]", 1, true), "short tag: " .. tostring(m))
	SlashCmdList.PLAYERNOTES("set chatlength 500")
	eq(PlayerNotesDB.options.chatLength, 10, "out of range accepted")
	check(lastLog():find("Example: /note set chatlength", 1, true), "range reply: " .. lastLog())
	SlashCmdList.PLAYERNOTES("set chatlength 40")
	SlashCmdList.PLAYERNOTES("set tooltip off")
	local lines = {}
	GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
	GameTooltip.GetUnit = function() return "Opty", "mouseover" end
	MOCK.secretsOn = false
	MOCK.units.mouseover = { name = "Opty" }
	MOCK.tooltipCalls[Enum.TooltipDataType.Unit](GameTooltip, {})
	eq(#lines, 0, "tooltip line with tooltip off")
	SlashCmdList.PLAYERNOTES("set tooltip on")
	MOCK.tooltipCalls[Enum.TooltipDataType.Unit](GameTooltip, {})
	eq(#lines, 2, "tooltip back on (blank line and note)")
	MOCK.units.mouseover = nil
	MOCK.secretsOn = true
	SlashCmdList.PLAYERNOTES("set menu off")
	local root = MenuRoot()
	MOCK.menuTags.MENU_UNIT_FRIEND(nil, root, { name = "Opty-MockRealm" })
	eq(#root.items, 3, "note line in menu with menu off")
	eq(root.items[3].text, "Edit note\226\128\166", "edit entry stays")
	SlashCmdList.PLAYERNOTES("set menu on")
	SlashCmdList.PLAYERNOTES("set color 00ff00")
	eq(ns.COLOR, "|cff00ff00", "colour applied")
	SlashCmdList.PLAYERNOTES("set color ffb347")
	eq(ns.COLOR, "|cffffb347", "colour back")
	SlashCmdList.PLAYERNOTES("set hover off")
	ns.Set("Bob", nil, "cool healer")
	local function fs(t) return { GetText = function() return t end } end
	MOCK.foci = { { Name = fs("Bob"), Class = fs("Priest"), Level = fs("60"), Variable = fs("x"), GetParent = function() end } }
	ns.UpdateHover()
	check(not (PlayerNotesHint and PlayerNotesHint:IsShown()), "hint with hover off")
	SlashCmdList.PLAYERNOTES("set hover on")
	ns.UpdateHover()
	check(PlayerNotesHint:IsShown(), "hint back with hover on")
	MOCK.foci = {}
	ns.UpdateHover()
	SlashCmdList.PLAYERNOTES("set groupjoin off")
	eq(PlayerNotesDB.options.groupJoin, false, "groupjoin")
	SlashCmdList.PLAYERNOTES("set groupjoin on")
	SlashCmdList.PLAYERNOTES("set chat maybe")
	check(lastLog():find("Example: /note set chat on", 1, true), "bad value reply: " .. lastLog())
	MOCK.log = {}
	SlashCmdList.PLAYERNOTES("settings")
	check(#MOCK.log >= 8, "settings list")
	MOCK.log = {}
	SlashCmdList.PLAYERNOTES("help")
	local help = table.concat(MOCK.log, "\n")
	check(help:find("/note set <setting> <value>", 1, true) and help:find("/note <text>", 1, true) and help:find("/note list", 1, true)
		and help:find("/note get [setting]", 1, true) and help:find("Also works as /playernotes", 1, true), "help: " .. help)
	check(not help:find("/note <setting> <value>", 1, true), "help offers the short form: " .. help)
	SlashCmdList.PLAYERNOTES("get chat")
	check(lastLog():find("/note set chat", 1, true), "get: " .. lastLog())
	MOCK.log = {}
	SlashCmdList.PLAYERNOTES("status")
	check(table.concat(MOCK.log, "\n"):find("notes, kept only on this computer", 1, true), "status: " .. table.concat(MOCK.log, " / "))
	SlashCmdList.PLAYERNOTES("version")
	check(lastLog():find("Player Notes", 1, true) and lastLog():find("v", 1, true), "version: " .. lastLog())
	ns.Delete("Opty")
end)

step("notes window: list, search, edit, delete, add by name, Escape", function()
	ns.Set("Alpha", nil, "first note")
	ns.Set("Beta", "Other", "pipe|here")
	SlashCmdList.PLAYERNOTES("")
	local w = PlayerNotesOptionsWindow
	check(w:IsShown() and w.navButtons and w.navButtons.notes and w.navButtons.options, "window with sidebar")
	local stack = ns.app.sections.notes.stack
	local list, search, add
	for _, x in ipairs(stack.widgets) do if x.rows then list = x end end
	local boxes = 0
	for _, e in ipairs(stack.entries) do
		local f = e.frame
		if f and f.box then boxes = boxes + 1 end
		if f and f.button then search, add = f, f end
	end
	check(list and search and add, "notes page pieces")
	eq(boxes, 1, "text boxes on the notes page")
	local labels = {}
	for _, r in ipairs(list.rows) do if r:IsShown() then labels[#labels + 1] = r.title:GetText() end end
	local all = table.concat(labels, ",")
	check(all:find("Alpha", 1, true) and all:find("Beta-Other", 1, true), "labels: " .. all)
	for _, r in ipairs(list.rows) do
		if r.item and r.item.name == "Beta" then check(r.detail:GetText():find("pipe||here", 1, true), "note text not escaped") end
	end
	search.box:SetText("first")
	search.box:GetScript("OnTextChanged")(search.box, true)
	local shown = 0
	for _, r in ipairs(list.rows) do if r:IsShown() then shown = shown + 1 end end
	eq(shown, 1, "search")
	eq(list.rows[1].item.name, "Alpha", "search hit")
	list.rows[1].buttons[1]:GetScript("OnClick")(list.rows[1].buttons[1])
	check(PlayerNotesEditor:IsShown() and PlayerNotesEditor.title:GetText() == "Note on Alpha", "edit button")
	PlayerNotesEditor:Hide()
	local del = list.rows[1].buttons[2]
	del:GetScript("OnClick")(del)
	check(ns.Get("Alpha"), "deleted on the first click (needs a confirm)")
	del:GetScript("OnClick")(del)
	eq(ns.Get("Alpha"), nil, "delete button")
	search.box:SetText("")
	search.box:GetScript("OnTextChanged")(search.box, true)
	add.box:SetText("Newbie")
	add.button:GetScript("OnClick")(add.button)
	check(PlayerNotesEditor:IsShown() and PlayerNotesEditor.title:GetText() == "Note on Newbie", "add by name")
	-- cancelling the editor (its Cancel button, or Escape) leaves the name you typed and no note
	check(PlayerNotesEditor.cancel and PlayerNotesEditor.cancel:IsShown(), "the editor has a Cancel button")
	check(PlayerNotesEditor.info:GetText():find("Escape cancels", 1, true), "the editor says what Escape does")
	PlayerNotesEditor.box:SetText("typed, then cancelled")
	PlayerNotesEditor.cancel:GetScript("OnClick")(PlayerNotesEditor.cancel)
	check(not PlayerNotesEditor:IsShown(), "Cancel closes the editor")
	eq(ns.Get("Newbie"), nil, "Cancel saved the note")
	eq(add.box:GetText(), "Newbie", "name kept after a cancel")
	add.button:GetScript("OnClick")(add.button)
	PlayerNotesEditor.box:GetScript("OnEscapePressed")(PlayerNotesEditor.box)
	check(not PlayerNotesEditor:IsShown(), "Escape closes the editor")
	eq(add.box:GetText(), "Newbie", "name kept after Escape")
	-- saving clears the box, so the whole list (with the new note) shows
	add.button:GetScript("OnClick")(add.button)
	PlayerNotesEditor.box:SetText("new here")
	PlayerNotesEditor.box:GetScript("OnEnterPressed")(PlayerNotesEditor.box)
	eq(ns.Get("Newbie").text, "new here", "saved")
	eq(add.box:GetText(), "", "box cleared after saving")
	-- a later save from somewhere else doesn't touch the box
	add.box:SetText("alp")
	ns.OpenEditor("Newbie")
	PlayerNotesEditor.box:GetScript("OnEnterPressed")(PlayerNotesEditor.box)
	eq(add.box:GetText(), "alp", "an unrelated save cleared the search")
	add.box:SetText("")
	ns.Delete("Newbie")
	add.box:SetText("x1 bad")
	add.button:GetScript("OnClick")(add.button)
	check(lastLog():find("not a player name", 1, true), "bad name reply")
	-- Enter: a name nobody's note text matches opens the editor; a word found in note text stays a search
	add.box:SetText("Freshguy")
	add.box:GetScript("OnTextChanged")(add.box, true)
	add.box:GetScript("OnEnterPressed")(add.box)
	check(PlayerNotesEditor:IsShown() and PlayerNotesEditor.title:GetText() == "Note on Freshguy", "Enter on a name")
	PlayerNotesEditor:Hide()
	add.box:SetText("pipe")
	add.box:GetScript("OnTextChanged")(add.box, true)
	add.box:GetScript("OnEnterPressed")(add.box)
	check(not PlayerNotesEditor:IsShown(), "Enter on a search word opened the editor")
	eq(add.box:GetText(), "pipe", "search kept")
	add.box:SetText("")
	add.box:GetScript("OnTextChanged")(add.box, true)
	w:GetScript("OnDragStart")(w)
	w:GetScript("OnDragStop")(w)
	check(type(PlayerNotesDB.window) == "table", "position not saved")
	w:GetScript("OnKeyDown")(w, "ESCAPE")
	check(not w:IsShown(), "escape")
	ns.Delete("Beta", "Other")
end)

step("editor remembers where you dragged it and uses the window's theme colours", function()
	local f = ns.OpenEditor("Mover")
	local gp = f.GetPoint
	-- moving is the family's own (EverlookUI 30): never the game's mover or its clamping
	rawset(f, "StartMoving", function() error("the game's mover must not be used") end)
	check(not f:IsClampedToScreen(), "the game's clamping is off")
	f:GetScript("OnDragStart")(f)
	check(LibStub("EverlookUI-1").IsMoving(f) == "move", "a drag moves the editor with our mover")
	f.GetPoint = function() return "TOPLEFT", nil, "TOPLEFT", 120.4, -80.6 end
	f:GetScript("OnDragStop")(f)
	rawset(f, "StartMoving", nil)
	check(not LibStub("EverlookUI-1").IsMoving(), "letting go ends it")
	f.GetPoint = gp
	local p = PlayerNotesDB.editor
	check(type(p) == "table" and p[1] == "TOPLEFT" and p[3] == 120 and p[4] == -81, "editor position not saved")
	local placed
	local sp = f.SetPoint
	f.SetPoint = function(_, a, _, b, x, y) placed = { a, b, x, y } end
	ns.RestoreEditorPosition(f)
	f.SetPoint = sp
	check(placed and placed[1] == "TOPLEFT" and placed[3] == 120 and placed[4] == -81, "editor position not restored")
	f:Hide()
	local src = assert(io.open(ROOT .. "/Editor.lua")):read("*a")
	check(not src:find("0%.600, 0%.200"), "editor still has its own orange accent")
	check(src:find("ns.app.T", 1, true), "editor not on the theme")
end)

step("editor Delete takes two clicks; a bad name in the window says why", function()
	ns.Set("Twice", nil, "x")
	local f = ns.OpenEditor("Twice")
	f.del:GetScript("OnClick")(f.del)
	check(ns.Get("Twice") ~= nil and f:IsShown(), "deleted on the first click")
	eq(f.del.label:GetText(), "Click again", "not asking")
	f.del:GetScript("OnClick")(f.del)
	eq(ns.Get("Twice"), nil, "second click didn't delete")
	check(not f:IsShown(), "editor still open")
	ns.Set("Twice", nil, "x")
	ns.OpenEditor("Twice")
	eq(f.del.label:GetText(), "Delete", "reopened editor still armed")
	f:Hide()
	ns.Delete("Twice")
	MOCK.log = {}
	ns.RunSlash("B0b hello")
	check((MOCK.log[#MOCK.log] or ""):find("like /note Bob", 1, true), "no example: " .. tostring(MOCK.log[#MOCK.log]))
end)

step("editor: Enter on an empty new note says nothing; the same text keeps its date", function()
	local f = ns.OpenEditor("Nobody")
	MOCK.log = {}
	f.box:SetText("")
	f.box:GetScript("OnEnterPressed")(f.box)
	check(not lastLog():find("Deleted", 1, true), "said deleted for a note that never existed: " .. lastLog())
	ns.Set("Dated", nil, "same")
	ns.db.notes[ns.Key("Dated")].date = 1000
	ns.Set("Dated", nil, "same")
	eq(ns.Get("Dated").date, 1000, "date of an unchanged note")
	ns.Set("Dated", nil, "changed")
	check(ns.Get("Dated").date ~= 1000, "date of a changed note")
	ns.Delete("Dated")
end)

step("notes window: the count follows the search", function()
	ns.Set("Gamma", nil, "one")
	ns.Set("Delta", nil, "two")
	ns.app:Open("notes")
	local stack = ns.app.sections.notes.stack
	local search
	for _, e in ipairs(stack.entries) do
		local f = e.frame
		if f and f.box and not search then search = f end
		check(not (f and f.value and f.label and f.label.GetText and f.label:GetText() == "Notes"), "no count row under the button: the line on the picture says it")
	end
	local desc = ns.app.window.pageDesc
	search.box:SetText("gamma")
	search.box:GetScript("OnTextChanged")(search.box, true)
	check(desc:GetText():find("^1 of %d+ notes matches$"), "count while searching: " .. tostring(desc:GetText()))
	search.box:SetText("")
	search.box:GetScript("OnTextChanged")(search.box, true)
	eq(desc:GetText(), ns.Summary(), "and back to what is true now")
	ns.app:Close()
	ns.Delete("Gamma"); ns.Delete("Delta")
end)

step("no Blizzard globals written, no hooks", function()
	local bad = {}
	for k in pairs(globalWrites) do if not OWN_GLOBALS[k] then bad[#bad + 1] = k end end
	table.sort(bad)
	check(#bad == 0, "addon wrote globals: " .. table.concat(bad, ", "))
	eq(hooks, 0, "hooksecurefunc calls")
	check(next(StaticPopupDialogs) == nil, "StaticPopupDialogs touched")
	check(#UISpecialFrames == 0, "UISpecialFrames touched")
end)

step("settings search finds options by their words and keywords", function()
	ns.app:Open("notes")
	local r = ns.app:Search("truncate")
	check(#r == 1 and r[1].entry.info.key == "chatlength", "keyword 'truncate' didn't find the chat length")
	r = ns.app:Search("right click")
	check(#r >= 1 and r[1].entry.info.key == "menu", "'right click' didn't find the menu option first")
	ns.app:Search("")
	ns.app:Close()
end)

step("realm on client build 71037: realm names \"\", realm ID 0; the realm ID from the GUID, notes saved without a realm", function()
	local norm, name, id = GetNormalizedRealmName, GetRealmName, GetRealmID
	local db = ns.db
	local savedNotes, savedNames = db.notes, db.realmNames
	db.notes, db.realmNames = {}, {}
	-- while the game still says it, the name is saved for the realm ID
	eq(ns.OwnRealm(), "MockRealm", "the game's name")
	eq(db.realmNames[1], "Mock Realm", "name saved for the ID")
	GetNormalizedRealmName = function() return "" end
	GetRealmName = function() return "" end
	GetRealmID = function() return 0 end
	eq(ns.OwnRealm(), "MockRealm", "the saved name for the GUID's realm ID")
	-- nothing saved: the ID-only key, never ""
	db.realmNames = {}
	eq(ns.OwnRealm(), "realm:1", "ID-only realm")
	local e = ns.Set("Bob", nil, "good tank")
	eq(e.realm, "realm:1", "saved by realm ID")
	check(db.notes["bob-realm:1"], "key by realm ID")
	eq(ns.Label(e), "Bob", "own realm shows the name only")
	-- once the name is known for the ID, the note moves to it
	db.realmNames[1] = "Mock Realm"
	ns.RepairRealms()
	check(db.notes["bob-mockrealm"] and not db.notes["bob-realm:1"], "moved to the name")
	eq(db.notes["bob-mockrealm"].realm, "MockRealm", "realm put right")
	-- a note saved as "bob-" (realm "", older version): still found for your realm's Bob, counted, moved when changed
	db.notes = { ["ann-"] = { name = "Ann", realm = "", text = "healer", date = 5 } }
	eq(ns.RepairRealms(), 1, "counted"); check(db.notes["ann-"], "not moved: its realm can't be told")
	eq(ns.Get("Ann") and ns.Get("Ann").text, "healer", "found for your own realm")
	eq(ns.Get("Ann", "Other Realm"), nil, "not found for another realm")
	local lines = ns.app.statusFn(ns.app)
	check(type(lines) == "table" and lines[2] and lines[2]:find("without a realm"), "status says so")
	ns.Set("Ann", nil, "great healer")
	check(db.notes["ann-mockrealm"] and not db.notes["ann-"], "moved on change")
	db.notes = { ["ann-"] = { name = "Ann", realm = "", text = "healer", date = 5 } }
	check(ns.Delete("Ann") and not db.notes["ann-"], "deleted")
	GetNormalizedRealmName, GetRealmName, GetRealmID = norm, name, id
	db.notes, db.realmNames = savedNotes, savedNames
	ns.RepairRealms()
end)

step("surnames (regional unique names): same first name, different surname, different notes; nothing read from their GUIDs", function()
	local norm, name, id, byGUID = GetNormalizedRealmName, GetRealmName, GetRealmID, GetPlayerInfoByGUID
	local db = ns.db
	local savedNotes = db.notes
	db.notes = {}
	GetNormalizedRealmName = function() return "" end
	GetRealmName = function() return "" end
	GetRealmID = function() return 0 end
	local guidCalls = 0
	GetPlayerInfoByGUID = function() guidCalls = guidCalls + 1 end
	MOCK.secretsOn = false
	MOCK.units.mouseover = { name = "Bob", surname = "Nevermore" }
	local n, s = ns.UnitNameParts("mouseover")
	eq(n, "Bob", "first name"); eq(s, "Nevermore", "the surname comes second")
	ns.Set(n, s, "nice paladin")
	ns.Set("Bob-Ledjoo", nil, "other Bob") -- a chat sender: Name-Surname
	check(db.notes["bob-nevermore"] and db.notes["bob-ledjoo"], "two Bobs, two notes")
	eq(ns.Get("Bob", "Nevermore").text, "nice paladin", "found by name and surname")
	eq(ns.Get("Bob-Ledjoo").text, "other Bob", "the other Bob")
	local lines = {}
	GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
	GameTooltip.GetUnit = function() return "Bob", "mouseover" end
	MOCK.tooltipCalls[Enum.TooltipDataType.Unit](GameTooltip, { guid = "Player-6946-0A0B0C0D" })
	local plain = lines[2] and lines[2]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	eq(plain, "Note  nice paladin", "tooltip shows this Bob's note")
	eq(guidCalls, 0, "a readable unit never asks its GUID")
	MOCK.units.mouseover = nil
	MOCK.secretsOn = true
	GetNormalizedRealmName, GetRealmName, GetRealmID, GetPlayerInfoByGUID = norm, name, id, byGUID
	db.notes = savedNotes
end)

step("EverlookDB home page: note count, rows, the gold button follows your target", function()
	local UI = LibStub("EverlookUI-1")
	local page = UI.homePages.PlayerNotes
	check(page, "registered")
	eq(UI.HomePageOf("PlayerNotes").title, "Notes", "title from the family")
	local labels = {}
	for _, r in ipairs(page.rows) do labels[#labels + 1] = r.label end
	eq(table.concat(labels, ","), "Notes list,Note on my target,Settings", "rows")
	local saved = ns.db.notes
	ns.db.notes = {}
	eq(page.status(), "No notes yet. Right-click a player > Add note.")
	ns.Set("Alpha", nil, "one"); ns.Set("Beta", nil, "two")
	eq(page.status(), "2 notes, all from this week")
	ns.Get("Alpha").date = time() - 30 * 86400
	eq(page.status(), "2 notes, 1 of them this week")
	if ns.app:IsShown() then ns.app:Close() end
	page.rows[1].onClick(); check(ns.app:IsShown() and ns.app.current == "notes", "notes list"); ns.app:Close()
	page.rows[3].onClick(); eq(ns.app.current, "options", "settings row"); ns.app:Close()
	page.settings(); eq(ns.app.current, "options"); ns.app:Close()
	-- no player targeted: no target row, the gold button opens the notes
	MOCK.secretsOn = false
	MOCK.units.target = nil
	check(not page.rows[2].shown(), "no target row")
	eq(page.primary.label(), "Open notes")
	page.primary.onClick(); eq(ns.app.current, "notes"); ns.app:Close()
	-- an NPC target is not a player
	MOCK.units.target = { name = "Hogger" }
	local isPlayer = UnitIsPlayer
	UnitIsPlayer = function() return false end
	check(not page.rows[2].shown(), "NPC: no target row")
	eq(page.primary.label(), "Open notes", "NPC: open notes")
	UnitIsPlayer = isPlayer
	-- a player targeted: the row and the gold button open the editor on them
	MOCK.units.target = { name = "Targ" }
	check(page.rows[2].shown(), "target row")
	eq(page.primary.label(), "Note on Targ")
	page.primary.onClick()
	check(PlayerNotesEditor:IsShown() and PlayerNotesEditor.title:GetText() == "Note on Targ", "editor from the gold button")
	PlayerNotesEditor:Hide()
	page.rows[2].onClick()
	check(PlayerNotesEditor:IsShown(), "editor from the row")
	PlayerNotesEditor:Hide()
	MOCK.units.target = nil
	MOCK.secretsOn = true
	ns.db.notes = saved
end)

step("notes list: read once until a note or the search changes; empty says why; ages in the library's words", function()
	local saved = ns.db.notes
	ns.db.notes = {}
	ns.Set("Zed", nil, "tank")
	ns.Set("Amy", nil, "healer")
	local a = ns.Filtered("")
	eq(#a, 2, "two notes")
	eq(a[1].name, "Amy", "sorted by name")
	check(ns.Filtered("") == a, "the same list while nothing changed")
	check(ns.Filtered("heal") ~= a and #ns.Filtered("heal") == 1, "another search, another list")
	ns.Set("Bob", nil, "dps")
	local b = ns.Filtered("")
	check(b ~= a and #b == 3 and b[2].name == "Bob", "a new note is in it")
	ns.Set("Bob", nil, "healer too")
	eq(#ns.Filtered("heal"), 2, "a changed note is found by its new text")
	ns.Delete("Bob")
	eq(#ns.Filtered(""), 2, "a deleted note is gone")
	-- ages
	local e = ns.Get("Amy")
	e.date = time() - 3 * 86400
	eq(ns.When(e), "3 days ago", "a young note says how old")
	e.date = time() - 90 * 86400
	eq(ns.When(e), ns.Date(e), "an old one says the date")
	e.date = nil
	eq(ns.When(e), "?", "no date")
	-- the window's empty line
	SlashCmdList.PLAYERNOTES("")
	local list
	for _, w in ipairs(MOCK.widgets) do if w.empty and w.rows and w.Refresh and w:IsVisible() then list = w end end
	check(list, "the list")
	local box
	for _, w in ipairs(MOCK.widgets) do if w.GetText and w.__scripts and w.__scripts.OnTextChanged and w:IsVisible() and w.SetFocus then box = w end end
	check(box, "the search box")
	local function type_(t) box:SetText(t); local s = box:GetScript("OnTextChanged"); if s then s(box, true) end end
	type_("zzzqq words")
	check(list.empty:IsShown() and list.empty:GetText():find("No note has \"zzzqq words\" in it", 1, true), "no hit: " .. tostring(list.empty:GetText()))
	type_("Newname")
	check(list.empty:GetText():find("No note on Newname yet", 1, true), "a name without a note: " .. tostring(list.empty:GetText()))
	type_("")
	-- the line under the title says what is true now
	local a, z = ns.Get("Amy"), ns.Get("Zed")
	a.date, z.date = time() - 20 * 86400, time() - 86400
	eq(ns.Summary(), "2 notes, 1 of them this week")
	ns.Changed()
	eq(ns.app.window.pageDesc:GetText(), "2 notes, 1 of them this week", "on the page")
	z.date = time() - 20 * 86400; eq(ns.Summary(), "2 notes")
	a.date, z.date = time(), time(); eq(ns.Summary(), "2 notes, all from this week")
	ns.db.notes = {}
	ns.Changed()
	eq(ns.Summary(), "No notes yet.")
	eq(ns.app.window.pageDesc:GetText(), "No notes yet.", "the page follows")
	check(not list.empty:IsShown(), "no notes at all: not the list's line")
	local block
	for _, w in ipairs(MOCK.widgets) do if w.block and w.block.text and w:IsVisible() then block = w end end
	check(block and block.block:IsShown() and block.text:GetText():find("No notes yet", 1, true), "but the empty block, with how to make one")
	ns.app:Close()
	ns.db.notes = saved
	ns.Changed()
end)

step("group: a member who is still the same player costs no new table and no new key", function()
	local units = MOCK.units
	local inRaid, members = IsInRaid, GetNumGroupMembers
	IsInRaid = function() return true end
	GetNumGroupMembers = function() return 3 end
	MOCK.secretsOn = false
	units.raid1, units.raid2, units.raid3 = { name = "Aone" }, { name = "Btwo" }, { name = "Cthree" }
	ns.ScanGroup(true)
	local r1, r2 = ns.roster.raid1, ns.roster.raid2
	eq(r1[1], "Aone", "who is behind raid1")
	local keys = 0
	local key = ns.Key
	ns.Key = function(...) keys = keys + 1; return key(...) end
	ns.ScanGroup(true)
	check(ns.roster.raid1 == r1 and ns.roster.raid2 == r2, "the same entries")
	eq(keys, 0, "no key worked out again")
	units.raid2 = { name = "Dfour" }
	ns.ScanGroup(true)
	check(ns.roster.raid2 ~= r2 and ns.roster.raid2[1] == "Dfour" and ns.roster.raid1 == r1, "only the changed one is new")
	eq(keys, 1, "one key")
	ns.Key = key
	units.raid1, units.raid2, units.raid3 = nil, nil, nil
	IsInRaid, GetNumGroupMembers = inRaid, members
	MOCK.secretsOn = true
	ns.ScanGroup(true)
end)

step("ignore: a note with the date when you ignore someone, the line comes off again, your own text stays", function()
	local savedNotes, savedFL = ns.db.notes, C_FriendList
	ns.db.notes, ns.db.ignoreLists = {}, {}
	local ignores = {}
	C_FriendList = setmetatable({
		GetNumIgnores = function() return #ignores end,
		GetIgnoreName = function(i) return ignores[i] end,
	}, { __index = savedFL })
	local function remove(name) for i, n in ipairs(ignores) do if n == name then table.remove(ignores, i) end end end
	local function fire() MOCK.Fire("IGNORELIST_UPDATE") end
	ns.IgnoreReset()
	MOCK.secretsOn = false
	MOCK.time = 1000
	-- first run on this character: Old and Gank were on the list before; we don't know when, so no date
	ignores = { "Old", "Gank-Otherrealm" }
	ns.Set("Gank", "Otherrealm", "camped me in STV")
	MOCK.Fire("PLAYER_LOGIN")
	fire()
	eq(ns.Get("Old").text, "Ignored", "first run: no made-up date")
	eq(ns.Get("Gank-Otherrealm").text, "Ignored; camped me in STV", "first run: in front of your own text")
	check(PlayerNotesDB.ignoreLists["tester-mockrealm"]["old-mockrealm"], "this character's list is kept by its key")
	-- later in the session: you ignore Bob; the note says when, in local time, 24 h
	MOCK.time = 1000 + 60
	local t = os.time({ year = 2027, month = 1, day = 1, hour = 22, min = 41 })
	time = function() return t end
	eq(ns.Stamp(t), "1 Jan 2027 22:41", "the date and time")
	ignores[#ignores + 1] = "Bob"
	fire()
	local e = ns.Get("Bob")
	eq(e.text, "Ignored - 1 Jan 2027 22:41", "a new note")
	eq(e.date, t, "dated when you ignored")
	fire()
	eq(ns.Get("Bob").text, "Ignored - 1 Jan 2027 22:41", "a second update adds nothing")
	-- a note you write later goes after the line; the line is still ours
	ns.Set("Bob", nil, "Ignored - 1 Jan 2027 22:41; spams trade")
	eq(ns.Get("Bob").auto, "Ignored - 1 Jan 2027 22:41", "still ours after your edit")
	-- a long note of yours is kept whole
	local long = string.rep("x", 255)
	ns.Set("Zed", nil, long)
	ignores[#ignores + 1] = "Zed"
	fire()
	eq(ns.Get("Zed").text, "Ignored - 1 Jan 2027 22:41; " .. long, "nothing of your text cut")
	eq(ns.MaxLen(ns.Get("Zed")), 255 + #"Ignored - 1 Jan 2027 22:41; ", "the editor has room for both")
	ns.Set("Zed", nil, ns.Get("Zed").text)
	eq(ns.Get("Zed").text, "Ignored - 1 Jan 2027 22:41; " .. long, "saving it again in the editor keeps it whole")
	-- unignore: only our line goes
	remove("Bob"); remove("Zed")
	fire()
	eq(ns.Get("Bob").text, "spams trade", "your text stays")
	check(ns.Get("Bob").auto == nil, "and is yours alone")
	eq(ns.Get("Zed").text, long, "long text stays")
	remove("Old")
	fire()
	eq(ns.Get("Old"), nil, "a note that was only the line goes")
	-- a line you changed yourself is yours: it stays
	ignores[#ignores + 1] = "Amy"
	fire()
	ns.Set("Amy", nil, "Ignored for ninja looting")
	remove("Amy")
	fire()
	eq(ns.Get("Amy").text, "Ignored for ninja looting", "your own words are never taken off")
	-- an "Ignored" line already there is not added twice
	ns.Set("Cal", nil, "Ignored - long ago")
	ignores[#ignores + 1] = "Cal"
	fire()
	eq(ns.Get("Cal").text, "Ignored - long ago", "no second line")
	remove("Cal"); fire()
	eq(ns.Get("Cal").text, "Ignored - long ago", "and not ours to take off")
	-- two names new in one update: not one ignore, so no date
	ignores[#ignores + 1] = "Dee"; ignores[#ignores + 1] = "Eve"
	fire()
	eq(ns.Get("Dee").text, "Ignored", "time unknown"); eq(ns.Get("Eve").text, "Ignored", "time unknown")
	-- another character ignores Dee too: the line stays until neither does
	local me = MOCK.units.player
	MOCK.units.player = { name = "Alt" }
	ns.IgnoreReset()
	ignores = { "Dee" }
	MOCK.Fire("PLAYER_LOGIN"); fire()
	eq(ns.Get("Dee").text, "Ignored", "one line for both")
	check(ns.Get("Dee").autoBy["alt-mockrealm"] and ns.Get("Dee").autoBy["tester-mockrealm"], "both characters")
	check(ns.Get("Eve"), "the alt's list doesn't have Eve: her note stays")
	MOCK.units.player = me
	ns.IgnoreReset()
	ignores = { "Eve" }
	MOCK.Fire("PLAYER_LOGIN"); fire()
	check(ns.Get("Dee"), "still ignored on the alt")
	ns.Get("Dee").autoBy["alt-mockrealm"] = nil
	check(ns.Get("Eve"), "Eve still ignored here")
	-- the list at login: a name added elsewhere gets no date, a still-empty list takes nothing away
	ns.IgnoreReset()
	MOCK.time = 5000
	MOCK.Fire("PLAYER_LOGIN")
	ignores = {}
	ns.db.ignoreLists["tester-mockrealm"]["dee-mockrealm"] = true
	fire()
	check(ns.Get("Eve") and ns.Get("Eve").text == "Ignored", "an empty list may not have arrived: nothing removed")
	ignores = { "Eve", "Fay" }
	MOCK.time = 5002
	fire()
	eq(ns.Get("Fay").text, "Ignored", "the list the server sends at login: no date")
	-- a name that can't be read (secret, in an instance): nothing is removed
	ignores = { "Eve", S("Fay") }
	MOCK.time = 6000
	fire()
	check(ns.Get("Fay"), "unreadable name: not taken as unignored")
	-- switched off: nothing written
	ns.db.options.ignored = false
	ignores = { "Eve", "Fay", "Gus" }
	fire()
	eq(ns.Get("Gus"), nil, "off: no note")
	ns.db.options.ignored = true
	eq(ns.ParseSlash("set ignored off").cmd, "setting", "/note set ignored off")
	-- shows where notes show: the tooltip and chat
	time = os.time
	ns.Set("Fay", nil, "Ignored - 1 Jan 2027 22:41; spams trade")
	local lines = {}
	GameTooltip.AddLine = function(_, x) lines[#lines + 1] = x end
	GameTooltip.GetUnit = function() return "Fay", "mouseover" end
	MOCK.units.mouseover = { name = "Fay" }
	MOCK.tooltipCalls[Enum.TooltipDataType.Unit](GameTooltip, {})
	local plain = lines[2] and lines[2]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	eq(plain, "Note  Ignored - 1 Jan 2027 22:41; spams trade", "in the tooltip")
	MOCK.secretsOn = true
	ns.db.notes, ns.db.ignoreLists = savedNotes, {}
	C_FriendList = savedFL
	MOCK.units.mouseover = nil
	ns.IgnoreReset()
	ns.Changed()
end)

step("no errors reported", function()
	check(#MOCK.errors == 0, "errors: " .. table.concat(MOCK.errors, "\n"))
end)

print(("\n%d passed, %d failed"):format(passes, #failures))
return #failures
