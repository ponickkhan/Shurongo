#!/bin/bash
# Build only Git's main executable and HTTPS transport. No brew libraries or user tools.
set -euo pipefail
app="$1"; shift
version=2.56.0
sha=26c56c296b38c0695b26fa95f475f1d01704d2d38e73465ca30b0b2f5dc789d3
cache="$PWD/build/git-runtime"
mkdir -p "$cache" "$app/Helpers" "$app/Resources"
src="$cache/git.tar.xz"
if ! echo "$sha  $src" | shasum -a 256 -c - >/dev/null 2>&1; then
    curl --fail --location --proto '=https' --retry 3 "https://mirrors.edge.kernel.org/pub/software/scm/git/git-$version.tar.xz" -o "$src.part"
    echo "$sha  $src.part" | shasum -a 256 -c -
    mv "$src.part" "$src"
fi
gitbins=()
remotes=()
for arch in "$@"; do
    dir="$cache/$version-$arch"
    if [[ ! -f "$dir/.ready" || "$0" -nt "$dir/.ready" ]]; then
        mkdir -p "$dir"
        tar -xf "$src" -C "$dir" --strip-components 1
        (
            cd "$dir"
            export PATH=/usr/bin:/bin:/usr/sbin:/sbin MACOSX_DEPLOYMENT_TARGET=14.0
            make -j4 CC=clang CFLAGS="-O2 -arch $arch -ffile-prefix-map=$dir=." LDFLAGS="-arch $arch" \
                prefix=/usr/local bindir=Helpers gitexecdir=Helpers RUNTIME_PREFIX=YesPlease \
                NO_RUST=YesPlease NO_GETTEXT=YesPlease NO_PERL=YesPlease NO_PYTHON=YesPlease NO_TCLTK=YesPlease \
                NO_OPENSSL=YesPlease NO_EXPAT=YesPlease NO_INSTALL_HARDLINKS=YesPlease \
                NO_FINK=YesPlease NO_DARWIN_PORTS=YesPlease git git-remote-http
            strip -x git git-remote-http
            touch .ready
        )
    fi
    gitbins+=("$dir/git"); remotes+=("$dir/git-remote-http")
done
install_git(){
    local name="$1";shift
    local output="$app/Helpers/$name"
    if [[ $# == 1 ]]; then cp "$1" "$output"; else lipo -create "$@" -output "$output"; fi
    if otool -L "$output" | grep -E '^\s+/' | grep -vE '(/usr/lib/|/System/Library/)' ; then
        echo "Git must use only macOS libraries." >&2;exit 1
    fi
    if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
        codesign --force --options runtime --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$output"
    else
        codesign --force --options runtime --sign - "$output"
    fi
    codesign --verify --strict "$output"
}
install_git git "${gitbins[@]}"
install_git git-remote-https "${remotes[@]}"
cp "$dir/COPYING" "$app/Resources/Git-COPYING"
cp "$src" "$app/Resources/Git-source.tar.xz"
cp "$0" "$app/Resources/Git-build.sh"
"$app/Helpers/git" --version
