// Tests for link source templates and the watched-flag key. Run with: flutter test

import 'package:flutter_test/flutter_test.dart';
import 'package:reelshelf/core/link_sources.dart';
import 'package:reelshelf/core/models.dart';
import 'package:reelshelf/state/app_state.dart';

void main() {
  const archive = LinkSource(id: 'a', name: 'Archive', url: 'https://archive.org/search?query={title}');

  test('{title} is URL-encoded', () {
    expect(archive.build('Dune Part Two', 2024, 'ZA').toString(),
        'https://archive.org/search?query=Dune%20Part%20Two');
    expect(archive.build('Spider-Man: Far From Home', null, 'US').toString(),
        'https://archive.org/search?query=Spider-Man%3A%20Far%20From%20Home');
  });

  test('{title_plus}, {year} and {region} are filled in', () {
    const s = LinkSource(id: 'b', name: 'X', url: 'https://example.com/{region}/s?q={title_plus}&y={year}');
    expect(s.build('Dune Part Two', 2024, 'ZA').toString(), 'https://example.com/za/s?q=Dune+Part+Two&y=2024');
    expect(s.build('Heat', null, 'US').toString(), 'https://example.com/us/s?q=Heat&y=');
  });

  test('validate accepts good links and rejects unsafe or incomplete ones', () {
    expect(LinkSource.validate('Archive', archive.url), isNull);
    expect(LinkSource.validate('Archive', 'javascript:alert({title})'), isNotNull);
    expect(LinkSource.validate('Archive', 'file:///etc/passwd?{title}'), isNotNull);
    expect(LinkSource.validate('Archive', 'https://example.com/'), isNotNull); // no {title}
    expect(LinkSource.validate('  ', archive.url), isNotNull); // no name
  });

  test('default sources are valid', () {
    for (final s in LinkSource.defaults) {
      expect(LinkSource.validate(s.name, s.url), isNull);
    }
  });

  test('watched keys ignore punctuation, case and file path', () {
    LibraryItem movie(String path, String title) => LibraryItem(
        path: path, fileName: 'f', title: title, year: 1995, kind: MediaKind.movie, addedAt: 0);
    expect(watchKey(movie('/a/heat.mkv', 'Heat')), 'movie:heat:1995');
    expect(watchKey(movie('/b/other.mkv', 'HEAT!')), 'movie:heat:1995');
    final ep = LibraryItem(
        path: '/c', fileName: 'f', title: 'The Bear', kind: MediaKind.episode, season: 2, episode: 5, addedAt: 0);
    expect(watchKey(ep), 'tv:the bear:2:5');
  });
}
