#!/bin/bash
set -euo pipefail

# ─────────────────────────────────────────────────
# openOwl setup script
# Initializes ghostty submodule and builds GhosttyKit xcframework.
# Caches build output by ghostty commit SHA to avoid redundant rebuilds.
# ─────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
GHOSTTY_DIR="$PROJECT_DIR/ghostty"
CACHE_BASE="$HOME/.cache/openowl/ghosttykit"
XCFRAMEWORK_LINK="$PROJECT_DIR/GhosttyKit.xcframework"
RESOURCES_LINK="$PROJECT_DIR/ghostty-resources"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[openOwl]${NC} $1"; }
warn()  { echo -e "${YELLOW}[openOwl]${NC} $1"; }
error() { echo -e "${RED}[openOwl]${NC} $1" >&2; }

# ─── Check prerequisites ───

check_prerequisites() {
    if ! command -v zig &>/dev/null; then
        error "zig not found. Install with: brew install zig"
        exit 1
    fi
    info "zig version: $(zig version)"

    if ! command -v git &>/dev/null; then
        error "git not found"
        exit 1
    fi

    # Xcode 27+ ships the Metal compiler as a downloadable component. Without it
    # the libghostty build fails while compiling src/renderer/shaders/shaders.metal.
    if ! xcrun -sdk macosx metal --version &>/dev/null; then
        error "Metal Toolchain missing. Install with: xcodebuild -downloadComponent MetalToolchain"
        exit 1
    fi
}

# ─── Initialize submodule ───

init_submodule() {
    if [ ! -f "$GHOSTTY_DIR/.gitmodules" ] && [ ! -f "$GHOSTTY_DIR/build.zig" ]; then
        info "Initializing ghostty submodule..."
        cd "$PROJECT_DIR"
        git submodule update --init --recursive ghostty
    else
        info "Ghostty submodule already initialized"
    fi
}

# ─── Build GhosttyKit ───

