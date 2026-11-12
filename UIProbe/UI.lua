UIProbe = UIProbe or {}
UIProbe.UI = UIProbe.UI or {}

local UI = UIProbe.UI

UI.frame = nil
UI.rows = {}
UI.filtered = {}
UI.selectedRecord = nil
UI.currentSessionID = nil
UI.paused = false
UI.follow = true
UI.signalOnly = true
UI.viewMode = "actors" -- actors, signal, all
UI.auraContext = {}
UI.liveAuraUntil = 0
UI.lastKnownRecordCount = 0
UI.initialized = false
UI.recordTextCache = UI.recordTextCache or setmetatable({}, { __mode = "k" })
UI.copyBuild = nil
UI.copyBuilding = false
UI.wipeConfirmUntil = 0
UI.pendingMouseTrace = false
UI.pendingMouseFrame = nil
UI.pendingMouseSince = 0
UI.pendingMouseDeadline = 0
UI.parked = false
UI.parkTab = nil
UI.helpTooltip = nil

local DEFAULT_WINDOW_POINT = "CENTER"
local DEFAULT_WINDOW_RELATIVE_POINT = "CENTER"
local DEFAULT_WINDOW_X = 0
local DEFAULT_WINDOW_Y = 20

local ROW_HEIGHT = 19
local ROW_COUNT = 16
local EXPORT_LIMIT = 1000
local COPY_CHUNK_LINES = 30

local function safeName(desc)
    if not desc then
        return "-"
    end
    return tostring(desc.name or desc.id or "-")
end

local function actorName(data)
    data = data or {}
    local attr = nil
    if data.caller and data.caller.addon then attr = data.caller end
    if not attr and data.actor and data.actor.addon then attr = data.actor end
    if not attr and data.scriptOwner and data.scriptOwner.addon then attr = data.scriptOwner end
    if not attr and data.frame and data.frame.attribution and data.frame.attribution.addon then attr = data.frame.attribution end
    if not attr and data.target and data.target.attribution and data.target.attribution.addon then attr = data.target.attribution end
    if attr and attr.addon then return tostring(attr.addon) end
    return "?"
end

local function frameOwnerName(desc)
    if not desc or not desc.attribution then return "?" end
    return UIProbe.Util:AttributionLabel(desc.attribution)
end

local function trunc(text, n)
    text = tostring(text or "")
    n = n or 60
    if string.len(text) <= n then
        return text
    end
    return string.sub(text, 1, n - 3) .. "..."
end

local function changeText(change)
    if not change then
        return ""
    end
    local before = change.before
    local after = change.after
    local side = change.side or "?"
    local line = change.line or "?"
    if before == nil then before = "<nil>" end
    if after == nil then after = "<nil>" end
    return string.format("%s%s %s -> %s", tostring(side), tostring(line), trunc(before, 22), trunc(after, 22))
end

