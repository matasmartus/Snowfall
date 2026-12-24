#!/bin/zsh
# Builds Snowfall.exe on a Mac with the Zig compiler. Run ../build.sh first (it supplies the artwork).
#   ZIG=/path/to/zig Windows/build.sh
set -e
cd "${0:A:h}/.."
ZIG=${ZIG:-zig}; O=build/win; mkdir -p $O
build/Snowfall.app/Contents/MacOS/Snowfall --export-art $O/art.raw
python3 Windows/pack.py $O/art.raw build/icon.iconset $O
cp Windows/app.rc $O/app.rc
(cd $O && $ZIG rc app.rc app.res)
$ZIG c++ -target x86_64-windows-gnu -std=c++20 -O2 -s -static -Wall -Wno-missing-braces -Wl,--subsystem,windows Windows/main.cpp $O/app.res -o Snowfall.exe \
  -ld3d11 -ldxgi -ldwmapi -lgdi32 -luser32 -lshell32 -ladvapi32 -lwinmm
rm -f Snowfall.pdb Snowfall.lib
echo "Built Snowfall.exe"
