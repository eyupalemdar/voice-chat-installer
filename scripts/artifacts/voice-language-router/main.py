"""
Language-aware TTS proxy for openedai-speech.

Routes OpenAI-compatible /v1/audio/speech requests by:
  1. If input contains [en]...[/en] / [tr]...[/tr] markup, respect it directly
     (LLM-tagged path). Otherwise, classify each word via lingua with
     confidence threshold and context inheritance (statistical fallback).
  2. Call openedai-speech per same-language run with voice=<base>-<lang>.
  3. Trim trailing/leading silence, apply crossfade between segments,
     normalize loudness to target LUFS, and return a single WAV.

Requires openedai-speech to have voices named "<base>-en" and "<base>-tr"
defined in voice_to_speaker.yaml (e.g. tutor-en, tutor-tr).
"""
import asyncio
import io
import re
import wave
import httpx
import numpy as np
import pyloudnorm as pyln
import soundfile as sf
from fastapi import FastAPI, HTTPException, Response
from pydantic import BaseModel
import uvicorn
from lingua import Language, LanguageDetectorBuilder

UPSTREAM = "http://localhost:8000/v1/audio/speech"
CONFIDENCE_THRESHOLD = 0.60

# Audio polish tunables
TRIM_THRESH_DB = -40.0
TRIM_PAD_MS = 25
CROSSFADE_MS = 40
TARGET_LUFS = -16.0

TAG_PATTERN = re.compile(r"\[(en|tr)\](.*?)\[/\1\]", re.DOTALL | re.IGNORECASE)

_detector = (
    LanguageDetectorBuilder.from_languages(Language.ENGLISH, Language.TURKISH)
    .with_preloaded_language_models()
    .build()
)

app = FastAPI(title="voice-language-router")


class SpeechRequest(BaseModel):
    model: str = "tts-1-hd"
    voice: str = "tutor"
    input: str
    response_format: str | None = "wav"
    speed: float | None = 1.0


# ------------------------------ segmentation ------------------------------

def normalize(word: str) -> str:
    return "".join(c.lower() for c in word if c.isalpha())


def classify_word(word: str) -> str | None:
    norm = normalize(word)
    if not norm:
        return None
    confidences = _detector.compute_language_confidence_values(norm)
    if not confidences:
        return None
    top = confidences[0]
    if top.value < CONFIDENCE_THRESHOLD:
        return None
    return "tr" if top.language == Language.TURKISH else "en"


def parse_tagged(text: str) -> list[tuple[str, str]] | None:
    """Parse [en]...[/en] / [tr]...[/tr] markup.

    Returns a list of (lang, text) spans including untagged regions
    (classified by lingua on the whole untagged text), or None if no
    tags are present."""
    if not TAG_PATTERN.search(text):
        return None

    spans: list[tuple[str | None, str]] = []
    cursor = 0
    for m in TAG_PATTERN.finditer(text):
        if m.start() > cursor:
            pre = text[cursor:m.start()].strip()
            if pre:
                spans.append((None, pre))
        spans.append((m.group(1).lower(), m.group(2).strip()))
        cursor = m.end()
    if cursor < len(text):
        tail = text[cursor:].strip()
        if tail:
            spans.append((None, tail))

    # Determine default language for untagged spans by running lingua
    # on the union of untagged text.
    untagged_text = " ".join(t for lg, t in spans if lg is None)
    if untagged_text.strip():
        conf = _detector.compute_language_confidence_values(untagged_text)
        default_lang = (
            "tr" if conf and conf[0].language == Language.TURKISH else "en"
        )
    else:
        # No untagged regions; default doesn't matter.
        default_lang = "en"

    resolved = [(lg or default_lang, t) for lg, t in spans]

    # Merge adjacent same-language spans for fewer upstream calls.
    merged: list[tuple[str, str]] = []
    for lg, t in resolved:
        if merged and merged[-1][0] == lg:
            merged[-1] = (lg, merged[-1][1] + " " + t)
        else:
            merged.append((lg, t))
    return merged


def segment_statistical(text: str) -> list[tuple[str, str]]:
    """Word-level lingua + context inheritance fallback."""
    tokens = text.split()
    if not tokens:
        return []

    langs: list[str | None] = [classify_word(t) for t in tokens]

    last = None
    fwd: list[str | None] = []
    for lg in langs:
        if lg is not None:
            last = lg
        fwd.append(lg if lg is not None else last)

    last = None
    bwd: list[str | None] = []
    for lg in reversed(langs):
        if lg is not None:
            last = lg
        bwd.append(lg if lg is not None else last)
    bwd.reverse()

    resolved: list[str] = []
    for i, lg in enumerate(langs):
        if lg is not None:
            resolved.append(lg)
        elif fwd[i] is not None:
            resolved.append(fwd[i])
        elif bwd[i] is not None:
            resolved.append(bwd[i])
        else:
            resolved.append("en")

    runs: list[tuple[str, str]] = []
    curr_lang = resolved[0]
    curr = [tokens[0]]
    for tok, lg in zip(tokens[1:], resolved[1:]):
        if lg == curr_lang:
            curr.append(tok)
        else:
            runs.append((curr_lang, " ".join(curr)))
            curr_lang = lg
            curr = [tok]
    runs.append((curr_lang, " ".join(curr)))
    return runs


