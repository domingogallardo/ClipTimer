# ClipTimer ⏱️

A clipboard-driven time tracking app for macOS that helps you monitor time spent on different tasks. Simply paste your task list and start tracking!

[![macOS](https://img.shields.io/badge/macOS-14.1+-blue.svg)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.0+-orange.svg)](https://swift.org/)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-4.0+-green.svg)](https://developer.apple.com/swiftui/)
[![License](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

## ✨ Features

### 🎯 Core Functionality
- **Clipboard Integration**: Paste task lists directly from your clipboard - no manual typing needed
- **Time Tracking**: Accurate time measurement with live updates
- **Auto-Pause**: Automatically pauses active tasks when you quit the app
- **Data Persistence**: Your tasks and elapsed times are automatically saved
- **Task Editor Window**: Write or edit multiple tasks in a dedicated window (⌘E), including arithmetic expressions such as `Newsletter: 4:29:32 - 2:09:00`

### 🔄 Smart Workflow
- **Clipboard-First Design**: Paste task lists from any source (notes, emails, documents)
- **One-Click Operation**: Start/pause tasks with a single click
- **Visual Feedback**: Clear indicators for active tasks with blinking colons
- **Export to Clipboard**: Copy task summaries with total time back to clipboard

### 💾 Reliability
- **Automatic Saving**: All changes are saved instantly to prevent data loss
- **App Lifecycle Management**: Proper handling of app termination
- **State Preservation**: Resume exactly where you left off

## 🚀 Getting Started

### Requirements
- macOS 14.1 or later
- Xcode 15.0+ (for development)

### Build from Source
1. Clone the repository:
   ```bash
   git clone https://github.com/domingogallardo/ClipTimer.git
   cd ClipTimer
   ```

2. Open the project in Xcode:
   ```bash
   open ClipTimer.xcodeproj
   ```

3. Build and run the project (⌘+R)

## 🎮 Usage

### Basic Operations
1. **Add Tasks**: Paste task lists from your clipboard (supports time formats like "Task: 1:30:45")
2. **Start Tracking**: Click the play button next to any task
3. **Pause/Resume**: Click the pause button or start another task
4. **Export Summary**: Copy all tasks with elapsed times back to clipboard

### Supported Clipboard Formats
ClipTimer automatically parses various time formats when pasting tasks or editing them in the Task Editor:
- `Task name: 1:30:45` (H:MM:SS)
- `Task name: 90:30` (MM:SS)
- `Task name` (starts at 0:00:00)
- `Task name: 4:29:32 - 2:09:00 + 45` (add or subtract multiple time fragments)
- Multi-line task lists (one task per line)

### Keyboard Shortcuts
- `⌘+V`: Paste tasks from clipboard
- `⌘+C`: Copy task summary back to clipboard
- `⌘+?`: Show help overlay
- `⌘E`: Open Task Editor window
- `⇧⌘⏎`: Add tasks from editor
- `⌘⏎`: Replace tasks from editor

## Beacon presence

Open **ClipTimer → Settings → Beacon** (`⌘,`) and enter your iBeacon's UUID, major and minor, then click **Apply**. Allow Bluetooth access if macOS asks. ClipTimer starts scanning after you configure a beacon and shows its presence next to the task list.

ClipTimer saves the identifier and detection settings in its local macOS preferences. On a new installation, scanning is off until you enter an identifier. **Remove beacon** clears the identifier and stops scanning. Your signal settings are kept for the next beacon.

### Signal and detection settings

| Setting | Default | Reasonable starting range | Effect |
| --- | ---: | --- | --- |
| RSSI threshold (dBm) | −78 | −85 to −70 | Advertisements at or above this threshold establish presence and refresh the last valid signal time. Weaker measurements still feed the moving average. A more negative threshold accepts a weaker signal. |
| Weak signal delay (s) | 30 | 20–45 s | How long the moving average must stay below the threshold before ClipTimer marks the beacon as away. |
| Weak signal before timeout (s) | 20 | 10–25 s | How long the average must stay below the threshold before the signal timeout can mark the beacon as away. Start with a value at or below the weak signal delay. |
| Signal timeout (s) | 90 | 60–120 s | Time since the last valid advertisement. The timeout marks the beacon as away only if the weak-signal condition above is also met. If ads stop while the last average is still strong, ClipTimer keeps the present state. |
| RSSI smoothing (EMA α) | 0.30 | 0.20–0.40 | Weight of the newest measurement in the exponential moving average. Lower values smooth fluctuations. Higher values respond sooner. At 1, the average is the latest reading. |

Use the defaults for a first test. Check the signal with the beacon in its usual place and again from where you want ClipTimer to mark it as away. If ClipTimer pauses while you are still nearby, try lowering the threshold by 3–5 dB or increasing the weak signal delay. If it keeps marking you as present while farther away, try raising the threshold by 3–5 dB. Change one value at a time and test again.

The settings accept an integer RSSI from −120 to −1, positive times, and an alpha greater than 0 and at most 1. **Apply** saves and restarts detection. To return to the values in the table, click **Restore defaults**, then **Apply**.

## Local automation

ClipTimer can accept automation requests while the app is running, including when its main window is closed. Automation is off by default.

### Enable the API and get a token

1. Open **ClipTimer → Settings → Automation** (**Ajustes → Automatización** in Spanish).
2. Turn on **Enable local HTTP API** and wait for **Listening**. The default URL is `http://127.0.0.1:8095`. To use another port, enter it and click **Apply**. If the port is occupied, choose a different port or free it and click **Retry**.
3. Click **Copy token** (**Copiar token**). ClipTimer generates a random Bearer token the first time the API starts or you click **Copy token**, whichever comes first. The app saves the token in macOS Keychain and reuses it on subsequent launches.

Use **Regenerate token** (**Regenerar token**) when you need to replace it. The previous token stops working immediately. Click **Copy token** again and update the CLI credentials and any other clients.

### Install the CLI

From the repository root, install the Python 3 command in your personal bin directory. The CLI uses the Python standard library.

```sh
mkdir -p "$HOME/.local/bin"
install -m 755 cli/cliptimer "$HOME/.local/bin/cliptimer"
export PATH="$HOME/.local/bin:$PATH"
```

Add the `export PATH` line to your shell configuration if you want to use the short command name in future terminals. You can also run `~/.local/bin/cliptimer` directly.

### Configure the CLI credentials

The CLI can read a private token file so it works from new terminal sessions and Codex. After clicking **Copy token**, run this block in zsh and paste the token at the hidden prompt. It saves the token to `~/.config/cliptimer/token` with permissions `600`.

```zsh
(
    umask 077
    automation_dir="$HOME/.config/cliptimer"
    mkdir -p "$automation_dir" || exit 1
    read -rs 'automation_token?Paste the token and press Return: ' || exit 1
    printf '\n'
    test -n "$automation_token" || exit 1
    token_file=$(mktemp "$automation_dir/token.XXXXXXXX") || exit 1
    printf '%s\n' "$automation_token" > "$token_file" &&
        mv -f "$token_file" "$automation_dir/token" || exit 1
)
```

Verify the connection with `~/.local/bin/cliptimer status --json`. If the CLI reports `Set CLIPTIMER_TOKEN or ~/.config/cliptimer/token`, copy the token in ClipTimer and repeat the setup above. After regenerating the token, repeat the setup with the new one. Keep tokens out of source control and chat.

If ClipTimer uses a custom port, set `CLIPTIMER_URL` to the URL shown in Settings or save that URL on one line in `~/.config/cliptimer/url` with permissions `600`.

For a single zsh session, you can enter the token at a hidden prompt and export it instead.

```zsh
read -rs 'CLIPTIMER_TOKEN?Paste the token and press Return: '
printf '\n'
export CLIPTIMER_TOKEN
```

`CLIPTIMER_TOKEN` and `CLIPTIMER_URL` take precedence over the files. If you switched back to the token file, run `unset CLIPTIMER_TOKEN` in any shell that still has the old value.

### CLI commands

```sh
cliptimer status
cliptimer list --json
cliptimer add "Development"
cliptimer delete "Task to remove"
cliptimer clear
cliptimer start "Development"
cliptimer start --create "Docflow"
cliptimer pause
cliptimer resume
cliptimer status --json
cliptimer --help
```

`start` and `delete` accept a UUID or exact name. For ambiguous names, copy the UUID from `list`. Deleting the active task stops its timer. `clear` removes every task and stops the timer. `start --create` finds or creates by name in a single request. `add` always inserts a separate task. All commands support `--json`. Exit codes are `0` for success, `1` for a rejected operation, `2` for usage or configuration errors, and `3` for a connection or server failure. Errors go to stderr.

### HTTP API reference

Send `Authorization: Bearer <token>` with every request. Send JSON bodies with `Content-Type: application/json`.

| Method and path | Success | Response |
| --- | --- | --- |
| `GET /api/v1/status` | `200` | Timer status |
| `GET /api/v1/tasks` | `200` | Array of tasks in display order |
| `POST /api/v1/tasks` | `201` | Created task, with optional immediate start |
| `DELETE /api/v1/tasks` | `200` | Number of removed tasks as `deletedCount` |
| `DELETE /api/v1/tasks/{id}` | `200` | Deleted task's `id` and `name` |
| `POST /api/v1/tasks/{id}/start` | `200` | Active task |
| `POST /api/v1/timer/pause` | `200` | Timer status after pausing |
| `POST /api/v1/timer/resume` | `200` | Timer status after resuming |

A task has `id` (UUID), `name`, `elapsedSeconds` and `isActive`. Timer status has `isRunning`, `activeTask` (a task or `null`), and `totalElapsedSeconds`. Times include the current session as of the request. Start, pause and resume can be repeated without resetting an active timer. Resume stays paused when there is no previous task to resume.

For creation, send `{"name":"Development","start":true}`. `start` is optional and defaults to false. Add `"reuseExisting":true` for atomic exact-name lookup and creation. With that option, an existing match returns `200`, a new task returns `201`, and an ambiguous name returns `409`.

Errors have the shape `{"error":{"code":"task_not_found","message":"Task not found."}}`. Common responses are `400` for invalid input, `401` for missing or invalid credentials, `404` for unknown routes or tasks, `405` for unsupported methods, `409` for ambiguity, `413` for oversized requests and `415` for unsupported media types. The local server accepts HTTP/1.1 with a single request per connection. JSON bodies are limited to 16 KiB.

### Install the Codex skill

Install the CLI and configure the persistent token above. From the repository root, copy the skill to your global Codex skills directory.

```sh
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills/cliptimer"
install -m 644 skills/cliptimer/SKILL.md "${CODEX_HOME:-$HOME/.codex}/skills/cliptimer/SKILL.md"
```

In a new Codex session on the Mac, ask “Empieza a registrar el tiempo de desarrollo de Docflow”, “Pausa el cronómetro” or “Dime cuánto tiempo llevo trabajando”. You can also invoke `$cliptimer` explicitly.

## 🏗️ Architecture

ClipTimer is built with modern Swift and SwiftUI, following best practices:

### Key Components
- **TaskStore**: Centralized state management with `@ObservableObject`
- **Task Model**: Codable data structure for persistence
- **AppDelegate**: Handles app lifecycle events
- **UserDefaults**: Local data persistence

### Design Patterns
- **Single Source of Truth**: Centralized `activeTaskID` management
- **Reactive UI**: SwiftUI with automatic updates
- **Separation of Concerns**: Clear separation between UI and business logic

## 🧪 Testing

ClipTimer includes a comprehensive test suite with 41+ tests covering:

- Task creation and management
- Time tracking accuracy
- Data persistence
- App lifecycle scenarios
- Edge cases and error handling

Run tests in Xcode with `⌘+U` or via command line:
```bash
xcodebuild test -scheme ClipTimer -destination 'platform=macOS'
```

Run the macOS and CLI tests with a separate bundle identifier so the suite uses test preferences.

```sh
xcodebuild test -scheme ClipTimer -project ClipTimer.xcodeproj \
  -destination 'platform=macOS' -derivedDataPath ./DerivedData \
  CODE_SIGNING_ALLOWED=NO PRODUCT_BUNDLE_IDENTIFIER=domingogallardo.ClipTimer.LocalVerification
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s cli/tests
```

## 🛠️ Development

Use `main` for development and local builds, including Beacon and Automation.

### Project Structure
```
ClipTimer/
├── ClipTimer/              # Main app source
│   ├── ClipTimerApp.swift  # App entry point
│   ├── TaskStore.swift     # State management
│   ├── Task.swift          # Data model
│   ├── ContentView.swift   # Main UI
│   └── ...
├── ClipTimerTests/         # Test suite
└── ClipTimer.xcodeproj/    # Xcode project
```

### Key Technologies
- **SwiftUI**: Modern declarative UI framework
- **Combine**: Reactive programming for state management
- **UserDefaults**: Local data persistence
- **XCTest**: Unit and integration testing


### Recent Updates
- ✅ Auto-pause on app termination (v1.1.0)
- ✅ Enhanced data persistence (v1.1.0)
- ✅ Improved reliability and performance (v1.1.0)
- ✅ Task Editor window (v1.2.0)
- ✅ Arithmetic expressions when updating task times (v1.3.0)

### Code Style
- Follow Swift API Design Guidelines
- Use SwiftUI best practices
- Include tests for new functionality
- Update documentation as needed

## 📄 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## 🙏 Acknowledgments

- Built with ❤️ using Swift and SwiftUI
- Icons and design inspired by macOS Human Interface Guidelines
- Thanks to the Swift community for excellent tooling and resources

## 📞 Support

- **Issues**: [GitHub Issues](https://github.com/domingogallardo/ClipTimer/issues)
- **Discussions**: [GitHub Discussions](https://github.com/domingogallardo/ClipTimer/discussions)
- **Email**: [Support](mailto:domingo.gallardo@gmail.com)

---

**Made with ❤️ for the macOS community** 
