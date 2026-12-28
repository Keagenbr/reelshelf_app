// Tests for magnet and .torrent helpers and the Wi-Fi rule. Run with: flutter test
// The expected values were produced by a separate Python implementation.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelshelf/core/download_models.dart';
import 'package:reelshelf/core/format.dart';
import 'package:reelshelf/core/torrent_link.dart';

void main() {
  // A tiny valid torrent: one tracker, a second tier, a name with a space.
  const torrentText =
      'd8:announce20:http://t.example/ann13:announce-listll20:http://t.example/annel21:http://t2.example/annee'
      '4:infod6:lengthi5e4:name7:abc def12:piece lengthi16384e6:pieces20:AAAAAAAAAAAAAAAAAAAAee';

  test('a .torrent file becomes the right magnet link', () {
    final magnet = magnetFromTorrentBytes(Uint8List.fromList(utf8.encode(torrentText)));
    expect(
      magnet,
      'magnet:?xt=urn:btih:b746302c145eda304c6a82abafeb89f27817ca1a&dn=abc+def'
      '&tr=http%3A%2F%2Ft.example%2Fann&tr=http%3A%2F%2Ft2.example%2Fann',
    );
  });

  test('garbage is rejected with a clear error', () {
    expect(() => magnetFromTorrentBytes(Uint8List.fromList(utf8.encode('not a torrent'))),
        throwsA(isA<TorrentFormatException>()));
    expect(() => magnetFromTorrentBytes(Uint8List(0)), throwsA(isA<TorrentFormatException>()));
  });

  test('magnet helpers read the hash and the name', () {
    const m = 'magnet:?xt=urn:btih:ABCDEF0123&dn=Big+Buck+Bunny&tr=udp%3A%2F%2Fx';
    expect(isMagnet(m), isTrue);
    expect(isMagnet('https://example.com'), isFalse);
    expect(magnetInfoHash(m), 'abcdef0123');
    expect(magnetName(m), 'Big Buck Bunny');
    expect(magnetInfoHash('magnet:?dn=x'), isNull);
  });

  test('Wi-Fi only blocks mobile data and nothing else', () {
    expect(downloadsAllowed(wifiOnly: true, metered: true), isFalse);
    expect(downloadsAllowed(wifiOnly: true, metered: false), isTrue);
    expect(downloadsAllowed(wifiOnly: false, metered: true), isTrue);
  });

  test('sizes, speeds and limits read well', () {
    expect(formatBytes(8800000000), '8.2 GB');
    expect(formatBytes(0), '0 B');
    expect(formatRate(3565158), '3.4 MB/s');
    expect(formatLimit(0), 'Unlimited');
    expect(formatLimit(512), '512 KB/s');
    expect(formatLimit(4096), '4 MB/s');
    expect(formatEta(900 * 1024 * 1024, 1024 * 1024), '15 min');
    expect(formatEta(100, 0), isNull);
  });
}
