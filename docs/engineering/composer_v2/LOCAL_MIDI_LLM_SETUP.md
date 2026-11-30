# Local MIDI-LLM setup

The examined checkout is `93c660c7ce1e74c94a1cd8c3929b3d6f99e3039b` with local edits to select MPS/CPU and FP32 on Mac and to adjust FluidSynth argument order. The cached checkpoint is `slseanwu/MIDI-LLM_Llama-3.2-1B`, snapshot `8b82ab9ec144348900e9ea4623b123e0b12f60b3`. The existing environment uses Python 3.12.16, PyTorch 2.8.0, Transformers 4.57.1 and Mido 1.3.3. The process reported MPS and `torch.float32`.

Use the existing checkpoint directory and interpreter. On this machine there was no listener on the local inference ports at discovery. The installed CLI generated a MIDI file, and the local Web UI implementation also provides status, job, and media endpoints. Composer's adapter reuses the installed generation function in a warm process with no audio synthesis or saved prompt history. Model files are resolved from the supplied local path with offline loading.

```sh
export MIXROOM_MIDI_LLM_TOKEN="$(openssl rand -hex 32)"
"$MIDI_LLM_CHECKOUT/.venv/bin/python" tools/midi_llm_runtime.py \
  --checkout "$MIDI_LLM_CHECKOUT" --checkpoint "$MIDI_LLM_CHECKPOINT"
```

For the Python gateway and worker, use the existing local environment and set:

```sh
export COMPOSER_MIDI_LLM_ENABLED=true
export COMPOSER_MIDI_LLM_ENDPOINT=http://127.0.0.1:8788
export COMPOSER_MIDI_LLM_TOKEN="$MIXROOM_MIDI_LLM_TOKEN"
export COMPOSER_MIDI_LLM_PROGRAMS='{"0":"sfz.vsco.upright_piano"}'
```

The mapping is per client catalog. Associate an actual MIDI program with the matching available instrument. A `drums` entry is separate from pitched programs. The loopback server requires authentication, allows one request at a time, and deletes transient generation files. Cancellation abandons the response on the worker side. An inference already running on the model can finish before its slot frees, and its late output has no path to DAW mutation.

The adapter records when pitched material has an implicit program and requires an explicit compatible mapping to accept a generated track. It can move a complete phrase by octaves while retaining its internal intervals. For the percussion lane, General MIDI notes 35 and 36 are both bass drums. The adapter uses 36 only when the device explicitly labels it as kick, note 35 is unavailable and the rewrite preserves separate hits. [MIDI Association General MIDI](https://midi.org/general-midi-level-1) · [AMEI default drum map](https://amei-music.github.io/midi2.0-docs/amei-pdf/M2-125-UM_v1-0_Default-Drum-Note-Map-Profile.pdf)

This implementation assumes the backend can reach the inference process on the same host loopback. Docker-host forwarding and remote inference remain unverified. [Benchmark evidence](BENCHMARK_REPORT.md) · [License review](LICENSE_AND_PROVENANCE.md)
