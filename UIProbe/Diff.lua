UIProbe = UIProbe or {}
UIProbe.Diff = UIProbe.Diff or {}

local Diff = UIProbe.Diff

local STATE_FIELDS = {
    "shown", "visible", "alpha", "effectiveAlpha", "width", "height", "scale", "effectiveScale",
    "frameStrata", "frameLevel", "mouseEnabled", "keyboardEnabled", "movable", "resizable",
    "userPlaced", "clampedToScreen", "protected", "parentName", "parentID",
}

local function frameKey(frame)
    if not frame then return nil end
    return frame.name and ("N:" .. frame.name) or ("I:" .. tostring(frame.id))
end

local function indexFrames(snapshot)
    local index = {}
    if not snapshot or not snapshot.frames then return index end
    for _, frame in pairs(snapshot.frames) do
        local key = frameKey(frame)
        if key then index[key] = frame end
    end
    return index
end

local function scriptsKey(scripts)
    local parts = {}
    if scripts then
        for name, attr in pairs(scripts) do
            parts[#parts + 1] = tostring(name) .. "=" .. tostring(attr and attr.source or "?") .. ":" .. tostring(attr and attr.line or "?")
        end
    end
    table.sort(parts)
    return table.concat(parts, "|")
end

function Diff:CompareSnapshots(session, aID, bID)
    if not session or not session.snapshots then return nil, "no snapshots" end
    local a = session.snapshots[tonumber(aID)]
    local b = session.snapshots[tonumber(bID)]
    if not a or not b then return nil, "snapshot not found" end

    local ai = indexFrames(a)
    local bi = indexFrames(b)
    local result = {
        a = a.id,
        b = b.id,
        created = {}, removed = {}, changed = {},
    }

    local key, before, after, i, field
    for key, after in pairs(bi) do
        before = ai[key]
        if not before then
            table.insert(result.created, after)
        else
            local changes = {}
            for i = 1, table.getn(STATE_FIELDS) do
                field = STATE_FIELDS[i]
                if before[field] ~= after[field] then
                    table.insert(changes, { field = field, before = before[field], after = after[field] })
                end
            end
            if scriptsKey(before.scripts) ~= scriptsKey(after.scripts) then
                table.insert(changes, { field = "scripts", before = scriptsKey(before.scripts), after = scriptsKey(after.scripts) })
            end
            if table.getn(changes) > 0 then
                table.insert(result.changed, { frame = after, changes = changes })
            end
        end
    end

    for key, before in pairs(ai) do
        if not bi[key] then table.insert(result.removed, before) end
    end

    session.diffs = session.diffs or {}
    session.nextDiffID = tonumber(session.nextDiffID) or 1
    result.id = session.nextDiffID
    session.nextDiffID = result.id + 1
    session.diffs[result.id] = result

    UIProbe.Recorder:Record("UI_DIFF", {
        diffID = result.id,
        snapshotA = a.id,
        snapshotB = b.id,
        created = table.getn(result.created),
        removed = table.getn(result.removed),
        changed = table.getn(result.changed),
    }, "IMPORTANT")
    return result
end

local function setFromSession(session, extractor)
    local out = {}
    if not session or not session.records then return out end
    local i
    for i = 1, table.getn(session.records) do
        local key = extractor(session.records[i])
        if key then out[key] = true end
    end
    return out
end

function Diff:CompareSessions(a, b)
    if not a or not b then return nil, "session not found" end
    local actorsA = setFromSession(a, function(r)
        local d = r.data or {}
        return (d.caller and d.caller.addon) or (d.actor and d.actor.addon) or (d.scriptOwner and d.scriptOwner.addon) or nil
    end)
    local actorsB = setFromSession(b, function(r)
        local d = r.data or {}
        return (d.caller and d.caller.addon) or (d.actor and d.actor.addon) or (d.scriptOwner and d.scriptOwner.addon) or nil
    end)
    local framesA = setFromSession(a, function(r)
        local d = r.data or {}
        local f = d.frame or d.tooltipOwner or d.current
        return f and (f.name or f.id) or nil
    end)
    local framesB = setFromSession(b, function(r)
        local d = r.data or {}
        local f = d.frame or d.tooltipOwner or d.current
        return f and (f.name or f.id) or nil
    end)

    local result = { sessionA = a.id, sessionB = b.id, newActors = {}, missingActors = {}, newFrames = {}, missingFrames = {} }
    local k
    for k in pairs(actorsB) do if not actorsA[k] then table.insert(result.newActors, k) end end
    for k in pairs(actorsA) do if not actorsB[k] then table.insert(result.missingActors, k) end end
    for k in pairs(framesB) do if not framesA[k] then table.insert(result.newFrames, k) end end
    for k in pairs(framesA) do if not framesB[k] then table.insert(result.missingFrames, k) end end
    table.sort(result.newActors); table.sort(result.missingActors); table.sort(result.newFrames); table.sort(result.missingFrames)
    UIProbeDB.comparisons = UIProbeDB.comparisons or {}
    table.insert(UIProbeDB.comparisons, result)
    return result
end
