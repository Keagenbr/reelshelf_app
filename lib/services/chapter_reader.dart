// Reads the chapter list that is stored inside a video file.
// Supports Matroska / WebM (.mkv, .webm) and MP4 / MOV (.mp4, .m4v, .mov).
// It reads only the parts of the file that hold the chapters, so it is quick even for big films.
// A file it cannot understand, or one without chapters, gives an empty list. Nothing here throws.
// The chapters are kept on this device only (database table "chapters"); they are never synced.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// One chapter: where it starts (in milliseconds) and its name as written in the file.
class Chapter {
  final int ms;
  final String title;
  const Chapter(this.ms, this.title);
}

class ChapterReader {
  // The largest element that is read into memory in one go. Chapter lists are far smaller than this.
  static const int _maxBuffer = 4 * 1024 * 1024;
  // Files with more chapters than this are cut short (nothing real has this many).
  static const int _maxChapters = 1000;

  /// The chapters of the file at [path], sorted by start time. Empty when there are none.
  static Future<List<Chapter>> read(String path) async {
    RandomAccessFile? f;
    try {
      // Pick the reader from the file extension (lower case, with the dot).
      final dot = path.lastIndexOf('.');
      final ext = dot < 0 ? '' : path.substring(dot).toLowerCase();
      if (ext != '.mkv' && ext != '.webm' && ext != '.mp4' && ext != '.m4v' && ext != '.mov') {
        return const [];
      }
      f = await File(path).open();
      final size = await f.length();
      final List<Chapter> out;
      if (ext == '.mkv' || ext == '.webm') {
        out = await _readMkv(f, size);
      } else {
        out = await _readMp4(f, size);
      }
      // Sort a growable copy: some readers return a constant empty list, which cannot be sorted in place.
      final sorted = [...out]..sort((a, b) => a.ms.compareTo(b.ms));
      return sorted;
    } catch (_) {
      // A damaged or unusual file: treat it as having no chapters.
      return const [];
    } finally {
      await f?.close();
    }
  }

  // ---------- Shared byte helpers ----------

  // Reads [len] bytes at [pos]. Returns fewer bytes at the end of the file.
  static Future<Uint8List> _at(RandomAccessFile f, int pos, int len) async {
    await f.setPosition(pos);
    return f.read(len);
  }

  // Reads an unsigned big-endian number of [n] bytes starting at [p].
  static int _be(Uint8List b, int p, int n) {
    var v = 0;
    for (var k = 0; k < n; k++) {
      v = (v << 8) | b[p + k]; // bounds are checked by the caller's try/catch
    }
    return v;
  }

  // ---------- Matroska / WebM (EBML) ----------

  // An EBML element: its ID, where its data starts and ends, and whether its size was "unknown".
  // (The same shape is used for MP4 boxes below, with the type stored as the id as well.)

  // Reads one EBML variable-length number at [i]. Returns its value, its length in bytes and
  // whether it is the special "unknown size" value. IDs keep their marker bits; sizes lose them.
  static _Vint? _vint(Uint8List b, int i, bool keepMarker) {
    if (i >= b.length) return null;
    final b0 = b[i];
    var length = 1;
    var mask = 0x80;
    while (length <= 8 && (b0 & mask) == 0) {
      mask >>= 1; // find how many bytes the number takes from the first byte
      length++;
    }
    if (length > 8 || i + length > b.length) return null;
    var v = keepMarker ? b0 : (b0 & (mask - 1));
    for (var k = 1; k < length; k++) {
      v = (v << 8) | b[i + k];
    }
    final unknown = !keepMarker && v == (1 << (7 * length)) - 1;
    return _Vint(v, length, unknown);
  }

  // The child elements between [s] and [e] (both positions inside [b]).
  static List<_El> _children(Uint8List b, int s, int e) {
    final out = <_El>[];
    var p = s;
    while (p < e) {
      final id = _vint(b, p, true);
      if (id == null) break;
      final size = _vint(b, p + id.length, false);
      if (size == null) break;
      final data = p + id.length + size.length;
      final end = size.unknown ? e : min(e, data + size.value);
      if (end <= p) break; // never move backwards
      out.add(_El(id.value, data, end, size.unknown));
      p = end;
    }
    return out;
  }

  // The name inside a ChapterDisplay element: prefers English (or undefined), else the first name.
  static String? _display(Uint8List b, int s, int e) {
    final kids = _children(b, s, e);
    String? lang;
    for (final k in kids) {
      if (k.id == 0x437C) lang = utf8.decode(b.sublist(k.start, k.end), allowMalformed: true);
    }
    String? first;
    for (final k in kids) {
      if (k.id != 0x85) continue; // ChapString
      final text = utf8.decode(b.sublist(k.start, k.end), allowMalformed: true).replaceAll('\u0000', '').trim();
      if (text.isEmpty) continue;
      if (lang == null || lang == 'eng' || lang == 'und') return text;
      first ??= text;
    }
    return first;
  }

