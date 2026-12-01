-- cool aim assist (one script, organized into sections)
-- P = toggle aim assist
-- L = toggle debug visuals (real hitboxes vs. calculated block boxes)
-- K = cycle fixed test spots (bypass the filters)
-- O = forget the learned max speed (press after switching build)

local rs = game:GetService('RunService')
local uis = game:GetService('UserInputService')
local players = game:GetService('Players')

local player = players.LocalPlayer

------------------------------------------------------------
-- CONFIG
------------------------------------------------------------

local CFG = {
    -- keys
    toggleKey = Enum.KeyCode.P,
    debugKey = Enum.KeyCode.L,
    testKey = Enum.KeyCode.K,
    resetKey = Enum.KeyCode.O,
    aimWhileUncalibrated = false, -- true = aim with maxSpeed as a guess until the first spike

    -- court
    netDir = Vector3.new(0, 0, 1),
    halfCourtWidth = 37,
    courtDepth = 66,
    boundsMargin = 1,
    serveHalfWidth = 37.165,
    serveHalfDepth = 21.116,
    serveY = 0.259,
    serveZ = 87.596,
    sideThreshold = 0.5,
    courtPositions = {
        private = { center = Vector3.new(244, 14, 0), serveX = 243.776 },
        public = { center = Vector3.new(85.9694, -0.4071, -0.0215), serveX = 85.934 },
    },

    -- ball physics
    gravity = 64, -- ball gravity measured from its replicated velocity (readings 60-67)
    maxSpeed = 155.6, -- only a starting guess, the calibrator learns the real one
    minSpeed = 0,
    ballRadius = 1.15,
    floorY = 0.387 + 1.15,
    maxPitch = 35, -- degrees, steeper upward shots are skipped
    swingTime = 0.15, -- release -> hit, not including ping (learned after a few spikes)

    -- contact
    contactHeightError = 3, -- observed contact height spread is roughly +-6
    hitUp = 6.1, -- contact height above my root (measured: 5.4 to 6.6 on clean spikes)

    -- landing spot grid
    step = 1,
    sideMargin = 1,
    backMargin = 1,
    frontMargin = 2,
    depthWeight = 0.2,

    -- net
    netTop = 12.52,
    netClearance = 2.25,

    -- blockers: real hitbox bounds are used as they are, the ball is a sphere (ballRadius) swept along the shot
    hardMargin = 0.3,       -- extra clearance beyond ballRadius before a shot counts as touching a box
    softRange = 3,          -- studs of room beyond that where skimming a box starts costing score
    proximityWeight = 12,   -- score cost of skimming a box at the hard clearance, fades to 0 over softRange
    seamMargin = 0.8,       -- a gap between two boxes with less slack than this (beyond the ball) is rejected
    blockRise = 1,          -- reach above the hitbox top for timing noise (was 5)
    bodyHalf = Vector3.new(3, 5, 3), -- airborne opponent body (half size), compare it with a real character in the debug view
    bodyRise = 1,           -- (was 5)
    earlyPad = Vector3.new(1, 0.5, 1),         -- early-warning box over the learned block size (was 2, 2, 2)
    earlyFallbackHalf = Vector3.new(3, 3, 3),  -- before any real block has been seen (was 5, 4, 5)
    earlyPenalty = 30,
    minSweepStep = 0.2, -- finest step along the shot, the sweep takes bigger steps when nothing is close
    maxSweepSteps = 300,
    -- fixedOffset = CFrame.new(0, 2, -3),  -- set if the hitbox offset measured at creation is off

    -- latency / prediction
    jumpGravity = workspace.Gravity,
    pingFactor = 0.5,     -- fraction of GetNetworkPing() added as lead time
    extraLead = 0.05,     -- extra seconds (interpolation buffer etc.)
    maxPredictTime = 0.45, -- never predict a moving box further ahead than this
    detectLagBias = 0.017, -- about one frame of the detect lag is not gravity
                           --(fitted from 4 shots, adjust if pitch still drifts)
    airborneSpeed = 2,    -- |velocityY| above this counts as airborne

    -- blocker movement
    maxLateralShift = 10,    -- studs a blocker box may slide sideways in the prediction
    lateralAccelCap = 40,    -- studs/s^2, limit on the estimated blocker lateral acceleration
    lateralAccelSmooth = 0.15,
    maxTiltRate = 6,         -- rad/s, limit on the estimated tilt rate of a blocker's hitbox
    maxTiltAngle = 0.9,      -- rad, never predict more tilt than this
    tiltDeadzone = 0.4,      -- rad/s, slower than this counts as not tilting
    interpDelay = 0.1,       -- remote players are drawn about this far behind the server
    hitFwd = 1.5,            -- only used by glideAware
    glideAware = false,      -- OFF: it made quick sets whip the aim
    glideMinRelSpeed = 25,
    passSlack = 0.06,
    contactTimeError = 0.03, -- (was 0.04)
    maxTimingSlide = 3,      -- (was 6)
    swingLearnZoneT = 0.08,  -- only learn the swing time when the ball was already at hit height at release

    -- stability (stops the aim from whipping around)
    contactSmoothing = 0.05, -- seconds, low-pass on the predicted contact moment
    spotSwitchMargin = 4,    -- a new landing spot must beat the previous one by this much to take over
    maxAimTurnRate = 720,    -- deg/s, the camera never turns faster than this
    hitUpMin = 4.5,          -- bounds for the learned hit height above my root
    hitUpMax = 8.5,

    -- player registry interval
    registerInterval = 0.1, -- safety polling, the events do the fast updates

    -- always-on evaluation
    coarseStep = 3,
    refineCount = 3,   -- how many coarse winners get a fine pass
    idleEvalInterval = 0.12,

    -- early threat / jump detection
    riseSpeed = 8,           -- upward speed (studs/s) that counts as a takeoff
    replicationDt = 1 / 30,  -- assumed time between replicated position updates, used for the first sample after idle

    -- hitbox capture
    bodyFrame = 'torso',     -- 'torso' or 'root': which rotation the block hitbox follows (see the ALIGN print)
    maxBlockOffset = 20,     -- a hitbox farther than this from its owner has not been placed yet
    offsetSettle = 0.06,     -- offset must hold still this long before it is captured

    -- per-player hitbox store
    hitboxKinds = {           -- how non-block hitboxes are told apart: part name starts with it, or it has a child by that name
        lastReceive = { 'ReceiveValue', 'Receive' },
        lastDive = { 'DiveValue', 'Dive' },
        lastSet = { 'SetValue', 'Set' },
    },                        -- these are guesses, the STORE | unclassified lines show what your hitboxes really contain
    receivePenalty = 25,      -- score cost of landing inside an opponent's receive hitbox
    receiveRange = 4,         -- studs outside the receive hitbox over which that cost fades out
    receiveFallbackScale = 2, -- no captured receive hitbox yet: model extents * this, centred on the body

    -- console output: set a channel to false to silence it
    debug = {
        launch = true,          -- LAUNCH
        contact = true,        -- CONTACT
        swing = false,          -- SWING
        landing = true,         -- LANDING
        fit = false,            -- FIT
        calibration = true,     -- Spike calibrated / differs / reset, Build change
        align = false,           -- ALIGN
        hitboxStore = false,     -- STORE
        velocityCompare = false, -- VELCMP
    },

    -- max speed calibration
    calib = {
        window = 1.0,        -- seconds after release to look for the hit
        minCharge = 30,      -- low charges give noisy estimates
        firstMinCharge = 90, -- the first measurement of a build needs a near-full charge
        jump = 25,           -- velocity change (studs/s) that counts as a hit
        range = 30,          -- ball must be this close to you
        blend = 0.6,         -- how fast the estimate follows new spikes
        noise = 0.05,        -- estimates within 5% of the max just refine it
    },
}

-- every diagnostic line starts with a tag, CFG.debug switches each tag on or off
local DEBUG_TAGS = {
    { 'LAUNCH', 'launch' }, { 'CONTACT', 'contact' }, { 'SWING', 'swing' },
    { 'LANDING', 'landing' }, { 'FIT', 'fit' }, { 'ALIGN', 'align' },
    { 'Spike', 'calibration' }, { 'Build change', 'calibration' },
    { 'STORE', 'hitboxStore' }, { 'VELCMP', 'velocityCompare' },
}

local rawPrint = print

