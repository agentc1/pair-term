# PairTerm

**Pair-Terminaling**: A live terminal pane with an optional agent control pane for AI-assisted terminal interaction.

PairTerm provides a terminal multiplexer that allows humans and AI agents to share access to the same live terminal session. The agent can observe and drive the terminal through a local RPC protocol while the human retains immediate override capability.

## Features

- **Dual-pane layout**: Live application (Pane A) + optional agent control pane (Pane B)
- **PTY-based**: Runs unmodified CLI/TUI apps inside pseudo-terminals
- **Agent control API**: UNIX socket RPC with JSON-line protocol
- **Human override**: Immediate hotkey-based control preemption
- **Pure Ada**: Terminal emulation implemented in Ada 2022 (no C terminal libs)

## Requirements

### Fedora 43 (aarch64)

```bash
# Install GNAT and Alire
sudo dnf install gcc-gnat alire

# Verify versions
gnat --version    # Should be >= 13.2.0
alr --version
```

### Ubuntu 24.04+ / Debian

```bash
# Install GNAT and build tools
sudo apt update
sudo apt install gnat gprbuild libc-dev

# Install Alire (download from https://alire.ada.dev)
# For x86_64:
wget https://github.com/alire-project/alire/releases/download/v2.0.2/alr-2.0.2-bin-x86_64-linux.zip
unzip alr-2.0.2-bin-x86_64-linux.zip
sudo mv bin/alr /usr/local/bin/

# Verify versions
gnat --version    # Should be >= 13.2.0
alr --version
```

### Other Linux Distributions

Ensure you have:
- GCC/GNAT >= 13.2.0
- Alire package manager
- util-linux (for PTY support via libutil)

## Building

### With Alire (Recommended)

```bash
# Clone the repository
git clone <repo-url> pairterm
cd pairterm

# Build with Alire
alr build

# Or build in release mode
alr build --release

# Binaries are in bin/
ls bin/
# pairterm pairtermctl
```

### Without Alire (Standalone)

If you don't have Alire installed, you can build directly with gprbuild:

```bash
# Clone the repository
git clone <repo-url> pairterm
cd pairterm

# Build with gprbuild (standalone mode, no Malef)
gprbuild -P pairterm_standalone.gpr

# Or build in release mode
gprbuild -P pairterm_standalone.gpr -XBUILD_MODE=release

# Binaries are in bin/
ls bin/
# pairterm pairtermctl
```

## Usage

### Basic Usage

```bash
# Run bash in pairterm
./bin/pairterm -- bash

# Run a specific program
./bin/pairterm -- python3

# Run vim
./bin/pairterm -- vim file.txt
```

### With Agent Control Pane

```bash
# Run with Claude Code as the agent
./bin/pairterm --agent "claude" -- bash

# Run with Codex CLI
./bin/pairterm --agent "codex" -- bash

# Run with any shell as agent (for testing)
./bin/pairterm --agent "bash" -- bash
```

### Hotkeys

| Hotkey | Action |
|--------|--------|
| `Ctrl+G` | Toggle control pane visibility |
| `Ctrl+Tab` | Switch focus between panes |
| `Ctrl+Shift+T` | Force human control (preempt agent) |
| `Ctrl+Shift+A` | Toggle agent control permission |
| `Ctrl+Shift+Q` | Quit |

## RPC Protocol

PairTerm exposes a UNIX domain socket for agent control. The socket path is:
- Printed to stderr on startup
- Set in `PAIRTERM_SOCK` environment variable for child processes

### Using pairtermctl

```bash
# Set socket path (or use --sock)
export PAIRTERM_SOCK=/tmp/pairterm.12345.abc123/rpc.sock

# Test connection
pairtermctl ping

# Get terminal state
pairtermctl state

# Get screen snapshot
pairtermctl snapshot

# Send text to app pane
pairtermctl send "echo hello"
pairtermctl send $'\n'  # Send Enter

# Resize terminal
pairtermctl resize 40 120

# Take control (as agent)
pairtermctl control take

# Wait for text to appear
pairtermctl wait-for "$ "
```

### JSON Protocol Reference

All requests and responses are newline-delimited JSON.

#### Requests

```json
{"cmd":"ping"}
{"cmd":"list_sessions"}
{"cmd":"get_state"}
{"cmd":"snapshot","pane":"app","format":"text"}
{"cmd":"send_text","pane":"app","text":"echo hello\n"}
{"cmd":"send_keys","pane":"app","keys":[{"key":"Enter"}]}
{"cmd":"resize","pane":"app","rows":40,"cols":120}
{"cmd":"control","action":"take","who":"agent"}
{"cmd":"control","action":"release","who":"agent"}
{"cmd":"control","action":"force_take","who":"human"}
{"cmd":"wait_quiet","pane":"app","quiet_ms":500,"timeout_ms":10000}
{"cmd":"wait_for_text","pane":"app","text":"$ ","timeout_ms":10000}
{"cmd":"diff","pane":"app","since":42,"format":"json"}
```

