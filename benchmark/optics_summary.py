"""Summarize exact payloads recovered on the second, held-out batch."""
import csv
import sys
from collections import defaultdict
from pathlib import Path

source = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('build/optics.csv')
scenes = defaultdict(lambda: defaultdict(set))
wrong = 0
with source.open() as file:
    for row in csv.DictReader(file):
        if int(row['index']) < 24:
            continue
        key = row['scene'], row['index']
        wrong += int(row['wrong'])
        for scene in (row['scene'], 'total'):
            hits = scenes[scene]
            hits['frames'].add(key)
            if int(row['correct']):
                hits[row['decoder']].add(key)
                if row['decoder'] != 'coreimage':
                    hits['combined'].add(key)

writer = csv.writer(sys.stdout, lineterminator='\n')
columns = ['frames', 'coreimage', 'original', 'denoise', 'fineDetail', 'motion', 'combined']
writer.writerow(['scene', *columns])
for scene in sorted(scenes, key=lambda name: name == 'total'):
    writer.writerow([scene, *(len(scenes[scene][column]) for column in columns)])
print('Passes reporting an incorrect payload', wrong, file=sys.stderr)
