import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kyber_launcher/core/utils/custom_logger.dart';
import 'package:kyber_launcher/features/bug_report/bug_report_text.dart';

void main() {
  test('body stays under the GitHub limit with huge logs', () {
    final big = List.filled(200000, 'line of log output').join('\n');
    final body = bugReportBody(
      category: 'Joining a server',
      description: 'hangs',
      system: {'Launcher': '7.0.5-beta10, AppImage'},
      logs: {
        'Launcher log': big,
        'Game start log': big,
        'Kyber game log': 'short\n[KYBER] [error] [Client] lost connection',
      },
    );
    expect(body.length, lessThan(65536));
    expect(body, contains('<b>Launcher log</b>, last part'));
    expect(body, contains('short'));
    expect(body, contains('### Errors and warnings'));
    expect(body, contains('[Kyber game log] [KYBER] [error]'));
  });

  test('redact removes tokens and the home path', () {
    final home = Platform.environment['HOME']!;
    final user = home.split('/').last;
    final out = CustomLogger.redact(
      'access_token=abc123&x $home/.local/share Z:\\home\\$user\\x '
      '/home/${user}2/keep',
    );
    expect(out, isNot(contains('abc123')));
    expect(out, contains('~/.local/share'));
    expect(out, contains('Z:~\\x'));
    expect(out, contains('/home/${user}2/keep'));

    final ids = CustomLogger.redact(
      '/media/$user/Games PersonaId="1234567" "psd":"1034017992" '
      'version="1.0.0"',
    );
    expect(ids, contains('/media/user/Games'));
    expect(ids, isNot(contains('1234567')));
    expect(ids, isNot(contains('1034017992')));
    expect(ids, contains('1.0.0'));

    final more = CustomLogger.redact(
      '{"access_token": "opaque1", "refresh_token":"opaque2"} '
      'Authorization: Bearer opaque3 qrc:///x?code=opaque4&y '
      'ghu_abcdefghijklmnopqrstuvwxyz user_id=7654321 NUCLEUSID: 9876543 '
      'sip:x.abc!me@mtu1xp.vivox.com lodash@4.17.21 '
      'nxm://swbf2/mods/1/files/2?key=opaque5&expires=1 '
      'ghr_abcdefghijklmnopqrstuvwxyz0123 '
      'Z:\\\\home\\\\$user\\\\y',
    );
    for (final secret in [
      'opaque1',
      'opaque2',
      'opaque3',
      'opaque4',
      'opaque5',
      'ghr_abc',
      'ghu_abc',
      '7654321',
      '9876543',
      'vivox.com',
    ]) {
      expect(more, isNot(contains(secret)), reason: secret);
    }
    expect(more, contains('lodash@4.17.21'));
    expect(more, contains('Z:~'));
  });

  test('redact removes EA names and ids, also in later logs', () {
    final launcher = CustomLogger.redact(
      'Logged in as Tester01 (1000111222333) '
      '{"id":"1000444555666","pd":"1000444555666","displayName":"Friend02",'
      '"uniqueName":"Friend02","nickname":"Anna"} '
      'Persona="Tester01" avatars/1000111222333_208x208.jpg '
      '"displayName":"Battlefield™ 1"',
    );
    for (final value in [
      'Tester01',
      '1000111222333',
      '1000444555666',
      'Friend02',
      'Anna',
    ]) {
      expect(launcher, isNot(contains(value)), reason: value);
    }
    expect(launcher, contains('Battlefield™ 1'));

    final game = CustomLogger.redact(
      "authenticated as 1870000001 Tester01 0, Tester01x, Anna's",
    );
    expect(game, isNot(contains('1870000001')));
    expect(game, contains('Tester01x'));
    expect(game, isNot(contains('Anna')));
  });

  test('redact keeps log words that are also nicknames', () {
    final out = CustomLogger.redact(
      '{"pd":"1000777888999","nickname":"Kyber"} '
      '{"uniqueName":"error"} '
      '[KYBER] [error] Kyber server list loaded',
    );
    expect(out, isNot(contains('1000777888999')));
    expect(out, contains('[KYBER] [error] Kyber server list loaded'));
  });

  test('worst case still fits and logs cannot break out of their block', () {
    final noisy = List.generate(
      50000,
      (i) => '[2026-11-28] SEVERE - [x] - ${'`' * 7} line $i ${'y' * 900}',
    ).join('\n');
    final body = bugReportBody(
      category: 'Other',
      description: 'd' * 100000,
      system: {'Launcher': 'x'},
      logs: {'Launcher log': noisy, 'Game start log': noisy, 'Kyber': noisy},
    );
    expect(body.length, lessThan(65536));
    expect(body, contains('````````text'));
    expect('[Kyber]'.allMatches(body).length, greaterThanOrEqualTo(5));
    expect('[Launcher log]'.allMatches(body).length, greaterThanOrEqualTo(5));
  });

  test('runtime noise stays out of the errors block', () {
    final log = [
      "ERROR: ld.so: object 'libgamemodeauto.so.0' from LD_PRELOAD cannot "
          'be preloaded (cannot open shared object file): ignored.',
      "ERROR: ld.so: object '/tmp/pressure-vessel-libs-voZUgf/\${LIB}/"
          'libgamemodeauto.so.0\' from LD_PRELOAD cannot be preloaded: ignored.',
      'gamemodeauto: dlopen failed - libgamemode.so: cannot open shared object',
      'ProtonFixes[170561] WARN: Game title not found in CSV',
      'ProtonFixes[170561] WARN: Section "nvsl_files" not found in "/p/pfx"',
      'radv is not a conformant Vulkan implementation, testing use only.',
      'Proton: Error: unable to use parent for game drive, path /media/user',
      '[2026-12-11 13:15:10] SEVERE - [root] - Failed to start game: Steam is '
          'not running.',
    ].join('\n');

    final body = bugReportBody(
      category: 'Other',
      description: 'x',
      system: {'Launcher': 'x'},
      logs: {'Launcher log': log},
    );
    final block = body.substring(
      body.indexOf('### Errors and warnings'),
      body.indexOf('### Logs'),
    );

    expect(block, contains('Failed to start game: Steam is not running.'));
    for (final noise in [
      'libgamemodeauto',
      'dlopen failed',
      'Game title not found in CSV',
      'nvsl_files',
      'radv is not a conformant',
      'unable to use parent for game drive',
    ]) {
      expect(block, isNot(contains(noise)), reason: noise);
    }
  });
}
