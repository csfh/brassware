-- Secret: whether a value from the game is a secret. On this client some values (health, cooldowns, a frame's size
-- in combat) can be handed to an addon that may pass them to the game's own widgets but must never read, compare or do
-- sums with them: doing so is an error. So a value is asked about here before it is looked at.
--
--   ns.secret(...)   true if any of the values is a secret. False for none, and everywhere the client has no secrets.

local _, ns = ...

function ns.secret(...)
    if not issecretvalue then return false end
    for i = 1, select("#", ...) do
        if issecretvalue((select(i, ...))) then return true end
    end
    return false
end
