UIProbe = UIProbe or {}
UIProbe.Recorder = UIProbe.Recorder or {}

local Recorder = UIProbe.Recorder

Recorder.active = false
Recorder.current = nil
Recorder.autoStopRequested = false

local function ensureDatabase()
    UIProbeDB = UIProbeDB or {}
    UIProbeDB.version = UIProbeDB.version or 1
    UIProbeDB.settings = UIProbeDB.settings or {}
    UIProbeDB.sessions = UIProbeDB.sessions or {}
    UIProbeDB.nextSessionID = tonumber(UIProbeDB.nextSessionID) or 1

    if UIProbeDB.settings.maxRecords == nil then
        UIProbeDB.settings.maxRecords = 10000
    end
    if UIProbeDB.settings.maxStackChars == nil then
        UIProbeDB.settings.maxStackChars = 4096
    end
    if UIProbeDB.settings.mousePollInterval == nil then
        UIProbeDB.settings.mousePollInterval = 0.05
    end
    if UIProbeDB.settings.tooltipPollInterval == nil then
        UIProbeDB.settings.tooltipPollInterval = 0.05
    end
    if UIProbeDB.settings.privacyMode == nil then
        UIProbeDB.settings.privacyMode = true
    end
    if UIProbeDB.settings.newFramePollInterval == nil then
        UIProbeDB.settings.newFramePollInterval = 1.0
    end
    if UIProbeDB.settings.maxSessions == nil then
        UIProbeDB.settings.maxSessions = 5
    end
    if UIProbeDB.settings.logAnonymousFrames == nil then
        UIProbeDB.settings.logAnonymousFrames = false
    end
    if UIProbeDB.settings.eventCoalesceWindow == nil then
        UIProbeDB.settings.eventCoalesceWindow = 0.35
    end
    if UIProbeDB.settings.maxTouchChain == nil then
        UIProbeDB.settings.maxTouchChain = 6
    end
end

function Recorder:Initialize()
    ensureDatabase()
    self:PruneOldSessions()
end


function Recorder:PruneOldSessions()
    ensureDatabase()
    local keep = tonumber(UIProbeDB.settings.maxSessions) or 8
    if keep < 1 then keep = 1 end
    if keep > 50 then keep = 50 end

    local ids = {}
    local id
    for id in pairs(UIProbeDB.sessions) do
        if type(id) == "number" then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)

    local removeCount = table.getn(ids) - keep
    local i
    for i = 1, removeCount do
        local oldID = ids[i]
        if not self.current or self.current.id ~= oldID then
            UIProbeDB.sessions[oldID] = nil
        end
    end
end

function Recorder:WipeData()
    ensureDatabase()
    if self.active then
        return false, "Stop the active session before wiping data."
    end

    local settings = UIProbeDB.settings or {}
    local k
    for k in pairs(UIProbeDB) do
        UIProbeDB[k] = nil
    end

    UIProbeDB.version = 1
    UIProbeDB.settings = settings
    UIProbeDB.sessions = {}
    UIProbeDB.nextSessionID = 1
    self.current = nil
    self.active = false
    self.autoStopRequested = false
    ensureDatabase()
    return true
end

function Recorder:FactoryReset()
    ensureDatabase()
    if self.active then
        return false, "Stop the active session before resetting UIProbe."
    end

    UIProbeDB = {}
    self.current = nil
    self.active = false
    self.autoStopRequested = false
    ensureDatabase()
    return true
end

function Recorder:BuildClientMetadata(mode)
    local meta = {
        uiProbeVersion = UIProbe.VERSION or "1.05.001",
        interface = 30300,
        locale = type(GetLocale) == "function" and GetLocale() or nil,
        mode = mode,
        scriptProfile = type(GetCVar) == "function" and GetCVar("scriptProfile") or nil,
    }

    if type(GetBuildInfo) == "function" then
        local version, build, buildDate, tocVersion = GetBuildInfo()
        meta.wowVersion = version
        meta.build = build
        meta.buildDate = buildDate
        meta.tocVersion = tocVersion
    end

    if UIProbeDB and UIProbeDB.settings and not UIProbeDB.settings.privacyMode then
        if type(UnitName) == "function" then
            meta.character = UnitName("player")
        end
        if type(GetRealmName) == "function" then
            meta.realm = GetRealmName()
        end
        if type(UnitClass) == "function" then
            local className, classToken = UnitClass("player")
            meta.className = className
            meta.classToken = classToken
        end
        if type(GetRealZoneText) == "function" then
            meta.zone = GetRealZoneText()
        end
    end

    return meta
end

