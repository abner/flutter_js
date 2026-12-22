# QuickJS check

`check.sh` builds the Android QuickJS runtime of `android/` for x86_64 and checks it on an x86_64 Android emulator, optionally against the old engine.

## Run

Start an x86_64 emulator (or set `ANDROID_SERIAL` when several devices are attached), then:

```bash
ANDROID_HOME=<Android SDK> tool/quickjs_check/check.sh [--old <libfastdev_quickjs_runtime.so>] [--sdk <sdk.js>] [module.js ...]
```

- The SDK needs the NDK and CMake versions that `android/build.gradle` pins; `ANDROID_NDK_HOME` overrides the NDK. The script also needs `python3` (or `python`).
- `--old <libfastdev_quickjs_runtime.so>`: run every check on another x86_64 build of the runtime too. The harness calls the bridge that `lib/quickjs/ffi.dart` binds, so any build of it works. For QuickJS 2021-03-27, take `jni/x86_64/libfastdev_quickjs_runtime.so` from the `com.github.fast-development.android-js-runtimes:fastdev-jsruntimes-quickjs:0.3.6` AAR on JitPack.
- `module.js ...`: module bundles to compile. With `--sdk`, each module also runs after the SDK bundle, with stubs for `console` and the timers.

## Output

- `== library`: the QuickJS version string, the alignment of the LOAD segments (`0x4000` is 16 KB) and the symbols that `lib/quickjs/ffi.dart` looks up but the library does not export. `jsSetMemoryLimit` is missing from the 0.3.6 build too; flutter_js looks it up lazily and never calls it.
- `== <engine> engine`, one line per check:
  - `corpus`: the scripts of `gen_corpus.py`, each a generator with a `yield` nested in an expression, inside and outside try/catch/finally, and how many fail to compile. QuickJS 2021-03-27 fails on 1086 of 3960; a fixed engine fails on none.
  - `script js/nested_await.js`: TypeScript's ES2016 `__awaiter` with nested awaits in try/finally; a fixed engine prints `result = 3,3,true,5,6,p,fin`. QuickJS 2021-03-27 prints `InternalError: unconsistent stack size`.
  - `compile js/<module>`: `ok`, or the compile error.
  - `script js/load-<module>`: `result = loaded` when the SDK bundle and the module run without an exception.
