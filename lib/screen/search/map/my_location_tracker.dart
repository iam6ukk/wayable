import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:kakao_map_sdk/kakao_map_sdk.dart';

import '../../../theme/app_colors.dart';
import '../../../utils/app_logger.dart';

/// 내 위치 마커(빨간 점 + 방향 삼각형 + 전방 부채꼴). 캔버스 정중앙의 점을
/// 기준으로 찍히고 회전한다.
const _kMyLocationDotSize = 18.0;
const _kMyLocationBeamRadius = 46.0;
const _kMyLocationCanvasSize = _kMyLocationBeamRadius * 2;
// 부채꼴 각도(도).
const _kMyLocationBeamSweepDegrees = 70.0;
// 방향 삼각형 크기와 점 테두리와의 간격.
const _kMyLocationArrowWidth = 10.0;
const _kMyLocationArrowHeight = 7.0;
const _kMyLocationArrowGap = 2.0;
// 나침반 흔들림 방지: 이 각도·간격 이상일 때만 마커를 돌린다.
const _kHeadingMinDeltaDegrees = 3.0;
const _kHeadingMinInterval = Duration(milliseconds: 100);
// 실시간 위치 추적 최소 이동 거리(m).
const _kLocationTrackDistanceFilter = 3;
// 마커 이동 애니메이션 시간.
const _kMyLocationMoveMillis = 300;

/// 지도 위 내 위치 마커와 실시간 추적(나침반 방향 회전, GPS 이동).
/// - 지도가 준비되면 [attach], 지도를 다시 만들면 [detach]로 마커를 새로 그린다.
/// - [syncTracking]은 [shouldTrack]이 true일 때만 나침반·위치 추적을 켠다.
class MyLocationTracker {
  MyLocationTracker({required this.shouldTrack});

  /// 지금 추적해야 하는지(지도가 화면에 보이는 동안만 true).
  final bool Function() shouldTrack;

  KakaoMapController? _controller;
  Poi? _marker;
  // 마커 스타일 캐시(점만 / 방향 포함). 지도 컨트롤러별로 등록된다.
  Future<PoiStyle>? _dotStyle;
  Future<PoiStyle>? _headingStyle;
  bool _markerShowsHeading = false;

  StreamSubscription<CompassEvent>? _compassSub;
  StreamSubscription<Position>? _positionSub;
  bool _isStartingPositionStream = false;
  bool _disposed = false;

  // 최근 나침반 값과 마커에 마지막으로 반영한 값·시각(도, 북=0).
  double? _heading;
  double? _appliedHeading;
  DateTime? _lastHeadingAppliedAt;

  // 마커 갱신은 한 번에 하나만 처리하고, 처리 중 들어온 위치는 마지막 것만
  // 이어서 반영한다(동시 removePoi로 NPE가 나던 문제 방지).
  bool _isUpdating = false;
  LatLng? _pendingPosition;

  void attach(KakaoMapController controller) => _controller = controller;

  /// 지도 재생성 시 호출. 이전 컨트롤러의 마커·스타일을 버린다.
  void detach() {
    _controller = null;
    _marker = null;
    _dotStyle = null;
    _headingStyle = null;
    _markerShowsHeading = false;
    _appliedHeading = null;
  }

  void dispose() {
    _disposed = true;
    stopTracking();
  }

  /// 마커를 [position]으로 옮긴다(없으면 새로 그린다).
  Future<void> updatePosition(LatLng position) async {
    final controller = _controller;
    if (controller == null) return;
    if (_isUpdating) {
      _pendingPosition = position;
      return;
    }
    _isUpdating = true;
    try {
      LatLng? next = position;
      while (next != null && identical(controller, _controller)) {
        final marker = _marker;
        if (marker != null) {
          try {
            await marker.move(next, _kMyLocationMoveMillis);
          } catch (e) {
            AppLogger.debug('[Map] 내 위치 마커 이동 실패, 새로 그림: $e');
            _marker = null;
          }
        }
        if (_marker == null) {
          final showHeading = _heading != null;
          final style = await _style(showHeading: showHeading);
          if (!identical(controller, _controller)) break;
          final added = await controller.labelLayer.addPoi(
            next,
            style: style,
            // 지도를 돌려도 북쪽 기준 방향을 유지한다(나침반 값 보정 불필요).
            transform: TransformMethod.absoluteRoatation,
          );
          _marker = added;
          _markerShowsHeading = showHeading;
          _appliedHeading = null;
          await _applyHeading();
        }
        next = _pendingPosition;
        _pendingPosition = null;
      }
    } finally {
      _isUpdating = false;
    }
  }

  /// 마커 스타일. 방향을 모르면 점만, 알면 삼각형·부채꼴까지.
  Future<PoiStyle> _style({required bool showHeading}) {
    Future<PoiStyle> build() async {
      final icon = await KImage.fromWidget(
        _MyLocationMarker(showHeading: showHeading),
        const Size(_kMyLocationCanvasSize, _kMyLocationCanvasSize),
      );
      return PoiStyle(icon: icon, anchor: const KPoint(0.5, 0.5));
    }

    return showHeading ? (_headingStyle ??= build()) : (_dotStyle ??= build());
  }

