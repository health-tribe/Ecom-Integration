#!/usr/bin/env python3
"""Audits V1.0 synthetic dataset for exact duplicates and template repetition."""
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
TEXT_DIR = ROOT / "fixtures" / "text"


def skeleton(text: str) -> str:
    s = text.lower()
    s = re.sub(r"\bht-\d{8}-[a-z0-9]+\b", "<ORD>", s)
    s = re.sub(r"\bht-[0-9a-f]{6,10}\b", "<TKT>", s)
    s = re.sub(r"\b(pay|rfnd)_[a-z0-9]+\b", "<PAYREF>", s)
    s = re.sub(r"\b\d{6,}\b", "<NUM>", s)
    s = re.sub(r"\bht_err_\d+\b", "<ERR>", s)
    s = re.sub(r"\berr_net_\d+\b", "<ERR>", s)
    s = re.sub(r"\bship-\d+\b", "<SHIP>", s)
    s = re.sub(r"\b(b26|bh)\d+\b", "<BATCH>", s)
    s = re.sub(r"\binv-\d+-\d+\b", "<INV>", s)
    s = re.sub(r"\bawb\d+\b", "<AWB>", s)
    s = re.sub(r"\bht-whey-\d+\b", "<SKU>", s)
    return re.sub(r"\s+", " ", s).strip()


for fname in [
    "english_messages.json",
    "hindi_messages.json",
    "hinglish_messages.json",
    "ambiguous_negated_multi_messages.json",
    "adversarial_privacy_cases.json",
]:
    rows = json.loads((TEXT_DIR / fname).read_text())
    texts = [r["input_text"] for r in rows]
    skels = [skeleton(t) for t in texts]
    print(
        f"{fname}: total={len(rows)}, unique_exact={len(set(texts))}, "
        f"unique_skeletons={len(set(skels))}"
    )
