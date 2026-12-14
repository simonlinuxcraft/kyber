// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 simonlinuxcraft

import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/material.dart' as mt;
import 'package:flutter/services.dart';
import 'package:kyber_launcher/core/config/colors.dart';
import 'package:kyber_launcher/core/services/app_settings.dart';
import 'package:kyber_launcher/core/services/linux_status.dart';
import 'package:kyber_launcher/core/services/notification_service.dart';
import 'package:kyber_launcher/core/utils/custom_logger.dart';
import 'package:kyber_launcher/core/utils/host_environment.dart';
import 'package:kyber_launcher/features/bug_report/bug_report_text.dart';
import 'package:kyber_launcher/features/bug_report/github_issues.dart';
import 'package:kyber_launcher/gen/fonts.gen.dart';
import 'package:kyber_launcher/shared/ui/ui.dart';

const _areas = {
  'JOINING': 'Joining a server',
  'GAME START': 'Game does not start',
  'HOSTING': 'Hosting a server',
  'LOGIN': 'Login',
  'MODS': 'Mods',
  'OTHER': 'Other',
};

const _font = FontFamily.battlefrontUI;
const _label = TextStyle(fontFamily: _font, fontSize: 16, color: kGrayColor);
const _text = TextStyle(fontFamily: _font, fontSize: 16, color: kWhiteColor);

class BugReportPage extends StatefulWidget {
  const BugReportPage({super.key});

  @override
  State<BugReportPage> createState() => _BugReportPageState();
}

