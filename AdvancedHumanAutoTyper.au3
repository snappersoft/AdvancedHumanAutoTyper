; ============================================================
; Advanced Human Auto Typer
; ------------------------------------------------------------
; A standalone Windows GUI auto-typer written in AutoIt.
;
; It emits real OS keyboard input through SendInput/Send. In
; background mode it posts Windows messages directly to the selected
; control instead, so typing can continue into that window even if
; another window is foreground. It does not need a browser extension.
;
; Hotkeys:
;   F9  - Start / Stop
;   F10 - Pause / Resume
;   F11 - Stop immediately
;   Ctrl+Alt+X - Emergency exit (closes the tool immediately)
;
; Save this file as AdvancedHumanAutoTyper.au3 and run it with
; AutoIt3.exe, or compile it with Aut2Exe / SciTE's Compile tool.
; ============================================================

; -------------------- Includes --------------------
; GUI constants such as $GUI_CHECKED, $GUI_EVENT_CLOSE, etc.
#include <GUIConstantsEx.au3>

; Windows style constants such as $WS_MINIMIZEBOX and $WS_VSCROLL.
#include <WindowsConstants.au3>

; Edit-control constants such as $ES_MULTILINE and $ES_AUTOVSCROLL.
#include <EditConstants.au3>

; Combo-box constants such as $CBS_DROPDOWNLIST.
#include <ComboConstants.au3>

; Helper functions for combo boxes: _GUICtrlComboBox_*.
#include <GuiComboBox.au3>

; -------------------- Global GUI handles --------------------
; These variables hold the IDs returned by the GUICtrlCreate*
; functions. They are used later to read or update the controls.
Global $g_hGui = 0              ; Main window handle.
Global $g_txtText = 0           ; Multi-line text box containing the text to type.
Global $g_sldSpeed = 0          ; WPM slider.
Global $g_sldError = 0          ; Typo-rate slider.
Global $g_chkErrors = 0         ; "Human-like typos" checkbox.
Global $g_chkMinimize = 0       ; "Minimize GUI while typing" checkbox.
Global $g_chkBackground = 0     ; "Background mode (no focus steal)" checkbox.
Global $g_cmbTarget = 0         ; Target-window dropdown.
Global $g_btnRefresh = 0        ; "Refresh list" button.
Global $g_btnStart = 0          ; Start button.
Global $g_btnPause = 0          ; Pause button.
Global $g_btnStop = 0           ; Stop button.
Global $g_btnExit = 0           ; Exit button.
Global $g_lblStatus = 0         ; Status text at the bottom.
Global $g_lblSpeed = 0          ; Live WPM value label.
Global $g_lblError = 0          ; Live typo-rate value label.

; -------------------- Runtime state --------------------
; These flags coordinate the GUI, hotkeys, and typing loop.
Global $g_bTyping = False       ; True while a typing run is active.
Global $g_bPaused = False       ; True while the run is paused.
Global $g_bStop = False         ; True when the current run must stop.
Global $g_bFromHotkey = False   ; True when F9 started the run, not the button.
Global $g_bBackground = False   ; True when using ControlSend instead of SendInput.
Global $g_hBgTarget = 0         ; Window handle used by background mode.
Global $g_sBgControl = ""       ; Control inside that window that receives the text.
Global $g_sText = ""            ; Snapshot of the text being typed.
Global $g_iSendFailures = 0     ; Counts consecutive SendInput failures.

; -------------------- AI agent interface --------------------
; An external AI agent (or any script) can drive this tool so it types
; into user space like a human. Two mechanisms are supported:
;   1. Command-line switches at startup (e.g. /text /speed /target /start).
;   2. A command file: write commands to hat-agent-command.txt; the tool
;      reads and deletes it, and writes status to hat-agent-status.txt.
; Both work while the GUI is visible and while typing is running.
Global $g_bAgentMode = False        ; True when driven by an agent.
Global $g_bAgentStartPending = False; True when the agent asked to start.
Global $g_fLastAgentStatus = TimerInit()  ; Throttles status-file writes.
Global $sAgentStatusFile = @ScriptDir & "\hat-agent-status.txt"
Global $sAgentCommandFile = @ScriptDir & "\hat-agent-command.txt"
Global $sAgentTextFile = @ScriptDir & "\hat-agent-text.txt"

; -------------------- Background-mode state --------------------
; Background mode posts Windows messages directly to the selected
; control instead of using global keyboard focus, so typing can
; continue into the chosen window even while the user works in
; another window. Best-effort: classic Win32 edit controls usually
; accept posted input; Chrome/Electron/UWP apps often ignore it.
Global $g_hBgCtrl = 0           ; Handle of the background target control.
Global $g_hAgentTarget = 0      ; Target handle resolved by /target or SETTARGET.

; Virtual keys used by background posting. ($WM_CHAR, $WM_KEYDOWN and
; $WM_KEYUP are already defined by the WindowsConstants.au3 include.)
Global Const $VK_RETURN = 0x0D      ; Enter key.
Global Const $VK_TAB = 0x09         ; Tab key.
Global Const $VK_BACK = 0x08        ; Backspace key.

; -------------------- Target-window arrays --------------------
; The dropdown and these arrays share the same indexes:
;   index 0 = "Active window at start" (no specific window)
;   index 1..n = real top-level windows
Global $g_aWinHandles[1] = [0]       ; Window handles.
Global $g_aWinTitles[1] = [""]       ; Window titles (kept for debugging/readability).

; ============================================================
; GUI construction
; ============================================================

; Create the main window. $WS_MINIMIZEBOX lets the user minimize it.
$g_hGui = GUICreate("Advanced Human Auto Typer", 600, 470, -1, -1, _
    BitOR($GUI_SS_DEFAULT_GUI, $WS_MINIMIZEBOX))

