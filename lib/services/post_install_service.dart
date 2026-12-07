import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/post_install_config.dart';
import 'process_service.dart';
import 'program_package_service.dart';
import 'runtime_catalog_service.dart';
import 'runtime_storage_service.dart';
import 'system_info_service.dart';

String normalizeInstalledPackageName(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[®™©]'), '')
    .replaceAll(RegExp(r'[^a-z0-9áéíóúüñ+#.]+'), ' ')
    .trim();

String powershellEncodedCommand(String source) {
  final bytes = <int>[];
  for (final codeUnit in source.codeUnits) {
    bytes
      ..add(codeUnit & 0xff)
      ..add((codeUnit >> 8) & 0xff);
  }
  return base64.encode(bytes);
}

String secureKmsRenewalScript({
  required String kmsHost,
  required int kmsPort,
  required bool renewWindows,
  required bool renewOffice,
}) =>
    r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
$root = Join-Path $env:ProgramData 'JossRed\MigrationTools'
$keyPath = Join-Path $root 'kms-api-key.dpapi'
$logPath = Join-Path $root 'kms-renew.log'
function Write-RequiemLog([string]$message) {
  Add-Content -LiteralPath $logPath -Encoding UTF8 -Value "[$(Get-Date -Format s)] $message"
}
try {
  $protected = [System.Convert]::FromBase64String((Get-Content -LiteralPath $keyPath -Raw).Trim())
  $keyBytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
    $protected,
    $null,
    [System.Security.Cryptography.DataProtectionScope]::LocalMachine
  )
  $apiKey = [System.Text.Encoding]::UTF8.GetString($keyBytes)
  if ($apiKey -notmatch '^rq_([^_]+)_(.+)$') { throw 'La clave API cifrada no tiene un formato válido.' }
  $tokenId = $Matches[1]
  $baseUri = 'http://__KMS_HOST__:__KMS_PORT__'
  $challenge = Invoke-RestMethod -Method Get -Uri "$baseUri/api/v1/kms-access/challenge" -DisableKeepAlive
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($apiKey))
  $hmac = [System.Security.Cryptography.HMACSHA256]::new($digest)
  $proofBytes = $hmac.ComputeHash([System.Text.Encoding]::UTF8.GetBytes([string]$challenge.nonce))
  $proof = [System.Convert]::ToBase64String($proofBytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
  $body = @{ tokenId = $tokenId; nonce = [string]$challenge.nonce; proof = $proof } | ConvertTo-Json -Compress
  Invoke-RestMethod -Method Post -Uri "$baseUri/api/v1/kms-access/authorize" -ContentType 'application/json' -Body $body -DisableKeepAlive | Out-Null
  Write-RequiemLog 'Acceso KMS autorizado.'

  if (__RENEW_WINDOWS__) {
    $slmgr = Join-Path $env:WINDIR 'System32\slmgr.vbs'
    & cscript.exe //nologo $slmgr /skms '__KMS_HOST__:__KMS_PORT__' 2>&1 | ForEach-Object { Write-RequiemLog $_ }
    & cscript.exe //nologo $slmgr /ato 2>&1 | ForEach-Object { Write-RequiemLog $_ }
  }
  if (__RENEW_OFFICE__) {
    $roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ }
    foreach ($programRoot in $roots) {
      foreach ($relative in @('Microsoft Office\Office16\ospp.vbs', 'Microsoft Office\Office15\ospp.vbs', 'Microsoft Office\root\Office16\ospp.vbs')) {
        $ospp = Join-Path $programRoot $relative
        if (-not (Test-Path -LiteralPath $ospp -PathType Leaf)) { continue }
        & cscript.exe //nologo $ospp '/sethst:__KMS_HOST__' 2>&1 | ForEach-Object { Write-RequiemLog $_ }
        & cscript.exe //nologo $ospp '/setprt:__KMS_PORT__' 2>&1 | ForEach-Object { Write-RequiemLog $_ }
        & cscript.exe //nologo $ospp /act 2>&1 | ForEach-Object { Write-RequiemLog $_ }
      }
    }
  }
  Write-RequiemLog 'Renovación terminada.'
} catch {
  Write-RequiemLog "ERROR: $($_.Exception.Message)"
  exit 1
} finally {
  if ($hmac) { $hmac.Dispose() }
  if ($sha) { $sha.Dispose() }
  if ($keyBytes) { [System.Array]::Clear($keyBytes, 0, $keyBytes.Length) }
  $apiKey = $null
}
'''
        .replaceAll('__KMS_HOST__', kmsHost.replaceAll("'", "''"))
        .replaceAll('__KMS_PORT__', '$kmsPort')
        .replaceAll('__RENEW_WINDOWS__', renewWindows ? r'$true' : r'$false')
        .replaceAll('__RENEW_OFFICE__', renewOffice ? r'$true' : r'$false');

bool isPackageDetectedExactly(
  PostInstallPackage package,
  Set<String> exportedIds,
  Set<String> installedNames,
) {
  final wingetId = package.wingetId.toLowerCase();
  if (wingetId.isNotEmpty && exportedIds.contains(wingetId)) return true;
  final exactNames = {
    package.name,
    ...package.detectNames,
  }.map(normalizeInstalledPackageName).toSet();
  return exactNames.any(installedNames.contains);
}

List<String> parseWingetVersions(String output) {
  final versionPattern = RegExp(r'^\s*([0-9]+(?:[.][0-9A-Za-z+_-]+)+)\s*$');
  return output
      .split(RegExp(r'[\r\n]+'))
      .map(versionPattern.firstMatch)
      .whereType<RegExpMatch>()
      .map((match) => match.group(1)!)
      .toSet()
      .toList();
}

String windowsPathToMsysPath(String value) {
  final normalized = value.replaceAll('\\', '/');
  final drive = RegExp(r'^([A-Za-z]):/(.*)$').firstMatch(normalized);
  if (drive == null) return normalized;
  return '/${drive.group(1)!.toLowerCase()}/${drive.group(2)}';
}

String windowsBashRuntimeProfileBlock(String runtimeId, String directory) {
  final variable = 'REQUIEM_${runtimeId.toUpperCase()}_HOME';
  final value = windowsPathToMsysPath(directory).replaceAll("'", "'\\''");
  return '''# >>> requiem:$runtimeId >>>
export $variable='$value'
export PATH="\$$variable:\$PATH"
# <<< requiem:$runtimeId <<<''';
}

String windowsPowerShellRuntimeProfileBlock(
  String runtimeId,
  String directory,
) {
  final variable = 'REQUIEM_${runtimeId.toUpperCase()}_HOME';
  final value = directory.replaceAll("'", "''");
  return '''# >>> requiem:$runtimeId >>>
\$env:$variable = '$value'
\$requiemPathParts = @(\$env:Path -split ';' | Where-Object { \$_ -and \$_ -ne \$env:$variable })
\$env:Path = "\$env:$variable;\$(\$requiemPathParts -join ';')"
# <<< requiem:$runtimeId <<<''';
}

String windowsCmdRuntimeProfile(String runtimeId, String directory) {
  final variable = 'REQUIEM_${runtimeId.toUpperCase()}_HOME';
  return '''@echo off
set "$variable=$directory"
set "PATH=%$variable%;%PATH%"
''';
}

class RuntimeInstallation {
  final String version;
  final String path;
  final String source;
  final bool isDefault;

  const RuntimeInstallation({
    required this.version,
    required this.path,
    required this.source,
    required this.isDefault,
  });

  bool get isManaged => isManagedRuntimePath(path);
}

class EcosystemTool {
  final String id;
  final String runtimeId;
  final String name;
  final String description;
  final String command;
  final String installer;
  final String package;

  const EcosystemTool({
    required this.id,
    required this.runtimeId,
    required this.name,
    required this.description,
    required this.command,
    required this.installer,
    required this.package,
  });
}

const ecosystemTools = <EcosystemTool>[
  EcosystemTool(
    id: 'composer',
    runtimeId: 'php',
    name: 'Composer',
    description: 'Gestor de dependencias oficial para PHP',
    command: 'composer',
    installer: 'composer-bootstrap',
    package: '',
  ),
  EcosystemTool(
    id: 'laravel',
    runtimeId: 'php',
    name: 'Laravel Installer',
    description: 'Crea proyectos Laravel desde la terminal',
    command: 'laravel',
    installer: 'composer',
    package: 'laravel/installer',
  ),
  EcosystemTool(
    id: 'phpstan',
    runtimeId: 'php',
    name: 'PHPStan',
    description: 'Análisis estático para proyectos PHP',
    command: 'phpstan',
    installer: 'composer',
    package: 'phpstan/phpstan',
  ),
  EcosystemTool(
    id: 'phpunit',
    runtimeId: 'php',
    name: 'PHPUnit',
    description: 'Ejecución de pruebas para proyectos PHP',
    command: 'phpunit',
    installer: 'composer',
    package: 'phpunit/phpunit',
  ),
  EcosystemTool(
    id: 'pipx',
    runtimeId: 'python',
    name: 'pipx',
    description: 'Instala aplicaciones Python en entornos aislados',
    command: 'pipx',
    installer: 'python',
    package: 'pipx',
  ),
  EcosystemTool(
    id: 'poetry',
    runtimeId: 'python',
    name: 'Poetry',
    description: 'Dependencias, entornos y publicación de paquetes',
    command: 'poetry',
    installer: 'python',
    package: 'poetry',
  ),
  EcosystemTool(
    id: 'uv',
    runtimeId: 'python',
    name: 'uv',
    description: 'Gestor de paquetes y entornos Python de alto rendimiento',
    command: 'uv',
    installer: 'python',
    package: 'uv',
  ),
  EcosystemTool(
    id: 'ruff',
    runtimeId: 'python',
    name: 'Ruff',
    description: 'Linter y formateador para Python',
    command: 'ruff',
    installer: 'python',
    package: 'ruff',
  ),
  EcosystemTool(
    id: 'maven',
    runtimeId: 'java',
    name: 'Maven',
    description: 'Construcción y dependencias para JVM',
    command: 'mvn',
    installer: 'mise',
    package: 'maven',
  ),
  EcosystemTool(
    id: 'gradle',
    runtimeId: 'java',
    name: 'Gradle',
    description: 'Automatización de compilaciones JVM',
    command: 'gradle',
    installer: 'mise',
    package: 'gradle',
  ),
  EcosystemTool(
    id: 'ant',
    runtimeId: 'java',
    name: 'Apache Ant',
    description: 'Herramienta clásica de compilación Java',
    command: 'ant',
    installer: 'mise',
    package: 'ant',
  ),
  EcosystemTool(
    id: 'pnpm',
    runtimeId: 'node',
    name: 'pnpm',
    description: 'Gestor de paquetes rápido y eficiente',
    command: 'pnpm',
    installer: 'npm',
    package: 'pnpm',
  ),
  EcosystemTool(
    id: 'yarn',
    runtimeId: 'node',
    name: 'Yarn',
    description: 'Gestor de paquetes para JavaScript',
    command: 'yarn',
    installer: 'npm',
    package: 'yarn',
  ),
  EcosystemTool(
    id: 'typescript',
    runtimeId: 'node',
    name: 'TypeScript',
    description: 'Compilador de TypeScript',
    command: 'tsc',
    installer: 'npm',
    package: 'typescript',
  ),
  EcosystemTool(
    id: 'eslint',
    runtimeId: 'node',
    name: 'ESLint',
    description: 'Análisis estático para JavaScript y TypeScript',
    command: 'eslint',
    installer: 'npm',
    package: 'eslint',
  ),
  EcosystemTool(
    id: 'dotnet-ef',
    runtimeId: 'dotnet',
    name: 'EF Core Tools',
    description: 'Migraciones y scaffolding de Entity Framework',
    command: 'dotnet-ef',
    installer: 'dotnet',
    package: 'dotnet-ef',
  ),
  EcosystemTool(
    id: 'dotnet-format',
    runtimeId: 'dotnet',
    name: 'dotnet format',
    description: 'Formatea proyectos .NET',
    command: 'dotnet-format',
    installer: 'dotnet',
    package: 'dotnet-format',
  ),
  EcosystemTool(
    id: 'delve',
    runtimeId: 'go',
    name: 'Delve',
    description: 'Depurador para Go',
    command: 'dlv',
    installer: 'go',
    package: 'github.com/go-delve/delve/cmd/dlv@latest',
  ),
  EcosystemTool(
    id: 'golangci-lint',
    runtimeId: 'go',
    name: 'golangci-lint',
    description: 'Colección de analizadores para Go',
    command: 'golangci-lint',
    installer: 'go',
    package: 'github.com/golangci/golangci-lint/cmd/golangci-lint@latest',
  ),
  EcosystemTool(
    id: 'air',
    runtimeId: 'go',
    name: 'Air',
    description: 'Recarga automática para aplicaciones Go',
    command: 'air',
    installer: 'go',
    package: 'github.com/air-verse/air@latest',
  ),
  EcosystemTool(
    id: 'cargo-edit',
    runtimeId: 'rust',
    name: 'cargo-edit',
    description: 'Añade y administra dependencias desde Cargo',
    command: 'cargo-add',
    installer: 'cargo',
    package: 'cargo-edit',
  ),
  EcosystemTool(
    id: 'cargo-watch',
    runtimeId: 'rust',
    name: 'cargo-watch',
    description: 'Ejecuta tareas al cambiar archivos Rust',
    command: 'cargo-watch',
    installer: 'cargo',
    package: 'cargo-watch',
  ),
  EcosystemTool(
    id: 'cargo-audit',
    runtimeId: 'rust',
    name: 'cargo-audit',
    description: 'Audita vulnerabilidades en dependencias Rust',
    command: 'cargo-audit',
    installer: 'cargo',
    package: 'cargo-audit',
  ),
  EcosystemTool(
    id: 'bundler',
    runtimeId: 'ruby',
    name: 'Bundler',
    description: 'Dependencias reproducibles para Ruby',
    command: 'bundle',
    installer: 'gem',
    package: 'bundler',
  ),
  EcosystemTool(
    id: 'rails',
    runtimeId: 'ruby',
    name: 'Rails',
    description: 'Framework web para Ruby',
    command: 'rails',
    installer: 'gem',
    package: 'rails',
  ),
  EcosystemTool(
    id: 'rubocop',
    runtimeId: 'ruby',
    name: 'RuboCop',
    description: 'Estilo y análisis estático para Ruby',
    command: 'rubocop',
    installer: 'gem',
    package: 'rubocop',
  ),
  EcosystemTool(
    id: 'deployctl',
    runtimeId: 'deno',
    name: 'deployctl',
    description: 'CLI para desplegar proyectos Deno',
    command: 'deployctl',
    installer: 'deno',
    package: 'jsr:@deno/deployctl',
  ),
  EcosystemTool(
    id: 'biome-bun',
    runtimeId: 'bun',
    name: 'Biome',
    description: 'Formateador y linter para proyectos Bun',
    command: 'biome',
    installer: 'bun',
    package: '@biomejs/biome',
  ),
  EcosystemTool(
    id: 'zls',
    runtimeId: 'zig',
    name: 'ZLS',
    description: 'Servidor de lenguaje para Zig',
    command: 'zls',
    installer: 'mise',
    package: 'zls',
  ),
  EcosystemTool(
    id: 'cmake',
    runtimeId: 'llvm',
    name: 'CMake',
    description: 'Generador de sistemas de compilación C/C++',
    command: 'cmake',
    installer: 'mise',
    package: 'cmake',
  ),
  EcosystemTool(
    id: 'ninja',
    runtimeId: 'llvm',
    name: 'Ninja',
    description: 'Sistema de compilación rápido para C/C++',
    command: 'ninja',
    installer: 'mise',
    package: 'ninja',
  ),
  EcosystemTool(
    id: 'conan',
    runtimeId: 'llvm',
    name: 'Conan',
    description: 'Gestor de paquetes para C y C++',
    command: 'conan',
    installer: 'python',
    package: 'conan',
  ),
  EcosystemTool(
    id: 'psscriptanalyzer',
    runtimeId: 'powershell',
    name: 'PSScriptAnalyzer',
    description: 'Análisis estático para PowerShell',
    command: 'Invoke-ScriptAnalyzer',
    installer: 'powershell-module',
    package: 'PSScriptAnalyzer',
  ),
  EcosystemTool(
    id: 'pester',
    runtimeId: 'powershell',
    name: 'Pester',
    description: 'Framework de pruebas para PowerShell',
    command: 'Invoke-Pester',
    installer: 'powershell-module',
    package: 'Pester',
  ),
  EcosystemTool(
    id: 'mysqlsh',
    runtimeId: 'mysql',
    name: 'MySQL Shell',
    description: 'Cliente avanzado y scripting para MySQL',
    command: 'mysqlsh',
    installer: 'winget',
    package: 'Oracle.MySQLShell',
  ),
  EcosystemTool(
    id: 'mycli',
    runtimeId: 'mysql',
    name: 'mycli',
    description: 'Cliente MySQL con autocompletado',
    command: 'mycli',
    installer: 'python',
    package: 'mycli',
  ),
  EcosystemTool(
    id: 'pgcli',
    runtimeId: 'postgresql',
    name: 'pgcli',
    description: 'Cliente PostgreSQL con autocompletado',
    command: 'pgcli',
    installer: 'python',
    package: 'pgcli',
  ),
  EcosystemTool(
    id: 'pgformatter',
    runtimeId: 'postgresql',
    name: 'pgFormatter',
    description: 'Formateador de SQL para PostgreSQL',
    command: 'pg_format',
    installer: 'winget',
    package: 'darold.pgFormatter',
  ),
  EcosystemTool(
    id: 'mariadb-dump',
    runtimeId: 'mariadb',
    name: 'MariaDB Backup CLI',
    description: 'Herramientas de respaldo incluidas con MariaDB',
    command: 'mariadb-dump',
    installer: 'bundled',
    package: '',
  ),
];