function Recorder:BuildAddonInventory()
    local addons = {}
    if type(GetNumAddOns) ~= "function" or type(GetAddOnInfo) ~= "function" then
        return addons
    end

    local count = GetNumAddOns() or 0
    local i
    for i = 1, count do
        local name, title, notes, enabled, loadable, reason, security = GetAddOnInfo(i)
        if name then
            local version
            if type(GetAddOnMetadata) == "function" then
                version = GetAddOnMetadata(i, "Version")
            end
            local loaded = type(IsAddOnLoaded) == "function" and IsAddOnLoaded(i) or nil
            table.insert(addons, {
                folder = name,
                title = title,
                version = version,
                enabled = enabled and true or false,
                loadable = loadable and true or false,
                loaded = loaded and true or false,
                reason = reason,
                security = security,
            })
        end
    end
    return addons
end

function Recorder:GetSelfMemoryKB()
    if type(UpdateAddOnMemoryUsage) == "function" then
        pcall(UpdateAddOnMemoryUsage)
    end
    if type(GetAddOnMemoryUsage) == "function" then
        local ok, value = pcall(GetAddOnMemoryUsage, "UIProbe")
        if ok and tonumber(value) then
            return tonumber(value)
        end
    end
    return nil
end

function Recorder:NotifyRecordUpdated(record)
    if not record then return end
    if UIProbe.UI and type(UIProbe.UI.OnRecordUpdated) == "function" then
        pcall(UIProbe.UI.OnRecordUpdated, UIProbe.UI, record)
    end
end

function Recorder:Start(mode)
    ensureDatabase()
    if self.active then
        return nil, "recording already active"
    end

    local id = UIProbeDB.nextSessionID
    UIProbeDB.nextSessionID = id + 1

    local session = {
        id = id,
        mode = mode or "recorder",
        active = true,
        started = UIProbe.Util:GetWallClock(),
        startTime = type(GetTime) == "function" and GetTime() or 0,
        client = self:BuildClientMetadata(mode),
        addons = self:BuildAddonInventory(),
        frames = {},
        records = {},
        summaries = {},
        counters = {},
        snapshots = {},
        diffs = {},
        nextSnapshotID = 1,
        nextDiffID = 1,
        selfMemoryKBStart = self:GetSelfMemoryKB(),
        storageModel = "tooltip initial checkpoint + sequential diffs",
    }

    UIProbeDB.sessions[id] = session
    self.current = session
    self:PruneOldSessions()
    self.active = true
    self.autoStopRequested = false
    return session
end

function Recorder:Stop(reason)
    if not self.current then
        self.active = false
        return nil
    end

    local session = self.current
    session.active = false
    session.stopped = UIProbe.Util:GetWallClock()
    session.stopTime = type(GetTime) == "function" and GetTime() or session.startTime
    session.duration = (session.stopTime or 0) - (session.startTime or 0)
    session.stopReason = reason or "user"
    session.recordCount = table.getn(session.records or {})
    session.selfMemoryKBStop = self:GetSelfMemoryKB()
    if session.selfMemoryKBStart and session.selfMemoryKBStop then
        session.selfMemoryKBDelta = session.selfMemoryKBStop - session.selfMemoryKBStart
    end

    self.active = false
    self.autoStopRequested = false
    return session
end

function Recorder:Record(kind, data, severity)
    if not self.active or not self.current then
        return nil
    end

    local records = self.current.records
    local maxRecords = tonumber(UIProbeDB.settings.maxRecords) or 10000
    if table.getn(records) >= maxRecords then
        self.current.bufferFull = true
        self.current.stopReason = "record-limit"
        self.autoStopRequested = true
        return nil
    end

    local now = type(GetTime) == "function" and GetTime() or 0
    local seq = table.getn(records) + 1
    local record = {
        seq = seq,
        t = now - (self.current.startTime or now),
        kind = kind or "UNKNOWN",
        severity = severity or "NORMAL",
        data = data or {},
    }

    table.insert(records, record)
    self.current.counters[record.kind] = (self.current.counters[record.kind] or 0) + 1
    if UIProbe.UI and type(UIProbe.UI.OnRecord) == "function" then
        pcall(UIProbe.UI.OnRecord, UIProbe.UI, record)
    end
    return record
end

function Recorder:Mark(text)
    text = UIProbe.Util:Trim(text)
    if not text or text == "" then
        return nil
    end
    return self:Record("USER_MARK", { text = UIProbe.Util:Truncate(text, 512) }, "IMPORTANT")
end

function Recorder:GetSession(id)
    ensureDatabase()
    id = tonumber(id)
    if id then
        return UIProbeDB.sessions[id]
    end
    return self.current
end
