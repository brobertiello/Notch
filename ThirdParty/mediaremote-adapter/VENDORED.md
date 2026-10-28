# Vendored: mediaremote-adapter

- **Upstream:** https://github.com/ungive/mediaremote-adapter
- **Commit:** `0e82bf1c44ec39554fbfc402ec88a48c6ae2a0fd` (2026-10-17, "Sort projects alphabetically")
- **License:** BSD 3-Clause, see `LICENSE` (Copyright (c) 2025, Jonas van den Berg and contributors)
- **Vendored on:** 2026-10-27
- **Local modifications:** none. Every file here except this one is byte-identical to upstream.

## What's included

| Path | Purpose |
| --- | --- |
| `LICENSE`, `README.md` | Upstream license and docs |
| `CMakeLists.txt` | Reference only (not used by the build); shows upstream's sources, flags and linked frameworks |
| `bin/mediaremote-adapter.pl` | Perl entry point the app runs with `/usr/bin/perl` |
| `include/MediaRemoteAdapter.h` | Public header of the framework |
| `src/adapter`, `src/private`, `src/utility` | Framework sources |
| `src/test` | Test client sources (`NowPlayingTest.h` is also imported by `src/adapter/test.m`) |

Left out: `.git`, `.vscode`, `scripts/`, `Makefile`, `.clang-format`, `.cmake-format`, `.perltidyrc`, `.gitignore`, `.gitmodules`.

## How it's built here

No CMake at build time. `project.yml` defines two XcodeGen targets that mirror `CMakeLists.txt`:

- **`MediaRemoteAdapter`**: dynamic macOS framework built from `src/adapter`, `src/private`, `src/utility`, plus
  `include/MediaRemoteAdapter.h` as a public header. ARC on; `GCC_SYMBOLS_PRIVATE_EXTERN = NO` and
  `-fvisibility=default`, because the Perl script `dlsym()`s the exported `adapter_*` functions. Links
  Foundation, AppKit and UniformTypeIdentifiers. Header search paths: `include/` and `src/`.
  Warnings are suppressed for this target only.
- **`MediaRemoteAdapterTestClient`**: command-line tool from `src/test`, ARC on, links Foundation and MediaPlayer.

The `Notch` app target depends on both but does **not** link them. Xcode copies them (code-sign on copy)
and the `.pl` into the app bundle:

```
Notch.app/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework
Notch.app/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapterTestClient
Notch.app/Contents/Resources/MediaRemoteAdapter/mediaremote-adapter.pl
```

The app runs:
`/usr/bin/perl <pl> <framework> [<test client>] stream|get|send|test …`

Debug builds the active architecture only. Release builds universal (arm64 + x86_64).

Differences from the CMake build: the bundle identifier is `com.brobertiello.notch.MediaRemoteAdapter`
(upstream uses `com.vandenbe.MediaRemoteAdapter`), and Xcode signs the framework when it copies it,
which replaces upstream's post-build `codesign --deep --sign -`.

## How to update

1. Clone upstream and check out the new commit. Review the diff since the commit above. The
   framework is loaded into `/usr/bin/perl`, so read it as you would any code that runs on this machine.
2. Re-copy the same files listed above, overwriting these. Don't edit upstream files.
3. Compare the new `CMakeLists.txt` with the old one. If it adds or removes sources, compile flags or
   linked frameworks, mirror those changes in the two targets in `project.yml`.
4. Update the commit, date and "Vendored on" lines in this file.
5. Run `scripts/dev.sh test`. Then, with the built app's `Contents/Resources/MediaRemoteAdapter/` paths, run
   `/usr/bin/perl <pl> <framework> <testclient> test` (it should exit 0) and `… get --no-artwork`.
