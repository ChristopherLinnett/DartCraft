# The editor's sample media

Each file is original: ffmpeg 9.0.2 draws or computes it from nothing but the numbers in the command
below, and no file, picture or recording goes into it. The commands write the same bytes each time.
All three are under this repository's own licence, the MIT License or the Apache License 2.0, at your
option (`LICENSE`).

| File | Author | Source | Licence |
|---|---|---|---|
| `sample_video.mp4` | the repository's authors | ffmpeg's `gradients` source, 320 by 180, 24 frames a second, 2 s, H.264 | MIT or Apache-2.0 |
| `sample_image.png` | the repository's authors | ffmpeg's `gradients` source, 640 by 360, one frame | MIT or Apache-2.0 |
| `sample_audio.wav` | the repository's authors | ffmpeg's `sine` source, 330 Hz, 2 s, 16 kHz, one channel | MIT or Apache-2.0 |

```sh
ffmpeg -f lavfi -i 'gradients=size=320x180:rate=24:duration=2:speed=0.02:seed=1:c0=0x1f4e79:c1=0xf2a65a' \
  -c:v libx264 -threads 1 -crf 30 -pix_fmt yuv420p -bsf:v filter_units=remove_types=6 \
  -map_metadata -1 -fflags +bitexact -flags:v +bitexact -movflags +faststart sample_video.mp4
ffmpeg -f lavfi -i 'gradients=size=640x360:rate=1:duration=1:seed=2:c0=0x274c43:c1=0xe9c46a' \
  -frames:v 1 -pix_fmt rgb24 -fflags +bitexact -flags:v +bitexact sample_image.png
ffmpeg -f lavfi -i 'sine=frequency=330:sample_rate=16000:duration=2' \
  -c:a pcm_s16le -fflags +bitexact -flags:a +bitexact sample_audio.wav
```
