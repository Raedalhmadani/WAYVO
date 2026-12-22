
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:http/http.dart' as http;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

// =====================================================
// WAYVO BRIGHT EMERALD THEME
// =====================================================

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoSecondary = Color(0xFF00B879);
const Color wayvoBackground = Color(0xFF064B38);
const Color wayvoCard = Color(0xFF087A55);
const Color wayvoDeep = Color(0xFF043A2B);
const Color wayvoMuted = Color(0xFFD0F5E7);
const Color wayvoWhite = Colors.white;

// Mapbox token
const String mapboxAccessToken =
    String.fromEnvironment('MAPBOX_ACCESS_TOKEN');

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  if (mapboxAccessToken.isNotEmpty) {
    MapboxOptions.setAccessToken(mapboxAccessToken);
  }

  runApp(const WayvoApp());
}

// =====================================================
// APP
// =====================================================

class WayvoApp extends StatelessWidget {
  const WayvoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'WAYVO Navigation',
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Roboto',
        scaffoldBackgroundColor: wayvoBackground,
        colorScheme: ColorScheme.fromSeed(
          seedColor: wayvoGreen,
          brightness: Brightness.dark,
        ),
      ),
      home: const NavigationPage(),
    );
  }
}

// =====================================================
// NAVIGATION PAGE
// =====================================================

class NavigationPage extends StatefulWidget {
  const NavigationPage({super.key});

