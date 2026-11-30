-- Toaster: the style every card is built to (TOAST-STYLE.md has the rules in words). This file holds what the hooks draw
-- from, so no hook picks a colour, an icon or a label of its own:
--   ns.Style.COLORS   the type colours (success, info, warning, error, default) and the named tokens (xp, rested, ...)
--   ns.Style.ICONS    one icon list per kind of event (the first the client has wins)
--   ns.Style.LABELS   the vocabulary of a description's labels (ns.field); tools/lint-style.lua checks hooks against it
--   ns.title(text, more)   Title Case for a literal title; `more` when text follows it, so a minor last word stays small
--   ns.alert(text)    text in the critical colour

local _, ns = ...

local Style = {}
ns.Style = Style

--------------------------------------------------------------------------------
-- Colours
--------------------------------------------------------------------------------

local COLORS = {
    -- by type: a card's icon frame, progress fill, title and border
    default = { 0.80, 0.82, 0.88 }, -- (icon frame and fill only: a default card's title and border stay the game's)
    success = { 0.30, 0.78, 0.45 },
    error   = { 0.92, 0.33, 0.33 },
    warning = { 0.96, 0.72, 0.22 },
    info    = { 0.35, 0.62, 0.95 },
    loading = { 0.55, 0.62, 0.78 },
    -- named, shared by every card that needs them
    xp      = { 0.58, 0.35, 0.90 },
    rested  = { 0.25, 0.55, 1.00 },
    whisper = { 1.00, 0.50, 1.00 },
    bnet    = { 0.00, 0.80, 1.00 },
    channel = { 0.25, 1.00, 0.25 },
    junk    = { 0.62, 0.62, 0.62 },
    muted   = { 0.60, 0.60, 0.64 },
}
COLORS.mana = COLORS.rested
COLORS.critical = COLORS.error
COLORS.caution = COLORS.warning
Style.COLORS = COLORS

-- The colour of a debuff's dispel type (this client has no DebuffTypeColor).
Style.DISPEL = {
    Magic = { 0.20, 0.60, 1.00 }, Curse = { 0.60, 0.00, 1.00 }, Disease = { 0.60, 0.40, 0.00 }, Poison = { 0.00, 0.60, 0.00 },
}

