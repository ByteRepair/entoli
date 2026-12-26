# shellcheck shell=bash
# What tool/media/build.sh fetches: one release per library, one archive per
# target, each pinned by SHA-256. The archives are built by three public
# ByteRepair repositories; see AGENTS.md beside this file. Bumping a library
# is editing the URL and the six checksums.
#
# The target name is uppercased with - turned to _: PDFIUM_SHA256_LINUX_X64.

PDFIUM_REVISION=8d9f8aba18d48f3433103eae6851cde525821a26
PDFIUM_URL="https://github.com/ByteRepair/pdfium/releases/download/pdfium-$PDFIUM_REVISION"
PDFIUM_SHA256_ANDROID_ARM64=396d2e52194a9859d306f1b922e2890e0afd16ca047782a1b919020825464242
PDFIUM_SHA256_IOS_DEVICE_ARM64=9a020d19b3f23c6a1402282139954c9bae73cb431b89db623bec90d68f5c9a77
PDFIUM_SHA256_IOS_SIMULATOR_ARM64=d3dead22bcfaa1ab6811f6da804efb20e5c5e484267af4957d2a155f5b01f232
PDFIUM_SHA256_LINUX_X64=af054986dacc0e9299d6ce834029faa676d02fbcb3024a23cc75d63100084b23
PDFIUM_SHA256_MACOS_ARM64=256525c4a1a904723d63e30bfec965de5cc51b3efdcf4b0f441e4cf0a12be48d
PDFIUM_SHA256_WIN_X64=64561d7d5ea864247c8b569374c2f75bab1d5e5eb6ea2f74e3138194d5924e3d

FFMPEG_VERSION=8.1.4
FFMPEG_URL="https://github.com/ByteRepair/ffmpeg/releases/download/ffmpeg-$FFMPEG_VERSION"
FFMPEG_SIG_URL="https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz.asc"
FFMPEG_SHA256_ANDROID_ARM64=9c450ad6a02b5ac0bfb57237393f0860af177dc8f43f61160e0d370b876e0ae9
FFMPEG_SHA256_IOS_DEVICE_ARM64=c2ff69b4aa671012980d109a651060b45401a1689076246c8b852be7fcc882ab
FFMPEG_SHA256_IOS_SIMULATOR_ARM64=fe3aed541242e0645029cb2e92ea12354dd462524548777cf7766e7e8363566f
FFMPEG_SHA256_LINUX_X64=c593310e6f55c26563710bc0f1fb12c3ba19d3d9b4d0497426d44fb20dbd99c5
FFMPEG_SHA256_MACOS_ARM64=77c66ac7f8575a64f82ab076cbb4044eb5e37cffbfef398c3e819cd8f2ffe693
FFMPEG_SHA256_WIN_X64=0a1829967abdde7ab5216bd331bc44d1b072ee9c0d79db928830e888877a866b

IMAGEMAGICK_VERSION=7.1.2-38
IMAGEMAGICK_URL="https://github.com/ByteRepair/imagemagick/releases/download/imagemagick-$IMAGEMAGICK_VERSION"
IMAGEMAGICK_SHA256_ANDROID_ARM64=c77de16f13525ba44d6d7f4076ae528435fb8c275fd1bc88e974dfb555027a28
IMAGEMAGICK_SHA256_IOS_DEVICE_ARM64=41e6049b6692a8bfcb41f4afd96c1c00ba6b39a4116d4d915cc430a01140f30b
IMAGEMAGICK_SHA256_IOS_SIMULATOR_ARM64=7892606e58fdfac1f651e722d26f0583107ddf496057bbc14bb20d3effe9a2b0
IMAGEMAGICK_SHA256_LINUX_X64=53d8abe136386b88094d7062afdfc8f6f2eda98e674f9ae474e1817b793a2b80
IMAGEMAGICK_SHA256_MACOS_ARM64=5331e4610a698dc37f1e64a81bc6c69beec03b296e923807d403f12b2e370cdd
IMAGEMAGICK_SHA256_WIN_X64=397123c196f3ec9bf27e58958e58d50fbef0bf611468802ed1ea91f473d1bd1a

# The shim parses requests with yyjson (MIT), fetched at build time.
YYJSON_VERSION=0.13.0
YYJSON_URL="https://github.com/ibireme/yyjson/archive/refs/tags/$YYJSON_VERSION.tar.gz"
YYJSON_SHA256=34e0f62a2bc11ab20d601e8ca1cc2b2079503aa45119a19133d89d19b94a0fae

# The OS the scripts run on, as build.sh names it: linux, mac or win.
host_os() {
  case $(uname -s) in
    Linux)        echo linux ;;
    Darwin)       echo mac ;;
    MINGW*|MSYS*) echo win ;;
  esac
}

# The target this host builds for; empty where it has none.
host_target() {
  case $(host_os) in
    linux) echo linux-x64 ;;
    mac)   echo macos-arm64 ;;
    win)   echo win-x64 ;;
  esac
}