  /// 마지막 나침반 값으로 마커를 돌린다(첫 값이면 방향 스타일로 바꾼다).
  Future<void> _applyHeading() async {
    final marker = _marker;
    final heading = _heading;
    if (marker == null || heading == null) return;
    if (!_markerShowsHeading) {
      _markerShowsHeading = true;
      await marker.changeStyles(await _style(showHeading: true));
    }
    _appliedHeading = heading;
    _lastHeadingAppliedAt = DateTime.now();
    await marker.rotate(heading * math.pi / 180);
  }

  void _handleCompassEvent(CompassEvent event) {
    final heading = event.heading;
    if (heading == null) return;
    _heading = (heading % 360 + 360) % 360;
    final applied = _appliedHeading;
    final lastAt = _lastHeadingAppliedAt;
    if (applied != null) {
      // 북쪽을 지날 때(359°→1°)도 실제 차이로 계산한다.
      final delta = ((_heading! - applied + 540) % 360 - 180).abs();
      if (delta < _kHeadingMinDeltaDegrees) return;
    }
    if (lastAt != null &&
        DateTime.now().difference(lastAt) < _kHeadingMinInterval) {
      return;
    }
    _applyHeading();
  }

  void _handleTrackedPosition(Position position) {
    if (_disposed) return;
    updatePosition(LatLng(position.latitude, position.longitude));
  }

  /// [shouldTrack]에 맞춰 나침반·위치 추적을 켜거나 끈다.
  Future<void> syncTracking() async {
    if (_disposed || !shouldTrack()) {
      stopTracking();
      return;
    }
    _compassSub ??= FlutterCompass.events?.listen(
      _handleCompassEvent,
      onError: (Object e) => AppLogger.debug('[Map] 나침반 오류(무시): $e'),
    );
    if (_positionSub != null || _isStartingPositionStream) return;
    _isStartingPositionStream = true;
    try {
      // 권한이 이미 허용된 경우에만 추적을 시작한다(권한 요청은
      // LocationService가 한다).
      final permission = await Geolocator.checkPermission();
      final granted =
          permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always;
      if (!granted || !await Geolocator.isLocationServiceEnabled()) return;
      if (_disposed || !shouldTrack() || _positionSub != null) return;
      _positionSub =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: _kLocationTrackDistanceFilter,
            ),
          ).listen(
            _handleTrackedPosition,
            onError: (Object e) {
              AppLogger.debug('[Map] 위치 추적 오류, 추적 중단: $e');
              _positionSub?.cancel();
              _positionSub = null;
            },
          );
    } catch (e) {
      AppLogger.debug('[Map] 위치 추적 시작 실패(무시): $e');
    } finally {
      _isStartingPositionStream = false;
    }
  }

  void stopTracking() {
    _compassSub?.cancel();
    _compassSub = null;
    _positionSub?.cancel();
    _positionSub = null;
  }
}

/// 내 위치 마커 이미지(북쪽을 보는 모습). 방향은 마커 회전으로 맞춘다.
class _MyLocationMarker extends StatelessWidget {
  const _MyLocationMarker({required this.showHeading});

  /// false면 빨간 점만 그린다.
  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(_kMyLocationCanvasSize, _kMyLocationCanvasSize),
      painter: _MyLocationMarkerPainter(showHeading: showHeading),
    );
  }
}

class _MyLocationMarkerPainter extends CustomPainter {
  const _MyLocationMarkerPainter({required this.showHeading});

  final bool showHeading;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const dotRadius = _kMyLocationDotSize / 2;

    if (showHeading) {
      // 전방 부채꼴(primary 그라데이션).
      const sweep = _kMyLocationBeamSweepDegrees * math.pi / 180;
      final beamRect = Rect.fromCircle(
        center: center,
        radius: _kMyLocationBeamRadius,
      );
      final beamPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            AppColors.primary.withValues(alpha: 0.45),
            AppColors.primary.withValues(alpha: 0.0),
          ],
        ).createShader(beamRect);
      canvas.drawPath(
        Path()
          ..moveTo(center.dx, center.dy)
          ..arcTo(beamRect, -math.pi / 2 - sweep / 2, sweep, false)
          ..close(),
        beamPaint,
      );

      // 방향 삼각형.
      final arrowBaseY = center.dy - dotRadius - _kMyLocationArrowGap;
      canvas.drawPath(
        Path()
          ..moveTo(center.dx, arrowBaseY - _kMyLocationArrowHeight)
          ..lineTo(center.dx - _kMyLocationArrowWidth / 2, arrowBaseY)
          ..lineTo(center.dx + _kMyLocationArrowWidth / 2, arrowBaseY)
          ..close(),
        Paint()..color = AppColors.fitLevel1Badge,
      );
    }

    // 빨간 점(흰 테두리).
    canvas.drawCircle(center, dotRadius, Paint()..color = Colors.white);
    canvas.drawCircle(
      center,
      dotRadius - 3,
      Paint()..color = AppColors.fitLevel1Badge,
    );
  }

  @override
  bool shouldRepaint(covariant _MyLocationMarkerPainter oldDelegate) =>
      oldDelegate.showHeading != showHeading;
}
