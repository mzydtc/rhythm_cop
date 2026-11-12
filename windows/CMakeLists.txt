# Project-level configuration.
cmake_minimum_required(VERSION 3.20)
project(rhythm_cop LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "rhythm_cop")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Build the Rust audio engine with the same architecture and configuration as
# the Flutter application. Keeping the target directory inside this build tree
# prevents an old DLL in native/audio_core/target from entering the bundle.
find_program(CARGO_EXECUTABLE NAMES cargo)
if(NOT CARGO_EXECUTABLE)
  message(FATAL_ERROR "Cargo was not found. Install Rust (MSVC toolchain) and add cargo to PATH.")
endif()

if(CMAKE_GENERATOR_PLATFORM STREQUAL "ARM64")
  set(AUDIO_CORE_RUST_TARGET "aarch64-pc-windows-msvc")
elseif(CMAKE_GENERATOR_PLATFORM STREQUAL "x64")
  set(AUDIO_CORE_RUST_TARGET "x86_64-pc-windows-msvc")
else()
  message(FATAL_ERROR "The Windows audio engine requires an x64 or ARM64 build.")
endif()

set(AUDIO_CORE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../native/audio_core")
# MSBuild FileTracker cannot create deeply nested rtaudio-sys logs in long
# worktree paths. Keep a separate Cargo cache for each CMake build directory.
if(DEFINED ENV{TEMP} AND NOT "$ENV{TEMP}" STREQUAL "")
  file(TO_CMAKE_PATH "$ENV{TEMP}" AUDIO_CORE_TEMP)
  string(SHA256 AUDIO_CORE_BUILD_ID "${CMAKE_CURRENT_BINARY_DIR}")
  string(SUBSTRING "${AUDIO_CORE_BUILD_ID}" 0 12 AUDIO_CORE_BUILD_ID)
  set(AUDIO_CORE_TARGET_DIR "${AUDIO_CORE_TEMP}/rc-${AUDIO_CORE_BUILD_ID}")
else()
  set(AUDIO_CORE_TARGET_DIR "${CMAKE_CURRENT_BINARY_DIR}/r")
endif()
set(AUDIO_CORE_BUNDLE_DIR "${CMAKE_CURRENT_BINARY_DIR}/runner/$<CONFIG>")
set(AUDIO_CORE_PROFILE "$<IF:$<CONFIG:Debug>,debug,release>")
set(AUDIO_CORE_DLL
  "${AUDIO_CORE_TARGET_DIR}/${AUDIO_CORE_RUST_TARGET}/${AUDIO_CORE_PROFILE}/audio_core.dll")

# Cargo tracks its own sources and dependencies. Invoke it on every build so
# changes to Rust source are picked up even when no C++ files have changed.
# rtaudio-sys uses CMake internally; use this exact executable instead of
# requiring Visual Studio's bundled CMake to also be on the user's PATH.
add_custom_target(audio_core_build ALL
  COMMAND "${CMAKE_COMMAND}" -E env "CMAKE=${CMAKE_COMMAND}"
    "${CARGO_EXECUTABLE}" build
    --manifest-path "${AUDIO_CORE_DIR}/Cargo.toml"
    --target-dir "${AUDIO_CORE_TARGET_DIR}"
    --target "${AUDIO_CORE_RUST_TARGET}"
    --locked
    "$<$<NOT:$<CONFIG:Debug>>:--release>"
  COMMAND "${CMAKE_COMMAND}" -E make_directory "${AUDIO_CORE_BUNDLE_DIR}"
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different
    "${AUDIO_CORE_DLL}" "${AUDIO_CORE_BUNDLE_DIR}/audio_core.dll"
  BYPRODUCTS "${AUDIO_CORE_DLL}"
  COMMENT "Building the Rust audio engine"
  COMMAND_EXPAND_LISTS
  VERBATIM
)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")
set_target_properties(${BINARY_NAME} PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/runner")
add_dependencies(${BINARY_NAME} audio_core_build)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
# Flutter launches and packages the local bundle. Always reset this prefix,
# including after a failed configure cached CMake's Program Files default.
set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "Flutter bundle directory" FORCE)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

install(FILES "${AUDIO_CORE_DLL}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

# GP import and sheet preview use the locked Node.js packages installed by npm ci.
set(SCORE_IMPORT_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../tools/score_import")
set(ALPHATAB_DIR "${SCORE_IMPORT_DIR}/node_modules/@coderline/alphatab")
set(SCORE_IMPORT_BUNDLE_DIR "${CMAKE_INSTALL_PREFIX}/score_import")
if(EXISTS "${ALPHATAB_DIR}/dist/alphaTab.core.mjs")
  install(FILES "${SCORE_IMPORT_DIR}/guitar_pro.mjs"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}" COMPONENT Runtime)
  install(FILES "${ALPHATAB_DIR}/package.json" "${ALPHATAB_DIR}/LICENSE"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}/node_modules/@coderline/alphatab"
    COMPONENT Runtime)
  install(FILES "${ALPHATAB_DIR}/dist/alphaTab.mjs" "${ALPHATAB_DIR}/dist/alphaTab.core.mjs"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}/node_modules/@coderline/alphatab/dist"
    COMPONENT Runtime)
endif()

set(ALPHASKIA_DIR "${SCORE_IMPORT_DIR}/node_modules/@coderline/alphaskia")
set(ALPHASKIA_WINDOWS_DIR "${SCORE_IMPORT_DIR}/node_modules/@coderline/alphaskia-windows")
if(EXISTS "${ALPHATAB_DIR}/dist/font/Bravura.otf"
    AND EXISTS "${ALPHASKIA_DIR}/dist/alphaskia.mjs"
    AND EXISTS "${ALPHASKIA_WINDOWS_DIR}/lib")
  install(FILES "${SCORE_IMPORT_DIR}/render_score.mjs" "${SCORE_IMPORT_DIR}/alphaSkia-LICENSE.txt"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}" COMPONENT Runtime)
  install(FILES "${ALPHATAB_DIR}/dist/font/Bravura.otf" "${ALPHATAB_DIR}/dist/font/Bravura-OFL.txt"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}/node_modules/@coderline/alphatab/dist/font"
    COMPONENT Runtime)
  install(FILES "${ALPHASKIA_DIR}/package.json"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}/node_modules/@coderline/alphaskia"
    COMPONENT Runtime)
  install(FILES "${ALPHASKIA_DIR}/dist/alphaskia.mjs"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}/node_modules/@coderline/alphaskia/dist"
    COMPONENT Runtime)
  install(FILES "${ALPHASKIA_WINDOWS_DIR}/package.json"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}/node_modules/@coderline/alphaskia-windows"
    COMPONENT Runtime)
  install(DIRECTORY "${ALPHASKIA_WINDOWS_DIR}/lib/"
    DESTINATION "${SCORE_IMPORT_BUNDLE_DIR}/node_modules/@coderline/alphaskia-windows/lib"
    COMPONENT Runtime FILES_MATCHING PATTERN "*.node")
endif()

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
