"""Match supplier bill lines to medicines in the master catalogue.

A bill line such as ``GLYCOMET 850mgTab 58 30049099 US`` carries a tax code
(30049099), a pack or row number (58) and a maker short-code (US) around the
real product. This module cleans the line, looks up likely products in
``catalog_items`` with one indexed query, and ranks them.

The result is a suggestion for the review screen, never an automatic rename:
when two products are close (for example Glycomet 850 and Glycomet 850 SR) the
owner has to choose.
"""

from __future__ import annotations

import logging
import re
from typing import Any, Iterable

from app.modules.inventory.service import _FORM_WORDS, _bill_form, _bill_tokens

logger = logging.getLogger(__name__)

MAX_LINES = 100
MAX_SUGGESTIONS = 3
PER_PREFIX_LIMIT = 300
# Below this the name is too unlike the bill line to be offered at all.
MIN_SCORE = 8.0
# The best product is pre-selected only when it beats the next one by this much.
AUTO_SELECT_GAP = 4.0

_HSN = re.compile(r"(?<![\d.])\d{6,8}(?![\d.])")
# Pack counts such as "20S" or "10'S" (strips per box), not a strength.
_PACK_COUNT = re.compile(r"(?i)\b\d+\s*'?S\b")
_GLUED_UNIT = re.compile(r"(?i)(\d)(mg|mcg|ml|gm|g|iu)(?=[a-z])")
# Words that turn one product into a different one with the same brand and
# strength. A runner-up that differs only by these is never auto-rejected.
_VARIANT_WORDS = frozenset(
    {"SR", "XR", "ER", "CR", "MR", "OD", "DS", "LA", "XL", "PR", "FORTE", "PLUS", "TRIO", "DUO", "MAX"}
)


# Words that are never a brand on a single bill line. (The whole-page OCR stop
# list is not used: it drops real brands such as PAN, which there means a tax id.)
_LINE_STOP_WORDS = frozenset(
    {"BATCH", "EXP", "FREE", "HSN", "MFG", "MFR", "MRP", "QTY", "RATE", "SCH", "PACK", "STRIP", "STRIPS", "BOX"}
)


def _brand(tokens: list[str]) -> str:
    return next(
        (
            t
            for t in tokens
            if t.isalpha() and len(t) > 2 and t not in _LINE_STOP_WORDS and t.rstrip(".") not in _FORM_WORDS
        ),
        "",
    )


def _score(name: str, line_tokens: set[str], line_form: str) -> float:
    """How well one catalogue name fits one cleaned bill line.

    The catalogue name's brand must be on the line; then shared words and
    strengths add, a different dosage form or unexplained extra words subtract.
    """
    raw = _bill_tokens(name)
    brand = _brand(raw)
    if not brand or brand not in line_tokens:
        return 0.0
    canonical = {_FORM_WORDS.get(t.rstrip("."), t) for t in raw}
    overlap = canonical & line_tokens
    score = len(overlap) * 5.0
    if len(brand) >= 5:
        score += 5.0
    if canonical <= line_tokens:
        score += 4.0
    score += 2.0 * len(_numbers(overlap))
    # A strength in the catalogue name that the bill does not show is a
    # different product (Dolo 500 vs Dolo 650).
    score -= 3.0 * len(_numbers(canonical) - line_tokens)
    name_form = _bill_form(list(canonical))
    if name_form and line_form:
        score += 3.0 if name_form == line_form else -4.0
    # Words in the name that the bill does not show (AM in Telma-AM H) usually
    # mean a different combination, so they cost almost as much as a match earns.
    extra = [
        t for t in canonical - line_tokens if t.isalpha() and len(t) > 1 and t not in _FORM_WORDS.values()
    ]
    return score - 3.0 * len(extra)


def clean_bill_name(raw: str) -> str:
    """Drop the tax code and split glued units: ``850mgTab`` -> ``850mg Tab``."""
    text = _HSN.sub(" ", raw or "")
    text = _PACK_COUNT.sub(" ", text)
    text = _GLUED_UNIT.sub(r"\1\2 ", text)
    return re.sub(r"\s+", " ", text).strip()


def _normalise(text: str) -> str:
    """Separate digits from letters so ``850MG`` and ``850`` share a token."""
    text = re.sub(r"(\d)([A-Za-z])", r"\1 \2", text)
    return re.sub(r"([A-Za-z])(\d)", r"\1 \2", text)


def _line_tokens(line: str) -> set[str]:
    return {_FORM_WORDS.get(token.rstrip("."), token) for token in _bill_tokens(line)}


def _prefixes(cleaned: str) -> list[str]:
    """Catalogue name prefixes worth looking up for one bill line."""
    tokens = re.findall(r"[A-Za-z0-9.]+", _normalise(cleaned).upper())
    for index, word in enumerate(tokens):
        if len(word) < 3 or not word.isalpha() or word in _LINE_STOP_WORDS or word in _FORM_WORDS:
            continue
        found = [word]
        # A common brand (PAN has 1,600+ products) is narrowed by the word or
        # strength after it: "pan 40", "met xl", "glycomet 850".
        if index + 1 < len(tokens) and tokens[index + 1] not in _FORM_WORDS:
            nxt = tokens[index + 1]
            found += [f"{word} {nxt}", f"{word}-{nxt}"]
        return found
    return []


