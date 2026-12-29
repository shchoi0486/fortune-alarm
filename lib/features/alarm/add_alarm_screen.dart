import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:vibration/vibration.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:fortune_alarm/l10n/app_localizations.dart';
import 'package:fortune_alarm/providers/theme_provider.dart';
import '../../core/constants/mission_type.dart';
import '../../data/models/alarm_model.dart';
import '../../data/models/math_difficulty.dart';
import '../../services/alarm_scheduler_service.dart';
import '../../services/analytics_service.dart';
import 'package:fortune_alarm/providers/alarm_list_provider.dart';
import '../../widgets/ad_widgets.dart';
import 'ringtone_select_screen.dart';

final ValueNotifier<bool> _gridVideoPlaybackEnabled = ValueNotifier<bool>(true);

class AddAlarmScreen extends ConsumerStatefulWidget {
  final AlarmModel? alarm;
  final DateTime? initialTime;

  const AddAlarmScreen({super.key, this.alarm, this.initialTime});

  @override
  ConsumerState<AddAlarmScreen> createState() => _AddAlarmScreenState();
}

class _AddAlarmScreenState extends ConsumerState<AddAlarmScreen> with WidgetsBindingObserver {
  Color get primaryColor => ref.watch(themeProvider).primaryColor;
  bool get isDarkMode => Theme.of(context).brightness == Brightness.dark;
  bool _isSaving = false;
  bool _isPendingSaveAfterPermission = false; // 권한 허용 후 자동 저장 대기 상태
  bool _didHydrateFromHive = false;
  late DateTime _selectedTime;
  late MissionType _selectedMission;
  late TextEditingController _labelController;
  List<String?> _referenceImagePaths = [null, null, null];
  List<String> _existingImages = []; // 기존 촬영된 이미지 목록
  List<String> _userBackgroundImages = []; // 사용자 업로드 배경 이미지 목록
  List<int> _userColors = []; // 사용자 추가 단색 배경 목록
  List<Map<String, dynamic>> _animalAssets = [
    {'title': 'dog1', 'image': 'assets/images/animal/dog1.mp4', 'color': 0xFF000000},
    {'title': 'cat1', 'image': 'assets/images/animal/cat1.mp4', 'color': 0xFF000000},
    {'title': 'dog2', 'image': 'assets/images/animal/dog2.mp4', 'color': 0xFF000000},
    {'title': 'dog3', 'image': 'assets/images/animal/dog3.mp4', 'color': 0xFF000000},
    {'title': 'dog4', 'image': 'assets/images/animal/dog4.mp4', 'color': 0xFF000000},
  ];
  List<Map<String, dynamic>> _characterAssets = [
    {'title': 'default', 'image': 'assets/images/character/default.webp', 'color': 0xFFE0E0E0},
    {'title': 'all', 'image': 'assets/images/character/all.webp', 'color': 0xFFFFE0B2},
    {'title': 'dog', 'image': 'assets/images/character/dog.webp', 'color': 0xFFC8E6C9},
    {'title': 'panda', 'image': 'assets/images/character/panda.webp', 'color': 0xFFE1BEE7},
    {'title': 'rabbit', 'image': 'assets/images/character/rabbit.webp', 'color': 0xFFF8BBD0},
    {'title': 'tiger', 'image': 'assets/images/character/tiger.webp', 'color': 0xFFFFCCBC},
  ];
  List<Map<String, dynamic>> _illustrationAssets = [
    {'title': 'bear', 'image': 'assets/images/illustration/bear.webp', 'color': 0xFF1A237E},
    {'title': 'enjoy the little things', 'image': 'assets/images/illustration/enjoy the little things.webp', 'color': 0xFF1A237E},
    {'title': 'keepshining', 'image': 'assets/images/illustration/keepshining.webp', 'color': 0xFF1A237E},
    {'title': 'moon', 'image': 'assets/images/illustration/moon.webp', 'color': 0xFF1A237E},
    {'title': 'motji', 'image': 'assets/images/illustration/motji.webp', 'color': 0xFF1A237E},
  ];
  List<Map<String, dynamic>> _landscapeAssets = [
    {'title': 'sea1', 'image': 'assets/images/landscape/badaui-mul-e-amseog-ui-sujig-syas.webp', 'color': 0xFF90CAF9},
    {'title': 'bridge', 'image': 'assets/images/landscape/bridge.webp', 'color': 0xFF90CAF9},
    {'title': 'road', 'image': 'assets/images/landscape/road.webp', 'color': 0xFF90CAF9},
    {'title': 'sea2', 'image': 'assets/images/landscape/sea.webp', 'color': 0xFF90CAF9},
    {'title': 'sky', 'image': 'assets/images/landscape/sky.webp', 'color': 0xFF90CAF9},
  ]; 
  bool _isDeleteMode = false;
  final Set<String> _selectedForDelete = {};
  final ImagePicker _picker = ImagePicker();
  
  late List<bool> _repeatDays;
  late bool _isVibrationEnabled;
  late bool _isSoundEnabled;
  late double _volume;
  late String _ringtonePath;
  late String _vibrationPattern;
  late bool _isGradualVolume;
  String? _backgroundPath;
  late int _snoozeInterval;
  late int _maxSnoozeCount;
  int _lastSnoozeInterval = 5;
  int _lastMaxSnoozeCount = 3;

  // Math Mission Settings
  late MathDifficulty _mathDifficulty;
  late int _mathProblemCount;

  // Shake Mission Settings
  late int _shakeCount;
  
  // Left Right Mission Settings
  late int _leftRightStreak;

  // Tap Sprint Mission Settings
  late int _tapSprintGoal;

  // Walk Mission Settings
  late int _walkStepCount;
  
  final AudioPlayer _audioPlayer = AudioPlayer();
  String? _playingPreviewPath;
  StateSetter? _ringtoneModalSetState;

  Timer? _timer;
  Timer? _previewTimer;

  late FixedExtentScrollController _ampmController;
  late FixedExtentScrollController _hourController;
  late FixedExtentScrollController _minuteController;
  
  int _currentStep = 0;
  late PageController _pageController;
  
