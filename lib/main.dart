
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ==========================================
// WAYVO BRIGHT EMERALD COLOR SYSTEM
// ==========================================

const Color wayvoGreen = Color(0xFF00D99A);
const Color wayvoSecondary = Color(0xFF00B879);
const Color wayvoBackground = Color(0xFF064B38);
const Color wayvoCard = Color(0xFF087A55);
const Color wayvoDeep = Color(0xFF043A2B);
const Color wayvoMuted = Color(0xFFD0F5E7);
const Color wayvoWhite = Colors.white;

// ==========================================
// APPLICATION ENTRY
// ==========================================

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WayvoApp());
}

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
          primary: wayvoGreen,
          secondary: wayvoSecondary,
          surface: wayvoCard,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: wayvoBackground,
          foregroundColor: wayvoWhite,
        ),
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: wayvoDeep,
          contentTextStyle: TextStyle(color: wayvoWhite),
        ),
      ),
      home: const NavigationPage(),
    );
  }
}

// ==========================================
// MAIN NAVIGATION PAGE
// ==========================================

class NavigationPage extends StatefulWidget {
  const NavigationPage({super.key});

  @override
  State<NavigationPage> createState() =>
      _NavigationPageState();
}

class _NavigationPageState extends State<NavigationPage> {
  final TextEditingController _searchController =
      TextEditingController();

  Position? _position;

  StreamSubscription<Position>? _gpsSubscription;

  bool _gpsLoading = false;
  bool _navigationActive = false;
  bool _is3D = false;
  bool _voiceEnabled = true;
  bool _isArabic = true;

  String _status = 'جاهز للملاحة';
  String _destination = '';
  String _instruction = 'أهلاً بك في WAYVO';

  double _speed = 0;
  double? _distance;
  double? _duration;

  DateTime? _arrivalTime;

  List<String> _savedTrips = [];

  // ========================================
  // INITIALIZATION
  // ========================================

  @override
  void initState() {
    super.initState();
    _loadTrips();
    _startGPS();
  }

  @override
  void dispose() {
    _gpsSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: wayvoDeep,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ========================================
  // GPS PERMISSIONS
  // ========================================

  Future<bool> _checkGPSPermission() async {
    final enabled =
        await Geolocator.isLocationServiceEnabled();

    if (!enabled) {
      _message('يرجى تشغيل خدمة GPS');
      await Geolocator.openLocationSettings();
      return false;
    }

    LocationPermission permission =
        await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      _message('يرجى السماح للتطبيق باستخدام الموقع');

      if (permission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      }

      return false;
    }

    return true;
  }

  // ========================================
  // GPS TRACKING
  // ========================================

