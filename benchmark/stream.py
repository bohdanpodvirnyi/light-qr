"""Compare build 8 and current secondary readers on matching timed frame sequences."""
import csv
from pathlib import Path
from statistics import median
import subprocess

root = Path(__file__).resolve().parent.parent
build = root / 'build' / 'stream'
build.mkdir(parents=True, exist_ok=True)
base = 'ef07413331712566cb547158290dc411aef6ed84'


def compile_reader(label):
    folder = build / label
    folder.mkdir(exist_ok=True)
    for name in ['LightQR/QRRecovery.swift', 'LightQR/QRDecoder.swift', 'Shared/ScanTiming.swift']:
        text = ((root / name).read_text() if label == 'current' else
                subprocess.check_output(['git', 'show', f'{base}:{name}'], cwd=root, text=True))
        if name.endswith('QRRecovery.swift'):
            # Adapt the delegate signature, which normally requires live hardware.
            start = text.index('    func captureOutput(')
            text = text[:start] + '    func replay(_ sampleBuffer: CMSampleBuffer) ' + text[text.index('{', start):]
            if label == 'build8':
                # Build 8 logged focus changes without signaling its decoder.
                text += '\nextension QRRecovery { func focusSettled() {} }\n'
        (folder / Path(name).name).write_text(text)
    optics = (root / 'benchmark/Optics.swift').read_text().replace('@main\n', '')
    (folder / 'Optics.swift').write_text(optics)
    subprocess.run(['swiftc', '-O', *folder.glob('*.swift'), root / 'benchmark/Stream.swift',
                    '-o', folder / 'reader'], check=True)


labels = ['build8', 'current']
for label in labels:
    compile_reader(label)
with (build / 'reads.csv').open('w') as output:
    print('version,index,sharp_frame,exact,ms', file=output)
    for batch in range(5):
        for label in labels:
            data = subprocess.check_output([build / label / 'reader', '--first-read', str(batch)], text=True)
            for row in data.splitlines():
                print(label, row, sep=',', file=output)
            output.flush()
        labels.reverse()
with (build / 'reads.csv').open() as source:
    rows = list(csv.DictReader(source))
print('version,scene,exact,attempts,median_ms,p95_ms')
for label in ('build8', 'current'):
    for scene, frames in [('immediate', range(1)), ('delayed', range(1, 30)), ('refocus', range(30, 40))]:
        group = [r for r in rows if r['version'] == label and int(r['sharp_frame']) in frames]
        times = sorted(float(r['ms']) for r in group if r['exact'] == '1')
        if times:
            print(f'{label},{scene},{len(times)},{len(group)},{median(times):.2f},{times[(len(times)*95-1)//100]:.2f}')
        else:
            print(f'{label},{scene},0,{len(group)},,')
