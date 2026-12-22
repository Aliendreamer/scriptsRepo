"""Downloads the Z-Image-Turbo files (Apache 2.0, 12.2 GB) into /models, once.

A file gets its real name only after its checksum matched, so an existing file is complete. A broken
download continues where it stopped the next time.
"""
import hashlib
import os
import sys
import urllib.request

REPO = "https://huggingface.co/Comfy-Org/z_image_turbo/resolve/6fc90a3b1b653e935a0d175e260736de25b84df5/split_files/"
FILES = {
    "diffusion_models/z_image_turbo_int8_convrot.safetensors": "be517ebd47c912a5626a588e1aeea43e6be4a43c0cdcd2b48a2a780d9f358635",
    "text_encoders/qwen_3_4b_fp8_mixed.safetensors": "72450b19758172c5a7273cf7de729d1c17e7f434a104a00167624cba94f68f15",
    "vae/ae.safetensors": "afc8e28272cd15db3919bacdb6918ce9c1ed22e96cb12c4d5ed0fba823529e38",
}
CHUNK = 8 * 1024 * 1024


def fetch(name: str, sha256: str, root: str = "/models") -> None:
    target = os.path.join(root, name)
    if os.path.exists(target):
        print(f"have {name}", flush=True)
        return
    os.makedirs(os.path.dirname(target), exist_ok=True)
    part = target + ".part"
    digest = hashlib.sha256()
    done = 0
    if os.path.exists(part):
        with open(part, "rb") as f:
            while data := f.read(CHUNK):
                digest.update(data)
                done += len(data)
    request = urllib.request.Request(REPO + name, headers={"Range": f"bytes={done}-"} if done else {})
    with urllib.request.urlopen(request, timeout=60) as response:
        if done and response.status != 206:  # the server sends the whole file again
            digest, done = hashlib.sha256(), 0
        with open(part, "ab" if done else "wb") as f:
            print(f"downloading {name} from byte {done}", flush=True)
            while data := response.read(CHUNK):
                f.write(data)
                digest.update(data)
    if digest.hexdigest() != sha256:
        os.remove(part)
        sys.exit(f"wrong checksum for {name}; removed, run again")
    os.replace(part, target)
    print(f"done {name}", flush=True)


if __name__ == "__main__":
    for file, checksum in FILES.items():
        fetch(file, checksum)
