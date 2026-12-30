part of '../map_screen.dart';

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
