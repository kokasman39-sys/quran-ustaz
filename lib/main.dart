import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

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
        return Directionality(textDirection: TextDirection.rtl, child: child!);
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
}

class DailyRecord {
  final String date, type, location, decision;
  final int score, mistakes, pauses, tajweedErrors;

  DailyRecord({
    required this.date,
    required this.type,
    required this.location,
    required this.score,
    required this.mistakes,
    required this.pauses,
    required this.tajweedErrors,
    required this.decision,
  });

  Map<String, dynamic> toJson() => {
        'date': date,
        'type': type,
        'location': location,
        'score': score,
        'mistakes': mistakes,
        'pauses': pauses,
        'tajweedErrors': tajweedErrors,
        'decision': decision,
      };

  factory DailyRecord.fromJson(Map<String, dynamic> j) => DailyRecord(
        date: j['date'] as String,
        type: j['type'] as String,
        location: j['location'] as String,
        score: j['score'] as int,
        mistakes: (j['mistakes'] as int?) ?? 0,
        pauses: (j['pauses'] as int?) ?? 0,
        tajweedErrors: (j['tajweedErrors'] as int?) ?? 0,
        decision: j['decision'] as String,
      );
}

class StudentProfile {
  final String id, name;
  final int startPageIndex;
  int dayCount, nextPageIndex;
  List<int> reviewIndices, todayNewIndices;
  bool reviewCompletedToday;
  String lastTeacherMessage;
  List<DailyRecord> history;

