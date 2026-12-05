import json, urllib.request, time, sys
URL = "http://127.0.0.1:8080/v1/chat/completions"
def ask(prompt, maxtok=512, tools=None):
    body = {"messages":[{"role":"user","content":prompt}], "max_tokens": maxtok, "temperature": 0.0,
            "cache_prompt": False}
    if tools: body["tools"] = tools
    req = urllib.request.Request(URL, data=json.dumps(body).encode(), headers={"Content-Type":"application/json"})
    t0=time.time()
    with urllib.request.urlopen(req, timeout=1800) as r: d=json.load(r)
    m = d["choices"][0]["message"]
    tc = (m.get("tool_calls") or [])
    txt = m.get("content") or ""
    if not txt.strip():
        txt = m.get("reasoning_content") or m.get("reasoning") or ""
    return txt, tc, time.time()-t0

print("=== 1. 中文常识/推理 ===")
c,tc,el = ask("小明有5个苹果，给了小红2个，又买了3个，现在有几个？请只回答数字。")
print("  ->", (c or "").strip()[:120], "| %.1fs" % el)

print("=== 2. 数学 ===")
c,tc,el = ask("计算 9.11 和 9.9 谁大？只回答结论和理由，一句话。")
print("  ->", (c or "").strip()[:200], "| %.1fs" % el)
c,tc,el = ask("求 17*23 - 58，回答最终数字。")
print("  ->", (c or "").strip()[:120], "| %.1fs" % el)

print("=== 3. 工具调用 ===")
tools = [{"type":"function","function":{"name":"get_weather","description":"查询城市天气",
          "parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}}}]
c,tc,el = ask("杭州今天天气怎么样？", tools=tools)
print("  tool_calls:", json.dumps(tc, ensure_ascii=False)[:220])
if not tc: print("  content:", (c or "").strip()[:200])

print("=== 4. 代码能力 ===")
c,tc,el = ask("写一个 Python 函数 is_palindrome(s: str) -> bool 判断回文，只输出代码。", maxtok=400)
print("  ->", (c or "").strip()[:500])

print("=== 5. 指令遵循/格式 ===")
c,tc,el = ask("只输出一个 JSON 对象，键为 name，值为 张三，不要输出其他任何内容。", maxtok=60)
print("  ->", (c or "").strip()[:200])

print("=== 6. 长文摘要 ===")
para = "本地大模型的部署一直是硬件与显存之间的平衡问题。量化技术让三十B级别的模型第一次有机会进入消费级显卡，但上下文长度与计算精度之间的取舍仍然存在。混合专家架构把权重放在内存里，把注意力留给显卡，这是小显卡跑大模型的主流做法。"
c,tc,el = ask("请用三点概括这段话的要点，每点一行：\n" + para*3, maxtok=300)
print("  ->", (c or "").strip()[:400], "| %.1fs" % el)
