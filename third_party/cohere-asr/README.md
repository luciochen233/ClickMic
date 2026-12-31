# cohere-asr

Runs the speech recognition models Cohere Transcribe 2 and Cohere Transcribe 2 nano in C, on the graphics processor of Macs with Apple silicon through Metal. ClickMic's helper program `helpers/cohere-transcribe` uses it.

- Source: <https://github.com/antirez/cohere-asr.c>, commit `41d2e04e75ed663a369b477e06eda7d29012f14f` (2026-12-10)
- Author: Salvatore Sanfilippo. License: MIT, see `LICENSE`.
- Left out: the command line program (`main.c`), the code for the processor (`cpu.c`) and for graphics cards of NVIDIA and AMD (`gpu.cu`, `gpu_parallel.h`), the word timing (`timing.c`), the download script, the tests and the Makefile. `scripts/build-cohere-helper.sh` builds it instead.

`gpu_kernels.h`, `ops.h` and `LICENSE` are unchanged. The kernels of the word timing stay in them and in `shaders.metal` and are never used.

## Changes

1. Removed word times, `mostly_cjk`, live recognition from a stream, decoding several parts at once, the reader for WAV files and standard input, the resampler, the measuring of times, and the functions that only CUDA, ROCm or the processor used. This touches `cohere_asr.c`, `cohere_asr.h`, `internal.h`, `backend.h`, `checkpoint.c`, `audio.c` and `metal.m`.
2. `cohere_load` has no number of threads, which Metal did not use.
3. A file that cannot be opened is named without its folder, so that the person's home folder does not reach the log.
4. Added `cohere_broken`. After an error of the graphics processor a context never answers again, so the helper ends and ClickMic starts it again.
5. `cohere_load` gets the paths of the files instead of a folder.
6. The weights can also come from a GGUF file with matrices as Q8_0 or Q5_K. `checkpoint.c` reads the file, `backend.h` and `metal.m` keep the matrices packed, and new kernels in `shaders.metal` unpack them while the model runs.
7. Added the add-on [cohere-transcribe-2.0-context-lora](https://huggingface.co/diarize-io/cohere-transcribe-2.0-context-lora) by Diarize for the larger model, which lets it read a list of words. `load_context` in `checkpoint.c` reads it, `multiply` in `cohere_asr.c` uses it. It was written from the description and the example on that page.
8. `cohere_transcribe` is now three steps: `cohere_cut` finds a quiet place in a long sound, `cohere_listen` runs the encoder, and `cohere_write` writes the text. The same sound can be written several times. With `choose`, the caller picks each piece of the text and can take pieces back.

## What was looked at

All files here were read before they were first built. There is no network code, no start of another program, no writing of files and no reading of environment variables or the home folder. The only files read are the ones that the caller names. The header of the model file is checked: every tensor has to lie inside the file and to have exactly the expected type and size.

The add-on is a file of PyTorch, a ZIP archive that is not compressed. Such a file can hold instructions in `data.pkl`. That part is never read: only the plain numbers next to it are, and their sizes are checked.

The shaders are compiled from the text inside the program when a model is loaded.
