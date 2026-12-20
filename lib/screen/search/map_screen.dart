import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart' show kMinFlingVelocity;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:geolocator/geolocator.dart';
import 'package:kakao_map_sdk/kakao_map_sdk.dart';

import '../../model/accessibility/accessibility_field.dart';
import '../../model/tour/tour_category.dart';
import '../../model/tour/tour_spot.dart';
import '../../navigation/navigator_key.dart';
import '../../providers/auth_provider.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../services/location/location_service.dart';
import '../../services/region/area_code_repository.dart';
import '../../services/region/kakao_local_service.dart';
import '../../services/tour/tour_detail_service.dart';
import '../../services/tour/tour_spot_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/accessibility_fit_level.dart';
import '../../utils/app_logger.dart';
import '../../utils/image_cache_size.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/chevron_icon.dart';
import '../../widgets/image_placeholder.dart';
import '../../widgets/loading_overlay.dart';
import '../../widgets/toast.dart';
import '../auth/login_screen.dart';
import '../bookmark/save_to_folder_sheet.dart';
import 'spot_detail_screen.dart';

/// 위치를 못 얻었을 때 쓰는 기본 위치(서울시청)와 지역코드.
const _kDefaultCenter = LatLng(37.5665, 126.9780);
const _kFallbackRegionCode = '11';
const _kDefaultZoomLevel = 15;

/// 지도에 한 번에 찍는 마커 상한(렌더링·터치 성능).
const _kMaxMarkers = 20;

/// 정확도순 정렬 단계 오프셋: 장소명 매칭 < 주소 시/도 매칭 < 그 외 주소 매칭.
/// 시/도 단계는 "부산" 검색 시 "○○군 부산면" 같은 오탐을 뒤로 보내려고 둔다.
const _kSidoRankOffset = 1 << 8;
const _kAddressRankOffset = 1 << 10;

/// 검색어 검색은 전국 대상이라 넉넉히 받는다(정확도 순위는 클라이언트에서 계산).
const _kKeywordSearchPageSize = 600;

/// 활성/비활성 핀 크기. 아이콘은 피그마 643:222(활성)/643:221(비활성)의 PNG
/// (카카오맵 POI는 비트맵만 지원).
const _kActivePinSize = 32.0;

/// 비활성 핀 PNG는 테두리 잘림 방지용 여백을 넣은 98px 캔버스라, 렌더 크기
/// 16에서 원이 약간 작게 보인다.
const _kInactivePinSize = 16.0;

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

/// 상단 검색창 배경 밴드 높이(검색 전: 카테고리 탭 포함 / 검색 후: 검색창만).
const _kTopBandHeightIdle = 117.0;
const _kTopBandHeightResults = 80.0;

/// 상단 검색창 위치/높이. 시트 상단 단계 높이 계산에 쓴다.
const _kSearchBarTop = 18.23;
const _kSearchBarHeight = 40.0;

/// 시트 상단 단계에서 검색창 아래로 남기는 여백.
const _kSheetTopGap = 12.0;

/// 카드 한 장 기준 높이(편의칩·이미지 있는 카드, 실측값). 스크롤 위치로 활성
/// 카드를 계산하는 데 쓴다.
const _kCardExtent = 252.0;

/// 카드 내부 세로 간격. 텍스트 줄간격(leading) 때문에 같은 값이어도 다르게
/// 보여, 실측해 각각 맞춘 값이다.
const _kCardGapTitleToAddress = 0.0;
const _kCardGapAddressToChips = 6.0;
const _kCardGapChipsToImage = 10.0;

/// 카드 위/아래 패딩(대칭이어야 활성 카드 하이라이트가 고르게 보인다).
const _kCardVerticalPadding = 14.0;

/// 카드 이미지 높이(172:113 비율). 높이를 세로 스케일로 고정하고 너비를 비율로
/// 구해, 화면 비율과 무관하게 카드 높이 안에 맞춘다.
const _kResultCardImageHeight = 111.0;

/// 편의칩 스타일 값. [_FacilityChip]과 [_measureFacilityChipRowHeight]가 같은
/// 값을 써야 한다.
const _kFacilityChipFontSize = 11.0;
const _kFacilityChipVerticalPadding = 3.0;
const _kFacilityChipBorderWidth = 0.5;

/// 편의칩 줄 높이를 TextPainter로 실제 측정한다(기기·글자 크기와 무관).
double _measureFacilityChipRowHeight(BuildContext context) {
  final painter = TextPainter(
    text: TextSpan(
      text: '가',
      style: TextStyle(fontSize: _kFacilityChipFontSize.sp),
    ),
    // [_FacilityChip]의 strutStyle과 같아야 한다.
    strutStyle: StrutStyle(
      fontSize: _kFacilityChipFontSize.sp,
      height: 1.0,
      forceStrutHeight: true,
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  return painter.height +
      _kFacilityChipVerticalPadding.h * 2 +
      _kFacilityChipBorderWidth * 2;
}

/// 편의칩 줄 기준 높이. 측정값이 이보다 크면 그 차이만큼 카드 높이에 더한다.
const _kFacilityChipRowBaseline = 20.0;

/// [_SpotListCard]가 편의칩을 그리는지와 같은 기준(다르면 스크롤 계산이 틀어짐).
bool _hasFacilityChips(TourSpot spot) =>
    AccessibilityField.values.any(spot.populatedFields.contains);

double _cardExtentFor(TourSpot spot, double chipRowHeight) {
  final hasChips = _hasFacilityChips(spot);
  final hasImage = spot.firstImage != null;
  final chipRowExtra = hasChips
      ? (chipRowHeight - _kFacilityChipRowBaseline.h).clamp(
          0.0,
          double.infinity,
        )
      : 0.0;

  // 기준 높이에서 칩·이미지를 뺀 고정 부분에, 실제로 그리는 조각만 더한다.
  final fixedPart =
      _kCardExtent.h -
      _kCardGapAddressToChips.h -
      _kFacilityChipRowBaseline.h -
      _kCardGapChipsToImage.h -
      _kResultCardImageHeight.h;

  var extent = fixedPart;
  if (hasChips) {
    extent +=
        _kCardGapAddressToChips.h + _kFacilityChipRowBaseline.h + chipRowExtra;
  } else if (hasImage) {
    // 칩이 없으면 주소↔칩 간격을 주소↔이미지 간격으로 쓴다.
    extent += _kCardGapAddressToChips.h;
  }
  if (hasImage) {
    extent +=
        (hasChips ? _kCardGapChipsToImage.h : 0.0) + _kResultCardImageHeight.h;
  }
  return extent;
}

/// 시트 중간 단계(처음 열릴 때) 높이 비율. 상단 단계는 build()에서 계산한다.
const _kSheetHeightFraction = 0.45;
// 시트 하단 단계(필터 줄까지만 보임) 높이 계산용 값. 실제 높이는 측정값을 쓰고,
// 첫 프레임에만 이 값으로 계산한다.
const _kSheetHeaderTopGap = 18.0;
const _kFilterPillHeight = 33.0;
const _kFilterInfoIconSize = 29.0;
const _kFilterRowBottomGap = 16.0;
const _kFilterDividerHeight = 0.5;
const _kSheetMinHeightFractionCap = 0.3;

/// 시트 높이 비율 비교용 오차.
const _kSheetSizeEpsilon = 0.01;

/// 카드에 보여줄 편의칩 최대 개수.
const _kMaxFacilityChips = 5;

enum _SortOption { distance, accuracy, bookmarkCount }

extension on _SortOption {
  String get label => switch (this) {
    _SortOption.distance => '거리순',
    _SortOption.accuracy => '정확도순',
    _SortOption.bookmarkCount => '저장목록순',
  };
}

/// 바텀시트에서 펼쳐진 1차 필터(아코디언).
enum _FilterKind { category, sort, level }

/// 지도 기반 탐색 화면.
///
/// - 진입 시엔 내 위치만 보이고, 검색어·카테고리를 고르면 결과를 마커+바텀시트
///   목록으로 보여준다.
/// - 목록 맨 위 카드가 활성 핀이 되고, 마커를 탭하면 그 카드로 스크롤된다.
///   카메라는 활성 스팟을 따라간다.
/// - "이 장소 재검색"은 지금 보고 있는 지도 영역 기준으로 다시 검색한다.
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key, required this.isActive, this.focusSpot});

  /// 하단 탭에서 지금 보이는 탭인지. false가 되면 검색 상태를 초기화한다.
  final bool isActive;

  /// 상세 화면 "지도 보기"로 띄운 경우의 여행지(null이면 탭 지도).
  /// - 이 여행지만 활성 핀·목록으로 보여주고 카메라를 고정한다.
  /// - 필터·정렬·검색어·재검색을 조작하면 일반 검색으로 바뀐다.
  /// - MainShell 전역 상태(하단 탭 바, 뒤로가기)는 건드리지 않는다.
  final TourSpot? focusSpot;

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

/// 상세 화면 "지도 보기": [spot]만 보여주는 지도를 위에 띄운다. 하단 탭 바 없이
/// 뒤로가기로 돌아간다.
Future<void> openMapFocusedOn(BuildContext context, TourSpot spot) {
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: Colors.white,
        // 키보드 인셋 제거(검색창 포커스 시 화면 들썩임 방지).
        resizeToAvoidBottomInset: false,
        body: Builder(
          builder: (context) => MediaQuery.removeViewInsets(
            context: context,
            removeBottom: true,
            child: MapScreen(isActive: true, focusSpot: spot),
          ),
        ),
      ),
    ),
  );
}

