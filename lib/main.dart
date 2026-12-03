
import 'package:flutter/material.dart';

void main() {
  runApp(const WayvoApp());
}

class WayvoApp extends StatefulWidget {
  const WayvoApp({super.key});

  @override
  State<WayvoApp> createState() => _WayvoAppState();
}

class _WayvoAppState extends State<WayvoApp> {
  bool isArabic = true;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'WAYVO',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF071B16),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00B879),
          brightness: Brightness.dark,
        ),
      ),
      home: HomePage(
        isArabic: isArabic,
        onLanguageChanged: (value) {
          setState(() => isArabic = value);
        },
      ),
    );
  }
}

class HomePage extends StatelessWidget {
  final bool isArabic;
  final ValueChanged<bool> onLanguageChanged;

  const HomePage({
    super.key,
    required this.isArabic,
    required this.onLanguageChanged,
  });

  void openPage(BuildContext context, String title) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DetailPage(title: title),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = isArabic
        ? ['الخريطة', 'الملاحة', 'المواقع المحفوظة', 'رحلاتي', 'الإعدادات']
        : ['Map', 'Navigation', 'Saved Places', 'My Trips', 'Settings'];

    final icons = [
      Icons.map_outlined,
      Icons.navigation_outlined,
      Icons.bookmark_outline,
      Icons.route_outlined,
      Icons.settings_outlined,
    ];

    return Directionality(
      textDirection:
          isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'WAYVO',
            style: TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.bold,
              letterSpacing: 3,
            ),
          ),
          centerTitle: true,
          actions: [
            IconButton(
              tooltip: isArabic ? 'تغيير اللغة' : 'Change language',
              icon: const Icon(Icons.language),
              onPressed: () => onLanguageChanged(!isArabic),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                height: 190,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(25),
                  gradient: const LinearGradient(
                    colors: [
                      Color(0xFF005C43),
                      Color(0xFF071B16),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.public,
                      size: 75,
                      color: Color(0xFF00D99A),
                    ),
                    SizedBox(height: 12),
                    Text(
                      'WAYVO',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 5,
                      ),
                    ),
                    Text(
                      'SMART GLOBAL NAVIGATION',
                      style: TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 25),
              Text(
                isArabic ? 'مرحباً بك في WAYVO' : 'Welcome to WAYVO',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 18),
              ...List.generate(labels.length, (index) {
                return Card(
                  color: const Color(0xFF102B23),
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    leading: Icon(
                      icons[index],
                      color: const Color(0xFF00D99A),
                      size: 29,
                    ),
                    title: Text(
                      labels[index],
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    trailing: const Icon(Icons.arrow_forward_ios, size: 17),
                    onTap: () => openPage(context, labels[index]),
                  ),
                );
              }),
              const SizedBox(height: 15),
              Center(
                child: Text(
                  isArabic
                      ? 'WAYVO - اكتشف العالم بسهولة'
                      : 'WAYVO - Explore the world',
                  style: const TextStyle(color: Colors.white54),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DetailPage extends StatelessWidget {
  final String title;

  const DetailPage({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.check_circle_outline,
              color: Color(0xFF00D99A),
              size: 75,
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: const TextStyle(fontSize: 24),
            ),
            const SizedBox(height: 15),
            const Text('WAYVO'),
          ],
        ),
      ),
    );
  }
}
