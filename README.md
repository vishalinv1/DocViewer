# DocViewer

A Flutter/Dart Android PDF viewer starter project.

## Stack
- Flutter 3.50 stable
- Dart 3.14
- `pdfrx: ^3.7.1` (PDFium-based PDF rendering)
- `file_picker: ^13.6.3` (Android system document picker)
- Android minimum SDK: API 21 (Android 5.0)
- Compile SDK: 36

> API 21 is selected to maximize device reach. It does not guarantee exactly 98% coverage; Android version distribution changes over time.

## Create the Android project in Android Studio

Install Flutter 3.50 stable and Android SDK 36, then open the Android Studio terminal (CMD is fine).

1. Create a Flutter project with Android support:

   ```bash
   flutter create --platforms=android --org com.docviewer docviewer
   ```

2. Copy this package's `lib/main.dart` into the generated project's `lib/main.dart`.
3. Replace the generated `pubspec.yaml` with this project's `pubspec.yaml`.
4. In `android/app/build.gradle.kts`, set:

   ```kotlin
   android {
       namespace = "com.docviewer.docviewer"
       compileSdk = 36

       defaultConfig {
           applicationId = "com.docviewer.docviewer"
           minSdk = 21
           targetSdk = flutter.targetSdkVersion
       }
   }
   ```

   Keep the other generated Gradle settings and plugin declarations from Flutter 3.50.

5. In `android/app/src/main/AndroidManifest.xml`, set the application label to `DocViewer`:

   ```xml
   <application
       android:label="DocViewer"
       android:name="${applicationName}"
       android:icon="@mipmap/ic_launcher">
   ```

   Keep the rest of the generated manifest. No broad storage permission is needed; the app uses Android's system document picker.

6. Fetch dependencies and run:

   ```bash
   flutter pub get
   flutter run
   ```

## Build the APK

For a release APK:

```bash
flutter build apk --release
```

The APK will be generated at:

`build/app/outputs/flutter-apk/docviewer-0.1.apk`

For smaller APKs per CPU architecture:

```bash
flutter build apk --release --split-per-abi
```

## Notes
- PDFs are selected through Android's Storage Access Framework via the system picker.
- The app does not request unrestricted storage access.
- The source package is provided; an APK must be built with the Flutter and Android SDK toolchain.
- Test on physical devices, especially Android 5.0/API 21, before distribution.
