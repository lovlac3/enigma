-- P = toggle aim assist
-- L = toggle debug visuals (real hitboxes vs. calculated block boxes)

local uis = game:GetService('UserInputService')
local rs = game:GetService('RunService')
local players = game:GetService('Players')

local selfPlr = players.LocalPlayer

------------------------------------------------------------
-- CONFIG
------------------------------------------------------------

local CFG = {
    toggleKey = Enum.KeyCode.P,
    debugKey = Enum.KeyCode.L,

    -- court
    halfCourtWidth = 37,
    courtDepth = 66,
    boundsMargin = 1,
    serveHalfWidth = 37.165,
    serveHalfDepth = 21.116,
    sideThreshold = 0.5,

    -- ball physics
    gravity = 91.66,
    maxSpeed = 155.6,
    minSpeed = 0,
    ballRadius = 1.15,
    floorY = 0.387 + 1.15,
    maxPitch = 35, -- degrees; steeper shots are skipped

    -- landing spot grid
    step = 4,
    sideMargin = 2,
    backMargin = 3,
    frontMargin = 5,
    depthWeight = 0.4,

    -- net
    netTop = 12.52,
    netClearance = 2.25,

    -- blockers
    blockPad = Vector3.new(1.5, 1.5, 1.5), -- extra padding around the real hitbox
    blockRise = 5,                          -- how far the box extends above its top
    bodyHalf = Vector3.new(3, 5, 3),        -- airborne body box (half size)
    bodyRise = 5,                           -- same behaviour as the old script (it used blockRise)

    -- Set this if the hitbox offset measured at creation is slightly off.
    -- It is relative to the body frame: CFrame.new(root.Position) * torso.Rotation
    -- e.g. fixedOffset = CFrame.new(0, 2, -3)
    fixedOffset = nil,

    -- latency / prediction (tune these by comparing the visuals)
    jumpGravity = workspace.Gravity,
    pingFactor = 0.5,        -- fraction of GetNetworkPing() added as lead time
    extraLead = 0.05,        -- extra seconds (interpolation buffer etc.)
    maxPredictTime = 0.6,    -- never predict further ahead than this
    airborneSpeed = 2,       -- |velocityY| above this counts as airborne

    registerInterval = 0.1,
}

local NET_DIR = Vector3.new(0, 0, 1)

------------------------------------------------------------
-- GAME REFERENCES
------------------------------------------------------------

local aliveFolder = workspace['Alive Folder']
local courtA = workspace['COURT_A']
local serverEntities = workspace['BallFolderServer']
local hitboxFolder = workspace['Projectile Folder']

local t1, t2 = courtA.TEAM_1, courtA.TEAM_2

local court = {
    center = Vector3.new(244, 14, 0),
    serveA = Vector3.new(243.776, 0.259, -87.596),
    serveB = Vector3.new(243.776, 0.259, 87.596),
}

local opponents = {} -- name -> { root = BasePart }
local plrs = {}      -- name -> { root = BasePart }

-- shared with other scripts (same fields as before)
local debugState = {
    enabled = false,
    active = false,
    rejects = { range = 0, net = 0, block = 0 },
    opponents = opponents,
    gravity = CFG.gravity,
    blockCount = 0,
    liveVsReal = 0, -- max distance (studs) between calculated box and real hitbox
}

shared.aimAssist = debugState

------------------------------------------------------------
-- COURT / TEAMS
------------------------------------------------------------

local function getTeamPlayers(team)
    local names = {}

    for pos, name in team:GetAttributes() do
        if name ~= '' then
            names[name] = tonumber(pos)
        end
    end

    return names
end

local function findTeam(playerName)
    for label, team in pairs({ t1 = t1, t2 = t2 }) do
        if getTeamPlayers(team)[playerName] then
            return label
        end
    end

    return nil
end

local function isPrivate()
    return next(getTeamPlayers(t1)) == nil
        and next(getTeamPlayers(t2)) == nil
end

