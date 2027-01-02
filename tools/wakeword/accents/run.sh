#!/bin/sh
# usage: run.sh   everything after get.sh: clips, features, training, scores; finished steps are skipped
[ "$1" = "--help" ] && { sed -n 2p "$0"; exit 0; }
cd "$(dirname "$0")" || exit 1
py="venv/bin/python -u"; mkdir -p clips feats
step() { o="$1"; shift; [ -f "$o" ] && return 0; echo "== $(date +%H:%M:%S) $o"; $py "$@" || { echo "FAILED $o"; exit 1; }; }
[ -f texts/zh_ids.json ] || venv-zh/bin/python zhids.py texts/zh_ids.json || exit 1
./clips.sh || exit 1
step data/noise16k.npy ../noise.py
step feats/noise.npy feats.py silence:6000 feats/noise.npy 1 any 9
n=40
for g in us de zh; do step feats/${g}_pos_steps.npy feats.py clips/${g}_pos_test.npz feats/${g}_pos_steps.npy 1 steps 17; done
for g in us de zh; do n=$((n+1)); step feats/${g}_neg_test.npy feats.py clips/${g}_neg_test.npz feats/${g}_neg_test.npy 1 end $n; done
for g in us de zh; do n=$((n+1)); step feats/${g}_pos.npy feats.py clips/${g}_pos.npz feats/${g}_pos.npy 3 end $n; done
for g in us de zh; do n=$((n+1))
  step feats/${g}_negA.npy feats.py clips/${g}_neg.npz feats/${g}_negA.npy 2 end $n
  step feats/${g}_negB.npy feats.py clips/${g}_neg.npz feats/${g}_negB.npy 1 any $((n+20))
  step feats/${g}_neg.npy -c "import numpy as np; np.save('feats/${g}_neg.npy', np.concatenate([np.load('feats/${g}_neg%s.npy' % k) for k in 'AB']))"; done
# Real speech that must not wake it: read sentences (FLEURS) and meetings (AMI)
step feats/real_de_test.npy real.py data/fleurs_de_de_test.tar.gz feats/real_de_test.npy 3 31
step feats/real_zh_test.npy real.py data/fleurs_cmn_hans_cn_test.tar.gz feats/real_zh_test.npy 3 32
step feats/real_de_train.npy real.py data/fleurs_de_de_train.tar.gz feats/real_de_train.npy 8.5 33 noisy
step feats/real_zh_train.npy real.py data/fleurs_cmn_hans_cn_train.tar.gz feats/real_zh_train.npy 8.5 34 noisy
join() { s=""; for f in "$@"; do s="$s+$f"; done; echo "${s#+}"; }
m=data/ami/train-000
step feats/ami_trainA.npy real.py "$(join ${m}00* ${m}03* ${m}06* ${m}09* ${m}12* ${m}15* ${m}18* ${m}22*)" feats/ami_trainA.npy 30 51
step feats/ami_trainB.npy real.py "$(join ${m}02* ${m}05* ${m}08* ${m}11* ${m}14* ${m}17* ${m}20* ${m}24*)" feats/ami_trainB.npy 30 52
step feats/ami_choose.npy real.py "$(join data/ami/validation*.parquet)" feats/ami_choose.npy 12 53
step feats/ami_final.npy real.py "$(join data/ami/test*.parquet)" feats/ami_final.npy 12 54
step out/step15000.pt train.py out 15000 10 256
# Averaging a few versions is steadier than any single one. Each gets the setting where it wakes by mistake no more than the old one.
avg=$(join out/step5000.pt out/step6000.pt out/step7000.pt out/step8000.pt out/step9000.pt out/step10000.pt)
$py score.py choose ${OLD:-old.onnx} ${OLD:-old.onnx} out/step6000.pt out/step10000.pt out/step15000.pt "$avg" || exit 1
step out/orbit.onnx finish.py "$avg" 0.2 out/orbit.onnx    # 0.2: the "strict" setting score.py found for ours
$py score.py final ${OLD:-old.onnx} ${OLD:-old.onnx} out/orbit.onnx && $py compare.py 100 old=${OLD:-old.onnx} new=out/orbit.onnx
