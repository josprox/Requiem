import 'dart:io';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../models/streamed_wim_image.dart';
import '../services/disk_service.dart';
import '../ui/widgets/custom_file_explorer.dart';

class WimScannerService {
  static const embeddedWimPaths = [
    '/run/live/medium/requiem/payload/install.wim',
    '/cdrom/requiem/payload/install.wim',
  ];
  static const streamedManifestPaths = [
    '/run/live/medium/requiem/payload/stream.json',
    '/cdrom/requiem/payload/stream.json',
  ];

  static bool isEmbeddedImagePath(String? path) =>
      path != null &&
      (embeddedWimPaths.contains(path) ||
          StreamedWimSource.tryParse(path) != null);

  final DiskService _diskService;
  WimScannerService(this._diskService);

  Future<String?> autoDetectInstallWim(
    void Function(String) logCallback,
  ) async {
    logCallback('Scanning drives for Windows installation image...');

    if (Platform.isLinux) {
      final streamed = await _detectStreamedWim(logCallback);
      if (streamed != null) return streamed;
      final searchPaths = [
        ...embeddedWimPaths,
        '/run/live/medium/sources/install.wim',
        '/run/live/medium/sources/install.swm',
        '/cdrom/sources/install.wim',
        '/cdrom/sources/install.swm',
        '/run/live/medium/install.wim',
        '/mnt/install.wim',
      ];

      for (final path in searchPaths) {
        final f = File(path);
        if (f.existsSync()) {
          logCallback(
            '  ✓ Found install image at $path (${_fileSizeMb(f)} MB)',
          );
          return f.path;
        }
      }
    } else {
      const driveLetters = [
        'D',
        'E',
        'F',
        'G',
        'H',
        'I',
        'J',
        'K',
        'L',
        'M',
        'N',
        'O',
        'P',
      ];

      for (final letter in driveLetters) {
        final wim = File('$letter:\\sources\\install.wim');
        if (wim.existsSync()) {
          logCallback(
            '  ✓ Found install.wim on drive $letter: (${_fileSizeMb(wim)} MB)',
          );
          return wim.path;
        }
        final swm = File('$letter:\\sources\\install.swm');
        if (swm.existsSync()) {
          logCallback('  ✓ Found split WIM (SWM) on drive $letter:');
          return swm.path;
        }
      }
    }

    logCallback(
      '  ⚠ install.wim not found. Please specify or mount image manually.',
    );
    return null;
  }

  Future<String?> detectEmbeddedWim([
    void Function(String)? logCallback,
  ]) async {
    if (!Platform.isLinux) return null;
    final streamed = await _detectStreamedWim(logCallback);
    if (streamed != null) return streamed;
    for (final path in embeddedWimPaths) {
      final file = File(path);
      if (file.existsSync()) {
        logCallback?.call(
          '  ✓ Embedded Windows image detected at $path (${_fileSizeMb(file)} MB)',
        );
        return path;
      }
    }
    return null;
  }

  Future<String?> _detectStreamedWim(void Function(String)? logCallback) async {
    for (final manifestPath in streamedManifestPaths) {
      final file = File(manifestPath);
      if (!await file.exists()) continue;
      final manifest = StreamedWimManifest.tryParse(await file.readAsString());
      if (manifest == null || !manifest.isComplete) {
        logCallback?.call(
          '  ⚠ El medio contiene una captura incompleta; se ignorará de forma segura.',
        );
        continue;
      }

      final mounted = await _diskService.processService.run('findmnt', [
        '-no',
        'SOURCE',
        '--target',
        manifestPath,
      ]);
      if (!mounted.success || mounted.stdout.trim().isEmpty) continue;
      final source = mounted.stdout.trim().split(RegExp(r'[\r\n]+')).first;
      final mountedDevice = source.replaceFirst(RegExp(r'\[.*$'), '');
      final candidates = <String, int>{mountedDevice: manifest.payloadOffset};
      final parent = await _diskService.processService.run('lsblk', [
        '-no',
        'PKNAME',
        mountedDevice,
      ]);
      if (parent.success && parent.stdout.trim().isNotEmpty) {
        final parentDevice =
            '/dev/${parent.stdout.trim().split(RegExp(r'[\r\n]+')).first}';
        final start = await _diskService.processService.run('lsblk', [
          '-no',
          'START',
          mountedDevice,
        ]);
        final startSectors = int.tryParse(start.stdout.trim()) ?? 0;
        candidates[parentDevice] =
            manifest.payloadOffset + (startSectors * 512);
      }

      for (final candidate in candidates.entries) {
        if (await _hasPipableWimMagic(candidate.key, candidate.value)) {
          final streamed = StreamedWimSource(
            devicePath: candidate.key,
            payloadOffset: candidate.value,
            payloadLength: manifest.payloadLength,
            sha256: manifest.sha256,
          );
          logCallback?.call(
            '  ✓ Captura integrada detectada en ${candidate.key} '
            '(${(manifest.payloadLength / 1024 / 1024 / 1024).toStringAsFixed(1)} GiB)',
          );
          return streamed.uri.toString();
        }
      }
      logCallback?.call(
        '  ⚠ Se encontró el manifiesto, pero no fue posible abrir el payload crudo.',
      );
    }
    return null;
  }

  Future<bool> _hasPipableWimMagic(String path, int offset) async {
    RandomAccessFile? source;
    try {
      source = await File(path).open();
      await source.setPosition(offset);
      final bytes = await source.read(8);
      return ascii.decode(bytes, allowInvalid: true) ==
          'WLPWM\u0000\u0000\u0000';
    } catch (_) {
      return false;
    } finally {
      await source?.close();
    }
  }

  Future<String?> pickWimFile(
    void Function(String) logCallback, [
    BuildContext? context,
  ]) async {
    if (Platform.isLinux) {
      logCallback('Mounting external USB drives to /media/usb-*...');
      await _diskService.mountExternalDrivesLinux();
    }

    logCallback('Opening file explorer to select Windows image...');
    try {
      String? path;
      if (context != null && context.mounted) {
        path = await showDialog<String>(
          context: context,
          builder: (context) => const CustomFileExplorer(),
        );
      } else {
        final result = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['wim', 'swm'],
          dialogTitle: 'Select Windows Installation WIM or SWM Image',
        );
        path = result?.path;
      }

      if (path != null) {
        final file = File(path);
        logCallback('  ✓ Selected image: $path (${_fileSizeMb(file)} MB)');
        return path;
      } else {
        logCallback('  Image selection canceled.');
      }
    } catch (e) {
      logCallback('ERROR selecting image: $e');
    }
    return null;
  }

  String _fileSizeMb(File f) =>
      (f.lengthSync() / 1024 / 1024).toStringAsFixed(0);
}
