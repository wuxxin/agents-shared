#!/usr/bin/env bash
# local-chat-strata.sh - Manage local Strata OpenAI API systemd user service for Chat and Vision
#
# Usage: local-chat-strata.sh <command> [args...]
#
# Manages a systemd user service (local-chat-strata.service) running Strata serving
# Qwen3.8-Flash-Next on AMD RDNA3 (Navi 31 / RX 7900 XTX).

set -euo pipefail

# Paths

SYSTEMD_USER_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
STRATA_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/strata"
SERVICE_NAME="local-chat-strata"
SERVICE_FILE="${SYSTEMD_USER_DIR}/${SERVICE_NAME}.service"
ENV_FILE="${ENV_FILE:-${SYSTEMD_USER_DIR}/${SERVICE_NAME}.env}"
CONFIG_FILE="${SYSTEMD_USER_DIR}/${SERVICE_NAME}-config.json"
LAUNCHER_FILE="${SYSTEMD_USER_DIR}/${SERVICE_NAME}-launcher.py"
TUNING_TABLE_FILE="${STRATA_STATE_DIR}/${SERVICE_NAME}-hipblaslt.txt"

# Engine, Vision, and Script Binaries
STRATA_ENGINE_BIN="${STRATA_ENGINE_BIN:-/usr/lib/strata/engine/strata}"
STRATA_VISION_BIN="${STRATA_VISION_BIN:-/usr/lib/strata/engine/strata-vision-hip}"
STRATA_VISION_CPU_BIN="${STRATA_VISION_CPU_BIN:-/usr/lib/strata/engine/strata-vision}"
STRATA_SERVER_SCRIPT="${STRATA_SERVER_SCRIPT:-/usr/share/strata/terminal/serve/server.py}"
export STRATA_MODELS_DIR="${LCHAT_STRATA_MODEL_DIR:-${LOCAL_MODELS_DIR:-/data/public/machine-learning/models}/strata/swift15_iq3s}"
export STRATA_TOOLS_DIR="${STRATA_TOOLS_DIR:-/usr/share/strata/terminal/tools}"
export STRATA_DATA_DIR="${STRATA_DATA_DIR:-/usr/share/strata/terminal/data}"

# Hardware, ROCm, and Strata Execution Tuning Constants (AMD Navi 31 / RX 7900 XTX)
export ROCM_PATH="${ROCM_PATH:-/opt/rocm}"
export HIP_PATH="${HIP_PATH:-/opt/rocm}"
export STRATA_HIPBLASLT_TUNING="${STRATA_HIPBLASLT_TUNING:-${TUNING_TABLE_FILE}}"
export STRATA_SCORES_THREAD=1
export STRATA_WMMA_GEMM=1
export STRATA_PF_GEMM=1
export STRATA_PF_PAD=1
export STRATA_PF_FUSED=1
export STRATA_PF_F16=1
export STRATA_PF_DM16=1
export STRATA_HC_UPMIX=1
export STRATA_PF_HCDOWN=1
export STRATA_CVEC_FUSE=1
export STRATA_PF_HC_REGION=1
export STRATA_PLE_COMPACT=1
export STRATA_PLE_COPY_STREAM=1
export STRATA_PREFILL_WARM=1
export STRATA_PREFILL_AUTO_MAX=24576
export STRATA_PREFILL_RING=512
export STRATA_PREFILL_ROUTED_STREAM=1
export STRATA_EMB_REUSE_ACCOUNT=1
export STRATA_GDN_HEAD=1
export STRATA_GDN_PP=2
export STRATA_GDN_CONVL2=2
export STRATA_GDN_NOY=1
export STRATA_HIP_WMMA=1
export STRATA_PA_FAST=1
export STRATA_SELECT_WMMA=1
export STRATA_Q8_PACKED=1
export STRATA_MMVF_ROWS=1
export STRATA_ATTN_LANECELL=1
export STRATA_ATTN_MERGE_V2=1
export STRATA_EXPERT_V2=1
export STRATA_TSUM=1
export STRATA_LFUSE=1
export STRATA_GDN_SPLIT=1
export STRATA_QFUSE=1
export STRATA_PLE_BATCH=1
export STRATA_SMALL_UNR=3
export STRATA_GR_Q32_G=2
export STRATA_GR_Q8_PFS=1
export STRATA_GR_FUSED=1
export STRATA_HEAD_MIX_MULTI=1
export STRATA_FUSE_HITS=1
export STRATA_FUSE_WAIT=1
export STRATA_VERIFY_QDEDUP=1
export STRATA_SPEC_COST=1
export STRATA_FUSE_HEAD_GR=1
export STRATA_NORM_ROPE=1
export HSA_USERPTR_FOR_PAGED_MEM=1
export PYTHONUNBUFFERED=1
export STRATA_REQUEST_LINES=1
export STRATA_MEMORY_LIMIT_MIB=0
export STRATA_SLOT_RAM_RESERVE_GIB="${STRATA_SLOT_RAM_RESERVE_GIB:-8}"
export STRATA_RESIDENT_HEADROOM_GIB=0
export STRATA_SH_STREAM=0
export STRATA_ARENA_RELEASE=0
# Default configuration values

