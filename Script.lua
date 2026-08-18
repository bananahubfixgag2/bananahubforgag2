--[[
    ONECLICK GAG2 - REBUILD 2026-08-19
    External config only: getgenv().Config

    Design goals:
      * Core farming is driven by the game's SharedModules.Networking API.
      * Garden.CollectFruit follows the public open-source GAG2 implementation.
      * Other actions are enabled only when the corresponding packet/path is
        actually present at runtime; no fake counter-only "success".
      * Shop loops read live ReplicatedStorage.StockValues before purchasing.
      * Tool-based actions (watering/sprinklers/egg/pack/crate) use real Tool:Activate().
      * UI/prompt fallbacks only act on visible/real in-game prompts or buttons.
      * Every subsystem exposes a capability/status line so a patch cannot silently no-op.

    This source intentionally does NOT define a user configuration table.
]]

repeat task.wait() until game:IsLoaded()

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local TeleportService = game:GetService("TeleportService")
local VirtualUser = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")
local CoreGui = game:GetService("CoreGui")
local HttpService = game:GetService("HttpService")
local StatsService = game:GetService("Stats")

local LP = Players.LocalPlayer
repeat task.wait() until LP
repeat task.wait() until LP.Character or LP.CharacterAdded:Wait()

local ENV = (getgenv and getgenv()) or _G
local Config = ENV.Config

if type(Config) ~= "table" then
    warn("[OneClick GAG2] getgenv().Config is missing. Put config above loader.")
    return
end

-- Kill an older copy cleanly.
if ENV.__ONECLICK_GAG2_REBUILD and type(ENV.__ONECLICK_GAG2_REBUILD.Stop) == "function" then
    pcall(ENV.__ONECLICK_GAG2_REBUILD.Stop)
end

local Controller = {}
ENV.__ONECLICK_GAG2_REBUILD = Controller
local Alive = true

--==============================================================
-- CONFIG HELPERS
--==============================================================
local function C(...)
    local cur = Config
    for i = 1, select("#", ...) do
        if type(cur) ~= "table" then return nil end
        cur = rawget(cur, select(i, ...))
    end
    return cur
end

local function enabled(...)
    return C(...) == true
end

local function num(default, ...)
    local v = tonumber(C(...))
    if v == nil then return default end
    return v
end

local function str(default, ...)
    local v = C(...)
    if type(v) == "string" then return v end
    return default
end

local function norm(s)
    s = tostring(s or ""):lower()
    s = s:gsub("’", "'")
    s = s:gsub("[^%w]", "")
    return s
end

local function tableAllows(tbl, name, default)
    if type(tbl) ~= "table" then return default == true end
    if tbl[name] ~= nil then return tbl[name] == true end
    local n = norm(name)
    for k, v in pairs(tbl) do
        if type(k) == "string" and type(v) == "boolean" and norm(k) == n then
            return v
        end
    end
    return default == true
end

local function inList(tbl, name)
    if type(tbl) ~= "table" then return false end
    local n = norm(name)
    for k, v in pairs(tbl) do
        if type(k) == "number" and norm(v) == n then return true end
        if type(k) == "string" and norm(k) == n and (v == true or type(v) == "number" or type(v) == "string" or type(v) == "table") then
            return true
        end
    end
    return false
end

local function firstNonNil(...)
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v ~= nil then return v end
    end
end

--==============================================================
-- STATE / STATUS
--==============================================================
local State = {
    Started = os.clock(),
    LastAction = "Booting",
    LastError = "",
    Harvested = 0,
    Planted = 0,
    Sold = 0,
    SeedsBought = 0,
    GearsBought = 0,
    CratesBought = 0,
    PetsTamed = 0,
    ToolsUsed = 0,
    EventSeeds = 0,
    Expands = 0,
    MailClaims = 0,
    CardClaims = 0,
    NetworkReady = false,
    PlotReady = false,
    Capabilities = {},
    PacketPaths = {},
    LastSell = 0,
    LastWebhook = 0,
}

local function log(msg)
    State.LastAction = tostring(msg)
    if enabled("Debug", "Console") then
        print("[OneClick GAG2]", msg)
    end
end

local function errlog(where, e)
    State.LastError = tostring(where) .. ": " .. tostring(e)
    warn("[OneClick GAG2] " .. State.LastError)
end

--==============================================================
-- NETWORKING: STRICT RUNTIME CAPABILITY RESOLUTION
--==============================================================
local Networking
do
    local mod
    local shared = RS:FindFirstChild("SharedModules") or RS:WaitForChild("SharedModules", 30)
    if shared then mod = shared:FindFirstChild("Networking") or shared:WaitForChild("Networking", 15) end
    if not mod then
        for _, d in ipairs(RS:GetDescendants()) do
            if d:IsA("ModuleScript") and d.Name == "Networking" then
                mod = d
                break
            end
        end
    end

    if mod then
        local ok, res = pcall(require, mod)
        if ok and type(res) == "table" then
            Networking = res
            State.NetworkReady = true
        else
            errlog("require Networking", res)
        end
    else
        errlog("Networking", "ModuleScript not found")
    end
end

local function getPath(root, path)
    local cur = root
    for token in tostring(path):gmatch("[^%.]+") do
        if type(cur) ~= "table" then return nil end
        cur = rawget(cur, token)
        if cur == nil then return nil end
    end
    return cur
end

local function packet(path)
    if type(Networking) ~= "table" then return nil end
    local p = getPath(Networking, path)
    if type(p) == "table" and type(p.Fire) == "function" then
        return p
    end
    return nil
end

local function resolve(capName, paths)
    for _, pth in ipairs(paths) do
        local p = packet(pth)
        if p then
            State.Capabilities[capName] = true
            State.PacketPaths[capName] = pth
            return p
        end
    end
    State.Capabilities[capName] = false
    State.PacketPaths[capName] = "MISSING"
    return nil
end

local function fire(p, ...)
    if not p or type(p.Fire) ~= "function" then return false, nil end
    local args = table.pack(...)
    local ok, res = pcall(function()
        return p:Fire(table.unpack(args, 1, args.n))
    end)
    if not ok then
        return false, res
    end
    return true, res
end

-- Verified from public open-source GAG2 harvest.
local P_CollectFruit = resolve("HARVEST", {
    "Garden.CollectFruit",
})

-- Runtime-resolved exact names used by current public GAG2 automation.
local P_PlantSeed = resolve("PLANT", {
    "Plant.PlantSeed",
    "Garden.PlantSeed",
})
local P_PreviewSellAll = resolve("SELL_PREVIEW", {
    "NPCS.PreviewSellAll",
    "NPCs.PreviewSellAll",
    "Sell.PreviewSellAll",
})
local P_SellAll = resolve("SELL", {
    "NPCS.SellAll",
    "NPCs.SellAll",
    "Sell.SellAll",
})
local P_PurchaseSeed = resolve("BUY_SEED", {
    "SeedShop.PurchaseSeed",
    "Shop.PurchaseSeed",
})
local P_PurchaseGear = resolve("BUY_GEAR", {
    "GearShop.PurchaseGear",
    "Shop.PurchaseGear",
})
local P_PurchaseCrate = resolve("BUY_CRATE", {
    "CrateShop.PurchaseCrate",
    "PropShop.PurchaseCrate",
    "PropsShop.PurchaseCrate",
})
local P_WildPetTame = resolve("TAME_PET", {
    "Pets.WildPetTame",
    "Pets.TameWildPet",
})
local P_GetEquippedPets = resolve("GET_EQUIPPED_PETS", {
    "Pets.GetEquippedPets",
})
local P_GetPets = resolve("GET_PETS", {
    "Pets.GetPets",
    "Pets.GetOwnedPets",
    "Pets.GetInventoryPets",
})
local P_EquipPet = resolve("EQUIP_PET", {
    "Pets.EquipPet",
    "Pets.Equip",
})
local P_UnequipPet = resolve("UNEQUIP_PET", {
    "Pets.UnequipPet",
    "Pets.Unequip",
})
local P_SellPet = resolve("SELL_PET", {
    "Pets.SellPet",
    "Pets.Sell",
})
local P_BuyPetSlot = resolve("BUY_PET_SLOT", {
    "Pets.BuyPetSlot",
    "Pets.PurchasePetSlot",
    "PetShop.BuyPetSlot",
})
local P_ClaimMailbox = resolve("MAILBOX", {
    "Mailbox.ClaimAll",
    "Mail.ClaimAll",
    "Mailbox.ClaimAllMail",
})
local P_ClaimGifts = resolve("GIFTS", {
    "Gifts.ClaimAll",
    "Mailbox.ClaimAllGifts",
})
local P_RedeemCode = resolve("CODES", {
    "Codes.RedeemCode",
    "Code.RedeemCode",
})
local P_StealBegin = resolve("STEAL_BEGIN", {
    "Steal.BeginSteal",
})
local P_StealComplete = resolve("STEAL_COMPLETE", {
    "Steal.CompleteSteal",
})
local P_ShoveSwing = resolve("SHOVEL_SWING", {
    "Shovel.SwingShovel",
})
local P_ShoveHit = resolve("SHOVEL_HIT", {
    "Shovel.HitPlayer",
})

