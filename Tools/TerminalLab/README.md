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
