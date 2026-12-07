"""Limitador de tasa de ventana deslizante en memoria, por IP (sin dependencias)."""

import math
import threading
import time
from collections import defaultdict, deque

from fastapi import HTTPException, Request, status

from backend.config import get_settings


class SlidingWindowRateLimiter:
    def __init__(self) -> None:
        self._hits: dict[tuple[str, str], deque[float]] = defaultdict(deque)
        self._windows: dict[tuple[str, str], float] = {}
        self._lock = threading.Lock()

    def check(
        self, key: str, scope: str, max_requests: int, window_seconds: float
    ) -> tuple[bool, int]:
        """Devuelve (permitido, retry_after_segundos)."""
        now = time.monotonic()
        with self._lock:
            if len(self._hits) > 1000:
                stale_keys = [
                    k
                    for k, q in self._hits.items()
                    if not q or q[-1] <= now - self._windows.get(k, window_seconds)
                ]
                for k in stale_keys:
                    del self._hits[k]
                    self._windows.pop(k, None)
            bucket = (scope, key)
            self._windows[bucket] = window_seconds
            hits = self._hits[bucket]
            cutoff = now - window_seconds
            while hits and hits[0] <= cutoff:
                hits.popleft()
            if len(hits) >= max_requests:
                retry = max(1, math.ceil(hits[0] + window_seconds - now))
                return False, retry
            hits.append(now)
            return True, 0

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()
            self._windows.clear()


limiter = SlidingWindowRateLimiter()


def reset() -> None:
    limiter.reset()


def rate_limit_dependency(max_requests: int, window_seconds: int, scope: str):
    async def _dependency(request: Request) -> None:
        if not get_settings().RATE_LIMIT_ENABLED:
            return
        ip = request.client.host if request.client else "unknown"
        allowed, retry_after = limiter.check(ip, scope, max_requests, window_seconds)
        if not allowed:
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="Demasiadas solicitudes. Intente nuevamente más tarde.",
                headers={"Retry-After": str(retry_after)},
            )

    return _dependency
