import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tts/edge/edge_ssml.dart' show edgeShortName, isEdgeVoiceId;
import '../tts/speech_engine.dart';
import 'listen_settings.dart';
import 'script.dart';
import 'script_builder.dart';

/// 听书播放控制器：特征剧本 + 用户自建角色 → TTS 引擎。
///
/// - 角色与规则完全来自 [settings]（旁白固定第一，其余用户创建）；
/// - 说话人优先级：逐句人工 override > 特征规则 > 旁白；
/// - 顺滑播放：
///   * 云端进入页面即后台预合成后续几句，播放中始终维持 [prefetchAhead] 句预取窗口；
///   * 本机系统语音在引擎支持 [SpeechQueueEngine] 时走原生队列（Android QUEUE_ADD /
///     浏览器 speechSynthesis 队列），一次排进多句连续念，字幕随各句 start 事件推进。
class ListenController extends ChangeNotifier {
  ListenController({
    required this.bookId,
    required this.chapterTitles,
    required this.chapterContents,
    required this.engine,
    this.initialChapter = 0,
    this.initialOffset = 0,
    this.onPositionChanged,
    this.store = const ListenSettingsStore(),
    this.autoPlay = false,
  });

  final String bookId;
  final List<String> chapterTitles;
  final List<String> chapterContents;
  final SpeechEngine engine;
  final int initialChapter;
  final int initialOffset;

  /// 当前朗读到的位置（章节序号、章节内字符偏移），跟随每句变化。
  final void Function(int chapter, int offset)? onPositionChanged;
  final ListenSettingsStore store;

  /// 配音稿与引擎就绪后自动开播。
  final bool autoPlay;

  /// 云端预取窗口：当前句之外始终保持后面 4 句已提交合成/落盘。
  static const int prefetchAhead = 4;

  /// 非原生队列模式下的句间停顿（本机原生队列由系统 TTS 自己无缝衔接，不加这段）。
  static const int sameSpeakerGapMs = 30;
  static const int crossSpeakerGapMs = 80;

  /// 本机原生队列最多同时排进引擎的句数。
  static const int nativeQueueDepth = 4;

  // ---- 公开状态 ----
  ScriptBook? script;
  bool analyzing = true;
  bool engineLoading = true;
  TtsSnapshot? snapshot;
  String? notice;
  String? playError;
  ListenSettings settings = const ListenSettings();

  /// 刚有句子因云端失败被本机语音兜底朗读（界面据此提示）。
  bool usingFallback = false;

  bool playing = false;
  bool speaking = false;
  bool previewing = false;
  String? previewingRoleId;
  int cursor = 0;

  /// 当前句已读进度 0–1（按字数与语速估算，供收音机指针缓动）。
  double sentenceProgress = 0;

  /// 定时关闭（分钟，0 = 关）。
  int sleepMinutes = 0;

  List<ScriptSegment> _lines = const [];
  final Map<int, int> _chapterFirstLine = {};
  StreamSubscription<SpeechEvent>? _sub;
  Future<void>? _initFuture;
  bool _disposed = false;
  bool _started = false;
  int _roleIdSeq = 0;
  int _ruleIdSeq = 0;

  Timer? _gapTimer;
  Timer? _tickTimer;
  Timer? _sleepTimer;
  String? _activeUtterance;
  bool _activeWantsCloud = false;
  int _utteranceSeq = 0;
  int _elapsedMs = 0;
  int _speechChars = 0;
  double _speechRate = 1.0;
  double _lastNotifiedProgress = -1;

  // 本机原生队列播放状态
  bool _nativeQueueMode = false;
  final List<String> _nativePendingIds = <String>[];
  final Map<String, int> _nativeIdToLine = <String, int>{};
  int _lastQueuedLineIndex = -1;

  // 特征匹配预览缓存（避免声线台滚动时反复扫全书）
  final Map<String, int> _rulePreviewCache = <String, int>{};

  // ---- 只读访问器 ----

  bool get initialized => _started;
  bool get ready => script != null && !analyzing && snapshot != null;

  /// 引擎可用且配音稿就绪。
  bool get canSpeak => snapshot?.ready ?? false;

  /// 是否需要提示用户处理 TTS（不可用 / 没有中文语音）。
  bool get engineProblem =>
      !engineLoading && (snapshot == null || !snapshot!.ready);

  String get engineMessage =>
      snapshot?.message ??
      (engineLoading ? '正在检查语音引擎…' : '语音合成不可用');

  /// 特征匹配是否开启。
  bool get castActive => settings.castEnabled;

  /// 当前引擎有没有云端音色（Android 有；Web 预览没有）。
  bool get cloudAvailable => snapshot?.hasCloud ?? false;

  /// 实际生效的声线来源：设置选云端但设备没有云端音色时，退回本机系统语音。
  VoiceSource get effectiveVoiceSource =>
      settings.voiceSource == VoiceSource.cloud && cloudAvailable
          ? VoiceSource.cloud
          : VoiceSource.system;

  /// 云端失败降级中（并且当前仍选的是云端来源）。
  bool get fallbackActive =>
      usingFallback && effectiveVoiceSource == VoiceSource.cloud;

  List<ScriptSegment> get lines => _lines;
  int get lineCount => _lines.length;
  int get chapterCount => chapterContents.length;

