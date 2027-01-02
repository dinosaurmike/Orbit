# The name detector, second version: more accents, and children

The first `orbit.onnx` learned its name from American voices only. This one also learned from German
and Mandarin speakers, and from voices raised to a child's pitch. It's the same method and it runs in
the same code (`OrbitEar.kt`); the network is a little bigger (1.8 MB instead of 0.9).

## Old and new, side by side

The same 100 clips per row for both, half of them echoey, all noisy. All synthetic, from voices that
weren't used for training. "Caught" means what it means in the app: two 80 ms steps in a row at 0.5
or more.

| | Old | New |
|---|---|---|
| American voices, "Hey Orbit" | 92% | 94% |
| American voices, all names | 74% | 73% |
| American voices at a child's pitch, "Hey Orbit" | 52% | 85% |
| German voice, "Hey Orbit" | 45% | 92% |
| German voice, just "Orbit" | 6% | 65% |
| German voice at a child's pitch, "Hey Orbit" | 13% | 88% |
| Mandarin speakers, "Hey Orbit" the English way | 66% | 88% |
| Mandarin speakers, "Hey Orbit" the Chinese way (嘿，歐比特) | 3% | 85% |
| The same at a child's pitch | 0% | 77% |
| The same from another speech maker | 0% | 98% |
| Woke wrongly: 600 phrases without the name, half of them sound-alikes ("Barbie", "or maybe", "ob ihr mitkommt") | 3 | 4 |

False alarms, on recordings that were only used for this final count:

| | Old | New |
|---|---|---|
| Everyday sound (openWakeWord's ACAV100M features), 124 hours | 2 | 5 |
| Conversation and music (openWakeWord's validation set), 5.3 hours* | 1 | 1 |
| Meetings, one microphone across the room (AMI), 8.7 hours | 2 | 2 |
| Sentences read aloud, German (FLEURS), 1.4 hours | 0 | 0 |
| Sentences read aloud, Mandarin (FLEURS), 1.4 hours | 0 | 1 |

\* also used for choosing the model, like in the first version. On the other recordings used for
choosing (as many hours again) it was 8 and 3 for everyday sound, 2 and 0 for meetings.

So: about as quiet as before, as far as such small numbers can tell.

The first version's own tests, with American voices:

| | Old | New |
|---|---|---|
| Name, then quiet (`../pair_test.py`), 300 clips | 96% | 96% |
| Name with a request straight after, 300 clips | 94% | 93% |
| Names caught in a 3-minute continuous stream (`../stream_test.py`) | 27 of 30 | 29 of 30 |

And in the app's own `OrbitEar` on a Pixel 7 (Android 17), fed with sound files (no microphone or room in
between) of voices not used for training:

| | Old | New |
|---|---|---|
| "Hey Orbit", American voices | 10 of 12 | 12 of 12 |
| "Hey Orbit", German voice | 2 of 12 | 5 of 12 |
| "Hey Orbit", Mandarin speakers | 0 of 12 | 12 of 12 |
| Other phrases in the three languages | 0 of 45 | 0 of 45 |
| Time per 80 ms step | 5 to 9 ms | 5 to 11 ms |

The German test voice is Kerstin in two versions, `kerstin-low` and `kerstin-medium`; the low one is the
weak spot described below.

What's still weak: only six German speakers were to be had. One test voice (Piper's `kerstin-low`)
is caught only 28% of the time (old: 5%), while the same speaker's `kerstin-medium` gets 100%
(old: 80%). Child voices are adult voices raised in pitch, not real children.

## Steps

Needs Linux, about 45 GB of disk, 16 GB of memory and about 4 hours on 16 CPU threads (no GPU).

```sh
cd tools/wakeword/accents
python3.12 -m venv venv && venv/bin/pip install --index-url https://download.pytorch.org/whl/cpu torch
venv/bin/pip install --no-deps openwakeword==0.6.0 piper-tts==1.3.0
venv/bin/pip install onnxruntime onnx scipy soundfile tqdm requests pyarrow scikit-learn "misaki[zh]"
python3.12 -m venv venv-zh && venv-zh/bin/pip install "piper-tts[zh]==1.9.3"   # this one reads Chinese
./get.sh                                                  # downloads; stop and restart as you like
git show e616359:app/src/main/assets/wake/orbit.onnx > old.onnx   # the first version, to compare with
./run.sh                                                  # everything else; finished steps are skipped
```

`run.sh` ends with the two tables above. The result is `out/orbit.onnx`.

* `say.py` makes the clips (`texts/`; the English ones are `../pos.txt` and `../neg.txt`), `clips.sh`
  says who says what: which voices train and which only test.
* `feats.py` adds room echo and noise with `../feat.py`; `real.py` does the same for real recordings.
* `train.py` trains, `score.py` compares versions, `finish.py` builds the chosen sensitivity into the
  file so that the app's 0.5 stays right, `compare.py` plays the same clips to two models.

## What we learned

* More accents alone made false alarms on real conversation go up (1 to 4 in 5.3 hours), although on
  124 hours of online video it was as quiet as the old one. 46 hours of recorded meetings as
  "not Orbit" examples brought that back down. Online video is a poor stand-in for people talking in
  a room, so test on real conversation.
* One version is luck, the average of six is steadier.
* Weighing false alarms more heavily (20 or 30 instead of 10) made it deaf rather than careful.
* Piper's German `mls` voices (236 speakers) look tempting, but a speech recognizer only understood
  18% of their words, so they aren't used.

## Credits

Besides those in [the first version](../README.md): [Kokoro 82M v1.1-zh](https://huggingface.co/hexgrad/Kokoro-82M-v1.1-zh)
(Apache 2.0) for the Mandarin speakers. Piper's German voices: Thorsten and Kerstin (CC0), Eva K,
Karlsson and Ramona from the M-AILABS dataset (its own license, free for any use); Chaowen for
Mandarin. [FLEURS](https://huggingface.co/datasets/google/fleurs) and the
[AMI meeting corpus](https://huggingface.co/datasets/edinburghcstr/ami) (both CC BY 4.0).
