#!/bin/bash
# Bundle FFmpeg + FFprobe with all dylib dependencies into VCR/Resources
#
# Usage: ./bundle-ffmpeg.sh [path-to-ffmpeg]
#
# This script:
# 1. Copies ffmpeg and ffprobe binaries
# 2. Copies all non-system dylib dependencies (recursively)
# 3. Rewrites dylib paths to use @executable_path for app bundle portability
#
# For development: the BundledToolResolver also falls back to Homebrew,
# so you can skip this script and just use Homebrew-installed ffmpeg.

set -e

RESOURCES_DIR="VCR/Resources"

# Find FFmpeg
if [ -n "$1" ]; then
    FFMPEG_PATH="$1"
    FFPROBE_PATH="$(dirname "$1")/ffprobe"
elif [ -x "/opt/homebrew/bin/ffmpeg" ]; then
    FFMPEG_PATH="/opt/homebrew/bin/ffmpeg"
    FFPROBE_PATH="/opt/homebrew/bin/ffprobe"
elif [ -x "/usr/local/bin/ffmpeg" ]; then
    FFMPEG_PATH="/usr/local/bin/ffmpeg"
    FFPROBE_PATH="/usr/local/bin/ffprobe"
else
    echo "Error: FFmpeg not found. Install via Homebrew: brew install ffmpeg"
    exit 1
fi

echo "FFmpeg:  $FFMPEG_PATH"
echo "FFprobe: $FFPROBE_PATH"
echo "Version: $($FFMPEG_PATH -version | head -1)"
echo ""

# Create directories
mkdir -p "$RESOURCES_DIR/lib"

# Copy binaries
echo "Copying binaries..."
cp "$FFMPEG_PATH" "$RESOURCES_DIR/ffmpeg"
cp "$FFPROBE_PATH" "$RESOURCES_DIR/ffprobe"
chmod +x "$RESOURCES_DIR/ffmpeg" "$RESOURCES_DIR/ffprobe"

# Collect all non-system dylibs (recursive)
collect_dylibs() {
    local binary="$1"
    otool -L "$binary" 2>/dev/null \
        | awk 'NR>1 {print $1}' \
        | grep -v "^/System\|^/usr/lib\|^@" \
        || true
}

SEEN_DYLIBS=()
copy_dylibs() {
    local binary="$1"
    for dylib in $(collect_dylibs "$binary"); do
        local basename=$(basename "$dylib")
        # Skip if already processed
        if [[ " ${SEEN_DYLIBS[*]} " == *" $basename "* ]]; then
            continue
        fi
        SEEN_DYLIBS+=("$basename")

        if [ -f "$dylib" ]; then
            echo "  Copying $basename"
            cp "$dylib" "$RESOURCES_DIR/lib/$basename"
            chmod 644 "$RESOURCES_DIR/lib/$basename"
            # Recurse into this dylib's dependencies
            copy_dylibs "$dylib"
        else
            echo "  WARNING: $dylib not found"
        fi
    done
}

echo "Copying dylib dependencies..."
copy_dylibs "$FFMPEG_PATH"
copy_dylibs "$FFPROBE_PATH"

# Rewrite dylib paths in binaries and dylibs
echo ""
echo "Rewriting dylib paths..."

rewrite_paths() {
    local binary="$1"
    for dylib in $(collect_dylibs "$binary"); do
        local basename=$(basename "$dylib")
        install_name_tool -change "$dylib" "@executable_path/../Resources/lib/$basename" "$binary" 2>/dev/null || true
    done
}

# Fix the binaries
echo "  Fixing ffmpeg"
rewrite_paths "$RESOURCES_DIR/ffmpeg"
echo "  Fixing ffprobe"
rewrite_paths "$RESOURCES_DIR/ffprobe"

# Fix each dylib's dependencies and install name
for dylib in "$RESOURCES_DIR/lib/"*.dylib; do
    local_name=$(basename "$dylib")
    echo "  Fixing $local_name"
    # Set the install name to @loader_path relative
    install_name_tool -id "@executable_path/../Resources/lib/$local_name" "$dylib" 2>/dev/null || true
    # Rewrite its dependencies
    for dep in $(collect_dylibs "$dylib"); do
        dep_base=$(basename "$dep")
        install_name_tool -change "$dep" "@executable_path/../Resources/lib/$dep_base" "$dylib" 2>/dev/null || true
    done
done

echo ""
echo "Verifying..."
# Quick check that ffmpeg doesn't reference Homebrew paths anymore
remaining=$(otool -L "$RESOURCES_DIR/ffmpeg" | grep "/opt/homebrew\|/usr/local" | wc -l | tr -d ' ')
if [ "$remaining" -gt 0 ]; then
    echo "WARNING: $remaining Homebrew references remain:"
    otool -L "$RESOURCES_DIR/ffmpeg" | grep "/opt/homebrew\|/usr/local"
else
    echo "All paths rewritten successfully."
fi

echo ""
echo "Bundled files:"
ls -lh "$RESOURCES_DIR/ffmpeg" "$RESOURCES_DIR/ffprobe"
echo ""
ls -lh "$RESOURCES_DIR/lib/"
echo ""
echo "Done! FFmpeg is bundled in $RESOURCES_DIR/"
echo ""
echo "For distribution, codesign with:"
echo "  codesign --force --sign \"Developer ID\" $RESOURCES_DIR/ffmpeg"
echo "  codesign --force --sign \"Developer ID\" $RESOURCES_DIR/ffprobe"
echo "  codesign --force --sign \"Developer ID\" $RESOURCES_DIR/lib/*.dylib"
