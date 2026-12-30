part of '../map_screen.dart';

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

/// 카드에 보여줄 편의칩 최대 개수.
const _kMaxFacilityChips = 5;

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
    if (isGuestUser(ref)) {
      await showGuestLoginDialog(context);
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
    return spot.copyWith(galleryImages: gallery.take(2).toList());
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
