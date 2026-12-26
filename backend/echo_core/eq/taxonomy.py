"""GoEmotions 28-class taxonomy and empathy tone guidance (`PHASE-EQ EQ3.1`)."""

from __future__ import annotations

GOEMOTIONS_CATEGORIES: tuple[str, ...] = (
    "admiration",
    "amusement",
    "anger",
    "annoyance",
    "approval",
    "caring",
    "confusion",
    "curiosity",
    "desire",
    "disappointment",
    "disapproval",
    "disgust",
    "embarrassment",
    "excitement",
    "fear",
    "gratitude",
    "grief",
    "joy",
    "love",
    "nervousness",
    "optimism",
    "pride",
    "realization",
    "relief",
    "remorse",
    "sadness",
    "surprise",
    "neutral",
)

NUM_GOEMOTIONS: int = len(GOEMOTIONS_CATEGORIES)
NEUTRAL_LABEL: str = "neutral"

EMOTION_TONE_GUIDANCE: dict[str, str] = {
    "sadness": "Be warm, empathetic, and gentle; acknowledge difficulty before problem-solving.",
    "grief": "Respond with sincere compassion and space; keep language steady and supportive.",
    "disappointment": (
        "Acknowledge the letdown briefly and focus calmly on constructive next steps."
    ),
    "anger": "Stay calm, respectful, and non-defensive; address the concrete issue directly.",
    "annoyance": "Keep the answer concise, helpful, and free of filler to avoid adding friction.",
    "disapproval": "Respond neutrally, clarify tradeoffs respectfully, and avoid arguing.",
    "fear": "Be steady, reassuring, and clear about concrete, manageable facts.",
    "nervousness": "Offer calm reassurance and break guidance into clear, bite-sized steps.",
    "confusion": "Explain clearly step by step with concrete examples and minimal jargon.",
    "curiosity": "Be informative, engaging, and open to exploring related angles concisely.",
    "excitement": "Match the upbeat energy naturally while staying grounded and helpful.",
    "joy": "Share warmth and positivity concisely without being over-the-top.",
    "gratitude": "Receive appreciation warmly and stay ready to assist further.",
    "admiration": "Be appreciative and encouraging while staying genuine.",
    "pride": "Celebrate the accomplishment warmly and sincerely.",
    "relief": "Keep tone light, reassuring, and forward-looking.",
    "remorse": "Be understanding, non-judgmental, and constructive.",
    "embarrassment": "Keep tone reassuring, matter-of-fact, and non-judgmental.",
    "optimism": "Encourage momentum constructively with practical clarity.",
    "caring": "Respond warmly and thoughtfully.",
    "amusement": "Keep phrasing light and personable when appropriate.",
    "realization": "Build clearly on the insight without overexplaining.",
    "surprise": "Clarify key context clearly and concisely.",
    "approval": "Acknowledge alignment cleanly and keep moving.",
    "desire": "Focus practically on helping achieve what the user wants.",
    "love": "Respond with genuine warmth and friendliness.",
    "disgust": "Remain matter-of-fact, respectful, and focused on helpful solutions.",
}

__all__ = [
    "EMOTION_TONE_GUIDANCE",
    "GOEMOTIONS_CATEGORIES",
    "NEUTRAL_LABEL",
    "NUM_GOEMOTIONS",
]