def _numbers(tokens: Iterable[str]) -> set[str]:
    return {t for t in tokens if any(c.isdigit() for c in t)}


def _is_variant(best: str, other: str) -> bool:
    """True when ``other`` is the same brand and strength with a variant word."""
    a, b = set(_bill_tokens(_normalise(best))), set(_bill_tokens(_normalise(other)))
    if not a or not b or _numbers(a) != _numbers(b):
        return False
    return bool((a ^ b) & _VARIANT_WORDS)


def rank_candidates(raw: str, candidates: list[dict[str, Any]]) -> dict[str, Any]:
    """Rank catalogue rows for one bill line and decide whether to pre-select."""
    cleaned = clean_bill_name(raw)
    line = _normalise(cleaned)
    tokens = _line_tokens(line)
    form = _bill_form(list(tokens))
    scored: list[tuple[float, dict[str, Any]]] = []
    for row in candidates:
        name = str(row.get("name") or "").strip()
        if not name:
            continue
        score = _score(_normalise(name), tokens, form)
        if score >= MIN_SCORE:
            scored.append((score, row))
    # Equal scores: prefer the shorter, plainer name.
    scored.sort(key=lambda pair: (-pair[0], len(str(pair[1].get("name")))))
    # The catalogue lists some products twice (different packs): show a name once.
    top: list[tuple[float, dict[str, Any]]] = []
    seen: set[str] = set()
    for score, row in scored:
        key = str(row.get("name")).strip().lower()
        if key not in seen:
            seen.add(key)
            top.append((score, row))
        if len(top) == MAX_SUGGESTIONS:
            break
    auto = False
    if top:
        best_score, best = top[0]
        runner = top[1] if len(top) > 1 else None
        # The bill must show the product's strength; "Eterna MD" alone does
        # not say whether it is the 4 mg or another strength.
        strength_on_bill = _numbers(_bill_tokens(_normalise(str(best["name"])))) <= tokens
        # Any listed SR/XR/... form of the same brand and strength means the
        # bill text cannot tell them apart, however far behind it scores.
        has_variant = any(_is_variant(str(best["name"]), str(row["name"])) for _, row in top[1:])
        auto = (
            strength_on_bill
            and not has_variant
            and (runner is None or best_score - runner[0] >= AUTO_SELECT_GAP)
        )
    return {
        "input": raw,
        "cleaned": cleaned,
        "autoSelect": auto,
        "suggestions": [
            {
                "id": str(row.get("id") or ""),
                "name": str(row.get("name") or ""),
                "manufacturer": row.get("manufacturer") or "",
                "composition": row.get("composition") or "",
                "pack": row.get("pack") or "",
                "score": round(score, 1),
            }
            for score, row in top
        ],
    }


async def fetch_candidates(pool: Any, prefixes: list[str]) -> list[dict[str, Any]]:
    """One indexed lookup for every prefix (``lower(name) LIKE 'glycomet%'``).

    Each prefix gets its own ``LIKE`` instead of ``LIKE ANY`` because PostgreSQL only uses
    the ``text_pattern_ops`` index for a plain ``LIKE $n``; on the 250k-row
    catalogue that is a few milliseconds instead of a full scan.
    """
    unique = list(dict.fromkeys(p.lower() for p in prefixes if p))[:200]
    if not unique:
        return []
    patterns = [re.sub(r"([%_\\])", r"\\\1", p) + "%" for p in unique]
    # One sub-query per prefix, each with its own limit, so a common brand
    # cannot crowd out the others. Each uses the text_pattern_ops index.
    parts = [
        f"""(SELECT id, name, manufacturer, composition, pack FROM catalog_items
             WHERE active = TRUE AND lower(name) LIKE ${i + 1} LIMIT {PER_PREFIX_LIMIT})"""
        for i in range(len(patterns))
    ]
    rows = await pool.fetch(" UNION ALL ".join(parts), *patterns)
    return [dict(row) for row in rows]


async def match_bill_lines(pool: Any, names: list[str]) -> list[dict[str, Any]]:
    """Suggest catalogue medicines for each bill line, in the same order."""
    names = [str(n or "") for n in names[:MAX_LINES]]
    per_line = [_prefixes(clean_bill_name(n)) for n in names]
    try:
        rows = await fetch_candidates(pool, [p for ps in per_line for p in ps])
    except Exception:
        logger.exception("catalogue lookup for bill lines failed")
        rows = []
    results = []
    for name, prefixes in zip(names, per_line):
        wanted = [p.lower() for p in prefixes]
        # The prefixes overlap ("glycomet" and "glycomet 850"): keep each row once.
        mine = list(
            {
                str(r.get("id")): r
                for r in rows
                if any(str(r.get("name") or "").lower().startswith(p) for p in wanted)
            }.values()
        )
        results.append(rank_candidates(name, mine))
    return results
