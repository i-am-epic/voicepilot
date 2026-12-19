# VoicePilot

Control your Mac by voice. Hold **Right Option**, say what you want, let go.

Everything runs on your Mac: Apple's on-device speech recognition hears you, the macOS accessibility tree tells it what's on screen (no screenshots, no video), and Apple Intelligence's on-device model handles requests the built-in commands don't cover. Nothing is sent to the internet.

## Install

Needs a Mac with Apple silicon and macOS 26 or later. Apple Intelligence is optional: without it, the built-in commands still work.

1. Download `VoicePilot-<version>.dmg`, open it, and drag **VoicePilot** onto **Applications**.
2. Open VoicePilot from Applications. VoicePilot isn't notarized by Apple yet, so macOS may refuse the first time: open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.
3. The setup window walks you through the microphone, the speech model download and Accessibility, then has you try a command. Tick **Open VoicePilot when I log in** if you want it always ready.

VoicePilot lives in the menu bar (the waveform icon). Open it again from Applications, or choose **Setup & things to say…** from its menu, to bring the setup window back.

## Build it yourself

You don't need Xcode; the Command Line Tools are enough.

```bash
./scripts/build-app.sh     # VoicePilot.app
./scripts/make-dmg.sh      # dist/VoicePilot-<version>.dmg
```

The version lives in `VERSION`. The icon is drawn by `scripts/make-icon.swift`.

**Keep the permission across rebuilds.** If your login keychain has a code-signing certificate named "VoicePilot Local", `build-app.sh` signs with it, and macOS keeps VoicePilot's Accessibility permission after every rebuild. Without it, builds are signed ad hoc and each rebuild needs the permission again. To clear a stale entry: `tccutil reset Accessibility local.voicepilot.app`.

**See what it did.** Every request is logged to `~/Library/Logs/VoicePilot.log`: what it heard, which commands ran, and how long each took. `.build/release/VoicePilot log` shows the last 40 lines.

**Test without speaking.** Start it with `open VoicePilot.app --args --dev`, then `.build/release/VoicePilot send "open the calculator, type 13 plus 14"` runs a request as if you'd said it. This is off unless the app is started with `--dev`.

## Use it

Hold **Right Option**, talk, release. **Esc** stops whatever it's doing.

| Say | What happens | Model? |
| --- | --- | --- |
| "open Safari", "quit Notes", "switch to Finder" | Opens, quits or switches apps | No |
| "go to apple.com", "open youtube" | Opens a website | No |
| "scroll down", "scroll up a lot", "more" | Scrolls the front window (without moving your pointer) | No |
| "click Reply", "press the Add to cart button" | Finds the control by name and presses it | No |
| "type Hello Sam, see you at 5pm!" | Types where your cursor is | No |
| "type invoices into search" | Focuses that field and types | No |
| "search for pink instax mini 13" | Uses the app's search box (or the address bar) and presses Return | No |
| "new tab", "go back", "copy", "save", "zoom in", "press command shift t" | Keyboard shortcuts | No |
| "show numbers", then "click 7" | Puts numbers on every control so you can pick one | No |
| "open the calculator, type 13 plus 14" | Opens Calculator and types `13+14` with real key presses | No |
| "calculate 13 times 7" | Types `13*7=` into Calculator | No |
| "what's 15 percent of 80?" | Works it out and says "12" | No |
| "reduce the volume", "louder", "a bit quieter", "set volume to 30%", "mute" | Changes the Mac's output volume (Core Audio) | No |
| "run my morning shortcut" | Runs a Shortcut from the Shortcuts app | No |
| "open Safari and then go to apple.com" | Runs several built-in commands in order | No |
| "turn on dark mode", "reply to Sam saying thanks" | Apple's model plans the steps from what's on screen | Yes |
| "how much over budget are we?", "what does it cost?" | Answers from the text on screen, and says it out loud | Yes |

Before it sends, deletes, buys, pays, submits or posts anything, it stops and asks. Say "yes" (hold Right Option) or click **Allow**. Anything else, or 20 seconds of silence, cancels.

## Test it from Terminal

