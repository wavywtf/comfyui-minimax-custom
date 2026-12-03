
#!/usr/bin/env bash
set -uo pipefail

export PATH="/opt/venv/bin:$PATH"

COMFY="/ComfyUI"
PERSIST="/workspace/ComfyUI"
MODELS="$PERSIST/models"
NODES="$PERSIST/custom_nodes"
PY="/opt/venv/bin/python"

mkdir -p "$MODELS" "$NODES"

exec > >(tee -a /workspace/custom-setup.log) 2>&1

FAILED=0

echo "========================================"
echo " WAVY - CUSTOM MINIMAX H3 SETUP"
echo "========================================"

run() {
    if "$@"; then
        return 0
    else
        echo "WARNING: Step failed."
        FAILED=$((FAILED + 1))
        return 1
    fi
}

# ========================================
# DOWNLOAD HELPERS
# ========================================

download() {
    local repo="$1"
    local remote="$2"
    local dest="$3"
    local url="https://huggingface.co/$repo/resolve/main/$remote"
    local auth=()

    mkdir -p "$(dirname "$dest")"

    if [ -s "$dest" ]; then
        echo "SKIPPING: $(basename "$dest")"
        return 0
    fi

    if [ -n "${HF_TOKEN:-}" ]; then
        auth=(--header="Authorization: Bearer $HF_TOKEN")
    fi

    echo "DOWNLOADING: $(basename "$dest")"

    wget -q --show-progress -c \
        --tries=5 --timeout=60 \
        "${auth[@]}" \
        -O "$dest.part" "$url" &&
    mv "$dest.part" "$dest"
}

d() {
    run download "$1" "$2/$3" "$MODELS/$2/$3"
}

m="Comfy-Org/MiniMax-H3"
s="Comfy-Org/SDPose"
q="Comfy-Org/Qwen-Image-2.1"

# ========================================
# MINIMAX H3
# ========================================

echo "Installing MiniMax H3 models..."

d "$m" model_patches minimax_h3_fun_controlnet_union_pruned_int8_convrot.safetensors

d "$m" model_patches minimax_h3_fun_controlnet_union_2.0_pruned_int8_convrot.safetensors

d "$m" text_encoders qwen3vl_32b_minimax_h3_nvfp4_awq.safetensors

# ========================================
# SDPOSE AND SAM3.1
# ========================================

echo "Installing SDPose and SAM3.1..."

d "$s" checkpoints sdpose_wholebody_fp16.safetensors

d "$s" diffusion_models rt_detr_v4-x-hgnet_fp16.safetensors

d Comfy-Org/sam3.1 checkpoints sam3.1_multiplex_fp16.safetensors

# ========================================
# QWEN IMAGE 2.1
# ========================================

echo "Installing Qwen Image 2.1..."

d "$q" vae qwen_image_2.1_vae_bf16.safetensors

d "$q" text_encoders qwen3.5_9b_qwen_image_2.1_pe_i2i.int8_convrot.safetensors

d "$q" text_encoders qwen3vl_8b_int8_convrot.safetensors

d "$q" diffusion_models qwen_image_2.1_int8_convrot.safetensors

# ========================================
# MINIMAX H3 LORAS
# ========================================

echo "Installing MiniMax LoRAs..."

run download \
    fal/MiniMax-H3-Realism-People-LoRA \
    h3-realism-people-t2v-i2v-r2v.safetensors \
    "$MODELS/loras/h3-realism-people-t2v-i2v-r2v.safetensors"

run download \
    akatz-ai/MiniMax-H3-Character-Swap-LoRA \
    h3_character_swap_v1.5.safetensors \
    "$MODELS/loras/h3_character_swap_v1.5.safetensors"

# ========================================
# CUSTOM NODES
# ========================================

clone_node() {
    local repo="$1"
    local name="${repo##*/}"
    local dest="$NODES/$name"

    if [ -d "$dest/.git" ]; then
        echo "EXISTS: $name"
    else
        echo "CLONING: $name"
        git clone "https://github.com/$repo.git" "$dest" || return 1
    fi
}

echo "Installing custom nodes..."

run clone_node diodiogod/TTS-Audio-Suite
run clone_node filliptm/ComfyUI_Fill-ChatterBox
run clone_node christian-byrne/audio-separation-nodes-comfyui
run clone_node ZURAVFX/ComfyUI_zura_nodes

