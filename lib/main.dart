import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

const green = Color(0xFF39785B);
const darkGreen = Color(0xFF204C38);
const paleGreen = Color(0xFFF1F7F2);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  try {
    tz.setLocalLocation(tz.getLocation('Asia/Dhaka'));
  } catch (_) {}
  await PrayerNotifications.initialize();
  runApp(const MusfiqApp());
}

class PrayerNotifications {
  static final plugin = FlutterLocalNotificationsPlugin();

  static Future<void> initialize() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: android);
    await plugin.initialize(settings);
  }

  static Future<void> requestPermission() async {
    await plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  static Future<void> scheduleDaily(
      String prayerName, String time, int id) async {
    final parts = time.split(':');
    if (parts.length < 2) return;
    final hour = int.tryParse(parts[0]) ?? -1;
    final minute = int.tryParse(parts[1]) ?? -1;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return;

    final now = tz.TZDateTime.now(tz.local);
    var next = tz.TZDateTime(
        tz.local, now.year, now.month, now.day, hour, minute);
    if (!next.isAfter(now)) {
      next = next.add(const Duration(days: 1));
    }
    await plugin.zonedSchedule(
      id,
      '$prayerName prayer time',
      'It is time for $prayerName prayer.',
      next,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'prayer_reminders',
          'Prayer reminders',
          channelDescription: 'Daily prayer-time reminders',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  static Future<void> cancel(int id) => plugin.cancel(id);
}

class Api {
  static const quran = 'https://api.alquran.cloud/v1';
  static const aladhan = 'https://api.aladhan.com/v1';

  static Future<dynamic> getJson(String url) async {
    final response = await http
        .get(Uri.parse(url), headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) {
      throw Exception('Server returned ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map && decoded['code'] != null && decoded['code'] != 200) {
      throw Exception(decoded['status'] ?? 'Data service error');
    }
    return decoded;
  }

  static Future<List<dynamic>> surahs() async {
    final json = await getJson('$quran/surah');
    return json['data'] as List<dynamic>;
  }

  // QuranCloud page endpoint: Madani Mushaf pagination (604 pages).
  static Future<List<dynamic>> mushafPage(int page) async {
    final json = await getJson(
        '$quran/page/$page/editions/quran-uthmani,bn.bengali');
    return json['data'] as List<dynamic>;
  }

  static Future<List<dynamic>> calendarMonth(
      String city, String country, int year, int month, int method) async {
    final uri = Uri.parse('$aladhan/calendarByCity/$year/$month')
        .replace(queryParameters: {
      'city': city,
      'country': country,
      'method': '$method',
    });
    final json = await getJson(uri.toString());
    return json['data'] as List<dynamic>;
  }

  static Future<List<dynamic>> surahReadings(int number) async {
    final json = await getJson(
        '$quran/surah/$number/editions/quran-uthmani,bn.bengali');
    final editions = (json['data'] as List<dynamic>).toList();
    // Transliteration is optional: if unavailable, Arabic and Bengali remain.
    try {
      final latin = await getJson('$quran/surah/$number/en.transliteration');
      editions.add(latin['data']);
    } catch (_) {}
    return editions;
  }

  static Future<Map<String, dynamic>> prayerByCity(
      String city, String country, int method, DateTime date) async {
    final d =
        '${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';
    final uri = Uri.parse('$aladhan/timingsByCity/$d').replace(queryParameters: {
      'city': city,
      'country': country,
      'method': '$method',
    });
    final json = await getJson(uri.toString());
    return json['data'] as Map<String, dynamic>;
  }

  static Future<List<Map<String, dynamic>>> upcomingRamadan(
      String city, String country, int method) async {
    final now = DateTime.now();
    final months = <Future<dynamic>>[];
    for (var year = now.year; year <= now.year + 1; year++) {
      for (var month = 1; month <= 12; month++) {
        if (year == now.year && month < now.month) continue;
        final uri = Uri.parse('$aladhan/calendarByCity/$year/$month')
            .replace(queryParameters: {
          'city': city,
          'country': country,
          'method': '$method',
        });
        months.add(getJson(uri.toString()));
      }
    }
    final results = await Future.wait(months);
    final days = <Map<String, dynamic>>[];
    for (final result in results) {
      final list = result['data'] as List<dynamic>;
      for (final item in list) {
        final hijri = item['date']['hijri'];
        if ("${hijri['month']['number']}" == '9') {
          final g = item['date']['gregorian'];
          final date = DateTime(
            int.parse("${g['year']}"),
            int.parse("${g['month']['number']}"),
            int.parse("${g['day']}"),
          );
          if (!date.isBefore(DateTime(now.year, now.month, now.day))) {
            days.add({
              'date': date,
              'hijriDay': "${hijri['day']}",
              'fajr': "${item['timings']['Fajr']}".split(' ').first,
              'maghrib': "${item['timings']['Maghrib']}".split(' ').first,
            });
          }
        }
      }
    }
    days.sort((a, b) =>
        (a['date'] as DateTime).compareTo(b['date'] as DateTime));
    return days.take(30).toList();
  }
}

String tr(BuildContext context, String bn, String en, String ar) {
  switch (Localizations.localeOf(context).languageCode) {
    case 'bn':
      return bn;
    case 'ar':
      return ar;
    default:
      return en;
  }
}

class MusfiqApp extends StatefulWidget {
  const MusfiqApp({super.key});

  @override
  State<MusfiqApp> createState() => _MusfiqAppState();
}

class _MusfiqAppState extends State<MusfiqApp> {
  Locale? locale;

  @override
  void initState() {
    super.initState();
    _loadLocale();
  }

  Future<void> _loadLocale() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('app_locale');
    final device = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    final selected = saved ??
        (device == 'bn'
            ? 'bn'
            : device == 'ar'
                ? 'ar'
                : 'en');
    if (mounted) setState(() => locale = Locale(selected));
  }

  Future<void> _setLocale(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_locale', value);
    if (mounted) setState(() => locale = Locale(value));
  }

  @override
  Widget build(BuildContext context) {
    if (locale == null) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: paleGreen,
          body: Center(child: CircularProgressIndicator(color: green)),
        ),
      );
    }
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Quran',
      locale: locale,
      supportedLocales: const [Locale('bn'), Locale('en'), Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: green),
        scaffoldBackgroundColor: paleGreen,
        appBarTheme: const AppBarTheme(
          backgroundColor: paleGreen,
          foregroundColor: darkGreen,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0.5,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      home: AppShell(locale: locale!, onLocale: _setLocale),
    );
  }
}

