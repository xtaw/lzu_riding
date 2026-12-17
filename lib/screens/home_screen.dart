import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;

import '../services/geo.dart';
import '../services/token_storage.dart';
import '../services/xiaoan_api.dart';
import 'login_screen.dart';
import 'profile_screen.dart';
import 'qr_scan_screen.dart';
import 'wallet_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _BikeMarker {
  final String carId;
  final ll.LatLng displayPos;
  final bool available;
  final Map<String, dynamic> data;
  _BikeMarker({
    required this.carId,
    required this.displayPos,
    required this.available,
    required this.data,
  });
}

enum _BikeMarkerStyle { normal, selected, riding }

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  static const _fallbackSelfPos =
      ll.LatLng(35.94547288725215, 104.15366311583024);
  static const _scanStart = 11;
  static const _scanEnd = 815;

  final _storage = TokenStorage();
  final _api = XiaoanApi();
  final _mapController = MapController();

  final Map<String, List<ll.LatLng>> _parkingPolygonsById = {};
  final Map<String, List<ll.LatLng>> _noParkingPolygonsById = {};
  final Map<String, ll.LatLng> _parkingPointsById = {};
  final Map<String, ll.LatLng> _noParkingPointsById = {};
  List<List<ll.LatLng>> _serviceAreaPolygons = [];
  bool _showParking = true;
  bool _loadingFences = false;
  Timer? _fenceTimer;

  final Map<String, _BikeMarker> _bikes = {};
  String? _selectedBikeId;
  Timer? _selectedRefreshTimer;

  final _selfPosNotifier = ValueNotifier<ll.LatLng>(_fallbackSelfPos);
  StreamSubscription<Position>? _posSub;
  bool _locationDenied = false;
  bool _locationServiceDisabled = false;
  bool _didCenterOnSelf = false;

  final ValueNotifier<LatLngBounds?> _visibleBoundsNotifier =
      ValueNotifier(null);

  late final AnimationController _pulseController;

  int _concurrency = 10;
  bool _scanning = false;
  int _scanDone = 0;
  int _scanTotal = 0;

  bool _autoResetEnabled = false;
  String? _autoResetDoneForOrderId;
  bool _autoTempParkAfterAutoReset = false;

  Map<String, dynamic>? _rideInfo;
  DateTime? _rideStartTime;
  final _rideElapsedNotifier = ValueNotifier<int>(0);
  bool _rideActionBusy = false;
  Timer? _rideInfoTimer;
  Timer? _rideTickTimer;
  bool _unlocking = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
    _loadSettings();
    _initLocation();
    _refreshRideInfo();
    _fenceTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _loadFences();
    });
    _selectedRefreshTimer = Timer.periodic(
        const Duration(seconds: 3), (_) => _refreshSelectedBike());
    _rideInfoTimer =
        Timer.periodic(const Duration(seconds: 5), (_) => _refreshRideInfo());
    _rideTickTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_rideStartTime != null) {
        _rideElapsedNotifier.value =
            DateTime.now().difference(_rideStartTime!).inSeconds;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _visibleBoundsNotifier.value = _mapController.camera.visibleBounds;
    });
  }

  Future<void> _loadSettings() async {
    final v = await _storage.getAutoReset();
    final t = await _storage.getAutoTempParkAfterAutoReset();
    if (mounted) {
      setState(() {
        _autoResetEnabled = v;
        _autoTempParkAfterAutoReset = t;
      });
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _fenceTimer?.cancel();
    _selectedRefreshTimer?.cancel();
    _rideInfoTimer?.cancel();
    _rideTickTimer?.cancel();
    _selfPosNotifier.dispose();
    _visibleBoundsNotifier.dispose();
    _rideElapsedNotifier.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  bool _isTempParked(Map<String, dynamic> data) =>
      data['currentTempParkingStartTime'] != null;

  ll.LatLng _actionPosFor(Map<String, dynamic> data) {
    final lat = (data['lat'] as num?)?.toDouble();
    final lng = (data['lng'] as num?)?.toDouble();
    if (lat != null && lng != null) return ll.LatLng(lat, lng);
    return _selfPosNotifier.value;
  }

  List<ll.LatLng> _parsePointList(List? pointList) {
    final result = <ll.LatLng>[];
    for (final p in pointList ?? []) {
      if (p is List && p.length >= 2) {
        result
            .add(ll.LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()));
      }
    }
    return result;
  }

  Future<void> _loadFences([ll.LatLng? pos]) async {
    if (_loadingFences) return;
    final target = pos ?? _selfPosNotifier.value;
    setState(() => _loadingFences = true);
    try {
      final service = await _api.getServiceArea(
          lat: target.latitude, lng: target.longitude);
      final serviceId = service['id']?.toString();
      final servicePoints = _parsePointList(service['pointList'] as List?);
      final serviceAreaPolygons =
          servicePoints.isNotEmpty ? [servicePoints] : <List<ll.LatLng>>[];

      final newParkingPolygons = <String, List<ll.LatLng>>{};
      final newNoParkingPolygons = <String, List<ll.LatLng>>{};
      final newParkingPoints = <String, ll.LatLng>{};
      final newNoParkingPoints = <String, ll.LatLng>{};

      if (serviceId != null && serviceId.isNotEmpty) {
        final fence = await _api.getNearFence(
          lat: target.latitude,
          lng: target.longitude,
          serviceId: serviceId,
        );
        for (final raw in (fence['parkings'] as List?) ?? []) {
          final m = (raw as Map).cast<String, dynamic>();
          final id = m['id']?.toString();
          if (id == null) continue;
          final lat = (m['centerLat'] as num?)?.toDouble();
          final lng = (m['centerLng'] as num?)?.toDouble();
          if (lat != null && lng != null)
            newParkingPoints[id] = ll.LatLng(lat, lng);
          final shape = m['shapeType']?.toString().toLowerCase();
          if (shape != 'circle') {
            final pts = _parsePointList(m['pointList'] as List?);
            if (pts.isNotEmpty) newParkingPolygons[id] = pts;
          }
        }
        for (final raw in (fence['noParkings'] as List?) ?? []) {
          final m = (raw as Map).cast<String, dynamic>();
          final id = m['id']?.toString();
          if (id == null) continue;
          final lat = (m['centerLat'] as num?)?.toDouble();
          final lng = (m['centerLng'] as num?)?.toDouble();
          if (lat != null && lng != null)
            newNoParkingPoints[id] = ll.LatLng(lat, lng);
          final shape = m['shapeType']?.toString().toLowerCase();
          if (shape != 'circle') {
            final pts = _parsePointList(m['pointList'] as List?);
            if (pts.isNotEmpty) newNoParkingPolygons[id] = pts;
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _serviceAreaPolygons = serviceAreaPolygons;
        _parkingPolygonsById.addAll(newParkingPolygons);
        _noParkingPolygonsById.addAll(newNoParkingPolygons);
        _parkingPointsById.addAll(newParkingPoints);
        _noParkingPointsById.addAll(newNoParkingPoints);
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingFences = false);
    }
  }

  Widget _parkingBadge({required Color borderColor, required Widget child}) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: 1.5),
        boxShadow: const [BoxShadow(blurRadius: 2, color: Colors.black26)],
      ),
      alignment: Alignment.center,
      child: child,
    );
  }

  void _updateBikeMarkerFromRide(Map<String, dynamic> data) {
    final carId = data['carId']?.toString();
    final lat = (data['lat'] as num?)?.toDouble();
    final lng = (data['lng'] as num?)?.toDouble();
    if (carId == null || lat == null || lng == null) return;
    final existing = _bikes[carId];
    final merged = <String, dynamic>{...?existing?.data, ...data};
    _bikes[carId] = _BikeMarker(
      carId: carId,
      displayPos: ll.LatLng(lat, lng),
      available: _isAvailable(merged),
      data: merged,
    );
  }

  Future<void> _refreshSelectedBike() async {
    final bikeId = _selectedBikeId;
    if (bikeId == null) return;
    try {
      final data = await _api.getCarInfoData(bikeId);
      final lat = (data['lat'] as num?)?.toDouble();
      final lng = (data['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) return;
      final marker = _BikeMarker(
        carId: data['carId']?.toString() ?? bikeId,
        displayPos: ll.LatLng(lat, lng),
        available: _isAvailable(data),
        data: data,
      );
      if (mounted) setState(() => _bikes[marker.carId] = marker);
    } catch (_) {}
  }

  Future<void> _refreshRideInfo() async {
    try {
      final data = await _api.getRideInfo(
        userLat: _selfPosNotifier.value.latitude,
        userLng: _selfPosNotifier.value.longitude,
      );
      if (!mounted) return;
      if (data.isEmpty || data['carId'] == null) {
        setState(() => _rideInfo = null);
        return;
      }
      final rideTimeMs = (data['rideTime'] as num?)?.toInt() ?? 0;
      _rideElapsedNotifier.value = rideTimeMs ~/ 1000;
      setState(() {
        _rideInfo = data;
        _rideStartTime =
            DateTime.now().subtract(Duration(milliseconds: rideTimeMs));
        _updateBikeMarkerFromRide(data);
      });
      if (_autoResetEnabled && !_rideActionBusy) {
        final secs = _rideElapsedNotifier.value;
        final orderId = data['orderId']?.toString();
        if (secs > 14 * 60 &&
            secs < 15 * 60 &&
            orderId != null &&
            orderId != _autoResetDoneForOrderId) {
          _autoResetDoneForOrderId = orderId;
          _resetRideDuration(autoTempPark: _autoTempParkAfterAutoReset);
        }
      }
    } catch (e) {
      if (e is XiaoanApiException && e.code == '15009') {
        _rideInfo = null;
      }
    }
  }

  String _formatElapsed(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) return '$h小时$m分$s秒';
    if (m > 0) return '$m分$s秒';
    return '$s秒';
  }

  Future<void> _ringBikeFor(String? imei) async {
    if (imei == null) return;
    try {
      await _api.playBikeVoice(imei);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('响铃请求已发送')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('响铃失败：$e')));
    }
  }

  Future<void> _toggleTempPark() async {
    final data = _rideInfo;
    if (data == null || _rideActionBusy) return;
    final carId = data['carId']?.toString();
    if (carId == null) return;
    final pos = _actionPosFor(data);
    setState(() => _rideActionBusy = true);
    try {
      if (_isTempParked(data)) {
        await _api.endTempPark(
            carId: carId, userLat: pos.latitude, userLng: pos.longitude);
      } else {
        await _api.tempPark(
            carId: carId, userLat: pos.latitude, userLng: pos.longitude);
      }
      await _refreshRideInfo();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('操作失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _rideActionBusy = false);
    }
  }

  Future<void> _returnBike() async {
    final data = _rideInfo;
    if (data == null || _rideActionBusy) return;
    final carId = data['carId']?.toString();
    final orderId = data['orderId']?.toString();
    if (carId == null || orderId == null) return;
    final pos = _actionPosFor(data);
    setState(() => _rideActionBusy = true);
    try {
      await _api.returnBike(
        carId: carId,
        orderId: orderId,
        userLat: pos.latitude,
        userLng: pos.longitude,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('还车请求已发送')));
      }
      await _refreshRideInfo();
    } catch (e) {
      if (mounted) {
        if (e is XiaoanApiException && e.code == '0') {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('还车失败：车辆不在还车点')));
        } else {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('还车失败：$e')));
        }
      }
    } finally {
      if (mounted) setState(() => _rideActionBusy = false);
    }
  }

  Future<void> _resetRideDuration({bool autoTempPark = false}) async {
    final data = _rideInfo;
    if (data == null || _rideActionBusy) return;
    final carId = data['carId']?.toString();
    final orderId = data['orderId']?.toString();
    if (carId == null || orderId == null) return;
    final pos = _actionPosFor(data);
    setState(() => _rideActionBusy = true);
    try {
      await _api.returnBike(
          carId: carId,
          orderId: orderId,
          userLat: pos.latitude,
          userLng: pos.longitude);
      await _api.openBikeByNetwork(
          carId: carId, userLat: pos.latitude, userLng: pos.longitude);
      if (autoTempPark) {
        await _api.tempPark(
            carId: carId, userLat: pos.latitude, userLng: pos.longitude);
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已重置骑行时长')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('重置骑行时长失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _rideActionBusy = false);
      await _refreshRideInfo();
    }
  }

  Future<void> _initLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) {
          setState(() {
            _locationServiceDisabled = true;
            _locationDenied = false;
          });
        }
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            _locationDenied = true;
            _locationServiceDisabled = false;
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _locationDenied = false;
          _locationServiceDisabled = false;
        });
      }
      await _posSub?.cancel();
      final LocationSettings locationSettings =
          defaultTargetPlatform == TargetPlatform.android
              ? AndroidSettings(
                  accuracy: LocationAccuracy.high,
                  distanceFilter: 5,
                  forceLocationManager: true,
                  intervalDuration: const Duration(seconds: 3),
                )
              : const LocationSettings(
                  accuracy: LocationAccuracy.high, distanceFilter: 5);
      try {
        final p = await Geolocator.getCurrentPosition(
            locationSettings: locationSettings);
        if (mounted) {
          final pos = Geo.wgs84ToGcj02(p.latitude, p.longitude);
          setState(() => _selfPosNotifier.value = pos);
          if (!_didCenterOnSelf) {
            _didCenterOnSelf = true;
            _mapController.move(pos, _mapController.camera.zoom);
            _loadFences(pos);
          }
        }
      } catch (_) {}
      _posSub = Geolocator.getPositionStream(locationSettings: locationSettings)
          .listen(
        (p) {
          if (!mounted) return;
          final pos = Geo.wgs84ToGcj02(p.latitude, p.longitude);
          setState(() => _selfPosNotifier.value = pos);
          if (!_didCenterOnSelf) {
            _didCenterOnSelf = true;
            _mapController.move(pos, _mapController.camera.zoom);
            _loadFences(pos);
          }
        },
        onError: (_) => _initLocation(),
      );
    } catch (_) {
      if (mounted) setState(() => _locationDenied = true);
    }
  }

  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('确定要退出当前登录状态吗？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确定')),
        ],
      ),
    );
    if (confirm != true) return;
    await _api.logout();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  void _openProfile() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ProfileScreen()),
    );
  }

  void _openWallet() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const WalletScreen()),
    );
  }

  Future<void> _copyLoginState() async {
    final json = await _storage.exportLoginState();
    await Clipboard.setData(ClipboardData(text: json));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('登录状态已复制到剪贴板')));
  }

  bool _isAvailable(Map<String, dynamic> d) {
    final ridingState = d['ridingState'];
    final isOnline = d['isOnline'];
    final isDisconnect = d['isDisconnect'];
    final isOutofServAera = d['isOutofServAera'];
    return ridingState == 1 &&
        isOnline == 1 &&
        isDisconnect != 1 &&
        isOutofServAera != 1;
  }

  Future<void> _scanAll() async {
    if (_scanning) return;
    final ridingCarId = _rideInfo?['carId']?.toString();
    setState(() {
      _bikes.removeWhere((k, _) => k != ridingCarId);
    });
    final ids = List.generate(
      _scanEnd - _scanStart + 1,
      (i) => '100600${(_scanStart + i).toString().padLeft(3, '0')}',
    );
    setState(() {
      _scanning = true;
      _scanDone = 0;
      _scanTotal = ids.length;
    });

    var next = 0;
    Future<void> worker() async {
      while (true) {
        if (!mounted || next >= ids.length) return;
        final carId = ids[next++];
        try {
          final data = await _api.getCarInfoData(carId);
          final lat = (data['lat'] as num?)?.toDouble();
          final lng = (data['lng'] as num?)?.toDouble();
          if (lat != null && lng != null) {
            final marker = _BikeMarker(
              carId: data['carId']?.toString() ?? carId,
              displayPos: ll.LatLng(lat, lng),
              available: _isAvailable(data),
              data: data,
            );
            if (mounted) setState(() => _bikes[marker.carId] = marker);
          }
        } catch (_) {}
        if (mounted) setState(() => _scanDone++);
      }
    }

    await Future.wait(List.generate(_concurrency, (_) => worker()));
    if (mounted) setState(() => _scanning = false);
  }

  Future<void> _queryAndSelectBikeId(String bikeId) async {
    try {
      final data = await _api.getCarInfoData(bikeId);
      final lat = (data['lat'] as num?)?.toDouble();
      final lng = (data['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('未查询到该车辆')));
        }
        return;
      }
      final marker = _BikeMarker(
        carId: data['carId']?.toString() ?? bikeId,
        displayPos: ll.LatLng(lat, lng),
        available: _isAvailable(data),
        data: data,
      );
      if (!mounted) return;
      setState(() {
        _bikes[marker.carId] = marker;
        _selectedBikeId = marker.carId;
      });
      _mapController.move(marker.displayPos, _mapController.camera.zoom);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('查询失败：$e')));
      }
    }
  }

  Future<void> _scanQrCode() async {
    if (!Platform.isAndroid) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('扫码功能仅支持 Android')));
      }
      return;
    }
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScanScreen()),
    );
    if (raw == null) return;
    final uri = Uri.tryParse(raw);
    final carId = uri?.queryParameters['carId'];
    if (carId == null || carId.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能从二维码中解析出车辆编号')));
      }
      return;
    }
    await _queryAndSelectBikeId(carId);
  }

  Future<void> _searchByBikeId() async {
    final ctrl = TextEditingController(text: "100600");
    final input = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('按编号查询车辆'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(labelText: '车辆编号'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('查询')),
        ],
      ),
    );
    if (input == null || input.isEmpty) return;
    await _queryAndSelectBikeId(input);
  }

  void _showSettingsDialog() {
    final ctrl = TextEditingController(text: '$_concurrency');
    var autoReset = _autoResetEnabled;
    var autoTempPark = _autoTempParkAfterAutoReset;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('设置'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '扫描并发请求数'),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('自动重置骑行时长'),
                subtitle: const Text('骑行时长在 14~15 分钟之间时自动还车并重新开锁'),
                value: autoReset,
                onChanged: (v) => setDialogState(() => autoReset = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('自动临时锁车'),
                subtitle: const Text('自动重置骑行时长成功后自动临时锁车'),
                value: autoTempPark,
                onChanged: (v) => setDialogState(() => autoTempPark = v),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            TextButton(
              onPressed: () {
                final v = int.tryParse(ctrl.text.trim());
                if (v != null && v > 0) {
                  setState(() => _concurrency = v);
                }
                setState(() {
                  _autoResetEnabled = autoReset;
                  _autoTempParkAfterAutoReset = autoTempPark;
                });
                _storage.setAutoReset(autoReset);
                _storage.setAutoTempParkAfterAutoReset(autoTempPark);
                Navigator.pop(ctx);
              },
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onTapBike(String carId) async {
    var bike = _bikes[carId];
    if (bike == null) return;
    setState(() => _selectedBikeId = carId);
    _loadFences(bike.displayPos);
    try {
      final data = await _api.getCarInfoData(carId);
      final lat = (data['lat'] as num?)?.toDouble() ?? bike.displayPos.latitude;
      final lng =
          (data['lng'] as num?)?.toDouble() ?? bike.displayPos.longitude;
      bike = _BikeMarker(
        carId: carId,
        displayPos: ll.LatLng(lat, lng),
        available: _isAvailable(data),
        data: data,
      );
      if (mounted) setState(() => _bikes[carId] = bike!);
    } catch (_) {}
    if (mounted) _showBikeInfo(bike!);
  }

  Future<void> _unlock(_BikeMarker bike, BuildContext sheetCtx) async {
    if (_unlocking) return;
    _unlocking = true;
    try {
      await _api.openBikeByNetwork(
        carId: bike.carId,
        userLat: bike.displayPos.latitude,
        userLng: bike.displayPos.longitude,
      );
      if (!mounted) return;
      if (sheetCtx.mounted && (ModalRoute.of(sheetCtx)?.isCurrent ?? false)) {
        Navigator.of(sheetCtx).pop();
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('车辆 ${bike.carId} 开锁请求已发送')),
      );
      _refreshRideInfo();
    } on XiaoanApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                '开锁失败：${e.message}${e.code != null ? ' (code=${e.code})' : ''}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('开锁失败：$e')));
    } finally {
      _unlocking = false;
    }
  }

  void _showBikeInfo(_BikeMarker bike) {
    final d = bike.data;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.pedal_bike,
                      color: bike.available ? Colors.green : Colors.red),
                  const SizedBox(width: 8),
                  Text('车辆 ${bike.carId}',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 12),
              _infoRow('电量', '${d['restBattery'] ?? '-'}%'),
              _infoRow('剩余里程', '${d['restMileage'] ?? '-'} km'),
              _infoRow('在线状态', d['isOnline'] == 1 ? '在线' : '离线'),
              _infoRow('骑行状态', _ridingStateText(d['ridingState'])),
              _infoRow('是否超出服务区', d['isOutofServAera'] == 1 ? '是' : '否'),
              _infoRow('车辆类型', d['carType']?.toString() ?? '-'),
              _infoRow('经纬度', '${d['lat']}, ${d['lng']}'),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          _ringBikeFor(bike.data['imei']?.toString()),
                      icon: const Icon(Icons.volume_up),
                      label: const Text('响铃'),
                    ),
                  ),
                  if (bike.available) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _unlocking
                            ? null
                            : () async {
                                final f = _unlock(bike, sheetCtx);
                                setSheetState(() {});
                                await f;
                                if (sheetCtx.mounted) setSheetState(() {});
                              },
                        icon: _unlocking
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.lock_open),
                        label: Text(_unlocking ? '开锁中…' : '开锁骑行'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _ridingStateText(dynamic v) {
    switch (v) {
      case 1:
        return '空闲可用';
      case 2:
        return '被他人骑行';
      case 3:
        return '被他人临时锁车';
      case 4:
        return '故障中';
      case 5:
        return '电量过低';
      default:
        return '$v';
    }
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
              width: 100,
              child: Text(label, style: const TextStyle(color: Colors.grey))),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  Widget _buildRideBar() {
    final data = _rideInfo;
    return Material(
      elevation: 8,
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: data == null
            ? const Text('当前没有正在骑行的车辆', style: TextStyle(color: Colors.grey))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.pedal_bike, color: Colors.green),
                      const SizedBox(width: 8),
                      Text('骑行中 · 车辆 ${data['carId']}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 16,
                    runSpacing: 4,
                    children: [
                      ValueListenableBuilder<int>(
                        valueListenable: _rideElapsedNotifier,
                        builder: (context, seconds, _) =>
                            Text('时长：${_formatElapsed(seconds)}'),
                      ),
                      Text('距离：${data['rideDistance']}m'),
                      Text(
                          '计费：${((data['costFee'] as num? ?? 0) / 100).toStringAsFixed(2)}元'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      TextButton.icon(
                        onPressed: _rideActionBusy
                            ? null
                            : () {
                                _ringBikeFor(_rideInfo?['imei']?.toString());
                              },
                        icon: const Icon(Icons.volume_up),
                        label: const Text('响铃'),
                      ),
                      TextButton.icon(
                        onPressed: _rideActionBusy ? null : _toggleTempPark,
                        icon: Icon(
                            _isTempParked(data) ? Icons.lock_open : Icons.lock),
                        label: Text(_isTempParked(data) ? '解除临时锁车' : '临时锁车'),
                      ),
                      TextButton.icon(
                        onPressed: _rideActionBusy ? null : _resetRideDuration,
                        icon: const Icon(Icons.restart_alt),
                        label: const Text('重置骑行时长'),
                      ),
                      TextButton.icon(
                        onPressed: _rideActionBusy ? null : _returnBike,
                        icon: const Icon(Icons.flag),
                        label: const Text('还车'),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }

  Widget _pulsingRing({required Color color, required double size}) {
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) {
        final t = _pulseController.value;
        final scale = 1.0 + t * 1.3;
        final opacity = (1 - t).clamp(0.0, 1.0);
        return Transform.scale(
          scale: scale,
          child: Opacity(
            opacity: opacity * 0.55,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSelfMarker() {
    return Stack(
      alignment: Alignment.center,
      children: [
        _pulsingRing(color: Colors.blueAccent, size: 26),
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: Colors.blueAccent,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.3),
                  blurRadius: 4,
                  offset: const Offset(0, 1)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBikeMarker(_BikeMarker bike, _BikeMarkerStyle style) {
    final color = bike.available ? Colors.green : Colors.red;
    if (style == _BikeMarkerStyle.normal) {
      return GestureDetector(
        onTap: () => _onTapBike(bike.carId),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(blurRadius: 2, color: Colors.black26)],
          ),
          child: Icon(Icons.pedal_bike, color: color, size: 11),
        ),
      );
    }
    final isRiding = style == _BikeMarkerStyle.riding;
    final ringColor = isRiding ? Colors.amber : Colors.blueAccent;
    final ringSize = isRiding ? 32.0 : 26.0;
    final iconSize = isRiding ? 18.0 : 14.0;
    final padding = isRiding ? 5.0 : 3.0;
    return GestureDetector(
      onTap: () => _onTapBike(bike.carId),
      child: Stack(
        alignment: Alignment.center,
        children: [
          _pulsingRing(color: ringColor, size: ringSize),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: ringColor, width: 2),
              boxShadow: [
                BoxShadow(
                  color: ringColor.withOpacity(0.9),
                  blurRadius: isRiding ? 12 : 10,
                  spreadRadius: isRiding ? 2 : 1,
                ),
              ],
            ),
            padding: EdgeInsets.all(padding),
            child: Icon(Icons.pedal_bike, color: color, size: iconSize),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ridingCarId = _rideInfo?['carId']?.toString();
    final selectedBikeId =
        _selectedBikeId != ridingCarId ? _selectedBikeId : null;
    final selectedBike = selectedBikeId != null ? _bikes[selectedBikeId] : null;
    final ridingBike = ridingCarId != null ? _bikes[ridingCarId] : null;

    return Scaffold(
      floatingActionButton: FloatingActionButton.small(
        onPressed: () => setState(() => _showParking = !_showParking),
        backgroundColor:
            _showParking ? Theme.of(context).colorScheme.primary : Colors.grey,
        tooltip: _showParking ? '隐藏停车点' : '显示停车点',
        child: Icon(_showParking ? Icons.local_parking : Icons.visibility_off,
            color: Colors.white),
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _fallbackSelfPos,
              initialZoom: 16,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all &
                    ~InteractiveFlag.rotate &
                    ~InteractiveFlag.doubleTapZoom,
              ),
              onTap: (_, __) => setState(() => _selectedBikeId = null),
              onPositionChanged: (pos, hasGesture) {
                _visibleBoundsNotifier.value = pos.visibleBounds;
              },
            ),
            children: [
              TileLayer(
                urlTemplate:
                    'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}',
                subdomains: const ['1', '2', '3', '4'],
                userAgentPackageName: 'xtaw.lzu_riding',
                minNativeZoom: 3,
                maxNativeZoom: 18,
              ),
              if (_serviceAreaPolygons.isNotEmpty)
                PolygonLayer(
                  polygons: _serviceAreaPolygons
                      .map((pts) => Polygon(
                            points: pts,
                            color: const Color(0x1A1677FF),
                            borderColor: const Color(0xFF1677FF),
                            borderStrokeWidth: 2,
                          ))
                      .toList(),
                ),
              if (_showParking && _noParkingPolygonsById.isNotEmpty)
                PolygonLayer(
                  polygons: _noParkingPolygonsById.values
                      .map((pts) => Polygon(
                            points: pts,
                            color: const Color(0x33FF3B30),
                            borderColor: const Color(0xFFFF3B30),
                            borderStrokeWidth: 2,
                          ))
                      .toList(),
                ),
              if (_showParking && _parkingPolygonsById.isNotEmpty)
                PolygonLayer(
                  polygons: _parkingPolygonsById.values
                      .map((pts) => Polygon(
                            points: pts,
                            color: const Color(0x3300C853),
                            borderColor: const Color(0xFF00C853),
                            borderStrokeWidth: 2,
                          ))
                      .toList(),
                ),
              if (_showParking &&
                  (_parkingPointsById.isNotEmpty ||
                      _noParkingPointsById.isNotEmpty))
                MarkerLayer(
                  markers: [
                    ..._parkingPointsById.values.map((p) => Marker(
                          point: p,
                          width: 20,
                          height: 20,
                          child: _parkingBadge(
                            borderColor: const Color(0xFF00C853),
                            child: const Icon(Icons.local_parking,
                                color: Color(0xFF00C853), size: 12),
                          ),
                        )),
                    ..._noParkingPointsById.values.map((p) => Marker(
                          point: p,
                          width: 20,
                          height: 20,
                          child: _parkingBadge(
                            borderColor: const Color(0xFFFF3B30),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                const Icon(Icons.local_parking,
                                    color: Colors.black, size: 12),
                                Transform.rotate(
                                  angle: 0.785398,
                                  child: Container(
                                      width: 20,
                                      height: 2,
                                      color: const Color(0xFFFF3B30)),
                                ),
                              ],
                            ),
                          ),
                        )),
                  ],
                ),
              ValueListenableBuilder<LatLngBounds?>(
                valueListenable: _visibleBoundsNotifier,
                builder: (context, bounds, child) {
                  if (bounds == null) {
                    return const SizedBox.shrink();
                  }
                  final normalBikes = _bikes.values.where((bike) {
                    return bike.carId != ridingCarId &&
                        bike.carId != selectedBikeId &&
                        bounds.contains(bike.displayPos);
                  }).toList();
                  return MarkerLayer(
                    markers: normalBikes.map((bike) {
                      return Marker(
                        point: bike.displayPos,
                        width: 18,
                        height: 18,
                        child: _buildBikeMarker(
                          bike,
                          _BikeMarkerStyle.normal,
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
              if (ridingBike != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: ridingBike.displayPos,
                      width: 50,
                      height: 50,
                      child:
                          _buildBikeMarker(ridingBike, _BikeMarkerStyle.riding),
                    ),
                  ],
                ),
              ValueListenableBuilder<ll.LatLng>(
                valueListenable: _selfPosNotifier,
                builder: (context, pos, _) => MarkerLayer(
                  markers: [
                    Marker(
                      point: pos,
                      width: 50,
                      height: 50,
                      child: _buildSelfMarker(),
                    ),
                  ],
                ),
              ),
              if (selectedBike != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: selectedBike.displayPos,
                      width: 34,
                      height: 34,
                      child: _buildBikeMarker(
                          selectedBike, _BikeMarkerStyle.selected),
                    ),
                  ],
                ),
            ],
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Material(
                    elevation: 4,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _scanning ? null : _scanAll,
                              icon: _scanning
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const Icon(Icons.radar),
                              label: Text(
                                _scanning
                                    ? '扫描中 $_scanDone/$_scanTotal'
                                    : '扫描全部车辆',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: _searchByBikeId,
                            icon: const Icon(Icons.search),
                            tooltip: '按编号查询',
                          ),
                          IconButton(
                            onPressed: _scanQrCode,
                            icon: const Icon(Icons.qr_code_scanner),
                            tooltip: '扫码查询',
                          ),
                          PopupMenuButton<String>(
                            tooltip: '更多',
                            onSelected: (value) {
                              switch (value) {
                                case 'profile':
                                  _openProfile();
                                  break;
                                case 'wallet':
                                  _openWallet();
                                  break;
                                case 'settings':
                                  if (!_scanning) _showSettingsDialog();
                                  break;
                                case 'copy':
                                  _copyLoginState();
                                  break;
                                case 'logout':
                                  _logout();
                                  break;
                              }
                            },
                            itemBuilder: (ctx) => const [
                              PopupMenuItem(
                                  value: 'profile', child: Text('个人中心')),
                              PopupMenuItem(
                                  value: 'wallet', child: Text('余额与骑行卡')),
                              PopupMenuItem(
                                  value: 'settings', child: Text('设置')),
                              PopupMenuItem(
                                  value: 'copy', child: Text('复制登录状态')),
                              PopupMenuItem(
                                  value: 'logout', child: Text('退出登录')),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_locationDenied || _locationServiceDisabled) ...[
                    const SizedBox(height: 8),
                    Material(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: Row(
                          children: [
                            const Icon(Icons.location_off,
                                color: Colors.orange),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _locationServiceDisabled
                                    ? '定位服务未开启，当前显示默认坐标'
                                    : '未授予定位权限，当前显示默认坐标',
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                if (_locationServiceDisabled) {
                                  Geolocator.openLocationSettings();
                                } else {
                                  Geolocator.openAppSettings();
                                }
                              },
                              child: const Text('去设置'),
                            ),
                            TextButton(
                              onPressed: _initLocation,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(top: false, child: _buildRideBar()),
          ),
        ],
      ),
    );
  }
}
