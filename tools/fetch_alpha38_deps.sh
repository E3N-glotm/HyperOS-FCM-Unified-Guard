#!/usr/bin/env bash
# Exact dependency revisions from the previous successful production native build
# GitHub Actions run 41175477755, 2026-10-31.
set -euo pipefail
cd "$(dirname "$0")/../powerkeeper-runtime"
mkdir -p third_party/zygisk
pin() {
  local url=$1 dest=$2 sha=$3
  if [ ! -d "$dest/.git" ]; then git init -q "$dest"; git -C "$dest" remote add origin "$url"; fi
  git -C "$dest" fetch --depth 1 origin "$sha"
  git -C "$dest" checkout --detach "$sha"
  test "$(git -C "$dest" rev-parse HEAD)" = "$sha"
}
pin https://github.com/LSPosed/LSPlant.git third_party/lsplant b2f9279014091c83faac094c5fc7c5498261ace8
git -C third_party/lsplant submodule update --init --recursive --depth 1 lsplant/src/main/jni/external/dex_builder
test "$(git -C third_party/lsplant/lsplant/src/main/jni/external/dex_builder rev-parse HEAD)" = ac7fb2230954ee311808bad469b0db501f31bfb8
python3 backport_lsplant_init_safety.py
python3 backport_lsplant_init_safety.py --verify
pin https://github.com/LSPosed/Dobby.git third_party/dobby c1da0315d7a2069bde2ab432e45d4ab6df91237a
pin https://github.com/tukaani-project/xz-embedded.git third_party/xz-embedded ae63ae3a36ed01724674e8f3d750dc47bf125410
curl -fLsS --retry 2 https://raw.githubusercontent.com/topjohnwu/zygisk-module-sample/8ce26128f81baaed0b969aaf7f52f886b61af4ab/module/jni/zygisk.hpp -o third_party/zygisk/zygisk.hpp
printf '%s  %s\n' f8d55e8b4f89d418c5941afe62ce6a09ddec1f4afd9a1b0a01eb40a93310dd28 third_party/zygisk/zygisk.hpp | sha256sum -c -
printf '%s\n' 'Pinned previous production native dependency set verified'