class AppShell extends StatefulWidget {
  final Locale locale;
  final ValueChanged<String> onLocale;
  const AppShell({super.key, required this.locale, required this.onLocale});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int tab = 0;

  void _goToTab(int index) => setState(() => tab = index);

  @override
  Widget build(BuildContext context) {
    final labels = [
      tr(context, 'হোম', 'Home', 'الرئيسية'),
      tr(context, 'কুরআন', 'Quran', 'القرآن'),
      tr(context, 'মুসহাফ', 'Mushaf', 'المصحف'),
      tr(context, 'নামাজ', 'Prayer', 'الصلاة'),
      tr(context, 'ক্যালেন্ডার', 'Calendar', 'التقويم'),
      tr(context, 'রমজান', 'Ramadan', 'رمضان'),
      tr(context, 'দোয়া', 'Duas', 'الأدعية'),
      tr(context, 'সেটিংস', 'Settings', 'الإعدادات'),
    ];
    final pages = [
      HomePage(onNavigate: _goToTab),
      const QuranPage(),
      const MushafPage(),
      const PrayerPage(),
      const HijriCalendarPage(),
      const RamadanPage(),
      const DuaPage(),
      SettingsPage(locale: widget.locale, onLocale: widget.onLocale),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quran',
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          PopupMenuButton<String>(
            tooltip: tr(context, 'ভাষা', 'Language', 'اللغة'),
            icon: const Icon(Icons.translate),
            onSelected: widget.onLocale,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'bn', child: Text('বাংলা')),
              PopupMenuItem(value: 'en', child: Text('English')),
              PopupMenuItem(value: 'ar', child: Text('العربية')),
            ],
          ),
        ],
      ),
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: _goToTab,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: List.generate(
          labels.length,
          (i) => NavigationDestination(
            icon: Icon([
              Icons.home_rounded,
              Icons.menu_book_rounded,
              Icons.auto_stories_rounded,
              Icons.mosque_rounded,
              Icons.calendar_month_rounded,
              Icons.nights_stay_rounded,
              Icons.favorite_rounded,
              Icons.settings_rounded,
            ][i]),
            label: labels[i],
          ),
        ),
      ),
    );
  }
}

class HomePage extends StatelessWidget {
  final ValueChanged<int> onNavigate;
  const HomePage({super.key, required this.onNavigate});

