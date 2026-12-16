"""Validation for the 11-input onboarding flow."""

from decimal import Decimal
from typing import Annotated

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    StrictBool,
    StringConstraints,
    field_validator,
    model_validator,
)


QUESTIONNAIRE_VERSION = 2

# Codes sent by the frontend and stored in existing columns.
OPTIONS = {
    "gen": (
        "male",
        "female",
        "other",
    ),
    "age_cat": (
        "18-25",
        "26-35",
        "36-45",
        "46-55",
        "55+",
    ),
    "fit_goal": (
        "weight_loss",
        "muscle_gain",
        "maintenance",
        "endurance",
        "weight_gain",
        "improve_nutrition",
    ),
    "join_goals": (
        "inspiration",
        "community",
        "motivation",
        "share_updates",
    ),
    "hlth_issues": (
        "diabetes",
        "high_blood_pressure",
        "fatty_liver",
        "high_cholesterol",
        "heart_condition",
        "none_reported",
    ),
    "wo_freq": (
        "0_days",
        "1_2_days",
        "3_4_days",
        "5_plus_days",
    ),
    "wo_pref": (
        "running",
        "walking",
        "strength_training",
        "yoga"
    ),
    "food_pref": (
        "vegetarian",
        "vegetarian_with_eggs",
        "meat_poultry",
        "vegan",
    ),
}

CUSTOM_FIELDS = {
    "fit_goal",
    "join_goals",
    "hlth_issues",
    "wo_pref",
}

AnswerText = Annotated[
    str,
    StringConstraints(
        strict=True,
        strip_whitespace=True,
        min_length=1,
        max_length=506,
    ),
]

Selections = Annotated[
    list[AnswerText],
    Field(min_length=1, max_length=20),
]

Weight = Annotated[
    float,
    Field(gt=0, lt=1000, allow_inf_nan=False),
]

Height = Annotated[
    float,
    Field(gt=0, lt=300, allow_inf_nan=False),
]


def validate_choice(field: str, value: str) -> str:
    """Validate a standard code or normalize a custom answer."""

    if field in CUSTOM_FIELDS and value.startswith("other:"):
        text = value[6:].strip()

        if not text:
            raise ValueError(
                "Enter your answer after other:"
            )

        if len(text) > 500:
            raise ValueError(
                "Custom answer must not exceed 500 characters"
            )

        return f"other:{text}"

    if value not in OPTIONS[field]:
        if field in CUSTOM_FIELDS:
            raise ValueError(
                f"Unsupported {field} option. "
                "For Other, send other: followed by your answer."
            )

        raise ValueError(f"Unsupported {field} option")

    return value


class CategoryBase(BaseModel):
    model_config = ConfigDict(
        extra="forbid",
        strict=True,
    )

    @field_validator("*", mode="before")
    @classmethod
    def validate_numeric_types(cls, value, info):
        if info.field_name in {"wt", "ht"} and value is not None:
            if (
                isinstance(value, bool)
                or not isinstance(value, (int, float, Decimal))
            ):
                raise ValueError(
                    "Send a JSON number, not text or a boolean"
                )

        return value

    @field_validator("*", mode="after")
    @classmethod
    def validate_answers(cls, value, info):
        if value is None:
            return None

        field = info.field_name

        if field not in OPTIONS:
            return value

        if isinstance(value, list):
            normalized = [
                validate_choice(field, item)
                for item in value
            ]

            if len(normalized) != len(set(normalized)):
                raise ValueError(
                    "Duplicate selections are not allowed"
                )

            custom_count = sum(
                item.startswith("other:")
                for item in normalized
            )

            if custom_count > 1:
                raise ValueError(
                    "Only one custom Other answer is allowed "
                    "per question"
                )

            if (
                field == "hlth_issues"
                and "none_reported" in normalized
                and len(normalized) > 1
            ):
                raise ValueError(
                    "No Issues cannot be combined "
                    "with another health condition"
                )

            return normalized

        return validate_choice(field, value)


class Demographics(CategoryBase):
    gen: AnswerText | None = None
    age_cat: AnswerText | None = None
    wt: Weight | None = None
    ht: Height | None = None


class Goals(CategoryBase):
    fit_goal: AnswerText | None = None
    join_goals: Selections | None = None


class Health(CategoryBase):
    hlth_issues: Selections | None = None


class Fitness(CategoryBase):
    wo_freq: AnswerText | None = None
    wo_pref: Selections | None = None


class Nutrition(CategoryBase):
    food_pref: AnswerText | None = None


class Integrations(CategoryBase):
    hlth_data: StrictBool | None = None


CATEGORY_MODELS = {
    "demographics": Demographics,
    "goals": Goals,
    "health": Health,
    "fitness": Fitness,
    "nutrition": Nutrition,
    "integrations": Integrations,
}

ALL_FIELDS = tuple(
    field
    for model in CATEGORY_MODELS.values()
    for field in model.model_fields
)
OPTIONAL_FIELDS = ("hlth_data",)

REQUIRED_FIELDS = tuple(
    field
    for field in ALL_FIELDS
    if field not in OPTIONAL_FIELDS
)
FIELD_CATEGORY = {
    field: category
    for category, model in CATEGORY_MODELS.items()
    for field in model.model_fields
}


class OnboardingUpdate(BaseModel):
    """Partial update: omitted fields remain unchanged."""

    model_config = ConfigDict(extra="forbid")

    demographics: Demographics | None = None
    goals: Goals | None = None
    health: Health | None = None
    fitness: Fitness | None = None
    nutrition: Nutrition | None = None
    integrations: Integrations | None = None

    @field_validator("*", mode="before")
    @classmethod
    def reject_null_category(cls, value):
        if value is None:
            raise ValueError(
                "Omit a category instead of sending it as null"
            )

        return value

    @model_validator(mode="after")
    def reject_empty_updates(self):
        if not self.model_fields_set:
            raise ValueError(
                "Send at least one onboarding answer"
            )

        for category in self.model_fields_set:
            section = getattr(self, category)

            if not section.model_fields_set:
                raise ValueError(
                    f"{category} must contain at least one field"
                )

        return self