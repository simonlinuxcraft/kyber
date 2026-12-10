// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 simonlinuxcraft

import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:kyber_launcher/core/config/colors.dart';
import 'package:kyber_launcher/core/services/app_settings.dart';
import 'package:kyber_launcher/features/settings/data/whats_new_highlights.dart';
import 'package:kyber_launcher/features/settings/screens/settings_list.dart';
import 'package:kyber_launcher/gen/fonts.gen.dart';
import 'package:kyber_launcher/main.dart';
import 'package:kyber_launcher/shared/ui/buttons/button.dart';
import 'package:kyber_launcher/shared/ui/dialog/kyber_dialog.dart';
import 'package:kyber_launcher/shared/ui/elements/list/kyber_list.dart';

/// Shows this build's highlights once after an update. A fresh install has
/// nothing to compare against and only records the version.
Future<void> showWhatsNew(BuildContext context) async {
  if (box.get('linuxPortVersion') == kLinuxPortVersion) return;
  final updated = Preferences.general.currentVersion != null;
  await box.put('linuxPortVersion', kLinuxPortVersion);
  if (!updated || !context.mounted) return;

  final highlights = whatsNewHighlights[kLinuxPortVersion];
  final section = highlights == null
      ? _changelogSection(kLinuxPortVersion)
      : null;
  if (highlights == null && section == null) return;
  await showKyberDialog(
    context: context,
    builder: (_) => WhatsNewDialog(section: section),
  );
}

// AppImage, tar.gz and the bin package keep the docs next to the binary, the
// AUR package under /usr/share.
List<String>? _changelogSection(String version) {
  final exeDir = File(Platform.resolvedExecutable).parent.path;
  for (final path in [
    '$exeDir/../share/doc/kyber-linux/CHANGELOG.md',
    '/usr/share/doc/kyber-linux/CHANGELOG.md',
  ]) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final lines = file.readAsLinesSync();
    final start = lines.indexWhere((l) => l.startsWith('## [$version]'));
    if (start < 0) return null;
    final end = lines.indexWhere((l) => l.startsWith('## ['), start + 1);
    return lines.sublist(start + 1, end < 0 ? lines.length : end);
  }
  return null;
}

class WhatsNewDialog extends StatelessWidget {
  const WhatsNewDialog({this.section, super.key});

  /// The build's CHANGELOG lines. Only used when the version has no curated
  /// highlights in [whatsNewHighlights].
  final List<String>? section;

  @override
  Widget build(BuildContext context) {
    final highlights = whatsNewHighlights[kLinuxPortVersion];
    final blocks = section == null
        ? const <String>[]
        : _changelogBlocks(section!);
    return KyberContentDialog(
      // Same width as the other dialogs. The five entries need 700 px of
      // height at this width; with less they still scroll (the fallback below).
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 700),
      title: Text("What's new in $kLinuxPortVersion".toUpperCase()),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (highlights != null)
              _HighlightList(highlights)
            else
              for (final block in blocks) _ChangelogBlock(block),
          ],
        ),
      ),
      actions: [
        KyberButton(
          text: 'Close',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  // The file wraps bullets at 76 columns, joined back into one line each.
  static List<String> _changelogBlocks(List<String> lines) {
    final blocks = <String>[];
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      if (line.startsWith('  ') && blocks.isNotEmpty) {
        blocks.last = '${blocks.last} ${line.trim()}';
      } else {
        blocks.add(line.trim());
      }
    }
    return blocks.map((b) => b.replaceAll('`', '')).toList();
  }
}

/// The release's highlights as the launcher's own list: one bordered block
/// with a divider between the entries, no card background.
class _HighlightList extends StatelessWidget {
  const _HighlightList(this.highlights);

  final List<WhatsNewHighlight> highlights;

  @override
  Widget build(BuildContext context) {
    return KyberList(
      itemCount: highlights.length,
      activeIndex: -1,
      shrinkWrap: true,
      blur: false,
      colorOpacity: 0,
      itemPadding: EdgeInsets.zero,
      itemBuilder: (context, index) => _HighlightEntry(highlights[index]),
    );
  }
}

/// One "what changed" entry: icon, short headline, one or two sentences.
class _HighlightEntry extends StatelessWidget {
  const _HighlightEntry(this.highlight);

  final WhatsNewHighlight highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(highlight.icon, size: 20, color: kActiveColor),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  highlight.title,
                  style: const TextStyle(
                    fontFamily: FontFamily.battlefrontUI,
                    fontSize: 18,
                    height: 1.15,
                    color: kWhiteColor,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  highlight.body,
                  style: const TextStyle(
                    fontFamily: FontFamily.battlefrontUI,
                    fontSize: 16,
                    height: 1.3,
                    color: kInactiveColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Fallback line for a version without curated highlights.
class _ChangelogBlock extends StatelessWidget {
  const _ChangelogBlock(this.block);

  final String block;

  @override
  Widget build(BuildContext context) {
    if (block.startsWith('### ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 8),
        child: Text(
          block.substring(4).toUpperCase(),
          style: TextStyle(
            fontFamily: FontFamily.battlefrontUI,
            fontSize: 14,
            height: 1,
            color: kActiveColor,
          ),
        ),
      );
    }
    final text = block.startsWith('- ') ? block.substring(2) : block;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, right: 10),
            child: Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: kActiveColor,
                shape: BoxShape.circle,
              ),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontFamily: FontFamily.battlefrontUI,
                fontSize: 16,
                height: 1.3,
                color: kInactiveColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
