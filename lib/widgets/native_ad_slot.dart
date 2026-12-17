import 'package:flutter/material.dart';

import 'ad_widgets.dart';

/// 알람 울림·기상 완료 화면 하단에 쓰는 215dp 네이티브 광고 자리.
///
/// 예전(1.1.2) 화면과 같은 크기·모양(dialogAd, 215dp)을 그대로 유지한다.
/// `--dart-define=AD_SLOT_PREVIEW=true` 로 빌드하면 실제 광고 요청 없이 같은
/// 크기의 자리(placeholder)만 그려서 레이아웃이 한 화면에 들어오는지 확인할 수
/// 있다. 스토어 배포 빌드에는 이 플래그가 없으므로 항상 실제 광고만 요청한다.
class NativeAdSlot extends StatelessWidget {
  static const bool previewEnabled = bool.fromEnvironment('AD_SLOT_PREVIEW');

  final String slotName;
  final double height;
  final EdgeInsetsGeometry margin;
  final Color? backgroundColor;
  final Border? border;
  final double borderRadius;
  final ValueChanged<bool>? onAvailabilityChanged;

  const NativeAdSlot({
    super.key,
    required this.slotName,
    this.height = 215,
    this.margin = EdgeInsets.zero,
    this.backgroundColor,
    this.border,
    this.borderRadius = 16,
    this.onAvailabilityChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (previewEnabled) {
      return Padding(
        padding: margin,
        child: Container(
          height: height,
          width: double.infinity,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: backgroundColor ?? Colors.white.withOpacity(0.05),
            borderRadius: BorderRadius.circular(borderRadius),
            border: border ?? Border.all(color: Colors.white24),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.orange,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: const Text(
                  'AD',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'AD PREVIEW',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                slotName,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ),
        ),
      );
    }

    return ListAdWidget(
      height: height,
      factoryId: 'dialogAd',
      margin: margin,
      backgroundColor: backgroundColor,
      borderRadius: borderRadius,
      showBorder: border == null,
      border: border,
      showShadow: false,
      onAvailabilityChanged: onAvailabilityChanged,
    );
  }
}
