#!/bin/sh
# usage: clips.sh   makes all training and test clips into clips/; finished files are skipped
[ "$1" = "--help" ] && { sed -n 2p "$0"; exit 0; }
cd "$(dirname "$0")" || exit 1
de=de_DE-eva_k-x_low+de_DE-karlsson-low+de_DE-ramona-low+de_DE-thorsten-low+de_DE-thorsten-medium+de_DE-thorsten-high+de_DE-thorsten_emotional-medium
ker=de_DE-kerstin-low+de_DE-kerstin-medium
say() { o="clips/$1.npz"; shift; [ -f "$o" ] && { echo "have $o"; return 0; }; echo "== $(date +%H:%M:%S) $o"
  venv/bin/python3 -u say.py "clips/part.npz" "$@" && mv clips/part.npz "$o" || { echo "FAILED $o"; exit 1; }; }
# name             count seed child groups (test clips: speakers and German voices never used in training)
say us_pos_test     900 103 0.3 pos.txt:piper:libritts_r:800-904
say de_pos_test     900 113 0.3 pos_de.txt:piper:$ker:- pos_de_ipa.txt:piper:libritts_r:800-904
say zh_pos_test     900 123 0.3 pos_zh.txt:kokoro:zh:0-10 pos_zh.txt:kokoro:zh:90-100 pos_zh_en.txt:kokoro:ipa:0-10 pos_zh_en.txt:kokoro:ipa:90-100 pos_zh_ipa.txt:piper:libritts_r:800-904
say us_neg_test     900 106 0.2 neg.txt:piper:libritts_r:800-904
say de_neg_test     900 116 0.2 neg_de.txt:piper:$ker:- test_de.txt:piper:$ker:-
say zh_neg_test     900 126 0.2 neg_zh.txt:kokoro:zh:0-10 neg_zh.txt:kokoro:zh:90-100 test_zh.txt:kokoro:zh:0-10 test_zh.txt:kokoro:zh:90-100
say us_pos         6000 101 0.3 pos.txt:piper:libritts_r:0-800
say de_pos         6000 111 0.35 pos_de.txt:piper:$de:- pos_de_ipa.txt:piper:libritts_r:0-800
say zh_pos         6000 121 0.4 pos_zh.txt:kokoro:zh:10-90 pos_zh_en.txt:kokoro:ipa:10-90 pos_zh_ipa.txt:piper:libritts_r:0-800
say us_neg         9000 104 0.2 neg.txt:piper:libritts_r:0-800
say de_neg         5000 114 0.3 neg_de.txt:piper:$de:-
say zh_neg         5000 124 0.3 neg_zh.txt:kokoro:zh:10-90 neg_zh.txt:kokoro:zh:10-90 neg_zh.txt:kokoro:zh:10-90 neg_zh.txt:piper:zh_CN-chaowen-medium:-
echo "ALL CLIPS DONE"
