import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'dart:isolate';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:fortune_alarm/l10n/app_localizations.dart';
import '../data/models/alarm_model.dart';
import '../data/models/math_difficulty.dart';
import '../core/constants/mission_type.dart';
import 'notification_service.dart';
import 'fortune_push_service.dart';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 백그라운드 포트 이름 (main.dart와 동일해야 함)
const String kAlarmPortName = 'alarm_notification_port';

void _registerBackgroundAdapters() {
  if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(AlarmModelAdapter());
  if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(MissionTypeAdapter());
  if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(MathDifficultyAdapter());
}

@pragma('vm:entry-point')
void startCallback() {
  // Foreground Task가 시작될 때 호출되는 콜백
  FlutterForegroundTask.setTaskHandler(AlarmTaskHandler());
}

class AlarmTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // Task가 시작될 때 수행할 작업 (예: 알람 소리 재생, 진동 등)
    // 여기서는 UI를 띄우거나 필요한 리소스를 초기화할 수 있음
    debugPrint('[AlarmTaskHandler] onStart: $timestamp');
  }

  @override
  Future<void> onRepeatEvent(DateTime timestamp) async {
    // 주기적으로 수행할 작업 (필요한 경우)
    // 여기서는 단순히 유지
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isServiceStopped) async {
    // Task가 종료될 때 정리 작업
    debugPrint('[AlarmTaskHandler] onDestroy: $timestamp');
  }

  @override
  void onNotificationPressed() {
    // 알림을 눌렀을 때 앱을 실행
    FlutterForegroundTask.launchApp();
  }

  // 최신 버전에서는 onNotificationDismissed도 구현해야 할 수 있음 (선택 사항)
  @override
  void onNotificationDismissed() {
    debugPrint('[AlarmTaskHandler] onNotificationDismissed');
  }
}

