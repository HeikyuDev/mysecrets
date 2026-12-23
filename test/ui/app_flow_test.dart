import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysecrets/access/biometric_port.dart';
import 'package:mysecrets/access/gate_controller.dart';
import 'package:mysecrets/access/pin_service.dart';
import 'package:mysecrets/app/backup_file_port.dart';
import 'package:mysecrets/app/vault_controller.dart';
import 'package:mysecrets/data/vault_database.dart' hide Credential;
import 'package:mysecrets/main.dart';
import 'package:mysecrets/reminders/null_notifier.dart';
import 'package:mysecrets/reminders/reminder_service.dart';
import 'package:mysecrets/ui/screens/credential_detail_screen.dart';
import 'package:mysecrets/ui/screens/gate_screen.dart';
import 'package:mysecrets/ui/screens/home_screen.dart';
import 'package:mysecrets/ui/screens/unlock_screen.dart';
import 'package:mysecrets/vault/credential.dart';
import 'package:mysecrets/vault/crypto/crypto_worker.dart';
import 'package:mysecrets/vault/keys/key_manager.dart';
import 'package:mysecrets/vault/vault_service.dart';

import '../access/fakes.dart';
import '../vault/keys/in_memory_key_store.dart';

const _master = 'a much stronger master 42!';

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) =>
    states.forEach(tester.binding.handleAppLifecycleStateChanged);

const _leave = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _comeBack = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

/// Behaves like the system picker: covers the app until the test answers.
class _SystemPicker implements BackupFilePort {
  final WidgetTester tester;
  final Uint8List bytes;
  final answers = <Completer<void>>[];

  _SystemPicker(this.tester, this.bytes);

  Future<void> _cover() {
    answers.add(Completer());
    _lifecycle(tester, _leave);
    return answers.last.future;
  }

  @override
  Future<bool> save(
      {required String fileName, required Uint8List bytes}) async {
    await _cover();
    return true;
  }

  @override
  Future<Uint8List?> open() async {
    await _cover();
    return bytes;
  }
}

/// Lets a test finish a write after the vault was locked.
class _SlowController extends VaultController {
  Completer<void>? hold;

  _SlowController({
    required super.vault,
    required super.db,
    required super.gate,
    super.reminders,
    super.backupFiles,
  });

  @override
  Future<Credential> addCredential({
    required String platform,
    required String username,
    required String password,
    String? notes,
    int? rotationPolicyDays,
  }) async {
    final saved = await super.addCredential(
      platform: platform,
      username: username,
      password: password,
      notes: notes,
      rotationPolicyDays: rotationPolicyDays,
    );
    await hold?.future;
    return saved;
  }

  @override
  Future<void> deleteCredential(String id) async {
    await super.deleteCredential(id);
    await hold?.future;
  }
}

class _MemoryBackupFiles implements BackupFilePort {
  Uint8List? file;

  @override
  Future<bool> save(
      {required String fileName, required Uint8List bytes}) async {
    file = bytes;
    return true;
  }

  @override
  Future<Uint8List?> open() async => file;
}

