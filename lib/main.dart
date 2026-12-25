import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:http/http.dart' as http;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ============================================================
// WAYVO — SMART NAVIGATION
// PART 1/5 — CORE, THEME, STATE, SETTINGS AND GPS
// ============================================================

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoSecondary = Color(0xFF00B879);
const Color wayvoBackground = Color(0xFF071B16);
const Color wayvoPanel = Color(0xFF102B23);
const Color wayvoCard = Color(0xFF173B30);
const Color wayvoMuted = Color(0xFFB9D8CC);
const Color wayvoWhite = Colors.white;
const Color wayvoRouteColor = Color(0xFF00D99A);
const Color wayvoDanger = Color(0xFFFF5252);
const Color wayvoWarning = Color(0xFFFFC247);

const String mapboxAccessToken =
    String.fromEnvironment('MAPBOX_ACCESS_TOKEN');

const String wayvoMapStyleDark = MapboxStyles.DARK;
const String wayvoMapStyleLight = MapboxStyles.LIGHT;

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  if (mapboxAccessToken.isNotEmpty) {
    MapboxOptions.setAccessToken(mapboxAccessToken);
  }

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF071B16),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  runApp(const WayvoApp());
}

// ============================================================
// APPLICATION
// ============================================================

class WayvoApp extends StatelessWidget {
  const WayvoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WAYVO Navigation',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: wayvoBackground,
        colorScheme: ColorScheme.fromSeed(
          seedColor: wayvoGreen,
          brightness: Brightness.dark,
          surface: wayvoPanel,
        ),
        fontFamily: 'Roboto',
        appBarTheme: const AppBarTheme(
          backgroundColor: wayvoBackground,
          foregroundColor: wayvoWhite,
          elevation: 0,
          centerTitle: false,
        ),
      ),
      home: const NavigationPage(),
    );
  }
}

// ============================================================
// MAIN NAVIGATION PAGE
// ============================================================

class NavigationPage extends StatefulWidget {
  const NavigationPage({super.key});

  @override
  State<NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends State<NavigationPage>
    with WidgetsBindingObserver {

  // ----------------------------------------------------------
  // MAPBOX
  // ----------------------------------------------------------

  MapboxMap? _map;

  bool _mapStyleLoaded = false;
  bool _routeLayerReady = false;
  bool _locationPuckEnabled = false;

  static const String _routeSourceId = 'wayvo-route-source';
  static const String _routeOutlineLayerId = 'wayvo-route-outline';
  static const String _routeLayerId = 'wayvo-route-layer';

  // ----------------------------------------------------------
  // CONTROLLERS
  // ----------------------------------------------------------

  final TextEditingController _searchController =
      TextEditingController();

  final FlutterTts _tts = FlutterTts();

  final DraggableScrollableController _searchSheetController =
      DraggableScrollableController();

  // ----------------------------------------------------------
  // GPS
  // ----------------------------------------------------------

  geo.Position? _currentPosition;

  StreamSubscription<geo.Position>? _gpsSubscription;

  double _speedKmh = 0;

  bool _gpsEnabled = false;

  // ----------------------------------------------------------
  // SEARCH AND DESTINATIONS
  // ----------------------------------------------------------

  List<Map<String, dynamic>> _searchResults = [];

  List<Map<String, dynamic>> _recentPlaces = [];

  final Map<String, Map<String, dynamic>> _favoritePlaces = {};

  String _destinationName = '';

  double _destinationLongitude = 0;

  double _destinationLatitude = 0;

  bool _isSearching = false;

  bool _isSelectingRoute = false;

  // ----------------------------------------------------------
  // ROUTING
  // ----------------------------------------------------------

  List<Map<String, dynamic>> _routeOptions = [];

  List<List<double>> _routeCoordinates = [];

  List<Map<String, dynamic>> _routeSteps = [];

  int _selectedRouteIndex = 0;

  int _currentStepIndex = 0;

  int _offRouteCount = 0;

  double _remainingDistanceMeters = 0;

  double _remainingDurationSeconds = 0;

  DateTime _lastReroute =
      DateTime.fromMillisecondsSinceEpoch(0);

  bool _rerouteInProgress = false;

  bool _navigationUpdateInProgress = false;

  // ----------------------------------------------------------
  // SAVED TRIPS
  // ----------------------------------------------------------

  List<Map<String, dynamic>> _savedTrips = [];

  // ----------------------------------------------------------
  // NAVIGATION STATE
  // ----------------------------------------------------------

  bool _isNavigating = false;

  bool _is3D = false;

  bool _voiceEnabled = true;

  bool _isArabic = true;

  bool _darkTheme = true;

  bool _useKilometers = true;

  bool _settingsLoaded = false;

  String _statusMessage = 'جاهز للانطلاق';

  String _nextInstruction = 'ابحث عن وجهتك';

  String _distanceText = '--';

  String _durationText = '--';

  String _arrivalTimeText = '--:--';

  String _maneuverDistanceText = '';

  String? _pendingFavoriteKey;

  // ----------------------------------------------------------
  // UI STATE
  // ----------------------------------------------------------

  bool _showTraffic = true;

  bool _showMapControls = true;

  bool _isMenuOpen = false;

  double _searchPanelSize = 0.28;

  // ==========================================================
  // INITIALIZATION
  // ==========================================================

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _searchSheetController.addListener(
      _onSearchSheetChanged,
    );

    _loadAppSettings();
    _loadSavedTrips();
    _loadFavoritePlaces();
    _loadRecentPlaces();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _checkGps();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _gpsSubscription?.cancel();

    _searchSheetController.removeListener(
      _onSearchSheetChanged,
    );

    _searchSheetController.dispose();

    _searchController.dispose();

    _tts.stop();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(
    AppLifecycleState state,
  ) {
    if (state == AppLifecycleState.resumed) {
      _checkGps();
    }
  }

  // ==========================================================
  // LANGUAGE
  // ==========================================================

  String _t(String arabic, String english) {
    return _isArabic ? arabic : english;
  }

  // ==========================================================
  // MESSAGES
  // ==========================================================

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: wayvoPanel,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
  }

  // ==========================================================
  // SEARCH SHEET LISTENER
  // ==========================================================

  void _onSearchSheetChanged() {
    if (!mounted) return;

    if (!_searchSheetController.isAttached) return;

    final size = _searchSheetController.size;

    if ((size - _searchPanelSize).abs() > 0.01) {
      setState(() {
        _searchPanelSize = size;
      });
    }
  }

  // ==========================================================
  // SETTINGS — LOAD
  // ==========================================================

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

        _showTraffic =
            prefs.getBool('wayvo_traffic') ?? true;

        _settingsLoaded = true;
      });

      await _configureVoice();
    } catch (e) {
      debugPrint('WAYVO settings load error: $e');
    }
  }

  // ==========================================================
  // SETTINGS — SAVE
  // ==========================================================

  Future<void> _saveAppSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      await prefs.setBool('wayvo_arabic', _isArabic);

      await prefs.setBool('wayvo_dark_theme', _darkTheme);

      await prefs.setBool(
        'wayvo_kilometers',
        _useKilometers,
      );

      await prefs.setBool('wayvo_voice', _voiceEnabled);

      await prefs.setBool('wayvo_traffic', _showTraffic);
    } catch (e) {
      debugPrint('WAYVO settings save error: $e');
    }
  }

  // ==========================================================
  // VOICE ENGINE
  // ==========================================================

  Future<void> _configureVoice() async {
    try {
      await _tts.setLanguage(
        _isArabic ? 'ar' : 'en-US',
      );

      await _tts.setSpeechRate(0.48);

      await _tts.setVolume(1.0);

      await _tts.setPitch(1.0);

      await _tts.awaitSpeakCompletion(false);
    } catch (e) {
      debugPrint('WAYVO voice configuration error: $e');
    }
  }

  Future<void> _speak(String message) async {
    if (!_voiceEnabled || message.trim().isEmpty) return;

    try {
      await _tts.stop();
      await _tts.speak(message);
    } catch (e) {
      debugPrint('WAYVO voice error: $e');
    }
  }

  // ==========================================================
  // GPS PERMISSIONS
  // ==========================================================

  Future<bool> _checkGps() async {
    try {
      final serviceEnabled =
          await geo.Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        _showMessage(
          _t(
            'يرجى تشغيل خدمة تحديد الموقع GPS',
            'Please enable GPS location services',
          ),
        );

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
        _showMessage(
          _t(
            'يرجى السماح لتطبيق WAYVO باستخدام موقعك',
            'Please allow WAYVO to access your location',
          ),
        );

        return false;
      }

      await _startGPS();

      return true;
    } catch (e) {
      debugPrint('WAYVO GPS permission error: $e');

      _showMessage(
        _t(
          'تعذر تشغيل خدمة الموقع',
          'Unable to start location service',
        ),
      );

      return false;
    }
  }

  // ==========================================================
  // GPS STREAM
  // ==========================================================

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

        _speedKmh = math.max(
          0.0,
          position.speed * 3.6,
        ).toDouble();

        _statusMessage = _t(
          'تم تحديد موقعك بنجاح',
          'Your location is ready',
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

            _speedKmh = math.max(
              0.0,
              position.speed * 3.6,
            ).toDouble();
          });

          if (_isNavigating) {
            _followNavigation();
          }
        },
        onError: (error) {
          debugPrint('WAYVO GPS stream error: $error');

          _showMessage(
            _t(
              'حدث خطأ أثناء تحديث الموقع',
              'Location update error',
            ),
          );
        },
      );
    } catch (e) {
      debugPrint('WAYVO GPS start error: $e');

      _showMessage(
        _t(
          'لم نتمكن من تحديد موقعك',
          'Unable to determine your location',
        ),
      );
    }
  }

  // ==========================================================// ============================================================
// PART 2/5 — MAPBOX, LOCATION, STORAGE AND SEARCH
// ============================================================

// ============================================================
// MAPBOX LOCATION PUCK
// ============================================================

Future<void> _enableLocationPuck() async {
  final map = _map;

  if (map == null || !_mapStyleLoaded) return;

  try {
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

    _locationPuckEnabled = true;
  } catch (e) {
    _locationPuckEnabled = false;
    debugPrint('WAYVO location puck error: $e');
  }
}

// ============================================================
// MOVE CAMERA TO CURRENT LOCATION
// ============================================================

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
        zoom: _isNavigating ? 18.5 : 16,
        pitch: _isNavigating ? 55 : (_is3D ? 55 : 0),
        bearing: position.heading >= 0
            ? position.heading
            : 0,
      ),
      MapAnimationOptions(
        duration: 1000,
      ),
    );
  } catch (e) {
    debugPrint('WAYVO camera movement error: $e');
  }
}

// ============================================================
// MAP CREATED
// ============================================================

void _onMapCreated(MapboxMap map) {
  _map = map;

  _mapStyleLoaded = false;
  _routeLayerReady = false;

  _configureMap();
}

// ============================================================
// MAP CONFIGURATION
// ============================================================

Future<void> _configureMap() async {
  final map = _map;

  if (map == null) return;

  try {
    await map.compass.updateSettings(
      CompassSettings(
        enabled: false,
      ),
    );

    await map.scaleBar.updateSettings(
      ScaleBarSettings(
        enabled: false,
      ),
    );

    await map.logo.updateSettings(
      LogoSettings(
        enabled: false,
      ),
    );

    await map.attribution.updateSettings(
      AttributionSettings(
        enabled: true,
      ),
    );
  } catch (e) {
    debugPrint('WAYVO map configuration error: $e');
  }
}