local function isInBox(position, center, halfX, halfZ)
    local offset = position - center

    return math.abs(offset.X) <= halfX
        and math.abs(offset.Z) <= halfZ
end

local function isInCourt(position)
    local m = CFG.boundsMargin

    return isInBox(position, court.center,
            CFG.halfCourtWidth + m, CFG.courtDepth + m)
        or isInBox(position, court.serveA,
            CFG.serveHalfWidth + m, CFG.serveHalfDepth + m)
        or isInBox(position, court.serveB,
            CFG.serveHalfWidth + m, CFG.serveHalfDepth + m)
end

-- the court sits in a different spot in public servers
local function setCourtPosition(isPublic)
    court.center = if isPublic
        then Vector3.new(85.9694, -0.4071, -0.0215)
        else Vector3.new(244, 14, 0)

    local serveX = if isPublic then 85.934 else 243.776

    court.serveA = Vector3.new(serveX, 0.259, -87.596)
    court.serveB = Vector3.new(serveX, 0.259, 87.596)
end

local function getMyRoot()
    return selfPlr.Character
        and selfPlr.Character:FindFirstChild('HumanoidRootPart')
end

------------------------------------------------------------
-- OPPONENT REGISTRY
------------------------------------------------------------

local function collectPlayersInCourt()
    table.clear(plrs)

    for _, char in aliveFolder:GetChildren() do
        if char.Name == selfPlr.Name then continue end

        local root = char:FindFirstChild('HumanoidRootPart')

        if root and isInCourt(root.Position) then
            plrs[char.Name] = { root = root }
        end
    end
end

local function pickOpponentsBySide()
    local myRoot = getMyRoot()
    if not myRoot then return end

    local mySide = (myRoot.Position - court.center):Dot(NET_DIR)

    if math.abs(mySide) <= CFG.sideThreshold then return end

    for name, plr in pairs(plrs) do
        local side = (plr.root.Position - court.center):Dot(NET_DIR)

        if math.abs(side) > CFG.sideThreshold and mySide * side < 0 then
            opponents[name] = plr
        end
    end
end

local function pickOpponentsByTeam()
    local selfTeam = findTeam(selfPlr.Name)
    if not selfTeam then return end

    local enemyTeam = if selfTeam == 't1' then t2 else t1

    for name in getTeamPlayers(enemyTeam) do
        if plrs[name] then
            opponents[name] = plrs[name]
        end
    end
end

local function registerPlrs()
    local private = isPrivate()

    setCourtPosition(not private)

    table.clear(opponents)
    collectPlayersInCourt()

    if private then
        pickOpponentsBySide()
    else
        pickOpponentsByTeam()
    end
end

------------------------------------------------------------
-- MOTION TRACKING (jump velocity, independent of the registry)
------------------------------------------------------------

local motion = {} -- name -> { velocityY, isAirborne, ... }

local function updateMotion()
    local now = os.clock()

    for _, char in aliveFolder:GetChildren() do
        local name = char.Name
        if name == selfPlr.Name then continue end

        local root = char:FindFirstChild('HumanoidRootPart')
        local hum = char:FindFirstChildOfClass('Humanoid')

        if not root or not hum then
            motion[name] = nil
            continue
        end

        local y = root.Position.Y
        local m = motion[name]

        if not m or m.root ~= root then
            m = {
                root = root,
                y = y,
                t = now,
                diffV = 0,
                velocityY = 0,
                isAirborne = false,
            }
            motion[name] = m
        end

        -- fallback velocity: only sampled when the replicated Y actually changed
        if y ~= m.y then
            local dt = now - m.t

            if dt > 0 and dt < 0.2 then
                m.diffV = (y - m.y) / dt
            else
                m.diffV = 0
            end

            m.y = y
            m.t = now
        end

        local diffV = if now - m.t < 0.15 then m.diffV else 0
        local assemblyV = root.AssemblyLinearVelocity.Y

        m.velocityY = if math.abs(assemblyV) > 0.5 then assemblyV else diffV
        m.isAirborne = hum.FloorMaterial == Enum.Material.Air
            or math.abs(m.velocityY) > CFG.airborneSpeed
    end
