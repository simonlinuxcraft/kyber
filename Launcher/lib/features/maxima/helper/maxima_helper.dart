import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';
import 'package:kyber/kyber.dart';
import 'package:kyber_collection/kyber_collection.dart';
import 'package:kyber_launcher/core/services/app_settings.dart';
import 'package:kyber_launcher/core/services/module_version_service.dart';
import 'package:kyber_launcher/core/services/notification_service.dart';
import 'package:kyber_launcher/core/services/windows_env.dart';
import 'package:kyber_launcher/features/frosty/dialogs/frosty_pack_selector_dialog.dart';
import 'package:kyber_launcher/features/game/dialogs/mod_limit_dialog.dart';
import 'package:kyber_launcher/features/kyber/services/kyber_grpc_service.dart';
import 'package:kyber_launcher/features/maxima/dialogs/maxima_start_game_dialog.dart';
import 'package:kyber_launcher/features/maxima/extensions/server_mod.dart';
import 'package:kyber_launcher/features/maxima/models/maxima_game_instance.dart';
import 'package:kyber_launcher/features/maxima/services/maxima_instance_service.dart';
import 'package:kyber_launcher/features/mod_collections/extensions/mod_collection_extension.dart';
import 'package:kyber_launcher/features/mods/services/mod_service.dart';
import 'package:kyber_launcher/gen/rust/api/maxima.dart' as maxima;
import 'package:kyber_launcher/injection_container.dart';
import 'package:kyber_launcher/shared/ui/dialog/kyber_dialog.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

class MaximaHelper {
  static final Logger _logger = Logger('maxima_helper');

  /// Deletes maxima's stored EA session. Upstream builds the path from
  /// %APPDATA%, which is null on Linux and macOS, so the logout and the
  /// expired-session recovery silently kept the old token.
  static bool deleteAuthFile() {
    final home = Platform.environment['HOME'] ?? '';
    final appdata = Platform.environment['APPDATA'] ?? '';
    final dataHome =
        Platform.environment['XDG_DATA_HOME'] ?? '$home/.local/share';
    final authPath = Platform.isLinux
        ? '$dataHome/maxima/auth.toml'
        : Platform.isMacOS
        ? '$home/Library/Application Support/maxima/auth.toml'
        : '$appdata\\ArmchairDevelopers\\Maxima\\data\\auth.toml';
    final file = File(authPath);
    if (!file.existsSync()) return false;
    try {
      file.deleteSync();
    } on FileSystemException catch (e) {
      _logger.warning('Could not delete $authPath: $e');
      return false;
    }
    return true;
  }