; Text label and multi-line edit box.
GUICtrlCreateLabel("Text to type:", 16, 14, 120, 20)
$g_txtText = GUICtrlCreateEdit("", 16, 36, 568, 150, _
    BitOR($ES_MULTILINE, $ES_WANTRETURN, $ES_AUTOVSCROLL))
GUICtrlSetTip($g_txtText, "Type or paste the text you want emitted as keystrokes.")

; Speed slider: 10 to 200 words per minute.
GUICtrlCreateLabel("Speed (WPM):", 16, 200, 90, 20)
$g_sldSpeed = GUICtrlCreateSlider(110, 196, 300, 26)
GUICtrlSetLimit($g_sldSpeed, 200, 10)
GUICtrlSetData($g_sldSpeed, 60)
$g_lblSpeed = GUICtrlCreateLabel("60", 420, 200, 40, 20)

; Error-rate slider: 0 to 30 percent.
GUICtrlCreateLabel("Error rate (%):", 16, 234, 90, 20)
$g_sldError = GUICtrlCreateSlider(110, 230, 300, 26)
GUICtrlSetLimit($g_sldError, 30, 0)
GUICtrlSetData($g_sldError, 5)
$g_lblError = GUICtrlCreateLabel("5%", 420, 234, 40, 20)

; Typo and minimize options.
$g_chkErrors = GUICtrlCreateCheckbox("Human-like typos", 16, 268, 150, 20)
GUICtrlSetState($g_chkErrors, $GUI_CHECKED)
$g_chkMinimize = GUICtrlCreateCheckbox("Minimize GUI while typing", 176, 268, 200, 20)
GUICtrlSetState($g_chkMinimize, $GUI_CHECKED)
$g_chkBackground = GUICtrlCreateCheckbox("Background mode", 376, 268, 200, 20)
GUICtrlSetTip($g_chkBackground, "Type into the selected window without stealing focus. Works with many classic Win32 controls; Chrome/Electron/UWP apps may ignore it. Foreground mode is more reliable.")

; Target-window dropdown. The height argument (200) is the height
; of the drop-down list, not the visible combo box.
GUICtrlCreateLabel("Target window:", 16, 300, 120, 20)
$g_cmbTarget = GUICtrlCreateCombo("", 16, 322, 460, 200, BitOR($CBS_DROPDOWNLIST, $WS_VSCROLL))
$g_btnRefresh = GUICtrlCreateButton("Refresh list", 486, 320, 98, 26)
GUICtrlSetTip($g_cmbTarget, "Pick a window. 'Active window at start' uses whatever is focused. Click the target text field during the countdown.")

; Action buttons.
$g_btnStart = GUICtrlCreateButton("Start / F9", 16, 362, 130, 32)
$g_btnPause = GUICtrlCreateButton("Pause / F10", 156, 362, 130, 32)
$g_btnStop = GUICtrlCreateButton("Stop / F11", 296, 362, 130, 32)
$g_btnExit = GUICtrlCreateButton("Exit (Ctrl+Alt+X)", 436, 362, 148, 32)

; Helpful reminder text.
GUICtrlCreateLabel("OS-level typing: trusted keydown/keyup in any app. F9 start/stop, F10 pause, F11 stop, Ctrl+Alt+X exit.", _
    16, 406, 568, 20)

; Status line, shown in dark green.
$g_lblStatus = GUICtrlCreateLabel("Ready", 16, 432, 568, 28)
GUICtrlSetColor($g_lblStatus, 0x006400)

; Show the window and fill the target-window dropdown.
RefreshWindowList()

; Let an AI agent (or any script) pre-configure the tool via command-line
; switches before the window is shown, so the agent can drive it headlessly.
; If /start was passed, typing begins right after the window appears.
ParseCommandLine()

GUISetState(@SW_SHOW, $g_hGui)

; If the agent asked us to start typing, do it now that the GUI is visible.
If $g_bAgentStartPending Then StartTyping()

; Global hotkeys. Ctrl+Alt+X is the emergency exit even during typing.
; F12 cannot be registered by AutoIt on many systems (HotKeySet returns 0),
; so a modifier combination is used instead.
HotKeySet("{F9}", "ToggleStart")
HotKeySet("{F10}", "TogglePause")
HotKeySet("{F11}", "StopTyping")
HotKeySet("^!x", "EmergencyExit")

; Ensure tooltips and hotkeys are cleaned up when the script exits.
OnAutoItExitRegister("Cleanup")

; ============================================================
; Main GUI message loop
; ============================================================

; $iLastSpeed and $iLastError remember the previous slider values
; so the labels are only updated when they change.
Local $iMsg = 0, $iLastSpeed = -1, $iLastError = -1

While 1
    ; Wait for a GUI event (button click, close, slider move, etc.).
    $iMsg = GUIGetMsg()

    ; Handle the important controls.
    Switch $iMsg
        Case $GUI_EVENT_CLOSE, $g_btnExit
            ; Close the window or click Exit: terminate immediately.
            EmergencyExit()

        Case $g_btnStart
            ; The button starts typing into the selected target window.
            $g_bFromHotkey = False
            StartTyping()

        Case $g_btnRefresh
            ; Re-scan the desktop for open windows.
            RefreshWindowList()

        Case $g_btnPause
            ; Pause/resume the current run.
            TogglePause()

        Case $g_btnStop
            ; Stop the current run but keep the GUI open.
            StopTyping()
    EndSwitch

    ; Update the live speed label if the slider moved.
    If GUICtrlRead($g_sldSpeed) <> $iLastSpeed Then
        $iLastSpeed = GUICtrlRead($g_sldSpeed)
        GUICtrlSetData($g_lblSpeed, String($iLastSpeed))
    EndIf

    ; Update the live error-rate label if the slider moved.
    If GUICtrlRead($g_sldError) <> $iLastError Then
        $iLastError = GUICtrlRead($g_sldError)
        GUICtrlSetData($g_lblError, String($iLastError) & "%")
    EndIf

    ; Let an AI agent drive the tool while it is idle.
    AgentPoll()
