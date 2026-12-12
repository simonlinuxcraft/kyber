// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 simonlinuxcraft

import 'dart:io';

import 'package:path/path.dart' as p;

/// A Battlefront II executable found on this machine.
class GamePathCandidate {
  const GamePathCandidate(this.path, this.origin);

  final String path;

  /// Where the hit came from, shown in the dialog: Steam, Kyber prefix, game
  /// folder. It tells the user why the path looks unusual.
  final String origin;
}

const String _kExeName = 'starwarsbattlefrontii.exe';

/// MAXIMA-LINUX-PORT-MOD: the install check in Maxima is registry based, so a
/// Lutris copy, an EA App install in another prefix or a Steam library outside
/// the default path stays invisible. This looks for the executable in the
/// layouts that occur in practice: it probes known places first and then walks
/// `~/Games` and `~/.wine` with a fixed depth and a file budget, so a large
/// prefix cannot turn this into a home directory scan.
Future<List<GamePathCandidate>> scanForBattlefront({String? home}) async {
  final homeDir = home ?? Platform.environment['HOME'];
  if (homeDir == null) return const [];

  final found = <String, GamePathCandidate>{};

  void add(String path, String origin) {
    if (found.containsKey(path)) return;
    if (!File(path).existsSync()) return;
    found[path] = GamePathCandidate(path, origin);
  }

  for (final vdf in [
    p.join(homeDir, '.steam/steam/steamapps/libraryfolders.vdf'),
    p.join(homeDir, '.local/share/Steam/steamapps/libraryfolders.vdf'),
  ]) {
    final file = File(vdf);
    if (!file.existsSync()) continue;
    try {
      for (final line in file.readAsLinesSync()) {
        final match = RegExp(r'"path"\s+"([^"]+)"').firstMatch(line);
        if (match == null) continue;
        add(
          p.join(
            match.group(1)!,
            'steamapps/common/STAR WARS Battlefront II/$_kExeName',
          ),
          'Steam library',
        );
        _probeSteamShortcuts(
          p.join(match.group(1)!, 'steamapps/compatdata'),
          add,
        );
      }
    } on FileSystemException {
      // Unreadable library file, try the next one.
    }
  }

  final wineDir = Directory(p.join(homeDir, '.local/share/maxima/wine'));
  if (wineDir.existsSync()) {
    try {
      for (final entry in wineDir.listSync()) {
        if (entry is! Directory) continue;
        if (!p.basename(entry.path).startsWith('prefix')) continue;
        _addEaGamesExe(entry.path, 'Kyber prefix', add);
      }
    } on FileSystemException {
      // Prefix folder vanished or is not readable.
    }
  }

  for (final path in [
    p.join(homeDir, 'Games/STAR WARS Battlefront II/$_kExeName'),
    p.join(
      homeDir,
      '.wine/drive_c/Program Files (x86)/EA Games/STAR WARS Battlefront II/'
          '$_kExeName',
    ),
  ]) {
    add(path, 'Game folder');
  }

  final budget = _ScanBudget(30000);
  for (final root in [p.join(homeDir, 'Games'), p.join(homeDir, '.wine/drive_c')]) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    await _walk(dir, 7, budget, (file) {
      add(file.path, 'Game folder');
    });
  }

  return found.values.toList();
}

void _probeSteamShortcuts(
  String compatdata,
  void Function(String, String) add,
) {
  final dir = Directory(compatdata);
  if (!dir.existsSync()) return;
  try {
    for (final entry in dir.listSync()) {
      if (entry is Directory) {
        _addEaGamesExe(p.join(entry.path, 'pfx'), 'Steam shortcut', add);
      }
    }
  } on FileSystemException {
    return;
  }
}

void _addEaGamesExe(
  String prefix,
  String origin,
  void Function(String, String) add,
) {
  for (final programFiles in ['Program Files', 'Program Files (x86)']) {
    add(
      p.join(
        prefix,
        'drive_c',
        programFiles,
        'EA Games',
        'STAR WARS Battlefront II',
        _kExeName,
      ),
      origin,
    );
  }
}

class _ScanBudget {
  _ScanBudget(this.left);

  int left;
}

Future<void> _walk(
  Directory dir,
  int depth,
  _ScanBudget budget,
  void Function(File) onHit,
) async {
  if (depth == 0 || budget.left <= 0) return;
  try {
    await for (final entity in dir.list(followLinks: false)) {
      if (budget.left <= 0) return;
      budget.left--;
      if (entity is File) {
        if (p.basename(entity.path).toLowerCase() == _kExeName) onHit(entity);
      } else if (entity is Directory) {
        await _walk(entity, depth - 1, budget, onHit);
      }
    }
  } on FileSystemException {
    // Unreadable folder, keep walking the rest.
  }
}
