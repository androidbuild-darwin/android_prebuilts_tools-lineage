#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

# Build the PNG resizing/quantization tool used by vendor/lineage/bootanimation.
# ImageMagick and libpng are linked statically; only macOS system libraries remain.
test "$(uname -s)" = Darwin && test "$(uname -m)" = x86_64
repo_dir=$(cd "$(dirname "$0")" && pwd)
cache_dir=${MOGRIFY_SOURCE_CACHE:-"${TMPDIR:-/tmp}/lineage-mogrify-sources"}
mkdir -p "$cache_dir"
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/lineage-mogrify.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT

fetch() {
    local name=$1 url=$2 checksum=$3
    if [ ! -f "$cache_dir/$name" ]; then
        curl --fail --location --retry 2 "$url" -o "$cache_dir/$name"
    fi
    echo "$checksum  $cache_dir/$name" | shasum -a 256 -c -
    tar -xzf "$cache_dir/$name" -C "$build_dir"
}

fetch imagemagick.tar.gz \
    https://codeload.github.com/ImageMagick/ImageMagick6/tar.gz/refs/tags/6.9.13-59 \
    867f2194939459047475475f7c15413e46c529acb57f779080298901508cc4e3
fetch libpng.tar.gz \
    https://codeload.github.com/pnggroup/libpng/tar.gz/refs/tags/v1.6.50 \
    71158e53cfdf2877bc99bcab33641d78df3f48e6e0daad030afe9cb8c031aa46

export MACOSX_DEPLOYMENT_TARGET=11.0
export CC="$(xcrun --find clang)"
export CXX="$(xcrun --find clang++)"
export CFLAGS="-O2 -arch x86_64"
export CXXFLAGS="$CFLAGS"
export SDKROOT="$(xcrun --show-sdk-path)"
prefix="$build_dir/install"
jobs=${JOBS:-4}
# pkg-config is a build dependency only. Restrict its library search to our prefix.
export PKG_CONFIG="$(command -v pkg-config || command -v pkgconf)"
test -n "$PKG_CONFIG"
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
export PKG_CONFIG_PATH=

cd "$build_dir/libpng-1.6.50"
./configure --prefix="$prefix" --disable-shared --enable-static \
    --disable-dependency-tracking
make -j"$jobs"
make install

zlib_version=$(sed -n 's/^#define ZLIB_VERSION "\([^"]*\)"/\1/p' "$SDKROOT/usr/include/zlib.h")
cat > "$prefix/lib/pkgconfig/zlib.pc" <<EOF
Name: zlib
Description: macOS system zlib
Version: $zlib_version
Libs: -lz
Cflags:
EOF

cd "$build_dir/ImageMagick6-6.9.13-59"
export CPPFLAGS="-I$prefix/include"
export LDFLAGS="-arch x86_64 -L$prefix/lib"
export PNG_CFLAGS="-I$prefix/include/libpng16"
export PNG_LIBS="$prefix/lib/libpng16.a -lz"
./configure --prefix=/usr/local --disable-shared --enable-static \
    --enable-zero-configuration \
    --disable-dependency-tracking --disable-openmp --disable-opencl \
    --disable-hdri --with-quantum-depth=16 --without-modules \
    --without-magick-plus-plus --without-perl --without-x \
    --without-bzlib --without-zstd --without-autotrace --without-dps \
    --without-fftw --without-flif --without-fpx --without-djvu \
    --without-fontconfig --without-freetype --without-raqm --without-gdi32 \
    --without-gslib --without-gvc --without-heic --without-jbig \
    --without-jpeg --without-lcms --without-openjp2 --without-lqr \
    --without-lzma --without-openexr --without-pango --without-raw \
    --without-rsvg --without-tiff --without-webp --without-wmf --without-xml
make -j"$jobs" utilities/mogrify

output="$repo_dir/darwin-x86/bin/mogrify"
install -m 755 utilities/mogrify "$output"
strip -x "$output"
otool -L "$output"
otool -L "$output" | tail -n +2 | awk '{print $1}' | while read -r dependency; do
    case "$dependency" in
        /usr/lib/*|/System/Library/*) ;;
        *) echo "Unexpected non-system dependency: $dependency" >&2; exit 1 ;;
    esac
done
"$output" -version
"$output" -list format | grep -E '^ *PNG\*? +rw'
mkdir -p "$repo_dir/darwin-x86/licenses/mogrify"
cp LICENSE "$repo_dir/darwin-x86/licenses/mogrify/ImageMagick-LICENSE"
cp "$build_dir/libpng-1.6.50/LICENSE" "$repo_dir/darwin-x86/licenses/mogrify/libpng-LICENSE"
