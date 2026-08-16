--[[
    ═══════════════════════════════════════════════════════════════
      WEB PANEL KOPRULU SURUM (BRIDGE EDITION)
      Orijinal v26.1 PRIME FIXED + web kontrol paneli entegrasyonu.
      EKLENENLER:
        + CONFIG.Bridge* ayarlari (panel adresi, session key)
        + Telemetri gonderimi: durum, bakiye, teslimat, FPS, log
        + Oyuncu bilgisi: userId + username + displayName
        + Oturum kimligi: SABIT (userId) — tekrar calistirmada kopya kart olusmaz
        + Panel komutlari: DURDUR / BASLAT / OLDUR / KICK
          (komutlar secilen OYUNCUYA hedefli gonderilir)
        + killedFlag: OLDUR komutu tum donguleri guvenle durdurur
        + Durdurulunca stuck/inactivity resetleri de pasif olur
        + Oyun ici "PANEL: OK/HATA" durum gostergesi
        + Ilk telemetri hemen gonderilir, hata olursa 10sn'de tekrar
      PANEL ADRESI: CONFIG.BridgeApiBase (asagida CONFIG icinde)
      NOT: "__RELAY_URL__" panelden indirirken otomatik doldurulur.
    ═══════════════════════════════════════════════════════════════
]]

--[[
    ╔═══════════════════════════════════════════════════════════════════╗
    ║       SAHARA DELIVERY FACTORY AUTOMATION  v26.1 PRIME FIXED           ║
    ║       v26.0 PRIME + 2 Bug Fixes (STABLE)                              ║
    ╚═══════════════════════════════════════════════════════════════════╝

    This is v26.0 PRIME (the version that worked well) with 2 bug fixes:
      ✅ FIX 1: Added AmazonConfirmWait to CONFIG (was nil, caused comparison error)
      ✅ FIX 2: Heartbeat spammer now only spams box type matching Attribute.Box

    7 STAGES (factory loop):
      1. Team check → ChangeJob("Sahara Delivery Worker")
      2. BoxSelection: fire conveyor prompt → spam 5 buttons until closed
      3. Tween to (1294,-79,-9891) @ 9000 studs/s → SpawnJobVehicle(ID="4548")
      4. Find nearest BoxPad → tween to it @ 9000 studs/s
      5. Fire BoxPad ProximityPrompt
      6. Fire vehicle rear prompt → match BoxDelivery button via BoxPad Attribute.Box
      7. Dual delivery: AmazonJob remote + physical Model spam (ONLY matching type)
      → Loop: when BoxPad count = 0, restart from Stage 2
]]

-- ============================================================
--  SERVICES
-- ============================================================
local TweenService      = game:GetService("TweenService")
local Players           = game:GetService("Players")
local UserInputService  = game:GetService("UserInputService")
local Workspace         = game:GetService("Workspace")
local Teams             = game:GetService("Teams")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")
local CoreGui           = game:GetService("CoreGui")
local ProximityPromptService = game:GetService("ProximityPromptService")

local player = Players.LocalPlayer

-- ============================================================
--  CONFIG
-- ============================================================
local CONFIG = {
    TeamName               = "Sahara Delivery Worker",
    VehicleID              = "4548",
    SpawnPosition          = Vector3.new(1294, -79, -9891),
    BoxSelectionPos        = Vector3.new(1307, -78, -9967),
    TWEEN_SPEED            = 9000,       -- studs/sec (as specified)
    PAD_DELIVERY_TIMEOUT   = 6,
    PAD_RETRY_ATTEMPTS     = 3,
    PAD_BLACKLIST_DURATION = 20,
    PAD_DEDUP_DURATION     = 8,
    MAX_REFILL_RETRIES     = 30,
    PAD_APPEAR_TIMEOUT     = 15,
    BoxTypes               = {"Large", "Long", "Medium", "Small", "SmallLong"},
    ClickSpamBursts        = 60,
    -- BoxSelection asiri dolma esigi: yuzde bundan buyukse prompt yeniden fire edilir
    BOX_OVERFILL_THRESHOLD = 100,
    BOX_OVERFILL_MAX_RESET = 8, -- bir Stage 2 icinde kac kez reset denenir
    -- Stage 2 basarili olduktan sonra pad'ler olusana kadar bekleme suresi (sn)
    -- Bu sure icinde tekrar Stage 2 calistirilmaz
    STAGE2_COOLDOWN         = 8,
    MoneyPollRate          = 0.025,

    -- ============================================================
    --  WEB KONTROL PANELI AYARLARI (BRIDGE)
    --  Panel adresi degisirse sadece BridgeApiBase'i guncelle.
    -- ============================================================
    BridgeEnabled          = true,   -- web paneline baglan (telemetri + komut)
    BridgeApiBase          = "https://raiwesyscripts.rf.gd",
    BridgeApiBaseFallback  = "https://agency-spare-walter-monitors.trycloudflare.com", -- yedek: rf.gd DNS kesintisinde devreye girer
    BridgeSessionKey       = "sahara-delivery",
    BridgeTelemetryRate    = 5,      -- telemetri gonderim araligi (sn) — INFINITYFREE KOTASI
    BridgeCommandRate      = 5,      -- panelden komut kontrol araligi (sn) — INFINITYFREE KOTASI
    VehicleSpawnRetries    = 5,
    VehicleLoadTimeout     = 8,
    InactivityResetTime    = 60,
    HistoryMaxEntries      = 8,
    -- Delivery spam
    AmazonSpamCount        = 5,
    AmazonConfirmWait      = 3,    -- FIX 1: was missing, caused nil comparison error
    ModelSpamDuration      = 3,
    ModelSpamRate          = 0,

    -- ============================================================
    --  OTONOM SISTEM AYARLARI
    -- ============================================================
    -- Ragdoll koruma (Heartbeat ile periyodik kontrol)
    RAGDOLL_CHECK_INTERVAL  = 0.3,   -- 0.3sn'de bir ragdoll kontrolu
    RAGDOLL_HEAL_TIMEOUT    = 1.5,   -- 1.5sn ragdoll surerse force reset

    -- Stuck detection (karakter takildi mi?)
    STUCK_CHECK_INTERVAL    = 1.0,   -- 1sn'de bir pozisyon kontrolu
    STUCK_DISTANCE_THRESHOLD = 3,    -- 3 studs'tan az hareket -> stuck
    STUCK_TIME_THRESHOLD    = 8,     -- 8sn stuck -> force reset
    STUCK_STATE_TIMEOUT     = 25,    -- 25sn ayni state -> force reset

    -- BoxSelection otonom
    BOXSEL_PROMPT_FIRE_INTERVAL = 0.4, -- prompt fire araligi
    BOXSEL_FORCE_RESET_RETRIES = 3,  -- kac kez force reset denenir
    BOXSEL_PROGRESS_TIMEOUT   = 20,  -- 20sn icinde percentage degismezse reset
}

local VALID_BOX_NAMES = {
    Large = true, Long = true, Medium = true, Small = true, SmallLong = true,
}

-- ============================================================
--  STATE - Otonom sistem icin genisletilmis
-- ============================================================
local agentRunning         = true
local positionSpamEnabled  = true
local currentState         = "Sistem Hazirlaniyor"
local currentStateColor    = Color3.fromRGB(255, 200, 100)
local lastStateTick        = tick()
local hiddenGuis           = {}
local blacklistedPads      = {}
local recentlyDeliveredPads = {}

local totalWorkTime        = 0
local initialMoney         = nil
local lastKnownMoney       = 0
local totalDeliveries      = 0
local errorRecoveryCount   = 0
local skippedPadsCount     = 0
local lastLogMessage       = "Sahara Auto Delivery v26.1 Baslatildi."
local remainingBoxesCount  = 0
local totalBoxesInRoute    = 0

-- Otonom sistem state'leri
local lastRagdollCheck     = 0       -- Son ragdoll kontrolu zamani
local ragdollStartTime     = 0       -- Ragdoll baslangic zamani (0 = ragdoll yok)
local lastStuckCheck       = 0       -- Son stuck kontrolu zamani
local lastStuckPosition    = nil     -- Son pozisyon
local stuckStartTime       = 0       -- Stuck baslangic zamani
local stateStartTime       = tick()  -- Su anki state baslangic zamani
local boxSelLastPercentage = nil     -- BoxSelection son percentage
local boxSelLastProgressTime = 0     -- BoxSelection son ilerleme zamani
local boxSelForceResetCount = 0      -- BoxSelection force reset sayaci
local currentPadIndex      = 0
local currentCycleCount    = 0
-- BoxSelection tekrar-tekrar calisma bug fix:
local lastStage2SuccessTime = 0    -- Son basarili Stage 2 zamani (tick)
local boxesDeliveredThisCycle = 0  -- Mevcut rotada kac kutu teslim edildi

local activeTargetPad      = nil
local killedFlag           = false -- WEB PANEL: OLDUR komutu ile kapatildi mi?
local lastDeliveryTime     = 0
local bestDeliveryTime     = math.huge
local avgDeliveryTime      = 0
local deliveryTimeSum      = 0
local singleShotSuccesses  = 0

local currentVehicle       = nil
local deliveryActive       = false

local historyLog           = {}
local uiRefs               = {}

-- ============================================================
--  HELPERS
-- ============================================================
local function formatNumber(value)
    local v = tostring(math.floor(math.abs(value)))
    local formatted = v:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    if value < 0 then return "-" .. formatted end
    return formatted
end

local function addHistoryEntry(msg, color)
    local entry = { time = os.date("%H:%M:%S"), msg = msg, color = color or Color3.fromRGB(200, 200, 200) }
    table.insert(historyLog, 1, entry)
    if #historyLog > CONFIG.HistoryMaxEntries then table.remove(historyLog, #historyLog) end
    if uiRefs.historyContainer then
        for _, child in ipairs(uiRefs.historyContainer:GetChildren()) do
            if child:IsA("Frame") then child:Destroy() end
        end
        for i, e in ipairs(historyLog) do
            local row = Instance.new("Frame")
            row.Size = UDim2.new(1, 0, 0, 18)
            row.BackgroundTransparency = 1
            row.Parent = uiRefs.historyContainer

            local timeLbl = Instance.new("TextLabel")
            timeLbl.Size = UDim2.new(0, 55, 1, 0)
            timeLbl.BackgroundTransparency = 1
            timeLbl.Text = e.time
            timeLbl.TextColor3 = Color3.fromRGB(120, 130, 150)
            timeLbl.TextSize = 10
            timeLbl.Font = Enum.Font.Gotham
            timeLbl.TextXAlignment = Enum.TextXAlignment.Left
            timeLbl.Parent = row

            local msgLbl = Instance.new("TextLabel")
            msgLbl.Size = UDim2.new(1, -60, 1, 0)
            msgLbl.Position = UDim2.new(0, 60, 0, 0)
            msgLbl.BackgroundTransparency = 1
            msgLbl.Text = e.msg
            msgLbl.TextColor3 = e.color
            msgLbl.TextSize = 10
            msgLbl.Font = Enum.Font.Gotham
            msgLbl.TextXAlignment = Enum.TextXAlignment.Left
            msgLbl.TextTruncate = Enum.TextTruncate.AtEnd
            msgLbl.Parent = row
        end
    end
end

local function logEvent(msg)
    lastLogMessage = msg
    if uiRefs.logLabel then
        uiRefs.logLabel.Text = msg
        if msg:find("BASARILI") or msg:find("onaylandi") then
            uiRefs.logLabel.TextColor3 = Color3.fromRGB(80, 255, 120)
            addHistoryEntry(msg, Color3.fromRGB(80, 255, 120))
            if uiRefs.flashFrame then
                pcall(function()
                    uiRefs.flashFrame.BackgroundTransparency = 1
                    local tw = TweenService:Create(uiRefs.flashFrame, TweenInfo.new(0.4), { BackgroundTransparency = 0.85 })
                    tw:Play()
                    local tw2 = TweenService:Create(uiRefs.flashFrame, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { BackgroundTransparency = 1 })
                    task.delay(0.4, function() tw2:Play() end)
                end)
            end
        elseif msg:find("Hata") or msg:find("ATLANDI") or msg:find("basarisiz") or msg:find("timeout") then
            uiRefs.logLabel.TextColor3 = Color3.fromRGB(255, 100, 100)
            addHistoryEntry(msg, Color3.fromRGB(255, 100, 100))
        else
            uiRefs.logLabel.TextColor3 = Color3.fromRGB(255, 220, 100)
            addHistoryEntry(msg, Color3.fromRGB(255, 220, 100))
        end
    end
end

local function setAgentState(stateName, color)
    -- State degisince sayac sifirla (stuck detection icin)
    if currentState ~= stateName then
        stateStartTime = tick()
    end
    currentState = stateName
    lastStateTick = tick()
    if uiRefs.stateLabel then uiRefs.stateLabel.Text = stateName end
    if uiRefs.statusDot then
        local c = color or Color3.fromRGB(80, 220, 255)
        currentStateColor = c
        pcall(function()
            local tween = TweenService:Create(uiRefs.statusDot, TweenInfo.new(0.3), { BackgroundColor3 = c })
            tween:Play()
        end)
        if uiRefs.statusGlow then
            pcall(function()
                local tween2 = TweenService:Create(uiRefs.statusGlow, TweenInfo.new(0.3), { ImageColor3 = c })
                tween2:Play()
            end)
        end
    end
end

local function isCharacterValid()
    local char = player.Character
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if not (hum and hrp and hum.Health > 0) then return false end
    -- Ek kontrol: kritik parcalar hala mevcut mu? (kopma tespiti)
    -- HRP + Torso + en az bir bacak olmali; yoksa karakter bozulmus demektir
    local hasTorso = char:FindFirstChild("Torso")
        or char:FindFirstChild("UpperTorso")
        or char:FindFirstChild("LowerTorso")
    if not hasTorso then return false end
    return true
end