def segment(text: str) -> list[tuple[str, str]]:
    tagged = parse_tagged(text)
    if tagged is not None:
        return tagged
    return segment_statistical(text)


# ------------------------------ audio polish ------------------------------

def _load_wav(wav_bytes: bytes) -> tuple[np.ndarray, int]:
    arr, sr = sf.read(io.BytesIO(wav_bytes), dtype="float32", always_2d=False)
    if arr.ndim == 2:
        arr = arr.mean(axis=1)
    return arr, sr


def _trim_silence(arr: np.ndarray, sr: int) -> np.ndarray:
    if arr.size == 0:
        return arr
    thresh = 10 ** (TRIM_THRESH_DB / 20.0)
    mask = np.abs(arr) > thresh
    if not mask.any():
        return arr
    i0 = int(mask.argmax())
    i1 = int(len(arr) - mask[::-1].argmax())
    pad = int(sr * TRIM_PAD_MS / 1000)
    return arr[max(0, i0 - pad):min(len(arr), i1 + pad)]


def _crossfade_concat(clips: list[np.ndarray], sr: int) -> np.ndarray:
    if not clips:
        return np.zeros(0, dtype=np.float32)
    fade_n = int(sr * CROSSFADE_MS / 1000)
    result = clips[0].astype(np.float32, copy=True)
    for clip in clips[1:]:
        clip = clip.astype(np.float32)
        if len(result) < fade_n or len(clip) < fade_n:
            result = np.concatenate([result, clip])
            continue
        fade_out = np.linspace(1.0, 0.0, fade_n, dtype=np.float32)
        fade_in = np.linspace(0.0, 1.0, fade_n, dtype=np.float32)
        tail = result[-fade_n:] * fade_out
        head = clip[:fade_n] * fade_in
        result = np.concatenate([
            result[:-fade_n],
            tail + head,
            clip[fade_n:],
        ])
    return result


def _normalize_loudness(arr: np.ndarray, sr: int) -> np.ndarray:
    if arr.size < sr:  # pyln needs >= 0.4s of audio to measure
        return arr
    meter = pyln.Meter(sr)
    try:
        loudness = meter.integrated_loudness(arr)
    except Exception:
        return arr
    if not np.isfinite(loudness):
        return arr
    normalized = pyln.normalize.loudness(arr, loudness, TARGET_LUFS)
    peak = np.max(np.abs(normalized))
    if peak > 0.99:
        normalized = normalized * (0.99 / peak)
    return normalized.astype(np.float32)


def polish_and_encode(wav_bytes_list: list[bytes]) -> bytes:
    if not wav_bytes_list:
        return b""
    trimmed: list[np.ndarray] = []
    sample_rate: int | None = None
    for wb in wav_bytes_list:
        arr, sr = _load_wav(wb)
        if sample_rate is None:
            sample_rate = sr
        elif sr != sample_rate:
            raise HTTPException(500, f"sample rate mismatch: {sr} vs {sample_rate}")
        trimmed.append(_trim_silence(arr, sr))
    mixed = _crossfade_concat(trimmed, sample_rate)
    loud = _normalize_loudness(mixed, sample_rate)

    # Encode back to 16-bit PCM WAV
    pcm = np.clip(loud, -1.0, 1.0)
    pcm_int = (pcm * 32767.0).astype(np.int16)
    out = io.BytesIO()
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sample_rate)
        w.writeframes(pcm_int.tobytes())
    return out.getvalue()


# ------------------------------ endpoints ------------------------------

async def tts_segment(text: str, lang: str, base_voice: str) -> bytes:
    voice = f"{base_voice}-{lang}"
    payload = {
        "model": "tts-1-hd",
        "voice": voice,
        "input": text,
        "response_format": "wav",
    }
    async with httpx.AsyncClient(timeout=120.0) as client:
        r = await client.post(UPSTREAM, json=payload)
    if r.status_code != 200:
        raise HTTPException(
            status_code=502,
            detail=f"upstream {r.status_code} for voice={voice}: {r.text[:200]}",
        )
    return r.content


@app.post("/v1/audio/speech")
async def speech(req: SpeechRequest):
    runs = segment(req.input)
    if not runs:
        raise HTTPException(400, "empty input")

    wavs = await asyncio.gather(
        *(tts_segment(text, lang, req.voice) for lang, text in runs)
    )

    return Response(content=polish_and_encode(list(wavs)), media_type="audio/wav")


@app.get("/v1/models")
async def models():
    return {
        "object": "list",
        "data": [
            {"id": "tts-1-hd", "object": "model", "owned_by": "router"},
            {"id": "tts-1", "object": "model", "owned_by": "router"},
        ],
    }


@app.get("/health")
async def health():
    return {"status": "ok"}


@app.get("/debug/segment")
async def debug_segment(text: str):
    return {"segments": segment(text)}


if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8100)
