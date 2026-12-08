
import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

const String mapboxAccessToken =
    'pk.eyJ1IjoicmFlZGFsaG1hZGFuaSIsImEiOiJjbXg3cng2MjAwMjRjMnlzY3d2ZGprenl0In0.wfUGYmU_RZJBka735LOzxA';

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoBackground = Color(0xFF071B16);
const Color wayvoCard = Color(0xFF102B23);

const String buildingsLayerId = 'wayvo-3d-buildings';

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
        scaffoldBackgroundColor: wayvoBackground,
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
                    color: wayvoGreen,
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
                color: wayvoCard,
                margin: const EdgeInsets.only(bottom: 12),
                child: ListTile(
                  leading: Icon(
                    icons[index],
                    color: wayvoGreen,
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
  bool is3D = false;
  bool buildingsLayerAdded = false;
  String? mapError;

  static const double iraqLongitude = 43.9;
  static const double iraqLatitude = 33.2;

  void onMapCreated(MapboxMap map) {
    mapboxMap = map;
  }

  Future<void> onStyleLoaded(StyleLoadedEventData data) async {
    if (mapboxMap == null) return;

    try {
      final exists =
          await mapboxMap!.style.styleLayerExists(buildingsLayerId);

      if (!exists) {
        final buildingsLayer = FillExtrusionLayer(
          id: buildingsLayerId,
          sourceId: 'composite',
          sourceLayer: 'building',
          minZoom: 14.5,
          filter: [
            '==',
            ['get', 'extrude'],
            'true',
          ],
          fillExtrusionColor: 0xFF087B5B,
          fillExtrusionOpacity: 0.88,
          fillExtrusionVerticalGradient: true,
          fillExtrusionHeightExpression: [
            'interpolate',
            ['linear'],
            ['zoom'],
            14,
            0,
            15,
            ['coalesce', ['get', 'height'], 10],
          ],
          fillExtrusionBaseExpression: [
            'coalesce',
            ['get', 'min_height'],
            0,
          ],
        );

        await mapboxMap!.style.addLayer(buildingsLayer);
      }

      buildingsLayerAdded = true;

      await mapboxMap!.style.setStyleLayerProperty(
        buildingsLayerId,
        'visibility',
        is3D ? 'visible' : 'none',
      );

      if (mounted) {
        setState(() {
          mapReady = true;
          mapError = null;
        });
      }
    } catch (e) {
      debugPrint('WAYVO 3D Error: $e');

      if (mounted) {
        setState(() {
          mapReady = true;
          mapError = e.toString();
        });
      }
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
        pitch: is3D ? 60 : 0,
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

  Future<void> toggle3D() async {
    if (mapboxMap == null || !mapReady) return;

    final next3D = !is3D;

    try {
      if (!buildingsLayerAdded) {
        _showMessage(
          widget.isArabic
              ? 'طبقة المباني ثلاثية الأبعاد غير جاهزة'
              : '3D buildings are not ready',
        );
        return;
      }

      await mapboxMap!.style.setStyleLayerProperty(
        buildingsLayerId,
        'visibility',
        next3D ? 'visible' : 'none',
      );

      final camera = await mapboxMap!.getCameraState();

      await mapboxMap!.flyTo(
        CameraOptions(
          center: camera.center,
          zoom: camera.zoom < 14.5 && next3D
              ? 15.5
              : camera.zoom,
          pitch: next3D ? 60 : 0,
          bearing: camera.bearing,
        ),
        MapAnimationOptions(duration: 1000),
      );

      if (mounted) {
        setState(() => is3D = next3D);
      }
    } catch (e) {
      debugPrint('WAYVO 3D Toggle Error: $e');
      _showMessage(
        widget.isArabic
            ? 'تعذر تغيير وضع الخريطة'
            : 'Could not change map mode',
      );
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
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
      backgroundColor: wayvoCard,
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
                  color: wayvoGreen,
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
                    is3D ? 15.5 : 11,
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
              tooltip: widget.isArabic ? 'اختر المدينة' : 'Choose city',
              icon: const Icon(Icons.location_city),
              onPressed: showCities,
            ),
            IconButton(
              tooltip: widget.isArabic ? 'العراق' : 'Iraq',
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
                    onStyleLoadedListener: onStyleLoaded,
                  ),

                  // 2D / 3D control
                  Positioned(
                    top: 16,
                    left: 16,
                    child: Material(
                      color: wayvoCard,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: toggle3D,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                is3D
                                    ? Icons.view_in_ar
                                    : Icons.map_outlined,
                                color: wayvoGreen,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                is3D ? '3D' : '2D',
                                style: const TextStyle(
                                  color: wayvoGreen,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Zoom and location controls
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
                        color: wayvoGreen,
                      ),
                    ),

                  if (mapError != null)
                    Positioned(
                      bottom: 110,
                      left: 16,
                      right: 16,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red.shade900,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          widget.isArabic
                              ? 'تعذر تحميل المباني ثلاثية الأبعاد: $mapError'
                              : '3D buildings error: $mapError',
                        ),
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
      color: wayvoCard,
      borderRadius: BorderRadius.circular(14),
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(
          icon,
          color: wayvoGreen,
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
