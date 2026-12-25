import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:http/http.dart' as http;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

// =====================================================
// WAYVO COLORS
// =====================================================

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoSecondary = Color(0xFF00B879);
const Color wayvoBackground = Color(0xFF064B38);
const Color wayvoCard = Color(0xFF087A55);
const Color wayvoDeep = Color(0xFF043A2B);
const Color wayvoMuted = Color(0xFFD0F5E7);
const Color wayvoWhite = Colors.white;

// Navigation route colors
const Color wayvoRouteColor = Color(0xFF008F68);
const Color wayvoRouteOutline = Color(0xFFFFFFFF);

const String mapboxAccessToken =
    String.fromEnvironment('MAPBOX_ACCESS_TOKEN');

const String arrowAsset =
    'assets/images/navigation_arrow.png';

// =====================================================
// MAIN
// =====================================================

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
  List<List<double>> _routeCoordinates = [];
  List<Map<String, dynamic>> _routeSteps = [];

  String _destinationName = '';
  String _statusMessage = 'جاهز للانطلاق';
  String _distanceText = '--';
  String _durationText = '--';
  String _nextInstruction = 'ابحث عن وجهتك';

  // Navigation display
  String _maneuverDistanceText = '';
  String _arrivalTimeText = '--:--';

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

  bool _darkTheme = true;
  bool _useKilometers = true;
  bool _settingsLoaded = false;

  Uint8List? _arrowBytes;

  int _currentStepIndex = 0;
  int _offRouteCount = 0;

  DateTime _lastReroute =
      DateTime.fromMillisecondsSinceEpoch(0);

  static const String _routeSourceId =
      'wayvo-route-source';

  static const String _routeOutlineLayerId =
      'wayvo-route-outline';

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
    _loadAppSettings();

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

  String _t(String arabic, String english) {
    return _isArabic ? arabic : english;
  }

  // ===================================================
  // SETTINGS STORAGE
  // ===================================================

  Future<void> _loadAppSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      if (!mounted) return;

      setState(() {
        _isArabic = prefs.getBool('wayvo_arabic') ?? true;
        _darkTheme =
            prefs.getBool('wayvo_dark_theme') ?? true;
        _useKilometers =
            prefs.getBool('wayvo_kilometers') ?? true;
        _voiceEnabled =
            prefs.getBool('wayvo_voice') ?? true;
        _settingsLoaded = true;
      });

      await _configureVoice();
    } catch (e) {
      debugPrint('Settings load error: $e');
    }
  }

  Future<void> _saveAppSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      await prefs.setBool('wayvo_arabic', _isArabic);
      await prefs.setBool('wayvo_dark_theme', _darkTheme);
      await prefs.setBool('wayvo_kilometers', _useKilometers);
      await prefs.setBool('wayvo_voice', _voiceEnabled);
    } catch (e) {
      debugPrint('Settings save error: $e');
    }
  }

  // ===================================================
  // VOICE
  // ===================================================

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

  // ===================================================
  // GPS PERMISSIONS
  // ===================================================

  Future<bool> _checkGps() async {
    try {
      final service =
          await geo.Geolocator.isLocationServiceEnabled();

      if (!service) {
        _showMessage(_t(
          'يرجى تشغيل خدمة GPS',
          'Please enable GPS',
        ));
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
        _showMessage(_t(
          'يرجى السماح للتطبيق باستخدام الموقع',
          'Please allow location permission',
        ));
        return false;
      }

      await _startGPS();
      return true;
    } catch (e) {
      debugPrint('GPS permission error: $e');
      _showMessage(_t(
        'تعذر تشغيل GPS',
        'Unable to start GPS',
      ));
      return false;
    }
  }

  // ===================================================
  // GPS UPDATES
  // ===================================================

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
        _speedKmh =
            math.max(0.0, position.speed * 3.6).toDouble();
        _statusMessage = _t(
          'تم تحديد موقعك',
          'Your location was found',
        );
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
            _speedKmh =
                math.max(0.0, position.speed * 3.6).toDouble();
          });

          if (_isNavigating) {
            _followNavigation();
          }
        },
        onError: (error) {
          debugPrint('GPS stream error: $error');
          _showMessage(_t(
            'حدث خطأ في تحديث الموقع',
            'Location update error',
          ));
        },
      );
    } catch (e) {
      debugPrint('GPS start error: $e');
      _showMessage(_t(
        'لم نتمكن من تحديد موقعك',
        'Could not determine your location',
      ));
    }
  }

  // ===================================================
  // ARROW IMAGE
  // ===================================================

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
      _showMessage(_t(
        'تعذر تحميل صورة السهم. تحقق من pubspec.yaml',
        'Arrow image failed to load. Check pubspec.yaml',
      ));
    } finally {
      _loadingArrow = false;
    }
  }

  // ===================================================
  // LOCATION PUCK
  // ===================================================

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
                    '["interpolate",["linear"],["zoom"],0,0.07,20,0.07]',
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

  // ===================================================
  // CAMERA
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
          zoom: _isNavigating ? 18 : 16,
          pitch: _isNavigating ? 55 : (_is3D ? 55 : 0),
          bearing:
              position.heading >= 0 ? position.heading : 0,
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
    _updateNavigationDisplay();
  }

  // ===================================================
  // MAP INITIALIZATION
  // ===================================================

  void _onMapCreated(MapboxMap map) {
    _map = map;
    _mapStyleLoaded = false;
    _routeLayerReady = false;
    _configureMap();
  }

  Future<void> _configureMap() async {
    final map = _map;

    if (map == null) return;

    try {
      await map.compass.updateSettings(
        CompassSettings(enabled: false),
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
        child: Text(
          _t(
            'رمز Mapbox غير موجود. أعد بناء التطبيق مع MAPBOX_ACCESS_TOKEN.',
            'Mapbox token is missing. Rebuild with MAPBOX_ACCESS_TOKEN.',
          ),
          textAlign: TextAlign.center,
          style: const TextStyle(color: wayvoWhite),
        ),
      );
    }

    return SizedBox.expand(
      child: MapWidget(
        key: ValueKey(
          _isNavigating
              ? 'wayvo-navigation-map'
              : 'wayvo-home-map',
        ),
        styleUri: _isNavigating
            ? MapboxStyles.LIGHT
            : MapboxStyles.DARK,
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
          await _redrawCurrentRoute();
          await _moveToCurrentLocation();
        },
        onMapLoadErrorListener: (data) {
          debugPrint('Map load error: ${data.message}');
          _showMessage(_t(
            'تعذر تحميل الخريطة',
            'Unable to load map',
          ));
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
      _showMessage(_t(
        'اكتب اسم المكان الذي تريد الوصول إليه',
        'Enter the destination name',
      ));
      return;
    }

    if (mapboxAccessToken.isEmpty) {
      _showMessage(_t(
        'رمز Mapbox غير مضاف',
        'Mapbox token is missing',
      ));
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isSearching = true;
      _searchResults.clear();
      _statusMessage = _t('جارٍ البحث...', 'Searching...');
    });

    try {
      final uri = Uri.https(
        'api.mapbox.com',
        '/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json',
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

        final properties =
            item['properties'] as Map? ?? {};

        final name = _isArabic
            ? (properties['name_ar'] ??
                item['place_name_ar'] ??
                item['place_name'] ??
                item['text'])
            : (item['place_name'] ?? item['text']);

        results.add({
          'name': name?.toString() ?? query,
          'longitude': (center[0] as num).toDouble(),
          'latitude': (center[1] as num).toDouble(),
        });
      }

      if (!mounted) return;

      setState(() {
        _searchResults = results;
        _statusMessage = results.isEmpty
            ? _t('لم يتم العثور على المكان', 'No results found')
            : _t(
                'تم العثور على ${results.length} نتائج',
                'Found ${results.length} results',
              );
      });

      if (results.isEmpty) {
        _showMessage(_t(
          'لم يتم العثور على المكان داخل العراق',
          'No place found in Iraq',
        ));
      } else {
        _showSearchResults();
      }
    } on TimeoutException {
      _showMessage(_t(
        'انتهت مهلة البحث، حاول مرة أخرى',
        'Search timed out. Try again',
      ));
    } catch (e) {
      debugPrint('Search error: $e');
      _showMessage(_t(
        'تعذر البحث. تحقق من الإنترنت ورمز Mapbox',
        'Search failed. Check internet and Mapbox token',
      ));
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
      _statusMessage = _gpsEnabled
          ? _t('تم تحديد موقعك', 'Location found')
          : _t('جاهز للانطلاق', 'Ready to go');
    });
  }

  // ===================================================
  // SEARCH RESULTS
  // ===================================================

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
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _t('نتائج البحث', 'Search results'),
                    style: const TextStyle(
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
                          style: const TextStyle(
                            color: wayvoWhite,
                          ),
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
      _nextInstruction = _t(
        'تم اختيار الوجهة',
        'Destination selected',
      );
      _distanceText = '--';
      _durationText = '--';
      _maneuverDistanceText = '';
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
      _showMessage(_t(
        'انتظر تحديد موقع GPS',
        'Waiting for GPS location',
      ));
      return;
    }

    if (mapboxAccessToken.isEmpty) return;

    setState(() {
      _statusMessage = _t(
        'جارٍ حساب الطريق...',
        'Calculating route...',
      );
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
          'voice_units': _useKilometers ? 'metric' : 'imperial',
          'language': _isArabic ? 'ar' : 'en',
          'alternatives': 'true',
          'access_token': mapboxAccessToken,
        },
      );

      final response = await http.get(uri)
          .timeout(const Duration(seconds: 25));

      if (response.statusCode != 200) {
        throw Exception(
          'Directions HTTP ${response.statusCode}',
        );
      }

      final data = jsonDecode(response.body);
      final routes = data['routes'] as List? ?? [];

      if (routes.isEmpty) {
        _showMessage(_t(
          'لا يوجد طريق متاح بين الموقعين',
          'No route available between these locations',
        ));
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

          final instruction =
              maneuver['instruction']?.toString() ?? '';

          _routeSteps.add({
            'instruction': instruction,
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

      final distanceValue = _useKilometers
          ? distanceMeters / 1000
          : distanceMeters / 1609.344;

      setState(() {
        _distanceText = _useKilometers
            ? '${distanceValue.toStringAsFixed(1)} كم'
            : '${distanceValue.toStringAsFixed(1)} mi';

        _durationText =
            '${(durationSeconds / 60).round()} '
            '${_t('دقيقة', 'min')}';

        _currentStepIndex = 0;
        _offRouteCount = 0;

        _nextInstruction = _routeSteps.isNotEmpty
            ? _routeSteps.first['instruction'].toString()
            : _t('تم حساب الطريق', 'Route calculated');

        _statusMessage = _t(
          'تم حساب الطريق',
          'Route calculated',
        );
      });

      _updateNavigationDisplay();

      _showMessage(_t(
        'تم تحديد الطريق بنجاح',
        'Route calculated successfully',
      ));
    } catch (e) {
      debugPrint('Route error: $e');
      _showMessage(_t(
        'تعذر حساب الطريق. تحقق من الإنترنت',
        'Unable to calculate route. Check internet',
      ));
    }
  }

  // ===================================================
  // DRAW ROUTE WITH EMERALD COLOR AND WHITE OUTLINE
  // ===================================================

  Future<void> _drawRoute(String geoJson) async {
    final map = _map;

    if (map == null || !_mapStyleLoaded) {
      return;
    }

    try {
      if (_routeLayerReady) {
        try {
          await map.style.removeStyleLayer(_routeLayerId);
        } catch (_) {}

        try {
          await map.style.removeStyleLayer(
            _routeOutlineLayerId,
          );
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

      // White outline underneath the route
      await map.style.addLayer(
        LineLayer(
          id: _routeOutlineLayerId,
          sourceId: _routeSourceId,
          lineJoin: LineJoin.ROUND,
          lineCap: LineCap.ROUND,
          lineColor: wayvoRouteOutline.value,
          lineWidth: 10,
          lineOpacity: 0.95,
        ),
      );

      // Emerald route
      await map.style.addLayer(
        LineLayer(
          id: _routeLayerId,
          sourceId: _routeSourceId,
          lineJoin: LineJoin.ROUND,
          lineCap: LineCap.ROUND,
          lineColor: _isNavigating
              ? wayvoRouteColor.value
              : wayvoGreen.value,
          lineWidth: 6,
          lineOpacity: 1,
        ),
      );

      _routeLayerReady = true;
    } catch (e) {
      debugPrint('Draw route error: $e');
      _showMessage(_t(
        'تعذر رسم الطريق',
        'Unable to draw route',
      ));
    }
  }

  // ===================================================
  // REDRAW ROUTE AFTER MAP STYLE CHANGE
  // ===================================================

  Future<void> _redrawCurrentRoute() async {
    if (_routeCoordinates.length < 2) return;

    final geoJson = jsonEncode({
      'type': 'Feature',
      'properties': <String, dynamic>{},
      'geometry': {
        'type': 'LineString',
        'coordinates': _routeCoordinates,
      },
    });

    await _drawRoute(geoJson);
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

      _showMessage(_t(
        'ابتعدت عن الطريق، جارٍ إعادة الحساب',
        'You left the route. Recalculating',
      ));

      _speak(_t(
        'أنت خارج المسار، جارٍ إعادة حساب الطريق',
        'You are off route. Recalculating.',
      ));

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
            _maneuverDistanceText = '';
          });

          _speak(next);
        }
      } else {
        if (mounted) {
          setState(() {
            _nextInstruction = _t(
              'وصلت إلى وجهتك',
              'You have arrived',
            );
            _isNavigating = false;
          });
        }

        _speak(_t(
          'وصلت إلى وجهتك',
          'You have arrived',
        ));
      }
    }
  }

  // ===================================================
  // NAVIGATION DISPLAY
  // ===================================================

  String _formatManeuverDistance(double meters) {
    if (meters >= 1000) {
      return '${(meters / 1000).toStringAsFixed(1)} كم';
    }

    return '${meters.round()} م';
  }

  String _getManeuverIcon() {
    final instruction = _nextInstruction.toLowerCase();

    if (instruction.contains('يسار') ||
        instruction.contains('left')) {
      return 'left';
    }

    if (instruction.contains('يمين') ||
        instruction.contains('right')) {
      return 'right';
    }

    if (instruction.contains('استدر') ||
        instruction.contains('دوران') ||
        instruction.contains('uturn')) {
      return 'uturn';
    }

    return 'straight';
  }

  void _updateNavigationDisplay() {
    if (!mounted) return;

    final minutes = int.tryParse(
          _durationText.replaceAll(
            RegExp(r'[^0-9]'),
            '',
          ),
        ) ??
        0;

    final arrival = DateTime.now().add(
      Duration(minutes: minutes),
    );

    setState(() {
      _arrivalTimeText =
          '${arrival.hour.toString().padLeft(2, '0')}:'
          '${arrival.minute.toString().padLeft(2, '0')}';

      if (_currentStepIndex < _routeSteps.length) {
        final step = _routeSteps[_currentStepIndex];

        _maneuverDistanceText = _formatManeuverDistance(
          (step['distance'] as num?)?.toDouble() ?? 0,
        );
      }
    });
  }
      // ===================================================
  // START NAVIGATION
  // ===================================================

  Future<void> _startNavigation() async {
    if (_destinationName.isEmpty) {
      _showMessage(_t(
        'ابحث عن وجهة أولاً',
        'Search for a destination first',
      ));
      return;
    }

    if (_routeCoordinates.isEmpty) {
      _showMessage(_t(
        'احسب الطريق أولاً',
        'Calculate the route first',
      ));
      return;
    }

    if (_currentPosition == null) {
      final success = await _checkGps();

      if (!success || _currentPosition == null) return;
    }

    if (!mounted) return;

    setState(() {
      _isNavigating = true;
      _statusMessage = _t(
        'بدأت الرحلة',
        'Navigation started',
      );
    });

    _updateNavigationDisplay();

    await _speak(
      _isArabic
          ? 'بدأت الملاحة إلى $_destinationName'
          : 'Navigation started to $_destinationName',
    );

    await _saveTrip();
  }

  // ===================================================
  // STOP NAVIGATION
  // ===================================================

  Future<void> _stopNavigation() async {
    if (!mounted) return;

    setState(() {
      _isNavigating = false;
      _statusMessage = _t(
        'تم إيقاف الملاحة',
        'Navigation stopped',
      );
      _nextInstruction = _t(
        'الملاحة متوقفة',
        'Navigation stopped',
      );
      _maneuverDistanceText = '';
    });

    await _speak(_t(
      'تم إيقاف الملاحة',
      'Navigation stopped',
    ));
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
      _is3D
          ? _t('وضع ثلاثي الأبعاد', '3D mode')
          : _t('وضع ثنائي الأبعاد', '2D mode'),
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
            return Map<String, dynamic>.from(
              jsonDecode(item),
            );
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

  // ===================================================
  // SHOW SAVED TRIPS
  // ===================================================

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
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    _t(
                      'الرحلات المحفوظة',
                      'Saved trips',
                    ),
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Expanded(
                  child: _savedTrips.isEmpty
                      ? Center(
                          child: Text(
                            _t(
                              'لا توجد رحلات محفوظة',
                              'No saved trips',
                            ),
                            style: const TextStyle(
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

                    setState(() {
                      _savedTrips.clear();
                    });

                    Navigator.pop(sheetContext);
                  },
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                  ),
                  label: Text(
                    _t(
                      'حذف سجل الرحلات',
                      'Delete trip history',
                    ),
                    style: const TextStyle(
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
  // SIDE MENU
  // ===================================================

  Widget _buildWayvoDrawer() {
    Widget menuItem({
      required IconData icon,
      required String title,
      required VoidCallback onTap,
      Color? iconColor,
    }) {
      return ListTile(
        leading: Icon(
          icon,
          color: iconColor ?? wayvoGreen,
        ),
        title: Text(
          title,
          style: const TextStyle(
            color: wayvoWhite,
            fontSize: 14,
          ),
        ),
        onTap: onTap,
      );
    }

    return Drawer(
      backgroundColor: wayvoDeep,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 22),
              decoration: const BoxDecoration(
                color: wayvoBackground,
                border: Border(
                  bottom: BorderSide(color: wayvoGreen),
                ),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.navigation_rounded,
                    color: wayvoGreen,
                    size: 42,
                  ),
                  SizedBox(height: 10),
                  Text(
                    'WAYVO',
                    style: TextStyle(
                      color: wayvoWhite,
                      fontWeight: FontWeight.w900,
                      fontSize: 25,
                      letterSpacing: 3,
                    ),
                  ),
                  Text(
                    'Navigation',
                    style: TextStyle(
                      color: wayvoMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            menuItem(
              icon: Icons.person_outline,
              title: _t('الملف الشخصي', 'Profile'),
              onTap: () {
                Navigator.pop(context);
                _showMessage(_t(
                  'سيتم تفعيل الملف الشخصي لاحقاً',
                  'Profile will be available later',
                ));
              },
            ),
            menuItem(
              icon: Icons.event_available,
              title: _t('خطط لمشوار قادم', 'Plan a future trip'),
              onTap: () {
                Navigator.pop(context);
                _searchController.clear();
              },
            ),
            menuItem(
              icon: Icons.history,
              title: _t('الرحلات المحفوظة', 'Saved trips'),
              onTap: () {
                Navigator.pop(context);
                _showSavedTrips();
              },
            ),
            menuItem(
              icon: Icons.inbox_outlined,
              title: _t('البريد الوارد', 'Inbox'),
              onTap: () {
                Navigator.pop(context);
                _showMessage(_t(
                  'لا توجد رسائل حالياً',
                  'No messages at the moment',
                ));
              },
            ),
            menuItem(
              icon: Icons.settings_outlined,
              title: _t('الإعدادات', 'Settings'),
              onTap: () {
                Navigator.pop(context);
                _openSettings();
              },
            ),
            menuItem(
              icon: Icons.help_outline,
              title: _t('المساعدة والاقتراحات', 'Help and feedback'),
              onTap: () {
                Navigator.pop(context);
                _showMessage(_t(
                  'سيتم إضافة مركز المساعدة لاحقاً',
                  'Help center will be added later',
                ));
              },
            ),
            const Spacer(),
            const Divider(color: wayvoGreen, height: 1),
            menuItem(
              icon: Icons.stop_circle_outlined,
              title: _t('إيقاف الملاحة', 'Stop navigation'),
              iconColor: Colors.redAccent,
              onTap: () async {
                Navigator.pop(context);
                await _stopNavigation();
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  // ===================================================
  // SETTINGS PAGE
  // ===================================================

  void _openSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: wayvoBackground,
          appBar: AppBar(
            backgroundColor: wayvoDeep,
            foregroundColor: wayvoWhite,
            title: Text(_t('الإعدادات', 'Settings')),
          ),
          body: StatefulBuilder(
            builder: (context, refreshSettings) {
              Widget settingTile({
                required IconData icon,
                required String title,
                required String subtitle,
                required Widget control,
              }) {
                return Container(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: wayvoDeep,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(
                      color: wayvoGreen.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(icon, color: wayvoGreen, size: 24),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                color: wayvoWhite,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              style: const TextStyle(
                                color: wayvoMuted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      control,
                    ],
                  ),
                );
              }

              return ListView(
                padding: const EdgeInsets.only(
                  top: 12,
                  bottom: 25,
                ),
                children: [
                  settingTile(
                    icon: Icons.language,
                    title: _t('لغة التطبيق', 'App language'),
                    subtitle: _isArabic ? 'العربية' : 'English',
                    control: DropdownButton<bool>(
                      value: _isArabic,
                      dropdownColor: wayvoDeep,
                      underline: const SizedBox(),
                      items: const [
                        DropdownMenuItem(
                          value: true,
                          child: Text(
                            'AR',
                            style: TextStyle(color: wayvoWhite),
                          ),
                        ),
                        DropdownMenuItem(
                          value: false,
                          child: Text(
                            'EN',
                            style: TextStyle(color: wayvoWhite),
                          ),
                        ),
                      ],
                      onChanged: (value) async {
                        if (value == null) return;

                        setState(() {
                          _isArabic = value;
                        });

                        refreshSettings(() {});
                        await _configureVoice();
                        await _saveAppSettings();
                      },
                    ),
                  ),
                  settingTile(
                    icon: Icons.dark_mode,
                    title: _t('المظهر الداكن', 'Dark appearance'),
                    subtitle: _t(
                      'تفعيل المظهر الداكن',
                      'Use dark appearance',
                    ),
                    control: Switch(
                      value: _darkTheme,
                      activeColor: wayvoGreen,
                      onChanged: (value) async {
                        setState(() {
                          _darkTheme = value;
                        });

                        refreshSettings(() {});
                        await _saveAppSettings();
                      },
                    ),
                  ),
                  settingTile(
                    icon: Icons.straighten,
                    title: _t('وحدات المسافة', 'Distance units'),
                    subtitle: _useKilometers
                        ? _t('كيلومتر', 'Kilometers')
                        : _t('ميل', 'Miles'),
                    control: Switch(
                      value: _useKilometers,
                      activeColor: wayvoGreen,
                      onChanged: (value) async {
                        setState(() {
                          _useKilometers = value;
                        });

                        refreshSettings(() {});
                        await _saveAppSettings();

                        if (_destinationName.isNotEmpty &&
                            _currentPosition != null) {
                          await _calculateRoute(
                            _destinationLongitude,
                            _destinationLatitude,
                          );
                        }
                      },
                    ),
                  ),
                  settingTile(
                    icon: Icons.record_voice_over,
                    title: _t('الإرشادات الصوتية', 'Voice guidance'),
                    subtitle: _t(
                      'تفضيل الإرشاد الصوتي أثناء الملاحة',
                      'Voice guidance preference',
                    ),
                    control: Switch(
                      value: _voiceEnabled,
                      activeColor: wayvoGreen,
                      onChanged: (value) async {
                        setState(() {
                          _voiceEnabled = value;
                        });

                        if (!value) {
                          await _tts.stop();
                        }

                        refreshSettings(() {});
                        await _saveAppSettings();
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                    ),
                    child: Text(
                      _t(
                        'إعدادات الملاحة والخريطة',
                        'Navigation and map',
                      ),
                      style: const TextStyle(
                        color: wayvoGreen,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  settingTile(
                    icon: Icons.map_outlined,
                    title: _t('الخريطة', 'Map'),
                    subtitle: _t(
                      'التحكم بالخريطة من الشاشة الرئيسية',
                      'Map controls are on the main screen',
                    ),
                    control: const Icon(
                      Icons.check_circle_outline,
                      color: wayvoGreen,
                    ),
                  ),
                  settingTile(
                    icon: Icons.navigation,
                    title: _t('الملاحة', 'Navigation'),
                    subtitle: _t(
                      'ابدأ الرحلة وأوقفها من الشاشة الرئيسية',
                      'Start and stop navigation from the map',
                    ),
                    control: const Icon(
                      Icons.check_circle_outline,
                      color: wayvoGreen,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                    ),
                    child: Text(
                      _t('حول التطبيق', 'About'),
                      style: const TextStyle(
                        color: wayvoGreen,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  settingTile(
                    icon: Icons.info_outline,
                    title: 'WAYVO',
                    subtitle: _t(
                      'تطبيق الملاحة والخرائط',
                      'Navigation and maps application',
                    ),
                    control: const Text(
                      '1.0',
                      style: TextStyle(color: wayvoMuted),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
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
  // ROUND MAP BUTTON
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
          width: 46,
          height: 46,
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
  // SPEED CIRCLE
  // ===================================================

  Widget _speedCard() {
    return Container(
      width: 76,
      height: 76,
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.97),
        shape: BoxShape.circle,
        border: Border.all(
          color: wayvoGreen,
          width: 2,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            _speedKmh.toStringAsFixed(0),
            style: const TextStyle(
              color: wayvoWhite,
              fontSize: 25,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            _t('كم/س', 'km/h'),
            style: const TextStyle(
              color: wayvoGreen,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  // ===================================================
  // QUICK PLACE BUTTON
  // ===================================================

  Widget _quickPlaceButton(
    IconData icon,
    String title,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: wayvoBackground,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: wayvoGreen,
              size: 19,
            ),
            const SizedBox(height: 4),
            Text(
              title,
              maxLines: 1,
              style: const TextStyle(
                color: wayvoWhite,
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===================================================
  // QUICK DESTINATION INPUT
  // ===================================================

  Future<void> _askForPlace(String placeName) async {
    final controller = TextEditingController();

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: wayvoDeep,
          title: Text(
            _t('عنوان $placeName', '$placeName address'),
            style: const TextStyle(color: wayvoWhite),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            style: const TextStyle(color: wayvoWhite),
            decoration: InputDecoration(
              hintText: _t(
                'اكتب اسم المنطقة أو العنوان',
                'Enter area or address',
              ),
              hintStyle: const TextStyle(color: wayvoMuted),
              enabledBorder: const UnderlineInputBorder(
                borderSide: BorderSide(color: wayvoGreen),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                _t('إلغاء', 'Cancel'),
                style: const TextStyle(color: wayvoMuted),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(
                  dialogContext,
                  controller.text.trim(),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: wayvoGreen,
                foregroundColor: wayvoDeep,
              ),
              child: Text(_t('بحث', 'Search')),
            ),
          ],
        );
      },
    );

    controller.dispose();

    if (result == null || result.isEmpty || !mounted) return;

    _searchController.text = result;
    await _searchDestination();
  }

  // ===================================================
  // NAVIGATION MANEUVER PANEL
  // ===================================================

  Widget _buildNavigationTopPanel() {
    final icon = _getManeuverIcon();

    IconData maneuverIcon;

    switch (icon) {
      case 'left':
        maneuverIcon = Icons.turn_left;
        break;
      case 'right':
        maneuverIcon = Icons.turn_right;
        break;
      case 'uturn':
        maneuverIcon = Icons.u_turn_left;
        break;
      default:
        maneuverIcon = Icons.straight;
    }

    return SafeArea(
      bottom: false,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(18, 15, 18, 14),
        color: const Color(0xFF101114),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _t('تعليمات الطريق', 'Navigation instruction'),
              style: const TextStyle(
                color: Color(0xFFFFD54F),
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  maneuverIcon,
                  color: Colors.white,
                  size: 68,
                ),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _maneuverDistanceText.isEmpty
                            ? _distanceText
                            : _maneuverDistanceText,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 34,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _nextInstruction,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(color: Colors.white24, height: 1),
            Row(
              children: [
                const Icon(
                  Icons.navigation,
                  color: Colors.white70,
                  size: 23,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    _destinationName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _stopNavigation,
                  icon: const Icon(
                    Icons.close,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ===================================================
  // NAVIGATION BOTTOM PANEL
  // ===================================================

  Widget _navigationBottomValue(
    String value,
    String title,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          value,
          style: const TextStyle(
            color: Color(0xFF17191C),
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          title,
          style: const TextStyle(
            color: Colors.black54,
            fontSize: 11,
          ),
        ),
      ],
    );
  }

  Widget _buildNavigationBottomPanel() {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(22),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 45,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.black26,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _arrivalTimeText,
                        style: const TextStyle(
                          color: Color(0xFF15171A),
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        _t(
                          'وقت الوصول المتوقع',
                          'Estimated arrival',
                        ),
                        style: const TextStyle(
                          color: Colors.black54,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                _navigationBottomValue(
                  _durationText,
                  _t('المدة', 'Duration'),
                ),
                const SizedBox(width: 20),
                _navigationBottomValue(
                  _distanceText,
                  _t('المسافة', 'Distance'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFF0F2F4),
                    foregroundColor: Colors.black87,
                  ),
                  onPressed: _stopNavigation,
                  icon: const Icon(Icons.close),
                ),
                const Spacer(),
                IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFF0F2F4),
                    foregroundColor: Colors.black87,
                  ),
                  onPressed: _toggle3D,
                  icon: const Icon(Icons.threed_rotation),
                ),
                IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFF0F2F4),
                    foregroundColor: Colors.black87,
                  ),
                  onPressed: () async {
                    setState(() {
                      _voiceEnabled = !_voiceEnabled;
                    });

                    if (!_voiceEnabled) {
                      await _tts.stop();
                    }

                    await _saveAppSettings();
                  },
                  icon: Icon(
                    _voiceEnabled
                        ? Icons.volume_up
                        : Icons.volume_off,
                  ),
                ),
              ],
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
    final screenHeight = MediaQuery.of(context).size.height;

    return Scaffold(
      backgroundColor: wayvoBackground,
      drawer: _isNavigating ? null : _buildWayvoDrawer(),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: _buildMap(),
          ),

          // HOME TOP BAR
          if (!_isNavigating)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  12,
                  8,
                  12,
                  0,
                ),
                child: Row(
                  children: [
                    Builder(
                      builder: (context) => Material(
                        color: wayvoDeep.withValues(alpha: 0.96),
                        shape: const CircleBorder(
                          side: BorderSide(color: wayvoGreen),
                        ),
                        child: IconButton(
                          tooltip: _t('القائمة', 'Menu'),
                          onPressed: () {
                            Scaffold.of(context).openDrawer();
                          },
                          icon: const Icon(
                            Icons.menu,
                            color: wayvoWhite,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Material(
                      color: wayvoDeep.withValues(alpha: 0.96),
                      shape: const CircleBorder(
                        side: BorderSide(color: wayvoGreen),
                      ),
                      child: IconButton(
                        tooltip: _t('الإعدادات', 'Settings'),
                        onPressed: _openSettings,
                        icon: const Icon(
                          Icons.settings_outlined,
                          color: wayvoWhite,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // HOME COMPASS
          if (!_isNavigating)
            Positioned(
              left: 12,
              top: MediaQuery.of(context).padding.top + 65,
              child: Material(
                color: wayvoDeep.withValues(alpha: 0.96),
                shape: const CircleBorder(
                  side: BorderSide(color: wayvoGreen),
                ),
                child: const SizedBox(
                  width: 43,
                  height: 43,
                  child: Icon(
                    Icons.explore,
                    color: wayvoGreen,
                    size: 24,
                  ),
                ),
              ),
            ),

          // HOME MAP CONTROLS
          if (!_isNavigating)
            Positioned(
              right: 12,
              top: screenHeight * 0.35,
              child: Column(
                children: [
                  _roundButton(
                    icon: _is3D
                        ? Icons.view_in_ar
                        : Icons.threed_rotation,
                    tooltip: '2D / 3D',
                    onTap: _toggle3D,
                  ),
                  _roundButton(
                    icon: _voiceEnabled
                        ? Icons.volume_up
                        : Icons.volume_off,
                    tooltip: _t('الصوت', 'Voice'),
                    onTap: () async {
                      setState(() {
                        _voiceEnabled = !_voiceEnabled;
                      });

                      if (!_voiceEnabled) {
                        await _tts.stop();
                      }

                      await _saveAppSettings();
                    },
                  ),
                ],
              ),
            ),

          // HOME LOCATION BUTTON
          if (!_isNavigating)
            Positioned(
              left: 12,
              bottom: 215,
              child: _roundButton(
                icon: Icons.my_location,
                tooltip: _t('موقعي الحالي', 'My location'),
                onTap: () async {
                  final success = await _checkGps();

                  if (!success || !mounted) return;

                  await _enableLocationPuck();
                  await _moveToCurrentLocation();

                  _showMessage(_t(
                    'تم تحديد موقعك الحالي',
                    'Current location found',
                  ));
                },
              ),
            ),

          // HOME SEARCH PANEL
          if (!_isNavigating)
            Positioned.fill(
              child: DraggableScrollableSheet(
                initialChildSize: 0.29,
                minChildSize: 0.16,
                maxChildSize: 0.58,
                snap: true,
                snapSizes: const [0.29, 0.58],
                builder: (context, scrollController) {
                  return Container(
                    decoration: BoxDecoration(
                      color: wayvoDeep.withValues(alpha: 0.98),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                      border: Border.all(
                        color: wayvoGreen.withValues(alpha: 0.8),
                      ),
                    ),
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(
                        13,
                        9,
                        13,
                        18,
                      ),
                      children: [
                        Center(
                          child: Container(
                            width: 42,
                            height: 4,
                            decoration: BoxDecoration(
                              color: wayvoMuted,
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // SEARCH
                        Row(
                          children: [
                            const Icon(
                              Icons.search,
                              color: wayvoGreen,
                              size: 25,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: TextField(
                                controller: _searchController,
                                textDirection: _isArabic
                                    ? TextDirection.rtl
                                    : TextDirection.ltr,
                                textAlign: _isArabic
                                    ? TextAlign.right
                                    : TextAlign.left,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (_) {
                                  _searchDestination();
                                },
                                style: const TextStyle(
                                  color: wayvoWhite,
                                  fontSize: 14,
                                ),
                                decoration: InputDecoration(
                                  hintText: _t(
                                    'إلى أين تريد الذهاب؟',
                                    'Where do you want to go?',
                                  ),
                                  hintStyle: const TextStyle(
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
                                width: 20,
                                height: 20,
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

                        const Divider(color: wayvoGreen),

                        if (_destinationName.isNotEmpty) ...[
                          Row(
                            children: [
                              const Icon(
                                Icons.location_on,
                                color: wayvoGreen,
                                size: 20,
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
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],

                        const SizedBox(height: 10),

                        // QUICK DESTINATIONS
                        Row(
                          children: [
                            Expanded(
                              child: _quickPlaceButton(
                                Icons.people_alt_outlined,
                                _t('العائلة', 'Family'),
                                () => _askForPlace(
                                  _t('العائلة', 'Family'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: _quickPlaceButton(
                                Icons.home_outlined,
                                _t('المنزل', 'Home'),
                                () => _askForPlace(
                                  _t('المنزل', 'Home'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: _quickPlaceButton(
                                Icons.person_pin_circle_outlined,
                                _t('صديق', 'Friend'),
                                () => _askForPlace(
                                  _t('صديق', 'Friend'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: _quickPlaceButton(
                                Icons.more_horiz,
                                _t('المزيد', 'More'),
                                _showSavedTrips,
                              ),
                            ),
                          ],
                        ),

                        if (_destinationName.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            height: 45,
                            child: ElevatedButton.icon(
                              onPressed: _startNavigation,
                              icon: const Icon(
                                Icons.navigation,
                                color: wayvoDeep,
                              ),
                              label: Text(
                                _t('ابدأ الملاحة', 'Start navigation'),
                                style: const TextStyle(
                                  color: wayvoDeep,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: wayvoGreen,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(13),
                                ),
                              ),
                            ),
                          ),
                        ],

                        const SizedBox(height: 8),

                        Text(
                          _statusMessage,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: wayvoMuted,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

          // NAVIGATION MODE
          if (_isNavigating) ...[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _buildNavigationTopPanel(),
            ),

            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _buildNavigationBottomPanel(),
            ),

            Positioned(
              right: 12,
              top: MediaQuery.of(context).padding.top + 180,
              child: Material(
                color: Colors.white,
                shape: const CircleBorder(),
                elevation: 4,
                child: IconButton(
                  onPressed: _moveToCurrentLocation,
                  icon: const Icon(
                    Icons.my_location,
                    color: Color(0xFF202124),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
