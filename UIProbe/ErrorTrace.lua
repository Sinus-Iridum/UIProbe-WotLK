UIProbe = UIProbe or {}
UIProbe.ErrorTrace = UIProbe.ErrorTrace or {}

local ErrorTrace = UIProbe.ErrorTrace
ErrorTrace.enabled = false
ErrorTrace.original = nil
ErrorTrace.wrapper = nil

function ErrorTrace:Enable()
    if self.enabled then return true end
    if type(geterrorhandler) ~= "function" or type(seterrorhandler) ~= "function" then
        return false, "error handler API unavailable"
    end
    self.original = geterrorhandler()
    local original = self.original
    self.wrapper = function(message)
        if UIProbe and UIProbe.Recorder and UIProbe.Recorder.active then
            local stack = UIProbe.Util:GetStack(24)
            pcall(UIProbe.Recorder.Record, UIProbe.Recorder, "LUA_ERROR", {
                message = UIProbe.Util:Truncate(message, 4096),
                stack = stack,
                actor = UIProbe.Util:AttributionFromStack(stack),
            }, "ERROR")
        end
        if original and original ~= ErrorTrace.wrapper then
            return original(message)
        end
    end
    seterrorhandler(self.wrapper)
    self.enabled = true
    return true
end

function ErrorTrace:Disable()
    if not self.enabled then return end
    if type(geterrorhandler) == "function" and type(seterrorhandler) == "function" then
        local current = geterrorhandler()
        if current == self.wrapper and self.original then
            seterrorhandler(self.original)
        end
    end
    self.enabled = false
end
