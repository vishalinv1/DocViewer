# DocViewer

A Flutter Android app for reading PDF, CSV, Word, Excel and PowerPoint files.

## Features

| File type | What you see |
|---|---|
| PDF | Full pages with zoom, scrolling, search, go to page and print |
| CSV | Table with search |
| XLS, XLSX, XLSM | Text preview as tables, one sheet at a time (up to 5,000 rows) |
| DOC, DOCX | Text preview |
| PPT, PPTX | Text preview, slide by slide |

All file types also support:

- Share
- Rename and delete, where the file's source allows it
- Dark mode (remembered between launches)

The app opens files from its own **Browse** button (Android system picker) or from another app's "Open with" menu. The version name is shown at the bottom of the home screen.

## Limitations

- Word, Excel and PowerPoint previews show text and cell values only, without images, charts or original layout. Macros do not run.
- Older `.ppt` files may show text out of order or more than once.
- Password-protected files are not supported.
- Files opened from apps such as WhatsApp or some file managers are read-only. Rename offers to save a copy instead, and delete is not available.

## Stack

- Flutter 3.50 stable, Dart 3.14
- `pdfrx` (PDF rendering)
- `printing`, `share_plus`, `shared_preferences`, `package_info_plus`
- Apache POI `poi-scratchpad:4.1.2` (DOC, XLS and PPT)
- Android minimum SDK: 26 (Android 8.0)
- Java 17

See `pubspec.yaml` for package versions.

## Project files

| File | Purpose |
|---|---|
| `lib/main.dart` | Theme, home screen and incoming files |
| `lib/pdf_tools.dart` | Viewer screen, PDF tools and file actions |
| `lib/csv_view.dart` | Table view |
| `lib/office_view.dart` | Word, Excel and PowerPoint previews |
| `MainActivity.kt` | File picker, rename, delete and save copy |
| `OfficeReader.kt` | Reads Word, Excel and PowerPoint files |

The Kotlin files are in `android/app/src/main/kotlin/com/docviewer/docviewer/`.

## Setup

1. Create a Flutter project:

   ```bash
   flutter create --platforms=android --org com.docviewer docviewer
   ```

2. Copy in the files listed above, along with `pubspec.yaml`, `android/app/src/main/AndroidManifest.xml` and the `assets/` folder.

3. In `android/app/build.gradle.kts`, set the minimum SDK and add the library:

   ```kotlin
   android {
       defaultConfig {
           minSdk = 26
       }
   }

   dependencies {
       implementation("org.apache.poi:poi-scratchpad:4.1.2")
   }
   ```

4. Create `android/app/proguard-rules.pro` for release builds:

   ```
   -keep class org.apache.poi.** { *; }
   -dontwarn org.apache.poi.**
   -dontwarn org.apache.commons.**
   -dontwarn java.awt.**
   -dontwarn javax.**
   ```

5. Run the app:

   ```bash
   flutter pub get
   flutter run
   ```

## Build the APK

```bash
flutter build apk --release
```

Output: `build/app/outputs/flutter-apk/app-release.apk`

For smaller APKs per CPU architecture:

```bash
flutter build apk --release --split-per-abi
```

## Notes

- The app does not request broad storage access and does not upload your files.
- Release builds are currently signed with debug keys. Add your own signing config before publishing.
- Apache POI 4.1.2 is an older release. Review its known security issues before publishing.
- Test on physical devices, including Android 8.0, before distribution.