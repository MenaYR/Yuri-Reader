import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class YuriSyncSpawner {
  Process? _process;
  int? _port;

  /// How long the child is given to print its `READY` line. A cold start reads
  /// the tracker files and builds its providers in a couple of seconds; past
  /// this it is wedged, and whatever asked for data must fail instead of
  /// freezing on a socket that will never answer.
  static const Duration readyTimeout = Duration(seconds: 15);

  Future<int> start() async {
    // Android cannot execute the desktop sidecar, so the runtime started
    // inside the app process takes its place and reports the same port.
    if (Platform.isAndroid) {
      final supportDir = await getApplicationSupportDirectory();
      await _extractAndroidNodeProject(supportDir);
      const channel = MethodChannel('com.mena.yurireader.libnode');
      final port = await channel.invokeMethod<int>('start', {
        'script': '${supportDir.path}/nodejs-project/dist/src/server.js',
        'dataDir': '${supportDir.path}/yuri-sync',
      });
      _port = port;
      return _port!;
    }

    final binaryPath = await _getBinaryPath();

    // A phone session starts with no home folder and no scratch folder, so the
    // service is told where to keep its files and where to write temporary
    // ones. A desktop inherits the environment it already has.
    String? workingDirectory;
    Map<String, String>? environment;
    if (Platform.isAndroid || Platform.isIOS) {
      final supportDir = await getApplicationSupportDirectory();
      final tempDir = await getTemporaryDirectory();
      workingDirectory = supportDir.path;
      environment = {
        'YURISYNC_DATA_DIR': '${supportDir.path}/yuri-sync',
        'HOME': supportDir.path,
        'TMPDIR': tempDir.path,
      };
    }

    _process = await Process.start(
      binaryPath,
      const [],
      workingDirectory: workingDirectory,
      environment: environment,
    );

    final ready = Completer<int>();

    // Both pipes are drained for as long as the child lives, and the
    // subscription is never cancelled. Leaving this loop as soon as the READY
    // line arrived used to close the child's stdout, and the service logs its
    // work there: the first log after that write raised EPIPE and killed it in
    // the middle of a request. stderr is drained for the same reason - if it
    // fills, the child blocks on its own log.
    _process!.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (line) {
        final match = RegExp(r'^READY:(\d+)$').firstMatch(line);
        if (match != null && !ready.isCompleted) {
          _port = int.parse(match.group(1)!);
          ready.complete(_port!);
        }
      },
      onError: (Object error) => debugPrint(
        '[YuriSyncService] ${DateTime.now().toIso8601String()} '
        'stdout stream failed: $error',
      ),
      onDone: () {
        debugPrint(
          '[YuriSyncService] ${DateTime.now().toIso8601String()} stdout closed',
        );
        if (!ready.isCompleted) {
          ready.completeError(Exception('Yuri-Sync did not report ready'));
        }
      },
    );
    _process!.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (line) => debugPrint(
        '[YuriSyncService] ${DateTime.now().toIso8601String()} $line',
      ),
      onError: (Object error) => debugPrint(
        '[YuriSyncService] ${DateTime.now().toIso8601String()} '
        'stderr stream failed: $error',
      ),
      onDone: () => debugPrint(
        '[YuriSyncService] ${DateTime.now().toIso8601String()} stderr closed',
      ),
    );

    // Dying before it is ready must be reported, not waited on.
    unawaited(
      _process!.exitCode.then((code) {
        if (!ready.isCompleted) {
          ready.completeError(
            Exception('Yuri-Sync exited before it was ready (code $code)'),
          );
        }
      }),
    );

    // The child is told to keep stdin open: it is its watchdog, and the only
    // sign it gets that the app is gone. Nothing writes to it, and it must
    // never be closed from this side.
    try {
      return await ready.future.timeout(readyTimeout);
    } on TimeoutException {
      // A child that missed its deadline is taken down rather than left
      // holding a port, and the next call starts a fresh one.
      ready.future.ignore();
      stop();
      throw Exception(
        'Yuri-Sync did not report ready within ${readyTimeout.inSeconds}s',
      );
    }
  }

  /// Copies the bundled Node tracker files out of the APK into the app support
  /// directory, where the in-app runtime starts them. Both files must exist
  /// before the native runtime is touched: a missing script would otherwise
  /// take the whole app down while Node aborts.
  Future<void> _extractAndroidNodeProject(Directory supportDir) async {
    const files = <String>[
      'assets/yuri-sync/nodejs-project/dist/src/server.js',
      'assets/yuri-sync/nodejs-project/vendor/malsync/assets/_locales/en/messages.json',
    ];
    for (final asset in files) {
      final ByteData data;
      try {
        data = await rootBundle.load(asset);
      } catch (error) {
        throw Exception(
          'Yuri-Sync tracker asset $asset is missing from this build: $error',
        );
      }
      final relative = asset.replaceFirst('assets/yuri-sync/', '');
      final target = File('${supportDir.path}/$relative');
      await target.parent.create(recursive: true);
      await target.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
  }

  /// Completes when the service process ends, so a caller can stop waiting on
  /// a socket that will never answer. Null when the tracker runs in-process
  /// (Android), where there is no child process whose exit to watch.
  Future<int>? get exitCode => _process?.exitCode;

  Future<String> _getBinaryPath() async {
    if (Platform.isAndroid || Platform.isIOS) {
      final appDir = await getApplicationSupportDirectory();
      final binaryPath = '${appDir.path}/yuri-sync';

      if (!File(binaryPath).existsSync()) {
        // Extract from Flutter assets
        final byteData = await rootBundle.load('assets/yuri-sync/yuri-sync');
        final buffer = byteData.buffer.asUint8List();
        await File(binaryPath).writeAsBytes(buffer);
        await Process.run('chmod', ['+x', binaryPath]);
      }

      return binaryPath;
    }

    if (Platform.isWindows) {
      return '${File(Platform.resolvedExecutable).parent.path}/yuri-sync.exe';
    }

    // Linux / macOS
    final execDir = File(Platform.resolvedExecutable).parent.path;
    final binaryPath = '$execDir/yuri-sync';
    if (File(binaryPath).existsSync()) return binaryPath;

    // Debug fallback: flutter run puts the executable in build/linux/x64/debug/bundle/
    // but does not copy yuri-sync next to it. Check the flutter assets path.
    final assetBinary = '$execDir/data/flutter_assets/assets/yuri-sync/yuri-sync';
    if (File(assetBinary).existsSync()) return assetBinary;

    // Fallback for when binary is run from project root during development
    if (kDebugMode) {
      final projectDir = Directory.current.path;
      final debugBinary = '$projectDir/build/linux/x64/debug/bundle/yuri-sync';
      if (File(debugBinary).existsSync()) return debugBinary;
    }

    throw Exception('yuri-sync binary not found. Expected at $binaryPath or $assetBinary');
  }

  void stop() {
    final process = _process;
    _process = null;
    _port = null;
    if (process == null) return;
    // The service shuts down on this signal, but one that wedged before it
    // could install a handler has to be taken down for real: otherwise it
    // survives the app with its port and its sign-in.
    process.kill();
    unawaited(
      process.exitCode.then((_) {}).timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          try {
            process.kill(ProcessSignal.sigkill);
          } on ProcessException catch (error) {
            debugPrint(
              '[YuriSyncService] ${DateTime.now().toIso8601String()} '
              'could not stop a wedged service: $error',
            );
          }
        },
      ),
    );
  }

  int? get port => _port;
}
