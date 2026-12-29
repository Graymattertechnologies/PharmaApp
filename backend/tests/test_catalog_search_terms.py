"""Search boxes match every word, ignoring hyphens, dots and word order."""

from app.core.search import matches_search, search_words, sql_search
from app.modules.catalog.service import _filters


def test_search_words_split_on_spaces_and_punctuation():
    assert search_words("Meftal-Forte") == ["meftal", "forte"]
    assert search_words("meftal  forte") == ["meftal", "forte"]
    assert search_words("Dolo.650") == ["dolo", "650"]
    assert search_words("TKT-1001") == ["tkt", "1001"]
    assert search_words("--") == []
    assert search_words(None) == []


def test_matches_search_needs_every_word_in_any_field():
    assert matches_search("meftal forte", "Meftal-Forte Tablet")
    assert matches_search("forte meftal", "Meftal-Forte Tablet")
    assert matches_search("ravi 98765", "Ravi Kumar", "+91 98765 43210")
    assert not matches_search("meftal spas", "Meftal-Forte Tablet")
    assert matches_search("", "anything")
    assert matches_search("x", None, "X-ray") is True


def test_sql_search_adds_one_value_per_word():
    args: list = ["store"]
    sql = sql_search("meftal forte", ["name", "phone"], args)
    assert args == ["store", "%meftal%", "%forte%"]
    assert sql == "((name ILIKE $2 OR phone ILIKE $2) AND (name ILIKE $3 OR phone ILIKE $3))"
    assert sql_search("  ", ["name"], []) == "TRUE"


def test_catalog_filters_require_each_word():
    args: list = []
    where = _filters(None, "meftal forte", False, args)
    assert args == ["%meftal%", "%forte%"]
    assert where.count("c.name ILIKE") == 2


def test_catalog_symbols_only_search_still_works():
    args: list = []
    _filters(None, "--", False, args)
    assert args == ["%--%"]


def test_catalog_barcode_search_stays_exact():
    args: list = []
    where = _filters(None, "8901234567890", False, args)
    assert args == ["8901234567890"]
    assert "c.barcode =" in where