void main() {
  late _SlowController controller;
  late _MemoryBackupFiles files;
  late DateTime now;
  String? clipboard;

  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    debugRunCryptoInline = true;
    clipboard = null;
    now = DateTime.utc(2026);
    files = _MemoryBackupFiles();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
      } else if (call.method == 'Clipboard.getData') {
        return {'text': clipboard};
      }
      return null;
    });
  });

  tearDown(() => debugRunCryptoInline = false);

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> startApp(WidgetTester tester,
      {bool pin = false,
      BiometricResult biometric = BiometricResult.canceled,
      BiometricPort? biometrics,
      BackupFilePort? backupFiles}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final store = InMemoryKeyStore();
    final db = VaultDatabase(NativeDatabase.memory());
    controller = _SlowController(
      vault: VaultService(keyManager: KeyManager(store), db: db),
      db: db,
      gate: GateController(
        pinService: PinService(),
        keyStore: store,
        quickUnlockStore: InMemoryQuickUnlockStore(),
        biometricPort: biometrics ?? StubBiometricPort(results: [biometric]),
        now: () => now,
      ),
      reminders: ReminderService(notifier: NullNotifier()),
      backupFiles: backupFiles ?? files,
    );
    await tester.pumpWidget(MySecretsApp(controller: controller));
    await settle(tester);

    await tester.enterText(find.byType(TextFormField).at(0), _master);
    await tester.enterText(find.byType(TextFormField).at(1), _master);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('Create my vault'));
    await settle(tester);
    if (pin) {
      await tester.enterText(find.byType(TextField).at(0), '123456');
      await tester.enterText(find.byType(TextField).at(1), '123456');
      await tester.tap(find.text('Enable quick unlock'));
    } else {
      await tester.tap(find.text('Skip for now'));
    }
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
  }

  Future<void> stopApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    await tester.runAsync(controller.db.close);
    await tester.pump(const Duration(minutes: 1));
  }

  Future<void> add(WidgetTester tester, String platform, String password) async {
    await tester.tap(find.byTooltip('Add credential'));
    await settle(tester);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), platform);
    await tester.enterText(fields.at(1), 'me@$platform');
    await tester.enterText(fields.at(2), password);
    await tester.pump();
    await tester.tap(find.text('Save credential'));
    await settle(tester);
  }

  testWidgets('add, search, reveal, copy, edit and delete a credential',
      (tester) async {
    await startApp(tester);
    await add(tester, 'GitHub', 'hunter2-A');
    expect(find.text('Saved GitHub'), findsOneWidget);
    await add(tester, 'Amazon', 'other');

    await tester.enterText(find.byType(TextField), 'git');
    await settle(tester);
    expect(find.text('Amazon'), findsNothing);
    await tester.tap(find.text('GitHub'));
    await settle(tester);

    expect(find.text('hunter2-A'), findsNothing);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(find.text('hunter2-A'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy password').last);
    await settle(tester);
    expect(clipboard, 'hunter2-A');
    await tester.pump(const Duration(seconds: 31));
    expect(clipboard, '', reason: 'cleared after 30 seconds');

    await tester.tap(find.byTooltip('Edit'));
    await settle(tester);
    await tester.enterText(find.byType(TextFormField).at(2), 'changed-B');
    await tester.tap(find.text('Save changes'));
    await settle(tester);
    expect(find.text('changed-B'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete'));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await settle(tester);
    expect(find.byType(CredentialDetailScreen), findsNothing);
    expect(controller.credentials.single.platform, 'Amazon');
    await stopApp(tester);
  });

  testWidgets('something else copied in the meantime is left alone',
      (tester) async {
    await startApp(tester);
    await add(tester, 'GitHub', 'hunter2-A');
    await tester.tap(find.byTooltip('Copy password'));
    await settle(tester);
    clipboard = 'shopping list';
    await tester.pump(const Duration(seconds: 31));
    expect(clipboard, 'shopping list');
    await stopApp(tester);
  });

  testWidgets('leaving the app hides open details and dialogs at once',
      (tester) async {
    await startApp(tester);
    await add(tester, 'GitHub', 'hunter2-A');
    await tester.tap(find.text('GitHub'));
    await settle(tester);
    await tester.tap(find.byTooltip('Show password'));
    await tester.tap(find.byTooltip('Delete'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(controller.phase, AppPhase.unlocked);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(controller.phase, AppPhase.locked);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(CredentialDetailScreen), findsNothing);
    expect(find.text('hunter2-A'), findsNothing);
    expect(find.byType(UnlockScreen), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('typing keeps the vault open', (tester) async {
    await startApp(tester);
    await tester.tap(find.byTooltip('Add credential'));
    await settle(tester);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 40));
      await tester.enterText(find.byType(TextFormField).at(0), 'text $i');
    }
    expect(controller.phase, AppPhase.unlocked);
    await tester.pump(const Duration(seconds: 61));
    expect(controller.phase, AppPhase.locked);
    await stopApp(tester);
  });

  testWidgets('a wrong PIN shows a countdown and then lets you in',
      (tester) async {
    await startApp(tester, pin: true);
    await tester.tap(find.byTooltip('Lock vault'));
    await settle(tester);
    expect(find.byType(GateScreen), findsOneWidget);

    await tester.enterText(find.byType(TextField), '000000');
    await settle(tester);
    expect(find.textContaining('Wrong PIN — wait'), findsOneWidget);

    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('wait'), findsNothing);
    await tester.enterText(find.byType(TextField), '123456');
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('the master passphrase works when the PIN is forgotten',
      (tester) async {
    await startApp(tester, pin: true);
    controller.lock();
    await settle(tester);
    await tester.tap(find.text('Use master passphrase'));
    await tester.pump();
    await tester.enterText(find.byType(TextFormField), 'wrong one');
    await tester.tap(find.text('Unlock'));
    await settle(tester);
    expect(find.text('Wrong passphrase'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), _master);
    await tester.tap(find.text('Unlock'));
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('returning to the app offers biometrics once', (tester) async {
    await startApp(tester, pin: true, biometric: BiometricResult.success);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(controller.phase, AppPhase.locked);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('a prompt that covers the app unlocks and never loops',
      (tester) async {
    final port = PendingBiometricPort();
    await startApp(tester, pin: true, biometrics: port);
    _lifecycle(tester, _leave);
    _lifecycle(tester, _comeBack);
    await settle(tester);
    expect(port.prompts, hasLength(1));

    // Cancelled full-screen prompt: must not ask again by itself.
    _lifecycle(tester, _leave);
    port.prompts.last.complete(BiometricResult.canceled);
    await tester.pump();
    _lifecycle(tester, _comeBack);
    await settle(tester);
    expect(port.prompts, hasLength(1));
    expect(find.byType(GateScreen), findsOneWidget);

    // Accepted full-screen prompt: opens the vault.
    await tester.tap(find.text('Use biometrics'));
    await tester.pump();
    _lifecycle(tester, _leave);
    port.prompts.last.complete(BiometricResult.success);
    await tester.pump();
    _lifecycle(tester, _comeBack);
    await settle(tester);
    expect(port.prompts, hasLength(2));
    expect(find.byType(HomeScreen), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('locking on screen does not ask for biometrics at once',
      (tester) async {
    final port = PendingBiometricPort();
    await startApp(tester, pin: true, biometrics: port);
    await tester.tap(find.byTooltip('Lock vault'));
    await settle(tester);
    expect(find.byType(GateScreen), findsOneWidget);
    expect(port.prompts, isEmpty);
    await stopApp(tester);
  });

  testWidgets('ten wrong PINs point to the master passphrase', (tester) async {
    await startApp(tester, pin: true);
    await tester.tap(find.byTooltip('Lock vault'));
    await settle(tester);
    for (var i = 0; i < 10; i++) {
      await tester.enterText(find.byType(TextField), '000000');
      await settle(tester);
      now = now.add(const Duration(seconds: 65));
      for (var s = 0; s < 65; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }
    expect(find.textContaining('PIN is turned off'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);

    await tester.tap(find.text('Use master passphrase'));
    await tester.pump();
    await tester.enterText(find.byType(TextFormField), _master);
    await tester.tap(find.text('Unlock'));
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Lock vault'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '123456');
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('the file picker keeps the vault open within its limit',
      (tester) async {
    final picker = _SystemPicker(tester, Uint8List(100));
    await startApp(tester, backupFiles: picker);
    await tester.tap(find.byTooltip('Settings'));
    await settle(tester);
    await tester.tap(find.text('Import backup'));
    await tester.pump(const Duration(seconds: 90));
    expect(controller.phase, AppPhase.unlocked);

    picker.answers.single.complete();
    await tester.pump();
    _lifecycle(tester, _comeBack);
    await settle(tester);
    expect(controller.phase, AppPhase.unlocked);
    expect(find.byType(AlertDialog), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('a file picked after the limit shows nothing over the lock',
      (tester) async {
    final picker = _SystemPicker(tester, Uint8List(100));
    await startApp(tester, backupFiles: picker);
    await tester.tap(find.byTooltip('Settings'));
    await settle(tester);
    await tester.tap(find.text('Import backup'));
    await tester.pump(const Duration(minutes: 3));
    expect(controller.phase, AppPhase.locked);

    // The answer lands before the next frame disposes the old screen.
    picker.answers.single.complete();
    await tester.idle();
    _lifecycle(tester, _comeBack);
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(UnlockScreen), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('a file picked right after a lock opens no dialog',
      (tester) async {
    final picker = _SystemPicker(tester, Uint8List(100));
    await startApp(tester, backupFiles: picker);
    await tester.tap(find.byTooltip('Settings'));
    await settle(tester);
    await tester.tap(find.text('Import backup'));
    await tester.pump();
    // No frame in between: in the background Flutter does not draw any.
    controller.lock();
    picker.answers.single.complete();
    await tester.idle();
    _lifecycle(tester, _comeBack);
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(UnlockScreen), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('a delete that ends after a lock never pops the lock screen',
      (tester) async {
    await startApp(tester);
    await add(tester, 'GitHub', 'p');
    await tester.tap(find.text('GitHub'));
    await settle(tester);
    await tester.tap(find.byTooltip('Delete'));
    await settle(tester);
    controller.hold = Completer();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await settle(tester);
    controller.lock();
    controller.hold!.complete();
    await tester.idle();
    await settle(tester);
    expect(find.byType(UnlockScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await stopApp(tester);
  });

  testWidgets('a lock during an async action never pops the lock screen',
      (tester) async {
    await startApp(tester);
    await tester.tap(find.byTooltip('Add credential'));
    await settle(tester);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'GitHub');
    await tester.enterText(fields.at(1), 'u');
    await tester.enterText(fields.at(2), 'p');
    await tester.pump();
    // Saving finishes after the lock but before the next frame, while the
    // closed screen is still mounted.
    controller.hold = Completer();
    await tester.tap(find.text('Save credential'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    controller.lock();
    controller.hold!.complete();
    await tester.idle();
    await settle(tester);
    expect(find.byType(UnlockScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await stopApp(tester);
  });

  testWidgets('export and import a backup from settings', (tester) async {
    await startApp(tester);
    await add(tester, 'GitHub', 'hunter2-A');
    await tester.tap(find.byTooltip('Settings'));
    await settle(tester);

    Future<void> run(String action) async {
      await tester.tap(find.text(action));
      await settle(tester);
      await tester.enterText(find.byType(TextFormField), _master);
      await tester.tap(find.text('Continue'));
      await settle(tester);
      await settle(tester);
    }

    await run('Export encrypted backup');
    expect(files.file, isNotNull);
    expect(find.text('Backup saved'), findsOneWidget);

    await controller.deleteCredential(controller.credentials.single.id);
    await run('Import backup');
    expect(find.text('Imported: 1 new, 0 updated, 0 unchanged'),
        findsOneWidget);
    expect(controller.credentials.single.password, 'hunter2-A');

    files.file = Uint8List.fromList(List.filled(100, 1));
    await run('Import backup');
    expect(find.text('This is not a valid mySecrets backup'), findsOneWidget);
    await stopApp(tester);
  });

  testWidgets('the generator fills the password field', (tester) async {
    await startApp(tester);
    await tester.tap(find.byTooltip('Add credential'));
    await settle(tester);
    await tester.tap(find.byTooltip('Generate strong password'));
    await settle(tester);
    await tester.tap(find.text('Passphrase'));
    await settle(tester);
    final value =
        tester.widget<Text>(find.byKey(const Key('generated-value'))).data!;
    expect(value.split('-'), hasLength(6));
    await tester.tap(find.text('Use this passphrase'));
    await settle(tester);
    final field = tester.widget<TextFormField>(find.byType(TextFormField).at(2));
    expect(field.controller!.text, value);
    await stopApp(tester);
  });
}
