UIProbe = UIProbe or {}
UIProbe.Compat = UIProbe.Compat or {}

local Compat = UIProbe.Compat

Compat.api = {
    hasHookSecureFunc = type(hooksecurefunc) == "function",
    hasDebugStack = type(debugstack) == "function",
    hasDebugGetInfo = type(debug) == "table" and type(debug.getinfo) == "function",
    hasEnumerateFrames = type(EnumerateFrames) == "function",
    hasGetFramesRegisteredForEvent = type(GetFramesRegisteredForEvent) == "function",
    hasGetMouseFocus = type(GetMouseFocus) == "function",
    hasUnitAura = type(UnitAura) == "function",
    hasUnitBuff = type(UnitBuff) == "function",
    hasUnitDebuff = type(UnitDebuff) == "function",
    hasFrameCPUUsage = type(GetFrameCPUUsage) == "function",
    hasFunctionCPUUsage = type(GetFunctionCPUUsage) == "function",
    hasEventCPUUsage = type(GetEventCPUUsage) == "function",
    hasAddonCPUUsage = type(GetAddOnCPUUsage) == "function",
    hasAddonMemoryUsage = type(GetAddOnMemoryUsage) == "function",
    hasErrorHandler = type(geterrorhandler) == "function" and type(seterrorhandler) == "function",
}

function Compat:SafeHookMethod(object, methodName, callback)
    if not self.api.hasHookSecureFunc then return false, "hooksecurefunc unavailable" end
    if not object or type(methodName) ~= "string" or type(callback) ~= "function" then return false, "invalid hook request" end
    if type(object[methodName]) ~= "function" then return false, "method unavailable" end
    local ok, err = pcall(hooksecurefunc, object, methodName, callback)
    if not ok then return false, tostring(err) end
    return true
end
