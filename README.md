# Pi Status Bar

A small app for the macOS menu bar (the strip along the top of your screen) that shows what the
Pi coding agent is doing right now.

You start a long task in Pi, switch to your editor, and get on with your day. The menu bar keeps a
tiny bot on screen so you can see at a glance whether Pi is working, waiting for your approval, or
finished. No window to open. No dock icon. Nothing to keep in the foreground.

```
 ●        ← the menu bar bot: busy while working, hops when it needs you
```

![Pi Status Bar: the bot working in the menu bar, hopping when Pi needs you, and the panel with its Now and Dashboard views](images/demo.gif)

[Watch it with sound (MP4, 20 s)](images/demo.mp4)

## What you get

| Where | What it shows |
|---|---|
| The menu bar | A small bot (a ball with two eyes) that is busy while Pi thinks or runs a tool, hops while Pi waits for your approval, and cheers when a turn ends, plus the current step and a timer (`Editing  1m 1s`) |
| The panel, **Now** (click the bot) | Your live sessions, the ones waiting for you first, and today's tokens and cost |
| The panel, **Dashboard** | Tokens for a time range, cost, sessions, active days, tokens per day, and a ranking of models, projects, languages or tools |
| The Touch Bar (MacBook Pro with a Touch Bar) | The same bot in the Control Strip. Tap it to open a bar with the current session's status; tap that to jump to the session |
| The **⋯** menu in the panel | The timer, text, Touch Bar and sound settings, Report a Bug, About and Quit |

## Install

You need macOS 13 or newer and the Pi coding agent installed.

**🍺 Recommended: Homebrew**

```bash
brew install --cask sabuz796/tap/pi-status-bar
```

Upgrading later is the same command; run it again and Homebrew updates the app in place:

```bash
brew upgrade --cask sabuz796/tap/pi-status-bar
```

Homebrew installs and updates the app for you. Use this way when you can.

**🍎 Or download the disk image (DMG)**

