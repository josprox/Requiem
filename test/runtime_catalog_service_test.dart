import 'package:flutter_test/flutter_test.dart';
import 'package:requiem_tools/services/runtime_catalog_service.dart';

void main() {
  test('ordena versiones semánticas descendentes sin duplicados', () {
    expect(
      sortRuntimeVersions(['8.0.30', '8.5.1', '7.4.33', '8.5.8', '8.5.8']),
      ['8.5.8', '8.5.1', '8.0.30', '7.4.33'],
    );
  });

  test('compara versiones para ofrecer sólo actualizaciones posteriores', () {
    expect(isRuntimeVersionNewer('8.5.0', '8.4.28'), isTrue);
    expect(isRuntimeVersionNewer('8.4.28', '8.4.28'), isFalse);
    expect(isRuntimeVersionNewer('8.3.20', '8.4.28'), isFalse);
  });
}
