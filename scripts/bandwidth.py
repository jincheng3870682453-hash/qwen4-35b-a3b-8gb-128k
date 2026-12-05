"""Rough single-thread/stream memory bandwidth probe, to estimate the MoE decode ceiling."""
import time

try:
    import numpy as np
except ImportError:
    raise SystemExit('numpy missing')

N = 64 * 1024 * 1024          # 64M float32 = 256 MB per buffer
src = np.ones(N, dtype=np.float32)
dst = np.empty_like(src)

# warm up
dst[:] = src
best = 1e9
for _ in range(5):
    t0 = time.perf_counter()
    dst[:] = src
    dt = time.perf_counter() - t0
    best = min(best, dt)

# a copy touches 2x the buffer (read + write)
gbps = (N * 4 * 2) / best / 1e9
print(f'copy {N*4/1e6:.0f} MB: {best*1000:.1f} ms -> {gbps:.1f} GB/s effective')

ACTIVE_BYTES = 2.14e9        # 3.8B active params at ~4.5 bits
print(f'\nQwen4 decode, if all experts were CPU-resident:')
print(f'  bytes read per token ~ {ACTIVE_BYTES/1e9:.2f} GB')
print(f'  ceiling at {gbps:.1f} GB/s  = {gbps/(ACTIVE_BYTES/1e9):.1f} tok/s')
print(f'  with 4/40 layers on GPU    = {gbps/(ACTIVE_BYTES*0.9/1e9):.1f} tok/s')
