import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 테스트 전용 광고 위치 카드.
///
/// 실제 광고를 요청하지 않고 복원할 자리의 크기와 여백만 확인한다.
/// release build에서는 AD_RESTORE_PREVIEW=true 를 명시해야 보인다.
class TestAdPlacementCard extends StatelessWidget {
  static const bool _forcePreview = bool.fromEnvironment('AD_RESTORE_PREVIEW');
  static bool get isEnabled => kDebugMode || _forcePreview;

  final String slotName;
  final double height;
  final EdgeInsetsGeometry margin;
  final Color? backgroundColor;
  final double borderRadius;
  final Border? border;

  const TestAdPlacementCard({
    super.key,
    required this.slotName,
    required this.height,
    this.margin = EdgeInsets.zero,
    this.backgroundColor,
    this.borderRadius = 16,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    if (!isEnabled) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final compact = height < 80;
    final background = backgroundColor ??
        (isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF8FAFC));
    final foreground = isDark ? Colors.white70 : Colors.black54;

    return Semantics(
      label: 'Test ad placeholder $slotName',
      child: Padding(
        padding: margin,
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: AbsorbPointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(borderRadius),
                border: border ??
                    Border.all(
                      color: isDark ? Colors.white24 : Colors.black12,
                    ),
              ),
              child: compact
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const _AdBadge(),
                        const SizedBox(width: 6),
                        Text(
                          'TEST AD PLACEHOLDER',
                          style: TextStyle(
                            color: foreground,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const _AdBadge(),
                        const SizedBox(height: 10),
                        Text(
                          'TEST AD PLACEHOLDER',
                          style: TextStyle(
                            color: foreground,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          slotName,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: foreground,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AdBadge extends StatelessWidget {
  const _AdBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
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
    );
  }
}
