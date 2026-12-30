import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart' show kMinFlingVelocity;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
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
import '../../widgets/guest_login_gate.dart';
import '../../widgets/chevron_icon.dart';
import '../../widgets/image_placeholder.dart';
import '../../widgets/loading_overlay.dart';
import '../../widgets/toast.dart';
import '../bookmark/save_to_folder_sheet.dart';
import 'map/my_location_tracker.dart';
import 'spot_detail_screen.dart';

part 'map/map_overlays.dart';
part 'map/map_result_sheet.dart';
part 'map/map_spot_card.dart';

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

/// 상단 검색창 배경 밴드 높이(검색 전: 카테고리 탭 포함 / 검색 후: 검색창만).
const _kTopBandHeightIdle = 117.0;
const _kTopBandHeightResults = 80.0;

/// 상단 검색창 위치/높이. 시트 상단 단계 높이 계산에 쓴다.
const _kSearchBarTop = 18.23;
const _kSearchBarHeight = 40.0;

/// 시트 상단 단계에서 검색창 아래로 남기는 여백.
const _kSheetTopGap = 12.0;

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
  bool _isAppInForeground = true;
  // 내 위치 마커·실시간 추적([_wantsLiveTracking]일 때만 추적).
  late final _myLocation = MyLocationTracker(
    shouldTrack: () => _wantsLiveTracking,
  );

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
    _initialPositionFuture.whenComplete(_myLocation.syncTracking);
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
    _myLocation.syncTracking();
  }

  /// 덮였던 화면이 닫혔을 때: 지도를 다시 그린다(onMapReady에서 마커 복원).
  @override
  void didPopNext() => _handleRouteUncovered();

  void _handleRouteUncovered() {
    if (!mounted || !_isCoveredByRoute) return;
    setState(() => _isCoveredByRoute = false);
    _myLocation.syncTracking();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground != _isAppInForeground) {
      _isAppInForeground = foreground;
      _myLocation.syncTracking();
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
    if (oldWidget.isActive != widget.isActive) _myLocation.syncTracking();
  }

  void _recreateMapPlatformView() {
    if (!mounted) return;
    setState(() {
      _mapController = null;
      _resultMarkers.clear();
      _smallStyles.clear();
      _bigStyles.clear();
      _myLocation.detach();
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
    _myLocation.dispose();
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
    await _myLocation.updatePosition(latLng);
  }

  Future<void> _handleMapReady(KakaoMapController controller) async {
    _mapController = controller;
    _myLocation.attach(controller);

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

  /// 지도가 화면에 보이는 동안만(활성 탭, 가려지지 않음, 포그라운드)
  /// 나침반·위치 추적을 켠다.
  bool get _wantsLiveTracking =>
      mounted && widget.isActive && !_isCoveredByRoute && _isAppInForeground;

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
    await _myLocation.updatePosition(latLng);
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