  static Future<void> requestGameLaunch(
    BuildContext context, {
    ModCollectionMetaData? modCollection,
    bool showCollectionSelector = true,
    InitializeRequest? initializeRequest,
  }) async {
    if (modCollection == null && showCollectionSelector) {
      modCollection = await showKyberDialog<ModCollectionMetaData?>(
        context: context,
        builder: (_) => const FrostyPackSelectorDialog(),
      );

      if (modCollection == null) {
        _logger.fine('User cancelled selection. Aborting requestGameLaunch');
        return;
      }
    }

    initializeRequest ??= InitializeRequest();
    if (modCollection != null) {
      if (modCollection.getLocalMods().contains(null)) {
        NotificationService.error(
          message:
              'Some mods in your collection are missing. Please check your mod collection.',
        );
        return;
      }

      final modPaths = modCollection.getModPaths();
      final preloadedMods = await sl
          .get<KyberGRPCService>()
          .launcherClient
          .getPreloadedMods(Empty());
      final modLimit = Preferences.general.enabledPreloadMods
          ? 1739 - preloadedMods.mods.length
          : 1739;
      if (modPaths.length >= modLimit) {
        _logger.warning('Mod limit reached: ${modPaths.length}');

        if (context.mounted) {
          await showKyberDialog(
            context: context,
            builder: (_) => const ModLimitDialog(),
          );
        }

        return;
      }

      initializeRequest.modData = ModData(
        basePath: ModService.getBasePath(),
        modPaths: modPaths,
        mods: modCollection
            .getLocalMods(onlyGameplay: true)
            .whereType<FrostyMod>()
            .map(ServerMod().fromFrostyMod)
            .toList(),
        explodedMods: modCollection
            .getLocalMods(
              onlyGameplay: true,
              expandCollections: true,
            )
            .whereType<FrostyMod>()
            .where((e) => !e.isCollection)
            .map(ServerMod().fromFrostyMod)
            .toList(),
      );
    }

    if (!context.mounted) {
      _logger.warning('Context is not mounted, aborting requestGameLaunch');
      return;
    }

    // final gameConfig = await ConfigParser.parseConfig();
    // if (gameConfig.enableDx12) {
    //   _logger.warning('Launching game with DirectX 12 enabled');
    //   NotificationService.warning(
    //     message:
    //     'DirectX 12 is enabled. This can cause instability and issues with Kyber.',
    //   );
    // }

    if (initializeRequest.startupCommands.isNotEmpty) {
      _logger.fine(
        'Starting game with startup commands: ${initializeRequest.startupCommands}',
      );
    }

    if (!context.mounted) {
      _logger.warning('Context is not mounted, aborting requestGameLaunch');
      return;
    }

    await showKyberDialog(
      context: context,
      builder: (_) => MaximaStartGameDialog(
        initializeRequest: initializeRequest,
        mods: modCollection?.getLocalMods().whereType<FrostyMod>().toList(),
      ),
    );
  }

  // MAXIMA-LINUX-PORT-MOD 2026-08-21: join tokens expire 15 minutes after Join,
  // and a Proton download plus cold start can use that up. A failed refresh
  // aborts, the server may already have dropped the old token.
  static Future<InitializeRequest?> withLiveJoinToken(
    InitializeRequest? request,
    Future<String?> Function()? refreshJoinToken,
  ) async {
    if (request == null || !request.hasJoinServer()) {
      return request;
    }

    String? fresh;
    try {
      fresh = await refreshJoinToken?.call();
    } on Object catch (e, stackTrace) {
      _logger.severe(
        'Join token refresh failed, aborting launch',
        e,
        stackTrace,
      );
      Error.throwWithStackTrace(
        JoinTokenRefreshException(e.toString()),
        stackTrace,
      );
    }

    if (fresh == null) {
      return request;
    }
    if (fresh.isEmpty) {
      throw const JoinTokenRefreshException('Server returned an empty token');
    }

    return request.deepCopy()..joinServer.joinToken = fresh;
  }

