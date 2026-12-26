#!/bin/sh
# Regenerates xcode/QMXCat.xcodeproj from CMakeLists.txt.
# Xcode re-runs CMake by itself when CMakeLists.txt changes, so this is only
# needed after a fresh clone or when the xcode/ folder is deleted.
set -e
cd "$(dirname "$0")"
rm -rf xcode  # generated; may hold paths from another Mac or folder
cmake -S . -B xcode -G Xcode
echo "Open with:  open xcode/QMXCat.xcodeproj"
