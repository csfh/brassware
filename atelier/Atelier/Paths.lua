-- Paths: how Atelier names a UI element so it can find the same one again after a reload.
--
-- The game's own debug name with parent keys preferred (GetDebugName(true)) is a dotted path from a global frame down
-- through the keys each parent holds its children under: "PlayerFrame.PlayerFrameContent.PlayerFrameContentMain".
-- That is the path. It is only kept when following it back from _G lands on the very same object; anything unnamed
-- on the way (a pooled aura icon, a region with no key) gives a name that does not resolve, and the element can be
-- edited for this session only. When the game names the frames on the way with commas ("UIParent, BagsBar,
-- MainMenuBarBackpackButton.FreeSlots"), the last part that resolves back to the object is its path.

local _, ns = ...
local Paths = {}
ns.Paths = Paths

local secret = ns.secret -- (Secret.lua)

-- Follow a dotted path from _G. nil if any step is missing or is not a UI object. A path another addon registered
-- ("@addon/key", Api.lua) gives the first object bound to it.
function Paths.resolve(path)
    if type(path) ~= "string" or path == "" then return nil end
    local registered = ns.Registry and ns.Registry.objects(path)
    if registered then return registered[1] end
    local first, rest = path:match("^([^%.]+)(.*)$")
    local object = first and _G[first]
    for key in (rest or ""):gmatch("%.([^%.]+)") do
        if type(object) ~= "table" then return nil end
        local ok, child = pcall(function() return object[key] end)
        if not ok then return nil end
        object = child
    end
    if type(object) == "table" and type(object.GetObjectType) == "function" then return object end
end

-- The path for an object and a label to show for it. The path is nil when it cannot be followed back to the object
-- (the label is then the best name the game has, for display only).
function Paths.describe(object)
    if type(object) ~= "table" or type(object.GetDebugName) ~= "function" then return nil, "?" end
    local ok, name = pcall(object.GetDebugName, object, true)
    if not ok or type(name) ~= "string" or secret(name) or name == "" then return nil, "?" end
    if Paths.resolve(name) == object then return name, name end
    -- "UIParent, BagsBar, MainMenuBarBackpackButton.FreeSlots": the game lists the frames on the way by name, comma
    -- separated, when a step is not a parent key. Each tail of that list is a path of its own from a global frame; one
    -- that leads back to the very same object is the stable name (the shortest wins: the nearest global frame).
    local tail = name
    while true do
        tail = tail:match("^[^,]*,%s*(.+)$")
        if not tail then break end
        if Paths.resolve(tail) == object then return tail, tail end
    end
    return nil, name
end
