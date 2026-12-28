"""Learning endpoints: deterministic parsing/scheduling/aggregation, no LLM."""
from fastapi.testclient import TestClient

from app.main import create_app

client = TestClient(create_app())


def test_parse_correction_found():
    r = client.post("/api/v1/learning/correction/parse", json={
        "reply": "Nice! (By the way — we say 'I didn't go', not 'I didn't went.')"})
    assert r.status_code == 200
    body = r.json()
    assert body["found"] is True
    assert body["corrected"] == "I didn't go"
    assert body["category"] == "past-tense"


def test_parse_correction_absent():
    r = client.post("/api/v1/learning/correction/parse", json={
        "reply": "Tell me more about your weekend!"})
    assert r.status_code == 200
    assert r.json()["found"] is False


def test_parse_correction_rejects_empty():
    r = client.post("/api/v1/learning/correction/parse", json={"reply": ""})
    assert r.status_code == 422


def test_vocab_review_recalled():
    r = client.post("/api/v1/learning/vocab/review", json={
        "ease": 2.5, "repetitions": 2, "interval_days": 6, "grade": 4})
    assert r.status_code == 200
    body = r.json()
    assert body["repetitions"] == 3
    assert body["interval_days"] > 6
    assert body["status"] in ("reviewing", "mastered")


def test_vocab_review_forgotten_resets():
    r = client.post("/api/v1/learning/vocab/review", json={
        "ease": 2.5, "repetitions": 3, "interval_days": 12, "grade": 1})
    assert r.status_code == 200
    body = r.json()
    assert body["repetitions"] == 0
    assert body["interval_days"] == 1
    assert body["status"] == "learning"


def test_vocab_review_rejects_bad_grade():
    r = client.post("/api/v1/learning/vocab/review", json={
        "ease": 2.5, "repetitions": 0, "interval_days": 0, "grade": 9})
    assert r.status_code == 422


def test_analytics_summary_rate():
    r = client.post("/api/v1/learning/analytics/summary", json={"sessions": [
        {"user_words": 100, "corrections": 4, "utterances": 10},
        {"user_words": 100, "corrections": 2, "utterances": 8}]})
    assert r.status_code == 200
    body = r.json()
    assert body["sessions"] == 2
    assert body["words"] == 200
    assert body["errors_per_100"] == 3.0


def test_analytics_summary_no_words_null():
    r = client.post("/api/v1/learning/analytics/summary", json={"sessions": [
        {"user_words": 0, "corrections": 0, "utterances": 0}]})
    assert r.status_code == 200
    assert r.json()["errors_per_100"] is None


def test_learning_units():
    from app.learning import (classify_error, is_worth_saving,
                              next_objective, sm2_review)
    assert classify_error("I didn't went", "I didn't go") == "past-tense"
    assert classify_error("interested to learn",
                           "interested in learning") == "preposition"
    assert is_worth_saving("accommodate", set()) is True
    assert is_worth_saving("the", set()) is False
    assert is_worth_saving("Accommodate", {"accommodate"}) is False
    assert next_objective({"tense": 3}, ["interviews"], {}, []) == "grammar:tense"
    assert next_objective({}, ["interviews"], {}, []) == "interviews"
    step = sm2_review(2.5, 0, 0, 4)
    assert step["repetitions"] == 1 and step["interval_days"] == 1
