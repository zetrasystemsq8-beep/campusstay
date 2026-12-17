import 'package:flutter_test/flutter_test.dart';
import 'package:campusstay/core/version.dart';

void main() {
  test('a local build with no build number shows the Android version code', () {
    expect(appVersionLabel('0.1.0', '1032'), '0.1.0 (1032)');
  });
}
