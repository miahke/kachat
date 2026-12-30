# Android build and routing

kachat is a modified Android Nymchat client, not a replacement for the NYM
messaging backend. It supports Android 10 (API 29) and later, on arm64-v8a,
armeabi-v7a and x86_64.

## Toolchain and checks

Use Flutter 3.47.9 / Dart 3.13.7, JDK 17, Android SDK 36 and Android NDK
28.2.13676358. Use the checked-in Gradle wrapper. Configure the Android SDK
locally without committing `local.properties`.

From the repository root:

```sh
tools/arti-build/verify-checksums.sh
cd flutter
flutter pub get
flutter analyze
flutter test
cd android
./gradlew :app:testDebugUnitTest
```

For Android builds that include offline dictation, first run
`tools/build-tinyasr.sh` with the pinned Android NDK and Rust toolchain. This
fetches the Apache-2.0 TinyASR source at its pinned commit, checks the exact two
model archives, and builds the C API for all app ABIs. The release workflow runs
this step and verifies the library and model hashes in each packaged APK. A
source-only Flutter test run does not require the generated binaries. See
[third-party notices](../third_party/tinyasr/README.md).

The checksum script verifies the bundled Arti libraries against
`third_party/tor/SHA256SUMS`. See [Tor component notes](../third_party/tor/README.md)
for source pins and native rebuild instructions. A successful checksum or unit
test does not verify live bridges, proxy availability or physical devices.

## Route boundaries

Select direct, built-in Tor, or an external HTTP/HTTPS or SOCKS5 proxy explicitly.
The selection persists; if the selected protected route stops or fails, routed
app traffic fails closed rather than automatically going direct. Switching to
direct requires an explicit user action. A local authenticated SOCKS/CONNECT
gateway routes supported app traffic; Tor uses bundled Arti native libraries and
lyrebird pluggable transports (obfs4, WebTunnel and Snowflake). obfs4 and
WebTunnel require bridge lines; Snowflake has a public default configuration.
Availability is not guaranteed. External apps opened by the user have their own
network behavior; this is not a system-wide VPN. Direct WebRTC calls and P2P
transfers are unavailable while a protected route is selected.

No qWDTT or VK transport, server, profiles, admission service or deployer is
shipped.

## Release and attribution

Configure release signing with an untracked `flutter/android/key.properties`, or
set `NYM_KEY_PROPERTIES` to the properties file used by Gradle. Keep keystores,
passwords and other credentials outside version control. From `flutter/`, prefer per-ABI release APKs to avoid
shipping every native ABI to each device:

```sh
flutter build apk --release --split-per-abi \
  --target-platform android-arm,android-arm64,android-x64
```

Inspect the resulting APKs, ABI coverage, signature and alignment before
distribution. Signing continuity depends on using the appropriate existing key;
a test key is not production certification.

Distributions must retain [LICENSE](../LICENSE), [NOTICE](../NOTICE), applicable
third-party notices and corresponding source as required by their licenses.
AGPL section 7 attribution requires “Based on Nymchat by 21 Million LLC” and the
link https://github.com/Spl0itable/NYM in NOTICE and the app's About legal
notices; identify modifications as described in NOTICE. Preserve NYM protocol
identifiers where interoperability requires them.
