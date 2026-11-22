# A001 version inventory

Verified on Windows 11 (25H2), November 2026:

| Component | Version / configuration |
| --- | --- |
| Flutter | 3.50.0 stable, framework ab2912035e |
| Dart | 3.14.0 |
| Android SDK | `<android-sdk>`; platform android-37.0, build-tools 36.0.0 |
| Android Studio bundled Java | OpenJDK 25.0.4 |
| Android Gradle Plugin | 9.3.1 (generated project) |
| Kotlin Android plugin | 2.4.20 (generated project) |
| Gradle wrapper | 9.5.0 (generated project) |
| Android compile/target/min SDK | Flutter-managed defaults in `android/app/build.gradle.kts` |
| Java/Kotlin bytecode target | 17 |

Flutter/Dart binaries are located at `<flutter-sdk>/bin` but are not on this shell's PATH; use their full paths or add them to your own terminal session PATH. Flutter doctor confirms Android toolchain and licenses are healthy. Chrome and Windows C++ toolchain doctor warnings are not relevant to this Android-only project. No physical Android device was connected for A001.