  ScriptSegment? get currentSegment =>
      _lines.isEmpty ? null : _lines[cursor.clamp(0, _lines.length - 1)];

  int get currentChapter => currentSegment?.chapter ?? 0;

  String get currentChapterTitle {
    final c = currentChapter;
    return c >= 0 && c < chapterTitles.length ? chapterTitles[c] : '';
  }

  double get bookProgress {
    if (_lines.isEmpty) return 0;
    return (cursor + sentenceProgress.clamp(0.0, 1.0)) / _lines.length;
  }

  int chapterFirstLine(int chapter) {
    if (_lines.isEmpty) return 0;
    final exact = _chapterFirstLine[chapter];
    if (exact != null) return exact;
    for (var c = chapter + 1; c < chapterContents.length; c++) {
      final i = _chapterFirstLine[c];
      if (i != null) return i;
    }
    return _lines.length - 1;
  }

  // ---- 角色与声线查询 ----

  String displayNameForRole(String roleId) =>
      settings.roleById(roleId)?.name ??
      (roleId == narratorId ? '旁白' : '旁白');

  RoleGender genderForRole(String roleId) =>
      settings.roleById(roleId)?.gender ?? RoleGender.unknown;

  /// 用户角色表顺序（旁白在第一个），用于声线面板与逐句改人。
  List<String> get allRoleIds => [for (final r in settings.roles) r.id];

  /// 本句实际使用的说话人：逐句人工 override（最高优先）> 特征规则 > 旁白。
  String effectiveSpeaker(int flatIndex) {
    if (flatIndex < 0 || flatIndex >= _lines.length) return narratorId;
    final seg = _lines[flatIndex];
    final override = settings.overrides[seg.key];
    if (override != null &&
        override.isNotEmpty &&
        settings.roleById(override) != null) {
      return override;
    }
    if (!settings.castEnabled) return narratorId;
    if (settings.roleById(seg.speakerId) != null) return seg.speakerId;
    return narratorId;
  }

  bool isOverridden(int flatIndex) =>
      _lines.isNotEmpty &&
      flatIndex >= 0 &&
      flatIndex < _lines.length &&
      settings.overrides.containsKey(_lines[flatIndex].key);

  RoleVoice roleVoice(String roleId) {
    final saved = settings.voices[roleId];
    if (saved != null) return saved;
    return defaultRoleVoice(roleId, genderForRole(roleId));
  }

  int matchedLineCount(String ruleId) {
    var n = 0;
    for (final s in _lines) {
      if (s.matchedRuleId == ruleId) n++;
    }
    return n;
  }

  int previewRuleMatchCount(String left, String right) {
    final l = left.trim();
    if (l.isEmpty) return 0;
    final key = '$l\u0000$right';
    return _rulePreviewCache.putIfAbsent(
        key, () => countFeatureMatches(chapterContents, l, right));
  }

  List<ScriptSegment> sampleLinesForRule(String ruleId, {int limit = 3}) {
    final out = <ScriptSegment>[];
    for (final s in _lines) {
      if (s.matchedRuleId == ruleId) {
        out.add(s);
        if (out.length >= limit) break;
      }
    }
    return out;
  }

  // ---- 初始化 ----

  Future<void> initialize() => _initFuture ??= _doInit();

  Future<void> _doInit() async {
    _started = true;
    _sub = engine.events.listen(_onEngineEvent);
    try {
      settings = await store.load(bookId);
    } catch (_) {
      settings = const ListenSettings();
    }
    if (_disposed) return;
    notifyListeners();

    // 先同步分句，再等引擎音色探测完成，保证 initialize() 返回时 ready/canSpeak 已确定。
    _loadScript();
    _applyInitialCursor();
    notifyListeners();
    await _initEngine();
    if (_disposed) return;
    if (autoPlay && canSpeak) {
      await play();
    }
  }

  Future<void> _initEngine() async {
    engineLoading = true;
    if (!_disposed) notifyListeners();
    TtsSnapshot snap;
    try {
      snap = await engine.init();
    } catch (e) {
      snap = TtsSnapshot(
        availability: TtsAvailability.unavailable,
        message: '语音引擎初始化失败：$e',
      );
    }
    if (_disposed) return;
    snapshot = snap;
    engineLoading = false;
    usingFallback = false;
    if (!snap.ready) {
      notice = snap.message ?? '语音合成不可用';
    } else {
      final msg = snap.message;
      notice = (msg != null && msg.isNotEmpty) ? msg : null;
    }
    notifyListeners();
    // 引擎音色就绪后再发一轮预取，保证缓存键里的音色是最终生效音色。
    if (!playing) _prefetchWindow(includeCurrent: true, clearQueueFirst: true);
  }

  void _loadScript() {
    analyzing = true;
    try {
      final result = buildFeatureScript(chapterContents, settings);
      script = result;
      _rebuildLines(result);
      _rulePreviewCache.clear();
    } catch (e) {
      script = null;
      _lines = const [];
      playError = '分句失败：$e';
    }
    analyzing = false;
  }

  void _rebuildLines(ScriptBook book) {
    final lines = <ScriptSegment>[];
    _chapterFirstLine.clear();
    for (final ch in book.chapters) {
      _chapterFirstLine[ch.index] = lines.length;
      lines.addAll(ch.segments);
    }
    _lines = lines;
  }

