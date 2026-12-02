import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_selector/file_selector.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:kyber_launcher/core/services/app_settings.dart';
import 'package:kyber_launcher/core/services/notification_service.dart';
import 'package:kyber_launcher/features/plugin_manager/plugins/bsm_linux_host.dart';
import 'package:kyber_launcher/gen/rust/api/maxima.dart' as mx;
import 'package:kyber_launcher/main.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

class CustomLogger {
  static late File _logFile;

  static void initialize({bool isIsolate = false}) {
    _logFile = File(join(applicationDocumentsDirectory, 'log.txt'));
    if (!isIsolate) {
      _createLogFile();
    }

    Logger.root.level = Level.INFO;
    Logger.root.onRecord.listen(
      (record) async {
        final loggerName = record.loggerName.isEmpty
            ? 'root'
            : record.loggerName;

        final errorMessage = record.error != null
            ? ' - ${record.error}${record.stackTrace != null ? ' \n\nStackTrace:\n${record.stackTrace}' : ''}'
            : '';
        final message =
            '${record.level.name} - [$loggerName] - ${record.message}$errorMessage';

        if (kDebugMode) {
          print(message);
        }

        if (!isIsolate) {
          _logToFile(
            "[${DateTime.now().toString().split('.').first}] $message",
          );
        }
      },
    );

    FlutterError.onError = (details) {
      Logger.root.severe(
        'Uncaught exception: ${details.exception}\n${details.stack}',
      );
      Sentry.captureException(details.exception, stackTrace: details.stack);
    };
  }

  static void setupRustLogs() {
    final debugLogsEnabled = Preferences.debug.frbDebugLogs;
    if (debugLogsEnabled) {
      PlatformInAppWebViewController.debugLoggingSettings.enabled = true;
      PlatformInAppWebViewController.debugLoggingSettings.usePrint = true;
    }
    // Rust passes every level (flutter_logger_init! is at Debug); the Dart
    // filter was what dropped messages.
    Logger.root.level = Level.ALL;

    mx.setupLogStream().listen((event) {
      final Level level = switch (event.logLevel) {
        mx.Level.debug => .FINE,
        mx.Level.error => .SEVERE,
        mx.Level.info => .INFO,
        mx.Level.trace => .ALL,
        mx.Level.warn => .WARNING,
      };

      final loggerName = event.lbl.isEmpty ? 'root' : event.lbl;
      Logger(loggerName).log(level, event.msg);
    });
  }

