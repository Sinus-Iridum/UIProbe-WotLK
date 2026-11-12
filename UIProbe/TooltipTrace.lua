UIProbe = UIProbe or {}
UIProbe.TooltipTrace = UIProbe.TooltipTrace or {}

local Trace = UIProbe.TooltipTrace

Trace.active = false
Trace.hooksInstalled = false
Trace.hookedMethods = {}
Trace.hookErrors = {}
Trace.elapsed = 0
Trace.lastSnapshot = nil
Trace.inHook = false

local METHODS = {
    "SetOwner",
    "SetText",
    "AddLine",
    "AddDoubleLine",
    "SetUnit",
    "SetUnitAura",
    "SetUnitBuff",
    "SetUnitDebuff",
    "SetSpell",
    "SetItem",
    "SetHyperlink",
    "ClearLines",
    "Show",
    "Hide",
}

local function safeText(fontString)
    if not fontString or type(fontString.GetText) ~= "function" then
        return nil
    end
    local ok, value = pcall(fontString.GetText, fontString)
    if not ok then
        return nil
    end
    if value == "" then
        return ""
    end
    return value
end

function Trace:Snapshot(tooltip)
    tooltip = tooltip or GameTooltip
    if not tooltip then
        return nil
    end

    local name = "GameTooltip"
    if type(tooltip.GetName) == "function" then
        local ok, value = pcall(tooltip.GetName, tooltip)
        if ok and value and value ~= "" then
            name = value
        end
    end

    local numLines = 0
    if type(tooltip.NumLines) == "function" then
        local ok, value = pcall(tooltip.NumLines, tooltip)
        if ok and tonumber(value) then
            numLines = tonumber(value)
        end
    end

    local snapshot = {
        tooltip = name,
        numLines = numLines,
        lines = {},
    }

    local i
    for i = 1, numLines do
        local left = _G[name .. "TextLeft" .. i]
        local right = _G[name .. "TextRight" .. i]
        snapshot.lines[i] = {
            i = i,
            left = UIProbe.Util:Truncate(safeText(left), 2048),
            right = UIProbe.Util:Truncate(safeText(right), 2048),
        }
    end

    return snapshot
end