  void _applyInitialCursor() {
    if (_lines.isEmpty) {
      cursor = 0;
      return;
    }
    final chapter = initialChapter.clamp(0, chapterContents.length - 1);
    var idx = -1;
    for (var i = 0; i < _lines.length; i++) {
      final s = _lines[i];
      if (s.chapter < chapter) continue;
      if (s.chapter > chapter) break;
      if (s.end > initialOffset) {
        idx = i;
        break;
      }
    }
    if (idx < 0) {
      idx = chapterFirstLine(chapter + 1);
      if (idx <= 0 && _lines.isNotEmpty) idx = _lines.length - 1;
    }
    cursor = idx.clamp(0, _lines.length - 1);
  }

  // ---- 播放控制 ----

  bool get _canUseNativeQueue =>
      engine is SpeechQueueEngine && effectiveVoiceSource == VoiceSource.system;

  Future<void> play() async {
    if (_lines.isEmpty) return;
    if (!canSpeak) {
      notice = snapshot?.message ?? '语音合成不可用';
      notifyListeners();
      return;
    }
    if (previewing) {
      previewing = false;
      previewingRoleId = null;
    }
    playing = true;
    playError = null;
    notifyListeners();
    await _speakCurrent();
  }

  Future<void> pause() async {
    playing = false;
    speaking = false;
    previewing = false;
    previewingRoleId = null;
    _gapTimer?.cancel();
    _cancelTick();
    _resetNativeQueueState();
    _activeUtterance = null;
    notifyListeners();
    await engine.stop();
  }