  StudentProfile({
    required this.id,
    required this.name,
    required this.startPageIndex,
    required this.dayCount,
    required this.reviewIndices,
    required this.todayNewIndices,
    required this.nextPageIndex,
    required this.reviewCompletedToday,
    required this.lastTeacherMessage,
    required this.history,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'startPageIndex': startPageIndex,
        'dayCount': dayCount,
        'reviewIndices': reviewIndices,
        'todayNewIndices': todayNewIndices,
        'nextPageIndex': nextPageIndex,
        'reviewCompletedToday': reviewCompletedToday,
        'lastTeacherMessage': lastTeacherMessage,
        'history': history.map((e) => e.toJson()).toList(),
      };

  factory StudentProfile.fromJson(Map<String, dynamic> j) => StudentProfile(
        id: j['id'] as String,
        name: j['name'] as String,
        startPageIndex: j['startPageIndex'] as int,
        dayCount: j['dayCount'] as int,
        reviewIndices: List<int>.from(j['reviewIndices'] as List),
        todayNewIndices: List<int>.from(j['todayNewIndices'] as List),
        nextPageIndex: j['nextPageIndex'] as int,
        reviewCompletedToday: j['reviewCompletedToday'] as bool,
        lastTeacherMessage: j['lastTeacherMessage'] as String,
        history: (j['history'] as List)
            .map((e) => DailyRecord.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

enum WordStatus { hidden, correct, tajweedWarn, wrong }

class PageWordItem {
  final String displayWord, normWord;
  final bool isAyahMarker, hasMaddOrGhunnah;
  WordStatus status;
  bool hadMistake;
  int hintLetterCount;

  PageWordItem({
    required this.displayWord,
    required this.normWord,
    required this.isAyahMarker,
    required this.hasMaddOrGhunnah,
    this.status = WordStatus.hidden,
    this.hadMistake = false,
    this.hintLetterCount = 0,
  });
}

bool _isBaseArabicChar(int c) => (c >= 0x0621 && c <= 0x064A) || c == 0x0671;

int _countBaseArabicLetters(String word) =>
    word.runes.where(_isBaseArabicChar).length;

String _extractHintPrefix(String word, int targetLetters) {
  if (targetLetters <= 0) return '';
  final buf = StringBuffer();
  int seen = 0;
  for (final r in word.runes) {
    if (_isBaseArabicChar(r)) {
      if (seen >= targetLetters) break;
      seen++;
    }
    buf.writeCharCode(r);
  }
  return '$buf...';
}

String _normalizeArabic(String input) {
  return input
      .replaceAll(RegExp(r'[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED]'), '')
      .replaceAll('\u0671', 'ا')
      .replaceAll(RegExp(r'[أإآ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ة', 'ه')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي')
      .replaceAll(RegExp(r'[^\u0621-\u064A\s]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

int _levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List.generate(b.length + 1, (j) => j);
  for (int i = 1; i <= a.length; i++) {
    final curr = List.filled(b.length + 1, 0);
    curr[0] = i;
    for (int j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      curr[j] = min(min(curr[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
    }
    prev = curr;
  }
  return prev[b.length];
}

bool _isMakhrajConfusion(String a, String b) {
  if (a == b || (a.length - b.length).abs() > 1) return false;
  const pairs = [
    ['س', 'ص'], ['ت', 'ط'], ['د', 'ض'], ['ذ', 'ز'], ['ذ', 'ظ'],
    ['ك', 'ق'], ['ح', 'ه'], ['ا', 'ع'], ['ث', 'س'],
  ];
  for (final p in pairs) {
    if (a.replaceAll(p[0], p[1]) == b.replaceAll(p[0], p[1])) return true;
  }
  return false;
}

bool _wordHasMaddOrGhunnah(String w) =>
    w.contains('\u0653') || w.contains('ن\u0651') || w.contains('م\u0651') || w.contains('\u0651');

@pragma('vm:entry-point')
void _asrIsolateEntry(List<dynamic> args) {
  final SendPort mainPort = args[0] as SendPort;
  final String modelPath = args[1] as String;
  final String tokensPath = args[2] as String;

  sherpa_onnx.initBindings();
  final recognizer = sherpa_onnx.OfflineRecognizer(
    sherpa_onnx.OfflineRecognizerConfig(
      model: sherpa_onnx.OfflineModelConfig(
        zipformerCtc: sherpa_onnx.OfflineZipformerCtcModelConfig(model: modelPath),
        tokens: tokensPath,
        numThreads: 4,
        debug: false,
        provider: 'cpu',
      ),
    ),
  );

  final cmdPort = ReceivePort();
  mainPort.send(cmdPort.sendPort);

  cmdPort.listen((msg) {
    if (msg == 'STOP') {
      recognizer.free();
      cmdPort.close();
      return;
    }
    if (msg is List && msg.length == 2) {
      final int id = msg[0] as int;
      final Float32List samples = msg[1] as Float32List;
      final stream = recognizer.createStream();
      stream.acceptWaveform(samples: samples, sampleRate: 16000);
      recognizer.decode(stream);
      final text = recognizer.getResult(stream).text;
      stream.free();
      mainPort.send([id, text]);
    }
  });
}

class FastQuranAsrEngine {
  Isolate? _isolate;
  ReceivePort? _rxPort;
  SendPort? _cmdPort;
  int _nextId = 1;
  final Map<int, Completer<String>> _pending = {};

  Future<void> initialize() async {
    if (_cmdPort != null) return;
    final dir = await getApplicationSupportDirectory();
    final mFile = File('${dir.path}/quran_model.int8.onnx');
    final tFile = File('${dir.path}/quran_tokens.txt');

    if (!await mFile.exists() || await mFile.length() < 1000000) {
      final b = await rootBundle.load('assets/model.int8.onnx');
      await mFile.writeAsBytes(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
    }
    if (!await tFile.exists() || await tFile.length() < 10) {
      final b = await rootBundle.load('assets/tokens.txt');
      await tFile.writeAsBytes(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
    }

    _rxPort = ReceivePort();
    final ready = Completer<SendPort>();
    _rxPort!.listen((msg) {
      if (msg is SendPort) {
        if (!ready.isCompleted) ready.complete(msg);
      } else if (msg is List && msg.length == 2) {
        _pending.remove(msg[0] as int)?.complete(msg[1] as String);
      }
    });

    _isolate = await Isolate.spawn(_asrIsolateEntry, [_rxPort!.sendPort, mFile.path, tFile.path]);
    _cmdPort = await ready.future;
  }

  Future<String> transcribeSlice(Float32List samples) async {
    if (_cmdPort == null) return '';
    final id = _nextId++;
    final comp = Completer<String>();
    _pending[id] = comp;
    _cmdPort!.send([id, samples]);
    return comp.future;
  }

  void dispose() {
    _cmdPort?.send('STOP');
    _rxPort?.close();
    _isolate?.kill(priority: Isolate.immediate);
    _cmdPort = null;
  }
}

class AppGate extends StatefulWidget {
  const AppGate({super.key});
  @override
  State<AppGate> createState() => _AppGateState();
}

class _AppGateState extends State<AppGate> {
  bool _loading = true, _unlocked = false;
  String? _savedPin, _activeId;
  List<QuranPageData> _allPages = [];
  List<StudentProfile> _students = [];

  @override
  void initState() {
    super.initState();
    _initAll();
  }

  Future<void> _initAll() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString('app_pin');
    final decoded = jsonDecode(await rootBundle.loadString('assets/quran_pages.json')) as List;
    final pages = decoded.map((e) => QuranPageData.fromJson(e as Map<String, dynamic>)).toList();

    final rawStu = prefs.getString('students_json');
    final students = rawStu == null
        ? <StudentProfile>[]
        : (jsonDecode(rawStu) as List)
            .map((e) => StudentProfile.fromJson(e as Map<String, dynamic>))
            .toList();

    setState(() {
      _savedPin = pin;
      _unlocked = pin == null || pin.isEmpty;
      _allPages = pages;
      _students = students;
      _activeId = prefs.getString('active_student_id');
      _loading = false;
    });
  }

  Future<void> _saveStudents() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('students_json', jsonEncode(_students.map((e) => e.toJson()).toList()));
    if (_activeId != null) await prefs.setString('active_student_id', _activeId!);
  }

  void _addStudent(String name, int startIdx) {
    final p = _allPages[startIdx];
    final stu = StudentProfile(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: name,
      startPageIndex: startIdx,
      dayCount: 1,
      reviewIndices: [],
      todayNewIndices: [startIdx],
      nextPageIndex: min(startIdx + 1, _allPages.length - 1),
      reviewCompletedToday: true,
      lastTeacherMessage:
          'خوش كەپسىز $name! دەرسىڭىز ${p.locationText} دىن بېكىتىلىپ قۇلۇپلاندى. مىكروفوننى بېسىپ تىلاۋەتنى باشلاڭ.',
      history: [],
    );
    setState(() {
      _students.add(stu);
      _activeId = stu.id;
    });
    _saveStudents();
  }

  void _resetStudent(StudentProfile target, int newIdx) {
    final p = _allPages[newIdx];
    setState(() {
      target.dayCount = 1;
      target.reviewIndices = [];
      target.todayNewIndices = [newIdx];
      target.nextPageIndex = min(newIdx + 1, _allPages.length - 1);
      target.reviewCompletedToday = true;
      target.history.clear();
      target.lastTeacherMessage = 'بىرىنچى تاللاش بىكار قىلىنىپ، ${p.locationText} دىن قايتا قۇلۇپلاندى.';
    });
    _saveStudents();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_unlocked && _savedPin != null) {
      return PinLockScreen(expectedPin: _savedPin!, onUnlocked: () => setState(() => _unlocked = true));
    }
    if (_students.isEmpty) {
      return FirstTimeSetupScreen(allPages: _allPages, isFirst: true, onComplete: _addStudent);
    }
    final active = _students.firstWhere((s) => s.id == _activeId, orElse: () => _students.first);
    return MainHomePage(
      key: ValueKey(active.id),
      allPages: _allPages,
      students: _students,
      activeStudent: active,
      currentPin: _savedPin,
      onSaveStudents: _saveStudents,
      onSwitchStudent: (id) {
        setState(() => _activeId = id);
        _saveStudents();
      },
      onAddStudent: _addStudent,
      onResetStudentTrack: _resetStudent,
      onPinChanged: (p) => setState(() => _savedPin = p),
    );
  }
}

class FirstTimeSetupScreen extends StatefulWidget {
  final List<QuranPageData> allPages;
  final bool isFirst;
  final void Function(String name, int startIdx) onComplete;
  const FirstTimeSetupScreen({super.key, required this.allPages, required this.isFirst, required this.onComplete});

  @override
  State<FirstTimeSetupScreen> createState() => _FirstTimeSetupScreenState();
}

class _FirstTimeSetupScreenState extends State<FirstTimeSetupScreen> {
  final _nameCtrl = TextEditingController();
  int _selectedIdx = 0;

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = widget.isFirst ? '1-ئوقۇغۇچى' : '2-ئوقۇغۇچى';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sel = widget.allPages[_selectedIdx];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isFirst ? 'تۇنجى قېتىملىق دەرس بېكىتىش' : 'يېڭى ئوقۇغۇچى قوشۇش'),
        backgroundColor: const Color(0xFF0F6E52),
        foregroundColor: Colors.white,
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFE6F4EF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF0F6E52)),
              ),
              child: const Text(
                'ئەسكەرتىش: يادلاشنى باشلايدىغان ئورۇننى پەقەت ھازىر بىر قېتىملا تاللايسىز. بېكىتىپ بولغاندىن كېيىن ئۇستاز رۇخسىتىسىز سەھىپە ئاتلاشقا بولمايدۇ.',
                style: TextStyle(fontSize: 14, height: 1.5),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'ئوقۇغۇچى ئىسمى', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            Text('باشلاش ئورنى: ${sel.locationText}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: widget.allPages.length,
                itemBuilder: (_, idx) {
                  final p = widget.allPages[idx];
                  final isSel = idx == _selectedIdx;
                  return Card(
                    color: isSel ? const Color(0xFFE6F4EF) : null,
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: isSel ? const Color(0xFF0F6E52) : Colors.grey.shade400,
                        foregroundColor: Colors.white,
                        child: Text('${p.page}', style: const TextStyle(fontSize: 12)),
                      ),
                      title: Text('${p.surah} (${p.juz}-پارە)'),
                      subtitle: Text(p.ayahs.first.text, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: isSel ? const Icon(Icons.check_circle, color: Color(0xFF0F6E52)) : null,
                      onTap: () => setState(() => _selectedIdx = idx),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                icon: const Icon(Icons.lock),
                label: const Text('دەرس ئورنىنى بېكىتىپ قۇلۇپلاش', style: TextStyle(fontSize: 16)),
                onPressed: () {
                  final n = _nameCtrl.text.trim().isEmpty ? 'ئوقۇغۇچى' : _nameCtrl.text.trim();
                  widget.onComplete(n, _selectedIdx);
                  if (!widget.isFirst && mounted) Navigator.pop(context);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PinLockScreen extends StatefulWidget {
  final String expectedPin;
  final VoidCallback onUnlocked;
  const PinLockScreen({super.key, required this.expectedPin, required this.onUnlocked});

  @override
  State<PinLockScreen> createState() => _PinLockScreenState();
}

class _PinLockScreenState extends State<PinLockScreen> {
  String _input = '', _error = '';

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.lock_outline, size: 56, color: Color(0xFF0F6E52)),
            const SizedBox(height: 12),
            const Text('قۇرئان ئۇستازى — مەخپىي قۇلۇپ', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 24),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(4, (i) => Container(
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _input.length ? const Color(0xFF0F6E52) : Colors.grey.shade300,
                  ),
                )),
              ),
            ),
            const SizedBox(height: 12),
            Text(_error, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 20),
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
                        height: 58,
                        child: OutlinedButton(
                          onPressed: () => _onDigit(n),
                          child: Text(n, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    const SizedBox(width: 72, height: 58),
                    SizedBox(
                      width: 72,
                      height: 58,
                      child: OutlinedButton(
                        onPressed: () => _onDigit('0'),
                        child: const Text('0', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    SizedBox(
                      width: 72,
                      height: 58,
                      child: IconButton(
                        onPressed: () {
                          if (_input.isNotEmpty) setState(() => _input = _input.substring(0, _input.length - 1));
                        },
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
  final List<StudentProfile> students;
  final StudentProfile activeStudent;
  final String? currentPin;
  final Future<void> Function() onSaveStudents;
  final ValueChanged<String> onSwitchStudent;
  final void Function(String name, int startIdx) onAddStudent;
  final void Function(StudentProfile target, int newStartIdx) onResetStudentTrack;
  final ValueChanged<String?> onPinChanged;

  const MainHomePage({
    super.key,
    required this.allPages,
    required this.students,
    required this.activeStudent,
    required this.currentPin,
    required this.onSaveStudents,
    required this.onSwitchStudent,
    required this.onAddStudent,
    required this.onResetStudentTrack,
    required this.onPinChanged,
  });

  @override
  State<MainHomePage> createState() => _MainHomePageState();
}

class _MainHomePageState extends State<MainHomePage> {
  static const int _passThreshold = 90;
  int _selectedTab = 0;

  final AudioRecorder _audioRecorder = AudioRecorder();
  final AudioPlayer _alertPlayer = AudioPlayer();
  final FastQuranAsrEngine _asrEngine = FastQuranAsrEngine();

  StreamSubscription<Uint8List>? _micSub;
  bool _isReciting = false, _sessionCompleted = false, _isPreparingEngine = false, _isDecodingSlice = false;

  List<PageWordItem> _sessionWords = [];
  List<int> _expectedWordIndices = [];
  int _cursorPos = 0, _mistakeCount = 0, _pauseCount = 0, _tajweedErrorCount = 0, _stuckAttemptsAtCursor = 0;
  bool _stoppedOnError = false;
  String _hintPreviewText = '', _liveHeardText = '';

  final List<double> _speechBuffer = [];
  int _silenceMs = 0, _voicedMs = 0;
  bool _pauseCountedForCurrentGap = false;

  StudentProfile get _student => widget.activeStudent;

  @override
  void initState() {
    super.initState();
    _prepareSessionWords();
    _asrEngine.initialize();
  }

  @override
  void dispose() {
    _micSub?.cancel();
    _audioRecorder.dispose();
    _alertPlayer.dispose();
    _asrEngine.dispose();
    super.dispose();
  }

  QuranPageData _getPage(int idx) => widget.allPages[idx.clamp(0, widget.allPages.length - 1)];

  List<QuranPageData> _currentTargetPages() {
    final needsRev = _student.reviewIndices.isNotEmpty && !_student.reviewCompletedToday;
    return (needsRev ? _student.reviewIndices : _student.todayNewIndices).map(_getPage).toList();
  }

  void _prepareSessionWords({bool resetCompletion = false}) {
    final items = <PageWordItem>[];
    final wordIndices = <int>[];
    for (final page in _currentTargetPages()) {
      for (final ayah in page.ayahs) {
        for (final raw in ayah.text.split(RegExp(r'\s+'))) {
          final t = raw.trim();
          final norm = _normalizeArabic(t);
          if (t.isNotEmpty && norm.isNotEmpty) {
            wordIndices.add(items.length);
            items.add(PageWordItem(
              displayWord: t,
              normWord: norm,
              isAyahMarker: false,
              hasMaddOrGhunnah: _wordHasMaddOrGhunnah(t),
            ));
          }
        }
        items.add(PageWordItem(
          displayWord: '﴿${ayah.num}﴾',
          normWord: '',
          isAyahMarker: true,
          hasMaddOrGhunnah: false,
        ));
      }
    }
    setState(() {
      _sessionWords = items;
      _expectedWordIndices = wordIndices;
      _cursorPos = 0;
      _mistakeCount = 0;
      _pauseCount = 0;
      _tajweedErrorCount = 0;
      _stoppedOnError = false;
      _stuckAttemptsAtCursor = 0;
      _hintPreviewText = '';
      _liveHeardText = '';
      if (resetCompletion) _sessionCompleted = false;
    });
  }

  void _registerStuckAttempt() {
    if (_cursorPos >= _expectedWordIndices.length) return;
    final expWord = _sessionWords[_expectedWordIndices[_cursorPos]];
    _stuckAttemptsAtCursor++;
    final totalBase = _countBaseArabicLetters(expWord.displayWord);
    if (_stuckAttemptsAtCursor >= 2 && totalBase >= 2) {
      int baseTarget = _stuckAttemptsAtCursor >= 4 ? 3 : 2;
      if (expWord.normWord.startsWith('ال') && totalBase >= 5) {
        baseTarget += 2;
      } else if ((expWord.normWord.startsWith('وال') ||
              expWord.normWord.startsWith('فال') ||
              expWord.normWord.startsWith('بال')) &&
          totalBase >= 6) {
        baseTarget += 2;
      }
      final safeCount = min(baseTarget, max(1, totalBase - 1));
      expWord.hintLetterCount = max(expWord.hintLetterCount, safeCount);
      _hintPreviewText = _extractHintPrefix(expWord.displayWord, expWord.hintLetterCount);
    }
  }

  Future<void> _playMistakeAlert() async {
    try {
      HapticFeedback.heavyImpact();
      await _alertPlayer.stop();
      await _alertPlayer.play(AssetSource('alert.wav'));
    } catch (_) {}
  }

  Future<void> _startRecitation() async {
    if (_isReciting || _isPreparingEngine) return;
    if (!await _audioRecorder.hasPermission()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تىلاۋەتنى ئاڭلاش ئۈچۈن مىكروفون رۇخسىتى كېرەك.')),
        );
      }
      return;
    }

    setState(() => _isPreparingEngine = true);
    await _asrEngine.initialize();
    _prepareSessionWords(resetCompletion: true);
    _speechBuffer.clear();
    _silenceMs = 0;
    _voicedMs = 0;
    _pauseCountedForCurrentGap = false;

    final stream = await _audioRecorder.startStream(
      const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1),
    );
    _micSub = stream.listen(_handleMicBytes);

    setState(() {
      _isPreparingEngine = false;
      _isReciting = true;
    });
  }

  void _handleMicBytes(Uint8List bytes) {
    if (!_isReciting || bytes.lengthInBytes < 2) return;
    final bd = ByteData.sublistView(bytes);
    final n = bytes.lengthInBytes ~/ 2;
    double sumSq = 0;
    final chunk = List<double>.filled(n, 0.0);
    for (int i = 0; i < n; i++) {
      final v = bd.getInt16(i * 2, Endian.little) / 32768.0;
      chunk[i] = v;
      sumSq += v * v;
    }
    final rms = sqrt(sumSq / n);
    final chunkMs = ((n / 16000.0) * 1000).round();

    if (rms > 0.015) {
      _silenceMs = 0;
      _pauseCountedForCurrentGap = false;
      _voicedMs += chunkMs;
      _speechBuffer.addAll(chunk);
    } else {
      _silenceMs += chunkMs;
      if (_speechBuffer.isNotEmpty) _speechBuffer.addAll(chunk);
      if (_cursorPos < _expectedWordIndices.length && _silenceMs >= 1800 && !_pauseCountedForCurrentGap) {
        _pauseCountedForCurrentGap = true;
        if (mounted) {
          setState(() {
            if (_cursorPos > 0) _pauseCount++;
            _registerStuckAttempt();
          });
        }
      }
    }

    final pauseTrigger = _voicedMs >= 320 && _silenceMs >= 320;
    final contTrigger = _speechBuffer.length >= 21600;
    if ((pauseTrigger || contTrigger) && !_isDecodingSlice) {
      final slice = Float32List.fromList(_speechBuffer);
      final sliceVoiced = _voicedMs;
      if (contTrigger && _speechBuffer.length > 3200) {
        final tail = _speechBuffer.sublist(_speechBuffer.length - 3200);
        _speechBuffer..clear()..addAll(tail);
        _voicedMs = 200;
      } else {
        _speechBuffer.clear();
        _voicedMs = 0;
      }
      _decodeAndAlignSlice(slice, sliceVoiced);
    }
  }

  Future<void> _decodeAndAlignSlice(Float32List slice, int sliceVoicedMs) async {
    _isDecodingSlice = true;
    try {
      final text = await _asrEngine.transcribeSlice(slice);
      if (!mounted || !_isReciting) return;
      final heard = _normalizeArabic(text).split(' ').where((w) => w.isNotEmpty).toList();
      if (heard.isNotEmpty) _processRecognizedWords(heard, sliceVoicedMs, text);
    } finally {
      _isDecodingSlice = false;
    }
  }

  bool _isExactOrUthmaniMatch(String exp, String heard) {
    if (exp == heard || _isMakhrajConfusion(exp, heard)) return true;
    return exp.length >= 4 && heard.length >= 4 && _levenshtein(exp, heard) <= 1;
  }

  void _applyMatchedWord(PageWordItem expWord, String heard, int avgMs) {
    if (expWord.hadMistake) {
      expWord.status = WordStatus.wrong;
      return;
    }
    if (_isMakhrajConfusion(expWord.normWord, heard) || (expWord.hasMaddOrGhunnah && avgMs < 220)) {
      expWord.status = WordStatus.tajweedWarn;
      _tajweedErrorCount++;
    } else {
      expWord.status = WordStatus.correct;
    }
  }

  void _processRecognizedWords(List<String> heardWords, int sliceVoicedMs, String rawText) {
    final avgMs = sliceVoicedMs ~/ max(1, heardWords.length);
    bool madeProgress = false, hitError = false, sawEchoOnly = false;

    setState(() {
      _liveHeardText = rawText;
      for (final heard in heardWords) {
        if (_cursorPos >= _expectedWordIndices.length) break;
        final expWord = _sessionWords[_expectedWordIndices[_cursorPos]];

        if (_isExactOrUthmaniMatch(expWord.normWord, heard)) {
          _applyMatchedWord(expWord, heard, avgMs);
          _cursorPos++;
          _stoppedOnError = false;
          _stuckAttemptsAtCursor = 0;
          _hintPreviewText = '';
          madeProgress = true;
          continue;
        }

        bool isEcho = false;
        for (int b = 1; b <= 3; b++) {
          if (_cursorPos - b >= 0 &&
              _isExactOrUthmaniMatch(_sessionWords[_expectedWordIndices[_cursorPos - b]].normWord, heard)) {
            isEcho = true;
            break;
          }
        }
        if (isEcho) {
          sawEchoOnly = true;
          continue;
        }

        if (_cursorPos + 1 < _expectedWordIndices.length) {
          final nextItem = _sessionWords[_expectedWordIndices[_cursorPos + 1]];
          if (_isExactOrUthmaniMatch(nextItem.normWord, heard)) {
            expWord.status = WordStatus.wrong;
            expWord.hadMistake = true;
            _mistakeCount++;
            _cursorPos++;
            _applyMatchedWord(nextItem, heard, avgMs);
            _cursorPos++;
            _stuckAttemptsAtCursor = 0;
            _hintPreviewText = '';
            hitError = true;
            madeProgress = true;
            continue;
          }
        }

        if (!expWord.hadMistake) {
          expWord.hadMistake = true;
          _mistakeCount++;
        }
        expWord.status = WordStatus.wrong;
        _stoppedOnError = true;
        hitError = true;
        _registerStuckAttempt();
        break;
      }

      if (!madeProgress && !hitError && sawEchoOnly) _registerStuckAttempt();

      if (madeProgress && _cursorPos > 0) {
        final limit = _cursorPos >= _expectedWordIndices.length ? _sessionWords.length : _expectedWordIndices[_cursorPos];
        for (int k = 0; k < limit; k++) {
          if (_sessionWords[k].isAyahMarker) _sessionWords[k].status = WordStatus.correct;
        }
      }
    });

    if (hitError) _playMistakeAlert();
    if (_cursorPos >= _expectedWordIndices.length) _finishRecitationAndGrade();
  }

  void _skipCurrentWord() {
    if (_cursorPos >= _expectedWordIndices.length) return;
    setState(() {
      final item = _sessionWords[_expectedWordIndices[_cursorPos]];
      if (!item.hadMistake) {
        item.hadMistake = true;
        _mistakeCount++;
      }
      item.status = WordStatus.wrong;
      _cursorPos++;
      _stoppedOnError = false;
      _stuckAttemptsAtCursor = 0;
      _hintPreviewText = '';
    });
    if (_cursorPos >= _expectedWordIndices.length) _finishRecitationAndGrade();
  }

  Future<void> _finishRecitationAndGrade() async {
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _audioRecorder.stop();
    } catch (_) {}
    if (!_isReciting) return;

    final total = max(1, _expectedWordIndices.length);
    final okCount = _expectedWordIndices
        .where((i) =>
            _sessionWords[i].status == WordStatus.correct ||
            _sessionWords[i].status == WordStatus.tajweedWarn)
        .length;

    double rawScore = (okCount / total) * 100.0 - (_mistakeCount * 3.0) - (_pauseCount * 2.0) - (_tajweedErrorCount * 2.0);
    final score = rawScore.round().clamp(0, 100);
    final needsReview = _student.reviewIndices.isNotEmpty && !_student.reviewCompletedToday;

    setState(() {
      _isReciting = false;
      _sessionCompleted = true;
      _stoppedOnError = false;
      _hintPreviewText = '';

      if (needsReview) {
        final loc = _student.reviewIndices.map((i) => _getPage(i).locationText).join(' + ');
        if (score >= _passThreshold) {
          _student.reviewCompletedToday = true;
          final nextLoc = _student.todayNewIndices.map((i) => _getPage(i).locationText).join(' + ');
          _student.lastTeacherMessage = 'بارىكاللا! تەكرارىڭىز پىششىق ($score%). ئەمدى يېڭى دەرس ($nextLoc) نى ئوقۇڭ.';
        } else {
          _student.lastTeacherMessage = 'تەكرار پىشمىدى ($score%). يېڭى دەرسكە ئۆتۈش ئۈچۈن $_passThreshold% تىن ئاشۇرۇڭ.';
        }
        _student.history.insert(
          0,
          DailyRecord(
            date: '${_student.dayCount}-كۈن',
            type: 'تەكرار',
            location: loc,
            score: score,
            mistakes: _mistakeCount,
            pauses: _pauseCount,
            tajweedErrors: _tajweedErrorCount,
            decision: score >= _passThreshold ? 'پىششىق بولدى' : 'قايتا تەكرارلىنىدۇ',
          ),
        );
      } else {
        final curLoc = _student.todayNewIndices.map((i) => _getPage(i).locationText).join(' + ');
        String dec;
        if (score >= _passThreshold) {
          _student.reviewIndices = List.from(_student.todayNewIndices);
          final nextIdx = min(_student.nextPageIndex, widget.allPages.length - 1);
          _student.todayNewIndices = [nextIdx];
          if (_student.nextPageIndex < widget.allPages.length) _student.nextPageIndex++;
          dec = 'نەتىجە: $score% (پىشقان!).\n📌 ئەتىكى يېڭى دەرس: ${_getPage(nextIdx).locationText}.\n📌 ئەتىكى تەكرار: $curLoc.';
        } else if (score >= 75) {
          if (_student.nextPageIndex < widget.allPages.length && !_student.todayNewIndices.contains(_student.nextPageIndex)) {
            _student.todayNewIndices.add(_student.nextPageIndex);
            _student.nextPageIndex++;
          }
          final merged = _student.todayNewIndices.map((i) => _getPage(i).locationText).join(' + ');
          dec = 'نەتىجە: $score% (ئوتتۇرا).\n📌 ئەتىكى دەرس: كېيىنكى سەھىپە بىلەن قوشۇپ ($merged) تىڭشىلىدۇ.';
        } else {
          dec = 'نەتىجە: $score% (پىشمىدى).\n📌 ئەتىمۇ يېڭى دەرس بېرىلمەيدۇ، مۇشۇ دەرس ($curLoc) قايتا تىڭشىلىدۇ.';
        }
        _student.history.insert(
          0,
          DailyRecord(
            date: '${_student.dayCount}-كۈن',
            type: 'يېڭى دەرس',
            location: curLoc,
            score: score,
            mistakes: _mistakeCount,
            pauses: _pauseCount,
            tajweedErrors: _tajweedErrorCount,
            decision: dec,
          ),
        );
        _student.dayCount++;
        _student.reviewCompletedToday = _student.reviewIndices.isEmpty;
        _student.lastTeacherMessage = dec;
      }
    });
    await widget.onSaveStudents();
    _prepareSessionWords(resetCompletion: false);
  }

  Future<void> _confirmResetFirstChoice() async {
    if (widget.currentPin != null && widget.currentPin!.isNotEmpty) {
      String entered = '';
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('ئوقۇتقۇچى PIN نومۇرىنى كىرگۈزۈڭ'),
          content: TextField(keyboardType: TextInputType.number, maxLength: 4, obscureText: true, onChanged: (v) => entered = v),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('بىكار قىلىش')),
            FilledButton(onPressed: () => Navigator.pop(ctx, entered == widget.currentPin), child: const Text('تەستىقلاش')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!mounted) return;
    int chosenIdx = _student.startPageIndex;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('بىرىنچى تاللاشنى بىكار قىلىپ قايتا بېكىتىش'),
          content: SizedBox(
            width: double.maxFinite,
            height: 300,
            child: Column(
              children: [
                Text(widget.allPages[chosenIdx].locationText, style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    itemCount: widget.allPages.length,
                    itemBuilder: (_, i) {
                      final p = widget.allPages[i];
                      return ListTile(
                        dense: true,
                        selected: i == chosenIdx,
                        title: Text('${p.page}-سەھىپە: ${p.surah} (${p.juz}-پارە)'),
                        onTap: () => setDlg(() => chosenIdx = i),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بىكار قىلىش')),
            FilledButton(
              onPressed: () {
                widget.onResetStudentTrack(_student, chosenIdx);
                Navigator.pop(ctx);
                _prepareSessionWords(resetCompletion: true);
              },
              child: const Text('قايتا قۇلۇپلاش'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _setPinDialog() async {
    String pin = '';
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('4 خانىلىق مەخپىي نومۇر بېكىتىش'),
        content: TextField(keyboardType: TextInputType.number, maxLength: 4, obscureText: true, onChanged: (v) => pin = v),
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

  @override
  Widget build(BuildContext context) {
    final pages = [_buildTeacherTab(), _buildLockedMushafTab(), _buildReportsTab(), _buildStudentsTab()];
    return Scaffold(
      appBar: AppBar(
        title: Text('قۇرئان ئۇستازى — ${_student.name}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        backgroundColor: const Color(0xFF0F6E52),
        foregroundColor: Colors.white,
        actions: [Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Center(child: Text('${_student.dayCount}-كۈن')))],
      ),
      body: pages[_selectedTab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: (i) => setState(() => _selectedTab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.mic), label: 'دەرس تىڭشاش'),
          NavigationDestination(icon: Icon(Icons.menu_book), label: 'مۇسھەپ'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'نەتىجە'),
          NavigationDestination(icon: Icon(Icons.manage_accounts), label: 'ئوقۇغۇچىلار'),
        ],
      ),
    );
  }

  Widget _buildTeacherTab() {
    final needsRev = _student.reviewIndices.isNotEmpty && !_student.reviewCompletedToday;
    final loc = _currentTargetPages().map((p) => p.locationText).join(' + ');
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _stoppedOnError ? Colors.red.shade50 : (_hintPreviewText.isNotEmpty ? Colors.amber.shade50 : const Color(0xFFE6F4EF)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _stoppedOnError ? Colors.red.shade700 : (_hintPreviewText.isNotEmpty ? Colors.amber.shade700 : const Color(0xFF0F6E52))),
            ),
            child: Row(
              children: [
                Icon(_stoppedOnError ? Icons.warning_amber_rounded : (_hintPreviewText.isNotEmpty ? Icons.lightbulb : Icons.record_voice_over),
                    color: _stoppedOnError ? Colors.red.shade700 : (_hintPreviewText.isNotEmpty ? Colors.amber.shade800 : const Color(0xFF0F6E52)), size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _stoppedOnError
                        ? '❌ خاتا ئوقۇلدى! قىزىل سۆزنى توغرا ئوقۇپ داۋاملاشتۇرۇڭ.'
                        : (_hintPreviewText.isNotEmpty ? '💡 تەلقىن: كېيىنكى سۆز «$_hintPreviewText» بىلەن باشلىنىدۇ!' : _student.lastTeacherMessage),
                    style: const TextStyle(fontSize: 14, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _miniCounter('خاتالىق', _mistakeCount, Colors.red.shade700),
              const SizedBox(width: 8),
              _miniCounter('توختاش', _pauseCount, Colors.orange.shade800),
              const SizedBox(width: 8),
              _miniCounter('تەجۋىد', _tajweedErrorCount, Colors.amber.shade900),
            ],
          ),
          const SizedBox(height: 10),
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
                        label: Text(needsRev ? '1-باسقۇچ: تەكرار تىڭشاش' : '2-باسقۇچ: يېڭى دەرس',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        backgroundColor: needsRev ? Colors.orange.shade700 : const Color(0xFF0F6E52),
                      ),
                      Text('$_cursorPos/${_expectedWordIndices.length} سۆز', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F6E52))),
                    ],
                  ),
                  Text(loc, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  const Text('🟢 توغرا   🟡 تەجۋىد خاتاسى   🔴 خاتا ئوقۇلدى', style: TextStyle(fontSize: 12, color: Colors.grey)),
                  const Divider(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: const Color(0xFFFFFBF2), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.amber.shade200)),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: List.generate(_sessionWords.length, (i) {
                        final w = _sessionWords[i];
                        final isCur = _cursorPos < _expectedWordIndices.length && _expectedWordIndices[_cursorPos] == i;

                        if (w.status == WordStatus.wrong) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(color: Colors.red.shade100, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.red.shade700, width: 1.6)),
                            child: Text(w.displayWord, style: TextStyle(fontSize: 21, color: Colors.red.shade900, fontWeight: FontWeight.bold)),
                          );
                        }
                        if (w.status == WordStatus.tajweedWarn) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(color: Colors.amber.shade200, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.amber.shade800, width: 1.6)),
                            child: Text(w.displayWord, style: TextStyle(fontSize: 21, color: Colors.brown.shade900, fontWeight: FontWeight.bold)),
                          );
                        }
                        if (w.status == WordStatus.correct) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(color: w.isAyahMarker ? Colors.transparent : Colors.green.shade100, borderRadius: BorderRadius.circular(5)),
                            child: Text(w.displayWord, style: TextStyle(fontSize: w.isAyahMarker ? 17 : 21, color: w.isAyahMarker ? const Color(0xFF0F6E52) : Colors.green.shade900)),
                          );
                        }
                        if (w.isAyahMarker) return Text(w.displayWord, style: TextStyle(fontSize: 16, color: Colors.grey.shade400));

                        if (_isReciting && w.hintLetterCount > 0) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade100,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: Colors.orange.shade700, width: 1.6),
                              boxShadow: [BoxShadow(color: Colors.amber.shade300, blurRadius: 8, spreadRadius: 1)],
                            ),
                            child: Text(_extractHintPrefix(w.displayWord, w.hintLetterCount),
                                style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold, color: Colors.brown.shade900)),
                          );
                        }
                        if (_sessionCompleted) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(color: Colors.grey.shade200, borderRadius: BorderRadius.circular(5)),
                            child: Text(w.displayWord, style: TextStyle(fontSize: 21, color: Colors.grey.shade700)),
                          );
                        }
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: isCur ? Colors.amber.shade50 : Colors.grey.shade200,
                            borderRadius: BorderRadius.circular(6),
                            border: isCur ? Border.all(color: const Color(0xFF0F6E52), width: 1.5) : null,
                          ),
                          child: Text(isCur ? '▼ •••' : '••••', style: TextStyle(fontSize: 16, color: isCur ? const Color(0xFF0F6E52) : Colors.grey.shade500)),
                        );
                      }),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_isReciting && (_stoppedOnError || _stuckAttemptsAtCursor >= 2))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: OutlinedButton.icon(icon: const Icon(Icons.skip_next), label: const Text('يەنىلا ئوقۇيالمىدىم (كېيىنكى سۆزگە ئاتلاش)'), onPressed: _skipCurrentWord),
            ),
          SizedBox(
            height: 58,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _isReciting ? Colors.red.shade700 : const Color(0xFF0F6E52)),
              icon: _isPreparingEngine
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : Icon(_isReciting ? Icons.stop_circle : Icons.mic, size: 28),
              label: Text(
                _isPreparingEngine ? 'ئۇستاز تەييارلىنىۋاتىدۇ...' : (_isReciting ? 'ئوقۇپ تۈگەتتىم — باھالاش' : 'تىلاۋەتنى باشلاش (مىكروفون)'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              onPressed: _isPreparingEngine ? null : () => _isReciting ? _finishRecitationAndGrade() : _startRecitation(),
            ),
          ),
          if (_liveHeardText.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('ئاڭلانغىنى: $_liveHeardText', textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: Colors.grey)),
          ],
        ],
      ),
    );
  }

  Widget _miniCounter(String label, int val, Color color) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.grey.shade300)),
          child: Column(children: [
            Text('$val', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
            Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ]),
        ),
      );

  Widget _buildLockedMushafTab() => Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: const Color(0xFFE6F4EF),
            child: const Row(children: [
              Icon(Icons.lock, color: Color(0xFF0F6E52), size: 20),
              SizedBox(width: 8),
              Expanded(child: Text('مۇسھەپ كۆرۈش ھالىتى (قۇلۇپلانغان): سەھىپىنى پەقەت ئۇستاز ئالغا سۈرىدۇ.', style: TextStyle(fontSize: 13))),
            ]),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: widget.allPages.length,
              itemBuilder: (_, idx) {
                final p = widget.allPages[idx];
                final isCur = _student.todayNewIndices.contains(idx);
                final isRev = _student.reviewIndices.contains(idx);
                return Card(
                  color: isCur ? const Color(0xFFE6F4EF) : (isRev ? Colors.orange.shade50 : null),
                  child: ListTile(
                    leading: CircleAvatar(backgroundColor: const Color(0xFF0F6E52), foregroundColor: Colors.white, child: Text('${p.page}', style: const TextStyle(fontSize: 12))),
                    title: Text('${p.surah} (${p.juz}-پارە)'),
                    subtitle: Text(p.ayahs.first.text, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: isCur ? const Chip(label: Text('بۈگۈنكى دەرس')) : (isRev ? const Chip(label: Text('تەكرار')) : null),
                  ),
                );
              },
            ),
          ),
        ],
      );

  Widget _buildReportsTab() {
    final hist = _student.history;
    double avg(List<DailyRecord> l) => l.isEmpty ? 0 : l.map((e) => e.score).reduce((a, b) => a + b) / l.length;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: _statBox('ھەپتىلىك', '${avg(hist.take(7).toList()).toStringAsFixed(0)}%', Icons.date_range)),
            const SizedBox(width: 8),
            Expanded(child: _statBox('ئايلىق', '${avg(hist.take(30).toList()).toStringAsFixed(0)}%', Icons.calendar_month)),
            const SizedBox(width: 8),
            Expanded(child: _statBox('ئومۇمىي', '${avg(hist).toStringAsFixed(0)}%', Icons.star)),
          ]),
          const SizedBox(height: 14),
          const Text('كۈندىلىك خاتىرە:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Expanded(
            child: hist.isEmpty
                ? const Center(child: Text('تېخى دەرس خاتىرىسى يوق.'))
                : ListView.builder(
                    itemCount: hist.length,
                    itemBuilder: (_, idx) {
                      final item = hist[idx];
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: item.score >= _passThreshold ? Colors.green : (item.score >= 75 ? Colors.orange : Colors.red),
                            foregroundColor: Colors.white,
                            child: Text('${item.score}%', style: const TextStyle(fontSize: 12)),
                          ),
                          title: Text('${item.date} — ${item.type}'),
                          subtitle: Text('${item.location}\nخاتالىق: ${item.mistakes} | توختاش: ${item.pauses} | تەجۋىد: ${item.tajweedErrors}\n${item.decision}'),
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

  Widget _buildStudentsTab() {
    final hasPin = widget.currentPin != null && widget.currentPin!.isNotEmpty;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('ئوقۇغۇچىلار تىزىملىكى:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        ...widget.students.map((s) {
          final isAct = s.id == _student.id;
          return Card(
            color: isAct ? const Color(0xFFE6F4EF) : null,
            child: ListTile(
              leading: Icon(isAct ? Icons.person : Icons.person_outline, color: const Color(0xFF0F6E52)),
              title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('${s.dayCount}-كۈن • ${_getPage(s.todayNewIndices.first).locationText}'),
              trailing: isAct ? const Chip(label: Text('ھازىرقى')) : TextButton(onPressed: () => widget.onSwitchStudent(s.id), child: const Text('ئالماشتۇرۇش')),
            ),
          );
        }),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.person_add),
          label: const Text('يېڭى ئوقۇغۇچى (2-ئوقۇغۇچى) قوشۇش'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FirstTimeSetupScreen(allPages: widget.allPages, isFirst: false, onComplete: widget.onAddStudent))),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          icon: const Icon(Icons.restart_alt, color: Colors.red),
          label: const Text('بىرىنچى قېتىمقى تاللاشنى بىكار قىلىپ قايتا بېكىتىش', style: TextStyle(color: Colors.red)),
          onPressed: _confirmResetFirstChoice,
        ),
        const Divider(height: 28),
        Card(
          child: ListTile(
            leading: Icon(hasPin ? Icons.lock : Icons.lock_open, color: const Color(0xFF0F6E52)),
            title: const Text('دىتال مەخپىي قۇلۇپى (PIN)'),
            subtitle: Text(hasPin ? 'قۇلۇپ ئوچۇق' : 'تېخى قۇلۇپ قويۇلمىدى'),
            trailing: hasPin
                ? TextButton(
                    onPressed: () async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.remove('app_pin');
                      widget.onPinChanged(null);
                    },
                    child: const Text('ئۆچۈرۈش'),
                  )
                : FilledButton(onPressed: _setPinDialog, child: const Text('بېكىتىش')),
          ),
        ),
        const SizedBox(height: 10),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('بىخەتەرلىك قوغدىشى', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                SizedBox(height: 8),
                Text('✅ 100% تور سىرتىدا (ئىنتېرنېت تاقاق)'),
                Text('✅ كامېرا، ئورۇن بەلگىلەش يوق'),
                Text('✅ ئاۋاز تېلېفونغا ساقلانمايدۇ'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _statBox(String t, String v, IconData icon) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Icon(icon, color: const Color(0xFF0F6E52), size: 24),
            const SizedBox(height: 4),
            Text(v, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            Text(t, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ]),
        ),
      );
}
