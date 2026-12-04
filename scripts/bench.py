"""Benchmark a llama.cpp server with a repeatable long prompt.

    python bench.py [repeats] [url]

Each repeat sends a fresh nonce so the prompt cache cannot help, and prints
prefill/decode throughput from the server's own timings.
"""
import json
import sys
import time
import urllib.request

REPEATS = int(sys.argv[1]) if len(sys.argv) > 1 else 240
URL = sys.argv[2] if len(sys.argv) > 2 else 'http://127.0.0.1:8080/v1/chat/completions'

PARA = ('本地大模型的部署一直是硬件与显存之间的平衡问题。量化技术让三十B级别的模型第一次有机会进入消费级显卡，'
        '但上下文长度与计算精度之间的取舍仍然存在。混合专家架构把权重放在内存里，把注意力留给显卡，'
        '这是小显卡跑大模型的主流做法。')

nonce = str(int(time.time()))
prompt = f'[{nonce}]' + PARA * REPEATS + '\n用一句话总结上面这段话。'

body = {
    'messages': [{'role': 'user', 'content': prompt}],
    'max_tokens': 48,
    'temperature': 0.0,
    'cache_prompt': False,
    'chat_template_kwargs': {'reasoning_effort': 'low'},
}
request = urllib.request.Request(URL, data=json.dumps(body).encode(),
                                 headers={'Content-Type': 'application/json'})
started = time.time()
with urllib.request.urlopen(request, timeout=3600) as response:
    payload = json.load(response)
wall = time.time() - started
timings = payload['timings']
print(f"prompt {timings['prompt_n']:6d} tok | prefill {timings['prompt_per_second']:7.1f} t/s | "
      f"decode {timings['predicted_per_second']:5.2f} t/s | wall {wall:6.1f}s")
print('reply:', (payload['choices'][0]['message'].get('content') or '')[:150].replace('\n', ' '))
