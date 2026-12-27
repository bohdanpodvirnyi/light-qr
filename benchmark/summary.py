"""Summarize complete measured pairs. Pair zero is always a warm-up."""
import csv
from math import ceil
from statistics import median
import sys

from build import BUILD


def report_handoff(rows, mode):
    """Model each run separately, since stage medians don't add up."""
    selected = [r for r in rows if r['mode'] == mode]
    target = median(float(r['app_to_frame_ms']) for r in selected if r['variant'] == 'original') / 2
    optimized = [r for r in selected if r['variant'] == 'optimized']
    runs = [(float(r['app_to_frame_ms']), float(r['open_to_get_ms']) + float(r['get_to_frame_ms']))
            for r in optimized]
    share = median(after / total for total, after in runs)
    print(f'After URL submission: median {median(after for _, after in runs):.1f} ms, '
          f'median share {share:.1%}. Target: {target:.1f} ms.')
    # Pure sensitivity analysis. Keep all other intervals fixed.
    for percent in range(101):
        if median(total - after * percent / 100 for total, after in runs) <= target:
            print(f'Modeled reduction needed after submission alone: {percent}% (whole percentage points).')
            break
    else:
        print('Removing all time after URL submission would still miss the target.')
    slowest = sorted(optimized, key=lambda r: float(r['app_to_frame_ms']), reverse=True)[:3]
    print('Blocks of three slowest optimized launches:', ', '.join(r['block'] for r in slowest))


def summarize(path):
    with open(path) as source:
        rows = [row for row in csv.DictReader(source) if int(row['pair']) > 0]
    if not rows:
        raise ValueError('No measured samples')
    print('Milliseconds. P95 uses nearest rank.')
    print(f'{"Mode":5} {"Stage":20} {"Original n / median / p95":>28} {"Optimized n / median / p95":>28} {"Median change":>15}')
    for mode in ['cold', 'warm']:
        for key in ['app_to_frame_ms', 'app_to_link_ms', 'link_to_frame_ms', 'link_to_qr_ms', 'qr_to_open_ms',
                    'open_to_get_ms', 'get_to_frame_ms', 'driver_to_frame_ms']:
            stats = []
            for version in ['original', 'optimized']:
                vals = sorted(float(row[key]) for row in rows if row['variant'] == version and row['mode'] == mode)
                if not vals:
                    raise ValueError(f'Missing {mode} samples for {version}')
                stats.append((len(vals), median(vals), vals[ceil(len(vals)*0.95)-1]))
            diff = stats[1][1] - stats[0][1]
            ratio = f'{diff/stats[0][1]:+.1%}' if stats[0][1] else 'n/a'
            print(f'{mode:5} {key:20}', *(f'{n:4} / {med:9.3f} / {p95:9.3f}' for n,med,p95 in stats),
                  f'{diff:+9.3f} ({ratio})')
        # Compare nearby blocks so slow periods on the host are visible.
        blocks = {}
        for row in rows:
            if row['mode'] == mode:
                index = (int(row['block']) - 1) // 2
                blocks.setdefault(index, {}).setdefault(row['variant'], []).append(float(row['app_to_frame_ms']))
        deltas = [median(b['optimized']) - median(b['original']) for b in blocks.values()
                  if len(b) == 2 and len(b['optimized']) == len(b['original'])]
        print('Adjacent block median differences (optimized minus original, ms):',
              ' '.join(f'{d:+.1f}' for d in deltas))
        report_handoff(rows, mode)


if __name__ == '__main__':
    summarize(sys.argv[1] if len(sys.argv) > 1 else BUILD / 'samples.csv')
