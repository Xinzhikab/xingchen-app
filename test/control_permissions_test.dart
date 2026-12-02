import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/session.dart';

void main() {
  group('AppSession permission helpers', () {
    test('parseMemberCanControl reads nested server permissions', () {
      expect(
        AppSession.parseMemberCanControl({
          'username': 'yechen',
          'isOwner': false,
          'permissions': {'control': false, 'seek': false},
        }),
        isFalse,
      );

      expect(
        AppSession.parseMemberCanControl({
          'username': 'yechen',
          'isOwner': false,
          'permissions': {'control': true, 'seek': true},
        }),
        isTrue,
      );
    });

    test('parseMemberCanControl respects owner, admin, and flat fallbacks', () {
      expect(
        AppSession.parseMemberCanControl(
          {'username': 'alice'},
          owner: 'alice',
        ),
        isTrue,
      );
      expect(
        AppSession.parseMemberCanControl({
          'username': 'bob',
          'permissions': {'administrator': true, 'control': false},
        }),
        isTrue,
      );
      expect(
        AppSession.parseMemberCanControl({
          'username': 'carol',
          'control': true,
        }),
        isTrue,
      );
    });
  });
}