end

rs.Heartbeat:Connect(updateMotion)

aliveFolder.ChildRemoved:Connect(function(child)
    motion[child.Name] = nil
end)

------------------------------------------------------------
-- TRAJECTORY MATH
------------------------------------------------------------

-- Launch angle that makes a ball with `speed` land on `target`.
-- Returns angle, flatDistance, flatUnitDirection (or nil if out of range).
local function solveShot(origin, target, speed)
    local delta = target - origin
    local flat = Vector3.new(delta.X, 0, delta.Z)
    local d = flat.Magnitude

    if d < 0.01 then return nil end

    local g = CFG.gravity
    local v2 = speed * speed

    local disc = v2 * v2 - g * (g * d * d + 2 * delta.Y * v2)

    if disc < 0 then return nil end

    local angle = math.atan((v2 - math.sqrt(disc)) / (g * d))

    return angle, d, flat.Unit
end

-- height of the shot as it crosses the net
local function getNetHeight(origin, target, speed)
    local angle, d, u = solveShot(origin, target, speed)
    if not angle then return nil end

    local rate = u:Dot(NET_DIR)
    if math.abs(rate) < 0.001 then return nil end

    local s = (court.center - origin):Dot(NET_DIR) / rate
    if s <= 0 or s >= d then return nil end

    local cosA = math.cos(angle)

    return origin.Y
        + s * math.tan(angle)
        - CFG.gravity * s * s / (2 * speed * speed * cosA * cosA)
end

-- direction to launch from origin so the ball lands on target
local function getAimDirection(origin, target, speed)
    local angle, _, u = solveShot(origin, target, speed)
    if not angle then return nil end

    return u * math.cos(angle) + Vector3.yAxis * math.sin(angle)
end

local function getLead()
    return selfPlr:GetNetworkPing() * CFG.pingFactor + CFG.extraLead
end

------------------------------------------------------------
-- BLOCK TRACKING
------------------------------------------------------------

local blocks = {} -- hitbox -> { owner = name, offset = CFrame? }

-- body frame the hitbox follows: root position + torso orientation
local function getBodyCFrame(ownerName)
    local char = aliveFolder:FindFirstChild(ownerName)
    local root = char and char:FindFirstChild('HumanoidRootPart')
    if not root then return nil end

    local torso = char:FindFirstChild('Torso')
        or char:FindFirstChild('UpperTorso')
        or root

    return CFrame.new(root.Position) * torso.CFrame.Rotation
end

local function trackBlock(hitbox)
    if not hitbox:IsA('BasePart') then return end

    local blockValue = hitbox:WaitForChild('BlockValue', 1)
    local playerValue = hitbox:WaitForChild('Player', 1)

    if hitbox.Parent ~= hitboxFolder then return end
    if not blockValue or not playerValue then return end

    local owner = playerValue.Value
    if not owner then return end

    local offset = CFG.fixedOffset

    if not offset then
        local bodyCF = getBodyCFrame(owner.Name)
        offset = bodyCF and bodyCF:ToObjectSpace(hitbox.CFrame) or nil
    end

    blocks[hitbox] = {
        owner = owner.Name,
        offset = offset,
    }
end

for _, hitbox in hitboxFolder:GetChildren() do
    task.spawn(trackBlock, hitbox)
end

hitboxFolder.ChildAdded:Connect(trackBlock)

local function getBlockHalf(hitbox)
    return hitbox.Size / 2
        + Vector3.one * CFG.ballRadius
        + CFG.blockPad
end

