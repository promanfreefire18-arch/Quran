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
        if ('${hijri['month']['number']}' == '9') {
          final g = item['date']['gregorian'];
          final date = DateTime(
            int.parse('${g['year']}'),
            int.parse('${g['month']['number']}'),
            int.parse('${g['day']}'),
          );
          if (!date.isBefore(DateTime(now.year, now.month, now.day))) {
            days.add({
              'date': date,
              'hijriDay': '${hijri['day']}',
              'fajr': '${item['timings']['Fajr']}'.split(' ').first,
              'maghrib': '${item['timings']['Maghrib']}'.split(' ').first,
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

  @override
  Widget build(BuildContext context) {
    final labels = [
      tr(context, 'হোম', 'Home', 'الرئيسية'),
      tr(context, 'কুরআন', 'Quran', 'القرآن'),
      tr(context, 'নামাজ', 'Prayer', 'الصلاة'),
      tr(context, 'রমজান', 'Ramadan', 'رمضان'),
      tr(context, 'দোয়া', 'Duas', 'الأدعية'),
      tr(context, 'সেটিংস', 'Settings', 'الإعدادات'),
    ];
    final pages = [
      const HomePage(),
      const QuranPage(),
      const PrayerPage(),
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
            tooltip: 'Language',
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
        onDestinationSelected: (value) => setState(() => tab = value),
        destinations: List.generate(
          labels.length,
          (i) => NavigationDestination(
            icon: Icon([
              Icons.home_rounded,
              Icons.menu_book_rounded,
              Icons.mosque_rounded,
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
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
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
              style:
                  const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          for (final item in [
            (Icons.menu_book, 'কুরআন মাজিদ', 'Quran with Arabic and Bengali meaning'),
            (Icons.volume_up, 'তিলাওয়াত', 'Listen to verse-by-verse recitation'),
            (Icons.access_time, 'নামাজের সময়', 'Prayer timetable by city and method'),
            (Icons.notifications_active, 'আজান রিমাইন্ডার', 'Daily prayer notifications'),
            (Icons.calendar_month, 'রমজান ক্যালেন্ডার', 'Sehri end and Iftar times'),
            (Icons.favorite, 'দোয়া', 'Quranic supplications with references'),
          ])
            Card(
              child: ListTile(
                leading: Icon(item.$1, color: green),
                title: Text(item.$2),
                subtitle: Text(item.$3),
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
                  return '${s['englishName']}'.toLowerCase().contains(query) ||
                      '${s['name']}'.contains(query) ||
                      '${s['number']}'.contains(query);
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
                          child: Text('${s['number']}'),
                        ),
                        title: Text('${s['englishName']}',
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(
                            '${s['englishNameTranslation']} • ${s['numberOfAyahs']} ayahs'),
                        trailing: Text('${s['name']}',
                            style: const TextStyle(fontSize: 20)),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => SurahPage(
                              number: s['number'] as int,
                              name: '${s['englishName']}',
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
      await player.play();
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
                SwitchListTile(
                  title: const Text('Show pronunciation (Latin transliteration)'),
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
                          ? '${trAyahs[i]['text']}'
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
                                