  static Future<void> requestLogExport() async {
    final file = await getSaveLocation(
      suggestedName:
          'logs_${DateTime.now().toString().split('.').first.replaceAll(':', '-').replaceAll(' ', '_')}.zip',
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Zip-Archive',
          extensions: ['zip'],
        ),
      ],
    );

    if (file == null) {
      return;
    }

    try {
      await _export(file.path);
    } on Object catch (e) {
      NotificationService.error(message: 'Could not export the logs: $e');
    }
  }

  static Future<void> _export(String path) async {
    final documentsDirectory = await getApplicationDocumentsDirectory();

    final maximaLog = File(
      'C:/ProgramData/Maxima/Logs/MaximaBackgroundService.log',
    );
    final launcherLog = File(join(applicationDocumentsDirectory, 'log.txt'));

    // On Linux the game writes into the Wine prefix, as steamuser under Proton.
    final users = Directory(join(BsmLinuxHost.prefixDir, 'drive_c', 'users'));
    final prefixUsers = Platform.isLinux && users.existsSync()
        ? users.listSync().whereType<Directory>().map((u) => u.path).toList()
        : <String>[];
    final logDirs = Platform.isLinux
        ? [
            for (final u in prefixUsers)
              join(
                u,
                'AppData',
                'Roaming',
                'ArmchairDevelopers',
                'Kyber',
                'Logs',
              ),
          ]
        : ["${Platform.environment['APPDATA']}\\ArmchairDevelopers\\Kyber\\Logs"];
    final crashDumpDirs = Platform.isLinux
        ? [
            for (final u in prefixUsers)
              join(u, 'Documents', 'STAR WARS Battlefront II', 'CrashDumps'),
          ]
        : ['${documentsDirectory.path}\\STAR WARS Battlefront II\\CrashDumps'];

    final encoder = ZipFileEncoder()..create(path);

    if (maximaLog.existsSync()) {
      await _addRedacted(encoder, maximaLog, 'maxima-log.txt');
    }

    if (launcherLog.existsSync()) {
      await _addRedacted(encoder, launcherLog, 'launcher-log.txt');
    }

    final gameLogs = [
      _newest(logDirs, 'kyber_'),
      _newest(logDirs, 'kyber-server'),
    ];
    for (final log in gameLogs.nonNulls) {
      await _addRedacted(encoder, log, basename(log.path));
    }

    final crashDump = _newest(crashDumpDirs, '');
    if (crashDump != null) {
      await encoder.addFile(crashDump);
    }

    await encoder.close();
    NotificationService.showNotification(
      message:
          'Logs exported. Login tokens were removed from the logs, '
          'still share the file privately.',
      severity: InfoBarSeverity.success,
    );
  }

  static File? _newest(List<String> dirs, String prefix) {
    final files = [
      for (final dir in dirs.map(Directory.new).where((d) => d.existsSync()))
        ...dir.listSync().whereType<File>().where(
          (f) => basename(f.path).startsWith(prefix),
        ),
    ]..sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
    return files.lastOrNull;
  }

  // EA OAuth, license and Kyber join tokens (JWTs) end up in debug logs.
  static final _secrets = RegExp(
    '((?:access|refresh|id)_token=|"(?:access|refresh|id)_token" ?: ?"|'
    '''Denuvo Token: |RequestTicket="|License="|[Bb]earer |[?&](?:code|key)=)'''
    r'''[^&\s"'#]+|eyJ[\w-]+\.[\w-]+\.[\w-]+|gh[oprsu]_[A-Za-z0-9]{20,}''',
  );

  static final _accountIds = RegExp(
    r'((?:user_?id|persona_?id|nucleus_?id|psd)\W{1,4})\d{6,}',
    caseSensitive: false,
  );

  static final _emails = RegExp(
    r'[\w.%+-]+@[\w-]+(?:\.[\w-]+)*\.[A-Za-z]{2,}\b',
  );

  static RegExp? get _home {
    final home = Platform.environment['HOME'] ?? '';
    final user = basename(home);
    if (home.length < 2 || user.isEmpty) return null;
    return RegExp(
      '(?:${RegExp.escape(home)}|[/\\\\]+home[/\\\\]+${RegExp.escape(user)})'
      r'(?![\w.-])',
    );
  }

  static String redact(String text) {
    final redacted = text
        .replaceAllMapped(_secrets, (m) => '${m[1] ?? ''}<redacted>')
        .replaceAllMapped(_accountIds, (m) => '${m[1]}<redacted>')
        .replaceAll(_emails, '<email>');
    final home = _home;
    if (home == null) return redacted;
    final user = basename(Platform.environment['HOME']!);
    final named = redacted.replaceAll(home, '~');
    return user.length < 3
        ? named
        : named.replaceAll(
            RegExp('(?<=[/\\\\])${RegExp.escape(user)}(?=[/\\\\])'),
            'user',
          );
  }

  static Future<void> _addRedacted(
    ZipFileEncoder encoder,
    File file,
    String name,
  ) async {
    final text = redact(await readTail(file));
    encoder.addArchiveFile(ArchiveFile.string(name, text));
  }

  static const int _tailBytes = 8 << 20;

  static Future<String> readTail(File file) async {
    final raf = await file.open();
    try {
      final length = await raf.length();
      if (length > _tailBytes) await raf.setPosition(length - _tailBytes);
      return utf8.decode(await raf.read(_tailBytes), allowMalformed: true);
    } finally {
      await raf.close();
    }
  }

  static Map<String, File> linuxReportLogs() {
    final users = Directory(join(BsmLinuxHost.prefixDir, 'drive_c', 'users'));
    final logDirs = [
      if (users.existsSync())
        for (final u in users.listSync().whereType<Directory>())
          join(
            u.path,
            'AppData',
            'Roaming',
            'ArmchairDevelopers',
            'Kyber',
            'Logs',
          ),
    ];
    final candidates = {
      'Launcher log': File(join(applicationDocumentsDirectory, 'log.txt')),
      'Game start log': File(
        join(dirname(BsmLinuxHost.prefixDir), 'last-game-launch.log'),
      ),
      'Kyber game log': _newest(logDirs, 'kyber_'),
    };
    return {
      for (final MapEntry(:key, :value) in candidates.entries)
        if (value != null && value.existsSync()) key: value,
    };
  }

  static String getLogs() {
    return _logFile.readAsStringSync();
  }

  static void _logToFile(String message) {
    if (kDebugMode) {
      return;
    }

    try {
      _logFile.writeAsStringSync(
        '$message${Platform.lineTerminator}',
        mode: FileMode.writeOnlyAppend,
        flush: true,
      );
    } on FileSystemException catch (_) {}
  }

  static void clearLogFile() {
    _logFile.writeAsStringSync('');
  }

  static void _createLogFile() {
    if (!_logFile.existsSync()) {
      _logFile.createSync();
    }

    if (_logFile.lengthSync() > 1024 * 1024 * 5) {
      _logFile
        ..deleteSync()
        ..createSync();
    }
  }
}