local function print(first, ...)
    if type(first) == 'string' then
        for _, tag in DEBUG_TAGS do
            if first:sub(1, #tag[1]) == tag[1] then
                if CFG.debug[tag[2]] then rawPrint(first, ...) end
                return
            end
        end
    end

    rawPrint(first, ...)
end

------------------------------------------------------------
-- GAME REFERENCES + SHARED STATE
------------------------------------------------------------

local courtModel = workspace['COURT_A']

local refs = {
    alive = workspace['Alive Folder'],
    balls = workspace['BallFolderServer'],
    hitboxes = workspace['Projectile Folder'],
    t1 = courtModel.TEAM_1,
    t2 = courtModel.TEAM_2,
}

-- shared with other scripts through shared.aimAssist
local state = {
    enabled = false,
    active = false,
    rejects = { range = 0, net = 0, block = 0, risk = 0, soft = 0 },
    gravity = CFG.gravity,
    blockCount = 0,
    liveVsReal = 0,
}

shared.aimAssist = state

-- persistent per-player hitbox profiles. Never cleared when a player leaves the court or a part is destroyed.
-- name -> { lastBlock, lastReceive, lastDive, lastSet }, each { size, offset (body frame), part (live ref only), updated, count }
local playerHitboxStore = {}
state.hitboxStore = playerHitboxStore -- readable from shared.aimAssist

local frame = 0 -- bumped once per render frame, sections use it to cache per-frame work

-- section tables, declared up front so sections can call each other
local Util, Court, Motion, Physics, Registry = {}, {}, {}, {}, {}
local Blocks, Store, Ball, Calibration, Probe, Targeting, Debug = {}, {}, {}, {}, {}, {}, {}

------------------------------------------------------------
-- UTIL
------------------------------------------------------------

function Util.getMyRoot()
    local char = player.Character
    return char and char:FindFirstChild('HumanoidRootPart')
end

function Util.flat(v)
    return Vector3.new(v.X, 0, v.Z)
end

do
    -- cached lookup of a ball's Vector3Value ('position' / 'velocity'), so we don't scan its children every call
    local valueCache = setmetatable({}, { __mode = 'k' })

    function Util.getBallVector(ball, name)
        local cache = valueCache[ball]

        if not cache then
            cache = {}
            valueCache[ball] = cache
        end

        local inst = cache[name]

        if not inst or inst.Parent ~= ball then
            inst = nil

            for _, child in ball:GetChildren() do
                if child:IsA('Vector3Value') and child.Name:lower() == name then
                    inst = child
                    break
                end
            end

            cache[name] = inst
        end

        return inst and inst.Value
    end
end

------------------------------------------------------------
-- COURT
------------------------------------------------------------

Court.center = Vector3.zero
Court.serveA = Vector3.zero
Court.serveB = Vector3.zero
Court.isPublic = nil

-- the court sits in a different spot in public servers
function Court.setPosition(isPublic)
    if Court.isPublic == isPublic then return end
    Court.isPublic = isPublic

    local p = if isPublic then CFG.courtPositions.public else CFG.courtPositions.private

    Court.center = p.center
    Court.serveA = Vector3.new(p.serveX, CFG.serveY, -CFG.serveZ)
    Court.serveB = Vector3.new(p.serveX, CFG.serveY, CFG.serveZ)
end

do
    local function inBox(position, center, halfX, halfZ)
        return math.abs(position.X - center.X) <= halfX
            and math.abs(position.Z - center.Z) <= halfZ
    end

    -- inside the court or one of the serve boxes behind the end lines
    function Court.contains(position)
        local m = CFG.boundsMargin

        return inBox(position, Court.center, CFG.halfCourtWidth + m, CFG.courtDepth + m)
            or inBox(position, Court.serveA, CFG.serveHalfWidth + m, CFG.serveHalfDepth + m)
            or inBox(position, Court.serveB, CFG.serveHalfWidth + m, CFG.serveHalfDepth + m)
    end
end

Court.setPosition(false)

------------------------------------------------------------
-- MOTION (opponent jump velocity + my own vertical acceleration, one Heartbeat)
------------------------------------------------------------

Motion.data = {} -- name -> { velocityY, isAirborne, ... }
Motion.myAccel = -CFG.jumpGravity -- starts as the workspace guess, replaced once measured

do
    local data = Motion.data
    
    local function updateOthers(now)
        for _, char in refs.alive:GetChildren() do
            local name = char.Name
            if name == player.Name then continue end

            local root = char:FindFirstChild('HumanoidRootPart')
            local hum = char:FindFirstChildOfClass('Humanoid')

            if not root or not hum then
                data[name] = nil
                continue
            end

            local pos = root.Position
            local m = data[name]

            if not m or m.root ~= root then
                m = {
                    root = root, pos = pos, t = now, diffVel = Vector3.zero,
                    vx = 0, vy = 0, vz = 0, velocityY = 0,
                    isAirborne = false, rising = false, restY = nil,
                }
                data[name] = m
            end

            -- fallback velocity from replicated position changes. The first change after a quiet spell
            -- has no usable dt, so assume the normal replication interval instead of waiting for a second sample
            if pos ~= m.pos then
                local d = pos - m.pos
                local dt = now - m.t
                local stale = dt <= 0 or dt >= 0.2

                if stale then dt = CFG.replicationDt end

                local dv = d / dt

                -- a teleport/respawn is not movement, and a tiny first step after idling is jitter
                if d.Magnitude > 8 or (stale and d.Magnitude < 0.15) then
                    dv = Vector3.zero
                end

                m.diffVel = dv
                m.pos = pos
                m.t = now
            end

            local diff = if now - m.t < 0.15 then m.diffVel else Vector3.zero
            local asm = root.AssemblyLinearVelocity

            -- per axis: the replicated velocity when it says something, the position-derived one otherwise
            local vx = if math.abs(asm.X) > 0.5 then asm.X else diff.X
            local vy = if math.abs(asm.Y) > 0.5 then asm.Y else diff.Y
            local vz = if math.abs(asm.Z) > 0.5 then asm.Z else diff.Z

            -- lateral acceleration from the change in lateral velocity, low-passed. The replicated velocity arrives
            -- in steps, so single frames are noisy but the average is right.
            local dtf = math.clamp(now - (m.lastStep or now), 1 / 240, 0.1)
            local pvx, pvz = m.pvx or vx, m.pvz or vz
            local cap, k = CFG.lateralAccelCap, CFG.lateralAccelSmooth

            m.ax = math.clamp((m.ax or 0) + ((vx - pvx) / dtf - (m.ax or 0)) * k, -cap, cap)
            m.az = math.clamp((m.az or 0) + ((vz - pvz) / dtf - (m.az or 0)) * k, -cap, cap)
            m.pvx, m.pvz, m.lastStep = vx, vz, now

            m.vx, m.vy, m.vz = vx, vy, vz
            m.velocityY = vy
            m.rising = vy > CFG.riseSpeed
            m.isAirborne = hum.FloorMaterial == Enum.Material.Air or math.abs(vy) > CFG.airborneSpeed

            -- tilt: angular velocity of the frame the block hitbox follows, from the change in its rotation
            -- (animation-driven tilt does not show up in AssemblyAngularVelocity)
            local bodyCF = Blocks.getBodyCFrame(name)

            if bodyCF then
                local rot = bodyCF.Rotation

                if not m.rot then
                    m.rot, m.rotT, m.omega = rot, now, Vector3.zero
                elseif rot ~= m.rot then
                    local dtR = now - m.rotT

                    if dtR <= 0 or dtR >= 0.2 then dtR = CFG.replicationDt end

                    local axis, ang = (rot * m.rot:Inverse()):ToAxisAngle()
                    local rate = math.min(math.abs(ang) / dtR, CFG.maxTiltRate)

                    m.omega = if rate > CFG.tiltDeadzone then axis * rate else Vector3.zero
                    m.rot, m.rotT = rot, now
                end

                if now - m.rotT > 0.15 then m.omega = Vector3.zero end
            end

            if not m.isAirborne then
                m.restY = pos.Y -- height they stand at, a falling box can't go below it
            end
        end
    end

    -- my vertical acceleration: least squares slope of my vertical velocity over the last 0.15s (ring buffer)
    local CAP, WINDOW = 16, 0.15
    local ts, vs = table.create(CAP, 0), table.create(CAP, 0)
    local head, count = 0, 0

    local function updateMyAccel(now, root)
        head = head % CAP + 1
        ts[head] = now
        vs[head] = root.AssemblyLinearVelocity.Y
        count = math.min(count + 1, CAP)

        -- drop samples older than the window
        while count > 0 and now - ts[(head - count) % CAP + 1] > WINDOW do
            count -= 1
        end

        if count < 5 then return end

        local st, sv = 0, 0

        for i = 1, count do
            local idx = (head - i) % CAP + 1
            st += ts[idx]
            sv += vs[idx]
        end

        local mt, mv = st / count, sv / count
        local num, den = 0, 0

        for i = 1, count do
            local idx = (head - i) % CAP + 1
            local dt = ts[idx] - mt

            num += dt * (vs[idx] - mv)
            den += dt * dt
        end

        if den < 1e-6 then return end

        local slope = num / den

        -- only trust it while I'm in the air and it looks like gravity (a takeoff impulse gives a positive slope)
        if math.abs(mv) > 2 and slope < -20 and slope > -800 then
            Motion.myAccel = slope
        end
    end

    function Motion.boot()
        rs.Heartbeat:Connect(function()
            local now = os.clock()
            local myRoot = Util.getMyRoot()

            updateOthers(now)

            if myRoot then
                updateMyAccel(now, myRoot)
            end
        end)

        refs.alive.ChildRemoved:Connect(function(child)
            data[child.Name] = nil
        end)
    end
end

------------------------------------------------------------
-- PHYSICS (shot math + contact prediction)
------------------------------------------------------------

-- Launch angle that makes a ball with `speed` land on `target`.
-- Returns angle, flatDistance, flatUnitDirection (nil if out of range).
function Physics.solveShot(origin, target, speed)
    local dx, dy, dz = target.X - origin.X, target.Y - origin.Y, target.Z - origin.Z
    local d = math.sqrt(dx * dx + dz * dz)

    if d < 0.01 then return nil end

    local g = CFG.gravity
    local v2 = speed * speed
    local disc = v2 * v2 - g * (g * d * d + 2 * dy * v2)

    if disc < 0 then return nil end

    local angle = math.atan((v2 - math.sqrt(disc)) / (g * d))

    return angle, d, Vector3.new(dx / d, 0, dz / d)
end

-- terms reused by every per-sample calculation of one shot: tan(angle), k, horizontal speed.
-- height at flat distance s is: origin.Y + s * tanA - k * s * s
function Physics.shotTerms(angle, speed)
    local cosA = math.cos(angle)

    return math.tan(angle), CFG.gravity / (2 * speed * speed * cosA * cosA), speed * cosA
end

-- height of the shot as it crosses the net (nil if it never crosses it)
function Physics.netHeight(origin, u, d, tanA, k)
    local rate = u:Dot(CFG.netDir)
    if math.abs(rate) < 0.001 then return nil end

    local s = (Court.center - origin):Dot(CFG.netDir) / rate
    if s <= 0 or s >= d then return nil end

    return origin.Y + s * tanA - k * s * s
end

-- direction to launch from origin so the ball lands on target
function Physics.aimDirection(origin, target, speed)
    local angle, _, u = Physics.solveShot(origin, target, speed)
    if not angle then return nil end

    return u * math.cos(angle) + Vector3.yAxis * math.sin(angle)
end

do
    local leadFrame, leadValue = -1, 0

    function Physics.getLead()
        if leadFrame ~= frame then
            leadFrame = frame
            leadValue = player:GetNetworkPing() + CFG.interpDelay
        end

        return leadValue
    end
end

-- release -> hit gap: swing time plus the round trip to the server
function Physics.contactDelay()
    return Calibration.swing + player:GetNetworkPing()
end

Physics.tAbs, Physics.tAbsTime = nil, -math.huge

-- where the ball will be when my swing connects
function Physics.predictContact(pos, vel)
    vel = vel or Vector3.zero

    local g = CFG.gravity

    -- the ball values are a little old when we read them, so move the ball up to "now" first
    local stale = player:GetNetworkPing() * CFG.pingFactor
    pos = pos + vel * stale + Vector3.new(0, -0.5 * g * stale * stale, 0)
    vel = vel - Vector3.new(0, g * stale, 0)

    -- the swing can't connect sooner than this, the ball keeps falling meanwhile
    local minT = math.max(Physics.contactDelay() - stale, 0)

    local zoneT -- when the ball comes down to hit height, 0 = already there
    local myRoot = Util.getMyRoot()

    if myRoot then
        local vr = myRoot.AssemblyLinearVelocity
        local a = -0.5 * (g + Motion.myAccel)
        local b = vel.Y - vr.Y
        local c = pos.Y - myRoot.Position.Y - Calibration.hitUp

        if c <= 0 then
            zoneT = 0
        elseif math.abs(a) < 1e-3 then
            if b < -0.5 then zoneT = -c / b end
        else
            local disc = b * b - 4 * a * c

            if disc >= 0 then
                local s = math.sqrt(disc)
                local r1, r2 = (-b - s) / (2 * a), (-b + s) / (2 * a)

                if r1 > 0 then zoneT = r1 end
                if r2 > 0 and (not zoneT or r2 < zoneT) then zoneT = r2 end
            end
        end

        -- off by default, see CFG.glideAware
        if CFG.glideAware and zoneT then
            local fwd = Util.flat(myRoot.CFrame.LookVector)

            if fwd.Magnitude > 0.01 then fwd = fwd.Unit end

            local rx = pos.X - (myRoot.Position.X + fwd.X * CFG.hitFwd)
            local rz = pos.Z - (myRoot.Position.Z + fwd.Z * CFG.hitFwd)
            local rvx, rvz = vel.X - vr.X, vel.Z - vr.Z
            local rv2 = rvx * rvx + rvz * rvz

            if rv2 > CFG.glideMinRelSpeed * CFG.glideMinRelSpeed then
                local tH = math.max(-(rx * rvx + rz * rvz) / rv2, 0) + CFG.passSlack

                if tH < zoneT then zoneT = tH end
            end
        end
    end

    Physics.lastZoneT = zoneT -- snapshotted at release, so swing timing is only learned from clean samples

    local t = if zoneT then math.min(math.max(zoneT, minT), 1) else minT

    -- Filter the contact MOMENT (now + t), not the delay. While the ball falls steadily the moment stays put,
    -- so this adds no lag, but a flipping zoneT or a noisy ball velocity can no longer make the origin jump.
    local now = os.clock()
    local absRaw = now + t
    local dtF = now - Physics.tAbsTime
    local f = Physics.tAbs

    if not f or dtF > 0.3 or math.abs(absRaw - f) > 0.4 then
        f = absRaw
    else
        f += (absRaw - f) * (1 - math.exp(-dtF / CFG.contactSmoothing))
    end

    Physics.tAbs, Physics.tAbsTime = f, now
    t = math.max(f - now, 0)

    return pos + vel * t + Vector3.new(0, -0.5 * g * t * t, 0)
end

------------------------------------------------------------
-- REGISTRY (teams + opponents)
------------------------------------------------------------

Registry.opponents = {} -- name -> { root = BasePart }
Registry.plrs = {}      -- name -> { root = BasePart }

state.opponents = Registry.opponents

do
    local opponents, plrs = Registry.opponents, Registry.plrs
    local netDir = CFG.netDir

    local teamNames = { t1 = {}, t2 = {} } -- name -> slot, refilled in place on every refresh
    local entries = {}                     -- name -> { root = part }, reused so refreshes don't allocate

    local function fillTeam(team, out)
        table.clear(out)

        for slot, name in team:GetAttributes() do
            if name ~= '' then
                out[name] = tonumber(slot)
            end
        end
    end

    local function findTeam(name)
        if teamNames.t1[name] then return 't1' end
        if teamNames.t2[name] then return 't2' end
        return nil
    end

    local function entryFor(name, root)
        local e = entries[name]

        if e then
            e.root = root
        else
            e = { root = root }
            entries[name] = e
        end

        return e
    end

    local function collectPlayersInCourt()
        table.clear(plrs)

        for _, char in refs.alive:GetChildren() do
            if char.Name == player.Name then continue end

            local root = char:FindFirstChild('HumanoidRootPart')

            if root and Court.contains(root.Position) then
                plrs[char.Name] = entryFor(char.Name, root)
            end
        end
    end

    -- private server: no teams, so opponents are whoever is on the other side of the net
    local function pickOpponentsBySide()
        local myRoot = Util.getMyRoot()
        if not myRoot then return end

        local center = Court.center
        local mySide = (myRoot.Position - center):Dot(netDir)

        if math.abs(mySide) <= CFG.sideThreshold then return end

        for name, plr in plrs do
            local side = (plr.root.Position - center):Dot(netDir)

            if math.abs(side) > CFG.sideThreshold and mySide * side < 0 then
                opponents[name] = plr
            end
        end
    end

    -- public server: opponents are the other team
    local function pickOpponentsByTeam()
        local selfTeam = findTeam(player.Name)
        if not selfTeam then return end

        local enemy = if selfTeam == 't1' then teamNames.t2 else teamNames.t1

        for name in enemy do
            local plr = plrs[name]

            if plr then
                opponents[name] = plr
            end
        end
    end

    function Registry.refresh()
        fillTeam(refs.t1, teamNames.t1)
        fillTeam(refs.t2, teamNames.t2)

        local private = next(teamNames.t1) == nil and next(teamNames.t2) == nil

        Court.setPosition(not private)

        table.clear(opponents)
        collectPlayersInCourt()

        if private then
            pickOpponentsBySide()
        else
            pickOpponentsByTeam()
        end
    end

    -- several events can fire in the same frame, so batch them into one refresh
    local queued = false

    function Registry.requestRefresh()
        if queued then return end
        queued = true

        task.defer(function()
            queued = false
            Registry.refresh()
        end)
    end

    function Registry.boot()
        -- public servers: join, leave, team swaps
        refs.t1.AttributeChanged:Connect(Registry.requestRefresh)
        refs.t2.AttributeChanged:Connect(Registry.requestRefresh)

        -- characters spawning, dying, respawning
        refs.alive.ChildAdded:Connect(function(child)
            if child:FindFirstChild('HumanoidRootPart') then
                Registry.requestRefresh()
                return
            end

            local rootConn, remConn
            rootConn = child.ChildAdded:Connect(function(desc)
                if desc.Name == 'HumanoidRootPart' then
                    if rootConn then rootConn:Disconnect() end
                    if remConn then remConn:Disconnect() end
                    Registry.requestRefresh()
                end
            end)

            remConn = child.AncestryChanged:Connect(function()
                if not child:IsDescendantOf(refs.alive) then
                    if rootConn then rootConn:Disconnect() end
                    if remConn then remConn:Disconnect() end
                end
            end)
        end)

        refs.alive.ChildRemoved:Connect(function(child)
            entries[child.Name] = nil
            Registry.requestRefresh()
        end)
        player.CharacterAdded:Connect(Registry.requestRefresh)

        -- positions change constantly (crossing the net, walking out of bounds), so keep a slow safety poll
        task.spawn(function()
            while true do
                Registry.refresh()
                task.wait(CFG.registerInterval)
            end
        end)
    end
end

------------------------------------------------------------
-- BLOCKS (tracking, boxes, collision test)
------------------------------------------------------------

do
    local blocks = {} -- hitbox -> { owner, offset = CFrame?, born, candidate, stableSince }
    local learned = nil -- { offset, size } from the last real block, places early-warning boxes where the hitbox will appear

    -- body frame the hitbox follows: root position + torso (or root) orientation, see CFG.bodyFrame
    local function getBodyCFrame(ownerName)
        local char = refs.alive:FindFirstChild(ownerName)
        local root = char and char:FindFirstChild('HumanoidRootPart')
        if not root then return nil end

        local ref = root

        if CFG.bodyFrame ~= 'root' then
            ref = char:FindFirstChild('Torso') or char:FindFirstChild('UpperTorso') or root
        end

        return CFrame.new(root.Position) * ref.CFrame.Rotation
    end

    Blocks.getBodyCFrame = getBodyCFrame

    -- false while the hitbox is still at the world origin or nowhere near its owner
    local function validPlacement(hitbox, bodyCF)
        local p = hitbox.Position

        if p.Magnitude < 1 then return false end

        return bodyCF == nil or (p - bodyCF.Position).Magnitude <= CFG.maxBlockOffset
    end

    local function register(hitbox, playerValue)
        if hitbox.Parent ~= refs.hitboxes then return end

        local owner = playerValue.Value
        if not owner then return end

        if CFG.fixedOffset then
            learned = { offset = CFG.fixedOffset, size = hitbox.Size }
        end

        -- the offset is captured later, once the hitbox has actually snapped onto its owner
        blocks[hitbox] = {
            owner = owner.Name,
            offset = CFG.fixedOffset,
            born = os.clock(),
            candidate = nil,
            stableSince = nil,
        }
    end

    local function trackBlock(hitbox)
        if not hitbox:IsA('BasePart') then return end

        local done = false
        local childConn, pvConn, ancConn

        local function cleanup()
            if done then return end
            done = true
            if childConn then childConn:Disconnect() childConn = nil end
            if pvConn then pvConn:Disconnect() pvConn = nil end
            if ancConn then ancConn:Disconnect() ancConn = nil end
        end

        local function tryRegister()
            if done or hitbox.Parent ~= refs.hitboxes then
                cleanup()
                return
            end

            local blockValue = hitbox:FindFirstChild('BlockValue')
            local playerValue = hitbox:FindFirstChild('Player')

            if blockValue and playerValue and playerValue:IsA('ObjectValue') and playerValue.Value then
                cleanup()
                register(hitbox, playerValue)
                return true
            end

            if playerValue and playerValue:IsA('ObjectValue') and not pvConn then
                pvConn = playerValue:GetPropertyChangedSignal('Value'):Connect(tryRegister)
            end

            return false
        end

        if tryRegister() then return end

        childConn = hitbox.ChildAdded:Connect(function(child)
            if child.Name == 'BlockValue' or child.Name == 'Player' then
                tryRegister()
            end
        end)

        ancConn = hitbox.AncestryChanged:Connect(function()
            if hitbox.Parent ~= refs.hitboxes then
                cleanup()
            end
        end)

        task.delay(1.0, cleanup)
    end

    local function resolveOffset(hitbox, info, bodyCF, now)
        if info.offset then return end

        if validPlacement(hitbox, bodyCF) then
            local cand = bodyCF:ToObjectSpace(hitbox.CFrame)

            if not info.candidate or (cand.Position - info.candidate.Position).Magnitude > 0.25 then
                info.stableSince = now
            end

            info.candidate = cand

            if now - info.stableSince >= CFG.offsetSettle then
                info.offset = cand

                if not info.noLearn then learned = { offset = cand, size = hitbox.Size } end

                return
            end
        else
            info.candidate = nil
        end

        -- never settled: after a short time take the latest sane candidate instead of waiting forever
        if info.candidate and now - info.born > 0.4 then
            info.offset = info.candidate

            if not info.noLearn then learned = { offset = info.candidate, size = hitbox.Size } end
        end
    end

    Blocks.resolveOffset = resolveOffset

    function Blocks.isTracked(hitbox)
        return blocks[hitbox] ~= nil
    end

        -- the opponent's motion as a box sees it: lateral velocity and acceleration always, vertical only while airborne
    local function motionOf(m)
        if not m then return Vector3.zero, 0, 0, 0 end

        local vx, vz = m.vx, m.vz
        local ax, az = m.ax or 0, m.az or 0

        if vx * vx + vz * vz < 2.25 then vx, vz = 0, 0 end   -- under 1.5 studs/s is jitter
        if ax * ax + az * az < 64 then ax, az = 0, 0 end     -- under 8 studs/s^2 is noise

        if m.isAirborne then
            return Vector3.new(vx, m.vy, vz), CFG.jumpGravity, ax, az
        end

        return Vector3.new(vx, 0, vz), 0, ax, az
    end

    local function makeBox(kind, owner, hitbox, cf, half, rise, m, bodyCF, off)
        local vel, gravity, ax, az = motionOf(m)
        local lateral = math.sqrt(vel.X * vel.X + vel.Z * vel.Z)
        local accel = math.sqrt(ax * ax + az * az)
        local T = CFG.maxPredictTime
        local lateralReach = math.min(lateral * T + 0.5 * accel * T * T, CFG.maxLateralShift)

        -- tilt: only for boxes that hang off the body frame (the replicated-hitbox fallback has nothing to rotate about)
        local omega = if m and m.omega and bodyCF and off then m.omega else Vector3.zero
        local omegaMag = omega.Magnitude
        local spin = omegaMag > 0
        local offLen = if off then off.Position.Magnitude else 0
        local tiltReach = offLen * math.min(omegaMag * T, CFG.maxTiltAngle)

        local minDy = -math.huge

        if m and m.isAirborne and m.restY then
            minDy = m.restY - m.pos.Y -- they can't fall below where they were standing
        end

        return {
            kind = kind,
            soft = kind == 'early',
            owner = owner,
            hitbox = hitbox,
            cf = cf,
            inv = cf:Inverse(),
            rot = cf.Rotation,
            half = half, -- real half size, no padding
            rise = rise,
            -- how far from the box centre the ball can be and still matter (touching, or inside the soft range)
            reach = half.Magnitude + rise + CFG.ballRadius + CFG.hardMargin + CFG.softRange + lateralReach + tiltReach,
            vel = vel,
            ax = ax,
            az = az,
            gravity = gravity,
            minDy = minDy,
            bpos = bodyCF and bodyCF.Position,
            brot = bodyCF and bodyCF.Rotation,
            off = off,
            omegaMag = omegaMag,
            omegaAxis = if spin then omega / omegaMag else Vector3.yAxis,
            spin = spin,
            moving = lateral > 0 or accel > 0 or vel.Y ~= 0 or gravity ~= 0 or spin,
            maxSpeed = lateral + accel * T + math.abs(vel.Y) + gravity * T + omegaMag * (offLen + half.Magnitude),
        }
    end

    -- Boxes a shot must avoid, cached for the frame.
    --   block = real hitbox (hard)   body = airborne opponent (hard)   early = rising, no hitbox yet (soft)
    local cache = { frame = -1, boxes = {}, count = 0 }

    function Blocks.getBoxes()
        if cache.frame == frame then
            return cache.boxes, cache.count
        end

        local boxes, count, early = {}, 0, 0
        local opponents = Registry.opponents
        local motion = Motion.data
        local now = os.clock()
        local hasBlock = {} -- owner -> true once a real hitbox exists

        for hitbox, info in blocks do
            if hitbox.Parent == nil or not opponents[info.owner] then continue end

            hasBlock[info.owner] = true

            local bodyCF = getBodyCFrame(info.owner)

            if bodyCF then
                resolveOffset(hitbox, info, bodyCF, now)
            end

            local cf

            if bodyCF and info.offset then
                cf = bodyCF * info.offset
            elseif validPlacement(hitbox, bodyCF) then
                cf = hitbox.CFrame -- offset not captured yet, use the replicated hitbox meanwhile
            else
                continue -- not placed yet, its position is garbage
            end

            count += 1

            local useBody = bodyCF ~= nil and info.offset ~= nil

            boxes[#boxes + 1] = makeBox('block', info.owner, hitbox, cf, hitbox.Size / 2, CFG.blockRise,
                motion[info.owner], if useBody then bodyCF else nil, if useBody then info.offset else nil)
        end

        -- airborne opponent bodies
        for name in opponents do
            local m = motion[name]
            if not m or not m.isAirborne then continue end

            local bodyCF = getBodyCFrame(name)
            if not bodyCF then continue end

            boxes[#boxes + 1] = makeBox('body', name, nil, bodyCF, CFG.bodyHalf, CFG.bodyRise, m, bodyCF, CFrame.identity)
        end

        -- early warning: rising opponents whose block hitbox has not spawned yet (soft, score penalty only)
        for name in opponents do
            local m = motion[name]
            if not m or not m.rising or hasBlock[name] then continue end

            local bodyCF = getBodyCFrame(name)
            if not bodyCF then continue end

            -- this player's own last block if we have one, otherwise the last block anyone threw
            local prof = Store.profile(name, 'lastBlock')
            local size, offset

            if prof and prof.size and prof.offset then
                size, offset = prof.size, prof.offset
            elseif learned then
                size, offset = learned.size, learned.offset
            end

            local cf, half

            if size then
                cf = bodyCF * offset
                half = size / 2 + CFG.earlyPad
            else
                cf = bodyCF
                half = CFG.earlyFallbackHalf
            end

            early += 1

            boxes[#boxes + 1] = makeBox('early', name, nil, cf, half, CFG.blockRise, m, bodyCF, if size then offset else CFrame.identity)
        end

        cache.frame, cache.boxes, cache.count = frame, boxes, count
        state.blockCount = count
        state.earlyCount = early

        return boxes, count
    end

    -- how far an axis moves in `t` seconds with a velocity and a (smoothed) acceleration, never reversing past a stop
    local function axisShift(v, a, t)
        if a * v < 0 then
            local tStop = -v / a

            if t > tStop then
                return v * tStop + 0.5 * a * tStop * tStop
            end
        end

        return v * t + 0.5 * a * t * t
    end

    -- where a box will be `t` seconds from now, as a world-space offset (dx, dy, dz). No allocation, it is in the hot loop.
    function Blocks.predicted(box, t)
        if not box.moving then return 0, 0, 0 end

        if t > CFG.maxPredictTime then
            t = CFG.maxPredictTime
        elseif t < 0 then
            t = 0
        end

        local vel = box.vel
        local dx, dz = axisShift(vel.X, box.ax, t), axisShift(vel.Z, box.az, t)
        local lat = math.sqrt(dx * dx + dz * dz)

        if lat > CFG.maxLateralShift then
            local sc = CFG.maxLateralShift / lat
            dx, dz = dx * sc, dz * sc
        end

        local dy = vel.Y * t - 0.5 * box.gravity * t * t

        if dy < box.minDy then dy = box.minDy end

        return dx, dy, dz
    end

    -- full predicted CFrame of a moving box `t` seconds from now: position AND tilt
    function Blocks.predictedFrame(box, t)
        local dx, dy, dz = Blocks.predicted(box, t)

        if not box.spin then
            return box.cf + Vector3.new(dx, dy, dz)
        end

        if t > CFG.maxPredictTime then
            t = CFG.maxPredictTime
        elseif t < 0 then
            t = 0
        end

        local rot = CFrame.fromAxisAngle(box.omegaAxis, math.min(box.omegaMag * t, CFG.maxTiltAngle)) * box.brot
        local bp = box.bpos

        return CFrame.new(bp.X + dx, bp.Y + dy, bp.Z + dz) * rot * box.off
    end

    local HUGE = math.huge

    -- distance from a box-local point to the box surface (negative inside) and the local direction away from it.
    -- The box reaches `riseHalf * 2` above its top, so it is treated as a taller box centred a bit higher.
    local function boxGap(rel, hx, hy, hz, riseHalf)
        local ry = rel.Y - riseHalf
        local qx = math.abs(rel.X) - hx
        local qy = math.abs(ry) - (hy + riseHalf)
        local qz = math.abs(rel.Z) - hz

        local ox = if qx > 0 then qx else 0
        local oy = if qy > 0 then qy else 0
        local oz = if qz > 0 then qz else 0
        local outside = math.sqrt(ox * ox + oy * oy + oz * oz)

        if outside <= 0 then
            return math.max(qx, qy, qz), 0, 0, 0 -- inside: depth is the nearest face
        end

        return outside,
            (if rel.X < 0 then -ox else ox) / outside,
            (if ry < 0 then -oy else oy) / outside,
            (if rel.Z < 0 then -oz else oz) / outside
    end

    -- 1 right at the hard clearance, fading to 0 at the edge of the soft range
    local function closeness(gap)
        local x = 1 - (gap - CFG.hardMargin) / CFG.softRange

        return if x > 0 then x * x else 0
    end

    local active, actLo, actHi = {}, {}, {} -- reused between calls, no allocation per shot

    -- Sweeps the ball (a sphere) along one shot against the boxes' real oriented bounds.
    -- Returns hard, soft, proximity:
    --   hard      the ball would touch a block/body box, or wedge through a seam between two (reject the shot)
    --   soft      it grazes an early-warning box
    --   proximity how close it skims the real boxes, 0 = clear, around 1 = right at the hard clearance
    function Blocks.sweep(boxes, origin, u, d, tanA, k, flightSpeed, lead)
        local ox, oy, oz = origin.X, origin.Y, origin.Z
        local ux, uz = u.X, u.Z

        -- 1. which boxes can matter for this shot at all, and over which stretch of it
        local n, hardCount = 0, 0
        local sStart, sEnd = HUGE, -HUGE
        local fastest = 0

        for _, box in boxes do
            local reach = box.reach
            local c = box.cf.Position
            local tx, tz = c.X - ox, c.Z - oz
            local sBox = tx * ux + tz * uz

            if sBox + reach < 0 or sBox - reach > d then continue end

            local lx, lz = tx - ux * sBox, tz - uz * sBox

            if lx * lx + lz * lz > reach * reach then continue end

            n += 1
            active[n] = box
            actLo[n] = math.max(0, sBox - reach)
            actHi[n] = math.min(d, sBox + reach)

            if actLo[n] < sStart then sStart = actLo[n] end
            if actHi[n] > sEnd then sEnd = actHi[n] end
            if box.maxSpeed > fastest then fastest = box.maxSpeed end
            if not box.soft then hardCount += 1 end
        end

        if n == 0 then return false, false, 0 end

        -- 2. how fast a gap can shrink per stud of s: path length per stud + box speed per stud.
        -- That bound is what makes the big steps below safe (sphere tracing).
        local maxSlope = math.max(math.abs(tanA), math.abs(tanA - 2 * k * d))
        local L = math.sqrt(1 + maxSlope * maxSlope) + fastest / flightSpeed

        local R = CFG.ballRadius
        local hardMargin, softRange = CFG.hardMargin, CFG.softRange
        local seamMargin, minStep = CFG.seamMargin, CFG.minSweepStep

        local softHit, maxProx = false, 0
        local s = sStart
        local steps = 0

        while s <= sEnd and steps < CFG.maxSweepSteps do
            steps += 1

            local px, py, pz = ox + ux * s, oy + s * tanA - k * s * s, oz + uz * s
            local t = s / flightSpeed + lead

            local nearest = HUGE        -- smallest gap to any evaluated box, drives the step size
            local g1, g2 = HUGE, HUGE   -- two smallest gaps among the hard boxes
            local n1, n2 = nil, nil     -- their world-space surface normals
            local nextStart = HUGE      -- start of the next box window we have not entered yet

            for i = 1, n do
                if actLo[i] > s then
                    if actLo[i] < nextStart then nextStart = actLo[i] end
                    continue
                end

                if actHi[i] < s then continue end

                local box = active[i]
                local half = box.half
                local rel, rotT

                if box.spin then
                    -- tilting box: rebuild its frame at the arrival time
                    local cfT = Blocks.predictedFrame(box, t)

                    rel, rotT = cfT:PointToObjectSpace(Vector3.new(px, py, pz)), cfT.Rotation
                else
                    local dx, dy, dz = Blocks.predicted(box, t)

                    rel, rotT = box.inv * Vector3.new(px - dx, py - dy, pz - dz), box.rot
                end

                local sd, nx, ny, nz = boxGap(rel, half.X, half.Y, half.Z, box.rise * 0.5)

                local gap = sd - R -- distance between the ball surface and the box surface

                if gap < nearest then nearest = gap end

                if box.soft then
                    if gap < hardMargin then softHit = true end
                    continue
                end

                if gap < hardMargin then
                    return true, softHit, 0 -- the ball would touch it
                end

                if gap < g2 then
                    -- the world normal only matters for seam detection, so only build it when two hard boxes exist
                    local wn = if hardCount > 1 then rotT * Vector3.new(nx, ny, nz) else nil

                    if gap < g1 then
                        g2, n2 = g1, n1
                        g1, n1 = gap, wn
                    else
                        g2, n2 = gap, wn
                    end
                end
            end

            if g1 < HUGE then
                local prox = closeness(g1)

                -- two surfaces closing in from opposite sides = a seam. g1 + g2 is the slack the ball has between them.
                if g2 < HUGE and n1 and n2 and n1:Dot(n2) < -0.2 then
                    if g1 + g2 < seamMargin then
                        return true, softHit, 0
                    end

                    prox += closeness(g2)
                end

                if prox > maxProx then maxProx = prox end
            end

            if nearest == HUGE then
                -- nothing in range here: go straight to the next box's window
                if nextStart == HUGE then break end

                s = nextStart
            else
                local free = nearest - hardMargin
                local jump

                if free > softRange then
                    jump = (free - softRange) / L        -- fly to the edge of the soft range
                else
                    jump = math.max(free, 0) * 0.5 / L   -- inside it: finer steps to find the closest approach
                end

                s = math.min(s + math.max(jump, minStep), nextStart)
            end
        end

        return false, softHit, maxProx
    end

    -- when the ball reaches this box (with latency lead), shared by the collision test and the debug visuals
    function Blocks.arrivalT(box, origin, u, d, flightSpeed, lead)
        local p = box.cf.Position
        local sBox = math.clamp((p.X - origin.X) * u.X + (p.Z - origin.Z) * u.Z, 0, d)

        return lead + sBox / flightSpeed
    end

    function Blocks.boot()
        for _, hitbox in refs.hitboxes:GetChildren() do
            trackBlock(hitbox)
        end

        refs.hitboxes.ChildAdded:Connect(trackBlock)

        refs.hitboxes.ChildRemoved:Connect(function(removed)
            blocks[removed] = nil
        end)
    end
end

------------------------------------------------------------
-- STORE (per-player hitbox profiles that outlive the hitbox parts, receive zones, launch velocity recorder)
------------------------------------------------------------

Store.players = playerHitboxStore
Store.live = {} -- hitbox part -> { owner, kind }, only parts that currently exist

do
    local KINDS = { 'lastBlock', 'lastReceive', 'lastDive', 'lastSet' }

    local function entryFor(name)
        local e = playerHitboxStore[name]

        if not e then
            e = {}

            for _, kind in KINDS do
                e[kind] = { size = nil, offset = nil, part = nil, updated = nil, count = 0 }
            end

            playerHitboxStore[name] = e
        end

        return e
    end

    -- a player's profile of one kind ('lastBlock' ...), nil if we never saw that player
    function Store.profile(name, kind)
        local e = playerHitboxStore[name]
        return e and e[kind]
    end

    -- which profile a hitbox belongs to. BlockValue is the one marker we know, the rest comes from CFG.hitboxKinds
    function Store.classify(hitbox)
        if hitbox:FindFirstChild('BlockValue') then return 'lastBlock' end

        local nameLower = hitbox.Name:lower()

        for kind, words in CFG.hitboxKinds do
            for _, word in words do
                local w = word:lower()

                if nameLower:sub(1, #w) == w then return kind end

                for _, child in hitbox:GetChildren() do
                    if child.Name:lower() == w then return kind end
                end
            end
        end

        return nil
    end

    local seenUnclassified = {}

    local function describeHitbox(hitbox)
        local kids = {}

        for _, c in hitbox:GetChildren() do
            kids[#kids + 1] = c.Name .. ':' .. c.ClassName
        end

        return string.format(
            '%s (%s) size %.1f x %.1f x %.1f, children [%s]',
            hitbox.Name, hitbox.ClassName, hitbox.Size.X, hitbox.Size.Y, hitbox.Size.Z, table.concat(kids, ', ')
        )
    end

    -- Everything that happens to a new hitbox. Runs in its own thread so it can wait without blocking the event.
    local function capture(hitbox)
        if not hitbox:IsA('BasePart') then return end

        local done = false
        local ownerName, kind, watching
        local childConn, pvConn, ancConn

        local function cleanupListeners()
            if childConn then childConn:Disconnect() childConn = nil end
            if pvConn then pvConn:Disconnect() pvConn = nil end
            if ancConn then ancConn:Disconnect() ancConn = nil end
        end

        local function finishCapture()
            if done then return end
            done = true
            cleanupListeners()

            if not ownerName or not kind then
                if hitbox.Parent == refs.hitboxes then
                    local kids = {}

                    for _, c in hitbox:GetChildren() do
                        kids[#kids + 1] = c.Name .. ':' .. c.ClassName
                    end

                    table.sort(kids)

                    local sig = hitbox.Name .. '|' .. table.concat(kids, ',')

                    if not seenUnclassified[sig] then
                        seenUnclassified[sig] = true
                        print('STORE | unclassified hitbox from ' .. tostring(ownerName) .. ': ' .. describeHitbox(hitbox))
                    end
                end

                return
            end

            local profile = entryFor(ownerName)[kind]
            profile.size = hitbox.Size
            profile.count += 1

            if hitbox.Parent ~= refs.hitboxes then return end

            profile.part = hitbox
            Store.live[hitbox] = { owner = ownerName, kind = kind }

            -- short offset check without spawning a second loop thread: check now and once more if needed
            local info = { born = os.clock(), noLearn = true }
            local bodyCF = Blocks.getBodyCFrame(ownerName)

            if bodyCF then
                Blocks.resolveOffset(hitbox, info, bodyCF, os.clock())
            end

            if not info.offset and hitbox.Parent == refs.hitboxes then
                task.delay(CFG.offsetSettle + 0.02, function()
                    if hitbox.Parent ~= refs.hitboxes then return end
                    local cf2 = Blocks.getBodyCFrame(ownerName)
                    if cf2 then
                        Blocks.resolveOffset(hitbox, info, cf2, os.clock())
                    end

                    local finalOffset = info.offset
                    if not finalOffset then
                        local cfNow = Blocks.getBodyCFrame(ownerName)
                        if cfNow and (hitbox.Position - cfNow.Position).Magnitude <= CFG.maxBlockOffset and hitbox.Position.Magnitude >= 1 then
                            finalOffset = cfNow:ToObjectSpace(hitbox.CFrame)
                        end
                    end

                    if finalOffset then
                        local p = finalOffset.Position
                        profile.offset = finalOffset
                        profile.size = hitbox.Size
                        profile.updated = os.clock()

                        print(string.format(
                            'STORE | %s %s: size %.1f x %.1f x %.1f, offset %+.1f %+.1f %+.1f (capture %d)',
                            ownerName, kind, profile.size.X, profile.size.Y, profile.size.Z, p.X, p.Y, p.Z, profile.count
                        ))
                    end
                end)
            elseif info.offset then
                local p = info.offset.Position
                profile.offset = info.offset
                profile.size = hitbox.Size
                profile.updated = os.clock()

                print(string.format(
                    'STORE | %s %s: size %.1f x %.1f x %.1f, offset %+.1f %+.1f %+.1f (capture %d)',
                    ownerName, kind, profile.size.X, profile.size.Y, profile.size.Z, p.X, p.Y, p.Z, profile.count
                ))
            end
        end

        local function inspect()
            if done or hitbox.Parent ~= refs.hitboxes then
                finishCapture()
                return
            end

            local pv = hitbox:FindFirstChild('Player')
            local owner = pv and pv:IsA('ObjectValue') and pv.Value

            if owner then
                ownerName = owner.Name

                if ownerName == player.Name and not watching then
                    watching = true
                    Store.watchVelocity(hitbox)
                end

                kind = Store.classify(hitbox)
                if kind then
                    finishCapture()
                    return
                end
            elseif pv and pv:IsA('ObjectValue') and not pvConn then
                pvConn = pv:GetPropertyChangedSignal('Value'):Connect(inspect)
            end
        end

        inspect()
        if done then return end

        childConn = hitbox.ChildAdded:Connect(inspect)
        ancConn = hitbox.AncestryChanged:Connect(function()
            if hitbox.Parent ~= refs.hitboxes then
                finishCapture()
            end
        end)

        task.delay(1.0, finishCapture)
    end

    function Store.boot()
        for _, hitbox in refs.hitboxes:GetChildren() do
            task.spawn(capture, hitbox)
        end

        refs.hitboxes.ChildAdded:Connect(function(hitbox)
            task.spawn(capture, hitbox)
        end)

        refs.hitboxes.ChildRemoved:Connect(function(removed)
            local live = Store.live[removed]
            if not live then return end

            Store.live[removed] = nil

            local profile = Store.profile(live.owner, live.kind)

            -- only the live part reference goes, the size and offset stay for next time
            if profile and profile.part == removed then
                profile.part = nil
            end
        end)
    end

    -- Receive hitboxes of the opponents on the court, built once per spot search.
    -- No captured profile yet: about twice their model size around the body.
    function Store.receiveZones()
        local zones = {}

        for name, opp in Registry.opponents do
            if not Court.contains(opp.root.Position) then continue end

            local bodyCF = Blocks.getBodyCFrame(name)
            if not bodyCF then continue end

            local prof = Store.profile(name, 'lastReceive')
            local size, offset

            if prof and prof.size then
                size, offset = prof.size, prof.offset or CFrame.identity
            else
                local char = refs.alive:FindFirstChild(name)
                local extents = if char and char:IsA('Model') then char:GetExtentsSize() else Vector3.new(4, 6, 4)

                size, offset = extents * CFG.receiveFallbackScale, CFrame.identity
            end

            local cf = bodyCF * offset
            local m = Motion.data[name]
            local vx, vz = if m then m.vx else 0, if m then m.vz else 0

            if vx * vx + vz * vz < 2.25 then vx, vz = 0, 0 end

            zones[#zones + 1] = { inv = cf:Inverse(), hx = size.X / 2, hz = size.Z / 2, vx = vx, vz = vz }
        end

        return zones
    end

    -- Soft score penalty for landing in or near a receive hitbox. Footprint only (the ball lands on the floor).
    -- `t` is the flight time, the zone is moved by the opponent's lateral velocity over it, clamped like blockers.
    function Store.receivePenalty(zones, spot, t)
        local worst = 0
        local tt = math.clamp(t, 0, CFG.maxPredictTime)
        local range = CFG.receiveRange

        for _, z in zones do
            local sx, sz = z.vx * tt, z.vz * tt
            local lat = math.sqrt(sx * sx + sz * sz)

            if lat > CFG.maxLateralShift then
                local sc = CFG.maxLateralShift / lat
                sx, sz = sx * sc, sz * sc
            end

            local rel = z.inv * Vector3.new(spot.X - sx, spot.Y, spot.Z - sz)
            local qx, qz = math.abs(rel.X) - z.hx, math.abs(rel.Z) - z.hz
            local w

            if qx <= 0 and qz <= 0 then
                w = 1 -- inside the receive hitbox
            else
                local ox, oz = math.max(qx, 0), math.max(qz, 0)
                local x = 1 - math.sqrt(ox * ox + oz * oz) / range

                w = if x > 0 then x * x else 0
            end

            if w > worst then worst = w end
        end

        return worst * CFG.receivePenalty
    end

    -- launch velocity recorder: my own hitbox carries a velocity value, keep the first and last value it showed
    local launchRecords = {}

    function Store.watchVelocity(hitbox)
        local inst
        for _, child in hitbox:GetChildren() do
            if child:IsA('ValueBase') and child.Name:lower():find('velocity', 1, true) then
                inst = child
                break
            end
        end

        local rec = { name = hitbox.Name, born = os.clock(), changes = 0 }
        local valConn, childConn, ancConn

        local function sample()
            if not inst then return end
            local v = inst.Value
            if typeof(v) ~= 'Vector3' then return end

            local now = os.clock()
            if not rec.first then
                rec.first, rec.firstT = v, now
            elseif v ~= rec.last then
                rec.changes += 1
            end
            rec.last, rec.lastT = v, now
        end

        local function bindValue(vb)
            inst = vb
            rec.name = vb.Name
            sample()
            valConn = vb:GetPropertyChangedSignal('Value'):Connect(sample)
        end

        local function cleanup()
            if not rec.died then
                rec.died = os.clock()
            end
            if valConn then valConn:Disconnect() valConn = nil end
            if childConn then childConn:Disconnect() childConn = nil end
            if ancConn then ancConn:Disconnect() ancConn = nil end
        end

        if inst then
            bindValue(inst)
        else
            childConn = hitbox.ChildAdded:Connect(function(child)
                if not inst and child:IsA('ValueBase') and child.Name:lower():find('velocity', 1, true) then
                    if childConn then childConn:Disconnect() childConn = nil end
                    bindValue(child)
                end
            end)
        end

        if hitbox.Parent ~= refs.hitboxes then
            cleanup()
        else
            ancConn = hitbox.AncestryChanged:Connect(function()
                if hitbox.Parent ~= refs.hitboxes then
                    cleanup()
                end
            end)

            task.delay(0.6, function()
                if not inst and hitbox.Parent == refs.hitboxes then
                    cleanup()
                end
            end)
        end

        table.insert(launchRecords, rec)
        if #launchRecords > 8 then table.remove(launchRecords, 1) end
    end

    local cmp = { n = 0, both = 0, missing = 0, hitVec = 0, hitAng = 0, calcVec = 0, calcAng = 0 }

    local function fmt(v)
        local speed = v.Magnitude

        if speed < 0.01 then return 'zero' end

        return string.format(
            'spd %.1f pitch %+.1f yaw %.0f',
            speed, math.deg(math.asin(math.clamp(v.Y / speed, -1, 1))), math.deg(math.atan2(v.X, v.Z))
        )
    end

    local function angleBetween(a, b)
        local ma, mb = a.Magnitude, b.Magnitude

        if ma < 0.01 or mb < 0.01 then return 0 end

        return math.deg(math.acos(math.clamp(a:Dot(b) / (ma * mb), -1, 1)))
    end

    -- Called when one of our aimed spikes gets hit. Compares the calculated launch velocity (aim direction * speed)
    -- and the hitbox's recorded velocity with what the ball actually launched at.
    function Store.compareLaunch(pred, actual)
        local now = os.clock()
        -- the spike's hitbox is the one born closest to the release, not just the newest one
        local rec, bestGap = nil, 1

        for _, r in launchRecords do
            local gap = math.abs(r.born - Calibration.releaseTime)

            if gap < bestGap then
                bestGap, rec = gap, r
            end
        end

        local calc = pred.dir * pred.speed
        local calcVec, calcAng = (calc - actual).Magnitude, angleBetween(calc, actual)

        cmp.n += 1

        if not rec or not rec.last then
            local newest = launchRecords[#launchRecords]
            cmp.missing += 1

            print(string.format(
                'VELCMP | no hitbox velocity recorded (records kept %d, newest %s) | actual %s | calculated %s (off %.1f vel, %.1f deg) | hitbox value missing %d of %d',
                #launchRecords,
                if newest then string.format('%.2fs old, has value: %s', now - newest.born, tostring(newest.last ~= nil)) else 'none',
                fmt(actual), fmt(calc), calcVec, calcAng, cmp.missing, cmp.n
            ))

            return
        end

        local hit = rec.last
        local hitVec, hitAng = (hit - actual).Magnitude, angleBetween(hit, actual)

        cmp.both += 1
        cmp.hitVec += hitVec
        cmp.hitAng += hitAng
        cmp.calcVec += calcVec
        cmp.calcAng += calcAng

        print(string.format(
            'VELCMP | charge %s | actual %s | hitbox %s (off %.1f vel, %.1f deg) | calculated %s (off %.1f vel, %.1f deg) | '
                .. 'actual/hitbox speed %.3f | hitbox value: %s, changed %d times, first seen %.3fs before this, lived %s',
            tostring(pred.charge and math.floor(pred.charge + 0.5)),
            fmt(actual), fmt(hit), hitVec, hitAng, fmt(calc), calcVec, calcAng,
            actual.Magnitude / math.max(hit.Magnitude, 0.01),
            rec.name, rec.changes, now - rec.firstT,
            if rec.died then string.format('%.3fs', rec.died - rec.born) else 'still alive'
        ))

        print(string.format(
            'VELCMP | running over %d: hitbox avg %.1f vel / %.1f deg, calculated avg %.1f vel / %.1f deg | hitbox value missing %d of %d',
            cmp.both, cmp.hitVec / cmp.both, cmp.hitAng / cmp.both,
            cmp.calcVec / cmp.both, cmp.calcAng / cmp.both, cmp.missing, cmp.n
        ))
    end
end

------------------------------------------------------------
-- BALL (meter, charge state, ball lookup)
------------------------------------------------------------

Ball.meter = nil
Ball.lastCharge = 0
Ball.charging = false

do
    local function bindMeter(char)
        Ball.meter = char:WaitForChild('SpikeChargeMeter', 10)
    end

    function Ball.boot()
        local startChar = refs.alive:FindFirstChild(player.Name)

        if startChar then
            task.spawn(bindMeter, startChar)
        end

        refs.alive.ChildAdded:Connect(function(child)
            if child.Name == player.Name then
                bindMeter(child)
            end
        end)
    end

    function Ball.getCharge()
        local m = Ball.meter
        return if m then math.clamp(m.Value, 0, 100) else 0
    end

    function Ball.getHitSpeed(charge)
        local t = math.clamp(charge, 0, 100) / 100

        return CFG.minSpeed + (Calibration.max - CFG.minSpeed) * t
    end

    -- on while the meter rises, off when it drops (the swing)
    function Ball.updateCharging(charge)
        if charge <= 0 or charge < Ball.lastCharge then
            if Ball.charging then
                local myRoot = Util.getMyRoot()
                -- state.active still holds LAST frame's value here: only snapshot an aim the camera was following
                Calibration.onRelease(Ball.lastCharge, if state.active then {
                    pitch = state.pitch,
                    speed = state.speed,
                    origin = state.origin,
                    dir = state.dir,
                    spot = state.spot,
                    rawPos = state.rawPos,
                    ballVel = state.ballVel,
                    charge = Ball.lastCharge,
                    zoneT = state.zoneT,
                    myVel = myRoot and myRoot.AssemblyLinearVelocity,
                } else nil)
            end

            Ball.charging = false
        elseif charge > Ball.lastCharge then
            Ball.charging = true
        end

        Ball.lastCharge = charge
    end

    -- is this position on my half of the court (same side of the net as me)
    function Ball.onMySide(pos)
        local myRoot = Util.getMyRoot()
        if not myRoot then return false end

        local mySide = (myRoot.Position - Court.center):Dot(CFG.netDir)
        local ballSide = (pos - Court.center):Dot(CFG.netDir)

        return mySide * ballSide > 0
    end

    -- my nearest in-court ball, or the nearest in-court ball if none are mine. Returns position, velocity.
    -- sideOnly = ignore balls on the other side of the net
    function Ball.getBallPosition(sideOnly)
        local myRoot = Util.getMyRoot()
        if not myRoot then return nil end

        local myPos = myRoot.Position

        local ownedPos, ownedVel, ownedDist = nil, nil, math.huge
        local nearPos, nearVel, nearDist = nil, nil, math.huge

        for _, ball in refs.balls:GetChildren() do
            local pos = Util.getBallVector(ball, 'position')

            if not pos or not Court.contains(pos) then continue end
            if sideOnly and not Ball.onMySide(pos) then continue end

            local vel = Util.getBallVector(ball, 'velocity') or Vector3.zero
            local dist = (pos - myPos).Magnitude

            if Ball.isMine(ball) and dist < ownedDist then
                ownedDist, ownedPos, ownedVel = dist, pos, vel
            elseif dist < nearDist then
                nearDist, nearPos, nearVel = dist, pos, vel
            end
        end

        if ownedPos then return ownedPos, ownedVel end

        return nearPos, nearVel
    end

    local function ownerName(ball)
        local ownerValue = ball:FindFirstChild('Player')

        if ownerValue and ownerValue:IsA('ObjectValue') then
            local owner = ownerValue.Value
            return owner and owner.Name
        end

        return nil
    end

    function Ball.isMine(ball)
        return ownerName(ball) == player.Name
    end

    -- true if the ball is currently owned by someone else
    function Ball.isOthers(ball)
        local name = ownerName(ball)
        return name ~= nil and name ~= player.Name
    end
end

------------------------------------------------------------
-- CALIBRATION (learned max spike speed)
------------------------------------------------------------

-- this table is the state, other sections read max / known / swing / pred from it
Calibration.max = CFG.maxSpeed -- placeholder until the first real spike of a build
Calibration.known = false
Calibration.swing = CFG.swingTime
Calibration.swingSamples = {}
Calibration.releaseCharge = 0
Calibration.releaseTime = -math.huge
Calibration.pred = nil
Calibration.hitUp = CFG.hitUp -- contact height above my root, learned from clean spikes
Calibration.hitUpSamples = {}

do
    local cc = CFG.calib

    local pending = nil -- an estimate that differs from the current max, waiting for a second matching spike
    local lastVel = setmetatable({}, { __mode = 'k' })
    local lastPos = setmetatable({}, { __mode = 'k' })

    -- swing time and hit height can differ per build, so they start over with the max speed
    function Calibration.forgetTiming()
        Calibration.swing = CFG.swingTime
        table.clear(Calibration.swingSamples)
        Calibration.hitUp = CFG.hitUp
        table.clear(Calibration.hitUpSamples)
    end

    function Calibration.reset(reason)
        Calibration.known = false
        Calibration.max = CFG.maxSpeed
        Calibration.releaseCharge = 0
        pending = nil
        Calibration.forgetTiming()

        print('Spike max reset (' .. reason .. ') - hit one near-full-charge spike to recalibrate')
    end

    -- called by Ball when the meter drops: `charge` is what the swing was released at
    function Calibration.onRelease(charge, snapshot)
        Calibration.pred = snapshot
        Calibration.releaseCharge = charge
        Calibration.releaseTime = os.clock()
    end

    local function update()
        local myRoot = Util.getMyRoot()
        local age = os.clock() - Calibration.releaseTime

        -- the first measurement needs a near-full charge, because speed is not perfectly linear in charge
        local minCharge = if Calibration.known then cc.minCharge else cc.firstMinCharge

        local listening = myRoot ~= nil
            and Calibration.releaseCharge >= minCharge
            and age <= cc.window + player:GetNetworkPing()

        for _, ball in refs.balls:GetChildren() do
            local vel = Util.getBallVector(ball, 'velocity')
            local pos = Util.getBallVector(ball, 'position')
            if not vel or not pos then continue end

            local prev, prevPos = lastVel[ball], lastPos[ball]
            lastVel[ball], lastPos[ball] = vel, pos

            if not listening or not prev or not prevPos then continue end
            if (vel - prev).Magnitude < cc.jump then continue end
            if Ball.isOthers(ball) then continue end
            if (pos - myRoot.Position).Magnitude > cc.range then continue end

            local t = Calibration.releaseCharge / 100
            local launchVel = Probe.launchVelocity(prevPos, prev, pos, vel)
            local estimate = CFG.minSpeed + (launchVel.Magnitude - CFG.minSpeed) / t

            if estimate < 20 or estimate > 1000 then continue end

            Calibration.releaseCharge = 0 -- one calibration per swing

            Probe.capture(ball, vel, pos, prev, prevPos)

            if not Calibration.known then
                -- first real spike of this build: take it as the max outright
                Calibration.max = estimate
                Calibration.known = true
                pending = nil
            else
                local deviation = math.abs(estimate - Calibration.max) / Calibration.max

                if deviation <= cc.noise then
                    -- same build: refine
                    pending = nil
                    Calibration.max += (estimate - Calibration.max) * cc.blend
                else
                    -- different from what we know: a build change or a bad sample,
                    -- so only switch once two spikes in a row agree
                    local agrees = pending ~= nil
                        and math.abs(estimate - pending) / pending < 0.05

                    if not agrees then
                        pending = estimate

                        print(string.format(
                            'Spike differs from current max | est %.1f | current %.1f | one more matching spike switches to it',
                            estimate, Calibration.max
                        ))

                        break
                    end

                    Calibration.max = (estimate + pending) / 2
                    pending = nil

                    print('Build change detected, max switched')

                    Calibration.forgetTiming()
                end
            end

            state.calibMax = Calibration.max

            print(string.format(
                'Spike calibrated | charge %.0f | speed %.1f | est max %.1f | max now %.1f',
                t * 100, vel.Magnitude, estimate, Calibration.max
            ))

            break
        end
    end

    function Calibration.boot()
        rs.Heartbeat:Connect(update)
    end
end

------------------------------------------------------------
-- PROBE (LAUNCH / CONTACT / LANDING / FIT diagnostics)
------------------------------------------------------------

do
    local probe = nil

    local function num(n)
        return if n then string.format('%.1f', n) else 'n/a'
    end

    local function pushMedian(list, value, cap)
        table.insert(list, value)
        if #list > cap then table.remove(list, 1) end

        local sorted = table.clone(list)
        table.sort(sorted)

        return sorted[math.ceil(#sorted / 2)]
    end

    -- where the pre-hit path and the post-hit path meet = the real contact point.
    -- returns contact, gap between the two paths, and how long before detection the hit was
    local function findContact(prevPos, prevVel, pos, vel)
        local d1, d2 = prevVel, -vel
        local w = prevPos - pos
        local a, b, c = d1:Dot(d1), d1:Dot(d2), d2:Dot(d2)
        local d, e = d1:Dot(w), d2:Dot(w)
        local denom = a * c - b * b

        -- ball nearly still before the hit, or paths nearly parallel
        if a < 25 or denom < 0.0025 * a * c then
            return prevPos, nil, nil
        end

        local s = math.clamp((b * e - c * d) / denom, 0, 0.12)
        local r = math.clamp((a * e - b * d) / denom, 0, 0.15)

        local onPre = prevPos + prevVel * s
        local onPost = pos - vel * r

        return (onPre + onPost) / 2, (onPre - onPost).Magnitude, r
    end

    -- the replicated velocity is read a little after the hit, so it already lost some Y speed to gravity
    function Probe.launchVelocity(prevPos, prevVel, pos, vel)
        local _, _, lag = findContact(prevPos, prevVel, pos, vel)
        local late = math.max((lag or 0) - CFG.detectLagBias, 0)

        return vel + Vector3.new(0, CFG.gravity * late, 0)
    end

    -- least squares fit of v = a + b*t + c*t^2, returns a, b, c
    local function fitQuadratic(ts, vs)
        local n = #ts
        if n < 4 then return nil end

        local S1, S2, S3, S4 = 0, 0, 0, 0
        local T0, T1, T2 = 0, 0, 0

        for i = 1, n do
            local t, v = ts[i], vs[i]
            local t2 = t * t

            S1 += t
            S2 += t2
            S3 += t2 * t
            S4 += t2 * t2
            T0 += v
            T1 += v * t
            T2 += v * t2
        end

        local function det3(a, b, c, d, e, f, g, h, i)
            return a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        end

        local D = det3(n, S1, S2, S1, S2, S3, S2, S3, S4)
        if math.abs(D) < 1e-9 then return nil end

        return det3(T0, S1, S2, T1, S2, S3, T2, S3, S4) / D,
            det3(n, T0, S2, S1, T1, S3, S2, T2, S4) / D,
            det3(n, S1, T0, S1, S2, T1, S2, S3, T2) / D
    end

    -- called by Calibration when it sees one of our spikes get hit
    function Probe.capture(ball, vel, pos, prevVel, prevPos)
        local pred = Calibration.pred

        -- only measure our own aimed spikes
        if not pred or not pred.speed or not pred.dir or not pred.spot or not pred.origin
            or math.abs(vel.Magnitude - pred.speed) > pred.speed * 0.2 then
            print('LAUNCH | skipped (not one of our aimed spikes)')
            return
        end

        local contact, gap, lag = findContact(prevPos, prevVel, pos, vel)

        local launch = vel + Vector3.new(0, CFG.gravity * math.max((lag or 0) - CFG.detectLagBias, 0), 0)
        local speed = launch.Magnitude
        local pitch = math.deg(math.asin(launch.Y / speed))

        local flatDir = Util.flat(pred.dir).Unit
        local velFlat = Util.flat(vel)
        local yaw = if velFlat.Magnitude > 1
            then math.deg(math.acos(math.clamp(flatDir:Dot(velFlat.Unit), -1, 1)))
            else nil

        -- real contact point vs the point we aimed from
        local off = contact - pred.origin
        local along = off:Dot(flatDir) -- + = hit further down the shot line (lands long)
        local side = off:Dot(flatDir:Cross(Vector3.yAxis))

        print(string.format(
            'LAUNCH | pitch want %s got %s | speed want %s got %s | yaw off %s | contact vs aim origin: along %+.1f dy %+.1f side %+.1f | detect lag %s s | path gap %s',
            num(pred.pitch), num(pitch), num(pred.speed), num(speed), num(yaw),
            along, off.Y, side,
            (if lag then string.format('%.3f', lag) else 'n/a'),
            num(gap)
        ))

        Store.compareLaunch(pred, launch)

        -- is the hit decided by timing or by position? compare these across spikes
        local myRoot = Util.getMyRoot()

        if myRoot then
            local rel = myRoot.CFrame:PointToObjectSpace(contact)
            local mv = pred.myVel or Vector3.zero

            print(string.format(
                'CONTACT | vs my root: up %+.1f fwd %+.1f right %+.1f | release to contact %.3fs | ball vertical speed before hit %.1f | my velocity at release x %+.1f y %+.1f z %+.1f | my accel %.0f | zoneT %s',
                rel.Y, -rel.Z, rel.X,
                os.clock() - Calibration.releaseTime - (lag or 0),
                prevVel.Y, mv.X, mv.Y, mv.Z, Motion.myAccel, num(pred.zoneT)
            ))

            -- hit height above my root AT the moment of contact (the root has moved on since, by the detect lag)
            local rootThen = myRoot.Position - myRoot.AssemblyLinearVelocity * (lag or 0)
            local upAtHit = contact.Y - rootThen.Y

            -- only learned when the ball's arrival decided the contact (it fell through hit height), not the swing delay
            if pred.zoneT and pred.zoneT > CFG.swingLearnZoneT and prevVel.Y < -20 then
                local v = pushMedian(Calibration.hitUpSamples, math.clamp(upAtHit, CFG.hitUpMin, CFG.hitUpMax), 9)

                if #Calibration.hitUpSamples >= 3 then
                    Calibration.hitUp = v
                end

                print(string.format(
                    'SWING | hit height above root %.1f (median %.1f, using %.1f)',
                    upAtHit, v, Calibration.hitUp
                ))
            end
        end

        -- learn the swing time (release -> contact, ping removed), only from swings where the ball was already
        -- at hit height at release. Otherwise the ball's arrival decided the contact time.
        if pred.rawPos and pred.ballVel and pred.zoneT and pred.zoneT <= CFG.swingLearnZoneT then
            local bv = pred.ballVel
            local implied

            if bv.Y < -20 then
                -- falling ball: the time it takes to drop to the contact height. Far more accurate than horizontal
                -- distance over a small horizontal speed.
                local drop = pred.rawPos.Y - contact.Y
                local disc = bv.Y * bv.Y + 2 * CFG.gravity * drop

                if disc > 0 then
                    implied = (bv.Y + math.sqrt(disc)) / CFG.gravity
                end
            else
                local vFlat = Util.flat(bv)

                if vFlat.Magnitude > 15 then
                    implied = Util.flat(contact - pred.rawPos):Dot(vFlat.Unit) / vFlat.Magnitude
                end
            end

            if implied then
                local ping = player:GetNetworkPing()
                local swing = implied - ping

                if swing > 0 and swing < 0.5 then
                    Calibration.swing = pushMedian(Calibration.swingSamples, swing, 9)
                end

                print(string.format(
                    'SWING | implied %.3fs | ping %.3fs | swing %.3fs (median %.3fs)',
                    implied, ping, swing, Calibration.swing
                ))
            end
        end

        probe = {
            ball = ball,
            t0 = os.clock() - (lag or 0),
            contact = contact,
            vel0 = launch,
            spot = pred.spot,
            flatDir = flatDir,
            prev = pos,
            prevVel = vel,
            samples = { { t = os.clock(), pos = pos, vel = vel } },
        }
    end

    local function update()
        local p = probe
        if not p then return end

        local pos = Util.getBallVector(p.ball, 'position')
        local vel = Util.getBallVector(p.ball, 'velocity')
        local now = os.clock()

        if p.ball.Parent == nil or not pos then
            probe = nil
            return
        end

        -- a normal spike lands well inside a second, longer means it got touched
        if now - p.t0 > 1.0 then
            probe = nil
            print('LANDING | interrupted (flight too long, ball was touched)')
            return
        end

        -- a steep ball can bounce between two updates and never show a sample at floor level
        local bounced = vel ~= nil and p.prevVel.Y < -1 and vel.Y > 1

        if pos.Y > CFG.floorY + 0.3 and not bounced then
            -- touched / blocked mid-flight: this shot can't be measured
            if vel then
                local flat = Util.flat(vel)

                if flat.Magnitude > 1 and flat.Unit:Dot(p.flatDir) < 0.97 then
                    probe = nil
                    print('LANDING | interrupted (block / touch)')
                    return
                end
            end

            -- remember every replicated update for the flight fit
            if pos ~= p.prev then
                table.insert(p.samples, { t = now, pos = pos, vel = vel or Vector3.zero })
                p.prev = pos
                p.prevVel = vel or p.prevVel
            end

            return
        end

        probe = nil

        -- exact floor crossing
        local land

        if bounced then
            -- it bounced between updates: project the last falling sample down to the floor
            local dt = math.max(p.prev.Y - CFG.floorY, 0) / math.max(-p.prevVel.Y, 1)
            land = p.prev + p.prevVel * dt
        else
            local drop = p.prev.Y - pos.Y

            land = if drop > 0.01
                then p.prev:Lerp(pos, math.clamp((p.prev.Y - CFG.floorY) / drop, 0, 1))
                else pos
        end

        -- where a gravity-only ball launched from the REAL contact point would land
        local g = CFG.gravity
        local c, v = p.contact, p.vel0
        local tIdeal = (v.Y + math.sqrt(v.Y * v.Y + 2 * g * math.max(c.Y - CFG.floorY, 0))) / g
        local ideal = Vector3.new(c.X + v.X * tIdeal, 0, c.Z + v.Z * tIdeal)

        local spot = Vector3.new(p.spot.X, 0, p.spot.Z)
        local landFlat = Util.flat(land)

        local total = (landFlat - spot):Dot(p.flatDir)
        local contactPart = (ideal - spot):Dot(p.flatDir)
        local physicsPart = (landFlat - ideal):Dot(p.flatDir)
        local sideErr = (landFlat - spot):Dot(p.flatDir:Cross(Vector3.yAxis))

        -- in or out? the ball counts as in if it touches the line
        local off = land - Court.center
        local overLong = math.abs(off.Z) - (CFG.courtDepth + CFG.ballRadius)
        local overWide = math.abs(off.X) - (CFG.halfCourtWidth + CFG.ballRadius)

        local verdict

        if overLong > 0 or overWide > 0 then
            verdict = string.format(
                'OUT (%s by %.1f)',
                if overLong > overWide then 'long' else 'wide',
                math.max(overLong, overWide)
            )
        else
            verdict = string.format('IN (%.1f from end line, %.1f from sideline)', -overLong, -overWide)
        end

        print(string.format(
            'LANDING | total %+.1f = contact point %+.1f + physics %+.1f (neg = short) | side %+.1f | flight %.2fs (ideal %.2fs) | %s',
            total, contactPart, physicsPart, sideErr, now - p.t0, tIdeal, verdict
        ))

        -- fit the ball's real flight from its replicated positions
        local samples = p.samples
        local n = #samples

        if n < 6 then
            print(string.format('FIT | only %d position updates, too few to fit', n))
            return
        end

        local t1s = samples[1].t
        local ts, ys, ss = {}, {}, {}

        for i, smp in samples do
            ts[i] = smp.t - t1s
            ys[i] = smp.pos.Y
            ss[i] = (smp.pos - p.contact):Dot(p.flatDir)
        end

        local _, _, cy = fitQuadratic(ts, ys)
        local _, _, cs = fitQuadratic(ts, ss)

        local first, last = samples[1], samples[n]
        local span = last.t - first.t

        if not cy or not cs or span < 0.1 then return end

        local vh1 = Util.flat(first.vel).Magnitude
        local vh2 = Util.flat(last.vel).Magnitude

        print(string.format(
            'FIT | %d updates over %.2fs (%.0f/s) | gravity: positions %.1f, velocity %.1f (CFG %.1f) | horizontal slowdown: positions %.1f, velocity %.1f studs/s2',
            n, span, (n - 1) / span,
            -2 * cy, (first.vel.Y - last.vel.Y) / span, CFG.gravity,
            -2 * cs, (vh1 - vh2) / span
        ))
    end

    function Probe.boot()
        rs.Heartbeat:Connect(update)
    end
end

------------------------------------------------------------
-- TARGETING (spot picking + test spots)
------------------------------------------------------------

Targeting.testIndex = 0 -- 0 = normal aim assist

do
    -- fixed test targets (sideways offset from court center, depth behind the net).
    -- They bypass the net, block and pitch filters so each shot type can be measured.
    local TEST_SPOTS = {
        { name = 'LONG',  x = 0,  depth = 58 },
        { name = 'MID',   x = 0,  depth = 38 },
        { name = 'SHORT', x = 0,  depth = 20 },
        { name = 'CUT',   x = 25, depth = 14 },
        { name = 'SLAM',  x = 0,  depth = 9 },
    }

    function Targeting.cycleTest()
        Targeting.testIndex = (Targeting.testIndex + 1) % (#TEST_SPOTS + 1)

        print('Test spot: ' .. (if Targeting.testIndex == 0
            then 'OFF (normal assist)'
            else TEST_SPOTS[Targeting.testIndex].name))
    end

    -- opponent positions copied once per call (flat arrays, reused)
    local oppX, oppZ = {}, {}
    local topX, topD, topS = {}, {}, {} -- shortlist from the coarse pass, reused between calls

    local lastSearch = -math.huge
    local lastSpot = nil -- { x, d, sign, t } of the previous pick, so the aim doesn't flip between lanes

    local function clearShot()
        state.ready = false
        state.speed, state.dir, state.spot, state.pitch, state.origin = nil, nil, nil, nil, nil
    end

    -- Background evaluation. Threat boxes and the spot search keep running while idle, so the answer is already
    -- there when the charge starts. Only the camera (in the main render step) is gated on enabled + charging.
    function Targeting.evaluate(charge)
        local charging = Ball.charging

        -- threat boxes are cheap and cached for the frame, so keep them fresh every frame
        Blocks.getBoxes()

        -- the spot search is the expensive part: every frame while charging, slower while idle
        local now = os.clock()

        if not charging and now - lastSearch < CFG.idleEvalInterval then return end

        lastSearch = now

        if not Calibration.known and not CFG.aimWhileUncalibrated then
            clearShot()
            return
        end

        -- idle: only a ball on my side counts as "in play". Charging: same as before, nearest ball.
        local rawPos, ballVel = Ball.getBallPosition(not charging)

        if not rawPos then
            clearShot()
            return
        end

        local origin = Physics.predictContact(rawPos, ballVel)
        state.zoneT = Physics.lastZoneT
        -- idle preview assumes a full-charge spike
        local speed = Ball.getHitSpeed(if charging then charge else 100)

        state.charge = charge
        state.rawPos = rawPos
        state.ballVel = ballVel
        state.origin = origin
        state.speed = speed
        state.dir = nil
        state.pitch = nil
        state.ready = false

        local spot = Targeting.getOpenSpot(origin, speed)
        state.spot = spot
        if not spot then return end

        local dir = Physics.aimDirection(origin, spot, speed)
        if not dir then return end

        state.dir = dir
        state.pitch = math.deg(math.asin(dir.Y))
        state.ready = true
    end

    function Targeting.getOpenSpot(origin, speed)
        local rejects = state.rejects
        rejects.range, rejects.net, rejects.block, rejects.risk, rejects.soft = 0, 0, 0, 0, 0

        local myRoot = Util.getMyRoot()
        if not myRoot then return nil end

        local center = Court.center
        local mySide = (myRoot.Position - center):Dot(CFG.netDir)
        local targetSign = if mySide > 0 then -1 else 1

        -- test mode: aim at the chosen fixed spot, no filters
        if Targeting.testIndex > 0 then
            local t = TEST_SPOTS[Targeting.testIndex]

            return Vector3.new(center.X + t.x, CFG.floorY, center.Z + t.depth * targetSign)
        end

        local opponents = Registry.opponents
        if next(opponents) == nil then return nil end

        local n = 0

        for _, opp in opponents do
            local p = opp.root.Position

            n += 1
            oppX[n] = p.X
            oppZ[n] = p.Z
        end

        local solveShot, shotTerms, netHeight = Physics.solveShot, Physics.shotTerms, Physics.netHeight
        local sweep = Blocks.sweep
        local boxes = Blocks.getBoxes()
        local hasBoxes = #boxes > 0
        local lead = Physics.getLead()
        local zones = Store.receiveZones()

        local g = CFG.gravity
        local netLimit = CFG.netTop + CFG.netClearance
        local maxPitch = math.rad(CFG.maxPitch)

        local sideLimit = CFG.halfCourtWidth - CFG.sideMargin
        local backLimit = CFG.courtDepth - CFG.backMargin
        local frontLimit = CFG.frontMargin
        local cx, cz = center.X, center.Z

        -- the hit's timing is not exact, and a fast ball moves the real contact point along its path.
        -- Turn that into studs and keep landing spots away from the court edges by that much.
        local unc = 0
        local bv = state.ballVel

        if bv then
            unc = math.min(Util.flat(bv - myRoot.AssemblyLinearVelocity).Magnitude * CFG.contactTimeError, CFG.maxTimingSlide)
        end

        -- scores one landing spot (x sideways from the centre, depth behind the net). nil if it is rejected.
        local function scoreSpot(x, depth)
            local spot = Vector3.new(cx + x, CFG.floorY, cz + depth * targetSign)

            local angle, flatDist, u = solveShot(origin, spot, speed)

            -- unreachable spots and edge-of-range lobs that point at the sky
            if not angle or angle > maxPitch then
                rejects.range += 1
                return nil
            end

            local tanA, k, flightSpeed = shotTerms(angle, speed)

            -- a contact-height miss slides the ball along the shot line, and shallow shots slide the most,
            -- so the whole slide has to stay inside the court on both axes
            local vyLand = tanA * flightSpeed - g * flatDist / flightSpeed
            local sensitivity = flightSpeed / math.max(math.abs(vyLand), 1)
            local slide = CFG.contactHeightError * sensitivity

            if math.abs(spot.X + u.X * slide - cx) > sideLimit - unc
                or math.abs(spot.Z + u.Z * slide - cz) > backLimit - unc then

                rejects.risk += 1
                return nil
            end

            -- skip shots that clip the net
            local netH = netHeight(origin, u, flatDist, tanA, k)

            if netH and netH < netLimit then
                rejects.net += 1
                return nil
            end

            -- hard: touches a real block/body box or wedges through a seam (reject).
            -- soft: grazes an early-warning box. prox: how close it skims the real boxes (0 = clear).
            local hard, soft, prox = false, false, 0

            if hasBoxes then
                hard, soft, prox = sweep(boxes, origin, u, flatDist, tanA, k, flightSpeed, lead)
            end

            if hard then
                rejects.block += 1
                return nil
            end

            if soft then rejects.soft += 1 end

            -- distance to the closest opponent
            local minSq = math.huge
            local sx, sz = spot.X, spot.Z

            for i = 1, n do
                local dx, dz = oppX[i] - sx, oppZ[i] - sz
                local dsq = dx * dx + dz * dz

                if dsq < minSq then minSq = dsq end
            end

            local score = math.sqrt(minSq) + depth * CFG.depthWeight

            if soft then score -= CFG.earlyPenalty end

            score -= prox * CFG.proximityWeight
            score -= Store.receivePenalty(zones, spot, flatDist / flightSpeed + lead)

            return score, spot
        end

        local bestSpot, bestScore, bestX, bestD = nil, -math.huge, 0, 0
        local keep, topCount = CFG.refineCount, 0
        local coarse, fine = CFG.coarseStep, CFG.step

        -- pass 1: coarse grid, keep the best few
        for x = -sideLimit, sideLimit, coarse do
            for depth = frontLimit, backLimit, coarse do
                local score, spot = scoreSpot(x, depth)

                if score then
                    if score > bestScore then bestScore, bestSpot, bestX, bestD = score, spot, x, depth end

                    -- insert into the shortlist, best first
                    local i

                    if topCount < keep then
                        topCount += 1
                        i = topCount
                    elseif score > topS[keep] then
                        i = keep
                    end

                    if i then
                        while i > 1 and topS[i - 1] < score do
                            topS[i], topX[i], topD[i] = topS[i - 1], topX[i - 1], topD[i - 1]
                            i -= 1
                        end

                        topS[i], topX[i], topD[i] = score, x, depth
                    end
                end
            end
        end

        -- pass 2: fine grid around each shortlisted spot
        for j = 1, topCount do
            local tx, td = topX[j], topD[j]

            for x = math.max(-sideLimit, tx - coarse + fine), math.min(sideLimit, tx + coarse - fine), fine do
                for depth = math.max(frontLimit, td - coarse + fine), math.min(backLimit, td + coarse - fine), fine do
                    if x ~= tx or depth ~= td then
                        local score, spot = scoreSpot(x, depth)

                        if score and score > bestScore then
                            bestScore, bestSpot, bestX, bestD = score, spot, x, depth
                        end
                    end
                end
            end
        end

        -- stick with the previous spot unless the new best is clearly better. Every small change in the ball's
        -- path reshuffles the scores, and without this the aim flips between two lanes frame to frame.
        local now = os.clock()
        local prev = lastSpot

        if bestSpot and prev and prev.sign == targetSign and now - prev.t < 0.3
            and (prev.x ~= bestX or prev.d ~= bestD) then

            local pScore, pSpot = scoreSpot(prev.x, prev.d)

            if pScore and pScore + CFG.spotSwitchMargin >= bestScore then
                bestScore, bestSpot, bestX, bestD = pScore, pSpot, prev.x, prev.d
            end
        end

        lastSpot = if bestSpot then { x = bestX, d = bestD, sign = targetSign, t = now } else nil

        return bestSpot
    end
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

Debug.enabled = false

do
    local COLORS = {
        real = Color3.fromRGB(255, 60, 60),
        other = Color3.fromRGB(150, 150, 150),
        live = Color3.fromRGB(0, 220, 255),
        body = Color3.fromRGB(255, 150, 0),
        predicted = Color3.fromRGB(255, 0, 220),
        trace = Color3.fromRGB(255, 240, 80),
        spot = Color3.fromRGB(80, 255, 120),
        early = Color3.fromRGB(255, 255, 255),
    }

    local folder = Instance.new('Folder')
    folder.Name = 'AimAssistDebug'
    folder.Parent = workspace

    local lastAlignWarn = 0

    local function makePool(color, transparency, shape, outline)
        local items, used = {}, 0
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

            part.Parent = folder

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
    local earlyPool = makePool(COLORS.early, 0.9, nil, true)
    local predPool = makePool(COLORS.predicted, 0.8, nil, true)
    local tracePool = makePool(COLORS.trace, 0.1, Enum.PartType.Ball, false)
    local spotPool = makePool(COLORS.spot, 0.2, Enum.PartType.Ball, false)

    local pools = { livePool, bodyPool, earlyPool, predPool, tracePool, spotPool }

    local realAdorns = {} -- hitbox -> BoxHandleAdornment

    local function clearRealAdorns()
        for hitbox, adorn in realAdorns do
            adorn:Destroy()
            realAdorns[hitbox] = nil
        end
    end

    -- outlines every real hitbox where the client currently sees it
    local function syncRealHitboxes()
        for hitbox, adorn in realAdorns do
            if hitbox.Parent ~= refs.hitboxes or not hitbox:IsDescendantOf(workspace) then
                adorn:Destroy()
                realAdorns[hitbox] = nil
            end
        end

        for _, hitbox in refs.hitboxes:GetChildren() do
            if not hitbox:IsA('BasePart') then continue end

            local adorn = realAdorns[hitbox]

            if not adorn then
                adorn = Instance.new('BoxHandleAdornment')
                adorn.Adornee = hitbox
                adorn.AlwaysOnTop = true
                adorn.ZIndex = 1
                adorn.Transparency = 0.6
                adorn.Parent = folder
                realAdorns[hitbox] = adorn
            end

            adorn.Size = hitbox.Size
            adorn.Color3 = if Blocks.isTracked(hitbox) then COLORS.real else COLORS.other
        end
    end

    function Debug.update()
        if not Debug.enabled then return end

        syncRealHitboxes()

        for _, pool in pools do
            pool.reset()
        end

        local boxes = Blocks.getBoxes()
        local lead = Physics.getLead()

        -- chosen shot (only while aim assist is actively aiming)
        local origin, speed, spot = state.origin, state.speed, state.spot
        local angle, d, u, tanA, k, flightSpeed

        if state.ready and origin and speed and spot then
            angle, d, u = Physics.solveShot(origin, spot, speed)

            if angle then
                tanA, k, flightSpeed = Physics.shotTerms(angle, speed)
            end
        end

        local worstError, worstRot = 0, 0

        for _, box in boxes do
            local pool = if box.kind == 'body' then bodyPool elseif box.kind == 'early' then earlyPool else livePool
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
                worstError = math.max(worstError, (box.cf.Position - box.hitbox.Position).Magnitude)

                local _, ang = (box.cf.Rotation:Inverse() * box.hitbox.CFrame.Rotation):ToAxisAngle()
                worstRot = math.max(worstRot, math.deg(math.abs(ang)))
            end

            if box.moving then
                local t = lead

                if angle then
                    t = Blocks.arrivalT(box, origin, u, d, flightSpeed, lead)
                end

                local predicted = predPool.get()

                predicted.Size = size
                predicted.CFrame = Blocks.predictedFrame(box, t) * lift
            end
        end

        state.liveVsReal = worstError
        state.rotVsReal = worstRot

        if (worstRot > 10 or worstError > 2) and os.clock() - lastAlignWarn > 1 then
            lastAlignWarn = os.clock()

            print(string.format(
                'ALIGN | calculated block box vs real hitbox: %.1f studs, %.0f deg off (bodyFrame = %s). '
                    .. 'Some is replication lag while they move. If it stays high while they stand still, '
                    .. 'the hitbox is not locked to that frame: try CFG.bodyFrame = "root".',
                worstError, worstRot, CFG.bodyFrame
            ))
        end

        if angle then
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

    function Debug.setEnabled(on)
        Debug.enabled = on

        if not on then
            for _, pool in pools do
                pool.clear()
            end

            clearRealAdorns()
        end

        print('Debug visuals: ' .. tostring(on))

        if on then
            print('RED=real hitbox | GRAY=other hitbox | CYAN=calculated block (now) '
                .. '| ORANGE=calculated body | WHITE=early warning (rising, no hitbox yet) '
                .. '| MAGENTA=predicted at ball arrival | YELLOW/GREEN=shot + spot')
        end
    end

    function Debug.boot()
        refs.hitboxes.ChildRemoved:Connect(function(removed)
            local adorn = realAdorns[removed]

            if adorn then
                adorn:Destroy()
                realAdorns[removed] = nil
            end
        end)
    end
end

------------------------------------------------------------
-- MAIN: boot, input, render steps
------------------------------------------------------------

Motion.boot()
Registry.boot()
Blocks.boot()
Store.boot()
Ball.boot()
Calibration.boot()
Probe.boot()
Debug.boot()

uis.InputBegan:Connect(function(input, processed)
    if processed then return end

    local key = input.KeyCode

    if key == CFG.toggleKey then
        state.enabled = not state.enabled
        print('Aim assist enabled: ' .. tostring(state.enabled))
    elseif key == CFG.debugKey then
        Debug.setEnabled(not Debug.enabled)
    elseif key == CFG.testKey then
        Targeting.cycleTest()
    elseif key == CFG.resetKey then
        Calibration.reset('manual')
    end
end)

local function aimCamera(dir)
    local camera = workspace.CurrentCamera
    if not camera then return end

    -- rotate around the camera focus
    local focus = camera.Focus.Position
    local dist = (camera.CFrame.Position - focus).Magnitude
    local newPos = focus - dir * dist

    camera.CFrame = CFrame.lookAt(newPos, newPos + dir)
end

local aimOut, aimOutT = nil, 0

-- the camera never turns faster than CFG.maxAimTurnRate. Only matters when the target jumps, normal aiming is far slower.
local function smoothAim(dir)
    local now = os.clock()
    local prev = aimOut

    if prev and now - aimOutT < 0.15 then
        local dt = math.clamp(now - aimOutT, 1 / 240, 0.1)
        local ang = math.acos(math.clamp(prev:Dot(dir), -1, 1))
        local maxStep = math.rad(CFG.maxAimTurnRate) * dt

        if ang > maxStep and ang > 1e-4 then
            local f = maxStep / ang

            dir = (prev * (1 - f) + dir * f).Unit
        end
    end

    aimOut, aimOutT = dir, now

    return dir
end

rs:BindToRenderStep('AimAssistFrame', Enum.RenderPriority.First.Value, function()
    frame += 1
end)

-- runs after the default camera
rs:BindToRenderStep('AimAssist', Enum.RenderPriority.Camera.Value + 1, function()
    -- nothing to do (and nothing to pay for) while both the assist and the debug view are off
    if not (state.enabled or Debug.enabled) then
        state.active = false
        state.ready = false
        return
    end

    local charge = Ball.getCharge()

    -- must run before state.active is reset: the release snapshot only counts if the camera was aiming last frame
    Ball.updateCharging(charge)

    state.active = false

    -- always-on: threat boxes and the spot search, independent of the camera
    Targeting.evaluate(charge)

        -- the camera is the only thing gated on enabled + charging
    if state.enabled and Ball.charging and state.dir then
        state.active = true

        -- what goes to the camera (and into the release snapshot) is the rate-limited direction
        local dir = smoothAim(state.dir)

        state.dir = dir
        state.pitch = math.deg(math.asin(dir.Y))
        aimCamera(dir)
    end
end)

-- visuals run last so they reflect this frame's state
rs:BindToRenderStep('AimAssistDebug', Enum.RenderPriority.Last.Value, Debug.update)

warn('initialized')
