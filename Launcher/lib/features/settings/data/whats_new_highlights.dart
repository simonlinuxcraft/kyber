// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 simonlinuxcraft

import 'package:fluent_ui/fluent_ui.dart';

/// One card of the What's-new dialog.
///
/// Keep the title short and the body to one or two plain sentences. This is a
/// "what changed for me" note, not a changelog entry: no version numbers, no
/// function names, no fixed/changed headings.
class WhatsNewHighlight {
  const WhatsNewHighlight({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;
}

/// Curated highlights per Linux-port version.
///
/// Add the release's entries here when the port version is bumped. A version
/// without an entry falls back to the CHANGELOG section, so nothing breaks if
/// this is forgotten - the text is just less friendly.
const Map<String, List<WhatsNewHighlight>> whatsNewHighlights = {
  '7.0.10-beta10.3': [
    WhatsNewHighlight(
      icon: FluentIcons.play,
      title: 'Skipping the setup',
      body:
          'Pressing SKIP in the first setup before the EA login closed the '
          'launcher. The friends list and online status wait for the EA '
          'connection now, after SKIP the friends list fills on the next '
          'start.',
    ),
    WhatsNewHighlight(
      icon: FluentIcons.shield_alert,
      title: 'Better reports',
      body:
          'The BUG REPORT tab asks for the zip from SAVE ZIP every time. When '
          'the game process is not found, the zip also lists the running Wine '
          'processes.',
    ),
    WhatsNewHighlight(
      icon: FluentIcons.download,
      title: 'Exports',
      body:
          'Saving a mod collection, a Frosty collection or a map rotation '
          'uses the location you picked in the file dialog.',
    ),
  ],
  '7.0.9-beta10.3': [
    WhatsNewHighlight(
      icon: FluentIcons.game,
      title: 'Custom game path used again',
      body:
          'If Battlefront II did not come from Steam, 7.0.8 asked for the game '
          'path over and over. Kyber now uses the path you set for the whole '
          'start and places the game file it needs next to that copy.',
    ),
    WhatsNewHighlight(
      icon: FluentIcons.shield_alert,
      title: 'Reports with less noise',
      body:
          'The error list in a bug report leaves out known harmless messages '
          'from the graphics and Proton runtime and lists errors before '
          'warnings.',
    ),
    WhatsNewHighlight(
      icon: FluentIcons.play,
      title: 'Every start leaves a trace',
      body:
          'The game log now begins with the date and the launch ID, so a log '
          'can be matched to the right attempt.',
    ),
  ],
  '7.0.8-beta10.3': [
    WhatsNewHighlight(
      icon: FluentIcons.game,
      title: 'The game starts again',
      body:
          'Battlefront II stopped launching after the December game update. '
          'Kyber now fetches the right version of the game and starts it for '
          'you.',
    ),
    WhatsNewHighlight(
      icon: FluentIcons.shield_alert,
      title: 'Safer bug reports',
      body:
          'Player names, friend lists and EA account IDs are removed from '
          'reports and log files before you share them.',
    ),
    WhatsNewHighlight(
      icon: FluentIcons.download,
      title: 'Logs are complete',
      body:
          'An export now includes the logs from the game start, and a file '
          'that cannot be read no longer produces a broken archive.',
    ),
    WhatsNewHighlight(
      icon: FluentIcons.globe,
      title: 'Links open in your browser',
      body:
          'On KDE and SteamOS, the Nexus login, EA logout and mod pages now '
          'open in your browser instead of the software store.',
    ),
    WhatsNewHighlight(
      icon: FluentIcons.play,
      title: 'No more ten-minute waits',
      body:
          'If Kyber cannot find the running game, it now continues after '
          '20 seconds instead of waiting ten minutes.',
    ),
  ],
};
