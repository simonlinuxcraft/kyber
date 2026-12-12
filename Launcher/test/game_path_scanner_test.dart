// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 simonlinuxcraft

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kyber_launcher/features/maxima/services/game_path_scanner.dart';
import 'package:path/path.dart' as p;

const String _exe = 'starwarsbattlefrontii.exe';

/// Builds `<home>/<parts>/starwarsbattlefrontii.exe` and returns that home.
Directory homeWith(List<String> parts) {
  final home = Directory.systemTemp.createTempSync('game-scan-');
  addTearDown(() => home.deleteSync(recursive: true));
  final exe = File(p.joinAll([home.path, ...parts, _exe]));
  exe.parent.createSync(recursive: true);
  exe.createSync();
  return home;
}

void main() {
  test('finds a Lutris style prefix under Games', () async {
    final home = homeWith([
      'Games',
      'battlefront',
      'drive_c',
      'Program Files',
      'EA Games',
      'STAR WARS Battlefront II',
    ]);

    final hits = await scanForBattlefront(home: home.path);

    expect(hits, hasLength(1));
    expect(hits.single.origin, 'Game folder');
    expect(hits.single.path, endsWith(_exe));
    expect(hits.single.path, contains('Games/battlefront/drive_c'));
  });

  test('finds the game in a Kyber prefix', () async {
    final home = homeWith([
      '.local',
      'share',
      'maxima',
      'wine',
      'prefix-standalone',
      'drive_c',
      'Program Files (x86)',
      'EA Games',
      'STAR WARS Battlefront II',
    ]);

    final hits = await scanForBattlefront(home: home.path);

    expect(hits, hasLength(1));
    expect(hits.single.origin, 'Kyber prefix');
  });

  test('reads a Steam library from libraryfolders.vdf', () async {
    final home = Directory.systemTemp.createTempSync('game-scan-');
    addTearDown(() => home.deleteSync(recursive: true));

    final library = Directory(p.join(home.path, 'steamlib'))..createSync();
    final exe = File(
      p.joinAll([
        library.path,
        'steamapps',
        'common',
        'STAR WARS Battlefront II',
        _exe,
      ]),
    );
    exe.parent.createSync(recursive: true);
    exe.createSync();

    final vdf = File(
      p.join(home.path, '.steam/steam/steamapps/libraryfolders.vdf'),
    );
    vdf.parent.createSync(recursive: true);
    vdf.writeAsStringSync(
      '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"${library.path}"\n'
      '\t}\n}\n',
    );

    final hits = await scanForBattlefront(home: home.path);

    expect(hits, hasLength(1));
    expect(hits.single.origin, 'Steam library');
    expect(hits.single.path, exe.path);
  });

  test('finds an EA App added to Steam as a non-Steam game', () async {
    final home = homeWith([
      'steamlib',
      'steamapps',
      'compatdata',
      '2624056354',
      'pfx',
      'drive_c',
      'Program Files',
      'EA Games',
      'STAR WARS Battlefront II',
    ]);
    final vdf = File(
      p.join(home.path, '.local/share/Steam/steamapps/libraryfolders.vdf'),
    );
    vdf.parent.createSync(recursive: true);
    vdf.writeAsStringSync('\t\t"path"\t\t"${p.join(home.path, 'steamlib')}"\n');

    final hits = await scanForBattlefront(home: home.path);

    expect(hits, hasLength(1));
    expect(hits.single.origin, 'Steam shortcut');
  });

  test('returns nothing for a home without the game', () async {
    final home = Directory.systemTemp.createTempSync('game-scan-');
    addTearDown(() => home.deleteSync(recursive: true));

    expect(await scanForBattlefront(home: home.path), isEmpty);
  });
}
