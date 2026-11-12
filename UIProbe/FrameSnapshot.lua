UIProbe = UIProbe or {}
UIProbe.FrameSnapshot = UIProbe.FrameSnapshot or {}

local Snapshot = UIProbe.FrameSnapshot
Snapshot.nextID = Snapshot.nextID or 1

local function safe(frame, method, ...)
    if not frame or type(frame[method]) ~= "function" then return nil end
    local ok, a, b, c, d, e = pcall(frame[method], frame, ...)
    if not ok then return nil end
    return a, b, c, d, e
end

local function colorToTable(r, g, b, a)
    if r == nil then return nil end
    return { r = r, g = g, b = b, a = a }
end

local function regionSnapshot(region)
    if not region then return nil end
    local t = safe(region, "GetObjectType")
    local out = {
        type = t,
        name = safe(region, "GetName"),
        shown = safe(region, "IsShown"),
        visible = safe(region, "IsVisible"),
        alpha = safe(region, "GetAlpha"),
        drawLayer = safe(region, "GetDrawLayer"),
    }
    if t == "Texture" then
        out.texture = safe(region, "GetTexture")
        local r, g, b, a = safe(region, "GetVertexColor")
        out.vertexColor = colorToTable(r, g, b, a)
        out.blendMode = safe(region, "GetBlendMode")
    elseif t == "FontString" then
        local text = safe(region, "GetText")
        if UIProbeDB and UIProbeDB.settings and UIProbeDB.settings.privacyMode then
            if text and string.len(text) > 0 then text = "<text hidden by privacy mode>" end
        end
        out.text = UIProbe.Util:Truncate(text, 1024)
        local font, size, flags = safe(region, "GetFont")
        out.font = font
        out.fontSize = size
        out.fontFlags = flags
        out.justifyH = safe(region, "GetJustifyH")
        out.justifyV = safe(region, "GetJustifyV")
        local r, g, b, a = safe(region, "GetTextColor")
        out.textColor = colorToTable(r, g, b, a)
    end
    return out
end

function Snapshot:SnapshotFrame(frame, options)
    if not frame then return nil end
    options = options or {}
    local d = UIProbe.FrameRegistry:Describe(frame)
    local state = {
        id = d.id,
        name = d.name,
        objectType = d.objectType,
        parentName = d.parentName,
        parentID = d.parentID,
        attribution = d.attribution,
        shown = safe(frame, "IsShown"),
        visible = safe(frame, "IsVisible"),
        alpha = safe(frame, "GetAlpha"),
        effectiveAlpha = safe(frame, "GetEffectiveAlpha"),
        width = safe(frame, "GetWidth"),
        height = safe(frame, "GetHeight"),
        scale = safe(frame, "GetScale"),
        effectiveScale = safe(frame, "GetEffectiveScale"),
        frameStrata = safe(frame, "GetFrameStrata"),
        frameLevel = safe(frame, "GetFrameLevel"),
        frameID = safe(frame, "GetID"),
        mouseEnabled = safe(frame, "IsMouseEnabled"),
        keyboardEnabled = safe(frame, "IsKeyboardEnabled"),
        movable = safe(frame, "IsMovable"),
        resizable = safe(frame, "IsResizable"),
        userPlaced = safe(frame, "IsUserPlaced"),
        clampedToScreen = safe(frame, "IsClampedToScreen"),
        protected = safe(frame, "IsProtected"),
        inCombat = type(InCombatLockdown) == "function" and InCombatLockdown() or nil,
        points = {},
        scripts = UIProbe.FrameRegistry:GetScriptAttributions(frame),
    }

    local numPoints = tonumber(safe(frame, "GetNumPoints")) or 0
    local i
    for i = 1, numPoints do
        local point, relativeTo, relativePoint, x, y = safe(frame, "GetPoint", i)
        local rel = relativeTo and UIProbe.FrameRegistry:Describe(relativeTo) or nil
        table.insert(state.points, {
            point = point,
            relativeTo = rel and (rel.name or rel.id) or nil,
            relativePoint = relativePoint,
            x = x,
            y = y,
        })
    end

    if options.includeRegions then
        state.regions = {}
        if type(frame.GetRegions) == "function" then
            local ok, regions = pcall(function() return { frame:GetRegions() } end)
            if ok and regions then
                local limit = table.getn(regions)
                if limit > 100 then limit = 100 end
                for i = 1, limit do
                    local rs = regionSnapshot(regions[i])
                    if rs then table.insert(state.regions, rs) end
                end
            end
        end
    end

    if options.includeChildren then
        state.children = {}
        if type(frame.GetChildren) == "function" then
            local ok, children = pcall(function() return { frame:GetChildren() } end)
            if ok and children then
                local limit = table.getn(children)
                if limit > 200 then limit = 200 end
                for i = 1, limit do
                    local child = children[i]
                    local cd = child and UIProbe.FrameRegistry:Describe(child) or nil
                    if cd then table.insert(state.children, cd) end
                end
            end
        end
    end

    return state
end

function Snapshot:Capture(label, mode, options)
    options = options or {}
    mode = mode or "all"
    local session = UIProbe.Recorder and UIProbe.Recorder.current
    if not session then return nil, "no session" end

    session.snapshots = session.snapshots or {}
    session.nextSnapshotID = tonumber(session.nextSnapshotID) or 1
    local id = session.nextSnapshotID
    session.nextSnapshotID = id + 1

    local snap = {
        id = id,
        label = label or (mode .. " snapshot"),
        mode = mode,
        t = type(GetTime) == "function" and (GetTime() - (session.startTime or GetTime())) or 0,
        frames = {},
        frameCount = 0,
    }

    local function addFrame(frame)
        local fs = self:SnapshotFrame(frame, options)
        if fs then
            snap.frames[fs.id] = fs
            snap.frameCount = snap.frameCount + 1
        end
    end

    if mode == "mouse" then
        local frame = type(GetMouseFocus) == "function" and GetMouseFocus() or nil
        if frame then addFrame(frame) end
    elseif mode == "visible" or mode == "all" then
        if type(EnumerateFrames) ~= "function" then return nil, "EnumerateFrames unavailable" end
        local frame = EnumerateFrames()
        local hardLimit = tonumber(options.limit) or 10000
        while frame and snap.frameCount < hardLimit do
            if mode == "all" or safe(frame, "IsVisible") then
                addFrame(frame)
            end
            frame = EnumerateFrames(frame)
        end
        if frame then snap.truncated = true end
    else
        local frame = UIProbe.FrameRegistry:Resolve(mode)
        if frame then addFrame(frame) else return nil, "frame not found" end
    end

    session.snapshots[id] = snap
    UIProbe.Recorder:Record("UI_SNAPSHOT", {
        snapshotID = id,
        label = snap.label,
        mode = mode,
        frameCount = snap.frameCount,
        truncated = snap.truncated,
    }, "IMPORTANT")
    return snap
end