WEnd

; ============================================================
; Control / state functions
; ============================================================

; F9 handler: start a run, or stop the active run.
Func ToggleStart()
    If $g_bTyping Then
        ; Already typing: F9 acts as Stop.
        StopTyping()
    Else
        ; Remember that the hotkey started this run. Hotkey starts
        ; use a shorter countdown because the target is already focused.
        $g_bFromHotkey = True
        StartTyping()
        $g_bFromHotkey = False
    EndIf
EndFunc   ;==>ToggleStart

; F10 / Pause button handler.
Func TogglePause()
    ; Pause only makes sense while a run is active.
    If Not $g_bTyping Then Return

    $g_bPaused = Not $g_bPaused
    If $g_bPaused Then
        SetStatus("Paused (F10 to resume).")
    Else
        SetStatus("Resuming...")
    EndIf
EndFunc   ;==>TogglePause

; F11 / Stop button handler.
; This only sets flags. The typing loop checks them between characters,
; and SleepSmall() checks them every few milliseconds.
Func StopTyping()
    $g_bStop = True
    $g_bTyping = False
    $g_bPaused = False
    ToolTip("")
    SetStatus("Stopped.")
EndFunc   ;==>StopTyping

; Ctrl+Alt+X / Exit button handler.
; Exits immediately, even if the typing loop is in the middle of a run.
Func EmergencyExit()
    ; Raise every stop flag first, then unregister hotkeys and quit.
    $g_bStop = True
    $g_bTyping = False
    $g_bPaused = False
    ToolTip("")

    ; Remove hotkeys so they do not fire while the process is closing.
    HotKeySet("{F9}")
    HotKeySet("{F10}")
    HotKeySet("{F11}")
    HotKeySet("^!x")

    ; Exit the AutoIt process now.
    Exit
EndFunc   ;==>EmergencyExit

; Update the status label and, in agent mode, the status file.
Func SetStatus($sText)
    GUICtrlSetData($g_lblStatus, $sText)
    If $g_bAgentMode And TimerDiff($g_fLastAgentStatus) > 1000 Then
        $g_fLastAgentStatus = TimerInit()
        WriteAgentStatus("status=" & $sText)
    EndIf
EndFunc   ;==>SetStatus

; Process GUI messages from inside the typing loop.
; This is what makes Stop/Pause/Exit buttons respond while TypeLoop()
; is busy. Start and Refresh are intentionally ignored during a run.
Func PumpGui()
    Local $iMsg = GUIGetMsg()

    Switch $iMsg
        Case $GUI_EVENT_CLOSE, $g_btnExit
            ; Exit immediately.
            EmergencyExit()

        Case $g_btnStop
            ; Stop the run; SleepSmall()/TypeLoop() will notice the flag.
            StopTyping()

        Case $g_btnPause
            ; Pause or resume the run.
            TogglePause()
    EndSwitch
EndFunc   ;==>PumpGui

; ============================================================
; Target-window dropdown
; ============================================================

; Rebuild the dropdown from the current top-level windows.
Func RefreshWindowList()
    Local $aWin = WinList()                  ; 2D array: [index][0]=title, [1]=handle.
    Local $hActive = WinGetHandle("[ACTIVE]") ; Current foreground window.
    Local $hWnd = 0, $sTitle = ""
    Local $i = 0, $iCount = 1, $iSelect = 0

    ; Clear the combo box and add the "no specific window" entry.
    _GUICtrlComboBox_ResetContent($g_cmbTarget)
    _GUICtrlComboBox_AddString($g_cmbTarget, "Active window at start")

    ; Reset the parallel arrays. Index 0 is the sentinel entry.
    ReDim $g_aWinHandles[1]
    ReDim $g_aWinTitles[1]
    $g_aWinHandles[0] = 0
    $g_aWinTitles[0] = "Active window at start"

    ; Walk every top-level window returned by WinList().
    For $i = 1 To UBound($aWin) - 1
        $hWnd = $aWin[$i][1]
        $sTitle = $aWin[$i][0]

        ; Skip invalid handles, our own GUI, untitled windows, and
        ; windows that are not currently visible.
        If $hWnd = 0 Then ContinueLoop
        If $hWnd = $g_hGui Then ContinueLoop
        If $sTitle = "" Then ContinueLoop
        If Not BitAND(WinGetState($hWnd), 2) Then ContinueLoop

        ; Grow the arrays and add the title to the dropdown.
        ReDim $g_aWinHandles[$iCount + 1]
        ReDim $g_aWinTitles[$iCount + 1]
        $g_aWinHandles[$iCount] = $hWnd
        $g_aWinTitles[$iCount] = $sTitle
        _GUICtrlComboBox_AddString($g_cmbTarget, $sTitle)
        $iCount += 1
    Next

    ; If the foreground window is in the list, select it automatically.
    For $i = 1 To UBound($g_aWinHandles) - 1
        If $g_aWinHandles[$i] = $hActive Then
            $iSelect = $i
            ExitLoop
        EndIf
    Next
    _GUICtrlComboBox_SetCurSel($g_cmbTarget, $iSelect)
EndFunc   ;==>RefreshWindowList

