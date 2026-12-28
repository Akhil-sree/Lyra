"""Tiny in-memory per-IP sliding-window rate limiter.

No Redis by design (single-instance gateway). Behind multiple replicas this
is per-instance — documented, acceptable for v1.
"""
import time
from collections import deque

# ponytail: single global dict; LRU/reset per-account limits if multi-user auth lands
_buckets: dict[str, deque[float]] = {}
_MAX_BUCKETS = 10000


def allowed(key: str, limit: int, window_s: float = 60.0) -> bool:
    now = time.monotonic()
    q = _buckets.get(key)
    if q is None:
        if len(_buckets) >= _MAX_BUCKETS:
            _buckets.clear()
        q = deque()
        _buckets[key] = q
    while q and now - q[0] > window_s:
        q.popleft()
    if len(q) >= limit:
        return False
    q.append(now)
    return True