-- Builds the list of boxes a shot must avoid.
-- box.cf is the box position *now*, rebuilt from the live body frame
-- (the replicated hitbox CFrame is only used as a fallback).
local function getBlockBoxes()
    local boxes = {}
    local count = 0

    for hitbox, info in pairs(blocks) do
        if hitbox.Parent == nil then continue end
        if not opponents[info.owner] then continue end

        count += 1

        local cf = hitbox.CFrame
        local bodyCF = getBodyCFrame(info.owner)

        if bodyCF and info.offset then
            cf = bodyCF * info.offset
        end

        local m = motion[info.owner]
        local half = getBlockHalf(hitbox)

        table.insert(boxes, {
            kind = 'block',
            owner = info.owner,
            hitbox = hitbox,
            cf = cf,
            half = half,
            rise = CFG.blockRise,
            reach = half.Magnitude,
            velocityY = if m and m.isAirborne then m.velocityY else 0,
        })
    end

    -- airborne opponent bodies
    for name in pairs(opponents) do
        local m = motion[name]
        if not m or not m.isAirborne then continue end

        local bodyCF = getBodyCFrame(name)
        if not bodyCF then continue end

        local half = CFG.bodyHalf

        table.insert(boxes, {
            kind = 'body',
            owner = name,
            cf = bodyCF,
            half = half,
            rise = CFG.bodyRise,
            reach = half.Magnitude,
            velocityY = m.velocityY,
        })
    end

    debugState.blockCount = count

    return boxes
end

-- Where the box will be `t` seconds from now (gravity-aware vertical motion).
local function predictedCF(box, t)
    local v = box.velocityY
    if v == 0 then return box.cf end

    t = math.clamp(t, 0, CFG.maxPredictTime)

    local dy = v * t - 0.5 * CFG.jumpGravity * t * t

    return box.cf + Vector3.new(0, dy, 0)
end

-- true if the shot passes through any predicted box
local function shotHitsBlock(boxes, origin, target, speed, lead)
    if #boxes == 0 then return false end

    local angle, d, u = solveShot(origin, target, speed)
    if not angle then return false end

    local tanA = math.tan(angle)
    local cosA = math.cos(angle)
    local k = CFG.gravity / (2 * speed * speed * cosA * cosA)
    local flightSpeed = speed * cosA

    for _, box in boxes do
        local half = box.half
        local reach = box.reach

        -- cheap rejects
        local toBox = box.cf.Position - origin
        local sBox = toBox.X * u.X + toBox.Z * u.Z

        if sBox + reach < 0 or sBox - reach > d then
            continue
        end

        local lx = toBox.X - u.X * sBox
        local lz = toBox.Z - u.Z * sBox

        if lx * lx + lz * lz > reach * reach then
            continue
        end

        for s = math.max(0, sBox - reach), math.min(d, sBox + reach), 1 do
            -- ball position at this horizontal distance
            local p = Vector3.new(
                origin.X + u.X * s,
                origin.Y + s * tanA - k * s * s,
                origin.Z + u.Z * s
            )

            -- when the ball gets here (+ latency lead)
            local t = s / flightSpeed + lead
            local rel = predictedCF(box, t):PointToObjectSpace(p)

            if math.abs(rel.X) <= half.X
                and math.abs(rel.Z) <= half.Z
                and rel.Y >= -half.Y
                and rel.Y <= half.Y + box.rise then

                return true
            end
        end
    end

    return false
end

------------------------------------------------------------
-- BALL + METER
------------------------------------------------------------

local meter

local function bindMeter(char)
    meter = char:WaitForChild('SpikeChargeMeter', 10)
end

local startChar = aliveFolder:FindFirstChild(selfPlr.Name)

if startChar then
    task.spawn(bindMeter, startChar)
end

aliveFolder.ChildAdded:Connect(function(child)
    if child.Name == selfPlr.Name then
        bindMeter(child)
    end
end)

-- learned max spike speed (starts at CFG.maxSpeed until your first spike)
local calib = {
    max = CFG.maxSpeed,
    releaseCharge = 0,
    releaseTime = -math.huge,
}

local function getHitSpeed(charge)
    local t = math.clamp(charge, 0, 100) / 100

    return CFG.minSpeed + (calib.max - CFG.minSpeed) * t
end