; Return the handle of the currently selected dropdown item.
; 0 means "use whatever window is active when typing starts".
Func GetSelectedTarget()
    Local $iSel = _GUICtrlComboBox_GetCurSel($g_cmbTarget)

    ; Index 0 is the sentinel; -1 means nothing selected.
    If $iSel <= 0 Then Return 0
    If $iSel >= UBound($g_aWinHandles) Then Return 0

    Return $g_aWinHandles[$iSel]
EndFunc   ;==>GetSelectedTarget

; ============================================================
; Main typing flow
; ============================================================

; Validate the input, activate the target, count down, then type.
Func StartTyping()
    ; Ignore a second Start request while a run is already active.
    If $g_bTyping Then Return

    ; Read and validate the text box.
    Local $sText = GUICtrlRead($g_txtText)
    If $sText = "" Then
        SetStatus("Enter some text first.")
        Return
    EndIf

    ; Snapshot the text and reset the run state.
    $g_sText = $sText
    $g_bTyping = True
    $g_bStop = False
    $g_bPaused = False
    $g_iSendFailures = 0

    ; Read the typing mode. Background mode sends window messages to the
    ; selected control instead of using the global keyboard focus.
    $g_bBackground = (GUICtrlRead($g_chkBackground) = $GUI_CHECKED)

    ; Find the selected target window. In agent mode, prefer the handle
    ; resolved by /target or SETTARGET (more robust than combo index).
    Local $hTarget = 0
    If $g_bAgentMode And $g_hAgentTarget <> 0 Then
        $hTarget = $g_hAgentTarget
    Else
        $hTarget = GetSelectedTarget()
    EndIf

    If $hTarget <> 0 Then
        ; A specific window was selected: make sure it still exists.
        If Not WinExists($hTarget) Then
            SetStatus("Selected window no longer exists. Click Refresh list.")
            $g_bTyping = False
            Return
        EndIf

        ; Foreground mode needs the window active. Background mode must
        ; NOT activate it, because the user may be working elsewhere.
        If Not $g_bBackground Then
            WinActivate($hTarget)
            SleepSmall(250)
            If Not WinActive($hTarget) Then
                SetStatus("Could not activate the selected window.")
                $g_bTyping = False
                Return
            EndIf
        EndIf
    Else
        ; Use the window that is active right now.
        $hTarget = WinGetHandle("[ACTIVE]")

        ; If the tool's own GUI is active, the user must choose a target
        ; or press F9 while the real target app is focused.
        If $hTarget = $g_hGui Then
            SetStatus("Choose a target window, or press F9 while the target app is focused.")
            $g_bTyping = False
            Return
        EndIf
    EndIf

    ; Background mode: send text directly to the selected window/control
    ; without activating it. The user can keep another window focused.
    If $g_bBackground Then
        $g_hBgTarget = $hTarget

        ; Ask the target window which child control currently has focus
        ; inside it. If none is reported, post messages to the window itself.
        $g_sBgControl = ControlGetFocus($hTarget)

        ; Resolve the real control handle. Posting goes directly to this
        ; handle, so delivery keeps working after the window loses focus.
        $g_hBgCtrl = FindEditControl($hTarget)

        SetStatus("Background mode: " & WinGetTitle($hTarget) & " [" & $g_sBgControl & "]")

        ; Minimizing the tool does not affect the background target.
        If GUICtrlRead($g_chkMinimize) = $GUI_CHECKED Then
            GUISetState(@SW_MINIMIZE, $g_hGui)
        EndIf

        ; Minimized windows often ignore background messages.
        If BitAND(WinGetState($hTarget), 16) Then
            SetStatus("Background mode: target is minimized; results may be unreliable.")
        EndIf

        SleepSmall(300)
        TypeLoop()
        Return
    EndIf

    ; Foreground mode: optionally minimize, then re-activate the target.
    If GUICtrlRead($g_chkMinimize) = $GUI_CHECKED Then
        GUISetState(@SW_MINIMIZE, $g_hGui)
        If $hTarget <> 0 And $hTarget <> $g_hGui Then
            WinActivate($hTarget)
        EndIf
    EndIf

    ; A window can be active while its edit control still lacks the
    ; caret. The countdown gives the user time to click the exact field.
    ; Button starts get 3 seconds; F9 starts get 1 second. Agent starts
    ; skip the countdown entirely so the agent can drive without waiting.
    Local $iCountdown = 3
    Local $i = 0
    If $g_bFromHotkey Then $iCountdown = 1
    If $g_bAgentMode Then $iCountdown = 0

    For $i = $iCountdown To 1 Step -1
        ToolTip("Advanced Human Auto Typer: typing in " & $i & "s - click the target text field", 20, 20)
        SleepSmall(1000)

        ; If F11/Ctrl+Alt+X/Exit was pressed during the countdown, abort.
        If $g_bStop Then
            ToolTip("")
            $g_bTyping = False
            Return
        EndIf
    Next
    ToolTip("")

    ; All checks passed: enter the character loop.
    SetStatus("Typing...")
    If $g_bAgentMode Then
        Local $sMode = "foreground"
        If $g_bBackground Then $sMode = "background"
        WriteAgentStatus("started target=" & WinGetTitle($hTarget) & " mode=" & $sMode)
    EndIf
    TypeLoop()
EndFunc   ;==>StartTyping

