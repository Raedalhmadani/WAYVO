
import 'package:flutter/material.dart';

void main() {
  runApp(const WayvoApp());
}

const Color darkGreen = Color(0xFF071B16);
const Color emerald = Color(0xFF00B879);
const Color lightGreen = Color(0xFF63E6B2);
const Color cardColor = Color(0xFF102A22);

class WayvoApp extends StatelessWidget {
  const WayvoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'WAYVO',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: darkGreen,
        colorScheme: ColorScheme.fromSeed(
          seedColor: emerald,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const WayvoHome(),
    );
  }
}

class WayvoHome extends StatefulWidget {
  const WayvoHome({super.key});

  @override
  State<WayvoHome> createState() => _WayvoHomeState();
}

class _WayvoHomeState extends State<WayvoHome> {
  bool arabic = true;

  String get t => arabic ? 'العربية' : 'English';

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection:
          arabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: const Icon(
                        Icons.explore,
                        color: lightGreen,
                        size: 30,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'WAYVO',
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                          color: lightGreen,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        setState(() {
                          arabic = !arabic;
                        });
                      },
                      icon: const Icon(
                        Icons.language,
                        color: lightGreen,
                        size: 28,
                      ),
                    ),
                    Text(
                      arabic ? 'AR' : 'EN',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),

              // Search
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 15,
                  ),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: emerald.withOpacity(0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.search,
                        color: lightGreen,
                        size: 27,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          arabic
                              ? 'إلى أين تريد الذهاب؟'
                              : 'Where do you want to go?',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.mic,
                        color: lightGreen,
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 18),

              // Map area
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(25),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: MapPainter(),
                          ),
                        ),

                        Positioned(
                          top: 18,
                          right: 18,
                          child: mapButton(Icons.layers),
                        ),

                        Positioned(
                          top: 75,
                          right: 18,
                          child: mapButton(Icons.threed_rotation),
                        ),

                        const Center(
                          child: Icon(
                            Icons.location_on,
                            color: lightGreen,
                            size: 55,
                            shadows: [
                              Shadow(
                                color: emerald,
                                blurRadius: 25,
                              ),
                            ],
                          ),
                        ),

                        Positioned(
                          bottom: 18,
                          left: 18,
                          child: FloatingActionButton(
                            heroTag: 'location',
                            backgroundColor: emerald,
                            onPressed: () {},
                            child: const Icon(
                              Icons.my_location,
                              color: Colors.white,
                            ),
                          ),
                        ),

                        Positioned(
                          top: 18,
                          left: 18,
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: darkGreen,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              arabic ? 'الخريطة' : 'MAP',
                              style: const TextStyle(
                                color: lightGreen,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // Bottom navigation
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 15),
                child: Row(
                  children: [
                    bottomButton(
                      Icons.directions_car,
                      arabic ? 'انطلق' : 'Drive',
                      true,
                    ),
                    const SizedBox(width: 10),
                    bottomButton(
                      Icons.bookmark_outline,
                      arabic ? 'المحفوظات' : 'Saved',
                      false,
                    ),
                    const SizedBox(width: 10),
                    bottomButton(
                      Icons.settings_outlined,
                      arabic ? 'الإعدادات' : 'Settings',
                      false,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget mapButton(IconData icon) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: darkGreen,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: emerald),
      ),
      child: Icon(icon, color: lightGreen, size: 23),
    );
  }

  Widget bottomButton(
    IconData icon,
    String label,
    bool active,
  ) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: active ? emerald : cardColor,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: active ? emerald : Colors.white12,
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: Colors.white,
              size: 23,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Initial decorative map background
class MapPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final background = Paint()
      ..color = const Color(0xFF102B25);

    canvas.drawRect(
      Offset.zero & size,
      background,
    );

    final road = Paint()
      ..color = const Color(0xFF245044)
      ..strokeWidth = 13
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final thinRoad = Paint()
      ..color = const Color(0xFF356B58)
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke;

    final path1 = Path()
      ..moveTo(0, size.height * 0.25)
      ..cubicTo(
        size.width * 0.3,
        size.height * 0.15,
        size.width * 0.5,
        size.height * 0.55,
        size.width,
        size.height * 0.35,
      );

    final path2 = Path()
      ..moveTo(size.width * 0.2, 0)
      ..cubicTo(
        size.width * 0.4,
        size.height * 0.3,
        size.width * 0.5,
        size.height * 0.7,
        size.width * 0.8,
        size.height,
      );

    canvas.drawPath(path1, road);
    canvas.drawPath(path2, road);
    canvas.drawPath(path1, thinRoad);
    canvas.drawPath(path2, thinRoad);

    final gridPaint = Paint()
      ..color = emerald.withOpacity(0.12)
      ..strokeWidth = 1;

    for (double x = 0; x < size.width; x += 35) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        gridPaint,
      );
    }

    for (double y = 0; y < size.height; y += 35) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        gridPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant MapPainter oldDelegate) {
    return false;
  }
}
