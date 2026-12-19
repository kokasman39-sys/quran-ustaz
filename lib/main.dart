import 'package:flutter/material.dart';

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
      home: const MainHomePage(),
    );
  }
}

class QuranLesson {
  final int juz;
  final String surah;
  final int page;
  final String sampleText;

  const QuranLesson({
    required this.juz,
    required this.surah,
    required this.page,
    required this.sampleText,
  });

  String get locationText => '$juz-پارە، $surah سۈرىسى، $page-سەھىپە';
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
}

// سىناق ئۈچۈن دەسلەپكى بىر نەچچە بەت (2-باسقۇچتا تولۇق 604 بەت قوشۇلىدۇ)
const List<QuranLesson> samplePages = [
  QuranLesson(
    juz: 1,
    surah: 'فاتىھە',
    page: 1,
    sampleText: 'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ ﴿١﴾ الْحَمْدُ لِلَّهِ رَبِّ الْعَالَمِينَ ﴿٢﴾ الرَّحْمَٰنِ الرَّحِيمِ ﴿٣﴾',
  ),
  QuranLesson(
    juz: 1,
    surah: 'بەقەرە',
    page: 2,
    sampleText: 'الم ﴿١﴾ ذَٰلِكَ الْكِتَابُ لَا رَيْبَ ۛ فِيهِ ۛ هُدًى لِّلْمُتَّقِينَ ﴿٢﴾',
  ),
  QuranLesson(
    juz: 1,
    surah: 'بەقەرە',
    page: 3,
    sampleText: 'إِنَّ الَّذِينَ كَفَرُوا سَوَاءٌ عَلَيْهِمْ أَأَنذَرْتَهُمْ أَمْ لَمْ تُنذِرْهُمْ لَا يُؤْمِنُونَ ﴿٦﴾',
  ),
  QuranLesson(
    juz: 1,
    surah: 'بەقەرە',
    page: 4,
    sampleText: 'وَمِنَ النَّاسِ مَن يَقُولُ آمَنَّا بِاللَّهِ وَبِالْيَوْمِ الْآخِرِ وَمَا هُم بِمُؤْمِنِينَ ﴿٨﴾',
  ),
  QuranLesson(
    juz: 1,
    surah: 'بەقەرە',
    page: 5,
    sampleText: 'يُخَادِعُونَ اللَّهَ وَالَّذِينَ آمَنُوا وَمَا يَخْدَعُونَ إِلَّا أَنفُسَهُمْ وَمَا يَشْعُرُونَ ﴿٩﴾',
  ),
];

class MainHomePage extends StatefulWidget {
  const MainHomePage({super.key});

  @override
  State<MainHomePage> createState() => _MainHomePageState();
}

class _MainHomePageState extends State<MainHomePage> {
  int _selectedTab = 0;
  int _dayCount = 1;

  // دەرس ھالىتى
  List<int> _reviewIndices = []; // تەكرار قىلىنىدىغان بەتلەر
  List<int> _todayNewIndices = [0]; // بۈگۈنكى يېڭى دەرس
  int _nextPageIndex = 1;

  bool _reviewCompletedToday = false;
  double _testScore = 92; // سىناق نومۇرى (كېيىن مىكروفون ئارقىلىق ھېسابلىنىدۇ)
  String _lastTeacherMessage = 'ئەسسالامۇ ئەلەيكۇم! بۈگۈنكى دەرسنى باشلاشقا تەييارمۇ؟';

  final List<DailyRecord> _history = [];

  QuranLesson _getPage(int index) {
    if (index < samplePages.length) return samplePages[index];
    return QuranLesson(
      juz: 1,
      surah: 'بەقەرە',
      page: index + 1,
      sampleText: '${index + 1}-سەھىپىنىڭ قۇرئان ئايەتلىرى...',
    );
  }

  String _formatIndices(List<int> indices) {
    return indices.map((i) => _getPage(i).locationText).join(' + ');
  }

  void _evaluateReview(int score) {
    setState(() {
      if (score >= 90) {
        _reviewCompletedToday = true;
        _lastTeacherMessage =
            'بارىكاللا! تەكرارىڭىز پىششىق ($score%). ئەمدى بۈگۈنكى يېڭى دەرسنى ئوقۇپ بېرىڭ.';
      } else {
        _lastTeacherMessage =
            'تەكرار نەتىجىسى $score%. يېڭى دەرسكە ئۆتۈش ئۈچۈن تەكرارىڭىز 90% تىن يۇقىرى بولۇشى كېرەك. قايتا تەكرارلاڭ.';
      }
      _history.insert(
        0,
        DailyRecord(
          date: '$_dayCount-كۈن',
          type: 'تەكرار',
          location: _formatIndices(_reviewIndices),
          score: score,
          decision: score >= 90 ? 'پىششىق بولدى' : 'قايتا تەكرارلىنىدۇ',
        ),
      );
    });
  }

