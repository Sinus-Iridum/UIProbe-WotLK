UIProbe = UIProbe or {}
UIProbe.FrameRegistry = UIProbe.FrameRegistry or {}

local Registry = UIProbe.FrameRegistry

Registry.nextID = Registry.nextID or 1
Registry.byFrame = Registry.byFrame or setmetatable({}, { __mode = "k" })
Registry.byID = Registry.byID or setmetatable({}, { __mode = "v" })
Registry.attributionByFrame = Registry.attributionByFrame or setmetatable({}, { __mode = "k" })
Registry.lastEnumeratedFrame = Registry.lastEnumeratedFrame or nil
Registry.enumerationReady = Registry.enumerationReady or false
Registry.newFrameElapsed = 0
if getmetatable(Registry.byID) == nil then setmetatable(Registry.byID, { __mode = "v" }) end

local SCRIPT_PROBES = {
    "OnEnter", "OnLeave", "OnClick", "OnEvent", "OnUpdate",
    "OnShow", "OnHide", "OnLoad", "OnMouseDown", "OnMouseUp",
    "OnMouseWheel", "OnDragStart", "OnDragStop", "OnSizeChanged",
    "OnAttributeChanged", "OnValueChanged", "OnTooltipSetUnit",
}

local function safeMethod(frame, methodName, ...)
    if not frame or type(frame[methodName]) ~= "function" then
        return nil
    end
    local ok, a, b, c, d, e = pcall(frame[methodName], frame, ...)
    if not ok then
        return nil
    end
    return a, b, c, d, e
end

function Registry:GetFrameAttribution(frame, allowParent)
    if not frame then return nil end

    local cached = self.attributionByFrame[frame]
    if cached then return cached end

    local best = nil
    if type(frame.GetScript) == "function" then
        local i
        for i = 1, table.getn(SCRIPT_PROBES) do
            local scriptName = SCRIPT_PROBES[i]
            local ok, func = pcall(frame.GetScript, frame, scriptName)
            if ok and type(func) == "function" then
                local attr = UIProbe.Util:GetFunctionAttribution(func, scriptName)
                if attr and not (attr.kind == "internal" and attr.addon == "UIProbe") then
                    best = attr
                    break
                end
            end
        end
    end

    if not best and allowParent ~= false then
        local parent = safeMethod(frame, "GetParent")
        if parent and parent ~= frame then
            local parentAttr = self:GetFrameAttribution(parent, false)
            if parentAttr then
                best = {}
                for k, v in pairs(parentAttr) do best[k] = v end
                best.confidence = "MEDIUM"
                best.inheritedFromParent = true
            end
        end
    end

    if best then self.attributionByFrame[frame] = best end
    return best
end

function Registry:InvalidateAttribution(frame)
    if frame then
        self.attributionByFrame[frame] = nil
    else
        self.attributionByFrame = setmetatable({}, { __mode = "k" })
    end
end

function Registry:GetID(frame)
    if not frame then return nil end
    local existing = self.byFrame[frame]
    if existing then return existing end

    local id = string.format("F%06d", self.nextID)
    self.nextID = self.nextID + 1
    self.byFrame[frame] = id
    self.byID[id] = frame
    return id
end

function Registry:GetFrame(id)
    if not id then return nil end
    return self.byID[tostring(id)]
end

function Registry:Resolve(token)
    if not token then return nil end
    if type(token) ~= "string" then return token end
    if self.byID[token] then return self.byID[token] end
    return _G[token]
end

function Registry:Describe(frame)
    if not frame then return nil end

    local id = self:GetID(frame)
    local name = safeMethod(frame, "GetName")
    local objectType = safeMethod(frame, "GetObjectType")
    local parent = safeMethod(frame, "GetParent")
    local parentName = parent and safeMethod(parent, "GetName") or nil
    local parentID = parent and self:GetID(parent) or nil

    local descriptor = {
        id = id,
        name = name,
        objectType = objectType,
        parentName = parentName,
        parentID = parentID,
        shown = safeMethod(frame, "IsShown"),
        visible = safeMethod(frame, "IsVisible"),
        protected = safeMethod(frame, "IsProtected"),
        attribution = self:GetFrameAttribution(frame, true),
    }

    if UIProbe.Recorder and UIProbe.Recorder.active and UIProbe.Recorder.current then
        UIProbe.Recorder.current.frames[id] = UIProbe.Recorder.current.frames[id] or descriptor
    end

    return descriptor
