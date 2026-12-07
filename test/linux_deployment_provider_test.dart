import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:requiem_tools/services/deployment/linux_deployment_provider.dart';
import 'package:requiem_tools/services/process_service.dart';
import 'package:requiem_tools/models/streamed_wim_image.dart';

class _StreamingProcessService extends ProcessService {
  _StreamingProcessService(this.lines);

  final List<String> lines;
  bool piped = false;
  List<String>? consumerArguments;
  String? producerExecutable;
  List<String>? producerArguments;

  @override
  Stream<String> runStreaming(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    bool Function(String line)? terminalOutputMatcher,
    Duration terminalOutputGrace = const Duration(seconds: 45),
  }) async* {
    for (final line in lines) {
      yield line;
    }
  }

  @override
  Stream<String> runPipedStreaming({
    required String producerExecutable,
    required List<String> producerArguments,
    required String consumerExecutable,
    required List<String> consumerArguments,
    String? workingDirectory,
  }) async* {
    piped = true;
    this.producerExecutable = producerExecutable;
    this.producerArguments = producerArguments;
    this.consumerArguments = consumerArguments;
    for (final line in lines) {
      yield line;
    }
  }
}

void main() {
  test(
    'maps repeated wimlib phase percentages to monotonic overall progress',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'requiem-wim-test-',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final image = File('${tempDir.path}${Platform.pathSeparator}install.wim');
      await image.writeAsBytes([0]);

      final provider = LinuxDeploymentProvider(
        _StreamingProcessService([
          'Verifying integrity of install.wim: 100%',
          'Creating files: 100 of 100 (100%) done',
          'Extracting file data: 50 MiB of 100 MiB (50%) done',
          'Applying metadata to files: 100 of 100 (100%) done',
          'Done applying WIM image.',
        ]),
      );

      final progress = await provider
          .applyImage(imagePath: image.path, applyDir: tempDir.path)
          .toList();
      final percentages = progress
          .where((event) => event.percentage >= 0)
          .map((event) => event.percentage)
          .toList();

      expect(percentages, [0.05, 0.10, 0.50, 0.99, 1.0]);
      expect(
        progress.map((event) => event.status),
        contains('Extracting Windows files: 50%'),
      );
      expect(progress.last.isError, isFalse);
    },
  );

  test('does not report WIM completion after a process error', () async {
    final tempDir = await Directory.systemTemp.createTemp('requiem-wim-test-');
    addTearDown(() => tempDir.delete(recursive: true));
    final image = File('${tempDir.path}${Platform.pathSeparator}install.wim');
    await image.writeAsBytes([0]);

    final provider = LinuxDeploymentProvider(
      _StreamingProcessService([
        'Extracting file data: 20 MiB of 100 MiB (20%) done',
        '[ERR] Command exited with code 1: wimlib-imagex apply',
      ]),
    );

    final progress = await provider
        .applyImage(imagePath: image.path, applyDir: tempDir.path)
        .toList();

    expect(progress.any((event) => event.isError), isTrue);
    expect(progress.any((event) => event.percentage == 1.0), isFalse);
  });

  test('streams a bridge WIM directly into wimlib stdin', () async {
    final process = _StreamingProcessService([
      'Creating files: 100 of 100 (100%) done',
      'Extracting file data: 100 MiB of 100 MiB (100%) done',
      'Applying metadata to files: 100 of 100 (100%) done',
    ]);
    final provider = LinuxDeploymentProvider(process);

    final progress = await provider
        .applyImage(
          imagePath: 'http://192.168.1.20:40124/requiem/v1/image',
          applyDir: '/mnt/windows',
          targetDevice: '/dev/nvme0n1p3',
        )
        .toList();

    expect(process.piped, isTrue);
    expect(process.consumerArguments, ['apply', '-', '1', '/dev/nvme0n1p3']);
    expect(progress.last.percentage, 1);
    expect(progress.last.isError, isFalse);
  });

  test('streams an appended ISO clone by byte range into wimlib', () async {
    final process = _StreamingProcessService([
      'Applying metadata to files: 100 of 100 (100%) done',
    ]);
    final provider = LinuxDeploymentProvider(process);
    const source = StreamedWimSource(
      devicePath: '/dev/loop0',
      payloadOffset: 409600,
      payloadLength: 1048576,
    );

    final progress = await provider
        .applyImage(
          imagePath: source.uri.toString(),
          applyDir: '/mnt/windows',
          targetDevice: '/dev/sda3',
        )
        .toList();

    expect(process.producerExecutable, 'dd');
    expect(
      process.producerArguments,
      containsAll(['if=/dev/loop0', 'skip=409600', 'count=1048576']),
    );
    expect(process.consumerArguments, [
      'apply',
      '-',
      '1',
      '/dev/sda3',
      '--check',
    ]);
    expect(progress.last.percentage, 1);
  });

  test('forwards bootloader substeps through onLog immediately', () async {
    final liveLogs = <String>[];
    final provider = LinuxDeploymentProvider(_StreamingProcessService([]));

    final result = await provider.configureBootloader(
      '/mnt/windows/Windows',
      '/mnt/windows',
      uefi: false,
      bios: true,
      onLog: liveLogs.add,
    );

    expect(result.success, isFalse);
    expect(liveLogs, [
      'ERROR: Missing windowsDevice for BIOS boot configuration.',
    ]);
    expect(result.logs, liveLogs);
  });
}
