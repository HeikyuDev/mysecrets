import 'package:flutter/material.dart';

import '../../app/secure_clipboard.dart';

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Copies [value] as sensitive content and tells the user.
Future<void> copyWithFeedback(
    BuildContext context, String label, String value) async {
  String message;
  try {
    await SecureClipboard.instance.copySecret(value);
    message = '$label copied';
  } catch (_) {
    message = 'Could not copy';
  }
  if (context.mounted) showMessage(context, message);
}
