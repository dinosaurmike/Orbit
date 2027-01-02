#!/bin/sh
# usage: get.sh   downloads the training data into this folder; finished files are skipped, partial ones resumed
[ "$1" = "--help" ] && { sed -n 2p "$0"; exit 0; }
cd "$(dirname "$0")" || exit 1
mkdir -p oww voices/kokoro data/rir data/ami clips feats
hf=https://huggingface.co
get() { # file url [sha256]
  if [ -f "$1.ok" ]; then echo "have $1"; return 0; fi
  echo "$(date '+%H:%M:%S') getting $1"
  for try in 1 2 3; do curl -fL -C - --retry 3 -o "$1" "$2" && break; [ "$try" = 3 ] && { echo "FAILED $1"; exit 1; }; done
  if [ -n "$3" ]; then [ "$(sha256sum "$1" | cut -c1-64)" = "$3" ] || { echo "BAD CHECKSUM $1"; exit 1; }; fi
  touch "$1.ok"; echo "done $1 $(stat -c %s "$1") bytes"
}
lfs() { curl -fsS "$hf/api/$1/tree/main/$(dirname "$2")" | jq -r --arg p "$2" '.[] | select(.path==$p) | .lfs.oid // ""'; }
sets=datasets/davidscripka/openwakeword_features
for m in melspectrogram embedding_model; do get "oww/$m.onnx" "https://github.com/dscripka/openWakeWord/releases/download/v0.5.1/$m.onnx"; done
get voices/libritts_r.onnx "$hf/rhasspy/piper-voices/resolve/main/en/en_US/libritts_r/medium/en_US-libritts_r-medium.onnx" "$(lfs models/rhasspy/piper-voices en/en_US/libritts_r/medium/en_US-libritts_r-medium.onnx)"
get voices/libritts_r.onnx.json "$hf/rhasspy/piper-voices/resolve/main/en/en_US/libritts_r/medium/en_US-libritts_r-medium.onnx.json"
for v in eva_k/x_low karlsson/low ramona/low thorsten/low thorsten/medium thorsten/high thorsten_emotional/medium kerstin/low kerstin/medium; do
  f="de_DE-$(echo "$v" | tr / -).onnx"; p="de/de_DE/$v/$f"
  get "voices/$f" "$hf/rhasspy/piper-voices/resolve/main/$p" "$(lfs models/rhasspy/piper-voices "$p")"
  get "voices/$f.json" "$hf/rhasspy/piper-voices/resolve/main/$p.json"
done
for v in chaowen huayan xiao_ya; do  # the last two are only for testing
p=zh/zh_CN/$v/medium/zh_CN-$v-medium.onnx
get voices/zh_CN-$v-medium.onnx "$hf/rhasspy/piper-voices/resolve/main/$p" "$(lfs models/rhasspy/piper-voices "$p")"
get voices/zh_CN-$v-medium.onnx.json "$hf/rhasspy/piper-voices/resolve/main/$p.json"
done
k=onnx-community/Kokoro-82M-v1.1-zh-ONNX
get voices/kokoro/model.onnx "$hf/$k/resolve/main/onnx/model.onnx" "$(lfs "models/$k" onnx/model.onnx)"
get voices/kokoro/tokenizer.json "$hf/$k/resolve/main/tokenizer.json"
for v in $(curl -fsS "$hf/api/models/$k/tree/main/voices" | jq -r '.[].path'); do get "voices/kokoro/$(basename "$v")" "$hf/$k/resolve/main/$v"; done
get data/validation_set_features.npy "$hf/$sets/resolve/main/validation_set_features.npy" "$(curl -fsS "$hf/api/$sets/tree/main" | jq -r '.[] | select(.path=="validation_set_features.npy") | .lfs.oid')"
for r in $(curl -fsS "$hf/api/datasets/davidscripka/MIT_environmental_impulse_responses/tree/main/16khz" | jq -r '.[].path'); do get "data/rir/$(basename "$r")" "$hf/datasets/davidscripka/MIT_environmental_impulse_responses/resolve/main/$r"; done
get data/audioset00.parquet "$hf/datasets/agkphysics/AudioSet/resolve/main/data/bal_train/00.parquet" "$(lfs datasets/agkphysics/AudioSet data/bal_train/00.parquet)"
for l in de_de cmn_hans_cn; do for s in test train; do p="data/$l/audio/$s.tar.gz"; get "data/fleurs_${l}_$s.tar.gz" "$hf/datasets/google/fleurs/resolve/main/$p" "$(lfs datasets/google/fleurs "$p")"; done; done
part() { # file first-byte last-byte: a piece of the 2000 hours of everyday sound
  [ -f "$1.ok" ] && { echo "have $1"; return 0; }
  curl -fL --retry 3 -r "$2-$3" -o "$1" "$hf/$sets/resolve/main/openwakeword_features_ACAV100M_2000_hrs_16bit.npy"
  [ "$(stat -c %s "$1")" = $(($3 - $2 + 1)) ] && touch "$1.ok" || { echo "FAILED $1"; exit 1; }
}
part data/acav_part.npy 0 3072000127          # windows 0 to 999,999: training
part data/acav_more.bin 3072000128 8294400127 # 1,000,000 more for training, then 2 x 350,000 for choosing and for the end
for n in 00 02 03 05 06 08 09 11 12 14 15 17 18 20 22 24; do f="train-000$n-of-00027"; get "data/ami/$f.parquet" "$hf/datasets/edinburghcstr/ami/resolve/main/sdm/$f.parquet"; done
for n in 0 1 2 3 4; do f="validation-0000$n-of-00005"; get "data/ami/$f.parquet" "$hf/datasets/edinburghcstr/ami/resolve/main/sdm/$f.parquet"; done
for n in 0 1 2 3; do f="test-0000$n-of-00004"; get "data/ami/$f.parquet" "$hf/datasets/edinburghcstr/ami/resolve/main/sdm/$f.parquet"; done
echo "ALL DONE"
