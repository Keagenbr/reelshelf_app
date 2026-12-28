// Downloads and installs an update the person chose to install.
//  Windows:         runs the silent Reelshelf-setup.exe installer (older releases: unzips over the app).
//  Linux:           downloads the release file, checks its SHA-256 against GitHub's, then a small script
//                   replaces the app files after the app closes and starts the app again.
//  Android:         Android does not let an app install itself silently, so the APK is opened in the
//                   browser's download and the person taps it to install.

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';

import 'browser_launcher.dart';
import 'update_service.dart';

class UpdateInstaller {
  // Only files from this project's own releases are ever downloaded.
  static const _allowedPrefix = 'https://github.com/Keagenbr/reelshelf_app/releases/download/';

  /// Starts the update. [onProgress] gets 0..1 while downloading. Returns a message for the person,
  /// or null when the app is about to close and restart itself.
  static Future<String?> install(UpdateInfo info, void Function(double) onProgress) async {
    final url = info.downloadUrl;
    if (url == null || !url.startsWith(_allowedPrefix)) {
      // No file for this platform: open the release page instead.
      await BrowserLauncher.open(Uri.parse(info.releaseUrl), 'system');
      return 'Opened the release page. Download the file for your platform there.';
    }
    if (!Platform.isAndroid && !Platform.isWindows && !Platform.isLinux) {
      return 'Updating is not supported on this system.';
    }

    // 1. Download to a temporary folder.
    final dir = await Directory.systemTemp.createTemp('reelshelf_update_');
    final file = File('${dir.path}${Platform.pathSeparator}${url.split('/').last}');
    final client = http.Client();
    try {
      final res = await client.send(http.Request('GET', Uri.parse(url)));
      if (res.statusCode != 200) return 'The download failed (HTTP ${res.statusCode}).';
      final total = res.contentLength ?? 0;
      var got = 0;
      final sink = file.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress(got / total);
      }
      await sink.close();
    } catch (e) {
      return 'The download failed: $e';
    } finally {
      client.close();
    }

    // 2. Check the file is the one GitHub published.
    final want = info.sha256;
    if (want != null) {
      final got = (await sha256.bind(file.openRead()).first).toString();
      if (got.toLowerCase() != want.toLowerCase()) {
        await dir.delete(recursive: true);
        return 'The downloaded file did not match the published checksum, so it was not installed.';
      }
    }

    // Android cannot silently replace an installed app. Open the verified APK with
    // the system package installer; the user confirms the installation there.
    if (Platform.isAndroid) {
      final result = await OpenFilex.open(
        file.path,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        return 'The APK was downloaded, but Android could not open the installer: ${result.message}';
      }
      return 'Android opened the installer. Approve the update in the system prompt to finish.';
    }

    // Windows installer (.exe): run it silently. It closes this app, replaces the files and starts the
    // app again (see installer/reelshelf.iss), so all that is left here is to launch it and exit.
    if (Platform.isWindows && file.path.toLowerCase().endsWith('.exe')) {
      await Process.start(
        file.path,
        ['/SILENT', '/NORESTART', '/CLOSEAPPLICATIONS', '/SUPPRESSMSGBOXES'],
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }

    // 3. A script waits for this app to close, copies the new files over it and starts it again.
    final exe = Platform.resolvedExecutable;
    final appDir = File(exe).parent.path;
    if (Platform.isWindows) {
      final script = File('${dir.path}\\update.cmd');
      String q(String v) => v.replaceAll("'", "''"); // PowerShell single quotes
      // Wait inside PowerShell (the "timeout" command fails when there is no console), unpack over the
      // app folder once this process has exited, then start the app again.
      await script.writeAsString('@echo off\r\n'
          'powershell -NoProfile -Command "Start-Sleep -Seconds 4; Expand-Archive -LiteralPath \'${q(file.path)}\' -DestinationPath \'${q(appDir)}\' -Force"\r\n'
          'start "" "$exe"\r\n');
      await Process.start('cmd', ['/c', script.path], mode: ProcessStartMode.detached);
    } else {
      final script = File('${dir.path}/update.sh');
      await script.writeAsString('#!/bin/sh\nsleep 3\ntar -xzf "${file.path}" -C "$appDir"\nnohup "$exe" >/dev/null 2>&1 &\n');
      await Process.run('chmod', ['+x', script.path]);
      await Process.start('/bin/sh', [script.path], mode: ProcessStartMode.detached);
    }
    exit(0); // the script takes over from here
  }
}
