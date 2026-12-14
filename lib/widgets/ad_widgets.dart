import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:visibility_detector/visibility_detector.dart';
import '../services/ad_service.dart';

class ListAdWidget extends StatefulWidget {
  final EdgeInsetsGeometry? margin;
  final double? height;
  final Color? backgroundColor;
  final bool showBorder;
  final bool showShadow;
  final double borderRadius;
  final Border? border;
  final String factoryId;

  const ListAdWidget({
    super.key,
    this.margin,
    this.height,
    this.backgroundColor,
    this.showBorder = true,
    this.showShadow = true,
    this.borderRadius = 20,
    this.border,
    this.factoryId = 'listTile',
  });

  @override
  State<ListAdWidget> createState() => _ListAdWidgetState();
}

class _ListAdWidgetState extends State<ListAdWidget> {
  final _visibilityKey = UniqueKey();
  late final AppLifecycleListener _lifecycle;
  NativeAd? _ad;
  bool _visible = false;
  bool _scheduled = false;
  bool _attempted = false;
  bool _loaded = false;

  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  bool get _canRequest =>
      mounted &&
      _visible &&
      _foreground &&
      !AdService.isSubscriber &&
      ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _scheduleRequest);
    AdService.subscriberListenable.addListener(_onSubscriberChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Track the route becoming current again without reloading an existing ad.
    ModalRoute.isCurrentOf(context);
    _scheduleRequest();
  }

  void _onSubscriberChanged() {
    if (AdService.isSubscriber) {
      final ad = _ad;
      _visible = false;
      setState(() {
        _ad = null;
        _loaded = false;
      });
      if (ad != null) {
        // Unmount the platform view before disposing its ad.
        WidgetsBinding.instance.addPostFrameCallback((_) => ad.dispose());
      }
    } else {
      setState(() {}); // Restore the visibility anchor.
      _scheduleRequest();
    }
  }

  void _scheduleRequest() {
    if (_attempted || _scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_canRequest && !_attempted) unawaited(_request());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _request() async {
    // One request per mounted slot. No second path, refresh, or failure retry.
    _scheduled = true;
    try {
      if (!AdService.isInitialized) await AdService.initializationFuture;
    } finally {
      _scheduled = false;
    }
    if (!mounted || !_canRequest || _attempted || !AdService.isInitialized)
      return;
    _attempted = true;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final factory = widget.factoryId;
    final slot = '$factory#${identityHashCode(this)}';
    final ad = NativeAd(
      adUnitId: AdService.nativeAdAdvancedUnitId,
      factoryId: factory,
      customOptions: {'theme': isDark ? 'dark' : 'light'},
      request: const AdRequest(),
      nativeAdOptions: NativeAdOptions(
        mediaAspectRatio: factory == 'textBanner'
            ? MediaAspectRatio.unknown
            : MediaAspectRatio.landscape,
        videoOptions: VideoOptions(
          startMuted: true,
          customControlsRequested: true,
          clickToExpandRequested: false,
        ),
      ),
      listener: NativeAdListener(
        onAdLoaded: (loadedAd) {
          if (!mounted || !identical(_ad, loadedAd)) return;
          debugPrint(
              'NativeAd[$slot] loaded response=${loadedAd.responseInfo?.responseId}');
          setState(() => _loaded = true);
        },
        onAdFailedToLoad: (failedAd, error) {
          if (!mounted || !identical(_ad, failedAd)) return;
          _ad = null;
          unawaited(failedAd.dispose());
          debugPrint('NativeAd[$slot] failed code=${error.code}');
        },
        onAdImpression: (shownAd) {
          if (mounted && identical(_ad, shownAd)) {
            debugPrint('NativeAd[$slot] impression');
          }
        },
      ),
    );
    _ad = ad;
    debugPrint('NativeAd[$slot] request');
    try {
      await ad.load();
    } catch (error) {
      if (!mounted || !identical(_ad, ad)) return;
      _ad = null;
      unawaited(ad.dispose());
      debugPrint('NativeAd[$slot] load error: $error');
    }
  }

  @override
  void dispose() {
    AdService.subscriberListenable.removeListener(_onSubscriberChanged);
    _lifecycle.dispose();
    final ad = _ad;
    _ad = null;
    if (ad != null) unawaited(ad.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS) ||
        AdService.isSubscriber) {
      return const SizedBox.shrink();
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ad = _ad;
    final isCurrent = ModalRoute.isCurrentOf(context) == true;
    return VisibilityDetector(
      key: _visibilityKey,
      onVisibilityChanged: (info) {
        _visible = info.visibleFraction > 0;
        if (_visible) _scheduleRequest();
      },
      // A minimal anchor lets scrolling reach the slot without leaving a full
      // empty ad card if the request fails.
      child: !isCurrent || !_loaded || ad == null
          ? const SizedBox(height: 1, width: double.infinity)
          : Container(
              height:
                  widget.height ?? (widget.factoryId == 'dialogAd' ? 215 : 80),
              margin: widget.margin ?? EdgeInsets.zero,
              width: double.infinity,
              decoration: BoxDecoration(
                color: widget.backgroundColor ??
                    (isDark ? const Color(0xFF1C1C1E) : Colors.white),
                borderRadius: BorderRadius.circular(widget.borderRadius),
                border: widget.border ??
                    (widget.showBorder
                        ? Border.all(
                            color: isDark
                                ? Colors.white.withOpacity(0.15)
                                : Colors.black.withOpacity(0.1),
                            width: 1.2,
                          )
                        : null),
                boxShadow: widget.showShadow
                    ? [
                        BoxShadow(
                          color: Colors.black.withOpacity(isDark ? 0.4 : 0.05),
                          blurRadius: 15,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(widget.borderRadius),
                child: _OwnedAdView(
                    ad: ad,
                    slot: '${widget.factoryId}#${identityHashCode(this)}'),
              ),
            ),
    );
  }
}

class _OwnedAdView extends StatefulWidget {
  const _OwnedAdView({required this.ad, required this.slot});
  final NativeAd ad;
  final String slot;

  @override
  State<_OwnedAdView> createState() => _OwnedAdViewState();
}

class _OwnedAdViewState extends State<_OwnedAdView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) debugPrint('NativeAd[${widget.slot}] widget');
    });
  }

  @override
  Widget build(BuildContext context) => AdWidget(ad: widget.ad);
}