  // Mission Category State
  // Field removed; category selection is driven by _selectedMission instead.

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this); // Observer 추가
    if (widget.alarm != null) {
      _selectedTime = widget.alarm!.time;
      _selectedMission = widget.alarm!.missionType;
      _labelController = TextEditingController(text: widget.alarm!.label);
      
      // Initialize image paths
      if (widget.alarm!.referenceImagePaths?.isNotEmpty == true) {
        for (int i = 0; i < widget.alarm!.referenceImagePaths!.length; i++) {
          if (i < 3 && widget.alarm!.referenceImagePaths != null && i < widget.alarm!.referenceImagePaths!.length) {
            _referenceImagePaths[i] = widget.alarm!.referenceImagePaths![i];
          }
        }
      }
      
      _repeatDays = List.from(widget.alarm!.repeatDays);
      _isVibrationEnabled = widget.alarm!.isVibrationEnabled;
      _isSoundEnabled = widget.alarm!.isSoundEnabled;
      _volume = widget.alarm!.volume;
      _ringtonePath = widget.alarm!.ringtonePath ?? 'default';
      _vibrationPattern = widget.alarm!.vibrationPattern ?? 'default';
      _isGradualVolume = widget.alarm!.isGradualVolume;
      _backgroundPath = widget.alarm!.backgroundPath;
      _snoozeInterval = widget.alarm!.snoozeInterval;
      _maxSnoozeCount = widget.alarm!.maxSnoozeCount;
      if (_snoozeInterval > 0 && _maxSnoozeCount > 0) {
        _lastSnoozeInterval = _snoozeInterval;
        _lastMaxSnoozeCount = _maxSnoozeCount;
      }

      _mathDifficulty = widget.alarm!.mathDifficulty;
      _mathProblemCount = widget.alarm!.mathProblemCount;
      _shakeCount = widget.alarm!.shakeCount;
      _leftRightStreak = widget.alarm!.missionType == MissionType.leftRight ? widget.alarm!.shakeCount : 5;
      _tapSprintGoal = widget.alarm!.missionType == MissionType.tapSprint ? widget.alarm!.shakeCount : 20;
      _walkStepCount = widget.alarm!.walkStepCount;
    } else {
      _selectedTime = widget.initialTime ?? DateTime.now().add(const Duration(minutes: 1));
      _selectedMission = MissionType.none;
      _labelController = TextEditingController();
      _referenceImagePaths = [null, null, null];
      _repeatDays = List.generate(7, (index) => true);
      _isVibrationEnabled = true;
      _isSoundEnabled = true;
      _volume = 1.0;
      _ringtonePath = 'default';
      _vibrationPattern = 'default';
      _isGradualVolume = false;
      _backgroundPath = 'assets/images/animal/dog1.mp4';
      _snoozeInterval = 5; // Default 5 min
      _maxSnoozeCount = 3; // Default 3 times
      _lastSnoozeInterval = _snoozeInterval;
      _lastMaxSnoozeCount = _maxSnoozeCount;

      _mathDifficulty = MathDifficulty.normal;
      _mathProblemCount = 3;
      _shakeCount = 20;
      _leftRightStreak = 5;
      _tapSprintGoal = 20;
      _walkStepCount = 20;
    }

    // Initialize Picker Controllers
    int hour = _selectedTime.hour;
    final isPm = hour >= 12;
    if (hour > 12) hour -= 12;
    if (hour == 0) hour = 12;

    _ampmController = FixedExtentScrollController(initialItem: isPm ? 1 : 0);
    _hourController = FixedExtentScrollController(initialItem: hour - 1);
    _minuteController = FixedExtentScrollController(initialItem: _selectedTime.minute);
    
    // 기존 이미지 로드
    _loadExistingImages();
    _loadUserBackgrounds();
    _loadUserColors();
    _loadCategoryAssets();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _hydrateFromHiveIfNeeded();
    });
    
    // 1초마다 남은 시간 업데이트
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) setState(() {});
    });

    _audioPlayer.onPlayerComplete.listen((event) {
      if (mounted) {
        setState(() {
          _playingPreviewPath = null;
        });
        _ringtoneModalSetState?.call(() {});
      }
    });
    
    _pageController = PageController(initialPage: 0);
  }

  void _syncTimeControllersToSelectedTime() {
    final hour24 = _selectedTime.hour;
    final isPm = hour24 >= 12;
    int hour12 = hour24 % 12;
    if (hour12 == 0) hour12 = 12;

    if (_ampmController.hasClients) {
      _ampmController.jumpToItem(isPm ? 1 : 0);
    }
    if (_hourController.hasClients) {
      _hourController.jumpToItem(hour12 - 1);
    }
    if (_minuteController.hasClients) {
      _minuteController.jumpToItem(_selectedTime.minute);
    }
  }

  Future<void> _hydrateFromHiveIfNeeded() async {
    if (_didHydrateFromHive) return;
    if (widget.alarm == null) return;
    _didHydrateFromHive = true;

    try {
      final alarmId = widget.alarm!.id;
      final box = await Hive.openBox<AlarmModel>('alarms');
      final stored = box.get(alarmId);
      if (stored == null) return;
      if (!mounted) return;

      setState(() {
        _selectedTime = stored.time;
        _selectedMission = stored.missionType;
        _labelController.text = stored.label;
        _repeatDays = List.from(stored.repeatDays);
        _isVibrationEnabled = stored.isVibrationEnabled;
        _isSoundEnabled = stored.isSoundEnabled;
        _volume = stored.volume;
        _ringtonePath = stored.ringtonePath ?? 'default';
        _vibrationPattern = stored.vibrationPattern ?? 'default';
        _isGradualVolume = stored.isGradualVolume;
        _backgroundPath = stored.backgroundPath;
        _snoozeInterval = stored.snoozeInterval;
        _maxSnoozeCount = stored.maxSnoozeCount;
        if (_snoozeInterval > 0 && _maxSnoozeCount > 0) {
          _lastSnoozeInterval = _snoozeInterval;
          _lastMaxSnoozeCount = _maxSnoozeCount;
        }
        _mathDifficulty = stored.mathDifficulty;
        _mathProblemCount = stored.mathProblemCount;
        _shakeCount = stored.shakeCount;
        _walkStepCount = stored.walkStepCount;
        if (_selectedMission == MissionType.leftRight) {
          _leftRightStreak = stored.shakeCount;
        }
        if (_selectedMission == MissionType.tapSprint) {
          _tapSprintGoal = stored.shakeCount;
        }
        if (stored.referenceImagePaths?.isNotEmpty == true) {
          _referenceImagePaths = [null, null, null];
          for (int i = 0; i < stored.referenceImagePaths!.length; i++) {
            if (i < 3) _referenceImagePaths[i] = stored.referenceImagePaths![i];
          }
        }
      });

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _syncTimeControllersToSelectedTime();
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this); // Observer 제거
    _previewTimer?.cancel();
    _previewTimer = null;
    
    // 미리듣기 종료 (비동기 처리)
    FlutterRingtonePlayer().stop();
    _audioPlayer.stop();

    _timer?.cancel();
    _labelController.dispose();
    _audioPlayer.dispose();
    _ampmController.dispose();
    _hourController.dispose();
    _minuteController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isPendingSaveAfterPermission) {
      // 권한 설정 화면에서 돌아왔을 때, 펜딩 중인 저장을 다시 시도
      _isPendingSaveAfterPermission = false;
      _saveAlarm();
    }
  }

  /// 피커 컨트롤러의 현재 값을 _selectedTime 변수에 동기화합니다.
  void _updateSelectedTimeFromControllers() {
    if (!mounted) return;
    
    // 컨트롤러가 뷰에 연결되어 있는지 확인 (오류 방지)
    if (!_ampmController.hasClients || !_hourController.hasClients || !_minuteController.hasClients) {
      return;
    }
    
    final isPm = _ampmController.selectedItem == 1;
    // looping 피커는 경계를 넘으면 selectedItem이 음수/범위 초과가 되므로
    // 반드시 모듈로 정규화해야 한다 (raw=-10 → 50, raw=12 → 0).
    int hour = (_hourController.selectedItem % 12) + 1; // 1-12
    if (isPm && hour < 12) hour += 12;
    if (!isPm && hour == 12) hour = 0;
    final minute = _minuteController.selectedItem % 60;

    final now = DateTime.now();
    _selectedTime = DateTime(now.year, now.month, now.day, hour, minute);
  }

  bool get _isCameraMission => [
    MissionType.cameraSink,
    MissionType.cameraRefrigerator,
    MissionType.cameraFace,
    MissionType.cameraOther,
    MissionType.cameraScale
  ].contains(_selectedMission);

  Future<Directory> _getMissionImagesDir() async {
    final appDir = await getApplicationDocumentsDirectory();
    final missionDir = Directory(path.join(appDir.path, 'mission_images'));
    if (!await missionDir.exists()) {
      await missionDir.create(recursive: true);
    }
    return missionDir;
  }

  Future<void> _loadExistingImages() async {
    try {
      final missionDir = await _getMissionImagesDir();
      final List<FileSystemEntity> files = missionDir.listSync();
      
      final List<String> images = [];
      for (final file in files) {
        if (file is File && (file.path.endsWith('.jpg') || file.path.endsWith('.png') || file.path.endsWith('.webp'))) {
          images.add(file.path);
        }
      }
      
      // 파일 수정 시간 역순으로 정렬 (최신 사진이 위로)
      images.sort((a, b) => File(b).lastModifiedSync().compareTo(File(a).lastModifiedSync()));

      if (mounted) {
        setState(() {
          _existingImages = images;
        });
      }
    } catch (e) {
      debugPrint('Error loading existing images: $e');
    }
  }

  Future<Directory> _getBackgroundImagesDir() async {
    final appDir = await getApplicationDocumentsDirectory();
    final bgDir = Directory(path.join(appDir.path, 'background_images'));
    if (!await bgDir.exists()) {
      await bgDir.create(recursive: true);
    }
    return bgDir;
  }

  Future<void> _loadUserBackgrounds() async {
    try {
      final bgDir = await _getBackgroundImagesDir();
      if (!await bgDir.exists()) return;
      
      final List<FileSystemEntity> files = bgDir.listSync();
      final List<String> images = [];
      for (final file in files) {
        if (file is File && (file.path.endsWith('.jpg') || file.path.endsWith('.png') || file.path.endsWith('.webp') || file.path.endsWith('.jpeg'))) {
          images.add(file.path);
        }
      }
      
      images.sort((a, b) => File(b).lastModifiedSync().compareTo(File(a).lastModifiedSync()));

      if (mounted) {
        setState(() {
          _userBackgroundImages = images;
        });
      }
    } catch (e) {
      debugPrint('Error loading user backgrounds: $e');
    }
  }

  Future<void> _loadUserColors() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final List<String>? colors = prefs.getStringList('user_bg_colors');
      if (colors != null && mounted) {
        setState(() {
          _userColors = colors.map((e) => int.parse(e)).toList();
        });
      }
    } catch (e) {
      debugPrint('Error loading user colors: $e');
    }
  }

  Future<void> _saveUserColors() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final List<String> colors = _userColors.map((e) => e.toString()).toList();
      await prefs.setStringList('user_bg_colors', colors);
    } catch (e) {
      debugPrint('Error saving user colors: $e');
    }
  }

  Future<void> _loadCategoryAssets() async {
    try {
      // Use rootBundle to avoid context issues and ensure access to the main bundle
      final manifestContent = await rootBundle.loadString('AssetManifest.json');
      final Map<String, dynamic> manifestMap = json.decode(manifestContent);
      
      // 디버깅: 매니페스트의 모든 키를 출력
      debugPrint('Loaded AssetManifest. Total keys: ${manifestMap.length}');
      
      final validExtensions = ['.mp4', '.webm', '.jpg', '.jpeg', '.png', '.webp'];

      bool isValidAsset(String key) {
        return validExtensions.any((ext) => key.toLowerCase().endsWith(ext));
      }

      String getTitle(String path) {
        final fileName = path.split('/').last;
        final nameWithoutExt = fileName.substring(0, fileName.lastIndexOf('.'));
        return Uri.decodeFull(nameWithoutExt);
      }

      // Helper to check if key belongs to a category folder
      // We use contains to be more robust against leading slashes or encoded paths
      bool isInFolder(String key, String folderName) {
        final decodedKey = Uri.decodeFull(key);
        // Check for specific folder path structure
        return decodedKey.contains('/$folderName/') || decodedKey.startsWith('assets/images/$folderName/');
      }

      final animalPaths = manifestMap.keys
          .where((key) => isInFolder(key, 'animal') && isValidAsset(key))
          .toList();

      // dog1.mp4를 맨 앞으로
      final dog1Index = animalPaths.indexWhere((p) => p.toLowerCase().endsWith('dog1.mp4'));
      if (dog1Index != -1) {
        final dog1Path = animalPaths.removeAt(dog1Index);
        animalPaths.insert(0, dog1Path);
      }

      final characterPaths = manifestMap.keys
          .where((key) => isInFolder(key, 'character') && isValidAsset(key))
          .toList();

      final illustrationPaths = manifestMap.keys
          .where((key) => isInFolder(key, 'illustration') && isValidAsset(key))
          .toList();

      final landscapePaths = manifestMap.keys
          .where((key) => isInFolder(key, 'landscape') && isValidAsset(key))
          .toList();

      debugPrint('Animal paths found: ${animalPaths.length}');
      debugPrint('Character paths found: ${characterPaths.length}');
      debugPrint('Illustration paths found: ${illustrationPaths.length}');
      debugPrint('Landscape paths found: ${landscapePaths.length}');

      // 2. 기본 배경을 맨 앞으로 정렬
      if (mounted) {
        setState(() {
          if (animalPaths.isNotEmpty) {
            _animalAssets = animalPaths.map((path) => {
              'title': getTitle(path),
              'image': path, 
              'color': 0xFF000000
            }).toList();
          }

          if (characterPaths.isNotEmpty) {
            // default.webp가 있으면 맨 앞으로, 나머지는 이름순 등
            final defaultIndex = characterPaths.indexWhere((p) => p.toLowerCase().endsWith('default.webp'));
            if (defaultIndex != -1) {
              final defaultPath = characterPaths.removeAt(defaultIndex);
              characterPaths.insert(0, defaultPath);
            }
            
            _characterAssets = characterPaths.map((path) {
               String title = getTitle(path);
               if (path.toLowerCase().endsWith('default.webp')) {
                 title = 'default';
               }
               return {
                'title': title,
                'image': path,
                'color': 0xFF000000 // 기본값, 필요 시 수정
              };
            }).toList();
          }

          if (illustrationPaths.isNotEmpty) {
            _illustrationAssets = illustrationPaths.map((path) => {
              'title': getTitle(path),
              'image': path,
              'color': 0xFF000000
            }).toList();
          }

          if (landscapePaths.isNotEmpty) {
            _landscapeAssets = landscapePaths.map((path) => {
              'title': getTitle(path),
              'image': path,
              'color': 0xFF000000
            }).toList();
          }
        });
      }
    } catch (e) {
      debugPrint('Error loading category assets: $e');
    }
  }

  String _getLocalizedTitle(BuildContext context, String title) {
    final l10n = AppLocalizations.of(context)!;

    // Handle parameterized keys (Korean/English/Filename)
    final catRegExp = RegExp(r'(고양이|cat) (\d+)', caseSensitive: false);
    final dogRegExp = RegExp(r'(강아지|dog) (\d+)', caseSensitive: false);
    final seaRegExp = RegExp(r'(바다|sea) (\d+)', caseSensitive: false);

    var match = catRegExp.firstMatch(title);
    if (match != null) {
      return l10n.assetCat(int.parse(match.group(2)!));
    }
    if (title.startsWith('cat')) {
      final num = int.tryParse(title.replaceAll('cat', ''));
      if (num != null) return l10n.assetCat(num);
    }

    match = dogRegExp.firstMatch(title);
    if (match != null) {
      return l10n.assetDog(int.parse(match.group(2)!));
    }
    if (title.startsWith('dog')) {
      final num = int.tryParse(title.replaceAll('dog', ''));
      if (num != null) return l10n.assetDog(num);
    }
    if (title == 'puppy') return l10n.assetDog(4);

    match = seaRegExp.firstMatch(title);
    if (match != null) {
      return l10n.assetSea(int.parse(match.group(2)!));
    }

    switch (title.toLowerCase()) {
      case 'default':
      case '기본 배경':
        return l10n.assetDefaultBackground;
      case 'all':
      case '포츄니친구들':
        return l10n.assetFortuneyFriends;
      case 'dog':
      case '몽츄니':
        return l10n.assetMongchuny;
      case 'panda':
      case '판츄니':
        return l10n.assetPanchuny;
      case 'rabbit':
      case '토춘이':
        return l10n.assetTochuny;
      case 'tiger':
      case '호츄니':
        return l10n.assetHochuny;
      case 'bear':
      case '곰돌이':
        return l10n.assetBear;
      case 'moon':
      case '달':
        return l10n.assetMoon;
      case 'bridge':
      case '다리':
        return l10n.assetBridge;
      case 'road':
      case '도로':
        return l10n.assetRoad;
      case 'sky':
      case '하늘':
        return l10n.assetSky;
      case 'sea':
      case '바다':
        return l10n.assetSea(1);
      case 'badaui-mul-e-amseog-ui-sujig-syas':
        return l10n.bgSea;
      case '미니멀 그레이':
      case 'minimal_gray':
        return l10n.assetMinimalGray;
      case '다크 모드':
      case 'dark_mode':
        return l10n.assetDarkMode;
      case '소프트 블루':
      case 'soft_blue':
        return l10n.assetSoftBlue;
      case '웜 베이지':
      case 'warm_beige':
        return l10n.assetWarmBeige;
      case 'motji':
        return 'Motji';
      case 'keepshining':
        return 'Keep Shining';
      case 'enjoy the little things':
        return 'Enjoy the little things';
      default:
        return title;
    }
  }

  /// 갤러리 접근 가능 여부 확인.
  /// Android 13(API 33)+는 시스템 사진 선택 도구를 사용하므로 권한 요청 없이 true.
  /// 구버전과 iOS는 기존 방식대로 런타임 권한을 요청한다.
  Future<bool> _ensureGalleryAccess() async {
    if (Platform.isAndroid) {
      try {
        final sdkInt = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
        if (sdkInt >= 33) return true;
      } catch (_) {}
      PermissionStatus status = await Permission.photos.request();
      if (status.isDenied || status.isPermanentlyDenied) {
        status = await Permission.storage.request();
      }
      if (!status.isGranted && !status.isLimited) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context)!.photoPermissionRequired)),
          );
        }
        return false;
      }
      return true;
    }
    final status = await Permission.photos.request();
    if (!status.isGranted && !status.isLimited) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.photoPermissionRequired)),
        );
      }
      return false;
    }
    return true;
  }

  Future<void> _pickImage(int index, ImageSource source) async {
    // 권한 확인 (Android 13+는 시스템 사진 선택 도구를 사용하므로
    // 갤러리 접근 권한이 필요 없음 — Play 사진/동영상 권한 정책 준수)
    if (source == ImageSource.gallery) {
      if (!await _ensureGalleryAccess()) return;
    }

    final XFile? image = await _picker.pickImage(source: source);
    if (image != null) {
      String finalPath = image.path;
      
      // 카메라로 찍은 경우 전용 폴더로 복사하여 저장
      if (source == ImageSource.camera) {
        final missionDir = await _getMissionImagesDir();
        final fileName = 'mission_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final savedFile = await File(image.path).copy(path.join(missionDir.path, fileName));
        finalPath = savedFile.path;
        
        // 목록 갱신
        _loadExistingImages();
      }

      setState(() {
        _referenceImagePaths[index] = finalPath;
      });
    }
  }

  Future<void> _deleteSelectedImages() async {
    if (_selectedForDelete.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppLocalizations.of(context)!.deleteImage),
        content: Text(AppLocalizations.of(context)!.deleteSelectedImagesConfirm(_selectedForDelete.length)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppLocalizations.of(context)!.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: Text(AppLocalizations.of(context)!.delete),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      for (final path in _selectedForDelete) {
        try {
          final file = File(path);
          if (await file.exists()) {
            await file.delete();
          }
          
          // 현재 선택된 경로에서도 제거
          for (int i = 0; i < _referenceImagePaths.length; i++) {
            if (_referenceImagePaths[i] == path) {
              setState(() {
                _referenceImagePaths[i] = null;
              });
            }
          }
        } catch (e) {
          debugPrint('Error deleting file $path: $e');
        }
      }
      
      setState(() {
        _selectedForDelete.clear();
        _isDeleteMode = false;
      });
      _loadExistingImages();
    }
  }

  void _showImagePickerOptions(int index) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return DraggableScrollableSheet(
              initialChildSize: 0.5,
              minChildSize: 0.3,
              maxChildSize: 0.9,
              expand: false,
              builder: (context, scrollController) {
                final isDarkMode = Theme.of(context).brightness == Brightness.dark;
                return SingleChildScrollView(
                  controller: scrollController,
                  child: SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 8),
                        Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.grey[400],
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 16),
                        ListTile(
                          leading: Icon(Icons.camera_alt, color: isDarkMode ? Colors.white70 : Colors.black54),
                          title: Text(AppLocalizations.of(context)!.takePhoto, style: const TextStyle(fontWeight: FontWeight.bold)),
                          onTap: () {
                            Navigator.pop(context);
                            _pickImage(index, ImageSource.camera);
                          },
                        ),
                        ListTile(
                          leading: Icon(Icons.photo_library, color: isDarkMode ? Colors.white70 : Colors.black54),
                          title: Text(AppLocalizations.of(context)!.pickFromDevice, style: const TextStyle(fontWeight: FontWeight.bold)),
                          onTap: () {
                            Navigator.pop(context);
                            _pickImage(index, ImageSource.gallery);
                          },
                        ),
                        if (_existingImages.isNotEmpty) ...[
                          const Divider(),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  AppLocalizations.of(context)!.existingCapturedImages,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                ),
                                if (_isDeleteMode)
                                  Row(
                                    children: [
                                      TextButton(
                                        onPressed: () {
                                          setSheetState(() {
                                            _isDeleteMode = false;
                                            _selectedForDelete.clear();
                                          });
                                        },
                                        child: Text(AppLocalizations.of(context)!.cancel),
                                      ),
                                      const SizedBox(width: 8),
                                      ElevatedButton(
                                        onPressed: _selectedForDelete.isEmpty
                                            ? null
                                            : () async {
                                                await _deleteSelectedImages();
                                                setSheetState(() {});
                                              },
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.red,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(horizontal: 12),
                                        ),
                                        child: Text(AppLocalizations.of(context)!.deleteCount(_selectedForDelete.length)),
                                      ),
                                    ],
                                  )
                                else
                                  TextButton.icon(
                                    onPressed: () {
                                      setSheetState(() {
                                        _isDeleteMode = true;
                                      });
                                    },
                                    icon: const Icon(Icons.delete_outline, size: 18),
                                    label: Text(AppLocalizations.of(context)!.edit),
                                  ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16.0),
                            child: GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 5,
                                crossAxisSpacing: 6,
                                mainAxisSpacing: 6,
                                childAspectRatio: 1,
                              ),
                              itemCount: _existingImages.length,
                              itemBuilder: (context, imgIndex) {
                                final path = _existingImages[imgIndex];
                                final isSelected = _selectedForDelete.contains(path);
                                return GestureDetector(
                                  onTap: () {
                                    if (_isDeleteMode) {
                                      setSheetState(() {
                                        if (isSelected) {
                                          _selectedForDelete.remove(path);
                                        } else {
                                          _selectedForDelete.add(path);
                                        }
                                      });
                                    } else {
                                      setState(() {
                                        _referenceImagePaths[index] = path;
                                      });
                                      Navigator.pop(context);
                                    }
                                  },
                                  child: Stack(
                                    children: [
                                      Container(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(
                                            color: isSelected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : (isDarkMode ? Colors.white10 : Colors.grey[300]!),
                                            width: isSelected ? 2 : 1,
                                          ),
                                          image: DecorationImage(
                                            image: ResizeImage(FileImage(File(path)), width: 200, height: 200),
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                      ),
                                      if (_isDeleteMode)
                                        Positioned(
                                          top: 2,
                                          right: 2,
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: isSelected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : Colors.black45,
                                              shape: BoxShape.circle,
                                              border: Border.all(color: Colors.white, width: 1.5),
                                            ),
                                            child: Icon(
                                              isSelected ? Icons.check : Icons.close,
                                              size: 14,
                                              color: isSelected ? (isDarkMode ? Colors.black : Colors.white) : Colors.white,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: 30),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _clearReferenceImageAt(int index) {
    setState(() {
      _referenceImagePaths[index] = null;
      for (int i = index + 1; i < _referenceImagePaths.length; i++) {
        _referenceImagePaths[i] = null;
      }
    });
  }

  Widget _buildCameraMissionImageSlots() {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    
    Widget buildSlot(int index) {
      final path = _referenceImagePaths[index];
      return GestureDetector(
        onTap: () {
          if (index > 0 && _referenceImagePaths[index - 1] == null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(AppLocalizations.of(context)!.cameraMissionSequentialImageError)),
            );
            return;
          }
          _showImagePickerOptions(index);
        },
        onLongPress: path == null ? null : () => _clearReferenceImageAt(index),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 86,
              height: 86,
              decoration: BoxDecoration(
                color: isDarkMode ? Colors.black26 : Colors.grey[100],
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: isDarkMode ? Colors.white10 : Colors.grey[300]!),
                image: path == null
                    ? null
                    : DecorationImage(
                        image: FileImage(File(path)),
                        fit: BoxFit.cover,
                      ),
              ),
              child: path == null
                  ? Icon(Icons.add_a_photo_outlined, color: isDarkMode ? Colors.white70 : Colors.grey[700])
                  : null,
            ),
            const SizedBox(height: 8),
            Text(
              AppLocalizations.of(context)!.missionNumber(index + 1),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDarkMode ? Colors.white70 : Colors.black87,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            buildSlot(0),
            buildSlot(1),
            buildSlot(2),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          AppLocalizations.of(context)!.longPressToDelete,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: isDarkMode ? Colors.white54 : Colors.grey[600],
          ),
        ),
      ],
    );
  }

  Future<void> _pickBackground() async {
    final previousPlaybackEnabled = _gridVideoPlaybackEnabled.value;
    _gridVideoPlaybackEnabled.value = false;
    try {
      // 구버전 Android에서는 갤러리 접근 권한이 필요하다 (33+는 선택 도구 사용)
      if (!await _ensureGalleryAccess()) return;
      final XFile? image = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1440,
        maxHeight: 2560,
        imageQuality: 85,
      );
      if (image != null) {
        final bgDir = await _getBackgroundImagesDir();
        final fileName = 'bg_${DateTime.now().millisecondsSinceEpoch}${path.extension(image.path)}';
        final savedFile = await File(image.path).copy(path.join(bgDir.path, fileName));

        await _loadUserBackgrounds();

        if (!mounted) return;
        setState(() {
          _backgroundPath = savedFile.path;
        });
      }
    } finally {
      _gridVideoPlaybackEnabled.value = previousPlaybackEnabled;
    }
  }

  Future<void> _deleteUserBackground(String filePath, {VoidCallback? onDeleted}) async {
     try {
       final file = File(filePath);
       if (await file.exists()) {
         await file.delete();
       }

       if (_backgroundPath == filePath) {
        setState(() {
          _backgroundPath = 'assets/images/character/default.webp';
        });
      }
       
       await _loadUserBackgrounds();
       
       if (onDeleted != null) {
         onDeleted();
       }
       
       if (mounted) {
           ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(content: Text(AppLocalizations.of(context)!.backgroundDeleted)),
           );
         }
     } catch (e) {
       debugPrint('Error deleting user background: $e');
     }
   }

  void _showBackgroundPicker() {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    
    // 2. 기본 배경이 이미 _characterAssets에 포함되어 있으므로 별도 추가 로직 제거
    // final defaultBg = {'title': '기본 배경', 'image': 'assets/images/character/default.webp', 'color': 0xFFE0E0E0};
    // final characterAssetsCombined = [defaultBg, ..._characterAssets];
    
    // 하지만 _loadCategoryAssets에서 기본 배경이 정렬되지 않을 수 있으므로, 
    // 로드된 리스트에서 'default.webp'를 찾아 맨 앞으로 보내는 로직이 필요할 수 있음.
    // 여기서는 간단히 _characterAssets를 그대로 사용.
    // _loadCategoryAssets에서 default.webp 처리를 보강하는 것이 좋음.

    final l10n = AppLocalizations.of(context)!;
    final Map<String, List<Map<String, dynamic>>> categories = {
      l10n.categoryAnimal: _animalAssets,
      l10n.categoryIllustration: _illustrationAssets,
      l10n.categoryLandscape: _landscapeAssets,
      l10n.categoryCharacter: _characterAssets,
      l10n.categorySimple: [
        {'title': 'minimal_gray', 'image': 'color:0xFFF5F5F5', 'color': 0xFFF5F5F5},
        {'title': 'dark_mode', 'image': 'color:0xFF212121', 'color': 0xFF212121},
        {'title': 'soft_blue', 'image': 'color:0xFFE3F2FD', 'color': 0xFFE3F2FD},
        {'title': 'warm_beige', 'image': 'color:0xFFF5F5DC', 'color': 0xFFF5F5DC},
      ],
    };

    final tabKeys = [
      l10n.categoryAnimal,
      l10n.categoryIllustration,
      l10n.categoryLandscape,
      l10n.categoryCharacter,
      l10n.categorySimple
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return DefaultTabController(
              length: tabKeys.length,
              child: DraggableScrollableSheet(
                initialChildSize: 0.85,
                minChildSize: 0.5,
                maxChildSize: 0.95,
                builder: (_, scrollController) {
                  return Container(
                    decoration: BoxDecoration(
                      color: isDarkMode ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                    ),
                    child: Column(
                      children: [
                        const SizedBox(height: 8),
                        // 핸들바
                        Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: isDarkMode ? Colors.white24 : Colors.grey[300],
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 16),
                        
                        // 헤더 (제목 + 액션 버튼)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                l10n.alarmBackground,
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: isDarkMode ? Colors.white : Colors.black,
                                ),
                              ),
                              Row(
                            children: [
                              _buildHeaderActionButton(
                                icon: Icons.shuffle_rounded,
                                label: l10n.random,
                                onTap: () {
                                  final allPaths = [
                                    'random_background',
                                    ..._animalAssets.map((e) => e['image'] as String),
                                    ..._illustrationAssets.map((e) => e['image'] as String),
                                    ..._landscapeAssets.map((e) => e['image'] as String),
                                    ..._characterAssets.map((e) => e['image'] as String),
                                  ];
                                  _showBackgroundPreview('random_background', allPaths, setSheetState);
                                },
                              ),
                              const SizedBox(width: 12),
                              _buildHeaderActionButton(
                                icon: Icons.photo_library_rounded,
                                label: l10n.gallery,
                                onTap: () async {
                                  await _pickBackground();
                                  if (_backgroundPath != null) {
                                    _showBackgroundPreview(_backgroundPath!, _userBackgroundImages, setSheetState);
                                  }
                                },
                              ),
                            ],
                          ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        
                        // 탭바
                        TabBar(
                          isScrollable: true,
                          tabAlignment: TabAlignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                          labelColor: isDarkMode ? Colors.white : Colors.black,
                          unselectedLabelColor: isDarkMode ? Colors.white38 : Colors.grey,
                          labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15),
                          indicatorColor: isDarkMode ? Colors.white : Colors.black,
                          indicatorSize: TabBarIndicatorSize.label,
                          dividerColor: Colors.transparent,
                          tabs: tabKeys.map((key) => Tab(text: key)).toList(),
                        ),
                        const SizedBox(height: 16),

                        // 그리드 뷰
                        Expanded(
                          child: TabBarView(
                            children: tabKeys.map((key) {
                              return _buildImageGrid(
                                category: key,
                                items: categories[key]!,
                                scrollController: scrollController,
                                isDarkMode: isDarkMode,
                                setSheetState: setSheetState,
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHeaderActionButton({required IconData icon, required String label, required VoidCallback onTap}) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isDarkMode ? Colors.white10 : Colors.white,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 20, color: isDarkMode ? Colors.white : Colors.black87),
      ),
    );
  }

  Widget _buildImageGrid({
    required String category,
    required List<Map<String, dynamic>> items,
    required ScrollController scrollController,
    required bool isDarkMode,
    StateSetter? setSheetState,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final isSimple = category == l10n.categorySimple;
    final userColorsCount = isSimple ? _userColors.length : 0;
    // 심플: 1(피커) + 사용자 컬러 + 기본 아이템
    // 기타: 기본 아이템
    final itemCount = isSimple ? (1 + userColorsCount + items.length) : items.length;

    // 카루셀을 위한 전체 경로 목록 생성
    final List<String> carouselPaths = [];
    if (isSimple) {
      carouselPaths.addAll(_userColors.map((c) => 'color:$c'));
    }
    carouselPaths.addAll(items.map((e) => e['image'] as String));

    return GridView.builder(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
      cacheExtent: 0,
      addAutomaticKeepAlives: false,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 0.56,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        // 심플 카테고리의 첫 번째 아이템은 컬러 피커
        if (isSimple && index == 0) {
          return GestureDetector(
            onTap: () async {
              await _showColorPicker();
              if (setSheetState != null) {
                setSheetState(() {});
              }
            },
            child: Container(
              decoration: BoxDecoration(
                color: isDarkMode ? Colors.white10 : Colors.grey[100],
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDarkMode ? Colors.white10 : Colors.grey[300]!,
                  width: 1,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (isDarkMode ? Colors.white : Colors.black).withOpacity(0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.color_lens_rounded, color: isDarkMode ? Colors.white70 : Colors.black87, size: 28),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.selectSolidColor,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDarkMode ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        // 사용자 추가 단색 처리 (심플 카테고리인 경우)
        if (isSimple && index > 0 && index <= userColorsCount) {
          final colorValue = _userColors[index - 1];
          final color = Color(colorValue);
          final bgPath = 'color:$colorValue';
          final isSelected = _backgroundPath == bgPath;

          return GestureDetector(
            onTap: () {
              _showBackgroundPreview(bgPath, carouselPaths, setSheetState);
            },
            onLongPress: () async {
              // 삭제 확인 다이얼로그
              final result = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(l10n.deleteColor),
                  content: Text(l10n.deleteColorConfirm),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(l10n.cancel),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(l10n.delete, style: const TextStyle(color: Colors.red)),
                    ),
                  ],
                ),
              );

              if (result == true) {
                setState(() {
                  _userColors.removeAt(index - 1);
                  if (_backgroundPath == bgPath) {
                    _backgroundPath = 'assets/images/character/default.webp'; // 기본값으로 리셋
                  }
                });
                await _saveUserColors();
                if (setSheetState != null) {
                  setSheetState(() {});
                }
              }
            },
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: color,
                border: isSelected 
                                ? Border.all(color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F), width: 1.5) 
                                : Border.all(color: Colors.black12, width: 0.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          );
        }

        // 기본 아이템 처리
        final itemIndex = isSimple ? (index - 1 - userColorsCount) : index;
        final item = items[itemIndex];
        final isSelected = _backgroundPath == item['image'];
        
        final title = _getLocalizedTitle(context, item['title'] as String);
        final isDefaultBg = item['title'] == 'default' || item['title'] == '기본 배경';
        // isSimple is already defined in outer scope, removing shadowed variable
        // final isSimple = category == '심플'; 
        // 기본 배경과 심플(색상)만 이름 표시, 나머지는 숨김
        final showLabel = isSimple || isDefaultBg; 
        
        final imagePath = item['image'].toString();
        final isVideo = imagePath.toLowerCase().endsWith('.mp4') || imagePath.toLowerCase().endsWith('.webm');

        return GestureDetector(
          onTap: () {
            _showBackgroundPreview(item['image'] as String, carouselPaths, setSheetState);
          },
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20), // 라운드 증가
              color: Color(item['color'] as int),
              // border를 BoxDecoration에서 제거하고 Stack 상단에 배치하여 모서리 짤림 방지
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (isVideo)
                  VideoThumbnailWidget(
                    key: ValueKey(imagePath),
                    videoPath: imagePath,
                    autoplay: true,
                    loopDuration: const Duration(seconds: 4),
                    initDelay: Duration(milliseconds: 120 * (index % 6)),
                  )
                else if (imagePath.startsWith('assets/'))
                  Image.asset(
                    imagePath,
                    fit: BoxFit.cover,
                    cacheWidth: 300, // Optimize memory usage for thumbnails
                  ),

                if (showLabel)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: 50,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Colors.black.withOpacity(0.5),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),

                if (showLabel)
                  Positioned(
                    bottom: 12,
                    left: 10,
                    right: 10,
                    child: Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        shadows: [
                          Shadow(
                            offset: Offset(0, 1),
                            blurRadius: 2,
                            color: Colors.black45,
                          ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ),

                // 선택 테두리를 가장 상단에 배치하여 모서리 부분까지 완벽하게 표시
                if (isSelected)
                  IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F), width: 1.5),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }


  void _showBackgroundPreview(String initialPath, List<String> paths, StateSetter? setSheetState) {
    final isVideoInitial = initialPath.toLowerCase().endsWith('.mp4') || initialPath.toLowerCase().endsWith('.webm');
    if (isVideoInitial) _gridVideoPlaybackEnabled.value = false;

    int initialIndex = paths.indexOf(initialPath);
    if (initialIndex == -1) {
      paths = [initialPath];
      initialIndex = 0;
    }

    const int infiniteMultiplier = 1000;
    final int initialPage = (paths.length * (infiniteMultiplier ~/ 2)) + initialIndex;
    final currentPathNotifier = ValueNotifier<String>(initialPath);

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: false,
      backgroundColor: Colors.black,
      builder: (context) {
        return _BackgroundPreviewGallery(
          initialPath: initialPath,
          paths: paths,
          initialPage: initialPage,
          currentPathNotifier: currentPathNotifier,
          primaryColor: primaryColor,
          onBackgroundSelected: (path) {
            setState(() {
              _backgroundPath = path;
            });
            if (setSheetState != null) {
              setSheetState(() {});
            }
          },
        );
      },
    ).then((_) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      if (isVideoInitial) _gridVideoPlaybackEnabled.value = true;
      currentPathNotifier.dispose();
    });
  }

  void _showSnoozePicker() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    bool isIntervalExpanded = false;
    bool isCountExpanded = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            Widget buildOption(String label, int value, int currentValue, Function(int) onChanged) {
              final isSelected = value == currentValue;
              return InkWell(
                onTap: () => onChanged(value),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 21,
                        height: 21,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : (isDarkMode ? Colors.white24 : Colors.grey[400]!),
                            width: 1.5,
                          ),
                          color: isSelected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : Colors.transparent,
                        ),
                        child: isSelected
                            ? Center(
                                child: Container(
                                  width: 6.5,
                                  height: 6.5,
                                  decoration: BoxDecoration(
                                    color: isDarkMode ? Colors.black : Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                          color: isSelected 
                              ? (isDarkMode ? Colors.white : Colors.black)
                              : (isDarkMode ? Colors.white70 : Colors.black87),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }

            Widget buildSection({
              required String title,
              required String currentValueText,
              required List<Widget> children,
              required bool isExpanded,
              required VoidCallback onToggle,
            }) {
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: isDarkMode ? const Color(0xFF1C1C1E) : Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: isDarkMode ? [] : [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.03),
                      blurRadius: 15,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: isDarkMode ? Colors.white : Colors.black,
                          ),
                        ),
                        Text(
                          currentValueText,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ...children,
                    const SizedBox(height: 2),
                    const Divider(height: 1, thickness: 0.5),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: onToggle,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            isExpanded ? l10n.collapseOptions : l10n.expandOptions,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: isDarkMode ? Colors.white38 : Colors.grey[600],
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Icon(
                            isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                            size: 19,
                            color: isDarkMode ? Colors.white38 : Colors.grey[600],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }

            void updateSnooze(int interval, int count) {
              setModalState(() {
                setState(() {
                  _snoozeInterval = interval;
                  _maxSnoozeCount = count;
                  if (_snoozeInterval > 0 && _maxSnoozeCount > 0) {
                    _lastSnoozeInterval = _snoozeInterval;
                    _lastMaxSnoozeCount = _maxSnoozeCount;
                  }
                });
              });
            }

            final List<int> allIntervals = [1, 5, 10, 15, 20, 25, 30];
            final List<int> visibleIntervals = isIntervalExpanded 
                ? allIntervals 
                : allIntervals.where((i) => [1, 5, 10].contains(i) || i == _snoozeInterval).toSet().toList()..sort();

            final List<int> allCounts = [999, 1, 2, 3, 5, 10];
            final List<int> visibleCounts = isCountExpanded 
                ? allCounts 
                : [999, 3, 5, if (![999, 3, 5].contains(_maxSnoozeCount)) _maxSnoozeCount]..sort((a, b) {
                    if (a == 999) return -1;
                    if (b == 999) return 1;
                    return a.compareTo(b);
                  });

            return DraggableScrollableSheet(
              initialChildSize: 0.65,
              minChildSize: 0.5,
              maxChildSize: 0.95,
              builder: (_, scrollController) {
                final isSnoozeEnabled = _snoozeInterval > 0 && _maxSnoozeCount > 0;

                return Container(
                  decoration: BoxDecoration(
                    color: isDarkMode ? const Color(0xFF000000) : const Color(0xFFF2F2F7),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Column(
                      children: [
                        const SizedBox(height: 8),
                        Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: isDarkMode ? Colors.white24 : Colors.grey[300],
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: SingleChildScrollView(
                            controller: scrollController,
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                            child: Column(
                              children: [
                                // 마스터 토글 섹션
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: isDarkMode ? const Color(0xFF1C1C1E) : Colors.white,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        l10n.snoozeAlarm,
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w700,
                                          color: isDarkMode ? Colors.white : Colors.black,
                                        ),
                                      ),
                                      Switch.adaptive(
                                        value: isSnoozeEnabled,
                                        activeColor: primaryColor,
                                        onChanged: (val) {
                                          if (val) {
                                            updateSnooze(_lastSnoozeInterval, _lastMaxSnoozeCount);
                                          } else {
                                            updateSnooze(0, 0);
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 8),
                                
                                // 간격 및 횟수 섹션 (토글 상태에 따라 불투명도 조절)
                                AnimatedOpacity(
                                  duration: const Duration(milliseconds: 200),
                                  opacity: isSnoozeEnabled ? 1.0 : 0.5,
                                  child: IgnorePointer(
                                    ignoring: !isSnoozeEnabled,
                                    child: Column(
                                      children: [
                                        buildSection(
                                          title: l10n.interval,
                                          currentValueText: _snoozeInterval == 0 
                                              ? AppLocalizations.of(context)!.none 
                                              : AppLocalizations.of(context)!.minutesLater(_snoozeInterval.toString()),
                                          isExpanded: isIntervalExpanded,
                                          onToggle: () => setModalState(() => isIntervalExpanded = !isIntervalExpanded),
                                          children: visibleIntervals.map((min) => buildOption(
                                            AppLocalizations.of(context)!.minutesLater(min.toString()),
                                            min,
                                            _snoozeInterval,
                                            (val) => updateSnooze(val, _maxSnoozeCount),
                                          )).toList(),
                                        ),
                                        const SizedBox(height: 8),
                                        buildSection(
                                          title: l10n.maxSnoozeCount,
                                          currentValueText: _maxSnoozeCount == 0 
                                              ? AppLocalizations.of(context)!.none 
                                              : (_maxSnoozeCount == 999 ? l10n.unlimited : AppLocalizations.of(context)!.timesCount(_maxSnoozeCount.toString())),
                                          isExpanded: isCountExpanded,
                                          onToggle: () => setModalState(() => isCountExpanded = !isCountExpanded),
                                          children: visibleCounts.map((count) => buildOption(
                                            count == 999 ? l10n.unlimited : AppLocalizations.of(context)!.timesCount(count.toString()),
                                            count,
                                            _maxSnoozeCount,
                                            (val) => updateSnooze(_snoozeInterval, val),
                                          )).toList(),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _showColorPicker() async {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final List<Color> colors = [
      const Color(0xFFFFD54F), // Yellow
      const Color(0xFFFFB347), // Orange
      const Color(0xFFFFC1CC), // Pastel Pink
      const Color(0xFF77DD77), // Pastel Green
      const Color(0xFFB39EB5), // Pastel Purple
      const Color(0xFFAEC6CF), // Pastel Blue
      Colors.grey,
      Colors.white,
      Colors.black,
    ];

    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Container(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                  Text(AppLocalizations.of(context)!.selectSolidColor, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                const SizedBox(height: 20),
                SizedBox(
                  height: 100,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: colors.length,
                    separatorBuilder: (context, index) => const SizedBox(width: 15),
                    itemBuilder: (context, index) {
                      final color = colors[index];
                      return GestureDetector(
                        onTap: () async {
                          setState(() {
                            // 현재 선택된 색상으로 배경 설정
                            _backgroundPath = 'color:${color.value}';
                            
                            // 사용자 색상 목록에 추가 (중복 방지)
                            if (!_userColors.contains(color.value)) {
                              _userColors.insert(0, color.value);
                            } else {
                              // 이미 있으면 맨 앞으로 이동
                              _userColors.remove(color.value);
                              _userColors.insert(0, color.value);
                            }
                          });
                          
                          // 저장
                          await _saveUserColors();

                          // itemBuilder 의 context 이므로 State.mounted 가 아니라
                          // context.mounted 로 확인해야 한다.
                          if (!context.mounted) return;
                          Navigator.pop(context);
                        },
                        child: Column(
                          children: [
                            Container(
                              width: 60,
                              height: 60,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isDarkMode ? Colors.white24 : Colors.grey[300]!,
                                  width: 2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSpecialOption(IconData icon, String label, VoidCallback onTap) {
    final l10n = AppLocalizations.of(context)!;
    return GestureDetector(
      onTap: () {
        Navigator.pop(context);
        onTap();
      },
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: Colors.grey[200],
              shape: BoxShape.circle,
              border: Border.all(color: Colors.grey[300]!),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: Colors.grey[700], size: label == l10n.random ? 20 : 24),
                if (label == l10n.random)
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey[700],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssetOption(String assetPath, String label) {
    return GestureDetector(
      onTap: () {
        Navigator.pop(context);
        setState(() {
          _backgroundPath = assetPath;
        });
      },
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: _backgroundPath == assetPath ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : Colors.transparent,
                width: 1.2,
              ),
              image: DecorationImage(
                image: ResizeImage(AssetImage(assetPath), width: 200, height: 200),
                fit: BoxFit.cover,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserFileOption(String filePath, {VoidCallback? onDeleted}) {
    return Column(
      children: [
        Stack(
          children: [
            GestureDetector(
              onTap: () {
                Navigator.pop(context);
                setState(() {
                  _backgroundPath = filePath;
                });
              },
              child: Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  image: DecorationImage(
                    image: ResizeImage(FileImage(File(filePath)), width: 200, height: 200),
                    fit: BoxFit.cover,
                  ),
                  border: Border.all(
                    color: _backgroundPath == filePath ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : Colors.transparent,
                    width: 1.2,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              child: GestureDetector(
                onTap: () => _deleteUserBackground(filePath, onDeleted: onDeleted),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                    color: Colors.red,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close, size: 12, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildColorOption(Color color) {
    final isSelected = _backgroundPath == 'color:${color.value}';
    return GestureDetector(
      onTap: () {
        Navigator.pop(context);
        setState(() {
          _backgroundPath = 'color:${color.value}';
        });
      },
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: isSelected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : Colors.transparent,
                width: 1.2,
              ),
            ),
          ),
          const SizedBox(height: 4),
          const Text('', style: TextStyle(fontSize: 10)), // 빈 텍스트로 높이 맞춤
        ],
      ),
    );
  }

  String _getRemainingTimeText() {
    final now = DateTime.now();
    
    // Create base target time with today's date and selected hour/minute
    DateTime targetTime = DateTime(
      now.year,
      now.month,
      now.day,
      _selectedTime.hour,
      _selectedTime.minute,
      0, 0,
    );

    // Initial check for non-repeating alarms: if time passed today, move to tomorrow
    if (targetTime.isBefore(now)) {
      // 1분 이내의 과거는 오늘로 간주하는 grace period 적용
      final diff = now.difference(targetTime);
      if (diff.inMinutes >= 1) {
        targetTime = targetTime.add(const Duration(days: 1));
      } else {
        debugPrint('[AddAlarm] Non-repeating time is within 1 minute grace period. Keeping today.');
      }
    }

    // Handle repeating days if any are selected
    if (_repeatDays.any((d) => d)) {
      int currentWeekdayIndex = now.weekday - 1; // 0=Mon, ..., 6=Sun
      
      // If today's alarm time has passed, we must start checking from tomorrow
      int startOffset = 0;
      final todayTarget = DateTime(now.year, now.month, now.day, _selectedTime.hour, _selectedTime.minute, 0, 0);
      if (todayTarget.isBefore(now)) {
        // 1분 이내의 과거는 오늘로 간주하는 grace period 적용
        final diff = now.difference(todayTarget);
        if (diff.inMinutes >= 1) {
          startOffset = 1;
        }
      }

      for (int i = 0; i < 7; i++) {
        final checkIndex = (currentWeekdayIndex + startOffset + i) % 7;
        if (_repeatDays[checkIndex]) {
          // Duration(days:) 덧셈은 DST 전환일 벽시계 시간을 ±1시간 밀게 한다.
          targetTime = DateTime(
            now.year,
            now.month,
            now.day + startOffset + i,
            _selectedTime.hour,
            _selectedTime.minute,
          );
          break;
        }
      }
    }

    final difference = targetTime.difference(now);
    
    if (difference.isNegative || difference.inSeconds <= 0) {
      return AppLocalizations.of(context)!.ringingNow;
    }

    if (difference.inSeconds < 60) {
      return AppLocalizations.of(context)!.lessThanAMinuteRemaining;
    }

    // Round up to the nearest minute for display
    final totalMinutes = (difference.inSeconds / 60).ceil();
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;

    if (hours > 0) {
      return AppLocalizations.of(context)!.hoursMinutesRemaining(hours.toString(), minutes.toString());
    } else {
      return AppLocalizations.of(context)!.minutesRemaining(minutes.toString());
    }
  }

  Widget _buildSettingSection({required String title, required Widget child, Widget? trailing}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      decoration: BoxDecoration(
        color: isDarkMode ? const Color(0xFF2C2C2E) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDarkMode ? 0.4 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F),
                    letterSpacing: -0.5,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion(
      value: (isDarkMode ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: isDarkMode ? const Color(0xFF1C1C1E) : const Color(0xFFF8F9FA),
        appBar: AppBar(
          title: Text(
            AppLocalizations.of(context)!.wakeUpAlarm,
            style: TextStyle(color: isDarkMode ? Colors.white : Colors.black),
          ),
          centerTitle: true,
          backgroundColor: Colors.transparent,
          elevation: 0,
          systemOverlayStyle: isDarkMode ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
          leading: IconButton(
            icon: Icon(Icons.close, color: isDarkMode ? Colors.white : Colors.black),
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
            if (widget.alarm != null)
              IconButton(
                icon: Icon(Icons.delete_outline, color: isDarkMode ? Colors.white60 : Colors.black45),
                onPressed: _confirmDelete,
              ),
          ],
        ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 10),
                _buildSettingSection(
                  title: AppLocalizations.of(context)!.setTime,
                  child: Column(
                    children: [
                      Center(
                        child: Text(
                          _getRemainingTimeText(),
                          style: TextStyle(
                            color: isDarkMode ? Colors.white70 : Colors.black54,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildCustomTimePicker(),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // 반복 및 요일 설정
                _buildSettingSection(
                  title: _getSelectedDaysSummary(),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        AppLocalizations.of(context)!.repeatDaily, 
                        style: TextStyle(
                          fontSize: 13, 
                          fontWeight: FontWeight.w600,
                          color: isDarkMode ? Colors.white60 : Colors.black45,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Transform.scale(
                        scale: 0.7,
                        child: CupertinoSwitch(
                          value: _repeatDays.every((day) => day),
                          activeColor: primaryColor,
                          onChanged: (bool value) {
                            setState(() {
                              for (int i = 0; i < _repeatDays.length; i++) {
                                _repeatDays[i] = value;
                              }
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  child: _buildDaySelector(),
                ),
                const SizedBox(height: 12),

                // 기상 미션 통합 섹션
                _buildSettingSection(
                  title: AppLocalizations.of(context)!.wakeUpMission,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildMissionSelector(),
                      
                      // 카메라 미션 이미지 슬롯
                      if (_isCameraMission) ...[
                        const SizedBox(height: 12),
                        _buildCameraMissionImageSlots(),
                      ],

                      // 수학 미션 설정
                      if (_selectedMission == MissionType.math) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(height: 1, thickness: 0.5),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            AppLocalizations.of(context)!.difficulty,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: isDarkMode ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                        _buildMathDifficultySelector(),
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(height: 1, thickness: 0.5),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            AppLocalizations.of(context)!.problemCount,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: isDarkMode ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                        _buildMathProblemCountSelector(),
                      ],

                      // 흔들기 미션 설정
                      if (_selectedMission == MissionType.shake) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(height: 1, thickness: 0.5),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            AppLocalizations.of(context)!.shakeCount,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: isDarkMode ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                        _buildShakeCountSelector(),
                      ],

                      // 숫자 순서 미션 설정
                      if (_selectedMission == MissionType.numberOrder) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(height: 1, thickness: 0.5),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            AppLocalizations.of(context)!.problemCount,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: isDarkMode ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                        _buildMathProblemCountSelector(),
                      ],

                      // 숨은 버튼 찾기 미션 설정
                      if (_selectedMission == MissionType.hiddenButton) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(height: 1, thickness: 0.5),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            AppLocalizations.of(context)!.difficulty,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: isDarkMode ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                        _buildMathDifficultySelector(),
                      ],

                      // 탭 스프린트 미션 설정
                      if (_selectedMission == MissionType.tapSprint) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(height: 1, thickness: 0.5),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            AppLocalizations.of(context)!.countLabel,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: isDarkMode ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                        _buildTapSprintCountSelector(),
                      ],

                      // 좌우 미션 설정
                      if (_selectedMission == MissionType.leftRight) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(height: 1, thickness: 0.5),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            AppLocalizations.of(context)!.problemCount,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: isDarkMode ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                        _buildLeftRightCountSelector(),
                      ],

                      // 걷기 미션 설정
                      if (_selectedMission == MissionType.walk) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(height: 1, thickness: 0.5),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            AppLocalizations.of(context)!.walkStepCount,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: isDarkMode ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                        _buildWalkStepCountSelector(),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                
                // 알람 소리 및 진동 통합 섹션
                _buildSettingSection(
                  title: "${AppLocalizations.of(context)!.alarmSound} & ${AppLocalizations.of(context)!.vibration}",
                  child: Column(
                    children: [
                      // 소리 설정 행
                      Row(
                        children: [
                          Icon(Icons.music_note, size: 20, color: isDarkMode ? Colors.white70 : Colors.black54),
                          const SizedBox(width: 10),
                          Expanded(
                            child: InkWell(
                              onTap: _isSoundEnabled ? _showRingtonePicker : null,
                              child: Opacity(
                                opacity: _isSoundEnabled ? 1.0 : 0.5,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _getPayloadTitle(_ringtonePath, isRingtone: true),
                                        style: TextStyle(
                                          fontSize: 14, 
                                          fontWeight: FontWeight.w600,
                                          color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right, size: 18, color: Colors.grey),
                                    const SizedBox(width: 4),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Transform.scale(
                            scale: 0.75,
                            child: Switch(
                              value: _isSoundEnabled,
                              activeColor: primaryColor,
                              onChanged: (val) {
                      setState(() => _isSoundEnabled = val);
                    },
                  ),
                          ),
                        ],
                      ),
                      if (_isSoundEnabled) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(Icons.volume_down, size: 16, color: Colors.grey),
                            Expanded(
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 1.0,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                                ),
                                child: Slider(
                                  value: _volume,
                                  activeColor: primaryColor,
                                  inactiveColor: primaryColor.withOpacity(0.1),
                                  onChanged: (val) {
                                    setState(() => _volume = val);
                                    // 실시간 볼륨 반영
                                    if (_playingPreviewPath != null) {
                                      if (_playingPreviewPath == 'default') {
                                        FlutterRingtonePlayer().playAlarm(volume: _volume, looping: true);
                                      } else {
                                        _audioPlayer.setVolume(_volume);
                                      }
                                    }
                                  },
                                  onChangeEnd: (val) {
                                    // 슬라이더 조작이 끝났을 때 재생 중이 아니면 미리듣기 시작
                                    if (_playingPreviewPath == null) {
                                      _playPreviewSound(_ringtonePath);
                                    }
                                  },
                                ),
                              ),
                            ),
                            const Icon(Icons.volume_up, size: 16, color: Colors.grey),
                          ],
                        ),
                      ],
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Divider(height: 1, thickness: 0.5),
                      ),
                      // 진동 설정 행
                      Row(
                        children: [
                          Icon(Icons.vibration, size: 20, color: isDarkMode ? Colors.white70 : Colors.black54),
                          const SizedBox(width: 10),
                          Expanded(
                            child: InkWell(
                              onTap: _isVibrationEnabled ? _showVibrationPicker : null,
                              child: Opacity(
                                opacity: _isVibrationEnabled ? 1.0 : 0.5,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _getPayloadTitle(_vibrationPattern, isRingtone: false),
                                        style: TextStyle(
                                          fontSize: 14, 
                                          fontWeight: FontWeight.w600,
                                          color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right, size: 18, color: Colors.grey),
                                    const SizedBox(width: 4),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Transform.scale(
                            scale: 0.75,
                            child: Switch(
                              value: _isVibrationEnabled,
                              activeColor: primaryColor,
                              onChanged: (val) {
                                setState(() => _isVibrationEnabled = val);
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // 레이블 및 배경화면
                _buildSettingSection(
            title: AppLocalizations.of(context)!.customStyle,
            child: Column(
                    children: [
                      TextField(
                        controller: _labelController,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F),
                        ),
                        decoration: InputDecoration(
                          labelText: AppLocalizations.of(context)!.alarmName,
                          labelStyle: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: isDarkMode ? Colors.grey[400] : Colors.grey[700],
                          ),
                          hintText: AppLocalizations.of(context)!.enterAlarmName,
                          hintStyle: TextStyle(
                            fontSize: 15,
                            color: isDarkMode ? Colors.white24 : Colors.grey[400],
                          ),
                          filled: true,
                          fillColor: isDarkMode ? Colors.black26 : Colors.grey[50],
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(15),
                            borderSide: BorderSide(color: isDarkMode ? Colors.white10 : Colors.grey[300]!),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(15),
                            borderSide: BorderSide(color: isDarkMode ? Colors.white10 : Colors.grey[300]!),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(15),
                            borderSide: BorderSide(color: isDarkMode ? Colors.white70 : Colors.black87, width: 1.5),
                          ),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          isDense: true,
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Divider(height: 1, thickness: 0.5),
                      ),
                      InkWell(
                        onTap: _showBackgroundPicker,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Icon(Icons.wallpaper, size: 22, color: isDarkMode ? Colors.white70 : Colors.black54),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  AppLocalizations.of(context)!.selectAlarmBackground,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F),
                                  ),
                                ),
                              ),
                              Container(
                                width: 45,
                                height: 80,
                                alignment: Alignment.center,
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  color: (_backgroundPath == null || _backgroundPath == 'random_background')
                                      ? (isDarkMode ? Colors.white10 : Colors.grey[200])
                                      : (_backgroundPath!.startsWith('color:') ? Color(int.parse(_backgroundPath!.split(':')[1])) : Colors.transparent),
                                  image: (_backgroundPath != null && !_backgroundPath!.startsWith('color:') && _backgroundPath != 'random_background' && !(_backgroundPath!.toLowerCase().endsWith('.mp4') || _backgroundPath!.toLowerCase().endsWith('.webm')))
                                      ? (_backgroundPath!.startsWith('assets/')
                                          ? DecorationImage(image: ResizeImage(AssetImage(_backgroundPath!), width: 300, height: 500), fit: BoxFit.cover)
                                          : DecorationImage(image: ResizeImage(FileImage(File(_backgroundPath!)), width: 300, height: 500), fit: BoxFit.cover))
                                      : null,
                                  border: Border.all(
                                    color: isDarkMode ? Colors.white24 : Colors.grey[400]!,
                                    width: 1.5,
                                  ),
                                ),
                                child: _backgroundPath == 'random_background'
                                    ? Icon(Icons.shuffle, size: 24, color: isDarkMode ? Colors.white70 : Colors.grey[600])
                                    : (_backgroundPath != null && (_backgroundPath!.toLowerCase().endsWith('.mp4') || _backgroundPath!.toLowerCase().endsWith('.webm')))
                                        ? VideoThumbnailWidget(videoPath: _backgroundPath!, fit: BoxFit.cover)
                                        : (_backgroundPath == null)
                                            ? Icon(Icons.wallpaper, size: 24, color: isDarkMode ? Colors.white30 : Colors.grey[400])
                                            : null,
                              ),
                              const SizedBox(width: 8),
                              const Icon(Icons.chevron_right, size: 20, color: Colors.grey),
                            ],
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Divider(height: 1, thickness: 0.5),
                      ),
                      InkWell(
                        onTap: _showSnoozePicker,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Icon(Icons.access_time_rounded, size: 22, color: isDarkMode ? Colors.white70 : Colors.black54),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  AppLocalizations.of(context)!.alarmSnooze,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F),
                                  ),
                                ),
                              ),
                              Text(
                                (_snoozeInterval > 0 && _maxSnoozeCount > 0)
                                  ? (_maxSnoozeCount == 999 
                                        ? AppLocalizations.of(context)!.snoozeInfoUnlimited(_snoozeInterval.toString())
                                        : AppLocalizations.of(context)!.snoozeInfo(_snoozeInterval.toString(), _maxSnoozeCount.toString()))
                                    : AppLocalizations.of(context)!.none,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: isDarkMode ? Colors.white70 : Colors.black54,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(Icons.chevron_right, size: 20, color: Colors.grey),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                const ListAdWidget(
                  margin: EdgeInsets.symmetric(horizontal: 0, vertical: 8),
                ),
                const SizedBox(height: 24), // Bottom padding
              ],
            ),
          ),
        ),
        
        // 하단 저장 버튼
        SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
              child: SizedBox(
                width: double.infinity,
                height: 58,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveAlarm,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryColor,
                    foregroundColor: primaryColor.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                    elevation: 4,
                    shadowColor: primaryColor.withOpacity(0.3),
                  ),
                  child: _isSaving
                      ? SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            color: primaryColor.computeLuminance() > 0.5 ? Colors.black : Colors.white, 
                            strokeWidth: 2,
                          ),
                        )
                      : Text(
                          AppLocalizations.of(context)!.save, 
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, letterSpacing: -0.5),
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

  Widget _buildCustomTimePicker() {
    // 12-hour format logic
    int hour = _selectedTime.hour;
    final isPm = hour >= 12;
    // Use the variable to avoid the lint warning
    if (isPm) hour -= 12;
    if (hour > 12) hour -= 12;
    if (hour == 0) hour = 12;
    
    const double itemExtent = 54.0;
    
    return SizedBox(
      height: 180,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Unified Selection Overlay
          Center(
            child: Container(
              width: 320, // Increased width slightly
              height: itemExtent,
              decoration: BoxDecoration(
                color: Colors.grey.withOpacity(0.2),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // AM/PM (Korean Style First with Emojis)
              SizedBox(
                width: 110,
                child: CupertinoPicker(
                  itemExtent: itemExtent,
                  selectionOverlay: const SizedBox(),
                  useMagnifier: true,
                  magnification: 1.3,
                  scrollController: _ampmController,
                  onSelectedItemChanged: (index) {
                    final newIsPm = index == 1;
                    int currentHour = _selectedTime.hour;
                    final isCurrentlyPm = currentHour >= 12;
                    
                    if (isCurrentlyPm != newIsPm) {
                       if (newIsPm) {
                         currentHour += 12;
                       } else {
                         currentHour -= 12;
                       }
                       setState(() {
                          _selectedTime = DateTime(
                            _selectedTime.year,
                            _selectedTime.month,
                            _selectedTime.day,
                            currentHour,
                            _selectedTime.minute,
                            0, 0,
                          );
                       });
                    }
                  },
                  children: [
                        Center(child: Text('☀️ ${AppLocalizations.of(context)!.am}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                        Center(child: Text('🌙 ${AppLocalizations.of(context)!.pm}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                      ],
                ),
              ),

              // Hour
              SizedBox(
                width: 80,
                child: CupertinoPicker(
                  looping: true,
                  itemExtent: itemExtent,
                  selectionOverlay: const SizedBox(),
                  useMagnifier: true,
                  magnification: 1.3,
                  scrollController: _hourController,
                  onSelectedItemChanged: (index) {
                    // looping 휠은 selectedItem이 0~11을 벗어날 수 있어 모듈로 필수
                    // (raw 그대로 쓰면 DateTime이 정규화되며 ±시간 오차 발생)
                    int newHour = (index % 12) + 1;
                    final isPm = _selectedTime.hour >= 12;
                    
                    if (isPm) {
                      if (newHour != 12) newHour += 12;
                    } else {
                      if (newHour == 12) newHour = 0;
                    }
                    setState(() {
                      _selectedTime = DateTime(
                        _selectedTime.year,
                        _selectedTime.month,
                        _selectedTime.day,
                        newHour,
                        _selectedTime.minute,
                        0, 0,
                      );
                    });
                  },
                  children: List.generate(12, (index) => Center(
                    child: Text(
                      (index + 1).toString().padLeft(2, '0'),
                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                    ),
                  )),
                ),
              ),
              
              // Colon separator
              const SizedBox(
                width: 20,
                child: Center(
                child: Text(":", style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, height: 1.1)),
              ),
              ),
              
              // Minute
              SizedBox(
                width: 80,
                child: CupertinoPicker(
                  looping: true,
                  itemExtent: itemExtent,
                  selectionOverlay: const SizedBox(),
                  useMagnifier: true,
                  magnification: 1.3,
                  scrollController: _minuteController,
                  onSelectedItemChanged: (index) {
                    // final oldMinute = _selectedTime.minute;
                    // looping 휠 raw 인덱스 정규화 (raw=-10 → 50, 그렇지 않으면 분이 음수가 돼 -1시간 오차)
                    final newMinute = index % 60;
                    int newHour = _selectedTime.hour;

                    /* 연동 방지: 분이 00 또는 59를 넘어가도 시/오전/오후가 변하지 않도록 주석 처리
                    // Calculate delta to determine direction (shortest path)
                    final delta = newMinute - oldMinute;
                    
                    if (delta > 30 || delta < -30) {
                      if (delta > 30) {
                        // Wrapped backward (e.g. 0 -> 59)
                        newHour--;
                      } else {
                        // Wrapped forward (e.g. 59 -> 0)
                        newHour++;
                      }
                      
                      // Handle hour wrapping and AM/PM controller sync
                      if (newHour < 0) newHour = 23;
                      if (newHour > 23) newHour = 0;
                      
                      // Update Hour and AM/PM controllers UI
                      int displayHour = newHour;
                      final isPm = displayHour >= 12;
                      if (displayHour > 12) displayHour -= 12;
                      if (displayHour == 0) displayHour = 12;
                      
                      _hourController.animateToItem(displayHour - 1, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
                      _ampmController.animateToItem(isPm ? 1 : 0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
                    }
                    */
                    
                    setState(() {
                      _selectedTime = DateTime(
                        _selectedTime.year,
                        _selectedTime.month,
                        _selectedTime.day,
                        newHour,
                        newMinute,
                        0, 0,
                      );
                    });
                  },
                  children: List.generate(60, (index) => Center(
                    child: Text(
                      index.toString().padLeft(2, '0'),
                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                    ),
                  )),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _getSelectedDaysSummary() {
    final l10n = AppLocalizations.of(context)!;
    final List<String> selectedNames = [];
    final days = [
      l10n.dayMon,
      l10n.dayTue,
      l10n.dayWed,
      l10n.dayThu,
      l10n.dayFri,
      l10n.daySat,
      l10n.daySun,
    ];
    
    for (int i = 0; i < 7; i++) {
      if (_repeatDays[i]) {
        selectedNames.add(days[i]);
      }
    }
    
    if (selectedNames.length == 7) return l10n.repeatDaily;
    if (selectedNames.isEmpty) return AppLocalizations.of(context)!.none;
    
    return selectedNames.join(", ");
  }

  Widget _buildDaySelector() {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final l10n = AppLocalizations.of(context)!;
    final days = [
      l10n.daySun,
      l10n.dayMon,
      l10n.dayTue,
      l10n.dayWed,
      l10n.dayThu,
      l10n.dayFri,
      l10n.daySat,
    ];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List.generate(7, (index) {
        final modelIndex = (index + 6) % 7;
        final isSelected = _repeatDays[modelIndex];
        return GestureDetector(
          onTap: () {
            setState(() {
              _repeatDays[modelIndex] = !isSelected;
            });
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected 
                  ? primaryColor.withOpacity(isDarkMode ? 0.2 : 0.1)
                  : (isDarkMode ? Colors.white.withOpacity(0.05) : Colors.grey[50]),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected 
                    ? primaryColor
                    : (isDarkMode ? Colors.white10 : Colors.grey[200]!),
                width: 1.0,
              ),
            ),
            child: Text(
              days[index],
              style: TextStyle(
                color: isSelected 
                    ? primaryColor
                    : (index == 0 
                        ? Colors.redAccent.withOpacity(isDarkMode ? 0.5 : 0.7) // 일요일 (미선택 시 은은하게)
                        : (index == 6 
                            ? Colors.blueAccent.withOpacity(isDarkMode ? 0.5 : 0.7) // 토요일 (미선택 시 은은하게)
                            : (isDarkMode ? Colors.grey[400] : const Color(0xFF1D1D1F)))),
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                fontSize: 13,
                letterSpacing: -0.5,
              ),
            ),
          ),
        );
      }),
    );
  }

  IconData _getMissionIcon(MissionType type) {
    switch (type) {
      case MissionType.math: return Icons.calculate_outlined;
      case MissionType.shake: return Icons.vibration;
      case MissionType.fortune: return Icons.auto_awesome_outlined;
      case MissionType.walk: return Icons.directions_walk;
      case MissionType.faceDetection: return Icons.face_retouching_natural;
      case MissionType.tapSprint: return Icons.touch_app;
      case MissionType.hiddenButton: return Icons.visibility;
      case MissionType.numberOrder: return Icons.filter_9_plus;
      case MissionType.leftRight: return Icons.compare_arrows;
      case MissionType.none: return Icons.not_interested;
      default: return Icons.alarm;
    }
  }

  Widget _buildMissionSelector() {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    
    return InkWell(
      onTap: _showMissionPicker,
      borderRadius: BorderRadius.circular(15),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isDarkMode ? Colors.black26 : Colors.grey[50],
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: isDarkMode ? Colors.white10 : Colors.grey[300]!,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Text(
                    AppLocalizations.of(context)!.mission,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isDarkMode ? Colors.grey[400] : Colors.grey[700],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _getMissionTitle(_selectedMission),
                      style: TextStyle(
                        fontSize: 15,
                        color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F),
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 20, color: Colors.grey),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (!_isCameraMission)
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: primaryColor.withOpacity(0.12),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: _selectedMission == MissionType.fortuneCatch
                      ? ClipOval(
                          child: Image.asset(
                            'assets/icon/fortuni1_trans.webp',
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => Icon(Icons.face, color: primaryColor, size: 20),
                          ),
                        )
                      : Icon(
                          _getMissionIcon(_selectedMission),
                          color: primaryColor,
                          size: 20,
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMathDifficultySelector() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    Widget buildItem(MathDifficulty value, String label, String detail) {
      final selected = _mathDifficulty == value;
      final bg = selected
          ? (isDarkMode ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.05))
          : (isDarkMode ? Colors.black26 : Colors.grey[50]);
      final border = selected ? (isDarkMode ? Colors.white70 : Colors.black87) : (isDarkMode ? Colors.white10 : Colors.grey[200]!);

      return Expanded(
        child: GestureDetector(
          onTap: () {
            setState(() => _mathDifficulty = value);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Center(
              child: Text(
                "$label($detail)",
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: selected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : (isDarkMode ? Colors.white70 : Colors.black54),
                  letterSpacing: -0.5,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        buildItem(MathDifficulty.easy, l10n.difficultyEasy, '3'),
        const SizedBox(width: 10),
        buildItem(MathDifficulty.normal, l10n.difficultyNormal, '4'),
        const SizedBox(width: 10),
        buildItem(MathDifficulty.hard, l10n.difficultyHard, '5'),
      ],
    );
  }

  Widget _buildMathProblemCountSelector() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    Widget buildItem(int value, String label) {
      final selected = _mathProblemCount == value;
      final bg = selected
          ? (isDarkMode ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.05))
          : (isDarkMode ? Colors.black26 : Colors.grey[50]);
      final border = selected ? (isDarkMode ? Colors.white70 : Colors.black87) : (isDarkMode ? Colors.white10 : Colors.grey[200]!);

      return Expanded(
        child: GestureDetector(
          onTap: () {
            setState(() => _mathProblemCount = value);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: selected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : (isDarkMode ? Colors.white70 : Colors.black54),
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        buildItem(3, l10n.problemsCount(3)),
        const SizedBox(width: 10),
        buildItem(5, l10n.problemsCount(5)),
        const SizedBox(width: 10),
        buildItem(7, l10n.problemsCount(7)),
      ],
    );
  }

  Widget _buildShakeCountSelector() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    Widget buildItem(int value, String label) {
      final selected = _shakeCount == value;
      final bg = selected
          ? (isDarkMode ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.05))
          : (isDarkMode ? Colors.black26 : Colors.grey[50]);
      final border = selected ? (isDarkMode ? Colors.white70 : Colors.black87) : (isDarkMode ? Colors.white10 : Colors.grey[200]!);

      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _shakeCount = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.vibration,
                  size: 18,
                  color: selected ? (isDarkMode ? Colors.white : Colors.black) : (isDarkMode ? Colors.white70 : Colors.grey[600]),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: selected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : (isDarkMode ? Colors.white70 : Colors.black54),
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        buildItem(20, l10n.shakeTimes(20)),
        const SizedBox(width: 10),
        buildItem(50, l10n.shakeTimes(50)),
        const SizedBox(width: 10),
        buildItem(100, l10n.shakeTimes(100)),
      ],
    );
  }

  Widget _buildLeftRightCountSelector() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    Widget buildItem(int value, String label) {
      final selected = _leftRightStreak == value;
      final bg = selected
          ? (isDarkMode ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.05))
          : (isDarkMode ? Colors.black26 : Colors.grey[50]);
      final border = selected ? (isDarkMode ? Colors.white70 : Colors.black87) : (isDarkMode ? Colors.white10 : Colors.grey[200]!);

      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _leftRightStreak = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.compare_arrows,
                  size: 18,
                  color: selected ? (isDarkMode ? Colors.white : Colors.black) : (isDarkMode ? Colors.white70 : Colors.grey[600]),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: selected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : (isDarkMode ? Colors.white70 : Colors.black54),
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        buildItem(5, l10n.shakeTimes(5)),
        const SizedBox(width: 10),
        buildItem(10, l10n.shakeTimes(10)),
        const SizedBox(width: 10),
        buildItem(15, l10n.shakeTimes(15)),
      ],
    );
  }

  Widget _buildTapSprintCountSelector() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    Widget buildItem(int value, String label) {
      final selected = _tapSprintGoal == value;
      final bg = selected
          ? (isDarkMode ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.05))
          : (isDarkMode ? Colors.black26 : Colors.grey[50]);
      final border = selected ? (isDarkMode ? Colors.white70 : Colors.black87) : (isDarkMode ? Colors.white10 : Colors.grey[200]!);

      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _tapSprintGoal = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.touch_app,
                  size: 18,
                  color: selected ? (isDarkMode ? Colors.white : Colors.black) : (isDarkMode ? Colors.white70 : Colors.grey[600]),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: selected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : (isDarkMode ? Colors.white70 : Colors.black54),
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        buildItem(20, l10n.tapTimes(20)),
        const SizedBox(width: 10),
        buildItem(50, l10n.tapTimes(50)),
        const SizedBox(width: 10),
        buildItem(100, l10n.tapTimes(100)),
      ],
    );
  }

  Widget _buildWalkStepCountSelector() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    Widget buildItem(int value, String label) {
      final selected = _walkStepCount == value;
      final bg = selected
          ? (isDarkMode ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.05))
          : (isDarkMode ? Colors.black26 : Colors.grey[50]);
      final border = selected ? (isDarkMode ? Colors.white70 : Colors.black87) : (isDarkMode ? Colors.white10 : Colors.grey[200]!);

      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _walkStepCount = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.directions_walk,
                  size: 18,
                  color: selected ? (isDarkMode ? Colors.white : Colors.black) : (isDarkMode ? Colors.white70 : Colors.grey[600]),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: selected ? (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)) : (isDarkMode ? Colors.white70 : Colors.black54),
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        buildItem(10, l10n.walkSteps(10)),
        const SizedBox(width: 10),
        buildItem(20, l10n.walkSteps(20)),
        const SizedBox(width: 10),
        buildItem(30, l10n.walkSteps(30)),
      ],
    );
  }

  void _showMissionPicker() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => SafeArea(
        child: Container(
          height: MediaQuery.of(context).size.height * 0.7,
          decoration: BoxDecoration(
            color: isDarkMode ? const Color(0xFF1C1C1E) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[400],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  AppLocalizations.of(context)!.selectMissionTitle,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDarkMode ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _buildMissionPickerItem(l10n.none, l10n.missionNoDescription, MissionType.none, Icons.alarm_off),
                    _buildMissionPickerItem(l10n.missionMath, l10n.missionMathDescription, MissionType.math, Icons.calculate),
                    _buildMissionPickerItem(l10n.missionFortuneCatch, l10n.missionFortuneCatchDescription, MissionType.fortuneCatch, Icons.face),
                    _buildMissionPickerItem(l10n.missionFortune, l10n.missionFortuneDescription, MissionType.fortune, Icons.auto_awesome),
                    _buildMissionPickerItem(l10n.missionFaceReading, l10n.missionFaceDescription, MissionType.faceDetection, Icons.face_retouching_natural),
                    _buildMissionPickerItem(l10n.missionSnap, l10n.missionCameraDescription, MissionType.cameraOther, Icons.camera_alt),
                    _buildMissionPickerItem(l10n.missionWalk, l10n.missionWalkDescription, MissionType.walk, Icons.directions_walk),
                    _buildMissionPickerItem(l10n.missionShake, l10n.missionShakeDescription, MissionType.shake, Icons.vibration),
                    _buildMissionPickerItem(l10n.missionNumberOrder, l10n.missionNumberOrderDescription, MissionType.numberOrder, Icons.filter_9_plus),
                    _buildMissionPickerItem(l10n.missionHiddenButton, l10n.missionHiddenButtonDescription, MissionType.hiddenButton, Icons.visibility),
                    _buildMissionPickerItem(l10n.missionTapSprint, l10n.missionTapSprintDescriptionShort, MissionType.tapSprint, Icons.touch_app),
                    _buildMissionPickerItem(l10n.missionLeftRight, l10n.missionLeftRightDescriptionShort, MissionType.leftRight, Icons.bolt),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMissionPickerItem(String title, String description, MissionType type, IconData fallbackIcon) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    bool isSelected = false;
    if (type == MissionType.none) {
      isSelected = _selectedMission == MissionType.none;
    } else if (type == MissionType.cameraOther) {
      isSelected = [MissionType.cameraSink, MissionType.cameraRefrigerator, MissionType.cameraFace, MissionType.cameraOther, MissionType.cameraScale].contains(_selectedMission);
    } else {
      isSelected = _selectedMission == type;
    }

    // 미션별 아이콘 최적화 (컬러풀한 스타일)
    Widget missionIcon;
    
    switch (type) {
      case MissionType.none:
        missionIcon = Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.blueGrey[50],
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.not_interested, color: Colors.blueGrey, size: 22),
        );
        break;
      case MissionType.math:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.blue, Color(0xFF60A5FA)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.calculate, color: Colors.white, size: 22),
        );
        break;
      case MissionType.walk:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.green, Color(0xFF4ADE80)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.directions_walk, color: Colors.white, size: 22),
        );
        break;
      case MissionType.shake:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.amber, Color(0xFFFBBF24)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.vibration, color: Colors.white, size: 22),
        );
        break;
      case MissionType.fortune:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.purple, Color(0xFFA855F7)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.auto_awesome, color: Colors.white, size: 22),
        );
        break;
      case MissionType.cameraOther:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.teal, Color(0xFF2DD4BF)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.camera_alt, color: Colors.white, size: 22),
        );
        break;
      case MissionType.faceDetection:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.pink, Color(0xFFF472B6)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.face_retouching_natural, color: Colors.white, size: 22),
        );
        break;
      case MissionType.fortuneCatch:
        missionIcon = Container(
          decoration: BoxDecoration(
            border: Border.all(color: Colors.blueAccent.withOpacity(0.3), width: 1),
            shape: BoxShape.circle,
          ),
          child: ClipOval(
            child: Image.asset(
              'assets/icon/fortuni1_trans.webp',
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => const Icon(Icons.face, color: Colors.blueAccent, size: 24),
            ),
          ),
        );
        break;
      case MissionType.numberOrder:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.indigo, Color(0xFF818CF8)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.filter_9_plus, color: Colors.white, size: 22),
        );
        break;
      case MissionType.hiddenButton:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.blueGrey, Color(0xFF94A3B8)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.visibility, color: Colors.white, size: 22),
        );
        break;
      case MissionType.tapSprint:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.cyan, Color(0xFF22D3EE)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.touch_app, color: Colors.white, size: 22),
        );
        break;
      case MissionType.leftRight:
        missionIcon = Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.deepPurple, Color(0xFF8B5CF6)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.compare_arrows, color: Colors.white, size: 22),
        );
        break;
      default:
        missionIcon = Icon(fallbackIcon, color: isDarkMode ? Colors.white70 : Colors.black54, size: 24);
    }

    return GestureDetector(
      onTap: () {
        setState(() {
          _selectedMission = type;
        });
        Navigator.pop(context);
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected 
              ? (isDarkMode ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.05))
              : (isDarkMode ? Colors.white.withValues(alpha: 0.05) : Colors.grey[100]),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? (isDarkMode ? Colors.white70 : Colors.black87) : Colors.transparent,
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: isDarkMode ? Colors.black26 : Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  if (!isDarkMode)
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                ],
              ),
              child: Center(child: missionIcon),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: isDarkMode ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDarkMode ? Colors.grey[400] : Colors.grey[600],
                    ),
                  ),
                ],
              ),
            ),
            if (isSelected)
              Icon(Icons.check_circle, color: isDarkMode ? Colors.white : const Color(0xFF1D1D1F), size: 20),
          ],
        ),
      ),
    );
  }

  String _getMissionTitle(MissionType type) {
    final l10n = AppLocalizations.of(context)!;
    switch (type) {
      case MissionType.none: return l10n.none;
      case MissionType.cameraSink:
      case MissionType.cameraRefrigerator:
      case MissionType.cameraFace:
      case MissionType.cameraScale:
      case MissionType.cameraOther: return l10n.missionSnap;
      case MissionType.math: return l10n.missionMath;
      case MissionType.walk: return l10n.missionWalk;
      case MissionType.fortune: return l10n.missionFortune;
      case MissionType.shake: return l10n.missionShake;
      case MissionType.fortuneCatch: return l10n.missionFortuneCatch;
      case MissionType.numberOrder: return l10n.missionNumberOrder;
      case MissionType.hiddenButton: return l10n.missionHiddenButton;
      case MissionType.tapSprint: return l10n.missionTapSprint;
      case MissionType.leftRight: return l10n.missionLeftRight;
      case MissionType.faceDetection: return l10n.missionFaceReading;
      default: return l10n.mission;
    }
  }

  String _getPayloadTitle(String key, {required bool isRingtone}) {
    final l10n = AppLocalizations.of(context)!;
    if (isRingtone) {
      switch (key) {
        case 'default': return l10n.defaultRingtone;
        case 'alarm_sound': return l10n.classicAlarm;
        case 'morning': return l10n.digitalAlarm;
        case 'birds': return l10n.birdsSound;
        case 'waves': return l10n.wavesSound;
        case 'cuckoo_cuckoo_clock': return l10n.cuckooClock;
        case 'discreet': return l10n.calmAlarm;
        case 'door_knock': return l10n.doorKnock;
        case 'early_sunrise': return l10n.earlySunrise;
        case 'good_morning': return l10n.goodMorningSound;
        case 'in_a_hurry': return l10n.inAHurry;
        case 'loving_you': return l10n.lovingYou;
        case 'siren_air_raid': return l10n.sirenSound;
        case 'swinging': return l10n.swingingSound;
        case 'telephone_busy_signal': return l10n.telephoneBusy;
      }

      if (key.contains('/')) {
        final filename = key.split('/').last;
        return filename.replaceAll('_', ' ');
      }

      // Check for ringtone keys with extensions or in specific format
      final cleanKey = key.split('.').first;
      switch (cleanKey) {
        case 'alarm_sound': return l10n.classicAlarm;
        case 'cuckoo_cuckoo_clock': return l10n.cuckooClock;
        case 'discreet': return l10n.calmAlarm;
        case 'early_sunrise': return l10n.earlySunrise;
        case 'loving_you': return l10n.lovingYou;
        case 'swinging': return l10n.swingingSound;
      }
      
      return l10n.defaultRingtone;
    } else {
      switch (key) {
        case 'default': return l10n.defaultVibration;
        case 'short': return l10n.shortVibration;
        case 'long': return l10n.longVibration;
        case 'heartbeat': return l10n.heartbeatVibration;
        case 'sos': return l10n.sosVibration;
        case 'quick': return l10n.quickVibration;
        default: return l10n.defaultVibration;
      }
    }
  }

  void _playPreviewSound(String path, {bool forcePlay = false}) async {
    // 1. 이미 같은 소리가 재생 중이면 중지 (사용자가 다시 눌렀을 때) - 슬라이더에서 호출된 경우 무시
    if (_playingPreviewPath == path && !forcePlay) {
      _stopPreview();
      return;
    }

    // 2. 기존 재생 중인 소리 및 타이머 모두 정지 (같은 소리인 경우 forcePlay면 정지하지 않고 계속 진행 가능하지만, 
    // 여기서는 일관성을 위해 일단 정지 후 다시 시작하거나 볼륨만 조절하는 식으로 처리 가능)
    // 하지만 forcePlay인 경우 이미 볼륨 조절 로직이 onChanged에 있으므로, 
    // 여기서는 아예 재생을 시작하는 용도로만 사용됨.
    if (_playingPreviewPath != path) {
      await _stopPreview();
    }
    
    setState(() {
      _playingPreviewPath = path;
    });
    _ringtoneModalSetState?.call(() {});
    
    // 3. 소리 재생
    try {
      if (path == 'default') {
        await FlutterRingtonePlayer().playAlarm(volume: _volume, looping: true);
      } else {
        String ext = 'ogg';
        await _audioPlayer.setSource(AssetSource('sounds/$path.$ext'));
        await _audioPlayer.setVolume(_volume);
        await _audioPlayer.setReleaseMode(ReleaseMode.loop); // 루프 설정
        await _audioPlayer.resume();
      }
    } catch (e) {
      debugPrint('Error playing preview: $e');
      _stopPreview();
      return;
    }

    // 4. 최대 20초 후 자동 정지 타이머 시작
    _previewTimer?.cancel(); // 기존 타이머 취소
    _previewTimer = Timer(const Duration(seconds: 20), () {
      if (mounted && _playingPreviewPath == path) {
        _stopPreview();
      }
    });
  }

  Future<void> _stopPreview() async {
    _previewTimer?.cancel();
    _previewTimer = null;
    
    await _audioPlayer.stop();
    await FlutterRingtonePlayer().stop();
    
    if (mounted) {
      setState(() {
        _playingPreviewPath = null;
      });
      _ringtoneModalSetState?.call(() {});
    }
  }

  void _playPreviewVibration(String pattern) async {
    if (await Vibration.hasVibrator() == true) {
      Vibration.cancel();
      switch (pattern) {
        case 'short':
          Vibration.vibrate(pattern: [0, 500, 200, 500]);
          break;
        case 'long':
          Vibration.vibrate(pattern: [0, 1000, 500, 1000]);
          break;
        case 'heartbeat':
          Vibration.vibrate(pattern: [0, 200, 100, 200]);
          break;
        case 'sos':
          Vibration.vibrate(pattern: [0, 200, 100, 200, 100, 200, 500, 500, 200, 500, 200, 500, 500, 200, 100, 200, 100, 200]);
          break;
        case 'quick':
          Vibration.vibrate(pattern: [0, 100, 50, 100, 50, 100]);
          break;
        default:
          Vibration.vibrate();
          break;
      }
    }
  }

  void _showRingtonePicker() async {
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: RingtoneSelectScreen(
          initialRingtonePath: _ringtonePath,
        ),
      ),
    );

    if (result != null && result['path'] != null && mounted) {
      setState(() {
        _ringtonePath = result['path'];
      });
    }
  }

  void _showVibrationPicker() {
    final l10n = AppLocalizations.of(context)!;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = ref.watch(themeProvider).primaryColor;
    String tempVibrationPattern = _vibrationPattern;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: isDarkMode ? const Color(0xFF1E1E1E) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SafeArea(
            bottom: false,
            child: StatefulBuilder(
              builder: (BuildContext context, StateSetter setModalState) {
                final vibrations = [
                  {'title': l10n.defaultVibration, 'value': 'default'},
                  {'title': l10n.shortVibration, 'value': 'short'},
                  {'title': l10n.longVibration, 'value': 'long'},
                  {'title': l10n.heartbeatVibration, 'value': 'heartbeat'},
                  {'title': l10n.sosVibration, 'value': 'sos'},
                  {'title': l10n.quickVibration, 'value': 'quick'},
                ];

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 상단 핸들바 및 타이틀 영역
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            l10n.selectVibration,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: isDarkMode ? Colors.white : Colors.black,
                            ),
                          ),
                          // 닫기 버튼
                          GestureDetector(
                            onTap: () {
                              Vibration.cancel();
                              Navigator.pop(context);
                            },
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: isDarkMode ? Colors.black45 : Colors.grey[200],
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.close,
                                size: 20,
                                color: isDarkMode ? Colors.white : Colors.black54,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 진동 리스트
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: vibrations.length,
                        separatorBuilder: (context, index) => Divider(
                          height: 1,
                          indent: 20,
                          endIndent: 20,
                          color: isDarkMode ? Colors.white10 : Colors.grey[100],
                        ),
                        itemBuilder: (context, index) {
                          final vib = vibrations[index];
                          final value = vib['value']!;
                          final title = vib['title']!;
                          final isSelected = tempVibrationPattern == value;

                          return Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () {
                                setModalState(() {
                                  tempVibrationPattern = value;
                                });
                                _playPreviewVibration(value);
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 11),
                                child: Row(
                                  children: [
                                    // 진동 아이콘 (벨소리 화면의 재생 아이콘과 위치 동일)
                                    GestureDetector(
                                      onTap: () {
                                        _playPreviewVibration(value);
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.all(6),
                                        decoration: BoxDecoration(
                                          color: Colors.transparent,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: isDarkMode ? Colors.white24 : Colors.grey[300]!,
                                            width: 1.2,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.vibration,
                                          color: isDarkMode ? Colors.grey : Colors.grey[600],
                                          size: 18,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    
                                    // 진동 이름
                                    Expanded(
                                      child: Text(
                                        title,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                                          color: isSelected ? primaryColor : (isDarkMode ? Colors.white : const Color(0xFF1D1D1F)),
                                        ),
                                      ),
                                    ),

                                    // 선택 표시
                                    if (isSelected)
                                      Icon(Icons.check_circle, color: primaryColor, size: 24)
                                    else
                                      const SizedBox(width: 24),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),

                    // 하단 선택 완료 버튼
                    Padding(
                      padding: EdgeInsets.fromLTRB(20, 10, 20, MediaQuery.of(context).padding.bottom + 10),
                      child: SizedBox(
                        width: double.infinity,
                        height: 56,
                        child: ElevatedButton(
                          onPressed: () {
                            Vibration.cancel();
                            setState(() {
                              _vibrationPattern = tempVibrationPattern;
                            });
                            Navigator.pop(context);
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: primaryColor,
                            foregroundColor: primaryColor.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: Text(
                            l10n.selectionComplete,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    ).whenComplete(() {
      Vibration.cancel();
    });
  }

  Future<void> _saveAlarm() async {
    // 연타/중복 호출 가드 (ms ID 충돌로 같은 알람이 2개 생기는 것 방지)
    // 반드시 첫 await 이전에 true로 만들어야 한다.
    // 이전 구현은 권한 요청 구간(플랫폼 채널 왕복 수회, 수백 ms)이 끝난 뒤에야
    // _isSaving을 true로 바꿔서, 그 구간 동안 버튼이 살아있었고
    // 연타하면 서로 다른 Uuid().v4() 를 가진 알람이 2개 생성·예약되었다.
    if (_isSaving) return;
    setState(() => _isSaving = true);

    final l10n = AppLocalizations.of(context)!;
    // [P0-2] 첫 알람 저장을 권한 관문 4개로 막지 않는다.
    // - 저장 전에 묻는 것은 알람이 울리는 데 꼭 필요한 "알림" 하나뿐이다.
    // - "정확한 알람"은 시스템 권한 화면으로 이동하는데, 저장을 누른 순간에
    //   앱 밖으로 튕겨 나가면 첫 알람을 완성하지 못하고 이탈한다.
    //   그래서 저장이 끝난 뒤(실패 시 안내 단계에서) 한 번만 요청한다.
    // - "다른 앱 위에 표시"·배터리 최적화는 저장 후 비차단 안내에서만 언급한다.
    bool exactAlarmGranted = true;
    bool notificationGranted = true;
    if (Platform.isAndroid) {
      exactAlarmGranted = (await Permission.scheduleExactAlarm.status).isGranted;
    }

    if (await Permission.notification.isDenied) {
      await Permission.notification.request();
    }
    notificationGranted = (await Permission.notification.status).isGranted;

    final String exactLabel = exactAlarmGranted ? 'granted' : 'denied';
    final String notifLabel = notificationGranted ? 'granted' : 'denied';
    final String permissionState =
        (Platform.isAndroid ? 'exact=$exactLabel;' : '') + 'notif=$notifLabel';

    // 이 기기의 첫 알람인지 (퍼널 분석용)
    final bool wasFirstAlarm = ref.read(alarmListProvider).isEmpty;

    // 미션 선택 시 이미지 확인 (카메라 미션인 경우에만)
    final isCameraMission = _selectedMission == MissionType.cameraSink ||
        _selectedMission == MissionType.cameraRefrigerator ||
        _selectedMission == MissionType.cameraFace ||
        _selectedMission == MissionType.cameraOther ||
        _selectedMission == MissionType.cameraScale;

    if (isCameraMission) {
       // 첫 번째 이미지는 필수
       if (_referenceImagePaths[0] == null) {
           if (!mounted) return;
           ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(content: Text(l10n.cameraMissionFirstImageError)),
           );
           setState(() => _isSaving = false);
           return;
       }
       // 중간에 빈 이미지가 있으면 안됨 (순서대로 채워야 함)
       if (_referenceImagePaths[0] != null && _referenceImagePaths[2] != null && _referenceImagePaths[1] == null) {
           if (!mounted) return;
           ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(content: Text(l10n.cameraMissionSequentialImageError)),
           );
           setState(() => _isSaving = false);
           return;
       }
    }

    if (!mounted) return;

    try {
      _updateSelectedTimeFromControllers();
      debugPrint('[AddAlarmScreen] Saving alarm. ringtonePath=$_ringtonePath, vibrationPattern=$_vibrationPattern');
      final now = DateTime.now();
      DateTime alarmTime = DateTime(
        now.year,
        now.month,
        now.day,
        _selectedTime.hour,
        _selectedTime.minute,
        0, // seconds
        0, // milliseconds
      );

      if (_repeatDays.any((d) => d)) {
        // 반복 요일이 있는 경우: 가장 가까운 활성화된 요일 찾기
        int dayOffset = 0;
        while (true) {
          // Duration(days:) 덧셈은 DST 전환일 벽시계 시간을 ±1시간 밀게 한다.
          final checkDate = DateTime(
            now.year,
            now.month,
            now.day + dayOffset,
            _selectedTime.hour,
            _selectedTime.minute,
          );
          // checkDate.weekday: 1(Mon)..7(Sun) -> index: 0..6
          final weekdayIndex = checkDate.weekday - 1;
          
          if (_repeatDays[weekdayIndex]) {
            // 해당 요일이 활성화됨
            // 만약 '오늘'인데 이미 시간이 지났거나 현재 시간이라면(또는 1분 이내 과거라면) 다음 주 해당 요일로 넘김
            // AlarmSchedulerService에서 과거 시간(특히 1분 이내)은 거부하므로 안전하게 처리
            if (dayOffset == 0 && checkDate.isBefore(now)) {
              dayOffset++;
              continue;
            }
            // 찾음
            alarmTime = checkDate;
            break;
          }
          dayOffset++;
          if (dayOffset > 8) break; // 안전장치
        }
      } else {
        // 반복 없음: 과거면 내일로. 단, 90초 이내의 과거는 사용자가 '지금'을
        // 의도한 것이므로 내일이 아니라 2분 뒤로 (스케줄러 과거 가드와 정합).
        final pastSeconds = now.difference(alarmTime).inSeconds;
        if (pastSeconds > 0 && pastSeconds <= 90) {
          alarmTime = now.add(const Duration(minutes: 2));
          debugPrint('[AddAlarm] Near-past one-time. Firing in 2 minutes: $alarmTime');
        } else if (alarmTime.isBefore(now)) {
          alarmTime = alarmTime.add(const Duration(days: 1));
          debugPrint('[AddAlarm] Time is past or current. Moving to tomorrow: $alarmTime');
        }
      }

      int finalShakeCount = _shakeCount;
      if (_selectedMission == MissionType.leftRight) {
        finalShakeCount = _leftRightStreak;
      } else if (_selectedMission == MissionType.tapSprint) {
        finalShakeCount = _tapSprintGoal;
      }

      // 편집 시 비활성 미션의 파라미터는 기존값을 유지한다.
      // (shake/leftRight/tapSprint가 shakeCount 한 컬럼을 공유하므로,
      //  다른 미션으로 저장할 때마다 상대 값이 초기화되던 문제 방지)
      final prevAlarm = widget.alarm;
      int savedShakeCount = finalShakeCount;
      int savedWalkStepCount = _walkStepCount;
      int savedMathProblemCount = _mathProblemCount;
      MathDifficulty savedMathDifficulty = _mathDifficulty;
      if (prevAlarm != null) {
        final usesShakeColumn = _selectedMission == MissionType.shake ||
            _selectedMission == MissionType.leftRight ||
            _selectedMission == MissionType.tapSprint;
        if (!usesShakeColumn) savedShakeCount = prevAlarm.shakeCount;
        if (_selectedMission != MissionType.walk) {
          savedWalkStepCount = prevAlarm.walkStepCount;
        }
        if (_selectedMission != MissionType.math &&
            _selectedMission != MissionType.numberOrder) {
          savedMathProblemCount = prevAlarm.mathProblemCount;
        }
        if (_selectedMission != MissionType.math &&
            _selectedMission != MissionType.hiddenButton) {
          savedMathDifficulty = prevAlarm.mathDifficulty;
        }
      }

      final alarm = AlarmModel(
        id: prevAlarm?.id ?? const Uuid().v4(),
        time: alarmTime,
        // [사용자 요청] 꺼 둔 알람이라도 시간/미션 등을 수정하고 저장하면 켜진 상태로 저장한다.
        // 이 화면에는 활성/비활성 토글이 없어서, 예전에는 꺼진 알람을 고쳐도 꺼진 채로 남아
        // "시간을 고쳤는데 안 울린다"가 됐다. 저장 = 켜기로 통일하고, 아래에서 바로 예약한다.
        // (예약에 실패하면 기존과 동일하게 '꺼진 상태로 저장 + 권한 안내'로 떨어진다)
        isEnabled: true,
        missionType: _selectedMission,
        label: _labelController.text,
        referenceImagePaths: _referenceImagePaths.whereType<String>().toList(),
        repeatDays: _repeatDays,
        isVibrationEnabled: _isVibrationEnabled,
        isSoundEnabled: _isSoundEnabled,
        volume: _volume,
        ringtonePath: _ringtonePath,
        vibrationPattern: _vibrationPattern,
        isGradualVolume: _isGradualVolume,
        backgroundPath: _backgroundPath,
        snoozeInterval: _snoozeInterval,
        maxSnoozeCount: _maxSnoozeCount,
        mathDifficulty: savedMathDifficulty,
        mathProblemCount: savedMathProblemCount,
        shakeCount: savedShakeCount,
        walkStepCount: savedWalkStepCount,
        // 편집 시 기존 진행 상태 유지 (매번 0으로 리셋되면 스누즈 카운트 꼬임)
        remainingSnoozeCount: prevAlarm?.remainingSnoozeCount ?? _maxSnoozeCount,
      );
      
      debugPrint('[AddAlarmScreen] Created alarm model: ID=${alarm.id}, Ringtone=${alarm.ringtonePath}');


      bool scheduled = true;
      if (alarm.isEnabled) {
        try {
          scheduled = await AlarmSchedulerService.scheduleAlarm(alarm);
        } catch (e) {
          scheduled = false;
          debugPrint('Error scheduling alarm: $e');
        }
      }

      // [이탈 개선] 스케줄에 실패해도(대표적으로 "정확한 알람"·알림 권한 거절)
      // 사용자가 방금 만든 알람을 버리지 않는다.
      // - 울리지 않는 '켜진' 알람(유령 알람)이 되지 않도록 꺼진 상태로 저장한다.
      // - 안내 다이얼로그는 한 번만 띄우고, 권한을 허용하면 그 자리에서 자동으로 켠다.
      // - 어떤 경우에도 화면을 닫아, 설정이 알람 목록에 남게 한다.
      if (!scheduled) {
        if (Platform.isAndroid && !exactAlarmGranted) {
          AnalyticsService.alarmPermissionDenied(
            permission: 'schedule_exact_alarm',
            stage: 'save',
          );
        }
        if (!notificationGranted) {
          AnalyticsService.alarmPermissionDenied(
            permission: 'notifications',
            stage: 'save',
          );
        }

        final AlarmModel disabledAlarm = alarm.copyWith(isEnabled: false);
        bool persisted = false;
        try {
          if (prevAlarm != null) {
            await ref.read(alarmListProvider.notifier).updateAlarm(disabledAlarm);
          } else {
            await ref.read(alarmListProvider.notifier).addAlarm(disabledAlarm);
            final prefs = await SharedPreferences.getInstance();
            await prefs.setBool('first_run_completed', true);
          }
          persisted = true;
        } catch (e) {
          debugPrint('[AddAlarmScreen] Failed to persist disabled alarm: $e');
        }

        AnalyticsService.alarmSaved(
          isFirst: wasFirstAlarm,
          missionType: _selectedMission.name,
          scheduled: false,
          permissionState: permissionState,
        );

        bool enabledNow = false;
        if (Platform.isAndroid && !exactAlarmGranted && mounted) {
          final wantsFix = await _showPermissionGuideDialog(
            title: l10n.permissionRequired,
            description: l10n.exactAlarmFailMessage,
            icon: Icons.timer_outlined,
            requestFunc: () => Permission.scheduleExactAlarm.request(),
          );
          // '확인'을 눌러 설정 화면에 다녀온 경우, 실제 허용 여부를 다시 확인하고
          // 허용됐으면 저장해 둔 알람을 바로 켜 준다.
          if (wantsFix && mounted) {
            final grantedNow =
                (await Permission.scheduleExactAlarm.status).isGranted;
            if (grantedNow) {
              try {
                enabledNow = await AlarmSchedulerService.scheduleAlarm(
                  disabledAlarm.copyWith(isEnabled: true),
                );
              } catch (e) {
                debugPrint('[AddAlarmScreen] Retry schedule failed: $e');
              }
              if (enabledNow) {
                await ref.read(alarmListProvider.notifier).updateAlarm(
                      disabledAlarm.copyWith(isEnabled: true),
                    );
              }
            }
          }
        } else if (Platform.isAndroid && exactAlarmGranted && mounted) {
          // 정확한 알람 권한은 있는데도 예약에 실패한 예외 상황:
          // 배터리 최적화·다른 앱 위에 표시 안내가 도움이 되므로 한 번만 보여준다.
          try {
            if ((await Permission.ignoreBatteryOptimizations.status).isDenied) {
              if (!mounted) return;
              await _showBatteryOptimizationFullScreenGuide();
            } else if ((await Permission.systemAlertWindow.status).isDenied) {
              if (!mounted) return;
              await _showOverlayPermissionFullScreenGuide();
            }
          } catch (e) {
            debugPrint('[AddAlarmScreen] Permission guide failed: $e');
          }
        }

        if (!mounted) return;
        await _stopPreview(); // 저장 시 미리듣기 종료
        if (!mounted) return;

        // 화면이 pop된 뒤에도 스낵바가 보이도록 전역 messenger를 먼저 잡아둔다.
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              persisted
                  ? (enabledNow ? l10n.alarmSaved : l10n.alarmSavedButDisabled)
                  : l10n.alarmSaveError,
            ),
            duration: const Duration(seconds: 6),
            action: enabledNow
                ? null
                : SnackBarAction(
                    label: l10n.openSettings,
                    onPressed: () => openAppSettings(),
                  ),
          ),
        );

        if (persisted) {
          // 꺼진 상태라도 저장은 끝났다. 화면을 닫아 설정이 목록에 남게 한다.
          Navigator.pop(context, true);
        } else if (mounted) {
          setState(() => _isSaving = false);
        }
        return;
      }

      if (widget.alarm != null) {
        final notifier = ref.read(alarmListProvider.notifier);
        await notifier.updateAlarm(alarm);
      } else {
        final notifier = ref.read(alarmListProvider.notifier);
        await notifier.addAlarm(alarm);
        
        // 첫 알람 추가 성공 시 첫 실행 완료 플래그 저장
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('first_run_completed', true);
      }

      AnalyticsService.alarmSaved(
        isFirst: wasFirstAlarm,
        missionType: _selectedMission.name,
        scheduled: true,
        permissionState: permissionState,
      );

      if (!mounted) return;
      await _stopPreview(); // 저장 시 미리듣기 종료
      if (!mounted) return;
      // 저장은 이미 끝났으니, 부족한 보조 권한은 비차단 스낵바로 안내한다.
      _showPostSavePermissionHints(l10n);
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.errorOccurred(e.toString()))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  /// 저장 성공 후 부족한 보조 권한을 비차단 스낵바로 안내한다.
  /// (저장을 막지 않으면서, 알람이 말없이 실패하지 않도록 설정 경로를 알려준다)
  void _showPostSavePermissionHints(AppLocalizations l10n) {
    if (!Platform.isAndroid || !mounted) return;

    // 화면이 pop된 뒤에도 스낵바가 보이도록, 전역 ScaffoldMessenger를
    // await 이전에 잡아둔다. (이 화면이 사라져도 messenger는 살아 있음)
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    Future<void> checkAndHint() async {
      String? message;
      try {
        if (await Permission.notification.isDenied) {
          message = l10n.notificationPermissionDescription;
        } else if (await Permission.scheduleExactAlarm.isDenied) {
          message = l10n.exactAlarmPermissionDesc;
        } else if (await Permission.systemAlertWindow.isDenied) {
          message = l10n.overlayPermissionDesc;
        } else if (await Permission.ignoreBatteryOptimizations.isDenied) {
          message = l10n.batteryOptimizationSubtitle.replaceAll('\n', ' ');
        }
      } catch (e) {
        debugPrint('[AddAlarmScreen] Permission hint check failed: $e');
      }

      if (message == null) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: l10n.openSettings,
            onPressed: () => openAppSettings(),
          ),
        ),
      );
    }

    checkAndHint();
  }

  Future<void> _confirmDelete() async {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF2C2C2C) : Colors.white,
        title: Text(
          l10n.delete,
          style: TextStyle(color: isDark ? Colors.white : Colors.black87),
        ),
        content: Text(
          l10n.deleteConfirmMessage(_labelController.text.trim().isEmpty ? l10n.noTitle : _labelController.text.trim()),
          style: TextStyle(color: isDark ? Colors.white70 : Colors.black54),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel, style: const TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              l10n.delete,
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF1D1D1F), 
                fontWeight: FontWeight.w800,
                fontSize: 14,
                letterSpacing: -0.5,
              ),
            ),
          ),
        ],
      ),
    );

    if (result == true && widget.alarm != null) {
       setState(() => _isSaving = true);
       try {
         // 1. 알람 스케줄링 취소
         await AlarmSchedulerService.cancelAlarm(widget.alarm!);
         
         // 2. 알람 리스트 프로바이더에서 삭제 (Hive 삭제 포함)
         await ref.read(alarmListProvider.notifier).deleteAlarm(widget.alarm!);
         
         if (mounted) {
           Navigator.pop(context);
         }
       } catch (e) {
          debugPrint('Error deleting alarm: $e');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(l10n.errorOccurred(e.toString()))),
            );
          }
        } finally {
         if (mounted) {
           setState(() => _isSaving = false);
         }
       }
     }
   }

  /// 배터리 최적화 제외 안내 (풀스크린).
  /// 닫을 수 있는 방법이 "권한 요청 버튼"뿐이라 항상 시스템 설정으로 이동하므로 true 를 반환한다.
  Future<bool> _showBatteryOptimizationFullScreenGuide() async {
    final l10n = AppLocalizations.of(context)!;
    final primaryColor = ref.read(themeProvider).primaryColor;
    await showGeneralDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.white,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Scaffold(
          backgroundColor: Colors.white,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 24.0),
              child: Column(
                children: [
                  const Spacer(flex: 2),
                  // Top Labels
                  Text(
                    "'${l10n.batteryOptimizationName}'",
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.batteryOptimizationTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 24),
                  // Subtitle
                  Text(
                    l10n.batteryOptimizationSubtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.black.withOpacity(0.7),
                      fontSize: 16,
                      height: 1.5,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const Spacer(flex: 2),
                  // Green Icon with Glow
                  Container(
                    width: 100,
                    height: 54,
                    decoration: BoxDecoration(
                      color: const Color(0xFF81D48A),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF81D48A).withOpacity(0.4),
                          blurRadius: 20,
                          spreadRadius: 5,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.bolt_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
                  ),
                  const Spacer(flex: 2),
                  // Bottom Info
                  Text(
                    l10n.batteryOptimizationBottomDesc,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.black.withOpacity(0.6),
                      fontSize: 15,
                      height: 1.5,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const Spacer(flex: 3),
                  // Confirm Button
                  SizedBox(
                    width: double.infinity,
                    height: 64,
                    child: ElevatedButton(
                      onPressed: () async {
                        Navigator.pop(context);
                        await Permission.ignoreBatteryOptimizations.request();
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: primaryColor.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      child: Text(
                        l10n.understand,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    return true;
  }

  /// 다른 앱 위에 표시 권한 안내 (풀스크린).
  /// 닫을 수 있는 방법이 "권한 요청 버튼"뿐이라 항상 시스템 설정으로 이동하므로 true 를 반환한다.
  Future<bool> _showOverlayPermissionFullScreenGuide() async {
    final l10n = AppLocalizations.of(context)!;
    final primaryColor = ref.read(themeProvider).primaryColor;
    await showGeneralDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.white,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Scaffold(
          backgroundColor: Colors.white,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0),
              child: Column(
                children: [
                  const Spacer(flex: 2),
                  // Title
                  Text(
                    l10n.overlayPermissionName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                    ),
                  ),
                  Text(
                    l10n.overlayPermissionTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Subtitle
                  Text(
                    l10n.overlayPermissionDesc,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.black.withOpacity(0.6),
                      fontSize: 16,
                      height: 1.4,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const Spacer(flex: 3),
                  // Guide Card
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF2F2F7),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Row(
                      children: [
                        // App Icon (Larger, no yellow box)
                        Image.asset(
                          'assets/icon/Fortune Icon_tran.png',
                          width: 48,
                          height: 48,
                          errorBuilder: (context, error, stackTrace) => const Icon(Icons.alarm, color: Colors.black, size: 48),
                        ),
                        const SizedBox(width: 16),
                        // App Name
                        Expanded(
                          child: Text(
                            l10n.appTitle,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        // Toggle and Touch Icon
                        Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.centerRight,
                          children: [
                            Transform.scale(
                              scale: 0.85,
                              child: CupertinoSwitch(
                                value: false,
                                onChanged: null,
                                trackColor: Colors.grey[300],
                              ),
                            ),
                            Positioned(
                              right: -8,
                              bottom: -24,
                              child: Icon(
                                Icons.touch_app,
                                color: Colors.black.withOpacity(0.8),
                                size: 36,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const Spacer(flex: 4),
                  // Bottom Button (Understand only)
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () async {
                        Navigator.pop(context);
                        await Permission.systemAlertWindow.request();
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: primaryColor.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        l10n.understand,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        );
      },
    );
    return true;
  }

  /// 권한 안내 다이얼로그를 띄우고, 사용자가 '확인'을 눌러 실제로 권한 요청을
  /// 트리거했는지 반환한다.
  ///
  /// 취소하면 아무 것도 하지 않는다. 호출부는 반환값이 true일 때만 설정 화면에서
  /// 돌아온 뒤 상태를 다시 확인한다(저장을 재실행하지 않는다 — 알람은 이미 저장돼 있다).
  Future<bool> _showPermissionGuideDialog({
    required String title,
    required String description,
    required IconData icon,
    required Future<PermissionStatus> Function() requestFunc,
  }) async {
    final bool? result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: isDarkMode ? const Color(0xFF1E1E1E) : Colors.white,
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.1),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: primaryColor.withOpacity(0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  color: primaryColor,
                  size: 36,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: isDarkMode ? Colors.white : Colors.black,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                description,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.5,
                  color: isDarkMode ? Colors.white70 : Colors.black54,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 32),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        AppLocalizations.of(context)!.cancel,
                        style: const TextStyle(
                          color: Colors.grey,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        AppLocalizations.of(context)!.confirm,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (result == true) {
      await requestFunc();
      return true;
    }
    return false;
  }
}

class _BackgroundPreviewGallery extends StatefulWidget {
  final String initialPath;
  final List<String> paths;
  final int initialPage;
  final ValueNotifier<String> currentPathNotifier;
  final Color primaryColor;
  final Function(String) onBackgroundSelected;

  const _BackgroundPreviewGallery({
    required this.initialPath,
    required this.paths,
    required this.initialPage,
    required this.currentPathNotifier,
    required this.primaryColor,
    required this.onBackgroundSelected,
  });

  @override
  State<_BackgroundPreviewGallery> createState() => _BackgroundPreviewGalleryState();
}

class _BackgroundPreviewGalleryState extends State<_BackgroundPreviewGallery> {
  late PageController _pageController;
  late ValueNotifier<int> _currentPageNotifier;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: widget.initialPage);
    _currentPageNotifier = ValueNotifier<int>(widget.initialPage);
    _pageController.addListener(_handlePageChange);
  }

  void _handlePageChange() {
    if (!_pageController.hasClients) return;
    final fractionalPage = _pageController.page ?? widget.initialPage.toDouble();
    final roundedPage = fractionalPage.round();
    if (roundedPage != _currentPageNotifier.value) {
      _currentPageNotifier.value = roundedPage;
    }
  }

  @override
  void dispose() {
    _pageController.removeListener(_handlePageChange);
    _pageController.dispose();
    _currentPageNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final now = DateTime.now();
    final safePadding = MediaQuery.of(context).padding;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Stack(
        children: [
          PageView.builder(
            controller: _pageController,
            physics: const BouncingScrollPhysics(),
            clipBehavior: Clip.antiAlias,
            itemBuilder: (context, index) {
              final path = widget.paths[index % widget.paths.length];
              return ValueListenableBuilder<int>(
                valueListenable: _currentPageNotifier,
                builder: (context, currentPage, _) {
                  return VideoPreviewWidget(
                    key: ValueKey('preview_${index % widget.paths.length}_$path'),
                    bgPath: path,
                    play: index == currentPage,
                    child: const SizedBox.expand(),
                  );
                },
              );
            },
            onPageChanged: (index) {
              final newPath = widget.paths[index % widget.paths.length];
              widget.currentPathNotifier.value = newPath;
            },
          ),

          // 상단 그라데이션 및 UI 요소들
          Positioned(
            top: 0, left: 0, right: 0, height: 160,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black54, Colors.transparent],
                ),
              ),
            ),
          ),
          
          Positioned(
            top: safePadding.top > 0 ? safePadding.top + 8 : 20,
            left: 20,
            child: Container(
              decoration: const BoxDecoration(color: Colors.black26, shape: BoxShape.circle),
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ),
          
          ValueListenableBuilder<String>(
            valueListenable: widget.currentPathNotifier,
            builder: (context, currentPath, _) {
              final isRandom = currentPath == 'random_background';
              return SizedBox(
                width: double.infinity,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    SizedBox(height: (safePadding.top > 0 ? safePadding.top : 20) + 60),
                    Text(
                      DateFormat(l10n.dateFormatMdyE, Localizations.localeOf(context).toString()).format(now),
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 10, color: Colors.black54)]),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      "${now.hour}:${now.minute.toString().padLeft(2, '0')}",
                      style: const TextStyle(color: Colors.white, fontSize: 90, fontWeight: FontWeight.bold, shadows: [Shadow(blurRadius: 10, color: Colors.black54)]),
                    ),
                    if (isRandom) ...[
                      const Spacer(flex: 1),
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.shuffle_rounded, color: Colors.white54, size: 80),
                          const SizedBox(height: 16),
                          Text(l10n.randomBackgroundDesc, style: const TextStyle(color: Colors.white70, fontSize: 18, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ],
                    const Spacer(flex: 2),
                    
                    Padding(
                      padding: EdgeInsets.fromLTRB(30, 16, 30, 24 + (safePadding.bottom > 0 ? safePadding.bottom : 20)),
                      child: SizedBox(
                        width: double.infinity,
                        height: 60,
                        child: ElevatedButton(
                          onPressed: () {
                            widget.onBackgroundSelected(currentPath);
                            Navigator.pop(context); // 미리보기 닫기
                            Navigator.pop(context); // 배경 선택 시트 닫기
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: widget.primaryColor,
                            foregroundColor: widget.primaryColor.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                            elevation: 8,
                            shadowColor: widget.primaryColor.withOpacity(0.3),
                          ),
                          child: Text(l10n.selectionComplete, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class VideoThumbnailWidget extends ConsumerStatefulWidget {
  final String videoPath;
  final BoxFit fit;
  final bool autoplay;
  final Duration? loopDuration;
  final Duration initDelay;

  const VideoThumbnailWidget({
    super.key,
    required this.videoPath,
    this.fit = BoxFit.cover,
    this.autoplay = false,
    this.loopDuration,
    this.initDelay = const Duration(milliseconds: 200),
  });

  @override
  ConsumerState<VideoThumbnailWidget> createState() => _VideoThumbnailWidgetState();
}

class _VideoThumbnailWidgetState extends ConsumerState<VideoThumbnailWidget> {
  VideoPlayerController? _controller;
  bool _isInitialized = false;
  Object? _error;
  Timer? _debounceTimer;
  bool _isInitializing = false;
  bool _isLoopSeeking = false;

  @override
  void initState() {
    super.initState();
    _gridVideoPlaybackEnabled.addListener(_handlePlaybackToggle);
    if (_gridVideoPlaybackEnabled.value) {
      _scheduleInitialization();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_gridVideoPlaybackEnabled.value && _controller == null && _error == null) {
      _scheduleInitialization();
    }
  }

  void _scheduleInitialization() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(widget.initDelay, () {
      if (mounted) _initializeVideo();
    });
  }

  @override
  void didUpdateWidget(VideoThumbnailWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoPath != widget.videoPath ||
        oldWidget.autoplay != widget.autoplay ||
        oldWidget.loopDuration != widget.loopDuration ||
        oldWidget.initDelay != widget.initDelay ||
        oldWidget.fit != widget.fit) {
      _disposeController(shouldSetState: true);
      if (_gridVideoPlaybackEnabled.value) {
        _scheduleInitialization();
      }
    }
  }

  void _handlePlaybackToggle() {
    if (!_gridVideoPlaybackEnabled.value) {
      _disposeController(shouldSetState: true);
      return;
    }

    if (_controller == null) {
      _scheduleInitialization();
    }
  }

  void _disposeController({required bool shouldSetState}) {
    _debounceTimer?.cancel();
    final controller = _controller;
    if (controller == null) {
      _isInitializing = false;
      _error = null;
      _isLoopSeeking = false;
      if (shouldSetState && mounted) setState(() {});
      return;
    }

    _controller = null;
    _isInitialized = false;
    _error = null;
    _isInitializing = false;
    _isLoopSeeking = false;
    if (shouldSetState && mounted) setState(() {});

    controller.removeListener(_handleLoop);
    controller.pause();
    controller.dispose();
  }

  void _handleLoop() {
    final controller = _controller;
    final loopDuration = widget.loopDuration;
    if (controller == null || loopDuration == null || !widget.autoplay) return;
    final value = controller.value;
    if (!value.isInitialized) return;
    if (_isLoopSeeking) return;
    if (value.position >= loopDuration) {
      _isLoopSeeking = true;
      controller.seekTo(Duration.zero).whenComplete(() {
        _isLoopSeeking = false;
      });
    }
  }

  Future<void> _initializeVideo() async {
    try {
      if (!TickerMode.of(context)) return;
      if (_isInitializing) return;
      _isInitializing = true;
      _error = null;
      _isInitialized = false;
      if (mounted) setState(() {});

      final videoOptions = VideoPlayerOptions(mixWithOthers: true);

      final controller = widget.videoPath.startsWith('assets/')
          ? VideoPlayerController.asset(
              widget.videoPath,
              videoPlayerOptions: videoOptions,
            )
          : VideoPlayerController.file(
              File(widget.videoPath),
              videoPlayerOptions: videoOptions,
            );

      _controller = controller;

      await controller.initialize().timeout(const Duration(seconds: 30));
      
      debugPrint('Video initialized successfully: ${widget.videoPath}');

      if (!mounted || !_gridVideoPlaybackEnabled.value || _controller != controller) {
        if (_controller == controller) {
          _controller = null;
        }
        controller.removeListener(_handleLoop);
        controller.pause();
        controller.dispose();
        _isInitializing = false;
        return;
      }

      await controller.setVolume(0);
      await controller.seekTo(Duration.zero);
      controller.removeListener(_handleLoop);
      _isLoopSeeking = false;

      if (widget.autoplay) {
        await controller.setLooping(widget.loopDuration == null);
        if (widget.loopDuration != null) {
          controller.addListener(_handleLoop);
        }
        await controller.play();
      } else {
        await controller.setLooping(false);
        await controller.pause();
      }

      if (mounted && _controller == controller) {
        setState(() {
          _isInitialized = true;
          _isInitializing = false;
        });
      }
    } catch (e, st) {
      final controller = _controller;
      _controller = null;
      _isInitialized = false;
      _error = e;
      _isInitializing = false;
      debugPrint('Error loading video thumbnail: $e\n$st');
      if (mounted) setState(() {});
      controller?.removeListener(_handleLoop);
      controller?.pause();
      controller?.dispose();
    }
  }

  @override
  void deactivate() {
    if (!TickerMode.of(context)) {
      _disposeController(shouldSetState: false);
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _gridVideoPlaybackEnabled.removeListener(_handlePlaybackToggle);
    _debounceTimer?.cancel();
    _disposeController(shouldSetState: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primaryColor = ref.watch(themeProvider).primaryColor;
    final l10n = AppLocalizations.of(context)!;
    if (_isInitialized && _controller != null) {
      return SizedBox.expand(
        child: FittedBox(
          fit: widget.fit,
          child: SizedBox(
            width: _controller!.value.size.width,
            height: _controller!.value.size.height,
            child: VideoPlayer(_controller!),
          ),
        ),
      );
    }

    if (!_gridVideoPlaybackEnabled.value) {
      return Container(
        color: Colors.black87,
      );
    }

    if (_error != null) {
      final message = _error is TimeoutException ? l10n.loadingDelay : '${l10n.previewFail}\n${_error.toString().split(':').last.trim()}';
      return GestureDetector(
        onTap: () {
          if (_gridVideoPlaybackEnabled.value) {
            _initializeVideo();
          }
        },
        child: Container(
          color: Colors.black87,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off_rounded, color: Colors.white24, size: 22),
              const SizedBox(height: 6),
              Text(
                message, 
                style: const TextStyle(color: Colors.white24, fontSize: 10),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      color: Colors.black87,
      child: const Center(
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white24),
      ),
    );
  }
}

class VideoPreviewWidget extends StatefulWidget {
  final String bgPath;
  final Widget child;
  final bool play;

  const VideoPreviewWidget({
    super.key, 
    required this.bgPath,
    required this.child,
    this.play = true,
  });

  @override
  State<VideoPreviewWidget> createState() => _VideoPreviewWidgetState();
}

class _VideoPreviewWidgetState extends State<VideoPreviewWidget> with AutomaticKeepAliveClientMixin {
  VideoPlayerController? _controller;
  Object? _error;
  bool _isLoading = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // 항상 초기화는 시도하되, 재생 여부만 widget.play에 따름
    _initializeVideo();
  }

  @override
  void didUpdateWidget(VideoPreviewWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bgPath != oldWidget.bgPath) {
      _initializeVideo();
    } else if (widget.play != oldWidget.play) {
      if (widget.play) {
        _controller?.play();
      } else {
        _controller?.pause();
      }
    }
  }

  Future<void> _initializeVideo() async {
    final path = widget.bgPath.toLowerCase();
    if (path.endsWith('.mp4') || path.endsWith('.webm')) {
      
      final videoOptions = VideoPlayerOptions(mixWithOthers: true);

      final old = _controller;
      _controller = null;
      if (old != null) {
        old.pause();
        old.dispose();
      }

      if (widget.bgPath.startsWith('assets/')) {
        _controller = VideoPlayerController.asset(widget.bgPath, videoPlayerOptions: videoOptions);
      } else {
        _controller = VideoPlayerController.file(File(widget.bgPath), videoPlayerOptions: videoOptions);
      }
      
      try {
        _error = null;
        _isLoading = true;
        if (mounted) setState(() {});

        await _controller!.initialize().timeout(const Duration(seconds: 10));
        await _controller!.setVolume(0);
        _controller!.setLooping(true);
        
        if (widget.play) {
          _controller!.play();
        } else {
          _controller!.pause();
        }
        
        _isLoading = false;
        if (mounted) setState(() {});
      } catch (e, st) {
        _error = e;
        _isLoading = false;
        final controller = _controller;
        _controller = null;
        controller?.dispose();
        debugPrint('Error initializing video preview: $e\n$st');
        if (mounted) setState(() {});
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // AutomaticKeepAliveClientMixin 요구 사항
    final path = widget.bgPath.toLowerCase();
    final isVideo = path.endsWith('.mp4') || path.endsWith('.webm');

    if (_controller != null && _controller!.value.isInitialized) {
      return Stack(
        fit: StackFit.expand,
        children: [
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: _controller!.value.size.width,
              height: _controller!.value.size.height,
              child: VideoPlayer(_controller!),
            ),
          ),
          widget.child,
        ],
      );
    }

    if (isVideo) {
      if (_error != null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            Container(color: Colors.black),
            Center(
              child: GestureDetector(
                onTap: _initializeVideo,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.videocam_off_rounded, color: Colors.white54, size: 32),
                    const SizedBox(height: 8),
                    Text(AppLocalizations.of(context)!.videoLoadFailed, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 13)),
                  ],
                ),
              ),
            ),
            widget.child,
          ],
        );
      }

      if (_isLoading) {
        return Stack(
          fit: StackFit.expand,
          children: [
            Container(color: Colors.black),
            const Center(child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white24)),
            widget.child,
          ],
        );
      }
    }
    
    // Fallback for non-video or loading
    final isColor = widget.bgPath.startsWith('color:');
    final isRandom = widget.bgPath == 'random_background';
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final targetWidth = (size.width * dpr).round().clamp(1, 4096);
    final targetHeight = (size.height * dpr).round().clamp(1, 4096);

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: isColor
          ? BoxDecoration(color: Color(int.parse(widget.bgPath.split(':')[1])))
          : isRandom
              ? const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF2C3E50), Color(0xFF000000)],
                  ),
                )
              : BoxDecoration(
                  image: DecorationImage(
                    image: widget.bgPath.startsWith('assets/')
                        ? ResizeImage(AssetImage(widget.bgPath), width: targetWidth, height: targetHeight)
                        : ResizeImage(FileImage(File(widget.bgPath)), width: targetWidth, height: targetHeight),
                    fit: BoxFit.cover,
                  ),
                ),
      child: widget.child,
    );
  }
}
