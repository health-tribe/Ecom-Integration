import asyncio
import unittest
from unittest.mock import MagicMock, patch


class ThreeFeatureCanonicalBoundaryTests(unittest.TestCase):
    def test_challenge_leaderboard_deduplicates_canonical_participants_without_summing(self):
        from routers import challenges
        profile = MagicMock()
        profile.select.return_value.in_.return_value.execute.return_value.data = []
        participants = [
            {"id": "a", "user_id": "alias-1", "progress": 30},
            {"id": "b", "user_id": "alias-2", "progress": 45},
            {"id": "c", "user_id": "other", "progress": 20},
        ]
        with patch.object(challenges, "resolve_many_to_canonical_strict", return_value={
            "alias-1": "owner", "alias-2": "owner", "other": "other"
        }), patch.object(challenges, "profile_table", return_value=profile):
            output = challenges._enrich_participants(participants)
        self.assertEqual(len(output), 2)
        self.assertEqual(next(p for p in output if p["user_id"] == "owner")["progress"], 45)

    def test_mind_mirror_history_is_canonical_and_unique_by_session(self):
        from routers import sessions
        rows = {
            "owner": [{"id": "a", "user_id": "owner", "session_id": "s", "progress_seconds": 10,
                       "completed": False, "last_played_at": "2026-01-01T00:00:00+00:00"}],
            "alias": [{"id": "b", "user_id": "alias", "session_id": "s", "progress_seconds": 30,
                       "completed": True, "last_played_at": "2026-02-01T00:00:00+00:00"}],
        }
        with patch.object(sessions, "get_linked_user_ids", return_value=["owner", "alias"]), \
             patch.object(sessions, "get_user_history_from_rds", side_effect=lambda u: rows[u]):
            output = sessions.get_user_history(user_id="owner")
        self.assertEqual(len(output), 1)
        self.assertEqual(output[0].user_id, "owner")
        self.assertEqual(output[0].progress_seconds, 30)

    def test_nutrition_invalid_inference_never_inserts(self):
        from fastapi import HTTPException
        from routers import nutrition
        from enums import MealType
        body = nutrition.DiaryEntryCreate(
            meal_type=list(MealType)[0],
            food_item=nutrition.FoodItemCreate(name="test"),
            inference_id="12345678-1234-1234-1234-123456789abc"
        )
        inference_table = MagicMock()
        inference_table.select.return_value.eq.return_value.in_.return_value.limit.return_value.execute.return_value.data = []
        diary_table = MagicMock()
        with patch.object(nutrition, "final_db_table", return_value=inference_table), \
             patch.object(nutrition, "nutrition_table", return_value=diary_table), \
             patch.object(nutrition, "get_linked_user_ids", return_value=["owner", "alias"]):
            with self.assertRaises(HTTPException) as context:
                asyncio.run(nutrition.create_diary_entry(body, user_id="owner"))
        self.assertEqual(context.exception.status_code, 400)
        diary_table.assert_not_called()