build_ghosttykit() {
    cd "$GHOSTTY_DIR"

    # Default to ReleaseFast, matching the v1.0.5 runtime behavior.
    # ReleaseSafe is useful when diagnosing libghostty memory-safety bugs, but
    # its safety traps terminate the host app, so keep it opt-in:
    #   OPTIMIZE=ReleaseSafe ./scripts/setup.sh
    local optimize="${OPTIMIZE:-ReleaseFast}"

    # Get current commit SHA
    local sha
    sha=$(git rev-parse HEAD)
    # Cache key includes optimize mode so switching modes does not reuse the
    # wrong binary. For ReleaseFast, keep compatibility with the legacy
    # unsuffixed cache created before the key included optimize mode.
    local cache_dir="$CACHE_BASE/${sha}-${optimize}"
    local cached_xcframework="$cache_dir/GhosttyKit.xcframework"
    if [ "$optimize" = "ReleaseFast" ] && [ ! -d "$cached_xcframework" ]; then
        local legacy_cache_dir="$CACHE_BASE/$sha"
        if [ -d "$legacy_cache_dir/GhosttyKit.xcframework" ]; then
            cache_dir="$legacy_cache_dir"
            cached_xcframework="$cache_dir/GhosttyKit.xcframework"
        fi
    fi

    # Check cache
    if [ -d "$cached_xcframework" ]; then
        info "Using cached GhosttyKit for commit ${sha:0:8} (${optimize})"
    else
        info "Building GhosttyKit for commit ${sha:0:8} (${optimize})..."
        info "This may take 5-10 minutes on first build."

        zig build \
            -Demit-xcframework=true \
            -Dxcframework-target=universal \
            "-Doptimize=${optimize}"

        # Find the built xcframework
        local built_path="$GHOSTTY_DIR/zig-out/macos/GhosttyKit.xcframework"
        if [ ! -d "$built_path" ]; then
            # Try alternative path
            built_path="$GHOSTTY_DIR/macos/GhosttyKit.xcframework"
        fi

        if [ ! -d "$built_path" ]; then
            error "GhosttyKit.xcframework not found after build"
            error "Searched: $GHOSTTY_DIR/zig-out/macos/ and $GHOSTTY_DIR/macos/"
            error "Listing zig-out contents:"
            find "$GHOSTTY_DIR/zig-out" -name "*.xcframework" -type d 2>/dev/null || true
            exit 1
        fi

        # Cache xcframework and resources
        mkdir -p "$cache_dir"
        cp -R "$built_path" "$cached_xcframework"

        # Cache resources (shell-integration, themes, terminfo)
        local resources_src="$GHOSTTY_DIR/zig-out/share/ghostty"
        if [ -d "$resources_src" ]; then
            cp -R "$resources_src" "$cache_dir/resources"
        fi

        # terminfo lives outside the ghostty subdir — merge it into resources
        local terminfo_src="$GHOSTTY_DIR/zig-out/share/terminfo"
        if [ -d "$terminfo_src" ]; then
            mkdir -p "$cache_dir/resources/terminfo"
            cp -R "$terminfo_src"/* "$cache_dir/resources/terminfo/"
        fi

        info "Cached to $cache_dir"
    fi

    # Create symlinks in project root
    ln -sfn "$cached_xcframework" "$XCFRAMEWORK_LINK"
    info "Symlinked GhosttyKit.xcframework → ${sha:0:8}"

    local cached_resources="$cache_dir/resources"
    if [ -d "$cached_resources" ]; then
        ln -sfn "$cached_resources" "$RESOURCES_LINK"
        info "Symlinked ghostty-resources → ${sha:0:8}"
    fi
}

# ─── Build libghostty-vt (opt-in) ───

# The iOS remote client renders with libghostty-vt (the internal embedder
# xcframework is macOS-only since Ghostty 1.4). Build it with:
#   LIBVT=1 ./scripts/setup.sh
# Cached per commit like GhosttyKit so the dev loop stays fast.
build_libvt() {
    [ "${LIBVT:-0}" = "1" ] || return 0
    cd "$GHOSTTY_DIR"

    local sha optimize cache_dir cached_xcframework
    sha=$(git rev-parse HEAD)
    optimize="${OPTIMIZE:-ReleaseFast}"
    cache_dir="$CACHE_BASE/${sha}-libvt-${optimize}"
    cached_xcframework="$cache_dir/ghostty-vt.xcframework"

    if [ -d "$cached_xcframework" ]; then
        info "Using cached libghostty-vt for commit ${sha:0:8}"
    else
        info "Building libghostty-vt for commit ${sha:0:8}..."
        zig build \
            -Demit-lib-vt=true \
            -Demit-xcframework=true \
            -Dxcframework-target=universal \
            "-Doptimize=${optimize}"

        local built_path="$GHOSTTY_DIR/zig-out/lib/ghostty-vt.xcframework"
        if [ ! -d "$built_path" ]; then
            error "ghostty-vt.xcframework not found at $built_path"
            exit 1
        fi

        mkdir -p "$cache_dir"
        cp -R "$built_path" "$cached_xcframework"
        info "Cached to $cache_dir"
    fi

    ln -sfn "$cached_xcframework" "$PROJECT_DIR/ghostty-vt.xcframework"
    info "Symlinked ghostty-vt.xcframework → ${sha:0:8}"
}

# ─── Verify ───

verify() {
    if [ ! -d "$XCFRAMEWORK_LINK" ]; then
        error "GhosttyKit.xcframework symlink missing"
        exit 1
    fi

    # Check that the header exists
    local header="$XCFRAMEWORK_LINK/macos-arm64_x86_64/Headers/ghostty.h"
    if [ ! -f "$header" ]; then
        error "ghostty.h not found at $header"
        exit 1
    fi

    info "✓ GhosttyKit.xcframework ready"
    info "✓ Header: $header"
}

# ─── Main ───

main() {
    info "Setting up openOwl development environment..."
    check_prerequisites
    init_submodule
    build_ghosttykit
    build_libvt
    verify
    info "Setup complete! Run 'xcodegen generate' to create the Xcode project."
}

main "$@"
