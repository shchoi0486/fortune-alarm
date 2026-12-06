import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Firebase Analytics 안전 래퍼.
///
/// 원칙:
/// - `Firebase.initializeApp` 이 끝난 뒤 [init] 을 한 번 호출한다.
/// - 초기화 전이거나 초기화가 실패해도 모든 로깅 호출은 조용히 무시된다(앱 크래시 없음).
/// - 모든 호출은 try-catch + 짧은 타임아웃으로 감싸서 알람 저장/화면 전환 흐름을
///   절대 기다리게 하거나 막지 않는다.
class AnalyticsService {
  AnalyticsService._();

  static FirebaseAnalytics? _analytics;
  static bool _ready = false;

  /// 로깅이 실제로 켜져 있는지 (디버그/진단용)
  static bool get isReady => _ready;

  /// Firebase 초기화 이후 1회 호출. 어떤 경우에도 예외를 던지지 않는다.
  static Future<void> init() async {
    if (kIsWeb) return;
    try {
      if (Firebase.apps.isEmpty) {
        debugPrint('[Analytics] Firebase is not initialized. Analytics disabled.');
        return;
      }
      _analytics = FirebaseAnalytics.instance;
      _ready = true;
      debugPrint('[Analytics] Ready');
    } catch (e) {
      debugPrint('[Analytics] init failed (ignored): $e');
      _analytics = null;
      _ready = false;
    }
  }

  /// 임의 이벤트 기록. 실패해도 아무 것도 던지지 않는다.
  static void logEvent(String name, [Map<String, Object>? params]) {
    final analytics = _analytics;
    if (!_ready || analytics == null) return;
    unawaited(_send(analytics, name, params));
  }

  static Future<void> _send(
    FirebaseAnalytics analytics,
    String name,
    Map<String, Object>? params,
  ) async {
    try {
      await analytics
          .logEvent(name: name, parameters: params)
          .timeout(const Duration(seconds: 3), onTimeout: () {});
    } catch (e) {
      debugPrint('[Analytics] logEvent($name) failed (ignored): $e');
    }
  }

  // ---------------------------------------------------------------
  // 핵심 퍼널 이벤트
  // ---------------------------------------------------------------

  /// 첫 실행 온보딩(첫 알람 시간 선택 화면) 진입
  static void onboardingStart({String source = 'unknown'}) {
    logEvent('onboarding_start', {'source': source});
  }

  /// 온보딩 완료 = 첫 알람이 실제로 저장되어 메인으로 넘어간 시점
  static void onboardingComplete({String source = 'unknown', int? elapsedSeconds}) {
    logEvent('onboarding_complete', {
      'source': source,
      if (elapsedSeconds != null) 'elapsed_seconds': elapsedSeconds,
    });
  }

  /// 알람 저장 시도 결과
  /// - [isFirst] 이 기기의 첫 알람인지 (1/0 으로 전송)
  /// - [scheduled] OS 예약까지 성공했는지 (false 면 꺼진 상태로 저장됨)
  /// - [permissionState] 예: `exact=granted;notif=denied`
  static void alarmSaved({
    required bool isFirst,
    required String missionType,
    required bool scheduled,
    required String permissionState,
  }) {
    logEvent('alarm_saved', {
      'is_first': isFirst ? 1 : 0,
      'mission_type': missionType,
      'scheduled': scheduled ? 1 : 0,
      'permission_state': permissionState,
    });
  }

  /// 알람 저장/켜기 흐름에서 권한이 거절된 지점
  /// - [permission] 예: `schedule_exact_alarm`, `notifications`
  /// - [stage] 예: `save`, `toggle_on`
  static void alarmPermissionDenied({required String permission, String stage = 'save'}) {
    logEvent('alarm_permission_denied', {
      'permission': permission,
      'stage': stage,
    });
  }

  /// 알람이 울림
  static void alarmRinging({required String missionType, required bool isSnooze}) {
    logEvent('alarm_ringing', {
      'mission_type': missionType,
      'is_snooze': isSnooze ? 1 : 0,
    });
  }

  /// 알람 끄기(미션 완료 포함) 완료
  static void alarmDismissed({required String missionType, required bool isSnooze}) {
    logEvent('alarm_dismissed', {
      'mission_type': missionType,
      'is_snooze': isSnooze ? 1 : 0,
    });
  }

  /// 운세 탭 진입
  static void fortuneTabViewed() {
    logEvent('fortune_tab_viewed');
  }

  /// 운세 잠금 해제(광고 시청/쿠키) 선택창 노출
  static void fortuneAdGateShown({String surface = 'fortune_access_dialog'}) {
    logEvent('fortune_ad_gate_shown', {'surface': surface});
  }

  /// 보상형 광고 보상 지급 시점 (광고 로드 실패 시 무료 패스 포함)
  static void fortuneAdCompleted({String surface = 'fortune_access_dialog'}) {
    logEvent('fortune_ad_completed', {'surface': surface});
  }
}
