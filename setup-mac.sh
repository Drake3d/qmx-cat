#!/bin/sh
# Gets QMX CAT building on a new Mac (or after copying the folder).
#
#   sh setup-mac.sh             clean build, run tests, create the Xcode project
#   sh setup-mac.sh --run       ...then open the app
#   sh setup-mac.sh --no-cmake  build with Apple's compiler only
#
# Installs nothing. Deletes and recreates only build/ and xcode/, which are
# generated and contain paths and settings from the Mac that made them.
set -eu
cd "$(dirname "$0")"

RUN=0
USE_CMAKE=1
for a in "$@"; do
  case "$a" in
    --run) RUN=1 ;;
    --no-cmake) USE_CMAKE=0 ;;
    *) echo "Usage: sh setup-mac.sh [--run] [--no-cmake]"; exit 2 ;;
  esac
done

[ -f CMakeLists.txt ] && [ -d src/core ] || { echo "Run this from the QMX CAT project folder."; exit 1; }

# Homebrew is often missing from PATH on a fresh Mac.
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/Applications/CMake.app/Contents/bin"
export PATH

if ! xcrun --find clang++ >/dev/null 2>&1; then
  echo "Apple's compiler is not ready. Install Xcode and open it once, or run:"
  echo "  xcode-select --install"
  exit 1
fi

echo "Mac:      $(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion)"
echo "Compiler: $(xcrun clang++ --version | head -1)"

if [ "$USE_CMAKE" = 1 ] && ! command -v cmake >/dev/null 2>&1; then
  echo "CMake not found: using Apple's compiler directly."
  echo "(For the Xcode project, install it later with: brew install cmake ninja)"
  USE_CMAKE=0
fi

rm -rf build xcode
APP="build/QMX CAT.app"

if [ "$USE_CMAKE" = 1 ]; then
  if command -v ninja >/dev/null 2>&1; then
    cmake -S . -B build -G Ninja
  else
    cmake -S . -B build -G "Unix Makefiles"
  fi
  cmake --build build
else
  # Mirrors CMakeLists.txt: every .cpp is the core, every .mm is the app.
  VERSION=$(sed -n 's/^project(QMXCat VERSION \([0-9.]*\).*/\1/p' CMakeLists.txt)
  FLAGS="-std=c++17 -O2 -mmacosx-version-min=13.0 -Isrc"
  LIBS="-framework Accelerate -framework CoreAudio -framework AudioToolbox -framework CoreFoundation"
  mkdir -p "$APP/Contents/MacOS"
  echo "Compiling tests..."
  xcrun clang++ $FLAGS src/core/*.cpp src/dsp/*.cpp src/audio/*.cpp tests/*.cpp $LIBS -o build/qmx_tests
  echo "Compiling app..."
  xcrun clang++ $FLAGS -fobjc-arc src/core/*.cpp src/dsp/*.cpp src/audio/*.cpp src/ui/*.mm \
    $LIBS -framework Cocoa -o "$APP/Contents/MacOS/QMX CAT"
  sed -e 's/${MACOSX_BUNDLE_EXECUTABLE_NAME}/QMX CAT/' \
      -e 's/${MACOSX_BUNDLE_BUNDLE_NAME}/QMX CAT/' \
      -e 's/${MACOSX_BUNDLE_GUI_IDENTIFIER}/local.qmxcat.app/' \
      -e "s/\${MACOSX_BUNDLE_SHORT_VERSION_STRING}/$VERSION/" \
      resources/Info.plist.in > "$APP/Contents/Info.plist"
  codesign --force -s - "$APP"
fi

echo
./build/qmx_tests

# The Xcode project needs CMake and the full Xcode app, not just the tools.
if [ "$USE_CMAKE" = 1 ] && xcodebuild -version >/dev/null 2>&1; then
  if sh make-xcode-project.sh >xcode-setup.log 2>&1; then
    rm -f xcode-setup.log
    echo "Xcode project ready: xcode/QMXCat.xcodeproj"
  else
    echo "The app is fine, but the Xcode project failed. See xcode-setup.log"
  fi
else
  echo "Skipped the Xcode project (needs CMake and the full Xcode app)."
fi

QMX_PORT=$(find /dev -maxdepth 1 -name 'cu.usbmodem*' 2>/dev/null | head -1)
if [ -n "$QMX_PORT" ]; then
  echo "USB serial port found (possibly the QMX): $QMX_PORT"
else
  echo "No USB serial port found. That's fine: use the built-in simulator."
fi
echo
echo "Ready. Open the app with:  open \"$APP\""
if [ "$RUN" = 1 ]; then open "$APP"; fi
