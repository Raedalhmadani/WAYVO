
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const String mapboxAccessToken =
    'PUT_YOUR_MAPBOX_PUBLIC_TOKEN_HERE';

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoBackground = Color(0xFF071B16);
const Color wayvoCard = Color(0xFF102B23);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MapboxOptions.setAccessToken(mapboxAccessToken);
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
        brightness: Brightness.dark,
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

class _NavigationPageState extends State<NavigationPage> {
  MapboxMap? _map;

  final TextEditingController _searchController =
      TextEditingController();

  final FlutterTts _tts = FlutterTts();

  geo.Position? _currentPosition;

  StreamSubscription<geo.Position>? _positionSubscription;

  bool _mapReady = false;
  bool _loading = false;
  bool _is3D = false;
  bool _following = true;
  bool _navigationActive = false;
  bool _voiceEnabled = true;
  bool _arabicVoice = true;
  bool _rerouting = false;

  String? _destinationName;
  String? _error;

  String _nextInstruction = 'ابدأ البحث عن وجهتك';
  String _trafficLabel = 'بيانات المرور غير متاحة بعد';

  double _speedKmh = 0;
  double? _distanceKm;
  double? _durationMinutes;
  DateTime? _arrivalTime;

  double _lastBearing = 0;
  double _nextManeuverMeters = 0;

  List<Map<String, dynamic>> _searchResults = [];
  List<Map<String, dynamic>> _routes = [];
  List<Map<String, dynamic>> _routeSteps = [];

  int _selectedRouteIndex = 0;
  int _currentStepIndex = 0;
  int _offRouteCount = 0;

  DateTime _lastReroute =
      DateTime.fromMillisecondsSinceEpoch(0);

  final Set<String> _spokenThresholds = {};

  List<double>? _destinationCoordinates;

  static const String _routeSourceId =
      'wayvo-route-source';

  static const String _routeLayerId =
      'wayvo-route-layer';

  int _routeRequestId = 0;

