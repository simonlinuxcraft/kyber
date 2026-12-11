// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 simonlinuxcraft

const kMaxIssueBody = 60000;
const kMaxDescription = 20000;

final _problem = RegExp(
  r'\b(ERROR|SEVERE|WARNING|WARN|panic)\b|\[(error|warn|warning)\]',
);

final _severeLine = RegExp(r'\b(ERROR|SEVERE|panic)\b|\[error\]');

// MAXIMA-LINUX-PORT-MOD: lines that match the pattern but never explain a bug.
// They filled the block in real reports: Mesa's RADV notice on AMD, a missing
// libgamemode in the runtime (both the game's and ld.so's wording), proxy pings,
// the harmless Proton drive note and two ProtonFixes notes about BF2 not being
// in its title list.
const _noise = [
  'radv is not a conformant',
  'gamemodeauto: dlopen failed',
  'from LD_PRELOAD cannot be preloaded',
  'Game title not found in CSV',
  'Section "nvsl_files" not found',
  'Ping failed for',
  'unable to use parent for game drive',
];

String bugReportBody({
  required String category,
  required String description,
  required Map<String, String> system,
  required Map<String, String> logs,
}) {
  final text = description.trim();
  final head = StringBuffer()
    ..writeln('### What happened')
    ..writeln()
    ..writeln('**Area:** $category')
    ..writeln()
    ..writeln(
      text.length > kMaxDescription
          ? '${text.substring(0, kMaxDescription)} [...]'
          : text,
    )
    ..writeln();

  if (system.isNotEmpty) {
    head
      ..writeln('### System')
      ..writeln()
      ..writeln('<table>');
    for (final MapEntry(:key, :value) in system.entries) {
      head.writeln('<tr><td><b>$key</b></td><td>${_html(value)}</td></tr>');
    }
    head
      ..writeln('</table>')
      ..writeln();
  }

  final problems = [
    for (final MapEntry(:key, :value) in logs.entries)
      ..._problemsFor(key, value),
  ];
  if (problems.isNotEmpty) {
    final block = problems.join('\n').trimRight();
    final fence = _fence(block);
    head
      ..writeln('### Errors and warnings')
      ..writeln()
      ..writeln('Up to the last 5 of each log.')
      ..writeln()
      ..writeln('${fence}text')
      ..writeln(block)
      ..writeln(fence)
      ..writeln();
  }

  const footer =
      '\n---\n<sub>Sent from the Kyber Linux Port launcher. Known token '
      'formats, account IDs, mail addresses and the user name in paths were '
      'removed. The logs below are cut to fit into an issue, the zip from '
      'SAVE ZIP has them in full. Attach that zip when the report needs a '
      'closer look.</sub>\n';

  if (logs.isNotEmpty) {
    head
      ..writeln('### Logs')
      ..writeln();
  }
  final body = StringBuffer(head);
  final order = logs.entries.toList()
    ..sort((a, b) => a.value.length.compareTo(b.value.length));
  var budget = kMaxIssueBody - head.length - footer.length - 1200 * logs.length;
  final parts = <String, (String, bool)>{};
  for (final (i, MapEntry(:key, :value)) in order.indexed) {
    final part = _tail(value, budget ~/ (order.length - i));
    budget -= part.$1.length;
    parts[key] = part;
  }
  for (final key in logs.keys) {
    final (text, cut) = parts[key]!;
    final fence = _fence(text);
    body
      ..writeln(
        '<details><summary><b>$key</b>${cut ? ', last part' : ''}'
        '</summary>',
      )
      ..writeln()
      ..writeln('${fence}text')
      ..writeln(text)
      ..writeln(fence)
      ..writeln()
      ..writeln('</details>')
      ..writeln();
  }
  return (body..write(footer)).toString();
}

String _html(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

String _fence(String text) {
  final longest = RegExp('`+')
      .allMatches(text)
      .fold(0, (m, r) => r.end - r.start > m ? r.end - r.start : m);
  return '`' * (longest < 3 ? 4 : longest + 1);
}

(String, bool) _tail(String log, int budget) {
  final lines = log
      .split('\n')
      .where((l) => !l.contains('[debug]') && !l.contains(' FINE - '))
      .map((l) => l.length > 500 ? '${l.substring(0, 500)} [...]' : l)
      .toList();
  final kept = <String>[];
  var size = 0;
  for (final line in lines.reversed) {
    if (size + line.length + 1 > budget) break;
    kept.add(line);
    size += line.length + 1;
  }
  final cut = kept.length < lines.length;
  return (kept.reversed.join('\n').trimRight(), cut);
}

/// Picks up to five lines per log for the "Errors and warnings" block: severe
/// lines first, warnings fill the rest. Noise from [_noise] is dropped, which
/// keeps the block on what actually went wrong.
List<String> _problemsFor(String key, String log) {
  final severe = <String>[];
  final rest = <String>[];

  for (final line in log.split('\n')) {
    if (!_problem.hasMatch(line)) continue;
    if (_noise.any(line.contains)) continue;
    final shown = line.length > 300 ? '${line.substring(0, 300)} [...]' : line;
    (_severeLine.hasMatch(line) ? severe : rest).add('[$key] $shown');
  }

  final severeTaken = severe.length > 5
      ? severe.sublist(severe.length - 5)
      : severe;
  final room = 5 - severeTaken.length;
  final restTaken = rest.length > room
      ? rest.sublist(rest.length - room)
      : rest;
  return [...severeTaken, ...restTaken];
}
