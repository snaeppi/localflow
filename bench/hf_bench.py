"""Cohere Transcribe 2 Nano in 🤗 Transformers, the reference implementation, over a test-set manifest.

Writes the same artifacts as localflow-bench and mlx_bench.py, so bench/score.py grades all of them:
  <out-prefix>.jsonl         one {"id", "hyp", "ms"} line per clip, in manifest order
  <out-prefix>.summary.json  {"engine", "clips", "load_ms", "first_ms", "rtfx", "model", "mode", "language", "device"}

usage: python bench/hf_bench.py <manifest.jsonl> <out-prefix> [--mode verbatim|clean] [--language en|auto|manifest]
                                [--device cpu|mps] [--limit N]

--language manifest takes each clip's `language` (build_multilingual_testset.py); auto lets the model detect it.
Decoding is greedy in fp32. Times are the reference's, not a runtime anyone would ship.
"""
import argparse
import json
import os
import time
import wave
from pathlib import Path

import numpy as np
import torch
from transformers import AutoModelForSpeechSeq2Seq, AutoProcessor

REPO = "CohereLabs/cohere-transcribe-2.0-nano"
REVISION = "bb5db01cc62986c11ea68c7e141ca95a262cc35b"


def read_samples(path: Path) -> np.ndarray:
    with wave.open(str(path), "rb") as w:
        assert w.getframerate() == 16000 and w.getnchannels() == 1 and w.getsampwidth() == 2, path
        raw = w.readframes(w.getnframes())
    return np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("manifest")
    ap.add_argument("out_prefix")
    ap.add_argument("--mode", choices=("verbatim", "clean"), default="verbatim")
    ap.add_argument("--language", default="en")
    ap.add_argument("--device", choices=("cpu", "mps"), default="cpu")
    ap.add_argument("--limit", type=int, default=None)
    args = ap.parse_args()

    manifest = Path(args.manifest).expanduser()
    clips = [json.loads(line) for line in manifest.read_text().splitlines() if line.strip()][: args.limit]
    out_prefix = os.path.expanduser(args.out_prefix)
    os.makedirs(os.path.dirname(os.path.abspath(out_prefix)), exist_ok=True)

    t = time.perf_counter()
    processor = AutoProcessor.from_pretrained(REPO, revision=REVISION)
    model = AutoModelForSpeechSeq2Seq.from_pretrained(REPO, revision=REVISION, dtype=torch.float32).to(args.device)
    model.eval()
    load_ms = (time.perf_counter() - t) * 1000

    def transcribe(samples, language):
        inputs = processor.apply_transcription_request(samples, language=language, transcript_mode=args.mode)
        inputs = inputs.to(model.device, dtype=model.dtype)
        with torch.inference_mode():
            outputs = model.generate(**inputs)
        text = processor.decode(outputs, skip_special_tokens=True, audio_chunk_index=inputs["audio_chunk_index"])[0]
        return " ".join(text.split())

    def language_of(clip):
        if args.language == "auto":
            return None
        return clip.get("language", "en") if args.language == "manifest" else args.language

    t = time.perf_counter()
    transcribe(read_samples(manifest.parent / clips[0]["audio"]), language_of(clips[0]))
    first_ms = (time.perf_counter() - t) * 1000

    total_audio = total_ms = 0.0
    with open(out_prefix + ".jsonl", "w") as out:
        for clip in clips:
            samples = read_samples(manifest.parent / clip["audio"])
            t = time.perf_counter()
            hyp = transcribe(samples, language_of(clip))
            ms = (time.perf_counter() - t) * 1000
            total_audio += clip["duration"]
            total_ms += ms
            out.write(json.dumps({"id": clip["id"], "hyp": hyp, "ms": ms}) + "\n")
            out.flush()

    summary = {
        "engine": os.path.basename(out_prefix), "clips": len(clips), "load_ms": load_ms, "first_ms": first_ms,
        "rtfx": total_audio / (total_ms / 1000), "model": f"{REPO}@{REVISION}", "mode": args.mode,
        "language": args.language, "device": args.device,
    }
    with open(out_prefix + ".summary.json", "w") as fh:
        json.dump(summary, fh, indent=2, sort_keys=True)
    print(json.dumps(summary, sort_keys=True))


if __name__ == "__main__":
    main()
