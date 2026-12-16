from enum import Enum


# --- Tribe / Community ---

class PrivacyType(str, Enum):
    PUBLIC = "PUBLIC"
    PRIVATE = "PRIVATE"
    INVITE_ONLY = "INVITE_ONLY"

class MemberStatus(str, Enum):
    NONE = "NONE"
    REQUESTED = "REQUESTED"
    INVITED = "INVITED"
    JOINED = "JOINED"
    OWNER = "OWNER"

class GoalType(str, Enum):
    WEIGHT_LOSS = "WEIGHT_LOSS"
    STAY_ACCOUNTABLE = "STAY_ACCOUNTABLE"
    BETTER_SLEEP = "BETTER_SLEEP"
    STRESS_RELIEF = "STRESS_RELIEF"
    MUSCLE_BUILDING = "MUSCLE_BUILDING"
    ENDURANCE = "ENDURANCE"

class ExperienceLevel(str, Enum):
    BEGINNER = "BEGINNER"
    INTERMEDIATE = "INTERMEDIATE"
    ADVANCED = "ADVANCED"
    EXPERT = "EXPERT"


# --- Notifications ---

class NotificationType(str, Enum):
    PUSH_REMINDER = "PUSH_REMINDER"
    SOCIAL_NUDGE = "SOCIAL_NUDGE"
    CHALLENGE_INVITE = "CHALLENGE_INVITE"
    FRIEND_REQUEST = "FRIEND_REQUEST"
    ACTIVITY_INVITE = "ACTIVITY_INVITE"

class FilterType(str, Enum):
    ALL = "ALL"
    CHALLENGES = "CHALLENGES"
    INVITES = "INVITES"
    REQUESTS = "REQUESTS"

class RequestType(str, Enum):
    FRIEND_REQUEST = "FRIEND_REQUEST"
    ACTIVITY_INVITE = "ACTIVITY_INVITE"
    CHALLENGE_JOIN = "CHALLENGE_JOIN"

class ActionStatus(str, Enum):
    PENDING = "PENDING"
    ACCEPTED = "ACCEPTED"
    DECLINED = "DECLINED"


# --- Mind Mirror / Sessions ---

class FilterTag(str, Enum):
    SLEEP = "SLEEP"
    GUIDED = "GUIDED"
    RELAX = "RELAX"
    MEDITATION = "MEDITATION"
    FOCUS = "FOCUS"

class LevelType(str, Enum):
    CLASSICAL = "Classical"
    SLEEP = "Sleep"
    CALM = "Calm"


# --- Transformation / Workouts ---

class WorkoutTypeTab(str, Enum):
    GYM_WORKOUT = "GYM_WORKOUT"
    WITH_WEIGHT = "WITH_WEIGHT"
    WORKOUT = "WORKOUT"
    FREE_WORKOUT = "FREE_WORKOUT"

class IntensityLevel(str, Enum):
    LOW = "LOW"
    MEDIUM = "MEDIUM"
    HIGH = "HIGH"

class ItemTag(str, Enum):
    WORKOUTS = "WORKOUTS"
    REHAB = "REHAB"
    TOP_RATED = "TOP_RATED"

class SplitType(str, Enum):
    THREE_DAY_SPLIT = "THREE_DAY_SPLIT"
    FULL_BODY = "FULL_BODY"
    PUSH_PULL_LEGS = "PUSH_PULL_LEGS"
    CUSTOM = "CUSTOM"

class MuscleGroup(str, Enum):
    LEGS = "LEGS"
    CHEST = "CHEST"
    SHOULDER = "SHOULDER"
    TRICEPS = "TRICEPS"
    BACK = "BACK"
    BICEPS = "BICEPS"
    REST = "REST"


# --- Nutrition ---

class MealType(str, Enum):
    BREAKFAST = "breakfast"
    LUNCH = "lunch"
    DINNER = "dinner"
    SNACKS = "snacks"
