"""Whether a segment holds any speech, before it is paid to transcribe (Silero VAD).

Two thirds of what the pendant sends come back from Deepgram with no words: noise, a TV,
rustling. Silero, at a threshold low enough for the pendant's muffled voices (0.3), found
no speech at all in 319 of 888 such segments of 28/11 and missed 4 of 420 with words
(1, 1, 2 and 5 of them); at its usual 0.5 it missed 15, one of 28 words. Without the model,
or on any error, every segment is transcribed as before.
"""

import asyncio
import logging
from pathlib import Path

from app.core.config import settings

logger = logging.getLogger(__name__)

RATE = 16000


def _speech(pcm: bytes) -> bool:
    import numpy as np
    import sherpa_onnx

    config = sherpa_onnx.VadModelConfig()
    config.silero_vad.model = settings.vad_model_path
    config.silero_vad.threshold = settings.vad_threshold
    config.silero_vad.min_silence_duration = 0.25
    config.silero_vad.min_speech_duration = 0.25
    config.sample_rate = RATE
    vad = sherpa_onnx.VoiceActivityDetector(config, buffer_size_in_seconds=60)
    samples = np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768
    window = config.silero_vad.window_size
    for start in range(0, len(samples), window):
        vad.accept_waveform(samples[start:start + window])
    vad.flush()
    return not vad.empty()


async def has_speech(pcm: bytes) -> bool:
    """False only when the model is there and heard no speech in the 16 kHz PCM."""
    if not Path(settings.vad_model_path).is_file():
        return True
    try:
        return await asyncio.to_thread(_speech, pcm)
    except Exception:
        logger.warning("Speech check failed; the segment is transcribed", exc_info=True)
        return True
