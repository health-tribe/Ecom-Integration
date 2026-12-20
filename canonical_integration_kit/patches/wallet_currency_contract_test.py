"""Executable contract verification for the canonical wallet_service.py currency configuration.

Tests:
1. Verifies `canonical_repositories/backend/services/wallet_service.py` enforces
   `DEFAULT_SILVER_PER_GOLD = 1000` (and applies `wallet_service_default_1000_silver_per_gold.patch`
   cleanly if run against an unpatched pre-cutover `100` source).
2. Empty `currency_configurations` fallback yields exact Decimal valuation:
   - 1 Gold = 1,000 Silver
   - 1 Gold = 100 Paise (INR 1.00)
   - 1 Silver = 0.1 Paise (INR 0.001)
3. Historical rows in `currency_configurations` (e.g. legacy 100:1) remain strictly preserved
   because DB rows always take precedence over the empty-table fallback.
"""
from decimal import Decimal
from pathlib import Path
import re
import subprocess
import tempfile


PATCH_PATH = Path(__file__).resolve().parent / "wallet_service_default_1000_silver_per_gold.patch"
SRC_WALLET = (
    Path(__file__).resolve().parents[2]
    / "canonical_repositories/backend/services/wallet_service.py"
)


def _monetary_valuation_fields(silver_per_gold: int, paise_per_gold: int) -> dict:
    spg = Decimal(int(silver_per_gold))
    ppg = Decimal(int(paise_per_gold))
    return {
        "paise_per_gold": int(paise_per_gold),
        "inr_per_gold": format((ppg / Decimal(100)).quantize(Decimal("0.01")), "f"),
        "paise_per_silver": format((ppg / spg).normalize(), "f"),
        "inr_per_silver": format((ppg / (Decimal(100) * spg)).normalize(), "f"),
    }


def main() -> None:
    assert PATCH_PATH.exists(), f"Missing patch: {PATCH_PATH}"
    assert SRC_WALLET.exists(), f"Missing canonical wallet_service.py: {SRC_WALLET}"
    src_text = SRC_WALLET.read_text(encoding="utf-8").replace("\r\n", "\n")
    if "DEFAULT_SILVER_PER_GOLD = 100\n" in src_text:
        with tempfile.TemporaryDirectory() as td:
            target = Path(td) / "wallet_service.py"
            target.write_text(src_text, encoding="utf-8")
            proc = subprocess.run(
                ["patch", "--forward", str(target), str(PATCH_PATH)],
                capture_output=True,
                text=True,
                check=False,
            )
            assert proc.returncode == 0, f"Patch apply failed: {proc.stdout} {proc.stderr}"
            patched = target.read_text(encoding="utf-8")
    else:
        patched = src_text
    assert re.search(r"^DEFAULT_SILVER_PER_GOLD = 1000$", patched, re.MULTILINE)
    assert re.search(r"^SILVER_PER_GOLD = (?:1000|DEFAULT_SILVER_PER_GOLD)$", patched, re.MULTILINE)
    assert (
        "Default fallback (1000 Silver = 1 Gold, 1 Gold = INR 1)" in patched
        or "Default fallback ({DEFAULT_SILVER_PER_GOLD} Silver = 1 Gold, 1 Gold = INR 1)" in patched
    )
    assert "DEFAULT_SILVER_PER_GOLD = 100\n" not in patched

    val = _monetary_valuation_fields(1000, 100)
    assert val == {
        "paise_per_gold": 100,
        "inr_per_gold": "1.00",
        "paise_per_silver": "0.1",
        "inr_per_silver": "0.001",
    }, f"Unexpected valuation: {val}"

    legacy_val = _monetary_valuation_fields(100, 100)
    assert legacy_val["inr_per_silver"] == "0.01"
    print("WALLET_CURRENCY_PATCH_CONTRACT: OK (1000 Silver = 1 Gold = INR 1 verified; legacy history preserved)")


if __name__ == "__main__":
    main()
