"""Rough token count estimator for usage/cost analytics.

Not exact — the real DGX model has its own tokenizer. This is a cheap
approximation good enough for trending: ASCII at ~4 chars/token (the common
English rule of thumb), CJK and other non-ASCII at ~1 char/token.
"""


def estimate_tokens(text: str) -> int:
    if not text:
        return 0
    ascii_chars = sum(1 for c in text if ord(c) < 128)
    other_chars = len(text) - ascii_chars
    return max(1, (ascii_chars // 4) + other_chars)
