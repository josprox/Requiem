import 'dart:convert';
import 'dart:io';

import 'runtime_storage_service.dart';

class RuntimeArchive {
  final Uri uri;
  final String sha256;
  final String executable;

  const RuntimeArchive({
    required this.uri,
    required this.sha256,
    required this.executable,
  });
}

/// Consulta catálogos publicados por los propios proyectos. No contiene una
/// lista de versiones embebida, por lo que nuevas versiones aparecen sin
/// recompilar Requiem.
class RuntimeCatalogService {
  final HttpClient _client;
  final Map<String, ({DateTime loadedAt, List<String> versions})> _cache = {};

  static const _cacheLifetime = Duration(minutes: 15);

  RuntimeCatalogService({HttpClient? client})
    : _client = client ?? HttpClient();

  Future<List<String>> versionsFor(
    String runtimeId, {
    bool refresh = false,
  }) async {
    final cached = _cache[runtimeId];
    if (!refresh &&
        cached != null &&
        DateTime.now().difference(cached.loadedAt) < _cacheLifetime) {
      return cached.versions;
    }
    final versions = switch (runtimeId) {
      'php' => _php(),
      'python' => _python(),
      'java' => _java(),
      'node' => _node(),
      'dotnet' => _dotnet(),
      'go' => _go(),
      'rust' => _rust(),
      'ruby' => _githubReleases(
        'oneclick/rubyinstaller2',
        RegExp(r'([0-9]+(?:\.[0-9]+){2}-[0-9]+)'),
      ),
      'deno' => _githubReleases(
        'denoland/deno',
        RegExp(r'^v?([0-9]+(?:\.[0-9]+){2})$'),
      ),
      'bun' => _githubReleases(
        'oven-sh/bun',
        RegExp(r'^bun-v([0-9]+(?:\.[0-9]+){2})$'),
      ),
      'zig' => _zig(),
      'llvm' => _githubReleases(
        'llvm/llvm-project',
        RegExp(r'^llvmorg-([0-9]+(?:\.[0-9]+){2})$'),
      ),
      'powershell' => _githubReleases(
        'PowerShell/PowerShell',
        RegExp(r'^v([0-9]+(?:\.[0-9]+){2})$'),
      ),
      'mysql' => _mysql(),
      'postgresql' => _postgresql(),
      'mariadb' => _mariaDb(),
      _ => Future.value(<String>[]),
    };
    final sorted = sortRuntimeVersions(await versions);
    _cache[runtimeId] = (loadedAt: DateTime.now(), versions: sorted);
    return sorted;
  }

