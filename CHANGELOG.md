# Changelog

Versions are tags on this repository. Only released versions are listed here, newest first. The installed app is what each entry describes; build-internal work and documentation-only commits are left out unless they change what the app or its installer does.

## [0.1.1]

- The app now steps aside when Pi has nothing going on. After 5 minutes with no session working or waiting for you, it quits, and the Pi extension starts it again on the next run or prompt. If you'd rather keep the bot up whenever Pi is open, turn off **Hide When Idle** in the ⋯ menu.
- Closing an extension dialog after a turn had finished played the done sound and made the bot cheer, as if a second turn had ended. It stays quiet now.
- The bot keeps its spot in the menu bar when the app restarts. macOS used to treat every restart as a new item and put it at the far left, where a menu bar manager such as Dimble, Ice or Bartender could hide it.
- The app no longer checks its own code signature before it installs the Pi extension. Anything able to edit the app could just as well edit the installed extension, so the check protected nothing, and a broken signature silently stopped extension updates.

Upgrading: launch the new app once, then start a new Pi session so Pi loads the updated extension. The bot may show up at the far left of the menu bar one time, or in your menu bar manager's hidden section. Hold ⌘ and drag it where you want it; it stays there from then on.

## [0.1.0]

The bot release.

- The π in the menu bar is now a small animated bot. It is busy while Pi works, hops while Pi waits for you, cheers when a turn finishes, and breathes when idle. With Reduce Motion on, it holds one still pose per state.
- One panel with two views, **Now** and **Dashboard**, replaces the separate dashboard window. Settings, Report a Bug, About and Quit sit in a ⋯ menu. On macOS 26 the panel uses the system Liquid Glass look.
- On a MacBook Pro with a Touch Bar, the bot also sits in the Control Strip. Tap it for the current step and timer; tap that to jump to the session. It can be turned off in the ⋯ menu.
- Pressing Esc to stop a turn no longer plays the done sound or makes the bot cheer.
- A tool that runs other tools (for example a codemode script) keeps its own label instead of flipping to "Thinking…" partway through.
- A `/name` rename shows up right away, even while the session is idle and the panel is open.
- Clicking a session row uses its current terminal pane, so a retry after a moved tmux pane works without reopening the panel.
- Dashboard: subagent runs add their tokens and cost but no longer count as sessions. With many transcripts growing at once, none of them is left behind. The first open after updating rescans your history once.
- Corrupt numbers in a session file can no longer crash the app or keep a dead session on screen.
- The app no longer rewrites its log at startup, which could damage records.
- The bot's behaviour is modelled on [Grok Bot](https://grokbot.yin.wiki/) (MIT). The keyframes, timings and shape are our own.

Upgrading: launch the new app once, then start a new Pi session so Pi loads the updated extension.

## [0.0.3]

Security and privacy release.

- The state folder is private again. `~/.pi/statusbar` and `state.d` are created with mode 0700 by the app and the extension, and an existing folder is closed again on every write. Other accounts on a shared Mac can no longer read your session files, project and working-directory names, or the log. The fix applies to existing installs on the next app launch. (#10)
- Click-to-focus is safer. Terminals are raised by name from a fixed list (Terminal, iTerm, Warp, Visual Studio Code, Ghostty, Alacritty, WezTerm, Hyper); any other `term_program` value in a session file now leaves the row without a focus target instead of reaching `open -a`. (#8)
- The bundled extension is installed only while the app bundle still matches its code signature. A signature that fails to validate is treated as tampering: the app refuses to copy anything into Pi and logs `extension-install-refused`. An edited copy in `~/.pi/agent/extensions` is backed up to `.bak` before replacement, as before. (#8)
- CI verifies the app seal (`codesign --verify --deep --strict`) after every build, because the install guard fails closed. (#9)
- The focus refresh marker is written atomically, so the extension can no longer read a half-written one. (#10)
- Log rotation is one step in both writers, so two simultaneous rotations no longer delete the moved log generation. (#11)
- If the state folder disappears while the app runs, the dashboard cache save recreates it at 0700 instead of the umask default. (post-audit fix)
- CI runs with `permissions: contents: read`; the release job keeps its own write scope.

## [0.0.2]

- Fixed session row clicks: the click routes through the row, so rows activate reliably.
- First stable release (no longer a prerelease).

## [0.0.1]

- Initial release: menu bar item with live Pi session state, panel, click-to-focus, dashboard, Homebrew cask and DMG install.

[0.1.0]: https://github.com/sabuz796/pi-status-menubar/releases/tag/v0.1.0
[0.0.3]: https://github.com/sabuz796/pi-status-menubar/releases/tag/v0.0.3
[0.0.2]: https://github.com/sabuz796/pi-status-menubar/releases/tag/v0.0.2
[0.0.1]: https://github.com/sabuz796/pi-status-menubar/releases/tag/v0.0.1
