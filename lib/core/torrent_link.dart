// Helpers for magnet links and .torrent files.
//
// The download engine is always given a magnet link. To use a .torrent file we compute its
// "info hash" (SHA-1 of the file's info section) and build the equivalent magnet link, adding
// the file's trackers. That keeps one code path for everything and lets each download choose
// its own save folder.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// True when [text] looks like a magnet link.
bool isMagnet(String text) => text.trim().toLowerCase().startsWith('magnet:?');

/// The torrent's info hash from a magnet link (lower case), or null when there is none.
/// Used to stop the same torrent being added twice.
String? magnetInfoHash(String magnet) {
  final uri = Uri.tryParse(magnet.trim());
  if (uri == null) return null;
  for (final xt in uri.queryParametersAll['xt'] ?? const <String>[]) {
    if (xt.toLowerCase().startsWith('urn:btih:'))
      return xt.substring(9).toLowerCase();
  }
  return null;
}

/// The display name ("dn") a magnet link carries, if any. Handy for pre-filling a title.
String? magnetName(String magnet) {
  final uri = Uri.tryParse(magnet.trim());
  final dn = uri?.queryParameters['dn'];
  return (dn == null || dn.trim().isEmpty) ? null : dn.trim();
}

/// Thrown when a file is not a readable .torrent.
class TorrentFormatException implements Exception {
  TorrentFormatException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Builds a magnet link from the bytes of a .torrent file.
/// Throws [TorrentFormatException] when the bytes are not a valid torrent.
String magnetFromTorrentBytes(Uint8List data) {
  try {
    final top = _TopLevel.read(data);
    // The info hash is the SHA-1 of the exact bytes of the "info" entry, not of a re-encoding.
    final hash = sha1
        .convert(data.sublist(top.infoStart, top.infoEnd))
        .toString();

    final info = top.info;
    final nameBytes = info['name'];
    final name = nameBytes is Uint8List
        ? utf8.decode(nameBytes, allowMalformed: true)
        : null;

    // Collect trackers: the main one first, then the tiers of the announce-list. No duplicates.
    final trackers = <String>[];
    void addTracker(Object? raw) {
      if (raw is! Uint8List) return;
      final url = utf8.decode(raw, allowMalformed: true).trim();
      if (url.isNotEmpty && !trackers.contains(url)) trackers.add(url);
    }

    addTracker(top.root['announce']);
    final tiers = top.root['announce-list'];
    if (tiers is List) {
      for (final tier in tiers) {
        if (tier is List) tier.forEach(addTracker);
      }
    }

    final buffer = StringBuffer('magnet:?xt=urn:btih:$hash');
    if (name != null && name.isNotEmpty)
      buffer.write('&dn=${Uri.encodeQueryComponent(name)}');
    for (final t in trackers.take(20)) {
      buffer.write('&tr=${Uri.encodeQueryComponent(t)}');
    }
    return buffer.toString();
  } on TorrentFormatException {
    rethrow;
  } catch (_) {
    // Any index or parse error means the bytes were not a torrent.
    throw TorrentFormatException('This is not a valid .torrent file.');
  }
}

// ---- A minimal bencode reader (the format .torrent files use) ----
// Values are: int, Uint8List (a byte string), List, or Map<String, Object?>.

class _Parsed {
  _Parsed(this.value, this.end);
  final Object? value;
  final int end; // index just after the value
}

_Parsed _parse(Uint8List d, int i) {
  final c = d[i];
  if (c == 0x69) {
    // "i42e" is the number 42.
    final e = d.indexOf(0x65, i);
    if (e < 0) throw TorrentFormatException('Broken number in torrent.');
    return _Parsed(int.parse(ascii.decode(d.sublist(i + 1, e))), e + 1);
  }
  if (c == 0x6c) {
    // "l...e" is a list.
    final list = <Object?>[];
    var pos = i + 1;
    while (d[pos] != 0x65) {
      final p = _parse(d, pos);
      list.add(p.value);
      pos = p.end;
    }
    return _Parsed(list, pos + 1);
  }
  if (c == 0x64) {
    // "d...e" is a dictionary with byte-string keys.
    final map = <String, Object?>{};
    var pos = i + 1;
    while (d[pos] != 0x65) {
      final k = _parse(d, pos);
      final v = _parse(d, k.end);
      map[utf8.decode(k.value as Uint8List, allowMalformed: true)] = v.value;
      pos = v.end;
    }
    return _Parsed(map, pos + 1);
  }
  if (c >= 0x30 && c <= 0x39) {
    // "4:spam" is a byte string of length 4.
    final colon = d.indexOf(0x3a, i);
    if (colon < 0) throw TorrentFormatException('Broken string in torrent.');
    final length = int.parse(ascii.decode(d.sublist(i, colon)));
    final start = colon + 1;
    if (start + length > d.length)
      throw TorrentFormatException('Torrent file is cut short.');
    return _Parsed(
      Uint8List.sublistView(d, start, start + length),
      start + length,
    );
  }
  throw TorrentFormatException('Unexpected byte in torrent.');
}

/// The outer dictionary of a torrent, plus where its "info" entry starts and ends in the bytes.
class _TopLevel {
  _TopLevel(this.root, this.infoStart, this.infoEnd);
  final Map<String, Object?> root;
  final int infoStart;
  final int infoEnd;

  Map<String, Object?> get info => root['info'] as Map<String, Object?>;

  factory _TopLevel.read(Uint8List d) {
    if (d.isEmpty || d[0] != 0x64)
      throw TorrentFormatException('This is not a valid .torrent file.');
    final map = <String, Object?>{};
    var pos = 1;
    int? infoStart;
    int? infoEnd;
    while (d[pos] != 0x65) {
      final k = _parse(d, pos);
      final key = utf8.decode(k.value as Uint8List, allowMalformed: true);
      final v = _parse(d, k.end);
      if (key == 'info') {
        infoStart = k.end;
        infoEnd = v.end;
      }
      map[key] = v.value;
      pos = v.end;
    }
    if (infoStart == null || infoEnd == null || map['info'] is! Map) {
      throw TorrentFormatException('This .torrent file has no info section.');
    }
    return _TopLevel(map, infoStart, infoEnd);
  }
}