; The main character loop. It checks the stop/pause flags between
; characters and pumps GUI messages so buttons stay responsive.
Func TypeLoop()
    Local $iWpm = GUICtrlRead($g_sldSpeed)
    Local $fErrorRate = GUICtrlRead($g_sldError) / 100.0
    Local $bDoErrors = (GUICtrlRead($g_chkErrors) = $GUI_CHECKED)
    Local $iLen = StringLen($g_sText)
    Local $i = 1
    Local $sPrev = "", $sChar = "", $sNext = ""

    While $i <= $iLen And Not $g_bStop
        ; Let the Stop/Pause/Exit buttons work during the run.
        PumpGui()

        ; If paused, keep pumping messages until resumed or stopped.
        While $g_bPaused And Not $g_bStop
            PumpGui()
            Sleep(20)
        WEnd
        If $g_bStop Then ExitLoop

        ; Get the current character.
        $sChar = StringMid($g_sText, $i, 1)

        ; Skip carriage returns; @LF is emitted as Enter.
        If $sChar = @CR Then
            $i += 1
            ContinueLoop
        EndIf

        ; Look ahead for the next character (used by delay logic).
        $sNext = ""
        If $i < $iLen Then $sNext = StringMid($g_sText, $i + 1, 1)

        ; Human-like delay before this character.
        SleepSmall(CalcDelay($iWpm, $sPrev, $sChar, $sNext))
        If $g_bStop Then ExitLoop

        ; Either emit a typo+correction or emit the correct character.
        If $bDoErrors And $fErrorRate > 0 And Random() < $fErrorRate _
            And $sChar <> " " And $sChar <> @LF And $sChar <> @CR Then
            TypeWithError($sChar)
        Else
            TypeChar($sChar)
        EndIf

        ; Advance and update the status line.
        $sPrev = $sChar
        $i += 1
        SetStatus("Typed " & $i & " / " & $iLen & " characters")
    WEnd

    ; Report how the run ended.
    If $g_bStop Then
        SetStatus("Stopped at " & ($i - 1) & " / " & $iLen)
    Else
        SetStatus("Done - " & $iLen & " characters typed.")
    EndIf

    ; Tell the agent how the run ended.
    If $g_bAgentMode Then
        If $g_bStop Then
            WriteAgentStatus("stopped at=" & ($i - 1) & "/" & $iLen)
        Else
            WriteAgentStatus("done typed=" & $iLen & "/" & $iLen)
        EndIf
    EndIf

    ; Clear the active-run flags.
    $g_bTyping = False
    $g_bPaused = False
EndFunc   ;==>TypeLoop

; ============================================================
; Timing / human-rhythm functions
; ============================================================

; Calculate a delay in milliseconds for one character.
; The base comes from WPM, then several human-like adjustments
; are applied: log-normal-ish jitter, hand alternation, doubled
; letters, punctuation pauses, and occasional thinking pauses.
Func CalcDelay($iWpm, $sPrev, $sChar, $sNext)
    ; Keep the WPM in a sane range.
    Local $iEffWpm = $iWpm
    If $iEffWpm < 20 Then $iEffWpm = 20

    ; 5 characters per word, 60000 ms per minute.
    Local $base = 60000.0 / (5.0 * $iEffWpm)

    ; Sum of three uniforms is closer to a normal distribution than
    ; a single uniform multiplier.
    Local $jitter = (Random() + Random() + Random() - 1.5) * 0.42
    Local $delay = $base * Exp($jitter)

    ; Adjust based on the previous character.
    If $sPrev <> "" Then
        Local $h1 = HandOf($sPrev)
        Local $h2 = HandOf($sChar)

        ; Same hand: slightly slower. Alternating hands: slightly faster.
        If $h1 <> "" And $h1 = $h2 Then
            $delay *= 1.10 + Random() * 0.14
        ElseIf $h1 <> "" And $h2 <> "" Then
            $delay *= 0.88 + Random() * 0.10
        EndIf

        ; Doubled letters are usually faster.
        If $sPrev = $sChar Then
            $delay *= 0.55 + Random() * 0.15
        EndIf
    EndIf

    ; Slight pause after a space before punctuation.
    If $sChar = " " And $sNext <> "" And StringInStr(".,!?;:", $sNext) > 0 Then
        $delay *= 1.12
    EndIf

    ; Occasional longer "thinking" pause.
    If Random() < 0.02 Then
        $delay += 140 + Random() * 260
    EndIf

    Return $delay
EndFunc   ;==>CalcDelay

; Return "L" for left-hand keys, "R" for right-hand keys, or "".
Func HandOf($c)
    Local $l = StringLower($c)
    If StringLen($l) <> 1 Then Return ""
    If StringInStr("qazwsx", $l) > 0 Then Return "L"
    If StringInStr("plmoknijb", $l) > 0 Then Return "R"
    Return ""
EndFunc   ;==>HandOf

; Sleep in short slices so Stop/Pause/Exit remain responsive.
; It also pumps GUI messages, which is why the buttons work while
; the typing loop is running.
Func SleepSmall($ms)
    Local $timer = TimerInit()

    While TimerDiff($timer) < $ms
        ; F11/Ctrl+Alt+X may have set the stop flag.
        If $g_bStop Then Return

        ; Process button clicks and window-close events.
        PumpGui()

        ; Let an AI agent issue STOP/PAUSE/EXIT while typing runs.
        AgentPoll()

        ; If paused, wait in a small loop and keep pumping messages.
        While $g_bPaused And Not $g_bStop
            PumpGui()
            AgentPoll()
            Sleep(20)
        WEnd

        ; Small sleep to avoid a busy CPU loop.
        Sleep(5)
    WEnd
EndFunc   ;==>SleepSmall

; ============================================================
; AI agent interface functions
; ============================================================

