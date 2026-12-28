"""Deterministic learning helpers for the optional server deployment.

Mirrors the Flutter services (learning_profile, grammar_correction,
vocabulary_store, fluency_analytics) without any LLM calls: parsing,
classification, SM-2-lite scheduling and metric aggregation are pure
functions so both clients share the same rules. No audio is stored, no
secrets are logged.
"""
import re

_CORRECTION_RE = re.compile(
    r"\(By the way\s*[—–-]\s*we say\s*'(.*?)'\s*,\s*not\s*'(.*?)'\.?\)",
    re.IGNORECASE)

_ARTICLES = {"a", "an", "the"}
_PREPS = {"in", "on", "at", "to", "for", "of", "with", "from", "about", "into"}
_TENSE = {"was", "were", "is", "are", "went", "go", "gone", "did", "done",
          "have", "has", "had", "will", "would"}
_AGREE = {"he", "she", "they", "we", "i", "it", "has", "have", "is", "are",
          "was", "were", "goes", "go", "does", "do"}

_EXPLANATIONS = {
    "past-tense": 'After "didn\'t," use the base form of the verb.',
    "preposition": "This verb pairs with a different preposition in natural English.",
    "article": "Check whether this noun needs a, an, the, or no article.",
    "tense": "Keep the verb tense consistent with the time you mean.",
    "agreement": "The subject and verb must agree in number and person.",
    "word-choice": "A more natural word fits this context better.",
    "grammar": "Compare the two versions and note what changed.",
}


def parse_correction_suffix(reply: str) -> dict | None:
    """Extract the canonical correction suffix. None when absent — never invented."""
    if not reply:
        return None
    m = _CORRECTION_RE.search(reply)
    if not m:
        return None
    correct, wrong = m.group(1).strip(), m.group(2).strip()
    if not correct or not wrong:
        return None
    category = classify_error(wrong, correct)
    return {
        "original": wrong,
        "corrected": correct,
        "category": category,
        "explanation": _EXPLANATIONS.get(category, _EXPLANATIONS["grammar"]),
        "confidence": 0.7,
    }


def classify_error(wrong: str, correct: str) -> str:
    w, c = wrong.lower(), correct.lower()
    if re.search(r"\bdidn'?t\s+\w+ed\b", w):
        return "past-tense"
    wm = re.search(r"didn'?t\s+(\w+)", w)
    cm = re.search(r"didn'?t\s+(\w+)", c)
    if wm and cm and wm.group(1) != cm.group(1):
        return "past-tense"
    if re.search(r"\binterested\s+to\b", w) and re.search(r"\binterested\s+in\b", c):
        return "preposition"
    ws, cs = set(w.split()), set(c.split())
    if (ws - cs) & _ARTICLES or (cs - ws) & _ARTICLES:
        return "article"
    if (ws - cs) & _PREPS or (cs - ws) & _PREPS:
        return "preposition"
    if (ws - cs) & _TENSE or (cs - ws) & _TENSE:
        return "tense"
    if (ws - cs) & _AGREE or (cs - ws) & _AGREE:
        return "agreement"
    if abs(len(w) - len(c)) > 3:
        return "word-choice"
    return "grammar"


def sm2_review(ease: float, repetitions: int, interval: int, grade: int) -> dict:
    """One SM-2-lite step. grade 0..5 (>=3 = recalled). Pure function."""
    g = max(0, min(5, grade))
    ease = min(3.0, max(1.3, ease + (0.1 - (5 - g) * (0.08 + (5 - g) * 0.02))))
    if g < 3:
        repetitions, interval = 0, 1
    else:
        repetitions += 1
        if repetitions == 1:
            interval = 1
        elif repetitions == 2:
            interval = 6
        else:
            interval = min(365, max(1, round(interval * ease)))
    if repetitions >= 4 and ease >= 2.2:
        status = "mastered"
    elif repetitions >= 1:
        status = "reviewing"
    else:
        status = "learning"
    return {"ease": ease, "repetitions": repetitions,
            "interval_days": interval, "status": status}


def summarize_sessions(sessions: list[dict]) -> dict:
    """Aggregate measured session stats. Missing words -> null rate, never faked."""
    words = sum(max(0, int(s.get("user_words", 0))) for s in sessions)
    corrections = sum(max(0, int(s.get("corrections", 0))) for s in sessions)
    utterances = sum(max(0, int(s.get("utterances", 0))) for s in sessions)
    rate = (corrections / words * 100) if words else None
    return {"sessions": len(sessions), "words": words,
            "corrections": corrections, "utterances": utterances,
            "errors_per_100": rate}


def next_objective(error_counts: dict, goals: list,
                   outcomes: dict, skills_due: list) -> str:
    """Deterministic planner priority: frequent errors, then goals, then review."""
    if error_counts:
        top = max(error_counts.items(), key=lambda kv: kv[1])
        if top[1] >= 2:
            return f"grammar:{top[0]}"
    for g in goals:
        if outcomes.get(g, 0) < 3:
            return g
    if skills_due:
        return f"review:{skills_due[0]}"
    return "conversation:a1"


_STOP = {"the", "a", "an", "it", "is", "are", "was", "were", "i", "you", "we",
        "they", "he", "she", "and", "or", "but", "so", "very", "really",
        "just", "like", "yeah", "ok", "okay", "hmm", "uh", "um"}


def normalize_term(s: str) -> str:
    return re.sub(r"\s+", " ", s.strip().lower())


def is_worth_saving(term: str, existing: set) -> bool:
    t = normalize_term(term)
    if not t or len(t) > 60 or t in existing or t in _STOP:
        return False
    return not re.fullmatch(r"[a-z]", t)
