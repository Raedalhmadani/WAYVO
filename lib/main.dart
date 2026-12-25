
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:http/http.dart' as http;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' hide Size;
import 'package:shared_preferences/shared_preferences.dart';

// =====================================================
// PART 1/5 — WAYVO CORE, SETTINGS, GPS
// =====================================================

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoSecondary = Color(0xFF00B879);
const Color wayvoBackground = Color(0xFF064B38);
const Color wayvoCard = Color(0xFF087A55);
const Color wayvoDeep = Color(0xFF043A2B);
const Color wayvoMuted = Color(0xFFD0F5E7);
const Color wayvoWhite = Colors.white;
const Color wayvoRouteColor = Color(0xFF008F68);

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
  // MAP
  MapboxMap? _map;
  bool _mapStyleLoaded = false;
  bool _routeLayerReady = false;
  bool _locationPuckEnabled = false;
  bool _loadingArrow = false;
  Uint8List? _arrowBytes;

  static const String _routeSourceId = 'wayvo-route-source';
  static const String _routeOutlineLayerId = 'wayvo-route-outline';
  static const String _routeLayerId = 'wayvo-route-layer';

  // CONTROLLERS
  final TextEditingController _searchController =
      TextEditingController();
  final FlutterTts _tts = FlutterTts();
  final DraggableScrollableController _searchSheetController =
      DraggableScrollableController();

  // GPS
  geo.Position? _currentPosition;
  StreamSubscription<geo.Position>? _gpsSubscription;

  // DATA
  List<Map<String, dynamic>> _searchResults = [];
  List<Map<String, dynamic>> _savedTrips = [];
  List<Map<String, dynamic>> _recentPlaces = [];
  List<Map<String, dynamic>> _routeOptions = [];
  List<List<double>> _routeCoordinates = [];
  List<Map<String, dynamic>> _routeSteps = [];
  final Map<String, Map<String, dynamic>> _favoritePlaces = {};

  // TEXT
  String _destinationName = '';
  String _statusMessage = 'جاهز للانطلاق';
  String _distanceText = '--';
  String _durationText = '--';
  String _arrivalTimeText = '--:--';
  String _nextInstruction = 'ابحث عن وجهتك';
  String _maneuverDistanceText = '';

  // NUMBERS
  double _speedKmh = 0;
  double _destinationLongitude = 0;
  double _destinationLatitude = 0;
  double _remainingDistanceMeters = 0;
  double _remainingDurationSeconds = 0;

  // FLAGS
  bool _gpsEnabled = false;
  bool _is3D = false;
  bool _isSearching = false;
  bool _isNavigating = false;
  bool _voiceEnabled = true;
  bool _isArabic = true;
  bool _darkTheme = true;
  bool _useKilometers = true;
  bool _isSelectingRoute = false;
  bool _settingsLoaded = false;

  String? _pendingFavoriteKey;

  int _currentStepIndex = 0;
  int _offRouteCount = 0;
  int _selectedRouteIndex = 0;

  DateTime _lastReroute =
      DateTime.fromMillisecondsSinceEpoch(0);

  bool _rerouteInProgress = false;
  bool _navigationUpdateInProgress = false;

  // ===================================================
  // INITIALIZATION AND DISPOSAL
  // ===================================================

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _searchSheetController.addListener(_onSearchSheetChanged);

    _loadSavedTrips();
    _loadAppSettings();
    _loadFavoritePlaces();
    _loadRecentPlaces();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkGps();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gpsSubscription?.cancel();
    _searchSheetController.removeListener(_onSearchSheetChanged);
    _searchSheetController.dispose();
    _searchController.dispose();
    _tts.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkGps();
    } else if (state == AppLifecycleState.paused) {
      // Keep the last known position; GPS subscription remains managed
      // by the operating system while the app is backgrounded.
    }
  }

  String _t(String arabic, String english) =>
      _isArabic ? arabic : english;

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: wayvoDeep,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  void _onSearchSheetChanged() {
    if (!mounted || !_searchSheetController.isAttached) return;
    // The controller is intentionally observed only for sheet state.
  }

  // ===================================================
  // SETTINGS
  // ===================================================

  Future<void> _loadAppSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;

      setState(() {
        _isArabic = prefs.getBool('wayvo_arabic') ?? true;
        _darkTheme = prefs.getBool('wayvo_dark_theme') ?? true;
        _useKilometers = prefs.getBool('wayvo_kilometers') ?? true;
        _voiceEnabled = prefs.getBool('wayvo_voice') ?? true;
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
      debugPrint('TTS configuration error: $e');
    }
  }

  Future<void> _speak(String text) async {
    if (!_voiceEnabled || text.trim().isEmpty) return;
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('TTS speak error: $e');
    }
  }

  // ===================================================
  // GPS PERMISSIONS AND LOCATION STREAM
  // ===================================================

  Future<bool> _checkGps() async {
    try {
      final service =
          await geo.Geolocator.isLocationServiceEnabled();

      if (!service) {
        _showMessage(_t('يرجى تشغيل خدمة GPS', 'Please enable GPS'));
        return false;
      }

      var permission = await geo.Geolocator.checkPermission();

      if (permission == geo.LocationPermission.denied) {
        permission = await geo.Geolocator.requestPermission();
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
      _showMessage(_t('تعذر تشغيل GPS', 'Unable to start GPS'));
      return false;
    }
  }

  Future<void> _startGPS() async {
    try {
      final position = await geo.Geolocator.getCurrentPosition(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.bestForNavigation,
        ),
      );

      if (!mounted) return;

      setState(() {
        _currentPosition = position;
        _gpsEnabled = true;
        _speedKmh = math.max(0.0, position.speed * 3.6).toDouble();
        _statusMessage = _t('تم تحديد موقعك', 'Your location was found');
      });

      await _enableLocationPuck();
      await _moveToCurrentLocation();

      await _gpsSubscription?.cancel();

      _gpsSubscription = geo.Geolocator.getPositionStream(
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
  // PART 2/5 — MAP, LOCATION PUCK, STORAGE AND SEARCH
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
    } catch (e) {
      debugPrint('Arrow asset error: $e');
      _showMessage(_t(
        'تعذر تحميل صورة السهم',
        'Unable to load navigation arrow',
      ));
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
      debugPrint('Location puck error: $e');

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
        debugPrint('Fallback puck error: $fallbackError');
      }
    }
  }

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
          bearing: position.heading >= 0 ? position.heading : 0,
        ),
        MapAnimationOptions(duration: 900),
      );
    } catch (e) {
      debugPrint('Camera error: $e');
    }
  }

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

  Widget _buildMap() {
    if (mapboxAccessToken.isEmpty) {
      return Container(
        color: wayvoBackground,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Text(
          _t(
            'رمز Mapbox غير موجود. أضفه إلى إعدادات البناء.',
            'Mapbox token is missing. Add it to build settings.',
          ),
          textAlign: TextAlign.center,
          style: const TextStyle(color: wayvoWhite),
        ),
      );
    }

    return SizedBox.expand(
      child: MapWidget(
        key: const ValueKey('wayvo-main-map'),
        styleUri: _darkTheme ? MapboxStyles.DARK : MapboxStyles.LIGHT,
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
  // FAVORITES STORAGE
  // ===================================================

  Future<void> _loadFavoritePlaces() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('wayvo_favorite_places');
      if (raw == null) return;

      final decoded = jsonDecode(raw);
      if (decoded is! Map || !mounted) return;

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
      debugPrint('Favorite load error: $e');
    }
  }

  Future<void> _saveFavoritePlaces() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'wayvo_favorite_places',
        jsonEncode(_favoritePlaces),
      );
    } catch (e) {
      debugPrint('Favorite save error: $e');
    }
  }

  Future<void> _saveFavoritePlace(String key) async {
    final labels = {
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
      builder: (dialogContext) => AlertDialog(
        backgroundColor: wayvoDeep,
        title: Text(
          _t('حفظ ${labels[key]}', 'Save ${labels[key]}'),
          style: const TextStyle(color: wayvoWhite),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: wayvoWhite),
          decoration: InputDecoration(
            hintText: _t('اكتب اسم المكان', 'Enter place name'),
            hintStyle: const TextStyle(color: wayvoMuted),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_t('إلغاء', 'Cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              controller.text.trim(),
            ),
            child: Text(_t('متابعة', 'Continue')),
          ),
        ],
      ),
    );

    controller.dispose();

    if (result == null || result.isEmpty || !mounted) return;

    _pendingFavoriteKey = key;
    _searchController.text = result;
    await _searchDestination();
  }

  Future<void> _saveSelectedAsFavorite(String key) async {
    if (_destinationName.isEmpty) return;

    _favoritePlaces[key] = {
      'name': _destinationName,
      'longitude': _destinationLongitude,
      'latitude': _destinationLatitude,
    };

    await _saveFavoritePlaces();

    if (mounted) {
      setState(() {});
      _showMessage(_t('تم حفظ المكان', 'Place saved'));
    }
  }

  Future<void> _removeFavoritePlace(String key) async {
    _favoritePlaces.remove(key);
    await _saveFavoritePlaces();
    if (mounted) setState(() {});
  }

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

  // ===================================================
  // RECENT PLACES STORAGE
  // ===================================================

  Future<void> _loadRecentPlaces() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('wayvo_recent_places') ?? [];
      final places = <Map<String, dynamic>>[];

      for (final item in raw) {
        try {
          final decoded = jsonDecode(item);
          if (decoded is Map) {
            places.add(Map<String, dynamic>.from(decoded));
          }
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() => _recentPlaces = places);
    } catch (e) {
      debugPrint('Recent places load error: $e');
    }
  }

  Future<void> _addRecentPlace(
    Map<String, dynamic> place,
  ) async {
    final longitude = place['longitude'];
    final latitude = place['latitude'];
    if (longitude is! num || latitude is! num) return;

    final item = <String, dynamic>{
      'name': place['name']?.toString() ?? '',
      'longitude': longitude.toDouble(),
      'latitude': latitude.toDouble(),
      'date': DateTime.now().toIso8601String(),
    };

    _recentPlaces.removeWhere((old) {
      final oldLon = old['longitude'];
      final oldLat = old['latitude'];
      if (oldLon is! num || oldLat is! num) return false;

      return (oldLon.toDouble() - longitude.toDouble()).abs() < 0.00001 &&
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
      debugPrint('Recent places save error: $e');
    }

    if (mounted) setState(() {});
  }

  Future<void> _clearRecentPlaces() async {
    _recentPlaces.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('wayvo_recent_places');
    if (mounted) setState(() {});
  }

  // ===================================================
  // SEARCH INSIDE IRAQ
  // ===================================================

  Future<void> _searchDestination() async {
    final query = _searchController.text.trim();

    if (_isSearching) return;

    if (query.isEmpty) {
      _showMessage(_t(
        'اكتب اسم المكان الذي تريد الوصول إليه',
        'Enter a destination',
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

        final properties = item['properties'] as Map? ?? {};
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
          'placeName': item['place_name']?.toString() ?? '',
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
      if (mounted) setState(() => _isSearching = false);
    }
  }

  void _showSearchResults() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(25),
        ),
      ),
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.68,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 45,
              height: 5,
              decoration: BoxDecoration(
                color: wayvoMuted,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  const Icon(Icons.search, color: wayvoGreen),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _t('نتائج البحث', 'Search results'),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    '${_searchResults.length}',
                    style: const TextStyle(color: wayvoGreen),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                itemCount: _searchResults.length,
                separatorBuilder: (_, __) =>
                    const Divider(color: Colors.white12),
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
                    subtitle: Text(
                      item['placeName']?.toString() ?? '',
                      style: const TextStyle(color: wayvoMuted),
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
  }

  // ===================================================
  // PART 3/5 — ROUTES AND NAVIGATION ENGINE
  // ===================================================

  Future<void> _selectDestination(
    Map<String, dynamic> destination,
  ) async {
    final longitude = destination['longitude'];
    final latitude = destination['latitude'];

    if (longitude is! num || latitude is! num) {
      _showMessage(_t(
        'إحداثيات الوجهة غير صحيحة',
        'Invalid destination coordinates',
      ));
      return;
    }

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
      _nextInstruction = _t('تم اختيار الوجهة', 'Destination selected');
      _distanceText = '--';
      _durationText = '--';
      _arrivalTimeText = '--:--';
      _maneuverDistanceText = '';
    });

    await _addRecentPlace(destination);

    final pendingKey = _pendingFavoriteKey;
    if (pendingKey != null) {
      _favoritePlaces[pendingKey] = {
        'name': _destinationName,
        'longitude': _destinationLongitude,
        'latitude': _destinationLatitude,
      };
      _pendingFavoriteKey = null;
      await _saveFavoritePlaces();
      if (mounted) {
        _showMessage(_t('تم حفظ المكان المفضل', 'Favorite saved'));
      }
    }

    if (_searchSheetController.isAttached) {
      _searchSheetController.animateTo(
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
      setState(() => _isSelectingRoute = false);
    }
  }

  // ===================================================
  // DIRECTIONS API — ALTERNATIVE ROUTES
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

    if (mapboxAccessToken.isEmpty) {
      _showMessage(_t('رمز Mapbox غير موجود', 'Mapbox token missing'));
      return;
    }

    if (!mounted) return;

    setState(() {
      _statusMessage = _t(
        'جارٍ حساب المسارات...',
        'Calculating routes...',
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

      final response = await http.get(uri).timeout(
        const Duration(seconds: 25),
      );

      if (response.statusCode != 200) {
        throw Exception('Directions HTTP ${response.statusCode}');
      }

      final data = jsonDecode(response.body);
      final routes = data['routes'] as List? ?? [];
      if (routes.isEmpty) {
        _showMessage(_t(
          'لا يوجد طريق متاح بين الموقعين',
          'No route available',
        ));
        return;
      }

      final options = <Map<String, dynamic>>[];

      for (int i = 0; i < routes.length; i++) {
        final route = routes[i];
        if (route is! Map) continue;

        final distance = (route['distance'] as num?)?.toDouble() ?? 0;
        final duration = (route['duration'] as num?)?.toDouble() ?? 0;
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
        _showMessage(_t(
          'تعذر قراءة بيانات الطريق',
          'Unable to read route data',
        ));
        return;
      }

      if (!mounted) return;

      setState(() {
        _routeOptions = options;
        _selectedRouteIndex = 0;
      });

      await _applySelectedRoute(0);
    } on TimeoutException {
      _showMessage(_t(
        'انتهت مهلة حساب الطريق',
        'Route calculation timed out',
      ));
    } catch (e) {
      debugPrint('Route calculation error: $e');
      _showMessage(_t(
        'تعذر حساب الطريق. تحقق من الإنترنت',
        'Unable to calculate route. Check internet',
      ));
    }
  }

  // ===================================================
  // APPLY SELECTED ROUTE
  // ===================================================

  Future<void> _applySelectedRoute(int index) async {
    if (index < 0 || index >= _routeOptions.length) return;

    final option = _routeOptions[index];
    final route = option['route'] as Map;
    final coordinatesList = option['geometry'] as List;

    final distanceMeters = (option['distance'] as num).toDouble();
    final durationSeconds = (option['duration'] as num).toDouble();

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
      _showMessage(_t(
        'بيانات المسار غير مكتملة',
        'Incomplete route data',
      ));
      return;
    }

    final newSteps = <Map<String, dynamic>>[];
    final legs = route['legs'] as List? ?? [];

    if (legs.isNotEmpty && legs.first is Map) {
      final steps = legs.first['steps'] as List? ?? [];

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

        newSteps.add({
          'instruction': maneuver['instruction']?.toString() ?? '',
          'longitude': (location[0] as num).toDouble(),
          'latitude': (location[1] as num).toDouble(),
          'distance': (step['distance'] as num?)?.toDouble() ?? 0,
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

  // ===================================================
  // ROUTE DRAWING
  // ===================================================

  Future<void> _drawRoute(String geoJson) async {
    final map = _map;
    if (map == null || !_mapStyleLoaded) return;

    try {
      if (_routeLayerReady) {
        try {
          await map.style.removeStyleLayer(_routeLayerId);
        } catch (_) {}

        try {
          await map.style.removeStyleLayer(_routeOutlineLayerId);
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
          id: _routeOutlineLayerId,
          sourceId: _routeSourceId,
          lineJoin: LineJoin.ROUND,
          lineCap: LineCap.ROUND,
          lineColor: Colors.white.value,
          lineWidth: 10,
          lineOpacity: 0.95,
        ),
      );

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
      debugPrint('Draw route error: $e');
      _showMessage(_t(
        'تعذر رسم الطريق على الخريطة',
        'Unable to draw route on map',
      ));
    }
  }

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
  // FIT ROUTE ON MAP
  // ===================================================

  Future<void> _fitRouteOnMap() async {
    if (_routeCoordinates.length < 2 || _map == null) return;

    try {
      final lons = _routeCoordinates.map((p) => p[0]);
      final lats = _routeCoordinates.map((p) => p[1]);

      final west = lons.reduce(math.min);
      final east = lons.reduce(math.max);
      final south = lats.reduce(math.min);
      final north = lats.reduce(math.max);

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
          top: 120,
          left: 40,
          bottom: 270,
          right: 40,
        ),
        null,
        null,
        null,
        null,
      );

      await _map!.flyTo(
        camera,
        MapAnimationOptions(duration: 900),
      );
    } catch (e) {
      debugPrint('Fit route camera error: $e');
    }
  }

  // ===================================================
  // DISTANCE AND NAVIGATION INSTRUCTIONS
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
        _maneuverDistanceText = _formatManeuverDistance(distance);
      });
    }

    if (distance < 35) {
      _currentStepIndex++;

      if (_currentStepIndex < _routeSteps.length) {
        final next = _routeSteps[_currentStepIndex]
            ['instruction'].toString();

        if (next.isNotEmpty) {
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
            _nextInstruction = _t('وصلت إلى وجهتك', 'You have arrived');
            _maneuverDistanceText = '';
            _isNavigating = false;
            _statusMessage = _t('وصلت إلى وجهتك', 'You have arrived');
          });
        }
        _speak(_t('وصلت إلى وجهتك', 'You have arrived'));
      }
    }
  }

  // ===================================================
  // REMAINING DISTANCE AND ETA
  // ===================================================

  void _updateRemainingEstimate() {
    final current = _currentPosition;
    if (current == null || _routeCoordinates.length < 2) return;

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

    for (int i = nearestIndex;
        i < _routeCoordinates.length - 1;
        i++) {
      final a = _routeCoordinates[i];
      final b = _routeCoordinates[i + 1];

      remaining += _distanceBetween(
        a[1], a[0], b[1], b[0],
      );
    }

    final option = _selectedRouteIndex < _routeOptions.length
        ? _routeOptions[_selectedRouteIndex]
        : null;

    final originalDistance =
        option == null ? remaining : (option['distance'] as num).toDouble();

    final originalDuration =
        option == null ? 0.0 : (option['duration'] as num).toDouble();

    final ratio = originalDistance > 0
        ? (remaining / originalDistance).clamp(0.0, 1.0)
        : 1.0;

    _remainingDistanceMeters = remaining;
    _remainingDurationSeconds = originalDuration * ratio;

    final value = _useKilometers
        ? remaining / 1000
        : remaining / 1609.344;

    final arrival = DateTime.now().add(
      Duration(seconds: _remainingDurationSeconds.round()),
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

  // ===================================================
  // OFF-ROUTE DETECTION AND REROUTING
  // ===================================================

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
      _rerouteInProgress = true;

      _showMessage(_t(
        'ابتعدت عن الطريق، جارٍ إعادة الحساب',
        'You left the route. Recalculating',
      ));

      await _speak(_t(
        'أنت خارج المسار، جارٍ إعادة حساب الطريق',
        'You are off route. Recalculating.',
      ));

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

  Future<void> _followNavigation() async {
    if (!_isNavigating || _navigationUpdateInProgress) return;

    _navigationUpdateInProgress = true;
    try {
      await _moveToCurrentLocation();
      _updateRemainingEstimate();
      await _checkRouteDeviation();
      _updateNavigationInstruction();
    } finally {
      _navigationUpdateInProgress = false;
    }
  }

  // ===================================================
  // START AND STOP NAVIGATION
  // ===================================================

  Future<void> _startNavigation() async {
    if (_destinationName.isEmpty) {
      _showMessage(_t('ابحث عن وجهة أولاً', 'Choose a destination first'));
      return;
    }

    if (_routeCoordinates.length < 2) {
      _showMessage(_t('احسب الطريق أولاً', 'Calculate a route first'));
      return;
    }

    if (_currentPosition == null) {
      final success = await _checkGps();
      if (!success || _currentPosition == null) return;
    }

    if (!mounted) return;

    setState(() {
      _isNavigating = true;
      _statusMessage = _t('بدأت الرحلة', 'Navigation started');
      _currentStepIndex = 0;
    });

    _updateRemainingEstimate();

    if (_routeSteps.isNotEmpty) {
      final first =
          _routeSteps.first['instruction']?.toString() ?? '';

      if (first.isNotEmpty) {
        setState(() => _nextInstruction = first);
      }
    }

    await _speak(_isArabic
        ? 'بدأت الملاحة إلى $_destinationName'
        : 'Navigation started to $_destinationName');

    await _saveTrip();
    await _moveToCurrentLocation();
  }

  Future<void> _stopNavigation() async {
    if (!mounted) return;

    setState(() {
      _isNavigating = false;
      _statusMessage = _t('تم إيقاف الملاحة', 'Navigation stopped');
      _nextInstruction = _t('الملاحة متوقفة', 'Navigation stopped');
      _maneuverDistanceText = '';
    });

    await _speak(_t('تم إيقاف الملاحة', 'Navigation stopped'));
    await _moveToCurrentLocation();
  }

  void _toggle3D() {
    setState(() => _is3D = !_is3D);

    _map?.setCamera(
      CameraOptions(pitch: _is3D ? 55 : 0),
    );

    _showMessage(_is3D
        ? _t('وضع ثلاثي الأبعاد', '3D mode')
        : _t('وضع ثنائي الأبعاد', '2D mode'));
  }

  // ===================================================
  // PART 4/5 — SAVED TRIPS, FAVORITES AND SETTINGS UI
  // ===================================================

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
      setState(() => _savedTrips = trips);
    } catch (e) {
      debugPrint('Load trips error: $e');
    }
  }

  Future<void> _saveTrip() async {
    final current = _currentPosition;
    if (current == null || _destinationName.isEmpty) return;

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
        _savedTrips.map(jsonEncode).toList(),
      );

      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Save trip error: $e');
    }
  }

  Future<void> _deleteSavedTrip(int index) async {
    if (index < 0 || index >= _savedTrips.length) return;

    _savedTrips.removeAt(index);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'wayvo_trips',
        _savedTrips.map(jsonEncode).toList(),
      );
    } catch (e) {
      debugPrint('Delete trip error: $e');
    }

    if (mounted) setState(() {});
  }

  void _showSavedTrips() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(25),
        ),
      ),
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.65,
        child: Column(
          children: [
            const SizedBox(height: 12),
            _sheetHandle(),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  const Icon(Icons.history, color: wayvoGreen),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _t('الرحلات المحفوظة', 'Saved trips'),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    '${_savedTrips.length}',
                    style: const TextStyle(color: wayvoGreen),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _savedTrips.isEmpty
                  ? Center(
                      child: Text(
                        _t('لا توجد رحلات محفوظة', 'No saved trips'),
                        style: const TextStyle(color: wayvoMuted),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _savedTrips.length,
                      separatorBuilder: (_, __) =>
                          const Divider(color: Colors.white12),
                      itemBuilder: (context, index) {
                        final trip = _savedTrips[index];

                        return ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: wayvoCard,
                            child: Icon(
                              Icons.route,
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
                            style: const TextStyle(color: wayvoMuted),
                          ),
                          trailing: IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Colors.redAccent,
                            ),
                            onPressed: () => _deleteSavedTrip(index),
                          ),
                          onTap: () {
                            final longitude =
                                trip['destinationLongitude'];
                            final latitude =
                                trip['destinationLatitude'];

                            if (longitude is! num || latitude is! num) {
                              _showMessage(_t(
                                'بيانات الرحلة غير صالحة',
                                'Invalid trip data',
                              ));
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
      ),
    );
  }

  // ===================================================
  // ROUTE CHOICES
  // ===================================================

  void _showRouteChoices() {
    if (_routeOptions.length < 2) {
      _showMessage(_t(
        'لا توجد مسارات بديلة',
        'No alternative routes',
      ));
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(25),
        ),
      ),
      builder: (sheetContext) => SizedBox(
        height: 360,
        child: Column(
          children: [
            const SizedBox(height: 12),
            _sheetHandle(),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                _t('اختر المسار المناسب', 'Choose your route'),
                style: const TextStyle(
                  color: wayvoWhite,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: _routeOptions.length,
                itemBuilder: (context, index) {
                  final option = _routeOptions[index];
                  final distance =
                      (option['distance'] as num).toDouble();
                  final duration =
                      (option['duration'] as num).toDouble();
                  final selected = index == _selectedRouteIndex;

                  final distanceText = _useKilometers
                      ? '${(distance / 1000).toStringAsFixed(1)} كم'
                      : '${(distance / 1609.344).toStringAsFixed(1)} mi';

                  return ListTile(
                    leading: Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      color: wayvoGreen,
                    ),
                    title: Text(
                      _t('المسار ${index + 1}', 'Route ${index + 1}'),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    subtitle: Text(
                      '$distanceText • '
                      '${(duration / 60).round()} ${_t('دقيقة', 'min')}',
                      style: const TextStyle(color: wayvoMuted),
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _applySelectedRoute(index);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===================================================
  // FAVORITES WINDOW
  // ===================================================

  void _showFavorites() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(25),
        ),
      ),
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.60,
        child: Column(
          children: [
            const SizedBox(height: 12),
            _sheetHandle(),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  const Icon(Icons.favorite, color: wayvoGreen),
                  const SizedBox(width: 10),
                  Text(
                    _t('الأماكن المفضلة', 'Favorite places'),
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 18,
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
                        _t('لا توجد أماكن محفوظة', 'No favorites saved'),
                        style: const TextStyle(color: wayvoMuted),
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
                            style: const TextStyle(color: wayvoWhite),
                          ),
                          subtitle: Text(
                            key,
                            style: const TextStyle(color: wayvoMuted),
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
      ),
    );
  }

  // ===================================================
  // RECENT PLACES WINDOW
  // ===================================================

  void _showRecentPlaces() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.55,
        child: Column(
          children: [
            const SizedBox(height: 12),
            _sheetHandle(),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _t('الأماكن الأخيرة', 'Recent places'),
                      style: const TextStyle(
                        color: wayvoWhite,
                        fontSize: 18,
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
                    child: Text(_t('مسح الكل', 'Clear all')),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _recentPlaces.isEmpty
                  ? Center(
                      child: Text(
                        _t('لا توجد أماكن حديثة', 'No recent places'),
                        style: const TextStyle(color: wayvoMuted),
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
                            style: const TextStyle(color: wayvoWhite),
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
      ),
    );
  }

  // ===================================================
  // COMMON SHEET HANDLE
  // ===================================================

  Widget _sheetHandle() {
    return Container(
      width: 44,
      height: 5,
      decoration: BoxDecoration(
        color: wayvoMuted,
        borderRadius: BorderRadius.circular(10),
      ),
    );
  }

  // ===================================================
  // QUICK PLACE BUTTONS
  // ===================================================

  Widget _quickPlaceButton(
    String key,
    String label,
    IconData icon,
  ) {
    final saved = _favoritePlaces.containsKey(key);

    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openFavoritePlace(key),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: saved ? wayvoGreen : wayvoCard,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  icon,
                  color: saved ? wayvoDeep : wayvoGreen,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: wayvoWhite,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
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
    return Material(
      color: wayvoDeep.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(15),
      elevation: 4,
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 48,
            height: 48,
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

  // ===================================================
  // SPEED CARD
  // ===================================================

  Widget _speedCard() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 17,
        vertical: 12,
      ),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        children: [
          Text(
            _speedKmh.toStringAsFixed(0),
            style: const TextStyle(
              color: wayvoWhite,
              fontSize: 27,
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

  // ===================================================
  // WAYVO DRAWER
  // ===================================================

  Widget _buildWayvoDrawer() {
    return Drawer(
      backgroundColor: wayvoDeep,
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                vertical: 28,
                horizontal: 20,
              ),
              color: wayvoBackground,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.navigation_rounded,
                    color: wayvoGreen,
                    size: 42,
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'WAYVO',
                    style: TextStyle(
                      color: wayvoGreen,
                      fontSize: 25,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    _t('نظام الملاحة الذكي', 'Smart Navigation System'),
                    style: const TextStyle(color: wayvoMuted),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.favorite, color: wayvoGreen),
              title: Text(
                _t('الأماكن المفضلة', 'Favorite places'),
                style: const TextStyle(color: wayvoWhite),
              ),
              onTap: () {
                Navigator.pop(context);
                _showFavorites();
              },
            ),
            ListTile(
              leading: const Icon(Icons.history, color: wayvoGreen),
              title: Text(
                _t('الأماكن الأخيرة', 'Recent places'),
                style: const TextStyle(color: wayvoWhite),
              ),
              onTap: () {
                Navigator.pop(context);
                _showRecentPlaces();
              },
            ),
            ListTile(
              leading: const Icon(Icons.route, color: wayvoGreen),
              title: Text(
                _t('الرحلات المحفوظة', 'Saved trips'),
                style: const TextStyle(color: wayvoWhite),
              ),
              onTap: () {
                Navigator.pop(context);
                _showSavedTrips();
              },
            ),
            ListTile(
              leading: const Icon(Icons.alt_route, color: wayvoGreen),
              title: Text(
                _t('المسارات البديلة', 'Alternative routes'),
                style: const TextStyle(color: wayvoWhite),
              ),
              onTap: () {
                Navigator.pop(context);
                _showRouteChoices();
              },
            ),
            const Divider(color: Colors.white24),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              child: Text(
                _t('الإعدادات', 'Settings'),
                style: const TextStyle(
                  color: wayvoGreen,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.language, color: wayvoGreen),
              title: Text(
                _t('اللغة العربية', 'Arabic language'),
                style: const TextStyle(color: wayvoWhite),
              ),
              value: _isArabic,
              activeThumbColor: wayvoGreen,
              onChanged: (value) async {
                setState(() => _isArabic = value);
                await _saveAppSettings();
                await _configureVoice();
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.dark_mode, color: wayvoGreen),
              title: Text(
                _t('الخريطة الداكنة', 'Dark map'),
                style: const TextStyle(color: wayvoWhite),
              ),
              value: _darkTheme,
              activeThumbColor: wayvoGreen,
              onChanged: (value) async {
                setState(() => _darkTheme = value);
                await _saveAppSettings();
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.straighten, color: wayvoGreen),
              title: Text(
                _t('استخدام الكيلومترات', 'Use kilometers'),
                style: const TextStyle(color: wayvoWhite),
              ),
              value: _useKilometers,
              activeThumbColor: wayvoGreen,
              onChanged: (value) async {
                setState(() => _useKilometers = value);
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
            SwitchListTile(
              secondary: const Icon(Icons.volume_up, color: wayvoGreen),
              title: Text(
                _t('التوجيه الصوتي', 'Voice guidance'),
                style: const TextStyle(color: wayvoWhite),
              ),
              value: _voiceEnabled,
              activeThumbColor: wayvoGreen,
              onChanged: (value) async {
                setState(() => _voiceEnabled = value);
                await _saveAppSettings();

                if (value) {
                  await _configureVoice();
                } else {
                  await _tts.stop();
                }
              },
            ),
            const Divider(color: Colors.white24),
            ListTile(
              leading: const Icon(
                Icons.my_location,
                color: wayvoGreen,
              ),
              title: Text(
                _t('تحديد موقعي', 'Find my location'),
                style: const TextStyle(color: wayvoWhite),
              ),
              onTap: () {
                Navigator.pop(context);
                _checkGps();
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.info_outline,
                color: wayvoGreen,
              ),
              title: const Text(
                'WAYVO Navigation',
                style: TextStyle(color: wayvoWhite),
              ),
              subtitle: const Text(
                'Version 1.0.0',
                style: TextStyle(color: wayvoMuted),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===================================================
  // PART 5/5 — MAIN UI AND BUILD
  // ===================================================

  // ===================================================
  // HOME SEARCH SHEET
  // ===================================================

  Widget _buildHomeSearchSheet() {
    return DraggableScrollableSheet(
      controller: _searchSheetController,
      initialChildSize: 0.29,
      minChildSize: 0.16,
      maxChildSize: 0.72,
      snap: true,
      snapSizes: const [0.16, 0.29, 0.72],
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: wayvoDeep,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(25),
            ),
          ),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.all(16),
            children: [
              Center(child: _sheetHandle()),
              const SizedBox(height: 18),
              Text(
                _t(
                  'إلى أين تريد الذهاب؟',
                  'Where do you want to go?',
                ),
                style: const TextStyle(
                  color: wayvoWhite,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 14),

              TextField(
                controller: _searchController,
                style: const TextStyle(color: wayvoWhite),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _searchDestination(),
                decoration: InputDecoration(
                  hintText: _t(
                    'ابحث عن مكان أو عنوان',
                    'Search for a place or address',
                  ),
                  hintStyle: const TextStyle(color: wayvoMuted),
                  prefixIcon: const Icon(
                    Icons.search,
                    color: wayvoGreen,
                  ),
                  suffixIcon: IconButton(
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchResults.clear());
                    },
                    icon: const Icon(
                      Icons.close,
                      color: wayvoMuted,
                    ),
                  ),
                  filled: true,
                  fillColor: wayvoCard,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),

              const SizedBox(height: 12),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _isSearching ? null : _searchDestination,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: wayvoGreen,
                    foregroundColor: wayvoDeep,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _isSearching
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: wayvoDeep,
                          ),
                        )
                      : const Icon(Icons.search),
                  label: Text(
                    _isSearching
                        ? _t('جارٍ البحث...', 'Searching...')
                        : _t('بحث', 'Search'),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 16),

              Text(
                _statusMessage,
                style: const TextStyle(
                  color: wayvoMuted,
                  fontSize: 12,
                ),
              ),

              const SizedBox(height: 16),

              Text(
                _t('أماكنك السريعة', 'Your quick places'),
                style: const TextStyle(
                  color: wayvoWhite,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 12),

              Row(
                children: [
                  _quickPlaceButton(
                    'home',
                    _t('المنزل', 'Home'),
                    Icons.home_rounded,
                  ),
                  _quickPlaceButton(
                    'work',
                    _t('العمل', 'Work'),
                    Icons.work_rounded,
                  ),
                  _quickPlaceButton(
                    'family',
                    _t('العائلة', 'Family'),
                    Icons.family_restroom_rounded,
                  ),
                  _quickPlaceButton(
                    'friend',
                    _t('الأصدقاء', 'Friends'),
                    Icons.people_rounded,
                  ),
                ],
              ),

              const SizedBox(height: 12),

              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.history,
                  color: wayvoGreen,
                ),
                title: Text(
                  _t('الأماكن الأخيرة', 'Recent places'),
                  style: const TextStyle(color: wayvoWhite),
                ),
                trailing: const Icon(
                  Icons.arrow_forward_ios,
                  color: wayvoMuted,
                  size: 15,
                ),
                onTap: _showRecentPlaces,
              ),

              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.favorite,
                  color: wayvoGreen,
                ),
                title: Text(
                  _t('الأماكن المفضلة', 'Favorite places'),
                  style: const TextStyle(color: wayvoWhite),
                ),
                onTap: _showFavorites,
              ),

              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.history_rounded,
                  color: wayvoGreen,
                ),
                title: Text(
                  _t('الرحلات المحفوظة', 'Saved trips'),
                  style: const TextStyle(color: wayvoWhite),
                ),
                onTap: _showSavedTrips,
              ),

              if (_destinationName.isNotEmpty) ...[
                const Divider(color: Colors.white24),
                Text(
                  _t('الوجهة المحددة', 'Selected destination'),
                  style: const TextStyle(
                    color: wayvoGreen,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _destinationName,
                  style: const TextStyle(
                    color: wayvoWhite,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 12),

                if (_routeOptions.length > 1)
                  OutlinedButton.icon(
                    onPressed: _showRouteChoices,
                    icon: const Icon(
                      Icons.alt_route,
                      color: wayvoGreen,
                    ),
                    label: Text(
                      _t(
                        'اختيار مسار بديل',
                        'Choose alternative route',
                      ),
                    ),
                  ),

                const SizedBox(height: 8),

                ElevatedButton.icon(
                  onPressed: _isSelectingRoute ||
                          _routeCoordinates.length < 2
                      ? null
                      : _startNavigation,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: wayvoGreen,
                    foregroundColor: wayvoDeep,
                    minimumSize: const Size(double.infinity, 48),
                  ),
                  icon: const Icon(Icons.navigation),
                  label: Text(
                    _isSelectingRoute
                        ? _t('جارٍ تجهيز الطريق', 'Preparing route')
                        : _t('ابدأ الملاحة', 'Start navigation'),
                  ),
                ),

                const SizedBox(height: 8),

                OutlinedButton.icon(
                  onPressed: () {
                    if (_destinationName.isNotEmpty) {
                      _showSaveFavoriteDialog();
                    }
                  },
                  icon: const Icon(
                    Icons.favorite_border,
                    color: wayvoGreen,
                  ),
                  label: Text(
                    _t('حفظ الوجهة في المفضلة', 'Save destination'),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  // ===================================================
  // SAVE DESTINATION TO FAVORITES
  // ===================================================

  Future<void> _showSaveFavoriteDialog() async {
    final key = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: wayvoDeep,
        title: Text(
          _t('حفظ في المفضلة', 'Save to favorites'),
          style: const TextStyle(color: wayvoWhite),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _favoriteChoice(
              dialogContext,
              'home',
              _t('المنزل', 'Home'),
            ),
            _favoriteChoice(
              dialogContext,
              'work',
              _t('العمل', 'Work'),
            ),
            _favoriteChoice(
              dialogContext,
              'family',
              _t('العائلة', 'Family'),
            ),
            _favoriteChoice(
              dialogContext,
              'friend',
              _t('الأصدقاء', 'Friends'),
            ),
          ],
        ),
      ),
    );

    if (key != null) {
      await _saveSelectedAsFavorite(key);
    }
  }

  Widget _favoriteChoice(
    BuildContext dialogContext,
    String key,
    String label,
  ) {
    return ListTile(
      leading: const Icon(
        Icons.favorite,
        color: wayvoGreen,
      ),
      title: Text(
        label,
        style: const TextStyle(color: wayvoWhite),
      ),
      onTap: () => Navigator.pop(dialogContext, key),
    );
  }

  // ===================================================
  // NAVIGATION PANEL
  // ===================================================

  Widget _buildNavigationPanel() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.97),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(24),
        ),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.25),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.navigation_rounded,
                  color: wayvoGreen,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _nextInstruction,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Text(
                  _maneuverDistanceText,
                  style: const TextStyle(
                    color: wayvoGreen,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 14),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _navigationInfo(
                  Icons.route,
                  _distanceText,
                  _t('المسافة', 'Distance'),
                ),
                _navigationInfo(
                  Icons.access_time,
                  _durationText,
                  _t('المدة', 'Duration'),
                ),
                _navigationInfo(
                  Icons.flag,
                  _arrivalTimeText,
                  _t('الوصول', 'ETA'),
                ),
              ],
            ),

            const SizedBox(height: 14),

            if (_routeOptions.length > 1)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _showRouteChoices,
                  icon: const Icon(Icons.alt_route),
                  label: Text(
                    _t('تغيير المسار', 'Change route'),
                  ),
                ),
              ),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _stopNavigation,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(
                  _t('إيقاف الملاحة', 'Stop navigation'),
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
    String value,
    String label,
  ) {
    return Column(
      children: [
        Icon(icon, color: wayvoGreen, size: 20),
        const SizedBox(height: 5),
        Text(
          value,
          style: const TextStyle(
            color: wayvoWhite,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          label,
          style: const TextStyle(
            color: wayvoMuted,
            fontSize: 11,
          ),
        ),
      ],
    );
  }

  // ===================================================
  // MAP CONTROLS
  // ===================================================

  Widget _buildMapControls() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _roundButton(
          icon: _is3D
              ? Icons.threed_rotation
              : Icons.threed_rotation_outlined,
          tooltip: '3D',
          onTap: _toggle3D,
        ),
        const SizedBox(height: 10),
        _roundButton(
          icon: Icons.my_location,
          tooltip: _t('موقعي', 'My location'),
          onTap: () async {
            if (_currentPosition == null) {
              await _checkGps();
            } else {
              await _moveToCurrentLocation();
            }
          },
        ),
        const SizedBox(height: 10),
        _roundButton(
          icon: Icons.history,
          tooltip: _t('الرحلات', 'Trips'),
          onTap: _showSavedTrips,
        ),
        const SizedBox(height: 10),
        _roundButton(
          icon: Icons.alt_route,
          tooltip: _t('المسارات', 'Routes'),
          onTap: _showRouteChoices,
        ),
      ],
    );
  }

  // ===================================================
  // MAIN BUILD
  // ===================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: wayvoBackground,
      drawer: _buildWayvoDrawer(),
      body: Stack(
        children: [
          Positioned.fill(child: _buildMap()),

          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Builder(
                    builder: (context) {
                      return _roundButton(
                        icon: Icons.menu,
                        tooltip: _t('القائمة', 'Menu'),
                        onTap: () {
                          Scaffold.of(context).openDrawer();
                        },
                      );
                    },
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: wayvoDeep.withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Text(
                      'WAYVO',
                      style: TextStyle(
                        color: wayvoGreen,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const Spacer(),
                  _roundButton(
                    icon: Icons.favorite,
                    tooltip: _t('المفضلة', 'Favorites'),
                    onTap: _showFavorites,
                  ),
                ],
              ),
            ),
          ),

          Positioned(
            right: 14,
            top: 100,
            child: _buildMapControls(),
          ),

          if (_isNavigating)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: _buildNavigationPanel(),
            )
          else
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: MediaQuery.of(context).size.height * 0.42,
              child: _buildHomeSearchSheet(),
            ),

          if (_isNavigating)
            Positioned(
              left: 14,
              top: 105,
              child: _speedCard(),
            ),

          if (_isSelectingRoute)
            Positioned.fill(
              child: Container(
                color: Colors.black26,
                child: Center(
                  child: Card(
                    color: wayvoDeep,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: wayvoGreen,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Text(
                            _t(
                              'جارٍ تجهيز المسار...',
                              'Preparing route...',
                            ),
                            style: const TextStyle(
                              color: wayvoWhite,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