  void _evaluateNewLesson(int score) {
    setState(() {
      String currentLoc = _formatIndices(_todayNewIndices);
      String decisionText;

      if (score >= 90) {
        // پىشقان: بۈگۈنكى دەرس ئەتە تەكرار بولىدۇ، ئەتىگە يېڭى دەرس بېرىلىدۇ
        _reviewIndices = List.from(_todayNewIndices);
        _todayNewIndices = [_nextPageIndex];
        _nextPageIndex++;
        decisionText = 'پىشقان ($score%): ئەتە بۇ دەرس تەكرار قىلىنىدۇ، يېڭى دەرس ئېچىلدى.';
      } else if (score >= 75) {
        // پىشمىغان، لېكىن نەتىجە يۇقىرى: ئەتىكى يېڭى دەرس بىلەن قوشۇپ تىڭشىلىدۇ
        _todayNewIndices.add(_nextPageIndex);
        _nextPageIndex++;
        decisionText =
            'ئوتتۇرا نەتىجە ($score%): پىشمىغان قىسمى ئەتىكى يېڭى دەرس بىلەن قوشۇپ تىڭشىلىدۇ.';
      } else {
        // نەتىجە تۆۋەن: يېڭى دەرس بېرىلمەيدۇ، ئەتە قايتا تىڭشىلىدۇ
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
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildTodayLessonTab(),
      _buildReportsTab(),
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
          NavigationDestination(icon: Icon(Icons.menu_book), label: 'بۈگۈنكى دەرس'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'نەتىجە ۋە خاتىرە'),
        ],
      ),
    );
  }

  Widget _buildTodayLessonTab() {
    bool needsReview = _reviewIndices.isNotEmpty && !_reviewCompletedToday;
    String targetLocation =
        needsReview ? _formatIndices(_reviewIndices) : _formatIndices(_todayNewIndices);
    String targetText = needsReview
        ? _getPage(_reviewIndices.first).sampleText
        : _getPage(_todayNewIndices.first).sampleText;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ئۇستازنىڭ سۆزى
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFE6F4EF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF0F6E52)),
            ),
            child: Row(
              children: [
                const Icon(Icons.record_voice_over, color: Color(0xFF0F6E52), size: 30),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _lastTeacherMessage,
                    style: const TextStyle(fontSize: 15, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ھازىرقى باسقۇچ كارتىسى
          Card(
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Chip(
                    label: Text(
                      needsReview ? '1-باسقۇچ: تەكرار تىڭشاش' : '2-باسقۇچ: يېڭى دەرس',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                    backgroundColor: needsReview ? Colors.orange.shade700 : const Color(0xFF0F6E52),
                  ),
                  const SizedBox(height: 10),
                  const Text('دەرس ئورنى:', style: TextStyle(color: Colors.grey)),
                  Text(
                    targetLocation,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const Divider(height: 24),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBF2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amber.shade200),
                    ),
                    child: Text(
                      targetText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 22, height: 1.8),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // باھالاش سىنىقى (كېيىنكى باسقۇچتا مىكروفون بىلەن ئالماشتۇرۇلىدۇ)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Text(
                    'تىلاۋەت نومۇرىنى سىناپ بېقىش: ${_testScore.round()}%',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Slider(
                    value: _testScore,
                    min: 40,
                    max: 100,
                    divisions: 60,
                    label: '${_testScore.round()}%',
                    onChanged: (v) => setState(() => _testScore = v),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.check_circle),
                      label: Text(
                        needsReview ? 'تەكرارنى باھالاش' : 'يېڭى دەرسنى باھالاش ۋە ئۇزىتىش',
                        style: const TextStyle(fontSize: 16),
                      ),
                      onPressed: () {
                        if (needsReview) {
                          _evaluateReview(_testScore.round());
                        } else {
                          _evaluateNewLesson(_testScore.round());
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReportsTab() {
    double avg = _history.isEmpty
        ? 0
        : _history.map((e) => e.score).reduce((a, b) => a + b) / _history.length;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _statBox('ئوقۇغان دەرس', '${_history.length} قېتىم', Icons.done_all),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _statBox('ئوتتۇرىچە نومۇر', '${avg.toStringAsFixed(1)}%', Icons.star),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text('كۈندىلىك خاتىرە:', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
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
                            backgroundColor:
                                item.score >= 90 ? Colors.green : (item.score >= 75 ? Colors.orange : Colors.red),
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

  Widget _statBox(String title, String val, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Icon(icon, color: const Color(0xFF0F6E52), size: 28),
            const SizedBox(height: 6),
            Text(val, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            Text(title, style: const TextStyle(color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}
