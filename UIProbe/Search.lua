UIProbe = UIProbe or {}
UIProbe.Search = UIProbe.Search or {}

local Search = UIProbe.Search

local function collectStrings(value, out, depth)
    if depth > 4 then return end
    local t = type(value)
    if t == "string" or t == "number" or t == "boolean" then
        out[#out + 1] = tostring(value)
    elseif t == "table" then
        for k, v in pairs(value) do
            out[#out + 1] = tostring(k)
            collectStrings(v, out, depth + 1)
        end
    end
end

function Search:Records(session, query, limit)
    local results = {}
    query = string.lower(UIProbe.Util:Trim(query or "") or "")
    if not session or query == "" then return results end
    limit = tonumber(limit) or 200
    local i
    for i = 1, table.getn(session.records or {}) do
        local record = session.records[i]
        local parts = { tostring(record.kind or ""), tostring(record.seq or ""), tostring(record.t or "") }
        collectStrings(record.data or {}, parts, 0)
        local hay = string.lower(table.concat(parts, " "))
        if string.find(hay, query, 1, true) then
            table.insert(results, record)
            if table.getn(results) >= limit then break end
        end
    end
    return results
end