@pragma('vm:entry-point')
Future<void> alarmCallback(int id) async {
  // 1. Flutter 엔진 및 기본 서비스 초기화 (최우선 순위)
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint('[AlarmScheduler] --- Alarm Callback Start ---');
  debugPrint('[AlarmScheduler] ID received: $id');

  // 즉시 알림 서비스 초기화 (Hive보다 먼저)
  final notificationService = NotificationService();
  
  // 로컬라이징 초기화
  AppLocalizations? l10n;
  try {
    l10n = await notificationService.getL10n();
    debugPrint('[AlarmScheduler] Localization loaded successfully.');
  } catch (e) {
    debugPrint('[AlarmScheduler] Localization load failed: $e');
    // 기본 로케일로 폴백
    try {
      String langCode = Platform.localeName.split('_')[0];
      Locale locale = Locale(langCode);
      if (!AppLocalizations.supportedLocales.contains(locale)) {
        locale = const Locale('en');
      }
      l10n = await AppLocalizations.delegate.load(locale);
    } catch (_) {}
  }

  try {
    await notificationService.init(null, isBackground: true);
    debugPrint('[AlarmScheduler] NotificationService Initialized Early.');
    // [리팩터] "무엇이든 간에 일단 기본 알림을 띄우는" Fail-safe를 제거했다.
    // 이전 구현은 기본 채널(사운드 미지정)로 먼저 띄운 뒤 곧바로 사용자 벨소리 채널로
    // 교체했는데, Android 는 같은 id + 다른 channelId 조합을 받으면 알림을 지우고
    // 재생성하므로 사운드가 0:00 부터 다시 틀어지고 isGradualVolume 이 깨졌다.
    // 실패 시의 Fail-safe 는 아래 바깥 catch 에서 처리한다.
  } catch (e) {
    debugPrint('[AlarmScheduler] CRITICAL: Failed to init notification service: $e');
  }

  // 날짜/시간 포맷팅 초기화
  await initializeDateFormatting();

  // 2. Foreground Service 시작 (앱 유지력 강화)
  try {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.restartService();
    } else {
      await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: l10n?.appTitle ?? 'Fortune Alarm',
        notificationText: l10n?.notificationWakeUpBody ?? 'Time to wake up!',
        notificationIcon: NotificationIcon(
          metaDataName: 'com.seriessnap.fortunealarm.notification_icon',
        ),
        callback: startCallback,
      );
    }
    debugPrint('[AlarmScheduler] Foreground Service Started.');
  } catch (e) {
    debugPrint('[AlarmScheduler] Foreground Service Start Failed: $e');
  }

  // [P0-4] 앱 전면 호출 순서 교정.
  // 예전에는 여기서 곧바로 앱을 띄웠는데, 앱이 콜드 스타트로 먼저 뜨면
  // main 의 _checkPendingAlarmFlag 가 아직 기록되지 않은 플래그를 읽고
  // "울릴 알람 없음"으로 판단해 알람 목록만 보여줬다(= 무음 제보의 한 경로).
  // 이제 pending 플래그를 기록·flush 한 뒤(아래 4-1) 앱을 띄우고,
  // Hive 읽기가 지연되더라도 화면은 뜨도록 3초 안전망만 남긴다.
  final launchSafetyTimer = Timer(const Duration(seconds: 3), () {
    debugPrint('[AlarmScheduler] Launch safety net fired (flag write took too long).');
    unawaited(_launchAppWithRetry());
  });

  // 3. Hive 및 데이터 로드
  Box<AlarmModel>? box;
  try {
    _registerBackgroundAdapters();
    // [중요] NotificationService에서 이미 초기화되었으므로 바로 박스를 열 수 있음
    // 알람 데이터 검색
    AlarmModel? alarm;
    try {
      box = await Hive.openBox<AlarmModel>('alarms');
      for (final a in box.values) {
        if (AlarmSchedulerService.getStableId(a.id) == id) {
          alarm = a;
          break;
        }
      }
    } catch (e) {
      debugPrint('[AlarmScheduler] Error opening Hive box: $e');
    }

    // 4. 알람 로직 수행 (데이터 로드 성공 시)
    if (alarm != null && alarm.isEnabled) {
      debugPrint('[AlarmScheduler] Found Alarm: ${alarm.id}.');

      final now = DateTime.now();

      // [핵심 수정] 미션 완료 후 뒤늦게 도착한 중복 콜백이 즉시 재울림을 유발함.
      // 반복 알람은 콜백 시점에 이미 다음날로 갱신되어 있으므로,
      // 알람 시간이 미래(2분 초과)라면 이번 콜백은 절대 울리면 안 된다.
      if (alarm.time.isAfter(now.add(const Duration(minutes: 2)))) {
        debugPrint('[AlarmScheduler] Alarm time ${alarm.time} is in the future (now: $now). Stale duplicate callback. Cancelling fail-safe and returning.');
        try {
          await notificationService.cancelNotification(id);
        } catch (_) {}
        return;
      }

      // -------------------------------------------------------------------------
      // [CRITICAL FIX] 다음 알람 예약 로직을 최우선으로 이동 (선 예약, 후 실행)
      // 앱이 소리 재생 중 강제 종료되더라도 다음 알람은 이미 시스템에 등록되어 있어야 합니다.
      // -------------------------------------------------------------------------
      if (alarm.repeatDays.any((d) => d)) {
        debugPrint('[AlarmScheduler] [Priority] Rescheduling next repeat IMMEDIATELY...');
        DateTime referenceTime = DateTime.now();
        if (referenceTime.isBefore(alarm.time)) referenceTime = alarm.time;
        
        final nextTime = AlarmSchedulerService.calculateNextTime(alarm.time, alarm.repeatDays, referenceTime: referenceTime);
        final nextAlarm = alarm.copyWith(time: nextTime);
        
        // Hive 업데이트
        await box?.put(nextAlarm.id, nextAlarm);
        
        // AndroidAlarmManager에 다음 스케줄 등록
        // [중요] isRescheduling: true로 설정하여 현재 울리고 있는 소리(Notification)를 끄지 않도록 함
        await AlarmSchedulerService.scheduleAlarm(nextAlarm, isRescheduling: true);
        debugPrint('[AlarmScheduler] [Priority] Next alarm secured at $nextTime');
      } else {
        // 일회성 알람인 경우 UI에서 사용자가 해제할 때까지 활성화 상태 유지 (화면 팝업을 위해)
        debugPrint('[AlarmScheduler] [Priority] One-time alarm. Keeping enabled until dismissed by user.');
      }
      // -------------------------------------------------------------------------

      // 시간 검증 (너무 늦게 울린 경우)
      final difference = now.difference(alarm.time);
      if (difference.inMinutes > 90) {
        debugPrint('[AlarmScheduler] Too late (>90m). Cancelling notification.');
        await notificationService.cancelNotification(id); 
        return;
      }

      String payload = alarm.id;
      String body = l10n?.notificationWakeUpBody ?? 'Time to wake up!';
      if (alarm.missionType != MissionType.none) {
        body = l10n?.notificationMissionBody ?? 'Complete the mission to turn off the alarm!';
      }
      
      if (alarm.id.endsWith('_safety')) {
        body = l10n?.notificationSafetyBody ?? 'The alarm has been forced to close! Please complete the mission.';
      }

      // 미션 상태 체크 (중복 실행 방지)
      bool suppressRinging = false;
      try {
        final stateBox = await Hive.openBox('app_state');
        final activeBaseId = stateBox.get('active_alarm_mission_base_id') as String?;
        final startedAtStr = stateBox.get('active_alarm_mission_started_at') as String?;
        if (activeBaseId != null && startedAtStr != null) {
          final startedAt = DateTime.tryParse(startedAtStr);
          if (startedAt != null && DateTime.now().difference(startedAt) < const Duration(minutes: 5)) {
             final baseId = alarm.id.replaceAll('_snooze', '').replaceAll('_safety', '');
             suppressRinging = baseId == activeBaseId;
          } else {
             await stateBox.delete('active_alarm_mission_base_id');
             await stateBox.delete('active_alarm_mission_started_at');
          }
        }
        // [추가] 이미 울리고 있는 동일 알람의 중복 콜백 억제.
        // 미션 시작 전이라도 ringing 화면이 떠 있으면 두 번째 콜백은 무시한다.
        if (!suppressRinging) {
          final ringingId = stateBox.get('active_ringing_alarm_id') as String?;
          final ringingAtStr = stateBox.get('active_ringing_set_at') as String?;
          if (ringingId != null && ringingAtStr != null) {
            final ringingAt = DateTime.tryParse(ringingAtStr);
            if (ringingAt != null && DateTime.now().difference(ringingAt) < const Duration(minutes: 5)) {
              final baseId = alarm.id.replaceAll('_snooze', '').replaceAll('_safety', '');
              final ringingBase = ringingId.replaceAll('_snooze', '').replaceAll('_safety', '');
              if (baseId == ringingBase) {
                debugPrint('[AlarmScheduler] Duplicate callback for already-ringing alarm. Suppressing.');
                suppressRinging = true;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[AlarmScheduler] Mission state check failed: $e');
      }

      if (!suppressRinging) {
        try {
          final stateBox = await Hive.openBox('app_state');
          await stateBox.put('pending_alarm_payload', payload);
          await stateBox.put('pending_alarm_set_at', DateTime.now().toIso8601String());
          await stateBox.flush(); // [중요] 즉시 파일에 쓰기 보장
          debugPrint('[AlarmScheduler] Pending alarm flag stored and flushed for payload: $payload');

          // 4-1. 플래그 기록을 끝낸 뒤에야 앱을 띄운다.
          // (앱이 먼저 뜨면 main 이 빈 플래그를 읽고 목록 화면만 보여준다)
          launchSafetyTimer.cancel();
          unawaited(_launchAppWithRetry());
        } catch (e) {
          debugPrint('[AlarmScheduler] Failed to store pending alarm flag: $e');
        }
        
        // UI Isolate로 신호 전송
        final SendPort? uiSendPort = IsolateNameServer.lookupPortByName(kAlarmPortName);
        uiSendPort?.send(payload);

        // 설정된 알람 정보로 새 알림 생성 (실제 소리와 진동으로 업데이트)
        await notificationService.showAlarmNotification(
          id: id,
          title: l10n?.appTitle ?? 'Fortune Alarm',
          body: body,
          payload: payload,
          soundName: alarm.ringtonePath,
          vibrationPattern: alarm.vibrationPattern,
          isGradualVolume: alarm.isGradualVolume,
          isVibrationEnabled: alarm.isVibrationEnabled,
          isSoundEnabled: alarm.isSoundEnabled,
        );
        debugPrint('[AlarmScheduler] Notification CREATED with real data (Sound: ${alarm.ringtonePath}, Vibration: ${alarm.isVibrationEnabled}).');
      } else {
        debugPrint('[AlarmScheduler] Suppressing ringing due to active mission.');
        await notificationService.cancelNotification(id); 
      }
      
    } else {
      // 알람이 없거나 꺼진 상태면 남은 알림이 없도록 정리한다.
      // (유지하면 좀비 노티가 되어 재시작 복원 경로를 유발함)
      debugPrint('[AlarmScheduler] Alarm not found or disabled. Cancelling notification.');
      try {
        await notificationService.cancelNotification(id);
      } catch (_) {}
    }

  } catch (e, stackTrace) {
    debugPrint('[AlarmScheduler] FATAL in alarmCallback: $e');
    debugPrint(stackTrace.toString());
    // 알람 로드/표시에 실패했다. 최소한 기본 알림이라도 띄워 사용자가 못 듣게 되는 것을 막는다.
    try {
      await notificationService.showAlarmNotification(
        id: id,
        title: l10n?.appTitle ?? 'Fortune Alarm',
        body: l10n?.notificationWakeUpBody ?? 'Time to wake up!',
        payload: 'failed_$id',
        soundName: null, // 기본 채널의 시스템 알림음
        isVibrationEnabled: true,
      );
    } catch (e2) {
      debugPrint('[AlarmScheduler] CRITICAL: Fail-safe notification also failed: $e2');
    }
  } finally {
    launchSafetyTimer.cancel();
    if (box != null && box.isOpen) await box.close();
  debugPrint('[AlarmScheduler] --- Alarm Callback End ---');
  }
}

/// 앱 전면 호출 진행 중 여부 (콜백 안에서 두 번 호출되므로 재시도 루프 중복 방지)
bool _launchingApp = false;

/// 앱 실행 시도 (Android 10+ 백그라운드 액티비티 시작 제한 대응)
///
/// `FlutterForegroundTask.launchApp()` 은 Android 10+ 의 백그라운드 액티비티
/// 시작(BAL) 제한에 걸려도 예외를 던지지 않고 그냥 아무 일도 하지 않는다.
/// 예전 구현은 "예외가 없으면 성공"으로 보고 1회 만에 끝나서, 화면이 뜨지 않아도
/// 재시도가 없었다. 이제는 호출 후 실제 전면 여부(isAppOnForeground)를 확인하고,
/// 전면이 될 때까지 제한된 횟수(최대 4회, 합계 약 2.5초)로만 다시 시도한다.
/// 끝까지 막히면 풀스크린 인텐트 알림(showAlarmNotification)이 마지막 경로가 된다.
@pragma('vm:entry-point')
Future<void> _launchAppWithRetry() async {
  if (_launchingApp) return;
  _launchingApp = true;

  const int maxAttempts = 4;
  try {
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        FlutterForegroundTask.launchApp();
      } catch (e) {
        debugPrint('[AlarmScheduler] launchApp() threw: $e (attempt $attempt)');
      }

      // 액티비티 전환이 반영될 시간을 준 뒤 실제 전면 상태를 확인한다.
      await Future.delayed(Duration(milliseconds: 250 * attempt));

      bool isForeground = false;
      try {
        isForeground = await FlutterForegroundTask.isAppOnForeground;
      } catch (e) {
        debugPrint('[AlarmScheduler] isAppOnForeground check failed: $e');
      }

      if (isForeground) {
        debugPrint('[AlarmScheduler] App is on foreground (attempt $attempt). Stop launching.');
        return;
      }

      // 화면이 꺼져 있으면 백그라운드 시작 제한이 더 강하게 걸린다.
      // 다음 시도 전에 기기 화면을 먼저 깨운다.
      try {
        FlutterForegroundTask.wakeUpScreen();
      } catch (e) {
        debugPrint('[AlarmScheduler] wakeUpScreen() failed: $e');
      }
    }

    debugPrint('[AlarmScheduler] launchApp was blocked by the OS after $maxAttempts attempts. '
        'Falling back to the full-screen alarm notification.');
  } finally {
    _launchingApp = false;
  }
}

@pragma('vm:entry-point')
class AlarmSchedulerService {
  @pragma('vm:entry-point')
  static Future<void> init({bool deferReschedule = false}) async {
    await AndroidAlarmManager.initialize();
    // [추가] 앱 시작 시 자가 치유(Self-Healing):
    // OS 업데이트나 강제 종료로 인해 사라진 알람 스케줄을 복구합니다.
    //
    // [P0-5] 하지만 runApp 이전에 바로 돌리면 '지금 울려야 할 알람'을
    // '이미 지난 반복 알람'으로 오판해 내일로 덮어쓰고 알림까지 취소한다.
    // 그래서 main 에서는 deferReschedule: true 로 초기화만 하고,
    // 첫 프레임 이후 rescheduleExistingAlarms() 를 지연 호출한다.
    if (deferReschedule) {
      debugPrint('[AlarmScheduler] init: reschedule deferred until after runApp.');
      return;
    }
    await _rescheduleExistingAlarms();
  }

  /// main 이 runApp 이후 지연 호출하는 공개 진입점.
  /// 알람이 울리는 중이면 아무 것도 건드리지 않는다.
  static Future<void> rescheduleExistingAlarms() async {
    if (await _isAlarmTriggerInProgress()) {
      debugPrint('[AlarmScheduler] Skipping reschedule: an alarm is triggering right now.');
      return;
    }
    await _rescheduleExistingAlarms();
  }

  /// 지금 알람이 울리는 중인지(또는 방금 울리기 시작했는지) 전체 관점에서 판단한다.
  /// pending 플래그(2분)·울림 플래그(6시간)를 본다.
  static Future<bool> _isAlarmTriggerInProgress() async {
    try {
      final stateBox = Hive.isBoxOpen('app_state')
          ? Hive.box('app_state')
          : await Hive.openBox('app_state');
      final now = DateTime.now();

      final pendingPayload = stateBox.get('pending_alarm_payload');
      final pendingAtStr = stateBox.get('pending_alarm_set_at') as String?;
      if (pendingPayload != null && pendingPayload.toString().isNotEmpty) {
        final pendingAt = pendingAtStr != null ? DateTime.tryParse(pendingAtStr) : null;
        if (pendingAt == null ||
            now.difference(pendingAt) <= const Duration(minutes: 2)) {
          return true;
        }
      }

      final ringingId = stateBox.get('active_ringing_alarm_id') as String?;
      final ringingAtStr = stateBox.get('active_ringing_set_at') as String?;
      if (ringingId != null && ringingId.isNotEmpty) {
        final ringingAt = ringingAtStr != null ? DateTime.tryParse(ringingAtStr) : null;
        if (ringingAt == null ||
            now.difference(ringingAt) <= const Duration(hours: 6)) {
          return true;
        }
      }
    } catch (e) {
      debugPrint('[AlarmScheduler] Could not check trigger state: $e');
    }
    return false;
  }

  /// 앱 시작 시 기존 알람 상태를 확인하고 필요한 경우 재스케줄링
  static Future<void> _rescheduleExistingAlarms() async {
    try {
      debugPrint('[AlarmScheduler] Checking for alarms to reschedule...');
      // Hive가 이미 초기화되었다고 가정 (main.dart에서 호출)
      // 만약 초기화되지 않았다면 에러가 날 수 있으므로 체크
      if (!Hive.isBoxOpen('alarms')) {
        // 경로를 알 수 없으므로 여기서는 안전하게 리턴하거나, 
        // main에서 init 호출 순서를 보장해야 함.
        // 보통 init()은 Hive.initFlutter() 이후에 호출됨.
        final dir = await getApplicationDocumentsDirectory();
        Hive.init(dir.path);
      }
      
      final box = await Hive.openBox<AlarmModel>('alarms');
      final now = DateTime.now();

      for (final alarm in box.values.toList()) {
        // 스누즈/안전알람 같은 임시 항목은 부팅 복구 대상이 아니다.
        if (alarm.id.endsWith('_snooze') || alarm.id.endsWith('_safety')) {
          // 과거의 임시 항목은 정리만 한다.
          if (alarm.time.isBefore(now)) {
            try {
              await box.delete(alarm.id);
            } catch (_) {}
          }
          continue;
        }
        if (!alarm.isEnabled) continue;

        // [P0-2] 지금 울리는 중이거나 방금(3분 이내) 울려야 했던 알람은
        // 앱 시작 자가 치유가 절대 건드리지 않는다.
        // - 반복 알람 분기에는 이 가드가 없어서, 콜드 스타트 자가 치유가
        //   울리는 중인 반복 알람을 내일로 덮어쓰고 알림까지 취소했다.
        //   (알림 취소 → 반복 알람음이 나는 울림 화면 진입 전에 소리가 사라짐)
        // - 울림 플래그가 아직 기록되기 전(콜백이 Hive 를 읽는 중)에도
        //   시간 비교로 보호한다.
        final Duration dueFor = now.difference(alarm.time);
        final bool dueJustNow =
            !alarm.time.isAfter(now) && dueFor <= const Duration(minutes: 3);
        if (dueJustNow || await _isAlarmInProgress(alarm.id)) {
          debugPrint('[AlarmScheduler] Keep ${alarm.id}: ringing now (or due ${dueFor.inSeconds}s ago).');
          continue;
        }

        // 1. 이미 지난 알람인지 확인
        if (alarm.time.isBefore(now)) {
           // 반복 알람이면 다음 시간으로 갱신 후 예약
           if (alarm.repeatDays.any((d) => d)) {
             debugPrint('[AlarmScheduler] Found stale repeating alarm: ${alarm.id}. Updating to next occurrence.');
             final nextTime = calculateNextTime(alarm.time, alarm.repeatDays);
             final nextAlarm = alarm.copyWith(time: nextTime);
             await box.put(nextAlarm.id, nextAlarm);
             await scheduleAlarm(nextAlarm);
           } else {
             // [수정] 지난 1회성 알람은 복구 예약하지 않는다.
             // 예전에는 30분 이내에 놓친 알람을 now + 3초로 다시 예약해서,
             // 앱을 열자마자(또는 재부팅 직후) 이미 지난 알람이 강제로 울렸다.
             // 이제는 지나간 1회성 알람을 조용히 끄고 OS 스케줄·알림을 정리한다.
             if (await _isAlarmInProgress(alarm.id)) {
               // 지금 울리고 있는 중이라면 그대로 둔다.
               // (울림 화면이 알람을 끄고 정리하는 주체다. 여기서 끄면 소리와 화면이 사라진다)
               debugPrint('[AlarmScheduler] Keep one-time alarm ${alarm.id}: it is ringing right now.');
               continue;
             }
             debugPrint('[AlarmScheduler] Found stale one-time alarm: ${alarm.id}. Disabling (no auto-recover).');
             final disabledAlarm = alarm.copyWith(isEnabled: false);
             await box.put(disabledAlarm.id, disabledAlarm);
             // OS에 남아있는 스케줄/노티도 함께 제거해야 유령 울림이 없다.
             try {
               await cancelAlarm(alarm, cancelMain: true, cancelSnooze: true);
             } catch (_) {}
           }
        } else {
          // 2. 미래의 알람이면, 시스템 AlarmManager에 다시 등록 (덮어쓰기)
          // OS가 알람을 날렸을 경우를 대비해 무조건 재등록
          debugPrint('[AlarmScheduler] Refreshing future alarm: ${alarm.id} at ${alarm.time}');
          await scheduleAlarm(alarm);
        }
      }

      // [추가] 데일리 운세 알림의 텍스트 언어를 최신 상태로 갱신하기 위해 재스케줄링
      // 상황 기반 운세 알림 갱신
      await FortunePushService.scheduleDailyPush();

    } catch (e) {
      debugPrint('[AlarmScheduler] Error during rescheduleExistingAlarms: $e');
    }
  }

  /// `main.dart` 의 알림 탭 처리에서도 같은 기준(울림 6시간·펜딩 5분)으로
  /// "지금 진행 중인 알람"인지 확인할 수 있게 공개한다.
  static Future<bool> isAlarmInProgress(String alarmId) => _isAlarmInProgress(alarmId);

  /// 지금 울리고 있는(또는 방금 울려서 화면 복원을 기다리는) 알람인지 확인한다.
  ///
  /// 이 상태에서 알람을 끄거나 알림을 지우면, 정작 울려야 할 알람이 조용히 사라진다.
  /// (울림 화면이 직접 정리하는 것이 정상 경로다)
  static Future<bool> _isAlarmInProgress(String alarmId) async {
    try {
      final stateBox = Hive.isBoxOpen('app_state')
          ? Hive.box('app_state')
          : await Hive.openBox('app_state');
      final String baseId = alarmId.replaceAll('_snooze', '').replaceAll('_safety', '');

      final ringingId = stateBox.get('active_ringing_alarm_id') as String?;
      final ringingAtStr = stateBox.get('active_ringing_set_at') as String?;
      if (ringingId != null && ringingId.isNotEmpty) {
        final ringingBase = ringingId.replaceAll('_snooze', '').replaceAll('_safety', '');
        if (ringingBase == baseId) {
          final ringingAt = ringingAtStr != null ? DateTime.tryParse(ringingAtStr) : null;
          // main.dart 의 울림 화면 복원 창(6시간)과 같은 기준을 쓴다.
          if (ringingAt == null ||
              DateTime.now().difference(ringingAt) <= const Duration(hours: 6)) {
            return true;
          }
        }
      }

      final pendingPayload = stateBox.get('pending_alarm_payload');
      final pendingAtStr = stateBox.get('pending_alarm_set_at') as String?;
      if (pendingPayload != null && pendingPayload.toString().isNotEmpty) {
        final pendingBase = pendingPayload
            .toString()
            .replaceFirst('loading_', '')
            .replaceAll('_snooze', '')
            .replaceAll('_safety', '');
        if (pendingBase == baseId) {
          final pendingAt = pendingAtStr != null ? DateTime.tryParse(pendingAtStr) : null;
          // 펜딩 플래그는 앱이 처리하면 지워지므로 짧은 구간만 본다.
          if (pendingAt == null ||
              DateTime.now().difference(pendingAt) <= const Duration(minutes: 5)) {
            return true;
          }
        }
      }
    } catch (e) {
      debugPrint('[AlarmScheduler] Could not check alarm progress state: $e');
    }
    return false;
  }

  /// `TimeChangeBroadcastReceiver` 가 읽는 현재 UTC offset(millis) 을 기록한다.
  ///
  /// AndroidAlarmManager 는 절대 epoch millis 로 예약하므로, 타임존/DST 변경 후
  /// "사용자가 입력한当地 시각" 을 유지하려면 예약 당시의 offset 을 알아야 한다.
  /// 실패해도 예약 자체는 정상 동작하므로 예외를 삼킨다.
  static Future<void> _persistCurrentUtcOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'com.seriessnap.fortunealarm.utc_offset_millis',
        DateTime.now().timeZoneOffset.inMilliseconds,
      );
    } catch (e) {
      debugPrint('[AlarmScheduler] Failed to persist UTC offset: $e');
    }
  }

  /// `AlarmManager.canScheduleExactAlarms()` 결과 (Android 12 미만은 항상 true).
  ///
  /// `android_alarm_manager_plus` 는 권한이 없어도 예약을 조용히 건너뛰고 true 를
  /// 반환하므로, Dart 쪽에서 직접 확인해야 유령 알람을 막을 수 있다.
  /// 채널 호출 자체가 실패하면(플러그인/엔진 문제) 확인 불가이므로 낙관적으로 true.
  static Future<bool> canScheduleExactAlarms() async {
    if (!Platform.isAndroid) return true;
    try {
      const channel = MethodChannel('com.seriessnap.fortunealarm/foreground');
      final bool? result = await channel.invokeMethod<bool>('canScheduleExactAlarms');
      return result ?? true;
    } catch (e) {
      debugPrint('[AlarmScheduler] canScheduleExactAlarms check failed: $e');
      return true;
    }
  }

  // String ID를 안정적인 int ID로 변환 (앱 재시작 후에도 동일한 ID 보장)
  static int getStableId(String id) {
    int h = 0;
    for (int i = 0; i < id.length; i++) {
      h = 31 * h + id.codeUnitAt(i);
      h &= 0xFFFFFFFF;
    }
    // 32-bit signed integer 변환
    if (h > 0x7FFFFFFF) {
       h -= 0x100000000;
    }
    return h;
  }

  /// 안전 장치 알람 예약 (앱 강제 종료 대응)
  static Future<void> scheduleSafetyAlarm(AlarmModel alarm) async {
    final safetyId = '${alarm.id}_safety';
    debugPrint('[AlarmScheduler] Scheduling Safety Alarm: $safetyId');
    
    // 로컬라이징 가져오기
    final l10n = await NotificationService().getL10n();

    // 1분 뒤에 울리는 안전 알람 생성
    final safetyTime = DateTime.now().add(const Duration(minutes: 1));
    final safetyAlarm = alarm.copyWith(
      id: safetyId,
      time: safetyTime,
      label: l10n.notificationSafetyBody,
      isEnabled: true,
      // 반드시 반복 요일을 비워야 한다.
      // copyWith 가 repeatDays 를 넘기지 않아 상속되면, 반복 알람에서 파생된 안전 알람이
      // 그 요일 세트를 물려받아 alarmCallback 의 재예약 블록에서 매 요일 다시 등록된다.
      // 게다가 UI 는 _safety 를 필터링하므로 사용자가 볼 수도 지울 수도 없다.
      repeatDays: const [false, false, false, false, false, false, false],
    );

    // Hive에 임시 저장
    final box = await Hive.openBox<AlarmModel>('alarms');
    await box.put(safetyId, safetyAlarm);
    
    // 스케줄링 (기존 scheduleAlarm 사용)
    // 주의: 여기서 scheduleAlarm을 호출하면 cancelAlarm이 호출되어 
    // 기존 알람(만약 같은 ID라면)이 취소될 수 있으므로 ID가 달라야 함.
    // _safety 접미사로 구분되므로 안전함.
    
    // AndroidAlarmManager 직접 호출 (scheduleAlarm은 권한 체크 등 오버헤드가 있으므로)
    final int stableId = getStableId(safetyId);
    if (Platform.isAndroid) {
      await AndroidAlarmManager.oneShotAt(
        safetyTime,
        stableId,
        alarmCallback,
        exact: true,
        wakeup: true,
        alarmClock: true,
        rescheduleOnReboot: true,
        allowWhileIdle: true,
      );
    } else if (Platform.isIOS) {
      await NotificationService().scheduleAlarmNotification(
        id: stableId,
        title: l10n.appTitle,
        body: l10n.notificationSafetyBody,
        scheduledDate: safetyTime,
        payload: 'safety_$safetyId',
      );
    }
  }

  /// 안전 장치 알람 취소
  static Future<void> cancelSafetyAlarm(String originalId) async {
    final safetyId = '${originalId}_safety';
    debugPrint('[AlarmScheduler] Cancelling Safety Alarm: $safetyId');
    
    final int stableId = getStableId(safetyId);
    if (Platform.isAndroid) {
      await AndroidAlarmManager.cancel(stableId);
    } else if (Platform.isIOS) {
      await NotificationService().cancelNotification(stableId);
    }
    
    // Hive에서 제거
    final box = await Hive.openBox<AlarmModel>('alarms');
    await box.delete(safetyId);
  }

  @pragma('vm:entry-point')
  // [수정] isRescheduling 옵션 추가: 알람이 울려서 다음 일정을 예약하는 경우, 기존 소리를 끄지 않기 위함
  static Future<bool> scheduleAlarm(AlarmModel alarm, {bool isRescheduling = false}) async {
    try {
      debugPrint('[AlarmScheduler] --- Scheduling Start ---');
      debugPrint('[AlarmScheduler] ID: ${alarm.id}');
      debugPrint('[AlarmScheduler] Time: ${alarm.time}');
      
      // 순서 보장: 시간 검증 → 취소 → 저장 → OS 등록.
      // 검증 전에 취소/저장을 하면 실패 시 기존 스케줄이 날아가고 고아 Hive 행이 남는다.

      bool hasPermissionIssues = false;
      String permissionErrorMsg = '';

      if (Platform.isAndroid) {
        // 권한 상태를 먼저 확인하고 결과를 저장한다.
        // [P0-3] 스케줄링 경로에서는 시스템 권한 창을 자동으로 띄우지 않는다.
        // (앱 시작·재예약·토글 때마다 창이 뜨던 원인)
        // 실제 요청은 사용자가 알람을 저장하는 순간(add_alarm_screen)에만 한다.
        final exactStatus = await Permission.scheduleExactAlarm.status;
        debugPrint('[AlarmScheduler] SCHEDULE_EXACT_ALARM status: $exactStatus');

        if (exactStatus.isDenied ||
            exactStatus.isPermanentlyDenied ||
            exactStatus.isRestricted) {
          debugPrint('[AlarmScheduler] CRITICAL: SCHEDULE_EXACT_ALARM not granted ($exactStatus). Alarm might not ring exactly.');
          hasPermissionIssues = true;
          permissionErrorMsg = 'SCHEDULE_EXACT_ALARM';
        }

        // [추가] 알림 권한 확인 (Android 13+): 거부되면 FSI 알림·알림음이 동작하지 않아
        // "홈만 뜨고 무음 종료" 증상으로 이어진다.
        // [P0-3] 알림 권한도 상태만 확인한다 (자동 request 제거).
        final notifStatus = await Permission.notification.status;
        debugPrint('[AlarmScheduler] POST_NOTIFICATIONS status: $notifStatus');

        if (notifStatus.isDenied ||
            notifStatus.isPermanentlyDenied ||
            notifStatus.isRestricted) {
          debugPrint('[AlarmScheduler] WARNING: Notifications not granted ($notifStatus). Alarm UI/sound may be silent.');
          hasPermissionIssues = true;
          permissionErrorMsg = permissionErrorMsg.isEmpty
              ? 'POST_NOTIFICATIONS'
              : '$permissionErrorMsg, POST_NOTIFICATIONS';
        }

        // 배터리 최적화 제외 권한 확인 (절전 모드에서 알람 보장)
        // [P0-3] 여기서도 request 하지 않고 상태만 기록한다. 안내는 저장 후
        // 스낵바/설정 화면에서 사용자가 직접 선택하도록 남긴다.
        final batteryStatus = await Permission.ignoreBatteryOptimizations.status;
        debugPrint('[AlarmScheduler] ignoreBatteryOptimizations status: $batteryStatus');

        if (batteryStatus.isDenied) {
          debugPrint('[AlarmScheduler] WARNING: Battery optimization active. Alarms may be delayed.');
          hasPermissionIssues = true;
          permissionErrorMsg = permissionErrorMsg.isEmpty
              ? 'IGNORE_BATTERY_OPTIMIZATIONS'
              : '$permissionErrorMsg, IGNORE_BATTERY_OPTIMIZATIONS';
        }
        
        // [수정] 권한 문제가 있을 때 사용자에게 알람 정보에 저장
        if (hasPermissionIssues) {
          try {
            final stateBox = await Hive.openBox('app_state');
            await stateBox.put('permission_issue_detected', true);
            await stateBox.put('permission_issue_time', DateTime.now().toIso8601String());
            await stateBox.put('permission_error_types', permissionErrorMsg);
            await stateBox.flush();
            debugPrint('[AlarmScheduler] Permission issue flag saved for UI notification');
          } catch (e) {
            debugPrint('[AlarmScheduler] Failed to save permission issue flag: $e');
          }
        }
      }

      final int alarmId = getStableId(alarm.id);
      debugPrint('[AlarmScheduler] StableID: $alarmId');

      // 순서 보장: 시간 검증 → OS 등록 → Hive 저장 → (실패 시 기존 스케줄 복원).
      // 검증/등록 전에 취소·저장을 하면 실패 시 기존 스케줄이 날아가고
      // 켜져 있지만 OS에 없는 유령 알람이 남는다.
      final now = DateTime.now();

      DateTime scheduleTime = alarm.time;
      if (scheduleTime.isBefore(now)) {
        // [수정] 무한 루프 방지 로직 개선
        // 1. 재스케줄링(반복 알람 자동 생성) 중일 때만 과거 시간 스케줄링을 엄격히 제한
        // 2. 수동 저장(isRescheduling = false) 시에도 과거라면 즉시 실행을 막아 재실행 버그 방지
        if (isRescheduling) {
          debugPrint('[AlarmScheduler] Alarm time is in the past ($scheduleTime) during rescheduling. Skipping to prevent loop.');
          return false;
        }

        final diff = now.difference(scheduleTime);
        if (diff.inMinutes < 1) {
          debugPrint('[AlarmScheduler] Alarm time is in the past but within 1 minute. Skipping to prevent instant re-ring bug.');
          // [Bug Fix] 1분 이내 과거라도 즉시 실행하지 않고 건너뜀 (알람을 껐을 때 1초 뒤 즉시 다시 울리는 치명적 버그 방지)
          return false;
        } else {
          debugPrint('[AlarmScheduler] WARNING: Attempted to schedule alarm in the past (>1m)! Time: ${alarm.time}, Now: $now');
          return false;
        }
      } else {
        scheduleTime = DateTime(
          scheduleTime.year,
          scheduleTime.month,
          scheduleTime.day,
          scheduleTime.hour,
          scheduleTime.minute,
          scheduleTime.second
        );

        // 만약 보정 후 현재보다 과거가 되면(아주 근소한 차이), 1초 뒤로 설정
        if (scheduleTime.isBefore(now)) {
          scheduleTime = now.add(const Duration(seconds: 1));
        }
      }

      // 검증 통과 후 기존 Hive 값을 백업 (실패 시 복원용)
      var box = await Hive.openBox<AlarmModel>('alarms');
      final AlarmModel? previousAlarm = box.get(alarm.id);

      // 정확한 알람 예약 가능 여부를 먼저 확인한다.
      // Android 12+ 에서는 사용자가 설정 > 알람 및 알림 > "알람 및 알림" 권한을 해지할 수 있는데,
      // 그 상태에서 android_alarm_manager_plus 는 예약을 조용히 건너뛰고 정상(true)을 반환한다.
      // (알람이 "저장됨"으로 표시되지만 절대 울리지 않는 유령 알람이 된다)
      if (Platform.isAndroid && !(await canScheduleExactAlarms())) {
        debugPrint('[AlarmScheduler] canScheduleExactAlarms()==false. '
            '알람을 예약하지 않고 실패로 반환한다. (설정 > 알람 및 알림 > 정확한 알람 필요)');
        return false;
      }

      // 1. 기존 OS 스케줄 취소 (중복 예약 방지)
      // 재스케줄링 중에는 건너뜀 (소리 끊김 방지, AlarmManager는 ID가 같으면 자동 덮어쓰기)
      if (!isRescheduling) {
        // [P0-3] 지금 울리고 있는(또는 pending) 알람을 다시 저장하는 경우라도
        // 울림 알람은 지우지 않는다. 알림을 지우면 소리·울림 화면이 즉시 사라진다.
        final bool preserveRinging = await _isAlarmInProgress(alarm.id);
        await cancelAlarm(
          alarm,
          cancelMain: true,
          cancelSnooze: true,
          preserveRingingNotification: preserveRinging,
        );
      }

      debugPrint('[AlarmScheduler] Calling scheduling service...');
      bool result = false;
      
      if (Platform.isAndroid) {
        // [수정] 스누즈/알람 신뢰성 강화 (Android Doze 모드 대응)
        // 3분과 같은 짧은 간격의 반복 알람을 Doze 모드(절전 모드)에서도 정확히 울리게 하려면
        // setExactAndAllowWhileIdle()은 9분의 쓰로틀링(제한)이 있어 부적합합니다.
        // 따라서 setAlarmClock() (alarmClock: true)을 사용하여 시스템에 알람 시계 이벤트임을 명시해야 합니다.
        // 이는 제한 없이 정확한 시간에 깨울 수 있는 유일한 방법입니다.
        result = await AndroidAlarmManager.oneShotAt(
          scheduleTime,
          alarmId,
          alarmCallback,
          exact: true,
          wakeup: true,
          alarmClock: true, // [중요] 3분 스누즈를 위해 true로 설정 (setAlarmClock 사용)
          rescheduleOnReboot: true,
          allowWhileIdle: true,
        );

        if (result) {
          // TimeChangeBroadcastReceiver 가 예약 시각을 UTC offset 차이만큼 이동시키도록
          // 현재 offset 을 기록한다. (기록이 없으면 리시버가 delta=0 으로 보고 아무것도 안 한다)
          await _persistCurrentUtcOffset();
        }
      } else if (Platform.isIOS) {
        try {
          // 로컬라이징 가져오기
          final l10n = await NotificationService().getL10n();

          await NotificationService().scheduleAlarmNotification(
            id: alarmId,
            title: l10n.appTitle,
            body: alarm.label.isEmpty ? l10n.notificationRingingBody : alarm.label,
            scheduledDate: scheduleTime,
            payload: 'alarm_${alarm.id}',
            soundName: alarm.ringtonePath,
            isVibrationEnabled: alarm.isVibrationEnabled,
          );
          result = true;
        } catch (e) {
          debugPrint('[AlarmScheduler] iOS scheduling failed: $e');
          result = false;
        }
      }

      if (result) {
        // OS 등록 성공 후에만 Hive에 저장 (유령 알람 방지)
        await box.put(alarm.id, alarm);
        await box.flush();
        debugPrint('[AlarmScheduler] SUCCESSFULLY scheduled at: $scheduleTime');
      } else {
        debugPrint('[AlarmScheduler] FAILED to schedule alarm. Restoring previous state.');
        // 실패 시: 새로 저장하지 않고, 취소해버린 기존 OS 스케줄 복원 시도
        try {
          if (previousAlarm != null && previousAlarm.isEnabled) {
            final int prevId = getStableId(previousAlarm.id);
            if (Platform.isAndroid) {
              await AndroidAlarmManager.oneShotAt(
                previousAlarm.time,
                prevId,
                alarmCallback,
                exact: true,
                wakeup: true,
                alarmClock: true,
                rescheduleOnReboot: true,
                allowWhileIdle: true,
              );
            }
            await box.put(previousAlarm.id, previousAlarm);
            await box.flush();
          } else if (previousAlarm == null) {
            // 신규 알람이었고 실패했다면 잔재 제거
            try {
              await box.delete(alarm.id);
            } catch (_) {}
          }
        } catch (_) {}
      }
      debugPrint('[AlarmScheduler] --- Scheduling End ---');
      return result;
    } catch (e, stackTrace) {
      debugPrint('[AlarmScheduler] FATAL Error in scheduleAlarm: $e');
      debugPrint(stackTrace.toString());
      return false;
    }
  }

  // 스누즈 알람 예약
  static Future<void> snoozeAlarm(AlarmModel alarm, {DateTime? snoozeTime}) async {
    // 스누즈 횟수가 남아있지 않거나, 간격이 설정되지 않았으면 실행하지 않음
    if (alarm.snoozeInterval <= 0 || alarm.maxSnoozeCount <= 0) return;

    bool isFirstSnooze = !alarm.id.endsWith('_snooze');
    // 첫 스누즈면 maxCount 사용, 아니면 현재 remaining 사용 (만약 remaining이 0보다 작으면 max로 보정)
    int currentRemaining = isFirstSnooze 
        ? alarm.maxSnoozeCount 
        : (alarm.remainingSnoozeCount > 0 ? alarm.remainingSnoozeCount : 0);
    
    // 무제한(999)이면 카운트를 줄이지 않음
    int newRemainingCount = (alarm.maxSnoozeCount == 999) 
        ? 999 
        : currentRemaining - 1;

    // 더 이상 스누즈할 수 없으면 종료 (무제한이 아닐 때만 체크)
    if (alarm.maxSnoozeCount != 999 && newRemainingCount < 0) {
      debugPrint('[AlarmScheduler] No more snoozes left for alarm ${alarm.id}.');
      return;
    }

    final resolvedSnoozeTime = snoozeTime ?? DateTime.now().add(Duration(minutes: alarm.snoozeInterval));
    
    // 로컬라이징 가져오기
    final l10n = await NotificationService().getL10n();

    // ID 처리: 원본 ID 추출 후 _snooze 붙임
    String originalId = alarm.id.replaceAll('_snooze', '');
    final String snoozeId = '${originalId}_snooze';

    final snoozeAlarm = alarm.copyWith(
      id: snoozeId, 
      time: resolvedSnoozeTime,
      repeatDays: [false, false, false, false, false, false, false], // 스누즈는 항상 일회성
      label: isFirstSnooze ? '${l10n.snoozePrefix} ${alarm.label}' : alarm.label, // 이미 붙어있으면 유지
      remainingSnoozeCount: newRemainingCount,
      isEnabled: true, // [중요] 스누즈 알람은 무조건 활성화 상태로 예약 (이전 알람이 비활성화되었을 수 있음)
      referenceImagePaths: alarm.referenceImagePaths, // [추가] 미션 이미지 경로 복사
    );

    debugPrint('[AlarmScheduler] Snoozing alarm $originalId as $snoozeId for ${alarm.snoozeInterval} minutes. Remaining: $newRemainingCount');
    
    // 스케줄링 (scheduleAlarm은 내부적으로 Hive에 저장)
    await scheduleAlarm(snoozeAlarm);
  }

  static Future<void> cancelAlarm(
    AlarmModel alarm, {
    bool cancelMain = true,
    bool cancelSnooze = true,
    bool preserveRingingNotification = false,
  }) async {
    final int alarmId = getStableId(alarm.id);
    
    if (cancelMain) {
      if (Platform.isAndroid) {
        await AndroidAlarmManager.cancel(alarmId);
      } else if (Platform.isIOS) {
        await NotificationService().cancelNotification(alarmId);
      }
    }

    // 알림도 함께 취소 (현재 울리고 있는 알림이 있을 수 있으므로)
    // cancelMain: false 는 "OS 스케줄은 유지하고 알림만 정리" 하는 호출자가 있으므로
    // (예: 반복 알람은 메인 스케줄을 절대 취소하지 않는다) 이 분기 안으로 옮긴다.
    final notificationService = NotificationService();
    if (cancelMain && !preserveRingingNotification) {
      await notificationService.cancelNotification(alarmId);
    }

    // 스누즈 알람 취소 여부 확인
    if (cancelSnooze && !alarm.id.endsWith('_snooze')) {
      final String snoozeId = '${alarm.id}_snooze';
      final int snoozeStableId = getStableId(snoozeId);

      if (Platform.isAndroid) {
        await AndroidAlarmManager.cancel(snoozeStableId);
      }
      await notificationService.cancelNotification(snoozeStableId);
      
      // Hive에서도 스누즈 알람 삭제
      try {
        final box = await Hive.openBox<AlarmModel>('alarms');
        if (box.containsKey(snoozeId)) {
          await box.delete(snoozeId);
          debugPrint('[AlarmScheduler] Snooze alarm $snoozeId deleted from Hive.');
        }
      } catch (e) {
        debugPrint('[AlarmScheduler] Error deleting snooze from Hive: $e');
      }
    }

    // 안전알람(_safety)도 함께 정리. cancelSafetyAlarm은 cancelAlarm을 호출하지
    // 않으므로 순환 호출이 없다.
    if (!alarm.id.endsWith('_safety')) {
      final String baseForSafety = alarm.id.replaceAll('_snooze', '');
      try {
        await cancelSafetyAlarm(baseForSafety);
      } catch (_) {}
    }
    
    debugPrint('Alarm schedule and notification canceled: ${alarm.id} (StableID: $alarmId, cancelMain: $cancelMain, cancelSnooze: $cancelSnooze)');

    // [Bug Fix] 알람 취소 시 펜딩 플래그도 함께 삭제하여 앱 재시작 시 재울림 방지
    // 단, 스누즈 알람(_snooze) 은 재스케줄 과정에서 일상적으로 cancelAlarm 이
    // 호출되므로(scheduleAlarm 내부) 여기서 플래그를 지우면 안 된다.
    // 스누즈 중 앱이 죽었을 때 다음 실행에서 복원할 근거가 사라진다.
    if (!alarm.id.endsWith('_snooze')) {
      try {
        final stateBox = await Hive.openBox('app_state');
        final pendingPayload = stateBox.get('pending_alarm_payload');

        if (pendingPayload != null) {
          final String p = pendingPayload.toString();
          // payload가 현재 취소하는 알람 ID와 관련이 있는지 확인
          // 예: payload="123", alarm.id="123" 또는 "123_snooze"
          // loading_ 접두사 처리. startsWith 양방향 매칭은 "12"가 "123"을 지우는
          // 오폭이 있으므로 정확히 base ID 기준으로만 비교한다.
          final String cleanPayload = p.replaceFirst('loading_', '');
          final String baseId = alarm.id.replaceAll('_snooze', '').replaceAll('_safety', '');
          final String cleanBase = cleanPayload.replaceAll('_snooze', '').replaceAll('_safety', '');

          bool matches = false;
          if (cleanPayload == alarm.id) {
            matches = true;
          } else if (cleanPayload.startsWith('loading_')) {
            // loading_<stableId> 형태는 숫자 비교로만 처리
            final int? sid = int.tryParse(cleanPayload.replaceFirst('loading_', ''));
            if (sid != null && sid == alarmId) matches = true;
          } else if (cleanBase.isNotEmpty && cleanBase == baseId) {
            matches = true;
          }

          if (matches) {
            debugPrint('[AlarmScheduler] Clearing pending flag for canceled alarm: $alarm.id (Payload: $p)');
            await stateBox.delete('pending_alarm_payload');
            await stateBox.delete('pending_alarm_set_at');
            await stateBox.flush();
          }
        }
      } catch (e) {
        debugPrint('[AlarmScheduler] Error clearing pending flag in cancelAlarm: $e');
      }
    }
  }

  static Future<void> cancelAllAlarms() async {
    // 모든 알람을 취소하려면 모든 ID의 해시코드를 알아야 함.
    // Box를 열어서 각 알람의 해시코드로 취소 요청
    var box = await Hive.openBox<AlarmModel>('alarms'); // 박스 이름 통일
    if (box.isNotEmpty) {
      debugPrint('[AlarmScheduler] Found ${box.length} alarms. Canceling all...');
      final notificationService = NotificationService();
      for (final alarm in box.values) {
        final int alarmId = getStableId(alarm.id);
        if (Platform.isAndroid) {
          await AndroidAlarmManager.cancel(alarmId);
        } else if (Platform.isIOS) {
          await notificationService.cancelNotification(alarmId);
        }
        await notificationService.cancelNotification(alarmId);
      }
      await box.clear();
      debugPrint('[AlarmScheduler] All alarms have been canceled and cleared from Hive.');
    }
  }