  Future<dynamic> _json(String url) async {
    final request = await _client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.userAgentHeader, 'Requiem-Installer');
    final response = await request.close().timeout(const Duration(seconds: 20));
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'Catálogo HTTP ${response.statusCode}',
        uri: Uri.parse(url),
      );
    }
    return jsonDecode(body);
  }

  Future<String> _text(String url) async {
    final request = await _client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.userAgentHeader, 'Requiem-Installer');
    final response = await request.close().timeout(const Duration(seconds: 20));
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'Catálogo HTTP ${response.statusCode}',
        uri: Uri.parse(url),
      );
    }
    return body;
  }

  Future<List<String>> _php() async {
    final data =
        await _json('https://windows.php.net/downloads/releases/releases.json')
            as Map<String, dynamic>;
    return data.values
        .whereType<Map<String, dynamic>>()
        .map((release) => release['version']?.toString())
        .whereType<String>()
        .toList();
  }

  Future<RuntimeArchive?> archiveFor({
    required String runtimeId,
    required String version,
    required RuntimePlatformInfo platform,
    bool threadSafe = false,
  }) async {
    if (runtimeId != 'php' ||
        platform.operatingSystem != RuntimeOperatingSystem.windows ||
        !const {
          RuntimeArchitecture.x64,
          RuntimeArchitecture.x86,
        }.contains(platform.architecture)) {
      return null;
    }
    final data =
        await _json('https://windows.php.net/downloads/releases/releases.json')
            as Map<String, dynamic>;
    final release = data.values.whereType<Map<String, dynamic>>().firstWhere(
      (candidate) => candidate['version']?.toString() == version,
      orElse: () => const {},
    );
    final architecture = platform.architecture == RuntimeArchitecture.x64
        ? 'x64'
        : 'x86';
    final buildPrefix = threadSafe ? 'ts-' : 'nts-';
    final build = release.entries
        .where(
          (entry) =>
              entry.key.startsWith(buildPrefix) &&
              entry.key.endsWith('-$architecture') &&
              entry.value is Map<String, dynamic>,
        )
        .map((entry) => entry.value as Map<String, dynamic>)
        .firstOrNull;
    final zip = build?['zip'];
    if (zip is! Map<String, dynamic>) return null;
    final fileName = zip['path']?.toString();
    final checksum = zip['sha256']?.toString();
    if (fileName == null || checksum == null) return null;
    return RuntimeArchive(
      uri: Uri.parse('https://windows.php.net/downloads/releases/$fileName'),
      sha256: checksum,
      executable: 'php.exe',
    );
  }

  Future<RuntimeArchive?> miseBinaryFor(RuntimePlatformInfo platform) async {
    if (!const {
          RuntimeOperatingSystem.windows,
          RuntimeOperatingSystem.linux,
          RuntimeOperatingSystem.macos,
        }.contains(platform.operatingSystem) ||
        !const {
          RuntimeArchitecture.x64,
          RuntimeArchitecture.arm64,
        }.contains(platform.architecture)) {
      return null;
    }
    final data =
        await _json('https://api.github.com/repos/jdx/mise/releases/latest')
            as Map<String, dynamic>;
    final version = data['tag_name']?.toString().replaceFirst('v', '');
    if (version == null || version.isEmpty) return null;
    final extension = platform.operatingSystem == RuntimeOperatingSystem.windows
        ? '.exe'
        : '';
    final assetName =
        'mise-v$version-${platform.operatingSystem.name}-${platform.architecture.name}$extension';
    final asset = (data['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .where((candidate) => candidate['name'] == assetName)
        .firstOrNull;
    final url = asset?['browser_download_url']?.toString();
    final digest = asset?['digest']?.toString();
    if (url == null || digest == null || !digest.startsWith('sha256:')) {
      return null;
    }
    return RuntimeArchive(
      uri: Uri.parse(url),
      sha256: digest.substring('sha256:'.length),
      executable: platform.operatingSystem == RuntimeOperatingSystem.windows
          ? 'mise.exe'
          : 'mise',
    );
  }

  Future<List<String>> _python() async {
    final data =
        await _json(
              'https://www.python.org/api/v2/downloads/release/?is_published=true',
            )
            as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .map(
          (release) => RegExp(
            r'Python ([0-9]+(?:\.[0-9]+){2})',
          ).firstMatch(release['name']?.toString() ?? '')?.group(1),
        )
        .whereType<String>()
        .toList();
  }

  Future<List<String>> _java() async {
    final data =
        await _json('https://api.adoptium.net/v3/info/available_releases')
            as Map<String, dynamic>;
    return (data['available_releases'] as List<dynamic>? ?? const [])
        .map((version) => version.toString())
        .toList();
  }

  Future<List<String>> _node() async {
    final data =
        await _json('https://nodejs.org/dist/index.json') as List<dynamic>;
    final newestByMajor = <String, String>{};
    for (final release in data.whereType<Map<String, dynamic>>()) {
      final version = release['version']?.toString().replaceFirst('v', '');
      if (version == null || version.contains('-')) continue;
      newestByMajor.putIfAbsent(version.split('.').first, () => version);
    }
    return newestByMajor.values.toList();
  }

  Future<List<String>> _dotnet() async {
    final data =
        await _json(
              'https://dotnetcli.blob.core.windows.net/dotnet/release-metadata/releases-index.json',
            )
            as Map<String, dynamic>;
    return (data['releases-index'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((release) => release['latest-sdk']?.toString())
        .whereType<String>()
        .toList();
  }

  Future<List<String>> _go() async {
    final data =
        await _json('https://go.dev/dl/?mode=json&include=all')
            as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .where((release) => release['stable'] == true)
        .map((release) => release['version']?.toString().replaceFirst('go', ''))
        .whereType<String>()
        .toList();
  }

  Future<List<String>> _rust() async {
    final data =
        await _json(
              'https://api.github.com/repos/rust-lang/rust/tags?per_page=100',
            )
            as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .map((release) => release['name']?.toString())
        .whereType<String>()
        .where((version) => RegExp(r'^1\.[0-9]+\.[0-9]+$').hasMatch(version))
        .toList();
  }

  Future<List<String>> _githubReleases(
    String repository,
    RegExp pattern,
  ) async {
    final data =
        await _json(
              'https://api.github.com/repos/$repository/releases?per_page=100',
            )
            as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .where(
          (release) =>
              release['draft'] != true && release['prerelease'] != true,
        )
        .map(
          (release) => pattern
              .firstMatch(release['tag_name']?.toString() ?? '')
              ?.group(1),
        )
        .whereType<String>()
        .toList();
  }

  Future<List<String>> _zig() async {
    final data =
        await _json('https://ziglang.org/download/index.json')
            as Map<String, dynamic>;
    return data.keys
        .where((version) => RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version))
        .toList();
  }

  Future<List<String>> _postgresql() async {
    final data =
        await _json('https://www.postgresql.org/versions.json')
            as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .where((release) => release['supported'] == true)
        .map((release) => '${release['major']}.${release['latestMinor']}')
        .toList();
  }

  Future<List<String>> _mariaDb() async {
    final data =
        await _json('https://downloads.mariadb.org/rest-api/mariadb/')
            as Map<String, dynamic>;
    final majors = (data['major_releases'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((release) => release['release_id']?.toString())
        .whereType<String>()
        .take(8);
    final versions = <String>[];
    for (final major in majors) {
      final branch =
          await _json('https://downloads.mariadb.org/rest-api/mariadb/$major/')
              as Map<String, dynamic>;
      versions.addAll(
        (branch['releases'] as Map<String, dynamic>? ?? const {}).keys,
      );
    }
    return versions;
  }

  Future<List<String>> _mysql() async {
    final html = await _text('https://dev.mysql.com/downloads/mysql/');
    return RegExp(
      r'MySQL Community Server\s+([0-9]+(?:\.[0-9]+){1,2})',
    ).allMatches(html).map((match) => match.group(1)!).toList();
  }
}

List<String> sortRuntimeVersions(Iterable<String> values) {
  final result = values.toSet().toList();
  result.sort((a, b) => compareRuntimeVersions(b, a));
  return result;
}

bool isRuntimeVersionNewer(String candidate, String current) =>
    compareRuntimeVersions(candidate, current) > 0;

int compareRuntimeVersions(String a, String b) {
  final left = RegExp(
    r'\d+',
  ).allMatches(a).map((match) => int.parse(match.group(0)!)).toList();
  final right = RegExp(
    r'\d+',
  ).allMatches(b).map((match) => int.parse(match.group(0)!)).toList();
  for (
    var index = 0;
    index < (left.length > right.length ? left.length : right.length);
    index++
  ) {
    final comparison = (index < left.length ? left[index] : 0).compareTo(
      index < right.length ? right[index] : 0,
    );
    if (comparison != 0) return comparison;
  }
  return 0;
}