-- Karakterin ekstremiteleri (kollar/bacaklar) hala HRP'ye bagli mi kontrol et.
-- Motor6D kopmasi tespiti: HRP, Torso, ve en az bir bacak birbirine bagli olmali.
local function isCharacterIntact()
    local char = player.Character
    if not char then return false end
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end

    -- R6 karakter: Torso + Head + Left Arm/Right Arm + Left Leg/Right Leg
    -- R15 karakter: UpperTorso + LowerTorso + Head + UpperLegs ...
    -- En basit test: HRP'ye bagli Motor6D sayisi yeterli mi?
    local motorCount = 0
    for _, child in ipairs(char:GetDescendants()) do
        if child:IsA("Motor6D") and child.Part0 == hrp then
            motorCount = motorCount + 1
        end
    end
    -- R6: HRP'den Torso'ya 1 Motor6D (ama Torso'dan da digerlerine gidiyor)
    -- HRP'ye dogrudan bagli motor sayisi 1+ olmali (en az Torso/UpperTorso)
    return motorCount >= 1
end

local function getHRP()
    if not isCharacterValid() then return nil end
    return player.Character:FindFirstChild("HumanoidRootPart")
end

local function firePrompt(prompt)
    if not prompt then return false end
    if not prompt:IsA("ProximityPrompt") then return false end

    -- ONEMLI: Prompt ozelliklerini (Enabled/HoldDuration/MaxActivationDistance) DEGISTIRMIYORUZ.
    -- Server-side anti-cheat bu degisiklikleri tespit edip fire'u reddedebilir.
    -- Sadece fire etmeye odaklaniyoruz.

    -- Yontem 1: fireproximityprompt (executor function - en güvenilir)
    if fireproximityprompt then
        local ok = pcall(function()
            fireproximityprompt(prompt)
        end)
        if ok then return true end
    end

    -- Yontem 2: InputHoldBegin + InputHoldEnd (yerel API)
    local ok2 = pcall(function()
        prompt:InputHoldBegin()
        task.wait(0.05)
        prompt:InputHoldEnd()
    end)
    if ok2 then return true end

    -- Yontem 3: Triggered event'ini direkt fire et (getconnections ile)
    if getconnections then
        pcall(function()
            for _, conn in ipairs(getconnections(prompt.Triggered)) do
                conn:Fire()
            end
            for _, conn in ipairs(getconnections(prompt.TriggerEnded)) do
                conn:Fire()
            end
        end)
        return true
    end

    -- Yontem 4: promptproximityprompt alternatifi (bazı executorlar)
    pcall(function()
        if ProximityPromptService then
            ProximityPromptService:Fire(prompt)
        end
    end)

    return false
end

-- Bir prompt'u birden fazla kez (burst halinde) fire et.
-- Bazi promptlar ilk denemede yakalanmiyor; multiple tries cozuyor.
local function firePromptBurst(prompt, count)
    if not prompt then return false end
    count = count or 3
    local lastOk = false
    for i = 1, count do
        lastOk = firePrompt(prompt)
        task.wait(0.05)
    end
    return lastOk
end

local function clickGuiButton(button)
    if not button then return end
    pcall(function()
        if firesignal then
            firesignal(button.MouseButton1Click)
            firesignal(button.Activated)
        elseif getconnections then
            for _, conn in ipairs(getconnections(button.MouseButton1Click)) do conn:Fire() end
            for _, conn in ipairs(getconnections(button.Activated)) do conn:Fire() end
        end
    end)
end

local function stopVelocities(part)
    if part and part.Parent then
        pcall(function()
            part.AssemblyLinearVelocity = Vector3.zero
            part.AssemblyAngularVelocity = Vector3.zero
        end)
    end
end

-- Tum karakterin velocity'sini sifirla (kaymayi onlemek icin)
local function stopCharacterVelocities(char)
    if not char then return end
    pcall(function()
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") then
                part.AssemblyLinearVelocity = Vector3.zero
                part.AssemblyAngularVelocity = Vector3.zero
            end
        end
    end)
end

local function anchorVehicle(vehicle, anchored)
    if not vehicle or not vehicle.Parent then return end
    pcall(function()
        for _, part in ipairs(vehicle:GetDescendants()) do
            if part:IsA("BasePart") then part.Anchored = anchored end
        end
    end)
end

local function setNoclip(model, enabled)
    if not model then return end
    pcall(function()
        for _, part in ipairs(model:GetDescendants()) do
            if part:IsA("BasePart") then
                -- HumanoidRootPart'in CanCollide degeri dokunulmaz:
                -- Roblox'ta HRP normalde CanCollide=false olmalidir.
                if part.Name == "HumanoidRootPart" then
                    part.CanCollide = false
                else
                    part.CanCollide = not enabled
                end
            end
        end
    end)
end

local function exitVehicle()
    if isCharacterValid() then
        local hum = player.Character:FindFirstChildOfClass("Humanoid")
        if hum and hum.SeatPart then
            hum.Sit = false
            task.wait(0.15)
        end
    end
end

local function forceResetCharacter()
    errorRecoveryCount = errorRecoveryCount + 1
    logEvent("Tikanma! Karakter yenileniyor...")
    setAgentState("Resetleniyor", Color3.fromRGB(255, 80, 80))
    currentVehicle = nil
    activeTargetPad = nil
    deliveryActive = false

    if isCharacterValid() then
        pcall(function()
            player.Character:BreakJoints()
            local hum = player.Character:FindFirstChildOfClass("Humanoid")
            if hum then hum.Health = 0 end
        end)
    end

    task.wait(1.5)
    if not player.Character or not player.Character:FindFirstChild("HumanoidRootPart") then
        player.CharacterAdded:Wait()
        player.Character:WaitForChild("HumanoidRootPart", 10)
    end
    task.wait(1)
    lastStateTick = tick()
    -- Ragdoll/stuck state'leri sifirla
    ragdollStartTime = 0
    stuckStartTime = 0
    lastStuckPosition = nil
    logEvent("Karakter respawn oldu.")
end

-- ============================================================
--  RAGDOLL HANDLING
--  Oyundaki ragdoll sistemini devre disi birakma fonksiyonlari.
--  Hizli tween sirasinda karakter ragdoll'e girebilir;
--  bu yuzden her onemli aksiyondan once ragdoll'i temizliyoruz.
-- ============================================================

-- Karakterin ragdoll olup olmadigini kontrol et.
-- PlatformStand=true, FallingDown/Dying state, ya da
-- BallSocketConstraint varligi ragdoll belirtisidir.
-- ONCELI: "Seated" state'i ragdoll DEGILDIR - aracta oturmak normaldir.
local function isRagdolled()
    local char = player.Character
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return false end
    -- PlatformStand = true -> karakter fiziksel olarak yigit, kontrol edilemiyor
    if hum.PlatformStand then return true end
    -- State kontrolu (Seated HARIC - aracta oturmak normal)
    local state = hum:GetState()
    if state == Enum.HumanoidStateType.FallingDown
        or state == Enum.HumanoidStateType.PlatformStanding then
        return true
    end
    -- BallSocketConstraint tespiti: ragdoll sistemleri bunu kullanir
    for _, desc in ipairs(char:GetDescendants()) do
        if desc:IsA("BallSocketConstraint") and desc.Enabled then
            -- Arac koltugu (VehicleSeat) icindeki BallSocket'leri sayma
            local parent = desc.Parent
            local isFromVehicle = false
            while parent do
                if parent:IsA("VehicleSeat") then isFromVehicle = true break end
                parent = parent.Parent
            end
            if not isFromVehicle then
                return true
            end
        end
    end
    return false
end

-- Ragdoll'i zorla kapat. Karakteri dik pozisyona getir.
-- Ragdoll BallSocket'larini disable eder, Humanoid'i GettingUp state'ine zorlar,
-- kisa sure karakteri anchor ederek fizigi stabilize eder.
local function disableRagdoll()
    local char = player.Character
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if not (hum and hrp) then return false end

    local didSomething = false

    pcall(function()
        -- 1) Humanoid PlatformStand'i kapat
        if hum.PlatformStand then
            hum.PlatformStand = false
            didSomething = true
        end
        -- 2) AutoRotate'u ac (ragdoll sirasinda kapanir)
        hum.AutoRotate = true
        -- 3) GettingUp state'ine zorla (FallingDown'dan cikarir)
        hum:ChangeState(Enum.HumanoidStateType.GettingUp)
        -- 4) HipHeight'i garanti et (bazen ragdoll sirasinda sifirlanir)
        if hum.HipHeight < 1 then hum.HipHeight = 2 end
        -- 5) WalkSpeed/JumpPower garanti
        if hum.WalkSpeed == 0 then hum.WalkSpeed = 16 end
        if hum.JumpPower == 0 then hum.JumpPower = 50 end
    end)

    pcall(function()
        -- 6) Tum BallSocketConstraint'leri disable et (ragdoll fizik kopar)
        for _, desc in ipairs(char:GetDescendants()) do
            if desc:IsA("BallSocketConstraint") then
                -- Arac koltugundakiler haric
                local parent = desc.Parent
                local isFromVehicle = false
                while parent do
                    if parent:IsA("VehicleSeat") then isFromVehicle = true break end
                    parent = parent.Parent
                end
                if not isFromVehicle then
                    desc.Enabled = false
                    didSomething = true
                end
            end
            -- Ragdoll sistemi HRP'yi degistirmemizi engelleyen Attribute'leri de temizle
            if desc:IsA("BoolValue") and (desc.Name == "Ragdoll" or desc.Name == "IsRagdolled") then
                desc.Value = false
            end
            -- Ragdoll Attribute'leri (oyun bazilari attribute kullanir)
            if desc == char then
                pcall(function()
                    char:SetAttribute("Ragdoll", false)
                    char:SetAttribute("IsRagdolled", false)
                end)
            end
        end
    end)

    -- 7) Karakteri kisa sure anchor edip stabilize et, sonra birak
    pcall(function()
        local anchoredParts = {}
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") and not part.Anchored then
                part.Anchored = true
                table.insert(anchoredParts, part)
            end
        end
        -- HRP'yi dik pozisyonda sifirla (CFrame.lookVector ile yukari baksin)
        local pos = hrp.Position
        char:PivotTo(CFrame.new(pos.X, pos.Y + 0.5, pos.Z))
        task.wait(0.08)
        -- Anchor'lari geri ac
        for _, part in ipairs(anchoredParts) do
            part.Anchored = false
        end
        -- Velocity'leri sifirla
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") then
                part.AssemblyLinearVelocity = Vector3.zero
                part.AssemblyAngularVelocity = Vector3.zero
            end
        end
        -- Son bir GettingUp zorlamasi
        hum:ChangeState(Enum.HumanoidStateType.GettingUp)
    end)

    if didSomething then
        logEvent("Ragdoll temizlendi (PlatformStand/Constraints/State)")
    end
    return didSomething
end

-- Ragdoll varsa temizle, yoksa bir sey yapma.
-- tween/prompt/spawn oncesi cagrilmali.
local function ensureNotRagdolled()
    if isRagdolled() then
        disableRagdoll()
        task.wait(0.15) -- fizigin oturmasi icin kisa bekleme
        return true
    end
    return false
end

-- ============================================================
--  RAGDOLL WATCHDOG (Heartbeat)
--  Periyodik olarak ragdoll kontrolu yapar. Ragdoll uzun sure
--  surerse force reset uygular.
-- ============================================================
task.spawn(function()
    while true do
        task.wait(CONFIG.RAGDOLL_CHECK_INTERVAL)
        if killedFlag then return end
        if not agentRunning then continue end

        local char = player.Character
        if not char or not char.Parent then continue end

        if isRagdolled() then
            -- Ragdoll baslangicini kaydet
            if ragdollStartTime == 0 then
                ragdollStartTime = tick()
                logEvent("Ragdoll tespit edildi (watchdog), bekleniyor...")
            end

            -- Hizli iyilestirme dene
            disableRagdoll()

            -- Uzun sure ragdoll kaldiysa force reset
            if tick() - ragdollStartTime > CONFIG.RAGDOLL_HEAL_TIMEOUT then
                -- Teslimat aktifse dokunma (arac etkilesimi olabilir)
                if not deliveryActive then
                    logEvent("Ragdoll " .. CONFIG.RAGDOLL_HEAL_TIMEOUT ..
                             "sn'dir cozulmedi, force reset uygulaniyor")
                    forceResetCharacter()
                    ragdollStartTime = 0
                end
            end
        else
            -- Ragdoll temizlendi
            if ragdollStartTime ~= 0 then
                logEvent("Ragdoll temizlendi (watchdog onay)")
                ragdollStartTime = 0
            end
        end
    end
end)

-- ============================================================
--  HUMANOID STATE WATCHER
--  Humanoid state degistigininde ragdoll kontrolu yapar.
--  FallingDown/PlatformStanding -> aninda GettingUp zorla.
-- ============================================================
task.spawn(function()
    while true do
        task.wait(0.5)
        if killedFlag then return end
        local char = player.Character
        if char and char.Parent then
            local hum = char:FindFirstChildOfClass("Humanoid")
            if hum then
                local conn
                pcall(function()
                    conn = hum.StateChanged:Connect(function(old, new)
                        if new == Enum.HumanoidStateType.FallingDown
                            or new == Enum.HumanoidStateType.PlatformStanding then
                            -- Aninda GettingUp zorla
                            pcall(function()
                                hum.PlatformStand = false
                                hum:ChangeState(Enum.HumanoidStateType.GettingUp)
                            end)
                        end
                    end)
                end)
                -- Karakter olene kadar bekle, sonra connection'i temizle
                if conn then
                    local diedConn
                    pcall(function()
                        diedConn = hum.Died:Connect(function()
                            conn:Disconnect()
                            diedConn:Disconnect()
                        end)
                    end)
                    -- Karakter degismek uzere beklet
                    while char and char.Parent and hum and hum.Parent do
                        task.wait(0.5)
                    end
                    pcall(function() conn:Disconnect() end)
                    pcall(function() if diedConn then diedConn:Disconnect() end end)
                end
            end
        end
    end
end)

-- ============================================================
--  TWEEN TELEPORT (9000 studs/s) - v26.0 PRIME style
--  FIX: Tum karakteri PivotTo ile birlikte hareket ettirir,
--  sadece HRP'yi tween'leyip Motor6D joint'lerinin kopmasini
--  ve karakterin "sadece torso'ya donusup kaymasini" onler.
-- ============================================================
local function tweenCharacterTo(targetPos, speed)
    -- Once karakter butunlugu kontrol et; kopuksa reset
    if not isCharacterIntact() then
        logEvent("Tween Iptal: Karakter kopuk! Resetleniyor...")
        forceResetCharacter()
        -- Reset sonrasi HRP yeniden gelmeli
        local hrp = getHRP()
        if not hrp then return false end
    end

    -- Ragdoll kontrolu: tween oncesi temizle
    ensureNotRagdolled()

    local hrp = getHRP()
    if not hrp then return false end
    local char = player.Character
    if not char then return false end

    local startPos = hrp.Position
    local distance = (targetPos - startPos).Magnitude
    if distance < 4 then
        pcall(function() char:PivotTo(CFrame.new(targetPos)) end)
        stopCharacterVelocities(char)
        return true
    end
    local duration = math.clamp(distance / speed, 0.05, 15)

    -- Noclip: CanCollide=false (HRP her zaman false kalir)
    setNoclip(char, true)

    -- CFrameValue uzerinden tween + PivotTo: BUTUN karakter birim olarak hareket eder
    local cframeVal = Instance.new("CFrameValue")
    cframeVal.Value = char:GetPivot()
    local conn = cframeVal.Changed:Connect(function(newCF)
        if char and char.Parent then
            pcall(function() char:PivotTo(newCF) end)
        end
    end)

    local info = TweenInfo.new(duration, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut)
    local tween = TweenService:Create(cframeVal, info, { Value = CFrame.new(targetPos) })
    tween:Play()

    local deadline = tick() + duration + 0.5
    while tick() < deadline and tween.PlaybackState == Enum.PlaybackState.Playing do
        if hrp and hrp.Parent and (hrp.Position - targetPos).Magnitude < 6 then break end
        task.wait(0.03)
    end
    tween:Cancel()

    -- Son pozisyonu kesin olarak uygula
    pcall(function() char:PivotTo(CFrame.new(targetPos)) end)
    -- Tum parcalarin velocity'sini sifirla (kayma onle)
    stopCharacterVelocities(char)
    -- Noclip'i kapat
    setNoclip(char, false)

    conn:Disconnect()
    cframeVal:Destroy()

    -- Tween sonrasi ragdoll kontrolu (hizli hareket ragdoll tetikleyebilir)
    if isRagdolled() then
        logEvent("Tween sonrasi ragdoll tespit edildi, temizleniyor...")
        disableRagdoll()
        task.wait(0.1)
    end

    -- Tween sonrasi butunluk kontrolu; kopma olduysa reset
    if not isCharacterIntact() then
        logEvent("Tween sonrasi karakter kopuk! Resetleniyor...")
        forceResetCharacter()
        return false
    end

    return true
end

local function tweenVehicleTo(vehicle, targetPos, speed)
    if not vehicle then return false end

    local rootPart = vehicle.PrimaryPart or vehicle:FindFirstChildWhichIsA("BasePart")
    if not rootPart then
        -- Use Pivot
        local startPivot = vehicle:GetPivot()
        local startPos = startPivot.Position
        local distance = (targetPos - startPos).Magnitude
        if distance < 4 then
            vehicle:PivotTo(CFrame.new(targetPos))
            return true
        end
        local duration = math.clamp(distance / speed, 0.05, 15)
        local cframeVal = Instance.new("CFrameValue")
        cframeVal.Value = startPivot
        local conn = cframeVal.Changed:Connect(function(newCF)
            if vehicle and vehicle.Parent then vehicle:PivotTo(newCF) end
        end)
        setNoclip(vehicle, true)
        local tween = TweenService:Create(cframeVal, TweenInfo.new(duration, Enum.EasingStyle.Linear), { Value = CFrame.new(targetPos) })
        tween:Play()
        local deadline = tick() + duration + 0.5
        while tick() < deadline and tween.PlaybackState == Enum.PlaybackState.Playing do
            task.wait(0.03)
        end
        tween:Cancel()
        vehicle:PivotTo(CFrame.new(targetPos))
        conn:Disconnect()
        cframeVal:Destroy()
        setNoclip(vehicle, false)
        return true
    end

    local startPos = rootPart.Position
    local distance = (targetPos - startPos).Magnitude
    if distance < 4 then
        rootPart.CFrame = CFrame.new(targetPos)
        return true
    end
    local duration = math.clamp(distance / speed, 0.05, 15)
    setNoclip(vehicle, true)
    anchorVehicle(vehicle, false)
    local tween = TweenService:Create(rootPart, TweenInfo.new(duration, Enum.EasingStyle.Linear), { CFrame = CFrame.new(targetPos) })
    tween:Play()
    local deadline = tick() + duration + 0.5
    while tick() < deadline and tween.PlaybackState == Enum.PlaybackState.Playing do
        task.wait(0.03)
    end
    tween:Cancel()
    rootPart.CFrame = CFrame.new(targetPos)
    setNoclip(vehicle, false)
    return true
