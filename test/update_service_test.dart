// Checks the version comparison used by the update check.

import 'package:flutter_test/flutter_test.dart';
import 'package:reelshelf/services/update_service.dart';

void main() {
  test('a higher version is newer', () {
    expect(UpdateService.compareVersions('1.1.3', '1.1.2') > 0, isTrue);
    expect(UpdateService.compareVersions('v1.2.0', '1.1.9') > 0, isTrue);
    expect(UpdateService.compareVersions('1.10.0', '1.9.0') > 0, isTrue); // numbers, not text
  });

  test('equal versions ignore the v prefix and build number', () {
    expect(UpdateService.compareVersions('v1.1.3', '1.1.3+7'), 0);
  });

  test('a lower version is older', () {
    expect(UpdateService.compareVersions('1.0.9', '1.1.0') < 0, isTrue);
  });
}
