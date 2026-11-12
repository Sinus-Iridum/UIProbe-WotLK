UIProbe = UIProbe or {}
UIProbe.Util = UIProbe.Util or {}

local Util = UIProbe.Util

function Util:SafeCall(object, methodName, ...)
    if not object then
        return nil
    end
    local method = object[methodName]
    if type(method) ~= "function" then
        return nil
    end
    local ok, a, b, c, d, e = pcall(method, object, ...)
    if not ok then
        return nil
    end
    return a, b, c, d, e
end

function Util:Trim(text)
    if text == nil then
        return nil
    end
    text = tostring(text)
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    return text
end

function Util:Truncate(text, maxLen)
    if text == nil then
        return nil
    end
    text = tostring(text)
    maxLen = tonumber(maxLen) or 1024
    if string.len(text) <= maxLen then
        return text
    end
    return string.sub(text, 1, maxLen) .. "...<truncated>"
end

function Util:SafeToString(value)
    local t = type(value)
    if t == "nil" then
        return nil
    elseif t == "string" then
        return self:Truncate(value, 1024)
    elseif t == "number" or t == "boolean" then
        return value
    elseif t == "function" then
        return self:DescribeFunction(value)
    elseif t == "table" or t == "userdata" then
        local ok, getObjectType = pcall(function() return value.GetObjectType end)
        if ok and type(getObjectType) == "function" then
            local id = UIProbe.FrameRegistry and UIProbe.FrameRegistry:GetID(value)
            return id or "<frame>"
        end
        if t == "table" then
            return "<table>"
        end
        return "<userdata>"
    end
    return "<" .. t .. ">"
end

function Util:PackArgs(...)
    local result = {}
    local n = select("#", ...)
    local i
    for i = 1, n do
        result[i] = self:SafeToString(select(i, ...))
    end
    result.n = n
    return result
end

function Util:GetStack(depth)
    depth = tonumber(depth) or 12
    if type(debugstack) ~= "function" then
        return nil
    end

    local ok, stack = pcall(debugstack, 3, depth, 0)
    if not ok then
        ok, stack = pcall(debugstack)
    end
    if not ok then
        return nil
    end

    local maxChars = 4096
    if UIProbeDB and UIProbeDB.settings and tonumber(UIProbeDB.settings.maxStackChars) then
        maxChars = tonumber(UIProbeDB.settings.maxStackChars)
    end
    return self:Truncate(stack, maxChars)
end

function Util:DescribeFunction(func)
    if type(func) ~= "function" then
        return nil
    end
    if not debug or type(debug.getinfo) ~= "function" then
        return "<function>"
    end

    local ok, info = pcall(debug.getinfo, func, "Sln")
    if not ok or not info then
        return "<function>"
    end

    local source = info.source or info.short_src or "?"
    local line = info.linedefined or 0
    return string.format("<function:%s:%s>", tostring(source), tostring(line))
end

function Util:SourceAttribution(source)
    if not source then
        return { kind = "unknown", confidence = "UNKNOWN" }
    end

    source = tostring(source)
    if string.sub(source, 1, 1) == "@" then
        source = string.sub(source, 2)
    end

    -- Blizzard packages live under AddOns too, so classify them before the
    -- generic addon rule.
    if string.find(source, "Interface[\\/]FrameXML[\\/]", 1)
        or string.find(source, "Interface[\\/]AddOns[\\/]Blizzard_", 1) then
        return {
            kind = "blizzard",
            addon = "Blizzard UI",
            source = source,
            confidence = "HIGH",
        }
    end

    local addon = string.match(source, "Interface[\\/]AddOns[\\/]([^\\/]+)")
    if addon then
        return {
            kind = addon == "UIProbe" and "internal" or "addon",
            addon = addon,
            source = source,
            confidence = "HIGH",
        }
    end

    if source == "=[C]" or source == "[C]" then
        return {
            kind = "native",
            addon = "Native/C",
            source = source,
            confidence = "HIGH",
        }
    end

    return {
        kind = "unknown",
        source = source,
        confidence = "UNKNOWN",
    }
end

function Util:GetFunctionAttribution(func, scriptName)
    if type(func) ~= "function" or not debug or type(debug.getinfo) ~= "function" then
        return nil
    end

    local ok, info = pcall(debug.getinfo, func, "Sln")
    if not ok or not info then
        return nil
    end

    local source = info.source or info.short_src
    local attr = self:SourceAttribution(source)
    if not attr or attr.kind == "unknown" then
        return nil
    end

    attr.line = tonumber(info.linedefined) or tonumber(info.currentline) or 0
    attr.script = scriptName
    return attr
end

function Util:StackAttributions(stack, limit)
    local out = {}
    if not stack or stack == "" then
        return out
    end

    limit = tonumber(limit) or 8
    if limit < 1 then limit = 1 end
    if limit > 20 then limit = 20 end

    local seen = {}
    local depth = 0
    for line in string.gmatch(tostring(stack), "[^\r\n]+") do
        local path, lineNo = string.match(line, "(@Interface[\\/].-%.lua):(%d+)")
        if not path then
            path, lineNo = string.match(line, "(Interface[\\/].-%.lua):(%d+)")
        end

        if path then
            local attr = self:SourceAttribution(path)
            if attr and not (attr.kind == "internal" and attr.addon == "UIProbe") then
                depth = depth + 1
                attr.line = tonumber(lineNo) or 0
                attr.stackLine = self:Truncate(line, 512)
                attr.depth = depth
                local key = tostring(attr.addon or attr.kind or "?") .. "|" .. tostring(attr.source or "?") .. "|" .. tostring(attr.line or 0)
                if not seen[key] then
                    seen[key] = true
                    out[#out + 1] = attr
                    if table.getn(out) >= limit then
                        break
                    end
                end
            end
        end
    end
    return out
end

function Util:AttributionFromStack(stack)
    if not stack or stack == "" then
        return { kind = "unknown", confidence = "UNKNOWN" }
    end

    local chain = self:StackAttributions(stack, 1)
    if table.getn(chain) > 0 then
        return chain[1]
    end

    if string.find(tostring(stack), "[C]", 1, true) then
        return {
            kind = "native",
            addon = "Native/C",
            source = "[C]",
            confidence = "LOW",
        }
    end

    return { kind = "unknown", confidence = "UNKNOWN" }
end

function Util:AttributionLabel(attr)
    if not attr then
        return "?"
    end
    if attr.addon and attr.addon ~= "" then
        return tostring(attr.addon)
    end
    if attr.kind == "unknown" then
        return "?"
    end
    return tostring(attr.kind or "?")
end

function Util:GetWallClock()
    if type(date) == "function" then
        local ok, value = pcall(date, "%Y-%m-%d %H:%M:%S")
        if ok then
            return value
        end
    end
    if type(time) == "function" then
        local ok, value = pcall(time)
        if ok then
            return value
        end
    end
    return nil
end
