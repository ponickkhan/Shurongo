# Terminal rendering experiments

Run from the repository root on a Mac. These developer tools use generated output, open no shell or SSH connection and are excluded from Shurongo.app.

## Compare the two WebKit decoders

```sh
mkdir -p build/vt-lab
swiftc -O Tools/TerminalLab/WebKitBench.swift -o build/vt-lab/WebKitBench
build/vt-lab/WebKitBench
```

The harness loads a disposable copy of the current terminal resources in WebKit. Each pass sends 48 batches of 640 colored log lines through the same display function and waits for acknowledgements. It alternates the fallback and typed decoder in both orders, checks the retained rows, discards the first round and reports 12 samples per decoder. One-byte acknowledgement measures the software round trip only. Older WebKit versions can skip the comparison.

For a visible rendering check, run `build/vt-lab/WebKitBench --frames` and leave the window in front. With a 120 × 32 Slate terminal, it samples 120 animation callbacks per phase while idle, writing 30 lines per callback and scrolling up two lines per callback. It checks scrollback and the return to live output. Compare median, 95th percentile and maximum intervals against the idle phase on the same display and power settings. These intervals measure WebKit scheduling, not physical display refresh or keystroke latency.

## Explore native drawing

```sh
Tools/TerminalLab/run.sh
Tools/TerminalLab/run.sh --check-window
Tools/TerminalLab/run.sh --preview
```

The first build downloads the [official libghostty-vt 1.1.0 archive](https://lib.ghostty.org/vt/installing.html) into the ignored build folder. The script verifies its pinned SHA-256 before extraction. The normal app build has no dependency on this download. To check compilation for the other architecture, set LAB_ARCH to arm64 or x86_64 and pass --build-only.

The first command checks text, colors, cursor pixels, scrollback and reflow and times the parser and GPU separately. The second opens a temporary window and checks repaint after resize and local input. In the interactive preview, scroll, resize and type ASCII. Return prints another sample prompt. Nothing is executed. Close the window to quit.

The native test uses a small Core Text atlas, two Powerline separators and a Metal compute shader. It omits full Unicode shaping, input methods, selection, accessibility, search, paste protection and session integration. Keep it separate until these work and measurements cover input to visible pixels, dropped frames and memory in multiple panes. The parser timing excludes the host bridge and rendering. It cannot be compared directly with WebKit acknowledgement time.

## Measure local terminal response time

Use a fresh, disposable local shell in each terminal and choose a new output filename for each run.

```sh
python3 -I Tools/TerminalLab/response.py /tmp/terminal-trial-1.json
```

Leave the terminal idle during the test. The program temporarily puts its own terminal in raw mode, prints synthetic data, requests a cursor position and waits for the reply. Each pair in the JSON gives the median and 95th percentile in milliseconds. After ten warm-ups per workload it samples 200 short writes, 120 batches of 30 colored lines and 32 bursts of 1,024 colored lines. Repeat at least three times and report the median of the trials. Keep grid size, power and visibility consistent where possible. A detached terminal can reply without presenting a frame. This measurement excludes the physical keyboard, display scanout and SSH network delay.

## Check tab movement with a mouse or trackpad

Use two disposable local zsh tabs in a split. Leave some desktop visible beside the window. In the second tab, run `echo "before $$"`. Drag it across the first by the icon, title and folder in turn. The tab should follow the pointer, the window frame should stay fixed and grabbing empty title bar space should still move the window. Repeat from an inactive window.

Drag a tab out until **New window** appears. Move back inside before releasing to check cancellation of the outside drop. Then drag outside again and release. In the new window, run `echo "away $$"`. Both lines must be present with the same process ID. Release the tab over the original top bar when **Return tab** appears. Check that the split order returns, the empty window closes, and `echo "back $$"` in the focused pane shows the same ID. Repeat with the menu commands and another active tab in the detached window. The extra tab and window must stay open.

A programmatic drag delivered to the tab view skips macOS title bar handling. Always check the first press on real hardware as well.

## Native Studio

On a logged-in Mac with a Metal device, run the following from the repository root. The foreground check creates its own temporary home, project, local shell and window. Let it keep keyboard focus until it exits.

~~~sh
python3 -IB Tools/TerminalLab/studio.py
bash scripts/test-native.sh --roundtrip
~~~

The startup test interleaves 20 launches per configuration, using the same Studio profile with and without the bundled index. It waits for the first command result and a completed filename. It excludes the app and display.

The second test exercises the app’s Studio view, composition, Unicode, selection, accessibility queries, paste review, Compose and search. It runs the response workload above three times. A separate 40-sample measurement covers feeding one line and calling the Metal draw method. It does not wait for physical display scanout.

Run **bash scripts/test-native.sh --capture both** on macOS 14.4 or newer for two local 2400 × 1520 sample captures. The capture targets only the temporary test window. Check the generated images in the build directory before updating the website. See [release checks](../../docs/Releasing.md) for the separate hands-on pass.

### Studio release checks

Run `bash scripts/test-native.sh --roundtrip --grid80` to match an 80-column, 24-row terminal. The check verifies the dimensions after each trial. Keep this separate from the idle and stress checks. Use `bash scripts/test-native.sh --soak` for 600,000 generated lines, six peak resident-memory samples and an interactive marker at the end. This is a bounded stress test. The peak includes the app, renderer and test harness. It does not establish multi-day stability.

Run `python3 -IB Tests/StudioProfile.py Terminal/Studio` to exercise Studio without a completion index. The main test suite repeats the test against the packaged index. Both use a disposable profile and inspect the editor buffer before execution.
