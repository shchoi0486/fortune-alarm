import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortune_alarm/features/alarm/wake_up_summary_screen.dart';
import 'package:fortune_alarm/l10n/app_localizations.dart';
import 'package:fortune_alarm/services/ad_service.dart';
import 'package:fortune_alarm/widgets/native_ad_slot.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 기상 완료 화면이 '일반 안드로이드 화면(360x740~800dp)'에서
/// 스크롤 없이, 215dp 광고 자리까지 한 화면에 들어오는지 확인한다.
///
/// 광고 자리는 실제 광고 요청 대신 같은 크기의 placeholder로 검증한다.
///   flutter test --dart-define=AD_SLOT_PREVIEW=true test/wake_summary_layout_test.dart
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    hiveDir = Directory.systemTemp.createTempSync('fortune_wake_layout_test_');
    Hive.init(hiveDir.path);
    AdService.isSubscriber = false;
  });

  tearDown(() async {
    await Hive.close();
    if (hiveDir.existsSync()) hiveDir.deleteSync(recursive: true);
  });

  Future<void> pumpWakeSummary(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('ko'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              // 안드로이드 상태바·시스템 내비게이션 바 영역을 흉내 낸다.
              padding: const EdgeInsets.only(top: 24, bottom: 24),
              viewPadding: const EdgeInsets.only(top: 24, bottom: 24),
            ),
            child: child!,
          ),
          routes: {
            '/main': (_) => const Scaffold(body: Text('main reached')),
          },
          home: const WakeUpSummaryScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
  }

  for (final size in const [Size(360, 800), Size(360, 780), Size(360, 740)]) {
    testWidgets('wake summary fits on one screen at ${size.width}x${size.height}',
        (tester) async {
      await pumpWakeSummary(tester, size);

      // 1) 레이아웃 오버플로 없음
      expect(tester.takeException(), isNull);

      // 2) 상단 요약은 스크롤 없이 다 보인다
      final scrollable = find.byType(Scrollable).first;
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, lessThanOrEqualTo(0.5),
          reason: '일반 화면에서는 요약 카드가 스크롤 없이 다 보여야 한다');

      final closeButton = find.widgetWithText(TextButton,
          AppLocalizations.of(tester.element(find.byType(WakeUpSummaryScreen)))
              !.close);
      expect(closeButton, findsOneWidget);
      final closeRect = tester.getRect(closeButton);
      expect(closeRect.bottom, lessThanOrEqualTo(size.height));

      // 3) 하단 215dp 광고 자리가 화면 안에 들어온다
      if (NativeAdSlot.previewEnabled) {
        final slot = find.byType(NativeAdSlot);
        expect(slot, findsOneWidget);
        final slotRect = tester.getRect(slot);
        expect(slotRect.height, 215);
        expect(slotRect.bottom, lessThanOrEqualTo(size.height),
            reason: '광고 자리가 화면 밖으로 밀리면 안 된다');
        // 닫기 버튼과 광고 자리가 겹치지 않아야 오탭이 없다
        expect(closeRect.overlaps(slotRect), isFalse);
      }
    });
  }

  testWidgets('small device (360x640) keeps the ad on screen and scrolls the rest',
      (tester) async {
    await pumpWakeSummary(tester, const Size(360, 640));
    expect(tester.takeException(), isNull);

    final scrollable = find.byType(Scrollable).first;
    final position = tester.state<ScrollableState>(scrollable).position;

    if (NativeAdSlot.previewEnabled) {
      final slot = find.byType(NativeAdSlot);
      expect(slot, findsOneWidget);
      final slotRect = tester.getRect(slot);
      expect(slotRect.bottom, lessThanOrEqualTo(640),
          reason: '작은 기기에서도 광고는 스크롤 밖 하단에 고정된다');
      expect(position.maxScrollExtent, greaterThan(0),
          reason: '광고 215dp까지 붙으면 작은 기기에서는 안전망 스크롤이 필요하다');
    } else {
      // 프리뷰 플래그 없이 돌리면 실제 광고가 붙지 않으므로(테스트 환경 불가)
      // 스크롤 없이 내용만 다 보이면 된다.
      expect(position.maxScrollExtent, 0);
    }
  });
}
