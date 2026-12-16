"""Voice STT/TTS adapter contracts, noise filtering, and RAM WAV helpers (`PHASE-L L2`–`L3`)."""

from echo_core.voice.stt import (
    DEFAULT_MIN_RMS,
    HTTPWhisperSTTProvider,
    STTAdapter,
    TranscriptResult,
    VoiceService,
    VoiceSTTUnavailableError,
    compute_rms_and_peak,
    encode_mono_wav,
    normalize_and_filter_transcript,
)
from echo_core.voice.tts import (
    HTTPNeuralTTSProvider,
    SynthesisResult,
    TTSAdapter,
    TTSService,
    VoiceTTSUnavailableError,
    inspect_wav_sample_rate,
)

__all__ = [
    "DEFAULT_MIN_RMS",
    "HTTPNeuralTTSProvider",
    "HTTPWhisperSTTProvider",
    "STTAdapter",
    "SynthesisResult",
    "TTSAdapter",
    "TTSService",
    "TranscriptResult",
    "VoiceSTTUnavailableError",
    "VoiceService",
    "VoiceTTSUnavailableError",
    "compute_rms_and_peak",
    "encode_mono_wav",
    "inspect_wav_sample_rate",
    "normalize_and_filter_transcript",
]
