import 'package:flutter/material.dart';

import 'secret_field.dart';

/// Asks for a passphrase. Returns null when cancelled.
Future<String?> askPassphrase(
  BuildContext context, {
  required String title,
  required String message,
  VoidCallback? onActivity,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PassphraseDialog(
        title: title, message: message, onActivity: onActivity),
  );
}

class _PassphraseDialog extends StatefulWidget {
  final String title;
  final String message;
  final VoidCallback? onActivity;

  const _PassphraseDialog(
      {required this.title, required this.message, this.onActivity});

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _pass = TextEditingController();

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  void _submit() {
    if (_pass.text.isNotEmpty) Navigator.pop(context, _pass.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.message),
          const SizedBox(height: 16),
          SecretField(
            controller: _pass,
            label: 'Master passphrase',
            autofocus: true,
            onChanged: (_) => widget.onActivity?.call(),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        TextButton(onPressed: _submit, child: const Text('Continue')),
      ],
    );
  }
}
