#!/bin/sh
# ComfyUI writes every preview picture to /work/temp and removes it only when it starts. The apps fetch a picture
# at once, so one older than 10 minutes is not needed: it would fill the memory disk and keep what was drawn.
while sleep 60; do
  find /work/temp -type f -mmin "+${KEEP_MINUTES:-10}" -delete 2>/dev/null
done &
# --offline: no calls to the internet. --disable-metadata: the prompt is not written into a picture.
exec python main.py --listen 0.0.0.0 --base-directory /work --models-directory /models \
  --disable-all-custom-nodes --offline --disable-metadata --disable-auto-launch --database-url sqlite:///:memory: "$@"