  Future<void> _routeStyleQueue = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _initTts();
  }

  Future<void> _initTts() async {
    try {
      await _tts.setSpeechRate(0.48);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
      await _tts.setLanguage('ar');
      await _tts.awaitSpeakCompletion(false);
    } catch (e) {
      debugPrint('TTS initialization error: $e');
    }
  }

  @override
  void dispose() {
    _positionSubscription?.cancel();
    _searchController.dispose();
    _tts.stop();
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: wayvoCard,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _speak(
    String arabic,
    String english,
  ) async {
    if (!_voiceEnabled) return;

    try {
      await _tts.stop();

      await _tts.setLanguage(
        _arabicVoice ? 'ar' : 'en-US',
      );

      await _tts.speak(
        _arabicVoice ? arabic : english,
      );
    } catch (e) {
      debugPrint('Voice error: $e');
    }
  }

  void _onMapCreated(MapboxMap map) {
    _map = map;
  }

  // MAP INITIALIZATION

  Future<void> _onStyleLoaded(
    StyleLoadedEventData event,
  ) async {
    if (_map == null) return;

    try {
      await _map!.location.updateSettings(
        LocationComponentSettings(
          enabled: true,
          pulsingEnabled: true,
          puckBearingEnabled: true,
          puckBearing: PuckBearing.COURSE,
        ),
      );

      if (!mounted) return;

      setState(() {
        _mapReady = true;
        _error = null;
      });

      await _startGPS();
    } catch (e) {
      debugPrint('Map initialization error: $e');

      if (!mounted) return;

      setState(() {
        _mapReady = true;
        _error = 'تعذر تفعيل الموقع على الخريطة';
      });

      _message('تعذر تهيئة الخريطة أو الموقع');
    }
  }

  // GPS AND PERMISSIONS

  Future<bool> _checkLocationPermission() async {
    final serviceEnabled =
        await geo.Geolocator.isLocationServiceEnabled();

    if (!serviceEnabled) {
      _message('يرجى تشغيل خدمة الموقع GPS');
      await geo.Geolocator.openLocationSettings();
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
      _message('يجب السماح للتطبيق باستخدام الموقع');

      if (permission == geo.LocationPermission.deniedForever) {
        await geo.Geolocator.openAppSettings();
      }

      return false;
    }

    return true;
  }

  Future<void> _startGPS() async {
    try {
      if (!await _checkLocationPermission()) return;

      final position =
          await geo.Geolocator.getCurrentPosition(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.bestForNavigation,
        ),
      );

      if (!mounted) return;

      _currentPosition = position;
      _updateSpeed(position);

      if (position.heading.isFinite &&
          position.heading >= 0) {
        _lastBearing = position.heading;
      }

      await _moveCamera(
        position.longitude,
        position.latitude,
        _navigationActive ? 17 : 16,
        bearing: _navigationActive ? _lastBearing : null,
      );

      await _positionSubscription?.cancel();

      _positionSubscription =
          geo.Geolocator.getPositionStream(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.bestForNavigation,
          distanceFilter: 3,
        ),
      ).listen(
        (p) => _handlePosition(p),
        onError: (e) {
          debugPrint('GPS stream error: $e');
        },
      );
    } catch (e) {
      debugPrint('GPS error: $e');
      _message('تعذر تحديد موقعك الحالي');
    }
  }

  // SPEED MONITOR

  void _updateSpeed(geo.Position position) {
    final raw = position.speed * 3.6;

    final valid =
        raw.isFinite && raw >= 0 ? raw : 0.0;

    _speedKmh = valid < 2 ? 0 : valid;
  }

  // LIVE GPS POSITION

  Future<void> _handlePosition(
    geo.Position position,
  ) async {
    if (!mounted) return;

    _currentPosition = position;
    _updateSpeed(position);

    if (position.speed >= 1.0 &&
        position.heading.isFinite &&
        position.heading >= 0) {
      _lastBearing = position.heading;
    }

    if (mounted) {
      setState(() {});
    }

    if (_following) {
      _moveCamera(
        position.longitude,
        position.latitude,
        _navigationActive ? 17 : 16,
        animate: false,
        bearing: _navigationActive ? _lastBearing : null,
      );
    }

    if (_navigationActive && _routeSteps.isNotEmpty) {
      await _updateManeuverProgress(position);
      await _checkOffRoute(position);
    }
  }

  Future<void> _goToMyLocation() async {
    if (_currentPosition == null) {
      await _startGPS();
      return;
    }

    setState(() {
      _following = true;
    });

    await _moveCamera(
      _currentPosition!.longitude,
      _currentPosition!.latitude,
      17,
      bearing: _navigationActive ? _lastBearing : null,
    );
  }

  // MAP CAMERA

  Future<void> _moveCamera(
    double longitude,
    double latitude,
    double zoom, {
    bool animate = true,
    double? bearing,
  }) async {
    if (_map == null) return;

    final options = CameraOptions(
      center: Point(
        coordinates: Position(longitude, latitude),
      ),
      zoom: zoom,
      pitch: _navigationActive || _is3D ? 55 : 0,
      bearing: bearing,
    );

    try {
      if (animate) {
        await _map!.flyTo(
          options,
          MapAnimationOptions(duration: 900),
        );
      } else {
        await _map!.setCamera(options);
      }
    } catch (e) {
      debugPrint('Camera error: $e');
    }
  }

  // 3D MAP

  Future<void> _change3D() async {
    if (_map == null) return;

    setState(() {
      _is3D = !_is3D;
    });

    try {
      final camera = await _map!.getCameraState();

      await _map!.flyTo(
        CameraOptions(
          center: camera.center,
          zoom: camera.zoom,
          pitch: _navigationActive
              ? 55
              : (_is3D ? 55 : 0),
          bearing: _navigationActive
              ? _lastBearing
              : camera.bearing,
        ),
        MapAnimationOptions(duration: 800),
      );
    } catch (e) {
      debugPrint('3D camera error: $e');
    }
  }

  // SEARCH HELPERS

  bool _containsArabic(String value) {
    return RegExp(r'[\u0600-\u06FF]').hasMatch(value);
  }

  String _featureKey(Map<String, dynamic> item) {
    final id = item['id']?.toString();

    if (id != null && id.isNotEmpty) {
      return id;
    }

    final coordinates =
        item['geometry']?['coordinates'];

    if (coordinates is List && coordinates.length >= 2) {
      return '${coordinates[0]}_${coordinates[1]}';
    }

    return item['place_name']?.toString() ??
        jsonEncode(item);
  }

  // MAPBOX SEARCH REQUEST

  Future<List<Map<String, dynamic>>> _requestPlaces(
    String query, {
    required String language,
  }) async {
    final params = <String, String>{
      'access_token': mapboxAccessToken,
      'limit': '10',
      'language': language,
      'country': 'IQ',
      'types':
          'country,region,district,place,locality,neighborhood,address,poi',
      'autocomplete': 'true',
      'fuzzyMatch': 'true',
    };

    final position = _currentPosition;

    if (position != null) {
      params['proximity'] =
          '${position.longitude},${position.latitude}';
    }

    final uri = Uri.https(
      'api.mapbox.com',
      '/geocoding/v5/mapbox.places/$query.json',
      params,
    );

    final response = await http.get(uri).timeout(
      const Duration(seconds: 20),
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Search HTTP ${response.statusCode}: ${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);
    final features = decoded['features'];

    if (features is! List) return [];

    final output = <Map<String, dynamic>>[];

    for (final feature in features) {
      if (feature is Map<String, dynamic> &&
          feature['geometry']?['coordinates'] is List) {
        output.add(feature);
      }
    }

    return output;
  }

  // SEARCH WITH LANGUAGE FALLBACK

  Future<List<Map<String, dynamic>>> _searchPlaces(
    String query,
  ) async {
    final found = <String, Map<String, dynamic>>{};

    final primary = await _requestPlaces(
      query,
      language: 'ar,en',
    );

    for (final item in primary) {
      found[_featureKey(item)] = item;
    }

    if (found.isEmpty) {
      final english = await _requestPlaces(
        query,
        language: 'en',
      );

      for (final item in english) {
        found[_featureKey(item)] = item;
      }
    }

    if (found.isEmpty && !_containsArabic(query)) {
      final qualified = await _requestPlaces(
        '$query Iraq',
        language: 'en',
      );

      for (final item in qualified) {
        found[_featureKey(item)] = item;
      }
    }

    return found.values.toList();
  }

  // SEARCH DESTINATION

  Future<void> _searchDestination() async {
    final query = _searchController.text.trim();

    if (query.isEmpty) {
      _message('اكتب اسم الوجهة أولاً');
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _loading = true;
      _error = null;
      _searchResults = [];
    });

    try {
      final results = await _searchPlaces(query);

      if (!mounted) return;

      if (results.isEmpty) {
        _message(
          'لم يتم العثور على الوجهة. جرّب اسماً آخر',
        );
        return;
      }

      setState(() {
        _searchResults = results;
      });

      _showSearchResults();
    } on TimeoutException {
      _message('انتهت مهلة البحث. تحقق من الإنترنت');
    } catch (e) {
      debugPrint('Search error: $e');

      _message('حدث خطأ أثناء البحث');
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  // SEARCH RESULT TITLES

  String _resultTitle(Map<String, dynamic> item) {
    return item['text']?.toString() ??
        item['place_name']?.toString() ??
        'مكان غير معروف';
  }

  String _resultSubtitle(Map<String, dynamic> item) {
    return item['place_name']?.toString() ??
        'اضغط لاختيار هذا الموقع';
  }

  // SHOW SEARCH RESULTS

  void _showSearchResults() {
    if (!mounted || _searchResults.isEmpty) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: 430,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Text(
                    'اختر وجهتك',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),

                Expanded(
                  child: ListView.builder(
                    itemCount: _searchResults.length,
                    itemBuilder: (_, index) {
                      final item = _searchResults[index];

                      return ListTile(
                        leading: const Icon(
                          Icons.location_on,
                          color: wayvoGreen,
                        ),

                        title: Text(
                          _resultTitle(item),
                        ),

                        subtitle: Text(
                          _resultSubtitle(item),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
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

  // ROUTE STYLE MANAGEMENT

  Future<void> _removeRouteFromStyle() async {
    if (_map == null || !_mapReady) return;

    final style = _map!.style;

    if (await style.styleLayerExists(_routeLayerId)) {
      await style.removeStyleLayer(_routeLayerId);
    }

    if (await style.styleSourceExists(_routeSourceId)) {
      await style.removeStyleSource(_routeSourceId);
    }
  }

  Future<void> _removeRoute() {
    final operation = _routeStyleQueue.then((_) async {
      await _removeRouteFromStyle();
    });

    _routeStyleQueue = operation.catchError((Object e) {
      debugPrint('Route removal error: $e');
    });

    return operation;
  }

  // DRAW ROUTE ON MAP

  Future<void> _drawRoute(
    Map<String, dynamic> geometry, {
    required int requestId,
  }) {
    final operation = _routeStyleQueue.then((_) async {
      if (_map == null ||
          !_mapReady ||
          requestId != _routeRequestId) {
        return;
      }

      await _removeRouteFromStyle();

      if (requestId != _routeRequestId) return;

      final geoJson = jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'properties': {},
            'geometry': geometry,
          }
        ],
      });

      await _map!.style.addSource(
        GeoJsonSource(
          id: _routeSourceId,
          data: geoJson,
        ),
      );

      if (requestId != _routeRequestId) {
        await _removeRouteFromStyle();
        return;
      }

      await _map!.style.addLayer(
        LineLayer(
          id: _routeLayerId,
          sourceId: _routeSourceId,
          lineColor: wayvoGreen.toARGB32(),
          lineWidth: 7,
          lineOpacity: 0.95,
          lineCap: LineCap.ROUND,
          lineJoin: LineJoin.ROUND,
        ),
      );
    });

    _routeStyleQueue = operation.catchError((Object e) {
      debugPrint('Route drawing error: $e');
    });

    return operation;
  }

  // DESTINATION SELECTION

  Future<void> _selectDestination(
    Map<String, dynamic> place,
  ) async {
    final coords = place['geometry']?['coordinates'];

    if (coords is! List || coords.length < 2) {
      _message('إحداثيات الوجهة غير صالحة');
      return;
    }

    final requestId = ++_routeRequestId;

    await _removeRoute();

    if (!mounted || requestId != _routeRequestId) return;

    setState(() {
      _loading = true;
      _distanceKm = null;
      _durationMinutes = null;
      _arrivalTime = null;
      _navigationActive = false;

      _destinationName =
          place['place_name']?.toString() ??
          _resultTitle(place);

      _destinationCoordinates = [
        (coords[0] as num).toDouble(),
        (coords[1] as num).toDouble(),
      ];

      _routes = [];
      _routeSteps = [];
    });

    _following = false;

    try {
      if (_currentPosition == null) {
        await _startGPS();
      }

      if (!mounted || requestId != _routeRequestId) return;

      if (_currentPosition == null) {
        _message('تعذر تحديد موقع الانطلاق');
        return;
      }

      await _fetchRoutes(
        _currentPosition!.longitude,
        _currentPosition!.latitude,
        _destinationCoordinates![0],
        _destinationCoordinates![1],
        requestId: requestId,
      );
    } catch (e) {
      debugPrint('Route selection error: $e');
      _message('تعذر حساب الطريق. تحقق من الإنترنت');
    } finally {
      if (mounted && requestId == _routeRequestId) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  // MAPBOX DIRECTIONS REQUEST

  Future<List<Map<String, dynamic>>> _requestRoutes(
    double startLon,
    double startLat,
    double endLon,
    double endLat,
  ) async {
    final coordinates =
        '$startLon,$startLat;$endLon,$endLat';

    final uri = Uri.https(
      'api.mapbox.com',
      '/directions/v5/mapbox/driving-traffic/$coordinates',
      {
        'access_token': mapboxAccessToken,
        'geometries': 'geojson',
        'overview': 'full',
        'steps': 'true',
        'voice_instructions': 'true',
        'banner_instructions': 'true',
        'alternatives': 'true',
        'annotations': 'congestion,duration,distance',
      },
    );

    final response = await http.get(uri).timeout(
      const Duration(seconds: 30),
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Directions HTTP ${response.statusCode}: ${response.body}',
      );
    }

    final data = jsonDecode(response.body);
    final routes = data['routes'];

    if (routes is! List || routes.isEmpty) {
      throw Exception('No route returned by Mapbox');
    }

    return routes
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  // FETCH ROUTES

  Future<void> _fetchRoutes(
    double startLon,
    double startLat,
    double endLon,
    double endLat, {
    required int requestId,
  }) async {
    final routes = await _requestRoutes(
      startLon,
      startLat,
      endLon,
      endLat,
    );

    if (!mounted || requestId != _routeRequestId) return;

    _routes = routes;
    _selectedRouteIndex = 0;

    await _applyRoute(
      0,
      requestId: requestId,
    );
  }

  // APPLY SELECTED ROUTE

  Future<void> _applyRoute(
    int index, {
    required int requestId,
  }) async {
    if (index < 0 || index >= _routes.length) return;

    final route = _routes[index];

    final geometry =
        Map<String, dynamic>.from(route['geometry'] as Map);

    final distance =
        (route['distance'] as num).toDouble();

    final duration =
        (route['duration'] as num).toDouble();

    await _drawRoute(
      geometry,
      requestId: requestId,
    );

    if (!mounted || requestId != _routeRequestId) return;

    final legs = route['legs'] as List? ?? [];

    final firstLeg =
        legs.isNotEmpty ? legs.first as Map : {};

    final steps = firstLeg['steps'] as List? ?? [];

    _routeSteps = steps
        .whereType<Map>()
        .map((s) => Map<String, dynamic>.from(s))
        .toList();

    _selectedRouteIndex = index;
    _currentStepIndex = 0;
    _spokenThresholds.clear();
    _offRouteCount = 0;

    _updateTrafficLabel(route);

    setState(() {
      _distanceKm = distance / 1000;
      _durationMinutes = duration / 60;

      _arrivalTime = DateTime.now().add(
        Duration(seconds: duration.round()),
      );

      _nextInstruction = 'المسار جاهز، اضغط ابدأ الملاحة';
      _nextManeuverMeters = 0;
    });

    final dest = _destinationCoordinates;

    if (_navigationActive && _currentPosition != null) {
      await _moveCamera(
        _currentPosition!.longitude,
        _currentPosition!.latitude,
        17,
        bearing: _lastBearing,
      );
    } else if (dest != null) {
      await _moveCamera(dest[0], dest[1], 14);
    }

    await _saveTrip(_destinationName ?? 'وجهة');

    if (mounted) {
      _message(
        index == 0
            ? 'تم حساب المسار'
            : 'تم اختيار الطريق البديل',
      );
    }
  }

  // TRAFFIC INFORMATION

  void _updateTrafficLabel(Map<String, dynamic> route) {
    try {
      final legs = route['legs'] as List? ?? [];

      final leg =
          legs.isNotEmpty ? legs.first as Map : {};

      final annotation = leg['annotation'] as Map?;

      final congestion =
          annotation?['congestion'] as List?;

      if (congestion == null || congestion.isEmpty) {
        _trafficLabel =
            'بيانات الازدحام غير متوفرة في هذه المنطقة';
        return;
      }

      final values = congestion
          .where((v) => v != null)
          .map((v) => v.toString())
          .toList();

      if (values.isEmpty) {
        _trafficLabel = 'بيانات الازدحام غير متوفرة';
      } else {
        final heavy = values
            .where((v) => v == 'heavy' || v == 'severe')
            .length;

        final moderate =
            values.where((v) => v == 'moderate').length;

        if (heavy > values.length * 0.25) {
          _trafficLabel =
              'ازدحام مرتفع على أجزاء من الطريق';
        } else if (moderate > values.length * 0.25) {
          _trafficLabel =
              'ازدحام متوسط على أجزاء من الطريق';
        } else {
          _trafficLabel =
              'حركة المرور خفيفة حسب البيانات المتاحة';
        }
      }
    } catch (e) {
      _trafficLabel = 'بيانات الازدحام غير متوفرة';
    }
  }

  // START NAVIGATION

  Future<void> _startNavigation() async {
    if (_routes.isEmpty || _currentPosition == null) {
      _message('حدد وجهة أولاً واحسب المسار');
      return;
    }

    if (_routeSteps.isEmpty) {
      _message('تعليمات الطريق غير متوفرة');
      return;
    }

    setState(() {
      _navigationActive = true;
      _currentStepIndex = 0;
      _spokenThresholds.clear();
    });

    _following = true;

    await _speak(
      _isArabic
          ? 'بدأت الملاحة. اتبع الطريق المحدد.'
          : 'Navigation started. Follow the route.',
    );

    if (!mounted) return;

    await _moveCamera(
      _currentPosition!.longitude,
      _currentPosition!.latitude,
      17,
      bearing: _lastBearing,
    );

    _updateNavigationInstruction();
  }

  // STOP NAVIGATION

  Future<void> _stopNavigation() async {
    await _tts.stop();

    if (!mounted) return;

    setState(() {
      _navigationActive = false;
      _nextInstruction = 'الملاحة متوقفة';
      _nextManeuverMeters = 0;
    });

    _following = false;

    _message('تم إيقاف الملاحة');
  }

  // GET CURRENT STEP

  Map<String, dynamic>? get _currentStep {
    if (_currentStepIndex < 0 ||
        _currentStepIndex >= _routeSteps.length) {
      return null;
    }

    return _routeSteps[_currentStepIndex];
  }

  // GET MANEUVER INSTRUCTION

  String _getManeuverInstruction(
    Map<String, dynamic> step,
  ) {
    final maneuver =
        step['maneuver'] as Map<String, dynamic>? ?? {};

    final type = maneuver['type']?.toString() ?? '';
    final modifier =
        maneuver['modifier']?.toString() ?? '';

    if (!_isArabic) {
      final name = maneuver['instruction']?.toString();

      if (name != null && name.isNotEmpty) {
        return name;
      }

      return '$type $modifier';
    }

    if (type == 'arrive') {
      return 'لقد وصلت إلى وجهتك';
    }

    if (type == 'depart') {
      return 'انطلق إلى الأمام';
    }

    if (type == 'roundabout' ||
        type == 'rotary') {
      return 'ادخل الدوار واتبع المخرج المحدد';
    }

    if (modifier.contains('uturn')) {
      return 'استدر للخلف';
    }

    if (modifier.contains('left')) {
      return 'انعطف إلى اليسار';
    }

    if (modifier.contains('right')) {
      return 'انعطف إلى اليمين';
    }

    if (modifier.contains('straight')) {
      return 'استمر إلى الأمام';
    }

    if (modifier.contains('slight')) {
      return 'اتجه قليلاً إلى $modifier';
    }

    return 'استمر باتباع الطريق';
  }

  // DISTANCE TO NEXT MANEUVER

  double _distanceToNextManeuver() {
    final position = _currentPosition;
    final step = _currentStep;

    if (position == null || step == null) {
      return 0;
    }

    final maneuver =
        step['maneuver'] as Map<String, dynamic>? ?? {};

    final location = maneuver['location'] as List?;

    if (location == null || location.length < 2) {
      return 0;
    }

    final targetLon = (location[0] as num).toDouble();
    final targetLat = (location[1] as num).toDouble();

    return geo.Geolocator.distanceBetween(
      position.latitude,
      position.longitude,
      targetLat,
      targetLon,
    );
  }

  // FORMAT DISTANCE

  String _formatNavigationDistance(double meters) {
    if (meters >= 1000) {
      return '${(meters / 1000).toStringAsFixed(1)} كم';
    }

    return '${meters.round()} متر';
  }

  // UPDATE NAVIGATION INSTRUCTION

  Future<void> _updateNavigationInstruction() async {
    if (!_navigationActive || _currentStep == null) {
      return;
    }

    final distance = _distanceToNextManeuver();

    final instruction =
        _getManeuverInstruction(_currentStep!);

    if (!mounted) return;

    setState(() {
      _nextInstruction = instruction;
      _nextManeuverMeters = distance;
    });

    // Announce at 500 meters.
    if (distance <= 500 &&
        distance > 150 &&
        !_spokenThresholds.contains(500)) {
      _spokenThresholds.add(500);

      await _speak(
        _isArabic
            ? 'بعد 500 متر، $instruction'
            : 'In 500 meters, $instruction',
      );
    }

    // Announce at 150 meters.
    if (distance <= 150 &&
        distance > 45 &&
        !_spokenThresholds.contains(150)) {
      _spokenThresholds.add(150);

      await _speak(
        _isArabic
            ? 'استعد، بعد 150 متر، $instruction'
            : 'Prepare, in 150 meters, $instruction',
      );
    }

    // Announce at 45 meters.
    if (distance <= 45 &&
        !_spokenThresholds.contains(45)) {
      _spokenThresholds.add(45);

      await _speak(
        _isArabic
            ? 'الآن، $instruction'
            : 'Now, $instruction',
      );
    }

    // Move to next step after reaching maneuver.
    if (distance <= 25) {
      await _advanceNavigationStep();
    }
  }

  // ADVANCE TO NEXT STEP

  Future<void> _advanceNavigationStep() async {
    if (!_navigationActive) return;

    if (_currentStepIndex < _routeSteps.length - 1) {
      _currentStepIndex++;

      _spokenThresholds.clear();

      final next = _currentStep;

      if (next != null) {
        final instruction =
            _getManeuverInstruction(next);

        if (mounted) {
          setState(() {
            _nextInstruction = instruction;
            _nextManeuverMeters =
                _distanceToNextManeuver();
          });
        }
      }

      return;
    }

    await _speak(
      _isArabic
          ? 'لقد وصلت إلى وجهتك'
          : 'You have arrived at your destination',
    );

    if (!mounted) return;

    setState(() {
      _navigationActive = false;
      _nextInstruction = 'وصلت إلى وجهتك';
      _nextManeuverMeters = 0;
    });

    _message('تم الوصول إلى الوجهة');
  }

  // CHANGE NAVIGATION LANGUAGE

  Future<void> _toggleNavigationLanguage() async {
    setState(() {
      _isArabic = !_isArabic;
      _spokenThresholds.clear();
    });

    await _tts.stop();

    await _speak(
      _isArabic
          ? 'تم تغيير لغة الملاحة إلى العربية'
          : 'Navigation language changed to English',
    );

    if (_navigationActive) {
      await _updateNavigationInstruction();
    }
  }

  // MUTE OR UNMUTE VOICE

  Future<void> _toggleVoice() async {
    setState(() {
      _voiceEnabled = !_voiceEnabled;
    });

    if (!_voiceEnabled) {
      await _tts.stop();
    } else {
      await _speak(
        _isArabic ? 'الصوت يعمل الآن' : 'Voice is now on',
      );
    }
  }

  // CAR SPEED

  double _getCurrentSpeedKmh() {
    if (_currentPosition == null) return 0;

    final speed = _currentPosition!.speed * 3.6;

    if (!speed.isFinite || speed < 0) {
      return 0;
    }

    return speed;
  }

  String _speedText() {
    return _getCurrentSpeedKmh().round().toString();
  }

  // OFF ROUTE DETECTION

  double _distanceFromRoute() {
    if (_currentPosition == null || _routes.isEmpty) {
      return 0;
    }

    final route = _routes[_selectedRouteIndex];

    final geometry =
        route['geometry'] as Map<String, dynamic>?;

    final coordinates =
        geometry?['coordinates'] as List?;

    if (coordinates == null || coordinates.isEmpty) {
      return 0;
    }

    final currentLat = _currentPosition!.latitude;
    final currentLon = _currentPosition!.longitude;

    double minimumDistance = double.infinity;

    // Check route points near the current position.
    for (final point in coordinates) {
      if (point is! List || point.length < 2) continue;

      final lon = (point[0] as num).toDouble();
      final lat = (point[1] as num).toDouble();

      final distance = geo.Geolocator.distanceBetween(
        currentLat,
        currentLon,
        lat,
        lon,
      );

      if (distance < minimumDistance) {
        minimumDistance = distance;
      }
    }

    return minimumDistance.isFinite
        ? minimumDistance
        : 0;
  }

  // CHECK IF USER LEFT THE ROUTE

  Future<void> _checkOffRoute() async {
    if (!_navigationActive ||
        _currentPosition == null ||
        _routes.isEmpty ||
        _isRecalculating) {
      return;
    }

    final distance = _distanceFromRoute();

    if (distance > 75) {
      _offRouteCount++;
    } else {
      _offRouteCount = 0;
    }

    // Require multiple GPS updates before recalculating.
    if (_offRouteCount >= 3) {
      await _recalculateRoute();
    }
  }

  // AUTOMATIC ROUTE RECALCULATION

  Future<void> _recalculateRoute() async {
    if (_isRecalculating ||
        !_navigationActive ||
        _currentPosition == null ||
        _destinationCoordinates == null) {
      return;
    }

    final now = DateTime.now();

    if (_lastRecalculation != null &&
        now.difference(_lastRecalculation!) <
            const Duration(seconds: 15)) {
      return;
    }

    _isRecalculating = true;
    _lastRecalculation = now;

    _offRouteCount = 0;

    final requestId = ++_routeRequestId;

    try {
      await _speak(
        _isArabic
            ? 'خرجت عن المسار، جار إعادة حساب الطريق'
            : 'You left the route. Recalculating.',
      );

      if (!mounted || requestId != _routeRequestId) {
        return;
      }

      final position = _currentPosition!;
      final destination = _destinationCoordinates!;

      final newRoutes = await _requestRoutes(
        position.longitude,
        position.latitude,
        destination[0],
        destination[1],
      );

      if (!mounted || requestId != _routeRequestId) {
        return;
      }

      if (newRoutes.isEmpty) {
        _message('لم يتم العثور على طريق بديل');
        return;
      }

      _routes = newRoutes;
      _selectedRouteIndex = 0;

      await _applyRoute(
        0,
        requestId: requestId,
      );

      if (!mounted || requestId != _routeRequestId) {
        return;
      }

      _currentStepIndex = 0;
      _spokenThresholds.clear();
      _offRouteCount = 0;

      await _speak(
        _isArabic
            ? 'تم تحديث المسار، تابع الطريق الجديد'
            : 'Route updated. Follow the new route.',
      );
    } catch (e) {
      debugPrint('Recalculation error: $e');
      _message('تعذرت إعادة حساب الطريق. تحقق من الإنترنت');
    } finally {
      _isRecalculating = false;
    }
  }

  // MANUAL RECALCULATION

  Future<void> _manualRecalculate() async {
    if (_currentPosition == null ||
        _destinationCoordinates == null) {
      _message('حدد وجهة أولاً');
      return;
    }

    _offRouteCount = 3;

    await _recalculateRoute();
  }

  // SPEED WARNING

  Future<void> _checkSpeedWarning() async {
    if (!_navigationActive || _currentPosition == null) {
      return;
    }

    final speed = _getCurrentSpeedKmh();

    if (speed > 120 && !_speedWarningShown) {
      _speedWarningShown = true;

      await _speak(
        _isArabic
            ? 'تنبيه، سرعتك مرتفعة'
            : 'Warning, your speed is high',
      );
    }

    if (speed < 110) {
      _speedWarningShown = false;
    }
  }

  // SPEED DISPLAY

  Widget _buildSpeedPanel() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 20,
        vertical: 14,
      ),
      decoration: BoxDecoration(
        color: wayvoCard.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'SPEED',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 12,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _speedText(),
                style: const TextStyle(
                  color: wayvoGreen,
                  fontSize: 42,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(bottom: 8, left: 5),
                child: Text(
                  'km/h',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // NAVIGATION INSTRUCTION PANEL

  Widget _buildNavigationPanel() {
    final distance = _formatNavigationDistance(
      _nextManeuverMeters,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: wayvoCard.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.navigation,
                color: wayvoGreen,
                size: 30,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _nextInstruction,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _navigationActive
                ? 'المناورة بعد $distance'
                : 'المسار جاهز للملاحة',
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                Icons.route,
                color: wayvoGreen,
                size: 18,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  _distanceKm == null
                      ? '--'
                      : '${_distanceKm!.toStringAsFixed(1)} كم',
                  style: const TextStyle(
                    color: Colors.white,
                  ),
                ),
              ),
              const Icon(
                Icons.access_time,
                color: wayvoGreen,
                size: 18,
              ),
              const SizedBox(width: 7),
              Text(
                _durationMinutes == null
                    ? '--'
                    : '${_durationMinutes!.round()} دقيقة',
                style: const TextStyle(
                  color: Colors.white,
                ),
              ),
            ],
          ),
          if (_arrivalTime != null) ...[
            const SizedBox(height: 8),
            Text(
              'الوصول المتوقع: ${_arrivalTime!.hour.toString().padLeft(2, '0')}:${_arrivalTime!.minute.toString().padLeft(2, '0')}',
              style: const TextStyle(
                color: wayvoGreen,
                fontSize: 13,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(
                Icons.traffic,
                color: wayvoGreen,
                size: 19,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  _trafficLabel,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // NAVIGATION CONTROL BUTTONS

  Widget _buildNavigationControls() {
    return Row(
      children: [
        Expanded(
          child: ElevatedButton.icon(
            onPressed: _navigationActive
                ? _stopNavigation
                : _startNavigation,
            icon: Icon(
              _navigationActive
                  ? Icons.stop
                  : Icons.navigation,
            ),
            label: Text(
              _navigationActive
                  ? 'إيقاف الملاحة'
                  : 'ابدأ الملاحة',
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: wayvoGreen,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(
                vertical: 14,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          onPressed: _toggleVoice,
          style: IconButton.styleFrom(
            backgroundColor: wayvoCard,
            foregroundColor: wayvoGreen,
          ),
          icon: Icon(
            _voiceEnabled
                ? Icons.volume_up
                : Icons.volume_off,
          ),
        ),
        IconButton.filled(
          onPressed: _toggleNavigationLanguage,
          style: IconButton.styleFrom(
            backgroundColor: wayvoCard,
            foregroundColor: wayvoGreen,
          ),
          icon: const Icon(Icons.language),
        ),
      ],
    );
  }

  // ALTERNATIVE ROUTES BUTTON

  Widget _buildAlternativeRoutesButton() {
    if (_routes.length < 2) {
      return const SizedBox.shrink();
    }

    return ElevatedButton.icon(
      onPressed: _showAlternativeRoutes,
      icon: const Icon(Icons.alt_route),
      label: const Text('الطرق البديلة'),
      style: ElevatedButton.styleFrom(
        backgroundColor: wayvoCard,
        foregroundColor: wayvoGreen,
      ),
    );
  }

  // SHOW ALTERNATIVE ROUTES

  void _showAlternativeRoutes() {
    if (_routes.length < 2) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoBackground,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'اختر الطريق المناسب',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 15),
                ...List.generate(_routes.length, (index) {
                  final route = _routes[index];

                  final distance =
                      ((route['distance'] as num) / 1000)
                          .toStringAsFixed(1);

                  final minutes =
                      ((route['duration'] as num) / 60)
                          .round();

                  return Card(
                    color: wayvoCard,
                    child: ListTile(
                      leading: Icon(
                        index == _selectedRouteIndex
                            ? Icons.check_circle
                            : Icons.alt_route,
                        color: wayvoGreen,
                      ),
                      title: Text(
                        'الطريق ${index + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                        ),
                      ),
                      subtitle: Text(
                        '$distance كم • $minutes دقيقة',
                        style: const TextStyle(
                          color: Colors.white70,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.arrow_forward_ios,
                        color: wayvoGreen,
                        size: 17,
                      ),
                      onTap: () async {
                        Navigator.pop(sheetContext);

                        final requestId = _routeRequestId;

                        await _applyRoute(
                          index,
                          requestId: requestId,
                        );
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  // MAIN APPLICATION SCREEN

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: wayvoBackground,
      body: Stack(
        children: [
          // MAPBOX MAP
          MapWidget(
            key: const ValueKey('wayvo_map'),
            styleUri: MapboxStyles.DARK,
            cameraOptions: CameraOptions(
              center: Point(
                coordinates: Position(43.9, 33.2),
              ),
              zoom: 5.5,
            ),
            onMapCreated: _onMapCreated,
          ),

          // SEARCH BAR
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                    ),
                    decoration: BoxDecoration(
                      color: wayvoCard,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black45,
                          blurRadius: 12,
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.search,
                          color: wayvoGreen,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => _searchDestination(),
                            style: const TextStyle(
                              color: Colors.white,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'إلى أين تريد الذهاب؟',
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed:
                              _loading ? null : _searchDestination,
                          icon: const Icon(
                            Icons.arrow_forward,
                            color: wayvoGreen,
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: LinearProgressIndicator(
                        color: wayvoGreen,
                      ),
                    ),
                ],
              ),
            ),
          ),

          // SPEED PANEL
          Positioned(
            top: 105,
            left: 14,
            child: _buildSpeedPanel(),
          ),

          // NAVIGATION INSTRUCTIONS
          if (_navigationActive)
            Positioned(
              top: 205,
              left: 12,
              right: 12,
              child: _buildNavigationPanel(),
            ),

          // MAP CONTROLS
          Positioned(
            right: 14,
            bottom: _distanceKm != null ? 350 : 25,
            child: Column(
              children: [
                _mapButton(
                  Icons.view_in_ar,
                  _change3D,
                  _is3D ? '2D' : '3D',
                ),
                const SizedBox(height: 9),
                _mapButton(
                  Icons.my_location,
                  _goToMyLocation,
                  'GPS',
                ),
                const SizedBox(height: 9),
                _mapButton(
                  Icons.history,
                  _showSavedTrips,
                  'السجل',
                ),
                const SizedBox(height: 9),
                _mapButton(
                  Icons.alt_route,
                  _manualRecalculate,
                  'تحديث الطريق',
                ),
              ],
            ),
          ),

          // ROUTE INFORMATION
          if (_distanceKm != null)
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: wayvoCard,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: wayvoGreen.withValues(alpha: 0.35),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black45,
                      blurRadius: 15,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.flag,
                          color: wayvoGreen,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _destinationName ?? 'الوجهة',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _clearRoute,
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),

                    Row(
                      children: [
                        Expanded(
                          child: _routeInfo(
                            Icons.route,
                            'المسافة',
                            '${_distanceKm!.toStringAsFixed(1)} كم',
                          ),
                        ),
                        Expanded(
                          child: _routeInfo(
                            Icons.schedule,
                            'المدة',
                            '${_durationMinutes?.round() ?? 0} دقيقة',
                          ),
                        ),
                        Expanded(
                          child: _routeInfo(
                            Icons.access_time,
                            'الوصول',
                            _arrivalTime == null
                                ? '--:--'
                                : '${_arrivalTime!.hour.toString().padLeft(2, '0')}:${_arrivalTime!.minute.toString().padLeft(2, '0')}',
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 10),

                    _buildAlternativeRoutesButton(),

                    const SizedBox(height: 8),

                    _buildNavigationControls(),
                  ],
                ),
              ),
            ),

          // MAP LOADING SCREEN
          if (!_mapReady)
            Container(
              color: wayvoBackground.withValues(alpha: 0.92),
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      color: wayvoGreen,
                    ),
                    SizedBox(height: 15),
                    Text(
                      'جاري تشغيل WAYVO...',
                      style: TextStyle(
                        color: wayvoGreen,
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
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