function Trace:SnapshotKey(snapshot)
    if not snapshot then
        return "<nil>"
    end
    local parts = { tostring(snapshot.numLines or 0) }
    local i
    for i = 1, (snapshot.numLines or 0) do
        local line = snapshot.lines and snapshot.lines[i] or nil
        parts[#parts + 1] = line and tostring(line.left or "") or ""
        parts[#parts + 1] = "\031"
        parts[#parts + 1] = line and tostring(line.right or "") or ""
        parts[#parts + 1] = "\030"
    end
    return table.concat(parts)
end

function Trace:Diff(before, after)
    local changes = {}
    local beforeCount = before and before.numLines or 0
    local afterCount = after and after.numLines or 0
    local maxLines = beforeCount
    if afterCount > maxLines then
        maxLines = afterCount
    end

    local i
    for i = 1, maxLines do
        local b = before and before.lines and before.lines[i] or nil
        local a = after and after.lines and after.lines[i] or nil
        local bl = b and b.left or nil
        local br = b and b.right or nil
        local al = a and a.left or nil
        local ar = a and a.right or nil

        if bl ~= al then
            table.insert(changes, { line = i, side = "LEFT", before = bl, after = al })
        end
        if br ~= ar then
            table.insert(changes, { line = i, side = "RIGHT", before = br, after = ar })
        end
    end

    return changes
end

function Trace:GetOwnerDescriptor(tooltip)
    if not tooltip or type(tooltip.GetOwner) ~= "function" then
        return nil
    end
    local ok, owner = pcall(tooltip.GetOwner, tooltip)
    if not ok or not owner then
        return nil
    end
    return UIProbe.FrameRegistry:Describe(owner)
end

function Trace:ResolveAura(method, args)
    if not args then
        return nil
    end

    local unit = args[1]
    local key = args[2]
    if not unit or key == nil then
        return nil
    end

    local query
    if method == "SetUnitAura" then
        query = UnitAura
    elseif method == "SetUnitBuff" then
        query = UnitBuff
    elseif method == "SetUnitDebuff" then
        query = UnitDebuff
    end
    if type(query) ~= "function" then
        return nil
    end

    local ok
    local name, rank, icon, count, debuffType, duration, expirationTime, caster, isStealable, shouldConsolidate, spellID

    if type(key) == "number" then
        ok, name, rank, icon, count, debuffType, duration, expirationTime, caster, isStealable, shouldConsolidate, spellID = pcall(query, unit, key, args[3])
    else
        ok, name, rank, icon, count, debuffType, duration, expirationTime, caster, isStealable, shouldConsolidate, spellID = pcall(query, unit, key, args[3], args[4])
    end

    if not ok or not name then
        return {
            unit = unit,
            key = key,
            queryFailed = not ok,
        }
    end

    local casterName
    if caster and type(UnitName) == "function" then
        local nameOK, resolved = pcall(UnitName, caster)
        if nameOK then
            casterName = resolved
        end
    end

    return {
        unit = unit,
        key = key,
        filter = type(key) == "number" and args[3] or args[4],
        name = name,
        rank = rank,
        icon = icon,
        count = count,
        debuffType = debuffType,
        duration = duration,
        expirationTime = expirationTime,
        casterUnit = caster,
        casterName = casterName,
        isStealable = isStealable,
        shouldConsolidate = shouldConsolidate,
        spellID = spellID,
    }
end

local function compactTouchChain(stack)
    local limit = tonumber(UIProbeDB and UIProbeDB.settings and UIProbeDB.settings.maxTouchChain) or 6
    local attrs = UIProbe.Util:StackAttributions(stack, limit)
    local out = {}
    local seen = {}
    local i
    for i = 1, table.getn(attrs) do
        local a = attrs[i]
        local label = a and a.addon or nil
        if label and not seen[label] then
            seen[label] = true
            out[#out + 1] = label
        end
    end
    return out
end

local function frameTraceRelated(ownerDesc, mouseDesc, trigger)
    if UIProbe.mode ~= "frame-forensic" then return true end
    if not UIProbe.FrameTrace or not UIProbe.FrameTrace.active or not UIProbe.FrameTrace.targetID then return true end
    local targetID = UIProbe.FrameTrace.targetID
    if ownerDesc and ownerDesc.id == targetID then return true end
    if mouseDesc and mouseDesc.id == targetID then return true end
    if trigger and trigger.frame and trigger.frame.id == targetID then return true end
    return false
end

function Trace:RecordCall(method, tooltip, ...)
    if not self.active or self.inHook then
        return
    end

    self.inHook = true

    -- Capture the hook stack before snapshot/diff work pushes the original
    -- caller farther away. This is our best evidence for who touched the tooltip.
    local callStack = UIProbe.Util:GetStack(24)
    local caller = UIProbe.Util:AttributionFromStack(callStack)

    local argsRaw = { ... }
    local args = UIProbe.Util:PackArgs(...)
    local before = self.lastSnapshot
    local after = self:Snapshot(tooltip)
    local diff = self:Diff(before, after)
    local ownerDesc = self:GetOwnerDescriptor(tooltip)
    local mouseDesc = UIProbe.FrameRegistry:GetMouseDescriptor()
    local trigger = UIProbe.FrameTrace and UIProbe.FrameTrace:GetRecentTrigger(0.35) or nil

    -- Recorder mode is intended for broad live observation. Avoid spending the
    -- buffer on no-op Show/Hide churn there. Tooltip-forensic mode remains
    -- exhaustive and keeps every hooked call.
    local shouldRecord = true
    if UIProbe.mode == "forensic-recorder" then
        if method == "Hide" then
            shouldRecord = false
        elseif (method == "Show" or method == "ClearLines" or method == "SetText") and table.getn(diff) == 0 then
            shouldRecord = false
        end
    end

    if not frameTraceRelated(ownerDesc, mouseDesc, trigger) then
        shouldRecord = false
    end

    local data = {
        operation = "GameTooltip:" .. method,
        target = UIProbe.FrameRegistry:Describe(tooltip),
        args = args,
        tooltipOwner = ownerDesc,
        mouseFocus = mouseDesc,
        diff = diff,
        caller = caller,
        touchChain = compactTouchChain(callStack),
        trigger = trigger,
    }

    -- Full raw stacks are expensive in SavedVariables. Preserve them for the
    -- dedicated tooltip-forensic mode and for the high-value content setters.
    if UIProbe.mode == "tooltip-forensic"
        or method == "SetUnitAura" or method == "SetUnitBuff" or method == "SetUnitDebuff"
        or method == "SetUnit" or method == "SetHyperlink" then
        data.stack = callStack
    end

    if method == "SetUnitAura" or method == "SetUnitBuff" or method == "SetUnitDebuff" then
        data.aura = self:ResolveAura(method, argsRaw)
    end

    if shouldRecord then
        UIProbe.Recorder:Record("TOOLTIP_CALL", data, "TRACE")
    end
    self.lastSnapshot = after
    self.inHook = false
end

function Trace:InstallHooks()
    if self.hooksInstalled then
        return
    end
    self.hooksInstalled = true

    if not GameTooltip then
        self.hookErrors.GameTooltip = "GameTooltip unavailable"
        return
    end

    local function installOne(methodName)
        local ok, err = UIProbe.Compat:SafeHookMethod(GameTooltip, methodName, function(tooltip, ...)
            Trace:RecordCall(methodName, tooltip, ...)
        end)
        if ok then
            Trace.hookedMethods[methodName] = true
        else
            Trace.hookErrors[methodName] = err
        end
    end

    local i
    for i = 1, table.getn(METHODS) do
        installOne(METHODS[i])
    end
end

function Trace:Start()
    self:InstallHooks()
    self.active = true
    self.elapsed = 0
    self.lastSnapshot = self:Snapshot(GameTooltip)

    UIProbe.Recorder:Record("TOOLTIP_TRACE_START", {
        hookedMethods = self.hookedMethods,
        hookErrors = self.hookErrors,
        initialSnapshot = self.lastSnapshot,
    }, "IMPORTANT")
end

function Trace:Stop()
    if not self.active then
        return
    end

    local finalSnapshot = self:Snapshot(GameTooltip)
    local diff = self:Diff(self.lastSnapshot, finalSnapshot)
    if table.getn(diff) > 0 then
        UIProbe.Recorder:Record("TOOLTIP_STATE_CHANGE", {
            source = "stop-snapshot",
            finalSnapshot = finalSnapshot,
            diff = diff,
            tooltipOwner = self:GetOwnerDescriptor(GameTooltip),
            mouseFocus = UIProbe.FrameRegistry:GetMouseDescriptor(),
        }, "MUTATION")
    end

    self.lastSnapshot = finalSnapshot
    self.active = false
    self.elapsed = 0
end

function Trace:Poll()
    if not self.active or self.inHook then
        return
    end

    local current = self:Snapshot(GameTooltip)
    if self:SnapshotKey(current) ~= self:SnapshotKey(self.lastSnapshot) then
        local diff = self:Diff(self.lastSnapshot, current)
        local pollStack = UIProbe.Util:GetStack(12)
        local ownerDesc = self:GetOwnerDescriptor(GameTooltip)
        local mouseDesc = UIProbe.FrameRegistry:GetMouseDescriptor()
        local trigger = UIProbe.FrameTrace and UIProbe.FrameTrace:GetRecentTrigger(0.35) or nil
        if frameTraceRelated(ownerDesc, mouseDesc, trigger) then
            UIProbe.Recorder:Record("TOOLTIP_STATE_CHANGE", {
                source = "poll",
                diff = diff,
                target = UIProbe.FrameRegistry:Describe(GameTooltip),
                tooltipOwner = ownerDesc,
                mouseFocus = mouseDesc,
                caller = UIProbe.Util:AttributionFromStack(pollStack),
                touchChain = compactTouchChain(pollStack),
                trigger = trigger,
            }, "MUTATION")
        end
        self.lastSnapshot = current
    end
end

function Trace:Update(elapsed)
    if not self.active then
        return
    end
    self.elapsed = self.elapsed + (elapsed or 0)
    local interval = tonumber(UIProbeDB and UIProbeDB.settings and UIProbeDB.settings.tooltipPollInterval) or 0.05
    if self.elapsed >= interval then
        self.elapsed = 0
        self:Poll()
    end
end
