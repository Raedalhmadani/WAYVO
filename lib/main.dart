
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:geolocator/geolocator.dart' as geo;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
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
      title: 'WAYVO',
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

  String? _error;
  String? _destinationName;

  double? _distance;
  double? _duration;
  DateTime? _arrivalTime;

  int _routeNumber = 0;

  List<Map<String, dynamic>> _searchResults = [];

  @override
  void dispose() {
    _positionSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  // MAP INITIALIZATION

  void _onMapCreated(MapboxMap map) {
    _map = map;
  }

  Future<void> _onStyleLoaded(StyleLoadedEventData event) async {
    if (_map == null) return;

    try {
      await _map!.location.updateSettings(
        LocationComponentSettings(
          enabled: true,
          pulsingEnabled: true,
        ),
      );

      if (mounted) {
        setState(() => _mapReady = true);
      }

      await _startGPS();
    } catch (e) {
      debugPrint('Map initialization error: $e');

      if (mounted) {
        setState(() {
          _mapReady = true;
          _error = 'تعذر تفعيل الموقع على الخريطة';
        });
      }
    }
  }

  // GPS AND PERMISSIONS

  Future<bool> _checkLocationPermission() async {
    bool serviceEnabled =
        await geo.Geolocator.isLocationServiceEnabled();

    if (!serviceEnabled) {
      _message('يرجى تشغيل خدمة الموقع GPS');
      await geo.Geolocator.openLocationSettings();
      return false;
    }

    geo.LocationPermission permission =
        await geo.Geolocator.checkPermission();

    if (permission == geo.LocationPermission.denied) {
      permission = await geo.Geolocator.requestPermission();
    }

    if (permission == geo.LocationPermission.denied ||
        permission == geo.LocationPermission.deniedForever) {
      _message('يجب السماح للتطبيق باستخدام الموقع');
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
        desiredAccuracy: geo.LocationAccuracy.high,
      );

      if (!mounted) return;

      setState(() => _currentPosition = position);

      await _moveCamera(
        position.longitude,
        position.latitude,
        15,
      );

      await _positionSubscription?.cancel();

      _positionSubscription =
          geo.Geolocator.getPositionStream(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.high,
          distanceFilter: 10,
        ),
      ).listen((position) {
        if (!mounted) return;

        setState(() => _currentPosition = position);

        if (_following) {
          _moveCamera(
            position.longitude,
            position.latitude,
            16,
            animate: false,
          );
        }
      });
    } catch (e) {
      _message('تعذر تحديد موقعك الحالي: $e');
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
      16,
    );
  }

  // MAP CAMERA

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

    if (animate) {
      await _map!.flyTo(
        options,
        MapAnimationOptions(duration: 1000),
      );
    } else {
      await _map!.setCamera(options);
    }
  }

  Future<void> _change3D() async {
    setState(() => _is3D = !_is3D);

    if (_map == null) return;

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
  }

  // SEARCH DESTINATIONS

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
      final uri = Uri.https(
        'api.mapbox.com',
        '/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json',
        {
          'access_token': mapboxAccessToken,
          'limit': '6',
          'language': 'ar,en',
          'country': 'IQ',
        },
      );

      final response = await http.get(uri);

      if (response.statusCode != 200) {
        throw Exception('Search service error: ${response.statusCode}');
      }

      final data = jsonDecode(response.body);
      final features = data['features'] as List;

      if (features.isEmpty) {
        _message('لم يتم العثور على الوجهة');
        return;
      }

      final results = features
          .map((item) => Map<String, dynamic>.from(item))
          .toList();

      if (!mounted) return;

      setState(() => _searchResults = results);

      _showSearchResults();
    } catch (e) {
      _message('حدث خطأ أثناء البحث. تحقق من الإنترنت');
      debugPrint('Search error: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _showSearchResults() {
    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoCard,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: 380,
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
                    itemBuilder: (context, index) {
                      final item = _searchResults[index];

                      return ListTile(
                        leading: const Icon(
                          Icons.location_on,
                          color: wayvoGreen,
                        ),
                        title: Text(
                          item['text'] ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          item['place_name'] ?? '',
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

  // ROUTE CALCULATION

  Future<void> _selectDestination(
    Map<String, dynamic> place,
  ) async {
    if (_currentPosition == null) {
      await _startGPS();
    }

    if (_currentPosition == null) {
      _message('تعذر تحديد موقع الانطلاق');
      return;
    }

    final coordinates = place['geometry']['coordinates'];

    final destinationLongitude =
        (coordinates[0] as num).toDouble();

    final destinationLatitude =
        (coordinates[1] as num).toDouble();

    _following = false;

    setState(() {
      _loading = true;
      _destinationName =
          place['place_name'] ?? place['text'];
    });

    try {
      await _calculateRoute(
        _currentPosition!.longitude,
        _currentPosition!.latitude,
        destinationLongitude,
        destinationLatitude,
      );
    } catch (e) {
      _message('تعذر حساب الطريق. حاول مرة أخرى');
      debugPrint('Route error: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _calculateRoute(
    double startLongitude,
    double startLatitude,
    double endLongitude,
    double endLatitude,
  ) async {
    final coordinates =
        '$startLongitude,$startLatitude;'
        '$endLongitude,$endLatitude';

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

    final response = await http.get(uri);

    if (response.statusCode != 200) {
      throw Exception('Directions error: ${response.statusCode}');
    }

    final data = jsonDecode(response.body);

    if (data['routes'] == null ||
        (data['routes'] as List).isEmpty) {
      throw Exception('No route found');
    }

    final route = data['routes'][0];

    final distance =
        (route['distance'] as num).toDouble();

    final duration =
        (route['duration'] as num).toDouble();

    final geometry = route['geometry'];

    await _drawRoute(geometry);

    if (!mounted) return;

    setState(() {
      _distance = distance / 1000;
      _duration = duration / 60;
      _arrivalTime =
          DateTime.now().add(Duration(seconds: duration.round()));
    });

    await _moveCamera(
      endLongitude,
      endLatitude,
      13,
    );

    await _saveTrip(_destinationName ?? 'وجهة');
  }

  // DRAW ROUTE ON MAP

  Future<void> _drawRoute(
    Map<String, dynamic> geometry,
  ) async {
    if (_map == null) return;

    _routeNumber++;

    final sourceId = 'wayvo-route-source-$_routeNumber';
    final layerId = 'wayvo-route-layer-$_routeNumber';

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
        id: sourceId,
        data: geoJson,
      ),
    );

    await _map!.style.addLayer(
      LineLayer(
        id: layerId,
        sourceId: sourceId,
        lineColor: wayvoGreen.toARGB32(),
        lineWidth: 7,
        lineOpacity: 0.95,
        lineCap: LineCap.ROUND,
        lineJoin: LineJoin.ROUND,
      ),
    );
  }

  // SAVED TRIPS

  Future<void> _saveTrip(String destination) async {
    final prefs = await SharedPreferences.getInstance();

    final trips = prefs.getStringList('wayvo_trips') ?? [];

    trips.insert(0, destination);

    if (trips.length > 30) {
      trips.removeLast();
    }

    await prefs.setStringList('wayvo_trips', trips);
  }

  Future<void> _showSavedTrips() async {
    final prefs = await SharedPreferences.getInstance();

    final trips = prefs.getStringList('wayvo_trips') ?? [];

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: wayvoCard,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: 350,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(18),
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
                        child: Text('لا توجد رحلات محفوظة'),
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
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // TIME FORMAT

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // MAP

          MapWidget(
            key: const ValueKey('wayvo_navigation_map'),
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
                            textInputAction: TextInputAction.search,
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

          // MAP CONTROLS

          Positioned(
            right: 15,
            bottom: _distance != null ? 230 : 35,
            child: Column(
              children: [
                _mapButton(
                  Icons.view_in_ar,
                  _change3D,
                  '3D',
                ),
                const SizedBox(height: 10),
                _mapButton(
                  Icons.my_location,
                  _goToMyLocation,
                  'GPS',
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
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 25),
                    Row(
                      mainAxisAlignment:
                          MainAxisAlignment.spaceAround,
                      children: [
                        _routeInfo(
                          Icons.route,
                          '${_distance!.toStringAsFixed(1)} كم',
                          'المسافة',
                        ),
                        _routeInfo(
                          Icons.schedule,
                          '${_duration!.ceil()} دقيقة',
                          'مدة الرحلة',
                        ),
                        _routeInfo(
                          Icons.access_time,
                          _formatArrival(),
                          'الوصول المتوقع',
                        ),
                      ],
                    ),
                    const SizedBox(height: 15),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: wayvoGreen,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.all(14),
                        ),
                        onPressed: () {
                          _following = true;
                          _goToMyLocation();
                        },
                        icon: const Icon(Icons.navigation),
                        label: const Text(
                          'متابعة موقعي',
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

          // SAVED TRIPS BUTTON

          Positioned(
            left: 16,
            bottom: _distance != null ? 245 : 35,
            child: FloatingActionButton.small(
              heroTag: 'saved_trips',
              backgroundColor: wayvoCard,
              onPressed: _showSavedTrips,
              child: const Icon(
                Icons.history,
                color: wayvoGreen,
              ),
            ),
          ),

          if (!_mapReady)
            const Center(
              child: CircularProgressIndicator(
                color: wayvoGreen,
              ),
            ),

          if (_error != null)
            Positioned(
              bottom: 100,
              left: 15,
              right: 15,
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
        ],
      ),
    );
  }

  Widget _mapButton(
    IconData icon,
    VoidCallback onTap,
    String tooltip,
  ) {
    return Material(
      color: wayvoCard,
      borderRadius: BorderRadius.circular(15),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(
          icon,
          color: wayvoGreen,
          size: 27,
        ),
      ),
    );
  }

  Widget _routeInfo(
    IconData icon,
    String value,
    String label,
  ) {
    return Column(
      children: [
        Icon(icon, color: wayvoGreen, size: 24),
        const SizedBox(height: 7),
        Text(
          value,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 15,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}
