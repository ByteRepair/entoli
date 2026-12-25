FFmpeg 8.1.4 is shipped under the GNU Lesser General Public License, version
2.1 or later, built with --disable-gpl --disable-nonfree --disable-version3:
as separate shared libraries (EntoliMedia.framework on iOS links the static
archives, still a shared library the app embed and can replace).

Corresponding source for FFmpeg 8.1.4:
https://ffmpeg.org/releases/ffmpeg-8.1.4.tar.xz
(upstream signature: https://ffmpeg.org/releases/ffmpeg-8.1.4.tar.xz.asc)

The build configuration of each shipped binary is in the manifest.json beside
it in the ffmpeg-macos-arm64 release archive:
https://github.com/ByteRepair/ffmpeg/releases/tag/ffmpeg-8.1.4
