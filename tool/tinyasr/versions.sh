# shellcheck shell=bash
# The ByteRepair/tinyasr release bundled, and each target's library as it was
# checked to be. Bumping is the whole of an update: dispatch the fork's
# Release workflow, then set the tag and copy each asset's sha256 from
# `gh release view <tag> -R ByteRepair/tinyasr --json assets`. The tag's API
# must be TinyAsrLibrary.apiVersion's.
TINYASR_TAG=api10-117d4b5

tinyasr_sha256() {
  case $1 in
    android-arm64) echo 1afb12b0f9b4ea8d14b2f68511b41ed9e20cc46ae114c913f91d1b534d9d8f05 ;;
    android-arm) echo 6aa354b3f77960899ef5eed2caa33c0710583204d00bfe158c5d7adbb4f1b372 ;;
    android-x64) echo dca1c596ee11d762abe3121347db04b71b686d0092bbe57a3710cd56685d612f ;;
    linux-x64) echo c84d555c7ef50c24fa0f161149d1b8b900cecf41a1e6c4c6549d5499cd0db7b7 ;;
    macos-arm64) echo f974ee70ea5f7b5c1d83d8d917cef51db71e39d834c94759285822ce5c7c5e57 ;;
    win-x64) echo 9f6075205da2d2c4fa78d8c1323c5628ba356ec39ba43431c876532b0670eea2 ;;
    ios) echo 0b425d90ebd9450ce1be983c046a8130cad553b083ef905c25f1c2d1a40bff9c ;;
    *) echo "unknown target: $1" >&2; return 2 ;;
  esac
}