String? findEcosystemToolExecutable(
  EcosystemTool tool,
  Iterable<String> roots,
) {
  final names = <String>{
    tool.command,
    '${tool.command}.exe',
    '${tool.command}.cmd',
    '${tool.command}.bat',
  };
  for (final root in roots) {
    for (final name in names) {
      final candidate = File(p.join(root, name));
      if (candidate.existsSync()) return p.normalize(candidate.path);
    }
  }
  return null;
}

String runtimeInstallationRoot(String runtimeId, String executablePath) {
  final context = RegExp(r'^(?:[A-Za-z]:[\\/]|\\\\)').hasMatch(executablePath)
      ? p.Context(style: p.Style.windows)
      : p.context;
  final binaryDirectory = context.dirname(executablePath);
  return switch (runtimeId) {
    'java' || 'rust' || 'mysql' || 'postgresql' || 'mariadb'
        when context.basename(binaryDirectory).toLowerCase() == 'bin' =>
      context.dirname(binaryDirectory),
    'dotnet' => executablePath,
    _ => binaryDirectory,
  };
}

bool canMigrateRuntimeInstallation(
  DevelopmentRuntime runtime,
  RuntimeInstallation installation,
) {
  if (!Platform.isWindows) return false;
  return runtime.category == 'Lenguajes' &&
      runtime.id != 'dotnet' &&
      const {'php', 'python', 'java', 'node'}.contains(runtime.id);
}