class _MapScreenState extends ConsumerState<MapScreen>
    with WidgetsBindingObserver, RouteAware {
  final _locationService = LocationService();
  final _kakaoLocalService = KakaoLocalService();
  final _tourSpotService = TourSpotService();
  final _searchController = TextEditingController();
  // 결과 목록 전용 스크롤 컨트롤러. 목록은 항상 스스로 스크롤하고, 시트 높이는
  // 필터 줄 드래그와
  // 목록 맨 위에서 당기기([_ListPullDownToCollapse])로만 바뀐다.
  final _listScrollController = ScrollController(keepScrollOffset: false);
  // 필터 줄 드래그로 시트 크기를 직접 조작하는 컨트롤러.
  final _sheetController = DraggableScrollableController();

  late final Future<Position?> _initialPositionFuture;

  KakaoMapController? _mapController;
  final List<Poi> _resultMarkers = [];
  final List<PoiStyle> _smallStyles = [];
  final List<PoiStyle> _bigStyles = [];
  Poi? _myLocationMarker;
  // 내 위치 마커 스타일 캐시(점만 / 방향 포함).
  Future<PoiStyle>? _dotMarkerStyle;
  Future<PoiStyle>? _headingMarkerStyle;
  bool _markerShowsHeading = false;
  // 나침반·실시간 위치 추적 구독([_syncLiveTracking]).
  StreamSubscription<CompassEvent>? _compassSub;
  StreamSubscription<Position>? _positionSub;
  bool _isStartingPositionStream = false;
  bool _isAppInForeground = true;
  // 최근 나침반 값과 마커에 마지막으로 반영한 값·시각(도, 북=0).
  double? _heading;
  double? _appliedHeading;
  DateTime? _lastHeadingAppliedAt;

  TourCategory? _selectedCategory;
  _SortOption _sortOption = _SortOption.distance;
  AccessibilityFitLevel? _minFitLevel;
  _FilterKind? _expandedFilter;
  bool _showInfoTooltip = false;
  String? _regionCode;
  bool _hasSearched = false;
  bool _isLoading = false;
  // 실제 위치로 카메라를 옮길 때까지 로딩 화면으로 가린다.
  bool _isLocating = true;
  // 코드로 목록을 스크롤하는 동안 스크롤 리스너가 활성 카드를 다시 계산하지
  // 않게 막는다.
  bool _isProgrammaticScroll = false;
  LatLng _currentPosition = _kDefaultCenter;

  List<TourSpot> _results = const [];
  int _activeIndex = 0;
  // 시트가 차지하는 높이 비율(내 위치 버튼 위치 계산용).
  double _sheetExtent = _kSheetHeightFraction;
  // 지도 영역 높이. 보이는 지도 영역 가운데 계산에 쓴다([_visibleMapCenterY]).
  double _layoutHeight = 0;
  // snapSizes 캐시. 매번 새 리스트를 넘기면 시트가 드래그 중 강제로 스냅되므로,
  // 값이 같으면 같은 객체를 재사용한다.
  List<double>? _cachedSnapSizes;
  // [_visibleCenterOffset] 캐시와, 카메라 이동 요청 순번(마지막 요청만 반영).
  final Map<String, (double, double)> _visibleCenterOffsetCache = {};
  // 필터 줄 실측 높이(하단 단계 높이).
  double? _sheetHeaderHeight;
  int _cameraMoveSeq = 0;
  Key _mapKey = UniqueKey();
  // 다른 화면이 위에 덮인 동안 true. 이때는 KakaoMap을 그리지 않는다(네이티브
  // 뷰가 위 화면에 비쳐 보이는 문제 방지).
  bool _isCoveredByRoute = false;

  /// 상세 화면 위에 띄운 단독 지도인지.
  bool get _isFocusMode => widget.focusSpot != null;

  /// KakaoMap 생성 시 시작 위치. 단독 지도는 활성 스팟, 그 외엔 현재 위치.
  LatLng get _initialCameraPosition {
    if (_isFocusMode && _activeIndex < _results.length) {
      final spot = _results[_activeIndex];
      return LatLng(spot.mapY!, spot.mapX!);
    }
    return _currentPosition;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listScrollController.addListener(_handleListScroll);
    final focusSpot = widget.focusSpot;
    if (focusSpot != null) {
      // 여행지 하나를 결과로 넣고 시작한다(이후 검색하면 _runSearch가 교체).
      // 위치 로딩 화면은 띄우지 않는다.
      _results = [focusSpot];
      _hasSearched = true;
      _isLocating = false;
    }
    // 지도가 만들어지는 동안 GPS 조회를 미리 시작한다.
    _initialPositionFuture = _locationService.getCurrentPosition();
    // 위치 권한 처리가 끝난 뒤 나침반·위치 추적을 켠다.
    _initialPositionFuture.whenComplete(_syncLiveTracking);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) routeObserver.subscribe(this, route);

    // 안전망: 위에 화면이 덮였는데 [didPushNext]가 오지 않는 경우가 있었다(상세
    // 뒤에서 지도가 살아있다가
    // 앱 복귀 시 EGL 충돌로 화면 멈춤). 불투명 화면이 덮이면 TickerMode가
    // 꺼지므로 그걸로 한 번 더 확인한다.
    // 비활성 탭은 MainShell이 TickerMode를 끄므로 활성 탭일 때만 본다.
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    if (widget.isActive && !tickerEnabled && !_isCoveredByRoute) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _isCoveredByRoute) return;
        if (TickerMode.valuesOf(context).enabled) return;
        AppLogger.warning('[Map] 가려짐 신호(didPushNext) 누락 — 직접 정리');
        _handleRouteCovered();
      });
    } else if (tickerEnabled && isCurrent && _isCoveredByRoute) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_isCoveredByRoute) return;
        if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
        AppLogger.warning('[Map] 다시 보임 신호(didPopNext) 누락 — 직접 복구');
        _handleRouteUncovered();
      });
    }
  }

  /// 위에 다른 화면이 덮였을 때: 지도 컨트롤러·마커를 정리하고 지도를 내린다.
  @override
  void didPushNext() => _handleRouteCovered();

  void _handleRouteCovered() {
    if (!mounted || _isCoveredByRoute) return;
    _recreateMapPlatformView();
    setState(() => _isCoveredByRoute = true);
    _syncLiveTracking();
  }

  /// 덮였던 화면이 닫혔을 때: 지도를 다시 그린다(onMapReady에서 마커 복원).
  @override
  void didPopNext() => _handleRouteUncovered();

  void _handleRouteUncovered() {
    if (!mounted || !_isCoveredByRoute) return;
    setState(() => _isCoveredByRoute = false);
    _syncLiveTracking();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground != _isAppInForeground) {
      _isAppInForeground = foreground;
      _syncLiveTracking();
    }
    if (state == AppLifecycleState.resumed && !widget.isActive) {
      _recreateMapPlatformView();
    }
  }

  @override
  void didUpdateWidget(covariant MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 탭을 벗어나면 검색 상태를 초기화한다(카메라 위치는 유지).
    if (oldWidget.isActive && !widget.isActive) {
      _resetSearchState();
      _recreateMapPlatformView();
    }
    if (oldWidget.isActive != widget.isActive) _syncLiveTracking();
  }

  void _recreateMapPlatformView() {
    if (!mounted) return;
    setState(() {
      _mapController = null;
      _resultMarkers.clear();
      _smallStyles.clear();
      _bigStyles.clear();
      _myLocationMarker = null;
      _dotMarkerStyle = null;
      _headingMarkerStyle = null;
      _markerShowsHeading = false;
      _appliedHeading = null;
      _mapKey = UniqueKey();
    });
  }

  void _resetSearchState() {
    setState(() {
      _hasSearched = false;
      _isLoading = false;
      _results = const [];
      _activeIndex = 0;
      _selectedCategory = null;
      _sortOption = _SortOption.distance;
      _minFitLevel = null;
      _expandedFilter = null;
      _showInfoTooltip = false;
      _sheetExtent = _kSheetHeightFraction;
    });
    _searchController.clear();
    _renderResultMarkers(const []);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    routeObserver.unsubscribe(this);
    _stopLiveTracking();
    if (!_isFocusMode) {
      // 하단 탭 바 숨김·로컬 뒤로가기 상태가 다른 탭에 남지 않게 되돌린다.
      ref.read(mapResultsActiveProvider.notifier).state = false;
      ref.read(localBackInterceptActiveProvider.notifier).state = false;
    }
    _searchController.dispose();
    _listScrollController
      ..removeListener(_handleListScroll)
      ..dispose();
    _sheetController.dispose();
    super.dispose();
  }

  /// 위치 확정 시 공통 처리: 로딩 해제, 현재 위치 갱신, (moveCamera면) 카메라
  /// 이동, 내 위치 마커 갱신.
  Future<void> _applyResolvedPosition(
    LatLng latLng, {
    bool moveCamera = true,
  }) async {
    if (!mounted) return;
    setState(() {
      _currentPosition = latLng;
      _isLocating = false;
    });
    // 단독 지도는 GPS가 잡혀도 카메라를 내 위치로 옮기지 않는다.
    if (moveCamera && !_isFocusMode) {
      await _mapController?.moveCamera(
        CameraUpdate.newCenterPosition(latLng, zoomLevel: _kDefaultZoomLevel),
      );
    }
    await _updateMyLocationMarker(latLng);
  }

  Future<void> _handleMapReady(KakaoMapController controller) async {
    _mapController = controller;

    // 단독 지도는 GPS를 기다리지 않고 여행지 핀부터 그린다.
    if (_isFocusMode) await _restoreResultMarkers();

    // 캐시된 마지막 위치로 먼저 보여주고, 실제 GPS 결과는 뒤이어 반영한다.
    // 권한이 없으면 getLastKnownPosition이 예외를 던지므로 무시하고
    // 진행한다(로딩 화면이 안 내려가는 문제 방지).
    Position? lastKnown;
    try {
      lastKnown = await Geolocator.getLastKnownPosition();
    } catch (_) {
      lastKnown = null;
    }
    final quickLatLng = lastKnown == null
        ? null
        : LatLng(lastKnown.latitude, lastKnown.longitude);
    if (quickLatLng != null) {
      await _applyResolvedPosition(quickLatLng);
    }

    final position = await _initialPositionFuture;
    final latLng = position != null
        ? LatLng(position.latitude, position.longitude)
        : (quickLatLng ?? _kDefaultCenter);

    // 캐시 위치와 크게 다르지 않으면 카메라를 다시 움직이지 않는다.
    final movedFar = quickLatLng == null || latLng.distance(quickLatLng) > 30;
    await _applyResolvedPosition(latLng, moveCamera: movedFar);

    // 지역코드만 미리 구해둔다(진입 직후엔 검색하지 않는다).
    _regionCode = position != null
        ? await _resolveRegionCode(latLng) ?? _kFallbackRegionCode
        : _kFallbackRegionCode;

    // 다른 화면에서 돌아와 지도가 새로 만들어졌으면 결과 마커를 다시 그린다.
    if (!_isFocusMode) await _restoreResultMarkers();
  }

  /// 새 지도 컨트롤러에 결과 마커를 다시 그리고 카메라를 활성 스팟으로 옮긴다.
  Future<void> _restoreResultMarkers() async {
    if (_results.isEmpty || _mapController == null) return;
    await _renderResultMarkers(_results);
    await _syncActiveMarkerStyle(0, _activeIndex);
    await _focusCameraOn(_activeIndex);
  }

  /// GPS 좌표 → 카카오 역지오코딩 → area_codes.json 지역코드(home_screen.dart와
  /// 같은 규칙).
  Future<String?> _resolveRegionCode(LatLng position) async {
    final region = await _kakaoLocalService.reverseGeocodeDistrict(
      latitude: position.latitude,
      longitude: position.longitude,
    );
    if (region == null) return null;

    final areaCodes = await AreaCodeRepository.load();
    final bySidoName = <String, String>{
      for (final area in areaCodes) _normalizeSidoName(area.name): area.code,
    };
    // 코드 "12"는 광주광역시+전라남도 통합이라 별도로 매핑한다.
    bySidoName['광주'] = '12';
    bySidoName['전라남'] = '12';

    return bySidoName[_normalizeSidoName(region.sido)];
  }

  String _normalizeSidoName(String name) =>
      name.replaceAll(RegExp(r'(특별자치시|특별자치도|광역시|특별시|도)$'), '');

  double _distanceOf(TourSpot spot) =>
      LatLng(spot.mapY!, spot.mapX!).distance(_currentPosition);

  /// 정확도순 순위: 제목에서 검색어가 앞에 나올수록 높고, 주소 매칭은
  /// 시/도([_kSidoRankOffset]) →
  /// 그 외 주소([_kAddressRankOffset]) 순으로 뒤로 보낸다. 검색어가 없으면 0.
  int _accuracyRank(TourSpot spot, String keyword) {
    if (keyword.isEmpty) return 0;
    final titleIndex = spot.title.toLowerCase().indexOf(keyword);
    if (titleIndex >= 0) return titleIndex;

    final addr1 = spot.addr1.toLowerCase();
    final tokens = addr1.split(' ');
    final sido = tokens.isNotEmpty ? tokens.first : '';
    final sidoIndex = sido.indexOf(keyword);
    if (sidoIndex >= 0) return _kSidoRankOffset + sidoIndex;

    final address = '$addr1 ${spot.addr2 ?? ''}'.toLowerCase();
    final addressIndex = address.indexOf(keyword);
    if (addressIndex >= 0) return _kAddressRankOffset + addressIndex;

    return 1 << 20;
  }

  /// 지금 보고 있는 지도 위치를 검색 기준으로 맞춘다(거리 정렬·지역코드). 모든
  /// 검색 전에 호출한다.
  Future<void> _syncPositionFromCamera() async {
    final controller = _mapController;
    if (controller == null) return;

    // 결과가 떠 있으면 시트에 가려지지 않은 지도 영역의 가운데를 기준으로 한다.
    final visibleCenterY = _visibleMapCenterY();
    final LatLng latLng;
    if (visibleCenterY != null) {
      latLng =
          await _latLngAtScreen(
            controller,
            MediaQuery.sizeOf(context).width / 2,
            visibleCenterY,
          ) ??
          (await controller.getCameraPosition()).position;
    } else {
      latLng = (await controller.getCameraPosition()).position;
    }
    if (!mounted) return;
    setState(() => _currentPosition = latLng);
    _regionCode =
        await _resolveRegionCode(latLng) ?? _regionCode ?? _kFallbackRegionCode;
  }

  /// "이 장소 재검색" 버튼.
  Future<void> _handleResearchThisArea() => _runSearch();

  /// 검색 실행. 좌표 있는 장소만 남기고 키워드·카테고리·적합레벨로 거른 뒤
  /// 정렬해 상위 [_kMaxMarkers]건을 그린다.
  /// 검색어가 있으면 전국, 없으면 지도 위치 기준 지역에서 찾는다.
  Future<void> _runSearch() async {
    await _syncPositionFromCamera();
    final keyword = _searchController.text.trim().toLowerCase();
    final category = _selectedCategory;

    if (keyword.isEmpty && _regionCode == null) return;

    setState(() {
      _hasSearched = true;
      _isLoading = true;
    });

    final List<TourSpot> spots;
    if (keyword.isNotEmpty) {
      final result = await _tourSpotService.search(
        keyword: keyword,
        categoryIds: category != null ? [category.contentTypeId] : null,
        pageSize: _kKeywordSearchPageSize,
      );
      spots = result.spots;
    } else {
      spots = await _tourSpotService.searchByRegion(
        _regionCode!,
        contentTypeId: category?.contentTypeId,
      );
    }
    final minLevel = _minFitLevel;
    final selectedFields = resolveSelectedFields(
      ref.read(authStateProvider).user,
    );

    final filtered = spots.where((spot) {
      if (spot.mapX == null || spot.mapY == null) return false;
      if (keyword.isNotEmpty) {
        final titleMatches = spot.title.toLowerCase().contains(keyword);
        final addressMatches =
            spot.addr1.toLowerCase().contains(keyword) ||
            (spot.addr2?.toLowerCase().contains(keyword) ?? false);
        if (!titleMatches && !addressMatches) return false;
      }
      if (category != null && spot.contentTypeId != category.contentTypeId) {
        return false;
      }
      if (minLevel != null) {
        final fit = calculateAccessibilityFit(
          selectedFields: selectedFields,
          populatedFields: spot.populatedFields,
        );
        // 적합레벨을 산정할 수 없거나 기준 미만이면 제외한다.
        if (fit.level == null || fit.level!.index < minLevel.index) {
          return false;
        }
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      switch (_sortOption) {
        case _SortOption.distance:
          return _distanceOf(a).compareTo(_distanceOf(b));
        case _SortOption.bookmarkCount:
          final byCount = b.bookmarkCount.compareTo(a.bookmarkCount);
          return byCount != 0
              ? byCount
              : _distanceOf(a).compareTo(_distanceOf(b));
        case _SortOption.accuracy:
          final byAccuracy = _accuracyRank(
            a,
            keyword,
          ).compareTo(_accuracyRank(b, keyword));
          return byAccuracy != 0
              ? byAccuracy
              : _distanceOf(a).compareTo(_distanceOf(b));
      }
    });

    final nearest = filtered.take(_kMaxMarkers).toList();

    AppLogger.debug(
      '[Map] 검색 ${keyword.isNotEmpty ? "전국(keyword)" : "region=$_regionCode"} '
      'keyword="$keyword" category=${category?.label} '
      'sort=${_sortOption.label} minLevel=${minLevel?.label} '
      '결과=${filtered.length}건 (마커=${nearest.length}건)',
    );

    await _renderResultMarkers(nearest);

    if (!mounted) return;
    setState(() {
      _results = nearest;
      _activeIndex = 0;
      _isLoading = false;
    });
    if (_listScrollController.hasClients) {
      _listScrollController.jumpTo(0);
    }
    // 하단 단계에서 다시 조회하면 결과가 보이도록 중간 단계로 올린다.
    if (_sheetController.isAttached &&
        _sheetController.size < _kSheetHeightFraction - _kSheetSizeEpsilon) {
      _sheetController.animateTo(
        _kSheetHeightFraction,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
    // 목록 맨 위(활성) 여행지로 카메라를 옮긴다.
    if (nearest.isNotEmpty) await _focusCameraOn(0);
  }

  Future<void> _renderResultMarkers(List<TourSpot> spots) async {
    final controller = _mapController;
    if (controller == null) return;

    for (final marker in _resultMarkers) {
      await controller.labelLayer.removePoi(marker);
    }
    _resultMarkers.clear();
    _smallStyles.clear();
    _bigStyles.clear();

    final smallIcon = KImage.fromAsset(
      'assets/images/explore/map_pin_inactive.png',
      _kInactivePinSize.toInt(),
      _kInactivePinSize.toInt(),
    );
    final bigIcon = KImage.fromAsset(
      'assets/images/explore/map_pin_active.png',
      _kActivePinSize.toInt(),
      _kActivePinSize.toInt(),
    );
    final smallStyle = PoiStyle(icon: smallIcon);
    final bigStyle = PoiStyle(icon: bigIcon);

    for (var i = 0; i < spots.length; i++) {
      final spot = spots[i];
      _smallStyles.add(smallStyle);
      _bigStyles.add(bigStyle);

      final poi = await controller.labelLayer.addPoi(
        LatLng(spot.mapY!, spot.mapX!),
        style: i == 0 ? bigStyle : smallStyle,
        onClick: () => _handleMarkerTap(i),
      );
      _resultMarkers.add(poi);
    }
  }

  /// 활성/비활성 핀 스타일만 바꾼다.
  Future<void> _syncActiveMarkerStyle(int previous, int next) async {
    if (previous != next && previous < _resultMarkers.length) {
      await _resultMarkers[previous].changeStyles(_smallStyles[previous]);
    }
    if (next < _resultMarkers.length) {
      await _resultMarkers[next].changeStyles(_bigStyles[next]);
    }
  }

  /// 활성 스팟을 보이는 지도 영역 가운데로 옮긴다.
  Future<void> _focusCameraOn(int index) async {
    if (index < 0 || index >= _results.length) return;
    final spot = _results[index];
    await _moveCameraToVisibleCenter(
      LatLng(spot.mapY!, spot.mapX!),
      animation: const CameraAnimation(250),
    );
  }

  /// 보이는 지도 영역(검색창 밴드 아래 ~ 시트 위)의 세로 가운데 y. 결과가
  /// 없으면 null.
  /// 시트는 항상 중간 단계 기준으로 계산한다.
  double? _visibleMapCenterY() {
    if (!_hasSearched || _layoutHeight <= 0) return null;
    final top = MediaQuery.paddingOf(context).top + _kTopBandHeightResults.h;
    final bottom = _layoutHeight * (1 - _kSheetHeightFraction);
    if (bottom <= top) return null;
    return (top + bottom) / 2;
  }

  void _handleSheetHeaderHeight(double height) {
    if (!mounted) return;
    final previous = _sheetHeaderHeight;
    if (previous != null && (previous - height).abs() < 0.5) return;
    // 하단 단계에 있었다면 필터 줄 높이가 바뀐 뒤에도 하단 단계에 붙어 있게
    // 한다(2차 필터를 접을 때 목록이 비쳐 보이는 문제).
    final oldMin = _cachedSnapSizes?.first;
    final wasAtBottom =
        oldMin != null &&
        _sheetController.isAttached &&
        _sheetController.size <= oldMin + _kSheetSizeEpsilon;
    setState(() => _sheetHeaderHeight = height);
    if (!wasAtBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final newMin = _cachedSnapSizes?.first;
      if (!mounted || newMin == null || !_sheetController.isAttached) return;
      if ((_sheetController.size - newMin).abs() < 0.001) return;
      _sheetController.animateTo(
        newMin,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    });
  }

  /// 화면 좌표 → 지도 좌표(카카오맵 SDK는 물리 픽셀 단위).
  Future<LatLng?> _latLngAtScreen(
    KakaoMapController controller,
    double x,
    double y,
  ) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return controller.fromScreenPoint((x * ratio).round(), (y * ratio).round());
  }

  /// "화면 정중앙 좌표 - 보이는 영역 가운데 좌표" 차이(위도, 경도).
  /// 카메라가 멈춰 있을 때만 측정하고(앞뒤로 두 번 읽어 확인), 줌·레이아웃별로
  /// 캐시한다. 측정할 수 없으면 null.
  Future<(double, double)?> _visibleCenterOffset(
    KakaoMapController controller,
    int zoomLevel,
    double visibleCenterY,
  ) async {
    final key = '$zoomLevel:${visibleCenterY.round()}:${_layoutHeight.round()}';
    final cached = _visibleCenterOffsetCache[key];
    if (cached != null) return cached;

    final x = MediaQuery.sizeOf(context).width / 2;
    final before = await _latLngAtScreen(controller, x, _layoutHeight / 2);
    final visible = await _latLngAtScreen(controller, x, visibleCenterY);
    final after = await _latLngAtScreen(controller, x, _layoutHeight / 2);
    if (before == null || visible == null || after == null) return null;
    final moved =
        (before.latitude - after.latitude).abs() > 1e-7 ||
        (before.longitude - after.longitude).abs() > 1e-7;
    if (moved) return null;

    final offset = (
      before.latitude - visible.latitude,
      before.longitude - visible.longitude,
    );
    _visibleCenterOffsetCache[key] = offset;
    return offset;
  }

  /// [target]을 시트에 가려지지 않은 지도 영역 가운데로 옮긴다. SDK에 카메라
  /// padding이 없어 [_visibleCenterOffset]만큼 카메라 중심을 밀어 맞춘다.
  Future<void> _moveCameraToVisibleCenter(
    LatLng target, {
    int? zoomLevel,
    CameraAnimation? animation,
  }) async {
    final controller = _mapController;
    if (controller == null) return;
    // 연속 호출 시 마지막 요청만 반영한다.
    final seq = ++_cameraMoveSeq;

    var center = target;
    final visibleCenterY = _visibleMapCenterY();
    if (visibleCenterY != null) {
      final cameraPosition = await controller.getCameraPosition();
      final offset = await _visibleCenterOffset(
        controller,
        cameraPosition.zoomLevel,
        visibleCenterY,
      );
      if (offset != null) {
        final scale = zoomLevel == null
            ? 1.0
            : math.pow(2, cameraPosition.zoomLevel - zoomLevel).toDouble();
        center = LatLng(
          target.latitude + offset.$1 * scale,
          target.longitude + offset.$2 * scale,
        );
      }
    }
    if (!mounted ||
        !identical(controller, _mapController) ||
        seq != _cameraMoveSeq) {
      return;
    }
    await controller.moveCamera(
      CameraUpdate.newCenterPosition(center, zoomLevel: zoomLevel),
      animation: animation,
    );
  }

  /// 스크롤 offset으로 활성 카드를 구한다(카드별 높이 누적, 카드 절반을 넘으면
  /// 다음 카드).
  int _activeIndexForOffset(double offset) {
    final chipRowHeight = _measureFacilityChipRowHeight(context);
    var cumulative = 0.0;
    for (var i = 0; i < _results.length; i++) {
      final extent = _cardExtentFor(_results[i], chipRowHeight);
      final midpoint = cumulative + extent / 2;
      if (offset < midpoint) return i;
      cumulative += extent;
    }
    return _results.length - 1;
  }

  void _handleListScroll() {
    final controller = _listScrollController;
    if (_isProgrammaticScroll || _results.isEmpty || !controller.hasClients) {
      return;
    }
    final index = _activeIndexForOffset(controller.offset);
    if (index == _activeIndex) return;

    final previous = _activeIndex;
    setState(() => _activeIndex = index);
    _syncActiveMarkerStyle(previous, index);
    _focusCameraOn(index);
  }

  /// 마커 탭: 그 장소를 활성화하고 카메라 이동, 목록을 그 카드로 스크롤한다.
  /// 시트가 닫혀 있으면 다시 연다.
  Future<void> _handleMarkerTap(int index) async {
    if (index < 0 || index >= _results.length) return;

    final previous = _activeIndex;
    final reopening = !_hasSearched;
    setState(() {
      _activeIndex = index;
      _hasSearched = true;
      if (reopening) _sheetExtent = _kSheetHeightFraction;
    });
    if (previous != index) await _syncActiveMarkerStyle(previous, index);
    // 하단 단계면 카드가 보이도록 중간 단계로 올린다.
    if (!reopening &&
        _sheetController.isAttached &&
        _sheetController.size < _kSheetHeightFraction - _kSheetSizeEpsilon) {
      await _sheetController.animateTo(
        _kSheetHeightFraction,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
    await _focusCameraOn(index);

    if (reopening) {
      // 시트가 새로 열렸다면 다음 프레임에 목록이 붙는다.
      await WidgetsBinding.instance.endOfFrame;
    }
    await _scrollListToCard(index);
  }

  /// [index]번 카드가 맨 위에 오도록 목록을 스크롤한다.
  Future<void> _scrollListToCard(int index) async {
    if (!mounted) return;
    final chipRowHeight = _measureFacilityChipRowHeight(context);
    final controller = _listScrollController;
    if (controller.hasClients) {
      _isProgrammaticScroll = true;
      var targetOffset = 0.0;
      for (var i = 0; i < index; i++) {
        targetOffset += _cardExtentFor(_results[i], chipRowHeight);
      }
      await controller.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
      _isProgrammaticScroll = false;
    }
  }

  /// 결과 카드 탭: 상세를 띄우고, 상세에서 "지도 보기"를
  /// 누르면([SpotDetailExit.showOnMap]) 돌아와 그 여행지를 활성화한다.
  Future<void> _handleCardTap(int index) async {
    if (index < 0 || index >= _results.length) return;
    final spot = _results[index];
    final exit = await Navigator.of(context).push<SpotDetailExit>(
      MaterialPageRoute(
        builder: (_) => SpotDetailScreen(spot: spot, openedFromMap: true),
      ),
    );
    if (exit != SpotDetailExit.showOnMap || !mounted) return;
    final current = _results.indexWhere((s) => s.contentId == spot.contentId);
    if (current < 0) return;
    await _activateSpotFromDetail(current);
  }

  Future<void> _activateSpotFromDetail(int index) async {
    // 시트를 중간 단계로 맞춘다(지도와 카드가 같이 보이게).
    if (_sheetController.isAttached &&
        (_sheetController.size - _kSheetHeightFraction).abs() >
            _kSheetSizeEpsilon) {
      _sheetController.animateTo(
        _kSheetHeightFraction,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
    if (_mapController != null) {
      await _handleMarkerTap(index);
      return;
    }
    // 지도가 다시 만들어지는 중이면 활성 인덱스만 바꿔두고, onMapReady의
    // [_restoreResultMarkers]가 핀·카메라를 맞춘다.
    setState(() => _activeIndex = index);
    await WidgetsBinding.instance.endOfFrame;
    await _scrollListToCard(index);
  }

  // 내 위치 마커 갱신은 한 번에 하나만 처리하고, 처리 중 들어온 위치는 마지막
  // 것만 이어서 반영한다
  // (동시 removePoi로 NPE가 나던 문제 방지). 마커가 있으면 옮기기만 한다.
  bool _isUpdatingMyLocationMarker = false;
  LatLng? _pendingMyLocation;

  Future<void> _updateMyLocationMarker(LatLng position) async {
    final controller = _mapController;
    if (controller == null) return;
    if (_isUpdatingMyLocationMarker) {
      _pendingMyLocation = position;
      return;
    }
    _isUpdatingMyLocationMarker = true;
    try {
      LatLng? next = position;
      while (next != null && identical(controller, _mapController)) {
        final marker = _myLocationMarker;
        if (marker != null) {
          try {
            await marker.move(next, _kMyLocationMoveMillis);
          } catch (e) {
            AppLogger.debug('[Map] 내 위치 마커 이동 실패, 새로 그림: $e');
            _myLocationMarker = null;
          }
        }
        if (_myLocationMarker == null) {
          final showHeading = _heading != null;
          final style = await _myLocationStyle(showHeading: showHeading);
          if (!identical(controller, _mapController)) break;
          final added = await controller.labelLayer.addPoi(
            next,
            style: style,
            // 지도를 돌려도 북쪽 기준 방향을 유지한다(나침반 값 보정 불필요).
            transform: TransformMethod.absoluteRoatation,
          );
          _myLocationMarker = added;
          _markerShowsHeading = showHeading;
          _appliedHeading = null;
          await _applyHeading();
        }
        next = _pendingMyLocation;
        _pendingMyLocation = null;
      }
    } finally {
      _isUpdatingMyLocationMarker = false;
    }
  }

  /// 내 위치 마커 스타일. 방향을 모르면 점만, 알면 삼각형·부채꼴까지. 지도
  /// 컨트롤러별로 등록되므로 지도 재생성 시 캐시를 비운다.
  Future<PoiStyle> _myLocationStyle({required bool showHeading}) {
    Future<PoiStyle> build() async {
      final icon = await KImage.fromWidget(
        _MyLocationMarker(showHeading: showHeading),
        const Size(_kMyLocationCanvasSize, _kMyLocationCanvasSize),
      );
      return PoiStyle(icon: icon, anchor: const KPoint(0.5, 0.5));
    }

    return showHeading
        ? (_headingMarkerStyle ??= build())
        : (_dotMarkerStyle ??= build());
  }

  /// 마지막 나침반 값으로 마커를 돌린다(첫 값이면 방향 스타일로 바꾼다).
  Future<void> _applyHeading() async {
    final marker = _myLocationMarker;
    final heading = _heading;
    if (marker == null || heading == null) return;
    if (!_markerShowsHeading) {
      _markerShowsHeading = true;
      await marker.changeStyles(await _myLocationStyle(showHeading: true));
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
    if (!mounted) return;
    _updateMyLocationMarker(LatLng(position.latitude, position.longitude));
  }

  /// 지도가 화면에 보이는 동안만(활성 탭, 가려지지 않음, 포그라운드)
  /// 나침반·위치 추적을 켠다.
  bool get _wantsLiveTracking =>
      mounted && widget.isActive && !_isCoveredByRoute && _isAppInForeground;

  Future<void> _syncLiveTracking() async {
    if (!_wantsLiveTracking) {
      _stopLiveTracking();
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
      if (!_wantsLiveTracking || _positionSub != null) return;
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

  void _stopLiveTracking() {
    _compassSub?.cancel();
    _compassSub = null;
    _positionSub?.cancel();
    _positionSub = null;
  }

  Future<void> _handleMyLocationTap() async {
    final position = await _locationService.getCurrentPosition(
      forceRefresh: true,
    );
    if (position == null || !mounted) return;

    final latLng = LatLng(position.latitude, position.longitude);
    setState(() => _currentPosition = latLng);
    // 결과 시트가 있으면 보이는 지도 영역 가운데로 맞춘다.
    await _moveCameraToVisibleCenter(
      latLng,
      zoomLevel: _kDefaultZoomLevel,
      animation: const CameraAnimation(300),
    );
    await _updateMyLocationMarker(latLng);
  }

  /// 검색어 제출 시 정렬을 정확도순으로 바꾼다(검색을 닫으면 거리순으로 복귀).
  void _handleSearchSubmitted() {
    if (_searchController.text.trim().isNotEmpty) {
      setState(() => _sortOption = _SortOption.accuracy);
    }
    _runSearch();
  }

  void _handleCategoryTap(TourCategory category) {
    setState(() {
      _selectedCategory = _selectedCategory == category ? null : category;
    });
    _runSearch();
  }

  void _handleToggleFilter(_FilterKind kind) {
    setState(() => _expandedFilter = _expandedFilter == kind ? null : kind);
  }

  // 2차 옵션을 골라도 필터 칸은 접지 않는다(1차 pill을 다시 눌러야 닫힘).
  void _handleCategoryOptionSelected(TourCategory? category) {
    setState(() => _selectedCategory = category);
    _runSearch();
  }

  void _handleSortOptionSelected(_SortOption option) {
    setState(() => _sortOption = option);
    _runSearch();
  }

  void _handleMinFitLevelOptionSelected(AccessibilityFitLevel? level) {
    setState(() => _minFitLevel = level);
    _runSearch();
  }

  void _handleInfoTap() {
    setState(() => _showInfoTooltip = !_showInfoTooltip);
  }

  @override
  Widget build(BuildContext context) {
    // 자체 헤더 밴드를 쓰므로 상태바 인셋을 직접 더한다.
    final topInset = MediaQuery.paddingOf(context).top;
    final user = ref.watch(authStateProvider).user;
    final selectedFields = resolveSelectedFields(user);

    // MainShell 하단 탭 바·뒤로가기 상태를 빌드 후 동기화한다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 단독 지도는 MainShell 상태를 건드리지 않는다.
      if (!mounted || _isFocusMode) return;
      final notifier = ref.read(mapResultsActiveProvider.notifier);
      if (notifier.state != _hasSearched) notifier.state = _hasSearched;

      // MainShell PopScope와 뒤로가기가 겹치지 않게 알린다(canPop과 같은 조건).
      final wantsLocalBack =
          widget.isActive && (_expandedFilter != null || _hasSearched);
      final localBackNotifier = ref.read(
        localBackInterceptActiveProvider.notifier,
      );
      if (localBackNotifier.state != wantsLocalBack) {
        localBackNotifier.state = wantsLocalBack;
      }
    });

    return PopScope(
      // 결과·펼친 필터가 있으면 뒤로가기로 그것부터 닫는다.
      canPop: _expandedFilter == null && !_hasSearched,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_expandedFilter != null) {
          setState(() => _expandedFilter = null);
          return;
        }
        // 상단 단계면 먼저 중간 단계로 내린다.
        if (_sheetController.isAttached &&
            _sheetController.size >
                _kSheetHeightFraction + _kSheetSizeEpsilon) {
          _sheetController.animateTo(
            _kSheetHeightFraction,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
          return;
        }
        // 검색 상태 전체를 초기화한다.
        _resetSearchState();
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final sheetHeight = constraints.maxHeight * _sheetExtent;
          _layoutHeight = constraints.maxHeight;

          // 상단 단계: 검색창 바로 아래까지. 중간 단계보다 항상 높게 보정한다.
          final sheetTopLimit =
              topInset + (_kSearchBarTop + _kSearchBarHeight + _kSheetTopGap).h;
          final sheetMaxFraction = math
              .max(
                1 - sheetTopLimit / constraints.maxHeight,
                _kSheetHeightFraction + 0.05,
              )
              .clamp(0.0, 1.0);

          // 하단 단계: 필터 줄 실측 높이(측정 전엔 설계 값).
          final sheetHeaderHeight =
              _sheetHeaderHeight ??
              _kSheetHeaderTopGap.h +
                  math.max(_kFilterPillHeight.h, _kFilterInfoIconSize.r) +
                  _kFilterRowBottomGap.h +
                  _kFilterDividerHeight.h;
          final sheetMinFraction = math.min(
            sheetHeaderHeight / constraints.maxHeight,
            _kSheetMinHeightFractionCap,
          );

          final cachedSnapSizes = _cachedSnapSizes;
          final snapSizes =
              cachedSnapSizes != null &&
                  cachedSnapSizes.first == sheetMinFraction &&
                  cachedSnapSizes.last == sheetMaxFraction
              ? cachedSnapSizes
              : _cachedSnapSizes = List.unmodifiable([
                  sheetMinFraction,
                  _kSheetHeightFraction,
                  sheetMaxFraction,
                ]);

          // 시트가 중간보다 위면 떠 있는 버튼을 숨긴다.
          final showFloatingButtons =
              !_hasSearched ||
              _sheetExtent <= _kSheetHeightFraction + _kSheetSizeEpsilon;

          return Stack(
            children: [
              Positioned.fill(
                // 지도는 하나의 안내 노드로 묶어 스크린 리더가 아래 목록으로
                // 안내받게 한다.
                // 다른 화면이 덮인 동안은 KakaoMap을 그리지 않는다(네이티브 뷰
                // 비침 방지).
                child: _isCoveredByRoute
                    ? ColoredBox(color: AppColors.background)
                    : Semantics(
                        label: '지도, 마커 정보는 아래 목록에서 확인할 수 있습니다',
                        excludeSemantics: true,
                        child: KakaoMap(
                          key: _mapKey,
                          option: KakaoMapOption(
                            // 단독 지도는 여행지 위치에서 시작한다.
                            position: _initialCameraPosition,
                            zoomLevel: _kDefaultZoomLevel,
                          ),
                          onMapReady: _handleMapReady,
                          // 기본 모드는 리사이즈 시 NPE로 앱이 죽는 경우가 있어
                          // 하이브리드 컴포지션을 쓴다.
                          forceHybridComposition: true,
                        ),
                      ),
              ),
              // 검색창(+검색 전 카테고리 탭) 배경 밴드.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  height:
                      topInset +
                      (_hasSearched
                              ? _kTopBandHeightResults
                              : _kTopBandHeightIdle)
                          .h,
                  color: AppColors.background,
                ),
              ),
              Positioned(
                left: 16.5.w,
                top: topInset + 18.23.h,
                child: _SearchBar(
                  controller: _searchController,
                  onSubmitted: (_) => _handleSearchSubmitted(),
                ),
              ),
              if (!_hasSearched) ...[
                Positioned(
                  top: topInset + 68.23.h,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 0.5.h,
                    color: AppColors.hairlineDivider,
                  ),
                ),
                Positioned(
                  top: topInset + 78.23.h,
                  left: 0,
                  right: 0,
                  child: _CategoryChips(
                    selected: _selectedCategory,
                    onTap: _handleCategoryTap,
                  ),
                ),
              ],
              // "이 장소 재검색" 버튼(결과가 떠 있을 때만).
              if (_hasSearched)
                Positioned(
                  top: topInset + 87.h,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: _FadeOutWhenHidden(
                      visible: showFloatingButtons,
                      child: _ResearchAreaButton(
                        onTap: _handleResearchThisArea,
                      ),
                    ),
                  ),
                ),
              Positioned(
                right: 16.w,
                bottom: _hasSearched ? sheetHeight + 16.h : 24.h,
                child: _FadeOutWhenHidden(
                  visible: showFloatingButtons,
                  child: _MyLocationButton(onTap: _handleMyLocationTap),
                ),
              ),
              if (_hasSearched)
                Positioned.fill(
                  child: NotificationListener<DraggableScrollableNotification>(
                    // 시트 드래그 시 높이 비율을 갱신한다(내 위치 버튼 위치).
                    onNotification: (notification) {
                      if ((notification.extent - _sheetExtent).abs() > 0.001) {
                        setState(() => _sheetExtent = notification.extent);
                      }
                      return false;
                    },
                    child: DraggableScrollableSheet(
                      controller: _sheetController,
                      // 하단/중간/상단 3단계. 놓으면 가까운 단계, 튕기면 그
                      // 방향 다음 단계로 붙는다.
                      initialChildSize: _kSheetHeightFraction,
                      minChildSize: sheetMinFraction,
                      maxChildSize: sheetMaxFraction,
                      snap: true,
                      snapSizes: snapSizes,
                      builder: (context, sheetScrollController) {
                        return _ResultSheet(
                          sheetScrollController: sheetScrollController,
                          isLoading: _isLoading,
                          results: _results,
                          activeIndex: _activeIndex,
                          currentPosition: _currentPosition,
                          selectedFields: selectedFields,
                          scrollController: _listScrollController,
                          expandedFilter: _expandedFilter,
                          onToggleFilter: _handleToggleFilter,
                          selectedCategory: _selectedCategory,
                          onCategorySelected: _handleCategoryOptionSelected,
                          sortOption: _sortOption,
                          onSortSelected: _handleSortOptionSelected,
                          minFitLevel: _minFitLevel,
                          onMinFitLevelSelected:
                              _handleMinFitLevelOptionSelected,
                          showInfoTooltip: _showInfoTooltip,
                          onInfoTap: _handleInfoTap,
                          isGuest: user == null,
                          sheetController: _sheetController,
                          snapSizes: snapSizes,
                          onHeaderHeightChanged: _handleSheetHeaderHeight,
                          onCardTap: _handleCardTap,
                        );
                      },
                    ),
                  ),
                ),
              // 전체 화면 로딩 오버레이.
              if (_isLoading || _isLocating)
                const Positioned.fill(child: LoadingOverlay()),
            ],
          );
        },
      ),
    );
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

class _SearchBar extends StatelessWidget {
  const _SearchBar({required this.controller, required this.onSubmitted});

  final TextEditingController controller;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 328.w,
      height: 40.h,
      padding: EdgeInsets.symmetric(horizontal: 12.w),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(21.069.r),
        border: Border.all(color: AppColors.faintDivider, width: 0.5),
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 24.r, color: AppColors.navIconInactive),
          SizedBox(width: 8.w),
          Expanded(
            child: TextField(
              controller: controller,
              onSubmitted: onSubmitted,
              textInputAction: TextInputAction.search,
              style: TextStyle(fontSize: 13.sp, color: AppColors.textPrimary),
              decoration: InputDecoration(
                isCollapsed: true,
                hintText: '장소, 주소 검색',
                hintStyle: TextStyle(
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textQuaternary,
                ),
                border: InputBorder.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 카테고리 탭(TourCategory.values 순서, 가로 스크롤).
class _CategoryChips extends StatelessWidget {
  const _CategoryChips({required this.selected, required this.onTap});

  final TourCategory? selected;
  final ValueChanged<TourCategory> onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 28.h,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: 16.5.w),
        child: Row(
          children: [
            for (final category in TourCategory.values) ...[
              _CategoryChip(
                label: category.label,
                selected: category == selected,
                onTap: () => onTap(category),
              ),
              SizedBox(width: 10.w),
            ],
          ],
        ),
      ),
    );
  }
}

/// 테두리·글자색으로 선택 상태를 표시하는 칩(explore_filter_screen.dart 방식).
class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeStyle = TextStyle(
      fontSize: 12.sp,
      fontWeight: FontWeight.w600,
      color: AppColors.textPrimary,
    );
    final inactiveStyle = TextStyle(
      fontSize: 12.sp,
      fontWeight: FontWeight.w400,
      color: AppColors.textTertiary,
    );
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 28.h,
          padding: EdgeInsets.symmetric(horizontal: 16.w),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(53.13.r),
            border: Border.all(
              color: selected ? AppColors.textPrimary : AppColors.boldDivider,
              width: selected ? 1 : 0.5,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          child: _StableWeightLabel(
            label: label,
            style: selected ? activeStyle : inactiveStyle,
            boldStyle: activeStyle,
          ),
        ),
      ),
    );
  }
}

