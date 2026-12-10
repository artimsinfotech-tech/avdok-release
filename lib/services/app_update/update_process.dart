import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What an external tool printed and how it ended.
typedef UpdateProcessResult = ({int exitCode, String stdout, String stderr});

/// Runs an external tool for the installers. A seam, so tests can stand in for
/// the tool; production uses [runUpdateProcess].
typedef UpdateProcessRunner =
    Future<UpdateProcessResult> Function(
      String executable,
      List<String> arguments, {
      String? stdin,
      Duration timeout,
    });

/// Runs [executable] and collects its output. Kills it, and reports exit code
/// -1 with the reason on stderr, if it runs past [timeout] — a disk image
/// waiting on a licence prompt must not stall the updater forever.
///
/// [stdin], when given, is written to the tool and then closed: `hdiutil
/// attach` accepts a disk image's licence agreement from it.
Future<UpdateProcessResult> runUpdateProcess(
  String executable,
  List<String> arguments, {
  String? stdin,
  Duration timeout = const Duration(minutes: 10),
}) async {
  final Process process;
  try {
    process = await Process.start(executable, arguments);
  } on ProcessException catch (error) {
    return (exitCode: -1, stdout: '', stderr: error.message);
  }
  if (stdin != null) {
    // The tool may exit without reading; a broken pipe is not our failure.
    unawaited(process.stdin.done.catchError((Object _) {}));
    try {
      process.stdin.write(stdin);
      await process.stdin.close();
    } catch (_) {}
  } else {
    unawaited(process.stdin.close().catchError((Object _) {}));
  }
  final out = process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final err = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  try {
    final code = await process.exitCode.timeout(timeout);
    return (exitCode: code, stdout: await out, stderr: await err);
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    return (
      exitCode: -1,
      stdout: '',
      stderr: '$executable did not finish within ${timeout.inSeconds}s.',
    );
  }
}

/// The first non-empty line of [text], for a one-line failure message.
String firstLine(String text) {
  for (final line in const LineSplitter().convert(text)) {
    final trimmed = line.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return '';
}