end

-- ============================================================
--  SECUREPART PLATFORM
-- ============================================================
local function getOrCreateSecurePart(padPosition)
    local securePart = Workspace:FindFirstChild("SecurePart")
    if not securePart then
        securePart = Instance.new("Part")
        securePart.Name = "SecurePart"
        securePart.Size = Vector3.new(100, 1, 100)
        securePart.Anchored = true
        securePart.CanCollide = true
        securePart.Material = Enum.Material.SmoothPlastic
        securePart.Transparency = 0.85
        securePart.Color = Color3.fromRGB(0, 255, 120)
        securePart.Parent = Workspace
    end
    local targetPos = padPosition
        and Vector3.new(padPosition.X, CONFIG.BoxSelectionPos.Y, padPosition.Z)
        or CONFIG.BoxSelectionPos
    securePart.CFrame = CFrame.new(targetPos)
    return securePart
end

-- Remove any existing SecurePart from the Workspace.
-- Used before BoxSelection and Vehicle Spawn to prevent the
-- platform from interfering with conveyor prompts / vehicle spawning.
local function removeSecurePart()
    local existing = Workspace:FindFirstChild("SecurePart")
    if existing then
        pcall(function() existing:Destroy() end)
    end
end

-- ============================================================
--  BLACKLIST + DEDUP
-- ============================================================
local function isPadBlacklisted(pad)
    if not pad then return true end
    local expireTime = blacklistedPads[pad]
    if expireTime then
        if tick() < expireTime then return true end
        blacklistedPads[pad] = nil
    end
    return false
end

local function blacklistPad(pad, reason)
    if not pad then return end
    blacklistedPads[pad] = tick() + CONFIG.PAD_BLACKLIST_DURATION
    skippedPadsCount = skippedPadsCount + 1
    logEvent("Pad atlandi: " .. tostring(reason))
end

local function isPadRecentlyDelivered(pad)
    if not pad then return false end
    local t = recentlyDeliveredPads[pad]
    if t then
        if tick() < t then return true end
        recentlyDeliveredPads[pad] = nil
    end
    return false
end

local function markPadDelivered(pad)
    if not pad then return end
    recentlyDeliveredPads[pad] = tick() + CONFIG.PAD_DEDUP_DURATION
end

-- ============================================================
--  MONEY (4-method fallback)
-- ============================================================
local function getAbsoluteMoney()
    local leaderstats = player:FindFirstChild("leaderstats")
    if leaderstats then
        local moneyObj = leaderstats:FindFirstChild("Money") or leaderstats:FindFirstChild("Cash")
        if moneyObj and (moneyObj:IsA("IntValue") or moneyObj:IsA("NumberValue")) then
            local v = moneyObj.Value
            lastKnownMoney = v
            return v, "$" .. formatNumber(v)
        end
        for _, child in ipairs(leaderstats:GetChildren()) do
            if (child:IsA("IntValue") or child:IsA("NumberValue")) and (child.Name:lower():find("money") or child.Name:lower():find("cash")) then
                local v = child.Value
                lastKnownMoney = v
                return v, "$" .. formatNumber(v)
            end
        end
    end
    local pGui = player:FindFirstChild("PlayerGui")
    if pGui then
        local targetLabel = pGui:FindFirstChild("UI")
            and pGui.UI:FindFirstChild("Uni")
            and pGui.UI.Uni:FindFirstChild("Hud")
            and pGui.UI.Uni.Hud:FindFirstChild("Money")
            and pGui.UI.Uni.Hud.Money:FindFirstChild("Label")
        if targetLabel and targetLabel:IsA("TextLabel") then
            local cleanNum = targetLabel.Text:gsub("[^%d%.]", "")
            local v = tonumber(cleanNum) or 0
            if v > 0 then lastKnownMoney = v end
            return v, targetLabel.Text
        end
    end
    return lastKnownMoney, "$" .. formatNumber(lastKnownMoney)
end

-- ============================================================
--  PAD VALIDITY + SCAN
-- ============================================================
local function isPadValidStrict(pad)
    if not pad or not pad.Parent or not pad:IsDescendantOf(Workspace) then return false end
    if pad.Transparency >= 0.99 then return false end
    local bgui = pad:FindFirstChildOfClass("BillboardGui") or pad:FindFirstChildWhichIsA("BillboardGui", true)
    if not bgui or not bgui.Enabled then return false end
    local img = bgui:FindFirstChildOfClass("ImageLabel") or bgui:FindFirstChildWhichIsA("ImageLabel", true)
    return img and img.Visible and img.Image ~= "" and img.ImageTransparency < 0.99
end

local function isPadValidLenient(pad)
    if not pad or not pad.Parent or not pad:IsDescendantOf(Workspace) then return false end
    if pad.Transparency >= 0.99 then return false end
    return true
end

local function getActiveBoxPads()
    local pads = {}
    -- Level 1: Strict
    for _, child in ipairs(Workspace:GetDescendants()) do
        if child.Name == "BoxPad" and child:IsA("BasePart") and isPadValidStrict(child)
           and not isPadBlacklisted(child) and not isPadRecentlyDelivered(child) then
            table.insert(pads, child)
        end
    end
    if #pads > 0 then return pads end
    -- Level 2: Lenient
    for _, child in ipairs(Workspace:GetDescendants()) do
        if child.Name == "BoxPad" and child:IsA("BasePart") and isPadValidLenient(child)
           and not isPadBlacklisted(child) and not isPadRecentlyDelivered(child) then
            table.insert(pads, child)
        end
    end
    if #pads > 0 then return pads end
    -- Level 3: Any
    for _, child in ipairs(Workspace:GetDescendants()) do
        if child.Name == "BoxPad" and child:IsA("BasePart")
           and not isPadBlacklisted(child) and not isPadRecentlyDelivered(child) then
            table.insert(pads, child)
        end
    end
    return pads
end

local function getClosestBoxPad(fromPosition)
    local origin = fromPosition or (getHRP() and getHRP().Position)
    if not origin then return nil end
    local closestPad = nil
    local shortestDist = math.huge
    for _, pad in ipairs(getActiveBoxPads()) do
        local dist = (pad.Position - origin).Magnitude
        if dist < shortestDist then
            shortestDist = dist
            closestPad = pad
        end
    end
    return closestPad, shortestDist
end

local function waitForPadsToAppear(timeout)
    timeout = timeout or CONFIG.PAD_APPEAR_TIMEOUT
    local start = tick()
    while tick() - start < timeout do
        local pads = getActiveBoxPads()
        if #pads > 0 then return pads end
        task.wait(0.2)
    end
    return {}
end

local function hideOtherGuis()
    local pGui = player:FindFirstChildOfClass("PlayerGui")
    if not pGui then return end
    for _, gui in ipairs(pGui:GetChildren()) do
        if gui:IsA("ScreenGui")
           and gui.Name ~= "SaharaAutoDeliveryUI"
           and gui.Name ~= "FpsCounterGui"
           and gui.Name ~= "BoostOverlayGui"
           and gui.Name ~= "DeliveryFlashGui" then
            if gui.Enabled then hiddenGuis[gui] = true; gui.Enabled = false end
        end
    end
end

local function restoreOtherGuis()
    for gui, _ in pairs(hiddenGuis) do
        if gui and gui.Parent then gui.Enabled = true end
    end
    hiddenGuis = {}
end

-- ============================================================
--  UI BUILD (Clean Design)
-- ============================================================
local playerGui = player:WaitForChild("PlayerGui", 10)
if not playerGui then return end

for _, name in ipairs({"SaharaAutoDeliveryUI", "FpsCounterGui", "BoostOverlayGui", "DeliveryFlashGui"}) do
    local old = playerGui:FindFirstChild(name)
    if old then old:Destroy() end
    old = CoreGui:FindFirstChild(name)
    if old then old:Destroy() end
end

-- Helper for creating UI elements
local function make(className, props, parent)
    local obj = Instance.new(className)
    for k, v in pairs(props) do obj[k] = v end
    if parent then obj.Parent = parent end
    return obj
end

local function corner(radius, parent)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius)
    c.Parent = parent
    return c
end

local function stroke(color, thickness, transparency, parent)
    local s = Instance.new("UIStroke")
    s.Color = color
    s.Thickness = thickness or 1
    s.Transparency = transparency or 0
    s.Parent = parent
    return s
end

local function gradient(colorStops, rotation, parent)
    local g = Instance.new("UIGradient")
    g.Color = ColorSequence.new(colorStops)
    g.Rotation = rotation or 90
    g.Parent = parent
    return g
end

-- FPS CHIP
local fpsGui = make("ScreenGui", {Name="FpsCounterGui", ResetOnSpawn=false, DisplayOrder=10000}, playerGui)
local fpsChip = make("Frame", {Size=UDim2.new(0,100,0,24), Position=UDim2.new(0.5,-50,0,8), BackgroundColor3=Color3.fromRGB(15,17,24), BackgroundTransparency=0.1, BorderSizePixel=0}, fpsGui)
corner(12, fpsChip)
stroke(Color3.fromRGB(0, 255, 180), 1, 0.3, fpsChip)
local fpsDot = make("Frame", {Size=UDim2.new(0,6,0,6), Position=UDim2.new(0,10,0.5,-3), BackgroundColor3=Color3.fromRGB(0,255,150), BorderSizePixel=0}, fpsChip)
corner(3, fpsDot)
local fpsLabel = make("TextLabel", {Size=UDim2.new(1,-25,1,0), Position=UDim2.new(0,22,0,0), BackgroundTransparency=1, Text="FPS: --", TextColor3=Color3.fromRGB(0,255,150), Font=Enum.Font.GothamBold, TextSize=11, TextXAlignment=Enum.TextXAlignment.Left}, fpsChip)

local lastFpsTime = tick()
local frameCount = 0
RunService.RenderStepped:Connect(function()
    if killedFlag then return end
    frameCount = frameCount + 1
    local now = tick()
    if now - lastFpsTime >= 1 then
        local f = math.floor(frameCount / (now - lastFpsTime))
        local c = Color3.fromRGB(0,255,150)
        if f < 30 then c = Color3.fromRGB(255,100,100) elseif f < 50 then c = Color3.fromRGB(255,200,100) end
        fpsLabel.Text = "FPS: " .. f
        fpsLabel.TextColor3 = c
        fpsDot.BackgroundColor3 = c
        frameCount = 0
        lastFpsTime = now
    end
end)

-- BOOST OVERLAY
local boostOverlayGui = make("ScreenGui", {Name="BoostOverlayGui", ResetOnSpawn=false, DisplayOrder=9998}, playerGui)
-- FPS Boost overlay'i artik tam ekran KARA degil, sadece ustte kucuk bir chip.
-- Boylece oyun gorunurlugu korunurken FPS boost aktif oldugu belirtilir.
local boostFrame = make("Frame", {Size=UDim2.new(0,200,0,32), Position=UDim2.new(0.5,-100,0,40), BackgroundColor3=Color3.fromRGB(15,17,24), BackgroundTransparency=0.1, BorderSizePixel=0, Visible=false}, boostOverlayGui)
corner(12, boostFrame)
stroke(Color3.fromRGB(0, 200, 255), 1, 0.5, boostFrame)
make("TextLabel", {Size=UDim2.new(1,-12,1,0), Position=UDim2.new(0,12,0,0), BackgroundTransparency=1, Text="FPS BOOST AKTIF", TextColor3=Color3.fromRGB(0,200,255), Font=Enum.Font.GothamBold, TextSize=12, TextXAlignment=Enum.TextXAlignment.Center, TextYAlignment=Enum.TextYAlignment.Center}, boostFrame)

-- ============================================================
--  FPS BOOST - GERCEK OPTIMIZASYON
--  Lighting kalitesi, golgeler, particle efektleri, tekstur
--  detaylarini dusurerek FPS'i gercekten artirir.
-- ============================================================
local Lighting = game:GetService("Lighting")
local savedFpsState = nil  -- boost oncesi orijinal degerler

local function applyFpsBoost()
    -- Orijinal degerleri kaydet
    savedFpsState = {}
    pcall(function()
        savedFpsState.Technology = Lighting.Technology
        savedFpsState.Brightness = Lighting.Brightness
        savedFpsState.GlobalShadows = Lighting.GlobalShadows
        savedFpsState.ClockTime = Lighting.ClockTime
        savedFpsState.GeographicLatitude = Lighting.GeographicLatitude
        savedFpsState.EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale
        savedFpsState.EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale
        savedFpsState.ExposureCompensation = Lighting.ExposureCompensation
        savedFpsState.ShadowSoftness = Lighting.ShadowSoftness
    end)

    -- 1) Lighting'i en dusuk kaliteye cek
    pcall(function()
        Lighting.Technology = Enum.Technology.Compatibility
        Lighting.GlobalShadows = false
        Lighting.Brightness = 1
        Lighting.EnvironmentDiffuseScale = 0
        Lighting.EnvironmentSpecularScale = 0
        Lighting.ExposureCompensation = 0
        if Lighting.ShadowSoftness ~= nil then Lighting.ShadowSoftness = 0 end
    end)

    -- 2) Workspace ayarlari
    pcall(function()
        Workspace.StreamingTargetRadius = 256
        if Workspace.StreamingIntegrityMode ~= nil then
            Workspace.StreamingIntegrityMode = Enum.StreamingIntegrityMode.Disabled
        end
    end)

    -- 3) Tum parcalarda golgeleri kapat
    pcall(function()
        for _, obj in ipairs(Workspace:GetDescendants()) do
            if obj:IsA("BasePart") then
                obj.CastShadow = false
            elseif obj:IsA("Decal") or obj:IsA("Texture") then
                obj.Transparency = 1
            elseif obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam") or obj:IsA("Smoke") or obj:IsA("Fire") or obj:IsA("Sparkles") or obj:IsA("Explosion") then
                obj.Enabled = false
            elseif obj:IsA("PostEffect") or obj:IsA("ColorCorrectionEffect") or obj:IsA("BloomEffect") or obj:IsA("BlurEffect") or obj:IsA("SunRaysEffect") or obj:IsA("DepthOfFieldEffect") or obj:IsA("Atmosphere") then
                obj.Enabled = false
            end
        end
    end)

    -- 4) Lighting'deki efektleri kapat
    pcall(function()
        for _, obj in ipairs(Lighting:GetChildren()) do
            if obj:IsA("PostEffect") or obj:IsA("ColorCorrectionEffect") or obj:IsA("BloomEffect") or obj:IsA("BlurEffect") or obj:IsA("SunRaysEffect") or obj:IsA("DepthOfFieldEffect") or obj:IsA("Atmosphere") then
                obj.Enabled = false
            end
        end
    end)

    -- 5) Terrain detayini dusur (varsa)
    pcall(function()
        local terrain = Workspace:FindFirstChildOfClass("Terrain")
        if terrain then
            terrain.Decoration = false
        end
    end)

    logEvent("FPS Boost aktif: Lighting=golgesiz, Particle/Effect kapatildi")
end

