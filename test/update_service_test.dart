import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/services/update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('自动弹窗: 新版本首次可弹, 弹过后 24h 内不再弹', () async {
    expect(await UpdateService.shouldPrompt('v9.9.9'), isTrue);
    await UpdateService.markPrompted('v9.9.9');
    expect(await UpdateService.shouldPrompt('v9.9.9'), isFalse);
    // 换了更新的版本不受旧节流影响
    expect(await UpdateService.shouldPrompt('v9.9.10'), isTrue);
  });

  test('本次忽略: 该版本标记后可查', () async {
    expect(await UpdateService.isDismissed('v9.9.9'), isFalse);
    await UpdateService.dismiss('v9.9.9');
    expect(await UpdateService.isDismissed('v9.9.9'), isTrue);
    expect(await UpdateService.isDismissed('v9.9.10'), isFalse);
  });
}
