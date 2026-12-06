import 'package:flutter_test/flutter_test.dart';
import 'package:requiem_tools/services/runtime_storage_service.dart';

void main() {
  test('usa una raíz local única por usuario en Windows', () {
    expect(
      managedRuntimeRoot(
        operatingSystem: RuntimeOperatingSystem.windows,
        environment: const {
          'LOCALAPPDATA': r'C:\Users\test\AppData\Local',
          'USERPROFILE': r'C:\Users\test',
        },
      ),
      r'C:\Users\test\AppData\Local\Requiem\runtimes',
    );
  });

  test('respeta XDG_DATA_HOME en Linux', () {
    expect(
      managedRuntimeRoot(
        operatingSystem: RuntimeOperatingSystem.linux,
        environment: const {
          'HOME': '/home/test',
          'XDG_DATA_HOME': '/home/test/.data',
        },
      ),
      '/home/test/.data/requiem/runtimes',
    );
  });

  test('crea rutas separadas por sistema y arquitectura', () {
    expect(
      managedRuntimeDirectory(
        'php',
        '8.5.1',
        platform: const RuntimePlatformInfo(
          RuntimeOperatingSystem.macos,
          RuntimeArchitecture.arm64,
        ),
        environment: const {'HOME': '/Users/test'},
      ),
      '/Users/test/Library/Application Support/Requiem/runtimes/php/8.5.1/macos-arm64',
    );
  });
}
