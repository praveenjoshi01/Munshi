#!/bin/bash
# Fetches the llama.cpp runtime that Munshi bundles (macOS, Apple silicon) into vendor/engine/.
# Run once after cloning, before scripts/build.sh. The archive is checked against a fixed SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."

TAG=b13358
URL="https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-bin-macos-arm64.tar.gz"
SHA=284cb96e84cfe0102c3d47f0f28fca7098fb5c35aa320a63e8f349e44d2a332f
DIR="vendor/llama-$TAG"
FILES="llama-server LICENSE libllama-server-impl.dylib libllama-common.1.dylib libmtmd.1.dylib libllama.1.dylib
       libggml.1.dylib libggml-cpu.1.dylib libggml-blas.1.dylib libggml-metal.1.dylib libggml-rpc.1.dylib libggml-base.1.dylib"

mkdir -p "$DIR"
if [ ! -f "$DIR/llama.tar.gz" ]; then
    echo "Downloading $URL"
    curl -fL --retry 3 -o "$DIR/llama.tar.gz.part" "$URL"
    mv "$DIR/llama.tar.gz.part" "$DIR/llama.tar.gz"
fi
echo "$SHA  $DIR/llama.tar.gz" | shasum -a 256 -c -
tar -xzf "$DIR/llama.tar.gz" -C "$DIR"

rm -rf vendor/engine && mkdir -p vendor/engine
for f in $FILES; do cp -L "$DIR/llama-$TAG/$f" vendor/engine/; done
chmod +x vendor/engine/llama-server
echo "Engine ready in vendor/engine/"