  @override
  Widget build(BuildContext context) {
    final items = [
      (Icons.menu_book_rounded, 'কুরআন মাজিদ', 'Quran', 'القرآن', 'আরবি ও বাংলা অর্থসহ কুরআন', 'Quran with Arabic and Bengali meaning', 'القرآن مع المعنى البنغالي', 1),
      (Icons.auto_stories_rounded, 'হাফিজি কুরআন', 'Mushaf', 'المصحف', 'পৃষ্ঠা অনুযায়ী কুরআন পাঠ', 'Page-by-page Quran reading', 'قراءة القرآن صفحة بصفحة', 2),
      (Icons.volume_up_rounded, 'তিলাওয়াত', 'Recitation', 'التلاوة', 'মিশারি আল-আফাসির তিলাওয়াত', 'Recitation by Mishary Alafasy', 'تلاوة مشاري العفاسي', 1),
      (Icons.access_time_rounded, 'নামাজের সময়', 'Prayer times', 'مواقيت الصلاة', 'শহর অনুযায়ী নামাজের সময়', 'Prayer timetable by city', 'مواقيت الصلاة حسب المدينة', 3),
      (Icons.calendar_month_rounded, 'ইসলামিক ক্যালেন্ডার', 'Islamic calendar', 'التقويم الهجري', 'হিজরি তারিখ ও ১২ মাস', 'Hijri dates and 12 months', 'التواريخ الهجرية والأشهر الاثنا عشر', 4),
      (Icons.notifications_active_rounded, 'আজান রিমাইন্ডার', 'Prayer reminders', 'تنبيهات الصلاة', 'প্রতিদিন নামাজের নোটিফিকেশন', 'Daily prayer-time notifications', 'تنبيهات يومية لمواقيت الصلاة', 3),
      (Icons.nights_stay_rounded, 'রমজান ক্যালেন্ডার', 'Ramadan calendar', 'تقويم رمضان', 'সেহরি ও ইফতারের সময়', 'Sehri and Iftar times', 'مواقيت السحور والإفطار', 5),
      (Icons.favorite_rounded, 'দোয়া', 'Duas', 'الأدعية', 'কুরআনের দোয়া ও রেফারেন্স', 'Quranic supplications and references', 'أدعية قرآنية ومراجعها', 6),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: const Color(0xFFDDEFE2),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.mosque_rounded, size: 46, color: green),
              const SizedBox(height: 12),
              Text(
                tr(context, 'আসসালামু আলাইকুম', 'Assalamu Alaikum',
                    'السلام عليكم'),
                style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: darkGreen),
              ),
              const SizedBox(height: 8),
              Text(tr(context, 'আপনার দৈনন্দিন ইসলামিক সঙ্গী।',
                  'Your daily Islamic companion.', 'رفيقك الإسلامي اليومي.')),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(tr(context, 'অ্যাপের সুবিধা', 'App features', 'مميزات التطبيق'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        for (final item in items)
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
              leading: Icon(item.$1, color: green, size: 28),
              title: Text(tr(context, item.$2, item.$3, item.$4),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(tr(context, item.$5, item.$6, item.$7)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onNavigate(item.$8),
            ),
          ),
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text(
            'Prayer times are calculated estimates. Confirm with your local mosque or trusted authority.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ),
      ],
    );
  }
}

class QuranPage extends StatefulWidget {
  const QuranPage({super.key});

  @override
  State<QuranPage> createState() => _QuranPageState();
}

