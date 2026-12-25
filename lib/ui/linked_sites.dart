// Linked sites: the three websites chosen in Profile (Download, Watch Movie/Series, Watch Anime).
// A button only builds a link from the site's template and hands it to the browser.
// The app never loads these sites itself.

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/link_sources.dart';
import '../state/app_state.dart';

/// Which linked site a button uses.
enum SiteKind { download, watch, anime }

/// The id of the Link source chosen for [kind] ("" when not set). Anime falls back to the movie/series choice.
String siteSourceId(AppState app, SiteKind kind) {
  final p = app.profile;
  switch (kind) {
    case SiteKind.download:
      return p.downloadSite;
    case SiteKind.watch:
      return p.watchSite;
    case SiteKind.anime:
      return p.animeSite.isNotEmpty ? p.animeSite : p.watchSite;
  }
}

/// The link template behind the chosen Link source ("" when nothing is chosen or the source was deleted).
String siteTemplate(AppState app, SiteKind kind) {
  final id = siteSourceId(app, kind);
  for (final s in app.profile.sources) {
    if (s.id == id) return s.url;
  }
  return '';
}

/// Opens the linked site with [title] filled in, or explains where to set it up.
Future<void> openLinkedSite(
  BuildContext context,
  AppState app,
  SiteKind kind,
  String title,
  int? year,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final template = siteTemplate(app, kind);
  // The template was checked when it was saved, but check again before opening anything.
  if (template.isEmpty || LinkSource.validate('site', template) != null) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'Set this site first: Profile > Linked sites (pick one of your Link sources)',
        ),
      ),
    );
    return;
  }
  final uri = LinkSource(
    id: 'site',
    name: 'site',
    url: template,
  ).build(title, year, app.profile.region);
  final ok = await launchUrl(
    uri,
    mode: LaunchMode.externalApplication,
  ).catchError((_) => false);
  if (!ok)
    messenger.showSnackBar(
      const SnackBar(content: Text('Could not open the site')),
    );
}
