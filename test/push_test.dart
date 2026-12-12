import 'package:flutter_test/flutter_test.dart';
import 'package:campusstay/core/errors.dart';
import 'package:campusstay/features/push/push_router.dart';
import 'package:campusstay/features/push/push_service.dart';

void main() {
  test('a notification payload survives being turned into text and back', () {
    final data = {'type': 'message', 'conversation_id': 'abc', 'title': 'Room near EKSU'};
    expect(decodePushPayload(encodePushPayload(data)), data);
    expect(decodePushPayload(null), isEmpty);
    expect(decodePushPayload('not json'), isEmpty);
    expect(decodePushPayload('[1,2]'), isEmpty);
  });

  test('each notification type opens the right kind of screen', () {
    expect(pushTargetOf({'type': 'message'}), PushTarget.message);
    expect(pushTargetOf({'type': 'viewing_request'}), PushTarget.viewingRequest);
    expect(pushTargetOf({'type': 'viewing_update'}), PushTarget.viewingUpdate);
    expect(pushTargetOf({'type': 'listing'}), PushTarget.listing);
    expect(pushTargetOf({'type': 'review'}), PushTarget.review);
    expect(pushTargetOf({'type': 'test'}), PushTarget.other);
    expect(pushTargetOf({}), PushTarget.other);
  });

  test('alerts start off, and permission problems have their own explanation', () {
    expect(PushService.state.value, PushState.off);
    expect(describe(const AppException(AppErrorKind.pushDenied)).title, 'Notifications are blocked');
    expect(describe(const AppException(AppErrorKind.pushUnavailable, detail: 'No Firebase')).message, 'No Firebase');
  });
}
