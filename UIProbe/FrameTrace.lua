UIProbe = UIProbe or {}
UIProbe.FrameTrace = UIProbe.FrameTrace or {}

local Trace = UIProbe.FrameTrace
Trace.active = false
Trace.target = nil
Trace.targetID = nil
Trace.hooked = Trace.hooked or setmetatable({}, { __mode = "k" })
Trace.lastTrigger = Trace.lastTrigger or nil
Trace.scriptOwners = Trace.scriptOwners or setmetatable({}, { __mode = "k" })
Trace.lastState = Trace.lastState or nil

-- Conservative explicit-trace hook set. Avoid broad auto-hooking of legacy
-- widget handlers; WotLK 3.3.5 has client-side edge cases that Lua pcall cannot
-- protect against when C widget methods themselves fault.
local SCRIPTS = {
    "OnEnter", "OnLeave", "OnShow", "OnHide", "OnClick",
    "OnMouseDown", "OnMouseUp",
}

local function captureOriginals(frame)
    local out = {}
    if frame and type(frame.GetScript) == "function" then
        local i
        for i = 1, table.getn(SCRIPTS) do
            local name = SCRIPTS[i]
            local ok, func = pcall(frame.GetScript, frame, name)
            if ok and type(func) == "function" then
                out[name] = UIProbe.Util:GetFunctionAttribution(func, name) or {
                    kind = "unknown", confidence = "UNKNOWN", description = UIProbe.Util:DescribeFunction(func),
                }
            end
        end
    end
    return out
end

function Trace:InstallFrameHooks(frame)
    if not frame or type(frame.HookScript) ~= "function" then
        return false, "HookScript unavailable"
    end
    if self.hooked[frame] then return true end

    self.scriptOwners[frame] = captureOriginals(frame)
    self.hooked[frame] = true

    local i
    for i = 1, table.getn(SCRIPTS) do
        local scriptName = SCRIPTS[i]
        local ok = pcall(frame.HookScript, frame, scriptName, function(selfFrame, ...)
            if not UIProbe.Recorder or not UIProbe.Recorder.active then return end
            local selected = Trace.active and Trace.target == selfFrame
            if not selected then return end
            local auto = false
            local stack = UIProbe.Util:GetStack(18)
            local owner = Trace.scriptOwners[selfFrame] and Trace.scriptOwners[selfFrame][scriptName] or nil
            local triggerData = {
                frame = UIProbe.FrameRegistry:Describe(selfFrame),
                script = scriptName,
                scriptOwner = owner,
                caller = UIProbe.Util:AttributionFromStack(stack),
                stack = stack,
                args = UIProbe.Util:PackArgs(...),
                inCombat = type(InCombatLockdown) == "function" and InCombatLockdown() or nil,
                protected = type(selfFrame.IsProtected) == "function" and UIProbe.Util:SafeCall(selfFrame, "IsProtected") or nil,
                selectedTrace = selected,
                autoWatch = auto,
            }
            Trace.lastTrigger = {
                at = type(GetTime) == "function" and GetTime() or 0,
                frame = triggerData.frame,
                script = scriptName,
                scriptOwner = owner,
            }
            UIProbe.Recorder:Record("FRAME_SCRIPT_TRIGGER", triggerData, scriptName == "OnUpdate" and "TRACE" or "IMPORTANT")
            --[[ legacy body removed
            UIProbe.Recorder:Record("FRAME_SCRIPT_TRIGGER", {
                frame = UIProbe.FrameRegistry:Describe(selfFrame),
                script = scriptName,
                scriptOwner = owner,
                caller = UIProbe.Util:AttributionFromStack(stack),
                stack = stack,
                args = UIProbe.Util:PackArgs(...),
                inCombat = type(InCombatLockdown) == "function" and InCombatLockdown() or nil,
                protected = type(selfFrame.IsProtected) == "function" and UIProbe.Util:SafeCall(selfFrame, "IsProtected") or nil,
            }, scriptName == "OnUpdate" and "TRACE" or "IMPORTANT")
            ]]
        end)
        if not ok then
            -- Keep trying other scripts. Some widget types reject specific handlers.
        end
    end
    return true
end

function Trace:WatchFrame(frame)
    -- Legacy compatibility entry point. Automatic mouse-driven frame hooking is
    -- intentionally disabled after a 3.3.5 client ERROR #132 crash report.
    return false, "automatic frame hook watching disabled"
end

function Trace:GetRecentTrigger(maxAge)
    local t = self.lastTrigger
    if not t then return nil end
    local now = type(GetTime) == "function" and GetTime() or 0
    maxAge = tonumber(maxAge) or 0.35
    if now - (t.at or 0) <= maxAge then return t end
    return nil
