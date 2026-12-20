part of '../map_screen.dart';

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