  @override
  State<NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends State<NavigationPage>
    with WidgetsBindingObserver {

  MapboxMap? _map;

  final TextEditingController _searchController =
      TextEditingController();

  final FlutterTts _tts = FlutterTts();

  geo.Position? _currentPosition;

  StreamSubscription<geo.Position>? _gpsSubscription;

  List<Map<String, dynamic>> _searchResults = [];
  List<Map<String, dynamic>> _savedTrips = [];

  String _destinationName = '';
  String _distanceText = '--';
  String _durationText = '--';
  String _statusMessage = 'جاهز للانطلاق';

  double _distanceKm = 0;
  double _durationMinutes = 0;

  bool _gpsEnabled = false;
  bool _is3D = false;
  bool _isSearching = false;
  bool _isNavigating = false;
  bool _voiceEnabled = true;
  bool _isArabic = true;

  bool _mapStyleLoaded = false;
  bool _locationPuckEnabled = false;
  bool _routeLayerReady = false;

  static const String _routeSourceId =
      'wayvo-route-source';

  static const String _routeLayerId =
      'wayvo-route-layer';

  // ===================================================
  // INITIALIZATION
  // ===================================================

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _loadSavedTrips();
    _configureVoice();
    _checkGps();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _gpsSubscription?.cancel();
    _searchController.dispose();
    _tts.stop();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkGps();
    }
  }

  // ===================================================
  // VOICE
  // ===================================================

  Future<void> _configureVoice() async {
    try {
      await _tts.setLanguage(_isArabic ? 'ar-IQ' : 'en-US');
      await _tts.setSpeechRate(0.48);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
    } catch (e) {
      debugPrint('TTS configuration error: $e');
    }
  }

  Future<void> _speak(String message) async {
    if (!_voiceEnabled) return;

    try {
      await _tts.stop();
      await _tts.speak(message);
    } catch (e) {
      debugPrint('TTS error: $e');
    }
  }

  // ===================================================
  // GPS PERMISSIONS
  // ===================================================

  Future<bool> _checkGps() async {
    try {
      final serviceEnabled =
          await geo.Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        if (mounted) {
          _showMessage('يرجى تشغيل خدمة الموقع GPS');
        }
        return false;
      }

      geo.LocationPermission permission =
          await geo.Geolocator.checkPermission();

      if (permission == geo.LocationPermission.denied) {
        permission =
            await geo.Geolocator.requestPermission();
      }

      if (permission == geo.LocationPermission.denied) {
        if (mounted) {
          _showMessage('يجب السماح للتطبيق باستخدام الموقع');
        }
        return false;
      }

      if (permission ==
          geo.LocationPermission.deniedForever) {
        if (mounted) {
          _showMessage(
            'افتح إعدادات التطبيق واسمح باستخدام الموقع',
          );
        }
        return false;
      }

      await _startGPS();
      return true;

    } catch (e) {
      debugPrint('GPS permission error: $e');

      if (mounted) {
        _showMessage('تعذر تشغيل GPS');
      }

      return false;
    }
  }

  // ===================================================
  // START GPS
  // ===================================================

  Future<void> _startGPS() async {
    try {
      final position =
          await geo.Geolocator.getCurrentPosition(
        locationSettings:
            const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.high,
        ),
      );

      if (!mounted) return;

      setState(() {
        _currentPosition = position;
        _gpsEnabled = true;
        _statusMessage = 'تم تحديد موقعك';
      });

      await _enableLocationPuck();

      _moveToCurrentLocation();

      await _gpsSubscription?.cancel();

      _gpsSubscription =
          geo.Geolocator.getPositionStream(
        locationSettings:
            const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).listen(
        (position) {
          if (!mounted) return;

          setState(() {
            _currentPosition = position;
            _gpsEnabled = true;
          });

          if (_isNavigating) {
            _moveToCurrentLocation();
          }
        },
        onError: (error) {
          debugPrint('GPS stream error: $error');

          if (mounted) {
            _showMessage('حدث خطأ أثناء تحديث موقعك');
          }
        },
      );

    } catch (e) {
      debugPrint('GPS start error: $e');

      if (mounted) {
        _showMessage('لم نتمكن من تحديد موقعك');
      }
    }
  }

  // ===================================================
  // REAL MAPBOX LOCATION PUCK
  // ===================================================

  Future<void> _enableLocationPuck() async {
    final map = _map;

    if (map == null || !_mapStyleLoaded) return;

    try {
      await map.location.updateSettings(
        LocationComponentSettings(
          enabled: true,
          pulsingEnabled: true,
        ),
      );

      _locationPuckEnabled = true;

      debugPrint('WAYVO: Location puck enabled');

    } catch (e) {
      _locationPuckEnabled = false;

      debugPrint('WAYVO location puck error: $e');
    }
  }

  // ===================================================
  // MOVE CAMERA TO GPS
  // ===================================================

  Future<void> _moveToCurrentLocation() async {
    final position = _currentPosition;
    final map = _map;

    if (position == null || map == null) return;

    try {
      await map.flyTo(
        CameraOptions(
          center: Point(
            coordinates: Position(
              position.longitude,
              position.latitude,
            ),
          ),
          zoom: 16.5,
          pitch: _is3D ? 55 : 0,
        ),
        MapAnimationOptions(
          duration: 1200,
        ),
      );

    } catch (e) {
      debugPrint('Camera movement error: $e');
    }
  }

  // ===================================================
  // MAPBOX INITIALIZATION
  // ===================================================

  void _onMapCreated(MapboxMap map) {
    _map = map;

    debugPrint('WAYVO Mapbox created');

    _configureMap();
  }

  Future<void> _configureMap() async {
    final map = _map;

    if (map == null) return;

    try {
      await map.compass.updateSettings(
        CompassSettings(enabled: true),
      );

      await map.scaleBar.updateSettings(
        ScaleBarSettings(enabled: false),
      );

      await map.logo.updateSettings(
        LogoSettings(enabled: false),
      );

      await map.attribution.updateSettings(
        AttributionSettings(enabled: true),
      );

    } catch (e) {
      debugPrint('Map settings error: $e');
    }
  }

  // ===================================================
  // MAP WIDGET
  // ===================================================

  Widget _buildMap() {
    if (mapboxAccessToken.isEmpty) {
      return Container(
        color: wayvoBackground,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: const Text(
          'أضف Mapbox Access Token عند بناء التطبيق',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: wayvoWhite,
            fontSize: 16,
          ),
        ),
      );
    }

    return MapWidget(
      key: const ValueKey('wayvo-map'),

      styleUri: MapboxStyles.DARK,

      cameraOptions: CameraOptions(
        center: Point(
          coordinates: Position(43.9, 33.2),
        ),
        zoom: 5.5,
      ),

      onMapCreated: _onMapCreated,

      onStyleLoadedListener: (data) async {
        debugPrint('WAYVO map style loaded');

        _mapStyleLoaded = true;
        _routeLayerReady = false;

        await _enableLocationPuck();

        _moveToCurrentLocation();
      },

      onMapLoadErrorListener: (data) {
        debugPrint(
          'Map load error: ${data.message}',
        );
      },
    );
  }

  // ===================================================
  // SEARCH DESTINATION - IRAQ
  // ===================================================

  Future<void> _searchDestination() async {
    final query = _searchController.text.trim();

    if (query.isEmpty) {
      _showMessage('اكتب اسم المكان الذي تريد الوصول إليه');
      return;
    }

    if (mapboxAccessToken.isEmpty) {
      _showMessage('رمز Mapbox غير مضاف');
      return;
    }

    setState(() {
      _isSearching = true;
      _statusMessage = 'جارٍ البحث...';
    });

    try {
      final uri = Uri.https(
        'api.mapbox.com',
        '/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json',
        {
          'country': 'IQ',
          'language': _isArabic ? 'ar,en' : 'en,ar',
          'limit': '8',
          'access_token': mapboxAccessToken,
        },
      );

      final response = await http.get(uri);

      if (response.statusCode != 200) {
        throw Exception(
          'Search HTTP ${response.statusCode}',
        );
      }

      final data = jsonDecode(response.body);

      final features =
          data['features'] as List<dynamic>? ?? [];

      if (!mounted) return;

      setState(() {
        _searchResults = features
            .where((item) =>
                item['center'] is List &&
                (item['center'] as List).length >= 2)
            .map((item) => {
                  'name': item['place_name'] ??
                      item['text'] ??
                      query,
                  'longitude': item['center'][0],
                  'latitude': item['center'][1],
                })
            .toList();
      });

      if (_searchResults.isEmpty) {
        _showMessage(
          'لم يتم العثور على المكان داخل العراق',
        );
      } else {
        _showSearchResults();
      }

    } catch (e) {
      debugPrint('Search error: $e');

      _showMessage(
        'حدث خطأ أثناء البحث، تحقق من الإنترنت',
      );

    } finally {
      if (mounted) {
        setState(() {
          _isSearching = false;
          _statusMessage = 'جاهز للانطلاق';
        });
      }
    }
  }

  // ===================================================
  // SEARCH RESULTS
  // ===================================================

  void _showSearchResults() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      builder: (context) {
        return SafeArea(
          child: SizedBox(
            height: 380,
            child: Column(
              children: [
                const SizedBox(height: 14),

                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: wayvoMuted,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),

                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'نتائج البحث',
                    style: TextStyle(
                      color: wayvoWhite,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),

                Expanded(
                  child: ListView.builder(
                    itemCount: _searchResults.length,
                    itemBuilder: (context, index) {
                      final item = _searchResults[index];

                      return ListTile(
                        leading: const Icon(
                          Icons.location_on,
                          color: wayvoGreen,
                        ),
                        title: Text(
                          item['name'].toString(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: wayvoWhite,
                          ),
                        ),
                        onTap: () {
                          Navigator.pop(context);
                          _selectDestination(item);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ===================================================
  // SELECT DESTINATION
  // ===================================================

  Future<void> _selectDestination(
    Map<String, dynamic> destination,
  ) async {
    final longitude =
        (destination['longitude'] as num).toDouble();

    final latitude =
        (destination['latitude'] as num).toDouble();

    setState(() {
      _destinationName =
          destination['name'].toString();

      _isNavigating = false;
    });

    _map?.setCamera(
      CameraOptions(
        center: Point(
          coordinates: Position(
            longitude,
            latitude,
          ),
        ),
        zoom: 14,
        pitch: _is3D ? 55 : 0,
      ),
    );

    await _calculateRoute(
      longitude,
      latitude,
    );
  }

  // ===================================================
  // DIRECTIONS API
  // ===================================================

  Future<void> _calculateRoute(
    double destinationLongitude,
    double destinationLatitude,
  ) async {
    final current = _currentPosition;

    if (current == null) {
      _showMessage('انتظر حتى يتم تحديد موقع GPS');
      return;
    }

    if (mapboxAccessToken.isEmpty) return;

    setState(() {
      _statusMessage = 'جارٍ حساب الطريق...';
    });

    try {
      final coordinates =
          '${current.longitude},${current.latitude};'
          '$destinationLongitude,$destinationLatitude';

      final uri = Uri.https(
        'api.mapbox.com',
        '/directions/v5/mapbox/driving/$coordinates',
        {
          'geometries': 'geojson',
          'overview': 'full',
          'steps': 'true',
          'language': _isArabic ? 'ar' : 'en',
          'access_token': mapboxAccessToken,
        },
      );

      final response = await http.get(uri);

      if (response.statusCode != 200) {
        throw Exception(
          'Directions HTTP ${response.statusCode}',
        );
      }

      final data = jsonDecode(response.body);

      final routes =
          data['routes'] as List<dynamic>? ?? [];

      if (routes.isEmpty) {
        _showMessage('لا يوجد طريق متاح بين الموقعين');
        return;
      }

      final route = routes.first;

      final distanceMeters =
          (route['distance'] as num).toDouble();

      final durationSeconds =
          (route['duration'] as num).toDouble();

      final geometry = route['geometry'];

      final coordinatesList =
          geometry['coordinates'] as List<dynamic>;

      final geoJson = jsonEncode({
        'type': 'Feature',
        'properties': <String, dynamic>{},
        'geometry': {
          'type': 'LineString',
          'coordinates': coordinatesList,
        },
      });

      await _drawRoute(geoJson);

      if (!mounted) return;

      setState(() {
        _distanceKm = distanceMeters / 1000;

        _durationMinutes = durationSeconds / 60;

        _distanceText =
            '${_distanceKm.toStringAsFixed(1)} كم';

        _durationText =
            '${_durationMinutes.round()} دقيقة';

        _statusMessage = 'تم حساب الطريق';
      });

      _showMessage('تم تحديد الطريق بنجاح');

    } catch (e) {
      debugPrint('Route error: $e');

      _showMessage(
        'تعذر حساب الطريق، تحقق من اتصال الإنترنت',
      );
    }
  }

  // ===================================================
  // DRAW ROUTE
  // ===================================================

  Future<void> _drawRoute(String geoJson) async {
    final map = _map;

    if (map == null || !_mapStyleLoaded) {
      _showMessage('الخريطة لم تجهز بعد');
      return;
    }

    try {
      if (_routeLayerReady) {
        try {
          await map.style.removeStyleLayer(
            _routeLayerId,
          );
        } catch (_) {}

        try {
          await map.style.removeStyleSource(
            _routeSourceId,
          );
        } catch (_) {}

        _routeLayerReady = false;
      }

      await map.style.addSource(
        GeoJsonSource(
          id: _routeSourceId,
          data: geoJson,
        ),
      );

      await map.style.addLayer(
        LineLayer(
          id: _routeLayerId,
          sourceId: _routeSourceId,
          lineJoin: LineJoin.ROUND,
          lineCap: LineCap.ROUND,
          lineColor: wayvoGreen.value,
          lineWidth: 6.0,
          lineOpacity: 0.95,
        ),
      );

      _routeLayerReady = true;

    } catch (e) {
      debugPrint('Draw route error: $e');

      _showMessage('تعذر رسم المسار على الخريطة');
    }
  }

  // ===================================================
  // START NAVIGATION
  // ===================================================

  Future<void> _startNavigation() async {
    if (_destinationName.isEmpty) {
      _showMessage('ابحث عن وجهة أولاً');
      return;
    }

    if (_currentPosition == null) {
      final success = await _checkGps();

      if (!success || _currentPosition == null) {
        return;
      }
    }

    setState(() {
      _isNavigating = true;
      _statusMessage = 'بدأت الرحلة';
    });

    await _moveToCurrentLocation();

    await _speak(
      _isArabic
          ? 'بدأت الملاحة إلى $_destinationName'
          : 'Navigation started to $_destinationName',
    );

    await _saveTrip();
  }

  Future<void> _stopNavigation() async {
    setState(() {
      _isNavigating = false;
      _statusMessage = 'تم إيقاف الملاحة';
    });

    await _speak('تم إيقاف الملاحة');
  }

  // ===================================================
  // 2D / 3D
  // ===================================================

  void _toggle3D() {
    setState(() {
      _is3D = !_is3D;
    });

    _map?.setCamera(
      CameraOptions(
        pitch: _is3D ? 55 : 0,
      ),
    );

    _showMessage(
      _is3D ? 'وضع ثلاثي الأبعاد' : 'وضع ثنائي الأبعاد',
    );
  }

  // ===================================================
  // SAVE TRIPS
  // ===================================================

  Future<void> _loadSavedTrips() async {
    final prefs = await SharedPreferences.getInstance();

    final list =
        prefs.getStringList('wayvo_trips') ?? [];

    if (!mounted) return;

    setState(() {
      _savedTrips = list.map((item) {
        try {
          return Map<String, dynamic>.from(
            jsonDecode(item),
          );
        } catch (_) {
          return <String, dynamic>{};
        }
      }).where((item) => item.isNotEmpty).toList();
    });
  }

  Future<void> _saveTrip() async {
    final current = _currentPosition;

    if (current == null || _destinationName.isEmpty) {
      return;
    }

    final trip = {
      'destination': _destinationName,
      'distance': _distanceText,
      'duration': _durationText,
      'latitude': current.latitude,
      'longitude': current.longitude,
      'date': DateTime.now().toIso8601String(),
    };

    final prefs = await SharedPreferences.getInstance();

    _savedTrips.insert(0, trip);

    if (_savedTrips.length > 50) {
      _savedTrips = _savedTrips.take(50).toList();
    }

    await prefs.setStringList(
      'wayvo_trips',
      _savedTrips.map((item) => jsonEncode(item)).toList(),
    );

    if (mounted) {
      setState(() {});
    }
  }

  // ===================================================
  // SAVED TRIPS UI
  // ===================================================

  void _showSavedTrips() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      builder: (context) {
        return SafeArea(
          child: SizedBox(
            height: 420,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Text(
                    'الرحلات المحفوظة',
                    style: TextStyle(
                      color: wayvoWhite,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),

                Expanded(
                  child: _savedTrips.isEmpty
                      ? const Center(
                          child: Text(
                            'لا توجد رحلات محفوظة',
                            style: TextStyle(
                              color: wayvoMuted,
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: _savedTrips.length,
                          itemBuilder: (context, index) {
                            final trip = _savedTrips[index];

                            return ListTile(
                              leading: const Icon(
                                Icons.history,
                                color: wayvoGreen,
                              ),
                              title: Text(
                                trip['destination']
                                        ?.toString() ??
                                    '',
                                style: const TextStyle(
                                  color: wayvoWhite,
                                ),
                              ),
                              subtitle: Text(
                                '${trip['distance'] ?? ''} • '
                                '${trip['duration'] ?? ''}',
                                style: const TextStyle(
                                  color: wayvoMuted,
                                ),
                              ),
                            );
                          },
                        ),
                ),

                TextButton.icon(
                  onPressed: () async {
                    final prefs =
                        await SharedPreferences.getInstance();

                    await prefs.remove('wayvo_trips');

                    if (!mounted) return;

                    setState(() {
                      _savedTrips.clear();
                    });

                    Navigator.pop(context);
                  },
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                  ),
                  label: const Text(
                    'حذف سجل الرحلات',
                    style: TextStyle(
                      color: Colors.redAccent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ===================================================
  // MESSAGE
  // ===================================================

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: wayvoDeep,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // ===================================================
  // ROUND BUTTON
  // ===================================================

  Widget _roundButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: wayvoDeep.withValues(alpha: 0.94),
        shape: const CircleBorder(
          side: BorderSide(
            color: wayvoGreen,
            width: 1.2,
          ),
        ),
        child: IconButton(
          tooltip: tooltip,
          onPressed: onTap,
          icon: Icon(
            icon,
            color: wayvoGreen,
          ),
        ),
      ),
    );
  }

  // ===================================================
  // INFORMATION CARD
  // ===================================================

  Widget _infoCard({
    required IconData icon,
    required String title,
    required String value,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        margin: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: wayvoDeep,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: wayvoGreen.withValues(alpha: 0.45),
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: wayvoGreen,
              size: 22,
            ),
            const SizedBox(height: 7),
            Text(
              title,
              style: const TextStyle(
                color: wayvoMuted,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(
                color: wayvoWhite,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===================================================
  // MAIN UI
  // ===================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [

          // MAP
          Positioned.fill(
            child: _buildMap(),
          ),

          // TOP SEARCH AREA
          SafeArea(
            child: Column(
              children: [

                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    14, 10, 14, 0,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: wayvoDeep,
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(
                            color: wayvoGreen,
                          ),
                        ),
                        child: const Icon(
                          Icons.navigation_rounded,
                          color: wayvoGreen,
                          size: 28,
                        ),
                      ),

                      const SizedBox(width: 10),

                      const Expanded(
                        child: Text(
                          'WAYVO',
                          style: TextStyle(
                            color: wayvoWhite,
                            fontSize: 25,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2,
                          ),
                        ),
                      ),

                      IconButton(
                        tooltip: 'الرحلات المحفوظة',
                        onPressed: _showSavedTrips,
                        icon: const Icon(
                          Icons.history,
                          color: wayvoWhite,
                          size: 27,
                        ),
                      ),
                    ],
                  ),
                ),

                // SEARCH
                Container(
                  margin: const EdgeInsets.fromLTRB(
                    14, 12, 14, 0,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: wayvoDeep.withValues(alpha: 0.97),
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(
                      color: wayvoGreen.withValues(alpha: 0.8),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.search,
                        color: wayvoGreen,
                      ),

                      const SizedBox(width: 8),

                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          textInputAction:
                              TextInputAction.search,
                          onSubmitted: (_) =>
                              _searchDestination(),
                          style: const TextStyle(
                            color: wayvoWhite,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'إلى أين تريد الذهاب؟',
                            hintStyle: TextStyle(
                              color: wayvoMuted,
                            ),
                            border: InputBorder.none,
                          ),
                        ),
                      ),

                      if (_isSearching)
                        const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            color: wayvoGreen,
                            strokeWidth: 2,
                          ),
                        )
                      else
                        IconButton(
                          onPressed: _searchDestination,
                          icon: const Icon(
                            Icons.arrow_forward,
                            color: wayvoGreen,
                          ),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 8),

                // STATUS
                Container(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 14,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: wayvoDeep.withValues(alpha: 0.90),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _gpsEnabled
                            ? Icons.gps_fixed
                            : Icons.gps_not_fixed,
                        color: wayvoGreen,
                        size: 18,
                      ),

                      const SizedBox(width: 8),

                      Expanded(
                        child: Text(
                          _statusMessage,
                          style: const TextStyle(
                            color: wayvoWhite,
                            fontSize: 12,
                          ),
                        ),
                      ),

                      TextButton(
                        onPressed: () {
                          setState(() {
                            _isArabic = !_isArabic;
                          });

                          _configureVoice();

                          _showMessage(
                            _isArabic
                                ? 'اللغة العربية'
                                : 'English',
                          );
                        },
                        child: Text(
                          _isArabic ? 'AR' : 'EN',
                          style: const TextStyle(
                            color: wayvoGreen,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // RIGHT MAP BUTTONS
          Positioned(
            right: 14,
            top: MediaQuery.of(context).size.height * 0.43,
            child: Column(
              children: [

                _roundButton(
                  icon: _is3D
                      ? Icons.view_in_ar
                      : Icons.threed_rotation,
                  tooltip: 'تبديل 2D / 3D',
                  onTap: _toggle3D,
                ),

                _roundButton(
                  icon: Icons.my_location,
                  tooltip: 'موقعي الحالي',
                  onTap: () async {
                    final success = await _checkGps();

                    if (!success || !mounted) return;

                    await _enableLocationPuck();

                    await _moveToCurrentLocation();

                    if (_currentPosition != null) {
                      _showMessage('تم تحديد موقعك الحالي');
                    }
                  },
                ),

                _roundButton(
                  icon: _voiceEnabled
                      ? Icons.volume_up
                      : Icons.volume_off,
                  tooltip: 'الصوت',
                  onTap: () {
                    setState(() {
                      _voiceEnabled = !_voiceEnabled;
                    });

                    if (!_voiceEnabled) {
                      _tts.stop();
                    }

                    _showMessage(
                      _voiceEnabled
                          ? 'تم تشغيل الصوت'
                          : 'تم إيقاف الصوت',
                    );
                  },
                ),
              ],
            ),
          ),

          // BOTTOM INFORMATION
          Positioned(
            left: 12,
            right: 12,
            bottom: 14,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [

                  if (_destinationName.isNotEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(13),
                      margin: const EdgeInsets.only(
                        bottom: 9,
                      ),
                      decoration: BoxDecoration(
                        color: wayvoDeep.withValues(alpha: 0.97),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: wayvoGreen,
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.location_on,
                            color: wayvoGreen,
                          ),

                          const SizedBox(width: 9),

                          Expanded(
                            child: Text(
                              _destinationName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: wayvoWhite,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  Row(
                    children: [
                      _infoCard(
                        icon: Icons.route,
                        title: 'المسافة',
                        value: _distanceText,
                      ),

                      _infoCard(
                        icon: Icons.access_time,
                        title: 'الوقت المتوقع',
                        value: _durationText,
                      ),
                    ],
                  ),

                  const SizedBox(height: 10),

                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton.icon(
                      onPressed: _isNavigating
                          ? _stopNavigation
                          : _startNavigation,

                      icon: Icon(
                        _isNavigating
                            ? Icons.stop_circle
                            : Icons.navigation,
                        color: wayvoDeep,
                      ),

                      label: Text(
                        _isNavigating
                            ? 'إيقاف الملاحة'
                            : 'ابدأ الملاحة',
                        style: const TextStyle(
                          color: wayvoDeep,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),

                      style: ElevatedButton.styleFrom(
                        backgroundColor: wayvoGreen,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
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
}
