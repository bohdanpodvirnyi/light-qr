"""Create simulator-only copies. All source edits happen in the build directory."""
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / 'build' / 'benchmark'
BASE = '808ee40f7dd0bdf4348e0a58993334fb4ed3006b'
BUNDLE = 'com.bohdanpodvirnyi.lightqrbenchmark'
PORT = 18764


def edit(path, old, new):
    text = path.read_text()
    if text.count(old) != 1:
        raise ValueError(f'Expected one occurrence in {path.name}: {old!r}')
    path.write_text(text.replace(old, new))


def insert_hooks(src, original):
    app, camera = src / 'LightQRApp.swift', src / 'CameraManager.swift'
    view = src / 'ScannerView.swift'
    (src / 'Timing.swift').write_text(Path(__file__).with_name('Timing.swift').read_text()
                                      .replace('__PORT__', str(PORT)))
    edit(app, 'struct LightQRApp: App {', '''struct LightQRApp: App {
    private let launch = Timing.started''')
    edit(app, 'camera.resetScanner()', '''camera.resetScanner()
                    Timing.scan(url, camera: camera)''')
    edit(view, 'UIApplication.willEnterForegroundNotification)) { _ in',
         'UIApplication.willEnterForegroundNotification)) { _ in\n            Timing.foreground = Date()')
    edit(view, '.preferredColorScheme(.dark)', '''.preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Timing.activate(camera)
        }''')

    # Both copies have a black view with no AVFoundation session or preview.
    # Split the real metadata delegate immediately after string extraction.
    if original:
        edit(camera, 'let session = AVCaptureSession()', 'lazy var session = AVCaptureSession()')
        edit(camera, '        checkPermissionAndConfigure()', '')
        edit(camera, '''        sessionQueue.async {
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }''', '')
        edit(camera, '''        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }''', '')
        edit(camera, 'sessionQueue.async { self.session.stopRunning() }', '')
        edit(view, '''                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .id("camera-preview")''', '')
        cut = '        let alreadyDetected: Bool = detectedLock.withLock {'
        action, call = view, 'openURL(url) { accepted in'
    else:
        edit(camera, '        sessionQueue.async { self.checkPermissionAndConfigure() }', '')
        edit(view, '''} else if let previewLayer = camera.previewLayer {
                CameraPreview(previewLayer: previewLayer, onResize: camera.updateScanRegion, onFocus: camera.focus)
                    .ignoresSafeArea()''', '} else {')
        cut = '    private func consume(_ stringValue: String) {'
        action, call = src / 'ScanAction.swift', 'UIApplication.shared.open(url) { accepted in'
    replay = """    func replay(_ payload: String) {
        // Queue behind any warm-resume rearm operation in both builds.
        sessionQueue.async {
            self.metadataQueue.async {
                Timing.injected = Date()
                self.consume(payload)
            }
        }
    }

"""
    if original:
        replay = """        consume(stringValue)
    }

""" + replay + """    private func consume(_ stringValue: String) {
"""
    edit(camera, cut, replay + cut)
    edit(action, call, '''let requested = Date()
        defer { Timing.record(requested) }
        ''' + call)


def build(variant, udid):
    work = BUILD / variant
    src = work / 'source'
    if src.exists():
        shutil.rmtree(src)
    src.mkdir(parents=True)
    original = variant == 'original'
    if original:
        archive = subprocess.check_output(['git', 'archive', BASE, 'LightQR', 'LightQRWidgetExtension',
                                           'project.yml'], cwd=ROOT)
        subprocess.run(['tar', '-xf', '-'], input=archive, cwd=src, check=True)
    else:
        for name in ['LightQR', 'LightQRWidgetExtension', 'Shared']:
            shutil.copytree(ROOT / name, src / name)
        shutil.copyfile(ROOT / 'project.yml', src / 'project.yml')
    project = src / 'project.yml'
    project.write_text(project.read_text().replace('com.bohdanpodvirnyi.lightqrapp', BUNDLE))
    insert_hooks(src / 'LightQR', original)
    subprocess.run(['xcodegen', 'generate'], cwd=src, check=True)
    subprocess.run(['xcodebuild', '-quiet', '-project', 'LightQR.xcodeproj', '-scheme', 'LightQR',
                    '-configuration', 'Release', '-destination', f'platform=iOS Simulator,id={udid}',
                    '-derivedDataPath', str(work / 'DerivedData'), 'build'], cwd=src, check=True)
    print(variant, 'ready', flush=True)


if __name__ == '__main__':
    for variant in ('original', 'optimized'):
        build(variant, sys.argv[1])