  Future<void> _startGPS() async {
    if (_gpsLoading) return;

    setState(() {
      _gpsLoading = true;
    });

    try {
      if (!await _checkGPSPermission()) return;

      final current = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      if (!mounted) return;

      _updatePosition(current);

      await _gpsSubscription?.cancel();

      _gpsSubscription = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).listen(
        (position) {
          _updatePosition(position);
        },
        onError: (Object error) {
          debugPrint('GPS stream error: $error');
        },
      );

      _message('تم تحديد موقعك بنجاح');
    } catch (e) {
      debugPrint('GPS error: $e');
      _message('تعذر تحديد الموقع الحالي');
    } finally {
      if (mounted) {
        setState(() {
          _gpsLoading = false;
        });
      }
    }
  }

  void _updatePosition(Position position) {
    if (!mounted) return;

    final rawSpeed = position.speed * 3.6;

    setState(() {
      _position = position;
      _speed = rawSpeed.isFinite && rawSpeed > 2
          ? rawSpeed
          : 0;
    });
  }

  // ========================================
  // DESTINATION SEARCH
  // ========================================

  void _searchDestination() {
    final query = _searchController.text.trim();

    if (query.isEmpty) {
      _message('اكتب اسم الوجهة أولاً');
      return;
    }

    FocusScope.of(context).unfocus();

    _message(
      'البحث الحقيقي سيعمل بعد ربط Mapbox',
    );
  }

  // ========================================
  // DESTINATION
  // ========================================

  void _setDestination(String name) {
    if (name.trim().isEmpty) return;

    setState(() {
      _destination = name;
      _distance = null;
      _duration = null;
      _arrivalTime = null;
      _navigationActive = false;
      _instruction = 'تم تحديد الوجهة';
      _status = 'بانتظار حساب الطريق';
    });

    _message('الوجهة جاهزة لحساب المسار عبر Mapbox');
  }

  // ========================================
  // NAVIGATION
  // ========================================

  void _startNavigation() {
    if (_destination.isEmpty) {
      _message('حدد وجهتك أولاً');
      return;
    }

    if (_distance == null) {
      _message('يجب حساب الطريق أولاً');
      return;
    }

    setState(() {
      _navigationActive = true;
      _instruction = 'اتبع الطريق المحدد';
      _status = 'الملاحة نشطة';
    });

    _message('بدأت الملاحة');
  }

  void _stopNavigation() {
    setState(() {
      _navigationActive = false;
      _instruction = 'الملاحة متوقفة';
      _status = 'جاهز للملاحة';
    });

    _message('تم إيقاف الملاحة');
  }

  // ========================================
  // MAP MODE
  // ========================================

  void _toggle3D() {
    setState(() {
      _is3D = !_is3D;
    });

    _message(_is3D ? 'وضع 3D' : 'وضع 2D');
  }

  // ========================================
  // VOICE CONTROL
  // ========================================

  void _toggleVoice() {
    setState(() {
      _voiceEnabled = !_voiceEnabled;
    });

    _message(
      _voiceEnabled ? 'الصوت مفعل' : 'الصوت مغلق',
    );
  }

  // ========================================
  // LANGUAGE
  // ========================================

  void _toggleLanguage() {
    setState(() {
      _isArabic = !_isArabic;
    });

    _message(
      _isArabic
          ? 'لغة الملاحة العربية'
          : 'Navigation language: English',
    );
  }

  // ========================================
  // SAVED TRIPS
  // ========================================

  Future<void> _loadTrips() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final trips =
          prefs.getStringList('wayvo_trips') ?? [];

      if (!mounted) return;

      setState(() {
        _savedTrips = trips;
      });
    } catch (e) {
      debugPrint('Load trips error: $e');
    }
  }

  Future<void> _saveTrip(String name) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final trips =
          prefs.getStringList('wayvo_trips') ?? [];

      trips.remove(name);
      trips.insert(0, name);

      if (trips.length > 30) {
        trips.removeRange(30, trips.length);
      }

      await prefs.setStringList('wayvo_trips', trips);

      if (!mounted) return;

      setState(() {
        _savedTrips = trips;
      });
    } catch (e) {
      debugPrint('Save trip error: $e');
      _message('تعذر حفظ الرحلة');
    }
  }

  void _showSavedTrips() {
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
            height: 420,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'الرحلات المحفوظة',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                      color: wayvoWhite,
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
                                Icons.location_on,
                                color: wayvoGreen,
                              ),
                              title: Text(trip),
                              onTap: () {
                                Navigator.pop(sheetContext);
                                _searchController.text = trip;
                                _setDestination(trip);
                              },
                            );
                          },
                        ),
                ),
                if (_savedTrips.isNotEmpty)
                  TextButton.icon(
                    onPressed: _clearSavedTrips,
                    icon: const Icon(
                      Icons.delete_outline,
                      color: wayvoGreen,
                    ),
                    label: const Text(
                      'مسح السجل',
                      style: TextStyle(color: wayvoGreen),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _clearSavedTrips() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.remove('wayvo_trips');

    if (!mounted) return;

    setState(() {
      _savedTrips = [];
    });

    Navigator.pop(context);
    _message('تم مسح سجل الرحلات');
  }

  // ========================================
  // CLEAR DESTINATION
  // ========================================

  void _clearRoute() {
    setState(() {
      _destination = '';
      _distance = null;
      _duration = null;
      _arrivalTime = null;
      _navigationActive = false;
      _instruction = 'أهلاً بك في WAYVO';
      _status = 'جاهز للملاحة';
      _searchController.clear();
    });

    _message('تم مسح الوجهة');
  }

  // ========================================
  // MAP PLACEHOLDER
  // ========================================

  Widget _buildMapPlaceholder() {
    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF00B879),
            Color(0xFF064B38),
            Color(0xFF087A55),
            Color(0xFF043A2B),
          ],
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _MapGridPainter(),
            ),
          ),

          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(25),
                  decoration: BoxDecoration(
                    color: wayvoDeep.withValues(alpha: 0.8),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: wayvoGreen,
                      width: 2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: wayvoGreen.withValues(alpha: 0.3),
                        blurRadius: 25,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.map_outlined,
                    size: 55,
                    color: wayvoGreen,
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'WAYVO MAPS',
                  style: TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 4,
                    color: wayvoWhite,
                  ),
                ),
                const SizedBox(height: 9),
                const Text(
                  'نظام الملاحة الذكي',
                  style: TextStyle(
                    color: wayvoMuted,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 15),
                Text(
                  _position == null
                      ? 'بانتظار إشارة GPS'
                      : 'تم تحديد موقعك الحالي',
                  style: const TextStyle(
                    color: wayvoWhite,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ========================================
  // SEARCH BAR
  // ========================================

  Widget _buildSearchBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: wayvoGreen,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: wayvoGreen.withValues(alpha: 0.12),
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
              style: const TextStyle(color: wayvoWhite),
              decoration: const InputDecoration(
                hintText: 'إلى أين تريد الذهاب؟',
                border: InputBorder.none,
                hintStyle: TextStyle(
                  color: wayvoMuted,
                ),
              ),
            ),
          ),
          IconButton(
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

  // ========================================
  // SPEED PANEL
  // ========================================

  Widget _buildSpeedPanel() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 18,
        vertical: 12,
      ),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: wayvoGreen,
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: wayvoGreen.withValues(alpha: 0.22),
            blurRadius: 15,
          ),
        ],
      ),
      child: Column(
        children: [
          const Text(
            'SPEED',
            style: TextStyle(
              color: wayvoMuted,
              fontSize: 11,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            _speed.round().toString(),
            style: const TextStyle(
              color: wayvoGreen,
              fontSize: 40,
              fontWeight: FontWeight.bold,
          ),
          ),
          const Text(
            'km/h',
            style: TextStyle(
              color: wayvoWhite,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  // ========================================
  // MAP CONTROL BUTTON
  // ========================================

  Widget _mapButton(
    IconData icon,
    VoidCallback action,
    String label,
  ) {
    return Column(
      children: [
        Material(
          color: wayvoDeep,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: action,
            child: Container(
              width: 50,
              height: 48,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: wayvoGreen.withValues(alpha: 0.7),
                ),
              ),
              child: Icon(
                icon,
                color: wayvoGreen,
                size: 24,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: const TextStyle(
            color: wayvoWhite,
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  // ========================================
  // NAVIGATION INSTRUCTION PANEL
  // ========================================

  Widget _buildNavigationPanel() {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.98),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: wayvoGreen,
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.navigation,
            color: wayvoGreen,
            size: 32,
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _instruction,
                  style: const TextStyle(
                    color: wayvoWhite,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  _status,
                  style: const TextStyle(
                    color: wayvoMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ========================================
  // ROUTE INFORMATION
  // ========================================

  Widget _routeInfo(
    IconData icon,
    String label,
    String value,
  ) {
    return Expanded(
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
            style: const TextStyle(
              color: wayvoMuted,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            value,
            style: const TextStyle(
              color: wayvoWhite,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  // ========================================
  // NAVIGATION CONTROLS
  // ========================================

  Widget _navigationControls() {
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
              foregroundColor: wayvoDeep,
              padding: const EdgeInsets.symmetric(
                vertical: 14,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          onPressed: _toggleVoice,
          style: IconButton.styleFrom(
            backgroundColor: wayvoDeep,
            foregroundColor: wayvoGreen,
          ),
          icon: Icon(
            _voiceEnabled
                ? Icons.volume_up
                : Icons.volume_off,
          ),
        ),
        IconButton.filled(
          onPressed: _toggleLanguage,
          style: IconButton.styleFrom(
            backgroundColor: wayvoDeep,
            foregroundColor: wayvoGreen,
          ),
          icon: const Icon(Icons.language),
        ),
      ],
    );
  }

  // ========================================
  // ROUTE INFORMATION PANEL
  // ========================================

  Widget _buildRouteInformation() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: wayvoDeep.withValues(alpha: 0.98),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: wayvoGreen,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: wayvoGreen.withValues(alpha: 0.15),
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
                  _destination,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: wayvoWhite,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                onPressed: _clearRoute,
                icon: const Icon(
                  Icons.close,
                  color: wayvoMuted,
                ),
              ),
            ],
          ),
          Row(
            children: [
              _routeInfo(
                Icons.route,
                'المسافة',
                _distance == null
                    ? '--'
                    : '${_distance!.toStringAsFixed(1)} كم',
              ),
              _routeInfo(
                Icons.schedule,
                'المدة',
                _duration == null
                    ? '--'
                    : '${_duration!.round()} دقيقة',
              ),
              _routeInfo(
                Icons.access_time,
                'الوصول',
                _arrivalTime == null
                    ? '--:--'
                    : '${_arrivalTime!.hour.toString().padLeft(2, '0')}:${_arrivalTime!.minute.toString().padLeft(2, '0')}',
              ),
            ],
          ),
          const SizedBox(height: 12),
          _navigationControls(),
        ],
      ),
    );
  }

  // ========================================
  // MAIN USER INTERFACE
  // ========================================

  @override
  Widget build(BuildContext context) {
    final hasDestination = _destination.isNotEmpty;

    return Scaffold(
      body: Stack(
        children: [
          // MAP AREA
          Positioned.fill(
            child: _buildMapPlaceholder(),
          ),

          // SEARCH
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildSearchBar(),
                  if (_gpsLoading)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: LinearProgressIndicator(
                        color: wayvoGreen,
                        backgroundColor: wayvoDeep,
                      ),
                    ),
                ],
              ),
            ),
          ),

          // SPEED
          Positioned(
            top: 105,
            left: 13,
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

          // MAP BUTTONS
          Positioned(
            right: 13,
            bottom: hasDestination ? 290 : 25,
            child: Column(
              children: [
                _mapButton(
                  Icons.view_in_ar,
                  _toggle3D,
                  _is3D ? '2D' : '3D',
                ),
                const SizedBox(height: 10),
                _mapButton(
                  Icons.my_location,
                  _startGPS,
                  'GPS',
                ),
                const SizedBox(height: 10),
                _mapButton(
                  Icons.history,
                  _showSavedTrips,
                  'السجل',
                ),
                const SizedBox(height: 10),
                _mapButton(
                  Icons.bookmark_add,
                  () {
                    if (_destination.isEmpty) {
                      _message('حدد وجهة أولاً');
                    } else {
                      _saveTrip(_destination);
                      _message('تم حفظ الرحلة');
                    }
                  },
                  'حفظ',
                ),
              ],
            ),
          ),

          // ABOUT
          Positioned(
            left: 13,
            bottom: hasDestination ? 290 : 25,
            child: _mapButton(
              Icons.info_outline,
              () {
                _message(
                  'WAYVO Navigation - Version 1.0',
                );
              },
              'حول',
            ),
          ),

          // ROUTE DETAILS
          if (hasDestination)
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: _buildRouteInformation(),
            ),
        ],
      ),
    );
  }
}

// ==========================================
// MAP GRID PAINTER
// ==========================================

class _MapGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = wayvoGreen.withValues(alpha: 0.12)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    const double spacing = 45;

    for (double x = 0; x < size.width; x += spacing) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        paint,
      );
    }

    for (double y = 0; y < size.height; y += spacing) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(
    covariant _MapGridPainter oldDelegate,
  ) {
    return false;
  }
}
