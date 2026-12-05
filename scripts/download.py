"""Resumable multi-threaded downloader for Qwen4-35B-A3B GGUF quants.

    python download.py iq1s     # recommended: Unsloth UD-IQ1_S (19.8 GiB, 2 shards)
    python download.py q4km     # baseline: official Q4_K_M (33.5 GiB)
    python download.py all

Works with ModelScope and the HF mirror. Some CDNs answer HEAD without
Content-Length, so the size falls back to a one-byte range request.
"""
import json
import os
import queue
import sys
import threading
import time
import urllib.request

TARGETS = {
    'iq1s': {
        'dir': 'UD-IQ1_S',
        'files': [
            'Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf',
            'Qwen4-35B-A3B-UD-IQ1_S-00002-of-00002.gguf',
        ],
        'urls': [
            'https://modelscope.cn/models/unsloth/Qwen4-35B-A3B-GGUF/resolve/master/UD-IQ1_S/{f}',
            'https://hf-mirror.com/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ1_S/{f}',
        ],
    },
    'q4km': {
        'dir': '',
        'files': ['Qwen4-35B-A3B-Q4_K_M.gguf'],
        'urls': [
            'https://modelscope.cn/models/ggml-org/Qwen4-35B-A3B-GGUF/resolve/master/{f}',
            'https://hf-mirror.com/ggml-org/Qwen4-35B-A3B-GGUF/resolve/main/{f}',
        ],
    },
}

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..'))
WORKERS = 10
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
    raise RuntimeError('cannot determine size of ' + url)


def fetch(url, dest, size):
    """Download with N parallel range requests, resumable across runs."""
    part = dest + '.parts.json'
    state = {'url': url, 'size': size, 'done': []}
    if os.path.exists(part):
        try:
            old = json.load(open(part))
            if old.get('url') == url and old.get('size') == size:
                state = old
        except Exception:
            pass
    done = set(state['done'])
    chunks = [(i, min(CHUNK, size - i * CHUNK)) for i in range((size + CHUNK - 1) // CHUNK)]
    todo = [c for c in chunks if c[0] not in done]
    if not todo:
        print('already complete:', os.path.basename(dest))
        return
    lock = threading.Lock()
    q = queue.Queue()
    for c in todo:
        q.put(c)
    with open(dest, 'r+b' if os.path.exists(dest) else 'wb') as f:
        f.truncate(size)

    def worker():
        while True:
            try:
                idx, length = q.get_nowait()
            except queue.Empty:
                return
            start = idx * CHUNK
            end = start + length - 1
            for attempt in range(6):
                try:
                    req = urllib.request.Request(url, headers={**UA, 'Range': f'bytes={start}-{end}'})
                    with urllib.request.urlopen(req, timeout=180) as r:
                        data = r.read()
                    if len(data) != length:
                        raise IOError('short read %d/%d' % (len(data), length))
                    with lock:
                        with open(dest, 'r+b') as f:
                            f.seek(start)
                            f.write(data)
                        done.add(idx)
                        state['done'] = sorted(done)
                        json.dump(state, open(part, 'w'))
                    break
                except Exception as e:
                    if attempt == 5:
                        print('FAILED chunk %d: %s' % (idx, e))
                    else:
                        time.sleep(1.5 * (attempt + 1))

    threads = [threading.Thread(target=worker, daemon=True) for _ in range(WORKERS)]
    for t in threads:
        t.start()
    t0 = time.time()
    while any(t.is_alive() for t in threads):
        time.sleep(2)
        print('  %.1f%%  %.2f GiB  %.1f MB/s' % (100.0 * len(done) / len(chunks),
              len(done) * CHUNK / 2**30, len(done) * CHUNK / 2**20 / max(time.time() - t0, 1)), flush=True)
    for t in threads:
        t.join()
    print('done:', dest, '%.2f GiB' % (os.path.getsize(dest) / 2**30))


def main():
    which = sys.argv[1] if len(sys.argv) > 1 else 'iq1s'
    keys = list(TARGETS) if which == 'all' else [which]
    for key in keys:
        if key not in TARGETS:
            raise SystemExit('unknown target: ' + key)
        spec = TARGETS[key]
        outdir = os.path.join(ROOT, spec['dir']) if spec['dir'] else ROOT
        os.makedirs(outdir, exist_ok=True)
        for name in spec['files']:
            dest = os.path.join(outdir, name)
            if os.path.exists(dest) and os.path.getsize(dest) > 100 * 2**20:
                print('skip (present):', name)
                continue
            last = None
            for tpl in spec['urls']:
                url = tpl.format(f=name)
                try:
                    size = head_size(url)
                    break
                except Exception as e:
                    last = e
            else:
                raise SystemExit('cannot resolve %s: %s' % (name, last))
            fetch(url, dest, size)


if __name__ == '__main__':
    main()
