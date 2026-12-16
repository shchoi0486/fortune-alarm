import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:vibration/vibration.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import '../../providers/alarm_list_provider.dart';
import '../../providers/mission_provider.dart';
import '../../services/notification_service.dart';
import '../../services/alarm_scheduler_service.dart';
import '../../services/analytics_service.dart';
import '../../services/ml_service.dart';
import '../../services/ad_service.dart';
import '../../widgets/test_ad_placement_card.dart';
import '../../data/models/alarm_model.dart';
import '../../core/constants/mission_type.dart';
import '../../services/camera_service.dart';
import '../mission_math/math_mission_screen.dart';
import '../fortune/fortune_mission_screen.dart';
import '../mission_shake/shake_mission_screen.dart';
import '../mission_none/simple_alarm_screen.dart';
import '../mission_camera/mission_camera_screen.dart';
import '../mission/supplement/supplement_mission_screen.dart';
import '../mission/supplement/providers/supplement_provider.dart';
import '../mission_fortune_catch/fortune_catch_mission_screen.dart';
import '../mission_number_order/number_order_mission_screen.dart';
import '../mission_hidden_button/hidden_button_mission_screen.dart';
import '../mission_tap_sprint/tap_sprint_mission_screen.dart';
import '../mission_left_right/left_right_mission_screen.dart';
import '../mission_walk/walk_mission_screen.dart';
import '../mission_face/face_detection_mission_screen.dart';
import 'package:fortune_alarm/l10n/app_localizations.dart';
import '../../widgets/video_background_widget.dart';

import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../../providers/bottom_nav_provider.dart';
import 'wake_up_summary_screen.dart';

class AlarmRingingScreen extends ConsumerStatefulWidget {
  final String alarmId;

  const AlarmRingingScreen({super.key, required this.alarmId});

  @override
  ConsumerState<AlarmRingingScreen> createState() => _AlarmRingingScreenState();
}

class _AlarmRingingScreenState extends ConsumerState<AlarmRingingScreen> with WidgetsBindingObserver {
  AlarmModel? _alarm;
  BoxDecoration? _selectedBgDecoration;
  bool _isVideo = false;
  String? _videoPath;
  bool _isVideoAsset = false;
  String? _resolvedMissionBackgroundPath;

  final AudioPlayer _audioPlayer = AudioPlayer();
  Timer? _volumeTimer;
  Timer? _volumeEnforcementTimer;
  Timer? _timeTimer;
  Timer? _missionTimeoutTimer;
  bool _isLoading = true;
  bool _isMissionStarted = false;
  DateTime? _snoozeTargetTime;
  int? _snoozeRemainingAfterTap;
  
  bool _isMissionCompleted = false;

