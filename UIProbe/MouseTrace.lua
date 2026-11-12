UIProbe = UIProbe or {}
UIProbe.MouseTrace = UIProbe.MouseTrace or {}

local MouseTrace = UIProbe.MouseTrace
MouseTrace.active = false
MouseTrace.elapsed = 0
MouseTrace.lastFrame = nil

function MouseTrace:Start()
    self.active = true
    self.elapsed = 0
    self.lastFrame = nil
    self:Poll(true)
end

function MouseTrace:Stop()
    self.active = false
    self.elapsed = 0
end

function MouseTrace:Poll(force)
    if not self.active then
        return
    end
    if type(GetMouseFocus) ~= "function" then
        return
    end

    local ok, frame = pcall(GetMouseFocus)
    if not ok then
        return
    end

    if not force and frame == self.lastFrame then
        return
    end

    if UIProbe.UI and type(UIProbe.UI.IsOwnFrame) == "function" and frame and UIProbe.UI:IsOwnFrame(frame) then
        self.lastFrame = frame
        return
    end

    -- Deliberately do NOT auto-HookScript every frame the mouse crosses.
    -- On the 3.3.5 client this produced thousands of hooks and has been linked
    -- to client-level ERROR #132 crashes. Mouse tracing is observation-only;
    -- explicit frame tracing installs a small conservative hook set.
    local previousFrame = self.lastFrame
    if UIProbe.UI and type(UIProbe.UI.IsOwnFrame) == "function" and previousFrame and UIProbe.UI:IsOwnFrame(previousFrame) then
        previousFrame = nil
    end

    local previous = previousFrame and UIProbe.FrameRegistry:Describe(previousFrame) or nil
    local current = frame and UIProbe.FrameRegistry:Describe(frame) or nil
    local owner = nil
    if GameTooltip and type(GameTooltip.GetOwner) == "function" then
        local ownerOK, ownerFrame = pcall(GameTooltip.GetOwner, GameTooltip)
        if ownerOK and ownerFrame then
            owner = UIProbe.FrameRegistry:Describe(ownerFrame)
        end
    end

    UIProbe.Recorder:Record("MOUSE_FOCUS", {
        previous = previous,
        current = current,
        tooltipOwner = owner,
    }, "INFO")

    self.lastFrame = frame
end

function MouseTrace:Update(elapsed)
    if not self.active then
        return
    end
    self.elapsed = self.elapsed + (elapsed or 0)
    local interval = tonumber(UIProbeDB and UIProbeDB.settings and UIProbeDB.settings.mousePollInterval) or 0.05
    if self.elapsed >= interval then
        self.elapsed = 0
        self:Poll(false)
    end
end