# ========================================
# AUDIO DEPENDENCIES
# ========================================

install_requirements() {
    local dir="$NODES/$1"

    if [ -f "$dir/requirements.txt" ]; then
        "$PY" -m pip install -r "$dir/requirements.txt"
    else
        echo "Missing requirements: $dir"
        return 1
    fi
}

echo "Installing audio dependencies..."

run install_requirements ComfyUI_Fill-ChatterBox
run install_requirements audio-separation-nodes-comfyui
run install_requirements ComfyUI_zura_nodes

# TTS Audio Suite installer

if [ -f "$NODES/TTS-Audio-Suite/install.py" ]; then
    run bash -c "cd '$NODES/TTS-Audio-Suite' && '$PY' install.py"
else
    echo "TTS Audio Suite installer missing."
    FAILED=$((FAILED + 1))
fi

# ========================================
# FFMPEG AND UV
# ========================================

echo "Checking FFmpeg and uv..."

if ! command -v ffmpeg >/dev/null ||
   ! command -v ffprobe >/dev/null; then
    run bash -c "apt-get update && apt-get install -y ffmpeg"
fi

if ! command -v uv >/dev/null; then
    run "$PY" -m pip install uv
fi

# ========================================
# LONGCAT ISOLATED ENVIRONMENT
# ========================================

setup_longcat() (
    set -e

    L="$MODELS/ZuraLongCat"
    Z="$NODES/ComfyUI_zura_nodes"

    mkdir -p "$L"

    export UV_PYTHON_INSTALL_DIR="$L/python"

    # Keep MiniMax's torch constraints out of LongCat.
    unset PIP_CONSTRAINT
    unset UV_CONSTRAINT
    unset PIP_BUILD_CONSTRAINT

    if [ ! -x "$L/.venv/bin/python" ]; then
        uv venv --python 3.11 "$L/.venv"
    fi

    uv pip install \
        --python "$L/.venv/bin/python" \
        torch==2.8.0 torchaudio==2.8.0 \
        --index-url https://download.pytorch.org/whl/cu128

    uv pip install \
        --python "$L/.venv/bin/python" \
        -r "$Z/longcat_runtime/requirements.txt"

    cd "$Z"

    if ! "$PY" setup_longcat.py --check --root "$L"; then
        "$PY" setup_longcat.py --install --root "$L"
        "$PY" setup_longcat.py --check --root "$L"
    fi
)

echo "Installing LongCat..."

run setup_longcat

# ========================================
# LONGCAT PYTHON SYMLINK FIX
# ========================================

patch_longcat() {
    local f="$NODES/ComfyUI_zura_nodes/longcat.py"

    if [ ! -f "$f" ]; then
        echo "ERROR: LongCat source file missing."
        return 1
    fi

    if grep -Fq 'value = value.absolute() if key == "python" else value.resolve()' "$f"; then
        echo "SKIPPING: LongCat already patched."
        return 0
    fi

    if ! grep -Fq 'value = value.resolve()' "$f"; then
        echo "WARNING: LongCat source changed. Review patch."
        return 1
    fi

    if [ ! -f "$f.bak" ]; then
        cp "$f" "$f.bak" || return 1
    fi

    sed -i 's/value = value.resolve()/value = value.absolute() if key == "python" else value.resolve()/' "$f" || return 1

    grep -Fq 'value = value.absolute() if key == "python" else value.resolve()' "$f" || return 1

    echo "SUCCESS: LongCat Python path patched."
}

run patch_longcat

echo "Verifying LongCat runtime..."

run "$MODELS/ZuraLongCat/.venv/bin/python" -u -c "import numpy,torch,torchaudio,transformers,librosa,soundfile; print('LONGCAT DEPENDENCIES OK'); print(torch.cuda.get_device_name(0))"

# ========================================
# INSTALLATION SUMMARY
# ========================================

echo "========================================"

if [ "$FAILED" -eq 0 ]; then
    echo " CUSTOM SETUP COMPLETED SUCCESSFULLY"
else
    echo " CUSTOM SETUP COMPLETED WITH ERRORS"
    echo " Failed steps: $FAILED"
fi

echo " Log: /workspace/custom-setup.log"
echo " Continuing original Hearmeman startup..."
echo "========================================"

exit 0
