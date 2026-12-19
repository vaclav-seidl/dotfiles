# hardsub-scan

Finds video files with hardsubs (subtitles burned into the picture) by
OCRing the bottom of sampled frames.

![Report](screenshot.png)

## Needs

ffmpeg, ffprobe, and the Python packages in `requirements.txt`:

- Arch: `pacman -S ffmpeg python-rich`, AUR `python-rapidocr-onnxruntime`
- Other: `pip install -r requirements.txt`

## Run

```sh
./hardsub-scan.py "Example Show" "/mnt/nas/Example Show/Season 1"
```

Output goes to `results/<show>/<season>/` (git-ignored; change with `-o`):

- `result.html`: the report. Sort, filter, threshold slider; click a
  timestamp to play the episode from there.
- `status.json`: per-file results; re-running resumes from here.

Hand edits in `status.json` survive rescans: `"skip": true`,
`"start_s": 900`, `"manual_verdict": "Y"` or `"N"`, `"note": "..."`.

`--quick` stops OCR on a file as soon as it is clearly flagged: much
faster when most files have hardsubs. Their Subs % shows as a lower
bound (`>=`) and their captured lines cover only the frames read.

Full options: `./hardsub-scan.py --help`
