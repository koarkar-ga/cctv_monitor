import 'package:flutter_test/flutter_test.dart';
import 'package:hik_tpp_monitor/services/hp_netsdk_service.dart';

void main() {
  test('HpNetSdkService platform flag is bool', () {
    expect(HpNetSdkService.isSupported, isA<bool>());
  });
}
