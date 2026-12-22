// Tests for the file name a renamed title gets. Run with: flutter test

import 'package:flutter_test/flutter_test.dart';
import 'package:reelshelf/core/models.dart';
import 'package:reelshelf/core/rename.dart';

void main() {
  test('series keep their season and episode numbers', () {
    expect(
      renamedFileName(title: 'The Bear', kind: MediaKind.episode, season: 2, episode: 5, extension: '.mp4'),
      'The Bear - S02E05.mp4',
    );
    expect(
      renamedFileName(title: 'Show', kind: MediaKind.episode, season: 12, episode: 103, extension: '.mkv'),
      'Show - S12E103.mkv',
    );
  });

  test('movies get the year in brackets when there is one', () {
    expect(renamedFileName(title: 'Dune Part Two', year: 2024, kind: MediaKind.movie, extension: '.mkv'),
        'Dune Part Two (2024).mkv');
    expect(renamedFileName(title: 'Heat', kind: MediaKind.movie, extension: '.avi'), 'Heat.avi');
  });

  test('characters that are not allowed in file names are removed', () {
    expect(renamedFileName(title: 'Spider-Man: Far From Home', year: 2019, kind: MediaKind.movie, extension: '.mp4'),
        'Spider-Man Far From Home (2019).mp4');
    expect(renamedFileName(title: 'AC/DC: Who?', kind: MediaKind.movie, extension: '.mp4'), 'AC DC Who.mp4');
    expect(renamedFileName(title: '  ', kind: MediaKind.movie, extension: '.mp4'), 'Untitled.mp4');
  });
}