  Future<void> togglePlay() async {
    if (playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> nextSentence() async {
    if (_lines.isEmpty) return;
    if (cursor >= _lines.length - 1) {
      if (playing) await pause();
      return;
    }
    cursor++;
    await _afterManualMove();
  }

  Future<void> previousSentence() async {
    if (_lines.isEmpty || cursor <= 0) return;
    cursor--;
    await _afterManualMove();
  }

  /// 跳到某一句（点字幕或目录）。
  Future<void> seekToLine(int index, {bool? autoPlay}) async {
    if (_lines.isEmpty) return;
    cursor = index.clamp(0, _lines.length - 1);
    if (autoPlay == true && !playing) playing = true;
    await _afterManualMove();
  }

  Future<void> jumpToChapter(int chapter) async {
    if (_lines.isEmpty) return;
    await seekToLine(chapterFirstLine(chapter));
  }

  void _resetNativeQueueState() {
    _nativeQueueMode = false;
    _nativePendingIds.clear();
    _nativeIdToLine.clear();
    _lastQueuedLineIndex = -1;
  }

  Future<void> _afterManualMove() async {
    _gapTimer?.cancel();
    _cancelTick();
    speaking = false;
    sentenceProgress = 0;
    _lastNotifiedProgress = -1;
    previewing = false;
    previewingRoleId = null;
    _resetNativeQueueState();
    _activeUtterance = null;
    _notifyPosition();
    notifyListeners();
    await engine.stop();
    _prefetchWindow(includeCurrent: true, clearQueueFirst: true);
    if (playing && !_disposed) {
      await _speakCurrent();
    }
  }

  Future<void> _speakCurrent() async {
    if (!playing || _disposed || _lines.isEmpty) return;
    _gapTimer?.cancel();
    final index = cursor.clamp(0, _lines.length - 1);

    if (_canUseNativeQueue) {
      await _startNativeQueue(index);
      return;
    }

    final request = _requestForIndex(index, 'listen-${++_utteranceSeq}');
    _activeUtterance = request.utteranceId;
    _activeWantsCloud = isEdgeVoiceId(request.voiceId);
    _speechChars = segSpeechChars(index);
    _speechRate = request.rate;
    _elapsedMs = 0;
    sentenceProgress = 0;
    _lastNotifiedProgress = -1;
    speaking = false;
    previewing = false;
    previewingRoleId = null;
    _notifyPosition();
    notifyListeners();
    _prefetchWindow();
    try {
      await engine.speak(request);
    } catch (e) {
      if (_activeUtterance == request.utteranceId) {
        playError = '朗读启动失败：$e';
        playing = false;
        speaking = false;
        _cancelTick();
        notifyListeners();
      }
    }
  }

  int segSpeechChars(int index) => _lines[index].text.length;

  // ---- 本机原生队列播放 ----

  Future<void> _startNativeQueue(int startIndex) async {
    if (engine is! SpeechQueueEngine) return;
    _resetNativeQueueState();
    _nativeQueueMode = true;
    previewing = false;
    previewingRoleId = null;
    speaking = false;
    sentenceProgress = 0;
    _lastNotifiedProgress = -1;
    _notifyPosition();
    notifyListeners();
    try {
      await engine.stop();
    } catch (_) {}
    if (!playing || _disposed) {
      _resetNativeQueueState();
      return;
    }
    _lastQueuedLineIndex = startIndex - 1;
    if (engine case final SpeechQueueEngine qe) {
      _fillNativeQueue(qe, startIndex, initial: true);
    }
  }

  /// 把队列从 [_lastQueuedLineIndex] 之后补齐到 [nativeQueueDepth] 句。
  /// 所有 bookkeeping 同步完成再 await 通道，避免连续事件并发重排同一句。
  void _fillNativeQueue(SpeechQueueEngine qe, int startIndex,
      {bool initial = false}) {
    while (_nativePendingIds.length < nativeQueueDepth) {
      final nextIdx = _lastQueuedLineIndex + 1;
      if (nextIdx >= _lines.length || nextIdx < startIndex) break;
      final request = _requestForIndex(
          nextIdx, 'listen-${++_utteranceSeq}');
      if (isEdgeVoiceId(request.voiceId)) break; // 遇到云端句交给云端链路
      _lastQueuedLineIndex = nextIdx;
      _nativePendingIds.add(request.utteranceId);
      _nativeIdToLine[request.utteranceId] = nextIdx;
      if (initial && _nativePendingIds.length == 1) {
        _activeUtterance = request.utteranceId;
        _activeWantsCloud = false;
        _speechChars = segSpeechChars(nextIdx);
        _speechRate = request.rate;
        unawaited(qe.startQueue(request));
      } else {
        unawaited(qe.enqueue(request));
      }
    }
  }

  void _handleNativeQueueEvent(SpeechEvent event) {
    final lineIdx = _nativeIdToLine[event.utteranceId];
    if (lineIdx == null) return; // 旧队列的迟到事件，忽略
    final id = event.utteranceId;
    switch (event.type) {
      case SpeechEventType.start:
        _activeUtterance = id;
        _activeWantsCloud = false;
        cursor = lineIdx;
        usingFallback = false;
        speaking = true;
        _speechChars = segSpeechChars(lineIdx);
        final rv = roleVoice(effectiveSpeaker(lineIdx));
        _speechRate = (rv.rate * settings.rate).clamp(0.5, 2.5).toDouble();
        _elapsedMs = 0;
        sentenceProgress = 0;
        _lastNotifiedProgress = -1;
        _startTick();
        _notifyPosition();
        _prefetchWindow();
        notifyListeners();
        break;
      case SpeechEventType.complete:
        _nativePendingIds.remove(id);
        _nativeIdToLine.remove(id);
        _cancelTick();
        if (!playing || !_nativeQueueMode) {
          speaking = false;
          notifyListeners();
          return;
        }
        if (_activeUtterance == id) speaking = false;
        sentenceProgress = 1;
        if (engine case final SpeechQueueEngine qe when _nativeQueueMode) {
          _fillNativeQueue(qe, cursor);
        }
        if (_nativePendingIds.isEmpty) {
          // 后面没有已排队的句子了（到全书末尾，或下一句要走云端单句链路）。
          _resetNativeQueueState();
          if (lineIdx + 1 >= _lines.length) {
            playing = false;
            speaking = false;
            sentenceProgress = 1;
            notifyListeners();
          } else {
            cursor = lineIdx + 1;
            unawaited(_speakCurrent());
          }
        } else {
          notifyListeners();
        }
        break;
      case SpeechEventType.error:
        _nativePendingIds.remove(id);
        _nativeIdToLine.remove(id);
        speaking = false;
        _cancelTick();
        playError = event.message ?? '朗读出错';
        playing = false;
        _resetNativeQueueState();
        notifyListeners();
        break;
      case SpeechEventType.stopped:
        if (_activeUtterance == id) {
          speaking = false;
          _cancelTick();
          notifyListeners();
        }
        break;
    }
  }

  // ---- 请求组装与预取 ----

  SpeechRequest _requestForIndex(int index, String id) {
    final seg = _lines[index];
    final speaker = effectiveSpeaker(index);
    final rv = roleVoice(speaker);
    final rate = (rv.rate * settings.rate).clamp(0.5, 2.5).toDouble();
    final voiceId = pickVoiceId(speaker, rv);
    final localVoiceId =
        pickVoiceIdForSource(speaker, rv, VoiceSource.system);
    return SpeechRequest(
      utteranceId: id,
      text: seg.text,
      voiceId: voiceId,
      fallbackVoiceId: localVoiceId,
      pitch: rv.pitch,
      rate: rate,
      volume: 1.0,
    );
  }

  /// 提前让云端引擎合成后续 [prefetchAhead] 句。
  void _prefetchWindow({bool includeCurrent = false, bool clearQueueFirst = false}) {
    final e = engine;
    if (e case final SpeechPrefetchQueueControl ctrl when clearQueueFirst) {
      ctrl.clearQueuedPrefetches();
    }
    if (e is! SpeechPrefetcher) return;
    final start = includeCurrent ? cursor : cursor + 1;
    final end = (cursor + prefetchAhead).clamp(0, _lines.length - 1);
    // includeCurrent=true 时范围是 cursor..cursor+prefetchAhead（当前句 + 后 4 句）。
    for (var i = start; i <= end; i++) {
      if (i < 0 || i >= _lines.length) continue;
      if (e case final SpeechPrefetcher pf) {
        pf.prefetch(_requestForIndex(i, 'prefetch-$i'));
      }
    }
  }

  int _roleSeed(String roleId) {
    var seed = 0;
    for (final c in roleId.codeUnits) {
      seed = (seed * 31 + c) & 0x7fffffff;
    }
    return seed;
  }

  String? pickVoiceId(String roleId, RoleVoice rv) =>
      pickVoiceIdForSource(roleId, rv, effectiveVoiceSource);

  String? pickVoiceIdForSource(
      String roleId, RoleVoice rv, VoiceSource source) {
    final snap = snapshot;
    if (snap == null) return null;
    if (source == VoiceSource.cloud) {
      final cloudVoices = snap.cloudVoices;
      if (cloudVoices.isEmpty) return null;
      return _pickCloudVoiceId(roleId, rv, cloudVoices);
    }
    final voices = snap.systemVoices;
    if (voices.isEmpty) return null;
    if (rv.voiceId.isNotEmpty &&
        voices.any((v) => v.id == rv.voiceId)) {
      return rv.voiceId;
    }
    final gender = genderForRole(roleId);
    var candidates = voices;
    if (gender != RoleGender.unknown) {
      final wantFemale = gender == RoleGender.female;
      final matched =
          voices.where((v) => v.femaleHint == wantFemale).toList();
      if (matched.isNotEmpty) candidates = matched;
    }
    if (roleId == narratorId && voices.length > 1) {
      final male = voices.where((v) => v.femaleHint == false).toList();
      if (male.isNotEmpty) return male.first.id;
    }
    return candidates[_roleSeed(roleId) % candidates.length].id;
  }

  String _pickCloudVoiceId(
      String roleId, RoleVoice rv, List<TtsVoice> voices) {
    final wanted = rv.cloudVoiceId;
    if (wanted.isNotEmpty) {
      for (final v in voices) {
        if (v.id == wanted || edgeShortName(v.id) == wanted) return v.id;
      }
    }
    final standard = voices.where((v) => v.locale == 'zh-CN').toList();
    final pool = standard.isNotEmpty ? standard : voices;
    if (roleId == narratorId) {
      for (final v in pool) {
        if (v.id == 'edge:zh-CN-YunyangNeural') return v.id;
      }
      final males = pool.where((v) => v.femaleHint == false).toList();
      if (males.isNotEmpty) return males.first.id;
      return pool.first.id;
    }
    final gender = genderForRole(roleId);
    switch (gender) {
      case RoleGender.female:
        final matched = pool.where((v) => v.femaleHint == true).toList();
        final candidates = matched.isNotEmpty ? matched : pool;
        return candidates[_roleSeed(roleId) % candidates.length].id;
      case RoleGender.male:
        final matched = pool.where((v) => v.femaleHint == false).toList();
        final candidates = matched.isNotEmpty ? matched : pool;
        return candidates[_roleSeed(roleId) % candidates.length].id;
      case RoleGender.unknown:
        final youth =
            pool.where((v) => v.id == 'edge:zh-CN-YunxiNeural').toList();
        final candidates = youth.isNotEmpty ? youth : pool;
        return candidates[_roleSeed(roleId) % candidates.length].id;
    }
  }

  Future<void> _onEngineEvent(SpeechEvent event) async {
    if (_disposed) return;
    final id = event.utteranceId;
    if (id.startsWith('preview-')) {
      if (id != _activeUtterance) return;
      if (event.type == SpeechEventType.complete ||
          event.type == SpeechEventType.error) {
        previewing = false;
        previewingRoleId = null;
        notifyListeners();
        if (playing && canSpeak) {
          _activeUtterance = null;
          await _speakCurrent();
        }
      }
      return;
    }
    if (_nativeQueueMode) {
      _handleNativeQueueEvent(event);
      return;
    }
    if (id != _activeUtterance) return;
    switch (event.type) {
      case SpeechEventType.start:
        speaking = true;
        if (event.fallback) {
          usingFallback = true;
        } else if (_activeWantsCloud) {
          usingFallback = false;
        }
        _elapsedMs = 0;
        _startTick();
        notifyListeners();
        break;
      case SpeechEventType.complete:
        speaking = false;
        _cancelTick();
        sentenceProgress = 1;
        notifyListeners();
        if (!playing) return;
        _scheduleNext();
        break;
      case SpeechEventType.error:
        speaking = false;
        _cancelTick();
        playError = event.message ?? '朗读出错';
        playing = false;
        notifyListeners();
        break;
      case SpeechEventType.stopped:
        speaking = false;
        _cancelTick();
        notifyListeners();
        break;
    }
  }

  void _scheduleNext() {
    _gapTimer?.cancel();
    final prevSpeaker = effectiveSpeaker(cursor);
    final nextIdx = cursor + 1;
    final gapMs = nextIdx < _lines.length &&
            effectiveSpeaker(nextIdx) != prevSpeaker
        ? crossSpeakerGapMs
        : sameSpeakerGapMs;
    _gapTimer = Timer(Duration(milliseconds: gapMs), () {
      if (_disposed || !playing) return;
      if (cursor + 1 >= _lines.length) {
        playing = false;
        speaking = false;
        sentenceProgress = 1;
        notifyListeners();
        return;
      }
      cursor++;
      _speakCurrent();
    });
  }

  void _startTick() {
    _cancelTick();
    _lastNotifiedProgress = -1;
    _tickTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_disposed || !speaking) return;
      _elapsedMs += 100;
      final est =
          (_speechChars.clamp(1, 100000) * 175) / _speechRate.clamp(0.5, 2.5);
      final p = (_elapsedMs / est).clamp(0.0, 0.97);
      if ((p - _lastNotifiedProgress).abs() >= 0.008) {
        _lastNotifiedProgress = p;
        sentenceProgress = p;
        notifyListeners();
      }
    });
  }

  void _cancelTick() {
    _tickTimer?.cancel();
    _tickTimer = null;
  }

  void _notifyPosition() {
    final seg = currentSegment;
    if (seg == null) return;
    onPositionChanged?.call(seg.chapter, seg.start);
  }

  // ---- 设置与持久化 ----

  Future<void> _save() async {
    try {
      await store.save(bookId, settings);
    } catch (_) {}
  }

  Future<void> setVoiceSource(VoiceSource source) async {
    if (settings.voiceSource == source) return;
    settings = settings.copyWith(voiceSource: source);
    usingFallback = false;
    _activeWantsCloud = false;
    await _save();
    notifyListeners();
    if (playing) {
      await _restartCurrent();
    } else {
      _prefetchWindow(includeCurrent: true, clearQueueFirst: true);
    }
  }

  Future<void> setCastEnabled(bool value) async {
    if (settings.castEnabled == value) return;
    settings = settings.copyWith(castEnabled: value);
    await _save();
    notifyListeners();
    if (playing) {
      await _restartCurrent();
    } else {
      _prefetchWindow(includeCurrent: true, clearQueueFirst: true);
    }
  }

  Future<void> setRate(double value) async {
    final r = value.clamp(0.75, 2.0);
    if ((settings.rate - r).abs() < 0.001) return;
    settings = settings.copyWith(rate: r);
    await _save();
    notifyListeners();
    if (playing) {
      await _restartCurrent();
    } else {
      _prefetchWindow(includeCurrent: true, clearQueueFirst: true);
    }
  }

  Future<void> setRoleVoice(String roleId, RoleVoice voice) async {
    final voices = Map<String, RoleVoice>.from(settings.voices);
    voices[roleId] = voice;
    settings = settings.copyWith(voices: voices);
    await _save();
    notifyListeners();
    if (playing && effectiveSpeaker(cursor) == roleId) {
      await _restartCurrent();
    } else {
      _prefetchWindow(clearQueueFirst: true);
    }
  }

  Future<void> resetRoleVoice(String roleId) async {
    if (!settings.voices.containsKey(roleId)) return;
    final voices = Map<String, RoleVoice>.from(settings.voices)..remove(roleId);
    settings = settings.copyWith(voices: voices);
    await _save();
    notifyListeners();
    if (playing && effectiveSpeaker(cursor) == roleId) {
      await _restartCurrent();
    }
  }

  Future<void> resetRoleVoices() async {
    settings = settings.copyWith(voices: const {});
    await _save();
    notifyListeners();
    if (playing) await _restartCurrent();
  }

  Future<void> retryEngine() async {
    playError = null;
    usingFallback = false;
    await _initEngine();
  }

  // ---- 角色 CRUD ----

  String _freshRoleId() =>
      'u_${++_roleIdSeq}_${DateTime.now().millisecondsSinceEpoch}';

  String _uniqueRoleName(String rawName) {
    var base = rawName.trim();
    if (base.isEmpty) base = '角色${settings.roles.length}';
    var candidate = base;
    var n = 2;
    while (settings.roles.any((r) => r.name == candidate)) {
      candidate = '$base($n)';
      n++;
    }
    return candidate;
  }

  /// 新建一个用户角色（自动配好预设声线，返回新角色方便立刻绑定规则）。
  Future<ListenRole> addRole(
    String name, {
    RoleGender gender = RoleGender.unknown,
    String presetId = 'neutral',
  }) async {
    final id = _freshRoleId();
    final role = ListenRole(
      id: id,
      name: _uniqueRoleName(name),
      gender: gender,
      order: settings.roles.length,
    );
    final roles = [...settings.roles, role];
    final voices = Map<String, RoleVoice>.from(settings.voices)
      ..[id] = voiceFromPreset(presetId);
    settings = settings.copyWith(roles: roles, voices: voices);
    await _save();
    notifyListeners();
    return role;
  }

  /// 重命名任意角色（包括旁白）。角色 id 不变，规则和逐句指定都不用动。
  Future<void> renameRole(String roleId, String newName) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    if (settings.roleById(roleId) == null) return;
    final roles = [
      for (final r in settings.roles)
        if (r.id == roleId) r.copyWith(name: clean) else r,
    ];
    settings = settings.copyWith(roles: roles);
    await _save();
    notifyListeners();
  }

  /// 删除自建角色（旁白不可删）。它的规则一并删除、逐句指定一并清掉，相关句子回到其它规则或旁白。
  Future<void> deleteRole(String roleId) async {
    if (roleId == narratorId || settings.roleById(roleId) == null) return;
    final roles = [for (final r in settings.roles) if (r.id != roleId) r]
        .asMap()
        .entries
        .map((e) => e.value.copyWith(order: e.key))
        .toList();
    final rules = [
      for (final rule in settings.rules)
        if (rule.roleId != roleId) rule,
    ];
    final overrides = Map<String, String>.from(settings.overrides)
      ..removeWhere((_, v) => v == roleId);
    final voices = Map<String, RoleVoice>.from(settings.voices)
      ..remove(roleId);
    settings = settings.copyWith(
      roles: roles,
      rules: rules,
      overrides: overrides,
      voices: voices,
    );
    await _afterCastConfigChanged();
  }

  // ---- 特征规则 CRUD ----

  String _freshRuleId() => 'rule_${++_ruleIdSeq}_${DateTime.now().millisecondsSinceEpoch}';

  /// 保存特征规则。未传 [ruleId] 时若已有相同 (left, right) 的规则则直接改它的归属角色，
  /// 否则作为新规则插到列表最前面（同优先级冲突时优先）。
  Future<FeatureRule> saveFeatureRule({
    String? ruleId,
    required String left,
    required String right,
    required String roleId,
  }) async {
    final l = left.trim();
    if (l.isEmpty) {
      throw ArgumentError('特征符号不能为空');
    }
    if (settings.roleById(roleId) == null) {
      throw ArgumentError('目标角色不存在');
    }
    var rules = List<FeatureRule>.from(settings.rules);
    late FeatureRule saved;
    if (ruleId != null) {
      final idx = rules.indexWhere((r) => r.id == ruleId);
      if (idx >= 0) {
        saved = rules[idx].copyWith(left: l, right: right, roleId: roleId, enabled: true);
        // 若改后的符号对跟另一条重复，合并那条避免两条一模一样的规则抢优先级
        rules = [
          for (final r in rules)
            if (r.id == ruleId || !(r.left == l && r.right == right)) r,
        ];
        final newIdx = rules.indexWhere((r) => r.id == saved.id);
        rules[newIdx] = saved;
      } else {
        ruleId = null;
      }
    }
    if (ruleId == null) {
      final dupIdx = rules.indexWhere((r) => r.left == l && r.right == right);
      if (dupIdx >= 0) {
        saved = rules[dupIdx].copyWith(roleId: roleId, enabled: true);
        rules[dupIdx] = saved;
      } else {
        saved = FeatureRule(
            id: _freshRuleId(), left: l, right: right, roleId: roleId);
        rules.insert(0, saved);
      }
    }
    settings = settings.copyWith(rules: rules);
    await _afterCastConfigChanged();
    return saved;
  }

  Future<void> removeFeatureRule(String ruleId) async {
    if (!settings.rules.any((r) => r.id == ruleId)) return;
    settings = settings.copyWith(
      rules: [for (final r in settings.rules) if (r.id != ruleId) r],
    );
    await _afterCastConfigChanged();
  }

  Future<void> moveFeatureRule(String ruleId, int delta) async {
    final rules = List<FeatureRule>.from(settings.rules);
    final idx = rules.indexWhere((r) => r.id == ruleId);
    if (idx < 0) return;
    final target = (idx + delta).clamp(0, rules.length - 1);
    if (target == idx) return;
    final item = rules.removeAt(idx);
    rules.insert(target, item);
    settings = settings.copyWith(rules: rules);
    await _afterCastConfigChanged();
  }

  Future<void> setFeatureRuleEnabled(String ruleId, bool enabled) async {
    final rules = [
      for (final r in settings.rules)
        if (r.id == ruleId) r.copyWith(enabled: enabled) else r,
    ];
    settings = settings.copyWith(rules: rules);
    await _afterCastConfigChanged();
  }

  Future<void> _afterCastConfigChanged() async {
    final prevSpeaker =
        _lines.isEmpty ? narratorId : effectiveSpeaker(cursor);
    final prevText = currentSegment?.text;
    _loadScript();
    if (_lines.isNotEmpty) cursor = cursor.clamp(0, _lines.length - 1);
    await _save();
    notifyListeners();
    if (playing) {
      if (prevSpeaker != effectiveSpeaker(cursor) ||
          prevText != currentSegment?.text ||
          _nativeQueueMode) {
        await _restartCurrent();
      } else {
        _prefetchWindow(clearQueueFirst: true);
      }
    } else {
      _prefetchWindow(includeCurrent: true, clearQueueFirst: true);
    }
  }

  // ---- 从其它书复制角色与特征规则 ----

  /// 列出其它存过「自建角色或特征规则」的书（用于跨书复制弹窗）。
  Future<List<(String, ListenSettings)>> listCopyableProfiles() async {
    final ids = await store.listSavedBookIds();
    final out = <(String, ListenSettings)>[];
    for (final id in ids) {
      if (id == bookId) continue;
      final s = await store.load(id);
      if (s.roles.length > 1 || s.rules.isNotEmpty) out.add((id, s));
    }
    return out;
  }

  /// 把另一本书的角色（旁白除外）与特征规则复制到当前书。
  /// [merge] 为 true 时追加合并（保留本书原有角色，跳过完全相同的 left+right 规则）；
  /// 为 false 时清空本书自建角色和规则后整体替换。逐句 override 不跨书复制（偏移不同书对不上）。
  Future<void> copyCastFromBook(String sourceBookId, {required bool merge}) async {
    final src = await store.load(sourceBookId);
    final idMap = <String, String>{};
    final newRoles = <ListenRole>[];
    final newVoices = Map<String, RoleVoice>.from(settings.voices);
    final baseRoles = merge
        ? List<ListenRole>.from(settings.roles)
        : [settings.roleById(narratorId) ?? ListenRole.narrator()];

    for (final r in src.roles) {
      if (r.id == narratorId) continue;
      final mappedId = _freshRoleId();
      idMap[r.id] = mappedId;
      var name = r.name;
      var n = 2;
      while (baseRoles.any((x) => x.name == name) ||
          newRoles.any((x) => x.name == name)) {
        name = '${r.name}($n)';
        n++;
      }
      newRoles.add(ListenRole(
          id: mappedId, name: name, gender: r.gender, order: baseRoles.length + newRoles.length));
      final rv = src.voices[r.id];
      if (rv != null) newVoices[mappedId] = rv;
    }

    final mergedRules = merge
        ? List<FeatureRule>.from(settings.rules)
        : <FeatureRule>[];
    for (final rule in src.rules) {
      final mappedRole = idMap[rule.roleId];
      if (mappedRole == null) continue;
      if (merge &&
          mergedRules.any((r) => r.left == rule.left && r.right == rule.right)) {
        continue;
      }
      mergedRules.add(FeatureRule(
        id: _freshRuleId(),
        left: rule.left,
        right: rule.right,
        roleId: mappedRole,
        enabled: rule.enabled,
      ));
    }

    final finalRoles = [...baseRoles, ...newRoles];
    final validIds = finalRoles.map((r) => r.id).toSet();
    final overrides = merge
        ? (Map<String, String>.from(settings.overrides)
          ..removeWhere((_, v) => !validIds.contains(v)))
        : <String, String>{};

    settings = settings.copyWith(
      roles: finalRoles,
      rules: mergedRules,
      voices: newVoices,
      overrides: overrides,
    );
    await _afterCastConfigChanged();
  }

  // ---- 逐句改人（最高优先级） ----

  Future<void> setOverride(int flatIndex, String speakerId) async {
    if (flatIndex < 0 || flatIndex >= _lines.length) return;
    if (settings.roleById(speakerId) == null) return;
    final overrides = Map<String, String>.from(settings.overrides);
    overrides[_lines[flatIndex].key] = speakerId;
    settings = settings.copyWith(overrides: overrides);
    await _save();
    notifyListeners();
    if (playing && flatIndex == cursor) {
      await _restartCurrent();
    } else {
      _prefetchWindow(clearQueueFirst: true);
    }
  }

  Future<void> clearOverride(int flatIndex) async {
    if (flatIndex < 0 || flatIndex >= _lines.length) return;
    final key = _lines[flatIndex].key;
    if (!settings.overrides.containsKey(key)) return;
    final overrides = Map<String, String>.from(settings.overrides)..remove(key);
    settings = settings.copyWith(overrides: overrides);
    await _save();
    notifyListeners();
    if (playing && flatIndex == cursor) {
      await _restartCurrent();
    } else {
      _prefetchWindow(clearQueueFirst: true);
    }
  }

  Future<void> _restartCurrent() async {
    _gapTimer?.cancel();
    _cancelTick();
    speaking = false;
    _resetNativeQueueState();
    _activeUtterance = null;
    await engine.stop();
    if (playing && !_disposed) await _speakCurrent();
  }

  /// 试听某个角色的声线（不推进进度；正在播放时会读完当前句或重开当前队列）。
  Future<void> previewRole(String roleId, {String? text}) async {
    if (!canSpeak) {
      notice = snapshot?.message ?? '语音合成不可用';
      notifyListeners();
      return;
    }
    final rv = roleVoice(roleId);
    final rate = (rv.rate * settings.rate).clamp(0.5, 2.5).toDouble();
    final id = 'preview-${++_utteranceSeq}';
    _gapTimer?.cancel();
    _cancelTick();
    _resetNativeQueueState();
    speaking = false;
    previewing = true;
    previewingRoleId = roleId;
    _activeUtterance = id;
    _activeWantsCloud = isEdgeVoiceId(pickVoiceId(roleId, rv));
    notifyListeners();
    await engine.stop();
    final sample = text ?? _sampleTextFor(roleId);
    try {
      await engine.speak(SpeechRequest(
        utteranceId: id,
        text: sample,
        voiceId: pickVoiceId(roleId, rv),
        fallbackVoiceId:
            pickVoiceIdForSource(roleId, rv, VoiceSource.system),
        pitch: rv.pitch,
        rate: rate,
      ));
    } catch (e) {
      previewing = false;
      previewingRoleId = null;
      notice = '试听失败：$e';
      notifyListeners();
      if (playing) await _restartCurrent();
    }
  }

  String _sampleTextFor(String roleId) {
    if (roleId == narratorId) return '夜色落在书页上，故事从这里开始。';
    final name = displayNameForRole(roleId);
    return '我是$name，请听我的声音。';
  }

  Future<void> setSleepMinutes(int minutes) async {
    sleepMinutes = minutes.clamp(0, 120);
    _sleepTimer?.cancel();
    if (sleepMinutes > 0) {
      _sleepTimer = Timer(Duration(minutes: sleepMinutes), () {
        sleepMinutes = 0;
        pause();
        notifyListeners();
      });
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _gapTimer?.cancel();
    _cancelTick();
    _sleepTimer?.cancel();
    _sub?.cancel();
    _resetNativeQueueState();
    _activeUtterance = null;
    unawaited(engine.stop());
    super.dispose();
  }
}
