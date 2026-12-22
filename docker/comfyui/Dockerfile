# ComfyUI v0.49.0 on the official PyTorch image, without extra nodes. Both are pinned.
FROM pytorch/pytorch:2.15.0-cuda13.2-cudnn9-runtime@sha256:924707fa828f821c9a82d987b405675df6369eee5ce368aece6757b025ffcde5
ADD https://github.com/comfyanonymous/ComfyUI.git#81ede5430d11d1b4020e8bf0d84fbf990896696e /opt/ComfyUI
# --break-system-packages: the base image keeps torch in its system Python, and so do we.
RUN pip install --no-cache-dir --break-system-packages -r /opt/ComfyUI/requirements.txt \
  && useradd --uid 1500 --create-home comfy \
  && install -d -o comfy -g comfy /models /work
COPY fetch_models.py /opt/fetch_models.py
WORKDIR /opt/ComfyUI
USER comfy
# --offline: no calls to the internet. --disable-metadata: the prompt is not written into a picture.
ENTRYPOINT ["python", "main.py", "--listen", "0.0.0.0", "--base-directory", "/work", "--models-directory", "/models", \
  "--disable-all-custom-nodes", "--offline", "--disable-metadata", "--disable-auto-launch", "--database-url", "sqlite:///:memory:"]
