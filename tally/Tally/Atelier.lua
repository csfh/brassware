-- Atelier: offers the bar's parts to Atelier (the interface restyler), if it is installed, so a look can restyle
-- them like the rest of the interface: a colour, texture and font per state, the border, the text. Behind
-- `if Atelier then`: Atelier is only an optional dependency (see Atelier's Api.lua for the three calls used here).
--
--   Tally.offer(parts)    hands the parts of a bar made by Tally.build (Build.lua) to Atelier; nothing without Atelier
--
-- An item is saved under "@Tally/<key>" and every object bound to it shares one override, so the real bar and the
-- samples in Atelier's studio change together. The four fills are separate items, one per state, so a look can colour
-- each state on its own; Tally's own tints are the default and Atelier's value wins where a look sets one.
--
-- The studio gets one sample bar per state (Atelier.Template): its fill is the one you click to style that state.

local _, Tally = ...

local ADDON = "Tally"
local AREA = "Tally -> Status Bar"

-- key, label, kind, type (Atelier's Types.lua), and the type of an Atelier from before it had it
local PARTS = {
    { "fill.xp", "Experience Fill", "StatusBar", "xpBar", "bar" },
    { "fill.reputation", "Reputation Fill", "StatusBar", "reputationBar", "bar" },
    { "fill.honor", "Honor Fill", "StatusBar", "honorBar", "bar" },
    { "fill.gold", "Gold Fill", "StatusBar", "goldBar", "bar" },
    { "face", "Face", "Texture", "background", "background" },
    { "border", "Border", "Frame", "boxEdge", "boxEdge" },
    { "gloss", "Gloss", "Texture", "texture", "texture" },
    { "spark", "Spark", "Texture", "glow", "glow" },
    { "label", "Label", "FontString", "label", "label" },
    { "percent", "Percent", "FontString", "barText", "barText" },
    { "extra", "Rested Note", "FontString", "barText", "barText" },
    { "numbers", "Numbers", "FontString", "barText", "barText" },
}

-- what the studio's sample of each state shows
local SAMPLES = {
    { key = "xp", label = "Experience", snapshot = { xp = { cur = 1200, total = 5000, level = 12, rested = 800 } } },
    { key = "reputation", label = "Reputation", snapshot = { reputation = {
        name = "Stormwind", label = "Friendly", standing = 9500, lo = 9000, hi = 21000, color = { 0.1, 0.7, 0.2 } } } },
    { key = "honor", label = "Honor", snapshot = { honor = { cur = 400, total = 1000, level = 3 } } },
    { key = "gold", label = "Gold per hour", snapshot = { now = 3600, money = 630000 } },
}

local function objectsOf(parts)
    local list = {
        face = parts.face, border = parts.overlay, gloss = parts.gloss, spark = parts.spark,
        label = parts.label, percent = parts.percent, extra = parts.extra, numbers = parts.numbers,
    }
    for key, fill in pairs(parts.fills) do list["fill." .. key] = fill end
    return list
end

function Tally.offer(parts)
    if not Atelier then return end
    for key, object in pairs(objectsOf(parts)) do Atelier.Bind(ADDON, key, object) end
end

local function sampleReading(sample)
    local readings = Tally.Readings.new({ goldStep = Tally.DEFAULTS.goldStep })
    if sample.key == "gold" then readings.resetGold({ now = 0, money = 0 }) end
    return readings.read(sample.key, sample.snapshot)
end

if Atelier then
    local known = {}
    for _, t in ipairs(Atelier.TYPES or {}) do known[t.key] = true end
    for _, part in ipairs(PARTS) do
        local type = known[part[4]] and part[4] or part[5]
        Atelier.Declare(ADDON, part[1], { area = AREA, label = part[2], kind = part[3], type = type })
    end

    if Atelier.Template then
        for _, sample in ipairs(SAMPLES) do
            Atelier.Template(ADDON, "sample." .. sample.key, { label = "Tally: " .. sample.label,
                build = function(parent)
                    -- a bar of its own, outside the real one: nothing can click it (the studio puts its clicks on
                    -- top) and it listens to nothing
                    local parts = Tally.build(parent, parent:GetFrameLevel() + 1)
                    parts.frame:EnableMouse(false)
                    parts.frame:SetSize(Tally.DEFAULT_SIZE[1], Tally.DEFAULT_SIZE[2])
                    Tally.offer(parts)
                    Tally.draw(parts, sampleReading(sample))
                    return parts.frame
                end })
        end
    end
end
