# shellcheck shell=bash
# What tool/media/build.sh fetches: one release per library, one archive per
# target, each pinned by SHA-256. The archives are built by three public
# ByteRepair repositories; see AGENTS.md beside this file. Bumping a library
# is editing the URL and the six checksums.
#
# The target name is uppercased with - turned to _: PDFIUM_SHA256_LINUX_X64.

PDFIUM_REVISION=8d9f8aba18d48f3433103eae6851cde525821a26
PDFIUM_URL="https://github.com/ByteRepair/pdfium/releases/download/pdfium-$PDFIUM_REVISION"
PDFIUM_SHA256_ANDROID_ARM64=e40e972c27c2a96e1d06790998042144dcad8e0a44f86e4b043297869cbb4c1c
PDFIUM_SHA256_IOS_DEVICE_ARM64=836be926b62daae543e96313eb58597063f8c49d9d8ce1ba35a6ef575168ab32
PDFIUM_SHA256_IOS_SIMULATOR_ARM64=df7f80a0f143de307b56efb301b1aa2b5443bd1c164ef2d734b30e08f5babf3e
PDFIUM_SHA256_LINUX_X64=3fcf0ab87b54828d83aeb5cf7637785def1b030f89d8dd60617e12ea1ec56df0
PDFIUM_SHA256_MACOS_ARM64=dfa41b6fa4f60e9e940f95cf1ca3b26e33464e90029c85845c9f3c4e78e8c716
PDFIUM_SHA256_WIN_X64=9afa744b2cd0a045552683927d22103b0a4870b62dc2d630b5074fd7257e69ae

FFMPEG_VERSION=8.1.4
FFMPEG_URL="https://github.com/ByteRepair/ffmpeg/releases/download/ffmpeg-$FFMPEG_VERSION"
FFMPEG_SIG_URL="https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz.asc"
FFMPEG_SHA256_ANDROID_ARM64=5fb5394b68c4218f774f2863b066bb737b5ae9ba800002886cabc9fb303df8e4
FFMPEG_SHA256_IOS_DEVICE_ARM64=77235e827ea071a918cf7199f6dcd06fd861d8d35f5de3f7ff7b2a76b595301b
FFMPEG_SHA256_IOS_SIMULATOR_ARM64=f609cad65a9a0faaabdfc3d5826432c138fadd94bf62ebb4e86462949091c2ba
FFMPEG_SHA256_LINUX_X64=7792f71e065805833cb409b3fcce6c23b00fd4e0fb8fdf4b93f1eee2214a90dc
FFMPEG_SHA256_MACOS_ARM64=3e84ddc4d3df8f679e8985ea6e363893dc90315bdab94227890483a8ff739cf8
FFMPEG_SHA256_WIN_X64=753ccdc47b84f35f3324818912279ad4b4ddf9c3d120ce09d6aff2b9ec9aec40

IMAGEMAGICK_VERSION=7.1.2-38
IMAGEMAGICK_URL="https://github.com/ByteRepair/imagemagick/releases/download/imagemagick-$IMAGEMAGICK_VERSION"
IMAGEMAGICK_SHA256_ANDROID_ARM64=c77de16f13525ba44d6d7f4076ae528435fb8c275fd1bc88e974dfb555027a28
IMAGEMAGICK_SHA256_IOS_DEVICE_ARM64=41e6049b6692a8bfcb41f4afd96c1c00ba6b39a4116d4d915cc430a01140f30b
IMAGEMAGICK_SHA256_IOS_SIMULATOR_ARM64=7892606e58fdfac1f651e722d26f0583107ddf496057bbc14bb20d3effe9a2b0
IMAGEMAGICK_SHA256_LINUX_X64=53d8abe136386b88094d7062afdfc8f6f2eda98e674f9ae474e1817b793a2b80
IMAGEMAGICK_SHA256_MACOS_ARM64=5331e4610a698dc37f1e64a81bc6c69beec03b296e923807d403f12b2e370cdd
IMAGEMAGICK_SHA256_WIN_X64=397123c196f3ec9bf27e58958e58d50fbef0bf611468802ed1ea91f473d1bd1a

# The shim parses requests with jsmn (MIT), fetched at build time.
JSMN_VERSION=1.1.0
JSMN_URL="https://github.com/zserge/jsmn/archive/refs/tags/v$JSMN_VERSION.tar.gz"
JSMN_SHA256=5f0913a10657fe7ec8d5794ccf00a01000e3e1f2f1e1f143c34a0f7b47edcb38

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
