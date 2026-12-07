import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:innocence_flutter/app/app_language.dart';
import 'package:innocence_flutter/app/session_controller.dart';
import 'package:innocence_flutter/core/local/offline_store.dart';
import 'package:innocence_flutter/core/platform/focus_notice_bridge.dart';
import 'package:innocence_flutter/features/auth/data/auth_api.dart';
import 'package:innocence_flutter/features/auth/data/auth_local_storage.dart';
import 'package:innocence_flutter/features/auth/domain/models/app_session.dart';
import 'package:innocence_flutter/features/plans/domain/models/today_plan.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test('explicit offline use restores the same local owner and plan on restart',
      () async {
    final directory = await Directory.systemTemp.createTemp('offline-restore-');
    final databasePath = '${directory.path}${Platform.pathSeparator}offline.db';
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final storage = AuthLocalStorage(preferences);
    final firstStore = _store(databasePath);
    final firstController = _controller(storage, preferences, firstStore);
    addTearDown(() async {
      firstController.dispose();
      await firstStore.close();
      await directory.delete(recursive: true);
    });

    await firstController.enterOfflineMode();
    expect(firstController.status, SessionStatus.offline);
    expect(storage.offlineModeActive, isTrue);
    final ownerScope = firstController.localOwnerScope;
    final plan = TodayPlan.empty().copyWith(
      items: const [
        TodayPlanItem(
          id: 0,
          title: 'Local task',
          completed: false,
          plannedMinutes: 30,
          actualMinutes: 0,
          startSlot: null,
          endSlot: null,
          sortOrder: 0,
        ),
      ],
    );
    await firstController.saveTodayPlan(plan);
    await firstStore.close();

    final restoredStore = _store(databasePath);
    final restoredController = _controller(storage, preferences, restoredStore);
    addTearDown(() async {
      restoredController.dispose();
      await restoredStore.close();
    });
    await restoredController.initialize();

    expect(restoredController.status, SessionStatus.offline);
    expect(restoredController.localOwnerScope, ownerScope);
    expect(restoredController.todayPlan.items.single.title, 'Local task');
    expect(restoredController.session, isNull);
    expect(restoredController.friendOverview.friends, isEmpty);
    expect(restoredController.notificationOverview.unreadCount, 0);
  });

  test('offline choice overrides retained online token until login or logout',
      () async {
    final directory = await Directory.systemTemp.createTemp('offline-token-');
    final databasePath = '${directory.path}${Platform.pathSeparator}offline.db';
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final storage = AuthLocalStorage(preferences);
    await storage.saveSession(const AppSession(
      accessToken: 'synthetic-token',
      tokenType: 'Bearer',
      userId: 42,
      deviceType: 'android',
      deviceSlot: 'mobile',
      deviceId: 'synthetic-device',
    ));
    final store = _store(databasePath);
    final controller = _controller(storage, preferences, store);
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await directory.delete(recursive: true);
    });

    await controller.enterOfflineMode();
    expect(storage.offlineModeActive, isTrue);
    expect(storage.readSession(), isNotNull);
    await store.close();

    final restoredStore = _store(databasePath);
    final restoredController = _controller(storage, preferences, restoredStore);
    addTearDown(() async {
      restoredController.dispose();
      await restoredStore.close();
    });
    await restoredController.initialize();
    expect(restoredController.status, SessionStatus.offline);
    expect(restoredController.session, isNull);

    await restoredController.logout();
    expect(storage.offlineModeActive, isFalse);
    expect(storage.readSession(), isNull);
    expect(restoredController.status, SessionStatus.unauthenticated);
    expect(await restoredStore.readLocalProfile(), isNotNull);
  });

  test('missing local profile does not silently create a replacement',
      () async {
    final directory = await Directory.systemTemp.createTemp('offline-missing-');
    final databasePath = '${directory.path}${Platform.pathSeparator}offline.db';
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final storage = AuthLocalStorage(preferences);
    await storage.setOfflineModeActive(true);
    final store = _store(databasePath);
    final controller = _controller(storage, preferences, store);
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await directory.delete(recursive: true);
    });

    await controller.initialize();
    expect(controller.status, SessionStatus.unauthenticated);
    expect(storage.offlineModeActive, isFalse);
    expect(await store.readLocalProfile(), isNull);
    expect(controller.bannerMessage, contains('本机资料'));
  });

  test('live card actions apply once to the current owner, timer and stage',
      () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final directory = await Directory.systemTemp.createTemp('timer-control-');
    final store = _store('${directory.path}/offline.db');
    final bridge = _ControlBridge();
    final controller = _controller(
        AuthLocalStorage(preferences), preferences, store,
        focusNoticeBridge: bridge);
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await directory.delete(recursive: true);
    });
    await controller.enterOfflineMode();
    final restored = Stream<void>.periodic(const Duration(milliseconds: 10));
    await restored
        .firstWhere((_) => !controller.pomodoro.busy)
        .timeout(const Duration(seconds: 5));
    await controller.startFocusSession(
        endTime: DateTime.now().add(const Duration(minutes: 10)));
    final owner = controller.localOwnerScope!;
    final id = controller.focusSession.sessionId;
    expect(controller.focusSession.active, isTrue,
        reason: controller.bannerMessage);
    final focus = <String, Object>{
      'command': 'togglePause',
      'key': '$owner/$id',
      'paused': false,
      'independent': false,
      'stage': '',
      'cycle': 0,
    };
    Future<void> click(Map<String, Object> args) =>
        bridge.handle!(MethodCall('timerControl', args));
    await click({'key': '$owner/$id'});
    await click({...focus, 'key': 'other/$id'});
    await click({...focus, 'key': '$owner/${id + 1}'});
    expect(controller.focusSession.paused, isFalse);
    await click(focus);
    await click(focus);
    expect(controller.focusSession.paused, isTrue);
    await click({...focus, 'paused': true});
    expect(controller.focusSession.paused, isFalse);

    await controller.pomodoro.start(5, 1, true);
    final timer = controller.pomodoro.timer;
    final study = <String, Object>{
      'command': 'togglePause',
      'key': '$owner/pomodoro/${timer.id}',
      'paused': false,
      'independent': true,
      'stage': 'study',
      'cycle': 1,
    };
    await click({...study, 'stage': 'break'});
    await click({...study, 'cycle': 2});
    expect(controller.pomodoro.timer.paused, isFalse);
    await click(study);
    await click(study);
    expect(controller.pomodoro.timer.paused, isTrue);
    expect(controller.focusSession.paused, isFalse);
    await click({...study, 'paused': true});
    expect(controller.pomodoro.timer.paused, isFalse);
    await click({...study, 'command': 'finish'});
    expect(controller.pomodoro.timer.active, isTrue);
    await click(study);
    await click({...study, 'paused': true, 'command': 'finish'});
    expect(controller.pomodoro.timer.active, isFalse);
    expect(controller.focusSession.active, isTrue);
    await click(focus);
    await click({...focus, 'paused': true, 'command': 'finish'});
    await click(focus);
    expect(controller.focusSession.active, isFalse);

    await controller.startFocusSession(
        endTime: DateTime.now().add(const Duration(minutes: 10)),
        bindPomodoro: true,
        pomodoroStudyMinutes: 5,
        pomodoroBreakMinutes: 1);
    final bound = {
      ...study,
      'key': '$owner/pomodoro/${controller.pomodoro.timer.id}'
    };
    await click(bound);
    expect(controller.focusSession.paused, isTrue);
    await controller.pomodoro.syncBoundFocus(controller.focusSession);
    expect(controller.pomodoro.timer.paused, isTrue);
    await click({...bound, 'paused': true, 'command': 'finish'});
    expect(controller.focusSession.active, isFalse);
    expect(controller.pomodoro.timer.active, isFalse);
  });

  test('saving an online session clears the offline startup choice', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final storage = AuthLocalStorage(preferences);
    await storage.setOfflineModeActive(true);

    await storage.saveSession(const AppSession(
      accessToken: 'synthetic-token',
      tokenType: 'Bearer',
      userId: 42,
      deviceType: 'android',
      deviceSlot: 'mobile',
      deviceId: 'synthetic-device',
    ));

    expect(storage.offlineModeActive, isFalse);
    expect(storage.readSession()?.userId, 42);
  });
}

OfflineStore _store(String databasePath) => OfflineStore(
      databaseFactory: databaseFactoryFfi,
      databasePathProvider: () async => databasePath,
    );

SessionController _controller(
  AuthLocalStorage storage,
  SharedPreferences preferences,
  OfflineStore store, {
  FocusNoticeBridge? focusNoticeBridge,
}) =>
    SessionController(
      authApi: AuthApi(),
      localStorage: storage,
      languageController: AppLanguageController(preferences),
      offlineStore: store,
      focusNoticeBridge: focusNoticeBridge,
      restoreOfflineOnStartup: true,
    );

class _ControlBridge extends FocusNoticeBridge {
  Future<void> Function(MethodCall)? handle;

  @override
  void setTimerControlHandler(Future<void> Function(MethodCall)? handler) {
    handle = handler;
  }
}
