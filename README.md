# AdvancedHumanAutoTyper
A standalone Windows GUI auto-typer written in AutoIt. It emits real Windows keyboard input through `SendInput` / `Send`, so it works in any application that accepts keystrokes — Notepad, Word, browser fields, dialogs, etc. — not just Chrome/Chromium. An external AI agent (or any script) can drive this tool so it types into user space like a human.
## Files

- `AdvancedHumanAutoTyper.au3` — AutoIt source.

## Run / compile

1. Install AutoIt 3 from <https://www.autoitscript.com/site/autoit/downloads/>.
   The SciTE editor included with AutoIt can run the script with **F5**.
2. To make a standalone EXE: open the script in SciTE and use
   **Tools -> Compile**, or run `Aut2Exe.exe` and select the `.au3` file.

No administrator rights are required.

## Usage

1. Paste or type the text into the large box.
2. Adjust **Speed (WPM)** and **Error rate (%)**.
3. Pick a window from the **Target window** dropdown. Click **Refresh list**
   after opening a new app. **Active window at start** uses whatever is focused
   when typing begins.
4. Click **Start / F9**. The selected window is activated, the GUI minimizes
   (if checked), and a short countdown gives you time to click the exact text
   field. Typing begins after the countdown.
5. If you prefer, focus the target field yourself and press **F9**; that uses
   a 1-second countdown.

6. **Background mode (type while working elsewhere):** Check **Background
   mode** before starting if you want typing to continue into the selected
   window even while you click around in other apps, on an external display,
   or on another virtual desktop. The tool posts Windows messages directly
   to the target control instead of taking keyboard focus, so you can keep
   another window foreground and the target never needs to be activated.

   Background mode is best-effort: classic Win32 edit controls (Notepad and
   similar) usually accept it, but Chrome/Electron/UWP apps often ignore
   posted input, and occasional characters can be dropped. If accuracy
   matters, leave Background mode unchecked and use the default foreground
   mode, which uses trusted OS-level keystrokes.

Hotkeys (global):

- **F9** — Start / Stop
- **F10** — Pause / Resume
- **F11** — Stop immediately
- **Ctrl+Alt+X** — Emergency exit (closes the tool immediately)

The **Stop**, **Pause**, and **Exit** buttons also work while typing. The
typing loop pumps GUI messages and checks the stop/pause flags between every
character and every short sleep.

## AI Agent Control

An external AI agent (or any script) can drive this tool so it types into
user space like a human. Two mechanisms are supported, and both work while
the GUI is visible and while typing is running.

### 1. Command-line switches (startup)

Launch the tool with switches to pre-configure it and start typing
immediately:

```
AdvancedHumanAutoTyper.au3 /target "Notepad" /text "Hello from agent" /speed 120 /error 2 /background 0 /start
;or if compiled
AdvancedHumanAutoTyper.exe /target "Notepad" /text "Hello from agent" /speed 120 /error 2 /background 0 /start

```

Switches:

| Switch | Meaning |
|--------|---------|
| `/text <text>` | Text to type (single line) |
| `/textfile <path>` | Read multi-line text from a file |
| `/speed <10-200>` | Words per minute |
| `/error <0-30>` | Typo percent |
| `/target <title>` | Select target window by title |
| `/background 0\|1` | Background mode (type without stealing focus) |
| `/start` | Begin typing immediately (agent skips countdown) |
| `/stop` | Stop a running job |
| `/pause` \| `/resume` | Pause or resume |
| `/exit` | Quit immediately |
| `/status` | Write status file and quit |

### 2. Command file (drive while running)

The agent writes commands to `hat-agent-command.txt` (next to the EXE).
The tool reads and deletes it, then writes status to `hat-agent-status.txt`.

Supported commands (one per line):

```
START
STOP
PAUSE
RESUME
EXIT
STATUS
SETTEXT Hello from agent
SETTEXTFILE C:\path\to\text.txt
SETSPEED 120
SETERROR 2
SETBACKGROUND 1
SETTARGET Notepad
```

The agent polls `hat-agent-status.txt` to learn the current state (e.g.
`status=Typed 12 / 20 characters`, `started target=Notepad mode=background`,
`done typed=20/20`, `stopped at=4/52`).

### Typical agent flow

1. Launch: `tool.exe /target "Notepad" /textfile C:\input.txt /speed 100 /background 1 /start`
2. Poll: read `hat-agent-status.txt` until it contains `done`
3. Stop early if needed: write `STOP` to `hat-agent-command.txt`
4. Exit: write `EXIT` to `hat-agent-command.txt`

The tool types with human-like rhythm, typos, and timing, producing trusted
OS-level keyboard input (or posted window messages in background mode).

## Notes

- Keystrokes are OS-level trusted input. `event.isTrusted` will be `true` in
  browsers because Chrome receives them from Windows, not from page script.
- Unicode text is sent with `KEYEVENTF_UNICODE`; Enter and Tab use virtual
  keys. Typo simulation uses a QWERTY-neighbor map and real Backspace presses.
- With **Background mode** checked, text is posted directly to the selected
  control's window handle (`WM_CHAR` / `WM_KEYDOWN` / `WM_KEYUP`), so it can
  keep receiving typing while another window is foreground. The target is
  never activated. This is best-effort and may drop characters or be ignored
  by some apps; use foreground mode when accuracy matters.
- This is intended for legitimate automation, accessibility, and testing.
  Do not use it to cheat on exams or bypass proctoring.

Troubleshooting

- **Nothing appears in the target field.** Select the target window in the
  dropdown, click **Start**, then click directly inside the field during the
  countdown. Activating a window does not always put the caret in its edit box.
- **The dropdown is missing an app.** Open the app, then click **Refresh list**.
- **"SendInput failed" appears.** The target may be running elevated. Run this
  tool as administrator, or target a non-elevated app.
- **Typing goes to the wrong window.** Use the dropdown instead of
  **Active window at start**, and click the field during the countdown.
- **Background mode types nothing or drops characters.** Posted input works
  with many classic Win32 edit controls but is ignored by Chrome/Electron/UWP
  apps and some custom controls. Uncheck Background mode (foreground typing
  is fully reliable), and make sure the target and this tool run at the same
  elevation level (both as administrator, or neither).
