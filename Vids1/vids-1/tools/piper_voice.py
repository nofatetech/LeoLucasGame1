#!/usr/bin/env python3
"""Install a Piper TTS voice into ~/Apps/piper/voices (where Vids1 looks for them).

    tools/piper_voice.py en_US-lessac-high        # name = <lang>_<REGION>-<voice>-<quality>
    tools/piper_voice.py --list                    # voices installed here

Voices come from https://huggingface.co/rhasspy/piper-voices. The license of the training data
is printed after install; non-commercial ones are flagged. Commercially safe English voices
include en_US-ljspeech-high (female, public domain), en_US-joe-medium (male, CC0),
en_US-norman-medium / en_US-john-medium (male, public domain), en_GB-alba-medium (female,
CC BY 4.0). en_US-ryan-high and en_US-hfc_* are CC BY-NC-SA (non-commercial). Episodes pick them per character (universes/*/characters) or per role
(`voices: { narrator: en_US-lessac-high }` in the frontmatter).
"""
import os
import sys
import urllib.request

BASE = "https://huggingface.co/rhasspy/piper-voices/resolve/v1.0.0"
DIR = os.path.join(os.path.expanduser("~"), "Apps", "piper", "voices")


def fetch(url, dest):
    tmp = dest + ".part"
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "vids1-voice-fetch"}), timeout=300) as r, open(tmp, "wb") as f:
        while chunk := r.read(1 << 20):
            f.write(chunk)
    os.replace(tmp, dest)


def main():
    if len(sys.argv) != 2 or sys.argv[1] in ("-h", "--help"):
        print(__doc__)
        sys.exit(1)
    if sys.argv[1] == "--list":
        for f in sorted(os.listdir(DIR)) if os.path.isdir(DIR) else []:
            if f.endswith(".onnx"):
                print(f[:-5])
        return
    name = sys.argv[1]
    try:
        locale, voice, quality = name.split("-")
    except ValueError:
        sys.exit(f"voice names look like en_US-lessac-high, got {name}")
    os.makedirs(DIR, exist_ok=True)
    for ext in (".onnx.json", ".onnx"):
        dest = os.path.join(DIR, name + ext)
        if os.path.exists(dest):
            continue
        fetch(f"{BASE}/{locale.split('_')[0]}/{locale}/{voice}/{quality}/{name}{ext}", dest)
    print(f"installed {name} in {DIR}")
    card = f"{BASE}/{locale.split('_')[0]}/{locale}/{voice}/{quality}/MODEL_CARD"
    try:
        text = urllib.request.urlopen(urllib.request.Request(card, headers={"User-Agent": "vids1-voice-fetch"}), timeout=60).read().decode()
    except OSError:
        text = ""
    lic = [l.strip("* ").strip() for l in text.splitlines() if l.strip("* ").lower().startswith(("license", "url"))]
    print("dataset: " + ("; ".join(lic) if lic else "unknown (check the MODEL_CARD)"))
    low = text.lower()
    if "-nc" in low or "noncommercial" in low or "non-commercial" in low or "blizzard" in low or "research" in low:
        print("WARNING: this voice's training data is non-commercial / research-only: "
              "don't use it in client or business videos.")


if __name__ == "__main__":
    main()
