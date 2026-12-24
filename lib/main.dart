import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:http/http.dart' as http;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoSecondary = Color(0xFF00B879);
const Color wayvoBackground = Color(0xFF064B38);
const Color wayvoCard = Color(0xFF087A55);
const Color wayvoDeep = Color(0xFF043A2B);
const Color wayvoMuted = Color(0xFFD0F5E7);
const Color wayvoWhite = Colors.white;

const String mapboxAccessToken =
    String.fromEnvironment('MAPBOX_ACCESS_TOKEN');

const String arrowAsset =
    'assets/images/navigation_arrow.png';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  if (mapboxAccessToken.isNotEmpty) {
    MapboxOptions.setAccessToken(mapboxAccessToken);
  }

  runApp(const WayvoApp());
}

class WayvoApp extends StatelessWidget {
  const WayvoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'WAYVO Navigation',
      theme: ThemeData(
        useMaterial3: true,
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
  List<List<double>> _routeCoordinates = [];
  List<Map<String, dynamic>> _routeSteps = [];

  String _destinationName = '';
  String _statusMessage = 'جاهز للانطلاق';
  String _distanceText = '--';
  String _durationText = '--';
  String _nextInstruction = 'ابحث عن وجهتك';

  double _speedKmh = 0;
  double _destinationLongitude = 0;
  double _destinationLatitude = 0;

  bool _gpsEnabled = false;
  bool _is3D = false;
  bool _isSearching = false;
  bool _isNavigating = false;
  bool _voiceEnabled = true;
  bool _isArabic = true;

  bool _mapStyleLoaded = false;
  bool _locationPuckEnabled = false;
  bool _routeLayerReady = false;
  bool _loadingArrow = false;

  Uint8List? _arrowBytes;

  int _currentStepIndex = 0;
  int _offRouteCount = 0;

  DateTime _lastReroute =
      DateTime.fromMillisecondsSinceEpoch(0);

  static const String _routeSourceId = 'wayvo-route-source';
  static const String _routeLayerId = 'wayvo-route-layer';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSavedTrips();
    _configureVoice();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkGps();
    });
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

  // VOICE

  Future<void> _configureVoice() async {
    try {
      await _tts.setLanguage(_isArabic ? 'ar' : 'en-US');
      await _tts.setSpeechRate(0.48);
      await _tts.setVolume(1);
      await _tts.setPitch(1);
      await _tts.awaitSpeakCompletion(false);
    } catch (e) {
      debugPrint('TTS error: $e');
    }
  }

  Future<void> _speak(String text) async {
    if (!_voiceEnabled || text.isEmpty) return;
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('TTS speak error: $e');
    }
  }

  // GPS PERMISSIONS

  Future<bool> _checkGps() async {
    try {
      final service =
          await geo.Geolocator.isLocationServiceEnabled();

      if (!service) {
        _showMessage('يرجى تشغيل خدمة GPS');
        return false;
      }

      var permission =
          await geo.Geolocator.checkPermission();

      if (permission == geo.LocationPermission.denied) {
        permission =
            await geo.Geolocator.requestPermission();
      }

      if (permission == geo.LocationPermission.denied ||
          permission == geo.LocationPermission.deniedForever) {
        _showMessage('يرجى السماح للتطبيق باستخدام الموقع');
        return false;
      }

      await _startGPS();
      return true;
    } catch (e) {
      debugPrint('GPS permission error: $e');
      _showMessage('تعذر تشغيل GPS');
      return false;
    }
  }

  // GPS UPDATES

  Future<void> _startGPS() async {
    try {
      final position =
          await geo.Geolocator.getCurrentPosition(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.bestForNavigation,
        ),
      );

      if (!mounted) return;

      setState(() {
        _currentPosition = position;
        _gpsEnabled = true;
        _speedKmh = math.max(0.0, position.speed * 3.6);
        _statusMessage = 'تم تحديد موقعك';
      });

      await _enableLocationPuck();
      await _moveToCurrentLocation();

      await _gpsSubscription?.cancel();

      _gpsSubscription =
          geo.Geolocator.getPositionStream(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.bestForNavigation,
          distanceFilter: 5,
        ),
      ).listen(
        (position) {
          if (!mounted) return;

          setState(() {
            _currentPosition = position;
            _gpsEnabled = true;
            _speedKmh = math.max(0.0, position.speed * 3.6);
          });

          if (_isNavigating) {
            _followNavigation();
          }
        },
        onError: (error) {
          debugPrint('GPS stream error: $error');
          _showMessage('حدث خطأ في تحديث الموقع');
        },
      );
    } catch (e) {
      debugPrint('GPS start error: $e');
      _showMessage('لم نتمكن من تحديد موقعك');
    }
  }

  // ARROW IMAGE

  Future<void> _loadArrowImage() async {
    if (_arrowBytes != null || _loadingArrow) return;

    _loadingArrow = true;

    try {
      final data = await rootBundle.load(arrowAsset);
      _arrowBytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      debugPrint('WAYVO arrow image loaded');
    } catch (e) {
      debugPrint('WAYVO arrow asset error: $e');
      _showMessage('تعذر تحميل صورة السهم. تحقق من pubspec.yaml');
    } finally {
      _loadingArrow = false;
    }
  }

  Future<void> _enableLocationPuck() async {
    final map = _map;
    if (map == null || !_mapStyleLoaded) return;

    try {
      await _loadArrowImage();

      if (!mounted || _map == null) return;

      if (_arrowBytes != null) {
        await map.location.updateSettings(
          LocationComponentSettings(
            enabled: true,
            pulsingEnabled: false,
            showAccuracyRing: false,
            puckBearingEnabled: true,
            puckBearing: PuckBearing.COURSE,
            locationPuck: LocationPuck(
              locationPuck2D: DefaultLocationPuck2D(
                topImage: _arrowBytes,
                bearingImage: _arrowBytes,
                shadowImage: Uint8List(0),
                scaleExpression:
                    '["interpolate",["linear"],["zoom"],0,0.15,20,0.15]',
              ),
            ),
          ),
        );
      } else {
        await map.location.updateSettings(
          LocationComponentSettings(
            enabled: true,
            pulsingEnabled: true,
            pulsingColor: wayvoGreen.value,
            showAccuracyRing: true,
            puckBearingEnabled: true,
            puckBearing: PuckBearing.COURSE,
          ),
        );
      }

      _locationPuckEnabled = true;
    } catch (e) {
      _locationPuckEnabled = false;
      debugPrint('WAYVO puck error: $e');

      try {
        await map.location.updateSettings(
          LocationComponentSettings(
            enabled: true,
            pulsingEnabled: true,
            showAccuracyRing: true,
            puckBearingEnabled: true,
            puckBearing: PuckBearing.COURSE,
          ),
        );
      } catch (fallbackError) {
        debugPrint('Default puck error: $fallbackError');
      }
    }
  }

  // CAMERA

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
          zoom: _isNavigating ? 18 : 16,
          pitch: _is3D ? 55 : 0,
          bearing: position.heading >= 0
              ? position.heading
              : 0,
        ),
        MapAnimationOptions(duration: 1000),
      );
    } catch (e) {
      debugPrint('Camera error: $e');
    }
  }

  Future<void> _followNavigation() async {
    await _moveToCurrentLocation();
    _checkRouteDeviation();
    _updateNavigationInstruction();
  }

  // MAP

  void _onMapCreated(MapboxMap map) {
    _map = map;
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

  Widget _buildMap() {
    if (mapboxAccessToken.isEmpty) {
      return Container(
        color: wayvoBackground,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: const Text(
          'رمز Mapbox غير موجود. أعد بناء التطبيق مع MAPBOX_ACCESS_TOKEN.',
          textAlign: TextAlign.center,
          style: TextStyle(color: wayvoWhite),
        ),
      );
    }

    return SizedBox.expand(
      child: MapWidget(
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
          _mapStyleLoaded = true;
          _routeLayerReady = false;
          await _enableLocationPuck();
          await _moveToCurrentLocation();
        },
        onMapLoadErrorListener: (data) {
          debugPrint('Map load error: ${data.message}');
          _showMessage('تعذر تحميل الخريطة');
        },
      ),
    );
  }

  // ===================================================
  // SEARCH DESTINATION
  // ===================================================

  Future<void> _searchDestination() async {
    final query = _searchController.text.trim();

    if (_isSearching) return;

    if (query.isEmpty) {
      _showMessage('اكتب اسم المكان الذي تريد الوصول إليه');
      return;
    }

    if (mapboxAccessToken.isEmpty) {
      _showMessage('رمز Mapbox غير مضاف');
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isSearching = true;
      _searchResults.clear();
      _statusMessage = 'جارٍ البحث...';
    });

    try {
      final uri = Uri.https(
        'api.mapbox.com',
        '/geocoding/v5/mapbox.places/$query.json',
        {
          'country': 'IQ',
          'language': _isArabic ? 'ar,en' : 'en,ar',
          'limit': '8',
          'types':
              'country,region,district,place,locality,neighborhood,address,poi',
          'access_token': mapboxAccessToken,
        },
      );

      final response = await http.get(
        uri,
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw Exception('Search HTTP ${response.statusCode}');
      }

      final data = jsonDecode(response.body);
      final features = data['features'] as List? ?? [];

      final results = <Map<String, dynamic>>[];

      for (final item in features) {
        if (item is! Map) continue;

        final center = item['center'];

        if (center is! List ||
            center.length < 2 ||
            center[0] is! num ||
            center[1] is! num) {
          continue;
        }

        results.add({
          'name': item['place_name']?.toString() ??
              item['text']?.toString() ??
              query,
          'longitude': (center[0] as num).toDouble(),
          'latitude': (center[1] as num).toDouble(),
        });
      }

      if (!mounted) return;

      setState(() {
        _searchResults = results;
        _statusMessage = results.isEmpty
            ? 'لم يتم العثور على المكان'
            : 'تم العثور على ${results.length} نتائج';
      });

      if (results.isEmpty) {
        _showMessage('لم يتم العثور على المكان داخل العراق');
      } else {
        _showSearchResults();
      }
    } on TimeoutException {
      _showMessage('انتهت مهلة البحث، حاول مرة أخرى');
    } catch (e) {
      debugPrint('Search error: $e');
      _showMessage('تعذر البحث. تحقق من الإنترنت ورمز Mapbox');
    } finally {
      if (mounted) {
        setState(() {
          _isSearching = false;
        });
      }
    }
  }

  void _handleSearchBack() {
    FocusScope.of(context).unfocus();
    _searchController.clear();

    setState(() {
      _searchResults.clear();
      _statusMessage =
          _gpsEnabled ? 'تم تحديد موقعك' : 'جاهز للانطلاق';
    });
  }

  void _showSearchResults() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: 420,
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
                          style: const TextStyle(color: wayvoWhite),
                        ),
                        onTap: () {
                          Navigator.pop(sheetContext);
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
    _destinationLongitude =
        (destination['longitude'] as num).toDouble();

    _destinationLatitude =
        (destination['latitude'] as num).toDouble();

    setState(() {
      _destinationName = destination['name'].toString();
      _isNavigating = false;
      _routeSteps.clear();
      _routeCoordinates.clear();
      _currentStepIndex = 0;
      _nextInstruction = 'تم اختيار الوجهة';
      _distanceText = '--';
      _durationText = '--';
    });

    await _map?.flyTo(
      CameraOptions(
        center: Point(
          coordinates: Position(
            _destinationLongitude,
            _destinationLatitude,
          ),
        ),
        zoom: 14,
        pitch: _is3D ? 55 : 0,
      ),
      MapAnimationOptions(duration: 1000),
    );

    await _calculateRoute(
      _destinationLongitude,
      _destinationLatitude,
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
      _showMessage('انتظر تحديد موقع GPS');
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
          'voice_instructions': 'true',
          'banner_instructions': 'true',
          'voice_units': 'metric',
          'language': _isArabic ? 'ar' : 'en',
          'alternatives': 'true',
          'access_token': mapboxAccessToken,
        },
      );

      final response = await http.get(uri)
          .timeout(const Duration(seconds: 25));

      if (response.statusCode != 200) {
        throw Exception('Directions HTTP ${response.statusCode}');
      }

      final data = jsonDecode(response.body);
      final routes = data['routes'] as List? ?? [];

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
          geometry['coordinates'] as List;

      _routeCoordinates = coordinatesList
          .whereType<List>()
          .where((p) => p.length >= 2)
          .map((p) => [
                (p[0] as num).toDouble(),
                (p[1] as num).toDouble(),
              ])
          .toList();

      _routeSteps.clear();

      final legs = route['legs'] as List? ?? [];

      if (legs.isNotEmpty) {
        final steps = legs.first['steps'] as List? ?? [];

        for (final step in steps) {
          if (step is! Map) continue;

          final maneuver = step['maneuver'];
          if (maneuver is! Map) continue;

          final location = maneuver['location'];

          if (location is! List || location.length < 2) {
            continue;
          }

          _routeSteps.add({
            'instruction':
                maneuver['instruction']?.toString() ?? '',
            'longitude': (location[0] as num).toDouble(),
            'latitude': (location[1] as num).toDouble(),
            'distance':
                (step['distance'] as num?)?.toDouble() ?? 0,
          });
        }
      }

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
        _distanceText =
            '${(distanceMeters / 1000).toStringAsFixed(1)} كم';

        _durationText =
            '${(durationSeconds / 60).round()} دقيقة';

        _currentStepIndex = 0;
        _offRouteCount = 0;

        _nextInstruction = _routeSteps.isNotEmpty
            ? _routeSteps.first['instruction'].toString()
            : 'تم حساب الطريق';

        _statusMessage = 'تم حساب الطريق';
      });

      _showMessage('تم تحديد الطريق بنجاح');
    } catch (e) {
      debugPrint('Route error: $e');
      _showMessage('تعذر حساب الطريق. تحقق من الإنترنت');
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
          await map.style.removeStyleLayer(_routeLayerId);
        } catch (_) {}

        try {
          await map.style.removeStyleSource(_routeSourceId);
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
          lineWidth: 6,
          lineOpacity: 0.95,
        ),
      );

      _routeLayerReady = true;
    } catch (e) {
      debugPrint('Draw route error: $e');
      _showMessage('تعذر رسم الطريق');
    }
  }

  // ===================================================
  // DISTANCE CALCULATION
  // ===================================================

  double _distanceBetween(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const radius = 6371000.0;

    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLon = (lon2 - lon1) * math.pi / 180;

    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);

    return radius *
        2 *
        math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  // ===================================================
  // OFF ROUTE / REROUTING
  // ===================================================

  void _checkRouteDeviation() {
    final current = _currentPosition;

    if (!_isNavigating ||
        current == null ||
        _routeCoordinates.isEmpty) {
      return;
    }

    double nearest = double.infinity;

    for (final point in _routeCoordinates) {
      final distance = _distanceBetween(
        current.latitude,
        current.longitude,
        point[1],
        point[0],
      );

      if (distance < nearest) nearest = distance;
    }

    if (nearest > 75) {
      _offRouteCount++;
    } else {
      _offRouteCount = 0;
    }

    final now = DateTime.now();

    if (_offRouteCount >= 3 &&
        now.difference(_lastReroute).inSeconds >= 20) {
      _lastReroute = now;
      _offRouteCount = 0;

      _showMessage('ابتعدت عن الطريق، جارٍ إعادة الحساب');

      _speak(
        _isArabic
            ? 'أنت خارج المسار، جارٍ إعادة حساب الطريق'
            : 'You are off route. Recalculating.',
      );

      _calculateRoute(
        _destinationLongitude,
        _destinationLatitude,
      );
    }
  }

  // ===================================================
  // NAVIGATION INSTRUCTIONS
  // ===================================================

  void _updateNavigationInstruction() {
    final current = _currentPosition;

    if (current == null ||
        _routeSteps.isEmpty ||
        _currentStepIndex >= _routeSteps.length) {
      return;
    }

    final step = _routeSteps[_currentStepIndex];

    final distance = _distanceBetween(
      current.latitude,
      current.longitude,
      step['latitude'] as double,
      step['longitude'] as double,
    );

    if (distance < 35) {
      _currentStepIndex++;

      if (_currentStepIndex < _routeSteps.length) {
        final next =
            _routeSteps[_currentStepIndex]['instruction'].toString();

        if (next.isNotEmpty && mounted) {
          setState(() {
            _nextInstruction = next;
          });

          _speak(next);
        }
      } else {
        if (mounted) {
          setState(() {
            _nextInstruction = 'وصلت إلى وجهتك';
            _isNavigating = false;
          });
        }

        _speak('وصلت إلى وجهتك');
      }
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

    if (_routeCoordinates.isEmpty) {
      _showMessage('احسب الطريق أولاً');
      return;
    }

    if (_currentPosition == null) {
      final success = await _checkGps();
      if (!success || _currentPosition == null) return;
    }

    if (!mounted) return;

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
    if (!mounted) return;

    setState(() {
      _isNavigating = false;
      _statusMessage = 'تم إيقاف الملاحة';
      _nextInstruction = 'الملاحة متوقفة';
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
  // SAVED TRIPS
  // ===================================================

  Future<void> _loadSavedTrips() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('wayvo_trips') ?? [];

      if (!mounted) return;

      setState(() {
        _savedTrips = list.map((item) {
          try {
            return Map<String, dynamic>.from(jsonDecode(item));
          } catch (_) {
            return <String, dynamic>{};
          }
        }).where((item) => item.isNotEmpty).toList();
      });
    } catch (e) {
      debugPrint('Load trips error: $e');
    }
  }

  Future<void> _saveTrip() async {
    final current = _currentPosition;

    if (current == null || _destinationName.isEmpty) return;

    final trip = {
      'destination': _destinationName,
      'distance': _distanceText,
      'duration': _durationText,
      'latitude': current.latitude,
      'longitude': current.longitude,
      'destinationLatitude': _destinationLatitude,
      'destinationLongitude': _destinationLongitude,
      'date': DateTime.now().toIso8601String(),
    };

    try {
      final prefs = await SharedPreferences.getInstance();

      _savedTrips.insert(0, trip);

      if (_savedTrips.length > 50) {
        _savedTrips = _savedTrips.take(50).toList();
      }

      await prefs.setStringList(
        'wayvo_trips',
        _savedTrips.map((item) => jsonEncode(item)).toList(),
      );

      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Save trip error: $e');
    }
  }

  void _showSavedTrips() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      builder: (sheetContext) {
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
                            style: TextStyle(color: wayvoMuted),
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
                                trip['destination']?.toString() ?? '',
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
                              onTap: () {
                                final lat =
                                    trip['destinationLatitude'];
                                final lon =
                                    trip['destinationLongitude'];

                                if (lat is num && lon is num) {
                                  Navigator.pop(sheetContext);

                                  _selectDestination({
                                    'name': trip['destination'],
                                    'latitude': lat.toDouble(),
                                    'longitude': lon.toDouble(),
                                  });
                                }
                              },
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

                    setState(() => _savedTrips.clear());
                    Navigator.pop(sheetContext);
                  },
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                  ),
                  label: const Text(
                    'حذف سجل الرحلات',
                    style: TextStyle(color: Colors.redAccent),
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
  // UI BUTTONS
  // ===================================================

  Widget _roundButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Material(
        color: wayvoDeep.withValues(alpha: 0.96),
        shape: const CircleBorder(
          side: BorderSide(
            color: wayvoGreen,
            width: 1.2,
          ),
        ),
        child: SizedBox(
          width: 44,
          height: 44,
          child: IconButton(
            tooltip: tooltip,
            padding: EdgeInsets.zero,
            onPressed: onTap,
            icon: Icon(
              icon,
              color: wayvoGreen,
              size: 21,
            ),
          ),
        ),
      ),
    );
  }

  // ===================================================
  // COMPACT INFORMATION CARD
  // ===================================================

  Widget _infoCard({
    required IconData icon,
    required String title,
    required String value,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 4,
          vertical: 9,
        ),
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: wayvoDeep.withValues(alpha: 0.97),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: wayvoGreen.withValues(alpha: 0.45),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: wayvoGreen,
              size: 19,
            ),
            const SizedBox(height: 5),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: wayvoMuted,
                fontSize: 10,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: const TextStyle(
                  color: wayvoWhite,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===================================================
  // MAIN SCREEN
  // ===================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: wayvoBackground,
      body: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // FULL SCREEN MAP
            Positioned.fill(
              child: _buildMap(),
            ),

            // TOP SEARCH AND STATUS
            SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // HEADER
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      12, 5, 12, 0,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: wayvoDeep.withValues(alpha: 0.96),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: wayvoGreen),
                          ),
                          child: const Icon(
                            Icons.navigation_rounded,
                            color: wayvoGreen,
                            size: 23,
                          ),
                        ),
                        const SizedBox(width: 9),
                        const Expanded(
                          child: Text(
                            'WAYVO',
                            style: TextStyle(
                              color: wayvoWhite,
                              fontSize: 23,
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
                            size: 25,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // SEARCH BAR
                  Container(
                    margin: const EdgeInsets.fromLTRB(
                      12, 5, 12, 0,
                    ),
                    height: 48,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                    ),
                    decoration: BoxDecoration(
                      color: wayvoDeep.withValues(alpha: 0.97),
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(
                        color: wayvoGreen.withValues(alpha: 0.8),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: _isSearching
                              ? null
                              : _searchDestination,
                          icon: const Icon(
                            Icons.search,
                            color: wayvoGreen,
                            size: 24,
                          ),
                        ),
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) =>
                                _searchDestination(),
                            style: const TextStyle(
                              color: wayvoWhite,
                              fontSize: 14,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'إلى أين تريد الذهاب؟',
                              hintStyle: TextStyle(
                                color: wayvoMuted,
                                fontSize: 13,
                              ),
                              border: InputBorder.none,
                              isDense: true,
                            ),
                          ),
                        ),
                        if (_isSearching)
                          const SizedBox(
                            width: 19,
                            height: 19,
                            child: CircularProgressIndicator(
                              color: wayvoGreen,
                              strokeWidth: 2,
                            ),
                          ),
                        IconButton(
                          onPressed: _handleSearchBack,
                          icon: const Icon(
                            Icons.arrow_forward,
                            color: wayvoGreen,
                            size: 23,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // STATUS
                  Container(
                    margin: const EdgeInsets.fromLTRB(
                      12, 6, 12, 0,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: wayvoDeep.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _gpsEnabled
                              ? Icons.gps_fixed
                              : Icons.gps_not_fixed,
                          color: wayvoGreen,
                          size: 16,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            _statusMessage,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: wayvoWhite,
                              fontSize: 11,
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
                          style: TextButton.styleFrom(
                            minimumSize: const ui.Size(35, 30),
                            padding: EdgeInsets.zero,
                          ),
                          child: Text(
                            _isArabic ? 'AR' : 'EN',
                            style: const TextStyle(
                              color: wayvoGreen,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // RIGHT MAP CONTROLS
            Positioned(
              right: 12,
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

                      _showMessage('تم تحديد موقعك الحالي');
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

            // COMPACT BOTTOM PANEL
            Positioned(
              left: 9,
              right: 9,
              bottom: 8,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // DESTINATION AND INSTRUCTION
                    if (_destinationName.isNotEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 7),
                        decoration: BoxDecoration(
                          color: wayvoDeep.withValues(alpha: 0.97),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: wayvoGreen),
                        ),
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.location_on,
                                  color: wayvoGreen,
                                  size: 19,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    _destinationName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: wayvoWhite,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (_isNavigating) ...[
                              const SizedBox(height: 5),
                              Text(
                                _nextInstruction,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: wayvoGreen,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                    // TRIP INFORMATION
                    Row(
                      children: [
                        _infoCard(
                          icon: Icons.route,
                          title: 'المسافة',
                          value: _distanceText,
                        ),
                        _infoCard(
                          icon: Icons.access_time,
                          title: 'الوقت',
                          value: _durationText,
                        ),
                        _infoCard(
                          icon: Icons.speed,
                          title: 'السرعة',
                          value:
                              '${_speedKmh.toStringAsFixed(0)} كم/س',
                        ),
                      ],
                    ),

                    const SizedBox(height: 8),

                    // START / STOP BUTTON
                    SizedBox(
                      width: 220,
                      height: 44,
                      child: ElevatedButton.icon(
                        onPressed: _isNavigating
                            ? _stopNavigation
                            : _startNavigation,
                        icon: Icon(
                          _isNavigating
                              ? Icons.stop_circle
                              : Icons.navigation,
                          color: wayvoDeep,
                          size: 19,
                        ),
                        label: Text(
                          _isNavigating
                              ? 'إيقاف الملاحة'
                              : 'ابدأ الملاحة',
                          style: const TextStyle(
                            color: wayvoDeep,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: wayvoGreen,
                          elevation: 5,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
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
      ),
    );
  }
}
