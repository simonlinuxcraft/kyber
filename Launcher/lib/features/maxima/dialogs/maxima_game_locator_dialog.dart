// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 simonlinuxcraft

import 'package:fluent_ui/fluent_ui.dart';
import 'package:kyber_launcher/core/config/colors.dart';
import 'package:kyber_launcher/core/routing/app_router.dart';
import 'package:kyber_launcher/core/services/app_settings.dart';
import 'package:kyber_launcher/core/services/notification_service.dart';
import 'package:kyber_launcher/features/maxima/dialogs/custom_game_path_dialog.dart';
import 'package:kyber_launcher/features/maxima/services/game_path_scanner.dart';
import 'package:kyber_launcher/gen/fonts.gen.dart';
import 'package:kyber_launcher/shared/ui/buttons/button.dart';
import 'package:kyber_launcher/shared/ui/dialog/kyber_dialog.dart';

const _kGameName = 'STAR WARS™ Battlefront™ II';

class MaximaGameLocatorDialog extends StatefulWidget {
  const MaximaGameLocatorDialog({super.key});

  @override
  State<MaximaGameLocatorDialog> createState() =>
      _MaximaGameLocatorDialogState();
}

class _MaximaGameLocatorDialogState extends State<MaximaGameLocatorDialog> {
  // MAXIMA-LINUX-PORT-MOD: start the scan when the dialog opens, so the answer
  // is usually there by the time the user has read the text.
  late final Future<List<GamePathCandidate>> _scan = scanForBattlefront();

  @override
  Widget build(BuildContext context) {
    return KyberContentDialog(
      title: const Text('GAME NOT FOUND'),
      constraints: const BoxConstraints(
        maxWidth: 620,
        maxHeight: 560,
      ),
      content: SingleChildScrollView(
        child: DefaultTextStyle(
          style: const TextStyle(
            color: kWhiteColor,
            fontFamily: FontFamily.battlefrontUI,
            fontSize: 16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('$_kGameName could not be located.'),
              const SizedBox(height: 16),
              const Text(
                'Kyber does not need Steam or the EA app running. It needs the '
                'folder that holds starwarsbattlefrontii.exe.',
              ),
              const SizedBox(height: 12),
              const Text(
                'If you have the game from Steam, please launch the game at '
                'least once without Kyber.',
              ),
              const SizedBox(height: 12),
              const Text(
                'If the game is installed in a custom location, you can '
                'set the game executable manually.',
              ),
              const SizedBox(height: 16),
              _Candidates(scan: _scan),
            ],
          ),
        ),
      ),
      actions: [
        KyberButton(
          onPressed: () async {
            Navigator.of(context).pop();
            await showKyberDialog(
              context: navigatorKey.currentContext!,
              builder: (_) => const CustomGamePathDialog(),
            );
          },
          text: 'SET GAME FOLDER',
        ),
        KyberButton(
          onPressed: () => Navigator.of(context).pop(),
          text: 'CLOSE',
        ),
      ],
    );
  }
}

/// Hits of [scanForBattlefront], offered as one button each. Picking one stores
/// the path the same way the custom path dialog does, so the next start uses it
/// without the user typing anything.
class _Candidates extends StatelessWidget {
  const _Candidates({required this.scan});

  final Future<List<GamePathCandidate>> scan;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<GamePathCandidate>>(
      future: scan,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Text('Looking for the game on this system...');
        }

        final hits = (snapshot.data ?? const <GamePathCandidate>[])
            .take(5)
            .toList();
        if (hits.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('FOUND ON THIS SYSTEM'),
            const SizedBox(height: 8),
            for (final hit in hits)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: KyberButton(
                  onPressed: () {
                    Preferences.general.customGamePath = hit.path;
                    Navigator.of(context).pop();
                    NotificationService.success(
                      message: 'Game path saved. Start the game again.',
                    );
                  },
                  text: '${hit.origin.toUpperCase()}: ${_short(hit.path)}',
                ),
              ),
          ],
        );
      },
    );
  }

  String _short(String path) =>
      path.length <= 72 ? path : '...${path.substring(path.length - 69)}';
}
