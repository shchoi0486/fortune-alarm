import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortune_alarm/services/ad_service.dart';
import 'package:fortune_alarm/widgets/ad_widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:google_mobile_ads/src/ad_instance_manager.dart';
import 'package:google_mobile_ads/src/ump/user_messaging_codec.dart';
import 'package:visibility_detector/visibility_detector.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  final requests = <int>[];
  final disposals = <int>[];
  final platformViews = <MethodCall>[];
  final ump = MethodChannel('plugins.flutter.io/google_mobile_ads/ump',
      StandardMethodCodec(UserMessagingCodec()));
  const views = MethodChannel('flutter/platform_views');

  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    requests.clear();
    disposals.clear();
    platformViews.clear();
    AdService.isSubscriber = true; // Skip legacy full-screen startup ads.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    messenger.setMockMethodCallHandler(ump, (call) async {
      if (call.method.endsWith('isConsentFormAvailable')) return false;
      return null;
    });
    messenger.setMockMethodCallHandler(instanceManager.channel, (call) async {
      switch (call.method) {
        case 'MobileAds#initialize':
          return InitializationStatus({});
        case 'loadNativeAd':
          requests.add(call.arguments['adId'] as int);
        case 'disposeAd':
          disposals.add(call.arguments['adId'] as int);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(views, (call) async {
      platformViews.add(call);
      if (call.method == 'resize') {
        final args = call.arguments as Map;
        return {'width': args['width'], 'height': args['height']};
      }
      return call.method == 'create' ? 0 : null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(ump, null);
    messenger.setMockMethodCallHandler(instanceManager.channel, null);
    messenger.setMockMethodCallHandler(views, null);
  });

  Future<void> initialize(WidgetTester tester) async {
    if (!AdService.isInitialized) {
      await AdService.init();
      await AdService.initializationFuture;
      // Allow the unchanged full-screen startup warmup to finish as subscriber.
      await tester.pump(const Duration(seconds: 4));
    }
    expect(requests, isEmpty);
    AdService.isSubscriber = false;
  }

  Widget app(Widget body) => MaterialApp(home: Scaffold(body: body));

  Future<void> settleVisibility(WidgetTester tester) async {
    await tester.pump();
    VisibilityDetectorController.instance.notifyNow();
    await tester.pump();
    await tester.pumpAndSettle();
  }

  Future<void> event(int id, String eventName,
      [Map<String, Object?> data = const {}]) async {
    final ByteData bytes = StandardMethodCodec(AdMessageCodec())
        .encodeMethodCall(MethodCall('onAdEvent', {
      'adId': id,
      'eventName': eventName,
      ...data,
    }));
    await binding.defaultBinaryMessenger
        .handlePlatformMessage(instanceManager.channel.name, bytes, (_) {});
  }

  testWidgets(
      'offscreen slot requests once when scrolled into view; failure does not retry',
      (tester) async {
    await initialize(tester);
    final scroll = ScrollController();
    await tester.pumpWidget(app(SingleChildScrollView(
      controller: scroll,
      child: const Column(children: [SizedBox(height: 1400), ListAdWidget()]),
    )));
    await settleVisibility(tester);
    expect(requests, isEmpty);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await settleVisibility(tester);
    expect(requests, hasLength(1));
    await event(requests.single, 'onAdFailedToLoad', {
      // The plugin only exposes a protected constructor for platform results.
      // ignore: invalid_use_of_protected_member
      'loadAdError': LoadAdError(3, 'test', 'no fill', null),
    });
    await tester.pump(const Duration(minutes: 3));
    scroll.jumpTo(0);
    await settleVisibility(tester);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await settleVisibility(tester);
    expect(requests, hasLength(1));
    expect(disposals, requests);
    expect(find.byType(AdWidget), findsNothing);
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
  });

  testWidgets(
      'load without response ID mounts one owned view, then forwards impression',
      (tester) async {
    await initialize(tester);
    final logs = <String>[];
    final oldLogger = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null && message.startsWith('NativeAd[')) logs.add(message);
    };
    try {
      await tester.pumpWidget(app(
          const Align(alignment: Alignment.topCenter, child: ListAdWidget())));
      await settleVisibility(tester);
      final id = requests.single;
      await event(id, 'onAdLoaded');
      await settleVisibility(tester);
      expect(find.byType(AdWidget), findsOneWidget);
      expect(
          platformViews.where((call) => call.method == 'create'), hasLength(1));
      await event(id, 'onAdImpression');
      await tester.pump();
      expect(logs.map((line) => line.split('] ').last), [
        'request',
        'loaded response=null',
        'widget',
        'impression',
      ]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      expect(disposals, [id]);
      expect(requests, [id]);
    } finally {
      debugPrint = oldLogger;
    }
  });

  testWidgets(
      'inactive app and subscribers do not request; late result after exit is ignored',
      (tester) async {
    await initialize(tester);
    AdService.isSubscriber = true;
    await tester.pumpWidget(app(
        const Align(alignment: Alignment.topCenter, child: ListAdWidget())));
    await settleVisibility(tester);
    expect(requests, isEmpty);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    AdService.isSubscriber = false;
    await settleVisibility(tester);
    expect(requests, isEmpty);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settleVisibility(tester);
    final id = requests.single;
    await tester.pumpWidget(const SizedBox());
    await event(id, 'onAdLoaded');
    await tester.pump(const Duration(minutes: 3));
    expect(requests, [id]);
    expect(disposals, [id]);
    expect(find.byType(AdWidget), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('covered route does not create a native view until it is current',
      (tester) async {
    await initialize(tester);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      home: const Scaffold(
          body: Align(alignment: Alignment.topCenter, child: ListAdWidget())),
    ));
    await settleVisibility(tester);
    final id = requests.single;
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Cover'))));
    await settleVisibility(tester);
    await event(id, 'onAdLoaded');
    await settleVisibility(tester);
    expect(platformViews.where((call) => call.method == 'create'), isEmpty);
    nav.currentState!.pop();
    await settleVisibility(tester);
    expect(find.byType(AdWidget), findsOneWidget);
    expect(requests, [id]);
    AdService.isSubscriber = true;
    await settleVisibility(tester);
    expect(find.byType(AdWidget), findsNothing);
    expect(disposals, [id]);
    await tester.pumpWidget(const SizedBox());
  });
}