local function compactDiffText(changes)
    local count = table.getn(changes or {})
    if count == 0 then return "" end
    local limit = count <= 4 and count or 3
    local parts = {}
    local i
    for i = 1, limit do
        parts[#parts + 1] = changeText(changes[i])
    end
    if count > limit then
        parts[#parts + 1] = "+" .. tostring(count - limit) .. " more"
    end
    return table.concat(parts, " ; ")
end

function UI:GetSession()
    if UIProbe.Recorder and UIProbe.Recorder.current and UIProbe.Recorder.current.active then
        return UIProbe.Recorder.current
    end
    if self.currentSessionID and UIProbeDB and UIProbeDB.sessions then
        return UIProbeDB.sessions[self.currentSessionID]
    end
    return UIProbe.Recorder and UIProbe.Recorder.current or nil
end

function UI:GetRecordText(record)
    if not record then
        return ""
    end
    local data = record.data or {}
    local kind = tostring(record.kind or "UNKNOWN")
    local action = ""
    local owner = "-"
    local changes = ""

    if kind == "TOOLTIP_CALL" then
        action = tostring(data.operation or "tooltip call")
        owner = safeName(data.target)
        if data.tooltipOwner then action = action .. " | context=" .. safeName(data.tooltipOwner) end
        if data.aura and data.aura.name then
            action = action .. " | " .. tostring(data.aura.name)
        end
        if data.diff and table.getn(data.diff) > 0 then
            changes = compactDiffText(data.diff)
        end
    elseif kind == "TOOLTIP_STATE_CHANGE" then
        action = "tooltip state change"
        if data.source then
            action = action .. " (" .. tostring(data.source) .. ")"
        end
        owner = safeName(data.target)
        if data.tooltipOwner then action = action .. " | context=" .. safeName(data.tooltipOwner) end
        if data.diff and table.getn(data.diff) > 0 then
            changes = compactDiffText(data.diff)
        end
    elseif kind == "MOUSE_FOCUS" then
        action = safeName(data.previous) .. " -> " .. safeName(data.current)
        if data.tooltipOwner then action = action .. " | tooltip=" .. safeName(data.tooltipOwner) end
        owner = safeName(data.current)
    elseif kind == "FRAME_SCRIPT_TRIGGER" then
        action = tostring(data.script or "script")
        owner = safeName(data.frame)
        if data.scriptOwner and data.scriptOwner.addon then action = action .. " | " .. tostring(data.scriptOwner.addon) end
    elseif kind == "FRAME_CREATED" then
        action = "created " .. safeName(data.frame)
        owner = safeName(data.frame)
    elseif kind == "FRAME_SCRIPT_CHANGED" then
        action = tostring(data.script or "script") .. " changed"
        owner = safeName(data.frame)
    elseif kind == "FRAME_STATE_CHANGED" then
        action = "frame state changed"
        owner = safeName(data.frame)
        if data.changes and table.getn(data.changes) > 0 then
            local c = data.changes[1]
            changes = tostring(c.field or "state") .. " " .. trunc(c.before, 16) .. " -> " .. trunc(c.after, 16)
            if table.getn(data.changes) > 1 then changes = changes .. " +" .. tostring(table.getn(data.changes)-1) end
        end
    elseif kind == "FRAME_TRACE_START" or kind == "FRAME_TRACE_STOP" then
        action = kind == "FRAME_TRACE_START" and "frame trace started" or "frame trace stopped"
        owner = safeName(data.frame)
    elseif kind == "FRAME_INSPECT" then
        action = "frame inspection"
        owner = safeName(data.frame)
    elseif kind == "FRAME_TREE" then
        action = "frame hierarchy"
        owner = safeName(data.frame)
    elseif kind == "EVENT" then
        action = tostring(data.event or "event") .. " x" .. tostring(data.count or 1) .. (data.totalCount and (" | total=" .. tostring(data.totalCount)) or "")
    elseif kind == "EVENT_SUBSCRIBERS" then
        action = tostring(data.event or "event") .. " subscribers=" .. tostring(data.count or 0)
    elseif kind == "EVENT_TRACE_START" or kind == "EVENT_TRACE_STOP" then
        action = kind == "EVENT_TRACE_START" and "event trace started" or "event trace stopped"
    elseif kind == "UI_SNAPSHOT" then
        action = "snapshot " .. tostring(data.snapshotID or "?") .. " | " .. tostring(data.frameCount or 0) .. " frames"
    elseif kind == "UI_DIFF" then
        action = string.format("diff %s | +%s -%s changed=%s", tostring(data.diffID or "?"), tostring(data.created or 0), tostring(data.removed or 0), tostring(data.changed or 0))
    elseif kind == "PROFILE_SNAPSHOT" then
        action = "performance snapshot"
        if data.scriptProfile ~= nil then action = action .. " | scriptProfile=" .. tostring(data.scriptProfile) end
    elseif kind == "SESSION_COMPARE" then
        action = "session " .. tostring(data.sessionA or "?") .. " vs " .. tostring(data.sessionB or "?")
        changes = "+actors=" .. tostring(table.getn(data.newActors or {})) .. " -actors=" .. tostring(table.getn(data.missingActors or {})) .. " +frames=" .. tostring(table.getn(data.newFrames or {}))
    elseif kind == "LUA_ERROR" then
        action = "ERROR: " .. trunc(data.message or "", 120)
    elseif kind == "USER_MARK" then
        action = "MARK: " .. tostring(data.text or "")
    elseif kind == "TOOLTIP_TRACE_START" then
        action = "tooltip trace started"
    else
        action = tostring(data.operation or data.source or kind)
    end

    return string.format("#%d  %.3fs  %-20s  %s  target=%s  caller=%s  %s",
        tonumber(record.seq) or 0,
        tonumber(record.t) or 0,
        kind,
        action,
        owner,
        actorName(data),
        changes)
end

function UI:GetCachedRecordText(record)
    if not record then return "" end
    local cached = self.recordTextCache[record]
    if cached then return cached end
    cached = self:GetRecordText(record)
    self.recordTextCache[record] = cached
    return cached
end

function UI:IsSignalRecord(record)
    if not record then
        return false
    end

    local kind = record.kind
    local data = record.data or {}

    if kind == "USER_MARK" or kind == "MOUSE_FOCUS" or kind == "TOOLTIP_STATE_CHANGE" or kind == "TOOLTIP_TRACE_START" then
        return true
    end

    if kind ~= "TOOLTIP_CALL" then
        return true
    end

    local operation = tostring(data.operation or "")
    if operation == "GameTooltip:Hide" then
        return false
    end

    if operation == "GameTooltip:Show" or operation == "GameTooltip:ClearLines" or operation == "GameTooltip:SetText" then
        return data.diff and table.getn(data.diff) > 0
    end

    return true
end

function UI:IsAuraOperation(record)
    if not record or record.kind ~= "TOOLTIP_CALL" then
        return false
    end
    local operation = tostring((record.data or {}).operation or "")
    return operation == "GameTooltip:SetUnitAura"
        or operation == "GameTooltip:SetUnitBuff"
        or operation == "GameTooltip:SetUnitDebuff"
end

function UI:BuildAuraContext(session)
    local context = {}
    if not session or not session.records then
        return context
    end
    local records = session.records
    local total = table.getn(records)
    local i
    for i = 1, total do
        local record = records[i]
        if self:IsAuraOperation(record) then
            local first = i - 5
            local last = i + 6
            if first < 1 then first = 1 end
            if last > total then last = total end
            local j
            for j = first, last do
                local nearby = records[j]
                if nearby then
                    context[nearby.seq or j] = true
                end
            end
        elseif record and record.kind == "USER_MARK" then
            context[record.seq or i] = true
        end
    end
    return context
end

function UI:IsActorRecord(record)
    if not record then return false end
    local kind = record.kind
    local data = record.data or {}

    if kind == "USER_MARK" or kind == "TOOLTIP_TRACE_START" or kind == "FRAME_SCRIPT_TRIGGER"
        or kind == "FRAME_CREATED" or kind == "FRAME_SCRIPT_CHANGED" or kind == "FRAME_STATE_CHANGED" or kind == "FRAME_TRACE_START"
        or kind == "FRAME_TRACE_STOP" or kind == "FRAME_INSPECT" or kind == "FRAME_TREE"
        or kind == "EVENT" or kind == "EVENT_SUBSCRIBERS" or kind == "EVENT_TRACE_START"
        or kind == "EVENT_TRACE_STOP" or kind == "UI_SNAPSHOT" or kind == "UI_DIFF"
        or kind == "PROFILE_SNAPSHOT" or kind == "SESSION_COMPARE" or kind == "LUA_ERROR" then
        return true
    end

    if kind == "MOUSE_FOCUS" then
        local current = data.current
        local previous = data.previous
        return (current and current.attribution ~= nil) or (previous and previous.attribution ~= nil)
    end

    if kind == "TOOLTIP_STATE_CHANGE" then
        return ((data.caller and data.caller.addon ~= nil) or (data.actor and data.actor.addon ~= nil)) or (data.diff and table.getn(data.diff) > 0)
    end

    if kind ~= "TOOLTIP_CALL" then
        return false
    end

    local operation = tostring(data.operation or "")
    if operation == "GameTooltip:Hide" then return false end
    if operation == "GameTooltip:Show" then
        return data.diff and table.getn(data.diff) > 0 and ((data.caller and data.caller.addon ~= nil) or (data.actor and data.actor.addon ~= nil))
    end

    -- Mutation and content-setting methods are the core evidence. Keep them
    -- even when the stack cannot yet be attributed so UNKNOWN remains visible.
    return true
end

function UI:TextFilterMatches(record)
    local filter = self.filterBox and UIProbe.Util:Trim(self.filterBox:GetText() or "") or ""
    if filter == "" then
        return true
    end
    filter = string.lower(filter)
    local hay = string.lower(self:GetCachedRecordText(record))
    return string.find(hay, filter, 1, true) ~= nil
end

function UI:RecordMatches(record)
    if not record then
        return false
    end

    if self.viewMode == "actors" then
        if not self:IsActorRecord(record) then
            return false
        end
    elseif self.viewMode == "signal" then
        if not self:IsSignalRecord(record) then
            return false
        end
    end

    return self:TextFilterMatches(record)
end

function UI:RebuildFiltered()
    self.filtered = {}
    local session = self:GetSession()
    if session and session.records then
        local i
        for i = 1, table.getn(session.records) do
            local record = session.records[i]
            if self:RecordMatches(record) then
                table.insert(self.filtered, record)
            end
        end
        self.lastKnownRecordCount = table.getn(session.records)
        self.currentSessionID = session.id
    else
        self.lastKnownRecordCount = 0
    end
    self:UpdateScrollRange()
    if self.follow then
        self:ScrollToBottom()
    else
        self:RefreshRows()
    end
    self:RefreshStatus()
end

function UI:UpdateScrollRange()
    if not self.scrollBar then
        return
    end
    local maxOffset = table.getn(self.filtered) - ROW_COUNT
    if maxOffset < 0 then maxOffset = 0 end
    self.scrollBar:SetMinMaxValues(0, maxOffset)
    self.scrollBar:SetValueStep(1)
    local value = tonumber(self.scrollBar:GetValue()) or 0
    if value > maxOffset then
        self.scrollBar:SetValue(maxOffset)
    end
end

function UI:ScrollToBottom()
    if not self.scrollBar then
        return
    end
    local maxOffset = table.getn(self.filtered) - ROW_COUNT
    if maxOffset < 0 then maxOffset = 0 end
    self.scrollBar:SetValue(maxOffset)
    self:RefreshRows()
end

function UI:RefreshRows()
    if not self.frame then
        return
    end
    local offset = self.scrollBar and math.floor((tonumber(self.scrollBar:GetValue()) or 0) + 0.5) or 0
    local i
    for i = 1, ROW_COUNT do
        local row = self.rows[i]
        local record = self.filtered[offset + i]
        if record then
            row.record = record
            row.seq:SetText(tostring(record.seq or ""))
            row.time:SetText(string.format("%.3f", tonumber(record.t) or 0))
            row.kind:SetText(tostring(record.kind or ""))

            local data = record.data or {}
            local action = ""
            local owner = "-"
            local diff = ""
            if record.kind == "TOOLTIP_CALL" then
                action = tostring(data.operation or "")
                if data.aura and data.aura.name then action = action .. " | " .. tostring(data.aura.name) end
                if data.tooltipOwner then action = action .. " | ctx=" .. safeName(data.tooltipOwner) end
                owner = safeName(data.target)
                if data.diff and table.getn(data.diff) > 0 then diff = changeText(data.diff[1]) end
            elseif record.kind == "TOOLTIP_STATE_CHANGE" then
                action = "state change" .. (data.source and (" | " .. tostring(data.source)) or "")
                if data.tooltipOwner then action = action .. " | ctx=" .. safeName(data.tooltipOwner) end
                owner = safeName(data.target)
                if data.diff and table.getn(data.diff) > 0 then diff = changeText(data.diff[1]) end
            elseif record.kind == "MOUSE_FOCUS" then
                action = safeName(data.previous) .. " -> " .. safeName(data.current)
                owner = safeName(data.current)
            elseif record.kind == "FRAME_SCRIPT_TRIGGER" then
                action = tostring(data.script or "script")
                owner = safeName(data.frame)
                if data.scriptOwner and data.scriptOwner.addon then action = action .. " | " .. tostring(data.scriptOwner.addon) end
            elseif record.kind == "FRAME_CREATED" then
                action = "created"
                owner = safeName(data.frame)
            elseif record.kind == "FRAME_SCRIPT_CHANGED" then
                action = tostring(data.script or "script") .. " changed"
                owner = safeName(data.frame)
            elseif record.kind == "FRAME_STATE_CHANGED" then
                action = "state changed"
                owner = safeName(data.frame)
                if data.changes and table.getn(data.changes) > 0 then
                    local c = data.changes[1]
                    diff = tostring(c.field) .. " " .. trunc(c.before, 14) .. " -> " .. trunc(c.after, 14)
                end
            elseif record.kind == "FRAME_TRACE_START" or record.kind == "FRAME_TRACE_STOP" then
                action = record.kind == "FRAME_TRACE_START" and "trace started" or "trace stopped"
                owner = safeName(data.frame)
            elseif record.kind == "FRAME_INSPECT" then
                action = "frame inspection"
                owner = safeName(data.frame)
            elseif record.kind == "FRAME_TREE" then
                action = "frame hierarchy"
                owner = safeName(data.frame)
            elseif record.kind == "EVENT" then
                action = tostring(data.event or "event") .. " x" .. tostring(data.count or 1) .. (data.totalCount and (" | total=" .. tostring(data.totalCount)) or "")
            elseif record.kind == "EVENT_SUBSCRIBERS" then
                action = tostring(data.event or "event") .. " subscribers=" .. tostring(data.count or 0)
            elseif record.kind == "UI_SNAPSHOT" then
                action = "snapshot " .. tostring(data.snapshotID or "?") .. " | " .. tostring(data.frameCount or 0) .. " frames"
            elseif record.kind == "UI_DIFF" then
                action = "diff " .. tostring(data.diffID or "?")
                diff = "+" .. tostring(data.created or 0) .. " -" .. tostring(data.removed or 0) .. " changed=" .. tostring(data.changed or 0)
            elseif record.kind == "PROFILE_SNAPSHOT" then
                action = "performance snapshot"
            elseif record.kind == "SESSION_COMPARE" then
                action = "session " .. tostring(data.sessionA or "?") .. " vs " .. tostring(data.sessionB or "?")
                diff = "+A " .. tostring(table.getn(data.newActors or {})) .. " -A " .. tostring(table.getn(data.missingActors or {})) .. " +F " .. tostring(table.getn(data.newFrames or {}))
            elseif record.kind == "LUA_ERROR" then
                action = "ERROR: " .. trunc(data.message or "", 60)
            elseif record.kind == "USER_MARK" then
                action = "MARK: " .. tostring(data.text or "")
            else
                action = tostring(data.operation or data.source or data.event or record.kind or "")
                owner = safeName(data.frame or data.target)
            end

            row.action:SetText(trunc(action, 42))
            row.owner:SetText(trunc(owner, 15))
            local actor = actorName(data)
            if record.kind == "MOUSE_FOCUS" and actor == "?" then
                actor = frameOwnerName(data.current)
            end
            row.actor:SetText(trunc(actor, 16))
            row.diff:SetText(trunc(diff, 35))
            row:Show()
        else
            row.record = nil
            row:Hide()
        end
    end
end

local function appendLine(lines, label, value)
    if value == nil then return end
    table.insert(lines, tostring(label) .. ": " .. tostring(value))
end

local function appendDescriptor(lines, label, desc)
    if not desc then return end
    table.insert(lines, tostring(label) .. ":")
    appendLine(lines, "  id", desc.id)
    appendLine(lines, "  name", desc.name)
    appendLine(lines, "  type", desc.objectType)
    appendLine(lines, "  parent", desc.parentName or desc.parentID)
    if desc.attribution then
        appendLine(lines, "  owner addon", desc.attribution.addon)
        appendLine(lines, "  owner source", desc.attribution.source)
        appendLine(lines, "  owner line", desc.attribution.line)
        appendLine(lines, "  via script", desc.attribution.script)
        appendLine(lines, "  confidence", desc.attribution.confidence)
    end
end

local function appendSnapshot(lines, label, snap)
    if not snap then return end
    table.insert(lines, tostring(label) .. ":")
    local i
    for i = 1, (snap.numLines or 0) do
        local line = snap.lines and snap.lines[i]
        if line then
            table.insert(lines, string.format("  %dL: %s", i, tostring(line.left or "")))
            table.insert(lines, string.format("  %dR: %s", i, tostring(line.right or "")))
        end
    end
end

function UI:BuildRecordDetail(record)
    if not record then
        return "Select a record above to inspect its full forensic data.\n\nRaw session data is also stored automatically in UIProbeDB."
    end

    local lines = {}
    local data = record.data or {}
    appendLine(lines, "Record", record.seq)
    appendLine(lines, "Time", string.format("%.3f sec", tonumber(record.t) or 0))
    appendLine(lines, "Kind", record.kind)
    appendLine(lines, "Severity", record.severity)
    appendLine(lines, "Operation", data.operation)
    appendLine(lines, "Source", data.source)
    local caller = data.caller or data.actor
    if caller then
        table.insert(lines, "")
        table.insert(lines, "CALLER / TOUCH SOURCE:")
        appendLine(lines, "  addon", caller.addon)
        appendLine(lines, "  source", caller.source)
        appendLine(lines, "  line", caller.line)
        appendLine(lines, "  confidence", caller.confidence)
    end
    if data.touchChain and table.getn(data.touchChain) > 0 then
        appendLine(lines, "  stack chain", table.concat(data.touchChain, " -> "))
    end
    table.insert(lines, "")

    appendDescriptor(lines, "Target", data.target)
    appendDescriptor(lines, "Context / tooltip owner", data.tooltipOwner)
    appendDescriptor(lines, "Frame", data.frame)
    appendDescriptor(lines, "Mouse focus", data.mouseFocus)
    appendDescriptor(lines, "Previous mouse focus", data.previous)
    appendDescriptor(lines, "Current mouse focus", data.current)

    if data.script then appendLine(lines, "Script", data.script) end
    if data.scriptOwner then
        table.insert(lines, "Script owner / trigger owner:")
        appendLine(lines, "  addon", data.scriptOwner.addon)
        appendLine(lines, "  source", data.scriptOwner.source)
        appendLine(lines, "  line", data.scriptOwner.line)
        appendLine(lines, "  confidence", data.scriptOwner.confidence)
        table.insert(lines, "")
    end
    if data.trigger then
        table.insert(lines, "Recent trigger correlation:")
        appendLine(lines, "  frame", data.trigger.frame and (data.trigger.frame.name or data.trigger.frame.id))
        appendLine(lines, "  script", data.trigger.script)
        appendLine(lines, "  addon", data.trigger.scriptOwner and data.trigger.scriptOwner.addon)
        appendLine(lines, "  source", data.trigger.scriptOwner and data.trigger.scriptOwner.source)
        appendLine(lines, "  line", data.trigger.scriptOwner and data.trigger.scriptOwner.line)
        table.insert(lines, "")
    end
    if data.event then appendLine(lines, "Event", data.event) end
    if record.kind == "EVENT" then
        if data.count then appendLine(lines, "Bucket occurrences", data.count) end
        if data.totalCount then appendLine(lines, "Session event count", data.totalCount) end
        if data.firstT then appendLine(lines, "Bucket first", string.format("%.3f sec", tonumber(data.firstT) or 0)) end
        if data.lastT and data.lastT ~= data.firstT then appendLine(lines, "Bucket last", string.format("%.3f sec", tonumber(data.lastT) or 0)) end
    elseif data.count then
        appendLine(lines, "Count", data.count)
    end
    if data.snapshotID then appendLine(lines, "Snapshot ID", data.snapshotID) end
    if data.diffID then appendLine(lines, "Diff ID", data.diffID) end
    if record.kind == "SESSION_COMPARE" then
        appendLine(lines, "Session A", data.sessionA)
        appendLine(lines, "Session B", data.sessionB)
        table.insert(lines, "New actors: " .. table.concat(data.newActors or {}, ", "))
        table.insert(lines, "Missing actors: " .. table.concat(data.missingActors or {}, ", "))
        table.insert(lines, "New frames: " .. table.concat(data.newFrames or {}, ", "))
        table.insert(lines, "Missing frames: " .. table.concat(data.missingFrames or {}, ", "))
        table.insert(lines, "")
    end
    if data.inCombat ~= nil then appendLine(lines, "In combat", data.inCombat) end
    if data.protected ~= nil then appendLine(lines, "Protected", data.protected) end
    if data.changes and record.kind == "FRAME_STATE_CHANGED" then
        table.insert(lines, "Frame state changes:")
        local ci
        for ci = 1, table.getn(data.changes) do
            local c = data.changes[ci]
            table.insert(lines, string.format("  %s: %s -> %s", tostring(c.field), tostring(c.before), tostring(c.after)))
        end
        table.insert(lines, "")
    end
    if data.frames then
        table.insert(lines, "Frames:")
        local fi, maxf = 1, table.getn(data.frames)
        if maxf > 100 then maxf = 100 end
        for fi = 1, maxf do
            local f = data.frames[fi]
            table.insert(lines, string.format("  %s | %s | owner=%s", tostring(f.name or f.id), tostring(f.objectType or "?"), tostring(f.attribution and f.attribution.addon or "?")))
        end
        if table.getn(data.frames) > maxf then table.insert(lines, "  ... more in UIProbeDB") end
        table.insert(lines, "")
    end
    if data.addons then
        table.insert(lines, "Addon performance:")
        local ai, maxa = 1, table.getn(data.addons)
        if maxa > 50 then maxa = 50 end
        for ai = 1, maxa do
            local a = data.addons[ai]
            table.insert(lines, string.format("  %s | CPU=%s ms | Memory=%s KB", tostring(a.addon), tostring(a.cpuMS or "n/a"), tostring(a.memoryKB or "n/a")))
        end
        table.insert(lines, "")
    end
    if data.snapshot then
        local ss = data.snapshot
        table.insert(lines, "Frame snapshot:")
        appendLine(lines, "  size", tostring(ss.width or "?") .. " x " .. tostring(ss.height or "?"))
        appendLine(lines, "  shown", ss.shown)
        appendLine(lines, "  visible", ss.visible)
        appendLine(lines, "  alpha", ss.alpha)
        appendLine(lines, "  scale", ss.scale)
        appendLine(lines, "  strata", ss.frameStrata)
        appendLine(lines, "  level", ss.frameLevel)
        appendLine(lines, "  mouseEnabled", ss.mouseEnabled)
        appendLine(lines, "  keyboardEnabled", ss.keyboardEnabled)
        appendLine(lines, "  protected", ss.protected)
        if ss.points then
            local pi
            for pi = 1, table.getn(ss.points) do
                local pt = ss.points[pi]
                table.insert(lines, string.format("  point %d: %s -> %s/%s (%.2f, %.2f)", pi, tostring(pt.point), tostring(pt.relativeTo), tostring(pt.relativePoint), tonumber(pt.x) or 0, tonumber(pt.y) or 0))
            end
        end
        table.insert(lines, "")
    end

    if data.aura then
        table.insert(lines, "Aura:")
        appendLine(lines, "  unit", data.aura.unit)
        appendLine(lines, "  key", data.aura.key)
        appendLine(lines, "  filter", data.aura.filter)
        appendLine(lines, "  name", data.aura.name)
        appendLine(lines, "  spellID", data.aura.spellID)
        appendLine(lines, "  casterUnit", data.aura.casterUnit)
        appendLine(lines, "  casterName", data.aura.casterName)
        table.insert(lines, "")
    end

    if data.args and data.args.n then
        table.insert(lines, "Arguments:")
        local i
        for i = 1, data.args.n do
            table.insert(lines, string.format("  [%d] = %s", i, tostring(data.args[i])))
        end
        table.insert(lines, "")
    end

    if data.diff and table.getn(data.diff) > 0 then
        table.insert(lines, "Tooltip diff:")
        local i
        for i = 1, table.getn(data.diff) do
            local c = data.diff[i]
            table.insert(lines, string.format("  %s%d: %s -> %s", tostring(c.side), tonumber(c.line) or 0,
                tostring(c.before == nil and "<nil>" or c.before), tostring(c.after == nil and "<nil>" or c.after)))
        end
        table.insert(lines, "")
    end

    appendSnapshot(lines, "Tooltip BEFORE", data.tooltipBefore)
    if data.tooltipBefore then table.insert(lines, "") end
    appendSnapshot(lines, "Tooltip AFTER", data.tooltipAfter)
    if data.tooltipAfter then table.insert(lines, "") end
    appendSnapshot(lines, "Tooltip FINAL CHECKPOINT", data.finalSnapshot)
    if data.finalSnapshot then table.insert(lines, "") end

    if data.text then
        appendLine(lines, "Text", data.text)
    end

    if data.stack then
        table.insert(lines, "Stack:")
        table.insert(lines, tostring(data.stack))
    end

    return table.concat(lines, "\n")
end

function UI:SelectRecord(record)
    self.copyBuild = nil
    self.copyBuilding = false
    self.selectedRecord = record
    if self.detailEdit then
        self.detailEdit:SetText(self:BuildRecordDetail(record))
        self.detailEdit:SetCursorPosition(0)
    end
end

function UI:BuildViewExport()
    local session = self:GetSession()
    if not session then
        return "No session available."
    end
    local lines = {}
    table.insert(lines, "UIProbe v" .. tostring(UIProbe.VERSION))
    table.insert(lines, "Session " .. tostring(session.id) .. " | mode=" .. tostring(session.mode))
    table.insert(lines, "Records: " .. tostring(table.getn(session.records or {})))
    local viewLabel = self.viewMode == "actors" and "Touch Focus" or (self.viewMode == "signal" and "Signal" or "All")
    table.insert(lines, "Filtered view: " .. tostring(table.getn(self.filtered)) .. " | " .. viewLabel)
    table.insert(lines, "")

    local total = table.getn(self.filtered)
    local startIndex = 1
    if total > EXPORT_LIMIT then
        startIndex = total - EXPORT_LIMIT + 1
        table.insert(lines, "[Showing the newest " .. tostring(EXPORT_LIMIT) .. " filtered records. Raw data remains in UIProbeDB.]")
        table.insert(lines, "")
    end

    local i
    for i = startIndex, total do
        table.insert(lines, self:GetCachedRecordText(self.filtered[i]))
    end
    return table.concat(lines, "\n")
end

function UI:BeginCopyView()
    if not self.detailEdit then return end
    local session = self:GetSession()
    if not session then
        self.detailEdit:SetText("No session available.")
        return
    end

    local viewLabel = self.viewMode == "actors" and "Touch Focus" or (self.viewMode == "signal" and "Signal" or "All")
    local total = table.getn(self.filtered)
    local startIndex = 1
    local header = {
        "UIProbe v" .. tostring(UIProbe.VERSION),
        "Session " .. tostring(session.id) .. " | mode=" .. tostring(session.mode),
        "Records: " .. tostring(table.getn(session.records or {})),
        "Filtered view: " .. tostring(total) .. " | " .. viewLabel,
        "",
    }
    if total > EXPORT_LIMIT then
        startIndex = total - EXPORT_LIMIT + 1
        header[#header + 1] = "[Showing the newest " .. tostring(EXPORT_LIMIT) .. " filtered records. Raw data remains in UIProbeDB.]"
        header[#header + 1] = ""
    end

    local text = table.concat(header, "\n")
    self.copyBuild = {
        index = startIndex,
        total = total,
        charCount = string.len(text),
        lineCount = table.getn(header),
        fallbackText = text,
    }
    self.copyBuilding = true
    self.detailEdit:ClearFocus()
    self.detailEdit:SetText(text)
    self.detailEdit:SetCursorPosition(self.copyBuild.charCount)
    self.detailEdit:SetHeight(140)
    if self.detailLabel then
        self.detailLabel:SetText("Preparing filtered export in small chunks...")
    end
end

function UI:ProcessCopyBuild()
    local build = self.copyBuild
    if not build or not self.copyBuilding or not self.detailEdit then return end

    local chunk = {}
    local n = 0
    while build.index <= build.total and n < COPY_CHUNK_LINES do
        chunk[#chunk + 1] = self:GetCachedRecordText(self.filtered[build.index])
        build.index = build.index + 1
        n = n + 1
    end

    if n > 0 then
        local text = "\n" .. table.concat(chunk, "\n")
        if type(self.detailEdit.Insert) == "function" then
            self.detailEdit:Insert(text)
        else
            build.fallbackText = (build.fallbackText or "") .. text
            self.detailEdit:SetText(build.fallbackText)
        end
        build.charCount = build.charCount + string.len(text)
        build.lineCount = build.lineCount + n
        local height = (build.lineCount + 2) * 14 + 18
        if height < 140 then height = 140 end
        if height > 20000 then height = 20000 end
        self.detailEdit:SetHeight(height)
        if self.detailScroll then self.detailScroll:UpdateScrollChildRect() end
    end

    if build.index > build.total then
        self.copyBuilding = false
        self.copyBuild = nil
        if self.detailScroll then self.detailScroll:UpdateScrollChildRect() end
        self.detailEdit:SetFocus()
        self.detailEdit:HighlightText()
        if self.detailLabel then
            self.detailLabel:SetText("Filtered export ready (Ctrl+C to copy; Esc releases focus)")
        end
    else
        if self.detailLabel then
            local done = build.index - 1
            self.detailLabel:SetText("Preparing filtered export... " .. tostring(done) .. "/" .. tostring(build.total))
        end
    end
end

function UI:ShowCopyView()
    self:BeginCopyView()
end

function UI:RefreshStatus()
    if not self.frame then return end
    local session = self:GetSession()
    local active = UIProbe.active and "RECORDING" or "IDLE"
    local sessionText = session and tostring(session.id) or "-"
    local records = session and table.getn(session.records or {}) or 0
    local mode = UIProbe.mode or (session and session.mode) or "-"
    self.statusText:SetText(string.format("%s  |  Session %s  |  Mode: %s  |  Records: %d  |  View: %d",
        active, sessionText, tostring(mode), records, table.getn(self.filtered)))

    if self.pauseButton then
        self.pauseButton:SetText(self.paused and "Resume View" or "Pause View")
    end
    if self.followButton then
        self.followButton:SetText(self.follow and "Follow: ON" or "Follow: OFF")
    end
    if self.signalButton then
        if self.viewMode == "actors" then
            self.signalButton:SetText("View: TOUCHES")
        elseif self.viewMode == "signal" then
            self.signalButton:SetText("View: SIGNAL")
        else
            self.signalButton:SetText("View: ALL")
        end
    end
end

function UI:OnRecord(record)
    -- Pre-format once as records arrive. This is cheap Lua work and keeps the
    -- later copy/export path from rebuilding thousands of lines in one frame.
    self:GetCachedRecordText(record)
    if not self.frame or not self.frame:IsShown() then
        return
    end
    local session = UIProbe.Recorder and UIProbe.Recorder.current or nil
    if session then
        self.currentSessionID = session.id
    end
    if self.paused then
        self:RefreshStatus()
        return
    end

    local liveMatch = self:RecordMatches(record)
    if liveMatch then
        table.insert(self.filtered, record)
    end
    self.lastKnownRecordCount = session and table.getn(session.records or {}) or self.lastKnownRecordCount
    self:UpdateScrollRange()
    if self.follow then
        self:ScrollToBottom()
    else
        self:RefreshRows()
    end
    self:RefreshStatus()
end

function UI:OnRecordUpdated(record)
    if not record then return end
    self.recordTextCache[record] = nil
    self:GetCachedRecordText(record)
    if not self.frame or not self.frame:IsShown() or self.paused then return end
    self:RefreshRows()
    self:RefreshStatus()
end

function UI:OnSessionChanged(session)
    if session then
        self.currentSessionID = session.id
    end
    if self.frame and self.frame:IsShown() then
        self:RebuildFiltered()
    end
end

function UI:IsOwnFrame(frame)
    local current = frame
    local depth = 0
    while current and depth < 8 do
        if current == self.frame then return true end
        local name = nil
        if type(current.GetName) == "function" then
            local ok, value = pcall(current.GetName, current)
            if ok then name = value end
        end
        if name and string.find(name, "^UIProbe") then
            return true
        end
        if type(current.GetParent) ~= "function" then break end
        local ok, parent = pcall(current.GetParent, current)
        if not ok then break end
        current = parent
        depth = depth + 1
    end
    return false
end

function UI:ResetAfterWipe()
    self.currentSessionID = nil
    self.filtered = {}
    self.selectedRecord = nil
    self.lastKnownRecordCount = 0
    self.recordTextCache = setmetatable({}, { __mode = "k" })
    self.copyBuild = nil
    self.copyBuilding = false
    self.pendingMouseTrace = false
    self.pendingMouseFrame = nil
    if self.detailLabel then self.detailLabel:SetText("Selected record details") end
    if self.detailEdit then
        self.detailEdit:ClearFocus()
        if type(self.detailEdit.HighlightText) == "function" then self.detailEdit:HighlightText(0, 0) end
        self.detailEdit:SetText(self:BuildRecordDetail(nil))
        self.detailEdit:SetCursorPosition(0)
    end
    self:UpdateScrollRange()
    self:RefreshRows()
    self:RefreshStatus()
end

function UI:ResetAfterFactoryReset()
    self.paused = false
    self.follow = true
    self.viewMode = "actors"
    self.wipeConfirmUntil = 0
    self.parked = false
    if self.pauseButton then self.pauseButton:SetText("Pause View") end
    if self.followButton then self.followButton:SetText("Follow: ON") end
    if self.signalButton then self.signalButton:SetText("View: TOUCHES") end
    if self.wipeButton then self.wipeButton:SetText("Wipe Sessions") end
    if self.filterBox then self.filterBox:SetText(""); self.filterBox:ClearFocus() end
    if self.markBox then self.markBox:SetText(""); self.markBox:ClearFocus() end
    if self.parkTab then self.parkTab:Hide() end
    self:ResetAfterWipe()
    self:ResetPosition()
end

function UI:BrowseSession(delta)
    UIProbe.Recorder:Initialize()
    local sessions = UIProbeDB.sessions or {}
    local id = tonumber(self.currentSessionID) or ((UIProbeDB.nextSessionID or 1) - 1)
    local limit = (UIProbeDB.nextSessionID or 1) - 1
    local candidate = id + delta
    while candidate >= 1 and candidate <= limit do
        if sessions[candidate] then
            self.currentSessionID = candidate
            self.copyBuild = nil
            self.copyBuilding = false
            self.selectedRecord = nil
            self.detailLabel:SetText("Selected record details")
            self.detailEdit:SetText(self:BuildRecordDetail(nil))
            self:RebuildFiltered()
            return
        end
        candidate = candidate + delta
    end
end

function UI:ArmMouseTrace()
    if type(GetTime) ~= "function" then
        UIProbe:Print("Trace Mouse unavailable: GetTime missing.")
        return
    end
    self.pendingMouseTrace = true
    self.pendingMouseFrame = nil
    self.pendingMouseSince = 0
    self.pendingMouseDeadline = GetTime() + 8
    UIProbe:Print("Trace Mouse armed. Move the cursor onto the target frame and hold it there briefly.")
end

function UI:ProcessPendingMouseTrace()
    if not self.pendingMouseTrace or type(GetTime) ~= "function" or type(GetMouseFocus) ~= "function" then return end
    local now = GetTime()
    if now > (self.pendingMouseDeadline or 0) then
        self.pendingMouseTrace = false
        self.pendingMouseFrame = nil
        UIProbe:Print("Trace Mouse arm timed out.")
        return
    end

    local ok, frame = pcall(GetMouseFocus)
    if not ok or not frame or frame == WorldFrame or self:IsOwnFrame(frame) then
        self.pendingMouseFrame = nil
        self.pendingMouseSince = 0
        return
    end

    if frame ~= self.pendingMouseFrame then
        self.pendingMouseFrame = frame
        self.pendingMouseSince = now
        return
    end

    if now - (self.pendingMouseSince or now) >= 0.12 then
        self.pendingMouseTrace = false
        self.pendingMouseFrame = nil
        UIProbe:StartFrameTrace(frame)
    end
end

function UI:CreateRow(parent, index)
    local row = CreateFrame("Button", "UIProbeRecordRow" .. tostring(index), parent)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 4, -((index - 1) * ROW_HEIGHT) - 2)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4, -((index - 1) * ROW_HEIGHT) - 2)

    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints(row)
    highlight:SetTexture(1, 1, 1, 0.08)

    local seq = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    seq:SetPoint("LEFT", row, "LEFT", 2, 0)
    seq:SetWidth(42)
    seq:SetJustifyH("RIGHT")
    row.seq = seq

    local tm = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    tm:SetPoint("LEFT", seq, "RIGHT", 8, 0)
    tm:SetWidth(55)
    tm:SetJustifyH("RIGHT")
    row.time = tm

    local kind = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    kind:SetPoint("LEFT", tm, "RIGHT", 10, 0)
    kind:SetWidth(100)
    kind:SetJustifyH("LEFT")
    row.kind = kind

    local action = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    action:SetPoint("LEFT", kind, "RIGHT", 8, 0)
    action:SetWidth(210)
    action:SetJustifyH("LEFT")
    row.action = action

    local owner = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    owner:SetPoint("LEFT", action, "RIGHT", 8, 0)
    owner:SetWidth(105)
    owner:SetJustifyH("LEFT")
    row.owner = owner

    local actor = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    actor:SetPoint("LEFT", owner, "RIGHT", 8, 0)
    actor:SetWidth(120)
    actor:SetJustifyH("LEFT")
    row.actor = actor

    local diff = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    diff:SetPoint("LEFT", actor, "RIGHT", 8, 0)
    diff:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    diff:SetJustifyH("LEFT")
    row.diff = diff

    row:SetScript("OnClick", function(self)
        if self.record then
            UI.detailLabel:SetText("Selected record details")
            UI:SelectRecord(self.record)
        end
    end)

    return row
end

local function getHelpTooltip()
    if UI.helpTooltip then return UI.helpTooltip end
    local tip = CreateFrame("GameTooltip", "UIProbeHelpTooltip", UIParent, "GameTooltipTemplate")
    tip:SetFrameStrata("TOOLTIP")
    UI.helpTooltip = tip
    return tip
end

local function attachTooltip(button, title, body)
    if not button then return end
    button:SetScript("OnEnter", function(self)
        local tip = getHelpTooltip()
        tip:SetOwner(self, "ANCHOR_RIGHT")
        tip:SetText(tostring(title or "UIProbe"), 1, 0.82, 0, 1, true)
        if body and body ~= "" then
            tip:AddLine(tostring(body), 1, 1, 1, true)
        end
        tip:Show()
    end)
    button:SetScript("OnLeave", function()
        local tip = UI.helpTooltip
        if tip then tip:Hide() end
    end)
end

local function makeButton(parent, text, width, tooltipTitle, tooltipBody)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetWidth(width or 100)
    b:SetHeight(22)
    b:SetText(text)
    if tooltipTitle or tooltipBody then
        attachTooltip(b, tooltipTitle or text, tooltipBody)
    end
    return b
end

function UI:SavePosition()
    if not self.frame or self.parked then return end
    if not UIProbeDB or not UIProbeDB.settings then return end
    local point, _, relativePoint, x, y = self.frame:GetPoint(1)
    if not point then return end
    UIProbeDB.settings.windowPosition = {
        point = point,
        relativePoint = relativePoint or point,
        x = tonumber(x) or 0,
        y = tonumber(y) or 0,
    }
end

function UI:ApplySavedPosition()
    if not self.frame then return end
    local pos = UIProbeDB and UIProbeDB.settings and UIProbeDB.settings.windowPosition or nil
    self.frame:ClearAllPoints()
    if pos and pos.point then
        self.frame:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, tonumber(pos.x) or 0, tonumber(pos.y) or 0)
    else
        self.frame:SetPoint(DEFAULT_WINDOW_POINT, UIParent, DEFAULT_WINDOW_RELATIVE_POINT, DEFAULT_WINDOW_X, DEFAULT_WINDOW_Y)
    end
end

function UI:ResetPosition()
    if UIProbe.Recorder then UIProbe.Recorder:Initialize() end
    if UIProbeDB and UIProbeDB.settings then
        UIProbeDB.settings.windowPosition = nil
    end
    self:Create()
    self.parked = false
    if self.parkTab then self.parkTab:Hide() end
    self.frame:SetClampedToScreen(true)
    self.frame:ClearAllPoints()
    self.frame:SetPoint(DEFAULT_WINDOW_POINT, UIParent, DEFAULT_WINDOW_RELATIVE_POINT, DEFAULT_WINDOW_X, DEFAULT_WINDOW_Y)
    self.frame:Show()
end

function UI:Park()
    self:Create()
    self.parked = true
    self.frame:Hide()
    if self.parkTab then self.parkTab:Show() end
end

function UI:Unpark()
    self:Create()
    self.parked = false
    if self.parkTab then self.parkTab:Hide() end
    self:ApplySavedPosition()
    self.frame:Show()
end

function UI:Create()
    if self.initialized then return end
    self.initialized = true

    local frame = CreateFrame("Frame", "UIProbeMainFrame", UIParent)
    frame:SetWidth(930)
    frame:SetHeight(700)
    frame:SetFrameStrata("DIALOG")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); UI:SavePosition() end)
    frame:SetClampedToScreen(true)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    frame:Hide()
    self.frame = frame
    self:ApplySavedPosition()
    frame:SetScript("OnUpdate", function()
        UI:ProcessCopyBuild()
        UI:ProcessPendingMouseTrace()
        if UI.wipeConfirmUntil and UI.wipeConfirmUntil > 0 and type(GetTime) == "function" and GetTime() > UI.wipeConfirmUntil then
            UI.wipeConfirmUntil = 0
            if UI.wipeButton then UI.wipeButton:SetText("Wipe Sessions") end
        end
    end)

    local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -16)
    title:SetText("UIProbe Live Forensic Console")

    local close = CreateFrame("Button", "UIProbeCloseButton", frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -5, -5)
    attachTooltip(close, "Close console", "Hide the UIProbe window. Active recording/tracing continues until you press Stop or use /uip stop.")

    local parkButton = makeButton(frame, "Park", 52, "Park console", "Hide the large console and leave a small screen-edge tab. Recording/tracing continues, so the center of the UI is free for mouse inspection.")
    parkButton:SetHeight(20)
    parkButton:SetPoint("TOPRIGHT", close, "TOPLEFT", -2, -2)
    parkButton:SetScript("OnClick", function() UI:Park() end)

    local parkTab = makeButton(UIParent, "< UIProbe", 78, "Restore UIProbe", "Bring the parked UIProbe console back to its saved position.")
    parkTab:SetHeight(24)
    parkTab:SetPoint("RIGHT", UIParent, "RIGHT", 0, 90)
    parkTab:SetFrameStrata("DIALOG")
    parkTab:SetScript("OnClick", function() UI:Unpark() end)
    parkTab:Hide()
    self.parkTab = parkTab

    local status = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    status:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -7)
    status:SetPoint("RIGHT", frame, "RIGHT", -18, 0)
    status:SetJustifyH("LEFT")
    self.statusText = status

    local traceButton = makeButton(frame, "Trace Tooltip", 105, "Trace Tooltip", "Start a tooltip-focused forensic session. Records GameTooltip operations, callers, context owners, diffs, and relevant attribution evidence.")
    traceButton:SetPoint("TOPLEFT", status, "BOTTOMLEFT", 0, -10)
    traceButton:SetScript("OnClick", function() UIProbe:StartTooltipTrace() UI:OnSessionChanged(UIProbe.Recorder.current) end)

    local recorderButton = makeButton(frame, "Start Recorder", 105, "Start Recorder", "Start the broad forensic recorder: tooltip activity, curated events, mouse context, frame discovery, and related evidence.")
    recorderButton:SetPoint("LEFT", traceButton, "RIGHT", 6, 0)
    recorderButton:SetScript("OnClick", function() UIProbe:StartRecorder() UI:OnSessionChanged(UIProbe.Recorder.current) end)

    local stopButton = makeButton(frame, "Stop", 70, "Stop", "Stop the active UIProbe session and finalize its summary. This does not close the console.")
    stopButton:SetPoint("LEFT", recorderButton, "RIGHT", 6, 0)
    stopButton:SetScript("OnClick", function() UIProbe:StopSession("user") UI:OnSessionChanged(UIProbe.Recorder.current) end)

    local pauseButton = makeButton(frame, "Pause View", 95, "Pause View", "Freeze live list refreshing so rows stop moving while recording continues in the background. Press again to resume display updates.")
    pauseButton:SetPoint("LEFT", stopButton, "RIGHT", 14, 0)
    pauseButton:SetScript("OnClick", function()
        UI.paused = not UI.paused
        if not UI.paused then UI:RebuildFiltered() else UI:RefreshStatus() end
    end)
    self.pauseButton = pauseButton

    local followButton = makeButton(frame, "Follow: ON", 90, "Follow", "When ON, keep the record list scrolled to the newest matching entry. Turn OFF to inspect older rows without being pulled back down.")
    followButton:SetPoint("LEFT", pauseButton, "RIGHT", 6, 0)
    followButton:SetScript("OnClick", function()
        UI.follow = not UI.follow
        if UI.follow then UI:ScrollToBottom() end
        UI:RefreshStatus()
    end)
    self.followButton = followButton

    local signalButton = makeButton(frame, "View: TOUCHES", 105, "View mode", "Cycle TOUCHES, SIGNAL, and ALL views. TOUCHES emphasizes attributable UI mutations; SIGNAL keeps important forensic events; ALL shows the broadest record set.")
    signalButton:SetPoint("LEFT", followButton, "RIGHT", 6, 0)
    signalButton:SetScript("OnClick", function()
        if UI.viewMode == "actors" then
            UI.viewMode = "signal"
        elseif UI.viewMode == "signal" then
            UI.viewMode = "all"
        else
            UI.viewMode = "actors"
        end
        UI:RebuildFiltered()
    end)
    self.signalButton = signalButton

    local prevButton = makeButton(frame, "< Session", 80, "Previous Session", "Browse backward through stored UIProbe sessions without changing the active recorder state.")
    prevButton:SetPoint("LEFT", signalButton, "RIGHT", 14, 0)
    prevButton:SetScript("OnClick", function() UI:BrowseSession(-1) end)

    local nextButton = makeButton(frame, "Session >", 80, "Next Session", "Browse forward through stored UIProbe sessions without changing the active recorder state.")
    nextButton:SetPoint("LEFT", prevButton, "RIGHT", 4, 0)
    nextButton:SetScript("OnClick", function() UI:BrowseSession(1) end)

    local inspectMouseButton = makeButton(frame, "Inspect Mouse", 100, "Inspect Mouse", "Take a one-shot forensic snapshot of the frame currently under the mouse, including frame identity, scripts, ownership attribution, and regions.")
    inspectMouseButton:SetPoint("TOPLEFT", traceButton, "BOTTOMLEFT", 0, -8)
    inspectMouseButton:SetScript("OnClick", function() UIProbe:InspectMouse() end)

    local traceMouseButton = makeButton(frame, "Trace Mouse", 95, "Trace Mouse", "Arm a frame-forensic trace for the next non-UIProbe frame under the mouse. Move to the target after clicking this button.")
    traceMouseButton:SetPoint("LEFT", inspectMouseButton, "RIGHT", 6, 0)
    traceMouseButton:SetScript("OnClick", function()
        UI:ArmMouseTrace()
    end)

    local snapAllButton = makeButton(frame, "Snap All", 75, "Snapshot All", "Capture a broad frame-state snapshot for later comparison. Useful before changing settings, opening panels, or reproducing a UI problem.")
    snapAllButton:SetPoint("LEFT", traceMouseButton, "RIGHT", 6, 0)
    snapAllButton:SetScript("OnClick", function() UIProbe:CaptureSnapshot("all") end)

    local snapMouseButton = makeButton(frame, "Snap Mouse", 88, "Snapshot Mouse", "Capture a snapshot of the frame currently under the mouse for later diffing.")
    snapMouseButton:SetPoint("LEFT", snapAllButton, "RIGHT", 6, 0)
    snapMouseButton:SetScript("OnClick", function() UIProbe:CaptureSnapshot("mouse") end)

    local eventsButton = makeButton(frame, "Events", 70, "Events", "Start or enable curated event tracing. UIProbe coalesces noisy events where practical to preserve useful forensic signal.")
    eventsButton:SetPoint("LEFT", snapMouseButton, "RIGHT", 12, 0)
    eventsButton:SetScript("OnClick", function() UIProbe:StartEventTrace(false) end)

    local profileButton = makeButton(frame, "Profile", 70, "Profile", "Capture available performance/profiling information, using the frame under the mouse when relevant. Detailed CPU data requires WoW scriptProfile to be enabled.")
    profileButton:SetPoint("LEFT", eventsButton, "RIGHT", 6, 0)
    profileButton:SetScript("OnClick", function()
        local f = type(GetMouseFocus) == "function" and GetMouseFocus() or nil
        UIProbe:Profile(f)
    end)

    local errorsButton = makeButton(frame, "Errors: OFF", 95, "Error timeline", "Toggle UIProbe error capture. When enabled, Lua errors are added to the forensic timeline instead of being isolated from surrounding UI activity.")
    errorsButton:SetPoint("LEFT", profileButton, "RIGHT", 6, 0)
    errorsButton:SetScript("OnClick", function(self)
        if UIProbe.ErrorTrace.enabled then
            UIProbe.ErrorTrace:Disable()
            self:SetText("Errors: OFF")
        else
            local ok = UIProbe.ErrorTrace:Enable()
            if ok then self:SetText("Errors: ON") end
        end
    end)
    self.errorsButton = errorsButton

    local diffButton = makeButton(frame, "Diff Last2", 85, "Diff Last 2", "Compare the two newest snapshots in the current session and record their frame/state differences.")
    diffButton:SetPoint("LEFT", errorsButton, "RIGHT", 6, 0)
    diffButton:SetScript("OnClick", function()
        local session = UI:GetSession()
        if not session or not session.snapshots then return end
        local ids = {}
        for id in pairs(session.snapshots) do ids[#ids + 1] = tonumber(id) end
        table.sort(ids)
        if table.getn(ids) >= 2 then
            UIProbe:CompareSnapshots(ids[table.getn(ids)-1], ids[table.getn(ids)])
        else
            UIProbe:Print("Need two snapshots in the same session.")
        end
    end)

    local filterLabel = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    filterLabel:SetPoint("TOPLEFT", inspectMouseButton, "BOTTOMLEFT", 0, -11)
    filterLabel:SetText("Filter:")

    local filterBox = CreateFrame("EditBox", "UIProbeFilterBox", frame, "InputBoxTemplate")
    filterBox:SetWidth(235)
    filterBox:SetHeight(20)
    filterBox:SetPoint("LEFT", filterLabel, "RIGHT", 7, 0)
    filterBox:SetAutoFocus(false)
    filterBox:SetScript("OnEnterPressed", function(self) self:ClearFocus(); UI:RebuildFiltered() end)
    filterBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    filterBox:SetScript("OnTextChanged", function() if not UI.paused then UI:RebuildFiltered() end end)
    self.filterBox = filterBox

    local clearFilter = makeButton(frame, "Clear", 55, "Clear Filter", "Clear the record-list text filter and rebuild the visible results.")
    clearFilter:SetPoint("LEFT", filterBox, "RIGHT", 5, 0)
    clearFilter:SetScript("OnClick", function() filterBox:SetText(""); filterBox:ClearFocus(); UI:RebuildFiltered() end)

    local markLabel = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    markLabel:SetPoint("LEFT", clearFilter, "RIGHT", 18, 0)
    markLabel:SetText("Marker:")

    local markBox = CreateFrame("EditBox", "UIProbeMarkBox", frame, "InputBoxTemplate")
    markBox:SetWidth(220)
    markBox:SetHeight(20)
    markBox:SetPoint("LEFT", markLabel, "RIGHT", 7, 0)
    markBox:SetAutoFocus(false)
    markBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    self.markBox = markBox

    local markButton = makeButton(frame, "Add Mark", 75, "Add Marker", "Insert your marker text into the active session timeline so later evidence can be correlated with what you were doing.")
    markButton:SetPoint("LEFT", markBox, "RIGHT", 5, 0)
    local function addMark()
        local text = UIProbe.Util:Trim(markBox:GetText() or "")
        if text == "" then return end
        if not UIProbe.active then
            UIProbe:Print("Start a session before adding a marker.")
            return
        end
        UIProbe.Recorder:Mark(text)
        markBox:SetText("")
        markBox:ClearFocus()
    end
    markButton:SetScript("OnClick", addMark)
    markBox:SetScript("OnEnterPressed", addMark)

    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", filterLabel, "BOTTOMLEFT", 0, -11)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -34, -151)
    header:SetHeight(18)

    local hSeq = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    hSeq:SetPoint("LEFT", header, "LEFT", 6, 0); hSeq:SetWidth(40); hSeq:SetJustifyH("RIGHT"); hSeq:SetText("#")
    local hTime = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    hTime:SetPoint("LEFT", hSeq, "RIGHT", 8, 0); hTime:SetWidth(55); hTime:SetJustifyH("RIGHT"); hTime:SetText("Time")
    local hKind = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    hKind:SetPoint("LEFT", hTime, "RIGHT", 10, 0); hKind:SetWidth(100); hKind:SetJustifyH("LEFT"); hKind:SetText("Kind")
    local hAction = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    hAction:SetPoint("LEFT", hKind, "RIGHT", 8, 0); hAction:SetWidth(210); hAction:SetJustifyH("LEFT"); hAction:SetText("Operation / Event")
    local hOwner = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    hOwner:SetPoint("LEFT", hAction, "RIGHT", 8, 0); hOwner:SetWidth(105); hOwner:SetJustifyH("LEFT"); hOwner:SetText("Target")
    local hActor = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    hActor:SetPoint("LEFT", hOwner, "RIGHT", 8, 0); hActor:SetWidth(120); hActor:SetJustifyH("LEFT"); hActor:SetText("Caller addon")
    local hDiff = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    hDiff:SetPoint("LEFT", hActor, "RIGHT", 8, 0); hDiff:SetText("Diff")

    local list = CreateFrame("Frame", "UIProbeRecordList", frame)
    list:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    list:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -34, -173)
    list:SetHeight(ROW_HEIGHT * ROW_COUNT + 4)
    self.listFrame = list

    local i
    for i = 1, ROW_COUNT do
        self.rows[i] = self:CreateRow(list, i)
    end

    -- Do not use UIPanelScrollBarTemplate here. On WotLK 3.3.5 its inherited
    -- OnValueChanged expects the Slider parent to implement SetVerticalScroll(),
    -- which is only true when Blizzard creates it as part of a ScrollFrame.
    local scrollUp = makeButton(frame, "^", 20, "Scroll Up", "Move the record list upward by a few entries and disable automatic follow mode.")
    scrollUp:SetHeight(18)
    scrollUp:SetPoint("TOPRIGHT", list, "TOPRIGHT", 23, 0)

    local scrollDown = makeButton(frame, "v", 20, "Scroll Down", "Move the record list downward by a few entries. Reaching the bottom re-enables automatic follow mode.")
    scrollDown:SetHeight(18)
    scrollDown:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", 23, 0)

    local scrollBar = CreateFrame("Slider", "UIProbeRecordScrollBar", frame)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetWidth(14)
    scrollBar:SetPoint("TOP", scrollUp, "BOTTOM", 0, -2)
    scrollBar:SetPoint("BOTTOM", scrollDown, "TOP", 0, 2)
    scrollBar:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 8, edgeSize = 8,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    scrollBar:SetBackdropColor(0, 0, 0, 0.45)
    scrollBar:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
    local thumb = scrollBar:GetThumbTexture()
    if thumb then
        thumb:SetWidth(18)
        thumb:SetHeight(24)
    end
    scrollBar:SetMinMaxValues(0, 0)
    scrollBar:SetValueStep(1)
    scrollBar:SetScript("OnValueChanged", function(self, value)
        if not UI.follow then
            UI:RefreshRows()
        else
            local _, maxValue = self:GetMinMaxValues()
            if math.floor(value + 0.5) < math.floor(maxValue + 0.5) then
                UI.follow = false
                UI:RefreshStatus()
            end
            UI:RefreshRows()
        end
    end)
    scrollBar:SetValue(0)
    self.scrollBar = scrollBar

    scrollUp:SetScript("OnClick", function()
        UI.follow = false
        local value = tonumber(scrollBar:GetValue()) or 0
        scrollBar:SetValue(value - 3)
        UI:RefreshStatus()
    end)
    scrollDown:SetScript("OnClick", function()
        local value = tonumber(scrollBar:GetValue()) or 0
        local _, maxValue = scrollBar:GetMinMaxValues()
        value = value + 3
        if value >= maxValue then
            value = maxValue
            UI.follow = true
        else
            UI.follow = false
        end
        scrollBar:SetValue(value)
        UI:RefreshStatus()
    end)

    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        local value = scrollBar:GetValue() or 0
        local minValue, maxValue = scrollBar:GetMinMaxValues()
        value = value - delta * 3
        if value < minValue then value = minValue end
        if value > maxValue then value = maxValue end
        UI.follow = (value >= maxValue)
        scrollBar:SetValue(value)
        UI:RefreshStatus()
    end)

    local detailLabel = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    detailLabel:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -12)
    detailLabel:SetText("Selected record details")
    self.detailLabel = detailLabel

    -- Keep the action row physically outside the selectable EditBox scroll region.
    -- On the 3.3.5 client a very tall multiline EditBox can otherwise win mouse
    -- hit-testing near the top edge of its ScrollFrame after HighlightText().
    local detailActionBar = CreateFrame("Frame", nil, frame)
    detailActionBar:SetHeight(24)
    detailActionBar:SetPoint("TOPLEFT", detailLabel, "BOTTOMLEFT", 0, -4)
    detailActionBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, -4)
    detailActionBar:SetFrameLevel(frame:GetFrameLevel() + 20)
    self.detailActionBar = detailActionBar

    local copyView = makeButton(detailActionBar, "Copy View", 85, "Copy View", "Build a selectable plain-text forensic view of the current session/filter. The text is prepared incrementally so large sessions do not freeze the UI.")
    copyView:SetPoint("RIGHT", detailActionBar, "RIGHT", 0, 0)
    copyView:SetFrameLevel(detailActionBar:GetFrameLevel() + 1)
    copyView:SetScript("OnClick", function()
        if UI.detailEdit then UI.detailEdit:ClearFocus() end
        UI:ShowCopyView()
    end)

    local wipeData = makeButton(detailActionBar, "Wipe Sessions", 100, "Wipe Sessions", "Erase all stored capture sessions/history and reset session numbering. UIProbe settings, preferences, and window position are preserved. Requires a second click within 5 seconds.")
    wipeData:SetPoint("RIGHT", copyView, "LEFT", -6, 0)
    wipeData:SetFrameLevel(detailActionBar:GetFrameLevel() + 1)
    wipeData:SetScript("OnClick", function(self)
        if UI.detailEdit then UI.detailEdit:ClearFocus() end
        if UIProbe.active then
            UIProbe:Print("Stop the active session before wiping stored sessions.")
            return
        end
        local now = type(GetTime) == "function" and GetTime() or 0
        if UI.wipeConfirmUntil and UI.wipeConfirmUntil > now then
            UI.wipeConfirmUntil = 0
            self:SetText("Wipe Sessions")
            UIProbe:WipeData()
        else
            UI.wipeConfirmUntil = now + 5
            self:SetText("CONFIRM WIPE")
            UIProbe:Print("Click Wipe Sessions again within 5 seconds to erase all stored UIProbe sessions. Settings are preserved.")
        end
    end)
    self.wipeButton = wipeData

    local detailScroll = CreateFrame("ScrollFrame", "UIProbeDetailScroll", frame, "UIPanelScrollFrameTemplate")
    detailScroll:SetPoint("TOPLEFT", detailActionBar, "BOTTOMLEFT", 0, -5)
    detailScroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -34, 38)
    detailScroll:SetFrameLevel(frame:GetFrameLevel() + 2)

    local detailEdit = CreateFrame("EditBox", "UIProbeDetailEdit", detailScroll)
    detailEdit:SetMultiLine(true)
    detailEdit:SetAutoFocus(false)
    detailEdit:SetFontObject(ChatFontNormal)
    detailEdit:SetWidth(850)
    detailEdit:SetHeight(140)
    detailEdit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    detailEdit:SetScript("OnEditFocusLost", function(self)
        -- Drop the giant Ctrl+A selection as soon as focus moves elsewhere so it
        -- cannot continue behaving like an invisible interactive sheet.
        if type(self.HighlightText) == "function" then self:HighlightText(0, 0) end
    end)
    detailEdit:SetScript("OnTextChanged", function(self)
        if UI.copyBuilding then return end
        local text = self:GetText() or ""
        local _, breaks = string.gsub(text, "\n", "\n")
        local height = ((breaks or 0) + 2) * 14 + 18
        if height < 140 then height = 140 end
        if height > 20000 then height = 20000 end
        self:SetHeight(height)
        detailScroll:UpdateScrollChildRect()
    end)
    detailScroll:SetScrollChild(detailEdit)
    self.detailScroll = detailScroll
    self.detailEdit = detailEdit
    detailEdit:SetText(self:BuildRecordDetail(nil))

    local footer = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 18, 16)
    footer:SetText("Raw evidence is saved to UIProbeDB. Passive mouse tracking is observation-only; Trace Mouse explicitly arms one target.")

    frame:SetScript("OnShow", function()
        UIProbe.Recorder:Initialize()
        local current = UIProbe.Recorder.current
        if current then
            UI.currentSessionID = current.id
        elseif not UI.currentSessionID and UIProbeDB and UIProbeDB.nextSessionID then
            local lastID = (tonumber(UIProbeDB.nextSessionID) or 1) - 1
            if lastID >= 1 and UIProbeDB.sessions and UIProbeDB.sessions[lastID] then
                UI.currentSessionID = lastID
            end
        end
        UI.detailLabel:SetText("Selected record details")
        UI:RebuildFiltered()
    end)
end

function UI:Toggle()
    self:Create()
    if self.parked then
        self:Unpark()
    elseif self.frame:IsShown() then
        self.frame:Hide()
    else
        self.frame:Show()
    end
end

function UI:Show()
    self:Create()
    if self.parked then
        self:Unpark()
    else
        self.frame:Show()
    end
end
