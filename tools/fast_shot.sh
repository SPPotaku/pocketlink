#!/system/bin/sh
# Fast screenshot helper with safe argv passing (no Python string interpolation).
OUT_BASE="${1:-/data/local/tmp/pocketlink_shot}"
RAW_PNG="${OUT_BASE}.png"
OUT_JPG="${OUT_BASE}.jpg"
PY="/data/data/com.termux/files/usr/bin/python3"

screencap -p "$RAW_PNG" || exit 1

if [ -x "$PY" ] && LD_LIBRARY_PATH="/data/data/com.termux/files/usr/lib" "$PY" -c "import PIL" >/dev/null 2>&1; then
    LD_LIBRARY_PATH="/data/data/com.termux/files/usr/lib" "$PY" - "$RAW_PNG" "$OUT_JPG" << 'PYEOF' && rm -f "$RAW_PNG" && echo "$OUT_JPG" && exit 0
import sys
from PIL import Image
raw_png, out_jpg = sys.argv[1], sys.argv[2]
im = Image.open(raw_png).convert("RGB")
w, h = im.size
if w > 720:
    im = im.resize((720, int(h * 720 / w)), Image.BILINEAR)
im.save(out_jpg, "JPEG", quality=75, optimize=True)
PYEOF
fi

echo "$RAW_PNG"