#### Responses

```json
{"ok":true}
{"ok":true,"version":"0.1.0-dev"}
{"ok":true,"rows":24,"cols":80,"cursor":{"r":1,"c":1,"visible":true},"mode":"line","focused_pane":"app","control_owner":"human","frame_id":123}
{"ok":true,"text":"terminal content here..."}
{"ok":true,"found":true}
{"ok":false,"error":"error message"}
```

## Architecture

### Module Layout

```
src/pairterm/
├── pairterm.ads           # Root package, types
├── pairterm-pty.ads/adb   # PTY spawn/resize/read/write
├── pairterm-terminal.ads/adb  # Terminal state machine
├── pairterm-control.ads/adb   # Token arbitration, focus
├── pairterm-rpc.ads/adb   # UNIX socket server
├── pairterm-ui.ads/adb    # Malef-based rendering
└── pairterm-main.adb      # Main entry point

src/pairtermctl/
└── pairtermctl-main.adb   # RPC client
```

### Terminal Emulation

**v0.5 (Line Mode)**:
- Scrollback buffer as line list
- Basic control characters: `\n`, `\r`, `\b`, `\t`
- Escape sequences stripped or displayed safely

**v1 (Screen Mode)** - Implemented:
- 2D cell grid with attributes (fg, bg, bold, underline, reverse)
- CSI sequences: cursor movement (A/B/C/D/H/f/G/d), erase (J/K), SGR (m)
- DEC private modes: ?25 (cursor visible), ?1049 (alternate screen)
- Scroll regions (DECSTBM)
- 256-color support

### Control Flow

1. Human types in focused pane → keystrokes forwarded to PTY
2. Agent calls `pairtermctl send "text"` → RPC server writes to app PTY
3. App writes output → PTY read loop → terminal state machine → UI render
4. Agent calls `pairtermctl snapshot` → terminal state returned as text

### Security

- Socket created in per-run directory: `/tmp/pairterm.<pid>.<nonce>/rpc.sock`
- Directory created with mode 0700 (user-only access)
- Socket path contains random nonce to prevent guessing

## Known Limitations

### Terminal Emulation
- Wide characters (CJK, emoji) may misalign (treated as width 1)
- True color (24-bit) not yet supported (256-color works)
- OSC sequences (window title) are parsed but ignored
- Some CSI sequences stubbed: ICH (@), DCH (P)

### Platform
- Linux only (uses POSIX PTY and UNIX sockets)
- Tested on aarch64; should work on x86_64

### UI
- Mouse not supported in v1
- No scrollback viewing in screen mode

## Testing

### Manual Tests (v0.5)

```bash
# Test basic shell
./bin/pairterm -- bash
# Type commands, verify echo works, try Ctrl+C, exit

# Test with agent pane
./bin/pairterm --agent "bash" -- bash
# Toggle panes with Ctrl+G, switch focus with Ctrl+Tab

# Test simple REPL
./bin/pairterm -- python3
# Run Python commands, verify readline works
```

### Manual Tests (v1)

```bash
# Test vim (screen mode)
./bin/pairterm -- vim
# Verify cursor movement, insert mode, :wq

# Test htop (alternate screen)
./bin/pairterm -- htop
# Verify display stability, quit with q

# Test nano
./bin/pairterm -- nano test.txt
# Type, save with Ctrl+O, exit with Ctrl+X
```

### Scripted Smoke Test

```bash
#!/bin/bash
set -e

# Start pairterm in background
./bin/pairterm -- bash &
PT_PID=$!
sleep 1

# Get socket path from environment (or find it)
SOCK=$(ls /tmp/pairterm.$PT_PID.*/rpc.sock 2>/dev/null | head -1)
export PAIRTERM_SOCK=$SOCK

# Test ping
./bin/pairtermctl ping | grep -q '"ok":true'

# Test state
./bin/pairtermctl state | grep -q '"mode"'

# Send command
./bin/pairtermctl send 'echo hello'
./bin/pairtermctl send $'\n'
sleep 0.5

# Check snapshot for output
./bin/pairtermctl snapshot | grep -q 'hello'

# Cleanup
kill $PT_PID 2>/dev/null || true
echo "All tests passed!"
```

## License

GPL-3.0-or-later

## Contributing

1. Fork the repository
2. Create a feature branch
3. Run `alr build` and test manually
4. Submit a pull request

## Roadmap

- [ ] M2: Enhanced screen mode (ICH, DCH, mouse)
- [ ] M3: Headless mode for scripted testing
- [ ] Custom terminfo entry for honest TERM reporting
- [ ] Scrollback viewer
- [ ] Session persistence/restore