end

function Trace:Start(frame)
    if not frame then return false, "frame not found" end
    local ok, err = self:InstallFrameHooks(frame)
    if not ok then return false, err end
    self.target = frame
    self.targetID = UIProbe.FrameRegistry:GetID(frame)
    self.active = true
    self.lastState = UIProbe.FrameSnapshot and UIProbe.FrameSnapshot:SnapshotFrame(frame, {}) or nil
    UIProbe.Recorder:Record("FRAME_TRACE_START", {
        frame = UIProbe.FrameRegistry:Describe(frame),
        scripts = self.scriptOwners[frame],
    }, "IMPORTANT")
    return true
end

function Trace:Stop()
    if self.active and self.target then
        UIProbe.Recorder:Record("FRAME_TRACE_STOP", {
            frame = UIProbe.FrameRegistry:Describe(self.target),
        }, "IMPORTANT")
    end
    self.active = false
    self.target = nil
    self.targetID = nil
    self.lastState = nil
end

function Trace:CheckScriptChanges(frame)
    frame = frame or self.target
    if not frame or type(frame.GetScript) ~= "function" then return 0 end
    local baseline = self.scriptOwners[frame] or captureOriginals(frame)
    local changes = 0
    local i
    for i = 1, table.getn(SCRIPTS) do
        local scriptName = SCRIPTS[i]
        local ok, func = pcall(frame.GetScript, frame, scriptName)
        local current = ok and type(func) == "function" and UIProbe.Util:GetFunctionAttribution(func, scriptName) or nil
        local old = baseline[scriptName]
        local oldKey = old and tostring(old.source) .. ":" .. tostring(old.line) or "nil"
        local newKey = current and tostring(current.source) .. ":" .. tostring(current.line) or "nil"
        if oldKey ~= newKey then
            changes = changes + 1
            UIProbe.FrameRegistry:InvalidateAttribution(frame)
            UIProbe.Recorder:Record("FRAME_SCRIPT_CHANGED", {
                frame = UIProbe.FrameRegistry:Describe(frame),
                script = scriptName,
                before = old,
                after = current,
            }, "IMPORTANT")
            baseline[scriptName] = current
        end
    end
    self.scriptOwners[frame] = baseline
    return changes
end

Trace.SCRIPTS = SCRIPTS

Trace.elapsed = Trace.elapsed or 0
Trace.scriptCheckElapsed = Trace.scriptCheckElapsed or 0

local STATE_FIELDS = { "shown", "visible", "alpha", "width", "height", "scale", "effectiveScale", "frameStrata", "frameLevel", "parentName", "parentID", "mouseEnabled", "keyboardEnabled", "protected" }

local function pointsKey(points)
    local parts = {}
    local i
    for i = 1, table.getn(points or {}) do
        local p = points[i]
        parts[#parts + 1] = table.concat({ tostring(p.point), tostring(p.relativeTo), tostring(p.relativePoint), tostring(p.x), tostring(p.y) }, ":")
    end
    return table.concat(parts, "|")
end

function Trace:CheckStateChange()
    if not self.target or not UIProbe.FrameSnapshot then return end
    local current = UIProbe.FrameSnapshot:SnapshotFrame(self.target, {})
    local before = self.lastState
    if not before then self.lastState = current; return end
    local changes = {}
    local i
    for i = 1, table.getn(STATE_FIELDS) do
        local field = STATE_FIELDS[i]
        if before[field] ~= current[field] then
            table.insert(changes, { field = field, before = before[field], after = current[field] })
        end
    end
    local bp = pointsKey(before.points)
    local cp = pointsKey(current.points)
    if bp ~= cp then table.insert(changes, { field = "points", before = bp, after = cp }) end
    if table.getn(changes) > 0 then
        UIProbe.Recorder:Record("FRAME_STATE_CHANGED", {
            frame = UIProbe.FrameRegistry:Describe(self.target),
            changes = changes,
            trigger = self:GetRecentTrigger(0.5),
            inCombat = type(InCombatLockdown) == "function" and InCombatLockdown() or nil,
        }, "MUTATION")
        self.lastState = current
    end
end

function Trace:Update(elapsed)
    if not self.active or not self.target then return end
    self.elapsed = self.elapsed + (elapsed or 0)
    self.scriptCheckElapsed = self.scriptCheckElapsed + (elapsed or 0)
    if self.elapsed >= 0.10 then
        self.elapsed = 0
        self:CheckStateChange()
    end
    if self.scriptCheckElapsed >= 0.50 then
        self.scriptCheckElapsed = 0
        self:CheckScriptChanges(self.target)
    end
end
