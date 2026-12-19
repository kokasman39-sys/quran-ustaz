import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

void main() {
  runApp(const QuranUstazApp());
}

class QuranUstazApp extends StatelessWidget {
  const QuranUstazApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'قۇرئان ئۇستازى',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0F6E52),
        scaffoldBackgroundColor: const Color(0xFFF5F7F6),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child!,
        );
      },
      home: const AppGate(),
    );
  }
}

class AyahItem {
  final int num;
  final String surah;
  final String text;

  const AyahItem({required this.num, required this.surah, required this.text});

  factory AyahItem.fromJson(Map<String, dynamic> j) => AyahItem(
        num: j['num'] as int,
        surah: j['surah'] as String,
        text: j['text'] as String,
      );
}

class QuranPageData {
  final int page;
  final int juz;
  final String surah;
  final int surahNumber;
  final List<AyahItem> ayahs;

  const QuranPageData({
    required this.page,
    required this.juz,
    required this.surah,
    required this.surahNumber,
    required this.ayahs,
  });

  factory QuranPageData.fromJson(Map<String, dynamic> j) => QuranPageData(
        page: j['page'] as int,
        juz: j['juz'] as int,
        surah: j['surah'] as String,
        surahNumber: j['surahNumber'] as int,
        ayahs: (j['ayahs'] as List)
            .map((e) => AyahItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  String get locationText => '$juz-پارە، $surah، $page-سەھىپە';

  String get fullDisplayText =>
      ayahs.map((a) => '${a.text} ﴿${a.num}﴾').join(' ');

  List<String> get rawWords {
    final List<String> words = [];
    for (final a in ayahs) {
      for (final w in a.text.split(RegExp(r'\s+'))) {
        final cleaned = w.trim();
        if (cleaned.isNotEmpty && _normalizeArabic(cleaned).isNotEmpty) {
          words.add(cleaned);
        }
      }
      words.add('﴿${a.num}﴾');
    }
    return words;
  }
}

class DailyRecord {
  final String date;
  final String type;
  final String location;
  final int score;
  final String decision;

  DailyRecord({
    required this.date,
    required this.type,
    required this.location,
    required this.score,
    required this.decision,
  });

  Map<String, dynamic> toJson() => {
        'date': date,
        'type': type,
        'location': location,
        'score': score,
        'decision': decision,
      };

  factory DailyRecord.fromJson(Map<String, dynamic> json) => DailyRecord(
        date: json['date'] as String,
        type: json['type'] as String,
        location: json['location'] as String,
        score: json['score'] as int,
        decision: json['decision'] as String,
      );
}

class WordEvaluation {
  final String displayWord;
  final bool isAyahMarker;
  final bool isMatched;

  WordEvaluation({
    required this.displayWord,
    required this.isAyahMarker,
    required this.isMatched,
  });
}

// ئەرەبچە ھەرەكە ۋە تەجۋىد بەلگىلىرىنى تازىلاپ سېلىشتۇرۇش ئىقتىدارى
String _normalizeArabic(String input) {
  String s = input
      .replaceAll(RegExp(r'[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED]'), '')
      .replaceAll('\u0671', 'ا')
      .replaceAll(RegExp(r'[أإآ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ة', 'ه')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي')
      .replaceAll(RegExp(r'[^\u0621-\u064A\s]'), '');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

int _levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  List<int> prev = List.generate(b.length + 1, (j) => j);
  for (int i = 1; i <= a.length; i++) {
    List<int> curr = List.filled(b.length + 1, 0);
    curr[0] = i;
    for (int j = 1; j <= b.length; j++) {
      int cost = a[i - 1] == b[j - 1] ? 0 : 1;
      curr[j] = min(min(curr[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
    }
    prev = curr;
  }
  return prev[b.length];
}

bool _wordsMatch(String expectedNorm, String recitedNorm) {
  if (expectedNorm == recitedNorm) return true;
  if (expectedNorm.length >= 4 && recitedNorm.length >= 4) {
    return _levenshtein(expectedNorm, recitedNorm) <= 1;
  }
  return false;
}

class RecitationCheckResult {
  final int score;
  final List<WordEvaluation> wordResults;
  final int matchedCount;
  final int totalWords;

  RecitationCheckResult({
    required this.score,
    required this.wordResults,
    required this.matchedCount,
    required this.totalWords,
  });
}

RecitationCheckResult evaluateAgainstPages(
  List<QuranPageData> targetPages,
  String recitedArabic,
) {
  final List<String> displayTokens = [];
  final List<String> expectedNormWords = [];
  final List<int> expectedTokenIndices = [];

  for (final page in targetPages) {
    for (final token in page.rawWords) {
      final int tokenIdx = displayTokens.length;
      displayTokens.add(token);
      if (!token.startsWith('﴿')) {
        final norm = _normalizeArabic(token);
        if (norm.isNotEmpty) {
          expectedNormWords.add(norm);
          expectedTokenIndices.add(tokenIdx);
        }
      }
    }
  }

  final List<String> recitedNormWords = _normalizeArabic(recitedArabic)
      .split(' ')
      .where((w) => w.isNotEmpty)
      .toList();

  final int n = expectedNormWords.length;
  final int m = recitedNormWords.length;
  final List<List<int>> dp = List.generate(n + 1, (_) => List.filled(m + 1, 0));

  for (int i = 1; i <= n; i++) {
    for (int j = 1; j <= m; j++) {
      if (_wordsMatch(expectedNormWords[i - 1], recitedNormWords[j - 1])) {
        dp[i][j] = dp[i - 1][j - 1] + 1;
      } else {
        dp[i][j] = max(dp[i - 1][j], dp[i][j - 1]);
      }
    }
  }

  final Set<int> matchedExpectedWordIndices = {};
  int i = n, j = m;
  while (i > 0 && j > 0) {
    if (_wordsMatch(expectedNormWords[i - 1], recitedNormWords[j - 1])) {
      matchedExpectedWordIndices.add(i - 1);
      i--;
      j--;
    } else if (dp[i - 1][j] >= dp[i][j - 1]) {
      i--;
    } else {
      j--;
    }
  }

  final Set<int> matchedDisplayIndices = {
    for (final expIdx in matchedExpectedWordIndices) expectedTokenIndices[expIdx]
  };

  final List<WordEvaluation> evalList = [];
  for (int k = 0; k < displayTokens.length; k++) {
    final t = displayTokens[k];
    final isMarker = t.startsWith('﴿');
    evalList.add(
      WordEvaluation(
        displayWord: t,
        isAyahMarker: isMarker,
        isMatched: isMarker || matchedDisplayIndices.contains(k),
      ),
    );
  }

  final int matchedCount = matchedExpectedWordIndices.length;
  final int score = n == 0 ? 0 : ((matchedCount / n) * 100).round().clamp(0, 100);

  return RecitationCheckResult(
    score: score,
    wordResults: evalList,
    matchedCount: matchedCount,
    totalWords: n,
  );
}

class AppGate extends StatefulWidget {
  const AppGate({super.key});

  @override
  State<AppGate> createState() => _AppGateState();
}

class _AppGateState extends State<AppGate> {
  bool _loading = true;
  String? _savedPin;
  bool _unlocked = false;
  List<QuranPageData> _allPages = [];

  @override
  void initState() {
    super.initState();
    _initAll();
  }

  Future<void> _initAll() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString('app_pin');

    final jsonStr = await rootBundle.loadString('assets/quran_pages.json');
    final decoded = jsonDecode(jsonStr) as List;
    final pages = decoded
        .map((e) => QuranPageData.fromJson(e as Map<String, dynamic>))
        .toList();

    setState(() {
      _savedPin = pin;
      _unlocked = pin == null || pin.isEmpty;
      _allPages = pages;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('قۇرئان ئۇستازى تەييارلىنىۋاتىدۇ...'),
            ],
          ),
        ),
      );
    }
    if (!_unlocked && _savedPin != null) {
      return PinLockScreen(
        expectedPin: _savedPin!,
        onUnlocked: () => setState(() => _unlocked = true),
      );
    }
    return MainHomePage(
      allPages: _allPages,
      currentPin: _savedPin,
      onPinChanged: (newPin) => setState(() => _savedPin = newPin),
    );
  }
}

class PinLockScreen extends StatefulWidget {
  final String expectedPin;
  final VoidCallback onUnlocked;

  const PinLockScreen({
    super.key,
    required this.expectedPin,
    required this.onUnlocked,
  });

  @override
  State<PinLockScreen> createState() => _PinLockScreenState();
}

class _PinLockScreenState extends State<PinLockScreen> {
  String _input = '';
  String _error = '';

  void _onDigit(String d) {
    if (_input.length >= 4) return;
    setState(() {
      _error = '';
      _input += d;
    });
    if (_input.length == 4) {
      if (_input == widget.expectedPin) {
        widget.onUnlocked();
      } else {
        setState(() {
          _error = 'مەخپىي نومۇر خاتا، قايتا كىرگۈزۈڭ';
          _input = '';
        });
      }
    }
  }

  void _onBackspace() {
    if (_input.isEmpty) return;
    setState(() => _input = _input.substring(0, _input.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.lock_outline, size: 56, color: Color(0xFF0F6E52)),
            const SizedBox(height: 12),
            const Text(
              'قۇرئان ئۇستازى — مەخپىي قۇلۇپ',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 24),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(4, (i) {
                  bool filled = i < _input.length;
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled ? const Color(0xFF0F6E52) : Colors.grey.shade300,
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(height: 12),
            Text(_error, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 24),
            Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox(
                width: 260,
                child: Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  alignment: WrapAlignment.center,
                  children: [
                    for (var n in ['1', '2', '3', '4', '5', '6', '7', '8', '9'])
                      SizedBox(
                        width: 72,
                        height: 60,
                        child: OutlinedButton(
                          onPressed: () => _onDigit(n),
                          child: Text(n, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    const SizedBox(width: 72, height: 60),
                    SizedBox(
                      width: 72,
                      height: 60,
                      child: OutlinedButton(
                        onPressed: () => _onDigit('0'),
                        child: const Text('0', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    SizedBox(
                      width: 72,
                      height: 60,
                      child: IconButton(
                        onPressed: _onBackspace,
                        icon: const Icon(Icons.backspace_outlined),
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
  }
}

class MainHomePage extends StatefulWidget {
  final List<QuranPageData> allPages;
  final String? currentPin;
  final ValueChanged<String?> onPinChanged;

  const MainHomePage({
    super.key,
    required this.allPages,
    required this.currentPin,
    required this.onPinChanged,
  });

  @override
  State<MainHomePage> createState() => _MainHomePageState();
}

class _MainHomePageState extends State<MainHomePage> {
  int _selectedTab = 0;
  int _dayCount = 1;
  int _passThreshold = 90;

  List<int> _reviewIndices = [];
  List<int> _todayNewIndices = [0];
  int _nextPageIndex = 1;

  bool _reviewCompletedToday = false;
  bool _hifdhHideText = false;
  double _manualTestScore = 92;
  String _lastTeacherMessage = 'ئەسسالامۇ ئەلەيكۇم! بۈگۈنكى دەرسىڭىز تەييار، مىكروفوننى بېسىپ ئوقۇپ بېرىڭ.';
  String _lastTranscript = '';
  RecitationCheckResult? _lastWordCheck;

  List<DailyRecord> _history = [];

  final AudioRecorder _audioRecorder = AudioRecorder();
  final WhisperController _whisperController = WhisperController();
  bool _isRecording = false;
  bool _isProcessingAi = false;
  bool _modelPrepared = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _audioRecorder.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final historyRaw = prefs.getString('history_json');
    final revRaw = prefs.getString('review_indices');
    final newRaw = prefs.getString('new_indices');

    setState(() {
      _dayCount = prefs.getInt('day_count') ?? 1;
      _passThreshold = prefs.getInt('pass_threshold') ?? 90;
      _nextPageIndex = prefs.getInt('next_page_index') ?? 1;
      _reviewCompletedToday = prefs.getBool('review_completed') ?? false;
      _lastTeacherMessage = prefs.getString('last_msg') ?? _lastTeacherMessage;

      if (revRaw != null) {
        _reviewIndices = List<int>.from(jsonDecode(revRaw) as List);
      }
      if (newRaw != null) {
        _todayNewIndices = List<int>.from(jsonDecode(newRaw) as List);
      }
      if (historyRaw != null) {
        final decoded = jsonDecode(historyRaw) as List;
        _history = decoded
            .map((e) => DailyRecord.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    });
  }

  Future<void> _saveData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('day_count', _dayCount);
    await prefs.setInt('pass_threshold', _passThreshold);
    await prefs.setInt('next_page_index', _nextPageIndex);
    await prefs.setBool('review_completed', _reviewCompletedToday);
    await prefs.setString('last_msg', _lastTeacherMessage);
    await prefs.setString('review_indices', jsonEncode(_reviewIndices));
    await prefs.setString('new_indices', jsonEncode(_todayNewIndices));
    await prefs.setString(
      'history_json',
      jsonEncode(_history.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _ensureModelReady() async {
    if (_modelPrepared) return;
    final modelPath = await _whisperController.getPath(WhisperModel.tiny);
    final file = File(modelPath);
    if (!await file.exists() || await file.length() < 1000000) {
      await file.parent.create(recursive: true);
      final bytes = await rootBundle.load('assets/ggml-tiny.bin');
      await file.writeAsBytes(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    }
    _modelPrepared = true;
  }

  QuranPageData _getPage(int index) {
    final safeIdx = index.clamp(0, widget.allPages.length - 1);
    return widget.allPages[safeIdx];
  }

  String _formatIndices(List<int> indices) {
    return indices.map((i) => _getPage(i).locationText).join(' + ');
  }

  List<QuranPageData> _currentTargetPages() {
    bool needsReview = _reviewIndices.isNotEmpty && !_reviewCompletedToday;
    final indices = needsReview ? _reviewIndices : _todayNewIndices;
    return indices.map(_getPage).toList();
  }

  Future<void> _toggleRecording() async {
    if (_isProcessingAi) return;

    if (!_isRecording) {
      final hasPerm = await _audioRecorder.hasPermission();
      if (!hasPerm) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تىلاۋەتنى ئاڭلاش ئۈچۈن مىكروفون رۇخسىتى كېرەك.')),
          );
        }
        return;
      }

      setState(() {
        _lastWordCheck = null;
        _lastTranscript = '';
        _isProcessingAi = true;
      });
      await _ensureModelReady();

      final tempDir = await getTemporaryDirectory();
      final wavPath = '${tempDir.path}/quran_recite_temp.wav';
      await _audioRecorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: wavPath,
      );

      _recordSeconds = 0;
      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _recordSeconds++);
      });

      setState(() {
        _isProcessingAi = false;
        _isRecording = true;
      });
    } else {
      _recordTimer?.cancel();
      final audioPath = await _audioRecorder.stop();
      setState(() {
        _isRecording = false;
        _isProcessingAi = true;
      });

      if (audioPath == null) {
        setState(() => _isProcessingAi = false);
        return;
      }

      try {
        final result = await _whisperController.transcribe(
          model: WhisperModel.tiny,
          audioPath: audioPath,
          lang: 'ar',
        );

        final recitedText = result?.transcription.text ?? '';
        final check = evaluateAgainstPages(_currentTargetPages(), recitedText);

        setState(() {
          _lastTranscript = recitedText;
          _lastWordCheck = check;
          _isProcessingAi = false;
        });

        bool needsReview = _reviewIndices.isNotEmpty && !_reviewCompletedToday;
        if (needsReview) {
          _evaluateReview(check.score);
        } else {
          _evaluateNewLesson(check.score);
        }
      } catch (e) {
        setState(() {
          _isProcessingAi = false;
          _lastTeacherMessage = 'ئاۋاز تەكشۈرۈشتە خاتالىق كۆرۈلدى: $e';
        });
      } finally {
        // بىخەتەرلىك: ئاۋاز ھۆججىتى شۇ ھامان تېلېفوندىن ئۆچۈرۈلىدۇ
        try {
          final f = File(audioPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  void _evaluateReview(int score) {
    setState(() {
      if (score >= _passThreshold) {
        _reviewCompletedToday = true;
        _lastTeacherMessage =
            'بارىكاللا! تەكرارىڭىز پىششىق ($score%). ئەمدى بۈگۈنكى يېڭى دەرسنى ئوقۇپ بېرىڭ.';
      } else {
        _lastTeacherMessage =
            'تەكرار نەتىجىسى $score%. يېڭى دەرسكە ئۆتۈش ئۈچۈن $_passThreshold% تىن يۇقىرى بولۇشى كېرەك. قىزىل سۆزلەرنى قايتا تەكرارلاڭ.';
      }
      _history.insert(
        0,
        DailyRecord(
          date: '$_dayCount-كۈن',
          type: 'تەكرار',
          location: _formatIndices(_reviewIndices),
          score: score,
          decision: score >= _passThreshold ? 'پىششىق بولدى' : 'قايتا تەكرارلىنىدۇ',
        ),
      );
    });
    _saveData();
  }

  void _evaluateNewLesson(int score) {
    setState(() {
      String currentLoc = _formatIndices(_todayNewIndices);
      String decisionText;

      if (score >= _passThreshold) {
        _reviewIndices = List.from(_todayNewIndices);
        final nextIdx = min(_nextPageIndex, widget.allPages.length - 1);
        _todayNewIndices = [nextIdx];
        if (_nextPageIndex < widget.allPages.length) _nextPageIndex++;
        decisionText = 'پىشقان ($score%): ئەتە بۇ دەرس تەكرار قىلىنىدۇ، يېڭى دەرس ئېچىلدى.';
      } else if (score >= 75) {
        if (_nextPageIndex < widget.allPages.length && !_todayNewIndices.contains(_nextPageIndex)) {
          _todayNewIndices.add(_nextPageIndex);
          _nextPageIndex++;
        }
        decisionText =
            'ئوتتۇرا نەتىجە ($score%): پىشمىغان قىسمى ئەتىكى يېڭى دەرس بىلەن قوشۇپ تىڭشىلىدۇ.';
      } else {
        decisionText =
            'پىشمىدى ($score%): يېڭى دەرس قوشۇلمىدى، ئەتە مۇشۇ دەرس قايتا تىڭشىلىدۇ.';
      }

      _history.insert(
        0,
        DailyRecord(
          date: '$_dayCount-كۈن',
          type: 'يېڭى دەرس',
          location: currentLoc,
          score: score,
          decision: decisionText,
        ),
      );

      _dayCount++;
      _reviewCompletedToday = _reviewIndices.isEmpty;
      _lastTeacherMessage = decisionText;
    });
    _saveData();
  }

  void _jumpToPageAsStart(int pageIdx) {
    setState(() {
      _reviewIndices = [];
      _todayNewIndices = [pageIdx];
      _nextPageIndex = min(pageIdx + 1, widget.allPages.length - 1);
      _reviewCompletedToday = true;
      _lastWordCheck = null;
      _lastTeacherMessage = 'دەرس ئورنى ${_getPage(pageIdx).locationText} قا يۆتكەلدى.';
      _selectedTab = 0;
    });
    _saveData();
  }

  Future<void> _setPinDialog() async {
    String pin = '';
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('4 خانىلىق مەخپىي نومۇر بېكىتىش'),
        content: TextField(
          keyboardType: TextInputType.number,
          maxLength: 4,
          obscureText: true,
          decoration: const InputDecoration(hintText: 'مەسىلەن: 1234'),
          onChanged: (v) => pin = v,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بىكار قىلىش')),
          FilledButton(
            onPressed: () async {
              if (pin.length == 4) {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('app_pin', pin);
                widget.onPinChanged(pin);
                if (ctx.mounted) Navigator.pop(ctx);
              }
            },
            child: const Text('ساقلاش'),
          ),
        ],
      ),
    );
  }

  Future<void> _removePin() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('app_pin');
    widget.onPinChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildTodayLessonTab(),
      _buildMushafTab(),
      _buildReportsTab(),
      _buildSecurityTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('قۇرئان ئۇستازى', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF0F6E52),
        foregroundColor: Colors.white,
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              child: Text('$_dayCount-كۈن', style: const TextStyle(fontSize: 16)),
            ),
          )
        ],
      ),
      body: pages[_selectedTab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: (idx) => setState(() => _selectedTab = idx),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.mic), label: 'ئۇستاز'),
          NavigationDestination(icon: Icon(Icons.menu_book), label: 'مۇسھەپ'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'نەتىجە'),
          NavigationDestination(icon: Icon(Icons.verified_user), label: 'بىخەتەرلىك'),
        ],
      ),
    );
  }

  Widget _buildTodayLessonTab() {
    bool needsReview = _reviewIndices.isNotEmpty && !_reviewCompletedToday;
    final targetPages = _currentTargetPages();
    String targetLocation = targetPages.map((p) => p.locationText).join(' + ');

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFE6F4EF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF0F6E52)),
            ),
            child: Row(
              children: [
                const Icon(Icons.record_voice_over, color: Color(0xFF0F6E52), size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _lastTeacherMessage,
                    style: const TextStyle(fontSize: 14, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Chip(
                        label: Text(
                          needsReview ? '1-باسقۇچ: تەكرار' : '2-باسقۇچ: يېڭى دەرس',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                        backgroundColor: needsReview ? Colors.orange.shade700 : const Color(0xFF0F6E52),
                      ),
                      Row(
                        children: [
                          const Text('يادلاش (يوشۇرۇش)', style: TextStyle(fontSize: 12)),
                          Switch(
                            value: _hifdhHideText,
                            onChanged: (v) => setState(() => _hifdhHideText = v),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Text(
                    targetLocation,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const Divider(height: 20),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBF2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amber.shade200),
                    ),
                    child: _buildQuranTextDisplay(targetPages),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // مىكروفون كۇنۇپكىسى
          SizedBox(
            height: 60,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _isRecording ? Colors.red.shade700 : const Color(0xFF0F6E52),
              ),
              icon: _isProcessingAi
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                    )
                  : Icon(_isRecording ? Icons.stop_circle : Icons.mic, size: 28),
              label: Text(
                _isProcessingAi
                    ? 'AI تىلاۋەتنى تەكشۈرۈۋاتىدۇ...'
                    : (_isRecording
                        ? 'ئوقۇۋاتىسىز ($_recordSeconds سېكۇنت) — توختىتىش'
                        : 'مىكروفوننى بېسىپ يادلاپ ئوقۇپ بېرىش'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              onPressed: _isProcessingAi ? null : _toggleRecording,
            ),
          ),
          if (_lastTranscript.isNotEmpty) ...[
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ئۇستاز ئاڭلىغان تېكىست (${_lastWordCheck?.matchedCount ?? 0}/${_lastWordCheck?.totalWords ?? 0} سۆز توغرا):',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 4),
                    Text(_lastTranscript, style: const TextStyle(fontSize: 16)),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),

          // قولدا سىناش (شاۋقۇنلۇق مۇھىتتا سىناش ئۈچۈن)
          ExpansionTile(
            title: const Text('مىكروفونسىز قولدا باھالاپ سىناش', style: TextStyle(fontSize: 14)),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  children: [
                    Text('نومۇر: ${_manualTestScore.round()}%'),
                    Slider(
                      value: _manualTestScore,
                      min: 40,
                      max: 100,
                      divisions: 60,
                      onChanged: (v) => setState(() => _manualTestScore = v),
                    ),
                    FilledButton(
                      onPressed: () {
                        if (needsReview) {
                          _evaluateReview(_manualTestScore.round());
                        } else {
                          _evaluateNewLesson(_manualTestScore.round());
                        }
                      },
                      child: const Text('قولدا تەكشۈرۈش'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuranTextDisplay(List<QuranPageData> targetPages) {
    if (_lastWordCheck != null && !_isRecording) {
      return Wrap(
        spacing: 6,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: _lastWordCheck!.wordResults.map((w) {
          if (w.isAyahMarker) {
            return Text(
              w.displayWord,
              style: const TextStyle(fontSize: 18, color: Color(0xFF0F6E52)),
            );
          }
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            decoration: BoxDecoration(
              color: w.isMatched ? Colors.green.shade100 : Colors.red.shade100,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              w.displayWord,
              style: TextStyle(
                fontSize: 21,
                color: w.isMatched ? Colors.green.shade900 : Colors.red.shade900,
                fontWeight: w.isMatched ? FontWeight.normal : FontWeight.bold,
              ),
            ),
          );
        }).toList(),
      );
    }

    if (_hifdhHideText) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            Icon(Icons.visibility_off, size: 36, color: Colors.grey),
            SizedBox(height: 8),
            Text(
              'يادلاش ھالىتى ئوچۇق.\nئوقۇپ بولغاندىن كېيىن توغرا-خاتاسى كۆرۈنىدۇ.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      );
    }

    return Column(
      children: targetPages.map((p) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            p.fullDisplayText,
            textAlign: TextAlign.justify,
            style: const TextStyle(fontSize: 21, height: 1.9),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildMushafTab() {
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: widget.allPages.length,
      itemBuilder: (ctx, idx) {
        final p = widget.allPages[idx];
        final isCurrent = _todayNewIndices.contains(idx);
        return Card(
          color: isCurrent ? const Color(0xFFE6F4EF) : null,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: const Color(0xFF0F6E52),
              foregroundColor: Colors.white,
              child: Text('${p.page}', style: const TextStyle(fontSize: 12)),
            ),
            title: Text('${p.surah} (${p.juz}-پارە)'),
            subtitle: Text(
              p.ayahs.first.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: TextButton(
              onPressed: () => _jumpToPageAsStart(idx),
              child: const Text('بۇ يەردىن باشلاش'),
            ),
          ),
        );
      },
    );
  }

  Widget _buildReportsTab() {
    double avgAll = _history.isEmpty
        ? 0
        : _history.map((e) => e.score).reduce((a, b) => a + b) / _history.length;
    final weekly = _history.take(7).toList();
    double avgWeek = weekly.isEmpty
        ? 0
        : weekly.map((e) => e.score).reduce((a, b) => a + b) / weekly.length;
    final monthly = _history.take(30).toList();
    double avgMonth = monthly.isEmpty
        ? 0
        : monthly.map((e) => e.score).reduce((a, b) => a + b) / monthly.length;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _statBox('ھەپتىلىك', '${avgWeek.toStringAsFixed(0)}%', Icons.date_range)),
              const SizedBox(width: 8),
              Expanded(child: _statBox('ئايلىق', '${avgMonth.toStringAsFixed(0)}%', Icons.calendar_month)),
              const SizedBox(width: 8),
              Expanded(child: _statBox('ئومۇمىي', '${avgAll.toStringAsFixed(0)}%', Icons.star)),
            ],
          ),
          const SizedBox(height: 14),
          const Text('كۈندىلىك خاتىرە:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Expanded(
            child: _history.isEmpty
                ? const Center(child: Text('تېخى دەرس خاتىرىسى يوق.'))
                : ListView.builder(
                    itemCount: _history.length,
                    itemBuilder: (ctx, idx) {
                      final item = _history[idx];
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: item.score >= _passThreshold
                                ? Colors.green
                                : (item.score >= 75 ? Colors.orange : Colors.red),
                            foregroundColor: Colors.white,
                            child: Text('${item.score}%', style: const TextStyle(fontSize: 12)),
                          ),
                          title: Text('${item.date} — ${item.type}'),
                          subtitle: Text('${item.location}\n${item.decision}'),
                          isThreeLine: true,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSecurityTab() {
    final bool hasPin = widget.currentPin != null && widget.currentPin!.isNotEmpty;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: Icon(hasPin ? Icons.lock : Icons.lock_open, color: const Color(0xFF0F6E52)),
            title: const Text('دىتال مەخپىي قۇلۇپى (PIN)'),
            subtitle: Text(hasPin ? 'قۇلۇپ ئوچۇق (4 خانىلىق نومۇر بېكىتىلگەن)' : 'تېخى قۇلۇپ قويۇلمىدى'),
            trailing: hasPin
                ? TextButton(onPressed: _removePin, child: const Text('ئۆچۈرۈش'))
                : FilledButton(onPressed: _setPinDialog, child: const Text('بېكىتىش')),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('پىشقان دەپ قاراش ئۆلچىمى: $_passThreshold%', style: const TextStyle(fontWeight: FontWeight.bold)),
                Slider(
                  value: _passThreshold.toDouble(),
                  min: 80,
                  max: 98,
                  divisions: 18,
                  onChanged: (v) {
                    setState(() => _passThreshold = v.round());
                    _saveData();
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'مەخپىيەتلىك ۋە بىخەتەرلىك قوغدىشى',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 10),
                Text('✅ ئىنتېرنېت رۇخسىتى: تاقاق (100% تور سىرتىدا)'),
                SizedBox(height: 6),
                Text('✅ كامېرا ۋە ئورۇن بەلگىلەش: قەتئىي چەكلەنگەن'),
                SizedBox(height: 6),
                Text('✅ ئاۋاز ساقلاش: يوق (تەكشۈرۈلۈپلا ئۆچۈرۈلىدۇ)'),
                SizedBox(height: 6),
                Text('✅ كود قوغدىشى: شىفىرلانغان (--obfuscate)'),
                SizedBox(height: 6),
                Text('✅ ئۇچۇر زاپاسلاش: تاقاق (allowBackup=false)'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _statBox(String title, String val, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Icon(icon, color: const Color(0xFF0F6E52), size: 24),
            const SizedBox(height: 4),
            Text(val, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            Text(title, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}
