#!/bin/bash
# Builds the emscripten (wasm32) libraries of this Skia branch for ArcSite's
# lib repo (lib-repo add -n skia -p emscripten -a wasm32 -c release|debug).
#
# usage: arcsite/build_emscripten.sh <emsdk dir> <Release|Debug> <package dir>
#
# Prerequisites, run once from the Skia root:
#   python3 tools/git-sync-deps   # third_party/externals at the DEPS revisions
#   bin/fetch-gn                  # and ninja on PATH
# and ICU's icupkg on PATH (e.g. Homebrew icu4c: $(brew --prefix icu4c)/sbin).
#
# emsdk 5.0.6 is the version the packages are built with; the web engine that
# links them has to use -fwasm-exceptions (see SUPPORT_LONGJMP below).
#
# SOURCE_PATH_IN_BINARY (optional): the path the Skia directory is given in
# the file names that Debug builds' assertions carry (libwebp has some); by
# default the real path. Package arc1.2-b1 was built with /Users/yong/dev/skia,
# the path package arc1.2 carries, so that only the intended changes differ.
set -eu

EMSDK_DIR=$(cd "$1" && pwd)
CONFIG=$2
mkdir -p "$3"
PACKAGE_DIR=$(cd "$3" && pwd)
# The physical path: GN takes the source root from getcwd().
SKIA_DIR=$(cd "$(dirname "$0")/.." && pwd -P)
OUT=out/emscripten_wasm32_$CONFIG
EMSCRIPTEN="$EMSDK_DIR/upstream/emscripten"

# Debug is a non-official build: Skia does not allow is_debug in an official
# one. Being a developer build, it also brings in the SPIR-V validator
# (libspvtools, libspvtools_val) and Skia's other debug-only defaults.
if [ "$CONFIG" = Release ]; then
    IS_OFFICIAL_BUILD=true
    IS_DEBUG=false
elif [ "$CONFIG" = Debug ]; then
    IS_OFFICIAL_BUILD=false
    IS_DEBUG=true
else
    echo "config must be Release or Debug, not '$CONFIG'" >&2
    exit 1
fi

# Break-iterator dictionaries left out of the embedded ICU data: they only
# serve word and line breaking inside Thai, Lao, Khmer and Burmese text, and
# take two thirds of the data. Without them ICU treats a run of those scripts
# as one word, so lines wrap there at spaces, or at grapheme boundaries when a
# run is wider than the line.
ICU_DATA_REMOVED_ITEMS="
brkitr/burmesedict.dict
brkitr/khmerdict.dict
brkitr/laodict.dict
brkitr/thaidict.dict
"

cd "$SKIA_DIR"
# Outside $OUT: GN refuses an input inside the build directory that no target
# generates.
ICU_DATA_DIR=out/icu_data
mkdir -p "$ICU_DATA_DIR"

ICU_DATA="$SKIA_DIR/$ICU_DATA_DIR/icudtl.dat"
echo "$ICU_DATA_REMOVED_ITEMS" | sed '/^$/d' > "$ICU_DATA_DIR/removed_items.txt"
# --ignore-deps: brkitr/root.res still names the removed dictionaries; ICU
# falls back to no dictionary when one is missing. --auto_toc_prefix: the
# items are named icudt69l/..., not after the file.
icupkg --ignore-deps --auto_toc_prefix -r "$ICU_DATA_DIR/removed_items.txt" \
    third_party/externals/icu/flutter/icudtl.dat "$ICU_DATA"

# SUPPORT_LONGJMP=wasm: setjmp/longjmp (libpng, FreeType and Skia's PNG and
# JPEG codecs) with WebAssembly exception handling instead of calls out to
# JavaScript, as a program built with -fwasm-exceptions requires.
EXTRA_CFLAGS='"-pthread", "-DSKNX_NO_SIMD", "-DSK_DISABLE_LEGACY_SHADERCONTEXT", "-sSUPPORT_LONGJMP=wasm"'
if [ -n "${SOURCE_PATH_IN_BINARY:-}" ]; then
    EXTRA_CFLAGS="$EXTRA_CFLAGS, \"-fmacro-prefix-map=$SKIA_DIR=$SOURCE_PATH_IN_BINARY\""
fi
bin/gn gen "$OUT" --args="
target_cpu=\"wasm\"
is_official_build=$IS_OFFICIAL_BUILD
is_debug=$IS_DEBUG
is_component_build=false
cc=\"$EMSCRIPTEN/emcc\"
cxx=\"$EMSCRIPTEN/em++\"
ar=\"$EMSCRIPTEN/emar\"
extra_cflags=[$EXTRA_CFLAGS]
third_party_isystem=false
skia_use_system_harfbuzz=false
skia_use_system_icu=false
skia_use_system_libjpeg_turbo=false
skia_use_system_libpng=false
skia_use_system_libwebp=false
skia_use_system_freetype2=false
skia_use_system_zlib=false
skia_enable_fontmgr_custom_directory=true
skia_enable_fontmgr_custom_embedded=true
skia_enable_fontmgr_custom_empty=true
skia_enable_fontmgr_fontconfig=false
skia_enable_fontmgr_android=false
skia_use_freetype=true
skia_use_freetype_woff2=true
skia_use_harfbuzz=true
skia_use_icu=true
skia_icu_data_file=\"$ICU_DATA\"
skia_use_libheif=true
skia_use_webgl=true
skia_gl_standard=\"webgl\"
skia_use_dng_sdk=false
skia_use_piex=false
skia_use_libgifcodec=false
skia_use_wuffs=true
skia_use_sfntly=false
skia_use_expat=false
"

ninja -C "$OUT" -j "${JOBS:-8}" skia modules/skshaper:skshaper

cp -p "$OUT"/*.a "$PACKAGE_DIR"
