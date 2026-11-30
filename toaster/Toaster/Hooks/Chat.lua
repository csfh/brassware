-- Toaster hook "chat": whispers, from characters and from Battle.net friends. One toast per sender, showing the
-- latest message; more messages while it is up update it and count up ("3 messages"). A Reply button opens the chat
-- box with the whisper to them started. A message the game keeps secret is not shown, only that one came.
-- Mentions (option "mentions"): your character's name in guild, officer, party, raid, say or yell chat, as a whole
-- word, with a Reply button that opens the chat box on that channel (a whisper for say and yell). Secret text is
-- skipped, and so are your own lines.

local _, ns = ...
local toast = _G.ToastMix

local ICONS, COLORS = ns.Style.ICONS, ns.Style.COLORS

local function sendTell(name)
    local util = _G.ChatFrameUtil
    if util and util.SendTell then util.SendTell(name)
    elseif ChatFrame_SendTell then ChatFrame_SendTell(name) end
end

local function sendBNetTell(tokenizedName)
    local util = _G.ChatFrameUtil
    if util and util.SendBNetTell then util.SendBNetTell(tokenizedName)
    elseif ChatFrame_SendBNetTell then ChatFrame_SendBNetTell(tokenizedName) end
end

-- event -> channel name for the title, and the chat type the reply opens (nil: whisper the sender)
local CHANNELS = {
    CHAT_MSG_GUILD = { "guild", "GUILD" }, CHAT_MSG_OFFICER = { "officer chat", "OFFICER" },
    CHAT_MSG_PARTY = { "party", "PARTY" }, CHAT_MSG_PARTY_LEADER = { "party", "PARTY" },
    CHAT_MSG_RAID = { "raid", "RAID" }, CHAT_MSG_RAID_LEADER = { "raid", "RAID" },
    CHAT_MSG_SAY = { "say" }, CHAT_MSG_YELL = { "yell" },
}

-- Whether `name` is in `text` as a whole word. Works on the UTF-8 bytes: a byte at 0x80 or above is part of a letter
-- (so "Zoë" is one word and "Élan" ends where it should), and so are ASCII letters and digits. Case is folded for
-- ASCII only (string.lower leaves accented capitals as they are): "zoë" matches "Zoë", "ÉLAN" does not match "Élan".
local function isWordByte(b) return b and (b >= 0x80 or (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)) end
function ns.mentions(text, name)
    if type(text) ~= "string" or type(name) ~= "string" or name == "" then return false end
    local haystack, needle = text:lower(), name:lower()
    local from = 1
    while true do
        local s, e = haystack:find(needle, from, true)
        if not s then return false end
        if not isWordByte(haystack:byte(s - 1)) and not isWordByte(haystack:byte(e + 1)) then return true end
        from = s + 1
    end
end

local function openChat(chatType)
    local slash = chatType == "GUILD" and "/g " or chatType == "OFFICER" and "/o " or chatType == "PARTY" and "/p "
        or chatType == "RAID" and "/raid " or nil
    if not slash then return end
    local util = _G.ChatFrameUtil
    if util and util.OpenChat then util.OpenChat(slash)
    elseif ChatFrame_OpenChat then ChatFrame_OpenChat(slash) end
end

ToastMix.RegisterHook("chat", function()
    local counts = {} -- toast id -> messages while it is up

    local function show(id, title, text, icon, iconCoords, color, reply, option)
        if not counts[id] and ns.quiet(id) then return end -- (a card still up is updated, never held back)
        counts[id] = (counts[id] or 0) + 1
        local count = counts[id]
        local function forget() counts[id] = nil end
        toast.toast(title, {
            id = id, duration = 8, icon = icon, iconCoords = iconCoords, color = color, option = option,
            badge = count > 1 and count or nil, onDismiss = forget, onAutoClose = forget,
            description = ns.line(text and ('"' .. text .. '"') or ns.hint("Sent you a whisper"),
                ns.field("Messages", count > 1 and count or nil)),
            action = { label = "Reply", onClick = reply },
        })
    end

    local me = UnitName and ns.readable(UnitName("player"))
    local mentionHandlers = {}
    for event, channel in pairs(CHANNELS) do
        mentionHandlers[event] = function(text, sender, _, _, _, _, _, _, _, _, _, guid)
            if not ns.option("mentions") or type(me) ~= "string" then return end
            text, sender = ns.readable(text), ns.readable(sender)
            if type(sender) ~= "string" or sender == "" or not ns.mentions(text, me) then return end
            local short = Ambiguate and Ambiguate(sender, "short") or sender
            if short == me then return end
            local classFile = guid and GetPlayerInfoByGUID and select(2, GetPlayerInfoByGUID(guid)) or nil
            local _, hex = ns.classColor(classFile)
            local icon, coords = ns.classIcon(classFile)
            local chatType = channel[2]
            show("mention:" .. sender, (hex or "") .. short .. (hex and "|r" or "") .. " " .. ns.title("mentioned you in " .. channel[1]),
                text, icon or ICONS.mention, coords, COLORS.channel,
                function() if chatType then openChat(chatType) else sendTell(sender) end end, "mentions")
        end
    end
    ns.listen(mentionHandlers)

    ns.listen({
        CHAT_MSG_WHISPER = function(text, sender, _, _, _, _, _, _, _, _, _, guid)
            sender = ns.readable(sender)
            if type(sender) ~= "string" or sender == "" then return end
            local short = Ambiguate and Ambiguate(sender, "short") or sender
            local classFile = guid and GetPlayerInfoByGUID and select(2, GetPlayerInfoByGUID(guid)) or nil
            local _, hex = ns.classColor(classFile)
            local icon, coords = ns.classIcon(classFile)
            local message = ns.readable(text)
            show("whisper:" .. sender, (hex or "") .. short .. (hex and "|r" or "") .. " " .. ns.title("whispered you"),
                type(message) == "string" and message ~= "" and message or nil,
                icon or ICONS.whisper, coords, COLORS.whisper, function() sendTell(sender) end)
        end,
        CHAT_MSG_BN_WHISPER = function(text, sender)
            sender = ns.readable(sender)
            if type(sender) ~= "string" or sender == "" then return end
            local message = ns.readable(text)
            -- the sender is a Battle.net token (|K...|k) that the game draws as the friend's name
            show("bnwhisper:" .. sender, sender .. " " .. ns.title("whispered you"),
                type(message) == "string" and message ~= "" and message or nil,
                ICONS.bnet, nil, COLORS.bnet, function() sendBNetTell(sender) end)
        end,
    })
end, {
    label = "Whispers and mentions",
    description = "Whispers from characters and Battle.net friends, and your name in group or guild chat, with a Reply button.",
    preview = function()
        local _, hex = ns.classColor("MAGE")
        local name = (hex or "") .. "Auldrion" .. (hex and "|r" or "")
        local icon, coords = ns.classIcon("MAGE")
        toast.toast(name .. " " .. ns.title("whispered you"), {
            id = "preview:whisper", duration = 8, icon = icon or ICONS.whisper, iconCoords = coords, color = COLORS.whisper,
            description = ns.line('"Are you free for a dungeon?"'), action = { label = "Reply" },
        })
        toast.toast(name .. " " .. ns.title("mentioned you in guild"), {
            id = "preview:mention", duration = 8, icon = icon or ICONS.mention, iconCoords = coords, color = COLORS.channel,
            description = ns.line('"Auldrion, the raid starts at eight"'), action = { label = "Reply" },
        })
    end,
})