; Write the latest agent status to the status file (overwrite, latest wins).
; An external agent polls hat-agent-status.txt to learn what the tool is doing.
Func WriteAgentStatus($sLine)
    Local $h = FileOpen($sAgentStatusFile, 2)
    If $h <> -1 Then
        FileWrite($h, @YEAR & "-" & @MON & "-" & @MDAY & " " & @HOUR & ":" & @MIN & ":" & @SEC & " " & $sLine & @CRLF)
        FileClose($h)
    EndIf
EndFunc   ;==>WriteAgentStatus

; Read and delete one command from the agent command file.
; The agent writes commands to hat-agent-command.txt; we consume them one at a time.
Func ReadAgentCommand()
    If Not FileExists($sAgentCommandFile) Then Return ""
    Local $s = FileRead($sAgentCommandFile)
    FileDelete($sAgentCommandFile)
    Return $s
EndFunc   ;==>ReadAgentCommand

; Select the dropdown item whose title matches $sTitle.
; Also remembers the handle so StartTyping() can use it directly
; (robust even if the combo index alignment is off).
Func AgentSetTarget($sTitle)
    For $i = 1 To UBound($g_aWinTitles) - 1
        If $g_aWinTitles[$i] = $sTitle Then
            _GUICtrlComboBox_SetCurSel($g_cmbTarget, $i)
            $g_hAgentTarget = $g_aWinHandles[$i]
            Return True
        EndIf
    Next
    Return False
EndFunc   ;==>AgentSetTarget

; Execute one agent command read from the command file.
; Commands: START STOP PAUSE RESUME EXIT STATUS SETTEXT SETTEXTFILE SETSPEED
;           SETERROR SETBACKGROUND SETTARGET
Func ProcessAgentCommand($sCmd)
    If $sCmd = "" Then Return

    ; Split into COMMAND word and optional ARG (the rest of the line).
    Local $s = StringStripWS($sCmd, 7)
    Local $iSp = StringInStr($s, " ")
    Local $sWord, $sArg
    If $iSp > 0 Then
        $sWord = StringUpper(StringLeft($s, $iSp - 1))
        $sArg = StringStripWS(StringMid($s, $iSp + 1), 3)
    Else
        $sWord = StringUpper($s)
        $sArg = ""
    EndIf

    Switch $sWord
        Case "START"
            ; Begin typing into the configured target (skips countdown in agent mode).
            If Not $g_bTyping Then StartTyping()

        Case "STOP"
            ; Stop the current run but keep the GUI open.
            StopTyping()

        Case "PAUSE", "RESUME"
            ; Toggle pause/resume.
            TogglePause()

        Case "EXIT"
            ; Emergency exit: close the tool immediately.
            EmergencyExit()

        Case "STATUS"
            ; Snapshot current state for the agent.
            WriteAgentStatus("polled typing=" & $g_bTyping & " paused=" & $g_bPaused & " stop=" & $g_bStop)

        Case "SETTEXT"
            ; Replace the text-to-type box contents (single line).
            ControlSetText("Advanced Human Auto Typer", "", $g_txtText, $sArg)

        Case "SETTEXTFILE"
            ; Replace the text-to-type box contents from a file (multi-line OK).
            If FileExists($sArg) Then
                Local $sFileText = FileRead($sArg)
                ControlSetText("Advanced Human Auto Typer", "", $g_txtText, $sFileText)
            EndIf

        Case "SETSPEED"
            ; Set WPM slider (10-200).
            Local $n = Number($sArg)
            If $n >= 10 And $n <= 200 Then GUICtrlSetData($g_sldSpeed, $n)

        Case "SETERROR"
            ; Set typo-rate slider percent (0-30).
            Local $n = Number($sArg)
            If $n >= 0 And $n <= 30 Then GUICtrlSetData($g_sldError, $n)

        Case "SETBACKGROUND"
            ; Enable/disable background mode (type without stealing focus).
            If $sArg = "1" Or StringLower($sArg) = "true" Then
                GUICtrlSetState($g_chkBackground, $GUI_CHECKED)
            Else
                GUICtrlSetState($g_chkBackground, $GUI_UNCHECKED)
            EndIf

        Case "SETTARGET"
            ; Select target window by title.
            AgentSetTarget($sArg)

    EndSwitch
EndFunc   ;==>ProcessAgentCommand

; Check for a new agent command and run it.
; Safe to call from SleepSmall() and the main loop, even while typing is running.
Func AgentPoll()
    If Not $g_bAgentMode Then Return
    Local $sCmd = ReadAgentCommand()
    If $sCmd <> "" Then ProcessAgentCommand($sCmd)
EndFunc   ;==>AgentPoll