local function getBallVector(ball, name)
    for _, child in ball:GetChildren() do
        if child:IsA('Vector3Value') and child.Name:lower() == name then
            return child.Value
        end
    end
end

local function isMine(ball)
    local ownerValue = ball:FindFirstChild('Player')

    if not ownerValue or not ownerValue:IsA('ObjectValue') then
        return false
    end

    local owner = ownerValue.Value

    return owner ~= nil and owner.Name == selfPlr.Name
end

-- my nearest in-court ball, or nearest in-court ball if none are mine
local function getBallPosition()
    local myRoot = getMyRoot()
    if not myRoot then return nil end

    local ownedPos, ownedDist = nil, math.huge
    local nearestPos, nearestDist = nil, math.huge

    for _, ball in serverEntities:GetChildren() do
        local pos = getBallVector(ball, 'position')

        if not pos or not isInCourt(pos) then continue end

        local dist = (pos - myRoot.Position).Magnitude

        if isMine(ball) and dist < ownedDist then
            ownedDist = dist
            ownedPos = pos
        elseif dist < nearestDist then
            nearestDist = dist
            nearestPos = pos
        end
    end

    return ownedPos or nearestPos
end

local CALIB_WINDOW = 1.0     -- seconds after release to look for the hit
local CALIB_MIN_CHARGE = 30  -- low charges give noisy estimates
local CALIB_JUMP = 25        -- velocity change (studs/s) that counts as a hit
local CALIB_RANGE = 30       -- ball must be this close to you
local CALIB_BLEND = 0.6      -- how fast the estimate follows new spikes
local CALIB_OUTLIER = 0.3    -- >30% away from the current max needs a second matching spike

local lastBallVel = setmetatable({}, { __mode = 'k' })
local calibPending = nil -- outlier estimate waiting for confirmation

-- true if the ball is currently owned by someone else
local function isOthers(ball)
    local ownerValue = ball:FindFirstChild('Player')
    local owner = ownerValue and ownerValue:IsA('ObjectValue') and ownerValue.Value

    return owner ~= nil and owner ~= false and owner.Name ~= selfPlr.Name
end

local function calibrateFromBalls()
    local myRoot = getMyRoot()
    local age = os.clock() - calib.releaseTime

    local listening = myRoot ~= nil
        and calib.releaseCharge >= CALIB_MIN_CHARGE
        and age <= CALIB_WINDOW + selfPlr:GetNetworkPing()

    for _, ball in serverEntities:GetChildren() do
        local vel = getBallVector(ball, 'velocity')
        if not vel then continue end

        local prev = lastBallVel[ball]
        lastBallVel[ball] = vel

        if not listening or not prev then continue end
        if (vel - prev).Magnitude < CALIB_JUMP then continue end
        if isOthers(ball) then continue end

        local pos = getBallVector(ball, 'position')

        if not pos or (pos - myRoot.Position).Magnitude > CALIB_RANGE then
            continue
        end

        local t = calib.releaseCharge / 100
        local estimate = CFG.minSpeed + (vel.Magnitude - CFG.minSpeed) / t

        if estimate < 20 or estimate > 1000 then continue end

        calib.releaseCharge = 0 -- one calibration per swing

        local deviation = math.abs(estimate - calib.max) / calib.max

        if deviation > CALIB_OUTLIER then
            -- big jump: only trust it if the previous outlier agrees
            local agrees = calibPending ~= nil
                and math.abs(estimate - calibPending) / calibPending < 0.1

            calibPending = estimate

            print(string.format(
                'Spike outlier ignored | est max %.1f | current %.1f (agrees: %s)',
                estimate, calib.max, tostring(agrees)
            ))

            if not agrees then break end

            calib.max = estimate
        else
            calibPending = nil
            calib.max += (estimate - calib.max) * CALIB_BLEND
        end

        debugState.calibMax = calib.max

        print(string.format(
            'Spike calibrated | charge %.0f | speed %.1f | est max %.1f | max now %.1f',
            t * 100, vel.Magnitude, estimate, calib.max
        ))

        break
    end