load_env() {
    # Capture environment overrides passed by caller
    local env_lchat_port="${LCHAT_STRATA_PORT:-}"
    local env_lchat_host="${LCHAT_STRATA_HOST:-}"
    local env_lchat_device="${LCHAT_STRATA_DEVICE:-}"
    local env_lchat_model="${LCHAT_STRATA_MODEL:-}"
    local env_lchat_ple_model="${LCHAT_STRATA_PLE_MODEL:-}"
    local env_lchat_pack="${LCHAT_STRATA_PACK:-}"
    local env_lchat_mmproj="${LCHAT_STRATA_MMPROJ:-}"
    local env_lchat_mtp="${LCHAT_STRATA_MTP:-}"
    local env_lchat_mtp_vocab="${LCHAT_STRATA_MTP_VOCAB:-}"
    local env_lchat_esp="${LCHAT_STRATA_ESP:-}"
    local env_lchat_esp_scale="${LCHAT_STRATA_ESP_SCALE:-}"
    local env_lchat_esp_layers="${LCHAT_STRATA_ESP_LAYERS:-}"
    local env_lchat_temp="${LCHAT_STRATA_TEMPERATURE:-}"
    local env_lchat_repeat="${LCHAT_STRATA_REPEAT_PENALTY:-}"
    local env_lchat_top_p="${LCHAT_STRATA_TOP_P:-}"
    local env_lchat_top_k="${LCHAT_STRATA_TOP_K:-}"
    local env_lchat_pcie_frac="${LCHAT_STRATA_PCIE_FRAC:-}"
    local env_lchat_adapt_every="${LCHAT_STRATA_ADAPT_EVERY:-}"
    local env_lchat_adapt_decay="${LCHAT_STRATA_ADAPT_DECAY:-}"
    local env_lchat_tokenizer_dir="${LCHAT_STRATA_TOKENIZER_DIR:-}"
    local env_lchat_chat_template_kwargs="${LCHAT_STRATA_CHAT_TEMPLATE_KWARGS:-}"
    local env_lchat_ple_io="${LCHAT_STRATA_PLE_IO:-}"
    local env_lchat_max_context="${LCHAT_STRATA_MAX_CONTEXT:-}"
    local env_lchat_prefill="${LCHAT_STRATA_PREFILL:-}"
    local env_lchat_ram_budget="${LCHAT_STRATA_EXPERT_RAM_BUDGET:-}"
    local env_lchat_prompt_cache="${LCHAT_STRATA_PROMPT_CACHE:-}"
    local env_lchat_conv_slots="${LCHAT_STRATA_CONV_CACHE_SLOTS:-}"
    local env_lchat_conv_mib="${LCHAT_STRATA_CONV_CACHE_MIB:-}"
    local env_lchat_conv_min_free="${LCHAT_STRATA_CONV_CACHE_MIN_FREE_MIB:-}"
    local env_lchat_conv_min_tokens="${LCHAT_STRATA_CONV_CACHE_MIN_TOKENS:-}"
    local env_lchat_conv_park_gain="${LCHAT_STRATA_CONV_CACHE_PARK_GAIN:-}"
    local env_lchat_conv_spill_dir="${LCHAT_STRATA_CONV_SPILL_DIR:-}"
    local env_lchat_conv_spill_mib="${LCHAT_STRATA_CONV_SPILL_MIB:-}"
    local env_lchat_conv_spill_persist="${LCHAT_STRATA_CONV_SPILL_PERSIST:-}"
    local env_lchat_spec="${LCHAT_STRATA_SPEC:-}"
    local env_lchat_spec_min_p="${LCHAT_STRATA_SPEC_MIN_P:-}"
    local env_lchat_suffix_draft="${LCHAT_STRATA_SUFFIX_DRAFT:-}"
    local env_lchat_lookup_chain="${LCHAT_STRATA_LOOKUP_CHAIN:-}"
    local env_lchat_drafting="${LCHAT_STRATA_DRAFTING:-}"
    local env_lchat_draft_model="${LCHAT_STRATA_DRAFT_MODEL:-}"
    local env_lchat_batch_mtp_fused="${LCHAT_STRATA_BATCH_MTP_FUSED:-}"
    local env_lchat_adapt_async="${LCHAT_STRATA_ADAPT_ASYNC:-}"
    local env_lchat_adapt_every="${LCHAT_STRATA_ADAPT_EVERY:-}"
    local env_lchat_adapt_swaps="${LCHAT_STRATA_ADAPT_SWAPS:-}"
    local env_lchat_kv="${LCHAT_STRATA_KV:-}"
    local env_lchat_kv_resident="${LCHAT_STRATA_KV_RESIDENT:-}"
    local env_lchat_kv_grow="${LCHAT_STRATA_KV_GROW:-}"
    local env_lchat_slot_save_path="${LCHAT_STRATA_SLOT_SAVE_PATH:-}"
    local env_lchat_expert_cache="${LCHAT_STRATA_EXPERT_CACHE:-}"
    local env_lchat_vram_reserve="${LCHAT_STRATA_VRAM_RESERVE_MIB:-}"
    local env_lchat_speed="${LCHAT_STRATA_SPEED:-}"
    local env_lchat_vision="${LCHAT_STRATA_VISION:-}"
    local env_lchat_vision_tokens="${LCHAT_STRATA_VISION_TOKENS:-}"
    local env_lchat_profile_save="${LCHAT_STRATA_EXPERT_PROFILE_SAVE:-}"
    local env_lchat_alias="${LCHAT_STRATA_ALIAS:-}"
    local env_lchat_aliases="${LCHAT_STRATA_ALIASES:-}"
    local env_lchat_extra_args="${LCHAT_STRATA_EXTRA_ARGS:-}"
    local env_lchat_idle_unload="${LCHAT_STRATA_IDLE_UNLOAD:-}"
    local env_lchat_idle_cache_clear="${LCHAT_STRATA_IDLE_CACHE_CLEAR:-}"

    # Default server settings (matching local-chat on port 20080 for drop-in replacement)
    LCHAT_STRATA_PORT=20080
    LCHAT_STRATA_HOST=127.0.0.1
    LCHAT_STRATA_DEVICE="0"

    # Native Strata layout paths
    local base_m_dir="${LCHAT_STRATA_MODEL_DIR:-${LOCAL_MODELS_DIR:-/data/public/machine-learning/models}/strata/swift15_iq3s}"

    local def_model="${base_m_dir}/models/swift-IQ3_S/Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00001-of-00002.gguf"
    local def_ple="${base_m_dir}/models/swift-IQ3_S/Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00002-of-00002.gguf"
    local def_pack="${base_m_dir}/packs/swift-iq3_s"
    local def_mmproj="${base_m_dir}/models/mmproj-Swift-Qwen3.8-Flash-Next-BF16.gguf"
    local def_mtp="${base_m_dir}/mtp/rt"
    # Prefer the package's canonical copy (identical bytes to the HF refusal
    # projection, by upstream design); the model-dir copy is the legacy fallback
    # for hosts where the terminal/data tree is absent.
    local def_esp="${STRATA_DATA_DIR}/experimental-speed-projection/Qwen3.8-Flash-Next-experimental-speed-projection.gguf"
    [[ ! -f "$def_esp" ]] && def_esp="${LOCAL_MODELS_DIR:-/data/public/machine-learning/models}/strata/projections/Qwen3.8-Flash-Next-experimental-speed-projection.gguf"

    # Default model files (clean un-ablated Swift 1.5 GSQ-RCO)
    LCHAT_STRATA_MODEL="$def_model"
    LCHAT_STRATA_PLE_MODEL="$def_ple"
    LCHAT_STRATA_PACK="$def_pack"
    LCHAT_STRATA_MMPROJ="$def_mmproj"
    LCHAT_STRATA_MTP="$def_mtp"
    LCHAT_STRATA_MTP_VOCAB="" # empty = default full bilingual/multilingual draft_vocab.bin (skips english-only drafter)
    LCHAT_STRATA_ESP="$def_esp"
    LCHAT_STRATA_ESP_SCALE="1.0"
    LCHAT_STRATA_ESP_LAYERS="4 44"
    # Default engine tuning parameters
    # Default engine tuning and sampling parameters
    LCHAT_STRATA_MAX_CONTEXT=240384
    LCHAT_STRATA_PREFILL="24576"
    LCHAT_STRATA_TEMPERATURE=0.6
    LCHAT_STRATA_REPEAT_PENALTY=1.1
    LCHAT_STRATA_TOP_P=0.95
    LCHAT_STRATA_TOP_K=20
    LCHAT_STRATA_PCIE_FRAC="0.20"
    LCHAT_STRATA_EXPERT_RAM_BUDGET=42000
    LCHAT_STRATA_PROMPT_CACHE=6
    LCHAT_STRATA_CONV_CACHE_SLOTS=8
    LCHAT_STRATA_CONV_CACHE_MIB=16384
    LCHAT_STRATA_CONV_CACHE_MIN_FREE_MIB=6144
    LCHAT_STRATA_CONV_CACHE_MIN_TOKENS=4096
    LCHAT_STRATA_CONV_CACHE_PARK_GAIN=2048
    LCHAT_STRATA_CONV_SPILL_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/user-cache/conv-spill"
    LCHAT_STRATA_CONV_SPILL_MIB=24576
    LCHAT_STRATA_CONV_SPILL_PERSIST=true
    LCHAT_STRATA_SPEC=4
    LCHAT_STRATA_SPEC_MIN_P=0.58
    LCHAT_STRATA_SUFFIX_DRAFT=3
    LCHAT_STRATA_LOOKUP_CHAIN=2
    LCHAT_STRATA_DRAFTING="mtp"
    LCHAT_STRATA_BATCH_MTP_FUSED=0
    LCHAT_STRATA_ADAPT_ASYNC=1
    LCHAT_STRATA_ADAPT_EVERY=1
    LCHAT_STRATA_ADAPT_SWAPS=160
    LCHAT_STRATA_ADAPT_DECAY="0.97"
    LCHAT_STRATA_KV="k8v4"
    LCHAT_STRATA_KV_RESIDENT=0
    LCHAT_STRATA_KV_GROW=true
    LCHAT_STRATA_SLOT_SAVE_PATH=""
    LCHAT_STRATA_EXPERT_CACHE="auto"
    LCHAT_STRATA_VRAM_RESERVE_MIB=576
    LCHAT_STRATA_PLE_IO="ram"
    LCHAT_STRATA_SPEED="faster"
    LCHAT_STRATA_EXPERT_PROFILE_SAVE="${STRATA_STATE_DIR}/${SERVICE_NAME}-profile.bin"
    LCHAT_STRATA_IDLE_UNLOAD=0
    LCHAT_STRATA_IDLE_CACHE_CLEAR=3600
    # Default vision settings
    LCHAT_STRATA_VISION=true
    LCHAT_STRATA_VISION_TOKENS=1024

    # Default aliases
    LCHAT_STRATA_ALIAS="qwen3.8-flash-next"
    LCHAT_STRATA_ALIASES="qwen3.8-flash-next-swift15,qwen3.8-moe,swift-1.5,qwen3.8,qwen3"
    LCHAT_STRATA_TOKENIZER_DIR="${base_m_dir}/tok_runtime"
    LCHAT_STRATA_CHAT_TEMPLATE_KWARGS='{"enable_thinking": true}'
    LCHAT_STRATA_EXTRA_ARGS=""

    # Binaries and script paths
    STRATA_ENGINE_BIN="${STRATA_ENGINE_BIN:-/usr/lib/strata/engine/strata}"
    STRATA_VISION_BIN="${STRATA_VISION_BIN:-/usr/lib/strata/engine/strata-vision-hip}"
    STRATA_SERVER_SCRIPT="${STRATA_SERVER_SCRIPT:-/usr/share/strata/terminal/serve/server.py}"

    # Source the env file if present
    if [[ -f "$ENV_FILE" ]]; then
        set +u
        # shellcheck disable=SC1090
        source "$ENV_FILE"
        set -u
    fi

    # Apply caller overrides
    LCHAT_STRATA_PORT="${env_lchat_port:-${LCHAT_STRATA_PORT}}"
    LCHAT_STRATA_HOST="${env_lchat_host:-${LCHAT_STRATA_HOST}}"
    LCHAT_STRATA_DEVICE="${env_lchat_device:-${LCHAT_STRATA_DEVICE}}"
    LCHAT_STRATA_MODEL="${env_lchat_model:-${LCHAT_STRATA_MODEL}}"
    LCHAT_STRATA_PLE_MODEL="${env_lchat_ple_model:-${LCHAT_STRATA_PLE_MODEL}}"
    LCHAT_STRATA_PACK="${env_lchat_pack:-${LCHAT_STRATA_PACK}}"
    LCHAT_STRATA_MMPROJ="${env_lchat_mmproj:-${LCHAT_STRATA_MMPROJ}}"
    LCHAT_STRATA_MTP="${env_lchat_mtp:-${LCHAT_STRATA_MTP}}"
    LCHAT_STRATA_MTP_VOCAB="${env_lchat_mtp_vocab:-${LCHAT_STRATA_MTP_VOCAB}}"
    LCHAT_STRATA_ESP="${env_lchat_esp:-${LCHAT_STRATA_ESP}}"
    LCHAT_STRATA_ESP_SCALE="${env_lchat_esp_scale:-${LCHAT_STRATA_ESP_SCALE}}"
    LCHAT_STRATA_ESP_LAYERS="${env_lchat_esp_layers:-${LCHAT_STRATA_ESP_LAYERS}}"
    LCHAT_STRATA_TEMPERATURE="${env_lchat_temp:-${LCHAT_STRATA_TEMPERATURE}}"
    LCHAT_STRATA_REPEAT_PENALTY="${env_lchat_repeat:-${LCHAT_STRATA_REPEAT_PENALTY}}"
    LCHAT_STRATA_TOP_P="${env_lchat_top_p:-${LCHAT_STRATA_TOP_P}}"
    LCHAT_STRATA_TOP_K="${env_lchat_top_k:-${LCHAT_STRATA_TOP_K}}"
    LCHAT_STRATA_PCIE_FRAC="${env_lchat_pcie_frac:-${LCHAT_STRATA_PCIE_FRAC}}"
    LCHAT_STRATA_MAX_CONTEXT="${env_lchat_max_context:-${LCHAT_STRATA_MAX_CONTEXT}}"
    LCHAT_STRATA_PREFILL="${env_lchat_prefill:-${LCHAT_STRATA_PREFILL}}"
    LCHAT_STRATA_EXPERT_RAM_BUDGET="${env_lchat_ram_budget:-${LCHAT_STRATA_EXPERT_RAM_BUDGET}}"
    LCHAT_STRATA_PROMPT_CACHE="${env_lchat_prompt_cache:-${LCHAT_STRATA_PROMPT_CACHE}}"
    LCHAT_STRATA_CONV_CACHE_SLOTS="${env_lchat_conv_slots:-${LCHAT_STRATA_CONV_CACHE_SLOTS}}"
    LCHAT_STRATA_CONV_CACHE_MIB="${env_lchat_conv_mib:-${LCHAT_STRATA_CONV_CACHE_MIB}}"
    LCHAT_STRATA_CONV_CACHE_MIN_FREE_MIB="${env_lchat_conv_min_free:-${LCHAT_STRATA_CONV_CACHE_MIN_FREE_MIB}}"
    LCHAT_STRATA_CONV_CACHE_MIN_TOKENS="${env_lchat_conv_min_tokens:-${LCHAT_STRATA_CONV_CACHE_MIN_TOKENS}}"
    LCHAT_STRATA_CONV_CACHE_PARK_GAIN="${env_lchat_conv_park_gain:-${LCHAT_STRATA_CONV_CACHE_PARK_GAIN}}"
    LCHAT_STRATA_CONV_SPILL_DIR="${env_lchat_conv_spill_dir:-${LCHAT_STRATA_CONV_SPILL_DIR}}"
    LCHAT_STRATA_CONV_SPILL_MIB="${env_lchat_conv_spill_mib:-${LCHAT_STRATA_CONV_SPILL_MIB}}"
    LCHAT_STRATA_CONV_SPILL_PERSIST="${env_lchat_conv_spill_persist:-${LCHAT_STRATA_CONV_SPILL_PERSIST}}"
    LCHAT_STRATA_SPEC="${env_lchat_spec:-${LCHAT_STRATA_SPEC}}"
    LCHAT_STRATA_SPEC_MIN_P="${env_lchat_spec_min_p:-${LCHAT_STRATA_SPEC_MIN_P}}"
    LCHAT_STRATA_SUFFIX_DRAFT="${env_lchat_suffix_draft:-${LCHAT_STRATA_SUFFIX_DRAFT}}"
    LCHAT_STRATA_LOOKUP_CHAIN="${env_lchat_lookup_chain:-${LCHAT_STRATA_LOOKUP_CHAIN}}"
    LCHAT_STRATA_DRAFTING="${env_lchat_drafting:-${LCHAT_STRATA_DRAFTING}}"
    LCHAT_STRATA_DRAFT_MODEL="${env_lchat_draft_model:-${LCHAT_STRATA_DRAFT_MODEL:-}}"
    LCHAT_STRATA_BATCH_MTP_FUSED="${env_lchat_batch_mtp_fused:-${LCHAT_STRATA_BATCH_MTP_FUSED}}"
    LCHAT_STRATA_ADAPT_ASYNC="${env_lchat_adapt_async:-${LCHAT_STRATA_ADAPT_ASYNC}}"
    LCHAT_STRATA_ADAPT_EVERY="${env_lchat_adapt_every:-${LCHAT_STRATA_ADAPT_EVERY}}"
    LCHAT_STRATA_ADAPT_SWAPS="${env_lchat_adapt_swaps:-${LCHAT_STRATA_ADAPT_SWAPS}}"
    LCHAT_STRATA_ADAPT_DECAY="${env_lchat_adapt_decay:-${LCHAT_STRATA_ADAPT_DECAY}}"
    LCHAT_STRATA_KV="${env_lchat_kv:-${LCHAT_STRATA_KV}}"
    LCHAT_STRATA_KV_RESIDENT="${env_lchat_kv_resident:-${LCHAT_STRATA_KV_RESIDENT}}"
    LCHAT_STRATA_KV_GROW="${env_lchat_kv_grow:-${LCHAT_STRATA_KV_GROW}}"
    LCHAT_STRATA_SLOT_SAVE_PATH="${env_lchat_slot_save_path:-${LCHAT_STRATA_SLOT_SAVE_PATH}}"
    LCHAT_STRATA_EXPERT_CACHE="${env_lchat_expert_cache:-${LCHAT_STRATA_EXPERT_CACHE}}"
    LCHAT_STRATA_VRAM_RESERVE_MIB="${env_lchat_vram_reserve:-${LCHAT_STRATA_VRAM_RESERVE_MIB}}"
    LCHAT_STRATA_PLE_IO="${env_lchat_ple_io:-${LCHAT_STRATA_PLE_IO}}"
    LCHAT_STRATA_SPEED="${env_lchat_speed:-${LCHAT_STRATA_SPEED}}"
    LCHAT_STRATA_EXPERT_PROFILE_SAVE="${env_lchat_profile_save:-${LCHAT_STRATA_EXPERT_PROFILE_SAVE}}"
    LCHAT_STRATA_VISION="${env_lchat_vision:-${LCHAT_STRATA_VISION}}"
    LCHAT_STRATA_VISION_TOKENS="${env_lchat_vision_tokens:-${LCHAT_STRATA_VISION_TOKENS}}"
    LCHAT_STRATA_ALIAS="${env_lchat_alias:-${LCHAT_STRATA_ALIAS}}"
    LCHAT_STRATA_ALIASES="${env_lchat_aliases:-${LCHAT_STRATA_ALIASES}}"
    LCHAT_STRATA_TOKENIZER_DIR="${env_lchat_tokenizer_dir:-${LCHAT_STRATA_TOKENIZER_DIR}}"
    LCHAT_STRATA_CHAT_TEMPLATE_KWARGS="${env_lchat_chat_template_kwargs:-${LCHAT_STRATA_CHAT_TEMPLATE_KWARGS}}"
    LCHAT_STRATA_EXTRA_ARGS="${env_lchat_extra_args:-${LCHAT_STRATA_EXTRA_ARGS}}"
    LCHAT_STRATA_IDLE_UNLOAD="${env_lchat_idle_unload:-${LCHAT_STRATA_IDLE_UNLOAD}}"
    LCHAT_STRATA_IDLE_CACHE_CLEAR="${env_lchat_idle_cache_clear:-${LCHAT_STRATA_IDLE_CACHE_CLEAR}}"
    if [[ "${LCHAT_STRATA_BATCH_MTP_FUSED:-0}" =~ ^(1|true|yes)$ ]]; then
        export STRATA_BATCH_MTP=1
        export STRATA_BATCH_MTP_FUSED=1
    fi
}

