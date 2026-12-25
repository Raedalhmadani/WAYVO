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
// WAYVO BRAND COLORS
// =====================================================

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoSecondary = Color(0xFF00B879);
const Color wayvoBackground = Color(0xFF064B38);
const Color wayvoCard = Color(0xFF087A55);
const Color wayvoDeep = Color(0xFF043A2B);
const Color wayvoMuted = Color(0xFFD0F5E7);
const Color wayvoWhite = Colors.white;

const Color wayvoRouteColor = Color(0xFF008F68);
const Color wayvoRouteOutline = Colors.white;

const String mapboxAccessToken =
    String.fromEnvironment('MAPBOX_ACCESS_TOKEN');

const String arrowAsset =
    'assets/images/navigation_arrow.png';

// =====================================================
// APP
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

  // MAP
  MapboxMap? _map;

  // CONTROLLERS
  final TextEditingController _searchController =
      TextEditingController();

  final FlutterTts _tts = FlutterTts();

  final DraggableScrollableController _searchSheetController =
      DraggableScrollableController();

  // GPS
  geo.Position? _currentPosition;
  StreamSubscription<geo.Position>? _gpsSubscription;

  // SEARCH AND ROUTES
  List<Map<String, dynamic>> _searchResults = [];
  List<Map<String, dynamic>> _savedTrips = [];
  List<Map<String, dynamic>> _recentPlaces = [];
  List<Map<String, dynamic>> _routeOptions = [];

  List<List<double>> _routeCoordinates = [];
  List<Map<String, dynamic>> _routeSteps = [];

  // FAVORITES
  final Map<String, Map<String, dynamic>> _favoritePlaces = {};

  // TEXT
  String _destinationName = '';
  String _statusMessage = 'جاهز للانطلاق';
  String _distanceText = '--';
  String _durationText = '--';
  String _nextInstruction = 'ابحث عن وجهتك';

  String _maneuverDistanceText = '';
  String _arrivalTimeText = '--:--';

  // NUMBERS
  double _speedKmh = 0;
  double _destinationLongitude = 0;
  double _destinationLatitude = 0;
  double _remainingDistanceMeters = 0;
  double _remainingDurationSeconds = 0;
  double _searchSheetSize = 0.29;

  // FLAGS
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
  bool _isSelectingRoute = false;

  Uint8List? _arrowBytes;

  int _currentStepIndex = 0;
  int _offRouteCount = 0;
  int _selectedRouteIndex = 0;

  DateTime _lastReroute =
      DateTime.fromMillisecondsSinceEpoch(0);

  // MAP STYLE IDS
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

    _searchSheetController.addListener(_onSearchSheetChanged);

    _loadSavedTrips();
    _loadAppSettings();
    _loadFavoritePlaces();
    _loadRecentPlaces();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkGps();
    });
  }

  void _onSearchSheetChanged() {
    if (!mounted || !_searchSheetController.isAttached) {
      return;
    }

    final newSize = _searchSheetController.size;

    if ((newSize - _searchSheetSize).abs() > 0.005) {
      setState(() {
        _searchSheetSize = newSize;
      });
    }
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
        _darkTheme = prefs.getBool('wayvo_dark_theme') ?? true;
        _useKilometers =
            prefs.getBool('wayvo_kilometers') ?? true;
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
  // VOICE GUIDANCE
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
  // LOCATION ARROW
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
      debugPrint('Arrow asset error: $e');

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
        key: const ValueKey('wayvo-main-map'),
        styleUri: _darkTheme
            ? MapboxStyles.DARK
            : MapboxStyles.LIGHT,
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
  }  // ===================================================
  // FAVORITE PLACES STORAGE
  // ===================================================

  Future<void> _loadFavoritePlaces() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('wayvo_favorite_places');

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
      debugPrint('Favorite places load error: $e');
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
      debugPrint('Favorite places save error: $e');
    }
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

      setState(() {
        _recentPlaces = places;
      });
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
        _recentPlaces.map(jsonEncode).toList(),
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
  // SAVE HOME / WORK / FAMILY / FRIEND
  // ===================================================

  Future<void> _saveFavoritePlace(String key) async {
    final labels = <String, String>{
      'home': _t('المنزل', 'Home'),
      'work': _t('العمل', 'Work'),
      'family': _t('العائلة', 'Family'),
      'friend': _t('صديق', 'Friend'),
    };

    final controller = TextEditingController(
      text: _favoritePlaces[key]?['name']?.toString() ?? '',
    );

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: wayvoDeep,
          title: Text(
            _t(
              'حفظ ${labels[key]}',
              'Save ${labels[key]}',
            ),
            style: const TextStyle(color: wayvoWhite),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            textDirection: _isArabic
                ? TextDirection.rtl
                : TextDirection.ltr,
            style: const TextStyle(color: wayvoWhite),
            decoration: InputDecoration(
              hintText: _t(
                'اكتب اسم المكان أو العنوان',
                'Enter place name or address',
              ),
              hintStyle: const TextStyle(color: wayvoMuted),
              enabledBorder: const UnderlineInputBorder(
                borderSide: BorderSide(color: wayvoGreen),
              ),
              focusedBorder: const UnderlineInputBorder(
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
              child: Text(_t('متابعة', 'Continue')),
            ),
          ],
        );
      },
    );

    controller.dispose();

    if (result == null || result.trim().isEmpty || !mounted) {
      return;
    }

    _searchController.text = result.trim();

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
      _showMessage(_t(
        'تم حفظ المكان بنجاح',
        'Place saved successfully',
      ));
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
  // SMART SEARCH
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
          'limit': '10',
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

        final properties = item['properties'] as Map? ?? {};

        final name = _isArabic
            ? (properties['name_ar'] ??
                item['place_name_ar'] ??
                item['place_name'] ??
                item['text'])
            : (item['place_name'] ?? item['text']);

        final place = <String, dynamic>{
          'name': name?.toString() ?? query,
          'longitude': (center[0] as num).toDouble(),
          'latitude': (center[1] as num).toDouble(),
          'placeName': item['place_name']?.toString() ?? '',
        };

        results.add(place);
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

  // ===================================================
  // SEARCH RESULTS
  // ===================================================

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
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.68,
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 45,
                height: 5,
                decoration: BoxDecoration(
                  color: wayvoMuted.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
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
                  separatorBuilder: (_, __) =>
                      const Divider(
                    color: Colors.white12,
                    height: 1,
                  ),
                  itemBuilder: (context, index) {
                    final item = _searchResults[index];

                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 5,
                      ),
                      leading: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: wayvoCard,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          Icons.location_on,
                          color: wayvoGreen,
                        ),
                      ),
                      title: Text(
                        item['name'].toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: wayvoWhite,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        item['placeName']?.toString() ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: wayvoMuted,
                          fontSize: 11,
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

  // ===================================================
  // SEARCH BACK
  // ===================================================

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
  // SELECT DESTINATION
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

      _nextInstruction = _t(
        'تم اختيار الوجهة',
        'Destination selected',
      );

      _distanceText = '--';
      _durationText = '--';
      _maneuverDistanceText = '';
    });

    await _addRecentPlace(destination);

    if (_searchSheetController.isAttached) {
      _searchSheetController.animateTo(
        0.29,
        duration: const Duration(milliseconds: 350),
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

  // ===================================================
  // DIRECTIONS API - MULTIPLE ROUTES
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
          'No route available',
        ));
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

    final distanceMeters =
        (option['distance'] as num).toDouble();

    final durationSeconds =
        (option['duration'] as num).toDouble();

    final newCoordinates = coordinatesList
        .whereType<List>()
        .where((p) => p.length >= 2)
        .map((p) => [
              (p[0] as num).toDouble(),
              (p[1] as num).toDouble(),
            ])
        .toList();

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

        if (location is! List || location.length < 2) {
          continue;
        }

        newSteps.add({
          'instruction':
              maneuver['instruction']?.toString() ?? '',
          'longitude': (location[0] as num).toDouble(),
          'latitude': (location[1] as num).toDouble(),
          'distance':
              (step['distance'] as num?)?.toDouble() ?? 0,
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

    final distanceValue = _useKilometers
        ? distanceMeters / 1000
        : distanceMeters / 1609.344;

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
      _distanceText = _useKilometers
          ? '${distanceValue.toStringAsFixed(1)} كم'
          : '${distanceValue.toStringAsFixed(1)} mi';

      _durationText =
          '${(durationSeconds / 60).round()} '
          '${_t('دقيقة', 'min')}';

      _nextInstruction = _routeSteps.isNotEmpty
          ? _routeSteps.first['instruction'].toString()
          : _t('تم حساب الطريق', 'Route calculated');

      _statusMessage = _t(
        'تم حساب الطريق بنجاح',
        'Route calculated successfully',
      );
    });

    _updateNavigationDisplay();
    _fitRouteOnMap();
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
          top: 130,
          left: 45,
          bottom: 260,
          right: 45,
        ),
        null,
        null,
        null,
        null,
      );

      await _map!.flyTo(
        camera,
        MapAnimationOptions(duration: 1000),
      );
    } catch (e) {
      debugPrint('Fit route camera error: $e');
    }
  }

  // ===================================================
  // ROUTE CHOICE SHEET
  // ===================================================

  void _showRouteOptions() {
    if (_routeOptions.isEmpty) return;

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
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, refresh) {
            return SizedBox(
              height: 360,
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: wayvoMuted,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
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

                        final selected =
                            index == _selectedRouteIndex;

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
                            _t(
                              'المسار ${index + 1}',
                              'Route ${index + 1}',
                            ),
                            style: const TextStyle(
                              color: wayvoWhite,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            '$distanceText • '
                            '${(duration / 60).round()} '
                            '${_t('دقيقة', 'min')}',
                            style: const TextStyle(
                              color: wayvoMuted,
                            ),
                          ),
                          onTap: () async {
                            Navigator.pop(sheetContext);
                            await _applySelectedRoute(index);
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
      },
    );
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
        'تعذر رسم الطريق',
        'Unable to draw route',
      ));
    }
  }

  // ===================================================
  // REDRAW ROUTE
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
  }  // ===================================================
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
        math.atan2(
          math.sqrt(a),
          math.sqrt(1 - a),
        );
  }

  // ===================================================
  // DISTANCE FORMAT
  // ===================================================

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

  // ===================================================
  // MANEUVER ICON
  // ===================================================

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

    if (instruction.contains('دوار') ||
        instruction.contains('roundabout')) {
      return 'roundabout';
    }

    return 'straight';
  }

  // ===================================================
  // NAVIGATION INSTRUCTIONS
  // ===================================================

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

  void _updateNavigationDisplay() {
    if (!mounted) return;

    final remainingSeconds =
        _remainingDurationSeconds.round();

    final arrival = DateTime.now().add(
      Duration(seconds: remainingSeconds),
    );

    setState(() {
      _arrivalTimeText =
          '${arrival.hour.toString().padLeft(2, '0')}:'
          '${arrival.minute.toString().padLeft(2, '0')}';

      if (_currentPosition != null &&
          _routeCoordinates.isNotEmpty) {
        final current = _currentPosition!;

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

        _remainingDistanceMeters = math.max(
          0.0,
          _remainingDistanceMeters - 0.0,
        );
      }
    });
  }

  // ===================================================
  // UPDATE REMAINING ROUTE ESTIMATE
  // ===================================================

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

    for (int i = nearestIndex;
        i < _routeCoordinates.length - 1;
        i++) {
      final first = _routeCoordinates[i];
      final second = _routeCoordinates[i + 1];

      remaining += _distanceBetween(
        first[1],
        first[0],
        second[1],
        second[0],
      );
    }

    final originalDistance =
        _routeOptions.isNotEmpty &&
                _selectedRouteIndex < _routeOptions.length
            ? (_routeOptions[_selectedRouteIndex]['distance'] as num)
                .toDouble()
            : remaining;

    final ratio = originalDistance > 0
        ? (remaining / originalDistance).clamp(0.0, 1.0)
        : 1.0;

    final originalDuration =
        _routeOptions.isNotEmpty &&
                _selectedRouteIndex < _routeOptions.length
            ? (_routeOptions[_selectedRouteIndex]['duration'] as num)
                .toDouble()
            : 0.0;

    _remainingDistanceMeters = remaining;
    _remainingDurationSeconds = originalDuration * ratio;

    final distanceValue = _useKilometers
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
          ? '${distanceValue.toStringAsFixed(1)} كم'
          : '${distanceValue.toStringAsFixed(1)} mi';

      _durationText =
          '${(_remainingDurationSeconds / 60).round()} '
          '${_t('دقيقة', 'min')}';

      _arrivalTimeText =
          '${arrival.hour.toString().padLeft(2, '0')}:'
          '${arrival.minute.toString().padLeft(2, '0')}';
    });
  }

  // ===================================================
  // OFF ROUTE DETECTION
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
  // NAVIGATION FOLLOW
  // ===================================================

  Future<void> _followNavigation() async {
    if (!_isNavigating) return;

    await _moveToCurrentLocation();

    _updateRemainingEstimate();
    _checkRouteDeviation();
    _updateNavigationInstruction();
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

    if (_routeCoordinates.length < 2) {
      _showMessage(_t(
        'احسب الطريق أولاً',
        'Calculate the route first',
      ));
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
    });

    _updateRemainingEstimate();

    if (_routeSteps.isNotEmpty) {
      final first = _routeSteps.first['instruction']?.toString() ?? '';

      if (first.isNotEmpty) {
        setState(() {
          _nextInstruction = first;
        });
      }
    }

    await _speak(
      _isArabic
          ? 'بدأت الملاحة إلى $_destinationName'
          : 'Navigation started to $_destinationName',
    );

    await _saveTrip();

    await _moveToCurrentLocation();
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

    await _moveToCurrentLocation();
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
            final decoded = jsonDecode(item);

            return Map<String, dynamic>.from(decoded);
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
  // SAVED TRIPS WINDOW
  // ===================================================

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
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.65,
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 44,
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
                    const Icon(
                      Icons.history,
                      color: wayvoGreen,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _t(
                          'الرحلات المحفوظة',
                          'Saved trips',
                        ),
                        style: const TextStyle(
                          color: wayvoWhite,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    Text(
                      '${_savedTrips.length}',
                      style: const TextStyle(
                        color: wayvoGreen,
                      ),
                    ),
                  ],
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
                              ),
                            ),
                            subtitle: Text(
                              '${trip['distance'] ?? ''} • '
                              '${trip['duration'] ?? ''}',
                              style: const TextStyle(
                                color: wayvoMuted,
                              ),
                            ),
                            trailing: const Icon(
                              Icons.arrow_forward_ios,
                              color: wayvoGreen,
                              size: 15,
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
              Padding(
                padding: const EdgeInsets.all(12),
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: sheetContext,
                      builder: (dialogContext) {
                        return AlertDialog(
                          backgroundColor: wayvoDeep,
                          title: Text(
                            _t(
                              'حذف سجل الرحلات؟',
                              'Delete trip history?',
                            ),
                            style: const TextStyle(
                              color: wayvoWhite,
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, false),
                              child: Text(_t('إلغاء', 'Cancel')),
                            ),
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, true),
                              child: Text(
                                _t('حذف', 'Delete'),
                                style: const TextStyle(
                                  color: Colors.redAccent,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    );

                    if (confirm != true) return;

                    final prefs =
                        await SharedPreferences.getInstance();

                    await prefs.remove('wayvo_trips');

                    _savedTrips.clear();

                    if (mounted) setState(() {});

                    if (sheetContext.mounted) {
                      Navigator.pop(sheetContext);
                    }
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
              ),
            ],
          ),
        );
      },
    );
  }// ======================================================