; Handle command-line switches used by AI agents:
;   /text <text>        text to type (single line)
;   /textfile <path>    read text to type from a file (multi-line OK)
;   /speed <10-200>     words per minute
;   /error <0-30>       typo percent
;   /target <title>     select target window by title
;   /background 0|1     background mode (type without stealing focus)
;   /start              begin typing immediately (agent skips countdown)
;   /stop /pause /resume control a running job
;   /exit               quit immediately
;   /status             write status file and quit
Func ParseCommandLine()
    If $CmdLine[0] = 0 Then Return

    $g_bAgentMode = True
    Local $bDoStart = False
    Local $bDoExit = False
    Local $i = 1

    While $i <= $CmdLine[0]
        Local $s = $CmdLine[$i]
        Switch $s
            Case "/text"
                $i += 1
                If $i <= $CmdLine[0] Then ControlSetText("Advanced Human Auto Typer", "", $g_txtText, $CmdLine[$i])

            Case "/textfile"
                $i += 1
                If $i <= $CmdLine[0] And FileExists($CmdLine[$i]) Then
                    Local $sFileText = FileRead($CmdLine[$i])
                    ControlSetText("Advanced Human Auto Typer", "", $g_txtText, $sFileText)
                EndIf

            Case "/speed"
                $i += 1
                If $i <= $CmdLine[0] Then
                    Local $n = Number($CmdLine[$i])
                    If $n >= 10 And $n <= 200 Then GUICtrlSetData($g_sldSpeed, $n)
                EndIf

            Case "/error", "/errors"
                $i += 1
                If $i <= $CmdLine[0] Then
                    Local $n = Number($CmdLine[$i])
                    If $n >= 0 And $n <= 30 Then GUICtrlSetData($g_sldError, $n)
                EndIf

            Case "/target"
                $i += 1
                If $i <= $CmdLine[0] Then AgentSetTarget($CmdLine[$i])

            Case "/background"
                $i += 1
                If $i <= $CmdLine[0] Then
                    If $CmdLine[$i] = "1" Or StringLower($CmdLine[$i]) = "true" Then
                        GUICtrlSetState($g_chkBackground, $GUI_CHECKED)
                    Else
                        GUICtrlSetState($g_chkBackground, $GUI_UNCHECKED)
                    EndIf
                EndIf

            Case "/start"
                $bDoStart = True

            Case "/stop"
                StopTyping()

            Case "/pause", "/resume"
                TogglePause()

            Case "/exit"
                $bDoExit = True

            Case "/status"
                WriteAgentStatus("polled typing=" & $g_bTyping & " paused=" & $g_bPaused & " stop=" & $g_bStop)
                Exit
        EndSwitch
        $i += 1
    WEnd

    If $bDoExit Then Exit
    If $bDoStart Then $g_bAgentStartPending = True
EndFunc   ;==>ParseCommandLine

; ============================================================
; Character emission
; ============================================================

; Emit one character. Enter and Tab use virtual keys; everything
; else goes through Unicode SendInput.
Func TypeChar($ch)
    ; Never emit anything after an emergency stop.
    If $g_bStop Then Return

    ; Background mode sends window messages to the selected control
    ; instead of using global keyboard focus.
    If $g_bBackground Then
        BackgroundTypeChar($ch)
        Return
    EndIf

    Switch $ch
        Case @LF
            ; Newline: press the real Enter key.
            PressSpecialKey("{ENTER}")

        Case @TAB
            ; Tab: press the real Tab key.
            PressSpecialKey("{TAB}")

        Case @CR
            ; Carriage return is skipped; @LF handles newlines.
            Return

        Case Else
            ; Normal/Unicode character.
            UnicodeType($ch)
    EndSwitch
EndFunc   ;==>TypeChar

; Find the best edit-control handle inside a background window.
; Tries ControlGetFocus first (works if the window was recently active),
; then common control names Edit1..Edit10. Falls back to the window handle.
Func FindEditControl($hWnd)
    Local $s = ControlGetFocus($hWnd)
    If $s <> "" Then
        Local $h = ControlGetHandle($hWnd, "", $s)
        If $h <> 0 Then Return $h
    EndIf
    For $i = 1 To 10
        Local $h = ControlGetHandle($hWnd, "", "Edit" & $i)
        If $h <> 0 Then Return $h
    Next
    Return $hWnd
EndFunc   ;==>FindEditControl

; Post a single Windows message to a window/control handle.
Func PostBgMessage($hWnd, $iMsg, $wParam, $lParam = 0)
    DllCall("user32.dll", "lresult", "PostMessageW", _
        "hwnd", $hWnd, _
        "uint", $iMsg, _
        "wparam", $wParam, _
        "lparam", $lParam)
EndFunc   ;==>PostBgMessage

; Press and release a virtual key in the background target.
Func PostBgKey($vk)
    PostBgMessage($g_hBgCtrl, $WM_KEYDOWN, $vk)
    SleepSmall(10)
    PostBgMessage($g_hBgCtrl, $WM_KEYUP, $vk)
EndFunc   ;==>PostBgKey

; Press a special key such as {ENTER}, {TAB}, or {BACKSPACE}.
; Dispatches to the foreground or background target as appropriate.
Func PressSpecialKey($key)
    If $g_bBackground Then
        Switch $key
            Case "{ENTER}"
                PostBgKey($VK_RETURN)
            Case "{TAB}"
                PostBgKey($VK_TAB)
            Case "{BACKSPACE}"
                PostBgKey($VK_BACK)
        EndSwitch
    Else
        Send($key)
    EndIf
EndFunc   ;==>PressSpecialKey

; Emit one character into the selected background window/control.
; Posts WM_CHAR directly to the control's window handle. Posted input
; is delivered even while another window is foreground, so the user can
; keep working elsewhere. It is best-effort: classic Win32 edit controls
; usually accept it; Chrome/Electron/UWP apps often ignore posted input.
Func BackgroundTypeChar($ch)
    If $g_bStop Then Return

    Switch $ch
        Case @LF
            ; WM_CHAR with a carriage return produces a newline in edit
            ; controls; proven to work even when the target is background.
            PostBgMessage($g_hBgCtrl, $WM_CHAR, 0x0D)

        Case @TAB
            PostBgMessage($g_hBgCtrl, $WM_CHAR, 0x09)

        Case @CR
            Return

        Case Else
            ; WM_CHAR carries the Unicode character code in wParam.
            PostBgMessage($g_hBgCtrl, $WM_CHAR, AscW($ch))
    EndSwitch
EndFunc   ;==>BackgroundTypeChar