# Parse --env KEY=VALUE from arguments, export them in memory, and build systemd-run --setenv options.

parse_env_args() {
    COMMAND_ARGS=()
    SETENV_OPTS=()
    local env_updates=()

    while [ $# -gt 0 ]; do
        if [[ "$1" == "--env" ]]; then
            if [ $# -lt 2 ]; then
                echo "Error: --env requires a value (KEY=VALUE)" >&2
                exit 1
            fi
            env_updates+=("$2")
            shift 2
        else
            COMMAND_ARGS+=("$1")
            shift
        fi
    done

    load_env

    for update in "${env_updates[@]}"; do
        local key="${update%%=*}"
        local val="${update#*=}"
        export "${key}"="${val}"
        if declare -p "$key" &>/dev/null || [[ "$key" =~ ^LCHAT_STRATA_ ]]; then
            printf -v "$key" "%s" "$val"
        fi
        SETENV_OPTS+=("--setenv=${key}=${val}")
    done
}

# Systemd execution helpers

is_systemd_running() {
    [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/systemd/private" ]
}

run_systemctl() {
    if is_systemd_running; then
        systemctl --user "$@"
    else
        echo "Warning: systemd user manager is not reachable. Skipping: systemctl --user $*"
    fi
}

# Sandboxing configuration for systemd user unit

get_shared_options() {
    local mode="$1" # "service" or "transient"
    local home_spec
    if [ "$mode" = "service" ]; then
        home_spec="%h"
    else
        home_spec="$HOME"
    fi

    # Environment file & Working directory
    echo "EnvironmentFile=-${home_spec}/.config/systemd/user/${SERVICE_NAME}.env"
    echo "WorkingDirectory=${home_spec}"

    # Basic hardening (minimal for GPU access)
    echo "NoNewPrivileges=yes"
    echo "CapabilityBoundingSet="
    echo "AmbientCapabilities="

    # GPU/DRI access requires PrivateDevices=no (ROCm needs /dev/dri, /dev/kfd)
    echo "PrivateDevices=no"
    echo "PrivateTmp=yes"
    echo "PrivateMounts=yes"
    # ROCm HSA runtime requires shared memory (IPC) to communicate with /dev/kfd
    echo "PrivateIPC=no"

    echo "ProtectSystem=strict"
    # Allow read-write access to model storage and home-based paths
    echo "BindPaths=${home_spec}"
    echo "ReadOnlyPaths=/etc/ssl /etc/ca-certificates /etc/resolv.conf /etc/hosts /etc/nsswitch.conf /usr /opt/rocm"
    local models_mount="${LOCAL_MODELS_DIR:-/data/public/machine-learning/models}"
    local base_mount="/data/public/machine-learning"
    if [[ "$models_mount" != /data/public/* ]]; then
        base_mount="$models_mount"
    fi
    echo "ReadWritePaths=${base_mount} /dev/shm /tmp"

    # Memory and resource limits (unlimited to consume all host memory)
    echo "LimitMEMLOCK=infinity"
    echo "LimitAS=infinity"
    echo "LimitDATA=infinity"
    echo "LimitRSS=infinity"
    echo "LimitSTACK=infinity"
    echo "MemoryMax=infinity"
    echo "MemoryHigh=infinity"
    echo "MemorySwapMax=infinity"
    echo "TasksMax=infinity"
    echo "ProtectKernelTunables=yes"
    echo "ProtectKernelModules=yes"
    echo "ProtectKernelLogs=yes"
    echo "ProtectControlGroups=yes"
    echo "ProtectClock=yes"
    echo "ProtectHostname=yes"

    echo "LockPersonality=yes"
    echo "RestrictSUIDSGID=yes"
    echo "RestrictRealtime=yes"
    echo "KeyringMode=private"
    echo "UMask=0077"
}

# Dynamic JSON configuration generator for Strata engine

generate_config_json() {
    python3 -c '
import json, os, sys

def get_env(k, default=""):
    return os.environ.get(k, default)

model = get_env("LCHAT_STRATA_MODEL")
ple_model = get_env("LCHAT_STRATA_PLE_MODEL")
pack = get_env("LCHAT_STRATA_PACK")
mmproj = get_env("LCHAT_STRATA_MMPROJ")
mtp = get_env("LCHAT_STRATA_MTP")
mtp_vocab = get_env("LCHAT_STRATA_MTP_VOCAB")
drafting = get_env("LCHAT_STRATA_DRAFTING", "mtp").strip().lower()
draft_model = get_env("LCHAT_STRATA_DRAFT_MODEL", "").strip()
esp = get_env("LCHAT_STRATA_ESP")
esp_scale = get_env("LCHAT_STRATA_ESP_SCALE", "1.0")
esp_layers_str = get_env("LCHAT_STRATA_ESP_LAYERS", "4 44")
esp_layers = [l.strip() for l in esp_layers_str.split() if l.strip()]
engine_bin = get_env("STRATA_ENGINE_BIN", "/usr/lib/strata/engine/strata")
vision_bin = get_env("STRATA_VISION_BIN", "/usr/lib/strata/engine/strata-vision-hip")
alias = get_env("LCHAT_STRATA_ALIAS", "qwen3.8-flash-next")
aliases_str = get_env("LCHAT_STRATA_ALIASES", "qwen3.8-flash-next-swift15,qwen3.8-moe,swift-1.5,qwen3.8,qwen3")
aliases = [a.strip() for a in aliases_str.split(",") if a.strip()]

base_dir = get_env("LCHAT_STRATA_MODEL_DIR", "/data/public/machine-learning/models/strata/swift15_iq3s")
if not model:
    model = os.path.join(base_dir, "models/swift-IQ3_S/Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00001-of-00002.gguf")
if not ple_model:
    ple_model = os.path.join(base_dir, "models/swift-IQ3_S/Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00002-of-00002.gguf")
if not pack:
    pack = os.path.join(base_dir, "packs/swift-iq3_s")
if not mmproj:
    mmproj = os.path.join(base_dir, "models/mmproj-Swift-Qwen3.8-Flash-Next-BF16.gguf")
if not mtp:
    mtp = os.path.join(base_dir, "mtp/rt")

# DFlash2 block drafter: --draft dflash2 --draft-model PACK, needs --spec >= 2 and
# --mtp DIR only for DIR/draft_vocab.bin (generate.cpp:1161-1162, 6204). A missing or
# unstartable DFlash2 is fatal at engine start, so fall back to MTP instead.
if drafting == "dflash2" and not draft_model:
    dflash_dir = os.path.join(base_dir, "dflash2")
    if os.path.isdir(dflash_dir):
        packs = [os.path.join(dflash_dir, f) for f in sorted(os.listdir(dflash_dir)) if f.endswith(".pack")]
        preferred = [p for p in packs if ".strata1." in os.path.basename(p)]
        preferred += [p for p in packs if "selq4" in os.path.basename(p) and p not in preferred]
        draft_model = (preferred + packs)[0] if (preferred or packs) else ""
if drafting == "dflash2" and not (draft_model and os.path.isfile(draft_model)):
    print(
        "[strata-launcher] DFlash2 requested but no usable pack found ("
        + (draft_model or "none")
        + ") — run tools/dflash2_pack.py first; falling back to MTP",
        file=sys.stderr,
    )
    drafting = "mtp"
if drafting == "dflash2":
    try:
        spec_n = int(get_env("LCHAT_STRATA_SPEC", "4"))
    except ValueError:
        spec_n = 4
    if spec_n < 2:
        print(f"[strata-launcher] DFlash2 needs --spec >= 2 (got {spec_n}); using 2", file=sys.stderr)
        spec_n = 2
    drafting_spec = str(spec_n)
else:
    drafting_spec = get_env("LCHAT_STRATA_SPEC", "4")

engine_args = [
    "--native", model,
    "--native-dense-gguf", model,
]
if ple_model and ple_model != model:
    engine_args.extend(["--native-dense-gguf", ple_model])

engine_args.extend([
    "--prefill", get_env("LCHAT_STRATA_PREFILL", "24576"),
    "--pcie-frac", get_env("LCHAT_STRATA_PCIE_FRAC", "0.20"),
    "--prompt-cache", get_env("LCHAT_STRATA_PROMPT_CACHE", "6"),
    "--conversation-cache-slots", get_env("LCHAT_STRATA_CONV_CACHE_SLOTS", "8"),
    "--conversation-cache-mib", get_env("LCHAT_STRATA_CONV_CACHE_MIB", "16384"),
    "--conversation-cache-min-free-mib", get_env("LCHAT_STRATA_CONV_CACHE_MIN_FREE_MIB", "6144"),
    "--conversation-cache-min-tokens", get_env("LCHAT_STRATA_CONV_CACHE_MIN_TOKENS", "4096"),
    "--conversation-cache-park-gain", get_env("LCHAT_STRATA_CONV_CACHE_PARK_GAIN", "2048"),
    "--max-context", get_env("LCHAT_STRATA_MAX_CONTEXT", "240384"),
    "--spec", drafting_spec,
    "--spec-min-p", get_env("LCHAT_STRATA_SPEC_MIN_P", "0.58"),
    "--suffix-draft", get_env("LCHAT_STRATA_SUFFIX_DRAFT", "3"),
    "--lookup-chain", get_env("LCHAT_STRATA_LOOKUP_CHAIN", "2"),
    "--adapt-async", get_env("LCHAT_STRATA_ADAPT_ASYNC", "1"),
    "--adapt-every", get_env("LCHAT_STRATA_ADAPT_EVERY", "1"),
    "--adapt-swaps", get_env("LCHAT_STRATA_ADAPT_SWAPS", "160"),
    "--adapt-decay", get_env("LCHAT_STRATA_ADAPT_DECAY", "0.97"),
    "--kv", get_env("LCHAT_STRATA_KV", "k8v4"),
    "--expert-cache", get_env("LCHAT_STRATA_EXPERT_CACHE", "auto"),
    "--vram-reserve-mib", get_env("LCHAT_STRATA_VRAM_RESERVE_MIB", "576"),
    "--ple-io", get_env("LCHAT_STRATA_PLE_IO", "ram"),
    "--ple-gguf", model,
])
conv_spill_dir = get_env("LCHAT_STRATA_CONV_SPILL_DIR", "").strip()
if conv_spill_dir:
    conv_spill_dir = os.path.expanduser(os.path.expandvars(conv_spill_dir))
    if conv_spill_dir.startswith("%h/"):
        conv_spill_dir = os.path.join(os.path.expanduser("~"), conv_spill_dir[3:])
    engine_args.extend([
        "--conversation-spill-dir", conv_spill_dir,
        "--conversation-spill-mib", get_env("LCHAT_STRATA_CONV_SPILL_MIB", "24576"),
    ])
    if get_env("LCHAT_STRATA_CONV_SPILL_PERSIST", "true").lower() in ("true", "1", "yes"):
        engine_args.append("--conversation-spill-persist")
kv_grow = get_env("LCHAT_STRATA_KV_GROW", "true").lower() in ("true", "1", "yes")
kv_resident = int(get_env("LCHAT_STRATA_KV_RESIDENT", "0") or "0")
if kv_grow:
    engine_args.append("--kv-grow")
elif kv_resident > 0:
    engine_args.extend(["--kv-resident", str(kv_resident)])
if pack:
    engine_args.extend(["--pack", pack])
if mtp:
    engine_args.extend(["--mtp", mtp])
if mtp_vocab:
    engine_args.extend(["--mtp-draft-vocab", mtp_vocab])
if drafting == "dflash2":
    engine_args.extend(["--draft", "dflash2", "--draft-model", draft_model])
if esp:
    if not os.path.isfile(esp):
        # A missing control vector is fatal at engine start; fall back to the
        # other known location, then to "ESP off" rather than brick the unit.
        alt = [
            os.path.join(
                os.environ.get("STRATA_DATA_DIR", "/usr/share/strata/terminal/data"),
                "experimental-speed-projection/Qwen3.8-Flash-Next-experimental-speed-projection.gguf",
            ),
            os.path.join(
                os.environ.get("LOCAL_MODELS_DIR", "/data/public/machine-learning/models"),
                "strata/projections/Qwen3.8-Flash-Next-experimental-speed-projection.gguf",
            ),
        ]
        found = next((c for c in alt if os.path.isfile(c)), "")
        if found:
            print(f"[strata-launcher] ESP {esp} missing; using {found}", file=sys.stderr)
            esp = found
        else:
            print(f"[strata-launcher] ESP {esp} missing and no fallback found; ESP disabled", file=sys.stderr)
            esp = ""
if esp:
    l_start = esp_layers[0] if len(esp_layers) > 0 else "4"
    l_end = esp_layers[1] if len(esp_layers) > 1 else "44"
    engine_args.extend([
        "--control-vector-scaled", f"{esp}:{esp_scale}",
        "--control-vector-layer-range", l_start, l_end,
        "--cvec-mode", "project",
        "--cvec-dir", "per-layer",
    ])
profile = get_env("LCHAT_STRATA_EXPERT_PROFILE", "")
if not profile:
    for cand in [
        os.path.join(base_dir, "expert-profile.bin"),
        os.path.join(base_dir, "data/expert-profile.bin"),
        os.path.join(get_env("STRATA_DATA_DIR", "/usr/share/strata/terminal/data"), "expert-profile.bin"),
    ]:
        if os.path.exists(cand):
            profile = cand
            break

if profile:
    engine_args.extend(["--expert-profile", profile])

profile_save = get_env("LCHAT_STRATA_EXPERT_PROFILE_SAVE", "")
if profile_save:
    profile_save = os.path.expanduser(os.path.expandvars(profile_save))
    if profile_save.startswith("%h/"):
        profile_save = os.path.join(os.path.expanduser("~"), profile_save[3:])
    engine_args.extend(["--expert-profile-save", profile_save])
tok_runtime = get_env("LCHAT_STRATA_TOKENIZER_DIR", "")
tok_path = None
tok_candidates = []
if tok_runtime:
    tok_candidates.append(tok_runtime)
tok_candidates.extend([
    os.path.join(base_dir, "tok_runtime"),
    os.path.join(base_dir, "packs/swift-iq3_s/tokenizer-custom"),
    os.path.join(base_dir, "packs/swift-iq3_s/tokenizer"),
    os.path.join(pack, "tokenizer-custom") if pack else "",
    os.path.join(pack, "tokenizer") if pack else "",
    pack,
])
for cand in tok_candidates:
    if cand and os.path.isdir(cand) and os.path.isfile(os.path.join(cand, "vocab.json")):
        tok_path = cand
        break
if not tok_path:
    tok_path = tok_runtime if tok_runtime else (os.path.join(pack, "tokenizer") if pack else "")
cfg = {
    "exe": engine_bin,
    "args": engine_args,
    "cwd": "/usr/share/strata",
    "tokenizer": tok_path,
    "model_name": alias,
    "aliases": aliases,
    "arch": "qwen4exp",
    "backend": "hip",
    "idle_unload_s": float(get_env("LCHAT_STRATA_IDLE_UNLOAD", "3600")),
    "drafting": drafting,
    "sampling": {
        "temperature": float(get_env("LCHAT_STRATA_TEMPERATURE", "0.6")),
        "repetition_penalty": float(get_env("LCHAT_STRATA_REPEAT_PENALTY", "1.1")),
        "top_p": float(get_env("LCHAT_STRATA_TOP_P", "0.95")),
        "top_k": int(get_env("LCHAT_STRATA_TOP_K", "20")),
        "presence_penalty": 0.0,
    },
}
# "parallel" (engine batch slots) is emitted only when explicitly raised; a value
# of 1 keeps the single-slot config byte-identical (server.py:3418).
_parallel = get_env("LCHAT_STRATA_PARALLEL", "1").strip()
if _parallel not in ("", "0", "1"):
    cfg["parallel"] = int(_parallel)
slot_save_path = get_env("LCHAT_STRATA_SLOT_SAVE_PATH", "").strip()
if slot_save_path:
    slot_save_path = os.path.expanduser(os.path.expandvars(slot_save_path))
    if slot_save_path.startswith("%h/"):
        slot_save_path = os.path.join(os.path.expanduser("~"), slot_save_path[3:])
    try:
        os.makedirs(slot_save_path, mode=0o700, exist_ok=True)
        if os.path.isdir(slot_save_path):
            cfg["slot_save_path"] = slot_save_path
    except OSError:
        pass
vision_enabled = get_env("LCHAT_STRATA_VISION", "true").lower() in ("true", "1", "yes")
if vision_enabled:
    engine_args.append("--vision")
    cfg["vision"] = {
        "exe": vision_bin,
        "cpu_exe": "/usr/lib/strata/engine/strata-vision",
        "mmproj": mmproj,
        "model": model,
        "gpu": True,
        "max_tokens": int(get_env("LCHAT_STRATA_VISION_TOKENS", "1024")),
    }
print(json.dumps(cfg, indent=2))
'
}

# Launcher script generator

# The launcher body lives in scripts/strata-launcher.py: lintable, diffable and
# testable without shell heredoc quoting. install copies it next to the unit,
# env file and config; the systemd unit's ExecStart runs the copy.
generate_launcher_script() {
    # same relative lookup the other helpers use (line ~1366): dirname "$0"/../scripts
    local src
    src="$(dirname "$0")/../scripts/strata-launcher.py"
    if [[ ! -f "$src" ]]; then
        echo "Error: launcher source missing: ${src}" >&2
        return 1
    fi
    cat "$src"
}

# Systemd service generator

generate_service_file() {
    local launcher_path="%h/.config/systemd/user/${SERVICE_NAME}-launcher.py"

    cat <<EOF
[Unit]
Description=Local Strata Chat Inference Service (Qwen3.8-Flash-Next on RX 7900 XTX)
Documentation=https://github.com/strata-org/strata
After=network.target
StartLimitIntervalSec=120
StartLimitBurst=3

[Service]
Type=simple
TimeoutStartSec=600
TimeoutStopSec=60
$(get_shared_options service)
ExecStart=/usr/bin/python3 ${launcher_path}
Restart=on-failure
RestartSec=30s

StandardOutput=journal
StandardError=journal
SyslogIdentifier=${SERVICE_NAME}

[Install]
WantedBy=default.target
EOF
}

generate_hipblaslt_table() {
    cat <<'EOF'
# solution IDs are scoped to this hipBLASLt version and device architecture
STRATA_HIPBLASLT_TUNING_V1 gfx1100 100202
bf16 1 2560 1 4096 541
bf16 1 2560 1 8192 541
bf16 1 2560 1 16384 541
bf16 4 10240 4 4096 541
bf16 4 10240 4 8192 541
bf16 4 10240 4 16384 541
bf16 48 2560 96 4096 541
bf16 48 2560 96 8192 542
bf16 48 2560 96 16384 542
bf16 128 2560 128 4096 542
bf16 128 2560 128 8192 542
bf16 128 2560 128 16384 542
bf16 320 10240 320 4096 542
bf16 320 10240 320 8192 542
bf16 320 10240 320 16384 542
bf16 512 2560 512 4096 542
bf16 512 2560 512 8192 542
bf16 512 2560 512 16384 542
bf16 2560 2560 2560 4096 542
bf16 2560 2560 2560 8192 542
bf16 2560 2560 2560 16384 542
bf16 10240 320 10240 4096 542
bf16 10240 320 10240 8192 542
bf16 10240 320 10240 16384 542
bf16 10240 2560 10240 4096 542
bf16 10240 2560 10240 8192 542
bf16 10240 2560 10240 16384 542
f16 512 2560 512 4096 1147
f16 512 2560 512 8192 1147
f16 512 2560 512 16384 1147
f16 640 2560 640 4096 1147
f16 640 2560 640 8192 1147
f16 640 2560 640 16384 1147
f16 2560 640 2560 4096 1147
f16 2560 640 2560 8192 1147
f16 2560 640 2560 16384 1147
f16 2560 6144 2560 4096 1147
f16 2560 6144 2560 8192 1147
f16 2560 6144 2560 16384 1147
f16 6144 2560 6144 4096 1147
f16 6144 2560 6144 8192 1147
f16 6144 2560 6144 16384 1147
f16 10240 2560 10240 4096 1147
f16 10240 2560 10240 8192 1147
f16 10240 2560 10240 16384 1147
f16 12288 2560 12288 4096 1147
f16 12288 2560 12288 8192 1147
f16 12288 2560 12288 16384 1147
EOF
}

# Default environment template generator

generate_env_file() {
    cat <<'EOF'
# local-chat-strata.env
# Configuration file for local-chat-strata.service.
#
# Dedicated Strata Chat and Vision inference settings for Qwen3.8-Flash-Next on AMD RDNA3 (RX 7900 XTX).
# Reload with:  local-chat-strata.sh restart

# ### SERVER SETTINGS

# Port to bind the server to (default: 20080, matching local-chat for drop-in replacement)
LCHAT_STRATA_PORT=20080

# Host to bind the server to (127.0.0.1 for local access only)
LCHAT_STRATA_HOST=127.0.0.1

# HIP GPU device ID (0 for primary RX 7900 XTX)
LCHAT_STRATA_DEVICE="0"


# ### MODEL AND ENGINE PATHS
# Base directory for local models repository (override to use custom storage)
LOCAL_MODELS_DIR="/data/public/machine-learning/models"

# Package tooling and data folders (hipBLASLt tables, expert profile, ESP projection)
STRATA_TOOLS_DIR="/usr/share/strata/terminal/tools"
STRATA_DATA_DIR="/usr/share/strata/terminal/data"

# Shard 1 (Native IQ3_S model - clean un-ablated Swift 1.5)
LCHAT_STRATA_MODEL="${LOCAL_MODELS_DIR}/strata/swift15_iq3s/models/swift-IQ3_S/Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00001-of-00002.gguf"

# Shard 2 (PLE GGUF)
LCHAT_STRATA_PLE_MODEL="${LOCAL_MODELS_DIR}/strata/swift15_iq3s/models/swift-IQ3_S/Swift-Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00002-of-00002.gguf"

# Strata native pack directory
LCHAT_STRATA_PACK="${LOCAL_MODELS_DIR}/strata/swift15_iq3s/packs/swift-iq3_s"

# Vision mmproj model (BF16 vision encoder)
LCHAT_STRATA_MMPROJ="${LOCAL_MODELS_DIR}/strata/swift15_iq3s/models/mmproj-Swift-Qwen3.8-Flash-Next-BF16.gguf"

# MTP Draft head runtime folder (speculative decoding)
LCHAT_STRATA_MTP="${LOCAL_MODELS_DIR}/strata/swift15_iq3s/mtp/rt"

# MTP Draft vocabulary override (empty = default full bilingual/multilingual draft_vocab.bin)
LCHAT_STRATA_MTP_VOCAB=""

# Runtime experimental speed projection / refusal control vector (uncensored)
# The package ships the canonical copy under /usr/share/strata/terminal/data/experimental-speed-projection/.
# Upstream ships this OFF by default and documents it as refusal-direction ablation
# (0.2-0.4% per-token cost); we keep it ON deliberately. Set LCHAT_STRATA_ESP=""
# to disable, or point it at the model-dir copy to keep the pre-0.2.16 behaviour.
LCHAT_STRATA_ESP="/usr/share/strata/terminal/data/experimental-speed-projection/Qwen3.8-Flash-Next-experimental-speed-projection.gguf"
LCHAT_STRATA_ESP_SCALE="1.0"
LCHAT_STRATA_ESP_LAYERS="4 44"

# API security (0.2.16 defaults are loopback-safe: same-origin and origin==Host
# always pass; only foreign-Origin /v1 calls and DNS-rebinding Hosts are refused).
# Only set these if the router or another machine must reach the service.
# STRATA_ALLOWED_HOSTS="127.0.0.1,localhost"
# api_key / cors_origins belong in the config JSON, not this env file.

# ### ENGINE TUNING PARAMETERS

# Context window size in tokens (up to 240,384 tokens)
LCHAT_STRATA_MAX_CONTEXT=240384

# Prefill chunk size (24576 single-pass for <=24k prompts)
LCHAT_STRATA_PREFILL="24576"

# Deterministic Agentic Sampling parameters
LCHAT_STRATA_TEMPERATURE=0.6
LCHAT_STRATA_REPEAT_PENALTY=1.1
LCHAT_STRATA_TOP_P=0.95
LCHAT_STRATA_TOP_K=20

# Hardware calibrated PCIe fractional saturation
LCHAT_STRATA_PCIE_FRAC="0.20"

# Host RAM budget for experts in MiB
LCHAT_STRATA_EXPERT_RAM_BUDGET=42000

# Prompt cache slots
LCHAT_STRATA_PROMPT_CACHE=6

# Conversation cache slots, RAM budget, and 117.76 GiB OOM-safety guards
LCHAT_STRATA_CONV_CACHE_SLOTS=8
LCHAT_STRATA_CONV_CACHE_MIB=16384
LCHAT_STRATA_CONV_CACHE_MIN_FREE_MIB=6144
LCHAT_STRATA_CONV_CACHE_MIN_TOKENS=4096
LCHAT_STRATA_CONV_CACHE_PARK_GAIN=2048

# Conversation-cache SSD tier: parked conversations the RAM tier evicts are written here (empty dir = off).
# With LCHAT_STRATA_CONV_SPILL_PERSIST=true, Strata persists entries across restarts/reboots under
# <dir>/fp-<model-fingerprint>/ and manages the cap natively via LRU (no external janitor needed).
LCHAT_STRATA_CONV_SPILL_DIR="${XDG_CACHE_HOME:-${HOME}/.cache}/user-cache/conv-spill"
LCHAT_STRATA_CONV_SPILL_MIB=24576
LCHAT_STRATA_CONV_SPILL_PERSIST=true

# Speculative decoding tokens, threshold, and drafter selection
# drafting: mtp (default) | dflash2 | off. dflash2 needs a pack from
# tools/dflash2_pack.py and --spec >= 2; a missing pack warns and falls back to mtp.
LCHAT_STRATA_DRAFTING="mtp"
# DFlash2 pack path; empty = auto-discover <model-dir>/dflash2/*.pack
LCHAT_STRATA_DRAFT_MODEL=""
# Engine batch slots ("parallel"); 1 = single-slot (default). >1 needs VRAM headroom.
LCHAT_STRATA_PARALLEL=1
# Fused batched MTP drafting (opt-in, 1 = set STRATA_BATCH_MTP_FUSED=1 when LCHAT_STRATA_PARALLEL > 1)
LCHAT_STRATA_BATCH_MTP_FUSED=0
LCHAT_STRATA_SPEC=4
LCHAT_STRATA_SPEC_MIN_P=0.58
LCHAT_STRATA_SUFFIX_DRAFT=3
LCHAT_STRATA_LOOKUP_CHAIN=2
LCHAT_STRATA_ADAPT_ASYNC=1
LCHAT_STRATA_ADAPT_EVERY=1
LCHAT_STRATA_ADAPT_SWAPS=160
LCHAT_STRATA_ADAPT_DECAY="0.97"

# KV cache quantization and elastic VRAM growth (HIP VMM)
LCHAT_STRATA_KV="k8v4"
LCHAT_STRATA_KV_GROW=true
LCHAT_STRATA_KV_RESIDENT=0
# Legacy manual /slots save dir (empty = disabled; rely exclusively on --conversation-spill-persist)
LCHAT_STRATA_SLOT_SAVE_PATH=""

# Model idle unload timeout in seconds (0 = disabled; keep model warm in VRAM)
LCHAT_STRATA_IDLE_UNLOAD=0

# Idle RAM conversation-cache clear timer in seconds (flushes parked RAM -> persistent SSD spill and trims host heap; 0 = off)
LCHAT_STRATA_IDLE_CACHE_CLEAR=3600
LCHAT_STRATA_EXPERT_CACHE="auto"
LCHAT_STRATA_VRAM_RESERVE_MIB=576
# Routing profile and adaptive persistence
LCHAT_STRATA_EXPERT_PROFILE="/usr/share/strata/terminal/data/expert-profile.bin"
LCHAT_STRATA_EXPERT_PROFILE_SAVE="${HOME}/.local/state/strata/local-chat-strata-profile.bin"
LCHAT_STRATA_PLE_IO="ram"

# Enable multimodal vision processing via strata-vision-hip
LCHAT_STRATA_VISION=true
LCHAT_STRATA_VISION_TOKENS=1024


# ### ALIASES AND METADATA

# Primary alias reported to clients and router
LCHAT_STRATA_ALIAS="qwen3.8-flash-next"

# Comma-separated list of recognized aliases
LCHAT_STRATA_ALIASES="qwen3.8-flash-next-swift15,qwen3.8-moe,swift-1.5,qwen3.8,qwen3"

# ### TOKENIZER & CHAT TEMPLATE RUNTIME
# Points to pre-prepared tokenizer directory in target model dir containing vocab.json and chat_template.jinja
# Default points to tok_runtime (modified thinking-enabled template); change to packs/swift-iq3_s/tokenizer for raw GGUF template
LCHAT_STRATA_TOKENIZER_DIR="/data/public/machine-learning/models/strata/swift15_iq3s/tok_runtime"
LCHAT_STRATA_CHAT_TEMPLATE_KWARGS='{"enable_thinking": true}'
# Extra arguments passed directly to server.py
LCHAT_STRATA_EXTRA_ARGS=""

# Native Strata execution & ROCm flags (Session 4 Round 2 gfx1100 tuned)
STRATA_SCORES_THREAD=1
STRATA_WMMA_GEMM=1
STRATA_PF_GEMM=1
STRATA_PF_PAD=1
STRATA_PF_FUSED=1
STRATA_PF_F16=1
STRATA_PF_DM16=1
STRATA_HC_UPMIX=1
STRATA_PF_HCDOWN=1
STRATA_CVEC_FUSE=1
STRATA_PF_HC_REGION=1
STRATA_PLE_COMPACT=1
STRATA_PLE_COPY_STREAM=1
STRATA_PREFILL_WARM=1
STRATA_PREFILL_AUTO_MAX=24576
STRATA_PREFILL_RING=512
STRATA_PREFILL_ROUTED_STREAM=1
STRATA_EMB_REUSE_ACCOUNT=1
STRATA_GDN_HEAD=1
STRATA_GDN_PP=2
STRATA_GDN_CONVL2=2
STRATA_GDN_NOY=1
STRATA_HIP_WMMA=1
STRATA_PA_FAST=1
STRATA_SELECT_WMMA=1
STRATA_Q8_PACKED=1
STRATA_MMVF_ROWS=1
STRATA_ATTN_LANECELL=1
STRATA_ATTN_MERGE_V2=1
STRATA_EXPERT_V2=1
STRATA_TSUM=1
STRATA_LFUSE=1
STRATA_GDN_SPLIT=1
STRATA_QFUSE=1
STRATA_PLE_BATCH=1
STRATA_SMALL_UNR=3
STRATA_GR_Q32_G=2
STRATA_GR_Q8_PFS=1
STRATA_GR_FUSED=1
STRATA_HEAD_MIX_MULTI=1
STRATA_FUSE_HITS=1
STRATA_FUSE_WAIT=1
STRATA_VERIFY_QDEDUP=1
STRATA_SPEC_COST=1
STRATA_FUSE_HEAD_GR=1
STRATA_NORM_ROPE=1
HSA_USERPTR_FOR_PAGED_MEM=1
STRATA_MEMORY_LIMIT_MIB=0
STRATA_SLOT_RAM_RESERVE_GIB=8
STRATA_RESIDENT_HEADROOM_GIB=0
STRATA_SH_STREAM=0
STRATA_ARENA_RELEASE=0
PYTHONUNBUFFERED=1
STRATA_REQUEST_LINES=1

EOF
}

# Write service, launcher, and json config to disk

write_service_file() {
    load_env
    mkdir -p "${SYSTEMD_USER_DIR}" "${STRATA_STATE_DIR}"
    # Export variables so generate_config_json python environment sees them
    export LCHAT_STRATA_MODEL LCHAT_STRATA_PLE_MODEL LCHAT_STRATA_PACK
    export LCHAT_STRATA_MMPROJ LCHAT_STRATA_MTP LCHAT_STRATA_MTP_VOCAB LCHAT_STRATA_ESP
    export LCHAT_STRATA_ESP_SCALE LCHAT_STRATA_ESP_LAYERS STRATA_ENGINE_BIN STRATA_VISION_BIN
    export LCHAT_STRATA_SPEED LCHAT_STRATA_PREFILL LCHAT_STRATA_EXPERT_RAM_BUDGET
    export LCHAT_STRATA_PROMPT_CACHE LCHAT_STRATA_CONV_CACHE_SLOTS
    export LCHAT_STRATA_CONV_CACHE_MIB LCHAT_STRATA_CONV_CACHE_MIN_FREE_MIB
    export LCHAT_STRATA_CONV_CACHE_MIN_TOKENS LCHAT_STRATA_CONV_CACHE_PARK_GAIN
    export LCHAT_STRATA_MAX_CONTEXT LCHAT_STRATA_SPEC LCHAT_STRATA_SPEC_MIN_P
    export LCHAT_STRATA_SUFFIX_DRAFT LCHAT_STRATA_LOOKUP_CHAIN LCHAT_STRATA_DRAFTING LCHAT_STRATA_DRAFT_MODEL LCHAT_STRATA_PARALLEL
    export LCHAT_STRATA_ADAPT_ASYNC LCHAT_STRATA_ADAPT_EVERY
    export LCHAT_STRATA_ADAPT_SWAPS LCHAT_STRATA_ADAPT_DECAY
    export LCHAT_STRATA_KV LCHAT_STRATA_KV_RESIDENT LCHAT_STRATA_KV_GROW
    export LCHAT_STRATA_SLOT_SAVE_PATH LCHAT_STRATA_EXPERT_CACHE
    export LCHAT_STRATA_VRAM_RESERVE_MIB LCHAT_STRATA_VISION LCHAT_STRATA_VISION_TOKENS
    export LCHAT_STRATA_TEMPERATURE LCHAT_STRATA_REPEAT_PENALTY LCHAT_STRATA_TOP_P LCHAT_STRATA_TOP_K
    export LCHAT_STRATA_PCIE_FRAC LCHAT_STRATA_PLE_IO LCHAT_STRATA_ALIAS LCHAT_STRATA_ALIASES
    export LCHAT_STRATA_TOKENIZER_DIR LCHAT_STRATA_CHAT_TEMPLATE_KWARGS
    export LCHAT_STRATA_EXPERT_PROFILE LCHAT_STRATA_EXPERT_PROFILE_SAVE
    export LCHAT_STRATA_IDLE_UNLOAD LCHAT_STRATA_IDLE_CACHE_CLEAR LCHAT_STRATA_CONV_SPILL_DIR LCHAT_STRATA_CONV_SPILL_MIB LCHAT_STRATA_CONV_SPILL_PERSIST
    export LCHAT_STRATA_BATCH_MTP_FUSED

    # Generate 48-row tuned hipBLASLt table for gfx1100 in state dir
    generate_hipblaslt_table >"${TUNING_TABLE_FILE}"
    chmod 644 "${TUNING_TABLE_FILE}"
    # Generate JSON config
    generate_config_json >"${CONFIG_FILE}"
    chmod 600 "${CONFIG_FILE}"

    # Generate launcher script
    generate_launcher_script >"${LAUNCHER_FILE}"
    chmod 755 "${LAUNCHER_FILE}"

    # Generate systemd service unit
    generate_service_file >"${SERVICE_FILE}"
    chmod 644 "${SERVICE_FILE}"

    run_systemctl daemon-reload
}

# Actions

cmd_install() {
    local no_start=false
    local new_config=false
    while [ $# -gt 0 ]; do
        case "$1" in
        --no-start) no_start=true ;;
        --new-config) new_config=true ;;
        esac
        shift
    done

    echo "Installing ${SERVICE_NAME} systemd user service..."
    mkdir -p "${SYSTEMD_USER_DIR}" "${STRATA_STATE_DIR}"

    if [[ -f "${ENV_FILE}" ]] && [ "${new_config}" = "false" ]; then
        echo "Warning: Env file already exists, skipping: ${ENV_FILE}"
        echo "Use --new-config if you want to regenerate defaults."
    else
        echo "Writing default env config file: ${ENV_FILE}"
        generate_env_file >"${ENV_FILE}"
        chmod 600 "${ENV_FILE}"
        echo "Env file written."
    fi

    echo "Writing service files, launcher script, and config JSON: ${SERVICE_FILE}"
    write_service_file
    echo "Service files written."

    echo "Enabling ${SERVICE_NAME}.service..."
    run_systemctl enable "${SERVICE_NAME}.service"

    if [ "$no_start" = "true" ]; then
        echo "Stopping service if running (--no-start specified)..."
        run_systemctl stop "${SERVICE_NAME}.service" || true
    else
        echo "Starting/Restarting service..."
        run_systemctl restart "${SERVICE_NAME}.service"
    fi

    echo "Installation complete."
    echo ""
    echo "  Service:  ${SERVICE_FILE}"
    echo "  Env:      ${ENV_FILE}"
    echo "  Config:   ${CONFIG_FILE}"
    echo "  Launcher: ${LAUNCHER_FILE}"
    echo ""
    echo "  Status:  $0 status"
    echo "  Logs:    $0 logs"
}

cmd_uninstall() {
    echo "Uninstalling ${SERVICE_NAME} systemd user service..."
    run_systemctl stop "${SERVICE_NAME}.service" || true
    run_systemctl disable "${SERVICE_NAME}.service" || true

    if [[ -f "${SERVICE_FILE}" ]]; then
        rm -f "${SERVICE_FILE}"
        rm -f "${CONFIG_FILE}"
        rm -f "${LAUNCHER_FILE}"
        run_systemctl daemon-reload
        echo "Removed service file, config JSON, and launcher."
    fi
    rm -f "${TUNING_TABLE_FILE}"
    rm -rf "${SYSTEMD_USER_DIR}/${SERVICE_NAME}-tokenizer" "${STRATA_STATE_DIR}/${SERVICE_NAME}-tokenizer"
    echo "Uninstalled successfully. Configuration in ${ENV_FILE} is preserved."
}

cmd_start() {
    write_service_file
    if ! is_systemd_running; then
        echo "Error: Systemd is not running. Use 'exec' to run ${SERVICE_NAME} directly." >&2
        exit 1
    fi
    run_systemctl start "${SERVICE_NAME}.service"
}

cmd_stop() { run_systemctl stop "${SERVICE_NAME}.service"; }

cmd_restart() {
    write_service_file
    if ! is_systemd_running; then
        echo "Error: Systemd is not running. Use 'exec' to run ${SERVICE_NAME} directly." >&2
        exit 1
    fi
    run_systemctl restart "${SERVICE_NAME}.service"
}

cmd_status() { run_systemctl status "${SERVICE_NAME}.service"; }
cmd_enable() {
    write_service_file
    run_systemctl enable "${SERVICE_NAME}.service"
}
cmd_disable() { run_systemctl disable "${SERVICE_NAME}.service"; }
cmd_logs() { journalctl --user -u "${SERVICE_NAME}.service" "$@"; }

cmd_system_suspend_hook() {
    local subcmd="${1:-status}"
    local hook_path="/usr/lib/systemd/system-sleep/local-chat-strata.sh"

    case "${subcmd}" in
    status)
        if [[ -f "${hook_path}" ]]; then
            echo "System suspend hook is installed at ${hook_path}:"
            cat "${hook_path}"
        else
            echo "System suspend hook is NOT installed (${hook_path} absent)."
        fi
        ;;
    install)
        echo "Installing system suspend hook to ${hook_path} (requires sudo)..."
        sudo tee "${hook_path}" >/dev/null <<'EOF'
#!/bin/sh
case "$1/$2" in
pre/*)
    # Safety fallback: unfreeze user.slice if frozen by cgroup freezer
    echo 0 > /sys/fs/cgroup/user.slice/cgroup.freeze 2>/dev/null || true
    pid=$(pgrep -f local-chat-strata-launcher.py | head -n 1)
    [ -n "$pid" ] || exit 0
    uid=$(ps -o uid= -p "$pid" 2>/dev/null | tr -d ' ')
    [ -n "$uid" ] || exit 0
    marker="/run/user/${uid}/strata-reclaimed"
    rm -f "$marker"
    kill -USR1 "$pid" 2>/dev/null || true
    # Wait up to 30 seconds for flush + unload barrier to complete
    for i in $(seq 1 300); do
        [ -f "$marker" ] && break
        sleep 0.1
    done
    rm -f "$marker"
    ;;
post/*)
    pkill -USR2 -f local-chat-strata-launcher.py || true
    ;;
esac
EOF
        sudo chmod 755 "${hook_path}"
        # Configure systemd sleep services to keep user sessions unfrozen during sleep scripts
        for svc in systemd-suspend systemd-hibernate systemd-hybrid-sleep systemd-suspend-then-hibernate; do
            sudo mkdir -p "/etc/systemd/system/${svc}.service.d"
            sudo tee "/etc/systemd/system/${svc}.service.d/override.conf" >/dev/null <<'EOF'
[Service]
Environment="SYSTEMD_SLEEP_FREEZE_USER_SESSIONS=false"
EOF
        done
        sudo systemctl daemon-reload
        echo "Installed ${hook_path} and systemd sleep overrides successfully."
        ;;
    uninstall)
        echo "Removing system suspend hook from ${hook_path} (requires sudo)..."
        if [[ -f "${hook_path}" ]]; then
            sudo rm -f "${hook_path}"
            echo "Removed ${hook_path}."
        else
            echo "${hook_path} was not present."
        fi
        ;;
    *)
        echo "Usage: $0 system-suspend-hook [status|install|uninstall]" >&2
        exit 1
        ;;
    esac
}

cmd_edit() {
    mkdir -p "$(dirname "${ENV_FILE}")"
    touch "${ENV_FILE}"
    ${EDITOR:-nano} "${ENV_FILE}"
    echo "Restarting service to apply updated configuration..."
    cmd_restart
}

cmd_exec() {
    parse_env_args "$@"
    set -- "${COMMAND_ARGS[@]}"

    write_service_file

    if ! is_systemd_running; then
        echo "Warning: Systemd is not running. Running Strata directly in foreground..."
        exec /usr/bin/python3 "${LAUNCHER_FILE}" "$@"
    fi

    echo "Starting Strata as a transient systemd service..."
    local opts=(
        --user
        --pty
        --wait
        --collect
        --quiet
        -p "Type=exec"
    )

    while IFS= read -r opt; do
        if [ -n "$opt" ]; then
            opts+=(-p "$opt")
        fi
    done < <(get_shared_options transient)

    systemd-run "${opts[@]}" "${SETENV_OPTS[@]}" -- /usr/bin/python3 "${LAUNCHER_FILE}" "$@"
}

cmd_shell() {
    echo "Starting interactive shell in the Strata systemd environment..."
    parse_env_args "$@"
    set -- "${COMMAND_ARGS[@]}"

    local opts=(
        --user
        --pty
        --wait
        --collect
        --quiet
        -p "Type=exec"
    )

    while IFS= read -r opt; do
        if [ -n "$opt" ]; then
            opts+=(-p "$opt")
        fi
    done < <(get_shared_options transient)

    systemd-run "${opts[@]}" "${SETENV_OPTS[@]}" -- "${SHELL:-/bin/bash}" "$@"
}

cmd_run() {
    parse_env_args "$@"
    set -- "${COMMAND_ARGS[@]}"

    if [ $# -lt 1 ]; then
        echo "Error: run requires a command to execute." >&2
        exit 1
    fi
    echo "Running command inside the Strata environment: $*"

    local opts=(
        --user
        --pty
        --wait
        --collect
        --quiet
        -p "Type=exec"
    )

    while IFS= read -r opt; do
        if [ -n "$opt" ]; then
            opts+=(-p "$opt")
        fi
    done < <(get_shared_options transient)

    systemd-run "${opts[@]}" "${SETENV_OPTS[@]}" -- "$@"
}

wait_for_endpoint() {
    local url="$1"
    local max_retries="${2:-30}"
    local retry_delay="${3:-2}"
    local desc="${4:-endpoint}"

    echo "Waiting for ${desc} at ${url} to be ready..."
    local count=0
    while [ "$count" -lt "$max_retries" ]; do
        if curl -s -f -o /dev/null "${url}" 2>/dev/null; then
            echo "${desc} is ready."
            return 0
        fi
        sleep "$retry_delay"
        count=$((count + 1))
        echo -n "."
    done
    echo ""
    echo "Error: Timed out waiting for ${desc} at ${url}." >&2
    return 1
}

cmd_test() {
    echo "Running local-chat-strata validation tests..."
    load_env

    local host="${LCHAT_STRATA_HOST:-127.0.0.1}"
    local port="${LCHAT_STRATA_PORT:-20080}"
    local alias="${LCHAT_STRATA_ALIAS:-qwen3.8-flash-next}"
    local base_url="http://${host}:${port}"
    local context_file="${LOCAL_MODELS_DIR:-/data/public/machine-learning/models}/benchmark-context.md"

    local benchmark=false
    local extra_args=()
    while [ $# -gt 0 ]; do
        case "$1" in
        --benchmark) benchmark=true ;;
        --url)
            base_url="$2"
            shift
            ;;
        --model)
            alias="$2"
            shift
            ;;
        --context)
            context_file="$2"
            shift
            ;;
        *) extra_args+=("$1") ;;
        esac
        shift
    done

    echo "Using endpoint base: ${base_url}"

    wait_for_endpoint "${base_url}/v1/models" 30 2 "local-chat-strata" || return 1

    echo "Checking models endpoint: ${base_url}/v1/models"
    local models_json
    models_json=$(curl -s "${base_url}/v1/models")
    echo "Available models: ${models_json}"

    echo "Testing chat completion endpoint: ${base_url}/v1/chat/completions"
    local chat_resp
    chat_resp=$(curl -s -X POST "${base_url}/v1/chat/completions" \
        -H "Content-Type: application/json" \
        -d "{
            \"model\": \"${alias}\",
            \"messages\": [{\"role\": \"user\", \"content\": \"Say hello in one short sentence.\"}],
            \"max_tokens\": 32
        }")

    echo "Chat response: ${chat_resp}"
    if echo "${chat_resp}" | grep -q "choices"; then
        echo "SUCCESS: Chat completion test passed."
    else
        echo "FAILED: Chat response missing 'choices'."
        return 1
    fi

    echo "Scraping conversation-cache refusals: ${base_url}/metrics"
    local metrics_lines
    metrics_lines=$(curl -s --max-time 5 "${base_url}/metrics" | grep 'conversation_cache.refused' || true)
    if [ -n "${metrics_lines}" ]; then
        echo "${metrics_lines}"
    else
        echo "No conversation_cache.refused series (cache untouched or metrics unavailable)."
    fi

    echo "Checking recent journal for hipBLASLt tuning engagement..."
    local tuning_line
    tuning_line=$(journalctl --user -u "${SERVICE_NAME}.service" --no-pager -n 4000 2>/dev/null |
        grep -F 'hipBLASLt tuning enabled (48 rows, gfx1100, version 100202)' | tail -n 1 || true)
    if [ -n "${tuning_line}" ]; then
        echo "hipBLASLt tuning: PRESENT - ${tuning_line}"
    else
        echo "hipBLASLt tuning: ABSENT from the recent journal (engine not restarted, or fell back to hipBLASEx)."
    fi

    echo "Probing GPU expert-kernel support (gate/up IQ2_S, down IQ4_NL, n_embd 2560, n_ff 640)..."
    local engine_bin="${STRATA_ENGINE_BIN:-/usr/lib/strata/engine/strata}"
    if [[ -x "${engine_bin}" ]]; then
        local support_rc=0
        "${engine_bin}" --expert-support 22,20,2560,640 >/dev/null 2>&1 || support_rc=$?
        case "${support_rc}" in
        0) echo "Expert kernels: supported." ;;
        3) echo "Expert kernels: UNSUPPORTED by this build." ;;
        *) echo "Expert kernels: probe failed (rc=${support_rc}); not fatal." ;;
        esac
    else
        echo "Expert kernels: probe skipped (${engine_bin} not executable)."
    fi

    if [ "$benchmark" = "true" ]; then
        echo "Running chat benchmark via benchmark-helper.py..."
        local helper_script
        helper_script="$(dirname "$0")/../benchmarks/benchmark-helper.py"
        if [ -f "$helper_script" ]; then
            python3 "$helper_script" --mode chat --url "${base_url}" --model "${alias}" --context "${context_file}" "${extra_args[@]}"
        else
            echo "Warning: benchmarks/benchmark-helper.py not found, skipping benchmark."
        fi
    fi
}

cmd_cat() {
    load_env
    export LCHAT_STRATA_MODEL LCHAT_STRATA_PLE_MODEL LCHAT_STRATA_PACK
    export LCHAT_STRATA_MMPROJ LCHAT_STRATA_MTP LCHAT_STRATA_MTP_VOCAB LCHAT_STRATA_ESP
    export LCHAT_STRATA_ESP_SCALE LCHAT_STRATA_ESP_LAYERS STRATA_ENGINE_BIN STRATA_VISION_BIN
    export LCHAT_STRATA_SPEED LCHAT_STRATA_PREFILL LCHAT_STRATA_EXPERT_RAM_BUDGET
    export LCHAT_STRATA_PROMPT_CACHE LCHAT_STRATA_CONV_CACHE_SLOTS
    export LCHAT_STRATA_CONV_CACHE_MIB LCHAT_STRATA_CONV_CACHE_MIN_FREE_MIB
    export LCHAT_STRATA_CONV_CACHE_MIN_TOKENS LCHAT_STRATA_CONV_CACHE_PARK_GAIN
    export LCHAT_STRATA_MAX_CONTEXT LCHAT_STRATA_SPEC LCHAT_STRATA_SPEC_MIN_P
    export LCHAT_STRATA_SUFFIX_DRAFT LCHAT_STRATA_LOOKUP_CHAIN LCHAT_STRATA_DRAFTING LCHAT_STRATA_DRAFT_MODEL LCHAT_STRATA_PARALLEL
    export LCHAT_STRATA_ADAPT_ASYNC LCHAT_STRATA_ADAPT_EVERY
    export LCHAT_STRATA_ADAPT_SWAPS LCHAT_STRATA_ADAPT_DECAY
    export LCHAT_STRATA_KV LCHAT_STRATA_KV_RESIDENT LCHAT_STRATA_KV_GROW
    export LCHAT_STRATA_SLOT_SAVE_PATH LCHAT_STRATA_EXPERT_CACHE
    export LCHAT_STRATA_VRAM_RESERVE_MIB LCHAT_STRATA_VISION LCHAT_STRATA_VISION_TOKENS
    export LCHAT_STRATA_TEMPERATURE LCHAT_STRATA_REPEAT_PENALTY LCHAT_STRATA_TOP_P LCHAT_STRATA_TOP_K
    export LCHAT_STRATA_PCIE_FRAC LCHAT_STRATA_PLE_IO LCHAT_STRATA_ALIAS LCHAT_STRATA_ALIASES
    export LCHAT_STRATA_TOKENIZER_DIR LCHAT_STRATA_CHAT_TEMPLATE_KWARGS
    export LCHAT_STRATA_EXPERT_PROFILE LCHAT_STRATA_EXPERT_PROFILE_SAVE
    export LCHAT_STRATA_IDLE_UNLOAD LCHAT_STRATA_IDLE_CACHE_CLEAR LCHAT_STRATA_CONV_SPILL_DIR LCHAT_STRATA_CONV_SPILL_MIB LCHAT_STRATA_CONV_SPILL_PERSIST LCHAT_STRATA_BATCH_MTP_FUSED
    echo "=== Service File: ${SERVICE_FILE} ==="
    generate_service_file
    echo ""
    echo "=== Environment File: ${ENV_FILE} ==="
    if [[ -f "${ENV_FILE}" ]]; then
        cat "${ENV_FILE}"
    else
        generate_env_file
    fi
    echo ""
    echo "=== Config JSON: ${CONFIG_FILE} ==="
    generate_config_json
    echo ""
    echo "=== Launcher Script: ${LAUNCHER_FILE} ==="
    generate_launcher_script
}

usage() {
    cat <<EOF
Usage: $0 <command> [args...]
Commands:
  install [--no-start] [--new-config] - Setup service and default configuration
  uninstall - Stop and remove systemd service, config JSON, and launcher
  start     - Start the systemd service
  stop      - Stop the systemd service
  restart   - Restart the systemd service
  status    - View systemd service status
  enable    - Enable systemd service on boot
  disable   - Disable systemd service on boot
  logs      - Tail the systemd service logs
  edit      - Edit the .env config file and restart the service upon exit
  exec      - Run Strata server as a transient systemd user service
  run       - Run a command inside the Strata environment
  shell     - Spawn an interactive shell in the Strata environment
  cat       - Print service file, environment config, config JSON, and launcher script
  system-suspend-hook [status|install|uninstall] - Manage /usr/lib/systemd/system-sleep hook
  test [--benchmark ...] - Run validation tests or benchmarks (chat + vision)
EOF
}

main() {
    if [ $# -lt 1 ]; then
        usage
        exit 1
    fi

    COMMAND="$1"
    shift

    case "$COMMAND" in
    install) cmd_install "$@" ;;
    uninstall) cmd_uninstall ;;
    start) cmd_start ;;
    stop) cmd_stop ;;
    restart) cmd_restart ;;
    status) cmd_status ;;
    enable) cmd_enable ;;
    disable) cmd_disable ;;
    logs) cmd_logs "$@" ;;
    edit) cmd_edit ;;
    exec) cmd_exec "$@" ;;
    run) cmd_run "$@" ;;
    shell) cmd_shell "$@" ;;
    cat) cmd_cat ;;
    system-suspend-hook) cmd_system_suspend_hook "$@" ;;
    test) cmd_test "$@" ;;
    *)
        echo "Unknown command: $COMMAND"
        usage
        exit 1
        ;;
    esac
}

main "$@"
