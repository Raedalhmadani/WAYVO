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
// WAYVO — CORE CONFIGURATION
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

  // ===================================================
  // MAP
  // ===================================================

  MapboxMap? _map;

  bool _mapStyleLoaded = false;
  bool _routeLayerReady = false;
  bool _locationPuckEnabled = false;
  bool _loadingArrow = false;

  Uint8List? _arrowBytes;

  static const String _routeSourceId =
      'wayvo-route-source';

  static const String _routeOutlineLayerId =
      'wayvo-route-outline';

  static const String _routeLayerId =
      'wayvo-route-layer';

  // ===================================================
  // CONTROLLERS
  // ===================================================

  final TextEditingController _searchController =
      TextEditingController();

  final FlutterTts _tts = FlutterTts();

  final DraggableScrollableController
      _searchSheetController =
      DraggableScrollableController();

  // ===================================================
  // GPS
  // ===================================================

  geo.Position? _currentPosition;

  StreamSubscription<geo.Position>? _gpsSubscription;

  // ===================================================
  // DATA
  // ===================================================

  List<Map<String, dynamic>> _searchResults = [];

  List<Map<String, dynamic>> _savedTrips = [];

  List<Map<String, dynamic>> _recentPlaces = [];

  List<Map<String, dynamic>> _routeOptions = [];

  List<List<double>> _routeCoordinates = [];

  List<Map<String, dynamic>> _routeSteps = [];

  final Map<String, Map<String, dynamic>>
      _favoritePlaces = {};

  // ===================================================
  // TEXT
  // ===================================================

  String _destinationName = '';

  String _statusMessage = 'جاهز للانطلاق';

  String _distanceText = '--';

  String _durationText = '--';

  String _arrivalTimeText = '--:--';

  String _nextInstruction = 'ابحث عن وجهتك';

  String _maneuverDistanceText = '';

  // ===================================================
  // NUMBERS
  // ===================================================

  double _speedKmh = 0;

  double _destinationLongitude = 0;

  double _destinationLatitude = 0;

  double _remainingDistanceMeters = 0;

  double _remainingDurationSeconds = 0;

  // ===================================================
  // FLAGS
  // ===================================================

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
  // INITIALIZATION
  // ===================================================

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _searchSheetController.addListener(
      _onSearchSheetChanged,
    );

    _loadSavedTrips();
    _loadAppSettings();
    _loadFavoritePlaces();
    _loadRecentPlaces();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _checkGps();
      }
    });
  }

  // ===================================================
  // DISPOSAL
  // ===================================================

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

  // ===================================================
  // APP LIFECYCLE
  // ===================================================

  @override
  void didChangeAppLifecycleState(
    AppLifecycleState state,
  ) {
    if (state == AppLifecycleState.resumed) {
      _checkGps();
    }
  }

  // ===================================================
  // LANGUAGE
  // ===================================================

  String _t(String arabic, String english) {
    return _isArabic ? arabic : english;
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
          duration: const Duration(seconds: 3),
        ),
      );
  }

  // ===================================================
  // SEARCH SHEET LISTENER
  // ===================================================

  void _onSearchSheetChanged() {
    if (!mounted ||
        !_searchSheetController.isAttached) {
      return;
    }
  }

  // ===================================================
  // SETTINGS LOAD
  // ===================================================

  Future<void> _loadAppSettings() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      if (!mounted) return;

      setState(() {
        _isArabic =
            prefs.getBool('wayvo_arabic') ?? true;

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

  // ===================================================
  // SETTINGS SAVE
  // ===================================================

  Future<void> _saveAppSettings() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      await prefs.setBool(
        'wayvo_arabic',
        _isArabic,
      );

      await prefs.setBool(
        'wayvo_dark_theme',
        _darkTheme,
      );

      await prefs.setBool(
        'wayvo_kilometers',
        _useKilometers,
      );

      await prefs.setBool(
        'wayvo_voice',
        _voiceEnabled,
      );
    } catch (e) {
      debugPrint('Settings save error: $e');
    }
  }

  // ===================================================
  // VOICE CONFIGURATION
  // ===================================================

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
      debugPrint('TTS configuration error: $e');
    }
  }

  // ===================================================
  // SPEAK
  // ===================================================

  Future<void> _speak(String text) async {
    if (!_voiceEnabled || text.trim().isEmpty) {
      return;
    }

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
        _showMessage(
          _t(
            'يرجى تشغيل خدمة GPS',
            'Please enable GPS',
          ),
        );

        await geo.Geolocator.openLocationSettings();

        return false;
      }

      var permission =
          await geo.Geolocator.checkPermission();

      if (permission ==
          geo.LocationPermission.denied) {
        permission =
            await geo.Geolocator.requestPermission();
      }

      if (permission ==
              geo.LocationPermission.denied ||
          permission ==
              geo.LocationPermission.deniedForever) {
        _showMessage(
          _t(
            'يرجى السماح للتطبيق باستخدام الموقع',
            'Please allow location permission',
          ),
        );

        if (permission ==
            geo.LocationPermission.deniedForever) {
          await geo.Geolocator.openAppSettings();
        }

        return false;
      }

      await _startGPS();

      return true;
    } catch (e) {
      debugPrint('GPS permission error: $e');

      _showMessage(
        _t(
          'تعذر تشغيل GPS',
          'Unable to start GPS',
        ),
      );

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
          accuracy:
              geo.LocationAccuracy.bestForNavigation,
        ),
      );

      if (!mounted) return;

      setState(() {
        _currentPosition = position;

        _gpsEnabled = true;

        _speedKmh = math
            .max(0.0, position.speed * 3.6)
            .toDouble();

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
        locationSettings:
            const geo.LocationSettings(
          accuracy:
              geo.LocationAccuracy.bestForNavigation,
          distanceFilter: 5,
        ),
      ).listen(
        (position) {
          if (!mounted) return;

          setState(() {
            _currentPosition = position;

            _gpsEnabled = true;

            _speedKmh = math
                .max(0.0, position.speed * 3.6)
                .toDouble();
          });

          if (_isNavigating) {
            _followNavigation();
          }
        },
        onError: (error) {
          debugPrint('GPS stream error: $error');

          _showMessage(
            _t(
              'حدث خطأ في تحديث الموقع',
              'Location update error',
            ),
          );
        },
      );
    } catch (e) {
      debugPrint('GPS start error: $e');

      _showMessage(
        _t(
          'لم نتمكن من تحديد موقعك',
          'Could not determine your location',
        ),
      );
    }
  }

