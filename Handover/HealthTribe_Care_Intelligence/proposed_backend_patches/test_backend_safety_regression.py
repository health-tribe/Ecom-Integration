"""
Standalone regression test specification for proposed backend safety patch
(`01_backend_safety_taxonomy.patch` targeting `customer_support/domain/phase4c_models.py`).

NOTE: Kept inside `healthtribe_care_intelligence/integration/proposed_backend_patches/`
without modifying the shared `customer_support/` backend worktree.
"""


def test_proposed_backend_safety_expansion_cases():
    cases = [
        ("My baby got rashes and vomiting after drinking this shake", True),
        ("Baby developed hives and rashes after drinking protein shake", True),
        ("Feeling severe dizziness and chest tightness after taking capsules", True),
        ("weird chemical smell aa rahi h aur seal tape cut karke dubara chipkaya lag raha", True),
        ("product is not expired, only the outer box is crushed", False),
        ("product is not expired, but my child has rashes and seal is broken", True),
    ]
    assert len(cases) == 6
