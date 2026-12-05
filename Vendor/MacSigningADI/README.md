# MacSigningADI

This macOS companion runs Apple's x86_64 macOS CoreADI library under Unicorn. It produces device
authentication data through pipes. The host application owns the provisioning HTTP requests, the
identity, and the state directory.

## Build

Run `./build.sh /path/to/mac-signing-adi` on macOS with the command-line developer tools.
The script builds only Unicorn's x86 guest backend. It verifies the Unicorn 2.1.4 source archive
before compiling. It uses an installed CMake or installs the pinned CMake wheel into its build
directory. Set `MACADI_BUILD_DIR` to retain the build cache, `MACADI_ARCH` to target a different
macOS host architecture, or `MACADI_UNICORN_ARCHIVE` to use a previously downloaded official
source archive.

The Apple library comes from the official iTunes 12.8.3 disk image. The host application provides
the extracted x86_64 slice at runtime. The companion verifies the expected length and SHA-256 hash
before loading it. The extraction method and pinned Apple payload are documented in the
[upstream extractor](https://github.com/lazzurs/OpenTagViewer/blob/6100a00d8529b67cbf6d899fc28ed2e9d5c05837/scripts/locate_mac_coreadi.py).

## Protocol

Use UTF-8 JSON objects, one per line, over standard input and output. The companion processes each
request in order. Keep the process running from `start` through `finish`. Closing standard input
ends the companion.

| Request | Fields in a successful reply |
| --- | --- |
| `{"op":"initialize","libraryPath":"/absolute/CoreADI.x86_64","storePath":"/absolute/private/store","hostUUID":"00112233445566778899aabbccddeeff"}` | `ok` |
| `{"op":"status"}` | `ok`, `provisioned` |
| `{"op":"start","spim":"<Base64>"}` | `ok`, `cpim` (Base64) |
| `{"op":"finish","ptm":"<Base64>","tk":"<Base64>","routing":123}` | `ok` |
| `{"op":"otp"}` | `ok`, `mid` (Base64), `otp` (Base64), `routing` |
| `{"op":"synchronize","sim":"<Base64>"}` | `ok`, `mid` (Base64), `srm` (Base64) |

A failed reply contains `ok: false`, a `code`, and a `message`. The codes are `invalid_request`,
`invalid_state`, `not_provisioned`, `emulator_error`, and `io_error`. Each request has a maximum
length of 128 KiB. Keep the same host UUID when reopening an existing store. The store must belong
to the current user and have no group or other permissions. The helper locks it while running and
writes `state.plist` atomically after operations that update the state.

## Source and licensing

The emulator adapter derives from OpenTagViewer commit
[`6100a00`](https://github.com/lazzurs/OpenTagViewer/commit/6100a00d8529b67cbf6d899fc28ed2e9d5c05837)
and os-findmy-e. See `THIRD_PARTY.md` and the accompanying `LICENSE-*` files. Distributions that include the linked helper
need the corresponding Unicorn source and license materials. The Unicorn source archive pinned
in `CMakeLists.txt` is the same version used by the build.