// =====================================================
// END PART 1 — DO NOT CLOSE THE CLASS HERE
// =====================================================  // ===================================================
  // LOAD NAVIGATION ARROW
  // ===================================================

  Future<void> _loadArrowImage() async {
    if (_loadingArrow) return;

    _loadingArrow = true;

    try {
      final data = await rootBundle.load(arrowAsset);

      if (!mounted) return;

      _arrowBytes = data.buffer.asUint8List();
    } catch (e) {
      debugPrint('Arrow image load error: $e');
      _arrowBytes = null;
    } finally {
      _loadingArrow = false;
    }
  }

  // ===================================================
  // ENABLE LOCATION PUCK
  // ===================================================

  Future<void> _enableLocationPuck() async {
    if (_map == null || !_mapStyleLoaded) return;

    try {
      if (_arrowBytes == null) {
        await _loadArrowImage();
      }

      if (!mounted || _map == null) return;

      final puck = _arrowBytes != null
          ? LocationPuck(
              locationPuck2D: LocationPuck2D(
                topImage: _arrowBytes,
              ),
            )
          : null;

      await _map!.location.updateSettings(
        LocationComponentSettings(
          enabled: true,
          pulsingEnabled: true,
          puckBearingEnabled: true,
          puckBearing: PuckBearing.HEADING,
          locationPuck: puck,
        ),
      );

      _locationPuckEnabled = true;
    } catch (e) {
      debugPrint('Location puck error: $e');
    }
  }

  // ===================================================
  // MOVE TO CURRENT LOCATION
  // ===================================================

  Future<void> _moveToCurrentLocation() async {
    if (_map == null || _currentPosition == null) {
      return;
    }

    try {
      final position = _currentPosition!;

      await _map!.flyTo(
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
      debugPrint('Move to location error: $e');
    }
  }

  // ===================================================
  // MAP CREATED
  // ===================================================

  Future<void> _onMapCreated(
    MapboxMap mapboxMap,
  ) async {
    _map = mapboxMap;

    try {
      await _configureMap();
    } catch (e) {
      debugPrint('Map creation error: $e');

      _showMessage(
        _t(
          'حدث خطأ أثناء إعداد الخريطة',
          'Map initialization failed',
        ),
      );
    }
  }

  // ===================================================
  // MAP STYLE LOADED
  // ===================================================

  Future<void> _onStyleLoaded(
    StyleLoadedEventData data,
  ) async {
    if (!mounted) return;

    _mapStyleLoaded = true;
    _routeLayerReady = false;

    await _enableLocationPuck();

    if (_routeCoordinates.isNotEmpty) {
      await _drawRoute();
    }

    if (_currentPosition != null) {
      await _moveToCurrentLocation();
    }
  }

  // ===================================================
  // CONFIGURE MAP
  // ===================================================

  Future<void> _configureMap() async {
    if (_map == null) return;

    try {
      await _map!.gestures.updateSettings(
        GesturesSettings(
          rotateEnabled: true,
          scrollEnabled: true,
          pitchEnabled: true,
          doubleTapToZoomInEnabled: true,
          quickZoomEnabled: true,
        ),
      );

      await _map!.compass.updateSettings(
        CompassSettings(
          enabled: true,
        ),
      );

      await _map!.scaleBar.updateSettings(
        ScaleBarSettings(
          enabled: false,
        ),
      );
    } catch (e) {
      debugPrint('Map configuration error: $e');
    }
  }

  // ===================================================
  // BUILD MAP
  // ===================================================

  Widget _buildMap() {
    if (mapboxAccessToken.isEmpty) {
      return Container(
        color: wayvoBackground,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Text(
          _t(
            'رمز Mapbox غير موجود. أضفه في إعدادات البناء.',
            'Mapbox access token is missing.',
          ),
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: wayvoWhite,
            fontSize: 16,
          ),
        ),
      );
    }

    return MapWidget(
      key: const ValueKey('wayvo-map'),
      styleUri: _darkTheme
          ? MapboxStyles.DARK
          : MapboxStyles.MAPBOX_STREETS,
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
      onStyleLoadedListener: _onStyleLoaded,
    );
  }

  // ===================================================
  // LOAD FAVORITES
  // ===================================================

  Future<void> _loadFavoritePlaces() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      final raw = prefs.getString(
        'wayvo_favorite_places',
      );

      if (raw == null || raw.isEmpty) return;

      final decoded = jsonDecode(raw);

      if (decoded is! Map) return;

      if (!mounted) return;

      setState(() {
        _favoritePlaces.clear();

        decoded.forEach((key, value) {
          if (value is Map) {
            _favoritePlaces[key.toString()] =
                Map<String, dynamic>.from(value);
          }
        });
      });
    } catch (e) {
      debugPrint('Load favorites error: $e');
    }
  }

  // ===================================================
  // SAVE FAVORITES
  // ===================================================

  Future<void> _saveFavoritePlaces() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      await prefs.setString(
        'wayvo_favorite_places',
        jsonEncode(_favoritePlaces),
      );
    } catch (e) {
      debugPrint('Save favorites error: $e');
    }
  }

  // ===================================================
  // FAVORITE KEY
  // ===================================================

  String _favoriteKey(
    double longitude,
    double latitude,
  ) {
    return '${longitude.toStringAsFixed(5)}_${latitude.toStringAsFixed(5)}';
  }

  // ===================================================
  // CHECK FAVORITE
  // ===================================================

  bool _isFavorite(
    double longitude,
    double latitude,
  ) {
    final key = _favoriteKey(
      longitude,
      latitude,
    );

    return _favoritePlaces.containsKey(key);
  }

  // ===================================================
  // ADD FAVORITE
  // ===================================================

  Future<void> _addFavorite(
    String name,
    double longitude,
    double latitude,
  ) async {
    final key = _favoriteKey(
      longitude,
      latitude,
    );

    setState(() {
      _favoritePlaces[key] = {
        'name': name,
        'longitude': longitude,
        'latitude': latitude,
        'createdAt': DateTime.now().toIso8601String(),
      };
    });

    await _saveFavoritePlaces();

    if (!mounted) return;

    _showMessage(
      _t(
        'تمت إضافة المكان إلى المفضلة',
        'Place added to favorites',
      ),
    );
  }

  // ===================================================
  // REMOVE FAVORITE
  // ===================================================

  Future<void> _removeFavorite(String key) async {
    if (!_favoritePlaces.containsKey(key)) return;

    setState(() {
      _favoritePlaces.remove(key);
    });

    await _saveFavoritePlaces();

    if (!mounted) return;

    _showMessage(
      _t(
        'تم حذف المكان من المفضلة',
        'Favorite removed',
      ),
    );
  }

  // ===================================================
  // TOGGLE FAVORITE
  // ===================================================

  Future<void> _toggleFavorite(
    String name,
    double longitude,
    double latitude,
  ) async {
    final key = _favoriteKey(
      longitude,
      latitude,
    );

    if (_favoritePlaces.containsKey(key)) {
      await _removeFavorite(key);
    } else {
      await _addFavorite(
        name,
        longitude,
        latitude,
      );
    }
  }

  // ===================================================
  // LOAD RECENT PLACES
  // ===================================================

  Future<void> _loadRecentPlaces() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      final raw = prefs.getString(
        'wayvo_recent_places',
      );

      if (raw == null || raw.isEmpty) return;

      final decoded = jsonDecode(raw);

      if (decoded is! List) return;

      if (!mounted) return;

      setState(() {
        _recentPlaces = decoded
            .where((item) => item is Map)
            .map(
              (item) => Map<String, dynamic>.from(item),
            )
            .toList();
      });
    } catch (e) {
      debugPrint('Load recent places error: $e');
    }
  }

  // ===================================================
  // SAVE RECENT PLACES
  // ===================================================

  Future<void> _saveRecentPlaces() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      await prefs.setString(
        'wayvo_recent_places',
        jsonEncode(_recentPlaces),
      );
    } catch (e) {
      debugPrint('Save recent places error: $e');
    }
  }

  // ===================================================
  // ADD RECENT PLACE
  // ===================================================

  Future<void> _addRecentPlace(
    String name,
    double longitude,
    double latitude,
  ) async {
    final key = _favoriteKey(
      longitude,
      latitude,
    );

    setState(() {
      _recentPlaces.removeWhere((item) {
        final itemKey = _favoriteKey(
          (item['longitude'] as num).toDouble(),
          (item['latitude'] as num).toDouble(),
        );

        return itemKey == key;
      });

      _recentPlaces.insert(
        0,
        {
          'name': name,
          'longitude': longitude,
          'latitude': latitude,
          'visitedAt': DateTime.now().toIso8601String(),
        },
      );

      if (_recentPlaces.length > 30) {
        _recentPlaces =
            _recentPlaces.take(30).toList();
      }
    });

    await _saveRecentPlaces();
  }

  // ===================================================
  // SEARCH DESTINATION
  // ===================================================

  Future<void> _searchDestination() async {
    final query = _searchController.text.trim();

    if (query.isEmpty) {
      _showMessage(
        _t(
          'اكتب اسم المكان الذي تريد البحث عنه',
          'Enter a destination to search',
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

    if (!mounted) return;

    setState(() {
      _isSearching = true;
      _searchResults.clear();
      _pendingFavoriteKey = null;
    });

    try {
      final uri = Uri.https(
        'api.mapbox.com',
        '/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json',
        {
          'access_token': mapboxAccessToken,
          'country': 'IQ',
          'language': _isArabic ? 'ar,en' : 'en,ar',
          'limit': '10',
          'types':
              'country,region,district,place,locality,neighborhood,address,poi',
          'autocomplete': 'true',
        },
      );

      final response = await http
          .get(uri)
          .timeout(
            const Duration(seconds: 20),
          );

      if (response.statusCode != 200) {
        throw Exception(
          'Mapbox search HTTP ${response.statusCode}',
        );
      }

      final decoded = jsonDecode(response.body);

      if (decoded is! Map ||
          decoded['features'] is! List) {
        throw Exception('Invalid search response');
      }

      final features =
          decoded['features'] as List;

      final results = <Map<String, dynamic>>[];

      for (final feature in features) {
        if (feature is! Map) continue;

        final geometry = feature['geometry'];

        if (geometry is! Map) continue;

        final coordinates =
            geometry['coordinates'];

        if (coordinates is! List ||
            coordinates.length < 2) {
          continue;
        }

        final longitude =
            (coordinates[0] as num).toDouble();

        final latitude =
            (coordinates[1] as num).toDouble();

        final name =
            feature['place_name']?.toString() ??
            feature['text']?.toString() ??
            '';

        if (name.isEmpty) continue;

        results.add({
          'name': name,
          'longitude': longitude,
          'latitude': latitude,
          'placeName':
              feature['text']?.toString() ?? name,
          'placeType':
              feature['place_type'] is List
                  ? (feature['place_type'] as List)
                      .join(', ')
                  : '',
        });
      }

      if (!mounted) return;

      setState(() {
        _searchResults = results;
      });

      if (results.isEmpty) {
        _pendingFavoriteKey = null;

        _showMessage(
          _t(
            'لم يتم العثور على نتائج داخل العراق',
            'No results found in Iraq',
          ),
        );

        return;
      }

      _showSearchResults();
    } catch (e) {
      debugPrint('Destination search error: $e');

      _pendingFavoriteKey = null;

      _showMessage(
        _t(
          'تعذر البحث. تحقق من اتصال الإنترنت',
          'Search failed. Check your internet connection',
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

  // ===================================================
  // SHOW SEARCH RESULTS
  // ===================================================

  void _showSearchResults() {
    if (!mounted) return;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, modalSetState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(
                16,
                12,
                16,
                24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(
                      color: wayvoMuted.withValues(
                        alpha: 0.4,
                      ),
                      borderRadius:
                          BorderRadius.circular(10),
                    ),
                  ),

                  const SizedBox(height: 16),

                  Row(
                    children: [
                      const Icon(
                        Icons.location_on,
                        color: wayvoGreen,
                      ),

                      const SizedBox(width: 8),

                      Expanded(
                        child: Text(
                          _t(
                            'نتائج البحث',
                            'Search results',
                          ),
                          style: const TextStyle(
                            color: wayvoWhite,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),

                      Text(
                        '${_searchResults.length}',
                        style: const TextStyle(
                          color: wayvoGreen,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _searchResults.length,
                      separatorBuilder: (_, __) {
                        return Divider(
                          color: wayvoMuted.withValues(
                            alpha: 0.12,
                          ),
                        );
                      },
                      itemBuilder: (context, index) {
                        final place =
                            _searchResults[index];

                        final name =
                            place['name'].toString();

                        final longitude =
                            (place['longitude'] as num)
                                .toDouble();

                        final latitude =
                            (place['latitude'] as num)
                                .toDouble();

                        final favorite =
                            _isFavorite(
                          longitude,
                          latitude,
                        );

                        return ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: wayvoCard,
                            child: Icon(
                              Icons.place,
                              color: wayvoGreen,
                            ),
                          ),

                          title: Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: wayvoWhite,
                              fontSize: 14,
                            ),
                          ),

                          subtitle: Text(
                            place['placeType']?.toString() ??
                                '',
                            style: const TextStyle(
                              color: wayvoMuted,
                              fontSize: 11,
                            ),
                          ),

                          trailing: IconButton(
                            tooltip: favorite
                                ? _t(
                                    'إزالة من المفضلة',
                                    'Remove favorite',
                                  )
                                : _t(
                                    'إضافة للمفضلة',
                                    'Add favorite',
                                  ),
                            icon: Icon(
                              favorite
                                  ? Icons.favorite
                                  : Icons.favorite_border,
                              color: favorite
                                  ? Colors.redAccent
                                  : wayvoGreen,
                            ),
                            onPressed: () async {
                              await _toggleFavorite(
                                name,
                                longitude,
                                latitude,
                              );

                              modalSetState(() {});
                            },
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
      },
    );
  }  // ===================================================
  // SELECT DESTINATION
  // ===================================================

  Future<void> _selectDestination(
    Map<String, dynamic> place,
  ) async {
    try {
      final longitude =
          (place['longitude'] as num).toDouble();

      final latitude =
          (place['latitude'] as num).toDouble();

      final name = place['name']?.toString() ?? '';

      if (name.isEmpty) return;

      if (_currentPosition == null) {
        final hasGps = await _checkGps();

        if (!hasGps || _currentPosition == null) {
          _showMessage(
            _t(
              'تعذر تحديد موقع الانطلاق',
              'Could not determine starting location',
            ),
          );
          return;
        }
      }

      if (!mounted) return;

      setState(() {
        _destinationName = name;
        _destinationLongitude = longitude;
        _destinationLatitude = latitude;

        _routeOptions.clear();
        _routeCoordinates.clear();
        _routeSteps.clear();

        _isNavigating = false;
        _isSelectingRoute = true;

        _nextInstruction = _t(
          'جارٍ حساب الطريق...',
          'Calculating route...',
        );

        _statusMessage = _t(
          'جارٍ البحث عن أفضل طريق',
          'Finding the best route',
        );
      });

      await _addRecentPlace(
        name,
        longitude,
        latitude,
      );

      await _fetchRoutes();
    } catch (e) {
      debugPrint('Select destination error: $e');

      if (mounted) {
        setState(() {
          _isSelectingRoute = false;
        });

        _showMessage(
          _t(
            'تعذر اختيار الوجهة',
            'Could not select destination',
          ),
        );
      }
    }
  }

  // ===================================================
  // FETCH ROUTES FROM MAPBOX
  // ===================================================

  Future<void> _fetchRoutes() async {
    if (_currentPosition == null) return;

    if (mapboxAccessToken.isEmpty) {
      _showMessage(
        _t(
          'رمز Mapbox غير موجود',
          'Mapbox token is missing',
        ),
      );
      return;
    }

    try {
      final start = _currentPosition!;

      final coordinates =
          '${start.longitude},${start.latitude};'
          '$_destinationLongitude,$_destinationLatitude';

      final uri = Uri.https(
        'api.mapbox.com',
        '/directions/v5/mapbox/driving/$coordinates',
        {
          'access_token': mapboxAccessToken,
          'alternatives': 'true',
          'geometries': 'geojson',
          'overview': 'full',
          'steps': 'true',
          'voice_instructions': 'true',
          'banner_instructions': 'true',
          'language': _isArabic ? 'ar' : 'en',
          'roundabout_exits': 'true',
        },
      );

      final response = await http
          .get(uri)
          .timeout(
            const Duration(seconds: 30),
          );

      if (response.statusCode != 200) {
        throw Exception(
          'Directions HTTP ${response.statusCode}: '
          '${response.body}',
        );
      }

      final decoded = jsonDecode(response.body);

      if (decoded is! Map ||
          decoded['routes'] is! List) {
        throw Exception('Invalid directions response');
      }

      final routes = decoded['routes'] as List;

      final validRoutes = <Map<String, dynamic>>[];

      for (final route in routes) {
        if (route is! Map) continue;

        final geometry = route['geometry'];

        if (geometry is! Map) continue;

        final rawCoordinates =
            geometry['coordinates'];

        if (rawCoordinates is! List ||
            rawCoordinates.length < 2) {
          continue;
        }

        validRoutes.add(
          Map<String, dynamic>.from(route),
        );
      }

      if (validRoutes.isEmpty) {
        throw Exception('No valid routes found');
      }

      if (!mounted) return;

      setState(() {
        _routeOptions = validRoutes;
        _selectedRouteIndex = 0;
        _isSelectingRoute = false;
      });

      await _applySelectedRoute(0);

      if (mounted) {
        setState(() {
          _statusMessage = _t(
            'تم العثور على الطريق',
            'Route found',
          );
        });
      }
    } catch (e) {
      debugPrint('Fetch routes error: $e');

      if (!mounted) return;

      setState(() {
        _isSelectingRoute = false;
        _routeOptions.clear();
      });

      _showMessage(
        _t(
          'تعذر حساب الطريق. تحقق من الإنترنت',
          'Could not calculate route. Check your internet',
        ),
      );
    }
  }

  // ===================================================
  // APPLY SELECTED ROUTE
  // ===================================================

  Future<void> _applySelectedRoute(
    int index,
  ) async {
    if (index < 0 ||
        index >= _routeOptions.length) {
      return;
    }

    try {
      final route = _routeOptions[index];

      final geometry = route['geometry'];

      if (geometry is! Map) return;

      final rawCoordinates =
          geometry['coordinates'];

      if (rawCoordinates is! List) return;

      final coordinates = <List<double>>[];

      for (final item in rawCoordinates) {
        if (item is! List || item.length < 2) {
          continue;
        }

        final longitude =
            (item[0] as num).toDouble();

        final latitude =
            (item[1] as num).toDouble();

        coordinates.add([
          longitude,
          latitude,
        ]);
      }

      if (coordinates.length < 2) return;

      final distance =
          (route['distance'] as num?)?.toDouble() ?? 0;

      final duration =
          (route['duration'] as num?)?.toDouble() ?? 0;

      final steps = <Map<String, dynamic>>[];

      final legs = route['legs'];

      if (legs is List) {
        for (final leg in legs) {
          if (leg is! Map) continue;

          final legSteps = leg['steps'];

          if (legSteps is! List) continue;

          for (final step in legSteps) {
            if (step is! Map) continue;

            final maneuver = step['maneuver'];

            final maneuverMap =
                maneuver is Map ? maneuver : <String, dynamic>{};

            final voiceInstructions =
                step['voiceInstructions'];

            String instruction = '';

            if (voiceInstructions is List &&
                voiceInstructions.isNotEmpty) {
              final firstVoice =
                  voiceInstructions.first;

              if (firstVoice is Map) {
                instruction =
                    firstVoice['announcement']
                            ?.toString() ??
                        firstVoice['ssmlAnnouncement']
                            ?.toString() ??
                        '';
              }
            }

            if (instruction.isEmpty) {
              instruction =
                  maneuverMap['instruction']?.toString() ??
                  maneuverMap['modifier']?.toString() ??
                  maneuverMap['type']?.toString() ??
                  '';
            }

            final stepDistance =
                (step['distance'] as num?)?.toDouble() ?? 0;

            steps.add({
              'instruction': instruction,
              'distance': stepDistance,
              'type':
                  maneuverMap['type']?.toString() ?? '',
              'modifier':
                  maneuverMap['modifier']?.toString() ?? '',
              'location':
                  maneuverMap['location'] is List
                      ? maneuverMap['location']
                      : null,
            });
          }
        }
      }

      if (!mounted) return;

      setState(() {
        _selectedRouteIndex = index;

        _routeCoordinates = coordinates;

        _routeSteps = steps;

        _currentStepIndex = 0;

        _remainingDistanceMeters = distance;

        _remainingDurationSeconds = duration;

        _distanceText = _formatDistance(distance);

        _durationText = _formatDuration(duration);

        _arrivalTimeText = _calculateArrivalTime(
          duration,
        );

        _nextInstruction = steps.isNotEmpty
            ? steps.first['instruction'].toString()
            : _t(
                'اتبع الطريق إلى وجهتك',
                'Follow the route to your destination',
              );

        _maneuverDistanceText = '';

        _offRouteCount = 0;

        _rerouteInProgress = false;
      });

      await _drawRoute();

      await _fitRouteOnMap();
    } catch (e) {
      debugPrint('Apply route error: $e');

      _showMessage(
        _t(
          'حدث خطأ في تجهيز المسار',
          'Could not prepare route',
        ),
      );
    }
  }

  // ===================================================
  // DRAW ROUTE
  // ===================================================

  Future<void> _drawRoute() async {
    if (_map == null ||
        !_mapStyleLoaded ||
        _routeCoordinates.length < 2) {
      return;
    }

    try {
      final feature = {
        'type': 'Feature',
        'properties': <String, dynamic>{},
        'geometry': {
          'type': 'LineString',
          'coordinates': _routeCoordinates,
        },
      };

      final geoJson = jsonEncode({
        'type': 'FeatureCollection',
        'features': [feature],
      });

      try {
        await _map!.style.removeStyleLayer(
          _routeLayerId,
        );
      } catch (_) {}

      try {
        await _map!.style.removeStyleLayer(
          _routeOutlineLayerId,
        );
      } catch (_) {}

      try {
        await _map!.style.removeStyleSource(
          _routeSourceId,
        );
      } catch (_) {}

      await _map!.style.addSource(
        GeoJsonSource(
          id: _routeSourceId,
          data: geoJson,
        ),
      );

      await _map!.style.addLayer(
        LineLayer(
          id: _routeOutlineLayerId,
          sourceId: _routeSourceId,
          lineColor: 0xFF043A2B,
          lineWidth: 10.0,
          lineCap: LineCap.ROUND,
          lineJoin: LineJoin.ROUND,
        ),
      );

      await _map!.style.addLayer(
        LineLayer(
          id: _routeLayerId,
          sourceId: _routeSourceId,
          lineColor: 0xFF00D99A,
          lineWidth: 6.0,
          lineCap: LineCap.ROUND,
          lineJoin: LineJoin.ROUND,
        ),
      );

      _routeLayerReady = true;
    } catch (e) {
      debugPrint('Draw route error: $e');
      _routeLayerReady = false;
    }
  }

  // ===================================================
  // FIT ROUTE ON MAP
  // ===================================================

  Future<void> _fitRouteOnMap() async {
    if (_map == null ||
        _routeCoordinates.isEmpty) {
      return;
    }

    try {
      final longitudes = _routeCoordinates
          .map((point) => point[0])
          .toList();

      final latitudes = _routeCoordinates
          .map((point) => point[1])
          .toList();

      final west = longitudes.reduce(
        (a, b) => a < b ? a : b,
      );

      final east = longitudes.reduce(
        (a, b) => a > b ? a : b,
      );

      final south = latitudes.reduce(
        (a, b) => a < b ? a : b,
      );

      final north = latitudes.reduce(
        (a, b) => a > b ? a : b,
      );

      final centerLongitude = (west + east) / 2;

      final centerLatitude = (south + north) / 2;

      final longitudeSpan = east - west;
      final latitudeSpan = north - south;

      final largestSpan = math.max(
        longitudeSpan,
        latitudeSpan,
      );

      final zoom = largestSpan < 0.01
          ? 15.0
          : largestSpan < 0.05
              ? 13.0
              : largestSpan < 0.2
                  ? 11.0
                  : largestSpan < 1
                      ? 9.0
                      : largestSpan < 3
                          ? 7.0
                          : 5.5;

      await _map!.flyTo(
        CameraOptions(
          center: Point(
            coordinates: Position(
              centerLongitude,
              centerLatitude,
            ),
          ),
          zoom: zoom,
          pitch: _is3D ? 50 : 0,
        ),
        MapAnimationOptions(
          duration: 1300,
        ),
      );
    } catch (e) {
      debugPrint('Fit route error: $e');
    }
  }

  // ===================================================
  // FORMAT DISTANCE
  // ===================================================

  String _formatDistance(double meters) {
    if (_useKilometers) {
      if (meters >= 1000) {
        return '${(meters / 1000).toStringAsFixed(1)} km';
      }

      return '${meters.toStringAsFixed(0)} m';
    }

    final miles = meters / 1609.344;

    if (miles >= 0.1) {
      return '${miles.toStringAsFixed(1)} mi';
    }

    return '${(meters * 3.28084).toStringAsFixed(0)} ft';
  }

  // ===================================================
  // FORMAT DURATION
  // ===================================================

  String _formatDuration(double seconds) {
    final totalMinutes =
        math.max(0, (seconds / 60).round());

    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;

    if (hours > 0) {
      return _t(
        '$hours ساعة و $minutes دقيقة',
        '$hours h $minutes min',
      );
    }

    return _t(
      '$minutes دقيقة',
      '$minutes min',
    );
  }

  // ===================================================
  // CALCULATE ARRIVAL TIME
  // ===================================================

  String _calculateArrivalTime(
    double durationSeconds,
  ) {
    final arrival = DateTime.now().add(
      Duration(
        seconds: math.max(
          0,
          durationSeconds.round(),
        ),
      ),
    );

    final hour = arrival.hour.toString().padLeft(2, '0');

    final minute =
        arrival.minute.toString().padLeft(2, '0');

    return '$hour:$minute';
  }

  // ===================================================
  // DISTANCE BETWEEN TWO POINTS
  // ===================================================

  double _distanceBetween(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    return geo.Geolocator.distanceBetween(
      lat1,
      lon1,
      lat2,
      lon2,
    );
  }

  // ===================================================
  // FOLLOW NAVIGATION
  // ===================================================

  Future<void> _followNavigation() async {
    if (!_isNavigating ||
        _currentPosition == null ||
        _navigationUpdateInProgress) {
      return;
    }

    _navigationUpdateInProgress = true;

    try {
      await _updateNavigationProgress();

      await _checkOffRoute();
    } catch (e) {
      debugPrint('Navigation update error: $e');
    } finally {
      _navigationUpdateInProgress = false;
    }
  }

  // ===================================================
  // UPDATE NAVIGATION PROGRESS
  // ===================================================

  Future<void> _updateNavigationProgress() async {
    if (_currentPosition == null) return;

    final position = _currentPosition!;

    final remaining = _distanceBetween(
      position.latitude,
      position.longitude,
      _destinationLatitude,
      _destinationLongitude,
    );

    final speedMetersPerSecond =
        math.max(2.0, position.speed);

    final estimatedSeconds =
        remaining / speedMetersPerSecond;

    if (!mounted) return;

    setState(() {
      _remainingDistanceMeters = remaining;

      _remainingDurationSeconds = estimatedSeconds;

      _distanceText = _formatDistance(remaining);

      _durationText = _formatDuration(
        estimatedSeconds,
      );

      _arrivalTimeText = _calculateArrivalTime(
        estimatedSeconds,
      );
    });

    _updateCurrentInstruction();

    if (remaining < 25) {
      await _stopNavigation();

      _showMessage(
        _t(
          'وصلت إلى وجهتك',
          'You have arrived at your destination',
        ),
      );
    }
  }

  // ===================================================
  // UPDATE CURRENT INSTRUCTION
  // ===================================================

  void _updateCurrentInstruction() {
    if (_routeSteps.isEmpty ||
        _currentPosition == null) {
      return;
    }

    final position = _currentPosition!;

    int selectedIndex = _currentStepIndex;

    for (int i = _currentStepIndex;
        i < _routeSteps.length;
        i++) {
      final location = _routeSteps[i]['location'];

      if (location is! List ||
          location.length < 2) {
        continue;
      }

      final longitude =
          (location[0] as num).toDouble();

      final latitude =
          (location[1] as num).toDouble();

      final distance = _distanceBetween(
        position.latitude,
        position.longitude,
        latitude,
        longitude,
      );

      if (distance < 35) {
        selectedIndex = i + 1;
      } else {
        break;
      }
    }

    if (selectedIndex >= _routeSteps.length) {
      selectedIndex = _routeSteps.length - 1;
    }

    if (selectedIndex < 0) return;

    if (selectedIndex != _currentStepIndex) {
      _currentStepIndex = selectedIndex;

      final instruction =
          _routeSteps[selectedIndex]['instruction']
              ?.toString() ??
          '';

      if (instruction.isNotEmpty) {
        if (mounted) {
          setState(() {
            _nextInstruction = instruction;
          });
        }

        _speak(instruction);
      }
    }

    final currentStep =
        _routeSteps[_currentStepIndex];

    final location = currentStep['location'];

    if (location is List &&
        location.length >= 2) {
      final distance = _distanceBetween(
        position.latitude,
        position.longitude,
        (location[1] as num).toDouble(),
        (location[0] as num).toDouble(),
      );

      if (mounted) {
        setState(() {
          _maneuverDistanceText =
              _formatDistance(distance);
        });
      }
    }
  }

  // ===================================================
  // CHECK OFF ROUTE
  // ===================================================

  Future<void> _checkOffRoute() async {
    if (!_isNavigating ||
        _currentPosition == null ||
        _routeCoordinates.isEmpty) {
      return;
    }

    final position = _currentPosition!;

    double minimumDistance =
        double.infinity;

    for (final coordinate in _routeCoordinates) {
      final distance = _distanceBetween(
        position.latitude,
        position.longitude,
        coordinate[1],
        coordinate[0],
      );

      if (distance < minimumDistance) {
        minimumDistance = distance;
      }
    }

    if (minimumDistance > 70) {
      _offRouteCount++;
    } else {
      _offRouteCount = 0;
    }

    if (_offRouteCount >= 3) {
      await _reroute();
    }
  }

  // ===================================================
  // REROUTE
  // ===================================================

  Future<void> _reroute() async {
    if (_rerouteInProgress ||
        !_isNavigating ||
        _currentPosition == null) {
      return;
    }

    final now = DateTime.now();

    if (now.difference(_lastReroute).inSeconds < 10) {
      return;
    }

    _rerouteInProgress = true;
    _lastReroute = now;

    _offRouteCount = 0;

    try {
      if (mounted) {
        setState(() {
          _statusMessage = _t(
            'إعادة حساب الطريق...',
            'Recalculating route...',
          );
        });
      }

      await _speak(
        _t(
          'أنت خارج المسار. جارٍ إعادة التوجيه',
          'You are off route. Recalculating',
        ),
      );

      await _fetchRoutes();

      if (!mounted) return;

      setState(() {
        _statusMessage = _t(
          'تم تحديث الطريق',
          'Route updated',
        );
      });
    } catch (e) {
      debugPrint('Reroute error: $e');
    } finally {
      _rerouteInProgress = false;
    }
  }

  // ===================================================
  // START NAVIGATION
  // ===================================================

  Future<void> _startNavigation() async {
    if (_routeCoordinates.isEmpty) {
      _showMessage(
        _t(
          'اختر وجهة أولاً',
          'Select a destination first',
        ),
      );
      return;
    }

    if (_currentPosition == null) {
      final hasGps = await _checkGps();

      if (!hasGps) return;
    }

    if (!mounted) return;

    setState(() {
      _isNavigating = true;
      _offRouteCount = 0;

      _statusMessage = _t(
        'الملاحة نشطة',
        'Navigation active',
      );
    });

    await _speak(
      _t(
        'بدأت الملاحة إلى $_destinationName',
        'Navigation started to $_destinationName',
      ),
    );

    await _followNavigation();
  }

  // ===================================================
  // STOP NAVIGATION
  // ===================================================

  Future<void> _stopNavigation() async {
    if (!mounted) return;

    setState(() {
      _isNavigating = false;
      _offRouteCount = 0;

      _statusMessage = _t(
        'تم إيقاف الملاحة',
        'Navigation stopped',
      );
    });

    await _tts.stop();
  }

  // ===================================================
  // TOGGLE 3D MAP
  // ===================================================

  Future<void> _toggle3D() async {
    if (_map == null) return;

    setState(() {
      _is3D = !_is3D;
    });

    try {
      await _map!.easeTo(
        CameraOptions(
          pitch: _is3D ? 55 : 0,
        ),
        MapAnimationOptions(
          duration: 700,
        ),
      );
    } catch (e) {
      debugPrint('3D toggle error: $e');
    }
  }  // ===================================================
  // LOAD SAVED TRIPS
  // ===================================================

  Future<void> _loadSavedTrips() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      final raw = prefs.getString('wayvo_saved_trips');

      if (raw == null || raw.isEmpty) return;

      final decoded = jsonDecode(raw);

      if (decoded is! List) return;

      final trips = decoded
          .where((item) => item is Map)
          .map(
            (item) => Map<String, dynamic>.from(item),
          )
          .toList();

      if (!mounted) return;

      setState(() {
        _savedTrips = trips;
      });
    } catch (e) {
      debugPrint('Load saved trips error: $e');
    }
  }

  // ===================================================
  // SAVE TRIPS
  // ===================================================

  Future<void> _persistSavedTrips() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      await prefs.setString(
        'wayvo_saved_trips',
        jsonEncode(_savedTrips),
      );
    } catch (e) {
      debugPrint('Persist trips error: $e');
    }
  }

  // ===================================================
  // SAVE CURRENT TRIP
  // ===================================================

  Future<void> _saveCurrentTrip() async {
    if (_destinationName.isEmpty ||
        _routeCoordinates.isEmpty) {
      _showMessage(
        _t(
          'لا يوجد مسار لحفظه',
          'There is no route to save',
        ),
      );
      return;
    }

    final trip = <String, dynamic>{
      'name': _destinationName,
      'longitude': _destinationLongitude,
      'latitude': _destinationLatitude,
      'distance': _remainingDistanceMeters,
      'duration': _remainingDurationSeconds,
      'createdAt': DateTime.now().toIso8601String(),
    };

    final key = _favoriteKey(
      _destinationLongitude,
      _destinationLatitude,
    );

    setState(() {
      _savedTrips.removeWhere((item) {
        final longitude =
            (item['longitude'] as num?)?.toDouble();

        final latitude =
            (item['latitude'] as num?)?.toDouble();

        if (longitude == null || latitude == null) {
          return false;
        }

        return _favoriteKey(longitude, latitude) == key;
      });

      _savedTrips.insert(0, trip);

      if (_savedTrips.length > 50) {
        _savedTrips = _savedTrips.take(50).toList();
      }
    });

    await _persistSavedTrips();

    if (!mounted) return;

    _showMessage(
      _t(
        'تم حفظ الرحلة',
        'Trip saved',
      ),
    );
  }

  // ===================================================
  // DELETE SAVED TRIP
  // ===================================================

  Future<void> _deleteSavedTrip(int index) async {
    if (index < 0 || index >= _savedTrips.length) {
      return;
    }

    setState(() {
      _savedTrips.removeAt(index);
    });

    await _persistSavedTrips();

    if (!mounted) return;

    _showMessage(
      _t(
        'تم حذف الرحلة',
        'Trip deleted',
      ),
    );
  }

  // ===================================================
  // OPEN SAVED TRIP
  // ===================================================

  Future<void> _openSavedTrip(
    Map<String, dynamic> trip,
  ) async {
    final longitude =
        (trip['longitude'] as num?)?.toDouble();

    final latitude =
        (trip['latitude'] as num?)?.toDouble();

    final name = trip['name']?.toString() ?? '';

    if (longitude == null ||
        latitude == null ||
        name.isEmpty) {
      _showMessage(
        _t(
          'بيانات الرحلة غير مكتملة',
          'Saved trip data is incomplete',
        ),
      );
      return;
    }

    if (!mounted) return;

    Navigator.of(context).pop();

    await _selectDestination({
      'name': name,
      'longitude': longitude,
      'latitude': latitude,
    });
  }

  // ===================================================
  // SHOW SAVED TRIPS
  // ===================================================

  void _showSavedTrips() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, modalSetState) {
            return SizedBox(
              height: MediaQuery.of(context).size.height * 0.65,
              child: Column(
                children: [
                  const SizedBox(height: 14),

                  Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(
                      color: wayvoMuted.withValues(
                        alpha: 0.4,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.bookmark,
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
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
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
                                  trip['name']?.toString() ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: wayvoWhite,
                                  ),
                                ),
                                subtitle: Text(
                                  trip['createdAt']?.toString() ?? '',
                                  style: const TextStyle(
                                    color: wayvoMuted,
                                    fontSize: 11,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.redAccent,
                                  ),
                                  onPressed: () async {
                                    await _deleteSavedTrip(index);

                                    modalSetState(() {});
                                  },
                                ),
                                onTap: () {
                                  _openSavedTrip(trip);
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
  // SHOW ROUTE OPTIONS
  // ===================================================

  void _showRouteOptions() {
    if (_routeOptions.isEmpty) {
      _showMessage(
        _t(
          'لا توجد طرق بديلة',
          'No alternative routes',
        ),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: wayvoDeep,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _t(
                  'اختر الطريق',
                  'Choose a route',
                ),
                style: const TextStyle(
                  color: wayvoWhite,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 12),

              ...List.generate(
                _routeOptions.length,
                (index) {
                  final route = _routeOptions[index];

                  final distance =
                      (route['distance'] as num?)
                              ?.toDouble() ??
                          0;

                  final duration =
                      (route['duration'] as num?)
                              ?.toDouble() ??
                          0;

                  final selected =
                      index == _selectedRouteIndex;

                  return Card(
                    color: selected
                        ? wayvoCard
                        : wayvoBackground,
                    child: ListTile(
                      leading: Icon(
                        selected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: wayvoGreen,
                      ),
                      title: Text(
                        _t(
                          'الطريق ${index + 1}',
                          'Route ${index + 1}',
                        ),
                        style: const TextStyle(
                          color: wayvoWhite,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(
                        '${_formatDistance(distance)} • '
                        '${_formatDuration(duration)}',
                        style: const TextStyle(
                          color: wayvoMuted,
                        ),
                      ),
                      onTap: () async {
                        Navigator.pop(sheetContext);

                        await _applySelectedRoute(index);
                      },
                    ),
                  );
                },
              ),

              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
  }

  // ===================================================
  // SHOW FAVORITES
  // ===================================================

  void _showFavorites() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, modalSetState) {
            final entries =
                _favoritePlaces.entries.toList();

            return SizedBox(
              height: MediaQuery.of(context).size.height * 0.65,
              child: Column(
                children: [
                  const SizedBox(height: 14),

                  Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(
                      color: wayvoMuted.withValues(
                        alpha: 0.4,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.favorite,
                          color: Colors.redAccent,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _t(
                              'الأماكن المفضلة',
                              'Favorite places',
                            ),
                            style: const TextStyle(
                              color: wayvoWhite,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  Expanded(
                    child: entries.isEmpty
                        ? Center(
                            child: Text(
                              _t(
                                'لا توجد أماكن مفضلة',
                                'No favorite places',
                              ),
                              style: const TextStyle(
                                color: wayvoMuted,
                              ),
                            ),
                          )
                        : ListView.builder(
                            itemCount: entries.length,
                            itemBuilder: (context, index) {
                              final entry = entries[index];

                              final place = entry.value;

                              final name =
                                  place['name']?.toString() ?? '';

                              final longitude =
                                  (place['longitude'] as num?)
                                      ?.toDouble();

                              final latitude =
                                  (place['latitude'] as num?)
                                      ?.toDouble();

                              return ListTile(
                                leading: const CircleAvatar(
                                  backgroundColor: wayvoCard,
                                  child: Icon(
                                    Icons.favorite,
                                    color: Colors.redAccent,
                                  ),
                                ),
                                title: Text(
                                  name,
                                  style: const TextStyle(
                                    color: wayvoWhite,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.redAccent,
                                  ),
                                  onPressed: () async {
                                    await _removeFavorite(entry.key);

                                    modalSetState(() {});
                                  },
                                ),
                                onTap: () {
                                  if (longitude == null ||
                                      latitude == null) {
                                    return;
                                  }

                                  Navigator.pop(sheetContext);

                                  _selectDestination({
                                    'name': name,
                                    'longitude': longitude,
                                    'latitude': latitude,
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
      },
    );
  }

  // ===================================================
  // SHOW RECENT PLACES
  // ===================================================

  void _showRecentPlaces() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.of(context).size.height * 0.65,
          child: Column(
            children: [
              const SizedBox(height: 14),

              Container(
                width: 42,
                height: 5,
                decoration: BoxDecoration(
                  color: wayvoMuted.withValues(
                    alpha: 0.4,
                  ),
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
                    Text(
                      _t(
                        'الأماكن الأخيرة',
                        'Recent places',
                      ),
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

                          final longitude =
                              (place['longitude'] as num?)
                                  ?.toDouble();

                          final latitude =
                              (place['latitude'] as num?)
                                  ?.toDouble();

                          final name =
                              place['name']?.toString() ?? '';

                          return ListTile(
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
                                color: wayvoWhite,
                              ),
                            ),
                            onTap: () {
                              if (longitude == null ||
                                  latitude == null) {
                                return;
                              }

                              Navigator.pop(sheetContext);

                              _selectDestination({
                                'name': name,
                                'longitude': longitude,
                                'latitude': latitude,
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

  // ===================================================
  // CLEAR RECENT PLACES
  // ===================================================

  Future<void> _clearRecentPlaces() async {
    setState(() {
      _recentPlaces.clear();
    });

    await _saveRecentPlaces();

    if (!mounted) return;

    _showMessage(
      _t(
        'تم مسح سجل الأماكن',
        'Recent places cleared',
      ),
    );
  }

  // ===================================================
  // CLEAR CURRENT ROUTE
  // ===================================================

  Future<void> _clearCurrentRoute() async {
    await _stopNavigation();

    if (!mounted) return;

    setState(() {
      _routeOptions.clear();
      _routeCoordinates.clear();
      _routeSteps.clear();

      _destinationName = '';

      _distanceText = '--';
      _durationText = '--';
      _arrivalTimeText = '--:--';

      _nextInstruction = _t(
        'ابحث عن وجهتك',
        'Search for a destination',
      );

      _maneuverDistanceText = '';

      _remainingDistanceMeters = 0;
      _remainingDurationSeconds = 0;

      _currentStepIndex = 0;
      _selectedRouteIndex = 0;
    });

    if (_map != null && _mapStyleLoaded) {
      try {
        await _map!.style.removeStyleLayer(
          _routeLayerId,
        );
      } catch (_) {}

      try {
        await _map!.style.removeStyleLayer(
          _routeOutlineLayerId,
        );
      } catch (_) {}

      try {
        await _map!.style.removeStyleSource(
          _routeSourceId,
        );
      } catch (_) {}
    }

    _routeLayerReady = false;
  }  // ===================================================
  // SEARCH FIELD
  // ===================================================

  Widget _buildSearchField() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 14,
        vertical: 5,
      ),
      decoration: BoxDecoration(
        color: wayvoDeep,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.5),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(
            Icons.search,
            color: wayvoGreen,
            size: 25,
          ),

          const SizedBox(width: 10),

          Expanded(
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              style: const TextStyle(
                color: wayvoWhite,
                fontSize: 15,
              ),
              decoration: InputDecoration(
                hintText: _t(
                  'إلى أين تريد الذهاب؟',
                  'Where do you want to go?',
                ),
                hintStyle: const TextStyle(
                  color: wayvoMuted,
                  fontSize: 14,
                ),
                border: InputBorder.none,
                isDense: true,
              ),
              onSubmitted: (_) {
                _searchDestination();
              },
            ),
          ),

          if (_isSearching)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: wayvoGreen,
              ),
            )
          else
            IconButton(
              tooltip: _t('بحث', 'Search'),
              onPressed: _searchDestination,
              icon: const Icon(
                Icons.arrow_forward,
                color: wayvoGreen,
              ),
            ),
        ],
      ),
    );
  }

  // ===================================================
  // SMALL ACTION BUTTON
  // ===================================================

  Widget _mapActionButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    Color? color,
  }) {
    return Material(
      color: wayvoDeep,
      borderRadius: BorderRadius.circular(15),
      elevation: 5,
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: onPressed,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Icon(
            icon,
            color: color ?? wayvoGreen,
            size: 23,
          ),
        ),
      ),
    );
  }

  // ===================================================
  // MAP CONTROLS
  // ===================================================

  Widget _buildMapControls() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _mapActionButton(
          icon: _is3D
              ? Icons.threed_rotation
              : Icons.view_in_ar,
          tooltip: _t('تبديل العرض ثلاثي الأبعاد', 'Toggle 3D'),
          onPressed: _toggle3D,
        ),

        const SizedBox(height: 10),

        _mapActionButton(
          icon: Icons.my_location,
          tooltip: _t('موقعي الحالي', 'My location'),
          onPressed: () async {
            if (_currentPosition == null) {
              await _checkGps();
            } else {
              await _moveToCurrentLocation();
            }
          },
        ),

        const SizedBox(height: 10),

        _mapActionButton(
          icon: Icons.alt_route,
          tooltip: _t('الطرق البديلة', 'Alternative routes'),
          onPressed: _showRouteOptions,
        ),

        const SizedBox(height: 10),

        _mapActionButton(
          icon: Icons.bookmark_border,
          tooltip: _t('الرحلات المحفوظة', 'Saved trips'),
          onPressed: _showSavedTrips,
        ),
      ],
    );
  }

  // ===================================================
  // SPEED CARD
  // ===================================================

  Widget _buildSpeedCard() {
    return Container(
      width: 86,
      padding: const EdgeInsets.symmetric(
        vertical: 10,
        horizontal: 8,
      ),
      decoration: BoxDecoration(
        color: wayvoDeep,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.45),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 8,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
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
            _t('كم/س', 'km/h'),
            style: const TextStyle(
              color: wayvoGreen,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  // ===================================================
  // ROUTE INFORMATION
  // ===================================================

  Widget _buildRouteInformation() {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: wayvoDeep,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: wayvoGreen.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                  _destinationName.isEmpty
                      ? _t('الوجهة', 'Destination')
                      : _destinationName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: wayvoWhite,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),

              IconButton(
                tooltip: _t('حفظ الرحلة', 'Save trip'),
                onPressed: _destinationName.isEmpty
                    ? null
                    : _saveCurrentTrip,
                icon: const Icon(
                  Icons.bookmark_add_outlined,
                  color: wayvoGreen,
                ),
              ),

              IconButton(
                tooltip: _t('إغلاق المسار', 'Clear route'),
                onPressed: _clearCurrentRoute,
                icon: const Icon(
                  Icons.close,
                  color: wayvoMuted,
                ),
              ),
            ],
          ),

          const Divider(
            color: wayvoCard,
            height: 18,
          ),

          Row(
            children: [
              Expanded(
                child: _routeDataItem(
                  Icons.route,
                  _distanceText,
                  _t('المسافة', 'Distance'),
                ),
              ),

              Expanded(
                child: _routeDataItem(
                  Icons.schedule,
                  _durationText,
                  _t('المدة', 'Duration'),
                ),
              ),

              Expanded(
                child: _routeDataItem(
                  Icons.flag,
                  _arrivalTimeText,
                  _t('الوصول', 'Arrival'),
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: wayvoCard,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.navigation,
                  color: wayvoGreen,
                  size: 22,
                ),

                const SizedBox(width: 10),

                Expanded(
                  child: Text(
                    _nextInstruction,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),

                if (_maneuverDistanceText.isNotEmpty)
                  Text(
                    _maneuverDistanceText,
                    style: const TextStyle(
                      color: wayvoGreen,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          if (_isNavigating)
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.red.shade700,
                  foregroundColor: wayvoWhite,
                  padding: const EdgeInsets.symmetric(
                    vertical: 13,
                  ),
                ),
                onPressed: _stopNavigation,
                icon: const Icon(Icons.stop),
                label: Text(
                  _t('إيقاف الملاحة', 'Stop navigation'),
                ),
              ),
            )
          else
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: wayvoGreen,
                  foregroundColor: wayvoDeep,
                  padding: const EdgeInsets.symmetric(
                    vertical: 13,
                  ),
                ),
                onPressed: _routeCoordinates.isEmpty
                    ? null
                    : _startNavigation,
                icon: const Icon(Icons.navigation),
                label: Text(
                  _t('ابدأ الملاحة', 'Start navigation'),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ===================================================
  // ROUTE DATA ITEM
  // ===================================================

  Widget _routeDataItem(
    IconData icon,
    String value,
    String label,
  ) {
    return Column(
      children: [
        Icon(
          icon,
          color: wayvoGreen,
          size: 19,
        ),

        const SizedBox(height: 5),

        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: wayvoWhite,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),

        const SizedBox(height: 3),

        Text(
          label,
          style: const TextStyle(
            color: wayvoMuted,
            fontSize: 10,
          ),
        ),
      ],
    );
  }

  // ===================================================
  // QUICK ACTIONS
  // ===================================================

  Widget _buildQuickActions() {
    return Row(
      children: [
        Expanded(
          child: _quickAction(
            Icons.favorite,
            _t('المفضلة', 'Favorites'),
            _showFavorites,
          ),
        ),

        const SizedBox(width: 8),

        Expanded(
          child: _quickAction(
            Icons.history,
            _t('الأخيرة', 'Recent'),
            _showRecentPlaces,
          ),
        ),

        const SizedBox(width: 8),

        Expanded(
          child: _quickAction(
            Icons.bookmark,
            _t('المحفوظة', 'Saved'),
            _showSavedTrips,
          ),
        ),
      ],
    );
  }

  Widget _quickAction(
    IconData icon,
    String label,
    VoidCallback onPressed,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(13),
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(
          vertical: 11,
          horizontal: 5,
        ),
        decoration: BoxDecoration(
          color: wayvoCard,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: wayvoGreen,
              size: 21,
            ),

            const SizedBox(height: 5),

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
    );
  }

  // ===================================================
  // SETTINGS
  // ===================================================

  void _showSettings() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: wayvoDeep,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, modalSetState) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _t('الإعدادات', 'Settings'),
                    style: const TextStyle(
                      color: wayvoWhite,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 15),

                  SwitchListTile(
                    value: _isArabic,
                    activeThumbColor: wayvoGreen,
                    title: Text(
                      _t('اللغة العربية', 'Arabic language'),
                      style: const TextStyle(
                        color: wayvoWhite,
                      ),
                    ),
                    onChanged: (value) async {
                      setState(() {
                        _isArabic = value;
                      });

                      modalSetState(() {});

                      await _configureVoice();
                      await _saveAppSettings();
                    },
                  ),

                  SwitchListTile(
                    value: _darkTheme,
                    activeThumbColor: wayvoGreen,
                    title: Text(
                      _t('الخريطة الداكنة', 'Dark map'),
                      style: const TextStyle(
                        color: wayvoWhite,
                      ),
                    ),
                    onChanged: (value) async {
                      setState(() {
                        _darkTheme = value;
                      });

                      modalSetState(() {});

                      await _saveAppSettings();

                      if (mounted) {
                        _showMessage(
                          _t(
                            'سيتم تطبيق نمط الخريطة عند إعادة تحميلها',
                            'Map style will apply when the map reloads',
                          ),
                        );
                      }
                    },
                  ),

                  SwitchListTile(
                    value: _useKilometers,
                    activeThumbColor: wayvoGreen,
                    title: Text(
                      _t('استخدام الكيلومترات', 'Use kilometers'),
                      style: const TextStyle(
                        color: wayvoWhite,
                      ),
                    ),
                    onChanged: (value) async {
                      setState(() {
                        _useKilometers = value;
                        _distanceText = _formatDistance(
                          _remainingDistanceMeters,
                        );
                      });

                      modalSetState(() {});

                      await _saveAppSettings();
                    },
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
                      setState(() {
                        _voiceEnabled = value;
                      });

                      modalSetState(() {});

                      if (!value) {
                        await _tts.stop();
                      } else {
                        await _configureVoice();
                      }

                      await _saveAppSettings();
                    },
                  ),

                  const SizedBox(height: 12),

                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: wayvoGreen,
                        foregroundColor: wayvoDeep,
                      ),
                      onPressed: () {
                        Navigator.pop(sheetContext);
                      },
                      child: Text(
                        _t('إغلاق', 'Close'),
                      ),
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
  // DRAWER
  // ===================================================

  Widget _buildDrawer() {
    return Drawer(
      backgroundColor: wayvoDeep,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                vertical: 28,
              ),
              color: wayvoCard,
              child: Column(
                children: [
                  const Icon(
                    Icons.navigation,
                    color: wayvoGreen,
                    size: 48,
                  ),

                  const SizedBox(height: 8),

                  const Text(
                    'WAYVO',
                    style: TextStyle(
                      color: wayvoWhite,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 3,
                    ),
                  ),

                  const Text(
                    'Navigation',
                    style: TextStyle(
                      color: wayvoMuted,
                    ),
                  ),
                ],
              ),
            ),

            _drawerItem(
              Icons.favorite,
              _t('المفضلة', 'Favorites'),
              () {
                Navigator.pop(context);
                _showFavorites();
              },
            ),

            _drawerItem(
              Icons.history,
              _t('الأماكن الأخيرة', 'Recent places'),
              () {
                Navigator.pop(context);
                _showRecentPlaces();
              },
            ),

            _drawerItem(
              Icons.bookmark,
              _t('الرحلات المحفوظة', 'Saved trips'),
              () {
                Navigator.pop(context);
                _showSavedTrips();
              },
            ),

            _drawerItem(
              Icons.settings,
              _t('الإعدادات', 'Settings'),
              () {
                Navigator.pop(context);
                _showSettings();
              },
            ),

            const Spacer(),

            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'WAYVO Navigation',
                style: TextStyle(
                  color: wayvoMuted.withValues(
                    alpha: 0.6,
                  ),
                  fontSize: 11,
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
          color: wayvoWhite,
        ),
      ),
      onTap: onTap,
    );
  }

  // ===================================================
  // MAIN BUILD
  // ===================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: wayvoBackground,
      drawer: _buildDrawer(),
      body: Stack(
        children: [
          // MAP
          Positioned.fill(
            child: _buildMap(),
          ),

          // TOP AREA
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                12,
                8,
                12,
                0,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Builder(
                        builder: (context) {
                          return _mapActionButton(
                            icon: Icons.menu,
                            tooltip: _t('القائمة', 'Menu'),
                            onPressed: () {
                              Scaffold.of(context).openDrawer();
                            },
                          );
                        },
                      ),

                      const SizedBox(width: 10),

                      Expanded(
                        child: _buildSearchField(),
                      ),

                      const SizedBox(width: 8),

                      _mapActionButton(
                        icon: Icons.settings,
                        tooltip: _t('الإعدادات', 'Settings'),
                        onPressed: _showSettings,
                      ),
                    ],
                  ),

                  const SizedBox(height: 10),

                  if (_statusMessage.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: wayvoDeep.withValues(
                            alpha: 0.92,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _statusMessage,
                          style: const TextStyle(
                            color: wayvoMuted,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // MAP BUTTONS AND SPEED
          Positioned(
            right: 12,
            top: MediaQuery.of(context).size.height * 0.34,
            child: Column(
              children: [
                _buildSpeedCard(),

                const SizedBox(height: 15),

                _buildMapControls(),
              ],
            ),
          ),

          // BOTTOM PANEL
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildQuickActions(),

                  if (_destinationName.isNotEmpty &&
                      _routeCoordinates.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _buildRouteInformation(),
                  ],

                  if (_isSelectingRoute)
                    Container(
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: wayvoDeep,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: wayvoGreen,
                              strokeWidth: 2,
                            ),
                          ),

                          const SizedBox(width: 12),

                          Text(
                            _t(
                              'جارٍ حساب الطريق...',
                              'Calculating route...',
                            ),
                            style: const TextStyle(
                              color: wayvoWhite,
                            ),
                          ),
                        ],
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

// =====================================================
// END PART 5 — WAYVO NAVIGATION APP
// =====================================================
