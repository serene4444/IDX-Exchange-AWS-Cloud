"""Week 11: put load on the Fargate task so the CPU alarm fires.

The handbook says to reuse Week 6's stress command, but there's no SSH into a Fargate
task. Instead, hammer the API from outside: every /properties request re-reads the CSV.

Usage: python week-11/load.py <task-public-ip> [seconds=300] [threads=20]
Get the IP from week-09/task-ip.sh.
"""
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ip = sys.argv[1]
seconds = int(sys.argv[2]) if len(sys.argv) > 2 else 300
threads = int(sys.argv[3]) if len(sys.argv) > 3 else 20
url = f"http://{ip}:8080/properties"
end = time.time() + seconds

# Ignore any Windows system proxy (see errata #7): talk to the task directly.
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def worker(_):
    ok = errors = 0
    while time.time() < end:
        try:
            opener.open(url, timeout=5).read()
            ok += 1
        except Exception:
            errors += 1
    return ok, errors


print(f"{threads} threads -> {url} for {seconds}s (Ctrl+C to stop early)")
with ThreadPoolExecutor(threads) as pool:
    results = list(pool.map(worker, range(threads)))
ok = sum(r[0] for r in results)
errors = sum(r[1] for r in results)
print(f"{ok} ok, {errors} errors, ~{ok / seconds:.0f} req/s")
