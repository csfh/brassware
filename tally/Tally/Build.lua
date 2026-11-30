-- Build: the bar's parts, and drawing a reading on them. No events, no clicks and no placing it anywhere: that is
-- Bar.lua's, so a sample bar for Atelier's studio can be made the same way and be a bar of its own.
--
--   local parts = Tally.build(parent, level, strata)   makes the bar as a child of `parent`, at frame level `level`;
--                                                       `strata` only for a bar that sits on its own (the real one):
--                                                       a sample inside Atelier's page takes its parent's
--   Tally.draw(parts, reading)                  shows a reading (Readings.lua); nil or Readings.NONE shows "No data"
--
--   parts = { frame, face, fills = { xp, reputation, honor, gold }, rested, overlay, gloss, spark,
--             label, percent, extra, numbers, textures = { fill, face, border, gloss, spark } }
-- Each state has a fill of its own, one on top of the other with only the shown state's visible, so Atelier can style
-- them apart (Atelier.lua). The rested ghost, the frame's black backing and the placement are Tally's alone.

local _, Tally = ...

local FALLBACK_FILL = "Interface\\TargetingFrame\\UI-StatusBar"
local FALLBACK_SPARK = "Interface\\CastingBar\\UI-CastingBar-Spark"
local FALLBACK_BORDER = "Interface\\Tooltips\\UI-Tooltip-Border"
local BACKING = "Interface\\Tooltips\\UI-Tooltip-Background"

function Tally.build(parent, level, strata)
    local textures = {}
    for kind in pairs(Tally.MEDIA) do textures[kind] = Tally.media(kind) end

    -- Layer 1, this frame: opaque and edge to edge, so nothing of the stock bar under it shows through.
    local frame = CreateFrame("Button", nil, parent, "BackdropTemplate")
    if strata then frame:SetFrameStrata(strata) end
    frame:SetFrameLevel(level)
    frame:SetBackdrop({ bgFile = BACKING, insets = { left = 0, right = 0, top = 0, bottom = 0 } })
    frame:SetBackdropColor(0.04, 0.04, 0.06, 1)

    -- the bars sit 1 px in from the left, 2 from the bottom and the right, 1 from the top
    local function inset(region)
        region:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 1, 2)
        region:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -1)
    end
    local function newBar(frameLevel)
        local bar = CreateFrame("StatusBar", nil, frame)
        bar:SetFrameLevel(frameLevel)
        inset(bar)
        bar:SetMinMaxValues(0, 1)
        bar:SetValue(0)
        bar:SetStatusBarTexture(textures.fill or FALLBACK_FILL)
        bar:Hide()
        return bar
    end

    local face = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    inset(face)
    if textures.face then face:SetTexture(textures.face) else face:SetColorTexture(0.05, 0.06, 0.12, 1) end

    -- Layer 2: the rested ghost, then one fill per state (all the same size, one visible at a time)
    local rested = newBar(level + 1)
    local fills = {}
    for i, key in ipairs(Tally.Readings.KEYS) do fills[key] = newBar(level + 1 + i) end
    local top = level + 2 + #Tally.Readings.KEYS

    -- Layer 3, above the fills: the border (a backdrop with only an edge), the gloss, the spark and the text. A
    -- child frame, because a frame's own textures draw below its children whatever their layer.
    local overlay = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    overlay:SetAllPoints(frame)
    overlay:SetFrameLevel(top)
    overlay:SetBackdrop({ edgeFile = textures.border or FALLBACK_BORDER, edgeSize = textures.border and 8 or 10 })

    -- the game draws a backdrop's edge on BORDER, so the gloss goes under it, on BACKGROUND
    local gloss = overlay:CreateTexture(nil, "BACKGROUND", nil, 1)
    if textures.gloss then
        gloss:SetTexture(textures.gloss)
        inset(gloss)
    else
        gloss:SetColorTexture(1, 1, 1, 0.10) -- until the client knows the file: a hairline of light
        gloss:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, -2)
        gloss:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, -2)
        gloss:SetHeight(1)
    end

    local spark = overlay:CreateTexture(nil, "ARTWORK", nil, 2)
    spark:SetTexture(textures.spark or FALLBACK_SPARK)
    if textures.spark then spark:SetSize(6, 22) else spark:SetSize(14, 26) end
    spark:SetBlendMode("ADD")
    spark:Hide()

    -- Three zones: the label at the left end, the percent (or the rate) in the centre, the numbers at the right end,
    -- each cut off against its neighbour. The rested note is a string of its own beside the percent, so the percent
    -- stays exactly centred, and with no note it has no width.
    local label = overlay:CreateFontString(nil, "OVERLAY")
    local percent = overlay:CreateFontString(nil, "OVERLAY")
    local extra = overlay:CreateFontString(nil, "OVERLAY")
    local numbers = overlay:CreateFontString(nil, "OVERLAY")
    percent:SetPoint("CENTER", frame, "CENTER", 0, 0)
    percent:SetJustifyH("CENTER")
    extra:SetPoint("LEFT", percent, "RIGHT", 6, 0)
    extra:SetJustifyH("LEFT")
    label:SetPoint("LEFT", frame, "LEFT", 10, 0)
    label:SetPoint("RIGHT", percent, "LEFT", -8, 0)
    label:SetJustifyH("LEFT")
    numbers:SetPoint("RIGHT", frame, "RIGHT", -10, 0)
    numbers:SetPoint("LEFT", extra, "RIGHT", 8, 0)
    numbers:SetJustifyH("RIGHT")
    local font = textures.font or STANDARD_TEXT_FONT
    for text, size in pairs({ [label] = 11, [numbers] = 11, [percent] = 13, [extra] = 10 }) do
        text:SetFont(font, size, "THICKOUTLINE")
        text:SetWordWrap(false)
        text:SetTextColor(1, 1, 1)
        text:SetShadowColor(0, 0, 0, 1)
        text:SetShadowOffset(1, -1)
    end
    label:SetTextColor(0.88, 0.88, 0.94) -- a touch dimmer than the figures
    extra:SetTextColor(0.70, 0.70, 0.78) -- and the note dimmer still

    return {
        frame = frame, face = face, fills = fills, rested = rested, overlay = overlay, gloss = gloss, spark = spark,
        label = label, percent = percent, extra = extra, numbers = numbers, textures = textures,
    }