end

function Registry:GetMouseDescriptor()
    if type(GetMouseFocus) ~= "function" then return nil end
    local ok, frame = pcall(GetMouseFocus)
    if not ok or not frame then return nil end
    return self:Describe(frame)
end

function Registry:EnumerateBaseline()
    if type(EnumerateFrames) ~= "function" then
        self.enumerationReady = false
        return 0
    end

    local count = 0
    local frame = EnumerateFrames()
    local last = nil
    while frame do
        self:GetID(frame)
        last = frame
        count = count + 1
        frame = EnumerateFrames(frame)
    end
    self.lastEnumeratedFrame = last
    self.enumerationReady = true
    return count
end

function Registry:PollNewFrames()
    if type(EnumerateFrames) ~= "function" then return 0 end
    if not self.enumerationReady then
        return self:EnumerateBaseline()
    end

    local count = 0
    local frame
    if self.lastEnumeratedFrame then
        local ok, nextFrame = pcall(EnumerateFrames, self.lastEnumeratedFrame)
        if ok then frame = nextFrame end
    else
        frame = EnumerateFrames()
    end

    while frame do
        local name = safeMethod(frame, "GetName")
        local shouldLog = name ~= nil
        if UIProbeDB and UIProbeDB.settings and UIProbeDB.settings.logAnonymousFrames then
            shouldLog = true
        end

        self:GetID(frame)
        count = count + 1
        if shouldLog and UIProbe.Recorder and UIProbe.Recorder.active then
            local d = self:Describe(frame)
            UIProbe.Recorder:Record("FRAME_CREATED", {
                frame = d,
                inCombat = type(InCombatLockdown) == "function" and InCombatLockdown() or nil,
            }, "IMPORTANT")
        end
        self.lastEnumeratedFrame = frame
        frame = EnumerateFrames(frame)
    end
    return count
end

function Registry:Update(elapsed)
    if not UIProbe.Recorder or not UIProbe.Recorder.active then return end
    self.newFrameElapsed = self.newFrameElapsed + (elapsed or 0)
    local interval = 1.0
    if UIProbeDB and UIProbeDB.settings and tonumber(UIProbeDB.settings.newFramePollInterval) then
        interval = tonumber(UIProbeDB.settings.newFramePollInterval)
    end
    if self.newFrameElapsed >= interval then
        self.newFrameElapsed = 0
        self:PollNewFrames()
    end
end

function Registry:GetScriptAttributions(frame)
    local out = {}
    if not frame or type(frame.GetScript) ~= "function" then return out end
    local i
    for i = 1, table.getn(SCRIPT_PROBES) do
        local scriptName = SCRIPT_PROBES[i]
        local ok, func = pcall(frame.GetScript, frame, scriptName)
        if ok and type(func) == "function" then
            out[scriptName] = UIProbe.Util:GetFunctionAttribution(func, scriptName) or {
                kind = "unknown", confidence = "UNKNOWN", description = UIProbe.Util:DescribeFunction(func),
            }
        end
    end
    return out
end

function Registry:GetAncestors(frame, maxDepth)
    local out = {}
    local current = frame
    local depth = 0
    maxDepth = tonumber(maxDepth) or 12
    while current and depth < maxDepth do
        table.insert(out, self:Describe(current))
        current = safeMethod(current, "GetParent")
        depth = depth + 1
    end
    return out
end

Registry.SCRIPT_PROBES = SCRIPT_PROBES


function Registry:ResetRuntime()
    self.nextID = 1
    self.byFrame = setmetatable({}, { __mode = "k" })
    self.byID = setmetatable({}, { __mode = "v" })
    self.attributionByFrame = setmetatable({}, { __mode = "k" })
    self.lastEnumeratedFrame = nil
    self.enumerationReady = false
    self.newFrameElapsed = 0
end