bool canUpdateRuntimeInstallationInPlace(
  DevelopmentRuntime runtime,
  RuntimeInstallation installation, {
  bool? windows,
}) {
  if (!(windows ?? Platform.isWindows) ||
      runtime.id != 'php' ||
      installation.isManaged) {
    return false;
  }
  final path = installation.path.replaceAll('/', '\\').toLowerCase();
  return path.endsWith(r'\php\php.exe') &&
      (path.contains(r'\xampp\') ||
          path.contains(r'\laragon\') ||
          path.contains(r'\wamp64\') ||
          path.contains(r'\wamp\'));
}

bool canUpdateRuntimeInstallation(
  DevelopmentRuntime runtime,
  RuntimeInstallation installation,
) => runtime.category == 'Lenguajes';

bool canRemoveRuntimeInstallation(
  DevelopmentRuntime runtime,
  RuntimeInstallation installation, {
  bool? windows,
}) {
  if (!(windows ?? Platform.isWindows)) {
    return installation.isManaged &&
        runtime.category == 'Lenguajes' &&
        installation.source.toLowerCase().contains('mise');
  }
  return installation.isManaged ||
      (runtime.category == 'Lenguajes' &&
          const {'php', 'python', 'java', 'node'}.contains(runtime.id));
}

List<RuntimeInstallation> parseRuntimeInstallations(String output) {
  if (output.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(output.trim());
    final values = decoded is List ? decoded : [decoded];
    final installations = values
        .whereType<Map>()
        .map(
          (value) => RuntimeInstallation(
            version: value['Version']?.toString().trim().isNotEmpty == true
                ? value['Version'].toString().trim()
                : 'Desconocida',
            path: value['Path']?.toString().trim() ?? '',
            source: value['Source']?.toString().trim().isNotEmpty == true
                ? value['Source'].toString().trim()
                : 'Sistema',
            isDefault: value['IsDefault'] == true,
          ),
        )
        .where((installation) => installation.path.isNotEmpty)
        .toList();
    installations.sort((a, b) {
      if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
      return b.version.compareTo(a.version);
    });
    return installations;
  } catch (_) {
    return const [];
  }
}

String runtimeWingetId(String runtimeId, String baseId, String version) {
  final numbers = RegExp(r'^([0-9]+)(?:\.([0-9]+))?').firstMatch(version);
  final major = numbers?.group(1);
  final minor = numbers?.group(2);
  return switch (runtimeId) {
    'php' when major != null && minor != null => 'PHP.PHP.$major.$minor',
    'python' when major != null && minor != null =>
      'Python.Python.$major.$minor',
    'java' when major != null => 'EclipseAdoptium.Temurin.$major.JDK',
    'dotnet' when major != null => 'Microsoft.DotNet.SDK.$major',
    'postgresql' when major != null => 'PostgreSQL.PostgreSQL.$major',
    'ruby' when major != null && minor != null =>
      'RubyInstallerTeam.RubyWithDevKit.$major.$minor',
    _ => baseId,
  };
}

class KmsEndpoint {
  final String host;
  final int port;

  const KmsEndpoint(this.host, this.port);

  String get address => '$host:$port';

  static KmsEndpoint? tryParse(String value) {
    final input = value.trim();
    if (input.isEmpty) return null;
    final uri = Uri.tryParse(input.contains('://') ? input : 'tcp://$input');
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    final port = uri.hasPort ? uri.port : 1688;
    if (port < 1 || port > 65535) return null;
    return KmsEndpoint(uri.host, port);
  }
}

/// Parte pública de una clave API emitida por el servidor corporativo.
///
/// El servidor sigue siendo la autoridad que valida la credencial. Esta
/// lectura local sólo separa el identificador público necesario para la
/// prueba HMAC y admite identificadores de versiones anteriores o futuras
/// sin acoplar Requiem a una longitud hexadecimal concreta.
class RequiemApiKey {
  final String value;
  final String tokenId;

  const RequiemApiKey._(this.value, this.tokenId);

  static RequiemApiKey? tryParse(String input) {
    final value = input.trim();
    if (!value.startsWith('rq_')) return null;

    final separator = value.indexOf('_', 3);
    if (separator < 0) return null;

    final tokenId = value.substring(3, separator);
    final secret = value.substring(separator + 1);
    final validTokenId = RegExp(r'^[A-Za-z0-9-]{8,128}$').hasMatch(tokenId);
    final validSecret = secret.length >= 16 && !RegExp(r'\s').hasMatch(secret);
    if (!validTokenId || !validSecret) return null;

    return RequiemApiKey._(value, tokenId);
  }
}

class PostInstallService {
  final ProcessService _processService = ProcessService();
  final SystemInfoService _systemInfoService = SystemInfoService();
  final RuntimeCatalogService _runtimeCatalog = RuntimeCatalogService();
  late final ProgramPackageService _programPackages = ProgramPackageService(
    _processService,
  );
  final Map<String, ({DateTime loadedAt, List<RuntimeInstallation> items})>
  _installationCache = {};
  final Map<String, ({DateTime loadedAt, RuntimeInstallation? installation})>
  _ecosystemToolCache = {};

  /// Aplica configuraciones del sistema adaptadas a la edición detectada
  Stream<String> configureSystemByEdition() async* {
    if (!Platform.isWindows) {
      yield 'Esta función solo está disponible en Windows.';
      return;
    }

    final edition = await _systemInfoService.getWindowsEdition();
    final productName = await _systemInfoService.getWindowsProductName();

    yield 'Edición detectada: ${productName ?? "Desconocido"} ($edition)';

    switch (edition?.toLowerCase()) {
      case 'core':
        yield* _configureHomeEdition();
        break;
      case 'professional':
        yield* _configureProEdition();
        break;
      case 'enterprise':
        yield* _configureEnterpriseEdition();
        break;
      default:
        yield 'Aplicando configuración estándar para ediciones generales.';
        yield* _configureGenericEdition();
        break;
    }
  }

  Stream<String> _configureHomeEdition() async* {
    yield 'Aplicando optimizaciones específicas para Windows Home...';
  }

  Stream<String> _configureProEdition() async* {
    yield 'Aplicando optimizaciones específicas para Windows Pro...';
  }

  Stream<String> _configureEnterpriseEdition() async* {
    yield 'Aplicando optimizaciones corporativas para Windows Enterprise...';
  }

  Stream<String> _configureGenericEdition() async* {
    yield 'Aplicando configuración base...';
  }

  Future<bool> get hasWinget async {
    final result = await _processService.run('where.exe', ['winget']);
    return result.exitCode == 0;
  }

  Future<String?> checkKmsEndpoint(String kmsHost, {int port = 1688}) async {
    try {
      final addresses = await InternetAddress.lookup(kmsHost)
          .timeout(const Duration(seconds: 8));
      if (addresses.isEmpty) {
        return 'El servidor KMS no tiene una direccion DNS valida.';
      }
      final socket = await Socket.connect(
        kmsHost,
        port,
        timeout: const Duration(seconds: 8),
      );
      await socket.close();
      return null;
    } on SocketException catch (error) {
      return 'No se puede conectar a $kmsHost:$port (${error.message}). '
          'Revisa firewall, publicacion TCP y que el DNS no use proxy.';
    } on TimeoutException {
      return 'Tiempo de espera agotado al conectar con $kmsHost:$port. '
          'El puerto TCP parece cerrado o filtrado.';
    } catch (error) {
      return 'No se pudo comprobar $kmsHost:$port: $error';
    }
  }

  /// Autoriza temporalmente la IP del equipo sin transmitir ni guardar la
  /// clave API. El servidor entrega un nonce de un solo uso y valida HMAC.
  Future<String?> authorizeKmsAccess({
    required String kmsHost,
    required String apiKey,
    int port = 1688,
  }) async {
    final parsedApiKey = RequiemApiKey.tryParse(apiKey);
    if (parsedApiKey == null) {
      return 'Escribe una clave API de Requiem válida.';
    }
    final safeApiKey = parsedApiKey.value;
    final tokenId = parsedApiKey.tokenId;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final challengeUri = Uri(
        scheme: 'http',
        host: kmsHost,
        port: port,
        path: '/api/v1/kms-access/challenge',
      );
      final challengeRequest = await client.getUrl(challengeUri);
      challengeRequest.headers.set(
        HttpHeaders.acceptHeader,
        'application/json',
      );
      challengeRequest.headers.set(HttpHeaders.connectionHeader, 'close');
      final challengeResponse = await challengeRequest.close().timeout(
        const Duration(seconds: 10),
      );
      final challengeBody = await utf8.decoder.bind(challengeResponse).join();
      if (challengeResponse.statusCode != HttpStatus.ok) {
        return _kmsAuthorizationError(
          challengeBody,
          challengeResponse.statusCode,
        );
      }

      final challengeJson = jsonDecode(challengeBody) as Map<String, dynamic>;
      final nonce = challengeJson['nonce']?.toString() ?? '';
      if (nonce.isEmpty) return 'El servidor devolvió un reto inválido.';

      final apiKeyDigest = sha256.convert(utf8.encode(safeApiKey)).bytes;
      final proofBytes = Hmac(
        sha256,
        apiKeyDigest,
      ).convert(utf8.encode(nonce)).bytes;
      final proof = base64Url.encode(proofBytes).replaceAll('=', '');
      final authorizeUri = challengeUri.replace(
        path: '/api/v1/kms-access/authorize',
      );
      final authorizeRequest = await client.postUrl(authorizeUri);
      authorizeRequest.headers.contentType = ContentType.json;
      authorizeRequest.headers.set(HttpHeaders.connectionHeader, 'close');
      authorizeRequest.write(
        jsonEncode({'tokenId': tokenId, 'nonce': nonce, 'proof': proof}),
      );
      final authorizeResponse = await authorizeRequest.close().timeout(
        const Duration(seconds: 10),
      );
      final authorizeBody = await utf8.decoder.bind(authorizeResponse).join();
      if (authorizeResponse.statusCode != HttpStatus.ok) {
        return _kmsAuthorizationError(
          authorizeBody,
          authorizeResponse.statusCode,
        );
      }
      return null;
    } on SocketException catch (error) {
      return 'No se pudo solicitar autorización a $kmsHost:$port (${error.message}).';
    } on TimeoutException {
      return 'El servidor tardó demasiado en responder a la autorización.';
    } on FormatException {
      return 'El servidor devolvió una respuesta de autorización inválida.';
    } catch (error) {
      return 'No se pudo autorizar la activación: $error';
    } finally {
      client.close(force: true);
    }
  }

  String _kmsAuthorizationError(String body, int statusCode) {
    try {
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final message = decoded['error']?.toString();
      if (message != null && message.isNotEmpty) return message;
    } catch (_) {
      // La respuesta puede ser HTML si un proxy intercepta la solicitud.
    }
    return 'Autorización rechazada por el servidor (HTTP $statusCode).';
  }

  Stream<String> activateWindowsKms({
    required String kmsHost,
    int kmsPort = 1688,
    required bool createRenewalTask,
  }) async* {
    if (!Platform.isWindows) {
      yield 'Windows KMS solo se ejecuta en Windows.';
      return;
    }

    final endpointError = await checkKmsEndpoint(kmsHost, port: kmsPort);
    if (endpointError != null) {
      yield 'ERROR KMS: $endpointError';
      return;
    }

    final edition = await _systemInfoService.getWindowsEdition();
    final build = await _systemInfoService.getWindowsBuild();
    final product = windowsKmsProductForEdition(edition, build);
    yield 'Windows detectado: ${edition ?? "desconocido"}, build ${build ?? "desconocido"}.';
    if (product == null) {
      yield edition?.toLowerCase().startsWith('core') == true
          ? 'Windows Home/Core no admite activacion KMS por volumen; no se modifico la licencia.'
          : 'No existe una GVLK compatible configurada para esta edicion; no se modifico la licencia.';
      return;
    }

    final slmgr = p.join(
      Platform.environment['WINDIR'] ?? r'C:\Windows',
      'System32',
      'slmgr.vbs',
    );
    yield 'Configurando Windows KMS: ${product.name} -> $kmsHost';

    yield* _runCscriptCommandsElevated(
      [
        [slmgr, '/ipk', product.key],
        [slmgr, '/skms', '$kmsHost:$kmsPort'],
        [slmgr, '/ato'],
      ],
      label: 'Activación de Windows',
    );

  }

  Stream<String> activateOfficeKms({
    required String kmsHost,
    int kmsPort = 1688,
    required bool createRenewalTask,
    OfficeDeploymentOption? option,
  }) async* {
    if (!Platform.isWindows) {
      yield 'Office KMS solo se ejecuta en Windows.';
      return;
    }

    final endpointError = await checkKmsEndpoint(kmsHost, port: kmsPort);
    if (endpointError != null) {
      yield 'ERROR KMS: $endpointError';
      return;
    }

    final osppFiles = _findOsppScripts();
    if (osppFiles.isEmpty) {
      yield 'No se encontró ospp.vbs. Office de volumen no parece estar instalado.';
      return;
    }

    yield 'Configurando la licencia por volumen de Office detectada -> $kmsHost';
    if (option != null) yield 'Versión seleccionada: ${option.name}';
    final commands = <List<String>>[];
    for (final ospp in osppFiles) {
      if (option != null) {
        commands.add([ospp, '/inpkey:${option.kmsProduct.key}']);
      }
      commands.addAll([
        [ospp, '/sethst:$kmsHost'],
        [ospp, '/setprt:$kmsPort'],
        [ospp, '/act'],
      ]);
    }
    yield* _runCscriptCommandsElevated(
      commands,
      label: 'Activación de Microsoft Office',
    );

  }

  Stream<String> installOfficeWithOdt({
    required OfficeDeploymentOption option,
    required String kmsHost,
    int kmsPort = 1688,
    required String activationApiKey,
    required bool createRenewalTask,
  }) async* {
    if (!Platform.isWindows) {
      yield 'Office ODT solo se ejecuta en Windows.';
      return;
    }

    final programData =
        Platform.environment['ProgramData'] ?? r'C:\ProgramData';
    final workDir = Directory(
      p.join(programData, 'JossRed', 'MigrationTools', 'OfficeODT', option.id),
    );
    await workDir.create(recursive: true);

    final odtExe = File(p.join(workDir.path, 'officedeploymenttool.exe'));
    final setupExe = File(p.join(workDir.path, 'setup.exe'));
    final configFile = File(p.join(workDir.path, 'configuration.xml'));

    yield 'Preparando Office ODT en ${workDir.path}';

    if (!setupExe.existsSync()) {
      if (odtExe.existsSync() && odtExe.lengthSync() > 0) {
        yield 'ODT ya descargado: ${odtExe.path}';
      } else {
        yield 'Descargando Office Deployment Tool desde Microsoft...';
        try {
          final downloadUrl = await _fetchOdtDownloadUrl();
          if (downloadUrl == null) {
            yield 'ERROR: No se pudo obtener el enlace de descarga de ODT desde Microsoft.';
            return;
          }
          yield 'Enlace de descarga ODT encontrado: $downloadUrl';
          await _downloadFile(downloadUrl, odtExe.path);
          yield 'Descarga de ODT: OK';
        } catch (e) {
          yield 'ERROR al descargar ODT: $e';
          return;
        }
      }

      yield* _runAndYield(
        odtExe.path,
        ['/quiet', '/extract:${workDir.path}'],
        label: 'Extrayendo Office Deployment Tool',
        timeout: const Duration(minutes: 10),
        workingDirectory: workDir.path,
      );
    }

    if (!setupExe.existsSync()) {
      yield 'ERROR: setup.exe no aparecio despues de extraer ODT.';
      return;
    }

    await configFile.writeAsString(_officeConfigurationXml(option));
    yield 'Configuracion Office escrita: ${configFile.path}';
    yield '${option.name}: descargando archivos necesarios...';
    yield* _runAndYield(
      setupExe.path,
      ['/download', configFile.path],
      label: 'ODT download ${option.name}',
      timeout: const Duration(hours: 6),
      workingDirectory: workDir.path,
    );

    yield '${option.name}: instalando Office...';
    yield* _runAndYield(
      setupExe.path,
      ['/configure', configFile.path],
      label: 'ODT configure ${option.name}',
      timeout: const Duration(hours: 6),
      workingDirectory: workDir.path,
    );

    final authorizationError = await authorizeKmsAccess(
      kmsHost: kmsHost,
      apiKey: activationApiKey,
      port: kmsPort,
    );
    if (authorizationError != null) {
      yield 'ERROR DE AUTORIZACIÓN KMS: $authorizationError';
      return;
    }
    yield 'Acceso KMS empresarial autorizado temporalmente.';
    yield* activateOfficeKms(
      kmsHost: kmsHost,
      kmsPort: kmsPort,
      createRenewalTask: createRenewalTask,
      option: option,
    );
  }

  Stream<String> createSecureKmsRenewalTask({
    required String kmsHost,
    required String apiKey,
    int kmsPort = 1688,
    required bool renewWindows,
    required bool renewOffice,
  }) async* {
    final parsedKey = RequiemApiKey.tryParse(apiKey);
    if (parsedKey == null) {
      yield 'Tarea de renovación: ERROR, la clave API no es válida.';
      return;
    }
    final programData =
        Platform.environment['ProgramData'] ?? r'C:\ProgramData';
    final targetDir = Directory(
      p.join(programData, 'JossRed', 'MigrationTools'),
    );
    final renewalPath = p.join(targetDir.path, 'kms-renew.ps1');
    final keyPath = p.join(targetDir.path, 'kms-api-key.dpapi');
    final setupLogPath = p.join(
      Directory.systemTemp.path,
      'requiem-kms-task-${DateTime.now().microsecondsSinceEpoch}.log',
    );
    final renewal = secureKmsRenewalScript(
      kmsHost: kmsHost,
      kmsPort: kmsPort,
      renewWindows: renewWindows,
      renewOffice: renewOffice,
    );
    final renewalBase64 = base64.encode(utf8.encode(renewal));
    final safeApiKey = _powerShellLiteral(parsedKey.value);
    final safeRoot = _powerShellLiteral(targetDir.path);
    final safeRenewalPath = _powerShellLiteral(renewalPath);
    final safeKeyPath = _powerShellLiteral(keyPath);
    final safeSetupLog = _powerShellLiteral(setupLogPath);
    final setupScript = '''
\$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
\$root = '$safeRoot'
\$renewalPath = '$safeRenewalPath'
\$keyPath = '$safeKeyPath'
\$setupLog = '$safeSetupLog'
try {
  New-Item -ItemType Directory -Path \$root -Force | Out-Null
  \$keyBytes = [System.Text.Encoding]::UTF8.GetBytes('$safeApiKey')
  \$protected = [System.Security.Cryptography.ProtectedData]::Protect(
    \$keyBytes,
    \$null,
    [System.Security.Cryptography.DataProtectionScope]::LocalMachine
  )
  [System.Convert]::ToBase64String(\$protected) | Set-Content -LiteralPath \$keyPath -Encoding ASCII
  [System.IO.File]::WriteAllBytes(\$renewalPath, [System.Convert]::FromBase64String('$renewalBase64'))
  & icacls.exe \$root /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
  \$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"\$renewalPath`""
  \$trigger = New-ScheduledTaskTrigger -Daily -DaysInterval 7 -At '03:00'
  \$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
  Register-ScheduledTask -TaskName 'Requiem KMS Renewal' -Action \$action -Trigger \$trigger -Settings \$settings -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
  'Tarea Requiem KMS Renewal creada; clave protegida con DPAPI LocalMachine.' | Set-Content -LiteralPath \$setupLog -Encoding UTF8
} catch {
  "ERROR: \$(\$_.Exception.Message)" | Set-Content -LiteralPath \$setupLog -Encoding UTF8
  exit 1
} finally {
  if (\$keyBytes) { [System.Array]::Clear(\$keyBytes, 0, \$keyBytes.Length) }
}
''';
    final encoded = powershellEncodedCommand(setupScript);
    final launcher =
        "try { \$process=Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -EncodedCommand $encoded' -Verb RunAs -WindowStyle Hidden -Wait -PassThru; exit \$process.ExitCode } catch { Write-Error \$_; exit 1223 }";
    yield 'Creando renovación segura cada 7 días…';
    final result = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      launcher,
    ], timeout: const Duration(minutes: 10));
    final setupLog = File(setupLogPath);
    final output = await setupLog.exists()
        ? await setupLog.readAsString()
        : result.stderr;
    try {
      if (await setupLog.exists()) await setupLog.delete();
    } catch (_) {}
    yield _formatResult(
      'Tarea Requiem KMS Renewal',
      ProcessResult(result.exitCode, output, result.stderr),
    );
  }

  Stream<String> installPackages(List<PostInstallPackage> packages) async* {
    if (!Platform.isWindows) {
      for (final package in packages) {
        if (package.externalUrl != null) {
          yield 'Abriendo la fuente oficial de ${package.name}...';
          yield _formatResult(
            'Fuente oficial de ${package.name}',
            await _programPackages.openUrl(package.externalUrl!),
          );
          continue;
        }
        final target = programPackageTarget(package);
        if (target == null) {
          yield '${package.name}: no existe un paquete validado para ${currentRuntimePlatform().target}; se omite.';
          continue;
        }
        if (!await _programPackages.managerAvailable(target.provider)) {
          final manager = target.provider == ProgramPackageProvider.flatpak
              ? 'Flatpak'
              : 'Homebrew';
          yield '${package.name}: $manager no está disponible. Instálalo antes de continuar.';
          continue;
        }
        if (await _programPackages.isInstalled(target)) {
          yield '${package.name}: ya está instalado.';
          continue;
        }
        yield 'Instalando ${package.name} (${target.packageId})...';
        final result = await _programPackages.install(target);
        yield _formatResult(package.name, result);
        if (result.exitCode == 0) {
          final verified = await _programPackages.isInstalled(target);
          yield verified
              ? '${package.name}: instalación verificada.'
              : '${package.name}: ADVERTENCIA, el gestor terminó sin error pero no confirmó el paquete.';
        }
      }
      return;
    }

    if (!await hasWinget) {
      yield 'winget no está instalado o no está en PATH.';
      return;
    }

    for (final package in packages) {
      if (package.externalUrl != null) {
        yield 'Abriendo la fuente oficial de ${package.name}...';
        final result = await _processService.run('rundll32.exe', [
          'url.dll,FileProtocolHandler',
          package.externalUrl!,
        ]);
        yield _formatResult('Fuente oficial de ${package.name}', result);
        continue;
      }
      if (await isWingetPackageInstalled(package.wingetId)) {
        yield '${package.name}: ya está instalado; se omite para evitar una reinstalación innecesaria.';
        continue;
      }
      yield 'Instalando ${package.name} (${package.wingetId})...';
      final result = await _processService.run('winget', [
        'install',
        '--id',
        package.wingetId,
        '--exact',
        '--silent',
        '--source',
        package.source,
        '--disable-interactivity',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ], timeout: const Duration(hours: 2));
      yield _formatResult(package.name, result);
      if (result.exitCode == 0) {
        final installed = await isWingetPackageInstalled(package.wingetId);
        yield installed
            ? '${package.name}: instalación verificada por ID exacto.'
            : '${package.name}: ADVERTENCIA, Winget terminó sin error pero el paquete no aparece instalado.';
      }
    }
  }

  Future<Set<String>> detectInstalledDefaults() async {
    if (!Platform.isWindows) {
      final installed = <String>{};
      for (final package in defaultPostInstallPackages.where(
        isProgramPackageSupported,
      )) {
        final target = programPackageTarget(package);
        if (target == null ||
            !await _programPackages.managerAvailable(target.provider)) {
          continue;
        }
        if (await _programPackages.isInstalled(target)) {
          installed.add(package.id);
        }
      }
      return installed;
    }
    if (!await hasWinget) return {};

    final installedNames = await _installedPackageNames();
    final tempFile = File(
      p.join(
        Directory.systemTemp.path,
        'joss_winget_export_${DateTime.now().millisecondsSinceEpoch}.json',
      ),
    );
    try {
      final result = await _processService.run('winget', [
        'export',
        '-o',
        tempFile.path,
        '--accept-source-agreements',
      ]);
      if (result.exitCode != 0 || !tempFile.existsSync()) {
        return {
          for (final package in defaultPostInstallPackages)
            if (isPackageDetectedExactly(package, const {}, installedNames))
              package.id,
        };
      }

      final data = jsonDecode(await tempFile.readAsString());
      final ids = <String>{};
      final sources = data['Sources'] as List<dynamic>? ?? [];
      for (final source in sources) {
        final packages = source['Packages'] as List<dynamic>? ?? [];
        for (final package in packages) {
          final id = package['PackageIdentifier']?.toString();
          if (id != null) ids.add(id.toLowerCase());
        }
      }

      return {
        for (final package in defaultPostInstallPackages)
          if (isPackageDetectedExactly(package, ids, installedNames))
            package.id,
      };
    } finally {
      if (tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  Future<Set<String>> _installedPackageNames() async {
    final registryResult = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      r'''
$paths = @(
  'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
Get-ItemProperty $paths -ErrorAction SilentlyContinue |
  Where-Object { $_.DisplayName } |
  Select-Object -ExpandProperty DisplayName |
  ConvertTo-Json -Compress
''',
    ], timeout: const Duration(minutes: 5));
    if (registryResult.exitCode != 0 || registryResult.stdout.trim().isEmpty) {
      return {};
    }
    try {
      final decoded = jsonDecode(registryResult.stdout.trim());
      final values = decoded is List ? decoded : [decoded];
      return values
          .map((value) => normalizeInstalledPackageName(value.toString()))
          .toSet();
    } catch (_) {
      return {};
    }
  }

  Future<bool> isWingetPackageInstalled(String wingetId) async {
    if (wingetId.isEmpty || !Platform.isWindows || !await hasWinget) {
      return false;
    }
    final result = await _processService.run('winget', [
      'list',
      '--id',
      wingetId,
      '--exact',
      '--disable-interactivity',
      '--accept-source-agreements',
    ], timeout: const Duration(minutes: 5));
    if (result.exitCode != 0) return false;
    return result.stdout
        .split(RegExp(r'[\r\n]+'))
        .any((line) => line.toLowerCase().contains(wingetId.toLowerCase()));
  }

  Future<List<String>> availableWingetVersions(String wingetId) async {
    if (!Platform.isWindows || !await hasWinget) return [];
    final result = await _processService.run('winget', [
      'show',
      '--id',
      wingetId,
      '--exact',
      '--versions',
      '--source',
      'winget',
      '--disable-interactivity',
      '--accept-source-agreements',
    ], timeout: const Duration(minutes: 5));
    if (result.exitCode != 0) return [];
    return parseWingetVersions(result.stdout);
  }

  Future<List<String>> availableRuntimeVersions(
    DevelopmentRuntime runtime,
    RuntimeVariant variant, {
    bool refresh = false,
  }) async {
    try {
      final official = await _runtimeCatalog.versionsFor(
        runtime.id,
        refresh: refresh,
      );
      if (official.isNotEmpty) return official;
    } catch (_) {
      // Si el proveedor está temporalmente caído, Winget sirve como respaldo.
    }
    return availableWingetVersions(variant.wingetId);
  }

  Future<List<RuntimeInstallation>> detectRuntimeInstallations(
    DevelopmentRuntime runtime, {
    bool refresh = false,
  }) async {
    if (!Platform.isWindows) {
      return _detectManagedUnixRuntimes(runtime);
    }
    final cached = _installationCache[runtime.id];
    if (!refresh &&
        cached != null &&
        DateTime.now().difference(cached.loadedAt) <
            const Duration(minutes: 2)) {
      return cached.items;
    }
    const executables = <String, String>{
      'php': 'php.exe',
      'python': 'python.exe',
      'java': 'java.exe',
      'node': 'node.exe',
      'dotnet': 'dotnet.exe',
      'go': 'go.exe',
      'rust': 'rustc.exe',
      'mysql': 'mysql.exe',
      'postgresql': 'psql.exe',
      'mariadb': 'mariadb.exe',
      'ruby': 'ruby.exe',
      'deno': 'deno.exe',
      'bun': 'bun.exe',
      'zig': 'zig.exe',
      'llvm': 'clang.exe',
      'powershell': 'pwsh.exe',
    };
    const displayPatterns = <String, String>{
      'php': 'PHP',
      'python': 'Python',
      'java': 'Temurin|OpenJDK|Java Development Kit|JDK',
      'node': 'Node.js|NVM for Windows',
      'dotnet': '.NET SDK|Microsoft .NET',
      'go': '^Go Programming Language|Go version',
      'rust': 'Rust|Rustup',
      'mysql': 'MySQL Server',
      'postgresql': 'PostgreSQL',
      'mariadb': 'MariaDB',
      'ruby': 'Ruby.*DevKit|RubyInstaller',
      'deno': 'Deno',
      'bun': '^Bun|Oven-sh',
      'zig': '^Zig',
      'llvm': 'LLVM|Clang',
      'powershell': 'PowerShell',
    };
    final executable = executables[runtime.id];
    if (executable == null) return const [];
    final script = _runtimeDetectionScript
        .replaceAll('__RUNTIME_ID__', runtime.id)
        .replaceAll('__EXECUTABLE__', executable)
        .replaceAll(
          '__MANAGED_ROOT__',
          managedRuntimeRoot().replaceAll("'", "''"),
        )
        .replaceAll(
          '__DISPLAY_PATTERN__',
          displayPatterns[runtime.id] ?? runtime.name,
        );
    final result = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ], timeout: const Duration(seconds: 45));
    if (result.exitCode != 0) return const [];
    final items = parseRuntimeInstallations(result.stdout);
    _installationCache[runtime.id] = (loadedAt: DateTime.now(), items: items);
    return items;
  }

  static const _runtimeDetectionScript = r'''
$runtimeId = '__RUNTIME_ID__'
$executable = '__EXECUTABLE__'
$displayPattern = '__DISPLAY_PATTERN__'
$candidates = New-Object System.Collections.Generic.List[object]
$seen = @{}

function Add-Candidate([string]$path, [string]$source) {
  if ([string]::IsNullOrWhiteSpace($path)) { return }
  $path = $path.Trim()
  if ($path -match '^"([^"]+)"') { $path = $matches[1] }
  else { $path = ($path -replace ',\d+$', '').Trim('"') }
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
  try { $resolved = (Resolve-Path -LiteralPath $path -ErrorAction Stop).Path } catch { return }
  $allowedNames = @($executable.ToLowerInvariant())
  if ($runtimeId -eq 'go') { $allowedNames += 'go.cmd' }
  if ($runtimeId -eq 'mariadb') { $allowedNames += 'mysql.exe' }
  if ($allowedNames -notcontains ([IO.Path]::GetFileName($resolved).ToLowerInvariant())) { return }
  $key = $resolved.ToLowerInvariant()
  if ($seen.ContainsKey($key)) { return }
  $seen[$key] = $true
  $candidates.Add([pscustomobject]@{ Path = $resolved; Source = $source })
}

function Add-Pattern([string]$pattern, [string]$source) {
  Get-ChildItem -Path $pattern -File -ErrorAction SilentlyContinue |
    ForEach-Object { Add-Candidate $_.FullName $source }
}

$commands = @(Get-Command $executable -All -ErrorAction SilentlyContinue)
foreach ($command in $commands) {
  $commandPath = if ($command.Source) { $command.Source } else { $command.Path }
  Add-Candidate $commandPath 'PATH'
}
$defaultPath = if ($commands.Count -gt 0) {
  if ($commands[0].Source) { $commands[0].Source } else { $commands[0].Path }
} else { '' }
$selectedHome = [Environment]::GetEnvironmentVariable("REQUIEM_$($runtimeId.ToUpperInvariant())_HOME", 'User')

if ($runtimeId -eq 'dotnet') {
  $dotnet = $commands | Select-Object -First 1
  if (-not $dotnet) {
    $fallback = Join-Path $env:ProgramFiles 'dotnet\dotnet.exe'
    if (Test-Path -LiteralPath $fallback) { $dotnet = Get-Item -LiteralPath $fallback }
  }
  if ($dotnet) {
    $dotnetPath = if ($dotnet.Source) { $dotnet.Source } elseif ($dotnet.FullName) { $dotnet.FullName } else { $dotnet.Path }
    $activeVersion = (& $dotnetPath --version 2>$null | Select-Object -First 1).Trim()
    $items = @()
    foreach ($line in @(& $dotnetPath --list-sdks 2>$null)) {
      if ($line -match '^([^\s]+)\s+\[(.+)\]$') {
        $version = $matches[1]
        $sdkPath = Join-Path $matches[2] $version
        $items += [pscustomobject]@{
          Version = $version
          Path = $sdkPath
          Source = '.NET SDK'
          IsDefault = ($version -eq $activeVersion)
        }
      }
    }
    $items | ConvertTo-Json -Compress
    exit 0
  }
}

$knownPatterns = switch ($runtimeId) {
  'php' { @("$env:SystemDrive\php*\php.exe", "$env:SystemDrive\xampp\php\php.exe", "$env:SystemDrive\laragon\bin\php\php-*\php.exe", "$env:ProgramFiles\PHP*\php.exe", "$env:LOCALAPPDATA\Programs\PHP*\php.exe", "$env:USERPROFILE\scoop\apps\php*\current\php.exe", "$env:ProgramData\chocolatey\lib\php*\tools\php.exe") }
  'python' { @("$env:LOCALAPPDATA\Programs\Python\Python*\python.exe", "$env:ProgramFiles\Python*\python.exe", "${env:ProgramFiles(x86)}\Python*\python.exe", "$env:USERPROFILE\scoop\apps\python*\current\python.exe") }
  'java' { @("$env:ProgramFiles\Eclipse Adoptium\jdk-*\bin\java.exe", "$env:ProgramFiles\Java\jdk*\bin\java.exe", "$env:ProgramFiles\Microsoft\jdk-*\bin\java.exe", "$env:ProgramFiles\Amazon Corretto\jdk*\bin\java.exe", "${env:ProgramFiles(x86)}\Java\jdk*\bin\java.exe", "$env:USERPROFILE\scoop\apps\*jdk*\current\bin\java.exe") }
  'node' { @("$env:APPDATA\nvm\v*\node.exe", "$env:NVM_HOME\v*\node.exe", "$env:ProgramFiles\nodejs\node.exe", "$env:USERPROFILE\.volta\tools\image\node\*\node.exe", "$env:USERPROFILE\scoop\apps\nodejs*\current\node.exe") }
  'go' { @("$env:ProgramFiles\Go\bin\go.exe", "$env:USERPROFILE\go\bin\go*.exe", "$env:LOCALAPPDATA\Requiem\shims\go\go.cmd", "$env:USERPROFILE\scoop\apps\go\current\bin\go.exe") }
  'rust' { @("$env:USERPROFILE\.cargo\bin\rustc.exe", "$env:USERPROFILE\.rustup\toolchains\*\bin\rustc.exe") }
  'ruby' { @("$env:SystemDrive\Ruby*\bin\ruby.exe", "$env:USERPROFILE\scoop\apps\ruby\current\bin\ruby.exe") }
  'deno' { @("$env:USERPROFILE\.deno\bin\deno.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\DenoLand.Deno*\deno.exe", "$env:USERPROFILE\scoop\apps\deno\current\deno.exe") }
  'bun' { @("$env:USERPROFILE\.bun\bin\bun.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Oven-sh.Bun*\bun.exe") }
  'zig' { @("$env:LOCALAPPDATA\Microsoft\WinGet\Packages\zig.zig*\zig.exe", "$env:USERPROFILE\scoop\apps\zig\current\zig.exe") }
  'llvm' { @("$env:ProgramFiles\LLVM\bin\clang.exe", "$env:USERPROFILE\scoop\apps\llvm\current\bin\clang.exe") }
  'powershell' { @("$env:ProgramFiles\PowerShell\*\pwsh.exe", "$env:LOCALAPPDATA\Microsoft\WindowsApps\pwsh.exe") }
  'mysql' { @("$env:ProgramFiles\MySQL\MySQL Server *\bin\mysql.exe", "${env:ProgramFiles(x86)}\MySQL\MySQL Server *\bin\mysql.exe", "$env:SystemDrive\xampp\mysql\bin\mysql.exe", "$env:SystemDrive\laragon\bin\mysql\*\bin\mysql.exe") }
  'postgresql' { @("$env:ProgramFiles\PostgreSQL\*\bin\psql.exe", "${env:ProgramFiles(x86)}\PostgreSQL\*\bin\psql.exe", "$env:USERPROFILE\scoop\apps\postgresql\current\bin\psql.exe") }
  'mariadb' { @("$env:ProgramFiles\MariaDB *\bin\mariadb.exe", "$env:ProgramFiles\MariaDB *\bin\mysql.exe", "${env:ProgramFiles(x86)}\MariaDB *\bin\mariadb.exe", "$env:SystemDrive\laragon\bin\mariadb\*\bin\mariadb.exe") }
  default { @() }
}
foreach ($pattern in $knownPatterns) { Add-Pattern $pattern 'Instalación local' }

if ($runtimeId -eq 'python') {
  $launcher = Get-Command py.exe -ErrorAction SilentlyContinue
  if ($launcher) {
    foreach ($line in @(& $launcher.Source -0p 2>$null)) {
      if ($line -match '([A-Za-z]:\\.+python\.exe)\s*$') { Add-Candidate $matches[1] 'Python Launcher' }
    }
  }
}

$wingetRoots = @(
  (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'),
  (Join-Path $env:ProgramFiles 'WinGet\Packages')
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
foreach ($root in $wingetRoots) {
  Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match $displayPattern -or $_.Name -match $runtimeId } |
    ForEach-Object {
      Get-ChildItem -LiteralPath $_.FullName -Filter $executable -File -Recurse -Depth 5 -ErrorAction SilentlyContinue |
        ForEach-Object { Add-Candidate $_.FullName 'Winget' }
    }
}

$uninstallRoots = @(
  'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
Get-ItemProperty $uninstallRoots -ErrorAction SilentlyContinue |
  Where-Object { $_.DisplayName -match $displayPattern } |
  ForEach-Object {
    if ($_.DisplayIcon) { Add-Candidate $_.DisplayIcon 'Registro de Windows' }
    $location = $_.InstallLocation
    if ($location -and (Test-Path -LiteralPath $location) -and $location.Length -gt 5) {
      Add-Candidate (Join-Path $location $executable) 'Registro de Windows'
      Add-Candidate (Join-Path $location "bin\$executable") 'Registro de Windows'
    }
  }

$managedRoot = Join-Path '__MANAGED_ROOT__' $runtimeId
if (Test-Path -LiteralPath $managedRoot) {
  Get-ChildItem -LiteralPath $managedRoot -Filter $executable -File -Recurse -Depth 4 -ErrorAction SilentlyContinue |
    ForEach-Object { Add-Candidate $_.FullName 'Requiem' }
}

$items = foreach ($candidate in $candidates) {
  try {
    $output = if ($runtimeId -eq 'java') {
      (& $candidate.Path -version 2>&1 | Out-String)
    } elseif ($runtimeId -eq 'go') {
      (& $candidate.Path version 2>&1 | Out-String)
    } else {
      (& $candidate.Path --version 2>&1 | Out-String)
    }
    $versionMatch = [regex]::Match($output, '\d+(?:\.\d+)+(?:[-+][0-9A-Za-z.-]+)?')
    [pscustomobject]@{
      Version = if ($versionMatch.Success) { $versionMatch.Value } else { 'Desconocida' }
      Path = $candidate.Path
      Source = $candidate.Source
      IsDefault = if (-not [string]::IsNullOrWhiteSpace($selectedHome)) {
        (Split-Path $candidate.Path -Parent) -ieq $selectedHome
      } else {
        (-not [string]::IsNullOrWhiteSpace($defaultPath)) -and ($candidate.Path -ieq $defaultPath)
      }
    }
  } catch {
    [pscustomobject]@{
      Version = 'Desconocida'
      Path = $candidate.Path
      Source = $candidate.Source
      IsDefault = if (-not [string]::IsNullOrWhiteSpace($selectedHome)) {
        (Split-Path $candidate.Path -Parent) -ieq $selectedHome
      } else {
        (-not [string]::IsNullOrWhiteSpace($defaultPath)) -and ($candidate.Path -ieq $defaultPath)
      }
    }
  }
}
@($items) | ConvertTo-Json -Compress
''';

  Stream<String> setRuntimeInstallationDefault({
    required DevelopmentRuntime runtime,
    required RuntimeInstallation installation,
  }) async* {
    if (!Platform.isWindows) {
      yield* _setUnixRuntimeDefault(runtime, installation);
      return;
    }
    if (runtime.id == 'dotnet') {
      yield* _setDefaultRuntime(runtime.id, '', installation.version);
      _installationCache.remove(runtime.id);
      return;
    }
    final binaryDirectory = p.dirname(installation.path);
    final runtimeId = runtime.id.toUpperCase();
    final markerId = runtime.id.toLowerCase();
    final bashBlock = base64Encode(
      utf8.encode(windowsBashRuntimeProfileBlock(markerId, binaryDirectory)),
    );
    final powerShellBlock = base64Encode(
      utf8.encode(
        windowsPowerShellRuntimeProfileBlock(markerId, binaryDirectory),
      ),
    );
    final cmdProfile = base64Encode(
      utf8.encode(windowsCmdRuntimeProfile(markerId, binaryDirectory)),
    );
    final script =
        r'''
$binaryDirectory = '__BINARY_DIRECTORY__'
$runtimeId = '__RUNTIME_ID__'
$markerId = '__MARKER_ID__'
$homeVariable = "REQUIEM_${runtimeId}_HOME"
$previous = [Environment]::GetEnvironmentVariable($homeVariable, 'User')
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @($userPath -split ';' | Where-Object {
  $_ -and $_ -ne $previous -and $_ -ne $binaryDirectory
})
[Environment]::SetEnvironmentVariable($homeVariable, $binaryDirectory, 'User')
[Environment]::SetEnvironmentVariable('Path', (($binaryDirectory + ';' + ($parts -join ';')).TrimEnd(';')), 'User')
if ($runtimeId -eq 'JAVA') {
  $javaHome = if ((Split-Path $binaryDirectory -Leaf) -ieq 'bin') { Split-Path $binaryDirectory -Parent } else { $binaryDirectory }
  [Environment]::SetEnvironmentVariable('JAVA_HOME', $javaHome, 'User')
}

function Set-RequiemProfileBlock {
  param([string]$ProfilePath, [string]$Block)
  $start = "# >>> requiem:$markerId >>>"
  $end = "# <<< requiem:$markerId <<<"
  $parent = Split-Path -Parent $ProfilePath
  if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
  $contents = if (Test-Path -LiteralPath $ProfilePath) {
    [IO.File]::ReadAllText($ProfilePath)
  } else { '' }
  $pattern = '(?s)' + [regex]::Escape($start) + '.*?' + [regex]::Escape($end) + '\s*'
  $contents = [regex]::Replace($contents, $pattern, '').TrimEnd()
  if ($contents) { $contents += [Environment]::NewLine + [Environment]::NewLine }
  $contents += $Block.Trim() + [Environment]::NewLine
  [IO.File]::WriteAllText($ProfilePath, $contents, [Text.UTF8Encoding]::new($false))
}

$bashBlock = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__BASH_BLOCK__'))
$powerShellBlock = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__POWERSHELL_BLOCK__'))
$cmdProfile = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__CMD_PROFILE__'))
foreach ($bashProfile in @(
  (Join-Path $env:USERPROFILE '.bashrc'),
  (Join-Path $env:USERPROFILE '.bash_profile')
)) {
  Set-RequiemProfileBlock -ProfilePath $bashProfile -Block $bashBlock
}
$documents = [Environment]::GetFolderPath('MyDocuments')
if ($documents) {
  foreach ($psProfile in @(
    (Join-Path $documents 'WindowsPowerShell\profile.ps1'),
    (Join-Path $documents 'PowerShell\profile.ps1')
  )) {
    Set-RequiemProfileBlock -ProfilePath $psProfile -Block $powerShellBlock
  }
}

$shellDirectory = Join-Path $env:LOCALAPPDATA 'Requiem\shell'
New-Item -ItemType Directory -Force -Path $shellDirectory | Out-Null
$cmdScript = Join-Path $shellDirectory "requiem-$markerId-path.cmd"
[IO.File]::WriteAllText($cmdScript, $cmdProfile, [Text.UTF8Encoding]::new($false))
$commandProcessor = 'HKCU:\Software\Microsoft\Command Processor'
New-Item -Path $commandProcessor -Force | Out-Null
$currentAutoRun = (Get-ItemProperty -Path $commandProcessor -Name AutoRun -ErrorAction SilentlyContinue).AutoRun
$launcher = 'call "' + $cmdScript + '"'
if ([string]::IsNullOrWhiteSpace($currentAutoRun)) {
  Set-ItemProperty -Path $commandProcessor -Name AutoRun -Value $launcher
} elseif ($currentAutoRun.IndexOf($cmdScript, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
  Set-ItemProperty -Path $commandProcessor -Name AutoRun -Value ($launcher + ' & ' + $currentAutoRun)
}
Write-Output "$homeVariable=$binaryDirectory"
Write-Output 'Perfiles actualizados: Git Bash, PowerShell y CMD.'
'''
            .replaceAll(
              '__BINARY_DIRECTORY__',
              _powerShellLiteral(binaryDirectory),
            )
            .replaceAll('__RUNTIME_ID__', runtimeId)
            .replaceAll('__MARKER_ID__', markerId)
            .replaceAll('__BASH_BLOCK__', bashBlock)
            .replaceAll('__POWERSHELL_BLOCK__', powerShellBlock)
            .replaceAll('__CMD_PROFILE__', cmdProfile);
    final result = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ]);
    yield _formatResult(
      '${runtime.name} ${installation.version} como principal',
      result,
    );
    if (result.exitCode == 0) _installationCache.remove(runtime.id);
  }

  Stream<String> migrateRuntimeInstallation({
    required DevelopmentRuntime runtime,
    required RuntimeInstallation installation,
  }) async* {
    if (!canMigrateRuntimeInstallation(runtime, installation)) {
      yield '${runtime.name}: esta instalación no se puede migrar de forma segura.';
      return;
    }
    final sourceRoot = runtimeInstallationRoot(runtime.id, installation.path);
    final targetRoot = managedRuntimeDirectory(
      runtime.id,
      installation.version,
    );
    final relativeBinary = p.relative(installation.path, from: sourceRoot);
    final targetBinary = p.join(targetRoot, relativeBinary);
    yield 'Migrando ${runtime.name} ${installation.version} a $targetRoot...';
    await Directory(targetRoot).create(recursive: true);
    final copy = await _processService.run('robocopy.exe', [
      sourceRoot,
      targetRoot,
      '/E',
      '/COPY:DAT',
      '/DCOPY:DAT',
      '/R:1',
      '/W:1',
      '/NFL',
      '/NDL',
      '/NJH',
      '/NJS',
      '/NP',
    ], timeout: const Duration(minutes: 20));
    if (copy.exitCode >= 8 || !File(targetBinary).existsSync()) {
      yield 'Migración de ${runtime.name}: ERROR ${copy.exitCode}. No se eliminó la instalación original.';
      return;
    }
    yield 'Migración completada; la instalación original se conservó.';
    final migrated = RuntimeInstallation(
      version: installation.version,
      path: targetBinary,
      source: 'Requiem',
      isDefault: false,
    );
    yield* setRuntimeInstallationDefault(
      runtime: runtime,
      installation: migrated,
    );
    _installationCache.remove(runtime.id);
  }

  Stream<String> updateRuntimeInstallation({
    required DevelopmentRuntime runtime,
    required RuntimeVariant variant,
    required RuntimeInstallation installation,
    required String targetVersion,
  }) async* {
    if (!canUpdateRuntimeInstallation(runtime, installation)) {
      yield '${runtime.name}: esta instalación no admite actualizaciones desde Requiem.';
      return;
    }
    if (!isRuntimeVersionNewer(targetVersion, installation.version)) {
      yield '${runtime.name}: $targetVersion no es posterior a ${installation.version}.';
      return;
    }
    if (canUpdateRuntimeInstallationInPlace(runtime, installation)) {
      yield* _updatePhpStackInPlace(
        runtime: runtime,
        installation: installation,
        targetVersion: targetVersion,
      );
      return;
    }

    yield '${runtime.name}: instalando $targetVersion en el almacén administrado; la instalación ${installation.version} se conservará como respaldo.';
    yield* installRuntime(
      runtime: runtime,
      variant: variant,
      version: targetVersion,
      makeDefault: installation.isDefault,
    );
  }

  Stream<String> _updatePhpStackInPlace({
    required DevelopmentRuntime runtime,
    required RuntimeInstallation installation,
    required String targetVersion,
  }) async* {
    if (!canUpdateRuntimeInstallationInPlace(runtime, installation)) {
      yield '${runtime.name}: esta instalación no admite actualización segura en su ubicación actual.';
      return;
    }
    if (!isRuntimeVersionNewer(targetVersion, installation.version)) {
      yield '${runtime.name}: $targetVersion no es posterior a ${installation.version}.';
      return;
    }

    final platform = currentRuntimePlatform();
    final archive = await _runtimeCatalog.archiveFor(
      runtimeId: 'php',
      version: targetVersion,
      platform: platform,
      threadSafe: true,
    );
    if (archive == null) {
      yield 'PHP $targetVersion no ofrece un ZIP Thread Safe oficial compatible con ${platform.target}.';
      return;
    }

    final root = runtimeInstallationRoot(runtime.id, installation.path);
    final original = Directory(root);
    if (!original.existsSync()) {
      yield 'PHP: la carpeta original ya no existe: $root';
      return;
    }
    final timestamp = DateTime.now().toUtc().millisecondsSinceEpoch;
    final parent = p.dirname(root);
    final safeCurrentVersion = installation.version.replaceAll(
      RegExp(r'[^0-9A-Za-z._-]'),
      '-',
    );
    final staging = Directory(
      p.join(parent, '.requiem-php-$targetVersion-staging-$timestamp'),
    );
    final backup = Directory(
      p.join(
        parent,
        '${p.basename(root)}.requiem-backup-$safeCurrentVersion-$timestamp',
      ),
    );
    final failed = Directory(
      p.join(parent, '.requiem-php-$targetVersion-failed-$timestamp'),
    );
    final downloads = Directory(p.join(managedRuntimeRoot(), '.downloads'));
    await downloads.create(recursive: true);
    final archiveFile = File(
      p.join(downloads.path, 'php-$targetVersion-ts-${platform.target}.zip'),
    );

    var originalMoved = false;
    var replacementMoved = false;
    try {
      yield 'Descargando PHP $targetVersion Thread Safe desde el catálogo oficial...';
      await _downloadFile(archive.uri.toString(), archiveFile.path);
      final checksum = sha256
          .convert(await archiveFile.readAsBytes())
          .toString();
      if (checksum.toLowerCase() != archive.sha256.toLowerCase()) {
        yield 'PHP $targetVersion: ERROR, la suma SHA-256 no coincide.';
        return;
      }

      await staging.create(recursive: true);
      final extraction = await _processService.run('powershell.exe', [
        '-NoProfile',
        '-Command',
        'Expand-Archive -LiteralPath \'${_powerShellLiteral(archiveFile.path)}\' -DestinationPath \'${_powerShellLiteral(staging.path)}\' -Force',
      ], timeout: const Duration(minutes: 10));
      final stagedPhp = File(p.join(staging.path, 'php.exe'));
      if (extraction.exitCode != 0 || !stagedPhp.existsSync()) {
        yield _formatResult('Preparar PHP $targetVersion', extraction);
        return;
      }
      final stagedVerification = await _processService.run(stagedPhp.path, [
        '-r',
        r'echo PHP_VERSION, "|", PHP_ZTS ? "TS" : "NTS";',
      ]);
      if (stagedVerification.exitCode != 0 ||
          !stagedVerification.stdout.contains(targetVersion) ||
          !stagedVerification.stdout.contains('|TS')) {
        yield 'PHP $targetVersion: el paquete preparado no superó la validación Thread Safe.';
        return;
      }

      for (final relativePath in const [
        'php.ini',
        'composer.phar',
        'composer.bat',
      ]) {
        final existing = File(p.join(root, relativePath));
        if (existing.existsSync()) {
          await existing.copy(p.join(staging.path, relativePath));
        }
      }

      yield 'Respaldo completo: ${backup.path}';
      yield 'Sustituyendo PHP en $root. Apache debe estar detenido...';
      await original.rename(backup.path);
      originalMoved = true;
      await staging.rename(root);
      replacementMoved = true;

      final updatedPhp = p.join(root, 'php.exe');
      final verification = await _processService.run(updatedPhp, ['--version']);
      if (verification.exitCode != 0 ||
          !verification.stdout.contains(targetVersion)) {
        throw StateError('La versión reemplazada no pudo verificarse.');
      }

      _installationCache.remove(runtime.id);
      yield 'PHP ${installation.version} se actualizó a $targetVersion en la misma ruta.';
      yield 'El PATH y la configuración de XAMPP se conservaron. Respaldo: ${backup.path}';
    } catch (error) {
      if (originalMoved) {
        try {
          final current = Directory(root);
          if (replacementMoved && current.existsSync()) {
            await current.rename(failed.path);
          }
          if (backup.existsSync() && !Directory(root).existsSync()) {
            await backup.rename(root);
          }
          yield 'La actualización falló y Requiem restauró PHP ${installation.version}: $error';
        } catch (rollbackError) {
          yield 'ERROR CRÍTICO al revertir. El respaldo sigue en ${backup.path}: $rollbackError';
        }
      } else {
        yield 'No se modificó la instalación original: $error';
      }
    } finally {
      if (archiveFile.existsSync()) await archiveFile.delete();
      if (staging.existsSync()) await staging.delete(recursive: true);
    }
  }

  Stream<String> removeRuntimeInstallation({
    required DevelopmentRuntime runtime,
    required RuntimeInstallation installation,
  }) async* {
    if (!canRemoveRuntimeInstallation(runtime, installation)) {
      yield '${runtime.name}: esta instalación debe desinstalarse desde su gestor original para proteger datos compartidos.';
      return;
    }
    if (!Platform.isWindows) {
      yield* _removeManagedUnixRuntime(runtime, installation);
      return;
    }
    final root = runtimeInstallationRoot(runtime.id, installation.path);
    final script =
        r'''
$target = '__TARGET__'
$binary = '__BINARY__'
$runtimeId = '__RUNTIME_ID__'
$allowedBases = @(
  $env:ProgramFiles,
  ${env:ProgramFiles(x86)},
  $env:LOCALAPPDATA,
  $env:USERPROFILE,
  (Join-Path $env:SystemDrive 'xampp'),
  (Join-Path $env:SystemDrive 'laragon')
) | Where-Object { $_ }
$resolvedTarget = (Resolve-Path -LiteralPath $target -ErrorAction Stop).Path.TrimEnd('\')
$resolvedBinary = (Resolve-Path -LiteralPath $binary -ErrorAction Stop).Path
$allowed = $false
foreach ($base in $allowedBases) {
  try {
    $resolvedBase = (Resolve-Path -LiteralPath $base -ErrorAction Stop).Path.TrimEnd('\')
    if ($resolvedTarget.Length -gt ($resolvedBase.Length + 3) -and
        $resolvedTarget.StartsWith($resolvedBase + '\', [StringComparison]::OrdinalIgnoreCase)) {
      $allowed = $true
      break
    }
  } catch {}
}
if (-not $allowed) { throw 'La ubicación no está dentro de un directorio permitido.' }
if (-not $resolvedBinary.StartsWith($resolvedTarget + '\', [StringComparison]::OrdinalIgnoreCase)) {
  throw 'El ejecutable no pertenece a la instalación seleccionada.'
}
Add-Type -AssemblyName Microsoft.VisualBasic
[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory(
  $resolvedTarget,
  [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
  [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
)
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @($userPath -split ';' | Where-Object {
  $_ -and -not $_.StartsWith($resolvedTarget, [StringComparison]::OrdinalIgnoreCase)
})
[Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
$homeVariable = "REQUIEM_$($runtimeId.ToUpperInvariant())_HOME"
$selectedHome = [Environment]::GetEnvironmentVariable($homeVariable, 'User')
if ($selectedHome -and $selectedHome.StartsWith($resolvedTarget, [StringComparison]::OrdinalIgnoreCase)) {
  [Environment]::SetEnvironmentVariable($homeVariable, $null, 'User')
}
if ($runtimeId -eq 'java') {
  $javaHome = [Environment]::GetEnvironmentVariable('JAVA_HOME', 'User')
  if ($javaHome -and $javaHome.StartsWith($resolvedTarget, [StringComparison]::OrdinalIgnoreCase)) {
    [Environment]::SetEnvironmentVariable('JAVA_HOME', $null, 'User')
  }
}
'''
            .replaceAll('__TARGET__', _powerShellLiteral(root))
            .replaceAll('__BINARY__', _powerShellLiteral(installation.path))
            .replaceAll('__RUNTIME_ID__', runtime.id);
    final result = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ], timeout: const Duration(minutes: 5));
    yield _formatResult(
      'Mover ${runtime.name} ${installation.version} a la Papelera',
      result,
    );
    if (result.exitCode == 0) _installationCache.remove(runtime.id);
  }

  Stream<String> _removeManagedUnixRuntime(
    DevelopmentRuntime runtime,
    RuntimeInstallation installation,
  ) async* {
    final tool = _miseRuntimeNames[runtime.id];
    if (tool == null) {
      yield '${runtime.name}: no existe un adaptador de desinstalación para esta plataforma.';
      return;
    }
    final manager = await _ensureManagedMise();
    if (manager.path == null) {
      yield '${runtime.name}: ERROR al preparar mise: ${manager.error}';
      return;
    }
    final specification = '$tool@${installation.version}';
    final result = await _processService.run(
      manager.path!,
      ['uninstall', specification, '--yes'],
      environment: _miseEnvironment(),
      timeout: const Duration(minutes: 20),
    );
    yield _formatResult(
      'Desinstalar ${runtime.name} ${installation.version}',
      result,
    );
    if (result.exitCode != 0) return;

    final metadataDirectory = Directory(
      p.join(managedRuntimeRoot(), '.metadata', runtime.id),
    );
    if (metadataDirectory.existsSync()) {
      await for (final entity in metadataDirectory.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          final data = jsonDecode(await entity.readAsString());
          if (data['version']?.toString() == installation.version ||
              data['path']?.toString() == installation.path) {
            await entity.delete();
          }
        } catch (_) {}
      }
    }
    if (installation.isDefault) await _removeUnixRuntimeProfile(runtime.id);
    _installationCache.remove(runtime.id);
    yield '${runtime.name} ${installation.version} se eliminó del almacén administrado de Requiem.';
  }

  Future<void> _removeUnixRuntimeProfile(String runtimeId) async {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return;
    final profile = File(
      p.join(home, Platform.isMacOS ? '.zprofile' : '.profile'),
    );
    if (!profile.existsSync()) return;
    final start = '# >>> requiem:$runtimeId >>>';
    final end = '# <<< requiem:$runtimeId <<<';
    final contents = await profile.readAsString();
    await profile.writeAsString(
      contents.replaceAll(
        RegExp('${RegExp.escape(start)}[\\s\\S]*?${RegExp.escape(end)}\\s*'),
        '',
      ),
    );
  }

  String _powerShellLiteral(String value) => value.replaceAll("'", "''");

  Future<Map<String, RuntimeInstallation?>> detectEcosystemTools(
    Iterable<EcosystemTool> tools, {
    bool refresh = false,
  }) async {
    final results = <String, RuntimeInstallation?>{};
    final pending = <EcosystemTool>[];
    final now = DateTime.now();

    for (final tool in tools) {
      final cached = _ecosystemToolCache[tool.id];
      if (!refresh &&
          cached != null &&
          now.difference(cached.loadedAt) < const Duration(minutes: 15)) {
        results[tool.id] = cached.installation;
      } else {
        pending.add(tool);
      }
    }

    final roots = Platform.isWindows
        ? _windowsEcosystemToolRoots()
        : const <String>[];
    final detected = await Future.wait(
      pending.map((tool) async {
        try {
          final managed = await _managedEcosystemTool(tool);
          if (managed != null) return MapEntry(tool.id, managed);

          if (Platform.isWindows && tool.installer != 'powershell-module') {
            final executable = findEcosystemToolExecutable(tool, roots);
            return MapEntry<String, RuntimeInstallation?>(
              tool.id,
              executable == null
                  ? null
                  : RuntimeInstallation(
                      version: 'Detectada',
                      path: executable,
                      source: 'PATH',
                      isDefault: true,
                    ),
            );
          }

          return MapEntry(
            tool.id,
            await _detectEcosystemToolWithCommand(tool),
          );
        } catch (_) {
          return MapEntry<String, RuntimeInstallation?>(tool.id, null);
        }
      }),
    );

    for (final entry in detected) {
      results[entry.key] = entry.value;
      _ecosystemToolCache[entry.key] = (
        loadedAt: DateTime.now(),
        installation: entry.value,
      );
    }
    return results;
  }

  Future<RuntimeInstallation?> detectEcosystemTool(
    EcosystemTool tool, {
    bool refresh = false,
  }) async => (await detectEcosystemTools([tool], refresh: refresh))[tool.id];

  Future<RuntimeInstallation?> _managedEcosystemTool(EcosystemTool tool) async {
    final managedMetadata = File(
      p.join(managedRuntimeRoot(), '.tool-metadata', '${tool.id}.json'),
    );
    if (managedMetadata.existsSync()) {
      try {
        final data = jsonDecode(await managedMetadata.readAsString());
        final executable = data['path']?.toString();
        if (executable != null && File(executable).existsSync()) {
          return RuntimeInstallation(
            version: data['version']?.toString() ?? 'Administrada',
            path: executable,
            source: 'Requiem · mise',
            isDefault: true,
          );
        }
      } catch (_) {}
    }
    return null;
  }

  List<String> _windowsEcosystemToolRoots() {
    final environment = Platform.environment;
    return <String>{
      ...(environment['PATH'] ?? '').split(';'),
      p.join(environment['APPDATA'] ?? '', 'Composer', 'vendor', 'bin'),
      p.join(environment['APPDATA'] ?? '', 'npm'),
      p.join(environment['LOCALAPPDATA'] ?? '', 'Requiem', 'tools', 'composer'),
      p.join(environment['USERPROFILE'] ?? '', '.dotnet', 'tools'),
      p.join(environment['USERPROFILE'] ?? '', '.cargo', 'bin'),
      p.join(environment['LOCALAPPDATA'] ?? '', 'Pub', 'Cache', 'bin'),
      p.join(environment['USERPROFILE'] ?? '', 'go', 'bin'),
      p.join(environment['APPDATA'] ?? '', 'Python', 'Scripts'),
    }.where((root) => root.trim().isNotEmpty).toList(growable: false);
  }

  Future<RuntimeInstallation?> _detectEcosystemToolWithCommand(
    EcosystemTool tool,
  ) async {
    final managed = await _managedEcosystemTool(tool);
    if (managed != null) return managed;
    if (!Platform.isWindows) return _detectEcosystemToolUnix(tool);
    final names = <String>{
      tool.command,
      '${tool.command}.exe',
      '${tool.command}.cmd',
      '${tool.command}.bat',
    }.toList();
    final environment = Platform.environment;
    final roots = <String>{
      p.join(environment['APPDATA'] ?? '', 'Composer', 'vendor', 'bin'),
      p.join(environment['APPDATA'] ?? '', 'npm'),
      p.join(environment['LOCALAPPDATA'] ?? '', 'Requiem', 'tools', 'composer'),
      p.join(environment['USERPROFILE'] ?? '', '.dotnet', 'tools'),
      p.join(environment['USERPROFILE'] ?? '', '.cargo', 'bin'),
      p.join(environment['LOCALAPPDATA'] ?? '', 'Pub', 'Cache', 'bin'),
      p.join(environment['USERPROFILE'] ?? '', 'go', 'bin'),
      p.join(environment['APPDATA'] ?? '', 'Python', 'Scripts'),
    }.where((root) => root.isNotEmpty).toList();
    final script =
        r'''
$moduleName = '__PACKAGE__'
if ('__INSTALLER__' -eq 'powershell-module') {
  $module = Get-Module -ListAvailable -Name $moduleName | Sort-Object Version -Descending | Select-Object -First 1
  if (-not $module) { exit 0 }
  [pscustomobject]@{
    Version = $module.Version.ToString()
    Path = $module.Path
    Source = 'Módulo de PowerShell'
    IsDefault = $true
  } | ConvertTo-Json -Compress
  exit 0
}
$names = @(__NAMES__)
$extraRoots = @(__EXTRA_ROOTS__)
$candidate = $null
foreach ($name in $names) {
  $command = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($command) {
    $candidate = if ($command.Source) { $command.Source } else { $command.Path }
    break
  }
  foreach ($root in $extraRoots) {
    $extra = Join-Path $root $name
    if (Test-Path -LiteralPath $extra -PathType Leaf) { $candidate = $extra; break }
  }
  if ($candidate) { break }
}
if (-not $candidate) { exit 0 }
$output = (& $candidate --version 2>&1 | Out-String)
$match = [regex]::Match($output, '\d+(?:\.\d+)+(?:[-+][0-9A-Za-z.-]+)?')
[pscustomobject]@{
  Version = if ($match.Success) { $match.Value } else { 'Desconocida' }
  Path = (Resolve-Path -LiteralPath $candidate).Path
  Source = 'Herramienta de ecosistema'
  IsDefault = $true
} | ConvertTo-Json -Compress
'''
            .replaceAll('__NAMES__', names.map((name) => "'$name'").join(', '))
            .replaceAll(
              '__EXTRA_ROOTS__',
              roots.map((root) => "'${_powerShellLiteral(root)}'").join(', '),
            )
            .replaceAll('__INSTALLER__', tool.installer)
            .replaceAll('__PACKAGE__', _powerShellLiteral(tool.package));
    final result = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ], timeout: const Duration(seconds: 15));
    if (result.exitCode != 0) return null;
    return parseRuntimeInstallations(result.stdout).firstOrNull;
  }

  Stream<String> installEcosystemTool(EcosystemTool tool) async* {
    if (tool.installer == 'composer-bootstrap') {
      yield* _installManagedComposer();
      return;
    }
    if (tool.installer == 'bundled') {
      yield '${tool.name} se instala junto con ${runtimeNameFor(tool.runtimeId)}.';
      return;
    }
    if (tool.installer == 'composer') {
      final composerTool = ecosystemTools.firstWhere(
        (candidate) => candidate.id == 'composer',
      );
      final composer = await detectEcosystemTool(composerTool);
      if (composer == null) {
        yield 'Instala Composer antes de instalar ${tool.name}.';
        return;
      }
      final result = await _processService.run(composer.path, [
        'global',
        'require',
        tool.package,
        '--no-interaction',
        '--no-progress',
      ], timeout: const Duration(minutes: 20));
      yield _formatResult(tool.name, result);
      return;
    }
    if (tool.installer == 'winget') {
      if (!Platform.isWindows || !await hasWinget) {
        yield 'Winget no está disponible en este equipo.';
        return;
      }
      final result = await _processService.run('winget', [
        'install',
        '--id',
        tool.package,
        '--exact',
        '--silent',
        '--disable-interactivity',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ], timeout: const Duration(minutes: 30));
      yield _formatResult(tool.name, result);
      return;
    }
    if (tool.installer == 'mise') {
      final manager = await _ensureManagedMise();
      if (manager.path == null) {
        yield '${tool.name}: ERROR al preparar mise: ${manager.error}';
        return;
      }
      final result = await _processService.run(
        manager.path!,
        ['install', '${tool.package}@latest', '--yes'],
        environment: _miseEnvironment(),
        timeout: const Duration(hours: 1),
      );
      yield _formatResult(tool.name, result);
      if (result.exitCode == 0) {
        final specification = '${tool.package}@latest';
        final location = await _processService.run(manager.path!, [
          'where',
          specification,
        ], environment: _miseEnvironment());
        final root = location.stdout
            .trim()
            .split(RegExp(r'[\r\n]+'))
            .lastOrNull;
        if (root != null && root.isNotEmpty) {
          final candidates = [
            p.join(root, 'bin', tool.command),
            p.join(root, tool.command),
          ].map(File.new);
          final executable = candidates.firstWhere(
            (candidate) => candidate.existsSync(),
            orElse: () => File(''),
          );
          if (executable.path.isNotEmpty) {
            final metadataDirectory = Directory(
              p.join(managedRuntimeRoot(), '.tool-metadata'),
            );
            await metadataDirectory.create(recursive: true);
            await File(p.join(metadataDirectory.path, '${tool.id}.json'))
                .writeAsString(
                  jsonEncode({'path': executable.path, 'version': 'latest'}),
                );
            if (!Platform.isWindows) {
              await _writeUnixPathBlock(tool.id, p.dirname(executable.path));
            } else {
              final directory = _powerShellLiteral(p.dirname(executable.path));
              await _processService.run('powershell.exe', [
                '-NoProfile',
                '-Command',
                "\$directory='$directory'; \$path=[Environment]::GetEnvironmentVariable('Path','User'); \$parts=@(\$path -split ';' | Where-Object { \$_ -and \$_ -ne \$directory }); [Environment]::SetEnvironmentVariable('Path',((\$directory+';'+(\$parts -join ';')).TrimEnd(';')),'User')",
              ]);
            }
          }
        }
      }
      return;
    }
    final windows = Platform.isWindows;
    final command = switch (tool.installer) {
      'python' => (
        windows ? 'python.exe' : 'python',
        ['-m', 'pip', 'install', '--user', '--upgrade', tool.package],
      ),
      'npm' => (
        windows ? 'npm.cmd' : 'npm',
        ['install', '--global', tool.package],
      ),
      'dotnet' => (
        windows ? 'dotnet.exe' : 'dotnet',
        ['tool', 'install', '--global', tool.package],
      ),
      'go' => (windows ? 'go.exe' : 'go', ['install', tool.package]),
      'cargo' => (windows ? 'cargo.exe' : 'cargo', ['install', tool.package]),
      'gem' => (
        windows ? 'gem.cmd' : 'gem',
        ['install', tool.package, '--no-document'],
      ),
      'deno' => (
        windows ? 'deno.exe' : 'deno',
        ['install', '--global', '--allow-all', tool.package],
      ),
      'bun' => (windows ? 'bun.exe' : 'bun', ['add', '--global', tool.package]),
      'powershell-module' => (
        windows ? 'powershell.exe' : 'pwsh',
        [
          '-NoProfile',
          '-Command',
          "Install-Module -Name '${_powerShellLiteral(tool.package)}' -Scope CurrentUser -Force -AllowClobber",
        ],
      ),
      _ => ('', <String>[]),
    };
    if (command.$1.isEmpty) {
      yield '${tool.name}: método de instalación no compatible.';
      return;
    }
    final result = await _processService.run(
      command.$1,
      command.$2,
      timeout: const Duration(minutes: 30),
    );
    yield _formatResult(tool.name, result);
  }

  String runtimeNameFor(String runtimeId) =>
      developmentRuntimes
          .where((runtime) => runtime.id == runtimeId)
          .map((runtime) => runtime.name)
          .firstOrNull ??
      runtimeId;

  Future<RuntimeInstallation?> _detectEcosystemToolUnix(
    EcosystemTool tool,
  ) async {
    if (tool.installer == 'powershell-module') {
      final module = await _processService.run('pwsh', [
        '-NoProfile',
        '-Command',
        "(Get-Module -ListAvailable -Name '${tool.package.replaceAll("'", "''")}' | Sort-Object Version -Descending | Select-Object -First 1 | ConvertTo-Json -Compress)",
      ]);
      if (module.exitCode != 0 || module.stdout.trim().isEmpty) return null;
      try {
        final data = jsonDecode(module.stdout.trim());
        return RuntimeInstallation(
          version: data['Version']?.toString() ?? 'Desconocida',
          path: data['Path']?.toString() ?? tool.command,
          source: 'Módulo de PowerShell',
          isDefault: true,
        );
      } catch (_) {
        return null;
      }
    }
    final metadata = File(
      p.join(managedRuntimeRoot(), '.tool-metadata', '${tool.id}.json'),
    );
    String? managedPath;
    if (metadata.existsSync()) {
      try {
        final data = jsonDecode(await metadata.readAsString());
        final candidate = data['path']?.toString();
        if (candidate != null && File(candidate).existsSync()) {
          managedPath = candidate;
        }
      } catch (_) {}
    }
    final which = managedPath == null
        ? await _processService.run('which', [tool.command])
        : null;
    if (managedPath == null &&
        (which == null || which.exitCode != 0 || which.stdout.trim().isEmpty)) {
      return null;
    }
    final path =
        managedPath ?? which!.stdout.trim().split(RegExp(r'[\r\n]+')).first;
    return RuntimeInstallation(
      version: 'Detectada',
      path: path,
      source: 'Herramienta de ecosistema',
      isDefault: true,
    );
  }

  Stream<String> _installManagedComposer() async* {
    final phpRuntime = developmentRuntimes.firstWhere(
      (runtime) => runtime.id == 'php',
    );
    final phpInstallations = await detectRuntimeInstallations(
      phpRuntime,
      refresh: true,
    );
    if (phpInstallations.isEmpty) {
      yield 'Composer requiere PHP. Instala o detecta PHP primero.';
      return;
    }
    final php = phpInstallations.firstWhere(
      (installation) => installation.isDefault,
      orElse: () => phpInstallations.first,
    );
    final targetDirectory = Directory(
      Platform.isWindows
          ? p.join(
              Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path,
              'Requiem',
              'tools',
              'composer',
            )
          : p.join(p.dirname(managedRuntimeRoot()), 'tools', 'composer'),
    );
    await targetDirectory.create(recursive: true);
    final installer = File(p.join(targetDirectory.path, 'composer-setup.php'));
    final signature = File(p.join(targetDirectory.path, 'installer.sig'));
    final phar = File(p.join(targetDirectory.path, 'composer.phar'));
    final launcher = File(
      p.join(
        targetDirectory.path,
        Platform.isWindows ? 'composer.bat' : 'composer',
      ),
    );
    yield 'Descargando el instalador oficial desde getcomposer.org...';
    try {
      await _downloadFile('https://getcomposer.org/installer', installer.path);
      await _downloadFile(
        'https://composer.github.io/installer.sig',
        signature.path,
      );
    } catch (error) {
      yield 'Composer: ERROR al descargar el instalador oficial: $error';
      return;
    }
    final expectedSignature = (await signature.readAsString()).trim();
    final actualSignature = sha384
        .convert(await installer.readAsBytes())
        .toString();
    if (expectedSignature.isEmpty ||
        actualSignature.toLowerCase() != expectedSignature.toLowerCase()) {
      yield 'Composer: ERROR, la firma SHA-384 del instalador no coincide.';
      return;
    }
    final install = await _processService.run(php.path, [
      installer.path,
      '--install-dir=${targetDirectory.path}',
      '--filename=${p.basename(phar.path)}',
    ], timeout: const Duration(minutes: 10));
    yield _formatResult('Composer', install);
    if (install.exitCode != 0 || !phar.existsSync()) return;
    if (Platform.isWindows) {
      await launcher.writeAsString(
        '@echo off\r\n"${php.path}" "${phar.path}" %*\r\n',
      );
      final pathScript =
          r'''
$directory = '__DIRECTORY__'
$path = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @($path -split ';' | Where-Object { $_ -and $_ -ne $directory })
[Environment]::SetEnvironmentVariable('Path', (($directory + ';' + ($parts -join ';')).TrimEnd(';')), 'User')
'''
              .replaceAll(
                '__DIRECTORY__',
                _powerShellLiteral(targetDirectory.path),
              );
      await _processService.run('powershell.exe', [
        '-NoProfile',
        '-Command',
        pathScript,
      ]);
    } else {
      final quotedPhp = php.path.replaceAll("'", "'\\''");
      final quotedPhar = phar.path.replaceAll("'", "'\\''");
      await launcher.writeAsString(
        "#!/bin/sh\nexec '$quotedPhp' '$quotedPhar' \"\$@\"\n",
      );
      final chmod = await _processService.run('chmod', ['700', launcher.path]);
      if (chmod.exitCode != 0) {
        yield _formatResult('Permisos de Composer', chmod);
        return;
      }
      await _writeUnixPathBlock('composer', targetDirectory.path);
    }
    if (await installer.exists()) await installer.delete();
    if (await signature.exists()) await signature.delete();
    final metadataDirectory = Directory(
      p.join(managedRuntimeRoot(), '.tool-metadata'),
    );
    await metadataDirectory.create(recursive: true);
    await File(
      p.join(metadataDirectory.path, 'composer.json'),
    ).writeAsString(jsonEncode({'path': launcher.path, 'version': 'managed'}));
    yield 'Composer instalado en ${targetDirectory.path} y añadido al PATH del usuario.';
  }

  Stream<String> installRuntime({
    required DevelopmentRuntime runtime,
    required RuntimeVariant variant,
    String? version,
    bool makeDefault = false,
  }) async* {
    if (version == null || version.isEmpty) {
      yield 'Selecciona una versión publicada por el proveedor.';
      return;
    }
    if (runtime.id == 'php' && Platform.isWindows) {
      yield* _installManagedPhp(version, makeDefault);
      return;
    }
    if (runtime.category == 'Lenguajes') {
      yield* _installManagedWithMise(runtime, version, makeDefault);
      return;
    }
    if (!Platform.isWindows || !await hasWinget) {
      yield 'Este instalador todavía requiere Windows y Winget para ${runtime.name}. La plataforma actual es ${currentRuntimePlatform().target}.';
      return;
    }
    if (runtime.id == 'node') {
      yield* _installNodeVersion(variant.wingetId, version, makeDefault);
      return;
    }
    if (runtime.id == 'rust') {
      yield* _installRustVersion(variant.wingetId, version, makeDefault);
      return;
    }
    if (runtime.id == 'go') {
      yield* _installGoVersion(variant.wingetId, version, makeDefault);
      return;
    }
    final packageId = runtimeWingetId(runtime.id, variant.wingetId, version);
    if (await isWingetPackageInstalled(packageId)) {
      yield '${runtime.name} $version: ya está instalado.';
      if (makeDefault) {
        yield* _setDefaultRuntime(runtime.id, packageId, version);
      }
      return;
    }
    final arguments = [
      'install',
      '--id',
      packageId,
      '--exact',
      '--source',
      'winget',
      if (runtime.id != 'java') ...['--version', version],
      '--silent',
      '--disable-interactivity',
      '--accept-source-agreements',
      '--accept-package-agreements',
    ];
    yield 'Instalando ${runtime.name} · $version...';
    final result = await _processService.run(
      'winget',
      arguments,
      timeout: const Duration(hours: 2),
    );
    yield _formatResult(runtime.name, result);
    if (result.exitCode != 0) return;
    if (!await isWingetPackageInstalled(packageId)) {
      yield '${runtime.name}: ADVERTENCIA, la instalación no pudo verificarse.';
      return;
    }
    yield '${runtime.name}: instalación verificada.';
    if (makeDefault) {
      yield* _setDefaultRuntime(runtime.id, packageId, version);
    }
  }

  static const _miseRuntimeNames = <String, String>{
    'php': 'php',
    'python': 'python',
    'java': 'java',
    'node': 'node',
    'dotnet': 'dotnet',
    'go': 'go',
    'rust': 'rust',
    'ruby': 'ruby',
    'deno': 'deno',
    'bun': 'bun',
    'zig': 'zig',
    'llvm': 'llvm',
    'powershell': 'powershell',
  };

  static const _runtimeExecutableNames = <String, String>{
    'php': 'php',
    'python': 'python',
    'java': 'java',
    'node': 'node',
    'dotnet': 'dotnet',
    'go': 'go',
    'rust': 'rustc',
    'ruby': 'ruby',
    'deno': 'deno',
    'bun': 'bun',
    'zig': 'zig',
    'llvm': 'clang',
    'powershell': 'pwsh',
  };

  Map<String, String> _miseEnvironment() => {
    'MISE_DATA_DIR': p.join(managedRuntimeRoot(), '.mise'),
    'MISE_INSTALL_STORE_DIR': p.join(managedRuntimeRoot(), 'installs'),
  };

  Future<({String? path, String? error})> _ensureManagedMise() async {
    final platform = currentRuntimePlatform();
    final managerDirectory = Directory(
      p.join(managedRuntimeRoot(), '.manager'),
    );
    final executable = File(
      p.join(managerDirectory.path, Platform.isWindows ? 'mise.exe' : 'mise'),
    );
    if (executable.existsSync()) return (path: executable.path, error: null);
    final archive = await _runtimeCatalog.miseBinaryFor(platform);
    if (archive == null) {
      return (
        path: null,
        error: 'mise no publica un binario verificado para ${platform.target}.',
      );
    }
    await managerDirectory.create(recursive: true);
    try {
      await _downloadFile(archive.uri.toString(), executable.path);
      final checksum = sha256
          .convert(await executable.readAsBytes())
          .toString();
      if (checksum.toLowerCase() != archive.sha256.toLowerCase()) {
        await executable.delete();
        return (path: null, error: 'La firma SHA-256 de mise no coincide.');
      }
      if (!Platform.isWindows) {
        final chmod = await _processService.run('chmod', [
          '700',
          executable.path,
        ]);
        if (chmod.exitCode != 0) {
          return (path: null, error: chmod.stderr);
        }
      }
      final verification = await _processService.run(executable.path, [
        '--version',
      ]);
      if (verification.exitCode != 0) {
        return (path: null, error: verification.stderr);
      }
      return (path: executable.path, error: null);
    } catch (error) {
      return (path: null, error: error.toString());
    }
  }

  Stream<String> _installManagedWithMise(
    DevelopmentRuntime runtime,
    String version,
    bool makeDefault,
  ) async* {
    final tool = _miseRuntimeNames[runtime.id];
    if (tool == null) {
      yield '${runtime.name}: todavía no tiene un adaptador portátil para ${currentRuntimePlatform().target}.';
      return;
    }
    yield 'Preparando el gestor portátil verificado para ${currentRuntimePlatform().target}...';
    final manager = await _ensureManagedMise();
    if (manager.path == null) {
      yield '${runtime.name}: ERROR al preparar mise: ${manager.error}';
      return;
    }
    final specification = '$tool@$version';
    final environment = _miseEnvironment();
    final install = await _processService.run(
      manager.path!,
      ['install', specification, '--yes'],
      environment: environment,
      timeout: const Duration(hours: 2),
    );
    yield _formatResult('${runtime.name} $version', install);
    if (install.exitCode != 0) return;
    final location = await _processService.run(manager.path!, [
      'where',
      specification,
    ], environment: environment);
    final installRoot = location.stdout
        .trim()
        .split(RegExp(r'[\r\n]+'))
        .lastOrNull;
    if (location.exitCode != 0 || installRoot == null || installRoot.isEmpty) {
      yield '${runtime.name}: se instaló, pero mise no devolvió su ubicación.';
      return;
    }
    final executableName = _runtimeExecutableNames[runtime.id]!;
    final candidates = [
      p.join(installRoot, 'bin', executableName),
      p.join(installRoot, executableName),
    ];
    final executable = candidates
        .map(File.new)
        .firstWhere(
          (file) => file.existsSync(),
          orElse: () => File(candidates.first),
        );
    if (!executable.existsSync()) {
      yield '${runtime.name}: no se encontró $executableName dentro de $installRoot.';
      return;
    }
    final metadataDirectory = Directory(
      p.join(managedRuntimeRoot(), '.metadata', runtime.id),
    );
    await metadataDirectory.create(recursive: true);
    final metadata = File(
      p.join(
        metadataDirectory.path,
        '$version-${currentRuntimePlatform().target}.json',
      ),
    );
    await metadata.writeAsString(
      jsonEncode({
        'version': version,
        'path': executable.path,
        'source': 'Requiem · mise',
      }),
    );
    yield '${runtime.name} $version instalado dentro de ${managedRuntimeRoot()}.';
    if (makeDefault) {
      yield* setRuntimeInstallationDefault(
        runtime: runtime,
        installation: RuntimeInstallation(
          version: version,
          path: executable.path,
          source: 'Requiem · mise',
          isDefault: false,
        ),
      );
    }
  }

  Future<List<RuntimeInstallation>> _detectManagedUnixRuntimes(
    DevelopmentRuntime runtime,
  ) async {
    final items = <RuntimeInstallation>[];
    final active = await _processService.run('which', [
      _runtimeExecutableNames[runtime.id] ?? runtime.id,
    ]);
    final activePath = active.exitCode == 0 ? active.stdout.trim() : '';
    final directory = Directory(
      p.join(managedRuntimeRoot(), '.metadata', runtime.id),
    );
    if (!directory.existsSync()) return items;
    await for (final entity in directory.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final data = jsonDecode(await entity.readAsString());
        final path = data['path']?.toString() ?? '';
        if (!File(path).existsSync()) continue;
        items.add(
          RuntimeInstallation(
            version: data['version']?.toString() ?? 'Desconocida',
            path: path,
            source: data['source']?.toString() ?? 'Requiem',
            isDefault: activePath == path,
          ),
        );
      } catch (_) {}
    }
    return items;
  }

  Stream<String> _setUnixRuntimeDefault(
    DevelopmentRuntime runtime,
    RuntimeInstallation installation,
  ) async* {
    final binaryDirectory = p.dirname(installation.path);
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      yield '${runtime.name}: no se encontró HOME para actualizar PATH.';
      return;
    }
    final profile = File(
      p.join(home, Platform.isMacOS ? '.zprofile' : '.profile'),
    );
    final start = '# >>> requiem:${runtime.id} >>>';
    final end = '# <<< requiem:${runtime.id} <<<';
    var contents = profile.existsSync() ? await profile.readAsString() : '';
    contents = contents.replaceAll(
      RegExp('${RegExp.escape(start)}[\\s\\S]*?${RegExp.escape(end)}\\s*'),
      '',
    );
    final variable = 'REQUIEM_${runtime.id.toUpperCase()}_HOME';
    final buffer = StringBuffer()
      ..writeln(contents.trimRight())
      ..writeln(start)
      ..writeln(
        "export $variable='${binaryDirectory.replaceAll("'", "'\\''")}'",
      )
      ..writeln('export PATH="\$$variable:\$PATH"');
    if (runtime.id == 'java') {
      final javaHome = p.basename(binaryDirectory) == 'bin'
          ? p.dirname(binaryDirectory)
          : binaryDirectory;
      buffer.writeln("export JAVA_HOME='${javaHome.replaceAll("'", "'\\''")}'");
    }
    buffer.writeln(end);
    await profile.writeAsString('${buffer.toString().trim()}\n');
    yield '${runtime.name} ${installation.version} será principal en terminales nuevas ($profile).';
  }

  Future<void> _writeUnixPathBlock(String id, String directory) async {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return;
    final profile = File(
      p.join(home, Platform.isMacOS ? '.zprofile' : '.profile'),
    );
    final start = '# >>> requiem-tool:$id >>>';
    final end = '# <<< requiem-tool:$id <<<';
    var contents = profile.existsSync() ? await profile.readAsString() : '';
    contents = contents.replaceAll(
      RegExp('${RegExp.escape(start)}[\\s\\S]*?${RegExp.escape(end)}\\s*'),
      '',
    );
    final escaped = directory.replaceAll('"', '\\"');
    await profile.writeAsString(
      '${contents.trimRight()}\n$start\nexport PATH="$escaped:\$PATH"\n$end\n',
    );
  }

  Stream<String> _installManagedPhp(String version, bool makeDefault) async* {
    final platform = currentRuntimePlatform();
    final targetRoot = managedRuntimeDirectory(
      'php',
      version,
      platform: platform,
    );
    final phpPath = p.join(targetRoot, 'php.exe');
    if (File(phpPath).existsSync()) {
      yield 'PHP $version ya está administrado por Requiem en $targetRoot.';
      if (makeDefault) {
        yield* setRuntimeInstallationDefault(
          runtime: developmentRuntimes.firstWhere(
            (runtime) => runtime.id == 'php',
          ),
          installation: RuntimeInstallation(
            version: version,
            path: phpPath,
            source: 'Requiem',
            isDefault: false,
          ),
        );
      }
      return;
    }
    final archive = await _runtimeCatalog.archiveFor(
      runtimeId: 'php',
      version: version,
      platform: platform,
    );
    if (archive == null) {
      yield 'PHP $version no ofrece un binario oficial compatible con ${platform.target}. En Windows, PHP publica actualmente binarios x86 y x64; no se instalará un paquete de otra arquitectura.';
      return;
    }
    if (Platform.isWindows && await hasWinget) {
      const runtimeDependency = 'Microsoft.VCRedist.2015+.x64';
      final dependencyId = platform.architecture == RuntimeArchitecture.x86
          ? 'Microsoft.VCRedist.2015+.x86'
          : runtimeDependency;
      if (!await isWingetPackageInstalled(dependencyId)) {
        yield 'Instalando el componente de sistema requerido por PHP ($dependencyId)...';
        final dependency = await _processService.run('winget', [
          'install',
          '--id',
          dependencyId,
          '--exact',
          '--silent',
          '--disable-interactivity',
          '--accept-source-agreements',
          '--accept-package-agreements',
        ], timeout: const Duration(minutes: 15));
        if (dependency.exitCode != 0) {
          yield _formatResult('Microsoft Visual C++ Runtime', dependency);
          return;
        }
      }
    }
    final downloadDirectory = Directory(
      p.join(managedRuntimeRoot(), '.downloads'),
    );
    await downloadDirectory.create(recursive: true);
    final archiveFile = File(
      p.join(downloadDirectory.path, 'php-$version-${platform.target}.zip'),
    );
    yield 'Descargando PHP $version oficial para ${platform.target}...';
    try {
      await _downloadFile(archive.uri.toString(), archiveFile.path);
      final actualChecksum = sha256.convert(await archiveFile.readAsBytes());
      if (actualChecksum.toString().toLowerCase() !=
          archive.sha256.toLowerCase()) {
        await archiveFile.delete();
        yield 'PHP $version: ERROR, la suma SHA-256 no coincide con el catálogo oficial.';
        return;
      }
      await Directory(targetRoot).create(recursive: true);
      final extraction = await _processService.run('powershell.exe', [
        '-NoProfile',
        '-Command',
        'Expand-Archive -LiteralPath \'${_powerShellLiteral(archiveFile.path)}\' -DestinationPath \'${_powerShellLiteral(targetRoot)}\' -Force',
      ], timeout: const Duration(minutes: 10));
      if (extraction.exitCode != 0 || !File(phpPath).existsSync()) {
        yield _formatResult('Extraer PHP $version', extraction);
        return;
      }
      final verification = await _processService.run(phpPath, ['--version']);
      if (verification.exitCode != 0) {
        yield _formatResult('Verificar PHP $version', verification);
        return;
      }
      yield 'PHP $version instalado en $targetRoot y verificado.';
      if (makeDefault) {
        yield* setRuntimeInstallationDefault(
          runtime: developmentRuntimes.firstWhere(
            (runtime) => runtime.id == 'php',
          ),
          installation: RuntimeInstallation(
            version: version,
            path: phpPath,
            source: 'Requiem',
            isDefault: false,
          ),
        );
      }
      _installationCache.remove('php');
    } catch (error) {
      yield 'PHP $version: ERROR durante la instalación administrada: $error';
    } finally {
      if (await archiveFile.exists()) await archiveFile.delete();
    }
  }

  Stream<String> _installNodeVersion(
    String managerId,
    String version,
    bool makeDefault,
  ) async* {
    if (!await isWingetPackageInstalled(managerId)) {
      yield 'Instalando NVM for Windows...';
      final manager = await _processService.run('winget', [
        'install',
        '--id',
        managerId,
        '--exact',
        '--silent',
        '--disable-interactivity',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ], timeout: const Duration(minutes: 15));
      yield _formatResult('NVM for Windows', manager);
      if (manager.exitCode != 0) return;
    }
    final command =
        '''\$nvm = @((Join-Path \$env:NVM_HOME 'nvm.exe'), (Join-Path \$env:APPDATA 'nvm\\nvm.exe'), (Join-Path \$env:ProgramData 'nvm\\nvm.exe')) | Where-Object { \$_ -and (Test-Path -LiteralPath \$_) } | Select-Object -First 1; if (-not \$nvm) { throw 'No se encontró nvm.exe después de instalarlo.' }; & \$nvm install $version${makeDefault ? "; if (\$LASTEXITCODE -eq 0) { & \$nvm use $version }" : ''}''';
    final result = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      command,
    ], timeout: const Duration(minutes: 30));
    yield _formatResult(
      'Node.js $version${makeDefault ? ' como predeterminado' : ''}',
      result,
    );
  }

  Stream<String> _installRustVersion(
    String managerId,
    String version,
    bool makeDefault,
  ) async* {
    if (!await isWingetPackageInstalled(managerId)) {
      final manager = await _processService.run('winget', [
        'install',
        '--id',
        managerId,
        '--exact',
        '--silent',
        '--disable-interactivity',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ], timeout: const Duration(minutes: 20));
      yield _formatResult('Rustup', manager);
      if (manager.exitCode != 0) return;
    }
    final rustup = p.join(
      Platform.environment['USERPROFILE'] ?? '',
      '.cargo',
      'bin',
      'rustup.exe',
    );
    final arguments = ['toolchain', 'install', version];
    final install = await _processService.run(
      rustup,
      arguments,
      timeout: const Duration(minutes: 30),
    );
    yield _formatResult('Rust $version', install);
    if (install.exitCode == 0 && makeDefault) {
      final select = await _processService.run(rustup, ['default', version]);
      yield _formatResult('Rust $version como predeterminado', select);
    }
  }

  Stream<String> _installGoVersion(
    String bootstrapId,
    String version,
    bool makeDefault,
  ) async* {
    if (!await isWingetPackageInstalled(bootstrapId)) {
      final bootstrap = await _processService.run('winget', [
        'install',
        '--id',
        bootstrapId,
        '--exact',
        '--silent',
        '--disable-interactivity',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ], timeout: const Duration(minutes: 20));
      yield _formatResult('Go base', bootstrap);
      if (bootstrap.exitCode != 0) return;
    }
    final toolName = 'go$version';
    final script =
        r'''
$tool = '__GO_TOOL__'
$go = Join-Path $env:ProgramFiles 'Go\bin\go.exe'
if (-not (Test-Path -LiteralPath $go)) { $go = 'go' }
& $go install "golang.org/dl/$tool@latest"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$wrapper = Join-Path $env:USERPROFILE "go\bin\$tool.exe"
& $wrapper download
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if ('__MAKE_DEFAULT__' -eq 'true') {
  $shim = Join-Path $env:LOCALAPPDATA 'Requiem\shims\go'
  New-Item -ItemType Directory -Force -Path $shim | Out-Null
  Set-Content -LiteralPath (Join-Path $shim 'go.cmd') -Value "@`"$wrapper`" %*" -Encoding Ascii
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  $parts = @($userPath -split ';' | Where-Object { $_ -and $_ -ne $shim })
  [Environment]::SetEnvironmentVariable('Path', (($shim + ';' + ($parts -join ';')).TrimEnd(';')), 'User')
  [Environment]::SetEnvironmentVariable('REQUIEM_GO_HOME', $shim, 'User')
}
'''
            .replaceAll('__GO_TOOL__', toolName)
            .replaceAll('__MAKE_DEFAULT__', makeDefault.toString());
    final result = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ], timeout: const Duration(minutes: 30));
    yield _formatResult(
      'Go $version${makeDefault ? ' como predeterminado' : ''}',
      result,
    );
  }

  Stream<String> _setDefaultRuntime(
    String runtimeId,
    String packageId,
    String version,
  ) async* {
    if (runtimeId == 'dotnet') {
      final globalJson = jsonEncode({
        'sdk': {'version': version, 'rollForward': 'latestPatch'},
      });
      final file = File(
        p.join(Platform.environment['USERPROFILE'] ?? '.', 'global.json'),
      );
      if (await file.exists()) {
        final backup = File('${file.path}.requiem.bak');
        if (!await backup.exists()) await file.copy(backup.path);
      }
      await file.writeAsString(globalJson);
      yield '.NET SDK $version configurado en ${file.path}; se conservó una copia del archivo anterior.';
      return;
    }
    const executables = <String, String>{
      'php': 'php.exe',
      'python': 'python.exe',
      'java': 'java.exe',
      'node': 'node.exe',
      'dotnet': 'dotnet.exe',
      'go': 'go.exe',
      'rust': 'rustc.exe',
      'mysql': 'mysql.exe',
      'postgresql': 'psql.exe',
      'mariadb': 'mariadb.exe',
      'ruby': 'ruby.exe',
      'deno': 'deno.exe',
      'bun': 'bun.exe',
      'zig': 'zig.exe',
      'llvm': 'clang.exe',
      'powershell': 'pwsh.exe',
    };
    final executable = executables[runtimeId];
    if (executable == null) return;
    final script =
        r'''
$packageId = '__PACKAGE_ID__'
$version = '__VERSION__'
$executable = '__EXECUTABLE__'
$runtimeId = '__RUNTIME_ID__'.ToUpperInvariant()
$roots = @(
  "$env:LOCALAPPDATA\Microsoft\WinGet\Packages",
  "$env:ProgramFiles\WinGet\Packages",
  "$env:LOCALAPPDATA\Programs",
  $env:ProgramFiles
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
$binary = Get-ChildItem $roots -Filter $executable -File -Recurse -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -like "*$packageId*" -or $_.FullName -like "*$version*" } |
  Sort-Object LastWriteTime -Descending |
  Select-Object -First 1
if (-not $binary) { throw "No se encontró $executable para $packageId $version." }
$binaryPath = $binary.Directory.FullName
$homeVariable = "REQUIEM_${runtimeId}_HOME"
$previous = [Environment]::GetEnvironmentVariable($homeVariable, 'User')
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @($userPath -split ';' | Where-Object { $_ -and $_ -ne $previous -and $_ -ne $binaryPath })
[Environment]::SetEnvironmentVariable($homeVariable, $binaryPath, 'User')
[Environment]::SetEnvironmentVariable('Path', (($binaryPath + ';' + ($parts -join ';')).TrimEnd(';')), 'User')
if ($executable -eq 'java.exe') { [Environment]::SetEnvironmentVariable('JAVA_HOME', $binary.Directory.Parent.FullName, 'User') }
Write-Output "$homeVariable=$binaryPath"
'''
            .replaceAll('__PACKAGE_ID__', packageId)
            .replaceAll('__VERSION__', version)
            .replaceAll('__EXECUTABLE__', executable)
            .replaceAll('__RUNTIME_ID__', runtimeId);
    final result = await _processService.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ]);
    yield _formatResult(
      '$runtimeId $version como predeterminado en PATH',
      result,
    );
  }

  List<String> _findOsppScripts() {
    final roots = [
      Platform.environment['ProgramFiles'],
      Platform.environment['ProgramFiles(x86)'],
    ].whereType<String>();

    final candidates = <String>[];
    for (final root in roots) {
      for (final version in const ['Office16', 'Office15']) {
        candidates.add(p.join(root, 'Microsoft Office', version, 'ospp.vbs'));
        candidates.add(
          p.join(root, 'Microsoft Office', 'root', version, 'ospp.vbs'),
        );
      }
    }

    return candidates.where((path) => File(path).existsSync()).toSet().toList();
  }

  Stream<String> _runAndYield(
    String executable,
    List<String> arguments, {
    String? label,
    String? workingDirectory,
    Duration timeout = const Duration(minutes: 30),
    bool accessDeniedIsWarning = false,
  }) async* {
    final result = await _processService.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      timeout: timeout,
    );
    yield _formatResult(
      label ?? '$executable ${arguments.join(' ')}',
      result,
      accessDeniedIsWarning: accessDeniedIsWarning,
    );
  }

  Stream<String> _runCscriptCommandsElevated(
    List<List<String>> commands, {
    required String label,
  }) async* {
    if (commands.isEmpty) return;
    final directory = await Directory.systemTemp.createTemp(
      'requiem-elevated-',
    );
    final log = File(p.join(directory.path, 'activate.log'));
    String quote(String value) => "'${_powerShellLiteral(value)}'";

    final elevatedScript = StringBuffer()
      ..writeln("\$ErrorActionPreference = 'Continue'")
      ..writeln("\$logPath = ${quote(log.path)}")
      ..writeln("'Requiem: operación elevada' | Out-File -LiteralPath \$logPath -Encoding utf8")
      ..writeln('\$requiemExit = 0');
    for (final command in commands) {
      elevatedScript
        ..writeln("'' | Out-File -LiteralPath \$logPath -Append -Encoding utf8")
        ..writeln(
          '\$requiemOutput = & cscript.exe //nologo ${command.map(quote).join(' ')} 2>&1',
        )
        ..writeln('\$requiemCommandExit = \$LASTEXITCODE')
        ..writeln(
          '\$requiemOutput | Out-File -LiteralPath \$logPath -Append -Encoding utf8',
        )
        ..writeln(
          'if (\$requiemCommandExit -ne 0) { \$requiemExit = \$requiemCommandExit }',
        );
    }
    elevatedScript.writeln('exit \$requiemExit');

    try {
      yield '$label: solicitando permisos de administrador…';
      final encoded = powershellEncodedCommand(elevatedScript.toString());
      final launcher =
          "try { \$process=Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -EncodedCommand $encoded' -Verb RunAs -WindowStyle Hidden -Wait -PassThru; exit \$process.ExitCode } catch { Write-Error \$_; exit 1223 }";
      final elevated = await _processService.run('powershell.exe', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        launcher,
      ], timeout: const Duration(minutes: 10));
      final output = await log.exists() ? await log.readAsString() : '';
      final diagnostics = output.trim().isNotEmpty
          ? output
          : elevated.stderr.trim().isNotEmpty
          ? elevated.stderr
          : 'El proceso elevado terminó sin crear el registro de activación.';
      yield _formatResult(
        label,
        ProcessResult(elevated.exitCode, diagnostics, elevated.stderr),
      );
    } finally {
      try {
        await directory.delete(recursive: true);
      } catch (_) {}
    }
  }

  String _formatResult(
    String label,
    ProcessResult result, {
    bool accessDeniedIsWarning = false,
  }) {
    final output = [
      if (result.stdout.trim().isNotEmpty) result.stdout.trim(),
      if (result.stderr.trim().isNotEmpty) result.stderr.trim(),
    ].join('\n');
    final licensingError = RegExp(
      r'(ERROR CODE|ERROR DESCRIPTION|0xC004F[0-9A-F]+)',
      caseSensitive: false,
    ).hasMatch(output);
    final accessDenied =
        accessDeniedIsWarning && output.toUpperCase().contains('0X80070005');
    final status = accessDenied
        ? 'ADVERTENCIA (requiere administrador)'
        : result.exitCode == 0 && !licensingError
        ? 'OK'
        : 'ERROR${result.exitCode == 0 ? '' : ' ${result.exitCode}'}';
    if (output.isEmpty) return '$label: $status';
    return '$label: $status\n$output';
  }

  String _officeConfigurationXml(OfficeDeploymentOption option) {
    final languages = option.languages
        .map((language) => '      <Language ID="${_xmlAttribute(language)}" />')
        .join('\n');
    return '''<Configuration>
  <Add OfficeClientEdition="${_xmlAttribute(option.clientEdition)}" Channel="${_xmlAttribute(option.channel)}">
    <Product ID="${_xmlAttribute(option.productId)}" PIDKEY="${_xmlAttribute(option.kmsProduct.key)}">
$languages
    </Product>
  </Add>
  <RemoveMSI />
  <Display Level="None" AcceptEULA="TRUE" />
  <Property Name="AUTOACTIVATE" Value="1" />
</Configuration>
''';
  }

  String _xmlAttribute(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('"', '&quot;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
  }

  Future<String?> _fetchOdtDownloadUrl() async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse(
          'https://www.microsoft.com/en-us/download/details.aspx?id=49117',
        ),
      );
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      );
      final response = await request.close();
      if (response.statusCode == 200) {
        final html = await response.transform(utf8.decoder).join();
        final regExp = RegExp(
          r'https://download\.microsoft\.com/[^\s"'
          '<>]*?officedeploymenttool[^s"'
          '<>]*?.exe',
        );
        final match = regExp.firstMatch(html);
        return match?.group(0);
      }
    } catch (_) {
      // ignore
    } finally {
      client.close();
    }
    return null;
  }

  Future<void> _downloadFile(String url, String savePath) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('Status code: ${response.statusCode}');
      }
      final file = File(savePath);
      final sink = file.openWrite();
      await response.pipe(sink);
    } finally {
      client.close();
    }
  }
}