end

rs.Heartbeat:Connect(calibrateFromBalls)

------------------------------------------------------------
-- SPOT PICKING
------------------------------------------------------------

local function getOpenSpot(origin, speed)
    local rejects = debugState.rejects

    rejects.range = 0
    rejects.net = 0
    rejects.block = 0

    local myRoot = getMyRoot()

    if not myRoot or next(opponents) == nil then
        return nil
    end

    local mySide = (myRoot.Position - court.center):Dot(NET_DIR)
    local targetSign = if mySide > 0 then -1 else 1

    local boxes = getBlockBoxes()
    local lead = getLead()

    local bestSpot = nil
    local bestScore = -math.huge

    for x = -CFG.halfCourtWidth + CFG.sideMargin,
        CFG.halfCourtWidth - CFG.sideMargin, CFG.step do

        for depth = CFG.frontMargin,
            CFG.courtDepth - CFG.backMargin, CFG.step do

            local spot = Vector3.new(
                court.center.X + x,
                CFG.floorY,
                court.center.Z + depth * targetSign
            )

            -- skip unreachable spots and edge-of-range lobs that point at the sky
            local angle = solveShot(origin, spot, speed)

            if not angle or math.deg(angle) > CFG.maxPitch then
                rejects.range += 1
                continue
            end

            -- skip shots that clip the net
            local netH = getNetHeight(origin, spot, speed)

            if netH and netH < CFG.netTop + CFG.netClearance then
                rejects.net += 1
                continue
            end

            -- skip shots caught by predicted blockers
            if shotHitsBlock(boxes, origin, spot, speed, lead) then
                rejects.block += 1
                continue
            end

            local closest = math.huge

            for _, opp in pairs(opponents) do
                local d = (opp.root.Position - spot) * Vector3.new(1, 0, 1)

                closest = math.min(closest, d.Magnitude)
            end

            local score = closest + depth * CFG.depthWeight

            if score > bestScore then
                bestScore = score
                bestSpot = spot
            end
        end
    end

    return bestSpot
end

------------------------------------------------------------
-- DEBUG VISUALS
------------------------------------------------------------
-- RED     (box outline)  real hitbox from Projectile Folder, at its replicated position
-- GRAY                   other hitboxes in the folder (not tracked as opponent blocks)
-- CYAN                   calculated block box, rebuilt from the live body frame (now)
-- ORANGE                 calculated airborne body box (now)
-- MAGENTA                predicted position of a moving box when the ball would reach it
-- YELLOW dots / GREEN    chosen shot trajectory / chosen landing spot

local COLORS = {
    real = Color3.fromRGB(255, 60, 60),
    other = Color3.fromRGB(150, 150, 150),
    live = Color3.fromRGB(0, 220, 255),
    body = Color3.fromRGB(255, 150, 0),
    predicted = Color3.fromRGB(255, 0, 220),
    trace = Color3.fromRGB(255, 240, 80),
    spot = Color3.fromRGB(80, 255, 120),
}

local debugFolder = Instance.new('Folder')
debugFolder.Name = 'AimAssistDebug'
debugFolder.Parent = workspace

local function makePool(color, transparency, shape, outline)
    local items = {}
    local used = 0
    local pool = {}

    function pool.reset()
        used = 0
    end

    function pool.get()
        used += 1

        local part = items[used]

        if not part then
            part = Instance.new('Part')
            part.Anchored = true
            part.CanCollide = false
            part.CanQuery = false
            part.CanTouch = false
            part.CastShadow = false
            part.Material = Enum.Material.SmoothPlastic
            part.Color = color
            part.Transparency = transparency

            if shape then
                part.Shape = shape
            end

            if outline then
                local box = Instance.new('SelectionBox')
                box.Adornee = part
                box.Color3 = color
                box.LineThickness = 0.04
                box.SurfaceTransparency = 1
                box.Parent = part
            end

            items[used] = part
        end

        part.Parent = debugFolder

        return part
    end

    function pool.finish()
        for i = used + 1, #items do
            items[i].Parent = nil
        end
    end

    function pool.clear()
        used = 0
        pool.finish()
    end

    return pool
