import 'package:flutter/material.dart';

import '../../app/vault_controller.dart';
import '../../reminders/rotation_policy.dart';
import '../../vault/credential.dart';
import '../widgets/feedback.dart';
import 'credential_form_screen.dart';

class CredentialDetailScreen extends StatefulWidget {
  final VaultController controller;
  final String credentialId;

  const CredentialDetailScreen(
      {super.key, required this.controller, required this.credentialId});

  @override
  State<CredentialDetailScreen> createState() => _CredentialDetailScreenState();
}

class _CredentialDetailScreenState extends State<CredentialDetailScreen> {
  bool _revealed = false;
  bool _busy = false;

  VaultController get _controller => widget.controller;

  Future<void> _edit(Credential credential) async {
    final sessionOpen = _controller.watchSession();
    final saved = await Navigator.push<Credential>(
      context,
      MaterialPageRoute(
        builder: (_) => CredentialFormScreen(
            controller: _controller, existing: credential),
      ),
    );
    if (saved != null && mounted && sessionOpen()) {
      showMessage(context, 'Saved ${saved.platform}');
    }
  }

  Future<void> _delete(Credential credential) async {
    final sessionOpen = _controller.watchSession();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${credential.platform}?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
            style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !sessionOpen()) return;
    await _run(
      () => _controller.deleteCredential(credential.id),
      done: 'Deleted ${credential.platform}',
      failed: 'Could not delete',
      closeWhenDone: true,
    );
  }

  Future<void> _markRotated(Credential credential) => _run(
        () => _controller.markChanged(credential.id),
        done: 'Marked as rotated today',
        failed: 'Could not update',
      );

  Future<void> _run(
    Future<void> Function() action, {
    required String done,
    required String failed,
    bool closeWhenDone = false,
  }) async {
    if (_busy) return;
    final sessionOpen = _controller.watchSession();
    setState(() => _busy = true);
    var succeeded = true;
    try {
      await action();
    } catch (_) {
      succeeded = false;
    }
    if (!mounted || !sessionOpen()) return;
    setState(() => _busy = false);
    showMessage(context, succeeded ? done : failed);
    if (succeeded && closeWhenDone) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final credential = _controller.credentials
            .where((c) => c.id == widget.credentialId)
            .firstOrNull;
        // Deleted, or the vault was just locked: this route is closing.
        if (credential == null) return const Scaffold();
        final notes = credential.notes;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: Text(credential.platform),
            actions: [
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'Edit',
                onPressed: _busy ? null : () => _edit(credential),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Delete',
                onPressed: _busy ? null : () => _delete(credential),
              ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Card(
                  child: ListTile(
                    title: const Text('Username'),
                    subtitle: Text(credential.username),
                    trailing: IconButton(
                      icon: const Icon(Icons.copy),
                      tooltip: 'Copy username',
                      onPressed: () => copyWithFeedback(
                          context, 'Username', credential.username),
                    ),
                  ),
                ),
                Card(
                  child: ListTile(
                    title: const Text('Password'),
                    subtitle: Text(
                      _revealed ? credential.password : '••••••••••••',
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(_revealed
                              ? Icons.visibility
                              : Icons.visibility_off),
                          tooltip:
                              _revealed ? 'Hide password' : 'Show password',
                          onPressed: () =>
                              setState(() => _revealed = !_revealed),
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy),
                          tooltip: 'Copy password',
                          onPressed: () => copyWithFeedback(
                              context, 'Password', credential.password),
                        ),
                      ],
                    ),
                  ),
                ),
                if (notes != null)
                  Card(
                    child: ListTile(
                      title: const Text('Notes'),
                      subtitle: Text(notes),
                    ),
                  ),
                _RotationCard(
                  credential: credential,
                  onMarkRotated:
                      _busy ? null : () => _markRotated(credential),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RotationCard extends StatelessWidget {
  final Credential credential;
  final VoidCallback? onMarkRotated;

  const _RotationCard({required this.credential, required this.onMarkRotated});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final age = now.difference(credential.lastChangedUtc).inDays;
    final policy = credential.rotationPolicyDays;
    final due = RotationPolicy.isDue(
        lastChangedUtc: credential.lastChangedUtc,
        policyDays: policy,
        nowUtc: now);
    final String status;
    if (policy == null) {
      status = 'No reminder';
    } else if (due) {
      status = 'Due for rotation (every $policy days)';
    } else {
      status = 'Next rotation in ${policy - age} days';
    }
    return Card(
      child: ListTile(
        leading: Icon(due ? Icons.warning_amber : Icons.autorenew,
            color: due ? Theme.of(context).colorScheme.error : null),
        title: Text(status),
        subtitle: Text(age <= 0
            ? 'Last changed today'
            : 'Last changed $age day${age == 1 ? '' : 's'} ago'),
        trailing: TextButton(
            onPressed: onMarkRotated, child: const Text('I changed it')),
      ),
    );
  }
}