// ============================================================
// MAP WIDGET
// ============================================================

Widget _buildMap() {
  if (mapboxAccessToken.isEmpty) {
    return Container(
      color: wayvoBackground,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(25),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.map_outlined,
            color: wayvoGreen,
            size: 55,
          ),
          const SizedBox(height: 16),
          Text(
            _t(
              'رمز Mapbox غير موجود. أضفه إلى إعدادات البناء.',
              'Mapbox access token is missing.',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: wayvoWhite,
              fontSize: 15,
            ),
          ),
        ],
      ),
    );
  }

  return SizedBox.expand(
    child: MapWidget(
      key: const ValueKey('wayvo-map-main'),

      styleUri: _darkTheme
          ? wayvoMapStyleDark
          : wayvoMapStyleLight,

      cameraOptions: CameraOptions(
        center: Point(
          coordinates: Position(
            43.9,
            33.2,
          ),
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
        debugPrint(
          'WAYVO map load error: ${data.message}',
        );

        _showMessage(
          _t(
            'تعذر تحميل الخريطة. تحقق من الإنترنت ورمز Mapbox.',
            'Unable to load map. Check internet and Mapbox token.',
          ),
        );
      },
    ),
  );
}

// ============================================================
// CHANGE MAP STYLE
// ============================================================

Future<void> _changeMapStyle() async {
  if (!mounted) return;

  setState(() {
    _darkTheme = !_darkTheme;
    _mapStyleLoaded = false;
    _routeLayerReady = false;
  });

  await _saveAppSettings();

  final map = _map;

  if (map != null) {
    try {
      await map.loadStyleURI(
        _darkTheme
            ? MapboxStyles.DARK
            : MapboxStyles.LIGHT,
      );
    } catch (e) {
      debugPrint('WAYVO style change error: $e');
    }
  }
}

// ============================================================
// FAVORITES — LOAD
// ============================================================

Future<void> _loadFavoritePlaces() async {
  try {
    final prefs = await SharedPreferences.getInstance();

    final raw = prefs.getString(
      'wayvo_favorite_places',
    );

    if (raw == null) return;

    final decoded = jsonDecode(raw);

    if (decoded is! Map) return;

    if (!mounted) return;

    setState(() {
      _favoritePlaces.clear();

      for (final entry in decoded.entries) {
        if (entry.value is Map) {
          _favoritePlaces[entry.key.toString()] =
              Map<String, dynamic>.from(entry.value);
        }
      }
    });
  } catch (e) {
    debugPrint('WAYVO favorites load error: $e');
  }
}

// ============================================================
// FAVORITES — SAVE
// ============================================================

Future<void> _saveFavoritePlaces() async {
  try {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      'wayvo_favorite_places',
      jsonEncode(_favoritePlaces),
    );
  } catch (e) {
    debugPrint('WAYVO favorites save error: $e');
  }
}

// ============================================================
// SAVE HOME / WORK / FAMILY / FRIEND
// ============================================================

Future<void> _saveFavoritePlace(String key) async {
  final labels = <String, String>{
    'home': _t('المنزل', 'Home'),
    'work': _t('العمل', 'Work'),
    'family': _t('العائلة', 'Family'),
    'friend': _t('الأصدقاء', 'Friends'),
  };

  final controller = TextEditingController(
    text: _favoritePlaces[key]?['name']?.toString() ?? '',
  );

  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: wayvoPanel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        title: Text(
          _t(
            'تحديد ${labels[key]}',
            'Set ${labels[key]}',
          ),
          style: const TextStyle(
            color: wayvoWhite,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(
            color: wayvoWhite,
          ),
          decoration: InputDecoration(
            hintText: _t(
              'اكتب اسم المكان أو العنوان',
              'Enter a place or address',
            ),
            hintStyle: const TextStyle(
              color: wayvoMuted,
            ),
            filled: true,
            fillColor: wayvoCard,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
            },
            child: Text(
              _t('إلغاء', 'Cancel'),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: wayvoGreen,
              foregroundColor: wayvoBackground,
            ),
            onPressed: () {
              Navigator.pop(
                dialogContext,
                controller.text.trim(),
              );
            },
            child: Text(
              _t('بحث', 'Search'),
            ),
          ),
        ],
      );
    },
  );

  controller.dispose();

  if (result == null || result.isEmpty || !mounted) {
    return;
  }

  _pendingFavoriteKey = key;

  _searchController.text = result;

  await _searchDestination();
}

// ============================================================
// SAVE CURRENT SELECTED DESTINATION AS FAVORITE
// ============================================================

Future<void> _saveSelectedAsFavorite(String key) async {
  if (_destinationName.isEmpty) {
    _showMessage(
      _t(
        'اختر وجهة أولاً',
        'Choose a destination first',
      ),
    );
    return;
  }

  _favoritePlaces[key] = {
    'name': _destinationName,
    'longitude': _destinationLongitude,
    'latitude': _destinationLatitude,
  };

  await _saveFavoritePlaces();

  if (!mounted) return;

  setState(() {});

  _showMessage(
    _t(
      'تم حفظ المكان بنجاح',
      'Place saved successfully',
    ),
  );
}

// ============================================================
// REMOVE FAVORITE
// ============================================================

Future<void> _removeFavoritePlace(String key) async {
  _favoritePlaces.remove(key);

  await _saveFavoritePlaces();

  if (mounted) {
    setState(() {});
  }
}

// ============================================================
// OPEN FAVORITE PLACE
// ============================================================

Future<void> _openFavoritePlace(String key) async {
  final place = _favoritePlaces[key];

  if (place == null) {
    await _saveFavoritePlace(key);
    return;
  }

  final longitude = place['longitude'];
  final latitude = place['latitude'];

  if (longitude is! num || latitude is! num) {
    await _saveFavoritePlace(key);
    return;
  }

  await _selectDestination({
    'name': place['name']?.toString() ?? '',
    'longitude': longitude.toDouble(),
    'latitude': latitude.toDouble(),
  });
}

// ============================================================
// RECENT PLACES — LOAD
// ============================================================

Future<void> _loadRecentPlaces() async {
  try {
    final prefs = await SharedPreferences.getInstance();

    final raw = prefs.getStringList(
      'wayvo_recent_places',
    ) ?? [];

    final places = <Map<String, dynamic>>[];

    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);

        if (decoded is Map) {
          places.add(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {}
    }

    if (!mounted) return;

    setState(() {
      _recentPlaces = places;
    });
  } catch (e) {
    debugPrint('WAYVO recent places load error: $e');
  }
}

// ============================================================
// ADD RECENT PLACE
// ============================================================

Future<void> _addRecentPlace(
  Map<String, dynamic> place,
) async {
  final longitude = place['longitude'];
  final latitude = place['latitude'];

  if (longitude is! num || latitude is! num) {
    return;
  }

  final item = <String, dynamic>{
    'name': place['name']?.toString() ?? '',
    'longitude': longitude.toDouble(),
    'latitude': latitude.toDouble(),
    'date': DateTime.now().toIso8601String(),
  };

  _recentPlaces.removeWhere((old) {
    final oldLon = old['longitude'];
    final oldLat = old['latitude'];

    if (oldLon is! num || oldLat is! num) {
      return false;
    }

    return
        (oldLon.toDouble() - longitude.toDouble()).abs() < 0.00001 &&
        (oldLat.toDouble() - latitude.toDouble()).abs() < 0.00001;
  });

  _recentPlaces.insert(0, item);

  if (_recentPlaces.length > 20) {
    _recentPlaces = _recentPlaces.take(20).toList();
  }

  try {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setStringList(
      'wayvo_recent_places',
      _recentPlaces.map((e) => jsonEncode(e)).toList(),
    );
  } catch (e) {
    debugPrint('WAYVO recent places save error: $e');
  }

  if (mounted) {
    setState(() {});
  }
}

// ============================================================
// CLEAR RECENT PLACES
// ============================================================

Future<void> _clearRecentPlaces() async {
  _recentPlaces.clear();

  try {
    final prefs = await SharedPreferences.getInstance();

    await prefs.remove('wayvo_recent_places');
  } catch (e) {
    debugPrint('WAYVO clear recent places error: $e');
  }

  if (mounted) {
    setState(() {});
  }
}

// ============================================================
// SEARCH DESTINATION — MAPBOX GEOCODING
// ============================================================

Future<void> _searchDestination() async {
  final query = _searchController.text.trim();

  if (_isSearching) return;

  if (query.isEmpty) {
    _showMessage(
      _t(
        'اكتب اسم المكان الذي تريد الوصول إليه',
        'Enter a destination',
      ),
    );
    return;
  }

  if (mapboxAccessToken.isEmpty) {
    _showMessage(
      _t(
        'رمز Mapbox غير موجود',
        'Mapbox token is missing',
      ),
    );
    return;
  }

  FocusScope.of(context).unfocus();

  setState(() {
    _isSearching = true;
    _searchResults.clear();

    _statusMessage = _t(
      'جارٍ البحث عن المكان...',
      'Searching for destination...',
    );
  });

  try {
    final uri = Uri.https(
      'api.mapbox.com',
      '/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json',
      {
        'country': 'IQ',
        'language': _isArabic ? 'ar,en' : 'en,ar',
        'limit': '10',
        'types':
            'country,region,district,place,locality,neighborhood,address,poi',
        'access_token': mapboxAccessToken,
      },
    );

    final response = await http.get(uri).timeout(
      const Duration(seconds: 20),
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Mapbox search HTTP ${response.statusCode}',
      );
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

      final properties = item['properties'] as Map? ?? {};

      final name = _isArabic
          ? (
              properties['name_ar'] ??
              item['place_name_ar'] ??
              item['place_name'] ??
              item['text']
            )
          : (
              item['place_name'] ??
              item['text']
            );

      results.add({
        'name': name?.toString() ?? query,
        'longitude': (center[0] as num).toDouble(),
        'latitude': (center[1] as num).toDouble(),
        'placeName': item['place_name']?.toString() ?? '',
      });
    }

    if (!mounted) return;

    setState(() {
      _searchResults = results;

      _statusMessage = results.isEmpty
          ? _t(
              'لم يتم العثور على المكان',
              'No results found',
            )
          : _t(
              'تم العثور على ${results.length} نتائج',
              'Found ${results.length} results',
            );
    });

    if (results.isEmpty) {
      _showMessage(
        _t(
          'لم يتم العثور على المكان داخل العراق',
          'No destination found in Iraq',
        ),
      );
    } else {
      _showSearchResults();
    }
  } on TimeoutException {
    _showMessage(
      _t(
        'انتهت مهلة البحث، حاول مرة أخرى',
        'Search timed out. Try again',
      ),
    );
  } catch (e) {
    debugPrint('WAYVO search error: $e');

    _showMessage(
      _t(
        'تعذر البحث. تحقق من الإنترنت ورمز Mapbox.',
        'Search failed. Check internet and Mapbox token.',
      ),
    );
  } finally {
    if (mounted) {
      setState(() {
        _isSearching = false;
      });
    }
  }
}

// ============================================================
// SEARCH RESULTS BOTTOM SHEET
// ============================================================

