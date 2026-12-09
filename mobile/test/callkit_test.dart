import 'package:flutter_test/flutter_test.dart';
import 'package:hally/features/calls/callkit.dart';

void main() {
  test('call screen events read the native map; ids are compared in lower case', () {
    final e = CallKitEvent.fromMap({'action': 'accept', 'callId': 'AB-CD', 'familyId': 'f1', 'video': '1'});
    expect(e.action, 'accept');
    expect(e.callId, 'ab-cd');
    expect(e.familyId, 'f1');
  });

  test('CallKit is off outside the iPhone (tests, Android): nothing to register, ending is a no-op', () async {
    expect(IosCallKit.supported, isFalse);
    expect(await IosCallKit.waitForToken(), isNull);
    await IosCallKit.end('c1');
  });
}
