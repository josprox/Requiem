import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/streamed_wim_image.dart';
import 'iso_packaging_service.dart';
import 'process_service.dart';

class LiveCaptureIsoService {
  static final _manifestLbaPattern = RegExp(
    r'File data lba:\s*\d+\s*,\s*(\d+)\s*,',
    caseSensitive: false,
  );

  final IsoPackagingService _isoService;
  final ProcessService _processService;

  LiveCaptureIsoService({
    IsoPackagingService? isoService,
    ProcessService? processService,
  }) : _isoService = isoService ?? IsoPackagingService(),
       _processService = processService ?? ProcessService();

  static int? parseManifestLba(String output) =>
      int.tryParse(_manifestLbaPattern.firstMatch(output)?.group(1) ?? '');

  Future<bool> isRunningAsAdministrator() async {
    if (!Platform.isWindows) return false;
    final result = await _processService.run('whoami.exe', const [
      '/groups',
      '/fo',
      'csv',
      '/nh',
    ], timeout: const Duration(seconds: 15));
    return result.success &&
        (result.stdout.contains('S-1-16-12288') ||
            result.stdout.contains('S-1-16-16384'));
  }

  Future<void> captureSystemToIso({
    required String destinationPath,
    required void Function(String message) onLog,
    void Function(double progress)? onProgress,
  }) async {
    if (!Platform.isWindows) {
      throw UnsupportedError(
        'La captura en vivo sólo está disponible en Windows.',
      );
    }
    if (!await isRunningAsAdministrator()) {
      throw StateError(
        'La captura VSS necesita permisos de administrador. Cierre Requiem y '
        'ábralo con “Ejecutar como administrador”; no necesita reiniciar Windows.',
      );
    }

    final sourceVolume = _normalizedVolume(
      Platform.environment['SystemDrive'] ?? 'C:',
    );
    final destination = File(destinationPath);
    final destinationVolume = _normalizedVolume(
      p.windows.rootPrefix(destination.path),
    );
    if (destinationVolume.isEmpty || destinationVolume == sourceVolume) {
      throw StateError(
        'Seleccione un destino en otra unidad. La captura no puede guardarse en $sourceVolume.',
      );
    }

    final requiredBytes = await _usedBytes(sourceVolume);
    final freeBytes = await _freeBytes(destinationVolume);
    if (requiredBytes != null &&
        freeBytes != null &&
        freeBytes < requiredBytes + (4 * 1024 * 1024 * 1024)) {
      throw StateError(
        'Espacio insuficiente en $destinationVolume. Se requiere espacio libre '
        'equivalente a lo usado en $sourceVolume más 4 GiB de margen.',
      );
    }

    final xorriso = await _findBundledTool(
      relativeParts: const ['tools', 'xorriso', 'xorriso.exe'],
      fallbackNames: const ['xorriso.exe', 'xorriso'],
    );
    final wimlib = await _findBundledTool(
      relativeParts: const ['tools', 'wimlib', 'wimlib-imagex.exe'],
      fallbackNames: const ['wimlib-imagex.exe'],
    );
    if (xorriso == null || wimlib == null) {
      throw StateError(
        'Faltan xorriso o wimlib-imagex. Reinstale el paquete completo de Requiem.',
      );
    }

    final partial = File('${destination.path}.partial');
    if (await partial.exists()) await partial.delete();
    final tempRoot = await getTemporaryDirectory();
    final work = Directory(
      p.join(
        tempRoot.path,
        'requiem-live-capture-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await work.create(recursive: true);
    final placeholder = File(p.join(work.path, 'stream.json'));
    final config = File(p.join(work.path, 'WimScript.ini'));

    try {
      await placeholder.writeAsBytes(
        const StreamedWimManifest(
          status: 'preparing',
          payloadOffset: 0,
          payloadLength: 0,
          sourceVolume: 'C:',
          imageName: 'Requiem Windows Backup',
        ).encodeFixed(),
        flush: true,
      );
      await config.writeAsString(_captureConfiguration, flush: true);

      final baseIso = await _isoService.downloadBaseIso(
        onLog: onLog,
        onProgress: (value) => onProgress?.call(value * 0.12),
      );
      onLog('Preparando el ISO híbrido y su manifiesto de captura...');
      final prepare = await _processService.run(xorriso, [
        '-indev',
        IsoPackagingService.toXorrisoCompoundPath(baseIso.path),
        '-outdev',
        IsoPackagingService.toXorrisoCompoundPath(partial.path),
        '-boot_image',
        'any',
        'replay',
        '-map',
        IsoPackagingService.toXorrisoCompoundPath(placeholder.path),
        '/requiem/payload/stream.json',
        '-commit',
        '-end',
      ], timeout: const Duration(hours: 1));
      if (!prepare.success) {
        throw StateError(
          'No se pudo preparar el ISO base: ${prepare.stderr.trim()}',
        );
      }
      onProgress?.call(0.17);

      final report = await _processService.run(xorriso, [
        '-indev',
        IsoPackagingService.toXorrisoCompoundPath(partial.path),
        '-find',
        '/requiem/payload/stream.json',
        '-exec',
        'report_lba',
        '--',
      ], timeout: const Duration(minutes: 10));
      final manifestLba = parseManifestLba(
        '${report.stdout}\n${report.stderr}',
      );
      if (!report.success || manifestLba == null) {
        throw StateError(
          'No se pudo ubicar el manifiesto dentro del ISO preparado.',
        );
      }

      final payloadOffset = _align(await partial.length(), 2048);
      final output = await partial.open(mode: FileMode.append);
      try {
        final currentLength = await output.length();
        if (currentLength < payloadOffset) {
          await output.writeFrom(
            List<int>.filled(payloadOffset - currentLength, 0),
          );
        }
        await _writeManifest(
          output,
          manifestLba,
          StreamedWimManifest(
            status: 'capturing',
            payloadOffset: payloadOffset,
            payloadLength: 0,
            sourceVolume: sourceVolume,
            imageName: 'Requiem Windows Backup',
          ),
        );
        await output.setPosition(payloadOffset);

        onLog(
          'Creando instantánea VSS de $sourceVolume y escribiendo la captura '
          'directamente en ${destination.path}...',
        );
        onLog(
          'No se crea un WIM temporal. Evite instalar o copiar archivos mientras termina.',
        );
        final digestSink = _DigestSink();
        final digestInput = sha256.startChunkedConversion(digestSink);
        var lastCaptureProgress = 0.18;
        var lastLoggedCapturePercent = -5;
        var lastCapturePhase = '';
        final process = await Process.start(wimlib, [
          'capture',
          '$sourceVolume\\',
          '-',
          'Requiem Windows Backup',
          'Captura VSS creada por Requiem',
          '--snapshot',
          '--pipable',
          '--compress=LZX',
          '--check',
          '--config=${config.path}',
        ], runInShell: false);

        final stderrDone = process.stderr
            .transform(systemEncoding.decoder)
            .forEach((text) {
              final normalized = text.replaceAll('\r', '\n');
              for (final line in normalized.split('\n')) {
                final trimmed = line.trim();
                if (trimmed.isEmpty) continue;
                final percent = RegExp(r'(\d{1,3})%').firstMatch(trimmed);
                if (percent != null) {
                  final value = int.tryParse(percent.group(1)!) ?? 0;
                  final fraction = value.clamp(0, 100) / 100;
                  final lower = trimmed.toLowerCase();
                  final phase = lower.contains('archiving file data')
                      ? 'archive'
                      : 'scan';
                  if (phase != lastCapturePhase) {
                    lastCapturePhase = phase;
                    lastLoggedCapturePercent = -5;
                  }
                  final mapped = phase == 'archive'
                      ? 0.28 + (fraction * 0.67)
                      : 0.18 + (fraction * 0.10);
                  if (mapped > lastCaptureProgress) {
                    lastCaptureProgress = mapped;
                    onProgress?.call(mapped);
                  }
                  if (value == 100 || value >= lastLoggedCapturePercent + 5) {
                    lastLoggedCapturePercent = value;
                    onLog(trimmed);
                  }
                } else {
                  onLog(trimmed);
                }
              }
            });

        var payloadLength = 0;
        await for (final chunk in process.stdout) {
          await output.writeFrom(chunk);
          digestInput.add(chunk);
          payloadLength += chunk.length;
        }
        final exitCode = await process.exitCode;
        await stderrDone;
        digestInput.close();
        if (exitCode != 0 || payloadLength < 1024 * 1024) {
          throw StateError(
            'wimlib terminó con código $exitCode; la captura no es válida.',
          );
        }

        await output.flush();
        await output.setPosition(payloadOffset);
        final magic = await output.read(8);
        if (ascii.decode(magic, allowInvalid: true) !=
            'WLPWM\u0000\u0000\u0000') {
          throw StateError(
            'La captura no contiene una cabecera WIM pipable válida.',
          );
        }
        await _writeManifest(
          output,
          manifestLba,
          StreamedWimManifest(
            status: 'complete',
            payloadOffset: payloadOffset,
            payloadLength: payloadLength,
            sha256: digestSink.value.toString(),
            sourceVolume: sourceVolume,
            imageName: 'Requiem Windows Backup',
            createdAt: DateTime.now(),
          ),
        );
        await output.flush();
      } finally {
        await output.close();
      }

      if (await destination.exists()) await destination.delete();
      await partial.rename(destination.path);
      onProgress?.call(1);
      onLog('ISO de clonación creado sin WIM temporal: ${destination.path}');
    } catch (_) {
      onLog(
        'La unidad $sourceVolume no fue modificada. La captura incompleta queda '
        'marcada como .partial y no se ofrecerá para instalar.',
      );
      rethrow;
    } finally {
      if (await work.exists()) await work.delete(recursive: true);
    }
  }

  Future<void> _writeManifest(
    RandomAccessFile file,
    int manifestLba,
    StreamedWimManifest manifest,
  ) async {
    final returnPosition = await file.position();
    await file.setPosition(manifestLba * 2048);
    await file.writeFrom(manifest.encodeFixed());
    await file.setPosition(returnPosition);
  }

  Future<int?> _usedBytes(String volume) async {
    final result = await _processService.runPowerShell(
      r"$d=Get-PSDrive -Name '" +
          volume.substring(0, 1) +
          r"'; [Console]::Write($d.Used)",
    );
    return result.success ? int.tryParse(result.stdout.trim()) : null;
  }

  Future<int?> _freeBytes(String volume) async {
    final result = await _processService.runPowerShell(
      r"$d=Get-PSDrive -Name '" +
          volume.substring(0, 1) +
          r"'; [Console]::Write($d.Free)",
    );
    return result.success ? int.tryParse(result.stdout.trim()) : null;
  }

  Future<String?> _findBundledTool({
    required List<String> relativeParts,
    required List<String> fallbackNames,
  }) async {
    final bundled = File(
      p.joinAll([p.dirname(Platform.resolvedExecutable), ...relativeParts]),
    );
    if (await bundled.exists()) return bundled.path;
    for (final name in fallbackNames) {
      final found = await _processService.run('where.exe', [name]);
      if (found.success && found.stdout.trim().isNotEmpty) {
        return found.stdout.trim().split(RegExp(r'[\r\n]+')).first;
      }
    }
    return null;
  }

  String _normalizedVolume(String value) {
    final match = RegExp(r'^([A-Za-z]):').firstMatch(value.trim());
    return match == null ? '' : '${match.group(1)!.toUpperCase()}:';
  }

  int _align(int value, int alignment) =>
      ((value + alignment - 1) ~/ alignment) * alignment;

  static const _captureConfiguration = r'''[ExclusionList]
\hiberfil.sys
\pagefile.sys
\swapfile.sys
\System Volume Information
\$Recycle.Bin
\RECYCLER
\Windows\Temp\*
\Windows\Logs\CBS\*.log
\Windows\SoftwareDistribution\Download\*
''';
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value => _value ?? (throw StateError('SHA-256 no finalizado.'));

  @override
  void add(Digest data) => _value = data;

  @override
  void close() {}
}
