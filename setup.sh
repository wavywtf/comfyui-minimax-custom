
#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/venv/bin:$PATH"

COMFY="/workspace/ComfyUI"
MODELS="$COMFY/models"
NODES="$COMFY/custom_nodes"
WORKFLOWS="$COMFY/user/default/workflows"

echo "Starting custom MiniMax H3 setup..."

mkdir -p "$MODELS" "$NODES" "$WORKFLOWS"

download() {
    local url="$1"
    local dest="$2"

    mkdir -p "$(dirname "$dest")"

    if [ -s "$dest" ]; then
        echo "Already exists: $(basename "$dest")"
    else
        echo "Downloading: $(basename "$dest")"

        wget -c --tries=5 \
            "$url" -O "$dest.part"

        mv "$dest.part" "$dest"
    fi
}

install_node() {
    local repo="$1"
    local name
    name="$(basename "$repo" .git)"
    local dest="$NODES/$name"

    if [ ! -d "$dest" ]; then
        git clone "$repo" "$dest"
    else
        echo "Node already exists: $name"
    fi

    if [ -f "$dest/requirements.txt" ]; then
        python -m pip install -r "$dest/requirements.txt"
    fi
}

# ==========================
# MINIMAX ADDITIONAL MODELS
# ==========================

# Add model downloads here.

# ==========================
# ADDITIONAL CUSTOM NODES
# ==========================

# Add custom node installations here.

# ==========================
# ADDITIONAL DEPENDENCIES
# ==========================

# Add dependency installations here.

echo "Custom MiniMax H3 setup completed."
