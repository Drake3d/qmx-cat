cmake_minimum_required(VERSION 3.20)
# Must be set before project() to take effect.
set(CMAKE_OSX_DEPLOYMENT_TARGET "13.0" CACHE STRING "")
project(QMXCat VERSION 0.1.0 LANGUAGES C CXX OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 17)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()
set(CMAKE_XCODE_GENERATE_SCHEME ON)

# ---- Portable core: CAT protocol, radio controller, simulator, DSP, audio ----
add_library(qmxcore STATIC
  src/core/CatProtocol.cpp
  src/core/SerialPort.cpp
  src/core/RadioController.cpp
  src/core/QmxSimulator.cpp
  src/core/Bands.cpp
  src/dsp/Spectrum.cpp
  src/audio/AudioCapture.cpp
)
target_include_directories(qmxcore PUBLIC src)
target_compile_options(qmxcore PRIVATE -Wall -Wextra)
target_link_libraries(qmxcore PUBLIC
  "-framework Accelerate" "-framework CoreAudio"
  "-framework AudioToolbox" "-framework CoreFoundation")

# ---- macOS app ----
add_executable(QMXCat MACOSX_BUNDLE
  src/ui/main.mm
  src/ui/AppDelegate.mm
  src/ui/MainWindowController.mm
  src/ui/FrequencyView.mm
  src/ui/WaterfallView.mm
  src/ui/MeterView.mm
)
set_target_properties(QMXCat PROPERTIES
  OUTPUT_NAME "QMX CAT"
  MACOSX_BUNDLE_INFO_PLIST ${CMAKE_SOURCE_DIR}/resources/Info.plist.in
  MACOSX_BUNDLE_GUI_IDENTIFIER "local.qmxcat.app"
  MACOSX_BUNDLE_BUNDLE_NAME "QMX CAT"
  MACOSX_BUNDLE_SHORT_VERSION_STRING ${PROJECT_VERSION}
)
target_compile_options(QMXCat PRIVATE -fobjc-arc -Wall)
target_link_libraries(QMXCat PRIVATE qmxcore "-framework Cocoa")
# Ad-hoc sign so macOS remembers the microphone (USB audio) permission.
if(CMAKE_GENERATOR STREQUAL "Xcode")
  set_target_properties(QMXCat PROPERTIES
    XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY "-"
    XCODE_ATTRIBUTE_CODE_SIGN_STYLE "Manual"
    XCODE_ATTRIBUTE_CLANG_ENABLE_OBJC_ARC YES
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "local.qmxcat.app"
    XCODE_ATTRIBUTE_ENABLE_HARDENED_RUNTIME NO)
else()
  add_custom_command(TARGET QMXCat POST_BUILD
    COMMAND codesign --force --deep -s - "$<TARGET_BUNDLE_DIR:QMXCat>"
    COMMENT "Ad-hoc signing QMX CAT.app")
endif()

# ---- Tests ----
enable_testing()
add_executable(qmx_tests tests/test_main.cpp)
target_link_libraries(qmx_tests PRIVATE qmxcore)
add_test(NAME qmx_tests COMMAND qmx_tests)
