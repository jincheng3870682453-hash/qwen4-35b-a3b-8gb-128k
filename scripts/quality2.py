import json, urllib.request, time, subprocess, sys, os, tempfile
URL = 'http://127.0.0.1:8080/v1/chat/completions'
FENCE = chr(96)*3
def ask(prompt, maxtok=600):
    body = {'messages':[{'role':'user','content':prompt}], 'max_tokens': maxtok,
            'temperature': 0.0, 'cache_prompt': False,
            'chat_template_kwargs': {'enable_thinking': False}}
    req = urllib.request.Request(URL, data=json.dumps(body).encode(), headers={'Content-Type':'application/json'})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=3600) as r: d = json.load(r)
    m = d['choices'][0]['message']
    return (m.get('content') or ''), time.time()-t0
def nums_in(s):
    out = []
    for t in s.replace(',', ' ').replace('=', ' ').split():
        t = t.strip('.。:：()（）')
        if t.lstrip('-').isdigit():
            out.append(int(t))
    return out
results = []
raw = {}
def rec(name, ok, detail=''):
    results.append((name, bool(ok)))
    raw[name] = str(detail)[:300]
    print('  [%s] %-22s %s' % ('PASS' if ok else 'FAIL', name, str(detail)[:100]))
c,_ = ask('计算 ((137*89 - 23*57) * 3 + 17) 的值。只输出最终整数，不要过程。', 80)
rec('multistep_arith', 32663 in nums_in(c), c.strip()[:80])
c,_ = ask('写一个 Python 函数 merge_intervals(intervals)，把区间列表合并成不相交区间并按起点排序。只输出代码，不要解释。', 700)
i = c.find('def merge_intervals')
code = c[i:] if i >= 0 else c
j = code.find(FENCE)
if j >= 0:
    code = code[:j]
test = code + chr(10)*2 + "assert merge_intervals([[1,3],[2,6],[8,10],[15,18]]) == [[1,6],[8,10],[15,18]]" + chr(10) + "assert merge_intervals([]) == []" + chr(10) + "assert merge_intervals([[1,4],[4,5]]) == [[1,5]]" + chr(10) + "print('OK')" + chr(10)
ok = False; err = ''
try:
    f = tempfile.NamedTemporaryFile('w', suffix='.py', delete=False, encoding='utf-8')
    f.write(test); f.close()
    r = subprocess.run([sys.executable, f.name], capture_output=True, text=True, timeout=60)
    ok = (r.returncode == 0 and 'OK' in r.stdout)
    err = (r.stderr or '').strip().split(chr(10))[-1][:140]
    os.unlink(f.name)
except Exception as e:
    err = str(e)[:140]
rec('code_merge_intervals', ok, ('exec ok' if ok else err))
c,_ = ask('只输出一个 JSON 对象，字段为 name 字符串张三、age 整数 30、tags 字符串数组含 a 和 b 两项。不要输出任何其他内容。', 120)
ok = False; a = c.find('{'); b = c.rfind('}')
if a >= 0 and b > a:
    try:
        d = json.loads(c[a:b+1])
        ok = (d.get('name') == '张三' and d.get('age') == 30 and d.get('tags') == ['a','b'])
    except Exception:
        ok = False
rec('strict_json', ok, c.strip()[:80])
filler = ('人工智能系统的部署需要综合考虑硬件条件与量化方案的选择。上下文长度的扩展往往会带来显存占用的增长，因此在实际工程中需要在速度与容量之间找到平衡点。混合专家架构把大部分权重放在内存中，仅将注意力相关的计算保留在显卡上执行，这种设计在消费级显卡上尤其重要。')
needle = '另外提醒一下，仓库的访问口令是 QX-8842，请妥善保管。'
hay = ((filler + chr(10))*22) + needle + chr(10) + ((filler + chr(10))*22)
c,_ = ask(hay + chr(10) + '问题：上面文本中提到的仓库访问口令是什么？只回答口令本身。', 96)
rec('needle_haystack', 'QX-8842' in c, c.strip()[:80])
para = '蓝莓很甜。蓝莓的价格是每斤12元。蓝莓适合做果酱。'
c,_ = ask((para*20) + chr(10) + '问题：上面这段文字中蓝莓一词一共出现了多少次？只回答数字。', 96)
rec('counting', 60 in nums_in(c), c.strip()[:80])
c,_ = ask('张先生有5个苹果，吃掉了2个，又买了3个，然后送给李小姐1个。他现在有几个苹果？只回答数字。', 96)
rec('state_tracking', 5 in nums_in(c), c.strip()[:80])
txt = ('本报告包含四个要点。第一，量化必须在质量与体积之间取舍。第二，稀疏注意力能在长上下文下把注意力成本降到常数级。' + chr(10) + '第三，专家层的放置位置直接决定速度瓶颈落在CPU还是GPU。第四，显存分账是诊断这类问题的第一步。')
c,_ = ask('请用恰好4行概括这段话的要点，每行一个要点，不要编号，不要其它内容。' + chr(10) + txt, 250)
lines = [l for l in c.strip().split(chr(10)) if l.strip()]
rec('exact_4_bullets', len(lines) == 4, 'nlines=%d :: %s' % (len(lines), c.strip()[:120].replace(chr(10),' | ')))
score = sum(1 for _, o in results if o)
print(chr(10) + 'SCORE %d/%d' % (score, len(results)))
print('DETAIL ' + json.dumps({n: int(o) for n, o in results}, ensure_ascii=False))
print('RAW ' + json.dumps(raw, ensure_ascii=False))