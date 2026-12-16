import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortune_alarm/features/alarm/wake_up_summary_screen.dart';
import 'package:fortune_alarm/l10n/app_localizations.dart';
import 'package:fortune_alarm/services/ad_service.dart';
import 'package:fortune_alarm/widgets/test_ad_placement_card.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    hiveDir = Directory.systemTemp.createTempSync('fortune_ad_restore_test_');
    Hive.init(hiveDir.path);
    AdService.isSubscriber = false;
  });

  tearDown(() async {
    await Hive.close();
    if (hiveDir.existsSync()) hiveDir.deleteSync(recursive: true);
  });

  testWidgets('placeholder has fixed size and absorbs taps', (tester) async {
    var parentTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(onTap: () => parentTaps++),
              ),
              const Center(
                child: TestAdPlacementCard(
                  slotName: 'tap_check',
                  height: 215,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final size = tester.getSize(find.byType(TestAdPlacementCard));
    expect(size.height, 215);
    await tester.tap(find.text('TEST AD PLACEHOLDER'), warnIfMissed: false);
    await tester.pump();
    expect(parentTaps, 0);
  });

  testWidgets('wake summary keeps close control separate from restored slot',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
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

    final closeButton = find.widgetWithText(TextButton, 'Close');
    expect(closeButton, findsOneWidget);

    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final placeholder = find.byType(TestAdPlacementCard);
    expect(placeholder, findsOneWidget);

    final closeRect = tester.getRect(closeButton);
    final adRect = tester.getRect(placeholder);
    expect(closeRect.overlaps(adRect), isFalse);
    expect(adRect.top - closeRect.bottom, greaterThanOrEqualTo(24));

    await tester.ensureVisible(closeButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(closeButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('main reached'), findsOneWidget);
  });

  testWidgets('layout harness keeps nav, alarm and exit controls separate',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var navTaps = 0;
    var alarmTaps = 0;
    var exitTaps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              SizedBox(
                height: 120,
                child: Column(
                  children: [
                    SizedBox(
                      height: 56,
                      child: TextButton(
                        onPressed: () => navTaps++,
                        child: const Text('NAV'),
                      ),
                    ),
                    Container(height: 16, color: Colors.white),
                    const TestAdPlacementCard(
                      slotName: 'footer_text_native',
                      height: 35,
                      borderRadius: 0,
                    ),
                  ],
                ),
              ),
              const Divider(height: 32),
              SizedBox(
                height: 500,
                child: Column(
                  children: [
                    const Spacer(),
                    const TestAdPlacementCard(
                      slotName: 'ringing_actions_native',
                      height: 215,
                      margin: EdgeInsets.only(bottom: 24),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => alarmTaps++,
                            child: const Text('SNOOZE'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () => alarmTaps++,
                            child: const Text('TURN OFF'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 32),
              SizedBox(
                height: 330,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextButton(
                            onPressed: () => exitTaps++,
                            child: const Text('CANCEL'),
                          ),
                        ),
                        Expanded(
                          child: TextButton(
                            onPressed: () => exitTaps++,
                            child: const Text('EXIT'),
                          ),
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 20),
                      child: TestAdPlacementCard(
                        slotName: 'exit_confirmation_native',
                        height: 200,
                        borderRadius: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final navRect = tester.getRect(find.text('NAV'));
    final footerRect = tester.getRect(
      find.byWidgetPredicate(
        (widget) =>
            widget is TestAdPlacementCard &&
            widget.slotName == 'footer_text_native',
      ),
    );
    expect(footerRect.top - navRect.bottom, greaterThanOrEqualTo(16));

    final alarmButtonRect = tester.getRect(find.widgetWithText(ElevatedButton, 'TURN OFF'));
    final ringingSlot = find.byWidgetPredicate(
      (widget) =>
          widget is TestAdPlacementCard &&
          widget.slotName == 'ringing_actions_native',
    );
    final ringingRect = tester.getRect(
      find.descendant(of: ringingSlot, matching: find.byType(DecoratedBox)).first,
    );
    expect(ringingRect.overlaps(alarmButtonRect), isFalse);
    expect(alarmButtonRect.top - ringingRect.bottom, 24);

    final exitButtonRect = tester.getRect(find.widgetWithText(TextButton, 'EXIT'));
    final exitSlot = find.byWidgetPredicate(
      (widget) =>
          widget is TestAdPlacementCard &&
          widget.slotName == 'exit_confirmation_native',
    );
    final exitAdRect = tester.getRect(
      find.descendant(of: exitSlot, matching: find.byType(DecoratedBox)).first,
    );
    expect(exitAdRect.overlaps(exitButtonRect), isFalse);
    expect(exitAdRect.top - exitButtonRect.bottom, greaterThanOrEqualTo(20));

    await tester.tap(find.text('NAV'));
    await tester.tap(find.text('TURN OFF'));
    await tester.tap(find.text('EXIT'));
    await tester.pump();
    expect(navTaps, 1);
    expect(alarmTaps, 1);
    expect(exitTaps, 1);
  });
}
