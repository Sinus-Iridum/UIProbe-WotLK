UIProbe = UIProbe or {}
UIProbe.EventTrace = UIProbe.EventTrace or {}

local Trace = UIProbe.EventTrace
Trace.active = false
Trace.mode = nil
Trace.frame = Trace.frame or CreateFrame("Frame", "UIProbeEventTraceFrame", UIParent)
Trace.counts = Trace.counts or {}
Trace.buckets = Trace.buckets or {}

local CURATED = {
    "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_TARGET_CHANGED",
    "PLAYER_FOCUS_CHANGED", "UPDATE_MOUSEOVER_UNIT", "UNIT_AURA", "UNIT_HEALTH",
    "UNIT_MANA", "ACTIONBAR_UPDATE_STATE", "ACTIONBAR_SLOT_CHANGED", "BAG_UPDATE",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "COMBAT_LOG_EVENT_UNFILTERED",
}

local HIGH_FREQ = {
    UNIT_HEALTH = true,
    UNIT_MANA = true,
    COMBAT_LOG_EVENT_UNFILTERED = true,
    BAG_UPDATE = true,
    ACTIONBAR_UPDATE_STATE = true,
}

local function nowRelative()
    local now = type(GetTime) == "function" and GetTime() or 0
    local start = UIProbe.Recorder and UIProbe.Recorder.current and UIProbe.Recorder.current.startTime or now
    return now, now - (start or now)
end

local function eventHandler(_, event, ...)
    if not Trace.active or not UIProbe.Recorder.active then return end
    Trace.counts[event] = (Trace.counts[event] or 0) + 1

    local total = Trace.counts[event]
    local now, rel = nowRelative()
    local window = tonumber(UIProbeDB and UIProbeDB.settings and UIProbeDB.settings.eventCoalesceWindow) or 0.35
    local bucket = HIGH_FREQ[event] and Trace.buckets[event] or nil

    if bucket and bucket.record and (now - (bucket.lastTime or now)) <= window then
        local data = bucket.record.data or {}
        data.count = (tonumber(data.count) or 1) + 1
        data.totalCount = total
        data.lastT = rel
        bucket.lastTime = now
        UIProbe.Recorder:NotifyRecordUpdated(bucket.record)
        return
    end

    local record = UIProbe.Recorder:Record("EVENT", {
        event = event,
        args = UIProbe.Util:PackArgs(...),
        count = 1,
        totalCount = total,
        firstT = rel,
        lastT = rel,
        coalesced = HIGH_FREQ[event] and true or false,
        inCombat = type(InCombatLockdown) == "function" and InCombatLockdown() or nil,
    }, "TRACE")

    if HIGH_FREQ[event] and record then
        Trace.buckets[event] = { record = record, lastTime = now }
    end
end

Trace.frame:SetScript("OnEvent", eventHandler)

function Trace:Start(mode)
    self:Stop()
    self.counts = {}
    self.buckets = {}
    self.mode = mode or "curated"
    self.active = true

    if self.mode == "all" and type(self.frame.RegisterAllEvents) == "function" then
        self.frame:RegisterAllEvents()
    else
        local i
        for i = 1, table.getn(CURATED) do
            pcall(self.frame.RegisterEvent, self.frame, CURATED[i])
        end
    end

    UIProbe.Recorder:Record("EVENT_TRACE_START", { mode = self.mode, coalesceWindow = tonumber(UIProbeDB and UIProbeDB.settings and UIProbeDB.settings.eventCoalesceWindow) or 0.35 }, "IMPORTANT")
end

function Trace:Stop()
    if self.frame and type(self.frame.UnregisterAllEvents) == "function" then
        self.frame:UnregisterAllEvents()
    end
    if self.active and UIProbe.Recorder and UIProbe.Recorder.active then
        UIProbe.Recorder:Record("EVENT_TRACE_STOP", { mode = self.mode, counts = self.counts }, "IMPORTANT")
    end
    self.active = false
    self.mode = nil
    self.buckets = {}
end

function Trace:GetSubscribers(event)
    local out = {}
    if type(GetFramesRegisteredForEvent) ~= "function" or not event or event == "" then return out end
    local ok, frames = pcall(function() return { GetFramesRegisteredForEvent(event) } end)
    if not ok or not frames then return out end
    local i
    for i = 1, table.getn(frames) do
        local frame = frames[i]
        if frame then
            table.insert(out, UIProbe.FrameRegistry:Describe(frame))
        end
    end
    return out
end

Trace.CURATED = CURATED
