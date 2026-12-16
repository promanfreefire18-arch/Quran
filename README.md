# Quran — Android source

A free, ad-free Flutter Android project with a soft green interface.

## Included features

- Detects the phone's language on first launch: Bengali, Arabic, or English fallback.
- Lets the user change the language manually; the selection is saved.
- Loads the 114-surah list from Al Quran Cloud.
- Displays Uthmani Arabic Quran text and Bengali translation.
- Loads English transliteration when the API edition is available.
- Streams verse-by-verse recitation from the Al Quran Cloud CDN.
- Loads daily prayer times by editable city/country.
- Offers selectable calculation methods (Karachi, MWL, Umm Al-Qura, Egyptian, ISNA).
- Schedules daily prayer-time reminder notifications; reminders can be cancelled.
- Builds an upcoming Ramadan list using AlAdhan calendar data, showing Fajr as Sehri-end and Maghrib as Iftar-start.
- Shows a small collection of Quranic supplications by verse reference, with Arabic and Bengali translation.
- No ad SDK, account system, paid tier or analytics SDK is included.

## Build with GitHub Actions

The workflow at `.github/workflows/main.yml` creates the Android platform folder, adds internet/notification permissions, installs Flutter dependencies, analyzes the Dart project and builds a release APK.

1. Upload/replace the project files in your repository, preserving their folder paths.
2. Open the **Actions** tab.
3. Select **Build Quran APK**.
4. Press **Run workflow** (or wait for a push-triggered build).
5. Open the successful run and download **Quran-APK** under Artifacts.

## Important accuracy and release notes

- Quran text, Bengali translation, transliteration and audio are retrieved from Al Quran Cloud. The selected transliteration edition is English/Latin, not Bengali phonetic spelling.
- Al Quran Cloud API/CDN references: https://alquran.cloud/api and https://alquran.cloud/cdn
- Prayer and Ramadan calendar data are retrieved from AlAdhan: https://aladhan.com/prayer-times-api
- Prayer times can differ from local mosque/government timetables. Check the calculation method and confirm locally.
- The Ramadan list uses Fajr as the Sehri cutoff and Maghrib as Iftar start; local Ramadan authorities may publish adjusted schedules. Confirm locally.
- Notifications are reminders, not a recorded Azan audio player. Android notification permission and battery restrictions can affect delivery. Exact-alarm scheduling is not requested.
- The app needs an internet connection for Quran, translation, audio, prayer times, and calendar data.
- This is a development source project. Before public distribution, test it on real Android devices, review all displayed translations and religious content, and verify third-party attribution/licensing and privacy disclosures.
- No Play Store publication is configured. The workflow produces an APK artifact for manual installation/sharing.


## Android version compatibility target

- Minimum Android version: Android 8.0 (API 26).
- Target/compile SDK: API 36 (Android 16).
- The GitHub Actions workflow configures these values after generating the Android project.
- The release APK is built without ABI filtering, so Flutter's default APK build includes supported device ABIs in one APK. This increases APK size.
- Compatibility is a target, not a guarantee for every phone. Device vendor changes, Android Go limitations, notification settings, CPU architecture and available storage can affect installation or runtime. Test on real Android 8, 10, 12, 14 and 16 devices where possible.


## Build workflow repair

- Removed the obsolete root-level `main.dart`; the Flutter app entry point is `lib/main.dart`.
- The workflow removes Flutter's generated placeholder `test/` directory before analysis, avoiding template tests that refer to a non-existent `MyApp` widget.
- The workflow still runs `flutter analyze` and builds the release APK. This ZIP has not been compiled in this environment; confirm the GitHub Actions result after uploading.