end

local livePool = makePool(COLORS.live, 0.85, nil, true)
local bodyPool = makePool(COLORS.body, 0.85, nil, true)
local predPool = makePool(COLORS.predicted, 0.8, nil, true)
local tracePool = makePool(COLORS.trace, 0.1, Enum.PartType.Ball, false)
local spotPool = makePool(COLORS.spot, 0.2, Enum.PartType.Ball, false)

local pools = { livePool, bodyPool, predPool, tracePool, spotPool }

local debugVisuals = false
local realAdorns = {} -- hitbox -> BoxHandleAdornment

local function clearRealAdorns()
    for hitbox, adorn in pairs(realAdorns) do
        adorn:Destroy()
        realAdorns[hitbox] = nil
    end
end

hitboxFolder.ChildRemoved:Connect(function(removed)
    blocks[removed] = nil

    local adorn = realAdorns[removed]

    if adorn then
        adorn:Destroy()
        realAdorns[removed] = nil
    end
end)

-- outlines every real hitbox where the client currently sees it
local function syncRealHitboxes()
    for _, hitbox in hitboxFolder:GetChildren() do
        if not hitbox:IsA('BasePart') then continue end

        local adorn = realAdorns[hitbox]

        if not adorn then
            adorn = Instance.new('BoxHandleAdornment')
            adorn.Adornee = hitbox
            adorn.AlwaysOnTop = true
            adorn.ZIndex = 1
            adorn.Transparency = 0.6
            adorn.Parent = debugFolder
            realAdorns[hitbox] = adorn
        end

        adorn.Size = hitbox.Size
        adorn.Color3 = if blocks[hitbox] then COLORS.real else COLORS.other
    end
end

local function updateDebugVisuals()
    if not debugVisuals then return end

    syncRealHitboxes()

    for _, pool in pools do
        pool.reset()
    end

    local boxes = getBlockBoxes()
    local lead = getLead()

    -- chosen shot (only while aim assist is actively aiming)
    local origin = debugState.origin
    local speed = debugState.speed
    local spot = debugState.spot

    local angle, d, u

    if debugState.active and origin and speed and spot then
        angle, d, u = solveShot(origin, spot, speed)
    end

    local worstError = 0

    for _, box in boxes do
        local pool = if box.kind == 'body' then bodyPool else livePool
        local part = pool.get()

        local size = Vector3.new(
            box.half.X * 2,
            box.half.Y * 2 + box.rise,
            box.half.Z * 2
        )

        -- the box extends `rise` above its top, so shift it up by half of that
        local lift = CFrame.new(0, box.rise / 2, 0)

        part.Size = size
        part.CFrame = box.cf * lift

        if box.hitbox then
            worstError = math.max(
                worstError,
                (box.cf.Position - box.hitbox.Position).Magnitude
            )
        end

        if box.velocityY ~= 0 then
            local t = lead

            if angle then
                local toBox = box.cf.Position - origin
                local sBox = math.clamp(
                    toBox.X * u.X + toBox.Z * u.Z, 0, d
                )

                t += sBox / (speed * math.cos(angle))
            end

            local predicted = predPool.get()

            predicted.Size = size
            predicted.CFrame = predictedCF(box, t) * lift
        end
    end

    debugState.liveVsReal = worstError

    if angle then
        local tanA = math.tan(angle)
        local cosA = math.cos(angle)
        local k = CFG.gravity / (2 * speed * speed * cosA * cosA)
        local points = 24

        for i = 0, points do
            local s = d * i / points
            local dot = tracePool.get()

            dot.Size = Vector3.one * 0.6
            dot.Position = Vector3.new(
                origin.X + u.X * s,
                origin.Y + s * tanA - k * s * s,
                origin.Z + u.Z * s
            )
        end

        local marker = spotPool.get()

        marker.Size = Vector3.one * 2.5
        marker.Position = spot
    end

    for _, pool in pools do
        pool.finish()
    end
