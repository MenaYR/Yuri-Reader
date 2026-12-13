# Prebuilt libraries

`libmtorrentserver.aar` is the torrent server used for streaming.

`nodejs-mobile-arm64.aar` is the phone runtime for the tracker service. It is a
third-party build, so its exact origin is recorded here.

- Repository: https://github.com/digidem/nodejs-mobile (fork of nodejs-mobile)
- Release: `v24.20.0-0`, full flavour, which keeps ICU so `Intl` exists
- File: `nodejs-mobile-android-24.20.0-0.zip`
- Zip sha256: `f5ffbaf4f2679fa9180b0758c637c2f8fc8828300f95129badf213a028fb37bb`
- Entry: `bin/arm64-v8a/libnode.so`, Node 24.20.0, 16 KB page aligned (every
  LOAD segment has align `0x4000`)
- AAR sha256: `baefeb5ef36a0205eb7a97df29c9cbe1c90f074e0c4022497e77da47b0decad3`

The AAR is a plain zip of `AndroidManifest.xml`, an empty `classes.jar` and
`jni/arm64-v8a/libnode.so`; only arm64-v8a is packaged. The library was stripped
with `llvm-strip --strip-unneeded` before packing, which keeps the dynamic
symbols (`node::Start`, `_ZN4node5StartEiPPc`) and the 16 KB alignment. Because
zip entries carry their own timestamps, rebuilding the archive does not
reproduce the same sha256; the checksum above names this committed file.

`libnode.so` links against `libc++_shared.so`, which the Android build supplies
from its own NDK through `-DANDROID_STL=c++_shared`.