-- Optional debug dump: this does not fire anything.
local function dumpPacketPaths()
    if not enabled("Debug", "Dump Network Paths") or type(Networking) ~= "table" then return end
    local seen = {}
    local rows = {}
    local function walk(t, path, depth)
        if type(t) ~= "table" or seen[t] or depth > 7 then return end
        seen[t] = true
        if type(rawget(t, "Fire")) == "function" then
            rows[#rows+1] = path
            return
        end
        for k, v in pairs(t) do
            if type(k) == "string" and type(v) == "table" then
                walk(v, path == "" and k or (path .. "." .. k), depth + 1)
            end
        end
    end
    pcall(walk, Networking, "", 0)
    table.sort(rows)
    print("[OneClick GAG2] ===== NETWORK PACKETS =====")
    for _, pth in ipairs(rows) do print(pth) end
end
dumpPacketPaths()

--==============================================================
-- CHARACTER / MOVEMENT
--==============================================================
local function char()
    return LP.Character
end
local function hum()
    local c = char()
    return c and c:FindFirstChildOfClass("Humanoid")
end
local function hrp()
    local c = char()
    return c and c:FindFirstChild("HumanoidRootPart")
end
local function backpack()
    return LP:FindFirstChildOfClass("Backpack")
end

local MoveLock = {owner=nil, since=0}
local function acquire(owner, timeout)
    timeout = timeout or 3
    local started = os.clock()
    while Alive do
        if not MoveLock.owner or MoveLock.owner == owner or os.clock() - MoveLock.since > 20 then
            MoveLock.owner = owner
            MoveLock.since = os.clock()
            return true
        end
        if os.clock() - started > timeout then return false end
        task.wait(0.05)
    end
    return false
end
local function release(owner)
    if MoveLock.owner == owner then
        MoveLock.owner = nil
        MoveLock.since = 0
    end
end

local function moveToCF(cf, owner)
    local root = hrp()
    if not root or not cf then return false end
    local method = str("Tween", "General", "Movement Method")
    local speed = math.max(40, num(180, "General", "Tween Speed"))
    if method == "Teleport" then
        root.CFrame = cf
        return true
    end
    local dist = (root.Position - cf.Position).Magnitude
    if dist < 3 then
        root.CFrame = cf
        return true
    end
    local tw = TweenService:Create(root, TweenInfo.new(dist/speed, Enum.EasingStyle.Linear), {CFrame=cf})
    tw:Play()
    local t0 = os.clock()
    while Alive and tw.PlaybackState == Enum.PlaybackState.Playing and os.clock()-t0 < math.max(3, dist/speed+3) do
        task.wait(0.05)
    end
    pcall(function() tw:Cancel() end)
    return true
end

--==============================================================
-- PLOT / INVENTORY
--==============================================================
local CachedPlot
local function ownerMatches(inst)
    if not inst then return false end
    local uid = firstNonNil(inst:GetAttribute("OwnerUserId"), inst:GetAttribute("UserId"))
    if tonumber(uid) == LP.UserId then return true end
    local owner = inst:GetAttribute("Owner")
    if owner then
        local x = tostring(owner):lower()
        if x == LP.Name:lower() or x == LP.DisplayName:lower() or x:find(LP.Name:lower(), 1, true) then
            return true
        end
    end
    return false
end

local function getPlot()
    if CachedPlot and CachedPlot.Parent then return CachedPlot end
    local gardens = workspace:FindFirstChild("Gardens")
    if gardens then
        local plotId = LP:GetAttribute("PlotId")
        if plotId ~= nil then
            local p = gardens:FindFirstChild("Plot" .. tostring(plotId)) or gardens:FindFirstChild(tostring(plotId))
            if p then CachedPlot = p; State.PlotReady = true; return p end
        end
        for _, p in ipairs(gardens:GetChildren()) do
            if ownerMatches(p) then CachedPlot = p; State.PlotReady = true; return p end
        end
    end
    for _, area in ipairs(CollectionService:GetTagged("PlantArea")) do
        local m = area:FindFirstAncestorWhichIsA("Model")
        local cur = m
        while cur and cur ~= workspace do
            if ownerMatches(cur) then CachedPlot = cur; State.PlotReady = true; return cur end
            cur = cur.Parent
        end
    end
    State.PlotReady = false
    return nil
end

local function getPlantsFolder()
    local p = getPlot()
    return p and p:FindFirstChild("Plants")
end

local function plantSeedName(m)
    return firstNonNil(
        m:GetAttribute("CorePartName"),
        m:GetAttribute("SeedName"),
        m:GetAttribute("Fruit"),
        m:GetAttribute("PlantName"),
        m.Name:match("^%d+_(.+)$")
    )
end

local function plantId(m)
    return firstNonNil(m:GetAttribute("PlantId"), m.Name:match("^(%d+)_"))
end

local function fruitId(m)
    return firstNonNil(m:GetAttribute("FruitId"), m.Name:match("^%d+_%d+_(.+)$"), "")
end

local function readWeight(inst)
    for _, k in ipairs({"Weight","Kg","KG","WeightKG","WeightKg","Mass"}) do
        local v = tonumber(inst:GetAttribute(k))
        if v then return v end
    end
    for _, d in ipairs(inst:GetDescendants()) do
        if d:IsA("NumberValue") and (norm(d.Name) == "weight" or norm(d.Name) == "kg") then
            return tonumber(d.Value) or 0
        end
    end
    return 0
end

local function readMutation(inst)
    for _, k in ipairs({"Mutation","MutationName","Variant"}) do
        local v = inst:GetAttribute(k)
        if type(v) == "string" and v ~= "" then return v end
    end
    local muts = inst:FindFirstChild("Mutations")
    if muts then
        local names = {}
        for _, d in ipairs(muts:GetChildren()) do
            names[#names+1] = d.Name
        end
        return table.concat(names, ",")
    end
    return ""
end

local function scanTools()
    local out = {}
    local function scan(c)
        if not c then return end
        for _, t in ipairs(c:GetChildren()) do
            if t:IsA("Tool") then out[#out+1] = t end
        end
    end
    scan(backpack())
    scan(char())
    return out
end

local function toolName(t)
    return tostring(firstNonNil(t:GetAttribute("SeedTool"), t:GetAttribute("GearName"), t:GetAttribute("ItemName"), t.Name))
end

local function countTool(name)
    local target = norm(name)
    local n = 0
    for _, t in ipairs(scanTools()) do
        if norm(toolName(t)) == target or norm(t.Name) == target or norm(t.Name:gsub("%s+[Ss]eed$","")) == target then
            n += tonumber(t:GetAttribute("Count")) or tonumber(t:GetAttribute("Amount")) or 1
        end
    end
    return n
end

local function findTool(name)
    local target = norm(name)
    for _, t in ipairs(scanTools()) do
        if norm(toolName(t)) == target or norm(t.Name) == target or norm(t.Name:gsub("%s+[Ss]eed$","")) == target then
            return t
        end
    end
end

local function countPlantsBySeed()
    local counts = {}
    local f = getPlantsFolder()
    if not f then return counts end
    for _, p in ipairs(f:GetChildren()) do
        local n = plantSeedName(p)
        if n then counts[norm(n)] = (counts[norm(n)] or 0) + 1 end
    end
    return counts
end

local function totalPlantCount()
    local f = getPlantsFolder()
    return f and #f:GetChildren() or 0
end

local function getCurrency()
    local candidates = {"Sheckles","Sheckle","Leaves","Money","Cash","Coins"}
    local ls = LP:FindFirstChild("leaderstats")
    if ls then
        for _, n in ipairs(candidates) do
            local v = ls:FindFirstChild(n)
            if v and v:IsA("ValueBase") and tonumber(v.Value) then return tonumber(v.Value), n end
        end
    end
    for _, n in ipairs(candidates) do
        local a = LP:GetAttribute(n)
        if type(a) == "number" then return a, n end
    end
    local data = LP:FindFirstChild("Data")
    if data then
        for _, d in ipairs(data:GetDescendants()) do
            if d:IsA("ValueBase") and tonumber(d.Value) then
                for _, n in ipairs(candidates) do
                    if norm(d.Name) == norm(n) then return tonumber(d.Value), n end
                end
            end
        end
    end
    return 0, "?"
end

--==============================================================
-- HARVEST
--==============================================================
local function harvestAllowed(seed, fruit)
    local hcfg = C("Harvest")
    if type(hcfg) == "table" then
        local filter = hcfg["Fruit"]
        if type(filter) == "table" and next(filter) ~= nil and not tableAllows(filter, seed, false) then
            return false
        end

        local minKg = tonumber(hcfg["Min KG"]) or 0
        if minKg > 0 and readWeight(fruit) < minKg then return false end

        local mutation = readMutation(fruit)
        local skip = hcfg["Skip Mutation"]
        if mutation ~= "" and type(skip) == "table" then
            for k,v in pairs(skip) do
                local name = type(k)=="string" and k or v
                if v == true or type(k)=="number" then
                    if norm(mutation):find(norm(name),1,true) then return false end
                end
            end
        end

        local only = hcfg["Mutation"]
        if type(only) == "table" and next(only) ~= nil then
            local matched = false
            for k,v in pairs(only) do
                local name = type(k)=="string" and k or v
                if v == true or type(k)=="number" then
                    if norm(mutation):find(norm(name),1,true) then matched = true break end
                end
            end
            if not matched then return false end
        end
    end

    local mutatedOnly = C("Collect Plant If Mutated")
    if type(mutatedOnly) == "table" and inList(mutatedOnly, seed) and readMutation(fruit) == "" then
        return false
    end

    local targetKg = C("Wait Plant Reach Target KG")
    if type(targetKg) == "table" then
        for k,v in pairs(targetKg) do
            if norm(k)==norm(seed) and tonumber(v) and readWeight(fruit) < tonumber(v) then
                return false
            end
        end
    end
    return true
end

local function harvestOnce()
    if not enabled("Harvest","Enable") or not P_CollectFruit then return end
    local f = getPlantsFolder()
    if not f then return end
    local delay = math.max(0.02, num(0.08, "Harvest","Delay"))

    for _, plant in ipairs(f:GetChildren()) do
        if not Alive or not enabled("Harvest","Enable") then break end
        local seed = plantSeedName(plant)
        local pid = plantId(plant)
        if seed and pid then
            local fruits = plant:FindFirstChild("Fruits")
            if fruits and #fruits:GetChildren() > 0 then
                for _, fruit in ipairs(fruits:GetChildren()) do
                    if harvestAllowed(seed, fruit) then
                        local ok = fire(P_CollectFruit, pid, fruitId(fruit))
                        if ok then
                            State.Harvested += 1
                            log("Harvest: " .. tostring(seed))
                            task.wait(delay)
                        end
                    end
                end
            elseif harvestAllowed(seed, plant) then
                local ok = fire(P_CollectFruit, pid, "")
                if ok then
                    State.Harvested += 1
                    log("Harvest: " .. tostring(seed))
                    task.wait(delay)
                end
            end
        end
    end
end

task.spawn(function()
    while Alive do
        local ok,e = pcall(harvestOnce)
        if not ok then errlog("Harvest",e) end
        task.wait(math.max(0.08, num(0.15,"Harvest","Loop Delay")))
    end
end)

--==============================================================
-- PLANT
--==============================================================
local function seedTools()
    local list = {}
    for _, t in ipairs(scanTools()) do
        local seed = t:GetAttribute("SeedTool")
        if seed or norm(t.Name):find("seed",1,true) then
            seed = tostring(seed or t.Name:gsub("%s+[Ss]eed$",""))
            list[#list+1] = {tool=t, seed=seed}
        end
    end
    return list
end

local function getPlantAreas(plot)
    local out = {}
    for _, a in ipairs(CollectionService:GetTagged("PlantArea")) do
        if a:IsA("BasePart") and plot and a:IsDescendantOf(plot) then out[#out+1]=a end
    end
    if #out == 0 and plot then
        for _, d in ipairs(plot:GetDescendants()) do
            if d:IsA("BasePart") and (norm(d.Name):find("plantarea",1,true) or d:GetAttribute("PlantArea")==true) then
                out[#out+1]=d
            end
        end
    end
    return out
end

local function occupiedPositions()
    local pts = {}
    local f = getPlantsFolder()
    if f then
        for _, p in ipairs(f:GetChildren()) do
            local ok,cf = pcall(function() return p:GetPivot() end)
            if ok then pts[#pts+1] = cf.Position end
        end
    end
    return pts
end

local function plantPositions(maxNeeded)
    local plot = getPlot()
    if not plot then return {} end
    local areas = getPlantAreas(plot)
    local out = {}
    local gap = math.max(1.2, num(2.5,"Plant Seed","Gap"))
    local existing = occupiedPositions()

    local function clear(p)
        for _, q in ipairs(existing) do
            local dx,dz=p.X-q.X,p.Z-q.Z
            if dx*dx+dz*dz < (gap*0.8)^2 then return false end
        end
        for _, q in ipairs(out) do
            local dx,dz=p.X-q.X,p.Z-q.Z
            if dx*dx+dz*dz < (gap*0.8)^2 then return false end
        end
        return true
    end

    for _, area in ipairs(areas) do
        local sx,sz=area.Size.X,area.Size.Z
        for x=-sx/2+gap/2, sx/2-gap/2, gap do
            for z=-sz/2+gap/2, sz/2-gap/2, gap do
                local p=(area.CFrame*CFrame.new(x,area.Size.Y/2+0.05,z)).Position
                if clear(p) then
                    out[#out+1]=p
                    if #out>=maxNeeded then return out end
                end
            end
        end
    end
    return out
end

local function plantTargetFor(seed)
    local amounts = C("Plant Seed","Amount")
    if type(amounts)=="table" then
        for k,v in pairs(amounts) do
            if norm(k)==norm(seed) and tonumber(v) then return tonumber(v) end
        end
    end
    return math.huge
end

local function plantOnce()
    if not enabled("Plant Seed","Enable") or not P_PlantSeed then return end
    local maxPlants = num(200, "Max Plant Fruit")
    if totalPlantCount() >= maxPlants then return end

    local allowed = C("Plant Seed","Seed")
    local counts = countPlantsBySeed()
    local tools = seedTools()
    if #tools == 0 then return end

    local maxSlots = math.max(0, maxPlants-totalPlantCount())
    local positions = plantPositions(math.min(maxSlots, 100))
    if #positions == 0 then return end
    local idx = 1
    local h = hum()

    for _, item in ipairs(tools) do
        if idx>#positions or not Alive then break end
        local seed=item.seed
        if tableAllows(allowed,seed,false) then
            local current=counts[norm(seed)] or 0
            local target=plantTargetFor(seed)
            local available=tonumber(item.tool:GetAttribute("Count")) or 1
            local need=math.min(available, math.max(0,target-current))
            if target==math.huge then need=available end
            if need>0 then
                if h then pcall(function() h:EquipTool(item.tool) end) end
                for _=1,need do
                    if idx>#positions or totalPlantCount()>=maxPlants then break end
                    local before=totalPlantCount()
                    local ok=fire(P_PlantSeed,positions[idx],seed,item.tool)
                    idx+=1
                    if ok then
                        task.wait(math.max(0.05,num(0.12,"Plant Seed","Interval")))
                        if totalPlantCount()>before then
                            State.Planted+=1
                            counts[norm(seed)]=(counts[norm(seed)] or 0)+1
                            log("Plant: "..seed)
                        end
                    end
                end
            end
        end
    end
end

task.spawn(function()
    while Alive do
        local ok,e=pcall(plantOnce)
        if not ok then errlog("Plant",e) end
        task.wait(math.max(0.35,num(0.8,"Plant Seed","Loop Delay")))
    end
end)

--==============================================================
-- SELL
--==============================================================
local function sellPreview()
    if not P_PreviewSellAll then return nil end
    local ok,res=fire(P_PreviewSellAll)
    if ok and type(res)=="table" then return res end
end

local function shouldSell()
    local sc=C("Auto Sell")
    if type(sc)~="table" or sc["Enable"]~=true then return false end
    local mode=tostring(sc["Mode"] or "InventoryPercent")
    local preview=sellPreview()
    local count=preview and tonumber(firstNonNil(preview.FruitCount,preview.Count,preview.ItemCount)) or nil
    local value=preview and tonumber(firstNonNil(preview.Value,preview.Sheckles,preview.Price,preview.TotalValue)) or nil

    if mode=="Timer" then
        return os.clock()-State.LastSell >= (tonumber(sc["IntervalSec"]) or 60)
    elseif mode=="Value" then
        return value and value >= (tonumber(sc["MinValue"]) or math.huge)
    else
        local pct=tonumber(sc["InventoryPercent"]) or 80
        local cap=tonumber(LP:GetAttribute("FruitCapacity") or LP:GetAttribute("BackpackCapacity") or Config["Max Plant Fruit"]) or 200
        if count then return count>=math.max(1,math.floor(cap*pct/100)) end
    end
    return false
end

task.spawn(function()
    while Alive do
        if P_SellAll and shouldSell() then
            local before=getCurrency()
            local ok=fire(P_SellAll)
            if ok then
                task.wait(0.3)
                local after=getCurrency()
                if after>before then
                    State.Sold+=1
                    State.LastSell=os.clock()
                    log("Sell All +$"..tostring(math.floor(after-before)))
                end
            end
        end
        task.wait(0.5)
    end
end)

--==============================================================
-- LIVE STOCK + SHOP BUYING
--==============================================================
local function stockRoot()
    return RS:FindFirstChild("StockValues")
end

local function shopFolder(names)
    local root=stockRoot()
    if not root then return nil end
    for _,n in ipairs(names) do
        local f=root:FindFirstChild(n)
        if f then return f:FindFirstChild("Items") or f end
    end
    return nil
end

local function stockEntries(folder)
    local out={}
    if not folder then return out end
    for _,v in ipairs(folder:GetChildren()) do
        local amount
        if v:IsA("ValueBase") then amount=tonumber(v.Value)
        else amount=tonumber(v:GetAttribute("Stock") or v:GetAttribute("Amount")) end
        if amount and amount>0 then out[#out+1]={name=v.Name,amount=amount,obj=v} end
    end
    return out
end

local function configItemLimit(section,item)
    local limits=C(section,"Max Owned")
    if type(limits)=="table" then
        for k,v in pairs(limits) do
            if norm(k)==norm(item) and tonumber(v) then return tonumber(v) end
        end
    end
    return math.huge
end

local function sortedSelected(section, entries, itemKey)
    local allow=C(section,itemKey)
    local pri=C(section,"Priority")
    local out={}
    for _,e in ipairs(entries) do
        if tableAllows(allow,e.name,false) then out[#out+1]=e end
    end
    table.sort(out,function(a,b)
        local pa,pb=999999,999999
        if type(pri)=="table" then
            for k,v in pairs(pri) do
                if norm(k)==norm(a.name) then pa=tonumber(v) or pa end
                if norm(k)==norm(b.name) then pb=tonumber(v) or pb end
            end
        end
        return pa<pb
    end)
    return out
end

local function buyShop(section,itemKey,folders,pkt,counterKey)
    if not enabled(section,"Enable") or not pkt then return end
    local money=getCurrency()
    local reserve=num(0,section,"Reserve")
    if money<=reserve then return end
    local entries=sortedSelected(section,stockEntries(shopFolder(folders)),itemKey)
    local maxCycle=math.max(1,num(10,section,"Max Per Cycle"))
    local bought=0
    for _,e in ipairs(entries) do
        if bought>=maxCycle then break end
        local owned=countTool(e.name)
        local lim=configItemLimit(section,e.name)
        local n=math.min(e.amount, maxCycle-bought, math.max(0,lim-owned))
        for _=1,n do
            if getCurrency()<=reserve then break end
            local before=countTool(e.name)
            local ok=fire(pkt,e.name)
            if ok then
                task.wait(math.max(0.08,num(0.15,section,"Interval")))
                local after=countTool(e.name)
                if after>before then
                    State[counterKey]+=1
                    bought+=1
                    log(section..": "..e.name)
                end
            end
        end
    end
end

task.spawn(function()
    while Alive do
        local ok,e=pcall(buyShop,"Buy Seed","Seed",{"SeedShop","Seeds"},P_PurchaseSeed,"SeedsBought")
        if not ok then errlog("Buy Seed",e) end
        task.wait(math.max(0.8,num(2,"Buy Seed","Loop Delay")))
    end
end)

task.spawn(function()
    while Alive do
        local ok,e=pcall(buyShop,"Buy Gear","Gear",{"GearShop","Gears"},P_PurchaseGear,"GearsBought")
        if not ok then errlog("Buy Gear",e) end
        task.wait(math.max(1,num(2.5,"Buy Gear","Loop Delay")))
    end
end)

task.spawn(function()
    while Alive do
        local ok,e=pcall(buyShop,"Crate","Crate",{"CrateShop","PropShop","PropsShop","Props"},P_PurchaseCrate,"CratesBought")
        if not ok then errlog("Buy Crate",e) end
        task.wait(math.max(1,num(3,"Crate","Loop Delay")))
    end
end)

--==============================================================
-- TOOL USE: WATER / SPRINKLER / EGGS / PACKS / CRATES
--==============================================================
local LastToolUse={}
local function equipActivate(t)
    if not t or not t.Parent then return false end
    local h=hum()
    if not h then return false end
    pcall(function() h:EquipTool(t) end)
    task.wait(0.08)
    local ok=pcall(function() t:Activate() end)
    if ok then
        State.ToolsUsed+=1
        LastToolUse[t]=os.clock()
    end
    return ok
end

local function toolAllowedByConfig(t)
    local n=toolName(t)
    local ln=norm(n)
    if ln:find("egg",1,true) then
        return enabled("Egg","Open") and tableAllows(C("Egg","Egg"),n,false)
    elseif ln:find("seedpack",1,true) or ln:find("harvestpack",1,true) then
        return enabled("Seed Pack","Open") and tableAllows(C("Seed Pack","Pack"),n,false)
    elseif ln:find("crate",1,true) or ln:find("chest",1,true) then
        return enabled("Crate","Open") and tableAllows(C("Crate","Open List"),n,false)
    end
    return false
end

task.spawn(function()
    while Alive do
        for _,t in ipairs(scanTools()) do
            if toolAllowedByConfig(t) then
                if not LastToolUse[t] or os.clock()-LastToolUse[t]>1.5 then
                    if acquire("OpenTool",1) then
                        local n=t.Name
                        if equipActivate(t) then log("Open: "..n) end
                        release("OpenTool")
                    end
                end
            end
        end
        task.wait(0.7)
    end
end)

local function getPlotCenter()
    local p=getPlot()
    if not p then return nil end
    local ok,cf=pcall(function() return p:GetPivot() end)
    return ok and cf.Position or nil
end

local function useGearLoop(section, keywords)
    task.spawn(function()
        while Alive do
            if enabled(section,"Enable") then
                local list=C(section,"Gear")
                for _,t in ipairs(scanTools()) do
                    local n=toolName(t)
                    local lower=norm(n)
                    local isType=false
                    for _,k in ipairs(keywords) do if lower:find(norm(k),1,true) then isType=true break end end
                    if isType and (type(list)~="table" or next(list)==nil or tableAllows(list,n,false)) then
                        if acquire(section,1) then
                            local root=hrp()
                            local saved=root and root.CFrame
                            local center=getPlotCenter()
                            if root and center then root.CFrame=CFrame.new(center+Vector3.new(0,3,0)) end
                            if equipActivate(t) then log(section..": "..n) end
                            if root and saved then root.CFrame=saved end
                            release(section)
                            task.wait(math.max(0.5,num(3,section,"Interval")))
                        end
                    end
                end
            end
            task.wait(1)
        end
    end)
end

useGearLoop("Auto Water", {"WateringCan"})
useGearLoop("Auto Sprinkler", {"Sprinkler"})

task.spawn(function()
    while Alive do
        if enabled("Event","Cornucopia","Auto Use") then
            local t=findTool("Cornucopia")
            if t and acquire("Cornucopia",1) then
                if equipActivate(t) then log("Used Cornucopia") end
                release("Cornucopia")
                task.wait(2)
            end
        end
        local harp=C("Event","Harp")
        if type(harp)=="table" and harp["Enable"]==true then
            local cash=getCurrency()
            if cash >= (tonumber(harp["Min Currency"]) or 0) then
                local t=findTool("Harp")
                if t and acquire("Harp",1) then
                    if equipActivate(t) then log("Used Harp") end
                    release("Harp")
                    task.wait(math.max(2,tonumber(harp["Interval"]) or 5))
                end
            end
        end
        task.wait(1)
    end
end)

--==============================================================
-- PET TAME / BUY
--==============================================================
local function wildPetFolder()
    local map=workspace:FindFirstChild("Map")
    if map then
        local f=map:FindFirstChild("WildPetRef") or map:FindFirstChild("WildPets")
        if f then return f end
    end
    for _,d in ipairs(workspace:GetDescendants()) do
        if d:IsA("Folder") and (d.Name=="WildPetRef" or d.Name=="WildPets") then return d end
    end
end

local rarityRank={Common=1,Uncommon=2,Rare=3,Epic=4,Legendary=5,Mythic=6,Mythical=6,Super=7,Divine=8,Prismatic=9,Secret=10}
local function petName(ref)
    return tostring(firstNonNil(ref:GetAttribute("PetName"),ref:GetAttribute("Species"),ref:GetAttribute("Name"),ref.Name))
end
local function petVariant(ref)
    local rainbow=ref:GetAttribute("Rainbow")==true or norm(ref:GetAttribute("Mutation"))=="rainbow"
    local size=tostring(firstNonNil(ref:GetAttribute("SizeVariant"),ref:GetAttribute("Size"),"Normal"))
    return size,rainbow
end

local function petEnabled(name)
    return tableAllows(C("Pet","Auto Buy","Pet"),name,false)
end

local function bestWildPet()
    local f=wildPetFolder()
    if not f then return nil end
    local best,bscore
    local maxPrice=num(math.huge,"Pet","Auto Buy","Max Price")
    for _,ref in ipairs(f:GetChildren()) do
        if ref:IsA("BasePart") or ref:IsA("Model") then
            local owner=tonumber(firstNonNil(ref:GetAttribute("OwnerUserId"),ref:GetAttribute("UserId"),0)) or 0
            local name=petName(ref)
            local price=tonumber(firstNonNil(ref:GetAttribute("Price"),ref:GetAttribute("Cost"),0)) or 0
            if owner==0 and petEnabled(name) and price<=maxPrice and price<=getCurrency() then
                local rarity=tostring(firstNonNil(ref:GetAttribute("Rarity"),"Common"))
                local sz,rainbow=petVariant(ref)
                local score=(rarityRank[rarity] or 0)*100
                if sz=="Big" then score+=20 elseif sz=="Mega" then score+=40 elseif sz=="Huge" then score+=30 end
                if rainbow then score+=25 end
                if not best or score>bscore then best,bscore=ref,score end
            end
        end
    end
    return best
end

local function refCF(ref)
    if ref:IsA("BasePart") then return ref.CFrame end
    local ok,cf=pcall(function() return ref:GetPivot() end)
    return ok and cf or nil
end

task.spawn(function()
    while Alive do
        if enabled("Pet","Auto Buy","Enable") and P_WildPetTame then
            local ref=bestWildPet()
            if ref and acquire("PetTame",2) then
                local root=hrp()
                local saved=root and root.CFrame
                local cf=refCF(ref)
                if cf then moveToCF(cf*CFrame.new(0,3,3),"PetTame") end
                local beforeOwner=tonumber(ref:GetAttribute("OwnerUserId") or 0) or 0
                local t0=os.clock()
                while Alive and ref.Parent and os.clock()-t0<12 do
                    fire(P_WildPetTame,ref)
                    task.wait(0.15)
                    local now=tonumber(ref:GetAttribute("OwnerUserId") or 0) or 0
                    if now==LP.UserId then
                        State.PetsTamed+=1
                        log("Tamed: "..petName(ref))
                        break
                    end
                end
                root=hrp()
                if root and saved then root.CFrame=saved end
                release("PetTame")
            end
        end
        task.wait(math.max(0.4,num(1,"Pet","Auto Buy","Interval")))
    end
end)

-- Pet inventory/equip adapter: operates only if current game exposes the packets.
local function petIdFromEntry(p)
    if type(p)~="table" then return nil end
    return firstNonNil(p.Id,p.ID,p.PetId,p.PetID,p.UUID,p.Uuid,p.Guid,p.GUID)
end
local function petSpeciesFromEntry(p)
    if type(p)~="table" then return "" end
    return tostring(firstNonNil(p.Name,p.PetName,p.Species,p.Type,""))
end

local function getPetTable()
    if not P_GetPets then return nil end
    local ok,res=fire(P_GetPets)
    if ok and type(res)=="table" then return res end
end
local function getEquippedTable()
    if not P_GetEquippedPets then return nil end
    local ok,res=fire(P_GetEquippedPets)
    if ok and type(res)=="table" then return res end
end

local function petNightNow()
    local v=RS:FindFirstChild("Night")
    if v and v:IsA("BoolValue") then return v.Value end
    return Lighting.ClockTime>=18 or Lighting.ClockTime<6
end

local function managePets()
    local useNight = enabled("Pet","Equip At Night","Enable") and petNightNow()
    local normalEnabled = enabled("Pet","Auto Equip","Enable")
    if not useNight and not normalEnabled then return end
    if not (P_GetPets and P_EquipPet) then return end
    local pets=getPetTable()
    if type(pets)~="table" then return end
    local desired = useNight and C("Pet","Equip At Night","Pet") or C("Pet","Auto Equip","Pet")
    if type(desired)~="table" then return end

    local candidates={}
    for _,p in pairs(pets) do
        if type(p)=="table" then
            local name=petSpeciesFromEntry(p)
            local cfg
            for k,v in pairs(desired) do if norm(k)==norm(name) then cfg=v break end end
            if type(cfg)=="table" then
                candidates[#candidates+1]={p=p,name=name,priority=tonumber(cfg.Priority) or 999,amount=tonumber(cfg.Amount) or 1}
            end
        end
    end
    table.sort(candidates,function(a,b) return a.priority<b.priority end)

    local used={}
    local maxSlots=num(6,"Pet","Max Slots")
    local slots=0
    for _,e in ipairs(candidates) do
        local n=used[norm(e.name)] or 0
        if n<e.amount and slots<maxSlots then
            local id=petIdFromEntry(e.p)
            if id then
                local ok=fire(P_EquipPet,id)
                if ok then
                    used[norm(e.name)]=n+1
                    slots+=1
                    task.wait(0.15)
                end
            end
        end
    end
end

task.spawn(function()
    while Alive do
        local ok,e=pcall(managePets)
        if not ok then errlog("Pet Equip",e) end
        task.wait(4)
    end
end)

local function countPetSpecies(pets)
    local counts={}
    if type(pets)~="table" then return counts end
    for _,p in pairs(pets) do
        if type(p)=="table" then
            local n=norm(petSpeciesFromEntry(p))
            if n~="" then counts[n]=(counts[n] or 0)+1 end
        end
    end
    return counts
end

task.spawn(function()
    while Alive do
        if enabled("Pet","Auto Sell","Enable") and P_GetPets and P_SellPet then
            local ok,e=pcall(function()
                local pets=getPetTable()
                if type(pets)~="table" then return end
                local counts=countPetSpecies(pets)
                local sellList=C("Pet","Auto Sell","Pet")
                local keepList=C("Pet","Auto Sell","Keep")
                for _,p in pairs(pets) do
                    if type(p)=="table" then
                        local name=petSpeciesFromEntry(p)
                        if tableAllows(sellList,name,false) then
                            local keep=0
                            if type(keepList)=="table" then
                                for k,v in pairs(keepList) do
                                    if norm(k)==norm(name) then keep=tonumber(v) or 0 break end
                                end
                            end
                            local key=norm(name)
                            if (counts[key] or 0)>keep then
                                local id=petIdFromEntry(p)
                                if id then
                                    local before=counts[key] or 0
                                    local fired=fire(P_SellPet,id)
                                    if fired then
                                        task.wait(0.25)
                                        local afterPets=getPetTable()
                                        local afterCounts=countPetSpecies(afterPets)
                                        if (afterCounts[key] or before)<before then
                                            counts=afterCounts
                                            log("Sold pet: "..name)
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end)
            if not ok then errlog("Pet Sell",e) end
        end
        task.wait(5)
    end
end)

task.spawn(function()
    while Alive do
        if enabled("Buy Slot Pet") and P_BuyPetSlot then
            local max=num(6,"Pet","Max Slots")
            local current=tonumber(firstNonNil(LP:GetAttribute("PetSlots"),LP:GetAttribute("MaxPets"),0)) or 0
            if current>0 and current<max then
                fire(P_BuyPetSlot)
                task.wait(2)
            end
        end
        task.wait(5)
    end
end)

--==============================================================
-- EXPAND PLOT / REAL PROMPTS
--==============================================================
local PromptDebounce={}
local function promptText(p)
    return norm((p.ActionText or "").." "..(p.ObjectText or "").." "..p.Name.." "..(p.Parent and p.Parent.Name or ""))
end
local function usePrompt(p)
    if not p or not p.Parent then return false end
    if fireproximityprompt then
        local ok=pcall(fireproximityprompt,p)
        if ok then return true end
    end
    local root=hrp()
    local saved=root and root.CFrame
    local parent=p.Parent
    local cf
    if parent:IsA("BasePart") then cf=parent.CFrame
    elseif parent:IsA("Model") then pcall(function() cf=parent:GetPivot() end) end
    if root and cf then root.CFrame=cf*CFrame.new(0,2,0) end
    local ok=pcall(function()
        p:InputHoldBegin()
        task.wait(math.max(0.05,p.HoldDuration))
        p:InputHoldEnd()
    end)
    if root and saved then root.CFrame=saved end
    return ok
end

task.spawn(function()
    while Alive do
        if enabled("Buy Expand Plot") then
            local limit=num(math.huge,"Expand Limit")
            if State.Expands<limit then
                for _,d in ipairs(workspace:GetDescendants()) do
                    if d:IsA("ProximityPrompt") then
                        local tx=promptText(d)
                        if tx:find("expand",1,true) or tx:find("unlockplot",1,true) then
                            local k=tostring(d)
                            if not PromptDebounce[k] or os.clock()-PromptDebounce[k]>8 then
                                PromptDebounce[k]=os.clock()
                                local before=totalPlantCount()
                                if usePrompt(d) then
                                    State.Expands+=1
                                    log("Expand plot interaction")
                                    task.wait(1)
                                end
                                break
                            end
                        end
                    end
                end
            end
        end
        task.wait(3)
    end
end)

--==============================================================
-- EVENT/DROPPED SEED COLLECTION
--==============================================================
local function isWantedDrop(inst)
    local n=norm(inst.Name.." "..tostring(inst:GetAttribute("SeedName") or "").." "..tostring(inst:GetAttribute("ItemName") or ""))
    local cfg=C("Event","Collect Seed","Seed")
    if type(cfg)=="table" then
        for k,v in pairs(cfg) do
            local name=type(k)=="string" and k or v
            if (v==true or type(k)=="number") and n:find(norm(name),1,true) then return true end
        end
    end
    return false
end

local function touchOrPrompt(inst)
    local prompt=inst:FindFirstChildWhichIsA("ProximityPrompt",true)
    if prompt then return usePrompt(prompt) end
    local part=inst:IsA("BasePart") and inst or inst:FindFirstChildWhichIsA("BasePart",true)
    local root=hrp()
    if part and root then
        local before=#scanTools()
        root.CFrame=part.CFrame*CFrame.new(0,2,0)
        if firetouchinterest then
            pcall(function()
                firetouchinterest(root,part,0)
                task.wait()
                firetouchinterest(root,part,1)
            end)
        end
        task.wait(0.25)
        return #scanTools()~=before or not inst.Parent
    end
    return false
end

task.spawn(function()
    while Alive do
        if enabled("Event","Collect Seed","Enable") or enabled("Seed Pack","Collect") then
            local candidates={}
            for _,d in ipairs(workspace:GetDescendants()) do
                if (d:IsA("Model") or d:IsA("BasePart")) and (isWantedDrop(d) or (enabled("Seed Pack","Collect") and norm(d.Name):find("seedpack",1,true))) then
                    candidates[#candidates+1]=d
                end
            end
            for _,d in ipairs(candidates) do
                if not Alive then break end
                if acquire("DropCollect",1) then
                    local root=hrp()
                    local saved=root and root.CFrame
                    if touchOrPrompt(d) then
                        State.EventSeeds+=1
                        log("Collected drop: "..d.Name)
                    end
                    root=hrp()
                    if root and saved then root.CFrame=saved end
                    release("DropCollect")
                    task.wait(0.15)
                end
            end
        end
        task.wait(1.2)
    end
end)

--==============================================================
-- MAILBOX / GIFTS / CODES
--==============================================================
local function visibleButtonContains(words, ancestorWord)
    local pg=LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return nil end
    for _,d in ipairs(pg:GetDescendants()) do
        if d:IsA("TextButton") and d.Visible then
            local tx=norm(d.Text.." "..d.Name)
            local good=true
            for _,w in ipairs(words) do if not tx:find(norm(w),1,true) then good=false break end end
            if good then
                if ancestorWord then
                    local cur=d.Parent
                    local found=false
                    for _=1,6 do
                        if not cur then break end
                        if norm(cur.Name):find(norm(ancestorWord),1,true) then found=true break end
                        cur=cur.Parent
                    end
                    if not found then continue end
                end
                return d
            end
        end
    end
end

local function clickButton(b)
    if not b or not b.Visible then return false end
    if firesignal then
        local ok=pcall(function() firesignal(b.Activated) end)
        if ok then return true end
    end
    local pos,size=b.AbsolutePosition,b.AbsoluteSize
    if size.X>0 and size.Y>0 then
        local x,y=pos.X+size.X/2,pos.Y+size.Y/2
        return pcall(function()
            VirtualInputManager:SendMouseButtonEvent(x,y,0,true,game,0)
            task.wait(0.04)
            VirtualInputManager:SendMouseButtonEvent(x,y,0,false,game,0)
        end)
    end
    return false
end

task.spawn(function()
    while Alive do
        if enabled("Mailbox","Auto Claim") then
            local did=false
            if P_ClaimMailbox then
                local ok=fire(P_ClaimMailbox)
                did=ok
            else
                local b=visibleButtonContains({"claim","all"},"mail")
                if b then did=clickButton(b) end
            end
            if did then State.MailClaims+=1; log("Mailbox claim") end
        end
        if enabled("Mailbox","Claim Gifts") and P_ClaimGifts then fire(P_ClaimGifts) end
        task.wait(8)
    end
end)

local redeemed={}
task.spawn(function()
    while Alive do
        if enabled("Codes","Enable") and P_RedeemCode then
            local list=C("Codes","Code")
            if type(list)=="table" then
                for _,code in ipairs(list) do
                    if type(code)=="string" and code~="" and not redeemed[code] then
                        local ok=fire(P_RedeemCode,code)
                        if ok then redeemed[code]=true; log("Redeem code: "..code) end
                        task.wait(0.5)
                    end
                end
            end
        end
        task.wait(10)
    end
end)

--==============================================================
-- GARDEN CARDS / PILGRIM / BAKER / WORLD STATUS
--==============================================================
local function isFallWorld()
    for _,key in ipairs({"World","CurrentWorld","Zone","Map"}) do
        local v=LP:GetAttribute(key)
        if v and norm(v):find("fall",1,true) then return true end
    end
    return workspace:FindFirstChild("FallHarvest")~=nil or workspace:FindFirstChild("Fall Harvest")~=nil
end

local function isNight()
    local v=RS:FindFirstChild("Night")
    if v and v:IsA("BoolValue") then return v.Value end
    return Lighting.ClockTime>=18 or Lighting.ClockTime<6
end

task.spawn(function()
    while Alive do
        if enabled("Event","Garden Cards","Free Daily") then
            local b=visibleButtonContains({"free"},"card") or visibleButtonContains({"free"},"garden")
            if b and not norm(b.Text):find("robux",1,true) and not norm(b.Text):find("r$",1,true) then
                if clickButton(b) then State.CardClaims+=1; log("Garden Card FREE") end
            end
        end
        if enabled("Event","Pilgrim","Auto Claim") and isFallWorld() then
            local b=visibleButtonContains({"claim"},"pilgrim") or visibleButtonContains({"claim"},"cornucopia")
            if b then clickButton(b) end
        end
        task.wait(5)
    end
end)

-- World travel: interacts with actual Ethan/world UI only.
task.spawn(function()
    while Alive do
        local worldCfg=C("World")
        if type(worldCfg)=="table" and worldCfg["Auto Travel"]==true then
            local target=tostring(worldCfg["Target"] or "Main")
            local need=(target=="FallHarvest" and not isFallWorld()) or (target=="Main" and isFallWorld())
            if need then
                local desired=target=="FallHarvest" and "fallharvest" or "gardenvalley"
                local b=visibleButtonContains({desired=="fallharvest" and "fall" or "garden"},"world")
                if b then
                    clickButton(b)
                    log("World travel UI: "..target)
                    task.wait(8)
                else
                    for _,d in ipairs(workspace:GetDescendants()) do
                        if d:IsA("ProximityPrompt") then
                            local tx=promptText(d)
                            if tx:find("ethan",1,true) or tx:find("explorer",1,true) or tx:find("fallharvest",1,true) then
                                usePrompt(d)
                                task.wait(1)
                                break
                            end
                        end
                    end
                end
            end
        end
        task.wait(6)
    end
end)

--==============================================================
-- NIGHT STEAL - NORMAL GAME INTERACTION (NOT INSTANT-STEAL BYPASS)
--==============================================================
task.spawn(function()
    while Alive do
        if enabled("Steal","Enable") and isNight() then
            local maxCount=num(10,"Steal","Limit")
            local done=0
            for _,p in ipairs(CollectionService:GetTagged("StealPrompt")) do
                if done>=maxCount then break end
                if p:IsA("ProximityPrompt") and p.Parent and p:IsDescendantOf(workspace) then
                    local model=p.Parent:FindFirstAncestorWhichIsA("Model")
                    if model and not model:IsDescendantOf(getPlot() or LP) then
                        local seed=plantSeedName(model) or model.Name
                        local kg=readWeight(model)
                        local minKg=num(0,"Steal","Min KG")
                        if kg>=minKg and tableAllows(C("Steal","Fruit"),seed,true) then
                            if acquire("Steal",1) then
                                local root=hrp(); local saved=root and root.CFrame
                                local cf
                                pcall(function() cf=model:GetPivot() end)
                                if cf then moveToCF(cf*CFrame.new(0,3,2),"Steal") end
                                if usePrompt(p) then log("Steal attempt: "..seed); done+=1 end
                                root=hrp(); if root and saved then root.CFrame=saved end
                                release("Steal")
                            end
                        end
                    end
                end
            end
        end
        task.wait(0.7)
    end
end)

--==============================================================
-- WEBHOOK
--==============================================================
local requestFn = firstNonNil(
    rawget(ENV,"request"),
    rawget(ENV,"http_request"),
    syn and syn.request,
    http and http.request
)

local function postWebhook(title,description,fields,ping)
    local w=C("Webhook")
    if type(w)~="table" or w["Enable"]~=true then return false end
    local url=w["URL"]
    if type(url)~="string" or url=="" or type(requestFn)~="function" then return false end
    local content=""
    local did=tostring(w["DiscordId"] or "")
    if ping and did~="" then content="<@"..did..">" end
    local payload={
        username=tostring(w["Username"] or "OneClick GAG2"),
        content=content,
        embeds={{title=title,description=description,fields=fields or {},timestamp=os.date("!%Y-%m-%dT%H:%M:%SZ")}}
    }
    local ok=pcall(function()
        requestFn({
            Url=url,
            Method="POST",
            Headers={["Content-Type"]="application/json"},
            Body=HttpService:JSONEncode(payload),
        })
    end)
    return ok
end

task.spawn(function()
    local lastNight=isNight()
    while Alive do
        local wc=C("Webhook")
        if type(wc)=="table" and wc["Enable"]==true then
            local nowNight=isNight()
            if nowNight~=lastNight and wc["World Event"]==true then
                postWebhook("World Event",nowNight and "Night started" or "Day started",nil,false)
                lastNight=nowNight
            end
            local interval=(tonumber(wc["ProfileIntervalMin"]) or 30)*60
            if wc["ProfileReport"]==true and os.clock()-State.LastWebhook>=interval then
                local cash,currency=getCurrency()
                postWebhook("OneClick GAG2 Profile",
                    "Current automation report",
                    {
                        {name="Currency",value=tostring(math.floor(cash)).." "..currency,inline=true},
                        {name="Plants",value=tostring(totalPlantCount()),inline=true},
                        {name="Harvested",value=tostring(State.Harvested),inline=true},
                        {name="Planted",value=tostring(State.Planted),inline=true},
                        {name="Pets Tamed",value=tostring(State.PetsTamed),inline=true},
                    },false)
                State.LastWebhook=os.clock()
            end
        end
        task.wait(2)
    end
end)

--==============================================================
-- PERFORMANCE / ANTI-AFK / REJOIN / RAM
--==============================================================
if setfpscap then
    pcall(setfpscap, math.max(1,num(30,"General","FPS")))
end
if C("General","3D Rendering")==false then
    pcall(function() RunService:Set3dRenderingEnabled(false) end)
end

LP.Idled:Connect(function()
    if Alive and C("General","Anti AFK")~=false then
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:Button2Down(Vector2.new(),workspace.CurrentCamera.CFrame)
            task.wait(0.05)
            VirtualUser:Button2Up(Vector2.new(),workspace.CurrentCamera.CFrame)
        end)
    end
end)

task.spawn(function()
    while Alive do
        local limit=num(0,"General","RAM Kick MB")
        if limit>0 then
            local mb=collectgarbage("count")/1024
            pcall(function()
                local mem=StatsService:GetTotalMemoryUsageMb()
                if tonumber(mem) then mb=mem end
            end)
            if mb>=limit then
                LP:Kick("OneClick GAG2 RAM limit: "..math.floor(mb).."MB")
                break
            end
        end
        task.wait(5)
    end
end)

task.spawn(function()
    while Alive do
        if enabled("General","Auto Rejoin") then
            pcall(function()
                local prompt=CoreGui:FindFirstChild("RobloxPromptGui")
                local overlay=prompt and prompt:FindFirstChild("promptOverlay")
                if overlay then
                    for _,d in ipairs(overlay:GetChildren()) do
                        if norm(d.Name):find("errorprompt",1,true) or norm(d.Name):find("disconnect",1,true) then
                            TeleportService:Teleport(game.PlaceId,LP)
                            task.wait(8)
                        end
                    end
                end
            end)
        end
        task.wait(2)
    end
end)

--==============================================================
-- STATUS UI - small, readable, no fake success
--==============================================================
local GUI
if C("UI","Enable")~=false then
    local parent=LP:FindFirstChildOfClass("PlayerGui")
    pcall(function() if gethui then parent=gethui() end end)
    local old=parent and parent:FindFirstChild("OneClickGAG2Rebuild")
    if old then old:Destroy() end

    GUI=Instance.new("ScreenGui")
    GUI.Name="OneClickGAG2Rebuild"
    GUI.ResetOnSpawn=false
    GUI.IgnoreGuiInset=true
    GUI.Parent=parent

    local main=Instance.new("Frame")
    main.AnchorPoint=Vector2.new(.5,.5)
    main.Position=UDim2.fromScale(.5,.5)
    main.Size=UDim2.fromOffset(560,470)
    main.BackgroundColor3=Color3.fromRGB(16,17,22)
    main.BorderSizePixel=0
    main.Parent=GUI
    Instance.new("UICorner",main).CornerRadius=UDim.new(0,14)
    local st=Instance.new("UIStroke",main)
    st.Color=Color3.fromRGB(56,127,83); st.Thickness=2

    local header=Instance.new("Frame")
    header.Size=UDim2.new(1,0,0,42)
    header.BackgroundColor3=Color3.fromRGB(31,75,50)
    header.BorderSizePixel=0
    header.Parent=main
    Instance.new("UICorner",header).CornerRadius=UDim.new(0,14)
    local fix=Instance.new("Frame",header)
    fix.Position=UDim2.new(0,0,1,-14); fix.Size=UDim2.new(1,0,0,14)
    fix.BackgroundColor3=header.BackgroundColor3; fix.BorderSizePixel=0

    local title=Instance.new("TextLabel")
    title.BackgroundTransparency=1
    title.Position=UDim2.fromOffset(12,0)
    title.Size=UDim2.new(1,-24,1,0)
    title.Font=Enum.Font.GothamBold
    title.TextSize=17
    title.TextColor3=Color3.new(1,1,1)
    title.TextXAlignment=Enum.TextXAlignment.Left
    title.Text=tostring(C("UI","Title") or "OneClick GAG2 | REBUILD")
    title.Parent=header

    local body=Instance.new("TextLabel")
    body.BackgroundTransparency=1
    body.Position=UDim2.fromOffset(14,52)
    body.Size=UDim2.new(1,-28,1,-62)
    body.Font=Enum.Font.Code
    body.TextSize=16
    body.TextColor3=Color3.fromRGB(190,195,190)
    body.TextXAlignment=Enum.TextXAlignment.Left
    body.TextYAlignment=Enum.TextYAlignment.Top
    body.TextWrapped=false
    body.Parent=main

    local scale=Instance.new("UIScale",main)
    local function resize()
        local cam=workspace.CurrentCamera
        if cam then
            scale.Scale=math.clamp(math.min(cam.ViewportSize.X/620,cam.ViewportSize.Y/540),.58,1)
        end
    end
    resize()
    if workspace.CurrentCamera then workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(resize) end

    task.spawn(function()
        while Alive and GUI.Parent do
            local cash,currency=getCurrency()
            local caps={}
            for _,name in ipairs({"HARVEST","PLANT","SELL","BUY_SEED","BUY_GEAR","BUY_CRATE","TAME_PET","GET_PETS","EQUIP_PET","SELL_PET","BUY_PET_SLOT","MAILBOX"}) do
                caps[#caps+1]=name..":"..(State.Capabilities[name] and "OK" or "--")
            end
            body.Text=table.concat({
                "NETWORK   : "..(State.NetworkReady and "READY" or "FAILED"),
                "PLOT      : "..(getPlot() and "READY" or "SEARCHING"),
                "WORLD     : "..(isFallWorld() and "Fall Harvest" or "Garden Valley").." | "..(isNight() and "NIGHT" or "DAY"),
                "CURRENCY  : "..tostring(math.floor(cash)).." "..currency,
                "PLANTS    : "..tostring(totalPlantCount()).." / "..tostring(Config["Max Plant Fruit"] or "?"),
                "",
                "HARVESTED : "..State.Harvested,
                "PLANTED   : "..State.Planted,
                "SOLD      : "..State.Sold,
                "SEED BUY  : "..State.SeedsBought,
                "GEAR BUY  : "..State.GearsBought,
                "CRATE BUY : "..State.CratesBought,
                "PET TAME  : "..State.PetsTamed,
                "EVENT DROP: "..State.EventSeeds,
                "",
                "CAPABILITIES",
                table.concat(caps,"  "),
                "",
                "LAST      : "..State.LastAction,
                "ERROR     : "..(State.LastError~="" and State.LastError or "none"),
            },"\n")
            task.wait(.5)
        end
    end)
end

--==============================================================
-- STARTUP DIAGNOSTICS
--==============================================================
task.spawn(function()
    local timeout=os.clock()+30
    while Alive and not getPlot() and os.clock()<timeout do task.wait(.5) end
    if not getPlot() then
        errlog("Plot","Player plot not found after 30s")
    end
    if not State.NetworkReady then
        errlog("Core","Networking unavailable: farming cannot run")
    else
        local missing={}
        for _,n in ipairs({"HARVEST","PLANT","SELL","BUY_SEED","BUY_GEAR","TAME_PET"}) do
            if not State.Capabilities[n] then missing[#missing+1]=n end
        end
        if #missing>0 then
            warn("[OneClick GAG2] Missing current packet adapters: "..table.concat(missing,", "))
            warn("[OneClick GAG2] Enable Config.Debug['Dump Network Paths'] and send console output to map changed packet names.")
        end
    end
    log("Ready")
end)

LP.CharacterAdded:Connect(function()
    task.wait(1)
    MoveLock.owner=nil
    CachedPlot=nil
end)

Controller.Stop=function()
    Alive=false
    MoveLock.owner=nil
    pcall(function() RunService:Set3dRenderingEnabled(true) end)
    if GUI then pcall(function() GUI:Destroy() end) end
end

print("[OneClick GAG2 REBUILD] loaded")
