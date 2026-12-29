"""Word-by-word search used by every search box.

A search matches when each of its words appears somewhere in the record, so
"meftal forte" finds "Meftal-Forte", "dolo 650" finds "Dolo-650 Tablet" and
"ravi 98765" finds Ravi Kumar, 98765 43210. Spaces, hyphens, dots and word
order no longer matter.
"""

from __future__ import annotations

import re
from typing import Any, Iterable

_WORD = re.compile(r"[^\W_]+")


def search_words(text: str | None) -> list[str]:
    """The letter-and-digit words of a search, lower-cased."""
    return _WORD.findall((text or "").lower())


def matches_search(search: str | None, *fields: Any) -> bool:
    """True when every word of ``search`` appears in one of ``fields``."""
    words = search_words(search)
    if not words:
        return True
    haystack = " ".join(str(f) for f in fields if f is not None).lower()
    return all(word in haystack for word in words)


def sql_search(search: str | None, columns: Iterable[str], args: list[Any]) -> str:
    """SQL that requires every word of ``search`` in one of ``columns``.

    Adds one ``%word%`` value to ``args`` per word and returns a condition
    with matching ``$n`` placeholders; ``TRUE`` when there is nothing to find.
    """
    columns = list(columns)
    parts = []
    for word in search_words(search):
        args.append(f"%{word}%")
        n = f"${len(args)}"
        parts.append("(" + " OR ".join(f"{col} ILIKE {n}" for col in columns) + ")")
    return "(" + " AND ".join(parts) + ")" if parts else "TRUE"
