-- Toaster hook "social": group joins and leaves (class, level, group size) and friends coming online (level, class,
-- zone, note, and a Whisper button). Offers the game already asks about in its own dialogs (invites, duels, summons,
-- resurrections, ready checks) are left to those dialogs.
-- Guild members coming online (option "guildOnline"): the same toast with their rank, from the guild roster. A name
-- that is neither on the friend list nor in the guild roster shows nothing.

local _, ns = ...
local toast = _G.ToastMix

local ICONS = ns.Style.ICONS

-- Who is in the group: name -> { class file, level }.
local function roster()
    local members = {}
    if not (GetNumGroupMembers and UnitName) then return members end
    local count = GetNumGroupMembers() or 0
    local prefix = (IsInRaid and IsInRaid()) and "raid" or "party"
    local me = UnitName("player")
    for i = 1, (prefix == "raid" and count or math.max(count - 1, 0)) do
        local unit = prefix .. i
        local name = ns.readable(UnitName(unit))
        if type(name) == "string" and name ~= "" and name ~= me then
            local _, classFile = UnitClass(unit)
            members[name] = { class = ns.readable(classFile), level = ns.readable(UnitLevel(unit)) }
        end
    end
    return members
end

local function groupSize()
    local n = GetNumGroupMembers and GetNumGroupMembers() or 0
    local cap = (IsInRaid and IsInRaid()) and (MAX_RAID_MEMBERS or 40) or (MAX_PARTY_MEMBERS and MAX_PARTY_MEMBERS + 1 or 5)
    return n > 0 and ns.field("Group", n .. "/" .. cap) or ns.hint("Group disbanded")
end

local function who(name, class, level)
    local _, hex = ns.classColor(class)
    local className = class and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class]
    return (hex or "") .. name .. (hex and "|r" or ""),
        ns.line(ns.field("Level", type(level) == "number" and level > 0 and level or nil),
            ns.field("Class", className and (hex or "") .. className .. (hex and "|r" or "")))
end

local function showMember(name, class, level, joined)
    if ns.quiet("group:" .. name) then return end -- (one key for joining and leaving: someone dropping in and out)
    local colored, details = who(name, class, level)
    local icon, coords = ns.classIcon(class)
    toast.info(colored .. " " .. ns.title(joined and "joined the group" or "left the group"), {
        id = (joined and "join:" or "leave:") .. name, duration = 4, icon = icon or ICONS.group, iconCoords = coords,
        iconColor = (ns.classColor(class)), description = ns.line(details, groupSize()),
    })
end

-- `guild`: the member's rank, for a guild member who is not a friend (nil for a friend).
local function showFriend(name, class, level, area, note, guild)
    if ns.quiet("friend:" .. name) then return end
    local colored, details = who(name, class, level)
    local icon, coords = ns.classIcon(class)
    toast.info(colored .. " " .. ns.title("is online"), {
        id = "friend:" .. name, duration = 6, icon = icon or (guild and ICONS.guild or ICONS.friend), iconCoords = coords,
        iconColor = (ns.classColor(class)), option = guild and "guildOnline" or nil,
        description = ns.line(ns.field("Rank", guild ~= true and guild or nil), details, ns.field("Zone", area),
            ns.field("Note", note)),
        action = { label = WHISPER or "Whisper", onClick = function()
            if ChatFrameUtil and ChatFrameUtil.SendTell then ChatFrameUtil.SendTell(name)
            elseif ChatFrame_SendTell then ChatFrame_SendTell(name) end
        end },
    })
end

-- A friend on the friend list by name: class file, level, zone, note.
local function friendInfo(name)
    local info = C_FriendList and C_FriendList.GetFriendInfo and C_FriendList.GetFriendInfo(name)
    if not info then return nil end
    local note = ns.readable(info.notes)
    return true, ns.classFileFromName(info.className), ns.readable(info.level), ns.readable(info.area),
        type(note) == "string" and note ~= "" and ('"' .. note .. '"') or nil
end

-- A guild member by name, from the roster the client has: class file, level, zone, note, rank; nil if not in it.
local function guildInfo(name)
    if not (IsInGuild and IsInGuild() and GetNumGuildMembers and GetGuildRosterInfo) then return nil end
    for i = 1, GetNumGuildMembers() or 0 do
        local full, rank, _, level, _, zone, note, _, _, _, classFile = GetGuildRosterInfo(i)
        full = ns.readable(full)
        if type(full) == "string" and (full == name or (Ambiguate and Ambiguate(full, "short") == name)) then
            note = ns.readable(note)
            rank = ns.readable(rank)
            return ns.readable(classFile), ns.readable(level), ns.readable(zone),
                type(note) == "string" and note ~= "" and ('"' .. note .. '"') or nil,
                type(rank) == "string" and rank ~= "" and rank or true
        end
    end
end

ToastMix.RegisterHook("social", function()
    local friendOnline = ns.pattern(_G.ERR_FRIEND_ONLINE_SS or "|Hplayer:%s|h[%s]|h has come online.")
    local members -- who is in the group; nil until the first look

    ns.listen({
        PLAYER_ENTERING_WORLD = function()
            members = roster() -- who is already here is not news
            if C_GuildInfo and C_GuildInfo.GuildRoster and IsInGuild and IsInGuild() then C_GuildInfo.GuildRoster() end
        end,
        GROUP_ROSTER_UPDATE = function()
            local now = roster()
            if members then
                for name, m in pairs(now) do
                    if not members[name] then showMember(name, m.class, m.level, true) end
                end
                for name, m in pairs(members) do
                    if not now[name] then showMember(name, m.class, m.level, false) end
                end
            end
            members = now
        end,
        CHAT_MSG_SYSTEM = function(message)
            local _, name = ns.match(message, friendOnline)
            if not name then return end
            local isFriend, class, level, area, note = friendInfo(name)
            if isFriend then showFriend(name, class, level, area, note); return end
            if not ns.option("guildOnline") then return end
            local gClass, gLevel, zone, gNote, rank = guildInfo(name)
            if rank then showFriend(name, gClass, gLevel, zone, gNote, rank) end
        end,
    })
    -- the guild roster is the client's copy: ask the server for a fresh one at each loading screen and now
    if C_GuildInfo and C_GuildInfo.GuildRoster and IsInGuild and IsInGuild() then C_GuildInfo.GuildRoster() end
    -- switched on in the settings mid-session there is no PLAYER_ENTERING_WORLD to come: look now, so the group you are
    -- already in is not news and the next join is
    if IsLoggedIn and IsLoggedIn() then members = roster() end
end, {
    label = "Group, friends and guild",
    description = "Group joins and leaves, and friends and guild members coming online with a Whisper button.",
    preview = function()
        local colored, details = who("Auldrion", "MAGE", 12)
        local icon, coords = ns.classIcon("MAGE")
        toast.info(colored .. " " .. ns.title("joined the group"), {
            id = "preview:join", duration = 4, icon = icon or ICONS.group, iconCoords = coords,
            iconColor = (ns.classColor("MAGE")), description = ns.line(details, ns.field("Group", "3/5")),
        })
        toast.info(colored .. " " .. ns.title("is online"), {
            id = "preview:friend", duration = 6, icon = icon or ICONS.friend, iconCoords = coords,
            iconColor = (ns.classColor("MAGE")), description = ns.line(details, ns.field("Zone", "Elwynn Forest")),
            action = { label = WHISPER or "Whisper" }, -- (a sample: the button only closes it)
        })
    end,
})