end

function Tally.draw(parts, reading)
    reading = reading or Tally.Readings.NONE
    local color = reading.color
    parts.overlay:SetBackdropBorderColor(color[1], color[2], color[3], 0.9)
    parts.label:SetText(reading.label or "")
    parts.percent:SetText(reading.percent or "")
    parts.extra:SetText(reading.extra or "")
    parts.numbers:SetText(reading.numbers or "")

    local shown
    for key, bar in pairs(parts.fills) do
        if key == reading.key and reading.fill then
            bar:SetStatusBarColor(color[1], color[2], color[3])
            bar:SetValue(reading.fill)
            bar:Show()
            shown = bar
        else
            bar:Hide()
        end
    end

    -- the glow rides the fill's leading edge, tinted; none when it is empty or full
    local edge = shown and shown:GetStatusBarTexture()
    if edge and reading.fill > 0.002 and reading.fill < 0.998 then
        parts.spark:ClearAllPoints()
        parts.spark:SetPoint("CENTER", edge, "RIGHT", 0, 0)
        parts.spark:SetVertexColor(color[1], color[2], color[3])
        parts.spark:Show()
    else
        parts.spark:Hide()
    end

    -- rested XP: a translucent ghost of the fill, behind it and reaching past its end
    if reading.rested then
        parts.rested:SetStatusBarColor(color[1], color[2], color[3], 0.38)
        parts.rested:SetValue(reading.rested)
        parts.rested:Show()
    else
        parts.rested:Hide()
    end
end
