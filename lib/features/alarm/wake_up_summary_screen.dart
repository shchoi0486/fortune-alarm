import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/intl.dart';
import 'package:fortune_alarm/l10n/app_localizations.dart';

import '../../providers/bottom_nav_provider.dart';
import '../../providers/saju_provider.dart';
import '../../services/ad_service.dart';
import '../../widgets/native_ad_slot.dart';

/// 기상 완료 화면.
///
/// 알람을 해제한 직후에 '오늘의 운세' 핵심 요약(행운의 색·행운의 물건·길한 방향·오늘의 조언)을
/// 바로 보여줍니다. 상세 운세(타로·토정비결 등)는 '자세한 결과 확인하기'를
/// 눌렀을 때만 기존 운세 탭 경로를 사용합니다.
///
/// ※ 광고: 예전과 같게 화면 맨 아래에 215dp 네이티브 광고 자리(`wake_completion_native`)를
///   둔다. 단, 상단 요소(햇님·인사말·시계·날짜·운세 카드)와 버튼까지 모두 한 화면에
///   들어오도록 여백·폰트를 콤팩트하게 잡았고, 광고는 스크롤 밖 하단에 고정한다.
///   작은 기기(360x640 등)에서만 위쪽 내용이 스크롤된다.
class WakeUpSummaryScreen extends ConsumerStatefulWidget {
  const WakeUpSummaryScreen({super.key});

  @override
  ConsumerState<WakeUpSummaryScreen> createState() => _WakeUpSummaryScreenState();
}

class _WakeUpSummaryScreenState extends ConsumerState<WakeUpSummaryScreen> {
  /// MainScreen 탭 순서: 0 알람, 1 캘린더, 2 운세, 3 미션, 4 설정
  static const int _fortuneTabIndex = 2;

  bool _isLoading = true;
  int _colorIndex = 0;
  int _itemIndex = 0;
  int _directionIndex = 0;
  int _score = 0;
  int _adviceIndex = 0;
  String _userName = '';
  bool _isLeaving = false;

  /// 하단 네이티브 광고가 실제로 붙었는지. 붙었으면 나갈 때 전면 광고를 띄우지 않는다.
  bool _nativeAdFilled = false;

  @override
  void initState() {
    super.initState();
    _loadDailyFortune();
  }

  /// 운세 탭(FortuneScreen)과 같은 규칙으로 오늘의 행운 정보를 계산한다.
  /// 시드는 '대표 사주 프로필 이름'(없으면 GuestUser)이고, 계산 결과를 fortune 박스에
  /// 캐시해 운세 탭과 이 화면이 같은 값을 보여주도록 한다.
  Future<void> _loadDailyFortune() async {
    String seed = 'GuestUser';
    String userName = '';

    try {
      final sajuState = ref.read(sajuProvider);
      final profile = sajuState.mainProfile;
      if (profile != null && profile.name.isNotEmpty) {
        seed = profile.name;
        userName = profile.name;
      }
    } catch (e) {
      debugPrint('[WakeUpSummary] Failed to load saju profile: $e');
    }

    final now = DateTime.now();
    final String today = DateFormat('yyyy-MM-dd').format(now);
    final int dateSeed = now.year * 10000 + now.month * 100 + now.day;

    int colorIndex = 0;
    int itemIndex = 0;
    int directionIndex = 0;

    try {
      final box = Hive.isBoxOpen('fortune')
          ? Hive.box('fortune')
          : await Hive.openBox('fortune');
      final cached = box.get('dailyLuckIndices');
      final cachedDate = box.get('revealedDate');

      if (cached is Map && cachedDate == today) {
        colorIndex = (cached['colorIdx'] as int?) ?? 0;
        itemIndex = (cached['itemIdx'] as int?) ?? 0;
        directionIndex = (cached['dirIdx'] as int?) ?? 0;
      } else {
        final random = math.Random(dateSeed + seed.hashCode);
        colorIndex = random.nextInt(9);
        itemIndex = random.nextInt(12);
        directionIndex = random.nextInt(8);
        await box.put('dailyLuckIndices', {
          'colorIdx': colorIndex,
          'itemIdx': itemIndex,
          'dirIdx': directionIndex,
        });
        await box.put('revealedDate', today);
      }
    } catch (e) {
      debugPrint('[WakeUpSummary] Failed to load cached daily luck: $e');
      final random = math.Random(dateSeed + seed.hashCode);
      colorIndex = random.nextInt(9);
      itemIndex = random.nextInt(12);
      directionIndex = random.nextInt(8);
    }

    // 총점(62~96)과 오늘의 조언은 당일 동안 같은 값이 나오도록 날짜 시드로 고정한다.
    final scoreRandom = math.Random(dateSeed + seed.hashCode + 7);
    final int score = 62 + scoreRandom.nextInt(35);
    final int adviceIndex = scoreRandom.nextInt(12);

    if (!mounted) return;
    setState(() {
      _colorIndex = colorIndex % 9;
      _itemIndex = itemIndex % 12;
      _directionIndex = directionIndex % 8;
      _score = score;
      _adviceIndex = adviceIndex % 12;
      _userName = userName;
      _isLoading = false;
    });
  }

