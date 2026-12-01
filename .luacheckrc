-- luacheck settings for Brassware: run from the repository root as `luacheck --std lua51 src/`.
std = "lua51"
max_line_length = false

-- Globals the addon writes: its saved variables, its slash command, and the slash command table it adds to.
globals = {
    "BrasswareDB",
    "SLASH_BRASSWARE1",
    "SlashCmdList",
}

-- The game's own API, which the addon reads.
read_globals = {
    "C_AddOns",
    "C_Timer",
    "CreateFrame",
    "GameTooltip",
    "GetAddOnMetadata",
    "GetCursorPosition",
    "GetMinimapShape",
    "GetTime",
    "Minimap",
    "UIParent",
    "UISpecialFrames",
    "geterrorhandler",
    "hooksecurefunc",
    "issecurevariable",
}