local function removeFpsBoost()
    if not savedFpsState then return end

    -- Lighting'i geri yukle
    pcall(function()
        if savedFpsState.Technology then Lighting.Technology = savedFpsState.Technology end
        if savedFpsState.Brightness then Lighting.Brightness = savedFpsState.Brightness end
        if savedFpsState.GlobalShadows ~= nil then Lighting.GlobalShadows = savedFpsState.GlobalShadows end
        if savedFpsState.EnvironmentDiffuseScale then Lighting.EnvironmentDiffuseScale = savedFpsState.EnvironmentDiffuseScale end
        if savedFpsState.EnvironmentSpecularScale then Lighting.EnvironmentSpecularScale = savedFpsState.EnvironmentSpecularScale end
        if savedFpsState.ExposureCompensation then Lighting.ExposureCompensation = savedFpsState.ExposureCompensation end
        if savedFpsState.ShadowSoftness ~= nil then Lighting.ShadowSoftness = savedFpsState.ShadowSoftness end
    end)

    -- Golgeleri geri ac
    pcall(function()
        for _, obj in ipairs(Workspace:GetDescendants()) do
            if obj:IsA("BasePart") then
                obj.CastShadow = true
            elseif obj:IsA("Decal") or obj:IsA("Texture") then
                obj.Transparency = 0
            elseif obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam") or obj:IsA("Smoke") or obj:IsA("Fire") or obj:IsA("Sparkles") then
                obj.Enabled = true
            end
        end
    end)

    -- Lighting efektlerini geri ac
    pcall(function()
        for _, obj in ipairs(Lighting:GetChildren()) do
            if obj:IsA("PostEffect") or obj:IsA("ColorCorrectionEffect") or obj:IsA("BloomEffect") or obj:IsA("BlurEffect") or obj:IsA("SunRaysEffect") or obj:IsA("DepthOfFieldEffect") or obj:IsA("Atmosphere") then
                obj.Enabled = true
            end
        end
    end)

    savedFpsState = nil
    logEvent("FPS Boost pasif: orijinal ayarlar geri yuklendi")
end

-- DELIVERY FLASH
local flashGui = make("ScreenGui", {Name="DeliveryFlashGui", ResetOnSpawn=false, DisplayOrder=9997}, playerGui)
local flashFrame = make("Frame", {Size=UDim2.new(1,0,1,0), BackgroundColor3=Color3.fromRGB(80,255,120), BackgroundTransparency=1, BorderSizePixel=0}, flashGui)

-- MAIN DASHBOARD
local screenGui = make("ScreenGui", {Name="SaharaAutoDeliveryUI", ResetOnSpawn=false, DisplayOrder=9999}, playerGui)

local PANEL_W = 300
local PANEL_H = 580

local mainFrame = make("Frame", {Size=UDim2.new(0,PANEL_W,0,PANEL_H), Position=UDim2.new(0.02,0,0.5,-PANEL_H/2), BackgroundColor3=Color3.fromRGB(18,20,30), BorderSizePixel=0, Active=true}, screenGui)
corner(12, mainFrame)
stroke(Color3.fromRGB(60, 180, 240), 1, 0.3, mainFrame)
gradient({ColorSequenceKeypoint.new(0, Color3.fromRGB(28,32,46)), ColorSequenceKeypoint.new(1, Color3.fromRGB(14,16,24))}, 90, mainFrame)

-- Header
local header = make("Frame", {Size=UDim2.new(1,0,0,40), BackgroundColor3=Color3.fromRGB(12,14,22), BorderSizePixel=0}, mainFrame)
corner(12, header)
make("Frame", {Size=UDim2.new(1,0,0,12), Position=UDim2.new(0,0,1,-12), BackgroundColor3=Color3.fromRGB(12,14,22), BorderSizePixel=0}, header)

-- Status dot
local statusDotContainer = make("Frame", {Size=UDim2.new(0,22,0,22), Position=UDim2.new(0,12,0,9), BackgroundTransparency=1}, header)
local statusGlow = make("ImageLabel", {Size=UDim2.new(1,6,1,6), Position=UDim2.new(0,-3,0,-3), BackgroundTransparency=1, Image="rbxassetid://5028857084", ImageColor3=Color3.fromRGB(80,220,255), ImageTransparency=0.5, ScaleType=Enum.ScaleType.Slice, SliceCenter=Rect.new(10,10,118,118)}, statusDotContainer)
local statusDot = make("Frame", {Size=UDim2.new(0,10,0,10), Position=UDim2.new(0.5,-5,0.5,-5), BackgroundColor3=Color3.fromRGB(80,220,255), BorderSizePixel=0}, statusDotContainer)
corner(5, statusDot)

task.spawn(function()
    while statusDot and statusDot.Parent do
        if killedFlag then return end
        pcall(function()
            local t1 = TweenService:Create(statusDot, TweenInfo.new(1,Enum.EasingStyle.Sine,Enum.EasingDirection.InOut), {Size=UDim2.new(0,14,0,14), Position=UDim2.new(0.5,-7,0.5,-7)})
            local t1g = TweenService:Create(statusGlow, TweenInfo.new(1,Enum.EasingStyle.Sine,Enum.EasingDirection.InOut), {ImageTransparency=0.2, Size=UDim2.new(1,10,1,10), Position=UDim2.new(0,-5,0,-5)})
            t1:Play()
            t1g:Play()
            t1.Completed:Wait()
            local t2 = TweenService:Create(statusDot, TweenInfo.new(1,Enum.EasingStyle.Sine,Enum.EasingDirection.InOut), {Size=UDim2.new(0,10,0,10), Position=UDim2.new(0.5,-5,0.5,-5)})
            local t2g = TweenService:Create(statusGlow, TweenInfo.new(1,Enum.EasingStyle.Sine,Enum.EasingDirection.InOut), {ImageTransparency=0.5, Size=UDim2.new(1,6,1,6), Position=UDim2.new(0,-3,0,-3)})
            t2:Play()
            t2g:Play()
            t2.Completed:Wait()
        end)
    end
end)

make("TextLabel", {Size=UDim2.new(1,-100,1,0), Position=UDim2.new(0,38,0,0), BackgroundTransparency=1, Text="SAHARA DELIVERY", TextColor3=Color3.fromRGB(255,255,255), TextSize=12, Font=Enum.Font.GothamBold, TextXAlignment=Enum.TextXAlignment.Left}, header)
make("TextLabel", {Size=UDim2.new(0,45,1,0), Position=UDim2.new(1,-78,0,0), BackgroundTransparency=1, Text="v26.1", TextColor3=Color3.fromRGB(100,200,255), TextSize=10, Font=Enum.Font.GothamBold, TextXAlignment=Enum.TextXAlignment.Right}, header)

local minButton = make("TextButton", {Size=UDim2.new(0,28,0,22), Position=UDim2.new(1,-34,0,9), BackgroundColor3=Color3.fromRGB(35,40,55), BorderSizePixel=0, Text="—", TextColor3=Color3.fromRGB(200,210,230), Font=Enum.Font.GothamBold, TextSize=14}, header)
corner(5, minButton)

local isMinimized = false
local contentFrame = make("Frame", {Size=UDim2.new(1,0,1,-40), Position=UDim2.new(0,0,0,40), BackgroundTransparency=1}, mainFrame)

minButton.MouseButton1Click:Connect(function()
    isMinimized = not isMinimized
    if isMinimized then
        TweenService:Create(mainFrame, TweenInfo.new(0.25,Enum.EasingStyle.Quad,Enum.EasingDirection.Out), {Size=UDim2.new(0,PANEL_W,0,40)}):Play()
        contentFrame.Visible = false
        minButton.Text = "+"
    else
        TweenService:Create(mainFrame, TweenInfo.new(0.25,Enum.EasingStyle.Quad,Enum.EasingDirection.Out), {Size=UDim2.new(0,PANEL_W,0,PANEL_H)}):Play()
        task.wait(0.25)
        contentFrame.Visible = true
        minButton.Text = "—"
    end
end)

-- Drag
local dragging, dragStart, startPos
header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true; dragStart = input.Position; startPos = mainFrame.Position
    end
end)
UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        local d = input.Position - dragStart
        mainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset+d.X, startPos.Y.Scale, startPos.Y.Offset+d.Y)
    end
end)
UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = false end
end)

-- State
local stateLabel = make("TextLabel", {Size=UDim2.new(0.92,0,0,20), Position=UDim2.new(0.04,0,0.02,0), BackgroundTransparency=1, Text="Sistem Baslatiliyor...", TextColor3=Color3.fromRGB(255,255,255), TextSize=13, Font=Enum.Font.GothamBold, TextXAlignment=Enum.TextXAlignment.Left}, contentFrame)

-- Progress
local progressBg = make("Frame", {Size=UDim2.new(0.92,0,0,6), Position=UDim2.new(0.04,0,0.07,0), BackgroundColor3=Color3.fromRGB(30,35,50), BorderSizePixel=0}, contentFrame)
corner(3, progressBg)
local progressFill = make("Frame", {Size=UDim2.new(0,0,1,0), BackgroundColor3=Color3.fromRGB(80,220,255), BorderSizePixel=0}, progressBg)
corner(3, progressFill)
gradient({ColorSequenceKeypoint.new(0,Color3.fromRGB(80,220,255)), ColorSequenceKeypoint.new(1,Color3.fromRGB(120,255,180))}, 0, progressFill)

local progressLabel = make("TextLabel", {Size=UDim2.new(0.92,0,0,12), Position=UDim2.new(0.04,0,0.085,0), BackgroundTransparency=1, Text="Rota: 0% (0/0) | Pad: 0 | Cycle: 0", TextColor3=Color3.fromRGB(150,160,180), TextSize=9, Font=Enum.Font.Gotham, TextXAlignment=Enum.TextXAlignment.Left}, contentFrame)

-- Tabs
local tabContainer = make("Frame", {Size=UDim2.new(0.92,0,0,26), Position=UDim2.new(0.04,0,0.12,0), BackgroundTransparency=1}, contentFrame)
local tabButtons = {}
local tabPages = {}
local currentTab = "telemetry"

local function createTab(name, text, x)
    local b = make("TextButton", {Size=UDim2.new(0.32,0,1,0), Position=UDim2.new(0,x,0,0), BackgroundColor3=(name==currentTab) and Color3.fromRGB(40,90,130) or Color3.fromRGB(22,26,38), BorderSizePixel=0, Text=text, TextColor3=(name==currentTab) and Color3.fromRGB(255,255,255) or Color3.fromRGB(140,150,170), Font=Enum.Font.GothamBold, TextSize=9}, tabContainer)
    corner(5, b)
    tabButtons[name] = b
    b.MouseButton1Click:Connect(function()
        currentTab = name
        for n, btn in pairs(tabButtons) do
            if n == name then
                btn.BackgroundColor3 = Color3.fromRGB(40,90,130)
                btn.TextColor3 = Color3.fromRGB(255,255,255)
            else
                btn.BackgroundColor3 = Color3.fromRGB(22,26,38)
                btn.TextColor3 = Color3.fromRGB(140,150,170)
            end
        end
        for n, page in pairs(tabPages) do page.Visible = (n == name) end
    end)
end

createTab("telemetry", "TELEMETRI", 0)
createTab("history", "GECMIS", 96)
createTab("settings", "AYARLAR", 192)

local function createPage(name)
    local p = make("Frame", {Size=UDim2.new(0.92,0,0,360), Position=UDim2.new(0.04,0,0.18,0), BackgroundTransparency=1, Visible=(name==currentTab)}, contentFrame)
    tabPages[name] = p
    return p
end

local telemetryPage = createPage("telemetry")
local historyPage = createPage("history")
local settingsPage = createPage("settings")

-- TELEMETRY: grid of stat cards
local statsLayout = make("UIListLayout", {Padding=UDim.new(0,3)}, telemetryPage)

local function statCard(label, default, color)
    local card = make("Frame", {Size=UDim2.new(1,0,0,24), BackgroundColor3=Color3.fromRGB(22,26,38), BackgroundTransparency=0.15, BorderSizePixel=0}, telemetryPage)
    corner(5, card)
    local accent = make("Frame", {Size=UDim2.new(0,2,0.65,0), Position=UDim2.new(0,4,0.175,0), BackgroundColor3=color, BorderSizePixel=0}, card)
    corner(1, accent)
    make("TextLabel", {Size=UDim2.new(0.5,0,1,0), Position=UDim2.new(0,10,0,0), BackgroundTransparency=1, Text=label, TextColor3=Color3.fromRGB(160,170,190), TextSize=9, Font=Enum.Font.Gotham, TextXAlignment=Enum.TextXAlignment.Left}, card)
    local val = make("TextLabel", {Size=UDim2.new(0.48,0,1,0), Position=UDim2.new(0.5,0,0,0), BackgroundTransparency=1, Text=default, TextColor3=color, TextSize=10, Font=Enum.Font.GothamBold, TextXAlignment=Enum.TextXAlignment.Right}, card)
    return val
end

local moneyLbl    = statCard("Bakiye", "$0", Color3.fromRGB(240,240,240))
local earnedLbl   = statCard("Kazanc", "+$0", Color3.fromRGB(80,255,120))
local hourlyLbl   = statCard("Saatlik", "$0/sa", Color3.fromRGB(255,215,0))
local delivLbl    = statCard("Teslimat", "0", Color3.fromRGB(180,200,255))
local singleLbl   = statCard("Tek Atis", "0", Color3.fromRGB(255,220,100))
local cycleLbl    = statCard("Rota", "0", Color3.fromRGB(255,180,220))
local boxesLbl    = statCard("Kalan Kutu", "0", Color3.fromRGB(0,255,150))
local lastLbl     = statCard("Son Sure", "--", Color3.fromRGB(255,180,220))
local avgLbl      = statCard("Ort. Sure", "--", Color3.fromRGB(200,180,255))
local bestLbl     = statCard("En Iyi", "--", Color3.fromRGB(255,220,100))
local etaLbl      = statCard("ETA", "--", Color3.fromRGB(150,220,255))
local skipLbl     = statCard("Atlanan", "0", Color3.fromRGB(255,140,0))
local recovLbl    = statCard("Reset", "0", Color3.fromRGB(255,100,100))
local runLbl      = statCard("Sure", "00:00:00", Color3.fromRGB(150,200,255))

-- HISTORY
make("TextLabel", {Size=UDim2.new(1,0,0,14), BackgroundTransparency=1, Text="SON 8 OLAY", TextColor3=Color3.fromRGB(120,130,150), TextSize=9, Font=Enum.Font.GothamBold, TextXAlignment=Enum.TextXAlignment.Left}, historyPage)
local historyContainer = make("Frame", {Size=UDim2.new(1,0,1,-18), Position=UDim2.new(0,0,0,18), BackgroundTransparency=1}, historyPage)
make("UIListLayout", {Padding=UDim.new(0,2)}, historyContainer)

-- SETTINGS
local function settingRow(y, label, btn)
    local row = make("Frame", {Size=UDim2.new(1,0,0,28), Position=UDim2.new(0,0,0,y), BackgroundColor3=Color3.fromRGB(22,26,38), BackgroundTransparency=0.15, BorderSizePixel=0}, settingsPage)
    corner(5, row)
    make("TextLabel", {Size=UDim2.new(0.6,0,1,0), Position=UDim2.new(0,8,0,0), BackgroundTransparency=1, Text=label, TextColor3=Color3.fromRGB(200,210,230), TextSize=10, Font=Enum.Font.Gotham, TextXAlignment=Enum.TextXAlignment.Left}, row)
    btn.Size = UDim2.new(0.35,0,0,20)
    btn.Position = UDim2.new(0.62,0,0.5,-10)
    btn.Parent = row
end

local function makeToggle(text, color, stops)
    local b = make("TextButton", {BackgroundColor3=color, BorderSizePixel=0, Text=text, TextColor3=Color3.fromRGB(255,255,255), Font=Enum.Font.GothamBold, TextSize=9})
    corner(4, b)
    gradient(stops, 90, b)
    return b
end

local toggleBtn, toggleG = makeToggle("AKTIF", Color3.fromRGB(0,160,90), {ColorSequenceKeypoint.new(0,Color3.fromRGB(0,160,90)),ColorSequenceKeypoint.new(1,Color3.fromRGB(0,120,70))})
local spamBtn, spamG = makeToggle("AKTIF", Color3.fromRGB(180,40,40), {ColorSequenceKeypoint.new(0,Color3.fromRGB(180,40,40)),ColorSequenceKeypoint.new(1,Color3.fromRGB(140,30,30))})
local boostBtn = make("TextButton", {BackgroundColor3=Color3.fromRGB(50,50,65), BorderSizePixel=0, Text="PASIF", TextColor3=Color3.fromRGB(255,255,255), Font=Enum.Font.GothamBold, TextSize=9})
corner(4, boostBtn)