  /// [수익] 기상 완료 후 나갈 때 전면 광고를 한 번만 보여주고 이동한다.
  /// - 하단 네이티브 광고(`wake_completion_native`)가 이미 붙어 있으면 건너뛴다.
  ///   예전처럼 화면 아래 광고 하나만 보이게 하고, 광고가 붙지 못한 경우에만
  ///   전면 광고로 빈 자리를 메운다(하루 1회 + 3시간 쿨다운).
  /// - 구독자는 AdService 안에서 건너뛴다.
  Future<void> _leave({required bool openFortune}) async {
    if (_isLeaving) return;
    setState(() => _isLeaving = true);

    if (!_nativeAdFilled) {
      try {
        await AdService.showInterstitialWithCooldown(
          placement: 'wake_up_summary',
          minInterval: const Duration(hours: 3),
          oncePerDay: true,
        );
      } catch (e) {
        debugPrint('[WakeUpSummary] Interstitial skipped: $e');
      }
    }

    if (!mounted) return;
    if (openFortune) {
      _openFortuneTab();
    } else {
      _closeToMain();
    }
  }

  void _closeToMain() {
    if (!mounted) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
    ref.read(bottomNavProvider.notifier).state = 0;

    Navigator.of(context).pushNamedAndRemoveUntil(
      '/main',
      (route) => false,
      arguments: {'skipSplash': true},
    );
  }

  void _openFortuneTab() {
    if (!mounted) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
    ref.read(bottomNavProvider.notifier).state = _fortuneTabIndex;

    Navigator.of(context).pushNamedAndRemoveUntil(
      '/main',
      (route) => false,
      arguments: {'skipSplash': true},
    );
  }

  /// 운세 탭의 행운의 색 목록과 같은 순서를 유지한다.
  List<String> _colorNames(AppLocalizations l10n) => [
        l10n.colorPurple,
        l10n.colorBlue,
        l10n.colorYellow,
        l10n.colorRed,
        l10n.colorGreen,
        l10n.colorPink,
        l10n.colorOrange,
        l10n.colorWhite,
        l10n.colorBlack,
      ];

  List<Color> get _colorSwatches => [
        Colors.purple,
        Colors.blue,
        Colors.amber,
        Colors.red,
        Colors.green,
        Colors.pink,
        Colors.orange,
        Colors.white,
        Colors.black,
      ];

  List<String> _itemNames(AppLocalizations l10n) => [
        l10n.itemPerfume,
        l10n.itemHandkerchief,
        l10n.itemRing,
        l10n.itemWatch,
        l10n.itemGlasses,
        l10n.itemHat,
        l10n.itemBook,
        l10n.itemEarphones,
        l10n.itemMirror,
        l10n.itemPen,
        l10n.itemCoin,
        l10n.itemKey,
      ];

  List<IconData> get _itemIcons => [
        Icons.spa_rounded,
        Icons.crop_square_rounded,
        Icons.circle_outlined,
        Icons.watch_rounded,
        Icons.remove_red_eye_outlined,
        Icons.check_box_outline_blank_rounded,
        Icons.menu_book_rounded,
        Icons.headphones_rounded,
        Icons.flip_rounded,
        Icons.edit_rounded,
        Icons.monetization_on_outlined,
        Icons.vpn_key_rounded,
      ];

  List<String> _directionNames(AppLocalizations l10n) => [
        l10n.dirEast,
        l10n.dirWest,
        l10n.dirSouth,
        l10n.dirNorth,
        l10n.dirNorthEast,
        l10n.dirSouthEast,
        l10n.dirNorthWest,
        l10n.dirSouthWest,
      ];

