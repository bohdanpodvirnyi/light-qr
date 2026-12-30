# LightQR simulator benchmark

Compare the original code at `808ee40` and the current workspace. Run on macOS with Xcode, XcodeGen and Python 3. Use a local iPhone simulator with Safari as the default browser. Use a disposable simulator without another app registered for `lightqr://`. Each navigation can open a new Safari tab.

## Run

Open the simulator in the T3 Device panel. Set `UDID` to its simulator ID and `AGENT` to the bound agent-device executable for that same simulator. Run from the repository root.

```sh
python3 -B benchmark/build.py "$UDID"
"$AGENT" open com.apple.mobilesafari
python3 -B benchmark/run.py --udid "$UDID" --agent "$AGENT"
python3 -B benchmark/summary.py
```

The build script copies the two source trees into `build/benchmark`, inserts matching instrumentation and builds Release for Simulator. Both copies use the same separate benchmark bundle ID. Only one version is installed at a time. Hooks fail if expected source anchors have changed. No benchmark code is included in the shipping targets.

## Measurement

- A cold launch restarts the app process. A warm launch resumes the same process from Safari. The runner checks the app's first-scan flag and process ID.
- Each `lightqr://scan?<nonce>` delivery queues a decoded QR string once the app is active. Both builds parse the same loopback URL format with a unique 16-character token on the metadata queue. Each uses its own production path for dispatching results and opening the browser. The activation wait is included in `link_to_qr_ms`.
- Safari fetches a non-cacheable page from 127.0.0.1 on port 18764. The page sends the matching token back after two animation-frame callbacks while visible. The receiver timestamps that beacon. This approximates page presentation and includes loopback overhead. It cannot establish the exact first displayed pixel.
- `app_to_frame_ms` starts at app initialization for cold launches, or the earlier of foreground notification and URL delivery on warm launches. `link_to_frame_ms` always starts inside the widget deep-link handler. `qr_to_open_ms` measures decoded payload injection through URL submission. `driver_to_frame_ms` includes CLI and simulator overhead and is for diagnosis only.
- The main comparison omits launcher and unlock time, pre-main process loading, camera setup, focus and optical decoding. A result here cannot establish a physical lock-screen speedup.
- Each block starts with one excluded warm-up pair and records five measured cold/warm pairs. Twelve blocks give 30 cold and 30 warm samples per build. Each pair of adjacent blocks contains both builds and the order reverses across comparisons. The CSV retains warm-ups as pair zero.
- Keep other host workloads stable. `load1` records the host one-minute load average. Compare cold and warm medians and nearest-rank p95 separately. Inspect block variation before attributing a difference to code.

The default output is `build/benchmark/samples.csv`. Use `--output` for a fresh run and pass the same path to the summary script. After interruption, `--resume` skips saved pairs. Use it only with identical builds, block order and pair count. Failed or incomplete pairs aren't saved. The loopback listener exists only during collection.

## Recorded comparison

The included [CSV](ios-27.2.csv) comes from the iPhone 17 simulator on iOS 27.2, with Safari already running. Reproduce the aggregate numbers with `python3 -B benchmark/summary.py benchmark/ios-27.2.csv`.

| App entry to visible-page beacon | Original median | Optimized median | Original p95 | Optimized p95 |
| --- | ---: | ---: | ---: | ---: |
| Cold | 2.36 s | 1.86 s | 8.10 s | 15.99 s |
| Warm | 3.36 s | 2.64 s | 10.38 s | 7.82 s |

The optimized build had the lower median in five of six adjacent comparisons for each launch mode. Host load was high and variable. The slower cold p95 and the large changes in Safari time make the size of the improvement uncertain. These runs do not establish a 2× improvement on iPhone.

## Where to look next

The summary adds the two intervals after URL submission within each sample before computing medians. That time includes the app switch, browser navigation, loopback server, rendering and callback. It can also include contention with the benchmark's own work.

| Optimized launches | Median after URL submission | Median share of run | Half of original median |
| --- | ---: | ---: | ---: |
| Cold | 1,245 ms | 64.8% | 1,182 ms |
| Warm | 2,399 ms | 89.0% | 1,678 ms |

Even a hypothetical zero-time scanner would miss both targets if the remaining intervals stayed fixed. Keeping the scanner unchanged and shortening the time after URL submission uniformly across runs would require a 53% cut for cold launches and 41% for warm launches, rounded up to whole percentage points. This is a sensitivity calculation. The three slowest optimized launches in each mode all occurred in block 4. Keep those samples and repeat on a quieter host before interpreting the p95.

