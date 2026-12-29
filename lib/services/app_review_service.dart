import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 기상 성공 횟수를 세서 3번째 성공 뒤에 Play 인앱 리뷰 카드를 한 번만 띄운다.
///
/// 원칙
/// - 사전 질문(별점 몇 개인지 묻는 커스텀 창) 없이 OS 리뷰 카드만 띄운다.
/// - 리워드/잠금 해제와 연결하지 않는다. 리뷰를 쓴 대가로 아무것도 주지 않는다.
/// - 한 번 시도하면 다시 띄우지 않는다(사용자가 리뷰를 썼든 안 썼든).
/// - 리뷰 요청이 알람 해제/화면 전환을 막지 않도록 모두 비동기 + 예외 삼킴.
class AppReviewService {
  AppReviewService._();

  static const String _countKey = 'app_review_wake_success_count';
  static const String _requestedKey = 'app_review_requested_v1';

  /// 몇 번째 성공 기상에서 띄울지.
  static const int triggerCount = 3;

  /// 알람 화면이 닫히고 기상 완료(운세 요약)/메인 화면이 뜬 뒤에 띄우기 위한 여유.
  static const Duration delayAfterWake = Duration(seconds: 2);

  static bool _inFlight = false;

  /// 기상 미션 성공(또는 미션 없는 알람 끄기) 때 호출한다.
  /// 카운터를 올리고, 3번째면 [delayAfterWake] 뒤에 리뷰 카드를 띄운다.
  static Future<void> recordSuccessfulWake() async {
    if (_inFlight) return;
    if (!(Platform.isAndroid || Platform.isIOS)) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      // 이미 한 번 띄웠으면 더 세지도 않는다.
      if (prefs.getBool(_requestedKey) == true) return;

      final int count = (prefs.getInt(_countKey) ?? 0) + 1;
      await prefs.setInt(_countKey, count);
      if (count < triggerCount) return;

      // 여기서 한 번만 시도한다. (Play 쪽 사정으로 카드가 안 떠도 다시 묻지 않는다)
      _inFlight = true;
      await prefs.setBool(_requestedKey, true);

      await Future<void>.delayed(delayAfterWake);

      final review = InAppReview.instance;
      final bool available = await review
          .isAvailable()
          .timeout(const Duration(seconds: 3), onTimeout: () => false);
      if (!available) {
        debugPrint('[AppReview] in-app review is not available on this device.');
        return;
      }
      await review.requestReview();
      debugPrint('[AppReview] in-app review requested at wake #$count');
    } catch (e) {
      debugPrint('[AppReview] request failed (ignored): $e');
    } finally {
      _inFlight = false;
    }
  }
}
