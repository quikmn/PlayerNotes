-- Player Notes: a note when you ignore someone. "Ignored - 1 Jan 2027 22:41" goes in front of the player's note, and
-- comes off again when you stop ignoring them; the text you wrote yourself is never changed.
--
-- How it finds out: the ignore list is read on IGNORELIST_UPDATE (and once a few seconds after login) and compared
-- with the list this character had last time, kept in PlayerNotesDB.ignoreLists. That catches every way to ignore
-- (/ignore, right-click menus, the friends window, other addons) without hooking anything. No per-frame work: the
-- list is at most 50 names and is read only on the event.
--
-- When it can't know the time, the line says only "Ignored":
--   * the first time this runs on a character: everyone already on its list;
--   * the list the server sends at login: names added while you were away (another PC, the addon turned off);
--   * more than one name new in one update (one ignore is one update).
--
-- entry.auto is the exact line we wrote; entry.autoBy the characters whose list has them. The line comes off only
-- when the last of those characters stops ignoring them, and only while the note still starts with that line (a
-- line you edited is yours).
local ADDON, ns = ...
local U = ns.Util

local SEP = "; "
local SYNC_WINDOW = 20 -- seconds after login in which an update is the server sending the list, not you ignoring
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

-- "1 Jan 2027 22:41", local time, 24 h (English month names, whatever the PC's language).
function ns.Stamp(t)
	local d = date("*t", t)
	return string.format("%d %s %d %02d:%02d", d.day, MONTHS[d.month], d.year, d.hour, d.min)
end

-- "Ignored - 1 Jan 2027 22:41", or "Ignored" when the time is not known.
function ns.IgnoreLine(t)
	if t then return "Ignored - " .. ns.Stamp(t) end
	return "Ignored"
end

-- How long a note may be: the player's own 255 letters plus room for our line in front.
function ns.MaxLen(entry)
	if entry and entry.auto then return ns.MAX_LEN + #entry.auto + #SEP end
	return ns.MAX_LEN
end

-- The note starts with an "Ignored" line already (ours or typed by the player): nothing is added.
local function HasIgnoreLine(text)
	return text == "Ignored" or text:sub(1, 7) == "Ignored" and (text:sub(8, 10) == " - " or text:sub(8, 9) == SEP)
end

local function StartsWith(text, head)
	return text == head or text:sub(1, #head + #SEP) == head .. SEP
end

-- Add the line for `key` (a Key() result) ignored by character `by`; t = when, or nil when not known.
function ns.AddIgnoreNote(name, realm, by, t)
	local key, n, r = ns.Key(name, realm)
	if not key then return nil end
	local notes = ns.db.notes
	local e = ns.Get(n, r)
	if e and e.auto and StartsWith(e.text, e.auto) then
		e.autoBy = e.autoBy or {}
		e.autoBy[by] = true
		return e
	end
	if e and HasIgnoreLine(e.text) then return e end
	local line = ns.IgnoreLine(t)
	local text = e and (line .. SEP .. e.text) or line
	-- written here, not through ns.Set: the player's text is kept whole, however long it is
	local entry = { name = n, realm = r, text = text, date = e and e.date or time(), auto = line, autoBy = { [by] = true } }
	if t then entry.date = t end
	if e then
		for k, v in pairs(notes) do if v == e then notes[k] = nil end end -- also an old "bob-" key (see ns.Get)
	end
	notes[key] = entry
	ns.Changed()
	return entry
end

-- Character `by` stopped ignoring them: our line comes off once nobody ignores them, the rest of the note stays.
function ns.RemoveIgnoreNote(name, realm, by)
	local e = ns.Get(name, realm)
	if not (e and e.auto and e.autoBy) then return end
	e.autoBy[by] = nil
	if next(e.autoBy) then return end
	if e.text == e.auto then
		ns.Delete(e.name, e.realm)
		return
	end
	if StartsWith(e.text, e.auto) then e.text = e.text:sub(#e.auto + #SEP + 1) end
	e.auto, e.autoBy = nil, nil
	ns.Changed()
end

------------------------------------------------------------------------
-- Reading the list
------------------------------------------------------------------------
local me         -- this character's key, worked out once (the own name can be secret in instances)
local loginAt    -- GetTime() at PLAYER_LOGIN
local synced     -- the server's list has been read this session

local function Me()
	if not me then
		local n, r = UnitName("player")
		if U.Plain(n) and not U.Secret(r) then me = ns.Key(n, r) end
	end
	return me
end

-- The current list as { [key] = { name, realm } }, and whether every name could be read.
local function ReadList()
	local FL = C_FriendList
	local list, complete = {}, true
	local count = FL and FL.GetNumIgnores and FL.GetNumIgnores()
	if U.Secret(count) or type(count) ~= "number" then return nil end
	for i = 1, count do
		local raw = FL.GetIgnoreName(i)
		local key, n, r = ns.Key(raw)
		if key then list[key] = { n, r } else complete = false end
	end
	return list, complete, count
end

-- Compare with what this character had last time. sync = the list as the server sent it (times unknown).
function ns.IgnoreUpdate(sync)
	if not ns.db then return end
	local by = Me()
	if not by then return end
	local list, complete, count = ReadList()
	if not list then return end
	local lists = ns.db.ignoreLists
	-- switched off: nothing is written, and nothing is remembered; switched on again, it starts over as the first time
	if not ns.Opt("ignored") then lists[by] = nil; return end
	local before = lists[by]
	if not before then
		-- first time on this character: everyone on the list gets "Ignored", without a date we don't know
		for _, p in pairs(list) do ns.AddIgnoreNote(p[1], p[2], by, nil) end
		lists[by] = {}
		for k in pairs(list) do lists[by][k] = true end
		if count > 0 then synced = true end
		return
	end
	local added = {}
	for k, p in pairs(list) do if not before[k] then added[#added + 1] = p end end
	local t = not sync and #added == 1 and time() or nil
	for _, p in ipairs(added) do
		before[ns.Key(p[1], p[2])] = true
		ns.AddIgnoreNote(p[1], p[2], by, t)
	end
	-- removals only from a list read in full; an empty list where there were names may not have arrived yet
	local beforeCount = 0
	for _ in pairs(before) do beforeCount = beforeCount + 1 end
	if complete and not (count == 0 and beforeCount >= 2) then
		local gone = {}
		for k in pairs(before) do if not list[k] then gone[#gone + 1] = k end end
		for _, k in ipairs(gone) do
			before[k] = nil
			ns.RemoveIgnoreNote(k, nil, by) -- a key "bob-realm" reads back as name and realm
		end
	end
	if count > 0 then synced = true end
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("IGNORELIST_UPDATE")
f:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		loginAt = GetTime()
		Me()
		-- in case the server's list came before we listened, or no update comes at login: read it once
		C_Timer.After(5, function() if not synced then ns.IgnoreUpdate(true) end end)
		return
	end
	local sync = not synced and loginAt ~= nil and GetTime() - loginAt < SYNC_WINDOW
	ns.IgnoreUpdate(sync)
end)

-- for the tests
function ns.IgnoreReset() me, loginAt, synced = nil, nil, nil end