// 다음 반복 시간 계산 헬퍼
  static DateTime calculateNextTime(DateTime alarmTime, List<bool> repeatDays, {DateTime? referenceTime}) {
    final now = referenceTime ?? DateTime.now();
    // repeatDays 길이가 7이 아니면 인덱싱이 RangeError 를 던져
    // alarmCallback 이 조용히 죽어 반복 알람이 끊긴다.
    if (repeatDays.length != 7) {
      debugPrint('[AlarmScheduler] calculateNextTime: repeatDays length ${repeatDays.length}, expected 7. Returning tomorrow.');
      return DateTime(now.year, now.month, now.day, alarmTime.hour, alarmTime.minute)
          .add(const Duration(days: 1));
    }
    // 기준 시간 (오늘 날짜 + 알람 시간)
    // 기준 시간 (오늘 날짜 + 알람 시간)
    DateTime candidate = DateTime(now.year, now.month, now.day, alarmTime.hour, alarmTime.minute);
    
    int dayOffset = 0;
    while (true) {
      // Duration(days:) 덧셈은 DST 전환일 벽시계 시간을 ±1시간 밀게 한다.
      // 항상 연월일 생성자로 다시 정규화한다.
      final checkDate = DateTime(now.year, now.month, now.day + dayOffset, alarmTime.hour, alarmTime.minute);
      final weekdayIndex = checkDate.weekday - 1;

      if (weekdayIndex < 0 || weekdayIndex >= repeatDays.length) break;
      if (repeatDays[weekdayIndex]) {
        // 현재 시간(referenceTime)보다 충분히 이후여야 함 (1분 이내의 미래면 건너뛰)
        if (checkDate.isAfter(now.add(const Duration(minutes: 1)))) {
           return checkDate;
        }
      }
      dayOffset++;
      if (dayOffset > 14) break; // 안전장치
    }
    return candidate.add(const Duration(days: 1)); // Fallback (내일)
  }

  // [추가] 알람 권한 상태 진단 메서드 - UI에서 호출 가능
  static Future<Map<String, dynamic>> diagnoseAlarmPermissions() async {
    Map<String, dynamic> result = {
      'scheduleExactAlarm': 'unknown',
      'notification': 'unknown',
      'ignoreBatteryOptimizations': 'unknown',
      'hasIssues': false,
      'issues': <String>[],
    };

    if (!Platform.isAndroid) {
      result['message'] = 'iOS - permission check not applicable';
      return result;
    }

    try {
      // SCHEDULE_EXACT_ALARM 권한 확인
      final exactStatus = await Permission.scheduleExactAlarm.status;
      result['scheduleExactAlarm'] = exactStatus.name;
      if (!exactStatus.isGranted) {
        result['hasIssues'] = true;
        result['issues'].add('SCHEDULE_EXACT_ALARM denied');
      }

      // 알림 권한 (Android 13+). 허용되지 않으면 풀스크린 인텐트·알림음이
      // 만들어지지 않아 '홈만 뜨고 무음'이 된다.
      final notifStatus = await Permission.notification.status;
      result['notification'] = notifStatus.name;
      if (!notifStatus.isGranted) {
        result['hasIssues'] = true;
        result['issues'].add('POST_NOTIFICATIONS denied');
      }

      // 배터리 최적화 권한 확인
      final batteryStatus = await Permission.ignoreBatteryOptimizations.status;
      result['ignoreBatteryOptimizations'] = batteryStatus.name;
      if (!batteryStatus.isGranted) {
        result['hasIssues'] = true;
        result['issues'].add('IGNORE_BATTERY_OPTIMIZATIONS denied');
      }

      // 저장된 문제 기록 확인
      try {
        final stateBox = await Hive.openBox('app_state');
        final savedIssue = stateBox.get('permission_issue_detected', defaultValue: false);
        final savedTime = stateBox.get('permission_issue_time');
        if (savedIssue == true && savedTime != null) {
          result['savedIssueDetectedAt'] = savedTime;
          result['savedIssueTypes'] = stateBox.get('permission_error_types', defaultValue: '');
        }
      } catch (_) {}

      debugPrint('[AlarmScheduler] Permission diagnosis: $result');
    } catch (e) {
      result['error'] = e.toString();
      debugPrint('[AlarmScheduler] Permission diagnosis failed: $e');
    }

    return result;
  }

  // [추가] 권한 문제 해결 시도 - 설정 화면으로 안내하기 전 마지막 시도
  static Future<bool> attemptPermissionRecovery() async {
    if (!Platform.isAndroid) return true;

    bool allRecovered = true;

    try {
      // 알림 권한 (Android 13+)
      var notifStatus = await Permission.notification.status;
      if (!notifStatus.isGranted) {
        notifStatus = await Permission.notification.request();
        if (!notifStatus.isGranted) {
          debugPrint('[AlarmScheduler] Could not recover POST_NOTIFICATIONS permission');
          allRecovered = false;
        }
      }

      // 정각 알람 권한 재요청
      var exactStatus = await Permission.scheduleExactAlarm.status;
      if (exactStatus.isDenied) {
        exactStatus = await Permission.scheduleExactAlarm.request();
        if (exactStatus.isDenied) {
          debugPrint('[AlarmScheduler] Could not recover SCHEDULE_EXACT_ALARM permission');
          allRecovered = false;
        }
      }

      // 배터리 최적화 권한 재요청
      var batteryStatus = await Permission.ignoreBatteryOptimizations.status;
      if (batteryStatus.isDenied) {
        batteryStatus = await Permission.ignoreBatteryOptimizations.request();
        if (batteryStatus.isDenied) {
          debugPrint('[AlarmScheduler] Could not recover IGNORE_BATTERY_OPTIMIZATIONS permission');
          allRecovered = false;
        }
      }

      // 문제 기록 초기화
      if (allRecovered) {
        try {
          final stateBox = await Hive.openBox('app_state');
          await stateBox.delete('permission_issue_detected');
          await stateBox.delete('permission_issue_time');
          await stateBox.delete('permission_error_types');
          await stateBox.flush();
        } catch (_) {}
      }

      debugPrint('[AlarmScheduler] Permission recovery result: $allRecovered');
    } catch (e) {
      debugPrint('[AlarmScheduler] Permission recovery error: $e');
      allRecovered = false;
    }

return allRecovered;
  }
}
