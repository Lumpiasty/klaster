"""Retry transient RouterOS API-SSL connection failures.

The community.routeros modules open a fresh librouteros connection (and login)
for every task. RouterOS occasionally aborts those TLS connections with
SSLV3_ALERT_BAD_RECORD_MAC / record layer errors; reconnecting succeeds.

The routeros playbook puts this directory on PYTHONPATH so Python imports this
module in each module process before community.routeros imports librouteros.
"""

from __future__ import annotations

import os
import ssl
import time

_RETRYABLE_MARKERS = (
    "SSLV3_ALERT_BAD_RECORD_MAC",
    "BAD_RECORD_MAC",
    "RECORD_LAYER_FAILURE",
    "record layer failure",
    "EOF occurred in violation of protocol",
)


def _patch_librouteros() -> None:
    try:
        import librouteros
    except Exception:
        # librouteros is only needed by the RouterOS API modules. Do not break
        # unrelated Python tooling that happens to inherit PYTHONPATH.
        return

    original_connect = getattr(librouteros, "connect", None)
    if original_connect is None or getattr(original_connect, "_klaster_retry_wrapped", False):
        return

    attempts = max(1, int(os.environ.get("ROUTEROS_CONNECT_RETRIES", "6")))
    base_delay = max(0.0, float(os.environ.get("ROUTEROS_CONNECT_RETRY_DELAY", "1")))

    def _is_retryable(exc: BaseException) -> bool:
        if isinstance(exc, ssl.SSLError):
            return True
        message = str(exc)
        return any(marker in message for marker in _RETRYABLE_MARKERS)

    def connect_with_retry(*args, **kwargs):
        for attempt in range(1, attempts + 1):
            try:
                return original_connect(*args, **kwargs)
            except Exception as exc:
                if attempt >= attempts or not _is_retryable(exc):
                    raise
                delay = min(base_delay * (2 ** (attempt - 1)), 8.0)
                if delay:
                    time.sleep(delay)
        raise AssertionError("unreachable")  # pragma: no cover

    connect_with_retry.__name__ = getattr(original_connect, "__name__", "connect")
    connect_with_retry.__doc__ = getattr(original_connect, "__doc__", None)
    connect_with_retry._klaster_retry_wrapped = True  # type: ignore[attr-defined]
    librouteros.connect = connect_with_retry


_patch_librouteros()
