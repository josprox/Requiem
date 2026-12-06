import 'package:flutter_test/flutter_test.dart';
import 'package:requiem_tools/main.dart';

void main() {
  test('un escritorio normal abre Tools aunque sea Linux', () {
    expect(
      isRequiemLiveEnvironment(linux: true, directoryExists: (_) => false),
      isFalse,
    );
  });

  test('el medio Linux Live conserva el instalador ISO', () {
    expect(
      isRequiemLiveEnvironment(
        linux: true,
        directoryExists: (path) => path == '/run/live/medium',
      ),
      isTrue,
    );
  });

  test('ningún directorio Live cambia el modo fuera de Linux', () {
    expect(
      isRequiemLiveEnvironment(linux: false, directoryExists: (_) => true),
      isFalse,
    );
  });
}