settingRow(8, "Otonom Ajan", toggleBtn)
settingRow(42, "Pozisyon Spam", spamBtn)
settingRow(76, "FPS Boost", boostBtn)

make("TextLabel", {Size=UDim2.new(1,0,0,180), Position=UDim2.new(0,0,0,120), BackgroundTransparency=1, Text="BILGI:\n\n7 Asama Fabrika Dongusu:\n1. Takim kontrolu\n2. BoxSelection (kutu alma)\n3. Arac spawn (9000 studs/s)\n4. En yakin BoxPad'e tween\n5. BoxPad prompt fire\n6. Attribute.Box ile kutu sec\n7. Cift teslimat (remote + model)\n\nBoxPad=0 -> Stage 2'ye don\n\nMin: — | Surukle: Header", TextColor3=Color3.fromRGB(140,150,170), TextSize=9, Font=Enum.Font.Gotham, TextXAlignment=Enum.TextXAlignment.Left, TextYAlignment=Enum.TextYAlignment.Top, TextWrapped=true}, settingsPage)

-- Log
local logCard = make("Frame", {Size=UDim2.new(0.92,0,0,30), Position=UDim2.new(0.04,0,0.78,0), BackgroundColor3=Color3.fromRGB(22,26,38), BackgroundTransparency=0.15, BorderSizePixel=0}, contentFrame)
corner(5, logCard)
local logLabel = make("TextLabel", {Size=UDim2.new(0.94,0,1,0), Position=UDim2.new(0.03,0,0,0), BackgroundTransparency=1, Text="Sistem baslatiliyor...", TextColor3=Color3.fromRGB(255,220,100), TextSize=10, Font=Enum.Font.Gotham, TextXAlignment=Enum.TextXAlignment.Left, TextYAlignment=Enum.TextYAlignment.Center, TextWrapped=true}, logCard)

-- Footer
local footer = make("Frame", {Size=UDim2.new(0.92,0,0,22), Position=UDim2.new(0.04,0,0.86,0), BackgroundTransparency=1}, contentFrame)
local footerLayout = make("UIListLayout", {FillDirection=Enum.FillDirection.Horizontal, HorizontalAlignment=Enum.HorizontalAlignment.Center, VerticalAlignment=Enum.VerticalAlignment.Center, Padding=UDim.new(0,3)}, footer)

local function footerInd(text, color)
    local ind = make("Frame", {Size=UDim2.new(0,76,0,18), BackgroundColor3=Color3.fromRGB(22,26,38), BackgroundTransparency=0.2, BorderSizePixel=0}, footer)
    corner(4, ind)
    local dot = make("Frame", {Size=UDim2.new(0,5,0,5), Position=UDim2.new(0,6,0.5,-2.5), BackgroundColor3=color, BorderSizePixel=0}, ind)
    corner(2, dot)
    make("TextLabel", {Size=UDim2.new(1,-16,1,0), Position=UDim2.new(0,16,0,0), BackgroundTransparency=1, Text=text, TextColor3=Color3.fromRGB(190,200,220), TextSize=9, Font=Enum.Font.GothamBold, TextXAlignment=Enum.TextXAlignment.Left}, ind)
    return dot
end

local vehicleDot = footerInd("ARAC", Color3.fromRGB(100,100,100))
local teamDot = footerInd("TAKIM", Color3.fromRGB(100,100,100))
local padDot = footerInd("PAD", Color3.fromRGB(100,100,100))

-- Toggle handlers
toggleBtn.MouseButton1Click:Connect(function()
    agentRunning = not agentRunning
    if agentRunning then
        toggleBtn.Text = "AKTIF"
        toggleBtn.BackgroundColor3 = Color3.fromRGB(0,160,90)
        toggleG.Color = ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(0,160,90)),ColorSequenceKeypoint.new(1,Color3.fromRGB(0,120,70))})
        logEvent("Ajan baslatildi.")
    else
        toggleBtn.Text = "PASIF"
        toggleBtn.BackgroundColor3 = Color3.fromRGB(180,40,40)
        toggleG.Color = ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(180,40,40)),ColorSequenceKeypoint.new(1,Color3.fromRGB(140,30,30))})
        setAgentState("Durduruldu", Color3.fromRGB(180,40,40))
        logEvent("Ajan durduruldu.")
    end
end)

spamBtn.MouseButton1Click:Connect(function()
    positionSpamEnabled = not positionSpamEnabled
    if positionSpamEnabled then
        spamBtn.Text = "AKTIF"
        spamBtn.BackgroundColor3 = Color3.fromRGB(180,40,40)
        spamG.Color = ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(180,40,40)),ColorSequenceKeypoint.new(1,Color3.fromRGB(140,30,30))})
    else
        spamBtn.Text = "PASIF"
        spamBtn.BackgroundColor3 = Color3.fromRGB(60,60,75)
        spamG.Color = ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(60,60,75)),ColorSequenceKeypoint.new(1,Color3.fromRGB(40,40,55))})
    end
end)

boostBtn.MouseButton1Click:Connect(function()
    boostFrame.Visible = not boostFrame.Visible
    if boostFrame.Visible then
        boostBtn.Text = "AKTIF" boostBtn.BackgroundColor3 = Color3.fromRGB(0,140,200)
        -- Gercek FPS Boost: lighting/particle/shadow optimizasyonu
        applyFpsBoost()
        -- Ek olarak 3D render'i de kapat (kullanici tekrar acabilir)
        -- NOT: Set3dRenderingEnabled=false ekran karartir, varsayilan kapali
    else
        boostBtn.Text = "PASIF" boostBtn.BackgroundColor3 = Color3.fromRGB(50,50,65)
        removeFpsBoost()
    end
end)

uiRefs.stateLabel       = stateLabel
uiRefs.statusDot        = statusDot
uiRefs.statusGlow       = statusGlow
uiRefs.logLabel         = logLabel
uiRefs.progressFill     = progressFill
uiRefs.progressLabel    = progressLabel
uiRefs.historyContainer = historyContainer
uiRefs.flashFrame       = flashFrame
uiRefs.vehicleDot       = vehicleDot
uiRefs.teamDot          = teamDot
uiRefs.padDot           = padDot

-- ============================================================
--  HEARTBEAT MODEL SPAMMER (FIX 2: ONLY matching Attribute.Box)
-- ============================================================
RunService.Heartbeat:Connect(function()
    if killedFlag then return end
    if not agentRunning or not positionSpamEnabled or not deliveryActive or not activeTargetPad then return end
    -- FIX 2: Only spam the box type matching the pad's Box attribute
    local requiredBox = activeTargetPad:GetAttribute("Box")
    if not requiredBox or not VALID_BOX_NAMES[requiredBox] then return end
    local padCFrame = activeTargetPad.CFrame
    -- Spam ONLY the matching box type to pad position
    for _, desc in ipairs(Workspace:GetDescendants()) do
        if desc:IsA("BasePart") and desc.Name == requiredBox then
            pcall(function()
                desc.CanCollide = false
                desc.CFrame = padCFrame
                if firetouchinterest then
                    firetouchinterest(desc, activeTargetPad, 0)
                    firetouchinterest(desc, activeTargetPad, 1)
                end
            end)
        end
    end
end)

-- ============================================================
--  TELEMETRY LOOP
-- ============================================================
task.spawn(function()
    while true do
        if killedFlag then return end
        pcall(function()
            local currentMoney, formattedStr = getAbsoluteMoney()
            if initialMoney == nil or initialMoney == 0 then
                if currentMoney > 0 then initialMoney = currentMoney end
            end
            if agentRunning then totalWorkTime = totalWorkTime + 0.2 end

            local activePads = getActiveBoxPads()
            remainingBoxesCount = #activePads

            local earned = currentMoney - (initialMoney or currentMoney)
            local elapsedTime = totalWorkTime
            local hours = math.floor(elapsedTime / 3600)
            local minutes = math.floor((elapsedTime % 3600) / 60)
            local seconds = math.floor(elapsedTime % 60)

            local hourlyRate = 0
            if elapsedTime > 2 and earned > 0 then
                hourlyRate = math.floor((earned / elapsedTime) * 3600)
            end

            if totalBoxesInRoute > 0 then
                local delivered = totalBoxesInRoute - remainingBoxesCount
                local pct = math.clamp(delivered / totalBoxesInRoute, 0, 1)
                pcall(function()
                    local tween = TweenService:Create(uiRefs.progressFill, TweenInfo.new(0.3), { Size = UDim2.new(pct, 0, 1, 0) })
                    tween:Play()
                end)
                if uiRefs.progressLabel then
                    uiRefs.progressLabel.Text = "Rota: " .. tostring(math.floor(pct * 100)) .. "% (" .. delivered .. "/" .. totalBoxesInRoute .. ") | Pad: " .. currentPadIndex .. " | Cycle: " .. currentCycleCount
                end
                if avgDeliveryTime > 0 and remainingBoxesCount > 0 then
                    local eta = remainingBoxesCount * avgDeliveryTime
                    etaLbl.Text = string.format("%dm %ds", math.floor(eta / 60), math.floor(eta % 60))
                end
            else
                if uiRefs.progressLabel then
                    uiRefs.progressLabel.Text = "Rota: Hazir degil | Pad: " .. currentPadIndex .. " | Cycle: " .. currentCycleCount
                end
            end

            if uiRefs.vehicleDot then
                local v = currentVehicle
                local vValid = v and v.Parent and (v.PrimaryPart or v:FindFirstChildWhichIsA("BasePart"))
                uiRefs.vehicleDot.BackgroundColor3 = vValid and Color3.fromRGB(80, 255, 120) or Color3.fromRGB(100, 100, 100)
            end
            if uiRefs.teamDot then
                local teamOk = player.Team and player.Team.Name == CONFIG.TeamName
                uiRefs.teamDot.BackgroundColor3 = teamOk and Color3.fromRGB(80, 255, 120) or Color3.fromRGB(100, 100, 100)
            end
            if uiRefs.padDot then
                uiRefs.padDot.BackgroundColor3 = (activeTargetPad and activeTargetPad.Parent) and Color3.fromRGB(255, 200, 100) or Color3.fromRGB(100, 100, 100)
            end

            moneyLbl.Text      = formattedStr
            earnedLbl.Text     = "+$" .. formatNumber(earned)
            hourlyLbl.Text     = "$" .. formatNumber(hourlyRate) .. "/sa"
            delivLbl.Text      = tostring(totalDeliveries)
            singleLbl.Text     = tostring(singleShotSuccesses)
            cycleLbl.Text      = tostring(currentCycleCount)
            boxesLbl.Text      = tostring(remainingBoxesCount)
            lastLbl.Text       = lastDeliveryTime > 0 and string.format("%.2fs", lastDeliveryTime) or "--"
            avgLbl.Text        = avgDeliveryTime > 0 and string.format("%.2fs", avgDeliveryTime) or "--"
            bestLbl.Text       = bestDeliveryTime < math.huge and string.format("%.2fs", bestDeliveryTime) or "--"
            skipLbl.Text       = tostring(skippedPadsCount)
            recovLbl.Text      = tostring(errorRecoveryCount)
            runLbl.Text        = string.format("%02d:%02d:%02d", hours, minutes, seconds)
        end)
        task.wait(0.2)
    end
end)

-- ============================================================
--  STAGE 1 - TEAM CHECK
-- ============================================================
local function ensureJobTeam()
    local targetTeam = Teams:FindFirstChild(CONFIG.TeamName)
    if not targetTeam then return true end
    if player.Team == targetTeam then return true end
    setAgentState("Stage 1: Takima Katiliyor...", Color3.fromRGB(255, 200, 100))
    logEvent("Sahara Delivery Worker takimina gecis...")
    pcall(function()
        local remote = ReplicatedStorage:FindFirstChild("Remote") and ReplicatedStorage.Remote:FindFirstChild("ChangeJob")
        if remote then remote:InvokeServer(CONFIG.TeamName) end
    end)
    local deadline = tick() + 5
    while tick() < deadline do
        if player.Team == targetTeam then
            logEvent("Stage 1 tamam: Takim secildi.")
            return true
        end
        task.wait(0.2)
    end
    return false
end

-- ============================================================
--  STAGE 2 - BOX SELECTION
-- ============================================================
local function getConveyorPrompt()
    local buildings = Workspace:FindFirstChild("Buildings")
    if not buildings then return nil end
    for _, b in ipairs(buildings:GetChildren()) do
        local sahara = b:FindFirstChild("SaharaInterior")
        if sahara then
            local interior = sahara:FindFirstChild("Interior")
            if interior then
                local conveyor = interior:FindFirstChild("Conveyor belt")
                if conveyor then
                    local cp = conveyor:FindFirstChild("Control panel")
                    if cp then
                        local part = cp:FindFirstChild("Part")
                        if part then
                            local prompt = part:FindFirstChildOfClass("ProximityPrompt")
                            if prompt then return prompt end
                        end
                    end
                    for _, desc in ipairs(conveyor:GetDescendants()) do
                        if desc:IsA("ProximityPrompt") then return desc end
                    end
                end
            end
        end
    end
    return nil
end

local function getBoxSelectionGui()
    local pGui = player:FindFirstChild("PlayerGui")
    if not pGui then return nil end
    local ui = pGui:FindFirstChild("UI") if not ui then return nil end
    local uni = ui:FindFirstChild("Uni") if not uni then return nil end
    local interfaces = uni:FindFirstChild("Interfaces") if not interfaces then return nil end
    return interfaces:FindFirstChild("BoxSelection")
end

local function isBoxSelectionOpen()
    local bs = getBoxSelectionGui()
    return bs and bs.Visible
end

-- Notification GUI'sini bulur: PlayerGui.UI.Uni.Notification
local function getNotificationGui()
    local pGui = player:FindFirstChild("PlayerGui")
    if not pGui then return nil end
    local ui = pGui:FindFirstChild("UI") if not ui then return nil end
    local uni = ui:FindFirstChild("Uni") if not uni then return nil end
    return uni:FindFirstChild("Notification")
end

-- "You may start delivering" notification gorunuyorsa true doner.
-- Bu, BoxSelection'in basariyla tamamlandigini ve teslimatlara
-- baslanabilecegini gosterir - yeniden BoxSelection yapmaya gerek yok.
local function isDeliveryReadyNotificationVisible()
    local notif = getNotificationGui()
    if not notif then return false end
    -- Notification'in icinde "You may start delivering" metni var mi kontrol et
    for _, desc in ipairs(notif:GetDescendants()) do
        if (desc:IsA("TextLabel") or desc:IsA("TextButton")) and desc.Visible then
            local txt = (desc.Text or ""):lower()
            if txt:find("you may start delivering") or txt:find("start delivering") then
                return true
            end
        end
    end
    return false
end

-- BoxSelection GUI'sini kapatir (Close butonuna tiklar).
-- BoxSelection bug'a girdiginde veya hata oldugunda, yeniden
-- conveyor prompt fire etmeden once cagrilir.
local function closeBoxSelectionGui()
    local bs = getBoxSelectionGui()
    if not bs then return false end
    local closeBtn = bs:FindFirstChild("Close", true)
                  or bs:FindFirstChild("X", true)
                  or bs:FindFirstChild("Exit", true)
    if closeBtn then
        clickGuiButton(closeBtn)
        logEvent("Stage 2: BoxSelection Close butonuna tiklandi")
        task.wait(0.2)
        return true
    end
    -- Close butonu yoksa, Visible'i false yapmayi dene (client-side)
    pcall(function() bs.Visible = false end)
    return false
end

-- BoxSelection GUI'sindeki yuzdeyi okur (ornegin "150%", "500%").
-- Yuzde bulunamazsa nil doner.
local function getBoxSelectionPercentage()
    local bs = getBoxSelectionGui()
    if not bs then return nil end
    local best = nil
    for _, desc in ipairs(bs:GetDescendants()) do
        if desc:IsA("TextLabel") and desc.Visible then
            local txt = desc.Text or ""
            -- "150%" veya "150 %" gibi formatlar
            local num = txt:match("(%d+)%s*%%")
            if num then
                local n = tonumber(num)
                if n and (not best or n > best) then
                    best = n
                end
            end
        end
    end
    return best
