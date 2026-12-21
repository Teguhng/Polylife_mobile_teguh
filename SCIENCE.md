# Local science scripts on Android

The Flutter chat client opts in with `science_runtime=client-js-1`. The API
keeps the browser-only `science_client` field prohibited on mobile. It accepts
the version only in local-only mode (registered kernel off, browser client,
dynamic programs and automatic execution on). Keep the registered kernel
disabled for local-only deployments. If automatic execution is disabled,
mobile does not offer a manual approval flow. Older clients and non-Android
builds do not advertise a runtime.

The AI queue worker plans the program. The phone polls the existing run,
claims the offered ticket using its mobile session, and submits a bounded
result or failure to the same broker as the browser. Authentication, ownership,
lease, attempt and replay checks remain on the server. Scripts run on the
phone. The backend receives the reported values and checks for the final
answer. These are not independent evidence of mathematical correctness.
Chat, planning and resuming still need a network connection.

## Maintenance

- The protocol is defined by ClientComputationContract in Laravel and
  resources/js/ai/science/client/contract.js. Keep the version, limits, result
  names and checks compatible. Introduce a new version for breaking changes.
- Implement ScienceExecutor to support another platform. Keep networking and
  credentials in Dart. The Android channel sends only a program and its input
  to a private isolated service. It creates a new QuickJS runtime per task,
  with no host APIs, module loader, filesystem or network bindings.
- Limits are 16 MiB JS heap, 512 KiB JS stack, a 5 second interrupt deadline,
  a 12 second isolated-process watchdog and a 15 second channel timeout.
  Android may terminate a background chat. The server expires unclaimed work.
- Native build uses the Android NDK and CMake 3.22.1. Upstream source under
  android/app/src/main/jni/quickjs is the engine-only subset of
  https://bellard.org/quickjs/quickjs-2026-06-04.tar.xz
  (SHA-256 b376e839b322978313d929fd20663b11ba58b75df5a46c126dd19ea2fa70ad2a).
  Preserve LICENSE, update CMakeLists.txt and check upstream security fixes
  when upgrading. Never link quickjs-libc or expose device APIs to scripts.
- Run flutter test --no-pub test/features/ai and the Laravel AiChatApiTest,
  AiClientComputationTest and AiScienceExecutionTest suites. On a physical
  device verify the receipt reports quickjs-native and client_reported_only.
  For USB development forward port 8000 with adb reverse and build debug with
  --dart-define=POLYLIFE_API_BASE_URL=http://127.0.0.1:8000/api/v1.
  Restart long-lived AI workers when deploying backend changes.
