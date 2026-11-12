UIProbe = UIProbe or {}
UIProbe.Profiler = UIProbe.Profiler or {}

local Profiler = UIProbe.Profiler

local function safeCall(func, ...)
    if type(func) ~= "function" then return nil end
    local ok, a, b, c = pcall(func, ...)
    if not ok then return nil end
    return a, b, c
end

function Profiler:IsEnabled()
    if type(GetCVar) ~= "function" then return false end
    local v = safeCall(GetCVar, "scriptProfile")
    return tostring(v or "0") == "1"
end

function Profiler:Snapshot(frame)
    if type(UpdateAddOnMemoryUsage) == "function" then pcall(UpdateAddOnMemoryUsage) end
    if type(UpdateAddOnCPUUsage) == "function" then pcall(UpdateAddOnCPUUsage) end

    local result = {
        t = type(GetTime) == "function" and GetTime() or 0,
        scriptProfile = self:IsEnabled(),
        addons = {},
        scriptCPU = safeCall(GetScriptCPUUsage),
    }

    if type(GetNumAddOns) == "function" and type(GetAddOnInfo) == "function" then
        local i, n = 1, GetNumAddOns() or 0
        for i = 1, n do
            local name = GetAddOnInfo(i)
            if name then
                local loaded = type(IsAddOnLoaded) == "function" and IsAddOnLoaded(i)
                if loaded then
                    table.insert(result.addons, {
                        addon = name,
                        memoryKB = safeCall(GetAddOnMemoryUsage, i),
                        cpuMS = result.scriptProfile and safeCall(GetAddOnCPUUsage, i) or nil,
                    })
                end
            end
        end
    end

    table.sort(result.addons, function(a, b)
        local av = tonumber(a.cpuMS) or tonumber(a.memoryKB) or 0
        local bv = tonumber(b.cpuMS) or tonumber(b.memoryKB) or 0
        return av > bv
    end)

    if frame and result.scriptProfile then
        local ms, calls = safeCall(GetFrameCPUUsage, frame, false)
        result.frame = UIProbe.FrameRegistry:Describe(frame)
        result.frameCPU = ms
        result.frameCalls = calls
    end

    local eventMS, eventCalls = safeCall(GetEventCPUUsage)
    result.eventCPU = eventMS
    result.eventCalls = eventCalls

    if UIProbe.Recorder and UIProbe.Recorder.active then
        UIProbe.Recorder:Record("PROFILE_SNAPSHOT", result, "IMPORTANT")
    else
        UIProbeDB.profiles = UIProbeDB.profiles or {}
        table.insert(UIProbeDB.profiles, result)
    end
    return result
end