  // Turns the content of a Chapters element into the chapter list.
  static List<Chapter> _mkvChapters(Uint8List b) {
    final out = <Chapter>[];

    // One ChapterAtom: its start time, whether it is hidden, its name, then any nested atoms.
    void atom(int s, int e, int depth) {
      int? startNs;
      var hidden = false;
      String? title;
      final kids = _children(b, s, e);
      for (final k in kids) {
        if (k.id == 0x91) {
          startNs = _be(b, k.start, k.end - k.start); // ChapterTimeStart, in nanoseconds
        } else if (k.id == 0x98) {
          hidden = _be(b, k.start, k.end - k.start) == 1; // ChapterFlagHidden
        } else if (k.id == 0x80 && title == null) {
          title = _display(b, k.start, k.end); // ChapterDisplay
        }
      }
      if (startNs != null && !hidden && title != null && out.length < _maxChapters) {
        out.add(Chapter(startNs ~/ 1000000, title));
      }
      if (depth < 8) {
        for (final k in kids) {
          if (k.id == 0xB6) atom(k.start, k.end, depth + 1); // nested ChapterAtom
        }
      }
    }

    for (final edition in _children(b, 0, b.length)) {
      if (edition.id != 0x45B9) continue; // EditionEntry
      for (final a in _children(b, edition.start, edition.end)) {
        if (a.id == 0xB6) atom(a.start, a.end, 0); // ChapterAtom
      }
    }
    return out;
  }

  // Reads the chapters from the content of a Chapters element at [start]..[end] in the file.
  static Future<List<Chapter>> _mkvChaptersAt(RandomAccessFile f, int start, int end) async {
    if (end <= start || end - start > _maxBuffer) return const [];
    return _mkvChapters(await _at(f, start, end - start));
  }

  // Reads an EBML element header at [pos] from the file. Null when there is none.
  static Future<_El?> _hdr(RandomAccessFile f, int pos, int fsize) async {
    final raw = await _at(f, pos, 16);
    final id = _vint(raw, 0, true);
    if (id == null) return null;
    final size = _vint(raw, id.length, false);
    if (size == null) return null;
    final data = pos + id.length + size.length;
    final end = size.unknown ? fsize : min(fsize, data + size.value);
    return _El(id.value, data, end, size.unknown);
  }

  static Future<List<Chapter>> _readMkv(RandomAccessFile f, int fsize) async {
    const segmentId = 0x18538067;
    const seekHeadId = 0x114D9B74;
    const clusterId = 0x1F43B675;
    const chaptersId = 0x1043A770;

    // 1. Find the Segment, the top-level element that holds everything else.
    var pos = 0;
    int? segStart;
    int? segEnd;
    while (pos < fsize) {
      final h = await _hdr(f, pos, fsize);
      if (h == null) return const [];
      if (h.id == segmentId) {
        segStart = h.start;
        segEnd = h.end;
        break;
      }
      if (h.unknown || h.end <= pos) return const [];
      pos = h.end;
    }
    if (segStart == null || segEnd == null) return const [];

    // 2. Walk the Segment's children in order until the first Cluster (the media itself).
    //    A SeekHead near the start may point at the Chapters element; those positions are collected too.
    final targets = <int>[];
    pos = segStart;
    while (pos < segEnd) {
      final h = await _hdr(f, pos, fsize);
      if (h == null) break;
      if (h.id == chaptersId && !h.unknown && h.end - h.start <= _maxBuffer) {
        return _mkvChaptersAt(f, h.start, h.end); // found them right here
      }
      if (h.id == clusterId) break;
      if (h.id == seekHeadId && !h.unknown && h.end - h.start <= 65536) {
        final sb = await _at(f, h.start, h.end - h.start);
        for (final seek in _children(sb, 0, sb.length)) {
          if (seek.id != 0x4DBB) continue; // Seek entry
          Uint8List? seekId;
          int? seekPos;
          for (final c in _children(sb, seek.start, seek.end)) {
            if (c.id == 0x53AB) seekId = sb.sublist(c.start, c.end); // SeekID (an element ID)
            if (c.id == 0x53AC) seekPos = _be(sb, c.start, c.end - c.start); // SeekPosition
          }
          if (seekId != null && seekPos != null && _be(seekId, 0, seekId.length) == chaptersId) {
            targets.add(segStart + seekPos);
          }
        }
      }
      if (h.unknown || h.end <= pos) break;
      pos = h.end;
    }

    // 3. The SeekHead said where the Chapters element is (it can come after the media).
    for (final t in targets) {
      final h = await _hdr(f, t, fsize);
      if (h != null && h.id == chaptersId && !h.unknown && h.end - h.start <= _maxBuffer) {
        return _mkvChaptersAt(f, h.start, h.end);
      }
    }
    return const [];
  }

