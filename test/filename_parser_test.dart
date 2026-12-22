// Unit tests for the filename parser. Run with: flutter test

import 'package:flutter_test/flutter_test.dart';
import 'package:reelshelf/core/filename_parser.dart';
import 'package:reelshelf/core/models.dart';

void main() {
  test('movie with dots, year and release tags', () {
    final p = FilenameParser.parse('Dune.Part.Two.2024.1080p.WEBRip.x265.mkv');
    expect(p.title, 'Dune Part Two');
    expect(p.year, 2024);
    expect(p.quality, '1080p');
    expect(p.kind, MediaKind.movie);
  });

  test('title that contains a year-like number', () {
    final p = FilenameParser.parse('blade.runner.2049.2017.2160p.UHD.mkv');
    expect(p.title, 'Blade Runner 2049');
    expect(p.year, 2017);
  });

  test('series episode with SxxEyy', () {
    final p = FilenameParser.parse('The.Bear.S02E05.Pasta.720p.WEB-DL.mp4');
    expect(p.title, 'The Bear');
    expect(p.season, 2);
    expect(p.episode, 5);
    expect(p.kind, MediaKind.episode);
  });

  test('episode marker before the title', () {
    final p = FilenameParser.parse('S02E05.the.bear.720p.mp4');
    expect(p.title, 'The Bear');
    expect(p.season, 2);
    expect(p.episode, 5);
  });

  test('year in brackets', () {
    final p = FilenameParser.parse('Heat (1995).mkv');
    expect(p.title, 'Heat');
    expect(p.year, 1995);
  });

  test('a title that is only a year is not treated as the year', () {
    final p = FilenameParser.parse('2012.2009.1080p.mkv');
    expect(p.title, '2012');
    expect(p.year, 2009);
  });

  test('normalizeTitle ignores punctuation and case', () {
    expect(normalizeTitle('Spider-Man: Far From Home'), 'spider man far from home');
  });
}
