import 'package:flutter_test/flutter_test.dart';
import 'package:requiem_tools/models/post_install_config.dart';
import 'package:requiem_tools/services/program_package_service.dart';
import 'package:requiem_tools/services/runtime_storage_service.dart';

void main() {
  final vscode = defaultPostInstallPackages.firstWhere(
    (package) => package.id == 'vscode',
  );
  final terminal = defaultPostInstallPackages.firstWhere(
    (package) => package.id == 'terminal',
  );

  test('elige un proveedor distinto por sistema', () {
    expect(
      programPackageTarget(
        vscode,
        operatingSystem: RuntimeOperatingSystem.windows,
      )?.provider,
      ProgramPackageProvider.winget,
    );
    expect(
      programPackageTarget(
        vscode,
        operatingSystem: RuntimeOperatingSystem.linux,
      )?.provider,
      ProgramPackageProvider.flatpak,
    );
    expect(
      programPackageTarget(
        vscode,
        operatingSystem: RuntimeOperatingSystem.macos,
      )?.provider,
      ProgramPackageProvider.homebrewCask,
    );
  });

  test('no ofrece paquetes exclusivos de Windows en otros sistemas', () {
    expect(
      isProgramPackageSupported(
        terminal,
        operatingSystem: RuntimeOperatingSystem.linux,
      ),
      isFalse,
    );
    expect(
      isProgramPackageSupported(
        terminal,
        operatingSystem: RuntimeOperatingSystem.windows,
      ),
      isTrue,
    );
  });
}
