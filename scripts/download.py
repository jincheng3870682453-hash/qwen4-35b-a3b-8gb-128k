"""Resumable multi-threaded downloader.

Works with ModelScope and Hugging Face mirrors. Some CDNs answer HEAD without
Content-Length, so the size falls back to a one-byte range request.

    python download.py
"""
import json
import os
import queue
import sys
import threading
import time
import urllib.request

REPO = 'ggml-org/Qwen4-35B-A3B-GGUF'
FILE = 'Qwen4-35B-A3B-Q4_K_M.gguf'                       # ~34 GB
MIRRORS = [
    f'https://modelscope.cn/models/{REPO}/resolve/master/{FILE}',
    f'https://hf-mirror.com/{REPO}/resolve/main/{FILE}',
]

DEST = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', FILE)
DEST = os.path.normpath(DEST)
WORKERS = 8
CHUNK = 64 * 1024 * 1024
UA = {'User-Agent': 'qwen4-8gb-recipe'}


def head_size(url):
    try:
        req = urllib.request.Request(url, method='HEAD', headers=UA)
        with urllib.request.urlopen(req, timeout=60) as r:
            value = r.headers.get('Content-Length')
            if value:
                return int(value)
    except Exception:
        pass
    req = urllib.request.Request(url, headers={**UA, 'Range': 'bytes=0-0'})
    with urllib.request.urlopen(req, timeout=60) as r:
        content_range = r.headers.get('Content-Range') or ''
        if '/' in content_range and content_range.rsplit('/', 1)[-1].strip().isdigit():
            return int(content_range.rsplit('/', 1)[-1])
    raise RuntimeError('cannot determine remote size')


def pick_mirror():
    for url in MIRRORS:
        try:
            return url, head_size(url)
        except Exception as error:
            print(f'mirror unavailable: {url.split("/")[2]} ({error})', flush=True)
    raise SystemExit('no mirror answered')


URL, TOTAL = pick_mirror()
STATE = DEST + '.parts.json'
NCHUNKS = (TOTAL + CHUNK - 1) // CHUNK
print(f'from {URL.split("/")[2]}  total={TOTAL} ({TOTAL/1073741824:.2f} GiB)  chunks={NCHUNKS}', flush=True)

done = {}
if os.path.exists(STATE):
    try:
        state = json.load(open(STATE))
        if state.get('total') == TOTAL:
            done = {int(k): v for k, v in state.get('done', {}).items()}
    except Exception:
        done = {}
print(f'resume: {len(done)}/{NCHUNKS} chunks present', flush=True)

if not os.path.exists(DEST) or os.path.getsize(DEST) != TOTAL:
    os.makedirs(os.path.dirname(DEST), exist_ok=True)
    with open(DEST, 'wb') as handle:
        handle.truncate(TOTAL)

lock = threading.Lock()
progress = {'bytes': sum(done.values())}
save_lock = threading.Lock()
todo = queue.Queue()
for index in range(NCHUNKS):
    if index not in done:
        todo.put(index)


def save_state():
    with save_lock:
        tmp = STATE + '.tmp'
        json.dump({'total': TOTAL, 'done': {str(k): v for k, v in done.items()}}, open(tmp, 'w'))
        os.replace(tmp, STATE)


def fetch(index):
    start = index * CHUNK
    end = min(start + CHUNK, TOTAL) - 1
    want = end - start + 1
    for attempt in range(1, 9):
        have = 0
        try:
            req = urllib.request.Request(URL, headers={**UA, 'Range': f'bytes={start}-{end}'})
            with urllib.request.urlopen(req, timeout=90) as response:
                if response.status != 206:
                    raise RuntimeError(f'status {response.status}')
                with open(DEST, 'r+b') as handle:
                    handle.seek(start)
                    while have < want:
                        block = response.read(min(1 << 20, want - have))
                        if not block:
                            break
                        handle.write(block)
                        have += len(block)
                        with lock:
                            progress['bytes'] += len(block)
            if have != want:
                raise RuntimeError(f'short read {have}/{want}')
            with lock:
                done[index] = want
            save_state()
            return
        except Exception as error:
            if have:
                with lock:
                    progress['bytes'] -= have
            if attempt == 8:
                print(f'  chunk {index} gave up: {error}', flush=True)
            time.sleep(min(1.5 * attempt, 8))


def worker():
    while True:
        try:
            index = todo.get_nowait()
        except queue.Empty:
            return
        fetch(index)


workers = [threading.Thread(target=worker, daemon=True) for _ in range(WORKERS)]
started = time.time()
for thread in workers:
    thread.start()
last = 0.0
while any(thread.is_alive() for thread in workers):
    time.sleep(3)
    now = time.time()
    if now - last > 6:
        last = now
        with lock:
            transferred = progress['bytes']
        speed = transferred / max(now - started, 1) / 1048576
        eta = (TOTAL - transferred) / max(transferred / max(now - started, 1), 1) / 60
        print(f'  {transferred*100/TOTAL:5.1f}%  {transferred/1073741824:5.2f}/{TOTAL/1073741824:.2f} GiB'
              f'  {speed:5.1f} MB/s  ETA {eta:3.0f} min', flush=True)
for thread in workers:
    thread.join()

missing = [i for i in range(NCHUNKS) if i not in done]
if missing:
    raise SystemExit(f'incomplete: {len(missing)} chunks missing, rerun to resume')
with open(DEST, 'rb') as handle:
    if handle.read(4) != b'GGUF':
        raise SystemExit('file is not a GGUF')
if os.path.exists(STATE):
    os.remove(STATE)
print(f'done: {DEST}', flush=True)
