# Helper Utilities

## sandbox-ctl

A flexible, generalized wrapper for running any command-line or graphical binary as systemd transient service or Bubblewrap (`bwrap`) container with persistent home directory mapping, sandboxed install/uninstall hooks, X11/Wayland display sharing, Pipewire/PulseAudio sound support, and SSH agent forwarding.

```bash
./scripts/sandbox-ctl install <app_name>
```

Documentation: [sandbox-ctl.md](sandbox-ctl.md)


## local-router.py

FastAPI web application that unifies local inference services into a single OpenAI-compatible port (21080) and routes.

Operates token tracking, cost estimations, text tables (`/usage?format=text`), and Prometheus scraping endpoints (`/metrics`).

Documentation: [router.md](../inference/router.md)


## Other Scripts

- **`scripts/local-download.sh`**: Intelligent downloader for local AI models (LLMs, Embeddings, Reranker, Whisper STT) featuring caching, Hugging Face Hub downloads, and automated GGUF quantization.
- **`scripts/download-helper.py`**: Python helper utility supporting model MTP tensor merging (`merge-mtp`) and agent skills context generation (`benchmark-context`).
- **`scripts/strata-launcher.py`**: runtime half of the strata service, `assistants/local-chat-strata.sh install` copies it next to the unit

- **[Benchmarks](../benchmarks/index.md)**: Local inference and Strata benchmark scripts, reports, and results.
- **`tests/`**: Automated test suite directory housing integration and performance test scripts (`test-local-router-usage.py`, `test-local-memory.py`, `test-fim-perf.py`).
- **`scripts/tiktoken_count.py`** / **`scripts/tiktoken_tps_sim.py`**: Calibrates timeout thresholds and measures token counts of input texts using OpenAI-compatible counts.


### `local-download.sh`

An intelligent Bash utility to download local AI models (LLM, Embeddings, Reranker, Whisper Speech-to-Text) to a target directory. It utilizes local cache fallbacks, Hugging Face Hub (`hf download`) integration, and handles local GGUF conversion & quantization for the reranker if pre-converted assets are unavailable.

```bash
./scripts/local-download.sh <target_model_dir> --all
```

### `download-helper.py`

Unified Python helper script executed by `local-download.sh` and assistant control scripts. Provides subcommands for MTP model tensor merging (`merge-mtp`) and agent skills context generation (`benchmark-context`).

```bash
# Merge MTP auxiliary head tensors into base GGUF model:
python3 scripts/download-helper.py merge-mtp <base_model.gguf> <mtp_tensors.gguf> <output_model_mtp.gguf>

# Download skills and build benchmark context file:
python3 scripts/download-helper.py benchmark-context --output <output_file.md>
```

### `tiktoken_count.py`

A Python utility for counting tokens in text files or strings using the `tiktoken` library (consistent with OpenAI models).

```bash
python3 scripts/tiktoken_count.py <file_or_string>
```

### `tiktoken_tps_sim.py`

Simulates token-per-second (TPS) throughput for various models to help calibrate timeout settings and performance expectations.

