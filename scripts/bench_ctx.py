import json, sys, time, urllib.request
URL = "http://127.0.0.1:8080/v1/chat/completions"
PARA = ("本地大模型的部署一直是硬件与显存之间的平衡问题。量化技术让三十B级别的模型第一次有机会进入消费级显卡，"
        "但上下文长度与计算精度之间的取舍仍然存在。混合专家架构把权重放在内存里，把注意力留给显卡，"
        "这是小显卡跑大模型的主流做法。")
reps = int(sys.argv[1]) if len(sys.argv) > 1 else 1700
nonce = str(int(time.time()))
msg = f"[{nonce}]" + PARA * reps + "\n用一句话总结上面这段话。"
body = {"messages": [{"role":"user","content": msg}], "max_tokens": 64, "temperature": 0.0,
        "cache_prompt": False, "chat_template_kwargs": {"reasoning_effort": "low"}}
req = urllib.request.Request(URL, data=json.dumps(body).encode(), headers={"Content-Type":"application/json"})
t0 = time.time()
with urllib.request.urlopen(req, timeout=7200) as r: d = json.load(r)
wall = time.time() - t0
t = d["timings"]
print(f"prompt {t['prompt_n']:7d} tok | prefill {t['prompt_per_second']:7.1f} t/s | "
      f"decode {t['predicted_per_second']:5.2f} t/s | wall {wall:7.1f}s")
print("reply:", (d["choices"][0]["message"].get("content") or "")[:120].replace("\n"," "))