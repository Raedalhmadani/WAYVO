import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';


const String mapboxAccessToken =
    'pk.eyJ1IjoicmFlZGFsaG1hZGFuaSIsImEiOiJjbXg3cng2MjAwMjRjMnlzY3d2ZGprenl0In0.wfUGYmU_RZJBka735LOzxA';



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

  geo.Position? _currentPosition;
  StreamSubscription<geo.Position>? _positionSubscription;

  final TextEditingController _searchController =
      TextEditingController();

  bool _mapReady = false;
  bool _loading = false;
  bool _is3D = false;
  bool _following = true;

  String? _destinationName;
  String? _error;

  double? _distance;
  double? _duration;
  DateTime? _arrivalTime;

  // مصدر وطبقة واحدة فقط للمسار
  static const String _routeSourceId =
      'wayvo-route-source';

  static const String _routeLayerId =
      'wayvo-route-layer';

  // منع الطلبات القديمة من استبدال الوجهة الجديدة
  int _routeRequestId = 0;

  // تنظيم عمليات تعديل طبقات الخريطة
  Future<void> _routeStyleQueue =
      Future<void>.value();

  List<Map<String, dynamic>> _searchResults = [];

  @override
  void dispose() {
    _positionSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  // --------------------------------------------------
  // MESSAGES
  // --------------------------------------------------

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

  // --------------------------------------------------
  // MAP INITIALIZATION
  // --------------------------------------------------

  void _onMapCreated(MapboxMap map) {
    _map = map;
  }

  Future<void> _onStyleLoaded(
    StyleLoadedEventData event,
  ) async {
    if (_map == null) return;

    try {
      await _map!.location.updateSettings(
        LocationComponentSettings(
          enabled: true,
          pulsingEnabled: true,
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

  // --------------------------------------------------
  // GPS AND PERMISSIONS
  // --------------------------------------------------

  Future<bool> _checkLocationPermission() async {
    final serviceEnabled =
        await geo.Geolocator.isLocationServiceEnabled();

    if (!serviceEnabled) {
      _message('يرجى تشغيل خدمة الموقع GPS');
      await geo.Geolocator.openLocationSettings();
      return false;
    }

    geo.LocationPermission permission =
        await geo.Geolocator.checkPermission();

    if (permission == geo.LocationPermission.denied) {
      permission =
          await geo.Geolocator.requestPermission();
    }

    if (permission == geo.LocationPermission.denied ||
        permission == geo.LocationPermission.deniedForever) {
      _message('يجب السماح للتطبيق باستخدام الموقع');

      if (permission ==
          geo.LocationPermission.deniedForever) {
        await geo.Geolocator.openAppSettings();
      }

      return false;
    }

    return true;
  }

  Future<void> _startGPS() async {
    try {
      final allowed = await _checkLocationPermission();
      if (!allowed) return;

      final position =
          await geo.Geolocator.getCurrentPosition(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.high,
        ),
      );

      if (!mounted) return;

      setState(() {
        _currentPosition = position;
      });

      await _moveCamera(
        position.longitude,
        position.latitude,
        16,
      );

      await _positionSubscription?.cancel();

      _positionSubscription =
          geo.Geolocator.getPositionStream(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.high,
          distanceFilter: 10,
        ),
      ).listen(
        (position) {
          if (!mounted) return;

          setState(() {
            _currentPosition = position;
          });

          if (_following) {
            _moveCamera(
              position.longitude,
              position.latitude,
              16,
              animate: false,
            );
          }
        },
        onError: (error) {
          debugPrint('GPS stream error: $error');
        },
      );
    } catch (e) {
      debugPrint('GPS error: $e');
      _message('تعذر تحديد موقعك الحالي');
    }
  }

  Future<void> _goToMyLocation() async {
    if (_currentPosition == null) {
      await _startGPS();
      return;
    }

    _following = true;

    await _moveCamera(
      _currentPosition!.longitude,
      _currentPosition!.latitude,
      17,
    );
  }

  // --------------------------------------------------
  // MAP CAMERA
  // --------------------------------------------------

  Future<void> _moveCamera(
    double longitude,
    double latitude,
    double zoom, {
    bool animate = true,
  }) async {
    if (_map == null) return;

    final options = CameraOptions(
      center: Point(
        coordinates: Position(longitude, latitude),
      ),
      zoom: zoom,
      pitch: _is3D ? 55 : 0,
    );

    try {
      if (animate) {
        await _map!.flyTo(
          options,
          MapAnimationOptions(duration: 1000),
        );
      } else {
        await _map!.setCamera(options);
      }
    } catch (e) {
      debugPrint('Camera error: $e');
    }
  }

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
          pitch: _is3D ? 55 : 0,
          bearing: camera.bearing,
        ),
        MapAnimationOptions(duration: 900),
      );
    } catch (e) {
      debugPrint('3D camera error: $e');
    }
  }

  // --------------------------------------------------
  // SEARCH HELPERS
  // --------------------------------------------------

  bool _containsArabic(String value) {
    return RegExp(r'[\u0600-\u06FF]').hasMatch(value);
  }

  String _featureKey(Map<String, dynamic> item) {
    final id = item['id']?.toString();

    if (id != null && id.isNotEmpty) return id;

    final center = item['center'];

    if (center is List && center.length >= 2) {
      return '${center[0]}_${center[1]}';
    }

    return item['place_name']?.toString() ??
        item['text']?.toString() ??
        jsonEncode(item);
  }

  Future<List<Map<String, dynamic>>> _requestMapboxPlaces(
    String query, {
    required String language,
  }) async {
    final parameters = <String, String>{
      'access_token': mapboxAccessToken,
      'limit': '10',
      'language': language,
      'country': 'IQ',
      'types':
          'country,region,district,place,locality,neighborhood,address,poi',
      'autocomplete': 'true',
      'fuzzyMatch': 'true',
      'worldview': 'us',
    };

    final position = _currentPosition;

    if (position != null) {
      parameters['proximity'] =
          '${position.longitude},${position.latitude}';
    }

    final uri = Uri.https(
      'api.mapbox.com',
      '/geocoding/v5/mapbox.places/$query.json',
      parameters,
    );

    final response = await http
        .get(uri)
        .timeout(const Duration(seconds: 20));

    if (response.statusCode != 200) {
      debugPrint(
        'Mapbox geocoding status: ${response.statusCode}; '
        'body: ${response.body}',
      );

      throw Exception(
        'Mapbox search failed: ${response.statusCode}',
      );
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Invalid Mapbox response',
      );
    }

    final rawFeatures = decoded['features'];

    if (rawFeatures is! List) return [];

    final results = <Map<String, dynamic>>[];

    for (final feature in rawFeatures) {
      if (feature is! Map) continue;

      final item = Map<String, dynamic>.from(feature);
      final geometry = item['geometry'];

      if (geometry is! Map ||
          geometry['coordinates'] is! List ||
          (geometry['coordinates'] as List).length < 2) {
        continue;
      }

      results.add(item);
    }

    return results;
  } 
      Future<List<Map<String, dynamic>>> _searchMapboxWithFallback(
    String query,
  ) async {
    final collected = <String, Map<String, dynamic>>{};

    final primary = await _requestMapboxPlaces(
      query,
      language: 'ar,en',
    );

    for (final item in primary) {
      collected[_featureKey(item)] = item;
    }

    if (collected.isEmpty) {
      final english = await _requestMapboxPlaces(
        query,
        language: 'en',
      );

      for (final item in english) {
        collected[_featureKey(item)] = item;
      }
    }

    if (collected.isEmpty && !_containsArabic(query)) {
      final qualified = await _requestMapboxPlaces(
        '$query Iraq',
        language: 'en',
      );

      for (final item in qualified) {
        collected[_featureKey(item)] = item;
      }
    }

    return collected.values.toList();
  }

  // --------------------------------------------------
  // SEARCH DESTINATIONS
  // --------------------------------------------------

  Future<void> _searchDestination() async {
    final query = _searchController.text.trim();

    if (query.isEmpty) {
      _message('اكتب اسم الوجهة أولاً');
      return;
    }

    FocusScope.of(context).unfocus();

    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
      _searchResults = [];
    });

    try {
      final results =
          await _searchMapboxWithFallback(query);

      if (!mounted) return;

      if (results.isEmpty) {
        _message(
          'لم يتم العثور على الوجهة. جرّب كتابة اسم الحي مع اسم المدينة، '
          'أو جرّب الاسم باللغة الإنجليزية.',
        );
        return;
      }

      setState(() {
        _searchResults = results;
      });

      _showSearchResults();
    } on TimeoutException {
      if (mounted) {
        _message(
          'انتهت مهلة البحث. تحقق من اتصال الإنترنت وحاول مجدداً',
        );
      }
    } catch (e) {
      debugPrint('Search error: $e');

      if (mounted) {
        setState(() {
          _error = 'حدث خطأ أثناء البحث';
        });

        _message(
          'حدث خطأ أثناء البحث. تحقق من الإنترنت أو إعدادات Mapbox',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  // --------------------------------------------------
  // SEARCH RESULTS
  // --------------------------------------------------

  String _resultTitle(Map<String, dynamic> item) {
    final text = item['text']?.toString().trim() ?? '';

    if (text.isNotEmpty) return text;

    final placeName =
        item['place_name']?.toString().trim() ?? '';

    if (placeName.isNotEmpty) return placeName;

    return 'مكان غير معروف';
  }

  String _resultSubtitle(Map<String, dynamic> item) {
    final placeName =
        item['place_name']?.toString().trim() ?? '';

    final title = _resultTitle(item);

    if (placeName.isNotEmpty && placeName != title) {
      return placeName;
    }

    final placeTypes = item['place_type'];

    if (placeTypes is List && placeTypes.isNotEmpty) {
      return placeTypes.first.toString();
    }

    return 'اضغط لاختيار هذا الموقع';
  }

  void _showSearchResults() {
    if (!mounted || _searchResults.isEmpty) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(25),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: 430,
            child: Column(
              children: [
                const SizedBox(height: 15),

                Container(
                  width: 45,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),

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
                  child: ListView.separated(
                    itemCount: _searchResults.length,
                    separatorBuilder: (_, __) => const Divider(
                      height: 1,
                      color: Colors.white10,
                      indent: 68,
                    ),
                    itemBuilder: (context, index) {
                      final item = _searchResults[index];

                      return ListTile(
                        leading: const CircleAvatar(
                          backgroundColor: wayvoBackground,
                          child: Icon(
                            Icons.location_on,
                            color: wayvoGreen,
                          ),
                        ),
                        title: Text(
                          _resultTitle(item),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          _resultSubtitle(item),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(
                          Icons.arrow_forward_ios,
                          size: 15,
                          color: Colors.white54,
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

  // --------------------------------------------------
  // ROUTE STYLE HELPERS
  // --------------------------------------------------

  Future<void> _removeRouteFromStyle() async {
    if (_map == null || !_mapReady) return;

    final style = _map!.style;

    // حذف الطبقة أولاً
    if (await style.styleLayerExists(_routeLayerId)) {
      await style.removeStyleLayer(_routeLayerId);
    }

    // ثم حذف مصدر البيانات
    if (await style.styleSourceExists(_routeSourceId)) {
      await style.removeStyleSource(_routeSourceId);
    }
  }

  Future<void> _removeRoute() {
    final operation = _routeStyleQueue.then((_) async {
      await _removeRouteFromStyle();
    });

    _routeStyleQueue = operation.catchError((Object error) {
      debugPrint('Route removal queue error: $error');
    });

    return operation;
  }

  // --------------------------------------------------
  // SELECT DESTINATION
  // --------------------------------------------------

  Future<void> _selectDestination(
    Map<String, dynamic> place,
  ) async {
    final requestId = ++_routeRequestId;

    try {
      // حذف المسار السابق فور اختيار وجهة جديدة
      await _removeRoute();

      if (!mounted || requestId != _routeRequestId) return;

      setState(() {
        _distance = null;
        _duration = null;
        _arrivalTime = null;
        _destinationName = null;
        _loading = true;
      });

      if (_currentPosition == null) {
        await _startGPS();
      }

      if (!mounted || requestId != _routeRequestId) return;

      if (_currentPosition == null) {
        _message('تعذر تحديد موقع الانطلاق');
        return;
      }

      final geometry = place['geometry'];

      if (geometry is! Map) {
        throw const FormatException(
          'Destination geometry is missing',
        );
      }

      final coordinates = geometry['coordinates'];

      if (coordinates is! List || coordinates.length < 2) {
        throw const FormatException(
          'Destination coordinates are invalid',
        );
      }

      final destinationLongitude =
          (coordinates[0] as num).toDouble();

      final destinationLatitude =
          (coordinates[1] as num).toDouble();

      _following = false;

      final destinationName =
          place['place_name']?.toString() ??
          place['text']?.toString() ??
          'الوجهة';

      if (!mounted) return;

      setState(() {
        _destinationName = destinationName;
      });

      await _calculateRoute(
        _currentPosition!.longitude,
        _currentPosition!.latitude,
        destinationLongitude,
        destinationLatitude,
        requestId: requestId,
      );
    } catch (e) {
      debugPrint('Destination error: $e');

      if (mounted && requestId == _routeRequestId) {
        _message('تعذر حساب الطريق. حاول مرة أخرى');
      }
    } finally {
      if (mounted && requestId == _routeRequestId) {
        setState(() {
          _loading = false;
        });
      }
    }
  } 
      // --------------------------------------------------
  // ROUTE CALCULATION
  // --------------------------------------------------

  Future<void> _calculateRoute(
    double startLongitude,
    double startLatitude,
    double endLongitude,
    double endLatitude, {
    required int requestId,
  }) async {
    final coordinates =
        '$startLongitude,$startLatitude;$endLongitude,$endLatitude';

    final uri = Uri.https(
      'api.mapbox.com',
      '/directions/v5/mapbox/driving/$coordinates',
      {
        'access_token': mapboxAccessToken,
        'geometries': 'geojson',
        'overview': 'full',
        'steps': 'true',
        'alternatives': 'false',
      },
    );

    final response = await http
        .get(uri)
        .timeout(const Duration(seconds: 30));

    // تجاهل نتائج الطلبات القديمة
    if (requestId != _routeRequestId) return;

    if (response.statusCode != 200) {
      throw Exception(
        'Directions error: ${response.statusCode}',
      );
    }

    final data = jsonDecode(response.body);
    final routes = data['routes'] as List?;

    if (routes == null || routes.isEmpty) {
      throw Exception('No route found');
    }

    final route = routes[0];

    final distance =
        (route['distance'] as num).toDouble();

    final duration =
        (route['duration'] as num).toDouble();

    final geometry = Map<String, dynamic>.from(
      route['geometry'],
    );

    await _drawRoute(
      geometry,
      requestId: requestId,
    );

    if (!mounted || requestId != _routeRequestId) return;

    setState(() {
      _distance = distance / 1000;
      _duration = duration / 60;

      _arrivalTime = DateTime.now().add(
        Duration(seconds: duration.round()),
      );
    });

    await _moveCamera(
      endLongitude,
      endLatitude,
      14,
    );

    if (!mounted || requestId != _routeRequestId) return;

    await _saveTrip(
      _destinationName ?? 'وجهة',
    );

    if (mounted && requestId == _routeRequestId) {
      _message('تم حساب المسار بنجاح');
    }
  }

  // --------------------------------------------------
  // DRAW ROUTE - ONE SOURCE AND ONE LAYER ONLY
  // --------------------------------------------------

  Future<void> _drawRoute(
    Map<String, dynamic> geometry, {
    required int requestId,
  }) {
    final operation = _routeStyleQueue.then((_) async {
      if (_map == null || !_mapReady) return;

      if (requestId != _routeRequestId) return;

      // حذف المسار السابق قبل رسم الجديد
      await _removeRouteFromStyle();

      if (requestId != _routeRequestId) return;

      final geoJson = jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'properties': {},
            'geometry': geometry,
          },
        ],
      });

      // إنشاء مصدر واحد فقط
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

      // رسم طبقة واحدة فقط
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

      if (requestId != _routeRequestId) {
        await _removeRouteFromStyle();
      }
    });

    _routeStyleQueue = operation.catchError((Object error) {
      debugPrint('Route drawing queue error: $error');
    });

    return operation;
  }

  // --------------------------------------------------
  // SAVE TRIPS
  // --------------------------------------------------

  Future<void> _saveTrip(String destination) async {
    final prefs =
        await SharedPreferences.getInstance();

    final trips =
        prefs.getStringList('wayvo_trips') ?? [];

    trips.remove(destination);
    trips.insert(0, destination);

    if (trips.length > 30) {
      trips.removeLast();
    }

    await prefs.setStringList(
      'wayvo_trips',
      trips,
    );
  }

  Future<void> _showSavedTrips() async {
    final prefs =
        await SharedPreferences.getInstance();

    final trips =
        prefs.getStringList('wayvo_trips') ?? [];

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(25),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: 400,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'الوجهات السابقة',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Expanded(
                  child: trips.isEmpty
                      ? const Center(
                          child: Text(
                            'لا توجد رحلات محفوظة',
                          ),
                        )
                      : ListView.builder(
                          itemCount: trips.length,
                          itemBuilder: (context, index) {
                            return ListTile(
                              leading: const Icon(
                                Icons.history,
                                color: wayvoGreen,
                              ),
                              title: Text(trips[index]),
                              trailing: const Icon(
                                Icons.arrow_forward_ios,
                                size: 15,
                              ),
                              onTap: () {
                                Navigator.pop(sheetContext);

                                _searchController.text =
                                    trips[index];

                                _searchDestination();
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

  // --------------------------------------------------
  // CLEAR ROUTE INFORMATION
  // --------------------------------------------------

  Future<void> _clearRouteInfo() async {
    // إلغاء صلاحية أي طلب مسار ما زال قيد التنفيذ
    ++_routeRequestId;

    await _removeRoute();

    if (!mounted) return;

    setState(() {
      _distance = null;
      _duration = null;
      _arrivalTime = null;
      _destinationName = null;
    });

    _following = true;

    if (_currentPosition != null) {
      await _goToMyLocation();
    }
  }

  // --------------------------------------------------
  // FORMAT TIME
  // --------------------------------------------------

  String _formatArrival() {
    if (_arrivalTime == null) return '--:--';

    final hour = _arrivalTime!.hour
        .toString()
        .padLeft(2, '0');

    final minute = _arrivalTime!.minute
        .toString()
        .padLeft(2, '0');

    return '$hour:$minute';
  }

  String _formatDuration() {
    if (_duration == null) return '--';

    final minutes = _duration!.round();

    if (minutes < 60) {
      return '$minutes دقيقة';
    }

    final hours = minutes ~/ 60;
    final remaining = minutes % 60;

    return '$hours ساعة و $remaining دقيقة';
  }

  // --------------------------------------------------
  // MAP BUTTON
  // --------------------------------------------------

  Widget _mapButton(
    IconData icon,
    VoidCallback onPressed,
    String label,
  ) {
    return Material(
      color: wayvoCard,
      borderRadius: BorderRadius.circular(16),
      elevation: 5,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onPressed,
        child: SizedBox(
          width: 54,
          height: 58,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                color: wayvoGreen,
                size: 23,
              ),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 10,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  } 
      // --------------------------------------------------
  // BUILD UI
  // --------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // MAP
          MapWidget(
            key: const ValueKey(
              'wayvo_navigation_map',
            ),
            styleUri: MapboxStyles.DARK,
            cameraOptions: CameraOptions(
              center: Point(
                coordinates: Position(43.9, 33.2),
              ),
              zoom: 5.5,
            ),
            onMapCreated: _onMapCreated,
            onStyleLoadedListener: _onStyleLoaded,
          ),

          // TOP SEARCH PANEL
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(14),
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
                          color: Colors.black38,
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
                            textInputAction:
                                TextInputAction.search,
                            onSubmitted: (_) =>
                                _searchDestination(),
                            decoration: const InputDecoration(
                              hintText: 'إلى أين تريد الذهاب؟',
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _loading
                              ? null
                              : _searchDestination,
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
                      padding: EdgeInsets.only(top: 15),
                      child: LinearProgressIndicator(
                        color: wayvoGreen,
                        backgroundColor: wayvoCard,
                      ),
                    ),
                ],
              ),
            ),
          ),

          // WAYVO LOGO
          Positioned(
            top: 105,
            left: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 13,
                vertical: 9,
              ),
              decoration: BoxDecoration(
                color: wayvoCard,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'WAYVO',
                style: TextStyle(
                  color: wayvoGreen,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 2,
                ),
              ),
            ),
          ),

          // GPS STATUS
          Positioned(
            top: 155,
            left: 16,
            child: Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: wayvoCard,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _currentPosition != null
                        ? Icons.gps_fixed
                        : Icons.gps_not_fixed,
                    color: _currentPosition != null
                        ? wayvoGreen
                        : Colors.orange,
                    size: 17,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _currentPosition != null
                        ? 'GPS متصل'
                        : 'بانتظار GPS',
                    style: const TextStyle(
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // MAP CONTROLS
          Positioned(
            right: 15,
            bottom: _distance != null ? 260 : 35,
            child: Column(
              children: [
                _mapButton(
                  Icons.view_in_ar,
                  _change3D,
                  _is3D ? '2D' : '3D',
                ),
                const SizedBox(height: 10),
                _mapButton(
                  Icons.my_location,
                  _goToMyLocation,
                  'GPS',
                ),
                const SizedBox(height: 10),
                _mapButton(
                  Icons.history,
                  _showSavedTrips,
                  'سجل',
                ),
              ],
            ),
          ),

          // ROUTE INFORMATION
          if (_distance != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 15,
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: wayvoCard,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black45,
                      blurRadius: 15,
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.flag,
                          color: wayvoGreen,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            _destinationName ?? 'الوجهة',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _clearRouteInfo,
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),

                    const Divider(
                      color: Colors.white12,
                    ),

                    Row(
                      children: [
                        Expanded(
                          child: _routeInfo(
                            Icons.route,
                            'المسافة',
                            '${_distance!.toStringAsFixed(1)} كم',
                          ),
                        ),
                        Expanded(
                          child: _routeInfo(
                            Icons.schedule,
                            'مدة الرحلة',
                            _formatDuration(),
                          ),
                        ),
                        Expanded(
                          child: _routeInfo(
                            Icons.access_time,
                            'الوصول',
                            _formatArrival(),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _goToMyLocation,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: wayvoGreen,
                          foregroundColor: wayvoBackground,
                          padding: const EdgeInsets.symmetric(
                            vertical: 13,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(
                          Icons.navigation,
                        ),
                        label: const Text(
                          'العودة إلى موقعي',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // MAP LOADING
          if (!_mapReady)
            Container(
              color: wayvoBackground.withOpacity(0.75),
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
                        fontSize: 16,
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

  // --------------------------------------------------
  // ROUTE INFO WIDGET
  // --------------------------------------------------

  Widget _routeInfo(
    IconData icon,
    String title,
    String value,
  ) {
    return Column(
      children: [
        Icon(
          icon,
          color: wayvoGreen,
          size: 23,
        ),
        const SizedBox(height: 7),
        Text(
          title,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 11,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          value,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}