class _QuranPageState extends State<QuranPage> {
  late Future<List<dynamic>> future = Api.surahs();
  String query = '';

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: tr(context, 'সূরা খুঁজুন', 'Search surah', 'ابحث عن سورة'),
              ),
              onChanged: (value) => setState(() => query = value.toLowerCase()),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<dynamic>>(
              future: future,
              builder: (context, snap) {
                if (snap.hasError) {
                  return ErrorPanel(
                    message: 'Quran list could not load. Check internet and retry.',
                    onRetry: () => setState(() => future = Api.surahs()),
                  );
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final filtered = snap.data!.where((s) {
                  return "${s['englishName']}".toLowerCase().contains(query) ||
                      "${s['name']}".contains(query) ||
                      "${s['number']}".contains(query);
                }).toList();
                return ListView.builder(
                  padding: const EdgeInsets.all(10),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final s = filtered[i];
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: const Color(0xFFDDEFE2),
                          child: Text("${s['number']}"),
                        ),
                        title: Text("${s['englishName']}",
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(
                            '${s['englishNameTranslation']} • ${s['numberOfAyahs']} ayahs'),
                        trailing: Text("${s['name']}",
                            style: const TextStyle(fontSize: 20)),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => SurahPage(
                              number: s['number'] as int,
                              name: "${s['englishName']}",
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      );
}

class SurahPage extends StatefulWidget {
  final int number;
  final String name;
  const SurahPage({super.key, required this.number, required this.name});

  @override
  State<SurahPage> createState() => _SurahPageState();
}

class _SurahPageState extends State<SurahPage> {
  final player = AudioPlayer();
  late Future<List<dynamic>> future = Api.surahReadings(widget.number);
  bool showPronunciation = true;
  int? playingAyah;
  bool loadingAudio = false;

  Future<void> playAyah(int globalNumber) async {
    setState(() {
      loadingAudio = true;
      playingAyah = globalNumber;
    });
    try {
      final url =
          'https://cdn.islamic.network/quran/audio/64/ar.alafasy/$globalNumber.mp3';
      await player.setUrl(url);
      unawaited(player.play());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Audio could not be played. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => loadingAudio = false);
    }
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.name)),
        body: FutureBuilder<List<dynamic>>(
          future: future,
          builder: (context, snap) {
            if (snap.hasError) {
              return ErrorPanel(
                message: 'Quran text could not load.',
                onRetry: () => setState(
                    () => future = Api.surahReadings(widget.number)),
              );
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final editions = snap.data!;
            final arabic = editions.firstWhere(
                (e) => e['edition']['identifier'] == 'quran-uthmani');
            final bengali = editions.firstWhere(
                (e) => e['edition']['identifier'] == 'bn.bengali');
            final transliteration = editions.firstWhere(
              (e) => e['edition']['identifier'] == 'en.transliteration',
              orElse: () => {'ayahs': <dynamic>[]},
            );
            final arAyahs = arabic['ayahs'] as List<dynamic>;
            final bnAyahs = bengali['ayahs'] as List<dynamic>;
            final trAyahs = transliteration['ayahs'] as List<dynamic>;
            return Column(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(14, 2, 14, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Reciter: Mishary Rashid Alafasy • Play, pause and stop each verse',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),
                ),
                SwitchListTile(
                  title: const Text('Show transliteration (Latin script)'),
                  value: showPronunciation,
                  onChanged: (v) => setState(() => showPronunciation = v),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: arAyahs.length,
                    itemBuilder: (_, i) {
                      final ar = arAyahs[i];
                      final bn = bnAyahs[i];
                      final latin = trAyahs.length > i
                          ? "${trAyahs[i]['text']}"
                          : '';
                      final globalNumber = ar['number'] as int;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 15,
                                    child: Text("${ar['numberInSurah']}"),
                                  ),
                                  const Spacer(),
                                  IconButton(
                                    tooltip: 'Play recitation',
                                    icon: Icon(
                                      playingAyah == globalNumber &&
                                              loadingAudio
                                          ? Icons.hourglass_top
                                          : Icons.play_circle_fill,
                                      color: green,
                                      size: 30,
                                    ),
                                    onPressed: () => playAyah(globalNumber),
                                  ),
                                  if (playingAyah == globalNumber)
                                    IconButton(
                                      tooltip: player.playing ? 'Pause audio' : 'Resume audio',
                                      icon: Icon(player.playing
                                          ? Icons.pause_circle_filled
                                          : Icons.play_circle_outline),
                                      onPressed: () async {
                                        if (player.playing) {
                                          await player.pause();
                                        } else {
                                          await player.play();
                                        }
                                        if (mounted) setState(() {});
                                      },
                                    ),
                                  IconButton(
                                    tooltip: 'Stop audio',
                                    icon: const Icon(Icons.stop_circle_outlined),
                                    onPressed: () async {
                                      await player.stop();
                                      if (mounted) setState(() => playingAyah = null);
                                    },
                                  ),
                                ],
                              ),
                              Text(
                                "${ar['text']}",
                                textAlign: TextAlign.right,
                                textDirection: TextDirection.rtl,
                                style: const TextStyle(
                                  fontSize: 27,
                                  height: 1.9,
                                  color: darkGreen,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text("${bn['text']}",
                                  style: const TextStyle(
                                      fontSize: 16, height: 1.7)),
                              if (showPronunciation && latin.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  latin,
                                  style: const TextStyle(
                                      color: Colors.black54,
                                      fontStyle: FontStyle.italic,
                                      height: 1.5),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      );
}


class MushafPage extends StatefulWidget {
  const MushafPage({super.key});

  @override
  State<MushafPage> createState() => _MushafPageState();
}

class _MushafPageState extends State<MushafPage> {
  int page = 1;
  late Future<List<dynamic>> future = Api.mushafPage(page);

  void _loadPage(int value) {
    final next = value.clamp(1, 604).toInt();
    setState(() {
      page = next;
      future = Api.mushafPage(page);
    });
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: page > 1 ? () => _loadPage(page - 1) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      'Mushaf page $page / 604',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next page',
                  onPressed: page < 604 ? () => _loadPage(page + 1) : null,
                  icon: const Icon(Icons.chevron_right),
                ),
                IconButton(
                  tooltip: 'Go to page',
                  onPressed: () async {
                    final controller = TextEditingController(text: '$page');
                    final chosen = await showDialog<int>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('Go to Mushaf page'),
                        content: TextField(
                          controller: controller,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              hintText: 'Enter page 1–604'),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () {
                              final value = int.tryParse(controller.text);
                              if (value != null && value >= 1 && value <= 604) {
                                Navigator.pop(dialogContext, value);
                              }
                            },
                            child: const Text('Open'),
                          ),
                        ],
                      ),
                    );
                    controller.dispose();
                    if (chosen != null) _loadPage(chosen);
                  },
                  icon: const Icon(Icons.grid_view_rounded),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Text(
              'Page-based Quran reading • Madani pagination (604 pages). This is text layout, not a scanned 15-line printed Mushaf page.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<dynamic>>(
              future: future,
              builder: (context, snap) {
                if (snap.hasError) {
                  return ErrorPanel(
                    message:
                        'Mushaf page could not load. Check internet and retry.',
                    onRetry: () => _loadPage(page),
                  );
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final editions = snap.data!;
                final arabic = editions.firstWhere(
                    (e) => e['edition']['identifier'] == 'quran-uthmani');
                final bengali = editions.firstWhere(
                    (e) => e['edition']['identifier'] == 'bn.bengali');
                final arAyahs = arabic['ayahs'] as List<dynamic>;
                final bnAyahs = bengali['ayahs'] as List<dynamic>;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          children: [
                            const Text('بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ',
                                textDirection: TextDirection.rtl,
                                style: TextStyle(
                                    fontSize: 23,
                                    color: darkGreen,
                                    height: 1.8)),
                            const Divider(),
                            for (var i = 0; i < arAyahs.length; i++) ...[
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      '${arAyahs[i]['text']} ۞',
                                      textDirection: TextDirection.rtl,
                                      textAlign: TextAlign.justify,
                                      style: const TextStyle(
                                          fontSize: 25,
                                          height: 2.0,
                                          color: darkGreen),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${bnAyahs[i]['text']}  (${arAyahs[i]['numberInSurah']})',
                                      textAlign: TextAlign.start,
                                      style: const TextStyle(
                                          fontSize: 14,
                                          height: 1.6,
                                          color: Colors.black87),
                                    ),
                                  ],
                                ),
                              ),
                              if (i != arAyahs.length - 1)
                                const Divider(height: 1),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed:
                                page > 1 ? () => _loadPage(page - 1) : null,
                            icon: const Icon(Icons.arrow_back),
                            label: const Text('Previous'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed:
                                page < 604 ? () => _loadPage(page + 1) : null,
                            icon: const Icon(Icons.arrow_forward),
                            label: const Text('Next page'),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      );
}

class HijriCalendarPage extends StatefulWidget {
  const HijriCalendarPage({super.key});

  @override
  State<HijriCalendarPage> createState() => _HijriCalendarPageState();
}

class _HijriCalendarPageState extends State<HijriCalendarPage> {
  DateTime shownMonth = DateTime(DateTime.now().year, DateTime.now().month);
  final city = TextEditingController(text: 'Dhaka');
  final country = TextEditingController(text: 'Bangladesh');
  late Future<List<dynamic>> future = Api.calendarMonth(
      'Dhaka', 'Bangladesh', shownMonth.year, shownMonth.month, 1);

  static const weekdays = ['Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri'];

  void _changeMonth(int delta) {
    final next = DateTime(shownMonth.year, shownMonth.month + delta);
    setState(() {
      shownMonth = next;
      future = Api.calendarMonth(city.text.trim(), country.text.trim(),
          shownMonth.year, shownMonth.month, 1);
    });
  }

  String _monthName(int month) => const [
        'Muharram', 'Safar', 'Rabi al-Awwal', 'Rabi al-Thani',
        'Jumada al-Awwal', 'Jumada al-Thani', 'Rajab', 'Shaban',
        'Ramadan', 'Shawwal', 'Dhul Qadah', 'Dhul Hijjah'
      ][month - 1];

  @override
  void dispose() {
    city.dispose();
    country.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<dynamic>>(
        future: future,
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorPanel(
              message:
                  'Hijri calendar could not load. Check internet and location.',
              onRetry: () => setState(() => future = Api.calendarMonth(
                  city.text.trim(), country.text.trim(),
                  shownMonth.year, shownMonth.month, 1)),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final days = snap.data!;
          final byDay = <int, dynamic>{};
          for (final item in days) {
            final day = int.tryParse(
                    '${item['date']['gregorian']['day']}') ??
                0;
            if (day > 0) byDay[day] = item;
          }
          final firstWeekday = DateTime(shownMonth.year, shownMonth.month, 1)
              .weekday; // Monday=1 ... Sunday=7
          final saturdayFirstOffset = (firstWeekday + 1) % 7;
          final count = DateUtils.getDaysInMonth(
              shownMonth.year, shownMonth.month);
          final cells = <Widget>[
            for (var i = 0; i < saturdayFirstOffset; i++)
              const SizedBox.shrink(),
            for (var day = 1; day <= count; day++)
              _calendarCell(day, byDay[day]),
          ];
          final hijriToday = days.isNotEmpty ? days.first['date']['hijri'] : null;
          return ListView(
            padding: const EdgeInsets.all(14),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: () => _changeMonth(-1),
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Expanded(
                            child: Text(
                              '${_gregorianMonth(shownMonth.month)} ${shownMonth.year}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                          IconButton(
                            onPressed: () => _changeMonth(1),
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                      if (hijriToday != null)
                        Text(
                          'Hijri month data: ${hijriToday['month']['en']} ${hijriToday['year']} AH',
                          style: const TextStyle(color: darkGreen),
                        ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          for (final day in weekdays)
                            Expanded(
                              child: Center(
                                child: Text(day,
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold)),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      GridView.count(
                        crossAxisCount: 7,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 5,
                        crossAxisSpacing: 5,
                        childAspectRatio: 0.82,
                        children: cells,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text('Hijri months',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              Card(
                child: Column(
                  children: [
                    for (var month = 1; month <= 12; month++)
                      ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 15,
                          child: Text('$month'),
                        ),
                        title: Text(_monthName(month)),
                        subtitle: Text('Hijri month $month of 12'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: city,
                decoration: const InputDecoration(labelText: 'City'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: country,
                decoration: const InputDecoration(labelText: 'Country'),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => setState(() => future = Api.calendarMonth(
                    city.text.trim(), country.text.trim(),
                    shownMonth.year, shownMonth.month, 1)),
                child: const Text('Update calendar location'),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'Hijri dates can vary by local moon sighting. Confirm religious dates with your local authority.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
            ],
          );
        },
      );

  Widget _calendarCell(int day, dynamic item) {
    final hijri = item?['date']?['hijri'];
    final hijriDay = hijri?['day']?.toString() ?? '';
    final isToday = shownMonth.year == DateTime.now().year &&
        shownMonth.month == DateTime.now().month &&
        day == DateTime.now().day;
    return Container(
      decoration: BoxDecoration(
        color: isToday ? const Color(0xFFDDEFE2) : Colors.white,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
            color: isToday ? green : const Color(0xFFE2E8E3)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('$day',
              style: TextStyle(
                  fontWeight: isToday ? FontWeight.bold : FontWeight.w500)),
          const SizedBox(height: 2),
          Text(hijriDay,
              style: const TextStyle(fontSize: 10, color: green)),
        ],
      ),
    );
  }

  String _gregorianMonth(int month) => const [
        'January', 'February', 'March', 'April', 'May', 'June',
        'July', 'August', 'September', 'October', 'November', 'December'
      ][month - 1];
}

class PrayerPage extends StatefulWidget {
  const PrayerPage({super.key});

  @override
  State<PrayerPage> createState() => _PrayerPageState();
}

class _PrayerPageState extends State<PrayerPage> {
  final city = TextEditingController(text: 'Dhaka');
  final country = TextEditingController(text: 'Bangladesh');
  int method = 1;
  late Future<Map<String, dynamic>> future =
      Api.prayerByCity('Dhaka', 'Bangladesh', method, DateTime.now());

  final prayerIds = const {
    'Fajr': 101,
    'Dhuhr': 102,
    'Asr': 103,
    'Maghrib': 104,
    'Isha': 105,
  };

  @override
  void dispose() {
    city.dispose();
    country.dispose();
    super.dispose();
  }

  Future<void> scheduleAll(Map<String, dynamic> timings) async {
    await PrayerNotifications.requestPermission();
    for (final entry in prayerIds.entries) {
      await PrayerNotifications.scheduleDaily(
          entry.key, "${timings[entry.key]}".split(' ').first, entry.value);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Daily prayer reminders have been scheduled.')));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
        future: future,
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorPanel(
              message:
                  'Prayer times could not load. Check the city, country and internet.',
              onRetry: () => setState(() => future = Api.prayerByCity(
                  city.text.trim(),
                  country.text.trim(),
                  method,
                  DateTime.now())),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snap.data!;
          final timings = data['timings'] as Map<String, dynamic>;
          final hijri = data['date']['hijri'];
          final names = ['Fajr', 'Sunrise', 'Dhuhr', 'Asr', 'Maghrib', 'Isha'];
          return ListView(
            padding: const EdgeInsets.all(14),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      const Icon(Icons.location_on, color: green, size: 28),
                      Text('${city.text}, ${country.text}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 18)),
                      const SizedBox(height: 5),
                      Text(
                          '${hijri['day']} ${hijri['month']['en']} ${hijri['year']} AH'),
                      Text('Calculation method: $method',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.black54)),
                    ],
                  ),
                ),
              ),
              for (final name in names)
                Card(
                  child: ListTile(
                    leading: Icon(
                      name == 'Sunrise' ? Icons.wb_sunny_outlined : Icons.access_time,
                      color: green,
                    ),
                    title: Text(name),
                    trailing: Text(
                      "${timings[name]}".split(' ').first,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              FilledButton.icon(
                onPressed: () => scheduleAll(timings),
                icon: const Icon(Icons.notifications_active),
                label: const Text('Enable daily prayer reminders'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  for (final id in prayerIds.values) {
                    await PrayerNotifications.cancel(id);
                  }
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Reminders cancelled.')));
                  }
                },
                icon: const Icon(Icons.notifications_off),
                label: const Text('Cancel reminders'),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: city,
                decoration: const InputDecoration(labelText: 'City'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: country,
                decoration: const InputDecoration(labelText: 'Country'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                value: method,
                decoration:
                    const InputDecoration(labelText: 'Calculation method'),
                items: const [
                  DropdownMenuItem(value: 1, child: Text('Karachi')),
                  DropdownMenuItem(value: 3, child: Text('Muslim World League')),
                  DropdownMenuItem(value: 4, child: Text('Umm Al-Qura')),
                  DropdownMenuItem(value: 5, child: Text('Egyptian')),
                  DropdownMenuItem(value: 2, child: Text('ISNA')),
                ],
                onChanged: (v) => setState(() => method = v ?? 1),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => setState(() => future = Api.prayerByCity(
                    city.text.trim(),
                    country.text.trim(),
                    method,
                    DateTime.now())),
                child: const Text('Update prayer times'),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Prayer calculations can differ from local mosque or government timetables. Check your local authority. Notifications are reminders, not a recorded Azan audio.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
            ],
          );
        },
      );
}

class RamadanPage extends StatefulWidget {
  const RamadanPage({super.key});

  @override
  State<RamadanPage> createState() => _RamadanPageState();
}

class _RamadanPageState extends State<RamadanPage> {
  final city = TextEditingController(text: 'Dhaka');
  final country = TextEditingController(text: 'Bangladesh');
  late Future<List<Map<String, dynamic>>> future =
      Api.upcomingRamadan('Dhaka', 'Bangladesh', 1);

  @override
  void dispose() {
    city.dispose();
    country.dispose();
    super.dispose();
  }

  String dateLabel(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
        future: future,
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorPanel(
              message:
                  'Ramadan calendar could not load. Please check internet and location.',
              onRetry: () => setState(() => future = Api.upcomingRamadan(
                  city.text.trim(), country.text.trim(), 1)),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final days = snap.data!;
          return ListView(
            padding: const EdgeInsets.all(14),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      const Icon(Icons.nights_stay, color: green, size: 42),
                      const SizedBox(height: 8),
                      const Text('Upcoming Ramadan calendar',
                          style: TextStyle(
                              fontSize: 19, fontWeight: FontWeight.bold)),
                      Text('${city.text}, ${country.text}'),
                      const SizedBox(height: 6),
                      const Text(
                        'Sehri ends at Fajr • Iftar begins at Maghrib',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
              if (days.isEmpty)
                const Card(
                  child: ListTile(
                    title: Text('Ramadan dates not found in the returned period.'),
                    subtitle: Text('Try again later or check the selected city.'),
                  ),
                ),
              for (final day in days)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: const Color(0xFFDDEFE2),
                      child: Text("${day['hijriDay']}"),
                    ),
                    title: Text('Ramadan ${day['hijriDay']}'),
                    subtitle: Text(dateLabel(day['date'] as DateTime)),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('Sehri ${day['fajr']}'),
                        Text('Iftar ${day['maghrib']}'),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              TextField(
                controller: city,
                decoration: const InputDecoration(labelText: 'City'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: country,
                decoration: const InputDecoration(labelText: 'Country'),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => setState(() => future =
                    Api.upcomingRamadan(city.text.trim(), country.text.trim(), 1)),
                child: const Text('Update Ramadan location'),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'The timetable is calculated from the selected method and may differ by local moon-sighting and mosque decisions. Confirm Sehri and Iftar times locally.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
            ],
          );
        },
      );
}

class ErrorPanel extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const ErrorPanel({
    super.key,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.wifi_off_rounded,
              size: 48,
              color: green,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsPage extends StatelessWidget {
  final Locale locale;
  final ValueChanged<String> onLocale;

  const SettingsPage({
    super.key,
    required this.locale,
    required this.onLocale,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Card(
          child: ListTile(
            leading: Icon(Icons.settings, color: green),
            title: Text('Settings'),
            subtitle: Text('Quran app settings'),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'App Language',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                RadioListTile<String>(
                  title: const Text('বাংলা'),
                  value: 'bn',
                  groupValue: locale.languageCode,
                  onChanged: (value) {
                    if (value != null) onLocale(value);
                  },
                ),
                RadioListTile<String>(
                  title: const Text('English'),
                  value: 'en',
                  groupValue: locale.languageCode,
                  onChanged: (value) {
                    if (value != null) onLocale(value);
                  },
                ),
                RadioListTile<String>(
                  title: const Text('العربية'),
                  value: 'ar',
                  groupValue: locale.languageCode,
                  onChanged: (value) {
                    if (value != null) onLocale(value);
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Card(
          child: ListTile(
            leading: Icon(Icons.menu_book, color: green),
            title: Text('Quran'),
            subtitle: Text('Free Islamic app • No advertisements'),
          ),
        ),
      ],
    );
  }
}

class DuaItem {
  final String title;
  final String description;
  final String surahName;
  final int surah;
  final int ayah;

  const DuaItem(
    this.title,
    this.description,
    this.surahName,
    this.surah,
    this.ayah,
  );
}

class DuaPage extends StatelessWidget {
  const DuaPage({super.key});

  static const items = [
    DuaItem(
      'দুনিয়া ও আখিরাতের কল্যাণের দোয়া',
      'দুনিয়া ও পরকালের মঙ্গল কামনায়',
      'আল-বাকারা', 2, 201,
    ),
    DuaItem(
      'অন্তরকে সঠিক পথে রাখার দোয়া',
      'হেদায়েত পাওয়ার পর অন্তর যেন বিচ্যুত না হয়',
      'আলে ইমরান', 3, 8,
    ),
    DuaItem(
      'ক্ষমা ও জাহান্নাম থেকে মুক্তির দোয়া',
      'ঈমানের সঙ্গে ক্ষমা ও আখিরাতের মুক্তি চেয়ে',
      'আলে ইমরান', 3, 16,
    ),
    DuaItem(
      'নিজের ভুলের জন্য ক্ষমার দোয়া',
      'ভুল স্বীকার করে আল্লাহর কাছে ক্ষমা চাওয়া',
      'আল-আ‘রাফ', 7, 23,
    ),
    DuaItem(
      'নামাজ কায়েম রাখার দোয়া',
      'নিজে ও পরিবারকে নামাজের ওপর প্রতিষ্ঠিত রাখার জন্য',
      'ইবরাহিম', 14, 40,
    ),
    DuaItem(
      'কাজ সহজ করার দোয়া',
      'অন্তর প্রশস্ত ও কাজ সহজ করার জন্য',
      'ত্বা-হা', 20, 25,
    ),
    DuaItem(
      'পরিবারের কল্যাণের দোয়া',
      'পরিবার ও সন্তানদের কল্যাণ কামনায়',
      'আল-ফুরকান', 25, 74,
    ),
    DuaItem(
      'নূর পূর্ণতা ও ক্ষমার দোয়া',
      'আল্লাহর কাছে নূর পূর্ণ করা ও ক্ষমা চেয়ে',
      'আত-তাহরীম', 66, 8,
    ),
  ];

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Card(
            child: ListTile(
              leading: Icon(Icons.favorite, color: green),
              title: Text('কুরআনের নির্বাচিত দোয়া'),
              subtitle: Text(
                'প্রতিটি দোয়ার নাম, উদ্দেশ্য, আরবি, বাংলা অর্থ ও অডিও এখানে পাওয়া যাবে।',
              ),
            ),
          ),
          for (final item in items)
            DuaCard(item: item),
        ],
      );
}

class DuaCard extends StatefulWidget {
  final DuaItem item;

  const DuaCard({super.key, required this.item});

  @override
  State<DuaCard> createState() => _DuaCardState();
}

class _DuaCardState extends State<DuaCard> {
  static final AudioPlayer _player = AudioPlayer();
  static int? _activeAyah;

  late Future<List<dynamic>> future = _loadDua();

  Future<List<dynamic>> _loadDua() async {
    final json = await Api.getJson(
      '${Api.quran}/ayah/${widget.item.surah}:${widget.item.ayah}/editions/quran-uthmani,bn.bengali',
    );
    return json['data'] as List<dynamic>;
  }

  Future<void> _playAudio(int globalNumber) async {
    try {
      if (_activeAyah == globalNumber && _player.playing) {
        await _player.pause();
        return;
      }

      if (_activeAyah == globalNumber &&
          _player.processingState != ProcessingState.idle) {
        unawaited(_player.play());
        return;
      }

      _activeAyah = globalNumber;

      await _player.setUrl(
        'https://cdn.islamic.network/quran/audio/64/ar.alafasy/$globalNumber.mp3',
      );

      unawaited(_player.play());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('অডিও চালানো যাচ্ছে না। ইন্টারনেট পরীক্ষা করো।'),
          ),
        );
      }
    }
  }

  Future<void> _stopAudio() async {
    await _player.stop();
    _activeAyah = null;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<dynamic>>(
      future: future,
      builder: (context, snap) {
        if (snap.hasError) {
          return Card(
            child: ListTile(
              title: Text(widget.item.title),
              subtitle: const Text('দোয়ার তথ্য লোড হয়নি।'),
              trailing: IconButton(
                icon: const Icon(Icons.refresh),
                onPressed: () {
                  setState(() => future = _loadDua());
                },
              ),
            ),
          );
        }

        if (!snap.hasData) {
          return const Card(
            child: Padding(
              padding: EdgeInsets.all(18),
              child: LinearProgressIndicator(),
            ),
          );
        }

        final ar = snap.data!.firstWhere(
          (e) => e['edition']['identifier'] == 'quran-uthmani',
        );

        final bn = snap.data!.firstWhere(
          (e) => e['edition']['identifier'] == 'bn.bengali',
        );

        final globalNumber = ar['number'] as int;

        return Card(
          margin: const EdgeInsets.symmetric(vertical: 7),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.item.title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: darkGreen,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  widget.item.description,
                  style: const TextStyle(
                    color: Colors.black54,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'সূরা ${widget.item.surahName} • আয়াত ${widget.item.ayah}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: green,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Divider(height: 24),
                Text(
                  '${ar['text']}',
                  textAlign: TextAlign.right,
                  textDirection: TextDirection.rtl,
                  style: const TextStyle(
                    fontSize: 25,
                    height: 1.9,
                    color: darkGreen,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'বাংলা অর্থ',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 5),
                Text(
                  '${bn['text']}',
                  style: const TextStyle(
                    fontSize: 16,
                    height: 1.8,
                  ),
                ),
                const Divider(height: 24),
                const Text(
                  'তিলাওয়াত • Mishary Rashid Alafasy',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.black54,
                  ),
                ),
                StreamBuilder<PlayerState>(
                  stream: _player.playerStateStream,
                  builder: (context, state) {
                    final isThisAudio = _activeAyah == globalNumber;
                    final isPlaying =
                        isThisAudio && (state.data?.playing ?? false);

                    return Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _playAudio(globalNumber),
                            icon: Icon(
                              isPlaying
                                  ? Icons.pause
                                  : Icons.play_arrow,
                            ),
                            label: Text(
                              isPlaying ? 'Pause' : 'Play',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          tooltip: 'Stop audio',
                          onPressed: isThisAudio ? _stopAudio : null,
                          icon: const Icon(Icons.stop_circle_outlined),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