; Emit a wrong character, backspace over it, and then emit the
; correct character. Sometimes two wrong characters are used.
Func TypeWithError($ch)
    ; Wrong key near the intended key on a QWERTY layout.
    Local $wrong = NeighborKey($ch)
    TypeChar($wrong)
    SleepSmall(60 + Random() * 240)
    If $g_bStop Then Return

    ; Usually one wrong character; sometimes two.
    Local $corrections = 1
    If Random() < 0.28 Then
        TypeChar(NeighborKey($ch))
        $corrections = 2
        SleepSmall(50 + Random() * 180)
        If $g_bStop Then Return
    EndIf

    ; Delete the wrong character(s).
    Local $i = 0
    For $i = 1 To $corrections
        PressSpecialKey("{BACKSPACE}")
        If $i < $corrections Then
            SleepSmall(45 + Random() * 120)
            If $g_bStop Then Return
        EndIf
    Next

    ; Short reaction pause, then type the correct character.
    SleepSmall(70 + Random() * 260)
    If $g_bStop Then Return
    TypeChar($ch)
EndFunc   ;==>TypeWithError

; Pick a nearby key from the QWERTY rows. Used for typos.
Func NeighborKey($ch)
    Local $c = StringLower($ch)
    Local $rows[3] = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    Local $candidates = ""
    Local $r = 0

    ; Find the row containing this character.
    For $r = 0 To 2
        Local $p = StringInStr($rows[$r], $c)
        If $p > 0 Then
            ; Add the key to the left and right, if any.
            If $p > 1 Then $candidates &= StringMid($rows[$r], $p - 1, 1)
            If $p < StringLen($rows[$r]) Then $candidates &= StringMid($rows[$r], $p + 1, 1)

            ; Add the key above and below, if any.
            If $r > 0 Then
                Local $pu = StringInStr($rows[$r - 1], $c)
                If $pu > 0 Then $candidates &= StringMid($rows[$r - 1], $pu, 1)
            EndIf
            If $r < 2 Then
                Local $pd = StringInStr($rows[$r + 1], $c)
                If $pd > 0 Then $candidates &= StringMid($rows[$r + 1], $pd, 1)
            EndIf
            ExitLoop
        EndIf
    Next

    ; Non-letter or no neighbor: just return the original character.
    If $candidates = "" Then Return $ch

    ; Pick a random candidate and preserve the original case.
    Local $result = StringMid($candidates, Random(1, StringLen($candidates), 1), 1)
    If StringIsUpper($ch) Then $result = StringUpper($result)
    Return $result
EndFunc   ;==>NeighborKey

; Send every UTF-16 code unit in $text as KEYEVENTF_UNICODE input.
Func UnicodeType($text)
    Local $i = 0
    For $i = 1 To StringLen($text)
        ; Stop immediately if F11/Ctrl+Alt+X/Exit was pressed.
        If $g_bStop Then Return

        Local $code = AscW(StringMid($text, $i, 1))
        SendUnicodeInput($code, False) ; key down
        SendUnicodeInput($code, True)  ; key up
    Next
EndFunc   ;==>UnicodeType

; Send one Unicode code unit through user32.dll!SendInput.
; This produces real OS keyboard input, which browsers and other
; applications receive as trusted input.
Func SendUnicodeInput($code, $bKeyUp)
    ; INPUT structure for a keyboard event. The extra byte padding
    ; makes the structure large enough for the 64-bit INPUT layout.
    Local $tag = "uint type; ushort wVk; ushort wScan; uint dwFlags; uint time; ptr dwExtraInfo; byte pad[16]"
    Local $t = DllStructCreate($tag)

    ; KEYEVENTF_UNICODE tells Windows to use wScan as a character.
    ; KEYEVENTF_KEYUP marks the key-release event.
    Local $flags = 0x0004 ; KEYEVENTF_UNICODE
    If $bKeyUp Then $flags = BitOR($flags, 0x0002) ; KEYEVENTF_KEYUP

    ; Fill the INPUT structure.
    DllStructSetData($t, "type", 1) ; INPUT_KEYBOARD
    DllStructSetData($t, "wVk", 0)
    DllStructSetData($t, "wScan", $code)
    DllStructSetData($t, "dwFlags", $flags)
    DllStructSetData($t, "time", 0)
    DllStructSetData($t, "dwExtraInfo", 0)

    ; cbSize is sizeof(INPUT) for the *process* architecture, not the
    ; OS architecture. AutoIt3.exe is usually 32-bit on 64-bit Windows,
    ; so @CPUArch would give the wrong size here. @AutoItX64 is correct.
    Local $cbSize = 28
    If @AutoItX64 Then $cbSize = 40

    ; Call SendInput with one INPUT event.
    Local $aRet = DllCall("user32.dll", "uint", "SendInput", _
        "uint", 1, _
        "ptr", DllStructGetPtr($t), _
        "int", $cbSize)

    ; SendInput returns 0 if Windows rejected the event. Count failures
    ; and stop after three so the user gets a clear message instead of
    ; silently typing nothing.
    If IsArray($aRet) And $aRet[0] = 0 Then
        $g_iSendFailures += 1
        If $g_iSendFailures >= 3 Then
            $g_bStop = True
            SetStatus("SendInput failed. If the target app is elevated, run this tool as administrator.")
        EndIf
    EndIf
EndFunc   ;==>SendUnicodeInput

; ============================================================
; Shutdown cleanup
; ============================================================

; Called automatically when the script exits. Clears the tooltip and
; releases the global hotkeys so they do not stay registered.
Func Cleanup()
    ToolTip("")
    HotKeySet("{F9}")
    HotKeySet("{F10}")
    HotKeySet("{F11}")
    HotKeySet("^!x")

    ; Remove any stale command file so a leftover command is not acted on
    ; by a future run. Keep the status file so the agent can read the final state.
    FileDelete($sAgentCommandFile)
EndFunc   ;==>Cleanup
