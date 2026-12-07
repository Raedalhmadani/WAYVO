
import 'package:material_ui/material_ui.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

const String mapboxAccessToken =
'pk.eyJ1IjoicmFlZGFsaG1hZGFuaSIsImEiOiJjbXg3cng2MjAwMjRjMnlzY3d2ZGprenl0In0.wfUGYmU_RZJBka735LOzxA';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MapboxOptions.setAccessToken(mapboxAccessToken);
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
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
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
              icon: const Icon(Icons.language),
              onPressed: () => onLanguageChanged(!isArabic),
            ),
          ],
        ),
        body: ListView(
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
                  Text('SMART GLOBAL NAVIGATION'),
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
                  title: Text(labels[index]),
                  trailing: const Icon(
                    Icons.arrow_forward_ios,
                    size: 17,
                  ),
                  onTap: () {
                    if (index <= 1) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MapScreen(
                            isArabic: isArabic,
                            navigationMode: index == 1,
                          ),
                        ),
                      );
                    } else {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => SimplePage(
                            title: labels[index],
                          ),
                        ),
                      );
                    }
                  },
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
    );
  }
}

class MapScreen extends StatefulWidget {
  final bool isArabic;
  final bool navigationMode;

  const MapScreen({
    super.key,
    required this.isArabic,
    this.navigationMode = false,
  });

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  MapboxMap? mapboxMap;
  bool mapReady = false;

  static const double iraqLongitude = 43.9;
  static const double iraqLatitude = 33.2;

  void onMapCreated(MapboxMap map) {
    mapboxMap = map;
    if (mounted) {
      setState(() => mapReady = true);
    }
  }

  Future<void> moveTo(
    double longitude,
    double latitude,
    double zoom,
  ) async {
    if (mapboxMap == null) return;

    await mapboxMap!.flyTo(
      CameraOptions(
        center: Point(
          coordinates: Position(longitude, latitude),
        ),
        zoom: zoom,
        pitch: 0,
        bearing: 0,
      ),
      MapAnimationOptions(duration: 1200),
    );
  }

  Future<void> changeZoom(double amount) async {
    if (mapboxMap == null) return;

    final camera = await mapboxMap!.getCameraState();
    final newZoom =
        (camera.zoom + amount).clamp(2.0, 19.0).toDouble();

    await mapboxMap!.setCamera(
      CameraOptions(zoom: newZoom),
    );
  }

  void showCities() {
    final cities = [
      ['بغداد', 'Baghdad', 44.3661, 33.3152],
      ['البصرة', 'Basra', 47.7804, 30.5085],
      ['الموصل', 'Mosul', 43.1189, 36.3350],
      ['أربيل', 'Erbil', 44.0092, 36.1901],
      ['تكريت', 'Tikrit', 43.6786, 34.6071],
      ['النجف', 'Najaf', 44.0150, 32.0000],
      ['كربلاء', 'Karbala', 43.9022, 32.6160],
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF102B23),
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                widget.isArabic ? 'اختر المدينة' : 'Choose a city',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            ...cities.map((city) {
              return ListTile(
                leading: const Icon(
                  Icons.location_on,
                  color: Color(0xFF00D99A),
                ),
                title: Text(
                  widget.isArabic
                      ? city[0] as String
                      : city[1] as String,
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  moveTo(
                    city[2] as double,
                    city[3] as double,
                    11,
                  );
                },
              );
            }),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokenMissing =
        mapboxAccessToken == 'ضع_مفتاح_Mapbox_العام_هنا' ||
        mapboxAccessToken.isEmpty;

    return Directionality(
      textDirection:
          widget.isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.navigationMode
                ? (widget.isArabic ? 'الملاحة' : 'Navigation')
                : (widget.isArabic ? 'الخريطة' : 'Map'),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.location_city),
              onPressed: showCities,
            ),
            IconButton(
              icon: const Icon(Icons.public),
              onPressed: () => moveTo(
                iraqLongitude,
                iraqLatitude,
                5.5,
              ),
            ),
          ],
        ),
        body: tokenMissing
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    widget.isArabic
                        ? 'أضف مفتاح Mapbox في أعلى الملف.'
                        : 'Add your Mapbox token at the top of the file.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : Stack(
                children: [
                  MapWidget(
                    key: const ValueKey('wayvo_map'),
                    cameraOptions: CameraOptions(
                      center: Point(
                        coordinates: Position(
                          iraqLongitude,
                          iraqLatitude,
                        ),
                      ),
                      zoom: 5.5,
                      bearing: 0,
                      pitch: 0,
                    ),
                    styleUri: MapboxStyles.DARK,
                    onMapCreated: onMapCreated,
                  ),
                  Positioned(
                    right: 16,
                    bottom: 30,
                    child: Column(
                      children: [
                        mapButton(
                          Icons.add,
                          () => changeZoom(1),
                        ),
                        const SizedBox(height: 10),
                        mapButton(
                          Icons.remove,
                          () => changeZoom(-1),
                        ),
                        const SizedBox(height: 10),
                        mapButton(
                          Icons.my_location,
                          () => moveTo(
                            iraqLongitude,
                            iraqLatitude,
                            8,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!mapReady)
                    const Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFF00D99A),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget mapButton(
    IconData icon,
    VoidCallback onPressed,
  ) {
    return Material(
      color: const Color(0xFF102B23),
      borderRadius: BorderRadius.circular(14),
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(
          icon,
          color: const Color(0xFF00D99A),
        ),
        iconSize: 27,
      ),
    );
  }
}

class SimplePage extends StatelessWidget {
  final String title;

  const SimplePage({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Text(
          title,
          style: const TextStyle(fontSize: 25),
        ),
      ),
    );
  }
}