end

local function processConveyorBoxRefill()
    local interface = getBoxSelectionGui()
    if not interface or not interface.Visible then return end
    local buttonsFrame = interface:FindFirstChild("Buttons") or interface:FindFirstChild("Frame")
    if not buttonsFrame then return end
    for burst = 1, CONFIG.ClickSpamBursts do
        if not interface.Visible then break end
        for _, btn in ipairs(buttonsFrame:GetChildren()) do
            if (btn:IsA("ImageButton") or btn:IsA("TextButton")) and btn.Visible then
                clickGuiButton(btn)
            end
        end
        task.wait()
    end
end

local function executeStage2_BoxSelection()
    activeTargetPad = nil
    currentVehicle = nil
    currentPadIndex = 0
    setAgentState("Stage 2: BoxSelection'a Gidiliyor", Color3.fromRGB(255, 200, 100))
    logEvent("Stage 2: BoxSelection'a tween...")

    exitVehicle()
    task.wait(0.15)

    if not isCharacterValid() then
        player.CharacterAdded:Wait()
        player.Character:WaitForChild("HumanoidRootPart", 10)
        task.wait(0.5)
    end

    -- SecurePart kalintiysa temizle (BoxSelection'a engel olmasin)
    removeSecurePart()
    -- Ragdoll kontrolu: tween oncesi
    ensureNotRagdolled()
    -- Tween to BoxSelection position at 9000 studs/s
    tweenCharacterTo(CONFIG.BoxSelectionPos, CONFIG.TWEEN_SPEED)
    -- Tween sonrasi ragdoll kontrolu
    ensureNotRagdolled()
    task.wait(0.3)

    local refillRetries = 0
    local overfillResets = 0
    local boxSelectionDone = false
    local promptFireAttempts = 0
    local lastPercentage = nil
    local lastPercentageTime = tick()
    local stageStartTime = tick()
    boxSelForceResetCount = 0

    while agentRunning and isCharacterValid() and not boxSelectionDone do
        lastStateTick = tick()

        -- ONCELIK KONTROL: "You may start delivering" notification gorunuyorsa
        -- BoxSelection basariyla tamamlanmis demektir, pad'ler bekleyip cik.
        if isDeliveryReadyNotificationVisible() then
            logEvent("Stage 2: 'You may start delivering' notification goruldu!")
            logEvent("Stage 2 tamam: BoxSelection zaten basarili, teslimatlara geciliyor")
            boxSelectionDone = true
            -- Eger BoxSelection GUI'si hala aciksa kapat
            if isBoxSelectionOpen() then
                closeBoxSelectionGui()
            end
            break
        end

        -- Overall timeout: 60 saniyede BoxSelection bitmezse force reset
        if tick() - stageStartTime > 60 then
            boxSelForceResetCount = boxSelForceResetCount + 1
            if boxSelForceResetCount > CONFIG.BOXSEL_FORCE_RESET_RETRIES then
                logEvent("Stage 2: 60sn*'den uzun suruyor, force reset limiti asildi!")
                return false
            end
            logEvent("Stage 2: 60sn uzun surdu, force reset (" .. boxSelForceResetCount ..
                     "/" .. CONFIG.BOXSEL_FORCE_RESET_RETRIES .. ")")
            -- Force reset oncesi BoxSelection GUI'sini kapat
            if isBoxSelectionOpen() then
                closeBoxSelectionGui()
            end
            forceResetCharacter()
            -- Reset sonrasi yeniden tween
            tweenCharacterTo(CONFIG.BoxSelectionPos, CONFIG.TWEEN_SPEED)
            ensureNotRagdolled()
            stageStartTime = tick()
            lastPercentage = nil
            lastPercentageTime = tick()
            refillRetries = 0
        end

        local conveyorPrompt = getConveyorPrompt()

        if conveyorPrompt then
            -- Burst halinde fire: her iterasyonda 3 kez fire et
            promptFireAttempts = promptFireAttempts + 1
            if promptFireAttempts % 10 == 1 then
                logEvent("Stage 2: Conveyor prompt fire (deneme " .. promptFireAttempts .. ")")
            end
            firePromptBurst(conveyorPrompt, 3)
            task.wait(0.2)
            -- Hala acik degilse kisa bekle ve tekrar dene
            if not isBoxSelectionOpen() and not isDeliveryReadyNotificationVisible() then
                task.wait(0.1)
                firePromptBurst(conveyorPrompt, 2)
                task.wait(0.15)
            end
        else
            -- Prompt bulunamadi: kisa bekle ve tekrar dene
            if refillRetries % 5 == 0 then
                logEvent("Stage 2: Conveyor prompt bulunamadi! (deneme " .. refillRetries .. ")")
            end
            task.wait(0.15)
        end

        if isBoxSelectionOpen() then
            logEvent("Stage 2: BoxSelection acildi. Kutular spam tıklaniyor...")
            setAgentState("Stage 2: Kutular Dolduruluyor", Color3.fromRGB(80, 255, 120))
            processConveyorBoxRefill()
            task.wait(0.3)

            -- Percentage oku
            local pct = getBoxSelectionPercentage()

            -- Asiri dolma kontrolu: yuzde > esik (ornegin 200%, 500%)
            if pct and pct > CONFIG.BOX_OVERFILL_THRESHOLD then
                overfillResets = overfillResets + 1
                logEvent("Stage 2: ASIRI DOLMA tespit edildi! Yuzde=" .. tostring(pct) ..
                         "% | Close + prompt yeniden fire (reset " .. overfillResets ..
                         "/" .. CONFIG.BOX_OVERFILL_MAX_RESET .. ")")
                setAgentState("Stage 2: Asiri Dolma - Yeniden Baslatiliyor", Color3.fromRGB(255, 80, 80))

                -- ONCE BoxSelection GUI'sini kapat (Close butonu)
                closeBoxSelectionGui()
                task.wait(0.3)

                -- Sonra conveyor prompt'i tekrar fire et (yeni BoxSelection dongusu baslatir)
                if conveyorPrompt then
                    firePromptBurst(conveyorPrompt, 5)
                    task.wait(0.3)
                end

                if overfillResets >= CONFIG.BOX_OVERFILL_MAX_RESET then
                    logEvent("Stage 2: Asiri dolma limiti asildi, Stage 2 basa donuluyor...")
                    return false
                end

                -- Dongunun basina don; bir sonraki iterasyonda menuyu tekrar isle
                refillRetries = 0
                task.wait(0.3)
            elseif not isBoxSelectionOpen() then
                logEvent("Stage 2 tamam: BoxSelection yapildi!")
                boxSelectionDone = true
            else
                -- Percentage ilerlemesi kontrolu (stuck detection)
                if pct then
                    if lastPercentage ~= nil and pct == lastPercentage then
                        -- Ayni percentage, ilerleme yok
                        if tick() - lastPercentageTime > CONFIG.BOXSEL_PROGRESS_TIMEOUT then
                            logEvent("Stage 2: Percentage " .. tostring(pct) .. "% " ..
                                     CONFIG.BOXSEL_PROGRESS_TIMEOUT .. "sn'dir degismedi, reset!")
                            -- ONCE BoxSelection GUI'sini kapat (Close butonu)
                            closeBoxSelectionGui()
                            task.wait(0.3)
                            -- Re-tween + re-fire
                            ensureNotRagdolled()
                            tweenCharacterTo(CONFIG.BoxSelectionPos, CONFIG.TWEEN_SPEED)
                            ensureNotRagdolled()
                            task.wait(0.3)
                            -- Conveyor prompt'u yeniden fire et
                            if conveyorPrompt then
                                firePromptBurst(conveyorPrompt, 3)
                                task.wait(0.2)
                            end
                            lastPercentageTime = tick()
                            refillRetries = 0
                        end
                    else
                        -- Percentage degisti, ilerleme var
                        lastPercentage = pct
                        lastPercentageTime = tick()
                        if pct % 25 == 0 then  -- 25, 50, 75, 100'de log
                            logEvent("Stage 2: Percentage = " .. tostring(pct) .. "%")
                        end
                    end
                end
            end
        end

        refillRetries = refillRetries + 1
        if refillRetries % 5 == 0 then
            logEvent("BoxSelection bekleniyor... (" .. refillRetries .. "/" .. CONFIG.MAX_REFILL_RETRIES .. ")")
        end
        if refillRetries >= CONFIG.MAX_REFILL_RETRIES then
            logEvent("Menu yanit vermedi, tekrar deneniyor...")
            -- ONCE BoxSelection GUI'sini kapat (bug reset)
            if isBoxSelectionOpen() then
                closeBoxSelectionGui()
            end
            refillRetries = 0
            -- Ragdoll kontrolu yeniden tween oncesi
            ensureNotRagdolled()
            tweenCharacterTo(CONFIG.BoxSelectionPos, CONFIG.TWEEN_SPEED)
            ensureNotRagdolled()
            task.wait(1)
        end
        task.wait(0.3)
    end

    if not boxSelectionDone then return false end

    -- Wait for pads to appear
    setAgentState("Stage 2: Pad'ler Bekleniyor...", Color3.fromRGB(255, 200, 100))
    logEvent("Pad'ler olusturuluyor (15sn bekleniyor)...")
    local pads = waitForPadsToAppear(CONFIG.PAD_APPEAR_TIMEOUT)
    if #pads > 0 then
        logEvent("Pad'ler hazir! " .. #pads .. " adet.")
        totalBoxesInRoute = #pads
        -- Yeni rotaya basliyoruz: teslimat sayaci sifirla, cooldown baslat
        boxesDeliveredThisCycle = 0
        lastStage2SuccessTime = tick()
        boxSelLastPercentage = nil
        return true
    else
        logEvent("Pad'ler olusmadi! Yeniden deneniyor...")
        return false
    end
end

-- ============================================================
--  STAGE 3 - VEHICLE SPAWN
-- ============================================================
local function isVehicleValid(v)
    if not v or not v.Parent then return false end
    local pp = v.PrimaryPart or v:FindFirstChildWhichIsA("BasePart")
    if not pp then return false end
    local cf = pp.CFrame
    if not cf then return false end
    local pos = cf.Position
    if pos.X ~= pos.X or pos.Y ~= pos.Y or pos.Z ~= pos.Z then return false end
    return true
end

-- STRICT: only player.Name .. "-Car"
local function getMyVehicle()
    local sessionVehicles = Workspace:FindFirstChild("SessionVehicles")
    if not sessionVehicles then return nil end
    local expectedName = player.Name .. "-Car"
    local car = sessionVehicles:FindFirstChild(expectedName)
    if car and isVehicleValid(car) then return car end
    return nil
end

local function spawnVehicleRemote()
    pcall(function()
        ReplicatedStorage.Remote.SpawnJobVehicle:InvokeServer({
            ["ID"] = CONFIG.VehicleID,
        })
    end)
end

local function executeStage3_VehicleSpawn()
    -- Check cached vehicle
    if currentVehicle and isVehicleValid(currentVehicle) then return currentVehicle end
    currentVehicle = nil

    -- Check existing own vehicle
    local v = getMyVehicle()
    if v then
        currentVehicle = v
        logEvent("Stage 3: Mevcut arac bulundu!")
        return v
    end

    -- Need to spawn - tween to spawn position
    setAgentState("Stage 3: Spawn'a Tween", Color3.fromRGB(255, 200, 100))
    logEvent("Stage 3: Spawn noktasina tween (9000 studs/s)...")

    if not isCharacterValid() then
        player.CharacterAdded:Wait()
        player.Character:WaitForChild("HumanoidRootPart", 10)
        task.wait(0.5)
    end

    -- SecurePart'i kaldiriyoruz: spawn noktasinda platform varsa arac spawn edilemiyor
    removeSecurePart()
    -- Ragdoll kontrolu: spawn oncesi karakteri stabilize et
    ensureNotRagdolled()
    tweenCharacterTo(CONFIG.SpawnPosition, CONFIG.TWEEN_SPEED)
    -- Tween sonrasi tekrar ragdoll kontrolu (hizli hareket tetikleyebilir)
    ensureNotRagdolled()
    task.wait(0.4)

    -- Multi-retry spawn
    for attempt = 1, CONFIG.VehicleSpawnRetries do
        setAgentState("Stage 3: Arac Cagriliyor (Deneme " .. attempt .. ")", Color3.fromRGB(255, 200, 100))
        logEvent("Stage 3: Arac spawn denemesi " .. attempt .. "/" .. CONFIG.VehicleSpawnRetries)

        -- Her denemede ragdoll kontrolu
        ensureNotRagdolled()

        spawnVehicleRemote()

        local start = tick()
        while tick() - start < CONFIG.VehicleLoadTimeout do
            v = getMyVehicle()
            if v then
                -- Wait for body
                local bodyLoaded = false
                local loadStart = tick()
                while tick() - loadStart < 3 do
                    if v:FindFirstChild("Body") then bodyLoaded = true break end
                    task.wait(0.1)
                end
                if bodyLoaded then
                    currentVehicle = v
                    logEvent("Stage 3 tamam: Arac spawn oldu! (Deneme " .. attempt .. ")")
                    return v
                end
            end
            task.wait(0.15)
        end

        -- Yari deneme gecildi: re-tween + ragdoll kontrolu
        if attempt == math.floor(CONFIG.VehicleSpawnRetries / 2) then
            logEvent("Stage 3: Yari deneme gecildi, re-tween + ragdoll kontrolu")
            ensureNotRagdolled()
            removeSecurePart()
            tweenCharacterTo(CONFIG.SpawnPosition, CONFIG.TWEEN_SPEED)
            ensureNotRagdolled()
            task.wait(0.4)
        end

        task.wait(0.3)
    end

    -- Tum denemeler basarisiz oldu, son care force reset
    logEvent("Stage 3: Tum denemeler basarisiz, force reset uygulanıyor...")
    forceResetCharacter()
    -- Reset sonrasi son bir kez dene
    logEvent("Stage 3: Reset sonrasi son deneme")
    removeSecurePart()
    ensureNotRagdolled()
    tweenCharacterTo(CONFIG.SpawnPosition, CONFIG.TWEEN_SPEED)
    ensureNotRagdolled()
    task.wait(0.5)
    spawnVehicleRemote()
    local finalStart = tick()
    while tick() - finalStart < CONFIG.VehicleLoadTimeout do
        v = getMyVehicle()
        if v then
            local loadStart = tick()
            while tick() - loadStart < 3 do
                if v:FindFirstChild("Body") then
                    currentVehicle = v
                    logEvent("Stage 3 tamam: Arac spawn oldu! (Final deneme)")
                    return v
                end
                task.wait(0.1)
            end
        end
        task.wait(0.15)
    end

    logEvent("Stage 3: Arac spawn basarisiz")
    return nil
end

-- Non-blocking mount
local function tryMountVehicle(v)
    if not v or not isCharacterValid() then return false end
    local hum = player.Character:FindFirstChildOfClass("Humanoid")
    if hum.SeatPart and hum.SeatPart:IsDescendantOf(v) then return true end

    local hrp = player.Character:FindFirstChild("HumanoidRootPart")
    local seat = v:FindFirstChildOfClass("VehicleSeat") or v:FindFirstChildWhichIsA("VehicleSeat", true)
    if not seat then return false end

    for attempt = 1, 5 do
        if hum.SeatPart and hum.SeatPart:IsDescendantOf(v) then
            logEvent("Araca bindirildi.")
            return true
        end
        pcall(function()
            hrp.CFrame = seat.CFrame * CFrame.new(0, 4, 0)
            stopVelocities(hrp)
        end)
        task.wait(0.05)
        if not seat.Occupant then pcall(function() seat:Sit(hum) end) end
        task.wait(0.08)
    end
    logEvent("Mount atlandi (prompt'lar icin gerekli degil)")
    return false
end

local function getVehicleRearPrompt(v)
    if not v then return nil end
    -- Direct path: Body.Lights.Main.Lights.Rear.Attachment.ProximityPrompt
    local body = v:FindFirstChild("Body")
    if body then
        local lights = body:FindFirstChild("Lights")
        if lights then
            local main = lights:FindFirstChild("Main")
            if main then
                local mainLights = main:FindFirstChild("Lights")
                if mainLights then
                    local rear = mainLights:FindFirstChild("Rear")
                    if rear then
                        local att = rear:FindFirstChild("Attachment")
                        if att then
                            local prompt = att:FindFirstChildOfClass("ProximityPrompt")
                            if prompt then return prompt end
                        end
                    end
                end
            end
        end
    end
    -- Fallback: any ProximityPrompt
    for _, desc in ipairs(v:GetDescendants()) do
        if desc:IsA("ProximityPrompt") then return desc end
    end
    return nil
end

-- ============================================================
--  STAGE 6 - BOX MATCHING via ATTRIBUTE
-- ============================================================
local function getBoxDeliveryGui()
    local pGui = player:FindFirstChild("PlayerGui")
    if not pGui then return nil end
    local ui = pGui:FindFirstChild("UI") if not ui then return nil end
    local uni = ui:FindFirstChild("Uni") if not uni then return nil end
    local interfaces = uni:FindFirstChild("Interfaces") if not interfaces then return nil end
    return interfaces:FindFirstChild("BoxDelivery")
end

local function isBoxDeliveryVisible()
    local bd = getBoxDeliveryGui()
    return bd and bd.Visible
end

-- Attribute-based box type detection
local function getRequiredBoxTypeFromPad(pad)
    if not pad then return nil end
    local boxType = pad:GetAttribute("Box")
    if boxType and VALID_BOX_NAMES[boxType] then return boxType end
    return nil
end

-- Select box by name (from attribute)
local function selectBoxByName(boxName)
    local bd = getBoxDeliveryGui()
    if not bd or not bd.Visible then return false end
    local buttonsContainer = bd:FindFirstChild("Buttons")
    if not buttonsContainer then return false end
    local btn = buttonsContainer:FindFirstChild(boxName)
    if btn and (btn:IsA("ImageButton") or btn:IsA("TextButton")) and btn.Visible then
        for _ = 1, 3 do clickGuiButton(btn) task.wait(0.02) end
        logEvent("Stage 6: Kutu secildi (Attribute): " .. boxName)
        return true
    end
    return false
end

-- Combined box selection
local function selectMatchingBox(pad)
    local boxType = getRequiredBoxTypeFromPad(pad)
    if boxType then
        if selectBoxByName(boxType) then return true end
    end
    -- Fallback: try all buttons
    local bd = getBoxDeliveryGui()
    if bd and bd.Visible then
        local buttonsContainer = bd:FindFirstChild("Buttons")
        if buttonsContainer then
            for _, btn in ipairs(buttonsContainer:GetChildren()) do
                if (btn:IsA("ImageButton") or btn:IsA("TextButton")) and btn.Visible then
                    clickGuiButton(btn)
                end
            end
            logEvent("Stage 6: Tum butonlar tiklandi (fallback)")
            return true
        end
    end
    return false
end

-- ============================================================
--  STAGE 4-7 - DELIVERY (Sequential with dual method)
-- ============================================================
local function deliverToPad(pad, vehicle)
    if not pad or not vehicle then return false end

    local deliveryStartTime = tick()
    activeTargetPad = pad
    deliveryActive = true
    currentPadIndex = currentPadIndex + 1

    local padPos = pad.Position
    local requiredBox = getRequiredBoxTypeFromPad(pad)

    -- STAGE 4: Tween vehicle + character to BoxPad (9000 studs/s)
    if requiredBox then
        setAgentState("Stage 4: Pad " .. currentPadIndex .. " - " .. requiredBox, Color3.fromRGB(255, 200, 100))
    else
        setAgentState("Stage 4: Pad " .. currentPadIndex .. " - Tween", Color3.fromRGB(255, 200, 100))
    end
    logEvent("Stage 4: Pad " .. currentPadIndex .. " - Tween (9000 studs/s)" .. (requiredBox and " (" .. requiredBox .. ")" or "") .. "...")

    getOrCreateSecurePart(padPos)
    anchorVehicle(vehicle, false)
    -- Tween vehicle to pad
    tweenVehicleTo(vehicle, padPos + Vector3.new(0, 5, 0), CONFIG.TWEEN_SPEED)
    anchorVehicle(vehicle, true)
    -- Tween character to pad
    if isCharacterValid() then
        tweenCharacterTo(padPos + Vector3.new(0, 5, 0), CONFIG.TWEEN_SPEED)
    end
    task.wait(0.1)

    local moneyBefore = getAbsoluteMoney()
    local amazonRemote = ReplicatedStorage:FindFirstChild("Remote") and ReplicatedStorage.Remote:FindFirstChild("AmazonJob")
    local padPrompt = pad:FindFirstChildOfClass("ProximityPrompt") or pad:FindFirstChildWhichIsA("ProximityPrompt", true)
    local rearPrompt = getVehicleRearPrompt(vehicle)

    local success = false

    hideOtherGuis()

    -- Sequential retry loop
    for attempt = 1, CONFIG.PAD_RETRY_ATTEMPTS do
        if not pad.Parent or not agentRunning then break end

        if attempt > 1 then
            logEvent("Pad " .. currentPadIndex .. " - Deneme " .. attempt)
        end

        -- STAGE 5: Fire BoxPad ProximityPrompt (burst halinde)
        setAgentState("Stage 5: Pad Prompt Fire", Color3.fromRGB(255, 200, 100))
        if padPrompt then
            firePromptBurst(padPrompt, 3)
            task.wait(0.15)
            -- Tekrar burst (bazen ilk burstte yakalanmiyor)
            firePromptBurst(padPrompt, 2)
        else
            logEvent("Stage 5: Pad prompt bulunamadi!")
        end
        task.wait(0.1)

        -- STAGE 6: Fire vehicle rear prompt + select box (burst halinde)
        setAgentState("Stage 6: Kutu Secimi", Color3.fromRGB(255, 200, 100))
        if rearPrompt then
            firePromptBurst(rearPrompt, 3)
        else
            logEvent("Stage 6: Arac rear prompt bulunamadi!")
        end
        task.wait(0.15)

        -- Wait for BoxDelivery to open (rear prompt burst'a devam et)
        local bdWaitStart = tick()
        while not isBoxDeliveryVisible() and tick() - bdWaitStart < 1.5 do
            if rearPrompt then firePromptBurst(rearPrompt, 2) end
            task.wait(0.08)
        end

        -- Select matching box via attribute
        if isBoxDeliveryVisible() then
            selectMatchingBox(pad)
            task.wait(0.1)
        end

        -- STAGE 7: Dual delivery
        setAgentState("Stage 7: Teslimat", Color3.fromRGB(255, 200, 100))

        -- Method 1: AmazonJob remote (spam a few times)
        if amazonRemote then
            for _ = 1, CONFIG.AmazonSpamCount do
                pcall(function()
                    amazonRemote:InvokeServer({
                        [1] = "C",
                        [2] = pad.Position
                    })
                end)
                task.wait(0.02)
            end
        end

        -- Method 2: Physical model spam (handled by Heartbeat)
        -- deliveryActive = true enables Heartbeat spammer
        -- Wait for delivery confirmation
        local checkStart = tick()
        while tick() - checkStart < CONFIG.AmazonConfirmWait do
            lastStateTick = tick()
            local moneyAfter = getAbsoluteMoney()
            local gained = moneyAfter - moneyBefore

            if gained > 0 then
                success = true
                local deliveryDuration = tick() - deliveryStartTime
                lastDeliveryTime = deliveryDuration
                deliveryTimeSum = deliveryTimeSum + deliveryDuration
                totalDeliveries = totalDeliveries + 1
                boxesDeliveredThisCycle = boxesDeliveredThisCycle + 1
                avgDeliveryTime = deliveryTimeSum / totalDeliveries
                if deliveryDuration < bestDeliveryTime then bestDeliveryTime = deliveryDuration end
                if attempt == 1 then singleShotSuccesses = singleShotSuccesses + 1 end

                logEvent("TESLIMAT BASARILI! (+$" .. formatNumber(gained) .. " - " .. string.format("%.2fs", deliveryDuration) .. " - Deneme " .. attempt .. ")")
                setAgentState("Teslim Edildi (" .. string.format("%.2fs", deliveryDuration) .. ")", Color3.fromRGB(80, 255, 120))
                markPadDelivered(pad)

                -- Cleanup boxes
                for _, desc in ipairs(Workspace:GetDescendants()) do
                    if desc:IsA("BasePart") and VALID_BOX_NAMES[desc.Name] then
                        if (desc.Position - pad.Position).Magnitude < 15 then
                            pcall(function() desc:Destroy() end)
                        end
                    end
                end

                -- Wait for pad to disappear
                local waitStart = tick()
                while pad.Parent and (tick() - waitStart < 0.5) do
                    task.wait(0.03)
                end
                break
            end

            if not pad.Parent then
                success = true
                local deliveryDuration = tick() - deliveryStartTime
                lastDeliveryTime = deliveryDuration
                deliveryTimeSum = deliveryTimeSum + deliveryDuration
                totalDeliveries = totalDeliveries + 1
                boxesDeliveredThisCycle = boxesDeliveredThisCycle + 1
                avgDeliveryTime = deliveryTimeSum / totalDeliveries
                if deliveryDuration < bestDeliveryTime then bestDeliveryTime = deliveryDuration end
                if attempt == 1 then singleShotSuccesses = singleShotSuccesses + 1 end

                logEvent("Pad kayboldu (onaylandi - " .. string.format("%.2fs", deliveryDuration) .. ")")
                setAgentState("Teslim Edildi (" .. string.format("%.2fs", deliveryDuration) .. ")", Color3.fromRGB(80, 255, 120))
                markPadDelivered(pad)
                break
            end

            task.wait(CONFIG.MoneyPollRate)
        end

        if success then break end

        -- Retry: re-tween to pad
        if attempt < CONFIG.PAD_RETRY_ATTEMPTS then
            anchorVehicle(vehicle, false)
            tweenVehicleTo(vehicle, padPos + Vector3.new(0, 5, 0), CONFIG.TWEEN_SPEED)
            anchorVehicle(vehicle, true)
            if isCharacterValid() then
                tweenCharacterTo(padPos + Vector3.new(0, 5, 0), CONFIG.TWEEN_SPEED)
            end
            task.wait(0.1)
        end
    end

    if not success then
        blacklistPad(pad, "3 deneme basarisiz")
    end

    deliveryActive = false
    activeTargetPad = nil
    restoreOtherGuis()
    anchorVehicle(vehicle, false)
    task.wait(0.05)

    return success
end

-- ============================================================
--  MAIN LOOP - 7 STAGE FACTORY
-- ============================================================
task.spawn(function()
    if not isCharacterValid() then
        player.CharacterAdded:Wait()
        player.Character:WaitForChild("HumanoidRootPart", 10)
        task.wait(1)
    end

    local initMoney, _ = getAbsoluteMoney()
    if initMoney > 0 then initialMoney = initMoney end

    while true do
        task.wait(0.05)
        if killedFlag then return end

        -- ============================================================
        --  STUCK DETECTION (Pozisyon bazli)
        --  Karakter X saniye boyunca ayni yerde kaliyorsa force reset
        -- ============================================================
        local currentPos = nil
        local hrpCheck = getHRP()
        if hrpCheck then currentPos = hrpCheck.Position end

        if agentRunning and currentPos and not deliveryActive then
            if tick() - lastStuckCheck >= CONFIG.STUCK_CHECK_INTERVAL then
                if lastStuckPosition then
                    local dist = (currentPos - lastStuckPosition).Magnitude
                    if dist < CONFIG.STUCK_DISTANCE_THRESHOLD then
                        -- Karakter hareket etmiyor
                        if stuckStartTime == 0 then
                            stuckStartTime = tick()
                        elseif tick() - stuckStartTime > CONFIG.STUCK_TIME_THRESHOLD then
                            logEvent("Stuck detection: " .. math.floor(tick() - stuckStartTime) ..
                                     "sn'dir ayni yer (" .. math.floor(dist) .. " studs). Force reset!")
                            forceResetCharacter()
                            stuckStartTime = 0
                            lastStuckPosition = nil
                        end
                    else
                        -- Karakter hareket ediyor
                        stuckStartTime = 0
                    end
                end
                lastStuckPosition = currentPos
                lastStuckCheck = tick()
            end
        else
            stuckStartTime = 0
            lastStuckPosition = nil
        end

        -- ============================================================
        --  STATE TIMEOUT DETECTION
        --  Ayni state X saniyeden fazla suruyorsa force reset
        --  (deliveryActive degilse - teslimat sirasinda uzun state'ler normal)
        -- ============================================================
        if not deliveryActive and stateStartTime > 0
           and tick() - stateStartTime > CONFIG.STUCK_STATE_TIMEOUT
           and agentRunning and isCharacterValid() then
            logEvent("State timeout: '" .. currentState .. "' " ..
                     math.floor(tick() - stateStartTime) .. "sn'dir degismedi. Force reset!")
            forceResetCharacter()
            -- Bir sonraki iterasyonda state yeniden baslar
            stateStartTime = tick()
        end

        -- Auto-reset on inactivity
        if agentRunning and tick() - lastStateTick > CONFIG.InactivityResetTime then
            logEvent("60 sn eylem yok. Guvenlik reseti.")
            forceResetCharacter()
            restoreOtherGuis()
            activeTargetPad = nil
            currentVehicle = nil
            deliveryActive = false
            -- BoxSelection state'ini de sifirla ki yeniden temiz baslasin
            totalBoxesInRoute = 0
            boxesDeliveredThisCycle = 0
            lastStage2SuccessTime = 0
            -- Stuck state'leri sifirla
            stuckStartTime = 0
            lastStuckPosition = nil
            stateStartTime = tick()
        end

        if not agentRunning then
            task.wait(0.5)
        elseif not isCharacterValid() then
            task.wait(0.5)
        elseif not isCharacterIntact() then
            -- Karakter kopuk (sadece torso vs.) - tween oncesi reset
            logEvent("Ana dongu: Karakter kopuk tespit edildi! Resetleniyor...")
            forceResetCharacter()
            task.wait(0.5)
        elseif isRagdolled() and not deliveryActive then
            -- Karakter ragdoll oldu ama teslimat aktif degilse temizle.
            -- Teslimat aktifken dokunma (araç etkilesimi olabilir).
            logEvent("Ana dongu: Ragdoll tespit edildi, temizleniyor...")
            disableRagdoll()
            task.wait(0.3)
        else
            local success, err = pcall(function()
                -- STAGE 1: Team check
                ensureJobTeam()

                -- Check pads
                local closestPad = getClosestBoxPad()
                if not closestPad then
                    -- ONCELIK KONTROL: "You may start delivering" notification gorunuyorsa
                    -- BoxSelection basariyla tamamlanmis demektir, yeniden BoxSelection yapma.
                    -- Sadece pad'lerin gelmesini bekle.
                    if isDeliveryReadyNotificationVisible() then
                        if totalBoxesInRoute == 0 or boxesDeliveredThisCycle < totalBoxesInRoute then
                            -- Total bilinmiyor veya teslimat tamamlanmadi, pad'ler gelene kadar bekle
                            setAgentState("Teslimat Hazir - Pad'ler Bekleniyor", Color3.fromRGB(80, 255, 120))
                            -- State timeout'a takilmamak icin state'i tazele
                            if tick() - stateStartTime > 20 then stateStartTime = tick() end
                            task.wait(0.5)
                        else
                            -- Cycle complete + yeni BoxSelection gerekli (cooldown bitince)
                            if tick() - lastStage2SuccessTime >= CONFIG.STAGE2_COOLDOWN then
                                currentCycleCount = currentCycleCount + 1
                                setAgentState("Rota Bitti - Yeni Siparis", Color3.fromRGB(255, 200, 100))
                                logEvent("Tum kutular teslim edildi (" .. boxesDeliveredThisCycle ..
                                         "/" .. totalBoxesInRoute .. "). Yeni BoxSelection baslatiliyor...")
                                local refilled = executeStage2_BoxSelection()
                                if refilled then
                                    setAgentState("Yeni Siparis Alindi", Color3.fromRGB(80, 255, 120))
                                    task.wait(0.3)
                                else
                                    task.wait(1)
                                end
                            else
                                setAgentState("Pad'ler Bekleniyor (Stage 2 sonrasi)", Color3.fromRGB(255, 200, 100))
                                task.wait(0.3)
                            end
                        end

                    -- Cooldown: Stage 2 yeni basarili olduysa pad'ler henuz
                    -- tespit edilmemis olabilir. Tekrar Stage 2 yapma, sadece bekle.
                    elseif tick() - lastStage2SuccessTime < CONFIG.STAGE2_COOLDOWN then
                        setAgentState("Pad'ler Bekleniyor (Stage 2 sonrasi)", Color3.fromRGB(255, 200, 100))
                        task.wait(0.3)

                    -- Gercek cycle completion: toplam teslimat sayisina ulastik
                    elseif totalBoxesInRoute > 0 and boxesDeliveredThisCycle >= totalBoxesInRoute then
                        currentCycleCount = currentCycleCount + 1
                        setAgentState("Rota Bitti - Bonus", Color3.fromRGB(255, 200, 100))
                        logEvent("Tum kutular teslim edildi (" .. boxesDeliveredThisCycle ..
                                 "/" .. totalBoxesInRoute .. "). Bonus bekleniyor...")

                        local bonusStart = tick()
                        while (tick() - bonusStart < 2) and agentRunning do
                            lastStateTick = tick()
                            task.wait(0.1)
                        end

                        -- STAGE 2: BoxSelection (yeni dongu)
                        local refilled = executeStage2_BoxSelection()
                        if refilled then
                            setAgentState("Yeni Siparis Alindi", Color3.fromRGB(80, 255, 120))
                            task.wait(0.3)
                        else
                            task.wait(1)
                        end

                    -- Ilk kez calisma: hic Stage 2 yapilmadi
                    elseif totalBoxesInRoute == 0 and boxesDeliveredThisCycle == 0 then
                        setAgentState("Ilk BoxSelection Baslatiliyor", Color3.fromRGB(255, 200, 100))
                        local refilled = executeStage2_BoxSelection()
                        if refilled then
                            setAgentState("Yeni Siparis Alindi", Color3.fromRGB(80, 255, 120))
                            task.wait(0.3)
                        else
                            task.wait(1)
                        end

                    -- Pad'ler gecici olarak tespit edilemiyor (blacklist/rotation)
                    else
                        setAgentState("Pad Bekleniyor...", Color3.fromRGB(255, 200, 100))
                        task.wait(0.5)
                    end
                else
                    -- Set route total
                    if totalBoxesInRoute == 0 then
                        totalBoxesInRoute = #getActiveBoxPads()
                    end

                    -- STAGE 3: Vehicle spawn
                    local v = executeStage3_VehicleSpawn()
                    if not v then
                        setAgentState("Arac Bekleniyor", Color3.fromRGB(255, 100, 100))
                        task.wait(1)
                    else
                        -- Mount (non-blocking)
                        tryMountVehicle(v)
                        -- STAGE 4-7: Deliver to pad
                        deliverToPad(closestPad, v)
                        task.wait(0.1)
                    end
                end
            end)

            if not success then
                logEvent("Hata: " .. tostring(err):sub(1, 80))
                activeTargetPad = nil
                deliveryActive = false
                restoreOtherGuis()
                task.wait(0.5)
            end
        end
    end
end)

-- ============================================================
--  WEB KONTROL PANELI KOPRUSU (BRIDGE) — KOMBINE MOD
--  Tek istek: telemetri gonderilir; yanit icinde bekleyen
--  komutlar da gelir ve hemen uygulanir. (Istek sayisi yariya
--  iner — InfinityFree gibi gunluk hit limitli hostlar icin ideal.)
-- ============================================================
local HttpService = game:GetService("HttpService")

local bridgeLastCmdId = 0
local bridgeLastError = "henuz denenmedi"

-- DUP ONLEMI: oturum kimligi SABIT = kullanici id.
-- Script tekrar tekrar calistirilsa bile site ayni kartin ustune yazar,
-- kopya oyuncu kartlari olusmaz. Komutlar da bu id ile hedeflenir.
local bridgeSessionId = tostring(player.UserId)

local bridgePlayerName = tostring(player.Name)
local bridgePlayerDisplay = bridgePlayerName
pcall(function()
    local dn = player.DisplayName
    if type(dn) == "string" and dn ~= "" then bridgePlayerDisplay = dn end
end)

-- request fonksiyonu: basariliysa (yanit, nil), basarisizsa (nil, hata mesaji)
local function bridgeRequest(method, url, body)
    local headers = {
        ["Content-Type"]  = "application/json",
        ["X-Session-Key"] = CONFIG.BridgeSessionKey,
    }
    local ok, result, errMsg = pcall(function()
        if syn and syn.request then
            return syn.request({ Url = url, Method = method, Headers = headers, Body = body })
        elseif request then
            return request({ Url = url, Method = method, Headers = headers, Body = body })
        elseif http_request then
            return http_request({ Url = url, Method = method, Headers = headers, Body = body })
        elseif fluxus and fluxus.request then
            return fluxus.request({ Url = url, Method = method, Headers = headers, Body = body })
        end
        return nil, "HTTP fonksiyonu bulunamadi (executor desteklemiyor)"
    end)
    if not ok then
        return nil, "istek hatasi: " .. tostring(result or errMsg or "?")
    end
    if not result then
        return nil, tostring(errMsg or "HTTP fonksiyonu yok")
    end
    if result.Body then
        return result.Body, nil
    end
    return nil, "bos yanit (HTTP " .. tostring(result.StatusCode or result.Status or "?") .. ")"
end

-- Oyun ici panele kucuk durum gostergesi ekle (PANEL: OK / HATA)
local bridgeChip = nil
if header then
    bridgeChip = make("TextLabel", {
        Name = "PanelBridgeChip",
        Size = UDim2.new(0, 64, 0, 16),
        Position = UDim2.new(1, -152, 0, 12),
        BackgroundColor3 = Color3.fromRGB(22, 26, 38),
        BackgroundTransparency = 0.15,
        BorderSizePixel = 0,
        Text = "PANEL: …",
        TextColor3 = Color3.fromRGB(255, 200, 100),
        Font = Enum.Font.GothamBold,
        TextSize = 9,
        TextXAlignment = Enum.TextXAlignment.Center,
    }, header)
    corner(5, bridgeChip)
end

local function setBridgeStatus(text, color)
    if bridgeChip then
        bridgeChip.Text = text
        bridgeChip.TextColor3 = color
    end
end

-- Oyun ici toggle butonunu web panel durumuyla senkronize et
local function bridgeSyncToggleUI()
    if not toggleBtn then return end
    if agentRunning then
        toggleBtn.Text = "AKTIF"
        toggleBtn.BackgroundColor3 = Color3.fromRGB(0, 160, 90)
        if toggleG then
            toggleG.Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0, Color3.fromRGB(0, 160, 90)),
                ColorSequenceKeypoint.new(1, Color3.fromRGB(0, 120, 70)),
            })
        end
    else
        toggleBtn.Text = "PASIF"
        toggleBtn.BackgroundColor3 = Color3.fromRGB(180, 40, 40)
        if toggleG then
            toggleG.Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0, Color3.fromRGB(180, 40, 40)),
                ColorSequenceKeypoint.new(1, Color3.fromRGB(140, 30, 30)),
            })
        end
    end
