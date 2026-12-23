import 'package:flutter/material.dart';

import '../../app/vault_controller.dart';
import '../../reminders/rotation_policy.dart';
import '../../vault/credential.dart';
import '../widgets/feedback.dart';
import 'credential_detail_screen.dart';
import 'credential_form_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  final VaultController controller;

  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _search = TextEditingController();

  VaultController get _controller => widget.controller;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _addCredential() async {
    final sessionOpen = _controller.watchSession();
    final saved = await Navigator.push<Credential>(
      context,
      MaterialPageRoute(
        builder: (_) => CredentialFormScreen(controller: _controller),
      ),
    );
    if (saved != null && mounted && sessionOpen()) {
      showMessage(context, 'Saved ${saved.platform}');
    }
  }

  void _open(Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  List<Credential> _matching(List<Credential> all) {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return all;
    return all
        .where((c) =>
            c.platform.toLowerCase().contains(query) ||
            c.username.toLowerCase().contains(query))
        .toList();
  }

  static bool _isDue(Credential c, DateTime now) => RotationPolicy.isDue(
      lastChangedUtc: c.lastChangedUtc,
      policyDays: c.rotationPolicyDays,
      nowUtc: now);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final now = DateTime.now().toUtc();
        final all = _controller.credentials;
        final visible = _matching(all);
        final due = all.where((c) => _isDue(c, now)).length;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: Text('mySecrets${due > 0 ? ' ($due due)' : ''}'),
            actions: [
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: 'Settings',
                onPressed: () =>
                    _open(SettingsScreen(controller: _controller)),
              ),
              IconButton(
                icon: const Icon(Icons.lock_outline),
                tooltip: 'Lock vault',
                onPressed: _controller.lock,
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton(
            onPressed: _addCredential,
            tooltip: 'Add credential',
            child: const Icon(Icons.add),
          ),
          body: Column(
            children: [
              if (_controller.unreadableCount > 0)
                MaterialBanner(
                  leading: const Icon(Icons.warning_amber),
                  content: Text('${_controller.unreadableCount} stored '
                      'credential(s) are damaged and cannot be shown.'),
                  actions: const [SizedBox.shrink()],
                ),
              if (all.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: TextField(
                    controller: _search,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) {
                      _controller.autoLock?.touch();
                      setState(() {});
                    },
                    decoration: InputDecoration(
                      hintText: 'Search',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              tooltip: 'Clear search',
                              onPressed: () => setState(_search.clear),
                            ),
                    ),
                  ),
                ),
              Expanded(child: _list(all, visible, now)),
            ],
          ),
        );
      },
    );
  }

  Widget _list(List<Credential> all, List<Credential> visible, DateTime now) {
    if (visible.isEmpty) {
      return Center(
        child: Text(
          all.isEmpty
              ? 'No credentials yet.\nTap + to add your first one.'
              : 'No matches.',
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView.builder(
      // Leaves room for the floating button under the last card.
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
      itemCount: visible.length,
      itemBuilder: (context, i) {
        final c = visible[i];
        return Card(
          key: ValueKey(c.id),
          child: ListTile(
            leading: _isDue(c, now)
                ? Icon(Icons.warning_amber,
                    color: Theme.of(context).colorScheme.error,
                    semanticLabel: 'Due for rotation')
                : const Icon(Icons.key),
            title: Text(c.platform),
            subtitle: Text(c.username),
            trailing: IconButton(
              icon: const Icon(Icons.copy),
              tooltip: 'Copy password',
              onPressed: () =>
                  copyWithFeedback(context, 'Password', c.password),
            ),
            onTap: () => _open(CredentialDetailScreen(
                controller: _controller, credentialId: c.id)),
          ),
        );
      },
    );
  }
}
