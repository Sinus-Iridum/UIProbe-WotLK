UIProbe = UIProbe or {}
UIProbe.Export = UIProbe.Export or {}

local Export = UIProbe.Export

local function bump(map, key, amount)
    if not key then return end
    map[key] = (map[key] or 0) + (tonumber(amount) or 1)
end

local function topList(map, limit)
    local rows = {}
    for key, count in pairs(map or {}) do table.insert(rows, { key = key, count = count }) end
    table.sort(rows, function(a,b) return a.count > b.count end)
    while table.getn(rows) > (limit or 20) do table.remove(rows) end
    return rows
end

function Export:BuildSummary(session)
    if not session then return nil end
    local summary = {
        id = session.id,
        mode = session.mode,
        duration = session.duration,
        recordCount = table.getn(session.records or {}),
        counts = {},
        actors = {},
        elementOwners = {},
        interactions = {},
        frames = {},
        events = {},
        operations = {},
        errors = {},
        snapshots = session.snapshots and table.getn(session.snapshots) or 0,
        diffs = session.diffs and table.getn(session.diffs) or 0,
        frameCreated = 0,
        scriptChanges = 0,
        triggerCount = 0,
        coalescedOccurrences = 0,
        selfMemoryKBStart = session.selfMemoryKBStart,
        selfMemoryKBStop = session.selfMemoryKBStop,
        selfMemoryKBDelta = session.selfMemoryKBDelta,
    }

    local i
    for i = 1, table.getn(session.records or {}) do
        local r = session.records[i]
        local d = r.data or {}
        local weight = 1
        if r.kind == "EVENT" and tonumber(d.count) and tonumber(d.count) > 1 then weight = tonumber(d.count) end
        bump(summary.counts, r.kind, weight)
        bump(summary.operations, d.operation, weight)
        bump(summary.events, d.event, weight)
        local caller = d.caller or d.actor
        if caller and caller.addon then bump(summary.actors, caller.addon, weight) end
        if (not caller or not caller.addon) and d.scriptOwner and d.scriptOwner.addon then bump(summary.actors, d.scriptOwner.addon, weight) end
        local f = d.frame or d.tooltipOwner or d.target or d.current
        if f then
            bump(summary.frames, f.name or f.id, weight)
            if f.attribution and f.attribution.addon then bump(summary.elementOwners, f.attribution.addon, weight) end
        end
        local context = d.tooltipOwner or d.frame or d.current
        local contextOwner = context and context.attribution and context.attribution.addon or nil
        if caller and caller.addon and contextOwner then
            local op = d.operation or d.script or r.kind
            bump(summary.interactions, tostring(caller.addon) .. " -> " .. tostring(contextOwner) .. " | " .. tostring(op), weight)
        end
        if r.kind == "EVENT" and tonumber(d.count) and tonumber(d.count) > 1 then
            summary.coalescedOccurrences = summary.coalescedOccurrences + (tonumber(d.count) - 1)
        end
        if r.kind == "FRAME_CREATED" then summary.frameCreated = summary.frameCreated + 1 end
        if r.kind == "FRAME_SCRIPT_CHANGED" then summary.scriptChanges = summary.scriptChanges + 1 end
        if r.kind == "FRAME_SCRIPT_TRIGGER" then summary.triggerCount = summary.triggerCount + 1 end
        if r.kind == "LUA_ERROR" then table.insert(summary.errors, { seq=r.seq, t=r.t, message=d.message, actor=d.caller or d.actor }) end
    end

    summary.topActors = topList(summary.actors, 20)
    summary.topOwners = topList(summary.elementOwners, 20)
    summary.topInteractions = topList(summary.interactions, 20)
    summary.topFrames = topList(summary.frames, 20)
    summary.topEvents = topList(summary.events, 20)
    summary.topOperations = topList(summary.operations, 20)

    session.summaries = session.summaries or {}
    session.summaries.main = summary
    return summary
end

function Export:PrintSummary(session)
    if not session then UIProbe:Print("No session available."); return end
    local s = session.summaries and session.summaries.main or self:BuildSummary(session)
    UIProbe:Print(string.format("Session %s | %s | records=%d | duration=%.2fs", tostring(s.id), tostring(s.mode), tonumber(s.recordCount) or 0, tonumber(s.duration) or 0))
    UIProbe:Print(string.format("triggers=%d | newFrames=%d | scriptChanges=%d | errors=%d | snapshots=%d | diffs=%d | coalesced=%d",
        tonumber(s.triggerCount) or 0, tonumber(s.frameCreated) or 0, tonumber(s.scriptChanges) or 0,
        table.getn(s.errors or {}), tonumber(s.snapshots) or 0, tonumber(s.diffs) or 0, tonumber(s.coalescedOccurrences) or 0))
    if s.selfMemoryKBStop then
        UIProbe:Print(string.format("UIProbe memory: %.1f KB -> %.1f KB (delta %+.1f KB)", tonumber(s.selfMemoryKBStart) or 0, tonumber(s.selfMemoryKBStop) or 0, tonumber(s.selfMemoryKBDelta) or 0))
    end
    local limit = table.getn(s.topActors or {}); if limit > 8 then limit = 8 end
    local i
    for i = 1, limit do
        local row = s.topActors[i]
        UIProbe:Print("caller " .. tostring(row.key) .. " x" .. tostring(row.count))
    end
    if table.getn(s.topActors or {}) == 0 then UIProbe:Print("No attributable addon callers recorded.") end
    local ilim = table.getn(s.topInteractions or {}); if ilim > 5 then ilim = 5 end
    for i = 1, ilim do
        local row = s.topInteractions[i]
        UIProbe:Print("touch " .. tostring(row.key) .. " x" .. tostring(row.count))
    end
end