For the next comparison, separate URL submission, app deactivation, browser navigation start, HTTP request arrival and the page beacon. Move the benchmark's synchronous file write off the main thread.

## Difficult QR benchmark

Compare Core Image's QR detector with the same four Vision passes used by the app. Run locally on macOS from the project root. No camera, simulator, or browser needed.

```sh
mkdir -p build
swiftc -O LightQR/QRDecoder.swift benchmark/Optics.swift -o build/optics
build/optics > build/optics.csv
python3 -B benchmark/optics_summary.py
```

Each 960 × 540 grayscale frame contains one generated QR code. Vary payload, rotation, position, size, blur, brightness and seeded noise. Each scene has 48 frames. The first 24 informed filter selection. The summary uses the other 24 with new payloads, positions and noise. Each pass runs independently on identical input. A hit requires an exact payload match. The raw CSV includes elapsed time per call, including any first-use overhead.

[macOS 27.2 results](optics-macos-27.2.csv) show 110/192 for Core Image, 135/192 for unfiltered Vision and 165/192 for the union of the four Vision passes. No pass reported an incorrect payload on this batch. The union counts each frame once if any Vision pass succeeded. It estimates coverage for a stationary scene. It does not measure the shipping AVFoundation detector, live capture, iPhone latency or false positives in scenes without a code.

## Recognition in good light

Compile the same optics executable as above, then run `python3 -B benchmark/first_read.py`. It writes `build/first-read.csv`. Each method gets 12 fresh processes in rotating order. Each process receives one initial clear frame, eight more clear frames and four small-code frames. All methods get identical generated 1920 × 1080 YUV buffers. Timing starts after image generation and includes decoder initialization on the first call. A hit requires the exact payload and no other result.

The [recorded macOS run](first-read-macos-27.2.csv) compares build 7's denoising Vision pass, unfiltered Vision and the new Core Image reader. All three read 108/108 clear frames. Median first calls took 69.47, 65.70 and 18.29 ms respectively. Core Image read 25/48 small codes, compared with 32/48 for unfiltered Vision. Keep Vision available for difficult frames.

This measures the secondary reader in isolation. It excludes native metadata, autofocus, live frame delivery and opening the URL. The app prepares Core Image concurrently with camera startup. Actual preview buffer sizes vary by device.

## Recognition as focus settles

Run `python3 -B benchmark/stream.py` on macOS. This builds temporary copies of the secondary reader from build 8 (`ef07413`) and the workspace. The harness replaces the camera callback signature to inject sample buffers. It uses a no-op focus callback for build 8, which only logged focus changes. Raw timings go to `build/stream/reads.csv`.

Each variant sees 60 matched 1080p sequences across five batches in alternating order. Frames arrive at a simulated 30 fps. The harness skips stale frames on overrun and records the first result. Timing starts at the scheduled arrival of the first sharp frame, including any missed frames and host scheduling overhead. Only exact payloads contribute to median and nearest-rank p95.

- 10 sequences start sharp.
- 40 switch from heavy blur to sharp at frames 4–23, without a focus notification.
- 10 switch at frames 30–39 with a simulated focus-settled notification.

The [recorded comparison](stream-macos-27.2.csv) isolates scheduling and decoding on the Mac. It excludes native metadata detection, actual lens movement, camera startup and URL handling. The switch to sharp is instantaneous and the late focus notification is idealized. A real iPhone can read a code through native metadata before either secondary reader.

## Live camera

Native QR detection runs continuously. The secondary reader tries Core Image on each delivered frame for the first 800 ms at nominal temperature. Focus settling opens another 150 ms window. Outside those windows, it samples at most eight times per second at nominal temperature and four at fair temperature. It always tries the first three frames before scheduling Vision, except when serious or critical heat suspends secondary decoding.

After the first three frames, Vision can process a miss on a separate queue, up to four times per second. Only one Vision request can be active per scan. The first valid result wins. After 800 ms of visible preview without a result, the camera widens autofocus range and shows the manual torch control on supported devices.

In Instruments, compare `Camera start requested` to `First video frame` separately from `First video frame` to `QR detected`. Native metadata can win before the video callback. Check `Focus adjusting`, `Focus settled` and the winning reader marker. Compare builds on the same iPhone with a fixed code and distance, both aiming before launch and moving the code into view after launch. Separate cold and warm launches. The simulator launch benchmark bypasses both readers.
