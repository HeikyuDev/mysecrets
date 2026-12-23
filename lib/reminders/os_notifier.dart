import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../vault/credential.dart';
import 'reminder_service.dart';

/// OS notification adapter over flutter_local_notifications.
/// One notification per credential, id derived from the credential id so
/// re-running ReminderService stays idempotent (same id overwrites).
class OsNotifier implements NotifierPort {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  Future<void>? _initialization;
  bool _permissionRequested = false;

  static const String _channelId = 'rotation_reminders';

  Future<void> initialize() async {
    try {
      await (_initialization ??= _initializePlugin());
    } catch (_) {
      _initialization = null;
      rethrow;
    }
  }

  Future<void> _initializePlugin() async {
    const init = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
    );
    await _plugin.initialize(settings: init);
  }

  /// Asked for only when there is something to show, not on first launch.
  Future<void> _requestPermission() async {
    if (_permissionRequested) return;
    _permissionRequested = true;
    await _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  int _idFor(String credentialId) {
    final signed = credentialId.hashCode;
    return signed & 0x7fffffff;
  }

  @override
  Future<void> notify(Credential credential, int daysOverdue) async {
    await initialize();
    await _requestPermission();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        'Rotation reminders',
        channelDescription:
            'Reminds you when a stored password is due for rotation',
        importance: Importance.max,
        priority: Priority.high,
        // Keeps the platform name off the lock screen.
        visibility: NotificationVisibility.private,
      ),
    );
    await _plugin.show(
      id: _idFor(credential.id),
      title: 'Rotate your ${credential.platform} password',
      body: daysOverdue > 0
          ? 'It is $daysOverdue days past its rotation policy.'
          : 'Its rotation policy is due today.',
      notificationDetails: details,
      payload: credential.id,
    );
  }

  @override
  Future<void> clearFor(String credentialId) async {
    await initialize();
    await _plugin.cancel(id: _idFor(credentialId));
  }
}
