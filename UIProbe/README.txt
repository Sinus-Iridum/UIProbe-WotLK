UIProbe v1.05.000
=================
Author / Maintainer: Sinus_Iridum
Client: World of Warcraft 3.3.5a (Interface 30300)

PURPOSE
-------
UIProbe is a UI/addon forensic recorder. Its core question is not merely
"what tooltip text appeared?" but:

  - What Lua-visible UI object is this?
  - Which addon appears to own its scripts?
  - Which addon/function touched a related object?
  - What frame script/event triggered the chain?
  - What state changed?
  - What frames appeared?
  - What events and subscribers are involved?
  - What changed between two UI snapshots or sessions?
  - What is consuming addon memory / profiled CPU?

The evidence model deliberately distinguishes:

  TARGET        object actually modified (for example GameTooltip)
  CONTEXT       related owner/frame (for example BuffButton1)
  ELEMENT OWNER addon/source inferred from the frame's attached scripts
  CALLER        nearest attributable Lua source that directly called the observed API
  TOUCH CHAIN   distinct addon sources visible deeper in that call stack
  TRIGGER       recent frame script correlated with the operation

UNKNOWN and Native/C are valid results. UIProbe does not fabricate ownership.

V1.03.000 INTEGRATED FORENSIC SUITE
-----------------------------------
This build folds the major roadmap systems into one development release:

  * Live forensic console
  * Tooltip call/state tracing and attribution
  * Frame registry with session IDs (F000001, ...)
  * Frame ownership/source inspection
  * Automatic mouse-focused frame trigger watching
  * Selected-frame script trigger tracing
  * Selected-frame state mutation detection
  * Script-change detection
  * Incremental new-frame detection
  * Whole-UI / visible / mouse / named-frame snapshots
  * Snapshot A/B diffing
  * Curated event recording
  * Opt-in RegisterAllEvents forensic mode
  * Event subscriber lookup via GetFramesRegisteredForEvent
  * Addon memory and scriptProfile-aware CPU snapshots
  * Session comparison
  * Optional Lua error timeline capture
  * Texture/FontString region inspection on deep single-frame snapshots
  * Combat/protected-state evidence
  * SavedVariables raw forensic archive

GUI
---
/uip opens the console.

Primary buttons:
  Park           - hide the large console and leave a small edge restore tab
  Trace Tooltip  - focused high-detail GameTooltip trace
  Start Recorder - broad integrated recorder (tooltip + mouse + curated events)
  Stop           - stop current session
  Pause View     - freeze list refreshing while recording continues
  Follow         - keep the list pinned to newest matching records
  View           - cycle TOUCHES / SIGNAL / ALL
  < Session / Session > - browse stored sessions
  Inspect Mouse  - deep snapshot of the frame under the cursor
  Trace Mouse    - selected-frame scripts + state-change tracing
  Snap All       - lightweight whole-UI snapshot
  Snap Mouse     - deep snapshot of the current mouse frame
  Events         - curated event tracing
  Profile        - memory/CPU snapshot (frame CPU if scriptProfile is enabled)
  Errors         - opt-in Lua error timeline wrapper
  Diff Last2     - compare the newest two snapshots in the current session

The TOUCHES view is the default. SIGNAL and ALL remain available.

COMMANDS
--------
/uip
/uip start
/uip stop
/uip trace tooltip
/uip trace frame mouse
/uip trace frame <FrameName|F000001>
/uip trace events
/uip trace events all
/uip inspect mouse
/uip inspect <FrameName|F000001>
/uip tree mouse
/uip tree <FrameName|F000001>
/uip snap all
/uip snap visible
/uip snap mouse
/uip snap <FrameName|F000001>
/uip diff <snapshotA> <snapshotB>
/uip compare <sessionA> <sessionB>
/uip eventframes <EVENT>
/uip profile
/uip profile mouse
/uip profile <FrameName|F000001>
/uip errors on
/uip errors off
/uip find <text>
/uip mark <text>
/uip status
/uip sessions
/uip summary [sessionID]
/uip privacy on|off
/uip limits [100..50000]
/uip export
/uip resetpos
/uip wipe confirm
/uip wipeall confirm

SNAPSHOT NOTES
--------------
"Snap All" and "Snap Visible" are intentionally lightweight: they capture frame
identity, ownership/scripts, geometry and state, but do not recursively dump every
child region. "Snap Mouse" / named-frame snapshots include deeper region/child
information where the 3.3.5 API exposes it.