/// 시트 목록 스크롤 물리. 맨 위에서 당길 때 overscroll을 받도록 Clamping,
/// 목록이 짧아도 당기기가 되도록 AlwaysScrollable.
const _kSheetListPhysics = AlwaysScrollableScrollPhysics(
  parent: ClampingScrollPhysics(),
);

/// 손을 놓았을 때 붙을 단계로 시트를 이동한다(거의 멈춤: 가까운 단계 / 튕김: 그
/// 방향 다음 단계).
/// [velocity]는 아래 방향이 양수.
void _snapSheet(
  DraggableScrollableController controller,
  List<double> snapSizes,
  double velocity,
) {
  if (!controller.isAttached) return;
  final size = controller.size;

  double target;
  if (velocity.abs() < kMinFlingVelocity) {
    target = snapSizes.reduce(
      (a, b) => (a - size).abs() <= (b - size).abs() ? a : b,
    );
  } else if (velocity > 0) {
    target = snapSizes.lastWhere(
      (s) => s < size - 0.001,
      orElse: () => snapSizes.first,
    );
  } else {
    target = snapSizes.firstWhere(
      (s) => s > size + 0.001,
      orElse: () => snapSizes.last,
    );
  }
  controller.animateTo(
    target,
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOut,
  );
}

/// 목록 맨 위에서 아래로 당기면 목록 대신 시트를 내린다.
class _ListPullDownToCollapse extends StatefulWidget {
  const _ListPullDownToCollapse({
    required this.sheetController,
    required this.snapSizes,
    required this.child,
  });