// WAYVO PART 4 - COMPLETE INTEGRATED SECTION
// Favorites + Settings + Drawer + Helper Widgets
// ======================================================

// ======================================================
// ADDITIONAL STATE VARIABLES
// ======================================================

String? _pendingFavoriteKey;

Map<String, dynamic> _favoritePlaces = {};

List<Map<String, dynamic>> _recentPlaces = [];

List<Map<String, dynamic>> _savedTrips = [];

final TextEditingController _searchController =
    TextEditingController();

final DraggableScrollableController _searchSheetController =
    DraggableScrollableController();

double _searchSheetSize = 0.29;

bool _isSelectingRoute = false;


// ======================================================
// SELECT DESTINATION
// ======================================================

Future<void> _selectDestination(
  String destination,
  double latitude,
  double longitude,
) async {
  if (!mounted) return;

  setState(() {
    _destinationName = destination;
    _destinationLatitude = latitude;
    _destinationLongitude = longitude;
    _isSelectingRoute = true;
  });

  _addRecentPlace(destination);

  // Save favorite when user is selecting home/work/family/friend.
  final pendingKey = _pendingFavoriteKey;

  if (pendingKey != null) {
    _favoritePlaces[pendingKey] = {
      'name': destination,
      'latitude': latitude,
      'longitude': longitude,
    };

    _pendingFavoriteKey = null;

    await _saveFavoritePlaces();

    if (!mounted) return;

    _showMessage('تم حفظ المكان المفضل بنجاح');
  }

  await _calculateRoute(latitude, longitude);

  if (!mounted) return;

  setState(() {
    _isSelectingRoute = false;
  });
}


