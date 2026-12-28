// Tests for the download rules: network blocking, schedule windows and seeding limits.

import 'package:flutter_test/flutter_test.dart';
import 'package:reelshelf/core/download_models.dart';

String? block({
  bool wifiOnly = true,
  bool onWifi = true,
  bool onMobile = false,
  bool named = false,
  List<String> allowed = const [],
  String? ssid,
  bool schedule = false,
  int start = 23 * 60,
  int end = 6 * 60,
  int now = 12 * 60,
}) => downloadBlockReason(
  wifiOnly: wifiOnly,
  onWifi: onWifi,
  onMobile: onMobile,
  onlyNamedNetworks: named,
  allowedNetworks: allowed,
  ssid: ssid,
  scheduleOn: schedule,
  startMin: start,
  endMin: end,
  nowMin: now,
);

void main() {
  group('network rules', () {
    test('Wi-Fi is allowed by default', () => expect(block(), isNull));
    test('mobile data waits when Wi-Fi only is on', () {
      expect(block(onWifi: false, onMobile: true), 'Waiting for Wi-Fi');
    });
    test('mobile data is allowed when Wi-Fi only is off', () {
      expect(block(wifiOnly: false, onWifi: false, onMobile: true), isNull);
    });
    test('no connection blocks', () => expect(block(onWifi: false), 'No connection'));
    test('only chosen networks', () {
      expect(block(named: true, allowed: ['Home'], ssid: 'Home'), isNull);
      expect(block(named: true, allowed: ['Home'], ssid: 'Cafe'), isNotNull);
      expect(block(named: true, allowed: ['Home'], ssid: null), isNotNull);
      // An empty list means "any network".
      expect(block(named: true, allowed: [], ssid: 'Cafe'), isNull);
    });
  });

  group('schedule', () {
    test('overnight window', () {
      expect(inScheduleWindow(23 * 60 + 30, 23 * 60, 6 * 60), isTrue);
      expect(inScheduleWindow(2 * 60, 23 * 60, 6 * 60), isTrue);
      expect(inScheduleWindow(12 * 60, 23 * 60, 6 * 60), isFalse);
    });
    test('daytime window', () {
      expect(inScheduleWindow(10 * 60, 9 * 60, 17 * 60), isTrue);
      expect(inScheduleWindow(18 * 60, 9 * 60, 17 * 60), isFalse);
    });
    test('equal times mean all day', () => expect(inScheduleWindow(5, 600, 600), isTrue));
    test('blocks outside the window', () {
      expect(block(schedule: true, now: 12 * 60), isNotNull);
      expect(block(schedule: true, now: 1 * 60), isNull);
    });
    test('formats minutes', () => expect(formatMinutes(390), '06:30'));
  });

  group('seeding limits', () {
    bool stop(String mode, {int up = 0, int total = 1000, int done = 0, int now = 0, double ratio = 1.0, int hours = 1}) =>
        shouldStopSeeding(
          mode: mode,
          ratioLimit: ratio,
          hoursLimit: hours,
          uploaded: up,
          total: total,
          finishedAt: done,
          nowMs: now,
        );
    test('never stops at once', () => expect(stop('never'), isTrue));
    test('forever never stops', () => expect(stop('forever', up: 99999), isFalse));
    test('ratio', () {
      expect(stop('ratio', up: 999), isFalse);
      expect(stop('ratio', up: 1000), isTrue);
    });
    test('time', () {
      expect(stop('time', done: 1, now: 1 + 3599000), isFalse);
      expect(stop('time', done: 1, now: 1 + 3600000), isTrue);
    });
  });
}