[![Download for Mac](https://img.shields.io/badge/Download_for-Mac-3A3A3C?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/sabuz796/pi-status-menubar/releases/latest) [![Release](https://img.shields.io/github/v/release/sabuz796/pi-status-menubar?style=for-the-badge&color=FF9500)](https://github.com/sabuz796/pi-status-menubar/releases/latest)

Every release ships a `.dmg`, named `PiStatusBar-<version>.dmg`. The buttons above take you to the
[latest release](https://github.com/sabuz796/pi-status-menubar/releases/latest) page.

1. Open the `.dmg` file. macOS mounts it as a drive.
2. Drag **Pi Status Bar** into your **Applications** folder.
3. Eject the drive.

The app is signed ad-hoc, not notarized, so macOS may block the first launch either way.
Right-click the app and choose **Open**, or run
`xattr -dr com.apple.quarantine "/Applications/Pi Status Bar.app"` once.

**🔧 Or build it yourself**

**1. Build the app**

```bash
cd pi-status-menubar
./build.sh
```

That produces `build/Pi Status Bar.app`. Add `--dmg` if you would rather have a disk image.

**2. Put it in your Applications folder**

```bash
cp -R "build/Pi Status Bar.app" /Applications/
```

**3. Start it once**

```bash
open "/Applications/Pi Status Bar.app"
```

The first launch copies the Pi extension into `~/.pi/agent/extensions/pi-statusbar.ts`. From then on
Pi loads it automatically, and the bot appears whenever a Pi session is running.

Nothing is uploaded and nothing is downloaded. The app only reads and writes small files in your own
home folder.

## Uninstall

Installed with Homebrew? One command removes the app, the Pi extension and the saved state:

```bash
brew uninstall --cask --zap sabuz796/tap/pi-status-bar
```

If you installed from the DMG or built it yourself, delete these three. Do the app first: it reinstalls the Pi extension on every launch, so the extension only stays gone once the app is gone.

```bash
rm -rf "/Applications/Pi Status Bar.app"          # the app
rm ~/.pi/agent/extensions/pi-statusbar.ts          # the Pi extension
rm -rf ~/.pi/statusbar                             # saved state
```

## Using it

**The menu bar item.** A small bot: a ball with two eyes cut out of it. It is drawn in the menu bar's
own text colour, so it is black on a light bar and white on a dark one.

- **Working** (Pi is thinking or running a tool): the head is busy. It rocks, looks around, and now
  and then spins or flips. The text next to it says what is happening (`Editing`, `Running command`,
  …) with a timer of how long the turn has been going. While Pi thinks, it shows a thinking word
  instead (see [Thinking words](#-thinking-words)).
- **Waiting** (Pi needs your approval): it looks up at you and hops, with a red **!** badge on
  its top-right corner until you answer.
- **Done** (a turn just finished): a few happy hops with smiling eyes and a green **✓** badge for
  about 4 seconds. A turn you stop with Esc goes straight back to idle, with no hops, badge or sound.
- **Idle**: it breathes, glances around and blinks.

With Reduce Motion on, it holds one still pose per state and only blinks.

**The panel.** Click the bot to open it. It has two views, **Now** and **Dashboard**. Now lists your live
sessions, each with its own small copy of the menu bar bot (badge included) showing that session's state, its
current step and how long the turn has run. Sessions waiting for you sort to the top. The last line
shows today's tokens and cost.

The **⋯** button opens a menu with the settings and app actions:

- **Menu Bar: Show Activity Text** and **Show Timer**: turn the label and the timer next to the bot
  on or off. **Hide When Idle** (on by default) takes the bot out of the menu bar after 5 minutes
  with nothing happening; turn it off to keep the bot there while any Pi session is open.
- **Touch Bar** (only on a Mac with a Touch Bar): **Show in Touch Bar** puts the bot in the Control
  Strip or takes it away (on by default). **Show Activity Text** and **Show Timer** choose what the
  open bar shows next to the bot, separately from the menu bar.
- **Sound When Waiting** and **Sound When Done**: two optional notification sounds. Turning one on
  plays it once, so you hear what you chose.
- **Report a Bug…** and **About Pi Status Bar**.
- **Quit Pi Status Bar**: closes the app. The extension will not bring it back until a new Pi session
  starts.

The panel never takes the keyboard, so the app you are typing in keeps the focus. Click anywhere
outside to dismiss it. Once you have clicked inside it, ⌘D opens the Dashboard, Esc closes it and ⌘Q quits.

**Clicking a session** brings its terminal to the front, so you can go answer whatever Pi is asking. This works for known terminals: Terminal, iTerm, Warp, Visual Studio Code, Ghostty, Alacritty, WezTerm and Hyper. A session in another terminal shows no click target and you raise that window yourself, so a name from a session file can never launch an arbitrary app.

**The Touch Bar.** On a MacBook Pro with a Touch Bar, the bot also sits in the Control Strip at the
right end of the bar, moving exactly like the one in the menu bar. Tap it to open a full-width bar
with the current step and timer (each can be turned off in the ⋯ menu); tap that to jump to the session's terminal, or use
the close box to fold it back. macOS normally shows the Touch Bar only for the app in front, so
this uses private Touch Bar calls, the same ones other Touch Bar tools use. If a macOS update
removes them, the Touch Bar bot goes away and the rest of the app keeps working.

The **Dashboard** reads your Pi session history and shows totals for Today, 7 days, 30 days or all time:
tokens used, cost, sessions, active days, tokens per day, and a ranking by model, project, language
or tool. Subagent runs add their tokens and cost but do not count as sessions of their own. It reads
the history in the background and caches the result, so opening it is fast.

## 🌀 Thinking words

While Pi thinks, the bot's label does not just say `Thinking…`. It shows one of **185 words**, the
spinner verbs from Claude Code, such as `Percolating…`, `Moonwalking…` or `Combobulating…`,
next to the timer.

- **One word per run.** A run keeps its word from start to finish, and the next run gets a new one.
- **The same word everywhere.** The menu bar, the panel, the tooltip and the Touch Bar always agree.
- **Only thinking changes.** Tool steps keep their real labels (`Editing`, `Running command`, …),
  and a waiting session still says `Awaiting input`.

**Change the list.** Edit `Sources/PiStatusBarKit/SpinnerWords.swift`: one word per line, the `…` is
added for you, and a line starting with `#` is skipped. Rebuild the app (`./build.sh`) to use the new
list. If the number of words changes, update the count in `testSpinnerWordListIsTheEditedFile`.

## How it works

Two small programs, talking through files. No server, no network, no ports.

```
  Pi (running your agent)
        │  writes one small JSON file per session
        ▼
  ~/.pi/statusbar/state.d/<sessionId>.json
        │  read every 0.4 seconds
        ▼
  Pi Status Bar.app  →  the menu bar item, the panel (Now and Dashboard)
```

1. **The Pi extension** (`extensions/pi-statusbar.ts`) listens for Pi's events (a session starting, a
   tool running, a prompt waiting for you, a turn finishing) and writes one JSON file per session.
2. **The app** (`Sources/`) reads that folder, works out which session matters most (waiting for you
   beats working beats idle) and draws the icon.

Because the state lives in files, a crash leaves the data intact, several sessions can be watched at
once, and there is nothing to install on a server or keep in sync. The state folder is private to
your user account (0700), so other accounts on the machine cannot read your session files or the
log.

The app also looks after itself: it quits when no Pi process is left. With **Hide When Idle** on, it
also quits after 5 minutes in which no session is working or waiting for you (counted from when the
app started, so opening it by hand gives you the full 5 minutes). The Pi extension brings it back
the moment Pi starts a run or asks you something. It will not start a second copy of itself, and it cleans up session files belonging to processes that are gone.

## If something looks wrong

| Symptom | What to check |
|---|---|
| No bot in the menu bar | Is Pi running? The icon only appears while a session is live, and with **Hide When Idle** on it steps aside after 5 minutes with nothing happening. It comes back on the next run or prompt; if not, the app quit on purpose after the last session ended. If you use a menu bar manager (Dimble, Ice, Bartender), check its hidden section, then hold ⌘ and drag the bot where you want it. |
| The bot does not react | The extension may not be installed. Check that `~/.pi/agent/extensions/pi-statusbar.ts` exists, then start a new Pi session. |
| The icon is missing after an app update | The app copies the extension again on every version change. Launch the app once and start a new Pi session. |
| No sound | Check the two sound settings in the panel's ⋯ menu. A session seen for the very first time never makes a sound, so opening the app does not replay what is happening now. |
| The app will not quit | An open panel keeps the app alive. Close it and it exits a few seconds later. |
| The Dashboard shows zero | The Dashboard reads Pi's session history from `~/.pi/agent/sessions`. It needs at least one finished session to show anything. |

The app keeps a log of its own decisions in the macOS system log, if you ever need to look:

```bash
log show --last 5m --predicate 'process == "PiStatusBar"' | tail -20
```

## Working on the code

You need a Mac with Xcode command line tools (`xcode-select --install`) and Node.js for the
TypeScript parts.

**Build and install in one go**

```bash
PISTATUS_VERSION=0.0.1 ./build.sh
pkill -f PiStatusBar
rm -rf "/Applications/Pi Status Bar.app"
cp -R "build/Pi Status Bar.app" /Applications/
open "/Applications/Pi Status Bar.app"
```

**Run the checks**

```bash
./scripts/check.sh          # build, tests, typecheck, schema/docs checks
./scripts/check.sh --docs   # schema and README checks only
```

Enable the optional pre-commit whitespace/shell check once per clone:
`git config core.hooksPath .githooks`.

The dashboard tests scan `tests/fixtures/sessions`, so a parser change cannot
land untested.

**Where things live**

| Path | What it is |
|---|---|
| `Package.swift` | One package: the library, the executable and the tests |
| `Sources/PiStatusBar/main.swift` | Entry point. Starts the app from the library |
| `Sources/PiStatusBarKit/App.swift` | App startup |
| `Sources/PiStatusBarKit/AppPaths.swift` | The state directory layout the app and the extension share |
| `Sources/PiStatusBarKit/StatusController.swift` | Status item, session polling, which state the bot plays |
| `Sources/PiStatusBarKit/StatusController+Panel.swift` | Opening and closing the panel, session order, the settings |
| `Sources/PiStatusBarKit/SessionRules.swift` | The rules for what counts as alive, stale or finished |
| `Sources/PiStatusBarKit/SessionReading.swift` | What one session means: effective state, glyphs, labels, cues, lead selection |
| `Sources/PiStatusBarKit/SpinnerWords.swift` | The words shown while Pi thinks, one per line; edit the list to change them |
| `Sources/PiStatusBarKit/Bot/` | The menu bar bot: its motion (`BotEngine`), its shape (`BotShape`) and the view (`BotView`) |
| `Sources/PiStatusBarKit/TouchBar.swift` | The Touch Bar bot: the private Control Strip calls, the hardware check, the bar it opens |
| `Sources/PiStatusBarKit/MenuPanel.swift` | The panel: the Now/Dashboard switch, session rows, the ⋯ menu |
| `Sources/PiStatusBarKit/Sounds.swift` | The two notification sounds and when they fire |
| `Sources/PiStatusBarKit/Log.swift` | The JSONL log the app and the extension share |
| `Sources/PiStatusBarKit/Dashboard/` | The Dashboard: scanning, storing and drawing the numbers (`StatsView.swift`) |
| `extensions/pi-statusbar.ts` | The Pi extension that writes the session files |
| `tools/AppIcon/main.swift` | Renders `images/app-icon.svg` into an `.iconset`; `build.sh` makes the `.icns` |
| `tests/` | The package tests, their session fixtures and the extension state machine |
| `scripts/check.sh` | The checks CI runs: build, tests, typecheck, schema/docs checks |
| `.githooks/pre-commit` | Staged whitespace and shell syntax check |
| `CODING_STANDARDS.md` | Review rules for this repo |
| `build.sh` | Builds the app, both chip kinds, plus the icon and an optional DMG |
| `.github/workflows/` | CI on every push, and the release job that runs on a tag |
| `LICENSE` | MIT |

**Releasing.** The version in the app comes from the newest git tag, so a release is a tag:

```bash
git tag v0.1.0 && git push origin v0.1.0
```

The Release workflow then runs the tests, builds the app, writes a `.dmg` and its SHA-256, verifies
the app signature, and publishes them as a GitHub release. `PISTATUS_VERSION=0.1.0 ./build.sh`
overrides the version by hand for a local build. CI runs `./scripts/check.sh` on every push to
`main`, then builds the app and verifies its signature.

**House rules.** `AGENTS.md` is the project map; `CODING_STANDARDS.md` is what
reviews enforce.

## Contributing

Issues and pull requests are welcome. CI runs `./scripts/check.sh`; run it before opening a PR.

## Credits

The bot's behaviour is modelled on [Grok Bot](https://grokbot.yin.wiki/) (MIT). The keyframes,
timings and shape are our own.

The Touch Bar bot uses the approach of
[touchbar-claude](https://github.com/nokzon/touchbar-claude) by
[@nokzon](https://github.com/nokzon): a Control Strip item that opens a system-wide bar.

The Dashboard started from the Pi Stats dashboard of
[pi-infobar](https://github.com/phun333/pi-infobar) by
[@phun333](https://github.com/phun333). Credit for the original layout and look goes there.

## License

MIT. See [LICENSE](LICENSE).