EVENT NOTES
-----------
Curated event tracing is suitable for normal forensic sessions. "trace events all"
uses RegisterAllEvents and is intentionally noisy; use it only for short captures.

PROFILING NOTES
---------------
Memory profiling works without scriptProfile. CPU profiling requires the persistent
CVar scriptProfile to be 1 before login/reload. UIProbe never changes that CVar
silently. Typical manual setup:

  /console scriptProfile 1
  /reload

ERROR CAPTURE
-------------
Error timeline capture replaces the current Lua error handler with a forwarding
wrapper while enabled. It is OFF by default because error-handler addons such as
BugSack may also manage this global handler. UIProbe restores the previous handler
only if its own wrapper is still current.

DATA / EXPORT
-------------
Raw sessions are stored in UIProbeDB. After logout or /reload, the SavedVariables
file is normally:

  WTF\Account\<account>\SavedVariables\UIProbe.lua

WoW addons cannot arbitrarily write external files, so SavedVariables remains the
canonical raw export.

SAFETY / LIMITS
---------------
UIProbe favors HookScript, hooksecurefunc, GetScript, EnumerateFrames and snapshots.
It does not attempt to bypass protected-frame/combat restrictions. It does not
inspect C++ internals, network traffic, GPU state or arbitrary process memory.

Attribution from post-hooks is evidence, not omniscience. Some calls collapse to
Native/C or UNKNOWN. Trigger correlation and frame-script ownership are stored
separately so the tool can show what it knows without pretending those concepts are
the same thing.


1.03.001 safety / retention changes
---------------------------------
- Stored forensic sessions are automatically pruned to the newest 8 by default.
- Wipe Sessions in the GUI requires a second confirmation click within 5 seconds.
- /uip wipe confirm erases stored sessions while keeping preferences.
- Passive mouse tracing is observation-only. UIProbe no longer HookScripts every frame crossed by the cursor.
- Anonymous frame-creation spam is suppressed by default.
- Copy View prepares large exports across multiple frames instead of constructing and laying out the whole block in one frame.


1.04.000 forensic quality / storage changes
-------------------------------------------
- Tooltip call records are now diff-first: the trace-start checkpoint plus sequential line diffs preserve tooltip mutations without duplicating the full tooltip before/after every call.
- Small tooltip diffs (up to four changes) are shown completely in Copy View instead of hiding the second/third changes behind +N.
- Attribution terminology now says CALLER / TOUCH SOURCE. Hooked addons that call Show, SetOwner, AddLine, etc. are still legitimate touches; this label no longer implies frame ownership or original tooltip authorship.
- A compact TOUCH CHAIN records distinct addons visible deeper in the stack.
- Full raw stacks are retained for dedicated tooltip-forensic captures and high-value content setters, while broad sessions keep compact caller/source/line evidence.
- High-frequency events are bucket-coalesced over a short window, preserving occurrence counts and timing while preventing COMBAT_LOG_EVENT_UNFILTERED bursts from consuming hundreds of rows.
- Frame-forensic sessions no longer start the broad event tracer and tooltip logging is restricted to the traced frame / its recent trigger context.
- Session summaries now report UIProbe memory start/stop/delta and top caller -> element-owner interactions.
- Existing historical sessions are not destructively rewritten; the compact storage model applies to new captures. Old SavedVariables shrink through normal pruning or the explicit Wipe Data command.


1.04.001 copy / wipe UI hotfix
--------------------------------
- The selectable Copy View EditBox no longer shares/overlaps the action-button hit region.
- Ctrl+A selection is cleared when the EditBox loses focus, so nearby controls remain usable.
- The GUI button is named Wipe Sessions: it deletes all stored UIProbe capture sessions/history and resets session numbering while preserving UIProbe settings.
- The SavedVariables file is rewritten/shrunk by the client on logout or reload.


1.05.000 console mobility / help / reset controls
--------------------------------------------------
- Every main console button now has a hover tooltip explaining its purpose and important side effects.
- Park hides the large console and leaves a small < UIProbe edge tab. Recording/tracing keeps running while parked.
- Dragged console position is saved in UIProbeDB.settings.windowPosition.
- /uip resetpos clears the saved coordinates and restores the default centered console position.
- /uip wipe confirm removes stored sessions/history only and preserves settings.
- /uip wipeall confirm performs a full factory reset: sessions, settings/preferences, saved position, and UI runtime state return to defaults.
- /uip resetall confirm and /uip factoryreset confirm are aliases for the same full reset.
