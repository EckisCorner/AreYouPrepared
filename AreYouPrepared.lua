-- Are You Prepared?: freely editable item checklists with have/need and a ready indicator.
-- /ayp to open. Lists can hold any item (consumables, keys, reagents, ...).

local ADDON = ...
local DB

------------------------------------------------------------------------
-- API compatibility
------------------------------------------------------------------------
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemCountRaw = (C_Item and C_Item.GetItemCount) or _G.GetItemCount
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon
local GetNumSlots = (C_Container and C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
local GetSlotItemID = (C_Container and C_Container.GetContainerItemID) or _G.GetContainerItemID
local GetSlotInfo = (C_Container and C_Container.GetContainerItemInfo) or _G.GetContainerItemInfo
local KEYRING = _G.KEYRING_CONTAINER or -2

local function SlotCount(bag, slot)
    local a, b = GetSlotInfo(bag, slot)
    if type(a) == "table" then return a.stackCount or 1 end
    return b or 1
end

-- Count in a container range by scanning slots (used for the keyring).
local function ScanContainer(bag, itemID)
    local ok, n = pcall(GetNumSlots, bag)
    if not ok or not n or n <= 0 then return 0 end
    local total = 0
    for slot = 1, n do
        if GetSlotItemID(bag, slot) == itemID then
            total = total + SlotCount(bag, slot)
        end
    end
    return total
end

-- Bags you carry: the backpack, the four bag slots and the reagent bag (modern clients)
local function CarriedBags()
    local bags = {}
    for bag = 0, (NUM_BAG_SLOTS or 4) do bags[#bags + 1] = bag end
    local rb = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag
    if rb and rb > (NUM_BAG_SLOTS or 4) then bags[#bags + 1] = rb end
    return bags
end

local function ScanBags(itemID)
    local total = 0
    for _, bag in ipairs(CarriedBags()) do
        total = total + ScanContainer(bag, itemID)
    end
    return total
end

-- Returns: carried (bags + keyring), bank.
-- Counts are cached until the next frame (or the next bag/bank event), so the
-- window, tracker, minimap badge and buff bar share one count per item.
local countCache, countCacheArmed = {}, false
local function ClearCountCache()
    wipe(countCache)
    countCacheArmed = false
end
local function CountItemRaw(itemID)
    local bags = GetItemCountRaw(itemID, false) or 0
    local all = GetItemCountRaw(itemID, true) or bags
    -- one pass over bags + keyring counts every item; shared by all items until the
    -- cache is cleared (next frame or bag event), instead of one pass per item
    local totals = countCache.__bags
    if not totals then
        totals = {}
        local bags = CarriedBags()
        bags[#bags + 1] = KEYRING
        for _, bag in ipairs(bags) do
            local ok, n = pcall(GetNumSlots, bag)
            for slot = 1, (ok and n or 0) do
                local id = GetSlotItemID(bag, slot)
                if id then totals[id] = (totals[id] or 0) + SlotCount(bag, slot) end
            end
        end
        countCache.__bags = totals
    end
    local scanned = totals[itemID] or 0
    local carried = math.max(bags, scanned)
    local bank = math.max(0, all - bags)
    return carried, bank
end
local function CountItem(itemID)
    local c = countCache[itemID]
    if not c then
        local carried, bank = CountItemRaw(itemID)
        c = { carried, bank }
        countCache[itemID] = c
        if not countCacheArmed then
            countCacheArmed = true
            C_Timer.After(0, ClearCountCache)
        end
    end
    return c[1], c[2]
end

-- Price per item in copper: TSM (vendor buy price, else AH min buyout, else market value),
-- falling back to Auctionator. nil when no price is known.
local TSM_PRICE = "first(VendorBuy, DBMinBuyout, DBMarket)"
local function UnitPrice(itemID)
    if TSM_API and TSM_API.GetCustomPriceValue then
        local ok, v = pcall(TSM_API.GetCustomPriceValue, TSM_PRICE, "i:" .. itemID)
        if ok and v and v > 0 then return v end
    end
    if Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
        local ok, v = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "AreYouPrepared", itemID)
        if ok and v and v > 0 then return v end
    end
end

local function Money(c)
    c = math.floor(c + 0.5)
    local g, sv, co = math.floor(c / 10000), math.floor(c % 10000 / 100), c % 100
    local G, S, C = "|cffffd700g|r", "|cffc7c7cfs|r", "|cffeda55fc|r"
    if g >= 100 then return g .. G end
    if g > 0 then return g .. G .. " " .. sv .. S end
    if sv > 0 then return sv .. S .. " " .. co .. C end
    return co .. C
end

local function ItemIDFromText(text)
    if not text then return nil end
    local id = text:match("item:(%d+)") or text:match("^%s*(%d+)%s*$")
    return id and tonumber(id)
end

-- Item ID from a link, an ID or an item name. Names work for items the client knows:
-- cached ones, anything in your bags, your lists, or on your alts (Alts Forever).
-- Case doesn't matter; a unique start of a name is enough.
local ResolveNameExtra   -- set later: extra item IDs to look through (lists)
local function ResolveItem(text)
    local id = ItemIDFromText(text)
    if id then return id end
    local name = strtrim(text or "")
    if name == "" then return nil end
    local _, link = GetItemInfo(name)
    id = ItemIDFromText(link)
    if id then return id end
    local want = name:lower()
    local pool = {}
    for _, bag in ipairs(CarriedBags()) do
        local ok, n = pcall(GetNumSlots, bag)
        for slot = 1, (ok and n or 0) do
            local sid = GetSlotItemID(bag, slot)
            if sid then pool[sid] = true end
        end
    end
    if type(AltsForever) == "table" and type(AltsForever.Items) == "function" then
        local ok, items = pcall(AltsForever.Items)
        if ok and type(items) == "table" then for sid in pairs(items) do pool[sid] = true end end
    end
    if ResolveNameExtra then for _, sid in ipairs(ResolveNameExtra()) do pool[sid] = true end end
    local prefix, count = nil, 0
    for sid in pairs(pool) do
        local n = GetItemInfo(sid)
        if n then
            n = n:lower()
            if n == want then return sid end
            if n:sub(1, #want) == want then prefix, count = sid, count + 1 end
        end
    end
    if count == 1 then return prefix end
end

local function ItemName(itemID)
    local name, _, quality = GetItemInfo(itemID)
    if name then
        local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
        if color and color.hex then return color.hex .. name .. "|r" end
        return name
    end
    if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
    return "|cff888888Item " .. itemID .. " (loading...)|r"
end

------------------------------------------------------------------------
-- Data
------------------------------------------------------------------------
local function CurrentList()
    return DB.lists[DB.current]
end

local function SortedListNames()
    local names = {}
    for name in pairs(DB.lists) do names[#names + 1] = name end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)
    return names
end

-- Several lists can be shown at once. DB.selected holds them; DB.current is the
-- primary one (new items go there; Rename/Delete act on it when it is the only one).
local function SelectedNames()
    local out = {}
    for _, name in ipairs(SortedListNames()) do
        if DB.selected[name] then out[#out + 1] = name end
    end
    return out
end

local function EnsureCurrent()
    DB.selected = DB.selected or {}
    for name in pairs(DB.selected) do
        if not DB.lists[name] then DB.selected[name] = nil end
    end
    if not (DB.current and DB.lists[DB.current]) then
        DB.current = SelectedNames()[1] or SortedListNames()[1]
    end
    if DB.current then DB.selected[DB.current] = true end
end

local function SelectOnly(name)
    DB.selected = { [name] = true }
    DB.current = name
end

-- Merged entries of all selected lists. An item in several lists counts with its
-- highest Need; editing Need writes to the list that supplies that value.
-- A list's factor (list.factor, default 1) multiplies its Need values when counting;
-- the entered values stay as they are (m.base), so factor 1 restores them.
local function CombinedItems()
    local merged, order = {}, {}
    for _, lname in ipairs(SelectedNames()) do
        local f = DB.lists[lname].factor or 1
        for _, e in ipairs(DB.lists[lname].items) do
            local m = merged[e.id]
            local need = e.need * f
            if not m then
                m = { id = e.id, need = need, base = e.need, src = e, srcList = lname, lists = { lname }, subs = {} }
                merged[e.id] = m
                order[#order + 1] = m
            else
                m.lists[#m.lists + 1] = lname
                if need > m.need then m.need, m.base, m.src, m.srcList = need, e.need, e, lname end
            end
            for _, sid in ipairs(e.subs or {}) do
                if not tContains(m.subs, sid) then m.subs[#m.subs + 1] = sid end
            end
        end
    end
    return order
end

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff0cd29dAre You Prepared?|r " .. msg)
end

-- Substitutes: an entry may hold interchangeable items in e.subs
-- (e.g. two equal foods). Their stock adds up towards the entry's Need.
local function GroupIDs(e)
    local ids = { e.id }
    for _, sid in ipairs(e.subs or {}) do
        if sid ~= e.id then ids[#ids + 1] = sid end
    end
    return ids
end
local function GroupCount(e, counter)
    counter = counter or CountItem
    local have, bank = 0, 0
    for _, id in ipairs(GroupIDs(e)) do
        local h, b = counter(id)
        have, bank = have + h, bank + b
    end
    return have, bank
end
ResolveNameExtra = function()
    local out = {}
    for _, l in pairs(DB.lists) do
        for _, e in ipairs(l.items) do
            for _, id in ipairs(GroupIDs(e)) do out[#out + 1] = id end
        end
    end
    return out
end
-- Entries with this main item in all shown lists
local function SourceEntries(mainID)
    local out = {}
    for _, lname in ipairs(SelectedNames()) do
        for _, e in ipairs(DB.lists[lname].items) do
            if e.id == mainID then out[#out + 1] = e end
        end
    end
    return out
end


------------------------------------------------------------------------
-- UI
------------------------------------------------------------------------
local frame, rows, offset = nil, {}, 0
local BuffMenuEntry   -- set by the buff bar code below
local Refresh, FocusStep, LayoutRow, LayoutColumns, CAlts, GAlts, GPrice, GCount, DisplayID
local ROW_H = 24
local MIN_W, MIN_H, MAX_W, MAX_H = 520, 230, 1000, 1100

-- Number of item rows that fit (one row height is kept free for the Total row).
local function VisibleRows()
    if not (frame and frame.listArea) then return 1 end
    return math.max(1, math.floor((frame.listArea:GetHeight() - 22 - ROW_H) / ROW_H))   -- Total + add row
end

-- EllesmereUI skinning (optional): queue skin calls until EUI hands us its skinner.
local skin, skinQueue = nil, {}
local function Skin(kind, obj, ...)
    if not obj then return end
    if skin then
        if skin[kind] then pcall(skin[kind], obj, ...) end
    else
        skinQueue[#skinQueue + 1] = { kind, obj, ... }
    end
end
-- Own flat look for players without EllesmereUI: same skin calls, built-in textures.
local WHITE = "Interface\\Buttons\\WHITE8x8"
local function FlatBorder(f, r, g, b, a, layer)
    f.aypBorder = f.aypBorder or {}
    local function edge(key, p1, p2, horiz)
        local t = f.aypBorder[key] or f:CreateTexture(nil, layer or "BORDER")
        f.aypBorder[key] = t
        t:SetColorTexture(r, g, b, a)
        t:ClearAllPoints()
        t:SetPoint(p1)
        t:SetPoint(p2)
        if horiz then t:SetHeight(1) else t:SetWidth(1) end
    end
    edge("top", "TOPLEFT", "TOPRIGHT", true)
    edge("bottom", "BOTTOMLEFT", "BOTTOMRIGHT", true)
    edge("left", "TOPLEFT", "BOTTOMLEFT")
    edge("right", "TOPRIGHT", "BOTTOMRIGHT")
end
local function HideTextures(f)
    for _, region in ipairs({ f:GetRegions() }) do
        if region.GetObjectType and region:GetObjectType() == "Texture" then region:SetAlpha(0) end
    end
end
local function FlatBG(f, r, g, b, a, layer)
    local t = f.aypBG or f:CreateTexture(nil, layer or "BACKGROUND", nil, -8)
    f.aypBG = t
    t:SetAllPoints()
    t:SetColorTexture(r, g, b, a)
    return t
end
local ACCENT = { 0.05, 0.82, 0.62 }   -- same teal as the chat prefix
local FlatSkin = {
    GetAccentColor = function() return ACCENT[1], ACCENT[2], ACCENT[3] end,
    Shell = function(f)
        HideTextures(f)
        for _, key in ipairs({ "Inset", "NineSlice", "Bg", "TitleBg" }) do
            local part = f[key]
            if type(part) == "table" and part.SetAlpha then part:SetAlpha(0) end
        end
        FlatBG(f, 0.055, 0.055, 0.065, 0.95)
        FlatBorder(f, 0, 0, 0, 1)
        local bar = f.aypTitleBar or f:CreateTexture(nil, "BACKGROUND", nil, -7)
        f.aypTitleBar = bar
        bar:SetPoint("TOPLEFT", 1, -1)
        bar:SetPoint("TOPRIGHT", -1, -1)
        bar:SetHeight(22)
        bar:SetColorTexture(1, 1, 1, 0.04)
        local line = f.aypTitleLine or f:CreateTexture(nil, "BORDER")
        f.aypTitleLine = line
        line:SetPoint("TOPLEFT", bar, "BOTTOMLEFT")
        line:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT")
        line:SetHeight(1)
        line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.6)
    end,
    Panel = function(f)
        if f.SetBackdrop then
            f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
            f:SetBackdropColor(0.06, 0.06, 0.07, 0.97)
            f:SetBackdropBorderColor(0, 0, 0, 1)
        else
            FlatBG(f, 0.06, 0.06, 0.07, 0.97)
            FlatBorder(f, 0, 0, 0, 1)
        end
    end,
    Button = function(b)
        HideTextures(b)
        for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
            local t = b[get] and b[get](b)
            if t then t:SetAlpha(0) end
        end
        for _, key in ipairs({ "Left", "Middle", "Right" }) do
            if type(b[key]) == "table" and b[key].SetAlpha then b[key]:SetAlpha(0) end
        end
        local bg = FlatBG(b, 0.13, 0.13, 0.145, 1, "BACKGROUND")
        FlatBorder(b, 1, 1, 1, 0.12)
        b:HookScript("OnEnter", function(self) if self:IsEnabled() then bg:SetColorTexture(0.19, 0.19, 0.21, 1) end end)
        b:HookScript("OnLeave", function() bg:SetColorTexture(0.13, 0.13, 0.145, 1) end)
    end,
    WhiteButtonLabel = function(b)
        if b.SetNormalFontObject then
            b:SetNormalFontObject("GameFontHighlightSmall")
            b:SetHighlightFontObject("GameFontHighlightSmall")
            b:SetDisabledFontObject("GameFontDisableSmall")
        end
    end,
    EditBox = function(e)
        for _, key in ipairs({ "Left", "Middle", "Right" }) do
            if type(e[key]) == "table" and e[key].SetAlpha then e[key]:SetAlpha(0) end
        end
        HideTextures(e)
        local holder = CreateFrame("Frame", nil, e)
        holder:SetPoint("TOPLEFT", -5, 0)
        holder:SetPoint("BOTTOMRIGHT", 0, 0)
        holder:SetFrameLevel(math.max(0, (e:GetFrameLevel() or 1) - 1))
        FlatBG(holder, 1, 1, 1, 0.04)
        FlatBorder(holder, 1, 1, 1, 0.15)
    end,
    CloseButton = function(b)
        HideTextures(b)
        for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
            local t = b[get] and b[get](b)
            if t then t:SetAlpha(0) end
        end
        local x = b.aypX or b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        b.aypX = x
        x:SetPoint("CENTER", 0, 1)
        x:SetText("\195\151")
        x:SetTextColor(0.75, 0.75, 0.75)
        b:HookScript("OnEnter", function() x:SetTextColor(1, 0.35, 0.35) end)
        b:HookScript("OnLeave", function() x:SetTextColor(0.75, 0.75, 0.75) end)
    end,
    SquareIcon = function(tex, parent)
        tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        local p = parent or tex:GetParent()
        local back = p:CreateTexture(nil, "BACKGROUND", nil, 1)
        back:SetPoint("TOPLEFT", tex, "TOPLEFT", -1, 1)
        back:SetPoint("BOTTOMRIGHT", tex, "BOTTOMRIGHT", 1, -1)
        back:SetColorTexture(0, 0, 0, 1)
    end,
}

if not (EllesmereUI and EllesmereUI.RegisterSkin) then
    skin = FlatSkin
end
if EllesmereUI and EllesmereUI.RegisterSkin then
    EllesmereUI.RegisterSkin("AreYouPrepared", function(S)
        skin = S
        for _, q in ipairs(skinQueue) do
            if S[q[1]] then pcall(S[q[1]], unpack(q, 2)) end
        end
        skinQueue = {}
        if Refresh then Refresh() end
    end)
end

local function FS(parent, template)
    local fs = parent:CreateFontString(nil, "OVERLAY", template)
    Skin("Font", fs)
    return fs
end

-- status icon: green check, yellow check (bank/alts cover it), red cross
local function SetStatusIcon(tex, state)
    tex:SetTexture(state == "missing" and "Interface\\RaidFrame\\ReadyCheck-NotReady" or "Interface\\RaidFrame\\ReadyCheck-Ready")
    local yellow = state == "covered"
    if tex.SetDesaturated then tex:SetDesaturated(yellow) end
    if yellow then tex:SetVertexColor(1, 0.82, 0.1) else tex:SetVertexColor(1, 1, 1) end
end

local function OkColor()
    do return "|cff4cd964" end   -- clear green, independent of the UI accent

    if skin and skin.GetAccentColor then
        local r, g, b = skin.GetAccentColor()
        return ("|cff%02x%02x%02x"):format(r * 255, g * 255, b * 255)
    end
    return "|cff33ff33"
end

-- Tab / Shift+Tab: cycle through the visible quantity boxes, then item box and Qty box.
function FocusStep(current, dir)
    local boxes = {}
    for i = 1, #rows do
        local r = rows[i]
        if r and r:IsShown() then boxes[#boxes + 1] = r.need end
    end
    boxes[#boxes + 1] = frame.itemBox
    boxes[#boxes + 1] = frame.qtyBox
    local idx = 1
    for i, b in ipairs(boxes) do if b == current then idx = i end end
    local nextBox = boxes[((idx - 1 + dir) % #boxes) + 1]
    nextBox:SetFocus()
    nextBox:HighlightText()
end

local function MakeButton(parent, text, w)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w or 70, 22)
    b:SetText(text)
    Skin("Button", b)
    Skin("WhiteButtonLabel", b)
    Skin("Font", b:GetFontString())
    return b
end

local function MakeEditBox(parent, w, numeric)
    local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    e:SetSize(w, 20)
    e:SetAutoFocus(false)
    if numeric then e:SetNumeric(true) end
    e:SetScript("OnEscapePressed", e.ClearFocus)
    Skin("EditBox", e)
    return e
end

-- Small self-made prompt (name input or confirmation)
local prompt
local function ShowPrompt(title, default, withInput, onOK, itemMode)
    if not prompt then
        prompt = CreateFrame("Frame", "AreYouPreparedPrompt", UIParent, "BackdropTemplate")
        prompt:SetSize(260, 110)
        prompt:SetFrameStrata("DIALOG")
        prompt:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 24,
            insets = { left = 6, right = 6, top = 6, bottom = 6 } })
        Skin("Panel", prompt)
        prompt.text = FS(prompt, "GameFontNormal")
        prompt.text:SetPoint("TOP", 0, -16)
        prompt.text:SetWidth(230)
        prompt.edit = MakeEditBox(prompt, 200)
        prompt.edit:SetPoint("TOP", 0, -42)
        prompt.ok = MakeButton(prompt, OKAY or "OK", 80)
        prompt.ok:SetPoint("BOTTOMRIGHT", prompt, "BOTTOM", -4, 14)
        prompt.cancel = MakeButton(prompt, CANCEL or "Cancel", 80)
        prompt.cancel:SetPoint("BOTTOMLEFT", prompt, "BOTTOM", 4, 14)
        prompt.cancel:SetScript("OnClick", function() prompt:Hide() end)
        local function accept()
            local val = strtrim(prompt.edit:GetText() or "")
            if prompt.withInput and val == "" then return end
            prompt:Hide()
            if prompt.onOK then prompt.onOK(val) end
        end
        prompt.ok:SetScript("OnClick", accept)
        prompt.edit:SetScript("OnEnterPressed", accept)
        prompt.edit:SetScript("OnEscapePressed", function() prompt:Hide() end)
        local function dropItem()
            if prompt.itemMode ~= true then return end
            local kind, id, link = GetCursorInfo()
            if kind == "item" and id then
                ClearCursor()
                prompt.edit:SetText(link or tostring(id))
                prompt.edit:SetFocus()
            end
        end
        prompt.edit:SetScript("OnReceiveDrag", dropItem)
        prompt.edit:HookScript("OnMouseDown", dropItem)
    end
    prompt.itemMode = itemMode
    prompt:SetPoint("CENTER", frame, "CENTER")
    prompt.text:SetText(title)
    -- room for titles over several lines (e.g. a hint in a second line)
    local th = prompt.text:GetStringHeight() or 14
    if type(th) ~= "number" or th < 14 then th = 14 end
    prompt.edit:ClearAllPoints()
    prompt.edit:SetPoint("TOP", prompt.text, "BOTTOM", 0, -10)
    prompt:SetHeight(math.max(110, 96 + th - 14))
    prompt.withInput, prompt.onOK = withInput, onOK
    prompt.edit:SetShown(withInput)
    prompt.edit:SetText(default or "")
    prompt:Show()
    if withInput then prompt.edit:SetFocus(); prompt.edit:HighlightText() end
end

local function AddItem(itemID, need)
    local list = CurrentList()
    if not list then Print("Create a list first."); return end
    if not itemID then Print("Item not found. Shift-click or drop it, or type its ID (names work for items in your bags, lists or on your alts)."); return end
    need = math.max(0, tonumber(need) or 1)
    for _, entry in ipairs(list.items) do
        if entry.id == itemID or tContains(entry.subs or {}, itemID) then entry.need = need; Refresh(); return end
    end
    list.items[#list.items + 1] = { id = itemID, need = need }
    Refresh()
end

local function AddFromCursor()
    local kind, id = GetCursorInfo()
    if kind == "item" and id then
        ClearCursor()
        AddItem(tonumber(id), frame.qtyBox:GetNumber() > 0 and frame.qtyBox:GetNumber() or 1)
        return true
    end
end

-- TSM multi-search: after TSM has searched the first item, its filter box shows
-- "<name>/exact". Find that box and replace the text with "A/exact;B/exact".
local function FindTSMFilterBox(firstName)
    if not (firstName and EnumerateFrames) then return end
    local want = firstName:lower()
    local f = EnumerateFrames()
    while f do
        if f.GetObjectType and f:GetObjectType() == "EditBox" and f:IsVisible()
            and not f.isNeedBox and f ~= (frame and frame.itemBox) and f ~= (frame and frame.qtyBox)
            and not ((f:GetName() or ""):match("^ChatFrame")) then
            local text = (f:GetText() or ""):lower()
            if text:sub(1, #want) == want then return f end
        end
        f = EnumerateFrames(f)
    end
end

local function TSMMultiSearch(ids, tries)
    local names = {}
    for _, id in ipairs(ids) do
        local n = GetItemInfo(id)
        if n then names[#names + 1] = n .. "/exact" end
    end
    if #names < 2 then return end
    local box = FindTSMFilterBox(GetItemInfo(ids[1]))
    if not box then
        if (tries or 0) < 5 then C_Timer.After(0.15, function() TSMMultiSearch(ids, (tries or 0) + 1) end)
        elseif DB.debug then Print("TSM filter box not found, searched only the first item.") end
        return
    end
    local filter = table.concat(names, ";")
    box:SetText(filter)
    local onChanged, onEnter = box:GetScript("OnTextChanged"), box:GetScript("OnEnterPressed")
    if onChanged then onChanged(box, true) end
    if onEnter then onEnter(box) end
    if DB.debug then Print("TSM multi-search: " .. filter) end
end

-- Search the open Auction House: TSM's AH window if it is up (TSM searches any
-- item link handed to it, then all alternatives at once), else the Blizzard AH
-- (one name at a time: repeated clicks step through the alternatives).
local function SearchAuctionHouse(ids, step)
    if type(ids) ~= "table" then ids = { ids } end
    local itemID = ids[1]
    local name, link = GetItemInfo(itemID)
    if not name then return false end
    if TSM_API and TSM_API.IsUIVisible then
        local ok, visible = pcall(TSM_API.IsUIVisible, "AUCTION")
        if ok and visible and link then
            -- TSM wraps HandleModifiedItemClick and searches any item handed to it.
            -- (ChatEdit_InsertLink would be swallowed by an open/always-active chat box.)
            local handled = HandleModifiedItemClick and HandleModifiedItemClick(link)
            if DB.debug then Print("AH search via TSM: " .. tostring(handled)) end
            if not handled then
                handled = ChatEdit_InsertLink(link)
                if DB.debug then Print("fallback ChatEdit_InsertLink: " .. tostring(handled)) end
            end
            if #ids > 1 then C_Timer.After(0.1, function() TSMMultiSearch(ids) end) end
            return true
        end
    end
    -- Blizzard AH: one name per search
    itemID = ids[((step or 1) - 1) % #ids + 1]
    name = GetItemInfo(itemID) or name
    if AuctionFrame and AuctionFrame:IsShown() and BrowseName then      -- classic AH
        if AuctionFrameTab1 and PanelTemplates_GetSelectedTab and PanelTemplates_GetSelectedTab(AuctionFrame) ~= 1 then
            AuctionFrameTab1:Click()
        end
        BrowseName:SetText(name)
        if AuctionFrameBrowse_Search then AuctionFrameBrowse_Search() end
        return true
    end
    local ahf = AuctionHouseFrame                                       -- modern AH
    if ahf and ahf:IsShown() and ahf.SearchBar and ahf.SearchBar.SearchBox then
        ahf.SearchBar.SearchBox:SetText(name)
        if ahf.SearchBar.StartSearch then ahf.SearchBar:StartSearch() end
        return true
    end
    return false
end

local function AuctionHouseOpen()
    if TSM_API and TSM_API.IsUIVisible then
        local ok, v = pcall(TSM_API.IsUIVisible, "AUCTION")
        if ok and v then return true end
    end
    return (AuctionFrame and AuctionFrame:IsShown()) or (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or false
end

-- Add / remove a substitute on every shown list that holds the entry
local function AddSub(entry, subID)
    if not subID then Print("Item not found. Shift-click or drop it, or type its ID (names work for items in your bags, lists or on your alts)."); return end
    if subID == entry.id or tContains(entry.subs or {}, subID) then Print("That item is already in this row."); return end
    for _, lname in ipairs(SelectedNames()) do
        local items = DB.lists[lname].items
        local target
        for _, e in ipairs(items) do if e.id == entry.id then target = e end end
        if target then
            target.subs = target.subs or {}
            target.subs[#target.subs + 1] = subID
            -- the substitute had its own row in this list: fold it in
            for i = #items, 1, -1 do
                if items[i].id == subID then
                    target.need = math.max(target.need, items[i].need)
                    for _, s2 in ipairs(items[i].subs or {}) do
                        if s2 ~= target.id and not tContains(target.subs, s2) then target.subs[#target.subs + 1] = s2 end
                    end
                    table.remove(items, i)
                end
            end
        end
    end
    Print(ItemName(subID) .. " now counts together with " .. ItemName(entry.id) .. ".")
    Refresh()
end

local function RemoveSub(entry, subID)
    for _, e in ipairs(SourceEntries(entry.id)) do
        for i = #(e.subs or {}), 1, -1 do
            if e.subs[i] == subID then table.remove(e.subs, i) end
        end
        if e.subs and #e.subs == 0 then e.subs = nil end
    end
    Refresh()
end

-- Main item of the row becomes the chosen substitute (only changes which name leads)
local function MakeMain(entry, subID)
    for _, e in ipairs(SourceEntries(entry.id)) do
        local subs = e.subs or {}
        for i = #subs, 1, -1 do if subs[i] == subID then table.remove(subs, i) end end
        table.insert(subs, 1, e.id)
        e.id, e.subs = subID, subs
    end
    Refresh()
end

local function PromptSub(entry)
    ShowPrompt("Alternative for " .. (GetItemInfo(entry.id) or ("item " .. entry.id)) ..
        "\n|cff888888drop, shift-click, name or ID|r", "", true, function(text)
        AddSub(entry, ResolveItem(text))
    end, true)
end

-- Small self-made context menu
local ctx
local function ShowContextMenu(anchor, entries)
    if not ctx then
        ctx = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
        ctx:SetFrameStrata("FULLSCREEN_DIALOG")
        ctx:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        ctx:SetBackdropColor(0.06, 0.06, 0.07, 0.97)
        ctx:SetBackdropBorderColor(0, 0, 0, 1)
        ctx:EnableMouse(true)
        Skin("Panel", ctx)
        ctx.buttons = {}
        ctx:SetScript("OnUpdate", function(self)
            if (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")) and not self:IsMouseOver() then
                if not self.justOpened then self:Hide() end
            else
                self.justOpened = nil
            end
        end)
    end
    local width = 160
    for i, def in ipairs(entries) do
        local b = ctx.buttons[i]
        if not b then
            b = CreateFrame("Button", nil, ctx)
            b:SetHeight(20)
            b:SetPoint("TOPLEFT", 1, -1 - (i - 1) * 20)
            b:SetPoint("TOPRIGHT", -1, -1 - (i - 1) * 20)
            b:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
            b:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
            b.label = FS(b, "GameFontHighlightSmall")
            b.label:SetPoint("LEFT", 8, 0)
            b.label:SetJustifyH("LEFT")
            b:SetScript("OnClick", function(self) ctx:Hide(); if self.func then self.func() end end)
            ctx.buttons[i] = b
        end
        b.label:SetText(def[1])
        b.func = def[2]
        b:SetEnabled(def[2] ~= nil)
        width = math.max(width, b.label:GetStringWidth() + 20)
        b:Show()
    end
    for i = #entries + 1, #ctx.buttons do ctx.buttons[i]:Hide() end
    ctx:SetSize(width, #entries * 20 + 2)
    ctx:ClearAllPoints()
    if not anchor then
        local x, y = GetCursorPosition()
        local sc = UIParent:GetEffectiveScale()
        ctx.x, ctx.y = x / sc, y / sc
    end
    ctx:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", ctx.x, ctx.y)
    ctx.justOpened = true
    ctx:Show()
end

local RowMenu
-- the entry object is rebuilt on refresh; find it again for a reopened menu
local function ReopenRowMenu(mainID)
    for _, e in ipairs(CombinedItems()) do
        if e.id == mainID then RowMenu(e, true); return end
    end
end

function RowMenu(entry, keepPos)
    local m = { { "|cffffd100" .. ItemName(entry.id) .. "|r" }, { "Add alternative...", function() PromptSub(entry) end } }
    for _, sid in ipairs(entry.subs or {}) do
        m[#m + 1] = { "Remove " .. ItemName(sid), function() RemoveSub(entry, sid); ReopenRowMenu(entry.id) end }
    end
    for _, sid in ipairs(entry.subs or {}) do
        m[#m + 1] = { "Show first: " .. ItemName(sid), function() MakeMain(entry, sid) end }
    end
    local bm = BuffMenuEntry and BuffMenuEntry(entry)
    if bm then m[#m + 1] = bm end
    ShowContextMenu(keepPos or nil, m)
end

-- Equipment sets (Blizzard Equipment Manager): add all pieces of a set to the current list
local function AddEquipmentSetItems(setID, setName)
    local list = CurrentList()
    if not list then Print("Create a list first."); return end
    local ids = C_EquipmentSet.GetItemIDs(setID) or {}
    local want, order = {}, {}
    for _, id in pairs(ids) do
        if type(id) == "number" and id > 0 then
            if not want[id] then order[#order + 1] = id end
            want[id] = (want[id] or 0) + 1   -- two identical rings or trinkets need 2
        end
    end
    local added, already = 0, 0
    if #list.items == 0 and not list.group then list.group = "Gear" end   -- a list made from a set is gear
    for _, id in ipairs(order) do
        local found
        for _, e in ipairs(list.items) do
            if e.id == id or tContains(e.subs or {}, id) then found = e; break end
        end
        if found then
            already = already + 1
            if found.need < want[id] then found.need = want[id] end
        else
            list.items[#list.items + 1] = { id = id, need = want[id] }
            added = added + 1
        end
    end
    Print(("Added %d item(s) from set '%s' to %s%s."):format(added, setName or "?", DB.current,
        already > 0 and (" (%d already listed)"):format(already) or ""))
    Refresh()
end
local function ChooseEquipmentSet()
    if not (C_EquipmentSet and C_EquipmentSet.GetEquipmentSetIDs) then
        Print("This client has no equipment manager.")
        return
    end
    local setIDs = C_EquipmentSet.GetEquipmentSetIDs() or {}
    if #setIDs == 0 then Print("You have no equipment sets. Create one in the character window first."); return end
    local m = { { "|cffffd100Add equipment set to " .. tostring(DB.current) .. "|r" } }
    for _, setID in ipairs(setIDs) do
        local name, icon = C_EquipmentSet.GetEquipmentSetInfo(setID)
        if name then
            local label = icon and ("|T" .. icon .. ":14|t " .. name) or name
            m[#m + 1] = { label, function() AddEquipmentSetItems(setID, name) end }
        end
    end
    ShowContextMenu(nil, m)
end

local function CreateRow(i)
    -- Child of the list area so rows always sit above it and receive clicks
    -- (as siblings, the mouse-enabled list area could swallow row clicks).
    local r = CreateFrame("Button", nil, frame.listArea)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", frame.listArea, "TOPLEFT", 0, -(i - 1) * ROW_H)
    r:SetPoint("TOPRIGHT", frame.listArea, "TOPRIGHT", -14, -(i - 1) * ROW_H)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0)

    r.status = r:CreateTexture(nil, "ARTWORK")
    r.status:SetSize(16, 16)

    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(20, 20)
    Skin("SquareIcon", r.icon, r)
    -- "+N" badge: the row also counts N substitute items
    r.subBadge = r:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    r.subBadge:SetPoint("BOTTOMRIGHT", r.icon, "BOTTOMRIGHT", 3, -2)
    r.subBadge:SetTextColor(0.6, 0.85, 1)

    r.name = FS(r, "GameFontHighlightSmall")
    -- Columns are anchored from the right edge (widths adjustable), the Item column fills the rest.
    r.del = CreateFrame("Button", nil, r, "UIPanelCloseButton")
    r.del:SetSize(22, 22)

    -- Quiet cell-style input: row font, right-aligned, faint border
    r.need = CreateFrame("EditBox", nil, r, "BackdropTemplate")
    r.need:SetAutoFocus(false)
    r.need:SetNumeric(true)
    r.need:SetFontObject("GameFontHighlightSmall")
    r.need:SetJustifyH("RIGHT")
    r.need:SetTextInsets(4, 5, 0, 0)
    r.need:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    r.need:SetBackdropColor(1, 1, 1, 0.03)
    r.need:SetBackdropBorderColor(1, 1, 1, 0.12)
    r.need:SetScript("OnEscapePressed", r.need.ClearFocus)
    Skin("Font", r.need)
    -- with a list factor above 1: the multiplied amount, small and grey inside the cell
    r.needEff = FS(r.need, "GameFontDisableSmall")
    r.needEff:SetPoint("LEFT", 4, 0)
    r.price = FS(r, "GameFontHighlightSmall")
    r.price:SetJustifyH("RIGHT")
    r.bank = FS(r, "GameFontHighlightSmall")
    r.bank:SetTextColor(0.78, 0.78, 0.78)
    r.bank:SetJustifyH("RIGHT")
    r.alts = FS(r, "GameFontHighlightSmall")
    r.alts:SetTextColor(0.6, 0.75, 1)
    r.alts:SetJustifyH("RIGHT")
    r.alts:SetWordWrap(false)
    r.count = FS(r, "GameFontHighlightSmall")
    r.count:SetJustifyH("RIGHT")
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    for _, fs in ipairs({ r.price, r.bank, r.count }) do fs:SetWordWrap(false) end
    LayoutRow(r)

    r.need:SetMaxLetters(4)
    r.need.isNeedBox = true
    -- Saves while typing: no Enter needed.
    r.need:SetScript("OnTextChanged", function(self, userInput)
        if not userInput then return end
        -- 0 is allowed: the item stays on the list but never counts as missing
        local txt = strtrim(self:GetText() or "")
        local n = txt:match("^%d+$") and tonumber(txt)
        if r.entry and n and n ~= (r.entry.base or r.entry.need) then
            r.entry.base = n
            if r.entry.src then r.entry.src.need = n end
            Refresh()
        end
    end)
    r.need:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    r.need:SetScript("OnEditFocusLost", function(self)
        self:SetBackdropBorderColor(1, 1, 1, 0.12)
        if r.entry then self:SetText(r.entry.base or r.entry.need) end
        Refresh()
    end)
    r.need:SetScript("OnEditFocusGained", function(self)
        self:SetBackdropBorderColor(1, 1, 1, 0.45)
        self:HighlightText()
    end)
    r.need:SetScript("OnTabPressed", function(self) FocusStep(self, IsShiftKeyDown() and -1 or 1) end)

    Skin("CloseButton", r.del)
    -- Delete X only shows while the mouse is over the row
    r.del:SetAlpha(0)
    -- Leave events between the row and its children are unreliable, so while the X
    -- is visible a tiny watcher hides it as soon as the cursor is off the row.
    local watcher = CreateFrame("Frame", nil, r)
    watcher:Hide()
    watcher:SetScript("OnUpdate", function(self)
        if not r:IsVisible() or not r:IsMouseOver() then
            r.del:SetAlpha(0)
            self:Hide()
        end
    end)
    local function hoverOn() r.del:SetAlpha(1); watcher:Show() end
    local function hoverOff() end
    r.del:HookScript("OnEnter", hoverOn)
    r.del:HookScript("OnLeave", hoverOff)
    r.need:HookScript("OnEnter", hoverOn)
    r.need:HookScript("OnLeave", hoverOff)
    r.del:SetScript("OnClick", function()
        if not r.entry then return end
        for _, lname in ipairs(SelectedNames()) do
            local items = DB.lists[lname].items
            for i = #items, 1, -1 do
                if items[i].id == r.entry.id then table.remove(items, i) end
            end
        end
        Refresh()
    end)

    r:SetScript("OnEnter", function(self)
        hoverOn()
        if not self.entry then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(DisplayID(self.entry))
        local subs = self.entry.subs or {}
        if #subs > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Counts together:", 0.6, 0.85, 1)
            for _, id in ipairs(GroupIDs(self.entry)) do
                local h, b = CountItem(id)
                GameTooltip:AddDoubleLine(ItemName(id), h .. (b > 0 and ("  |cff888888(+" .. b .. " bank)|r") or ""), 1, 1, 1, 1, 1, 1)
            end
        end
        if AuctionHouseOpen() then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Click: search the Auction House", 0.3, 0.85, 0.39)
        end
        local altCount, altList = GAlts(self.entry)
        if altCount > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("On other characters:", 0.6, 0.75, 1)
            for _, c in ipairs(altList) do
                local where = {}
                if (c.bags or 0) > 0 then where[#where + 1] = c.bags .. " bags" end
                if (c.bank or 0) > 0 then where[#where + 1] = c.bank .. " bank" end
                if (c.mail or 0) > 0 then where[#where + 1] = c.mail .. " mail" end
                if (c.equip or 0) > 0 then where[#where + 1] = c.equip .. " worn" end
                GameTooltip:AddDoubleLine(c.name, c.count .. "  |cff888888(" .. table.concat(where, ", ") .. ")|r", 1, 1, 1, 1, 1, 1)
            end
        end
        if self.entry.lists and #SelectedNames() > 1 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("In list: " .. table.concat(self.entry.lists, ", "), 0.6, 0.8, 1)
            if #self.entry.lists > 1 then
                GameTooltip:AddLine("Need taken from: " .. self.entry.srcList, 0.6, 0.8, 1)
            end
        end
        GameTooltip:AddLine("Right-click: alternatives (e.g. other food)", 0.5, 0.5, 0.5)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip_Hide(); hoverOff() end)
    r:RegisterForDrag("LeftButton")
    r:SetScript("OnReceiveDrag", AddFromCursor)
    r:SetScript("OnClick", function(self, button)
        if DB.debug then Print("Row click: " .. tostring(self.entry and self.entry.id) .. " " .. tostring(button)) end
        if button == "RightButton" then
            if not self.entry then return end
            local kind, id = GetCursorInfo()
            if kind == "item" and id then ClearCursor(); AddSub(self.entry, tonumber(id)); return end
            RowMenu(self.entry)
            return
        end
        if AddFromCursor() then return end
        if self.entry and IsModifiedClick("CHATLINK") then
            local _, link = GetItemInfo(DisplayID(self.entry))
            if link then ChatEdit_InsertLink(link) end
        elseif self.entry and AuctionHouseOpen() then
            -- all alternatives, cheapest first
            local ids = GroupIDs(self.entry)
            local _, cheapest = GPrice(self.entry)
            if cheapest then
                for i, id in ipairs(ids) do if id == cheapest then table.remove(ids, i); table.insert(ids, 1, id); break end end
            end
            self.ahStep = (self.ahEntry == self.entry.id) and (self.ahStep or 0) + 1 or 1
            self.ahEntry = self.entry.id
            local ok, res = pcall(SearchAuctionHouse, ids, self.ahStep)
            if DB.debug then Print("AH search: ok=" .. tostring(ok) .. " result=" .. tostring(res)) end
        elseif self.entry and DB.debug then
            Print("Row click: no Auction House detected (TSM visible=" ..
                tostring(TSM_API and TSM_API.IsUIVisible and select(2, pcall(TSM_API.IsUIVisible, "AUCTION"))) ..
                ", AuctionFrame=" .. tostring(AuctionFrame and AuctionFrame:IsShown()) ..
                ", AuctionHouseFrame=" .. tostring(AuctionHouseFrame and AuctionHouseFrame:IsShown()) .. ")")
        end
    end)
    rows[i] = r
    return r
end

------------------------------------------------------------------------
-- Adjustable columns (spreadsheet style: the divider on a column's right edge
-- resizes that column; double-click it to fit the column to its content)
------------------------------------------------------------------------
local DEFAULT_ORDER = { "status", "name", "have", "need", "bank", "alts", "cost" }   -- left to right

-- Alts column needs the Alts Forever addon (its public API)
local function AltsAvailable()
    return type(AltsForever) == "table" and type(AltsForever.Count) == "function"
end

-- Column order is user-adjustable (drag headers). Unknown keys are dropped, missing
-- ones added after their default neighbour; "alts" only when Alts Forever is loaded.
local function Cols()
    local known, order, seen = {}, {}, {}
    for _, k in ipairs(DEFAULT_ORDER) do known[k] = true end
    for _, k in ipairs(type(DB.colOrder) == "table" and DB.colOrder or {}) do
        if known[k] and not seen[k] then order[#order + 1] = k; seen[k] = true end
    end
    for i, k in ipairs(DEFAULT_ORDER) do
        if not seen[k] then
            local prev = DEFAULT_ORDER[i - 1]
            local pos = prev and tIndexOf(order, prev)
            table.insert(order, pos and pos + 1 or #order + 1, k)
            seen[k] = true
        end
    end
    if not AltsAvailable() then
        for i = #order, 1, -1 do if order[i] == "alts" then table.remove(order, i) end end
    end
    return order
end
local DEFAULT_W = { status = 28, name = 200, have = 40, bank = 40, alts = 36, cost = 64, need = 34 }
local ROW_FIELD = { name = "name", need = "need", cost = "price", bank = "bank", have = "count", alts = "alts" }
local GAP, MIN_COL, MAX_COL, ICON_W = 8, 16, 500, 25   -- the Item column holds icon + name

local function ColW(key)
    return (DB.colW and DB.colW[key]) or DEFAULT_W[key]
end

-- Left edge of each column, and where the delete button goes.
local function ColOffsets()
    local off, x = {}, 0
    for _, key in ipairs(Cols()) do
        off[key] = x
        x = x + ColW(key) + GAP
    end
    return off, x - GAP + 4
end

function LayoutRow(r)
    local off, delX = ColOffsets()
    for _, key in ipairs(Cols()) do
        local el = r[ROW_FIELD[key]]
        if el then
            el:ClearAllPoints()
            if key == "name" then
                el:SetPoint("LEFT", r, "LEFT", off.name + ICON_W, 0)
                el:SetWidth(math.max(1, ColW("name") - ICON_W))
            else
                el:SetPoint("LEFT", r, "LEFT", off[key], 0)
                el:SetWidth(ColW(key))
            end
            if key == "need" then el:SetHeight(18) end
        end
    end
    r.status:ClearAllPoints()
    r.status:SetPoint("CENTER", r, "LEFT", off.status + ColW("status") / 2, 0)
    r.icon:ClearAllPoints()
    r.icon:SetPoint("LEFT", r, "LEFT", off.name, 0)
    r.del:ClearAllPoints()
    r.del:SetPoint("LEFT", r, "LEFT", delX, 0)
end

local function PinTopLeft()
    local l, t = frame:GetLeft(), frame:GetTop()
    if l and t then
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
    end
end

-- Window height never exceeds what the list needs (no empty space under Total).
local TOP_SPACE, BOTTOM_SPACE = 76, 72
local function ContentHeight(n)
    return TOP_SPACE + math.max(3, n) * ROW_H + 24 + BOTTOM_SPACE
end

-- width taken by the list sidebar inside the window (0 when it is closed)
local function SideInset()
    if frame and frame.menu and frame.menu:IsShown() then return (DB.sideWidth or 180) + 1 end
    return 0
end

local function ApplyBounds()
    local _, delX = ColOffsets()
    local inset = SideInset()
    local minW = math.max(MIN_W, delX + 22 + 24 + 4 + 14) + inset   -- delete button + scrollbar + margins
    local maxH = frame.maxH or MAX_H
    frame.autoSizing = true
    if frame.SetResizeBounds then
        frame:SetResizeBounds(minW, MIN_H, MAX_W + inset, maxH)
    elseif frame.SetMinResize then
        frame:SetMinResize(minW, MIN_H); frame:SetMaxResize(MAX_W + inset, maxH)
    end
    if frame:GetWidth() < minW then frame:SetWidth(minW) end
    frame.autoSizing = false
end

local function FitHeight(n)
    local screenMax = (UIParent:GetHeight() or MAX_H) - 80
    frame.maxH = math.max(MIN_H, math.min(ContentHeight(n), MAX_H, screenMax))
    ApplyBounds()
    local want = math.max(MIN_H, math.min(DB.height or MAX_H, frame.maxH))
    if math.abs(frame:GetHeight() - want) > 0.5 then
        PinTopLeft()
        frame.autoSizing = true
        frame:SetHeight(want)
        frame.autoSizing = false
    end
end

function LayoutColumns()
    local off = ColOffsets()
    for _, h in ipairs(frame.headers) do
        h:ClearAllPoints()
        h:SetPoint("BOTTOMLEFT", frame.listArea, "TOPLEFT", off[h.key], 1)
        h:SetWidth(ColW(h.key))
    end
    frame.sumStatus:ClearAllPoints()
    frame.sumStatus:SetPoint("CENTER", frame.sumRow, "LEFT", off.status + ColW("status") / 2, -2)
    frame.sumLabel:ClearAllPoints()
    frame.sumLabel:SetPoint("LEFT", frame.sumRow, "LEFT", off.name + ICON_W, -2)
    frame.total:ClearAllPoints()
    frame.total:SetPoint("RIGHT", frame.sumRow, "LEFT", off.cost + ColW("cost"), -2)
    if frame.factorBox then
        frame.factorBox:ClearAllPoints()
        frame.factorBox:SetPoint("LEFT", frame.sumRow, "LEFT", off.need, -2)
        frame.factorBox:SetWidth(ColW("need"))
        frame.factorBox:SetHeight(18)
    end
    for _, r in ipairs(rows) do LayoutRow(r) end
    if frame.LayoutAddRow then frame.LayoutAddRow() end
    ApplyBounds()
end

local function SetColW(key, w)
    DB.colW = DB.colW or {}
    DB.colW[key] = math.floor(math.max(MIN_COL, math.min(w, MAX_COL)) + 0.5)
    LayoutColumns()
end

------------------------------------------------------------------------
-- Per-refresh cache of counts and prices; a layout-only refresh (window resize) reuses it.
local cache = {}
local function CCount(id)
    local c = cache[id]
    if not c then c = { CountItem(id) }; cache[id] = c end
    return c[1], c[2]
end
-- Other characters' stock via Alts Forever: total on alts + per-character list
local function AltStock(id)
    if not AltsAvailable() then return 0, {} end
    local ok, total, chars = pcall(AltsForever.Count, id)
    if not ok or not total then return 0, {} end
    local alts, list = 0, {}
    for _, c in ipairs(chars or {}) do
        if not c.you then alts = alts + (c.count or 0); list[#list + 1] = c end
    end
    return alts, list
end
function CAlts(id)
    local k = "a" .. id
    local c = cache[k]
    if not c then c = { AltStock(id) }; cache[k] = c end
    return c[1], c[2]
end

local function CPrice(id)
    local k = "p" .. id
    local v = cache[k]
    if v == nil then v = UnitPrice(id) or false; cache[k] = v end
    return v or nil
end

function GCount(e) return GroupCount(e, CCount) end
-- Cheapest priced item of the entry's group: price, itemID
function GPrice(e)
    local best, bestID
    for _, id in ipairs(GroupIDs(e)) do
        local p = CPrice(id)
        if p and (not best or p < best) then best, bestID = p, id end
    end
    return best, bestID
end
-- The item shown for the row: the one you carry most of
function DisplayID(e)
    if not e.subs or #e.subs == 0 then return e.id end
    local best, bestID = -1, e.id
    for _, id in ipairs(GroupIDs(e)) do
        local h = CCount(id)
        if h > best then best, bestID = h, id end
    end
    return bestID
end
-- Alt characters' stock over the whole group, merged per character
function GAlts(e)
    if not e.subs or #e.subs == 0 then return CAlts(e.id) end
    local total, byName, list = 0, {}, {}
    for _, id in ipairs(GroupIDs(e)) do
        local n, chars = CAlts(id)
        total = total + n
        for _, c in ipairs(chars) do
            local m = byName[c.name]
            if not m then
                m = { name = c.name, count = 0, bags = 0, bank = 0, mail = 0, equip = 0 }
                byName[c.name] = m
                list[#list + 1] = m
            end
            for _, f in ipairs({ "count", "bags", "bank", "mail", "equip" }) do m[f] = m[f] + (c[f] or 0) end
        end
    end
    return total, list
end

-- Smallest width that shows every value of the column (all items of the list) and its header.
local function AutoFitColumn(key)
    local list = CurrentList()
    local m = frame.measure
    local sample = rows[1] and rows[1][ROW_FIELD[key]]
    local function setFont(obj, fallback)
        local font, size, flags
        if obj then font, size, flags = obj:GetFont() end
        if font and size then m:SetFont(font, size, flags or "") else m:SetFontObject(fallback) end
    end
    local fallback = ({ status = "GameFontDisableSmall", name = "GameFontHighlightSmall", need = "ChatFontNormal", cost = "GameFontHighlightSmall", bank = "GameFontDisableSmall", alts = "GameFontHighlightSmall", have = "GameFontHighlight" })[key]
    setFont(sample, fallback)
    local best = 0
    local function fit(text)
        m:SetText(text)
        best = math.max(best, m:GetStringWidth())
    end
    local total = 0
    for _, e in ipairs(CombinedItems()) do
        local have, bank = GCount(e)
        if key == "name" then fit(ItemName(DisplayID(e)))
        elseif key == "have" then fit(tostring(have))
        elseif key == "bank" then if bank > 0 then fit(tostring(bank)) end
        elseif key == "alts" then local a = GAlts(e); if a > 0 then fit(tostring(a)) end
        elseif key == "need" then fit(tostring(e.need))
        elseif key == "cost" then
            local buy = math.max(0, e.need - have - bank)
            if buy > 0 then
                local price = (GPrice(e))
                if price then fit(Money(price * buy)); total = total + price * buy else fit("?") end
            end
        end
    end
    if key == "cost" and total > 0 then
        local tf, ts, tfl = frame.total:GetFont()
        if tf and ts then m:SetFont(tf, ts, tfl or "") end
        fit(Money(total) .. " + ?")
    end
    if key == "need" then best = best + 10 end    -- edit box text insets
    if key == "name" then best = best + ICON_W end
    if key == "status" then best = math.max(best, 18) end
    -- header label (+ room for the sort arrow)
    for _, h in ipairs(frame.headers) do
        if h.key == key then
            setFont(h.label, "GameFontDisableSmall")
            m:SetText(h.text)
            best = math.max(best, m:GetStringWidth() + 14)
        end
    end
    SetColW(key, math.ceil(best) + 2)
end

function Refresh(layoutOnly)
    if not frame or not frame.ready or not frame:IsShown() then return end
    if not layoutOnly then wipe(cache) end
    EnsureCurrent()
    local list = CurrentList()
    local sel = SelectedNames()
    local shown = {}
    for i, n in ipairs(sel) do
        local f = DB.lists[n] and DB.lists[n].factor
        shown[i] = (f and f ~= 1) and (n .. " |cffffd100×" .. f .. "|r") or n
    end
    frame.dd:SetText(#sel > 0 and table.concat(shown, " + ") or "|cff888888(no list - create one here)|r")
    if frame.menu:IsShown() then frame.BuildMenu() end

    local items = CombinedItems()

    -- Sorted view for display (the saved list keeps its own order).
    local view = {}
    for i, e in ipairs(items) do view[i] = e end
    local key, asc = DB.sortKey, DB.sortAsc ~= false
    local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
    local editingRow = focus and focus.isNeedBox
    local reused = false
    if editingRow and frame.lastView then
        view = frame.lastView      -- keep rows stable while typing a quantity
        reused = true
    elseif key then
        local cache = {}
        local function val(e)
            local v = cache[e]
            if v ~= nil then return v end
            local have, bank = GCount(e)
            if key == "name" then v = (GetItemInfo(DisplayID(e)) or ""):lower()
            elseif key == "status" then v = have >= e.need and 1 or 0
            elseif key == "have" then v = have
            elseif key == "bank" then v = bank
            elseif key == "alts" then v = (GAlts(e))
            elseif key == "need" then v = e.need
            elseif key == "cost" then
                local buy = math.max(0, e.need - have - bank)
                v = buy > 0 and ((GPrice(e)) or math.huge) * buy or 0
            end
            cache[e] = v
            return v
        end
        table.sort(view, function(a, b)
            local va, vb = val(a), val(b)
            if va == vb then return a.id < b.id end
            if asc then return va < vb else return va > vb end
        end)
    end
    -- "Missing only": hide items whose need is already met
    if DB.hideReady and not reused then
        local filtered = {}
        for _, e in ipairs(view) do
            if GCount(e) < e.need then filtered[#filtered + 1] = e end
        end
        view = filtered
    end
    frame.lastView = view
    for _, h in ipairs(frame.headers) do
        local arrow = (h.key == key) and (asc and " |TInterface\\Buttons\\Arrow-Up-Up:10|t" or " |TInterface\\Buttons\\Arrow-Down-Up:10|t") or ""
        h.label:SetText(h.text .. arrow)
    end
    local ROWS = VisibleRows()
    frame.lastRows = ROWS
    local maxOffset = math.max(0, #view - ROWS)
    if offset > maxOffset then offset = maxOffset end

    local missing, total, unknown, uncovered = 0, 0, false, 0
    for _, entry in ipairs(items) do
        local have, bank = GCount(entry)
        if have < entry.need then
            missing = missing + 1
            if have + bank + GAlts(entry) < entry.need then uncovered = uncovered + 1 end
        end
        local buy = math.max(0, entry.need - have - bank)
        if buy > 0 then
            local price = (GPrice(entry))
            if price then total = total + price * buy else unknown = true end
        end
    end
    if frame.profit then
        local l = #SelectedNames() == 1 and DB.current and DB.lists[DB.current]
        local d
        if l and l.product then
            local f = l.factor or 1
            d = { product = l.product, count = (l.yield or 1) * f, cost = 0 }
            for _, e in ipairs(l.items) do
                local best
                for _, id in ipairs(GroupIDs(e)) do
                    local p = UnitPrice(id)
                    if p and (not best or p < best) then best = p end
                end
                if best then d.cost = d.cost + best * e.need * f elseif e.need > 0 then d.unknown = true end
            end
            local sp
            if TSM_API and TSM_API.GetCustomPriceValue then
                local ok, v = pcall(TSM_API.GetCustomPriceValue, "first(DBMinBuyout, DBMarket)", "i:" .. l.product)
                if ok and v and v > 0 then sp = v end
            end
            if not sp and Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
                local ok, v = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "AreYouPrepared", l.product)
                if ok and v and v > 0 then sp = v end
            end
            if sp then
                d.sell = sp * d.count
                d.cut = d.sell * 0.05
                if not d.unknown then d.profit = d.sell - d.cut - d.cost end
            end
        end
        frame.profit.data = d
        if d then
            local txt = d.profit and ((d.profit >= 0 and "|cff33dd55+" or "|cffff4d4d-") .. Money(math.abs(d.profit)) .. "|r") or "|cff888888?|r"
            frame.profit.text:SetText("|cff888888Profit|r " .. txt)
            frame.profit:SetWidth(frame.profit.text:GetStringWidth() + 2)
            frame.profit:Show()
        else
            frame.profit:Hide()
        end
    end
    if frame.factorBox then
        local one = #SelectedNames() == 1 and DB.current and DB.lists[DB.current]
        frame.factorBox:SetShown(one and true or false)
        if one and not frame.factorBox:HasFocus() then frame.factorBox:SetText(tostring(one.factor or 1)) end
    end
    if total > 0 or unknown then
        frame.total:SetText((total > 0 and Money(total) or "") ..
            (unknown and ((total > 0 and " + " or "") .. "|cff888888?|r") or ""))
    else
        frame.total:SetText(#items > 0 and Money(0) or "")
    end

    if list and #items == 0 then
        frame.status:SetText("|cff888888List is empty. Add items below.|r")
    else
        frame.status:SetText("")
    end
    -- "Missing only" with nothing missing: calm centered message instead of an empty table
    local allStocked = #items > 0 and #view == 0
    frame.prepared:SetShown(allStocked)
    if allStocked then
        frame.prepared.sub:SetText(#items == 1 and "1 item stocked" or ("All %d items stocked"):format(#items))
    end
    for _, h in ipairs(frame.headers) do h:SetShown(not allStocked) end
    for _, g in ipairs(frame.grips) do g:SetShown(not allStocked) end
    -- traffic light: green = in the bags, yellow = covered by bank/alts, red = still short
    SetStatusIcon(frame.sumStatus, missing == 0 and "ok" or uncovered == 0 and "covered" or "missing")

    for i = ROWS + 1, #rows do rows[i]:Hide() end
    for i = 1, ROWS do
        local r = rows[i] or CreateRow(i)
        local idx = i + offset
        local entry = view[idx]
        r.entry, r.index = entry, idx
        if entry then
            local have, bank = GCount(entry)
            local alts = GAlts(entry)
            local ok = have >= entry.need
            local covered = not ok and have + bank + alts >= entry.need
            SetStatusIcon(r.status, ok and "ok" or covered and "covered" or "missing")
            local shownID = DisplayID(entry)
            r.icon:SetTexture(GetItemIcon(shownID) or 134400)
            r.name:SetText(ItemName(shownID))
            r.subBadge:SetText(entry.subs and #entry.subs > 0 and ("+" .. #entry.subs) or "")
            r.count:SetText((ok and OkColor() or covered and "|cffffd100" or "|cffff4d4d") .. have .. "|r")
            r.bank:SetText(bank > 0 and tostring(bank) or "")
            r.alts:SetText(alts > 0 and tostring(alts) or "")
            local buy = math.max(0, entry.need - have - bank)
            if buy > 0 then
                local price = (GPrice(entry))
                r.price:SetText(price and Money(price * buy) or "|cff888888?|r")
            else
                r.price:SetText("")
            end
            if not r.need:HasFocus() then r.need:SetText(entry.base or entry.need) end
            r.needEff:SetText((entry.base and entry.base ~= entry.need) and ("=" .. entry.need) or "")
            r:Show()
        else
            r:Hide()
        end
    end
    -- Sum row sits right under the last visible item, total aligned in the Cost column.
    local shown = math.min(ROWS, math.max(0, #view - offset))
    frame.sumRow:ClearAllPoints()
    frame.sumRow:SetPoint("TOPLEFT", frame.listArea, "TOPLEFT", 0, -shown * ROW_H - 2)
    frame.sumRow:SetPoint("TOPRIGHT", frame.listArea, "TOPRIGHT", -14, -shown * ROW_H - 2)
    frame.sumRow:SetShown(#view > 0)
    frame.addRow:ClearAllPoints()
    if #view > 0 then
        frame.addRow:SetPoint("TOPLEFT", frame.sumRow, "BOTTOMLEFT", 0, -2)
        frame.addRow:SetPoint("TOPRIGHT", frame.sumRow, "BOTTOMRIGHT", 0, -2)
    else   -- empty list / all stocked: under the status text, above the centered message
        frame.addRow:SetPoint("TOPLEFT", frame.listArea, "TOPLEFT", 0, -26)
        frame.addRow:SetPoint("TOPRIGHT", frame.listArea, "TOPRIGHT", -14, -26)
    end
    frame.scrollInfo:SetText(#view > ROWS and ("%d-%d of %d"):format(offset + 1, math.min(offset + ROWS, #view), #view) or "")
    -- Scrollbar
    local sb = frame.scrollBar
    if #view > ROWS then
        sb.updating = true
        sb:SetMinMaxValues(0, maxOffset)
        sb:SetValue(offset)
        sb.updating = false
        sb.thumb:SetHeight(math.max(20, sb:GetHeight() * ROWS / #view))
        sb:Show()
    else
        sb:Hide()
    end
    if frame.onRefresh then frame.onRefresh() end
    if frame.UpdateAction then frame.UpdateAction() end
end


local function CreateMainFrame()
    frame = CreateFrame("Frame", "AreYouPreparedFrame", UIParent, "BasicFrameTemplateWithInset")
    frame:SetSize(DB.width or 488, math.min(DB.height or 474, MAX_H))
    frame:SetPoint("CENTER")
    frame:SetResizable(true)
    if frame.SetResizeBounds then
        frame:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    else
        frame:SetMinResize(MIN_W, MIN_H); frame:SetMaxResize(MAX_W, MAX_H)
    end
    frame:SetScript("OnSizeChanged", function(self, w, h)
        if not self.autoSizing then
            DB.width = math.floor(w - SideInset() + 0.5)
            -- dragged to full content height = "grow with the list"
            DB.height = (self.maxH and h >= self.maxH - 1) and MAX_H or math.floor(h + 0.5)
        end
        -- Width is handled by anchors; only re-layout when the number of rows changes.
        if self.ready and self:IsShown() and VisibleRows() ~= self.lastRows then Refresh(true) end
    end)
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -4, 4)
    grip:SetFrameLevel(frame:GetFrameLevel() + 10)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function()
        -- Pin the top-left corner first; sizing a CENTER-anchored frame makes it jump.
        PinTopLeft()
        frame:StartSizing("BOTTOMRIGHT", true)
    end)
    grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing() end)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetClampedToScreen(true)
    frame:SetFrameStrata("HIGH")
    tinsert(UISpecialFrames, "AreYouPreparedFrame")


    frame.title = FS(frame, "GameFontHighlight")
    frame.title:SetPoint("TOP", 0, -5)
    frame.title:SetText("Are You Prepared?")
    Skin("Shell", frame)
    Skin("CloseButton", frame.CloseButton)

    function frame.NewList()
        -- shift-click a profession recipe into the name field: a reagent list for that recipe
        ShowPrompt("Name of the new list:\n|cff888888or shift-click a recipe in your profession window|r", "", true, function(name)
            if frame.AddRecipe and frame.AddRecipe(name) then return end
            name = strtrim(name:match("|h%[(.-)%]|h") or name)
            if name == "" then return end
            if DB.lists[name] then Print("A list named '" .. name .. "' already exists."); return end
            DB.lists[name] = { items = {} }
            SelectOnly(name)
            offset = 0
            Refresh()
        end, "recipe")
    end

    -- Export / import: "AYP2;Name;id:need,id:need" per list, lists joined by "##".
    -- No "|" anywhere: WoW edit boxes read "|" as an escape code (e.g. "|R" vanished).
    function frame.ExportLists()
        local parts = {}
        for _, name in ipairs(SelectedNames()) do
            local items = {}
            for _, e in ipairs(DB.lists[name].items) do items[#items + 1] = table.concat(GroupIDs(e), "/") .. ":" .. e.need end
            local safe = name:gsub("[|;#]", "/")
            parts[#parts + 1] = "AYP2;" .. safe .. ";" .. table.concat(items, ",")
        end
        if #parts == 0 then return end
        ShowPrompt("Copy with Ctrl+C:", table.concat(parts, "##"), true, function() end)
    end
    -- parse list strings into new lists (never overwrites: name clashes get " (2)");
    -- folder: optional folder for the new lists. Returns the new list names.
    function frame.ImportString(text, folder)
        local imported = {}
        -- each list starts with "AYP<n>"; name and items are split by ";" (new) or "|" (old)
        text = text:gsub("||", "|")
        local starts = {}
        for pos in text:gmatch("()AYP%d") do starts[#starts + 1] = pos end
        for i, st in ipairs(starts) do
            local chunk = text:sub(st, (starts[i + 1] or 0) - 1)
            local name, body = chunk:match("^AYP%d+[;|]?(.-)[;|]([%d:,/%s]+)")
            if name then
                name = strtrim(name)
                if name == "" then name = "Imported" end
                local base, n = name, 2
                while DB.lists[name] do name = base .. " (" .. n .. ")"; n = n + 1 end
                local items = {}
                -- "main/sub/sub:need" (substitutes optional)
                for ids, need in body:gmatch("([%d/]+):(%d+)") do
                    local e
                    for id in ids:gmatch("%d+") do
                        if not e then
                            e = { id = tonumber(id), need = math.max(0, tonumber(need)) }
                        else
                            e.subs = e.subs or {}
                            e.subs[#e.subs + 1] = tonumber(id)
                        end
                    end
                    if e then items[#items + 1] = e end
                end
                DB.lists[name] = { items = items, group = folder }
                imported[#imported + 1] = name
            end
        end
        return imported
    end
    function frame.ShowImported(imported)
        if #imported == 0 then Print("That doesn't look like a list string."); return end
        DB.selected = {}
        for _, name in ipairs(imported) do DB.selected[name] = true end
        DB.current, offset = imported[1], 0
        Print("Imported: " .. table.concat(imported, ", "))
        Refresh()
    end
    function frame.ImportLists()
        ShowPrompt("Paste a list string (Ctrl+V):", "", true, function(text)
            frame.ShowImported(frame.ImportString(text))
        end)
    end
    -- Preset library (Presets.lua): ships with the addon, but nothing is added to your
    -- lists until you load a preset. Loading makes a copy; updates never touch it.
    local function LoadPreset(p)
        local n = select(2, p.data:gsub("AYP%d", ""))
        ShowPrompt(("Load '%s'?\n%s\nAdds %d list(s) in the folder '%s'."):format(p.name, p.desc or "", n, p.folder or p.name), nil, false, function()
            local imported = frame.ImportString(p.data, p.folder or p.name)
            if #imported > 0 then
                DB.presetsLoaded = DB.presetsLoaded or {}
                DB.presetsLoaded[p.id] = true
            end
            frame.ShowImported(imported)
        end)
    end
    -- two levels: classes first, then that class's presets
    function frame.ChoosePreset(category)
        local presets = AreYouPreparedPresets or {}
        if #presets == 0 then Print("No presets available."); return end
        local cats, byCat = {}, {}
        for _, p in ipairs(presets) do
            local c = p.category or "Other"
            if not byCat[c] then byCat[c] = {}; cats[#cats + 1] = c end
            table.insert(byCat[c], p)
        end
        table.sort(cats)
        if category and byCat[category] then
            local m = { { "|cffffd100" .. category .. " presets|r" } }
            local list = byCat[category]
            table.sort(list, function(a, b) return a.name < b.name end)
            for _, p in ipairs(list) do
                local done = DB.presetsLoaded and DB.presetsLoaded[p.id]
                m[#m + 1] = { p.name .. (done and "  |cff888888(loaded)|r" or ""), function() LoadPreset(p) end }
            end
            m[#m + 1] = { "|cff888888< Back|r", function() frame.ChoosePreset() end }
            ShowContextMenu(nil, m)
            return
        end
        local m = { { "|cffffd100Presets (loading adds a copy)|r" } }
        for _, c in ipairs(cats) do
            local loaded = 0
            for _, p in ipairs(byCat[c]) do if DB.presetsLoaded and DB.presetsLoaded[p.id] then loaded = loaded + 1 end end
            m[#m + 1] = { ("%s  |cff888888(%d%s)|r  >"):format(c, #byCat[c], loaded > 0 and (", " .. loaded .. " loaded") or ""),
                function() frame.ChoosePreset(c) end }
        end
        ShowContextMenu(nil, m)
    end

    -- List selector: dropdown button + self-made menu
    -- current list name as a plain heading (click = show/hide the sidebar)
    frame.dd = CreateFrame("Button", nil, frame)
    frame.dd:SetSize(180, 22)
    frame.dd.text = FS(frame.dd, "GameFontNormalLarge")
    frame.dd.text:SetPoint("LEFT", 0, 0)
    frame.dd.text:SetPoint("RIGHT", 0, 0)
    frame.dd.text:SetJustifyH("LEFT")
    frame.dd.text:SetWordWrap(false)
    function frame.dd:SetText(t) self.text:SetText(t) end
    function frame.dd:GetText() return self.text:GetText() end

    -- sidebar toggle in the title bar: small "window with side pane" icon
    local sb = CreateFrame("Button", nil, frame)
    frame.sideBtn = sb
    sb:SetSize(20, 18)
    sb:SetPoint("TOPLEFT", 6, -3)
    sb:SetFrameLevel(frame:GetFrameLevel() + 10)
    sb.lines = {}
    local function line(p1, x1, y1, p2, x2, y2)
        local t = sb:CreateTexture(nil, "ARTWORK")
        t:SetPoint(p1, sb, "CENTER", x1, y1)
        t:SetPoint(p2, sb, "CENTER", x2, y2)
        sb.lines[#sb.lines + 1] = t
        return t
    end
    line("TOPLEFT", -7, 6, "BOTTOMRIGHT", 7, 5)     -- top
    line("TOPLEFT", -7, -5, "BOTTOMRIGHT", 7, -6)   -- bottom
    line("TOPLEFT", -7, 6, "BOTTOMRIGHT", -6, -6)   -- left
    line("TOPLEFT", 6, 6, "BOTTOMRIGHT", 7, -6)     -- right
    sb.pane = line("TOPLEFT", -6, 5, "BOTTOMRIGHT", -2, -5)
    function sb.Paint(hover)
        local a = hover and 1 or 0.7
        for _, t in ipairs(sb.lines) do t:SetColorTexture(a, a, a, 1) end
        if frame.menu and frame.menu:IsShown() then sb.pane:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
        else sb.pane:SetColorTexture(a, a, a, 0.25) end
    end
    sb:SetScript("OnEnter", function(self)
        sb.Paint(true)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:AddLine(frame.menu:IsShown() and "Hide the lists" or "Show the lists")
        GameTooltip:Show()
    end)
    sb:SetScript("OnLeave", function() sb.Paint(false); GameTooltip_Hide() end)

    local menu = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    frame.menu = menu
    -- bookmark-style sidebar docked to the left edge of the window
    -- bookmark-style sidebar inside the window, under the title bar
    menu:SetPoint("TOPLEFT", 1, -24)
    menu:SetPoint("BOTTOMLEFT", 1, 1)
    menu:SetWidth(DB.sideWidth or 180)
    menu:SetFrameLevel(frame:GetFrameLevel() + 5)
    menu:Hide()
    menu:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    menu:SetBackdropColor(1, 1, 1, 0.025)   -- same window background, only a hint lighter
    menu:SetBackdropBorderColor(0, 0, 0, 0)
    menu:EnableMouse(true)
    menu.divider = menu:CreateTexture(nil, "BORDER")
    menu.divider:SetColorTexture(1, 1, 1, 0.10)
    menu.divider:SetWidth(1)
    menu.divider:SetPoint("TOPRIGHT", 1, 0)
    menu.divider:SetPoint("BOTTOMRIGHT", 1, 0)
    -- drag the left edge to change the width
    local edge = CreateFrame("Frame", nil, menu)
    edge:SetPoint("TOPRIGHT", 4, 0)
    edge:SetPoint("BOTTOMRIGHT", 4, 0)
    edge:SetWidth(6)
    edge:SetFrameLevel(menu:GetFrameLevel() + 20)
    edge:EnableMouse(true)
    edge.hl = edge:CreateTexture(nil, "OVERLAY")
    edge.hl:SetPoint("TOP"); edge.hl:SetPoint("BOTTOM")
    edge.hl:SetWidth(2)
    edge.hl:SetColorTexture(0.30, 0.85, 0.75, 0.8)
    edge.hl:Hide()
    edge:SetScript("OnEnter", function() edge.hl:Show() end)
    edge:SetScript("OnLeave", function() if not edge.startX then edge.hl:Hide() end end)
    edge:SetScript("OnMouseDown", function()
        PinTopLeft()
        edge.startX = GetCursorPosition() / menu:GetEffectiveScale()
        edge.startW = menu:GetWidth()
        edge:SetScript("OnUpdate", function()
            local x = GetCursorPosition() / menu:GetEffectiveScale()
            local w = math.floor(math.max(120, math.min(360, edge.startW + x - edge.startX)) + 0.5)
            local old = DB.sideWidth or 180
            if w ~= old then
                DB.sideWidth = w
                menu:SetWidth(w)
                frame.autoSizing = true
                frame:SetWidth(frame:GetWidth() + w - old)
                frame.autoSizing = false
                ApplyBounds()
                frame.LayoutInset()
            end
        end)
    end)
    edge:SetScript("OnMouseUp", function()
        edge:SetScript("OnUpdate", nil)
        edge.startX = nil
        if not edge:IsMouseOver() then edge.hl:Hide() end
    end)
    -- content left of the window moves right by the sidebar width
    function frame.LayoutInset()
        local x = SideInset()
        frame.dd:ClearAllPoints(); frame.dd:SetPoint("TOPLEFT", 14 + x, -32)
        if frame.listArea then
            frame.listArea:ClearAllPoints()
            frame.listArea:SetPoint("TOPLEFT", 12 + x, -76)
            frame.listArea:SetPoint("BOTTOMRIGHT", -12, 48)
            frame.scrollInfo:ClearAllPoints(); frame.scrollInfo:SetPoint("BOTTOMLEFT", 16 + x, 18)
            frame.actionLine:ClearAllPoints()
            frame.actionLine:SetPoint("BOTTOMLEFT", 12 + x, 42)
            frame.actionLine:SetPoint("BOTTOMRIGHT", -12, 42)
        end
    end
    function frame.SetSidebar(open, initial)
        local old = SideInset()
        DB.sidebarClosed = not open or nil
        menu:SetShown(open)
        local new = SideInset()
        if new ~= old then
            if not initial then PinTopLeft() end
            frame.autoSizing = true
            frame:SetWidth(frame:GetWidth() + new - old)
            frame.autoSizing = false
            ApplyBounds()
        end
        frame.LayoutInset()
        sb.Paint(false)
        if open and DB.selected then frame.BuildMenu() end
    end
    sb:SetScript("OnClick", function() frame.SetSidebar(not menu:IsShown()) end)
    menu.items, menu.headers = {}, {}
    local MENU_ROWS = 15   -- recomputed from the sidebar height
    menu.scroll = 0
    local function ListButton(i)
        local b = menu.items[i]
        if b then return b end
        b = CreateFrame("Button", nil, menu)
        b:SetHeight(20)
        b:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
        b:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
        b.sel = b:CreateTexture(nil, "BACKGROUND")
        b.sel:SetAllPoints()
        b.sel:SetColorTexture(1, 1, 1, 0.12)
        -- checkbox: add/remove this list to the combined view (menu stays open)
        b.check = CreateFrame("Button", nil, b, "BackdropTemplate")
        b.check:SetSize(12, 12)
        b.check:SetPoint("LEFT", 6, 0)
        b.check:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        b.check:SetBackdropColor(0, 0, 0, 0.5)
        b.check:SetBackdropBorderColor(1, 1, 1, 0.35)
        b.check.mark = b.check:CreateTexture(nil, "OVERLAY")
        b.check.mark:SetPoint("TOPLEFT", 2, -2)
        b.check.mark:SetPoint("BOTTOMRIGHT", -2, 2)
        b.check.mark:SetColorTexture(0.30, 0.85, 0.39, 1)
        b.check:SetScript("OnClick", function()
            local name = b.listName
            if DB.selected[name] then
                if #SelectedNames() > 1 then   -- keep at least one list selected
                    DB.selected[name] = nil
                    if DB.current == name then DB.current = SelectedNames()[1] end
                end
            else
                DB.selected[name] = true
            end
            offset = 0
            Refresh()
        end)
        b.check:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Show together with the other ticked lists")
            GameTooltip:Show()
        end)
        b.check:SetScript("OnLeave", GameTooltip_Hide)
        b.label = FS(b, "GameFontHighlightSmall")
        b.label:SetPoint("LEFT", 24, 0)
        b.label:SetPoint("RIGHT", -8, 0)
        b.label:SetJustifyH("LEFT")
        -- clicking the name shows only this list
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:RegisterForDrag("LeftButton")
        b:SetScript("OnDragStart", function(self) frame.StartMenuDrag("list", self.listName) end)
        b:SetScript("OnDragStop", function() frame.DropMenuDrag() end)
        b:SetScript("OnClick", function(self, button)
            if menu.dragEnded and GetTime() - menu.dragEnded < 0.2 then return end
            if button == "RightButton" then frame.ListGroupMenu(self.listName); return end
            SelectOnly(self.listName)
            offset = 0
            Refresh()
        end)
        menu.items[i] = b
        return b
    end
    local function GroupHeader(i)
        local h = menu.headers[i]
        if h then return h end
        h = CreateFrame("Button", nil, menu)
        h:SetHeight(20)
        h:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
        h:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
        -- bookmark-style folder: arrow, folder symbol, name
        h.arrow = h:CreateTexture(nil, "ARTWORK")
        h.arrow:SetSize(10, 10)
        h.arrow:SetTexture("Interface\\Buttons\\Arrow-Down-Up")
        h.arrow:SetVertexColor(0.8, 0.8, 0.8)
        h.tab = h:CreateTexture(nil, "ARTWORK")
        h.tab:SetSize(5, 2)
        h.tab:SetPoint("TOPLEFT", h, "LEFT", 20, 5)
        h.tab:SetColorTexture(0.85, 0.85, 0.85, 0.9)
        h.folder = h:CreateTexture(nil, "ARTWORK")
        h.folder:SetSize(12, 8)
        h.folder:SetPoint("TOPLEFT", h, "LEFT", 20, 3)
        h.folder:SetColorTexture(0.85, 0.85, 0.85, 0.9)
        h.label = FS(h, "GameFontHighlightSmall")
        h.label:SetPoint("LEFT", 38, 0)
        h.label:SetPoint("RIGHT", -8, 0)
        h.label:SetJustifyH("LEFT")
        h:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        h:RegisterForDrag("LeftButton")
        h:SetScript("OnDragStart", function(self) frame.StartMenuDrag("group", self.group) end)
        h:SetScript("OnDragStop", function() frame.DropMenuDrag() end)
        h:SetScript("OnClick", function(self, button)
            if menu.dragEnded and GetTime() - menu.dragEnded < 0.2 then return end
            if button == "RightButton" then frame.FolderMenu(self.group); return end
            DB.groupCollapsed = DB.groupCollapsed or {}
            DB.groupCollapsed[self.group] = not DB.groupCollapsed[self.group] or nil
            frame.BuildMenu()
        end)
        menu.headers[i] = h
        return h
    end
    -- Folders: one level, like browser bookmarks. Top level holds folders and loose
    -- lists in your own order (folder position DB.groupPos[g], loose list .order);
    -- inside a folder, lists are ordered by their .order.
    local function ByPos(a, b)
        if a.pos ~= b.pos then return a.pos < b.pos end
        return a.name:lower() < b.name:lower()
    end
    local function TopLevel()
        DB.groupPos = DB.groupPos or {}
        local items, seen = {}, {}
        for _, name in ipairs(SortedListNames()) do
            local l = DB.lists[name]
            if l.group then
                if not seen[l.group] then
                    seen[l.group] = true
                    items[#items + 1] = { kind = "group", name = l.group, pos = DB.groupPos[l.group] or 1e6 }
                end
            else
                items[#items + 1] = { kind = "list", name = name, pos = l.order or 1e6 }
            end
        end
        table.sort(items, ByPos)
        return items
    end
    local function FolderLists(g)
        local items = {}
        for _, name in ipairs(SortedListNames()) do
            local l = DB.lists[name]
            if l.group == g then items[#items + 1] = { kind = "list", name = name, pos = l.order or 1e6 } end
        end
        table.sort(items, ByPos)
        return items
    end
    local function Renumber(seq)
        for i, e in ipairs(seq) do
            if e.kind == "group" then DB.groupPos[e.name] = i else DB.lists[e.name].order = i end
        end
    end
    -- Put an entry into a container (folder g, or top level when g is nil),
    -- before or after the anchor entry, or at the end without one.
    local function Place(kind, name, g, anchorKind, anchorName, after)
        if kind == "list" then DB.lists[name].group = g end
        local seq = g and FolderLists(g) or TopLevel()
        local out, placed = {}, false
        for _, e in ipairs(seq) do
            if not (e.kind == kind and e.name == name) then
                if not placed and anchorName and e.kind == anchorKind and e.name == anchorName then
                    if after then out[#out + 1] = e; out[#out + 1] = { kind = kind, name = name }
                    else out[#out + 1] = { kind = kind, name = name }; out[#out + 1] = e end
                    placed = true
                else
                    out[#out + 1] = e
                end
            end
        end
        if not placed then out[#out + 1] = { kind = kind, name = name } end
        Renumber(out)
    end
    frame.PlaceList = function(name, g) Place("list", name, g) end
    local function MenuRows()
        local rows = {}
        for _, e in ipairs(TopLevel()) do
            if e.kind == "list" then
                rows[#rows + 1] = { list = e.name }
            else
                local lists = FolderLists(e.name)
                rows[#rows + 1] = { group = e.name, count = #lists }
                if not (DB.groupCollapsed and DB.groupCollapsed[e.name]) then
                    for _, l in ipairs(lists) do rows[#rows + 1] = { list = l.name, indent = true } end
                end
            end
        end
        return rows
    end

    -- Drag & drop inside the dropdown
    local ghost = CreateFrame("Frame", nil, UIParent)
    ghost:SetFrameStrata("TOOLTIP")
    ghost:SetSize(160, 18)
    ghost.text = FS(ghost, "GameFontHighlightSmall")
    ghost.text:SetPoint("LEFT", 14, 0)
    ghost:Hide()
    local dropLine = menu:CreateTexture(nil, "OVERLAY")
    dropLine:SetHeight(2)
    dropLine:SetColorTexture(0.05, 0.82, 0.62, 1)
    dropLine:Hide()
    local dropBox = menu:CreateTexture(nil, "OVERLAY")
    dropBox:SetColorTexture(0.05, 0.82, 0.62, 0.25)
    dropBox:Hide()
    local function TargetAt()
        local top = menu:GetTop()
        if not top then return end
        local _, cy = GetCursorPosition()
        cy = cy / (menu:GetEffectiveScale() or 1)
        local rel = top - 1 - cy
        if rel < 0 then return end
        local idx = math.floor(rel / 20) + 1
        return idx, (rel - (idx - 1) * 20) / 20
    end
    -- what a drop at the cursor would do: { into = folder } or { g, anchorKind, anchorName, after }
    local function DropTarget()
        local d = menu.drag
        local idx, frac = TargetAt()
        if not (d and idx) then return end
        local row = menu.rowMap and menu.rowMap[idx]
        if not row then
            if idx == (menu.visibleRows or 0) + 1 then return { idx = idx - 1, after = true, top = true } end
            return
        end
        local after = frac >= 0.5
        if d.kind == "list" then
            if row.group then
                -- top edge of a folder: put the list above it; anywhere else: into it
                if frac < 0.25 then return { idx = idx, after = false, g = nil, anchorKind = "group", anchorName = row.group } end
                return { idx = idx, into = row.group }
            end
            if row.list == d.name then return end
            return { idx = idx, after = after, g = DB.lists[row.list].group, anchorKind = "list", anchorName = row.list }
        else
            if row.group then
                if row.group == d.name then return end
                return { idx = idx, after = after, anchorKind = "group", anchorName = row.group }
            end
            local lg = DB.lists[row.list].group
            if lg == d.name then return end
            if lg then return { idx = idx, after = after, anchorKind = "group", anchorName = lg } end
            return { idx = idx, after = after, anchorKind = "list", anchorName = row.list }
        end
    end
    local function ShowDropHint(t)
        dropLine:Hide(); dropBox:Hide()
        if not t then return end
        local y = -1 - (t.idx - 1) * 20
        if t.into then
            dropBox:ClearAllPoints()
            dropBox:SetPoint("TOPLEFT", 1, y)
            dropBox:SetPoint("TOPRIGHT", -1, y)
            dropBox:SetHeight(20)
            dropBox:Show()
        else
            local ly = t.after and (y - 20) or y
            dropLine:ClearAllPoints()
            dropLine:SetPoint("TOPLEFT", 4, ly + 1)
            dropLine:SetPoint("TOPRIGHT", -4, ly + 1)
            dropLine:Show()
        end
    end
    local watcher = CreateFrame("Frame", nil, menu)
    watcher:Hide()
    watcher:SetScript("OnUpdate", function()
        local x, y = GetCursorPosition()
        local sc = UIParent:GetEffectiveScale() or 1
        ghost:ClearAllPoints()
        ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x / sc + 8, y / sc)
        ShowDropHint(DropTarget())
    end)
    function frame.StartMenuDrag(kind, name)
        menu.drag = { kind = kind, name = name }
        ghost.text:SetText((kind == "group" and "|cffd9d9d9[folder]|r " or "") .. name)
        ghost:Show()
        watcher:Show()
    end
    function frame.DropMenuDrag()
        local d = menu.drag
        if not d then return end
        local t = DropTarget()
        menu.drag = nil
        menu.dragEnded = GetTime()
        ghost:Hide(); watcher:Hide(); dropLine:Hide(); dropBox:Hide()
        if t then
            if t.into then
                Place("list", d.name, t.into)
                if DB.groupCollapsed then DB.groupCollapsed[t.into] = nil end
            elseif t.top then
                Place(d.kind, d.name, nil)
            else
                Place(d.kind, d.name, d.kind == "list" and t.g or nil, t.anchorKind, t.anchorName, t.after)
            end
        end
        frame.BuildMenu()
    end
    function frame.FolderMenu(g)
        ShowContextMenu(nil, {
            { "|cffffd100Folder '" .. g .. "'|r" },
            { "Rename folder...", function()
                ShowPrompt("Rename folder '" .. g .. "' to:", g, true, function(new)
                    new = strtrim(new or "")
                    if new == "" or new == g then return end
                    for _, l in pairs(DB.lists) do if l.group == g then l.group = new end end
                    DB.groupPos = DB.groupPos or {}
                    DB.groupPos[new], DB.groupPos[g] = DB.groupPos[g], nil
                    if DB.groupCollapsed then DB.groupCollapsed[new], DB.groupCollapsed[g] = DB.groupCollapsed[g], nil end
                end)
            end },
            { "Delete folder (keeps its lists)", function()
                for _, name in ipairs(SortedListNames()) do
                    if DB.lists[name].group == g then Place("list", name, nil) end
                end
                if DB.groupPos then DB.groupPos[g] = nil end
                if DB.groupCollapsed then DB.groupCollapsed[g] = nil end
                frame.BuildMenu()
            end },
        })
    end
    function frame.ListGroups()
        local seen, out = {}, {}
        for _, l in pairs(DB.lists) do
            if l.group and not seen[l.group] then seen[l.group] = true; out[#out + 1] = l.group end
        end
        table.sort(out, function(a, b) return a:lower() < b:lower() end)
        return out
    end
    function frame.ListGroupMenu(name)
        local list = DB.lists[name]
        if not list then return end
        local m = { { "|cffffd100Move '" .. name .. "' to folder|r" } }
        for _, g in ipairs(frame.ListGroups()) do
            if g ~= list.group then
                m[#m + 1] = { g, function() frame.PlaceList(name, g); frame.BuildMenu() end }
            end
        end
        m[#m + 1] = { "New folder...", function()
            ShowPrompt("New folder for '" .. name .. "':", "", true, function(g)
                g = strtrim(g or "")
                if g == "" then return end
                frame.PlaceList(name, g)
            end)
        end }
        if list.group then
            m[#m + 1] = { "Out of the folder", function() frame.PlaceList(name, nil); frame.BuildMenu() end }
        end
        if frame.PostMenuEntries then
            for _, e in ipairs(frame.PostMenuEntries(name)) do m[#m + 1] = e end
        end
        m[#m + 1] = { "|cffffd100List|r" }
        m[#m + 1] = { ("Factor: ×%d..."):format(list.factor or 1), function()
            ShowPrompt("Multiply every Need in '" .. name .. "' by (1 = as entered):", tostring(list.factor or 1), true, function(v)
                local f = tonumber(v)
                if not f or f < 1 or f ~= math.floor(f) then Print("Enter a whole number, 1 or more."); return end
                list.factor = (f ~= 1) and f or nil
                Refresh(); frame.BuildMenu()
            end)
        end }
        m[#m + 1] = { "Rename...", function() frame.RenameList(name) end }
        m[#m + 1] = { "Delete...", function() frame.DeleteList(name) end }
        ShowContextMenu(nil, m)
    end
    menu:EnableMouseWheel(true)
    menu:SetScript("OnMouseWheel", function(_, delta)
        menu.scroll = math.max(0, menu.scroll - delta)
        frame.BuildMenu()
    end)
    function frame.BuildMenu()
        local rows = MenuRows()
        local avail = (menu:GetHeight() or 0) - 3 - 5 * 20
        MENU_ROWS = (#rows * 20 <= avail) and #rows or math.max(3, math.floor((avail - 14) / 20))
        local maxScroll = math.max(0, #rows - MENU_ROWS)
        menu.scroll = math.min(menu.scroll, maxScroll)
        local nList, nHead, shown = 0, 0, 0
        menu.rowMap = {}
        for r = menu.scroll + 1, math.min(#rows, menu.scroll + MENU_ROWS) do
            local row = rows[r]
            menu.rowMap[shown + 1] = row
            local y = -1 - shown * 20
            shown = shown + 1
            if row.group then
                nHead = nHead + 1
                local h = GroupHeader(nHead)
                h.group = row.group
                local collapsed = DB.groupCollapsed and DB.groupCollapsed[row.group]
                h.label:SetText(row.group .. "  |cff888888(" .. row.count .. ")|r")
                if h.arrow.SetRotation then h.arrow:SetRotation(collapsed and (math.pi / 2) or 0) end
                -- the arrow sits in the upper part of its texture: shift it so it looks centred
                h.arrow:ClearAllPoints()
                if collapsed then h.arrow:SetPoint("LEFT", 9, 0) else h.arrow:SetPoint("LEFT", 6, -3) end
                h:ClearAllPoints()
                h:SetPoint("TOPLEFT", 1, y)
                h:SetPoint("TOPRIGHT", -1, y)
                h:Show()
            else
                nList = nList + 1
                local b = ListButton(nList)
                local name = row.list
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", 1 + (row.indent and 18 or 0), y)
                b:SetPoint("TOPRIGHT", -1, y)
                b.listName = name
                local fac = DB.lists[name].factor
                b.label:SetText(name .. "  |cff888888(" .. #DB.lists[name].items .. ")|r" .. ((fac and fac ~= 1) and (" |cffffd100×" .. fac .. "|r") or ""))
                local on = DB.selected[name] and true or false
                b.sel:SetShown(on)
                b.check.mark:SetShown(on)
                b:Show()
            end
        end
        menu.visibleRows = shown
        for i = nList + 1, #menu.items do menu.items[i]:Hide() end
        for i = nHead + 1, #menu.headers do menu.headers[i]:Hide() end
        if not menu.scrollHint then
            menu.scrollHint = FS(menu, "GameFontDisableSmall")
        end
        menu.scrollHint:ClearAllPoints()
        menu.scrollHint:SetPoint("TOPRIGHT", -8, -2 - shown * 20)
        menu.scrollHint:SetText(maxScroll > 0 and ("%d-%d of %d (scroll)"):format(menu.scroll + 1, menu.scroll + shown, #rows) or "")
        if not menu.footer then
            menu.footer = {}
            local entries = {
                { "+ New list...", function() frame.NewList() end },
                { "Add equipment set...", function() ChooseEquipmentSet() end },
                { "Import list...", function() frame.ImportLists() end },
                { "Presets...", function() frame.ChoosePreset() end },
                { "Export shown list(s)...", function() frame.ExportLists() end },
            }
            for i, def in ipairs(entries) do
                local b = CreateFrame("Button", nil, menu)
                b:SetHeight(20)
                b:SetPoint("BOTTOMLEFT", 1, 1 + (#entries - i) * 20)
                b:SetPoint("BOTTOMRIGHT", -1, 1 + (#entries - i) * 20)
                b:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
                b:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
                if i == 1 then
                    local sep = b:CreateTexture(nil, "ARTWORK")
                    sep:SetColorTexture(1, 1, 1, 0.12)
                    sep:SetHeight(1)
                    sep:SetPoint("TOPLEFT"); sep:SetPoint("TOPRIGHT")
                end
                b.label = FS(b, "GameFontNormalSmall")
                b.label:SetPoint("LEFT", 8, 0)
                b.label:SetText(def[1])
                b:SetScript("OnClick", function() def[2]() end)
                menu.footer[i] = b
            end
        end
    end
    menu:SetScript("OnSizeChanged", function() if menu:IsShown() and frame.ready then frame.BuildMenu() end end)
    frame.dd:SetScript("OnClick", function() frame.SetSidebar(not menu:IsShown()) end)



    -- "Missing only" toggle next to the dropdown
    local mo = CreateFrame("Button", nil, frame)
    frame.moToggle = mo
    mo:SetSize(100, 20)
    mo:SetPoint("LEFT", frame.dd, "RIGHT", 12, 0)
    mo.box = CreateFrame("Frame", nil, mo, "BackdropTemplate")
    mo.box:SetSize(12, 12)
    mo.box:SetPoint("LEFT", 0, 0)
    mo.box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    mo.box:SetBackdropColor(0, 0, 0, 0.5)
    mo.box:SetBackdropBorderColor(1, 1, 1, 0.35)
    mo.mark = mo.box:CreateTexture(nil, "OVERLAY")
    mo.mark:SetPoint("TOPLEFT", 2, -2)
    mo.mark:SetPoint("BOTTOMRIGHT", -2, 2)
    mo.mark:SetColorTexture(0.30, 0.85, 0.39, 1)
    mo.mark:SetShown(DB.hideReady and true or false)
    mo.label = FS(mo, "GameFontHighlightSmall")
    mo.label:SetPoint("LEFT", mo.box, "RIGHT", 6, 0)
    mo.label:SetText("Missing only")
    mo:SetScript("OnClick", function()
        DB.hideReady = not DB.hideReady
        mo.mark:SetShown(DB.hideReady)
        offset = 0
        Refresh()
    end)
    mo:SetScript("OnEnter", function(self)
        mo.box:SetBackdropBorderColor(1, 1, 1, 0.7)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Hide items you already have enough of")
        GameTooltip:Show()
    end)
    mo:SetScript("OnLeave", function()
        mo.box:SetBackdropBorderColor(1, 1, 1, 0.35)
        GameTooltip_Hide()
    end)

    -- rename / delete a list (from its right-click menu in the sidebar)
    function frame.RenameList(old)
        if not DB.lists[old] then return end
        ShowPrompt("Rename list '" .. old .. "' to:", old, true, function(name)
            name = strtrim(name or "")
            if name == "" or name == old then return end
            if DB.lists[name] then Print("A list named '" .. name .. "' already exists."); return end
            DB.lists[name], DB.lists[old] = DB.lists[old], nil
            for _, c in pairs(DB.chars or {}) do   -- every character's selection follows the new name
                if c.selected and c.selected[old] then c.selected[name], c.selected[old] = true, nil end
                if c.current == old then c.current = name end
            end
            Refresh()
        end)
    end
    function frame.DeleteList(name)
        if not DB.lists[name] then return end
        ShowPrompt("Delete list '" .. name .. "'?", nil, false, function()
            DB.lists[name] = nil
            DB.selected[name] = nil
            if DB.current == name then DB.current = SelectedNames()[1] end
            offset = 0
            Refresh()
        end)
    end

    -- Overall status

    -- Column headers
    frame.listArea = CreateFrame("Frame", nil, frame)
    frame.listArea:SetPoint("TOPLEFT", 12, -76)
    frame.listArea:SetPoint("BOTTOMRIGHT", -12, 48)

    -- Sortable column headers: click to sort, click again to reverse.
    frame.headers = {}
    frame.grips = {}
    local function Header(text, key, side, x, w, justify)
        local h = CreateFrame("Button", nil, frame)
        h:SetSize(w, 14)
        if side == "LEFT" then
            h:SetPoint("BOTTOMLEFT", frame.listArea, "TOPLEFT", x, 1)
        else
            h:SetPoint("BOTTOMRIGHT", frame.listArea, "TOPRIGHT", x, 1)
        end
        h.label = FS(h, "GameFontDisableSmall")
        h.label:SetAllPoints()
        h.label:SetJustifyH(justify)
        h.text, h.key, h.justify = text, key, justify
        h:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        h:RegisterForDrag("LeftButton")
        -- Drag a header left/right to move the column; right-click resets the order.
        h:SetScript("OnDragStart", function(self)
            self.dragged = true
            self.label:SetAlpha(0.4)
            frame.dropLine:Show()
            self:SetScript("OnUpdate", function()
                local idx, x = frame.DropTarget()
                frame.dropLine:ClearAllPoints()
                frame.dropLine:SetPoint("TOP", frame.listArea, "TOPLEFT", x, 16)
            end)
        end)
        h:SetScript("OnDragStop", function(self)
            self:SetScript("OnUpdate", nil)
            self.label:SetAlpha(1)
            frame.dropLine:Hide()
            local idx = frame.DropTarget()
            local order = {}
            for _, k in ipairs(Cols()) do if k ~= key then order[#order + 1] = k end end
            local from = tIndexOf(Cols(), key)
            if idx > from then idx = idx - 1 end
            table.insert(order, math.max(1, math.min(idx, #order + 1)), key)
            DB.colOrder = order
            LayoutColumns()
            Refresh(true)
        end)
        h:SetScript("OnClick", function(self, button)
            if self.dragged then self.dragged = false; return end
            if button == "RightButton" then
                DB.colOrder = nil
                LayoutColumns()
                Refresh(true)
                return
            end
            if DB.sortKey == key then
                DB.sortAsc = not DB.sortAsc
            else
                DB.sortKey, DB.sortAsc = key, true
            end
            Refresh()
        end)
        h:SetScript("OnEnter", function(self)
            self.label:SetTextColor(1, 1, 1)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Click: sort", 1, 1, 1)
            GameTooltip:AddLine("Drag: move column", 1, 1, 1)
            GameTooltip:AddLine("Right-click: default column order", 1, 1, 1)
            GameTooltip:Show()
        end)
        h:SetScript("OnLeave", function(self) self.label:SetTextColor(0.5, 0.5, 0.5); GameTooltip_Hide() end)
        frame.headers[#frame.headers + 1] = h
    end
    Header("|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t", "status", "LEFT", 0, 40, "CENTER")
    Header("Item", "name", "LEFT", 50, 140, "LEFT")
    Header("Have", "have", "LEFT", 0, 80, "RIGHT")
    Header("Bank", "bank", "RIGHT", -136, 52, "RIGHT")
    Header("Cost", "cost", "RIGHT", -68, 64, "RIGHT")
    if AltsAvailable() then Header("Alts", "alts", "RIGHT", 0, 36, "RIGHT") end
    Header("Need", "need", "RIGHT", -24, 40, "RIGHT")

    -- Insertion marker while dragging a header, and the slot under the cursor
    frame.dropLine = frame:CreateTexture(nil, "OVERLAY")
    frame.dropLine:SetColorTexture(1, 1, 1, 0.8)
    frame.dropLine:SetSize(2, 18)
    frame.dropLine:Hide()
    function frame.DropTarget()
        local cx = GetCursorPosition() / frame.listArea:GetEffectiveScale() - (frame.listArea:GetLeft() or 0)
        local x, best, bestX = 0, 1, 0
        local order = Cols()
        local bounds = { 0 }
        for i, k in ipairs(order) do
            x = x + ColW(k) + (i < #order and GAP or 0)
            bounds[#bounds + 1] = x
        end
        local bestD = math.huge
        for i, bx in ipairs(bounds) do
            local d = math.abs(cx - bx)
            if d < bestD then bestD, best, bestX = d, i, bx end
        end
        return best, bestX
    end

    frame.measure = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.measure:SetAlpha(0)
    frame.measure:SetPoint("TOPLEFT", UIParent, "BOTTOMRIGHT", 100, -100)

    -- Column resize handles on the left edge of each adjustable column header.
    for _, h in ipairs(frame.headers) do
        if DEFAULT_W[h.key] then
            local key = h.key
            local g = CreateFrame("Button", nil, frame)
            frame.grips[#frame.grips + 1] = g
            g:SetSize(8, 18)
            g:SetPoint("CENTER", h, "RIGHT", GAP / 2, 0)
            g:SetFrameLevel(h:GetFrameLevel() + 5)
            g:RegisterForClicks("LeftButtonUp")
            local line = g:CreateTexture(nil, "OVERLAY")
            line:SetColorTexture(1, 1, 1, 0.12)
            line:SetSize(1, 12)
            line:SetPoint("CENTER")
            g:SetScript("OnEnter", function()
                line:SetColorTexture(1, 1, 1, 0.6)
                GameTooltip:SetOwner(g, "ANCHOR_TOP")
                GameTooltip:AddLine("Drag to resize column")
                GameTooltip:AddLine("Double-click: fit to content", 1, 1, 1)
                GameTooltip:Show()
            end)
            g:SetScript("OnLeave", function() line:SetColorTexture(1, 1, 1, 0.12); GameTooltip_Hide() end)
            g:SetScript("OnMouseDown", function(self)
                GameTooltip_Hide()
                self.startX = GetCursorPosition() / frame:GetEffectiveScale()
                self.startW = ColW(key)
                self:SetScript("OnUpdate", function()
                    local x = GetCursorPosition() / frame:GetEffectiveScale()
                    local w = self.startW + (x - self.startX)   -- dragging right widens the column
                    if math.floor(w) ~= ColW(key) then SetColW(key, w) end
                end)
            end)
            g:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
            g:SetScript("OnDoubleClick", function() AutoFitColumn(key) end)
        end
    end

    frame.listArea:EnableMouse(true)
    frame.listArea:EnableMouseWheel(true)
    -- Thin scrollbar on the right edge of the list
    local sb = CreateFrame("Slider", nil, frame.listArea)
    frame.scrollBar = sb
    sb:SetOrientation("VERTICAL")
    sb:SetWidth(8)
    sb:SetPoint("TOPRIGHT", frame.listArea, "TOPRIGHT", 0, 0)
    sb:SetPoint("BOTTOMRIGHT", frame.listArea, "BOTTOMRIGHT", 0, 24)
    sb:SetValueStep(1)
    if sb.SetObeyStepOnDrag then sb:SetObeyStepOnDrag(true) end
    local track = sb:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(1, 1, 1, 0.05)
    sb.thumb = sb:CreateTexture(nil, "OVERLAY")
    sb.thumb:SetColorTexture(1, 1, 1, 0.35)
    sb.thumb:SetSize(8, 30)
    sb:SetThumbTexture(sb.thumb)
    sb:SetScript("OnValueChanged", function(self, value)
        if self.updating then return end
        value = math.floor(value + 0.5)
        if value ~= offset then offset = value; Refresh(true) end
    end)
    sb:EnableMouseWheel(true)
    sb:SetScript("OnMouseWheel", function(_, delta)
        offset = math.max(0, offset - delta)
        Refresh(true)
    end)
    sb:Hide()

    frame.listArea:SetScript("OnMouseWheel", function(_, delta)
        offset = math.max(0, offset - delta)
        Refresh()
    end)
    frame.listArea:SetScript("OnReceiveDrag", AddFromCursor)
    frame.listArea:SetScript("OnMouseUp", AddFromCursor)

    frame.scrollInfo = FS(frame, "GameFontDisableSmall")
    frame.scrollInfo:SetPoint("TOPRIGHT", frame.listArea, "BOTTOMRIGHT", 0, -2)
    frame.sumRow = CreateFrame("Frame", nil, frame)
    frame.sumRow:SetHeight(20)
    local line = frame.sumRow:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.15)
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", 4, 0)
    line:SetPoint("TOPRIGHT", -4, 0)
    frame.sumStatus = frame.sumRow:CreateTexture(nil, "ARTWORK")
    frame.sumStatus:SetSize(16, 16)
    frame.sumStatus:SetPoint("LEFT", 2, -2)
    frame.sumLabel = FS(frame.sumRow, "GameFontNormalSmall")
    frame.sumLabel:SetText("Total")
    frame.total = FS(frame.sumRow, "GameFontHighlightSmall")
    -- recipe lists: what the crafted items sell for and the profit against all reagents
    frame.profit = CreateFrame("Frame", nil, frame.sumRow)
    frame.profit:SetHeight(18)
    frame.profit:SetPoint("LEFT", frame.sumLabel, "RIGHT", 10, 0)
    frame.profit.text = FS(frame.profit, "GameFontHighlightSmall")
    frame.profit.text:SetPoint("LEFT")
    frame.profit:SetScript("OnEnter", function(self)
        local d = self.data
        if not d then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Recipe profit")
        GameTooltip:AddDoubleLine(("%s x%s"):format(ItemName(d.product), d.count), d.sell and Money(d.sell) or "?", 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Auction house cut (5%)", d.sell and ("-" .. Money(d.cut)) or "?", 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("All reagents", d.cost and (Money(d.cost) .. (d.unknown and " + ?" or "")) or "?", 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Profit", d.profit and ((d.profit >= 0 and "|cff33dd55+" or "|cffff4d4d-") .. Money(math.abs(d.profit)) .. "|r") or "?", 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddLine("Sale price: TSM min buyout or market value, else Auctionator. Reagents count in full (not only what you're missing), at their cheapest price.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    frame.profit:SetScript("OnLeave", GameTooltip_Hide)
    -- list factor (Total row, under Need): multiplies every Need of the shown list
    do
        local fb = CreateFrame("EditBox", nil, frame.sumRow, "BackdropTemplate")
        fb:SetAutoFocus(false)
        fb:SetNumeric(true)
        fb:SetMaxLetters(3)
        fb:SetFontObject("GameFontHighlightSmall")
        fb:SetJustifyH("RIGHT")
        fb:SetTextInsets(4, 5, 0, 0)
        fb:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        fb:SetBackdropColor(1, 1, 1, 0.03)
        fb:SetBackdropBorderColor(1, 1, 1, 0.12)
        Skin("Font", fb)
        fb.x = FS(fb, "GameFontDisableSmall")
        fb.x:SetPoint("LEFT", 4, 0)
        fb.x:SetText("×")
        local function current() return DB.current and DB.lists[DB.current] end
        fb:SetScript("OnTextChanged", function(self, userInput)
            if not userInput then return end
            local n = tonumber(strtrim(self:GetText() or ""))
            local l = current()
            if l and n and n >= 1 then
                local f = (n ~= 1) and n or nil
                if f ~= l.factor then l.factor = f; Refresh(); if frame.BuildMenu then frame.BuildMenu() end end
            end
        end)
        fb:SetScript("OnEnterPressed", fb.ClearFocus)
        fb:SetScript("OnEscapePressed", fb.ClearFocus)
        fb:SetScript("OnEditFocusGained", function(self) self:SetBackdropBorderColor(1, 1, 1, 0.45); self:HighlightText() end)
        fb:SetScript("OnEditFocusLost", function(self)
            self:SetBackdropBorderColor(1, 1, 1, 0.12)
            local l = current()
            self:SetText(tostring(l and l.factor or 1))
        end)
        fb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Factor")
            GameTooltip:AddLine("Multiplies every Need of this list, e.g. 2 for two raid nights. The Need values you entered stay as they are; 1 restores them.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        fb:SetScript("OnLeave", GameTooltip_Hide)
        fb:SetScript("OnTabPressed", function(self) self:ClearFocus() end)
        frame.factorBox = fb
    end
    LayoutColumns()
    frame.total:SetJustifyH("RIGHT")
    frame.prepared = CreateFrame("Frame", nil, frame.listArea)
    frame.prepared:SetSize(260, 100)
    frame.prepared:SetPoint("CENTER", frame.listArea, "CENTER", 0, 10)
    local pc = frame.prepared:CreateTexture(nil, "ARTWORK")
    pc:SetSize(48, 48)
    pc:SetPoint("TOP")
    pc:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    local pt = FS(frame.prepared, "GameFontNormalLarge")
    pt:SetPoint("TOP", pc, "BOTTOM", 0, -6)
    pt:SetText("You are prepared!")
    pt:SetTextColor(0.30, 0.85, 0.39)
    frame.prepared.sub = FS(frame.prepared, "GameFontDisableSmall")
    frame.prepared.sub:SetPoint("TOP", pt, "BOTTOM", 0, -4)
    frame.prepared:Hide()

    frame.status = FS(frame, "GameFontNormal")
    frame.status:SetPoint("TOP", frame.listArea, "TOP", 0, -8)
    frame.scrollInfo:ClearAllPoints()
    frame.scrollInfo:SetPoint("BOTTOMLEFT", 16, 18)

    -- Add row: sits under the Total row like an empty table row, fields under their columns
    local function CellBox(parent, numeric)
        local e = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
        e:SetAutoFocus(false)
        e:SetFontObject("GameFontHighlightSmall")
        e:SetHeight(18)
        e:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        e:SetBackdropColor(1, 1, 1, 0.03)
        e:SetBackdropBorderColor(1, 1, 1, 0.12)
        if numeric then e:SetNumeric(true); e:SetJustifyH("RIGHT"); e:SetTextInsets(4, 5, 0, 0) end
        e:SetScript("OnEscapePressed", e.ClearFocus)
        e:HookScript("OnEditFocusGained", function(self) self:SetBackdropBorderColor(1, 1, 1, 0.45) end)
        e:HookScript("OnEditFocusLost", function(self) self:SetBackdropBorderColor(1, 1, 1, 0.12) end)
        Skin("Font", e)
        return e
    end
    frame.addRow = CreateFrame("Frame", nil, frame.listArea)
    frame.addRow:SetHeight(ROW_H)

    frame.itemBox = CellBox(frame.addRow)
    frame.itemBox:SetTextInsets(22, 5, 0, 0)
    -- "+" inside the item field: drop an item on it (or click while holding one)
    local drop = CreateFrame("Button", nil, frame.itemBox)
    drop:SetSize(18, 18)
    drop:SetPoint("LEFT", 1, 0)
    drop.plus = FS(drop, "GameFontHighlight")
    drop.plus:SetPoint("CENTER", 0, 1)
    drop.plus:SetText("+")
    drop.plus:SetTextColor(0.6, 0.6, 0.6)
    drop:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
    drop:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
    drop:RegisterForDrag("LeftButton")
    drop:SetScript("OnReceiveDrag", AddFromCursor)
    drop:SetScript("OnClick", function()
        if not AddFromCursor() then frame.itemBox:SetFocus() end
    end)
    drop:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Add item")
        GameTooltip:AddLine("Drop an item from your bags here, shift-click an item into this field, or type a name or item ID.", 1, 1, 1, true)
        GameTooltip:AddLine("Recipes get their own list: '+ New list...' and shift-click the recipe into the name field.", 0.6, 0.85, 1, true)
        GameTooltip:Show()
    end)
    drop:SetScript("OnLeave", GameTooltip_Hide)
    -- grey placeholder while the field is empty
    local hint = FS(frame.itemBox, "GameFontDisableSmall")
    hint:SetPoint("LEFT", 22, 0)
    hint:SetPoint("RIGHT", -4, 0)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)
    hint:SetText("Drop, shift-click or type item...")
    local function updateHint()
        hint:SetShown((frame.itemBox:GetText() or "") == "" and not frame.itemBox:HasFocus())
    end
    frame.itemBox:HookScript("OnTextChanged", updateHint)
    frame.itemBox:HookScript("OnEditFocusGained", updateHint)
    frame.itemBox:HookScript("OnEditFocusLost", updateHint)

    frame.qtyBox = CellBox(frame.addRow, true)
    frame.qtyBox:SetMaxLetters(4)
    frame.qtyBox:SetText("1")

    -- Context button: "Take from bank" while the bank is open, "Buy from vendor" at a merchant
    frame.actionBtn = MakeButton(frame, "", 130)
    frame.actionBtn:SetHeight(22)
    frame.actionBtn:SetPoint("BOTTOMRIGHT", -24, 12)
    frame.actionBtn:Hide()
    frame.actionBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    frame.actionBtn:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            if self.mode == "inbox" and frame.CollectMenu then frame.CollectMenu() end
            return
        end
        if frame.DoAction then frame.DoAction() end
    end)
    frame.actionBtn:SetScript("OnEnter", function(self) if frame.ActionTooltip then frame.ActionTooltip(self) end end)
    frame.actionBtn:SetScript("OnLeave", GameTooltip_Hide)
    -- "Stash in bank": next to "Take from bank" while the bank is open
    frame.stashBtn = MakeButton(frame, "Deposit", 70)
    frame.stashBtn:SetHeight(22)
    frame.stashBtn:SetPoint("RIGHT", frame.actionBtn, "LEFT", -6, 0)
    frame.stashBtn:Hide()
    frame.stashBtn:SetScript("OnClick", function() if frame.DoStash then frame.DoStash() end end)
    frame.stashBtn:SetScript("OnEnter", function(self) if frame.StashTooltip then frame.StashTooltip(self) end end)
    frame.stashBtn:SetScript("OnLeave", GameTooltip_Hide)

    local addBtn = MakeButton(frame.addRow, "Add", 44)
    addBtn:SetHeight(18)
    frame.addBtn = addBtn
    function frame.LayoutAddRow()
        local off = ColOffsets()
        local x0 = off.name
        local w = (off.need > off.name) and (off.need - off.name - GAP) or ColW("name")
        frame.itemBox:ClearAllPoints()
        frame.itemBox:SetPoint("LEFT", frame.addRow, "LEFT", x0, 0)
        frame.itemBox:SetWidth(math.max(80, w))
        frame.qtyBox:ClearAllPoints()
        frame.qtyBox:SetPoint("LEFT", frame.addRow, "LEFT", off.need, 0)
        frame.qtyBox:SetWidth(ColW("need"))
        addBtn:ClearAllPoints()
        addBtn:SetPoint("LEFT", frame.qtyBox, "RIGHT", GAP, 0)
    end
    frame.LayoutAddRow()
    -- action bar: thin line, then the context buttons (bank / vendor / mail) right-aligned
    local bar = frame:CreateTexture(nil, "ARTWORK")
    frame.actionLine = bar
    bar:SetColorTexture(1, 1, 1, 0.10)
    bar:SetHeight(1)
    bar:SetPoint("BOTTOMLEFT", 12, 42)
    bar:SetPoint("BOTTOMRIGHT", -12, 42)
    local function doAdd()
        local text = frame.itemBox:GetText() or ""
        local qtyText = strtrim(frame.qtyBox:GetText() or "")
        local qty = qtyText:match("^%d+$") and tonumber(qtyText) or nil
        -- a profession recipe doesn't go here: recipes make their own list
        if frame.IsRecipeLink and frame.IsRecipeLink(text) then
            Print("Recipes get their own list: click '+ New list...' and shift-click the recipe into the name field.")
            frame.itemBox:SetText(""); frame.itemBox:ClearFocus()
            return
        end
        local id = ResolveItem(text)
        AddItem(id, qty)
        if id then frame.itemBox:SetText(""); frame.itemBox:ClearFocus() end
    end
    addBtn:SetScript("OnClick", doAdd)
    frame.itemBox:SetScript("OnEnterPressed", doAdd)
    frame.itemBox:SetScript("OnReceiveDrag", AddFromCursor)
    frame.qtyBox:SetScript("OnEnterPressed", doAdd)
    frame.itemBox:SetScript("OnTabPressed", function(self) FocusStep(self, IsShiftKeyDown() and -1 or 1) end)
    frame.qtyBox:SetScript("OnTabPressed", function(self) FocusStep(self, IsShiftKeyDown() and -1 or 1) end)

    frame:SetScript("OnShow", function() offset = 0; Refresh() end)
    frame.SetSidebar(not DB.sidebarClosed, true)
    frame:Hide()
    frame.ready = true   -- frame is fully built; Refresh may run from now on
end

-- Shift-click an item while our item box has focus inserts its link there.
local function InsertLinkHook(link)
    if not link then return end
    if prompt and prompt:IsShown() and prompt.itemMode and prompt.edit:HasFocus() then
        prompt.edit:SetText(link)
        return true
    end
    if frame and frame:IsShown() and frame.itemBox:HasFocus() then
        frame.itemBox:SetText(link)
        return true
    end
end
if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", InsertLinkHook) end
if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", InsertLinkHook) end

------------------------------------------------------------------------
-- Events / slash
------------------------------------------------------------------------
local pending = false
------------------------------------------------------------------------
-- Minimap button (named like a LibDBIcon button so button collectors such as
-- EllesmereUI's "Addon Buttons" pick it up; no libraries needed)
------------------------------------------------------------------------
local mmButton
local QueueRefresh
local function MissingCount()
    local missing, total = 0, 0
    for _, e in ipairs(CombinedItems()) do
        total = total + 1
        if GroupCount(e) < e.need then missing = missing + 1 end
    end
    return missing, total
end

local UpdateTracker, UpdateBuffBar
local function UpdateMinimapButton()
    if UpdateTracker then UpdateTracker() end
    if not mmButton then return end
    local missing, total = MissingCount()
    mmButton.state:SetShown(total > 0)
    mmButton.state:SetTexture(missing == 0 and "Interface\\RaidFrame\\ReadyCheck-Ready" or "Interface\\RaidFrame\\ReadyCheck-NotReady")
end

local function PlaceMinimapButton()
    local angle = math.rad(DB.minimap.pos or 200)
    local w, h = Minimap:GetWidth() or 140, Minimap:GetHeight() or 140
    local r = math.max(58, math.min(w, h) / 2 + 10)
    mmButton:ClearAllPoints()
    mmButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

------------------------------------------------------------------------
-- Compact tracker: a slim, quest-tracker-like window with only the missing items
------------------------------------------------------------------------
local tracker
local T_PAD, T_HEADER_H, T_LINE_H, T_MAX_LINES = 8, 24, 14, 15

local function TrackerFont(fs, size)
    local path, flags
    if skin and skin.GetFont then path, flags = skin.GetFont() end
    if not path then path, flags = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", "" end
    if not fs:SetFont(path, size, flags or "") then
        fs:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size, "")
    end
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0, 1)
end

local function SaveTrackerPos()
    local l, t = tracker:GetLeft(), tracker:GetTop()
    if l and t then DB.tracker.x, DB.tracker.y = l, t end
end

local function TrackerMenu()
    ShowContextMenu(nil, {
        { "|cffffd100Are You Prepared?|r" },
        { DB.tracker.locked and "Unlock" or "Lock", function()
            DB.tracker.locked = not DB.tracker.locked
            if tracker.grip then tracker.grip:SetShown(not DB.tracker.locked) end
        end },
        { (DB.tracker.buffs == false) and "Show buffs" or "Hide buffs", function()
            DB.tracker.buffs = (DB.tracker.buffs == false) and true or false
            UpdateBuffBar()
        end },
        { "Open window", function() frame:Show() end },
        { "Hide tracker", function() DB.tracker.shown = false; UpdateTracker() end },
    })
end

local function CreateTracker()
    tracker = CreateFrame("Frame", "AreYouPreparedTracker", UIParent)
    tracker:SetSize(DB.tracker.w or 230, T_HEADER_H)
    tracker:SetFrameStrata("LOW")
    tracker:SetClampedToScreen(true)
    tracker:SetMovable(true)
    if DB.tracker.x then
        tracker:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", DB.tracker.x, DB.tracker.y)
    else
        tracker:SetPoint("RIGHT", UIParent, "RIGHT", -230, 120)
    end
    tracker.bg = tracker:CreateTexture(nil, "BACKGROUND")
    tracker.bg:SetAllPoints()
    tracker.bg:SetColorTexture(0, 0, 0, 0.5)
    tracker.line = tracker:CreateTexture(nil, "BORDER")
    tracker.line:SetPoint("TOPLEFT")
    tracker.line:SetPoint("TOPRIGHT")
    tracker.line:SetHeight(1)

    local h = CreateFrame("Button", nil, tracker)
    tracker.header = h
    h:SetPoint("TOPLEFT")
    h:SetPoint("TOPRIGHT")
    h:SetHeight(T_HEADER_H)
    h:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    h:RegisterForDrag("LeftButton")
    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    h.text:SetPoint("LEFT", T_PAD, 0)
    h.text:SetText("Prepared")
    h.toggle = CreateFrame("Button", nil, h)
    h.toggle:SetSize(16, T_HEADER_H)
    h.toggle:SetPoint("RIGHT", -T_PAD + 4, 0)
    h.toggle.text = h.toggle:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    h.toggle.text:SetPoint("CENTER", 0, 1)
    h.toggle:SetScript("OnClick", function() DB.tracker.collapsed = not DB.tracker.collapsed; UpdateTracker() end)
    h.count = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    h.count:SetPoint("RIGHT", h.toggle, "LEFT", -4, 0)
    h.count:SetTextColor(1, 1, 1, 0.5)
    h.state = h:CreateTexture(nil, "OVERLAY")
    h.state:SetSize(14, 14)
    h.state:SetPoint("RIGHT", h.count, "LEFT", -4, 0)
    h.text:SetPoint("RIGHT", h.state, "LEFT", -4, 0)
    h.text:SetJustifyH("LEFT")
    h.text:SetWordWrap(false)
    h:SetScript("OnClick", function(_, button)
        if button == "RightButton" then TrackerMenu() else frame:SetShown(not frame:IsShown()) end
    end)
    h:SetScript("OnDragStart", function() if not DB.tracker.locked then tracker:StartMoving() end end)
    h:SetScript("OnDragStop", function() tracker:StopMovingOrSizing(); SaveTrackerPos(); UpdateBuffBar() end)
    h:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Are You Prepared?")
        GameTooltip:AddLine("Click: open / close the window", 1, 1, 1)
        GameTooltip:AddLine("Right-click: options", 1, 1, 1)
        if not DB.tracker.locked then GameTooltip:AddLine("Drag: move", 1, 1, 1) end
        GameTooltip:Show()
    end)
    h:SetScript("OnLeave", GameTooltip_Hide)

    tracker.group = tracker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    tracker.group:SetPoint("TOPLEFT", T_PAD, -T_HEADER_H + 2)
    tracker.group:SetPoint("RIGHT", -T_PAD, 0)
    tracker.group:SetJustifyH("LEFT")
    tracker.group:SetWordWrap(false)
    tracker.group:SetTextColor(1, 0.82, 0)
    tracker.lines = {}
    TrackerFont(h.text, 13)
    TrackerFont(h.toggle.text, 13)
    TrackerFont(h.count, 10)
    TrackerFont(tracker.group, 12)
    -- resize grip (bottom right, hidden while locked): width, and height = how many lines show
    tracker:SetResizable(true)
    if tracker.SetResizeBounds then tracker:SetResizeBounds(150, T_HEADER_H + 16 + T_LINE_H + 6, 600, 800)
    elseif tracker.SetMinResize then tracker:SetMinResize(150, T_HEADER_H + 16 + T_LINE_H + 6); tracker:SetMaxResize(600, 800) end
    local grip = CreateFrame("Button", nil, tracker)
    tracker.grip = grip
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -1, 1)
    grip:SetFrameLevel(tracker:GetFrameLevel() + 5)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetAlpha(0.6)
    grip:SetShown(not DB.tracker.locked)
    grip:SetScript("OnMouseDown", function()
        if DB.tracker.locked then return end
        SaveTrackerPos()
        tracker:ClearAllPoints()
        tracker:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", DB.tracker.x, DB.tracker.y)
        tracker.sizing = true
        tracker:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function()
        if not tracker.sizing then return end
        tracker:StopMovingOrSizing()
        tracker.sizing = false
        DB.tracker.w = math.floor(tracker:GetWidth() + 0.5)
        local lines = math.floor((tracker:GetHeight() - T_HEADER_H - 16 - 6) / T_LINE_H + 0.5)
        DB.tracker.maxLines = math.max(1, math.min(50, lines))
        SaveTrackerPos()
        UpdateTracker()
    end)
    grip:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Drag to resize")
        GameTooltip:AddLine("Height sets how many items are listed.", 1, 1, 1)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", GameTooltip_Hide)
    tracker:EnableMouseWheel(true)
    tracker:SetScript("OnMouseWheel", function(_, delta)
        tracker.scroll = math.max(0, (tracker.scroll or 0) - delta)
        UpdateTracker()
    end)
    tracker.ready = true
end

local function TrackerLine(i)
    local l = tracker.lines[i]
    if l then return l end
    l = CreateFrame("Button", nil, tracker)
    l:SetHeight(T_LINE_H)
    l:SetPoint("TOPLEFT", T_PAD + 4, -(T_HEADER_H + 16) - (i - 1) * T_LINE_H)
    l:SetPoint("RIGHT", -T_PAD, 0)
    l.text = l:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    l.text:SetPoint("LEFT")
    l.text:SetPoint("RIGHT")
    l.text:SetJustifyH("LEFT")
    l.text:SetWordWrap(false)
    TrackerFont(l.text, 10)
    l:SetScript("OnEnter", function(self)
        if not self.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetItemByID(self.itemID)
        GameTooltip:Show()
    end)
    l:SetScript("OnLeave", GameTooltip_Hide)
    l:SetScript("OnClick", function(self)
        if self.itemID and IsModifiedClick("CHATLINK") then
            local _, link = GetItemInfo(self.itemID)
            if link then ChatEdit_InsertLink(link) end
        else
            frame:SetShown(not frame:IsShown())
        end
    end)
    tracker.lines[i] = l
    return l
end

function UpdateTracker()
    if not DB or not DB.tracker then return end
    if not DB.tracker.shown then
        if tracker then tracker:Hide() end
        if UpdateBuffBar then UpdateBuffBar() end
        return
    end
    if not tracker then CreateTracker() end
    if not tracker.ready then return end   -- a failed build would only repeat its error
    EnsureCurrent()
    local ar, ag, ab = 0.05, 0.82, 0.62
    if skin and skin.GetAccentColor then ar, ag, ab = skin.GetAccentColor() end
    tracker.line:SetColorTexture(ar, ag, ab, 0.8)
    local h = tracker.header
    local items = CombinedItems()
    local missing = {}
    for _, e in ipairs(items) do
        local have, bank = GroupCount(e)
        if have < e.need then
            -- show the item of the group you carry most of
            local shown, best = e.id, -1
            for _, id in ipairs(GroupIDs(e)) do
                local c = CountItem(id)
                if c > best then shown, best = id, c end
            end
            missing[#missing + 1] = { id = shown, have = have, need = e.need, bank = bank }
        end
    end
    h.count:SetText(#items > 0 and ((#items - #missing) .. "/" .. #items) or "")
    if #items == 0 then
        h.text:SetText("Are You Prepared?")
        h.text:SetTextColor(1, 1, 1)
    elseif #missing == 0 then
        h.text:SetText("You are prepared!")
        h.text:SetTextColor(0.30, 0.85, 0.39)
    else
        h.text:SetText("You are not prepared!")
        h.text:SetTextColor(1, 0.32, 0.32)
    end
    h.state:SetShown(#items > 0)
    h.state:SetTexture(#missing == 0 and "Interface\\RaidFrame\\ReadyCheck-Ready" or "Interface\\RaidFrame\\ReadyCheck-NotReady")
    local collapsed = DB.tracker.collapsed
    local maxLines = DB.tracker.maxLines or T_MAX_LINES
    h.toggle.text:SetText(collapsed and "+" or "-")
    local sel = SelectedNames()
    tracker.group:SetText(#sel > 0 and table.concat(sel, " + ") or "No list")
    tracker.group:SetShown(not collapsed)
    local n = 0
    if not collapsed then
        if #items > 0 and #missing == 0 then
            n = 0   -- the header already says "You are prepared!"
        else
            table.sort(missing, function(a, b) return (GetItemInfo(a.id) or "") < (GetItemInfo(b.id) or "") end)
            -- scrollable with the mouse wheel when more items are missing than fit
            local total = #missing
            local off = math.max(0, math.min(tracker.scroll or 0, total - maxLines))
            tracker.scroll = off
            for i = 1, math.min(maxLines, total) do
                local m = missing[off + i]
                n = i
                local l = TrackerLine(i)
                l.itemID = m.id
                local name = GetItemInfo(m.id) or ("Item " .. m.id)
                -- only what still has to be fetched; note what the bank covers
                local gap = m.need - m.have
                local fromBank = math.min(gap, m.bank or 0)
                local note = ""
                if fromBank >= gap then note = " |cff888888(bank)|r"
                elseif fromBank > 0 then note = (" |cff888888(%d bank)|r"):format(fromBank) end
                l.text:SetText(("|cffcccccc%d\195\151 %s|r%s"):format(gap, name, note))
                l:Show()
            end
            if total > maxLines then
                n = n + 1
                local l = TrackerLine(n)
                l.itemID = nil
                l.text:SetText(("|cff888888  %d-%d of %d (scroll)|r"):format(off + 1, off + maxLines, total))
                l:Show()
            end
        end
    end
    for i = n + 1, #tracker.lines do tracker.lines[i]:Hide() end
    if tracker.sizing then return end   -- the grip is being dragged
    tracker:SetWidth(DB.tracker.w or 230)
    tracker:SetHeight(collapsed and T_HEADER_H or (T_HEADER_H + 16 + n * T_LINE_H + (n > 0 and 6 or 2)))
    if tracker.grip then tracker.grip:SetShown(not DB.tracker.locked and not collapsed) end
    tracker:Show()
    if UpdateBuffBar then UpdateBuffBar() end
end

------------------------------------------------------------------------
-- Buff bar: under the tracker, one clickable icon per buff item of the shown
-- lists (flask, elixir, buff food, scroll, weapon oil) whose buff is missing.
-- The buttons are secure, so the bar is only rebuilt out of combat and keeps
-- its state from the start of a fight.
------------------------------------------------------------------------
local buffBar, buffButtons, buffInfo = nil, {}, {}
local BB_SIZE, BB_GAP = 28, 4
local scanTip

local function ItemTooltipText(id)
    if C_TooltipInfo and C_TooltipInfo.GetItemByID then
        local ok, data = pcall(C_TooltipInfo.GetItemByID, id)
        if ok and data and data.lines then
            local parts = {}
            for _, line in ipairs(data.lines) do
                if type(line.leftText) == "string" then parts[#parts + 1] = line.leftText end
            end
            if #parts > 1 then return table.concat(parts, "\n") end
        end
    end
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "AreYouPreparedScanTip", UIParent, "GameTooltipTemplate")
    end
    scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    scanTip:ClearLines()
    scanTip:SetItemByID(id)
    local parts = {}
    for i = 1, scanTip:NumLines() or 0 do
        local fs = _G["AreYouPreparedScanTipTextLeft" .. i]
        local t = fs and fs:GetText()
        if t then parts[#parts + 1] = t end
    end
    scanTip:Hide()
    if #parts > 1 then return table.concat(parts, "\n") end
end

-- Known buff items (flasks, elixirs, jujus, weapon oils/stones), used when the
-- tooltip can't be read or parsed. true = buff on the player, "weapon" = weapon.
local KNOWN_BUFF_ITEMS = {
    [13510] = true, [13511] = true, [13512] = true, [13513] = true, [13506] = true,   -- flasks
    [13452] = true, [9187] = true, [9206] = true, [13453] = true, [3825] = true,       -- elixirs
    [13445] = true, [8951] = true, [13454] = true, [21546] = true, [9264] = true,
    [17708] = true, [20007] = true, [9179] = true, [13447] = true, [9088] = true,
    [20004] = true, [20079] = true, [20080] = true, [20081] = true,                   -- troll's blood, Zanza
    [12451] = true, [12460] = true, [12820] = true,                                   -- jujus, firewater
    [8410] = true, [8411] = true, [8412] = true, [8423] = true, [8424] = true,        -- Blasted Lands buffs
    [20749] = "weapon", [20748] = "weapon", [18262] = "weapon", [12404] = "weapon",   -- oils, stones
    [12643] = "weapon", [3829] = "weapon", [3824] = "weapon",
}
-- Localized names from the game itself, so the buff bar works on any client language
local function SpellNameByID(id)
    if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
    if GetSpellInfo then return (GetSpellInfo(id)) end
end
local WELL_FED
local function WellFedName()
    WELL_FED = WELL_FED or SpellNameByID(19705) or "Well Fed"
    return WELL_FED
end
local USE_PREFIX = ((ITEM_SPELL_TRIGGER_ONUSE or "Use:"):lower()):gsub("%s+$", "")
-- duration units (en, de, fr, es, it, pt, ru)
local HOUR_UNITS = { "^hr", "^hour", "^std", "^stund", "^heure", "^hora", "^ora", "^h$", "^ч" }
local MIN_UNITS = { "^min", "^мин" }
local function LongDuration(use)
    for numText, unit in use:gmatch("(%d+)%s*([^%s%d%.,;:%)]+)") do
        local num = tonumber(numText) or 0
        for _, p in ipairs(HOUR_UNITS) do if unit:find(p) then return true end end
        for _, p in ipairs(MIN_UNITS) do if unit:find(p) and num >= 10 then return true end end
    end
    return false
end

-- What buff an item gives: { spellID, name, food, weapon }, false for no buff,
-- nil while the item data is still loading (asked again later).
local function BuffInfo(id)
    local c = buffInfo[id]
    if c ~= nil then return c end
    local spellName, spellID
    if C_Item and C_Item.GetItemSpell then spellName, spellID = C_Item.GetItemSpell(id)
    elseif GetItemSpell then spellName, spellID = GetItemSpell(id) end
    if not GetItemInfo(id) then return nil end
    if not spellName then buffInfo[id] = false; return false end
    -- 1) your own choice or what AYP learned when you used the item, 2) the known list
    local override = DB.buffItems and DB.buffItems[id]
    if override == false then buffInfo[id] = false; return false end
    local kind = override or KNOWN_BUFF_ITEMS[id]
    if kind then
        local info = { spellID = spellID, name = spellName, weapon = kind == "weapon" or nil, food = kind == "food" or nil }
        buffInfo[id] = info
        return info
    end
    -- 3) last resort: the tooltip. Food is found by the game's own (localized)
    -- "Well Fed" name; durations by number + unit.
    local text = ItemTooltipText(id)
    if not text then return nil end
    local low = text:lower()
    local info = false
    local wellFed = WellFedName():lower()
    if low:find(wellFed, 1, true) or low:find("well fed", 1, true) then
        info = { spellID = spellID, name = spellName, food = true }
    else
        -- a lasting buff: the Use: text names a duration of 10+ minutes
        -- ("for 1 hr.", "Lasts 30 minutes.", "für 1 Std.", ...)
        local _, e = low:find(USE_PREFIX, 1, true)
        if not e then _, e = low:find("use:", 1, true) end
        local use = e and low:sub(e + 1)
        if use and not (use:find("unfold", 1, true) or use:find("summon", 1, true)) and LongDuration(use) then
            local weapon = use:find("weapon", 1, true) or use:find("waffe", 1, true)
            info = { spellID = spellID, name = spellName, weapon = weapon and true or nil }
        end
    end
    buffInfo[id] = info
    return info
end

local function AuraRemaining(a)
    if type(a) ~= "table" then return true end
    local ok, left = pcall(function()
        if a.expirationTime and a.expirationTime > 0 then return a.expirationTime - GetTime() end
    end)
    if ok and left then return left end
    return true
end

local function AuraByName(name)
    if not name then return nil end
    if C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName then
        local ok, a = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", name, "HELPFUL")
        if ok and a then return AuraRemaining(a) end
    end
    if AuraUtil and AuraUtil.FindAuraByName then
        local ok, a = pcall(AuraUtil.FindAuraByName, name, "player", "HELPFUL")
        if ok and a then return true end
    end
end

-- true when the buff is up and not about to run out
local function BuffActive(info)
    local left
    if info.weapon then
        local hasMH, mhExp = GetWeaponEnchantInfo()
        if not hasMH then return false end
        left = (mhExp or 0) / 1000
    elseif info.food then
        left = AuraByName(WellFedName())
    else
        if info.spellID and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
            local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, info.spellID)
            if ok and a then left = AuraRemaining(a) end
        end
        left = left or AuraByName(info.name)
    end
    if left == true then return true end
    return type(left) == "number" and left > 60
end

local function MissingBuffs()
    local out, seen = {}, {}
    for _, e in ipairs(CombinedItems()) do
        local ids, info = GroupIDs(e), nil
        for _, id in ipairs(ids) do
            local bi = BuffInfo(id)
            if bi then info = info or bi end
        end
        if info then   -- Need 0 items stay on the buff bar (Ecki's wish)
            local active = false
            for _, id in ipairs(ids) do
                local bi = BuffInfo(id)
                if bi and BuffActive(bi) then active = true; break end
            end
            -- one icon per buff slot: all Well Fed foods share one, so do weapon oils
            local key = info.food and "food" or info.weapon and "weapon" or (info.spellID or info.name)
            if not active then
                -- only items you carry: no icon when the item (and its alternatives) is not in your bags
                local use, best = nil, 0
                for _, id in ipairs(ids) do
                    local c = CountItem(id)
                    if BuffInfo(id) and c > best then use, best = id, c end
                end
                local m = { id = use or e.id, count = best, weapon = info.weapon }
                local prev = seen[key]
                if best == 0 then
                    -- nothing in the bags: leave it off the bar
                elseif not prev then
                    out[#out + 1] = m
                    seen[key] = #out
                elseif out[prev].count == 0 and best > 0 then
                    out[prev] = m   -- rather one you carry
                end
            end
        end
    end
    return out
end

local function BuffButton(i)
    local b = buffButtons[i]
    if b then return b end
    b = CreateFrame("Button", "AreYouPreparedBuffButton" .. i, buffBar, "SecureActionButtonTemplate")
    b:SetSize(BB_SIZE, BB_SIZE)
    b:RegisterForClicks("AnyUp", "AnyDown")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    FlatBorder(b, 0, 0, 0, 1)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.count:SetPoint("BOTTOMRIGHT", -1, 2)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        if self.itemID then GameTooltip:SetItemByID(self.itemID) end
        GameTooltip:AddLine(self.usable and "Click: use" or "None in your bags", 0.05, 0.82, 0.62)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    buffButtons[i] = b
    return b
end

-- Learning: when you use an item from your lists, check a moment later whether it
-- gave a long buff (10+ min) or a weapon enchant, and remember it (any language).
local function ItemSpellID(id)
    local _, sid
    if C_Item and C_Item.GetItemSpell then _, sid = C_Item.GetItemSpell(id)
    elseif GetItemSpell then _, sid = GetItemSpell(id) end
    return sid
end
-- End time of the main-hand enchant, snapshotted when a cast starts, so learning
-- only calls an item "weapon" if it really renewed the enchant (eating food or
-- drinking a potion while an oil is on the weapon must not count).
local function MainHandEnd()
    local hasMH, mhExp = GetWeaponEnchantInfo()
    if not hasMH then return 0 end
    return GetTime() + (mhExp or 0) / 1000
end
local mhSnapshot
local function LearnFromCast(spellID)
    for _, e in ipairs(CombinedItems()) do
        for _, id in ipairs(GroupIDs(e)) do
            local known = (DB.buffItems and DB.buffItems[id] ~= nil) or KNOWN_BUFF_ITEMS[id]
            if not known and ItemSpellID(id) == spellID then
                local before = mhSnapshot
                C_Timer.After(1.5, function()
                    local kind
                    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
                        local ok, long = pcall(function()
                            local a = C_UnitAuras.GetPlayerAuraBySpellID(spellID)
                            return a and (a.duration or 0) >= 600
                        end)
                        if ok and long then kind = true end
                    end
                    if not kind and before then
                        local hasMH, mhExp = GetWeaponEnchantInfo()
                        if hasMH and (mhExp or 0) >= 590000 and MainHandEnd() > before + 120 then kind = "weapon" end
                    end
                    if kind then
                        DB.buffItems = DB.buffItems or {}
                        DB.buffItems[id] = kind
                        buffInfo[id] = nil
                        if DB.debug then Print("Learned buff item: " .. ItemName(id)) end
                        UpdateBuffBar()
                    end
                end)
                return
            end
        end
    end
end

-- Row menu entry: put an item on the buff bar or keep it off
BuffMenuEntry = function(entry)
    local id = entry.id
    if not ItemSpellID(id) then return nil end
    local on = BuffInfo(id) and true or false
    return { on and "Hide from buff bar" or "Show on buff bar", function()
        DB.buffItems = DB.buffItems or {}
        DB.buffItems[id] = not on
        buffInfo[id] = nil
        UpdateBuffBar()
    end }
end

local bbPending = false
function UpdateBuffBar()
    if not DB or not DB.tracker then return end
    if InCombatLockdown() then bbPending = true; return end
    bbPending = false
    if not buffBar then
        buffBar = CreateFrame("Frame", "AreYouPreparedBuffBar", UIParent)
        buffBar:SetSize(1, BB_SIZE)
        buffBar:SetFrameStrata("MEDIUM")
    end
    local show = DB.tracker.shown and DB.tracker.buffs ~= false and tracker and tracker:IsShown()
    local list = show and MissingBuffs() or {}
    if #list == 0 then buffBar:Hide(); return end
    local width = DB.tracker.w or 230
    local perRow = math.max(1, math.floor((width + BB_GAP) / (BB_SIZE + BB_GAP)))
    -- items with charges (e.g. Wizard Oil): with several in the bags, use the one with
    -- the fewest charges left. Charges come from the tooltip ("3 Charges", any language).
    local chargePats = {}
    do
        local fmt = ITEM_SPELL_CHARGES or "%d Charges"
        local function add(t)
            t = t:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%d", "(%%d+)")
            chargePats[#chargePats + 1] = "^" .. t .. "$"
        end
        if fmt:find("|4") then
            add((fmt:gsub("|4([^:]-):([^;]-);", "%1")))
            add((fmt:gsub("|4([^:]-):([^;]-);", "%2")))
        else
            add(fmt)
        end
    end
    local function ChargesIn(text)
        if type(text) ~= "string" then return nil end
        text = strtrim((text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")))
        for _, pat in ipairs(chargePats) do
            local n = text:match(pat)
            if n then return tonumber(n) end
        end
    end
    local scanTip
    local function SlotCharges(bag, slot)
        -- 1) some clients report charges as a negative stack count
        local info = C_Container and C_Container.GetContainerItemInfo and C_Container.GetContainerItemInfo(bag, slot)
        local cnt = type(info) == "table" and info.stackCount
        if type(cnt) == "number" and cnt < 0 then return -cnt end
        -- 2) tooltip data
        if C_TooltipInfo and C_TooltipInfo.GetBagItem then
            local ok, data = pcall(C_TooltipInfo.GetBagItem, bag, slot)
            if ok and data and data.lines then
                for _, line in ipairs(data.lines) do
                    local n = ChargesIn(line.leftText)
                    if n then return n end
                end
            end
        end
        -- 3) hidden tooltip, read line by line
        if not scanTip then
            scanTip = CreateFrame("GameTooltip", "AreYouPreparedScanTip", UIParent, "GameTooltipTemplate")
        end
        scanTip:SetOwner(UIParent, "ANCHOR_NONE")
        scanTip:ClearLines()
        if scanTip.SetBagItem then pcall(scanTip.SetBagItem, scanTip, bag, slot) end
        for i = 1, (scanTip:NumLines() or 0) do
            local fs = _G["AreYouPreparedScanTipTextLeft" .. i]
            local n = fs and ChargesIn(fs:GetText())
            if n then scanTip:Hide(); return n end
        end
        scanTip:Hide()
    end
    local function FewestChargesSlot(id)
        local best, bestBag, bestSlot, found = nil, nil, nil, 0
        for _, bag in ipairs(CarriedBags()) do
            local ok, n = pcall(GetNumSlots, bag)
            for slot = 1, (ok and n or 0) do
                if GetSlotItemID(bag, slot) == id then
                    found = found + 1
                    local c = SlotCharges(bag, slot)
                    if DB.debug then Print(("Charges: item %d in bag %d slot %d = %s"):format(id, bag, slot, tostring(c))) end
                    if c and (not best or c < best) then best, bestBag, bestSlot = c, bag, slot end
                end
            end
        end
        if found > 1 and bestBag then return bestBag .. " " .. bestSlot end
    end
    for i, m in ipairs(list) do
        local b = BuffButton(i)
        b.itemID, b.usable = m.id, m.count > 0
        b.icon:SetTexture(C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(m.id) or GetItemIcon(m.id))
        b.icon:SetDesaturated(not b.usable)
        b.count:SetText(m.count > 1 and m.count or "")
        if b.usable then
            b:SetAttribute("type", "item")
            b:SetAttribute("item", FewestChargesSlot(m.id) or ("item:" .. m.id))
            b:SetAttribute("target-slot", m.weapon and 16 or nil)
        else
            b:SetAttribute("type", nil)
        end
        b:ClearAllPoints()
        local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
        b:SetPoint("TOPLEFT", buffBar, "TOPLEFT", col * (BB_SIZE + BB_GAP), -row * (BB_SIZE + BB_GAP))
        b:Show()
    end
    for i = #list + 1, #buffButtons do buffButtons[i]:Hide() end
    local rows = math.ceil(#list / perRow)
    buffBar:SetSize(width, rows * BB_SIZE + (rows - 1) * BB_GAP)
    -- fixed screen spot (not anchored to the tracker, which may change in combat)
    buffBar:ClearAllPoints()
    local l, bottom = tracker:GetLeft(), tracker:GetBottom()
    if l and bottom then
        buffBar:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, bottom - 4)
    else
        buffBar:SetPoint("TOPLEFT", tracker, "BOTTOMLEFT", 0, -4)
    end
    buffBar:Show()
end

local bbEv = CreateFrame("Frame")
bbEv:RegisterEvent("PLAYER_REGEN_ENABLED")
bbEv:RegisterEvent("PLAYER_ENTERING_WORLD")
bbEv:RegisterUnitEvent("UNIT_AURA", "player")
bbEv:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
bbEv:RegisterEvent("BAG_UPDATE_DELAYED")   -- a used charge can change which stack to use
bbEv:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
bbEv:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
bbEv:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
bbEv:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
local bbQueued = false
bbEv:SetScript("OnEvent", function(_, event, _, _, spellID)
    if event == "UNIT_SPELLCAST_SENT" or event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
        local ok, e = pcall(MainHandEnd)
        mhSnapshot = ok and e or nil
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if DB and type(spellID) == "number" then pcall(LearnFromCast, spellID) end
        return
    end
    if bbQueued then return end
    bbQueued = true
    C_Timer.After(event == "PLAYER_ENTERING_WORLD" and 2 or 0.3, function()
        bbQueued = false
        UpdateBuffBar()
    end)
end)

local function ToggleTracker()
    DB.tracker.shown = not DB.tracker.shown
    UpdateTracker()
    Print("Tracker " .. (DB.tracker.shown and "shown" or "hidden") .. ".")
end

local function CreateMinimapButton()
    if not Minimap then return end
    DB.minimap = DB.minimap or {}
    local b = CreateFrame("Button", "LibDBIcon10_AreYouPrepared", Minimap)
    mmButton = b
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(24, 24)
    bg:SetPoint("CENTER")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    b.background = bg
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(20, 20)
    b.icon:SetPoint("CENTER")
    b.icon:SetTexture("Interface\\AddOns\\AreYouPrepared\\Media\\minimap")
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    b.overlay = border
    -- small ready/not-ready badge in the corner
    b.state = b:CreateTexture(nil, "OVERLAY", nil, 7)
    b.state:SetSize(12, 12)
    b.state:SetPoint("BOTTOMRIGHT", b.icon, "BOTTOMRIGHT", 3, -3)
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    b:SetScript("OnClick", function(_, button)
        if button == "LeftButton" and IsShiftKeyDown() then
            ToggleTracker()
        elseif button == "RightButton" then
            DB.hideReady = not DB.hideReady
            if frame.moToggle then frame.moToggle.mark:SetShown(DB.hideReady) end
            Refresh()
        else
            frame:SetShown(not frame:IsShown())
        end
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Are You Prepared?")
        EnsureCurrent()
        local missing, total = MissingCount()
        local names = table.concat(SelectedNames(), " + ")
        if total == 0 then
            GameTooltip:AddLine(names ~= "" and (names .. ": empty") or "No list yet", 0.7, 0.7, 0.7)
        elseif missing == 0 then
            GameTooltip:AddLine(names .. ": everything stocked", 0.30, 0.85, 0.39)
        else
            GameTooltip:AddLine(("%s: %d of %d missing"):format(names, missing, total), 1, 0.3, 0.3)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Left-click: open / close", 1, 1, 1)
        GameTooltip:AddLine("Right-click: toggle Missing only", 1, 1, 1)
        GameTooltip:AddLine("Shift-click: show / hide the tracker", 1, 1, 1)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    -- drag around the minimap edge (only matters when no button collector grabs it)
    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            DB.minimap.pos = math.deg((math.atan2 or math.atan)(cy / scale - my, cx / scale - mx))
            PlaceMinimapButton()
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    frame.onRefresh = UpdateMinimapButton
    PlaceMinimapButton()
    b:SetShown(not DB.minimap.hide)
    UpdateMinimapButton()
end

------------------------------------------------------------------------
-- Bank: pull missing items into the bags / Merchant: buy missing items
------------------------------------------------------------------------
local bankOpen, merchantOpen = false, false
local function SlotInfo(bag, slot)
    local a, b, c = GetSlotInfo(bag, slot)
    if type(a) == "table" then return a.stackCount or 1, a.isLocked end
    return b or 1, c
end
local function BankBags()
    -- Forever (modern client) uses CharacterBankTab_N container IDs for the bank and
    -- its bag slots; older clients use BANK_CONTAINER (-1) plus bags 5..11. Scan all.
    local bags, seen = {}, {}
    local skip = { [_G.KEYRING_CONTAINER or -2] = true }
    for b = 0, (NUM_BAG_SLOTS or 4) do skip[b] = true end
    local BI = Enum and Enum.BagIndex
    if BI and BI.ReagentBag then skip[BI.ReagentBag] = true end
    local function add(b)
        if b and not seen[b] and not skip[b] then seen[b] = true; bags[#bags + 1] = b end
    end
    if BI then
        for i = 1, 9 do add(BI["CharacterBankTab_" .. i]) end
        add(BI.Bank)
    end
    add(_G.BANK_CONTAINER or -1)
    local first = (NUM_BAG_SLOTS or 4) + 1
    for b = first, first + (NUM_BANKBAGSLOTS or 7) - 1 do add(b) end
    if BI then
        for i = 1, 9 do add(BI["AccountBankTab_" .. i]) end
    end
    return bags
end
local function FreeBagSlot()
    local getFree = (C_Container and C_Container.GetContainerFreeSlots) or _G.GetContainerFreeSlots
    local getFamily = (C_Container and C_Container.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local free = getFree and getFree(bag)
        local _, family = getFamily(bag)
        if free and free[1] and (family or 0) == 0 then return bag, free[1] end
    end
end

-- What is missing from the bags, per item (combined view)
local function MissingFromBags()
    local out = {}
    for _, e in ipairs(CombinedItems()) do
        local have, bank = GroupCount(e)
        if have < e.need then
            local set = {}
            for _, id in ipairs(GroupIDs(e)) do set[id] = true end
            out[#out + 1] = { id = e.id, set = set, missing = e.need - have, bank = bank }
        end
    end
    return out
end

local function BankPlan()
    local plan, total = {}, 0
    for _, m in ipairs(MissingFromBags()) do
        local remaining = m.missing
        for _, bag in ipairs(BankBags()) do
            local ok, n = pcall(GetNumSlots, bag)
            if ok and n and n > 0 then
                for slot = 1, n do
                    if remaining <= 0 then break end
                    local sid = GetSlotItemID(bag, slot)
                    if sid and m.set[sid] then
                        local cnt = SlotInfo(bag, slot)
                        local take = math.min(cnt, remaining)
                        plan[#plan + 1] = { bag = bag, slot = slot, take = take, whole = take >= cnt, id = sid }
                        remaining = remaining - take
                        total = total + take
                    end
                end
            end
        end
    end
    return plan, total
end

local function RunQueue(steps, done)
    local i = 0
    local function nextStep()
        i = i + 1
        if i > #steps then if done then done() end; return end
        steps[i]()
        C_Timer.After(0.25, nextStep)
    end
    nextStep()
end

-- Fast bank moves (Withdraw/Deposit): each pass moves every whole stack at once, then
-- waits until the server has unlocked all slots and plans again from what is really
-- left. Moves that failed (e.g. two stacks aimed at the same slot) simply come back in
-- the next pass. Splits need the cursor and a free slot, so only one per pass.
-- planFn() -> plan, total; move(mv) does one move; finish(left) runs at the end.
local FastMove = function(planFn, move, ok, finish)
    local passes, stall, lastTotal = 0, 0, nil
    local function AnyLocked()
        for _, list in ipairs({ CarriedBags(), BankBags() }) do
            for _, bag in ipairs(list) do
                local okN, n = pcall(GetNumSlots, bag)
                for slot = 1, (okN and n or 0) do
                    if GetSlotItemID(bag, slot) and select(2, SlotInfo(bag, slot)) then return true end
                end
            end
        end
        return false
    end
    local pass
    local function waitUnlocked(t)
        if t > 2 or not AnyLocked() then C_Timer.After(0.15, pass); return end
        C_Timer.After(0.05, function() waitUnlocked(t + 0.05) end)
    end
    function pass()
        if not ok() then finish(nil); return end
        local plan, total = planFn()
        if #plan == 0 then finish(0); return end
        if total == lastTotal then stall = stall + 1 else stall = 0 end
        lastTotal = total
        passes = passes + 1
        if stall >= 2 or passes > 60 then finish(total); return end
        if CursorHasItem and CursorHasItem() then ClearCursor() end
        local moved = false
        for _, mv in ipairs(plan) do
            if mv.whole ~= false and not select(2, SlotInfo(mv.bag, mv.slot)) then move(mv); moved = true end
        end
        if not moved then
            for _, mv in ipairs(plan) do
                if mv.whole == false and not select(2, SlotInfo(mv.bag, mv.slot)) then move(mv); break end
            end
        end
        C_Timer.After(0.1, function() waitUnlocked(0) end)
    end
    pass()
end

local function TakeFromBank()
    local plan, total = BankPlan()
    if DB.debug then
        local ids = {}
        for _, b in ipairs(BankBags()) do
            local ok, n = pcall(GetNumSlots, b)
            ids[#ids + 1] = b .. "(" .. tostring(ok and n or "?") .. ")"
        end
        Print("Bank containers: " .. table.concat(ids, " "))
        for _, mv in ipairs(plan) do Print(("  %s x%d from bag %s slot %d%s"):format(ItemName(mv.id), mv.take, mv.bag, mv.slot, mv.whole and "" or " (split)")) end
    end
    if #plan == 0 then Print("Nothing missing that is in the bank."); return end
    Print(("Taking %d item(s) from the bank..."):format(total))
    FastMove(BankPlan, function(mv)
        if mv.whole then
            C_Container.UseContainerItem(mv.bag, mv.slot)
        else
            local fb, fs = FreeBagSlot()
            if not fb then return end
            C_Container.SplitContainerItem(mv.bag, mv.slot, mv.take)
            C_Container.PickupContainerItem(fb, fs)
        end
    end, function() return bankOpen end, function(left)
        if left and left > 0 then Print(("%d item(s) couldn't be taken from the bank (bags full?)."):format(left)) end
        QueueRefresh()
    end)
end

local function MerchantItem(i)
    local id = GetMerchantItemID and GetMerchantItemID(i)
    if not id then
        local link = GetMerchantItemLink(i)
        id = link and tonumber(link:match("item:(%d+)"))
    end
    local price, lot, avail, ext, purchasable
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local t = C_MerchantFrame.GetItemInfo(i)
        if t then price, lot, avail, ext, purchasable = t.price, t.stackCount, t.numAvailable, t.hasExtendedCost, t.isPurchasable end
    end
    if price == nil and GetMerchantItemInfo then
        local _, _, p, q, a, pu, _, e = GetMerchantItemInfo(i)
        price, lot, avail, ext, purchasable = p, q, a, e, pu
    end
    return id, price or 0, math.max(1, lot or 1), avail or -1, ext, purchasable ~= false
end

-- Buys what is missing after counting bags + bank (bank items are not bought again)
local function MerchantPlan()
    -- each missing group buys its cheapest substitute this vendor sells
    local byID, groups = {}, {}
    for _, m in ipairs(MissingFromBags()) do
        local buy = m.missing - m.bank
        if buy > 0 then
            local g = { need = buy }
            groups[#groups + 1] = g
            for id in pairs(m.set) do byID[id] = g end
        end
    end
    for i = 1, (GetMerchantNumItems() or 0) do
        local id, price, lot, avail, ext, ok = MerchantItem(i)
        local g = id and byID[id]
        if g and ok and not ext and avail ~= 0 then
            local unit = price / lot
            if not g.best or unit < g.best.unit then
                g.best = { index = i, id = id, price = price, lot = lot, avail = avail, unit = unit }
            end
        end
    end
    local plan, cost = {}, 0
    for _, g in ipairs(groups) do
        local b = g.best
        if b then
            local lots = math.ceil(g.need / b.lot)
            if b.avail and b.avail >= 0 then lots = math.min(lots, b.avail) end
            if lots > 0 then
                plan[#plan + 1] = { index = b.index, id = b.id, lots = lots, lot = b.lot, count = lots * b.lot }
                cost = cost + lots * b.price
            end
        end
    end
    return plan, cost
end

local function BuyFromVendor()
    local plan, cost = MerchantPlan()
    if #plan == 0 then Print("This vendor sells nothing that is missing."); return end
    if cost > GetMoney() then Print("Not enough gold (" .. Money(cost) .. " needed)."); return end
    local steps = {}
    for _, p in ipairs(plan) do
        if p.lot > 1 then
            for _ = 1, p.lots do steps[#steps + 1] = function() BuyMerchantItem(p.index) end end
        else
            local maxStack = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(p.index)) or 20
            local left = p.count
            while left > 0 do
                local n = math.min(left, math.max(1, maxStack))
                steps[#steps + 1] = function() BuyMerchantItem(p.index, n) end
                left = left - n
            end
        end
    end
    RunQueue(steps, function() QueueRefresh() end)
end

-- Stash: put everything of the shown lists (alternatives too) from the bags into the bank
local function StashPlan()
    local want = {}
    for _, e in ipairs(CombinedItems()) do
        for _, id in ipairs(GroupIDs(e)) do want[id] = true end
    end
    local plan, total = {}, 0
    for _, bag in ipairs(CarriedBags()) do
        local ok, n = pcall(GetNumSlots, bag)
        for slot = 1, (ok and n or 0) do
            local id = GetSlotItemID(bag, slot)
            if id and want[id] then
                local cnt = SlotInfo(bag, slot)
                plan[#plan + 1] = { bag = bag, slot = slot, id = id, count = cnt }
                total = total + cnt
            end
        end
    end
    return plan, total
end

local function StashInBank()
    if not bankOpen then return end
    local plan, total = StashPlan()
    if #plan == 0 then Print("Nothing from the shown lists is in your bags."); return end
    Print(("Depositing %d item(s) in the bank..."):format(total))
    -- right-click with the bank open moves the stack into the bank (stacks up first)
    FastMove(StashPlan, function(mv)
        if GetSlotItemID(mv.bag, mv.slot) == mv.id then C_Container.UseContainerItem(mv.bag, mv.slot) end
    end, function() return bankOpen end, function(left)
        if left and left > 0 then Print(("%d item(s) didn't fit into the bank."):format(left)) end
        QueueRefresh()
    end)
end

-- Mail: attach the shown lists' items to the mail being written (max 12 attachments)
local mailOpen = false
-- TSM's mail window: TSM picks up every item attached to the (hidden) Blizzard
-- send mail, lists it on its Send tab and clears the slot again.
local function TSMMailOpen()
    if not (TSM_API and TSM_API.IsUIVisible) then return false end
    local ok, v = pcall(TSM_API.IsUIVisible, "MAILING")
    return ok and v or false
end
local function SendTabOpen()
    return (SendMailFrame and SendMailFrame:IsVisible()) or TSMMailOpen()
end
local function FreeAttachSlots()
    local max = ATTACHMENTS_MAX_SEND or 12
    if TSMMailOpen() then return max, max end   -- TSM keeps its own list; it warns when full
    local free = 0
    for i = 1, max do
        if not (GetSendMailItem and GetSendMailItem(i)) then free = free + 1 end
    end
    return free, max
end
local function AttachToMail()
    if not mailOpen then return end
    if not SendTabOpen() then Print("Open the Send Mail tab first."); return end
    local plan = StashPlan()
    if #plan == 0 then Print("Nothing from the shown lists is in your bags."); return end
    local free = FreeAttachSlots()
    if free == 0 then Print("This mail has no free attachment slots."); return end
    local steps, n = {}, 0
    for _, mv in ipairs(plan) do
        if n >= free then break end
        n = n + 1
        steps[#steps + 1] = function()
            if not (mailOpen and SendTabOpen()) then return end
            if CursorHasItem and CursorHasItem() then ClearCursor() end
            -- right-click with the Send Mail tab open attaches the stack
            if GetSlotItemID(mv.bag, mv.slot) == mv.id then C_Container.UseContainerItem(mv.bag, mv.slot) end
        end
    end
    Print(("Attaching %d stack(s)%s%s. Enter a recipient and send."):format(n, TSMMailOpen() and " to TSM's Send tab" or "",
        #plan > n and (" (%d more don't fit, send them in a second mail)"):format(#plan - n) or ""))
    -- one stack at a time, but go on as soon as the client has taken it (its bag slot is
    -- locked or empty, or the mail's attachments changed); never wait longer than before
    local i = 0
    local function attachedCount()
        local c = 0
        for k = 1, (ATTACHMENTS_MAX_SEND or 12) do if GetSendMailItem and GetSendMailItem(k) then c = c + 1 end end
        return c
    end
    local function nextStep()
        i = i + 1
        if i > #steps then QueueRefresh(); return end
        local mv = plan[i]
        local had = attachedCount()
        steps[i]()
        local waited = 0
        local function wait()
            waited = waited + 0.05
            local locked = select(2, SlotInfo(mv.bag, mv.slot))
            local taken = locked or GetSlotItemID(mv.bag, mv.slot) ~= mv.id or attachedCount() ~= had
            if (taken and waited >= 0.1) or waited >= 0.25 then nextStep() else C_Timer.After(0.05, wait) end
        end
        C_Timer.After(0.05, wait)
    end
    nextStep()
end

local function StashTooltip(self)
    if self.mode == "mail" then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Attach (add to this mail)")
        local plan = StashPlan()
        local free, max = FreeAttachSlots()
        for i = 1, math.min(#plan, free) do
            local mv = plan[i]
            GameTooltip:AddDoubleLine(ItemName(mv.id), mv.count, 1, 1, 1, 1, 1, 1)
        end
        if #plan == 0 then GameTooltip:AddLine("Nothing from the shown lists is in your bags.", 0.7, 0.7, 0.7)
        elseif #plan > free then GameTooltip:AddLine(("%d more stack(s) need another mail (%d attachments max)."):format(#plan - free, max), 1, 0.6, 0.3, true) end
        if not SendTabOpen() then GameTooltip:AddLine("Open the Send Mail tab first.", 1, 0.3, 0.3)
        elseif TSMMailOpen() then GameTooltip:AddLine("TSM: works on TSM's Send tab.", 0.6, 0.6, 0.6) end
        GameTooltip:Show()
        return
    end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Deposit (put into the bank)")
    local plan, total = StashPlan()
    local per, order = {}, {}
    for _, mv in ipairs(plan) do
        if not per[mv.id] then per[mv.id] = 0; order[#order + 1] = mv.id end
        per[mv.id] = per[mv.id] + mv.count
    end
    for _, id in ipairs(order) do GameTooltip:AddDoubleLine(ItemName(id), per[id], 1, 1, 1, 1, 1, 1) end
    if total == 0 then GameTooltip:AddLine("Nothing from the shown lists is in your bags.", 0.7, 0.7, 0.7) end
    GameTooltip:Show()
end

------------------------------------------------------------------------
-- Auction House restock: buys what's missing, cheapest first, one confirmation per item
------------------------------------------------------------------------
local AH = {}   -- restock API: AH.Start, AH.Tooltip, AH.IsOpen
;(function()   -- own function scope: the main chunk is at Lua's 200-locals limit
local ahOpen = false
AH.IsOpen = function() return ahOpen or AuctionHouseOpen() end   -- also after a /reload at the AH
local rs, rsWin            -- running restock, its window
local CAH = C_AuctionHouse

-- usual price to compare against: TSM market value, else Auctionator, else what you last paid
local function UsualPrice(id)
    if TSM_API and TSM_API.GetCustomPriceValue then
        local ok, v = pcall(TSM_API.GetCustomPriceValue, "DBMarket", "i:" .. id)
        if ok and v and v > 0 then return v, "TSM market value" end
    end
    if Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
        local ok, v = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "AreYouPrepared", id)
        if ok and v and v > 0 then return v, "Auctionator" end
    end
    local p = DB.paid and DB.paid[id]
    if p and p.unit then return p.unit, "You last paid" end
end

-- bought items come by mail: count them as on the way until they show up in bags or bank
local onTheWay = {}
local GIC = (C_Item and C_Item.GetItemCount) or GetItemCount
local function Owned(id) return (GIC and GIC(id, true)) or 0 end
local function OnTheWay(id)
    local p = onTheWay[id]
    if not p then return 0 end
    local left = p.qty - (Owned(id) - p.base)
    if left <= 0 then onTheWay[id] = nil; return 0 end
    return left
end

-- what a vendor charges: TSM's vendor buy price, else prices recorded at vendors you visited
AH.RecordVendor = function()
    DB.vendorBuy = DB.vendorBuy or {}
    for i = 1, (GetMerchantNumItems and GetMerchantNumItems() or 0) do
        local id, price, lot, _, ext, ok = MerchantItem(i)
        if id and ok and not ext and price and price > 0 then
            DB.vendorBuy[id] = math.floor(price / lot + 0.5)
        end
    end
end
local function VendorPrice(id)
    if TSM_API and TSM_API.GetCustomPriceValue then
        local ok, v = pcall(TSM_API.GetCustomPriceValue, "VendorBuy", "i:" .. id)
        if ok and v and v > 0 then return v end
    end
    return DB.vendorBuy and DB.vendorBuy[id]
end

local function RememberPaid(id, qty, total)
    if not (id and qty and qty > 0 and total) then return end
    DB.paid = DB.paid or {}
    DB.paid[id] = { unit = math.floor(total / qty + 0.5), t = time and time() or nil }
    local p = onTheWay[id]
    if p then p.qty = OnTheWay(id) + qty; p.base = Owned(id)
    else onTheWay[id] = { qty = qty, base = Owned(id) } end
end

-- can't be bought at the auction house: bind on pickup, quest items, and soulbound
-- conjured warlock items (Soul Shard, Healthstones)
local NOT_ON_AH = { [6265] = true, [5509] = true, [5510] = true, [5511] = true, [5512] = true,
    [9421] = true, [19004] = true, [19005] = true, [19006] = true, [19007] = true, [19008] = true,
    [19009] = true, [19010] = true, [19011] = true, [19012] = true, [19013] = true }
local function Buyable(id)
    if NOT_ON_AH[id] then return false end
    local bind = select(14, GetItemInfo(id))
    return bind ~= 1 and bind ~= 4   -- 1 = bind on pickup, 4 = quest item
end

local function RestockPlan()
    local queue = {}
    for _, m in ipairs(MissingFromBags()) do
        local buy = m.missing - m.bank
        for id in pairs(m.set) do buy = buy - OnTheWay(id) end
        local ids = {}
        if Buyable(m.id) then ids[1] = m.id end
        for id in pairs(m.set) do if id ~= m.id and Buyable(id) then ids[#ids + 1] = id end end
        if buy > 0 and #ids > 0 then
            queue[#queue + 1] = { ids = ids, want = buy, main = ids[1] }
        end
    end
    return queue
end

-- what `want` units cost from the current search results (own auctions skipped)
local function ReadOffer(id, want)
    local n = CAH.GetNumCommoditySearchResults and CAH.GetNumCommoditySearchResults(id) or 0
    if n > 0 then
        local got, cost = 0, 0
        for i = 1, n do
            local r = CAH.GetCommoditySearchResultInfo(id, i)
            if r and r.unitPrice then
                local q = (r.quantity or 0) - (r.numOwnerItems or 0)
                if q > 0 then
                    local take = math.min(q, want - got)
                    got, cost = got + take, cost + take * r.unitPrice
                    if got >= want then break end
                end
            end
        end
        if got > 0 then return { id = id, kind = "commodity", qty = got, cost = cost, unit = cost / got } end
        return nil
    end
    local key = CAH.MakeItemKey(id)
    n = CAH.GetNumItemSearchResults and CAH.GetNumItemSearchResults(key) or 0
    local rows = {}
    for i = 1, n do
        local r = CAH.GetItemSearchResultInfo(key, i)
        if r and r.buyoutAmount and r.buyoutAmount > 0 and not r.containsOwnerItem then rows[#rows + 1] = r end
    end
    table.sort(rows, function(a, b) return a.buyoutAmount < b.buyoutAmount end)
    local got, cost = 0, 0
    for _, r in ipairs(rows) do
        local take = math.min(r.quantity or 1, want - got)
        got, cost = got + take, cost + take * r.buyoutAmount
        if got >= want then break end
    end
    if got > 0 then
        return { id = id, kind = "item", qty = got, cost = cost, unit = cost / got,
                 auctionID = rows[1].auctionID, buyout = rows[1].buyoutAmount }
    end
end

local ShowRestock   -- forward

local function FinishRestock(msg)
    if rs then
        if rs.bought > 0 then
            Print(("Restock done: bought %d item(s) for %s. They arrive by mail."):format(rs.bought, Money(rs.spent)))
        elseif msg then Print(msg) end
    end
    rs = nil
    if rsWin then rsWin:Hide() end
    QueueRefresh()
end

local function SearchNext()
    local cur = rs.cur
    cur.si = cur.si + 1
    if cur.si > #cur.ids then
        -- cheapest choice: a full offer first, then the largest one
        local best
        for _, o in ipairs(cur.offers) do
            local full, bfull = o.qty >= cur.want, best and best.qty >= cur.want
            if not best or (full and not bfull) or (full == bfull and (full and o.cost < best.cost
                or (not full and (o.qty > best.qty or (o.qty == best.qty and o.unit < best.unit))))) then
                best = o
            end
        end
        rs.offer, rs.state = best, best and "ready" or "none"
        ShowRestock()
        return
    end
    rs.pending = { id = cur.ids[cur.si], t = GetTime() }
    rs.state = "search"
    ShowRestock()
end

local function NextItem(again)
    if not again then rs.i = rs.i + 1 end
    local cur = rs.queue[rs.i]
    if not cur then FinishRestock("Restock done."); return end
    rs.cur = cur
    cur.si, cur.offers = 0, {}
    rs.offer, rs.newTotal = nil, nil
    if not again then rs.err = nil end
    SearchNext()
end

local function ResultsIn(id)
    if not (rs and rs.pending and rs.pending.id == id) then return end
    rs.pending = nil
    local o = ReadOffer(id, rs.cur.want)
    if o then rs.cur.offers[#rs.cur.offers + 1] = o end
    SearchNext()
end

local function PollSearch()
    local p = rs and rs.pending
    if not p then return end
    if not p.sent then
        if not CAH.IsThrottledMessageSystemReady or CAH.IsThrottledMessageSystemReady() then
            local sorts = { { sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0, reverseSort = false } }
            CAH.SendSearchQuery(CAH.MakeItemKey(p.id), sorts, true)
            p.sent, p.t = true, GetTime()
        elseif GetTime() - p.t > 10 then
            ResultsIn(p.id)   -- the auction house doesn't answer: skip this one
        end
    elseif GetTime() - p.t > 4 then
        ResultsIn(p.id)       -- no event: take what the game already holds
    end
end

local function BuyClicked()
    local o = rs and rs.offer
    if not o then return end
    if rs.state == "confirm" then
        rs.state = "buying"
        CAH.ConfirmCommoditiesPurchase(o.id, o.qty)
        ShowRestock()
        return
    end
    if rs.state ~= "ready" then return end
    if GetMoney() < o.cost then rs.err = "Not enough gold."; ShowRestock(); return end
    rs.state, rs.err = "buying", nil
    if o.kind == "commodity" then
        CAH.StartCommoditiesPurchase(o.id, o.qty)
    else
        CAH.PlaceBid(o.auctionID, o.buyout)
    end
    ShowRestock()
end

local function SkipClicked()
    if rs and rs.state == "confirm" and CAH.CancelCommoditiesPurchase then CAH.CancelCommoditiesPurchase() end
    NextItem()
end

local function StopClicked()
    if rs and rs.state == "confirm" and CAH.CancelCommoditiesPurchase then CAH.CancelCommoditiesPurchase() end
    FinishRestock("Restock stopped.")
end

local function CreateRestockWindow()
    local w = CreateFrame("Frame", "AreYouPreparedRestock", UIParent, "BackdropTemplate")
    rsWin = w
    w:SetSize(320, 192)
    w:SetPoint("CENTER", 0, 120)
    w:SetFrameStrata("FULLSCREEN_DIALOG")
    w:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    w:SetBackdropColor(0.06, 0.06, 0.07, 0.97)
    w:SetBackdropBorderColor(0, 0, 0, 1)
    w:EnableMouse(true)
    w:SetMovable(true)
    w:RegisterForDrag("LeftButton")
    w:SetScript("OnDragStart", w.StartMoving)
    w:SetScript("OnDragStop", w.StopMovingOrSizing)
    w:SetClampedToScreen(true)
    Skin("Panel", w)
    w.title = FS(w, "GameFontNormal")
    w.title:SetPoint("TOP", 0, -10)
    w.icon = w:CreateTexture(nil, "ARTWORK")
    w.icon:SetSize(36, 36)
    w.icon:SetPoint("TOPLEFT", 14, -32)
    w.name = FS(w, "GameFontHighlight")
    w.name:SetPoint("TOPLEFT", w.icon, "TOPRIGHT", 10, -1)
    w.name:SetPoint("RIGHT", -14, 0)
    w.name:SetJustifyH("LEFT")
    w.name:SetWordWrap(false)
    w.price = FS(w, "GameFontHighlightSmall")
    w.price:SetPoint("TOPLEFT", w.name, "BOTTOMLEFT", 0, -5)
    w.price:SetPoint("RIGHT", -14, 0)
    w.price:SetJustifyH("LEFT")
    w.compare = FS(w, "GameFontHighlightSmall")
    w.compare:SetPoint("TOPLEFT", w.icon, "BOTTOMLEFT", 0, -10)
    w.compare:SetPoint("RIGHT", -14, 0)
    w.compare:SetJustifyH("LEFT")
    w.vendor = FS(w, "GameFontHighlightSmall")
    w.vendor:SetPoint("TOPLEFT", w.compare, "BOTTOMLEFT", 0, -4)
    w.vendor:SetPoint("RIGHT", -14, 0)
    w.vendor:SetJustifyH("LEFT")
    w.note = FS(w, "GameFontHighlightSmall")
    w.note:SetPoint("TOPLEFT", w.vendor, "BOTTOMLEFT", 0, -6)
    w.note:SetPoint("RIGHT", -14, 0)
    w.note:SetJustifyH("LEFT")
    w.buy = MakeButton(w, "Buy", 110)
    w.buy:SetPoint("BOTTOMLEFT", 14, 12)
    w.buy:SetScript("OnClick", BuyClicked)
    w.stop = MakeButton(w, "Stop", 70)
    w.stop:SetPoint("BOTTOMRIGHT", -14, 12)
    w.stop:SetScript("OnClick", StopClicked)
    w.skip = MakeButton(w, "Skip", 70)
    w.skip:SetPoint("RIGHT", w.stop, "LEFT", -6, 0)
    w.skip:SetScript("OnClick", SkipClicked)
    w:SetScript("OnUpdate", PollSearch)
    w:Hide()
end

local function CompareText(unit, id)
    local usual, src = UsualPrice(id)
    if not usual then return "|cff888888No usual price known yet (TSM, Auctionator or an earlier purchase).|r" end
    local d = (unit - usual) / usual
    local how
    if d <= -0.01 then how = ("|cff33dd55%d%% cheaper|r"):format(math.floor(-d * 100 + 0.5))
    elseif d >= 0.01 then how = ("|cffff5555%d%% more expensive|r"):format(math.floor(d * 100 + 0.5))
    else how = "about the same" end
    return ("%s: %s each, %s"):format(src, Money(usual), how)
end

ShowRestock = function()
    if not rsWin then CreateRestockWindow() end
    local w, cur, o = rsWin, rs.cur, rs.offer
    w.title:SetText(("Restock  |cff888888%d of %d|r"):format(rs.i, #rs.queue))
    local shownID = (o and o.id) or (rs.pending and rs.pending.id) or cur.main
    w.icon:SetTexture(GetItemIcon(shownID) or 134400)
    w.name:SetText(ItemName(shownID))
    w.note:SetText(rs.err and ("|cffff5555" .. rs.err .. "|r") or "")
    local vp = VendorPrice(shownID)
    local ahUnit = o and (o.kind == "item" and o.buyout or o.unit)
    if vp then
        w.vendor:SetText(("Vendor: %s each%s"):format(Money(vp),
            (ahUnit and vp < ahUnit) and "  |cffffd100cheaper at a vendor|r" or ""))
    else
        w.vendor:SetText("")
    end
    w.buy:Show()
    if rs.state == "search" then
        w.price:SetText(("Need %d. Searching the auction house..."):format(cur.want))
        w.compare:SetText(#cur.ids > 1 and ("Comparing %d alternatives (%d of %d)"):format(#cur.ids, cur.si, #cur.ids) or "")
        w.buy:SetText("Buy"); w.buy:SetEnabled(false)
    elseif rs.state == "none" then
        w.price:SetText(("Need %d, but none are on the auction house."):format(cur.want))
        w.compare:SetText("")
        w.buy:Hide()
    else
        local per = o.kind == "item" and o.buyout or o.unit
        w.price:SetText(("Buy %d for %s  |cff888888(%s each)|r"):format(o.qty, Money(o.cost), Money(o.unit)))
        w.compare:SetText(CompareText(o.unit, o.id))
        if o.qty < cur.want then
            w.note:SetText((rs.err and ("|cffff5555" .. rs.err .. "|r  ") or "") .. ("|cffffd100Only %d of %d available.|r"):format(o.qty, cur.want))
        end
        if o.kind == "item" then
            -- gear and other non-stackables: one auction per click
            w.price:SetText(("Buy 1 of %d for %s  |cff888888(%d for %s)|r"):format(cur.want, Money(per), o.qty, Money(o.cost)))
            w.compare:SetText(CompareText(per, o.id))
        end
        if rs.state == "confirm" then
            w.price:SetText(("|cffff5555Price changed:|r %d for %s (was %s)"):format(o.qty, Money(rs.newTotal), Money(o.cost)))
            w.buy:SetText("Confirm"); w.buy:SetEnabled(true)
        elseif rs.state == "buying" then
            w.buy:SetText("Buying..."); w.buy:SetEnabled(false)
        else
            w.buy:SetText(o.kind == "item" and "Buy 1" or "Buy"); w.buy:SetEnabled(true)
        end
    end
    w.skip:SetText(rs.i < #rs.queue and "Skip" or "Close")
    w:Show()
end

AH.Start = function()
    if not CAH or not CAH.SendSearchQuery then Print("This client has no auction house API for addons."); return end
    if rs then ShowRestock(); return end
    local queue = RestockPlan()
    if #queue == 0 then Print("Nothing missing to buy (bank stock counts as covered)."); return end
    rs = { queue = queue, i = 0, bought = 0, spent = 0 }
    NextItem()
end

local rsEv = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "COMMODITY_SEARCH_RESULTS_UPDATED",
    "ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
    "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_PURCHASE_COMPLETED",
    "AUCTION_HOUSE_SHOW_ERROR" }) do
    pcall(rsEv.RegisterEvent, rsEv, e)
end
rsEv:SetScript("OnEvent", function(_, event, a1, a2)
    if event == "AUCTION_HOUSE_SHOW" then
        ahOpen = true
        if frame and frame:IsShown() then frame.UpdateAction() end
        return
    elseif event == "AUCTION_HOUSE_CLOSED" then
        ahOpen = false
        if rs then FinishRestock("Restock stopped: auction house closed.") end
        if frame and frame:IsShown() then frame.UpdateAction() end
        return
    end
    if not rs then return end
    if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        if rs.pending and rs.pending.sent then ResultsIn(a1) end
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        if rs.pending and rs.pending.sent and type(a1) == "table" then ResultsIn(a1.itemID) end
    elseif rs.state == "buying" or rs.state == "confirm" then
        local o = rs.offer
        if event == "COMMODITY_PRICE_UPDATED" and o and o.kind == "commodity" then
            if a2 and a2 <= o.cost then
                rs.newTotal = a2
                CAH.ConfirmCommoditiesPurchase(o.id, o.qty)   -- same price or cheaper: no second click
            else
                rs.state, rs.newTotal = "confirm", a2
                ShowRestock()
            end
        elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
            rs.err = "Those auctions are gone. Searching again..."
            NextItem(true)
        elseif event == "COMMODITY_PURCHASE_SUCCEEDED" and o then
            local total = rs.newTotal or o.cost
            RememberPaid(o.id, o.qty, total)
            rs.bought, rs.spent = rs.bought + o.qty, rs.spent + total
            NextItem()
        elseif event == "COMMODITY_PURCHASE_FAILED" then
            rs.err = "Purchase failed. Searching again..."
            NextItem(true)
        elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and o and o.kind == "item" then
            RememberPaid(o.id, 1, o.buyout)
            rs.bought, rs.spent = rs.bought + 1, rs.spent + o.buyout
            rs.cur.want = rs.cur.want - 1
            if rs.cur.want > 0 then NextItem(true) else NextItem() end
        elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
            rs.err = "The auction house refused the purchase. Searching again..."
            NextItem(true)
        end
    end
end)

AH.Tooltip = function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Restock (buy at the auction house)")
    local queue = RestockPlan()
    for _, q in ipairs(queue) do
        GameTooltip:AddDoubleLine(ItemName(q.main) .. (#q.ids > 1 and " |cff888888+alt.|r" or ""), q.want, 1, 1, 1, 1, 1, 1)
    end
    if #queue == 0 then GameTooltip:AddLine("Nothing missing to buy.", 0.7, 0.7, 0.7)
    else GameTooltip:AddLine("Cheapest offer first. You confirm every item.", 0.6, 0.6, 0.6, true) end
    GameTooltip:Show()
end
end)()

-- Mailbox: take what's missing from the bags out of the mail (whole stacks, COD mails skipped)
;(function()
    local function InboxPlan()
        local plan, groups = {}, {}
        -- setting: count bank stock as owned (default off: only the bags count)
        for _, m in ipairs(MissingFromBags()) do
            local left = m.missing - (DB.collectCountsBank and m.bank or 0)
            if left > 0 then groups[#groups + 1] = { left = left, set = m.set } end
        end
        if #groups == 0 or not GetInboxNumItems then return plan end
        for i = 1, (GetInboxNumItems() or 0) do
            local cod = select(6, GetInboxHeaderInfo(i))
            if not (cod and cod > 0) then
                for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
                    local _, itemID, _, count = GetInboxItem(i, a)
                    if itemID then
                        for _, g in ipairs(groups) do
                            if g.set[itemID] and g.left > 0 then
                                plan[#plan + 1] = { i = i, a = a, id = itemID, count = count or 1 }
                                g.left = g.left - (count or 1)
                                break
                            end
                        end
                    end
                end
            end
        end
        return plan
    end
    AH.InboxPlan = InboxPlan
    local busy = false
    AH.CollectMail = function()
        if busy then return end
        if #InboxPlan() == 0 then Print("Nothing missing from your bags is in your mail."); return end
        busy = true
        local taken, steps = 0, 0
        local function finish(msg)
            busy = false
            Print(msg or ("Took %d stack(s) from the mail."):format(taken))
            QueueRefresh()
        end
        local function step()
            steps = steps + 1
            if not mailOpen then return finish("Mailbox closed. Took " .. taken .. " stack(s).") end
            ClearCountCache()
            local p = InboxPlan()[1]
            if not p or steps > 80 then return finish() end
            if not FreeBagSlot() then return finish(("Your bags are full. Took %d stack(s)."):format(taken)) end
            ClearCountCache()
            local before = CountItem(p.id)
            TakeInboxItem(p.i, p.a)
            taken = taken + 1
            -- one mail item at a time (the server handles them in order and mail indexes
            -- shift when a mail empties). Go on as soon as the attachment has left the mail
            -- AND the bags count it, so the next plan sees the right amount.
            local waited = 0
            local function wait()
                waited = waited + 0.05
                local _, still = GetInboxItem(p.i, p.a)
                local gone = still ~= p.id
                local arrived = false
                if gone then ClearCountCache(); arrived = CountItem(p.id) >= before + p.count end
                if (gone and arrived) or waited >= 3 then
                    step()
                elseif gone and waited >= 1 then
                    step()   -- left the mail but count lags: don't wait forever
                else
                    C_Timer.After(0.05, wait)
                end
            end
            C_Timer.After(0.05, wait)
        end
        step()
    end
    AH.CollectMenu = function()
        ShowContextMenu(nil, {
            { "|cffffd100Collect counts as owned|r" },
            { (DB.collectCountsBank and "   " or "|cff33dd55>|r ") .. "Only items in your bags", function() DB.collectCountsBank = nil end },
            { (DB.collectCountsBank and "|cff33dd55>|r " or "   ") .. "Bags and bank", function() DB.collectCountsBank = true end },
            { "|cff888888More settings...|r", function() AH.OpenOptions() end },
        })
    end
    AH.CollectTooltip = function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Collect (take what's missing from the mail)")
        local per, order = {}, {}
        for _, p in ipairs(InboxPlan()) do
            if not per[p.id] then per[p.id] = 0; order[#order + 1] = p.id end
            per[p.id] = per[p.id] + p.count
        end
        for _, id in ipairs(order) do GameTooltip:AddDoubleLine(ItemName(id), per[id], 1, 1, 1, 1, 1, 1) end
        if #order == 0 then GameTooltip:AddLine("Nothing missing from your bags is in your mail.", 0.7, 0.7, 0.7)
        else GameTooltip:AddLine("Whole stacks only. Mails with cash on delivery are skipped.", 0.6, 0.6, 0.6, true) end
        GameTooltip:AddLine(DB.collectCountsBank and "Bank items count as owned." or "Only your bags count, not the bank.", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Right-click to change.", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end
end)()

-- Settings page: Options > AddOns > Are You Prepared?  (also /ayp settings)
;(function()
    local panel, category
    AH.CreateOptions = function()
        if panel then return end
        panel = CreateFrame("Frame", "AreYouPreparedOptions")
        panel.name = "Are You Prepared?"
        local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", 16, -16)
        title:SetText("Are You Prepared?")
        local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
        sub:SetText("Type /ayp to open the window.")
        local boxes, y = {}, -64
        local function Check(label, hint, get, set)
            local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
            cb:SetPoint("TOPLEFT", 14, y)
            local text = (type(cb.Text) == "table" and cb.Text) or (type(cb.text) == "table" and cb.text)
                or panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
            text:ClearAllPoints()
            text:SetPoint("LEFT", cb, "RIGHT", 4, 1)
            text:SetFontObject("GameFontHighlight")
            text:SetText(label)
            if hint then
                local h = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
                h:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -3)
                h:SetText(hint)
                y = y - 14
            end
            cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
            cb.get = get
            boxes[#boxes + 1] = cb
            y = y - 34
        end
        Check("Show the tracker", "The small window that lists only what's missing.",
            function() return DB.tracker.shown and true or false end,
            function(v) DB.tracker.shown = v; UpdateTracker() end)
        Check("Show the buff bar", "Clickable icons under the tracker for missing buffs.",
            function() return DB.tracker.buffs ~= false end,
            function(v) DB.tracker.buffs = v; UpdateBuffBar() end)
        Check("Show the minimap icon", nil,
            function() return not (DB.minimap and DB.minimap.hide) end,
            function(v) DB.minimap = DB.minimap or {}; DB.minimap.hide = not v; if mmButton then mmButton:SetShown(v) end end)
        Check("Collect: count bank items as owned",
            "Off: Collect takes from the mail what's missing in your bags. On: the bank counts too.",
            function() return DB.collectCountsBank and true or false end,
            function(v) DB.collectCountsBank = v or nil end)
        panel:SetScript("OnShow", function()
            for _, cb in ipairs(boxes) do cb:SetChecked(cb.get()) end
        end)
        if Settings and Settings.RegisterCanvasLayoutCategory then
            category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
            Settings.RegisterAddOnCategory(category)
        elseif InterfaceOptions_AddCategory then
            InterfaceOptions_AddCategory(panel)
        end
    end
    AH.OpenOptions = function()
        AH.CreateOptions()
        if category and Settings and Settings.OpenToCategory then
            Settings.OpenToCategory(category:GetID())
        elseif InterfaceOptionsFrame_OpenToCategory then
            InterfaceOptionsFrame_OpenToCategory(panel)
        end
    end
end)()

local function UpdateAction()
    local b = frame.actionBtn
    if frame.stashBtn then
        local sb = frame.stashBtn
        -- the mailbox counts only while a mail window is really up (MAIL_CLOSED can go
        -- missing when another UI such as TSM handles the mail)
        local mailUp = mailOpen and not merchantOpen and ((MailFrame and MailFrame:IsVisible()) or SendTabOpen())
        if mailOpen and not mailUp and not (MailFrame and MailFrame:IsVisible()) and not TSMMailOpen() then mailOpen = false end
        frame.mailUp = mailUp
        sb.mode = bankOpen and "bank" or (mailUp and "mail" or nil)
        sb:SetText(sb.mode == "mail" and "Attach" or "Deposit")
        sb:SetShown(sb.mode ~= nil)
        sb:SetEnabled(true)   -- a click always answers in chat, even when there is nothing to move
        -- two buttons at the bank: make room in the bottom row (fits the minimum width)
        b:SetWidth(80)
        sb:ClearAllPoints()
        if sb.mode == "mail" then
            sb:SetWidth(70)
            sb:SetPoint("RIGHT", b, "LEFT", -6, 0)
        else
            sb:SetWidth(70)
            sb:SetPoint("RIGHT", b, "LEFT", -6, 0)
        end
    end
    if bankOpen then
        b.mode = "bank"
        b:SetText("Withdraw")
        b:SetEnabled(true)
        b:Show()
    elseif merchantOpen then
        b.mode = "vendor"
        b:SetText("Buy")
        b:SetEnabled(true)
        b:Show()
    elseif frame.mailUp then
        b.mode = "inbox"
        b:SetText("Collect")
        b:SetWidth(80)
        b:SetEnabled(true)
        b:Show()
    elseif AH.IsOpen() then
        b.mode = "ah"
        b:SetText("Restock")
        b:SetWidth(80)
        b:SetEnabled(true)
        b:Show()
    else
        b:Hide()
    end
end

local function ActionTooltip(self)
    if self.mode == "ah" then AH.Tooltip(self); return end
    if self.mode == "inbox" then AH.CollectTooltip(self); return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if self.mode == "bank" then
        local plan, total = BankPlan()
        GameTooltip:AddLine("Withdraw (take from the bank)")
        local per = {}
        for _, mv in ipairs(plan) do per[mv.id] = (per[mv.id] or 0) + mv.take end
        for id, n in pairs(per) do GameTooltip:AddDoubleLine(ItemName(id), n, 1, 1, 1, 1, 1, 1) end
        if total == 0 then GameTooltip:AddLine("Nothing missing is in the bank.", 0.7, 0.7, 0.7) end
    else
        local plan, cost = MerchantPlan()
        GameTooltip:AddLine("Buy (from this vendor)")
        for _, p in ipairs(plan) do GameTooltip:AddDoubleLine(ItemName(p.id), p.count, 1, 1, 1, 1, 1, 1) end
        if #plan == 0 then
            GameTooltip:AddLine("This vendor sells nothing that is missing.", 0.7, 0.7, 0.7)
        else
            GameTooltip:AddLine(" ")
            GameTooltip:AddDoubleLine("Total", Money(cost), 1, 0.82, 0, 1, 1, 1)
        end
    end
    GameTooltip:Show()
end

local mmPending = false
function QueueRefresh()
    if pending or not (frame and frame:IsShown()) then return end
    pending = true
    C_Timer.After(0.2, function() pending = false; Refresh() end)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("BAG_UPDATE_DELAYED")
ev:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
ev:RegisterEvent("BANKFRAME_OPENED")
ev:RegisterEvent("GET_ITEM_INFO_RECEIVED")
ev:RegisterEvent("BANKFRAME_CLOSED")
ev:RegisterEvent("MERCHANT_SHOW")
ev:RegisterEvent("MERCHANT_CLOSED")
ev:RegisterEvent("MAIL_SHOW")
ev:RegisterEvent("MAIL_CLOSED")
pcall(ev.RegisterEvent, ev, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
ev:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then return end
        AreYouPreparedDB = AreYouPreparedDB or {}
        DB = AreYouPreparedDB
        if not DB.lists then
            DB.lists = { ["Raid"] = { items = {} }, ["Adventuring"] = { items = {} } }
            DB.current = "Raid"
        end
        if DB.buffItems and (DB.learnVer or 0) < 2 then
            for id, kind in pairs(DB.buffItems) do
                if kind == "weapon" then DB.buffItems[id] = nil end
            end
        end
        DB.learnVer = 2
        -- which lists are ticked is per character (lists, folders, layout stay shared).
        -- DB.selected / DB.current are redirected to DB.chars[<this character>].
        DB.chars = DB.chars or {}
        local key = (UnitGUID and UnitGUID("player")) or (UnitName and UnitName("player")) or "default"
        local me = DB.chars[key]
        -- the selection shared so far is the starting point for every character
        if rawget(DB, "selected") then DB.sharedSelected = rawget(DB, "selected") end
        if rawget(DB, "current") then DB.sharedCurrent = rawget(DB, "current") end
        rawset(DB, "selected", nil); rawset(DB, "current", nil)
        if not me then
            local sel = {}
            for n, v in pairs(DB.sharedSelected or {}) do sel[n] = v end
            me = { selected = sel, current = DB.sharedCurrent }
            DB.chars[key] = me
        end
        setmetatable(DB, {
            __index = function(_, k) if k == "selected" or k == "current" then return me[k] end end,
            __newindex = function(t, k, v) if k == "selected" or k == "current" then me[k] = v else rawset(t, k, v) end end,
        })
        CreateMainFrame()
        EnsureCurrent()
        DB.tracker = DB.tracker or {}
        CreateMinimapButton()
        UpdateTracker()
        frame.UpdateAction, frame.ActionTooltip = UpdateAction, ActionTooltip
        frame.CollectMenu = AH.CollectMenu
        frame.PostMenuEntries, frame.PostCommand, frame.SendList = AH.PostMenuEntries, AH.PostCommand, AH.SendList
        frame.AddRecipe, frame.IsRecipeLink = AH.AddRecipe, AH.IsRecipeLink
        pcall(AH.CreateOptions)
        frame.StashTooltip = StashTooltip
        frame.DoStash = function()
            if frame.stashBtn.mode == "mail" then AttachToMail() else StashInBank() end
        end
        frame.DoAction = function()
            local mode = frame.actionBtn.mode
            if mode == "bank" then TakeFromBank() elseif mode == "ah" then AH.Start()
            elseif mode == "inbox" then AH.CollectMail() else BuyFromVendor() end
        end
        ev:UnregisterEvent("ADDON_LOADED")
    else
        ClearCountCache()
        if event == "BANKFRAME_OPENED" then
            bankOpen = true
        elseif event == "BANKFRAME_CLOSED" then bankOpen = false
        elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
            local mailType = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo
            if mailType and arg1 == mailType then mailOpen = false end
        elseif event == "MERCHANT_SHOW" then
            mailOpen = false
            merchantOpen = true
            pcall(AH.RecordVendor)
        elseif event == "MERCHANT_CLOSED" then merchantOpen = false
        elseif event == "MAIL_SHOW" then mailOpen = true
        elseif event == "MAIL_CLOSED" then mailOpen = false end
        if frame and frame:IsShown() and event ~= "GET_ITEM_INFO_RECEIVED" then UpdateAction() end
        QueueRefresh()
        if mmButton and not mmPending then
            mmPending = true
            C_Timer.After(0.5, function() mmPending = false; UpdateMinimapButton() end)
        end
    end
end)

-- Post a list to chat (party, raid, guild, whisper): readable lines with item links
-- and amounts, so anyone can read it without the addon.
-- Chat rules: one message holds at most 255 characters (links count with their
-- escape codes); party/raid/guild/whisper need no hardware event, say/yell would.
;(function()
    local MAX = 250
    local SendChat = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    local function Link(id)
        local name, link = GetItemInfo(id)
        return link or (name and ("[" .. name .. "]")) or nil
    end
    local function Lines(name)
        local list = DB.lists[name]
        if not list then return nil end
        local parts, missing = {}, false
        local f = list.factor or 1
        for _, e in ipairs(list.items) do
          if e.need > 0 then
            local links = {}
            for _, id in ipairs(GroupIDs(e)) do
                local l = Link(id)
                if not l then
                    missing = true
                    if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
                    l = "item " .. id
                end
                links[#links + 1] = l
            end
            parts[#parts + 1] = (e.need * f) .. "x " .. table.concat(links, " or ")
          end
        end
        local safe = name:gsub("|", "/")
        local lines = { ("Are You Prepared? list \"%s\" (%d %s):"):format(safe, #parts, #parts == 1 and "item" or "items") }
        local cur = ""
        for _, part in ipairs(parts) do
            if #part > MAX then part = part:sub(1, MAX) end
            if cur == "" then cur = part
            elseif #cur + 2 + #part <= MAX then cur = cur .. ", " .. part
            else lines[#lines + 1] = cur; cur = part end
        end
        if cur ~= "" then lines[#lines + 1] = cur end
        return lines, missing
    end
    local busy = false
    -- chatType: "PARTY", "RAID", "GUILD" or "WHISPER" (target = player name)
    local function Post(name, chatType, target)
        if busy then Print("Still posting the last list..."); return end
        if not DB.lists[name] then Print("No list named '" .. tostring(name) .. "'."); return end
        local any = false
        for _, e in ipairs(DB.lists[name].items) do if e.need > 0 then any = true; break end end
        if not any then Print("'" .. name .. "' has nothing to post."); return end
        if chatType == "RAID" and not IsInRaid() then chatType = "PARTY" end
        if chatType == "PARTY" and not IsInGroup() then Print("You are not in a group."); return end
        if chatType == "GUILD" and not IsInGuild() then Print("You are not in a guild."); return end
        if chatType == "WHISPER" and not (target and target ~= "") then Print("Whisper to whom?"); return end
        busy = true
        local tries = 0
        local function Go()
            local lines, missing = Lines(name)
            -- item data not cached yet: wait a little for the links (max ~2 s)
            if missing and tries < 10 then tries = tries + 1; C_Timer.After(0.2, Go); return end
            local i = 0
            local function Next()
                i = i + 1
                if not lines[i] then busy = false; return end
                SendChat(lines[i], chatType, nil, target)
                C_Timer.After(0.3, Next)   -- small gap so the server doesn't throttle
            end
            Next()
        end
        Go()
    end
    local function TargetName()
        if UnitExists("target") and UnitIsPlayer("target") and not UnitIsUnit("target", "player") then
            return GetUnitName("target", true)
        end
    end
    -- entries for a list's right-click menu
    AH.PostMenuEntries = function(name)
        local m = { { "|cffffd100Post to chat|r" } }
        if IsInRaid() then m[#m + 1] = { "Raid", function() Post(name, "RAID") end } end
        if IsInGroup() then m[#m + 1] = { "Party", function() Post(name, "PARTY") end } end
        if IsInGuild() then m[#m + 1] = { "Guild", function() Post(name, "GUILD") end } end
        local t = TargetName()
        if t then m[#m + 1] = { "Whisper " .. t, function() Post(name, "WHISPER", t) end } end
        m[#m + 1] = { "Whisper...", function()
            ShowPrompt("Whisper '" .. name .. "' to:", TargetName() or "", true, function(who)
                who = strtrim(who or "")
                if who ~= "" then Post(name, "WHISPER", who) end
            end)
        end }
        m[#m + 1] = { "|cffffd100Send list (both need the addon)|r" }
        if t then m[#m + 1] = { "Send to " .. t, function() AH.SendList(name, t) end } end
        m[#m + 1] = { "Send to...", function()
            ShowPrompt("Send '" .. name .. "' to:", TargetName() or "", true, function(who)
                who = strtrim(who or "")
                if who ~= "" then AH.SendList(name, who) end
            end)
        end }
        return m
    end
    -- /ayp post <raid|party|guild|target|w Name> [list]
    AH.PostCommand = function(rest)
        local ch, arg = rest:match("^(%S+)%s*(.-)$")
        ch = (ch or ""):lower()
        local who
        if ch == "w" or ch == "whisper" then
            who, arg = arg:match("^(%S+)%s*(.-)$")
        elseif ch == "target" or ch == "t" then
            who = TargetName()
            if not who then Print("Target a player first."); return end
            ch = "w"
        end
        local name = (arg and arg ~= "") and arg or DB.current
        local types = { raid = "RAID", party = "PARTY", p = "PARTY", group = "PARTY", guild = "GUILD", g = "GUILD", w = "WHISPER", whisper = "WHISPER" }
        if not types[ch] then
            Print("Usage: /ayp post <raid, party, guild, target or w Name> [list name]")
            return
        end
        Post(name, types[ch], who)
    end

    -- Send a list to another player who has the addon: hidden addon messages (whisper),
    -- the receiver gets an accept/decline prompt and the list is imported as a copy.
    -- Messages: "D<id>:<i>:<n>:<chunk>" data, "R<id>" received, "A<id>" accepted, "N<id>" declined.
    local PREFIX, CHUNK = "AYPSEND", 200
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) end
    local function SendAddon(msg, who)
        if C_ChatInfo and C_ChatInfo.SendAddonMessage then C_ChatInfo.SendAddonMessage(PREFIX, msg, "WHISPER", who)
        elseif SendAddonMessage then SendAddonMessage(PREFIX, msg, "WHISPER", who) end
    end
    local function ExportOne(name)
        local items = {}
        for _, e in ipairs(DB.lists[name].items) do items[#items + 1] = table.concat(GroupIDs(e), "/") .. ":" .. e.need end
        return "AYP2;" .. name:gsub("[|;#]", "/") .. ";" .. table.concat(items, ",")
    end
    local outgoing = {}   -- id -> { who, name, answered }
    AH.SendList = function(name, who)
        if not DB.lists[name] then Print("No list named '" .. tostring(name) .. "'."); return end
        if #DB.lists[name].items == 0 then Print("'" .. name .. "' is empty."); return end
        who = strtrim(who or "")
        if who == "" then Print("Send to whom?"); return end
        local data = ExportOne(name)
        local n = math.ceil(#data / CHUNK)
        if n > 40 then Print("This list is too long to send. Use Post to chat instead."); return end
        local id = tostring(math.random(10000, 99999))
        outgoing[id] = { who = who, name = name }
        local gap = n > 8 and 1.1 or 0.2   -- stay under the addon message throttle
        for i = 1, n do
            C_Timer.After((i - 1) * gap, function()
                SendAddon(("D%s:%d:%d:%s"):format(id, i, n, data:sub((i - 1) * CHUNK + 1, i * CHUNK)), who)
            end)
        end
        Print(("Sending '%s' to %s..."):format(name, who))
        C_Timer.After((n - 1) * gap + 8, function()
            local o = outgoing[id]
            if o and not o.answered then
                Print(("No answer from %s. They may be offline or not have Are You Prepared? installed. Right-click the list > Post to chat > Whisper works without the addon."):format(who))
                outgoing[id] = nil
            end
        end)
    end
    local incoming = {}   -- sender..id -> { parts, got, n }
    local pendingAnswer   -- { who, id, done } for the open accept prompt
    local function Ask(sender, id, data)
        local name = data:match("^AYP%d+;([^;]*)") or "?"
        local count = 0
        for _ in data:gmatch("[%d/]+:%d+") do count = count + 1 end
        local short = Ambiguate and Ambiguate(sender, "short") or sender
        local ask = { who = sender, id = id }
        pendingAnswer = ask
        ShowPrompt(("%s sends you the list '%s' (%d %s). Accept?"):format(short, name, count, count == 1 and "item" or "items"), nil, false, function()
            ask.done = true
            SendAddon("A" .. id, sender)
            frame.ShowImported(frame.ImportString(data))
        end)
        local p = _G.AreYouPreparedPrompt
        if p and not p.aypHooked then
            p.aypHooked = true
            p:HookScript("OnHide", function()
                local a = pendingAnswer
                pendingAnswer = nil
                if a and not a.done then a.done = true; SendAddon("N" .. a.id, a.who) end
            end)
        end
    end
    local recv = CreateFrame("Frame")
    recv:RegisterEvent("CHAT_MSG_ADDON")
    recv:SetScript("OnEvent", function(_, _, prefix, msg, channel, sender)
        if prefix ~= PREFIX or channel ~= "WHISPER" or type(msg) ~= "string" then return end
        local kind, rest = msg:sub(1, 1), msg:sub(2)
        if kind == "D" then
            local id, i, n, chunk = rest:match("^(%d+):(%d+):(%d+):(.*)$")
            i, n = tonumber(i), tonumber(n)
            if not (id and i and n and n <= 40 and i >= 1 and i <= n) then return end
            local key = sender .. id
            local buf = incoming[key] or { parts = {}, got = 0, n = n }
            incoming[key] = buf
            if not buf.parts[i] then buf.parts[i] = chunk; buf.got = buf.got + 1 end
            if buf.got == buf.n then
                incoming[key] = nil
                local data = table.concat(buf.parts)
                if data:match("^AYP%d") then
                    SendAddon("R" .. id, sender)
                    if InCombatLockdown() then
                        Print("A list arrived; the prompt opens after combat.")
                        local w = CreateFrame("Frame")
                        w:RegisterEvent("PLAYER_REGEN_ENABLED")
                        w:SetScript("OnEvent", function(self) self:UnregisterAllEvents(); Ask(sender, id, data) end)
                    else
                        Ask(sender, id, data)
                    end
                end
            end
        else
            local o = outgoing[rest]
            if not o then return end
            o.answered = true
            if kind == "R" then
                Print(("%s received '%s' and is deciding..."):format(o.who, o.name))
            elseif kind == "A" then
                Print(("|cff33ff33%s accepted '%s'.|r"):format(o.who, o.name)); outgoing[rest] = nil
            elseif kind == "N" then
                Print(("%s declined '%s'."):format(o.who, o.name)); outgoing[rest] = nil
            end
        end
    end)
end)()

-- Recipes: + New list..., then shift-click a recipe in the profession window into the
-- name field: a list named after the recipe (folder "Recipes") with the reagents for one
-- craft; the craft count is the list factor. Variants become alternatives; optional
-- reagents are skipped. The add row only adds items to the current list.
;(function()
    local function RecipeID(text)
        if type(text) ~= "string" then return nil end
        local kind, id = text:match("|H(%a+):(%d+)")
        if kind == "enchant" or kind == "spell" or kind == "trade" then return tonumber(id) end
    end
    AH.IsRecipeLink = function(text) return RecipeID(text) ~= nil end
    AH.AddRecipe = function(text)
        local recipeID = RecipeID(text)
        if not recipeID then return false end
        local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
        if not (ok and type(sch) == "table" and type(sch.reagentSlotSchematics) == "table") then
            Print("Couldn't read that recipe. Open the profession window and shift-click the recipe again.")
            return true
        end
        -- a list for this recipe already exists: open it instead of making a second one
        for lname, l in pairs(DB.lists) do
            if l.recipe == recipeID then
                l.product = l.product or sch.outputItemID
                SelectOnly(lname)
                Print(("There already is a list for this recipe: '%s'. Set how many to craft in the × field of the Total row."):format(lname))
                Refresh(); if frame.BuildMenu then frame.BuildMenu() end
                return true
            end
        end
        -- otherwise a new list named after the recipe: Need = reagents for ONE craft,
        -- factor = how many crafts (the list factor in the Total row)
        local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
        local items, names = {}, {}
        for _, slot in ipairs(sch.reagentSlotSchematics) do
            local isBasic = (basic == nil or slot.reagentType == nil or slot.reagentType == basic) and slot.required ~= false
            local ids = {}
            for _, r in ipairs(slot.reagents or {}) do
                if r.itemID and not tContains(ids, r.itemID) then ids[#ids + 1] = r.itemID end
            end
            if isBasic and #ids > 0 and (slot.quantityRequired or 0) > 0 then
                local entry = { id = ids[1], need = slot.quantityRequired }
                if #ids > 1 then entry.subs = { unpack(ids, 2) } end
                items[#items + 1] = entry
                names[#names + 1] = slot.quantityRequired .. "x " .. ItemName(ids[1])
            end
        end
        if #items == 0 then Print("That recipe needs no reagents."); return true end
        local base = ((sch.name and sch.name ~= "") and sch.name or ("Recipe " .. recipeID)):gsub("[|;#]", "/")
        local name, n = base, 2
        while DB.lists[name] do name = base .. " (" .. n .. ")"; n = n + 1 end   -- never overwrite a list
        local yield = ((sch.quantityMin or 1) + (sch.quantityMax or sch.quantityMin or 1)) / 2
        DB.lists[name] = { items = items, recipe = recipeID, group = "Recipes",
            product = sch.outputItemID, yield = (yield > 0) and yield or 1 }
        SelectOnly(name)
        Print(("New list '%s': %s per craft. Set how many to craft in the × field of the Total row."):format(name, table.concat(names, ", ")))
        Refresh(); if frame.BuildMenu then frame.BuildMenu() end
        return true
    end
end)()

SLASH_AREYOUPREPARED1 = "/ayp"
SlashCmdList.AREYOUPREPARED = function(msg)
    msg = strtrim(msg or "")
    if msg:lower():match("^debug") then
        local arg = msg:lower():match("^debug%s*(%a*)$")
        if arg == "on" then DB.debug = true elseif arg == "off" then DB.debug = false else DB.debug = not DB.debug end
        Print("Debug " .. (DB.debug and "on" or "off") .. ".")
        return
    end
    if msg:lower():match("^send%f[%A]") then
        local rest = strtrim(msg:sub(5))
        local who, list = rest:match("^(%S+)%s*(.-)$")
        if not who or who:lower() == "target" then
            local t = UnitExists("target") and UnitIsPlayer("target") and not UnitIsUnit("target", "player") and GetUnitName("target", true)
            if not t then Print("Usage: /ayp send [player name] [list name] (no name = your target)"); return end
            if who and who:lower() == "target" then list = list else list = "" end
            who = t
        end
        frame.SendList((list and list ~= "") and list or DB.current, who)
        return
    end
    if msg:lower():match("^post%f[%A]") then
        frame.PostCommand(strtrim(msg:sub(5)))
        return
    end
    if msg:lower() == "tracker" then
        ToggleTracker()
        return
    end
    if msg:lower() == "settings" or msg:lower() == "options" then
        AH.OpenOptions()
        return
    end
    if msg:lower() == "minimap" then
        DB.minimap.hide = not DB.minimap.hide
        if mmButton then mmButton:SetShown(not DB.minimap.hide) end
        Print("Minimap button " .. (DB.minimap.hide and "hidden" or "shown") .. ".")
        return
    end
    if msg == "" then
        frame:SetShown(not frame:IsShown())
        return
    end
    -- /ayp <list name>: print status of that list to chat (handy in a macro)
    local list = DB.lists[msg]
    if not list then Print("No list named '" .. msg .. "'."); return end
    local missingNames = {}
    for _, entry in ipairs(list.items) do
        local have = GroupCount(entry)
        local need = entry.need * (list.factor or 1)
        if have < need then
            missingNames[#missingNames + 1] = ("%s %d/%d"):format(ItemName(entry.id), have, need)
        end
    end
    if #missingNames == 0 then
        Print(msg .. ": |TInterface\\RaidFrame\\ReadyCheck-Ready:14|t")
    else
        Print(msg .. ": |cffff4d4dYou Are Not Prepared!|r Missing: " .. table.concat(missingNames, ", "))
    end
end
