import 'dart:io';

import '../models/post_install_config.dart';
import 'process_service.dart';
import 'runtime_storage_service.dart';

enum ProgramPackageProvider { winget, homebrewCask, homebrewFormula, flatpak }

class ProgramPackageTarget {
  final ProgramPackageProvider provider;
  final String packageId;

  const ProgramPackageTarget(this.provider, this.packageId);
}

const _macOsPackages = <String, ProgramPackageTarget>{
  'vscode': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'visual-studio-code',
  ),
  'git': ProgramPackageTarget(ProgramPackageProvider.homebrewFormula, 'git'),
  'docker': ProgramPackageTarget(ProgramPackageProvider.homebrewCask, 'docker'),
  'chrome': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'google-chrome',
  ),
  'firefox': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'firefox',
  ),
  'android_studio': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'android-studio',
  ),
  'intellij': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'intellij-idea',
  ),
  'pycharm': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'pycharm',
  ),
  'webstorm': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'webstorm',
  ),
  'bruno': ProgramPackageTarget(ProgramPackageProvider.homebrewCask, 'bruno'),
  'termius': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'termius',
  ),
  'ollama': ProgramPackageTarget(
    ProgramPackageProvider.homebrewFormula,
    'ollama',
  ),
  'putty': ProgramPackageTarget(
    ProgramPackageProvider.homebrewFormula,
    'putty',
  ),
  'dia': ProgramPackageTarget(ProgramPackageProvider.homebrewCask, 'dia'),
  'teams': ProgramPackageTarget(
    ProgramPackageProvider.homebrewCask,
    'microsoft-teams',
  ),
  'obs': ProgramPackageTarget(ProgramPackageProvider.homebrewCask, 'obs'),
};

const _linuxPackages = <String, ProgramPackageTarget>{
  'vscode': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.visualstudio.code',
  ),
  'chrome': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.google.Chrome',
  ),
  'firefox': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'org.mozilla.firefox',
  ),
  'android_studio': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.google.AndroidStudio',
  ),
  'intellij': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.jetbrains.IntelliJ-IDEA-Community',
  ),
  'pycharm': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.jetbrains.PyCharm-Community',
  ),
  'webstorm': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.jetbrains.WebStorm',
  ),
  'bruno': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.usebruno.Bruno',
  ),
  'termius': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.termius.Termius',
  ),
  'dia': ProgramPackageTarget(ProgramPackageProvider.flatpak, 'org.gnome.Dia'),
  'obs': ProgramPackageTarget(
    ProgramPackageProvider.flatpak,
    'com.obsproject.Studio',
  ),
};

ProgramPackageTarget? programPackageTarget(
  PostInstallPackage package, {
  RuntimeOperatingSystem? operatingSystem,
}) {
  final platform = operatingSystem ?? currentRuntimePlatform().operatingSystem;
  return switch (platform) {
    RuntimeOperatingSystem.windows when package.wingetId.isNotEmpty =>
      ProgramPackageTarget(ProgramPackageProvider.winget, package.wingetId),
    RuntimeOperatingSystem.macos => _macOsPackages[package.id],
    RuntimeOperatingSystem.linux => _linuxPackages[package.id],
    _ => null,
  };
}

bool isProgramPackageSupported(
  PostInstallPackage package, {
  RuntimeOperatingSystem? operatingSystem,
}) =>
    package.externalUrl != null ||
    programPackageTarget(package, operatingSystem: operatingSystem) != null;

class ProgramPackageService {
  final ProcessService _processService;

  const ProgramPackageService(this._processService);

  Future<bool> managerAvailable(ProgramPackageProvider provider) async {
    final command = provider == ProgramPackageProvider.winget
        ? 'where.exe'
        : 'which';
    final executable = switch (provider) {
      ProgramPackageProvider.winget => 'winget',
      ProgramPackageProvider.homebrewCask ||
      ProgramPackageProvider.homebrewFormula => 'brew',
      ProgramPackageProvider.flatpak => 'flatpak',
    };
    final result = await _processService.run(command, [executable]);
    return result.exitCode == 0;
  }

  Future<bool> isInstalled(ProgramPackageTarget target) async {
    final result = switch (target.provider) {
      ProgramPackageProvider.winget => await _processService.run('winget', [
        'list',
        '--id',
        target.packageId,
        '--exact',
        '--disable-interactivity',
      ]),
      ProgramPackageProvider.homebrewCask => await _processService.run('brew', [
        'list',
        '--cask',
        target.packageId,
      ]),
      ProgramPackageProvider.homebrewFormula => await _processService.run(
        'brew',
        ['list', '--formula', target.packageId],
      ),
      ProgramPackageProvider.flatpak => await _processService.run('flatpak', [
        'info',
        '--user',
        target.packageId,
      ]),
    };
    return result.exitCode == 0;
  }

  Future<ProcessResult> install(ProgramPackageTarget target) {
    return switch (target.provider) {
      ProgramPackageProvider.winget => _processService.run('winget', [
        'install',
        '--id',
        target.packageId,
        '--exact',
        '--silent',
        '--disable-interactivity',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ], timeout: const Duration(hours: 2)),
      ProgramPackageProvider.homebrewCask => _processService.run('brew', [
        'install',
        '--cask',
        target.packageId,
      ], timeout: const Duration(hours: 2)),
      ProgramPackageProvider.homebrewFormula => _processService.run('brew', [
        'install',
        target.packageId,
      ], timeout: const Duration(hours: 2)),
      ProgramPackageProvider.flatpak => _processService.run('flatpak', [
        'install',
        '--user',
        '--noninteractive',
        '-y',
        'flathub',
        target.packageId,
      ], timeout: const Duration(hours: 2)),
    };
  }

  Future<ProcessResult> openUrl(String url) {
    if (Platform.isWindows) {
      return _processService.run('rundll32.exe', [
        'url.dll,FileProtocolHandler',
        url,
      ]);
    }
    return _processService.run(Platform.isMacOS ? 'open' : 'xdg-open', [url]);
  }
}