```bash
.build/release/VoicePilot check                      # what's switched on
.build/release/VoicePilot parse "click the reply button"   # how the grammar reads it
.build/release/VoicePilot plan "turn on dark mode" --fixture fixtures/settings.json   # ask the model, do nothing
.build/release/VoicePilot dump --app Mail            # list what's on screen (needs Accessibility for Terminal)
.build/release/VoicePilot do "scroll down" --app Safari --dry   # show what it would do
.build/release/VoicePilot hear recording.aiff        # transcribe a file on-device
```

`fixtures/` holds pretend Mail, System Settings and shop windows, so you can try the model without giving anything permission.

## How it works

```
hold Right ⌥ ──► microphone on ───────────────┐   at the same moment:
                                              │   • read the front window's accessibility tree
                                              │   • start loading Apple's model
release ──► on-device SpeechAnalyzer final text
              │   (on-screen button names are given to it as hints)
              ▼
   built-in grammar matches?  ── yes ──► do it (AXPress, keys, scroll). No model.
              │ no
              ▼
   a question? ── yes ──► model answers from screen text → spoken reply
              │ no
              ▼
   model picks steps, choosing only from the real names on screen
              ▼
   check risky steps → ask you → do them → read the screen again (up to 3 rounds)
```

| File | What it does |
| --- | --- |
| `AX.swift` | Reads the front window with the Accessibility API, presses controls without moving the mouse |
| `Speech.swift` | Push-to-talk recognition with Apple's SpeechAnalyzer |
| `Commands.swift` | The built-in grammar: shortcut phrases plus patterns like "click …", "type … into …" |
| `Matcher.swift` | Finds controls by spoken name and forgives small mishearings |
| `Brain.swift` | Apple's on-device model with constrained output |
| `Agent.swift` | Runs requests, asks before risky steps, falls back to a real click if needed |
| `UI.swift` | Menu bar, the floating bar, number labels, highlight box, hotkey |

## What I changed compared with Opensky and Skydive

| | Skydive | Opensky | VoicePilot |
| --- | --- | --- | --- |
| Sees the screen by | Live video to OpenAI | Screenshots to your AI, with an accessibility check first | Accessibility tree only, never pixels |
| Speech | Audio streamed to OpenAI | Whisper on your computer, waits for a pause | Apple SpeechAnalyzer; push-to-talk, so no pause to wait for |
| AI | GPT-6.1 Terra in the cloud | Your choice, often cloud | Apple's on-device model, free and private |
| Built with | ChatGPT app | Electron + Node + helpers | One native Swift app |

Measured on an M1 Pro, 16 GB, macOS 27:

| Step | Time |
| --- | --- |
| Built-in command (open or quit an app) | 57–279 ms, no model |
| Speech-to-text for a whole spoken command (file test) | about 250 ms |
| Model plan, warm (name-constrained) | 1.8–2.6 s |
| Model plan, first one after launch | about 12 s |
| Answer a question, warm | 0.8–1.2 s |

**What made the model usable.** Apple's on-device model holds only 4,096 tokens and is small. My first approach, where the model picked element *numbers*, took 3.4–7 s and chose wrong targets. Three changes fixed it:

1. It picks from the real control names, and decoding is constrained so it can't name anything that isn't on screen. Plans became correct and took about 1.8 s.
2. Only the ~50 most relevant controls are sent, which keeps it inside the 4,096-token window.
3. Free-text answers sometimes came back as made-up tool calls, so answers are also structured (`{answer}`).

## Limits

- It can only act on what an app exposes to accessibility. Games, canvases, maps and pictures of text are invisible to it. A screenshot fallback would cover those, but at the cost of privacy and speed.
- Apple's model is small: good for one or two steps on the screen you're on, weak at long tasks across many apps.
- English only for now (set in `Speech.swift`).
- Some Electron apps and Chrome build their accessibility tree only after VoicePilot asks, so the first command in them can miss.
- Typing uses US keyboard key codes for plain characters; other layouts may type some symbols wrongly.
- Tried live on an M1 Pro: Safari tabs, typing, scrolling and clicking links, Calculator, an AI plan ("take me to the page about Mac computers") and screen questions. Holding Right Option to talk hasn't been checked end to end beyond the log.
