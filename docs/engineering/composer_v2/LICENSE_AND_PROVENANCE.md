# License and provenance

The inspected MIDI-LLM repository includes the Llama 3.2 Community License. The cached Llama-derived checkpoint's model card identifies the same license and describes a 1.4B-parameter model with AMT-derived MIDI tokens. The authors report MusicPile and GigaMIDI during continued pretraining, then LakhMIDI and MidiCaps during supervised fine-tuning. These are the upstream disclosures. The underlying dataset rights and content-level provenance were outside this verification. [Code license](https://github.com/slSeanWU/MIDI-LLM/blob/93c660c7ce1e74c94a1cd8c3929b3d6f99e3039b/LICENSE.md) · [Checkpoint model card](https://huggingface.co/slseanwu/MIDI-LLM_Llama-3.2-1B)

The repository changes contain only Mixroom integration code and original deterministic fixtures. Inference uses files already present locally. Mido is the lightweight Standard MIDI File parsing dependency. The pattern library and producer-trained mix models retain their existing provenance. [Mido](https://mido.github.io/mido/files/midi.html) · [Pattern documentation](../../../backend/ai_agent/README.md)

Commercial redistribution or shipping of the checkpoint remains gated on review of the exact checkpoint, applicable Llama license and use policy, attribution and notice requirements, and reported training data. The experimental provider is disabled by default.