end

-- OLDUR / KICK icin ortak kapatma islemleri
local function bridgeShutdownAll(reason)
    killedFlag = true
    agentRunning = false
    pcall(function()
        for _, name in ipairs({"SaharaAutoDeliveryUI", "FpsCounterGui", "BoostOverlayGui", "DeliveryFlashGui"}) do
            local g1 = playerGui:FindFirstChild(name)
            if g1 then g1:Destroy() end
            local g2 = CoreGui:FindFirstChild(name)
            if g2 then g2:Destroy() end
        end
    end)
    pcall(function() removeSecurePart() end)
    print("[SaharaAutoDelivery] " .. reason)
end

-- Panelden gelen komut listesini uygula (kombine yanit)
local function bridgeProcessCommands(cmdList)
    for _, cmd in ipairs(cmdList) do
        local cid = tonumber(cmd.id) or bridgeLastCmdId
        if cid > bridgeLastCmdId then bridgeLastCmdId = cid end

        -- Baska oturuma yonelikse atla (bossa veya kendi oturumumsa uygula)
        local targeted = cmd.session
        if not (targeted and targeted ~= "" and targeted ~= bridgeSessionId) then
            if cmd.type == "stop" then
                agentRunning = false
                setAgentState("Durduruldu (Web Panel)", Color3.fromRGB(180, 40, 40))
                logEvent("Web Panel: Ajan DURDURULDU.")
                bridgeSyncToggleUI()
            elseif cmd.type == "start" then
                agentRunning = true
                lastStateTick = tick()
                setAgentState("Baslatildi (Web Panel)", Color3.fromRGB(80, 255, 120))
                logEvent("Web Panel: Ajan BASLATILDI.")
                bridgeSyncToggleUI()
            elseif cmd.type == "kill" then
                logEvent("Web Panel: OLDUR komutu alindi, kapatiliyor...")
                pcall(function()
                    bridgeRequest("POST", CONFIG.BridgeApiBase .. "/api/telemetry", HttpService:JSONEncode({
                        alive = false, killed = true, agentRunning = false, ts = os.time(),
                        session = bridgeSessionId,
                        player = { userId = player.UserId, username = bridgePlayerName, displayName = bridgePlayerDisplay },
                    }))
                end)
                task.wait(0.8)
                bridgeShutdownAll("Web panelden OLDURULDU.")
                error("[SaharaAutoDelivery] Script web panelden olduruldu.")
            elseif cmd.type == "kick" then
                logEvent("Web Panel: KICK alindi, oyundan cikiliyor...")
                pcall(function()
                    bridgeRequest("POST", CONFIG.BridgeApiBase .. "/api/telemetry", HttpService:JSONEncode({
                        alive = false, kicked = true, agentRunning = false, ts = os.time(),
                        session = bridgeSessionId,
                        player = { userId = player.UserId, username = bridgePlayerName, displayName = bridgePlayerDisplay },
                    }))
                end)
                task.wait(0.8)
                bridgeShutdownAll("Web panelden KICK edildi.")
                -- Executor'a gore degisen oyundan cikis yontemleri
                pcall(function() if leavegame then leavegame() end end)
                pcall(function() if kick then kick() end end)
                pcall(function() if syn and syn.kick then syn.kick() end end)
                pcall(function() game:GetService("TeleportService"):Teleport(game.PlaceId) end)
                pcall(function() player:Kick("Web panelden cikarildi.") end)
                pcall(function() game:Shutdown() end)
            end
        end
    end