  void _closeToMain({bool showAdAfterClose = false}) {
    // [수정] 내비게이션 바/상단 바 복구 (SystemUiMode.manual 사용)
    // immersiveSticky 상태를 해제하고 명시적으로 상단/하단 바를 보여줍니다.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);

    // 메인 화면으로 이동 시 알람 탭(0번)으로 설정
    ref.read(bottomNavProvider.notifier).state = 0;

    // [P1-1] 알람을 끄면 구독 여부와 상관없이 기상 완료 화면(오늘의 운세 요약)으로 이동한다.
    // 예전에는 비구독자만 이 화면(광고)으로 보내고 구독자는 바로 메인으로 보냈다.
    if (showAdAfterClose) {
      // 알람 해제 후에는 광고 대신 기상 완료(오늘의 운세 요약) 화면으로 이동
      // 현재 알람 정보 등을 넘길 수 있다면 좋지만, 최소한의 정보로 이동
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          pageBuilder: (context, animation, secondaryAnimation) => const WakeUpSummaryScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
          transitionDuration: const Duration(milliseconds: 500),
        ),
      );
    } else {
      // 미션 없이 바로 종료한 경우 등: 바로 메인으로 이동
      // [수정] navigatorKey 대신 Navigator.of(context) 사용 (더 안정적)
      Navigator.of(context).pushNamedAndRemoveUntil(
        '/main', 
        (route) => false, 
        arguments: {'skipSplash': true},
      );
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 울림 화면에서도 네비게이션 바(최근앱 버튼 등)를 표시한다.
    // 앱 강제종료 후 복구 경로가 확보되어 바를 숨길 필요가 없어짐.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    _markActiveRinging();
    
    _loadAlarm();
    
    // ML 서비스 미리 초기화 (카메라 미션 대비)
    MLService().initialize().catchError((e) {
      debugPrint('ML pre-initialization failed: $e');
    });

    // 카메라 미리 준비 (availableCameras 캐싱)
    ref.read(cameraControllerProvider.notifier).initializeCamera().catchError((e) {
      debugPrint('Camera pre-initialization failed: $e');
    });

    // 시간 업데이트
    _timeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) setState(() {});
    });

    // 볼륨 강제 설정 (1초마다)
    _startVolumeEnforcement();
    _ensureForegroundServiceRunning();
  }

  Future<void> _markActiveRinging() async {
    try {
      final box = await Hive.openBox('app_state');
      await box.put('active_ringing_alarm_id', widget.alarmId);
      await box.put('active_ringing_set_at', DateTime.now().toIso8601String());
      await box.flush();
    } catch (_) {}
  }

  Future<void> _ensureForegroundServiceRunning() async {
    try {
      if (!await FlutterForegroundTask.isRunningService) {
        if (!mounted) return;
        final l10n = AppLocalizations.of(context)!;
        await FlutterForegroundTask.startService(
          serviceId: 256,
          notificationTitle: l10n.appTitle,
          notificationText: l10n.notificationRingingBody,
          notificationIcon: NotificationIcon(
            metaDataName: 'com.seriessnap.fortunealarm.notification_icon',
            backgroundColor: const Color(0xFF5C6BC0),
          ),
          callback: startCallback,
        );
        debugPrint('[AlarmRingingScreen] Foreground Service STARTED.');
      } else {
        debugPrint('[AlarmRingingScreen] Foreground Service is already running.');
      }
    } catch (e) {
      debugPrint('[AlarmRingingScreen] Failed to start Foreground Service: $e');
    }
  }

  void _startVolumeEnforcement() {
    if (Platform.isAndroid) {
      const channel = MethodChannel('com.seriessnap.fortunealarm/foreground');
      _volumeEnforcementTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
        if (!mounted || _isMissionCompleted) {
          timer.cancel();
          return;
        }
        try {
          await channel.invokeMethod('setMaxAlarmVolume');
        } catch (e) {
          debugPrint('Error setting max alarm volume: $e');
        }
      });
    }
  }

  Future<void> _loadAlarm() async {
    debugPrint('[AlarmRingingScreen] Loading alarm with ID: ${widget.alarmId}');
    final alarmBox = await Hive.openBox<AlarmModel>('alarms');
    final alarm = alarmBox.get(widget.alarmId);
    
    if (alarm != null) {
      debugPrint('[AlarmRingingScreen] Loaded alarm: ${alarm.id}, Ringtone: ${alarm.ringtonePath}');
    } else {
      debugPrint('[AlarmRingingScreen] Alarm not found for ID: ${widget.alarmId}');
    }

    if (mounted) {
      setState(() {
        _alarm = alarm;
      });

      if (_alarm != null) {
        // 퍼널: 알람이 실제로 울림
        AnalyticsService.alarmRinging(
          missionType: _alarm!.missionType.name,
          isSnooze: _alarm!.id.endsWith('_snooze'),
        );

        // 배경 초기화 (랜덤 배경 등)
        await _initializeBackground();

        if (mounted) {
          setState(() {
            _isLoading = false;
          });
        }

        // 화면이 완전히 빌드된 후 소리를 재생하기 위해 약간의 딜레이를 줍니다.
        Future.delayed(const Duration(milliseconds: 500), () {
          if (mounted && !_isMissionStarted && _snoozeTargetTime == null) {
            _playAlarm();
          }
        });
      } else {
        debugPrint('Error: Alarm with ID ${widget.alarmId} not found!');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.errorLoadingAlarm)),
        );
        Future.delayed(const Duration(seconds: 2), () {
          // 2초 사이에 화면이 닫히면 context/ref 가 무효해진다.
          if (!mounted) return;
          _closeToMain();
        });
      }
    }
  }

  /// 스누즈가 필요한 경우 미리 다음 알람을 예약합니다.
  Future<void> _scheduleNextSnoozeIfNeeded() async {
    if (_alarm == null) return;
    
    // 스누즈 설정 확인
    if (_alarm!.snoozeInterval <= 0 || _alarm!.maxSnoozeCount <= 0) return;

    bool isFirstSnooze = !_alarm!.id.endsWith('_snooze');
    int currentRemaining = isFirstSnooze 
        ? _alarm!.maxSnoozeCount 
        : (_alarm!.remainingSnoozeCount > 0 ? _alarm!.remainingSnoozeCount : 0);
    
    if (currentRemaining <= 0) {
      debugPrint('[AlarmRingingScreen] No more snooze rounds left. No auto-snooze.');
      return;
    }

    debugPrint('[AlarmRingingScreen] Auto-scheduling next snooze (Remaining: $currentRemaining)');
    await AlarmSchedulerService.snoozeAlarm(_alarm!);
  }

  Future<Directory> _getBackgroundImagesDir() async {
    final appDir = await getApplicationDocumentsDirectory();
    final bgDir = Directory(path.join(appDir.path, 'background_images'));
    if (!await bgDir.exists()) {
      await bgDir.create(recursive: true);
    }
    return bgDir;
  }

  Future<void> _initializeBackground() async {
    if (_alarm == null) return;

    BoxDecoration? newDecoration;
    bool isVideo = false;
    String? videoPath;
    bool isVideoAsset = false;
    String? resolvedPath;

    if (_alarm!.backgroundPath == 'random_background') {
      final random = math.Random();
      final List<String> options = [];

      try {
        final manifestContent = await rootBundle.loadString('AssetManifest.json');
        final Map<String, dynamic> manifestMap = json.decode(manifestContent);

        const validExtensions = ['.mp4', '.webm', '.jpg', '.jpeg', '.png', '.webp'];

        bool isValidAsset(String key) {
          return validExtensions.any((ext) => key.toLowerCase().endsWith(ext));
        }

        bool isAllowedCategoryAsset(String key) {
          final decodedKey = Uri.decodeFull(key).toLowerCase();
          if (!decodedKey.startsWith('assets/images/')) return false;
          if (decodedKey.contains('/simple/')) return false;
          if (decodedKey.contains('/tarot/')) return false;
          return decodedKey.contains('/character/') ||
              decodedKey.contains('/animal/') ||
              decodedKey.contains('/illustration/') ||
              decodedKey.contains('/landscape/');
        }

        options.addAll(
          manifestMap.keys.where((key) => isAllowedCategoryAsset(key) && isValidAsset(key)),
        );
      } catch (e) {
        debugPrint('Error loading asset manifest for random background: $e');
      }

      if (options.isEmpty) {
        options.addAll([
          'assets/images/character/all.webp',
          'assets/images/character/dog.webp',
          'assets/images/character/panda.webp',
          'assets/images/character/rabbit.webp',
          'assets/images/character/tiger.webp',
          'assets/images/illustration/bear.webp',
          'assets/images/landscape/bridge.webp',
          'assets/images/landscape/road.webp',
          'assets/images/landscape/sea.webp',
          'assets/images/landscape/sky.webp',
        ]);
      }
      
      // Load user images
      try {
        final bgDir = await _getBackgroundImagesDir();
        if (await bgDir.exists()) {
          final userFiles = bgDir.listSync()
              .whereType<File>()
              .map((f) => f.path)
              .where((p) {
                final lower = p.toLowerCase();
                return lower.endsWith('.jpg') || lower.endsWith('.png') || lower.endsWith('.jpeg') ||
                       lower.endsWith('.mp4') || lower.endsWith('.webm');
              })
              .toList();
          options.addAll(userFiles);
        }
      } catch (e) {
        debugPrint('Error loading user images: $e');
      }

      final selectedPath = options[random.nextInt(options.length)];
      final lower = selectedPath.toLowerCase();
      resolvedPath = selectedPath;
      
      if (lower.endsWith('.mp4') || lower.endsWith('.webm')) {
        isVideo = true;
        videoPath = selectedPath;
        isVideoAsset = selectedPath.startsWith('assets/');
      } else {
        if (selectedPath.startsWith('assets/')) {
          newDecoration = BoxDecoration(
            image: DecorationImage(
              image: AssetImage(selectedPath),
              fit: BoxFit.cover,
            ),
          );
        } else {
          newDecoration = BoxDecoration(
            image: DecorationImage(
              image: FileImage(File(selectedPath)),
              fit: BoxFit.cover,
            ),
          );
        }
      }
    } else if (_alarm!.backgroundPath != null) {
      final path = _alarm!.backgroundPath!;
      final lower = path.toLowerCase();
      resolvedPath = path;
      
      if (path.startsWith('color:')) {
        int colorValue = int.parse(path.split(':')[1]);
        newDecoration = BoxDecoration(color: Color(colorValue));
      } else if (lower.endsWith('.mp4') || lower.endsWith('.webm')) {
        isVideo = true;
        videoPath = path;
        isVideoAsset = path.startsWith('assets/');
      } else if (path.startsWith('assets/')) {
        newDecoration = BoxDecoration(
          image: DecorationImage(
            image: AssetImage(path),
            fit: BoxFit.cover,
          ),
        );
      } else {
        newDecoration = BoxDecoration(
          image: DecorationImage(
            image: FileImage(File(path)),
            fit: BoxFit.cover,
          ),
        );
      }
    } else {
      // 기본 배경 이미지
      newDecoration = const BoxDecoration(
        image: DecorationImage(
          image: AssetImage('assets/images/splash/splash_bg.webp'),
          fit: BoxFit.cover,
        ),
      );
    }

    if (mounted) {
      setState(() {
        _selectedBgDecoration = newDecoration;
        _isVideo = isVideo;
        _videoPath = videoPath;
        _isVideoAsset = isVideoAsset;
        _resolvedMissionBackgroundPath = resolvedPath;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final route = ModalRoute.of(context);
      if (route?.isCurrent ?? true) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    }
  }

  @override
  void dispose() {
    debugPrint('[AlarmRingingScreen] Dispose called. Cleaning up...');
    WidgetsBinding.instance.removeObserver(this);
    _volumeTimer?.cancel();
    _volumeEnforcementTimer?.cancel();
    _timeTimer?.cancel();
    _missionTimeoutTimer?.cancel();

    // 미션 완료 여부와 관계없이 오디오는 항상 정지 (리소스 누수/중복 재생 방지).
    // 단, Hive/알림 정리는 _handleAlarmCompletion에서 await로 이미 수행되므로
    // 여기서는 fire-and-forget으로 한 번 더 보장만 한다.
    try {
      _audioPlayer.stop();
      FlutterRingtonePlayer().stop();
      Vibration.cancel();
    } catch (_) {}

    if (_isMissionCompleted) {
      // 완료된 경우 안전알람/노티/플래그 잔재를 확실히 제거
      try {
        if (_alarm != null) {
          AlarmSchedulerService.cancelSafetyAlarm(_alarm!.id);
        } else {
          AlarmSchedulerService.cancelSafetyAlarm(widget.alarmId);
        }
      } catch (_) {}
      // _stopAlarm은 idempotent하므로 중복 호출해도 안전
      _stopAlarm();
    } else {
      debugPrint('[AlarmRingingScreen] WARNING: UI disposed without mission completion!');
    }

    _audioPlayer.dispose();
    // 시스템 UI는 앱 표준(edgeToEdge) 유지 — 네비게이션 바 계속 표시
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _playAlarm() async {
    if (_alarm == null || _isMissionStarted || _isMissionCompleted || _isHandlingCompletion || _snoozeTargetTime != null || !mounted) return;

    debugPrint('[AlarmRingingScreen] _playAlarm called. sound: ${_alarm!.isSoundEnabled}, volume: ${_alarm!.volume}');

    try {
      if (_alarm!.isSoundEnabled) {
        String path = _alarm!.ringtonePath ?? 'default';
        debugPrint('[AlarmRingingScreen] Final ringtone path: $path');
        
        if (path == 'default' || path.isEmpty) {
          debugPrint('[AlarmRingingScreen] Playing default alarm sound via FlutterRingtonePlayer');
          await FlutterRingtonePlayer().playAlarm(
            looping: true, 
            volume: _alarm!.volume, 
            asAlarm: true
          );
        } else {
          String ext = 'ogg';
          path = path.trim();
          debugPrint('[AlarmRingingScreen] Playing custom sound: assets/sounds/$path.$ext');
          
          try {
            if (Platform.isAndroid) {
              await _audioPlayer.setAudioContext(AudioContext(
                android: AudioContextAndroid(
                  isSpeakerphoneOn: true,
                  stayAwake: true,
                  contentType: AndroidContentType.sonification,
                  usageType: AndroidUsageType.alarm,
                  audioFocus: AndroidAudioFocus.gain,
                ),
              ));
            } else if (Platform.isIOS) {
              await _audioPlayer.setAudioContext(AudioContext(
                iOS: AudioContextIOS(
                  category: AVAudioSessionCategory.playback,
                  options: {
                    AVAudioSessionOptions.duckOthers,
                    AVAudioSessionOptions.mixWithOthers,
                    AVAudioSessionOptions.defaultToSpeaker,
                  },
                ),
              ));
            }

            await _audioPlayer.stop();
            await _audioPlayer.setReleaseMode(ReleaseMode.loop);
            
            try {
               await _audioPlayer.setSource(AssetSource('sounds/$path.ogg'));
            } catch (e) {
              debugPrint('[AlarmRingingScreen] AssetSource failed for $path.ogg: $e. Attempting BytesSource fallback.');
              try {
                final ByteData data = await rootBundle.load('assets/sounds/$path.ogg');
                final Uint8List bytes = data.buffer.asUint8List();
                await _audioPlayer.setSource(BytesSource(bytes));
              } catch (bytesError) {
                 rethrow;
              }
            }
            
            double targetVolume = _alarm!.volume;
            if (targetVolume <= 0) targetVolume = 0.5;
            
            double initialVolume = _alarm!.isGradualVolume ? 0.1 : targetVolume;
            await _audioPlayer.setVolume(initialVolume);
            
            await _audioPlayer.resume();
            
            if (_alarm!.isGradualVolume) {
              _startVolumeFadeIn(targetVolume);
            }
          } catch (ae) {
            debugPrint('[AlarmRingingScreen] AudioPlayer error for $path: $ae. Falling back to system default alarm.');
            await FlutterRingtonePlayer().playAlarm(
              looping: true, 
              volume: _alarm!.volume, 
              asAlarm: true
            );
          }
        }
      }

      if (_alarm!.isVibrationEnabled && await Vibration.hasVibrator() == true) {
        debugPrint('[AlarmRingingScreen] Starting vibration');
        _playVibration(_alarm!.vibrationPattern);
      }
    } catch (e) {
      debugPrint('[AlarmRingingScreen] Error in _playAlarm: $e');
      try {
        await FlutterRingtonePlayer().playAlarm(asAlarm: true, looping: true);
      } catch (re) {
        debugPrint('[AlarmRingingScreen] Final fallback failed: $re');
      }
    }
  }

  void _startVolumeFadeIn(double targetVolume) {
    double currentVolume = 0.1;
    _volumeTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (!mounted || _isMissionStarted || _isMissionCompleted) {
        timer.cancel();
        return;
      }
      currentVolume += 0.1;
      if (currentVolume >= targetVolume) {
        currentVolume = targetVolume;
        timer.cancel();
      }
      await _audioPlayer.setVolume(currentVolume);
    });
  }

  Future<void> _playVibration(String? pattern) async {
    Vibration.cancel();
    List<int> vibrationPattern;
    switch (pattern) {
      case 'short':
        vibrationPattern = [0, 500, 500, 500, 500];
        break;
      case 'long':
        vibrationPattern = [0, 2000, 2000, 2000, 2000];
        break;
      case 'heartbeat':
        vibrationPattern = [0, 200, 100, 200, 1000, 200, 100, 200, 1000];
        break;
      case 'sos':
        vibrationPattern = [0, 200, 100, 200, 100, 200, 500, 500, 200, 500, 200, 500, 500, 200, 100, 200, 100, 200];
        break;
      case 'quick':
        vibrationPattern = [0, 100, 50, 100, 50, 100, 50, 100, 50, 100];
        break;
      default:
        vibrationPattern = [0, 1000, 1000];
    }
    Vibration.vibrate(pattern: vibrationPattern, repeat: 0);
  }

  Future<void> _clearPendingAlarmFlag() async {
    try {
      final stateBox = await Hive.openBox('app_state');
      await stateBox.delete('pending_alarm_payload');
      await stateBox.delete('pending_alarm_set_at');
      await stateBox.flush();
      debugPrint('[AlarmRingingScreen] Pending alarm flag cleared.');
    } catch (e) {
      debugPrint('[AlarmRingingScreen] Failed to clear pending flag: $e');
    }
  }

  Future<void> _stopAlarm() async {
    debugPrint('[AlarmRingingScreen] _stopAlarm called');
    try {
      _volumeTimer?.cancel();
      _volumeEnforcementTimer?.cancel();
      
      try {
        await _audioPlayer.stop();
      } catch (_) {}
      try {
        FlutterRingtonePlayer().stop();
      } catch (_) {}
      try {
        Vibration.cancel();
      } catch (_) {}

      try {
        final box = await Hive.openBox('app_state');
        await box.delete('active_ringing_alarm_id');
        await box.delete('active_ringing_set_at');
        await box.delete('active_alarm_mission_base_id');
        await box.delete('active_alarm_mission_started_at');
        await box.delete('active_alarm_mission_background_path');
        await box.flush();
      } catch (_) {}

      // 미션 성공 후 재울림의 가장 흔한 원인은 잔류 노티다.
      // widget ID뿐 아니라 base/snooze/safety ID의 노티를 모두 취소한다.
      try {
        final baseId = widget.alarmId.replaceAll('_snooze', '').replaceAll('_safety', '');
        final idsToCancel = <String>{
          widget.alarmId,
          baseId,
          '${baseId}_snooze',
          '${baseId}_safety',
        };
        for (final id in idsToCancel) {
          try {
            await NotificationService().cancelNotification(
              AlarmSchedulerService.getStableId(id),
            );
          } catch (_) {}
        }
      } catch (_) {}

      if (await FlutterForegroundTask.isRunningService) {
        debugPrint('[AlarmRingingScreen] Stopping Foreground Service...');
        await FlutterForegroundTask.stopService();
      }
    } catch (e) {
      debugPrint('Error stopping alarm: $e');
    }
  }

  Future<void> _pauseAlarmRingingForMission() async {
    try {
      _volumeTimer?.cancel();
      // 미션 동안에는 알림음 강제 상한 타이머도 멈춘다.
      // (미션 화면으로 전환된 뒤에도 매초 미디어 스트림을 알람 볼륨으로 밀어올리면
      //  배터리 낭비 + 미션 중 볼륨이 계속 최대치로 유지된다)
      _volumeEnforcementTimer?.cancel();
      _volumeEnforcementTimer = null;
      await _audioPlayer.stop();
      await FlutterRingtonePlayer().stop();
      Vibration.cancel();
    } catch (e) {
      debugPrint('Error pausing alarm for mission: $e');
    }
  }

  Future<void> _setMissionActive(bool isActive) async {
    try {
      final box = await Hive.openBox('app_state');
      if (isActive) {
        final baseId = widget.alarmId.replaceAll('_snooze', '');
        await box.put('active_alarm_mission_base_id', baseId);
        await box.put('active_alarm_mission_started_at', DateTime.now().toIso8601String());
        if (_alarm?.backgroundPath == 'random_background' && _resolvedMissionBackgroundPath != null) {
          await box.put('active_alarm_mission_background_path', _resolvedMissionBackgroundPath);
        } else {
          await box.delete('active_alarm_mission_background_path');
        }
      } else {
        await box.delete('active_alarm_mission_base_id');
        await box.delete('active_alarm_mission_started_at');
        await box.delete('active_alarm_mission_background_path');
      }
    } catch (e) {
      debugPrint('[AlarmRingingScreen] Failed to update mission state: $e');
    }
  }

  bool _isHandlingCompletion = false;

  // [추가] 알람 완료(종료) 처리 공통 로직
  // 즉시 재울림 버그를 방지하기 위해 미래 시간을 명확히 계산하여 재예약합니다.
  Future<void> _handleAlarmCompletion() async {
    if (_isHandlingCompletion) {
      debugPrint('[AlarmRingingScreen] _handleAlarmCompletion is already running. Ignoring duplicate call.');
      return;
    }
    _isHandlingCompletion = true;

    try {
      _isMissionCompleted = true;
      // 퍼널: 알람 끄기(미션 완료 포함) 완료
      final AlarmModel? ringingAlarm = _alarm;
      if (ringingAlarm != null) {
        AnalyticsService.alarmDismissed(
          missionType: ringingAlarm.missionType.name,
          isSnooze: ringingAlarm.id.endsWith('_snooze'),
        );
      }
      await _clearPendingAlarmFlag();
      await _setMissionActive(false);
      await _stopAlarm(); // 소리, 진동, 서비스, 알림 중지

      // 단일 소유권 설계: 반복 알람의 다음 회차 예약은 백그라운드 콜백이 전담한다.
      // UI 완료 처리는 현재 울림 잔재(스누즈/안전/노티/플래그)만 정리하고,
      // Hive 최신 상태를 그대로 신뢰한다 (stale _alarm 시간으로 재계산 금지).
      final bool isSnooze = _alarm!.id.endsWith('_snooze');
      final String originalId = isSnooze ? _alarm!.id.replaceAll('_snooze', '') : _alarm!.id;
      final alarmsBox = await Hive.openBox<AlarmModel>('alarms');
      
      // 스누즈 껍데기 정리 (OS 스케줄 + Hive)
      if (isSnooze) {
        try {
          await AlarmSchedulerService.cancelAlarm(_alarm!, cancelMain: true, cancelSnooze: false);
        } catch (_) {}
        try {
          await alarmsBox.delete(_alarm!.id);
          await alarmsBox.flush();
        } catch (_) {}
      }

      // 원본 최신 상태 로드 (백그라운드 선예약이 이미 다음 회차로 갱신했을 수 있음)
      AlarmModel? fresh;
      try {
        fresh = alarmsBox.get(originalId);
      } catch (_) {}
      final AlarmModel baseAlarm = fresh ?? _alarm!;
      final bool isRepeating = baseAlarm.repeatDays.any((d) => d);

      // 스누즈/안전 잔재 정리. 반복 알람의 메인 스케줄은 절대 취소하지 않는다
      // (다음 회차 소유권은 백그라운드 선예약에 있음).
      try {
        await AlarmSchedulerService.cancelAlarm(baseAlarm, cancelMain: false, cancelSnooze: true);
      } catch (_) {}
      try {
        await AlarmSchedulerService.cancelSafetyAlarm(originalId);
      } catch (_) {}

      AlarmModel resultAlarm;

      if (isRepeating) {
        // Hive 시간을 그대로 신뢰한다. 선예약이 실패한 경우(시간이 과거)에만 복구 계산한다.
        DateTime resolvedTime = baseAlarm.time;
        if (resolvedTime.isBefore(DateTime.now())) {
          resolvedTime = AlarmSchedulerService.calculateNextTime(
            baseAlarm.time,
            baseAlarm.repeatDays,
            referenceTime: DateTime.now(),
          );
        }
        resultAlarm = baseAlarm.copyWith(
          time: resolvedTime,
          remainingSnoozeCount: baseAlarm.maxSnoozeCount,
        );
        await alarmsBox.put(resultAlarm.id, resultAlarm);
        await alarmsBox.flush();
        // 덮어쓰기 등록으로 선예약을 확인/복구한다 (취소 스킵 → 발화 알림에 영향 없음).
        await AlarmSchedulerService.scheduleAlarm(resultAlarm, isRescheduling: true);
        debugPrint('[AlarmRingingScreen] Repeating alarm confirmed at: $resolvedTime');
      } else {
        // 일회성 알람: 비활성화 + 메인 스케줄 취소
        resultAlarm = baseAlarm.copyWith(isEnabled: false);
        await alarmsBox.put(resultAlarm.id, resultAlarm);
        await alarmsBox.flush();
        try {
          await AlarmSchedulerService.cancelAlarm(resultAlarm, cancelMain: true, cancelSnooze: true);
        } catch (_) {}
      }

      // 3. UI 갱신을 위해 Provider 업데이트
      try {
        final notifier = ref.read(alarmListProvider.notifier);
        await notifier.updateAlarm(resultAlarm);
      } catch (e) {
        debugPrint('Error updating provider: $e');
        ref.invalidate(alarmListProvider);
      }

      // 4. 기상 미션 성공 처리 연동 (어떤 알람이든 해제 성공 시 오늘 미션 완료 처리)
      try {
        await ref.read(missionProvider).completeWakeUpMission();

        // 보충제 미션은 '하루 목표 복용 횟수 달성'으로만 완료된다.
        // 알람을 끄는 것만으로 완료 처리하면, 이후 영양제 화면에서
        // currentCount < dailyGoal 를 보고 미션이 다시 미완료로 뒤집히면서
        // 사용자에게 "완료 → 미완료" 플립플롭이 보인다.
        if (resultAlarm.missionType == MissionType.supplement) {
          // 보충제 provider가 목표 달성 여부를 동기화한다. 여기서는 중복 완료하지 않는다.
          ref.invalidate(supplementProvider);
        }
      } catch (e) {
        debugPrint('Error completing mission in _handleAlarmCompletion: $e');
      }
    } catch (e) {
      // _stopAlarm() 이후 예외가 나도 사용자를 멈춘 화면에 두지 않는다.
      // (이전에는 이 catch 가 없어서 소리만 꺼진 채 화면이 멈추는 좀비 상태가 됐다)
      debugPrint('[AlarmRingingScreen] _handleAlarmCompletion failed: $e');
    } finally {
      _isHandlingCompletion = false;
    }
  }

  Color _getContrastColor() {
    if (_alarm?.backgroundPath?.startsWith('color:') == true) {
      try {
        int colorValue = int.parse(_alarm!.backgroundPath!.split(':')[1]);
        final color = Color(colorValue);
        // 휘도(Luminance)가 0.5보다 크면 밝은 배경이므로 검정색 글자, 아니면 흰색 글자
        return color.computeLuminance() > 0.5 ? Colors.black : Colors.white;
      } catch (_) {
        return Colors.white;
      }
    }
    // 이미지/비디오 배경일 경우 하단에 검은색 그라데이션이 있으므로 기본적으로 흰색 유지
    return Colors.white;
  }

  /// 알람이 울리는 중에는 어떤 경로로도 화면이 닫히면 안 된다.
  ///
  /// `main.dart` 는 이 화면을 `pushAndRemoveUntil(..., (route) => false)` 로 띄워서
  /// 유일한 라우트로 만든다. `canPop: false` 만 두면 `Navigator.maybePop()` 이 실패하고
  /// Flutter 가 `SystemNavigator.pop()` 으로 폴백해 Activity 를 종료시킨다.
  /// 그러면 dispose() 가 오디오/진동을 멈추면서 "뒤로가기를 눌렀더니 알람이 꺼졌다"가 된다.
  Widget _buildUndismissable(Widget child) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // 알람을 끄려면 미션 완료/스누즈/알람 끄기 버튼을 써야 한다.
        debugPrint('[AlarmRinging] System back ignored while alarm is ringing.');
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return _buildUndismissable(
        const Scaffold(
          backgroundColor: Colors.black,
          body: SizedBox.shrink(), // 인디케이터 제거: 검은 화면만 유지
        ),
      );
    }

    if (_alarm == null) {
      // _loadAlarm에서 이미 처리하지만, 만약을 위한 안전장치
      return _buildUndismissable(
        Scaffold(
          backgroundColor: Colors.red,
          body: Center(
            child: Text(AppLocalizations.of(context)!.alarmNotFound, style: const TextStyle(color: Colors.white, fontSize: 18)),
          ),
        ),
      );
    }

    Widget backgroundWidget;
    if (_isVideo && _videoPath != null) {
      backgroundWidget = VideoBackgroundWidget(
        videoPath: _videoPath!,
        isAsset: _isVideoAsset,
        loop: true,
        mute: true,
      );
    } else {
      BoxDecoration bgDecoration;
      if (_selectedBgDecoration != null) {
        bgDecoration = _selectedBgDecoration!;
      } else if (_alarm!.backgroundPath != null) {
        if (_alarm!.backgroundPath!.startsWith('color:')) {
          int colorValue = int.parse(_alarm!.backgroundPath!.split(':')[1]);
          bgDecoration = BoxDecoration(color: Color(colorValue));
        } else if (_alarm!.backgroundPath!.startsWith('assets/')) {
          bgDecoration = BoxDecoration(
            image: DecorationImage(
              image: AssetImage(_alarm!.backgroundPath!),
              fit: BoxFit.cover,
            ),
          );
        } else {
          bgDecoration = BoxDecoration(
            image: DecorationImage(
              image: FileImage(File(_alarm!.backgroundPath!)),
              fit: BoxFit.cover,
            ),
          );
        }
      } else {
        // 기본 배경 이미지 설정 (사용자가 제공한 이미지)
        bgDecoration = const BoxDecoration(
          image: DecorationImage(
            image: AssetImage('assets/images/character/default.webp'),
            fit: BoxFit.cover,
          ),
        );
      }
      backgroundWidget = Container(decoration: bgDecoration);
    }

    return _buildUndismissable(
      Scaffold(
        body: Stack(
          children: [
            Positioned.fill(child: backgroundWidget),
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withOpacity(0.3),
                      Colors.transparent,
                      Colors.black.withOpacity(0.5),
                    ],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  // [Top Ad] 텍스트 배너 광고 제거됨 (사용자 요청)

                // Top: App Title, Time, Date
                Padding(
                  padding: const EdgeInsets.only(top: 40), // 상단 광고 제거로 여백 원복
                  child: Column(
                    children: [
                      Text(
                        "FORTUNE ALARM",
                        style: TextStyle(
                          fontSize: 24,
                          color: Colors.white.withOpacity(0.9),
                          fontWeight: FontWeight.w900,
                          letterSpacing: 2.0,
                          shadows: const [Shadow(blurRadius: 10, color: Colors.black45, offset: Offset(0, 2))],
                        ),
                      ),
                      if (_snoozeTargetTime == null) ...[
                        const SizedBox(height: 8),
                        Text(
                          DateFormat('h:mm').format(DateTime.now()),
                          style: const TextStyle(
                            fontSize: 100,
                            color: Colors.white,
                            fontWeight: FontWeight.w300,
                            height: 1.0,
                            shadows: [Shadow(blurRadius: 15, color: Colors.black38, offset: Offset(0, 4))],
                          ),
                        ),
                        Text(
                          DateFormat(AppLocalizations.of(context)!.dateFormatMdyE, AppLocalizations.of(context)!.localeName).format(DateTime.now()),
                          style: TextStyle(
                            fontSize: 22,
                            color: Colors.white.withOpacity(0.9),
                            fontWeight: FontWeight.w400,
                            shadows: const [Shadow(blurRadius: 8, color: Colors.black38, offset: Offset(0, 2))],
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              
              if (_snoozeTargetTime != null)
                Builder(
                  builder: (context) {
                    final now = DateTime.now();
                    final target = _snoozeTargetTime!;
                    final seconds = target.difference(now).inSeconds;
                    final remainingSeconds = seconds < 0 ? 0 : seconds;
                    final mm = (remainingSeconds ~/ 60).toString().padLeft(2, '0');
                    final ss = (remainingSeconds % 60).toString().padLeft(2, '0');

                    final alarm = _alarm!;
                    final l10n = AppLocalizations.of(context)!;
                    final remainingCountText = _snoozeRemainingAfterTap == null
                        ? ''
                        : (() {
                            if (alarm.maxSnoozeCount == 999) {
                              return l10n.snoozeMinutesUnlimited(alarm.snoozeInterval.toString());
                            }
                            final maxCount = alarm.maxSnoozeCount;
                            final remainingAfterTap = _snoozeRemainingAfterTap!;
                            // 버튼(탭 전)과 같은 '남은 횟수' 기준으로 표시한다.
                            // 이전에는 maxCount - remainingAfterTap 을 표시해
                            // 탭 직후 카운터가 1 줄어든 것처럼 보이는 불일치가 있었다.
                            final clampedRemaining = remainingAfterTap < 0
                                ? 0
                                : (remainingAfterTap > maxCount ? maxCount : remainingAfterTap);
                            return l10n.snoozeMinutesCount(alarm.snoozeInterval.toString(), clampedRemaining, maxCount);
                          })();

                    return Expanded(
                      child: Column(
                        children: [
                          const SizedBox(height: 40), // Z 아이콘 삭제 후 상단 여백 확보
                          Text(
                            '$mm:$ss',
                            style: const TextStyle(
                              fontSize: 80,
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              height: 1.0,
                              shadows: [Shadow(blurRadius: 15, color: Colors.black38, offset: Offset(0, 4))],
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (remainingCountText.isNotEmpty)
                            Text(
                              remainingCountText,
                              style: TextStyle(
                                fontSize: 18,
                                color: Colors.white.withOpacity(0.9),
                                fontWeight: FontWeight.w600,
                                shadows: const [Shadow(blurRadius: 8, color: Colors.black38, offset: Offset(0, 2))],
                              ),
                            ),
                          const Spacer(),
                          if (TestAdPlacementCard.isEnabled && !AdService.isSubscriber)
                            TestAdPlacementCard(
                              slotName: 'ringing_snooze_native',
                              height: 215,
                              margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
                              backgroundColor: _getContrastColor().withOpacity(_getContrastColor() == Colors.white ? 0.3 : 0.1),
                              border: Border.all(color: _getContrastColor().withOpacity(0.5), width: 1.2),
                            ),
                          ],
                        ),
                      );
                  },
                ),

              if (_snoozeTargetTime == null)
                const Spacer(), // 중간 공간을 모두 차지하여 아래 요소들을 바닥으로 밀어냄

              // Bottom Group: Snooze Button + Mission Button
              Padding(
                padding: const EdgeInsets.only(bottom: 20, left: 24, right: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (TestAdPlacementCard.isEnabled && !AdService.isSubscriber && _snoozeTargetTime == null)
                      TestAdPlacementCard(
                        slotName: 'ringing_actions_native',
                        height: 215,
                        margin: const EdgeInsets.only(bottom: 24),
                        backgroundColor: _getContrastColor().withOpacity(_getContrastColor() == Colors.white ? 0.3 : 0.1),
                        border: Border.all(color: _getContrastColor().withOpacity(0.5), width: 1.2),
                      ),

                    // 버튼 레이아웃 (미루기 + 미션 시작)
                    Row(
                      children: [
                        // 알람 미루기 버튼
                        if (_snoozeTargetTime == null && (_alarm!.snoozeInterval > 0 && _alarm!.maxSnoozeCount > 0) &&
                            (() {
                              final bool isFirstSnooze = !_alarm!.id.endsWith('_snooze');
                              final int currentRemaining = isFirstSnooze
                                  ? _alarm!.maxSnoozeCount
                                  : (_alarm!.remainingSnoozeCount > 0 ? _alarm!.remainingSnoozeCount : 0);
                              return currentRemaining > 0;
                            })())
                          Expanded(
                            child: SizedBox(
                              height: 56,
                              child: OutlinedButton(
                                onPressed: () async {
                                  final alarm = _alarm;
                                  if (alarm == null) return;

                                  final bool isFirstSnooze = !alarm.id.endsWith('_snooze');
                                  final int currentRemaining = isFirstSnooze
                                      ? alarm.maxSnoozeCount
                                      : (alarm.remainingSnoozeCount > 0 ? alarm.remainingSnoozeCount : 0);
                                  
                                  final int newRemainingCount = (alarm.maxSnoozeCount == 999)
                                      ? 999
                                      : currentRemaining - 1;

                                  final now = DateTime.now();
                                  final targetTime = DateTime(
                                    now.year,
                                    now.month,
                                    now.day,
                                    now.hour,
                                    now.minute,
                                    now.second,
                                  ).add(Duration(minutes: alarm.snoozeInterval));
                                  setState(() {
                                    _snoozeTargetTime = targetTime;
                                    _snoozeRemainingAfterTap = newRemainingCount < 0 ? 0 : newRemainingCount;
                                  });

                                  await _clearPendingAlarmFlag();
                                  await _stopAlarm();

                                  final stableId = AlarmSchedulerService.getStableId(widget.alarmId);
                                  await NotificationService().cancelNotification(stableId);

                                  await AlarmSchedulerService.snoozeAlarm(alarm, snoozeTime: targetTime);
                                },
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: _getContrastColor() == Colors.white ? Colors.black : Colors.white,
                                  side: BorderSide(
                                    color: _getContrastColor().withOpacity(0.5),
                                    width: 1.2,
                                  ),
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16), // 28 -> 16으로 변경
                                  ),
                                  backgroundColor: _getContrastColor(),
                                ),
                                child: (() {
                                  final bool isFirstSnooze = !_alarm!.id.endsWith('_snooze');
                                  final int maxCount = _alarm!.maxSnoozeCount;
                                  final int currentRemaining = isFirstSnooze
                                      ? maxCount
                                      : (_alarm!.remainingSnoozeCount > 0 ? _alarm!.remainingSnoozeCount : 0);
                                  final int minutes = _alarm!.snoozeInterval;
                                  final textColor = _getContrastColor() == Colors.white ? Colors.black : Colors.white;

                                  final l10n = AppLocalizations.of(context)!;

                                  return FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      maxCount == 999
                                          ? l10n.snoozeMinutesUnlimited(minutes.toString())
                                          : l10n.snoozeMinutesCount(minutes.toString(), currentRemaining, maxCount),
                                      style: TextStyle(
                                        color: textColor,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  );
                                })(),
                              ),
                            ),
                          ),
                        
                        // 간격
                        if (_snoozeTargetTime == null && (_alarm!.snoozeInterval > 0 && _alarm!.maxSnoozeCount > 0) &&
                            (() {
                              final bool isFirstSnooze = !_alarm!.id.endsWith('_snooze');
                              final int currentRemaining = isFirstSnooze
                                  ? _alarm!.maxSnoozeCount
                                  : (_alarm!.remainingSnoozeCount > 0 ? _alarm!.remainingSnoozeCount : 0);
                              return currentRemaining > 0;
                            })())
                          const SizedBox(width: 12),

                        // 미션 시작 버튼
                        Expanded(
                          child: SizedBox(
                            height: 56,
                            child: ElevatedButton(
                              onPressed: () async {
                                if (_alarm!.missionType == MissionType.none) {
                                  debugPrint('[AlarmRingingScreen] Turning off simple alarm via robust handler...');
                                  await _handleAlarmCompletion();
                                  if (context.mounted) {
                                    _closeToMain(showAdAfterClose: true);
                                  }
                                } else {
                                  _startMission();
                                }
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _getContrastColor(),
                                foregroundColor: _getContrastColor() == Colors.white ? Colors.black : Colors.white,
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16), // 28 -> 16으로 변경
                                  side: BorderSide(
                                    color: _getContrastColor().withOpacity(0.5),
                                    width: 1.2,
                                  ),
                                ),
                                elevation: 0,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _alarm!.missionType == MissionType.none 
                                      ? AppLocalizations.of(context)!.turnOffAlarm
                                      : AppLocalizations.of(context)!.startMission, 
                                  style: TextStyle(
                                    color: _getContrastColor() == Colors.white ? Colors.black : Colors.white,
                                    fontSize: 18, 
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
                ],
              ),
            ),
          ],
        ),
  ),
);
}

  void _startMission() async {
    if (_alarm == null) return;
    if (_isMissionStarted) return; // Prevent double taps
    _isMissionStarted = true;
    if (_snoozeTargetTime != null) {
      setState(() {
        _snoozeTargetTime = null;
        _snoozeRemainingAfterTap = null;
      });
    }

    final MissionType type = _alarm!.missionType;
    final List<String>? refPaths = _alarm!.referenceImagePaths;

    Widget nextScreen;
    switch (type) {
      case MissionType.math:
        nextScreen = MathMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.fortune:
        nextScreen = FortuneMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.shake:
        nextScreen = ShakeMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.fortuneCatch:
        nextScreen = FortuneCatchMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.numberOrder:
        nextScreen = NumberOrderMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.hiddenButton:
        nextScreen = HiddenButtonMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.tapSprint:
        nextScreen = TapSprintMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.leftRight:
        nextScreen = LeftRightMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.walk:
        nextScreen = WalkMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.faceDetection:
        nextScreen = FaceDetectionMissionScreen(alarmId: widget.alarmId);
        break;
      case MissionType.none:
        nextScreen = SimpleAlarmScreen(alarmId: widget.alarmId);
        break;
      // Camera missions
      case MissionType.cameraSink:
      case MissionType.cameraRefrigerator:
      case MissionType.cameraFace:
      case MissionType.cameraScale:
      case MissionType.cameraOther:
        nextScreen = MissionCameraScreen(
          missionType: type,
          referenceImagePaths: refPaths, // Pass list
          alarmId: widget.alarmId
        );
        break;
      case MissionType.supplement:
        nextScreen = SupplementMissionScreen(alarmId: widget.alarmId);
        break;
      default:
        nextScreen = SimpleAlarmScreen(alarmId: widget.alarmId);
    }

    debugPrint('[AlarmRingingScreen] Starting mission: $type');

    await _setMissionActive(true);
    await _clearPendingAlarmFlag();

    await _pauseAlarmRingingForMission();

    try {
      final String originalId = widget.alarmId.replaceAll('_snooze', '');
      final box = await Hive.openBox<AlarmModel>('alarms');
      // base 기준으로 취소해야 스누즈 OS + Hive 행이 함께 정리된다.
      // (스누즈 entry로 cancel하면 OS만 취소되고 Hive 행이 고아로 남음)
      final baseAlarm = box.get(originalId);
      if (baseAlarm != null) {
        debugPrint('[AlarmRingingScreen] Cancelling auto-snooze for mission duration.');
        await AlarmSchedulerService.cancelAlarm(baseAlarm, cancelMain: false, cancelSnooze: true);
      }
      // 벨트 앤 서스펜더: 스누즈 행 잔재 직접 삭제
      try {
        final String snoozeId = '${originalId}_snooze';
        if (box.containsKey(snoozeId)) await box.delete(snoozeId);
        await box.flush();
      } catch (_) {}
    } catch (e) {
      debugPrint('Error cancelling snooze for mission: $e');
    }

    if (!mounted) return;

    // 미션 화면 실행 (2분 무반응 시 'timeout'을 반환하도록 각 미션 화면 수정 필요)
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => nextScreen),
    );

    debugPrint('[AlarmRingingScreen] Mission screen returned result: $result');

    _isMissionStarted = false;

    if (result == 'timeout') {
      await _setMissionActive(false);
      // 2분간 활동 없음 -> 알람 미루기
      debugPrint('[AlarmRingingScreen] Mission timeout - Resetting snooze and re-ringing');
      
      // 스누즈 횟수 초기화 (사용자 요청: 미션 실패 시 1회부터 다시 시작)
      final String originalId = widget.alarmId.replaceAll('_snooze', '');
      
      try {
        final alarmBox = await Hive.openBox<AlarmModel>('alarms');
        final mainAlarm = alarmBox.get(originalId);
        if (mainAlarm != null) {
          // 메인 알람의 남은 횟수를 최대로 초기화하여 저장
          final updatedAlarm = mainAlarm.copyWith(remainingSnoozeCount: mainAlarm.maxSnoozeCount);
          await alarmBox.put(originalId, updatedAlarm);
          
          // 현재 로컬 객체도 업데이트
          if (mounted) {
            setState(() {
              _alarm = updatedAlarm;
            });
          }
          
          // 2. 이미 예약된 다음 스누즈가 있다면 취소 (새로 예약은 아래에서 수행)
          final String snoozeId = '${originalId}_snooze';
          final snoozeAlarm = alarmBox.get(snoozeId);
          if (snoozeAlarm != null) {
            await AlarmSchedulerService.cancelAlarm(snoozeAlarm);
          }
        }
      } catch (e) {
        debugPrint('Error resetting snooze count: $e');
      }

      // 소리/진동 다시 시작
      await _ensureForegroundServiceRunning();
      // 미션 중에 멈췄던 볼륨 상한 타이머를 재개한다.
      _startVolumeEnforcement();
      _playAlarm();
      
      // 다시 스누즈 예약 (활동 없을 때를 대비)
      _scheduleNextSnoozeIfNeeded();

    } else if (result == true) {
      // 미션 성공!
      debugPrint('[AlarmRingingScreen] Mission Success! Completing alarm.');
      
      if (_alarm != null) {
        // 미션 성공 시 재울림 방지 로직 실행 (이제 내부에서 미션 완료 처리도 수행)
        await _handleAlarmCompletion();
        await _setMissionActive(false);
        
        if (context.mounted) {
          _closeToMain(showAdAfterClose: true);
        }
      }
    } else {
      await _setMissionActive(false);
      // 뒤로가기 등으로 미션을 완료하지 않고 돌아온 경우 알람 다시 재생
      if (mounted) {
        await _ensureForegroundServiceRunning();
        _startVolumeEnforcement();
        _playAlarm();
        _scheduleNextSnoozeIfNeeded();
      }
    }
  }
}
