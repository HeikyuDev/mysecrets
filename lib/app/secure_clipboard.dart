import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pointycastle/export.dart';

/// Copies secrets and clears them afterwards, unless something else was
/// copied in the meantime.
///
/// Android only lets the focused app read the clipboard, so when the delay
/// ends in the background the check runs as soon as the app is opened again.
class SecureClipboard with WidgetsBindingObserver {
  static final SecureClipboard instance = SecureClipboard();

  static const Duration clearAfter = Duration(seconds: 30);
  static const MethodChannel _channel = MethodChannel('mysecrets/clipboard');

  /// The window gets focus slightly after the app is resumed.
  static const Duration _focusDelay = Duration(milliseconds: 500);

  Timer? _timer;
  String? _copiedDigest;
  bool _due = false;
  bool _observing = false;

  Future<void> copySecret(String secret) async {
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    try {
      await _channel.invokeMethod<void>('copySensitive', secret);
    } on MissingPluginException {
      await Clipboard.setData(ClipboardData(text: secret));
    }
    _copiedDigest = _digest(secret);
    _due = false;
    _timer?.cancel();
    _timer = Timer(clearAfter, () {
      _due = true;
      _clearIfOurs();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _due) {
      _timer?.cancel();
      _timer = Timer(_focusDelay, _clearIfOurs);
    }
  }

  Future<void> _clearIfOurs() async {
    try {
      final current = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      // Null also means "not allowed to read now": keep it pending.
      if (current == null || !_due) return;
      if (current.isNotEmpty && _digest(current) == _copiedDigest) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
      _due = false;
      _copiedDigest = null;
    } on PlatformException {
      // Stays pending until the app is resumed again.
    }
  }

  static String _digest(String text) =>
      base64Encode(SHA256Digest().process(utf8.encode(text)));
}
