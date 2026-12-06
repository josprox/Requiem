import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;

enum RuntimeOperatingSystem { windows, linux, macos, unsupported }

enum RuntimeArchitecture { x64, x86, arm64, arm, unsupported }

class RuntimePlatformInfo {
  final RuntimeOperatingSystem operatingSystem;
  final RuntimeArchitecture architecture;

  const RuntimePlatformInfo(this.operatingSystem, this.architecture);

  String get target => '${operatingSystem.name}-${architecture.name}';

  bool get isSupportedDesktop =>
      operatingSystem != RuntimeOperatingSystem.unsupported &&
      architecture != RuntimeArchitecture.unsupported;
}

RuntimePlatformInfo currentRuntimePlatform() {
  final operatingSystem = Platform.isWindows
      ? RuntimeOperatingSystem.windows
      : Platform.isLinux
      ? RuntimeOperatingSystem.linux
      : Platform.isMacOS
      ? RuntimeOperatingSystem.macos
      : RuntimeOperatingSystem.unsupported;
  final architecture = switch (Abi.current()) {
    Abi.windowsX64 || Abi.linuxX64 || Abi.macosX64 => RuntimeArchitecture.x64,
    Abi.windowsIA32 || Abi.linuxIA32 => RuntimeArchitecture.x86,
    Abi.windowsArm64 ||
    Abi.linuxArm64 ||
    Abi.macosArm64 => RuntimeArchitecture.arm64,
    Abi.linuxArm => RuntimeArchitecture.arm,
    _ => RuntimeArchitecture.unsupported,
  };
  return RuntimePlatformInfo(operatingSystem, architecture);
}

String managedRuntimeRoot({
  RuntimeOperatingSystem? operatingSystem,
  Map<String, String>? environment,
}) {
  final os = operatingSystem ?? currentRuntimePlatform().operatingSystem;
  final env = environment ?? Platform.environment;
  final context = p.Context(
    style: os == RuntimeOperatingSystem.windows
        ? p.Style.windows
        : p.Style.posix,
  );
  final home = env['HOME'] ?? env['USERPROFILE'] ?? Directory.systemTemp.path;
  return switch (os) {
    RuntimeOperatingSystem.windows => context.join(
      env['LOCALAPPDATA'] ?? context.join(home, 'AppData', 'Local'),
      'Requiem',
      'runtimes',
    ),
    RuntimeOperatingSystem.linux => context.join(
      env['XDG_DATA_HOME'] ?? context.join(home, '.local', 'share'),
      'requiem',
      'runtimes',
    ),
    RuntimeOperatingSystem.macos => context.join(
      home,
      'Library',
      'Application Support',
      'Requiem',
      'runtimes',
    ),
    RuntimeOperatingSystem.unsupported => context.join(
      Directory.systemTemp.path,
      'requiem',
      'runtimes',
    ),
  };
}

String managedRuntimeDirectory(
  String runtimeId,
  String version, {
  RuntimePlatformInfo? platform,
  Map<String, String>? environment,
}) {
  final target = platform ?? currentRuntimePlatform();
  final context = p.Context(
    style: target.operatingSystem == RuntimeOperatingSystem.windows
        ? p.Style.windows
        : p.Style.posix,
  );
  final safeVersion = version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
  return context.join(
    managedRuntimeRoot(
      operatingSystem: target.operatingSystem,
      environment: environment,
    ),
    runtimeId,
    safeVersion,
    target.target,
  );
}

bool isManagedRuntimePath(String value) {
  final root = p.normalize(p.absolute(managedRuntimeRoot()));
  final candidate = p.normalize(p.absolute(value));
  return candidate == root || p.isWithin(root, candidate);
}