class _BugReportPageState extends State<BugReportPage> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  String _area = _areas.keys.first;
  late final Map<String, String> _system = linuxStatus();
  late final Map<String, File> _logs = CustomLogger.linuxReportLogs();
  late final Map<String, bool> _included = {
    'System info': true,
    for (final k in _logs.keys) k: true,
  };

  DeviceCode? _code;
  int _attempt = 0;
  int _run = 0;
  bool _sending = false;
  String? _sentUrl;

  @override
  void dispose() {
    _attempt++;
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<bool> _signIn() async {
    final attempt = ++_attempt;
    bool current() => mounted && attempt == _attempt;
    try {
      final code = await GitHubIssues.startLogin();
      if (!current()) return false;
      setState(() => _code = code);
      final ok = await GitHubIssues.waitForLogin(code, () => !current());
      if (current()) setState(() => _code = null);
      return ok && current();
    } on Object catch (e) {
      if (current()) {
        setState(() => _code = null);
        NotificationService.error(message: _message(e));
      }
      return false;
    }
  }

  void _cancelSignIn() => setState(() {
    _attempt++;
    _run++;
    _code = null;
    _sending = false;
  });

  bool _filledIn() {
    if (_title.text.trim().isNotEmpty && _description.text.trim().isNotEmpty) {
      return true;
    }
    NotificationService.error(message: 'Add a title and a description.');
    return false;
  }

  Future<(String, String)> _report() async {
    final title = '[Launcher] ${CustomLogger.redact(_title.text.trim())}';
    final logs = {
      for (final MapEntry(:key, :value) in _logs.entries)
        if (_included[key]!)
          key: CustomLogger.redact(
            await CustomLogger.readTail(value),
          ),
    };
    final body = bugReportBody(
      category: _areas[_area]!,
      description: CustomLogger.redact(_description.text),
      system: _included['System info']!
          ? {..._system, 'Debug logs': _debugState()}
          : {},
      logs: logs,
    );
    return (title.length > 250 ? title.substring(0, 250) : title, body);
  }

  Future<void> _copy() async {
    if (!_filledIn()) return;
    try {
      final (title, body) = await _report();
      await Clipboard.setData(ClipboardData(text: '# $title\n\n$body'));
      NotificationService.success(
        message: 'Report copied. Paste it where you ask for help.',
      );
    } on Object catch (e) {
      NotificationService.error(message: 'Could not copy the report: $e');
    }
  }

  Future<void> _send() async {
    if (!_filledIn()) return;
    final run = ++_run;
    bool current() => mounted && run == _run;
    setState(() => _sending = true);
    try {
      if (!GitHubIssues.signedIn && !await _signIn()) return;
      if (!current()) return;
      final (title, body) = await _report();
      String url;
      try {
        url = await GitHubIssues.createIssue(title, body);
      } on GitHubSignedOut {
        if (!current() || !await _signIn() || !current()) return;
        url = await GitHubIssues.createIssue(title, body);
      }
      if (current()) setState(() => _sentUrl = url);
    } on Object catch (e) {
      if (current()) NotificationService.error(message: _message(e));
    } finally {
      if (current()) setState(() => _sending = false);
    }
  }

  String _message(Object e) => e is GitHubException
      ? e.message
      : 'Something went wrong while sending: $e';

  String _debugState() {
    final d = Preferences.debug;
    return 'launcher ${d.frbDebugLogs ? 'on' : 'off'}, '
        'module ${d.moduleDebugLogs ? 'on' : 'off'}';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 20, 40, 30),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: BackgroundBlur(
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .35),
              border: Border.all(color: decoColor, width: 2),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 14,
                        child: _column(
                          title: _sentUrl == null
                              ? 'BUG REPORT'
                              : 'REPORT SENT',
                          subtitle:
                              'PROBLEMS WITH THE LINUX BUILD, '
                              'SENT TO ITS GITHUB PAGE.',
                          active: true,
                          child: _sentUrl == null ? _form() : _sent(),
                        ),
                      ),
                      const VCardSection(),
                      Expanded(
                        flex: 10,
                        child: _column(
                          title: _code == null ? 'ATTACHED' : 'SIGN IN: GITHUB',
                          subtitle: _code == null
                              ? 'TOKENS, ACCOUNT IDS AND YOUR PATHS ARE REMOVED.'
                              : 'ONE TIME, THEN THE REPORT IS SENT.',
                          child: _code == null
                              ? _attachments()
                              : _codeBox(_code!),
                        ),
                      ),
                    ],
                  ),
                ),
                const CardSection(),
                _footer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _column({
    required String title,
    required String subtitle,
    required Widget child,
    bool active = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        height: 82,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontFamily: _font,
                fontSize: 28,
                color: active ? kActiveColor : null,
              ),
            ),
            Text(
              subtitle,
              style: TextStyle(
                fontFamily: _font,
                fontSize: 17,
                color: active ? null : kGrayColor,
              ),
            ),
          ],
        ),
      ),
      const CardSection(),
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: child,
        ),
      ),
    ],
  );

  Widget _form() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('AREA', style: _label),
      const SizedBox(height: 8),
      Row(
        spacing: 8,
        children: [
          for (final a in _areas.keys)
            Expanded(
              child: a == _area
                  ? KyberButton.highlight(
                      text: a,
                      fontSize: 14,
                      onPressed: () {},
                    )
                  : KyberButton(
                      text: a,
                      fontSize: 14,
                      onPressed: () => setState(() => _area = a),
                    ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      const Text('TITLE', style: _label),
      const SizedBox(height: 8),
      _field(_title, 'Short summary', lines: 1),
      const SizedBox(height: 12),
      const Text('WHAT HAPPENED?', style: _label),
      const SizedBox(height: 8),
      _field(
        _description,
        'What did you do, what did you expect, what happened instead',
        lines: 4,
      ),
      if (!Preferences.debug.frbDebugLogs ||
          !Preferences.debug.moduleDebugLogs) ...[
        const SizedBox(height: 10),
        Row(
          spacing: 10,
          children: [
            Icon(FluentIcons.warning, color: kActiveColor, size: 16),
            Expanded(
              child: Text(
                'DEBUG LOGS ARE OFF. TURN THEM ON AND REPRODUCE THE '
                'PROBLEM ONCE.',
                style: _text.copyWith(color: kActiveColor, fontSize: 15),
              ),
            ),
            KyberButton(
              text: 'TURN ON',
              onPressed: () => setState(() {
                Preferences.debug.frbDebugLogs = true;
                Preferences.debug.moduleDebugLogs = true;
              }),
            ),
          ],
        ),
      ],
    ],
  );

  Widget _attachments() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final key in _included.keys)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Checkbox(
            checked: _included[key],
            onChanged: (v) => setState(() => _included[key] = v ?? false),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(key.toUpperCase(), style: _text),
                Text(_detail(key), style: _label.copyWith(fontSize: 14)),
              ],
            ),
          ),
        ),
      Text(
        'ALWAYS PRESS SAVE ZIP AND ATTACH THE ZIP, ALSO WHEN YOU SEND THE '
        'REPORT TO GITHUB. THE REPORT TEXT ONLY HOLDS THE END OF EACH LOG.',
        style: _text.copyWith(color: kActiveColor, fontSize: 15),
      ),
      const SizedBox(height: 10),
      if (GitHubIssues.signedIn)
        Row(
          children: [
            Expanded(
              child: Text(
                'GITHUB: ${(GitHubIssues.login ?? 'signed in').toUpperCase()}',
                style: _label,
              ),
            ),
            KyberButton(
              text: 'SIGN OUT',
              onPressed: () async {
                await GitHubIssues.signOut();
                if (mounted) setState(() {});
              },
            ),
          ],
        )
      else
        Text(
          'ON FIRST SEND YOU SIGN IN TO GITHUB ONCE, WITH A CODE ON '
          'YOUR PHONE OR ANY BROWSER. NO GITHUB ACCOUNT? COPY REPORT PUTS '
          'THE SAME TEXT ON THE CLIPBOARD TO PASTE WHERE YOU ASK FOR HELP.',
          style: _label.copyWith(fontSize: 14),
        ),
    ],
  );

  String _detail(String key) => switch (key) {
    'System info' => '${_system['System']}, ${_system['Proton']}',
    'Launcher log' => 'Last launcher session',
    'Game start log' => 'Proton output of the last game start',
    'PID lookup diag' => 'Wine processes when the game was not found',
    _ => _logs[key]?.uri.pathSegments.last ?? '',
  };

  Widget _codeBox(DeviceCode code) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 14,
    children: [
      Text(
        'OPEN ${code.verificationUri.replaceFirst('https://', '').toUpperCase()} '
        'ON YOUR PHONE OR ANY BROWSER AND ENTER:',
        style: _text,
      ),
      SelectableText(
        code.userCode,
        style: TextStyle(
          fontFamily: _font,
          fontSize: 40,
          letterSpacing: 6,
          color: kActiveColor,
        ),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          KyberButton(
            text: 'COPY CODE',
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: code.userCode)),
          ),
          KyberButton(
            text: 'OPEN BROWSER',
            onPressed: () => openUrlExternal(code.verificationUri),
          ),
          KyberButton(text: 'CANCEL', onPressed: _cancelSignIn),
        ],
      ),
      const Row(
        spacing: 10,
        children: [
          SizedBox(width: 16, height: 16, child: ProgressRing()),
          Text('WAITING FOR CONFIRMATION', style: _label),
        ],
      ),
    ],
  );

  Widget _sent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 16,
    children: [
      const Text(
        'THANKS. PLEASE KEEP AN EYE ON THE REPORT: QUESTIONS, FIXES AND '
        'UPDATES ARE POSTED THERE, AND GITHUB NOTIFIES YOU WHEN SOMEONE '
        'REPLIES. PLEASE ADD THE ZIP FROM SAVE ZIP ON THE REPORT PAGE NOW, '
        'SCREENSHOTS HELP TOO.',
        style: _text,
      ),
      Wrap(
        spacing: 8,
        children: [
          KyberButton.highlight(
            text: 'OPEN REPORT',
            onPressed: () => openUrlExternal(_sentUrl!),
          ),
          KyberButton(
            text: 'NEW REPORT',
            onPressed: () => setState(() {
              _sentUrl = null;
              _title.clear();
              _description.clear();
            }),
          ),
        ],
      ),
    ],
  );

  Widget _footer() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: 10,
      children: [
        KyberButton(
          text: 'SAVE ZIP',
          onPressed: CustomLogger.requestLogExport,
        ),
        KyberButton(text: 'COPY REPORT', onPressed: _copy),
        KyberButton.highlight(
          text: _sending ? 'SENDING...' : 'SEND REPORT',
          onPressed: _sending || _sentUrl != null ? null : _send,
        ),
      ],
    ),
  );

  Widget _field(TextEditingController c, String hint, {required int lines}) =>
      mt.TextField(
        controller: c,
        minLines: lines,
        maxLines: lines == 1 ? 1 : 12,
        style: _text,
        decoration: mt.InputDecoration(
          hintText: hint.toUpperCase(),
          hintStyle: _label,
          isDense: true,
          filled: true,
          fillColor: Colors.black.withValues(alpha: .6),
          contentPadding: const EdgeInsets.all(12),
          enabledBorder: const mt.OutlineInputBorder(
            borderRadius: BorderRadius.zero,
            borderSide: BorderSide(color: decoColor, width: 2),
          ),
          focusedBorder: mt.OutlineInputBorder(
            borderRadius: BorderRadius.zero,
            borderSide: BorderSide(color: kActiveColor, width: 2),
          ),
        ),
      );
}
