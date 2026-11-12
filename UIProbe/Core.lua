UIProbe = UIProbe or {}

UIProbe.VERSION = "1.05.001"
UIProbe.AUTHOR = "Sinus_Iridum"
UIProbe.active = false
UIProbe.mode = nil

local driver = CreateFrame("Frame", "UIProbeDriverFrame", UIParent)
UIProbe.driver = driver

function UIProbe:Print(message)
    message = tostring(message or "")
    if DEFAULT_CHAT_FRAME and type(DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffUIProbe:|r " .. message)
    end
end

function UIProbe:SetDriverActive(enabled)
    if enabled then
        driver:SetScript("OnUpdate", function(_, elapsed)
            if UIProbe.MouseTrace then UIProbe.MouseTrace:Update(elapsed) end
            if UIProbe.TooltipTrace then UIProbe.TooltipTrace:Update(elapsed) end
            if UIProbe.FrameRegistry then UIProbe.FrameRegistry:Update(elapsed) end
            if UIProbe.FrameTrace then UIProbe.FrameTrace:Update(elapsed) end
            if UIProbe.Recorder and UIProbe.Recorder.autoStopRequested then
                UIProbe:StopSession("record-limit")
            end
        end)
    else
        driver:SetScript("OnUpdate", nil)
    end
end

function UIProbe:StartSession(mode, options)
    if self.active then
        return nil, "A session is already active."
    end
    options = options or {}
    local session, err = self.Recorder:Start(mode)
    if not session then return nil, err end

    self.active = true
    self.mode = mode
    if self.FrameRegistry then self.FrameRegistry:EnumerateBaseline() end
    if options.mouse ~= false and self.MouseTrace then self.MouseTrace:Start() end
    if options.tooltip and self.TooltipTrace then self.TooltipTrace:Start() end
    if options.events and self.EventTrace then self.EventTrace:Start(options.events == "all" and "all" or "curated") end
    self:SetDriverActive(true)
    if self.UI then self.UI:OnSessionChanged(session) end
    return session
end

function UIProbe:StartTooltipTrace()
    if self.active then
        self:Print("A session is already active. Use /uip stop first.")
        return
    end
    local session, err = self:StartSession("tooltip-forensic", { mouse = true, tooltip = true })
    if not session then self:Print("Unable to start: " .. tostring(err)); return end
    self:Print("Tooltip forensic trace started (session " .. tostring(session.id) .. ").")
end

function UIProbe:StartRecorder()
    if self.active then
        self:Print("A session is already active. Use /uip stop first.")
        return
    end
    local session, err = self:StartSession("forensic-recorder", { mouse = true, tooltip = true, events = true })
    if not session then self:Print("Unable to start: " .. tostring(err)); return end
    self:Print("Integrated forensic recorder started (session " .. tostring(session.id) .. ").")
end

function UIProbe:StartFrameTrace(frame)
    if not frame then self:Print("Frame not found."); return end
    if not self.active then
        local session, err = self:StartSession("frame-forensic", { mouse = true, tooltip = true, events = false })
        if not session then self:Print("Unable to start: " .. tostring(err)); return end
    end
    local ok, err = self.FrameTrace:Start(frame)
    if not ok then self:Print("Unable to trace frame: " .. tostring(err)); return end
    local d = self.FrameRegistry:Describe(frame)
    self:Print("Tracing frame " .. tostring(d.name or d.id) .. ".")
end

function UIProbe:StartEventTrace(allEvents)
    if not self.active then
        local session, err = self:StartSession("event-forensic", { mouse = true, tooltip = false, events = allEvents and "all" or true })
        if not session then self:Print("Unable to start: " .. tostring(err)); return end
    else
        self.EventTrace:Start(allEvents and "all" or "curated")
    end
    self:Print(allEvents and "All-event forensic trace enabled." or "Curated event trace enabled.")
end

function UIProbe:StopSession(reason)
    if not self.active then self:Print("No active session."); return end

    if self.FrameTrace then self.FrameTrace:Stop() end
    if self.EventTrace then self.EventTrace:Stop() end
    if self.TooltipTrace then self.TooltipTrace:Stop() end
    if self.MouseTrace then self.MouseTrace:Stop() end
    self:SetDriverActive(false)

    local session = self.Recorder:Stop(reason or "user")
    self.active = false
    self.mode = nil
    if session then
        self.Export:BuildSummary(session)
        if self.UI then self.UI:OnSessionChanged(session) end
        self:Print("Session " .. tostring(session.id) .. " stopped. Records: " .. tostring(session.recordCount or 0) .. ".")
    end
end

function UIProbe:EnsureOneShotSession(mode)
    if self.active then return false, self.Recorder.current end
    local session, err = self:StartSession(mode, { mouse = false, tooltip = false, events = false })
    if not session then return nil, err end
    return true, session
end

function UIProbe:CaptureSnapshot(mode, label)
    local auto, sessionOrErr = self:EnsureOneShotSession("snapshot")
    if auto == nil then self:Print("Unable to snapshot: " .. tostring(sessionOrErr)); return nil end
    mode = mode or "all"
    local deep = mode ~= "all" and mode ~= "visible"
    local snap, err = self.FrameSnapshot:Capture(label, mode, { includeRegions = deep, includeChildren = deep })
    if not snap then self:Print("Snapshot failed: " .. tostring(err)) end
    if auto then self:StopSession("snapshot-complete") end
    if snap then self:Print("Snapshot " .. tostring(snap.id) .. " captured: " .. tostring(snap.frameCount) .. " frame(s).") end
    return snap
end

function UIProbe:CompareSnapshots(a, b)
    local session = self.Recorder.current
    if not session then self:Print("No session available."); return end
    local result, err = self.Diff:CompareSnapshots(session, a, b)
    if not result then self:Print("Diff failed: " .. tostring(err)); return end
    self:Print(string.format("Diff %d: +%d -%d changed=%d", result.id, table.getn(result.created), table.getn(result.removed), table.getn(result.changed)))
end

function UIProbe:CompareSessions(aID, bID)
    self.Recorder:Initialize()
    local a = UIProbeDB.sessions[tonumber(aID)]
    local b = UIProbeDB.sessions[tonumber(bID)]
    local result, err = self.Diff:CompareSessions(a, b)
    if not result then self:Print("Compare failed: " .. tostring(err)); return end
    local auto, sessionOrErr = self:EnsureOneShotSession("session-compare")
    if auto ~= nil then
        self.Recorder:Record("SESSION_COMPARE", result, "IMPORTANT")
        if auto then self:StopSession("session-compare-complete") end
    end
    self:Print(string.format("Session %s vs %s: new actors=%d, missing actors=%d, new frames=%d, missing frames=%d",
        tostring(aID), tostring(bID), table.getn(result.newActors), table.getn(result.missingActors), table.getn(result.newFrames), table.getn(result.missingFrames)))
end

function UIProbe:Profile(frame)
    local auto, sessionOrErr = self:EnsureOneShotSession("profile")
    if auto == nil then self:Print("Unable to profile: " .. tostring(sessionOrErr)); return end
    local result = self.Profiler:Snapshot(frame)
    if auto then self:StopSession("profile-complete") end
    self:Print("Profile captured. scriptProfile=" .. tostring(result and result.scriptProfile))
end

function UIProbe:EventFrames(event)
    event = self.Util:Trim(event or "")
    if event == "" then self:Print("Usage: /uip eventframes <EVENT>"); return end
    local auto, sessionOrErr = self:EnsureOneShotSession("event-subscribers")
    if auto == nil then self:Print("Unable to inspect event: " .. tostring(sessionOrErr)); return end
    local frames = self.EventTrace:GetSubscribers(event)
    self.Recorder:Record("EVENT_SUBSCRIBERS", { event = event, frames = frames, count = table.getn(frames) }, "IMPORTANT")
    if auto then self:StopSession("event-subscribers-complete") end
    self:Print(event .. " subscribers: " .. tostring(table.getn(frames)))
end


function UIProbe:WipeData()
    if self.active then
        self:Print("Stop the active session before wiping data.")
        return false
    end
    local ok, err = self.Recorder:WipeData()
    if not ok then
        self:Print(tostring(err or "Unable to wipe data."))
        return false
    end
    if self.FrameRegistry and type(self.FrameRegistry.ResetRuntime) == "function" then
        self.FrameRegistry:ResetRuntime()
    end
    if self.FrameTrace then
        self.FrameTrace.active = false
        self.FrameTrace.target = nil
        self.FrameTrace.targetID = nil
        self.FrameTrace.lastState = nil
    end
    if self.MouseTrace then
        self.MouseTrace.lastFrame = nil
    end
    if self.UI and type(self.UI.ResetAfterWipe) == "function" then
        self.UI:ResetAfterWipe()
    end
    self:Print("Stored UIProbe sessions wiped. Settings were preserved. The SavedVariables file shrinks on logout/reload.")
    return true
end

function UIProbe:FactoryReset()
    if self.active then
        self:Print("Stop the active session before resetting UIProbe.")
        return false
    end

    local ok, err = self.Recorder:FactoryReset()
    if not ok then
        self:Print(tostring(err or "Unable to reset UIProbe."))
        return false
    end

    if self.FrameRegistry and type(self.FrameRegistry.ResetRuntime) == "function" then
        self.FrameRegistry:ResetRuntime()
    end
    if self.FrameTrace then
        self.FrameTrace.active = false
        self.FrameTrace.target = nil
        self.FrameTrace.targetID = nil
        self.FrameTrace.lastState = nil
    end
    if self.EventTrace then
        self.EventTrace.active = false
    end
    if self.TooltipTrace then
        self.TooltipTrace.active = false
    end
    if self.MouseTrace then
        self.MouseTrace.active = false
        self.MouseTrace.lastFrame = nil
    end
    if self.ErrorTrace and self.ErrorTrace.enabled then
        self.ErrorTrace:Disable()
    end

    self.active = false
    self.mode = nil
    self:SetDriverActive(false)

    if self.UI and type(self.UI.ResetAfterFactoryReset) == "function" then
        self.UI:ResetAfterFactoryReset()
    end

    self:Print("UIProbe fully reset: sessions, settings, preferences, saved window position, and runtime UI state returned to defaults.")
    return true
end

function UIProbe:Status()
    self.Recorder:Initialize()
    local current = self.Recorder.current
    self:Print("v" .. self.VERSION .. " | active=" .. tostring(self.active) .. " | mode=" .. tostring(self.mode or "idle"))
    self:Print("privacy=" .. (UIProbeDB.settings.privacyMode and "ON" or "OFF") .. " | maxRecords=" .. tostring(UIProbeDB.settings.maxRecords))
    if current then self:Print("current/last session=" .. tostring(current.id) .. " | records=" .. tostring(table.getn(current.records or {}))) end
end

function UIProbe:InspectFrame(frame, label)
    if not frame then self:Print((label or "Frame") .. ": nil"); return end
    local auto, sessionOrErr = self:EnsureOneShotSession("frame-inspect")
    if auto == nil then self:Print("Unable to inspect: " .. tostring(sessionOrErr)); return end
    local d = self.FrameRegistry:Describe(frame)
    local snap = self.FrameSnapshot:SnapshotFrame(frame, { includeRegions = true, includeChildren = true })
    self.Recorder:Record("FRAME_INSPECT", { frame = d, snapshot = snap }, "IMPORTANT")
    if auto then self:StopSession("frame-inspect-complete") end
    self:Print(string.format("%s: %s | name=%s | type=%s | parent=%s | owner=%s",
        label or "Frame", tostring(d.id), tostring(d.name), tostring(d.objectType), tostring(d.parentName or d.parentID),
        tostring(d.attribution and d.attribution.addon or "UNKNOWN")))
end

function UIProbe:InspectMouse()
    local frame = type(GetMouseFocus) == "function" and GetMouseFocus() or nil
    self:InspectFrame(frame, "Mouse")
end

function UIProbe:RecordTree(frame)
    if not frame then self:Print("Frame not found."); return end
    local auto, sessionOrErr = self:EnsureOneShotSession("frame-tree")
    if auto == nil then self:Print("Unable to inspect tree: " .. tostring(sessionOrErr)); return end
    local ancestors = self.FrameRegistry:GetAncestors(frame, 20)
    self.Recorder:Record("FRAME_TREE", { frame = self.FrameRegistry:Describe(frame), ancestors = ancestors }, "IMPORTANT")
    if auto then self:StopSession("frame-tree-complete") end
end

function UIProbe:ListSessions()
    self.Recorder:Initialize()
    local maxID = (UIProbeDB.nextSessionID or 1) - 1
    local first = maxID - 9; if first < 1 then first = 1 end
    local id
    for id = first, maxID do
        local s = UIProbeDB.sessions[id]
        if s then self:Print(string.format("Session %d | %s | records=%d | duration=%.2fs", id, tostring(s.mode), table.getn(s.records or {}), tonumber(s.duration) or 0)) end
    end
end

function UIProbe:Help()
    self:Print("/uip - GUI | /uip start | /uip stop | /uip trace tooltip")
    self:Print("/uip trace frame mouse|<FrameName|F000001> | /uip trace events [all]")
    self:Print("/uip inspect mouse|<frame> | /uip tree <frame> | /uip snap all|visible|mouse|<frame>")
    self:Print("/uip diff <snapshotA> <snapshotB> | /uip compare <sessionA> <sessionB>")
    self:Print("/uip eventframes <EVENT> | /uip profile [mouse|frame] | /uip errors on|off")
    self:Print("/uip find <text> | /uip mark <text> | /uip sessions | /uip export")
    self:Print("/uip resetpos | /uip wipe confirm | /uip wipeall confirm | /uip limits [records]")
end

function UIProbe:HandleSlash(input)
    input = self.Util:Trim(input or "") or ""
    if input == "" then if self.UI then self.UI:Toggle() else self:Help() end; return end
    local cmd, rest = string.match(input, "^(%S+)%s*(.-)%s*$")
    cmd = string.lower(cmd or "")

    if cmd == "help" then self:Help()
    elseif cmd == "gui" then self.UI:Toggle()
    elseif cmd == "status" then self:Status()
    elseif cmd == "start" then self:StartRecorder()
    elseif cmd == "stop" then self:StopSession("user")
    elseif cmd == "mark" then
        if self.active and rest ~= "" then self.Recorder:Mark(rest) else self:Print("Start a session and use /uip mark <text>.") end
    elseif cmd == "trace" then
        local what, arg = string.match(rest or "", "^(%S+)%s*(.-)%s*$")
        what = string.lower(what or "")
        if what == "tooltip" then self:StartTooltipTrace()
        elseif what == "frame" then
            local frame = nil
            if string.lower(arg or "") == "mouse" then frame = type(GetMouseFocus) == "function" and GetMouseFocus() or nil else frame = self.FrameRegistry:Resolve(arg) end
            self:StartFrameTrace(frame)
        elseif what == "events" then self:StartEventTrace(string.lower(arg or "") == "all")
        else self:Print("Usage: /uip trace tooltip|frame <frame>|events [all]") end
    elseif cmd == "inspect" then
        local token = rest or ""; local frame
        if string.lower(token) == "mouse" then frame = type(GetMouseFocus) == "function" and GetMouseFocus() or nil else frame = self.FrameRegistry:Resolve(token) end
        self:InspectFrame(frame, token ~= "" and token or "Frame")
    elseif cmd == "tree" then
        local frame = self.FrameRegistry:Resolve(rest); if string.lower(rest or "") == "mouse" then frame = GetMouseFocus() end
        self:RecordTree(frame)
    elseif cmd == "snap" then self:CaptureSnapshot(rest ~= "" and rest or "all")
    elseif cmd == "diff" then
        local a, b = string.match(rest or "", "^(%d+)%s+(%d+)$"); if a and b then self:CompareSnapshots(a,b) else self:Print("Usage: /uip diff <snapshotA> <snapshotB>") end
    elseif cmd == "compare" then
        local a, b = string.match(rest or "", "^(%d+)%s+(%d+)$"); if a and b then self:CompareSessions(a,b) else self:Print("Usage: /uip compare <sessionA> <sessionB>") end
    elseif cmd == "eventframes" then self:EventFrames(rest)
    elseif cmd == "profile" then
        local frame = nil
        if string.lower(rest or "") == "mouse" then frame = type(GetMouseFocus) == "function" and GetMouseFocus() or nil
        elseif rest ~= "" then frame = self.FrameRegistry:Resolve(rest) end
        self:Profile(frame)
    elseif cmd == "errors" then
        local value = string.lower(rest or "")
        if value == "on" then local ok, err = self.ErrorTrace:Enable(); self:Print(ok and "Error timeline capture enabled." or tostring(err))
        elseif value == "off" then self.ErrorTrace:Disable(); self:Print("Error timeline capture disabled.")
        else self:Print("Usage: /uip errors on|off") end
    elseif cmd == "find" then
        if self.UI then self.UI:Show(); if self.UI.filterBox then self.UI.filterBox:SetText(rest or ""); self.UI:RebuildFiltered() end end
    elseif cmd == "sessions" then self:ListSessions()
    elseif cmd == "summary" then
        local id = tonumber(rest); local s = id and UIProbeDB.sessions[id] or self.Recorder.current; self.Export:PrintSummary(s)
    elseif cmd == "export" then
        self:Print("Raw forensic data: WTF\\Account\\<account>\\SavedVariables\\UIProbe.lua")
    elseif cmd == "resetpos" then
        if self.UI and type(self.UI.ResetPosition) == "function" then
            self.UI:ResetPosition()
            self:Print("UIProbe window position reset to the default center position.")
        end
    elseif cmd == "wipe" then
        if string.lower(rest or "") == "confirm" then
            self:WipeData()
        else
            self:Print("This erases stored UIProbe sessions but preserves settings. Use /uip wipe confirm")
        end
    elseif cmd == "wipeall" or cmd == "resetall" or cmd == "factoryreset" then
        if string.lower(rest or "") == "confirm" then
            self:FactoryReset()
        else
            self:Print("FULL RESET: erases all sessions AND all UIProbe settings/preferences/position. Use /uip wipeall confirm")
        end
    elseif cmd == "privacy" then
        self.Recorder:Initialize(); local v = string.lower(rest or "")
        if v == "on" then UIProbeDB.settings.privacyMode = true elseif v == "off" then UIProbeDB.settings.privacyMode = false else self:Print("Usage: /uip privacy on|off"); return end
        self:Print("Privacy mode: " .. (UIProbeDB.settings.privacyMode and "ON" or "OFF"))
    elseif cmd == "limits" then
        self.Recorder:Initialize(); local n = tonumber(rest)
        if n then if n < 100 then n = 100 end; if n > 50000 then n = 50000 end; UIProbeDB.settings.maxRecords = math.floor(n) end
        self:Print("Max records: " .. tostring(UIProbeDB.settings.maxRecords))
    else self:Print("Unknown command. Use /uip help") end
end

local function initialize()
    UIProbe.Recorder:Initialize()
    driver:RegisterEvent("PLAYER_LOGOUT")
    SLASH_UIPROBE1 = "/uip"; SLASH_UIPROBE2 = "/uiprobe"
    SlashCmdList["UIPROBE"] = function(msg) UIProbe:HandleSlash(msg) end
    UIProbe:Print("v" .. UIProbe.VERSION .. " loaded. /uip opens the forensic console.")
end

driver:RegisterEvent("ADDON_LOADED")
driver:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == "UIProbe" then
        initialize(); driver:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_LOGOUT" and UIProbe.active then
        if UIProbe.FrameTrace then UIProbe.FrameTrace:Stop() end
        if UIProbe.EventTrace then UIProbe.EventTrace:Stop() end
        if UIProbe.TooltipTrace then UIProbe.TooltipTrace:Stop() end
        if UIProbe.MouseTrace then UIProbe.MouseTrace:Stop() end
        UIProbe:SetDriverActive(false)
        local s = UIProbe.Recorder:Stop("logout")
        UIProbe.active = false; UIProbe.mode = nil
        if s then UIProbe.Export:BuildSummary(s) end
    end
end)
