"""Compare isolated first reads and subsequent frame times on identical inputs."""
import csv
from pathlib import Path
from statistics import median
import subprocess

root = Path(__file__).resolve().parent.parent
executable = root / 'build' / 'optics'
destination = root / 'build' / 'first-read.csv'
methods = ('denoise', 'original', 'quick')
with destination.open('w') as output:
    output.write('method,batch,phase,exact,ms\n')
    output.flush()
    for batch in range(12):
        offset = batch % len(methods)
        for method in methods[offset:] + methods[:offset]:
            subprocess.run([executable, '--first-read', method, str(batch)], stdout=output, check=True)

with destination.open() as source:
    rows = list(csv.DictReader(source))
print('method,phase,exact,attempts,median_ms')
for method in methods:
    for phase in ('first', 'warm', 'small'):
        subset = [r for r in rows if r['method'] == method and r['phase'] == phase]
        exact = sum(int(r['exact']) for r in subset)
        ms = median(float(r['ms']) for r in subset)
        print(f'{method},{phase},{exact},{len(subset)},{ms:.2f}')