  // ---------- MP4 / MOV (QuickTime boxes) ----------

  // The boxes between [s] and [e] inside [b]. Each box has a four-letter type and its content range.
  static List<_Box> _boxes(Uint8List b, int s, int e) {
    final out = <_Box>[];
    var p = s;
    while (p + 8 <= e) {
      var size = _be(b, p, 4);
      final type = String.fromCharCodes(b.sublist(p + 4, p + 8));
      var headLen = 8;
      if (size == 1) {
        size = _be(b, p + 8, 8); // 64-bit size follows the type
        headLen = 16;
      } else if (size == 0) {
        size = e - p; // the box runs to the end
      }
      if (size < headLen) break;
      final end = min(e, p + size);
      out.add(_Box(type, p + headLen, end));
      p = p + size;
    }
    return out;
  }

  // The first box of [type] in [list], or null.
  static _Box? _first(List<_Box> list, String type) {
    for (final x in list) {
      if (x.type == type) return x;
    }
    return null;
  }

  static Future<List<Chapter>> _readMp4(RandomAccessFile f, int fsize) async {
    // 1. Find the "moov" box, which holds the track list and the chapters.
    var pos = 0;
    int? moovStart;
    int? moovEnd;
    while (pos + 8 <= fsize) {
      final hd = await _at(f, pos, 16);
      if (hd.length < 8) break;
      var size = _be(hd, 0, 4);
      final type = String.fromCharCodes(hd.sublist(4, 8));
      var headLen = 8;
      if (size == 1) {
        if (hd.length < 16) break;
        size = _be(hd, 8, 8);
        headLen = 16;
      } else if (size == 0) {
        size = fsize - pos;
      }
      if (size < headLen) break;
      if (type == 'moov') {
        moovStart = pos + headLen;
        moovEnd = min(fsize, pos + size);
        break;
      }
      pos += size;
    }
    if (moovStart == null || moovEnd == null || moovEnd - moovStart > _maxBuffer) return const [];
    final b = await _at(f, moovStart, moovEnd - moovStart);
    final top = _boxes(b, 0, b.length);

    // 2. Chapter list inside the file's own settings: moov > udta > chpl (written by MP4Box and others).
    final out = <Chapter>[];
    for (final udta in top.where((x) => x.type == 'udta')) {
      for (final c in _boxes(b, udta.start, udta.end).where((x) => x.type == 'chpl')) {
        if (c.end - c.start < 9) continue;
        final version = b[c.start];
        // Version 1 has 4 reserved bytes before the count; version 0 has none.
        var p = c.start + (version == 1 ? 9 : 5);
        final count = b[p - 1];
        for (var k = 0; k < count && p + 9 <= c.end; k++) {
          final startTicks = _be(b, p, 8); // in 100-nanosecond units
          final nameLen = b[p + 8];
          final nameEnd = min(c.end, p + 9 + nameLen);
          final title = utf8.decode(b.sublist(p + 9, nameEnd), allowMalformed: true).trim();
          if (title.isNotEmpty && out.length < _maxChapters) {
            out.add(Chapter(startTicks ~/ 10000, title));
          }
          p += 9 + nameLen;
        }
      }
    }
    if (out.isNotEmpty) return out;

    // 3. Otherwise the chapters are a text track. A track points at it with tref > chap.
    final traks = top.where((x) => x.type == 'trak').toList();
    final chapterTrackIds = <int>{};
    for (final tr in traks) {
      for (final ref in _boxes(b, tr.start, tr.end).where((x) => x.type == 'tref')) {
        for (final ch in _boxes(b, ref.start, ref.end).where((x) => x.type == 'chap')) {
          for (var k = ch.start; k + 4 <= ch.end; k += 4) {
            chapterTrackIds.add(_be(b, k, 4));
          }
        }
      }
    }
    if (chapterTrackIds.isEmpty) return const [];

    for (final tr in traks) {
      final kids = _boxes(b, tr.start, tr.end);
      final tkhd = _first(kids, 'tkhd');
      if (tkhd == null) continue;
      // Track ID position: 12 bytes into the box for version 0, 20 for version 1.
      final trackId = _be(b, tkhd.start + (b[tkhd.start] == 1 ? 20 : 12), 4);
      if (!chapterTrackIds.contains(trackId)) continue;

      final mdia = _first(kids, 'mdia');
      if (mdia == null) continue;
      final mdiaKids = _boxes(b, mdia.start, mdia.end);
      final mdhd = _first(mdiaKids, 'mdhd');
      final minf = _first(mdiaKids, 'minf');
      if (mdhd == null || minf == null) continue;
      // Timescale: ticks per second. Position as for the track ID.
      final timescale = _be(b, mdhd.start + (b[mdhd.start] == 1 ? 20 : 12), 4);
      if (timescale <= 0) continue;

      final stbl = _first(_boxes(b, minf.start, minf.end), 'stbl');
      if (stbl == null) continue;
      final tables = _boxes(b, stbl.start, stbl.end);
      final stts = _first(tables, 'stts'); // how long each sample lasts
      final stsc = _first(tables, 'stsc'); // which chunk holds which samples
      final stsz = _first(tables, 'stsz'); // size of each sample
      final stco = _first(tables, 'stco'); // where each chunk starts (32-bit)
      final co64 = _first(tables, 'co64'); // the same, 64-bit
      if (stts == null || stsc == null || stsz == null || (stco == null && co64 == null)) continue;

      // How long each sample lasts, one entry per sample.
      final durations = <int>[];
      final sttsCount = _be(b, stts.start + 4, 4);
      for (var k = 0; k < sttsCount; k++) {
        final runLength = _be(b, stts.start + 8 + 8 * k, 4);
        final delta = _be(b, stts.start + 12 + 8 * k, 4);
        if (durations.length + runLength > 200000) break; // guard against a damaged table
        durations.addAll(List<int>.filled(runLength, delta));
      }

      // Size of each sample.
      final sampleCount = _be(b, stsz.start + 8, 4);
      final fixedSize = _be(b, stsz.start + 4, 4);
      if (sampleCount > 200000) continue;
      final sizes = fixedSize != 0
          ? List<int>.filled(sampleCount, fixedSize)
          : [for (var k = 0; k < sampleCount; k++) _be(b, stsz.start + 12 + 4 * k, 4)];

      // Where each chunk starts in the file.
      final List<int> chunkOffsets;
      if (stco != null) {
        final n = _be(b, stco.start + 4, 4);
        if (n > 200000) continue;
        chunkOffsets = [for (var k = 0; k < n; k++) _be(b, stco.start + 8 + 4 * k, 4)];
      } else {
        final n = _be(b, co64!.start + 4, 4);
        if (n > 200000) continue;
        chunkOffsets = [for (var k = 0; k < n; k++) _be(b, co64.start + 8 + 8 * k, 8)];
      }

      // Which chunks hold how many samples: (first chunk number, samples per chunk).
      final runs = <(int, int)>[];
      final stscCount = _be(b, stsc.start + 4, 4);
      for (var k = 0; k < stscCount; k++) {
        runs.add((_be(b, stsc.start + 8 + 12 * k, 4), _be(b, stsc.start + 12 + 12 * k, 4)));
      }

      // Walk the chunks and read each sample: a two-byte length, then the chapter name.
      var sample = 0;
      var time = 0; // decode time of the current sample, in timescale ticks
      for (var ci = 0; ci < chunkOffsets.length && sample < sampleCount; ci++) {
        var perChunk = 0;
        for (final run in runs) {
          if (run.$1 <= ci + 1) perChunk = run.$2;
        }
        var off = chunkOffsets[ci];
        for (var k = 0; k < perChunk && sample < sampleCount; k++) {
          final size = sizes[sample];
          final raw = await _at(f, off, min(size, 2048));
          if (raw.length >= 2) {
            final nameLen = _be(raw, 0, 2);
            final title = utf8
                .decode(raw.sublist(2, min(raw.length, 2 + nameLen)), allowMalformed: true)
                .trim();
            if (title.isNotEmpty && out.length < _maxChapters) {
              out.add(Chapter((time * 1000) ~/ timescale, title));
            }
          }
          time += sample < durations.length ? durations[sample] : 0;
          off += size;
          sample++;
        }
      }
      return out;
    }
    return const [];
  }
}

// A parsed EBML variable-length number.
class _Vint {
  final int value;
  final int length;
  final bool unknown;
  const _Vint(this.value, this.length, this.unknown);
}

// A parsed EBML element (or, for MP4, a box whose "id" is unused).
class _El {
  final int id;
  final int start;
  final int end;
  final bool unknown;
  const _El(this.id, this.start, this.end, this.unknown);
}

// A parsed MP4 box: its four-letter type and its content range.
class _Box {
  final String type;
  final int start;
  final int end;
  const _Box(this.type, this.start, this.end);
}
