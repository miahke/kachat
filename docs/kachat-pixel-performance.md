# kachat Android performance verification

Use a physical Pixel 7 Pro with a synthetic account or a separate Android user.
Never uninstall the existing app or clear data to resolve a test-signature
mismatch. Compare builds using the same device, network, refresh rate and power
mode. Avoid private content in traces.

Warm up once and repeat each 30-second scenario three times per build:

1. Scroll the populated chat list, switch between two synthetic chats (500+
   messages), and scroll rapidly while the peer sends messages.
2. Open and close media from a chat with repeated thumbnails, with cold and warm
   caches measured separately.
3. Leave an idle chat open, then compare delivery through the usual transport
   when transitioning from Wi-Fi to mobile data. An unavailable protected route
   must still fail closed.

Measure cold startup and severe stalls on signed release APKs. Use matching
Flutter profile builds to distinguish UI and raster frame work. Record p95 and
late-frame fraction at the device's actual refresh rate (8.33 ms at 120 Hz,
16.67 ms at 60 Hz). Keep raw traces local. Host-side tests do not establish that
a physical-device freeze is fixed.

References: [Flutter profiling](https://docs.flutter.dev/perf/ui-performance),
[Android tracing](https://perfetto.dev/docs/learning-more/android).