void _showSearchResults() {
  showModalBottomSheet(
    context: context,
    backgroundColor: wayvoPanel,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(26),
      ),
    ),
    builder: (sheetContext) {
      return SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.68,
        child: Column(
          children: [
            const SizedBox(height: 12),

            _sheetHandle(),

            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  const Icon(
                    Icons.search,
                    color: wayvoGreen,
                  ),

                  const SizedBox(width: 10),

                  Expanded(
                    child: Text(
                      _t(
                        'نتائج البحث',
                        'Search results',
                      ),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  Text(
                    '${_searchResults.length}',
                    style: const TextStyle(
                      color: wayvoGreen,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: ListView.separated(
                itemCount: _searchResults.length,

                separatorBuilder: (_, __) {
                  return const Divider(
                    color: Colors.white12,
                    height: 1,
                  );
                },

                itemBuilder: (context, index) {
                  final item = _searchResults[index];

                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 5,
                    ),

                    leading: Container(
                      width: 45,
                      height: 45,
                      decoration: BoxDecoration(
                        color: wayvoCard,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.location_on,
                        color: wayvoGreen,
                      ),
                    ),

                    title: Text(
                      item['name'].toString(),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    subtitle: Text(
                      item['placeName']?.toString() ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: wayvoMuted,
                      ),
                    ),

                    trailing: const Icon(
                      Icons.arrow_forward_ios,
                      color: wayvoGreen,
                      size: 16,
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
      );
    },
  );
}

// ============================================================
// END PART 2/5
// PART 3 CONTINUES INSIDE _NavigationPageState
// ============================================================
  // END PART 1/5
  // PART 2 CONTINUES INSIDE _NavigationPageState
  // ==========================================================// ============================================================
// PART 3/5 — WAYVO SMART NAVIGATION ENGINE
// ============================================================

// ============================================================
// SELECT DESTINATION
// ============================================================

Future<void> _selectDestination(
  Map<String, dynamic> destination,
) async {
  final longitude = destination['longitude'];
  final latitude = destination['latitude'];

  if (longitude is! num || latitude is! num) {
    _showMessage(
      _t('إحداثيات الوجهة غير صحيحة', 'Invalid destination coordinates'),
    );
    return;
  }

  if (!mounted) return;

  _destinationLongitude = longitude.toDouble();
  _destinationLatitude = latitude.toDouble();

  setState(() {
    _destinationName = destination['name']?.toString() ?? '';

    _isNavigating = false;
    _isSelectingRoute = true;

    _routeSteps.clear();
    _routeCoordinates.clear();
    _routeOptions.clear();

    _currentStepIndex = 0;
    _selectedRouteIndex = 0;

    _nextInstruction = _t(
      'تم اختيار الوجهة',
      'Destination selected',
    );

    _distanceText = '--';
    _durationText = '--';
    _arrivalTimeText = '--:--';
    _maneuverDistanceText = '';
  });

  await _addRecentPlace(destination);

  // Save pending favorite if the user selected Home or Work.
  final pendingKey = _pendingFavoriteKey;

  if (pendingKey != null) {
    _favoritePlaces[pendingKey] = {
      'name': _destinationName,
      'longitude': _destinationLongitude,
      'latitude': _destinationLatitude,
    };

    _pendingFavoriteKey = null;

    await _saveFavoritePlaces();
  }

  if (_searchSheetController.isAttached) {
    await _searchSheetController.animateTo(
      0.29,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  await _calculateRoute(
    _destinationLongitude,
    _destinationLatitude,
  );

  if (mounted) {
    setState(() {
      _isSelectingRoute = false;
    });
  }
}

// ============================================================
// CALCULATE ROUTE — MAPBOX DIRECTIONS API
// ============================================================

Future<void> _calculateRoute(
  double destinationLongitude,
  double destinationLatitude,
) async {
  final current = _currentPosition;

  if (current == null) {
    _showMessage(
      _t(
        'انتظر حتى يتم تحديد موقعك بواسطة GPS',
        'Waiting for GPS location',
      ),
    );
    return;
  }

  if (mapboxAccessToken.isEmpty) {
    _showMessage(
      _t('رمز Mapbox غير موجود', 'Mapbox token missing'),
    );
    return;
  }

  if (!mounted) return;

  setState(() {
    _statusMessage = _t(
      'جارٍ حساب أفضل الطرق...',
      'Calculating the best routes...',
    );
  });

  try {
    final coordinates =
        '${current.longitude},${current.latitude};'
        '$destinationLongitude,$destinationLatitude';

    final uri = Uri.https(
      'api.mapbox.com',
      '/directions/v5/mapbox/driving-traffic/$coordinates',
      {
        'geometries': 'geojson',
        'overview': 'full',
        'steps': 'true',
        'voice_instructions': 'true',
        'banner_instructions': 'true',
        'voice_units': _useKilometers ? 'metric' : 'imperial',
        'language': _isArabic ? 'ar' : 'en',
        'alternatives': 'true',
        'annotations': 'duration,distance,congestion',
        'access_token': mapboxAccessToken,
      },
    );

    final response = await http.get(uri).timeout(
      const Duration(seconds: 25),
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Directions HTTP ${response.statusCode}: ${response.body}',
      );
    }

    final data = jsonDecode(response.body);

    if (data is! Map) {
      throw Exception('Invalid Directions response');
    }

    final routes = data['routes'] as List? ?? [];

    if (routes.isEmpty) {
      _showMessage(
        _t(
          'لم يتم العثور على طريق مناسب',
          'No suitable route was found',
        ),
      );
      return;
    }

    final options = <Map<String, dynamic>>[];

    for (int i = 0; i < routes.length; i++) {
      final route = routes[i];

      if (route is! Map) continue;

      final distance =
          (route['distance'] as num?)?.toDouble() ?? 0;

      final duration =
          (route['duration'] as num?)?.toDouble() ?? 0;

      final geometry = route['geometry'];

      if (geometry is! Map ||
          geometry['coordinates'] is! List) {
        continue;
      }

      options.add({
        'index': i,
        'distance': distance,
        'duration': duration,
        'geometry': geometry['coordinates'],
        'route': route,
      });
    }

    if (options.isEmpty) {
      throw Exception('No valid route geometry');
    }

    if (!mounted) return;

    setState(() {
      _routeOptions = options;
      _selectedRouteIndex = 0;
    });

    await _applySelectedRoute(0);

  } on TimeoutException {
    _showMessage(
      _t(
        'انتهت مهلة حساب الطريق. حاول مرة أخرى.',
        'Route calculation timed out. Try again.',
      ),
    );
  } catch (e) {
    debugPrint('WAYVO route calculation error: $e');

    _showMessage(
      _t(
        'تعذر حساب الطريق. تحقق من الإنترنت.',
        'Unable to calculate route. Check your internet.',
      ),
    );
  }
}

// ============================================================
// APPLY SELECTED ROUTE
// ============================================================

Future<void> _applySelectedRoute(int index) async {
  if (index < 0 || index >= _routeOptions.length) {
    return;
  }

  final option = _routeOptions[index];

  final route = option['route'] as Map;

  final coordinatesList = option['geometry'] as List;

  final distanceMeters =
      (option['distance'] as num).toDouble();

  final durationSeconds =
      (option['duration'] as num).toDouble();

  final newCoordinates = <List<double>>[];

  for (final point in coordinatesList) {
    if (point is List &&
        point.length >= 2 &&
        point[0] is num &&
        point[1] is num) {
      newCoordinates.add([
        (point[0] as num).toDouble(),
        (point[1] as num).toDouble(),
      ]);
    }
  }

  if (newCoordinates.length < 2) {
    _showMessage(
      _t(
        'بيانات المسار غير مكتملة',
        'Route data is incomplete',
      ),
    );
    return;
  }

  // Extract navigation steps.
  final newSteps = <Map<String, dynamic>>[];

  final legs = route['legs'] as List? ?? [];

  if (legs.isNotEmpty && legs.first is Map) {
    final leg = legs.first as Map;

    final steps = leg['steps'] as List? ?? [];

    for (final step in steps) {
      if (step is! Map) continue;

      final maneuver = step['maneuver'];

      if (maneuver is! Map) continue;

      final location = maneuver['location'];

      if (location is! List ||
          location.length < 2 ||
          location[0] is! num ||
          location[1] is! num) {
        continue;
      }

      String instruction =
          maneuver['instruction']?.toString() ?? '';

      final voiceInstructions =
          step['voiceInstructions'] as List? ?? [];

      if (voiceInstructions.isNotEmpty &&
          voiceInstructions.first is Map) {
        final voice = voiceInstructions.first as Map;

        final announcement = voice['announcement']?.toString();

        if (announcement != null &&
            announcement.trim().isNotEmpty) {
          instruction = announcement;
        }
      }

      newSteps.add({
        'instruction': instruction,
        'longitude': (location[0] as num).toDouble(),
        'latitude': (location[1] as num).toDouble(),
        'distance': (step['distance'] as num?)?.toDouble() ?? 0,
        'duration': (step['duration'] as num?)?.toDouble() ?? 0,
      });
    }
  }

  _routeCoordinates = newCoordinates;
  _routeSteps = newSteps;

  _remainingDistanceMeters = distanceMeters;
  _remainingDurationSeconds = durationSeconds;

  _currentStepIndex = 0;
  _offRouteCount = 0;
  _selectedRouteIndex = index;

  final geoJson = jsonEncode({
    'type': 'Feature',
    'properties': <String, dynamic>{},
    'geometry': {
      'type': 'LineString',
      'coordinates': newCoordinates,
    },
  });

  await _drawRoute(geoJson);

  if (!mounted) return;

  final distanceValue = _useKilometers
      ? distanceMeters / 1000
      : distanceMeters / 1609.344;

  final arrival = DateTime.now().add(
    Duration(seconds: durationSeconds.round()),
  );

  setState(() {
    _distanceText = _useKilometers
        ? '${distanceValue.toStringAsFixed(1)} كم'
        : '${distanceValue.toStringAsFixed(1)} mi';

    _durationText =
        '${(durationSeconds / 60).round()} ${_t('دقيقة', 'min')}';

    _arrivalTimeText =
        '${arrival.hour.toString().padLeft(2, '0')}:'
        '${arrival.minute.toString().padLeft(2, '0')}';

    _nextInstruction = _routeSteps.isNotEmpty
        ? _routeSteps.first['instruction'].toString()
        : _t('تم حساب الطريق', 'Route calculated');

    _statusMessage = _t(
      'تم حساب الطريق بنجاح',
      'Route calculated successfully',
    );
  });

  await _fitRouteOnMap();
}

// ============================================================
// DRAW ROUTE ON MAP
// ============================================================

Future<void> _drawRoute(String geoJson) async {
  final map = _map;

  if (map == null || !_mapStyleLoaded) return;

  try {
    // Remove old route layers before removing the source.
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

    // Outer white border.
    await map.style.addLayer(
      LineLayer(
        id: _routeOutlineLayerId,
        sourceId: _routeSourceId,
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
        lineColor: Colors.white.value,
        lineWidth: 10,
        lineOpacity: 0.95,
      ),
    );

    // Main WAYVO emerald route.
    await map.style.addLayer(
      LineLayer(
        id: _routeLayerId,
        sourceId: _routeSourceId,
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
        lineColor: wayvoRouteColor.value,
        lineWidth: 6,
        lineOpacity: 1,
      ),
    );

    _routeLayerReady = true;

  } catch (e) {
    debugPrint('WAYVO route drawing error: $e');

    _showMessage(
      _t(
        'تعذر رسم الطريق على الخريطة',
        'Unable to draw route on map',
      ),
    );
  }
}

// ============================================================
// REDRAW ROUTE AFTER MAP STYLE RELOAD
// ============================================================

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

// ============================================================
// FIT FULL ROUTE INSIDE MAP VIEW
// ============================================================

Future<void> _fitRouteOnMap() async {
  if (_routeCoordinates.length < 2 || _map == null) {
    return;
  }

  try {
    final longitudes =
        _routeCoordinates.map((point) => point[0]);

    final latitudes =
        _routeCoordinates.map((point) => point[1]);

    final west = longitudes.reduce(math.min);
    final east = longitudes.reduce(math.max);

    final south = latitudes.reduce(math.min);
    final north = latitudes.reduce(math.max);

    final camera = await _map!.cameraForCoordinateBounds(
      CoordinateBounds(
        southwest: Point(
          coordinates: Position(west, south),
        ),
        northeast: Point(
          coordinates: Position(east, north),
        ),
        infiniteBounds: false,
      ),
      MbxEdgeInsets(
        top: 130,
        left: 45,
        bottom: 300,
        right: 45,
      ),
      null,
      null,
      null,
      null,
    );

    await _map!.flyTo(
      camera,
      MapAnimationOptions(
        duration: 1000,
      ),
    );

  } catch (e) {
    debugPrint('WAYVO route camera error: $e');
  }
}

// ============================================================
// DISTANCE BETWEEN TWO GPS COORDINATES
// ============================================================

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
      math.atan2(
        math.sqrt(a),
        math.sqrt(1 - a),
      );
}

// ============================================================
// FORMAT DISTANCE
// ============================================================

String _formatManeuverDistance(double meters) {
  if (!_useKilometers) {
    final feet = meters * 3.28084;

    if (feet >= 5280) {
      return '${(feet / 5280).toStringAsFixed(1)} mi';
    }

    return '${feet.round()} ft';
  }

  if (meters >= 1000) {
    return '${(meters / 1000).toStringAsFixed(1)} كم';
  }

  return '${meters.round()} م';
}

// ============================================================
// UPDATE NEXT NAVIGATION INSTRUCTION
// ============================================================

void _updateNavigationInstruction() {
  final current = _currentPosition;

  if (!_isNavigating ||
      current == null ||
      _routeSteps.isEmpty ||
      _currentStepIndex >= _routeSteps.length) {
    return;
  }

  final step = _routeSteps[_currentStepIndex];

  final targetLatitude = step['latitude'] as double;
  final targetLongitude = step['longitude'] as double;

  final distance = _distanceBetween(
    current.latitude,
    current.longitude,
    targetLatitude,
    targetLongitude,
  );

  if (mounted) {
    setState(() {
      _maneuverDistanceText =
          _formatManeuverDistance(distance);
    });
  }

  if (distance < 35) {
    _currentStepIndex++;

    if (_currentStepIndex < _routeSteps.length) {
      final next = _routeSteps[_currentStepIndex]
          ['instruction']
          .toString();

      if (next.trim().isNotEmpty) {
        if (mounted) {
          setState(() {
            _nextInstruction = next;
            _maneuverDistanceText = '';
          });
        }

        _speak(next);
      }
    } else {
      if (mounted) {
        setState(() {
          _nextInstruction = _t(
            'وصلت إلى وجهتك',
            'You have arrived',
          );

          _maneuverDistanceText = '';
          _isNavigating = false;

          _statusMessage = _t(
            'وصلت إلى وجهتك',
            'You have arrived',
          );
        });
      }

      _speak(
        _t(
          'وصلت إلى وجهتك',
          'You have arrived',
        ),
      );
    }
  }
}

// ============================================================
// UPDATE REMAINING DISTANCE AND ARRIVAL TIME
// ============================================================

void _updateRemainingEstimate() {
  final current = _currentPosition;

  if (current == null || _routeCoordinates.length < 2) {
    return;
  }

  double nearestDistance = double.infinity;
  int nearestIndex = 0;

  for (int i = 0; i < _routeCoordinates.length; i++) {
    final point = _routeCoordinates[i];

    final distance = _distanceBetween(
      current.latitude,
      current.longitude,
      point[1],
      point[0],
    );

    if (distance < nearestDistance) {
      nearestDistance = distance;
      nearestIndex = i;
    }
  }

  double remaining = nearestDistance;

  for (
    int i = nearestIndex;
    i < _routeCoordinates.length - 1;
    i++
  ) {
    final a = _routeCoordinates[i];
    final b = _routeCoordinates[i + 1];

    remaining += _distanceBetween(
      a[1],
      a[0],
      b[1],
      b[0],
    );
  }

  final option =
      _selectedRouteIndex < _routeOptions.length
          ? _routeOptions[_selectedRouteIndex]
          : null;

  final originalDistance = option == null
      ? remaining
      : (option['distance'] as num).toDouble();

  final originalDuration = option == null
      ? 0.0
      : (option['duration'] as num).toDouble();

  final ratio = originalDistance > 0
      ? (remaining / originalDistance).clamp(0.0, 1.0)
      : 1.0;

  _remainingDistanceMeters = remaining;
  _remainingDurationSeconds = originalDuration * ratio;

  final value = _useKilometers
      ? remaining / 1000
      : remaining / 1609.344;

  final arrival = DateTime.now().add(
    Duration(
      seconds: _remainingDurationSeconds.round(),
    ),
  );

  if (!mounted) return;

  setState(() {
    _distanceText = _useKilometers
        ? '${value.toStringAsFixed(1)} كم'
        : '${value.toStringAsFixed(1)} mi';

    _durationText =
        '${(_remainingDurationSeconds / 60).round()} ${_t('دقيقة', 'min')}';

    _arrivalTimeText =
        '${arrival.hour.toString().padLeft(2, '0')}:'
        '${arrival.minute.toString().padLeft(2, '0')}';
  });
}

// ============================================================
// DETECT ROUTE DEVIATION
// ============================================================

Future<void> _checkRouteDeviation() async {
  final current = _currentPosition;

  if (!_isNavigating ||
      current == null ||
      _routeCoordinates.isEmpty ||
      _rerouteInProgress) {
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

    if (distance < nearest) {
      nearest = distance;
    }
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
    _rerouteInProgress = true;

    _showMessage(
      _t(
        'ابتعدت عن الطريق. جارٍ إعادة الحساب...',
        'You left the route. Recalculating...',
      ),
    );

    await _speak(
      _t(
        'أنت خارج المسار، جارٍ إعادة حساب الطريق',
        'You are off route. Recalculating.',
      ),
    );

    try {
      await _calculateRoute(
        _destinationLongitude,
        _destinationLatitude,
      );
    } finally {
      _rerouteInProgress = false;
    }
  }
}

// ============================================================
// FOLLOW VEHICLE DURING NAVIGATION
// ============================================================

Future<void> _followNavigation() async {
  if (!_isNavigating || _navigationUpdateInProgress) {
    return;
  }

  _navigationUpdateInProgress = true;

  try {
    await _moveToCurrentLocation();

    _updateRemainingEstimate();

    await _checkRouteDeviation();

    _updateNavigationInstruction();

  } catch (e) {
    debugPrint('WAYVO navigation update error: $e');
  } finally {
    _navigationUpdateInProgress = false;
  }
}

// ============================================================
// START NAVIGATION
// ============================================================

Future<void> _startNavigation() async {
  if (_destinationName.isEmpty) {
    _showMessage(
      _t(
        'اختر وجهتك أولاً',
        'Choose your destination first',
      ),
    );
    return;
  }

  if (_routeCoordinates.length < 2) {
    _showMessage(
      _t(
        'احسب الطريق أولاً',
        'Calculate the route first',
      ),
    );
    return;
  }

  if (_currentPosition == null) {
    final success = await _checkGps();

    if (!success || _currentPosition == null) {
      return;
    }
  }

  if (!mounted) return;

  setState(() {
    _isNavigating = true;

    _statusMessage = _t(
      'بدأت الرحلة',
      'Navigation started',
    );

    _currentStepIndex = 0;
    _offRouteCount = 0;
  });

  _updateRemainingEstimate();

  if (_routeSteps.isNotEmpty) {
    final first =
        _routeSteps.first['instruction']?.toString() ?? '';

    if (first.isNotEmpty) {
      setState(() {
        _nextInstruction = first;
      });

      await _speak(first);
    }
  } else {
    await _speak(
      _t(
        'بدأت الملاحة إلى $_destinationName',
        'Navigation started to $_destinationName',
      ),
    );
  }

  await _saveTrip();

  await _moveToCurrentLocation();
}

// ============================================================
// STOP NAVIGATION
// ============================================================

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

  await _speak(
    _t(
      'تم إيقاف الملاحة',
      'Navigation stopped',
    ),
  );

  await _moveToCurrentLocation();
}

// ============================================================
// TOGGLE 2D / 3D
// ============================================================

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

// ============================================================
// END PART 3/5
// ============================================================// ============================================================
// PART 4/5 — WAYVO MENU, SETTINGS AND PERSONAL PLACES
// ============================================================

// ============================================================
// COMMON BOTTOM SHEET HANDLE
// ============================================================

Widget _sheetHandle() {
  return Container(
    width: 44,
    height: 5,
    decoration: BoxDecoration(
      color: wayvoMuted.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(20),
    ),
  );
}

// ============================================================
// SAVE TRIPS — LOAD
// ============================================================

Future<void> _loadSavedTrips() async {
  try {
    final prefs = await SharedPreferences.getInstance();

    final list = prefs.getStringList('wayvo_trips') ?? [];

    final trips = <Map<String, dynamic>>[];

    for (final item in list) {
      try {
        final decoded = jsonDecode(item);

        if (decoded is Map) {
          trips.add(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }

    if (!mounted) return;

    setState(() {
      _savedTrips = trips;
    });
  } catch (e) {
    debugPrint('WAYVO trips load error: $e');
  }
}

// ============================================================
// SAVE CURRENT TRIP
// ============================================================

Future<void> _saveTrip() async {
  final current = _currentPosition;

  if (current == null || _destinationName.isEmpty) {
    return;
  }

  final trip = <String, dynamic>{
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
      _savedTrips.map((e) => jsonEncode(e)).toList(),
    );

    if (mounted) {
      setState(() {});
    }
  } catch (e) {
    debugPrint('WAYVO trip save error: $e');
  }
}

// ============================================================
// DELETE SAVED TRIP
// ============================================================

Future<void> _deleteSavedTrip(int index) async {
  if (index < 0 || index >= _savedTrips.length) {
    return;
  }

  _savedTrips.removeAt(index);

  try {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setStringList(
      'wayvo_trips',
      _savedTrips.map((e) => jsonEncode(e)).toList(),
    );
  } catch (e) {
    debugPrint('WAYVO trip delete error: $e');
  }

  if (mounted) {
    setState(() {});
  }
}

// ============================================================
// SAVED TRIPS WINDOW
// ============================================================

void _showSavedTrips() {
  showModalBottomSheet(
    context: context,
    backgroundColor: wayvoPanel,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(26),
      ),
    ),
    builder: (sheetContext) {
      return SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.68,
        child: Column(
          children: [
            const SizedBox(height: 12),

            _sheetHandle(),

            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  const Icon(
                    Icons.route_rounded,
                    color: wayvoGreen,
                    size: 25,
                  ),

                  const SizedBox(width: 12),

                  Expanded(
                    child: Text(
                      _t('الرحلات المحفوظة', 'Saved trips'),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  Text(
                    '${_savedTrips.length}',
                    style: const TextStyle(
                      color: wayvoGreen,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: _savedTrips.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.route_outlined,
                            color: wayvoMuted,
                            size: 55,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _t(
                              'لا توجد رحلات محفوظة حالياً',
                              'No saved trips yet',
                            ),
                            style: const TextStyle(
                              color: wayvoMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: _savedTrips.length,
                      separatorBuilder: (_, __) {
                        return const Divider(
                          color: Colors.white12,
                          height: 1,
                        );
                      },
                      itemBuilder: (context, index) {
                        final trip = _savedTrips[index];

                        return ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: wayvoCard,
                            child: Icon(
                              Icons.navigation_rounded,
                              color: wayvoGreen,
                            ),
                          ),

                          title: Text(
                            trip['destination']?.toString() ?? '',
                            style: const TextStyle(
                              color: wayvoWhite,
                              fontWeight: FontWeight.bold,
                            ),
                          ),

                          subtitle: Text(
                            '${trip['distance'] ?? '--'} • '
                            '${trip['duration'] ?? '--'}',
                            style: const TextStyle(
                              color: wayvoMuted,
                            ),
                          ),

                          trailing: IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Colors.redAccent,
                            ),
                            onPressed: () {
                              _deleteSavedTrip(index);
                            },
                          ),

                          onTap: () {
                            final longitude =
                                trip['destinationLongitude'];

                            final latitude =
                                trip['destinationLatitude'];

                            if (longitude is! num ||
                                latitude is! num) {
                              _showMessage(
                                _t(
                                  'بيانات الرحلة غير صالحة',
                                  'Invalid trip information',
                                ),
                              );
                              return;
                            }

                            Navigator.pop(sheetContext);

                            _selectDestination({
                              'name': trip['destination']?.toString() ?? '',
                              'longitude': longitude.toDouble(),
                              'latitude': latitude.toDouble(),
                            });
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      );
    },
  );
}

// ============================================================
// FAVORITES WINDOW
// ============================================================

void _showFavorites() {
  showModalBottomSheet(
    context: context,
    backgroundColor: wayvoPanel,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(26),
      ),
    ),
    builder: (sheetContext) {
      return SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.65,
        child: Column(
          children: [
            const SizedBox(height: 12),

            _sheetHandle(),

            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  const Icon(
                    Icons.favorite_rounded,
                    color: wayvoGreen,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    _t(
                      'الأماكن المفضلة',
                      'Favorite places',
                    ),
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: _favoritePlaces.isEmpty
                  ? Center(
                      child: Text(
                        _t(
                          'لم تحفظ أي مكان حتى الآن',
                          'No favorite places yet',
                        ),
                        style: const TextStyle(
                          color: wayvoMuted,
                        ),
                      ),
                    )
                  : ListView(
                      children: _favoritePlaces.entries.map((entry) {
                        final key = entry.key;
                        final place = entry.value;

                        return ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: wayvoCard,
                            child: Icon(
                              Icons.location_on,
                              color: wayvoGreen,
                            ),
                          ),

                          title: Text(
                            place['name']?.toString() ?? '',
                            style: const TextStyle(
                              color: wayvoWhite,
                              fontWeight: FontWeight.bold,
                            ),
                          ),

                          subtitle: Text(
                            key,
                            style: const TextStyle(
                              color: wayvoMuted,
                            ),
                          ),

                          trailing: IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Colors.redAccent,
                            ),
                            onPressed: () async {
                              await _removeFavoritePlace(key);

                              if (sheetContext.mounted) {
                                Navigator.pop(sheetContext);
                                _showFavorites();
                              }
                            },
                          ),

                          onTap: () {
                            Navigator.pop(sheetContext);
                            _openFavoritePlace(key);
                          },
                        );
                      }).toList(),
                    ),
            ),
          ],
        ),
      );
    },
  );
}

// ============================================================
// RECENT PLACES WINDOW
// ============================================================

void _showRecentPlaces() {
  showModalBottomSheet(
    context: context,
    backgroundColor: wayvoPanel,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(26),
      ),
    ),
    builder: (sheetContext) {
      return SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.58,
        child: Column(
          children: [
            const SizedBox(height: 12),

            _sheetHandle(),

            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _t(
                        'الأماكن الأخيرة',
                        'Recent places',
                      ),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  TextButton(
                    onPressed: () async {
                      await _clearRecentPlaces();

                      if (sheetContext.mounted) {
                        Navigator.pop(sheetContext);
                      }
                    },
                    child: Text(
                      _t('مسح الكل', 'Clear all'),
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: _recentPlaces.isEmpty
                  ? Center(
                      child: Text(
                        _t(
                          'لا توجد أماكن حديثة',
                          'No recent places',
                        ),
                        style: const TextStyle(
                          color: wayvoMuted,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _recentPlaces.length,
                      itemBuilder: (context, index) {
                        final place = _recentPlaces[index];

                        return ListTile(
                          leading: const Icon(
                            Icons.history,
                            color: wayvoGreen,
                          ),
                          title: Text(
                            place['name']?.toString() ?? '',
                            style: const TextStyle(
                              color: wayvoWhite,
                            ),
                          ),
                          trailing: const Icon(
                            Icons.arrow_forward_ios,
                            color: wayvoMuted,
                            size: 15,
                          ),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            _selectDestination(place);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      );
    },
  );
}

// ============================================================
// QUICK HOME / WORK / FAMILY / FRIEND BUTTON
// ============================================================

Widget _quickPlaceButton(
  String key,
  String label,
  IconData icon,
) {
  final saved = _favoritePlaces.containsKey(key);

  return Expanded(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _openFavoritePlace(key),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 49,
              height: 49,
              decoration: BoxDecoration(
                color: saved ? wayvoGreen : wayvoCard,
                borderRadius: BorderRadius.circular(16),
                boxShadow: saved
                    ? [
                        BoxShadow(
                          color: wayvoGreen.withValues(alpha: 0.20),
                          blurRadius: 12,
                        ),
                      ]
                    : [],
              ),
              child: Icon(
                icon,
                color: saved ? wayvoBackground : wayvoGreen,
                size: 24,
              ),
            ),

            const SizedBox(height: 7),

            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: wayvoWhite,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ============================================================
// PROFESSIONAL ROUND MAP BUTTON
// ============================================================

Widget _roundButton({
  required IconData icon,
  required String tooltip,
  required VoidCallback onTap,
}) {
  return Material(
    color: wayvoPanel.withValues(alpha: 0.97),
    elevation: 5,
    borderRadius: BorderRadius.circular(17),
    child: InkWell(
      borderRadius: BorderRadius.circular(17),
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: SizedBox(
          width: 49,
          height: 49,
          child: Icon(
            icon,
            color: wayvoGreen,
            size: 23,
          ),
        ),
      ),
    ),
  );
}

// ============================================================
// SPEED CARD
// ============================================================

Widget _speedCard() {
  return Container(
    padding: const EdgeInsets.symmetric(
      horizontal: 18,
      vertical: 12,
    ),
    decoration: BoxDecoration(
      color: wayvoPanel.withValues(alpha: 0.97),
      borderRadius: BorderRadius.circular(17),
      border: Border.all(
        color: wayvoGreen.withValues(alpha: 0.35),
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.20),
          blurRadius: 15,
        ),
      ],
    ),
    child: Column(
      children: [
        Text(
          _speedKmh.toStringAsFixed(0),
          style: const TextStyle(
            color: wayvoWhite,
            fontSize: 28,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          _t('كم/ساعة', 'km/h'),
          style: const TextStyle(
            color: wayvoGreen,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    ),
  );
}

// ============================================================
// MENU ACTION ITEM
// ============================================================

Widget _menuAction({
  required IconData icon,
  required String title,
  required VoidCallback onTap,
  String? subtitle,
}) {
  return ListTile(
    contentPadding: const EdgeInsets.symmetric(
      horizontal: 23,
      vertical: 5,
    ),
    leading: Icon(
      icon,
      color: wayvoWhite,
      size: 25,
    ),
    title: Text(
      title,
      style: const TextStyle(
        color: wayvoWhite,
        fontSize: 16,
        fontWeight: FontWeight.w500,
      ),
    ),
    subtitle: subtitle == null
        ? null
        : Text(
            subtitle,
            style: const TextStyle(
              color: wayvoMuted,
              fontSize: 12,
            ),
          ),
    trailing: const Icon(
      Icons.chevron_right,
      color: wayvoMuted,
    ),
    onTap: onTap,
  );
}

// ============================================================
// MAIN WAYVO DRAWER
// ============================================================

Widget _buildWayvoDrawer() {
  return Drawer(
    width: 315,
    backgroundColor: wayvoPanel,
    child: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    22,
                    28,
                    22,
                    22,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 58,
                            height: 58,
                            decoration: BoxDecoration(
                              color: wayvoGreen,
                              borderRadius: BorderRadius.circular(19),
                            ),
                            child: const Icon(
                              Icons.navigation_rounded,
                              color: wayvoBackground,
                              size: 33,
                            ),
                          ),

                          const SizedBox(width: 14),

                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'WAYVO',
                                style: TextStyle(
                                  color: wayvoGreen,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.5,
                                ),
                              ),
                              Text(
                                _t(
                                  'الملاحة الذكية',
                                  'Smart Navigation',
                                ),
                                style: const TextStyle(
                                  color: wayvoMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),

                          const Spacer(),

                          IconButton(
                            onPressed: () {
                              Navigator.pop(context);
                            },
                            icon: const Icon(
                              Icons.close,
                              color: wayvoMuted,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 22),

                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: wayvoCard,
                          borderRadius: BorderRadius.circular(17),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.person_outline,
                              color: wayvoGreen,
                              size: 28,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _t(
                                      'مرحباً بك في WAYVO',
                                      'Welcome to WAYVO',
                                    ),
                                    style: const TextStyle(
                                      color: wayvoWhite,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    _t(
                                      'رحلتك تبدأ من هنا',
                                      'Your journey starts here',
                                    ),
                                    style: const TextStyle(
                                      color: wayvoMuted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const Divider(color: Colors.white12),

                _menuAction(
                  icon: Icons.calendar_month_rounded,
                  title: _t(
                    'خطط لمشوارك القادم',
                    'Plan your next trip',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _showSavedTrips();
                  },
                ),

                _menuAction(
                  icon: Icons.mail_outline_rounded,
                  title: _t('البريد الوارد', 'Inbox'),
                  onTap: () {
                    Navigator.pop(context);
                    _showInbox();
                  },
                ),

                _menuAction(
                  icon: Icons.settings_outlined,
                  title: _t('الإعدادات', 'Settings'),
                  onTap: () {
                    Navigator.pop(context);
                    _showSettingsScreen();
                  },
                ),

                _menuAction(
                  icon: Icons.help_outline_rounded,
                  title: _t(
                    'المساعدة والاقتراحات',
                    'Help and suggestions',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _showHelpScreen();
                  },
                ),

                _menuAction(
                  icon: Icons.power_settings_new,
                  title: _t('إيقاف', 'Exit'),
                  onTap: () {
                    Navigator.pop(context);
                    _showExitDialog();
                  },
                ),

                const Divider(color: Colors.white12),

                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 23,
                    vertical: 10,
                  ),
                  child: Text(
                    _t('أماكنك', 'Your places'),
                    style: const TextStyle(
                      color: wayvoGreen,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),

                _menuAction(
                  icon: Icons.home_outlined,
                  title: _t('المنزل', 'Home'),
                  subtitle: _favoritePlaces['home']?['name']?.toString(),
                  onTap: () {
                    Navigator.pop(context);
                    _openFavoritePlace('home');
                  },
                ),

                _menuAction(
                  icon: Icons.work_outline,
                  title: _t('العمل', 'Work'),
                  subtitle: _favoritePlaces['work']?['name']?.toString(),
                  onTap: () {
                    Navigator.pop(context);
                    _openFavoritePlace('work');
                  },
                ),

                _menuAction(
                  icon: Icons.favorite_border,
                  title: _t(
                    'الأماكن المفضلة',
                    'Favorite places',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _showFavorites();
                  },
                ),

                _menuAction(
                  icon: Icons.history,
                  title: _t(
                    'الأماكن الأخيرة',
                    'Recent places',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _showRecentPlaces();
                  },
                ),

                _menuAction(
                  icon: Icons.route_outlined,
                  title: _t(
                    'الرحلات المحفوظة',
                    'Saved trips',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _showSavedTrips();
                  },
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              'WAYVO Navigation • 1.0.0',
              style: TextStyle(
                color: wayvoMuted.withValues(alpha: 0.65),
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

// ============================================================
// SETTINGS SCREEN — WAZE INSPIRED
// ============================================================

void _showSettingsScreen() {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: wayvoPanel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(25),
      ),
    ),
    builder: (sheetContext) {
      return SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.94,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                    },
                    icon: const Icon(
                      Icons.arrow_back,
                      color: wayvoWhite,
                    ),
                  ),

                  Expanded(
                    child: Text(
                      _t('الإعدادات', 'Settings'),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontSize: 21,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  IconButton(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                    },
                    icon: const Icon(
                      Icons.close,
                      color: wayvoMuted,
                    ),
                  ),
                ],
              ),
            ),

            const Divider(
              color: Colors.white12,
              height: 1,
            ),

            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  _settingsCategory(
                    _t('عام', 'General'),
                  ),

                  _settingsTile(
                    icon: Icons.language,
                    color: const Color(0xFF28C9D7),
                    title: _t('اللغة', 'Language'),
                    subtitle: _isArabic ? 'العربية' : 'English',
                    onTap: () {
                      _showLanguageDialog();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.map,
                    color: const Color(0xFF20B77A),
                    title: _t('عرض الخريطة', 'Map display'),
                    subtitle: _darkTheme
                        ? _t('الوضع الداكن', 'Dark mode')
                        : _t('الوضع الفاتح', 'Light mode'),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await _changeMapStyle();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.volume_up,
                    color: const Color(0xFF21B8E8),
                    title: _t('الأصوات', 'Sounds'),
                    subtitle: _voiceEnabled
                        ? _t('التوجيه الصوتي مفعل', 'Voice enabled')
                        : _t('التوجيه الصوتي متوقف', 'Voice disabled'),
                    onTap: () {
                      _showSoundSettings();
                    },
                  ),

                  _settingsCategory(
                    _t('تفضيلات القيادة', 'Driving preferences'),
                  ),

                  _settingsTile(
                    icon: Icons.alt_route,
                    color: const Color(0xFF4E8DF5),
                    title: _t('التنقل', 'Navigation'),
                    subtitle: _t(
                      'وحدات المسافة والمسارات',
                      'Distance units and routes',
                    ),
                    onTap: () {
                      _showNavigationSettings();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.directions_car,
                    color: const Color(0xFF16BCE4),
                    title: _t('تفاصيل المركبة', 'Vehicle details'),
                    subtitle: _t(
                      'إعدادات المركبة',
                      'Vehicle preferences',
                    ),
                    onTap: () {
                      _showVehicleSettings();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.local_offer_outlined,
                    color: const Color(0xFF777777),
                    title: _t(
                      'تصاريح Toll و HOV',
                      'Toll and HOV permits',
                    ),
                    subtitle: _t(
                      'إعدادات الطرق والرسوم',
                      'Road and toll preferences',
                    ),
                    onTap: () {
                      _showTollInformation();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.notifications_active,
                    color: const Color(0xFFFF8A00),
                    title: _t(
                      'التنبيهات والبلاغات',
                      'Alerts and reports',
                    ),
                    subtitle: _t(
                      'تنبيهات الطريق',
                      'Road alerts',
                    ),
                    onTap: () {
                      _showAlertSettings();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.music_note,
                    color: const Color(0xFFE83C9B),
                    title: _t('مشغل الصوتيات', 'Audio player'),
                    subtitle: _t(
                      'خيارات الصوت',
                      'Audio options',
                    ),
                    onTap: () {
                      _showMessage(
                        _t(
                          'إعدادات مشغل الصوتيات قيد التطوير',
                          'Audio player settings are being developed',
                        ),
                      );
                    },
                  ),

                  _settingsCategory(
                    _t('الإشعارات', 'Notifications'),
                  ),

                  _settingsTile(
                    icon: Icons.notifications,
                    color: const Color(0xFFB94DE2),
                    title: _t('الإشعارات', 'Notifications'),
                    subtitle: _t(
                      'إعدادات التنبيهات',
                      'Notification preferences',
                    ),
                    onTap: () {
                      _showAlertSettings();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.event_available,
                    color: const Color(0xFF22B9E6),
                    title: _t(
                      'الرحلات المخطط لها',
                      'Planned drives',
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _showSavedTrips();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.alarm,
                    color: const Color(0xFFE53945),
                    title: _t('التذكيرات', 'Reminders'),
                    onTap: () {
                      _showReminders();
                    },
                  ),

                  _settingsCategory(
                    _t('الحساب', 'Account'),
                  ),

                  _settingsTile(
                    icon: Icons.person,
                    color: const Color(0xFF358B9B),
                    title: _t('الحساب والدخول', 'Account and login'),
                    onTap: () {
                      _showAccountInformation();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.security,
                    color: const Color(0xFF16BCE4),
                    title: _t('الخصوصية', 'Privacy'),
                    onTap: () {
                      _showPrivacyInformation();
                    },
                  ),

                  _settingsCategory(
                    _t('حول WAYVO', 'About WAYVO'),
                  ),

                  _settingsTile(
                    icon: Icons.info_outline,
                    color: const Color(0xFF20B9DC),
                    title: _t('حول التطبيق', 'About'),
                    subtitle: 'WAYVO Navigation 1.0.0',
                    onTap: () {
                      _showAboutDialog();
                    },
                  ),

                  _settingsTile(
                    icon: Icons.favorite,
                    color: const Color(0xFFE83C9B),
                    title: _t(
                      'ادعُ صديقاً',
                      'Invite a friend',
                    ),
                    onTap: () {
                      _showMessage(
                        _t(
                          'ميزة دعوة الأصدقاء قيد التطوير',
                          'Invite friends is being developed',
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 25),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

// ============================================================
// SETTINGS CATEGORY HEADER
// ============================================================

Widget _settingsCategory(String title) {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(22, 23, 22, 12),
    color: wayvoBackground,
    child: Text(
      title,
      style: const TextStyle(
        color: wayvoMuted,
        fontSize: 14,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}

// ============================================================
// SETTINGS TILE
// ============================================================

Widget _settingsTile({
  required IconData icon,
  required Color color,
  required String title,
  String? subtitle,
  required VoidCallback onTap,
}) {
  return Material(
    color: wayvoPanel,
    child: InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 13,
        ),
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Colors.white10,
              width: 0.7,
            ),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 49,
              height: 49,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: 0.20),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Icon(
                icon,
                color: Colors.white,
                size: 25,
              ),
            ),

            const SizedBox(width: 19),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),

                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: wayvoMuted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            const Icon(
              Icons.chevron_right,
              color: wayvoMuted,
            ),
          ],
        ),
      ),
    ),
  );
}

// ============================================================
// LANGUAGE SETTINGS
// ============================================================

void _showLanguageDialog() {
  showModalBottomSheet(
    context: context,
    backgroundColor: wayvoPanel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(24),
      ),
    ),
    builder: (sheetContext) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            _sheetHandle(),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                _t('اختر اللغة', 'Choose language'),
                style: const TextStyle(
                  color: wayvoWhite,
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),

            RadioListTile<bool>(
              value: true,
              groupValue: _isArabic,
              activeColor: wayvoGreen,
              title: const Text(
                'العربية',
                style: TextStyle(color: wayvoWhite),
              ),
              onChanged: (value) async {
                if (value == null) return;

                setState(() => _isArabic = value);

                await _saveAppSettings();
                await _configureVoice();

                if (sheetContext.mounted) {
                  Navigator.pop(sheetContext);
                }
              },
            ),

            RadioListTile<bool>(
              value: false,
              groupValue: _isArabic,
              activeColor: wayvoGreen,
              title: const Text(
                'English',
                style: TextStyle(color: wayvoWhite),
              ),
              onChanged: (value) async {
                if (value == null) return;

                setState(() => _isArabic = value);

                await _saveAppSettings();
                await _configureVoice();

                if (sheetContext.mounted) {
                  Navigator.pop(sheetContext);
                }
              },
            ),

            const SizedBox(height: 15),
          ],
        ),
      );
    },
  );
}

// ============================================================
// SOUND SETTINGS
// ============================================================

void _showSoundSettings() {
  showModalBottomSheet(
    context: context,
    backgroundColor: wayvoPanel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(24),
      ),
    ),
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (context, updateSheet) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _sheetHandle(),
                  const SizedBox(height: 20),

                  Text(
                    _t('الأصوات', 'Sounds'),
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  SwitchListTile(
                    value: _voiceEnabled,
                    activeThumbColor: wayvoGreen,
                    title: Text(
                      _t('التوجيه الصوتي', 'Voice guidance'),
                      style: const TextStyle(
                        color: wayvoWhite,
                      ),
                    ),
                    onChanged: (value) async {
                      setState(() => _voiceEnabled = value);
                      updateSheet(() {});

                      await _saveAppSettings();

                      if (value) {
                        await _configureVoice();
                      } else {
                        await _tts.stop();
                      }
                    },
                  ),

                  ListTile(
                    leading: const Icon(
                      Icons.volume_up,
                      color: wayvoGreen,
                    ),
                    title: Text(
                      _t('اختبار الصوت', 'Test voice'),
                      style: const TextStyle(
                        color: wayvoWhite,
                      ),
                    ),
                    onTap: () {
                      _speak(
                        _t(
                          'مرحباً بك في نظام الملاحة WAYVO',
                          'Welcome to WAYVO navigation',
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 15),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

// ============================================================
// NAVIGATION PREFERENCES
// ============================================================

void _showNavigationSettings() {
  showModalBottomSheet(
    context: context,
    backgroundColor: wayvoPanel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(24),
      ),
    ),
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (context, updateSheet) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _sheetHandle(),
                  const SizedBox(height: 20),

                  Text(
                    _t('تفضيلات التنقل', 'Navigation preferences'),
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  SwitchListTile(
                    value: _useKilometers,
                    activeThumbColor: wayvoGreen,
                    title: Text(
                      _t('الكيلومترات', 'Kilometers'),
                      style: const TextStyle(
                        color: wayvoWhite,
                      ),
                    ),
                    subtitle: Text(
                      _t(
                        'إيقاف الخيار لاستخدام الأميال',
                        'Turn off to use miles',
                      ),
                      style: const TextStyle(
                        color: wayvoMuted,
                      ),
                    ),
                    onChanged: (value) async {
                      setState(() => _useKilometers = value);
                      updateSheet(() {});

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

                  const SizedBox(height: 15),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

// ============================================================
// VEHICLE SETTINGS
// ============================================================

void _showVehicleSettings() {
  showModalBottomSheet(
    context: context,
    backgroundColor: wayvoPanel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(24),
      ),
    ),
    builder: (sheetContext) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _sheetHandle(),
              const SizedBox(height: 20),

              const Icon(
                Icons.directions_car,
                color: wayvoGreen,
                size: 45,
              ),

              const SizedBox(height: 12),

              Text(
                _t(
                  'تفاصيل المركبة',
                  'Vehicle details',
                ),
                style: const TextStyle(
                  color: wayvoWhite,
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 10),

              Text(
                _t(
                  'سيتم إضافة إعدادات نوع المركبة وارتفاعها ووزنها في تحديث قادم.',
                  'Vehicle type, height and weight settings will be added in a future update.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: wayvoMuted,
                  height: 1.6,
                ),
              ),

              const SizedBox(height: 20),
            ],
          ),
        ),
      );
    },
  );
}

// ============================================================
// TOLL INFORMATION
// ============================================================

void _showTollInformation() {
  _showInformationDialog(
    title: _t(
      'تصاريح الطرق والرسوم',
      'Toll and road permits',
    ),
    message: _t(
      'إعدادات تصاريح الطرق المدفوعة و HOV غير مفعلة حالياً في WAYVO.',
      'Toll road and HOV permit preferences are not currently enabled in WAYVO.',
    ),
    icon: Icons.local_offer_outlined,
  );
}

// ============================================================
// ALERT SETTINGS
// ============================================================

void _showAlertSettings() {
  _showInformationDialog(
    title: _t(
      'التنبيهات والبلاغات',
      'Alerts and reports',
    ),
    message: _t(
      'سيتم تطوير تنبيهات الحوادث والازدحام ومخاطر الطريق ضمن تحديثات WAYVO القادمة.',
      'Accident, traffic and road hazard alerts are planned for future WAYVO updates.',
    ),
    icon: Icons.notifications_active,
  );
}

// ============================================================
// REMINDERS
// ============================================================

void _showReminders() {
  _showInformationDialog(
    title: _t('التذكيرات', 'Reminders'),
    message: _t(
      'ميزة التذكيرات والرحلات المجدولة قيد التطوير.',
      'Reminders and scheduled trips are being developed.',
    ),
    icon: Icons.alarm,
  );
}

// ============================================================
// INBOX
// ============================================================

void _showInbox() {
  _showInformationDialog(
    title: _t('البريد الوارد', 'Inbox'),
    message: _t(
      'لا توجد رسائل جديدة حالياً.',
      'There are no new messages.',
    ),
    icon: Icons.mail_outline,
  );
}

// ============================================================
// HELP
// ============================================================

void _showHelpScreen() {
  _showInformationDialog(
    title: _t(
      'المساعدة والاقتراحات',
      'Help and suggestions',
    ),
    message: _t(
      'يمكنك استخدام البحث لاختيار وجهتك، ثم مراجعة المسار والضغط على ابدأ الملاحة. يمكنك إرسال اقتراحاتك لتطوير WAYVO.',
      'Search for a destination, review the route, then press Start Navigation. Your feedback can help improve WAYVO.',
    ),
    icon: Icons.help_outline,
  );
}

// ============================================================
// ACCOUNT INFORMATION
// ============================================================

void _showAccountInformation() {
  _showInformationDialog(
    title: _t('الحساب والدخول', 'Account and login'),
    message: _t(
      'إدارة الحساب وتسجيل الدخول ستتم إضافتهما عند تجهيز نظام حسابات WAYVO.',
      'Account management and login will be added when the WAYVO account system is ready.',
    ),
    icon: Icons.person_outline,
  );
}

// ============================================================
// PRIVACY INFORMATION
// ============================================================

void _showPrivacyInformation() {
  _showInformationDialog(
    title: _t('الخصوصية', 'Privacy'),
    message: _t(
      'يستخدم WAYVO موقع جهازك لتحديد موقعك وتوجيهك إلى وجهتك. يمكنك التحكم بأذونات الموقع من إعدادات الهاتف.',
      'WAYVO uses your device location to determine your position and guide you. You can manage location permissions in your phone settings.',
    ),
    icon: Icons.security,
  );
}

// ============================================================
// ABOUT WAYVO
// ============================================================

void _showAboutDialog() {
  _showInformationDialog(
    title: _t('حول WAYVO', 'About WAYVO'),
    message: _t(
      'WAYVO نظام ملاحة ذكي يهدف إلى توفير تجربة قيادة حديثة وسهلة داخل العراق.',
      'WAYVO is a smart navigation system designed to provide a modern driving experience in Iraq.',
    ),
    icon: Icons.navigation_rounded,
  );
}

// ============================================================
// GENERAL INFORMATION DIALOG
// ============================================================

void _showInformationDialog({
  required String title,
  required String message,
  required IconData icon,
}) {
  showDialog(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: wayvoPanel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        title: Row(
          children: [
            Icon(
              icon,
              color: wayvoGreen,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: wayvoWhite,
                  fontSize: 17,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(
            color: wayvoMuted,
            height: 1.6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
            },
            child: Text(
              _t('إغلاق', 'Close'),
            ),
          ),
        ],
      );
    },
  );
}

// ============================================================
// EXIT CONFIRMATION
// ============================================================

void _showExitDialog() {
  showDialog(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: wayvoPanel,
        title: Text(
          _t('إيقاف WAYVO', 'Exit WAYVO'),
          style: const TextStyle(
            color: wayvoWhite,
          ),
        ),
        content: Text(
          _t(
            'هل تريد إيقاف الملاحة الحالية؟',
            'Do you want to stop the current navigation?',
          ),
          style: const TextStyle(
            color: wayvoMuted,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
            },
            child: Text(
              _t('إلغاء', 'Cancel'),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(dialogContext);
              await _stopNavigation();
            },
            child: Text(
              _t('إيقاف الملاحة', 'Stop navigation'),
            ),
          ),
        ],
      );
    },
  );
}

// ============================================================
// END PART 4/5
// ============================================================// ============================================================
// WAYVO - PART 5/5
// HOME SCREEN + SEARCH SHEET + ROUTE PREVIEW + NAVIGATION UI
// ============================================================

Widget _buildHomeAction(
  IconData icon,
  String label,
  VoidCallback onTap,
) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(16),
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 8),
      decoration: BoxDecoration(
        color: wayvoCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.18),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: wayvoGreen, size: 23),
          const SizedBox(height: 7),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );
}

// ------------------------------------------------------------
// HOME SEARCH SHEET
// ------------------------------------------------------------

Widget _buildHomeSearchSheet() {
  if (_isNavigating) return const SizedBox.shrink();

  return DraggableScrollableSheet(
    controller: _searchSheetController,
    initialChildSize: 0.29,
    minChildSize: 0.19,
    maxChildSize: 0.78,
    snap: true,
    snapSizes: const [0.29, 0.52, 0.78],
    builder: (context, scrollController) {
      return Container(
        decoration: BoxDecoration(
          color: wayvoBackground,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(26),
          ),
          border: Border.all(
            color: wayvoGreen.withValues(alpha: 0.25),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 22,
              offset: const Offset(0, -5),
            ),
          ],
        ),
        child: ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: [
            _sheetHandle(),
            const SizedBox(height: 13),

            Row(
              children: [
                Expanded(
                  child: Text(
                    _t('إلى أين تريد الذهاب؟', 'Where do you want to go?'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _t('حفظ مكان', 'Save place'),
                  onPressed: _showSaveFavoriteDialog,
                  icon: const Icon(
                    Icons.bookmark_add_outlined,
                    color: wayvoGreen,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 10),

            Container(
              decoration: BoxDecoration(
                color: wayvoCard,
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                  color: wayvoGreen.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 13),
                    child: Icon(
                      Icons.search,
                      color: wayvoGreen,
                      size: 24,
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _searchDestination(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        hintText: _t(
                          'ابحث عن مدينة أو شارع أو مكان',
                          'Search city, street or place',
                        ),
                        hintStyle: TextStyle(
                          color: wayvoMuted.withValues(alpha: 0.7),
                          fontSize: 13,
                        ),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _isSearching ? null : _searchDestination,
                    icon: _isSearching
                        ? const SizedBox(
                            width: 19,
                            height: 19,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: wayvoGreen,
                            ),
                          )
                        : const Icon(
                            Icons.arrow_forward_rounded,
                            color: wayvoGreen,
                          ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            Text(
              _t('أماكنك السريعة', 'Your quick places'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 11),

            Row(
              children: [
                Expanded(
                  child: _quickPlaceButton(
                    'home',
                    _t('المنزل', 'Home'),
                    Icons.home_rounded,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _quickPlaceButton(
                    'work',
                    _t('العمل', 'Work'),
                    Icons.work_rounded,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _buildHomeAction(
                    Icons.bookmark_rounded,
                    _t('المفضلة', 'Favorites'),
                    _showFavorites,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 21),

            Row(
              children: [
                Expanded(
                  child: Text(
                    _t('الأماكن المحفوظة', 'Saved places'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _showFavorites,
                  child: Text(
                    _t('عرض الكل', 'See all'),
                    style: const TextStyle(
                      color: wayvoGreen,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),

            if (_favoritePlaces.isEmpty)
              _emptyHomeMessage(
                Icons.bookmark_border_rounded,
                _t(
                  'لم تحفظ أي مكان بعد. أضف منزلك أو عملك.',
                  'No saved places yet. Add your home or work.',
                ),
              )
            else
              ..._favoritePlaces.entries.take(4).map((entry) {
                final key = entry.key;
                final place = entry.value;
                final name = place['name']?.toString() ?? key;

                return _placeListTile(
                  icon: key == 'home'
                      ? Icons.home_rounded
                      : key == 'work'
                          ? Icons.work_rounded
                          : Icons.bookmark_rounded,
                  title: name,
                  subtitle: _t('مكان محفوظ', 'Saved place'),
                  onTap: () => _openFavoritePlace(key),
                );
              }),

            const SizedBox(height: 16),

            Row(
              children: [
                Expanded(
                  child: Text(
                    _t('عمليات البحث الأخيرة', 'Recent places'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (_recentPlaces.isNotEmpty)
                  TextButton(
                    onPressed: _clearRecentPlaces,
                    child: Text(
                      _t('مسح', 'Clear'),
                      style: const TextStyle(
                        color: wayvoMuted,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),

            if (_recentPlaces.isEmpty)
              _emptyHomeMessage(
                Icons.history_rounded,
                _t(
                  'ستظهر هنا الأماكن التي تبحث عنها.',
                  'Places you search for will appear here.',
                ),
              )
            else
              ..._recentPlaces.take(5).map((place) {
                return _placeListTile(
                  icon: Icons.history_rounded,
                  title: place['name']?.toString() ?? '',
                  subtitle: place['placeName']?.toString() ??
                      _t('بحث سابق', 'Previous search'),
                  onTap: () => _selectDestination(place),
                );
              }),

            const SizedBox(height: 15),

            Row(
              children: [
                Expanded(
                  child: _buildHomeAction(
                    Icons.route_rounded,
                    _t('رحلاتي', 'My trips'),
                    _showSavedTrips,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildHomeAction(
                    Icons.settings_rounded,
                    _t('الإعدادات', 'Settings'),
                    _showSettingsScreen,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildHomeAction(
                    Icons.help_outline_rounded,
                    _t('المساعدة', 'Help'),
                    _showHelpScreen,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

// ------------------------------------------------------------
// HOME SHEET HELPERS
// ------------------------------------------------------------

Widget _emptyHomeMessage(IconData icon, String message) {
  return Container(
    padding: const EdgeInsets.all(15),
    margin: const EdgeInsets.only(top: 5),
    decoration: BoxDecoration(
      color: wayvoCard.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      children: [
        Icon(icon, color: wayvoMuted, size: 21),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: TextStyle(
              color: wayvoMuted.withValues(alpha: 0.85),
              fontSize: 12,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _placeListTile({
  required IconData icon,
  required String title,
  required String subtitle,
  required VoidCallback onTap,
}) {
  return ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 5),
    leading: Container(
      width: 39,
      height: 39,
      decoration: BoxDecoration(
        color: wayvoGreen.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: wayvoGreen, size: 21),
    ),
    title: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
    subtitle: Text(
      subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: wayvoMuted.withValues(alpha: 0.7),
        fontSize: 11,
      ),
    ),
    trailing: const Icon(
      Icons.chevron_right_rounded,
      color: wayvoMuted,
    ),
    onTap: onTap,
  );
}

// ------------------------------------------------------------
// SAVE FAVORITE PLACE
// ------------------------------------------------------------

void _showSaveFavoriteDialog() {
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
      final choices = <Map<String, dynamic>>[
        {
          'key': 'home',
          'label': _t('المنزل', 'Home'),
          'icon': Icons.home_rounded,
        },
        {
          'key': 'work',
          'label': _t('العمل', 'Work'),
          'icon': Icons.work_rounded,
        },
        {
          'key': 'family',
          'label': _t('العائلة', 'Family'),
          'icon': Icons.family_restroom_rounded,
        },
        {
          'key': 'friend',
          'label': _t('صديق', 'Friend'),
          'icon': Icons.person_pin_circle_rounded,
        },
      ];

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 25),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _sheetHandle(),
              const SizedBox(height: 15),
              Text(
                _t('حفظ مكان جديد', 'Save a new place'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _t(
                  'اختر نوع المكان الذي تريد حفظه.',
                  'Choose the type of place you want to save.',
                ),
                style: TextStyle(
                  color: wayvoMuted.withValues(alpha: 0.8),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 15),
              ...choices.map((choice) {
                return ListTile(
                  leading: Icon(
                    choice['icon'] as IconData,
                    color: wayvoGreen,
                  ),
                  title: Text(
                    choice['label'] as String,
                    style: const TextStyle(color: Colors.white),
                  ),
                  trailing: const Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: wayvoMuted,
                    size: 15,
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _saveFavoritePlace(choice['key'] as String);
                  },
                );
              }),
            ],
          ),
        ),
      );
    },
  );
}

// ------------------------------------------------------------
// ROUTE PREVIEW AND ROUTE ALTERNATIVES
// ------------------------------------------------------------

Widget _buildRoutePreview() {
  if (_routeOptions.isEmpty ||
      _routeCoordinates.length < 2 ||
      _isNavigating) {
    return const SizedBox.shrink();
  }

  return Container(
    margin: const EdgeInsets.symmetric(horizontal: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: wayvoBackground,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(
        color: wayvoGreen.withValues(alpha: 0.35),
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.25),
          blurRadius: 15,
          offset: const Offset(0, 4),
        ),
      ],
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Icon(
              Icons.flag_rounded,
              color: wayvoGreen,
              size: 21,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                _destinationName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () {
                setState(() {
                  _routeOptions.clear();
                  _routeCoordinates.clear();
                  _routeSteps.clear();
                  _destinationName = '';
                });
              },
              icon: const Icon(
                Icons.close_rounded,
                color: wayvoMuted,
                size: 19,
              ),
            ),
          ],
        ),

        const SizedBox(height: 8),

        if (_routeOptions.length > 1)
          SizedBox(
            height: 62,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _routeOptions.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final route = _routeOptions[index];
                final distance =
                    (route['distance'] as num?)?.toDouble() ?? 0;
                final duration =
                    (route['duration'] as num?)?.toDouble() ?? 0;
                final selected = index == _selectedRouteIndex;

                return InkWell(
                  onTap: () => _applySelectedRoute(index),
                  borderRadius: BorderRadius.circular(13),
                  child: Container(
                    width: 132,
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: selected
                          ? wayvoGreen.withValues(alpha: 0.18)
                          : wayvoCard,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: selected
                            ? wayvoGreen
                            : wayvoMuted.withValues(alpha: 0.15),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          _t(
                            'المسار ${index + 1}',
                            'Route ${index + 1}',
                          ),
                          style: TextStyle(
                            color: selected ? wayvoGreen : Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${(distance / 1000).toStringAsFixed(1)} km  •  ${(duration / 60).round()} min',
                          style: const TextStyle(
                            color: wayvoMuted,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          )
        else
          Row(
            children: [
              const Icon(
                Icons.route_rounded,
                color: wayvoGreen,
                size: 19,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$_distanceText  •  $_durationText',
                  style: const TextStyle(
                    color: wayvoMuted,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),

        const SizedBox(height: 11),

        SizedBox(
          width: double.infinity,
          height: 47,
          child: ElevatedButton.icon(
            onPressed: _startNavigation,
            icon: const Icon(Icons.navigation_rounded),
            label: Text(
              _t('ابدأ الملاحة', 'Start navigation'),
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: wayvoGreen,
              foregroundColor: wayvoBackground,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------
// ACTIVE NAVIGATION PANEL
// ------------------------------------------------------------

Widget _buildNavigationPanel() {
  if (!_isNavigating) return const SizedBox.shrink();

  return Positioned(
    left: 12,
    right: 12,
    top: MediaQuery.of(context).padding.top + 72,
    child: Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: wayvoBackground,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.4),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 18,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.navigation_rounded,
                color: wayvoGreen,
                size: 25,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _nextInstruction.isEmpty
                      ? _t('تابع السير على المسار', 'Continue on route')
                      : _nextInstruction,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Text(
                _maneuverDistanceText,
                style: const TextStyle(
                  color: wayvoGreen,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),

          const SizedBox(height: 13),
          Divider(color: wayvoMuted.withValues(alpha: 0.2)),
          const SizedBox(height: 7),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _navigationInfo(
                Icons.route_rounded,
                _t('المتبقي', 'Remaining'),
                _distanceText,
              ),
              _navigationInfo(
                Icons.schedule_rounded,
                _t('الوقت', 'Time'),
                _durationText,
              ),
              _navigationInfo(
                Icons.flag_rounded,
                _t('الوصول', 'Arrival'),
                _arrivalTimeText,
              ),
            ],
          ),

          const SizedBox(height: 13),

          SizedBox(
            width: double.infinity,
            height: 43,
            child: OutlinedButton.icon(
              onPressed: _stopNavigation,
              icon: const Icon(Icons.stop_circle_outlined),
              label: Text(_t('إنهاء الملاحة', 'End navigation')),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.redAccent,
                side: BorderSide(
                  color: Colors.redAccent.withValues(alpha: 0.65),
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
  );
}

Widget _navigationInfo(
  IconData icon,
  String label,
  String value,
) {
  return Expanded(
    child: Column(
      children: [
        Icon(icon, color: wayvoGreen, size: 19),
        const SizedBox(height: 5),
        Text(
          label,
          style: TextStyle(
            color: wayvoMuted.withValues(alpha: 0.75),
            fontSize: 10,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------
// MAP CONTROLS
// ------------------------------------------------------------

Widget _buildMapControls() {
  if (!_showMapControls) return const SizedBox.shrink();

  final screenHeight = MediaQuery.of(context).size.height;
  final panelOffset = _isNavigating
      ? 25.0
      : screenHeight * _searchPanelSize + 18;

  return Positioned(
    right: 14,
    bottom: panelOffset,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _mapControlButton(
          icon: _is3D ? Icons.view_in_ar : Icons.map_outlined,
          tooltip: _is3D ? '2D' : '3D',
          onTap: _toggle3D,
        ),
        const SizedBox(height: 10),
        _mapControlButton(
          icon: Icons.my_location_rounded,
          tooltip: _t('موقعي', 'My location'),
          onTap: _moveToCurrentLocation,
        ),
        const SizedBox(height: 10),
        _mapControlButton(
          icon: Icons.route_rounded,
          tooltip: _t('رحلاتي', 'My trips'),
          onTap: _showSavedTrips,
        ),
      ],
    ),
  );
}

Widget _mapControlButton({
  required IconData icon,
  required String tooltip,
  required VoidCallback onTap,
}) {
  return Material(
    color: wayvoBackground,
    borderRadius: BorderRadius.circular(15),
    elevation: 5,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(15),
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: 47,
          height: 47,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: wayvoGreen.withValues(alpha: 0.3),
            ),
          ),
          child: Icon(
            icon,
            color: wayvoGreen,
            size: 22,
          ),
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------
// TOP BAR
// ------------------------------------------------------------

Widget _buildTopBar() {
  return Positioned(
    top: MediaQuery.of(context).padding.top + 8,
    left: 13,
    right: 13,
    child: Row(
      children: [
        Builder(
          builder: (scaffoldContext) {
            return Material(
              color: wayvoBackground,
              borderRadius: BorderRadius.circular(14),
              elevation: 5,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  Scaffold.of(scaffoldContext).openDrawer();
                },
                child: Container(
                  width: 47,
                  height: 47,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: wayvoGreen.withValues(alpha: 0.3),
                    ),
                  ),
                  child: const Icon(
                    Icons.menu_rounded,
                    color: wayvoGreen,
                    size: 25,
                  ),
                ),
              ),
            );
          },
        ),

        const SizedBox(width: 10),

        Expanded(
          child: Container(
            height: 47,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: wayvoBackground,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: wayvoGreen.withValues(alpha: 0.3),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 10,
                ),
              ],
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.location_on_rounded,
                  color: wayvoGreen,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isNavigating
                        ? _t('WAYVO - الملاحة', 'WAYVO - Navigation')
                        : 'WAYVO',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
                if (_gpsEnabled)
                  const Icon(
                    Icons.gps_fixed_rounded,
                    color: wayvoGreen,
                    size: 18,
                  ),
              ],
            ),
          ),
        ),

        const SizedBox(width: 10),

        _speedCard(),
      ],
    ),
  );
}

// ------------------------------------------------------------
// MAIN SCREEN
// ------------------------------------------------------------

@override
Widget build(BuildContext context) {
  return Directionality(
    textDirection: _isArabic ? TextDirection.rtl : TextDirection.ltr,
    child: Scaffold(
      backgroundColor: wayvoBackground,
      drawer: _buildWayvoDrawer(),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // الخريطة الأساسية بكامل الشاشة
          _buildMap(),

          // الشريط العلوي
          _buildTopBar(),

          // أزرار التحكم بالخريطة
          _buildMapControls(),

          // معاينة المسار والطرق البديلة
          if (!_isNavigating &&
              _routeOptions.isNotEmpty &&
              _routeCoordinates.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.of(context).size.height *
                      _searchPanelSize +
                  12,
              child: _buildRoutePreview(),
            ),

          // لوحة الملاحة النشطة
          _buildNavigationPanel(),

          // لوحة البحث الرئيسية
          if (!_isNavigating) _buildHomeSearchSheet(),
        ],
      ),
    ),
  );
}

// ============================================================
// END PART 5/5
// ============================================================
}
