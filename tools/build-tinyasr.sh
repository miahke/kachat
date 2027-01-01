#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
revision=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
rust=1.93.0
source_dir=${TINYASR_SOURCE_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/kachat-tinyasr.XXXXXX")}
if [[ -z ${TINYASR_SOURCE_DIR:-} ]]; then
  trap 'rm -rf "$source_dir"' EXIT
  git -C "$source_dir" init --quiet
  git -C "$source_dir" remote add origin https://github.com/dkaraush/tinyasr.git
  git -C "$source_dir" sparse-checkout init --no-cone
  git -C "$source_dir" sparse-checkout set --no-cone /Cargo.toml /LICENSE /src/ /include/ /models/en-ru-uk.tzf.gz /models/silero_vad.onnx.gz
  git -C "$source_dir" fetch --quiet --depth=1 --filter=blob:none origin "$revision"
  git -C "$source_dir" checkout --quiet --detach FETCH_HEAD
fi
test "$(git -C "$source_dir" rev-parse HEAD)" = "$revision"
test -z "$(git -C "$source_dir" status --porcelain --untracked-files=no)"
(cd "$source_dir/models" && sha256sum -c <<'HASHES'
5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53  en-ru-uk.tzf.gz
4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13  silero_vad.onnx.gz
HASHES
)
ndk=${ANDROID_NDK_HOME:-${ANDROID_HOME:?ANDROID_HOME is required}/ndk/28.2.13676358}
[[ -f "$ndk/source.properties" ]] && grep -Fxq 'Pkg.Revision = 28.2.13676358' "$ndk/source.properties"
llvm="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
rustup toolchain install "$rust" --profile minimal
rustup target add --toolchain "$rust" aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
for entry in 'aarch64-linux-android:arm64-v8a:aarch64-linux-android29' 'armv7-linux-androideabi:armeabi-v7a:armv7a-linux-androideabi29' 'x86_64-linux-android:x86_64:x86_64-linux-android29'; do
  IFS=: read -r target abi clang <<< "$entry"
  # All supported Kachat ABIs; Rust C API symbols exported by a cdylib.
  linker_var=CARGO_TARGET_$(tr '[:lower:]-' '[:upper:]_' <<< "$target" | tr -d '\n')_LINKER
  extra_flags=""
  [[ "$abi" != armeabi-v7a ]] || extra_flags="-C target-feature=+neon,+vfp3"
  (cd "$source_dir" && env "$linker_var=$llvm/$clang-clang" "RUSTFLAGS=$extra_flags" cargo +"$rust" rustc --release --target "$target" --features c-api -- --crate-type cdylib)
  mapfile -t libs < <(find "$source_dir/target/$target/release/deps" -maxdepth 1 -name 'libtinyasr-*.so' -type f)
  [[ ${#libs[@]} -eq 1 ]]
  out="$root/flutter/android/app/src/main/jniLibs/$abi/libtinyasr.so"
  mkdir -p "$(dirname "$out")"
  install -m 0644 "${libs[0]}" "$out"
  "$llvm/llvm-strip" --strip-unneeded "$out"
  "$llvm/llvm-nm" --dynamic --defined-only "$out" | grep -q ' T tinyasr_load_file$'
  "$llvm/llvm-nm" --dynamic --defined-only "$out" | grep -q ' T tinyasr_file_next$'
  for symbol in tinyasr_session_new tinyasr_session_push tinyasr_session_finish tinyasr_session_free; do
    "$llvm/llvm-nm" --dynamic --defined-only "$out" | grep -q " T $symbol$"
  done
  "$llvm/llvm-readelf" -h "$out" | grep 'Machine:'
done
install -m 0644 "$source_dir/models/en-ru-uk.tzf.gz" "$root/flutter/assets/tinyasr/en-ru-uk.tzf.gz"
install -m 0644 "$source_dir/models/silero_vad.onnx.gz" "$root/flutter/assets/tinyasr/silero_vad.onnx.gz"
printf 'TinyASR native libraries and verified offline assets prepared.\n'