end

-- ============================================================
--  TELEMETRI + KOMUT DONGUSU (kombine: tek istek)
--  Ilk gonderim HEMEN yapilir; hata olursa 10 sn'de bir yeniden
--  denenir, basariliysa normal aralikla devam eder.
-- ============================================================
task.spawn(function()
    local lastOk = false
    while true do
        if killedFlag then return end
        if not CONFIG.BridgeEnabled then
            task.wait(5)
            continue
        end

        local sent = false
        pcall(function()
            local money, _ = getAbsoluteMoney()
            money = money or 0
            local earned = money - (initialMoney or money)
            local elapsed = totalWorkTime
            local hourly = 0
            if elapsed > 2 and earned > 0 then
                hourly = math.floor((earned / elapsed) * 3600)
            end

            -- historyLog'daki Color3 renkleri string'e cevir
            local logArr = {}
            for _, e in ipairs(historyLog) do
                local c = e.color or Color3.fromRGB(200, 200, 200)
                logArr[#logArr + 1] = {
                    time  = e.time,
                    msg   = e.msg,
                    color = string.format("%d,%d,%d", math.floor(c.R * 255), math.floor(c.G * 255), math.floor(c.B * 255)),
                }
            end

            local hrp = getHRP()
            local fpsNum = 0
            if fpsLabel and fpsLabel.Text then
                fpsNum = tonumber(string.match(fpsLabel.Text, "(%d+)")) or 0
            end

            local data = {
                ts             = os.time(),
                version        = "v26.1 PRIME FIXED + BRIDGE",
                alive          = true,
                agentRunning   = agentRunning,
                session        = bridgeSessionId,
                player         = {
                    userId      = player.UserId,
                    username    = bridgePlayerName,
                    displayName = bridgePlayerDisplay,
                },
                state          = currentState,
                stateColor     = string.format("%d,%d,%d", math.floor(currentStateColor.R * 255), math.floor(currentStateColor.G * 255), math.floor(currentStateColor.B * 255)),
                money          = money,
                earned         = earned,
                hourly         = hourly,
                deliveries     = totalDeliveries,
                singleShot     = singleShotSuccesses,
                cycles         = currentCycleCount,
                remainingBoxes = remainingBoxesCount,
                totalBoxes     = totalBoxesInRoute,
                skipped        = skippedPadsCount,
                resets         = errorRecoveryCount,
                lastTime       = lastDeliveryTime or 0,
                avgTime        = avgDeliveryTime or 0,
                bestTime       = (bestDeliveryTime and bestDeliveryTime < math.huge) and bestDeliveryTime or 0,
                workTime       = totalWorkTime,
                fps            = fpsNum,
                vehicle        = currentVehicle and currentVehicle.Parent and true or false,
                team           = player.Team and player.Team.Name == CONFIG.TeamName,
                pad            = activeTargetPad and activeTargetPad.Parent and true or false,
                pos            = hrp and string.format("%.0f, %.0f, %.0f", hrp.Position.X, hrp.Position.Y, hrp.Position.Z) or "-",
                log            = logArr,
            }

            -- KOMBINE MOD: komutlar telemetri yanitinda geri gelir.
            -- Once ANA adres denenir; basarisizsa YEDEK adres denenir
            -- (DNS kesintisi durumunda otomatik gecis saglar).
            local bases = { CONFIG.BridgeApiBase }
            if CONFIG.BridgeApiBaseFallback and CONFIG.BridgeApiBaseFallback ~= "" then
                table.insert(bases, CONFIG.BridgeApiBaseFallback)
            end
            for _, base in ipairs(bases) do
                local url = base
                    .. "/api/telemetry?after=" .. tostring(bridgeLastCmdId)
                    .. "&session=" .. bridgeSessionId
                local body, err = bridgeRequest("POST", url, HttpService:JSONEncode(data))
                if body then
                    sent = true
                    local okD, decoded = pcall(function() return HttpService:JSONDecode(body) end)
                    if okD and decoded and decoded.commands then
                        bridgeProcessCommands(decoded.commands)
                    end
                    break
                else
                    bridgeLastError = err or "bilinmeyen hata"
                end
            end
        end)

        if not sent and bridgeLastError == "henuz denenmedi" then
            bridgeLastError = "gonderim basarisiz"
        end

        if sent then
            if not lastOk then
                lastOk = true
                setBridgeStatus("PANEL: OK", Color3.fromRGB(80, 255, 120))
                print("[SaharaAutoDelivery] Panel baglantisi KURULDU: " .. tostring(CONFIG.BridgeApiBase))
            end
            task.wait(CONFIG.BridgeTelemetryRate)
        else
            if lastOk or bridgeLastError ~= "henuz denenmedi" then
                lastOk = false
                setBridgeStatus("PANEL: HATA", Color3.fromRGB(255, 100, 100))
                print("[SaharaAutoDelivery] Panel baglantisi BASARISIZ: " .. tostring(bridgeLastError))
            end
            task.wait(10) -- hata durumunda daha sIk dene (kotaya takilmaz, istek ulasmadiysa)
        end
    end
end)

print("[SaharaAutoDelivery v26.1 PRIME FIXED] Sistem baslatildi.")
print("[v26.1] v26.0 PRIME + FIX: AmazonConfirmWait + Attribute.Box matching spam.")
print("[SaharaAutoDelivery] Panel: " .. tostring(CONFIG.BridgeApiBase))
print("[v26.1] v26.0 PRIME + FIX: AmazonConfirmWait + Attribute.Box matching spam.")