// ======================================================
// SAVE FAVORITE PLACE
// ======================================================

Future<void> _saveFavoritePlace(String key) async {
  final labels = {
    'home': 'المنزل',
    'work': 'العمل',
    'family': 'العائلة',
    'friend': 'الأصدقاء',
  };

  final label = labels[key] ?? 'المكان المفضل';

  final controller = TextEditingController();

  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: wayvoDeep,
        title: Text(
          'تحديد $label',
          style: const TextStyle(color: Colors.white),
        ),
        content: TextField(
          controller: controller,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'اكتب اسم المنطقة أو العنوان',
            hintStyle: TextStyle(color: wayvoMuted),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
            },
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(
                dialogContext,
                controller.text.trim(),
              );
            },
            child: const Text(
              'بحث',
              style: TextStyle(color: wayvoGreen),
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


// ======================================================
// DRAWER
// ======================================================

Widget _buildWayvoDrawer() {
  return Drawer(
    backgroundColor: wayvoDeep,
    child: SafeArea(
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  wayvoGreen,
                  wayvoDeep,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.navigation_rounded,
                  color: Colors.white,
                  size: 48,
                ),
                SizedBox(height: 12),
                Text(
                  'WAYVO',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 27,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  'رحلتك تبدأ من هنا',
                  style: TextStyle(
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                _drawerItem(
                  Icons.home_rounded,
                  'الرئيسية',
                  () => Navigator.pop(context),
                ),
                _drawerItem(
                  Icons.history_rounded,
                  'الرحلات السابقة',
                  () {
                    Navigator.pop(context);
                    _showSavedTrips();
                  },
                ),
                _drawerItem(
                  Icons.favorite_rounded,
                  'الأماكن المفضلة',
                  () {
                    Navigator.pop(context);
                    _showFavorites();
                  },
                ),
                _drawerItem(
                  Icons.settings_rounded,
                  'الإعدادات',
                  () {
                    Navigator.pop(context);
                    _openSettings();
                  },
                ),
                _drawerItem(
                  Icons.map_rounded,
                  'إعدادات الخريطة',
                  () {
                    Navigator.pop(context);
                    _openSettings();
                  },
                ),
                _drawerItem(
                  Icons.info_outline,
                  'حول WAYVO',
                  () {
                    Navigator.pop(context);
                    _showAboutWayvo();
                  },
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(18),
            child: Text(
              'WAYVO Navigation',
              style: TextStyle(
                color: Colors.white54,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}


Widget _drawerItem(
  IconData icon,
  String title,
  VoidCallback onTap,
) {
  return ListTile(
    leading: Icon(
      icon,
      color: wayvoGreen,
    ),
    title: Text(
      title,
      style: const TextStyle(
        color: Colors.white,
      ),
    ),
    trailing: const Icon(
      Icons.chevron_right,
      color: Colors.white38,
    ),
    onTap: onTap,
  );
}


// ======================================================
// SETTINGS
// ======================================================

void _openSettings() {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (context, refresh) {
          return Container(
            height:
                MediaQuery.of(context).size.height * 0.78,
            decoration: const BoxDecoration(
              color: wayvoDeep,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(28),
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 15),
                  const Text(
                    'إعدادات WAYVO',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.all(18),
                      children: [
                        _settingsSection(
                          'الخريطة والمظهر',
                        ),
                        SwitchListTile(
                          value: _darkTheme,
                          activeThumbColor: wayvoGreen,
                          title: const Text(
                            'الخريطة الداكنة',
                            style: TextStyle(
                              color: Colors.white,
                            ),
                          ),
                          onChanged: (value) async {
                            setState(() {
                              _darkTheme = value;
                            });

                            refresh(() {});

                            await _saveSettings();
                          },
                        ),
                        _settingsSection(
                          'الصوت والملاحة',
                        ),
                        SwitchListTile(
                          value: _voiceEnabled,
                          activeThumbColor: wayvoGreen,
                          title: const Text(
                            'التوجيه الصوتي',
                            style: TextStyle(
                              color: Colors.white,
                            ),
                          ),
                          onChanged: (value) async {
                            setState(() {
                              _voiceEnabled = value;
                            });

                            refresh(() {});

                            await _saveSettings();
                          },
                        ),
                        SwitchListTile(
                          value: _arabicVoice,
                          activeThumbColor: wayvoGreen,
                          title: const Text(
                            'الصوت العربي',
                            style: TextStyle(
                              color: Colors.white,
                            ),
                          ),
                          onChanged: (value) async {
                            setState(() {
                              _arabicVoice = value;
                            });

                            refresh(() {});

                            await _saveSettings();

                            await _initTts();
                          },
                        ),
                        _settingsSection(
                          'معلومات التطبيق',
                        ),
                        ListTile(
                          leading: const Icon(
                            Icons.info_outline,
                            color: wayvoGreen,
                          ),
                          title: const Text(
                            'حول WAYVO',
                            style: TextStyle(
                              color: Colors.white,
                            ),
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            _showAboutWayvo();
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}


Widget _settingsSection(String title) {
  return Padding(
    padding: const EdgeInsets.only(
      top: 18,
      bottom: 8,
    ),
    child: Align(
      alignment: Alignment.centerRight,
      child: Text(
        title,
        style: const TextStyle(
          color: wayvoGreen,
          fontSize: 15,
          fontWeight: FontWeight.bold,
        ),
      ),
    ),
  );
}


// ======================================================
// FAVORITES SCREEN
// ======================================================

void _showFavorites() {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) {
      return Container(
        height:
            MediaQuery.of(context).size.height * 0.65,
        padding: const EdgeInsets.all(18),
        decoration: const BoxDecoration(
          color: wayvoDeep,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(26),
          ),
        ),
        child: Column(
          children: [
            const Text(
              'الأماكن المفضلة',
              style: TextStyle(
                color: Colors.white,
                fontSize: 21,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 18),
            Expanded(
              child: ListView(
                children: [
                  _favoriteTile(
                    'home',
                    'المنزل',
                    Icons.home_rounded,
                  ),
                  _favoriteTile(
                    'work',
                    'العمل',
                    Icons.work_rounded,
                  ),
                  _favoriteTile(
                    'family',
                    'العائلة',
                    Icons.family_restroom_rounded,
                  ),
                  _favoriteTile(
                    'friend',
                    'الأصدقاء',
                    Icons.people_rounded,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}


Widget _favoriteTile(
  String key,
  String title,
  IconData icon,
) {
  final place = _favoritePlaces[key];

  return Card(
    color: wayvoCard,
    child: ListTile(
      leading: Icon(
        icon,
        color: wayvoGreen,
      ),
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
        ),
      ),
      subtitle: Text(
        place == null
            ? 'لم يتم تحديد الموقع'
            : '${place['name'] ?? ''}',
        style: const TextStyle(
          color: wayvoMuted,
        ),
      ),
      trailing: Icon(
        place == null
            ? Icons.add_circle_outline
            : Icons.navigation_rounded,
        color: wayvoGreen,
      ),
      onTap: () {
        Navigator.pop(context);

        if (place == null) {
          _saveFavoritePlace(key);
        } else {
          _openFavoritePlace(key);
        }
      },
    ),
  );
}


// ======================================================
// QUICK PLACE BUTTON
// ======================================================

Widget _quickPlaceButton(
  String key,
  String title,
  IconData icon,
) {
  final place = _favoritePlaces[key];

  return InkWell(
    borderRadius: BorderRadius.circular(16),
    onTap: () {
      if (place == null) {
        _saveFavoritePlace(key);
      } else {
        _openFavoritePlace(key);
      }
    },
    child: Container(
      width: 82,
      padding: const EdgeInsets.symmetric(
        vertical: 12,
        horizontal: 7,
      ),
      decoration: BoxDecoration(
        color: wayvoCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.22),
        ),
      ),
      child: Column(
        children: [
          Icon(
            icon,
            color: wayvoGreen,
            size: 24,
          ),
          const SizedBox(height: 7),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
            ),
          ),
        ],
      ),
    ),
  );
}


// ======================================================
// MESSAGE
// ======================================================

void _showMessage(String message) {
  if (!mounted) return;

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: wayvoCard,
      behavior: SnackBarBehavior.floating,
    ),
  );
}


// ======================================================
// ROUND BUTTON
// ======================================================

Widget _roundButton({
  required IconData icon,
  required VoidCallback onTap,
  String? tooltip,
}) {
  return Tooltip(
    message: tooltip ?? '',
    child: Material(
      color: wayvoDeep.withValues(alpha: 0.94),
      shape: const CircleBorder(),
      elevation: 5,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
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


// ======================================================
// SPEED CARD
// ======================================================

Widget _speedCard() {
  return Container(
    padding: const EdgeInsets.symmetric(
      horizontal: 15,
      vertical: 10,
    ),
    decoration: BoxDecoration(
      color: wayvoDeep.withValues(alpha: 0.95),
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
            color: Colors.white,
            fontSize: 25,
            fontWeight: FontWeight.bold,
          ),
        ),
        const Text(
          'كم/س',
          style: TextStyle(
            color: wayvoMuted,
            fontSize: 11,
          ),
        ),
      ],
    ),
  );
}


// ======================================================
// ABOUT WAYVO
// ======================================================

void _showAboutWayvo() {
  showDialog(
    context: context,
    builder: (context) {
      return AlertDialog(
        backgroundColor: wayvoDeep,
        title: const Text(
          'WAYVO',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: wayvoGreen,
            fontSize: 26,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: const Text(
          'WAYVO Navigation\n'
          'منصة ملاحة وتنقل ذكية.\n\n'
          'صُممت لتسهيل الوصول إلى وجهتك '
          'وتحسين تجربة القيادة والتنقل.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            height: 1.7,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'إغلاق',
              style: TextStyle(
                color: wayvoGreen,
              ),
            ),
          ),
        ],
      );
    },
  );
}

// ======================================================
// END OF PART 4
// ======================================================// ======================================================
// WAYVO PART 5 - MAIN UI AND NAVIGATION INTERFACE
// ======================================================

// ======================================================
// HOME SEARCH SHEET
// ======================================================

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
          boxShadow: [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 15,
              offset: Offset(0, -4),
            ),
          ],
        ),
        child: ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
          children: [
            Center(
              child: Container(
                width: 42,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.white38,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),

            const SizedBox(height: 18),

            // Search field
            Container(
              decoration: BoxDecoration(
                color: wayvoCard,
                borderRadius: BorderRadius.circular(17),
              ),
              child: TextField(
                controller: _searchController,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                ),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _searchDestination(),
                decoration: InputDecoration(
                  hintText: 'إلى أين تريد الذهاب؟',
                  hintStyle: const TextStyle(
                    color: wayvoMuted,
                  ),
                  prefixIcon: const Icon(
                    Icons.search,
                    color: wayvoGreen,
                  ),
                  suffixIcon: IconButton(
                    icon: const Icon(
                      Icons.arrow_forward_rounded,
                      color: wayvoGreen,
                    ),
                    onPressed: _searchDestination,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 17,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 20),

            const Text(
              'أماكنك السريعة',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 12),

            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _quickPlaceButton(
                    'home',
                    'المنزل',
                    Icons.home_rounded,
                  ),
                  const SizedBox(width: 9),
                  _quickPlaceButton(
                    'work',
                    'العمل',
                    Icons.work_rounded,
                  ),
                  const SizedBox(width: 9),
                  _quickPlaceButton(
                    'family',
                    'العائلة',
                    Icons.family_restroom_rounded,
                  ),
                  const SizedBox(width: 9),
                  _quickPlaceButton(
                    'friend',
                    'الأصدقاء',
                    Icons.people_rounded,
                  ),
                ],
              ),
            ),

            const SizedBox(height: 22),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'عمليات البحث الأخيرة',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (_recentPlaces.isNotEmpty)
                  TextButton(
                    onPressed: _clearRecentPlaces,
                    child: const Text(
                      'مسح الكل',
                      style: TextStyle(
                        color: wayvoGreen,
                      ),
                    ),
                  ),
              ],
            ),

            if (_recentPlaces.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  'ستظهر هنا وجهاتك التي بحثت عنها',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: wayvoMuted,
                  ),
                ),
              )
            else
              ..._recentPlaces.map((place) {
                final name = place['name']?.toString() ?? '';

                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    backgroundColor: wayvoCard,
                    child: Icon(
                      Icons.history,
                      color: wayvoGreen,
                    ),
                  ),
                  title: Text(
                    name,
                    style: const TextStyle(
                      color: Colors.white,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.arrow_forward_ios,
                    size: 15,
                    color: wayvoMuted,
                  ),
                  onTap: () {
                    _searchController.text = name;
                    _searchDestination();
                  },
                );
              }),

            if (_destinationName != null) ...[
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: wayvoCard,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'الوجهة المحددة',
                      style: TextStyle(
                        color: wayvoMuted,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      _destinationName!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: wayvoGreen,
                              foregroundColor: wayvoDeep,
                            ),
                            onPressed: _isSelectingRoute
                                ? null
                                : _showRouteOptions,
                            icon: const Icon(
                              Icons.alt_route,
                            ),
                            label: const Text('المسارات'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: wayvoDeep,
                            ),
                            onPressed: _isSelectingRoute
                                ? null
                                : _startNavigation,
                            icon: const Icon(
                              Icons.navigation,
                            ),
                            label: const Text('ابدأ'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}


// ======================================================
// NAVIGATION TOP PANEL
// ======================================================

Widget _buildNavigationTopPanel() {
  return SafeArea(
    child: Container(
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.45),
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 12,
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(
            Icons.turn_right_rounded,
            color: wayvoGreen,
            size: 35,
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _nextInstruction,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  _trafficLabel,
                  style: const TextStyle(
                    color: wayvoMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _stopNavigation,
            icon: const Icon(
              Icons.close_rounded,
              color: Colors.white,
            ),
          ),
        ],
      ),
    ),
  );
}


// ======================================================
// NAVIGATION BOTTOM PANEL
// ======================================================

Widget _buildNavigationBottomPanel() {
  return SafeArea(
    top: false,
    child: Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(23),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.35),
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 15,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _navigationInfo(
                'المتبقي',
                '${(_remainingDistanceMeters / 1000).toStringAsFixed(1)} كم',
                Icons.route_rounded,
              ),
              _navigationInfo(
                'الوقت',
                '${(_remainingDurationSeconds / 60).ceil()} دقيقة',
                Icons.access_time_rounded,
              ),
              _navigationInfo(
                'السرعة',
                '${_speedKmh.toStringAsFixed(0)} كم/س',
                Icons.speed_rounded,
              ),
            ],
          ),

          const SizedBox(height: 16),

          const Divider(
            color: Colors.white24,
          ),

          Row(
            children: [
              Expanded(
                child: Text(
                  _destinationName ?? 'الوجهة',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              if (_arrivalTime != null)
                Text(
                  'الوصول ${_arrivalTime!.hour.toString().padLeft(2, '0')}:${_arrivalTime!.minute.toString().padLeft(2, '0')}',
                  style: const TextStyle(
                    color: wayvoGreen,
                    fontSize: 13,
                  ),
                ),
            ],
          ),

          const SizedBox(height: 14),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: wayvoGreen,
                foregroundColor: wayvoDeep,
                padding: const EdgeInsets.symmetric(
                  vertical: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _stopNavigation,
              icon: const Icon(
                Icons.stop_circle_outlined,
              ),
              label: const Text(
                'إنهاء الملاحة',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}


// ======================================================
// NAVIGATION INFORMATION
// ======================================================

Widget _navigationInfo(
  String title,
  String value,
  IconData icon,
) {
  return Column(
    children: [
      Icon(
        icon,
        color: wayvoGreen,
        size: 22,
      ),
      const SizedBox(height: 7),
      Text(
        value,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 15,
          fontWeight: FontWeight.bold,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        title,
        style: const TextStyle(
          color: wayvoMuted,
          fontSize: 11,
        ),
      ),
    ],
  );
}


// ======================================================
// MAIN BUILD
// ======================================================

@override
Widget build(BuildContext context) {
  return Scaffold(
    backgroundColor: wayvoBackground,
    drawer: _isNavigating ? null : _buildWayvoDrawer(),

    body: Stack(
      children: [
        // Main Mapbox map
        Positioned.fill(
          child: _buildMap(),
        ),

        // Home screen
        if (!_isNavigating) ...[
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 8,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Builder(
                    builder: (context) {
                      return _roundButton(
                        icon: Icons.menu_rounded,
                        tooltip: 'القائمة',
                        onTap: () {
                          Scaffold.of(context).openDrawer();
                        },
                      );
                    },
                  ),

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
                        letterSpacing: 2,
                      ),
                    ),
                  ),

                  _roundButton(
                    icon: Icons.settings_rounded,
                    tooltip: 'الإعدادات',
                    onTap: _openSettings,
                  ),
                ],
              ),
            ),
          ),

          // Map controls
          Positioned(
            right: 14,
            bottom: _searchSheetSize * MediaQuery.of(context).size.height + 18,
            child: Column(
              children: [
                _roundButton(
                  icon: Icons.my_location_rounded,
                  tooltip: 'موقعي الحالي',
                  onTap: _moveToCurrentLocation,
                ),
                const SizedBox(height: 12),
                _roundButton(
                  icon: _is3D
                      ? Icons.threed_rotation_rounded
                      : Icons.looks_one_rounded,
                  tooltip: 'تغيير عرض الخريطة',
                  onTap: _toggle3D,
                ),
              ],
            ),
          ),

          // Search panel
          Positioned.fill(
            child: _buildHomeSearchSheet(),
          ),
        ],

        // Navigation mode
        if (_isNavigating) ...[
          Align(
            alignment: Alignment.topCenter,
            child: _buildNavigationTopPanel(),
          ),

          Align(
            alignment: Alignment.bottomCenter,
            child: _buildNavigationBottomPanel(),
          ),

          Positioned(
            right: 14,
            top: 150,
            child: Column(
              children: [
                _speedCard(),
                const SizedBox(height: 12),
                _roundButton(
                  icon: Icons.my_location_rounded,
                  tooltip: 'متابعة موقعي',
                  onTap: _followNavigation,
                ),
                const SizedBox(height: 12),
                _roundButton(
                  icon: Icons.volume_up_rounded,
                  tooltip: 'الصوت',
                  onTap: () async {
                    setState(() {
                      _voiceEnabled = !_voiceEnabled;
                    });

                    await _saveSettings();

                    _showMessage(
                      _voiceEnabled
                          ? 'تم تشغيل التوجيه الصوتي'
                          : 'تم إيقاف التوجيه الصوتي',
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}

// ======================================================
// END OF WAYVO PART 5
// ======================================================

// نهاية class _NavigationPageState
} 