  static Future<MaximaGameInstance> startGame({
    InitializeRequest? initializeRequest,
    String? gameSlug,
    String? gamePath,
    String? gameDataPath,
    List<FrostyMod>? mods,
    Future<String?> Function()? refreshJoinToken,
  }) async {
    initializeRequest ??= InitializeRequest();

    final path = Platform.environment['PATH'];

    if (path == null) {
      throw Exception('PATH environment variable is not set');
    }

    final grpcDebug = Preferences.debug.grpcDebugLogs;
    final moduleDebug = Preferences.debug.moduleDebugLogs;
    // On Linux use : as path separator; on Windows ; (umu-wrapper.sh also
    // converts ; → : for Wine subprocesses, but the Linux process PATH itself
    // must stay colon-separated so other child processes can find executables).
    final pathSep = Platform.isLinux ? ':' : ';';
    final newPath = '$path$pathSep${FileHelper.getModuleDirectory().path}';
    final interfacePort = await KyberNetworkHelper.findAvailablePort();
    final kToken = await sl.get<KyberGRPCService>().getAuthToken(
      await maxima.getAuthToken(),
    );
    ProcessEnv.set('KYBER_API_TOKEN', kToken);
    ProcessEnv.set(
      'KYBER_MODULE_VERSION',
      (await VersionModule.module.getCurrentVersion())!,
    );
    ProcessEnv.set('KYBER_INTERFACE_PORT', interfacePort.toString());
    ProcessEnv.set(
      'KYBER_HTTP_HOSTNAME',
      sl.get<KyberGRPCService>().httpHostname,
    );
    ProcessEnv.set('PATH', newPath);
    ProcessEnv.set('KYBER_API_HOSTNAME', sl.get<KyberGRPCService>().host);

    if (grpcDebug) {
      ProcessEnv.set('GRPC_TRACE', 'all');
      ProcessEnv.set('GRPC_VERBOSITY', 'debug');
    } else {
      ProcessEnv.delete('GRPC_TRACE');
      ProcessEnv.delete('GRPC_VERBOSITY');
    }

    if (moduleDebug) {
      ProcessEnv.set('KYBER_LOG_LEVEL', 'debug');
    } else {
      ProcessEnv.delete('KYBER_LOG_LEVEL');
    }

    // MAXIMA-LINUX-PORT-MOD 2026-08-15: the UTS-namespace branch in launch.rs
    // exists so a listen server resolves its own hostname to 127.0.0.1. Joins
    // never need it, but on Ubuntu it fired for every launch because the
    // hostname maps to 127.0.1.1, and there it hung the launch outright: the
    // game spawned, never connected back over LSX and never exited. Two user
    // logs show 7 such launches and not one reaching the DLL handshake.
    //
    // launch.rs is opt-in now, so the default everywhere (including the CLI) is
    // no namespace. Hosting is the only case that needs it, so it is the only
    // case that asks for it.
    if (Platform.isLinux) {
      if (initializeRequest.hasStartServer()) {
        ProcessEnv.set('KYBER_ENABLE_HOST_NAMESPACE', '1');
      } else {
        ProcessEnv.delete('KYBER_ENABLE_HOST_NAMESPACE');
      }

      // MAXIMA-LINUX-PORT-MOD 2026-09-17: the AppImage sets
      // __GL_MaxFramesAllowed=1 for the launcher window, and the NVIDIA driver
      // applies it to the game too, which measurably costs frames. Our own
      // context already exists, so dropping it here only affects the game.
      ProcessEnv.delete('__GL_MaxFramesAllowed');

      // MAXIMA-LINUX-PORT-MOD 2026-08-15: tell pressure-vessel which host
      // directories the game has to be able to see. The Steam runtime container
      // only exposes a fixed set of locations, roughly $HOME and the Steam
      // libraries. Mods or a game kept anywhere else, a second drive mounted at
      // /HDD for example, simply do not exist once the game runs: BF2 loads no
      // mods, drops into the vanilla menu and logs nothing about it, because
      // from its point of view the directory was empty. Issue #20.
      //
      // Set before startGame, not at the ModData conversion further down: by
      // then the container is already up. Paths inside $HOME are covered anyway,
      // listing them again costs nothing and keeps this free of guesswork about
      // what the runtime happens to mount.
      final containerPaths = <String>{
        FileHelper.getModuleDirectory().path,
        if (gamePath != null && gamePath.isNotEmpty) gamePath,
        if (gameDataPath != null && gameDataPath.isNotEmpty) gameDataPath,
        if (initializeRequest.hasModData() &&
            initializeRequest.modData.basePath.startsWith('/'))
          initializeRequest.modData.basePath,
      };

      // Never drop what the user or the AppImage already asked for.
      final existing =
          Platform.environment['PRESSURE_VESSEL_FILESYSTEMS_RW'] ?? '';
      if (existing.isNotEmpty) containerPaths.addAll(existing.split(':'));

      final value = containerPaths.join(':');
      ProcessEnv.set('PRESSURE_VESSEL_FILESYSTEMS_RW', value);
      _logger.info('Exposing to the game container: $value');
    }

    if (Preferences.general.disableForceDX11) {
      ProcessEnv.set('KYBER_EXPERIMENTAL_DISABLE_FORCE_DX11', '1');
    } else {
      ProcessEnv.delete('KYBER_EXPERIMENTAL_DISABLE_FORCE_DX11');
    }

    if (Preferences.general.disableForceNoHDR) {
      ProcessEnv.set('KYBER_EXPERIMENTAL_DISABLE_FORCE_NOHDR', '1');
    } else {
      ProcessEnv.delete('KYBER_EXPERIMENTAL_DISABLE_FORCE_NOHDR');
    }

    final gameClient = ClientGRPCService('127.0.0.1', interfacePort);
    // MAXIMA-LINUX-PORT-MOD 2026-08-15: the PID resolves only when the game
    // opens its LSX connection, so a game that starts but never connects
    // leaves this future pending and the dialog spinning with no log line.
    // 300s mirrors GRACE in maxima-lib launch.rs (cold Deck prefix).
    // A first-run GE-Proton download counts against this timeout as well.
    final gamePID = await maxima
        .startGame(
          gameSlug: gameSlug ?? 'star-wars-battlefront-2',
          gamePathOverride: gamePath ?? Preferences.general.customGamePath,
        )
        .timeout(
          const Duration(seconds: 300),
          onTimeout: () {
            _logger.severe(
              'startGame did not resolve within 300s, no LSX '
              'connect from the game',
            );
            throw const GamePidNotFoundException();
          },
        );
    _logger.info('Started game with PID: $gamePID');

    // A PID of 0 means Maxima could not resolve the game process (the Wine
    // PID lookup misses when umu re-execs as python3). Bail out before
    // injectKyber/killPid: Process.killPid(0) signals the launcher's whole
    // process group and would take the launcher down with it.
    if (gamePID <= 0) {
      _logger.severe(
        'startGame returned invalid PID $gamePID, aborting launch',
      );
      if (Platform.isLinux) {
        try {
          final stopped = await maxima.killMaximaWineserver();
          _logger.info('Stopped $stopped wineserver(s) after PID lookup failure');
        } catch (killErr) {
          _logger.warning('Could not stop BF2 after PID lookup failure: $killErr');
        }
      }
      throw const GamePidNotFoundException();
    }

    _dropStaleInstance();

    final instance = MaximaGameInstance(
      pid: gamePID,
      clientService: gameClient,
      isDedicated: false,
      mods: mods ?? [],
    );

    // MAXIMA-LINUX-PORT-MOD: Convert ModData.basePath from native Linux path
    // to Wine Z:\… form. Kyber.dll runs inside the Wine prefix and resolves
    // mod files via the Win32 API, so an absolute /home/... path passed
    // through gRPC's Initialize() response would fail to open and crash
    // BF2 during mod-bundle loading. Mirrors CLI's _toWinePath in
    // start_game.dart so the FFI launch path matches the CLI behaviour.
    if (Platform.isLinux &&
        initializeRequest.hasModData() &&
        initializeRequest.modData.basePath.isNotEmpty) {
      final orig = initializeRequest.modData.basePath;
      // Already a Wine drive-letter path? leave it alone.
      if (!(orig.length >= 2 && orig[1] == ':')) {
        final normalised = orig.replaceAll('/', r'\');
        initializeRequest.modData.basePath =
            'Z:' + (normalised.startsWith(r'\') ? normalised : '\\$normalised');
        _logger.info(
          'Converted ModData.basePath: $orig -> '
          '${initializeRequest.modData.basePath}',
        );
      }
    }

    try {
      // Refresh at the last moment before the DLL fetches Initialize(). Keep it
      // inside this block so a failed refresh also stops the running game.
      final liveRequest =
          await withLiveJoinToken(initializeRequest, refreshJoinToken) ??
          initializeRequest;
      sl.get<KyberGRPCServer>().setInitializeRequest(liveRequest);
      await maxima
          .lsxGetEventStream(pid: gamePID, isStartup: true)
          .firstWhere((e) => e == 'RequestLicense');
      await maxima.injectKyber(
        pid: gamePID,
        path: p.join(FileHelper.getModuleDirectory().path, 'Kyber.dll'),
      );
      // injectKyber returns after LoadLibrary, not after handshake.
      try {
        await sl.get<KyberGRPCServer>().waitForDllConnect();
        _logger.info('DLL handshake ok');
      } on TimeoutException {
        _logger.severe('DLL handshake timed out');
        throw const InjectHandshakeTimeoutException();
      }
    } catch (e) {
      if (e is AnyhowException) {
        _logger.severe('Failed to inject Kyber into game: ${e.message}');
      }
      // Inject failed but BF2 is already running. Kill it so the
      // recovery dialog has a clean slate when the user picks retry
      // or CLI, otherwise we would leave a zombie BF2 in the background.
      try {
        if (Platform.isLinux) {
          // gamePID is a Wine PID here; stopping the prefix is what ends BF2.
          final stopped = await maxima.killMaximaWineserver();
          _logger.info('Stopped $stopped wineserver(s) after inject failure');
        } else {
          Process.killPid(gamePID);
          _logger.info('Killed orphan BF2 PID $gamePID after inject failure');
        }
      } catch (killErr) {
        _logger.warning('Could not kill BF2 PID $gamePID: $killErr');
      }
      rethrow;
    }

    sl.registerSingleton<MaximaGameInstance>(instance);
    sl.get<MaximaInstanceService>().addInstance(instance);

    return instance;
  }

  // CLI fallback. Only invoked from the recovery dialog when the FFI
  // inject keeps failing - spawns kyber_cli as a fresh subprocess with
  // its own environment. Helps on the odd distro combo where wine-helper
  // can't see BF2's wineserver from inside the Flutter process.
  static Future<MaximaGameInstance> startGameViaCli({
    required InitializeRequest initializeRequest,
    String? gamePath,
    List<FrostyMod>? mods,
  }) async {
    gamePath ??= Preferences.general.customGamePath;
    try {
      final legacyExe = p.join(
        await maxima.getGameDir(gamePathOverride: gamePath),
        'kyber_starwarsbattlefrontii.exe',
      );
      if (File(legacyExe).existsSync()) gamePath = legacyExe;
    } catch (e) {
      _logger.warning('CLI launch: no game folder for the Kyber executable: $e');
    }
    final bundleDir = p.dirname(Platform.resolvedExecutable);
    final cliDir = p.join(bundleDir, 'cli');
    final kyberCliPath = p.join(cliDir, 'kyber_cli');
    final wrapperPath = p.join(cliDir, 'umu-wrapper.sh');
    final libDir = p.join(bundleDir, 'lib');
    final moduleDir = FileHelper.getModuleDirectory().path;

    final tmpFile = File(
      p.join(
        Directory.systemTemp.path,
        'kyber_init_${DateTime.now().millisecondsSinceEpoch}.json',
      ),
    );
    await tmpFile.writeAsString(jsonEncode(initializeRequest.toProto3Json()));

    final interfacePort = await KyberNetworkHelper.findAvailablePort();
    final kyberService = sl.get<KyberGRPCService>();
    final kToken = await kyberService.getAuthToken(await maxima.getAuthToken());
    final moduleVersion =
        (await VersionModule.module.getCurrentVersion()) ?? '';

    final existingLd = Platform.environment['LD_LIBRARY_PATH'] ?? '';
    final ldLibraryPath = [
      cliDir,
      libDir,
      if (existingLd.isNotEmpty) existingLd,
    ].join(':');
    final existingPath = Platform.environment['PATH'] ?? '';

    final env = <String, String>{
      ...Platform.environment,
      'MAXIMA_WINE_COMMAND': wrapperPath,
      'LD_LIBRARY_PATH': ldLibraryPath,
      'KYBER_INTERFACE_PORT': interfacePort.toString(),
      'KYBER_API_TOKEN': kToken,
      'KYBER_API_HOSTNAME': kyberService.host,
      'KYBER_HTTP_HOSTNAME': kyberService.httpHostname,
      'KYBER_MODULE_VERSION': moduleVersion,
      // Suppress Kyber.dll's debug console window on Linux - beta builds
      // call AllocConsole() unless KYBER_HIDE_CONSOLE is set, which on
      // Windows GUI launches is set by the production launcher but not
      // wired up on the Linux side. Logs continue to be written to the
      // kyber.log file regardless (see Kyber/Module/Source/Core/Program.cpp).
      'KYBER_HIDE_CONSOLE': '1',
      // Use ; separator so umu-wrapper.sh's PATH//;/: fix works for the module dir
      'PATH': '$moduleDir;$existingPath',
    };

    final args = [
      'start_game',
      '--init-request-file',
      tmpFile.path,
      '--skip-updates',
      '--module-path',
      moduleDir,
    ];
    if (gamePath != null) args.addAll(['--game-path', gamePath]);

    // Custom Proton carries over automatically: the CLI now shares the
    // launcher's maxima-lib (linux-port-patches) and reads the same
    // ~/.local/share/maxima/custom_proton_path sidecar, so no plumbing here.

    _logger.info('Delegating game launch to kyber_cli (Linux CLI path)...');
    final process = await Process.start(kyberCliPath, args, environment: env);

    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => _logger.warning('[kyber_cli] $line'));

    int? gamePid;
    final completer = Completer<int>();

    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            _logger.info('[kyber_cli] $line');
            final pidMatch = RegExp(r'PID:\s*(\d+)').firstMatch(line);
            if (pidMatch != null) {
              gamePid = int.tryParse(pidMatch.group(1)!);
            }
            if (line.contains('Kyber started') &&
                gamePid != null &&
                !completer.isCompleted) {
              completer.complete(gamePid!);
            }
          },
          onDone: () {
            if (!completer.isCompleted) {
              completer.completeError(
                Exception('kyber_cli exited before game started'),
              );
            }
          },
          onError: (Object e) {
            if (!completer.isCompleted) completer.completeError(e);
          },
        );

    try {
      final pid = await completer.future.timeout(const Duration(seconds: 180));

      final instance = MaximaGameInstance(
        pid: pid,
        clientService: ClientGRPCService('127.0.0.1', interfacePort),
        isDedicated: false,
        mods: mods ?? [],
      );

      _dropStaleInstance();

      sl.registerSingleton<MaximaGameInstance>(instance);
      sl.get<MaximaInstanceService>().addInstance(instance);

      return instance;
    } finally {
      try {
        tmpFile.deleteSync();
      } catch (_) {}
    }
  }

  static void _dropStaleInstance() {
    if (!sl.isRegistered<MaximaGameInstance>()) return;
    _logger.warning('ClientGRPCService was already registered, unregistering...');
    try {
      final stalePid = sl.get<MaximaGameInstance>().pid;
      // On Linux the stale PID is a Wine PID and would hit a host process.
      if (stalePid > 0 && !Platform.isLinux) Process.killPid(stalePid);
    } catch (_) {}
    sl.unregister<MaximaGameInstance>();
  }
}

class InjectHandshakeTimeoutException implements Exception {
  const InjectHandshakeTimeoutException();
  @override
  String toString() => 'InjectHandshakeTimeoutException';
}

class GamePidNotFoundException implements Exception {
  const GamePidNotFoundException();
  @override
  String toString() => 'Failed to find PID of the game process';
}

class JoinTokenRefreshException implements Exception {
  const JoinTokenRefreshException(this.reason);
  final String reason;
  @override
  String toString() => 'Failed to refresh the join token: $reason';
}
