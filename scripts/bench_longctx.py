# -*- coding: utf-8 -*-
# Long-context decode benchmark: fills the context with a big filler prompt, then measures decode.
import json, sys, time, urllib.request

URL = "http://127.0.0.1:8080/v1/chat/completions"
SENT = "The quick brown fox jumps over the lazy dog near the riverbank. "
BLOCK = SENT * 30          # ~2040 chars, ~420 tokens
maxtok = int(sys.argv[1]) if len(sys.argv) > 1 else 256
reps = int(sys.argv[2]) if len(sys.argv) > 2 else 16
rounds = int(sys.argv[3]) if len(sys.argv) > 3 else 1

msg = ("[bench] " + BLOCK * reps +
       "\nNow count from 1 to 300 in decimal order, separated by commas, on one line. "
       "Do not stop until you reach 300.")

for it in range(rounds):
    body = {"model": "qwen4-35b", "messages": [{"role": "user", "content": msg}],
            "max_tokens": maxtok, "temperature": 0.0, "cache_prompt": False,
            "chat_template_kwargs": {"enable_thinking": False}}
    req = urllib.request.Request(URL, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=7200) as r:
        d = json.load(r)
    wall = time.time() - t0
    t = d.get("timings", {})
    print("round=%d prompt=%d prefill=%.1f decode=%.2f gen=%d wall=%.1f" % (
        it, t.get("prompt_n", 0), t.get("prompt_per_second", 0.0),
        t.get("predicted_per_second", 0.0), t.get("predicted_n", 0), wall))
    sys.stdout.flush()
