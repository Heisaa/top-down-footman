ARG AGENTBOX_BASE_IMAGE=agentbox/fullstack:latest
FROM ${AGENTBOX_BASE_IMAGE}

USER root

# Add project-specific system packages here. For example:
# RUN apt-get update \
#     && apt-get install -y --no-install-recommends ffmpeg \
#     && rm -rf /var/lib/apt/lists/*

# Godot engine (standard build, no .NET). Runs headless for --import, --headless
# runs and export; no extra X11 packages are needed on the fullstack base image.
ARG GODOT_VERSION=4.7.1
ARG GODOT_RELEASE=stable
RUN set -eux; \
    case "$(dpkg --print-architecture)" in \
        amd64) godot_arch="x86_64" ;; \
        arm64) godot_arch="arm64" ;; \
        *) echo "unsupported architecture for Godot: $(dpkg --print-architecture)" >&2; exit 1 ;; \
    esac; \
    zip="Godot_v${GODOT_VERSION}-${GODOT_RELEASE}_linux.${godot_arch}.zip"; \
    base="https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-${GODOT_RELEASE}"; \
    tmp="$(mktemp -d)"; cd "$tmp"; \
    curl -fsSL -O "${base}/${zip}"; \
    curl -fsSL -O "${base}/SHA512-SUMS.txt"; \
    grep " ${zip}\$" SHA512-SUMS.txt | sha512sum -c -; \
    unzip -q "${zip}"; \
    install -Dm755 "Godot_v${GODOT_VERSION}-${GODOT_RELEASE}_linux.${godot_arch}" /opt/godot/godot; \
    ln -sf /opt/godot/godot /usr/local/bin/godot; \
    cd /; rm -rf "$tmp"; \
    godot --headless --version

# Export templates are ~1 GB unpacked and are only needed to run `godot --export-*`.
# Uncomment to bake them in:
# RUN set -eux; \
#     tmp="$(mktemp -d)"; cd "$tmp"; \
#     tpz="Godot_v${GODOT_VERSION}-${GODOT_RELEASE}_export_templates.tpz"; \
#     curl -fsSL -O "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-${GODOT_RELEASE}/${tpz}"; \
#     unzip -q "${tpz}"; \
#     mkdir -p /home/agent/.local/share/godot/export_templates; \
#     mv templates "/home/agent/.local/share/godot/export_templates/${GODOT_VERSION}.${GODOT_RELEASE}"; \
#     chown -R agent:agent /home/agent/.local/share/godot; \
#     cd /; rm -rf "$tmp"
