-- Toaster hook "mail": new mail (and who it is from), mail sent (to whom) or failed, auctions sold, expired, outbid
-- or won (with the item's icon and what to do next), and trades (with whom, and the gold that changed hands).
-- At a mailbox, mail that expires within a day (once per visit; switchable on its own: option "mailExpiring").

local _, ns = ...
local toast = _G.ToastMix

local ICONS = ns.Style.ICONS

local function itemIcon(name)
    if not (C_Item and C_Item.GetItemInfoInstant) then return nil end
    local ok, _, _, _, _, icon = pcall(C_Item.GetItemInfoInstant, name)
    return ok and icon or nil
end

-- Mail in the inbox that expires within a day: how many, how many hold items, and any cash on delivery.
local function checkExpiring()
    if not (ns.option("mailExpiring") and GetInboxNumItems and GetInboxHeaderInfo) then return end
    local count, withItems, cod = 0, 0, 0
    for i = 1, (GetInboxNumItems() or 0) do
        local _, _, _, _, _, codAmount, daysLeft, itemCount = GetInboxHeaderInfo(i)
        if type(daysLeft) == "number" and daysLeft < 1 then
            count = count + 1
            if (itemCount or 0) > 0 then withItems = withItems + 1 end
            cod = cod + (codAmount or 0)
        end
    end
    if count == 0 then return end
    toast.warning(ns.title(count == 1 and "1 mail expires within a day" or (count .. " mails expire within a day")), {
        id = "mailexpire", duration = 8, icon = ICONS.mail,
        description = ns.line(ns.field("With Items", withItems > 0 and withItems or nil),
            ns.field("COD", cod > 0 and ns.coins(cod) or nil), ns.hint("Take what you want to keep")),
    })
end

local function showMail(senders)
    toast.info(ns.title("new mail"), {
        id = "mail", duration = 8, icon = ICONS.mail,
        description = ns.line(ns.field("From", #senders > 0 and table.concat(senders, ", ") or nil),
            ns.hint("Open it at any mailbox")),
    })
end

local function showSent(recipient, subject, money)
    toast.success(ns.title("mail sent"), {
        id = "mailsent", duration = 4, icon = ICONS.mail,
        description = ns.line(ns.field("To", recipient), ns.field("Subject", subject),
            ns.field("Money", (tonumber(money) or 0) > 0 and ns.coins(money) or nil)),
    })
end

local AUCTION_TEXT = {
    sold    = { toast.success, ns.title("auction sold"), "Collect the gold at a mailbox" },
    expired = { toast.warning, ns.title("auction expired"), "The item is back in your mailbox" },
    outbid  = { toast.warning, ns.title("outbid"), "Bid again at the auction house" },
    won     = { toast.success, ns.title("auction won"), "Collect the item at a mailbox" },
}

local function showAuction(kind, item)
    local spec = AUCTION_TEXT[kind]
    spec[1](spec[2], {
        id = "auction:" .. kind .. ":" .. item, duration = 8, icon = itemIcon(item) or ICONS.auction,
        description = ns.line(ns.field("Item", item), ns.hint(spec[3])),
    })
end

local function showTrade(partner, got, gave)
    toast.success(ns.title("trade complete"), {
        id = "trade", duration = 5, icon = ICONS.trade,
        description = ns.line(ns.field("With", partner),
            ns.field("Got", (tonumber(got) or 0) > 0 and ns.coins(got) or nil),
            ns.field("Gave", (tonumber(gave) or 0) > 0 and ns.coins(gave) or nil)),
    })
end

-- SendMail is hooked once for good (a hook cannot be removed); it passes the call on to whichever setup of this
-- hook is live, and ns.bind makes an old one (switched off since) do nothing.
local onSendMail
if hooksecurefunc and SendMail then
    hooksecurefunc("SendMail", function(...) if onSendMail then onSendMail(...) end end)
end

ToastMix.RegisterHook("mail", function()
    -- (the game's own strings; the English text only if this client lacks the name)
    local auctions = {
        sold = ns.pattern(_G.ERR_AUCTION_SOLD_S or "A buyer has been found for your auction of %s."),
        expired = ns.pattern(_G.ERR_AUCTION_EXPIRED_S or "Your auction of %s has expired."),
        outbid = ns.pattern(_G.ERR_AUCTION_OUTBID_S or "You have been outbid on %s."),
        won = ns.pattern(_G.ERR_AUCTION_WON_S or "You won an auction for %s"),
    }
    local tradeDone = ns.pattern(_G.ERR_TRADE_COMPLETE or "Trade complete.")
    local hadMail = HasNewMail and HasNewMail() or false
    local sending -- the mail being sent: { recipient, subject, money }
    local trade = {} -- the open trade: partner, and the gold each side put in

    onSendMail = ns.bind(function(recipient, subject)
        sending = { recipient = ns.readable(recipient), subject = ns.readable(subject) or "",
            money = GetSendMailMoney and GetSendMailMoney() or 0 }
    end)

    local checkedThisVisit = false
    ns.listen({
        MAIL_SHOW = function() checkedThisVisit = false end,
        MAIL_INBOX_UPDATE = function()
            if checkedThisVisit then return end
            checkedThisVisit = true
            checkExpiring()
        end,
        UPDATE_PENDING_MAIL = function()
            local now = HasNewMail and HasNewMail() or false
            if now and not hadMail then
                local senders = {}
                if GetLatestThreeSenders then
                    for _, name in ipairs({ GetLatestThreeSenders() }) do
                        if type(ns.readable(name)) == "string" then senders[#senders + 1] = name end
                    end
                end
                showMail(senders)
            end
            hadMail = now
        end,
        MAIL_SEND_SUCCESS = function()
            local s = sending or {}
            showSent(s.recipient, s.subject or "", s.money)
            sending = nil
        end,
        MAIL_FAILED = function()
            toast.error(ns.title("mail not sent"), {
                id = "mailfailed", duration = 6, icon = ICONS.mail,
                description = ns.line(ns.field("To", sending and sending.recipient or nil),
                    ns.hint("Check the name, the postage and that the item can be mailed")),
            })
            sending = nil
        end,
        TRADE_SHOW = function()
            trade = { partner = ns.readable(UnitName("NPC")) }
        end,
        TRADE_MONEY_CHANGED = function()
            trade.got = GetTargetTradeMoney and GetTargetTradeMoney() or trade.got
            trade.gave = GetPlayerTradeMoney and GetPlayerTradeMoney() or trade.gave
        end,
        TRADE_ACCEPT_UPDATE = function()
            trade.got = GetTargetTradeMoney and GetTargetTradeMoney() or trade.got
            trade.gave = GetPlayerTradeMoney and GetPlayerTradeMoney() or trade.gave
        end,
        CHAT_MSG_SYSTEM = function(message)
            for kind, pattern in pairs(auctions) do
                local item = ns.match(message, pattern)
                if item then return showAuction(kind, item) end
            end
            if ns.match(message, tradeDone) then showTrade(trade.partner, trade.got, trade.gave) end
        end,
    })
end, {
    label = "Mail, auctions and trades",
    description = "New mail, mail sent or failed, auctions sold, expired, outbid or won, and trades.",
    preview = function()
        showMail({ "Auldrion" })
        showAuction("sold", "Linen Cloth")
    end,
})