--------------------------------------------------------------------------------
-- Icons: one list per kind of event, the first the client has wins. A card about a thing (an item, a spell, a faction,
-- a player's class) shows the thing's own icon and uses these only as the fallback. One icon, one kind of event.
--------------------------------------------------------------------------------

local I = "Interface\\Icons\\"
Style.ICONS = {
    group        = { "socialqueuing-icon-group", I .. "INV_Misc_GroupNeedMore" },
    friend       = { "groupfinder-icon-friend", I .. "INV_Misc_GroupLooking" },
    guild        = { I .. "INV_Shirt_GuildTabard_01" },
    whisper      = { I .. "UI_Chat" },
    mail         = { I .. "INV_Letter_15" },
    auction      = { I .. "INV_Misc_Coin_02" },
    trade        = { I .. "INV_Misc_Coin_06", I .. "INV_Misc_Bag_10" },
    gold         = { I .. "INV_Misc_Coin_01" },
    junk         = { I .. "INV_Misc_Bag_10" },
    questAccepted = { "QuestNormal", "Interface\\QuestFrame\\UI-QuestLog-BookIcon" },
    questReady   = { "QuestTurnin", "Interface\\GossipFrame\\ActiveQuestIcon" },
    questDone    = { "common-icon-checkmark", I .. "Achievement_Quests_Completed_06" },
    objective    = { I .. "INV_Misc_Note_02" },
    discovered   = { I .. "icon_treasuremap" },
    levelUp      = { I .. "Spell_Holy_SurgeOfLight" },
    talents      = { I .. "Ability_Marksmanship", I .. "INV_Misc_Book_11" },
    reputation   = { I .. "Achievement_Reputation_01" },
    skill        = { I .. "INV_Misc_Book_09" },
    xp           = { I .. "XP_Icon", I .. "Spell_Holy_SurgeOfLight" },
    honor        = { "PVPCurrency-Honor-Horde", I .. "INV_BannerPVP_02" },
    trainer      = { I .. "INV_Misc_Book_11", I .. "INV_Misc_Note_01" },
    resting      = { I .. "Spell_Nature_Sleep", I .. "INV_Misc_Note_01" },
    durability   = { I .. "INV_Misc_Wrench_01" },
    bags         = { I .. "INV_Misc_Bag_08", I .. "INV_Misc_Bag_EnchantedRunecloth" },
    ammo         = { I .. "INV_Ammo_Arrow_02" },
    petUnhappy   = { I .. "Ability_Hunter_BeastTraining" },
    petContent   = { I .. "INV_Misc_Food_14" },
    instance     = { I .. "INV_Misc_Key_14", I .. "INV_Misc_Key_03" },
    hearthstone  = { I .. "INV_Misc_Rune_01" },
    repair       = { I .. "INV_Hammer_20", I .. "INV_Misc_Wrench_01" },
    record       = { I .. "INV_Misc_Trophy_Argent", I .. "Achievement_Level_10" },
    lifeRecord   = { I .. "Spell_Holy_Renew", I .. "INV_Misc_Note_01" },
    enemy        = { I .. "Ability_Warrior_Challange", I .. "INV_Sword_04" },
    flagHorde    = { I .. "INV_BannerPVP_01" },
    flagAlliance = { I .. "INV_BannerPVP_02" },
    health       = { I .. "Spell_Holy_SealOfSacrifice" },
    mana         = { I .. "Spell_Shadow_ManaBurn" },
    session      = { I .. "INV_Misc_PocketWatch_01", I .. "INV_Misc_Note_01" },
    mention      = { I .. "INV_Misc_Bell_01", I .. "INV_Misc_Note_02" },
    bnet         = { "Interface\\FriendsFrame\\Battlenet-Battleneticon" },
}

--------------------------------------------------------------------------------
-- Labels: the words a description's labels (ns.field) use. One word for one meaning.
--------------------------------------------------------------------------------

local words = {
    "Player", "Item", "Type", "Level", "Class", "Guild", "Rank", "Zone", "Group", "Quest", "Progress", "Binding",
    "Owned", "You Have", "Sells For", "Worth", "Cost", "Money", "Rested XP", "Rate", "Kills", "Quests", "Levels",
    "Deaths", "XP", "Honor Level", "Health", "Mana", "Power", "Free Slots", "Gray Items", "Durability", "Under Half",
    "Stacks", "Lasts", "From", "To", "Subject", "With", "Got", "Gave", "Flagged", "Home", "Note", "Messages", "Points",
    "Reputation", "Standing", "Was", "Now", "Skill", "Talents", "Spells", "With Items", "COD", "Amount", "Debuff",
    "Left", "Of", "Previous Best", "Previous Level", "Before", "More Like That", "Wears Off In", "Runs Out In",
    "Level In", "In Log", "Repair", "Down To", "Counted Since", "Milestone",
}
Style.LABELS = {}
for _, word in ipairs(words) do Style.LABELS[word] = true end
-- "To Level 57", "To Next Level", "To Cap", "To Honored": where a quantity is counting down to something
function Style.knownLabel(label)
    return Style.LABELS[label] == true or label:sub(1, 3) == "To "
end

--------------------------------------------------------------------------------
-- Title Case
--------------------------------------------------------------------------------

local MINOR = {}
for word in ("a an the and but or nor of in on at to for by with as vs"):gmatch("%S+") do MINOR[word] = true end
local ACRONYMS = { xp = "XP", pvp = "PvP", npc = "NPC", cod = "COD", bnet = "BNet", hp = "HP" }

-- Title Case for a literal title: every word capitalised except the minor ones (a, the, of, in ...) that are not first or
-- last; acronyms (XP, PvP) in their own case. A word that already has capitals inside it, digits, or a colour code is left
-- as it is, so the game's names and an already correct title pass through unchanged. Apply it to the literal parts of a
-- title only (the game's own names are never run through it). `more`: more text follows this piece (a zone's name, an
-- amount), so its last word is not the title's last and a minor word stays small: ns.title("resting in", true) .. " " .. zone
function ns.title(text, more)
    if type(text) ~= "string" or text == "" then return text end
    local tokens = {}
    for token in text:gmatch("%S+") do tokens[#tokens + 1] = token end
    local last = more and math.huge or #tokens
    for i, token in ipairs(tokens) do
        local lead, word, tail = token:match("^([^%w|]*)([%a']+)([^%w|]*)$")
        if word then
            local lower = word:lower()
            if ACRONYMS[lower] then
                word = ACRONYMS[lower]
            elseif MINOR[lower] and i ~= 1 and i ~= last then
                word = lower
            elseif word == lower then
                word = word:sub(1, 1):upper() .. word:sub(2)
            end
            tokens[i] = lead .. word .. tail
        end
    end
    return table.concat(tokens, " ")
end

-- Text in the critical colour, for a warning inside a description.
function ns.alert(text)
    if text == nil or text == "" then return nil end
    local c = COLORS.critical
    return string.format("|cff%02x%02x%02x%s|r", c[1] * 255, c[2] * 255, c[3] * 255, text)
end

-- A sentence with its first letter capital ("your fastest since level 15" -> "Your fastest since level 15").
function ns.sentence(text)
    if type(text) ~= "string" or text == "" then return text end
    return text:sub(1, 1):upper() .. text:sub(2)
end
