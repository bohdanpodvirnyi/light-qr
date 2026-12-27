"""Collect cold/warm pairs with Safari already running on a local iOS Simulator."""
import argparse
import csv
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import subprocess
import threading
import time

from build import BUILD, BUNDLE, PORT

PAGE = b"""<!doctype html><meta name="viewport" content="width=device-width">
<title>LightQR timing</title>
<style>body{background:#12433d;color:white;font:24px system-ui;text-align:center;padding-top:33vh}</style>
LightQR &middot; page loaded
<script>
let sent=false;
function frame() {
  if (sent || document.hidden) return;
  requestAnimationFrame(() => requestAnimationFrame(() => {
    if (sent || document.hidden) return;
    sent=true;
    navigator.sendBeacon('/visible/'+location.pathname.split('/').pop(), 'ok');
  }));
}
document.addEventListener('visibilitychange',frame);
frame();
</script>"""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path != '/scan/' + self.server.token:
            return self.send_error(404)
        self.server.arrival = time.time()
        self.send_response(200)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(PAGE)))
        self.end_headers()
        self.wfile.write(PAGE)

    def do_POST(self):
        now = time.time()
        if self.path != '/visible/' + self.server.token:
            return self.send_error(404)
        self.server.visible = now
        self.server.done.set()
        self.send_response(204)
        self.end_headers()


def command(*args):
    return subprocess.check_output(args, text=True, timeout=90).strip()


def measure(args, server, directory, cold):
    token = secrets.token_hex(8)
    server.token = token
    server.done.clear()
    server.arrival = None
    start = time.time()
    status = command(args.agent, 'open', BUNDLE, '--launch-url', 'lightqr://scan?' + token, '--no-snapshot',
                     '--no-post-gesture-stabilization', *(['--relaunch'] if cold else []))
    if not server.done.wait(30):
        raise RuntimeError(f'{status}\nNo Safari beacon for {token}, GET at {server.arrival}, log {directory}/{token}.json')
    log = directory / (token + '.json')
    row = json.loads(log.read_text())
    if row['id'] != token or cold != row['cold']:
        raise RuntimeError(f'Unexpected launch, expected cold={cold}: {row}')
    # On resume, URL delivery can precede willEnterForeground. Ignore a timestamp
    # from an earlier launch if the notification hasn't arrived by URL submission.
    entry = row['start']
    if not cold and not start <= entry <= row['link']:
        entry = row['link']
    times = [start, entry, row['link'], row['qr'], row['request'], server.arrival, server.visible]
    if times != sorted(times):
        raise RuntimeError(f'Clock or event order mismatch: {times}')
    log.unlink()
    fields = ['driver_ms', 'app_to_link_ms', 'link_to_qr_ms', 'qr_to_open_ms', 'open_to_get_ms', 'get_to_frame_ms']
    sample = dict(zip(fields, [round(1000*(b-a), 3) for a,b in zip(times, times[1:])]))
    sample.update(mode='cold' if cold else 'warm', pid=row['pid'], token=token, load1=round(os.getloadavg()[0], 2),
                  app_to_frame_ms=round(1000*(times[-1]-times[1]), 3),
                  link_to_frame_ms=round(1000*(times[-1]-times[2]), 3),
                  driver_to_frame_ms=round(1000*(times[-1]-times[0]), 3))
    return sample


def run(args, server):
    path = Path(args.output)
    path.parent.mkdir(parents=True, exist_ok=True)
    complete = set()
    if path.exists():
        if not args.resume:
            raise ValueError('Choose a new --output or use --resume with the same builds and order')
        with path.open() as source:
            for row in csv.DictReader(source):
                if row['mode'] == 'warm':
                    complete.add((row['variant'], int(row['block']), int(row['pair'])))
    for block, variant in enumerate(args.order.split(','), 1):
        if variant not in ['original', 'optimized']:
            raise ValueError(variant)
        pairs = [i for i in range(1, args.pairs + 1) if (variant, block, i) not in complete]
        if not pairs and args.pairs:
            continue
        product = BUILD / variant / 'DerivedData/Build/Products/Release-iphonesimulator/LightQR.app'
        command('xcrun', 'simctl', 'install', args.udid, product)
        directory = Path(command('xcrun', 'simctl', 'get_app_container', args.udid, BUNDLE, 'data')) / 'tmp'
        print('Installed', variant, flush=True)
        for pair in [0] + pairs:
            rows = []
            for cold in (True, False):
                sample = measure(args, server, directory, cold)
                if cold:
                    pid = sample['pid']
                elif pid != sample['pid']:
                    raise RuntimeError('Process changed within cold/warm pair')
                sample.update(variant=variant, block=block, pair=pair)
                print(variant, block, pair, sample['mode'], sample['app_to_frame_ms'], 'ms', flush=True)
                rows.append(sample)
                time.sleep(0.55)
            with path.open('a') as out:
                writer = csv.DictWriter(out, fieldnames=rows[0])
                if out.tell() == 0:
                    writer.writeheader()
                writer.writerows(rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--agent', required=True, help='Device panel bound agent-device executable')
    parser.add_argument('--udid', required=True)
    parser.add_argument('--order', default='optimized,original,original,optimized,original,optimized,optimized,original,optimized,original,original,optimized')
    parser.add_argument('--pairs', type=int, default=5, help='Measured pairs per block, excluding pair 0')
    parser.add_argument('--resume', action='store_true', help='Skip complete pairs in an interrupted run')
    parser.add_argument('--output', default=BUILD / 'samples.csv')
    args = parser.parse_args()
    with ThreadingHTTPServer(('127.0.0.1', PORT), Handler) as server:
        server.token = ''
        server.done = threading.Event()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        run(args, server)
