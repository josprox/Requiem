import 'dart:convert';

class StreamedWimManifest {
  static const schemaVersion = 1;
  static const kindName = 'requiem-pipable-wim';
  static const manifestSize = 4096;

  final String status;
  final int payloadOffset;
  final int payloadLength;
  final String? sha256;
  final String sourceVolume;
  final String imageName;
  final DateTime? createdAt;

  const StreamedWimManifest({
    required this.status,
    required this.payloadOffset,
    required this.payloadLength,
    required this.sourceVolume,
    required this.imageName,
    this.sha256,
    this.createdAt,
  });

  bool get isComplete =>
      status == 'complete' && payloadOffset > 0 && payloadLength > 0;

  Map<String, Object?> toJson() => {
    'schema': schemaVersion,
    'kind': kindName,
    'status': status,
    'payloadOffset': payloadOffset,
    'payloadLength': payloadLength,
    'sourceVolume': sourceVolume,
    'imageName': imageName,
    if (sha256 != null) 'sha256': sha256,
    if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
  };

  List<int> encodeFixed() {
    final encoded = utf8.encode(jsonEncode(toJson()));
    if (encoded.length > manifestSize) {
      throw StateError('El manifiesto de captura excede $manifestSize bytes.');
    }
    return [
      ...encoded,
      ...List<int>.filled(manifestSize - encoded.length, 0x20),
    ];
  }

  static StreamedWimManifest? tryParse(String value) {
    try {
      final decoded = jsonDecode(value.trim());
      if (decoded is! Map<String, dynamic> ||
          decoded['schema'] != schemaVersion ||
          decoded['kind'] != kindName ||
          decoded['status'] is! String ||
          decoded['payloadOffset'] is! int ||
          decoded['payloadLength'] is! int ||
          decoded['sourceVolume'] is! String ||
          decoded['imageName'] is! String) {
        return null;
      }
      return StreamedWimManifest(
        status: decoded['status'] as String,
        payloadOffset: decoded['payloadOffset'] as int,
        payloadLength: decoded['payloadLength'] as int,
        sourceVolume: decoded['sourceVolume'] as String,
        imageName: decoded['imageName'] as String,
        sha256: decoded['sha256'] as String?,
        createdAt: decoded['createdAt'] is String
            ? DateTime.tryParse(decoded['createdAt'] as String)
            : null,
      );
    } catch (_) {
      return null;
    }
  }
}

class StreamedWimSource {
  static const scheme = 'requiem-wim';

  final String devicePath;
  final int payloadOffset;
  final int payloadLength;
  final String? sha256;

  const StreamedWimSource({
    required this.devicePath,
    required this.payloadOffset,
    required this.payloadLength,
    this.sha256,
  });

  Uri get uri => Uri(
    scheme: scheme,
    path: devicePath,
    queryParameters: {
      'offset': payloadOffset.toString(),
      'length': payloadLength.toString(),
      'sha256': ?sha256,
    },
  );

  static StreamedWimSource? tryParse(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != scheme) return null;
    final offset = int.tryParse(uri.queryParameters['offset'] ?? '');
    final length = int.tryParse(uri.queryParameters['length'] ?? '');
    if (uri.path.isEmpty || offset == null || length == null) return null;
    return StreamedWimSource(
      devicePath: uri.path,
      payloadOffset: offset,
      payloadLength: length,
      sha256: uri.queryParameters['sha256'],
    );
  }
}
