// One-time setup for the Android version of the app.
// Run from the project folder:   dart run tool/android_setup.dart
// It creates the android/ folder with "flutter create" (if missing) and adds what Reelshelf needs to
// AndroidManifest.xml: internet access, access to videos.
// Running it again is safe; it does not add things twice.

import 'dart:io';

Future<void> main() async {
  final manifest = File('android/app/src/main/AndroidManifest.xml');

  // 1. Create the Android project when it does not exist yet.
  if (!manifest.existsSync()) {
    stdout.writeln('Creating the android/ folder...');
    final r = await Process.run('flutter', ['create', '--platforms=android', '--project-name', 'reelshelf', '.'],
        runInShell: true);
    stdout.write(r.stdout);
    stderr.write(r.stderr);
    if (r.exitCode != 0 || !manifest.existsSync()) {
      stderr.writeln('flutter create failed. Check that Flutter is installed and on your PATH.');
      exit(1);
    }
  }

  var xml = manifest.readAsStringSync();

  // 2. Permissions (added before <application>).
  const permissions = [
    'android.permission.INTERNET',
    'android.permission.REQUEST_INSTALL_PACKAGES', // Open the package installer after the user approves an APK update
    'android.permission.ACCESS_NETWORK_STATE', // Wi-Fi versus mobile data
    'android.permission.READ_MEDIA_VIDEO', // Android 13+
    'android.permission.READ_EXTERNAL_STORAGE', // Android 12 and older
    'android.permission.MANAGE_EXTERNAL_STORAGE', // read videos by path on Android 11+
    'android.permission.FOREGROUND_SERVICE', // torrent downloads keep running in the background
    'android.permission.FOREGROUND_SERVICE_DATA_SYNC',
    'android.permission.POST_NOTIFICATIONS', // the download progress notification
    'android.permission.WAKE_LOCK',
    'android.permission.ACCESS_WIFI_STATE',
    'android.permission.ACCESS_FINE_LOCATION', // Android only gives out the Wi-Fi name with this
  ];
  final missing = permissions.where((p) => !xml.contains('"$p"')).toList();
  if (missing.isNotEmpty) {
    final lines = missing.map((p) => '    <uses-permission android:name="$p"/>').join('\n');
    xml = xml.replaceFirst('<application', '$lines\n    <application');
  }

  // 3. Open magnet: links (adds an intent filter to the main activity).
  if (!xml.contains('android:scheme="magnet"')) {
    const filter = '''
            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="magnet"/>
            </intent-filter>
        </activity>''';
    xml = xml.replaceFirst('</activity>', filter);
  }

  // 3b. The foreground service that keeps downloads alive (declared once, before </application>).
  if (!xml.contains('flutter_foreground_task.service.ForegroundService')) {
    const service = '''
        <service
            android:name="com.pravera.flutter_foreground_task.service.ForegroundService"
            android:foregroundServiceType="dataSync"
            android:exported="false"/>
    </application>''';
    xml = xml.replaceFirst('</application>', service);
  }

  // 4. Keep the app's saved data (settings) out of cloud and adb backups.
  if (!xml.contains('android:allowBackup')) {
    xml = xml.replaceFirst('<application', '<application\n        android:allowBackup="false"');
  }

  // 4b. Plugins that compile against an old SDK break the build: force SDK 36 for every plugin module.
  final rootGradle = File('android/build.gradle.kts');
  if (rootGradle.existsSync()) {
    var g = rootGradle.readAsStringSync();
    if (!g.contains('reelshelf-compile-sdk')) {
      g = g.replaceFirst('subprojects {\n    project.evaluationDependsOn', '''// reelshelf-compile-sdk: force every plugin module to compile against SDK 36.
subprojects {
    afterEvaluate {
        if (project.hasProperty("android")) {
            project.extensions.configure<com.android.build.gradle.BaseExtension>("android") {
                compileSdkVersion(36)
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn''');
      rootGradle.writeAsStringSync(g);
    }
  }

  // 5. Let Android show the app name nicely.
  xml = xml.replaceFirst(RegExp(r'android:label="[^"]*"'), 'android:label="Reelshelf"');

  manifest.writeAsStringSync(xml);
  stdout.writeln('Done. Next: flutter pub get, then  flutter run  (phone plugged in)  or  flutter build apk --release');
}
