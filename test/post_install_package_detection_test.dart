import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:requiem_tools/models/post_install_config.dart';
import 'package:requiem_tools/services/post_install_service.dart';
import 'package:requiem_tools/services/runtime_storage_service.dart';

void main() {
  const mysql = PostInstallPackage(
    id: 'mysql',
    name: 'MySQL',
    description: 'Servidor',
    wingetId: 'Oracle.MySQL',
  );

  test('detecta por ID exacto de Winget', () {
    expect(isPackageDetectedExactly(mysql, {'oracle.mysql'}, const {}), isTrue);
  });

  test('no confunde un nombre parcial con otro producto', () {
    expect(
      isPackageDetectedExactly(mysql, const {}, {
        normalizeInstalledPackageName('MySQL Workbench 8.0 CE'),
      }),
      isFalse,
    );
  });

  test('normaliza marcas y espacios', () {
    expect(
      normalizeInstalledPackageName('  IntelliJ IDEA®  '),
      'intellij idea',
    );
  });

  test('extrae únicamente versiones válidas de Winget', () {
    expect(
      parseWingetVersions('''
Version
----------------
8.4.3
8.4.2
Texto no válido
'''),
      ['8.4.3', '8.4.2'],
    );
  });

  test('deriva paquetes paralelos desde versiones oficiales', () {
    expect(runtimeWingetId('php', 'PHP.PHP', '8.5.8'), 'PHP.PHP.8.5');
    expect(
      runtimeWingetId('java', 'EclipseAdoptium.Temurin.JDK', '25'),
      'EclipseAdoptium.Temurin.25.JDK',
    );
    expect(
      runtimeWingetId('postgresql', 'PostgreSQL.PostgreSQL', '18.7'),
      'PostgreSQL.PostgreSQL.18',
    );
  });

  test('acepta endpoints KMS dinámicos con o sin puerto', () {
    final defaultPort = KmsEndpoint.tryParse('kms.empresa.com');
    final customPort = KmsEndpoint.tryParse('https://kms.empresa.com:1690');

    expect(defaultPort?.address, 'kms.empresa.com:1688');
    expect(customPort?.host, 'kms.empresa.com');
    expect(customPort?.port, 1690);
    expect(KmsEndpoint.tryParse('kms.empresa.com/ruta'), isNull);
  });

  test('acepta claves API actuales e identificadores compatibles', () {
    final current = RequiemApiKey.tryParse(
      'rq_0123456789abcdef01234567_secret-with-at-least-16-chars',
    );
    final compatible = RequiemApiKey.tryParse(
      ' rq_legacy-token-id_0123456789abcdef0123456789abcdef\n',
    );

    expect(current?.tokenId, '0123456789abcdef01234567');
    expect(compatible?.tokenId, 'legacy-token-id');
  });

  test('rechaza claves API incompletas o deformadas', () {
    expect(RequiemApiKey.tryParse(''), isNull);
    expect(RequiemApiKey.tryParse('rq_short_0123456789abcdef'), isNull);
    expect(
      RequiemApiKey.tryParse('rq_0123456789abcdef_secret with spaces'),
      isNull,
    );
  });

  test('codifica scripts PowerShell en UTF-16LE para UAC', () {
    const source = "Write-Output 'operación elevada'";
    final bytes = base64.decode(powershellEncodedCommand(source));
    final codeUnits = <int>[];
    for (var index = 0; index < bytes.length; index += 2) {
      codeUnits.add(bytes[index] | (bytes[index + 1] << 8));
    }

    expect(String.fromCharCodes(codeUnits), source);
  });

  test('la renovación segura reautoriza antes de renovar productos', () async {
    final script = secureKmsRenewalScript(
      kmsHost: 'kms.example.test',
      kmsPort: 1688,
      renewWindows: true,
      renewOffice: false,
    );

    expect(script, contains('ProtectedData]::Unprotect'));
    expect(script, contains('System.Security.Cryptography.ProtectedData'));
    expect(script, contains('/api/v1/kms-access/challenge'));
    expect(script, contains('/api/v1/kms-access/authorize'));
    expect(script, isNot(contains("'/ato'")));
    expect(script, contains(r'$slmgr /ato'));
    expect(script, contains(r'if ($false)'));
    expect(script, isNot(contains('rq_0123456789abcdef')));

    if (Platform.isWindows) {
      final encoded = powershellEncodedCommand(script);
      final parser = await Process.run('powershell.exe', [
        '-NoProfile',
        '-Command',
        "\$source=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('$encoded')); \$tokens=\$null; \$errors=\$null; [Management.Automation.Language.Parser]::ParseInput(\$source,[ref]\$tokens,[ref]\$errors) | Out-Null; if (\$errors.Count -gt 0) { \$errors | ForEach-Object { Write-Error \$_.Message }; exit 1 }",
      ]);
      expect(parser.exitCode, 0, reason: parser.stderr.toString());

      final dpapi = await Process.run('powershell.exe', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-Command',
        r"Add-Type -AssemblyName System.Security; $raw=[System.Text.Encoding]::UTF8.GetBytes('requiem'); $protected=[System.Security.Cryptography.ProtectedData]::Protect($raw,$null,[System.Security.Cryptography.DataProtectionScope]::LocalMachine); $plain=[System.Security.Cryptography.ProtectedData]::Unprotect($protected,$null,[System.Security.Cryptography.DataProtectionScope]::LocalMachine); if ([System.Text.Encoding]::UTF8.GetString($plain) -ne 'requiem') { exit 1 }",
      ]);
      expect(dpapi.exitCode, 0, reason: dpapi.stderr.toString());
    }
  });

  test('interpreta instalaciones de runtime con versión, ruta y PATH', () {
    final installations = parseRuntimeInstallations('''
[
  {"Version":"8.4.3","Path":"C:\\\\php84\\\\php.exe","Source":"Instalación local","IsDefault":false},
  {"Version":"8.5.1","Path":"C:\\\\php85\\\\php.exe","Source":"PATH","IsDefault":true}
]
''');

    expect(installations, hasLength(2));
    expect(installations.first.version, '8.5.1');
    expect(installations.first.isDefault, isTrue);
    expect(installations.first.path, r'C:\php85\php.exe');
    expect(installations.last.source, 'Instalación local');
  });

  test('descarta respuestas de detección inválidas', () {
    expect(parseRuntimeInstallations('no es JSON'), isEmpty);
    expect(parseRuntimeInstallations(''), isEmpty);
  });

  test('calcula la raíz administrable sin incluir sólo bin', () {
    expect(
      runtimeInstallationRoot(
        'java',
        r'C:\Program Files\Eclipse Adoptium\jdk-21\bin\java.exe',
      ),
      r'C:\Program Files\Eclipse Adoptium\jdk-21',
    );
    expect(
      runtimeInstallationRoot('php', r'C:\xampp\php\php.exe'),
      r'C:\xampp\php',
    );
  });

  test('sólo habilita eliminación directa para runtimes seguros', () {
    final java = developmentRuntimes.firstWhere((item) => item.id == 'java');
    final postgres = developmentRuntimes.firstWhere(
      (item) => item.id == 'postgresql',
    );
    const external = RuntimeInstallation(
      version: '21',
      path: r'C:\Java\bin\java.exe',
      source: 'PATH',
      isDefault: true,
    );
    final managed = RuntimeInstallation(
      version: '17',
      path: p.join(
        managedRuntimeDirectory('postgresql', '17'),
        'bin',
        'psql.exe',
      ),
      source: 'Requiem',
      isDefault: false,
    );

    expect(canRemoveRuntimeInstallation(java, external, windows: true), isTrue);
    expect(
      canRemoveRuntimeInstallation(postgres, external, windows: true),
      isFalse,
    );
    expect(
      canRemoveRuntimeInstallation(postgres, managed, windows: true),
      isTrue,
    );
    expect(
      canRemoveRuntimeInstallation(java, external, windows: false),
      isFalse,
    );
  });

  test('el catálogo de herramientas cubre cada runtime publicado', () {
    for (final runtime in developmentRuntimes) {
      expect(
        ecosystemTools.any((tool) => tool.runtimeId == runtime.id),
        isTrue,
        reason: '${runtime.name} debe ofrecer al menos una herramienta',
      );
    }
  });

  test('detecta herramientas directamente en PATH sin ejecutarlas', () async {
    final directory = await Directory.systemTemp.createTemp(
      'requiem-tool-detection-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final executable = File(p.join(directory.path, 'composer.cmd'));
    await executable.writeAsString('@echo off');
    final composer = ecosystemTools.firstWhere((tool) => tool.id == 'composer');

    expect(
      findEcosystemToolExecutable(composer, [directory.path]),
      p.normalize(executable.path),
    );
  });

  test('genera IDs versionados para RubyInstaller', () {
    expect(
      runtimeWingetId('ruby', 'RubyInstallerTeam.RubyWithDevKit', '3.4.7-1'),
      'RubyInstallerTeam.RubyWithDevKit.3.4',
    );
  });

  test('genera perfiles que anteponen el runtime seleccionado en Windows', () {
    const directory = r'C:\Users\joss\AppData\Local\Requiem\runtimes\php\8.6.0';

    expect(
      windowsPathToMsysPath(directory),
      '/c/Users/joss/AppData/Local/Requiem/runtimes/php/8.6.0',
    );
    expect(
      windowsBashRuntimeProfileBlock('php', directory),
      contains(r'export PATH="$REQUIEM_PHP_HOME:$PATH"'),
    );
    expect(
      windowsPowerShellRuntimeProfileBlock('php', directory),
      contains(r'$env:Path = "$env:REQUIEM_PHP_HOME;'),
    );
    expect(
      windowsCmdRuntimeProfile('php', directory),
      contains(r'set "PATH=%REQUIEM_PHP_HOME%;%PATH%"'),
    );
  });

  test('todos los lenguajes ofrecen actualización con estrategia segura', () {
    final php = developmentRuntimes.firstWhere((item) => item.id == 'php');
    final java = developmentRuntimes.firstWhere((item) => item.id == 'java');
    const xampp = RuntimeInstallation(
      version: '8.4.28',
      path: r'C:\xampp\php\php.exe',
      source: 'PATH',
      isDefault: false,
    );
    final managed = RuntimeInstallation(
      version: '8.6.0',
      path: p.join(managedRuntimeDirectory('php', '8.6.0'), 'php.exe'),
      source: 'Requiem',
      isDefault: true,
    );

    expect(
      canUpdateRuntimeInstallationInPlace(php, xampp, windows: true),
      isTrue,
    );
    expect(
      canUpdateRuntimeInstallationInPlace(php, managed, windows: true),
      isFalse,
    );
    expect(
      canUpdateRuntimeInstallationInPlace(php, xampp, windows: false),
      isFalse,
    );
    expect(canUpdateRuntimeInstallation(php, xampp), isTrue);
    expect(canUpdateRuntimeInstallation(java, managed), isTrue);
  });
}
