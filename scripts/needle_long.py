import json, urllib.request, time, sys
URL = 'http://127.0.0.1:8080/v1/chat/completions'
def ask(prompt, maxtok=96):
    body = {'messages':[{'role':'user','content':prompt}], 'max_tokens': maxtok,
            'temperature': 0.0, 'cache_prompt': False,
            'chat_template_kwargs': {'enable_thinking': False}}
    req = urllib.request.Request(URL, data=json.dumps(body).encode(), headers={'Content-Type':'application/json'})
    t0=time.time()
    with urllib.request.urlopen(req, timeout=3600) as r: d=json.load(r)
    m=d['choices'][0]['message']
    return (m.get('content') or ''), d['timings'], time.time()-t0
unit = ('在部署本地大模型时，显存与内存之间的取舍始终是核心问题。量化方案决定了权重占用的字节数，'
        '而上下文长度则决定了键值缓存的规模。二者共同构成了物理上限，任何工程手段都只能在这个上限内做优化。'
        '混合专家架构把大部分参数放在内存中，仅把注意力与路由保留在显卡上，这让消费级硬件也能运行超大模型。')
n_units = int(sys.argv[1]) if len(sys.argv) > 1 else 700
needle = '特别提醒：本次验收的设备序列号是 VG-2026-0917。'
half = n_units // 2
hay = (unit*half) + needle + (unit*(n_units-half))
prompt = hay + chr(10) + '问题：上面文本中提到的设备序列号是什么？只回答序列号本身。'
c, t, el = ask(prompt)
print('chars=%d est_tokens=%d' % (len(hay), len(hay)))
print('ANSWER: %s' % c.strip()[:120])
print('NEEDLE_FOUND: %s' % ('VG-2026-0917' in c))
print('prefill %.1f t/s | decode %.2f t/s | wall %.1f s' % (t['prompt_per_second'], t['predicted_per_second'], el))