end

local function setDebugVisuals(on)
    debugVisuals = on

    if not on then
        for _, pool in pools do
            pool.clear()
        end

        clearRealAdorns()
    end

    print('Debug visuals: ' .. tostring(on))

    if on then
        print('RED=real hitbox | GRAY=other hitbox | CYAN=calculated block (now) '
            .. '| ORANGE=calculated body | MAGENTA=predicted at ball arrival '
            .. '| YELLOW/GREEN=shot + spot')
    end
end

------------------------------------------------------------
-- AIM ASSIST
------------------------------------------------------------

local lastCharge = 0
local charging = false
local aimAssistEnabled = false

uis.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end

    if input.KeyCode == CFG.toggleKey then
        aimAssistEnabled = not aimAssistEnabled
        debugState.enabled = aimAssistEnabled

        print('Aim assist enabled: ' .. tostring(aimAssistEnabled))
    elseif input.KeyCode == CFG.debugKey then
        setDebugVisuals(not debugVisuals)
    end
end)

-- on while the meter rises, off when it drops
local function updateCharging(charge)
    if charge <= 0 or charge < lastCharge then
        if charging then
            -- meter just dropped: lastCharge is the charge the swing was released at
            calib.releaseCharge = lastCharge
            calib.releaseTime = os.clock()
        end

        charging = false
    elseif charge > lastCharge then
        charging = true
    end

    lastCharge = charge
end

local function aimCamera(dir)
    local camera = workspace.CurrentCamera
    if not camera then return end

    -- rotate around camera focus
    local focus = camera.Focus.Position
    local dist = (camera.CFrame.Position - focus).Magnitude
    local newPos = focus - dir * dist

    camera.CFrame = CFrame.lookAt(newPos, newPos + dir)
end

-- runs after the default camera
rs:BindToRenderStep(
    'AimAssist',
    Enum.RenderPriority.Camera.Value + 1,
    function()
        debugState.active = false

        if not aimAssistEnabled then return end

        local charge = if meter then math.clamp(meter.Value, 0, 100) else 0

        updateCharging(charge)

        if not charging then return end

        local ballPos = getBallPosition()
        if not ballPos then return end

        local speed = getHitSpeed(charge)

        debugState.active = true
        debugState.charge = charge
        debugState.origin = ballPos
        debugState.speed = speed
        debugState.dir = nil
        debugState.pitch = nil

        local spot = getOpenSpot(ballPos, speed)

        debugState.spot = spot

        if not spot then return end

        local dir = getAimDirection(ballPos, spot, speed)
        if not dir then return end

        debugState.dir = dir
        debugState.pitch = math.deg(math.asin(dir.Y))

        aimCamera(dir)
    end
)

-- visuals run last so they reflect this frame's state
rs:BindToRenderStep(
    'AimAssistDebug',
    Enum.RenderPriority.Last.Value,
    updateDebugVisuals
)

------------------------------------------------------------
-- KEEPING OPPONENTS FRESH
------------------------------------------------------------

local refreshQueued = false

local function requestRefresh()
    if refreshQueued then return end

    refreshQueued = true

    task.defer(function()
        refreshQueued = false
        registerPlrs()
    end)
end

-- public servers: join, leave, team swaps
t1.AttributeChanged:Connect(requestRefresh)
t2.AttributeChanged:Connect(requestRefresh)

-- characters spawning, dying, respawning
aliveFolder.ChildAdded:Connect(function(child)
    child:WaitForChild('HumanoidRootPart', 5)
    requestRefresh()
end)

aliveFolder.ChildRemoved:Connect(requestRefresh)
selfPlr.CharacterAdded:Connect(requestRefresh)

-- positions change constantly
task.spawn(function()
    while true do
        registerPlrs()
        task.wait(CFG.registerInterval)
    end
end)

registerPlrs()

warn('initialized')