  final DraggableScrollableController sheetController;
  final List<double> snapSizes;
  final Widget child;

  @override
  State<_ListPullDownToCollapse> createState() =>
      _ListPullDownToCollapseState();
}

class _ListPullDownToCollapseState extends State<_ListPullDownToCollapse> {
  // 이번 드래그에서 시트를 움직였는지(놓을 때 스냅 여부).
  bool _movingSheet = false;

  bool _handleNotification(ScrollNotification notification) {
    // 중첩 스크롤은 무시한다.
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final controller = widget.sheetController;
    if (!controller.isAttached) return false;

    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0) {
      _movingSheet = true;
      final next =
          (controller.size - controller.pixelsToSize(-notification.overscroll))
              .clamp(widget.snapSizes.first, widget.snapSizes.last);
      controller.jumpTo(next);
    } else if (notification is ScrollEndNotification && _movingSheet) {
      _movingSheet = false;
      _snapSheet(
        controller,
        widget.snapSizes,
        notification.dragDetails?.primaryVelocity ?? 0,
      );
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _handleNotification,
      child: widget.child,
    );
  }
}

enum _SheetContentSlot { header, body }

/// 시트 내용 배치: 필터 줄은 제 높이, 목록은 남은 높이(0 이상).
class _SheetContentLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final headerSize = layoutChild(
      _SheetContentSlot.header,
      BoxConstraints(minWidth: size.width, maxWidth: size.width),
    );
    positionChild(_SheetContentSlot.header, Offset.zero);
    final bodyHeight = math.max(0.0, size.height - headerSize.height);
    layoutChild(
      _SheetContentSlot.body,
      BoxConstraints.tight(Size(size.width, bodyHeight)),
    );
    positionChild(_SheetContentSlot.body, Offset(0, headerSize.height));
  }

  @override
  bool shouldRelayout(covariant _SheetContentLayout oldDelegate) => false;
}