  List<String> _adviceList(AppLocalizations l10n) => [
        l10n.adviceHealth0,
        l10n.adviceHealth1,
        l10n.adviceHealth2,
        l10n.adviceWealth0,
        l10n.adviceWealth1,
        l10n.adviceWealth2,
        l10n.adviceLove0,
        l10n.adviceLove1,
        l10n.adviceLove2,
        l10n.adviceCareer0,
        l10n.adviceCareer1,
        l10n.adviceCareer2,
      ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final now = DateTime.now();
    final String timeString = DateFormat('h:mm').format(now);
    final String amPmString = DateFormat('a').format(now);
    final String dateString = DateFormat(l10n.dateFormatMdyE, l10n.localeName).format(now);

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF121212),
        body: SafeArea(
          child: Column(
            children: [
              // 상단 요약: 작은 기기(360x640 등)에서는 여기만 스크롤된다.
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
                    child: ConstrainedBox(
                      // 남는 공간은 위아래로 나눠 가운데 정렬한다(광고는 하단 고정).
                      // 작은 기기에서는 minHeight가 내용보다 작아져 그대로 스크롤된다.
                      constraints: BoxConstraints(
                        minHeight: math.max(0, constraints.maxHeight - 12),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                      const Icon(
                        Icons.wb_sunny_rounded,
                        color: Colors.amberAccent,
                        size: 30,
                      ),
                      const SizedBox(height: 4),
                      if (_userName.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(
                            _userName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.amberAccent,
                            ),
                          ),
                        ),
                      Text(
                        l10n.morningGreeting,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.25,
                          color: Colors.white.withOpacity(0.85),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            timeString,
                            style: const TextStyle(
                              fontSize: 40,
                              fontWeight: FontWeight.w300,
                              color: Colors.white,
                              height: 1.0,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            amPmString,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withOpacity(0.8),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        dateString,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withOpacity(0.6),
                        ),
                      ),
                      const SizedBox(height: 8),
                      _buildFortuneCard(l10n),
                      const SizedBox(height: 8),
                      ElevatedButton(
                        onPressed: _isLeaving ? null : () => _leave(openFortune: true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.amberAccent,
                          foregroundColor: Colors.black87,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          minimumSize: const Size.fromHeight(44),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          elevation: 0,
                        ),
                        child: Text(
                          l10n.checkDetailResult,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      TextButton(
                        onPressed: _isLeaving ? null : () => _leave(openFortune: false),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white70,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          minimumSize: const Size.fromHeight(34),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          l10n.close,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 기상 완료 광고: 예전과 같은 215dp 네이티브 자리.
              // 스크롤 밖 하단에 고정해, 일반 기기에서는 스크롤 없이 한 화면에 다 보인다.
              if (!AdService.isSubscriber && AdService.isAdsEnabled)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: NativeAdSlot(
                    slotName: 'wake_completion_native',
                    backgroundColor: Colors.white.withOpacity(0.05),
                    border: Border.all(color: Colors.white.withOpacity(0.1)),
                    onAvailabilityChanged: (filled) => _nativeAdFilled = filled,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFortuneCard(AppLocalizations l10n) {
    final String colorName = _colorNames(l10n)[_colorIndex % _colorNames(l10n).length];
    final String itemName = _itemNames(l10n)[_itemIndex % _itemNames(l10n).length];
    final String directionName = _directionNames(l10n)[_directionIndex % _directionNames(l10n).length];
    final String advice = _adviceList(l10n)[_adviceIndex % _adviceList(l10n).length];

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('\u{1F52E}', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.todaysFortuneTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
              if (_isLoading)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.amberAccent,
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.amberAccent.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    l10n.totalScoreWithPoints(_score),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.amberAccent,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Divider(color: Colors.white.withOpacity(0.1), height: 1),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildLuckTile(
                  icon: Icons.palette_rounded,
                  iconColor: _colorSwatches[_colorIndex % _colorSwatches.length],
                  label: l10n.luckyColor,
                  value: colorName,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _buildLuckTile(
                  icon: _itemIcons[_itemIndex % _itemIcons.length],
                  iconColor: Colors.amberAccent,
                  label: l10n.luckyItem,
                  value: itemName,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _buildLuckTile(
                  icon: Icons.explore_rounded,
                  iconColor: Colors.lightBlueAccent,
                  label: l10n.luckyDirection,
                  value: directionName,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l10n.todaysAdvice,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: Colors.white.withOpacity(0.5),
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            advice,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              height: 1.3,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLuckTile({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: iconColor, size: 16),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              color: Colors.white.withOpacity(0.5),
            ),
          ),
          const SizedBox(height: 1),
          Text(
            value,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
