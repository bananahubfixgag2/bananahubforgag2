--[[
    OneClick GAG2 | discord.gg/chuoiihub
    REAL-ONLY build: 2026-08-19 | exact packets + verified actions

    UI target: matches the supplied OneClick GAG2 screenshot:
      - dark body (#101116)
      - green header (#1F4B32)
      - green rounded border
      - BG ON / 3D OFF buttons
      - monospaced live status
      - scrollable current-update status panel

    Core automation implemented from public GAG2 networking patterns:
      Auto Harvest / value priority
      Auto Plant / neat grid or stack
      Auto Sell
      Auto Buy Seeds / Gears / Crates
      Auto Tame best wild pet
      Auto Collect event seed locations
      Auto Open Eggs / Seed Packs / Crates
      Auto Expand prompts
      Auto Claim Mailbox
      Auto Claim Pilgrim/Cornucopia reward UI
      Auto Daily FREE Garden Card only (never clicks paid Robux cards)
      Auto Steal at night + Anti-Steal
      Anti-AFK / Auto Rejoin / 3D render toggle
      Fall Harvest / Harvest Moon / Werewolf / Baker live status
      GAG2 config: seed targets/limits, cross-world shopping, pet priorities,
      night pet swap, gear use, Cornucopia/Harp, Eclipse merge, dropped seeds,
      plant kg/mutation filters, auction, mail/Magic Mail, webhook
      REAL-ONLY: no keyword-guessed packets; uncertain UI actions must be verified

    IMPORTANT:
      Grow a Garden 2 changes internal packet names frequently.
      Known core packets are used first. New-update actions use safe exact
      candidates or visible in-game prompt/UI actions rather than inventing
      destructive remote signatures.
]]

repeat task.wait() until game:IsLoaded()
repeat task.wait() until game:GetService("Players").LocalPlayer

--// SERVICES
local Players            = game:GetService("Players")
local ReplicatedStorage  = game:GetService("ReplicatedStorage")
local RunService         = game:GetService("RunService")
local CollectionService  = game:GetService("CollectionService")
local UserInputService   = game:GetService("UserInputService")
local VirtualUser        = game:GetService("VirtualUser")
local VirtualInputManager= game:GetService("VirtualInputManager")
local TeleportService    = game:GetService("TeleportService")
local TweenService       = game:GetService("TweenService")
local Lighting           = game:GetService("Lighting")
local CoreGui            = game:GetService("CoreGui")
local HttpService        = game:GetService("HttpService")
local RobloxStats        = game:GetService("Stats")

local LP = Players.LocalPlayer
local ENV = (getgenv and getgenv()) or _G

--// KILL OLD INSTANCE
if ENV.__ONECLICK_GAG2 and ENV.__ONECLICK_GAG2.Destroy then
    pcall(ENV.__ONECLICK_GAG2.Destroy)
end

local Controller = {}
ENV.__ONECLICK_GAG2 = Controller
local ALIVE = true

--// CONFIG
-- STRICT EXTERNAL CONFIG ONLY.
-- Script.lua contains NO editable/default user config.
-- Define getgenv().GAG2 = { ... } BEFORE loading this source.
local userCfg = ENV.GAG2
if type(userCfg) ~= "table" then
    warn("[OneClick GAG2] Missing external config: getgenv().GAG2")
    warn("[OneClick GAG2] Put your config ABOVE the loadstring, then execute again.")
    return
end

local Config = userCfg

-- Compatibility aliases derived ONLY from the external getgenv().GAG2 table.
if rawget(userCfg, "AutoBuySeeds") == nil and rawget(userCfg, "AutoBuySeed") ~= nil then
    userCfg.AutoBuySeeds = userCfg.AutoBuySeed
end
if rawget(userCfg, "PreferFallWorld") == nil and rawget(userCfg, "World") ~= nil then
    userCfg.PreferFallWorld = tostring(userCfg.World) == "FallHarvest"
end
if rawget(userCfg, "AutoBuyGears") == nil and rawget(userCfg, "BuyGearShop") ~= nil then
    userCfg.AutoBuyGears = true
end
if rawget(userCfg, "AutoBuyCrates") == nil and rawget(userCfg, "BuyCrateShop") ~= nil then
    userCfg.AutoBuyCrates = true
end
if rawget(userCfg, "AutoOpenSeedPacks") == nil and rawget(userCfg, "OpenSeedPacks") ~= nil then
    userCfg.AutoOpenSeedPacks = true
end
if rawget(userCfg, "AutoOpenEggs") == nil and rawget(userCfg, "OpenEggs") ~= nil then
    userCfg.AutoOpenEggs = true
end



-- General executor controls from GAG2 config.
if type(setfpscap) == "function" and tonumber(Config.Fps) then
    pcall(setfpscap, math.max(5, tonumber(Config.Fps)))
end

--// STATE
local Stats = {
    Started        = os.clock(),
    StartMoney     = 0,
    Earned         = 0,
    Harvested      = 0,
    Planted        = 0,
    Sold           = 0,
    Mails          = 0,
    PetsBought     = 0,
    SeedPacks      = 0,
    EggsOpened     = 0,
    CratesOpened   = 0,
    Shovels        = 0,
    Expands        = 0,
    GardenCards    = 0,
    PilgrimClaims  = 0,
    EclipseMerges  = 0,
    GearsUsed      = 0,
    SeedDrops      = 0,
    PetsEquipped   = 0,
    PetsSold       = 0,
    AuctionsBought = 0,
    MailSent       = 0,
    LastAction     = "Starting...",
    LastActionAt   = os.clock(),
    NetworkReady   = false,
}

local function dbg(...)
    if Config.Debug then
        print("[OneClick GAG2]", ...)
    end
end

local function setStatus(text)
    Stats.LastAction = tostring(text)
    Stats.LastActionAt = os.clock()
    dbg(text)
end


--// REAL-ONLY SUPPORT REGISTRY
-- SUPPORTED   = exact packet or action has observable runtime verification.
-- WAITING     = feature exists but the required live object/UI/packet is not present yet.
-- UNSUPPORTED = no trustworthy implementation is available in this build.
local FeatureSupport = {}
local function setSupport(name, state, detail)
    FeatureSupport[name] = {
        State = tostring(state or "WAITING"),
        Detail = tostring(detail or ""),
        At = os.clock(),
    }
end
local function supportText(name)
    local x = FeatureSupport[name]
    if not x then return "WAITING" end
    return x.State .. (x.Detail ~= "" and (" (" .. x.Detail .. ")") or "")
end
Controller.FeatureSupport = FeatureSupport

local function waitUntil(timeout, fn)
    local t0 = os.clock()
    repeat
        local ok, res = pcall(fn)
        if ok and res then return true end
        task.wait(0.05)
    until not ALIVE or os.clock() - t0 >= (timeout or 1)
    return false
end

local function totalInventoryUnits()
    local total = 0
    local seen = {}
    local function scan(container)
        if not container then return end
        for _, obj in ipairs(container:GetChildren()) do
            if not seen[obj] then
                seen[obj] = true
                local n = tonumber(obj:GetAttribute("Count") or obj:GetAttribute("Amount") or obj:GetAttribute("Quantity")) or 1
                total += n
            end
        end
    end
    scan(LP:FindFirstChildOfClass("Backpack"))
    scan(LP.Character)
    return total
end

--// HELPERS
local function getCharacter()
    return LP.Character
end

local function getHRP()
    local c = getCharacter()
    return c and c:FindFirstChild("HumanoidRootPart")
end

local function getHumanoid()
    local c = getCharacter()
    return c and c:FindFirstChildOfClass("Humanoid")
end

local function getBackpack()
    return LP:FindFirstChildOfClass("Backpack")
end

local function lower(v)
    return string.lower(tostring(v or ""))
end

local function containsAny(text, words)
    text = lower(text)
    for _, w in ipairs(words) do
        if string.find(text, lower(w), 1, true) then
            return true
        end
    end
    return false
end

local function containsAll(text, words)
    text = lower(text)
    for _, w in ipairs(words) do
        if not string.find(text, lower(w), 1, true) then
            return false
        end
    end
    return true
end

local function safePivot(inst)
    if not inst then return nil end
    if inst:IsA("BasePart") then return inst.CFrame end
    if inst:IsA("Model") then
        local ok, cf = pcall(function() return inst:GetPivot() end)
        if ok then return cf end
    end
    local p = inst:FindFirstChildWhichIsA("BasePart", true)
    return p and p.CFrame or nil
end

local function formatNumber(n)
    n = tonumber(n) or 0
    local a = math.abs(n)
    if a >= 1e12 then return string.format("%.2fT", n/1e12) end
    if a >= 1e9  then return string.format("%.2fB", n/1e9) end
    if a >= 1e6  then return string.format("%.2fM", n/1e6) end
    if a >= 1e3  then return string.format("%.1fK", n/1e3) end
    return tostring(math.floor(n + 0.5))
end

local function formatTime(sec)
    sec = math.max(0, math.floor(sec or 0))
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    return string.format("%02d:%02d:%02d", h, m, s)
end

local function readNumberValue(names, fallback)
    local wanted = {}
    for _, n in ipairs(names) do wanted[lower(n)] = true end

    local leaderstats = LP:FindFirstChild("leaderstats")
    if leaderstats then
        for _, obj in ipairs(leaderstats:GetChildren()) do
            if wanted[lower(obj.Name)] and obj:IsA("ValueBase") then
                return tonumber(obj.Value) or fallback
            end
        end
    end

    for _, n in ipairs(names) do
        local a = LP:GetAttribute(n)
        if typeof(a) == "number" then return a end
    end

    local data = LP:FindFirstChild("Data")
    if data then
        for _, obj in ipairs(data:GetDescendants()) do
            if wanted[lower(obj.Name)] and obj:IsA("ValueBase") then
                return tonumber(obj.Value) or fallback
            end
        end
    end
    return fallback
end

local function getMoney()
    return readNumberValue({"Sheckles", "Sheckle", "Money", "Cash", "Coins"}, 0) or 0
end

Stats.StartMoney = getMoney()

local function getFruitCapacity()
    return readNumberValue({"FruitCapacity", "MaxFruit", "FruitCap", "BackpackCapacity"}, Config.FruitCapacityFallback)
end

local function getPetCapacity()
    return readNumberValue({"PetSlots", "MaxPets", "PetCapacity"}, Config.PetCapacityFallback)
end

local function getPlantCapacity()
    return readNumberValue({"MaxPlants", "PlantCapacity", "PlantCap"}, Config.PlantCapacityFallback)
end

--// GAME NETWORKING
local Net, StealFlags, FruitValueCalc
do
    local ok, err = pcall(function()
        local shared = ReplicatedStorage:WaitForChild("SharedModules", 15)
        if not shared then error("SharedModules not found") end
        Net = require(shared:WaitForChild("Networking", 10))

        local flags = shared:FindFirstChild("Flags")
        if flags and flags:FindFirstChild("StealFlags") then
            StealFlags = require(flags.StealFlags)
        end
        if shared:FindFirstChild("FruitValueCalc") then
            FruitValueCalc = require(shared.FruitValueCalc)
        end
    end)
    if not ok then
        warn("[OneClick GAG2] Networking load failed: " .. tostring(err))
        setStatus("Network API unavailable")
    else
        Stats.NetworkReady = true
    end
end

local function valueOf(model)
    if not model then return 0 end
    if type(FruitValueCalc) ~= "function" then return 0 end
    local name = model:GetAttribute("CorePartName") or model:GetAttribute("SeedName")
    if not name then return 0 end
    local ok, v = pcall(
        FruitValueCalc,
        name,
        model:GetAttribute("SizeMulti") or 1,
        model:GetAttribute("Mutation"),
        LP,
        model:GetAttribute("DecayAlpha")
    )
    return (ok and type(v) == "number") and v or 0
end

-- Build a readable packet index once. This allows minor packet renames to be
-- detected without firing arbitrary unknown remotes.
local PacketIndex = {}
local function buildPacketIndex()
    if type(Net) ~= "table" then return end
    table.clear(PacketIndex)

    local seen = {}
    local function walk(t, path, depth)
        if type(t) ~= "table" or depth > 6 or seen[t] then return end
        seen[t] = true

        local isPacket = type(rawget(t, "Fire")) == "function"
        if isPacket and path ~= "" then
            PacketIndex[path] = t
            return
        end

        for k, v in pairs(t) do
            if type(k) == "string" and type(v) == "table" then
                local p = (path == "") and k or (path .. "." .. k)
                walk(v, p, depth + 1)
            end
        end
    end
    pcall(walk, Net, "", 0)
end
buildPacketIndex()

local function packetExact(path)
    if PacketIndex[path] then return PacketIndex[path] end
    if type(Net) ~= "table" then return nil end
    local cur = Net
    for token in string.gmatch(path, "[^%.]+") do
        if type(cur) ~= "table" then return nil end
        cur = rawget(cur, token)
        if cur == nil then return nil end
    end
    if type(cur) == "table" and type(cur.Fire) == "function" then
        return cur
    end
    return nil
end

local function packetByKeywords(required, excluded)
    local matches = {}
    for path, packet in pairs(PacketIndex) do
        local p = lower(path)
        local ok = true
        for _, w in ipairs(required or {}) do
            if not string.find(p, lower(w), 1, true) then
                ok = false
                break
            end
        end
        if ok and excluded then
            for _, w in ipairs(excluded) do
                if string.find(p, lower(w), 1, true) then
                    ok = false
                    break
                end
            end
        end
        if ok then
            matches[#matches + 1] = {path = path, packet = packet}
        end
    end
    table.sort(matches, function(a,b) return #a.path < #b.path end)
    return matches[1] and matches[1].packet, matches[1] and matches[1].path
end

local function getPacket(candidates, fallbackWords, excluded)
    for _, path in ipairs(candidates or {}) do
        local p = packetExact(path)
        if p then return p, path end
    end
    -- REAL-ONLY never guesses a packet by keywords. Exact paths only.
    if fallbackWords and not Config.RealOnly then
        return packetByKeywords(fallbackWords, excluded)
    end
    return nil
end

local function safeFire(packet, ...)
    if not packet or type(packet.Fire) ~= "function" then return false, nil end
    local args = table.pack(...)
    local ok, res = pcall(function()
        return packet:Fire(table.unpack(args, 1, args.n))
    end)
    return ok, res
end

--// MOVEMENT / EQUIPMENT LOCK
local Lock = {Owner = nil, Since = 0}

local function acquire(owner, timeout)
    timeout = timeout or 8
    local t0 = os.clock()
    while ALIVE do
        if not Lock.Owner or Lock.Owner == owner or os.clock() - Lock.Since > 20 then
            Lock.Owner = owner
            Lock.Since = os.clock()
            return true
        end
        if os.clock() - t0 > timeout then return false end
        task.wait(0.05)
    end
    return false
end

local function release(owner)
    if Lock.Owner == owner then
        Lock.Owner = nil
        Lock.Since = 0
    end
end

--// PLOT / INVENTORY
local function getPlot()
    local gardens = workspace:FindFirstChild("Gardens")
    local plotId = LP:GetAttribute("PlotId")
    if gardens and plotId ~= nil then
        local direct = gardens:FindFirstChild("Plot" .. tostring(plotId))
        if direct then return direct end
    end

    if gardens then
        for _, g in ipairs(gardens:GetChildren()) do
            local uid = tonumber(g:GetAttribute("UserId") or g:GetAttribute("OwnerUserId"))
            if uid == LP.UserId then return g end
        end
    end

    for _, area in ipairs(CollectionService:GetTagged("PlantArea")) do
        local m = area:FindFirstAncestorWhichIsA("Model")
        if m then
            local uid = tonumber(m:GetAttribute("UserId") or m:GetAttribute("OwnerUserId"))
            if uid == LP.UserId then return m end
        end
    end
    return nil
end

local function countSeeds()
    local total = 0
    local function scan(container)
        if not container then return end
        for _, t in ipairs(container:GetChildren()) do
            if t:IsA("Tool") then
                local seed = t:GetAttribute("SeedTool")
                if seed ~= nil or containsAny(t.Name, {"seed"}) then
                    total += tonumber(t:GetAttribute("Count")) or 1
                end
            end
        end
    end
    scan(getBackpack())
    scan(getCharacter())
    return total
end

local function countOwnedPets()
    local count = 0
    local map = workspace:FindFirstChild("Map")
    local refs = map and map:FindFirstChild("WildPetRef")
    if refs then
        for _, ref in ipairs(refs:GetChildren()) do
            if tonumber(ref:GetAttribute("OwnerUserId") or 0) == LP.UserId then
                count += 1
            end
        end
    end
    return count
end

local function countPlants()
    local plot = getPlot()
    if not plot then return 0 end

    local folder = plot:FindFirstChild("Plants")
    if folder then return #folder:GetChildren() end

    local ids = {}
    for _, d in ipairs(plot:GetDescendants()) do
        local id = d:GetAttribute("PlantId")
        if id ~= nil then ids[tostring(id)] = true end
    end
    local n = 0
    for _ in pairs(ids) do n += 1 end
    return n
end

local function countSprinklers()
    local plot = getPlot()
    if not plot then return 0 end
    local n = 0
    for _, d in ipairs(plot:GetDescendants()) do
        if d:IsA("Model") or d:IsA("BasePart") then
            if d:GetAttribute("Sprinkler") ~= nil or containsAny(d.Name, {"sprinkler"}) then
                n += 1
            end
        end
    end
    return n
end

local function countDecaying()
    local plot = getPlot()
    if not plot then return 0 end
    local n = 0
    local seen = {}
    for _, d in ipairs(plot:GetDescendants()) do
        local decay = tonumber(d:GetAttribute("DecayAlpha"))
        if decay and decay > 0 then
            local m = d:IsA("Model") and d or d:FindFirstAncestorWhichIsA("Model")
            local key = m and tostring(m) or tostring(d)
            if not seen[key] then
                seen[key] = true
                n += 1
            end
        end
    end
    return n
end

local PreviewSellAllPacket = getPacket(
    {"NPCS.PreviewSellAll", "NPCs.PreviewSellAll"},
    {"preview", "sell", "all"}
)
local SellAllPacket = getPacket(
    {"NPCS.SellAll", "NPCs.SellAll"},
    {"sell", "all"},
    {"preview"}
)

local FruitCache = {Count = 0, Value = 0, At = 0}
local function getFruitCount()
    if os.clock() - FruitCache.At < 0.75 then
        return FruitCache.Count, FruitCache.Value
    end
    FruitCache.At = os.clock()
    if PreviewSellAllPacket then
        local ok, preview = safeFire(PreviewSellAllPacket)
        if ok and type(preview) == "table" then
            FruitCache.Count = tonumber(preview.FruitCount or preview.Count or 0) or 0
            FruitCache.Value = tonumber(preview.Value or preview.Sheckles or preview.Price or 0) or 0
        end
    end
    return FruitCache.Count, FruitCache.Value
end

local function getPlotId()
    return LP:GetAttribute("PlotId") or "?"
end

local function getPlotExp()
    return readNumberValue({"PlotExp", "PlotXP", "GardenExp", "GardenXP", "Exp"}, 0) or 0
end

--// WORLD / EVENT STATUS
local function isNight()
    local n = ReplicatedStorage:FindFirstChild("Night")
    if n and n:IsA("BoolValue") then return n.Value end
    local a = LP:GetAttribute("Night")
    if typeof(a) == "boolean" then return a end
    local t = Lighting.ClockTime
    return t >= 18 or t < 6
end

local function isFallWorld()
    for _, attr in ipairs({"World", "CurrentWorld", "Map", "Zone"}) do
        local v = LP:GetAttribute(attr)
        if v and containsAny(v, {"fall", "harvest"}) then return true end
    end

    for _, name in ipairs({"FallHarvest", "Fall Harvest", "FallWorld", "Fall World"}) do
        if workspace:FindFirstChild(name) then return true end
    end

    local map = workspace:FindFirstChild("Map")
    if map and containsAny(map.Name, {"fall", "harvest"}) then return true end
    return false
end

local function isWerewolf()
    for _, attr in ipairs({"Werewolf", "IsWerewolf", "WereWolf", "IsWereWolf"}) do
        local v = LP:GetAttribute(attr)
        if typeof(v) == "boolean" and v then return true end
        local c = getCharacter()
        if c then
            local cv = c:GetAttribute(attr)
            if typeof(cv) == "boolean" and cv then return true end
        end
    end
    return false
end

local function harvestMoonActive()
    for _, root in ipairs({ReplicatedStorage, workspace}) do
        for _, n in ipairs({"HarvestMoon", "Harvest Moon", "HarvestMoonActive"}) do
            local v = root:FindFirstChild(n, true)
            if v then
                if v:IsA("BoolValue") then return v.Value end
                return true
            end
        end
    end
    return false
end

local function findNamedDescendant(words)
    for _, d in ipairs(workspace:GetDescendants()) do
        if containsAll(d.Name, words) then return d end
    end
    return nil
end

local function bakerPresent()
    return findNamedDescendant({"baker"}) ~= nil or findNamedDescendant({"sam"}) ~= nil
end

local function hasCornucopia()
    local function scan(c)
        if not c then return false end
        for _, t in ipairs(c:GetChildren()) do
            if containsAny(t.Name, {"cornucopia"}) then return true end
        end
        return false
    end
    return scan(getBackpack()) or scan(getCharacter())
end

local function magicMailCount()
    local n = 0
    local function scan(c)
        if not c then return end
        for _, t in ipairs(c:GetChildren()) do
            if containsAll(t.Name, {"magic", "mail"}) then
                n += tonumber(t:GetAttribute("Count")) or 1
            end
        end
    end
    scan(getBackpack())
    scan(getCharacter())
    return n
end


--===========================================================================
-- CURRENT GAG2 KAITUN CONFIG HELPERS
-- These helpers implement the behavior exposed by getgenv().GAG2.
-- No guessed destructive remote is fired: inventory/plant logic uses live
-- instances/attributes, while UI-only systems use visible game controls.
--===========================================================================

local function normName(v)
    local x = lower(v)
    x = x:gsub("’", "'")
    x = x:gsub("[^%w]", "")
    return x
end

local function listHas(list, name)
    if type(list) ~= "table" then return false end
    local wanted = normName(name)
    for k, v in pairs(list) do
        if type(k) == "number" then
            if normName(v) == wanted then return true end
        elseif type(k) == "string" then
            if normName(k) == wanted and v ~= false and v ~= nil then return true end
        end
    end
    return false
end

local function mapValueByName(map, name)
    if type(map) ~= "table" then return nil end
    local wanted = normName(name)
    for k, v in pairs(map) do
        if type(k) == "string" and normName(k) == wanted then
            return v
        end
    end
    return nil
end

local function toolDisplayName(tool)
    if not tool then return nil end
    return tool:GetAttribute("SeedTool")
        or tool:GetAttribute("GearName")
        or tool:GetAttribute("ItemName")
        or tool:GetAttribute("PetName")
        or tool.Name
end

local function stackAmount(inst)
    if not inst then return 0 end
    for _, attr in ipairs({"Count", "Amount", "Stack", "Quantity"}) do
        local n = tonumber(inst:GetAttribute(attr))
        if n then return n end
    end
    if inst:IsA("ValueBase") then
        return tonumber(inst.Value) or 1
    end
    return 1
end

local function inventoryCountByName(itemName)
    local wanted = normName(itemName)
    local n = 0
    local seen = {}

    local function scan(container)
        if not container then return end
        for _, obj in ipairs(container:GetChildren()) do
            if not seen[obj] then
                local item = toolDisplayName(obj)
                if item and normName(item) == wanted then
                    seen[obj] = true
                    n += stackAmount(obj)
                end
            end
        end
    end

    scan(getBackpack())
    scan(getCharacter())

    local data = LP:FindFirstChild("Data")
    if data then
        for _, obj in ipairs(data:GetDescendants()) do
            if not seen[obj] then
                local item = obj:GetAttribute("ItemName")
                    or obj:GetAttribute("SeedName")
                    or obj:GetAttribute("GearName")
                    or obj:GetAttribute("PetName")
                if item and normName(item) == wanted then
                    seen[obj] = true
                    n += stackAmount(obj)
                end
            end
        end
    end
    return n
end

local function findInventoryTool(itemName)
    local wanted = normName(itemName)
    local function scan(container)
        if not container then return nil end
        for _, obj in ipairs(container:GetChildren()) do
            if obj:IsA("Tool") and normName(toolDisplayName(obj)) == wanted then
                return obj
            end
        end
    end
    return scan(getCharacter()) or scan(getBackpack())
end

local function getPlantName(model)
    if not model then return "" end
    return model:GetAttribute("CorePartName")
        or model:GetAttribute("SeedName")
        or model:GetAttribute("PlantName")
        or model.Name
end

local function plantMutation(model)
    if not model then return nil end
    for _, attr in ipairs({"Mutation", "MutationName", "Variant"}) do
        local v = model:GetAttribute(attr)
        if v ~= nil and tostring(v) ~= "" and lower(v) ~= "none" then
            return tostring(v)
        end
    end
    for _, attr in ipairs({"Gold", "Rainbow", "Frozen", "Glow", "Bloodlit", "Electric", "Starstruck", "Chained"}) do
        if model:GetAttribute(attr) == true then return attr end
    end
    return nil
end

local function plantWeightKg(model)
    if not model then return 0 end
    for _, attr in ipairs({"Weight", "WeightKg", "WeightKG", "KG", "Kilograms", "FruitWeight", "Mass"}) do
        local n = tonumber(model:GetAttribute(attr))
        if n then return n end
    end
    for _, d in ipairs(model:GetDescendants()) do
        for _, attr in ipairs({"Weight", "WeightKg", "WeightKG", "KG", "FruitWeight"}) do
            local n = tonumber(d:GetAttribute(attr))
            if n then return n end
        end
    end
    return 0
end

local function plantSizeMulti(model)
    if not model then return 1 end
    return tonumber(model:GetAttribute("SizeMulti")
        or model:GetAttribute("SizeMultiplier")
        or model:GetAttribute("Multiplier")) or 1
end

local function plantModels()
    local plot = getPlot()
    if not plot then return {} end
    local result, seen = {}, {}

    local folder = plot:FindFirstChild("Plants")
    if folder then
        for _, m in ipairs(folder:GetChildren()) do
            if m:IsA("Model") then
                seen[m] = true
                result[#result+1] = m
            end
        end
    end

    for _, d in ipairs(plot:GetDescendants()) do
        local m = d:IsA("Model") and d or d:FindFirstAncestorWhichIsA("Model")
        if m and not seen[m] and m:GetAttribute("PlantId") ~= nil then
            seen[m] = true
            result[#result+1] = m
        end
    end
    return result
end

local function plantCountMap()
    local out = {}
    for _, m in ipairs(plantModels()) do
        local n = normName(getPlantName(m))
        out[n] = (out[n] or 0) + 1
    end
    return out
end

local function desiredPlantAmount(seedName)
    local v = mapValueByName(Config.PlantSeeds, seedName)
    if v == nil then return nil end
    return tonumber(v) or 0
end

local function harvestAllowed(model)
    local name = getPlantName(model)

    -- "COLLECT_PLANT_IF_MUTATED" means exactly what the source config says:
    -- listed crops are collected only when they have ANY mutation.
    if listHas(Config.COLLECT_PLANT_IF_MUTATED, name) and not plantMutation(model) then
        return false
    end

    -- Hold configured plants until their live weight attribute reaches target.
    local kgTarget = mapValueByName(Config["Wait plant reach target kilogram"], name)
    if tonumber(kgTarget) and plantWeightKg(model) < tonumber(kgTarget) then
        return false
    end

    -- REAL-ONLY: SellFruitMultiplier semantics are not proven by a public
    -- implementation. Do NOT reinterpret it as SizeMulti or another value.
    -- It remains in config for compatibility but is intentionally ignored.

    return true
end

local function movementMethod()
    local m = tostring(Config.MovementMethod or "Teleport")
    if lower(m) == "tween" then return "Tween" end
    return "Teleport"
end

local function moveToCF(cf, speed)
    local hrp = getHRP()
    if not hrp or typeof(cf) ~= "CFrame" then return false end
    if movementMethod() == "Teleport" then
        hrp.CFrame = cf
        return true
    end

    local dist = (hrp.Position - cf.Position).Magnitude
    local duration = math.clamp(dist / (tonumber(speed) or 160), 0.05, 8)
    local tw = TweenService:Create(
        hrp,
        TweenInfo.new(duration, Enum.EasingStyle.Linear, Enum.EasingDirection.Out),
        {CFrame = cf}
    )
    tw:Play()
    local t0 = os.clock()
    while ALIVE and tw.PlaybackState == Enum.PlaybackState.Playing and os.clock() - t0 < duration + 1 do
        task.wait()
    end
    pcall(function() tw:Cancel() end)
    return (hrp.Position - cf.Position).Magnitude < 15
end

local function useNamedTool(itemName, moveToGarden)
    local tool = findInventoryTool(itemName)
    local hum = getHumanoid()
    if not tool or not hum then return false end

    if moveToGarden then
        local plot = getPlot()
        local cf = plot and safePivot(plot)
        if cf then
            moveToCF(cf + Vector3.new(0, 4, 0))
        end
    end

    local beforeStack = stackAmount(tool)
    local beforeUnits = totalInventoryUnits()
    local beforeSprinklers = countSprinklers()
    local beforeParent = tool.Parent
    local ok = pcall(function()
        hum:EquipTool(tool)
        task.wait(0.08)
        tool:Activate()
    end)
    if not ok then return false end

    local verified = waitUntil(1.2, function()
        if not tool.Parent then return true end
        if stackAmount(tool) < beforeStack then return true end
        if totalInventoryUnits() < beforeUnits then return true end
        if countSprinklers() > beforeSprinklers then return true end
        return false
    end)
    if verified then
        Stats.GearsUsed += 1
        setStatus("Used " .. tostring(itemName) .. " [VERIFIED]")
        return true
    end

    -- Activation was sent, but REAL-ONLY does not call it a successful use.
    setStatus("Gear activation unverified: " .. tostring(itemName))
    return false
end

local function configHomeWorld()
    return tostring(Config.World or (Config.PreferFallWorld and "FallHarvest" or "Main"))
end

local function currentWorldKey()
    return isFallWorld() and "FallHarvest" or "Main"
end

local function protectedFromShovel(name)
    return listHas(Config.DONT_SHOVEL_PLANTS, name)
end

local function itemNeededForOtherWorld(itemName)
    local seedLimit = mapValueByName(Config.SeedInventoryLimit, itemName)
    if tonumber(seedLimit) then
        return inventoryCountByName(itemName) < tonumber(seedLimit)
    end
    local gearLimit = mapValueByName(Config.GearInventoryLimit, itemName)
    if tonumber(gearLimit) then
        return inventoryCountByName(itemName) < tonumber(gearLimit)
    end
    return inventoryCountByName(itemName) == 0
end


--// CORE: AUTO HARVEST
local HarvestDebounce = {}
local HarvestCounted = {}
local CollectFruitPacket = getPacket(
    {"Garden.CollectFruit"},
    {"garden", "collect", "fruit"}
)

task.spawn(function()
    while ALIVE do
        if Config.AutoHarvest and CollectFruitPacket then
            local list = {}
            for _, prompt in ipairs(CollectionService:GetTagged("HarvestPrompt")) do
                if prompt:IsA("ProximityPrompt") and prompt.Parent and prompt:IsDescendantOf(workspace) then
                    local m = prompt.Parent:FindFirstAncestorWhichIsA("Model")
                    if m and m:GetAttribute("PlantId") ~= nil then
                        local uid = tonumber(m:GetAttribute("UserId") or m:GetAttribute("OwnerUserId"))
                        if (uid == nil or uid == LP.UserId) and harvestAllowed(m) then
                            list[#list + 1] = {
                                model = m,
                                value = Config.HarvestHighestValue and valueOf(m) or 0
                            }
                        end
                    end
                end
            end

            if Config.HarvestHighestValue then
                table.sort(list, function(a,b) return a.value > b.value end)
            end

            for _, entry in ipairs(list) do
                if not (ALIVE and Config.AutoHarvest) then break end
                local m = entry.model
                if m and m.Parent then
                    local pid = m:GetAttribute("PlantId")
                    local fid = m:GetAttribute("FruitId") or ""
                    local key = tostring(pid) .. "|" .. tostring(fid)
                    local now = os.clock()
                    if not HarvestDebounce[key] or now - HarvestDebounce[key] > 0.15 then
                        HarvestDebounce[key] = now
                        local beforeFruit = select(1, getFruitCount())
                        local ok = safeFire(CollectFruitPacket, pid, fid)
                        if ok and not HarvestCounted[key] then
                            local verified = waitUntil(0.8, function()
                                FruitCache.At = 0
                                local afterFruit = select(1, getFruitCount())
                                return afterFruit > beforeFruit or not m.Parent
                            end)
                            if verified then
                                HarvestCounted[key] = now
                                Stats.Harvested += 1
                                setStatus("Harvested " .. tostring(m:GetAttribute("CorePartName") or m:GetAttribute("SeedName") or "fruit") .. " [VERIFIED]")
                            end
                        end
                    end
                end
            end

            for k, t in pairs(HarvestCounted) do
                if os.clock() - t > 15 then HarvestCounted[k] = nil end
            end
            if #list == 0 then table.clear(HarvestDebounce) end
        end
        RunService.Heartbeat:Wait()
    end
end)

--// CORE: AUTO PLANT
local PlantSeedPacket = getPacket(
    {"Plant.PlantSeed"},
    {"plant", "seed"},
    {"shop", "purchase"}
)

local function seedTools()
    local out = {}
    local function scan(c)
        if not c then return end
        for _, t in ipairs(c:GetChildren()) do
            if t:IsA("Tool") and t:GetAttribute("SeedTool") ~= nil then
                out[#out + 1] = t
            end
        end
    end
    scan(getBackpack())
    scan(getCharacter())
    return out
end

local function groundPointUnder(pos)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Include
    params.FilterDescendantsInstances = CollectionService:GetTagged("PlantArea")
    local r = workspace:Raycast(pos + Vector3.new(0, 12, 0), Vector3.new(0, -80, 0), params)
    return r and r.Position or nil
end

local SavedStackPoint = nil

local function autoPlantOnce()
    if not PlantSeedPacket then return end
    local plot = getPlot()
    if not plot then return end

    local hardLimit = tonumber(Config.LimitPlants) or math.huge
    local totalPlants = countPlants()
    if totalPlants >= hardLimit then return end

    local tools = seedTools()
    if #tools == 0 then return end
    if not acquire("Plant", 2) then return end

    local counts = plantCountMap()
    local hum = getHumanoid()

    local function plantAllowance(seedName, toolCount)
        local remainingTotal = math.max(0, hardLimit - totalPlants)
        if remainingTotal <= 0 then return 0 end

        local target = desiredPlantAmount(seedName)
        if target ~= nil then
            if target <= 0 then return 0 end
            local current = counts[normName(seedName)] or 0
            local need = math.max(0, target - current)
            return math.min(toolCount, need, remainingTotal)
        end

        -- If PlantSeeds exists, it is an explicit planting whitelist.
        if type(Config.PlantSeeds) == "table" and next(Config.PlantSeeds) ~= nil then
            return 0
        end

        return math.min(toolCount, remainingTotal)
    end

    local function markPlanted(seedName)
        totalPlants += 1
        local k = normName(seedName)
        counts[k] = (counts[k] or 0) + 1
        Stats.Planted += 1
        setStatus("Planted " .. tostring(seedName) .. " [VERIFIED]")
    end

    local okRun, err = pcall(function()
        if Config.PlantMode == "stack" then
            local pt = SavedStackPoint
            if not pt then
                local hrp = getHRP()
                pt = hrp and (groundPointUnder(hrp.Position) or (hrp.Position - Vector3.new(0, 2.5, 0)))
                SavedStackPoint = pt
            end
            if not pt then return end

            for _, tool in ipairs(tools) do
                if not Config.AutoPlant or totalPlants >= hardLimit then break end
                local seedName = tool:GetAttribute("SeedTool")
                local count = tonumber(tool:GetAttribute("Count")) or 1
                local allowed = plantAllowance(seedName, count)

                if allowed > 0 then
                    if hum then pcall(function() hum:EquipTool(tool) end) end
                    for _ = 1, allowed do
                        if not tool.Parent or not Config.AutoPlant or totalPlants >= hardLimit then break end
                        local beforePlants = countPlants()
                        local beforeStack = stackAmount(tool)
                        local ok = safeFire(PlantSeedPacket, pt, seedName, tool)
                        if ok then
                            local verified = waitUntil(0.7, function()
                                return countPlants() > beforePlants or (tool.Parent and stackAmount(tool) < beforeStack) or not tool.Parent
                            end)
                            if verified then markPlanted(seedName) end
                        end
                        task.wait(0.08)
                    end
                end
            end
            return
        end

        local CELL, MIN2 = 2, 1.3 * 1.3
        local buckets = {}
        local function bucketKey(cx,cz) return tostring(cx) .. "," .. tostring(cz) end
        local function addPoint(p)
            local cx, cz = math.floor(p.X / CELL), math.floor(p.Z / CELL)
            local k = bucketKey(cx,cz)
            buckets[k] = buckets[k] or {}
            buckets[k][#buckets[k]+1] = p
        end
        local function tooClose(p)
            local cx, cz = math.floor(p.X / CELL), math.floor(p.Z / CELL)
            for dx=-1,1 do
                for dz=-1,1 do
                    local b = buckets[bucketKey(cx+dx, cz+dz)]
                    if b then
                        for _,q in ipairs(b) do
                            local x,z = p.X-q.X, p.Z-q.Z
                            if x*x + z*z < MIN2 then return true end
                        end
                    end
                end
            end
            return false
        end

        local plants = plot:FindFirstChild("Plants")
        if plants then
            for _, pl in ipairs(plants:GetChildren()) do
                local cf = safePivot(pl)
                if cf then addPoint(cf.Position) end
            end
        end

        local slots = {}
        local gap = tonumber(Config.PlantGap) or 2.5
        for _, area in ipairs(CollectionService:GetTagged("PlantArea")) do
            if area:IsA("BasePart") and area:IsDescendantOf(plot) and area.Size.Y < 2 then
                local sx, sz = area.Size.X, area.Size.Z
                local lx = -sx/2 + gap/2
                while lx < sx/2 do
                    local lz = -sz/2 + gap/2
                    while lz < sz/2 do
                        local p = (area.CFrame * CFrame.new(lx, area.Size.Y/2 + 0.05, lz)).Position
                        if not tooClose(p) then
                            addPoint(p)
                            slots[#slots+1] = p
                        end
                        lz += gap
                    end
                    lx += gap
                end
            end
        end
        if #slots == 0 then return end

        local si = 1
        for _, tool in ipairs(tools) do
            if si > #slots or not Config.AutoPlant or totalPlants >= hardLimit then break end
            local seedName = tool:GetAttribute("SeedTool")
            local count = tonumber(tool:GetAttribute("Count")) or 1
            local allowed = plantAllowance(seedName, count)

            if allowed > 0 then
                if hum then pcall(function() hum:EquipTool(tool) end) end
                for _ = 1, allowed do
                    if si > #slots or not tool.Parent or not Config.AutoPlant or totalPlants >= hardLimit then break end
                    local pos = slots[si]
                    si += 1
                    local beforePlants = countPlants()
                    local beforeStack = stackAmount(tool)
                    local ok = safeFire(PlantSeedPacket, pos, seedName, tool)
                    if ok then
                        local verified = waitUntil(0.7, function()
                            return countPlants() > beforePlants or (tool.Parent and stackAmount(tool) < beforeStack) or not tool.Parent
                        end)
                        if verified then markPlanted(seedName) end
                    end
                    task.wait(0.08)
                end
            end
        end
    end)

    if not okRun then dbg("Plant error:", err) end
    release("Plant")
end

task.spawn(function()
    while ALIVE do
        if Config.AutoPlant then pcall(autoPlantOnce) end
        task.wait(0.75)
    end
end)

--// CORE: AUTO SELL
task.spawn(function()
    while ALIVE do
        if Config.AutoSell and SellAllPacket then
            local fruitCount = getFruitCount()
            local cap = math.max(1, tonumber(getFruitCapacity()) or Config.FruitCapacityFallback)
            local threshold = math.max(Config.SellMinimumFruit or 1, math.floor(cap * ((Config.SellAtPercent or 80)/100)))

            if fruitCount >= threshold or (cap <= 1 and fruitCount > 0) then
                local before = getMoney()
                local beforeFruit = fruitCount
                local ok = safeFire(SellAllPacket)
                if ok then
                    local verified = waitUntil(1.2, function()
                        FruitCache.At = 0
                        local afterFruit = select(1, getFruitCount())
                        return getMoney() > before or afterFruit < beforeFruit
                    end)
                    if verified then
                        local after = getMoney()
                        if after > before then Stats.Earned += (after - before) end
                        Stats.Sold += 1
                        FruitCache.At = 0
                        setStatus("Sold all fruits [VERIFIED]")
                    end
                end
            end
        end
        task.wait(0.35)
    end
end)

--// STOCK HELPERS
local function stockFolder(shop)
    local sv = ReplicatedStorage:FindFirstChild("StockValues")
    if not sv then return nil end

    local direct = sv:FindFirstChild(shop)
    if direct then return direct:FindFirstChild("Items") or direct end

    local wanted = normName(shop)
    for _, child in ipairs(sv:GetChildren()) do
        local n = normName(child.Name)
        if n == wanted or string.find(n, wanted, 1, true) or string.find(wanted, n, 1, true) then
            return child:FindFirstChild("Items") or child
        end
    end
    return nil
end

local function canSpend()
    return getMoney() > (tonumber(Config.ReserveSheckles) or 0)
end

-- Config.Seeds/Gears/Crates from the full catalog remain supported.
local function listAllowsItem(list, itemName)
    if type(list) ~= "table" then return true end
    local wanted = normName(itemName)

    local function scan(t, depth)
        if type(t) ~= "table" or depth > 8 then return false end
        for k, v in pairs(t) do
            if type(k) == "string" and type(v) == "boolean" and normName(k) == wanted then
                return v == true
            elseif type(v) == "table" and scan(v, depth + 1) then
                return true
            end
        end
        return false
    end
    return scan(list, 0)
end

local function isOtherWorldShopItem(itemName)
    return mapValueByName(Config.BuyItemInOtherWorld, itemName) ~= nil
end

local function seedPurchaseAllowance(itemName, stock)
    stock = tonumber(stock) or 0
    if stock <= 0 then return 0 end
    if listHas(Config["seed dont buy"], itemName) then return 0 end
    if not listAllowsItem(Config.Seeds, itemName) then return 0 end

    if type(Config.SeedInventoryLimit) == "table" then
        local limit = mapValueByName(Config.SeedInventoryLimit, itemName)
        if limit == nil then
            -- With an explicit inventory map, only mapped seeds and explicit
            -- cross-world shopping targets are allowed.
            if not isOtherWorldShopItem(itemName) then return 0 end
            return stock
        end
        limit = tonumber(limit) or 0
        if limit <= 0 then return 0 end
        return math.max(0, math.min(stock, limit - inventoryCountByName(itemName)))
    end

    return stock
end

local function gearPurchaseAllowance(itemName, stock)
    stock = tonumber(stock) or 0
    if stock <= 0 then return 0 end
    if tonumber(Config.BuyGearMinSheckles) and getMoney() < tonumber(Config.BuyGearMinSheckles) then
        return 0
    end

    if type(Config.BuyGearShop) == "table" then
        if not listHas(Config.BuyGearShop, itemName) and not isOtherWorldShopItem(itemName) then return 0 end
    elseif not listAllowsItem(Config.Gears, itemName) then
        return 0
    end

    local limit = mapValueByName(Config.GearInventoryLimit, itemName)
    if limit ~= nil then
        limit = tonumber(limit) or 0
        if limit <= 0 then return 0 end
        return math.max(0, math.min(stock, limit - inventoryCountByName(itemName)))
    end
    return stock
end

local function cratePurchaseAllowance(itemName, stock)
    stock = tonumber(stock) or 0
    if stock <= 0 then return 0 end

    if type(Config.BuyCrateShop) == "table" then
        if not listHas(Config.BuyCrateShop, itemName) then return 0 end
    elseif not listAllowsItem(Config.Crates, itemName) then
        return 0
    end

    local limit = mapValueByName(Config.CrateInventoryLimit, itemName)
    if limit ~= nil then
        limit = tonumber(limit) or 0
        if limit <= 0 then return 0 end
        return math.max(0, math.min(stock, limit - inventoryCountByName(itemName)))
    end
    return stock
end

local PurchaseSeedPacket = getPacket(
    {"SeedShop.PurchaseSeed"},
    {"seed", "shop", "purchase"}
)
local PurchaseGearPacket = getPacket(
    {"GearShop.PurchaseGear"},
    {"gear", "shop", "purchase"}
)
local PurchaseCratePacket = getPacket(
    {"CrateShop.PurchaseCrate"},
    {"crate", "purchase"}
)


local function verifiedPurchase(packet, itemName, stockValue)
    if not packet then return false end
    local beforeInv = inventoryCountByName(itemName)
    local beforeMoney = getMoney()
    local beforeStock = stockValue and tonumber(stockValue.Value) or nil
    local ok = safeFire(packet, itemName)
    if not ok then return false end
    return waitUntil(1.2, function()
        local afterStock = stockValue and tonumber(stockValue.Value) or nil
        return inventoryCountByName(itemName) > beforeInv
            or getMoney() < beforeMoney
            or (beforeStock and afterStock and afterStock < beforeStock)
    end)
end

task.spawn(function()
    while ALIVE do
        if Config.AutoBuySeeds and PurchaseSeedPacket and canSpend() then
            local f = stockFolder("SeedShop")
            local bought = 0
            if f then
                for _, v in ipairs(f:GetChildren()) do
                    if not Config.AutoBuySeeds or bought >= (Config.MaxSeedPurchasesCycle or 30) then break end
                    if v:IsA("ValueBase") and tonumber(v.Value) and v.Value > 0 then
                        local allowance = seedPurchaseAllowance(v.Name, v.Value)
                        local n = math.min(allowance, (Config.MaxSeedPurchasesCycle or 30) - bought)
                        for _ = 1, n do
                            if not canSpend() then break end
                            if verifiedPurchase(PurchaseSeedPacket, v.Name, v) then
                                bought += 1
                                setStatus("Bought seed: " .. v.Name .. " [VERIFIED]")
                            end
                            task.wait(0.08)
                        end
                    end
                end
            end
        end
        task.wait(1.5)
    end
end)

task.spawn(function()
    while ALIVE do
        if Config.AutoBuyGears and PurchaseGearPacket and canSpend() then
            local f = stockFolder("GearShop")
            local bought = 0
            if f then
                for _, v in ipairs(f:GetChildren()) do
                    if not Config.AutoBuyGears or bought >= (Config.MaxGearPurchasesCycle or 8) then break end
                    if v:IsA("ValueBase") and tonumber(v.Value) and v.Value > 0 then
                        local allowance = gearPurchaseAllowance(v.Name, v.Value)
                        local n = math.min(allowance, (Config.MaxGearPurchasesCycle or 8) - bought)
                        for _ = 1, n do
                            if not canSpend() then break end
                            if verifiedPurchase(PurchaseGearPacket, v.Name, v) then
                                bought += 1
                                setStatus("Bought gear: " .. v.Name .. " [VERIFIED]")
                            end
                            task.wait(0.10)
                        end
                    end
                end
            end
        end
        task.wait(2)
    end
end)

task.spawn(function()
    while ALIVE do
        if Config.AutoBuyCrates and PurchaseCratePacket and canSpend() then
            local f = stockFolder("CrateShop") or stockFolder("PropShop")
            local bought = 0
            if f then
                for _, v in ipairs(f:GetChildren()) do
                    if not Config.AutoBuyCrates or bought >= (Config.MaxCratePurchasesCycle or 5) then break end
                    if v:IsA("ValueBase") and tonumber(v.Value) and v.Value > 0 then
                        local allowance = cratePurchaseAllowance(v.Name, v.Value)
                        local n = math.min(allowance, (Config.MaxCratePurchasesCycle or 5) - bought)
                        for _ = 1, n do
                            if not canSpend() then break end
                            if verifiedPurchase(PurchaseCratePacket, v.Name, v) then
                                bought += 1
                                setStatus("Bought crate: " .. v.Name .. " [VERIFIED]")
                            end
                            task.wait(0.12)
                        end
                    end
                end
            end
        end
        task.wait(2.5)
    end
end)

--// WILD PET TAME / CONFIGURED PET BUYING
local RARITY_RANK = {
    Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5,
    Mythic = 6, Mythical = 6, Godly = 7, Divine = 8, Secret = 9, Super = 10,
    Prismatic = 11,
}

local WildPetTamePacket = getPacket(
    {"Pets.WildPetTame"},
    {"pet", "wild", "tame"}
)


-- Core support is based only on exact packet paths in REAL-ONLY mode.
setSupport("Harvest", CollectFruitPacket and "SUPPORTED" or "WAITING", CollectFruitPacket and "Garden.CollectFruit" or "packet missing")
setSupport("Plant", PlantSeedPacket and "SUPPORTED" or "WAITING", PlantSeedPacket and "Plant.PlantSeed" or "packet missing")
setSupport("Sell", SellAllPacket and "SUPPORTED" or "WAITING", SellAllPacket and "NPCS.SellAll" or "packet missing")
setSupport("SeedShop", PurchaseSeedPacket and "SUPPORTED" or "WAITING", PurchaseSeedPacket and "exact packet" or "packet missing")
setSupport("GearShop", PurchaseGearPacket and "SUPPORTED" or "WAITING", PurchaseGearPacket and "exact packet" or "packet missing")
setSupport("CrateShop", PurchaseCratePacket and "SUPPORTED" or "WAITING", PurchaseCratePacket and "exact packet" or "packet missing")
setSupport("WildPet", WildPetTamePacket and "SUPPORTED" or "WAITING", WildPetTamePacket and "Pets.WildPetTame" or "packet missing")
setSupport("PetUI", "WAITING", "requires verified live pet UI")
setSupport("WorldTravel", "WAITING", "requires verified travel prompt")
setSupport("Eclipse", "WAITING", "requires observable merge")
setSupport("Auction", "WAITING", "requires money/item change")
setSupport("Mail", "WAITING", "requires inventory change")
setSupport("Claims", "WAITING", "requires observable claim change")
setSupport("SellFruitMultiplier", "UNSUPPORTED", "semantics not publicly verified; ignored")
setSupport("EventSeedMarkers", "UNSUPPORTED", "marker-only teleport disabled; real drops still collected")

local function rarityRank(name)
    return RARITY_RANK[tostring(name)] or 0
end

local function petNameOf(ref)
    return ref and (ref:GetAttribute("PetName") or ref:GetAttribute("Name") or ref.Name) or ""
end

local function petVariantOf(ref)
    if not ref then return "Normal" end
    local variant = ref:GetAttribute("Variant")
        or ref:GetAttribute("Size")
        or ref:GetAttribute("SizeType")
        or ref:GetAttribute("Mutation")

    local flags = {
        {"Rainbow", "Rainbow"},
        {"Mega", "Mega"},
        {"Huge", "Huge"},
        {"Big", "Big"},
    }
    for _, pair in ipairs(flags) do
        if ref:GetAttribute(pair[1]) == true then return pair[2] end
    end

    local text = tostring(variant or "")
    for _, name in ipairs({"Rainbow", "Mega", "Huge", "Big"}) do
        if containsAny(text, {name}) or containsAny(ref.Name, {name}) then
            return name
        end
    end
    return "Normal"
end

local SessionPetPurchases = {}

local function desiredPetLimit(petName, variant)
    if type(Config.BuyPets) ~= "table" then return nil end
    local spec = mapValueByName(Config.BuyPets, petName)
    if spec == nil then return nil end

    if type(spec) == "number" then return spec end
    if spec == math.huge then return math.huge end
    if type(spec) ~= "table" then return nil end

    local v = mapValueByName(spec, variant)
    if v == nil and variant == "Normal" then
        v = mapValueByName(spec, "Normal")
    end
    return tonumber(v)
end

local function ownedPetCount(petName, variant)
    local wantedName = normName(petName)
    local wantedVariant = variant and normName(variant) or nil
    local count, seen = 0, {}

    local map = workspace:FindFirstChild("Map")
    local refs = map and map:FindFirstChild("WildPetRef")
    if refs then
        for _, ref in ipairs(refs:GetChildren()) do
            if tonumber(ref:GetAttribute("OwnerUserId") or 0) == LP.UserId then
                local n = normName(petNameOf(ref))
                local v = normName(petVariantOf(ref))
                if n == wantedName and (not wantedVariant or v == wantedVariant) then
                    seen[ref] = true
                    count += 1
                end
            end
        end
    end

    -- Some builds mirror owned pets under Data with PetName/PetId attributes.
    local data = LP:FindFirstChild("Data")
    if data then
        for _, obj in ipairs(data:GetDescendants()) do
            if not seen[obj] then
                local n = obj:GetAttribute("PetName")
                if n and normName(n) == wantedName then
                    local v = normName(obj:GetAttribute("Variant") or obj:GetAttribute("SizeType") or "Normal")
                    if not wantedVariant or v == wantedVariant then
                        seen[obj] = true
                        count += stackAmount(obj)
                    end
                end
            end
        end
    end

    local key = wantedName .. "|" .. tostring(wantedVariant or "*")
    local session = SessionPetPurchases[key] or 0
    return math.max(count, session)
end

local function petWantedByConfig(ref)
    if type(Config.BuyPets) ~= "table" then return nil end
    local name = petNameOf(ref)
    local variant = petVariantOf(ref)
    local limit = desiredPetLimit(name, variant)
    if limit == nil or limit <= 0 then return false end
    if limit == math.huge then return true end
    return ownedPetCount(name, variant) < limit
end

local function bestWildPet()
    local map = workspace:FindFirstChild("Map")
    local refs = map and map:FindFirstChild("WildPetRef")
    if not refs then return nil end

    local explicitBuyPets = type(Config.BuyPets) == "table"
    local minRank = rarityRank(Config.MinimumPetRarity or "Rare")
    local best, bestScore = nil, -math.huge

    for _, ref in ipairs(refs:GetChildren()) do
        if ref:IsA("BasePart") and tonumber(ref:GetAttribute("OwnerUserId") or 0) == 0 then
            local price = tonumber(ref:GetAttribute("Price") or 0) or 0
            if price <= (Config.PetPriceCap or math.huge) and price <= getMoney() then
                local allowed
                if explicitBuyPets then
                    allowed = petWantedByConfig(ref)
                else
                    allowed = rarityRank(ref:GetAttribute("Rarity")) >= minRank
                end

                if allowed then
                    local variantRank = ({Normal=0, Big=2, Huge=4, Mega=6, Rainbow=8})[petVariantOf(ref)] or 0
                    local score = rarityRank(ref:GetAttribute("Rarity")) * 1000000 + variantRank * 100000 + price
                    if score > bestScore then
                        best, bestScore = ref, score
                    end
                end
            end
        end
    end
    return best
end

task.spawn(function()
    while ALIVE do
        if Config.AutoTameWildPets and WildPetTamePacket then
            local pet = bestWildPet()
            local hrp = getHRP()
            if pet and hrp and acquire("Pet", 2) then
                local saved = hrp.CFrame
                local petName = petNameOf(pet)
                local petVariant = petVariantOf(pet)
                local t0 = os.clock()

                while ALIVE and Config.AutoTameWildPets and pet.Parent
                    and tonumber(pet:GetAttribute("OwnerUserId") or 0) == 0
                    and os.clock() - t0 < 35 do

                    local cf = CFrame.new(pet.Position + Vector3.new(0,3,2), pet.Position)
                    moveToCF(cf)
                    safeFire(WildPetTamePacket, pet)
                    task.wait(0.12)
                end

                if pet.Parent and tonumber(pet:GetAttribute("OwnerUserId") or 0) == LP.UserId then
                    Stats.PetsBought += 1
                    local key = normName(petName) .. "|" .. normName(petVariant)
                    SessionPetPurchases[key] = (SessionPetPurchases[key] or 0) + 1
                    setStatus("Tamed " .. petVariant .. " " .. tostring(petName))
                end

                local h = getHRP()
                if h then moveToCF(saved) end
                release("Pet")
            end
        end
        task.wait(0.65)
    end
end)

--// AUTO EVENT SEED LOCATIONS
task.spawn(function()
    while ALIVE do
        if Config.AutoCollectEventSeeds and not Config.RealOnly then
            local map = workspace:FindFirstChild("Map")
            local locs = map and (
                map:FindFirstChild("SeedPackSpawnServerLocations")
                or map:FindFirstChild("SeedSpawnServerLocations")
                or map:FindFirstChild("EventSeedLocations")
            )

            local hrp = getHRP()
            if locs and hrp and #locs:GetChildren() > 0 and acquire("EventSeeds", 1) then
                local saved = hrp.CFrame
                for _, marker in ipairs(locs:GetChildren()) do
                    if not Config.AutoCollectEventSeeds then break end
                    local cf = safePivot(marker)
                    local h = getHRP()
                    if cf and h then
                        h.CFrame = cf + Vector3.new(0,3,0)
                        setStatus("Collecting event seed")
                        task.wait(0.25)
                    end
                end
                local h = getHRP()
                if h then h.CFrame = saved end
                release("EventSeeds")
            end
        end
        task.wait(1)
    end
end)

--// TOOL AUTO-OPEN (Eggs / Packs / Crates)
local ToolDebounce = {}

local function classifyOpenable(tool)
    if not tool:IsA("Tool") then return nil end
    local n = lower(tool.Name)
    if string.find(n, "seed pack", 1, true) or string.find(n, "harvest pack", 1, true) then
        return "seedpack"
    end
    if string.find(n, "egg", 1, true) then return "egg" end
    if string.find(n, "crate", 1, true) then return "crate" end
    return nil
end

local function activateTool(tool)
    local hum = getHumanoid()
    if not hum or not tool then return false end
    pcall(function() hum:EquipTool(tool) end)
    task.wait(0.05)
    local ok = pcall(function() tool:Activate() end)
    return ok
end

task.spawn(function()
    while ALIVE do
        local bp = getBackpack()
        if bp then
            for _, tool in ipairs(bp:GetChildren()) do
                if not ALIVE then break end
                local kind = classifyOpenable(tool)
                local allowed = false
                if kind == "seedpack" then
                    if type(Config.OpenSeedPacks) == "table" then
                        allowed = listHas(Config.OpenSeedPacks, tool.Name)
                    else
                        allowed = Config.AutoOpenSeedPacks
                    end
                elseif kind == "egg" then
                    if type(Config.OpenEggs) == "table" then
                        allowed = listHas(Config.OpenEggs, tool.Name)
                    else
                        allowed = Config.AutoOpenEggs
                    end
                elseif kind == "crate" then
                    allowed = Config.AutoOpenCrates
                end

                if allowed then
                    local key = tostring(tool)
                    if not ToolDebounce[key] or os.clock() - ToolDebounce[key] > 2 then
                        ToolDebounce[key] = os.clock()
                        if acquire("OpenTool", 1) then
                            local toolName = tool.Name
                            local beforeStack = stackAmount(tool)
                            local beforeUnits = totalInventoryUnits()
                            if activateTool(tool) then
                                local verified = waitUntil(1.5, function()
                                    return not tool.Parent
                                        or (tool.Parent and stackAmount(tool) < beforeStack)
                                        or totalInventoryUnits() ~= beforeUnits
                                end)
                                if verified then
                                    if kind == "seedpack" then Stats.SeedPacks += 1 end
                                    if kind == "egg" then Stats.EggsOpened += 1 end
                                    if kind == "crate" then Stats.CratesOpened += 1 end
                                    setStatus("Opened " .. toolName .. " [VERIFIED]")
                                else
                                    setStatus("Open action unverified: " .. toolName)
                                end
                            end
                            release("OpenTool")
                        end
                    end
                end
            end
        end
        task.wait(0.8)
    end
end)

--// PROMPT / GUI AUTOMATION FOR CURRENT UPDATE
local function promptText(prompt)
    return lower((prompt.ActionText or "") .. " " .. (prompt.ObjectText or "") .. " " .. prompt.Name .. " " .. (prompt.Parent and prompt.Parent.Name or ""))
end

local function triggerPrompt(prompt)
    if not prompt or not prompt.Parent then return false end

    if fireproximityprompt then
        local ok = pcall(fireproximityprompt, prompt)
        if ok then return true end
    end

    local hrp = getHRP()
    local saved = hrp and hrp.CFrame
    local cf = safePivot(prompt.Parent)
    if hrp and cf then hrp.CFrame = cf + Vector3.new(0,2,0) end
    task.wait(0.08)

    local ok = pcall(function()
        prompt:InputHoldBegin()
        task.wait(math.max(0.05, prompt.HoldDuration or 0))
        prompt:InputHoldEnd()
    end)

    if hrp and saved then hrp.CFrame = saved end
    return ok
end

local function visibleTextOf(obj)
    if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
        return tostring(obj.Text or "")
    end
    return ""
end

local function ancestorHasWords(obj, words)
    local cur = obj
    for _ = 1, 7 do
        if not cur then break end
        local combined = cur.Name
        for _, d in ipairs(cur:GetChildren()) do
            if d:IsA("TextLabel") or d:IsA("TextButton") then
                combined ..= " " .. tostring(d.Text)
            end
        end
        if containsAll(combined, words) then return true end
        cur = cur.Parent
    end
    return false
end

local function activateButton(btn)
    if not btn or not btn.Visible or not btn.Active then return false end

    if firesignal then
        local ok = pcall(function()
            firesignal(btn.Activated)
        end)
        if ok then return true end
    end

    if getconnections then
        local ok = pcall(function()
            for _, c in ipairs(getconnections(btn.Activated)) do
                if c.Fire then c:Fire() end
            end
        end)
        if ok then return true end
    end

    local pos, size = btn.AbsolutePosition, btn.AbsoluteSize
    if size.X > 0 and size.Y > 0 then
        local x = math.floor(pos.X + size.X/2)
        local y = math.floor(pos.Y + size.Y/2)
        local ok = pcall(function()
            VirtualInputManager:SendMouseButtonEvent(x,y,0,true,game,0)
            task.wait(0.03)
            VirtualInputManager:SendMouseButtonEvent(x,y,0,false,game,0)
        end)
        return ok
    end
    return false
end

local function findVisibleButton(textWords, ancestorWords)
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return nil end
    for _, d in ipairs(pg:GetDescendants()) do
        if d:IsA("TextButton") and d.Visible and containsAll(d.Text, textWords) then
            if not ancestorWords or ancestorHasWords(d, ancestorWords) then
                return d
            end
        end
    end
    return nil
end


--===========================================================================
-- ADVANCED CONFIG MODULES (from the supplied GAG2 config)
--===========================================================================

local function findPromptByWords(words)
    local hrp = getHRP()
    local best, bestDist = nil, math.huge
    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("ProximityPrompt") then
            local tx = promptText(d)
            if containsAny(tx, words) then
                local cf = safePivot(d.Parent)
                local dist = (hrp and cf) and (hrp.Position - cf.Position).Magnitude or 0
                if dist < bestDist then
                    best, bestDist = d, dist
                end
            end
        end
    end
    return best
end

local function ensureWorld(target)
    target = tostring(target or "Main")
    local wantFall = lower(target) == "fallharvest" or lower(target) == "fall harvest"
    if wantFall == isFallWorld() then
        setSupport("WorldTravel", "SUPPORTED", "world state verified")
        return true
    end

    local prompt
    if wantFall then
        prompt = findPromptByWords({"fall harvest", "fall world", "explorer ethan"})
    else
        prompt = findPromptByWords({"garden valley", "main world", "return", "explorer ethan"})
    end

    if prompt then
        local cf = safePivot(prompt.Parent)
        if cf then moveToCF(cf + Vector3.new(0, 2, 0)) end
        triggerPrompt(prompt)
    end

    -- Some world travel is dialogue-driven, so use only a matching visible
    -- button after opening the legitimate NPC prompt.
    local button
    if wantFall then
        button = findVisibleButton({"fall", "harvest"}) or findVisibleButton({"travel"}, {"fall"})
    else
        button = findVisibleButton({"garden", "valley"}) or findVisibleButton({"return"}, {"garden"})
    end
    if button then activateButton(button) end

    local t0 = os.clock()
    while ALIVE and os.clock() - t0 < 10 do
        if wantFall == isFallWorld() then
            setStatus("World: " .. (wantFall and "FallHarvest" or "Main"))
            setSupport("WorldTravel", "SUPPORTED", "destination verified")
            return true
        end
        task.wait(0.25)
    end
    setSupport("WorldTravel", "WAITING", prompt and "travel not confirmed" or "travel prompt missing")
    return false
end

-- Home-world owner + cross-world shopping.
local CrossWorldBusy = false
local LastCrossTrip = {}

task.spawn(function()
    while ALIVE do
        if not CrossWorldBusy then
            local home = configHomeWorld()
            if currentWorldKey() ~= home then
                ensureWorld(home)
            end
        end
        task.wait(8)
    end
end)

task.spawn(function()
    while ALIVE do
        if type(Config.BuyItemInOtherWorld) == "table" and not CrossWorldBusy then
            local home = configHomeWorld()
            for itemName, targetWorld in pairs(Config.BuyItemInOtherWorld) do
                if not ALIVE then break end
                targetWorld = tostring(targetWorld)
                local key = targetWorld .. "|" .. tostring(itemName)
                if targetWorld ~= currentWorldKey()
                    and itemNeededForOtherWorld(itemName)
                    and (not LastCrossTrip[key] or os.clock() - LastCrossTrip[key] > 120) then

                    CrossWorldBusy = true
                    LastCrossTrip[key] = os.clock()
                    setStatus("Cross-world shop: " .. tostring(itemName))

                    if ensureWorld(targetWorld) then
                        -- Shop loops use the real StockValues/Networking packet.
                        task.wait(12)
                    end

                    if currentWorldKey() ~= home then
                        ensureWorld(home)
                    end
                    CrossWorldBusy = false
                    break
                end
            end
        end
        task.wait(15)
    end
end)

-- RAM cap from config. It intentionally kicks instead of pretending to free
-- memory after the client exceeds the requested threshold.
task.spawn(function()
    while ALIVE do
        local limit = tonumber(Config.RamKickLimit)
        if limit and limit > 0 then
            local ok, mb = pcall(function()
                return RobloxStats:GetTotalMemoryUsageMb()
            end)
            if ok and tonumber(mb) and mb >= limit then
                LP:Kick(string.format("OneClick GAG2: RAM %.0fMB >= limit %.0fMB", mb, limit))
                return
            end
        end
        task.wait(10)
    end
end)

-- Gear/consumable use -------------------------------------------------------
task.spawn(function()
    while ALIVE do
        if type(Config.UseGear) == "table" then
            for _, gearName in ipairs(Config.UseGear) do
                if not ALIVE then break end
                if findInventoryTool(gearName) and acquire("UseGear", 1) then
                    useNamedTool(gearName, true)
                    release("UseGear")
                    task.wait(0.35)
                end
            end
        end
        task.wait(4)
    end
end)

task.spawn(function()
    while ALIVE do
        local h = Config.AutoUseHarp
        if type(h) == "table" and h.Enabled and getMoney() >= (tonumber(h.MinSheckles) or 0) then
            if findInventoryTool("Harp") and acquire("Harp", 1) then
                useNamedTool("Harp", false)
                release("Harp")
            end
        end
        task.wait(3)
    end
end)

task.spawn(function()
    while ALIVE do
        if Config.AutoUseCornucopia and hasCornucopia() then
            if acquire("Cornucopia", 1) then
                useNamedTool("Cornucopia", false)
                release("Cornucopia")
            end
        end
        task.wait(3)
    end
end)

-- Dropped seed / seed-pack collection ---------------------------------------
local DropDebounce = {}

local function turkeyBlockedSeed(obj)
    local source = obj:GetAttribute("Source")
        or obj:GetAttribute("SourcePet")
        or obj:GetAttribute("DroppedBy")
        or obj:GetAttribute("FromPet")
        or ""
    if not containsAny(source, {"turkey"}) then return false end

    local seedName = obj:GetAttribute("SeedName")
        or obj:GetAttribute("ItemName")
        or obj.Name
    return listHas(Config["Seed Dont Collect From Turkey"], seedName)
end

local function droppedCollectibleCandidate(obj)
    local n = lower(obj.Name)
    if obj:GetAttribute("DroppedSeed") == true or obj:GetAttribute("CollectibleSeed") == true then
        return true
    end
    if obj:GetAttribute("SeedPack") ~= nil or obj:GetAttribute("SeedDrop") ~= nil then
        return true
    end
    if containsAny(n, {"dropped seed", "seed drop", "seed pack drop"}) then
        return true
    end
    return false
end

local function collectDroppedObject(obj)
    if not obj or not obj.Parent or turkeyBlockedSeed(obj) then return false end

    local prompt = obj:FindFirstChildWhichIsA("ProximityPrompt", true)
    if prompt then
        local cf = safePivot(prompt.Parent)
        if cf then moveToCF(cf + Vector3.new(0,2,0)) end
        return triggerPrompt(prompt)
    end

    local part = obj:IsA("BasePart") and obj or obj:FindFirstChildWhichIsA("BasePart", true)
    local hrp = getHRP()
    if part and hrp then
        if firetouchinterest then
            local ok = pcall(function()
                firetouchinterest(hrp, part, 0)
                task.wait()
                firetouchinterest(hrp, part, 1)
            end)
            if ok then return true end
        end
        return moveToCF(part.CFrame + Vector3.new(0,2,0))
    end
    return false
end

task.spawn(function()
    while ALIVE do
        if Config.CollectSeedPacks or Config.AutoCollectEventSeeds then
            local candidates, seen = {}, {}

            for _, tag in ipairs({"DroppedSeed", "SeedDrop", "SeedPack", "SeedPackDrop", "CollectibleSeed"}) do
                for _, obj in ipairs(CollectionService:GetTagged(tag)) do
                    if not seen[obj] then
                        seen[obj] = true
                        candidates[#candidates+1] = obj
                    end
                end
            end

            -- Safe fallback only recognizes objects explicitly marked/named as
            -- dropped collectibles; it does not touch planted crops.
            for _, obj in ipairs(workspace:GetDescendants()) do
                if not seen[obj] and (obj:IsA("Model") or obj:IsA("BasePart")) and droppedCollectibleCandidate(obj) then
                    seen[obj] = true
                    candidates[#candidates+1] = obj
                end
            end

            if #candidates > 0 and acquire("SeedDrops", 1) then
                for _, obj in ipairs(candidates) do
                    if not ALIVE then break end
                    local key = tostring(obj)
                    if not DropDebounce[key] or os.clock() - DropDebounce[key] > 2 then
                        DropDebounce[key] = os.clock()
                        local beforeSeeds = countSeeds()
                        local beforeUnits = totalInventoryUnits()
                        local objName = obj.Name
                        if collectDroppedObject(obj) then
                            local verified = waitUntil(1.2, function()
                                return not obj.Parent or countSeeds() > beforeSeeds or totalInventoryUnits() > beforeUnits
                            end)
                            if verified then
                                Stats.SeedDrops += 1
                                if containsAny(objName, {"pack"}) then Stats.SeedPacks += 1 end
                                setStatus("Collected seed drop: " .. objName .. " [VERIFIED]")
                            else
                                setStatus("Seed drop interaction unverified")
                            end
                        end
                        task.wait(0.12)
                    end
                end
                release("SeedDrops")
            end
        end
        task.wait(0.8)
    end
end)

-- Plant limit cleanup / DONT_SHOVEL_PLANTS ---------------------------------
local function tryShovelPlant(model)
    if not model or not model.Parent then return false end
    local shovel = findInventoryTool("Shovel")
    local hum = getHumanoid()
    local hrp = getHRP()
    local cf = safePivot(model)
    local cam = workspace.CurrentCamera
    if not shovel or not hum or not hrp or not cf or not cam then return false end

    local oldCam = cam.CFrame
    local saved = hrp.CFrame
    pcall(function() hum:EquipTool(shovel) end)
    moveToCF(CFrame.new(cf.Position + Vector3.new(0,4,7), cf.Position))
    cam.CFrame = CFrame.new(cam.CFrame.Position, cf.Position)

    local vp = cam.ViewportSize
    pcall(function()
        VirtualInputManager:SendMouseButtonEvent(vp.X/2, vp.Y/2, 0, true, game, 0)
        task.wait(0.05)
        VirtualInputManager:SendMouseButtonEvent(vp.X/2, vp.Y/2, 0, false, game, 0)
    end)

    task.wait(0.45)
    cam.CFrame = oldCam
    moveToCF(saved)
    return model.Parent == nil
end

task.spawn(function()
    while ALIVE do
        local limit = tonumber(Config.LimitPlants)
        if limit and limit > 0 and countPlants() > limit and acquire("PlantCleanup", 1) then
            local targets = {}
            for _, plant in ipairs(plantModels()) do
                local name = getPlantName(plant)
                if not protectedFromShovel(name) then
                    targets[#targets+1] = {model=plant, value=valueOf(plant)}
                end
            end
            table.sort(targets, function(a,b) return a.value < b.value end)

            local entry = targets[1]
            if entry and tryShovelPlant(entry.model) then
                Stats.Shovels += 1
                setStatus("Shoveled excess " .. getPlantName(entry.model))
            end
            release("PlantCleanup")
        end
        task.wait(2)
    end
end)

-- Eclipse Bloom merge -------------------------------------------------------
local function plantLooksMature(model)
    if not model then return false end
    for _, attr in ipairs({"IsMature", "FullyGrown", "Mature"}) do
        local v = model:GetAttribute(attr)
        if typeof(v) == "boolean" then return v end
    end
    for _, attr in ipairs({"GrowthAlpha", "Growth", "GrowProgress", "GrowthProgress"}) do
        local v = tonumber(model:GetAttribute(attr))
        if v then
            if v >= 1 or v >= 100 then return true end
        end
    end
    for _, prompt in ipairs(CollectionService:GetTagged("HarvestPrompt")) do
        if prompt:IsDescendantOf(model) then return true end
    end
    return false
end

local function maturePlantsNamed(name)
    local wanted = normName(name)
    local out = {}
    for _, plant in ipairs(plantModels()) do
        if normName(getPlantName(plant)) == wanted
            and plantLooksMature(plant)
            and plant:GetAttribute("Potted") ~= true
            and plant:GetAttribute("IsPotted") ~= true then
            out[#out+1] = plant
        end
    end
    return out
end

local function nearestEclipsePair()
    local suns = maturePlantsNamed("Sun Bloom")
    local moons = maturePlantsNamed("Moon Bloom")
    local bestSun, bestMoon, bestDist = nil, nil, math.huge
    for _, sun in ipairs(suns) do
        local scf = safePivot(sun)
        if scf then
            for _, moon in ipairs(moons) do
                local mcf = safePivot(moon)
                if mcf then
                    local d = (scf.Position - mcf.Position).Magnitude
                    if d < bestDist then
                        bestSun, bestMoon, bestDist = sun, moon, d
                    end
                end
            end
        end
    end
    return bestSun, bestMoon, bestDist
end

task.spawn(function()
    while ALIVE do
        if Config.MergeEclipseMoon then
            local sun, moon, pairDist = nearestEclipsePair()
            local scf, mcf = safePivot(sun), safePivot(moon)

            if scf and mcf then
                local dist = pairDist
                if dist <= 25 and acquire("EclipseMerge", 1) then
                    local trowel = findInventoryTool("Trowel")
                    local hum = getHumanoid()
                    if trowel and hum then
                        pcall(function() hum:EquipTool(trowel) end)
                        local mid = (scf.Position + mcf.Position) / 2
                        moveToCF(CFrame.new(mid + Vector3.new(0,3,5), mid))

                        -- The live game exposes the merge as a normal prompt /
                        -- M-key interaction. Use that UI instead of inventing a
                        -- private packet signature.
                        local merged = false
                        local prompt = findPromptByWords({"merge"})
                        if prompt then merged = triggerPrompt(prompt) end

                        if not merged then
                            pcall(function()
                                VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.M, false, game)
                                task.wait(0.55)
                                VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.M, false, game)
                            end)
                            task.wait(0.2)
                            local btn = findVisibleButton({"merge"}) or findVisibleButton({"confirm"}, {"eclipse"})
                            if btn then merged = activateButton(btn) end
                        end

                        if merged then
                            -- A click/key event is NOT success. Verify a real game-state change.
                            local sunWas = sun
                            local moonWas = moon
                            local verified = waitUntil(3.5, function()
                                if not sunWas.Parent or not moonWas.Parent then return true end
                                local eclipse = maturePlantsNamed("Eclipse Bloom")
                                return #eclipse > 0
                            end)
                            if verified then
                                Stats.EclipseMerges += 1
                                setSupport("Eclipse", "SUPPORTED", "merge observed")
                                setStatus("Merged Sun + Moon Bloom [VERIFIED]")
                                task.wait(4)
                            else
                                setSupport("Eclipse", "WAITING", "interaction not confirmed")
                                setStatus("Eclipse merge not verified")
                            end
                        end
                    else
                        setStatus("Eclipse merge waiting for Trowel")
                    end
                    release("EclipseMerge")
                elseif dist > 25 then
                    -- We deliberately do not fake a Trowel move packet.
                    setStatus("Eclipse pair grown; move them closer")
                end
            end
        end
        task.wait(4)
    end
end)

-- Pet equip/sell through the game's visible inventory UI --------------------
local function exactTextInAncestor(obj, name, extra)
    local wanted = normName(name)
    local cur = obj
    for _ = 1, 6 do
        if not cur then break end
        local foundName, foundExtra = false, (extra == nil)
        for _, d in ipairs(cur:GetDescendants()) do
            if d:IsA("TextLabel") or d:IsA("TextButton") then
                local tx = tostring(d.Text or "")
                if normName(tx) == wanted or string.find(normName(tx), wanted, 1, true) then
                    foundName = true
                end
                if extra and containsAny(tx, {extra}) then foundExtra = true end
            end
        end
        if foundName and foundExtra then return true end
        cur = cur.Parent
    end
    return false
end

local function openPetUI()
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return false end
    for _, b in ipairs(pg:GetDescendants()) do
        if b:IsA("TextButton") and b.Visible then
            local tx = lower((b.Text or "") .. " " .. b.Name)
            if containsAny(tx, {"pets", "pet inventory"}) and not containsAny(tx, {"buy pet", "wild pet"}) then
                return activateButton(b)
            end
        end
    end
    return false
end

local function petActionButtons(petName, action, variant)
    local out = {}
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return out end
    for _, b in ipairs(pg:GetDescendants()) do
        if b:IsA("TextButton") and b.Visible then
            local tx = lower((b.Text or "") .. " " .. b.Name)
            local actionMatch = false
            if lower(action) == "equip" then
                actionMatch = string.find(tx, "equip", 1, true) ~= nil
                    and string.find(tx, "unequip", 1, true) == nil
            else
                actionMatch = string.find(tx, lower(action), 1, true) ~= nil
            end
            if actionMatch and exactTextInAncestor(b, petName, variant) then
                out[#out+1] = b
            end
        end
    end
    return out
end

local LastPetPlanSignature = ""
task.spawn(function()
    while ALIVE do
        local plan = (isNight() and type(Config["Equip Pet At Night"]) == "table" and next(Config["Equip Pet At Night"]))
            and Config["Equip Pet At Night"] or Config.EquipPets

        if type(plan) == "table" and next(plan) ~= nil then
            openPetUI()
            task.wait(0.2)

            local rows = {}
            for petName, spec in pairs(plan) do
                if type(spec) == "table" then
                    rows[#rows+1] = {
                        Name = petName,
                        Priority = tonumber(spec.Priority) or 999,
                        Amount = tonumber(spec.Amount) or 1,
                    }
                end
            end
            table.sort(rows, function(a,b) return a.Priority < b.Priority end)

            local signature = isNight() and "N|" or "D|"
            for _, r in ipairs(rows) do signature ..= r.Name .. ":" .. r.Amount .. "|" end

            if signature ~= LastPetPlanSignature then
                -- Only click Unequip All when the real pet UI exposes it.
                local un = findVisibleButton({"unequip", "all"}, {"pet"})
                if un then activateButton(un); task.wait(0.2) end
                LastPetPlanSignature = signature
            end

            local slots = 0
            local maxSlots = tonumber(Config.MaxPetSlots) or 6
            for _, r in ipairs(rows) do
                if slots >= maxSlots then break end
                local want = math.min(r.Amount, maxSlots - slots)
                local buttons = petActionButtons(r.Name, "equip")
                local used = 0
                for _, b in ipairs(buttons) do
                    if used >= want then break end
                    local oldText = tostring(b.Text or "")
                    if activateButton(b) then
                        local verified = waitUntil(1.2, function()
                            return (not b.Parent) or (not b.Visible)
                                or containsAny((b.Text or "") .. " " .. b.Name, {"unequip"})
                                or tostring(b.Text or "") ~= oldText
                        end)
                        if verified then
                            used += 1
                            slots += 1
                            Stats.PetsEquipped += 1
                            setSupport("PetUI", "SUPPORTED", "equip UI change observed")
                            setStatus("Equipped pet: " .. r.Name .. " [VERIFIED]")
                        else
                            setSupport("PetUI", "WAITING", "equip click unverified")
                        end
                        task.wait(0.12)
                    end
                end
            end
        end
        task.wait(5)
    end
end)

task.spawn(function()
    while ALIVE do
        if type(Config.SellPets) == "table" and #Config.SellPets > 0 then
            openPetUI()
            task.wait(0.2)
            for _, petName in ipairs(Config.SellPets) do
                local keep = tonumber(mapValueByName(Config.KeepPetInInventory, petName)) or 0
                local owned = ownedPetCount(petName)
                local sellCount = math.max(0, owned - keep)
                if sellCount > 0 then
                    local buttons = petActionButtons(petName, "sell")
                    for i = 1, math.min(sellCount, #buttons) do
                        local beforeOwned = ownedPetCount(petName)
                        if activateButton(buttons[i]) then
                            local verified = waitUntil(1.5, function()
                                return ownedPetCount(petName) < beforeOwned
                            end)
                            if verified then
                                Stats.PetsSold += 1
                                setSupport("PetUI", "SUPPORTED", "sell count decreased")
                                setStatus("Sold pet: " .. tostring(petName) .. " [VERIFIED]")
                            else
                                setSupport("PetUI", "WAITING", "sell click unverified")
                            end
                            task.wait(0.2)
                        end
                    end
                end
            end
        end
        task.wait(8)
    end
end)

-- Auction: UI-only and dormant when BuyAuction = {} -------------------------
local function parsePriceText(text)
    text = tostring(text or ""):gsub(",", "")
    local n = text:match("(%d+%.?%d*)")
    return tonumber(n)
end

task.spawn(function()
    while ALIVE do
        if type(Config.BuyAuction) == "table" and next(Config.BuyAuction) ~= nil then
            local prompt = findPromptByWords({"auction"})
            if prompt then triggerPrompt(prompt); task.wait(0.3) end

            local pg = LP:FindFirstChildOfClass("PlayerGui")
            if pg then
                for itemName, maxPrice in pairs(Config.BuyAuction) do
                    for _, b in ipairs(pg:GetDescendants()) do
                        if b:IsA("TextButton") and b.Visible
                            and containsAny((b.Text or "") .. " " .. b.Name, {"buy", "bid"}) 
                            and exactTextInAncestor(b, itemName) then

                            local allowed = true
                            if tonumber(maxPrice) then
                                allowed = false
                                local cur = b.Parent
                                for _ = 1, 4 do
                                    if not cur then break end
                                    for _, d in ipairs(cur:GetDescendants()) do
                                        if d:IsA("TextLabel") then
                                            local price = parsePriceText(d.Text)
                                            if price and price <= tonumber(maxPrice) then allowed = true end
                                        end
                                    end
                                    cur = cur.Parent
                                end
                            end

                            if allowed then
                                local beforeMoney = getMoney()
                                local beforeItem = inventoryCountByName(itemName)
                                if activateButton(b) then
                                    local verified = waitUntil(2, function()
                                        return getMoney() < beforeMoney or inventoryCountByName(itemName) > beforeItem
                                    end)
                                    if verified then
                                        Stats.AuctionsBought += 1
                                        setSupport("Auction", "SUPPORTED", "money/item change observed")
                                        setStatus("Auction: " .. tostring(itemName) .. " [VERIFIED]")
                                    else
                                        setSupport("Auction", "WAITING", "purchase not confirmed")
                                    end
                                    task.wait(0.5)
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
        task.wait(3)
    end
end)

-- Mail / Magic Mail ---------------------------------------------------------
-- Sending only starts when a real, non-empty receiver is configured.
-- The implementation drives the legitimate mailbox UI and refuses to send if
-- it cannot identify receiver + exact item + send/confirm controls.
local function firstMailReceiver()
    if type(Config.MailReceivers) ~= "table" then return nil end
    for _, name in ipairs(Config.MailReceivers) do
        if tostring(name):match("%S") then return tostring(name) end
    end
end

local function openMailboxUI(useMagic)
    if useMagic and type(Config.UseMagicMail) == "table" then
        for _, mailName in ipairs(Config.UseMagicMail) do
            if findInventoryTool(mailName) then
                return useNamedTool(mailName, false)
            end
        end
    end

    local p = findPromptByWords({"mailbox", "mail"})
    if p then return triggerPrompt(p) end
    return false
end

local function mailUIRoot()
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return nil end
    for _, g in ipairs(pg:GetDescendants()) do
        if g:IsA("GuiObject") and g.Visible and containsAny(g.Name, {"mailbox", "mail"}) then
            return g
        end
    end
end

local function sendMailItemViaUI(receiver, itemName, amount, useMagic, variant)
    if not itemName then return false end
    if not useMagic and (not receiver or receiver == "") then return false end

    openMailboxUI(useMagic)
    task.wait(0.4)
    local root = mailUIRoot()
    if not root then return false end

    if not useMagic then
        local receiverBox
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA("TextBox") then
                local hint = lower((d.PlaceholderText or "") .. " " .. d.Name)
                if containsAny(hint, {"user", "recipient", "receiver", "player"}) then
                    receiverBox = d
                    break
                end
            end
        end
        if not receiverBox then return false end
        receiverBox.Text = receiver
        pcall(function() receiverBox:CaptureFocus(); receiverBox:ReleaseFocus(true) end)
    end

    local selectButton
    for _, b in ipairs(root:GetDescendants()) do
        if b:IsA("TextButton") and b.Visible and exactTextInAncestor(b, itemName, variant) then
            local tx = lower((b.Text or "") .. " " .. b.Name)
            if containsAny(tx, {"select", "choose", "item", "send"}) then
                selectButton = b
                break
            end
        end
    end
    if not selectButton or not activateButton(selectButton) then return false end
    task.wait(0.2)

    if amount == "All" then
        local all = findVisibleButton({"all"}, {"mail"})
        if all then activateButton(all) end
    elseif tonumber(amount) and tonumber(amount) > 1 then
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA("TextBox") and containsAny((d.PlaceholderText or "") .. " " .. d.Name, {"amount", "quantity"}) then
                d.Text = tostring(math.floor(tonumber(amount)))
                pcall(function() d:CaptureFocus(); d:ReleaseFocus(true) end)
                break
            end
        end
    end

    local send = findVisibleButton({"send"}, {"mail"}) or findVisibleButton({"confirm"}, {"mail"})
    if not send then
        setSupport("Mail", "WAITING", "send button missing")
        return false
    end

    local beforeItem = inventoryCountByName(itemName)
    local beforeMagic = magicMailCount()
    if not activateButton(send) then return false end

    local verified = waitUntil(2.5, function()
        if inventoryCountByName(itemName) < beforeItem then return true end
        if useMagic and magicMailCount() < beforeMagic then return true end
        return false
    end)
    if verified then
        setSupport("Mail", "SUPPORTED", "inventory change observed")
        return true
    end
    setSupport("Mail", "WAITING", "send not confirmed")
    return false
end

local LastMailRun = 0
task.spawn(function()
    while ALIVE do
        local delay = tonumber(Config.MailDelay) or 150
        if os.clock() - LastMailRun >= delay then
            local receiver = firstMailReceiver()

            if receiver and type(Config.MailSendItems) == "table" and next(Config.MailSendItems) ~= nil then
                LastMailRun = os.clock()
                for itemName, amount in pairs(Config.MailSendItems) do
                    if type(amount) == "table" then
                        for variant, qty in pairs(amount) do
                            if sendMailItemViaUI(receiver, itemName, qty, false, variant) then
                                Stats.MailSent += 1
                                setStatus("Mailed " .. itemName .. " -> " .. receiver)
                                task.wait(0.5)
                            end
                        end
                    elseif sendMailItemViaUI(receiver, itemName, amount, false) then
                        Stats.MailSent += 1
                        setStatus("Mailed " .. itemName .. " -> " .. receiver)
                        task.wait(0.5)
                    end
                end
            end

            if type(Config.MailSendItemsToMain) == "table" and next(Config.MailSendItemsToMain) ~= nil then
                LastMailRun = os.clock()
                for itemName, amount in pairs(Config.MailSendItemsToMain) do
                    if type(amount) == "table" then
                        for variant, qty in pairs(amount) do
                            if sendMailItemViaUI(nil, itemName, qty, true, variant) then
                                Stats.MailSent += 1
                                setStatus("Magic Mail -> Main: " .. itemName)
                                task.wait(0.5)
                            end
                        end
                    elseif sendMailItemViaUI(nil, itemName, amount, true) then
                        Stats.MailSent += 1
                        setStatus("Magic Mail -> Main: " .. itemName)
                        task.wait(0.5)
                    end
                end
            end
        end
        task.wait(2)
    end
end)

-- Discord webhook -----------------------------------------------------------
local function executorRequest()
    return (syn and syn.request)
        or http_request
        or request
        or (http and http.request)
end

local function sendStatusWebhook(reason)
    local url = tostring(Config.WebhookUrl or "")
    if url == "" then return false end
    local req = executorRequest()
    if type(req) ~= "function" then return false end

    local elapsed = os.clock() - Stats.Started
    local mention = tostring(Config.DiscordId or "")
    if mention ~= "" then mention = "<@" .. mention .. ">" else mention = "" end

    local fields = {
        {name="World", value=isFallWorld() and "Fall Harvest" or "Garden Valley", inline=true},
        {name="Sheckles", value="$" .. formatNumber(getMoney()), inline=true},
        {name="Uptime", value=formatTime(elapsed), inline=true},
        {name="Plants", value=tostring(countPlants()), inline=true},
        {name="Harvested", value=tostring(Stats.Harvested), inline=true},
        {name="Pets Bought", value=tostring(Stats.PetsBought), inline=true},
    }

    local title = "OneClick GAG2"
    if Config.ShowUserWebhook then title ..= " | " .. LP.Name end

    local payload = {
        content = mention,
        embeds = {{
            title = title,
            description = tostring(reason or Stats.LastAction),
            fields = fields,
            footer = {text = "discord.gg/chuoiihub"},
        }}
    }

    local ok = pcall(function()
        req({
            Url = url,
            Method = "POST",
            Headers = {["Content-Type"] = "application/json"},
            Body = HttpService:JSONEncode(payload),
        })
    end)
    return ok
end

task.spawn(function()
    local last = -math.huge
    while ALIVE do
        if tostring(Config.WebhookUrl or "") ~= "" and os.clock() - last >= 300 then
            last = os.clock()
            sendStatusWebhook("Periodic status")
        end
        task.wait(5)
    end
end)


-- Expand garden through the game's own expand prompt
local ExpandedPromptDebounce = {}
local function currentExpandCount()
    return readNumberValue({"ExpandCount", "PlotExpansions", "GardenExpansions"}, Stats.Expands) or Stats.Expands
end
task.spawn(function()
    while ALIVE do
        local expandLimit = tonumber(Config.ExpandLimit)
        local canExpand = Config.AutoExpandGarden and (expandLimit == nil or expandLimit > currentExpandCount())
        if canExpand then
            for _, d in ipairs(workspace:GetDescendants()) do
                if d:IsA("ProximityPrompt") then
                    local tx = promptText(d)
                    if containsAny(tx, {"expand garden", "expand plot", "unlock plot", "expand"}) then
                        local k = tostring(d)
                        if not ExpandedPromptDebounce[k] or os.clock() - ExpandedPromptDebounce[k] > 10 then
                            ExpandedPromptDebounce[k] = os.clock()
                            local beforeExpand = currentExpandCount()
                            if triggerPrompt(d) then
                                local verified = waitUntil(1.5, function()
                                    return currentExpandCount() > beforeExpand or not d.Parent or not d.Enabled
                                end)
                                if verified then
                                    Stats.Expands += 1
                                    setSupport("Claims", "SUPPORTED", "expand observed")
                                    setStatus("Expanded garden [VERIFIED]")
                                else
                                    setSupport("Claims", "WAITING", "expand not confirmed")
                                end
                                task.wait(0.4)
                                break
                            end
                        end
                    end
                end
            end
        end
        task.wait(2.5)
    end
end)

-- Mailbox claim. Exact current packet first; safe UI fallback second.
local ClaimMailPacket = getPacket(
    {
        "Mailbox.ClaimAll",
        "Mail.ClaimAll",
        "Mailbox.ClaimAllMail",
        "Mail.ClaimAllMail",
        "Gifts.ClaimAll"
    },
    {"mail", "claim", "all"}
)

task.spawn(function()
    while ALIVE do
        if Config.AutoClaimMailbox then
            local beforeMoney = getMoney()
            local beforeUnits = totalInventoryUnits()
            local btn = findVisibleButton({"claim", "all"}, {"mail"})
            local oldText = btn and tostring(btn.Text or "") or nil
            local attempted = false

            if ClaimMailPacket then
                attempted = select(1, safeFire(ClaimMailPacket))
            elseif not Config.RealOnly and btn then
                attempted = activateButton(btn)
            end

            if attempted then
                local verified = waitUntil(1.5, function()
                    if getMoney() ~= beforeMoney or totalInventoryUnits() ~= beforeUnits then return true end
                    if btn and ((not btn.Parent) or (not btn.Visible) or tostring(btn.Text or "") ~= oldText) then return true end
                    return false
                end)
                if verified then
                    Stats.Mails += 1
                    setSupport("Claims", "SUPPORTED", "mailbox change observed")
                    setStatus("Claimed mailbox [VERIFIED]")
                else
                    setSupport("Claims", "WAITING", ClaimMailPacket and "claim response unverified" or "exact packet missing")
                end
            elseif Config.RealOnly and not ClaimMailPacket then
                setSupport("Claims", "WAITING", "mailbox exact packet missing")
            end
        end
        task.wait(5)
    end
end)

-- Pilgrim / Cornucopia claim only. It does NOT invent quest-completion packets.
task.spawn(function()
    while ALIVE do
        if Config.AutoClaimPilgrimReward and isFallWorld() then
            local btn =
                findVisibleButton({"claim"}, {"pilgrim"})
                or findVisibleButton({"claim"}, {"cornucopia"})
                or findVisibleButton({"redeem"}, {"cornucopia"})

            if btn then
                local oldText = tostring(btn.Text or "")
                if activateButton(btn) then
                    local verified = waitUntil(1.5, function()
                        return (not btn.Parent) or (not btn.Visible) or tostring(btn.Text or "") ~= oldText
                    end)
                    if verified then
                        Stats.PilgrimClaims += 1
                        setSupport("Claims", "SUPPORTED", "Pilgrim UI changed")
                        setStatus("Claimed Pilgrim reward [VERIFIED]")
                        task.wait(1)
                    else
                        setSupport("Claims", "WAITING", "Pilgrim click unverified")
                    end
                end
            else
                -- If NPC is nearby, open the legitimate interaction UI.
                for _, d in ipairs(workspace:GetDescendants()) do
                    if d:IsA("ProximityPrompt") then
                        local tx = promptText(d)
                        if containsAny(tx, {"pilgrim", "cornucopia"}) then
                            triggerPrompt(d)
                            task.wait(0.4)
                            break
                        end
                    end
                end
            end
        end
        task.wait(4)
    end
end)

-- Daily Garden Card: FREE only. Never touches a button containing Robux/R$.
local LastGardenCardAttempt = 0
task.spawn(function()
    while ALIVE do
        if Config.AutoDailyGardenCard and os.clock() - LastGardenCardAttempt > 8 then
            local pg = LP:FindFirstChildOfClass("PlayerGui")
            local freeBtn = nil
            if pg then
                for _, d in ipairs(pg:GetDescendants()) do
                    if d:IsA("TextButton") and d.Visible then
                        local tx = lower(d.Text)
                        if containsAny(tx, {"free", "free spin", "daily free"}) and not containsAny(tx, {"robux", "r$"}) then
                            if ancestorHasWords(d, {"card"}) or ancestorHasWords(d, {"garden", "card"}) then
                                freeBtn = d
                                break
                            end
                        end
                    end
                end
            end

            if freeBtn then
                LastGardenCardAttempt = os.clock()
                local oldText = tostring(freeBtn.Text or "")
                local beforeMoney = getMoney()
                local beforeUnits = totalInventoryUnits()
                if activateButton(freeBtn) then
                    local verified = waitUntil(2, function()
                        return (not freeBtn.Parent) or (not freeBtn.Visible)
                            or tostring(freeBtn.Text or "") ~= oldText
                            or getMoney() ~= beforeMoney
                            or totalInventoryUnits() ~= beforeUnits
                    end)
                    if verified then
                        Stats.GardenCards += 1
                        setSupport("Claims", "SUPPORTED", "Garden Card change observed")
                        setStatus("Claimed FREE Garden Card [VERIFIED]")
                    else
                        setSupport("Claims", "WAITING", "Garden Card click unverified")
                    end
                end
            end
        end
        task.wait(1.5)
    end
end)

--// NIGHT: AUTO STEAL
local BeginStealPacket = getPacket(
    {"Steal.BeginSteal"},
    {"steal", "begin"}
)
local CompleteStealPacket = getPacket(
    {"Steal.CompleteSteal"},
    {"steal", "complete"}
)

setSupport("Steal", (BeginStealPacket and CompleteStealPacket) and "SUPPORTED" or "WAITING",
    (BeginStealPacket and CompleteStealPacket) and "exact packets" or "packet missing")

local function stealable(seed)
    if StealFlags and type(StealFlags.IsPlantStealable) == "function" then
        local ok, res = pcall(StealFlags.IsPlantStealable, seed)
        return ok and res
    end
    return true
end

task.spawn(function()
    while ALIVE do
        if Config.AutoSteal and isNight() and BeginStealPacket and CompleteStealPacket then
            local hrp = getHRP()
            if hrp and acquire("Steal", 2) then
                local saved = hrp.CFrame
                local targets = {}

                for _, prompt in ipairs(CollectionService:GetTagged("StealPrompt")) do
                    if prompt:IsA("ProximityPrompt") and prompt.Parent and prompt:IsDescendantOf(workspace) then
                        local m = prompt.Parent:FindFirstAncestorWhichIsA("Model")
                        if m then
                            local uid = tonumber(m:GetAttribute("UserId") or m:GetAttribute("OwnerUserId"))
                            local pid = m:GetAttribute("PlantId")
                            local fid = m:GetAttribute("FruitId") or ""
                            local seed = m:GetAttribute("SeedName") or m:GetAttribute("CorePartName")
                            if uid and uid ~= LP.UserId and pid and stealable(seed) then
                                targets[#targets+1] = {
                                    model=m, prompt=prompt, uid=uid, pid=pid, fid=fid,
                                    seed=seed, value=Config.StealHighestValue and valueOf(m) or 0
                                }
                            end
                        end
                    end
                end

                if Config.StealHighestValue then
                    table.sort(targets, function(a,b) return a.value > b.value end)
                end

                for _, e in ipairs(targets) do
                    if not (Config.AutoSteal and isNight()) then break end
                    if e.model and e.model.Parent then
                        local cf = safePivot(e.model)
                        local h = getHRP()
                        if cf and h then h.CFrame = cf * CFrame.new(0,3,0) end

                        local hold = tonumber(e.prompt.HoldDuration) or 0
                        if hold <= 0 and StealFlags and type(StealFlags.GetStealHoldDuration) == "function" then
                            local ok, v = pcall(StealFlags.GetStealHoldDuration, e.seed)
                            if ok then hold = tonumber(v) or 0 end
                        end

                        safeFire(BeginStealPacket, e.uid, e.pid, e.fid)
                        if hold > 0 then task.wait(hold + 0.12) end
                        safeFire(CompleteStealPacket)
                        setStatus("Stole " .. tostring(e.seed or "fruit"))
                        task.wait(0.12)
                    end
                end

                local h = getHRP()
                if h then h.CFrame = saved end
                release("Steal")
            end
        end
        task.wait(Config.AutoSteal and 0.5 or 1.5)
    end
end)

--// NIGHT: ANTI-STEAL
local SwingShovelPacket = getPacket(
    {"Shovel.SwingShovel"},
    {"shovel", "swing"}
)
local HitPlayerPacket = getPacket(
    {"Shovel.HitPlayer"},
    {"shovel", "hit", "player"}
)

setSupport("AntiSteal", (SwingShovelPacket and HitPlayerPacket) and "SUPPORTED" or "WAITING",
    (SwingShovelPacket and HitPlayerPacket) and "exact packets" or "packet missing")

local function findShovel()
    local function scan(c)
        if not c then return nil end
        for _, t in ipairs(c:GetChildren()) do
            if t:IsA("Tool") and (t:GetAttribute("Shovel") ~= nil or containsAny(t.Name, {"shovel"})) then
                return t
            end
        end
    end
    return scan(getCharacter()) or scan(getBackpack())
end

local function findIntruders()
    local out = {}
    local pid = LP:GetAttribute("PlotId")
    if pid == nil then return out end

    local zone = ReplicatedStorage:FindFirstChild("GardenZoneData")
    if zone then
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP then
                local v = zone:FindFirstChild(p.Name)
                local ch = p.Character
                if v and v:IsA("ValueBase") and v.Value == pid and ch and ch:FindFirstChild("HumanoidRootPart") then
                    out[#out+1] = p
                end
            end
        end
    end
    return out
end

task.spawn(function()
    while ALIVE do
        if Config.AntiSteal and isNight() and SwingShovelPacket and HitPlayerPacket then
            local intruders = findIntruders()
            local shovel = findShovel()
            local hrp = getHRP()
            if #intruders > 0 and shovel and hrp and acquire("AntiSteal", 1) then
                local saved = hrp.CFrame
                local hum = getHumanoid()
                if hum then pcall(function() hum:EquipTool(shovel) end) end

                for _, p in ipairs(intruders) do
                    if not (Config.AntiSteal and isNight()) then break end
                    local target = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
                    local h = getHRP()
                    if target and h then
                        local pos = target.Position
                        h.CFrame = CFrame.new(pos + Vector3.new(0,0,5), pos)
                        safeFire(SwingShovelPacket)
                        safeFire(HitPlayerPacket, p.UserId)
                        Stats.Shovels += 1
                        setStatus("Defended garden from " .. p.Name)
                        task.wait(0.66)
                    end
                end

                local h = getHRP()
                if h then h.CFrame = saved end
                release("AntiSteal")
            end
        end
        task.wait(Config.AntiSteal and 0.25 or 1.5)
    end
end)

--// ANTI AFK
if Config.AntiAFK then
    LP.Idled:Connect(function()
        if not ALIVE then return end
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:Button2Down(Vector2.new(0,0), workspace.CurrentCamera.CFrame)
            task.wait(0.05)
            VirtualUser:Button2Up(Vector2.new(0,0), workspace.CurrentCamera.CFrame)
        end)
    end)
end

--// AUTO REJOIN
if Config.AutoRejoin then
    task.spawn(function()
        while ALIVE do
            pcall(function()
                local promptGui = CoreGui:FindFirstChild("RobloxPromptGui")
                local overlay = promptGui and promptGui:FindFirstChild("promptOverlay")
                if overlay then
                    for _, d in ipairs(overlay:GetChildren()) do
                        if containsAny(d.Name, {"errorprompt", "disconnect"}) then
                            setStatus("Rejoining...")
                            TeleportService:Teleport(game.PlaceId, LP)
                            task.wait(8)
                        end
                    end
                end
            end)
            task.wait(2)
        end
    end)
end

--===========================================================================
-- UI — SUPPLIED SCREENSHOT MATCH
--===========================================================================
local COLORS = {
    Body      = Color3.fromRGB(16,17,22),
    Header    = Color3.fromRGB(31,75,50),
    Border    = Color3.fromRGB(56,127,83),
    GreenBtn  = Color3.fromRGB(60,130,80),
    RedBtn    = Color3.fromRGB(120,50,50),
    GreenText = Color3.fromRGB(71,174,108),
    Text      = Color3.fromRGB(183,183,187),
    White     = Color3.fromRGB(238,240,238),
}

local function guiParent()
    local g
    pcall(function()
        if gethui then g = gethui() end
    end)
    if g then return g end
    local ok
    ok, g = pcall(function() return CoreGui end)
    if ok and g then return g end
    return LP:WaitForChild("PlayerGui")
end

local old = guiParent():FindFirstChild("OneClickGAG2")
if old then old:Destroy() end

local GUI = Instance.new("ScreenGui")
GUI.Name = "OneClickGAG2"
GUI.ResetOnSpawn = false
GUI.IgnoreGuiInset = true
GUI.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
GUI.Parent = guiParent()

local Main = Instance.new("Frame")
Main.Name = "Main"
Main.AnchorPoint = Vector2.new(0.5,0.5)
Main.Position = UDim2.fromScale(0.5,0.5)
Main.Size = UDim2.fromOffset(620,650)
Main.BackgroundColor3 = COLORS.Body
Main.BorderSizePixel = 0
Main.ClipsDescendants = true
Main.Parent = GUI

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0,16)
mainCorner.Parent = Main

local mainStroke = Instance.new("UIStroke")
mainStroke.Color = COLORS.Border
mainStroke.Thickness = 2
mainStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
mainStroke.Parent = Main

local UIScale = Instance.new("UIScale")
UIScale.Scale = 1
UIScale.Parent = Main

local function updateScale()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local vp = cam.ViewportSize
    local sx = vp.X / 700
    local sy = vp.Y / 730
    UIScale.Scale = math.clamp(math.min(sx,sy), 0.55, 1.15)
end
updateScale()
if workspace.CurrentCamera then
    workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
end

local Header = Instance.new("Frame")
Header.Name = "Header"
Header.Size = UDim2.new(1,0,0,46)
Header.BackgroundColor3 = COLORS.Header
Header.BorderSizePixel = 0
Header.Parent = Main

local headerCorner = Instance.new("UICorner")
headerCorner.CornerRadius = UDim.new(0,16)
headerCorner.Parent = Header

local headerFix = Instance.new("Frame")
headerFix.Size = UDim2.new(1,0,0,15)
headerFix.Position = UDim2.new(0,0,1,-15)
headerFix.BackgroundColor3 = COLORS.Header
headerFix.BorderSizePixel = 0
headerFix.Parent = Header

local Title = Instance.new("TextLabel")
Title.BackgroundTransparency = 1
Title.Position = UDim2.fromOffset(12,0)
Title.Size = UDim2.new(1,-250,1,0)
Title.Font = Enum.Font.GothamBold
Title.TextSize = 18
Title.Text = "OneClick GAG2 | discord.gg/chuoiihub"
Title.TextColor3 = COLORS.White
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = Header

local function headerButton(name, text, xOffset, width, color)
    local b = Instance.new("TextButton")
    b.Name = name
    b.AnchorPoint = Vector2.new(1,0.5)
    b.Position = UDim2.new(1,xOffset,0.5,0)
    b.Size = UDim2.fromOffset(width,32)
    b.BackgroundColor3 = color
    b.BorderSizePixel = 0
    b.AutoButtonColor = false
    b.Font = Enum.Font.GothamBold
    b.TextSize = 16
    b.TextColor3 = COLORS.White
    b.Text = text
    b.Parent = Header
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0,9)
    c.Parent = b
    return b
end

local BGButton = headerButton("BG", "BG ON", -125, 76, COLORS.GreenBtn)
local RenderButton = headerButton("Render", "3D OFF", -48, 78, COLORS.RedBtn)

local Minimize = Instance.new("TextButton")
Minimize.Name = "Minimize"
Minimize.AnchorPoint = Vector2.new(1,0.5)
Minimize.Position = UDim2.new(1,-7,0.5,0)
Minimize.Size = UDim2.fromOffset(26,32)
Minimize.BackgroundTransparency = 1
Minimize.AutoButtonColor = false
Minimize.Font = Enum.Font.GothamBold
Minimize.TextSize = 22
Minimize.TextColor3 = COLORS.White
Minimize.Text = "−"
Minimize.Parent = Header

local Body = Instance.new("ScrollingFrame")
Body.Name = "Body"
Body.Position = UDim2.fromOffset(0,46)
Body.Size = UDim2.new(1,0,1,-46)
Body.BackgroundColor3 = COLORS.Body
Body.BorderSizePixel = 0
Body.ScrollBarThickness = 4
Body.ScrollBarImageColor3 = COLORS.GreenText
Body.ScrollBarImageTransparency = 0
Body.CanvasSize = UDim2.new()
Body.AutomaticCanvasSize = Enum.AutomaticSize.Y
Body.ScrollingDirection = Enum.ScrollingDirection.Y
Body.Parent = Main

local Pad = Instance.new("UIPadding")
Pad.PaddingLeft = UDim.new(0,14)
Pad.PaddingRight = UDim.new(0,14)
Pad.PaddingTop = UDim.new(0,10)
Pad.PaddingBottom = UDim.new(0,14)
Pad.Parent = Body

local Layout = Instance.new("UIListLayout")
Layout.FillDirection = Enum.FillDirection.Vertical
Layout.SortOrder = Enum.SortOrder.LayoutOrder
Layout.Padding = UDim.new(0,1)
Layout.Parent = Body

local Labels = {}

local function line(key, initial, section)
    local l = Instance.new("TextLabel")
    l.Name = key
    l.BackgroundTransparency = 1
    l.Size = UDim2.new(1,-4,0,27)
    l.Font = section and Enum.Font.GothamBold or Enum.Font.Code
    l.TextSize = section and 17 or 18
    l.TextColor3 = section and COLORS.GreenText or COLORS.Text
    l.Text = initial or ""
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.TextYAlignment = Enum.TextYAlignment.Center
    l.Parent = Body
    Labels[key] = l
    return l
end

line("Fruit", "Fruit: 0 / 100")
line("Pets", "Pets: 0 / 3")
line("Seeds", "Seeds: 0 total")
line("Plot", "Plot: ?  (Exp 0)")
line("GardenSection", "───GARDEN───", true)
line("Plants", "Plants: 0 / 200")
line("Sprinklers", "Sprinklers: 0")
line("Decaying", "Decaying: 0")
line("SessionSection", "───SESSION───", true)
line("Uptime", "Uptime: 00:00:00")
line("Earned", "Earned: $0")
line("Rate", "Rate: $0/s")
line("Harvested", "Harvested: 0")
line("Planted", "Planted: 0")
line("Sold", "Sold: 0 times")
line("Mails", "Mails: 0")
line("PetsBought", "Pets Bought: 0")
line("SeedPacks", "Seed Packs: 0")
line("Shovels", "Shovels: 0")

-- New current-update status below the original screenshot block.
line("EventSection", "───EVENT───", true)
line("World", "World: Garden Valley")
line("Night", "Night: OFF")
line("Werewolf", "Werewolf: No")
line("HarvestMoon", "Harvest Moon: No")
line("MagicMail", "Magic Mail: 0")
line("Pilgrim", "Pilgrim Claims: 0")
line("Cornucopia", "Cornucopia: No")
line("GardenCard", "Garden Cards: 0")
line("Baker", "Baker: Not detected")
line("KaitunSection", "───KAITUN───", true)
line("Mode", "Mode: Tween | Home: FallHarvest")
line("SeedDropsStatus", "Seed Drops: 0")
line("GearUsedStatus", "Gear Used: 0")
line("PetEquipStatus", "Pets Equipped: 0 | Sold: 0")
line("EclipseStatus", "Eclipse Merges: 0")
line("MailSentStatus", "Mail Sent: 0")
line("AuctionStatus", "Auctions Bought: 0")
line("RamStatus", "RAM: 0 MB")
line("StatusSection", "───REAL ONLY STATUS───", true)
line("RealOnly", "REAL-ONLY: ON")
line("CoreSupport", "Core: checking...")
line("ShopSupport", "Shops: checking...")
line("PetSupport", "Pets: checking...")
line("WorldSupport", "World: checking...")
line("EclipseSupport", "Eclipse: checking...")
line("AuctionSupport", "Auction: checking...")
line("MailSupport", "Mail: checking...")
line("ClaimsSupport", "Claims: checking...")
line("SemanticsSupport", "SellMultiplier: checking...")
line("EventSeedSupport", "EventMarkers: checking...")
line("Network", "Network: checking...")
line("Last", "Last: Starting...")

-- button state
local BackgroundOn = Config.BackgroundOn ~= false
local Render3D = not (Config.Disable3DOnLoad == true)

local function applyBackground()
    Body.BackgroundTransparency = BackgroundOn and 0 or 1
    Main.BackgroundTransparency = BackgroundOn and 0 or 1
    BGButton.Text = BackgroundOn and "BG ON" or "BG OFF"
    BGButton.BackgroundColor3 = BackgroundOn and COLORS.GreenBtn or COLORS.RedBtn
end

local function apply3D()
    pcall(function()
        RunService:Set3dRenderingEnabled(Render3D)
    end)
    RenderButton.Text = Render3D and "3D ON" or "3D OFF"
    RenderButton.BackgroundColor3 = Render3D and COLORS.GreenBtn or COLORS.RedBtn
end

applyBackground()
apply3D()

BGButton.MouseButton1Click:Connect(function()
    BackgroundOn = not BackgroundOn
    applyBackground()
end)

RenderButton.MouseButton1Click:Connect(function()
    Render3D = not Render3D
    apply3D()
end)

local minimized = false
local fullSize = Main.Size
Minimize.MouseButton1Click:Connect(function()
    minimized = not minimized
    Body.Visible = not minimized
    if minimized then
        Main.Size = UDim2.fromOffset(620,46)
        Minimize.Text = "+"
    else
        Main.Size = fullSize
        Minimize.Text = "−"
    end
end)

-- subtle intro only; final geometry is still identical
local finalPos = Main.Position
Main.Position = UDim2.fromScale(0.5,0.53)
Main.BackgroundTransparency = 1
TweenService:Create(
    Main,
    TweenInfo.new(0.20, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
    {Position = finalPos, BackgroundTransparency = BackgroundOn and 0 or 1}
):Play()

--// UI UPDATE LOOP
task.spawn(function()
    while ALIVE and GUI.Parent do
        local fruit = getFruitCount()
        local fruitCap = getFruitCapacity()
        local pets = countOwnedPets()
        local petCap = getPetCapacity()
        local seeds = countSeeds()
        local plants = countPlants()
        local plantCap = getPlantCapacity()
        local sprinklers = countSprinklers()
        local decaying = countDecaying()

        local elapsed = os.clock() - Stats.Started
        local rate = elapsed > 0 and Stats.Earned / elapsed or 0
        local since = math.floor(os.clock() - Stats.LastActionAt)

        Labels.Fruit.Text = string.format("Fruit: %s / %s", formatNumber(fruit), formatNumber(fruitCap))
        Labels.Pets.Text = string.format("Pets: %s / %s", formatNumber(pets), formatNumber(petCap))
        Labels.Seeds.Text = string.format("Seeds: %s total", formatNumber(seeds))
        Labels.Plot.Text = string.format("Plot: %s  (Exp %s)", tostring(getPlotId()), formatNumber(getPlotExp()))

        Labels.Plants.Text = string.format("Plants: %s / %s", formatNumber(plants), formatNumber(plantCap))
        Labels.Sprinklers.Text = "Sprinklers: " .. formatNumber(sprinklers)
        Labels.Decaying.Text = "Decaying: " .. formatNumber(decaying)

        Labels.Uptime.Text = "Uptime: " .. formatTime(elapsed)
        Labels.Earned.Text = "Earned: $" .. formatNumber(Stats.Earned)
        Labels.Rate.Text = "Rate: $" .. formatNumber(rate) .. "/s"
        Labels.Harvested.Text = "Harvested: " .. formatNumber(Stats.Harvested)
        Labels.Planted.Text = "Planted: " .. formatNumber(Stats.Planted)
        Labels.Sold.Text = "Sold: " .. formatNumber(Stats.Sold) .. " times"
        Labels.Mails.Text = "Mails: " .. formatNumber(Stats.Mails)
        Labels.PetsBought.Text = "Pets Bought: " .. formatNumber(Stats.PetsBought)
        Labels.SeedPacks.Text = "Seed Packs: " .. formatNumber(Stats.SeedPacks)
        Labels.Shovels.Text = "Shovels: " .. formatNumber(Stats.Shovels)

        Labels.World.Text = "World: " .. (isFallWorld() and "Fall Harvest" or "Garden Valley")
        Labels.Night.Text = "Night: " .. (isNight() and "ON" or "OFF")
        Labels.Werewolf.Text = "Werewolf: " .. (isWerewolf() and "YES" or "No")
        Labels.HarvestMoon.Text = "Harvest Moon: " .. (harvestMoonActive() and "ACTIVE" or "No")
        Labels.MagicMail.Text = "Magic Mail: " .. formatNumber(magicMailCount())
        Labels.Pilgrim.Text = "Pilgrim Claims: " .. formatNumber(Stats.PilgrimClaims)
        Labels.Cornucopia.Text = "Cornucopia: " .. (hasCornucopia() and "YES" or "No")
        Labels.GardenCard.Text = "Garden Cards: " .. formatNumber(Stats.GardenCards)
        Labels.Baker.Text = "Baker: " .. (bakerPresent() and "Detected" or "Not detected")
        Labels.Mode.Text = string.format("Mode: %s | Home: %s", movementMethod(), configHomeWorld())
        Labels.SeedDropsStatus.Text = "Seed Drops: " .. formatNumber(Stats.SeedDrops)
        Labels.GearUsedStatus.Text = "Gear Used: " .. formatNumber(Stats.GearsUsed)
        Labels.PetEquipStatus.Text = string.format("Pets Equipped: %s | Sold: %s", formatNumber(Stats.PetsEquipped), formatNumber(Stats.PetsSold))
        Labels.EclipseStatus.Text = "Eclipse Merges: " .. formatNumber(Stats.EclipseMerges)
        Labels.MailSentStatus.Text = "Mail Sent: " .. formatNumber(Stats.MailSent)
        Labels.AuctionStatus.Text = "Auctions Bought: " .. formatNumber(Stats.AuctionsBought)
        local ramText = "?"
        pcall(function() ramText = formatNumber(RobloxStats:GetTotalMemoryUsageMb()) end)
        Labels.RamStatus.Text = "RAM: " .. tostring(ramText) .. " MB"
        Labels.RealOnly.Text = "REAL-ONLY: " .. (Config.RealOnly and "ON" or "OFF")
        Labels.CoreSupport.Text = string.format("Core: H=%s P=%s S=%s", supportText("Harvest"), supportText("Plant"), supportText("Sell"))
        Labels.ShopSupport.Text = string.format("Shops: Seed=%s Gear=%s Crate=%s", supportText("SeedShop"), supportText("GearShop"), supportText("CrateShop"))
        Labels.PetSupport.Text = string.format("Pets: Tame=%s UI=%s", supportText("WildPet"), supportText("PetUI"))
        Labels.WorldSupport.Text = "World: " .. supportText("WorldTravel")
        Labels.EclipseSupport.Text = "Eclipse: " .. supportText("Eclipse")
        Labels.AuctionSupport.Text = "Auction: " .. supportText("Auction")
        Labels.MailSupport.Text = "Mail: " .. supportText("Mail")
        Labels.ClaimsSupport.Text = "Claims: " .. supportText("Claims")
        Labels.SemanticsSupport.Text = "SellMultiplier: " .. supportText("SellFruitMultiplier")
        Labels.EventSeedSupport.Text = "EventMarkers: " .. supportText("EventSeedMarkers")
        Labels.Network.Text = "Network: " .. (Stats.NetworkReady and (Config.RealOnly and "EXACT-PACKET MODE" or "OK") or "NOT READY")
        Labels.Last.Text = string.format("Last: %s (%ss ago)", Stats.LastAction, tostring(since))

        task.wait(0.5)
    end
end)

--// CLEANUP
Controller.GetFeatureSupport = function()
    return FeatureSupport
end

Controller.Destroy = function()
    if not ALIVE then return end
    ALIVE = false
    pcall(function() RunService:Set3dRenderingEnabled(true) end)
    pcall(function() GUI:Destroy() end)
    Lock.Owner = nil
    setStatus("Stopped")
end

-- Character recovery
LP.CharacterAdded:Connect(function()
    task.wait(1)
    Lock.Owner = nil
    Lock.Since = 0
    setStatus("Respawned")
end)

setStatus("OneClick GAG2 ready")
print("[OneClick GAG2] Loaded | discord.gg/chuoiihub")