/// 자식 크기가 바뀌면 다음 프레임에 알려준다.
class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({required this.onSize, required super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderSizeReporter renderObject,
  ) {
    renderObject.onSize = onSize;
  }
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);

  ValueChanged<Size> onSize;
  Size? _lastSize;

  @override
  void performLayout() {
    super.performLayout();
    final current = size;
    if (current == _lastSize) return;
    _lastSize = current;
    WidgetsBinding.instance.addPostFrameCallback((_) => onSize(current));
  }
}

/// 시트를 올리는 동안 떠 있는 버튼을 페이드로 숨기고 터치를 막는다.
class _FadeOutWhenHidden extends StatelessWidget {
  const _FadeOutWhenHidden({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: child,
        ),
      ),
    );
  }
}

class _MyLocationButton extends StatelessWidget {
  const _MyLocationButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '내 위치로 이동',
      button: true,
      excludeSemantics: true,
      child: Material(
        color: Colors.white,
        shape: const CircleBorder(),
        elevation: 3,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Padding(
            padding: EdgeInsets.all(9.r),
            child: Icon(
              Icons.my_location,
              size: 22.r,
              color: AppColors.primary,
            ),
          ),
        ),
      ),
    );
  }
}

/// "이 장소 재검색" 버튼.
class _ResearchAreaButton extends StatelessWidget {
  const _ResearchAreaButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '이 장소 재검색',
      button: true,
      excludeSemantics: true,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(53.13.r),
        elevation: 2,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(53.13.r),
          child: Container(
            height: 36.h,
            padding: EdgeInsets.symmetric(horizontal: 14.w),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(53.13.r),
              border: Border.all(color: AppColors.boldDivider, width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.refresh,
                  size: 19.r,
                  color: AppColors.bottomNavActive,
                ),
                SizedBox(width: 4.w),
                Text(
                  '이 장소 재검색',
                  style: TextStyle(
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w400,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 지도 하단 결과 바텀시트(필터 줄 + 결과 목록).
class _ResultSheet extends StatelessWidget {
  const _ResultSheet({
    required this.isLoading,
    required this.results,
    required this.activeIndex,
    required this.currentPosition,
    required this.selectedFields,
    required this.scrollController,
    required this.sheetScrollController,
    required this.expandedFilter,
    required this.onToggleFilter,
    required this.selectedCategory,
    required this.onCategorySelected,
    required this.sortOption,
    required this.onSortSelected,
    required this.minFitLevel,
    required this.onMinFitLevelSelected,
    required this.showInfoTooltip,
    required this.onInfoTap,
    required this.isGuest,
    required this.sheetController,
    required this.snapSizes,
    required this.onHeaderHeightChanged,
    required this.onCardTap,
  });

  final ValueChanged<double> onHeaderHeightChanged;

  /// 결과 카드 탭(인덱스는 [results] 기준).
  final ValueChanged<int> onCardTap;

  final bool isLoading;
  final List<TourSpot> results;
  final int activeIndex;
  final LatLng currentPosition;
  final Set<AccessibilityField> selectedFields;

  /// 결과 목록 스크롤 컨트롤러.
  final ScrollController scrollController;

  /// DraggableScrollableSheet가 준 컨트롤러. sheetController 동작에 필요해
  /// 스크롤 안 되는 필터 줄 영역에 붙여둔다.
  final ScrollController sheetScrollController;
  final _FilterKind? expandedFilter;
  final ValueChanged<_FilterKind> onToggleFilter;
  final TourCategory? selectedCategory;
  final ValueChanged<TourCategory?> onCategorySelected;
  final _SortOption sortOption;
  final ValueChanged<_SortOption> onSortSelected;
  final AccessibilityFitLevel? minFitLevel;
  final ValueChanged<AccessibilityFitLevel?> onMinFitLevelSelected;
  final bool showInfoTooltip;
  final VoidCallback onInfoTap;
  final bool isGuest;
  final DraggableScrollableController sheetController;

  /// 시트 스냅 단계(하단→상단).
  final List<double> snapSizes;

  /// 필터 줄 드래그로 시트 크기를 손가락과 1:1로 조절한다.
  void _handleHeaderDragUpdate(DragUpdateDetails details) {
    if (!sheetController.isAttached) return;
    final delta = details.primaryDelta ?? 0;
    final next = (sheetController.size - sheetController.pixelsToSize(delta))
        .clamp(snapSizes.first, snapSizes.last);
    sheetController.jumpTo(next);
  }

  /// 드래그를 놓으면 가까운 단계(튕기면 다음 단계)로 붙인다.
  void _handleHeaderDragEnd(DragEndDetails details) {
    _snapSheet(sheetController, snapSizes, details.primaryVelocity ?? 0);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.bottomSheetBackground,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(27.481.r),
          topRight: Radius.circular(27.481.r),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x4DB4B4B4),
            blurRadius: 3.664,
            offset: Offset(0, -1.832),
          ),
        ],
      ),
      child: Stack(
        children: [
          // 필터 줄은 제 높이, 목록은 남은 높이만(하단 단계 overflow 방지).
          CustomMultiChildLayout(
            delegate: _SheetContentLayout(),
            children: [
              LayoutId(id: _SheetContentSlot.header, child: _buildHeader()),
              LayoutId(
                id: _SheetContentSlot.body,
                child: ColoredBox(
                  color: AppColors.bottomSheetBackground,
                  child: _ListPullDownToCollapse(
                    sheetController: sheetController,
                    snapSizes: snapSizes,
                    child: _buildBody(context),
                  ),
                ),
              ),
            ],
          ),
          if (showInfoTooltip)
            Positioned(
              top: 57.h,
              right: 20.w,
              child: Semantics(
                liveRegion: true,
                child: _InfoTooltipBubble(isGuest: isGuest),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    // 하단 단계 높이로 쓰려고 필터 줄 높이를 잰다.
    return _SizeReporter(
      onSize: (size) => onHeaderHeightChanged(size.height),
      child:
          // 시트 컨트롤러만 붙여두는 자리(드래그는 GestureDetector가 처리).
          SingleChildScrollView(
            controller: sheetScrollController,
            physics: const NeverScrollableScrollPhysics(),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragUpdate: _handleHeaderDragUpdate,
              onVerticalDragEnd: _handleHeaderDragEnd,
              child: Column(
                children: [
                  SizedBox(height: _kSheetHeaderTopGap.h),
                  _FilterSection(
                    expandedFilter: expandedFilter,
                    onToggleFilter: onToggleFilter,
                    selectedCategory: selectedCategory,
                    onCategorySelected: onCategorySelected,
                    sortOption: sortOption,
                    onSortSelected: onSortSelected,
                    minFitLevel: minFitLevel,
                    onMinFitLevelSelected: onMinFitLevelSelected,
                    onInfoTap: onInfoTap,
                  ),
                  // 2차 옵션 줄이 펼쳐졌을 때 그 아래 구분선.
                  if (expandedFilter != null)
                    Container(height: 0.5.h, color: AppColors.faintDivider),
                ],
              ),
            ),
          ),
    );
  }

  Widget _buildBody(BuildContext context) {
    // 로딩 표시는 전체 오버레이 하나만 쓴다.
    if (results.isEmpty) {
      if (isLoading) return const SizedBox.shrink();
      // 결과가 없어도 시트를 끌 수 있도록 스크롤 영역을 둔다.
      return LayoutBuilder(
        builder: (context, constraints) {
          return ListView(
            controller: scrollController,
            // MediaQuery 인셋이 끼지 않게 padding을 0으로 둔다.
            padding: EdgeInsets.zero,
            physics: _kSheetListPhysics,
            children: [
              SizedBox(
                height: constraints.maxHeight,
                child: Center(
                  child: Text(
                    '조건에 맞는 여행지가 주변에 없습니다.',
                    style: TextStyle(
                      fontSize: 14.sp,
                      color: AppColors.textQuaternary,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    }

    final chipRowHeight = _measureFacilityChipRowHeight(context);
    return ListView.builder(
      controller: scrollController,
      // MediaQuery 상단 인셋이 끼지 않게 padding을 0으로 둔다.
      padding: EdgeInsets.zero,
      physics: _kSheetListPhysics,
      // 카드마다 높이가 달라(이미지·칩 유무) 항목별로 계산한다.
      itemExtentBuilder: (index, _) =>
          _cardExtentFor(results[index], chipRowHeight),
      itemCount: results.length,
      itemBuilder: (context, index) {
        final spot = results[index];
        return _SpotListCard(
          spot: spot,
          active: index == activeIndex,
          distanceMeters: LatLng(
            spot.mapY!,
            spot.mapX!,
          ).distance(currentPosition),
          selectedFields: selectedFields,
          onTap: () => onCardTap(index),
        );
      },
    );
  }
}

/// 정보 툴팁 말풍선(CustomPainter로 그림).
class _InfoTooltipBubble extends StatelessWidget {
  const _InfoTooltipBubble({required this.isGuest});

  final bool isGuest;

  @override
  Widget build(BuildContext context) {
    final tailHeight = 7.r;
    return CustomPaint(
      painter: _TooltipBubblePainter(
        tailHeight: tailHeight,
        tailWidth: 14.r,
        tailRightInset: 14.5.r,
        radius: 8.r,
      ),
      child: Container(
        constraints: BoxConstraints(maxWidth: 278.w),
        padding: EdgeInsets.fromLTRB(10.w, tailHeight + 8.h, 10.w, 8.h),
        child: Text(
          isGuest
              ? '사용자 조건이 설정되면 적합 레벨을 확인할 수 있어요.'
              : '선택한 접근성 조건과 잘 맞을수록 레벨이 높아져요.',
          style: TextStyle(fontSize: 11.sp, color: Colors.white),
        ),
      ),
    );
  }
}

class _TooltipBubblePainter extends CustomPainter {
  const _TooltipBubblePainter({
    required this.tailHeight,
    required this.tailWidth,
    required this.tailRightInset,
    required this.radius,
  });

  final double tailHeight;
  final double tailWidth;
  final double tailRightInset;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.primary
      ..style = PaintingStyle.fill;

    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, tailHeight, size.width, size.height - tailHeight),
      Radius.circular(radius),
    );
    final tailCenterX = size.width - tailRightInset;
    final path = Path()
      ..addRRect(rrect)
      ..moveTo(tailCenterX - tailWidth / 2, tailHeight)
      ..lineTo(tailCenterX, 0)
      ..lineTo(tailCenterX + tailWidth / 2, tailHeight)
      ..close();

    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.2), 4, false);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _TooltipBubblePainter oldDelegate) =>
      oldDelegate.tailHeight != tailHeight ||
      oldDelegate.tailWidth != tailWidth ||
      oldDelegate.tailRightInset != tailRightInset ||
      oldDelegate.radius != radius;
}

class _FilterSection extends StatelessWidget {
  const _FilterSection({
    required this.expandedFilter,
    required this.onToggleFilter,
    required this.selectedCategory,
    required this.onCategorySelected,
    required this.sortOption,
    required this.onSortSelected,
    required this.minFitLevel,
    required this.onMinFitLevelSelected,
    required this.onInfoTap,
  });

  final _FilterKind? expandedFilter;
  final ValueChanged<_FilterKind> onToggleFilter;
  final TourCategory? selectedCategory;
  final ValueChanged<TourCategory?> onCategorySelected;
  final _SortOption sortOption;
  final ValueChanged<_SortOption> onSortSelected;
  final AccessibilityFitLevel? minFitLevel;
  final ValueChanged<AccessibilityFitLevel?> onMinFitLevelSelected;
  final VoidCallback onInfoTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 20.w),
          child: Row(
            children: [
              _FilterPill(
                label: '카테고리',
                isExpanded: expandedFilter == _FilterKind.category,
                onTap: () => onToggleFilter(_FilterKind.category),
              ),
              SizedBox(width: 8.w),
              _FilterPill(
                label: '정렬',
                isExpanded: expandedFilter == _FilterKind.sort,
                onTap: () => onToggleFilter(_FilterKind.sort),
              ),
              SizedBox(width: 8.w),
              _FilterPill(
                label: '적합레벨',
                isExpanded: expandedFilter == _FilterKind.level,
                onTap: () => onToggleFilter(_FilterKind.level),
              ),
              const Spacer(),
              Semantics(
                label: '적합레벨 안내',
                button: true,
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: onInfoTap,
                  behavior: HitTestBehavior.opaque,
                  child: Icon(
                    Icons.info_outline,
                    size: _kFilterInfoIconSize.r,
                    color: AppColors.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
        // 1차 필터 줄 아래 구분선은 항상 같은 위치에 그리고, 2차 옵션 줄은 그
        // 아래에 덧붙인다.
        SizedBox(height: _kFilterRowBottomGap.h),
        Container(
          height: _kFilterDividerHeight.h,
          color: AppColors.faintDivider,
        ),
        if (expandedFilter != null) SizedBox(height: 13.h),
        if (expandedFilter == _FilterKind.category)
          SizedBox(
            height: 27.481.h,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: 20.w),
              child: Row(
                children: [
                  for (var i = 0; i < TourCategory.values.length; i++) ...[
                    if (i > 0) SizedBox(width: 8.w),
                    _OptionPill(
                      label: TourCategory.values[i].label,
                      selected: selectedCategory == TourCategory.values[i],
                      onTap: () => onCategorySelected(
                        selectedCategory == TourCategory.values[i]
                            ? null
                            : TourCategory.values[i],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (expandedFilter == _FilterKind.sort)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 20.w),
            child: Row(
              children: [
                for (var i = 0; i < _SortOption.values.length; i++) ...[
                  if (i > 0) SizedBox(width: 8.w),
                  _OptionPill(
                    label: _SortOption.values[i].label,
                    selected: sortOption == _SortOption.values[i],
                    onTap: () => onSortSelected(_SortOption.values[i]),
                  ),
                ],
              ],
            ),
          ),
        if (expandedFilter == _FilterKind.level)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 20.w),
            child: Row(
              children: [
                for (
                  var i = 0;
                  i < AccessibilityFitLevel.values.length;
                  i++
                ) ...[
                  if (i > 0) SizedBox(width: 8.w),
                  _OptionPill(
                    label: 'Lv.${i + 1}',
                    selected: minFitLevel == AccessibilityFitLevel.values[i],
                    onTap: () => onMinFitLevelSelected(
                      minFitLevel == AccessibilityFitLevel.values[i]
                          ? null
                          : AccessibilityFitLevel.values[i],
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (expandedFilter != null) SizedBox(height: 13.h),
      ],
    );
  }
}

/// 굵기가 바뀌어도 폭이 변하지 않게 가장 굵은 스타일로 자리를 잡아두는 라벨.
class _StableWeightLabel extends StatelessWidget {
  const _StableWeightLabel({
    required this.label,
    required this.style,
    required this.boldStyle,
  });

  final String label;
  final TextStyle style;
  final TextStyle boldStyle;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Opacity(opacity: 0, child: Text(label, style: boldStyle)),
        Text(label, style: style),
      ],
    );
  }
}

/// 1차 필터 pill(카테고리/정렬/적합레벨).
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.isExpanded,
    required this.onTap,
  });

  final String label;
  final bool isExpanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeStyle = TextStyle(
      fontSize: 12.sp,
      fontWeight: FontWeight.w600,
      color: AppColors.textPrimary,
    );
    final inactiveStyle = TextStyle(
      fontSize: 12.sp,
      fontWeight: FontWeight.w400,
      color: AppColors.textTertiary,
    );
    return Semantics(
      label: '$label 필터',
      button: true,
      expanded: isExpanded,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        // 색·테두리 전환 애니메이션, 굵어져도 폭 고정.
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: _kFilterPillHeight.h,
          padding: EdgeInsets.symmetric(horizontal: 14.w),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(27.481.r),
            border: Border.all(
              color: isExpanded ? AppColors.textPrimary : AppColors.boldDivider,
              width: isExpanded ? 1 : 0.5,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _StableWeightLabel(
                label: label,
                style: isExpanded ? activeStyle : inactiveStyle,
                boldStyle: activeStyle,
              ),
              SizedBox(width: 4.w),
              ChevronIcon(
                pointsUp: isExpanded,
                color: isExpanded
                    ? AppColors.textPrimary
                    : AppColors.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 2차 필터 옵션 pill.
class _OptionPill extends StatelessWidget {
  const _OptionPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 27.481.h,
          padding: EdgeInsets.symmetric(horizontal: 14.w),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(27.481.r),
            border: Border.all(
              color: selected ? AppColors.textPrimary : AppColors.boldDivider,
              width: selected ? 1 : 0.5,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.sp,
              fontWeight: FontWeight.w500,
              color: selected ? AppColors.textPrimary : AppColors.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpotListCard extends ConsumerWidget {
  const _SpotListCard({
    required this.spot,
    required this.active,
    required this.distanceMeters,
    required this.selectedFields,
    required this.onTap,
  });

  final TourSpot spot;
  final bool active;
  final double distanceMeters;
  final Set<AccessibilityField> selectedFields;
  final VoidCallback onTap;

  Future<void> _handleBookmarkTap(
    BuildContext context,
    WidgetRef ref,
    bool isBookmarked,
  ) async {
    final isGuest = ref.read(authStateProvider).user == null;
    if (isGuest) {
      final goLogin = await showTwoButtonDialog(
        context,
        content: '회원에게만 제공되는 기능입니다.\n로그인 하시겠습니까?',
        primaryLabel: '로그인하기',
        secondaryLabel: '취소',
      );
      if (goLogin == true && context.mounted) {
        Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const LoginScreen()));
      }
      return;
    }

    if (isBookmarked) {
      ref.read(bookmarkProvider.notifier).unsaveSpot(spot.contentId);
      showAndroidToast(context, '북마크가 해제되었습니다.');
    } else {
      final enrichedSpot = await _withGalleryImages(spot);
      if (!context.mounted) return;
      showSaveToFolderSheet(context, ref, enrichedSpot);
    }
  }

  /// 지도에서 바로 북마크할 때 갤러리 이미지도 채워 저장한다(저장목록 썸네일용).
  Future<TourSpot> _withGalleryImages(TourSpot spot) async {
    final fetched = await TourDetailService().fetchImages(spot.contentId);
    final gallery = fetched.where((url) => url != spot.firstImage).toList();
    return TourSpot(
      contentId: spot.contentId,
      title: spot.title,
      addr1: spot.addr1,
      addr2: spot.addr2,
      firstImage: spot.firstImage,
      galleryImages: gallery.take(2).toList(),
      contentTypeId: spot.contentTypeId,
      mapX: spot.mapX,
      mapY: spot.mapY,
      lDongRegnCd: spot.lDongRegnCd,
      lDongSignguCd: spot.lDongSignguCd,
      supportedProfiles: spot.supportedProfiles,
      populatedFields: spot.populatedFields,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isBookmarked = ref.watch(
      bookmarkProvider.select((state) => state.isSaved(spot.contentId)),
    );
    final fit = calculateAccessibilityFit(
      selectedFields: selectedFields,
      populatedFields: spot.populatedFields,
    );
    final images = [
      if (spot.firstImage != null) spot.firstImage!,
      ...spot.galleryImages,
    ].take(3).toList();
    final facilityLabels = AccessibilityField.values
        .where(spot.populatedFields.contains)
        .take(_kMaxFacilityChips)
        .map((field) => field.label)
        .toList();

    final Widget levelBadge;
    if (!fit.isComputable) {
      levelBadge = const _FitLevelBadge.pending();
    } else if (fit.level != null) {
      levelBadge = _FitLevelBadge.level(fit.level!);
    } else {
      levelBadge = const _FitLevelBadge.zero();
    }

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: EdgeInsets.fromLTRB(14.w, _kCardVerticalPadding.h, 14.w, 12.h),
        decoration: BoxDecoration(
          color: active ? AppColors.background : null,
          border: Border(
            bottom: BorderSide(color: AppColors.faintDivider, width: 0.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            spot.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16.sp,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        SizedBox(width: 6.w),
                        levelBadge,
                      ],
                    ),
                  ),
                ),
                Semantics(
                  label: isBookmarked ? '북마크 해제' : '북마크 저장',
                  button: true,
                  selected: isBookmarked,
                  excludeSemantics: true,
                  child: GestureDetector(
                    onTap: () => _handleBookmarkTap(context, ref, isBookmarked),
                    behavior: HitTestBehavior.opaque,
                    child: Icon(
                      isBookmarked ? Icons.bookmark : Icons.bookmark_border,
                      size: 32.r,
                      color: isBookmarked
                          ? AppColors.accent
                          : AppColors.navIconInactive,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: _kCardGapTitleToAddress.h),
            MergeSemantics(
              child: Row(
                children: [
                  Text(
                    '${(distanceMeters / 1000).toStringAsFixed(1)}km',
                    style: TextStyle(
                      fontSize: 12.sp,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(width: 6.w),
                  Expanded(
                    child: Text(
                      spot.addr1,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.sp,
                        color: AppColors.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 편의칩이 없으면 줄 자체를 생략한다(카드 높이도
            // [_cardExtentFor]에서 반영).
            if (facilityLabels.isNotEmpty) ...[
              SizedBox(height: _kCardGapAddressToChips.h),
              SizedBox(
                // 실제 측정한 칩 줄 높이([_measureFacilityChipRowHeight]).
                height: _measureFacilityChipRowHeight(context),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: MergeSemantics(
                    child: Row(
                      children: [
                        for (var i = 0; i < facilityLabels.length; i++) ...[
                          if (i > 0) SizedBox(width: 5.w),
                          _FacilityChip(label: facilityLabels[i]),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
            // 여행지 이미지(firstImage 한 장, 172:113). 이미지가 없으면 영역을
            // 생략한다(카드 높이도 반영).
            if (images.isNotEmpty) ...[
              // 이미지 앞 간격: 칩이 있으면 칩↔이미지, 없으면 주소↔이미지.
              SizedBox(
                height: facilityLabels.isNotEmpty
                    ? _kCardGapChipsToImage.h
                    : _kCardGapAddressToChips.h,
              ),
              SizedBox(
                width: _kResultCardImageHeight.h * 172 / 113,
                height: _kResultCardImageHeight.h,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12.r),
                  child: CachedNetworkImage(
                    imageUrl: images.first,
                    fit: BoxFit.cover,
                    fadeInDuration: Duration.zero,
                    fadeOutDuration: Duration.zero,
                    // 관광공사 로고가 있는 우하단이 잘리지 않게 자른다.
                    alignment: Alignment.bottomRight,
                    memCacheWidth: cacheDimension(
                      _kResultCardImageHeight.h * 172 / 113,
                      MediaQuery.of(context).devicePixelRatio,
                    ),
                    memCacheHeight: cacheDimension(
                      _kResultCardImageHeight.h,
                      MediaQuery.of(context).devicePixelRatio,
                    ),
                    maxWidthDiskCache: cacheDimension(
                      _kResultCardImageHeight.h * 172 / 113,
                      MediaQuery.of(context).devicePixelRatio,
                    ),
                    maxHeightDiskCache: cacheDimension(
                      _kResultCardImageHeight.h,
                      MediaQuery.of(context).devicePixelRatio,
                    ),
                    errorWidget: (_, _, _) => const ImagePlaceholder(),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FacilityChip extends StatelessWidget {
  const _FacilityChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 6.w,
        vertical: _kFacilityChipVerticalPadding.h,
      ),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(
          color: AppColors.faintDivider,
          width: _kFacilityChipBorderWidth,
        ),
        borderRadius: BorderRadius.circular(2.748.r),
      ),
      // strutStyle로 줄 높이를 폰트 크기에 고정해 세로 가운데 정렬(픽셀 경계
      // 흐림 방지).
      child: Text(
        label,
        textAlign: TextAlign.center,
        strutStyle: StrutStyle(
          fontSize: _kFacilityChipFontSize.sp,
          height: 1.0,
          forceStrutHeight: true,
        ),
        style: TextStyle(
          fontSize: _kFacilityChipFontSize.sp,
          color: AppColors.textTertiary,
        ),
      ),
    );
  }
}

class _FitLevelBadge extends StatelessWidget {
  _FitLevelBadge.level(AccessibilityFitLevel level)
    : label = level.label,
      color = switch (level) {
        AccessibilityFitLevel.lv1 => AppColors.fitLevel1Badge,
        AccessibilityFitLevel.lv2 => AppColors.fitLevel2Badge,
        AccessibilityFitLevel.lv3 => AppColors.fitLevel3Badge,
      };

  // 적합도가 Lv.1 기준(30%) 미만.
  const _FitLevelBadge.zero()
    : label = '적합성 Lv.0',
      color = AppColors.fitLevel0Badge;

  const _FitLevelBadge.pending()
    : label = '레벨 산정 중',
      color = AppColors.fitLevelPendingBadge;

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 6.w, vertical: 3.h),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3.r),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.sp,
          fontWeight: FontWeight.w500,
          color: Colors.white,
        ),
      ),
    );
  }
}
